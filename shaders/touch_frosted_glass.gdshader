shader_type canvas_item;

// WebGL2 (gl_compatibility) & Mobile safe frosted-glass SDF touch button shader.
// Composites a live 9-tap Gaussian backdrop blur + frosted glass rim + high-res icon texture.
uniform sampler2D screen_texture : hint_screen_texture, filter_linear;

// 0 = Circle (Brake / Drift / Nitro)
// 1 = Left chamfered rounded arrow-pad
// 2 = Right chamfered rounded arrow-pad (mirror of 1)
uniform int shape_mode = 0;
uniform vec2 box_size = vec2(106.0, 106.0);
uniform float pressed = 0.0;
uniform float glow_amount = 0.0;
uniform vec3 accent_color : source_color = vec3(0.45, 0.90, 1.0);
uniform float blur_px = 5.5;
uniform float icon_alpha = 1.0;
uniform float glass_opacity = 1.0;

varying vec4 v_modulate;

void vertex() {
	v_modulate = COLOR;
}

float sd_segment(vec2 p, vec2 a, vec2 b) {
	vec2 pa = p - a;
	vec2 ba = b - a;
	float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
	return length(pa - ba * h);
}

// Exact 6-vertex rounded chamfered arrow-pad SDF (1:1 matched to 135x139 reference).
float sd_arrow_pad(vec2 p, vec2 half_sz, float dir_sign) {
	// dir_sign = 1.0 for left-pointing, -1.0 for right-pointing
	vec2 q = vec2(p.x * dir_sign, abs(p.y));
	float hw = half_sz.x;
	float hh = half_sz.y;
	float r = hh * 0.252; // 17.5 / 69.5

	// Slant passes through (-hw, 0.252*hh) and (-0.541*hw, hh)
	vec2 v_start = vec2(-hw, hh * 0.252);
	vec2 v_end = vec2(-hw * 0.541, hh);
	vec2 e = v_end - v_start;
	// Outward normal pointing upper-left
	vec2 n = normalize(vec2(-e.y, e.x));
	float c_slant = dot(v_start, n);

	float w_in = max(hw - r, 1.0);
	float h_in = max(hh - r, 1.0);
	float c_in = c_slant - r;

	float x_tl_in = (c_in - h_in * n.y) / min(n.x, -0.001);
	float y_ml_in = (c_in - (-w_in) * n.x) / max(n.y, 0.001);

	vec2 p_tr = vec2(w_in, h_in);
	vec2 p_tl = vec2(x_tl_in, h_in);
	vec2 p_ml = vec2(-w_in, y_ml_in);

	float d1 = sd_segment(q, vec2(w_in, 0.0), p_tr);
	float d2 = sd_segment(q, p_tr, p_tl);
	float d3 = sd_segment(q, p_tl, p_ml);
	float d4 = sd_segment(q, p_ml, vec2(-w_in, 0.0));
	float d_edge = min(min(d1, d2), min(d3, d4));

	bool inside = (q.x <= w_in) && (q.y <= h_in) && (-q.x <= w_in) && (dot(q, n) <= c_in);
	return (inside ? -d_edge : d_edge) - r;
}

float eval_shape_sdf(vec2 p, vec2 half_sz) {
	if (shape_mode == 1) {
		return sd_arrow_pad(p, half_sz, 1.0);
	}
	if (shape_mode == 2) {
		return sd_arrow_pad(p, half_sz, -1.0);
	}
	float rad = min(half_sz.x, half_sz.y);
	return length(p) - rad;
}

vec3 sample_frosted_bg(vec2 suv, vec2 px) {
	vec2 r1 = px * blur_px;
	vec2 r2 = px * (blur_px * 0.52);
	vec3 acc = texture(screen_texture, suv).rgb * 0.20;
	// Outer ring (8 taps)
	acc += texture(screen_texture, suv + vec2(r1.x, 0.0)).rgb * 0.065;
	acc += texture(screen_texture, suv + vec2(-r1.x, 0.0)).rgb * 0.065;
	acc += texture(screen_texture, suv + vec2(0.0, r1.y)).rgb * 0.065;
	acc += texture(screen_texture, suv + vec2(0.0, -r1.y)).rgb * 0.065;
	acc += texture(screen_texture, suv + vec2(r1.x * 0.707, r1.y * 0.707)).rgb * 0.055;
	acc += texture(screen_texture, suv + vec2(-r1.x * 0.707, r1.y * 0.707)).rgb * 0.055;
	acc += texture(screen_texture, suv + vec2(r1.x * 0.707, -r1.y * 0.707)).rgb * 0.055;
	acc += texture(screen_texture, suv + vec2(-r1.x * 0.707, -r1.y * 0.707)).rgb * 0.055;
	// Inner ring (4 taps)
	acc += texture(screen_texture, suv + vec2(r2.x * 0.707, r2.y * 0.707)).rgb * 0.08;
	acc += texture(screen_texture, suv + vec2(-r2.x * 0.707, r2.y * 0.707)).rgb * 0.08;
	acc += texture(screen_texture, suv + vec2(r2.x * 0.707, -r2.y * 0.707)).rgb * 0.08;
	acc += texture(screen_texture, suv + vec2(-r2.x * 0.707, -r2.y * 0.707)).rgb * 0.08;
	return acc;
}

