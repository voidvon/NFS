shader_type canvas_item;

// Kinetic dark-hangar & Xiamen coastal highway boot backdrop with
// 3D-perspective racing speed grid, volumetric light sweeps, parallax light trails,
// and a razor-sharp two-blade horizontal shutter reveal (100% WebGL 2 / Mobile safe).

uniform sampler2D bg_tex : source_color, filter_linear;
uniform float bg_fade : hint_range(0.0, 1.0) = 0.0;
uniform float time_sec = 0.0;
uniform float progress : hint_range(0.0, 1.0) = 0.0;
uniform float ready_flash : hint_range(0.0, 1.0) = 0.0;
uniform float reveal_split : hint_range(0.0, 1.0) = 0.0;
uniform vec2 viewport_size = vec2(1360.0, 760.0);
uniform vec2 tex_size = vec2(1408.0, 768.0);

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
	float half_gap = reveal_split * 0.54;
	float dist_mid = abs(uv.y - 0.5);

	// Razor-sharp horizontal aperture cutout revealing live 3D Home scene beneath.
	if (reveal_split > 0.0005 && dist_mid < half_gap) {
		COLOR = vec4(0.0, 0.0, 0.0, 0.0);
	} else {
		// Physically slide upper & lower shutter halves outward as motorized hangar doors.
		float side_sign = (uv.y < 0.5) ? -1.0 : 1.0;
		vec2 suv = vec2(uv.x, clamp(uv.y - side_sign * half_gap, 0.0, 1.0));

		// 1. Deep midnight obsidian -> coastal slate atmospheric base (instant Frame 1 look).
		vec3 base_dark = vec3(0.022, 0.032, 0.052);
		vec3 base_teal = vec3(0.048, 0.095, 0.138);
		vec3 col = mix(base_dark, base_teal, smoothstep(0.10, 0.95, suv.x) * (1.0 - suv.y * 0.45));

		// Subtle twilight horizon warmth on the right side before/under photo.
		float horizon_band = exp(-pow((suv.y - 0.55) * 6.5, 2.0)) * smoothstep(0.28, 0.92, suv.x);
		col += vec3(0.18, 0.095, 0.055) * horizon_band * 0.55;

		// 2. Stylized Xiamen Twin Towers & Yanwu Bridge highway wash (slow Ken Burns drift).
		if (bg_fade > 0.001) {
			float zoom = mix(1.065, 1.01, smoothstep(0.0, 1.0, progress)) + sin(time_sec * 0.25) * 0.004;
			vec2 pan = vec2(-0.045 + progress * 0.015, 0.012);
			vec2 img_uv = cover_uv(suv, viewport_size, tex_size, zoom, pan);
			vec3 img = texture(bg_tex, img_uv).rgb;

			// Cinematic cool-noir grade: crisp deep shadows + electric teal sea/tower highlights.
			float luma = dot(img, vec3(0.299, 0.587, 0.114));
			vec3 graded = mix(vec3(luma), img, 0.72);
			graded = pow(max(graded, vec3(0.0)), vec3(1.14));
			graded *= vec3(0.84, 0.96, 1.08);
			// Preserve glowing tower/bridge specular highlights.
			float hi = smoothstep(0.45, 0.95, luma);
			graded += vec3(0.06, 0.24, 0.28) * hi * 0.42;

			// Strong smooth editorial mask: deep dark on left for crisp white UI, vivid on right.
			float img_mask = smoothstep(0.04, 0.62, suv.x) * 0.88 + 0.10;
			col = mix(col, graded, bg_fade * img_mask);
		}

		// Editorial readability scrims (left text column + bottom telemetry dock + top rail).
		float left_scrim = 1.0 - smoothstep(0.14, 0.62, suv.x);
		col = mix(col, vec3(0.024, 0.033, 0.052), left_scrim * 0.84);
		float bot_scrim = smoothstep(0.62, 0.94, suv.y);
		col = mix(col, vec3(0.020, 0.028, 0.045), bot_scrim * 0.86);
		float top_scrim = 1.0 - smoothstep(0.0, 0.16, suv.y);
		col = mix(col, vec3(0.020, 0.028, 0.044), top_scrim * 0.68);

		// 3. 3D-projected perspective racing speed grid along the lower tarmac plane.
		float grid_mask = smoothstep(0.55, 0.72, suv.y) * smoothstep(0.99, 0.84, suv.y);
		if (grid_mask > 0.001) {
			float py = max(suv.y - 0.50, 0.015);
			float z_depth = 0.28 / py;
			float x_world = (suv.x - 0.56) * z_depth * 3.2;
			float scroll = time_sec * (1.8 + progress * 4.2);

			float gx = abs(fract(x_world * 0.65) - 0.5);
			float gz = abs(fract(z_depth * 0.55 - scroll) - 0.5);
			float line_x = smoothstep(0.036, 0.008, gx);
			float line_z = smoothstep(0.055, 0.012, gz);
			float persp_fade = exp(-z_depth * 0.16);
			float grid_val = max(line_x * 0.65, line_z * 0.90) * persp_fade * grid_mask;
			col += vec3(0.24, 0.78, 0.80) * grid_val * 0.22;
		}

		// 4. Twin sweeping diagonal studio light beams (echoes dark hangar spotlights).
		float diag1 = (suv.x * 0.82 + suv.y * 0.56) - (0.62 + sin(time_sec * 0.42) * 0.20);
		float beam1 = exp(-diag1 * diag1 * 34.0);
		float diag2 = (suv.x * 0.76 + suv.y * 0.64) - (1.02 + cos(time_sec * 0.31) * 0.18);
		float beam2 = exp(-diag2 * diag2 * 48.0);
		col += vec3(0.32, 0.84, 0.82) * beam1 * 0.075;
		col += vec3(0.80, 0.92, 1.00) * beam2 * 0.045;

		// 5. High-speed kinetic racing light streaks darting horizontally across right-center.
		float streak_accum = 0.0;
		float streak_warm = 0.0;
		for (int i = 0; i < 6; i++) {
			float fi = float(i);
			float y_lane = 0.18 + hash11(fi * 17.31 + 2.1) * 0.64;
			float spd = (0.55 + hash11(fi * 9.73 + 5.4) * 0.95) * (1.0 + progress * 1.45);
			float phase = fract(1.0 - time_sec * spd + hash11(fi * 31.7));
			float dx = suv.x - (phase * 1.5 - 0.25);
			// Sharp leading head on left, long sleek tapering tail to the right.
			float tail = smoothstep(0.28, 0.0, dx) * smoothstep(-0.02, 0.005, dx);
			float dy = abs(suv.y - y_lane) * viewport_size.y;
			float line_h = exp(-dy * 0.95);
			float intensity = tail * line_h * (0.28 + 0.35 * smoothstep(0.18, 0.75, suv.x));
			if (i == 4) {
				streak_warm += intensity;
			} else {
				streak_accum += intensity;
			}
		}
		col += vec3(0.42, 0.92, 0.88) * streak_accum * 0.62;
		col += vec3(0.98, 0.56, 0.22) * streak_warm * 0.52;

		// 6. Subtle sweeping horizontal telemetry scanner wave + fine scanline texture.
		float scan_y = fract(time_sec * 0.28);
		float scan_wave = exp(-abs(suv.y - scan_y) * 58.0) * smoothstep(0.25, 0.85, suv.x);
		col += vec3(0.38, 0.88, 0.84) * scan_wave * 0.085;

		float scanlines = 0.975 + 0.025 * sin(suv.y * viewport_size.y * 1.5);
		col *= scanlines;

		// Subtle corner vignette for crisp focus.
		vec2 vc = (suv - vec2(0.5)) * vec2(1.18, 1.32);
		float vig = 1.0 - dot(vc, vc) * 0.34;
		col *= clamp(vig, 0.58, 1.0);

		// 7. Ignition ready flash along center horizon line before shutter opens.
		if (ready_flash > 0.001) {
			float center_seam = exp(-abs(uv.y - 0.5) * viewport_size.y * 0.22);
			float center_halo = exp(-abs(uv.y - 0.5) * viewport_size.y * 0.032);
			col += vec3(0.85, 0.99, 1.0) * center_seam * ready_flash * 1.15;
			col += vec3(0.32, 0.88, 0.84) * center_halo * ready_flash * 0.42;
		}

		// 8. Luminous razor-sharp laser edge along the two retreating shutter blades.
		if (reveal_split > 0.0005) {
			float edge_px = max(dist_mid - half_gap, 0.0) * viewport_size.y;
			float edge_fade = 1.0 - smoothstep(0.76, 1.0, reveal_split);
			float core_line = exp(-edge_px * 0.62);
			float outer_glow = exp(-edge_px * 0.075);
			col += vec3(0.94, 1.0, 1.0) * core_line * 1.25 * edge_fade;
			col += vec3(0.36, 0.89, 0.85) * outer_glow * 0.55 * edge_fade;
		}

		COLOR = vec4(col, 1.0);
	}
}
