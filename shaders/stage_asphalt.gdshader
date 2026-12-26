shader_type spatial;

// Read the two unmarked asphalt tiles as data. Their mid-grey level is ~0.23.
uniform sampler2D aggregate : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wear : repeat_enable, filter_linear_mipmap;
uniform float half_width = 6.5;
uniform float sheen : hint_range(0.0, 1.0) = 0.0;

// Pixel coverage of a stripe, including when it narrows to less than a pixel.
float stripe(float offset, float width, float pixel) {
	return clamp((width * 0.5 - abs(offset)) / pixel + 0.5, 0.0, min(1.0, width / pixel));
}

void fragment() {
	float s = UV.x;
	float x = (UV.y * 2.0 - 1.0) * half_width;
	vec2 p = vec2(x, s);
	vec2 pixel = max(fwidth(p), vec2(0.003));
	float grit = texture(aggregate, p * 0.175).r - 0.23;
	float streaks = texture(wear, p * vec2(0.082, 0.026)).r - 0.23;
	float patches = texture(wear, p.yx * vec2(0.009, 0.023) + 0.37).r - 0.23;

	// Three lanes with two wheel paths each. Keep polish broader than the dark rubber.
	float outer = half_width - 0.62;
	float lane = outer * (2.0 / 3.0);
	float centre = abs(mod(x + lane * 0.5, lane) - lane * 0.5);
	float track = abs(centre - 0.81 - streaks * 0.65);
	float polish = 1.0 - smoothstep(0.06, 0.71, track);
	float rubber = (1.0 - smoothstep(0.05, 0.40, track)) * clamp(0.13 - 1.7 * patches, 0.02, 0.22);
	float verge = smoothstep(outer - 0.30, half_width, abs(x) + streaks * 2.5);
	float stone = clamp(1.0 + 3.7 * grit + 2.8 * streaks + 1.85 * patches, 0.48, 1.82);
	vec3 road = vec3(0.078, 0.077, 0.074) * stone * (1.0 - rubber);
	road *= mix(vec3(1.0), vec3(0.77, 0.68, 0.57), verge);

	// Painted edges and 3 m dashes on a 9 m cycle, integrated towards the horizon.
	float dash = stripe(mod(s, 9.0) - 4.5, 3.0, pixel.y);
	dash = mix(dash, 1.0 / 3.0, smoothstep(2.0, 8.0, pixel.y));
	float paint = stripe(abs(x) - lane * 0.5, 0.15, pixel.x) * dash;
	paint += stripe(abs(x) - outer, 0.16, pixel.x);
	paint *= clamp(0.81 + 2.1 * grit + 2.5 * streaks + 1.8 * patches, 0.31, 1.0);
	vec3 col = mix(road, vec3(0.55, 0.53, 0.46) * (1.0 + 0.55 * sheen), paint);
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) : col;
	ROUGHNESS = clamp(0.86 - 0.16 * sheen - 0.048 * polish + 0.70 * grit + 0.68 * patches, 0.57, 0.96);
	SPECULAR = mix(0.21 + 0.11 * sheen, 0.18, paint);
}
