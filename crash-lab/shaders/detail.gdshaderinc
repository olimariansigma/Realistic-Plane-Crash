// Procedural surface detail shared by the ground shaders (no textures: the
// APK stays small and nothing tiles). Reference values, linear albedo:
// new asphalt 0.04-0.05, aged 0.10-0.18, aged concrete 0.20-0.30, grass
// 0.15-0.25, bare soil ~0.17 (Wikipedia "Albedo", NREL, Sandia PVPMC).
//
// Every layer has a wavelength and fades out once a pixel covers a quarter of
// it (`dt_lod`), so nothing shimmers at a distance: a runway shows its
// aggregate from a metre away, its cracks and patches from a few tens of
// metres, its lanes and blotches from the air.
//
// Noise scales must be multiples of 1/1024 per metre (0.25, 0.5, 1, 2, 4 ...):
// positions are wrapped at 1024 m before they are scaled, which keeps the
// precision up at kilometres from the origin, and only whole lattice periods
// wrap without a seam.

float dt_h(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float dt_n(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(dt_h(i), dt_h(i + vec2(1.0, 0.0)), f.x),
			mix(dt_h(i + vec2(0.0, 1.0)), dt_h(i + vec2(1.0, 1.0)), f.x), f.y);
}

// Value noise of metre position `p` with `s` lattice cells per metre.
float dt_ns(vec2 p, float s) {
	return dt_n(mod(p, 1024.0) * s);
}

float dt_fbm(vec2 p, float s) {
	return 0.5 * dt_ns(p, s) + 0.3 * dt_ns(p, s * 2.0) + 0.2 * dt_ns(p, s * 4.0);
}

// 1 while a layer of this wavelength (m) is resolved by pixels of `px` metres.
float dt_lod(float wavelength, float px) {
	return 1.0 - smoothstep(0.12, 0.45, px / wavelength);
}

// Anti-aliased line of half width `hw` (m) at distance `d` (m).
float dt_line(float d, float hw, float px) {
	return clamp((hw - d) / max(px, 1.0e-4) + 0.5, 0.0, 1.0) * min(1.0, 2.0 * hw / max(px, 1.0e-4));
}

// Voronoi on lattice position p: x = F2 - F1 (near 0 on a cell border),
// y = hash of the nearest cell, z = a hash of the border itself (the two
// cells it separates, the same from either side: pick borders with it, not
// cells, or the cracks close into polygons).
vec3 dt_vor(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0;
	float d2 = 8.0;
	float id = 0.0;
	float id2 = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = vec2(dt_h(i + g), dt_h(i + g + vec2(37.1, 11.7)));
			float d = length(g + o - f);
			float cid = dt_h(i + g + vec2(5.3, 2.9));
			if (d < d1) {
				d2 = d1;
				id2 = id;
				d1 = d;
				id = cid;
			} else if (d < d2) {
				d2 = d;
				id2 = cid;
			}
		}
	}
	return vec3(d2 - d1, id, fract((id + id2) * 7.31 + id * id2 * 13.7));
}

// Height of rough ground (grass, soil, gravel) at metre position p, for bump
// lighting: 0..1.
float dt_rough(vec2 p) {
	return 0.5 * dt_ns(p, 2.0) + 0.3 * dt_ns(p, 8.0) + 0.2 * dt_ns(p, 32.0);
}

// Bump-mapped world normal of a flat surface from a height function, by
// central differences (6 noise reads). `amount` is the slope per unit height.
vec3 dt_bump_normal(vec2 p, float amount) {
	float e = 0.04;
	float gx = dt_rough(p + vec2(e, 0.0)) - dt_rough(p - vec2(e, 0.0));
	float gy = dt_rough(p + vec2(0.0, e)) - dt_rough(p - vec2(0.0, e));
	return normalize(vec3(-gx * amount, 2.0 * e, -gy * amount));
}

