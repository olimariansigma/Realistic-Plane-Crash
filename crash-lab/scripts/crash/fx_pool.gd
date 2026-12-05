class_name FxPool
extends Node3D
## Pooled particle effects: sustained fires with smoke, and one-shot dust
## bursts. Emitters are created once and reused; nothing is instantiated
## during a crash.

const DUST_COUNT := 6
## One-shot water plumes (slams, parts hitting the lake).
const SPLASH_COUNT := 4
## Simultaneous metal-on-ground scrapes with sparks (concrete) or a spray of
## soil (grass).
const SCRAPE_SLOTS := 4
## Frames a scrape keeps emitting without being refreshed.
const SCRAPE_HOLD := 6

var max_fires: int = 0
var _fire: Array[GPUParticles3D] = []
var _smoke: Array[GPUParticles3D] = []
var _fire_source: Array[FireSource] = []
var _fires_used: int = 0
var _dust: Array[GPUParticles3D] = []
var _dust_next: int = 0
var _blob: GradientTexture2D
var _spark: Array[GPUParticles3D] = []
var _spray: Array[GPUParticles3D] = []
## White water thrown up by anything skimming the lake, one per scrape slot.
var _wake: Array[GPUParticles3D] = []
var _splash: Array[GPUParticles3D] = []
var _splash_next: int = 0
var _scrape_frames: PackedInt32Array = PackedInt32Array()
## Each scrape slot's last position, rate 0..1 and surface (0 soil, 1
## concrete, 2 water), for the sound.
var scrape_pos: PackedVector3Array = PackedVector3Array()
var scrape_rate: PackedFloat32Array = PackedFloat32Array()
var scrape_paved: PackedByteArray = PackedByteArray()


## `quality` 0..2 scales emitter count and particle amounts.
func setup(quality: int) -> void:
	# Emitters are positioned every rendered frame, so they opt out of
	# physics interpolation (which expects moves only on physics ticks).
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	# Smoke is the worst overdraw on a phone: few, smaller columns.
	max_fires = [2, 3, 5][clampi(quality, 0, 2)]
	var density: float = [0.4, 0.6, 0.85][clampi(quality, 0, 2)]
	_blob = _make_blob()
	for i: int in max_fires:
		var fire := _make_emitter("Fire%d" % i, int(44.0 * density), 0.8, _fire_process(), _billboard(true), 1.5)
		fire.emitting = false
		add_child(fire)
		_fire.append(fire)
		var smoke := _make_emitter("Smoke%d" % i, int(30.0 * density), 5.5, _smoke_process(), _billboard(false), 3.2)
		smoke.emitting = false
		add_child(smoke)
		_smoke.append(smoke)
		_fire_source.append(null)
	for k: int in SCRAPE_SLOTS:
		var spark := _make_emitter("Sparks%d" % k, int(56.0 * density), 0.55, _spark_process(), _streak(), 1.0)
		(spark.draw_pass_1 as QuadMesh).size = Vector2(0.07, 0.9)
		spark.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
		spark.emitting = false
		add_child(spark)
		_spark.append(spark)
		var spray := _make_emitter("Spray%d" % k, int(36.0 * density), 1.4, _spray_process(), _billboard(false), 0.7)
		spray.emitting = false
		add_child(spray)
		_spray.append(spray)
		var wake := _make_emitter("Wake%d" % k, int(48.0 * density), 1.8, _wake_process(), _billboard(false), 1.6)
		wake.emitting = false
		add_child(wake)
		_wake.append(wake)
	_scrape_frames.resize(SCRAPE_SLOTS)
	_scrape_frames.fill(0)
	scrape_pos.resize(SCRAPE_SLOTS)
	scrape_rate.resize(SCRAPE_SLOTS)
	scrape_paved.resize(SCRAPE_SLOTS)
	for i: int in DUST_COUNT:
		var dust := _make_emitter("Dust%d" % i, int(16.0 * density), 1.6, _dust_process(), _billboard(false), 3.2)
		dust.one_shot = true
		dust.explosiveness = 0.92
		dust.emitting = false
		add_child(dust)
		_dust.append(dust)
	for i: int in SPLASH_COUNT:
		var splash := _make_emitter("Splash%d" % i, int(40.0 * density), 2.6, _splash_process(), _billboard(false), 3.0)
		splash.one_shot = true
		splash.explosiveness = 0.85
		splash.emitting = false
		add_child(splash)
		_splash.append(splash)


