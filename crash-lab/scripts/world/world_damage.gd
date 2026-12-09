class_name WorldDamage
extends Node3D
## What an aircraft does to the world it hits: city buildings that give way
## and collapse, trees that snap and fall, fuel tanks that go up.
##
## Buildings. A slow hit (under BREACH_SPEED) meets the building's collider
## like a wall. A fast one breaches it: the collider is switched off just
## before contact and the building resists every part inside it with its
## crush pressure (CRUSH_* by construction, Pa) times the part's frontal
## area, ramped in over the first metres of overlap and never more than half
## the part's momentum per step. The force goes through
## AircraftPart.push_force, so the structure monitor sees it: a wing that
## meets a tower is sheared off at its root, the nose crumples and the
## fuselage breaks up. Pressures are the building's average crushing
## strength over its frontal section, and a building is mostly air: a 767
## at 210 m/s went right into a steel-framed WTC tower (~0.1 MPa), while a
## 757 at 240 m/s took about 90 m of the Pentagon's heavy reinforced
## concrete to stop (2.9 GJ over ~30 m^2 of section: ~1 MPa). Light sheds
## 0.06 MPa, glass-clad steel frames 0.15, brick 0.2, concrete frames 0.35.
## Once a building has absorbed COLLAPSE_ENERGY per cubic metre of its volume
## it collapses, in a cloud of dust. With a RubblePool (the game) it comes
## apart into real blocks (`_break_up`): the bottom RUBBLE_SHARE of its height
## is a heap that stays put, the storeys up to CRUSH_SHARE are crushed to
## dust, and everything above falls onto the heap (and onto the wreck) and
## shatters. Without one it settles into a drawn rubble heap.
##
## Trees. Any part sweeping through a trunk below the crown top snaps it
## (TREE_ENERGY * scale^3, ~40 kJ for a mid-size tree, the energy to break a
## 30 cm trunk in bending): the part loses that much kinetic energy, the
## tree falls the way it was hit.
##
## Fuel tanks (airport fuel farm). A hit above TANK_SPEED ruptures one:
## TANK_FUEL kg goes up in a fireball and keeps burning on the ground.

signal building_breached(world_pos: Vector3, velocity: Vector3, color: Color)
signal building_collapsed(center: Vector3, size: Vector3, color: Color)
signal tree_felled(world_pos: Vector3, velocity: Vector3, height: float)
signal tank_ruptured(world_pos: Vector3, fuel_kg: float)

const BREACH_SPEED := 18.0
const CRUSH_GLASS := 1.5e5
const CRUSH_CONCRETE := 3.5e5
const CRUSH_BRICK := 2.0e5
const CRUSH_SHED := 0.6e5
## Energy (J per m^3 of building) that brings a breached building down.
const COLLAPSE_ENERGY := 1500.0
const COLLAPSE_TIME := 3.5
## Rubble heap height as a share of the building's.
const RUBBLE_SHARE := 0.14
## Up to this share of the height the storeys are crushed; above it they fall.
const CRUSH_SHARE := 0.3
## Blocks a building breaks into at most (and at most half the pool).
const RUBBLE_BLOCKS := 56
## Blocks are no smaller than this (m).
const RUBBLE_MIN_BLOCK := 2.0
## Falling blocks are floor slabs this share of their storey band thick: a
## building is mostly air, and its floors pancake into a pile about a third
## of its height. Full-height blocks stacked an 11 m pile on a 14 m
## terminal and left the wreck sitting on top of it.
const SLAB_SHARE := 0.4
## Rubble is not put where a part will be within this time (s).
const SWEEP_TIME := 0.4
## Loose pieces knocked out where a building is breached.
const BREACH_CHUNKS := 8
const TREE_ENERGY := 4.0e4
const TREE_SPEED := 6.0
const TREE_FALL_TIME := 1.6
const TANK_SPEED := 12.0
const TANK_FUEL := 12000.0
const BUILDING_CELL := 100.0
const TREE_CELL := 40.0

## The world's damage model (one world at a time), for the aircraft to find.
static var current: WorldDamage

# Buildings.
var _b_aabb: Array[AABB] = []
var _b_boxes: Array[PackedInt32Array] = []
## Buildings drawn as their own meshes (the airport): the nodes hidden when
## they come down, and their volumes [Transform3D of a unit box, colour,
## building-shader custom data] cut into rubble. Empty for city buildings,
## whose volumes are their MultiMesh boxes.
var _b_nodes: Array = []
var _b_vols: Array = []
var _b_bodies: Array = []
var _b_pressure: PackedFloat32Array = PackedFloat32Array()
var _b_color: PackedColorArray = PackedColorArray()
## 0 intact, 1 breached, 2 collapsing/collapsed.
var _b_state: PackedByteArray = PackedByteArray()
var _b_absorbed: PackedFloat32Array = PackedFloat32Array()
var _b_grid: Dictionary = {}
var _b_top: float = 0.0
var _boxes: MultiMesh
var _box_src: WorldBoxes
## Pristine transforms and colours of every box touched, for the replay.
var _box_saved: Dictionary = {}
# Collapse animations: building id -> seconds since it started.
var _collapsing: Dictionary = {}

