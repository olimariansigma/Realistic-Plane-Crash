class_name RubblePool
extends Node3D
## The pieces a collapsing building comes down in: a fixed pool of box
## rigid bodies, drawn through one MultiMesh with the building shader, so a
## block looks like the facade it was cut from.
##
## WorldDamage cuts a collapsing building into blocks (`collapse_building`):
## the bottom floors become a heap that stays put, the storeys above it are
## crushed to dust, and everything higher falls. A falling block whose
## velocity changes by more than SHATTER_DV in one tick (it hit the heap, the
## ground, another block or the wreck) breaks into up to eight pieces with
## half its size, thrown apart; small pieces hit harder than CRUSH_DV are
## pulverised. So a tower pancakes floor by floor into a spreading pile.
##
## Blocks are on the world layer and see the airframe: a falling floor slab
## lands on the wreck with its full weight, through the contact loads the
## structure monitor reads (it is not ground: only static bodies are).
## A block still for REST_TIME is frozen in place, still solid. A settled
## block is reused only when nothing is free, and leaves a drawn copy
## behind (`_left`), so a heap never loses pieces.

signal shattered(pos: Vector3, size: float, color: Color)

const LAYER_WORLD := 1
const LAYER_AIRFRAME := 2
## Loose pieces' layer: a block on it is shoved by the airframe and does not
## shove back (Jolt masks are one-way).
const LAYER_DEBRIS := 4
## A building is mostly air: ~250 kg per cubic metre of its volume.
const DENSITY := 250.0
const MIN_MASS := 40.0
const MAX_MASS := 150000.0
const SHATTER_DV := 7.0
## A piece of a collapsing building is already cracked through: it breaks
## at this velocity change (a fall of under a metre), so floors and
## facades land as broken concrete, not as intact slabs with windows.
const FRAGILE_DV := 2.5
## Share of a fragile block's pieces that stay solid when it breaks; the rest
## is dust. Rubble is about a third of a building's volume, not all of it.
const FRAGILE_KEEP := 0.55
const CRUSH_DV := 18.0
## Blocks with no side over this (m) do not split any more.
const MIN_SPLIT := 1.6
const REST_SPEED_SQ := 0.25
const REST_TIME := 1.0
const GAP := 0.04
## world_building.gdshader style of a broken piece.
const STYLE_RUBBLE := 6.0
const LEFT_CAPACITY := 2048
const PARK := Vector3(0.0, -3000.0, 0.0)
## Ticks after a split before a piece can shatter again (the pieces settle
## their contacts with each other first).
const SPLIT_GRACE := 8
## A block still moving after this long is frozen where it is.
const MAX_FLIGHT := 20.0

enum State { FREE, FLYING, SETTLED }

## Set by the CrashRecorder: records spawns, splits and hiding for the replay.
var record: Callable
var flying_count: int = 0
var spawned_total: int = 0
var shattered_total: int = 0
## How many bodies may be in use (graphics quality).
var limit: int = 0

var _bodies: Array[RigidBody3D] = []
var _shapes: Array[BoxShape3D] = []
var _state: PackedByteArray
var _shown: PackedByteArray
var _size: PackedVector3Array
var _color: PackedColorArray
var _custom: PackedColorArray
var _prev_v: PackedVector3Array
var _still: PackedFloat32Array
var _born: PackedInt32Array
var _fragile: PackedByteArray
var _shoved: PackedByteArray
var _mm: MultiMesh
var _left: MultiMesh
var _left_count: int = 0
var _ticks: int = 0
var _rng := RandomNumberGenerator.new()
var _material: PhysicsMaterial


