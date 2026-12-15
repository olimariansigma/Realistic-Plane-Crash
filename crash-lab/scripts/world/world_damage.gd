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
## Only what is hit is destroyed. As parts go through a building each part
## group cuts a hole (an axis-aligned box that follows its path, `_grow_hole`),
## drawn by the damaged variant of the building shader (what lies inside a
## hole is discarded, the dark inside of the shell shows, the rim is scorched)
## and thrown off as rubble. Once the aircraft has gone quiet the rest of the
## building gets colliders again, cut into cells with none where a hole is
## (`_stand_up`), so it stands, solid, with the hole through it. A building
## collapses only when a storey has lost too much of its section
## (`_section_lost`: less than LOSS_COLLAPSE of it left): everything above
## that storey comes down (`_break_up`), the storeys below stand as a stump.
## A wide building takes a hole; a slender one (a control tower) loses its
## top, which topples the way it was hit. What is crushed lies in a low mound
## of broken concrete around the foot (drawn pieces with one static
## collider). Without a pool it settles into a drawn rubble heap.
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
## More of a breached building is giving way where the aircraft goes on in.
signal building_spalled(world_pos: Vector3, velocity: Vector3, color: Color)
signal tree_felled(world_pos: Vector3, velocity: Vector3, height: float)
signal tank_ruptured(world_pos: Vector3, fuel_kg: float)
## Whatever rested in `box` lost its support (a building came down): loose
## pieces settled there must fall again.
signal support_lost(box: AABB)

const BREACH_SPEED := 18.0
const CRUSH_GLASS := 4.5e5
const CRUSH_CONCRETE := 1.05e6
const CRUSH_BRICK := 6.0e5
const CRUSH_SHED := 1.8e5
## Energy (J per m^3 of building) that used to bring a breached building down
## whole; now only kept as the figure the absorbed-energy statistic is read
## against. A building falls by losing its section (LOSS_COLLAPSE).
const COLLAPSE_ENERGY := 1500.0
## Local damage. Each part inside a building cuts a box (see `_grow_hole`),
## its hull plus HOLE_MARGIN, stretched along its travel; a shader holds
## HOLE_SLOTS of them at once, a building at most HOLES_PER_BUILDING.
const HOLE_SLOTS := 64
## A part cuts a hole only once this share of its hull box is inside the
## building: a wing or a nose just meeting the wall crushes against it and
## cuts nothing (it used to cut a hole as big as itself the moment it touched).
const HOLE_INSIDE := 0.4
const HOLE_MARGIN := 0.45
const HOLE_RAGGED := 0.45
const HOLES_PER_BUILDING := 28
## A part that has turned this much (cosine of the angle) or gone this far
## (m) since its box started cuts a new one.
const HOLE_TURN := 0.93
const HOLE_RUN := 14.0
## A storey whose remaining solid section falls below this share loses
## everything above it.
const LOSS_COLLAPSE := 0.3
const STOREY := 3.6
## New rubble every this many metres the aircraft goes on into a building,
## at most SPALL_MAX pieces for one building.
## Rubble keeps falling out of a hole for a while after the hit: the first
## piece DRIP_FIRST seconds after it, then each gap DRIP_GAP longer than the
## one before, DRIP_MAX pieces per building (about two minutes).
const DRIP_FIRST := 0.25
const DRIP_GAP := 0.1
const DRIP_MAX := 60
const SPALL_STEP := 3.0
const SPALL_CHUNKS := 6
const SPALL_MAX := 72
## What an aircraft cuts out of a building does not vanish: for every cubic
## metre of building it ploughs through, EJECT_SOLID of it is thrown off as
## loose pieces (a building is mostly air and glass), the rest is dust. Up to
## EJECT_PER_TICK pieces a tick, EJECT_MAX per building. A piece uses its own
## volume times EJECT_BULK of the budget.
const EJECT_SOLID := 0.3
const EJECT_BULK := 6.0
const EJECT_PER_TICK := 3
const EJECT_MAX := 90
## Pieces thrown round the footprint when a building comes down (at most).
const SKIRT_MAX := 56
## A breached building stands up again (cell colliders) once nothing
## faster than QUIET_SPEED has been near it for QUIET_TICKS.
const QUIET_TICKS := 90
const QUIET_SPEED := 3.0
const CELL_SIZE := 6.0
const CELL_MAX := 100
## What a collapse is made of is created a few at a time over the following
## ticks (JOBS_PER_TICK), not all in the tick it happens: ~400 pieces and
## colliders in one tick was a 4 ms hitch on a desktop, a stutter on a phone.
const JOB_SOLID := 0
const JOB_BLOCK := 1
const JOB_HIDE := 2
const JOB_FINISH := 3
const JOBS_PER_TICK := 24
## Instances the damaged variant of the building MultiMesh can hold.
const DAMAGED_CAP := 640
const COLLAPSE_TIME := 3.5
## Rubble heap height as a share of the building's (the drawn fallback).
const RUBBLE_SHARE := 0.14
## Of the storeys that come down, this lowest share is crushed (dust and the
## mound); the ones above fall.
const CRUSH_SHARE := 0.3
## Mound peak height as a share of the height that came down (wide and
## slender buildings), and at most this (m). Collapse debris piles up to
## about a tenth of a building's height, plus what falls on it.
const HEAP_SHARE := 0.08
const HEAP_SLENDER := 0.04
const HEAP_MAX := 6.0
## Mound pieces at most, and how far the mound spreads past the walls.
const HEAP_PIECES := 90
const HEAP_SPREAD := 1.2
## A stump lower than this (m) is not left standing.
const STUMP_MIN := 2.5
## Stump columns are about this wide (m), at most STUMP_COLUMNS a side.
const STUMP_COLUMN := 5.0
const STUMP_COLUMNS := 8
## Taller than this many times its narrowest side: it topples, it does not
## pancake.
const SLENDER := 1.8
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

## CRASHLAB_PROFILE=1 prints every stage of the damage code that takes over
## 1.5 ms: each hit is a hitch on a phone, where it costs several times that.
static var _profile: bool = OS.has_environment("CRASHLAB_PROFILE")
static func _slow(label: String, t0: int) -> void:
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	if ms > 1.5:
		print("  [damage] %s %.1f ms" % [label, ms])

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
## 0 intact, 1 breached (no colliders while the aircraft is in it), 2
## collapsing/collapsed, 3 damaged and standing again (cell colliders).
var _b_state: PackedByteArray = PackedByteArray()
var _b_absorbed: PackedFloat32Array = PackedFloat32Array()
## Where and how it was breached: the hit point, the velocity, the bottom of
## the part that went in (the storeys below it stand).
var _b_hit_at: PackedVector3Array = PackedVector3Array()
var _b_hit_v: PackedVector3Array = PackedVector3Array()
var _b_hit_low: PackedFloat32Array = PackedFloat32Array()
## What of it is solid, as world boxes: its own boxes or volumes (filled in
## the first time an aircraft comes near), once down its stump and mound.
## A control tower's bounds are its 26 m base all the way up; tested
## against them, a wing passing beside the 11 m shaft met concrete and an
## A380 stopped dead.
var _b_solid: Array = []
var _b_solid_vol: PackedFloat32Array = PackedFloat32Array()
## Overlap volume found by the last `_overlap` call.
var _overlap_total: float = 0.0
var _b_grid: Dictionary = {}
## Local damage per building: its hole slots, the cell colliders it stands
## on after a hit, quiet ticks since the aircraft left it, the damaged
## MultiMesh instances its boxes were moved to, the distance into it the
## last rubble was thrown at, and how many pieces that was.
var _b_holes: Array = []
var _b_cells: Array = []
var _b_quiet: PackedInt32Array = PackedInt32Array()
var _b_dmg: Array = []
var _b_dmg_shown: PackedByteArray = PackedByteArray()
var _b_spall_at: PackedFloat32Array = PackedFloat32Array()
var _b_spall_n: PackedInt32Array = PackedInt32Array()
## Pieces dropped out of each building's holes so far, and the physics frame
## the next one is due, for the buildings that are still dripping.
var _b_drip_n: PackedInt32Array = PackedInt32Array()
## Volume of building (m^3 of ejecta still to throw) and pieces thrown, per building.
var _b_eject_vol: PackedFloat32Array = PackedFloat32Array()
var _b_eject_n: PackedInt32Array = PackedInt32Array()
var _eject_rng := RandomNumberGenerator.new()
var _dripping: Dictionary = {}
var _b_changed: PackedByteArray = PackedByteArray()
var _b_top: float = 0.0
var _boxes: MultiMesh
var _box_src: WorldBoxes
## Pristine transforms and colours of every box touched, for the replay.
var _box_saved: Dictionary = {}
# Holes (shader data and the boxes they are): the slot's owner building and
# the key (building, part group) that keeps growing it.
var _hole_a: PackedVector4Array = PackedVector4Array()
var _hole_b: PackedVector4Array = PackedVector4Array()
var _hole_x: PackedVector4Array = PackedVector4Array()
var _hole_y: PackedVector4Array = PackedVector4Array()
var _hole_z: PackedVector4Array = PackedVector4Array()
var _hole_box: Array[AABB] = []
var _hole_c: PackedVector3Array = PackedVector3Array()
var _hole_h: PackedVector3Array = PackedVector3Array()
var _hole_rot: Array[Basis] = []
var _hole_p0: PackedVector3Array = PackedVector3Array()
var _hole_b0: Array[Basis] = []
var _hole_owner: PackedInt32Array = PackedInt32Array()
var _hole_key: PackedInt32Array = PackedInt32Array()
var _hole_count: int = 0
var _hole_ring: int = 0
var _hole_keys: Dictionary = {}
var _hole_dirty: bool = false
var _hole_flush: int = -100
var _dmg_mm: MultiMesh
var _dmg_next: int = 0
var _dmg_building_mat: ShaderMaterial
var _dmg_solid_mat: ShaderMaterial
var _node_orig_mat: Dictionary = {}
## Breached buildings waiting for the aircraft to leave, and the ones it was
## near this tick.
var _jobs: Array = []
var _job_next: int = 0
var _breached: Dictionary = {}
var _touched: Dictionary = {}
var _last_aircraft: WeakRef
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
## Buildings (and airport structures) an aircraft has gone into, each once.
var buildings_hit: int = 0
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
## Sink rate above which intact floors slow a falling wreck. It was 4 m/s,
## which made it the speed the wreck fell at ("slow motion"): a free fall
## through a tower is far quicker than that.
const ROOF_SPEED := 12.0
## A part moving up or down faster than this inside a building cuts its own
## hole as it goes (the tunnel it falls through).
const HOLE_VY := 4.0
## A roof gives way under a wreck lying on it once the weight per square
## metre of contact passes this share of the building's crush pressure
## (concrete ~1.1 t/m^2, glass ~460 kg/m^2, sheds ~180 kg/m^2: several
## times their design load). Contact is a quarter of the hull boxes' plan
## overlap: a fuselage bears on a strip of its belly, not its whole width.
const ROOF_LOAD_SHARE := 0.01
const ROOF_CONTACT := 0.25
## Weight (N) and contact area (m^2) on each standing roof this tick.
var _roof_weight: Dictionary = {}
var _roof_area: Dictionary = {}
var _roof_part: Dictionary = {}
var _roof_box: Dictionary = {}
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