## Leans the smoke columns and dust downwind. `wind` is the mean wind near
## the ground (m/s, world frame).
func set_wind(wind: Vector3) -> void:
	var drift := Vector3(wind.x, 0.0, wind.z) * 0.35
	for smoke: GPUParticles3D in _smoke:
		(smoke.process_material as ParticleProcessMaterial).gravity = Vector3(1.2, 1.5, 0.4) * 0.3 + drift + Vector3(0.0, 1.1, 0.0)
	for dust: GPUParticles3D in _dust:
		(dust.process_material as ParticleProcessMaterial).gravity = Vector3(0.0, -2.5, 0.0) + drift * 0.6


func start_fire(source: FireSource) -> void:
	if _fires_used >= max_fires:
		return
	var i := _fires_used
	_fires_used += 1
	_fire_source[i] = source
	var scale := 0.7 + source.intensity * 1.3
	_fire[i].scale = Vector3(scale, scale, scale)
	_smoke[i].scale = Vector3(scale, scale, scale)
	var pos := source.world_position()
	_fire[i].global_position = pos
	_smoke[i].global_position = pos
	_fire[i].restart()
	_smoke[i].restart()
	_fire[i].emitting = true
	_smoke[i].emitting = true


## Puts every fire out (the replay re-lights them at the right moments).
func stop_fires() -> void:
	for i: int in _fires_used:
		_fire[i].emitting = false
		_smoke[i].emitting = false
		_fire_source[i] = null
	_fires_used = 0


func burst_dust(pos: Vector3, size: float) -> void:
	if _on_water(pos, 3.0):
		burst_splash(pos, size * 1.4)
		return
	var dust := _dust[_dust_next]
	_dust_next = (_dust_next + 1) % DUST_COUNT
	dust.global_position = pos
	var s := clampf(size, 0.5, 4.0)
	dust.scale = Vector3(s, s, s)
	dust.restart()
	dust.emitting = true


## A column of white water at `pos` on the lake.
func burst_splash(pos: Vector3, size: float) -> void:
	var splash := _splash[_splash_next]
	_splash_next = (_splash_next + 1) % SPLASH_COUNT
	splash.global_position = Vector3(pos.x, Lake.SURFACE_Y + 0.3, pos.z)
	var s := clampf(size, 0.8, 5.0)
	splash.scale = Vector3(s, s, s)
	splash.restart()
	splash.emitting = true


static func _on_water(pos: Vector3, above: float) -> bool:
	return pos.y < Lake.SURFACE_Y + above and Lake.depth_at(pos.x, pos.z) > 0.3


## A scrape at `pos` sliding at `velocity` (horizontal), `rate` 0..1. Called
## every few physics ticks while it lasts; it stops by itself when not renewed.
func set_scrape(slot: int, pos: Vector3, velocity: Vector3, rate: float) -> void:
	var surface := 2 if _on_water(pos, 2.0) else (1 if World.is_paved(pos) else 0)
	var on: GPUParticles3D = [_spray[slot], _spark[slot], _wake[slot]][surface]
	for e: GPUParticles3D in [_spray[slot], _spark[slot], _wake[slot]]:
		if e != on:
			e.emitting = false
	on.global_position = Vector3(pos.x, maxf(pos.y, 0.05) + 0.1, pos.z)
	on.amount_ratio = rate
	# The particles inherit the slide: sparks stream forward and fan out.
	(on.process_material as ParticleProcessMaterial).direction = (velocity.normalized() + Vector3(0.0, 0.35, 0.0)).normalized()
	(on.process_material as ParticleProcessMaterial).initial_velocity_max = 4.0 + velocity.length() * 0.6
	if not on.emitting:
		on.emitting = true
	_scrape_frames[slot] = SCRAPE_HOLD
	scrape_pos[slot] = pos
	scrape_rate[slot] = rate
	scrape_paved[slot] = surface


