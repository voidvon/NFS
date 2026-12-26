shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

// Photorealistic Low-E glass curtain-wall shader for Xiamen Shimao Straits Towers.
// WebGL 2 (gl_compatibility) & Mobile safe: samples high-res baked architectural textures
// and synthesizes physically believable coastal sky/sea/cloud reflections + per-pane glass
// waviness + warm interior window depth so the towers look like deep glossy real glass.

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D pbr_tex : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 sun_dir_world = vec3(0.42, 0.62, 0.66);
uniform vec3 sky_zenith_color : source_color = vec3(0.11, 0.30, 0.52);
uniform vec3 sky_horizon_color : source_color = vec3(0.68, 0.78, 0.86);
uniform vec3 sea_reflect_color : source_color = vec3(0.06, 0.17, 0.25);
uniform vec3 sun_glint_color : source_color = vec3(1.0, 0.90, 0.72);
uniform float reflection_strength : hint_range(0.0, 1.0) = 0.58;
uniform float interior_emit_strength : hint_range(0.0, 4.0) = 0.85;
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world_pos;
varying vec3 v_world_normal;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// Lightweight smooth coastal cloud pattern for realistic reflections on curved glass
float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.5);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

vec3 sample_coastal_env(vec3 refl_dir) {
	float ry = clamp(refl_dir.y, -1.0, 1.0);
	// Sea reflection below horizon, warm misty coastal horizon, deep azure sky above
	vec3 upper = mix(sky_horizon_color, sky_zenith_color, pow(clamp(ry, 0.0, 1.0), 0.58));
	vec3 lower = mix(sky_horizon_color * 0.72, sea_reflect_color, pow(clamp(-ry, 0.0, 1.0), 0.45));
	vec3 env_col = ry >= 0.0 ? upper : lower;

	// Soft sunlit coastal cloud bands reflected across the curved glass sail
	if (ry > 0.02) {
		vec2 sky_uv = refl_dir.xz / (ry + 0.28) * 1.45;
		float cl = value_noise(sky_uv) * 0.65 + value_noise(sky_uv * 2.3 + vec2(3.1, 1.7)) * 0.35;
		float cloud_mask = smoothstep(0.54, 0.80, cl) * smoothstep(0.02, 0.22, ry);
		vec3 cloud_col = mix(vec3(0.92, 0.94, 0.97), vec3(0.18, 0.25, 0.36), night_factor);
		env_col = mix(env_col, cloud_col, cloud_mask * mix(0.42, 0.22, night_factor));
	}

	// Crisp coastal sun specular highlight sweeping along the curved sail belly
	vec3 l_dir = normalize(sun_dir_world);
	float sun_dot = max(dot(refl_dir, l_dir), 0.0);
	env_col += sun_glint_color * pow(sun_dot, 36.0) * 0.85;
	env_col += sun_glint_color * pow(sun_dot, 6.0) * 0.14;
	return env_col;
}

void fragment() {
	// UV.x wraps seamlessly across 32-bay texture; UV.y = 0 at base, 1 at apex -> flip for PNG top-down
	vec2 tex_uv = vec2(UV.x, 1.0 - clamp(UV.y, 0.001, 0.999));
	vec3 base_tex = texture(albedo_tex, tex_uv).rgb;
	vec3 pbr = texture(pbr_tex, tex_uv).rgb;

	float glass_mask = pbr.r;
	float pane_tilt = (pbr.g - 0.5) * 0.16;  // Subtle per-pane glass waviness
	float emit_mask = pbr.b;
	float t = clamp(UV.y, 0.0, 1.0);
	float crown_mask = smoothstep(0.862, 0.878, t);
	float ao = clamp(COLOR.a, 0.72, 1.0);

	// World-space view & slightly pane-perturbed reflection vector
	vec3 world_view = normalize(CAMERA_POSITION_WORLD - v_world_pos);
	vec3 wn = normalize(v_world_normal + vec3(pane_tilt, pane_tilt * 0.5, -pane_tilt));
	vec3 refl_dir = reflect(-world_view, wn);
	float ndv = clamp(dot(wn, world_view), 0.0, 1.0);

	// Realistic Low-E glass Schlick Fresnel: deep transparent sapphire straight-on,
	// glossy coastal sky mirror at curved grazing angles (never chalky flat white!)
	float fresnel = 0.12 + 0.82 * pow(1.0 - ndv, 3.2);
	vec3 env_refl = sample_coastal_env(refl_dir);

	// Tint reflected environment with subtle sapphire-teal Low-E glass coating
	vec3 glass_refl_tint = mix(vec3(0.42, 0.68, 0.84), vec3(0.68, 0.84, 0.96), crown_mask);
	vec3 coated_refl = env_refl * glass_refl_tint;

	float refl_blend = glass_mask * fresnel * reflection_strength * mix(1.0, 1.18, crown_mask);
	// Suppress reflection slightly over brightly lit interior windows so rooms stay crisp
	refl_blend *= (1.0 - emit_mask * 0.45);

	vec3 lit_albedo = mix(base_tex, coated_refl, clamp(refl_blend, 0.0, 0.78));
	// Crown open lattice panes catch luminous sky backdrop while dark titanium mullions stay crisp
	lit_albedo = mix(
		lit_albedo,
		mix(base_tex * 0.82, env_refl * vec3(0.76, 0.88, 0.98), 0.56),
		crown_mask * glass_mask * 0.65
	);

	// Keep direct PBR metallic moderate so Godot's bright skybox never washes glass out to white
	ALBEDO = lit_albedo * ao;
	ROUGHNESS = mix(0.36, 0.09, glass_mask);
	METALLIC = mix(0.45, 0.24, glass_mask);
	SPECULAR = mix(0.52, 0.92, glass_mask);

	// Subtle warm/cool interior room glow + open crown illumination + Xiamen night facade accent
	vec3 win_emit = base_tex * emit_mask * interior_emit_strength;
	vec3 crown_emit = env_refl * vec3(0.30, 0.44, 0.56) * crown_mask * glass_mask * mix(0.24, 0.14, night_factor);
	// Iconic Xiamen Twin Towers night architectural shimmer (restrained sapphire-cyan & gold crown rim)
	vec3 night_accent = vec3(0.0);
	if (night_factor > 0.005) {
		float wave = 0.5 + 0.5 * sin(t * 14.0 - TIME * 1.15 + v_world_pos.z * 0.02);
		float band = smoothstep(0.12, 0.86, t) * (1.0 - crown_mask);
		vec3 led_col = mix(vec3(0.10, 0.42, 0.86), vec3(0.18, 0.68, 0.96), wave);
		// Fine vertical LED curtain-wall rib shimmer + luminous steel lattice crown edge
		night_accent += led_col * (1.0 - glass_mask) * band * 0.22;
		night_accent += vec3(0.14, 0.46, 0.88) * crown_mask * (1.0 - glass_mask) * 0.42;
		night_accent *= night_factor;
	}
	EMISSION = win_emit + crown_emit + night_accent;
}
