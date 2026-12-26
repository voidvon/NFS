shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;

#include "res://shaders/xiamen_valley.gdshaderinc"

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 center;
uniform vec3 extent;
uniform bool blossom;
uniform bool needles;

varying vec3 crown_normal;
varying vec3 tint;
varying float cutout;

void vertex() {
	// Light both sides of each leaf card as part of the whole crown.
	vec3 p = (VERTEX - center) / max(extent, vec3(0.01));
	vec3 n = vec3(p.x, 0.68 + p.y * 0.66, p.z);
	crown_normal = MODELVIEW_NORMAL_MATRIX * n;
	float sky = smoothstep(-0.72, 0.95, p.y + length(p.xz) * 0.34);
	tint = COLOR.rgb * mix(vec3(0.36, 0.48, 0.55), vec3(1.02, 1.04, 0.91), sky);
	float d = distance(CAMERA_POSITION_WORLD, MODEL_MATRIX[3].xyz);
	mist_weight = valley_weight(MODEL_MATRIX[3].xyz, d);
	cutout = (needles ? 0.53 : 0.44) - smoothstep(24.0, 155.0, d) * 0.10;
}

void fragment() {
	vec4 leaf = texture(atlas, UV);
	ALPHA = leaf.a;
	ALPHA_SCISSOR_THRESHOLD = cutout;
	vec3 rgb = OUTPUT_IS_SRGB ? leaf.rgb * leaf.rgb : leaf.rgb;
	float value = dot(rgb, vec3(0.26, 0.64, 0.10));
	// Compress the baked yellow highlights and open up the very dark needles.
	vec3 hue = blossom ? vec3(1.52, 0.76, 0.68) : vec3(0.81, 1.04, 0.53);
	rgb = mix(rgb, hue * value, blossom ? 0.38 : 0.45);
	rgb = rgb / (1.0 + value * 1.55) + hue * (needles ? 0.035 : 0.012);
	rgb *= tint;
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(rgb) * 0.78 : rgb;
	FOG = vec4(valley_mist.rgb, mist_weight);
	NORMAL = normalize(crown_normal);
	ROUGHNESS = 1.0;
}
