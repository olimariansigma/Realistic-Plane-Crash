class_name FlightHud
extends Control
## Touch flight HUD: writes the pilot's ControlState, reads FlightTelemetry.
## Root ignores the mouse so 3D input is never blocked; unconsumed touches
## become camera drag / pinch. Runs while paused so the pause menu works.
##
## Keyboard and mouse (the Windows build, or any phone with a keyboard): the
## keys move the on-screen stick, rudder and throttle exactly as a finger
## would, so they get the same expo, deadzone and smoothing, and the HUD shows
## what the keys are doing. Physical key positions, so WASD stays WASD on
## other layouts. The mouse drags the camera (touch emulation) and its wheel
## zooms. F1 shows the key list (KEY_HELP).

signal camera_cycle_requested
## Finger dragged on free screen area, in px.
signal camera_drag(relative: Vector2)
## Pinch: > 1 zooms in.
signal camera_zoom(factor: float)
signal cutaway_toggled(enabled: bool)
signal restart_requested
signal hangar_requested
signal pause_changed(paused: bool)
## The REPORT button: show the crash report now (any time, crashed or not).
signal report_requested
## The FAIL button: open or close the failures menu.
signal failures_requested

## Controls (such as the failures menu) whose area does not turn the camera.
var touch_blockers: Array[Control] = []
## The crash replay is on: free screen area moves the camera although the
## flight controls are hidden.
var replay_camera: bool = false

const EXPO: float = 1.6
## A held key moves the stick at this many full deflections per second, and a
## released one lets it spring back faster.
const KEY_RATE: float = 2.5
const KEY_RETURN: float = 6.0
## Throttle keys: full range in this many seconds.
const KEY_THROTTLE_TIME: float = 2.5
const WHEEL_STEP: float = 1.12
const KEY_HELP := """KEYBOARD                                     (F1 closes)
W S  /  Up Down        pitch: push / pull
A D  /  Left Right     roll
Q E                    rudder
Shift R  /  Ctrl F     throttle up / down
Z  /  X                throttle idle / full
G                      gear
V  /  C                flaps down / up
B  /  Space (hold)     wheel brakes
N                      spoilers
Tab                    camera view    (mouse drag: look, wheel: zoom)
K                      cutaway
Esc  /  P              pause
F11                    full screen"""
## Seconds per unit of _settings.stick_smoothing.
const SMOOTH_TIME_SCALE: float = 0.25
const TELEMETRY_PERIOD: float = 0.1
const MS_TO_KT: float = 1.94384
const MS_TO_KMH: float = 3.6
const M_TO_FT: float = 3.28084
const MS_TO_FPM: float = 196.85
## sin(30 deg): gravity-vector change that equals full gyro deflection.
const GYRO_FULL_SCALE: float = 0.5

var _controls: ControlState
var _telemetry: FlightTelemetry
var _def: AircraftDef

var _flap: int = 0
var _flap_max: int = 0
var _roll_out: float = 0.0
var _pitch_out: float = 0.0
var _yaw_out: float = 0.0
var _tel_accum: float = 0.0
var _toast_left: float = 0.0
var _stall_phase: float = 0.0
var _gyro_neutral: Vector3 = Vector3.ZERO
var _gyro_have_neutral: bool = false
var _gyro_was_enabled: bool = false
## Free-area touches (camera): two slots, no per-event allocation.
var _cam_index: PackedInt32Array = PackedInt32Array([-1, -1])
var _cam_pos: PackedVector2Array = PackedVector2Array([Vector2.ZERO, Vector2.ZERO])
## Keyboard stick: x roll, y pitch (+ = pull), z rudder; each -1..1.
var _key_axes: Vector3 = Vector3.ZERO
var _help: Label

var _settings: SettingsStore = SettingsStore.instance()

