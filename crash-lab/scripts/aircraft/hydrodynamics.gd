class_name Hydrodynamics
extends RefCounted
## Water loads on the airframe: buoyancy, hydrodynamic drag, slamming and
## flooding, for every part that is in the lake.
##
## Each part is cut into samples when the aircraft is built:
##   - bodies of revolution (fuselage sections, nacelles, canopy) into slices
##     about 2.5 m long, each a cylinder of the local radius;
##   - lifting panels (wings, tails, fin) into a few flat-plate strips;
##   - a gear leg into its wheel truck.
## Every tick, a sample's submerged share follows from its depth (a circle
## segment for slices, a linear ramp over the panel's vertical extent), and
## the water's force is applied at the sample through AircraftPart.push_force,
## so the structure monitor sees it as a known applied load and joints fail
## from water loads exactly as they do from air loads:
##   buoyancy   rho g V_sub (1 - flood), upward, at the submerged centroid;
##   cross-flow 0.5 rho Cd L D |v_c| v_c, D the submerged width seen by the
##              flow (waterline width going down, wetted depth going sideways);
##   axial      skin friction on the wetted surface, wave and spray drag on a
##              section piercing the surface, plus pressure on the nose cap,
##              an engine intake, or the open end of a broken section;
##   plates     0.5 rho Cn S |v_n| v_n on the panel normal, friction along it.
## Water is 816 times denser than air at sea level, so these forces are stiff.
## Every drag impulse is capped at a share of the sample's own momentum
## (CLAMP): it can stop the sample, never throw it backwards (see "Never feed
## a light body's own velocity into a stiff force" in CLAUDE.md).
##
## Slamming: what the water takes out of the aircraft is mostly spent
## accelerating water, but part of it crushes the skin that hits it. The share
## SLAM_SHARE of the dissipated energy, ramped in between SLAM_SPEED and twice
## that normal entry speed, is added to the part's crush energy, which drives
## dents, skin tearing and fragmentation like a ground impact. Measured: a
## 70 m/s ditching at 8 deg of pitch leaves ~50-150 J/kg in the aft sections;
## a 150 m/s dive into the lake well over 900 J/kg (everything torn apart).
##
## Flooding: a fuselage or wing part fills through what is open below the
## waterline: a slow leak through doors and valves, fast through torn skin,
## and faster still through a broken section end. Flooded volume no longer
## floats. A ditched but intact airliner floats for hours, as on the real
## ones; a broken-up one sinks section by section in a minute or two.

const RHO := Lake.RHO
const GRAVITY := 9.80665
const CD_CROSS := 1.0
const CF_SKIN := 0.004
## A nose cap is streamlined at ditching speeds; hitting water much faster,
## the radome and nose structure collapse into a blunt face.
const CD_NOSE := 0.25
const CD_NOSE_CRUSHED := 0.9
const NOSE_CRUSH_SPEED := Vector2(30.0, 80.0)
## Pressure on a panel's leading or trailing edge, on its thickness.
const CD_EDGE := 0.6
const CD_INTAKE := 1.0
const CD_OPEN_END := 0.8
const CN_PLATE := 1.2
## Wave-making and spray resistance of a hull section breaking the surface,
## on its submerged cross-section: what makes a fuselage, which is no planing
## hull, stop in a few hundred metres instead of skimming on.
const C_WAVE := 0.05
const CLAMP := 0.5
const SLAM_SPEED := 9.0
const SLAM_SHARE := 0.1
## Flood rates (share of the part's volume per second, at full immersion).
const FLOOD_LEAK := 0.004
const FLOOD_HOLE := 0.25
const FLOOD_BREAK := 0.06
## Air trapped in the crown and the tanks once the rest has flooded.
const FLOOD_MAX := 0.93
## Nacelles are open ducts around a dense core: they hardly float.
const ENGINE_FLOOD := 0.85
## Seconds between slam events raised for one part.
const SLAM_EVENT_TIME := 0.1

enum Kind { SLICE, PLATE, WHEEL }

var aircraft: Aircraft