func _init() -> void:
	_hole_a.resize(HOLE_SLOTS)
	_hole_b.resize(HOLE_SLOTS)
	_hole_x.resize(HOLE_SLOTS)
	_hole_y.resize(HOLE_SLOTS)
	_hole_z.resize(HOLE_SLOTS)
	_hole_c.resize(HOLE_SLOTS)
	_hole_h.resize(HOLE_SLOTS)
	_hole_p0.resize(HOLE_SLOTS)
	_hole_rot.resize(HOLE_SLOTS)
	_hole_rot.fill(Basis.IDENTITY)
	_hole_b0.resize(HOLE_SLOTS)
	_hole_b0.fill(Basis.IDENTITY)
	_hole_owner.resize(HOLE_SLOTS)
	_hole_owner.fill(-1)
	_hole_key.resize(HOLE_SLOTS)
	_hole_key.fill(-1)
	_hole_box.resize(HOLE_SLOTS)
	_dmg_building_mat = ShaderMaterial.new()
	_dmg_building_mat.shader = load("res://shaders/world_building_damaged.gdshader") as Shader
	_dmg_solid_mat = ShaderMaterial.new()
	_dmg_solid_mat.shader = load("res://shaders/world_solid_damaged.gdshader") as Shader
	set_physics_process(false)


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
	_b_hit_at.append(bounds.get_center())
	_b_hit_v.append(Vector3.DOWN)
	_b_hit_low.append(bounds.position.y)
	_b_solid.append([])
	_b_solid_vol.append(0.0)
	_b_holes.append(PackedInt32Array())
	_b_cells.append(null)
	_b_quiet.append(0)
	_b_dmg.append(PackedInt32Array())
	_b_dmg_shown.append(0)
	_b_spall_at.append(0.0)
	_b_spall_n.append(0)
	_b_drip_n.append(0)
	_b_eject_vol.append(0.0)
	_b_eject_n.append(0)
	_b_changed.append(0)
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
	_make_damaged_layer()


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


## Holes punched in building `id` so far.
func building_holes(id: int) -> int:
	var n := 0
	for slot: int in _b_holes[id]:
		if _hole_owner[slot] == id:
			n += 1
	return n


## The cell colliders building `id` stands on after a hit, or null.
func building_cells(id: int) -> StaticBody3D:
	var body := _b_cells[id] as StaticBody3D
	return body if body != null and is_instance_valid(body) else null


func building_has_collider(id: int) -> bool:
	return not (_b_bodies[id] as Array).is_empty()


func tank_bounds(i: int) -> AABB:
	return _tank_aabb[i]


# ------------------------------------------------------------- interaction

## Called by the aircraft every physics tick, after the structure monitor
## has read last tick's forces and before this tick's are applied.
func interact(aircraft: Aircraft, dt: float) -> void:
	_last_aircraft = weakref(aircraft)
	_inside.clear()
	_roof_weight.clear()
	_roof_area.clear()
	_roof_part.clear()
	_roof_box.clear()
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
	var tc := Time.get_ticks_usec()
	for id: int in _inside:
		_crush_all(aircraft, id, _inside[id], dt)
	if _profile:
		_slow("crush_all (all buildings)", tc)
	for id: int in _roof_weight:
		var area := maxf(_roof_area[id], 1.0)
		if (_b_state[id] == 0 or _b_state[id] == 3) and _roof_weight[id] / area > _b_pressure[id] * ROOF_LOAD_SHARE:
			# The floors under the wreck give way: a shaft of its footprint.
			_cave_in(id, _roof_part[id], _roof_box[id])
	var t0 := Time.get_ticks_usec()
	_flush_holes()
	if _profile:
		_slow("flush_holes", t0)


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
				if _b_state[id] == 1 and speed > QUIET_SPEED and _part_box.grow(6.0).intersects(bounds):
					_touched[id] = true
				if _b_state[id] == 0 or _b_state[id] == 3:
					if speed < BREACH_SPEED:
						_on_roof(id, part, bounds)
						continue
					if not ahead.intersects(bounds) or not _touches(id, ahead):
						continue
					_breach(id, part, v)
				if not _part_box.intersects(bounds):
					continue
				_overlap(id, _part_box)
				if _overlap_total <= 0.0:
					continue
				if not _inside.has(id):
					_inside[id] = []
				(_inside[id] as Array).append([part, _part_box])
				_part_share[part] = float(_part_share.get(part, 0.0)) + clampf(
						_overlap_total / maxf(_part_box.get_volume(), 1.0e-3) * 3.0, 0.0, 1.0)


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
	_roof_box[id] = (_roof_box[id] as AABB).merge(_part_box) if _roof_box.has(id) else _part_box


func _breach(id: int, part: AircraftPart, v: Vector3) -> void:
	if _b_state[id] == 0:
		buildings_hit += 1
	if _b_state[id] == 3:
		_free_cells(id)
	_b_state[id] = 1
	_breached[id] = true
	_b_quiet[id] = 0
	_b_spall_at[id] = 0.0
	set_physics_process(true)
	var t0 := Time.get_ticks_usec()
	_show_damaged_once(id)
	if _profile:
		_slow("show_damaged", t0)
	for body: Variant in _b_bodies[id]:
		var sb := body as StaticBody3D
		if sb != null:
			sb.collision_layer = 0
	var at := _b_aabb[id].get_center()
	at = Vector3(clampf(part.xf.origin.x, _b_aabb[id].position.x, _b_aabb[id].end.x),
			clampf(part.xf.origin.y, _b_aabb[id].position.y, _b_aabb[id].end.y),
			clampf(part.xf.origin.z, _b_aabb[id].position.z, _b_aabb[id].end.z))
	_b_hit_at[id] = at
	_b_hit_v[id] = v
	_b_hit_low[id] = _world_aabb(part).position.y if part != null else _b_aabb[id].position.y
	building_breached.emit(at, v, _b_color[id])
	var t1 := Time.get_ticks_usec()
	_blow_out(id, part, v, at)
	if _profile:
		_slow("blow_out", t1)


## Facade and floor pieces knocked loose where a part breaks in: loose
## rubble around the hole, carried along with the hit. Long before a big
## building comes down, the breach shows.
func _blow_out(id: int, part: AircraftPart, v: Vector3, at: Vector3, count: int = BREACH_CHUNKS) -> void:
	if rubble == null or part == null:
		return
	var pbox := _world_aabb(part).grow(0.5)
	var parts := _aircraft_boxes()
	parts.append(pbox)
	var rng := RandomNumberGenerator.new()
	rng.seed = id * 31 + 7 + _b_spall_n[id] * 977
	var speed := v.length()
	var dir := v / maxf(speed, 0.1)
	var r := pbox.size.length() * 0.5 + 1.0
	var face := _entry_normal(id)
	var col := _b_color[id].lerp(Color(0.42, 0.4, 0.37), 0.3)
	for n: int in count:
		var off := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.6, 1.0), rng.randf_range(-1.0, 1.0))
		off -= dir * off.dot(dir)
		if off.length_squared() < 0.01:
			continue
		off = off.normalized()
		var p := at + off * r * rng.randf_range(0.6, 1.0)
		p.y = maxf(p.y, 1.0)
		var size := Vector3(rng.randf_range(0.8, 2.2), rng.randf_range(0.3, 1.0), rng.randf_range(0.8, 2.2))
		if rng.randf() < 0.5:
			size = Vector3(rng.randf_range(0.35, 1.0), rng.randf_range(0.2, 0.6), rng.randf_range(0.35, 1.0))
		var basis := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		if not _clear_of(parts, basis, size, p):
			continue
		# Out of the opening and down the facade: most of the aircraft's own
		# speed went into the building, not into what it knocked loose.
		var vel := v * rng.randf_range(0.04, 0.15) + face * rng.randf_range(3.0, 9.0) + off * rng.randf_range(1.0, 5.0) + Vector3.UP * rng.randf_range(0.5, 4.0)
		if count == BREACH_CHUNKS and n % 2 == 0:
			# Half of the first burst is carried in with the aircraft.
			vel = v * rng.randf_range(0.3, 0.6) + off * rng.randf_range(2.0, 8.0) + Vector3.UP * rng.randf_range(1.0, 5.0)
		var spin := Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0))
		rubble.spawn(Transform3D(basis, p), size, vel, spin, col, Color(RubblePool.STYLE_RUBBLE, rng.randf(), 0.0, 0.0))


