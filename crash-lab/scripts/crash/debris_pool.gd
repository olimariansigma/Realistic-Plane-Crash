class_name DebrisPool
extends Node3D
## Fixed pool of small rigid-body fragments thrown out by breaks and impacts.
##
## Every body is created once. A body is reused only once its fragment has
## settled, and the settled fragment is first left behind as a static copy, so
## nothing on the ground ever vanishes; while all are flying, new fragments
## are simply not thrown. Fragments
## collide with the world only, and are frozen (static, no collision) as soon
## as they have been still for a moment, so settled wreckage costs nothing.

const LAYER_WORLD := 1
const LAYER_AIRFRAME := 2
const LAYER_DEBRIS := 4
const CLEAR_CHECK_TICKS := 4
## Pieces lying still on the ground: solid to other loose pieces, not to the
## airframe (a sliding hull would otherwise stub into them like kerbs).
const LAYER_SETTLED := 16
const REST_SPEED_SQ := 0.36
const REST_TIME := 0.6
const PARK := Vector3(0.0, -2000.0, 0.0)

enum State { FREE, FLYING, SETTLED }

signal restyled(node: MeshInstance3D, mesh: Mesh, xform: Transform3D, names: Array, values: Array)
signal left_behind(node: MeshInstance3D)

const LOOK_PARAMS: Array[StringName] = [&"tint"]

var capacity: int = 0
## Mean wind near the ground (m/s), for the shards' air loads.
var wind := Vector3.ZERO
## Fragments currently simulated by the physics engine.
var flying_count: int = 0
## Total fragments ever spawned (for tests and the report).
var spawned_total: int = 0

var _bodies: Array[RigidBody3D] = []
var _meshes: Array[MeshInstance3D] = []
var _state: PackedByteArray
var _still: PackedFloat32Array
var _clear: PackedByteArray
var _ticks: int = 0
var _clearance := AirframeClearance.new()
var _next: int = 0
var _rng := RandomNumberGenerator.new()


var _left: Node3D
var _shapes: Array[BoxShape3D] = []
var _sizes: Array[Vector3] = []


func setup(count: int) -> void:
	capacity = count
	_left = Node3D.new()
	_left.name = "Settled"
	add_child(_left)
	_rng.seed = 90210
	_state.resize(count)
	_still.resize(count)
	_clear.resize(count)
	var shapes: Array[BoxShape3D] = []
	var meshes: Array[BoxMesh] = []
	# Panel shard, spar/strut, compact chunk.
	for size: Vector3 in [Vector3(1.3, 0.07, 0.9), Vector3(0.18, 0.18, 1.9), Vector3(0.6, 0.45, 0.7)]:
		var shape := BoxShape3D.new()
		shape.size = size
		shapes.append(shape)
		var mesh := BoxMesh.new()
		mesh.size = size
		meshes.append(mesh)
	var physics := PhysicsMaterial.new()
	physics.friction = 0.6
	physics.bounce = 0.15
	for i: int in count:
		var variant := i % 3
		var body := RigidBody3D.new()
		body.name = "Debris%d" % i
		body.mass = [14.0, 9.0, 30.0][variant]
		body.collision_layer = 0
		body.collision_mask = 0
		body.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
		body.freeze = true
		body.physics_material_override = physics
		body.position = PARK
		body.visible = false
		# Each body its own shape, sized to its fragment's random scale.
		var collider := CollisionShape3D.new()
		var own := shapes[variant].duplicate() as BoxShape3D
		collider.shape = own
		body.add_child(collider)
		_shapes.append(own)
		_sizes.append(shapes[variant].size)
		var mi := MeshInstance3D.new()
		mi.mesh = meshes[variant]
		mi.material_override = AirframeBuilder.material()
		# Debris has no centreline: keep it out of the cutaway clip.
		mi.set_instance_shader_parameter(&"cut_plane_x", 1.0e6)
		mi.set_instance_shader_parameter(&"uv_rect", AirframeBuilder.tile_rect(MeshFactory.TILE_PLAIN))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = 900.0
		body.add_child(mi)
		add_child(body)
		_bodies.append(body)
		_meshes.append(mi)
		_state[i] = State.FREE
	set_physics_process(false)


