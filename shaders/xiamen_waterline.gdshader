shader_type spatial;
render_mode depth_draw_never, shadows_disabled, specular_disabled;

varying float phase;
varying float fade;

void vertex() {
	vec3 centre = MODEL_MATRIX[3].xyz;
	phase = TIME * 2.2 + dot(centre.xz, vec2(0.13, 0.17));
	fade = 1.0 - smoothstep(85.0, 190.0, distance(centre, CAMERA_POSITION_WORLD));
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float radius = length(p);
	float swell = sin(phase + p.y * 11.0 + p.x * 2.0);
	float crest = sin(36.0 * radius - phase + 1.4 * swell);
	float foam = smoothstep(0.25, 1.0, crest) * (0.67 + 0.33 * swell);
	float edge = smoothstep(0.39, 0.69, radius) * (1.0 - smoothstep(0.71, 0.99, radius));
	ALBEDO = mix(vec3(0.012, 0.044, 0.052), vec3(0.72, 0.85, 0.83), foam);
	ALPHA = fade * edge * (0.25 + 0.34 * foam);
}
