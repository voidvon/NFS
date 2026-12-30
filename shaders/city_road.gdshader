shader_type spatial;
#include "res://shaders/road_pothole.gdshaderinc"

// Procedural road markings for streamed city roads
// (zero extra textures, WebGL 2 & Mobile friendly).
uniform sampler2D aggregate : repeat_enable, filter_linear_mipmap_anisotropic;
uniform sampler2D wear : repeat_enable, filter_linear_mipmap;
uniform vec3 tint = vec3(1.0);
uniform float paint_strength = 0.80;
uniform float sheen : hint_range(0.0, 1.0) = 0.0;
uniform bool covered = false;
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
	bool median = UV2.y >= 8.0;
	bool shared_left = UV2.y < -10.;
	float hw = max(abs(UV2.x), 3.0);
	float lsig = shared_left ? UV2.y+10. : UV2.y;  // -(lanes+1) for one-way, 0/+1/-1 for 2/4/6 lanes both ways
	float x = median ? UV.y : (UV.y * 2.0 - 1.0) * hw;
	bool inside = median || (shared_left && x < 0.);
	vec2 p = vec2(x, s);
	vec2 pixel = max(fwidth(p), vec2(0.004));

	float grit = texture(aggregate, p * 0.175).r - 0.23;
	float streaks = texture(wear, p * vec2(0.082, 0.026)).r - 0.23;
	float outer = max(hw - clamp(hw * 0.08, 0.28, 0.58), 1.0);
	float verge = smoothstep(outer - 0.28, hw, abs(x) + streaks * 2.2);
	float stone = clamp(1.0 + 3.5 * grit + 2.4 * streaks, 0.52, 1.75);

	vec3 road = vec3(0.069, 0.070, 0.071) * tint * stone;
	road *= mix(vec3(1.0), vec3(0.56, 0.49, 0.41), inside ? 0. : verge);
	float pit = 0.0;
	if (UV2.x > 0.0) { // Negative widths mask bridges, tunnels and ramps.
		pit = asphalt_pothole(road, road_position, VERTEX, grit, streaks, max(pixel.x, pixel.y));
	}

	float dash = stripe(mod(s, 9.0) - 4.5, 3.0, pixel.y);
	dash = mix(dash, 1.0 / 3.0, smoothstep(2.0, 8.0, pixel.y));

	float is_oneway = step(1.5, -lsig);
	float w_double = smoothstep(6.7, 7.6, hw) * min(abs(lsig), 1.0) * (1.0 - is_oneway);
	float yellow_paint = mix(
		stripe(x, 0.16, pixel.x),
		stripe(abs(x) - 0.145, 0.13, pixel.x),
		w_double
	) * (1.0 - is_oneway);

	float w4 = smoothstep(0.18, 0.72, lsig);
	float w6 = smoothstep(0.18, 0.72, -lsig) * (1.0 - is_oneway);
	// No yellow centre line between lanes travelling in the same direction.
	float inner_dash = stripe(x, 0.14, pixel.x) * (float(lsig == -3.0) + float(lsig == -5.0));
	inner_dash += stripe(abs(x) - outer / 3.0, 0.14, pixel.x) * float(lsig == -4.0);
	inner_dash += stripe(abs(x) - outer * 0.5, 0.14, pixel.x) * float(lsig == -5.0);
	inner_dash += stripe(abs(x) - outer * 0.5, 0.14, pixel.x) * w4;
	inner_dash += (
		stripe(abs(x) - outer * 0.3333, 0.14, pixel.x)
		+ stripe(abs(x) - outer * 0.6667, 0.14, pixel.x)
	) * w6;
	float edge = inside ? stripe(x+hw,.13,pixel.x)*dash : stripe(abs(x)-outer,.16,pixel.x);
	float white_paint = clamp(inner_dash*dash+edge, 0., 1.);
	if (median) {
		// Continuous world-metre UVs across the new pavement. The double
		// yellow line opens up into a hatched approach to each splitter.
		float warn = covered ? clamp(1.-min(s,UV2.y-8.-s)/46., 0., 1.) : 0.;
		float radius = .145 + warn*min(.96, max(.24, abs(UV2.x)-.26));
		float hatch = stripe(mod(s+abs(x)*sign(s-.5*(UV2.y-8.)),3.)-1.5,.54,pixel.y);
		yellow_paint = max(stripe(abs(x)-radius,.14,pixel.x), hatch * warn * step(abs(x),radius));
		white_paint = stripe(abs(x)-4.,.14,pixel.x)*dash*smoothstep(5.2,6.5,hw);
		white_paint += stripe(abs(x)-8.,.14,pixel.x)*dash*smoothstep(9.2,10.5,hw);
		white_paint += stripe(abs(x)-12.,.14,pixel.x)*dash*smoothstep(13.2,14.5,hw);
	}

	float wear_paint = clamp(0.80 + 3.0 * grit + 2.2 * streaks, 0.28, 1.0) * paint_strength * (median ? 1. : smoothstep(3.25, 4.0, hw));
	white_paint *= wear_paint;
	yellow_paint *= wear_paint;

	vec3 white_col = vec3(0.55, 0.53, 0.46) * (1.0 + 0.45 * sheen);
	vec3 yellow_col = vec3(0.68, 0.45, 0.05) * (1.0 + 0.38 * sheen);
	vec3 col = mix(road, white_col, white_paint);
	col = mix(col, yellow_col, yellow_paint);
	float any_paint = clamp(white_paint + yellow_paint, 0.0, 1.0);

	float wetness = covered ? 0.0 : rain_wetness;
	if (wetness > 0.001) {
		float darken = mix(0.64, 0.86, any_paint);
		col *= mix(1.0, darken, wetness);
	}

	if (covered) {
		float along = abs(mod(s+6.0, 12.0)-6.0);
		float pool = exp(-0.10*along*along);
		float shoulder = inside ? 1.0 : 1.0 - 0.65*smoothstep(.70, 1.0, abs(x)/hw);
		vec3 lit = col * shoulder * vec3(1.0, .86, .68) * (.52 + .58*pool);
		EMISSION = OUTPUT_IS_SRGB ? sqrt(lit) : lit;
		col *= .12;
	}
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) : col;
	float dry_rough = clamp(mix(0.84, 0.74, sheen) + 0.65 * grit + 0.45 * streaks, 0.68, 0.96);
	ROUGHNESS = mix(dry_rough, mix(0.24, 0.075, pit), wetness);
	float base_spec = mix(mix(0.24, 0.34, sheen), 0.10, any_paint);
	SPECULAR = mix(base_spec, mix(0.66, 0.88, pit), wetness);
}
