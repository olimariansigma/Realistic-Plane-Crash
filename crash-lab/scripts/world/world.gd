class_name World
extends Node3D
## The test range: flat ground with a runway, an airfield (tower, terminal,
## hangars), a city to the right of the departure path, farmland and forests,
## a lake and a mountain ridge to the west. Built in code so the APK carries no
## level data: static colliders only, everything drawn by a few shader-driven
## meshes and MultiMeshes (about a dozen draw calls). Per frame it only
## shows the cloud planes the camera can see (see _process).

const LAYER_WORLD := 1
const RUNWAY_LENGTH := 3400.0
const RUNWAY_WIDTH := 60.0
## The runway runs along -Z from this point; aircraft spawn here facing -Z.
const RUNWAY_START := Vector3(0.0, 0.0, 250.0)


## True on the runway's concrete (metal scraping on it throws sparks); false
## on soil and grass.
static func is_paved(pos: Vector3) -> bool:
	var far_end := RUNWAY_START.z + 100.0 - RUNWAY_LENGTH
	return absf(pos.x - RUNWAY_START.x) < RUNWAY_WIDTH * 0.5 \
			and pos.z < RUNWAY_START.z + 100.0 and pos.z > far_end

## Soil that a sliding hull ploughs into: not the runway, the city's streets
## and lots, or the lake.
static func is_soft(pos: Vector3) -> bool:
	if is_paved(pos):
		return false
	var cx := pos.x - WorldCity.ORIGIN.x
	var cz := WorldCity.ORIGIN.y - pos.z
	if cx > 0.0 and cx < float(WorldCity.COLS) * WorldCity.PITCH and cz > 0.0 \
			and cz < float(WorldCity.ROWS) * WorldCity.PITCH:
		return false
	return Lake.depth_at(pos.x, pos.z) <= 0.0

## Render layer of the ground surfaces (terrain, runway, paved areas, city
## ground): the only things crash scars (GroundScars decals) are drawn on.
const RENDER_GROUND := 2

## Cloud deck: base and top heights (m), and the ray-march steps per
## quality tier (see clouds.gdshader).
const CLOUD_BASE := 1500.0
const CLOUD_TOP := 1900.0
const CLOUD_STEPS: Array[int] = [4, 8, 16]
## Cloud cover by wind preset (Weather.PRESET_NAMES): fair-weather cumulus
## when calm, close to overcast in a storm.
const CLOUD_COVER: Array[float] = [0.2, 0.28, 0.4, 0.6, 0.95]

var sun: DirectionalLight3D
var environment: Environment
var cloud_texture: NoiseTexture2D

var _cloud_sheets: Array[MeshInstance3D] = []
var _cloud_cover := 0.2
var _cloud_drift := Vector2.ZERO

var _colliders: WorldColliders
## Buildings, trees and tanks that an aircraft can wreck.
var damage: WorldDamage
## Rubble blocks a collapsing building may use, by graphics quality.
const RUBBLE_BY_QUALITY: Array[int] = [64, 112, 160]
## Ground that craters and ploughs.
var terrain: TerrainDamage
var _phys: PhysicsMaterial
var _forests: Array[Vector4] = []
var _trees: WorldTrees


func _ready() -> void:
	var phys := PhysicsMaterial.new()
	phys.friction = 0.7
	phys.bounce = 0.0
	_colliders = WorldColliders.new(self, phys)
	_phys = phys
	terrain = TerrainDamage.new()
	terrain.name = "Terrain"
	add_child(terrain)
	damage = WorldDamage.new()
	damage.name = "Damage"
	add_child(damage)
	_build_sky()
	_build_clouds()
	var trees := WorldTrees.new()
	_trees = trees
	var boxes := WorldBoxes.new()
	_plan_forests()
	_build_ground()
	_build_runway()
	WorldAirport.new().build(self, _colliders, boxes, damage)
	WorldCity.new().build(self, _colliders, boxes, trees, damage)
	_build_lake()
	_build_ridge()
	_scatter_trees(trees)
	var box_mm := boxes.build(self)
	damage.set_box_multimesh(box_mm, boxes)
	var rubble := RubblePool.new()
	rubble.name = "Rubble"
	damage.add_child(rubble)
	rubble.setup(RUBBLE_BY_QUALITY[2], box_mm.mesh, phys)
	rubble.limit = RUBBLE_BY_QUALITY[1]
	damage.rubble = rubble
	for k: int in boxes.count():
		if int(boxes.custom_of(k).r) == WorldBoxes.STYLE_VEHICLE:
			damage.add_vehicle(k)
	trees.build(self, damage)
	# Every flat ground surface hides itself over a dug hole.
	for child: Node in get_children():
		var gi := child as GeometryInstance3D
		if gi != null and (gi.layers & RENDER_GROUND) != 0 and gi.material_override is ShaderMaterial:
			terrain.register_material(gi.material_override as ShaderMaterial)


