class_name WorldTrees
extends RefCounted
## Conifers and round trees, each type one MultiMesh with a vertex-coloured mesh.

var _con_xf: Array[Transform3D] = []
var _con_col: Array[Color] = []
var _rnd_xf: Array[Transform3D] = []
var _rnd_col: Array[Color] = []
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.seed = 31337


func add_conifer(p: Vector3, s: float) -> void:
	_con_xf.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s)), p))
	var t := _rng.randf_range(0.8, 1.2)
	_con_col.append(Color(t, t, t))


func add_round(p: Vector3, s: float) -> void:
	_rnd_xf.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s)), p))
	var t := _rng.randf_range(0.75, 1.25)
	_rnd_col.append(Color(t, t * _rng.randf_range(0.95, 1.1), t * 0.9))


## Foliage and bark colours of the two species; the shader reads UV2.x
## (`PART_FOLIAGE`, `PART_BARK`) to tell them apart.
const PART_FOLIAGE := 0
const PART_BARK := 1

## The shader every tree shares (wind strength is set from the weather).
var material: ShaderMaterial


## `damage` (optional) is told about every tree, so aircraft can fell them.
func build(parent: Node3D, damage: WorldDamage = null) -> void:
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/world_tree.gdshader") as Shader
	var mat := material
	var bark := Color(0.3, 0.21, 0.13)
	# Conifer: a trunk showing under five irregular tiers, dark and dense at
	# the bottom, lighter and thinner toward the top (9.0 m at unit scale).
	var con := WorldMeshBuilder.new()
	con.frustum(Vector3.ZERO, 0.34, 0.2, 2.4, 6, bark, PART_BARK, 0.0, true)
	var tiers := [
		[1.1, 2.75, 3.1, Color(0.09, 0.21, 0.1)],
		[2.6, 2.3, 3.0, Color(0.1, 0.23, 0.1)],
		[4.0, 1.85, 2.8, Color(0.12, 0.26, 0.11)],
		[5.4, 1.4, 2.5, Color(0.14, 0.29, 0.12)],
		[6.7, 0.9, 2.3, Color(0.17, 0.33, 0.14)],
	]
	for k: int in tiers.size():
		var t: Array = tiers[k]
		con.frustum(Vector3(0.0, t[0], 0.0), t[1], 0.0, t[2], 8, t[3], PART_FOLIAGE, 0.0, true,
				Color(-1.0, 0.0, 0.0), 0, float(k) * 0.55)
	# Broadleaf: root flare, a trunk, and a crown of lumpy overlapping masses,
	# each darker below.
	var rnd := WorldMeshBuilder.new()
	rnd.frustum(Vector3.ZERO, 0.55, 0.32, 0.7, 6, bark, PART_BARK, 0.0, true)
	rnd.frustum(Vector3(0.0, 0.7, 0.0), 0.32, 0.22, 2.4, 6, bark, PART_BARK, 0.0, true)
	var lows := Color(0.07, 0.17, 0.06)
	var highs := Color(0.17, 0.35, 0.1)
	_lumpy(rnd, Vector3(0.0, 4.5, 0.0), Vector3(2.9, 2.6, 2.9), lows, highs, 9, 4, 1)
	_lumpy(rnd, Vector3(1.6, 3.8, 0.7), Vector3(1.7, 1.45, 1.7), lows, highs.darkened(0.08), 7, 3, 2)
	_lumpy(rnd, Vector3(-1.5, 4.0, -1.0), Vector3(1.6, 1.4, 1.6), lows, highs.darkened(0.05), 7, 3, 3)
	_lumpy(rnd, Vector3(0.2, 5.6, -0.9), Vector3(1.5, 1.4, 1.5), lows.lightened(0.05), highs.lightened(0.06), 7, 3, 4)
	# Crown tops at unit scale: 9.0 m (conifer), 7.1 m (round tree).
	_commit(parent, "ConiferTrees", con.build(), mat, _con_xf, _con_col, damage, 9.0)
	_commit(parent, "RoundTrees", rnd.build(), mat, _rnd_xf, _rnd_col, damage, 7.1)