func setup(count: int, mesh: Mesh, material: PhysicsMaterial) -> void:
	limit = count
	_material = material
	_rng.seed = 4711
	_state.resize(count)
	_shown.resize(count)
	_size.resize(count)
	_color.resize(count)
	_custom.resize(count)
	_prev_v.resize(count)
	_still.resize(count)
	_born.resize(count)
	_fragile.resize(count)
	_shoved.resize(count)
	for i: int in count:
		var body := RigidBody3D.new()
		body.name = "Rubble%d" % i
		var shape := BoxShape3D.new()
		var cs := CollisionShape3D.new()
		cs.shape = shape
		body.add_child(cs)
		body.collision_layer = 0
		body.collision_mask = 0
		body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		body.freeze = true
		body.physics_material_override = material
		# Rough broken concrete does not roll: tumbling dies out on a pile.
		body.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
		body.angular_damp = 0.8
		body.position = PARK
		add_child(body)
		_bodies.append(body)
		_shapes.append(shape)
	_mm = _make_multimesh("Rubble", mesh, count)
	_left = _make_multimesh("RubbleLeft", mesh, LEFT_CAPACITY)
	set_physics_process(false)


func _make_multimesh(node_name: String, mesh: Mesh, count: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = count
	mm.visible_instance_count = 0 if node_name == "RubbleLeft" else -1
	for i: int in count:
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), PARK))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	# Edited from _process (see WorldBoxes.build).
	mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# Blocks spread over a city block; the bounds are not worth tracking.
	mmi.custom_aabb = AABB(Vector3(-20000.0, -100.0, -20000.0), Vector3(40000.0, 1000.0, 40000.0))
	add_child(mmi)
	return mm


## The rough material the blocks use (for colliders that stand in for them).
func material() -> PhysicsMaterial:
	return _material


func body_count() -> int:
	return _bodies.size()


func body_at(index: int) -> RigidBody3D:
	return _bodies[index]


## Blocks drawn now (for tests).
func shown_count() -> int:
	var n := 0
	for i: int in _shown.size():
		n += _shown[i]
	return n


func free_count() -> int:
	var n := 0
	for i: int in limit:
		if _state[i] == State.FREE:
			n += 1
	return n


## A block of `size` (m) at `xf` (rotation and centre), moving at `vel` and
## spinning at `spin`; `settled` puts it down frozen at once (a heap).
## `color` and `custom` are the building shader's instance data. Returns
## the body slot or -1 when the pool is full. A `fragile` block (cut from a
## collapsing building) breaks at FRAGILE_DV, and so do its pieces. A
## `shoved` one was struck by the aircraft as the building came down: the
## crush pressure has already charged the aircraft for it, so it is pushed
## aside without pushing back (a 150 t rigid tower cab stopped an A380 dead;
## the real one would have crumbled around it).
func spawn(xf: Transform3D, size: Vector3, vel: Vector3, spin: Vector3, color: Color, custom: Color,
		settled: bool = false, fragile: bool = false, shoved: bool = false) -> int:
	var i := _take_slot()
	if i < 0:
		return -1
	_fragile[i] = 1 if fragile else 0
	_shoved[i] = 1 if shoved else 0
	_place(false, i, xf, size, color, custom)
	if record.is_valid():
		record.call(_place.bind(i, xf, size, color, custom))
	_launch(i, size, vel, spin, settled)
	return i


func _launch(i: int, size: Vector3, vel: Vector3, spin: Vector3, settled: bool) -> void:
	var body := _bodies[i]
	body.mass = clampf(DENSITY * size.x * size.y * size.z, MIN_MASS, MAX_MASS)
	body.collision_layer = LAYER_DEBRIS if _shoved[i] == 1 else LAYER_WORLD
	body.collision_mask = LAYER_WORLD | LAYER_AIRFRAME
	spawned_total += 1
	_born[i] = _ticks
	_still[i] = 0.0
	if settled:
		body.freeze = true
		_state[i] = State.SETTLED
		return
	body.freeze = false
	body.linear_velocity = vel
	body.angular_velocity = spin
	body.sleeping = false
	_prev_v[i] = vel
	_state[i] = State.FLYING
	flying_count += 1
	set_physics_process(true)