func scrape_active(slot: int) -> bool:
	return _scrape_frames[slot] > 0


## The burning source in fire slot `i` (null if out), for the sound.
func fire_source(i: int) -> FireSource:
	return _fire_source[i] if i < _fires_used else null


func active_fires() -> int:
	return _fires_used


func _process(_delta: float) -> void:
	for k: int in SCRAPE_SLOTS:
		if _scrape_frames[k] > 0:
			_scrape_frames[k] -= 1
			if _scrape_frames[k] == 0:
				_spark[k].emitting = false
				_spray[k].emitting = false
				_wake[k].emitting = false
	# Emitters ride on the burning part; particles stay in world space.
	for i: int in _fires_used:
		var source := _fire_source[i]
		if source == null or not is_instance_valid(source.part):
			continue
		if source.extinguished:
			if _fire[i].emitting:
				_fire[i].emitting = false
				_smoke[i].emitting = false
			continue
		var pos := source.part.get_global_transform_interpolated() * source.local_pos
		pos.y = maxf(pos.y, 0.3)
		_fire[i].global_position = pos
		_smoke[i].global_position = pos


func _make_blob() -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	gradient.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	var tex := GradientTexture2D.new()
	tex.gradient = gradient
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 64
	tex.height = 64
	return tex


func _billboard(additive: bool) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD if additive else BaseMaterial3D.BLEND_MODE_MIX
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = _blob
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.disable_receive_shadows = true
	return mat


## Additive, unshaded, bright: hot metal streaks stretched along their motion.
func _streak() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.disable_receive_shadows = true
	return mat


func _make_emitter(node_name: String, amount: int, lifetime: float, process: ParticleProcessMaterial,
		material: StandardMaterial3D, quad_size: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = node_name
	p.amount = maxi(amount, 4)
	p.lifetime = lifetime
	p.local_coords = false
	p.process_material = process
	var quad := QuadMesh.new()
	quad.size = Vector2(quad_size, quad_size)
	quad.material = material
	p.draw_pass_1 = quad
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-40.0, -5.0, -40.0), Vector3(80.0, 90.0, 80.0))
	return p


func _ramp(colors: Array[Color], offsets: Array[float]) -> GradientTexture1D:
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array(offsets)
	gradient.colors = PackedColorArray(colors)
	var tex := GradientTexture1D.new()
	tex.gradient = gradient
	tex.width = 32
	return tex


func _scale_curve(points: Array[Vector2]) -> CurveTexture:
	var curve := Curve.new()
	for pt: Vector2 in points:
		curve.add_point(pt)
	var tex := CurveTexture.new()
	tex.curve = curve
	tex.width = 32
	return tex


func _fire_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 1.1
	m.direction = Vector3.UP
	m.spread = 22.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 8.0
	m.gravity = Vector3(0.0, 5.0, 0.0)
	m.scale_min = 0.7
	m.scale_max = 1.5
	m.scale_curve = _scale_curve([Vector2(0.0, 0.45), Vector2(0.3, 1.0), Vector2(1.0, 0.2)])
	m.color_ramp = _ramp(
			[Color(1.0, 0.85, 0.45, 0.0), Color(1.0, 0.55, 0.12, 0.55), Color(0.8, 0.2, 0.03, 0.4), Color(0.2, 0.03, 0.0, 0.0)],
			[0.0, 0.15, 0.6, 1.0])
	return m


func _smoke_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 1.6
	m.direction = Vector3.UP
	m.spread = 16.0
	m.initial_velocity_min = 4.0
	m.initial_velocity_max = 8.0
	m.gravity = Vector3(1.2, 1.5, 0.4)
	m.scale_min = 0.8
	m.scale_max = 1.6
	m.scale_curve = _scale_curve([Vector2(0.0, 0.4), Vector2(0.4, 1.3), Vector2(1.0, 2.6)])
	m.color_ramp = _ramp(
			[Color(0.12, 0.11, 0.1, 0.0), Color(0.09, 0.085, 0.08, 0.6), Color(0.2, 0.2, 0.2, 0.35), Color(0.3, 0.3, 0.3, 0.0)],
			[0.0, 0.12, 0.6, 1.0])
	return m


