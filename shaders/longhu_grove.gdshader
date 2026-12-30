shader_type spatial;
render_mode depth_draw_always, depth_prepass_alpha, cull_disabled, diffuse_lambert_wrap, specular_disabled;

#include "res://shaders/xiamen_valley.gdshaderinc"

uniform sampler2D woodland : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D shrubs : source_color, filter_linear_mipmap_anisotropic;

varying vec3 crown_normal;
varying vec4 tint;
varying float shade;
varying float kind;
varying float distance_to_tree;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	float d = distance(CAMERA_POSITION_WORLD, root);
	kind = UV2.x;
	distance_to_tree = d;
	tint = COLOR;
	vec3 local = VERTEX;
	// Fold into the verge before the streaming cell releases the patch.
	VERTEX *= 1.0 - smoothstep(62.0, 108.0, d);
	float sky = UV2.y;
	shade = mix(0.63, 1.11, sky);
	crown_normal = MODELVIEW_NORMAL_MATRIX * NORMAL;
	if (d < 94.0) {
		vec3 wp = (MODEL_MATRIX * vec4(local, 1.0)).xyz;
		float time = TIME * 1.37;
		float phase = dot(wp.xz, vec2(0.24, 0.11));
		float gust = sin(time + phase) + 0.24 * sin(3.1 * time + wp.y + dot(root.xz, vec2(1.07, 0.74)));
		float wind = 0.044 * UV2.y * (1.0 - smoothstep(47.0, 94.0, d));
		VERTEX += normalize(transpose(mat3(MODEL_MATRIX)) * vec3(0.83, 0.0, 0.56)) * (gust * wind);
	}
	mist_weight = valley_weight(root, d);
}

void fragment() {
	vec4 tex = kind > 3.5 ? texture(shrubs, UV, 0.4) : texture(woodland, UV, 0.4);
	vec3 base = OUTPUT_IS_SRGB ? tex.rgb * tex.rgb : tex.rgb;
	float luma = dot(base, vec3(0.27, 0.65, 0.08));
	float mask = tex.a;
	if (kind > 4.5) {
		vec2 q = (fract(UV * 4.0) - vec2(0.5)) * 2.0;
		float radius = length(q);
		mask = 1.0 - smoothstep(0.73, 0.86, radius + 0.14 * cos(atan(q.y, q.x) * 5.0));
		vec3 petals = mix(vec3(1.0, 0.14, 0.26), vec3(1.0, 0.89, 0.61), tint.a);
		base = mix(vec3(1.0, 0.64, 0.15), petals, smoothstep(0.1, 0.33, radius));
	} else {
		vec3 green = mix(vec3(0.42, 0.84, 0.48), vec3(0.99, 1.17, 0.37), shade);
		base = mix(base, green * luma, 0.58) * tint.rgb * shade;
		base = base / (1.0 + luma * 0.67);
		BACKLIGHT = base * vec3(0.43, 0.38, 0.12);
	}
	// Keep the holes depth-free and blend the edges even without MSAA.
	float threshold = 0.51 - 0.19 * smoothstep(12.0, 124.0, distance_to_tree);
	if (mask < threshold - 0.08) {
		discard;
	}
	ALPHA = smoothstep(threshold - 0.16, threshold + 0.16, mask);
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(max(base, vec3(0.0))) * 0.83 : base;
	NORMAL = normalize(crown_normal);
	ROUGHNESS = 1.0;
	FOG = vec4(valley_mist.rgb, mist_weight);
}
