shader_type spatial;
#include "res://shaders/road_lighting.gdshaderinc"
#include "res://shaders/road_pothole.gdshaderinc"

// Read the two unmarked asphalt tiles as data. Their mid-grey level is ~0.23.
uniform sampler2D aggregate : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wear : repeat_enable, filter_linear_mipmap;
uniform float half_width = 6.5;
uniform bool ring_road = false;

// Pixel coverage of a stripe, including when it narrows to less than a pixel.
float stripe(float offset, float width, float pixel) {
	return clamp((width * 0.5 - abs(offset)) / pixel + 0.5, 0.0, min(1.0, width / pixel));
}

void fragment() {
	float s = UV.x;
	float hw = UV2.x > 0.5 ? UV2.x : half_width;
	float lsig = UV2.y;  // 0.0 = 2-lane, +1.0 = 4-lane, -1.0 = 6-lane
	float x = (UV.y * 2.0 - 1.0) * hw;
	vec2 p = vec2(x, s);
	vec2 pixel = max(fwidth(p), vec2(0.003));
	float grit = texture(aggregate, p * 0.175).r - 0.23;
	float streaks = texture(wear, p * vec2(0.082, 0.026)).r - 0.23;
	float patches = texture(wear, p.yx * vec2(0.009, 0.023) + 0.37).r - 0.23;

	// Align tire wear paths dynamically to real 2 / 4 / 6 lane counts (1 / 2 / 3 lanes per side).
	float outer = hw - 0.58;
	float lanes_per_side = 1.0 + smoothstep(6.8, 8.2, hw) + smoothstep(9.3, 10.5, hw);
	float lane = outer / lanes_per_side;
	// Vertex data follows the road. On stages COLOR.rg stores braking/apex wear;
	// on the ring road COLOR.rg stores independent left/right streetlamp pools.
	float apex = ring_road ? 0.0 : (COLOR.g - 0.5);
	float lane_x = abs(x) - apex * 0.85 * sign(x) + patches * 0.85;
	float centre = abs(mod(lane_x, lane) - lane * 0.5);
	float wheel_off = clamp(lane * 0.24, 0.68, 0.92);
	float track = abs(centre - wheel_off - streaks * 0.65);
	float polish = 1.0 - smoothstep(0.06, 0.68, track);
	float wear_gain = ring_road
		? clamp(0.15 - 2.4 * patches, 0.04, 0.36)
		: clamp(0.14 + 0.22 * COLOR.r + 0.18 * abs(apex) - 2.4 * patches, 0.03, 0.48);
	float rubber = (1.0 - smoothstep(0.05, 0.44, track)) * wear_gain;
	float verge = smoothstep(outer - 0.30, hw, abs(x) + streaks * 2.5);
	float stone = clamp(1.0 + 3.7 * grit + 2.8 * streaks + 1.85 * patches, 0.48, 1.82);
	// Paving seam along the road center & lane seams.
	float seam = stripe(x + streaks * 0.16, 0.038, pixel.x);
	vec3 road = vec3(0.069, 0.070, 0.071) * stone * (1.0 - rubber - 0.35 * seam);
	road *= mix(vec3(1.0), vec3(0.53, 0.45, 0.36), verge);

	// Authentic Chinese 2 / 4 / 6 lane markings:
	// - Outer white solid edge lines follow the tapered carriageway edge
	// - Center yellow: single solid yellow on 2-lane; double solid yellow on 4/6-lane
	// - Inner white dashes (3 m dash / 6 m gap): 0 on 2-lane, 1/side on 4-lane, 2/side on 6-lane
	float dash = stripe(mod(s, 9.0) - 4.5, 3.0, pixel.y);
	dash = mix(dash, 1.0 / 3.0, smoothstep(2.0, 8.0, pixel.y));

	float w_double = smoothstep(6.7, 7.6, hw);
	float yellow_paint = mix(
		stripe(x, 0.16, pixel.x),
		stripe(abs(x) - 0.145, 0.13, pixel.x),
		w_double
	);

	float w4 = smoothstep(0.18, 0.72, lsig);
	float w6 = smoothstep(0.18, 0.72, -lsig);
	float inner_dash = stripe(abs(x) - outer * 0.5, 0.14, pixel.x) * w4;
	inner_dash += (
		stripe(abs(x) - outer * 0.3333, 0.14, pixel.x)
		+ stripe(abs(x) - outer * 0.6667, 0.14, pixel.x)
	) * w6;
	float white_paint = clamp(inner_dash * dash + stripe(abs(x) - outer, 0.16, pixel.x), 0.0, 1.0);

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
			float jmask = 1.0 - stripe(along, 0.21, pixel.y);
			white_paint *= jmask;
			yellow_paint *= jmask;
		} else if (band < 2.0) {
			float bars = stripe(mod(x + 0.46, 0.92) - 0.46, 0.43, pixel.x);
			float mask = stripe(along, 3.35, pixel.y) * stripe(x, 2.0 * outer - 0.62, pixel.x);
			white_paint = mix(white_paint, bars * 0.82, mask);
			yellow_paint *= 1.0 - mask;
		} else if (band < 3.0) {
			vec2 q = vec2(x - outer + 0.72, along);
			float radius = length(q);
			float aa = max(pixel.x, pixel.y);
			metal = stripe(radius, 0.74, aa);
			float rim = stripe(radius - 0.32, 0.035, aa);
			float tread = stripe(mod(q.x + q.y, 0.075) - 0.0375, 0.024, aa);
			road *= 1.0 + metal * (-0.42 + 0.26 * tread - 0.31 * rim);
		} else {
			float cut = max(abs(x + lane * 0.52) - 0.74, abs(along + 0.07 * x) - 1.43);
			float fill = 1.0 - smoothstep(-0.04, 0.04 + max(pixel.x, pixel.y), cut + grit * 0.52);
			road *= 1.0 - 0.21 * fill - 0.32 * stripe(cut, 0.04, max(pixel.x, pixel.y));
		}
	}
	float pit = asphalt_pothole(road, road_position, VERTEX, grit, streaks, max(pixel.x, pixel.y));
	float wear_paint = clamp(0.77 + 3.6 * grit + 2.9 * streaks + 2.0 * patches - rubber, 0.24, 1.0);
	white_paint *= wear_paint;
	yellow_paint *= wear_paint;
	vec3 white_col = vec3(0.55, 0.53, 0.46) * (1.0 + 0.55 * sheen);
	vec3 yellow_col = vec3(0.68, 0.45, 0.05) * (1.0 + 0.46 * sheen);
	vec3 col = mix(road, white_col, white_paint);
	col = mix(col, yellow_col, yellow_paint);
	float any_paint = clamp(white_paint + yellow_paint, 0.0, 1.0);

	// Zero-extra-texture rain wetness & organic puddle masks reusing patches/streaks/wheel-paths.
	// On ring_road COLOR.b marks tunnel interior; keep tunnel asphalt dry inside.
	float tunnel_dry = ring_road ? smoothstep(0.05, 0.45, COLOR.b) : 0.0;
	float wet = rain_wetness * (1.0 - tunnel_dry);
	float puddle = 0.0;
	if (wet > 0.001) {
		// Natural mottled puddles pool along wheel ruts, low aggregate patches, and curb gutters.
		float puddle_field = -patches * 2.55 + streaks * 0.95 + polish * 0.22 + verge * 0.14 - grit * 0.45;
		puddle = max(pit, smoothstep(0.08, 0.48, puddle_field)) * wet;
		// Wet asphalt darkens due to internal water-film light absorption while lane markings stay legible.
		float darken = mix(0.60, 0.86, any_paint);
		col *= mix(1.0, darken, wet * (0.72 + 0.28 * puddle));

		// Near-camera procedural raindrop ripples inside puddles (skipped beyond 36 m).
		vec2 slope = rain_puddle_slope(road_position.xz, puddle, length(VERTEX));
		if (dot(slope, slope) > 1e-6) {
			vec3 n_world_rip = normalize(vec3(slope.x, 1.0, slope.y));
			vec3 n_view_rip = normalize((VIEW_MATRIX * vec4(n_world_rip, 0.0)).xyz);
			NORMAL = normalize(mix(NORMAL, n_view_rip, 0.75));
		}
	}

	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) : col;
	float texture_wear = 0.70 * grit + 0.68 * patches - 0.07 * polish;
	float dry_rough = clamp(asphalt_roughness() + texture_wear, 0.65, 0.98) - 0.13 * metal;
	float wet_rough = mix(clamp(0.32 + 0.34 * grit + 0.22 * patches, 0.24, 0.46), 0.075, puddle);
	ROUGHNESS = mix(dry_rough, wet_rough, wet);
	float base_spec = mix(asphalt_specular(), 0.10, any_paint);
	SPECULAR = mix(base_spec, mix(0.58, 0.88, puddle), wet);
	float nx = x / hw;
	float pool = ring_road ? street_light(nx, COLOR.rg) : street_light(nx, COLOR.bb);
	float visibility;
	vec3 em = road_light_ex(ALBEDO, pool, puddle, wet, 1.0 - tunnel_dry, visibility);
	if (wet > 0.001) {
		em += rain_sky_reflection(normalize(VIEW), normalize(NORMAL), INV_VIEW_MATRIX, puddle, wet);
	}
	if (ring_road) {
		// Ceiling lights remain on in daytime, including on sloped tunnel approaches.
		float led = smoothstep(0.0, 1.0, COLOR.b) * (1.0 - 0.64 * nx * nx);
		em += ALBEDO * vec3(1.0, 0.78, 0.53) * led * (0.42 + 0.53 * lamps)
			* (OUTPUT_IS_SRGB ? 0.47 : 1.0);
	}
	ALBEDO *= visibility;
	SPECULAR *= visibility;
	EMISSION = em * visibility;
}
