shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;
uniform vec2 focus = vec2(0.5, 0.45);
uniform float strength = 0.0;
uniform float front = 1.8;

void fragment() {
	// Keep the car and racing line sharp even when the focus moves in a turn.
	float side = abs(UV.x - 0.5) * 2.0;
	vec2 dir = SCREEN_UV - focus;
	float road = smoothstep(0.18, 0.55, dir.y);
	float edge = smoothstep(0.25, 0.86 - 0.28 * road, side);
	if (edge <= 0.0) {
		discard;
	}

	// Compress the view just inside the advancing crest. It passes once,
	// leaving only the sustained radial exposure along the roadside.
	float distance_to_front = length(dir * vec2(2.0, 1.55)) - front;
	float pulse = 1.0 - smoothstep(0.0, 0.16, abs(distance_to_front + 0.04));
	vec2 origin = SCREEN_UV - dir * (0.058 * strength * pulse * edge);
	// Sample towards the vanishing point. Stagger the taps by a fraction of
	// one step to avoid distinct copies of bright lane markers and lamps.
	vec2 step_uv = dir * (0.021 * strength * edge);
	float jitter = fract(52.982 * fract(dot(FRAGCOORD.xy, vec2(0.06711, 0.00584))));
	vec3 rgb = texture(screen_texture, origin).rgb;
	for (int i = 0; i < 6; i++) {
		vec2 uv = origin - step_uv * (float(i) + jitter);
		// Slightly offset the red and blue exposures without extra reads.
		float split = (float(i) - 2.5) * (0.23 + 0.12 * pulse);
		rgb += texture(screen_texture, uv).rgb * vec3(1.0 - split, 1.0, 1.0 + split);
	}
	COLOR = vec4(rgb / 7.0, COLOR.a * edge * min(strength * 1.35, 0.94));
}
