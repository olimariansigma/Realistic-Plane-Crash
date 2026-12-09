class_name Lake
extends RefCounted
## The lake west of the airfield: real water. One shoreline function is shared
## by the drawn surface, the basin cut into the ground collider and the
## hydrodynamics, so what looks like water is water everywhere.
##
## The basin: the ground slab has a rectangular hole around the lake, filled
## back up to the shore with convex sector pieces whose tops slope from the
## shoreline down to a flat bed at DEPTH. Each piece reaches 250 m down like
## the ground slab, so nothing tunnels through at crash speed. The solid
## under "a slope then flat ground" is convex, which is why one hull per
## sector works.

const CENTER := Vector3(-1800.0, 0.0, -300.0)
## Semi-axes (x, z) of the shoreline ellipse before the wobble.
const RADII := Vector2(560.0, 380.0)
## Water surface height (world Y) and depth of the flat bed below it.
const SURFACE_Y := 0.0
const DEPTH := 10.0
## The bank slopes down to the bed over this share of the radius.
const BANK := 0.18
## Sectors of the basin collider.
const SECTORS := 48
## Density of fresh water (kg/m^3).
const RHO := 1000.0


## Shoreline radius scale at polar angle `a` (radians, about the centre in the
## x-z plane): a deterministic wobble so the lake does not read as an ellipse.
static func radius_scale(a: float) -> float:
	return 1.0 + 0.12 * sin(a * 3.0 + 1.0) + 0.06 * sin(a * 5.0) + 0.02 * sin(a * 11.0 + 0.4)


## Normalised radius of (x, z): below 1 inside the shoreline.
static func shore_ratio(x: float, z: float) -> float:
	var dx := (x - CENTER.x) / RADII.x
	var dz := (z - CENTER.z) / RADII.y
	var r := sqrt(dx * dx + dz * dz)
	if r < 1.0e-4:
		return 0.0
	return r / radius_scale(atan2(dz, dx))


## True if (x, z) lies on the water, `margin` (m) of shore counted in.
static func contains(x: float, z: float, margin: float = 0.0) -> bool:
	var dx := absf(x - CENTER.x)
	var dz := absf(z - CENTER.z)
	if dx > RADII.x * 1.2 + margin or dz > RADII.y * 1.2 + margin:
		return false
	return shore_ratio(x, z) < 1.0 + margin / RADII.y


## Water depth (m) at (x, z): 0 on land, DEPTH over the flat bed.
static func depth_at(x: float, z: float) -> float:
	var r := shore_ratio(x, z)
	if r >= 1.0:
		return 0.0
	return DEPTH * clampf((1.0 - r) / BANK, 0.0, 1.0)


## A point on the shoreline (or a scaled copy of it) at polar angle `a`.
static func shore_point(a: float, scale: float, y: float) -> Vector3:
	var s := radius_scale(a) * scale
	return Vector3(CENTER.x + cos(a) * RADII.x * s, y, CENTER.z + sin(a) * RADII.y * s)


## The x/z rectangle cut out of the ground slabs around the lake.
static func hole_rect() -> Rect2:
	var hx := RADII.x * 1.25
	var hz := RADII.y * 1.25
	return Rect2(CENTER.x - hx, CENTER.z - hz, hx * 2.0, hz * 2.0)


## Builds the ground with the basin cut into it (replaces the plain slab);
## returns the four slabs around it (TerrainDamage cuts holes in them).
static func build_ground(colliders: WorldColliders, ground_size: float) -> Array:
	var half := ground_size * 0.5
	# Rectangle around the lake, clear of the widest wobble.
	var hx := RADII.x * 1.25
	var hz := RADII.y * 1.25
	var x0 := CENTER.x - hx
	var x1 := CENTER.x + hx
	var z0 := CENTER.z - hz
	var z1 := CENTER.z + hz
	var depth := 500.0
	var cy := -depth * 0.5
	# Four slabs around the hole: west and east full depth, north and south
	# between them.
	var slabs: Array = [
		colliders.box("Ground", Vector3((-half + x0) * 0.5, cy, 0.0), Vector3(x0 + half, depth, ground_size)),
		colliders.box("GroundE", Vector3((x1 + half) * 0.5, cy, 0.0), Vector3(half - x1, depth, ground_size)),
		colliders.box("GroundN", Vector3(CENTER.x, cy, (-half + z0) * 0.5), Vector3(x1 - x0, depth, z0 + half)),
		colliders.box("GroundS", Vector3(CENTER.x, cy, (z1 + half) * 0.5), Vector3(x1 - x0, depth, half - z1)),
	]
	var bottom := -250.0
	var bed := SURFACE_Y - DEPTH
	var inner := 1.0 - BANK
	# Flat bed: the inner shoreline polygon, from the bed down.
	var bed_pts := PackedVector3Array()
	for k: int in SECTORS:
		var a := TAU * float(k) / float(SECTORS)
		bed_pts.append(shore_point(a, inner, bed) - CENTER)
		bed_pts.append(shore_point(a, inner, bottom) - CENTER)
	colliders.hull("LakeBed", CENTER, bed_pts)
	# Bank and shore: one convex piece per sector from the bed edge up the
	# bank to the shoreline and out to the rectangle.
	for k: int in SECTORS:
		var a0 := TAU * float(k) / float(SECTORS)
		var a1 := TAU * float(k + 1) / float(SECTORS)
		var pts := PackedVector3Array()
		for a: float in [a0, a1]:
			for y: float in [bed, bottom]:
				pts.append(shore_point(a, inner, y) - CENTER)
			pts.append(shore_point(a, 1.0, SURFACE_Y) - CENTER)
			var edge := _rect_hit(a, hx, hz)
			pts.append(Vector3(edge.x, SURFACE_Y, edge.y))
			pts.append(Vector3(edge.x, bottom, edge.y))
		# A rectangle corner between the two rays belongs to this sector too.
		for corner: Vector2 in [Vector2(hx, hz), Vector2(-hx, hz), Vector2(-hx, -hz), Vector2(hx, -hz)]:
			var ca := atan2(corner.y / RADII.y, corner.x / RADII.x)
			if ca < 0.0:
				ca += TAU
			if ca > a0 and ca < a1:
				pts.append(Vector3(corner.x, SURFACE_Y, corner.y))
				pts.append(Vector3(corner.x, bottom, corner.y))
		colliders.hull("LakeBank%d" % k, CENTER, pts)
	return slabs


## Where the ray from the centre at polar angle `a` (in the ellipse's
## normalised frame, as shore_point uses) meets the rectangle +/-hx, +/-hz.

static func _rect_hit(a: float, hx: float, hz: float) -> Vector2:
	var d := Vector2(cos(a) * RADII.x, sin(a) * RADII.y).normalized()
	var tx := hx / maxf(absf(d.x), 1.0e-6)
	var tz := hz / maxf(absf(d.y), 1.0e-6)
	return d * minf(tx, tz)
