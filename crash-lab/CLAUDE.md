# Aircraft Crash Lab

Android and Windows crash-physics sandbox: pick an aircraft in a hangar, fly
it with a real force-based flight model, crash it, and read a per-seat
survival report.

**Stack (fixed):** Godot 4.4.1, GDScript only, Jolt Physics, Mobile renderer on
Android and Forward+ on desktop, landscape; touch on Android, keyboard and
mouse (or touch) on Windows. **Targets:** stable 60 FPS on mid-range Android
(3-4 GB RAM), APK under 150 MB. Players install a small launcher once; it
downloads each new game build as a resource pack (see Launcher and updates).

## Build commands

All commands run from `crash-lab/` (the Godot project root).

| Command | What it does |
|---|---|
| `tools/setup_toolchain.sh` | Idempotent. Installs anything missing: Godot 4.4.1, export templates, JDK 17, Android SDK/NDK, debug keystore, editor settings. |
| `tools/check.sh` | Gate 1. `--import` plus `--check-only` on every `.gd`; any error fails. |
| `tools/smoke.sh` | Gate 2. Runs every `tests/smoke_*.gd` headless at fixed 60 FPS (flight, crash, damage, water and weather tests once per aircraft, `SMOKE_JOBS` at a time, default 3), then `tools/playtest.sh`. |
| `tools/playtest.sh [next-taps] [shot dir]` | Plays the real game with synthetic touches: hangar, launch, take-off, crash, report, replay, restart, hangar. With a shot dir it renders under xvfb at a phone aspect ratio and saves a picture per stage. |
| `tools/calibrate.sh` | Flies every aircraft, writes the level-flight trim and throttle to `data/aircraft/calibration.json` and regenerates the defs. Run after changing aerodynamics or the fleet. |
| `tools/export_apk.sh [debug\|release]` | Gate 3. Exports `build/crash-lab-<mode>.apk`, verifies the signature and the 150 MB budget. |
| `tools/gate.sh` | Runs gates 1-3 in order. **Must pass before a milestone is committed.** |
| `godot --headless --path . -s res://tools/gen_aircraft.gd` | Regenerates `data/airfoils/*.tres` and `data/aircraft/*.tres` from the parameter tables in the script. |
| `godot --headless --path . --fixed-fps 60 -s res://tools/flight_probe.gd -- <id> <takeoff\|cruise>` | Prints a telemetry time series for tuning. |
| `godot --headless --path . -s res://tools/gen_sounds.gd` | Regenerates `assets/sounds/*.res` (every sound in the game). |
| `godot --headless --path . -s res://tools/gen_atlas.gd` | Repaints `assets/atlas.png`. Keep its `.import` at VRAM compression, high quality, mipmaps on. |
| `godot --headless --path . --fixed-fps 60 -s res://tools/bench.gd -- <id>` | Simulation frame-time benchmark: cruise, crash, wreck at rest. |
| `godot --headless --path . --fixed-fps 60 -s res://tools/belly_probe.gd -- <id> [sink] [bank]` | Gear-up belly landing on the runway and on the grass: slide, peak g, broken joints, scars, furrow metres and cells dug. Tunes soil ploughing. Baseline A320 grass: 831 m, 6.5 g, 0 joints; ground deformation must not change it. |
| `CRASHLAB_LOADS=1 godot ... -s res://tests/smoke_flight.gd -- <id>` | Same test, plus every joint's peak load ratio (also prints seat detail in `smoke_crash.gd`). |
| `tools/export_packs.sh ["notes"]` | Exports the game as resource packs (`build/packs/crash-lab-<android\|windows\|linux>.pck`, platforms from `PACK_PLATFORMS`) plus `manifest.json`. |
| `tools/build_launcher.sh [android] [windows] [linux]` | Exports the launcher (`../launcher/`): `launcher/build/CrashLab.apk` (same package and key as the old app, so it installs over it), `CrashLab-Windows.zip`, a Linux build for tests. Each carries the current game pack for its platform (`BUNDLE`, default "android windows"; run `export_packs.sh` first), so a fresh install plays at once, offline too. |
| `tools/launcher_test.sh` | Serves packs from a local web server and runs the exported Linux launcher through first install (with a full AUTOPLAY playthrough), up to date, corrupt download rejected, update, offline play and launcher too old. |
| `tools/publish_release.sh "<notes>"` | Exports packs and launcher, scans every file for keys, and pushes them to the `releases` branch of this public repo (manifest, packs named by build, installers under `launcher/`), then checks they download without a login. Commit first: the build number is the commit count. The user allowed pushes to `releases` for this. GitHub releases cannot be created from Claude's cloud sessions (HTTP 403). |
| `python3 tools/launcher_project.py [--check]` | Writes `../launcher/project.godot` from this project's settings (they must match: the game runs inside the launcher's engine). Run after any `project.godot` change. |
| `xvfb-run -a godot --path . -s res://tools/shot.gd -- <id> <runway\|air\|approach\|dive\|crater\|dig\|lake\|city\|forest\|terminal\|tower\|hangar> <seconds> <out.png>` | Renders a scene offscreen (needs `mesa-vulkan-drivers` for lavapipe). `dive` crashes the aircraft about 2 s in; `crater` dives it 45 deg into the grass; `terminal` flies a shallow descent onto the airport terminal, watched from a fixed camera; `tower` flies level into the control tower at cab height (`low` after the output: through the shaft), fixed camera; `hangar ... altitude` opens the hangar on the Custom altitude start; `CRASHLAB_SHOT_PHONE=1` renders 1600 x 720; `dig` digs two craters (grass, runway) and a furrow by hand and looks at them from a fixed camera; `lake` starts it a few metres above the lake, ditching; `interior` cuts two holes by hand in a mid-rise building and looks at the cut (`CRASHLAB_NODRIP=1` without the drip); `city` flies it into a building at 120 m/s (add `side` after the output for a fixed camera watching the building come down, `top` for one straight above it, `west` for one in front of the face it hits, `CRASHLAB_CAM_SCALE` scales the distance); `forest` skims a forest. `CRASHLAB_SHOT_EVERY=<s>` also saves numbered frames on the way. Prints rubble and terrain counts. Hangs under `--headless` (no viewport texture): always use xvfb. |

One-off: `godot --headless --path . -s res://tests/<file>.gd` runs a single test.
Release export needs `GODOT_ANDROID_KEYSTORE_RELEASE_{PATH,USER,PASSWORD}` set.

## Milestones

1. **Toolchain + APK skeleton** - done
2. **Flight model + controls (one plane)** - done
3. **Hangar + 3 planes** - done
4. **Fracture crash** - done
5. **FRED + cutaway** - done (plus piece-by-piece skin breakup and the visual overhaul)
6. **Telemetry + survival report** - done
7. **Optimization pass** - done
8. **First device feedback** - done: nine real types (Abius/Bing/Lockhid),
   damage aerodynamics, Mach effects, rolling replay, incident recovery,
   detailed world, single-threaded loading, end-to-end playtest.
9. **Water, weather, birds** - done: the lake is real water (buoyancy,
   hydrodynamic drag, slamming, flooding, drowning risk) with a Ditching start,
   wind/shear/turbulence presets in the hangar, bird-strike failures.
   Gates 1-3 green (debug APK 28 MB).
10. **Launcher, Windows, more aircraft, graphics** - done: the updater
   launcher (Android + Windows), a Windows build with keyboard and mouse
   controls (F1 lists the keys), six more types (A321neo, A220-300, A340-600,
   757-200, 767-300ER, E190), a ray-marched cumulus deck with cloud shadows,
   weather-driven sky, lake ripples, MSAA, and Forward+ with SSAO on desktop.
11. **Crash physics overhaul** - done: torn panels and shards fly as flat
   plates (lift, flutter, tumbling drag, wind), four dent slots per part,
   soil ploughing with furrows, scrapes, craters and scorch marks, fuel tanks
   that rupture into fireballs, pool fires and burning trails, and a
   destructible world (buildings breached and collapsed, trees felled, fuel
   farm tanks). `tests/smoke_obstacles.gd` covers it.
12. **Ground and buildings destroyed for real** - done: impacts dig craters
   the wreck collides with and sliding parts plough drawn furrows
   (`TerrainDamage`); collapsing buildings come down as physical rubble
   blocks that fall, land on the wreck and shatter (`RubblePool`), with
   their own broken-concrete look, and all of it replays. The airport too:
   terminal (sixteen sections, each with its glass atrium), jet bridges,
   hangars, tower, radar and pump houses are breached, crushed through the
   roof, cave in under a wreck lying on them and come down in rubble.
   Every building and rooftop unit is solid; parked vehicles turn into
   loose bodies when hit. A "Custom altitude" start (hangar, 10-12000 m).
   Damage is local: an aircraft cuts a hole where it goes through and the
   rest of the building stands (colliders and all); only a building that
   has lost most of a storey's section drops what is above it (stump below,
   top pancakes or topples), falling floors break up on landing, and debris
   resting on a building falls when what held it up goes.

13. **Feel** - done (headless only): camera shake and FOV kick on impacts,
   phone vibration, a destruction score with a grade and personal bests,
   an automatic slow-motion impact replay, one-tap RETRY, touchdown ratings.
   See Feel below. `tests/smoke_feel.gd` covers it.

Each milestone ends with `tools/gate.sh` green, a commit, and a 5-line status.

