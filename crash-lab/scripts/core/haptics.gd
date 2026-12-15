class_name Haptics
extends RefCounted
## Phone vibration for impacts, touchdowns and blasts. Rate-limited (a crash
## raises dozens of impact events a second) and a no-op off a phone. On
## Android it needs the VIBRATE permission in the launcher's export (without
## it the call does nothing, silently): see launcher/export_presets.cfg.

## Shortest gap between two pulses, ms.
const MIN_GAP_MS := 120

## Pulses actually sent (tests).
static var count: int = 0
static var _last_ms: int = -1000000


## Vibrates for `ms` (10 to 400). Returns false when switched off or too soon
## after the last pulse.
static func pulse(ms: int, enabled: bool = true) -> bool:
	if not enabled or ms <= 0:
		return false
	var now := Time.get_ticks_msec()
	if now - _last_ms < MIN_GAP_MS:
		return false
	_last_ms = now
	count += 1
	if OS.has_feature("mobile"):
		Input.vibrate_handheld(clampi(ms, 10, 400))
	return true


## A pulse length for an impact of `energy` joules: 15 ms at 10 kJ up to
## 150 ms at 10 MJ and above (the sound director's range).
static func length_for(energy: float) -> int:
	return int(lerpf(15.0, 150.0, level_for(energy)))


## 0..1 on a log scale from 10 kJ to 10 MJ.
static func level_for(energy: float) -> float:
	if energy <= 1.0e4:
		return 0.0
	return clampf(log(energy / 1.0e4) / log(1.0e3), 0.0, 1.0)
