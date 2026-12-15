class_name FlightScene
extends Node3D
## The playable scene: world, one aircraft, cameras and the HUD.

const HUD_SCENE_PATH := "res://scenes/ui/flight_hud.tscn"
const REPORT_SCENE_PATH := "res://scenes/ui/crash_report.tscn"
## Seconds the recorder keeps running after the wreck is declared at rest.
const RECORD_TAIL := 4.0
## Seconds the "WRECK AT REST" message shows. The report itself only opens
## when the player taps REPORT.
const REST_MESSAGE_TIME := 3.0
## The impact replay: seconds shown before the first impact and after it, and
## the wait after the wreck comes to rest before it starts by itself.
const HIGHLIGHT_LEAD := 1.6
const HIGHLIGHT_TAIL := 7.0
const HIGHLIGHT_DELAY := 1.2
## ... and the longest it waits for falling rubble to land first.
const HIGHLIGHT_PATIENCE := 8.0
## A touchdown counts (and is rated) after this long in the air.
const TOUCHDOWN_AIR_TIME := 4.0
## ... but a sink rate above this is a crash, not a landing to rate.
const TOUCHDOWN_MAX_SINK := 4.5
## Ditching start: distance (m) from the touchdown point on the lake and the
## glide path, flown east to west along the lake's long axis.
const DITCH_DISTANCE := 3200.0
const DITCH_GLIDE_DEG := 3.0

## True while the report holds the flight paused (opened before rest).
var _report_paused: bool = false
var failure_panel: FailurePanel
var post_bar: PostCrashBar
var sound: SoundDirector
var world: World
var aircraft: Aircraft
var camera_rig: CameraRig
var hud: FlightHud
var director: CrashDirector
var recorder: CrashRecorder
var report_screen: CrashReportScreen
var report: CrashReport
var def: AircraftDef

var _game: GameState
var _settings: SettingsStore
var _cutaway: float = 0.0
var _cutaway_target: float = 0.0
var _wreck_view: bool = false
var _rest_report: CrashReport
var _tally: CrashTally
var _air_time: float = 0.0
var _last_vs: float = 0.0
## The impact replay: waiting to start (s), running, and whether it still
## sets its own speed (the player touching a speed button ends that).
var _hl_wait: float = -1.0
var _hl_patience: float = 0.0
var _hl_saved_speed: float = 0.25
var _highlight: bool = false
var _highlight_ramp: bool = false


