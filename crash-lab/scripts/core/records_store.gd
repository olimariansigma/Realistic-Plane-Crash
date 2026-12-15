class_name RecordsStore
extends RefCounted
## Personal bests, one per aircraft and start mode: the highest destruction
## score of a crash. Kept in its own file (user://records.cfg), apart from the
## settings, so "reset to defaults" never wipes them. Static: no node, no
## autoload.

const SECTION := "best"

## Where the records live; tests point it elsewhere.
static var path: String = "user://records.cfg"


static func key(aircraft_id: String, start_mode: int) -> String:
	return "%s:%d" % [aircraft_id, start_mode]


static func best(key_name: String) -> int:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return 0
	return int(cfg.get_value(SECTION, key_name, 0))


## Stores `score` if it beats the record; returns true when it did. The first
## score ever stored counts as a record only if it is above zero.
static func submit(key_name: String, score: int) -> bool:
	if score <= 0:
		return false
	var cfg := ConfigFile.new()
	cfg.load(path)
	if score <= int(cfg.get_value(SECTION, key_name, 0)):
		return false
	cfg.set_value(SECTION, key_name, score)
	cfg.save(path)
	return true