# Trees.
var _t_mm: Array[MultiMesh] = []
var _t_index: PackedInt32Array = PackedInt32Array()
var _t_xf: Array[Transform3D] = []
var _t_offset: PackedVector3Array = PackedVector3Array()
var _t_height: PackedFloat32Array = PackedFloat32Array()
var _t_scale: PackedFloat32Array = PackedFloat32Array()
var _t_down: PackedByteArray = PackedByteArray()
var _t_grid: Dictionary = {}
# Falling trees: tree id -> [seconds, fall direction].
var _falling: Dictionary = {}

# Tanks: world AABB, ruptured flag.
var _tank_aabb: Array[AABB] = []
var _tank_hit: PackedByteArray = PackedByteArray()

## Set by the CrashRecorder: records collapses and falls for the replay.
var record: Callable
## The blocks collapsing buildings come down in (none in bare tests).
var rubble: RubblePool
## Counts for the crash report.
var buildings_collapsed: int = 0
var trees_felled: int = 0
var tanks_ruptured: int = 0

var _part_box := AABB()
# Parts inside each breached building this tick: building id -> Array of
# [part, world box]. Crushed together, so a part in the hole another one
# ahead of it has already punched gets only SHADOWED of the resistance.
var _inside: Dictionary = {}
var _seen: Dictionary = {}
## Share of the crushing resistance on a part directly behind another one
## in the same building (it follows through the hole, ploughing debris).
const SHADOWED := 0.2
## Falling through floors: share of the crush pressure, and the sink rate
## below which nothing holds the wreck up.
const ROOF_SHARE := 0.5
const ROOF_SPEED := 4.0
## A roof gives way under a wreck lying on it once the weight per square
## metre of contact passes this share of the building's crush pressure
## (concrete ~1.1 t/m^2, glass ~460 kg/m^2, sheds ~180 kg/m^2: several
## times their design load). Contact is a quarter of the hull boxes' plan
## overlap: a fuselage bears on a strip of its belly, not its whole width.
const ROOF_LOAD_SHARE := 0.03
const ROOF_CONTACT := 0.25
## Weight (N) and contact area (m^2) on each standing roof this tick.
var _roof_weight: Dictionary = {}
var _roof_area: Dictionary = {}
var _roof_part: Dictionary = {}
## Each part's summed share of being inside buildings this tick: a part
## across the seam of two adjoining buildings (terminal sections) meets the
## crush pressure once, split between them, not once from each.
var _part_share: Dictionary = {}
## Vehicles (WorldBoxes instances): parked, they are drawn only; the tick an
## aircraft part comes within VEHICLE_REACH of one it becomes a rubble body
## of its own size, colour and look, which the wreck then shoves, rolls or
## smashes through contact like any other body.
const VEHICLE_CELL := 40.0
const VEHICLE_REACH := 0.6
const VEHICLE_TOP := 6.0
var _v_box: PackedInt32Array = PackedInt32Array()
var _v_aabb: Array[AABB] = []
var _v_hit: PackedByteArray = PackedByteArray()
var _v_grid: Dictionary = {}
var vehicles_hit: int = 0


func _enter_tree() -> void:
	current = self


func _exit_tree() -> void:
	if current == self:
		current = null


# ------------------------------------------------------------ registration

## A city building: its boxes in the buildings MultiMesh, its colliders (may
## be empty), its world bounds and its crush pressure (Pa).
func add_building(boxes: PackedInt32Array, bodies: Array, bounds: AABB, pressure: float, color: Color) -> void:
	var id := _b_aabb.size()
	_b_aabb.append(bounds)
	_b_boxes.append(boxes)
	_b_nodes.append([])
	_b_vols.append([])
	_b_bodies.append(bodies)
	_b_pressure.append(pressure)
	_b_color.append(color)
	_b_state.append(0)
	_b_absorbed.append(0.0)
	_b_top = maxf(_b_top, bounds.end.y)
	_grid_insert(_b_grid, bounds, BUILDING_CELL, id)


## A structure with its own meshes (`nodes`, hidden when it collapses) and
## `volumes` ([Transform3D of a unit box, colour, building-shader custom
## data (style, seed, 0, 0)]) to cut into rubble; the volume listed first is
## the one the rubble heap spreads over.
func add_structure(nodes: Array, volumes: Array, bodies: Array, bounds: AABB, pressure: float, color: Color) -> void:
	add_building(PackedInt32Array(), bodies, bounds, pressure, color)
	_b_nodes[_b_nodes.size() - 1] = nodes
	_b_vols[_b_vols.size() - 1] = volumes


## Adds box `index` (with its collider `body`, filling `extent`) to the
## building registered last: a mast on its roof.
func attach_box(index: int, body: StaticBody3D, extent: AABB) -> void:
	var id := _b_boxes.size() - 1
	var boxes := _b_boxes[id]
	boxes.append(index)
	_b_boxes[id] = boxes
	(_b_bodies[id] as Array).append(body)
	_b_aabb[id] = _b_aabb[id].merge(extent)
	_b_top = maxf(_b_top, _b_aabb[id].end.y)
	_grid_insert(_b_grid, _b_aabb[id], BUILDING_CELL, id)