## Per part: share of its volume under water this tick, flood level 0..1,
## submerged volume (m^3), and slam energy waiting to become an event.
var wet: PackedFloat32Array
var flood: PackedFloat32Array
var submerged: PackedFloat32Array
var volume: PackedFloat32Array
## True once any non-gear part has touched the water.
var ditched: bool = false
## Total buoyant force now (N), for telemetry and tests.
var buoyancy_total: float = 0.0

# Per part.
var _first: PackedInt32Array
var _count: PackedInt32Array
var _bound: PackedFloat32Array
var _slam_energy: PackedFloat32Array
var _slam_pos: PackedVector3Array
var _slam_dir: PackedVector3Array
var _slam_speed: PackedFloat32Array
var _slam_wait: PackedFloat32Array
var _floods: PackedByteArray
# Per sample (part-local frame).
var _part: PackedInt32Array
var _kind: PackedByteArray
var _pos: PackedVector3Array
## Slice axis (front to back) or plate normal.
var _axis: PackedVector3Array
## Plate chord direction (unused for slices).
var _chord: PackedVector3Array
## Slice half-width and half-height; plate chord and thickness; wheel radius.
var _a: PackedFloat32Array
var _b: PackedFloat32Array
## Slice length or plate area (m^2) or wheel frontal area.
var _len: PackedFloat32Array
var _vol: PackedFloat32Array
## Axial pressure area always active (nose cap, intake), and the frontal
## area that opens up if the part breaks away.
var _end_area: PackedFloat32Array
var _open_area: PackedFloat32Array
var _end_cd: PackedFloat32Array


func setup(target: Aircraft) -> void:
	aircraft = target
	var n := aircraft.parts.size()
	_first.resize(n)
	_count.resize(n)
	_bound.resize(n)
	wet.resize(n)
	wet.fill(0.0)
	flood.resize(n)
	flood.fill(0.0)
	submerged.resize(n)
	submerged.fill(0.0)
	volume.resize(n)
	volume.fill(0.0)
	_slam_energy.resize(n)
	_slam_energy.fill(0.0)
	_slam_pos.resize(n)
	_slam_dir.resize(n)
	_slam_speed.resize(n)
	_slam_wait.resize(n)
	_slam_wait.fill(0.0)
	_floods.resize(n)
	_floods.fill(0)
	for i: int in n:
		var part := aircraft.parts[i]
		_first[i] = _part.size()
		var d := part.def
		match d.kind:
			PartDef.Kind.FUSELAGE, PartDef.Kind.ENGINE, PartDef.Kind.CANOPY:
				_add_body(i, d)
			PartDef.Kind.WING, PartDef.Kind.STABILIZER, PartDef.Kind.FIN:
				_add_panel(i, d)
			PartDef.Kind.GEAR:
				_add_wheel(i, d)
		_count[i] = _part.size() - _first[i]
		var bound := 0.0
		for s: int in range(_first[i], _first[i] + _count[i]):
			bound = maxf(bound, _pos[s].length() + maxf(_a[s], _b[s]) + 0.5 * _len[s])
			volume[i] += _vol[s]
		_bound[i] = bound
		if d.kind == PartDef.Kind.ENGINE:
			flood[i] = ENGINE_FLOOD
		elif d.kind == PartDef.Kind.FUSELAGE or d.kind == PartDef.Kind.WING:
			_floods[i] = 1


## Applies this tick's water forces. `direct` bypasses the push_* books (the
## wreck at rest: the structure monitor is off and must not inherit them).
func apply(dt: float, direct: bool = false) -> void:
	buoyancy_total = 0.0
	var parts := aircraft.parts
	for i: int in parts.size():
		var part := parts[i]
		wet[i] = 0.0
		submerged[i] = 0.0
		if _count[i] == 0:
			continue
		# A stowed leg's body stays at the extended position below the belly
		# (it has no collider): it is inside the wheel well, not in the water.
		if part.def.kind == PartDef.Kind.GEAR and part.joint != null and aircraft.gear_ratio < 0.5:
			continue
		if direct:
			# At rest the aircraft no longer refreshes its cached part state.
			part.begin_tick()
		var o := part.xf.origin
		if o.y - _bound[i] > Lake.SURFACE_Y or not Lake.contains(o.x, o.z, _bound[i]):
			continue
		_apply_part(i, part, dt, direct)
		if submerged[i] > 0.0 and _floods[i] == 1:
			_flood(i, part, dt)
		if _slam_wait[i] > 0.0:
			_slam_wait[i] -= dt