// Aged asphalt at metre position p (pixel footprint px): blotches of
// oxidised and fresher surface, 3 cm aggregate with the odd pale stone, tar
// sealed cracks, repair patches, oil. `seed` keeps neighbouring surfaces
// from matching. Returns the colour.
vec3 dt_asphalt(vec3 base, vec2 p, float px, float seed) {
	vec2 q = mod(p, 1024.0);
	float l_fine = dt_lod(0.05, px);
	float l_mid = dt_lod(0.5, px);
	float blot = dt_fbm(p + seed * 31.0, 0.125);
	if (px > 2.5) {
		// From the air only the blotches show.
		return base * (0.8 + 0.34 * blot);
	}
	float mid = dt_ns(p + seed * 7.0, 1.0);
	float grain = dt_h(floor(q * 32.0) + seed);
	float stone = step(0.94, dt_h(floor(q * 16.0) + 3.0 + seed));
	float f = 0.8 + 0.34 * blot;
	f *= 1.0 + 0.12 * (mid - 0.5) * l_mid;
	f *= 1.0 + 0.3 * (grain - 0.5) * l_fine;
	vec3 c = base * f;
	c = mix(c, c * 2.4 + 0.02, stone * l_fine * 0.45);
	// Repair patches: darker, newer rectangles with sharp edges.
	vec2 pc = floor(p / vec2(9.0, 15.0));
	float ph = dt_h(pc + seed * 13.0);
	vec2 po = vec2(dt_h(pc + 4.1), dt_h(pc + 9.7)) * vec2(3.0, 5.0);
	vec2 pl = p - pc * vec2(9.0, 15.0) - po;
	vec2 psz = vec2(2.5, 3.5) + vec2(dt_h(pc + 1.3), dt_h(pc + 6.1)) * vec2(3.0, 6.0);
	float patch_in = step(0.0, pl.x) * step(pl.x, psz.x) * step(0.0, pl.y) * step(pl.y, psz.y) * step(0.9, ph);
	c *= mix(1.0, 0.78 + 0.1 * grain, patch_in);
	float patch_edge = dt_line(min(min(pl.x, psz.x - pl.x), min(pl.y, psz.y - pl.y)), 0.03, px) * step(0.9, ph) * patch_in;
	c *= 1.0 - 0.4 * patch_edge;
	// Cracks: only some Voronoi borders of a 4 m mesh are open; sealed with
	// tar they read dark. Sub-pixel lines average into a faint darkening.
	if (px < 0.7) {
		vec3 v = dt_vor(q * 0.25 + seed * 3.0);
		float open = step(0.82, v.z);
		float cw = 0.01 + px * 0.1;
		float crack = (1.0 - smoothstep(0.0, cw, v.x)) * open;
		c *= 1.0 - crack * 0.5 * clamp(0.05 / max(px, 0.001), 0.15, 1.0);
	}
	// Oil: a few dark soft blotches.
	vec2 oc = floor(p / 17.0);
	float oh = dt_h(oc + seed * 5.0);
	vec2 oo = (vec2(dt_h(oc + 8.3), dt_h(oc + 2.2)) * 0.6 + 0.2) * 17.0;
	float oil = (1.0 - smoothstep(0.2, 1.1, length(p - oc * 17.0 - oo))) * step(0.9, oh);
	c *= 1.0 - 0.35 * oil;
	return c;
}

// Weathered concrete (slab surfaces, pavements, lots): per-slab tone,
// staining, a 2 cm grain, cracks that run in from slab corners, oil spots.
// `slab` is the slab size in metres.
vec3 dt_concrete(vec3 base, vec2 p, float px, float slab, float seed) {
	vec2 q = mod(p, 1024.0);
	float l_fine = dt_lod(0.04, px);
	float l_mid = dt_lod(0.4, px);
	vec2 sid = floor(p / slab);
	float tone = 0.92 + 0.16 * dt_h(sid + seed * 3.0);
	float stain = dt_fbm(p + seed * 19.0, 0.0625);
	if (px > 2.5) {
		return base * tone * (0.84 + 0.3 * stain);
	}
	float mid = dt_ns(p, 1.0);
	float grain = dt_h(floor(q * 40.0) + seed);
	float f = tone * (0.84 + 0.3 * stain);
	f *= 1.0 + 0.1 * (mid - 0.5) * l_mid;
	f *= 1.0 + 0.2 * (grain - 0.5) * l_fine;
	vec3 c = base * f;
	// Hairline cracks.
	if (px < 0.7) {
		vec3 v = dt_vor(q * (slab > 8.0 ? 0.125 : 0.5) + seed);
		float crack = (1.0 - smoothstep(0.0, 0.008 + px * 0.1, v.x)) * step(0.85, v.z);
		c *= 1.0 - crack * 0.32 * clamp(0.04 / max(px, 0.001), 0.15, 1.0);
	}
	// Tyre rubber and oil on the slabs: dark soft blotches.
	vec2 oc = floor(p / 13.0);
	vec2 oo = (vec2(dt_h(oc + 8.3), dt_h(oc + 2.2)) * 0.6 + 0.2) * 13.0;
	float oil = (1.0 - smoothstep(0.3, 1.6, length((p - oc * 13.0 - oo) * vec2(1.0, 1.6)))) * step(0.86, dt_h(oc + seed * 5.0));
	c *= 1.0 - 0.42 * oil;
	return c;
}

// Gravel and sand: loose stones of two sizes.
vec3 dt_gravel(vec3 base, vec2 p, float px) {
	vec2 q = mod(p, 1024.0);
	float l = dt_lod(0.06, px);
	float a = dt_h(floor(q * 24.0));
	float b = dt_h(floor(q * 6.0) + 11.0);
	return base * (0.8 + 0.4 * dt_ns(p, 0.5)) * (1.0 + (0.45 * (a - 0.5) + 0.25 * (b - 0.5)) * l);
}
