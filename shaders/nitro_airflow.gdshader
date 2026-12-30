shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled;

uniform float travel = 0.0;
uniform float half_width = 1.0;
uniform float slip = 0.0;
uniform float power = 0.0;
uniform bool opponent = false;

varying float energy;
varying float across;

void vertex() {
	// Three streams on each flank. Deflect air around the front fenders,
	// then let it peel away behind the car in the direction of relative wind.
	float side = (INSTANCE_ID % 2 == 0) ? -1.0 : 1.0;
	float lane = floor(float(INSTANCE_ID) * 0.5);
	float z = VERTEX.z * 5.0;
	float phase = z - travel;
	float bend = smoothstep(-3.8, -0.3, z);
	// Smooth the transition through z = 0 so lateral slip bends the strip
	// continuously instead of introducing a sharp corner at the doors.
	float wake = 0.5 * (z + sqrt(z * z + 2.25));
	float ripple = sin(phase * 0.54 + lane * 2.3 + side * 0.5);
	float lift = sin(phase * 0.69 + lane * 3.8 - side * 0.7);
	float x = half_width + 0.16 + 0.19 * lane + 0.43 * bend + 0.022 * wake * wake;
	x += (0.04 + 0.025 * wake) * ripple;
	float y = 0.69 - lane * 0.24 + 0.14 * bend - 0.029 * wake + (0.038 + 0.026 * wake) * lift;
	vec3 center = vec3(side * x - slip * wake, y, z);

	// Face the strip across the line of sight, leaving depth testing on.
	vec3 eye = -MODELVIEW_MATRIX[3].xyz * mat3(MODELVIEW_MATRIX);
	float radius = 0.20 - 0.045 * lane;
	float pulse = 0.5 + 0.5 * cos(phase * (0.68 + 0.13 * lane) + lane * 2.4 + side);
	float envelope = smoothstep(-3.6, 1.3, z) * (1.0 - smoothstep(3.3, 4.9, z));
	energy = power * envelope * (0.07 + pulse * pulse) * (1.0 - lane * 0.17);
	if (opponent) {
		// Short moving streaks sweep over the shoulders and into the wake.
		// Keep these in world space so other cars and barriers occlude them.
		if (INSTANCE_ID >= 6) {
			float band = lane - 3.0;
			float seed = fract(float(INSTANCE_ID) * 0.618034);
			float age = fract(travel * (0.093 + 0.026 * seed) + seed);
			float u = VERTEX.z * 0.5 + 0.5;
			float along = -4.0 + 8.0 * age + u * (1.6 + 1.5 * seed);
			float spread = smoothstep(-2.2, 5.0, along);
			float lateral = half_width + 0.09 + band * 0.10 + 0.69 * spread;
			center = vec3(side * lateral - slip * max(along, 0.0),
				1.18 - 0.25 * band + 0.12 * sin(seed * TAU + age * 2.0), along);
			radius = 0.087;
			float taper = smoothstep(0.0, 0.18, u) * (1.0 - smoothstep(0.18, 1.0, u));
			energy = power * taper * sin(PI * age) * 0.94;
		} else {
			radius *= 1.18;
			energy *= 1.32;
		}
		// Opponents can pass on either side, including in front-facing views.
		energy *= smoothstep(1.0, 3.0, length(eye - center));
	} else {
		// Fade any stream that swings too close to the lens in a broad slide.
		energy *= smoothstep(0.85, 2.05, eye.z - z);
		energy *= mix(0.28, 1.0, smoothstep(-1.0, 1.2, side * (center.x - eye.x)));
	}
	vec2 normal = vec2(center.y - eye.y, eye.x - center.x);
	normal /= max(length(normal), 0.001);
	across = VERTEX.x;
	VERTEX = center + vec3(normal * across * radius, 0.0);
}

void fragment() {
	float d = abs(across);
	float width = max(0.063, fwidth(across));
	float core = (1.0 - smoothstep(0.0, width, d)) * 0.063 / width;
	float halo = 1.0 - smoothstep(0.0, 0.85, d);
	vec3 light = vec3(0.005, 0.14, 0.62) * halo * halo;
	light += vec3(0.01, 0.86, 1.6) * (1.0 - smoothstep(0.0, 0.19, d));
	light += vec3(1.6, 2.3, 2.6) * core;
	ALBEDO = light * (OUTPUT_IS_SRGB ? 0.55 : 1.0);
	ALPHA = min(energy, 1.0);
}
