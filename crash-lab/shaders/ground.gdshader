shader_type spatial;
render_mode cull_back, specular_disabled;
#include "res://shaders/clouds.gdshaderinc"
#include "res://shaders/terrain_hole.gdshaderinc"
#include "res://shaders/detail.gdshaderinc"
// Countryside from world position: a patchwork of fields (pasture, young
// crop, wheat, ploughed, stubble, rape, fallow) with drilled rows, tramlines,
// headlands, hedgerows and farm tracks, mown airfield grass, forest floor,
// and near-field grain with bump lighting for speed cues.

uniform vec4 forests[16];
uniform int forest_count = 0;

varying vec2 wp;

float hash21(vec2 p) {
	// Wrap first: at kilometres from the origin the product loses precision
	// and the noise turns blocky.
	p = mod(p, 1024.0);
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
			mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

// What a field grows: 0 pasture, 1 young crop, 2 wheat, 3 ploughed, 4 stubble,
// 5 rape in flower, 6 fallow.
float field_kind(float h) {
	float k = 0.0;
	k += step(0.2, h) + step(0.38, h) + step(0.52, h) + step(0.66, h) + step(0.78, h) + step(0.88, h);
	return k;
}

vec3 field_colour(float k) {
	vec3 c = vec3(0.3, 0.46, 0.16);
	c = mix(c, vec3(0.22, 0.44, 0.11), step(0.5, k));
	c = mix(c, vec3(0.66, 0.56, 0.27), step(1.5, k));
	c = mix(c, vec3(0.34, 0.24, 0.15), step(2.5, k));
	c = mix(c, vec3(0.6, 0.52, 0.3), step(3.5, k));
	c = mix(c, vec3(0.76, 0.66, 0.16), step(4.5, k));
	c = mix(c, vec3(0.36, 0.4, 0.2), step(5.5, k));
	return c;
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 p = wp;
	if (terrain_dug(p)) {
		discard;
	}
	float dcam = length(VERTEX);
	float pxm = max(fwidth(p.x), fwidth(p.y));
	vec2 warp = vec2(vnoise(p * 0.0023), vnoise(p * 0.0023 + 31.7)) * 140.0;
	vec2 pw = p + warp;
	vec2 big = floor(pw / 1400.0);
	float ang = hash21(big) * 3.14159;
	float cs = cos(ang);
	float sn = sin(ang);
	vec2 q = vec2(cs * pw.x - sn * pw.y, sn * pw.x + cs * pw.y);
	vec2 csz = vec2(240.0, 170.0) * (0.8 + 0.5 * hash21(big + 7.0));
	vec2 cell = q / csz;
	vec2 id = floor(cell) + big * 31.0;
	vec2 f = fract(cell);
	float h = hash21(id);
	float kind = field_kind(h);
	vec3 col = field_colour(kind);
	float crop = step(0.5, kind) * (1.0 - step(2.5, kind)) + step(4.5, kind) * (1.0 - step(5.5, kind));
	float plough = step(2.5, kind) * (1.0 - step(3.5, kind));
	float stub = step(3.5, kind) * (1.0 - step(4.5, kind));
	float grass = (1.0 - step(0.5, kind)) + step(5.5, kind);
	// Every field is a little different: tint, and blotches of vigour and
	// moisture across it.
	vec3 jit = vec3(hash21(id + 11.0), hash21(id + 23.0), hash21(id + 37.0)) - 0.5;
	col *= 1.0 + jit * 0.16;
	col *= 0.84 + 0.32 * dt_fbm(p, 0.015625);
	// Drilled rows run along the field; a tramline every 24 m; ploughed ground
	// is ridged every 0.75 m.
	float rang = hash21(id + 3.0) * 3.14159;
	float u = dot(q, vec2(cos(rang), sin(rang)));
	col *= 1.0 + (0.1 * crop + 0.06 * stub) * sin(u * 25.13) * dt_lod(0.25, pxm);
	col *= 1.0 + 0.24 * plough * sin(u * 8.38) * dt_lod(0.75, pxm);
	col *= 1.0 + 0.04 * crop * sin(u * 2.4);
	col *= 1.0 - 0.14 * crop * dt_line(abs(fract(u / 24.0 + 0.5) - 0.5) * 24.0, 0.35, pxm);
	// Headland: the strip along the edge where the tractor turns.
	vec2 ed = min(f, 1.0 - f) * csz;
	float e = min(ed.x, ed.y);
	float head = 1.0 - smoothstep(1.5, 11.0, e);
	col = mix(col, vec3(0.32, 0.25, 0.16), head * 0.3 * (crop + stub));
	// Farm tracks along some field edges.
	float track = dt_line(abs(ed.x - 6.5), 1.5, pxm) * step(0.78, hash21(id + 51.0));
	col = mix(col, vec3(0.5, 0.43, 0.3) * (0.85 + 0.3 * vnoise(p * 0.5)), track * 0.8);
	// Hedgerows on field boundaries: a mottled canopy.
	float hw = 1.8;
	float hedge = clamp((hw - e) / max(pxm, 0.01) + 0.5, 0.0, 1.0);
	hedge *= 1.0 - smoothstep(10.0, 40.0, pxm);
	vec3 hcol = vec3(0.11, 0.21, 0.08) * (0.6 + 0.8 * dt_ns(p, 0.5)) * (0.8 + 0.4 * dt_ns(p, 2.0));
	col = mix(col, hcol, hedge * 0.9);
	// Mown airfield grass: mower stripes, drier and yellower in patches, clumps.
	vec2 ad = vec2(abs(p.x - 130.0) - 520.0, abs(p.y + 1400.0) - 1950.0);
	float am = 1.0 - smoothstep(0.0, 140.0, max(ad.x, ad.y));
	vec3 mown = vec3(0.22, 0.36, 0.14) * (1.0 + 0.05 * (2.0 * step(0.5, fract(p.x / 12.0)) - 1.0) * dt_lod(12.0, pxm));
	float dry = smoothstep(0.55, 0.85, vnoise(p * 0.021 + 17.0));
	mown = mix(mown, vec3(0.34, 0.37, 0.17), dry * 0.55) * (0.88 + 0.24 * vnoise(p * 0.09));
	col = mix(col, mown, am);
	// Forest floor.
	for (int i = 0; i < 16; i++) {
		if (i >= forest_count) { break; }
		vec4 fo = forests[i];
		float d = length(p - fo.xy) / fo.z;
		col = mix(col, vec3(0.1, 0.2, 0.08), (1.0 - smoothstep(0.7, 1.0, d)) * fo.w * 0.7);
	}
	// Near-field grain: patches, tufts, blades; a pale clover or daisy here
	// and there on grass; bare soil clods on ploughed ground.
	float near = 1.0 - smoothstep(30.0, 350.0, dcam);
	float g1 = vnoise(p * 0.7);
	float g2 = vnoise(p * 3.1);
	col *= 1.0 + near * (0.16 * (g1 - 0.5) + 0.2 * (g2 - 0.5));
	float g3 = dt_h(floor(mod(p, 1024.0) * 12.0));
	float g4 = dt_h(floor(mod(p, 1024.0) * 40.0) + 5.0);
	col *= 1.0 + 0.13 * (g3 - 0.5) * dt_lod(0.08, pxm) + 0.1 * (g4 - 0.5) * dt_lod(0.025, pxm);
	float flower = step(0.994, dt_h(floor(mod(p, 1024.0) * 10.0) + 9.0)) * dt_lod(0.1, pxm) * (grass + am);
	col = mix(col, vec3(0.9, 0.88, 0.6), flower * 0.8);
	float clod = step(0.8, dt_ns(p, 8.0)) * plough * dt_lod(0.12, pxm);
	col *= 1.0 - 0.25 * clod;
	ALBEDO = col * 0.6;
	ALBEDO *= cloud_shade((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, TIME);
	ROUGHNESS = 1.0;
	// Bump lighting: the sun rakes across tufts and clods near the camera.
	float nb = 1.0 - smoothstep(50.0, 260.0, dcam);
	if (nb > 0.01) {
		vec3 nw = dt_bump_normal(p, mix(0.0, 0.3, nb) * (1.0 + 1.5 * plough));
		NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
	}
}
