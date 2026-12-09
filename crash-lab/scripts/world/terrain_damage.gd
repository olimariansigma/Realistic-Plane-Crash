class_name TerrainDamage
extends Node3D
## Ground that gives way: impact craters as real geometry the wreck
## collides with, and the trench a sliding hull ploughs.
##
## The world is a grid of CELL-metre cells. The first time something digs a
## cell it gets a slot: a 65 x 65 grid of heights (1 m apart).
##
## Drawing: a grid mesh lifted by the slot's heights in
## terrain_patch.gdshader, drawn only where the ground changed; the flat
## ground, runway and paved shaders discard themselves over a dug hole
## (terrain_hole.gdshaderinc). Heights and turned-over soil live in two
## float atlases (6 x 6 slots) shared by every shader.
##
## Physics: only craters change the colliders. A cell that gets one is made
## physical: the ground slabs are rebuilt with a hole under it, and a
## HeightMapShape3D takes its place. A height field has no thickness, so
## anything pushed half under it falls through: under the 1 m crater of a
## dive the detached gear legs (stowed, so they came back to life inside
## the ground) dropped into the hole. FLOOR_BLOCKS^2 thick boxes fill the
## hole up to FLOOR_GAP below the lowest collider height above each of
## them, out of reach of anything on the surface, and push buried pieces
## back up as the slab did.
## Trenches are drawn only (_col holds the collided heights): measured on a
## gear-up A320 landing on grass, real furrows under the sliding hull gave
## 77 g and broke 10 joints, and even flat height-field cells turned the
## straight 831 m slide into a 690 m ground loop; the ploughing friction
## already carries the soil's resistance.
## Where two bodies meet, a sliding hull must never meet an exposed edge:
## butted flush, the seam between a slab and a height field, or between two
## height fields, gave a 20 t hull sliding at 50 m/s a 40 g jolt (an
## internal edge across two bodies, which Jolt cannot smooth). So every
## physical cell's collider reaches EDGE_EXT past its cell and, on top of
## the real heights, dips EDGE_DIP at its border and rises EDGE_HUMP over
## the next body's rim (_edge_profile): each body's edge lies under the
## other's surface. Measured, the same hull crossing slab, two cells and
## slab again: 5.6 g, as on the slab alone.
## Changes reach the GPU and the colliders FLUSH_TIME apart.
##
## Craters: the volume dug is the normal part of the impact energy over the
## energy it takes to excavate a cubic metre: SOIL_ENERGY (calibrated on
## aircraft dives into soft ground: 40 t at 250 m/s, 1.4 GJ, left a crater
## about 10 m across and 4-5 m deep, with most of the energy spent breaking
## up the aircraft) or PAVED_ENERGY for concrete. A bowl half as deep as its
## radius, with a raised rim of thrown-out soil.
##
## Trenches: the soil a sliding part bulldozes. The plough force (see
## Aircraft._plough) times the distance slid is the work done on the soil,
## so the trench cross-section is work per metre / PLOUGH_ENERGY.

signal cratered(world_pos: Vector3, radius: float, paved: bool)

const CELL := 64.0
const RES := 65
const GRID := 192
## The grid's corner: it covers x -6144..6144 and z -8192..4096, the
## airfield, the city, the farmland and the forests.
const ORIGIN := Vector2(-6144.0, -8192.0)
const ATLAS_SIDE := 6
const ATLAS := RES * ATLAS_SIDE
const SLOTS_BY_QUALITY: Array[int] = [12, 24, 36]
const MAX_DEPTH := 8.0
const MAX_HEIGHT := 4.0
## Floor blocks per cell side, and how far below the surface they stay.
const FLOOR_BLOCKS := 4
const FLOOR_GAP := 0.15
const FLOOR_BOTTOM := -40.0
## Collider reach past the cell, and the seam profile (see the header).
const EDGE_EXT := 5
const EDGE_DIP := 0.04
const EDGE_HUMP := 0.03
const COL_RES := RES + 2 * EDGE_EXT
## The slab hole is the cell grown by this much: its rim lies under the
## collider's hump, EDGE_EXT - SLAB_GROW = 4.5 m in from its border.
const SLAB_GROW := 0.5
## Net impact energy per cubic metre of crater (J/m^3).
const SOIL_ENERGY := 3.0e6
const PAVED_ENERGY := 3.0e7
## Work per cubic metre of soil pushed aside by a sliding hull (J/m^3).
const PLOUGH_ENERGY := 4.0e5
## Deepest furrow a sliding hull digs (m).
const MAX_TRENCH := 0.6
const MIN_CRATER_RADIUS := 0.9
const MAX_CRATER_RADIUS := 16.0
const FLUSH_TIME := 0.1
## A trench is dug in segments at least this long (m).
const TRENCH_STEP := 1.5
## Hits this close in space and time grow one crater (see crater()).
const MERGE_DISTANCE := 10.0
const MERGE_TICKS := 60

