shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, fog_disabled, shadows_disabled, skip_vertex_transform;

uniform float spark_time = 0.0;
varying vec4 heat;
varying float flash;

void vertex() {
	// Custom data holds the initial world velocity and emission time.
	// Color holds lifetime, variation, impact strength and the flash flag.
	float age = spark_time - INSTANCE_CUSTOM.w;
	float t = clamp(age / max(COLOR.r, 0.001), 0.0, 1.0);
	flash = COLOR.a;
	if (t >= 1.0) {
		VERTEX = vec3(0.0, 0.0, -1.0);
		heat = vec4(0.0);
	} else {
		vec3 speed = INSTANCE_CUSTOM.xyz;
		vec3 travel = speed * age;
		travel.y -= 5.0 * age * age;
		speed.y -= 10.0 * age;
		vec3 center = MODELVIEW_MATRIX[3].xyz + mat3(VIEW_MATRIX) * travel;
		vec3 motion = mat3(VIEW_MATRIX) * speed;
		// Orient the ribbon along projected motion, including travel towards the lens.
		vec2 projected = motion.xy + center.xy * motion.z / max(-center.z, 0.1);
		float rate = length(projected);
		vec2 axis = rate > 0.001 ? projected / rate : vec2(1.0, 0.0);
		float width = mix(0.032, 0.066, COLOR.g) * (1.0 - 0.48 * t);
		float span = width + min(1.05, rate * mix(0.035, 0.085, COLOR.g)) * (1.0 - 0.65 * t);
		if (flash > 0.5) {
			width = (0.5 + 0.85 * COLOR.b) * (1.0 - t);
			span = width;
		}
		VERTEX = center;
		VERTEX.xy += axis * (UV.x - 0.5) * span + vec2(-axis.y, axis.x) * (UV.y - 0.5) * width;
		vec3 hot = mix(vec3(1.0, 0.82, 0.33), vec3(1.0, 0.98, 0.82), COLOR.g);
		vec3 tint = mix(hot, vec3(1.0, 0.27, 0.01), smoothstep(0.08, 0.65, t));
		float fade = (1.0 - smoothstep(0.18, 1.0, t)) * smoothstep(0.7, 1.8, -center.z);
		heat = vec4(tint, fade * (0.7 + 0.3 * COLOR.b));
	}
}

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float d = dot(p, p);
	float core = exp(-9.0 * p.y * p.y - 3.8 * p.x * p.x);
	float halo = max(1.0 - d, 0.0);
	vec3 glow = heat.rgb * (core * 4.5 + halo * halo * 0.38);
	if (flash > 0.5) {
		glow = vec3(1.0, 0.49, 0.08) * (exp(-22.0 * d) * 2.0 + halo * halo * 0.26);
	}
	ALBEDO = glow * (OUTPUT_IS_SRGB ? 0.72 : 1.0);
	ALPHA = heat.a;
}
