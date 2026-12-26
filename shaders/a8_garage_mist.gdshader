shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// WebGL2 / gl_compatibility & Mobile safe soft volumetric drifting fog curtain
// with smooth depth-buffer intersection fade (zero hard wall/column/floor seams).
uniform sampler2D fog_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D depth_tex : hint_depth_texture, repeat_disable, filter_nearest;
uniform vec4 fog_color : source_color = vec4(0.72, 0.76, 0.82, 0.22);
uniform vec2 scroll_speed_a = vec2(0.012, 0.0);
uniform vec2 scroll_speed_b = vec2(-0.008, 0.0);
uniform float uv_scale_a = 0.85;
uniform float uv_scale_b = 1.25;
uniform float edge_fade_x : hint_range(0.05, 0.48) = 0.28;
uniform float top_fade_y : hint_range(0.05, 0.6) = 0.44;
uniform float bottom_fade_y : hint_range(0.05, 0.6) = 0.36;
uniform float floor_y = 0.0;
uniform float floor_fade_h : hint_range(0.05, 2.5) = 0.95;
uniform float soft_depth_dist : hint_range(0.2, 6.0) = 2.6;
uniform float density_power : hint_range(0.5, 2.5) = 1.15;

varying vec3 v_world_pos;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv_a = vec2(UV.x * uv_scale_a + TIME * scroll_speed_a.x, UV.y);
	vec2 uv_b = vec2(UV.x * uv_scale_b + TIME * scroll_speed_b.x + 0.41, clamp(UV.y * 0.9 + 0.05, 0.0, 1.0));

	float a1 = texture(fog_tex, uv_a).a;
	float a2 = texture(fog_tex, uv_b).a;
	float cloud = pow(clamp(a1 * 0.55 + a2 * 0.45, 0.0, 1.0), density_power);

	// Smooth horizontal & vertical edge fades
	float fx = smoothstep(0.0, edge_fade_x, UV.x) * smoothstep(1.0, 1.0 - edge_fade_x, UV.x);
	float fy_top = smoothstep(0.0, top_fade_y, UV.y);
	float fy_bot = smoothstep(0.0, bottom_fade_y, 1.0 - UV.y);

	// World-height soft floor fade
	float floor_fade = smoothstep(floor_y, floor_y + floor_fade_h, v_world_pos.y);

	// Depth-buffer soft fade so pillars, walls, ramps & floor never slice hard lines into the fog
	float depth_raw = texture(depth_tex, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth_raw * 2.0 - 1.0);
#else
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, depth_raw);
#endif
	vec4 view_pos = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	float scene_depth = -view_pos.z / view_pos.w;
	float frag_depth = -VERTEX.z;
	float depth_fade = smoothstep(0.0, soft_depth_dist, scene_depth - frag_depth);

	// Softly fade out at grazing angles
	float view_fade = smoothstep(0.08, 0.42, abs(dot(NORMAL, VIEW)));

	ALBEDO = fog_color.rgb;
	ALPHA = clamp(cloud * fx * fy_top * fy_bot * floor_fade * depth_fade * view_fade * fog_color.a, 0.0, 1.0);
}
