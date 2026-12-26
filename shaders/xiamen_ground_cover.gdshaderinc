#include "res://shaders/xiamen_valley.gdshaderinc"

uniform sampler2D tex_canopy : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

vec3 ground_cover(vec3 wp, vec3 turf, vec3 forest, float forest_mask, float grove, float crown, float dist) {
	// Two differently oriented projections keep the woods readable when the
	// first projection is nearly parallel to a steep hillside.
	vec2 warp = vec2(grove, crown) - 0.5;
	vec2 uv = (wp.xz + wp.y * vec2(0.42, -0.56)) * 0.021;
	vec2 blocks = (vec2(wp.z, -wp.x) + wp.y * vec2(0.92, 0.45)) * 0.0064;
	vec3 leaves = texture(tex_canopy, uv + warp * 0.095).rgb;
	vec3 woods = texture(tex_canopy, blocks + warp.yx * 0.025).rgb;
	float detail = dot(mix(leaves, woods, mix(0.23, 0.78, smoothstep(85.0, 630.0, dist))), vec3(0.28, 0.58, 0.14));
	detail = clamp(detail * (OUTPUT_IS_SRGB ? 2.6 : 8.1), 0.42, 1.65);
	float luma = dot(turf, vec3(0.26, 0.63, 0.11));
	turf = mix(turf, vec3(luma) * vec3(1.04, 0.98, 0.78), 0.14 + grove * 0.19);
	turf *= mix(vec3(0.86, 0.99, 0.94), vec3(1.13, 1.10, 0.88), crown);
	// Grass and exposed earth below the trees nearby, denser crowns on the skyline.
	float trees = forest_mask * mix(0.54, 0.93, smoothstep(32.0, 170.0, dist));
	forest = mix(forest, turf * 0.68, 0.18);
	forest *= mix(vec3(0.64, 0.77, 0.87), vec3(1.22, 1.08, 0.90), smoothstep(0.52, 1.25, detail));
	vec3 col = mix(turf, forest, trees);
	return col * mix(1.0, detail, 0.16 + 0.65 * trees);
}

// Break up continuous stone walls with broad gullies and small patches of
// scrub. Exposed rock remains on the steepest faces.
float exposed_rock(float slope, float cliff, float macro, float grove, float crown) {
	float cleft = smoothstep(0.33, 0.69, 0.42 * macro + 0.36 * grove + 0.22 * crown);
	float cover = (1.0 - smoothstep(0.37, 0.83, slope)) * cleft;
	return cliff * (1.0 - 0.86 * cover);
}
