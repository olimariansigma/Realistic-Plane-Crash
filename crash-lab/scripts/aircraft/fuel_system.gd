class_name FuelSystem
extends RefCounted
## Fuel in the tanks (wing panels, engines' lines) and what happens when a
## crash opens them.
##
## A rupture (a tank part torn off, or hit hard) releases a share of its fuel
## at once. Part of it is flung out as spray and burns as a fireball; the rest
## pours onto the ground as a pool fire. The torn tank then keeps draining
## (LEAK_TIME), and while it slides along the ground it leaves a trail of
## burning fuel behind it.
##
## Fireball size and duration follow the CCPS / TNO correlations for a
## hydrocarbon fireball of fuel mass m (kg): diameter D = 5.8 m^(1/3) m,
## duration t = 0.45 m^(1/3) s (m < 30 t). 2 t of kerosene: 73 m across,
## 5.7 s. The share of the released fuel that atomises grows with the speed
## of the break: ATOMISE_BASE + speed / ATOMISE_SPEED, at most ATOMISE_MAX
## (crash tests and accident studies: a low-speed rupture mostly pools, a
## high-speed impact turns most of the fuel into a fireball).
##
## Ruptures within MERGE_TIME and MERGE_DISTANCE of each other feed one
## fireball: a wing tearing off opens three tanks in the same instant.

## Seconds for a torn tank to drain what it has left.
const LEAK_TIME := 12.0
const ATOMISE_BASE := 0.2
const ATOMISE_SPEED := 120.0
const ATOMISE_MAX := 0.75
## Smallest atomised mass (kg) that makes a visible fireball.
const FIREBALL_MIN := 40.0
const MERGE_TIME := 0.25
const MERGE_DISTANCE := 45.0
## A leaking tank on the ground drops a burning pool every TRAIL_STEP metres
## of travel, once at least TRAIL_MIN kg has run out.
const TRAIL_STEP := 14.0
const TRAIL_MIN := 15.0
## Ignition needs a source: sparks and hot engines in a crash. Ruptures
## slower than this (m/s) leak without lighting.
const IGNITE_SPEED := 12.0

## Fuel left per part (kg), and leak rate per part (kg/s).
var fuel: PackedFloat32Array = PackedFloat32Array()
var leak: PackedFloat32Array = PackedFloat32Array()
## Total fuel on board at the start, and released so far (kg).
var initial: float = 0.0
var released: float = 0.0
## Fuel that went up in fireballs (kg) and the largest fireball (kg).
var fireball_total: float = 0.0
var fireball_peak: float = 0.0

var _aircraft: Aircraft
var _trail_dist: PackedFloat32Array = PackedFloat32Array()
var _trail_fuel: PackedFloat32Array = PackedFloat32Array()
var _last_pos: PackedVector3Array = PackedVector3Array()
# Fireball being gathered: fuel (kg), mass-weighted position and velocity sums,
# seconds since it started gathering (< 0: none).
var _pending_kg: float = 0.0
var _pending_pos := Vector3.ZERO
var _pending_vel := Vector3.ZERO
var _pending_age: float = -1.0


func setup(aircraft: Aircraft) -> void:
	_aircraft = aircraft
	var n := aircraft.parts.size()
	fuel.resize(n)
	leak.resize(n)
	leak.fill(0.0)
	_trail_dist.resize(n)
	_trail_dist.fill(0.0)
	_trail_fuel.resize(n)
	_trail_fuel.fill(0.0)
	_last_pos.resize(n)
	for i: int in n:
		fuel[i] = aircraft.parts[i].def.fuel_kg
		initial += fuel[i]


## Opens the tank in `part`, releasing `share` (0..1) of what it holds at
## `world_pos`. Returns the fuel released (kg).
func rupture(part: AircraftPart, world_pos: Vector3, share: float) -> float:
	var i := part.index
	if fuel[i] <= 1.0:
		return 0.0
	var spill := fuel[i] * clampf(share, 0.0, 1.0)
	fuel[i] -= spill
	released += spill
	leak[i] = maxf(leak[i], fuel[i] / LEAK_TIME)
	_last_pos[i] = part.xf.origin
	part.mass = maxf(part.mass - spill, part.def.mass * 0.4)
	var v := part.velocity_at(world_pos)
	var speed := v.length()
	if speed < IGNITE_SPEED or _aircraft.hydro.wet[i] > 0.0:
		# Into the lake, or too slow to light: it just pours out.
		return spill
	var atomised := spill * minf(ATOMISE_BASE + speed / ATOMISE_SPEED, ATOMISE_MAX)
	var pooled := spill - atomised
	if _pending_age >= 0.0 and world_pos.distance_to(_pending_pos / maxf(_pending_kg, 1.0)) > MERGE_DISTANCE:
		_release_fireball()
	if _pending_age < 0.0:
		_pending_age = 0.0
	_pending_kg += atomised
	_pending_pos += world_pos * atomised
	_pending_vel += v * atomised
	if pooled > TRAIL_MIN and world_pos.y - _aircraft.ground_y < 8.0:
		_aircraft.fuel_spilled.emit(Vector3(world_pos.x, 0.0, world_pos.z), pooled)
	return spill


func tick(dt: float) -> void:
	if _pending_age >= 0.0:
		_pending_age += dt
		if _pending_age >= MERGE_TIME:
			_release_fireball()
	for i: int in fuel.size():
		if leak[i] <= 0.0:
			continue
		var part := _aircraft.parts[i]
		var out := minf(leak[i] * dt, fuel[i])
		fuel[i] -= out
		released += out
		if fuel[i] <= 0.5:
			leak[i] = 0.0
		if part.sleeping or _aircraft.hydro.wet[i] > 0.0:
			continue
		_trail_fuel[i] += out
		var pos := part.xf.origin
		var moved := Vector2(pos.x - _last_pos[i].x, pos.z - _last_pos[i].z).length()
		_last_pos[i] = pos
		_trail_dist[i] += moved
		if _trail_dist[i] >= TRAIL_STEP and _trail_fuel[i] >= TRAIL_MIN and pos.y - _aircraft.ground_y < 6.0 \
				and part.burning > 0.0:
			_aircraft.fuel_spilled.emit(Vector3(pos.x, 0.0, pos.z), _trail_fuel[i])
			_trail_dist[i] = 0.0
			_trail_fuel[i] = 0.0


func _release_fireball() -> void:
	var kg := _pending_kg
	var pos := _pending_pos / maxf(kg, 1.0e-3)
	var vel := _pending_vel / maxf(kg, 1.0e-3)
	_pending_kg = 0.0
	_pending_pos = Vector3.ZERO
	_pending_vel = Vector3.ZERO
	_pending_age = -1.0
	if kg < FIREBALL_MIN:
		return
	fireball_total += kg
	fireball_peak = maxf(fireball_peak, kg)
	_aircraft.fireball.emit(pos, vel, kg)


## Fireball diameter (m) for `kg` of fuel.
static func fireball_diameter(kg: float) -> float:
	return 5.8 * pow(kg, 1.0 / 3.0)


## Fireball duration (s) for `kg` of fuel.
static func fireball_duration(kg: float) -> float:
	return 0.45 * pow(kg, 1.0 / 3.0)
