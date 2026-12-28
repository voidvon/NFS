// Only the material closest to the camera receives a non-zero world-space radius.
uniform vec4 pothole = vec4(0.0);

// Reuse the road's aggregate and wear samples. Return the recessed area for rain.
float asphalt_pothole(inout vec3 road, vec3 world, vec3 view_pos, float grit, float wear_noise, float pixel) {
	if (pothole.w <= 0.0) {
		return 0.0;
	}
	vec3 d = world - pothole.xyz;
	if (abs(d.y) > 0.65 || dot(d.xz, d.xz) > 3.24 * pothole.w * pothole.w) {
		return 0.0;
	}
	float fade = 1.0 - smoothstep(20.0 * 20.0, 31.0 * 31.0, dot(view_pos, view_pos));
	vec2 q = d.xz / pothole.w;
	// Vary the shear, fractured edges and crack direction with each pit's radius.
	vec2 seed = fract(pothole.w * vec2(117.0, 53.0)) - 0.5;
	vec2 shape = q + vec2(q.y * seed.x, q.x * seed.y) * 0.58;
	shape.x += 0.11 * abs(shape.y + seed.y);
	shape.y += seed.x * 0.36 * abs(shape.x - 0.25);
	float chipped = clamp(1.45 * grit + 0.85 * wear_noise, -0.19, 0.19);
	float r = length(shape) + chipped + 0.09 * abs(shape.x + shape.y * 0.65);
	float aa = clamp(pixel / pothole.w, 0.04, 0.38);
	float inside = 1.0 - smoothstep(0.94 - aa, 0.94 + aa, r);
	float lip = 1.0 - smoothstep(0.04, 0.13 + aa, abs(r - 1.04));
	float wall = smoothstep(0.50, 0.87, r) * inside;
	float crack = min(abs(shape.x + q.y * seed.y), abs(shape.y - q.x * seed.x)) + chipped * 0.42;
	float split = (1.0 - smoothstep(0.01, 0.035 + aa, abs(crack)))
		* (1.0 - smoothstep(1.0, 1.58, r)) * (1.0 - inside);
	// Broken aggregate along the rim and an occluded inner wall give depth at grazing angles.
	float shade = 1.0 - 0.44 * inside + lip * (0.24 + chipped)
		- wall * (0.14 + 0.25 * q.y) - 0.52 * split;
	road *= mix(1.0, max(0.12, shade), fade);
	return inside * fade;
}