**The user wants a new build after every finished task:** commit, push, and
run `tools/publish_release.sh "<notes>"`; the launcher on their phone and PC
picks the build up by itself. Send `launcher/build/CrashLab.apk` and
`CrashLab-Windows.zip` only when the launcher itself changed (launcher 1
looked at a `crash-lab-releases` repo that was never created; launcher 2
reads this repo's `releases` branch). A change to `project.godot`
(engine settings, autoloads excepted) or the engine needs a new launcher:
bump `LAUNCHER_VERSION` in `launcher/launcher.gd` and `LAUNCHER_MIN` in
`tools/launcher_project.py`, so old launchers say "get the new launcher".
(Launcher 3 only added the VIBRATE permission: `LAUNCHER_VERSION` went to 3
and `LAUNCHER_MIN` stayed 1, so launcher 2 still plays and just offers the
new one; vibration needs 3.)
**Never publish a key in a build:** `keystore/` is excluded from every
export, and `publish_release.sh` refuses files that contain anything
key-like. Note: this repo is public, so `keystore/debug.keystore` (the
Android signing key, committed so every machine signs alike) is public too.
The user was told and chose to keep it; anyone could sign an APK that
installs over theirs.

## Layout

```
project.godot  export_presets.cfg
assets/atlas.png    the one texture (generated; ASTC on Android)
data/aircraft/      AircraftDef .tres, one per plane (generated, hand-editable)
data/airfoils/      AirfoilDef .tres: section CL/CD curves
docs/               INJURY_MODEL.md, VISUAL_RESEARCH.md
scenes/             boot, hangar, flight, ui/*.tscn
scripts/
  core/             GameState and SettingsStore autoloads, ControlState, FlightTelemetry, Weather,
                    Autoplay (scripted play-through, test only)
  aircraft/         defs/, MeshFactory, AirframeBuilder, Aircraft, AircraftPart,
                    AeroSurface, EngineUnit, GearUnit, SkinPiece, Hydrodynamics
  crash/            StructureMonitor, CrashDirector, ChunkPool, DebrisPool, FxPool, FireSource
  occupants/        Cabin, Seat, Fred
  telemetry/        InjuryModel, CrashReport (+ SeatResult, FredResult), CrashRecorder
  flight/           FlightScene, CameraRig
  hangar/           Hangar
  world/            World (sky, ground, runway, lake, ridge), Lake, WorldAirport, WorldCity,
                    WorldBoxes / WorldTrees (MultiMesh batches), WorldColliders, WorldMeshBuilder,
                    WorldDamage, TerrainDamage (craters, furrows), RubblePool
  ui/               controls/, hud/, hangar/, report/, settings
shaders/            airframe (crumple, cutaway, atlas), interior, ground, runway, hangar_wall,
                    world_* (buildings, city blocks, paved areas, hills, water),
                    terrain_patch + terrain_hole.gdshaderinc (dug ground)
tests/              smoke_*.gd headless tests (SceneTree scripts)
tools/              gates, toolchain, generators, probes, benchmark
build/              export output (git-ignored)
```

## Architecture

Planned shape. Sections are updated as each milestone lands; anything not yet
built is marked *(planned)*.

- **Aircraft are data.** An `AircraftDef` (`scripts/aircraft/defs/`) lists
  parts (mass, inertia, geometry, joint thresholds), aero surfaces (area,
  airfoil, control mix), engines, gear and seat blocks. `AirframeBuilder`
  turns it into rigid bodies, colliders, joints and procedural meshes
  (`MeshFactory`). The runtime has no per-type code; a new plane is a new
  `.tres`. The fifteen shipped planes are written by `tools/gen_aircraft.gd`
  from one spec table of real dimensions and masses (length, fuselage width,
  span, wing area, operating mass, thrust, seat rows): Abius A220, A320,
  A321neo, A330, A340-600, A350, A380, Bing 737, 747, 757, 767, 777, 787,
  the Embrava E190 and the Lockhid F-16. The A321neo, A220, A340-600, 757,
  767 and E190 (`_derived_specs`) come from published figures only: their
  nose and tail tables are a measured relative's, moved for a stretch or
  scaled to the body (`_derive_table`), and their doors and windows are
  estimates. Joint strengths,
  tail sizes and gear are scaled from weight and geometry by the rules in
  `_airliner()`, so a new airliner is one more spec entry.
- **Airframe is multi-body from the start.** Every part is an `AircraftPart`
  (`RigidBody3D`, origin at its own centre of mass, explicit inertia) held to
  its parent by a locked `Generic6DOFJoint3D`. Parts of one aircraft collide
  with each other except where an exception is in place
  (`Aircraft._no_collide`): a part and its jointed parent, while the joint
  holds, and pairs whose hulls are within 0.6 m in the built airframe.
  Waiting pairs (those, and the halves of a broken joint) start colliding
  once an exact shape query finds them 0.15 m apart
  (`_update_part_collisions`). Bounding boxes were used before and stayed
  overlapping for a broken wing lying beside the fuselage, so it never
  collided; non-adjacent parts never collided at all.
  Airliners' wing sections are split behind the wing box (at 3/4 of its
  length) into `fus_mid` (the root, carrying the wings) and `fus_mid_aft` on
  a 1.3x-strength joint, so the centre fuselage can break too. Cut at the
  middle, the 747's firm-landing load came back through the wing roots
  (65 % of break, from 27 %).
- **Failures** (`FailurePanel`, FAIL button; `Aircraft.trigger_failure`):
  flight controls jam (surfaces freeze), each engine flame-out / fire /
  separate / bird strike, a bird strike through every engine at once (a
  flock), each fuselage section, wing panel, tail surface crack or break
  off, each gear burst tyres / collapse. Built from the aircraft's parts.
  A bird strike (`Aircraft._bird_strike`, `EngineUnit.ingest_birds`) takes
  engine health down by severity (0.4-1 for one engine, 0.75-1 for a flock),
  stops the engine with a chance of 0.8 x severity and lights it with
  0.12 x severity; the nose takes a dent. A flock leaves every type with
  under 60 % of its thrust (`smoke_damage.gd` case 6).
  Burning parts lose joint strength (0.4 %/s of capacity at full fire).
  A burning engine surges and loses thrust over ~25 s (`EngineUnit.health`)
  then fails; a stopped engine windmills (drag 0.55 x its frontal area), so
  an engine fire or flame-out yaws and banks the aircraft toward the dead
  side (A320: ~22 deg of bank 40 s after a flame-out, hands off). Failures
  show a warning on the HUD.
- **Sound** (`SoundDirector`, one per flight; sounds generated by
  `tools/gen_sounds.gd` into `assets/sounds/*.res`, 28 sounds, 1.6 MB,
  noise/filter/envelope synthesis, no recordings). Positional, the camera is
  the listener. Loops follow live state: per-engine roar and fan tone (and
  afterburner) from spool, airflow from speed, tyre roll, metal or soil
  scraping at FxPool's scrape points, fire roar per fire. One-shots from a
  12-voice pool: impact thud/clang/crunch by energy (10 kJ to 10 MJ) with
  pitch by part mass, tearing metal on breaks and cracks, panel clatter
  (rate-limited), tyre bursts, fuel explosions, touchdown chirp and strut
  thump. The world is heard too: a breached wall (crunch and breaking
  glass), a building collapse (a 5.5 s low rumble, lower the bigger the
  building), a snapping trunk and rubble breaking up on landing
  (`SoundDirector._on_building_*`, `_on_tree_felled`, `_on_rubble_shattered`).
  Blasts and collapses reach the listener after distance / 343 m/s
  (`_play_far`, `_pending`): the flash comes first. Not done: Doppler shift
  (`doppler_tracking`), which could not be auditioned here. Silent during
  the replay; the Settings "Sound" switch mutes the master bus.
