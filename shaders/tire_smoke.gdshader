shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

// Cinematic 3A-grade GPU-animated rear-tire burnout & launch smoke (0 bundle bytes, WebGL 2 safe).
// - Samples a shared 256x256 (4 x 128x128) procedural domain-warped turbulent smoke atlas with
//   pre-baked tangent-space normal gradients (G, B) and thickness (A) in a SINGLE texture() fetch.
// - Volumetric directional sunlight + sky ambient + ground shadow + erosion dissolve on fade-out +
//   mathematical ground-plane soft contact (zero hard asphalt clipping, zero depth-texture cost).

uniform float smoke_time = 0.0;
uniform vec3 sun_dir = vec3(0.45, 0.72, 0.52);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.86);
uniform vec3 ambient_color : source_color = vec3(0.62, 0.68, 0.76);
uniform vec3 ground_shadow_color : source_color = vec3(0.24, 0.27, 0.32);
uniform sampler2D smoke_tex : filter_linear_mipmap, repeat_disable;

varying vec2 v_atlas_uv;
varying float v_alpha;
varying float v_erode_lo;
varying float v_erode_hi;
varying vec3 v_light_local;
varying vec3 v_sun_col;
varying vec3 v_amb_col;
varying vec3 v_tail_tint;
varying float v_ground_soft;
varying float v_uv_y;

