extends SceneTree
## Headless wind and turbulence smoke test.
## Run: godot --headless --path . --fixed-fps 60 -s res://tests/smoke_weather.gd [-- <aircraft id>]
##
##  1. The field: calm is zero everywhere; the mean wind matches the preset at
##     10 m and grows with height (shear); turbulence has about the preset's
##     standard deviation aloft, and its vertical part dies out at the ground.
##  2. Crosswind at cruise, hands off: the aircraft weathervanes into the
##     wind (sideslip near zero) and its ground track drifts off its heading
##     by the angle the wind triangle gives, asin(crosswind / airspeed).
##  3. Storm turbulence at cruise: the bumps are felt (load factor varies)
##     but the airframe stays in one piece and the flight is not a crash.

const CRUISE_TIME := 40.0

var _def: AircraftDef
var _world: World
var _aircraft: Aircraft
var _scenario := -1
var _t := 0.0
var _started := false
var _summary: PackedStringArray = []
var _g_sum := 0.0
var _g_sq := 0.0
var _g_n := 0
var _beta_max := 0.0


func _start() -> void:
	var args := OS.get_cmdline_user_args()
	var id := args[0] if args.size() > 0 else "abius_a320"
	_def = load("res://data/aircraft/%s.tres" % id) as AircraftDef
	var err := _check_field()
	if not err.is_empty():
		_fail(err)
		return
	_world = World.new()
	root.add_child(_world)
	_begin(0)


func _check_field() -> String:
	var calm := Weather.new()
	calm.configure(0, 0, 3)
	if calm.wind_at(Vector3(10.0, 300.0, -40.0), 12.0) != Vector3.ZERO:
		return "calm weather has wind"
	var w := Weather.new()
	w.configure(3, 2, 7)
	var m10 := w.mean_at(10.0).length()
	if absf(m10 - Weather.PRESET_SPEED[3]) > 0.01:
		return "mean wind at 10 m is %.2f m/s, preset %.1f" % [m10, Weather.PRESET_SPEED[3]]
	# From the east (from the right on the runway): the air moves west.
	if absf(w.from_deg() - 90.0) > 0.5 or w.mean_at(10.0).x >= 0.0:
		return "a wind from the right blows from %.0f deg" % w.from_deg()
	if w.mean_at(300.0).length() < m10 * 1.4:
		return "no wind shear: %.1f m/s at 300 m" % w.mean_at(300.0).length()
	# Turbulence statistics over a grid at one instant. The gust swell shifts
	# the whole field at once, so the field's own mean is taken out.
	var sum := Vector3.ZERO
	var sum_sq := Vector3.ZERO
	var low_w := 0.0
	var n := 0
	for i: int in 24:
		for j: int in 24:
			var p := Vector3(float(i) * 37.0, 500.0, float(j) * 41.0)
			var d := w.wind_at(p, 0.0)
			sum += d
			sum_sq += d * d
			var lo := w.wind_at(Vector3(p.x, 3.0, p.z), 0.0)
			low_w += lo.y * lo.y
			n += 1
	var mean := sum / float(n)
	var var3 := sum_sq / float(n) - mean * mean
	var stats := Vector3(sqrt(maxf(var3.x, 0.0)), sqrt(maxf(var3.y, 0.0)), sqrt(maxf(var3.z, 0.0)))
	var sigma := Weather.PRESET_SIGMA[3]
	for axis: int in [0, 2]:
		if stats[axis] < sigma * 0.5 or stats[axis] > sigma * 2.0:
			return "turbulence sigma %.2f m/s on axis %d, preset %.1f" % [stats[axis], axis, sigma]
	var low := sqrt(low_w / n)
	if low > stats.y * 0.5:
		return "vertical gusts at 3 m (%.2f m/s) are not damped (%.2f aloft)" % [low, stats.y]
	_summary.append("field: %.0f m/s at 10 m, %.0f at 300 m, sigma %.1f/%.1f/%.1f m/s, vertical at 3 m %.2f"
			% [m10, w.mean_at(300.0).length(), stats.x, stats.y, stats.z, low])
	return ""