func _dust_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 1.2
	m.direction = Vector3.UP
	m.spread = 75.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 11.0
	m.gravity = Vector3(0.0, -2.5, 0.0)
	m.damping_min = 2.0
	m.damping_max = 4.0
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.scale_curve = _scale_curve([Vector2(0.0, 0.3), Vector2(0.5, 1.0), Vector2(1.0, 1.6)])
	m.color_ramp = _ramp(
			[Color(0.5, 0.47, 0.42, 0.0), Color(0.48, 0.45, 0.4, 0.3), Color(0.5, 0.48, 0.45, 0.0)],
			[0.0, 0.15, 1.0])
	return m


func _spark_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.6
	m.direction = Vector3(0.0, 0.3, -1.0)
	m.spread = 35.0
	m.initial_velocity_min = 4.0
	m.initial_velocity_max = 20.0
	m.gravity = Vector3(0.0, -9.8, 0.0)
	m.damping_min = 1.0
	m.damping_max = 3.0
	m.scale_min = 0.6
	m.scale_max = 1.3
	m.lifetime_randomness = 0.6
	m.color_ramp = _ramp(
			[Color(2.5, 1.6, 0.6, 1.0), Color(2.2, 0.8, 0.15, 0.9), Color(0.7, 0.12, 0.02, 0.0)],
			[0.0, 0.35, 1.0])
	return m


## Spray and spume behind a hull or wing skimming the lake.
func _wake_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 1.6
	m.direction = Vector3(0.0, 0.6, -1.0)
	m.spread = 50.0
	m.initial_velocity_min = 4.0
	m.initial_velocity_max = 18.0
	m.gravity = Vector3(0.0, -9.8, 0.0)
	m.damping_min = 0.5
	m.damping_max = 1.5
	m.scale_min = 0.6
	m.scale_max = 1.6
	m.scale_curve = _scale_curve([Vector2(0.0, 0.5), Vector2(0.5, 1.2), Vector2(1.0, 2.2)])
	m.color_ramp = _ramp(
			[Color(0.95, 0.97, 1.0, 0.85), Color(0.88, 0.92, 0.95, 0.5), Color(0.85, 0.9, 0.95, 0.0)],
			[0.0, 0.4, 1.0])
	return m


## A plume of water thrown up where something hits the lake.
func _splash_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 2.0
	m.direction = Vector3.UP
	m.spread = 28.0
	m.initial_velocity_min = 8.0
	m.initial_velocity_max = 24.0
	m.gravity = Vector3(0.0, -9.8, 0.0)
	m.damping_min = 0.3
	m.damping_max = 1.0
	m.scale_min = 0.7
	m.scale_max = 1.8
	m.scale_curve = _scale_curve([Vector2(0.0, 0.4), Vector2(0.4, 1.1), Vector2(1.0, 2.4)])
	m.color_ramp = _ramp(
			[Color(1.0, 1.0, 1.0, 0.9), Color(0.9, 0.94, 0.97, 0.55), Color(0.85, 0.9, 0.95, 0.0)],
			[0.0, 0.35, 1.0])
	return m


## Soil and turf thrown up by wreckage ploughing across the grass.
func _spray_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 1.0
	m.direction = Vector3(0.0, 0.5, -1.0)
	m.spread = 45.0
	m.initial_velocity_min = 3.0
	m.initial_velocity_max = 14.0
	m.gravity = Vector3(0.0, -9.8, 0.0)
	m.damping_min = 0.5
	m.damping_max = 1.5
	m.scale_min = 0.4
	m.scale_max = 1.3
	m.scale_curve = _scale_curve([Vector2(0.0, 0.6), Vector2(0.5, 1.0), Vector2(1.0, 1.8)])
	m.color_ramp = _ramp(
			[Color(0.3, 0.23, 0.15, 0.9), Color(0.4, 0.32, 0.22, 0.6), Color(0.5, 0.43, 0.33, 0.0)],
			[0.0, 0.4, 1.0])
	return m
