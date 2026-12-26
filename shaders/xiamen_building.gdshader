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
}
