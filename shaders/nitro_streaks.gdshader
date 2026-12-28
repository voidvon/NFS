shader_type canvas_item;
render_mode unshaded;

uniform vec2 focus = vec2(0.5, 0.45);
uniform float travel = 0.0;
uniform float front = 1.8;
uniform float burst = 0.0;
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
	if (side < 0.24) {
		discard;
	}
	float radius = length(dir * vec2(2.0, 0.86));
	float lane = slope + (dir.x > 0.0 ? 13.5 : 4.0);
	float span = 0.38 + speed * 0.28 + burst * 0.26;
	vec2 rays = streak(lane * 23.0, pixel * 23.0, radius, travel, span);
	rays += 0.75 * streak(lane * 61.0, pixel * 61.0, radius, travel * 1.38, span * 0.42);

	// A narrow refracting crest with a blue wake. The same ellipse drives
	// the lens pass, but the crest also works without it at low quality.
	float offset = length(dir * vec2(2.0, 1.55)) - front;
	float crest = 1.0 - smoothstep(0.0, 0.011, abs(offset));
	crest *= 1.0 - 0.75 * smoothstep(0.16, 0.55, abs(dir.y));
	float wake = 1.0 - smoothstep(0.0, 0.19, abs(offset + 0.065));
	float mask = smoothstep(0.24, 0.56, side);
	mask *= mix(0.40, 1.0, smoothstep(0.06, 0.42, UV.y));
	float rim = smoothstep(0.48, 1.0, side);
	rays *= smoothstep(0.30, 0.82, radius);
	float haze = rim * (0.29 + 0.10 * burst) + wake * 0.35;
	float halo = rays.y * (0.52 + burst * 0.24) + 0.28 * (1.0 - smoothstep(0.0, 0.053, abs(offset)));
	float core = rays.x * (1.12 + burst * 0.32) + crest * 0.45;
	vec3 blue = mix(vec3(0.01, 0.36, 1.0), vec3(0.12, 0.15, 0.85), rim);
	vec3 tint = mix(blue, vec3(0.06, 0.84, 1.0), min(halo * 2.2 + wake * 0.62, 1.0));
	tint = mix(tint, vec3(0.92, 1.0, 1.0), min(core * 1.55, 1.0));
	COLOR = vec4(tint, COLOR.a * mask * min(haze + halo + core, 1.0));
}