func _begin(index: int) -> void:
	if _aircraft != null:
		_aircraft.queue_free()
	_scenario = index
	_t = 0.0
	_g_sum = 0.0
	_g_sq = 0.0
	_g_n = 0
	_beta_max = 0.0
	_aircraft = Aircraft.new()
	_aircraft.weather.configure(2 if index == 0 else 4, 2, 11)
	root.add_child(_aircraft)
	var start := World.RUNWAY_START + Vector3(0.0, 900.0, 2600.0)
	_aircraft.global_transform = Transform3D(Basis.IDENTITY, start)
	_aircraft.setup(_def)
	# Start moving with the air, as an aircraft that has been flying in it.
	var wind := _aircraft.weather.mean_at(900.0)
	_aircraft.set_initial_velocity(Vector3(0.0, 0.0, -_def.v_cruise) + wind)
	_aircraft.configure_airborne(_def.cruise_throttle)


func _physics_process(dt: float) -> bool:
	if not _started:
		_started = true
		_start()
		return false
	if _aircraft == null:
		return true
	_t += dt
	var t := _aircraft.telemetry
	for part: AircraftPart in _aircraft.parts:
		var p := part.global_transform.origin
		if not (is_finite(p.x) and is_finite(p.y) and is_finite(p.z)):
			return _fail("%s went non-finite in scenario %d" % [part.name, _scenario])
	if _t > 5.0:
		_g_sum += t.g_load
		_g_sq += t.g_load * t.g_load
		_g_n += 1
	if _t > 15.0:
		_beta_max = maxf(_beta_max, absf(t.sideslip_deg))
	if _t < CRUISE_TIME:
		return false
	var joints := _aircraft.parts.size() - 1
	var g_mean := _g_sum / maxf(_g_n, 1)
	var g_std := sqrt(maxf(_g_sq / maxf(_g_n, 1) - g_mean * g_mean, 0.0))
	match _scenario:
		0:
			var v := _aircraft.root_part.lin_vel
			var ground := Vector3(v.x, 0.0, v.z)
			var fwd := -_aircraft.root_part.xf.basis.z
			fwd = Vector3(fwd.x, 0.0, fwd.z).normalized()
			var drift := rad_to_deg(fwd.signed_angle_to(ground.normalized(), Vector3.UP))
			var wind := t.wind
			var cross := wind - fwd * wind.dot(fwd)
			var expected := rad_to_deg(asin(clampf(cross.length() / maxf(t.tas, 1.0), 0.0, 1.0)))
			if absf(absf(drift) - expected) > 2.0:
				return _fail("crosswind drift %.1f deg, the wind triangle gives %.1f" % [absf(drift), expected])
			if _beta_max > 3.0:
				return _fail("sideslip reached %.1f deg: the aircraft did not weathervane" % _beta_max)
			if _aircraft.joints_alive != joints or t.crashed:
				return _fail("a moderate crosswind damaged the aircraft")
			_summary.append("crosswind %.0f m/s: drift %.1f deg (triangle %.1f), sideslip <= %.1f deg, TAS %.0f vs GS %.0f m/s"
					% [cross.length(), absf(drift), expected, _beta_max, t.tas, t.ground_speed])
			_begin(1)
		1:
			if g_std < 0.03:
				return _fail("storm turbulence was not felt (load factor sd %.3f g)" % g_std)
			if _aircraft.joints_alive != joints or t.crashed:
				return _fail("storm turbulence broke %d joint(s)" % (joints - _aircraft.joints_alive))
			var worst := 0.0
			for i: int in range(1, _aircraft.parts.size()):
				worst = maxf(worst, _aircraft.structure.peak_ratio[i])
			_summary.append("storm: load factor %.2f +/- %.2f g, peak joint load %.0f %%" % [g_mean, g_std, worst * 100.0])
			print("SMOKE PASS: %s | %s" % [_def.display_name, " | ".join(_summary)])
			quit(0)
			return true
	return false


func _fail(message: String) -> bool:
	print("SMOKE FAIL: %s | %s" % [_def.display_name if _def != null else "?", message])
	quit(1)
	_aircraft = null
	return true
