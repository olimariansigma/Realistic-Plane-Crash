class_name FxPool
extends Node3D
## Pooled particle effects: sustained fires with smoke, and one-shot dust
## bursts. Emitters are created once and reused; nothing is instantiated
## during a crash.

const DUST_COUNT := 6
## Smoke, dust and fire sprites are invisible nearer the camera than
## FADE_NEAR and fully drawn beyond FADE_FAR (m).
const FADE_NEAR := 12.0
const FADE_FAR := 55.0
## One-shot water plumes (slams, parts hitting the lake).
## Wreck fires burn at full strength this long (s), then die down over the
## next EMBER_TIME to a smouldering quarter: the fuel is gone within minutes
## and what is left (cabin furnishings, tyres, magnesium) smoulders for hours.
const FIRE_FULL_TIME := 150.0
const FIRE_EMBER_TIME := 180.0
const SPLASH_COUNT := 4
## Simultaneous metal-on-ground scrapes with sparks (concrete) or a spray of
## soil (grass).
const SCRAPE_SLOTS := 4
## Frames a scrape keeps emitting without being refreshed.
const SCRAPE_HOLD := 6

var max_fires: int = 0
## Fuel fireballs: flame and smoke emitters sized to a unit-diameter ball
## and scaled to each fireball, plus a light for the flash.
var _ball_flame: Array[GPUParticles3D] = []
var _ball_smoke: Array[GPUParticles3D] = []
var _ball_light: Array[OmniLight3D] = []
var _ball_age: PackedFloat32Array = PackedFloat32Array()
var _ball_life: PackedFloat32Array = PackedFloat32Array()
var _ball_size: PackedFloat32Array = PackedFloat32Array()
var _ball_pos: PackedVector3Array = PackedVector3Array()
var _ball_vel: PackedVector3Array = PackedVector3Array()
var _ball_next: int = 0
## Burning fuel on the ground (spills and the trail of a leaking tank).
var _pool_fire: Array[GPUParticles3D] = []
var _pool_smoke: Array[GPUParticles3D] = []
var _pool_next: int = 0
var _pools_used: int = 0
var _fire: Array[GPUParticles3D] = []
var _smoke: Array[GPUParticles3D] = []
var _fire_source: Array[FireSource] = []
var _fire_age: PackedFloat32Array = PackedFloat32Array()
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
	_fire_age.resize(max_fires)
	_fire_age.fill(0.0)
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
	var balls: int = [1, 2, 3][clampi(quality, 0, 2)]
	for i: int in balls:
		var flame := _make_emitter("Fireball%d" % i, int(48.0 * density), 4.0, _ball_process(), _billboard(false), 0.42)
		flame.one_shot = true
		flame.explosiveness = 0.7
		flame.emitting = false
		add_child(flame)
		_ball_flame.append(flame)
		var smoke := _make_emitter("FireballSmoke%d" % i, int(40.0 * density), 14.0, _ball_smoke_process(),
				_billboard(false), 0.55)
		smoke.one_shot = true
		smoke.explosiveness = 0.55
		smoke.emitting = false
		add_child(smoke)
		_ball_smoke.append(smoke)
		var light := OmniLight3D.new()
		light.name = "FireballLight%d" % i
		light.light_color = Color(1.0, 0.55, 0.22)
		light.shadow_enabled = false
		light.visible = false
		add_child(light)
		_ball_light.append(light)
	_ball_age.resize(balls)
	_ball_age.fill(-1.0)
	_ball_life.resize(balls)
	_ball_size.resize(balls)
	_ball_pos.resize(balls)
	_ball_vel.resize(balls)
	var pools: int = [3, 6, 10][clampi(quality, 0, 2)]
	for i: int in pools:
		var fire := _make_emitter("PoolFire%d" % i, int(26.0 * density), 0.9, _fire_process(), _billboard(true), 1.3)
		fire.emitting = false
		add_child(fire)
		_pool_fire.append(fire)
		var smoke := _make_emitter("PoolSmoke%d" % i, int(14.0 * density), 5.0, _smoke_process(), _billboard(false), 2.8)
		smoke.emitting = false
		add_child(smoke)
		_pool_smoke.append(smoke)
	for i: int in SPLASH_COUNT:
		var splash := _make_emitter("Splash%d" % i, int(40.0 * density), 2.6, _splash_process(), _billboard(false), 3.0)
		splash.one_shot = true
		splash.explosiveness = 0.85
		splash.emitting = false
		add_child(splash)
		_splash.append(splash)


## Leans the smoke columns and dust downwind. `wind` is the mean wind near
## the ground (m/s, world frame).
var _drift := Vector3.ZERO


