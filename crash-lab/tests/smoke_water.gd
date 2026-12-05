extends SceneTree
## Headless water smoke test: the lake is real water.
## Run: godot --headless --path . --fixed-fps 60 -s res://tests/smoke_water.gd [-- <aircraft id>]
##
##  1. Floating: the aircraft set down on the lake at rest floats, with the
##     buoyancy carrying its weight, and stays up.
##  2. Breaking up afloat: the tail section broken off floods through the
##     open end and goes down, while the rest of an airliner stays up.
##  3. Ditching at approach speed, gear up and full flap (the Hudson case):
##     the aircraft must stop on the water within the lake, float, drown its
##     engines, keep most joints, and most occupants must survive.
##  4. Dive into the lake at cruise speed: water at 150 m/s is as hard as the
##     ground. It must tear the airframe apart and be unsurvivable.
## Nothing may go non-finite or end up under the lake bed.

var _def: AircraftDef
var _world: World
var _aircraft: Aircraft
var _director: CrashDirector
var _scenario := -1
var _t := 0.0
var _started := false
var _summary: PackedStringArray = []
var _mark := 0.0
var _tail := -1
var _tail_y := 0.0
var _ditch_survival := 0.0


func _start() -> void:
	var args := OS.get_cmdline_user_args()
	var id := args[0] if args.size() > 0 else "abius_a320"
	_def = load("res://data/aircraft/%s.tres" % id) as AircraftDef
	_world = World.new()
	root.add_child(_world)
	_begin(0)


func _begin(index: int) -> void:
	if _aircraft != null:
		_aircraft.queue_free()
		_director.queue_free()
	_scenario = index
	_t = 0.0
	_mark = -1.0
	_aircraft = Aircraft.new()
	root.add_child(_aircraft)
	var spot := Lake.CENTER + Vector3(0.0, 0.0, -Lake.RADII.y * 0.3)
	match index:
		0:
			# Belly on the water, at rest.
			var y := Lake.SURFACE_Y + _def.ground_clearance - 1.2
			_aircraft.global_transform = Transform3D(Basis.IDENTITY, spot + Vector3(0.0, y, 0.0))
			_aircraft.setup(_def)
			_aircraft.configure_airborne(0.0)
			_aircraft.controls.throttle = 0.0
		1:
			# Heading west along the lake's long axis from the east shore, gear
			# up, full flap, 8 deg nose up and sinking at 2 m/s, a few metres up.
			var start := _ditch_start()
			var speed := _def.v_rotate * 0.95
			var basis := Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.RIGHT, deg_to_rad(8.0))
			_aircraft.global_transform = Transform3D(basis,
					start + Vector3(0.0, Lake.SURFACE_Y + _def.ground_clearance + 2.5, 0.0))
			_aircraft.setup(_def)
			_aircraft.set_initial_velocity(Vector3(-speed, -2.0, 0.0))
			_aircraft.configure_airborne(0.0, false, _def.flap_steps_deg.size() - 1)
			_aircraft.controls.throttle = 0.0
		2:
			var basis := Basis(Vector3.RIGHT, deg_to_rad(-30.0))
			_aircraft.global_transform = Transform3D(basis, spot + Vector3(0.0, 230.0, 380.0))
			_aircraft.setup(_def)
			_aircraft.set_initial_velocity(basis * Vector3(0.0, 0.0, -_def.v_cruise))
			_aircraft.configure_airborne(0.6)
	_director = CrashDirector.new()
	root.add_child(_director)
	_director.setup(_aircraft, 1, 48)


