class_name CrashRecorder
extends Node
## Flight recorder for the slow-motion replay.
##
## It records the whole flight from the first tick (keeping the last
## WINDOW_SECONDS of a very long one) and the replay runs from the start of
## it to the wreck coming to rest. Earlier versions started a few seconds
## before the final impact: a building hit followed by a second impact on the
## ground started the replay after the building had been hit.
##
## Every tracked body has a ring buffer of keyframes, allocated on first use
## and written only on ticks where the body is actually moving, so parked
## debris and sleeping wreckage cost nothing. Skin tearing off, dents and
## fires are stored as timed events.
##
## Playback freezes the simulation (the physics server is switched off) and
## writes interpolated transforms straight onto the bodies.
##
## The player drives it like a video: START / PAUSE, a timeline that pauses
## on the frame it is dragged to (the replay only moves again on START), and
## speeds from 0.1x to 4x. It stops on the last frame; START from there plays
## it again from the beginning.

signal playback_progress(fraction: float)
## Emitted whenever playback pauses or resumes (also when it reaches the end).
signal paused_changed(paused: bool)

## The longest flight kept whole (ten minutes: a few MB for the aircraft's
## parts, loose pieces only cost something once they move).
const WINDOW_SECONDS := 600.0
## Keys a track starts with; it doubles as it fills, up to its maximum.
const START_KEYS := 256
const KEY := 8  # floats per key: frame, position xyz, quaternion xyzw
## Loose bodies (dummy limbs, debris, chunks) are keyed every Nth tick.
const LOOSE_EVERY := 3

enum EventKind { PIECE, DENT, FIRE, RESTYLE, LEAVE, ACTION }

var recording: bool = false
var playing: bool = false
## Playback speed relative to real time.
var speed: float = 0.25
## Playback is frozen on the current frame (the replay stays open).
var paused: bool = false
## Physics ticks recorded so far.
var frames: int = 0
## How much flight is kept (set before `setup`; tests shorten it).
var window_seconds: float = WINDOW_SECONDS

## Physics frame of the first major impact of the crash in progress (-1: none).
var _first_impact_frame: int = -1

var _aircraft: Aircraft
var _director: CrashDirector
var _bodies: Array[RigidBody3D] = []
var _always: PackedByteArray
var _tracks: Array[PackedFloat32Array] = []
var _capacity: PackedInt32Array
var _max_capacity: PackedInt32Array
var _head: PackedInt32Array
var _count: PackedInt32Array
var _last_frame: PackedInt32Array
var _cursor: PackedInt32Array
var _tick_rate: float = 60.0
var _window_frames: int = 0
# Index ranges of each group in _bodies: [start, end).
var _parts_end: int = 0
var _freds_end: int = 0
var _debris_end: int = 0
var _chunks_end: int = 0
## Building rubble, when the world has any (a fifth group of loose bodies).
var _rubble: RubblePool

var _event_frame: PackedInt32Array
var _event_kind: PackedByteArray
var _event_data: Array = []
var _event_cursor: int = 0
var _event_start: int = 0
var _crash_frame: int = -1
var _stop_frame: int = -1

var _first_frame: int = 0
## Undo hooks of the world-side effects (scars, fireballs, broken buildings
## and trees): called on rewind before their ACTION events are replayed.
var _resets: Array[Callable] = []
var _time: float = 0.0