## What the parts inside building `id` cut out of it, as loose pieces: from the
## part moving fastest, round its hull, thrown out sideways and carried on
## along with it. A mix of small chunks, ordinary ones and the odd slab. They
## fly on the debris layer (the airframe shoves them, they do not stop it: the
## crush pressure already charged for them) and break up on landing.
func _eject(id: int, entries: Array) -> void:
	if rubble == null:
		return
	var best: AircraftPart = null
	var box := AABB()
	var fastest := 3.0
	for e: Array in entries:
		var part: AircraftPart = e[0]
		var speed := part.lin_vel.length()
		if speed > fastest:
			fastest = speed
			best = part
			box = e[1]
	if best == null:
		return
	var rng := _eject_rng
	var parts := _aircraft_boxes()
	var v := best.lin_vel
	var dir := v / fastest
	var ref := Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT
	var side := dir.cross(ref).normalized()
	var up := side.cross(dir).normalized()
	var reach := box.size.length() * 0.2 + 1.0
	var col := _b_color[id].lerp(Color(0.42, 0.4, 0.37), 0.3)
	var tries := 0
	var made := 0
	while _b_eject_vol[id] > 1.0 and made < EJECT_PER_TICK and tries < EJECT_PER_TICK * 2 and _b_eject_n[id] < EJECT_MAX:
		tries += 1
		var roll := rng.randf()
		var size: Vector3
		if roll < 0.55:
			size = Vector3(rng.randf_range(0.35, 0.9), rng.randf_range(0.2, 0.5), rng.randf_range(0.35, 0.9))
		elif roll < 0.9:
			size = Vector3(rng.randf_range(0.8, 1.8), rng.randf_range(0.3, 0.8), rng.randf_range(0.8, 1.8))
		else:
			size = Vector3(rng.randf_range(1.6, 3.0), rng.randf_range(0.4, 0.9), rng.randf_range(1.6, 3.0))
		_b_eject_vol[id] -= size.x * size.y * size.z * EJECT_BULK
		var ang := rng.randf() * TAU
		var radial := side * cos(ang) + up * sin(ang)
		var p := box.get_center() + radial * reach * rng.randf_range(1.0, 1.7) + dir * rng.randf_range(-0.2, 0.4) * box.size.length()
		p.y = maxf(p.y, 0.8)
		var basis := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		if not _clear_of(parts, basis, size, p):
			continue
		var vel := dir * fastest * rng.randf_range(0.15, 0.55) + radial * rng.randf_range(3.0, 11.0) + Vector3.UP * rng.randf_range(0.0, 4.0)
		var spin := Vector3(rng.randf_range(-4.0, 4.0), rng.randf_range(-4.0, 4.0), rng.randf_range(-4.0, 4.0))
		rubble.spawn(Transform3D(basis, p), size, vel, spin, col.darkened(rng.randf_range(-0.1, 0.2)),
				Color(RubblePool.STYLE_RUBBLE, rng.randf(), 0.0, 0.0), false, true, true)
		_b_eject_n[id] += 1
		made += 1
	# The budget is not banked past a couple of pieces: a full pool throws nothing.
	_b_eject_vol[id] = minf(_b_eject_vol[id], 12.0)


## Outward direction of the face of building `id` the aircraft went in
## through (the nearest side face or roof to the point it first hit).
func _entry_normal(id: int) -> Vector3:
	var b := _b_aabb[id]
	var p: Vector3 = _b_hit_at[id]
	var best := Vector3.UP
	var d := b.end.y - p.y
	var sides := [
		[p.x - b.position.x, Vector3.LEFT], [b.end.x - p.x, Vector3.RIGHT],
		[p.z - b.position.z, Vector3.FORWARD], [b.end.z - p.z, Vector3.BACK]]
	for side: Array in sides:
		if side[0] < d:
			d = side[0]
			best = side[1]
	return best


## Crushing resistance on the parts inside building `id`. Each part meets
## the building's crush pressure over its frontal area, unless another part
## ahead of it (along its motion, overlapping it side-on) has cleared the
## way: then it only gets SHADOWED of it.
func _crush_all(aircraft: Aircraft, id: int, entries: Array, dt: float) -> void:
	# Once down only its stump and mound are left to plough through (the
	# falling floors are bodies of their own; see `_solid_of`).
	var n := entries.size()
	for i: int in n:
		var part: AircraftPart = entries[i][0]
		var box: AABB = entries[i][1]
		# Falling in through the roof: the floors it breaks slow it, at
		# ROOF_SHARE of the crushing pressure over its plan area, but only
		# while it drops faster than ROOF_SPEED (see below why never slower).
		var vy := part.lin_vel.y
		if vy < -ROOF_SPEED:
			var roof := _overlap(id, box)
			var roof_share := _overlap_total / maxf(box.get_volume(), 1.0e-3)
			if roof_share > 0.0:
				# Only the floor still under the part resists: in a shaft it
				# has cut itself (or a cave-in's) there is nothing to break.
				var cover := _floor_cover(id, box)
				var fv := _b_pressure[id] * ROOF_SHARE * _frontal_area(part, Vector3.DOWN) * clampf(roof_share * 3.0, 0.0, 1.0) * cover / maxf(float(_part_share.get(part, 1.0)), 1.0)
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
		var overlap := _overlap(id, box)
		var share := _overlap_total / maxf(box.get_volume(), 1.0e-3)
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
		_b_eject_vol[id] += area * speed * dt * factor * clampf(share * 3.0, 0.0, 1.0) * EJECT_SOLID
		var at := overlap.get_center()
		part.push_force(dir * -f, at)
		var energy := f * speed * dt
		_b_absorbed[id] += energy
		aircraft.obstacle_hit(part, at, dir * -f * dt, energy, speed)
	if _b_eject_vol[id] > 1.0 and _b_eject_n[id] < EJECT_MAX:
		_eject(id, entries)
	if _b_state[id] == 1:
		for i: int in n:
			var part: AircraftPart = entries[i][0]
			if Vector2(part.lin_vel.x, part.lin_vel.z).length() > QUIET_SPEED or absf(part.lin_vel.y) > HOLE_VY:
				var inside := entries[i][1] as AABB
				_overlap(id, inside)
				if _overlap_total >= inside.get_volume() * HOLE_INSIDE:
					_grow_hole(id, part, inside)
		# Has it lost the section that holds the rest up?
		if _b_changed[id] == 1 and (Engine.get_physics_frames() + id) % 6 == 0:
			_b_changed[id] = 0
			var t0 := Time.get_ticks_usec()
			var lost := _section_lost(id)
			if _profile:
				_slow("section_lost", t0)
			if lost < INF:
				_collapse(id, aircraft, lost)


## Share (0.1 .. 1) of the floor under `box` that is still there: four
## points just below it, each missing from every hole of building `id` counts
## as floor. A wreck falling through the tunnel it cut meets none; one that
## has just dropped onto a roof meets all of it. Never quite zero, a shaft's
## floors below the cut are still rubble.
func _floor_cover(id: int, box: AABB) -> float:
	var y := box.position.y - 0.35
	var open := 0
	var list: PackedInt32Array = _b_holes[id]
	for k: int in 4:
		var p := Vector3(
				box.position.x + box.size.x * (0.25 if k % 2 == 0 else 0.75), y,
				box.position.z + box.size.z * (0.25 if k < 2 else 0.75))
		for slot: int in list:
			if _hole_owner[slot] == id and _hole_has_point(slot, p):
				open += 1
				break
	return maxf(1.0 - float(open) * 0.25, 0.1)


## Building `id`'s solid volumes as world boxes (see `_b_solid`).
func _solid_of(id: int) -> Array:
	var solid: Array = _b_solid[id]
	if not solid.is_empty():
		return solid
	if (_b_vols[id] as Array).is_empty() and (_box_src == null or _boxes == null or _b_boxes[id].is_empty()):
		solid.append(_b_aabb[id])
	else:
		for v: Array in _volumes(id):
			var xf: Transform3D = v[0]
			solid.append(xf * AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE))
	var volume := 0.0
	for box: AABB in solid:
		volume += box.get_volume()
	_b_solid_vol[id] = volume
	return solid


## True if `box` overlaps building `id`'s solid volumes.
func _touches(id: int, box: AABB) -> bool:
	for b: AABB in _solid_of(id):
		if box.intersects(b):
			return true
	return false


## The largest overlap of `box` with building `id`'s solid volumes; the
## total overlapping volume goes to `_overlap_total`.
func _overlap(id: int, box: AABB) -> AABB:
	var best := AABB()
	_overlap_total = 0.0
	for b: AABB in _solid_of(id):
		if not box.intersects(b):
			continue
		var inter := box.intersection(b)
		var vol := inter.get_volume()
		_overlap_total += vol
		if vol >= best.get_volume():
			best = inter
	return best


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


