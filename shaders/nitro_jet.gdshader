shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform float power : hint_range(0.0, 1.0);
uniform float jet_length = 1.0;
uniform float phase;
varying float side;

void vertex() {
	// Face the camera across the jet, but keep its long axis on the exhaust.
	vec3 root = MODELVIEW_MATRIX[3].xyz;
	vec3 axis = normalize(MODELVIEW_MATRIX[2].xyz);
	vec3 across = cross(axis, normalize(-root));
	across = normalize(across + vec3(0.0001, 0.0, 0.0));
	side = sign(determinant(mat3(MODEL_MATRIX)));
	float along = mix(-0.28, jet_length, UV.y);
	vec3 point = root + axis * along + across * (UV.x - 0.5) * 0.74;
	POSITION = PROJECTION_MATRIX * vec4(point, 1.0);
}

void fragment() {
	float z = mix(-0.28, jet_length, UV.y);
	float t = max(z / jet_length, 0.0);
	float x = UV.x * 2.0 - 1.0;
	float wave = t * 31.0 - phase + side;
	float flicker = sin(wave) + 0.5 * sin(2.43 * wave + 1.7);
	float offset = x + t * 0.021 * flicker;
	float radius = (0.19 + 0.014 * flicker) * (1.0 - 0.86 * t);
	float dist = abs(offset) / radius;
	float base = smoothstep(-0.04, 0.02, z);
	float tail = 1.0 - smoothstep(0.26, 1.0, t);
	float glow = exp(-5.5 * x*x - 21.0 * z*z);
	float aura = exp(-0.24 * dist*dist);
	float core = exp(-2.2 * dist*dist) * (1.0 - smoothstep(0.0, 0.72, t));
	vec3 blue = mix(vec3(0.01, 0.15, 1.0), vec3(0.27, 0.015, 0.93), t);
	vec3 plume = blue * aura + vec3(0.05, 0.68, 1.0) * exp(-dist*dist);
	plume += vec3(1.2, 1.75, 2.0) * core;
	ALBEDO = plume * base * tail + vec3(0.03, 0.38, 1.0) * glow * 0.60;
	ALPHA = power;
}
