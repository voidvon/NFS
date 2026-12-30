shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Based on Strada src/optics.js and src/reconstruct.js (resources/xiamen/strada/LICENSE.txt).
uniform sampler2D history : filter_linear, repeat_disable;
uniform mat4 previous_clip;
uniform mat4 previous_body;
uniform vec2 lens;
uniform vec2 offset;
uniform float carry;
uniform mat4 vehicle_from_view;
uniform vec3 half_bounds;

void fragment() {
	vec2 px = TEXTURE_PIXEL_SIZE;
	// Reconstruct on an unjittered grid. The sky uses rotation only (w = 0).
	vec2 tap = UV + offset * px;
	vec2 middle = (floor(tap / px) + 0.5) * px;
	vec4 raw = textureLod(TEXTURE, middle, 0.0);
	float depth = 0.25 * exp2(raw.a * 13.0);
	bool sky = raw.a > 0.99;
	vec3 ray = vec3((UV * vec2(2.0,-2.0) + vec2(-1.0,1.0)) * lens, -1.0);
	vec4 point = vec4(ray * depth, sky ? 0.0 : 1.0);
	vec3 local = (vehicle_from_view * point).xyz;
	bool body = all(lessThan(abs(local), half_bounds));
	vec4 prev = body ? previous_body * point : previous_clip * point;
	vec2 old = prev.xy / max(0.0001, prev.w) * vec2(0.5,-0.5) + 0.5;
	vec4 then = textureLod(history, old, 0.0);
	// Clip history to the current neighbourhood before depth rejection.
	vec3 n = textureLod(TEXTURE, middle + vec2(0.0, px.y), 0.0).rgb;
	vec3 s = textureLod(TEXTURE, middle - vec2(0.0, px.y), 0.0).rgb;
	vec3 e = textureLod(TEXTURE, middle + vec2(px.x, 0.0), 0.0).rgb;
	vec3 w = textureLod(TEXTURE, middle - vec2(px.x, 0.0), 0.0).rgb;
	vec3 lo = min(raw.rgb, min(min(n, s), min(e, w)));
	vec3 hi = max(raw.rgb, max(max(n, s), max(e, w)));
	vec3 center = (lo + hi) * 0.5;
	vec3 radius = (hi - lo) * 0.523 + 0.012;
	vec3 d = then.rgb - center;
	vec3 axis = abs(d) / radius;
	float peak = max(max(axis.x, axis.y), axis.z);
	vec3 prior = center + d / max(1.0, peak);
	float expected = sky ? 1.0 : log2(max(0.35, prev.w) * 4.0) / 13.0;
	float motion = length((old - UV) / px);
	float edge_history = (1.0 - smoothstep(0.5, 4.0, motion)) * 0.68;
	float trust = mix(1.0, edge_history, smoothstep(0.009, 0.078, abs(expected - then.a)));
	trust *= smoothstep(0.0, 0.015, min(min(old.x, 1.0-old.x), min(old.y, 1.0-old.y)));
	trust *= 1.0 - 0.6 * smoothstep(1.5, 4.0, peak);
	if (prev.w < 0.01) { trust = 0.0; }
	float weight = carry * trust * (1.0 - 0.26 * smoothstep(2.0, 14.0, motion));
	vec3 linear = textureLod(TEXTURE, tap, 0.0).rgb;
	vec2 delta = (tap - middle) / px;
	float near_sample = exp2(-6.23 * dot(delta, delta));
	float valid = smoothstep(0.0, 0.45, carry);
	vec3 current = mix(linear, raw.rgb, (0.1 + 0.90 * near_sample) * trust * valid);
	weight *= 1.15 - 0.31 * near_sample;
	if (body) { weight *= 0.91; }
	COLOR = vec4(mix(current, prior, weight), raw.a);
}