## Applies the graphics quality tier (0 low, 1 medium, 2 high).
func apply_quality(quality: int) -> void:
	terrain.set_quality(quality)
	# Only before anything has come down: the pool keeps its slots after.
	if damage.rubble != null and damage.rubble.spawned_total == 0:
		damage.rubble.limit = RUBBLE_BY_QUALITY[clampi(quality, 0, 2)]
	sun.shadow_enabled = quality >= 1
	# Cascades: a small sharp one around the aircraft (the first 12-15 % of
	# the distance, ~25-40 m), coarser ones beyond. One orthogonal map over
	# 180 m gave ~18 cm shadow texels: the aircraft's shadow was blocky.
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if quality >= 2 \
			else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 300.0 if quality >= 2 else 220.0
	sun.directional_shadow_split_1 = 0.12 if quality >= 2 else 0.15
	sun.directional_shadow_split_2 = 0.3
	sun.directional_shadow_split_3 = 0.6
	sun.directional_shadow_blend_splits = quality >= 2
	sun.shadow_blur = 1.2
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.0
	# No fog: the player asked for a clear view (distance haze off too).
	environment.fog_enabled = false
	# Glow is a full-screen multi-pass effect: high quality only.
	environment.glow_enabled = quality >= 2
	# Ambient occlusion grounds the aircraft, buildings and trees, but the
	# mobile renderer has none: desktop (Forward+) at high quality only.
	var forward_plus := RenderingServer.get_current_rendering_method() == "forward_plus"
	environment.ssao_enabled = forward_plus and quality >= 2
	environment.ssao_radius = 2.5
	environment.ssao_intensity = 1.6
	environment.ssao_power = 1.3
	environment.ssao_detail = 0.5
	for mi: MeshInstance3D in _cloud_sheets:
		(mi.material_override as ShaderMaterial).set_shader_parameter(&"steps",
				CLOUD_STEPS[clampi(quality, 0, 2)])


## Clouds and haze follow the wind preset (Weather.PRESET_NAMES, 0 calm ..
## 4 storm): more cloud, a darker deck and thicker haze as it strengthens.
## `wind` is the mean wind vector; the deck drifts with the wind aloft.
func set_weather(preset: int, wind: Vector3) -> void:
	var p := clampi(preset, 0, CLOUD_COVER.size() - 1)
	_cloud_cover = CLOUD_COVER[p]
	# The wind at the cloud base, from the 1/7 power law up to 600 m.
	_cloud_drift = Vector2(wind.x, wind.z) * pow(60.0, 1.0 / 7.0)
	# Crowns sway from a breath of wind (calm) to a storm lean.
	if _trees != null:
		_trees.set_wind(0.12 + wind.length() / 18.0)
	var gloom := float(p) / 4.0
	environment.fog_density = lerpf(0.00006, 0.00016, gloom * gloom)
	environment.fog_light_color = Color(0.68, 0.76, 0.86).lerp(Color(0.6, 0.64, 0.7), gloom)
	var g2 := gloom * gloom
	sun.light_energy = lerpf(1.25, 0.75, g2)
	(environment.sky.sky_material as PhysicalSkyMaterial).energy_multiplier = lerpf(2.2, 1.2, g2)
	for mi: MeshInstance3D in _cloud_sheets:
		var mat := mi.material_override as ShaderMaterial
		mat.set_shader_parameter(&"shade_dark", Color(0.56, 0.6, 0.68).lerp(Color(0.3, 0.32, 0.37), g2))
		mat.set_shader_parameter(&"shade_lit", Color(1.0, 0.98, 0.95).lerp(Color(0.72, 0.74, 0.78), g2))
		mat.set_shader_parameter(&"extinction", lerpf(0.009, 0.02, g2))
	_apply_cloud_globals()


