shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

// Existing uniforms kept 100% compatible with xiamen_world_manager.gd
uniform sampler2D tex_coastal : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_hill : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_park : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_sand : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

#include "res://shaders/xiamen_ground_cover.gdshaderinc"

uniform float tile_coastal = 0.096;
uniform float tile_hill = 0.076;
uniform float tile_park = 0.085;
uniform float tile_sand = 0.040;

// Reserved optional rock texture interface (plug in A8 granite/rock texture when ready)
uniform bool use_tex_rock = false;
uniform sampler2D tex_rock : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float tile_rock = 0.048;
uniform vec3 rock_tint : source_color = vec3(0.90, 0.85, 0.78);
uniform float rock_tint_strength : hint_range(0.0, 1.0) = 0.35;

// Ecological & cliff controls (tuned for Xiamen Island 1:2 DEM: y in [-3.8, 227.6])
uniform float sea_level = -1.6;
uniform float cliff_start_slope = 0.165;
uniform float cliff_full_slope = 0.355;
uniform float forest_start_y = 10.5;
uniform float forest_full_y = 36.0;
uniform float ridge_rock_start_y = 96.0;
uniform float normal_detail_strength : hint_range(0.0, 2.0) = 1.15;
uniform bool mobile_low_cost = false;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

const mat2 ROT_37 = mat2(vec2(0.7986355, 0.6018150), vec2(-0.6018150, 0.7986355));
const mat2 ROT_M23 = mat2(vec2(0.9205049, -0.3907311), vec2(0.3907311, 0.9205049));

// Precision-safe float hash (no sin banding, WebGL 2 / GLSL ES 3.0 safe)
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

