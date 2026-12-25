shader_type spatial;
render_mode blend_mix, cull_back;

uniform vec4 base_color : source_color = vec4(0.11, 0.13, 0.17, 1.0);
uniform vec4 ring_color : source_color = vec4(0.32, 0.62, 0.98, 1.0);
uniform float disc_radius = 2.85;
uniform float inner_fade = 0.62;

varying vec3 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	float r = length(local_pos.xy) / disc_radius;
	if (r > 1.0) {
		discard;
	}

	float outer_ring = smoothstep(0.012, 0.0, abs(r - 0.92));
	float mid_ring = smoothstep(0.008, 0.0, abs(r - 0.66));
	float inner_ring = smoothstep(0.007, 0.0, abs(r - 0.36));

	float angle = atan(local_pos.y, local_pos.x);
	float tick_pattern = smoothstep(0.92, 0.985, abs(cos(angle * 18.0)));
	float tick_band = step(0.84, r) * step(r, 0.90);
	float ticks = tick_pattern * tick_band * 0.42;

	float radial_grad = 1.0 - smoothstep(0.0, 0.98, r);
	vec3 col = base_color.rgb * (0.85 + 0.35 * radial_grad);
	float glow = outer_ring * 0.85 + mid_ring * 0.25 + inner_ring * 0.15 + ticks;
	col = mix(col, ring_color.rgb, clamp(glow * 0.55, 0.0, 0.85));

	float alpha = (1.0 - smoothstep(inner_fade, 1.0, r)) * 0.92;
	alpha = max(alpha, outer_ring * 0.65 + ticks * 0.35);

	ALBEDO = col;
	ROUGHNESS = 0.52;
	METALLIC = 0.18;
	EMISSION = ring_color.rgb * glow * 0.28;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