- **Flight model** (`aircraft.gd`, `aero_surface.gd`). Forces only, applied in
  `_physics_process` to the part that carries them:
  - Each `AeroSurface` strip takes the air velocity at its own position, so
    roll/pitch/yaw damping and asymmetric stall come from geometry.
  - `AirfoilDef` curves are section (2D) data over -180..180 deg. At load each
    strip solves `cl = section(alpha - cl / (pi e AR))` into a 0.5 deg table,
    so stall angle and lift slope depend on aspect ratio and runtime cost is
    one lookup.
  - Induced drag `cl^2 / (pi e AR)`, flaps and spoilers as section increments
    that fade past the stall, pitching moment about the quarter chord.
  - Ground effect (McCormick): induced angle and drag scale by
    `phi = (16h/b)^2 / (1 + (16h/b)^2)`.
  - Controls shift the lookup angle by `effectiveness * deflection`; trim
    shifts tailplane incidence. Auto-trim integrates held stick into trim.
  - Engines: first-order spool, density and Mach lapse, thrust at the nacelle;
    afterburner on the fighter above 90 % throttle.
  - Wing downwash on the tailplane (from the inboard strips' lift), which is
    what makes the trim change with flaps and speed realistic.
  - Compressibility: Prandtl-Glauert lift rise, wave drag past each
    section's critical Mach number, fuselage wave drag. Top speed comes out
    of thrust against drag, not a clamp. Past `v_never_exceed` the HUD warns
    and the airstream starts taking skin off.
  - Yaw damper (washed-out yaw rate to rudder) and roll spoilers on the
    airliners, as on the real aircraft.
  - Fly-by-wire (`AircraftDef.fbw_*`, `Aircraft._fbw_pitch/_fbw_roll`): the
    stick commands load factor and roll rate through gain-scheduled PI loops
    with an AoA limiter and bank hold. F-16 +9/-3 g, 180 deg/s; Abius
    +2.5/-1 g, 15 deg/s; Bing direct. Any structural loss drops it out
    bumplessly to direct control. Without it the F-16 pulled 8.7 g at 40 %
    stick and was unflyable on a touch screen.
  - Damage changes the aerodynamics: a strip only makes lift in proportion
    to the skin it still has, bare structure adds drag, a control surface
    that has torn off stops responding, and a detached part takes its
    surfaces with it. Lose a wing and the aircraft rolls and cannot be held
    (`tests/smoke_damage.gd` checks each case).
  - Gear: ray-cast oleo (spring + damper) and a slip-angle tyre model, applied
    to the gear leg's own body so landing loads go through its joint.
    Tyres burst (`GearUnit`) only when the brakes are held while the
    throttle is above 30 %, for 2 s, on a braked gear on the ground. On the rims the gear sits 40 % of a wheel
    radius lower, drags with mu 0.1 and has half the side grip.
  - Bluff-body drag per part from `drag_area`, ISA density with altitude.
  - Wind (`Weather`, see below): every aerodynamic force (strips, engine
    Mach lapse, windmilling, bluff-body drag) uses the airspeed, the
    part's velocity minus the wind at that part, sampled once per part per
    tick (`Aircraft.part_wind`). Gear, ground and water see ground speed.
    The HUD shows airspeed, plus a WIND line (direction from, knots).
  - Not modelled: propwash, Reynolds effects, aeroelasticity.
- **Weather** (`scripts/core/weather.gd`; hangar WIND strength and direction
  buttons, saved in settings). Presets Calm / Light / Moderate / Strong /
  Storm: 0 / 4 / 9 / 15 / 22 m/s mean at 10 m, turbulence sigma 0 / 0.5 /
  1.3 / 2.4 / 4 m/s, gust swell 0-40 % of the mean. Direction relative to
  the runway: headwind, from left, from right, tailwind, random.
  - Mean wind follows the 1/7 power-law boundary layer up to 600 m, so a
    descent meets wind shear.
  - Turbulence is a frozen field carried with the wind: three octaves (220,
    70, 24 m) of plane waves per axis. Wingtips meet different gusts, which
    rolls the aircraft. Vertical gusts are damped below 60 m and the field
    fades above 1-3 km.
  - Measured (`tests/smoke_weather.gd`): a 9 m/s crosswind at cruise gives
    the wind-triangle drift within 2 deg with under 3 deg of sideslip;
    storm turbulence gives a load factor of about +/-0.4-0.5 g and breaks
    nothing.
- **Water** (`scripts/world/lake.gd`, `scripts/aircraft/hydrodynamics.gd`).
  The lake (`Lake`: centre (-1800, 0, -300), 560 x 380 m, 10 m deep, banks
  at 0.18) is a hole in the ground collider: four ground slabs around it, a
  bed and 48 bank sector hulls. `Lake.contains/depth_at` answer for any
  point. Over it, ground height for ground effect is the water surface.
  - `Hydrodynamics` cuts each part into samples (body slices, panel strips,
    wheel trucks) and applies buoyancy, cross-flow drag, skin friction, wave
    and spray drag, nose / intake / open-end pressure and plate normal
    loads through `push_force`, so the structure monitor sees them and
    joints break from water loads. Each drag impulse is capped at half the
    sample's momentum. The nose's drag coefficient rises from 0.25 to 0.9
    between 30 and 80 m/s entry (a crushed nose scoops water).
  - Slamming above 9 m/s normal entry puts 10 % of the energy taken out
    into the part's crush energy (dents, skin, fragmentation), through
    `Aircraft._water_hit`.
  - Parts flood through leaks, torn skin and broken ends; flooded volume
    stops floating. Engines with wet > 0.2 flame out, fires on parts with
    wet > 0.3 go out (`FireSource.extinguished`). Spray at entry, wake from
    parts sliding on the surface (`FxPool` splash and wake emitters).
  - The wreck at rest on water: wet parts count as at rest below 3 m/s
    (`CrashDirector.AFLOAT_REST_SPEED`); after `rest()` the water keeps
    acting (`hydro.apply(dt, true)`, direct forces) and a sinking part is
    kept awake. The report adds a drowning risk (`docs/INJURY_MODEL.md`).
  - **Ditching start** (`GameState.StartMode.DITCHING`): 3.2 km out on a
    3 deg glide down the lake's long axis, gear up, last flap setting,
    throttle 0.15. Hands off every type touches down on the water and all
    but the A350 stop in it; the A350 floats furthest and runs onto the west
    shore unless flown down earlier.
  - Measured (`tests/smoke_water.gd`, hands-off ditching at v_rotate x 0.95,
    8 deg nose up, 2 m/s sink): airliners stop in 309-511 m with 98-100 %
    survival and float; the F-16 stops in 157 m at 14 g, 69 %. A cruise
    dive into the lake breaks 13-19 joints and nobody survives. An airliner
    with its tail broken off keeps floating while the tail floods.
- **Scene flow.** `Game` autoload (`GameState`) shows a loading overlay,
  generates the aircraft's meshes a 7 ms slice per frame, then loads and
  switches scene. Everything is on the main thread: threaded loading was
  removed after the first device test reported aircraft that never loaded.
  A load that fails says so on the overlay instead of hanging. `FlightScene` builds world, aircraft, `CameraRig`
  and the touch HUD (`FlightHud` writes `ControlState`, reads
  `FlightTelemetry`).
- **Hangar** (`scripts/hangar/hangar.gd`, `HangarUi`). Turntable showroom with
  an orbit camera. Selecting a plane builds its meshes in per-frame slices, then
  swaps a physics-free display model in; LAUNCH only works once the plane on
  the turntable is the one selected. Start modes: Runway, In flight, Final
  approach, Ditching, Over the city (level at 40-120 m, at 1.4 x rotate
  speed, 700 m before the city's near edge at a random point along its
  front: a crash a few seconds in, different each time) and Custom altitude (level at cruise speed on the
  runway heading, 2.6 km out, at `Settings.start_altitude` metres above the
  ground, set with -1000/-100/+100/+1000 buttons shown under the modes
  while that start is selected; 10-12000 m, saved).
  Planes are discovered by listing `data/aircraft/`, so dropping in a `.tres`
  adds one. Wall and floor lighting is baked into an unshaded shader.
- **Crash** (`scripts/crash/`).
  - `StructureMonitor` computes every joint's force and moment each physics
    tick by inverse dynamics (Godot's Jolt does not expose joint impulses):
    the residual `m a - F_applied - m g` summed over the subtree outboard of a
    joint is the joint load plus that subtree's contact force. It is exact
    when at most one side of the joint is touching something, and falls back
    to Jolt's estimated contact impulses (taking the smaller answer)
    otherwise. The header comment in the file has the derivation.
  - Joints fail progressively (`StructureMonitor`): load above 67 % of the
    remaining capacity yields the joint plastically and costs capacity (up
    to half). A fuselage, wing or tail joint reaching its limit below 3x
    first *cracks*: `Aircraft._crack` opens its angular limits (fuselage
    +/-14 deg pitch, half that in yaw; panels +/-25 deg about the chord) with
    a friction motor at 0.7 x residual strength, so a fuselage kinks and a
    wing folds before either lets go; the cracked joint keeps 35 % of its
    strength. A violent overload (3x or more) still separates at once.
  - A joint breaks when its filtered load passes the part's `break_force` or
    `break_torque`. `Aircraft.detach()` frees the joint, relabels assemblies,
    flames out orphaned engines and ignites ruptured tanks.
  - Measured margins: normal flight peaks at ~55 % of break (outer wing in a
    roll), a 2.5 m/s touchdown at ~30 %. Full aileron or a hard pull-up well
    above cruise speed will fold the wings; that is intended.
  - Deformation: the airframe is pre-fractured along its parts, and each part
    carries four dent slots (`AircraftPart.DENT_SLOTS`, instance uniforms
    `dent_a..d`) driven into the `airframe.gdshader` vertex stage. A new hit
    near an old dent deepens it, otherwise it takes a free or the shallowest
    slot. Dent depth is `energy / (m g * 12)`, i.e. structure crushing at
    12 g, pushed along the contact impulse. No `SoftBody3D`.
  - Debris aerodynamics (`PlateAero`): torn panels and shards are flat
    plates. Normal force `1.2 sin(alpha)` acts at a centre of pressure that
    moves from the quarter chord to the middle as alpha grows (that is what
    makes them flutter and tumble), plus skin friction (Cf 0.04) and
    rotational drag `0.019 rho A L^3 w^2`, all relative to the wind. Each
    impulse is capped below the piece's momentum.
  - Soil ploughing (`Aircraft._plough`): a part sliding on soft ground
    (`World.is_soft`: not paved, not the city, not the lake) gets extra
    friction `mu = min(0.25 + v^2/3600, 0.6)` on top of the ground's 0.7,
    at its load-weighted ground contact point (`AircraftPart.ground_point`).
    Measured (`tools/belly_probe.gd`): A320 belly slide 1135 m on the runway,
    831 m on grass; 747 1283 / 931 m; F-16 779 / 441 m.
  - Ground scars (`GroundScars`, one MultiMesh of ground quads, 256-768 by
    quality, atlas made in code): furrows on soil, scrapes on concrete,
    craters on impacts above 0.3 MJ (radius `0.9 cbrt(E / 0.1 MJ)`), scorch
    under fireballs and pool fires. Decals were not used: the Mobile
    renderer draws at most 8 per mesh.
  - Fuel (`FuelSystem`): each tank part holds fuel. A torn-off tank or a
    hard hit (above 22 m/s) ruptures it; the atomised share
    (`0.2 + v/120`, at most 0.75) burns as a fireball sized by the CCPS/TNO
    correlations (`D = 5.8 m^(1/3)`, `t = 0.45 m^(1/3)`), the rest pools and
    burns on the ground. Ruptures within 0.25 s and 45 m merge. A torn tank
    drains over 12 s and leaves a burning trail while it slides. No
    ignition below 12 m/s or in water. Fireballs throw loose pieces outward
    (`ChunkPool/DebrisPool.blast`). Particle node scale spreads particles
    but does not enlarge the quads, so `FxPool` sets every size in metres.
  - Destructible world (`WorldDamage`, `WorldDamage.current`): city
    buildings, airport structures, airport tanks and trees are registered
    at build time. City buildings are WorldBoxes instances
    (`add_building`), every one with a collider (no budget any more: 1879
    buildings, 4086 static bodies, the world builds in ~0.4 s headless),
    rooftop units included in the collider set and the bounds; the airport's
    terminal (in `TERMINAL_SEGMENTS` = 16 sections of 27.5 m, plus an atrium
    structure in front of each: glass on a light frame, shed pressure),
    each jet bridge, hangar, the tower, the radar house and the pump house
    are each their own mesh, registered with `add_structure(nodes,
    volumes, bodies, ...)`: the nodes are hidden when it collapses and the
    volumes (unit-box transform, colour, style) are what its rubble is cut
    from (`WorldAirport._begin_structure/_end_structure/_vol`).
    `interact()` runs each tick after the contacts: a part inside a building
    takes its crushing pressure over its frontal area through `push_force`
    (so joints break), against horizontal motion only (the wreck then drops
    through the smashed floors), parts directly behind another one in the
    same building get 0.2 of it, wings and tail surfaces count as plates
    (their hull box is several times thicker than the panel). A building
    no longer collapses whole after absorbing energy (the old 1500 J per
    cubic metre): see Local damage below.
    Overlap, breach and crushing are tested against the building's own
    boxes or volumes (`_solid_of`), not its bounds: a control tower's
    bounds are its 26 m base all the way up, and a wing passing beside the
    11 m shaft met concrete; an A380 at 85 m/s stopped dead at the cab.
    Above 18 m/s
    the box collider is switched off (breached) and the aircraft goes in;
    slower it is a wall. A breach blows `BREACH_CHUNKS` (8) loose rubble
    pieces out around the part, so it shows long before a big building
    comes down. A part inside two adjoining buildings at once (a seam
    between terminal sections) has its crush split between them
    (`_part_share`), not met twice. A collapsed building only resists as
    its stump and mound (its floors are falling bodies by then), and no
    rubble is spawned where a part will be in the next 0.4 s
    (`SWEEP_TIME`): both used to stop an A320 at 90 m/s dead in a glass
    atrium. Vehicles (`add_vehicle`, every WorldBoxes instance of style
    VEHICLE, 523 of them) have no collider: the tick an aircraft part
    comes within 0.6 m of one it is swapped for a rubble body of its size
    and look, which the wreck shoves, rolls or smashes (`_knock`, pieces
    of a smashed one are bare metal). A part dropping into a building faster than 12 m/s
    (`ROOF_SPEED`; it was 4, which made 4 m/s the speed a wreck sank at,
    "slow motion") is also slowed through the roof and floors (half the crush
    pressure over its plan area, times `_floor_cover`: the share of four
    points just under the part that no hole of the building contains,
    never under 0.1, so a wreck dropping down a shaft it cut itself, or a
    cave-in's, falls almost freely). A wreck lying on a standing roof makes it cave in
    (breach and collapse at once) when its weight over a quarter of the
    hull boxes' plan overlap passes 3 % of the crush pressure: concrete
    ~1.1 t/m^2, glass ~460 kg/m^2, sheds ~180 kg/m^2 (the limit is 1 % of the
    pressure, `ROOF_LOAD_SHARE`). Pressures: shed 0.18, glass 0.45, brick 0.6,
    concrete 1.05 MPa (they were 0.06 / 0.15 / 0.2 / 0.35: an A220 went clean
    through a glass tower and "the entire building melted"; a building should
    stop a 60 t aircraft). Measured: an A320 at 140 m/s stops about 17 m into
    a concrete-framed building (it was 37), 17 of 19 joints broken, and the
    building stands with its hole. Trees fall (topple 1.6 s) for 40 kJ x scale^3;
    tanks rupture above 12 m/s into 12 t of burning fuel. A building that
    spans several grid cells must be counted once per part (`_seen`): it
    was found four times and stopped an A320 dead.
  - Ground deformation (`TerrainDamage`, `World.terrain`). The world is a
    grid of 64 m cells; the first dig in a cell gives it a slot (65 x 65
    heights, 1 m apart) in two float atlases (6 x 6 slots: height, turned
    soil) that every ground shader reads (`terrain_hole.gdshaderinc`: flat
    ground, runway, paved and city shaders discard over a hole, scars hide
    on dug ground). A grid mesh per slot (`terrain_patch.gdshader`) draws
    the hole: soil, spoil, clods, broken concrete on the runway. Slots by
    quality 12 / 24 / 36. Craters: volume = impact energy x (vertical share
    of the velocity)^2 / 3 MJ per m^3 (30 on concrete), a bowl half (0.3 on
    concrete) as deep as its radius with a rim; hits within 10 m and 1 s
    grow one crater (a dive digs one hole, not a cluster). Furrows: the
    plough work per metre / 0.4 MJ/m^3 is the cross-section, at most 0.6 m
    deep, berms either side. Only craters change the colliders: a cratered
    cell becomes a `HeightMapShape3D` (the slabs are rebuilt around it) over
    floor blocks just below its lowest point. Furrows are drawn only, and a
    crater may take over the oldest furrow-only slot when all are in use.
    Measured: A320 belly slide on grass unchanged (831 m, 6.5 g, 0 joints,
    ~1500 m of furrow); a 0.5 GJ vertical hit digs a 3 m deep crater.
  - Local damage (`WorldDamage`, `shaders/building_holes.gdshaderinc`,
    `world_building_damaged.gdshader`, `world_solid_damaged.gdshader`). A
    breached building is not replaced by rubble; it gets holes. While
    parts are inside it, each part cuts its own oriented box (`_grow_hole`):
    its hull (a plate's thin side limited to a quarter of its middle one)
    plus 0.45 m, once 40 % of its hull box is inside the building
    (`HOLE_INSIDE`: a wing or nose just meeting the wall crushes against it
    and cuts nothing), in the part's own frame, stretched along the part's travel
    since the box started, and a new box starts when the part has turned
    (cosine under 0.93) or gone 14 m. A fuselage section cuts a tunnel its
    own size and a wing a thin slot, however the aircraft is pitched or
    banked; boxes along the world axes (one per part group) cut holes many
    times the aircraft's size when it came in at a slant. 28 boxes per
    building, 64 in the shader at once (the oldest recycled; position,
    half extents and three axes per box). The shader of a hit building is
    swapped for its damaged variant (a second MultiMesh of 640 instances for city boxes,
    the node's `material_override` for airport structures; both
    `cull_disabled`): a fragment inside a hole (box distance plus noise
    for a ragged edge: stepped by 0.7 m blocks of concrete, a little grain on
    top, `HOLE_RAGGED` 0.45; smooth noise made the cuts look melted) is not a window into an empty shell: the building is
    solid, so it is replaced by the wall of the hole behind it (see Solid
    cuts below); the rim is scorched.
    What the aircraft cuts does not just vanish (a clean puncture): for each
    cubic metre of building a part ploughs through, 30 % (`EJECT_SOLID`) is
    thrown off as loose pieces (`_eject`: from the fastest part, round its
    hull, flung sideways and carried along with it on the debris layer, so
    the airframe shoves them and is not stopped; small chunks, ordinary
    ones and the odd slab; fragile, so they break again on landing; 3 a
    tick, 90 per building). On top, rubble comes off every 3 m the aircraft
    goes further in (`building_spalled`, 6 pieces, half of them small, 72 per
    building) and the 8 at the breach, from the point it went in and out of the opening and down
    the facade (`_entry_normal`; half the breach's own burst is still carried
    in with the aircraft: all of it going out left the 140 m/s test tower
    standing, all of it going in made the top fall: the outcome of that hit
    is a coin toss near the 30 % limit). A broken building also keeps
    shedding: `_drip` drops a lump out of a random face of one of its hole
    boxes that lies in the building's skin (`_drop_from_hole`), first 0.25 s
    after the first hole, then each gap 0.1 s longer, 60 per building
    (about three minutes), away from the wreck. Colliders: breached, a building has none while the
    aircraft is in it (so it can go in); after 1.5 s with nothing faster
    than 3 m/s within 6 m (`_physics_process`), `_stand_up` gives it back a
    `Standing<id>` StaticBody3D of box cells (6 m, at most 100 per box,
    from the original volumes) minus every cell touching a hole or a part
    of the wreck, a row of neighbouring cells along x being one box shape
    (a few dozen shapes, not hundreds): state 3, standing, solid, with the
    hole through it. A
    fast part meeting it again breaches it again (state 1). A wreck lying
    on a roof (weight over contact area above 3 % of the crush pressure)
    cuts a shaft its footprint wide through all the floors (`_cave_in`).
    Whole-building collapse happens only through `_section_lost`: at each
    storey (3.6 m) the hole boxes are tested against a 4 x 4 sample grid
    of each solid box; the lowest storey with under 30 %
    (`LOSS_COLLAPSE`) of its section left loses everything above it, and
    `_break_up` stands the storeys below as a stump (columns broken off
    unevenly: a column in eight gone to the ground, about a third of them one
    to three floors lower than their neighbours; a collapse also sprays
    `_skirt` pieces, 12 to 56, outward from the footprint's rim at 3-11 m/s
    instead of only sagging). A wing slot across a
    narrow tower takes its top off; a hole through a wide terminal does
    not. Not modelled: rooms (a building is a solid block, floors only show as
    paler bands in a cut), the horizontal crush
    dropping where a hole already is (a second pass through the same tunnel
    meets the full pressure again; only the vertical one has `_floor_cover`).
  - Solid cuts (`hole_wall`, `cut_concrete` in `building_holes.gdshaderinc`,
    both damaged shaders). Buildings are solid blocks, not hollow shells with
    rooms (a first version drew floors and desks through the holes and read
    as a stage set). A skin fragment inside a hole walks the view ray on
    through the hole's distance field (18 steps, shortened for the edge
    noise) to the hole's wall: broken concrete (`cut_concrete`: noise,
    cracks, paler bands where a 3.6 m floor slab was cut), lit with the
    wall's own normal (from the field's gradient), darker the deeper it is,
    and its depth is written (`DEPTH`) so the aircraft inside the hole is in
    front of it. A back face inside a hole, or a ray that never meets a wall
    (a tunnel clear through), is discarded and the far side shows as the same
    concrete. The shader writes depth, so early-z is off for damaged buildings
    (few, and only where hit). `shot.gd interior` cuts two holes by hand to
    look at it.
  - A collapse must not change what the building looks like, and must not
    cost a tick. The facade shader fits a new window grid to every box, so a
    piece cut anywhere turned into a different building (big square
    windows on a slab floating over the wreck, a stump with another window
    pattern). `_facade` repeats the shader's rules (window columns
    `round(width / (style width x 0.9..1.3))`, floors `round(height / 3.0..3.6)`)
    and `_break_up` cuts the falling blocks and the stump columns along
    whole window columns and whole floors (`_runs`), blocks full storey
    high (the old thin slabs squashed the windows to one row), 3 % smaller
    than their cell; the ground-floor band is kept by custom data alpha 2
    (a piece with the band shows it at any height). The lit/dark window
    pattern is still re-drawn per piece. Nothing a collapse is made of is
    created in the tick it happens: ~400 blocks, stump columns, mound
    pieces and their colliders are queued (`_jobs`) and made 24 a tick
    (`_pump_jobs`), the building itself is hidden once they are in place.
    `CRASHLAB_FIRST_ONLY=1` stops `smoke_obstacles.gd` after its first
    scenario (the building hit) and prints its outcome.
    `CRASHLAB_PROFILE=1` prints the slow stages of the damage code and the
    slowest ticks of `smoke_obstacles.gd` (a tick of the building hit costs
    9-10 ms on the build machine: most of it the crash itself and Jolt
    stepping the rubble). The airport's damaged shader is compiled at load
    by a tiny always-visible quad (`_warm_up_solid`), not when a structure
    is first hit; every one-shot sound is loaded at start. A broken
    block keeps 55 % of its pieces, fewer the fuller the pool is.
  - Demolition (`RubblePool`, 64 / 112 / 160 bodies by quality, one
    MultiMesh drawn with the building shader). A building that has lost
    its section (`WorldDamage._break_up`) comes apart where it was hit. The breach
    stores the hit point, velocity and the bottom of the part that went in.
    The storeys below that (hit from the side, at least 2.5 m) stand as a
    stump: columns about 5 m wide with ragged tops and the facade look,
    none where a part is or is heading (each sideways-moving part's path on
    through the building is kept clear, columns are cut off below it), so
    the aircraft ploughs a tunnel instead of meeting a wall. A roof caving
    in leaves no stump. Above the stump a wide building pancakes: the lowest
    30 % of what comes down is crushed, the rest falls as blocks (at most
    56, at least 2 m, floor slabs 40 % of their band thick, `SLAB_SHARE`)
    carried a little the way the hit went. A slender one (taller than 1.8x
    its narrowest side: the control tower) topples about the far edge of
    its stump the way it was hit, in a few big pieces (shaft drums, the
    cab whole) given the rigid-body velocity of the turn, which break up
    where they land. The crushed storeys are a low mound (peak 8 % of the
    height that came down, 4 % for slender ones, at most 6 m, spread 1.2x
    the footprint, up to 90 tilted pieces in layers) lying on the stump
    where there is one. Stump and mound are drawn pieces
    (`RubblePool.leave`, 2048 of them, recorded) with one static collider
    per collapse (`Heap<id>`, a StaticBody3D of boxes). Before this a
    building was swapped at once for a 4 x 4 grid of cubes 14 % of its
    height (9.4 m on the tower, taller than its base) with intact facade
    slabs lying on top. A falling piece where a part is now is crushed;
    one where a part will be within 0.4 s takes a momentum share of it and
    goes on the debris layer, so the aircraft shoves it aside and is not
    stopped by it (the crush pressure already charged it: as a rigid 150 t
    block the tower cab stopped an A380). A block whose velocity changes by
    more than 7 m/s in a tick (it hit the heap, the ground, another block
    or the wreck) splits into up to eight halves (rubble style 6: broken
    concrete); a piece of a collapsing building already at 3 m/s
    (`FRAGILE_DV` 2.5 m/s, a fall under a metre), and only 55 % of its pieces stay
    solid, the rest is dust; small pieces hit above 18 m/s are pulverised.
    Blocks are 250 kg/m^3, on the world layer and see the airframe, so
    falling floors land on the wreck through contact loads (not counted as
    ground: only static bodies are). Blocks still for 1 s freeze in place
    (still solid); a settled block is reused only when nothing is free and
    leaves a drawn copy behind. When a building comes down or a block
    breaks, settled chunks, shards and rubble over it are unfrozen
    (`WorldDamage.support_lost`, `wake_in` on each pool) and fall: skin
    panels used to hang in the air where a roof had been. Measured: an
    A320 at 140 m/s into a 52 m concrete building stops 45 m in, ~290
    blocks, ~150 shatters; a terminal section hit at 90 m/s ~240 blocks;
    an A320 set down on the terminal roof caves it in and ends up on the
    apron; an A380 at 85 m/s through the tower cab tears it off, leaves the
    shaft standing and crashes beyond it; an A320 through the shaft at
    18 m topples the top of the tower.
  - Replay of all of this: `CrashRecorder` stores visual changes as ACTION
    events (a Callable taking `instant: bool`); resets registered with
    `add_reset` clear scars, fires and world damage on rewind. Rubble bodies
    are a fifth recorded group; each block's placement, split and removal
    is an ACTION, and `RubblePool._process` keeps drawing during the replay
    (only its physics is stopped).
  - `DebrisPool`: fixed set of fragment bodies, oldest recycled first, frozen
    to static with collisions off 0.6 s after they stop. `FxPool`: pooled
    fire/smoke/dust emitters. `CrashDirector` maps structural events to both
    and decides when the wreck is at rest.
  - A hit is an *incident* first. If the airframe is still in one piece and
    flies clear of the ground for 4 s (a tail strike, a wingtip scrape), the
    incident is cancelled and the flight goes on with the damage. The report
    only opens when the player taps REPORT (any time; the flight pauses
    behind it until the wreck has settled, CLOSE goes back).
  - An intact aircraft with the throttle above 20 % is never declared at
    rest, and one already declared at rest wakes up (`Aircraft.wake`) and the
    incident is cancelled: on burst tyres the nacelles touched the runway,
    the contact read as a crash, the stationary aircraft was "at rest" and
    its engines stopped working.
  - Metal scraping throws sparks on the runway and soil spray on grass
    (`CrashDirector._sample_scrapes` -> `FxPool.set_scrape`, 4 slots), from
    sliding parts and from gears running on burst rims.
  - At rest when the root part, every seat-carrying part and all but 5 % of
    the mass are below 1.2 m/s for 1 s (`CrashDirector`). Once the main
    assembly holds under half the mass it gets wreck drag too, wreckage gets
    load-proportional rolling resistance (`_dig_in_torque`, C_rr 0.3), and
    stragglers are braked for 4 s after rest. A torn-off gear leg collides as
    a wheel-truck box, not the bump-stop sphere (which rolled like a ball
    bearing). Measured: drops 2-3 s, dives 7-10 s (were 3-8 and 13-27 s).
