# Visual research notes

What the surface detail in the game is based on, what was found, and what was
decided from it. The game ships no photo textures (APK size, tiling, licences):
everything is procedural, in `shaders/detail.gdshaderinc` and the shaders that
include it. Search results were thin in places; where a value comes from
general practice rather than a source, it says so.

## Reflectance (albedo) ranges

Linear albedo, for PBR inputs. Sources disagree at the edges, so ranges are
used, not single values.

| Surface | Range | Used for |
|---|---|---|
| New asphalt | 0.04-0.05 | (not used: nothing in the game is new) |
| Aged asphalt | 0.09-0.18 | runway `0.125`, taxiway `0.15`, roads `0.12-0.13` |
| New concrete | 0.40-0.55 | - |
| Aged concrete | 0.20-0.40 | apron `0.36`, pavements `0.5` (lit by a bright sky, pale slabs) |
| Bare soil | ~0.17 | ploughed fields, headlands |
| Green grass | 0.15-0.25 | pasture, lawns, mown airfield grass |

Sources: Wikipedia "Albedo" (fresh asphalt 0.04, worn 0.12, soil 0.17, grass
0.25, new concrete 0.55); NREL (asphalt pavement 0.09-0.18, concrete 0.20-0.40,
doc 72589); Sandia PVPMC (dry asphalt 0.09-0.15, grass 0.15-0.25, concrete
0.25-0.35); a linear-RGB chart (new asphalt 0.04-0.05, aged 0.10-0.18, aged
concrete 0.2-0.3). An FHWA-sponsored study (NCAT, Auburn) found asphalt gets
lighter with age and concrete darker, converging after 10-15 years: so
aged asphalt is lighter than its new value and the runway is not near-black.

## Pavement surfaces

- Asphalt is laid in lanes about 4-5 m wide, each a slightly different batch
  with a joint between: `runway.gdshader` draws 4.6 m lanes with a tone per
  lane and a dark joint (general practice, not from a source found here).
- Aged asphalt has: 3 cm aggregate with pale stones, oxidised and fresher
  blotches, tar-sealed cracks (dark lines), darker rectangular repair
  patches with sharp edges, oil spots. `dt_asphalt`.
- Concrete slabs (aprons, 25 m; pavements, 1.5 m; plain, 5 m): per-slab tone,
  stains, hairline cracks, oil, sealed joints darker than the slab.
  `dt_concrete`.
- Runway rubber: main gears put two dark smears at every touchdown, mostly
  150-600 m from each threshold, in wheel paths (about 3-8 m off the
  centreline); it blackens the paint it lies on and makes the surface a little
  glossier. The FAA AC 150/5340-1 (current edition 1M, change 1, 2020) was
  found but its figures were not readable from search results; touchdown-zone
  markings in the game follow the existing 150 m bar pattern (coded in 500 ft /
  150 m steps, bars within 900 ft of the midpoint omitted per the AC).
- Roads: polished, oily wheel paths in each lane, a dirt gutter against the
  kerb, manhole covers (general practice).

## Terrain

No mobile-specific source was found. What is done is standard practice:
per-field colour jitter and large-scale vigour/moisture blotches to hide the
patchwork's regularity (anti-tiling by variation, not by texture blending);
every detail layer fading with the pixel footprint so nothing shimmers. The
field kinds (pasture, young crop, wheat, ploughed, stubble, rape in flower,
fallow), drilled rows at 0.25 m, tramlines every 24 m, ridged ploughing at
0.75 m, headlands (the strip where the tractor turns), farm tracks and
hedgerow canopies are from general knowledge of European farmland. Layered
macro/micro noise is the approach credited to the Ghost of Tsushima grass
talk (GDC 2021, cited by the bevy_feronia shader source; the talk itself was
not read).

Bump lighting without a normal map: a height function of position, normal from
central differences, only within 260 m of the camera (`dt_bump_normal`). The
derivative-based alternative (`dFdx` of height) was rejected: Epic's
documentation warns of 2x2 block artefacts. Filter width from derivatives, used
to fade procedural layers, is also from that documentation.

## Aircraft weathering

From modelling references (aircraft finishing guides, several forum threads;
no airliner-specific authority was found):

- Dirt collects in panel lines and around rivets; the gaps fill with dark
  grime and aluminium rubbing.
- On flat surfaces (wings) streaks run along the airflow, on vertical
  surfaces they run down with the rain.
- Exhaust staining sits near the engine exits; "less is more".
- An airliner parked outside is more subtly weathered than a model usually is;
  the paint is glossy and the grime light.
- Frame pitch of an Airbus fuselage is about 534 mm (21 in): the A318 cargo
  door cut-out is "one frame pitch" shorter by 534 mm in a maintenance
  course extract. Rivet pitch and row counts were not found (Airbus SRM is not
  public). The game's circumferential seam spacing is `panel_lines.x`.

## Facades

Found: Substance Designer breakdowns (curve-based bevels for window frames,
the outer frame as the window shape with a positive bevel), Blender generators
that split glass, frames, shutters, supports and decoration, and the RWTH
Aachen work on view-dependent procedural facades. None gives numbers. The game
keeps its analytic facade (one shader for all buildings) and adds what a
facade shows at 20-100 m: sills and lintels, mullions in curtain walls, a
parapet band, grazing-angle sky reflection in glass, roof clutter.

## Not done / not known

- Photo textures: none. Nothing here has been compared against photographs.
- Rivets: drawn only where a pixel is smaller than the rivet pitch.
- Phone cost: none of the new shader layers has been measured on a device.
  Each is gated by distance and pixel footprint; the near-field ground bump
  is the most expensive (6 noise reads of 3 octaves per pixel within 260 m).