@onready var _flight_layer: Control = %FlightLayer
@onready var _stick: VirtualStick = %Stick
@onready var _rudder: TouchSlider = %RudderSlider
@onready var _throttle: TouchSlider = %ThrottleSlider
@onready var _flap_up: TouchButton = %FlapUpButton
@onready var _flap_down: TouchButton = %FlapDownButton
@onready var _flap_label: Label = %FlapLabel
@onready var _gear: TouchButton = %GearButton
@onready var _brake: TouchButton = %BrakeButton
@onready var _spoilers: TouchButton = %SpoilerButton
@onready var _cam_button: TouchButton = %CamButton
@onready var _cut_button: TouchButton = %CutButton
@onready var _pause_button: TouchButton = %PauseButton
@onready var _report_button: TouchButton = %ReportButton
@onready var _fail_button: TouchButton = %FailButton
@onready var _telemetry_label: Label = %TelemetryLabel
@onready var _attitude: AttitudeIndicator = %AttitudeIndicator
@onready var _stall_label: Label = %StallLabel
@onready var _fps_label: Label = %FpsLabel
@onready var _toast_label: Label = %ToastLabel
@onready var _overlay: Control = %PauseOverlay
@onready var _settings_panel: SettingsPanel = %SettingsPanel


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flight_layer.process_mode = Node.PROCESS_MODE_PAUSABLE
	for label: Label in [_telemetry_label, _toast_label]:
		label.add_theme_stylebox_override(&"normal", UiStyle.panel_box())
	for label: Label in [_telemetry_label, _toast_label, _flap_label, _fps_label]:
		label.add_theme_color_override(&"font_color", UiStyle.TEXT)
	_stall_label.add_theme_color_override(&"font_color", Color(1.0, 0.15, 0.1))
	_toast_label.hide()
	_stall_label.hide()
	_overlay.hide()
	_settings_panel.hide()
	_gear.pressed = true
	_cam_button.tapped.connect(camera_cycle_requested.emit)
	_cut_button.pressed_changed.connect(cutaway_toggled.emit)
	_pause_button.tapped.connect(_set_paused.bind(true))
	_report_button.tapped.connect(report_requested.emit)
	_fail_button.tapped.connect(failures_requested.emit)
	_flap_up.tapped.connect(_step_flap.bind(1))
	_flap_down.tapped.connect(_step_flap.bind(-1))
	%ResumeButton.pressed.connect(_set_paused.bind(false))
	%RestartButton.pressed.connect(_on_restart_pressed)
	%SettingsButton.pressed.connect(_settings_panel.show)
	%HangarButton.pressed.connect(_on_hangar_pressed)
	for b: Button in [%ResumeButton, %RestartButton, %SettingsButton, %HangarButton]:
		UiStyle.style_button(b)
	_update_flap_label()
	_refresh_telemetry()
	_apply_safe_area()
	get_viewport().size_changed.connect(_apply_safe_area)
	_help = Label.new()
	_help.text = KEY_HELP
	_help.add_theme_stylebox_override(&"normal", UiStyle.panel_box(Color(0.05, 0.06, 0.08, 0.92)))
	_help.add_theme_color_override(&"font_color", UiStyle.TEXT)
	_help.add_theme_font_size_override(&"font_size", 19)
	_help.set_anchors_preset(Control.PRESET_CENTER)
	_help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_help.grow_vertical = Control.GROW_DIRECTION_BOTH
	_help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_help.hide()
	add_child(_help)


## True on a computer: the HUD then mentions the keyboard.
static func is_desktop() -> bool:
	return OS.has_feature("pc")


## Keeps every flight widget inside the display's safe area. The widgets are
## anchored to the edges of FlightLayer, so insetting it moves them all.
func _apply_safe_area() -> void:
	var m: Vector4 = UiStyle.safe_margins(self)
	_flight_layer.offset_left = m.x
	_flight_layer.offset_top = m.y
	_flight_layer.offset_right = -m.z
	_flight_layer.offset_bottom = -m.w


func bind(controls: ControlState, telemetry: FlightTelemetry, def: AircraftDef) -> void:
	_controls = controls
	_telemetry = telemetry
	_def = def
	_flap_max = 0
	if def != null:
		_flap_max = maxi(def.flap_steps_deg.size() - 1, 0)
	if controls != null:
		_flap = clampi(controls.flap_step, 0, _flap_max)
		_gear.pressed = controls.gear_down
		_spoilers.pressed = controls.spoilers
		_throttle.value = controls.throttle
	_update_flap_label()
	_refresh_telemetry()


