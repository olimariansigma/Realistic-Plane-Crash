shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
// The cumulus deck, ray-marched. World draws two planes, one at the cloud
// base and one at the top of the deck; each pixel marches along the view ray
// through the slab between them, a few steps, and accumulates cloud. From
// below only the base plane draws, from above only the top one, from inside
// the deck both (they cover opposite halves of the view).
// A cloud fills the whole depth of the deck where the field is thick and
// only its lower part where it is thin: flat bases, rounded tops.

#include "res://shaders/clouds.gdshaderinc"

// True for the plane at the top of the deck.
uniform bool is_top = false;
// Height of the top of the deck (m); the base is cloud_params.w.
uniform float deck_top = 1860.0;
uniform int steps = 8;
uniform vec3 shade_dark : source_color = vec3(0.56, 0.6, 0.68);
uniform vec3 shade_lit : source_color = vec3(1.0, 0.98, 0.95);
uniform float brightness = 1.6;
// Extinction per metre in the thick of a cloud.
uniform float extinction = 0.009;

varying vec3 wp;

void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Interleaved gradient noise: a per-pixel offset for the first step, so the
// step pattern reads as fine grain rather than bands.
float ign(vec2 px) {
	return fract(52.9829189 * fract(dot(px, vec2(0.06711056, 0.00583715))));
}

void fragment() {
	vec3 cam = CAMERA_POSITION_WORLD;
	float base = cloud_params.w;
	bool below = cam.y < base;
	bool above = cam.y > deck_top;
	if ((below && is_top) || (above && !is_top)) {
		discard;
	}
	vec3 dir = normalize(wp - cam);
	// From outside the march starts where the ray enters the deck (this
	// fragment) and runs to the other plane; from inside, from the camera.
	vec3 p0 = wp;
	float t_exit;
	if (below) {
		t_exit = (deck_top - wp.y) / max(dir.y, 0.001);
	} else if (above) {
		t_exit = (base - wp.y) / min(dir.y, -0.001);
	} else {
		p0 = cam;
		t_exit = length(wp - cam);
	}
	float len = min(t_exit, 5000.0);
	float dt = len / float(steps);
	float t = dt * ign(FRAGCOORD.xy);
	float trans = 1.0;
	vec3 col = vec3(0.0);
	float toward_sun = pow(max(dot(dir, cloud_sun.xyz), 0.0), 8.0);
	float span = max(deck_top - base, 1.0);
	for (int i = 0; i < steps; i++) {
		vec3 p = p0 + dir * t;
		float h = clamp((p.y - base) / span, 0.0, 1.0);
		float e = cloud_excess(p.xz, TIME);
		// The cloud's top: a dome, highest over the thick of it.
		float top_h = sqrt(e);
		float local = smoothstep(0.0, 0.18, top_h - h) * smoothstep(0.0, 0.15, e);
		if (local > 0.001) {
			float a = 1.0 - exp(-extinction * local * dt);
			// Sunlit near the dome's surface, darker deep inside and toward
			// the base; thin edges glow when looking toward the sun.
			float lit = clamp(1.0 - (top_h - h) * 1.7, 0.0, 1.0) * 0.8 + h * 0.2;
			vec3 c = mix(shade_dark, shade_lit, lit)
					+ vec3(1.0, 0.94, 0.84) * toward_sun * (1.0 - local) * 0.6;
			col += trans * a * c;
			trans *= 1.0 - a;
			if (trans < 0.02) {
				break;
			}
		}
		t += dt;
	}
	float cover = 1.0 - trans;
	// Fade out before the edge of the planes.
	float fade = 1.0 - smoothstep(22000.0, 34000.0, length(wp.xz - cam.xz));
	ALBEDO = (cover > 0.001 ? col / cover : shade_lit) * brightness;
	ALPHA = cover * fade;
}
