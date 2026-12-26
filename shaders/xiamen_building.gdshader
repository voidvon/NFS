shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mask_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform bool use_mask = false;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float base_roughness : hint_range(0.0, 1.0) = 0.78;
uniform float glass_roughness : hint_range(0.0, 1.0) = 0.14;
uniform float base_metallic : hint_range(0.0, 1.0) = 0.05;
uniform float glass_metallic : hint_range(0.0, 1.0) = 0.62;
uniform float base_specular : hint_range(0.0, 1.0) = 0.28;
uniform float glass_specular : hint_range(0.0, 1.0) = 0.82;
uniform float ao_strength : hint_range(0.0, 1.0) = 1.0;
uniform float mask_strength : hint_range(0.0, 1.0) = 1.0;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform float night_window_emit : hint_range(0.0, 3.0) = 0.0;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.5);
	return fract(p.x * p.y);
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec3 tex_col = texture(albedo_tex, uv).rgb;
	float g = use_mask ? (texture(mask_tex, uv).r * mask_strength) : 0.0;

	// COLOR.rgb carries per-building linear hue/value tint; COLOR.a carries baked vertical AO.
	float ao = mix(1.0, clamp(COLOR.a, 0.45, 1.0), ao_strength);
	ALBEDO = tex_col * tint_color.rgb * COLOR.rgb * ao;
	ROUGHNESS = mix(base_roughness, glass_roughness, g);
	METALLIC = mix(base_metallic, glass_metallic, g);
	SPECULAR = mix(base_specular, glass_specular, g);

	// Asphalt 8-style emissive night city windows (zero extra real-time lights, WebGL 2 safe).
	if (night_factor > 0.005 && night_window_emit > 0.005) {
		float bldg_seed = dot(floor(COLOR.rgb * 29.0), vec3(13.7, 27.3, 41.1));
		vec2 cell_uv = use_mask ? (uv * vec2(10.0, 18.0)) : (uv * vec2(14.0, 24.0));
		vec2 cell_id = floor(cell_uv);
		vec2 cell_f = fract(cell_uv);

		float win_mask = g;
		if (!use_mask) {
			float gx = smoothstep(0.18, 0.28, cell_f.x) * (1.0 - smoothstep(0.72, 0.82, cell_f.x));
			float gy = smoothstep(0.24, 0.34, cell_f.y) * (1.0 - smoothstep(0.68, 0.78, cell_f.y));
			float dark_glass = 1.0 - smoothstep(0.38, 0.78, dot(tex_col, vec3(0.3, 0.59, 0.11)));
			win_mask = gx * gy * mix(0.25, 1.0, dark_glass);
		} else {
			win_mask = smoothstep(0.24, 0.62, g);
		}

		float h_room = hash21(cell_id + vec2(bldg_seed, bldg_seed * 0.37));
		float h_floor = hash21(vec2(cell_id.y, bldg_seed * 1.13));
		float lit_prob = mix(0.18, 0.42, h_floor);
		float is_lit = step(1.0 - lit_prob, h_room);
		float h_hue = hash21(cell_id * 1.7 + vec2(7.3, bldg_seed));

		vec3 warm_amber = vec3(1.0, 0.74, 0.38);
		vec3 warm_ivory = vec3(1.0, 0.88, 0.68);
		vec3 cool_office = vec3(0.58, 0.80, 1.0);
		vec3 win_col = mix(warm_amber, warm_ivory, smoothstep(0.15, 0.72, h_hue));
		win_col = mix(win_col, cool_office, smoothstep(0.76, 0.92, h_hue));
		float intensity = (0.42 + 0.55 * fract(h_room * 19.7)) * night_window_emit * night_factor;
		EMISSION = win_col * win_mask * is_lit * intensity * mix(0.65, 1.0, ao);
	}
}
