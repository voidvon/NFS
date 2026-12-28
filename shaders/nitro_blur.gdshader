shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform vec2 focus = vec2(0.5, 0.45);
uniform float strength = 0.0;

void fragment() {
	// Keep the car and racing line sharp even when the focus moves in a turn.
	float side = abs(UV.x - 0.5) * 2.0;
	float edge = smoothstep(0.36, 1.0, side + 0.16 * abs(UV.y - focus.y));
	if (edge <= 0.0) {
		discard;
	}

	// Sample towards the vanishing point. Stagger the taps by a fraction of
	// one step to avoid distinct copies of bright lane markers and lamps.
	vec2 step_uv = (SCREEN_UV - focus) * (0.013 * strength * edge);
	float jitter = fract(52.982 * fract(dot(FRAGCOORD.xy, vec2(0.06711, 0.00584))));
	vec3 rgb = texture(screen_texture, SCREEN_UV).rgb;
	for (int i = 0; i < 6; i++) {
		vec2 uv = SCREEN_UV - step_uv * (float(i) + jitter);
		// Slightly offset the red and blue exposures without extra reads.
		float split = (float(i) - 2.5) * 0.16;
		rgb += texture(screen_texture, uv).rgb * vec3(1.0 - split, 1.0, 1.0 + split);
	}
	COLOR = vec4(rgb / 7.0, COLOR.a * edge * min(strength * 1.35, 0.94));
}
