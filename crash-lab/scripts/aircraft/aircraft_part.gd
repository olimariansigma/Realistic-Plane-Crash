class_name AircraftPart
extends RigidBody3D
## One structural chunk. Besides being a rigid body it keeps the books the
## structure monitor needs: every force the game applies goes through
## push_force/push_torque so the externally applied load is known exactly.

var def: PartDef
var index: int = 0
var parent_index: int = -1
## Joint to the parent part; null for the root or once broken.
var joint: Generic6DOFJoint3D
## Anchor of that joint in this part's local frame.
var anchor_local: Vector3
## Index of the root of the connected assembly this part currently belongs to.
var assembly_root: int = 0

# Per-tick cache, refreshed by begin_tick().
var xf: Transform3D
var lin_vel: Vector3
var ang_vel: Vector3

# Forces applied by game code this tick (world frame; torque about the CoM).
var ext_force: Vector3
var ext_torque: Vector3

# State from the previous tick, for finite-difference accelerations.
var prev_lin_vel: Vector3
var prev_ang_mom: Vector3
var has_prev: bool = false

# Contact summary for the last physics step, filled in _integrate_forces.
var contact_count: int = 0
var contact_impulse: Vector3
var contact_torque_impulse: Vector3
## Sum of the contact impulse magnitudes (N s) this step: the load the part is
## pressed into the ground with, counting a wreck lying on top of it.
var contact_load: float = 0.0
## Largest single contact this step: its world position, impulse, and the
## closing speed along the contact normal. Drives crumple and damage.
var hit_position: Vector3
var hit_impulse: Vector3
var hit_speed: float = 0.0
## Contacts with the static world this step: summed impulse magnitude (N s)
## and their load-weighted centre (world), for soil ploughing and scars.
var ground_load: float = 0.0
var ground_point: Vector3

## Crush energy absorbed so far (J) and the deepest dent (m).
var crush_energy: float = 0.0
var crush_depth: float = 0.0
## Deepest a dent may go on this part (set by the builder from its size).
var crumple_limit: float = 1.0
## Fire intensity 0..1 (0 = not burning) and seconds alight.
var burning: float = 0.0
var burn_time: float = 0.0
## Physics tick of the last impact event raised for this part.
var last_hit_tick: int = -1000
var pending_hit_energy: float = 0.0

# Dent slots mirrored into the crumple shader: centre (part-local) and
# radius, push vector at the centre (part-local) and depth.
const DENT_SLOTS := 4
const DENT_NAMES: Array[StringName] = [&"dent_a", &"dent_b", &"dent_c", &"dent_d"]
const DENT_PUSH_NAMES: Array[StringName] = [&"dent_a_push", &"dent_b_push", &"dent_c_push", &"dent_d_push"]
var _dent: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]
var _dent_push: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]

var visual: Node3D
## Skin pieces (shared with every aircraft of this type) and this part's own
## node for each; an entry goes null once that piece has been torn off.
var pieces: Array[SkinPiece] = []
var piece_nodes: Array[MeshInstance3D] = []
var pieces_left: int = 0
var core_node: MeshInstance3D
var far_node: MeshInstance3D
## The part's fixed skin merged into one mesh, drawn until the first panel
## tears off; then the separate panels take over.
var intact_node: MeshInstance3D
var core_always_visible: bool = false
## The internal structure merged into one mesh, drawn (when the structure is
## on show) until the first member is torn out; then the members themselves.
var frame_node: MeshInstance3D
## Collision hull bounds in the part frame, for telling when two broken-apart
## parts have separated far enough to start colliding.
var hull_aabb: AABB
## Share of the internal structure (by mass) still in place, 1 = whole. A
## part with its frames or spars torn out carries less load at its joint.
var structure_fraction: float = 1.0
var _structure_mass_total: float = 0.0
var _structure_mass_left: float = 0.0
var _structure_broken: bool = false
var _structure_shown: bool = false
## True once any skin has been lost.
var stripped: bool = false
## Share of the skin (by mass) still attached, 1 = whole. Drives how much
## lift the part's aero strips still make.
var skin_fraction: float = 1.0
## False once every hinged control surface on this part has been torn off.
var controls_alive: bool = true
var _skin_mass_total: float = 0.0
var _skin_mass_left: float = 0.0
var _hinged_left: int = -1
## Hidden nodes of pieces already torn off, by piece index (for the replay).
var _released_nodes: Dictionary = {}