func _apply_part(i: int, part: AircraftPart, dt: float, direct: bool) -> void:
	var basis := part.xf.basis
	var origin := part.xf.origin
	var keep := 1.0 - flood[i]
	var open := part.assembly_root != 0
	var m_share := part.mass / float(_count[i])
	var inv_dt := 1.0 / dt
	var sub_vol := 0.0
	for s: int in range(_first[i], _first[i] + _count[i]):
		var pos := origin + basis * _pos[s]
		var depth := Lake.SURFACE_Y - pos.y
		var kind := _kind[s]
		var v := part.velocity_at(pos)
		var frac := 0.0
		var force := Vector3.ZERO
		var lift_pos := pos
		var normal_speed := 0.0
		if kind == Kind.SLICE:
			var rh := _b[s]
			if depth < -rh:
				continue
			var x := clampf(depth / rh, -1.0, 1.0)
			frac = (acos(-x) + x * sqrt(1.0 - x * x)) / PI
			var rw := _a[s]
			# Submerged width a vertical flow sees, and depth a sideways one sees.
			var width := 2.0 * rw * (1.0 if x >= 0.0 else sqrt(1.0 - x * x))
			var height := rh * (1.0 + x)
			var axis := basis * _axis[s]
			var va := axis * v.dot(axis)
			var vc := v - va
			var c_len := vc.length()
			if c_len > 1.0e-3:
				var vert := vc.y * vc.y / (c_len * c_len)
				var span := width * vert + height * (1.0 - vert)
				force -= vc * (0.5 * RHO * CD_CROSS * _len[s] * span * c_len)
				normal_speed = c_len
			var a_len := absf(v.dot(axis))
			if a_len > 1.0e-3:
				var perim := PI * (rw + rh) * frac
				var area := CF_SKIN * perim * _len[s]
				var cd := _end_cd[s]
				if cd == CD_NOSE:
					cd = lerpf(CD_NOSE, CD_NOSE_CRUSHED, smoothstep(NOSE_CRUSH_SPEED.x, NOSE_CRUSH_SPEED.y, a_len))
				var press := _end_area[s] * cd
				if open:
					press += _open_area[s] * CD_OPEN_END
				area += press * frac
				if frac < 0.98:
					area += C_WAVE * PI * rw * rh * frac
				force -= va * (0.5 * RHO * area * a_len)
				if press > 0.0:
					normal_speed = maxf(normal_speed, a_len)
			# The submerged segment's centroid sits below the slice centre.
			lift_pos = pos + Vector3(0.0, -rh * (1.0 - frac) * 0.6, 0.0)
		elif kind == Kind.PLATE:
			var n := basis * _axis[s]
			var c := basis * _chord[s]
			var e := 0.5 * (_b[s] * absf(n.y) + _a[s] * absf(c.y)) + 0.05
			if depth < -e:
				continue
			frac = clampf((depth + e) / (2.0 * e), 0.0, 1.0)
			var area := _len[s] * frac
			var vn := v.dot(n)
			var vt := v - n * vn
			force -= n * (0.5 * RHO * CN_PLATE * area * absf(vn) * vn)
			force -= vt * (0.5 * RHO * 2.0 * CF_SKIN * area * vt.length())
			# Edge-on, the panel's thickness meets the water head-on.
			var vc := v.dot(c)
			var edge := _b[s] * (_len[s] / maxf(_a[s], 0.1)) * frac
			force -= c * (0.5 * RHO * CD_EDGE * edge * absf(vc) * vc)
			normal_speed = maxf(absf(vn), absf(vc) * 0.5)
		else:
			var r := _a[s]
			if depth < -r:
				continue
			frac = clampf((depth + r) / (2.0 * r), 0.0, 1.0)
			force -= v * (0.5 * RHO * _len[s] * frac * v.length())
		# A drag impulse may stop the sample but never reverse it.
		var speed := v.length()
		var cap := CLAMP * m_share * speed * inv_dt
		var f_len := force.length()
		if f_len > cap and f_len > 0.0:
			force *= cap / f_len
		# Energy the water takes out this tick; part of it crushes structure.
		var power := -force.dot(v)
		if normal_speed > SLAM_SPEED and power > 0.0 and kind != Kind.WHEEL:
			var e_slam := power * dt * SLAM_SHARE * smoothstep(SLAM_SPEED, SLAM_SPEED * 2.0, normal_speed)
			_slam_energy[i] += e_slam
			if normal_speed > _slam_speed[i] or _slam_energy[i] <= e_slam:
				_slam_pos[i] = pos
				_slam_dir[i] = -v.normalized()
				_slam_speed[i] = normal_speed
		var buoy := RHO * GRAVITY * _vol[s] * frac
		sub_vol += _vol[s] * frac
		var up := Vector3(0.0, buoy * keep, 0.0)
		buoyancy_total += up.y
		if direct:
			part.apply_force(force, pos - origin)
			part.apply_force(up, lift_pos - origin)
		else:
			part.push_force(force, pos)
			part.push_force(up, lift_pos)
	submerged[i] = sub_vol
	wet[i] = sub_vol / maxf(volume[i], 1.0e-3)
	if wet[i] > 0.0 and part.def.kind != PartDef.Kind.GEAR:
		ditched = true