## The ray march draws from the base plane when the camera is below the
## deck and from the top plane above it; the other plane would only discard.
## Inside the deck both draw, on opposite halves of the view.
func _process(_delta: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or _cloud_sheets.size() < 2:
		return
	var y := cam.global_position.y
	_cloud_sheets[0].visible = y < CLOUD_TOP
	_cloud_sheets[1].visible = y > CLOUD_BASE


func _apply_cloud_globals() -> void:
	RenderingServer.global_shader_parameter_set(&"cloud_params",
			Vector4(_cloud_drift.x, _cloud_drift.y, _cloud_cover, CLOUD_BASE))
	var to_sun := sun.global_transform.basis.z.normalized() if sun.is_inside_tree() \
			else Basis.from_euler(sun.rotation).z.normalized()
	RenderingServer.global_shader_parameter_set(&"cloud_sun", Vector4(to_sun.x, to_sun.y, to_sun.z, 0.38))


func _build_sky() -> void:
	# Physically based sky (Rayleigh and Mie scattering): its colour, the
	# haze toward the horizon and the light it reflects onto the paint are what
	# make a scene read as a photograph rather than a render.
	var sky_mat := PhysicalSkyMaterial.new()
	sky_mat.rayleigh_coefficient = 2.0
	sky_mat.mie_coefficient = 0.004
	sky_mat.mie_eccentricity = 0.82
	sky_mat.turbidity = 4.0
	sky_mat.sun_disk_scale = 1.2
	sky_mat.ground_color = Color(0.26, 0.3, 0.24)
	sky_mat.energy_multiplier = 2.2
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy = 0.75
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.tonemap_exposure = 1.05
	environment.fog_enabled = false
	environment.fog_light_color = Color(0.68, 0.76, 0.86)
	environment.fog_density = 0.00006
	environment.fog_aerial_perspective = 0.6
	environment.fog_sun_scatter = 0.15
	environment.fog_sky_affect = 0.0
	environment.glow_intensity = 0.3
	environment.glow_hdr_threshold = 1.1
	var we := WorldEnvironment.new()
	we.name = "Environment"
	we.environment = environment
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 180.0
	add_child(sun)


## The cumulus deck: two planes over the whole map, at its base and its top,
## between which clouds.gdshader ray-marches, all from one tiling noise
## texture that the ground shaders also read for the clouds' shadows.
func _build_clouds() -> void:
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = 1907
	noise.frequency = 0.008
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 5
	noise.fractal_gain = 0.5
	cloud_texture = NoiseTexture2D.new()
	cloud_texture.width = 512
	cloud_texture.height = 512
	cloud_texture.seamless = true
	cloud_texture.seamless_blend_skirt = 0.15
	cloud_texture.generate_mipmaps = true
	cloud_texture.noise = noise
	RenderingServer.global_shader_parameter_set(&"cloud_map", cloud_texture)
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(80000.0, 80000.0)
	var shader := load("res://shaders/clouds.gdshader") as Shader
	for top: bool in [false, true]:
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_parameter(&"deck_top", CLOUD_TOP)
		mat.set_shader_parameter(&"is_top", top)
		var mi := MeshInstance3D.new()
		mi.name = "CloudTop" if top else "CloudBase"
		mi.mesh = mesh
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position.y = CLOUD_TOP if top else CLOUD_BASE
		add_child(mi)
		_cloud_sheets.append(mi)
	_apply_cloud_globals()


## Forest clusters (x, z, radius, floor strength); the ground shader darkens
## under them and _scatter_trees plants them.
func _plan_forests() -> void:
	var list: Array[Vector4] = [
		Vector4(-900.0, -800.0, 380.0, 1.0), Vector4(-1100.0, -3000.0, 420.0, 1.0),
		Vector4(-1400.0, 1500.0, 350.0, 1.0), Vector4(-700.0, -5200.0, 400.0, 1.0),
		Vector4(1000.0, -300.0, 320.0, 1.0), Vector4(1300.0, -2300.0, 420.0, 1.0),
		Vector4(1000.0, 1600.0, 380.0, 1.0), Vector4(3800.0, -1200.0, 500.0, 1.0),
		Vector4(2500.0, 1500.0, 450.0, 1.0), Vector4(700.0, -8000.0, 500.0, 1.0),
		Vector4(-2600.0, -2400.0, 400.0, 1.0), Vector4(4200.0, -4800.0, 450.0, 1.0),
	]
	_forests = list


func _build_ground() -> void:
	# A thick slab rather than a plane: nothing tunnels through at 250 m/s.
	# The lake's basin is cut into it (Lake.build_ground).
	terrain.setup(_colliders, _phys, Lake.build_ground(_colliders, 80000.0), Lake.hole_rect())
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(80000.0, 80000.0)
	mesh.subdivide_width = 8
	mesh.subdivide_depth = 8
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/ground.gdshader") as Shader
	var arr := PackedVector4Array()
	for i: int in 16:
		arr.append(_forests[i] if i < _forests.size() else Vector4.ZERO)
	mat.set_shader_parameter(&"forests", arr)
	mat.set_shader_parameter(&"forest_count", _forests.size())
	var mi := MeshInstance3D.new()
	mi.name = "GroundMesh"
	mi.layers = 1 | RENDER_GROUND
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_runway() -> void:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(RUNWAY_WIDTH, RUNWAY_LENGTH)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/runway.gdshader") as Shader
	mat.set_shader_parameter(&"size_m", Vector2(RUNWAY_WIDTH, RUNWAY_LENGTH))
	var mi := MeshInstance3D.new()
	mi.name = "Runway"
	mi.layers = 1 | RENDER_GROUND
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = RUNWAY_START + Vector3(0.0, 0.03, 100.0 - RUNWAY_LENGTH * 0.5)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_lake() -> void:
	var b := WorldMeshBuilder.new()
	var radii := PackedFloat32Array()
	for k: int in 64:
		# The blob runs its angle the other way round (z = -sin a).
		radii.append(Lake.radius_scale(-TAU * float(k) / 64.0))
	# Elliptical lake: scale the unit blob (same shoreline as the basin). The
	# shader paints a sand rim over the outer 6 %, so the blob is drawn that
	# much wider and the sand meets the water where the basin's shore is.
	b.blob(Vector3.ZERO, radii, Color.WHITE)
	var mi := MeshInstance3D.new()
	mi.name = "Lake"
	mi.mesh = b.build()
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/world_water.gdshader") as Shader
	mi.material_override = mat
	mi.transform = Transform3D(Basis.IDENTITY.scaled(Vector3(Lake.RADII.x, 1.0, Lake.RADII.y) * 1.06),
			Lake.CENTER + Vector3(0.0, Lake.SURFACE_Y + 0.06, 0.0))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_ridge() -> void:
	# 14 hills west of x = -3300: one shared cone mesh in a MultiMesh, each with
	# a matching convex collider (the shader only ever pulls the surface inward).
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var cone := CylinderMesh.new()
	cone.top_radius = 0.06
	cone.bottom_radius = 1.0
	cone.height = 1.0
	cone.radial_segments = 24
	cone.rings = 10
	cone.cap_bottom = false
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/world_hill.gdshader") as Shader
	cone.material = mat
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = cone
	var count := 14
	mm.instance_count = count
	for i: int in count:
		var radius := rng.randf_range(480.0, 820.0)
		var height := rng.randf_range(280.0, 640.0)
		var cx := minf(-4400.0 + rng.randf_range(-350.0, 350.0), -3350.0 - radius)
		var center := Vector3(cx, 0.0, 2200.0 - float(i) * 620.0)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3(radius, height, radius)),
				center + Vector3(0.0, height * 0.5, 0.0)))
		var points := PackedVector3Array([Vector3(0.0, height, 0.0)])
		for k: int in 10:
			var a := TAU * float(k) / 10.0
			points.append(Vector3(cos(a) * radius, 0.0, sin(a) * radius))
			points.append(Vector3(cos(a) * radius, -20.0, sin(a) * radius))
		_colliders.hull("Hill%d" % i, center, points)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Hills"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)


func _tree_ok(x: float, z: float) -> bool:
	if absf(x) < 470.0 and z < 4000.0 and z > -9000.0:
		return false
	if x > 140.0 and x < 700.0 and z < 500.0 and z > -3300.0:
		return false
	if x > 850.0 and x < 3400.0 and z < -3750.0 and z > -6800.0:
		return false
	if x < -150.0 and x > -460.0 and z < -820.0 and z > -1020.0:
		return false
	return not Lake.contains(x, z, 60.0)


func _scatter_trees(trees: WorldTrees) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for f: Vector4 in _forests:
		for k: int in 380:
			var a := rng.randf() * TAU
			var r := f.z * sqrt(rng.randf()) * 0.95
			var x := f.x + cos(a) * r
			var z := f.y + sin(a) * r
			if not _tree_ok(x, z):
				continue
			var s := rng.randf_range(1.1, 1.8)
			if rng.randf() < 0.6:
				trees.add_conifer(Vector3(x, 0.0, z), s)
			else:
				trees.add_round(Vector3(x, 0.0, z), s)
