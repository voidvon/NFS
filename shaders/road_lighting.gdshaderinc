// The driving surface receives light directly. A flat quad attached to the
// suspension would disappear uphill and float over the road downhill.
uniform float lamps : hint_range(0.0, 1.0) = 0.0;
uniform float sheen : hint_range(0.0, 1.0) = 0.0;
uniform int light_count = 0;
uniform vec4 light_origins[6]; // world position, distance to bumper
uniform vec4 light_axes[6];    // forward XZ, brightness, brake
varying vec3 road_position;

void vertex() {
	road_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Keep a broad sun or moon highlight on dry asphalt. Leave headroom
// for the smoother wheel paths without washing out the surrounding grit.
float asphalt_roughness() {
	return mix(0.83, 0.73, sheen);
}

float asphalt_specular() {
	return mix(0.25, 0.35, sheen);
}

float street_light(float lateral, vec2 sides) {
	// Independently feather both sides through the centre lane. At open
	// junctions only the side with an actual lantern contributes.
	vec2 dx = vec2(lateral + 0.65, lateral - 0.65);
	vec2 across = 1.0 - smoothstep(vec2(0.0), vec2(1.28), abs(dx));
	return dot(across, smoothstep(vec2(0.0), vec2(1.0), sides));
}

vec3 road_light(vec3 albedo, float street) {
	vec3 light = vec3(1.0, 0.59, 0.27) * street * 1.02;
	for (int i = 0; i < light_count; i++) {
		vec3 offset = road_position - light_origins[i].xyz;
		vec4 axis = light_axes[i];
		float z = dot(offset.xz, axis.xy);
		float x = abs(dot(offset.xz, vec2(-axis.y, axis.x)));
		float d = abs(z) - light_origins[i].w;
		if (d < -0.45 || d > 44.0 || x > 10.5) { continue; }
		// Allow for gradients, but reject decks above/below the car.
		float height = abs(offset.y) - 0.085 * max(d, 0.0);
		float gain = axis.z * (1.0 - smoothstep(0.55, 2.0, height));
		if (z > 0.0) {
			// Two dipped beams merge into a wide, cooler band down the road.
			float width = min(1.35 + 0.34 * d, 8.3);
			float side = abs(x - (0.67 + 0.032 * d));
			float beam = 1.0 - smoothstep(0.06 * width, width, side);
			float reach = 1.0 - smoothstep(5.0, 22.0 + 22.0 * axis.z, d);
			beam *= smoothstep(-0.25, 1.55, d) * reach;
			light += vec3(0.68, 0.85, 1.0) * (gain * beam * 1.68);
		} else if (d < 6.0) {
			float side = abs(x - 0.68);
			float spread = 0.91 + 0.32 * d;
			float tail = 1.0 - smoothstep(0.0, spread, side);
			tail *= smoothstep(-0.45, 0.42, d) * (1.0 - smoothstep(0.38, 4.1 + 1.9 * axis.w, d));
			light += vec3(1.0, 0.031, 0.012) * (gain * tail * (1.02 + 2.1 * axis.w));
		}
	}
	// Keep painted lines legible under overlapping beams on the starting grid.
	return min(albedo, vec3(OUTPUT_IS_SRGB ? 0.49 : 0.24)) * min(light, vec3(4.0))
		* (lamps * (OUTPUT_IS_SRGB ? 0.47 : 1.0));
}
