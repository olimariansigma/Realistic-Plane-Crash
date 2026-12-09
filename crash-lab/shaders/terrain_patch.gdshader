shader_type spatial;
render_mode cull_back, specular_disabled;
#include "res://shaders/clouds.gdshaderinc"
#include "res://shaders/terrain_hole.gdshaderinc"
// One deformed ground cell (TerrainDamage): a 64 x 64 m grid, lifted by its
// atlas slot's heights. Only drawn where the ground was dug, heaped up or
// turned over; elsewhere the untouched ground below shows through.

// Texel corner of this cell's slot in deform_atlas.
instance uniform vec2 slot_corner;
// The runway: rim spoil there is broken concrete.
uniform vec4 paved_rect = vec4(-30.0, -3050.0, 30.0, 350.0);

varying vec2 v_d;
varying vec3 v_wp;

float hash21(vec2 p) {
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

float h_at(ivec2 t) {
	return texelFetch(deform_atlas, ivec2(slot_corner) + clamp(t, ivec2(0), ivec2(64)), 0).r;
}

void vertex() {
	ivec2 t = ivec2(clamp(floor(VERTEX.xz + 0.5), vec2(0.0), vec2(64.0)));
	ivec2 at = ivec2(slot_corner) + t;
	vec2 s = vec2(texelFetch(deform_atlas, at, 0).r, texelFetch(deform_soil, at, 0).r);
	VERTEX.y = s.r;
	v_d = s;
	float hx = h_at(t + ivec2(1, 0)) - h_at(t - ivec2(1, 0));
	float hz = h_at(t + ivec2(0, 1)) - h_at(t - ivec2(0, 1));
	NORMAL = normalize(vec3(-hx, 2.0, -hz));
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// A hair toward the camera: where the soil is only turned over it lies
	// on the flat ground and must win the depth test.
	vec4 view = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	view.xyz *= 0.9996;
	POSITION = PROJECTION_MATRIX * view;
}

void fragment() {
	if (abs(v_d.x) < 0.025 && v_d.y < 0.08) {
		discard;
	}
	vec2 p = v_wp.xz;
	float n1 = vnoise(p * 0.45);
	float n2 = vnoise(p * 2.3);
	// Topsoil brown, darker and damper the deeper the cut, drier and
	// lighter on the spoil thrown up around it.
	vec3 soil = mix(vec3(0.30, 0.22, 0.14), vec3(0.42, 0.33, 0.22), n1);
	float deep = clamp(-v_d.x / 2.5, 0.0, 1.0);
	soil = mix(soil, vec3(0.2, 0.15, 0.1), deep * 0.7);
	float spoil = clamp(v_d.x / 0.8, 0.0, 1.0);
	soil = mix(soil, vec3(0.48, 0.4, 0.29), spoil * 0.5);
	// Clods.
	soil *= 0.82 + 0.36 * n2;
	// Torn turf at the edges of the disturbed area.
	vec3 turf = vec3(0.2, 0.3, 0.12) * (0.8 + 0.4 * n2);
	float edge = smoothstep(0.08, 0.6, v_d.y + abs(v_d.x) * 0.6);
	vec3 col = mix(turf, soil, edge);
	// Broken concrete in the spoil on the runway.
	if (p.x > paved_rect.x && p.x < paved_rect.z && p.y > paved_rect.y && p.y < paved_rect.w) {
		float chunk = step(0.55, vnoise(p * 1.7));
		col = mix(col, vec3(0.42, 0.42, 0.43) * (0.8 + 0.3 * n1), chunk * (1.0 - deep) * 0.8);
	}
	ALBEDO = col * 0.6 * cloud_shade(v_wp, TIME);
	ROUGHNESS = 1.0;
}