func set_camera_mode_name(mode_name: String) -> void:
	_cam_button.text = mode_name


func show_message(text: String, seconds: float = 2.5) -> void:
	_toast_label.text = text
	_toast_label.show()
	_toast_left = seconds


func clear_message() -> void:
	_toast_label.hide()
	_toast_left = 0.0


## Hides every flight widget and the telemetry (crash report view).
func set_controls_visible(enabled: bool) -> void:
	_flight_layer.visible = enabled


## Opens the pause menu (used when the app goes to the background).
func pause() -> void:
	_set_paused(true)


func _set_paused(paused: bool) -> void:
	get_tree().paused = paused
	_overlay.visible = paused
	if paused:
		_release_all_touches()
	else:
		_settings_panel.hide()
		_gyro_have_neutral = false
	pause_changed.emit(paused)


func _on_restart_pressed() -> void:
	_set_paused(false)
	restart_requested.emit()


func _on_hangar_pressed() -> void:
	_set_paused(false)
	hangar_requested.emit()


func _release_all_touches() -> void:
	_stick.cancel_touch()
	_rudder.cancel_touch()
	_throttle.cancel_touch()
	for b: TouchButton in [_flap_up, _flap_down, _brake, _cam_button, _pause_button, _gear, _spoilers, _cut_button,
			_report_button, _fail_button]:
		b.cancel_touch()
	_cam_index[0] = -1
	_cam_index[1] = -1


func _step_flap(direction: int) -> void:
	_flap = clampi(_flap + direction, 0, _flap_max)
	_update_flap_label()


func _update_flap_label() -> void:
	_flap_label.text = "FLAPS %d/%d" % [_flap, _flap_max]


# --- Per-frame: input shaping --------------------------------------------

func _process(delta: float) -> void:
	if get_tree().paused:
		return
	if _toast_left > 0.0:
		_toast_left -= delta
		if _toast_left <= 0.0:
			_toast_label.hide()
	if _telemetry != null:
		_attitude.set_attitude(_telemetry.pitch_deg, _telemetry.roll_deg)
		if _telemetry.stall_warning or _telemetry.overspeed:
			# Past the never-exceed speed the airstream starts stripping the skin.
			var warning := "STALL" if _telemetry.stall_warning else "OVERSPEED"
			if _stall_label.text != warning:
				_stall_label.text = warning
			_stall_phase += delta
			_stall_label.visible = fmod(_stall_phase, 0.5) < 0.3
		else:
			_stall_phase = 0.0
			_stall_label.visible = false
	_tel_accum += delta
	if _tel_accum >= TELEMETRY_PERIOD:
		_tel_accum = 0.0
		_refresh_telemetry()
	if _controls != null:
		_read_keys(delta)
		_write_controls(delta)


## Keys held: drive the stick, rudder and throttle widgets like a finger.
func _read_keys(delta: float) -> void:
	var want := Vector3(
			_key(KEY_D, KEY_RIGHT) - _key(KEY_A, KEY_LEFT),
			_key(KEY_S, KEY_DOWN) - _key(KEY_W, KEY_UP),
			_key(KEY_E) - _key(KEY_Q))
	for i: int in 3:
		var rate: float = KEY_RATE if want[i] != 0.0 else KEY_RETURN
		_key_axes[i] = move_toward(_key_axes[i], want[i], rate * delta)
	if not _stick.is_pressed():
		_stick.value = Vector2(_key_axes.x, _key_axes.y)
	if not _rudder.is_pressed():
		_rudder.value = _key_axes.z
	var th: float = maxf(_key(KEY_SHIFT, KEY_R), _key(KEY_PAGEUP)) - maxf(_key(KEY_CTRL, KEY_F), _key(KEY_PAGEDOWN))
	if th != 0.0 and not _throttle.is_pressed():
		_throttle.value = clampf(_throttle.value + th * delta / KEY_THROTTLE_TIME, 0.0, 1.0)