func _ready() -> void:
	_game = GameState.instance()
	_settings = SettingsStore.instance()
	world = World.new()
	world.name = "World"
	add_child(world)
	world.apply_quality(_settings.graphics_quality)

	def = _game.load_selected()
	aircraft = Aircraft.new()
	aircraft.name = "Aircraft"
	add_child(aircraft)
	aircraft.max_freds = _settings.max_freds()
	aircraft.auto_trim = _settings.auto_trim
	aircraft.weather.configure(_settings.wind_strength, _settings.wind_direction,
			int(Time.get_ticks_usec() % 100000) + 1)
	world.set_weather(aircraft.weather.preset, aircraft.weather.direction * aircraft.weather.speed)
	_spawn(_game.start_mode)

	director = CrashDirector.new()
	director.name = "CrashDirector"
	add_child(director)
	director.setup(aircraft, _settings.graphics_quality, _settings.max_debris())
	director.crash_started.connect(_on_crash_started)
	director.crash_settled.connect(_on_crash_settled)
	director.crash_cancelled.connect(_on_crash_cancelled)
	aircraft.tyre_burst.connect(func(_g: GearUnit, _p: Vector3) -> void: hud.show_message("TYRE BURST", 2.0))
	aircraft.ditched.connect(func() -> void: hud.show_message("DITCHED", 2.5))

	recorder = CrashRecorder.new()
	recorder.name = "CrashRecorder"
	add_child(recorder)
	recorder.setup(aircraft, director)
	# Records all flight; only the last CrashRecorder.WINDOW_SECONDS are kept.
	recorder.start_recording()

	sound = SoundDirector.new()
	sound.name = "Sound"
	add_child(sound)
	sound.setup(aircraft, director, recorder)

	camera_rig = CameraRig.new()
	camera_rig.name = "CameraRig"
	add_child(camera_rig)
	camera_rig.follow(aircraft.root_part, def.wing_span, _eye_point())

	var layer := CanvasLayer.new()
	layer.name = "HudLayer"
	add_child(layer)
	hud = (load(HUD_SCENE_PATH) as PackedScene).instantiate() as FlightHud
	layer.add_child(hud)
	hud.bind(aircraft.controls, aircraft.telemetry, def)
	hud.set_camera_mode_name(camera_rig.mode_name())
	hud.camera_cycle_requested.connect(_on_camera_cycle)
	hud.camera_drag.connect(camera_rig.drag)
	hud.camera_zoom.connect(camera_rig.zoom)
	hud.cutaway_toggled.connect(_on_cutaway_toggled)
	hud.restart_requested.connect(_on_restart)
	hud.hangar_requested.connect(_on_hangar)
	hud.report_requested.connect(_open_report)
	failure_panel = FailurePanel.new()
	failure_panel.name = "FailurePanel"
	failure_panel.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	failure_panel.offset_left = -600.0
	failure_panel.offset_top = 66.0
	failure_panel.offset_bottom = -4.0
	failure_panel.visible = false
	hud.get_node(^"FlightLayer").add_child(failure_panel)
	failure_panel.setup(aircraft)
	failure_panel.closed.connect(func() -> void: failure_panel.visible = false)
	hud.failures_requested.connect(func() -> void:
		failure_panel.refresh()
		failure_panel.visible = not failure_panel.visible)
	hud.touch_blockers.append(failure_panel)
	failure_panel.triggered.connect(func(component: String, action: String) -> void:
		hud.show_message("%s  %s" % [component.to_upper(), action], 3.0))
	_settings.changed.connect(_on_settings_changed)

	report_screen = (load(REPORT_SCENE_PATH) as PackedScene).instantiate() as CrashReportScreen
	report_screen.visible = false
	layer.add_child(report_screen)
	report_screen.replay_requested.connect(_on_replay_requested)
	report_screen.replay_speed_changed.connect(_on_replay_speed)
	report_screen.replay_seek.connect(recorder.scrub)
	report_screen.replay_play_toggled.connect(func() -> void: recorder.set_paused(not recorder.paused))
	report_screen.replay_camera_cycled.connect(_on_replay_camera_cycle)
	recorder.paused_changed.connect(report_screen.set_replay_paused)
	hud.touch_blockers.append(report_screen.replay_panel())
	report_screen.replay_closed.connect(_on_replay_closed)
	post_bar = PostCrashBar.new()
	post_bar.name = "PostCrashBar"
	hud.get_node(^"FlightLayer").add_child(post_bar)
	post_bar.setup()
	post_bar.retry_pressed.connect(_on_restart)
	post_bar.replay_pressed.connect(_start_highlight)
	post_bar.report_pressed.connect(_open_report)
	hud.touch_blockers.append(post_bar)
	_connect_feel()
	report_screen.restart_requested.connect(_on_restart)
	report_screen.hangar_requested.connect(_on_hangar)
	report_screen.close_requested.connect(_close_report)
	recorder.playback_progress.connect(report_screen.set_replay_progress)
	var weather := aircraft.weather
	var wind_note := "" if weather.is_calm() else "  -  WIND %s FROM %03d" % [
			Weather.PRESET_NAMES[weather.preset].to_upper(), roundi(weather.from_deg())]
	var keys_note := "  -  F1: KEYS" if FlightHud.is_desktop() else ""
	hud.show_message("%s  -  %s%s%s" % [def.display_name, GameState.START_MODE_NAMES[_game.start_mode], wind_note,
			keys_note], 4.0)
	print("Flight ready: %s, %d parts, %d surfaces" % [def.id, aircraft.parts.size(), aircraft.surfaces.size()])


func _exit_tree() -> void:
	RenderingServer.global_shader_parameter_set(&"cutaway_amount", 0.0)
	AirframeBuilder.set_cutaway_shader(false)
	PhysicsServer3D.set_active(true)