static var current: TerrainDamage

## Set by the CrashRecorder: every crater and trench segment is recorded so
## the replay can dig them again at the right moment.
var record: Callable
var craters: int = 0
var trench_metres: float = 0.0

var _max_slots := 10
var _hgt := PackedFloat32Array()
## The heights the colliders are built from: craters only (see above).
var _col := PackedFloat32Array()
var _soil := PackedFloat32Array()
var _hgt_img: Image
var _hgt_tex: ImageTexture
var _soil_img: Image
var _soil_tex: ImageTexture
var _index_img: Image
var _index_tex: ImageTexture
var _slot_cell: Array[Vector2i] = []
var _cell_slot: Dictionary = {}
var _dirty: PackedByteArray = PackedByteArray()
## Per slot: its collider, or null while the cell only has furrows.
var _shapes: Array[HeightMapShape3D] = []
var _patches: Array[MeshInstance3D] = []
## Slots oldest first (a reused one goes to the back).
var _reuse_order: PackedInt32Array = PackedInt32Array()
## Per physical slot: its floor blocks (FLOOR_BLOCKS^2), row by row.
var _floors: Array = []
var _zeros := PackedFloat32Array()
var _profile := PackedFloat32Array()
var _patch_mat: ShaderMaterial
var _grid_mesh: ArrayMesh
var _materials: Array[ShaderMaterial] = []
var _colliders: WorldColliders
var _material: PhysicsMaterial
## The ground slabs as built: [Rect2 on x/z, y centre, height], and the
## bodies standing in for them now (rebuilt around the dug cells).
var _base_slabs: Array = []
var _slab_bodies: Array[StaticBody3D] = []
var _blocked := Rect2()
var _flush_t := 0.0
var _any_dirty := false
var _gpu_dirty := false
var _active := false
var _ticks := 0
# Trench in progress per key (part): [last point, last tick, work (J)].
var _plough_last: Dictionary = {}
# Craters still growing: [centre, volume, last tick, radius, depth, paved].
var _recent: Array = []


func _enter_tree() -> void:
	current = self


func _exit_tree() -> void:
	if current == self:
		current = null


## `slabs`: the ground's box colliders (rebuilt with holes where cells are
## dug); `blocked`: an x/z rectangle never dug (the lake and its banks).
func setup(colliders: WorldColliders, material: PhysicsMaterial, slabs: Array, blocked: Rect2) -> void:
	_colliders = colliders
	_material = material
	_blocked = blocked
	for body: Variant in slabs:
		var sb := body as StaticBody3D
		var box := (sb.get_child(0) as CollisionShape3D).shape as BoxShape3D
		var c := sb.position
		var s := box.size
		_base_slabs.append([Rect2(c.x - s.x * 0.5, c.z - s.z * 0.5, s.x, s.z), c.y, s.y])
		_slab_bodies.append(sb)
	_hgt.resize(ATLAS * ATLAS)
	_hgt.fill(0.0)
	_col.resize(ATLAS * ATLAS)
	_col.fill(0.0)
	_soil.resize(ATLAS * ATLAS)
	_soil.fill(0.0)
	_hgt_img = Image.create_from_data(ATLAS, ATLAS, false, Image.FORMAT_RF, _hgt.to_byte_array())
	_hgt_tex = ImageTexture.create_from_image(_hgt_img)
	_soil_img = Image.create_from_data(ATLAS, ATLAS, false, Image.FORMAT_RF, _soil.to_byte_array())
	_soil_tex = ImageTexture.create_from_image(_soil_img)
	_index_img = Image.create(GRID, GRID, false, Image.FORMAT_R8)
	_index_tex = ImageTexture.create_from_image(_index_img)
	_zeros.resize(RES)
	_zeros.fill(0.0)
	_profile.resize(COL_RES * COL_RES)
	for j: int in COL_RES:
		for i: int in COL_RES:
			var e := mini(mini(i, COL_RES - 1 - i), mini(j, COL_RES - 1 - j))
			_profile[j * COL_RES + i] = _edge_profile(float(e))
	_patch_mat = ShaderMaterial.new()
	_patch_mat.shader = load("res://shaders/terrain_patch.gdshader") as Shader
	register_material(_patch_mat)
	_grid_mesh = _build_grid()


