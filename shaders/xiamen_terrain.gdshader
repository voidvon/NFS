shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform sampler2D tex_coastal : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_hill : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_park : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tex_sand : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

uniform float tile_coastal = 0.032;
uniform float tile_hill = 0.020;
uniform float tile_park = 0.038;
uniform float tile_sand = 0.040;

varying vec3 v_world_pos;
varying vec3 v_world_nrm;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 xz = v_world_pos.xz;
	vec3 c_coastal = texture(tex_coastal, xz * tile_coastal).rgb * vec3(0.92, 0.98, 0.88);
	vec3 c_hill = texture(tex_hill, xz * tile_hill).rgb * vec3(0.84, 0.95, 0.78);
	vec3 c_park = texture(tex_park, xz * tile_park).rgb * vec3(0.90, 0.98, 0.84);
	vec3 c_sand = texture(tex_sand, xz * tile_sand).rgb * vec3(0.96, 0.92, 0.82);

	vec4 w = COLOR;
	float wsum = max(w.r + w.g + w.b + w.a, 0.0001);
	w /= wsum;

	vec3 col = c_coastal * w.r + c_hill * w.g + c_park * w.b + c_sand * w.a;

	// ALBEDO is linear in Godot 4: use linear mossy-granite cliff tint (approx sRGB 0.30, 0.36, 0.28)
	// so steep mountain flanks & rock-cut portals look lush and grounded instead of washed-out white.
	float steep = clamp((1.0 - max(v_world_nrm.y, 0.0)) * 2.9, 0.0, 1.0);
	vec3 cliff_tint = vec3(0.075, 0.105, 0.068);
	col = mix(col, mix(col, cliff_tint, 0.62), steep * (1.0 - w.a * 0.7));

	// Gentle atmospheric elevation depth on real-height ridges (Baicheng / Zengshan / Dongping)
	float ridge_shade = clamp(v_world_pos.y / 260.0, 0.0, 1.0);
	col *= mix(1.0, 0.78, ridge_shade * 0.42);

	ALBEDO = col;
	ROUGHNESS = mix(0.94, 0.88, w.a);
	METALLIC = 0.0;
	SPECULAR = 0.14;
}