## Fills a part through what is open under water: leaks, torn skin, a broken end.
func _flood(i: int, part: AircraftPart, dt: float) -> void:
	var rate := FLOOD_LEAK + FLOOD_HOLE * (1.0 - part.skin_fraction)
	if part.joint == null or (part.parent_index >= 0 and aircraft.structure.cracked[i] == 1):
		rate += FLOOD_BREAK
	# Torn-off children leave their attachment open too.
	for k: int in range(i + 1, aircraft.parts.size()):
		var child := aircraft.parts[k]
		if child.parent_index == i and child.joint == null:
			rate += FLOOD_BREAK
			break
	flood[i] = minf(flood[i] + rate * minf(wet[i] * 2.0, 1.0) * dt, FLOOD_MAX)


## Takes the slam energy part `i` has gathered, if enough time has passed since
## the last event: returns (energy, speed) and fills `out_pos` / `out_dir`
## (world), or Vector2.ZERO when there is nothing to report.
func take_slam(i: int, out: Array) -> Vector2:
	if _slam_energy[i] <= 0.0 or _slam_wait[i] > 0.0:
		return Vector2.ZERO
	var e := _slam_energy[i]
	var speed := _slam_speed[i]
	_slam_energy[i] = 0.0
	_slam_speed[i] = 0.0
	_slam_wait[i] = SLAM_EVENT_TIME
	out[0] = _slam_pos[i]
	out[1] = _slam_dir[i]
	return Vector2(e, speed)


## Seconds until the assembly rooted at `root` has flooded so far that it no
## longer floats, at the current flood rates (INF if it never will, 0 if it
## is already going down).
## True while part `i` is in the water and still filling: it must not sleep,
## or it would hang in the water instead of settling or going down.
func settling(i: int) -> bool:
	return wet[i] > 0.0 and _floods[i] == 1 and flood[i] < FLOOD_MAX


func time_to_sink(root: int) -> float:
	var mass := 0.0
	var lift := 0.0
	var loss_rate := 0.0
	for i: int in aircraft.parts.size():
		var part := aircraft.parts[i]
		if part.assembly_root != root:
			continue
		mass += part.mass
		lift += RHO * volume[i] * (1.0 - flood[i])
		if _floods[i] == 1 and flood[i] < FLOOD_MAX:
			var rate := FLOOD_LEAK + FLOOD_HOLE * (1.0 - part.skin_fraction)
			if part.joint == null:
				rate += FLOOD_BREAK
			loss_rate += RHO * volume[i] * rate * maxf(minf(wet[i] * 2.0, 1.0), 0.2)
	if lift <= mass:
		return 0.0
	if loss_rate <= 1.0e-6:
		return INF
	return (lift - mass) / loss_rate