func _key(a: Key, b: Key = KEY_NONE) -> float:
	return 1.0 if Input.is_physical_key_pressed(a) or (b != KEY_NONE and Input.is_physical_key_pressed(b)) else 0.0


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	var code := k.physical_keycode
	if code == KEY_F1 or code == KEY_H:
		_help.visible = not _help.visible
		return
	# The rest only while flying (not over the crash report or its replay).
	if not _flight_layer.visible:
		return
	if code == KEY_ESCAPE or code == KEY_P:
		_set_paused(not get_tree().paused)
		return
	if get_tree().paused:
		return
	match code:
		KEY_G:
			_gear.pressed = not _gear.pressed
		KEY_V:
			_step_flap(1)
		KEY_C:
			_step_flap(-1)
		KEY_N:
			_spoilers.pressed = not _spoilers.pressed
		KEY_Z:
			_throttle.value = 0.0
		KEY_X:
			_throttle.value = 1.0
		KEY_TAB:
			camera_cycle_requested.emit()
		KEY_K:
			_cut_button.pressed = not _cut_button.pressed
		_:
			return
	get_viewport().set_input_as_handled()


func _write_controls(delta: float) -> void:
	var dz: float = _settings.stick_deadzone
	var sens: float = _settings.stick_sensitivity
	var stick: Vector2 = _stick.value
	var stick_len: float = stick.length()
	if stick_len <= dz:
		stick = Vector2.ZERO
	else:
		stick *= ((stick_len - dz) / maxf(1.0 - dz, 0.0001)) / stick_len
	var yaw: float = _rudder.value
	var yaw_abs: float = absf(yaw)
	yaw = 0.0 if yaw_abs <= dz else signf(yaw) * (yaw_abs - dz) / maxf(1.0 - dz, 0.0001)

	var roll_t: float = signf(stick.x) * pow(absf(stick.x), EXPO) * sens
	var pitch_t: float = signf(stick.y) * pow(absf(stick.y), EXPO) * sens
	var yaw_t: float = signf(yaw) * pow(absf(yaw), EXPO) * sens
	var gyro: Vector2 = _read_gyro()
	roll_t = clampf(roll_t + gyro.x, -1.0, 1.0)
	pitch_t = clampf(pitch_t + gyro.y, -1.0, 1.0)
	yaw_t = clampf(yaw_t, -1.0, 1.0)
	if _settings.invert_pitch:
		pitch_t = -pitch_t

	var tau: float = _settings.stick_smoothing * SMOOTH_TIME_SCALE
	var alpha: float = 1.0 if tau <= 0.0001 else 1.0 - exp(-delta / tau)
	_roll_out = lerpf(_roll_out, roll_t, alpha)
	_pitch_out = lerpf(_pitch_out, pitch_t, alpha)
	_yaw_out = lerpf(_yaw_out, yaw_t, alpha)
	_controls.roll = _roll_out
	_controls.pitch = _pitch_out
	_controls.yaw = _yaw_out
	_controls.throttle = _throttle.value
	_controls.flap_step = _flap
	_controls.gear_down = _gear.pressed
	_controls.brake = 1.0 if _brake.pressed or _key(KEY_B, KEY_SPACE) > 0.0 else 0.0
	_controls.spoilers = _spoilers.pressed


## Tilt input in stick units (x roll, y pitch). Zero when the sensor is silent.
func _read_gyro() -> Vector2:
	if not _settings.gyro_enabled:
		_gyro_was_enabled = false
		return Vector2.ZERO
	var g: Vector3 = Input.get_gravity()
	if g.is_zero_approx():
		g = Input.get_accelerometer()
	if g.is_zero_approx():
		return Vector2.ZERO
	g = g.normalized()
	if not _gyro_was_enabled:
		_gyro_was_enabled = true
		_gyro_have_neutral = false
	if not _gyro_have_neutral:
		_gyro_neutral = g
		_gyro_have_neutral = true
		return Vector2.ZERO
	var scale: float = _settings.gyro_sensitivity / GYRO_FULL_SCALE
	return Vector2((g.y - _gyro_neutral.y) * scale, (g.z - _gyro_neutral.z) * scale)


# --- 10 Hz: text -------------------------------------------------------------

