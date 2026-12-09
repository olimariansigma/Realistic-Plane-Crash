extends SceneTree
## Keyboard controls smoke test (the Windows build's flight controls).
## Run: godot --headless --path . -s res://tests/smoke_keys.gd
##
## Builds a real flight scene on the runway and injects key events the way a
## keyboard would: holding W/S pushes/pulls the stick, A/D rolls, Q/E yaws, Shift
## opens the throttle and Ctrl closes it, G/V/N toggle gear, flaps and spoilers,
## B holds the brakes, and released keys let the stick spring back.

var _scene: FlightScene
var _t := 0.0
var _step := 0
var _started := false
var _notes: PackedStringArray = []


func _process(delta: float) -> bool:
	if not _started:
		_started = true
		var game := GameState.instance()
		game.selected_id = "abius_a320"
		game.start_mode = GameState.StartMode.RUNWAY
		_scene = (load("res://scenes/flight/flight.tscn") as PackedScene).instantiate() as FlightScene
		root.add_child(_scene)
		return false
	_t += delta
	if _t < 0.5:
		return false
	if _step == 99:
		return false
	var c := _scene.aircraft.controls
	match _step:
		0:
			_key(KEY_S, true)
			_key(KEY_D, true)
			_key(KEY_E, true)
			_key(KEY_SHIFT, true)
			_next()
		1:
			if _t < 1.2:
				return false
			if c.pitch < 0.5 or c.roll < 0.5 or c.yaw < 0.5:
				return _fail("held S/D/E gave pitch %.2f roll %.2f yaw %.2f" % [c.pitch, c.roll, c.yaw])
			if c.throttle < 0.2:
				return _fail("held Shift gave throttle %.2f" % c.throttle)
			_notes.append("hold: pitch %.2f roll %.2f yaw %.2f thr %.2f" % [c.pitch, c.roll, c.yaw, c.throttle])
			for k: Key in [KEY_S, KEY_D, KEY_E, KEY_SHIFT]:
				_key(k, false)
			_key(KEY_W, true)
			_key(KEY_CTRL, true)
			_next()
		2:
			if _t < 1.2:
				return false
			if c.pitch > -0.5:
				return _fail("held W gave pitch %.2f" % c.pitch)
			if c.throttle > 0.05:
				return _fail("held Ctrl left throttle at %.2f" % c.throttle)
			_key(KEY_W, false)
			_key(KEY_CTRL, false)
			_next()
		3:
			if _t < 1.0:
				return false
			if absf(c.pitch) > 0.05 or absf(c.roll) > 0.05 or absf(c.yaw) > 0.05:
				return _fail("released keys left the stick at %.2f / %.2f / %.2f" % [c.pitch, c.roll, c.yaw])
			var gear := c.gear_down
			var flap := c.flap_step
			var spoil := c.spoilers
			_tap(KEY_G)
			_tap(KEY_V)
			_tap(KEY_N)
			_key(KEY_B, true)
			_set_meta_state(gear, flap, spoil)
			_next()
		4:
			if _t < 0.3:
				return false
			var was: Array = _scene.get_meta(&"keys_before")
			if c.gear_down == bool(was[0]):
				return _fail("G did not move the gear lever")
			if c.flap_step != int(was[1]) + 1:
				return _fail("V did not lower the flaps (%d -> %d)" % [int(was[1]), c.flap_step])
			if c.spoilers == bool(was[2]):
				return _fail("N did not toggle the spoilers")
			if c.brake < 1.0:
				return _fail("held B did not set the brakes")
			_key(KEY_B, false)
			_notes.append("G, V, N, B ok")
			print("SMOKE PASS: keyboard | %s" % " | ".join(_notes))
			_finish(0)
	return false


## Frees the flight and the stand-alone GameState first: quitting with them
## alive leaves resources in use at exit (an ERROR line).
func _finish(code: int) -> void:
	# Looping engine sounds still playing at exit keep their streams alive.
	# The flight is paused first: SoundDirector restarts a stopped loop on
	# its next frame, and that left the streams in use about half the time.
	_scene.process_mode = Node.PROCESS_MODE_DISABLED
	for player: Node in _scene.find_children("*", "AudioStreamPlayer3D", true, false):
		(player as AudioStreamPlayer3D).stop()
		(player as AudioStreamPlayer3D).stream = null
	for player: Node in _scene.find_children("*", "AudioStreamPlayer", true, false):
		(player as AudioStreamPlayer).stop()
		(player as AudioStreamPlayer).stream = null
	await process_frame
	_scene.queue_free()
	_step = 99
	var game := GameState.instance()
	if not game.is_inside_tree():
		game.free()
	# The audio thread lets go of stopped playbacks a few mixes later, in
	# real time (headless fixed-fps frames take next to none).
	for i: int in 10:
		OS.delay_msec(30)
		await process_frame
	quit(code)


func _set_meta_state(gear: bool, flap: int, spoil: bool) -> void:
	_scene.set_meta(&"keys_before", [gear, flap, spoil])


func _next() -> void:
	_step += 1
	_t = 0.0


func _key(code: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = pressed
	Input.parse_input_event(e)


func _tap(code: Key) -> void:
	_key(code, true)
	Input.flush_buffered_events()
	_key(code, false)


func _fail(message: String) -> bool:
	print("SMOKE FAIL: keyboard | %s" % message)
	_finish(1)
	# Not true: that would end the main loop before _finish frees the scene.
	return false