func set_quality(quality: int) -> void:
	_max_slots = SLOTS_BY_QUALITY[clampi(quality, 0, 2)]


## A shader that includes terrain_hole.gdshaderinc: it is given the atlases.
func register_material(mat: ShaderMaterial) -> void:
	_materials.append(mat)
	mat.set_shader_parameter(&"deform_index", _index_tex)
	mat.set_shader_parameter(&"deform_atlas", _hgt_tex)
	mat.set_shader_parameter(&"deform_soil", _soil_tex)
	mat.set_shader_parameter(&"deform_params", Vector4(ORIGIN.x, ORIGIN.y, CELL, float(GRID) if _active else 0.0))


func cells_used() -> int:
	return _slot_cell.size()


## Height offset of the deformed ground at world (x, z): 0 where untouched.
func height_at(x: float, z: float) -> float:
	var cell := Vector2i(floori((x - ORIGIN.x) / CELL), floori((z - ORIGIN.y) / CELL))
	if not _cell_slot.has(cell):
		return 0.0
	var slot: int = _cell_slot[cell]
	var lx := clampf(x - ORIGIN.x - float(cell.x) * CELL, 0.0, CELL)
	var lz := clampf(z - ORIGIN.y - float(cell.y) * CELL, 0.0, CELL)
	var i := clampi(int(lx), 0, RES - 2)
	var j := clampi(int(lz), 0, RES - 2)
	var fx := lx - float(i)
	var fz := lz - float(j)
	var t := _texel(slot, i, j)
	return lerpf(lerpf(_hgt[t], _hgt[t + 1], fx), lerpf(_hgt[t + ATLAS], _hgt[t + ATLAS + 1], fx), fz)


## Index of texel (i, j) of `slot` in the atlases.
func _texel(slot: int, i: int, j: int) -> int:
	return ((slot / ATLAS_SIDE) * RES + j) * ATLAS + (slot % ATLAS_SIDE) * RES + i


# ---------------------------------------------------------------- digging

## An impact with `energy` joules at `pos` by a part moving at `dir` (m/s).
## Hits within MERGE_DISTANCE and MERGE_TICKS of a crater add their volume
## to it: an aircraft hitting nose first, then wings, engines and the rest
## of the fuselage on top, digs one crater, not a cluster of small bowls.
func crater(pos: Vector3, energy: float, dir: Vector3) -> void:
	if pos.y > 3.0:
		return
	var paved := not World.is_soft(pos)
	# Only the part of the hit along the ground's normal digs in: a hull
	# meeting the ground at a shallow angle skids and ploughs (see plough())
	# instead of punching a hole.
	var speed_sq := dir.length_squared()
	var steep := dir.y * dir.y / speed_sq if speed_sq > 1.0 else 1.0
	var volume := energy * steep / (PAVED_ENERGY if paved else SOIL_ENERGY)
	var near: Array = []
	for entry: Array in _recent:
		var at: Vector3 = entry[0]
		if _ticks - int(entry[2]) <= MERGE_TICKS and Vector2(at.x - pos.x, at.z - pos.z).length() \
				< maxf(MERGE_DISTANCE, float(entry[3]) * 1.5):
			near = entry
			break
	if near.is_empty():
		# An oblique hit throws its crater forward.
		var flat := Vector3(dir.x, 0.0, dir.z)
		var r0 := pow(4.0 * volume / PI, 1.0 / 3.0)
		var c := Vector3(pos.x, 0.0, pos.z) + (flat.normalized() * r0 * 0.25 if flat.length_squared() > 0.01 else Vector3.ZERO)
		near = [c, 0.0, _ticks, 0.0, 0.0, paved]
		_recent.append(near)
		if _recent.size() > 8:
			_recent.pop_front()
	near[1] = float(near[1]) + volume
	near[2] = _ticks
	var r := pow(4.0 * float(near[1]) / PI, 1.0 / 3.0)
	if r < MIN_CRATER_RADIUS:
		return
	r = minf(r, MAX_CRATER_RADIUS)
	var old_r: float = near[3]
	if r < old_r + 0.1:
		return
	var depth := r * (0.3 if bool(near[5]) else 0.5)
	var c: Vector3 = near[0]
	var old_d: float = near[4]
	if not _dig_crater(false, c, r, depth, old_r, old_d):
		return
	near[3] = r
	near[4] = depth
	if old_r <= 0.0:
		craters += 1
	if record.is_valid():
		record.call(_dig_crater.bind(c, r, depth, old_r, old_d))
	cratered.emit(c, r, bool(near[5]))


