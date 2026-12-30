shader_type spatial;
render_mode unshaded, depth_draw_never, cull_disabled;

#include "res://shaders/xiamen_panorama.gdshaderinc"

// The capture target reserves alpha for depth. A transparent viewport skips
// the engine sky, so draw the same panorama at the far plane.
void vertex() {
	POSITION = vec4(VERTEX.xy, -1.0, 1.0);
}
void fragment() {
	vec3 ray = (INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, 0.0, 1.0)).xyz;
	ALBEDO = panorama(mat3(INV_VIEW_MATRIX) * ray);
}