## Shows slot `i` as a block (recorded: the replay re-applies it).
func _place(_instant: bool, i: int, xf: Transform3D, size: Vector3, color: Color, custom: Color) -> void:
	_shapes[i].size = size
	_size[i] = size
	_color[i] = color
	_custom[i] = custom
	_shown[i] = 1
	_bodies[i].global_transform = xf
	# Not drawn sweeping in from where it was parked.
	_bodies[i].reset_physics_interpolation()
	_mm.set_instance_color(i, color)
	_mm.set_instance_custom_data(i, custom)
	_draw(i)
	set_process(true)


func _hide(_instant: bool, i: int) -> void:
	_shown[i] = 0
	_mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), PARK))


## A drawn copy of a settled block whose body is about to be reused.
func _leave(_instant: bool, xf: Transform3D, size: Vector3, color: Color, custom: Color) -> void:
	if _left_count >= LEFT_CAPACITY:
		return
	_left.set_instance_transform(_left_count, Transform3D(xf.basis.orthonormalized() * Basis.from_scale(size), xf.origin))
	_left.set_instance_color(_left_count, color)
	_left.set_instance_custom_data(_left_count, custom)
	_left_count += 1
	_left.visible_instance_count = _left_count


## A drawn block with no body (a heap piece or a standing stump: WorldDamage
## gives those their colliders). Recorded for the replay.
func leave(xf: Transform3D, size: Vector3, color: Color, custom: Color) -> void:
	_leave(false, xf, size, color, custom)
	if record.is_valid():
		record.call(_leave.bind(xf, size, color, custom))


## What held up the settled blocks in `box` is gone: they fall again.
func wake_in(box: AABB) -> void:
	for i: int in limit:
		if _state[i] != State.SETTLED or not box.has_point(_bodies[i].global_position):
			continue
		var body := _bodies[i]
		body.freeze = false
		body.sleeping = false
		_prev_v[i] = Vector3.ZERO
		_still[i] = 0.0
		_state[i] = State.FLYING
		flying_count += 1
		set_physics_process(true)


func _take_slot() -> int:
	var oldest := -1
	for i: int in limit:
		if _state[i] == State.FREE:
			return i
		if _state[i] == State.SETTLED and (oldest < 0 or _born[i] < _born[oldest]):
			oldest = i
	if oldest < 0:
		return -1
	var body := _bodies[oldest]
	var xf := body.global_transform
	_leave(false, xf, _size[oldest], _color[oldest], _custom[oldest])
	if record.is_valid():
		record.call(_leave.bind(xf, _size[oldest], _color[oldest], _custom[oldest]))
	_release(oldest)
	return oldest


## Takes slot `i` out of the world (hidden, parked, no collisions).
func _release(i: int) -> void:
	if _state[i] == State.FLYING:
		flying_count -= 1
	_state[i] = State.FREE
	var body := _bodies[i]
	body.freeze = true
	body.collision_layer = 0
	body.collision_mask = 0
	body.global_position = PARK
	_hide(false, i)
	if record.is_valid():
		record.call(_hide.bind(i))


func _physics_process(dt: float) -> void:
	_ticks += 1
	if flying_count == 0:
		set_physics_process(false)
		return
	for i: int in limit:
		if _state[i] != State.FLYING:
			continue
		var body := _bodies[i]
		var v := body.linear_velocity
		var dv := (v - _prev_v[i]).length()
		_prev_v[i] = v
		# The first ticks after a split the pieces still push apart.
		if dv > (FRAGILE_DV if _fragile[i] == 1 else SHATTER_DV) and _ticks - _born[i] > SPLIT_GRACE:
			if _shatter(i, dv):
				continue
		var aged := float(_ticks - _born[i]) * dt > MAX_FLIGHT
		if v.length_squared() < REST_SPEED_SQ and body.angular_velocity.length_squared() < 0.25 \
				or body.global_position.y < -60.0 or aged:
			_still[i] += dt
			if _still[i] >= REST_TIME or body.global_position.y < -60.0 or aged:
				body.freeze = true
				_state[i] = State.SETTLED
				flying_count -= 1
		else:
			_still[i] = 0.0


