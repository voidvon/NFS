shader_type spatial;

uniform float lights : hint_range(0.0, 1.0);

void fragment() {
	// Vertex alpha labels the opaque parts of a single shared mesh.
	float lens = step(0.75, COLOR.a);
	float marker = step(0.25, COLOR.a) - lens;
	ALBEDO = OUTPUT_IS_SRGB ? COLOR.rgb : COLOR.rgb * COLOR.rgb;
	METALLIC = 0.44 * (1.0 - lens);
	ROUGHNESS = 0.48 - 0.15 * lens;
	vec3 glow = vec3(1.0, 0.80, 0.54) * lens + vec3(0.03, 0.32, 0.46) * marker;
	EMISSION = glow * lights * (OUTPUT_IS_SRGB ? 0.93 : 2.1);
}
