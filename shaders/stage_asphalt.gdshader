shader_type spatial;

// Read the two unmarked asphalt tiles as data. Their mid-grey level is ~0.23.
uniform sampler2D aggregate : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wear : repeat_enable, filter_linear_mipmap;
uniform float half_width = 6.5;
uniform float sheen : hint_range(0.0, 1.0) = 0.0;
uniform float lamps : hint_range(0.0, 1.0) = 0.0;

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
	// Vertex data follows the road. Tyres move towards the inside of each
	// bend and lay down more rubber in the 35 m leading into it.
	float apex = COLOR.g - 0.5;
	float centre = abs(mod(x - apex * 1.13 + lane * 0.5 + patches * 1.2, lane) - lane * 0.5);
	float track = abs(centre - 0.81 - streaks * 0.83);
	float polish = 1.0 - smoothstep(0.06, 0.71, track);
	float wear_gain = clamp(0.14 + 0.22 * COLOR.r + 0.18 * abs(apex) - 2.4 * patches, 0.03, 0.48);
	float rubber = (1.0 - smoothstep(0.05, 0.44, track)) * wear_gain;
	float verge = smoothstep(outer - 0.30, half_width, abs(x) + streaks * 2.5);
	float stone = clamp(1.0 + 3.7 * grit + 2.8 * streaks + 1.85 * patches, 0.48, 1.82);
	// Reuse the wear tile for the worn paving seam and dusty road margin.
	float seam = stripe(abs(x) - lane * 0.5 - 0.23 + streaks * 0.18, 0.036, pixel.x);
	vec3 road = vec3(0.069, 0.070, 0.071) * stone * (1.0 - rubber - 0.37 * seam);
	road *= mix(vec3(1.0), vec3(0.53, 0.45, 0.36), verge);

	// Painted edges and 3 m dashes on a 9 m cycle, integrated towards the horizon.
	float dash = stripe(mod(s, 9.0) - 4.5, 3.0, pixel.y);
	dash = mix(dash, 1.0 / 3.0, smoothstep(2.0, 8.0, pixel.y));
	float paint = stripe(abs(x) - lane * 0.5, 0.15, pixel.x) * dash;
	paint += stripe(abs(x) - outer, 0.16, pixel.x);
	// RoadDetail in the track builder reserves alpha 1 for plain asphalt.
	// The centre of each 5 m segment is at the midpoint of its band.
	float metal = 0.0;
	if (COLOR.a < 0.99) {
		float band = COLOR.a * 4.0;
		float along = (fract(band) - 0.5) * (5.0 / 0.75);
		if (band < 1.0) {
			float gap = stripe(along, 0.065, pixel.y);
			metal = stripe(abs(along) - 0.074, 0.065, pixel.y);
			road *= 1.0 - 0.76 * gap + 0.33 * metal;
			paint *= 1.0 - stripe(along, 0.21, pixel.y);
		} else if (band < 2.0) {
			float bars = stripe(mod(x + 0.46, 0.92) - 0.46, 0.43, pixel.x);
			float mask = stripe(along, 3.35, pixel.y) * stripe(x, 2.0 * outer - 0.62, pixel.x);
			paint = mix(paint, bars * 0.82, mask);
		} else if (band < 3.0) {
			vec2 q = vec2(x - outer + 0.72, along);
			float radius = length(q);
			float aa = max(pixel.x, pixel.y);
			metal = stripe(radius, 0.74, aa);
			float rim = stripe(radius - 0.32, 0.035, aa);
			float tread = stripe(mod(q.x + q.y, 0.075) - 0.0375, 0.024, aa);
			road *= 1.0 + metal * (-0.42 + 0.26 * tread - 0.31 * rim);
		} else {
			float cut = max(abs(x + lane * 0.76) - 0.74, abs(along + 0.07 * x) - 1.43);
			float fill = 1.0 - smoothstep(-0.04, 0.04 + max(pixel.x, pixel.y), cut + grit * 0.52);
			road *= 1.0 - 0.21 * fill - 0.32 * stripe(cut, 0.04, max(pixel.x, pixel.y));
		}
	}
	paint *= clamp(0.77 + 3.6 * grit + 2.9 * streaks + 2.0 * patches - rubber, 0.24, 1.0);
	vec3 col = mix(road, vec3(0.55, 0.53, 0.46) * (1.0 + 0.55 * sheen), paint);
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) : col;
	ROUGHNESS = clamp(0.86 - 0.14 * sheen - 0.10 * polish + 0.70 * grit + 0.68 * patches - 0.27 * metal, 0.48, 0.96);
	SPECULAR = mix(0.21 + 0.11 * sheen, 0.18, paint);
	// Pool intensity follows the actual lamp positions, paint and aggregate.
	float across = abs(x) / half_width - 0.67;
	float pool = smoothstep(0.0, 1.0, COLOR.b) * max(0.0, 1.0 - 2.55 * across * across);
	EMISSION = ALBEDO * vec3(1.0, 0.52, 0.19) * (lamps * pool * (OUTPUT_IS_SRGB ? 0.36 : 0.67));
}
