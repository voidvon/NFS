shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform float power : hint_range(0.0, 1.0);
uniform float jet_length = 1.0;
uniform float phase;
uniform float kick = 0.0;
uniform bool is_backfire = false;
uniform sampler2D flow_tex : filter_linear_mipmap, repeat_enable;

varying float side;
varying float projected_length;
varying vec2 jet_coord;

void vertex() {
	vec3 root = MODELVIEW_MATRIX[3].xyz;
	vec3 axis = normalize(MODELVIEW_MATRIX[2].xyz);
	vec3 eye = normalize(-root);
	vec3 across = cross(axis, eye);
	float projection = length(across);
	across = projection > 0.0001 ? across / projection : vec3(1.0, 0.0, 0.0);
	side = sign(determinant(mat3(MODEL_MATRIX)));
	float x = (UV.x - 0.5) * 0.74;
	vec3 point;
	if (is_backfire) {
		projected_length = jet_length;
		jet_coord = vec2(x, mix(-0.28, jet_length, UV.y));
		point = root + axis * jet_coord.y + across * x;
	} else {
		// Keep a round glow at the nozzle even when looking straight up the pipe.
		// Extend the head in the view plane so it doesn't cut into the bumper.
		vec3 along = cross(eye, across);
		float reach = jet_length * (0.96 + 0.04 * sin(phase + side));
		projected_length = max(0.01, reach * projection);
		float row = UV.y * 2.0 - 1.0;
		// The three rows correspond to the glow, exhaust lip and plume tip.
		float y = row < 0.0 ? -0.24 : row * max(0.24, projected_length);
		jet_coord = vec2(x, y);
		float depth = mix(0.065, reach * dot(axis, eye), max(row, 0.0));
		point = root + across * x + along * jet_coord.y + eye * depth;
	}
	POSITION = PROJECTION_MATRIX * vec4(point, 1.0);
}

// Short orange lift-off flashes retain their own profile and timing.
vec3 backfire(vec2 coord) {
	float z = coord.y;
	float t = max(z / jet_length, 0.0);
	float x = coord.x / 0.37;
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
	vec3 outer = mix(vec3(1.0, 0.32, 0.04), vec3(0.92, 0.10, 0.01), t);
	vec3 plume = outer * aura + vec3(1.0, 0.70, 0.16) * exp(-dist*dist) + vec3(2.1, 1.68, 1.10) * core;
	return plume * base * tail + vec3(1.0, 0.44, 0.08) * glow * 0.78;
}

vec3 nitro(vec2 coord) {
	float t = clamp(coord.y / projected_length, 0.0, 1.0);
	float x = coord.x / ((0.057 + 0.027 * power) * (1.0 + 0.30 * kick));
	// Two stretched noise scales travel outwards. Opposite outlets sample different lanes.
	float travel = phase / TAU;
	vec2 uv = vec2(x * 0.23 + side * 0.16, t * 0.40 - travel * 0.14);
	float flow = texture(flow_tex, uv).r - 0.5;
	vec2 fine_uv = vec2(uv.x * 2.4 + flow * 0.16, t * 0.68 - travel * 0.18);
	float detail = texture(flow_tex, fine_uv).r - 0.5;
	float eddy = flow + 0.40 * detail;
	float spread = smoothstep(0.0, 0.64, t);
	float r = abs(x + spread * (0.09 * sin(t * 12.0 - phase * 0.5 + side) + 0.28 * flow));
	// The inner stream pinches between pressure peaks. Only its outer layer breaks up.
	float cell = sin(30.0 * t - 0.12 * phase + side + 1.5 * flow);
	float width = 0.61 + 0.43 * smoothstep(0.0, 0.18, t) - 0.78 * t + 0.10 * cell;
	float edge = r - width - eddy * (0.24 + 0.92 * spread);
	float gas = 1.0 - smoothstep(-0.56, 0.42, edge);
	float fade = smoothstep(-0.035, 0.018, coord.y) * (1.0 - smoothstep(0.34, 1.0, t));
	float core = exp(-4.6 * r*r) * (1.0 - smoothstep(0.02, 0.39, t + eddy * 0.13));
	float sheath = exp(-0.78 * r*r) * (0.64 + eddy * 0.4);
	vec3 fringe = mix(vec3(0.004, 0.045, 1.0), vec3(0.09, 0.002, 0.84), t);
	vec3 flame = fringe * (sheath + gas);
	flame += vec3(0.008, 0.63, 0.95) * gas * max(0.0, 1.0 - t + eddy * 0.7);
	flame += vec3(1.24, 1.5, 2.0) * core;
	flame += vec3(0.05, 0.46, 0.65) * exp(-7.0 * r*r) * (0.5 - 0.5 * cell);
	float d2 = dot(coord, coord);
	vec3 glow = vec3(0.015, 0.12, 1.0) * exp(-107.0 * d2) + vec3(0.85, 1.5, 2.0) * exp(-970.0 * d2);
	return flame * fade + glow;
}

void fragment() {
	if (is_backfire) {
		ALBEDO = backfire(jet_coord);
	} else {
		ALBEDO = nitro(jet_coord);
	}
	ALPHA = power;
}