func _refresh_telemetry() -> void:
	_fps_label.visible = _settings.show_fps
	if _settings.show_fps:
		# GPU and CPU render time, script time and the physics tick (sim): the
		# script figure alone hid the rendering cost on GPU-bound phones.
		var vp := get_viewport().get_viewport_rid()
		_fps_label.text = "%d FPS  gpu %.1f  cpu %.1f  sim %.1f ms" % [
				Engine.get_frames_per_second(),
				RenderingServer.viewport_get_measured_render_time_gpu(vp),
				RenderingServer.viewport_get_measured_render_time_cpu(vp)
				+ Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
				Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0]
	if _telemetry == null:
		_telemetry_label.text = "NO DATA"
		return
	var t: FlightTelemetry = _telemetry
	var metric: bool = _settings.units_metric
	var spd: float = t.ias * (MS_TO_KMH if metric else MS_TO_KT)
	var alt: float = t.altitude_agl * (1.0 if metric else M_TO_FT)
	var vs: float = t.vertical_speed * (1.0 if metric else MS_TO_FPM)
	var gear_text: String = "DOWN" if t.gear_ratio > 0.99 \
			else ("UP" if t.gear_ratio < 0.01 else "MOVING")
	var title: String = _def.display_name if _def != null else ""
	# Wind as reported to pilots: the direction it blows from, and its speed.
	var wind_h := Vector2(t.wind.x, t.wind.z)
	var wind_text := "CALM"
	if wind_h.length() > 0.5:
		var from := posmod(roundi(rad_to_deg(atan2(-t.wind.x, t.wind.z))), 360)
		wind_text = "%03d/%d %s" % [from, roundi(wind_h.length() * (MS_TO_KMH if metric else MS_TO_KT)),
				"km/h" if metric else "kt"]
	_telemetry_label.text = (
		"%s\nSPD  %d %s\nMACH  %.2f\nALT  %d %s\nV/S  %+.1f %s\nAoA  %.1f deg\nG  %.1f\nHDG  %03d\n"
		+ "WIND  %s\nTHR  %d%%\nFLAPS  %d%%\nGEAR  %s\nTRIM  %+.2f") % [
			title,
			roundi(spd), "km/h" if metric else "kt", t.mach,
			roundi(alt), "m" if metric else "ft",
			vs if metric else float(roundi(vs)), "m/s" if metric else "fpm",
			t.aoa_deg, t.g_load, posmod(roundi(t.heading_deg), 360), wind_text,
			roundi(t.thrust_fraction * 100.0), roundi(t.flap_ratio * 100.0),
			gear_text, t.trim,
		]


# --- Camera touches (anything no widget claimed) -----------------------------

func _input(event: InputEvent) -> void:
	# Not over the pause menu or the crash report; in the replay, anywhere but
	# its control bar (a touch blocker).
	if get_tree().paused or _overlay.visible or not (_flight_layer.visible or replay_camera):
		return
	if event is InputEventMouseButton:
		var wheel := event as InputEventMouseButton
		if wheel.pressed and wheel.button_index == MOUSE_BUTTON_WHEEL_UP:
			camera_zoom.emit(WHEEL_STEP)
		elif wheel.pressed and wheel.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			camera_zoom.emit(1.0 / WHEEL_STEP)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			for blocker: Control in touch_blockers:
				if blocker.is_visible_in_tree() and blocker.get_global_rect().has_point(
						get_global_transform_with_canvas().affine_inverse() * touch.position):
					return
			var slot: int = 0 if _cam_index[0] == -1 else (1 if _cam_index[1] == -1 else -1)
			if slot >= 0:
				_cam_index[slot] = touch.index
				_cam_pos[slot] = touch.position
		else:
			for i: int in 2:
				if _cam_index[i] == touch.index:
					_cam_index[i] = -1
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		var slot_d: int = 0 if _cam_index[0] == drag.index else (1 if _cam_index[1] == drag.index else -1)
		if slot_d < 0:
			return
		if _cam_index[1 - slot_d] != -1:
			var old_dist: float = _cam_pos[0].distance_to(_cam_pos[1])
			_cam_pos[slot_d] = drag.position
			var new_dist: float = _cam_pos[0].distance_to(_cam_pos[1])
			if old_dist > 1.0:
				camera_zoom.emit(new_dist / old_dist)
		else:
			_cam_pos[slot_d] = drag.position
			camera_drag.emit(drag.relative)