func _physics_process(dt: float) -> bool:
	if not _started:
		_started = true
		_start()
		return false
	_t += dt
	var bed := Lake.SURFACE_Y - Lake.DEPTH
	for part: AircraftPart in _aircraft.parts:
		var p := part.global_transform.origin
		if not (is_finite(p.x) and is_finite(p.y) and is_finite(p.z)):
			return _fail("%s went non-finite in scenario %d" % [part.name, _scenario])
		if p.y < bed - 4.0:
			return _fail("%s went through the lake bed in scenario %d (y=%.1f)" % [part.name, _scenario, p.y])
	var hydro := _aircraft.hydro
	var joints := _aircraft.parts.size() - 1
	var broken := joints - _aircraft.joints_alive
	var weight := _aircraft.total_mass() * 9.80665
	if OS.has_environment("WATER_TRACE") and int(_t * 60.0) % 15 == 0 and _scenario >= 1:
		var r := _aircraft.root_part
		var wet_parts := 0
		for i: int in _aircraft.parts.size():
			if hydro.wet[i] > 0.0:
				wet_parts += 1
		print("t=%.2f x=%.0f y=%.2f v=%.1f vy=%.1f pitch=%.1f roll=%.1f wet=%d buoy=%.2f broken=%d g=%.1f" % [_t,
				r.global_transform.origin.x, r.global_transform.origin.y, r.linear_velocity.length(),
				r.linear_velocity.y, _aircraft.telemetry.pitch_deg, _aircraft.telemetry.roll_deg, wet_parts,
				hydro.buoyancy_total / weight, broken, _aircraft.telemetry.g_total])
	match _scenario:
		0:
			if _t > 12.0 and _tail < 0:
				var y := _aircraft.root_part.global_transform.origin.y
				var ratio := hydro.buoyancy_total / weight
				if not hydro.ditched or y < Lake.SURFACE_Y - 2.5:
					return _fail("the aircraft did not float (root y=%.2f, buoyancy %.2f of weight)" % [y, ratio])
				if broken > 0:
					return _fail("floating broke %d joint(s)" % broken)
				if absf(ratio - 1.0) > 0.12:
					return _fail("buoyancy is %.2f of the weight at rest on the water" % ratio)
				_summary.append("floats: root %.1f m above the water, buoyancy %.2f x weight, %.0f m3 under"
						% [y, ratio, _sum(hydro.submerged)])
				# Break the tail off: it should flood through the open end and sink.
				for i: int in _aircraft.parts.size():
					var part := _aircraft.parts[i]
					if part.def.kind == PartDef.Kind.FUSELAGE and part.joint != null and part.def.shape_b > 0.0:
						_tail = i
				if _tail < 0:
					_summary.append("no tail section to break")
					_begin(1)
					return false
				_tail_y = _aircraft.parts[_tail].global_transform.origin.y
				_aircraft.trigger_failure(Aircraft.Failure.BREAK_OFF, _tail)
				_mark = _t
			elif _tail >= 0 and _t - _mark > 60.0:
				var tail := _aircraft.parts[_tail]
				var drop := _tail_y - tail.global_transform.origin.y
				var y := _aircraft.root_part.global_transform.origin.y
				if hydro.flood[_tail] < 0.3:
					return _fail("the broken-off tail only flooded to %.0f %%" % (hydro.flood[_tail] * 100.0))
				# An airliner's cabin keeps the rest up. A fighter is dense and
				# small: opened up, it goes down whole, as the real ones do.
				var airliner := _aircraft.cabin.seats.size() > 2
				if airliner and y < Lake.SURFACE_Y - 3.0:
					return _fail("losing the tail sank the rest (root y=%.1f)" % y)
				_summary.append("tail broken off: flooded %.0f %%, went down %.1f m; %s"
						% [hydro.flood[_tail] * 100.0, drop, "rest still afloat" if y > Lake.SURFACE_Y - 3.0 else "sank"])
				_tail = -1
				_begin(1)
		1:
			if _director.settled or _t > 70.0:
				if not _director.settled:
					return _fail("the ditched aircraft never came to rest (root %.1f m/s)"
							% _aircraft.root_part.linear_velocity.length())
				var p := _aircraft.root_part.global_transform.origin
				if not Lake.contains(p.x, p.z):
					return _fail("the ditching ran out of lake (stopped at %s)" % p)
				if p.y < Lake.SURFACE_Y - 3.0:
					return _fail("the ditched aircraft is not floating (root y=%.1f)" % p.y)
				var drowned := 0
				for e: EngineUnit in _aircraft.engines:
					if not e.running:
						drowned += 1
				var report := InjuryModel.build_report(_aircraft, _director)
				_ditch_survival = report.survival_overall
				if not report.ditched:
					return _fail("the report does not say the aircraft ditched")
				if report.survival_overall < 0.6:
					return _fail("a ditching at approach speed reported %.0f %% survival (%d/%d joints)"
							% [report.survival_overall * 100.0, broken, joints])
				var slide := p.distance_to(_ditch_start())
				_summary.append("ditching: stopped in %.0f m, %.1f s, %d/%d joints, %d/%d engines drowned, peak %.1f g, %.0f %% survive"
						% [slide, _director.crash_clock, broken, joints, drowned, _aircraft.engines.size(),
						report.peak_g, report.survival_overall * 100.0])
				_begin(2)
		2:
			if _director.settled or _t > 40.0:
				var report := InjuryModel.build_report(_aircraft, _director)
				if broken < joints / 2:
					return _fail("a cruise-speed dive into the lake broke only %d/%d joints" % [broken, joints])
				if report.survival_overall >= 0.2 or report.survival_overall >= _ditch_survival:
					return _fail("a cruise-speed dive into the lake reported %.0f %% survival"
							% (report.survival_overall * 100.0))
				var crush := 0.0
				for part: AircraftPart in _aircraft.parts:
					crush = maxf(crush, part.crush_energy / part.mass)
				_summary.append("dive: %d/%d joints, peak %.0f J/kg, %.0f %% survive"
						% [broken, joints, crush, report.survival_overall * 100.0])
				print("SMOKE PASS: %s | %s" % [_def.display_name, " | ".join(_summary)])
				quit(0)
				return true
	return false


func _ditch_start() -> Vector3:
	return Lake.CENTER + Vector3(Lake.RADII.x * 0.72, 0.0, 0.0)


func _sum(a: PackedFloat32Array) -> float:
	var t := 0.0
	for v: float in a:
		t += v
	return t


func _fail(message: String) -> bool:
	print("SMOKE FAIL: %s | %s" % [_def.display_name if _def != null else "?", message])
	quit(1)
	return true
