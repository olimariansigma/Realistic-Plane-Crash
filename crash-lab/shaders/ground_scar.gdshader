shader_type spatial;
// Crash marks on the ground (GroundScars): flat quads from a MultiMesh,
// textured from a 2 x 2 atlas. INSTANCE_CUSTOM.x = atlas tile (GroundScars.Kind),
// .y = opacity.
render_mode blend_mix, depth_draw_never, cull_disabled, specular_disabled, shadows_disabled;

#include "res://shaders/clouds.gdshaderinc"
#include "res://shaders/terrain_hole.gdshaderinc"

uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;

varying vec2 tile;
varying float opacity;
varying vec2 wp;

void vertex() {
	float k = INSTANCE_CUSTOM.x;
	tile = vec2(mod(k, 2.0), floor(k / 2.0)) * 0.5;
	opacity = INSTANCE_CUSTOM.y;
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	// A hair closer to the camera than they really are, so they never
	// flicker against the ground 7 cm below.
	vec4 view = MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	view.xyz *= 0.9995;
	POSITION = PROJECTION_MATRIX * view;
}

void fragment() {
	// Where the ground itself was dug or heaped, the patch shows the soil.
	if (abs(terrain_deform(wp).x) > 0.04) {
		discard;
	}
	// Inset half a texel so the mip chain does not bleed the next tile in.
	vec2 uv = tile + clamp(UV, vec2(0.008), vec2(0.992)) * 0.5;
	vec4 c = texture(atlas, uv);
	ALBEDO = c.rgb * cloud_shade((INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz, TIME);
	ALPHA = c.a * opacity;
	ROUGHNESS = 1.0;
}
