shader_type sky;

uniform sampler2D sky_atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D sky_atlas_b : source_color, filter_linear, repeat_disable;
uniform float sky_blend : hint_range(0.0, 1.0) = 0.0;
uniform float sky_yaw_offset_a = 0.0;
uniform float sky_yaw_offset_b = 0.0;
uniform float sky_exposure : hint_range(0.2, 2.0) = 1.0;

uniform vec3 sun_dir = vec3(0.55, 0.42, -0.72);
uniform vec3 sun_color : source_color = vec3(1.0, 0.96, 0.86);
uniform vec3 horizon_tint : source_color = vec3(0.76, 0.89, 0.98);
uniform vec3 ocean_bounce : source_color = vec3(0.16, 0.46, 0.68);
uniform float horizon_blend_strength : hint_range(0.0, 1.0) = 0.42;
uniform float sun_glow_strength : hint_range(0.0, 4.0) = 1.6;
uniform float rain_intensity : hint_range(0.0, 1.0) = 0.0;
uniform vec3 rain_cloud_tint : source_color = vec3(0.30, 0.34, 0.42);

vec3 sample_panel(sampler2D atlas, float panel_v0, float u_local, float v_local) {
	float u = clamp(u_local, 0.003, 0.997);
	float v = panel_v0 + v_local * 0.5;
	// Explicit LOD 0 avoids atan() / panel-wrap derivative spikes (1px vertical seam line)
	// and stays 100% safe across Metal 4.0 and WebGL 2 / gl_compatibility sky pipelines.
	return textureLod(atlas, vec2(u, v), 0.0).rgb;
}

vec3 sample_sky_2band(sampler2D atlas, float u_in, float v_local) {
	float u_full = fract(u_in);
	// Asphalt 8 panoramic skyboxes stack two 180-deg bands vertically:
	// panel 0: v in [0.0, 0.5], panel 1: v in [0.5, 1.0].
	// Crossfade across both u_full = 0.5 and u_full = 0.0/1.0 symmetrically so no vertical seam exists.
	const float HALF_BLEND = 0.06;
	if (u_full < 0.5) {
		float u0 = u_full * 2.0;
		vec3 c0 = sample_panel(atlas, 0.0, u0, v_local);
		if (u_full > 0.5 - HALF_BLEND) {
			float t = smoothstep(0.5 - HALF_BLEND, 0.5 + HALF_BLEND, u_full);
			vec3 c1 = sample_panel(atlas, 0.5, 0.003, v_local);
			return mix(c0, c1, t);
		} else if (u_full < HALF_BLEND) {
			float t = smoothstep(-HALF_BLEND, HALF_BLEND, u_full);
			vec3 c1 = sample_panel(atlas, 0.5, 0.997, v_local);
			return mix(c1, c0, t);
		}
		return c0;
	} else {
		float u1 = (u_full - 0.5) * 2.0;
		vec3 c1 = sample_panel(atlas, 0.5, u1, v_local);
		if (u_full < 0.5 + HALF_BLEND) {
			float t = smoothstep(0.5 - HALF_BLEND, 0.5 + HALF_BLEND, u_full);
			vec3 c0 = sample_panel(atlas, 0.0, 0.997, v_local);
			return mix(c0, c1, t);
		} else if (u_full > 1.0 - HALF_BLEND) {
			float t = smoothstep(1.0 - HALF_BLEND, 1.0 + HALF_BLEND, u_full);
			vec3 c0 = sample_panel(atlas, 0.0, 0.003, v_local);
			return mix(c1, c0, t);
		}
		return c1;
	}
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float az = atan(dir.x, -dir.z); // -PI..PI
	float u_full = az / (2.0 * PI) + 0.5; // 0..1

	float elev = clamp(dir.y, 0.0, 1.0);
	// Slight horizon padding avoids bleeding across the horizontal atlas midpoint.
	float v_local = mix(0.96, 0.04, pow(elev, 0.72));

	vec3 sky_col = sample_sky_2band(sky_atlas, u_full + sky_yaw_offset_a, v_local);
	if (sky_blend > 0.001) {
		vec3 sky_b = sample_sky_2band(sky_atlas_b, u_full + sky_yaw_offset_b, v_local);
		sky_col = mix(sky_col, sky_b, sky_blend);
	}
	sky_col *= sky_exposure;

	// Blend coastal horizon mist / golden sunset haze / subtle city night glow.
	float h_blend = 1.0 - smoothstep(0.0, 0.22, max(dir.y, 0.0));
	sky_col = mix(sky_col, horizon_tint, h_blend * horizon_blend_strength);

	// Subtle sun/moon disc + atmospheric corona.
	float sdot = max(dot(dir, normalize(sun_dir)), 0.0);
	vec3 sun_col = sun_color * (pow(sdot, 360.0) * 1.15 + pow(sdot, 24.0) * 0.10 * sun_glow_strength);
	sky_col += sun_col;

	// Lightweight overcast storm veil when raining (zero extra textures, WebGL 2 safe).
	if (rain_intensity > 0.001) {
		float luma = dot(sky_col, vec3(0.299, 0.587, 0.114));
		sky_col = mix(sky_col, vec3(luma) * 0.94, rain_intensity * 0.46);
		float dome = smoothstep(0.04, 0.58, max(dir.y, 0.0));
		vec3 storm_col = mix(horizon_tint * 0.96, rain_cloud_tint, dome);
		sky_col = mix(sky_col, storm_col, rain_intensity * mix(0.42, 0.72, dome));
	}

	if (dir.y < 0.0) {
		float g = clamp(-dir.y * 4.5, 0.0, 1.0);
		vec3 lower = mix(horizon_tint * 0.9, ocean_bounce, g);
		if (rain_intensity > 0.001) {
			lower = mix(lower, rain_cloud_tint * 0.55, rain_intensity * 0.35);
		}
		COLOR = lower;
	} else {
		COLOR = sky_col;
	}
}
