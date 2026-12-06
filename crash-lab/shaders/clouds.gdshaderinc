// The cloud field, shared by the cloud sheets (clouds.gdshader) and every
// world shader that shades the ground under them. World sets the globals:
// one tiling noise texture, the drift with the wind aloft, the cover and the
// sun. Built-ins (TIME) are passed in: custom functions cannot read them.

global uniform sampler2D cloud_map : filter_linear_mipmap_anisotropic, repeat_enable;
// x, y: drift along world X and Z (m/s); z: cover (0 clear .. 1 overcast);
// w: height of the cloud base (m).
global uniform vec4 cloud_params;
// xyz: unit vector toward the sun; w: how much a cloud dims the sunlit
// ground under it (0 none).
global uniform vec4 cloud_sun;

// How far the field stands above the cloud threshold at a horizontal
// position: 0 at a cloud's edge (and in clear air), 1 in the thick of the
// biggest clouds. The deck draws a cloud up to this fraction of its depth.
float cloud_excess(vec2 xz, float t) {
	vec2 p = xz - cloud_params.xy * t;
	// Puffs (a 5.3 km tile) under a slow, much larger pattern of clear and
	// cloudy country, at a scale the puffs do not divide: no visible repeat.
	float puffs = texture(cloud_map, p * (1.0 / 5300.0)).r;
	float region = texture(cloud_map, p * (1.0 / 23700.0) + vec2(0.37, 0.71)).r;
	float v = puffs * 0.8 + region * 0.45;
	// v's distribution was measured from the texture: about `cover` of the
	// map is above this threshold.
	float threshold = 0.85 - 0.45 * cloud_params.z;
	return clamp((v - threshold) / 0.2, 0.0, 1.0);
}

// 0 in clear air, 1 under the thick of a cloud.
float cloud_density(vec2 xz, float t) {
	return smoothstep(0.0, 0.3, cloud_excess(xz, t));
}

// Multiplier for a sunlit surface at `wpos`: below 1 where a cloud stands
// between it and the sun.
float cloud_shade(vec3 wpos, float t) {
	vec3 s = cloud_sun.xyz;
	float up = (cloud_params.w - wpos.y) / max(s.y, 0.15);
	float d = cloud_density(wpos.xz + s.xz * up, t) * step(wpos.y, cloud_params.w);
	return 1.0 - cloud_sun.w * d;
}
