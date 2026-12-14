shader_type spatial;
render_mode cull_back;
#include "res://shaders/clouds.gdshaderinc"
// Lake: UV.x is 0 at the centre and 1 at the shore; sand band at the rim.
// Wind ripples: two drifting noise octaves tilt the normal, so the sky's
// reflection breaks up and the sun glints; they fade out with distance,
// where they would only shimmer.

varying vec2 wp;

float hash21(vec2 p) {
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

// Slope of the noise at p (finite differences).
vec2 ripple(vec2 p) {
	float c = vnoise(p);
	return vec2(vnoise(p + vec2(0.3, 0.0)) - c, vnoise(p + vec2(0.0, 0.3)) - c) / 0.3;
}

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	float d = UV.x;
	float n = vnoise(wp * 0.25);
	float n2 = vnoise(wp * 0.9 + 5.0);
	vec3 deep = vec3(0.04, 0.17, 0.27);
	vec3 shallow = vec3(0.14, 0.4, 0.45);
	vec3 col = mix(deep, shallow, smoothstep(0.4, 0.92, d));
	col *= 0.9 + 0.2 * n;
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	col = mix(col, vec3(0.55, 0.7, 0.85), fres * 0.7);
	float sand = smoothstep(0.93 + 0.03 * n, 0.95 + 0.03 * n, d);
	// Lapping foam along the shore and a few wind lanes of lighter water.
	float lap = 0.5 + 0.5 * sin(TIME * 0.9 + n * 12.0 + d * 40.0);
	float foam = smoothstep(0.84 + 0.02 * n, 0.93, d) * (1.0 - sand) * (0.35 + 0.65 * lap) * smoothstep(0.35, 0.75, vnoise(wp * 0.7 + vec2(TIME * 0.2, 0.0)));
	col = mix(col, vec3(0.78, 0.84, 0.86), foam * 0.7);
	col = mix(col, col * 1.18 + 0.01, smoothstep(0.55, 0.85, vnoise(wp * vec2(0.05, 0.4) + vec2(0.0, TIME * 0.05))) * 0.3 * (1.0 - sand));
	col = mix(col, vec3(0.7, 0.63, 0.46) * (0.9 + 0.2 * n2), sand);
	ALBEDO = col;
	ROUGHNESS = mix(0.06, 0.95, sand);
	SPECULAR = mix(0.9, 0.1, sand);
	ALBEDO *= cloud_shade((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, TIME);
	float calm = (1.0 - sand) * (1.0 - smoothstep(120.0, 900.0, length(VERTEX)));
	vec2 g = ripple(wp * 0.32 + vec2(TIME * 0.22, TIME * 0.1)) * 0.7
			+ ripple(wp * 1.1 - vec2(TIME * 0.35, -TIME * 0.27)) * 0.3;
	vec3 wn = normalize(vec3(-g.x * 0.14 * calm, 1.0, -g.y * 0.14 * calm));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);
}