- **Skin pieces** (`mesh_factory.gd`, `SkinPiece`, `ChunkPool`). A part is
  drawn as separate skin pieces over a core: fuselage panels (bay x
  quadrant), wing box segments, control surfaces, cowl halves, pylons.
  Underneath sits the structure, and it breaks too: fuselage frames (web
  plus inner flange) and hat stringers cut into one piece per bay quadrant,
  wing spars (web plus caps), airfoil-shaped ribs and stringers one piece per
  wing-box segment (`SkinPiece.structure`, built in `_fuselage_structure` and
  `_panel`). A structure piece can only come off once the skin over it
  (`SkinPiece.cover`) has gone, and only through impacts and violent joint
  breaks, never scraping or the airstream. Losing it weakens the part's joint
  (`AircraftPart.strength()`, down to 40 % with all of it gone). The floor and
  floor beams stay with the part (core). Engines split into inlet, fan
  cowl, reverser and core cowl halves over a fan disc and front and rear core
  casings (22/28/20 % of the engine mass) that tear out once uncovered. Intact structure is drawn as one merged "Frame" mesh, shown with
  the cutaway or once skin is gone, and split into its members at the first
  tear. The interior shader takes the same dents and scorch as the skin.
  Measured, cruise-speed dive: 40-90 % of members torn out by type.
  Fragmentation (`Aircraft._fragment`): a part keeps tearing apart, from
  its last impact point outward, until the share of its pieces gone matches
  the crash energy it absorbed per kg (150 J/kg nothing extra, 900 J/kg
  everything: skin, frames, spars, engine cores; only the floor stays: seats
  come loose from 450 J/kg and all are gone by 1400, nearest the impact first,
  up to four per call: `Cabin.destroy_seats`, `Aircraft.seats_destroyed`,
  `CrashDirector._on_seats_destroyed` throws a bit of debris from each).
  Obstacles (`obstacle_hit`: buildings, trees, tanks) count `OBSTACLE_SHRED`
  (2.5) times their crush energy here and tear up to ten panels per event
  (was six): concrete and framing shred an airframe where a soft landing
  only dents it.
  Measured: belly landing ~0, 30 m drop 20-120, dive 400-3000 J/kg. Before
  this a fuselage section that hit at 300 km/h stayed an intact barrel.
  `Aircraft.shed_pieces()` tears pieces off nearest-first and `ChunkPool`
  flies each one as its own rigid body; loose pieces collide with each other,
  the ground and the wreck. Four things shed skin: impacts (about one panel per 0.4 m of crush),
  joint breaks (the skin around the break), scraping along the ground, and
  the airstream over already-broken structure. Measured: firm landing 0 %,
  30 m flat drop 25-40 %, cruise-speed dive 70-100 % of pieces. While a part
  is intact it swaps to one merged mesh beyond 170 m.