func setup(aircraft: Aircraft, director: CrashDirector) -> void:
	_aircraft = aircraft
	_director = director
	_tick_rate = float(Engine.physics_ticks_per_second)
	_window_frames = int(window_seconds * _tick_rate)
	for part: AircraftPart in aircraft.parts:
		_track(part, true, _window_frames)
	_parts_end = _bodies.size()
	var loose := _window_frames / LOOSE_EVERY + 2
	for fred: Fred in aircraft.cabin.freds:
		for limb: RigidBody3D in fred.limbs:
			_track(limb, false, loose)
	_freds_end = _bodies.size()
	for i: int in director.debris.body_count():
		_track(director.debris.body_at(i), false, loose)
	_debris_end = _bodies.size()
	for i: int in director.chunks.body_count():
		_track(director.chunks.body_at(i), false, loose)
	_chunks_end = _bodies.size()
	if WorldDamage.current != null and WorldDamage.current.rubble != null:
		_rubble = WorldDamage.current.rubble
		for i: int in _rubble.body_count():
			_track(_rubble.body_at(i), false, loose)
	var total := _bodies.size()
	_head.resize(total)
	_count.resize(total)
	_last_frame.resize(total)
	_cursor.resize(total)
	_last_frame.fill(-1)
	aircraft.piece_shed.connect(_on_piece_shed)
	aircraft.part_dented.connect(_on_part_dented)
	aircraft.fire_started.connect(_on_fire_started)
	for pool: Node in [director.debris, director.chunks]:
		pool.connect(&"restyled", _on_restyled)
		pool.connect(&"left_behind", _on_left_behind)
	aircraft.crashed.connect(_on_crashed)
	aircraft.major_impact.connect(_on_crashed)
	# An incident the aircraft flew away from is not the crash.
	director.crash_cancelled.connect(func() -> void: _first_impact_frame = -1)
	aircraft.cabin.record = record_action
	add_reset(aircraft.cabin.reset_visuals)
	director.scars.record = record_action
	director.record = record_action
	add_reset(director.scars.clear)
	add_reset(director.fx.clear_fuel_fires)
	if WorldDamage.current != null:
		WorldDamage.current.record = record_action
		add_reset(WorldDamage.current.reset_visuals)
	if _rubble != null:
		_rubble.record = record_action
		add_reset(_rubble.reset_visuals)
	if TerrainDamage.current != null:
		TerrainDamage.current.record = record_action
		add_reset(TerrainDamage.current.reset_visuals)
	set_physics_process(false)
	set_process(false)
	# Run after the aircraft and pools so each tick's final state is captured.
	process_physics_priority = 100


func _track(body: RigidBody3D, always: bool, capacity: int) -> void:
	_bodies.append(body)
	_always.append(1 if always else 0)
	_tracks.append(PackedFloat32Array())
	_capacity.append(0)
	_max_capacity.append(capacity)


func start_recording() -> void:
	if recording or playing:
		return
	recording = true
	set_physics_process(true)


func stop_recording() -> void:
	recording = false
	_stop_frame = -1
	set_physics_process(false)


## Cancels a pending stop and keeps recording (the aircraft moved on).
func resume_recording() -> void:
	if playing:
		return
	_stop_frame = -1
	recording = true
	set_physics_process(true)


## Keeps recording for `seconds` more, then stops: the wreck is still creeping
## when it is declared at rest, and the replay should end where it ends up.
func stop_recording_after(seconds: float) -> void:
	if recording:
		_stop_frame = frames + int(seconds * _tick_rate)


func _add_event(kind: EventKind, data: Variant) -> void:
	if not recording:
		return
	_event_frame.append(frames)
	_event_kind.append(kind)
	_event_data.append(data)


## Records a world-side effect as a timed event. `action` is called with one
## bool, true when it is re-applied on rewind (show the end state at once)
## and false when the replay reaches it (play it out).
func record_action(action: Callable) -> void:
	_add_event(EventKind.ACTION, action)


## `reset` undoes every recorded action of one subsystem.
func add_reset(reset: Callable) -> void:
	_resets.append(reset)


func _on_piece_shed(_part: AircraftPart, _piece: SkinPiece, node: MeshInstance3D, _kick: float) -> void:
	_add_event(EventKind.PIECE, node)


func _on_part_dented(part: AircraftPart) -> void:
	_add_event(EventKind.DENT, [part, part.dent_state()])


func _on_fire_started(source: FireSource) -> void:
	_add_event(EventKind.FIRE, source)


func _on_restyled(node: MeshInstance3D, mesh: Mesh, xform: Transform3D, names: Array, values: Array) -> void:
	_add_event(EventKind.RESTYLE, [node, mesh, xform, names, values])


func _on_left_behind(node: MeshInstance3D) -> void:
	_add_event(EventKind.LEAVE, node)


static func _restyle(d: Array) -> void:
	var node := d[0] as MeshInstance3D
	node.mesh = d[1] as Mesh
	node.transform = d[2] as Transform3D
	var names := d[3] as Array
	var values := d[4] as Array
	for k: int in names.size():
		node.set_instance_shader_parameter(names[k], values[k])


func _on_crashed() -> void:
	_crash_frame = frames
	if _first_impact_frame < 0:
		_first_impact_frame = frames


## Seconds into the replay at which the crash began (0 when none).
func impact_time() -> float:
	if _first_impact_frame < 0:
		return 0.0
	return maxf(float(_first_impact_frame - maxi(frames - _window_frames, 0)) / _tick_rate, 0.0)


