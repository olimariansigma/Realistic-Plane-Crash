class_name GroundScars
extends Node3D
## Marks a crash leaves on the ground: furrows ploughed through soil, scrape
## streaks on concrete, impact craters and scorched earth.
##
## Drawn as flat quads lying just above the ground in one MultiMesh (one draw
## call), not as Decals: the Mobile renderer lets at most 8 decals touch one
## mesh, and the ground and the runway are one mesh each, so a decal trail
## vanished on phones. The quads' shader pulls them slightly toward the
## camera so they never z-fight the ground. The oldest mark is reused once
## the pool is full; a stretch of ground already marked is not marked again
## (the fuselage sections behind the nose slide down the same furrow).
## Textures are generated at start, nothing is loaded.

enum Kind { FURROW, SCRAPE, CRATER, SCORCH }

## Contacts slower than this (m/s) leave no new marks.
const MIN_SPEED := 4.0
## Segment length: a sliding contact lays a new mark every SEGMENT_TIME
## seconds of travel, between SEGMENT_MIN and SEGMENT_MAX metres.
const SEGMENT_TIME := 0.12
const SEGMENT_MIN := 2.0
const SEGMENT_MAX := 9.0
## Ground impact energy (J) that leaves a crater, and crater radius
## r = CRATER_K * cbrt(E / 1e5 J), between 1.5 and 16 m (a 2e8 J nose-in
## dive gives ~11 m, in line with the 20-30 m wide craters of real ones).
const CRATER_MIN_ENERGY := 3.0e5
const CRATER_K := 0.9
## Marks lie this high above the ground (the runway is at 0.03, the city
## ground at 0.04).
const LIFT := 0.07
const RECENT := 48

static var _atlas: Texture2D
static var _shader: Shader

var aircraft: Aircraft
## Marks laid so far.
var placed: int = 0
## Set by the CrashRecorder: records each mark for the replay.
var record: Callable

var _mm: MultiMesh
var _next: int = 0
## Last mark position per part (y < -1000: none yet).
var _last: PackedVector3Array = PackedVector3Array()
var _last_crater_tick: PackedInt32Array = PackedInt32Array()
var _ticks: int = 0
# Recently laid marks (centre, along-track unit vector, half length, half
# width), to skip ground that is already marked.
var _recent_c: PackedVector3Array = PackedVector3Array()
var _recent_a: PackedVector3Array = PackedVector3Array()
var _recent_size: PackedVector2Array = PackedVector2Array()
var _recent_next: int = 0


func setup(target: Aircraft, quality: int) -> void:
	aircraft = target
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if _atlas == null:
		_atlas = _build_atlas()
		_shader = load("res://shaders/ground_scar.gdshader") as Shader
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.orientation = PlaneMesh.FACE_Y
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mm.mesh = quad
	_mm.instance_count = [256, 512, 768][clampi(quality, 0, 2)]
	_mm.visible_instance_count = 0
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Scars"
	mmi.multimesh = _mm
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = _shader
	mat.set_shader_parameter(&"atlas", _atlas)
	mmi.material_override = mat
	if TerrainDamage.current != null:
		TerrainDamage.current.register_material(mat)
	# The marks can lie anywhere on the map: never frustum-cull the batch
	# by its (empty at start) bounds.
	mmi.custom_aabb = AABB(Vector3(-40000.0, -10.0, -40000.0), Vector3(80000.0, 20.0, 80000.0))
	add_child(mmi)
	_last.resize(aircraft.parts.size())
	_last.fill(Vector3(0.0, -1.0e4, 0.0))
	_last_crater_tick.resize(aircraft.parts.size())
	_last_crater_tick.fill(-1000)
	_recent_c.resize(RECENT)
	_recent_a.resize(RECENT)
	_recent_size.resize(RECENT)
	_recent_size.fill(Vector2.ZERO)
	aircraft.part_impacted.connect(_on_part_impacted)


## Removes every mark (the replay rebuilds the scene from the start).
func clear() -> void:
	_mm.visible_instance_count = 0
	_last.fill(Vector3(0.0, -1.0e4, 0.0))


## Lays a mark of `kind` centred at `center` on the ground, `width` across and
## `length` along `along` (horizontal direction).
func mark(kind: Kind, center: Vector3, along: Vector3, width: float, length: float, strength: float = 1.0) -> void:
	if _mm == null:
		return
	var index := _next
	_next = (_next + 1) % _mm.instance_count
	along.y = 0.0
	along = along.normalized() if along.length_squared() > 1.0e-4 else Vector3.FORWARD
	var right := Vector3.UP.cross(along).normalized()
	var xf := Transform3D(Basis(right * width, Vector3.UP, along * length),
			Vector3(center.x, LIFT + 0.002 * float(index % 8), center.z))
	var data := Color(float(kind), clampf(strength, 0.2, 1.0), 0.0, 0.0)
	_show(true, index, xf, data)
	placed += 1
	_recent_c[_recent_next] = center
	_recent_a[_recent_next] = along
	_recent_size[_recent_next] = Vector2(length * 0.5, width * 0.5)
	_recent_next = (_recent_next + 1) % RECENT
	if record.is_valid():
		record.call(_show.bind(index, xf, data))