func set_wind(wind: Vector3) -> void:
	var drift := Vector3(wind.x, 0.0, wind.z) * 0.35
	_drift = drift
	for smoke: GPUParticles3D in _pool_smoke:
		(smoke.process_material as ParticleProcessMaterial).gravity = Vector3(1.2, 1.5, 0.4) * 0.3 + drift + Vector3(0.0, 1.1, 0.0)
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
	_fire_age[i] = 0.0
	_fire[i].amount_ratio = 1.0
	_smoke[i].amount_ratio = 1.0
	var scale := 0.7 + source.intensity * 1.3
	# Node scale spreads the particles; the quads are sized to match.
	_fire[i].scale = Vector3(scale, scale, scale)
	_smoke[i].scale = Vector3(scale, scale, scale)
	(_fire[i].draw_pass_1 as QuadMesh).size = Vector2(1.5, 1.5) * scale
	(_smoke[i].draw_pass_1 as QuadMesh).size = Vector2(3.2, 3.2) * scale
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


## A fuel fireball of `kg` kilograms at `pos`, carried on at `velocity`
## (FuelSystem gives the size law).
func fireball(pos: Vector3, velocity: Vector3, kg: float) -> void:
	if _ball_flame.is_empty():
		return
	var i := _ball_next
	_ball_next = (_ball_next + 1) % _ball_flame.size()
	var d := FuelSystem.fireball_diameter(kg)
	var t := clampf(FuelSystem.fireball_duration(kg), 1.2, 9.0)
	_ball_age[i] = 0.0
	_ball_life[i] = t
	_ball_size[i] = d
	_ball_pos[i] = pos
	_ball_vel[i] = velocity
	var flame := _ball_flame[i]
	var smoke := _ball_smoke[i]
	# Everything in world units: an emitter's node scale spreads its
	# particles but does not enlarge them, nor scale gravity. The ball grows
	# to full size in about a third of its life and rises as it burns.
	var fm := flame.process_material as ParticleProcessMaterial
	fm.emission_sphere_radius = 0.18 * d
	fm.initial_velocity_min = 0.6 * d / t
	fm.initial_velocity_max = 1.7 * d / t
	fm.damping_min = 0.8 * d / (t * t)
	fm.damping_max = 1.6 * d / (t * t)
	fm.gravity = Vector3(0.0, 1.6 * d / (t * t), 0.0)
	flame.lifetime = t
	(flame.draw_pass_1 as QuadMesh).size = Vector2(0.42, 0.42) * d
	flame.visibility_aabb = AABB(Vector3(-2.0, -0.5, -2.0) * d, Vector3(4.0, 5.0, 4.0) * d)
	var sm := smoke.process_material as ParticleProcessMaterial
	sm.emission_sphere_radius = 0.3 * d
	sm.initial_velocity_min = 0.3 * d / t
	sm.initial_velocity_max = 0.8 * d / t
	sm.damping_min = 0.1 * d / (t * t)
	sm.damping_max = 0.3 * d / (t * t)
	sm.gravity = Vector3(_drift.x, 2.2 * d / (t * t) + 1.0, _drift.z)
	smoke.lifetime = t * 3.0
	(smoke.draw_pass_1 as QuadMesh).size = Vector2(0.55, 0.55) * d
	smoke.visibility_aabb = AABB(Vector3(-3.0, -0.5, -3.0) * d, Vector3(6.0, 9.0, 6.0) * d)
	for e: GPUParticles3D in [flame, smoke]:
		e.global_position = pos
		e.restart()
		e.emitting = true
	var light := _ball_light[i]
	light.omni_range = d * 2.5
	light.global_position = pos + Vector3(0.0, d * 0.3, 0.0)
	light.visible = true


## Burning fuel on the ground at `pos`: a pool of `kg` kilograms, spread
## about 2 cm deep (radius sqrt(V / (pi 0.02 m))).
func pool_fire(pos: Vector3, kg: float) -> void:
	if _pool_fire.is_empty() or _on_water(pos, 2.0):
		return
	var i := _pool_next
	_pool_next = (_pool_next + 1) % _pool_fire.size()
	_pools_used = mini(_pools_used + 1, _pool_fire.size())
	var r := sqrt(kg / 800.0 / (PI * 0.02))
	var s := clampf(r * 0.45, 0.8, 4.0)
	var fire := _pool_fire[i]
	var smoke := _pool_smoke[i]
	(fire.draw_pass_1 as QuadMesh).size = Vector2(1.3, 1.3) * s
	(smoke.draw_pass_1 as QuadMesh).size = Vector2(2.8, 2.8) * s
	for e: GPUParticles3D in [fire, smoke]:
		e.scale = Vector3(s, s, s)
		e.global_position = Vector3(pos.x, 0.3, pos.z)
		e.restart()
		e.emitting = true


## Puts out every fireball and burning pool (the replay re-lights them).
func clear_fuel_fires() -> void:
	for i: int in _ball_flame.size():
		_ball_flame[i].emitting = false
		_ball_smoke[i].emitting = false
		_ball_light[i].visible = false
		_ball_age[i] = -1.0
	for i: int in _pool_fire.size():
		_pool_fire[i].emitting = false
		_pool_smoke[i].emitting = false
	_pools_used = 0


