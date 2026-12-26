shader_type canvas_item;

uniform vec2 fade_center = vec2(0.5, 0.5);
uniform vec2 fade_radii = vec2(0.47, 0.48);
uniform float fade_softness = 0.24;

void fragment() {
	vec4 tex = texture(TEXTURE, UV) * COLOR;
	vec2 d = (UV - fade_center) / max(fade_radii, vec2(0.001));
	float dist = length(d);
	float mask = 1.0 - smoothstep(1.0 - fade_softness, 1.0, dist);
	COLOR = vec4(tex.rgb, tex.a * mask);
}