## Call arguments come before bound ones: `instant` (from the recorder) first.
func _show(_instant: bool, index: int, xf: Transform3D, data: Color) -> void:
	_mm.set_instance_transform(index, xf)
	_mm.set_instance_custom_data(index, data)
	_mm.visible_instance_count = maxi(_mm.visible_instance_count, index + 1)


## True if `p` lies on a mark laid recently (inside its middle 70 %).
func _covered(p: Vector3) -> bool:
	for k: int in RECENT:
		var size := _recent_size[k]
		if size.x <= 0.0:
			continue
		var d := p - _recent_c[k]
		d.y = 0.0
		var a := _recent_a[k]
		var along := d.dot(a)
		var lat := d.x * a.z - d.z * a.x
		if absf(along) < size.x and absf(lat) < size.y * 0.7:
			return true
	return false


func _physics_process(_dt: float) -> void:
	# Nothing new during the replay (the aircraft is switched off then).
	if aircraft == null or aircraft.resting or not aircraft.can_process():
		return
	_ticks += 1
	if _ticks % 3 != 0:
		return
	for i: int in aircraft.parts.size():
		var part := aircraft.parts[i]
		if part.ground_load <= 0.0 or part.sleeping or part.contact_count == 0 \
				or (part.def.kind == PartDef.Kind.GEAR and part.joint != null):
			_last[i].y = -1.0e4
			continue
		var at := part.ground_point
		if at.y > 1.5 or aircraft.hydro.wet[i] > 0.0:
			_last[i].y = -1.0e4
			continue
		var v := part.velocity_at(at)
		v.y = 0.0
		var speed := v.length()
		if speed < MIN_SPEED:
			_last[i].y = -1.0e4
			continue
		var last := _last[i]
		if last.y < -1000.0:
			_last[i] = at
			continue
		var step := Vector3(at.x - last.x, 0.0, at.z - last.z)
		var dist := step.length()
		if dist < clampf(speed * SEGMENT_TIME, SEGMENT_MIN, SEGMENT_MAX):
			continue
		_last[i] = at
		var mid := (last + at) * 0.5
		if dist > 40.0 or _covered(mid):
			continue
		var size := part.hull_aabb.size
		var width := clampf(minf(size.x, size.z) * 0.7, 0.7, 4.5)
		var soft := World.is_soft(at)
		# Heavier contact, darker furrow.
		var load := part.ground_load / maxf(part.mass * 9.81 / 60.0, 1.0)
		mark(Kind.FURROW if soft else Kind.SCRAPE, mid, step, width, dist + width * 0.6, 0.55 + load * 0.25)


func _on_part_impacted(part: AircraftPart, world_pos: Vector3, _impulse: Vector3, energy: float) -> void:
	if energy < CRATER_MIN_ENERGY or world_pos.y > 3.0 or part.ground_load <= 0.0 or not aircraft.can_process():
		return
	if aircraft.hydro.wet[part.index] > 0.0 or Lake.depth_at(world_pos.x, world_pos.z) > 0.0:
		return
	if _ticks - _last_crater_tick[part.index] < 30:
		return
	_last_crater_tick[part.index] = _ticks
	var r := clampf(CRATER_K * pow(energy / 1.0e5, 1.0 / 3.0), 1.5, 16.0)
	var v := part.lin_vel
	# A shallow hit throws its crater forward into an oval.
	var stretch := 1.0 + clampf(Vector2(v.x, v.z).length() / maxf(absf(v.y) * 3.0, 1.0), 0.0, 0.8)
	if TerrainDamage.current != null:
		TerrainDamage.current.crater(world_pos, energy, v)
	if World.is_soft(world_pos):
		mark(Kind.CRATER, world_pos, v, r * 2.0, r * 2.0 * stretch)
	else:
		# Concrete does not crater: a blackened, chipped patch.
		mark(Kind.SCORCH, world_pos, v, r * 1.2, r * 1.2 * stretch, 0.8)


## Scorched ground under a fire burning at `pos`, `radius` metres.
func scorch(pos: Vector3, radius: float) -> void:
	if Lake.depth_at(pos.x, pos.z) > 0.0 or pos.y > 3.0:
		return
	var a := float(placed) * 2.399
	mark(Kind.SCORCH, pos, Vector3(cos(a), 0.0, sin(a)), radius * 2.0, radius * 2.0)