- **Looks.** One shared material samples one 1024 px atlas
  (`tools/gen_atlas.gd` -> `assets/atlas.png`, imported VRAM-compressed, ASTC
  on Android): cabin windows, windscreen, doors, panel lines, fan face.
  Vertex colour carries the livery. Cabin windows, doors and exits, the
  windscreen panes and skin seams are drawn analytically by
  `airframe.gdshader` in a fuselage frame (station from the nose tip, height
  from the centreline) from `AircraftDef.livery`, so they are sharp at any
  distance. Noses are lofted from measured `PartDef.nose_table` sections. The
  numbers come from the manufacturers' published airport-planning drawings
  (Airbus AC, Boeing ACAPS), cited in the spec comments in `gen_aircraft.gd`.
  A hump section past the measured nose table keeps its raised crown
  (`gen_aircraft._keep_hump`); the 747's nose section ended 0.9 m below the
  upper deck it joins, which showed as a hole.
  Liveries are original fictional airlines (no real trademarks): base and
  belly colours, swept cheatlines, titles and registrations in a built-in
  stroke font (`StrokeFont`, drawn as a distance field), and fin art from
  simple shapes, all from the spec's `scheme` (colours are sRGB hex, converted
  to linear: raw hex values render washed out). Fuselage sections, including
  the tail cones and every F-16 section, are lofted from measured
  crown/keel/half-width tables (`nose_table`, `tail_table`, `section_tables`).
  Type-specific shape details
  (`PartDef.extras`: belly fairing, chin intake, strakes, ventral fins,
  dorsal fin fillet) are
  extra skin pieces placed by `gen_aircraft.gd._add_extras` against the final
  wing root. Skin is two-sided with primer on the
  inside. Control surfaces are hinged pieces that move with the actuators.
