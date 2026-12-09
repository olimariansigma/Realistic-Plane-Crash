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


## `damage` (optional) is told about every tree, so aircraft can fell them.
func build(parent: Node3D, damage: WorldDamage = null) -> void:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	var con := WorldMeshBuilder.new()
	var trunk := Color(0.28, 0.2, 0.12)
	con.frustum(Vector3(0.0, 1.2, 0.0), 2.6, 0.0, 4.2, 6, Color(0.12, 0.27, 0.13), 0, 0.0)
	con.frustum(Vector3(0.0, 3.6, 0.0), 2.0, 0.0, 3.6, 6, Color(0.14, 0.3, 0.14), 0, 0.0)
	con.frustum(Vector3(0.0, 5.8, 0.0), 1.3, 0.0, 3.2, 6, Color(0.16, 0.32, 0.15), 0, 0.0)
	var rnd := WorldMeshBuilder.new()
	rnd.frustum(Vector3.ZERO, 0.3, 0.25, 2.8, 5, trunk, 0, 0.0)
	rnd.dome(Vector3(0.0, 4.2, 0.0), 2.9, Color(0.14, 0.3, 0.1), 6, 2)
	# Crown tops at unit scale: 9.0 m (conifer), 7.1 m (round tree).
	_commit(parent, "ConiferTrees", con.build(), mat, _con_xf, _con_col, damage, 9.0)
	_commit(parent, "RoundTrees", rnd.build(), mat, _rnd_xf, _rnd_col, damage, 7.1)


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
