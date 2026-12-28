shader_type spatial;
render_mode unshaded;

uniform vec2 board_size;
uniform bool two_way = false;
uniform float lights : hint_range(0.0, 1.0);

varying vec2 panel;
varying float face;

void vertex() {
	panel = VERTEX.xy / board_size;
	face = NORMAL.z;
}

void fragment() {
	vec3 color = vec3(0.012, 0.019, 0.032);
	if (face > 0.5 || (two_way && face < -0.5)) {
		// Local coordinates keep the ink aligned on both faces of the box.
		vec2 p = panel;
		float y = abs(p.y);
		float x = p.x * 3.62 + y * 1.45 - 0.27;
		float index = clamp(floor(x + 0.5), -1.0, 1.0);
		float d = max(abs(x - index) - 0.285, (y - 0.383) * 1.65);
		float aa = clamp(fwidth(d) * 0.55, 0.002, 0.22);
		float arrow = 1.0 - smoothstep(-aa, aa, d);
		float rim = smoothstep(-0.056 - aa, -0.056 + aa, d);
		// Travelling highlight, with every arrow legible at minimum energy.
		float wave = 0.5 + 0.5 * cos(TIME * 4.5 - index * 2.0944);
		vec3 gold = mix(vec3(1.0, 0.32, 0.002), vec3(1.0, 0.71, 0.012), wave);
		vec3 ink = mix(gold, vec3(1.0, 0.9, 0.38), rim);
		float edge = max(abs(p.x) * 2.0 - 0.94, y - 0.44);
		float border = 1.0 - smoothstep(0.012, 0.012 + fwidth(edge), abs(edge - 0.018));
		color = mix(color, vec3(0.76, 0.36, 0.015), border);
		color = mix(color, ink * mix(1.2, 0.94, lights), arrow);
	}
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(color) : color;
}
