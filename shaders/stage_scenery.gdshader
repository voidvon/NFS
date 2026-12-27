shader_type spatial;
render_mode cull_disabled;
uniform sampler2D granite : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D stone : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D concrete : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D shopfront : source_color, repeat_enable, filter_linear_mipmap;
uniform sampler2D lettering : repeat_disable, filter_linear_mipmap;
uniform float night : hint_range(0.0, 1.0);

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = abs(MODEL_NORMAL_MATRIX * NORMAL);
}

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
	ROUGHNESS = 0.86;
	SPECULAR = 0.22;
	if (finish < -0.5) {
		float weathering = texture(concrete, vec2(UV.x * 0.35, 0.02 + UV.y * 1.65)).g;
		float bolt = length(vec2(mod(UV.x, 2.5) - 0.16, UV.y - 0.09));
		float detail = 1.0 - smoothstep(0.02, 0.08, fwidth(UV.x));
		tint *= (0.72 + weathering) * (1.0 - 0.64 * detail * (1.0 - smoothstep(0.015, 0.031, bolt)));
		METALLIC = 0.57;
		ROUGHNESS = 0.58;
	} else if (finish > 0.5 && finish < 1.5) {
		// Continuous projection across independent road quads and streaming cells.
		vec3 w = world_normal * world_normal;
		vec3 p = world_pos * 0.21;
		vec3 rock = texture(granite, p.zy).rgb * w.x
			+ texture(granite, p.xz).rgb * w.y + texture(granite, p.xy).rgb * w.z;
		tint *= rock * (0.68 + 0.32 * smoothstep(0.0, 1.3, UV.y));
	} else if (finish > 1.5 && finish < 2.5) {
		vec2 uv = world_normal.x > world_normal.z ? world_pos.zy : world_pos.xy;
		if (world_normal.y > 0.7) { uv = world_pos.xz; }
		tint *= texture(stone, uv * 0.40).rgb;
	} else if (finish > 2.5 && finish < 3.5) {
		float slot = step(0.35, fract(8.0 * UV.x)) * step(0.035, UV.y) * step(UV.y, 0.215);
		tint *= 1.0 - 0.87 * slot * (1.0 - smoothstep(0.025, 0.10, fwidth(UV.x)));
		METALLIC = 0.55;
		ROUGHNESS = 0.61;
	} else if (finish > 3.5 && finish < 4.5) {
		float joint = min(fract(UV.x), 1.0 - fract(UV.x));
		float grain = texture(concrete, world_pos.xz * 0.63).g;
		float paint = step(0.4, COLOR.r) * step(0.5, fract(UV.x * 0.8 + UV.y * 0.38));
		tint *= (0.34 + grain) * (1.0 - 0.75 * paint) * mix(0.61, 1.0, smoothstep(0.0, 0.022, joint));
	} else if (finish >= 31.5) {
		// Two-sided plates share one mesh and one monochrome text atlas.
		float index = round(finish) - 32.0;
		vec2 tile = vec2(mod(index, 4.0), floor(index * 0.25));
		vec2 p = vec2(FRONT_FACING ? 1.0 - UV.x : UV.x, 1.0 - UV.y);
		float text = texture(lettering, (tile + p) * vec2(0.25, 0.20)).r;
		vec2 edge = abs(p - 0.5) * vec2(2.65, 1.0);
		float border = abs(min(1.27 - edge.x, 0.45 - edge.y));
		float aa = max(fwidth(p.y), 0.003);
		float frame = 1.0 - smoothstep(0.009, 0.016 + aa * 0.5, border);
		float ink = max(text, frame * min(1.0, 0.025 / aa)) * (1.0 - smoothstep(0.07, 0.24, aa));
		tint = mix(tint, vec3(0.96, 0.96, 0.87), ink);
		glow = mix(glow, index < 14.5 ? 0.78 : 1.65, ink);
		ROUGHNESS = 0.53;
	} else if (finish > 9.5) {
		int km = int(round(finish)) - 10;
		vec2 p = UV - vec2(0.52, 0.51);
		bool ink = km < 10 ? digit(p, km) : (digit(p + vec2(0.22, 0.0), km / 10) || digit(p - vec2(0.22, 0.0), km % 10));
		if (ink || max(abs(p.x), abs(p.y)) > 0.45) {
			tint = vec3(0.95);
			glow = 1.55;
		}
	} else if (finish > 8.5) {
		// A single glazed bay from the existing window atlas, with an awning shadow.
		vec3 frame = texture(shopfront, vec2(0.10 + UV.x * 0.26, 0.28 - UV.y * 0.115)).rgb;
		tint = (tint * 0.30 + frame * 1.9) * (1.0 - 0.52 * smoothstep(1.45, 2.35, UV.y));
		ROUGHNESS = 0.25;
		METALLIC = 0.30;
		SPECULAR = 0.48;
	} else if (finish > 7.5) {
		vec2 p = UV - vec2(0.52, 0.51);
		if (max(abs(p.x), abs(p.y)) > 0.44 || (abs(p.x) < 0.073 && abs(p.y) < 0.32 && abs(p.y + 0.16) > 0.044)) {
			tint = vec3(0.018);
		}
	} else if (finish > 6.5) {
		float band = abs(abs(UV.y - 0.51) - 0.16);
		float tape = 1.0 - smoothstep(0.055, 0.065 + fwidth(UV.y), band);
		tint = mix(tint, vec3(0.90, 0.87, 0.75), tape) * smoothstep(0.0, 0.16, UV.y);
		glow = 0.16 + tape * 0.83;
	} else if (finish > 5.5) {
		float fold = fract(UV.x * 1.6);
		tint = mix(tint * 0.67, vec3(0.56, 0.50, 0.39), step(0.72, fold));
		tint *= 0.75 + 0.25 * smoothstep(0.0, 0.18, min(fold, 1.0 - fold));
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
	EMISSION = tint * glow * night;
}
