shader_type sky;

uniform sampler2D sky_atlas : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 sun_dir = vec3(0.55, 0.42, -0.72);
uniform vec3 horizon_tint : source_color = vec3(0.76, 0.89, 0.98);
uniform vec3 ocean_bounce : source_color = vec3(0.16, 0.46, 0.68);
uniform float sun_glow_strength : hint_range(0.0, 4.0) = 1.6;

void sky() {
	vec3 dir = normalize(EYEDIR);
	float az = atan(dir.x, -dir.z); // -PI..PI
	float u_full = az / (2.0 * PI) + 0.5; // 0..1

	// sky_coastal_chn stores two 180-deg panoramic sky bands stacked vertically:
	// top half (v in 0..0.5) and bottom half (v in 0.5..1.0).
	float panel = u_full < 0.5 ? 0.0 : 0.5;
	float u = fract(u_full * 2.0);
	float elev = clamp(dir.y, 0.0, 1.0);
	// Slight horizon padding avoids bleeding across the panel seam.
	float v_local = mix(0.96, 0.04, pow(elev, 0.72));
	float v = panel + v_local * 0.5;

	vec3 sky_col = texture(sky_atlas, vec2(u, v)).rgb;

	// Blend bright coastal horizon mist.
	float h_blend = 1.0 - smoothstep(0.0, 0.22, max(dir.y, 0.0));
	sky_col = mix(sky_col, horizon_tint, h_blend * 0.42);

	// Subtle crisp daytime sun disc + corona.
	float sdot = max(dot(dir, normalize(sun_dir)), 0.0);
	vec3 sun_col = vec3(1.0, 0.96, 0.86) * (pow(sdot, 220.0) * 3.0 + pow(sdot, 16.0) * 0.22 * sun_glow_strength);
	sky_col += sun_col;

	if (dir.y < 0.0) {
		float g = clamp(-dir.y * 4.5, 0.0, 1.0);
		COLOR = mix(horizon_tint * 0.9, ocean_bounce, g);
	} else {
		COLOR = sky_col;
	}
}