- **Occupants** (`scripts/occupants/`).
  - `Cabin` flattens the def's seat blocks into `Seat`s, draws them as one
    `MultiMesh` per fuselage part, and logs every seat's felt acceleration
    through a 0.085 s low-pass (chosen so the 13.4 m/s stop of the
    14 CFR 25.562 seat test reads near its 16 g).
  - `Fred` is a nine-body dummy on Jolt 6-DOF joints with per-limb peak g and
    a head HIC. Its seat mount is a plastic energy absorber whose stroke is
    the part's `crush_depth`; past it the mount bottoms out, and at 34 g
    sustained the restraint fails and the dummy is thrown clear.
  - A seat torn out of its floor (`Seat.destroyed`, `mm_index`) disappears from
    its part's MultiMesh (a speck; the whole batch is rewritten, a lone edited
    instance of an interpolated MultiMesh empties the rest) as an ACTION of
    the replay, put back by `Cabin.reset_visuals`; `InjuryModel` gives its
    occupant `SEAT_INTRUSION` 0.85. A cruise-speed A320 dive tears out about
    a fifth of its 182 seats.
  - Seats and dummies are dormant in normal flight. `Aircraft._update_arming`
    arms the cabin 1.2 s before a predicted impact (sink rate vs height, a
    ray along the flight path) or on any crash event.
  - Cutaway: a global shader uniform clips skin on the +X side of the
    centreline; the cabin, structure and dummies are shown while it is on,
    and stay shown on any part that has lost skin.
- **Telemetry + survival** (`scripts/telemetry/`).
  - Live HUD: speed, altitude, V/S, AoA, G, heading, attitude indicator.
  - `Aircraft` snapshots the impact velocity vector, pitch and roll on the
    last tick before the crash. `Cabin` logs peak g per seat (total and by
    seat axis); `Fred` logs peak g per limb, HIC, mount stroke and restraint
    load.
  - `InjuryModel.build_report()` turns that into a `CrashReport`: five
    independent risks per seat (deceleration by axis after Eiband, head by
    the NHTSA HIC curve, structural intrusion from dents and fuselage breaks,
    fire by distance and incapacitation, drowning after a ditching) plus
    restraint failure. Full
    derivation and every constant: `docs/INJURY_MODEL.md`.
  - Measured outcomes, in order of severity: firm landing 100 %, gear-up
    belly landing 99-100 %, 30 m flat drop 23-80 % by type, cruise dive 0 %.
  - `CrashRecorder` records the whole flight from its first tick into
    per-body buffers (keyed only while a body is moving, up to
    `WINDOW_SECONDS` = 600 s; a track starts at 256 keys and doubles as it
    fills, then wraps, so a short flight costs little memory), plus timed
    events for skin tearing, dents and fires. The replay starts at the first
    recorded frame and runs to the wreck at rest. It used to start 3 s
    before the *last* major impact, which skipped the first hit whenever a
    building strike was followed by a second impact on the ground. Replay
    turns the physics server off and
    writes interpolated transforms. Controls: START / PAUSE, a timeline that
    holds the replay where it is dragged until START (`CrashRecorder.scrub`),
    0.1x to 4x, and a CAM button; drag on free screen orbits the camera and
    a pinch zooms (`FlightHud.replay_camera`, the bar is a touch blocker).
    It stops on the last frame; START there plays it from the top.
  - `CrashReportScreen` shows impact figures, a tappable seat map coloured
    by survival, per-seat detail with FRED limb readings, and the replay bar.

- **World** (`scripts/world/`). Built in code, static colliders only. An
  airfield (tower, terminal with jet bridges, hangars, apron, taxiways,
  approach lights), a city grid of textured blocks east of the departure
  path, farmland, forests, a lake of real water (see Water) and a ridge. Buildings and trees are
  MultiMesh batches drawn with procedural shaders (windows, roofs, road
  markings), so the whole world is about a dozen draw calls and adds nothing
  to the APK. The runway corridor is kept clear of obstacles.

- **Sky and clouds** (`world.gd`, `shaders/clouds.gdshader[inc]`). A
  physical sky, plus a cumulus deck between 1500 and 1900 m: two 80 km planes
  (base and top) between which each pixel ray-marches 4 / 8 / 16 steps by
  quality through one 512 px tiling noise texture (puffs at 5.3 km and a
  23.7 km clear/cloudy pattern). A cloud fills the deck up to a dome over its
  thick middle: flat dark bases, sunlit tops, a white-out inside. Only the
  plane facing the camera is drawn. Every ground and building shader darkens
  where a cloud stands between it and the sun (`cloud_shade`, shader globals
  `cloud_map`, `cloud_params`, `cloud_sun`). The wind preset sets the cover
  (calm 20 % .. storm 95 %), the drift and the light
  (`World.set_weather`). No fog or distance haze: the player asked for it
  off (`fog_enabled = false`). Fire, smoke, dust, spray and fireball
  sprites fade out within 12-55 m of the camera (`FxPool.FADE_NEAR/FAR`)
  and dust puffs are at most 4.5 m, 20 % opaque: with the camera inside a
  fireball, or looking through a collapse's dust, the screen turned into an
  orange or beige fog and hid the crash. Wreck fires burn at full strength
  for 150 s, then die down over 180 s to a quarter of their flame and half
  their smoke (`FIRE_FULL_TIME`, `FIRE_EMBER_TIME`): a drawing change only,
  the survival model still counts them. Building facades are weathered in
  `world_building.gdshader`: rain streaks below every window sill and grime
  on the lowest 1.5 m.
- **Surface detail** (`shaders/detail.gdshaderinc`, `docs/VISUAL_RESEARCH.md`).
  No photo textures: ground, pavement, rock and skin detail is procedural and
  every layer has a wavelength and fades out once a pixel covers a quarter of
  it (`dt_lod`), so a runway shows aggregate and cracks from a metre or two,
  patches and lanes from tens of metres, only blotches from the air
  (`dt_asphalt` and `dt_concrete` return early above 2.5 m per pixel, cracks
  only below 0.7). Noise scales must be multiples of 1/1024 per metre
  (positions wrap at 1024 m before scaling, for precision far from the
  origin). Albedos follow measured ranges (aged asphalt 0.10-0.18, aged
  concrete 0.2-0.4, grass 0.15-0.25). Cracks are individual Voronoi borders
  (`dt_vor().z`, a hash of the border), not whole cells: choosing cells drew
  closed polygons like dried mud. Used by `ground` (seven field kinds with
  drilled rows, tramlines every 24 m, ridged ploughing, headlands, farm
  tracks, hedgerow canopy; near-field bump lighting from a height function,
  `dt_bump_normal`, within 260 m), `runway` (4.6 m paving lanes, rubber
  smears in the wheel paths of both touchdown zones that also blacken the
  paint, dirt at the edge, chipped paint), `world_paved`, `world_city`
  (wheel paths, kerb gutters, manholes, 1.5 m paving slabs), `world_hill`
  (rock bands, gullies, scree, ragged snow), `world_water` (shore foam).
  The facade adds window sills, lintels, frames, mullions, a parapet band,
  sky reflection at grazing angles and roof clutter; rubble has aggregate and
  rusty rebar; vehicles wheels and lamps. The airframe shader's
  `skin_weather` darkens the seams, draws rivet rows (only where a pixel is
  under 12 mm), rain streaks below the window line, streaks along the airflow
  on the lower fuselage and along the chord on wings. Not measured on a
  phone. `shot.gd closeup` looks at the fuselage side from a few metres.
- **Feel** (`CameraRig`, `Haptics`, `CrashTally`, `RecordsStore`, `PostCrashBar`,
  `FlightScene`). Everything runs in `_process` or the UI; no physics bodies.
  - Shake: `CameraRig.add_trauma(amount, world_pos)` (0..1, distance falloff
    `1/(1+(d/120)^2)`, decays 1.5/s); the view turns and moves by trauma^2
    (layered sines, 0.026 rad, 1.2 cm) and the FOV kicks up to 7 deg. It is
    applied last on `camera.global_transform` and never stored in the rig's own
    position, so it cannot drift. Fed by `FlightScene._connect_feel`: part
    impacts (0.3 x `Haptics.level_for(energy)`, a log scale 10 kJ to 10 MJ),
    fireballs, tyre bursts, building breaches (0.5) and collapses (0.8), tank
    ruptures (0.6), felled trees (0.04). Off during the replay and with the
    Settings "Camera shake" switch.
  - Vibration: `Haptics.pulse(ms, enabled)` calls `Input.vibrate_handheld`
    on mobile only, at most one pulse per 120 ms. **It needs the VIBRATE
    permission in the launcher's export preset** (`launcher/export_presets.cfg`
    `permissions/vibrate`), so it works only from launcher 3 on; on launcher 2
    the call silently does nothing. Settings "Vibration".
  - Score (`CrashTally`, built from the report and `WorldDamage` at rest):
    buildings hit 500 and brought down 5000, trees 25, tanks 1500, vehicles
    150, fires 300, broken joints 100, torn-out seats 20, rubble 1 per 4
    pieces. Grade D / C / B / A / S at 0 / 1500 / 5000 / 12000 / 25000. Best
    scores are kept per aircraft and start mode in `user://records.cfg`
    (`RecordsStore`, not part of the Settings keys, so resetting settings keeps
    them). The weights are a first guess, not tuned by play.
  - At rest `PostCrashBar` shows the tally with BEST or NEW RECORD and three
    buttons, RETRY (Enter on a keyboard; `_on_restart`, same aircraft and start
    mode), REPLAY and REPORT. It is a touch blocker like `FailurePanel`.
  - The impact replay (`FlightScene._start_highlight`): 1.2 s after rest (not
    under `CRASHLAB_AUTOPLAY`, not with Settings "Impact replay" off) the
    recorder is sought to 1.6 s before the first impact
    (`CrashRecorder.impact_time`), runs in real time, slows to 0.2x at the hit
    and back to real time by 3.7 s after it (`highlight_speed`), while the camera
    orbits (`CameraRig.auto_orbit`), and ends 7 s after the hit or when the
    replay bar is closed; the REPLAY button runs the same thing. **There is no
    slow motion while flying**: the player once called that a bug,
    `Engine.time_scale` is global and survives scene changes, and the sim counts
    ticks. A speed button ends the ramp.
  - Touchdown rating (`_watch_touchdown`): after more than 4 s in the air the
    first tick on the ground shows GREASER (< 0.6 m/s sink), SMOOTH (1.2),
    FIRM (2.0), HARD (3.0) or VERY HARD, in m/s or fpm, with a short pulse.
  - Not checked on a phone: how strong the shake and the pulses feel, and
    whether the bar sits well on every screen. Only headless tests and
    software-rendered stills.
