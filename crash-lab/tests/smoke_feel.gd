extends SceneTree
## Headless test of what makes a crash satisfying: camera shake, phone
## vibration, the score and personal bests, the impact replay and the
## touchdown rating. Run: godot --headless --path . --fixed-fps 60 -s res://tests/smoke_feel.gd
##
## Checks the parts on their own (records file, haptics rate limit, grades, the
## replay's speed curve, shake that decays to nothing and is switchable), then
## crashes a real aircraft in a flight scene and checks that the crash shook
## the camera and buzzed, that the wreck at rest got a tally and a record on
## disk, that the impact replay started by itself, slowed through the hit and
## handed the wreck back, and that a second one runs from the REPLAY button.
## What it cannot say is how any of it feels: that needs a phone.
## With `-- city` the aircraft goes into a mid-rise building at 120 m/s instead
## (a collapse that is still landing when the wreck is at rest: the replay must
## wait for it, since it freezes the world).

const RECORDS := "user://records_smoke.cfg"
const MAX_SECONDS := 150.0

var _scene: FlightScene
var _t := 0.0
var _started := false
var _step := 0
var _step_t := 0.0
var _notes: PackedStringArray = []
var _peak_trauma := 0.0
var _pulses_at_start := 0
var _min_speed := 9.0
var _max_speed := 0.0
var _impact_t := 0.0
var _shook_in_replay := false
var _city := false


func _process(delta: float) -> bool:
	if not _started:
		_started = true
		if not _parts():
			return true
		_city = "city" in OS.get_cmdline_user_args()
		var game := GameState.instance()
		game.selected_id = "abius_a320"
		game.start_mode = GameState.StartMode.AIRBORNE
		_scene = (load("res://scenes/flight/flight.tscn") as PackedScene).instantiate() as FlightScene
		root.add_child(_scene)
		return false
	_t += delta
	_step_t += delta
	if _t > MAX_SECONDS:
		return _fail("timed out in step %d" % _step)
	if _t < 0.5:
		return false
	var cam := _scene.camera_rig
	_peak_trauma = maxf(_peak_trauma, cam.trauma())
	match _step:
		0:
			if not _touchdown():
				return true
			if _city:
				if not _aim_at_building():
					return _fail("no mid-rise building with a clear lane to fly into")
			else:
				# A 25 degree dive from 120 m, as shot.gd does: the ground in about 2 s.
				var basis := Basis(Vector3.RIGHT, deg_to_rad(-25.0))
				var v := _scene.def.v_cruise * 0.75
				_scene.aircraft.teleport(Transform3D(basis, World.RUNWAY_START + Vector3(0.0, 120.0, -300.0)),
						basis * Vector3(0.0, 0.0, -v))
			_pulses_at_start = Haptics.count
			_next()
		1:
			if _scene.director.settled:
				_next()
		2:
			if _peak_trauma < 0.2:
				return _fail("the crash barely shook the camera (peak trauma %.2f)" % _peak_trauma)
			if Haptics.count <= _pulses_at_start:
				return _fail("the crash raised no vibration pulse")
			# The setting switches shake off: nothing is added with it off.
			var before := cam.trauma()
			cam.shake_enabled = false
			cam.add_trauma(0.8)
			if cam.trauma() > before + 0.0001:
				return _fail("shake is still added with the setting off")
			cam.shake_enabled = _scene._settings.screen_shake
			_notes.append("crash: trauma %.2f, %d pulses" % [_peak_trauma, Haptics.count - _pulses_at_start])
			var tally := _scene._tally
			if tally == null:
				return _fail("a wreck at rest has no tally")
			if tally.score <= 0 or tally.joints_broken <= 0:
				return _fail("the dive scored %d with %d joints broken" % [tally.score, tally.joints_broken])
			if not tally.lines(false)[0].begins_with("DESTRUCTION"):
				return _fail("the tally headline reads '%s'" % tally.lines(false)[0])
			if not _scene.post_bar.visible:
				return _fail("the RETRY / REPLAY / REPORT bar is not shown at rest")
			var key := RecordsStore.key(String(_scene.def.id), int(GameState.instance().start_mode))
			if not FileAccess.file_exists(RECORDS):
				return _fail("no records file was written")
			if RecordsStore.best(key) != tally.score:
				return _fail("best %d is not the score %d" % [RecordsStore.best(key), tally.score])
			_notes.append("score %d (%s)" % [tally.score, CrashTally.grade(tally.score)])
			_impact_t = _scene.recorder.impact_time()
			if _impact_t <= 0.0 or _impact_t >= _scene.recorder.duration():
				return _fail("the first impact is at %.2f s of a %.2f s replay"
						% [_impact_t, _scene.recorder.duration()])
			_notes.append("impact at %.1f s of %.1f" % [_impact_t, _scene.recorder.duration()])
			_next()
		3:
			# Shake dies away on its own (a late collapse may add some after rest).
			if cam.trauma() > 0.0:
				if _step_t > 10.0:
					return _fail("shake never died away (%.2f)" % cam.trauma())
				return false
			_next()
		4:
			# The impact replay starts by itself a moment after rest.
			_watch_replay()
			if _scene._highlight:
				if not _scene.recorder.playing:
					return _fail("the impact replay is on but nothing plays")
				if _scene.world.damage.busy():
					return _fail("the impact replay froze a world that was still collapsing")
				_notes.append("replay %.1f s after rest" % _step_t)
				_next()
			elif _step_t > FlightScene.HIGHLIGHT_PATIENCE + 6.0:
				return _fail("the impact replay did not start by itself (busy: %s)" % _scene.world.damage.busy())
		5:
			_watch_replay()
			if not _scene._highlight:
				return _after_replay("automatic")
			if _step_t > 40.0:
				return _fail("the impact replay never ended (at %.1f s, speed %.2f)"
						% [_scene.recorder.progress() * _scene.recorder.duration(), _scene.recorder.speed])
		6:
			# The REPLAY button runs it again.
			_min_speed = 9.0
			_max_speed = 0.0
			_shook_in_replay = false
			_scene.post_bar.replay_pressed.emit()
			if not _scene._highlight:
				return _fail("REPLAY did not start the impact replay")
			_next()
		7:
			_watch_replay()
			if not _scene._highlight:
				return _after_replay("button")
			if _step_t > 40.0:
				return _fail("the second impact replay never ended")
		8:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(RECORDS))
			print("SMOKE PASS: feel | " + " | ".join(_notes))
			quit(0)
			return true
	return false