func _collapse(id: int, aircraft: Aircraft, lost_at: float = -1.0e9) -> void:
	_free_cells(id)
	_breached.erase(id)
	_b_state[id] = 2
	buildings_collapsed += 1
	if rubble != null and (_boxes != null or not (_b_nodes[id] as Array).is_empty()):
		var t0 := Time.get_ticks_usec()
		_break_up(id, aircraft, lost_at)
		if _profile:
			_slow("break_up", t0)
		var box := _b_aabb[id].grow(2.0)
		box.size.y += 4.0
		rubble.wake_in(box)
		support_lost.emit(box)
	else:
		_show_collapse(false, id)
		if record.is_valid():
			record.call(_show_collapse.bind(id))
		var heap := _b_aabb[id]
		heap.size.y *= RUBBLE_SHARE
		_b_solid[id] = [heap]
	building_collapsed.emit(_b_aabb[id].get_center(), _b_aabb[id].size, _b_color[id])


## Swaps building `id` for what is left of it. The storeys below the bottom
## of the part that broke in stand as a stump, cut into columns, with no
## column where the aircraft is or is heading (it ploughs a tunnel against
## the crush pressure, not into a wall). Above the stump a wide building
## pancakes: the lowest CRUSH_SHARE of what comes down is crushed into the
## mound, the floors above drop as blocks that break up on whatever they
## land on. A slender one topples about the far edge of its stump, the way
## it was hit, in big pieces. A roof caving in leaves no stump. Stump and
## mound are drawn pieces with one static collider between them.
func _break_up(id: int, aircraft: Aircraft, lost_at: float = -1.0e9) -> void:
	var bounds := _b_aabb[id]
	var base_y := bounds.position.y
	var full := bounds.size.y
	var hit_v := _b_hit_v[id]
	var flat := Vector3(hit_v.x, 0.0, hit_v.z)
	var speed := hit_v.length()
	var dir := flat.normalized() if flat.length_squared() > 1.0 else Vector3.ZERO
	var stump_top := base_y
	if lost_at > -1.0e8:
		# The section gave out at this height: what is below stands.
		stump_top = clampf(lost_at - 0.5, base_y, base_y + full * 0.85)
	elif dir != Vector3.ZERO and flat.length() > absf(hit_v.y):
		stump_top = clampf(_b_hit_low[id] - 0.5, base_y, base_y + full * 0.8)
	if stump_top - base_y < STUMP_MIN:
		stump_top = base_y
	var slender := full > SLENDER * minf(bounds.size.x, bounds.size.z)
	var fallen := bounds.end.y - stump_top
	var cut_y := stump_top if slender else stump_top
	var peak := clampf(fallen * (HEAP_SLENDER if slender else HEAP_SHARE), 0.5, HEAP_MAX)
	_solid_of(id)
	# From now on it resists as its stump and mound.
	var after: Array = []
	var spread := Vector3(bounds.size.x * HEAP_SPREAD, peak, bounds.size.z * HEAP_SPREAD)
	after.append(AABB(Vector3(bounds.get_center().x, base_y, bounds.get_center().z) - Vector3(spread.x, 0.0, spread.z) * 0.5, spread))
	var keep_out := _keep_out(bounds, aircraft)
	var now: Array[AABB] = keep_out[0]
	var parts: Array[AABB] = keep_out[1]
	var carry: PackedVector3Array = keep_out[2]
	var carry_mass: PackedFloat32Array = keep_out[3]
	var paths: Array = keep_out[4]
	var vols := _volumes(id)
	var falling := 0.0
	for v: Array in vols:
		var xfv: Transform3D = v[0]
		var sz := Vector3(xfv.basis.x.length(), xfv.basis.y.length(), xfv.basis.z.length())
		falling += sz.x * sz.z * maxf(xfv.origin.y + sz.y * 0.5 - maxf(xfv.origin.y - sz.y * 0.5, cut_y), 0.0)
	var budget := mini(RUBBLE_BLOCKS, rubble.limit / 2)
	var block := maxf(RUBBLE_MIN_BLOCK, pow(falling / float(maxi(budget, 1)), 1.0 / 3.0))
	var rng := RandomNumberGenerator.new()
	rng.seed = id * 7919 + 13
	var heap := StaticBody3D.new()
	heap.name = "Heap%d" % id
	heap.collision_layer = 1
	heap.collision_mask = 0
	heap.physics_material_override = rubble.material()
	add_child(heap)
	heap.global_transform = Transform3D.IDENTITY
	# Toppling: about the far edge of the stump, the top going the way the
	# hit went (a stack of separate pieces, so it breaks up as it goes over).
	var pivot := Vector3(bounds.get_center().x, stump_top, bounds.get_center().z)
	var omega := Vector3.ZERO
	if slender and dir != Vector3.ZERO:
		pivot += dir * 0.5 * (absf(dir.x) * bounds.size.x + absf(dir.z) * bounds.size.z)
		omega = Vector3.UP.cross(dir) * clampf(0.2 + speed * 0.003, 0.2, 0.6)
	# Stump outlines, for the mound to lie on: [transform, size, top].
	var stumps: Array = []
	for n: int in vols.size():
		var xf0: Transform3D = vols[n][0]
		var col: Color = vols[n][1]
		var custom: Color = vols[n][2]
		var basis := xf0.basis.orthonormalized()
		var size := Vector3(xf0.basis.x.length(), xf0.basis.y.length(), xf0.basis.z.length())
		var bottom := xf0.origin.y - size.y * 0.5
		var top := xf0.origin.y + size.y * 0.5
		# The facade the building shader draws on this box: whole window
		# columns and whole floors, so every piece cut along them keeps the
		# windows exactly as they were (cut anywhere, the shader fits a new
		# grid to each piece and the building turns into a different one).
		var style := int(floorf(custom.r + 0.5))
		var wall_x := _facade(style, custom.g, size.x, size.y, custom.a > 0.5)
		var wall_z := _facade(style, custom.g, size.z, size.y, custom.a > 0.5)
		var cw_x: float = wall_x[0]
		var cw_z: float = wall_z[0]
		var cols_x: int = wall_x[1]
		var cols_z: int = wall_z[1]
		var fhe: float = wall_x[2]
		var floors: int = wall_x[3]
		var band: float = wall_x[4]
		var low_custom := Color(custom.r, custom.g, custom.b, 2.0 if band > 0.0 else 0.0)
		var up_custom := Color(custom.r, custom.g, custom.b, 0.0)
		if bottom < stump_top - 0.5:
			# Standing columns, the top of each broken off a floor or so
			# unevenly.
			var h := minf(top, stump_top) - bottom
			var stump_floors := floori((h - band) / fhe)
			if stump_floors >= 1:
				var stump_h := band + float(stump_floors) * fhe
				stumps.append([xf0, size, bottom + stump_h])
				var standing := xf0 * AABB(Vector3(-0.5, -0.5, -0.5), Vector3.ONE)
				standing.size.y = stump_h + (peak if top > stump_top else 0.0)
				after.append(standing)
				var runs_x := _runs(cols_x, maxi(1, roundi(STUMP_COLUMN / cw_x)))
				var runs_z := _runs(cols_z, maxi(1, roundi(STUMP_COLUMN / cw_z)))
				var done_x := 0
				for kx: int in runs_x.size():
					var done_z := 0
					for kz: int in runs_z.size():
						var cx := float(runs_x[kx]) * cw_x
						var cz := float(runs_z[kz]) * cw_z
						var nfl := stump_floors
						if top > stump_top and nfl >= 2 and rng.randf() < 0.6:
							nfl -= 1
						# Broken off unevenly: some columns a floor or two lower,
						# a few gone to the ground, not a waffle of equal squares.
						var broken_roll := rng.randf()
						if broken_roll < 0.12:
							nfl = 0
						elif broken_roll < 0.5 and nfl >= 2:
							nfl -= rng.randi_range(1, mini(3, nfl - 1))
						var local := Vector3((float(done_x) * cw_x + cx * 0.5) - size.x * 0.5, 0.0,
								(float(done_z) * cw_z + cz * 0.5) - size.z * 0.5)
						var foot := basis * local + Vector3(xf0.origin.x, bottom, xf0.origin.z)
						# Broken off below where the aircraft is or goes.
						var room := _free_below(parts, paths, basis, Vector3(cx, stump_h, cz), foot) - bottom - 0.3
						nfl = mini(nfl, floori((room - band) / fhe))
						done_z += runs_z[kz]
						if nfl < 1:
							continue
						var ch := band + float(nfl) * fhe
						_jobs.append([JOB_SOLID, heap, Transform3D(basis, foot + Vector3(0.0, ch * 0.5, 0.0)),
								Vector3(cx, ch, cz), col, low_custom])
					done_x += runs_x[kx]
		# What falls: whole floors from the first one above the cut.
		var first := 0
		if cut_y > bottom + band + 0.01:
			first = ceili((cut_y - bottom - band) / fhe)
		if first >= floors:
			continue
		var target_x := maxi(1, roundi(block / cw_x))
		var target_z := maxi(1, roundi(block / cw_z))
		var target_f := maxi(1, roundi(block / fhe))
		if slender:
			# A few big pieces: storey-high drums of the shaft, the cab whole.
			var seg := clampf(minf(size.x, size.z), 3.0, 14.0)
			target_x = maxi(1, roundi(seg * 1.5 / cw_x))
			target_z = maxi(1, roundi(seg * 1.5 / cw_z))
			target_f = maxi(1, roundi(seg / fhe))
		var runs_x := _runs(cols_x, target_x)
		var runs_z := _runs(cols_z, target_z)
		var runs_f := _runs(floors - first, target_f)
		var done_f := first
		for b: int in runs_f.size():
			var with_band := first == 0 and band > 0.0 and b == 0
			var y0 := bottom + (0.0 if with_band else band + float(done_f) * fhe)
			var hgt := float(runs_f[b]) * fhe + (band if with_band else 0.0)
			var piece_custom := low_custom if with_band else up_custom
			var done_x := 0
			for kx: int in runs_x.size():
				var cx := float(runs_x[kx]) * cw_x
				var done_z := 0
				for kz: int in runs_z.size():
					var cz := float(runs_z[kz]) * cw_z
					var local := Vector3((float(done_x) * cw_x + cx * 0.5) - size.x * 0.5, 0.0,
							(float(done_z) * cw_z + cz * 0.5) - size.z * 0.5)
					var at := basis * local + Vector3(xf0.origin.x, y0 + hgt * 0.5, xf0.origin.z)
					var bsize := Vector3(cx * 0.97, hgt * 0.98, cz * 0.97)
					done_z += runs_z[kz]
					# Where a part is now it has crushed it; where one is about
					# to be, the piece goes along with it.
					if not _clear_of(now, basis, bsize, at):
						continue
					var vel: Vector3
					var spin: Vector3
					var struck := false
					if omega != Vector3.ZERO:
						vel = omega.cross(at - pivot) + dir * clampf(speed * 0.04, 0.0, 3.0) \
								+ Vector3(rng.randf_range(-0.3, 0.3), 0.0, rng.randf_range(-0.3, 0.3))
						spin = omega + Vector3(rng.randf_range(-0.05, 0.05), rng.randf_range(-0.05, 0.05), rng.randf_range(-0.05, 0.05))
					else:
						# Dropping, carried a little the way the hit pushed.
						vel = Vector3(rng.randf_range(-0.6, 0.6), -1.5 - 0.1 * float(b), rng.randf_range(-0.6, 0.6)) \
								+ dir * clampf(speed * 0.02, 0.0, 2.0)
						spin = Vector3(rng.randf_range(-0.2, 0.2), rng.randf_range(-0.1, 0.1), rng.randf_range(-0.2, 0.2))
					var hit := _first_hit(parts, basis, bsize, at)
					if hit >= 0:
						struck = true
						# Struck: momentum shared with the part (a wing clipping
						# a tower cab knocks it along, it does not stop the wing).
						var m := clampf(RubblePool.DENSITY * bsize.x * bsize.y * bsize.z, RubblePool.MIN_MASS, RubblePool.MAX_MASS)
						vel += carry[hit] * (carry_mass[hit] / (carry_mass[hit] + m))
					_jobs.append([JOB_BLOCK, Transform3D(basis, at), bsize, vel, spin, col, piece_custom, struck])
			done_f += runs_f[b]
	_mound(id, heap, stumps, peak, parts, paths, rng)
	_skirt(id, now, rng)
	_b_solid[id] = after
	# The building itself goes once its pieces are in place, so there is no
	# gap between it going and them appearing.
	_jobs.append([JOB_HIDE, id])
	_jobs.append([JOB_FINISH, heap])
	set_physics_process(true)