func begin_tick() -> void:
	xf = global_transform
	lin_vel = linear_velocity
	ang_vel = angular_velocity


func push_force(force: Vector3, world_pos: Vector3) -> void:
	var r := world_pos - xf.origin
	apply_force(force, r)
	ext_force += force
	ext_torque += r.cross(force)


func push_central_force(force: Vector3) -> void:
	apply_central_force(force)
	ext_force += force


func push_torque(torque: Vector3) -> void:
	apply_torque(torque)
	ext_torque += torque


func velocity_at(world_pos: Vector3) -> Vector3:
	return lin_vel + ang_vel.cross(world_pos - xf.origin)


## Angular momentum about the CoM in the world frame. The body's principal
## axes are its local axes by construction (see AirframeBuilder).
func angular_momentum() -> Vector3:
	var b := xf.basis
	var w_local := b.transposed() * ang_vel
	return b * (w_local * inertia)


## Records a dent of `depth` metres centred at `local_pos`, pushed along
## `local_dir`. A hit near an existing dent deepens and widens it (a nose
## ploughing on crushes further back); otherwise a free slot is used, or the
## shallowest dent is replaced by a deeper one. Only touches the shader when
## something changes.
func add_dent(local_pos: Vector3, local_dir: Vector3, depth: float) -> void:
	if pieces.is_empty() or depth < 0.02:
		return
	depth = minf(depth, crumple_limit)
	crush_depth = maxf(crush_depth, depth)
	var slot := -1
	for k: int in DENT_SLOTS:
		var d := _dent[k]
		if d.w > 0.0 and local_pos.distance_to(Vector3(d.x, d.y, d.z)) < d.w * 0.8:
			var old_depth := _dent_push[k].length()
			var new_depth := minf(old_depth + depth * 0.6, crumple_limit)
			var dir := (_dent_push[k].normalized() + local_dir * 0.5).normalized()
			_dent_push[k] = dir * new_depth
			# The crushed zone creeps toward the new contact.
			var centre := Vector3(d.x, d.y, d.z).lerp(local_pos, 0.3)
			_dent[k] = Vector4(centre.x, centre.y, centre.z, maxf(d.w, _dent_radius(new_depth)))
			crush_depth = maxf(crush_depth, new_depth)
			_push_all_dents()
			return
	var shallowest := INF
	for k: int in DENT_SLOTS:
		if _dent[k].w <= 0.0:
			slot = k
			break
		var dk := _dent_push[k].length()
		if dk < shallowest:
			shallowest = dk
			slot = k
	if _dent[slot].w > 0.0 and depth <= shallowest:
		return
	_dent[slot] = Vector4(local_pos.x, local_pos.y, local_pos.z, _dent_radius(depth))
	_dent_push[slot] = local_dir * depth
	_push_all_dents()


func _dent_radius(depth: float) -> float:
	return clampf(depth * 2.5 + 0.8, 0.8, crumple_limit * 3.5)


func _push_all_dents() -> void:
	_push_dents(far_node)
	if intact_node != null:
		_push_dents(intact_node)
	if frame_node != null:
		_push_dents(frame_node)
	for i: int in piece_nodes.size():
		# Hinged pieces have their own mesh frame, so part-local dents do not apply.
		if piece_nodes[i] != null and pieces[i].control == SkinPiece.Surface.NONE:
			_push_dents(piece_nodes[i])


## Dent slot `slot` as (centre x, y, z, radius); radius 0 means unused.
func dent_slot(slot: int) -> Vector4:
	return _dent[slot]


func dent_push(slot: int) -> Vector3:
	return _dent_push[slot]


