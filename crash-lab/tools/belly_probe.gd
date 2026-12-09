extends SceneTree
## Developer probe: a gear-up belly landing at approach speed on the runway
## and on the grass beside it. Prints slide distance, time, peak
## deceleration and broken joints for each, to tune soil ploughing.
##   godot --headless --path . --fixed-fps 60 -s res://tools/belly_probe.gd -- <id> [sink m/s] [bank deg]

var _def: AircraftDef
var _aircraft: Aircraft
var _director: CrashDirector
var _case := -1
var _t := 0.0
var _start_pos := Vector3.ZERO
var _peak_decel := 0.0
var _prev_v := Vector3.ZERO
var _started := false
const OFFSETS: Array[float] = [0.0, 220.0]
const NAMES: Array[String] = ["runway", "grass"]


func _physics_process(dt: float) -> bool:
	if not _started:
		_started = true
		var args := OS.get_cmdline_user_args()
		_def = load("res://data/aircraft/%s.tres" % (args[0] if args.size() > 0 else "abius_a320")) as AircraftDef
		root.add_child(World.new())
		_begin(0)
		return false
	_t += dt
	var v := _aircraft.root_part.linear_velocity
	if _t > 0.5:
		_peak_decel = maxf(_peak_decel, (v - _prev_v).length() / dt / 9.81)
	_prev_v = v
	if _director.settled or _t > 60.0:
		var d := Vector2(_aircraft.root_part.global_position.x - _start_pos.x,
				_aircraft.root_part.global_position.z - _start_pos.z).length()
		print("PROBE %s %s: slide %.0f m in %.1f s, peak %.1f g, joints broken %d, scars %d, yaw %.0f deg" % [
				_def.id, NAMES[_case], d, _t, _peak_decel, _aircraft.parts.size() - 1 - _aircraft.joints_alive,
				_director.scars.placed, rad_to_deg(_aircraft.root_part.global_rotation.y)])
		var gone: PackedStringArray = []
		for part: AircraftPart in _aircraft.parts:
			if part.index > 0 and part.joint == null:
				gone.append(String(part.def.name))
		print("  broken: ", ", ".join(gone))
		var terrain := TerrainDamage.current
		if terrain != null:
			print("  terrain: trench %.0f m, craters %d, cells %d" % [terrain.trench_metres, terrain.craters, terrain.cells_used()])
		if _case + 1 < OFFSETS.size():
			_begin(_case + 1)
		else:
			quit(0)
			return true
	return false


func _begin(index: int) -> void:
	if _aircraft != null:
		_aircraft.queue_free()
		_director.queue_free()
	_case = index
	_t = 0.0
	_peak_decel = 0.0
	var args := OS.get_cmdline_user_args()
	var sink := float(args[1]) if args.size() > 1 else 1.5
	var bank := float(args[2]) if args.size() > 2 else 0.0
	var speed := _def.v_rotate * 1.05
	_aircraft = Aircraft.new()
	root.add_child(_aircraft)
	var at := World.RUNWAY_START + Vector3(OFFSETS[index], _def.ground_clearance + 2.0, -100.0)
	_aircraft.global_transform = Transform3D(Basis(Vector3.FORWARD, deg_to_rad(bank)) * Basis(Vector3.RIGHT, deg_to_rad(3.0)), at)
	_aircraft.setup(_def)
	_aircraft.set_initial_velocity(Vector3(0.0, -sink, -speed))
	_aircraft.configure_airborne(0.0, false, _def.flap_steps_deg.size() - 1)
	_director = CrashDirector.new()
	root.add_child(_director)
	_director.setup(_aircraft, 1, 48)
	_start_pos = at
	_prev_v = Vector3(0.0, -sink, -speed)