func set_box_multimesh(mm: MultiMesh, source: WorldBoxes) -> void:
	_boxes = mm
	_box_src = source


## One tree: its MultiMesh, instance index, the instance transform, the
## MultiMesh node's offset, its height (m) and size scale.
func add_tree(mm: MultiMesh, index: int, xf: Transform3D, offset: Vector3, height: float, scale: float) -> void:
	var id := _t_mm.size()
	_t_mm.append(mm)
	_t_index.append(index)
	_t_xf.append(xf)
	_t_offset.append(offset)
	_t_height.append(height)
	_t_scale.append(scale)
	_t_down.append(0)
	var p := xf.origin + offset
	_grid_insert(_t_grid, AABB(p, Vector3.ZERO), TREE_CELL, id)


## WorldBoxes instance `k` is a vehicle.
func add_vehicle(k: int) -> void:
	var xf := _box_src.transform_of(k)
	var bounds := xf * AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)
	var id := _v_box.size()
	_v_box.append(k)
	_v_aabb.append(bounds)
	_v_hit.append(0)
	_grid_insert(_v_grid, bounds, VEHICLE_CELL, id)


func vehicle_count() -> int:
	return _v_box.size()


func vehicle_bounds(id: int) -> AABB:
	return _v_aabb[id]


func add_tank(bounds: AABB) -> void:
	_tank_aabb.append(bounds)
	_tank_hit.append(0)


static func _grid_insert(grid: Dictionary, bounds: AABB, cell: float, id: int) -> void:
	var x0 := floori(bounds.position.x / cell)
	var x1 := floori(bounds.end.x / cell)
	var z0 := floori(bounds.position.z / cell)
	var z1 := floori(bounds.end.z / cell)
	for x: int in range(x0, x1 + 1):
		for z: int in range(z0, z1 + 1):
			var key := Vector2i(x, z)
			if not grid.has(key):
				grid[key] = PackedInt32Array()
			var list: PackedInt32Array = grid[key]
			if list.has(id):
				continue
			list.append(id)
			grid[key] = list


func building_count() -> int:
	return _b_aabb.size()


func tree_count() -> int:
	return _t_mm.size()


## World bounds of building `id` (for tests and tools).
func building_bounds(id: int) -> AABB:
	return _b_aabb[id]


func building_state(id: int) -> int:
	return _b_state[id]


func building_has_collider(id: int) -> bool:
	return not (_b_bodies[id] as Array).is_empty()


func tank_bounds(i: int) -> AABB:
	return _tank_aabb[i]


# ------------------------------------------------------------- interaction

## Called by the aircraft every physics tick, after the structure monitor
## has read last tick's forces and before this tick's are applied.
func interact(aircraft: Aircraft, dt: float) -> void:
	_inside.clear()
	_roof_weight.clear()
	_roof_area.clear()
	_roof_part.clear()
	_part_share.clear()
	for part: AircraftPart in aircraft.parts:
		if part.sleeping:
			continue
		var origin := part.xf.origin
		var reach := part.hull_aabb.size.length() * 0.5 + 2.0
		if origin.y - reach > maxf(_b_top, 30.0):
			continue
		var v := part.lin_vel
		var speed_sq := v.length_squared()
		_part_box = _world_aabb(part)
		if origin.y - reach < 30.0 and speed_sq >= TREE_SPEED * TREE_SPEED:
			_hit_trees(aircraft, part, v)
			_hit_tanks(part, v)
		if origin.y - reach < _b_top:
			_hit_buildings(part, v, dt)
		if origin.y - reach < VEHICLE_TOP and not _v_grid.is_empty():
			_hit_vehicles(part, v, dt)
	for id: int in _inside:
		_crush_all(aircraft, id, _inside[id], dt)
	for id: int in _roof_weight:
		var area := maxf(_roof_area[id], 1.0)
		if _b_state[id] == 0 and _roof_weight[id] / area > _b_pressure[id] * ROOF_LOAD_SHARE:
			# The roof caves in and takes the building with it.
			_breach(id, _roof_part[id], Vector3.DOWN)
			_collapse(id, aircraft)


## The part's oriented hull box as a world-axis box.
func _world_aabb(part: AircraftPart) -> AABB:
	var h := part.hull_aabb
	var xf := part.xf
	var c := xf * h.get_center()
	var e := h.size * 0.5
	var b := xf.basis
	var ext := Vector3(
			absf(b.x.x) * e.x + absf(b.y.x) * e.y + absf(b.z.x) * e.z,
			absf(b.x.y) * e.x + absf(b.y.y) * e.y + absf(b.z.y) * e.z,
			absf(b.x.z) * e.x + absf(b.y.z) * e.y + absf(b.z.z) * e.z)
	return AABB(c - ext, ext * 2.0)


