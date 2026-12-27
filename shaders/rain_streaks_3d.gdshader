shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform float rain_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float rain_time = 0.0;
uniform vec3 box_center = vec3(0.0);
uniform vec3 box_size = vec3(18.0, 9.0, 18.0);
uniform vec3 cam_vel_world = vec3(0.0);
uniform vec3 rain_color : source_color = vec3(0.80, 0.86, 0.94);

varying float v_alpha;

void vertex() {
	// Larger drops fall faster and catch more light. Use the same velocity for
	// world motion and exposure so the streak follows the drop even at speed.
	vec3 seed = INSTANCE_CUSTOM.xyz;
	float size = INSTANCE_CUSTOM.w;
	float drift = fract(size * 17.31 + seed.x * 5.71);
	float density = fract(size * 43.17 + seed.z * 9.13);
	vec3 velocity = vec3(0.4 + drift, -mix(6.2, 10.2, size), 0.8 - drift);
	vec3 phase = seed + (velocity * rain_time - box_center) / box_size;
	vec3 center = (fract(phase) - 0.5) * box_size;

	// Project relative motion onto the plane facing the lens. Cap angular
	// length, not vehicle speed, so nearby drops cannot slash across the view.
	vec3 to_eye = (CAMERA_POSITION_WORLD - box_center) - center;
	float dist = max(length(to_eye), 0.001);
	vec3 view_dir = to_eye / dist;
	vec3 across = cross(view_dir, velocity - cam_vel_world);
	float projected_speed = length(across);
	vec3 side = across / max(projected_speed, 0.001);
	float streak = min(projected_speed * mix(0.015, 0.021, drift), dist * 0.056);
	vec3 along = cross(side, view_dir) * streak;

	// Keep a soft pixel footprint, reducing opacity as drops recede.
	float width = mix(0.004, 0.009, size);
	float half_width = clamp(width, dist * 0.00185, dist * 0.0027);
	float coverage = min(width / half_width, 1.0);
	vec3 edge = abs(center) * 2.0 / box_size;
	float fade = 1.0 - smoothstep(0.76, 1.0, max(edge.x, max(edge.y, edge.z)));
	fade *= smoothstep(1.45, 3.6, dist) * (1.0 - smoothstep(10.0, 18.0, dist));
	float amount = smoothstep(0.0, 0.15, rain_intensity - density * 0.85);
	v_alpha = fade * coverage * amount * rain_intensity * mix(0.48, 1.0, size);

	// Collapse invisible quads before rasterization, including during tunnel fades.
	VERTEX = center + (side * (VERTEX.x * 2.0 * half_width) + along * VERTEX.y) * step(0.004, v_alpha);
}

void fragment() {
	// Smooth, tapered exposure with a brighter leading end and no hard cut at the tail.
	float x = (UV.x * 2.0 - 1.0) * (1.4 - 0.4 * UV.y);
	float core = max(1.0 - x * x, 0.0);
	float profile = UV.y * (1.0 - smoothstep(0.72, 1.0, UV.y));
	ALBEDO = rain_color;
	ALPHA = v_alpha * core * core * profile * (OUTPUT_IS_SRGB ? 0.60 : 0.68);
}
