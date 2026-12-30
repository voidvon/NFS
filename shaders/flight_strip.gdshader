shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, fog_disabled;

// UV.y is distance in metres. The pattern travels towards the launch line.
void fragment() {
	float x = abs(UV.x * 2.0 - 1.0);
	float s = UV.y;
	float edge = smoothstep(0.82, 0.87, x) - smoothstep(0.92, 0.98, x);
	float chevron = s + x * 1.85;
	float stripe = abs(fract(chevron / 4.0) - 0.5);
	float arrow = (1.0 - smoothstep(0.09, 0.14, stripe)) * (1.0 - smoothstep(0.66, 0.74, x));
	float pulse = pow(0.5 + 0.5 * cos(chevron * 0.52 - TIME * 6.0), 3.0);
	float line = smoothstep(26.9, 27.1, s);
	float marks = max(line, max(edge, arrow));
	float fade = smoothstep(0.0, 4.0, s) * (1.0 - smoothstep(0.96, 1.0, x));
	vec3 cyan = mix(vec3(0.0, 0.67, 1.0), vec3(0.63, 1.0, 1.0), pulse);
	vec3 signal_color = mix(cyan, vec3(1.0, 0.61, 0.07), smoothstep(23.0, 27.0, s));
	ALBEDO = mix(vec3(0.015, 0.065, 0.13), signal_color * (1.25 + pulse), marks);
	ALPHA = fade * (0.54 + 0.46 * marks);
}
