shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://shaders/car_ground.gdshaderinc"

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_tint : source_color = vec4(1.0);
uniform float metallic_base;
uniform float roughness_base;
uniform float studio_mode = 0.0;
varying float height_m;

void vertex() {
	// Both tiled-carbon models have their tyre contact plane at local Y = 0.
	height_m = VERTEX.y;
	v_car_up = normalize(MODELVIEW_MATRIX[1].xyz);
}

void fragment() {
	ALBEDO = texture(albedo_tex, UV).rgb * albedo_tint.rgb;
	// The diffuser is recessed even when a low camera reflects the horizon.
	// Its satin finish also spreads direct sun glints along the narrow lip.
	float recessed = (1.0 - smoothstep(0.40, 0.50, height_m)) * (1.0 - studio_mode);
	METALLIC = metallic_base * (1.0 - 0.75 * recessed);
	SPECULAR = mix(0.5, 0.26, recessed);
	ROUGHNESS = mix(roughness_base, max(roughness_base, 0.55), recessed);
	float blocked = road_occlusion(height_m, reflect(-VIEW, NORMAL));
	RADIANCE = vec4(0.0, 0.0, 0.0, recessed * (0.54 + 0.20 * blocked));
}