## Burning pools on the ground right now.
func pool_fires() -> int:
	return _pools_used


func burst_dust(pos: Vector3, size: float) -> void:
	if _on_water(pos, 3.0):
		burst_splash(pos, size * 1.4)
		return
	var dust := _dust[_dust_next]
	_dust_next = (_dust_next + 1) % DUST_COUNT
	dust.global_position = pos
	var s := clampf(size, 0.5, 4.5)
	dust.scale = Vector3(s, s, s)
	(dust.draw_pass_1 as QuadMesh).size = Vector2(3.2, 3.2) * s
	dust.restart()
	dust.emitting = true


## A column of white water at `pos` on the lake.
func burst_splash(pos: Vector3, size: float) -> void:
	var splash := _splash[_splash_next]
	_splash_next = (_splash_next + 1) % SPLASH_COUNT
	splash.global_position = Vector3(pos.x, Lake.SURFACE_Y + 0.3, pos.z)
	var s := clampf(size, 0.8, 5.0)
	splash.scale = Vector3(s, s, s)
	(splash.draw_pass_1 as QuadMesh).size = Vector2(3.0, 3.0) * s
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


func _process(delta: float) -> void:
	for i: int in _ball_age.size():
		if _ball_age[i] < 0.0:
			continue
		_ball_age[i] += delta
		var t := _ball_age[i]
		var life := _ball_life[i]
		# The burning cloud carries on with the spray's momentum for a moment.
		var carry := _ball_vel[i] * (0.35 * (1.0 - exp(-t * 2.0)) / 2.0)
		var at := _ball_pos[i] + carry
		at.y = maxf(at.y, 1.0)
		_ball_flame[i].global_position = at
		var light := _ball_light[i]
		var k := clampf(1.0 - t / (life * 1.1), 0.0, 1.0)
		light.light_energy = 14.0 * k * k * (0.85 + 0.15 * sin(t * 37.0))
		light.global_position = at + Vector3(0.0, _ball_size[i] * (0.3 + 0.5 * t / life), 0.0)
		if t > life * 1.1:
			light.visible = false
			_ball_age[i] = -1.0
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
		_fire_age[i] += delta
		var burnt := clampf((_fire_age[i] - FIRE_FULL_TIME) / FIRE_EMBER_TIME, 0.0, 1.0)
		if burnt > 0.0:
			_fire[i].amount_ratio = lerpf(1.0, 0.25, burnt)
			_smoke[i].amount_ratio = lerpf(1.0, 0.5, burnt)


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
	# Puffs fade out as the camera gets close: with the camera inside a
	# fireball or a collapse dust cloud, sprites right in front of the lens
	# turned the whole screen into an orange or brown fog.
	mat.distance_fade_mode = BaseMaterial3D.DISTANCE_FADE_PIXEL_ALPHA
	mat.distance_fade_min_distance = FADE_NEAR
	mat.distance_fade_max_distance = FADE_FAR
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


## Fireball flame (sizes, velocities and gravity are set per fireball from
## its diameter and duration). Blended, not additive: dozens of overlapping
## additive quads burned out to a white blob. Yellow core, orange, then soot.
func _ball_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.18
	m.direction = Vector3.UP
	m.spread = 180.0
	m.damping_min = 0.1
	m.damping_max = 0.3
	m.scale_min = 0.7
	m.scale_max = 1.4
	m.scale_curve = _scale_curve([Vector2(0.0, 0.35), Vector2(0.25, 1.0), Vector2(1.0, 0.75)])
	m.color_ramp = _ramp(
			[Color(1.0, 0.92, 0.62, 0.95), Color(1.0, 0.58, 0.14, 0.92), Color(0.75, 0.22, 0.04, 0.8),
				Color(0.16, 0.07, 0.04, 0.6), Color(0.06, 0.05, 0.04, 0.0)],
			[0.0, 0.25, 0.55, 0.8, 1.0])
	return m


## The black mushroom of smoke a fuel fireball leaves.
func _ball_smoke_process() -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.3
	m.direction = Vector3.UP
	m.spread = 60.0
	m.damping_min = 0.05
	m.damping_max = 0.15
	m.scale_min = 0.8
	m.scale_max = 1.5
	m.scale_curve = _scale_curve([Vector2(0.0, 0.5), Vector2(0.3, 1.0), Vector2(1.0, 2.2)])
	m.color_ramp = _ramp(
			[Color(0.05, 0.045, 0.04, 0.0), Color(0.06, 0.055, 0.05, 0.75), Color(0.16, 0.15, 0.14, 0.45),
				Color(0.3, 0.3, 0.3, 0.0)],
			[0.0, 0.1, 0.55, 1.0])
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
			[Color(0.5, 0.47, 0.42, 0.0), Color(0.48, 0.45, 0.4, 0.2), Color(0.5, 0.48, 0.45, 0.0)],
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