## A part ploughing the ground at `at` with plough force `force` (N) while
## sliding at `slide` m/s, over a contact `width` (m). `key` tells the parts
## apart. The work done on the soil is summed between segments, so a
## contact spike does not dig a pit.
func plough(key: int, at: Vector3, force: float, slide: float, width: float, dt: float) -> void:
	var entry: Variant = _plough_last.get(key)
	if entry == null or _ticks - int((entry as Array)[1]) > 12 \
			or ((entry as Array)[0] as Vector3).distance_to(at) > 25.0:
		_plough_last[key] = [at, _ticks, 0.0]
		return
	var e := entry as Array
	e[1] = _ticks
	e[2] = float(e[2]) + force * slide * dt
	var last: Vector3 = e[0]
	var step := Vector2(at.x - last.x, at.z - last.z).length()
	if step < TRENCH_STEP:
		return
	# Parabolic cross-section: area 2/3 w d = work per metre / PLOUGH_ENERGY.
	var area := float(e[2]) / step / PLOUGH_ENERGY
	var depth := clampf(1.5 * area / width, 0.0, MAX_TRENCH)
	e[0] = at
	e[2] = 0.0
	if depth < 0.04:
		return
	var a := Vector3(last.x, 0.0, last.z)
	var b := Vector3(at.x, 0.0, at.z)
	if _dig_trench(false, a, b, width, depth):
		trench_metres += step
		if record.is_valid():
			record.call(_dig_trench.bind(a, b, width, depth))


## Call arguments come before bound ones: `instant` (from the recorder)
## first; digging is the same either way. Grows the crater at `c` from
## (old_r, old_d) to (r, depth); a new one has old_r 0.
func _dig_crater(_instant: bool, c: Vector3, r: float, depth: float, old_r: float, old_d: float) -> bool:
	var reach := r * 2.0
	var dug := false
	for slot: int in _slots_over(c.x - reach, c.z - reach, c.x + reach, c.z + reach, true):
		_make_physical(slot)
		var cell := _slot_cell[slot]
		var x0 := ORIGIN.x + float(cell.x) * CELL
		var z0 := ORIGIN.y + float(cell.y) * CELL
		var i0 := clampi(floori(c.x - reach - x0), 0, RES - 1)
		var i1 := clampi(ceili(c.x + reach - x0), 0, RES - 1)
		var j0 := clampi(floori(c.z - reach - z0), 0, RES - 1)
		var j1 := clampi(ceili(c.z + reach - z0), 0, RES - 1)
		for j: int in range(j0, j1 + 1):
			for i: int in range(i0, i1 + 1):
				var dx := x0 + float(i) - c.x
				var dz := z0 + float(j) - c.z
				var dist := sqrt(dx * dx + dz * dz)
				var rr := dist / r
				if rr >= 2.0:
					continue
				var t := _texel(slot, i, j)
				var dh := _bowl(dist, r, depth) - _bowl(dist, old_r, old_d)
				_hgt[t] = clampf(_hgt[t] + dh, -MAX_DEPTH, MAX_HEIGHT)
				_col[t] = clampf(_col[t] + dh, -MAX_DEPTH, MAX_HEIGHT)
				_soil[t] = maxf(_soil[t], 1.0 - 0.5 * maxf(rr - 1.0, 0.0))
		dug = true
	if dug:
		_mark_dirty(c.x - reach, c.z - reach, c.x + reach, c.z + reach)
	return dug


## Crater profile `dist` metres from its centre: a parabolic bowl, then a
## raised rim of thrown-out soil out to twice the radius.
static func _bowl(dist: float, r: float, depth: float) -> float:
	if r <= 0.0:
		return 0.0
	var rr := dist / r
	if rr < 1.0:
		return -depth * (1.0 - rr * rr)
	if rr < 2.0:
		var u := 2.0 - rr
		return 0.35 * depth * u * u
	return 0.0


