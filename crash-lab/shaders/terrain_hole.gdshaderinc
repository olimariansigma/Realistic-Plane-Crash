// Deformed ground (TerrainDamage). The world is cut into CELL-metre cells;
// a deformed cell has a slot in two 6 x 6 atlases of 65 x 65 texels (1 m
// apart): deform_atlas = height offset (m), deform_soil = soil turned over
// (0..1). deform_index holds
// slot + 1 per cell (0: untouched). TerrainDamage sets these on every
// ground-surface material; deform_params.w stays 0 until something is dug,
// so untouched worlds pay one uniform test.

uniform sampler2D deform_index : filter_nearest, repeat_disable;
uniform sampler2D deform_atlas : filter_linear, repeat_disable;
uniform sampler2D deform_soil : filter_linear, repeat_disable;
// xy: world x, z of the grid's corner; z: cell size (m); w: cells per side
// (0 while nothing is deformed).
uniform vec4 deform_params = vec4(0.0, 0.0, 64.0, 0.0);

const float DEFORM_TEXELS = 65.0;
const float DEFORM_SIDE = 6.0;
const float DEFORM_ATLAS = DEFORM_TEXELS * DEFORM_SIDE;

// Height offset and turned-over soil at world position (x, z).
vec2 terrain_deform(vec2 wp) {
	if (deform_params.w < 0.5) {
		return vec2(0.0);
	}
	vec2 g = (wp - deform_params.xy) / deform_params.z;
	if (g.x < 0.0 || g.y < 0.0 || g.x >= deform_params.w || g.y >= deform_params.w) {
		return vec2(0.0);
	}
	float idx = texelFetch(deform_index, ivec2(g), 0).r * 255.0;
	if (idx < 0.5) {
		return vec2(0.0);
	}
	float slot = floor(idx + 0.5) - 1.0;
	vec2 corner = vec2(mod(slot, DEFORM_SIDE), floor(slot / DEFORM_SIDE)) * DEFORM_TEXELS;
	vec2 local = fract(g) * (DEFORM_TEXELS - 1.0);
	vec2 uv = (corner + local + 0.5) / DEFORM_ATLAS;
	return vec2(texture(deform_atlas, uv).r, texture(deform_soil, uv).r);
}

// A flat ground surface hides itself where the ground has been dug below it
// (the TerrainDamage patch draws the hole instead).
bool terrain_dug(vec2 wp) {
	return terrain_deform(wp).x < -0.03;
}
