shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

// World metres measured from the entrance. A luminous wave runs up the
// chevrons, ending at a pair of amber takeoff bars.
void fragment() {
	float x = abs(2.0 * UV.x - 1.0);
	float s = UV.y;
	float tip = s + x * 1.65;
	float wave = 0.5 + 0.5 * cos(0.84 * tip - 6.0 * TIME);
	float beam = wave * wave * wave;
	float arrow = 1.0 - smoothstep(0.09, 0.15, abs(fract(tip / 4.0) - 0.5));
	arrow *= (1.0 - smoothstep(0.67, 0.74, x)) * (1.0 - smoothstep(24.0, 25.0, s));
	float rail = smoothstep(0.82, 0.89, x) - smoothstep(0.94, 0.99, x);
	float bars = smoothstep(26.9, 27.05, s) + 1.0 - smoothstep(0.18, 0.3, abs(s - 26.1));
	float ink = max(bars, max(arrow, rail));
	vec3 cyan = mix(vec3(0.01, 0.57, 1.0), vec3(0.55, 1.0, 1.0), beam);
	vec3 signal_color = mix(cyan, vec3(1.0, 0.55, 0.04), smoothstep(22.0, 26.0, s));
	ALBEDO = mix(vec3(0.01, 0.05, 0.12), signal_color * (1.3 + beam), ink);
	ALPHA = smoothstep(0.0, 3.0, s) * (0.55 + 0.45 * ink);
}