## Block `i` hit something with a velocity change `dv`: it breaks into
## pieces half its size (along each side longer than MIN_SPLIT), or is
## pulverised if it is already small and the hit is hard. Returns false if
## it stays whole.
func _shatter(i: int, dv: float) -> bool:
	var size := _size[i]
	var body := _bodies[i]
	var xf := body.global_transform
	var v := body.linear_velocity
	var splits := Vector3i(2 if size.x > MIN_SPLIT else 1, 2 if size.y > MIN_SPLIT else 1, 2 if size.z > MIN_SPLIT else 1)
	var color := _color[i]
	var custom := _custom[i]
	if splits == Vector3i.ONE:
		if dv < CRUSH_DV:
			return false
		shattered.emit(xf.origin, size.length(), color)
		_release(i)
		return true
	shattered_total += 1
	shattered.emit(xf.origin, size.length(), color)
	var fragile := _fragile[i] == 1
	var shoved := _shoved[i] == 1
	# The fuller the pool, the more of a broken block is dust: hundreds of
	# bodies piled and colliding is what costs a tick its milliseconds.
	var keep := FRAGILE_KEEP * clampf(float(free_count()) / float(maxi(limit, 1)) * 2.5, 0.3, 1.0)
	# Whatever was lying on it loses its support.
	var top := AABB(xf.origin - size * 0.75, size * 1.5)
	top.size.y += 3.0
	wake_in(top)
	var piece := Vector3(size.x / float(splits.x), size.y / float(splits.y), size.z / float(splits.z))
	var dust := color.darkened(0.12)
	# Broken through: concrete inside, no facade any more.
	var broken := Color(STYLE_RUBBLE, custom.g, 0.0, 0.0)
	if int(custom.r) == WorldBoxes.STYLE_VEHICLE:
		# A smashed vehicle comes apart as bare metal, not concrete.
		broken = Color(float(WorldBoxes.STYLE_METAL), custom.g, 0.0, 0.0)
	var first := true
	for a: int in splits.x:
		for b: int in splits.y:
			for c: int in splits.z:
				var local := Vector3((float(a) + 0.5) * piece.x - size.x * 0.5,
						(float(b) + 0.5) * piece.y - size.y * 0.5, (float(c) + 0.5) * piece.z - size.z * 0.5)
				var at := xf * local
				var basis := xf.basis.orthonormalized() * Basis.from_euler(Vector3(
						_rng.randf_range(-0.03, 0.03), _rng.randf_range(-0.05, 0.05), _rng.randf_range(-0.03, 0.03)))
				var out := (at - xf.origin).normalized() if local.length_squared() > 0.01 else Vector3.UP
				var kick := out * dv * _rng.randf_range(0.1, 0.25) + Vector3.UP * dv * 0.05
				var spin := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0), _rng.randf_range(-1.0, 1.0))
				var cut := piece * (1.0 - GAP) - Vector3.ONE * GAP
				if not first and fragile and _rng.randf() > keep:
					continue
				if first:
					# The block itself becomes the first piece.
					first = false
					flying_count -= 1
					_state[i] = State.FREE
					_place(false, i, Transform3D(basis, at), cut, dust, broken)
					if record.is_valid():
						record.call(_place.bind(i, Transform3D(basis, at), cut, dust, broken))
					_launch(i, cut, v + kick, spin, false)
				else:
					spawn(Transform3D(basis, at), cut, v + kick, spin, dust, broken, false, fragile, shoved)
	return true


## Draws every shown block where its body is (also during the replay, which
## writes the bodies' transforms).
func _process(_delta: float) -> void:
	var any := false
	for i: int in limit:
		if _shown[i] == 1:
			_draw(i)
			any = true
	if not any:
		set_process(false)


func _draw(i: int) -> void:
	var xf := _bodies[i].get_global_transform_interpolated()
	_mm.set_instance_transform(i, Transform3D(xf.basis.orthonormalized() * Basis.from_scale(_size[i]), xf.origin))


## Hides every block (the replay then re-applies what happened before its
## window and replays the rest).
func reset_visuals() -> void:
	for i: int in _shown.size():
		if _shown[i] == 1:
			_hide(false, i)
	_left_count = 0
	_left.visible_instance_count = 0
