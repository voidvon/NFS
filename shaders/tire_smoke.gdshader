shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never, shadows_disabled;

uniform float smoke_time = 0.0;
uniform vec3 sun_dir = vec3(0.45, 0.72, 0.52);
uniform vec3 sun_color : source_color = vec3(1.0, 0.95, 0.86);
uniform vec3 ambient_color : source_color = vec3(0.62, 0.68, 0.76);
uniform vec3 ground_shadow_color : source_color = vec3(0.24, 0.27, 0.32);
uniform sampler2D smoke_tex : filter_linear_mipmap, repeat_disable;

varying vec4 tint;

void vertex() {
	// INSTANCE_CUSTOM = spawn time, lifetime, signed speed, variation.
	float age = smoke_time - INSTANCE_CUSTOM.x;
	float life = INSTANCE_CUSTOM.y;
	if (age < 0.0 || age >= life) {
		VERTEX = vec3(0.0);
		tint = vec4(0.0);
	} else {
		float t = age / life;
		float side = sign(INSTANCE_CUSTOM.z);
		float speed = abs(INSTANCE_CUSTOM.z);
		float seed = INSTANCE_CUSTOM.w;
		float curl = fract(seed * 17.31);
		float heat = COLOR.a;
		bool exhaust = COLOR.b > 0.5;
		vec3 center;
		float radius;
		if (exhaust) {
			// Narrow at the tip, then slow down, separate and lift as the gas cools.
			float travel = speed * age / (1.0 + 1.65 * age);
			center = vec3((side * 0.12 + (curl - 0.5) * 0.26) * travel,
				age * age * (0.46 + seed * 0.55), 0.025 + travel);
			radius = 0.075 + (0.30 + 0.15 * seed) * t;
		} else {
			float travel = speed * age / (1.0 + 3.8 * age);
			radius = 0.115 + (0.26 + 0.30 * heat) * sqrt(t) * (0.82 + 0.36 * seed);
			center = vec3(side * travel * (0.12 + 0.32 * curl) + 0.12 * age * age,
				radius * 0.55 + age * age * (0.08 + 0.38 * seed), travel);
		}

		// Transform the camera-facing quad into the road frame of this instance.
		float angle = seed * TAU - side * t * (0.50 + curl);
		float c = cos(angle);
		float s = sin(angle);
		vec2 offset = mat2(vec2(c, s), vec2(-s, c)) * VERTEX.xy * (2.0 * radius);
		offset *= exhaust ? vec2(1.0, 1.08) : vec2(1.18, 0.85);
		mat3 frame = mat3(MODEL_MATRIX);
		vec3 billboard = INV_VIEW_MATRIX[0].xyz * offset.x + INV_VIEW_MATRIX[1].xyz * offset.y;
		VERTEX = center + transpose(frame) * billboard;
		if (!exhaust) {
			VERTEX.y = max(VERTEX.y, 0.01);
		}

		float dist = length(CAMERA_POSITION_WORLD - MODEL_MATRIX[3].xyz - frame * center);
		float fade = smoothstep(0.0, 0.09, t) * (1.0 - smoothstep(0.16, 1.0, t));
		fade *= smoothstep(1.35, 3.0, dist) * (1.0 - smoothstep(40.0, 65.0, dist));
		float opacity = COLOR.r * fade * (exhaust ? 0.47 : 0.36);

		// Interpolate sky light, backlighting and the short tail lamp reflection per quad.
		float top = clamp(0.5 + offset.y / (2.0 * radius), 0.0, 1.0);
		float backlight = 0.5 - 0.5 * dot(sun_dir, INV_VIEW_MATRIX[2].xyz);
		vec3 light = mix(ground_shadow_color, ambient_color, 0.55 + 0.45 * top) * 0.78;
		light += sun_color * (0.16 + 0.18 * top + 0.12 * backlight);
		light += vec3(0.28, 0.036, 0.012) * COLOR.g * (1.0 - smoothstep(0.0, 0.55, t));
		tint = vec4(light, opacity * (OUTPUT_IS_SRGB ? 1.0 : 0.76));
	}
}

void fragment() {
	ALBEDO = tint.rgb;
	ALPHA = texture(smoke_tex, UV).r * tint.a;
}
