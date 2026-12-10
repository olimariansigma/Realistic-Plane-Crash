#include "res://shaders/clouds.gdshaderinc"
#ifdef DAMAGED
#include "res://shaders/building_holes.gdshaderinc"
#endif
// Procedural facades for unit boxes drawn through one MultiMesh. Per instance:
// COLOR = base (wall) colour, INSTANCE_CUSTOM = (style, seed, roof type, band flag).
// Styles: 0 glass curtain wall, 1 concrete with punched windows, 2 brick,
// 3 painted metal, 4 vehicle, 5 warehouse, 6 rubble (broken concrete, all
// faces alike; RubblePool's shattered pieces). Roof type 1 = helipad.

varying vec4 v_fac;   // u, v (metres), face width, 1 for roofs
varying vec3 v_dims;  // box size in metres
varying vec4 v_info;
varying vec3 v_base;
#ifdef DAMAGED
varying vec3 v_world;
// The box itself (centre and its two horizontal axes), for the floors seen
// through a hole.
varying flat vec3 v_bc;
varying flat vec3 v_bx;
varying flat vec3 v_bz;
#endif

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void vertex() {
	vec3 sc = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	v_dims = sc;
	vec3 lp = VERTEX + vec3(0.5);
	vec3 n = abs(NORMAL);
	if (n.y > 0.5) {
		v_fac = vec4(lp.x * sc.x, lp.z * sc.z, sc.x, 1.0);
	} else if (n.x > 0.5) {
		v_fac = vec4(lp.z * sc.z, lp.y * sc.y, sc.z, 0.0);
	} else {
		v_fac = vec4(lp.x * sc.x, lp.y * sc.y, sc.x, 0.0);
	}
	v_info = INSTANCE_CUSTOM;
	v_base = COLOR.rgb;
#ifdef DAMAGED
	// The bottom face lies a hand over the pavement: seen from inside through
	// a hole it would otherwise be hidden by the ground at the same height,
	// and the interior drawn on it with it.
	if (NORMAL.y < -0.5) {
		VERTEX.y += 0.05 / sc.y;
	}
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_bc = MODEL_MATRIX[3].xyz;
	v_bx = normalize(MODEL_MATRIX[0].xyz);
	v_bz = normalize(MODEL_MATRIX[2].xyz);
#endif
}

#ifdef DAMAGED
// Looking from `ro` through an opening at the far side `pf` of this box: the
// first floor slab (a storey every `fhe` metres, the facade's own grid) the
// ray meets inside the building, where no hole has cut it away. Returns
// false if there is none. `down` is 1 when the ray meets its top side.
bool interior_floor(vec3 ro, vec3 pf, out vec3 q, out float down, out float kk) {
	q = pf;
	down = 0.0;
	kk = 0.0;
	vec3 d = pf - ro;
	float L = length(d);
	if (L < 0.01) { return false; }
	vec3 rd = d / L;
	if (abs(rd.y) < 0.002) { return false; }
	// Where the ray enters the box (box space, hole or not).
	vec3 rel = ro - v_bc;
	vec3 o = vec3(dot(rel, v_bx), rel.y, dot(rel, v_bz));
	vec3 r = vec3(dot(rd, v_bx), rd.y, dot(rd, v_bz));
	r = vec3(abs(r.x) < 1e-5 ? 1e-5 : r.x, r.y, abs(r.z) < 1e-5 ? 1e-5 : r.z);
	vec3 hb = v_dims * 0.5;
	vec3 t1 = (-hb - o) / r;
	vec3 t2 = (hb - o) / r;
	float te = max(max(min(t1.x, t2.x), min(t1.y, t2.y)), min(t1.z, t2.z));
	te = max(te, 0.0);
	// The storeys: the facade's own rules (see the wall branch of fragment()).
	float H = v_dims.y;
	float band = (v_info.w > 0.5 && (H > 12.0 || v_info.w > 1.5)) ? 4.5 : 0.0;
	float fh = mix(3.0, 3.6, fract(v_info.y * 13.7));
	float nfl = max(1.0, floor((H - band) / fh + 0.5));
	float fhe = (H - band) / nfl;
	float ymin = v_bc.y - H * 0.5;
	float y0 = ymin + band;
	float s = rd.y < 0.0 ? -1.0 : 1.0;
	float kf = (ro.y + rd.y * te - y0) / fhe;
	// k = -1 is the ground floor's own slab, just over the pavement (the
	// pavement shows through a box's bottom face otherwise).
	float kmin = band > 0.5 ? -1.0 : 0.0;
	float k = clamp(s < 0.0 ? ceil(kf) - 1.0 : floor(kf) + 1.0, kmin, nfl - 1.0);
	for (int i = 0; i < 8; i++) {
		float yk = k < 0.0 ? ymin + 0.12 : y0 + k * fhe + (band > 0.5 ? 0.0 : 0.12);
		float t = (yk - ro.y) / rd.y;
		if (t > L) { break; }
		if (t >= te) {
			vec3 p = ro + rd * t;
			if (!hole_inside(p) && hole_dist(p) >= 0.0) {
				q = p;
				down = s < 0.0 ? 1.0 : 0.0;
				kk = k;
				return true;
			}
		}
		k += s;
		if (k < kmin || k > nfl - 1.0) { break; }
	}
	return false;
}