## Wind in the crowns: 0 calm .. 1 storm.
func set_wind(strength: float) -> void:
	if material != null:
		material.set_shader_parameter(&"wind_strength", clampf(strength, 0.0, 1.0))


## A lumpy ellipsoid mass (the upper part and a little below the equator) of
## radii `r` at `c`, whose bands grade from `low` to `high` colour: each grid
## point is pushed in or out by up to 18 % so no two crowns are round.
static func _lumpy(b: WorldMeshBuilder, c: Vector3, r: Vector3, low: Color, high: Color, lon: int, lat: int,
		seed: int) -> void:
	var e_min := -0.35
	var grid: Array = []
	for j: int in lat + 1:
		var e := lerpf(e_min, 0.5 * PI, float(j) / float(lat))
		var ring: Array = []
		for k: int in lon + 1:
			var a := TAU * float(k % lon) / float(lon)
			var n := Vector3(cos(a) * cos(e), sin(e), -sin(a) * cos(e))
			var jit := 1.0
			if j > 0 and j < lat:
				jit += (_hash(float(k % lon), float(j), float(seed)) - 0.5) * 0.36
			ring.append([c + Vector3(n.x * r.x, n.y * r.y, n.z * r.z) * jit, n])
		grid.append(ring)
	for j: int in lat:
		var col := low.lerp(high, (float(j) + 0.5) / float(lat))
		for k: int in lon:
			var p00: Array = grid[j][k]
			var p10: Array = grid[j][k + 1]
			var p11: Array = grid[j + 1][k + 1]
			var p01: Array = grid[j + 1][k]
			b.quad_smooth(p00[0], p10[0], p11[0], p01[0], p00[1], p10[1], p11[1], p01[1], col,
					Vector2(float(PART_FOLIAGE), 0.0), 1.0, 1.0, 0.0)


static func _hash(a: float, b: float, c: float) -> float:
	return fposmod(sin(a * 127.1 + b * 311.7 + c * 74.7) * 43758.5453, 1.0)


## Trees are batched per TILE-metre square so the distant ones are culled
## (the ground shader already darkens the forest floor there): drawing all
## ~6000 trees everywhere was the single largest cost in the scene.
const TILE := 1500.0
const DRAW_DISTANCE := 3200.0


func _commit(parent: Node3D, node_name: String, mesh: ArrayMesh, mat: Material, xf: Array[Transform3D],
		cols: Array[Color], damage: WorldDamage, top: float) -> void:
	mesh.surface_set_material(0, mat)
	var tiles := {}
	for i: int in xf.size():
		var key := Vector2i(floori(xf[i].origin.x / TILE), floori(xf[i].origin.z / TILE))
		if not tiles.has(key):
			tiles[key] = []
		(tiles[key] as Array).append(i)
	for key: Vector2i in tiles:
		var members: Array = tiles[key]
		var centre := Vector3((float(key.x) + 0.5) * TILE, 0.0, (float(key.y) + 0.5) * TILE)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mm.instance_count = members.size()
		for k: int in members.size():
			var i: int = members[k]
			var t := xf[i]
			t.origin -= centre
			mm.set_instance_transform(k, t)
			mm.set_instance_color(k, cols[i])
			if damage != null:
				var sc := xf[i].basis.y.length()
				damage.add_tree(mm, k, t, centre, top * sc, sc)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%d_%d" % [node_name, key.x, key.y]
		mmi.multimesh = mm
		mmi.position = centre
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# WorldDamage moves instances (falling trees, collapsing buildings) from
		# _process. Interpolated, the first such write left every other instance
		# with a zero transform and colour: the tile's trees vanished, the felled
		# ones turned black.
		mmi.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		mmi.visibility_range_end = DRAW_DISTANCE
		mmi.visibility_range_end_margin = 300.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		parent.add_child(mmi)