- **Desktop** (`OS.has_feature("pc")`). Forward+ instead of Mobile (the
  `.mobile` override keeps phones on Mobile), SSAO at high quality, MSAA 2x /
  4x at medium / high on all platforms, render heights 720 / 1080 / 1440 with
  FSR upscaling, high quality by default. Keys: `FlightHud._read_keys`
  drives the same stick, rudder and throttle widgets as touch; F11 or
  Alt+Enter toggles fullscreen.

## Launcher and updates

`../launcher/` is a separate Godot project with one script
(`launcher.gd`): the installed app. On start it fetches
`manifest.json` from the `releases` branch through raw.githubusercontent.com
(a query string asks the CDN for a fresh copy), downloads the pack for its
platform when the build number is newer, checks size and SHA-256, and keeps
it in `user://game/`. PLAY loads the pack (`ProjectSettings.load_resource_pack`,
which also registers the game's class names), creates the autoloads listed in
the manifest and changes to the game's main scene. Offline, the last pack
plays. The launcher also ships with the game build current when it was
exported (`res://bundled/`), installed on first start or when newer than the
downloaded one, so it never starts empty. Engine-level settings come from the launcher's own `project.godot`,
generated from the game's by `tools/launcher_project.py`; the manifest's
`launcher_min` and `engine` reject an incompatible launcher with a "get the new
launcher" button, which downloads the installer named in the manifest's
`launcher_files`. The repo is public, so downloads need no token.
The Android launcher uses the game's package name, signing key and a higher
versionCode, so it installs over the old app without uninstalling.

## Performance

Target is 60 FPS on a mid-range phone. What is in place, against the brief's
rules:

| Rule | Status |
|---|---|
| LODs for the exterior | Skin pieces within 170 m, one merged mesh per part beyond; three mesh detail tiers (bay length, side count) tied to the quality setting. |
| Occlusion | Occlusion culling is on, with box occluders on the large buildings. In an open-sky scene it does little; the work is mostly done by distance culling (`visibility_range`). |
| Lower-poly shell for the cutaway | The interior is its own low-poly meshes (frames, floor) and one seat `MultiMesh` per part, hidden unless the cutaway is on or the skin is torn. |
| Baked lighting | Hangar walls and floor are lit in an unshaded shader. The outdoor scene uses one directional light plus sky ambient. **No `LightmapGI`:** it cannot be baked headless, so that part of the rule is not met. |
| Texture atlas, ASTC | One 1024 px atlas for everything, imported VRAM-compressed high quality: the APK carries the `.astc.ctex`. |
| Physics in `_physics_process` only | Yes. Cameras, HUD and particle follow run in `_process` and only read. |
| Object pooling | Debris shards, skin chunks, fire/smoke/dust emitters and FRED bodies all exist from scene load. |
| No per-frame allocations | Steady-state flight shows zero object-count growth over 540 ticks (`tools/bench.gd`). Crash events allocate (recorder keys, event records); HUD text formats at 10 Hz. |
| Cap, sleep, pool debris | Shards 24/48/80 and chunks 120/240/320 by quality, frozen to static 0.6-0.7 s after stopping (still solid to other loose pieces), reused only once settled. |
| Profile and report frame times | `tools/bench.gd` headless; on device the HUD shows FPS, frame ms and sim ms when "show FPS" is on. |

Other load-shedding:

- Seats and dummies are dormant until 1.2 s before an impact.
- Dummies wake two per tick and skin chunks spawn six per tick, so a hard hit
  does not land all its set-up cost on one frame.
- Once the wreck has stopped, `Aircraft.rest()` stops the flight model,
  structure monitor and cabin, and every body may sleep.
- Low quality also drops shadows. Shadows use 2 (medium) or 4 (high)
  cascades with a 25-40 m sharp first split, a 4096 map and soft filtering:
  one orthogonal map over 180 m gave ~18 cm texels and blocky shadows.

Render cost (fixed after "it lags even on my high-end phone"):

- **Frame cap and render height.** `Engine.max_fps = 60` (also
  `run/max_fps`) so a 120 Hz phone does not run its GPU flat out and then
  thermal-throttle. 3D renders at a fixed target height of 540 / 720 / 900 px
  by quality (`GameState.apply_quality`, re-run on `size_changed`) instead of
  a fixed scale of the native panel, which on a 1440p phone was 2-3x the
  pixels of a mid-range one. The HUD stays native.
- **Merged intact skin.** Each part's non-hinged skin pieces are merged into
  one "Intact" mesh at build time; the separate piece nodes stay hidden until
  the first panel tears off (`AircraftPart.release_piece`). About 180 draw
  calls became about 20 for an airliner.
- **Shadow proxies.** Skin pieces and chunks cast no shadow. Each part casts
  one shadow from a "Shadow" node (its far mesh, shadows only).
- **Cutaway shader variant.** `airframe.gdshader` and `airframe_cut.gdshader`
  both include `airframe.gdshaderinc`; only the `_cut` variant (with
  `#define CUTAWAY`) has the `discard`, so normal flight keeps early depth
  testing. `AirframeBuilder.set_cutaway_shader()` swaps them.
- **Trees** (`WorldTrees`, `shaders/world_tree.gdshader`): conifers are a
  trunk under five irregular 8-sided tiers (96 triangles, dark at the
  bottom, light at the top), broadleaf trees a flared trunk under four
  lumpy overlapping crown masses whose grid points are pushed in or out by
  up to 18 % (`_lumpy`, about 130 triangles); they were 36 and 34
  triangles of smooth cones and a dome. One shader draws them: leaf clumps
  from world-position noise (a few decimetres across, sunlit tips
  yellower, hollows bluer), a ragged silhouette (fragments seen edge-on
  are discarded where a second noise is low), furrowed bark (UV2.x = 1),
  cloud shadows like the ground, and sway from the root up (crown moves
  most, leaves flutter faster), its strength set from the weather preset
  (`WorldTrees.set_wind`, 0.12 calm .. 1 storm). No LODs: tiles cannot be
  LOD'd per tree and the felling code addresses one MultiMesh per tile.
  Not measured on a phone; if forests cost too much, the first thing to cut
  is the tiers/masses.
- **Trees** are tiled 1.5 km MultiMeshes drawn to 3.2 km (were one batch
  for the whole map, 208k triangles in view). Glow only at high quality.
  Buildings cast no shadows. `max_physics_steps_per_frame=2`.
- The HUD's FPS line shows GPU, CPU and simulation ms.

Software-rendered (lavapipe) A380 in flight, before / after:
102.8 ms / ~62-67 ms per frame, 407 / ~150 draw calls, 286k / 80-97k
triangles. Lavapipe says nothing about phone speed; it shows the relative
cost only. Not done yet: baking the ground shader into a texture, a texture
for the title text instead of the distance-field segments, back-face culling
on the intact skin.

Simulation cost per physics tick, measured headless on the build machine
(4-core x86-64, no renderer), milliseconds as average / 99th percentile / worst:

| Aircraft | Cruise | Crash | Wreck at rest |
|---|---|---|---|
| Wide-body (344 seats, 8 FREDs) | 0.60 / 0.98 / 3.3 | 1.65 / 3.15 / 5.7 | 0.26 / 0.62 / 0.7 |
| Narrow-body (182 seats, 8 FREDs) | 0.55 / 1.04 / 1.3 | 1.52 / 2.82 / 4.7 | 0.30 / 0.65 / 1.3 |
| Fighter (1 seat, 1 FRED) | 0.60 / 1.16 / 4.8 | 0.81 / 1.61 / 3.5 | 0.25 / 0.60 / 2.2 |

Of the crash figure about 0.5 ms is GDScript and the rest the Jolt step, with
up to ~130 loose bodies on top of ~90 airframe and dummy bodies. A mid-range
phone core is several times slower than this machine, so expect a few ms per
tick in a crash. **Rendering cost is not in these numbers and has not been
measured on any device.**

## Conventions

- **Units:** SI everywhere (m, kg, s, N, rad). Data fields authored in degrees
  carry a `_deg` suffix and are converted once at load.
- **Axes:** Godot's. `-Z` forward, `+Y` up, `+X` right wing. Body-frame vectors
  are named `*_local`, world-frame `*_world`.
- **Physics:** all forces in `_physics_process` / `_integrate_forces`, never
  in `_process`. Never write a body's transform or velocity to steer it.
- **Allocations:** none per frame in gameplay code. Reuse arrays, pool
  debris/particles, no string formatting outside throttled UI updates.
- **GDScript:** static typing on every variable, parameter and return; tabs;
  `snake_case` files, `PascalCase` `class_name`; `##` doc comments say why,
  not what. Private members start with `_`.
- **Scenes:** unique-name (`%Node`) lookups, not long node paths.
- **Tests:** `tests/smoke_<area>.gd` extends `SceneTree`, prints exactly one
  `SMOKE PASS: ...` or `SMOKE FAIL: ...` line and exits 0 / 1.

## Decisions

Made without asking, per the brief. Revisit if they stop fitting.

- **Project location.** The brief says `/crash-lab`; the project lives at
  `crash-lab/` inside the repo so it can be committed (`/crash-lab` is a
  symlink to it on the dev machine).
- **Godot 4.4.1** stable, the first 4.4 patch release with Jolt built in.
- **Prebuilt export template, not a Gradle build.** No plugins need custom
  Java, and it removes the NDK compile from every export. The NDK is still
  installed in case a Gradle build is needed later.
- **arm64-v8a only.** Every device in the target range is 64-bit, and one ABI
  keeps the engine's share of the APK at about 25 MB instead of 100+.
- **JDK 17** for the export (Godot 4.4's supported version), even where a
  newer JDK is also installed.
- **Default linear and angular damping are 0** (`project.godot`). Godot's 0.1
  default silently removed ~5% of free-fall speed in the first smoke test;
  drag is modelled explicitly, so hidden damping would corrupt the physics.
- **60 Hz physics with physics interpolation on.** Matches the frame target;
  `max_physics_steps_per_frame=2` so a slow frame degrades instead of spiraling
  (the game slows down rather than catching up with a burst of steps).
- **Procedural geometry.** Airframes, cabins and dummies are generated from
  data rather than imported models. This is what makes "new plane by data
  only" true, and it keeps the APK small.
- **`emulate_touch_from_mouse` is on** so touch UI can be driven on desktop.

## Gotchas found the hard way

- **Never feed a light body's own velocity into a stiff force on it.** Tyre
  and damper forces computed from the 1 t gear leg's velocity overshot every
  step and made the legs fight the joint solver (the aircraft crept sideways).
  `GearUnit` takes contact velocity from the assembly's root part instead.
- **No threaded resource loading.** It failed at random under `--fixed-fps`
  ("Parse Error" on scripts/resources) and the first device test reported
  aircraft that never loaded. Loading is main-thread, sliced across frames.
- **A node placed in `_process` must not be physics-interpolated.** The
  camera was, and the engine warned on every frame ("Interpolated Camera3D
  triggered from outside physics process"): on a device that is judder.
  The camera has interpolation off and reads the target's interpolated
  transform.
- **`PhysicsServer3D.set_active()` is global and survives scene changes.**
  The replay turned physics off and nothing turned it back on, so the flight
  after REPLAY -> RESTART started frozen (dead controls), and the next pause /
  resume switched it on all at once and tore the aircraft apart. GameState
  and FlightScene now switch it back on; the playtest checks the restarted
  aircraft moves.
- **In Godot's Jolt a collision mask is one-way.** A body only responds to
  bodies whose layer is in its own mask, and treats a body it touches but
  that does not see it as infinitely heavy (two 100 kg boxes: the one whose
  mask lacks the other's layer carried it along at full speed). Loose panels
  and shards therefore have the airframe in their mask and the airframe does
  not have them; the other way round, a 20 kg shard under a sliding hull hit
  it like a wall and a gentle belly landing broke 8-13 joints at 70 g. The
  airframe also skips those one-way contacts in `_integrate_forces`, since
  Jolt still reports them.
- **Turn on a loose piece's airframe collisions only once it is clear.**
  Panels start inside the hull they came off and belly panels ride along
  under it; enabled while buried (even after a fixed 0.25 s grace) the
  contact disturbed the airframe and threw the F-16 pilot out of a 9 g belly
  landing. `AirframeClearance` checks with a shape query every 4 ticks.
- **Settled debris is on its own layer (`settled_debris`)**, solid to other
  loose pieces but not to the airframe, so a sliding hull does not stub into
  panels lying on the runway.
- **Pools must never recycle a body that is still in use.** The chunk and
  debris pools recycled round-robin, so a big crash made the oldest flying
  panels vanish about a second in. A body is reused only after its piece has
  settled, leaving a static copy behind, and skin is only torn off while a
  body is free (`CrashDirector.shed_room`).
- **Clamp what the OS says about the safe area.** A wrong-orientation safe
  rect would push the flight controls off screen; `UiStyle.safe_margins`
  caps each margin at 7 % of the display.
- **Autoload globals are invisible to `--check-only`.** Autoload scripts carry
  a `class_name` and a static `instance()`; use that, not the bare global.
- **`SceneTree._initialize()` runs before the root is in the tree.** Tests
  build their scene on the first `_process`/`_physics_process` call.
- **"Jolt job system exceeded the maximum number of jobs"** appears now and
  then in headless fixed-fps runs, where steps run back to back with no frame
  pacing. Non-deterministic, harmless there; investigate if seen on device.

- **Spawn height sign.** `ground_clearance` was once computed with the CG
  offset subtracted instead of added; the aircraft spawned 0.5 m high and the
  drop alone loaded the gear to 57 % of break. If parked joint loads are not
  flat from the first tick, check the spawn pose.
- **Retracted gear has its collider disabled.** A leg torn off in that state
  fell through the ground until `detach()` re-enabled it.

- **GDScript enums must not shadow native classes.** `enum Control` in a
  script fails to parse ("shadows a native class").
- **Primitive meshes have 0..1 UVs**, which span the whole atlas. Anything
  using `BoxMesh`/`CapsuleMesh` with the airframe material sets the
  `uv_rect` instance uniform to one tile (`AirframeBuilder.tile_rect`).
- **Never joint a frozen body to a moving one.** Dormant FRED limbs are
  frozen; their joints are created unwired and only get node paths in
  `Fred.activate()`. Wired earlier, the belt would pin the fuselage in place.

- **A MultiMesh edited at run time must not be physics-interpolated.** The
  world's tree and building MultiMeshes inherited interpolation; the first
  `set_instance_transform` from `_process` (a falling tree) left every
  other instance in the tile with a zero transform and colour, so the
  forest vanished and the felled trees turned black. Their instances have
  `PHYSICS_INTERPOLATION_MODE_OFF`.

- **Never let a sliding hull cross a seam between two static bodies.** In
  Jolt a box butted flush against a height field (or two height fields
  side by side), even perfectly coplanar, gave a 20 t hull sliding at
  50 m/s a ~40 g jolt (an internal edge across two bodies cannot be
  smoothed). Each dug cell's collider reaches 5 m past the cell and dips
  0.04 m at its border, rising 0.03 m over the neighbour's rim, so each
  body's edge lies under the other's surface (`TerrainDamage._edge_profile`).
- **Height-field cells are not as smooth as the slab, and furrows must not
  collide.** Even flat height-field cells turned a straight A320 grass belly
  slide (831 m) into a 690 m ground loop, and real furrows under the hull
  gave 77 g and 10 broken joints. So only craters change the colliders.
- **A height field has no thickness.** Bodies pushed half under it fall
  through: the stowed gear legs of a dive, re-enabled inside the ground,
  dropped 11 m into the pit. Thick floor blocks fill a dug cell up to
  0.15 m under its lowest point.
- **`queue_free()` keeps a body colliding until the frame ends.** Replaced
  ground slabs get `collision_layer = 0` first.
- **A MultiMesh cannot be read back headless.** The dummy renderer stores no
  instance data: `get_instance_transform` returned identity, so the first
  rubble heap was cut from 1 m boxes at the world origin, on the runway,
  and stopped the next belly-landing test after 160 m. `WorldBoxes` keeps
  the data (`transform_of`, `color_of`, `custom_of`).

- **`WorldMeshBuilder.blob()` faces must wind clockwise seen from above.**
  It emitted them counter-clockwise, so the lake was back-face culled and
  had never been visible; the fix flipped the index order.
- **A static factory that calls its own class's `new()` leaks the script.**
  `static func make() -> Weather: return Weather.new()` left "1 resources
  still in use" at exit. Use an instance method (`Weather.configure`).
- **A new `class_name` needs `--import`** before tests or `--check-only`
  can resolve it.
- **Stowed gear hangs below the belly.** The water module skips a gear leg
  that is retracted (joint intact, `gear_ratio < 0.5`); otherwise the
  stowed leg took the water drag of a full wheel truck and tore off.
- **Ground slabs are all named `Ground*`.** `tools/world_stats.gd` tells the
  ground from runway intruders by that prefix.

- **Debug APKs must all be signed with `keystore/debug.keystore`.** Each
  cloud machine used to make its own debug key, and the phone refused every
  new APK as an update ("package conflicts with an existing package").
  The debug key is committed (default password `android`, nothing secret);
  `tools/export_apk.sh` signs with it and fails if the APK's certificate
  does not match. Never regenerate it: every installed copy would have to be
  uninstalled again. `keystore/.gdignore` keeps it out of the APK.

- **`set -e` ignores failures inside `&&` chains.** `tools/gate.sh` once
  printed ALL GATES PASS after a smoke failure; each gate is now checked
  explicitly.
- **A resting aircraft stops refreshing its cached part state.** After
  `Aircraft.rest()`, read `linear_velocity` from the body, not `lin_vel`.

- **The 747's measured tail cone breaks it on a gentle belly landing.** With
  the taper starting at the measured 45 m station, a 1.8 g gear-up landing
  broke 10 of 22 joints. `gen_aircraft.gd` starts it at 52 m instead.
  Open issue: the cause (probably part mass/inertia from the narrower
  aft section, or the contact shape) has not been found.

## Not verifiable in this environment

No Android device or emulator is attached to the build machine, so:

- The APK has never been launched. Exports are checked for signature, ABI,
  manifest and size only.
- Frame rate on a phone is unknown. The simulation numbers above are from a
  desktop CPU with no renderer; draw-call and fill-rate cost (two-sided skin,
  ~100-140 skin pieces up close, smoke overdraw) need a real device.
- Touch feel, safe-area fit and the gyro axis signs are untested.
- Visuals were checked in software-rendered screenshots (lavapipe), in both
  the Mobile and Forward+ renderers; they say nothing about speed. The cloud
  ray march (8 steps on phones at medium) is the largest new per-pixel
  cost and has not been measured on a phone.
- The Windows build has never been started on Windows (the Linux export of
  the same launcher passes `tools/launcher_test.sh`). It is unsigned, so
  SmartScreen asks once ("More info", "Run anyway").
- Published files are checked from this machine with curl (the same URLs
  the launcher reads); the launcher's own download from GitHub is confirmed
  only by the user's device.
- The replay is tested for playing, seeking, covering the final crash and
  restoring the wreck; it has been looked at in software-rendered stills, not
  watched in motion.
- The first on-device report (aircraft not loading, off-centre loading
  screen) could not be reproduced on desktop. The suspected causes were
  removed; whether that fixed it on the phone is not known until it is
  installed again.