## The window grid world_building.gdshader gives a face `width` m wide on a
## box `h` m high, so a piece cut along it keeps it: [window width, columns,
## floor height, floors, ground-floor band height]. The same rules as the
## shader's fragment().
static func _facade(style: int, seed: float, width: float, h: float, band_flag: bool) -> Array:
	var band := 4.5 if band_flag and h > 12.0 else 0.0
	var fh := lerpf(3.0, 3.6, fposmod(seed * 13.7, 1.0))
	var cwt := 1.7
	if style == 1:
		cwt = 3.0
	elif style == 2:
		cwt = 2.8
	elif style > 4:
		cwt = 5.0
	cwt *= lerpf(0.9, 1.3, fposmod(seed * 5.1, 1.0))
	var columns := maxi(1, floori(width / cwt + 0.5))
	var floors := maxi(1, floori((h - band) / fh + 0.5))
	return [width / float(columns), columns, (h - band) / float(floors), floors, band]


## `n` cells split into runs of about `target` cells.
static func _runs(n: int, target: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var k := maxi(1, roundi(float(n) / float(maxi(target, 1))))
	k = mini(k, n)
	for i: int in k:
		out.append(n / k + (1 if i < n % k else 0))
	return out


## The crushed storeys: a low mound of broken concrete, highest in the
## middle, spreading past the walls, lying on the stump where there is one.
func _mound(id: int, heap: StaticBody3D, stumps: Array, peak: float, parts: Array[AABB], paths: Array,
		rng: RandomNumberGenerator) -> void:
	var bounds := _b_aabb[id]
	var c := bounds.get_center()
	var ex := bounds.size.x * 0.5 * HEAP_SPREAD
	var ez := bounds.size.z * 0.5 * HEAP_SPREAD
	var dusty := _b_color[id].lerp(Color(0.42, 0.4, 0.37), 0.5)
	var want := clampi(int(ex * ez * 0.4), 10, HEAP_PIECES)
	var pieces := 0
	var tries := 0
	while pieces < want and tries < want * 4:
		tries += 1
		var u := rng.randf_range(-1.0, 1.0)
		var w := rng.randf_range(-1.0, 1.0)
		var r2 := u * u + w * w
		if r2 > 1.0:
			continue
		var h := peak * (1.0 - r2) * rng.randf_range(0.6, 1.1)
		if h < 0.3:
			continue
		var p := Vector3(c.x + u * ex, 0.0, c.z + w * ez)
		var ground := bounds.position.y
		for st: Array in stumps:
			var sxf: Transform3D = st[0]
			var ssize: Vector3 = st[1]
			var local := sxf.basis.orthonormalized().inverse() * (p - Vector3(sxf.origin.x, 0.0, sxf.origin.z))
			if absf(local.x) < ssize.x * 0.5 and absf(local.z) < ssize.z * 0.5:
				ground = maxf(ground, st[2])
		var layers := maxi(1, ceili(h / 1.6))
		var lh := h / float(layers)
		for layer: int in layers:
			var s := Vector3(rng.randf_range(1.2, 3.2), lh * rng.randf_range(1.1, 1.5), rng.randf_range(1.2, 3.2))
			var basis := Basis.from_euler(Vector3(rng.randf_range(-0.3, 0.3), rng.randf() * TAU, rng.randf_range(-0.3, 0.3)))
			var at := Vector3(p.x + rng.randf_range(-0.4, 0.4), ground + (float(layer) + 0.5) * lh - 0.15,
					p.z + rng.randf_range(-0.4, 0.4))
			if _blocked(parts, paths, basis, s, at):
				break
			_solid(heap, Transform3D(basis, at), s, dusty.darkened(rng.randf_range(-0.15, 0.2)),
					Color(RubblePool.STYLE_RUBBLE, rng.randf(), 0.0, 0.0))
			pieces += 1


## Pieces thrown out round the footprint when a building comes down: the
## collapse sprays, it does not just sag. Queued like the rest (`_jobs`).
func _skirt(id: int, now: Array[AABB], rng: RandomNumberGenerator) -> void:
	var b := _b_aabb[id]
	var c := b.get_center()
	var count := clampi(int((b.size.x + b.size.z) * 0.8), 12, SKIRT_MAX)
	var col := _b_color[id].lerp(Color(0.42, 0.4, 0.37), 0.45)
	for n: int in count:
		var ang := rng.randf() * TAU
		var dir := Vector3(cos(ang), 0.0, sin(ang))
		var t := 1.0 / maxf(absf(dir.x) / maxf(b.size.x * 0.5, 0.1), absf(dir.z) / maxf(b.size.z * 0.5, 0.1))
		var p := Vector3(c.x, 0.0, c.z) + dir * t * rng.randf_range(0.6, 1.0)
		p.y = b.position.y + rng.randf_range(1.0, clampf(b.size.y * 0.4, 2.0, 14.0))
		var size := Vector3(rng.randf_range(0.4, 1.6), rng.randf_range(0.25, 0.8), rng.randf_range(0.4, 1.6))
		var basis := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		if not _clear_of(now, basis, size, p):
			continue
		var vel := dir * rng.randf_range(3.0, 11.0) + Vector3.UP * rng.randf_range(1.0, 6.0)
		var spin := Vector3(rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0), rng.randf_range(-3.0, 3.0))
		_jobs.append([JOB_BLOCK, Transform3D(basis, p), size, vel, spin, col.darkened(rng.randf_range(-0.1, 0.2)),
				Color(RubblePool.STYLE_RUBBLE, rng.randf(), 0.0, 0.0), false])


## A drawn rubble piece with a box in the heap's collider (queued: see `_jobs`).
func _solid(heap: StaticBody3D, xf: Transform3D, size: Vector3, color: Color, custom: Color) -> void:
	_jobs.append([JOB_SOLID, heap, xf, size, color, custom])


func _solid_now(heap: StaticBody3D, xf: Transform3D, size: Vector3, color: Color, custom: Color) -> void:
	rubble.leave(xf, size, color, custom)
	var shape := BoxShape3D.new()
	shape.size = size
	var cs := CollisionShape3D.new()
	cs.shape = shape
	cs.transform = xf
	heap.add_child(cs)


## Where the aircraft is when building `bounds` comes down: [every part's
## box now, the same swept over SWEEP_TIME, each part's velocity and mass,
## and the path each part moving sideways takes on through the building:
## [start, direction, half width, bottom, top, length]]. Collapsing in front
## of it, falling slabs stopped an A320 at 90 m/s dead in a glass atrium; a
## stump across its path would be a wall.
func _keep_out(bounds: AABB, aircraft: Aircraft) -> Array:
	var now: Array[AABB] = []
	var parts: Array[AABB] = []
	var vel := PackedVector3Array()
	var mass := PackedFloat32Array()
	var paths: Array = []
	if aircraft == null:
		return [now, parts, vel, mass, paths]
	var reach := bounds.size.length()
	for part: AircraftPart in aircraft.parts:
		var box := _world_aabb(part).grow(0.5)
		now.append(box)
		parts.append(box.merge(AABB(box.position + part.lin_vel * SWEEP_TIME, box.size)))
		vel.append(part.lin_vel)
		mass.append(part.mass)
		var flat := Vector3(part.lin_vel.x, 0.0, part.lin_vel.z)
		if flat.length_squared() < 4.0:
			continue
		var d := flat.normalized()
		if not box.merge(AABB(box.position + d * reach, box.size)).intersects(bounds):
			continue
		var hw := 0.5 * (absf(d.z) * box.size.x + absf(d.x) * box.size.z)
		paths.append([box.get_center(), d, hw, box.position.y, box.end.y, reach])
	return [now, parts, vel, mass, paths]


