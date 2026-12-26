shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D mask_tex : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform bool use_mask = false;

uniform vec4 tint_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float base_roughness : hint_range(0.0, 1.0) = 0.78;
uniform float glass_roughness : hint_range(0.0, 1.0) = 0.14;
uniform float base_metallic : hint_range(0.0, 1.0) = 0.05;
uniform float glass_metallic : hint_range(0.0, 1.0) = 0.62;
uniform float base_specular : hint_range(0.0, 1.0) = 0.28;
uniform float glass_specular : hint_range(0.0, 1.0) = 0.82;
uniform float ao_strength : hint_range(0.0, 1.0) = 1.0;
uniform float mask_strength : hint_range(0.0, 1.0) = 1.0;
uniform vec2 uv_scale = vec2(1.0, 1.0);
uniform float night_factor : hint_range(0.0, 1.0) = 0.0;
uniform vec3 window_tile = vec3(0.0);

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 34.5);
	return fract(p.x * p.y);
}

void fragment() {
	vec2 uv = UV * uv_scale;
	vec3 tex_col = texture(albedo_tex, uv).rgb;
	float g = use_mask ? (texture(mask_tex, uv).r * mask_strength) : 0.0;

	// COLOR.rgb is constant across a building, alpha carries vertical occlusion.
	float ao = mix(1.0, clamp(COLOR.a, 0.45, 1.0), ao_strength);
	vec3 facade = tex_col * tint_color.rgb * COLOR.rgb * ao;
	float rough = glass_roughness;
	if (window_tile.z > 0.0) {
		// Match window mullions in the source atlas, including the wide first panel
		// of the two-storey tile and the solid left bay of the four-storey tile.
		vec2 room = uv * window_tile.xy;
		float u = fract(uv.x);
		if (window_tile.x == 3.0 && window_tile.y == 2.0) {
			room.x = floor(uv.x) * 3.0 + step(0.42, u) + step(0.75, u);
		} else if (window_tile.x == 7.0) {
			room.x = floor(uv.x) * 7.0 + max(0.0, (u - 0.155) * 8.33);
		}
		vec2 cell = floor(room);
		float seed = dot(floor(COLOR.rgb * 48.0), vec3(0.71, 1.37, 2.33));
		float variation = hash21(cell + vec2(seed, seed * 0.37));
		float floor_light = hash21(vec2(cell.y, seed));
		float luminance = dot(tex_col, vec3(0.26, 0.62, 0.12));
		if (!use_mask) {
			// The unmasked office tiles have dark glazing and light frames.
			g = 1.0 - smoothstep(0.045, 0.23, luminance);
		}
		float pane = smoothstep(0.18, 0.80, g);
		float fade = 1.0 - smoothstep(0.23, 0.92, fwidth(uv.y) * window_tile.y);
		float blind = smoothstep(0.33, 0.39, variation - fract(room.y) * 0.7);
		rough = max(rough, 0.28 + variation * 0.14);
		facade *= mix(0.85, 0.73 + 0.38 * variation, pane);
		facade += vec3(0.071, 0.066, 0.054) * pane * blind * ao * fade;
		if (night_factor > 0.005) {
			float occupancy = mix(0.15, 0.39, floor_light);
			float lit = step(1.0 - occupancy, variation);
			float hue = hash21(cell * 1.7 + vec2(7.3, seed));
			vec3 lamp = mix(vec3(1.0, 0.68, 0.32), vec3(1.0, 0.87, 0.64), hue);
			lamp = mix(lamp, vec3(0.60, 0.79, 1.0), smoothstep(0.75, 0.95, hue));
			float interior = mix(0.49, 1.0, smoothstep(0.0, 0.48, fract(room.y)));
			float light = mix(occupancy * 0.52, lit * interior, fade);
			EMISSION = lamp * pane * light * window_tile.z * night_factor * ao * 0.76;
		}
	}
	ALBEDO = facade;
	ROUGHNESS = mix(base_roughness, rough, g);
	METALLIC = mix(base_metallic, glass_metallic, g);
	SPECULAR = mix(base_specular, glass_specular * 0.72, g);
}
