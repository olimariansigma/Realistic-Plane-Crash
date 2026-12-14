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
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
#endif
}


void fragment() {
#ifdef DAMAGED
	float hd = hole_dist(v_world);
	bool inner = !FRONT_FACING;
	bool cut = false;
	vec3 cut_q = v_world;
	vec3 cut_n = vec3(0.0, 1.0, 0.0);
	float cut_t = 0.0;
	if (hd < 0.0) {
		// Solid inside: a skin fragment in a hole shows the hole's wall behind
		// it; from the back, or through a tunnel with no wall, look on past.
		if (inner || !hole_wall(v_world, CAMERA_POSITION_WORLD, hd, cut_q, cut_t, cut_n)) {
			discard;
		}
		cut = true;
	}
#endif
	float st = floor(v_info.x + 0.5);
	float seed = v_info.y;
	vec3 base = v_base;
	vec3 col = base;
	float rough = 0.9;
	float spec = 0.15;
	vec3 emis = vec3(0.0);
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
			// Roof clutter: air handlers, skylights, vents, on a 7 m grid.
			vec2 rc = floor(vec2(ru, rv) / 7.0);
			float rh = hash21(rc + seed * 5.0);
			vec2 rl = vec2(ru, rv) - rc * 7.0;
			float rk = 1.0 - smoothstep(0.0, 2.0, e) ;
			if (rh < 0.12) {
				float inr = step(1.5, rl.x) * step(rl.x, 4.5) * step(1.5, rl.y) * step(rl.y, 3.5);
				col = mix(col, vec3(0.5, 0.52, 0.54) * (0.8 + 0.2 * hash21(rc + 3.0)), inr * (1.0 - rk));
				col *= 1.0 - 0.25 * inr * step(rl.x, 1.8) * (1.0 - rk);
			} else if (rh < 0.2) {
				float inr = step(2.0, rl.x) * step(rl.x, 5.0) * step(2.0, rl.y) * step(rl.y, 4.0);
				col = mix(col, vec3(0.22, 0.34, 0.44), inr * (1.0 - rk));
			} else if (rh < 0.28) {
				float d = length(rl - vec2(3.5)); 
				col = mix(col, vec3(0.38), (1.0 - smoothstep(0.55, 0.65, d)) * (1.0 - rk));
				col = mix(col, vec3(0.1), (1.0 - smoothstep(0.3, 0.4, d)) * (1.0 - rk));
			}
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
			// Wheels under the arches, head and tail lamps, a window line.
			float wheel = (1.0 - smoothstep(0.1, 0.13, length(vec2((fu - 0.2) * 2.2, fv - 0.14)))) + (1.0 - smoothstep(0.1, 0.13, length(vec2((fu - 0.8) * 2.2, fv - 0.14))));
			col = mix(col, vec3(0.015), clamp(wheel, 0.0, 1.0));
			float lamp = step(fv, 0.42) * step(0.3, fv) * (step(fu, 0.06) + step(0.94, fu));
			col = mix(col, fu < 0.5 ? vec3(0.9, 0.85, 0.7) : vec3(0.6, 0.05, 0.04), lamp);
			col = mix(col, base * 0.55, step(abs(fv - 0.52), 0.02));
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
			// Glass reflects the sky at a glancing angle.
			float fres = pow(1.0 - clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0), 4.0);
			gl = mix(gl, vec3(0.5, 0.66, 0.84) * (0.6 + 0.4 * sky), fres * 0.6);
			float lit = step(hash21(id + seed * 57.0), 0.09) * win;
			gl = mix(gl, vec3(0.9, 0.75, 0.5) * 0.6, lit * 0.8);
			// Window furniture: concrete sill below, shadowed lintel above, a
			// frame round the opening, mullions in curtain walls.
			float within_x = step(wr.x - 0.03, f.x) * step(f.x, wr.z + 0.03);
			if (st > 0.5 && st < 4.5) {
				float sill = step(wr.y - 0.08, f.y) * step(f.y, wr.y) * within_x;
				wall = mix(wall, wall * 1.28 + 0.03, sill * (1.0 - fade));
				float lintel = step(wr.w, f.y) * step(f.y, wr.w + 0.05) * within_x;
				wall = mix(wall, wall * 0.72, lintel * (1.0 - fade));
				float ring = (1.0 - win) * step(-0.035, inx) * step(-0.035, iny);
				wall = mix(wall, vec3(0.78, 0.8, 0.82) * (0.8 + 0.2 * (1.0 - fade)), ring * 0.8 * (1.0 - fade));
			} else if (st < 0.5) {
				float mx = min(f.x, 1.0 - f.x) * cw;
				float mull = 1.0 - smoothstep(0.02, 0.05, mx);
				float tr = min(f.y, 1.0 - f.y) * fhe;
				mull = max(mull, 1.0 - smoothstep(0.02, 0.05, tr));
				gl = mix(gl, vec3(0.5, 0.53, 0.56), mull * 0.75 * (1.0 - fade));
			}
			vec3 detail = mix(wall, gl, win);
			// Parapet: a lighter band at the top of the wall with a shadow line under it.
			float par = step(H - 0.45, v);
			float par_line = step(H - 0.56, v) * (1.0 - par);
			detail = mix(detail, base * 1.12, par * (1.0 - fade) * 0.8);
			detail = mix(detail, detail * 0.65, par_line * (1.0 - fade));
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
		// Aggregate in the break, and rusty reinforcing bars in some pieces.
		col *= 0.9 + 0.2 * hash21(floor(q * 22.0) + seed * 3.0);
		vec2 rb = abs(fract(q * 4.0) - 0.5) * 0.25;
		float rebar = (1.0 - smoothstep(0.004, 0.012, min(rb.x, rb.y))) * step(0.62, fract(seed * 7.3));
		col = mix(col, vec3(0.32, 0.15, 0.08), rebar * 0.8);
		// Cracks.
		vec2 g = abs(fract(q * 0.9 + vec2(n1, n2) * 0.2) - 0.5);
		col *= 1.0 - 0.35 * (1.0 - smoothstep(0.0, 0.05, min(g.x, g.y)));
		emis = vec3(0.0);
		rough = 1.0;
		spec = 0.05;
	}