## The things that need no scene.
func _parts() -> bool:
	RecordsStore.path = RECORDS
	DirAccess.remove_absolute(ProjectSettings.globalize_path(RECORDS))
	var key := RecordsStore.key("smoke", 0)
	if RecordsStore.best(key) != 0:
		return _fail("a fresh records file has a best")
	if RecordsStore.submit(key, 0) or RecordsStore.submit(key, -5):
		return _fail("a score of nothing counted as a record")
	if not RecordsStore.submit(key, 1200):
		return _fail("a first score is not a record")
	if RecordsStore.submit(key, 800) or RecordsStore.best(key) != 1200:
		return _fail("a lower score replaced the best")
	if not RecordsStore.submit(key, 1300) or RecordsStore.best(key) != 1300:
		return _fail("a higher score did not replace the best")
	if RecordsStore.best(RecordsStore.key("smoke", 1)) != 0:
		return _fail("another start mode shares a best")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(RECORDS))
	# Phone vibration: rate limited, and off when the setting is.
	OS.delay_msec(Haptics.MIN_GAP_MS + 30)
	if Haptics.pulse(50, false):
		return _fail("a pulse went out with vibration switched off")
	if not Haptics.pulse(50):
		return _fail("the first pulse was refused")
	if Haptics.pulse(50):
		return _fail("two pulses went out back to back")
	if Haptics.level_for(5.0e3) != 0.0 or Haptics.level_for(1.0e8) < 0.99 \
			or Haptics.length_for(1.0e8) <= Haptics.length_for(1.0e5):
		return _fail("the impact energy scale is wrong")
	# Grades climb with the score.
	var grades := ""
	for points: int in [0, 1500, 5000, 12000, 25000]:
		grades += CrashTally.grade(points)
	if grades != "DCBAS":
		return _fail("grades by score read %s, not DCBAS" % grades)
	# The replay's speed: real time before the hit, slow at it, real time again.
	var at := 20.0
	if FlightScene.highlight_speed(at - 2.0, at) < 0.99 or FlightScene.highlight_speed(at + 5.0, at) < 0.99:
		return _fail("the impact replay does not run in real time away from the hit")
	if FlightScene.highlight_speed(at, at) > 0.25:
		return _fail("the impact replay is not slow at the hit (%.2f)" % FlightScene.highlight_speed(at, at))
	var last := 2.0
	for i in 16:
		var s := FlightScene.highlight_speed(at - 1.5 + i * 0.1, at)
		if s > last + 0.0001:
			return _fail("the impact replay speeds up before the hit")
		last = s
	for i in 40:
		var s := FlightScene.highlight_speed(at + i * 0.1, at)
		if s < last - 0.0001 and i > 0:
			return _fail("the impact replay slows down again after the hit")
		last = s
	_notes.append("records, haptics, grades, replay curve")
	return true


