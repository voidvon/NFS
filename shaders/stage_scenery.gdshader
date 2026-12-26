shader_type spatial;
render_mode cull_disabled;
uniform sampler2D granite : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D stone : source_color, repeat_enable, filter_linear_mipmap;
uniform float night : hint_range(0.0, 1.0);

// Compact seven-segment numerals for the kilometre boards.
bool digit(vec2 p, int n) {
	const int masks[10] = int[10](63, 6, 91, 79, 102, 109, 125, 7, 127, 111);
	vec2 q = abs(p);
	if (q.x > 0.17 || q.y > 0.33) { return false; }
	int bit = p.y > 0.15 ? 1 : (p.y < -0.15 ? 8 : 64);
	if (q.x < 0.14 && (q.y < 0.032 || q.y > 0.27)) {
		return (masks[n] & bit) != 0;
	}
	bit = p.x > 0.0 ? (p.y > 0.0 ? 2 : 4) : (p.y > 0.0 ? 32 : 16);
	return q.x > 0.108 && (masks[n] & bit) != 0;
}

void fragment() {
	vec3 tint = COLOR.rgb;
	float finish = UV2.x;
	float glow = UV2.y;
	if (finish > 0.5 && finish < 1.5) {
		tint *= texture(granite, UV * 0.145).rgb;
	} else if (finish > 1.5 && finish < 2.5) {
		tint *= texture(stone, UV * 0.32).rgb;
	} else if (finish > 2.5 && finish < 3.5) {
		float slot = step(0.35, fract(8.0 * UV.x)) * step(0.035, UV.y) * step(UV.y, 0.215);
		tint *= 1.0 - 0.87 * slot * (1.0 - smoothstep(0.025, 0.10, fwidth(UV.x)));
	} else if (finish > 3.5 && finish < 4.5) {
		tint *= mix(0.105, 1.0, step(0.5, fract(UV.x * 0.8 + UV.y * 0.38)));
	} else if (finish > 9.5) {
		int km = int(round(finish)) - 10;
		vec2 p = UV - vec2(0.52, 0.51);
		bool ink = km < 10 ? digit(p, km) : (digit(p + vec2(0.22, 0.0), km / 10) || digit(p - vec2(0.22, 0.0), km % 10));
		if (ink || max(abs(p.x), abs(p.y)) > 0.45) {
			tint = vec3(0.95);
			glow = 1.55;
		}
	} else if (finish > 7.5) {
		vec2 p = UV - vec2(0.52, 0.51);
		if (max(abs(p.x), abs(p.y)) > 0.44 || (abs(p.x) < 0.073 && abs(p.y) < 0.32 && abs(p.y + 0.16) > 0.044)) {
			tint = vec3(0.018);
		}
	} else if (finish > 6.5) {
		vec2 p = UV - vec2(1.04, 0.47);
		if (abs(length(p) - 0.31) < 0.035 || abs(p.y + 0.13 * cos(p.x * 18.0)) < 0.05) {
			tint = vec3(1.0, 0.86, 0.6);
			glow = 2.2;
		}
	} else if (finish > 5.5) {
		tint = mix(tint, vec3(0.87, 0.79, 0.62), step(0.72, fract(UV.x * 1.6)));
	} else if (finish > 4.5) {
		if (UV.y > 0.18) {
			tint = vec3(0.025);
			if (UV.y > 0.26 && UV.y < 0.47) {
				tint = vec3(1.0, 0.38, 0.035);
				glow = 3.2;
			}
		}
	}
	ALBEDO = tint;
	ROUGHNESS = 0.82;
	EMISSION = tint * glow * night;
}
