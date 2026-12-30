shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
uniform sampler2D botany : filter_linear_mipmap, repeat_disable;
varying float spray;

void vertex() {
	spray = CUSTOM0.x;
}

void fragment() {
	if (spray > 1.5 && texture(botany, vec2(UV.x, 1.0 - UV.y), 0.2).a < 0.42) {
		discard;
	}
	// Store reversed orthographic depth in RG. The clear colour is transparent.
	float z = FRAGCOORD.z * 255.0;
	ALBEDO = vec3(floor(z) / 255.0, fract(z), 0.0);
}