func _hit_buildings(part: AircraftPart, v: Vector3, dt: float) -> void:
	var speed := v.length()
	# Look one step ahead so the collider is gone before Jolt meets it.
	var ahead := _part_box.merge(AABB(_part_box.position + v * dt * 2.0, _part_box.size))
	var key := Vector2i(floori(_part_box.get_center().x / BUILDING_CELL), floori(_part_box.get_center().z / BUILDING_CELL))
	_seen.clear()
	for dx: int in range(-1, 2):
		for dz: int in range(-1, 2):
			var cell := Vector2i(key.x + dx, key.y + dz)
			if not _b_grid.has(cell):
				continue
			var list: PackedInt32Array = _b_grid[cell]
			for id: int in list:
				# A building spanning several cells is listed in each of them.
				if _seen.has(id):
					continue
				_seen[id] = true
				var bounds := _b_aabb[id]
				if _b_state[id] == 0:
					if speed < BREACH_SPEED:
						_on_roof(id, part, bounds)
						continue
					if not ahead.intersects(bounds):
						continue
					_breach(id, part, v)
				if not _part_box.intersects(bounds):
					continue
				if not _inside.has(id):
					_inside[id] = []
				(_inside[id] as Array).append([part, _part_box])
				var inter := _part_box.intersection(bounds)
				_part_share[part] = float(_part_share.get(part, 0.0)) + clampf(
						inter.get_volume() / maxf(_part_box.get_volume(), 1.0e-3) * 3.0, 0.0, 1.0)


func _hit_vehicles(part: AircraftPart, v: Vector3, dt: float) -> void:
	var near := _part_box.grow(VEHICLE_REACH)
	near = near.merge(AABB(near.position + v * dt * 3.0, near.size))
	var key := Vector2i(floori(_part_box.get_center().x / VEHICLE_CELL), floori(_part_box.get_center().z / VEHICLE_CELL))
	for dx: int in range(-1, 2):
		for dz: int in range(-1, 2):
			var cell := Vector2i(key.x + dx, key.y + dz)
			if not _v_grid.has(cell):
				continue
			for id: int in (_v_grid[cell] as PackedInt32Array):
				if _v_hit[id] == 0 and near.intersects(_v_aabb[id]):
					_knock(id)


## Vehicle `id` is about to be hit: it becomes a loose body where it stands.
func _knock(id: int) -> void:
	if rubble == null or _boxes == null:
		return
	var k := _v_box[id]
	var xf := _box_src.transform_of(k)
	var size := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
	if rubble.spawn(Transform3D(xf.basis.orthonormalized(), xf.origin), size, Vector3.ZERO, Vector3.ZERO,
			_box_src.color_of(k), _box_src.custom_of(k)) < 0:
		return
	_v_hit[id] = 1
	vehicles_hit += 1
	_hide_box(false, k)
	if record.is_valid():
		record.call(_hide_box.bind(k))


func _hide_box(_instant: bool, k: int) -> void:
	_save_box(k)
	_boxes.set_instance_transform(k, Transform3D(Basis.IDENTITY.scaled(Vector3(0.001, 0.001, 0.001)),
			(_box_saved[k][0] as Transform3D).origin))


## Adds a part lying on standing building `id`'s roof to its roof load.
func _on_roof(id: int, part: AircraftPart, bounds: AABB) -> void:
	var bottom := _part_box.position.y
	# Anywhere in the upper half: pitched roofs, roof plant and canopies.
	if bottom < bounds.position.y + bounds.size.y * 0.5 or bottom > bounds.end.y + 0.8:
		return
	var w := minf(_part_box.end.x, bounds.end.x) - maxf(_part_box.position.x, bounds.position.x)
	var d := minf(_part_box.end.z, bounds.end.z) - maxf(_part_box.position.z, bounds.position.z)
	if w <= 0.0 or d <= 0.0:
		return
	_roof_weight[id] = float(_roof_weight.get(id, 0.0)) + part.mass * 9.81
	_roof_area[id] = float(_roof_area.get(id, 0.0)) + w * d * ROOF_CONTACT
	_roof_part[id] = part


func _breach(id: int, part: AircraftPart, v: Vector3) -> void:
	_b_state[id] = 1
	for body: Variant in _b_bodies[id]:
		var sb := body as StaticBody3D
		if sb != null:
			sb.collision_layer = 0
	var at := _b_aabb[id].get_center()
	at = Vector3(clampf(part.xf.origin.x, _b_aabb[id].position.x, _b_aabb[id].end.x),
			clampf(part.xf.origin.y, _b_aabb[id].position.y, _b_aabb[id].end.y),
			clampf(part.xf.origin.z, _b_aabb[id].position.z, _b_aabb[id].end.z))
	building_breached.emit(at, v, _b_color[id])
	_blow_out(id, part, v, at)