// What a floor slab looks like from above (carpet, desks) or below
// (ceiling, a few lamps), as the light it gives back; `lamp` is the share
// that is a lit panel.
vec3 slab_colour(vec3 q, float k, bool top, out float lamp) {
	lamp = 0.0;
	vec2 cell = q.xz / 3.0;
	vec2 id = floor(cell);
	vec2 f = fract(cell);
	float h = hole_hash(vec3(id, k));
	vec3 c;
	if (top) {
		c = mix(vec3(0.06, 0.065, 0.075), vec3(0.105, 0.105, 0.11), hole_hash(vec3(floor(q.xz * 1.5), k)));
		float desk = step(0.18, f.x) * step(f.x, 0.8) * step(0.2, f.y) * step(f.y, 0.5) * step(0.45, h);
		c = mix(c, vec3(0.12, 0.095, 0.075), desk);
	} else {
		c = vec3(0.12, 0.12, 0.115) * (0.8 + 0.4 * hole_hash(vec3(id, k + 7.0)));
		float panel = step(0.25, f.x) * step(f.x, 0.75) * step(0.3, f.y) * step(f.y, 0.7) * step(0.72, h);
		lamp = panel;
		c = mix(c, vec3(0.8, 0.75, 0.6), panel * 0.6);
	}
	return c;
}
#endif

