shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

// Single-draw-call GPU 3D spatial rain streaks (MultiMeshInstance3D, 0 textures, 0 CPU particle updates).
// World-locked modular 3D wrapping + velocity-aligned camera-facing billboard + energy-conserving width.
// 100% compatible with Godot 4.8 Mobile (Metal/Vulkan) and gl_compatibility (WebGL 2 / OpenGL).

uniform float rain_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float rain_time = 0.0;
uniform vec3 box_center = vec3(0.0);
uniform vec3 box_size = vec3(28.0, 14.0, 32.0);
uniform vec3 cam_vel_world = vec3(0.0);
uniform vec3 wind_world = vec3(1.1, -15.8, 0.6);
uniform vec3 rain_color : source_color = vec3(0.80, 0.86, 0.94);

varying float v_alpha;
varying float v_glint;

void vertex() {
	// INSTANCE_CUSTOM: xyz = deterministic random [0, 1] seed position, w = per-drop style seed [0, 1]
	vec3 rpos = INSTANCE_CUSTOM.xyz;
	float seed = INSTANCE_CUSTOM.w;
	float seed2 = fract(seed * 17.31 + rpos.x * 5.71);
	float seed3 = fract(seed * 43.17 + rpos.z * 9.13);

	// Per-drop fall speed variation breaks up any rigid sheet motion.
	float speed_var = mix(0.84, 1.24, seed2);
	vec3 drop_vel = vec3(wind_world.x * mix(0.8, 1.25, seed3), wind_world.y * speed_var, wind_world.z * mix(0.8, 1.25, seed3));

	// World-locked modular wrap inside camera-centered 3D volume (box_center is node origin).
	vec3 phase = rpos + (drop_vel * rain_time - box_center) / box_size;
	vec3 local_center = (fract(phase) - 0.5) * box_size;
	vec3 world_center = box_center + local_center;

	// Soft-cap camera velocity in streak orientation (like NFS17 RainEffectMaxSpeedMS / MaxAngleDegrees)
	// so high speeds radiate dramatically outward while preserving natural downward rainfall gravity.
	float cam_spd = length(cam_vel_world);
	float capped_spd = 25.0 * tanh(cam_spd / 28.0);
	vec3 eff_cam_vel = (cam_spd > 0.001) ? (cam_vel_world * (capped_spd / cam_spd)) : vec3(0.0);

	// Relative velocity of raindrop as seen from moving camera -> true 3D perspective radiation!
	vec3 rel_vel = drop_vel - eff_cam_vel;
	float rel_spd = length(rel_vel);
	vec3 streak_dir = rel_vel / max(rel_spd, 0.001);

	vec3 to_cam_vec = CAMERA_POSITION_WORLD - world_center;
	float cam_dist = length(to_cam_vec);
	vec3 to_cam = to_cam_vec / max(cam_dist, 0.001);

	// Camera-facing ribbon aligned along 3D streak_dir, with end-on fallback near vanishing point.
	vec3 side_raw = cross(to_cam, streak_dir);
	float sin_angle = length(side_raw);
	vec3 side = (sin_angle > 0.02)
		? (side_raw / sin_angle)
		: normalize(cross(to_cam, vec3(0.0, 1.0, 0.001)));

	// Physical motion-blur streak length (~16-24ms shutter), slightly varied per drop.
	float shutter = mix(0.015, 0.025, seed);
	float streak_len = clamp(rel_spd * shutter, 0.24, 0.78);
	// When viewed nearly end-on near center horizon, keep a tiny vertical droplet span so it stays soft.
	vec3 screen_up = normalize(cross(side, to_cam));
	vec3 axis_along = mix(screen_up * 0.07, streak_dir * streak_len, smoothstep(0.04, 0.22, sin_angle));

	// Energy-conserving thin width: physical ~5.5-9.5mm drop clamped to ~2px quad to prevent sub-pixel shimmering.
	float phys_half_w = mix(0.0055, 0.0095, seed3);
	float min_half_w = cam_dist * 0.0022;
	float half_w = max(phys_half_w, min_half_w);
	float coverage = clamp(phys_half_w / max(half_w, 1e-5), 0.28, 1.0);

	// Base quad VERTEX.x in [-0.5, 0.5], VERTEX.y in [-0.5, 0.5] (y = +0.5 is leading head, y = -0.5 is trailing tail).
	vec3 world_offset = side * (VERTEX.x * 2.0 * half_w) + axis_along * VERTEX.y;
	VERTEX = local_center + world_offset;

	// Smoothly fade drops near volume boundaries, right against the lens, and far into the mist.
	vec3 box_norm = abs(local_center) / (box_size * 0.5);
	float box_edge = 1.0 - smoothstep(0.76, 1.0, max(box_norm.x, max(box_norm.y, box_norm.z)));
	float near_fade = smoothstep(1.25, 2.7, cam_dist);
	float far_fade = 1.0 - smoothstep(11.0, 22.0, cam_dist);

	// Natural sparkle variance: layered atmospheric wisps + glinting drops catching sky/streetlights.
	float sparkle = mix(0.45, 1.0, pow(seed, 1.45));
	float sky_catch = mix(0.76, 1.12, smoothstep(-2.0, 4.0, local_center.y));

	// Intensity density gate: lower rain_intensity smoothly hides a subset of instances.
	float active = smoothstep(seed2 * 0.85, seed2 * 0.85 + 0.15, rain_intensity);

	v_alpha = box_edge * near_fade * far_fade * coverage * sparkle * sky_catch * active * rain_intensity;
	v_glint = pow(seed, 2.0);
}

void fragment() {
	if (v_alpha <= 0.004) {
		discard;
	}
	// UV.x in [0, 1] across width, UV.y in [0, 1] from trailing tail (0) to leading head (1).
	float dx = abs(UV.x - 0.5) * 2.0;
	// Taper tail slightly thinner than leading head for organic teardrop motion streak.
	float taper = mix(0.64, 1.0, smoothstep(0.0, 0.80, UV.y));
	float core_x = 1.0 - smoothstep(0.0, taper, dx);
	core_x = core_x * core_x;

	// Soft elongated trailing tail -> brighter compact head -> smooth tip fade (strictly edge0 < edge1).
	float tail_y = smoothstep(0.0, 0.68, UV.y);
	float head_tip = 1.0 - smoothstep(0.84, 1.0, UV.y);
	float profile = core_x * (0.28 + 0.72 * tail_y) * head_tip;

	// Crisp yet restrained atmospheric opacity so 3D rainfall reads clearly without stealing focus from wet asphalt.
	float gain = OUTPUT_IS_SRGB ? 0.56 : 0.64;
	float alpha = clamp(profile * v_alpha * gain, 0.0, 0.60);
	if (alpha <= 0.004) {
		discard;
	}

	// Head catches a crisp specular highlight while tail stays softly translucent.
	float head_shine = 1.0 + 0.34 * smoothstep(0.52, 0.90, UV.y) * (0.45 + 0.55 * v_glint);
	ALBEDO = rain_color * head_shine;
	ALPHA = alpha;
}
