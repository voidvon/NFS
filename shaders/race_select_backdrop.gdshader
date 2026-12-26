shader_type canvas_item;

// Kinetic Race Select full-bleed Xiamen scenery backdrop shader.
// Combines continuous gentle Ken Burns breathing motion, directional parallax crossfade
// on stage switches, subtle atmospheric spotlight drift, and delicate cyan telemetry wisps
// while keeping the real-world Xiamen photography sharp and unobstructed (WebGL2 / Mobile safe).

uniform sampler2D curr_tex : source_color, filter_linear;
uniform sampler2D prev_tex : source_color, filter_linear;
uniform vec2 curr_tex_size = vec2(1408.0, 768.0);
uniform vec2 prev_tex_size = vec2(1408.0, 768.0);
uniform vec2 viewport_size = vec2(1360.0, 760.0);
uniform float has_curr = 0.0;
uniform float has_prev = 0.0;
uniform float blend : hint_range(0.0, 1.0) = 1.0;
uniform float switch_dir = 1.0;
uniform float switch_flash : hint_range(0.0, 1.0) = 0.0;
uniform float time_sec = 0.0;
uniform float stage_age = 0.0;

float hash11(float p) {
	p = fract(p * 0.1031);
	p *= p + 33.33;
	p *= p + p;
	return fract(p);
}

vec2 cover_uv(vec2 uv, vec2 vp, vec2 tx, float zoom, vec2 pan) {
	float vp_aspect = max(vp.x, 1.0) / max(vp.y, 1.0);
	float tx_aspect = max(tx.x, 1.0) / max(tx.y, 1.0);
	vec2 centered = uv - vec2(0.5);
	if (vp_aspect > tx_aspect) {
		centered.y *= tx_aspect / vp_aspect;
	} else {
		centered.x *= vp_aspect / tx_aspect;
	}
	centered = centered / max(zoom, 0.5) + vec2(0.5) + pan;
	return clamp(centered, vec2(0.002), vec2(0.998));
}

void fragment() {
	vec2 uv = UV;

	// Fallback deep coastal slate if texture has not streamed in yet
	vec3 col = mix(
		vec3(0.067, 0.090, 0.110),
		vec3(0.130, 0.168, 0.208),
		smoothstep(0.10, 0.90, uv.x) * (1.0 - uv.y * 0.4)
	);

	// Gentle continuous Ken Burns camera breathe (kept subtle so photo stays razor crisp)
	float settle = 1.0 - exp(-stage_age * 3.4);
	float kb_zoom = 1.028 + 0.016 * sin(time_sec * 0.24) + (1.0 - settle) * 0.032;
	vec2 kb_pan = vec2(
		0.010 * sin(time_sec * 0.17) + (1.0 - blend) * switch_dir * 0.024,
		0.006 * cos(time_sec * 0.21)
	);

	if (has_curr > 0.5) {
		vec2 curr_uv = cover_uv(uv, viewport_size, curr_tex_size, kb_zoom, kb_pan);
		vec3 curr_col = texture(curr_tex, curr_uv).rgb;

		if (has_prev > 0.5 && blend < 0.999) {
			float prev_zoom = 1.032 + blend * 0.022;
			vec2 prev_pan = vec2(-blend * switch_dir * 0.022, 0.0);
			vec2 prev_uv = cover_uv(uv, viewport_size, prev_tex_size, prev_zoom, prev_pan);
			vec3 prev_col = texture(prev_tex, prev_uv).rgb;
			float smooth_b = smoothstep(0.0, 1.0, blend);
			col = mix(prev_col, curr_col, smooth_b);
		} else {
			col = mix(col, curr_col, clamp(blend, 0.0, 1.0));
		}
	}

	// 1. Subtle sweeping atmospheric sunbeam / studio glare drifting across the right horizon
	float diag = (uv.x * 0.80 + uv.y * 0.52) - (0.78 + sin(time_sec * 0.34) * 0.24);
	float beam = exp(-diag * diag * 26.0) * smoothstep(0.30, 0.78, uv.x) * (1.0 - smoothstep(0.68, 0.96, uv.y));
	col += vec3(0.42, 0.88, 0.88) * beam * 0.055;

	// 2. Ultra-delicate sparse high-speed light wisps drifting across the right side
	float wisp_accum = 0.0;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		float y_lane = 0.16 + hash11(fi * 19.7 + 4.3) * 0.50;
		float spd = 0.24 + hash11(fi * 11.3 + 7.1) * 0.30;
		float phase = fract(1.0 - time_sec * spd + hash11(fi * 29.1));
		float dx = uv.x - (phase * 1.45 - 0.18);
		float tail = smoothstep(0.24, 0.0, dx) * smoothstep(-0.015, 0.005, dx);
		float dy = abs(uv.y - y_lane) * viewport_size.y;
		float line_h = exp(-dy * 1.15);
		wisp_accum += tail * line_h * smoothstep(0.34, 0.72, uv.x);
	}
	col += vec3(0.56, 0.94, 0.92) * wisp_accum * 0.24;

	// 3. Crisp directional cyan optical sweep when switching between stages
	if (switch_flash > 0.002) {
		float sweep_x = (switch_dir > 0.0) ? (1.15 - switch_flash * 1.35) : (-0.15 + switch_flash * 1.35);
		float dist_x = abs(uv.x - sweep_x);
		float ribbon = exp(-dist_x * dist_x * 95.0) * sin(clamp(switch_flash, 0.0, 1.0) * 3.14159);
		col += vec3(0.44, 0.92, 0.90) * ribbon * 0.26;
	}

	COLOR = vec4(col, 1.0);
}