void fragment() {
	// Pad inset by 3px inside the rect so anti-aliased border + soft outer shadow never clip.
	float pad = 3.0;
	vec2 full_sz = max(box_size, vec2(16.0));
	vec2 p = (UV - 0.5) * full_sz;
	vec2 half_sz = full_sz * 0.5 - vec2(pad);

	float sdf = eval_shape_sdf(p, half_sz);
	float aa = max(fwidth(sdf), 0.75);
	float fill_mask = 1.0 - smoothstep(-aa, aa, sdf);

	// Soft subtle outer drop shadow around the glass edge
	float shadow_alpha = (1.0 - smoothstep(-1.0, 4.5, sdf - 0.8)) * 0.16 * (1.0 - fill_mask);

	// Live frosted-glass background blur
	vec3 bg = sample_frosted_bg(SCREEN_UV, SCREEN_PIXEL_SIZE);
	// Airy translucent frosted-glass tint + soft top-down specular sheen (1:1 reference look)
	float v_grad = clamp(0.5 - UV.y, -0.5, 0.5) + 0.5; // 1 at top, 0 at bottom
	vec3 frosted = mix(bg, vec3(0.82, 0.85, 0.88), 0.13 + 0.06 * v_grad);
	// Delicate inner rim refraction glow near edges
	float inner_glow = smoothstep(-14.0, 0.0, sdf) * fill_mask;
	frosted += vec3(0.08, 0.09, 0.10) * inner_glow * (0.35 + 0.65 * v_grad);

	// Pressed & accent state illumination
	float active_mix = clamp(pressed * 0.88 + glow_amount * 0.48, 0.0, 1.0);
	frosted = mix(frosted, frosted * 0.72 + accent_color * 0.44, active_mix * 0.62);

	// Delicate crisp 1.3px frosted-glass border stroke (brighter along top rim, softly breathing behind bottom label on circles)
	float border_w = max(1.25, full_sz.y * 0.0115);
	float border_mask = (1.0 - smoothstep(0.0, aa, abs(sdf + border_w * 0.45) - border_w * 0.5)) * fill_mask;
	float rim_alpha = mix(0.36, 0.68, v_grad);
	if (shape_mode == 0) {
		float label_soft = smoothstep(0.76, 0.94, UV.y) * (1.0 - smoothstep(0.14, 0.28, abs(UV.x - 0.5)));
		rim_alpha *= (1.0 - 0.52 * label_soft);
	}
	vec3 rim_col = mix(vec3(0.95, 0.97, 1.0), mix(vec3(1.0), accent_color, 0.52), active_mix);
	rim_alpha = mix(rim_alpha, 0.96, active_mix);

	vec3 glass_rgb = mix(frosted, rim_col, border_mask * rim_alpha);

	// Composite high-res icon texture on top (mapped cleanly inside padded shape box)
	vec2 icon_uv = (p / (half_sz * 2.0)) + 0.5;
	vec4 icon_tex = vec4(0.0);
	if (icon_uv.x >= 0.0 && icon_uv.x <= 1.0 && icon_uv.y >= 0.0 && icon_uv.y <= 1.0) {
		icon_tex = texture(TEXTURE, icon_uv);
	}
	float ic_a = icon_tex.a * icon_alpha * fill_mask;
	vec3 ic_rgb = mix(icon_tex.rgb, vec3(1.0), pressed * 0.28);

	vec3 final_rgb = mix(glass_rgb, ic_rgb, ic_a);
	float final_alpha = clamp(fill_mask + shadow_alpha, 0.0, 1.0) * glass_opacity;
	// Keep outer drop shadow dark outside the glass edge
	final_rgb = mix(vec3(0.0), final_rgb, fill_mask);

	COLOR = vec4(final_rgb, final_alpha) * v_modulate;
}
