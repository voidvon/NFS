shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

// Existing uniforms kept 100% compatible with xiamen_world_manager.gd
uniform vec3 shallow_color : source_color = vec3(0.065, 0.44, 0.48);
uniform vec3 deep_color : source_color = vec3(0.018, 0.12, 0.28);
uniform vec3 sun_tint : source_color = vec3(1.0, 0.96, 0.88);
uniform float wave_scale = 0.018;
uniform float wave_speed = 0.45;
uniform float island_radius = 3400.0;

uniform bool use_ocean_mask = false;
uniform sampler2D ocean_mask : filter_linear, repeat_disable;
uniform vec4 mask_bounds = vec4(-3800.0, -4500.0, 4300.0, 4400.0); // min_x, min_z, max_x, max_z

// Additional subtropical Taiwan Strait tuning uniforms (defaults work standalone)
uniform vec3 mid_color : source_color = vec3(0.028, 0.23, 0.42);
uniform vec3 horizon_color : source_color = vec3(0.72, 0.86, 0.96);
uniform vec3 foam_color : source_color = vec3(0.86, 0.94, 0.96);
uniform float foam_strength : hint_range(0.0, 1.5) = 0.72;
uniform vec3 sun_dir = vec3(0.55, 0.42, -0.72);
uniform float ocean_edge_radius = 8400.0;
uniform bool mobile_low_cost = false;

varying vec3 world_pos;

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
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

// Analytical 2D value noise + exact spatial gradient vec3(value, d/dx, d/dy)
// Multi-octave counter-drifting isotropic wave noise completely eliminates sine-wave stripes & moire!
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