## Index of the first of `boxes` a box of `size` at `at` turned by `basis`
## overlaps, or -1.
static func _first_hit(boxes: Array[AABB], basis: Basis, size: Vector3, at: Vector3) -> int:
	var e := size * 0.5
	var ext := Vector3(
			absf(basis.x.x) * e.x + absf(basis.y.x) * e.y + absf(basis.z.x) * e.z,
			absf(basis.x.y) * e.x + absf(basis.y.y) * e.y + absf(basis.z.y) * e.z,
			absf(basis.x.z) * e.x + absf(basis.y.z) * e.y + absf(basis.z.z) * e.z)
	var box := AABB(at - ext, ext * 2.0)
	for k: int in boxes.size():
		if box.intersects(boxes[k]):
			return k
	return -1


## How high a column of footprint `size` (x, z) standing at `foot` may
## reach before it meets the aircraft or its path (INF if never).
static func _free_below(parts: Array[AABB], paths: Array, basis: Basis, size: Vector3, foot: Vector3) -> float:
	var ex := absf(basis.x.x) * size.x * 0.5 + absf(basis.z.x) * size.z * 0.5
	var ez := absf(basis.x.z) * size.x * 0.5 + absf(basis.z.z) * size.z * 0.5
	var top := foot.y + size.y
	var limit := INF
	for box: AABB in parts:
		if box.end.y > foot.y and box.position.y < top and box.position.x < foot.x + ex and box.end.x > foot.x - ex \
				and box.position.z < foot.z + ez and box.end.z > foot.z - ez:
			limit = minf(limit, box.position.y)
	var r := maxf(ex, ez)
	for path: Array in paths:
		var y0: float = path[3]
		if float(path[4]) < foot.y or y0 > top:
			continue
		var d: Vector3 = path[1]
		var rel: Vector3 = foot - (path[0] as Vector3)
		rel.y = 0.0
		var t := rel.dot(d)
		var hw: float = path[2]
		if t < -hw - r or t > float(path[5]) + r or (rel - d * t).length() >= hw + r:
			continue
		limit = minf(limit, y0)
	return limit


## True if a box of `size` at `at` turned by `basis` is in the way of the
## aircraft (see `_keep_out`).
static func _blocked(parts: Array[AABB], paths: Array, basis: Basis, size: Vector3, at: Vector3) -> bool:
	if not _clear_of(parts, basis, size, at):
		return true
	var e := size * 0.5
	var ext := Vector3(
			absf(basis.x.x) * e.x + absf(basis.y.x) * e.y + absf(basis.z.x) * e.z,
			absf(basis.x.y) * e.x + absf(basis.y.y) * e.y + absf(basis.z.y) * e.z,
			absf(basis.x.z) * e.x + absf(basis.y.z) * e.y + absf(basis.z.z) * e.z)
	var r := maxf(ext.x, ext.z)
	for path: Array in paths:
		if at.y + ext.y < float(path[3]) or at.y - ext.y > float(path[4]):
			continue
		var d: Vector3 = path[1]
		var rel: Vector3 = at - (path[0] as Vector3)
		rel.y = 0.0
		var t := rel.dot(d)
		var hw: float = path[2]
		if t < -hw - r or t > float(path[5]) + r:
			continue
		if (rel - d * t).length() < hw + r:
			return true
	return false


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
	_hide_damaged(id)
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


# ------------------------------------------------------------ local damage

## The MultiMesh the boxes of a hit building move to: the same box mesh drawn
## by the damaged variant of the building shader.
func _make_damaged_layer() -> void:
	_warm_up_solid()
	var box := BoxMesh.new()
	box.material = _dmg_building_mat
	_dmg_mm = MultiMesh.new()
	_dmg_mm.transform_format = MultiMesh.TRANSFORM_3D
	_dmg_mm.use_colors = true
	_dmg_mm.use_custom_data = true
	_dmg_mm.mesh = box
	_dmg_mm.instance_count = DAMAGED_CAP
	for i: int in DAMAGED_CAP:
		_dmg_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(0.0, -3000.0, 0.0)))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "DamagedBuildings"
	mmi.multimesh = _dmg_mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	mmi.custom_aabb = AABB(Vector3(-20000.0, -100.0, -20000.0), Vector3(40000.0, 1000.0, 40000.0))
	add_child(mmi)


## The damaged variant of the airport shader is first used the moment a
## structure is hit: compiled then, that is a hitch of its own. A tiny quad in
## the structures' vertex format, always counted as in view (its bounds are
## huge) and far below the ground, makes the engine compile it at load.
func _warm_up_solid() -> void:
	var b := WorldMeshBuilder.new()
	b.quad(Vector3(0.0, 0.0, 0.0), Vector3(0.01, 0.0, 0.0), Vector3(0.01, 0.01, 0.0), Vector3(0.0, 0.01, 0.0),
			Color.WHITE, Vector2.ZERO)
	var mi := MeshInstance3D.new()
	mi.name = "WarmUpSolid"
	mi.mesh = b.build()
	mi.material_override = _dmg_solid_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-20000.0, -100.0, -20000.0), Vector3(40000.0, 1000.0, 40000.0))
	mi.position = Vector3(0.0, -3000.0, 0.0)
	add_child(mi)


## Building `id` is drawn by the damaged shader from its first hit on (once).
func _show_damaged_once(id: int) -> void:
	if _b_dmg_shown[id] == 1:
		return
	_b_dmg_shown[id] = 1
	var slots := PackedInt32Array()
	if _dmg_mm != null and not (_b_boxes[id] as PackedInt32Array).is_empty():
		for _k: int in (_b_boxes[id] as PackedInt32Array).size():
			if _dmg_next >= DAMAGED_CAP:
				break
			slots.append(_dmg_next)
			_dmg_next += 1
	_b_dmg[id] = slots
	_show_damaged(false, id)
	if record.is_valid():
		record.call(_show_damaged.bind(id))


func _show_damaged(_instant: bool, id: int) -> void:
	for node: Variant in _b_nodes[id]:
		var mi := node as MeshInstance3D
		if mi == null:
			continue
		if not _node_orig_mat.has(mi):
			_node_orig_mat[mi] = mi.material_override
		mi.material_override = _dmg_solid_mat
	var slots: PackedInt32Array = _b_dmg[id]
	var boxes: PackedInt32Array = _b_boxes[id]
	for n: int in mini(slots.size(), boxes.size()):
		var k := boxes[n]
		_save_box(k)
		_dmg_mm.set_instance_transform(slots[n], _box_saved[k][0])
		_dmg_mm.set_instance_color(slots[n], _box_saved[k][1])
		_dmg_mm.set_instance_custom_data(slots[n], _box_src.custom_of(k))
		_boxes.set_instance_transform(k, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001),
				(_box_saved[k][0] as Transform3D).origin))


func _hide_damaged(id: int) -> void:
	if _dmg_mm == null:
		return
	for j: int in (_b_dmg[id] as PackedInt32Array):
		_dmg_mm.set_instance_transform(j, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(0.0, -3000.0, 0.0)))


## Shader data for the holes (also what the replay writes back): per slot the
## centre and roughness, the half extents and the three axes of its box.
func _set_visual_holes(_instant: bool, a: PackedVector4Array, b: PackedVector4Array, x: PackedVector4Array,
		y: PackedVector4Array, z: PackedVector4Array, n: int) -> void:
	if a.size() < HOLE_SLOTS:
		a = _padded(a)
		b = _padded(b)
		x = _padded(x)
		y = _padded(y)
		z = _padded(z)
	for mat: ShaderMaterial in [_dmg_building_mat, _dmg_solid_mat]:
		if mat != null:
			mat.set_shader_parameter(&"hole_a", a)
			mat.set_shader_parameter(&"hole_b", b)
			mat.set_shader_parameter(&"hole_x", x)
			mat.set_shader_parameter(&"hole_y", y)
			mat.set_shader_parameter(&"hole_z", z)
			mat.set_shader_parameter(&"hole_count", n)


static func _padded(arr: PackedVector4Array) -> PackedVector4Array:
	var out := arr.duplicate()
	out.resize(HOLE_SLOTS)
	return out


## Sends changed holes to the shaders and the recorder, at most every fifth tick.
func _flush_holes() -> void:
	if not _hole_dirty:
		return
	var frame := Engine.get_physics_frames()
	if frame - _hole_flush < 5:
		set_process(true)
		return
	_hole_flush = frame
	_hole_dirty = false
	var a := _hole_a.duplicate()
	var b := _hole_b.duplicate()
	var x := _hole_x.duplicate()
	var y := _hole_y.duplicate()
	var z := _hole_z.duplicate()
	_set_visual_holes(false, a, b, x, y, z, _hole_count)
	if record.is_valid():
		record.call(_set_visual_holes.bind(a, b, x, y, z, _hole_count))