func _dig_trench(_instant: bool, a: Vector3, b: Vector3, width: float, depth: float) -> bool:
	var half := width * 0.5
	var ab := Vector2(b.x - a.x, b.z - a.z)
	var len_sq := maxf(ab.length_squared(), 1.0e-6)
	var dug := false
	var x_lo := minf(a.x, b.x) - width
	var x_hi := maxf(a.x, b.x) + width
	var z_lo := minf(a.z, b.z) - width
	var z_hi := maxf(a.z, b.z) + width
	for slot: int in _slots_over(x_lo, z_lo, x_hi, z_hi):
		var cell := _slot_cell[slot]
		var x0 := ORIGIN.x + float(cell.x) * CELL
		var z0 := ORIGIN.y + float(cell.y) * CELL
		var i0 := clampi(floori(x_lo - x0), 0, RES - 1)
		var i1 := clampi(ceili(x_hi - x0), 0, RES - 1)
		var j0 := clampi(floori(z_lo - z0), 0, RES - 1)
		var j1 := clampi(ceili(z_hi - z0), 0, RES - 1)
		for j: int in range(j0, j1 + 1):
			for i: int in range(i0, i1 + 1):
				var p := Vector2(x0 + float(i) - a.x, z0 + float(j) - a.z)
				var k := clampf(p.dot(ab) / len_sq, 0.0, 1.0)
				var s := (p - ab * k).length()
				if s >= width:
					continue
				var t := _texel(slot, i, j)
				if s < half:
					var q := s / half
					_hgt[t] = maxf(minf(_hgt[t], -depth * (1.0 - q * q)), -MAX_DEPTH)
					_soil[t] = 1.0
				else:
					# The spoil, banked up along both sides.
					var u := (s - 0.75 * width) / (0.25 * width)
					var berm := 0.45 * depth * (1.0 - u * u)
					if _hgt[t] > -0.02:
						_hgt[t] = minf(maxf(_hgt[t], berm), MAX_HEIGHT)
					_soil[t] = maxf(_soil[t], 0.6 * (1.0 - (s - half) / half) + 0.15)
		dug = true
	if dug:
		# Drawn only (see _col): no collider to rebuild.
		_gpu_dirty = true
		_any_dirty = true
	return dug


## Marks every dug cell whose collider reaches into the rectangle.
func _mark_dirty(x_lo: float, z_lo: float, x_hi: float, z_hi: float) -> void:
	var ext := float(EDGE_EXT)
	var c0 := Vector2i(floori((x_lo - ext - ORIGIN.x) / CELL), floori((z_lo - ext - ORIGIN.y) / CELL))
	var c1 := Vector2i(floori((x_hi + ext - ORIGIN.x) / CELL), floori((z_hi + ext - ORIGIN.y) / CELL))
	for cz: int in range(c0.y, c1.y + 1):
		for cx: int in range(c0.x, c1.x + 1):
			var slot: Variant = _cell_slot.get(Vector2i(cx, cz))
			if slot != null:
				_dirty[int(slot)] = 1
	_any_dirty = true
	_gpu_dirty = true


## Slots of every cell the rectangle touches, opening slots as needed.
## `evict`: when no slot is free, take over the oldest cell that only has
## furrows (craters do; furrows never push anything out).
func _slots_over(x_lo: float, z_lo: float, x_hi: float, z_hi: float, evict: bool = false) -> PackedInt32Array:
	var out := PackedInt32Array()
	var c0 := Vector2i(floori((x_lo - ORIGIN.x) / CELL), floori((z_lo - ORIGIN.y) / CELL))
	var c1 := Vector2i(floori((x_hi - ORIGIN.x) / CELL), floori((z_hi - ORIGIN.y) / CELL))
	for cz: int in range(c0.y, c1.y + 1):
		for cx: int in range(c0.x, c1.x + 1):
			var slot := _slot_for(Vector2i(cx, cz), out if evict else PackedInt32Array(), evict)
			if slot >= 0:
				out.append(slot)
	return out