## Every slot as [centre/radius, push, ...], for the replay.
func dent_state() -> Array:
	var out: Array = []
	for k: int in DENT_SLOTS:
		out.append(_dent[k])
		out.append(_dent_push[k])
	return out


## Shows the given dent state (as from dent_state(); empty = no dents) on the
## meshes without touching the recorded damage. Used by the replay to rewind
## and re-apply crumpling.
func show_dents(state: Array) -> void:
	_show_dents_on(far_node, state)
	if intact_node != null:
		_show_dents_on(intact_node, state)
	if frame_node != null:
		_show_dents_on(frame_node, state)
	for i: int in piece_nodes.size():
		var node := piece_nodes[i] if piece_nodes[i] != null else _released_nodes.get(i) as MeshInstance3D
		if node != null and pieces[i].control == SkinPiece.Surface.NONE:
			_show_dents_on(node, state)


func _show_dents_on(mesh: MeshInstance3D, state: Array) -> void:
	if mesh == null:
		return
	for k: int in DENT_SLOTS:
		var has := state.size() >= k * 2 + 2
		mesh.set_instance_shader_parameter(DENT_NAMES[k], state[k * 2] if has else Vector4.ZERO)
		mesh.set_instance_shader_parameter(DENT_PUSH_NAMES[k], state[k * 2 + 1] if has else Vector3.ZERO)


func _push_dents(mesh: MeshInstance3D) -> void:
	if mesh == null:
		return
	for k: int in DENT_SLOTS:
		mesh.set_instance_shader_parameter(DENT_NAMES[k], _dent[k])
		mesh.set_instance_shader_parameter(DENT_PUSH_NAMES[k], _dent_push[k])


func set_scorch(amount: float) -> void:
	if far_node != null:
		far_node.set_instance_shader_parameter(&"scorch", amount)
	if intact_node != null:
		intact_node.set_instance_shader_parameter(&"scorch", amount)
	if frame_node != null:
		frame_node.set_instance_shader_parameter(&"scorch", amount)
	if core_node != null:
		core_node.set_instance_shader_parameter(&"scorch", amount)
	for node: MeshInstance3D in piece_nodes:
		if node != null:
			node.set_instance_shader_parameter(&"scorch", amount)


## Index of the attached piece nearest to `local_pos`, or -1 if none lies
## within `max_distance`. Structure only qualifies once the skin over it has
## gone, and only with `allow_structure`.
func nearest_piece(local_pos: Vector3, max_distance: float, allow_structure: bool = true) -> int:
	var best := -1
	var best_d := max_distance * max_distance
	for i: int in pieces.size():
		if piece_nodes[i] == null:
			continue
		var piece := pieces[i]
		if piece.structure and (not allow_structure or (piece.cover >= 0 and piece_nodes[piece.cover] != null)):
			continue
		var d := pieces[i].center.distance_squared_to(local_pos)
		if d < best_d:
			best_d = d
			best = i
	return best


