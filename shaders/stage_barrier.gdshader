shader_type spatial;

uniform sampler2D concrete : source_color, repeat_enable, filter_linear_mipmap_anisotropic;

void fragment() {
	// The lower part of the bridge atlas is rain-streaked concrete. Keep the
	// rust at the top and avoid sampling the adjacent beam at the bottom.
	float s = UV.x * (1.0 / 0.15);
	float y = UV.y;
	vec3 slab = texture(concrete, vec2(s * 0.31, 0.44 + 0.54 * y)).rgb;
	float joint = abs(fract(s / 3.6 + 0.5) - 0.5) * 3.6;
	float detail = 1.0 - smoothstep(0.02, 0.12, fwidth(s));
	float seam = 1.0 - smoothstep(0.007, 0.032, joint);
	// Paired form-tie recesses and the shadow under the steel lip use the
	// same concrete sample. Fade the holes before they become subpixel.
	vec2 delta = vec2(joint - 0.21, abs(y - 0.49) - 0.27);
	float holes = 1.0 - smoothstep(0.0003, 0.0014, dot(delta, delta));
	float shade = 1.0 - 0.64 * smoothstep(0.56, 0.97, y) - 0.38 * (1.0 - smoothstep(0.0, 0.13, y));
	float gain = (OUTPUT_IS_SRGB ? 0.22 : 0.33) * shade * (1.0 - detail * (0.60 * seam + 0.69 * holes));
	ALBEDO = slab * (OUTPUT_IS_SRGB ? sqrt(gain) : gain);
	ROUGHNESS = 0.90;
	SPECULAR = 0.19;
}
