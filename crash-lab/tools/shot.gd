extends SceneTree
## Developer tool: renders the flight scene offscreen and saves a PNG.
## Needs a display and a Vulkan driver; on a headless box use Xvfb + lavapipe:
## city flies into a city building at 120 m/s, forest skims a forest at 90 m/s.
## CRASHLAB_SHOT_EVERY=<s> also saves <out>_NN.png every <s> seconds on the way.
##   xvfb-run -a godot --path . -s res://tools/shot.gd -- <id> <runway|air|approach|dive|crater|dig|lake|city|forest|hangar> <seconds> <out.png> [cam_mode] [yaw] [pitch] [zoom]

var _scene: FlightScene
var _t := 0.0
var _seconds := 1.0
var _out := "user://shot.png"
var _started := false
var _frames_after := 0
var _hangar: Node
var _cut_sent := false
var _seq := 0
var _dig_cam: Camera3D


func _process(delta: float) -> bool:
	var args := OS.get_cmdline_user_args()
	if not _started:
		_started = true
		var game := GameState.instance()
		game.selected_id = args[0] if args.size() > 0 else "abius_a320"
		var mode: String = args[1] if args.size() > 1 else "runway"
		game.start_mode = GameState.StartMode.CITY if mode == "citystart" else GameState.StartMode.AIRBORNE if mode in ["air", "dive", "crater", "city", "forest", "terminal", "tower"] else (
				GameState.StartMode.APPROACH if mode == "approach" else (
				GameState.StartMode.DITCHING if mode == "lake" else GameState.StartMode.RUNWAY))
		_seconds = float(args[2]) if args.size() > 2 else 1.0
		_out = args[3] if args.size() > 3 else _out
		root.size = Vector2i(1280, 720) if OS.get_environment("CRASHLAB_SHOT_PHONE").is_empty() else Vector2i(1600, 720)
		if mode == "hangar":
			if args.size() > 4 and args[4] == "altitude":
				game.start_mode = GameState.StartMode.ALTITUDE
			_hangar = (load("res://scenes/hangar/hangar.tscn") as PackedScene).instantiate()
			root.add_child(_hangar)
			return false
		_scene = (load("res://scenes/flight/flight.tscn") as PackedScene).instantiate() as FlightScene
		root.add_child(_scene)
		if mode == "dive" or mode == "crater":
			# 25 degree dive from 120 m: hits the ground about 2 s in (crater:
			# steeper, on the grass beside the runway).
			var steep := 25.0 if mode == "dive" else 45.0
			var basis := Basis(Vector3.RIGHT, deg_to_rad(-steep)) * Basis(Vector3.FORWARD, deg_to_rad(12.0))
			var v := _scene.def.v_cruise * 0.75
			var side := Vector3(0.0, 0.0, 0.0) if mode == "dive" else Vector3(250.0, 0.0, 0.0)
			_scene.aircraft.teleport(Transform3D(basis, World.RUNWAY_START + side + Vector3(0.0, 120.0, -300.0)),
					basis * Vector3(0.0, 0.0, -v))
		if mode == "city":
			# Level, at mid-height, into the first mid-rise building from the west.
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
				if args.size() > 4 and args[4] == "top":
					# Straight down from above the building, like the report screen.
					var tcam := Camera3D.new()
					_scene.add_child(tcam)
					var tscale := float(OS.get_environment("CRASHLAB_CAM_SCALE")) if OS.has_environment("CRASHLAB_CAM_SCALE") else 1.0
					tcam.global_position = b.get_center() * Vector3(1.0, 0.0, 1.0) + Vector3(-10.0 * tscale, maxf(b.size.y * 1.3, 60.0) * tscale, 30.0 * tscale)
					tcam.look_at(Vector3(b.get_center().x, 0.0, b.get_center().z))
					tcam.current = true
					_dig_cam = tcam
				if args.size() > 4 and args[4] == "west":
					# A fixed camera in front of the west face, looking at the hole.
					var wcam := Camera3D.new()
					_scene.add_child(wcam)
					var scale := float(OS.get_environment("CRASHLAB_CAM_SCALE")) if OS.has_environment("CRASHLAB_CAM_SCALE") else 1.0
					wcam.global_position = Vector3(b.position.x - 45.0 * scale, b.size.y * 0.4 + 6.0, b.get_center().z + 30.0 * scale)
					wcam.look_at(Vector3(b.position.x, b.size.y * 0.4, b.get_center().z))
					wcam.current = true
					_dig_cam = wcam
				if args.size() > 4 and args[4] == "side":
					# A fixed camera off the building's south-west corner.
					var cam := Camera3D.new()
					_scene.add_child(cam)
					var far := maxf(b.size.y, 40.0) * (float(OS.get_environment("CRASHLAB_CAM_SCALE")) if OS.has_environment("CRASHLAB_CAM_SCALE") else 1.0)
					cam.global_position = b.get_center() + Vector3(-far * 1.3, far * 0.35 - b.size.y * 0.5 + 8.0, far * 1.6)
					cam.look_at(Vector3(b.get_center().x, b.size.y * 0.3, b.get_center().z))
					cam.current = true
					_dig_cam = cam
				break
		if mode == "closeup":
			# A fixed camera a few metres from the fuselage side near the wing
			# root (`CRASHLAB_CAM_SCALE` scales the distance): skin weathering,
			# seams, rivets and windows.
			var rp := _scene.aircraft.root_part.global_position
			var cscale := float(OS.get_environment("CRASHLAB_CAM_SCALE")) if OS.has_environment("CRASHLAB_CAM_SCALE") else 1.0
			var ccam := Camera3D.new()
			_scene.add_child(ccam)
			ccam.global_position = rp + Vector3(4.2, 1.6, 2.0) * cscale
			ccam.look_at(rp + Vector3(2.0, 1.3, -1.6))
			ccam.current = true
			_dig_cam = ccam
		if mode == "interior":
			# No crash: holes cut by hand in the first mid-rise building, and
			# a fixed camera in front of its west face looking in, to check the
			# floors seen through them (add `roof` after the output for a hole
			# from the roof down).
			var damage: WorldDamage = _scene.world.damage
			for i in damage.building_count():
				var b := damage.building_bounds(i)
				if b.size.y < 28.0 or b.size.y > 60.0 or b.size.x < 18.0 or b.size.z < 18.0:
					continue
				damage._b_state[i] = 1
				damage._show_damaged_once(i)
				var mid := Vector3(b.position.x + 8.0, b.size.y * 0.45, b.get_center().z)
				damage._new_hole(i, i * 64, mid, Basis.IDENTITY, Vector3(11.0, 5.5, 4.5), mid, Basis.IDENTITY)
				var low := Vector3(b.position.x + 5.0, 3.0, b.get_center().z + 6.0)
				damage._new_hole(i, i * 64 + 1, low, Basis.from_euler(Vector3(0.0, 0.5, 0.0)), Vector3(6.0, 2.5, 4.0), low, Basis.IDENTITY)
				damage._flush_holes()
				if OS.has_environment("CRASHLAB_NODRIP"):
					damage._dripping.clear()
				var icam := Camera3D.new()
				_scene.add_child(icam)
				var scale := float(OS.get_environment("CRASHLAB_CAM_SCALE")) if OS.has_environment("CRASHLAB_CAM_SCALE") else 1.0
				icam.global_position = Vector3(b.position.x - 30.0 * scale, b.size.y * 0.45 + 4.0, b.get_center().z + 16.0 * scale)
				icam.look_at(Vector3(b.position.x + 4.0, b.size.y * 0.45 - 1.0, b.get_center().z))
				icam.current = true
				_dig_cam = icam
				break
		if mode == "terminal":
			# A shallow descent from the west onto the terminal's roof,
			# watched from a fixed camera south-west of it.
			var basis := Basis(Vector3.UP, -PI * 0.5) * Basis(Vector3.RIGHT, deg_to_rad(-4.0))
			_scene.aircraft.teleport(Transform3D(basis, Vector3(170.0, 31.0, -880.0)), Vector3(75.0, -8.0, 0.0))
			_scene.aircraft.controls.throttle = 0.3
			var cam := Camera3D.new()
			_scene.add_child(cam)
			cam.global_position = Vector3(285.0, 32.0, -800.0)
			cam.look_at(Vector3(375.0, 5.0, -885.0))
			if args.size() > 4 and args[4] == "close":
				cam.global_position = Vector3(318.0, 16.0, -836.0)
				cam.look_at(Vector3(372.0, 6.0, -886.0))
			cam.current = true
			_dig_cam = cam
		if mode == "tower":
			# Level from the west into the control tower at the cab (or, with
			# `low` after the output, through the shaft), seen from the south.
			var c := Vector3(260.0, 0.0, -450.0)
			var h := 18.0 if args.size() > 4 and args[4] == "low" else 44.0
			var basis := Basis(Vector3.UP, -PI * 0.5) * Basis(Vector3.RIGHT, deg_to_rad(4.0))
			_scene.aircraft.teleport(Transform3D(basis, c + Vector3(-110.0, h, 0.0)), Vector3(85.0, 1.0, 0.0))
			_scene.aircraft.controls.throttle = 0.6
			var cam := Camera3D.new()
			_scene.add_child(cam)
			cam.global_position = c + Vector3(-30.0, 22.0, 95.0)
			cam.look_at(c + Vector3(25.0, 20.0, 0.0))
			cam.current = true
			_dig_cam = cam
		if mode == "forest":
			var basis := Basis(Vector3.UP, -PI * 0.5)
			var at := Vector3(-1320.0, _scene.def.ground_clearance + 8.0, -800.0)
			_scene.aircraft.teleport(Transform3D(basis, at), Vector3(90.0, 0.0, 0.0))
			_scene.aircraft.controls.throttle = 0.7
		if mode == "dig":
			# Craters and a furrow dug by hand on the grass and the runway
			# edge, seen from a fixed camera: checks the deformed ground draws.
			var terrain := _scene.world.terrain
			var o := World.RUNWAY_START + Vector3(70.0, 0.0, -120.0)
			terrain.crater(o, 6.0e8, Vector3(0.0, -60.0, -10.0))
			terrain.crater(o + Vector3(-60.0, 0.0, 40.0), 2.0e9, Vector3(0.0, -60.0, -10.0))
			for k in 40:
				terrain.plough(99, o + Vector3(-20.0, 0.0, 60.0 - float(k) * 2.0), 3.0e6, 60.0, 3.0, 1.0 / 30.0)
				terrain._ticks += 1
			terrain.flush()
			var cam := Camera3D.new()
			_scene.add_child(cam)
			cam.global_position = o + Vector3(45.0, 22.0, 45.0)
			cam.look_at(o + Vector3(-25.0, 0.0, 10.0))
			cam.current = true
			_dig_cam = cam
		if mode == "lake":
			# Ditching, a few metres above the lake heading west along it: the
			# hull meets the water about a second in.
			var basis := Basis(Vector3.UP, PI * 0.5) * Basis(Vector3.RIGHT, deg_to_rad(8.0))
			var at := Lake.CENTER + Vector3(Lake.RADII.x * 0.72, Lake.SURFACE_Y + _scene.def.ground_clearance + 2.5, 0.0)
			_scene.aircraft.teleport(Transform3D(basis, at), Vector3(-_scene.def.v_rotate * 0.95, -2.0, 0.0))
			_scene.aircraft.controls.throttle = 0.0
		return false
	_t += delta
	if _hangar != null and args.size() > 4 and _t > 0.6 and not _cut_sent:
		_cut_sent = true
		_hangar.call("_on_cutaway_toggled", float(args[4]) > 0.5)
		if args.size() > 5:
			_hangar.set("_yaw", float(args[5]))
			_hangar.set("_drag_cooldown", 100.0)
		if args.size() > 6:
			_hangar.set("_zoom", float(args[6]))
	if _dig_cam != null:
		_dig_cam.current = true
	if _t < 0.2 and _scene != null and _dig_cam == null:
		if args.size() > 4:
			_scene.camera_rig.set_mode(int(args[4]) as CameraRig.Mode)
		if args.size() > 5:
			_scene.camera_rig._yaw = float(args[5])
		if args.size() > 6:
			_scene.camera_rig._pitch = float(args[6])
		if args.size() > 7:
			_scene.camera_rig._zoom = float(args[7])
	var every := float(OS.get_environment("CRASHLAB_SHOT_EVERY")) if OS.has_environment("CRASHLAB_SHOT_EVERY") else 0.0
	if every > 0.0 and _t < _seconds and _t >= every * float(_seq + 1):
		_seq += 1
		root.get_texture().get_image().save_png(_out.get_basename() + "_%02d.png" % _seq)
	if _t >= _seconds:
		_frames_after += 1
		if _frames_after == 3:
			var img := root.get_texture().get_image()
			img.save_png(_out)
			print("saved ", _out, " ", img.get_size())
			if WorldDamage.current != null and WorldDamage.current.rubble != null:
				var rubble := WorldDamage.current.rubble
				print("rubble: %d blocks, %d shattered, %d flying, collapsed %d" % [rubble.spawned_total,
						rubble.shattered_total, rubble.flying_count, WorldDamage.current.buildings_collapsed])
			if TerrainDamage.current != null:
				var terrain := TerrainDamage.current
				print("terrain: craters %d, trench %.0f m, cells %d" % [terrain.craters, terrain.trench_metres, terrain.cells_used()])
			quit(0)
			return true
	return false