## The touchdown rating, fed by hand: a flight of 6 s that ends at -0.4 m/s
## is a greaser, one at -2.5 m/s a hard one, and a short hop is not rated.
func _touchdown() -> bool:
	var t := _scene.aircraft.telemetry
	var cases := [[6.0, -0.4, "GREASER"], [6.0, -2.5, "HARD"], [1.0, -0.4, ""]]
	for c: Array in cases:
		_scene.hud.clear_message()
		_scene._air_time = c[0]
		_scene._last_vs = c[1]
		t.on_ground = true
		_scene._watch_touchdown(0.0)
		t.on_ground = false
		var text: String = _scene.hud._toast_label.text if _scene.hud._toast_label.visible else ""
		if (c[2] == "" and text.begins_with("TOUCHDOWN")) or (c[2] != "" and not text.contains(c[2])):
			return _fail("a flight of %.0f s landing at %.1f m/s showed '%s', expected '%s'" % [c[0], c[1], text, c[2]])
	_scene._air_time = 0.0
	_notes.append("touchdown ratings")
	return true


## Level at mid-height into the first mid-rise building that has a clear lane
## west of it (as shot.gd's city mode does).
func _aim_at_building() -> bool:
	var damage: WorldDamage = _scene.world.damage
	for i in damage.building_count():
		var b := damage.building_bounds(i)
		if b.size.y < 25.0 or b.size.y > 60.0:
			continue
		var at := Vector3(b.position.x - 260.0, b.size.y * 0.4, b.get_center().z)
		var lane := AABB(at - Vector3(0.0, 10.0, 20.0), Vector3(255.0, 20.0, 40.0))
		var clear := true
		for j in damage.building_count():
			if j != i and damage.building_bounds(j).intersects(lane):
				clear = false
		if not clear:
			continue
		var basis := Basis(Vector3.UP, -PI * 0.5)
		_scene.aircraft.teleport(Transform3D(basis, at), Vector3(120.0, 0.0, 0.0))
		return true
	return false


func _watch_replay() -> void:
	var r := _scene.recorder
	if _scene._highlight and r.playing:
		_min_speed = minf(_min_speed, r.speed)
		_max_speed = maxf(_max_speed, r.speed)
		_shook_in_replay = _shook_in_replay or _scene.camera_rig.shake_enabled


func _after_replay(what: String) -> bool:
	if _shook_in_replay:
		return _fail("the camera shakes during the %s impact replay" % what)
	if _min_speed > 0.4:
		return _fail("the %s impact replay never slowed down (slowest %.2f)" % [what, _min_speed])
	if _max_speed < 0.9:
		return _fail("the %s impact replay never ran in real time (fastest %.2f)" % [what, _max_speed])
	if _scene.report_screen.visible:
		return _fail("the report screen stayed open after the %s impact replay" % what)
	if not _scene.post_bar.visible:
		return _fail("the bar is not back after the %s impact replay" % what)
	if _scene.camera_rig.shake_enabled != _scene._settings.screen_shake:
		return _fail("shake was not given back after the replay")
	_notes.append("%s replay %.2fx to %.2fx" % [what, _min_speed, _max_speed])
	_next()
	return false


func _next() -> void:
	_step += 1
	_step_t = 0.0


func _fail(msg: String) -> bool:
	printerr("SMOKE FAIL: " + msg)
	quit(1)
	return true
