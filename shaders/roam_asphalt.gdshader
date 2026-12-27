shader_type spatial;
#include "res://shaders/road_lighting.gdshaderinc"

uniform sampler2D asphalt : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color;
uniform bool ring_road = false;

void fragment() {
	vec3 base_alb = texture(asphalt, UV).rgb * tint;
	float tunnel_dry = ring_road ? smoothstep(0.05, 0.45, COLOR.b) : 0.0;
	float wet = rain_wetness * (1.0 - tunnel_dry);
	float puddle = 0.0;
	if (wet > 0.001) {
		// Ultra-cheap world-space mottled puddle variation (zero extra textures).
		vec2 wp = road_position.xz;
		float p_wave = sin(wp.x * 0.13 + sin(wp.y * 0.09) * 1.4) * cos(wp.y * 0.11 - cos(wp.x * 0.07) * 1.2);
		puddle = smoothstep(0.15, 0.65, p_wave * 0.5 + 0.5) * wet;
		base_alb *= mix(1.0, 0.62, wet * (0.72 + 0.28 * puddle));
		vec2 slope = rain_puddle_slope(wp, puddle, length(VERTEX));
		if (dot(slope, slope) > 1e-6) {
			vec3 n_world_rip = normalize(vec3(slope.x, 1.0, slope.y));
			vec3 n_view_rip = normalize((VIEW_MATRIX * vec4(n_world_rip, 0.0)).xyz);
			NORMAL = normalize(mix(NORMAL, n_view_rip, 0.72));
		}
	}
	ALBEDO = base_alb;
	ROUGHNESS = mix(asphalt_roughness(), mix(0.34, 0.09, puddle), wet);
	SPECULAR = mix(asphalt_specular(), mix(0.56, 0.86, puddle), wet);
	float x = UV.y * 2.0 - 1.0;
	float pool = ring_road ? street_light(x, COLOR.rg) : 0.0;
	vec3 em = road_light_ex(ALBEDO, pool, puddle, wet);
	if (wet > 0.001) {
		em += rain_sky_reflection(normalize(VIEW), normalize(NORMAL), INV_VIEW_MATRIX, puddle, wet);
	}
	if (ring_road) {
		// Ceiling lights remain on in daytime, including on sloped approaches.
		float led = smoothstep(0.0, 1.0, COLOR.b) * (1.0 - 0.64 * x * x);
		em += ALBEDO * vec3(1.0, 0.78, 0.53) * led * (0.42 + 0.53 * lamps)
			* (OUTPUT_IS_SRGB ? 0.47 : 1.0);
	}
	EMISSION = em;
}
