shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

uniform float sea_y;
uniform float intensity;
uniform vec3 tint : source_color = vec3(0.44, 0.55, 0.72);

varying vec2 beam_span;

void vertex() {
	// Keep the mount on the fuselage, but stabilize the beam against pitch and roll.
	vec3 mount = MODEL_MATRIX[3].xyz;
	float drop = max(mount.y - sea_y, 0.0);
	vec2 eye = CAMERA_POSITION_WORLD.xz - mount.xz;
	vec2 side = vec2(eye.y, -eye.x) * inversesqrt(max(dot(eye, eye), 0.001));
	// Give the soft core a pixel of coverage at long range to avoid flicker.
	float pixel_size = abs(2.0 * MODELVIEW_MATRIX[3].z / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y));
	float radius = mix(clamp(pixel_size, 0.55, 2.4), max(0.55, drop * 0.19), UV.y);
	float offset = (2.0 * UV.x - 1.0) * radius;
	// Interpolate distance and radius separately so the taper has no diagonal seam.
	beam_span = vec2(offset, radius);
	vec3 delta = vec3(side.x * offset, -drop * UV.y, side.y * offset);
	POSITION = PROJECTION_MATRIX * (MODELVIEW_MATRIX[3] + VIEW_MATRIX * vec4(delta, 0.0));
}

void fragment() {
	float x = beam_span.x / beam_span.y;
	float profile = max(1.0 - x * x, 0.0);
	float fade = (1.0 - 0.55 * UV.y) * (1.0 - smoothstep(0.68, 1.0, UV.y));
	ALBEDO = tint;
	ALPHA = intensity * profile * profile * fade;
}
