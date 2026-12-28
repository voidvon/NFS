shader_type canvas_item;
render_mode unshaded;

uniform vec2 focus = vec2(0.5, 0.45);
uniform float travel = 0.0;
uniform float wave = 1.0;
uniform float speed = 0.0;

// Each angular cell has its own offset, speed and width. Only evaluate the
// ray crossing this pixel, independent of the number of streaks on screen.
vec3 ray_seed(float cell) {
	vec3 p = fract(cell * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.xxy + p.yzz) * p.zyx);
}

vec2 streak(float lane, float pixel, float radius, float clock, float span) {
	vec3 seed = ray_seed(floor(lane));
	float phase = fract(clock * (0.73 + seed.z * 0.5) + seed.y);
	float head = 0.38 + phase * (0.64 + phase * 0.67);
	float t = (head - radius) / (span * (0.65 + seed.x * 0.55));
	float taper = smoothstep(0.0, 0.10, t) * (1.0 - smoothstep(0.10, 1.0, t));
	float width = (0.05 + 0.06 * seed.z) * (0.55 + 0.45 * taper);
	float d = abs(fract(lane) - 0.36 - seed.x * 0.28);
	// Thin tails cover less than a pixel. Widen the filter and conserve
	// brightness so they don't break into dots on small screens.
	float footprint = max(width, pixel * 1.25);
	float core = (1.0 - smoothstep(0.0, footprint, d)) * width / footprint;
	float glow = 1.0 - smoothstep(0.0, 3.25 * width, d);
	float fade = 1.0 - smoothstep(0.88, 1.0, phase);
	return vec2(core, glow) * taper * fade * (0.48 + 0.52 * seed.y);
}

void fragment() {
	float side = abs(UV.x - 0.5) * 2.0;
	vec2 dir = UV - focus;
	float slope = dir.y / max(2.0 * abs(dir.x), 0.2);
	float pixel = fwidth(slope);
	if (side < 0.36) {
		discard;
	}
	float radius = length(dir * vec2(2.0, 0.86));
	float lane = slope + (dir.x > 0.0 ? 13.5 : 4.0);
	float burst = 1.0 - smoothstep(0.2, 1.0, wave);
	float span = 0.30 + speed * 0.22 + burst * 0.15;
	vec2 rays = streak(lane * 30.0, pixel * 30.0, radius, travel, span);
	rays += 0.62 * streak(lane * 57.0, pixel * 57.0, radius, travel * 1.38, span * 0.65);

	// A single soft front runs out to the edges as the lens opens.
	float front = 1.0 - smoothstep(0.0, 0.22, abs(radius - (0.34 + wave * 1.16)));
	float mask = smoothstep(0.36, 0.78, side) * smoothstep(0.38, 0.95, radius);
	mask *= mix(0.56, 1.0, smoothstep(0.06, 0.44, UV.y));
	float rim = smoothstep(0.50, 1.0, side);
	float haze = rim * (0.32 + 0.13 * burst) + front * 0.38;
	float halo = rays.y * (0.44 + burst * 0.25);
	float core = rays.x * (0.90 + burst * 0.35);
	vec3 blue = mix(vec3(0.02, 0.42, 1.0), vec3(0.16, 0.22, 0.95), rim);
	vec3 tint = mix(blue, vec3(0.12, 0.86, 1.0), min(halo * 2.4 + front * 0.7, 1.0));
	tint = mix(tint, vec3(0.91, 1.0, 1.0), min(core * 1.65, 1.0));
	COLOR = vec4(tint, COLOR.a * mask * min(haze + halo + core, 1.0));
}