func _physics_process(_dt: float) -> void:
	if not recording:
		return
	var frame := frames
	frames += 1
	if _stop_frame >= 0 and frame >= _stop_frame:
		stop_recording()
		return
	_record_range(0, _parts_end, frame)
	if frame % LOOSE_EVERY != 0:
		return
	# Loose bodies only exist in the scene once something has happened.
	if _aircraft.cabin.armed:
		_record_range(_parts_end, _freds_end, frame)
	if _director.debris.flying_count > 0:
		_record_range(_freds_end, _debris_end, frame)
	if _director.chunks.flying_count > 0:
		_record_range(_debris_end, _chunks_end, frame)
	if _rubble != null and _rubble.flying_count > 0:
		_record_range(_chunks_end, _bodies.size(), frame)


func _record_range(from: int, to: int, frame: int) -> void:
	for i: int in range(from, to):
		var body := _bodies[i]
		# A frozen body is parked or settled; a sleeping one has not moved
		# since its last key.
		if body.freeze or (body.sleeping and _last_frame[i] >= 0):
			continue
		var track := _tracks[i]
		if track.is_empty():
			_capacity[i] = mini(START_KEYS, _max_capacity[i])
			track.resize(_capacity[i] * KEY)
			_tracks[i] = track
		var last := _last_frame[i]
		var gap := 1 if _always[i] == 1 else LOOSE_EVERY
		if last >= 0 and frame - last > gap:
			# Re-waking after a pause: pin the old pose to just before now, so
			# playback holds still across the gap instead of drifting.
			_make_room(i)
			var capacity := _capacity[i]
			var prev := posmod(_head[i] - 1, capacity) * KEY
			var slot := _head[i] * KEY
			track[slot] = float(frame - gap)
			for k: int in range(1, KEY):
				track[slot + k] = track[prev + k]
			_head[i] = (_head[i] + 1) % capacity
			_count[i] = mini(_count[i] + 1, capacity)
		_make_room(i)
		var cap := _capacity[i]
		var xf := body.global_transform
		var q := xf.basis.get_rotation_quaternion()
		var at := _head[i] * KEY
		track[at] = float(frame)
		track[at + 1] = xf.origin.x
		track[at + 2] = xf.origin.y
		track[at + 3] = xf.origin.z
		track[at + 4] = q.x
		track[at + 5] = q.y
		track[at + 6] = q.z
		track[at + 7] = q.w
		_head[i] = (_head[i] + 1) % cap
		_count[i] = mini(_count[i] + 1, cap)
		_last_frame[i] = frame


## A full track that may still grow doubles (nothing has been overwritten
## yet, so the oldest key is still the first); one at its maximum wraps.
func _make_room(i: int) -> void:
	if _count[i] == _capacity[i] and _capacity[i] < _max_capacity[i]:
		var grown := mini(_capacity[i] * 2, _max_capacity[i])
		_tracks[i].resize(grown * KEY)
		_head[i] = _capacity[i]
		_capacity[i] = grown


## Length of the replay in seconds (at most WINDOW_SECONDS).
func duration() -> float:
	return float(frames - _first_frame) / _tick_rate


# ---------------------------------------------------------------- playback

## Freezes the simulation and starts the replay at the first recorded frame.
func play() -> void:
	if frames < 2:
		return
	stop_recording()
	if not playing:
		playing = true
		# From the start of the flight, or as far back as is kept.
		_first_frame = maxi(frames - _window_frames, 0)
		_event_start = 0
		while _event_start < _event_frame.size() and _event_frame[_event_start] < _first_frame:
			_event_start += 1
		PhysicsServer3D.set_active(false)
		_aircraft.process_mode = Node.PROCESS_MODE_DISABLED
		_director.debris.process_mode = Node.PROCESS_MODE_DISABLED
		_director.chunks.process_mode = Node.PROCESS_MODE_DISABLED
		_director.set_physics_process(false)
		if _rubble != null:
			# Its _process still draws the blocks where the replay puts them.
			_rubble.set_physics_process(false)
		for body: RigidBody3D in _bodies:
			# Transforms are written per rendered frame, not per physics tick.
			body.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	seek(0.0)
	set_paused(false)
	set_process(true)


