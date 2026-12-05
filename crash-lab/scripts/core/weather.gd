class_name Weather
extends RefCounted
## The air mass the aircraft flies through: a mean wind, gusts and
## turbulence. Every aerodynamic force (lift, drag, windmilling engines) is
## computed from the airspeed, the aircraft's velocity minus the wind here;
## the gear, the ground and the water see the ground speed.
##
## Mean wind follows the neutral atmospheric boundary layer's power law,
## V(h) = V10 (h / 10 m)^(1/7), up to 600 m, so a crosswind that is 15 m/s at
## the wingtips aloft is weaker over the runway and a descending aircraft
## meets wind shear. Gusts are a slow swell on the mean (periods of 6-30 s).
##
## Turbulence is a frozen field carried along with the wind (Taylor's
## hypothesis): three octaves of plane waves per axis, wavelengths 220, 70 and
## 24 m, with fixed random directions and phases. Spatial coherence matters:
## the left and right wingtips of a big aircraft meet different gusts, which is
## what rolls it. The standard deviation per component is `sigma`, the
## vertical one damped near the ground where the eddies cannot reach down,
## and the whole field fades above the mixing layer (1-3 km).
## Not modelled: thermals, rotor off the ridge, microbursts.

const PRESET_NAMES: Array[String] = ["Calm", "Light", "Moderate", "Strong", "Storm"]
## Mean wind at 10 m (m/s) and turbulence sigma (m/s) by preset.
const PRESET_SPEED: Array[float] = [0.0, 4.0, 9.0, 15.0, 22.0]
const PRESET_SIGMA: Array[float] = [0.0, 0.5, 1.3, 2.4, 4.0]
## Gust swell, as a share of the mean wind.
const PRESET_GUST: Array[float] = [0.0, 0.1, 0.2, 0.3, 0.4]
const DIRECTION_NAMES: Array[String] = ["Headwind", "From left", "From right", "Tailwind", "Random"]
const BOUNDARY_TOP := 600.0
const SHEAR_EXPONENT := 1.0 / 7.0
const WAVELENGTHS: Array[float] = [220.0, 70.0, 24.0]
const OCTAVE_WEIGHT: Array[float] = [0.8, 0.5, 0.3]

## Unit horizontal vector the air moves along.
var direction := Vector3(0.0, 0.0, 1.0)
## Mean wind at 10 m (m/s).
var speed: float = 0.0
var sigma: float = 0.0
var gust: float = 0.0
var preset: int = 0

# Waves: per axis, per octave: wave vector (rad/m) and phase.
var _k: PackedVector3Array = PackedVector3Array()
var _phase: PackedFloat32Array = PackedFloat32Array()
var _amp: PackedFloat32Array = PackedFloat32Array()
var _gust_phase := Vector3.ZERO


## Sets a preset (0 calm .. 4 storm) and a direction relative to the runway
## (0 headwind on take-off, 1 from the left, 2 from the right, 3 tailwind,
## 4 random). `seed_value` fixes the turbulence field. (An instance method:
## a static factory naming its own class keeps the script alive at exit.)
func configure(strength: int, dir: int, seed_value: int = 1) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var p := clampi(strength, 0, PRESET_NAMES.size() - 1)
	preset = p
	speed = PRESET_SPEED[p]
	sigma = PRESET_SIGMA[p]
	gust = PRESET_GUST[p]
	# The runway points -Z (north). Headwind on the take-off roll blows from
	# the north, so the air moves toward +Z.
	var blow_from := 0.0
	match clampi(dir, 0, DIRECTION_NAMES.size() - 1):
		0:
			blow_from = 0.0
		1:
			blow_from = 270.0
		2:
			blow_from = 90.0
		3:
			blow_from = 180.0
		_:
			blow_from = rng.randf_range(0.0, 360.0)
	set_from(blow_from)
	_build_field(rng)


## Points the wind so it blows from `from_deg` (compass, 0 = north = -Z,
## 90 = east = +X), as a meteorologist gives it.
func set_from(from_deg: float) -> void:
	var a := deg_to_rad(from_deg)
	# A wind from the north (-Z side) moves the air toward +Z.
	direction = Vector3(-sin(a), 0.0, cos(a))


## Compass direction the wind blows from (deg).
func from_deg() -> float:
	return wrapf(rad_to_deg(atan2(-direction.x, direction.z)), 0.0, 360.0)


func is_calm() -> bool:
	return speed <= 0.0 and sigma <= 0.0


## Mean wind (no gusts or turbulence) at height `h` above the ground.
func mean_at(h: float) -> Vector3:
	if speed <= 0.0:
		return Vector3.ZERO
	var z := clampf(h, 1.0, BOUNDARY_TOP)
	return direction * (speed * pow(z / 10.0, SHEAR_EXPONENT))


## Wind (m/s, world frame) at world position `pos` and time `t` (s).
func wind_at(pos: Vector3, t: float) -> Vector3:
	if is_calm():
		return Vector3.ZERO
	var h := maxf(pos.y, 0.0)
	var mean := mean_at(h)
	# Slow gust swell on the mean wind, always positive-skewed.
	var swell := 0.55 * sin(t * 0.21 + _gust_phase.x) + 0.3 * sin(t * 0.53 + _gust_phase.y) \
			+ 0.15 * sin(t * 1.07 + _gust_phase.z)
	var w := mean * (1.0 + gust * maxf(swell, -0.4))
	if sigma <= 0.0:
		return w
	# The eddies drift with the air (frozen turbulence).
	var p := pos - mean * t
	var fade := sigma * (1.0 - 0.75 * smoothstep(1000.0, 3000.0, h))
	var t3 := Vector3.ZERO
	for axis: int in 3:
		var sum := 0.0
		for o: int in 3:
			var k := axis * 3 + o
			sum += _amp[k] * sin(_k[k].dot(p) + _phase[k])
		t3[axis] = sum
	# Vertical gusts cannot reach down to the ground.
	t3.y *= clampf(h / 60.0, 0.15, 1.0)
	return w + t3 * fade


func _build_field(rng: RandomNumberGenerator) -> void:
	_k.resize(9)
	_phase.resize(9)
	_amp.resize(9)
	var norm := 0.0
	for o: int in 3:
		norm += OCTAVE_WEIGHT[o] * OCTAVE_WEIGHT[o]
	# Each sine has variance a^2 / 2: scale so every axis has unit variance.
	var scale := sqrt(2.0 / norm)
	for axis: int in 3:
		for o: int in 3:
			var k := axis * 3 + o
			var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.4, 0.4), rng.randf_range(-1.0, 1.0))
			if dir.length_squared() < 1.0e-4:
				dir = Vector3.RIGHT
			_k[k] = dir.normalized() * (TAU / WAVELENGTHS[o])
			_phase[k] = rng.randf_range(0.0, TAU)
			_amp[k] = OCTAVE_WEIGHT[o] * scale
	_gust_phase = Vector3(rng.randf_range(0.0, TAU), rng.randf_range(0.0, TAU), rng.randf_range(0.0, TAU))