func _notification(what: int) -> void:
	# Leaving the app mid-flight pauses it, so the player comes back to the
	# pause menu instead of a crash that happened while they were away.
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if hud != null and not report_screen.visible and not get_tree().paused:
			hud.pause()


func _spawn(mode: GameState.StartMode) -> void:
	var start := World.RUNWAY_START
	match mode:
		GameState.StartMode.AIRBORNE:
			aircraft.global_transform = Transform3D(Basis.IDENTITY, start + Vector3(0.0, 900.0, 2600.0))
			aircraft.setup(def)
			aircraft.set_initial_velocity(Vector3(0.0, 0.0, -def.v_cruise))
			aircraft.configure_airborne(def.cruise_throttle)
		GameState.StartMode.ALTITUDE:
			# Level at the chosen height above the ground (hangar setting),
			# on the runway heading at cruise speed, gear up.
			var alt := float(SettingsStore.instance().start_altitude)
			aircraft.global_transform = Transform3D(Basis.IDENTITY,
					start + Vector3(0.0, alt + def.ground_clearance, 2600.0))
			aircraft.setup(def)
			aircraft.set_initial_velocity(Vector3(0.0, 0.0, -def.v_cruise))
			aircraft.configure_airborne(def.cruise_throttle)
		GameState.StartMode.CITY:
			# Level and low, 700 m before the city's near edge, heading into it
			# at a random point along its front and a random height: a crash
			# a few seconds from the start, different every time.
			var rng := RandomNumberGenerator.new()
			rng.randomize()
			var x := WorldCity.ORIGIN.x + float(WorldCity.COLS) * WorldCity.PITCH * rng.randf_range(0.25, 0.75)
			var h := rng.randf_range(40.0, 120.0)
			aircraft.global_transform = Transform3D(Basis.IDENTITY,
					Vector3(x, h + def.ground_clearance, WorldCity.ORIGIN.y + 700.0))
			aircraft.setup(def)
			aircraft.set_initial_velocity(Vector3(0.0, 0.0, -maxf(def.v_rotate * 1.4, def.v_cruise * 0.45)))
			aircraft.configure_airborne(def.cruise_throttle)
		GameState.StartMode.APPROACH:
			# Three-degree glide path to the threshold, landing configuration.
			var dist := 3800.0
			var speed := def.v_rotate * 1.08
			var basis := Basis(Vector3.RIGHT, deg_to_rad(2.0))
			aircraft.global_transform = Transform3D(basis,
					start + Vector3(0.0, dist * tan(deg_to_rad(3.0)) + def.ground_clearance, dist))
			aircraft.setup(def)
			aircraft.set_initial_velocity(Vector3(0.0, -speed * sin(deg_to_rad(3.0)),
					-speed * cos(deg_to_rad(3.0))))
			aircraft.configure_airborne(0.42, true, def.flap_steps_deg.size() - 1)
		GameState.StartMode.DITCHING:
			# Gear up, full flap, on a glide path to the eastern end of the lake,
			# heading west along its long axis: about 1 km of water ahead. The
			# path crosses the airfield at 85-95 m, clear of the tower and radar.
			# Thrust is set for the 3 deg path with the gear up: hands off, every
			# type touches down on the lake; the A350 floats furthest and runs
			# out of water unless flown down a little earlier.
			var touchdown := Lake.CENTER + Vector3(Lake.RADII.x * 0.72, 0.0, 0.0)
			var speed := def.v_rotate * 1.05
			var g := deg_to_rad(DITCH_GLIDE_DEG)
			var basis := Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.RIGHT, deg_to_rad(3.0))
			aircraft.global_transform = Transform3D(basis, touchdown + Vector3(DITCH_DISTANCE,
					Lake.SURFACE_Y + DITCH_DISTANCE * tan(g) + def.ground_clearance, 0.0))
			aircraft.setup(def)
			aircraft.set_initial_velocity(Vector3(-speed * cos(g), -speed * sin(g), 0.0))
			aircraft.configure_airborne(0.15, false, def.flap_steps_deg.size() - 1)
		_:
			aircraft.global_transform = Transform3D(Basis.IDENTITY,
					start + Vector3(0.0, def.ground_clearance, 0.0))
			aircraft.setup(def)