float sample_mask_clamped(vec2 uv) {
	return texture(ocean_mask, clamp(uv, vec2(0.0), vec2(1.0))).r;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 inv_span = 1.0 / max(mask_bounds.zw - mask_bounds.xy, vec2(1.0));
	vec2 uv_m = (world_pos.xz - mask_bounds.xy) * inv_span;
	bool in_mask = (uv_m.x >= 0.0 && uv_m.x <= 1.0 && uv_m.y >= 0.0 && uv_m.y <= 1.0);

	// Discard ocean inside dry Xiamen Island interior so deep urban underpasses stay dry
	if (use_ocean_mask && in_mask) {
		float dry = texture(ocean_mask, uv_m).r;
		if (dry > 0.5) {
			discard;
		}
	}

	vec3 to_cam = CAMERA_POSITION_WORLD - world_pos;
	float cam_dist = length(to_cam);
	vec3 view_dir = to_cam / max(cam_dist, 0.001);
	float view_elev = clamp(abs(view_dir.y), 0.0, 1.0);

	// Smooth distance + gentle grazing-angle anti-aliasing (keeps organic ripples alive close/mid, silky calm far!)
	float fade_swell = (1.0 - smoothstep(1400.0, 5200.0, cam_dist)) * smoothstep(0.015, 0.14, view_elev);
	float fade_med = (1.0 - smoothstep(320.0, 1650.0, cam_dist)) * smoothstep(0.02, 0.16, view_elev);
	float fade_fine = (1.0 - smoothstep(70.0, 520.0, cam_dist)) * smoothstep(0.03, 0.22, view_elev);
	float dist_far = smoothstep(850.0, 5400.0, cam_dist);

	vec2 p = world_pos.xz * wave_scale;
	float t = TIME * wave_speed;
	vec2 grad = vec2(0.0);
	float h = 0.5;

	// Layer 1: Broad patchy counter-drifting swells (~115m & ~65m cells — ZERO parallel striping!)
	if (fade_swell > 0.002) {
		vec3 s1 = vnoise_d(p * 0.58 + vec2(t * 0.22, -t * 0.15));
		vec3 s2 = vnoise_d(ROT_37 * (p * 1.05) + vec2(-t * 0.28, t * 0.19));
		vec2 g2 = transpose(ROT_37) * s2.yz;
		grad += (s1.yz * 0.026 + g2 * 0.022) * fade_swell;
		h = mix(0.5, s1.x * 0.55 + s2.x * 0.45, fade_swell);
	}
	// Layer 2: Medium choppy cross-wind wavelets (~28m & ~17m cells)
	if (fade_med > 0.002) {
		vec3 m1 = vnoise_d(ROT_M23 * (p * 2.15) + vec2(t * 0.52, t * 0.34));
		vec3 m2 = vnoise_d(ROT_37 * (p * 3.45) + vec2(-t * 0.46, -t * 0.62));
		vec2 gm1 = transpose(ROT_M23) * m1.yz;
		vec2 gm2 = transpose(ROT_37) * m2.yz;
		grad += (gm1 * 0.036 + gm2 * 0.030) * fade_med;
		h += ((m1.x + m2.x) * 0.5 - 0.5) * 0.32 * fade_med;
	}
	// Layer 3: Fine nearshore capillary ripples (~7m cells)
	if (!mobile_low_cost && fade_fine > 0.002) {
		vec3 f1 = vnoise_d(ROT_37 * (p * 7.8) + vec2(t * 1.10, -t * 0.82));
		vec2 gf1 = transpose(ROT_37) * f1.yz;
		grad += gf1 * (0.040 * fade_fine);
	}

	vec3 wn = normalize(vec3(-grad.x, 1.0, -grad.y));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	// Real coastline proximity & shallow emerald shelf from ocean_mask (hugs beaches & Wuyuan Bay!)
	float shore_foam_band = 0.0;
	float shallow_mask = 0.0;
	if (use_ocean_mask && uv_m.x >= -0.10 && uv_m.x <= 1.10 && uv_m.y >= -0.10 && uv_m.y <= 1.10) {
		float r1 = 0.0;
		float r2 = 0.0;
		float r3 = 0.0;
		if (mobile_low_cost) {
			vec2 d1 = vec2(26.0) * inv_span;
			vec2 d2 = vec2(120.0) * inv_span;
			r1 = 0.5 * (
				sample_mask_clamped(uv_m + vec2(d1.x, d1.y)) +
				sample_mask_clamped(uv_m - vec2(d1.x, d1.y))
			);
			r2 = 0.5 * (
				sample_mask_clamped(uv_m + vec2(d2.x, -d2.y)) +
				sample_mask_clamped(uv_m + vec2(-d2.x, d2.y))
			);
			r3 = r2;
		} else {
			// Ring 1 (~22 m) smooth+max blend softens mask pixel corners into curved surf
			vec2 d1 = vec2(22.0) * inv_span;
			float m1_a = sample_mask_clamped(uv_m + vec2(d1.x, 0.0));
			float m1_b = sample_mask_clamped(uv_m - vec2(d1.x, 0.0));
			float m1_c = sample_mask_clamped(uv_m + vec2(0.0, d1.y));
			float m1_d = sample_mask_clamped(uv_m - vec2(0.0, d1.y));
			float r1_max = max(max(m1_a, m1_b), max(m1_c, m1_d));
			float r1_avg = 0.25 * (m1_a + m1_b + m1_c + m1_d);
			r1 = mix(r1_avg, r1_max, 0.45);
			// Ring 2 (~95 m) smooth emerald nearshore transition
			vec2 d2 = vec2(95.0) * inv_span;
			r2 = 0.25 * (
				sample_mask_clamped(uv_m + vec2(d2.x, d2.y)) +
				sample_mask_clamped(uv_m + vec2(-d2.x, d2.y)) +
				sample_mask_clamped(uv_m + vec2(d2.x, -d2.y)) +
				sample_mask_clamped(uv_m + vec2(-d2.x, -d2.y))
			);
			// Ring 3 (~260 m) gentle turquoise coastal shelf out toward strait
			vec2 d3 = vec2(260.0) * inv_span;
			r3 = 0.25 * (
				sample_mask_clamped(uv_m + vec2(d3.x, 0.0)) +
				sample_mask_clamped(uv_m - vec2(d3.x, 0.0)) +
				sample_mask_clamped(uv_m + vec2(0.0, d3.y)) +
				sample_mask_clamped(uv_m - vec2(0.0, d3.y))
			);
		}

		float n_shelf = vnoise(world_pos.xz * 0.025 + vec2(t * 0.08, -t * 0.06));
		float shelf = clamp(r1 * 0.32 + r2 * 0.58 + r3 * 0.78, 0.0, 1.0);
		shallow_mask = smoothstep(0.04, 0.76, shelf + (n_shelf - 0.5) * 0.08);

		// Delicate lacy whitewater hugging ONLY the shoreline (no giant floating white blotches offshore!)
		float foam_dist_fade = 1.0 - smoothstep(550.0, 1900.0, cam_dist);
		float n_lace = vnoise(world_pos.xz * 0.085 + vec2(t * 0.22, -t * 0.16));
		float n_lace2 = mobile_low_cost ? n_lace : vnoise(ROT_37 * world_pos.xz * 0.21 + vec2(-t * 0.30, t * 0.25));
		float lacy = smoothstep(0.32, 0.78, n_lace * 0.6 + n_lace2 * 0.4);
		float tight_shore = smoothstep(0.26, 0.85, r1);
		float surf_line = smoothstep(0.55, 0.88, r1 * 0.75 + r2 * 0.55)
			* smoothstep(0.70, 0.96, 0.5 + 0.5 * sin(shelf * 30.0 - t * 2.2 + n_lace * 4.5));
		shore_foam_band = clamp((tight_shore * 0.78 + surf_line * 0.42) * lacy * foam_strength * foam_dist_fade, 0.0, 0.72);
	} else if (!use_ocean_mask) {
		float dist_ratio = clamp(length(world_pos.xz) / island_radius, 0.0, 1.4);
		shallow_mask = 1.0 - smoothstep(0.65, 1.25, dist_ratio);
	}

	// Subtropical depth color ramp: emerald-jade shallows -> cerulean mid -> deep sapphire strait
	float mid_blend = 1.0 - smoothstep(island_radius * 0.70, island_radius * 2.20, length(world_pos.xz));
	vec3 water_col = mix(deep_color, mid_color, clamp(mid_blend * 0.75 + shallow_mask * 0.48, 0.0, 1.0));
	water_col = mix(water_col, shallow_color, shallow_mask * 0.84);

	// Subtle jade subsurface lift on sunlit swell crests near the island
	vec3 sun_n = normalize(sun_dir);
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float sss = clamp((h - 0.35) * 2.2, 0.0, 1.0) * (0.28 + 0.72 * pow(max(dot(-view_dir, sun_n), 0.0), 3.0));
	water_col += vec3(0.014, 0.072, 0.062) * sss * (1.0 - dist_far) * (0.35 + 0.65 * shallow_mask);

	// Restrained Schlick Fresnel prevents broad washed-out white reflections
	float fresnel = pow(1.0 - ndv, 4.8);
	fresnel = clamp(fresnel * 0.76, 0.0, 0.50) * (1.0 - dist_far * 0.48);
	water_col = mix(water_col, mix(mid_color * 1.35, horizon_color * 0.72, 0.48), fresnel * 0.56);

	// Soft frothy coastal whitewater
	water_col = mix(water_col, foam_color, shore_foam_band);

	// Crisp, delicate sun sparkle ONLY in organic choppy water (no wide blinding blinds!)
	vec3 refl_w = reflect(-view_dir, wn);
	float sun_spec = pow(max(dot(refl_w, sun_n), 0.0), 190.0);
	float glint_fade = (1.0 - smoothstep(650.0, 3200.0, cam_dist)) * (1.0 - shore_foam_band * 0.75);
	water_col += sun_tint * sun_spec * 0.58 * glint_fade;

	// Seamless ocean-edge dissolve into xiamen_sky.gdshader lower hemisphere
	// (blends lit ALBEDO out and matches exact unlit sky bounce via EMISSION so the 18x18 km plane border vanishes!)
	float edge_dist = length(world_pos.xz - vec2(300.0, 0.0));
	float edge_fade = smoothstep(ocean_edge_radius * 0.54, ocean_edge_radius * 0.99, edge_dist);
	float horiz_mist = smoothstep(0.0, 0.075, 0.075 - view_elev) * smoothstep(1600.0, 4600.0, cam_dist);
	float sky_dissolve = clamp(max(edge_fade, horiz_mist * 0.72), 0.0, 1.0);
	// Match xiamen_sky.gdshader linear colors: horizon_tint*0.9 (~0.485,0.691,0.860) -> ocean_bounce (~0.022,0.179,0.420)
	vec3 sky_lower = mix(vec3(0.485, 0.691, 0.860), vec3(0.022, 0.179, 0.420), clamp(view_elev * 4.5, 0.0, 1.0));

	// Toksvig-like roughness broadening with distance kills distant shimmering & glare bands
	float rough = mix(0.20, 0.12, fresnel * (1.0 - dist_far));
	rough = mix(rough, 0.48, dist_far);
	rough = mix(rough, 0.80, shore_foam_band * 0.75);
	rough = mix(rough, 1.0, sky_dissolve);

	ALBEDO = max(water_col, vec3(0.0)) * (1.0 - sky_dissolve);
	EMISSION = sky_lower * sky_dissolve;
	ROUGHNESS = rough;
	METALLIC = 0.02 * (1.0 - sky_dissolve);
	SPECULAR = mix(0.34, 0.08, dist_far) * (1.0 - sky_dissolve) * (1.0 - shore_foam_band * 0.55);
}
