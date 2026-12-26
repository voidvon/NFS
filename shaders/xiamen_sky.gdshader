shader_type sky;

uniform sampler2D sky_atlas : source_color, filter_linear, repeat_disable;
uniform vec3 sun_dir = vec3(0.55, 0.42, -0.72);
uniform vec3 horizon_tint : source_color = vec3(0.76, 0.89, 0.98);
uniform vec3 ocean_bounce : source_color = vec3(0.16, 0.46, 0.68);
uniform float sun_glow_strength : hint_range(0.0, 4.0) = 1.6;

vec3 sample_panel(float panel_v0, float u_local, float v_local) {
	float u = clamp(u_local, 0.003, 0.997);
	float v = panel_v0 + v_local * 0.5;
	// Explicit LOD 0 avoids atan() / panel-wrap derivative spikes (1px vertical seam line)
	// and stays 100% safe across Metal 4.0 and WebGL 2 / gl_compatibility sky pipelines.
	return textureLod(sky_atlas, vec2(u, v), 0.0).rgb;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float az = atan(dir.x, -dir.z); // -PI..PI
	float u_full = az / (2.0 * PI) + 0.5; // 0..1

	float elev = clamp(dir.y, 0.0, 1.0);
	// Slight horizon padding avoids bleeding across the horizontal atlas midpoint.
	float v_local = mix(0.96, 0.04, pow(elev, 0.72));

	// sky_coastal_chn stacks two 180-deg panoramic sky bands vertically:
	// panel 0: v in [0.0, 0.5], panel 1: v in [0.5, 1.0].
	// Crossfade across both u_full = 0.5 and u_full = 0.0/1.0 symmetrically so no vertical seam exists.
	const float HALF_BLEND = 0.06;
	vec3 sky_col;
	if (u_full < 0.5) {
		float u0 = u_full * 2.0;
		vec3 c0 = sample_panel(0.0, u0, v_local);
		if (u_full > 0.5 - HALF_BLEND) {
			float t = smoothstep(0.5 - HALF_BLEND, 0.5 + HALF_BLEND, u_full);
			vec3 c1 = sample_panel(0.5, 0.003, v_local);
			sky_col = mix(c0, c1, t);
		} else if (u_full < HALF_BLEND) {
			float t = smoothstep(-HALF_BLEND, HALF_BLEND, u_full);
			vec3 c1 = sample_panel(0.5, 0.997, v_local);
			sky_col = mix(c1, c0, t);
		} else {
			sky_col = c0;
		}
	} else {
		float u1 = (u_full - 0.5) * 2.0;
		vec3 c1 = sample_panel(0.5, u1, v_local);
		if (u_full < 0.5 + HALF_BLEND) {
			float t = smoothstep(0.5 - HALF_BLEND, 0.5 + HALF_BLEND, u_full);
			vec3 c0 = sample_panel(0.0, 0.997, v_local);
			sky_col = mix(c0, c1, t);
		} else if (u_full > 1.0 - HALF_BLEND) {
			float t = smoothstep(1.0 - HALF_BLEND, 1.0 + HALF_BLEND, u_full);
			vec3 c0 = sample_panel(0.0, 0.003, v_local);
			sky_col = mix(c1, c0, t);
		} else {
			sky_col = c1;
		}
	}

	// Blend bright coastal horizon mist.
	float h_blend = 1.0 - smoothstep(0.0, 0.22, max(dir.y, 0.0));
	sky_col = mix(sky_col, horizon_tint, h_blend * 0.42);

	// Subtle daytime sun disc + corona (restrained since sky_coastal_chn also carries natural sun glow).
	float sdot = max(dot(dir, normalize(sun_dir)), 0.0);
	vec3 sun_col = vec3(1.0, 0.96, 0.86) * (pow(sdot, 360.0) * 1.15 + pow(sdot, 24.0) * 0.10 * sun_glow_strength);
	sky_col += sun_col;

	if (dir.y < 0.0) {
		float g = clamp(-dir.y * 4.5, 0.0, 1.0);
		COLOR = mix(horizon_tint * 0.9, ocean_bounce, g);
	} else {
		COLOR = sky_col;
	}
}