## Hole `slot` is the box of half extents `h` at `c`, turned by `rot`.
func _set_hole(slot: int, c: Vector3, rot: Basis, h: Vector3) -> void:
	_hole_c[slot] = c
	_hole_h[slot] = h
	_hole_rot[slot] = rot
	_hole_a[slot] = Vector4(c.x, c.y, c.z, HOLE_RAGGED)
	_hole_b[slot] = Vector4(h.x, h.y, h.z, 0.0)
	_hole_x[slot] = Vector4(rot.x.x, rot.x.y, rot.x.z, 0.0)
	_hole_y[slot] = Vector4(rot.y.x, rot.y.y, rot.y.z, 0.0)
	_hole_z[slot] = Vector4(rot.z.x, rot.z.y, rot.z.z, 0.0)
	var ext := Vector3(
			absf(rot.x.x) * h.x + absf(rot.y.x) * h.y + absf(rot.z.x) * h.z,
			absf(rot.x.y) * h.x + absf(rot.y.y) * h.y + absf(rot.z.y) * h.z,
			absf(rot.x.z) * h.x + absf(rot.y.z) * h.y + absf(rot.z.z) * h.z)
	_hole_box[slot] = AABB(c - ext, ext * 2.0)
	_hole_dirty = true


## A hole slot for building `id` (the oldest one is taken over when all are
## in use); `p0` and `rot0` are where and how the part it follows entered.
func _new_hole(id: int, key: int, c: Vector3, rot: Basis, h: Vector3, p0: Vector3, rot0: Basis) -> int:
	var slot := _hole_count
	if _hole_count < HOLE_SLOTS:
		_hole_count += 1
	else:
		slot = _hole_ring
		_hole_ring = (_hole_ring + 1) % HOLE_SLOTS
	_hole_owner[slot] = id
	_hole_key[slot] = key
	_hole_keys[key] = slot
	_hole_p0[slot] = p0
	_hole_b0[slot] = rot0
	var list: PackedInt32Array = _b_holes[id]
	list.append(slot)
	_b_holes[id] = list
	_set_hole(slot, c, rot, h)
	if not _dripping.has(id) and _b_drip_n[id] < DRIP_MAX:
		_dripping[id] = Engine.get_physics_frames() + int(DRIP_FIRST * 60.0)
		set_physics_process(true)
	return slot


## True if point `p` is inside hole `slot`.
func _hole_has_point(slot: int, p: Vector3) -> bool:
	var rot: Basis = _hole_rot[slot]
	var d := p - _hole_c[slot]
	var h := _hole_h[slot]
	return absf(d.dot(rot.x)) <= h.x and absf(d.dot(rot.y)) <= h.y and absf(d.dot(rot.z)) <= h.z


## True if the axis-aligned box of half extents `ext` at `centre` touches hole
## `slot` grown by `grow` (separating axes of the hole's box only).
func _hole_hits(slot: int, centre: Vector3, ext: Vector3, grow: float) -> bool:
	var rot: Basis = _hole_rot[slot]
	var d := centre - _hole_c[slot]
	var h := _hole_h[slot] + Vector3.ONE * grow
	var e := Vector3(
			absf(rot.x.x) * ext.x + absf(rot.x.y) * ext.y + absf(rot.x.z) * ext.z,
			absf(rot.y.x) * ext.x + absf(rot.y.y) * ext.y + absf(rot.y.z) * ext.z,
			absf(rot.z.x) * ext.x + absf(rot.z.y) * ext.y + absf(rot.z.z) * ext.z)
	return absf(d.dot(rot.x)) <= h.x + e.x and absf(d.dot(rot.y)) <= h.y + e.y and absf(d.dot(rot.z)) <= h.z + e.z


## `part` (world box `box`) is inside building `id`: the box it cuts follows
## it. Each part cuts its own, in its own frame, so a fuselage section cuts a
## tunnel its own size and a wing a thin slot, however the aircraft is
## pitched or banked (boxes along the world axes grew to many times the
## aircraft's size when it came in at a slant). The box is stretched along
## the part's travel since it entered; a new one starts when the part has
## turned or gone on for HOLE_RUN. Rubble comes off as it goes further in.
func _grow_hole(id: int, part: AircraftPart, box: AABB) -> void:
	var rot := part.xf.basis.orthonormalized()
	var local := part.hull_aabb.size * 0.5
	if part.def.kind in [PartDef.Kind.WING, PartDef.Kind.STABILIZER, PartDef.Kind.FIN]:
		# Plates: the hull box is several times thicker than the panel.
		var axis := local.min_axis_index()
		var mid := local.x + local.y + local.z - local[axis] - local[local.max_axis_index()]
		local[axis] = minf(local[axis], 0.25 * mid)
	var centre := part.xf * part.hull_aabb.get_center()
	var key := id * 64 + part.index
	var slot: int = _hole_keys.get(key, -1)
	if slot >= 0 and (_hole_owner[slot] != id or _hole_key[slot] != key):
		slot = -1
	var fresh := slot < 0
	if slot >= 0:
		var b0: Basis = _hole_b0[slot]
		var turn := (b0.x.dot(rot.x) + b0.y.dot(rot.y) + b0.z.dot(rot.z) - 1.0) * 0.5
		fresh = turn < HOLE_TURN or centre.distance_to(_hole_p0[slot]) > HOLE_RUN
	if fresh and building_holes(id) >= HOLES_PER_BUILDING:
		fresh = false
		if slot < 0:
			return
	var half := local + Vector3.ONE * HOLE_MARGIN
	if fresh:
		_new_hole(id, key, centre, rot, half, centre, rot)
		_b_changed[id] = 1
	else:
		var b0: Basis = _hole_b0[slot]
		var p0: Vector3 = _hole_p0[slot]
		var travel := b0.transposed() * (centre - p0)
		var h := half + travel.abs() * 0.5
		var c := (p0 + centre) * 0.5
		if h.distance_to(_hole_h[slot]) > 0.2 or c.distance_to(_hole_c[slot]) > 0.2:
			_set_hole(slot, c, b0, h)
			_b_changed[id] = 1
	# Rubble thrown off as the aircraft goes further in.
	var reach := box.get_center().distance_to(_b_hit_at[id])
	if reach - _b_spall_at[id] > SPALL_STEP and _b_spall_n[id] < SPALL_MAX:
		_b_spall_at[id] = reach
		_b_spall_n[id] += SPALL_CHUNKS
		var v := part.lin_vel
		building_spalled.emit(box.get_center(), v, _b_color[id])
		var t0 := Time.get_ticks_usec()
		_blow_out(id, part, v, _b_hit_at[id], SPALL_CHUNKS)
		if _profile:
			_slow("spall", t0)


## The floors under a wreck lying on the roof give way: a shaft the size of
## its footprint, from the roof to the ground.
func _cave_in(id: int, part: AircraftPart, wreck: AABB) -> void:
	_breach(id, part, Vector3.DOWN)
	var bounds := _b_aabb[id]
	var shaft := AABB(Vector3(wreck.position.x - 1.5, bounds.position.y - 0.5, wreck.position.z - 1.5),
			Vector3(wreck.size.x + 3.0, bounds.size.y + 1.0, wreck.size.z + 3.0)).intersection(bounds.grow(0.3))
	if shaft.size.x > 0.0 and shaft.size.z > 0.0:
		_new_hole(id, id * 64 + 63, shaft.get_center(), Basis.IDENTITY, shaft.size * 0.5, shaft.get_center(), Basis.IDENTITY)
		_b_changed[id] = 1
	_flush_holes()


## World height of the lowest storey whose solid section has lost more than
## 1 - LOSS_COLLAPSE of itself to holes (everything above it has nothing
## to stand on), or INF if none has.
func _section_lost(id: int) -> float:
	var slots: Array[int] = []
	var y0 := INF
	var y1 := -INF
	for slot: int in (_b_holes[id] as PackedInt32Array):
		if _hole_owner[slot] == id:
			slots.append(slot)
			y0 = minf(y0, _hole_box[slot].position.y)
			y1 = maxf(y1, _hole_box[slot].end.y)
	if slots.is_empty():
		return INF
	var solids := _solid_of(id)
	var base := _b_aabb[id].position.y
	var y := base + STOREY * 0.5 + floorf((y0 - base) / STOREY) * STOREY
	while y <= y1 + 0.01:
		var total := 0
		var free := 0
		for b: AABB in solids:
			if y < b.position.y or y > b.end.y:
				continue
			for i: int in 4:
				for k: int in 4:
					var p := Vector3(b.position.x + (float(i) + 0.5) * 0.25 * b.size.x, y,
							b.position.z + (float(k) + 0.5) * 0.25 * b.size.z)
					total += 1
					var inside := false
					for slot: int in slots:
						if _hole_has_point(slot, p):
							inside = true
							break
					if not inside:
						free += 1
		if total > 0 and float(free) / float(total) < LOSS_COLLAPSE:
			return y
		y += STOREY
	return INF


func _free_cells(id: int) -> void:
	var body := _b_cells[id] as StaticBody3D
	if body != null and is_instance_valid(body):
		body.collision_layer = 0
		body.queue_free()
	_b_cells[id] = null


## A broken building keeps shedding: every few moments a lump of facade or
## floor drops out of one of its openings, less and less often, and falls down
## the outside. Without it the hole looked like a clean cut and the fire
## inside burned in silence.
func _drip() -> void:
	var frame := Engine.get_physics_frames()
	for id: int in _dripping.keys():
		if frame < int(_dripping[id]):
			continue
		var n := _b_drip_n[id]
		if _b_state[id] == 2 or n >= DRIP_MAX or rubble == null:
			_dripping.erase(id)
			continue
		_dripping[id] = frame + int((DRIP_FIRST + DRIP_GAP * float(n)) * 60.0)
		_b_drip_n[id] = n + 1
		_drop_from_hole(id, n)


