class_name CrashTally
extends RefCounted
## What a crash did, counted for the payoff after it: the buildings, trees,
## tanks and vehicles it took, the airframe it broke, and one destruction
## score that adds it up. Pure numbers; the weights are the game's idea of
## what is most satisfying to wreck, not money.

const POINTS_BUILDING_HIT := 500
const POINTS_BUILDING_DOWN := 5000
const POINTS_TREE := 25
const POINTS_TANK := 1500
const POINTS_VEHICLE := 150
const POINTS_FIRE := 300
const POINTS_JOINT := 100
const POINTS_SEAT := 20
## Loose rubble: one point per 4 blocks the world threw.
const RUBBLE_PER_POINT := 4

var buildings_hit: int = 0
var buildings_down: int = 0
var trees: int = 0
var tanks: int = 0
var vehicles: int = 0
var rubble: int = 0
var fires: int = 0
var joints_broken: int = 0
var joints_total: int = 0
var seats_torn: int = 0
var peak_g: float = 0.0
var impact_speed: float = 0.0
var survivors: float = 0.0
var seats: int = 0
var score: int = 0


## The tally of the flight so far. `damage` and `report` may be null (a
## test world, no crash yet): their parts count as zero.
static func build(aircraft: Aircraft, damage: WorldDamage, report: CrashReport) -> CrashTally:
	var t := CrashTally.new()
	if damage != null:
		t.buildings_hit = damage.buildings_hit
		t.buildings_down = damage.buildings_collapsed
		t.trees = damage.trees_felled
		t.tanks = damage.tanks_ruptured
		t.vehicles = damage.vehicles_hit
		if damage.rubble != null:
			t.rubble = damage.rubble.spawned_total
	if aircraft != null:
		t.fires = aircraft.fires.size()
		t.joints_total = maxi(aircraft.parts.size() - 1, 0)
		t.joints_broken = t.joints_total - aircraft.joints_alive
		for seat: Seat in aircraft.cabin.seats:
			if seat.destroyed:
				t.seats_torn += 1
	if report != null:
		t.peak_g = report.peak_g
		t.impact_speed = report.impact_speed
		t.survivors = report.survivors_expected
		t.seats = report.seat_count()
	t.score = t.compute_score()
	return t


func compute_score() -> int:
	return buildings_hit * POINTS_BUILDING_HIT + buildings_down * POINTS_BUILDING_DOWN \
			+ trees * POINTS_TREE + tanks * POINTS_TANK + vehicles * POINTS_VEHICLE \
			+ fires * POINTS_FIRE + joints_broken * POINTS_JOINT + seats_torn * POINTS_SEAT \
			+ rubble / RUBBLE_PER_POINT


## A letter for the score: S 25000 and up, then A, B, C, D.
static func grade(points: int) -> String:
	if points >= 25000:
		return "S"
	if points >= 12000:
		return "A"
	if points >= 5000:
		return "B"
	if points >= 1500:
		return "C"
	return "D"


## The lines of the payoff, headline first, only what actually happened.
func lines(metric: bool) -> PackedStringArray:
	var out := PackedStringArray()
	out.append("DESTRUCTION  %s  %d" % [grade(score), score])
	var parts := PackedStringArray()
	if buildings_hit > 0:
		parts.append("%d building%s hit" % [buildings_hit, "" if buildings_hit == 1 else "s"])
	if buildings_down > 0:
		parts.append("%d down" % buildings_down)
	if trees > 0:
		parts.append("%d tree%s" % [trees, "" if trees == 1 else "s"])
	if tanks > 0:
		parts.append("%d tank%s" % [tanks, "" if tanks == 1 else "s"])
	if vehicles > 0:
		parts.append("%d vehicle%s" % [vehicles, "" if vehicles == 1 else "s"])
	if not parts.is_empty():
		out.append("  ".join(parts))
	var speed := impact_speed * (3.6 if metric else 1.94384)
	out.append("%d / %d joints   %.0f g   %.0f %s   %d fires" % [joints_broken, joints_total, peak_g, speed,
			"km/h" if metric else "kt", fires])
	if seats > 0:
		out.append("%.0f of %d on board survive" % [survivors, seats])
	return out