// Returns vec3(noise_value, d/dx, d/dy) for cheap analytical bump normals
vec3 vnoise_d(vec2 p) {
	vec2 i = mod(floor(p), 289.0);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	vec2 du = 6.0 * f * (1.0 - f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	float k1 = b - a;
	float k2 = c - a;
	float k3 = a - b - c + d;
	return vec3(a + k1 * u.x + k2 * u.y + k3 * u.x * u.y, du * vec2(k1 + k3 * u.y, k2 + k3 * u.x));
}

float fbm2(vec2 p) {
	float v = vnoise(p) * 0.62;
	v += vnoise(ROT_37 * p * 2.07 + vec2(17.3, 9.2)) * 0.38;
	return v;
}

float fbm3(vec2 p) {
	float v = vnoise(p) * 0.52;
	p = ROT_37 * p * 2.03 + vec2(13.7, 7.1);
	v += vnoise(p) * 0.31;
	p = ROT_M23 * p * 2.11 + vec2(3.9, 21.4);
	v += vnoise(p) * 0.17;
	return v;
}

vec3 sample_anti_tile_grad(
	sampler2D tex,
	vec2 uv0, vec2 dx0, vec2 dy0,
	vec2 uv1, vec2 dx1, vec2 dy1,
	float blend_w
) {
	vec3 c0 = textureGrad(tex, uv0, dx0, dy0).rgb;
	vec3 c1 = textureGrad(tex, uv1, dx1, dy1).rgb;
	return mix(c0, c1, blend_w);
}

// ground_sand.png is a vertical dirt cross-section with a grass rim at v=0;
// fold v smoothly inside [0.74, 0.96] so only clean fine sandy grit is ever sampled.
vec2 fold_sand_uv(vec2 uv) {
	return vec2(uv.x, 0.85 + 0.105 * sin(uv.y * 6.2831853));
}

// Crisp fractured Fujian weathered granite (blocky facets, mineral speckle, subtle bedding — no blurry worms)
vec3 eval_granite_plane(vec2 p, out float out_h) {
	// Crisp fractured Fujian weathered granite (warm buff-ochre quartz, dark biotite crevices, mineral grit)
	vec2 q = p * 0.105;
	float block = fbm3(q + vec2(3.1, 8.7));
	float ridge1 = 1.0 - abs(vnoise(ROT_37 * p * 0.19 + vec2(block * 1.4, 2.3)) * 2.0 - 1.0);
	float ridge2 = 1.0 - abs(vnoise(ROT_M23 * p * 0.42 + vec2(5.7, block * 1.1)) * 2.0 - 1.0);
	float facets = ridge1 * 0.55 + ridge2 * 0.45;
	float bed = vnoise(vec2(p.x * 0.06, p.y * 0.34 + block * 1.8));
	float grit = vnoise(p * 0.85 + vec2(9.4, 1.8));
	float fine_speck = vnoise(ROT_37 * p * 1.95);

	float crevice = smoothstep(0.64, 0.96, facets);
	float h = clamp(block * 0.36 + bed * 0.24 + grit * 0.24 + fine_speck * 0.16 - crevice * 0.40, 0.0, 1.0);
	out_h = h;

	// Warm Fujian coastal granite palette (linear space)
	vec3 r_dark = vec3(0.036, 0.031, 0.027);
	vec3 r_mid = vec3(0.128, 0.108, 0.088);
	vec3 r_warm = vec3(0.242, 0.194, 0.142);
	vec3 r_lichen = vec3(0.106, 0.118, 0.088);

	vec3 col = mix(r_mid, r_warm, smoothstep(0.28, 0.78, h));
	col = mix(col, r_lichen, smoothstep(0.54, 0.86, vnoise(p * 0.075 + vec2(17.0, 4.0))) * 0.34);
	col *= mix(0.74, 1.24, grit * 0.60 + fine_speck * 0.40);
	col = mix(col, r_dark, crevice * 0.66 + (1.0 - bed) * 0.18);
	return col;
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
	float far_fade = smoothstep(600.0, 2600.0, cam_dist);
	float canopy_detail_fade = 1.0 - smoothstep(180.0, 1650.0, cam_dist);
	float rock_detail_fade = 1.0 - smoothstep(120.0, 1100.0, cam_dist);

	// Multi-scale procedural noise for anti-tiling, island districts, forest groves & crowns
	float n_island = mobile_low_cost
		? vnoise(xz * 0.0026 + vec2(3.1, 7.4))
		: fbm2(xz * 0.0026 + vec2(3.1, 7.4));                    // ~385 m district/forest groves
	float n_macro = mobile_low_cost
		? vnoise(xz * 0.0092 + vec2(11.3, 2.7))
		: fbm2(xz * 0.0092 + vec2(11.3, 2.7));                   // ~108 m clearings/outcrops
	float n_blend = mobile_low_cost
		? n_macro
		: fbm2(ROT_37 * xz * 0.017 + vec2(5.2, 13.8));           // ~58 m anti-tile mixer
	float n_grove = mobile_low_cost
		? vnoise(xz * 0.036 + vec2(8.1, 2.4))
		: fbm3(xz * 0.036 + vec2(8.1, 2.4));                     // ~28 m canopy grove mounds
	float n_crown = mobile_low_cost
		? vnoise(ROT_M23 * xz * 0.092 + vec2(1.9, 17.5))
		: fbm3(ROT_M23 * xz * 0.092 + vec2(1.9, 17.5));          // ~11 m individual tree crowns
	float n_leaf = mobile_low_cost ? 0.5 : vnoise(ROT_37 * xz * 0.24); // ~4 m leafy stipple

	float tile_mix = smoothstep(0.24, 0.76, n_blend);
	vec2 warp = (vec2(n_macro, n_blend) - 0.5) * 0.28;
	vec2 xz_rot = ROT_37 * xz;

	// Normalize terrain splat weights (R=coastal, G=hill, B=park, A=sand)
	vec4 w = COLOR;
	float wsum = max(w.r + w.g + w.b + w.a, 0.0001);
	w /= wsum;

	// Explicit derivatives outside branches (100% WebGL 2 / GLSL ES 3.0 compliant)
	vec2 c_uv0 = xz * tile_coastal + warp;
	vec2 c_uv1 = xz_rot * (tile_coastal * 0.37) + vec2(0.37, 0.71) - warp * 0.6;
	vec2 c_dx0 = dFdx(c_uv0); vec2 c_dy0 = dFdy(c_uv0);
	vec2 c_dx1 = dFdx(c_uv1); vec2 c_dy1 = dFdy(c_uv1);

	vec2 h_uv0 = xz * tile_hill + warp * 0.8;
	vec2 h_uv1 = xz_rot * (tile_hill * 0.41) + vec2(0.61, 0.23) + warp * 0.5;
	vec2 h_dx0 = dFdx(h_uv0); vec2 h_dy0 = dFdy(h_uv0);
	vec2 h_dx1 = dFdx(h_uv1); vec2 h_dy1 = dFdy(h_uv1);

	vec2 p_uv0 = xz * tile_park + warp * 0.7;
	vec2 p_uv1 = xz_rot * (tile_park * 0.43) + vec2(0.19, 0.83);
	vec2 p_dx0 = dFdx(p_uv0); vec2 p_dy0 = dFdy(p_uv0);
	vec2 p_dx1 = dFdx(p_uv1); vec2 p_dy1 = dFdy(p_uv1);

	vec2 s_uv0 = fold_sand_uv(xz * tile_sand + warp * 0.4);
	vec2 s_uv1 = fold_sand_uv(xz_rot * (tile_sand * 0.53) + vec2(0.41, 0.17));
	vec2 s_dx0 = dFdx(s_uv0); vec2 s_dy0 = dFdy(s_uv0);
	vec2 s_dx1 = dFdx(s_uv1); vec2 s_dy1 = dFdy(s_uv1);

	// 1. Base anti-tiled turf layers
	bool single_tap = mobile_low_cost && cam_dist > 160.0;
	vec3 c_coastal = vec3(0.082, 0.130, 0.042);
	if (w.r > 0.005) {
		vec3 raw_c = single_tap
			? textureGrad(tex_coastal, c_uv0, c_dx0, c_dy0).rgb
			: sample_anti_tile_grad(tex_coastal, c_uv0, c_dx0, c_dy0, c_uv1, c_dx1, c_dy1, tile_mix);
		c_coastal = mix(raw_c, vec3(0.132, 0.198, 0.064), far_fade * 0.60) * vec3(0.78, 0.91, 0.74);
	}

	vec3 c_hill = vec3(0.046, 0.092, 0.028);
	if (w.g > 0.005) {
		vec3 raw_h = single_tap
			? textureGrad(tex_hill, h_uv0, h_dx0, h_dy0).rgb
			: sample_anti_tile_grad(tex_hill, h_uv0, h_dx0, h_dy0, h_uv1, h_dx1, h_dy1, 1.0 - tile_mix);
		c_hill = mix(raw_h, vec3(0.118, 0.155, 0.045), far_fade * 0.60) * vec3(0.72, 0.88, 0.64);
	}

	vec3 c_park = vec3(0.068, 0.132, 0.038);
	if (w.b > 0.005) {
		vec3 raw_p = single_tap
			? textureGrad(tex_park, p_uv0, p_dx0, p_dy0).rgb
			: sample_anti_tile_grad(tex_park, p_uv0, p_dx0, p_dy0, p_uv1, p_dx1, p_dy1, tile_mix);
		c_park = mix(raw_p, vec3(0.145, 0.165, 0.032), far_fade * 0.55) * vec3(0.50, 0.64, 0.86);
	}

	// Sand mask hugs beaches cleanly with noise-feathered edge (softens coarse mesh beach zig-zags)
	float raw_beach = smoothstep(0.05, 0.48, w.a + (n_macro - 0.5) * 0.20 + (n_grove - 0.5) * 0.12);
	float coast_edge_sand = (1.0 - smoothstep(sea_level + 0.25, sea_level + 1.85 + n_macro * 0.85, wp.y))
		* (1.0 - smoothstep(0.18, 0.40, slope));
	float sand_mask = clamp(max(raw_beach, coast_edge_sand * 0.68), 0.0, 1.0);

	vec3 c_sand = vec3(0.44, 0.34, 0.20);
	if (sand_mask > 0.01) {
		vec3 raw_s = sample_anti_tile_grad(tex_sand, s_uv0, s_dx0, s_dy0, s_uv1, s_dx1, s_dy1, tile_mix);
		// Warm golden-honey Xiamen quartz sand (avoids chalky beige under bright ACES sun)
		vec3 sand_base = mix(vec3(0.40, 0.30, 0.175), vec3(0.49, 0.38, 0.225), n_macro);
		c_sand = mix(sand_base, raw_s * vec3(1.16, 0.99, 0.74), 0.52 - far_fade * 0.28);
		c_sand *= mix(0.89, 1.08, n_grove * 0.60 + n_crown * 0.40);
	}

	float turf_wsum = max(w.r + w.g + w.b, 0.0001);
	vec3 turf_col = (c_coastal * w.r + c_hill * w.g + c_park * w.b) / turf_wsum;

	// Large-scale organic island tone breakup kills flat painted sheet look across 3-6 km views
	vec3 turf_deep = turf_col * vec3(0.78, 0.85, 0.81);
	vec3 turf_warm = turf_col * vec3(1.22, 1.12, 0.74);
	turf_col = mix(turf_deep, turf_col, smoothstep(0.18, 0.68, n_island));
	turf_col = mix(turf_col, turf_warm, smoothstep(0.56, 0.88, n_macro) * 0.34);
	turf_col *= mix(0.86, 1.12, n_grove * 0.45 + n_crown * 0.30 * (1.0 - far_fade * 0.5) + 0.15);

	// 2. Dense subtropical evergreen forest canopy (Gulangyu / Wulaofeng / Zengshan / Dongping)
	float elev_jitter = (n_macro - 0.5) * 18.0 + (n_island - 0.5) * 12.0;
	float forest_elev = smoothstep(forest_start_y, forest_full_y, wp.y + elev_jitter);
	// Lowland coastal hills & parks also catch organic woodland groves
	float forest_patch = smoothstep(0.50, 0.78, n_island * 0.55 + n_macro * 0.45) * smoothstep(5.0, 18.0, wp.y) * 0.62;
	float forest_mask = clamp(max(max(forest_elev, w.g * 0.82), forest_patch) * (1.0 - sand_mask * 0.92), 0.0, 1.0);

	float aspect = clamp(dot(normalize(vec2(wn.x, wn.z) + vec2(0.0001)), vec2(0.62, -0.78)) * 0.5 + 0.5, 0.0, 1.0);

	// Deep, lush 4-tone subtropical evergreen canopy (strong crown-to-gap contrast reads like real trees!)
	vec3 canopy_gap = vec3(0.011, 0.032, 0.013);
	vec3 canopy_dark = vec3(0.023, 0.066, 0.020);
	vec3 canopy_mid = vec3(0.044, 0.104, 0.028);
	vec3 canopy_sun = vec3(0.094, 0.146, 0.033);

	float crown_h = clamp(n_grove * 0.38 + n_crown * 0.42 + (n_leaf - 0.5) * 0.36 * (1.0 - far_fade * 0.60), 0.0, 1.0);
	vec3 forest_col = mix(canopy_gap, canopy_dark, smoothstep(0.14, 0.40, crown_h));
	forest_col = mix(forest_col, canopy_mid, smoothstep(0.36, 0.66, crown_h));
	forest_col = mix(forest_col, canopy_sun, smoothstep(0.60, 0.88, crown_h) * (0.45 + 0.55 * aspect));
	// Keep just a whisper of textured hill grass grain close-up while preserving dense canopy look
	forest_col = mix(forest_col, turf_col * vec3(0.55, 0.72, 0.50), 0.14 * (1.0 - far_fade * 0.7));
	// Cool teal-shadowed valleys vs warmer sunlit ridge shoulders
	forest_col = mix(forest_col * vec3(0.72, 0.86, 0.96), forest_col, smoothstep(0.12, 0.74, n_island * 0.5 + aspect * 0.5));

	vec3 veg_col = ground_cover(wp, turf_col, forest_col, forest_mask, n_grove, n_crown, cam_dist);
	vec3 col = mix(veg_col, c_sand, sand_mask);

	// 3. Triplanar Fujian granite cliff — tight to genuinely steep flanks & rock-cut portals!
	//    (Leaves rounded mountain hills 85-90% lush evergreen forest instead of pale grey stone!)
	float ridge_boost = smoothstep(ridge_rock_start_y, ridge_rock_start_y + 95.0, wp.y)
		* smoothstep(0.54, 0.84, n_macro) * 0.095;
	float coast_bluff = (1.0 - smoothstep(sea_level + 1.0, sea_level + 14.0, wp.y)) * (1.0 - raw_beach) * 0.025;
	float eff_slope = slope + (n_macro - 0.5) * 0.065 + (n_grove - 0.5) * 0.045 + ridge_boost + coast_bluff;
	float cliff_mask = smoothstep(cliff_start_slope, cliff_full_slope, eff_slope) * (1.0 - raw_beach * 0.88);
	cliff_mask = exposed_rock(slope, cliff_mask, n_macro, n_grove, n_crown);

	vec3 tw = pow(abs(wn), vec3(4.0));
	tw /= max(tw.x + tw.y + tw.z, 0.0001);

	vec2 r_uv_x = wp.zy * tile_rock;
	vec2 r_uv_z = wp.xy * tile_rock;
	vec2 r_uv_y = wp.xz * (tile_rock * 0.85);
	vec2 rx_dx = dFdx(r_uv_x); vec2 rx_dy = dFdy(r_uv_x);
	vec2 rz_dx = dFdx(r_uv_z); vec2 rz_dy = dFdy(r_uv_z);
	vec2 ry_dx = dFdx(r_uv_y); vec2 ry_dy = dFdy(r_uv_y);

	float rock_h = 0.5;
	float rock_rough = 0.86;
	vec3 rock_col = vec3(0.13, 0.115, 0.10);

	if (cliff_mask > 0.01) {
		if (mobile_low_cost && use_tex_rock) {
			vec3 tx = textureGrad(tex_rock, r_uv_x, rx_dx, rx_dy).rgb;
			vec3 tz = textureGrad(tex_rock, r_uv_z, rz_dx, rz_dy).rgb;
			vec3 ty = textureGrad(tex_rock, r_uv_y, ry_dx, ry_dy).rgb;
			rock_col = (tx * tw.x + ty * tw.y + tz * tw.z) * rock_tint * mix(0.82, 1.16, n_grove);
			rock_h = dot(rock_col, vec3(0.333));
		} else {
			float hx = 0.5; float hz = 0.5; float hy = 0.5;
			vec3 rx = eval_granite_plane(wp.zy, hx);
			vec3 rz = eval_granite_plane(wp.xy, hz);
			vec3 ry = eval_granite_plane(wp.xz, hy);
			vec3 proc_rock = rx * tw.x + ry * tw.y + rz * tw.z;
			rock_h = hx * tw.x + hy * tw.y + hz * tw.z;

			if (use_tex_rock) {
				vec3 tx = textureGrad(tex_rock, r_uv_x, rx_dx, rx_dy).rgb;
				vec3 tz = textureGrad(tex_rock, r_uv_z, rz_dx, rz_dy).rgb;
				vec3 ty = textureGrad(tex_rock, r_uv_y, ry_dx, ry_dy).rgb;
				vec3 tex_tri = (tx * tw.x + ty * tw.y + tz * tw.z) * rock_tint;
				rock_col = mix(tex_tri, proc_rock, rock_tint_strength);
				rock_h = mix(dot(tex_tri, vec3(0.333)), rock_h, 0.5);
			} else {
				rock_col = proc_rock;
			}
		}

		// Lush subtropical moss/scrub creeping onto upper cliff ledges & cracks
		float moss_ledge = smoothstep(0.62, 0.84, n_y) * smoothstep(0.32, 0.72, n_grove) * (1.0 - coast_bluff * 6.0);
		vec3 moss_col = mix(vec3(0.025, 0.062, 0.019), vec3(0.062, 0.102, 0.028), n_crown);
		rock_col = mix(rock_col, moss_col, moss_ledge * 0.82);

		// Crisp contact crevice darkening right where forest edge meets bare rock
		float rim_ao = smoothstep(0.0, 0.35, cliff_mask) * (1.0 - smoothstep(0.35, 0.80, cliff_mask));
		col *= 1.0 - rim_ao * 0.28;
		rock_rough = mix(0.92, 0.76, smoothstep(0.42, 0.88, rock_h));
	}

	col = mix(col, rock_col, cliff_mask);

	// 4. Wet tidal shoreline transition around sea_level
	float wet_top = mix(sea_level + 0.80, sea_level + 1.95, raw_beach) + (n_macro - 0.5) * 0.48;
	float wet_mask = 1.0 - smoothstep(sea_level - 0.15, wet_top, wp.y);
	float deep_wet = 1.0 - smoothstep(sea_level - 0.20, sea_level + 0.50 + n_grove * 0.20, wp.y);
	wet_mask *= mix(smoothstep(0.03, 0.16, slope + 0.02), 1.0, max(raw_beach, deep_wet));
	col *= mix(1.0, 0.46, clamp(wet_mask * 0.72 + deep_wet * 0.42, 0.0, 0.84));

	// 5. Macro cavity / valley depth & gentle high-peak aerial lift
	float ridge_t = clamp(wp.y / 220.0, 0.0, 1.0);
	float valley_ao = mix(0.80, 1.06, smoothstep(0.08, 0.86, aspect * 0.48 + n_macro * 0.52));
	col *= mix(1.0, valley_ao, smoothstep(8.0, 52.0, wp.y));
	vec3 peak_haze = vec3(0.075, 0.128, 0.105);
	col = mix(col, mix(col, peak_haze, 0.28), ridge_t * 0.36);

	// 6. Distance-faded analytical normal relief (velvety tree crowns + crisp fractured rock!)
	if (normal_detail_strength > 0.001 && (!mobile_low_cost || cam_dist < 220.0)) {
		vec3 n_pert = vec3(0.0);
		if (cliff_mask > 0.04 && rock_detail_fade > 0.005) {
			vec3 g_x = vnoise_d(wp.zy * 0.32);
			vec3 g_z = vnoise_d(wp.xy * 0.32);
			vec3 g_x2 = vnoise_d(wp.zy * 0.85 + vec2(4.2, 1.7));
			vec3 g_z2 = vnoise_d(wp.xy * 0.85 + vec2(1.9, 6.3));
			vec3 r_pert = vec3(
				(g_z.y + g_z2.y * 0.55) * tw.z,
				(g_x.z * tw.x + g_z.z * tw.z) * 0.85,
				(g_x.y + g_x2.y * 0.55) * tw.x
			);
			n_pert += r_pert * (0.22 * cliff_mask * rock_detail_fade);
		}
		if (forest_mask > 0.05 && cliff_mask < 0.95 && canopy_detail_fade > 0.005) {
			// Two-scale analytical crown bumps give sunlit hills lush velvety forest texture!
			vec3 cg = vnoise_d(xz * 0.088 + vec2(2.3, 5.1));
			vec3 cf = vnoise_d(ROT_37 * xz * 0.24 + vec2(7.7, 1.4));
			vec2 cf_w = transpose(ROT_37) * cf.yz;
			vec2 c_grad = cg.yz * 0.56 + cf_w * 0.44;
			n_pert += vec3(c_grad.x, 0.0, c_grad.y) * (0.31 * forest_mask * (1.0 - cliff_mask) * canopy_detail_fade);
		}
		vec3 wn_detail = normalize(wn + n_pert * normal_detail_strength);
		if (wn_detail.y > 0.12) {
			NORMAL = normalize((VIEW_MATRIX * vec4(wn_detail, 0.0)).xyz);
		}
	}

	// 7. Roughness & dielectric specular modulation
	float rough_veg = mix(0.95, mix(0.90, 0.98, n_leaf), forest_mask);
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
