shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// WebGL2 / gl_compatibility & Mobile safe dark-moody baked-lightmap shader for Asphalt 8 Garage 2021.
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D lightmap_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 tint_color : source_color = vec3(0.76, 0.80, 0.88);
uniform float lm_energy = 0.52;
uniform float lm_contrast : hint_range(0.5, 3.0) = 1.65;
uniform float lm_emission_share : hint_range(0.0, 1.0) = 0.34;
uniform float lm_min_floor : hint_range(0.0, 0.25) = 0.014;
uniform float albedo_direct_scale : hint_range(0.0, 2.0) = 0.45;
uniform float roughness_val : hint_range(0.04, 1.0) = 0.68;
uniform float metallic_val : hint_range(0.0, 1.0) = 0.04;
uniform float specular_val : hint_range(0.0, 1.0) = 0.55;
uniform float floor_gloss_boost : hint_range(0.0, 1.0) = 0.0;
uniform float fresnel_sheen : hint_range(0.0, 0.5) = 0.0;
uniform vec3 fresnel_color : source_color = vec3(0.32, 0.46, 0.64);

void fragment() {
	vec3 alb = texture(albedo_tex, UV).rgb * tint_color;
	vec3 lm = texture(lightmap_tex, UV2).rgb;
	// High-contrast V-Ray curve matching Asphalt 8 dark hangar atmosphere
	vec3 lm_shaped = max(pow(max(lm, vec3(0.0001)), vec3(lm_contrast)) * lm_energy, vec3(lm_min_floor));
	vec3 lit = alb * lm_shaped;

	// Subtle cool grazing sheen on wet polished marble/concrete podium
	float ndv = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float fres = pow(1.0 - ndv, 3.6) * fresnel_sheen;

	ALBEDO = lit * albedo_direct_scale;
	EMISSION = lit * lm_emission_share + fresnel_color * fres;
	METALLIC = metallic_val;

	float r = roughness_val;
	if (floor_gloss_boost > 0.01) {
		float luma = dot(alb, vec3(0.299, 0.587, 0.114));
		r = clamp(roughness_val - (luma - 0.28) * 0.28 * floor_gloss_boost, 0.11, 0.58);
	}
	ROUGHNESS = r;
	SPECULAR = specular_val;
}