func _add_sample(part_i: int, kind: Kind, pos: Vector3, axis: Vector3, chord: Vector3, a: float, b: float,
		length: float, vol: float, end_area: float, open_area: float, end_cd: float) -> void:
	_part.append(part_i)
	_kind.append(kind)
	_pos.append(pos)
	_axis.append(axis)
	_chord.append(chord)
	_a.append(a)
	_b.append(b)
	_len.append(length)
	_vol.append(vol)
	_end_area.append(end_area)
	_open_area.append(open_area)
	_end_cd.append(end_cd)


## Slices along a body of revolution, following its nose and tail caps.
func _add_body(i: int, d: PartDef) -> void:
	var length := d.p0.distance_to(d.p1)
	if length < 0.05:
		return
	var axis := (d.p1 - d.p0) / length
	var n := clampi(ceili(length / 2.5), 1, 8)
	var step := length / float(n)
	var nose := d.shape_a if d.kind != PartDef.Kind.CANOPY else 0.0
	var tail := d.shape_b if d.kind != PartDef.Kind.CANOPY else 0.0
	for k: int in n:
		var s := (float(k) + 0.5) * step
		var r := lerpf(d.r0, d.r1, s / length)
		var scale := 1.0
		var lift := 0.0
		if nose > 0.0 and s < nose:
			scale = maxf(sqrt(s / nose), 0.2)
			lift = -d.nose_droop * r * (1.0 - scale)
		elif tail > 0.0 and s > length - tail:
			var u := (s - (length - tail)) / tail
			scale = lerpf(1.0, d.tail_ratio, u)
			lift = r * (1.0 - scale) * d.tail_upsweep
		var rw := r * scale * d.squash.x
		var rh := r * scale * d.squash.y
		if d.kind == PartDef.Kind.CANOPY:
			rw = d.r0
			rh = d.r1 * 0.5
		var pos := d.p0 + axis * s + Vector3(0.0, lift, 0.0) - d.com
		var vol := PI * rw * rh * step
		var end_area := 0.0
		var end_cd := 0.0
		var open_area := 0.0
		if k == 0:
			if d.kind == PartDef.Kind.ENGINE:
				end_area = PI * d.r0 * d.r0
				end_cd = CD_INTAKE
			elif nose > 0.0:
				end_area = PI * rw * rh
				end_cd = CD_NOSE
			else:
				open_area = PI * rw * rh
		elif k == n - 1 and tail <= 0.0:
			open_area = PI * rw * rh
		_add_sample(i, Kind.SLICE, pos, axis, Vector3.ZERO, rw, rh, step, vol, end_area, open_area, end_cd)


## Flat-plate strips along a lifting panel (p0 root, p1 tip quarter-chord).
func _add_panel(i: int, d: PartDef) -> void:
	var span := d.p0.distance_to(d.p1)
	if span < 0.05:
		return
	var span_dir := (d.p1 - d.p0) / span
	var chord_dir := Vector3(0.0, 0.0, 1.0)
	chord_dir = (chord_dir - span_dir * chord_dir.dot(span_dir)).normalized()
	var normal := chord_dir.cross(span_dir).normalized()
	var n := clampi(ceili(span / 4.0), 1, 4)
	var step := span / float(n)
	for k: int in n:
		var t := (float(k) + 0.5) / float(n)
		var c := lerpf(d.r0, d.r1, t)
		var th := maxf(d.shape_a, 0.04) * c
		var pos := d.p0.lerp(d.p1, t) + chord_dir * (0.25 * c) - d.com
		var area := c * step
		# Box between the spars: about two thirds of chord times thickness.
		var vol := 0.68 * c * th * step
		_add_sample(i, Kind.PLATE, pos, normal, chord_dir, c, th, area, vol, 0.0, 0.0, 0.0)


## A gear leg's wheel truck: drag only, it hardly floats.
func _add_wheel(i: int, d: PartDef) -> void:
	var wheels := maxf(d.shape_a, 1.0)
	var r := d.r0
	var frontal := 2.0 * r * 0.6 * r * wheels
	_add_sample(i, Kind.WHEEL, d.p1 - d.com, Vector3.UP, Vector3.ZERO, r, r, frontal, 0.0, 0.0, 0.0, 0.0)
