shader_type spatial;
#include "res://shaders/road_lighting.gdshaderinc"

uniform sampler2D asphalt : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color;
uniform bool ring_road = false;

void fragment() {
	ALBEDO = texture(asphalt, UV).rgb * tint;
	ROUGHNESS = asphalt_roughness();
	SPECULAR = asphalt_specular();
	float x = UV.y * 2.0 - 1.0;
	float pool = ring_road ? street_light(x, COLOR.rg) : 0.0;
	EMISSION = road_light(ALBEDO, pool);
	if (ring_road) {
		// Ceiling lights remain on in daytime, including on sloped approaches.
		float led = smoothstep(0.0, 1.0, COLOR.b) * (1.0 - 0.64 * x * x);
		EMISSION += ALBEDO * vec3(1.0, 0.78, 0.53) * led * (0.42 + 0.53 * lamps)
			* (OUTPUT_IS_SRGB ? 0.47 : 1.0);
	}
}