func _slot_for(cell: Vector2i, keep: PackedInt32Array, evict: bool) -> int:
	if _cell_slot.has(cell):
		return _cell_slot[cell]
	if cell.x < 0 or cell.y < 0 or cell.x >= GRID or cell.y >= GRID:
		return -1
	var rect := Rect2(ORIGIN.x + float(cell.x) * CELL, ORIGIN.y + float(cell.y) * CELL, CELL, CELL)
	if rect.grow(float(EDGE_EXT)).intersects(_blocked):
		return -1
	if _slot_cell.size() >= _max_slots or _slot_cell.size() >= ATLAS_SIDE * ATLAS_SIDE:
		return _reuse_slot(cell, rect, keep) if evict else -1
	var slot := _slot_cell.size()
	_slot_cell.append(cell)
	_cell_slot[cell] = slot
	_dirty.append(1)
	_open_cell(slot, rect)
	return slot


## Moves the oldest furrow-only slot (not one in `keep`) to `cell`, wiping
## what it held. -1 if every slot has a crater.
func _reuse_slot(cell: Vector2i, rect: Rect2, keep: PackedInt32Array) -> int:
	var slot := -1
	for s: int in _reuse_order:
		if _shapes[s] == null and not keep.has(s):
			slot = s
			break
	if slot < 0:
		return -1
	var old := _slot_cell[slot]
	_cell_slot.erase(old)
	_index_img.set_pixel(old.x, old.y, Color(0.0, 0.0, 0.0))
	for j: int in RES:
		for i: int in RES:
			var t := _texel(slot, i, j)
			_hgt[t] = 0.0
			_col[t] = 0.0
			_soil[t] = 0.0
	_slot_cell[slot] = cell
	_cell_slot[cell] = slot
	_patches[slot].position = Vector3(rect.position.x, 0.0, rect.position.y)
	_index_img.set_pixel(cell.x, cell.y, Color(float(slot + 1) / 255.0, 0.0, 0.0))
	_index_tex.update(_index_img)
	# Oldest first next time: this one goes to the back of the queue.
	_reuse_order.remove_at(_reuse_order.find(slot))
	_reuse_order.append(slot)
	_gpu_dirty = true
	_any_dirty = true
	return slot


## Puts a patch mesh over the cell `rect`; the ground stays flat for
## physics until a crater is dug in it (_make_physical).
func _open_cell(slot: int, rect: Rect2) -> void:
	_shapes.append(null)
	_floors.append(null)
	var mi := MeshInstance3D.new()
	mi.name = "Dug%d" % slot
	_patches.append(mi)
	_reuse_order.append(slot)
	mi.mesh = _grid_mesh
	mi.material_override = _patch_mat
	mi.layers = 1 | World.RENDER_GROUND
	mi.position = Vector3(rect.position.x, 0.0, rect.position.y)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = 3000.0
	mi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# The patch's shader lifts its vertices; its bounds must allow for it.
	mi.custom_aabb = AABB(Vector3(0.0, -MAX_DEPTH, 0.0), Vector3(CELL, MAX_DEPTH + MAX_HEIGHT, CELL))
	add_child(mi)
	mi.set_instance_shader_parameter(&"slot_corner",
			Vector2(float((slot % ATLAS_SIDE) * RES), float((slot / ATLAS_SIDE) * RES)))
	var cell := _slot_cell[slot]
	_index_img.set_pixel(cell.x, cell.y, Color(float(slot + 1) / 255.0, 0.0, 0.0))
	_index_tex.update(_index_img)
	_gpu_dirty = true
	if not _active:
		_active = true
		for mat: ShaderMaterial in _materials:
			mat.set_shader_parameter(&"deform_params", Vector4(ORIGIN.x, ORIGIN.y, CELL, float(GRID)))


