shader_type spatial;
render_mode depth_draw_opaque, cull_back, specular_schlick_ggx;

// Linear coverage, not colour: wall / stone / glazing / metal. One UV unit
// is one bay by one complete storey, also used to key the rooms at night.
uniform sampler2D bay : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D masonry : filter_linear_mipmap, repeat_enable;
uniform vec3 glazing : source_color;
uniform vec3 trim : source_color;
uniform float night_factor = 0.0;
uniform float interior_light = 1.0;
varying float seed;

float hash21(vec2 p) {
	p = fract(p * vec2(0.1031, 0.11369));
	p += dot(p, p.yx + 19.19);
	return fract((p.x + p.y) * p.x);
}

void vertex() {
	// Each wall has a flat normal; adjacent faces shouldn't mirror the same
	// pattern of lit rooms. Keep the seed independent of camera and time.
	seed = dot(floor(COLOR.rgb * 128.0), vec3(1.13, 1.71, 2.37)) + dot(NORMAL.xz, vec2(23.0, 41.0));
}

void fragment() {
	vec4 mask = texture(bay, UV);
	vec2 cell = floor(UV);
	vec2 pixels = fwidth(UV);
	float detail = 1.0 - smoothstep(0.14, 0.65, max(pixels.x, pixels.y));
	float room = hash21(cell + vec2(seed, seed * 0.37));
	float level = hash21(vec2(cell.y, seed));
	float blind = smoothstep(0.42, 0.47, room - fract(UV.y) * 0.83) * detail;

	// Use the existing brick, stucco or concrete grain without baking the
	// building's palette into a new texture. Alpha carries street-level shade.
	float grain = texture(masonry, UV * vec2(1.45, 1.8)).r;
	vec3 wall = COLOR.rgb * (0.18 + 1.15 * grain);
	vec3 metal = mix(glazing, wall, 0.22) * 0.57;
	vec3 frame = wall * mask.r + trim * mask.g + metal * mask.a;
	// A vertical window reflects ground at the bottom and sky above the
	// horizon. Keep this gradient continuous across neighbouring floors.
	float altitude = -(INV_VIEW_MATRIX * vec4(VIEW, 0.0)).y;
	float sky = smoothstep(0.01, 0.38, altitude);
	vec3 glass = glazing * (0.37 + 0.37 * level + 0.87 * sky + (room - 0.5) * 0.41 * detail);
	glass += vec3(0.095, 0.087, 0.070) * blind;
	ALBEDO = (frame + glass * mask.b) * COLOR.a;
	ROUGHNESS = 0.83 - mask.b * 0.57 - mask.a * 0.24;
	METALLIC = mask.b * 0.43 + mask.a * 0.24;
	SPECULAR = 0.26 + mask.b * 0.31;

	if (night_factor > 0.005) {
		float occupancy = 0.13 + 0.28 * level;
		float warm = hash21(cell * 1.7 + vec2(7.3, seed));
		vec3 lamp = mix(vec3(0.57, 0.75, 1.0), vec3(1.0, 0.63, 0.30), smoothstep(0.13, 0.64, warm));
		float lit = step(1.0 - occupancy, fract(room * 3.73 + 0.19));
		float intensity = mix(0.20 * occupancy, lit * (0.34 + warm * 0.42), detail);
		EMISSION = lamp * intensity * (1.0 - blind * 0.54) * mask.b * interior_light * night_factor * COLOR.a;
	}
}
