shader_type spatial;
#include "res://shaders/road_lighting.gdshaderinc"
#include "res://shaders/road_pothole.gdshaderinc"
#include "res://shaders/road_water.gdshaderinc"

// Read the two unmarked asphalt tiles as linear data (mid-grey ~0.23), matching stage_asphalt.gdshader.
uniform sampler2D aggregate : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wear : repeat_enable, filter_linear_mipmap;
// Pixel coverage of a stripe, including when it narrows to less than a pixel.
float stripe(float offset, float width, float pixel) {
	return clamp((width * 0.5 - abs(offset)) / pixel + 0.5, 0.0, min(1.0, width / pixel));
}

void fragment() {
	float s = UV.x;
	float hw = max(UV2.x, 4.0);
	float lsig = UV2.y;  // 0.0 = 2-lane, +1.0 = 4-lane, -1.0 = 6-lane
	float x = (UV.y * 2.0 - 1.0) * hw;
	float mask = clamp(COLOR.a, 0.0, 1.0);

	vec2 wp = road_position.xz;
	vec2 p = vec2(x, s);
	vec2 pixel = max(fwidth(p), vec2(0.003));

	// Isotropic world-space aggregate & macro patches keep intersection pads completely seamless.
	float grit = texture(aggregate, wp * 0.175).r - 0.23;
	float patches = texture(wear, wp.yx * vec2(0.015, 0.015) + 0.37).r - 0.23;
	float streaks_iso = texture(wear, wp * 0.048).r - 0.23;
	float streaks_road = texture(wear, p * vec2(0.082, 0.026)).r - 0.23;
	float streaks = mix(streaks_iso, streaks_road, mask);

	// Align tire wear paths dynamically to real 2 / 4 / 6 lane counts, fading cleanly at junctions.
	float outer = hw - 0.58;
	// Match stage_asphalt: the wider two-lane climbs keep one centre line.
	float w4 = smoothstep(0.18, 0.72, lsig);
	float w6 = smoothstep(0.18, 0.72, -lsig);
	float w_double = max(w4 + w6, smoothstep(8.0, 8.75, hw));
	float lanes_per_side = 1.0 + w_double + smoothstep(9.3, 10.5, hw);
	float lane = outer / lanes_per_side;
	float lane_x = abs(x) + patches * 0.85;
	float centre = abs(mod(lane_x, lane) - lane * 0.5);
	float wheel_off = clamp(lane * 0.24, 0.68, 0.92);
	float track = abs(centre - wheel_off - streaks * 0.65);
	float polish = (1.0 - smoothstep(0.06, 0.68, track)) * mask;
	float wear_gain = clamp(0.15 - 2.4 * patches, 0.04, 0.36);
	float rubber = (1.0 - smoothstep(0.05, 0.44, track)) * wear_gain * mask;
	float verge = smoothstep(outer - 0.30, hw, abs(x) + streaks * 2.5) * mask;
	float stone = clamp(1.0 + 3.7 * grit + 2.8 * streaks + 1.85 * patches, 0.48, 1.82);
	float seam = stripe(x + streaks * 0.16, 0.038, pixel.x) * mask;

	vec3 road = vec3(0.069, 0.070, 0.071) * stone * (1.0 - rubber - 0.35 * seam);
	road *= mix(vec3(1.0), vec3(0.53, 0.45, 0.36), verge);

	// Authentic Chinese 2 / 4 / 6 lane markings, faded smoothly inside intersections & ring merges.
	float dash = stripe(mod(s, 9.0) - 4.5, 3.0, pixel.y);
	dash = mix(dash, 1.0 / 3.0, smoothstep(2.0, 8.0, pixel.y));

	float yellow_paint = mix(
		stripe(x, 0.16, pixel.x),
		stripe(abs(x) - 0.145, 0.13, pixel.x),
		w_double
	);

	float inner_dash = stripe(abs(x) - outer * 0.5, 0.14, pixel.x) * w4;
	inner_dash += (
		stripe(abs(x) - outer * 0.3333, 0.14, pixel.x)
		+ stripe(abs(x) - outer * 0.6667, 0.14, pixel.x)
	) * w6;
	float white_paint = clamp(inner_dash * dash + stripe(abs(x) - outer, 0.16, pixel.x), 0.0, 1.0);

	float pit = asphalt_pothole(road, road_position, VERTEX, grit, streaks, max(pixel.x, pixel.y));
	float wear_paint = clamp(0.77 + 3.6 * grit + 2.9 * streaks + 2.0 * patches - rubber, 0.24, 1.0);
	white_paint *= wear_paint * mask;
	yellow_paint *= wear_paint * mask;

	vec3 white_col = vec3(0.55, 0.53, 0.46) * (1.0 + 0.55 * sheen);
	vec3 yellow_col = vec3(0.68, 0.45, 0.05) * (1.0 + 0.46 * sheen);
	vec3 col = mix(road, white_col, white_paint);
	col = mix(col, yellow_col, yellow_paint);
	float any_paint = clamp(white_paint + yellow_paint, 0.0, 1.0);

	vec2 water = road_water(1.0, pit, grit, patches, streaks, polish, verge);
	float wet = water.x;
	float puddle = water.y;
	vec2 slope = vec2(0.0);
	if (wet > 0.001) {
		float darken = mix(0.60, 0.86, any_paint);
		col *= mix(1.0, darken, wet * (0.72 + 0.28 * puddle));

		slope = rain_puddle_slope(wp, puddle, length(VERTEX));
		if (dot(slope, slope) > 1e-6) {
			vec3 n_world_rip = normalize(vec3(slope.x, 1.0, slope.y));
			vec3 n_view_rip = normalize((VIEW_MATRIX * vec4(n_world_rip, 0.0)).xyz);
			NORMAL = normalize(mix(NORMAL, n_view_rip, 0.75));
		}
	}

	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) : col;
	float texture_wear = 0.70 * grit + 0.68 * patches - 0.045 * polish;
	float dry_rough = clamp(asphalt_roughness() + texture_wear, 0.66, 0.98);
	float wet_rough = mix(clamp(0.32 + 0.34 * grit + 0.22 * patches, 0.24, 0.46), 0.075, puddle);
	ROUGHNESS = mix(dry_rough, wet_rough, wet);
	float base_spec = mix(asphalt_specular(), 0.10, any_paint);
	SPECULAR = mix(base_spec, mix(0.58, 0.88, puddle), wet);
	// Red holds the distance falloff from the nearest physical lamp on the deck.
	float pool = smoothstep(0.0, 1.0, COLOR.r);
	float visibility;
	vec3 em = road_light_ex(ALBEDO, pool, puddle, wet, 1.0, visibility);
	vec2 bump = vec2(grit + patches, streaks - grit) + slope * 0.65;
	em += water_reflection(VERTEX, normalize(VIEW), normalize(NORMAL), INV_VIEW_MATRIX,
			bump, wet, puddle, any_paint, ALBEDO, ROUGHNESS, SPECULAR);
	ALBEDO *= visibility;
	SPECULAR *= visibility;
	EMISSION = em * visibility;
}