## Replaces the flat ground under `slot` by a height field over a pit floor.
func _make_physical(slot: int) -> void:
	if _shapes[slot] != null:
		return
	var cell := _slot_cell[slot]
	var centre := Vector3(ORIGIN.x + (float(cell.x) + 0.5) * CELL, 0.0, ORIGIN.y + (float(cell.y) + 0.5) * CELL)
	var shape := HeightMapShape3D.new()
	shape.map_width = COL_RES
	shape.map_depth = COL_RES
	shape.map_data = _profile
	_shapes[slot] = shape
	var body := StaticBody3D.new()
	body.name = "GroundDug"
	body.collision_layer = World.LAYER_WORLD
	body.collision_mask = 0
	body.physics_material_override = _material
	body.position = centre
	var cs := CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	add_child(body)
	# The floor: blocks over the slab hole (the cell grown by SLAB_GROW).
	var floor_body := StaticBody3D.new()
	floor_body.name = "GroundFloor"
	floor_body.collision_layer = World.LAYER_WORLD
	floor_body.collision_mask = 0
	floor_body.physics_material_override = _material
	floor_body.position = centre
	var span := (CELL + 2.0 * SLAB_GROW) / float(FLOOR_BLOCKS)
	var blocks: Array[CollisionShape3D] = []
	for bz: int in FLOOR_BLOCKS:
		for bx: int in FLOOR_BLOCKS:
			var bcs := CollisionShape3D.new()
			bcs.shape = BoxShape3D.new()
			bcs.position = Vector3(-CELL * 0.5 - SLAB_GROW + (float(bx) + 0.5) * span, 0.0,
					-CELL * 0.5 - SLAB_GROW + (float(bz) + 0.5) * span)
			_set_block(bcs, span, -EDGE_DIP - FLOOR_GAP)
			floor_body.add_child(bcs)
			blocks.append(bcs)
	_floors[slot] = blocks
	add_child(floor_body)
	_rebuild_slabs()
	_dirty[slot] = 1
	_any_dirty = true


## The ground slabs as built, less a hole under every dug cell (the cell
## grown by SLAB_GROW).
func _rebuild_slabs() -> void:
	for sb: StaticBody3D in _slab_bodies:
		# Out of the simulation now, not at the end of the frame.
		sb.collision_layer = 0
		sb.queue_free()
	_slab_bodies.clear()
	var rects: Array = []
	for base: Array in _base_slabs:
		rects.append([base[0], base[1], base[2]])
	for slot: int in _slot_cell.size():
		if _shapes[slot] == null:
			continue
		var cell := _slot_cell[slot]
		var hole := Rect2(ORIGIN.x + float(cell.x) * CELL, ORIGIN.y + float(cell.y) * CELL, CELL, CELL).grow(SLAB_GROW)
		var next: Array = []
		for entry: Array in rects:
			var r: Rect2 = entry[0]
			if not r.intersects(hole):
				next.append(entry)
				continue
			var cut := r.intersection(hole)
			for p: Rect2 in [
				Rect2(r.position.x, r.position.y, cut.position.x - r.position.x, r.size.y),
				Rect2(cut.end.x, r.position.y, r.end.x - cut.end.x, r.size.y),
				Rect2(cut.position.x, r.position.y, cut.size.x, cut.position.y - r.position.y),
				Rect2(cut.position.x, cut.end.y, cut.size.x, r.end.y - cut.end.y),
			]:
				if p.size.x > 0.01 and p.size.y > 0.01:
					next.append([p, entry[1], entry[2]])
		rects = next
	for entry: Array in rects:
		var r: Rect2 = entry[0]
		var cy: float = entry[1]
		var h: float = entry[2]
		_slab_bodies.append(_colliders.box("GroundCut", Vector3(r.get_center().x, cy, r.get_center().y),
				Vector3(r.size.x, h, r.size.y)))


## Collider height added `e` metres in from the collider's border: below
## the neighbouring surface at the border (a body on it passes over the
## edge), above it over that surface's rim, back to nothing further in.
## Ramps of under 2 %.
static func _edge_profile(e: float) -> float:
	if e >= 8.0:
		return 0.0
	if e < 4.0:
		return lerpf(-EDGE_DIP, EDGE_HUMP, maxf(e, 0.0) / 4.0)
	if e < 5.0:
		return EDGE_HUMP
	return lerpf(EDGE_HUMP, 0.0, (e - 5.0) / 3.0)


func _build_grid() -> ArrayMesh:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize(RES * RES)
	for j: int in RES:
		for i: int in RES:
			verts[j * RES + i] = Vector3(float(i), 0.0, float(j))
	for j: int in RES - 1:
		for i: int in RES - 1:
			var a := j * RES + i
			# Clockwise seen from above (Godot's front faces).
			idx.append_array([a, a + 1, a + RES, a + 1, a + RES + 1, a + RES])
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


# ------------------------------------------------------------- flushing

func _physics_process(_dt: float) -> void:
	_ticks += 1


func _process(delta: float) -> void:
	_flush_t += delta
	if _flush_t < FLUSH_TIME:
		return
	_flush_t = 0.0
	flush()


