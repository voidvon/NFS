// The driving surface receives light directly. A flat quad attached to the
// suspension would disappear uphill and float over the road downhill.
uniform float lamps : hint_range(0.0, 1.0) = 0.0;
uniform float sheen : hint_range(0.0, 1.0) = 0.0;
uniform float rain_wetness : hint_range(0.0, 1.0) = 0.0;
uniform float rain_ripple_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec3 rain_sky_zenith : source_color = vec3(0.18, 0.22, 0.32);
uniform vec3 rain_sky_horizon : source_color = vec3(0.46, 0.44, 0.50);
uniform int light_count = 0;
uniform vec4 light_origins[6]; // world position, distance to bumper
uniform vec4 light_axes[6];    // forward XZ, brightness, brake
uniform vec2 car_half_extents[6]; // half width and half length in meters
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

// Precision-safe 2D hash (WebGL 2 / GLSL ES 3.0 friendly, no trig precision banding).
vec3 _rain_hash32(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yxz + 33.33);
	return fract((p3.xxy + p3.yzz) * p3.zyx);
}

// Single-octave expanding raindrop ring slope in world XZ (zero texture reads).
vec2 _rain_ripple_layer(vec2 wp, float t) {
	vec2 cell = floor(wp);
	vec2 f = fract(wp);
	vec3 h = _rain_hash32(cell);
	float life = fract(t * (0.85 + 0.45 * h.z) + h.x * 5.71);
	vec2 center = 0.24 + 0.52 * h.xy;
	vec2 d = f - center;
	float dist = length(d);
	float radius = life * 0.44;
	float band = dist - radius;
	float env = exp(-band * band * 260.0) * (1.0 - life) * smoothstep(0.0, 0.10, life);
	float wave = sin(band * 52.0) * env;
	return (d / max(dist, 0.001)) * wave;
}

// Near-camera puddle ripple slope perturbation (auto-skipped beyond 36 m for zero far cost).
vec2 rain_puddle_slope(vec2 wp_xz, float puddle_mask, float cam_dist) {
	if (rain_ripple_strength <= 0.01 || puddle_mask <= 0.12 || cam_dist > 36.0) {
		return vec2(0.0);
	}
	float fade = (1.0 - smoothstep(14.0, 36.0, cam_dist)) * puddle_mask * rain_ripple_strength;
	vec2 s = _rain_ripple_layer(wp_xz * 0.62, TIME * 1.35);
	s += _rain_ripple_layer(wp_xz * 0.94 + vec2(11.3, 7.1), TIME * 1.65 + 0.43) * 0.72;
	return s * (0.14 * fade);
}

// Analytical sky & horizon sheen mirrored inside wet asphalt and puddles (zero SSR / extra passes).
vec3 rain_sky_reflection(vec3 view_dir, vec3 norm_view, mat4 inv_view, float puddle, float wet) {
	if (wet <= 0.001) {
		return vec3(0.0);
	}
	float ndotv = clamp(dot(norm_view, view_dir), 0.0, 1.0);
	float fresnel = 0.04 + 0.96 * pow(1.0 - ndotv, 4.2);
	vec3 r_view = reflect(-view_dir, norm_view);
	vec3 r_world = normalize((inv_view * vec4(r_view, 0.0)).xyz);
	float sky_t = smoothstep(0.0, 0.55, max(r_world.y, 0.0));
	vec3 sky_col = mix(rain_sky_horizon, rain_sky_zenith, sky_t);
	// Keep contrast rich: puddles reflect clearly while damp aggregate stays dark and gritty.
	float refl_mask = wet * (0.055 + 0.56 * puddle);
	float srgb_scale = OUTPUT_IS_SRGB ? 0.52 : 1.0;
	return sky_col * (fresnel * refl_mask * 0.46 * srgb_scale);
}

float street_light(float lateral, vec2 sides) {
	// Independently feather both sides through the centre lane. At open
	// junctions only the side with an actual lantern contributes.
	vec2 dx = vec2(lateral + 0.65, lateral - 0.65);
	vec2 across = 1.0 - smoothstep(vec2(0.0), vec2(1.28), abs(dx));
	return dot(across, smoothstep(vec2(0.0), vec2(1.0), sides));
}