void vertex() {
	float intensity = COLOR.r;
	float spawn_time = INSTANCE_CUSTOM.x;
	float lifetime = INSTANCE_CUSTOM.y;
	float age = smoke_time - spawn_time;

	if (intensity <= 0.004 || lifetime <= 0.001 || age < -0.02 || age >= lifetime) {
		VERTEX = vec3(0.0);
		v_atlas_uv = vec2(0.0);
		v_alpha = 0.0;
		v_erode_lo = 0.0;
		v_erode_hi = 1.0;
		v_light_local = vec3(0.0, 1.0, 0.0);
		v_sun_col = vec3(0.0);
		v_amb_col = vec3(0.0);
		v_tail_tint = vec3(0.0);
		v_ground_soft = 0.0;
		v_uv_y = 0.5;
	} else {
		float clamped_age = max(age, 0.0);
		float t = clamp(clamped_age / lifetime, 0.0, 1.0);
		float signed_eject = INSTANCE_CUSTOM.z;
		float side_sign = (signed_eject >= 0.0) ? 1.0 : -1.0;
		float eject_speed = abs(signed_eject);
		float seed = INSTANCE_CUSTOM.w;
		float seed2 = fract(seed * 23.17 + 0.19);
		float seed3 = fract(seed * 47.61 + 0.37);
		float seed4 = fract(seed * 73.29 + 0.61);
		float seed5 = fract(seed * 97.43 + 0.11);

		float tail_glow = COLOR.g;
		float role = COLOR.b;       // 0.0 = dense ground-hugging turbulent billow, 1.0 = airy rising wisp
		float spin_heat = COLOR.a;  // 0.0..1.0 (pre-launch thin heat -> full launch burnout)

		vec3 origin = MODEL_MATRIX[3].xyz;
		mat3 inst_rot = mat3(MODEL_MATRIX);
		vec3 track_right = inst_rot[0];
		vec3 road_up = inst_rot[1];
		vec3 track_back = inst_rot[2];

		// Ground-hugging wall-jet aerodynamics:
		// Tire spins smoke out briskly along the asphalt, then air drag brakes it rapidly so the
		// plume anchors over the start line & skid marks while curling outward and drifting upward.
		float k_drag = mix(5.4, 3.8, role);
		float drag_int = (1.0 - exp(-k_drag * clamped_age)) / k_drag;
		float v_back = eject_speed * mix(0.68, 1.32, seed2) * mix(1.05, 0.72, role);
		// Slight asymmetric outward curl + gentle cross-breeze breaks artificial mirror symmetry.
		float v_out = side_sign * mix(0.32, 1.05, seed3) * mix(0.85, 1.25, role) + (seed4 - 0.5) * 0.72;
		float breeze_lat = (0.28 + 0.22 * seed5) * clamped_age * clamped_age;
		float v_up = mix(0.20, 0.68, role) * mix(0.75, 1.30, seed2) * (0.72 + 0.45 * spin_heat);

		// Size grows organically from compact tire-patch knot into airy dispersed wisp.
		float grow = pow(t, 0.62);
		float base_r = mix(0.11, 0.16, spin_heat) * mix(0.82, 1.24, seed3);
		float end_r = mix(0.42, 0.76, spin_heat) * mix(0.78, 1.26, seed5) * mix(0.92, 1.18, role);
		float radius = mix(base_r, end_r, grow);
		// Ground-effect flattening early on (wider along asphalt than tall), relaxing as it rises.
		float aspect_x = mix(1.38, 1.08, smoothstep(0.0, 0.75, t)) * mix(0.90, 1.14, seed4);
		float aspect_y = mix(0.78, 1.04, smoothstep(0.0, 0.75, t)) * mix(0.92, 1.10, seed2);

		float back_disp = 0.08 + v_back * drag_int + (seed5 - 0.5) * 0.14;
		float lat_disp = side_sign * 0.05 + (seed4 - 0.5) * 0.14 + v_out * drag_int + breeze_lat;
		// Keep cloud bottom kissing the asphalt without hard-clipping halfway under the road.
		float rise_y = 0.04 + v_up * clamped_age * (1.0 - 0.18 * t) + 0.16 * clamped_age * clamped_age;
		float min_center_y = radius * aspect_y * 0.58 + 0.03;
		float up_disp = max(rise_y, min_center_y);

		vec3 puff_world = origin
			+ track_right * lat_disp
			+ road_up * up_disp
			+ track_back * back_disp;

		vec3 to_cam_vec = CAMERA_POSITION_WORLD - puff_world;
		float cam_dist = length(to_cam_vec);
		vec3 to_cam = to_cam_vec / max(cam_dist, 0.001);
		vec3 fallback_up = (abs(to_cam.y) < 0.98) ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
		vec3 bill_right = normalize(cross(fallback_up, to_cam));
		vec3 bill_up = normalize(cross(to_cam, bill_right));

		// Natural wheel-vortex spin (left/right counter-rotating turbulence + per-puff curl).
		float spin_dir = -side_sign * mix(0.55, 1.35, seed2) + (seed5 - 0.5) * 0.9;
		float ang = seed * 6.283185 + spin_dir * (1.35 * sqrt(t));
		float ca = cos(ang);
		float sa = sin(ang);
		vec3 rot_r = bill_right * ca + bill_up * sa;
		vec3 rot_u = -bill_right * sa + bill_up * ca;

		vec3 world_offset = rot_r * (VERTEX.x * 2.0 * radius * aspect_x)
			+ rot_u * (VERTEX.y * 2.0 * radius * aspect_y);
		vec3 world_pos = puff_world + world_offset;

		// Softly clamp lowest vertices gently above asphalt so zero hard z-intersection line shows.
		float vert_h = dot(world_pos - origin, road_up);
		if (vert_h < 0.015) {
			world_pos += road_up * (0.015 - vert_h);
			vert_h = 0.015;
		}
		VERTEX = transpose(inst_rot) * (world_pos - origin);

		// Express sun direction in the rotated billboard tangent space so fragment normal lighting
		// stays 100% consistent with scene sunlight regardless of billboard spin angle!
		vec3 sun_n = normalize(sun_dir);
		float flip_u = (seed4 > 0.5) ? -1.0 : 1.0;
		v_light_local = vec3(
			dot(sun_n, rot_r) * flip_u,
			dot(sun_n, rot_u),
			dot(sun_n, to_cam)
		);

		vec2 local_uv = UV;
		if (flip_u < 0.0) {
			local_uv.x = 1.0 - local_uv.x;
		}
		// Top row (y=0): dense cauliflower billows (role < 0.5); bottom row (y=0.5): airy wispy curls.
		float tile_x = (seed3 > 0.5) ? 0.5 : 0.0;
		float tile_y = (role >= 0.5) ? 0.5 : 0.0;
		v_atlas_uv = vec2(tile_x, tile_y) + clamp(local_uv, vec2(0.015), vec2(0.985)) * 0.5;

		// Crisp emergence right off the tire tread, then progressively airy dissolution.
		float fade_in = smoothstep(0.0, 0.11, t);
		float fade_out = 1.0 - smoothstep(0.22, 1.0, t);
		fade_out = fade_out * (0.55 + 0.45 * fade_out);
		float near_fade = smoothstep(1.35, 3.0, cam_dist);
		float far_fade = 1.0 - smoothstep(70.0, 140.0, cam_dist);
		float srgb_gain = OUTPUT_IS_SRGB ? 0.44 : 0.36;
		float role_density = mix(1.0, 0.72, role);
		v_alpha = intensity * role_density * fade_in * fade_out * near_fade * far_fade * srgb_gain;

		// Dynamic wispy erosion threshold: thin fringes vanish first while turbulent tendrils linger.
		v_erode_lo = mix(0.04, 0.48, t * t);
		v_erode_hi = min(v_erode_lo + mix(0.58, 0.36, t), 0.99);

		// Smooth ground contact fade near y=0 so smoke merges seamlessly into asphalt reflections.
		v_ground_soft = smoothstep(0.015, 0.18, vert_h);
		v_uv_y = clamp((vert_h - 0.02) / max(radius * 1.9, 0.25), 0.0, 1.0);

		v_sun_col = sun_color;
		v_amb_col = ambient_color;
		// Crimson taillight illumination only hits nearby lower-back smoke right behind the lamps.
		float tail_prox = (1.0 - smoothstep(0.0, 0.48, t)) * (1.0 - smoothstep(0.25, 1.85, back_disp));
		v_tail_tint = vec3(0.95, 0.12, 0.04) * (tail_glow * tail_prox * 0.55);
	}
}

