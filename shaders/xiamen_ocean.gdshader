shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform vec3 shallow_color : source_color = vec3(0.08, 0.56, 0.68);
uniform vec3 deep_color : source_color = vec3(0.04, 0.26, 0.50);
uniform vec3 sun_tint : source_color = vec3(1.0, 0.97, 0.90);
uniform float wave_scale = 0.018;
uniform float wave_speed = 0.45;
uniform float island_radius = 3400.0;

uniform bool use_ocean_mask = false;
uniform sampler2D ocean_mask : filter_linear, repeat_disable;
uniform vec4 mask_bounds = vec4(-3800.0, -4500.0, 4300.0, 4400.0); // min_x, min_z, max_x, max_z

varying vec3 world_pos;

float wave_height(vec2 p, float t) {
	float w1 = sin(p.x * 1.3 + t * 1.1) * cos(p.y * 0.9 - t * 0.7);
	float w2 = sin((p.x * 0.7 - p.y * 1.2) * 1.9 + t * 1.45);
	float w3 = cos((p.x * 1.5 + p.y * 0.6) * 2.7 - t * 0.9);
	return (w1 * 0.45 + w2 * 0.35 + w3 * 0.20);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// Discard ocean inside dry Xiamen Island interior so deep urban underpasses stay dry!
	if (use_ocean_mask) {
		vec2 uv_m = vec2(
			(world_pos.x - mask_bounds.x) / max(mask_bounds.z - mask_bounds.x, 1.0),
			(world_pos.z - mask_bounds.y) / max(mask_bounds.w - mask_bounds.y, 1.0)
		);
		if (uv_m.x >= 0.0 && uv_m.x <= 1.0 && uv_m.y >= 0.0 && uv_m.y <= 1.0) {
			float dry = texture(ocean_mask, uv_m).r;
			if (dry > 0.5) {
				discard;
			}
		}
	}

	vec2 p = world_pos.xz * wave_scale;
	float t = TIME * wave_speed;
	float eps = 0.08;
	float h0 = wave_height(p, t);
	float hx = wave_height(p + vec2(eps, 0.0), t);
	float hz = wave_height(p + vec2(0.0, eps), t);

	vec3 wn = normalize(vec3((h0 - hx) * 0.45, 1.0, (h0 - hz) * 0.45));
	NORMAL = normalize((VIEW_MATRIX * vec4(wn, 0.0)).xyz);

	float dist_ratio = clamp(length(world_pos.xz) / island_radius, 0.0, 1.4);
	float shallow = 1.0 - smoothstep(0.65, 1.28, dist_ratio);
	float fresnel = pow(1.0 - max(dot(NORMAL, VIEW), 0.0), 4.0);

	vec3 base = mix(deep_color, shallow_color, shallow * 0.78 + h0 * 0.08);
	base = mix(base, vec3(0.58, 0.80, 0.95), fresnel * 0.48);

	ALBEDO = base;
	ROUGHNESS = mix(0.22, 0.09, fresnel);
	METALLIC = 0.08;
	SPECULAR = 0.72;
}
