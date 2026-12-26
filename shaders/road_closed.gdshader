shader_type spatial;
render_mode cull_disabled;

// Metre UVs keep one NO ENTRY roundel every four metres, even around corners.
void fragment() {
	vec2 p = UV;
	float aa = clamp(fwidth(p.x) + fwidth(p.y), 0.004, 0.12);
	float r = length(vec2(mod(p.x + 2.0, 4.0) - 2.0, p.y - 0.84));
	float stripe = fract((p.x - p.y * 0.68) * 1.25);
	float white = smoothstep(0.0, aa, stripe) - smoothstep(0.5, 0.5 + aa, stripe);
	vec3 red = vec3(0.82, 0.022, 0.012);
	vec3 paint = vec3(0.96, 0.95, 0.88);
	vec3 base = vec3(0.045, 0.052, 0.063);
	vec3 col = base;
	if ((p.y > 0.33 && p.y < 0.66) || (p.y > 1.02 && p.y < 1.35)) {
		col = mix(red, paint, white);
	}
	if (p.y < 0.23) {
		col = vec3(0.14, 0.15, 0.16);
	}
	float dash = max(abs(mod(p.x + 2.0, 4.0) - 2.0) - 0.315, abs(p.y - 0.84) - 0.078);
	vec3 sign_color = mix(paint, red, smoothstep(0.0, aa, min(0.44 - r, dash)));
	col = mix(col, base, 1.0 - smoothstep(0.54, 0.54 + aa, r));
	col = mix(col, sign_color, 1.0 - smoothstep(0.49, 0.49 + aa, r));
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) : col;
	EMISSION = col * 0.32;
	ROUGHNESS = 0.63;
}
