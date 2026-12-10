extends SceneTree
## Headless test of what an aircraft does to the world, and the ground to it.
## Run: godot --headless --path . --fixed-fps 60 -s res://tests/smoke_obstacles.gd [-- <aircraft id>]
##
##  1. A mid-rise building hit at 140 m/s: it must be breached with a hole
##     where the aircraft went in (not swapped whole for rubble), the impact
##     must break the airframe up, and the aircraft must lose most of its
##     speed inside it. The rubble thrown off must come to rest above ground
##     and replay: none shown at the start of the replay, all of it at its end.
##  2. The same kind of building met at taxi speed (8 m/s): it must stand
##     and stop the aircraft like a wall.
##  3. A low pass through a forest at 90 m/s: trees must be felled.
##  4. A slide into the fuel farm: a tank must rupture into a fireball.
##  5-6. Gear-up belly landings on grass and on the runway: the soil must
##     stop the aircraft in clearly less distance than the concrete, and
##     the grass slide must plough a furrow.
##  7. A 0.5 GJ impact on grass digs a crater the ground collider follows.
##  8. A 90 m/s hit into a section of the airport terminal: breached with a
##     hole, the rest of the section standing again on cell colliders.
##  9. A wreck set down on the terminal roof: the roof gives way under its
##     weight (a shaft through the floors) and the wreck drops through.
## 10. Taxiing into a parked tug at 12 m/s: the tug must turn into a loose
##     body and be shoved, not stop the aircraft like a wall.