void fragment() {
#ifdef DAMAGED
	float hd = hole_dist(v_world);
	if (hd < 0.0) {
		discard;
	}
	bool inner = !FRONT_FACING;
#endif
	float st = floor(v_info.x + 0.5);
	float seed = v_info.y;
	vec3 base = v_base;
	vec3 col = base;
	float rough = 0.9;
	float spec = 0.15;
	vec3 emis = vec3(0.0);
	float inwin = 0.0;
	if (v_fac.w > 0.5) {
		// ---- roof ----
		float ru = v_fac.x;
		float rv = v_fac.y;
		vec2 rd = v_dims.xz;
		float e = min(min(ru, rd.x - ru), min(rv, rd.y - rv));
		if (st > 2.5 && st < 3.5) {
			col = base * (0.92 + 0.08 * sin(ru * 3.0));
		} else if (st > 3.5 && st < 4.5) {
			col = base;
		} else {
			vec3 tar = vec3(0.24, 0.24, 0.26);
			float tile = hash21(floor(vec2(ru, rv) / 3.0) + seed * 91.0);
			col = tar * (0.85 + 0.3 * tile);
			vec2 sm = abs(fract(vec2(ru, rv) / 3.0 - 0.5) - 0.5) * 3.0;
			col *= 1.0 - 0.15 * (1.0 - smoothstep(0.0, 0.08, min(sm.x, sm.y)));
			col = mix(col, base * 0.85 + 0.1, 1.0 - smoothstep(0.35, 0.6, e));
			if (v_info.z > 0.5 && v_dims.y > 12.0) {
				// Helipad: ring and H.
				vec2 c = vec2(ru, rv) - rd * 0.5;
				float r = min(rd.x, rd.y) * 0.4;
				float d = length(c);
				col = mix(col, vec3(0.2, 0.22, 0.24), 1.0 - smoothstep(r, r + 0.5, d));
				col = mix(col, vec3(0.95, 0.8, 0.1), (1.0 - smoothstep(0.0, 0.5, abs(d - r * 0.92))) );
				vec2 q = c / r;
				float h = step(abs(q.x), 0.42) * step(abs(q.y), 0.6) * (1.0 - step(abs(q.x), 0.28) * (1.0 - step(abs(q.y), 0.1)));
				col = mix(col, vec3(0.95), h * step(d, r));
			}
		}
	} else {
		float W = v_fac.z;
		float H = v_dims.y;
		float u = v_fac.x;
		float v = v_fac.y;
		if (st > 3.5 && st < 4.5) {
			// ---- vehicle ----
			float fu = u / W;
			float fv = v / H;
			float glass = step(0.2, fu) * step(fu, 0.82) * step(0.52, fv) * step(fv, 0.88);
			col = mix(base, vec3(0.04, 0.06, 0.08), glass);
			col = mix(col, vec3(0.03), step(fv, 0.18));
			spec = mix(0.3, 0.8, glass);
			rough = mix(0.5, 0.15, glass);
		} else if (st > 2.5 && st < 3.5) {
			col = base * (0.92 + 0.08 * sin(u * 7.0));
		} else {
			// Flag 2: a piece cut from a building keeps its ground-floor band whatever its height.
			float band = (v_info.w > 0.5 && (H > 12.0 || v_info.w > 1.5)) ? 4.5 : 0.0;
			float fh = mix(3.0, 3.6, fract(seed * 13.7));
			float cwt = 1.7;
			if (st > 0.5 && st < 1.5) { cwt = 3.0; }
			else if (st > 1.5 && st < 2.5) { cwt = 2.8; }
			else if (st > 4.5) { cwt = 5.0; }
			cwt *= mix(0.9, 1.3, fract(seed * 5.1));
			float ncol = max(1.0, floor(W / cwt + 0.5));
			float cw = W / ncol;
			float vv = v - band;
			float nfl = max(1.0, floor((H - band) / fh + 0.5));
			float fhe = (H - band) / nfl;
			vec2 cell = vec2(u / cw, vv / fhe);
			vec2 f = fract(cell);
			vec2 id = floor(cell);
			float aa = max(fwidth(cell.x), fwidth(cell.y));
			float fade = smoothstep(0.25, 0.7, aa);
			vec4 wr = vec4(0.04, 0.08, 0.96, 0.88);
			vec3 glassc = vec3(0.2, 0.3, 0.4);
			float sky = 0.35 + 0.5 * clamp(v / max(H, 1.0), 0.0, 1.0);
			float wvar = 0.8 + 0.4 * hash21(id + seed * 37.0);
			float wfrac = 0.75;
			if (st < 0.5) {
				glassc = mix(vec3(0.04, 0.08, 0.13), vec3(0.3, 0.45, 0.6), sky) * wvar;
				wfrac = 0.78;
			} else if (st < 1.5) {
				wr = vec4(0.2, 0.25, 0.8, 0.8);
				glassc = mix(vec3(0.08, 0.11, 0.15), vec3(0.3, 0.4, 0.5), sky * 0.7) * wvar;
				wfrac = 0.33;
			} else if (st < 2.5) {
				wr = vec4(0.28, 0.18, 0.72, 0.85);
				glassc = mix(vec3(0.07, 0.1, 0.13), vec3(0.28, 0.38, 0.46), sky * 0.6) * wvar;
				wfrac = 0.29;
			} else {
				wr = vec4(0.1, 0.7, 0.9, 0.86);
				glassc = mix(vec3(0.1, 0.13, 0.16), vec3(0.4, 0.5, 0.58), sky * 0.5) * wvar;
				wfrac = 0.2;
			}
			float inx = min(f.x - wr.x, wr.z - f.x);
			float iny = min(f.y - wr.y, wr.w - f.y);
			float win = step(0.0, inx) * step(0.0, iny);
			float edge = smoothstep(0.0, 0.07, min(inx, iny));
			vec3 wall = base;
			if (st > 1.5 && st < 2.5) {
				float by = v / 0.077;
				float bx = u / 0.24 + 0.5 * mod(floor(by), 2.0);
				float brick = 1.0 - smoothstep(0.03, 0.12, max(fwidth(u), fwidth(v)) / 0.077);
				float mortar = max(step(fract(by), 0.14), step(fract(bx), 0.05));
				float bvar = hash21(vec2(floor(bx), floor(by)));
				wall = base * (0.88 + 0.24 * bvar);
				wall = mix(wall, vec3(0.62, 0.6, 0.56), mortar * 0.7);
				wall = mix(base, wall, brick);
			} else if (st > 4.5) {
				wall = base * (0.9 + 0.1 * sin(u * 9.0));
			} else if (st > 0.5) {
				wall = base * (1.0 - 0.1 * step(f.y, 0.06));
			} else {
				wall = mix(base, vec3(0.62, 0.64, 0.66), 0.55);
			}
			vec3 gl = glassc * mix(0.55, 1.0, edge);
			float lit = step(hash21(id + seed * 57.0), 0.09) * win;
			gl = mix(gl, vec3(0.9, 0.75, 0.5) * 0.6, lit * 0.8);
			inwin = win * (1.0 - fade);
			vec3 detail = mix(wall, gl, win);
			vec3 avg = mix(base, glassc * 0.9, wfrac);
			col = mix(detail, avg, fade);
			// Weathering: rain streaks run down from each window sill, and the
			// lowest storey is dirtied by splash and traffic grime.
			float below = step(f.y, wr.y) * smoothstep(0.0, 0.25, f.x - wr.x) * smoothstep(0.0, 0.25, wr.z - f.x);
			float streak = below * (1.0 - f.y / max(wr.y, 0.01)) * (0.4 + 0.6 * hash21(vec2(id.x, seed * 23.0)));
			float grime = 1.0 - smoothstep(0.0, 1.5, v);
			grime *= 0.6 + 0.4 * hash21(vec2(floor(u * 1.3), seed));
			col *= 1.0 - (0.14 * streak * (1.0 - fade) + 0.28 * grime);
			emis = vec3(1.0, 0.75, 0.4) * 0.28 * lit * (1.0 - fade);
			rough = mix(0.88, 0.22, win * (1.0 - fade));
			spec = mix(0.12, 0.7, win * (1.0 - fade));
			if (vv < 0.0) {
				// Ground-floor shopfront: dark glazing, pillars, coloured awnings.
				float sw = max(1.0, floor(W / 4.5 + 0.5));
				float sf = fract(u / (W / sw));
				float pillar = step(sf, 0.06) + step(0.94, sf);
				float aw = step(band - 1.0, v) * step(v, band - 0.4);
				vec3 awc = 0.35 + 0.5 * vec3(hash21(vec2(floor(u / (W / sw)), seed)), hash21(vec2(seed, floor(u / (W / sw)) + 3.0)), 0.3);
				float shop = step(0.5, v) * step(v, band - 1.0) * (1.0 - clamp(pillar, 0.0, 1.0));
				col = mix(base * 0.8, vec3(0.06, 0.09, 0.11) + 0.1 * hash21(vec2(floor(u / (W / sw)), seed + 5.0)), shop);
				col = mix(col, awc, aw);
				emis = vec3(0.0);
				rough = 0.5;
				spec = 0.4 * shop;
			}
		}
	}
	if (st > 5.5) {
		// ---- rubble ----
		vec2 q = v_fac.xy;
		float n1 = hash21(floor(q * 1.7) + seed * 37.0);
		float n2 = hash21(floor(q * 5.3) + seed * 11.0);
		col = mix(vec3(0.43, 0.41, 0.38), base, 0.35) * (0.72 + 0.22 * n1 + 0.12 * n2);
		// Cracks.
		vec2 g = abs(fract(q * 0.9 + vec2(n1, n2) * 0.2) - 0.5);
		col *= 1.0 - 0.35 * (1.0 - smoothstep(0.0, 0.05, min(g.x, g.y)));
		emis = vec3(0.0);
		rough = 1.0;
		spec = 0.05;
	}
#ifdef DAMAGED
	if (inner) {
		// The inside of the shell seen through a hole. Lit by hand (no sun:
		// the roof is over it): the floor slabs the facade's storeys imply
		// (carpet, desks, ceilings with a few lamps), then the far wall with
		// its windows as daylight. Brighter near the opening.
		vec3 q;
		float down;
		float kk;
		vec3 ro = CAMERA_POSITION_WORLD;
		bool slab = interior_floor(ro, v_world, q, down, kk);
		vec3 ic;
		vec3 daylight = vec3(0.0);
		float lamp = 0.0;
		float hq = hd;
		if (slab) {
			hq = hole_dist(q);
			ic = slab_colour(q, kk, down > 0.5, lamp);
		} else if (v_fac.w > 0.5) {
			// A roof seen from below, or the ground of the ground floor.
			bool looking_down = ro.y > v_world.y;
			ic = slab_colour(v_world, floor(v_world.y / 3.6), looking_down, lamp);
		} else {
			// The far wall: dark, with daylight in its windows.
			float storey = v_world.y / 3.6;
			float fl = 1.0 - smoothstep(0.0, 0.06, abs(fract(storey) - 0.5) - 0.44);
			ic = vec3(0.06, 0.057, 0.055) * (0.75 + 0.5 * hole_hash(vec3(floor(v_world.xz * 0.35), floor(storey))));
			ic += vec3(0.04) * fl;
			daylight = vec3(0.34, 0.43, 0.54) * clamp(inwin, 0.0, 1.0);
		}
		float near_open = 1.0 - smoothstep(0.0, 9.0, hq);
		vec3 glow = ic * (0.4 + 1.2 * near_open) + daylight;
		// Fires inside, or at least embers: the dark flickers orange by the opening.
		float flick = 0.6 + 0.4 * sin(TIME * 7.0 + hole_hash(floor(q * 0.5)) * 40.0);
		glow += vec3(0.4, 0.13, 0.03) * 0.22 * near_open * near_open * flick * (slab ? 1.0 : 0.5);
		glow += vec3(0.8, 0.75, 0.6) * lamp * 0.2;
		col = vec3(0.0);
		emis = glow;
		rough = 1.0;
		spec = 0.0;
	} else {
		// Broken, scorched edge around the hole.
		col *= mix(0.2, 1.0, smoothstep(0.0, 1.8, hd));
		rough = mix(1.0, rough, smoothstep(0.0, 1.0, hd));
		spec = mix(0.0, spec, smoothstep(0.0, 1.0, hd));
	}
#endif
	ALBEDO = col;
	ALBEDO *= cloud_shade((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, TIME);
	ROUGHNESS = rough;
	SPECULAR = spec;
	EMISSION = emis;
}