## The four mark textures in one 256 px atlas (2 x 2 tiles, Kind order).
static func _build_atlas() -> Texture2D:
	var atlas := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	var tiles: Array[Image] = [_furrow_texture(), _scrape_texture(), _crater_texture(), _scorch_texture()]
	for k: int in 4:
		var img := tiles[k]
		img.resize(128, 128, Image.INTERPOLATE_BILINEAR)
		atlas.blit_rect(img, Rect2i(0, 0, 128, 128), Vector2i((k % 2) * 128, (k / 2) * 128))
	atlas.generate_mipmaps()
	return ImageTexture.create_from_image(atlas)


# --- Procedural textures -------------------------------------------------------

static func _noise(seed_value: int, frequency: float) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_value
	n.frequency = frequency
	n.fractal_octaves = 3
	return n


## Soil furrow: dark churned earth down the middle, turned-up lighter soil
## along both lips, ragged edges. U across, V along the slide.
static func _furrow_texture() -> Image:
	var w := 64
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var n := _noise(11, 0.09)
	var dark := Color(0.16, 0.11, 0.07)
	var lip := Color(0.42, 0.33, 0.22)
	for y: int in h:
		for x: int in w:
			var u := (float(x) + 0.5) / float(w) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(h)
			var nv := n.get_noise_2d(float(x) * 0.6, float(y))
			var edge := 0.82 + nv * 0.18
			var au := absf(u)
			var a := 1.0 - smoothstep(edge - 0.12, edge, au)
			a *= smoothstep(0.0, 0.12, v) * smoothstep(1.0, 0.88, v)
			var streak := 0.5 + 0.5 * sin(u * 23.0 + nv * 4.0)
			var c := dark.lerp(lip, smoothstep(0.45, 0.8, au)).lightened(streak * 0.08 + nv * 0.06)
			img.set_pixel(x, y, Color(c.r, c.g, c.b, a * 0.95))
	return img


## Scrape on concrete: fine dark grey-black streaks along the slide.
static func _scrape_texture() -> Image:
	var w := 64
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var n := _noise(23, 0.35)
	for y: int in h:
		for x: int in w:
			var u := (float(x) + 0.5) / float(w) * 2.0 - 1.0
			var v := (float(y) + 0.5) / float(h)
			var line := absf(n.get_noise_2d(float(x) * 1.4, float(y) * 0.05))
			var a := smoothstep(0.05, 0.35, line) * (1.0 - smoothstep(0.7, 1.0, absf(u)))
			a *= smoothstep(0.0, 0.1, v) * smoothstep(1.0, 0.9, v)
			var g := 0.06 + line * 0.12
			img.set_pixel(x, y, Color(g, g, g * 1.05, a * 0.75))
	return img


## Impact crater: dark hole, a ring of thrown-out soil, scattered clods.
static func _crater_texture() -> Image:
	var s := 128
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	var n := _noise(37, 0.06)
	var hole := Color(0.1, 0.07, 0.05)
	var ejecta := Color(0.45, 0.36, 0.25)
	for y: int in s:
		for x: int in s:
			var p := Vector2((float(x) + 0.5) / float(s) * 2.0 - 1.0, (float(y) + 0.5) / float(s) * 2.0 - 1.0)
			var nv := n.get_noise_2d(float(x), float(y))
			var r := p.length() * (1.0 + nv * 0.25)
			var c := hole.lerp(ejecta, smoothstep(0.25, 0.55, r))
			var a := 1.0 - smoothstep(0.55, 0.95, r)
			# Clods beyond the rim.
			var clod := smoothstep(0.35, 0.6, n.get_noise_2d(float(x) * 3.0, float(y) * 3.0))
			a = maxf(a, clod * (1.0 - smoothstep(0.6, 1.0, r)))
			c = c.darkened(clampf(0.3 - r * 0.3, 0.0, 0.3))
			img.set_pixel(x, y, Color(c.r, c.g, c.b, a))
	return img


## Scorch: soot black at the centre fading out in ragged tongues.
static func _scorch_texture() -> Image:
	var s := 128
	var img := Image.create(s, s, false, Image.FORMAT_RGBA8)
	var n := _noise(41, 0.05)
	for y: int in s:
		for x: int in s:
			var p := Vector2((float(x) + 0.5) / float(s) * 2.0 - 1.0, (float(y) + 0.5) / float(s) * 2.0 - 1.0)
			var nv := n.get_noise_2d(float(x), float(y))
			var r := p.length() * (1.0 + nv * 0.45)
			var a := 1.0 - smoothstep(0.3, 0.95, r)
			var g := 0.03 + smoothstep(0.2, 0.9, r) * 0.08
			img.set_pixel(x, y, Color(g, g * 0.95, g * 0.9, a * 0.9))
	return img