#ifdef DAMAGED
	if (cut) {
		// The wall of the hole: broken concrete, darker the deeper it is,
		// lit like any surface (its normal is the wall's).
		col = cut_concrete(cut_q, v_base) * (1.0 - 0.35 * smoothstep(0.5, 9.0, cut_t));
		col *= 0.7 + 0.3 * smoothstep(0.0, 1.2, cut_t);
		rough = 1.0;
		spec = 0.0;
		emis = vec3(0.0);
		NORMAL = normalize((VIEW_MATRIX * vec4(cut_n, 0.0)).xyz);
	} else if (inner) {
		// Seen through a tunnel with no end: the far side of the same solid.
		col = cut_concrete(v_world, v_base) * 0.5;
		rough = 1.0;
		spec = 0.0;
		emis = vec3(0.0);
	} else {
		// Broken, scorched edge around the hole.
		col *= mix(0.45, 1.0, smoothstep(0.0, 1.0, hd));
		rough = mix(1.0, rough, smoothstep(0.0, 1.0, hd));
		spec = mix(0.0, spec, smoothstep(0.0, 1.0, hd));
	}
#endif
	ALBEDO = col;
	ALBEDO *= cloud_shade((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, TIME);
	ROUGHNESS = rough;
	SPECULAR = spec;
	EMISSION = emis;
#ifdef DAMAGED
	// A cut wall lies behind the skin it is drawn on: the aircraft inside
	// the hole must still be in front of it.
	if (cut) {
		vec4 clip = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(cut_q, 1.0));
		DEPTH = clip.z / clip.w;
	} else {
		DEPTH = FRAGCOORD.z;
	}
#endif
}