void fragment() {
	vec4 s = texture(smoke_tex, v_atlas_uv);
	// Erode wisps organically as each puff ages instead of flatly fading an opaque circle.
	float shape = smoothstep(v_erode_lo, v_erode_hi, s.r);
	float alpha = shape * v_alpha * mix(0.55, 1.0, v_ground_soft);
	if (alpha < 0.008) {
		discard;
	}

	// Reconstruct baked 3D smoke-billow normal from tangent gradients (G, B).
	vec2 n_xy = s.gb * 2.0 - 1.0;
	float n_z = sqrt(max(1.0 - dot(n_xy, n_xy), 0.08));
	vec3 n_local = normalize(vec3(n_xy * 1.15, n_z));

	// Volumetric wrap lighting from scene sun + ambient sky + subtle rim silver-lining + asphalt AO.
	float ndl = clamp(dot(n_local, normalize(v_light_local)) * 0.58 + 0.42, 0.0, 1.0);
	float thickness = s.a;
	// Thick cloud cores cast soft self-shadow; thin outer wisps catch brighter translucent rim light.
	float self_ao = mix(0.74, 1.06, clamp(ndl * 0.82 + (1.0 - thickness) * 0.26, 0.0, 1.0));
	float rim = (1.0 - thickness) * (0.28 + 0.72 * clamp(-v_light_local.z * 0.5 + 0.5, 0.0, 1.0));
	float ground_ao = mix(0.68, 1.0, v_uv_y);

	vec3 lit = mix(ground_shadow_color, v_amb_col, ground_ao * 0.85) * 0.62
		+ v_sun_col * (0.44 * ndl * ground_ao + 0.14 * rim);
	vec3 final_col = lit * self_ao + v_tail_tint * mix(0.45, 1.15, 1.0 - thickness);

	ALBEDO = final_col;
	ALPHA = min(alpha, 0.42);
}