## Facade and floor pieces knocked loose where a part breaks in: loose
## rubble around the hole, carried along with the hit. Long before a big
## building comes down, the breach shows.
func _blow_out(id: int, part: AircraftPart, v: Vector3, at: Vector3) -> void:
	if rubble == null or part == null:
		return
	var pbox := _world_aabb(part).grow(0.5)
	var parts: Array[AABB] = [pbox]
	var rng := RandomNumberGenerator.new()
	rng.seed = id * 31 + 7
	var speed := v.length()
	var dir := v / maxf(speed, 0.1)
	var r := pbox.size.length() * 0.5 + 1.0
	var col := _b_color[id].lerp(Color(0.42, 0.4, 0.37), 0.3)
	for n: int in BREACH_CHUNKS:
		var off := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.6, 1.0), rng.randf_range(-1.0, 1.0))
		off -= dir * off.dot(dir)
		if off.length_squared() < 0.01:
			continue
		off = off.normalized()
		var p := at + off * r * rng.randf_range(0.6, 1.0)
		p.y = maxf(p.y, 1.0)
		var size := Vector3(rng.randf_range(0.8, 2.2), rng.randf_range(0.3, 1.0), rng.randf_range(0.8, 2.2))
		var basis := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		if not _clear_of(parts, basis, size, p):
			continue
		var vel := v * rng.randf_range(0.3, 0.6) + off * rng.randf_range(2.0, 8.0) + Vector3.UP * rng.randf_range(1.0, 5.0)
		var spin := Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0))
		rubble.spawn(Transform3D(basis, p), size, vel, spin, col, Color(RubblePool.STYLE_RUBBLE, rng.randf(), 0.0, 0.0))


## Crushing resistance on the parts inside building `id`. Each part meets
## the building's crush pressure over its frontal area, unless another part
## ahead of it (along its motion, overlapping it side-on) has cleared the
## way: then it only gets SHADOWED of it.
func _crush_all(aircraft: Aircraft, id: int, entries: Array, dt: float) -> void:
	var bounds := _b_aabb[id]
	if _b_state[id] == 2:
		# Come down: only its heap is left to plough through (the falling
		# floors are bodies of their own). Resisted at full height, a glass
		# atrium already in pieces stopped an A320 at 90 m/s.
		bounds.size.y = bounds.size.y * RUBBLE_SHARE
	var n := entries.size()
	for i: int in n:
		var part: AircraftPart = entries[i][0]
		var box: AABB = entries[i][1]
		# Falling in through the roof: the floors it breaks slow it, at
		# ROOF_SHARE of the crushing pressure over its plan area, but only
		# while it drops faster than ROOF_SPEED (see below why never slower).
		var vy := part.lin_vel.y
		if vy < -ROOF_SPEED:
			var roof := box.intersection(bounds)
			var roof_share := roof.get_volume() / maxf(box.get_volume(), 1.0e-3)
			if roof_share > 0.0:
				var fv := _b_pressure[id] * ROOF_SHARE * _frontal_area(part, Vector3.DOWN) * clampf(roof_share * 3.0, 0.0, 1.0) / maxf(float(_part_share.get(part, 1.0)), 1.0)
				fv = minf(fv, 0.5 * part.mass * -vy / dt)
				var at_v := roof.get_center()
				part.push_force(Vector3.UP * fv, at_v)
				var ev := fv * -vy * dt
				_b_absorbed[id] += ev
				aircraft.obstacle_hit(part, at_v, Vector3.UP * fv * dt, ev, -vy)
		# Only horizontal motion is resisted: the floors in the aircraft's path
		# are smashed, so the wreck drops through them once it stops. Resisted
		# in all directions, a stopped wreck sank at 0.5 m/s, read as at rest
		# and stayed hanging inside the building.
		var v := Vector3(part.lin_vel.x, 0.0, part.lin_vel.z)
		var speed := v.length()
		if speed < 0.5:
			continue
		var overlap := box.intersection(bounds)
		var share := overlap.get_volume() / maxf(box.get_volume(), 1.0e-3)
		if share <= 0.0:
			continue
		var dir := v / speed
		var area := _frontal_area(part, dir)
		var radius := sqrt(area / PI)
		var c := box.get_center()
		var factor := 1.0
		for j: int in n:
			if j == i:
				continue
			var other: AircraftPart = entries[j][0]
			var oc: Vector3 = (entries[j][1] as AABB).get_center()
			var d := oc - c
			var ahead := d.dot(dir)
			if ahead <= 0.5:
				continue
			var side := (d - dir * ahead).length()
			if side < (radius + sqrt(_frontal_area(other, dir) / PI)) * 0.7:
				factor = SHADOWED
				break
		var f := _b_pressure[id] * area * factor * clampf(share * 3.0, 0.0, 1.0) / maxf(float(_part_share.get(part, 1.0)), 1.0)
		f = minf(f, 0.5 * part.mass * speed / dt)
		var at := overlap.get_center()
		part.push_force(dir * -f, at)
		var energy := f * speed * dt
		_b_absorbed[id] += energy
		aircraft.obstacle_hit(part, at, dir * -f * dt, energy, speed)
	if _b_state[id] == 1 and _b_absorbed[id] >= COLLAPSE_ENERGY * bounds.get_volume():
		_collapse(id, aircraft)