## Throws `count` fragments from `pos`. `base_velocity` is the velocity of the
## structure they came from; `spread` (m/s) is the random scatter added to it.
func spawn_burst(pos: Vector3, base_velocity: Vector3, spread: float, count: int, color: Color) -> void:
	if capacity == 0:
		return
	for _n: int in mini(count, capacity):
		var i := _take_slot()
		if i < 0:
			break
		var body := _bodies[i]
		_state[i] = State.FLYING
		_still[i] = 0.0
		flying_count += 1
		spawned_total += 1
		var offset := Vector3(_rng.randf_range(-1.0, 1.0), _rng.randf_range(0.2, 1.2), _rng.randf_range(-1.0, 1.0))
		body.freeze = false
		body.collision_layer = LAYER_DEBRIS
		# Shards bounce off each other and the ground at once, and off the
		# wreckage once clear of it (they start inside the hull, at the point
		# of impact; see AirframeClearance).
		body.collision_mask = LAYER_WORLD | LAYER_DEBRIS | LAYER_SETTLED
		_clear[i] = 0
		body.global_transform = Transform3D(
				Basis.from_euler(Vector3(_rng.randf() * TAU, _rng.randf() * TAU, _rng.randf() * TAU)),
				pos + offset)
		body.linear_velocity = base_velocity * _rng.randf_range(0.45, 0.95) + offset.normalized() * spread * _rng.randf_range(0.3, 1.0)
		body.angular_velocity = Vector3(_rng.randf_range(-9.0, 9.0), _rng.randf_range(-9.0, 9.0), _rng.randf_range(-9.0, 9.0))
		body.reset_physics_interpolation()
		body.visible = true
		var mi := _meshes[i]
		var s := _rng.randf_range(0.55, 1.5)
		mi.scale = Vector3(s, s, s)
		_shapes[i].size = _sizes[i] * s
		var tint := color.darkened(_rng.randf_range(0.0, 0.45))
		mi.set_instance_shader_parameter(&"tint", tint)
		restyled.emit(mi, mi.mesh, mi.transform, LOOK_PARAMS, [tint])
	set_physics_process(true)


func _physics_process(dt: float) -> void:
	if flying_count == 0:
		set_physics_process(false)
		return
	_ticks += 1
	for i: int in capacity:
		if _state[i] != State.FLYING:
			continue
		var body := _bodies[i]
		if _clear[i] == 0 and (_ticks + i) % CLEAR_CHECK_TICKS == 0 and _clearance.is_clear(body, _shapes[i]):
			_clear[i] = 1
			body.collision_mask = LAYER_WORLD | LAYER_DEBRIS | LAYER_SETTLED | LAYER_AIRFRAME
		if not body.sleeping:
			PlateAero.apply(body, _shapes[i].size, 1.225, wind, dt)
		if body.linear_velocity.length_squared() < REST_SPEED_SQ or body.global_position.y < -50.0:
			_still[i] += dt
			if _still[i] >= REST_TIME:
				# Settled: leave it lying there, but take it out of the simulation.
				body.freeze = true
				body.collision_layer = LAYER_SETTLED
				body.collision_mask = 0
				_state[i] = State.SETTLED
				flying_count -= 1
		else:
			_still[i] = 0.0


## What held up the settled pieces in `box` is gone (a building came down,
## a rubble block broke): they fall again instead of hanging in the air.
func wake_in(box: AABB) -> void:
	for i: int in capacity:
		if _state[i] != State.SETTLED:
			continue
		var body := _bodies[i]
		if not box.has_point(body.global_position):
			continue
		body.freeze = false
		body.collision_layer = LAYER_DEBRIS
		body.collision_mask = LAYER_WORLD | LAYER_DEBRIS | LAYER_SETTLED | (LAYER_AIRFRAME if _clear[i] == 1 else 0)
		body.sleeping = false
		_state[i] = State.FLYING
		_still[i] = 0.0
		flying_count += 1
		set_physics_process(true)


func _take_slot() -> int:
	for n: int in capacity:
		var i := (_next + n) % capacity
		if _state[i] == State.FREE:
			_next = (i + 1) % capacity
			return i
	for n: int in capacity:
		var i := (_next + n) % capacity
		if _state[i] == State.SETTLED:
			var src := _meshes[i]
			var copy := MeshInstance3D.new()
			copy.mesh = src.mesh
			copy.material_override = src.material_override
			copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			copy.visibility_range_end = src.visibility_range_end
			copy.set_instance_shader_parameter(&"cut_plane_x", 1.0e6)
			copy.set_instance_shader_parameter(&"uv_rect", src.get_instance_shader_parameter(&"uv_rect"))
			copy.set_instance_shader_parameter(&"tint", src.get_instance_shader_parameter(&"tint"))
			_left.add_child(copy)
			copy.global_transform = src.global_transform
			left_behind.emit(copy)
			_next = (i + 1) % capacity
			return i
	return -1


## Transforms of every visible fragment, for the replay recorder.
func body_count() -> int:
	return capacity


func body_at(index: int) -> RigidBody3D:
	return _bodies[index]


## A fuel fireball's push on loose pieces in flight within `radius` of
## `center`: an unconfined kerosene deflagration makes only a few kPa, so
## a few m/s at the edge of the ball, falling to nothing at `radius`.
func blast(center: Vector3, radius: float, dv: float) -> void:
	for i: int in capacity:
		if _state[i] != State.FLYING:
			continue
		var body := _bodies[i]
		var d := body.global_position - center
		var r := d.length()
		if r >= radius:
			continue
		var push := (d / maxf(r, 0.5) + Vector3(0.0, 0.6, 0.0)).normalized() * (dv * (1.0 - r / radius))
		body.apply_central_impulse(push * body.mass)
