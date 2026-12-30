shader_type spatial;
render_mode unshaded, fog_disabled, depth_test_disabled, depth_draw_never, cull_disabled;
// Strada src/light.js, adapted for WebGL colour targets. See resources/xiamen/strada/LICENSE.txt.
uniform sampler2D z_buffer : hint_depth_texture, filter_nearest, repeat_disable;
uniform sampler2D sun_now : filter_linear, repeat_disable;
uniform sampler2D sun_then : filter_linear, repeat_disable;
uniform mat4 light_now;
uniform mat4 light_then;
uniform float history_weight;
uniform float strength;
uniform vec2 pixel;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

float occluded(sampler2D atlas, vec3 p, vec2 delta) {
	vec4 z = textureLod(atlas, p.xy + delta, 0.0);
	return z.a * step((p.z + 0.0007) * z.a, dot(z.rg, vec2(1.0, 1.0 / 255.0)));
}

float coverage(sampler2D atlas, vec3 p) {
	float edge = max(abs(p.x - 0.5), abs(p.y - 0.5));
	if (edge >= 0.5 || p.z <= 0.0 || p.z >= 1.0) { return 0.0; }
	vec2 a = vec2(0.97, 0.46) * pixel;
	vec2 b = vec2(-0.46, 0.97) * pixel;
	float sum = occluded(atlas, p, a) + occluded(atlas, p, -a)
		+ occluded(atlas, p, b) + occluded(atlas, p, -b);
	return 0.25 * sum * (1.0 - smoothstep(0.405, 0.50, edge));
}

void fragment() {
	float z = textureLod(z_buffer, SCREEN_UV, 0.0).r;
	vec4 eye = INV_PROJECTION_MATRIX * vec4(vec3(SCREEN_UV, z) * 2.0 - 1.0, 1.0);
	eye /= eye.w;
	float shade = coverage(sun_now, (light_now * eye).xyz);
	if (history_weight > 0.0) {
		shade = mix(shade, coverage(sun_then, (light_then * eye).xyz), history_weight);
	}
	ALBEDO = vec3(0.01, 0.036, 0.09);
	ALPHA = shade * strength;
}
