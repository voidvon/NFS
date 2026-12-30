shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform bool scaled;
uniform sampler2D resolved : filter_linear, repeat_disable;

void fragment() {
	vec2 step_uv = 1.0 / vec2(textureSize(resolved, 0));
	vec3 c = texture(resolved, UV).rgb;
	vec3 average = texture(resolved, UV + step_uv * vec2(-0.65, 0.65)).rgb
		+ texture(resolved, UV - step_uv * vec2(-0.65, 0.65)).rgb
		+ texture(resolved, UV + step_uv * 0.65).rgb
		+ texture(resolved, UV - step_uv * 0.65).rgb;
	c += clamp((c - average * 0.25) * 0.22, vec3(-0.022), vec3(0.022));
	// Native capture avoids the two-bit alpha of the scaled GL buffer.
	// Approximate its brighter display midtones after resolving.
	if (scaled) {
		float value = dot(c, vec3(0.25, 0.65, 0.10));
		float lift = 0.145 * smoothstep(0.10, 0.40, value) * (1.0 - smoothstep(0.47, 0.88, value));
		c += lift * mix(vec3(1.0), clamp(c / max(value, 0.15), vec3(0.0), vec3(1.1)), 0.42);
	}
	COLOR = vec4(c, 1.0);
}