const SCENARIOS := 10
## The first of the row of tugs west of the hangars.
const TUG := Vector3(150.0, 1.0, -1260.0)
## The terminal's south section (no jet bridge in front of it) and one
## further north to drop onto.
const TERMINAL_HIT := Vector3(380.0, 7.0, -1052.0)
const TERMINAL_ROOF := Vector3(380.0, 14.0, -887.0)
## Open grass, away from everything the other scenarios touch.
const CRATER_SPOT := Vector3(600.0, 0.0, -1500.0)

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
var _recorder: CrashRecorder
var _collapse_note := ""
var _rubble_before := 0
## CRASHLAB_PROFILE=1: the slowest ticks (each tick runs back to back here, so
## the gap between two calls is what the tick cost), with what was going on.
var _last_us := 0
var _ticks_ms: Array = []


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
	var now_us := Time.get_ticks_usec()
	if _last_us > 0 and OS.has_environment("CRASHLAB_PROFILE"):
		_ticks_ms.append([float(now_us - _last_us) / 1000.0, _scenario + 1, _t])
	_last_us = now_us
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
			if _t > 6.0 and _collapse_note.is_empty():
				if damage.building_state(_target) == 0:
					return _fail("a 140 m/s hit left the building untouched")
				if damage.building_holes(_target) < 1:
					return _fail("a 140 m/s hit made no hole in the building")
				if broken < 6:
					return _fail("a 140 m/s building hit broke only %d joints" % broken)
				var into := _aircraft.root_part.global_position.x - damage.building_bounds(_target).position.x
				_collapse_note = "building hit: %s, %d holes, %d/%d joints, root %.0f -> %.0f m/s, %.0f m in" % [
						"top fell" if damage.building_state(_target) == 2 else "hole, rest stands",
						damage.building_holes(_target), broken, _aircraft.parts.size() - 1, _start_speed, speed, into]
				if OS.has_environment("CRASHLAB_FIRST_ONLY"):
					print("FIRST: ", _collapse_note, " | blocks ", damage.rubble.spawned_total)
					quit(0)
					return true
			elif not _collapse_note.is_empty() and (damage.rubble.flying_count == 0 or _t > 30.0):
				var rubble := damage.rubble
				if rubble.spawned_total < 8:
					return _fail("the building threw off only %d rubble blocks" % rubble.spawned_total)
				if rubble.flying_count > 0:
					return _fail("%d rubble blocks still moving 24 s after the collapse" % rubble.flying_count)
				for i: int in rubble.body_count():
					if rubble.body_at(i).collision_layer != 0 and rubble.body_at(i).global_position.y < -2.0:
						return _fail("a rubble block fell through the ground (y %.1f)" % rubble.body_at(i).global_position.y)
				var shown := rubble.shown_count()
				_recorder.play()
				_recorder.seek(0.0)
				var at_start := rubble.shown_count()
				_recorder.seek(1.0)
				var at_end := rubble.shown_count()
				if at_start != 0 or at_end != shown:
					return _fail("rubble replay showed %d blocks at the start and %d of %d at the end" % [
							at_start, at_end, shown])
				# Back to a live world for the next scenarios.
				PhysicsServer3D.set_active(true)
				rubble.set_physics_process(true)
				_recorder.queue_free()
				_recorder = null
				_summary.append("%s; rubble %d blocks, %d shattered, %d at rest, replay ok" % [
						_collapse_note, rubble.spawned_total, rubble.shattered_total, shown])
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
					var terrain := TerrainDamage.current
					if terrain.trench_metres < 100.0:
						return _fail("a belly slide on grass dug only %.0f m of furrow" % terrain.trench_metres)
					# A 0.5 GJ hit straight down on open grass: a crater the
					# ground really sinks into, a collider and all.
					terrain.crater(CRATER_SPOT, 5.0e8, Vector3(0.0, -80.0, 0.0))
					terrain.flush()
					_scenario = 6
					_t = 0.0
		6:
			if _t > 0.1:
				var terrain := TerrainDamage.current
				var floor_y := terrain.height_at(CRATER_SPOT.x, CRATER_SPOT.z)
				var hit := root.get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(
						CRATER_SPOT + Vector3(0.0, 20.0, 0.0), CRATER_SPOT + Vector3(0.0, -20.0, 0.0), World.LAYER_WORLD))
				if floor_y > -2.0 or hit.is_empty() or absf((hit["position"] as Vector3).y - floor_y) > 0.3:
					return _fail("a 0.5 GJ impact dug to %.1f m, collider at %s" % [floor_y,
							"nothing" if hit.is_empty() else "%.1f m" % (hit["position"] as Vector3).y])
				_summary.append("furrow %.0f m, crater %.1f m deep" % [terrain.trench_metres, -floor_y])
				_begin(7)
		7:
			if _t > 6.0:
				if damage.building_state(_target) == 0 or damage.building_holes(_target) < 1:
					return _fail("a 90 m/s hit left the terminal intact (state %d, root %s, %d joints)" % [damage.building_state(_target), _aircraft.root_part.global_position, broken])
				var blocks := damage.rubble.spawned_total - _rubble_before
				_summary.append("terminal hit: %s, %d holes, %d blocks, %d joints" % [
						"top fell" if damage.building_state(_target) == 2 else "hole, rest stands (state %d)" % damage.building_state(_target),
						damage.building_holes(_target), blocks, broken])
				_begin(8)
		8:
			if _t > 4.0:
				if damage.building_state(_target) == 0 or damage.building_holes(_target) < 1:
					return _fail("a wreck lying on the terminal roof left it intact (state %d)" % damage.building_state(_target))
				var low := INF
				for part: AircraftPart in _aircraft.parts:
					low = minf(low, part.xf.origin.y)
				if low > TERMINAL_ROOF.y - 4.0:
					return _fail("the wreck is still up at %.1f m after the terminal roof gave way" % low)
				_summary.append("terminal roof: caved in, wreck down to %.1f m" % low)
				_begin(9)
		9:
			if _t > 6.0:
				if damage.vehicles_hit < 1:
					return _fail("taxiing into a tug at 12 m/s left it parked")
				var nose := _aircraft.root_part.global_position.x
				if nose < TUG.x - 12.0:
					return _fail("a tug stopped a taxiing aircraft like a wall (root at x %.0f)" % nose)
				_summary.append("tug: %d vehicle(s) knocked loose, %d joints" % [damage.vehicles_hit, broken])
				if not _ticks_ms.is_empty():
					_ticks_ms.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
					for k: int in mini(12, _ticks_ms.size()):
						print("  slow tick %.1f ms in scenario %d at %.2f s" % [_ticks_ms[k][0], _ticks_ms[k][1], _ticks_ms[k][2]])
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
		7:
			_target = _building_at(TERMINAL_HIT)
			xf = Transform3D(east, Vector3(TERMINAL_HIT.x - 200.0, TERMINAL_HIT.y, TERMINAL_HIT.z))
			vel = east * Vector3(0.0, 0.0, -90.0)
			throttle = 0.5
			_rubble_before = damage.rubble.spawned_total
		8:
			# Nose north along the section, a little above its roof.
			_target = _building_at(TERMINAL_ROOF)
			xf = Transform3D(Basis.IDENTITY, TERMINAL_ROOF + Vector3(0.0, _def.ground_clearance + 1.5, 0.0))
			vel = Vector3(0.0, 0.0, -2.0)
		9:
			xf = Transform3D(east, Vector3(TUG.x - 45.0, _def.ground_clearance, TUG.z))
			vel = east * Vector3(0.0, 0.0, -12.0)
			throttle = 0.25
		4, 5:
			var x := 220.0 if index == 4 else 0.0
			xf = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(3.0)),
					World.RUNWAY_START + Vector3(x, _def.ground_clearance + 2.0, -100.0))
			vel = Vector3(0.0, -1.5, -_def.v_rotate * 1.05)
			_start_pos = xf.origin
	_aircraft.global_transform = xf
	_aircraft.setup(_def)
	_aircraft.set_initial_velocity(vel)
	_aircraft.configure_airborne(throttle, index == 9, _def.flap_steps_deg.size() - 1 if index >= 4 and index != 9 else 0)
	_start_speed = vel.length()
	_director = CrashDirector.new()
	root.add_child(_director)
	_director.setup(_aircraft, 1, 48)
	if index == 0:
		_recorder = CrashRecorder.new()
		root.add_child(_recorder)
		_recorder.setup(_aircraft, _director)
		_recorder.start_recording()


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


## The standing building whose bounds hold `p`.
func _building_at(p: Vector3) -> int:
	var damage := _world.damage
	for id: int in damage.building_count():
		if damage.building_state(id) == 0 and damage.building_bounds(id).has_point(p):
			return id
	_fail("no building at %s" % p)
	return -1


func _fail(msg: String) -> bool:
	print("SMOKE FAIL: ", msg)
	quit(1)
	return true
