// Writing FOG replaces the renderer's exponential fog. Use the scene colour
// and density, with a low mist layer and clearer air above the ridges.
uniform vec4 valley_mist : source_color = vec4(0.74, 0.87, 0.96, 0.00058);
varying float mist_weight;

float valley_weight(vec3 wp, float d) {
	float ridge = smoothstep(30.0, 165.0, wp.y);
	float bank = smoothstep(7.0, 32.0, wp.y) * (1.0 - ridge);
	float density = 1.0 + (0.48 * bank - 0.22 * ridge) * smoothstep(80.0, 440.0, d);
	density *= mix(0.82, 1.15, smoothstep(110.0, 1150.0, d));
	return 1.0 - exp(-d * valley_mist.a * density);
}
