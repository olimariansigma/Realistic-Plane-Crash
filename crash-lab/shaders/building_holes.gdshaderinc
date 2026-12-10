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
		d += (hole_noise(p * 1.3) - 0.5) * 2.0 * rough + (hole_noise(p * 4.1) - 0.5) * 0.5 * rough;
	}
	return d;
}

// True if `p` is inside any hole box (no ragged edge): the cheap test for
// the floor slabs seen through an opening.
bool hole_inside(vec3 p) {
	for (int i = 0; i < HOLES; i++) {
		if (i >= hole_count) { break; }
		vec3 rel = p - hole_a[i].xyz;
		vec3 q = abs(vec3(dot(rel, hole_x[i].xyz), dot(rel, hole_y[i].xyz), dot(rel, hole_z[i].xyz))) - hole_b[i].xyz;
		if (max(q.x, max(q.y, q.z)) < 0.0) { return true; }
	}
	return false;
}