## One lump from a random opening of building `id`: a face of a hole box that
## lies in the building's skin (the way the aircraft went in, or out), a
## point on it, and a push outward along the face's normal and down.
func _drop_from_hole(id: int, n: int) -> void:
	var list: PackedInt32Array = _b_holes[id]
	if list.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = id * 131 + n * 7919 + 3
	var bounds := _b_aabb[id]
	var inner := bounds.grow(-1.5)
	var outer := bounds.grow(1.5)
	for _try: int in 8:
		var slot := list[rng.randi() % list.size()]
		if _hole_owner[slot] != id:
			continue
		var rot: Basis = _hole_rot[slot]
		var h: Vector3 = _hole_h[slot]
		var axis := rng.randi() % 3
		var ax: Vector3 = rot[axis] * (1.0 if rng.randf() < 0.5 else -1.0)
		var a1 := (axis + 1) % 3
		var a2 := (axis + 2) % 3
		var face: Vector3 = (_hole_c[slot] as Vector3) + ax * h[axis]
		if not outer.has_point(face) or (inner.size.x > 0.0 and inner.size.y > 0.0 and inner.size.z > 0.0 and inner.has_point(face)):
			continue
		# Lumps break off the lower half of an opening more than the upper.
		var low := -absf(rng.randf_range(-1.0, 1.0)) * 0.9 if absf(ax.y) < 0.7 else rng.randf_range(-0.8, 0.8)
		var up_axis := a1 if absf((rot[a1] as Vector3).y) > absf((rot[a2] as Vector3).y) else a2
		var other := a2 if up_axis == a1 else a1
		var along: Vector3 = (rot[up_axis] as Vector3) * low * h[up_axis] * (1.0 if (rot[up_axis] as Vector3).y >= 0.0 else -1.0) \
				+ (rot[other] as Vector3) * rng.randf_range(-0.8, 0.8) * h[other]
		var size := Vector3(rng.randf_range(0.7, 2.0), rng.randf_range(0.3, 0.9), rng.randf_range(0.7, 2.0))
		var basis := Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, rng.randf() * TAU))
		var p := face + along + ax * rng.randf_range(0.5, 1.0)
		p.y = maxf(p.y, 1.0)
		if not _clear_of(_aircraft_boxes(), basis, size, p):
			continue
		var out := Vector3(ax.x, 0.0, ax.z)
		out = out.normalized() if out.length_squared() > 0.01 else Vector3.ZERO
		var vel := out * rng.randf_range(1.0, 4.0) + ax * rng.randf_range(0.0, 2.0) + Vector3.UP * rng.randf_range(0.0, 2.0)
		var spin := Vector3(rng.randf_range(-2.0, 2.0), rng.randf_range(-2.0, 2.0), rng.randf_range(-2.0, 2.0))
		var col := _b_color[id].lerp(Color(0.42, 0.4, 0.37), 0.3)
		rubble.spawn(Transform3D(basis, p), size, vel, spin, col, Color(RubblePool.STYLE_RUBBLE, rng.randf(), 0.0, 0.0))
		return


## The aircraft's parts as world boxes, a little grown: where nothing may be
## dropped.
func _aircraft_boxes() -> Array[AABB]:
	var out: Array[AABB] = []
	var ac: Aircraft = _last_aircraft.get_ref() if _last_aircraft != null else null
	if ac == null:
		return out
	for part: AircraftPart in ac.parts:
		out.append(_world_aabb(part).grow(0.6))
	return out


## The aircraft has gone quiet: the rest of building `id` is solid again,
## in cells with none where a hole (or a part of the wreck) is.
func _stand_up(id: int) -> void:
	_breached.erase(id)
	var holes: Array[int] = []
	var wake_boxes: Array[AABB] = []
	for slot: int in (_b_holes[id] as PackedInt32Array):
		if _hole_owner[slot] == id:
			holes.append(slot)
			wake_boxes.append(_hole_box[slot].grow(1.0))
	var keep: Array[AABB] = []
	var ac: Aircraft = _last_aircraft.get_ref() if _last_aircraft != null else null
	if ac != null:
		for part: AircraftPart in ac.parts:
			keep.append(_world_aabb(part).grow(1.5))
	var body := StaticBody3D.new()
	body.name = "Standing%d" % id
	body.collision_layer = 1
	body.collision_mask = 0
	if rubble != null:
		body.physics_material_override = rubble.material()
	add_child(body)
	body.global_transform = Transform3D.IDENTITY
	var shapes := 0
	for vol: Array in _volumes(id):
		var xf: Transform3D = vol[0]
		var size := Vector3(xf.basis.x.length(), xf.basis.y.length(), xf.basis.z.length())
		var basis := xf.basis.orthonormalized()
		var cell := maxf(CELL_SIZE, pow(size.x * size.y * size.z / float(CELL_MAX), 1.0 / 3.0))
		var nx := maxi(1, roundi(size.x / cell))
		var ny := maxi(1, roundi(size.y / cell))
		var nz := maxi(1, roundi(size.z / cell))
		var cs := Vector3(size.x / float(nx), size.y / float(ny), size.z / float(nz))
		var half := cs * 0.5
		var ext := Vector3(
				absf(basis.x.x) * half.x + absf(basis.y.x) * half.y + absf(basis.z.x) * half.z,
				absf(basis.x.y) * half.x + absf(basis.y.y) * half.y + absf(basis.z.y) * half.z,
				absf(basis.x.z) * half.x + absf(basis.y.z) * half.y + absf(basis.z.z) * half.z)
		# Cells in a row along x that are all still there become one box:
		# a few dozen shapes, not hundreds.
		for b: int in ny:
			for c: int in nz:
				var run_from := -1
				for a: int in nx + 1:
					var ok := false
					if a < nx:
						var local := Vector3((float(a) + 0.5) / float(nx) - 0.5, (float(b) + 0.5) / float(ny) - 0.5,
								(float(c) + 0.5) / float(nz) - 0.5) * size
						var cell_at := xf.origin + basis * local
						var box := AABB(cell_at - ext, ext * 2.0)
						ok = true
						for h: int in holes:
							if _hole_hits(h, cell_at, ext, 0.6):
								ok = false
								break
						if ok:
							for p: AABB in keep:
								if box.intersects(p):
									ok = false
									break
					if ok and run_from < 0:
						run_from = a
					elif not ok and run_from >= 0:
						var n := a - run_from
						var mid := Vector3((float(run_from) + float(n) * 0.5) / float(nx) - 0.5,
								(float(b) + 0.5) / float(ny) - 0.5, (float(c) + 0.5) / float(nz) - 0.5) * size
						var shape := BoxShape3D.new()
						shape.size = Vector3(cs.x * float(n), cs.y, cs.z)
						var cshape := CollisionShape3D.new()
						cshape.shape = shape
						cshape.transform = Transform3D(basis, xf.origin + basis * mid)
						body.add_child(cshape)
						shapes += 1
						run_from = -1
	if shapes == 0:
		body.queue_free()
	else:
		_b_cells[id] = body
	_b_state[id] = 3
	# What lay on the part that is gone falls.
	for h: AABB in wake_boxes:
		var wake := h
		wake.size.y += 4.0
		if rubble != null:
			rubble.wake_in(wake)
		support_lost.emit(wake)


## True while a collapse is still being put together or its rubble is still
## falling: the impact replay waits for this to end, since it freezes the world.
func busy() -> bool:
	return _job_next < _jobs.size() or (rubble != null and rubble.flying_count > 0)


## Runs the next few queued pieces of a collapse.
func _pump_jobs() -> void:
	var n := 0
	while n < JOBS_PER_TICK and _job_next < _jobs.size():
		var job: Array = _jobs[_job_next]
		_jobs[_job_next] = null
		_job_next += 1
		n += 1
		match int(job[0]):
			JOB_SOLID:
				_solid_now(job[1], job[2], job[3], job[4], job[5])
			JOB_BLOCK:
				rubble.spawn(job[1], job[2], job[3], job[4], job[5], job[6], false, true, job[7])
			JOB_HIDE:
				_hide_building(false, int(job[1]))
				if record.is_valid():
					record.call(_hide_building.bind(int(job[1])))
			JOB_FINISH:
				var heap := job[1] as StaticBody3D
				if heap != null and is_instance_valid(heap) and heap.get_child_count() == 0:
					heap.queue_free()
	if _job_next >= _jobs.size():
		_jobs.clear()
		_job_next = 0


## Counts quiet ticks for breached buildings and stands them up again.
func _physics_process(_delta: float) -> void:
	_pump_jobs()
	if not _dripping.is_empty():
		_drip()
	for id: int in _breached.keys():
		if _touched.has(id):
			_b_quiet[id] = 0
		else:
			_b_quiet[id] += 1
			if _b_quiet[id] >= QUIET_TICKS and _b_state[id] == 1:
				var t0 := Time.get_ticks_usec()
				_stand_up(id)
				if _profile:
					_slow("stand_up", t0)
	_touched.clear()
	if _breached.is_empty() and _jobs.is_empty() and _dripping.is_empty():
		set_physics_process(false)


func _process(delta: float) -> void:
	_flush_holes()
	if _collapsing.is_empty() and _falling.is_empty():
		if not _hole_dirty:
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
	for node: Variant in _node_orig_mat:
		(node as MeshInstance3D).material_override = _node_orig_mat[node]
	if _dmg_mm != null:
		for j: int in _dmg_next:
			_dmg_mm.set_instance_transform(j, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(0.0, -3000.0, 0.0)))
	_set_visual_holes(false, PackedVector4Array(), PackedVector4Array(), PackedVector4Array(),
			PackedVector4Array(), PackedVector4Array(), 0)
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
