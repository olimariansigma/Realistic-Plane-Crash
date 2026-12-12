// Holes punched in buildings by aircraft (WorldDamage): oriented boxes in
// world space (one per part of the aircraft, in the part's own frame), up to HOLES of them, with a ragged edge. A damaged building is
// drawn by a variant of its shader that discards what lies inside a hole and
// shows the dark inside of the shell through it, so only the part that was hit
// is gone and the rest stands.

#define HOLES 64
uniform vec4 hole_a[HOLES]; // centre xyz, edge roughness (m)
uniform vec4 hole_b[HOLES]; // half extents xyz
uniform vec4 hole_x[HOLES]; // the box's axes in the world
uniform vec4 hole_y[HOLES];
uniform vec4 hole_z[HOLES];
uniform int hole_count = 0;

float hole_hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float hole_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = mix(mix(hole_hash(i), hole_hash(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hole_hash(i + vec3(0.0, 1.0, 0.0)), hole_hash(i + vec3(1.0, 1.0, 0.0)), f.x), f.y);
	float b = mix(mix(hole_hash(i + vec3(0.0, 0.0, 1.0)), hole_hash(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hole_hash(i + vec3(0.0, 1.0, 1.0)), hole_hash(i + vec3(1.0, 1.0, 1.0)), f.x), f.y);
	return mix(a, b, f.z);
}

// Distance (m) from `p` to the nearest hole, negative inside it; 1000 with
// no hole near. The edge is broken up by noise so a hole is not a clean box.
float hole_dist(vec3 p) {
	float d = 1000.0;
	float rough = 0.0;
	for (int i = 0; i < HOLES; i++) {
		if (i >= hole_count) { break; }
		vec3 rel = p - hole_a[i].xyz;
		vec3 q = abs(vec3(dot(rel, hole_x[i].xyz), dot(rel, hole_y[i].xyz), dot(rel, hole_z[i].xyz))) - hole_b[i].xyz;
		float di = length(max(q, vec3(0.0))) + min(max(q.x, max(q.y, q.z)), 0.0);
		if (di < d) {
			d = di;
			rough = hole_a[i].w;
		}
	}
	if (d < 4.0) {
		// Crumbled, not melted: stepped by blocks of concrete, a little fine grain on top.
		d += (hole_hash(floor(p * 1.5)) - 0.5) * 2.0 * rough + (hole_noise(p * 4.1) - 0.5) * 0.5 * rough;
	}
	return d;
}

// A building is solid: a fragment of its skin that lies inside a hole is not
// a window into an empty shell but into the wall of the hole behind it. Walks
// the ray from `eye` through `p0` (inside a hole) to where it leaves the hole
// (the distance field is negative inside; steps are shortened for the noise
// on the edge). Returns false if it never does within the range (a tunnel the
// aircraft went clear through: look on past it). `t` is the distance walked,
// `q` where the wall is, `n` the wall's normal, pointing out into the hole.
bool hole_wall(vec3 p0, vec3 eye, float d0, out vec3 q, out float t, out vec3 n) {
	vec3 rd = normalize(p0 - eye);
	t = 0.0;
	float d = d0;
	for (int i = 0; i < 18; i++) {
		if (d >= 0.0) { break; }
		t += max(-d * 0.7, 0.06);
		d = hole_dist(p0 + rd * t);
	}
	q = p0 + rd * t;
	if (d < 0.0) {
		n = vec3(0.0, 1.0, 0.0);
		return false;
	}
	vec2 e = vec2(0.2, 0.0);
	n = -normalize(vec3(hole_dist(q + e.xyy) - d, hole_dist(q + e.yxy) - d, hole_dist(q + e.yyx) - d) + vec3(1e-4));
	return true;
}

// The broken concrete of a cut: pale where a floor slab was cut through,
// cracked, rough.
vec3 cut_concrete(vec3 q, vec3 base) {
	float n1 = hole_hash(floor(q * 1.5));
	float n2 = hole_noise(q * 5.3);
	vec3 c = mix(vec3(0.55, 0.53, 0.5), base, 0.2) * (0.8 + 0.2 * n1 + 0.1 * n2);
	float f = fract(q.y / 3.6);
	float slab = 1.0 - smoothstep(0.1, 0.18, min(f, 1.0 - f) * 3.6);
	c = mix(c, vec3(0.68, 0.66, 0.63) * (0.85 + 0.2 * n2), slab * 0.6);
	vec3 g = abs(fract(q * 0.8 + vec3(n1, n2, n1) * 0.3) - 0.5);
	c *= 1.0 - 0.2 * (1.0 - smoothstep(0.0, 0.05, min(min(g.x, g.y), g.z)));
	return c;
}