## Pilot's eye in the root part's frame: the captain's seat plus sitting height.
func _eye_point() -> Vector3:
	var root_com := def.parts[0].com
	for block: SeatBlockDef in def.seat_blocks:
		if block.is_crew and block.abreast.size() > 0:
			return Vector3(block.abreast[0], block.floor_y + 1.15, block.z_start - 0.25) - root_com
	return Vector3(0.0, 1.0, -def.wing_span * 0.3)


func _process(delta: float) -> void:
	camera_rig.target_velocity = aircraft.root_part.lin_vel
	if _hl_wait > 0.0:
		if report_screen.visible or get_tree().paused:
			_hl_wait = -1.0
		else:
			_hl_wait -= delta
			if _hl_wait <= 0.0:
				# The replay freezes the world: let a collapse finish landing first.
				if world.damage != null and world.damage.busy():
					_hl_patience -= 0.25
					_hl_wait = 0.25 if _hl_patience > 0.0 else -1.0
				else:
					_start_highlight()
	if _highlight and recorder.playing:
		var t := recorder.progress() * recorder.duration()
		if _highlight_ramp and not recorder.paused:
			recorder.speed = highlight_speed(t, _impact_time())
		if t > _impact_time() + HIGHLIGHT_TAIL or (recorder.paused and recorder.progress() >= 0.999):
			_on_replay_closed()
	if _cutaway != _cutaway_target:
		_cutaway = move_toward(_cutaway, _cutaway_target, delta * 1.6)
		RenderingServer.global_shader_parameter_set(&"cutaway_amount", _cutaway)
		AirframeBuilder.set_cutaway_shader(_cutaway > 0.0)
		if _cutaway == 0.0:
			aircraft.cabin.set_visible(false)


## Impact feel: camera shake and phone vibration from what the aircraft and
## the world go through. Both only while the simulation runs live.
func _connect_feel() -> void:
	camera_rig.shake_enabled = _settings.screen_shake
	aircraft.part_impacted.connect(_on_part_impacted)
	aircraft.fireball.connect(func(pos: Vector3, _v: Vector3, fuel: float) -> void:
		_feel(clampf(fuel / 3000.0, 0.25, 0.9), pos, 200))
	aircraft.tyre_burst.connect(func(_g: GearUnit, pos: Vector3) -> void: _feel(0.1, pos, 60))
	var dmg := world.damage
	if dmg != null:
		dmg.building_breached.connect(func(pos: Vector3, _v: Vector3, _c: Color) -> void: _feel(0.5, pos, 80))
		dmg.building_collapsed.connect(func(center: Vector3, _s: Vector3, _c: Color) -> void: _feel(0.8, center, 300))
		dmg.tank_ruptured.connect(func(pos: Vector3, _kg: float) -> void: _feel(0.6, pos, 200))
		dmg.tree_felled.connect(func(pos: Vector3, _v: Vector3, _h: float) -> void: _feel(0.04, pos, 0))


func _on_part_impacted(_part: AircraftPart, _pos: Vector3, _impulse: Vector3, energy: float) -> void:
	var level := Haptics.level_for(energy)
	if level <= 0.0 or recorder.playing:
		return
	camera_rig.add_trauma(level * 0.3)
	Haptics.pulse(Haptics.length_for(energy), _settings.haptics)


## Shake and buzz for something at `pos`; the buzz only when it is near the camera.
func _feel(amount: float, pos: Vector3, haptic_ms: int) -> void:
	if recorder.playing:
		return
	camera_rig.add_trauma(amount, pos)
	if haptic_ms > 0 and camera_rig.camera.global_position.distance_to(pos) < 400.0:
		Haptics.pulse(haptic_ms, _settings.haptics)


func _on_crash_started() -> void:
	hud.show_message("IMPACT", 2.0)
	post_bar.visible = false
	_tally = null
	_hl_wait = -1.0