## Area a part presents along `dir`: its hull box, 70 % filled. Wings and
## tail surfaces are plates: the box of a swept panel with dihedral is many
## times thicker than the panel, so their thin side counts as a tenth of
## the middle one (about the thickness of the section). Taken from the box
## they stopped an A320 at 140 m/s in 20 m of a concrete-framed building.
func _frontal_area(part: AircraftPart, dir: Vector3) -> float:
	var local := dir * part.xf.basis
	var s := part.hull_aabb.size
	if part.def.kind in [PartDef.Kind.WING, PartDef.Kind.STABILIZER, PartDef.Kind.FIN]:
		var axis := s.min_axis_index()
		var mid := s[0] + s[1] + s[2] - s[axis] - s[s.max_axis_index()]
		s[axis] = minf(s[axis], 0.1 * mid)
	return 0.7 * (absf(local.x) * s.y * s.z + absf(local.y) * s.x * s.z + absf(local.z) * s.x * s.y)


func _collapse(id: int, aircraft: Aircraft) -> void:
	_b_state[id] = 2
	buildings_collapsed += 1
	if rubble != null and (_boxes != null or not (_b_nodes[id] as Array).is_empty()):
		_hide_building(false, id)
		if record.is_valid():
			record.call(_hide_building.bind(id))
		_break_up(id, aircraft)
	else:
		_show_collapse(false, id)
		if record.is_valid():
			record.call(_show_collapse.bind(id))
	building_collapsed.emit(_b_aabb[id].get_center(), _b_aabb[id].size, _b_color[id])


## Swaps building `id` for rubble blocks: a heap over its footprint, and
## blocks cut from every box above CRUSH_SHARE of its height, falling. No
## block is put where a part of the aircraft is (it has crushed that bit).
func _break_up(id: int, aircraft: Aircraft) -> void:
	var bounds := _b_aabb[id]
	var base_y := bounds.position.y
	var full := bounds.size.y
	var cut_y := base_y + full * CRUSH_SHARE
	var heap_h := full * RUBBLE_SHARE
	var parts: Array[AABB] = []
	if aircraft != null:
		# Nor in the path a part sweeps through over the next SWEEP_TIME:
		# what was there has been pushed aside. Collapsing in front of it,
		# the falling slabs stopped an A320 at 90 m/s dead in a glass atrium.
		for part: AircraftPart in aircraft.parts:
			var box := _world_aabb(part).grow(0.5)
			parts.append(box.merge(AABB(box.position + part.lin_vel * SWEEP_TIME, box.size)))
	var vols := _volumes(id)
	var volume := 0.0
	for v: Array in vols:
		var xfv: Transform3D = v[0]
		volume += xfv.basis.x.length() * xfv.basis.y.length() * xfv.basis.z.length()
	var budget := mini(RUBBLE_BLOCKS, rubble.limit / 2)
	var block := maxf(RUBBLE_MIN_BLOCK, pow(volume / float(maxi(budget, 1)), 1.0 / 3.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = id * 7919 + 13
	for n: int in vols.size():
		var xf0: Transform3D = vols[n][0]
		var col: Color = vols[n][1]
		var custom: Color = vols[n][2]
		var basis := xf0.basis.orthonormalized()
		var size := Vector3(xf0.basis.x.length(), xf0.basis.y.length(), xf0.basis.z.length())
		var dusty := col.lerp(Color(0.42, 0.4, 0.37), 0.35)
		var nx := maxi(1, roundi(size.x / block))
		var nz := maxi(1, roundi(size.z / block))
		var cx := size.x / float(nx)
		var cz := size.z / float(nz)
		if n == 0 and heap_h > 0.3:
			# The heap: the bottom floors, slumped and spread a little.
			var hx := mini(nx, 4)
			var hz := mini(nz, 4)
			for a: int in hx:
				for c: int in hz:
					var local := Vector3(((float(a) + 0.5) / float(hx) - 0.5) * size.x * 1.08, 0.0,
							((float(c) + 0.5) / float(hz) - 0.5) * size.z * 1.08)
					var h := heap_h * rng.randf_range(0.7, 1.2)
					var at := Vector3(xf0.origin.x, base_y + h * 0.5 - 0.3, xf0.origin.z) + basis * local
					var tilt := basis * Basis.from_euler(Vector3(rng.randf_range(-0.08, 0.08), 0.0, rng.randf_range(-0.08, 0.08)))
					var bsize := Vector3(size.x / float(hx) * 1.02, h, size.z / float(hz) * 1.02)
					if not _clear_of(parts, tilt, bsize, at):
						continue
					rubble.spawn(Transform3D(tilt, at), bsize, Vector3.ZERO, Vector3.ZERO, dusty,
							Color(RubblePool.STYLE_RUBBLE, custom.g, 0.0, 0.0), true)
		var bottom := xf0.origin.y - size.y * 0.5
		var top := xf0.origin.y + size.y * 0.5
		var lo := maxf(bottom, cut_y)
		if top - lo < 0.5:
			continue
		var ny := maxi(1, roundi((top - lo) / block))
		var cy := (top - lo) / float(ny)
		for b: int in ny:
			for a: int in nx:
				for c: int in nz:
					var local := Vector3((float(a) + 0.5) * cx - size.x * 0.5, 0.0, (float(c) + 0.5) * cz - size.z * 0.5)
					var at := basis * local + Vector3(xf0.origin.x, lo + (float(b) + 0.5) * cy, xf0.origin.z)
					var bsize := Vector3(cx * 0.97, maxf(cy * SLAB_SHARE, 0.5), cz * 0.97)
					if not _clear_of(parts, basis, bsize, at):
						continue
					var vel := Vector3(rng.randf_range(-0.6, 0.6), -1.5 - 0.1 * float(b), rng.randf_range(-0.6, 0.6))
					var spin := Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.1, 0.1), rng.randf_range(-0.2, 0.2))
					if rubble.spawn(Transform3D(basis, at), bsize, vel, spin, col, custom) < 0:
						return