## Pushes changed cells to the GPU and the colliders (also called by tests).
func flush() -> void:
	if not _any_dirty:
		return
	_any_dirty = false
	for slot: int in _dirty.size():
		if _dirty[slot] == 1:
			_dirty[slot] = 0
			if _shapes[slot] != null:
				_build_collider(slot)
	if _gpu_dirty:
		_gpu_dirty = false
		_hgt_img.set_data(ATLAS, ATLAS, false, Image.FORMAT_RF, _hgt.to_byte_array())
		_hgt_tex.update(_hgt_img)
		_soil_img.set_data(ATLAS, ATLAS, false, Image.FORMAT_RF, _soil.to_byte_array())
		_soil_tex.update(_soil_img)


## The collider of `slot`: its heights, EDGE_EXT more from the neighbours
## all round (0 where they are not dug), plus the seam profile. Assembled
## from row slices; only the border band needs a per-sample loop.
func _build_collider(slot: int) -> void:
	var cell := _slot_cell[slot]
	var m := PackedFloat32Array()
	for jr: int in COL_RES:
		var wz := jr - EDGE_EXT
		var dz := 0
		var jj := wz
		if wz < 0:
			dz = -1
			jj = wz + RES - 1
		elif wz > RES - 1:
			dz = 1
			jj = wz - (RES - 1)
		m.append_array(_row(cell + Vector2i(-1, dz), jj, RES - 1 - EDGE_EXT, EDGE_EXT))
		m.append_array(_row(cell + Vector2i(0, dz), jj, 0, RES))
		m.append_array(_row(cell + Vector2i(1, dz), jj, 1, EDGE_EXT))
	var band := 8
	for j: int in COL_RES:
		if j >= band and j < COL_RES - band:
			for i: int in band:
				m[j * COL_RES + i] += _profile[j * COL_RES + i]
				m[j * COL_RES + COL_RES - 1 - i] += _profile[j * COL_RES + COL_RES - 1 - i]
		else:
			for i: int in COL_RES:
				m[j * COL_RES + i] += _profile[j * COL_RES + i]
	_shapes[slot].map_data = m
	# Each floor block's top: FLOOR_GAP under the lowest height over it.
	var blocks: Array = _floors[slot]
	var span := (CELL + 2.0 * SLAB_GROW) / float(FLOOR_BLOCKS)
	for bz: int in FLOOR_BLOCKS:
		for bx: int in FLOOR_BLOCKS:
			# Sample index range of the block (its edges plus a metre).
			var lo := -SLAB_GROW + float(bx) * span
			var i0 := clampi(floori(lo) + EDGE_EXT - 1, 0, COL_RES - 1)
			var i1 := clampi(ceili(lo + span) + EDGE_EXT + 1, 0, COL_RES - 1)
			var zlo := -SLAB_GROW + float(bz) * span
			var j0 := clampi(floori(zlo) + EDGE_EXT - 1, 0, COL_RES - 1)
			var j1 := clampi(ceili(zlo + span) + EDGE_EXT + 1, 0, COL_RES - 1)
			var low := 0.0
			for j: int in range(j0, j1 + 1):
				for i: int in range(i0, i1 + 1):
					low = minf(low, m[j * COL_RES + i])
			_set_block(blocks[bz * FLOOR_BLOCKS + bx] as CollisionShape3D, span, low - FLOOR_GAP)


func _set_block(bcs: CollisionShape3D, span: float, top: float) -> void:
	(bcs.shape as BoxShape3D).size = Vector3(span, top - FLOOR_BOTTOM, span)
	bcs.position.y = (top + FLOOR_BOTTOM) * 0.5


## `count` heights of row `j` of `cell` from column `i0`; zeros if the cell
## is not dug.
func _row(cell: Vector2i, j: int, i0: int, count: int) -> PackedFloat32Array:
	var slot: Variant = _cell_slot.get(cell)
	if slot == null:
		return _zeros.slice(0, count)
	var t := _texel(int(slot), i0, j)
	return _col.slice(t, t + count)


## Flattens every dug cell again (the replay re-digs what happened before
## its window). Slots and slab holes stay.
func reset_visuals() -> void:
	_hgt.fill(0.0)
	_col.fill(0.0)
	_soil.fill(0.0)
	for slot: int in _dirty.size():
		_dirty[slot] = 1
	_any_dirty = true
	_gpu_dirty = true
	flush()