vec3 road_light_ex(vec3 albedo, float street, float puddle, float wet, float outdoors, out float visibility) {
	float street_wet_boost = 1.0 + wet * (0.22 + 0.72 * puddle);
	// Keep unlit junctions readable, especially where the wet film darkens the asphalt.
	vec3 light = vec3(0.68, 0.80, 1.0) * (outdoors * (0.12 + wet * 0.20));
	light += vec3(1.0, 0.73, 0.45) * street * street_wet_boost;
	vec3 specular_glint = vec3(1.0, 0.76, 0.50) * (street * wet * puddle * 0.22);
	float contact = 0.0;
	for (int i = 0; i < light_count; i++) {
		vec3 offset = road_position - light_origins[i].xyz;
		vec4 axis = light_axes[i];
		float z = dot(offset.xz, axis.xy);
		float x = abs(dot(offset.xz, vec2(-axis.y, axis.x)));
		float d = abs(z) - light_origins[i].w;
		// Test before rejecting pixels behind the bumpers. Fade across height
		// changes and at the AI draw limit, without dimming nearby AI shadows.
		vec2 radii = car_half_extents[i] + vec2(0.58, 0.50);
		if (abs(z) < radii.y && x < radii.x) {
			// A cubic profile covers the tires and tapers at both bumpers.
			// The shadow fades continuously from one dark center.
			vec2 p = vec2(x, abs(z)) / radii;
			float radius3 = dot(p * p, p);
			float shadow = 0.87 * (1.0 - smoothstep(0.04, 1.0, radius3));
			float fade = (1.0 - smoothstep(0.50, 1.20, abs(offset.y))) * smoothstep(0.0, 0.56, axis.z);
			contact = max(contact, shadow * fade);
		}
		if (d < -0.45 || d > 48.0 || x > 10.5) { continue; }
		// Allow for gradients, but reject decks above/below the car.
		float height = abs(offset.y) - 0.085 * max(d, 0.0);
		float gain = axis.z * (1.0 - smoothstep(0.55, 2.0, height));
		if (z > 0.0) {
			// Two dipped beams merge into a wide, cooler band down the road.
			float width = min(1.35 + 0.34 * d, 8.3);
			float side = abs(x - (0.67 + 0.032 * d));
			float beam = 1.0 - smoothstep(0.06 * width, width, side);
			float reach = 1.0 - smoothstep(5.0, 22.0 + 22.0 * axis.z + 5.0 * wet, d);
			beam *= smoothstep(-0.25, 1.55, d) * reach;
			vec3 hcol = vec3(0.68, 0.85, 1.0) * (gain * beam * 1.62);
			light += hcol;
			if (wet > 0.001) {
				// Crisp elongated wet-road headlight streak inside puddles (soft-clamped to prevent washout).
				float streak = (1.0 - smoothstep(0.0, 0.64 + 0.035 * d, side)) * reach * smoothstep(-0.15, 0.9, d);
				specular_glint += vec3(0.72, 0.86, 1.0) * (gain * streak * wet * (0.16 + 0.56 * puddle));
			}
		} else if (d < (6.0 + 4.8 * wet)) {
			float side = abs(x - 0.68);
			float spread = 0.91 + 0.32 * d;
			float tail = 1.0 - smoothstep(0.0, spread, side);
			float tail_reach = 1.0 - smoothstep(0.38, 4.1 + 1.9 * axis.w + 4.2 * wet, d);
			tail *= smoothstep(-0.45, 0.42, d) * tail_reach;
			float brake_gain = 1.02 + 2.1 * axis.w;
			light += vec3(1.0, 0.031, 0.012) * (gain * tail * brake_gain);
			if (wet > 0.001) {
				// Signature arcade wet-road taillight reflection streak!
				float tstreak = (1.0 - smoothstep(0.0, 0.46 + 0.075 * d, side)) * tail_reach * smoothstep(-0.35, 0.35, d);
				specular_glint += vec3(1.0, 0.075, 0.035) * (gain * tstreak * brake_gain * wet * (0.20 + 0.72 * puddle));
			}
		}
	}
	// Apply after all light contributions, including other cars and wet reflections.
	visibility = 1.0 - contact * smoothstep(0.02, 0.42, lamps);
	if (OUTPUT_IS_SRGB) { visibility = sqrt(visibility); }
	// Keep painted lines legible and prevent whiteout when multiple wet car beams overlap.
	float srgb_scale = OUTPUT_IS_SRGB ? 0.47 : 1.0;
	vec3 diffuse_em = min(albedo, vec3(OUTPUT_IS_SRGB ? 0.49 : 0.24)) * min(light, vec3(3.6))
		* (lamps * srgb_scale);
	vec3 soft_spec = specular_glint / (vec3(1.0) + specular_glint * 0.68);
	vec3 spec_em = soft_spec * (lamps * srgb_scale * 1.15);
	return diffuse_em + spec_em;
}