func _on_crash_cancelled() -> void:
	post_bar.visible = false
	_tally = null
	_hl_wait = -1.0
	recorder.resume_recording()
	hud.show_message("DAMAGED - STILL FLYING" if not aircraft.telemetry.on_ground else "DAMAGED", 2.5)


func _on_crash_settled() -> void:
	recorder.stop_recording_after(RECORD_TAIL)
	hud.show_message("WRECK AT REST", REST_MESSAGE_TIME)
	_rest_report = InjuryModel.build_report(aircraft, director)
	_tally = CrashTally.build(aircraft, world.damage, _rest_report)
	var key := RecordsStore.key(def.id, int(_game.start_mode))
	var old := RecordsStore.best(key)
	var is_record := RecordsStore.submit(key, _tally.score)
	var record_line := ""
	if is_record:
		record_line = "NEW RECORD" if old <= 0 else "NEW RECORD   (was %d)" % old
	elif old > 0:
		record_line = "BEST  %d" % old
	post_bar.show_tally(_tally.lines(_settings.units_metric), record_line, is_record)
	# The impact plays back by itself (the player can skip it), unless a test is
	# driving. Only for a real wreck: an aircraft that scraped to a stop in one
	# piece can still be flown on, and the replay would freeze it.
	_hl_patience = HIGHLIGHT_PATIENCE
	_hl_wait = HIGHLIGHT_DELAY if _settings.auto_replay and not OS.has_environment("CRASHLAB_AUTOPLAY") \
			and recorder.frames > 120 and _tally.joints_broken > 0 else -1.0


## The REPORT button: the report as things stand now. Opened before the wreck
## has come to rest (or before any crash), the flight is paused behind it.
func _open_report() -> void:
	if report_screen.visible:
		return
	report = InjuryModel.build_report(aircraft, director)
	_game.last_report = report
	_report_paused = not director.settled
	if _report_paused:
		get_tree().paused = true
	hud.set_controls_visible(false)
	post_bar.visible = false
	report_screen.show_report(report)
	report_screen.visible = true


func _close_report() -> void:
	if recorder.playing:
		_on_replay_closed()
	report_screen.visible = false
	hud.set_controls_visible(true)
	post_bar.visible = _tally != null and director.settled
	if _report_paused:
		_report_paused = false
		get_tree().paused = false


## Speed of the impact replay at `t` seconds when the first impact is at
## `impact_t`: real time well before, about a fifth of it at the hit, slow for
## a moment after, then back to real time as the wreck settles.
static func highlight_speed(t: float, impact_t: float) -> float:
	var ease_in := smoothstep(0.0, 1.5, impact_t - t) if t < impact_t else smoothstep(1.2, 3.7, t - impact_t)
	return lerpf(0.2, 1.0, ease_in)


## The impact replay: from just before the first hit, slowing through it,
## orbiting the wreck. Ends by itself, or when the replay bar is closed.
func _start_highlight() -> void:
	if _highlight or recorder.frames < 120:
		return
	_hl_wait = -1.0
	_highlight = true
	_highlight_ramp = true
	_hl_saved_speed = recorder.speed
	post_bar.visible = false
	hud.set_controls_visible(false)
	report_screen.visible = true
	_on_replay_requested()
	var impact := _impact_time()
	recorder.seek(maxf(impact - HIGHLIGHT_LEAD, 0.0) / maxf(recorder.duration(), 0.01))
	recorder.speed = highlight_speed(maxf(impact - HIGHLIGHT_LEAD, 0.0), impact)
	camera_rig.auto_orbit = 0.22


## Where the first impact is in the replay; a crash with no recorded impact
## (a fire, a break-up in the air) is shown from a few seconds before the end.
func _impact_time() -> float:
	var t := recorder.impact_time()
	return t if t > 0.0 else maxf(recorder.duration() - 5.0, 0.0)


func _on_replay_requested() -> void:
	camera_rig.shake_enabled = false
	# The replay freezes the simulation itself and needs the tree running.
	get_tree().paused = false
	report_screen.show_replay_controls(true)
	camera_rig.set_mode(CameraRig.Mode.ORBIT)
	report_screen.set_replay_camera_name(camera_rig.mode_name())
	# Drag to orbit and pinch to zoom work over the replay too.
	hud.replay_camera = true
	hud.clear_message()
	recorder.play()
	report_screen.set_replay_paused(recorder.paused)


