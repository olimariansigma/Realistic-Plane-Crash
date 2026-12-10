shader_type spatial;
render_mode cull_back, specular_disabled;
#include "res://shaders/clouds.gdshaderinc"
// Trees drawn through MultiMeshes. Per vertex: COLOR = foliage or bark colour
// (times the instance colour), UV2.x = part (0 foliage, 1 bark). Foliage gets
// a clumpy leaf texture from world position, a ragged silhouette (grazing
// fragments are discarded where a second noise is low, so the crown reads as
// leaves and gaps, not a smooth solid) and sunlit tips; the whole tree sways
// in the wind, the crown more than the trunk; cloud shadows fall on it like on
// the ground.

uniform float wind_strength = 0.6;

varying vec3 v_world;
varying float v_part;

float hash31(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float vnoise3(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hash31(i), hash31(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash31(i + vec3(0.0, 1.0, 0.0)), hash31(i + vec3(1.0, 1.0, 0.0)), f.x), f.y);
	float b = mix(mix(hash31(i + vec3(0.0, 0.0, 1.0)), hash31(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash31(i + vec3(0.0, 1.0, 1.0)), hash31(i + vec3(1.0, 1.0, 1.0)), f.x), f.y);
	return mix(a, b, f.z);
}

void vertex() {
	v_part = UV2.x;
	// Trees bend from the root: nothing at the foot, most at the crown top.
	float h = clamp(VERTEX.y / 9.0, 0.0, 1.0);
	float bend = h * h * wind_strength;
	vec3 origin = MODEL_MATRIX[3].xyz;
	float ph = origin.x * 0.13 + origin.z * 0.17;
	float slow = sin(TIME * 1.1 + ph) * 0.6 + sin(TIME * 2.3 + ph * 1.7) * 0.4;
	VERTEX.x += slow * 0.18 * bend;
	VERTEX.z += cos(TIME * 0.9 + ph * 1.3) * 0.12 * bend;
	// Leaves flutter faster than the stem moves.
	if (UV2.x < 0.5) {
		VERTEX += NORMAL * sin(TIME * 5.0 + VERTEX.x * 3.1 + VERTEX.z * 2.3 + ph) * 0.035 * wind_strength;
	}
	v_world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 col = COLOR.rgb;
	if (v_part < 0.5) {
		// Clumps of leaves a few decimetres across, and finer grain.
		float clump = vnoise3(v_world * vec3(2.2, 2.6, 2.2));
		float fine = vnoise3(v_world * 8.0 + 3.0);
		col *= 0.72 + 0.4 * clump + 0.16 * (fine - 0.5);
		// Sunlit tips turn yellower, shaded hollows bluer and darker.
		col = mix(col, col * vec3(1.28, 1.2, 0.62), smoothstep(0.66, 0.95, clump) * 0.55);
		col = mix(col, col * vec3(0.8, 0.9, 1.0), smoothstep(0.35, 0.05, clump) * 0.5);
		// Ragged silhouette: more fragments drop out the more edge-on they are.
		float edge = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
		float gap = vnoise3(v_world * 5.5 + 11.0);
		if (gap < smoothstep(0.5, 1.0, edge) * 0.8) {
			discard;
		}
	} else {
		// Bark: vertical furrows.
		float furrow = vnoise3(vec3(v_world.x * 7.0, v_world.y * 0.7, v_world.z * 7.0));
		col *= 0.72 + 0.5 * furrow;
	}
	ALBEDO = col * 0.62;
	ALBEDO *= cloud_shade(v_world, TIME);
	ROUGHNESS = 1.0;
}