## Building `id`'s volumes to cut into rubble: [unit-box transform, colour,
## custom data] (its MultiMesh boxes as built, or its registered volumes).
func _volumes(id: int) -> Array:
	if not (_b_vols[id] as Array).is_empty():
		return _b_vols[id]
	var out: Array = []
	for k: int in _b_boxes[id]:
		_save_box(k)
		out.append([_box_saved[k][0], _box_saved[k][1], _box_src.custom_of(k)])
	return out


## True if a box of `size` at `at` turned by `basis` overlaps none of `boxes`.
static func _clear_of(boxes: Array[AABB], basis: Basis, size: Vector3, at: Vector3) -> bool:
	var e := size * 0.5
	var ext := Vector3(
			absf(basis.x.x) * e.x + absf(basis.y.x) * e.y + absf(basis.z.x) * e.z,
			absf(basis.x.y) * e.x + absf(basis.y.y) * e.y + absf(basis.z.y) * e.z,
			absf(basis.x.z) * e.x + absf(basis.y.z) * e.y + absf(basis.z.z) * e.z)
	var box := AABB(at - ext, ext * 2.0)
	for other: AABB in boxes:
		if box.intersects(other):
			return false
	return true


## Takes building `id` off the map (its rubble blocks stand in for it).
func _hide_building(_instant: bool, id: int) -> void:
	for node: Variant in _b_nodes[id]:
		(node as Node3D).visible = false
	for k: int in _b_boxes[id]:
		_save_box(k)
		var xf0: Transform3D = _box_saved[k][0]
		_boxes.set_instance_transform(k, Transform3D(Basis.IDENTITY.scaled(Vector3(0.001, 0.001, 0.001)), xf0.origin))


## Call arguments come before bound ones: `instant` (from the recorder) first.
func _show_collapse(instant: bool, id: int) -> void:
	for node: Variant in _b_nodes[id]:
		(node as Node3D).visible = false
	for k: int in _b_boxes[id]:
		_save_box(k)
	if instant:
		_collapsing.erase(id)
		_set_collapse(id, 1.0)
	else:
		_collapsing[id] = 0.0
		set_process(true)


func _save_box(k: int) -> void:
	if _boxes != null and not _box_saved.has(k):
		_box_saved[k] = [_box_src.transform_of(k), _box_src.color_of(k)]


## Collapse progress `t` 0..1: the first box (the building's body) sinks to
## a rubble heap, everything on it (tiers, roof plant) goes at once.
func _set_collapse(id: int, t: float) -> void:
	if _boxes == null:
		return
	var boxes := _b_boxes[id]
	# Accelerating, like a progressive collapse under gravity.
	var k := clampf(t, 0.0, 1.0)
	k = k * k
	var base_y := _b_aabb[id].position.y
	for n: int in boxes.size():
		var idx := boxes[n]
		var saved: Array = _box_saved[idx]
		var xf0: Transform3D = saved[0]
		var col: Color = saved[1]
		if n == 0:
			var size := Vector3(xf0.basis.x.length(), xf0.basis.y.length(), xf0.basis.z.length())
			var full := _b_aabb[id].size.y
			var h := lerpf(full, full * RUBBLE_SHARE, k)
			var spread := 1.0 + 0.25 * k
			var xf := Transform3D(Basis(xf0.basis.x.normalized() * size.x * spread, Vector3(0.0, h, 0.0),
					xf0.basis.z.normalized() * size.z * spread), Vector3(xf0.origin.x, base_y + h * 0.5, xf0.origin.z))
			_boxes.set_instance_transform(idx, xf)
			_boxes.set_instance_color(idx, col.lerp(Color(0.38, 0.36, 0.33), k * 0.8))
		else:
			# Upper tiers and roof plant fall into the heap at once.
			_boxes.set_instance_transform(idx, Transform3D(Basis.IDENTITY.scaled(Vector3(0.001, 0.001, 0.001)),
					Vector3(xf0.origin.x, base_y, xf0.origin.z)))


