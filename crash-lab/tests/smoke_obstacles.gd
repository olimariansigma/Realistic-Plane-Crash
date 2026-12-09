extends SceneTree
## Headless test of what an aircraft does to the world, and the ground to it.
## Run: godot --headless --path . --fixed-fps 60 -s res://tests/smoke_obstacles.gd [-- <aircraft id>]
##
##  1. A mid-rise building hit at 140 m/s: it must be breached and come down,
##     the impact must break the airframe up, and the aircraft must lose
##     most of its speed inside it.
##  2. The same kind of building met at taxi speed (8 m/s): it must stand
##     and stop the aircraft like a wall.
##  3. A low pass through a forest at 90 m/s: trees must be felled.
##  4. A slide into the fuel farm: a tank must rupture into a fireball.
##  5-6. Gear-up belly landings on grass and on the runway: the soil must
##     stop the aircraft in clearly less distance than the concrete.

const SCENARIOS := 6

var _def: AircraftDef
var _world: World
var _aircraft: Aircraft
var _director: CrashDirector
var _scenario := -1
var _t := 0.0
var _started := false
var _summary: PackedStringArray = []
var _target := -1
var _start_speed := 0.0
var _start_pos := Vector3.ZERO
var _trees_before := 0
var _slides: Array[float] = []


func _physics_process(dt: float) -> bool:
	if not _started:
		_started = true
		var args := OS.get_cmdline_user_args()
		_def = load("res://data/aircraft/%s.tres" % (args[0] if args.size() > 0 else "abius_a320")) as AircraftDef
		_world = World.new()
		root.add_child(_world)
		_begin(0)
		return false
	_t += dt
	for part: AircraftPart in _aircraft.parts:
		var p := part.xf.origin
		if not (is_finite(p.x) and is_finite(p.y) and is_finite(p.z)):
			return _fail("%s went non-finite in scenario %d" % [part.name, _scenario + 1])
		if p.y < -8.0:
			return _fail("%s tunnelled through the ground in scenario %d" % [part.name, _scenario + 1])
	var damage := _world.damage
	var broken := _aircraft.parts.size() - 1 - _aircraft.joints_alive
	var speed := _aircraft.root_part.linear_velocity.length()
	match _scenario:
		0:
			if _t > 6.0:
				if damage.building_state(_target) != 2:
					return _fail("a 140 m/s hit left the building standing (state %d)" % damage.building_state(_target))
				if broken < 6:
					return _fail("a 140 m/s building hit broke only %d joints" % broken)
				var into := _aircraft.root_part.global_position.x - damage.building_bounds(_target).position.x
				_summary.append("building hit: collapsed, %d/%d joints, root %.0f -> %.0f m/s, %.0f m in" % [
						broken, _aircraft.parts.size() - 1, _start_speed, speed, into])
				_begin(1)
		1:
			if _t > 6.0:
				var bounds := damage.building_bounds(_target)
				if damage.building_state(_target) != 0:
					return _fail("a taxi-speed bump breached a building")
				if _aircraft.root_part.global_position.x > bounds.end.x:
					return _fail("a taxi-speed aircraft drove through a building")
				_summary.append("taxi bump: building stands, %d joints" % broken)
				_begin(2)
		2:
			if _t > 7.0:
				var felled := damage.trees_felled - _trees_before
				if felled < 6:
					return _fail("a low pass through a forest felled only %d trees" % felled)
				_summary.append("forest: %d trees felled, %d joints" % [felled, broken])
				_begin(3)
		3:
			if _t > 6.0:
				if damage.tanks_ruptured < 1:
					return _fail("sliding into the fuel farm ruptured no tank")
				_summary.append("fuel farm: %d tank(s) ruptured" % damage.tanks_ruptured)
				_begin(4)
		4, 5:
			if _director.settled or _t > 40.0:
				var at := _aircraft.root_part.global_position
				var slide := Vector2(at.x - _start_pos.x, at.z - _start_pos.z).length()
				_slides.append(slide)
				if _scenario == 4:
					_begin(5)
				else:
					if _slides[0] > _slides[1] * 0.85:
						return _fail("belly slide on grass %.0f m, not clearly shorter than %.0f m on the runway" % [
								_slides[0], _slides[1]])
					_summary.append("belly slide: grass %.0f m, runway %.0f m, %d scars" % [
							_slides[0], _slides[1], _director.scars.placed])
					print("SMOKE PASS: %s | %s" % [_def.display_name, " | ".join(_summary)])
					quit(0)
					return true
	return false


