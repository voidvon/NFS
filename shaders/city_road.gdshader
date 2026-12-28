shader_type spatial;
#include "res://shaders/road_pothole.gdshaderinc"

// Procedural road markings for streamed city roads
// (zero extra textures, WebGL 2 & Mobile friendly).
uniform sampler2D aggregate : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wear : repeat_enable, filter_linear_mipmap;
uniform vec3 tint = vec3(1.0);
uniform float paint_strength = 0.80;
uniform float sheen : hint_range(0.0, 1.0) = 0.0;
uniform float rain_wetness : hint_range(0.0, 1.0) = 0.0;
varying vec3 road_position;

void vertex() {
	road_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float stripe(float offset, float width, float pixel) {
	return clamp((width * 0.5 - abs(offset)) / pixel + 0.5, 0.0, min(1.0, width / pixel));
}

void fragment() {
	float s = UV.x;
	float hw = max(abs(UV2.x), 3.0);
	float lsig = UV2.y;  // -2.0 = 1-way ramp, 0.0 = 2-lane, +1.0 = 4-lane, -1.0 = 6-lane
	float x = (UV.y * 2.0 - 1.0) * hw;
	vec2 p = vec2(x, s);
	vec2 pixel = max(fwidth(p), vec2(0.004));

	float grit = texture(aggregate, p * 0.175).r - 0.23;
	float streaks = texture(wear, p * vec2(0.082, 0.026)).r - 0.23;
	float outer = max(hw - clamp(hw * 0.08, 0.28, 0.58), 1.0);
	float verge = smoothstep(outer - 0.28, hw, abs(x) + streaks * 2.2);
	float stone = clamp(1.0 + 3.5 * grit + 2.4 * streaks, 0.52, 1.75);

	vec3 road = vec3(0.069, 0.070, 0.071) * tint * stone;
	road *= mix(vec3(1.0), vec3(0.56, 0.49, 0.41), verge);
	float pit = 0.0;
	if (UV2.x > 0.0) { // Negative widths mask bridges, tunnels and ramps.
		pit = asphalt_pothole(road, road_position, VERTEX, grit, streaks, max(pixel.x, pixel.y));
	}

	float dash = stripe(mod(s, 9.0) - 4.5, 3.0, pixel.y);
	dash = mix(dash, 1.0 / 3.0, smoothstep(2.0, 8.0, pixel.y));

	float is_oneway = smoothstep(-1.4, -1.7, lsig);
	float w_double = smoothstep(6.7, 7.6, hw) * (1.0 - is_oneway);
	float yellow_paint = mix(
		stripe(x, 0.16, pixel.x),
		stripe(abs(x) - 0.145, 0.13, pixel.x),
		w_double
	) * (1.0 - is_oneway);

	float w4 = smoothstep(0.18, 0.72, lsig);
	float w6 = smoothstep(0.18, 0.72, -lsig) * (1.0 - is_oneway);
	float inner_dash = stripe(x, 0.14, pixel.x) * is_oneway * smoothstep(3.55, 3.85, hw);
	inner_dash += stripe(abs(x) - outer * 0.5, 0.14, pixel.x) * w4;
	inner_dash += (
		stripe(abs(x) - outer * 0.3333, 0.14, pixel.x)
		+ stripe(abs(x) - outer * 0.6667, 0.14, pixel.x)
	) * w6;
	float white_paint = clamp(inner_dash * dash + stripe(abs(x) - outer, 0.16, pixel.x), 0.0, 1.0);

	float wear_paint = clamp(0.80 + 3.0 * grit + 2.2 * streaks, 0.28, 1.0) * paint_strength;
	white_paint *= wear_paint;
	yellow_paint *= wear_paint;

	vec3 white_col = vec3(0.55, 0.53, 0.46) * (1.0 + 0.45 * sheen);
	vec3 yellow_col = vec3(0.68, 0.45, 0.05) * (1.0 + 0.38 * sheen);
	vec3 col = mix(road, white_col, white_paint);
	col = mix(col, yellow_col, yellow_paint);
	float any_paint = clamp(white_paint + yellow_paint, 0.0, 1.0);

	if (rain_wetness > 0.001) {
		float darken = mix(0.64, 0.86, any_paint);
		col *= mix(1.0, darken, rain_wetness);
	}

	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) : col;
	float dry_rough = clamp(mix(0.84, 0.74, sheen) + 0.65 * grit + 0.45 * streaks, 0.68, 0.96);
	ROUGHNESS = mix(dry_rough, mix(0.24, 0.075, pit), rain_wetness);
	float base_spec = mix(mix(0.24, 0.34, sheen), 0.10, any_paint);
	SPECULAR = mix(base_spec, mix(0.66, 0.88, pit), rain_wetness);
}