func _hit_trees(aircraft: Aircraft, part: AircraftPart, v: Vector3) -> void:
	if _part_box.position.y > 16.0:
		return
	var c := _part_box.get_center()
	var x0 := floori((_part_box.position.x - 2.0) / TREE_CELL)
	var x1 := floori((_part_box.end.x + 2.0) / TREE_CELL)
	var z0 := floori((_part_box.position.z - 2.0) / TREE_CELL)
	var z1 := floori((_part_box.end.z + 2.0) / TREE_CELL)
	if (x1 - x0 + 1) * (z1 - z0 + 1) > 16:
		x0 = floori(c.x / TREE_CELL) - 1
		x1 = x0 + 2
		z0 = floori(c.z / TREE_CELL) - 1
		z1 = z0 + 2
	for x: int in range(x0, x1 + 1):
		for z: int in range(z0, z1 + 1):
			var cell := Vector2i(x, z)
			if not _t_grid.has(cell):
				continue
			var list: PackedInt32Array = _t_grid[cell]
			for id: int in list:
				if _t_down[id] == 1:
					continue
				var p := _t_xf[id].origin + _t_offset[id]
				var r := 0.6 + 0.8 * _t_scale[id]
				if p.x < _part_box.position.x - r or p.x > _part_box.end.x + r \
						or p.z < _part_box.position.z - r or p.z > _part_box.end.z + r \
						or _part_box.position.y > p.y + _t_height[id]:
					continue
				_fell(aircraft, part, id, p, v)


func _fell(aircraft: Aircraft, part: AircraftPart, id: int, p: Vector3, v: Vector3) -> void:
	_t_down[id] = 1
	trees_felled += 1
	var speed := v.length()
	var s := _t_scale[id]
	var energy := TREE_ENERGY * s * s * s
	# Energy taken out of the part: impulse E / v against its motion (no more
	# than a fifth of its momentum: a sapling cannot stop a fuselage).
	var impulse := minf(energy / maxf(speed, 1.0), part.mass * speed * 0.2)
	var at := Vector3(p.x, clampf(part.xf.origin.y, p.y + 0.5, p.y + _t_height[id] * 0.6), p.z)
	var dt := 1.0 / float(Engine.physics_ticks_per_second)
	part.push_force(v * (-impulse / maxf(speed, 1.0) / dt), at)
	aircraft.obstacle_hit(part, at, v * (-impulse / maxf(speed, 1.0)), energy, speed)
	var dir := Vector3(v.x, 0.0, v.z)
	dir = dir.normalized() if dir.length_squared() > 0.01 else Vector3.FORWARD
	_show_fall(false, id, dir)
	if record.is_valid():
		record.call(_show_fall.bind(id, dir))
	tree_felled.emit(at, v, _t_height[id])


func _show_fall(instant: bool, id: int, dir: Vector3) -> void:
	_t_down[id] = 1
	if instant:
		_falling.erase(id)
		_set_fall(id, dir, 1.0)
	else:
		_falling[id] = [0.0, dir]
		set_process(true)


## Tree `id` tipped over toward `dir` by `t` (0 standing .. 1 on the ground).
func _set_fall(id: int, dir: Vector3, t: float) -> void:
	var axis := Vector3.UP.cross(dir).normalized()
	var k := clampf(t, 0.0, 1.0)
	# Falls like a toppling pole: slow at first, fast at the end.
	var angle := (PI * 0.5 - 0.08) * k * k
	var xf := _t_xf[id]
	_t_mm[id].set_instance_transform(_t_index[id], Transform3D(Basis(axis, angle) * xf.basis, xf.origin))


func _hit_tanks(part: AircraftPart, v: Vector3) -> void:
	if v.length() < TANK_SPEED:
		return
	var grown := _part_box.grow(1.0)
	for i: int in _tank_aabb.size():
		if _tank_hit[i] == 0 and grown.intersects(_tank_aabb[i]):
			_tank_hit[i] = 1
			tanks_ruptured += 1
			var c := _tank_aabb[i].get_center()
			tank_ruptured.emit(Vector3(c.x, _tank_aabb[i].position.y + 4.0, c.z), TANK_FUEL)


func _process(delta: float) -> void:
	if _collapsing.is_empty() and _falling.is_empty():
		set_process(false)
		return
	for id: int in _collapsing.keys():
		var t: float = _collapsing[id] + delta
		_collapsing[id] = t
		_set_collapse(id, t / COLLAPSE_TIME)
		if t >= COLLAPSE_TIME:
			_collapsing.erase(id)
	for id: int in _falling.keys():
		var entry: Array = _falling[id]
		var t: float = entry[0] + delta
		entry[0] = t
		_set_fall(id, entry[1], t / TREE_FALL_TIME)
		if t >= TREE_FALL_TIME:
			_falling.erase(id)


## Puts every building and tree back as built (visual only; the replay then
## re-applies what happened before its window). Colliders stay as they are:
## the replay does not simulate.
func reset_visuals() -> void:
	_collapsing.clear()
	_falling.clear()
	if _boxes != null:
		for k: int in _box_saved:
			var saved: Array = _box_saved[k]
			_boxes.set_instance_transform(k, saved[0])
			_boxes.set_instance_color(k, saved[1])
	for id: int in _t_mm.size():
		if _t_down[id] == 1:
			_t_mm[id].set_instance_transform(_t_index[id], _t_xf[id])
	for nodes: Variant in _b_nodes:
		for node: Variant in nodes:
			(node as Node3D).visible = true
