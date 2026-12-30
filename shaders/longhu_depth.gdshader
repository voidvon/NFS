shader_type spatial;
render_mode unshaded, fog_disabled, depth_test_disabled, depth_draw_never, cull_disabled, blend_mul;
uniform sampler2D z_buffer : hint_depth_texture, filter_nearest, repeat_disable;
void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float z = textureLod(z_buffer, SCREEN_UV, 0.0).r;
	vec4 eye = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, z) * 2.0 - 1.0, 1.0);
	float depth = -eye.z / eye.w;
	// Multiplication by saturated white keeps colour, including blended
	// leaves and glass. Encode logarithmic distance in the spare alpha byte.
	ALBEDO = vec3(16.0);
	ALPHA = z < 0.000001 ? 1.0 : clamp(log2(max(depth, 0.35) * 4.0) / 13.0, 0.01, 0.98);
}
