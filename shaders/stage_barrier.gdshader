shader_type spatial;

uniform sampler2D concrete : source_color, repeat_enable, filter_linear_mipmap_anisotropic;

void fragment() {
	// The lower part of the bridge atlas is rain-streaked concrete. Keep the
	// rust at the top and avoid sampling the adjacent beam at the bottom.
	float s = UV.x * (1.0 / 0.15);
	float y = UV.y;
	vec3 slab = texture(concrete, vec2(s * 0.31, 0.44 + 0.54 * y)).rgb;
	float joint = abs(fract(s / 3.6 + 0.5) - 0.5) * 3.6;
	float seam = (1.0 - smoothstep(0.004, 0.025, joint)) * (1.0 - smoothstep(0.02, 0.10, fwidth(s)));
	float shade = 1.0 - 0.53 * smoothstep(0.55, 0.96, y) - 0.19 * (1.0 - smoothstep(0.0, 0.10, y));
	float gain = (OUTPUT_IS_SRGB ? 0.22 : 0.33) * shade * (1.0 - 0.60 * seam);
	ALBEDO = slab * (OUTPUT_IS_SRGB ? sqrt(gain) : gain);
	ROUGHNESS = 0.90;
	SPECULAR = 0.19;
}