func _on_replay_speed(speed: float) -> void:
	_highlight_ramp = false
	recorder.speed = speed


func _on_replay_camera_cycle() -> void:
	camera_rig.cycle_mode()
	report_screen.set_replay_camera_name(camera_rig.mode_name())
	hud.set_camera_mode_name(camera_rig.mode_name())


func _on_replay_closed() -> void:
	recorder.stop()
	hud.replay_camera = false
	aircraft.refresh_surfaces()
	report_screen.show_replay_controls(false)
	camera_rig.shake_enabled = _settings.screen_shake
	camera_rig.auto_orbit = 0.0
	if _highlight:
		# The impact replay opened the screen for its bar only: back to the wreck,
		# and the replay bar's own speed back for the next REPLAY.
		_highlight = false
		recorder.speed = _hl_saved_speed
		report_screen.visible = false
		hud.set_controls_visible(true)
		post_bar.visible = true
		return
	if _report_paused and report_screen.visible:
		get_tree().paused = true


func _physics_process(delta: float) -> void:
	_watch_touchdown(delta)
	for e: EngineUnit in aircraft.engines:
		if e.burned_out:
			e.burned_out = false
			hud.show_message("%s FAILED" % FailurePanel.pretty_name(e.part.name).to_upper(), 3.0)
	# Chase and cockpit views are useless on a tumbling or stationary wreck, but
	# a scrape the aircraft flies away from should not take the view away.
	if director.crash_active and not _wreck_view and camera_rig.mode != CameraRig.Mode.FLYBY \
			and (aircraft.telemetry.integrity < 0.9 or aircraft.root_part.lin_vel.length() < 25.0):
		_wreck_view = true
		camera_rig.set_mode(CameraRig.Mode.ORBIT)
		hud.set_camera_mode_name(camera_rig.mode_name())


## Rates a landing: the sink rate on the last tick before the wheels took
## the weight, after a real flight (not the roll at the start).
func _watch_touchdown(delta: float) -> void:
	var t := aircraft.telemetry
	if t.on_ground:
		if _air_time > TOUCHDOWN_AIR_TIME and not director.crash_active and t.integrity > 0.5 and not recorder.playing:
			var sink := maxf(-_last_vs, 0.0)
			if sink > TOUCHDOWN_MAX_SINK:
				# Not a landing: the crash says what it was.
				_air_time = 0.0
				return
			var word := "GREASER" if sink < 0.6 else ("SMOOTH" if sink < 1.2 else (
					"FIRM" if sink < 2.0 else ("HARD" if sink < 3.0 else "VERY HARD")))
			var rate := "%.1f m/s" % sink if _settings.units_metric else "%d fpm" % roundi(sink * 196.85)
			hud.show_message("TOUCHDOWN  %s  -%s" % [word, rate], 2.5)
			Haptics.pulse(int(lerpf(20.0, 90.0, clampf(sink / 3.0, 0.0, 1.0))), _settings.haptics)
		_air_time = 0.0
	else:
		_air_time += delta
		_last_vs = t.vertical_speed


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key != null and key.pressed and not key.echo and (key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER) \
			and post_bar.is_visible_in_tree() and not report_screen.visible:
		_on_restart()


func _on_camera_cycle() -> void:
	camera_rig.cycle_mode()
	hud.set_camera_mode_name(camera_rig.mode_name())


func _on_cutaway_toggled(enabled: bool) -> void:
	_cutaway_target = 1.0 if enabled else 0.0
	if enabled:
		aircraft.cabin.set_visible(true)


func _on_settings_changed() -> void:
	aircraft.auto_trim = _settings.auto_trim
	world.apply_quality(_settings.graphics_quality)


func _on_restart() -> void:
	get_tree().paused = false
	_game.goto_flight()


func _on_hangar() -> void:
	get_tree().paused = false
	_game.goto_hangar()
