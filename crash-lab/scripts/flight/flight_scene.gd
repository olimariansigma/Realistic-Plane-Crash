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
## Ditching start: distance (m) from the touchdown point on the lake and the
## glide path, flown east to west along the lake's long axis.
const DITCH_DISTANCE := 3200.0
const DITCH_GLIDE_DEG := 3.0

## True while the report holds the flight paused (opened before rest).
var _report_paused: bool = false
var failure_panel: FailurePanel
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
	if _cutaway != _cutaway_target:
		_cutaway = move_toward(_cutaway, _cutaway_target, delta * 1.6)
		RenderingServer.global_shader_parameter_set(&"cutaway_amount", _cutaway)
		AirframeBuilder.set_cutaway_shader(_cutaway > 0.0)
		if _cutaway == 0.0:
			aircraft.cabin.set_visible(false)


func _on_crash_started() -> void:
	hud.show_message("IMPACT", 2.0)


func _on_crash_cancelled() -> void:
	recorder.resume_recording()
	hud.show_message("DAMAGED - STILL FLYING" if not aircraft.telemetry.on_ground else "DAMAGED", 2.5)


func _on_crash_settled() -> void:
	recorder.stop_recording_after(RECORD_TAIL)
	hud.show_message("WRECK AT REST  -  TAP REPORT", REST_MESSAGE_TIME)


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
	report_screen.show_report(report)
	report_screen.visible = true


func _close_report() -> void:
	if recorder.playing:
		_on_replay_closed()
	report_screen.visible = false
	hud.set_controls_visible(true)
	if _report_paused:
		_report_paused = false
		get_tree().paused = false


func _on_replay_requested() -> void:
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
	if _report_paused and report_screen.visible:
		get_tree().paused = true


func _physics_process(_delta: float) -> void:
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
