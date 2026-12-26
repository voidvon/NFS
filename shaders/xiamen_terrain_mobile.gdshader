shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

// Dedicated low-VGPR mobile terrain shader (Android / iOS / WebGL 2 friendly).
// Preserves the exact Xiamen visual palette, evergreen forest canopy, golden sand,
// granite cliffs, wet tidal shoreline, and aerial haze while eliminating desktop Uber-Shader
// register pressure, 22x dFdx/dFdy derivatives, textureGrad double-taps, and procedural rock fbm3.
uniform sampler2D tex_coastal : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_hill : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_park : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D tex_sand : source_color, filter_linear_mipmap, repeat_enable;

#include "res://shaders/xiamen_ground_cover.gdshaderinc"

uniform float tile_coastal = 0.096;
uniform float tile_hill = 0.076;
uniform float tile_park = 0.085;
uniform float tile_sand = 0.040;

uniform bool use_tex_rock = false;
uniform sampler2D tex_rock : source_color, hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float tile_rock = 0.048;
uniform vec3 rock_tint : source_color = vec3(0.90, 0.85, 0.78);
uniform float rock_tint_strength : hint_range(0.0, 1.0) = 0.35;

uniform float sea_level = -1.6;
uniform float cliff_start_slope = 0.165;
uniform float cliff_full_slope = 0.355;
uniform float forest_start_y = 10.5;
uniform float forest_full_y = 36.0;
uniform float ridge_rock_start_y = 96.0;
uniform float normal_detail_strength : hint_range(0.0, 2.0) = 1.15;
uniform bool mobile_low_cost = true;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

