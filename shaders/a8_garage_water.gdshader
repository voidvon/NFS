shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// WebGL2 / gl_compatibility & Mobile safe moody rippling indoor water shader for Asphalt 8 Garage 2021.
uniform sampler2D water_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec3 deep_color : source_color = vec3(0.035, 0.075, 0.105);
uniform vec3 shallow_edge_color : source_color = vec3(0.32, 0.62, 0.74);
uniform vec3 sky_reflect_color : source_color = vec3(0.18, 0.34, 0.44);
uniform float ripple_speed = 0.22;
uniform float ripple_strength : hint_range(0.0, 0.35) = 0.095;
uniform float edge_glow_strength : hint_range(0.0, 2.0) = 0.72;
uniform float alpha_val : hint_range(0.2, 1.0) = 0.92;

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 wtex = texture(water_tex, UV);
	// Bright border pixels in gar_2021_water_dfa mark the illuminated cyan/ice water edge
	float edge_mask = smoothstep(0.26, 0.82, max(wtex.r, max(wtex.g, wtex.b)));

	// Dual organic wave interference for dark shimmering reflections (matches A8 screenshot ripples)
	float t = TIME * ripple_speed;
	vec2 p = v_world_pos.xz;
	float w1 = sin(p.x * 1.45 + p.y * 0.65 + t * 2.1) * cos(p.y * 1.85 - p.x * 0.45 - t * 1.5);
	float w2 = sin(p.x * 3.10 - p.y * 2.40 - t * 2.9) * 0.5 + cos(p.y * 4.20 + p.x * 1.70 + t * 2.2) * 0.5;
	float w3 = sin(p.y * 6.80 + p.x * 2.20 - t * 3.6) * 0.3;
	float wave = w1 * 0.55 + w2 * 0.32 + w3 * 0.13;

	float dx = cos(p.x * 1.45 + p.y * 0.65 + t * 2.1) * 0.55 + cos(p.x * 3.10 - p.y * 2.40 - t * 2.9) * 0.35;
	float dz = sin(p.y * 1.85 - p.x * 0.45 - t * 1.5) * 0.55 + sin(p.y * 4.20 + p.x * 1.70 + t * 2.2) * 0.35;
	vec3 n_world = normalize(vec3(dx * ripple_strength, 1.0, dz * ripple_strength));
	vec3 n_view = normalize((VIEW_MATRIX * vec4(n_world, 0.0)).xyz);
	NORMAL = normalize(mix(NORMAL, n_view, 0.68));

	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 3.0);

	// Subtle dark banded reflections + glowing icy-cyan edge shimmer
	float shimmer = smoothstep(-0.25, 0.85, wave);
	vec3 col = mix(deep_color, shallow_edge_color * 0.62, edge_mask);
	col = mix(col, sky_reflect_color * (0.65 + 0.55 * shimmer), fresnel * 0.68);

	ALBEDO = col * 0.55;
	EMISSION = shallow_edge_color * (edge_mask * edge_glow_strength * (0.72 + 0.28 * shimmer))
		+ sky_reflect_color * (fresnel * (0.24 + 0.22 * shimmer));
	METALLIC = 0.28;
	ROUGHNESS = clamp(0.06 + (1.0 - shimmer) * 0.08, 0.04, 0.20);
	SPECULAR = 0.92;
	ALPHA = alpha_val;
}
