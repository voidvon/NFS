shader_type spatial;
render_mode depth_draw_opaque, cull_back, specular_schlick_ggx;

// Linear coverage, not colour: wall / stone / glazing / metal. One UV unit
// is one bay by one complete storey, also used to key the rooms at night.
uniform sampler2DArray bay : filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D plaster : filter_linear_mipmap, repeat_enable;
uniform sampler2D brick : filter_linear_mipmap, repeat_enable;
uniform sampler2D stone : filter_linear_mipmap, repeat_enable;
uniform sampler2D hangar : filter_linear_mipmap, repeat_enable;
uniform vec4 glass_palette[8];
uniform vec3 trim_palette[8];
uniform float night_factor = 0.0;
varying flat vec4 pane;
varying flat vec3 trim;
varying float seed;

float hash21(vec2 p) {
	p = fract(p * vec2(0.1031, 0.11369));
	p += dot(p, p.yx + 19.19);
	return fract((p.x + p.y) * p.x);
}

void vertex() {
	int layer = int(UV2.x + 0.5);
	pane = glass_palette[layer];
	trim = trim_palette[layer];
	// Each wall has a flat normal; adjacent faces shouldn't mirror the same
	// pattern of lit rooms. Keep the seed independent of camera and time.
	seed = dot(floor(COLOR.rgb * 128.0), vec3(1.13, 1.71, 2.37)) + dot(NORMAL.xz, vec2(23.0, 41.0));
}

void fragment() {
	vec4 mask = texture(bay, vec3(UV, UV2.x));
	vec3 glazing = pane.rgb;
	vec2 cell = floor(UV);
	vec2 pixels = fwidth(UV);
	float detail = 1.0 - smoothstep(0.14, 0.65, max(pixels.x, pixels.y));
	float room = hash21(cell + vec2(seed, seed * 0.37));
	float level = hash21(vec2(cell.y, seed));
	vec2 local = fract(UV);
	float blind = smoothstep(0.19, 0.24, room - local.y * 0.92) * detail;

	// Use the existing brick, stucco or concrete grain without baking the
	// building's palette into a new texture. Alpha carries street-level shade.
	vec2 p = UV * vec2(1.45, 1.8);
	float grain;
	if (UV2.y < 0.5) {
		grain = texture(plaster, p).r;
	} else if (UV2.y < 1.5) {
		grain = texture(brick, p).r;
	} else if (UV2.y < 2.5) {
		grain = texture(stone, p).r;
	} else {
		grain = texture(hangar, p).r;
	}
	// Damp masonry below sills, stronger on the unglazed lower storeys.
	float rain = smoothstep(0.71, 0.85, local.y) * (1.0 - smoothstep(0.85, 1.0, local.y));
	float drip = 1.0 - smoothstep(0.01, 0.09, abs(abs(local.x - 0.5) - 0.33));
	vec3 wall = COLOR.rgb * (0.18 + 1.15 * grain) * (1.0 - rain * drip * detail * 0.32);
	vec3 metal = mix(glazing, wall, 0.22) * 0.57;
	vec3 frame = wall * mask.r + trim * mask.g + metal * mask.a;
	// A vertical window reflects ground at the bottom and sky above the
	// horizon. Keep this gradient continuous across neighbouring floors.
	float altitude = -(INV_VIEW_MATRIX * vec4(VIEW, 0.0)).y;
	float sky = smoothstep(-0.03, 0.28, altitude);
	float grazing = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	vec3 glass = glazing * (0.31 + 0.35 * level + 0.78 * sky + (room - 0.5) * 0.54 * detail);
	// The lintel darkens the upper reveal. Catch cool sky on the exposed glass.
	float reveal = smoothstep(0.18, 0.58, local.y);
	glass *= 1.0 - 0.32 * (1.0 - reveal) * detail;
	glass += vec3(0.145, 0.127, 0.095) * blind * (0.6 + level);
	glass += vec3(0.058, 0.102, 0.142) * sky * (0.6 + grazing * grazing);
	float base = smoothstep(0.56, 0.71, COLOR.a);
	ALBEDO = (frame + glass * mask.b) * COLOR.a * mix(vec3(0.62, 0.68, 0.73), vec3(1.0), base);
	ROUGHNESS = 0.83 - mask.b * 0.57 - mask.a * 0.24;
	METALLIC = mask.b * 0.43 + mask.a * 0.24;
	SPECULAR = 0.26 + mask.b * 0.31;

	if (night_factor > 0.005) {
		float occupancy = 0.13 + 0.28 * level;
		float warm = hash21(cell * 1.7 + vec2(7.3, seed));
		vec3 lamp = mix(vec3(0.57, 0.75, 1.0), vec3(1.0, 0.63, 0.30), smoothstep(0.13, 0.64, warm));
		float lit = step(1.0 - occupancy, fract(room * 3.73 + 0.19));
		float intensity = mix(0.32 * occupancy, lit * (0.28 + warm * 0.55), detail);
		// Warm spill at the ceiling and dimmer interiors behind drawn blinds.
		float interior = (1.0 - blind * 0.63) * (1.0 + (0.5 - local.y) * detail * 0.86);
		EMISSION = lamp * intensity * interior * mask.b * pane.a * night_factor * COLOR.a;
	}
}