## Tears skin piece `index` off this part. Returns the node that was showing
## it (now hidden), so its dents and scorch can be copied onto the flying
## chunk; the caller owns spawning that chunk.
func release_piece(index: int) -> MeshInstance3D:
	var node := piece_nodes[index]
	if node == null:
		return null
	piece_nodes[index] = null
	_released_nodes[index] = node
	pieces_left -= 1
	if _hinged_left < 0:
		# First loss: take stock of what the part had.
		_hinged_left = 0
		for piece: SkinPiece in pieces:
			if piece.structure:
				_structure_mass_total += piece.mass
				continue
			_skin_mass_total += piece.mass
			if piece.control != SkinPiece.Surface.NONE:
				_hinged_left += 1
		_skin_mass_left = _skin_mass_total
		_structure_mass_left = _structure_mass_total
		if _hinged_left == 0:
			_hinged_left = 1 << 20  # all-moving or fixed: nothing to lose
	if pieces[index].structure:
		_structure_mass_left -= pieces[index].mass
		structure_fraction = clampf(_structure_mass_left / maxf(_structure_mass_total, 1.0), 0.0, 1.0)
		node.visible = false
		mass = maxf(mass - pieces[index].mass, def.mass * 0.4)
		if not _structure_broken:
			# Hand over from the merged structure to the separate members.
			_structure_broken = true
			if frame_node != null:
				frame_node.visible = false
			_show_members(_structure_shown)
		return node
	_skin_mass_left -= pieces[index].mass
	skin_fraction = clampf(_skin_mass_left / maxf(_skin_mass_total, 1.0), 0.0, 1.0)
	if pieces[index].control != SkinPiece.Surface.NONE:
		_hinged_left -= 1
		controls_alive = _hinged_left > 0
	node.visible = false
	mass = maxf(mass - pieces[index].mass, def.mass * 0.4)
	if not stripped:
		stripped = true
		# From now on the part is drawn piece by piece at any distance, over
		# its exposed structure.
		if far_node != null:
			far_node.visible = false
		if intact_node != null:
			# Hand over from the merged skin to the separate panels.
			intact_node.visible = false
			for k: int in piece_nodes.size():
				if piece_nodes[k] != null and not pieces[k].structure:
					piece_nodes[k].visible = true
		for other: MeshInstance3D in piece_nodes:
			if other != null:
				other.visibility_range_end = 0.0
		if core_node != null:
			core_node.visibility_range_end = 0.0
		if frame_node != null:
			frame_node.visibility_range_end = 0.0
		show_structure(true)
	return node


## Shows or hides what is under the skin: floor, frames and stringers or
## spars and ribs. A stripped part keeps it on show regardless.
func show_structure(show: bool) -> void:
	show = show or stripped or core_always_visible
	_structure_shown = show
	if core_node != null:
		core_node.visible = show
	if _structure_broken:
		_show_members(show)
	elif frame_node != null:
		frame_node.visible = show


func _show_members(show: bool) -> void:
	for k: int in piece_nodes.size():
		if piece_nodes[k] != null and pieces[k].structure:
			piece_nodes[k].visible = show


## Joint strength left, from the structure still in place: a fuselage bay
## with its frames torn out cannot carry the load an intact one does.
func strength() -> float:
	return lerpf(0.4, 1.0, structure_fraction)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var n := state.get_contact_count()
	contact_count = 0
	contact_impulse = Vector3.ZERO
	contact_torque_impulse = Vector3.ZERO
	contact_load = 0.0
	ground_load = 0.0
	hit_speed = 0.0
	hit_impulse = Vector3.ZERO
	if n == 0:
		return
	var ground_sum := Vector3.ZERO
	var origin := state.transform.origin
	var best := -1.0
	for i: int in n:
		if _is_loose(state, i):
			continue
		contact_count += 1
		var j := state.get_contact_impulse(i)
		var pos := state.get_contact_collider_position(i)
		contact_impulse += j
		var j_len := j.length()
		contact_load += j_len
		contact_torque_impulse += (pos - origin).cross(j)
		if state.get_contact_collider_object(i) is StaticBody3D:
			ground_load += j_len
			ground_sum += pos * j_len
		var mag := j.length_squared()
		if mag > best:
			best = mag
			hit_position = pos
			hit_impulse = j
			var normal := state.get_contact_local_normal(i)
			var rel := state.get_contact_local_velocity_at_position(i) \
					- state.get_contact_collider_velocity_at_position(i)
			hit_speed = maxf(-rel.dot(normal), 0.0)
	if ground_load > 0.0:
		ground_point = ground_sum / ground_load


## True if contact `i` is with a loose panel or shard. Those bounce off the
## airframe but do not push it (its mask leaves out their layers, which in
## Godot's Jolt makes the contact one-way), yet Jolt still reports them here;
## counted, they would read as phantom loads in the structure monitor and as
## impacts that crush the part.
func _is_loose(state: PhysicsDirectBodyState3D, i: int) -> bool:
	var other := state.get_contact_collider_object(i) as CollisionObject3D
	return other != null and (other.collision_layer & collision_mask) == 0