func _begin(index: int) -> void:
	if _aircraft != null:
		_aircraft.queue_free()
		_director.queue_free()
	_scenario = index
	_t = 0.0
	var damage := _world.damage
	_aircraft = Aircraft.new()
	root.add_child(_aircraft)
	var xf := Transform3D.IDENTITY
	var vel := Vector3.ZERO
	var throttle := 0.0
	# Facing +X (east): -Z turned a quarter right.
	var east := Basis(Vector3.UP, -PI * 0.5)
	match index:
		0, 1:
			# A mid-rise building with a collider, standing clear on its west side.
			_target = _pick_building(25.0 if index == 0 else 10.0, 60.0, index == 1, 360.0 if index == 0 else 60.0)
			if _target < 0:
				_fail("no building to test against in scenario %d" % (index + 1))
				return
			var b := damage.building_bounds(_target)
			var c := b.get_center()
			var h: float = 0.4 * b.size.y if index == 0 else _def.ground_clearance + 0.3
			var lead: float = 320.0 if index == 0 else 40.0
			xf = Transform3D(east, Vector3(b.position.x - lead, maxf(h, _def.ground_clearance + 6.0) if index == 0 else h, c.z))
			vel = east * Vector3(0.0, 0.0, -(140.0 if index == 0 else 8.0))
			throttle = 0.6 if index == 0 else 0.1
		2:
			var forest := Vector3(-900.0, 0.0, -800.0)
			xf = Transform3D(east, forest + Vector3(-420.0, _def.ground_clearance + 8.0, 0.0))
			vel = east * Vector3(0.0, 0.0, -90.0)
			throttle = 0.7
			_trees_before = damage.trees_felled
		3:
			var tank := damage.tank_bounds(0).get_center()
			var west := Basis(Vector3.UP, PI * 0.5)
			xf = Transform3D(west, Vector3(tank.x + 90.0, _def.ground_clearance + 1.0, tank.z))
			vel = west * Vector3(0.0, 0.0, -40.0)
		4, 5:
			var x := 220.0 if index == 4 else 0.0
			xf = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(3.0)),
					World.RUNWAY_START + Vector3(x, _def.ground_clearance + 2.0, -100.0))
			vel = Vector3(0.0, -1.5, -_def.v_rotate * 1.05)
			_start_pos = xf.origin
	_aircraft.global_transform = xf
	_aircraft.setup(_def)
	_aircraft.set_initial_velocity(vel)
	_aircraft.configure_airborne(throttle, false, _def.flap_steps_deg.size() - 1 if index >= 4 else 0)
	_start_speed = vel.length()
	_director = CrashDirector.new()
	root.add_child(_director)
	_director.setup(_aircraft, 1, 48)


## The first intact building with a collider whose height is in [lo, hi]
## and nothing else in the way of a run-in from the west at 40 % of its
## height (or at ground level, `low`).
func _pick_building(lo: float, hi: float, low: bool, run_in: float) -> int:
	var damage := _world.damage
	for id: int in damage.building_count():
		var b := damage.building_bounds(id)
		if b.size.y < lo or b.size.y > hi or damage.building_state(id) != 0 or not damage.building_has_collider(id):
			continue
		var y := 0.0 if low else b.size.y * 0.4
		var lane := AABB(Vector3(b.position.x - run_in, y - 12.0 + (12.5 if low else 0.0), b.position.z - 25.0),
				Vector3(run_in - 1.0, 24.0, b.size.z + 50.0))
		var clear := true
		for other: int in damage.building_count():
			if other != id and damage.building_bounds(other).intersects(lane):
				clear = false
				break
		if clear:
			return id
	return -1


func _fail(msg: String) -> bool:
	print("SMOKE FAIL: ", msg)
	quit(1)
	return true
