shader_type spatial;

uniform sampler2D atlas : source_color, filter_linear_mipmap_anisotropic;
uniform float lights : hint_range(0.0, 1.0);
varying float lantern;

void vertex() {
	// Only the two glass cylinders of streetlamp_modern, in unscaled model space.
	lantern = float(abs(VERTEX.z) > 1.1 && VERTEX.y > 7.11 && VERTEX.y < 8.50);
}

void fragment() {
	vec3 paint = texture(atlas, UV).rgb;
	float glass = lantern * smoothstep(0.08, 0.55, paint.g);
	ALBEDO = paint;
	METALLIC = 0.38 * (1.0 - glass);
	ROUGHNESS = mix(0.59, 0.37, glass);
	EMISSION = vec3(1.0, 0.72, 0.39) * glass * lights * (OUTPUT_IS_SRGB ? 0.68 : 1.6);
}
