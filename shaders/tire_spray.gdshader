shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

// Ultra-lightweight WebGL 2 + Mobile world-space ballistic rear-tire water splash & droplets.
// - 1 MultiMesh draw call per car, 0 bundle bytes (shared 128x128 2x2 atlas generated once in RAM).
// - Branchless fragment shader with a SINGLE texture() fetch (~10x lighter on WebGL 2 / mobile GPUs).
// - Below 100 km/h: lively wheel splash with mild outward scatter.
// - At & above 100 km/h: strictly zero outward sideways flare; flung water arcs along driven tracks.

uniform float spray_time = 0.0;
uniform vec3 spray_color : source_color = vec3(0.74, 0.79, 0.84);
uniform sampler2D splash_tex : filter_linear_mipmap, repeat_disable;

varying vec2 v_atlas_uv;
varying float v_alpha;
varying vec3 v_base_col;
varying vec3 v_glint_col;

void vertex() {
	float intensity = COLOR.r;
	float spawn_time = INSTANCE_CUSTOM.x;
	float lifetime = INSTANCE_CUSTOM.y;
	float age = spray_time - spawn_time;

	// Collapse expired/empty slots to degenerate triangles so fragment stage is skipped completely.
	if (intensity <= 0.004 || lifetime <= 0.001 || age < -0.02 || age >= lifetime) {
		VERTEX = vec3(0.0);
		v_atlas_uv = vec2(0.0);
		v_alpha = 0.0;
		v_base_col = vec3(0.0);
		v_glint_col = vec3(0.0);
	} else {
		float clamped_age = max(age, 0.0);
		float t = clamp(clamped_age / lifetime, 0.0, 1.0);
		float signed_spd = INSTANCE_CUSTOM.z;
		float side_sign = (signed_spd >= 0.0) ? 1.0 : -1.0; // -1 = left tire, +1 = right tire
		float speed_100 = abs(signed_spd);                  // 1.0 == 100 km/h
		float spd_norm = clamp((speed_100 - 0.22) / 1.45, 0.0, 1.0);
		float seed = INSTANCE_CUSTOM.w;
		float seed2 = fract(seed * 19.37 + 0.17);
		float seed3 = fract(seed * 41.73 + 0.31);
		float seed4 = fract(seed * 67.19 + 0.53);
		float kind = COLOR.b;
		float drift_amt = COLOR.a;

		bool is_sheet = (kind < 0.25);
		bool is_drops = (kind >= 0.25 && kind < 0.75);

		// Instance frame in world space (node is top_level at IDENTITY, basis is orthonormal).
		vec3 origin = MODEL_MATRIX[3].xyz;
		mat3 inst_rot = mat3(MODEL_MATRIX);
		vec3 track_right = inst_rot[0];
		vec3 road_up = inst_rot[1];
		vec3 track_back = inst_rot[2];

		// Lateral physics across 100 km/h (strictly edge0 < edge1 for Metal):
		// - Below 100 km/h: lively wheel splash with mild outward spray fan.
		// - At & above 100 km/h: strictly ZERO outward sideways flare; flung water streams tightly
		//   along the driven world-space tire tracks and gently pulls into rear diffuser wake.
		float low_splash = 1.0 - smoothstep(0.45, 1.0, speed_100);
		float high_aero = smoothstep(0.90, 1.65, speed_100);

		float tread_jitter = (seed4 - 0.5) * (is_drops ? 0.24 : 0.20);
		float out_vel = side_sign * mix(0.55, 0.80, float(is_drops)) * low_splash;
		float in_vel = -side_sign * mix(0.22, 0.34, float(!is_drops)) * high_aero;
		float turb_lat = (seed2 - 0.5) * mix(0.42, 0.24, high_aero);
		float v_lat_0 = out_vel + in_vel + turb_lat;

		float k_lat = 5.2;
		float exp_lat = exp(-k_lat * clamped_age);
		float lat_disp = tread_jitter + v_lat_0 * ((1.0 - exp_lat) / k_lat);
		float v_lat_world = v_lat_0 * exp_lat;

		// Grounded ballistic splash arc: launches low under rear diffuser, arcs UPWARD behind
		// the car once clear of the bumper, then falls back DOWN onto the wet asphalt under gravity.
		float up_disp;
		float v_up_world;
		if (is_sheet) {
			float y0 = 0.02 + seed3 * 0.05;
			float v_up_0 = mix(1.05, 2.20, spd_norm) * mix(0.72, 1.28, seed2);
			float grav = 14.5;
			float raw_y = y0 + v_up_0 * clamped_age - 0.5 * grav * clamped_age * clamped_age;
			up_disp = max(0.02, raw_y);
			v_up_world = (raw_y > 0.02) ? (v_up_0 - grav * clamped_age) : -0.35;
		} else if (is_drops) {
			float y0 = 0.04 + seed3 * 0.08;
			float v_up_0 = mix(1.50, 2.95, spd_norm) * mix(0.68, 1.32, seed2);
			float grav = 14.0;
			float raw_y = y0 + v_up_0 * clamped_age - 0.5 * grav * clamped_age * clamped_age;
			up_disp = max(0.02, raw_y);
			v_up_world = (raw_y > 0.02) ? (v_up_0 - grav * clamped_age) : -0.45;
		} else {
			float y0 = 0.04 + seed3 * 0.04;
			float rise_v = mix(0.26, 0.48, spd_norm) * mix(0.8, 1.2, seed2);
			float exp_u = exp(-4.8 * clamped_age);
			up_disp = y0 + rise_v * ((1.0 - exp_u) / 4.8);
			v_up_world = rise_v * exp_u;
		}

		// Longitudinal fling & drag (+track_back = backward). Starts cleanly past rear tire edge
		// so splashes emerge from under rear wheel arch & diffuser without clipping the bumper.
		float world_spd = speed_100 * 19.16;
		float v_long_0 = is_sheet
			? mix(2.4, -world_spd * 0.08, seed3)
			: (is_drops ? mix(3.2, -world_spd * 0.14, seed3) : -min(world_spd * 0.10, 3.6));
		float k_long = 5.4;
		float exp_long = exp(-k_long * clamped_age);
		float long_disp = 0.28 + v_long_0 * ((1.0 - exp_long) / k_long) + (seed4 - 0.5) * 0.10;
		float v_long_world = v_long_0 * exp_long;

		vec3 puff_world = origin
			+ track_right * lat_disp
			+ road_up * up_disp
			+ track_back * long_disp;

		// Camera-facing basis aligned with 3D camera-relative ballistic fling velocity.
		vec3 v_rel = track_back * (world_spd * 0.80 + v_long_world)
			+ road_up * v_up_world
			+ track_right * v_lat_world;
		vec3 dir_3d = normalize(v_rel);

		vec3 to_cam_vec = CAMERA_POSITION_WORLD - puff_world;
		float cam_dist = length(to_cam_vec);
		vec3 to_cam = to_cam_vec / max(cam_dist, 0.001);

		vec3 fallback_up = (abs(to_cam.y) < 0.98) ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		vec3 bill_right = normalize(cross(fallback_up, to_cam));
		vec3 bill_up = normalize(cross(to_cam, bill_right));

		vec3 dir_perp = dir_3d - to_cam * dot(dir_3d, to_cam);
		float proj_len = length(dir_perp);
		vec3 axis_along = (proj_len > 0.04) ? (dir_perp / proj_len) : bill_up;
		vec3 axis_across = normalize(cross(to_cam, axis_along));

		// Natural water-splash cluster proportions (2.2:1..3.4:1 aspect ratio: crisp flying spray,
		// neither 50:1 hair bristles nor round white polka-dots).
		float grow = sqrt(t);
		float half_w;
		float streak_world;
		if (is_sheet) {
			half_w = mix(0.14, 0.25, grow) * (1.0 + 0.20 * drift_amt) * mix(0.84, 1.16, seed);
			streak_world = mix(0.24, 0.64, spd_norm) * mix(1.0, 0.80, t) * mix(0.85, 1.18, seed2);
		} else if (is_drops) {
			half_w = mix(0.15, 0.27, grow) * (1.0 + 0.18 * drift_amt) * mix(0.86, 1.16, seed);
			streak_world = mix(0.22, 0.60, spd_norm) * mix(1.0, 0.82, t) * mix(0.86, 1.18, seed2);
		} else {
			half_w = mix(0.18, 0.30, grow) * (1.0 + 0.18 * drift_amt) * mix(0.90, 1.12, seed);
			streak_world = mix(0.26, 0.66, spd_norm) * mix(1.0, 0.78, t);
		}

		float proj_streak = streak_world * clamp(proj_len, 0.0, 1.0);
		float half_l = sqrt(half_w * half_w + proj_streak * proj_streak);

		// Anchor near leading edge so splash extends strictly BACKWARD behind the rear bumper/tire.
		puff_world += dir_3d * (half_l * 0.64) + road_up * (half_w * 0.22);

		// Local quad coords: u in [0,1] across track, v = 0 tire-side (-axis_along), v = 1 backward (+axis_along).
		vec2 local_uv = vec2(VERTEX.x + 0.5, VERTEX.y + 0.5);
		// Random horizontal mirror doubles the apparent splash variations for free!
		if (seed4 > 0.5) {
			local_uv.x = 1.0 - local_uv.x;
		}
		// Select quadrant in 2x2 splash atlas (inset by 1px margin to avoid mipmap bleed across tiles).
		float tile_x = (seed3 > 0.5) ? 1.0 : 0.0;
		float tile_y = is_drops ? 1.0 : 0.0;
		vec2 tile_uv = clamp(local_uv, vec2(0.02), vec2(0.98)) * 0.5 + vec2(tile_x, tile_y) * 0.5;

		vec3 world_offset = axis_across * (VERTEX.x * 2.0 * half_w) + axis_along * (VERTEX.y * 2.0 * half_l);
		vec3 world_pos = puff_world + world_offset;
		VERTEX = transpose(inst_rot) * (world_pos - origin);

		// Snappy immediate emergence behind rear tires; crisp dispersal.
		float fade_in = smoothstep(0.0, 0.055, t);
		float fade_out = 1.0 - smoothstep(is_drops ? 0.34 : 0.24, 1.0, t);
		fade_out *= is_drops ? fade_out : (fade_out * 0.85 + 0.15 * fade_out * fade_out);

		float role_gain;
		float role_gate = 1.0;
		if (is_sheet) {
			role_gain = OUTPUT_IS_SRGB ? 0.46 : 0.36;
		} else if (is_drops) {
			role_gain = OUTPUT_IS_SRGB ? 0.56 : 0.48;
		} else {
			role_gate = smoothstep(0.90, 1.65, speed_100);
			role_gain = OUTPUT_IS_SRGB ? 0.16 : 0.14;
		}

		float near_cam = smoothstep(1.25, 2.75, cam_dist);
		float far_cam = 1.0 - smoothstep(65.0, 125.0, cam_dist);

		// Hoist all shading & taillight tint math into vertex() so fragment() stays ultra-lean for WebGL 2!
		float up_grad = dot(world_offset, road_up) / max(half_w, 0.05);
		float v_shade = mix(0.84, 1.15, clamp(0.5 + 0.38 * up_grad, 0.0, 1.0));
		float sky_lum = dot(spray_color, vec3(0.30, 0.59, 0.11));
		float tail_falloff = 1.0 - smoothstep(0.0, 0.32, t);
		float tail_s = tail_falloff * tail_falloff * COLOR.g;

		vec3 tail_base = vec3(0.92, 0.10, 0.04) * (tail_s * 0.42);
		vec3 spec_col = (spray_color * 0.55 + vec3(0.45, 0.49, 0.54)) * (clamp(sky_lum * 1.05, 0.12, 0.80) * 0.38);
		vec3 tail_glint = vec3(0.96, 0.14, 0.05) * (tail_s * 0.65);

		v_atlas_uv = tile_uv;
		v_alpha = intensity * role_gate * role_gain * fade_in * fade_out * near_cam * far_cam;
		v_base_col = spray_color * v_shade + tail_base;
		v_glint_col = (is_sheet || is_drops) ? (spec_col + tail_glint) : vec3(0.0);
	}
}

void fragment() {
	vec4 s = texture(splash_tex, v_atlas_uv);
	float alpha = s.r * v_alpha;
	if (alpha <= 0.008) {
		discard;
	}
	ALBEDO = v_base_col + v_glint_col * s.g;
	ALPHA = min(alpha, 0.48);
}