## Leaves replay on its final frame (the wreck as it came to rest).
func stop() -> void:
	if not playing:
		return
	seek(1.0)
	set_process(false)


func seek(fraction: float) -> void:
	_time = clampf(fraction, 0.0, 1.0) * duration()
	_rewind()
	_apply(float(_first_frame) + _time * _tick_rate)


## Puts the scene into its state at the start of the window: everything that
## happened before it stays done, everything inside it is undone.
func _rewind() -> void:
	_cursor.fill(0)
	_event_cursor = _event_start
	_director.fx.stop_fires()
	for reset: Callable in _resets:
		reset.call()
	for part: AircraftPart in _aircraft.parts:
		part.show_dents([])
	for i: int in _event_frame.size():
		var data: Variant = _event_data[i]
		var before := i < _event_start
		match _event_kind[i]:
			EventKind.PIECE:
				(data as MeshInstance3D).visible = not before
			EventKind.DENT:
				if before:
					var d := data as Array
					(d[0] as AircraftPart).show_dents(d[1])
			EventKind.FIRE:
				if before:
					_director.fx.start_fire(data as FireSource)
			EventKind.RESTYLE:
				# Pool bodies carry several pieces over a crash: show the one each
				# carried at the start of the window (later events re-apply).
				if before:
					_restyle(data as Array)
			EventKind.LEAVE:
				(data as Node3D).visible = before
			EventKind.ACTION:
				if before:
					(data as Callable).call(true)


## Jumps to `fraction` of the replay from the timeline and holds there:
## dragging the bar pauses playback until START.
func scrub(fraction: float) -> void:
	set_paused(true)
	seek(fraction)


## START / PAUSE. Starting from the last frame plays it again from the top.
func set_paused(value: bool) -> void:
	if not value and _time >= duration() - 0.001:
		seek(0.0)
		playback_progress.emit(0.0)
	if paused == value:
		return
	paused = value
	paused_changed.emit(paused)


## Playback position, 0..1.
func progress() -> float:
	return _time / maxf(duration(), 0.001)


func _process(delta: float) -> void:
	if paused:
		return
	var total := duration()
	_time = minf(_time + delta * speed, total)
	_apply(float(_first_frame) + _time * _tick_rate)
	playback_progress.emit(_time / maxf(total, 0.001))
	if _time >= total:
		set_paused(true)


func _apply(frame: float) -> void:
	for i: int in _bodies.size():
		var count := _count[i]
		var body := _bodies[i]
		if count == 0:
			if _always[i] == 0:
				body.visible = false
			continue
		var track := _tracks[i]
		var capacity := _capacity[i]
		var oldest := posmod(_head[i] - count, capacity)
		if frame < track[oldest * KEY]:
			# Not in the scene yet at this point of the recording.
			if _always[i] == 0:
				body.visible = false
			continue
		body.visible = true
		var c := _cursor[i]
		while c + 1 < count and track[((oldest + c + 1) % capacity) * KEY] <= frame:
			c += 1
		_cursor[i] = c
		var a := ((oldest + c) % capacity) * KEY
		var pos := Vector3(track[a + 1], track[a + 2], track[a + 3])
		var rot := Quaternion(track[a + 4], track[a + 5], track[a + 6], track[a + 7])
		if c + 1 < count:
			var b := ((oldest + c + 1) % capacity) * KEY
			var span := track[b] - track[a]
			var t := clampf((frame - track[a]) / span, 0.0, 1.0) if span > 0.0 else 0.0
			pos = pos.lerp(Vector3(track[b + 1], track[b + 2], track[b + 3]), t)
			rot = rot.slerp(Quaternion(track[b + 4], track[b + 5], track[b + 6], track[b + 7]), t)
		body.global_transform = Transform3D(Basis(rot), pos)
	while _event_cursor < _event_frame.size() and float(_event_frame[_event_cursor]) <= frame:
		var data: Variant = _event_data[_event_cursor]
		match _event_kind[_event_cursor]:
			EventKind.PIECE:
				(data as MeshInstance3D).visible = false
			EventKind.DENT:
				var d := data as Array
				(d[0] as AircraftPart).show_dents(d[1])
			EventKind.FIRE:
				_director.fx.start_fire(data as FireSource)
			EventKind.RESTYLE:
				_restyle(data as Array)
			EventKind.LEAVE:
				(data as Node3D).visible = true
			EventKind.ACTION:
				(data as Callable).call(false)
		_event_cursor += 1