const mat2 ROT_M23 = mat2(vec2(0.9205049, -0.3907311), vec2(0.3907311, 0.9205049));

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = mod(floor(p), 289.0);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec2 fold_sand_uv(vec2 uv) {
	return vec2(uv.x, 0.85 + 0.105 * sin(uv.y * 6.2831853));
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	mist_weight = valley_weight(v_world_pos, distance(v_world_pos, CAMERA_POSITION_WORLD));
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 wp = v_world_pos;
	vec2 xz = wp.xz;
	vec3 wn = normalize(v_world_nrm);
	float n_y = clamp(wn.y, 0.0, 1.0);
	float slope = 1.0 - n_y;

	float cam_dist = length(CAMERA_POSITION_WORLD - wp);
	float far_fade = smoothstep(550.0, 2200.0, cam_dist);

	// Compact 3-scale organic breakup (zero fbm3 / zero derivative overhead)
	float n_island = vnoise(xz * 0.0026 + vec2(3.1, 7.4));
	float n_macro = vnoise(xz * 0.0092 + vec2(11.3, 2.7));
	float n_grove = vnoise(xz * 0.036 + vec2(8.1, 2.4));
	float n_crown = vnoise(ROT_M23 * xz * 0.092 + vec2(1.9, 17.5));

	vec2 warp = (vec2(n_macro, n_island) - 0.5) * 0.22;

	vec4 w = COLOR;
	float wsum = max(w.r + w.g + w.b + w.a, 0.0001);
	w /= wsum;

	// Single-tap hardware mipmapped sampling (no dFdx/dFdy or textureGrad stall on TBDR)
	vec3 c_coastal = vec3(0.082, 0.130, 0.042);
	if (w.r > 0.01) {
		vec3 raw_c = texture(tex_coastal, xz * tile_coastal + warp).rgb;
		c_coastal = mix(raw_c, vec3(0.132, 0.198, 0.064), far_fade * 0.60) * vec3(0.78, 0.91, 0.74);
	}

	vec3 c_hill = vec3(0.046, 0.092, 0.028);
	if (w.g > 0.01) {
		vec3 raw_h = texture(tex_hill, xz * tile_hill + warp * 0.8).rgb;
		c_hill = mix(raw_h, vec3(0.118, 0.155, 0.045), far_fade * 0.60) * vec3(0.72, 0.88, 0.64);
	}

	vec3 c_park = vec3(0.068, 0.132, 0.038);
	if (w.b > 0.01) {
		vec3 raw_p = texture(tex_park, xz * tile_park + warp * 0.7).rgb;
		c_park = mix(raw_p, vec3(0.145, 0.165, 0.032), far_fade * 0.55) * vec3(0.50, 0.64, 0.86);
	}

	float raw_beach = smoothstep(0.05, 0.48, w.a + (n_macro - 0.5) * 0.20 + (n_grove - 0.5) * 0.12);
	float coast_edge_sand = (1.0 - smoothstep(sea_level + 0.25, sea_level + 1.85 + n_macro * 0.85, wp.y))
		* (1.0 - smoothstep(0.18, 0.40, slope));
	float sand_mask = clamp(max(raw_beach, coast_edge_sand * 0.68), 0.0, 1.0);

	vec3 c_sand = vec3(0.44, 0.34, 0.20);
	if (sand_mask > 0.01) {
		vec3 raw_s = texture(tex_sand, fold_sand_uv(xz * tile_sand + warp * 0.4)).rgb;
		vec3 sand_base = mix(vec3(0.40, 0.30, 0.175), vec3(0.49, 0.38, 0.225), n_macro);
		c_sand = mix(sand_base, raw_s * vec3(1.16, 0.99, 0.74), 0.52 - far_fade * 0.28);
		c_sand *= mix(0.89, 1.08, n_grove * 0.60 + n_crown * 0.40);
	}

	float turf_wsum = max(w.r + w.g + w.b, 0.0001);
	vec3 turf_col = (c_coastal * w.r + c_hill * w.g + c_park * w.b) / turf_wsum;

	vec3 turf_deep = turf_col * vec3(0.78, 0.85, 0.81);
	vec3 turf_warm = turf_col * vec3(1.22, 1.12, 0.74);
	turf_col = mix(turf_deep, turf_col, smoothstep(0.18, 0.68, n_island));
	turf_col = mix(turf_col, turf_warm, smoothstep(0.56, 0.88, n_macro) * 0.34);
	turf_col *= mix(0.86, 1.12, n_grove * 0.45 + n_crown * 0.30 * (1.0 - far_fade * 0.5) + 0.15);

	// Subtropical evergreen forest canopy matching desktop palette
	float elev_jitter = (n_macro - 0.5) * 18.0 + (n_island - 0.5) * 12.0;
	float forest_elev = smoothstep(forest_start_y, forest_full_y, wp.y + elev_jitter);
	float forest_patch = smoothstep(0.50, 0.78, n_island * 0.55 + n_macro * 0.45) * smoothstep(5.0, 18.0, wp.y) * 0.62;
	float forest_mask = clamp(max(max(forest_elev, w.g * 0.82), forest_patch) * (1.0 - sand_mask * 0.92), 0.0, 1.0);

	float aspect = clamp(dot(normalize(vec2(wn.x, wn.z) + vec2(0.0001)), vec2(0.62, -0.78)) * 0.5 + 0.5, 0.0, 1.0);

	vec3 canopy_gap = vec3(0.011, 0.032, 0.013);
	vec3 canopy_dark = vec3(0.023, 0.066, 0.020);
	vec3 canopy_mid = vec3(0.044, 0.104, 0.028);
	vec3 canopy_sun = vec3(0.094, 0.146, 0.033);

	float crown_h = clamp(n_grove * 0.42 + n_crown * 0.48 + 0.05, 0.0, 1.0);
	vec3 forest_col = mix(canopy_gap, canopy_dark, smoothstep(0.14, 0.40, crown_h));
	forest_col = mix(forest_col, canopy_mid, smoothstep(0.36, 0.66, crown_h));
	forest_col = mix(forest_col, canopy_sun, smoothstep(0.60, 0.88, crown_h) * (0.45 + 0.55 * aspect));
	forest_col = mix(forest_col, turf_col * vec3(0.55, 0.72, 0.50), 0.14 * (1.0 - far_fade * 0.7));
	forest_col = mix(forest_col * vec3(0.72, 0.86, 0.96), forest_col, smoothstep(0.12, 0.74, n_island * 0.5 + aspect * 0.5));

	vec3 veg_col = ground_cover(wp, turf_col, forest_col, forest_mask, n_grove, n_crown, cam_dist);
	vec3 col = mix(veg_col, c_sand, sand_mask);

	// Steep Fujian granite cliffs (dominant-axis texture fetch instead of 3x fbm3)
	float ridge_boost = smoothstep(ridge_rock_start_y, ridge_rock_start_y + 95.0, wp.y)
		* smoothstep(0.54, 0.84, n_macro) * 0.095;
	float coast_bluff = (1.0 - smoothstep(sea_level + 1.0, sea_level + 14.0, wp.y)) * (1.0 - raw_beach) * 0.025;
	float eff_slope = slope + (n_macro - 0.5) * 0.065 + (n_grove - 0.5) * 0.045 + ridge_boost + coast_bluff;
	float cliff_mask = smoothstep(cliff_start_slope, cliff_full_slope, eff_slope) * (1.0 - raw_beach * 0.88);
	cliff_mask = exposed_rock(slope, cliff_mask, n_macro, n_grove, n_crown);

	float rock_rough = 0.86;
	if (cliff_mask > 0.01) {
		vec3 rock_col = vec3(0.13, 0.115, 0.10);
		if (use_tex_rock) {
			vec2 r_uv = abs(wn.x) > abs(wn.z) ? wp.zy * tile_rock : wp.xy * tile_rock;
			rock_col = texture(tex_rock, r_uv).rgb * rock_tint * mix(0.80, 1.18, n_grove);
		} else {
			rock_col = mix(vec3(0.08, 0.07, 0.06), vec3(0.22, 0.18, 0.14), n_grove * 0.6 + n_crown * 0.4);
		}
		float moss_ledge = smoothstep(0.62, 0.84, n_y) * smoothstep(0.32, 0.72, n_grove) * (1.0 - coast_bluff * 6.0);
		vec3 moss_col = mix(vec3(0.025, 0.062, 0.019), vec3(0.062, 0.102, 0.028), n_crown);
		rock_col = mix(rock_col, moss_col, moss_ledge * 0.82);

		float rim_ao = smoothstep(0.0, 0.35, cliff_mask) * (1.0 - smoothstep(0.35, 0.80, cliff_mask));
		col *= 1.0 - rim_ao * 0.28;
		float rock_h = dot(rock_col, vec3(0.333));
		rock_rough = mix(0.92, 0.76, smoothstep(0.42, 0.88, rock_h));
		col = mix(col, rock_col, cliff_mask);
	}

	// Wet tidal shoreline
	float wet_top = mix(sea_level + 0.80, sea_level + 1.95, raw_beach) + (n_macro - 0.5) * 0.48;
	float wet_mask = 1.0 - smoothstep(sea_level - 0.15, wet_top, wp.y);
	float deep_wet = 1.0 - smoothstep(sea_level - 0.20, sea_level + 0.50 + n_grove * 0.20, wp.y);
	wet_mask *= mix(smoothstep(0.03, 0.16, slope + 0.02), 1.0, max(raw_beach, deep_wet));
	col *= mix(1.0, 0.46, clamp(wet_mask * 0.72 + deep_wet * 0.42, 0.0, 0.84));

	// Valley AO & peak aerial haze
	float ridge_t = clamp(wp.y / 220.0, 0.0, 1.0);
	float valley_ao = mix(0.80, 1.06, smoothstep(0.08, 0.86, aspect * 0.48 + n_macro * 0.52));
	col *= mix(1.0, valley_ao, smoothstep(8.0, 52.0, wp.y));
	vec3 peak_haze = vec3(0.075, 0.128, 0.105);
	col = mix(col, mix(col, peak_haze, 0.28), ridge_t * 0.36);

	float rough_veg = mix(0.95, 0.93, forest_mask);
	float rough_sand = mix(0.91, 0.84, n_grove * 0.4);
	float rough_base = mix(rough_veg, rough_sand, sand_mask);
	rough_base = mix(rough_base, rock_rough, cliff_mask);
	ROUGHNESS = mix(rough_base, mix(0.46, 0.24, deep_wet), wet_mask);

	float spec_base = mix(0.11, 0.16, sand_mask);
	spec_base = mix(spec_base, 0.23, cliff_mask);
	SPECULAR = mix(spec_base, 0.42, wet_mask);
	METALLIC = 0.0;
	ALBEDO = max(col, vec3(0.0));
	FOG = vec4(valley_mist.rgb, mist_weight);
}
