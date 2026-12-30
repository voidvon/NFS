shader_type canvas_item;
render_mode blend_premul_alpha;

uniform vec2 fade_center = vec2(0.5, 0.5);
uniform vec2 fade_radii = vec2(0.47, 0.48);
uniform float fade_softness = 0.24;

void fragment() {
	vec2 d = (UV - fade_center) / max(fade_radii, vec2(0.001));
	float dist = length(d);
	float mask = 1.0 - smoothstep(1.0 - fade_softness, 1.0, dist);
	// Fade only the premultiplied radar strokes. Empty pixels stay transparent.
	COLOR *= mask;
}
