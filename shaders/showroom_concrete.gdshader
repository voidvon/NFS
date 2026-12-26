shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// WebGL2 / gl_compatibility & Mobile safe procedural architectural concrete shader.
uniform vec3 base_color : source_color = vec3(0.54, 0.53, 0.50);
uniform vec3 dark_tint : source_color = vec3(0.36, 0.35, 0.33);
uniform float base_roughness : hint_range(0.05, 1.0) = 0.78;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.02;
uniform float panel_width = 2.4;
uniform float panel_height = 1.6;
uniform float seam_strength : hint_range(0.0, 1.0) = 0.45;
uniform float tie_hole_strength : hint_range(0.0, 1.0) = 0.55;
uniform float is_floor : hint_range(0.0, 1.0) = 0.0;
uniform float noise_scale = 1.0;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	mat2 rot = mat2(vec2(0.8, 0.6), vec2(-0.6, 0.8));
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = rot * p * 2.05 + vec2(17.1, 31.7);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	// Triplanar-like world coordinate projection for seamless architectural slabs
	vec3 an = abs(v_world_nrm);
	vec2 coord;
	if (an.y > an.x && an.y > an.z) {
		coord = v_world_pos.xz;
	} else if (an.x > an.z) {
		coord = vec2(v_world_pos.z, v_world_pos.y);
	} else {
		coord = vec2(v_world_pos.x, v_world_pos.y);
	}

	// Multi-scale concrete mottling and fine aggregate grain
	float large_mottle = fbm(coord * 0.28 * noise_scale);
	float mid_grain = fbm(coord * 1.45 * noise_scale);
	float fine_speck = vnoise(coord * 16.0 * noise_scale);

	// Subtle per-panel tone shift (formwork pour variation)
	vec2 cell_id = floor(vec2(coord.x / max(panel_width, 0.1), coord.y / max(panel_height, 0.1)));
	float panel_var = (hash21(cell_id) - 0.5) * 0.085;

	// Formwork seams
	vec2 cell_uv = fract(vec2(coord.x / max(panel_width, 0.1), coord.y / max(panel_height, 0.1)));
	float dx = min(cell_uv.x, 1.0 - cell_uv.x) * panel_width;
	float dy = min(cell_uv.y, 1.0 - cell_uv.y) * panel_height;
	float seam_w = is_floor > 0.5 ? 0.014 : 0.018;
	float seam_x = 1.0 - smoothstep(0.0, seam_w, dx);
	float seam_y = 1.0 - smoothstep(0.0, seam_w, dy);
	float seam = max(seam_x, seam_y) * seam_strength;

	// Architectural formwork tie-rod holes (2x2 per concrete panel on walls)
	float tie_hole = 0.0;
	if (tie_hole_strength > 0.01 && is_floor < 0.5 && an.y < 0.7) {
		vec2 p_local = vec2(cell_uv.x * panel_width, cell_uv.y * panel_height);
		vec2 h1 = vec2(panel_width * 0.22, panel_height * 0.25);
		vec2 h2 = vec2(panel_width * 0.78, panel_height * 0.25);
		vec2 h3 = vec2(panel_width * 0.22, panel_height * 0.75);
		vec2 h4 = vec2(panel_width * 0.78, panel_height * 0.75);
		float d = min(
			min(length(p_local - h1), length(p_local - h2)),
			min(length(p_local - h3), length(p_local - h4))
		);
		float hole_core = 1.0 - smoothstep(0.022, 0.036, d);
		float hole_halo = (1.0 - smoothstep(0.036, 0.075, d)) * 0.25;
		tie_hole = (hole_core * 0.85 + hole_halo) * tie_hole_strength;
	}

	// Floor polished subtle streaks & sheen variation
	float floor_sheen = 0.0;
	if (is_floor > 0.5) {
		float streak = fbm(vec2(coord.x * 0.55, coord.y * 0.18));
		float radial = exp(-dot(v_world_pos.xz, v_world_pos.xz) * 0.035);
		floor_sheen = (streak - 0.45) * 0.22 + radial * 0.10;
	}

	// Combine albedo
	float tone = clamp(0.42 + large_mottle * 0.46 + (mid_grain - 0.5) * 0.22 + (fine_speck - 0.5) * 0.07 + panel_var, 0.0, 1.0);
	vec3 col = mix(dark_tint, base_color, tone);
	col *= 1.0 - seam * 0.46;
	col *= 1.0 - tie_hole * 0.52;

	// Subtle ambient occlusion near floor-wall junction
	if (is_floor < 0.5 && an.y < 0.7) {
		float base_ao = smoothstep(0.0, 0.65, v_world_pos.y);
		col *= mix(0.76, 1.0, base_ao);
	}

	ALBEDO = col;
	METALLIC = metallic_val;
	float r = base_roughness + (mid_grain - 0.5) * 0.18 + (large_mottle - 0.5) * 0.14 - floor_sheen + seam * 0.22;
	ROUGHNESS = clamp(r, 0.16, 0.96);
	SPECULAR = is_floor > 0.5 ? 0.58 : 0.36;
}
