shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform vec3 tint;
uniform float intensity;
varying float facing;

void vertex() {
	// The halo faces the camera, but only emits through the front of the lens.
	vec3 centre = MODELVIEW_MATRIX[3].xyz;
	facing = smoothstep(0.02, 0.76, dot(normalize(-centre), normalize(MODELVIEW_MATRIX[2].xyz)));
	POSITION = PROJECTION_MATRIX * vec4(centre + vec3(VERTEX.xy, 0.0), 1.0);
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r2 = dot(p, p);
	float core = exp(-68.0 * r2);
	float halo = exp(-5.8 * r2);
	float streak = exp(-4.6 * p.x * p.x - 104.0 * p.y * p.y);
	ALBEDO = tint * (1.28 * core + 0.18 * halo + 0.29 * streak);
	ALPHA = intensity * facing;
}
