// Ported from Strada src/vegetation.js. See resources/xiamen/strada/LICENSE.txt.
shader_type spatial;
render_mode depth_draw_always, depth_prepass_alpha, cull_disabled, diffuse_lambert_wrap, specular_disabled;

#include "res://shaders/xiamen_valley.gdshaderinc"

uniform sampler2D botany : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D treeline : source_color, filter_linear_mipmap;
uniform sampler2D bark : repeat_enable, filter_linear_mipmap_anisotropic;

// Passo's info attribute stores bark type or spray, occlusion, pigment and flex.
varying vec4 plant;
varying vec3 tint;
varying vec3 tree_normal;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	plant = CUSTOM0;
	tint = COLOR.rgb;
	tree_normal = MODELVIEW_NORMAL_MATRIX * NORMAL;
	float dist = distance(root, CAMERA_POSITION_WORLD);
	mist_weight = valley_weight(root, dist);
	if (plant.x > 4.5) {
		// Strada's distant atlas has four azimuths in each species row.
		vec2 view_dir = normalize(CAMERA_POSITION_WORLD.xz - root.xz);
		vec2 front = normalize(MODEL_MATRIX[2].xz);
		float yaw = atan(view_dir.x, view_dir.y) - atan(front.x, front.y);
		float tile = mod(round(yaw * (2.0 / PI)), 4.0);
		vec2 size = vec2(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz));
		vec3 right = vec3(view_dir.y, 0.0, -view_dir.x);
		vec3 wp = right * (VERTEX.x * size.x) + vec3(0.0, VERTEX.y * size.y, 0.0);
		VERTEX = inverse(mat3(MODEL_MATRIX)) * wp;
		tree_normal = mat3(VIEW_MATRIX) * normalize(vec3(view_dir.x, 0.32, view_dir.y));
		UV = (vec2(tile, plant.y) + vec2(UV.x, 1.0 - UV.y) * 0.987 + 0.0065) / vec2(4.0, 5.0);
	} else if (plant.w > 0.0 && !IN_SHADOW_PASS) {
		// Keep the silhouette in the coarse sun atlas still while leaves move.
		float a = sin(dot(root.xz, vec2(0.651, 0.159)) + TIME * 1.35)
				+ 0.5 * sin(root.z * 0.13 - TIME * 2.83);
		float b = sin(dot(VERTEX, vec3(0.385, 1.28, 0.627)) + TIME * 1.31);
		VERTEX.xz += (vec2(0.021, 0.011) * a + vec2(0.011, -0.008) * b) * plant.w;
	}
}

void fragment() {
	vec3 base;
	vec3 n = normalize(tree_normal);
	float mask = 1.0;
	float cutoff = 0.395;
	if (plant.x > 4.5) {
		vec4 crown = texture(treeline, UV, 0.35);
		mask = crown.a;
		base = crown.rgb;
	} else if (plant.x > 1.5) {
		// Thin edge-on sprays so the mip chain doesn't fill gaps between twigs.
		vec2 dx = dFdx(UV), dy = dFdy(UV);
		float aspect = 2.0 * abs(dx.x * dy.y - dx.y * dy.x) / max(1e-10, dot(dx, dx) + dot(dy, dy));
		float edge = 1.0 - smoothstep(0.038, 0.342, aspect);
		// Prefilter subpixel leaves. Edge-on cards need a thinner profile in
		// the camera view, but a consistent cutoff in both shadow cascades.
		vec4 leaves = texture(botany, vec2(UV.x, 1.0 - UV.y), IN_SHADOW_PASS ? 0.65 : 0.62);
		mask = leaves.a;
		cutoff = IN_SHADOW_PASS ? 0.395 : 0.37 + 0.22 * edge;
		base = leaves.rgb * plant.z * (0.413 + 0.608 * plant.y);
		float tissue = clamp((leaves.g - leaves.b) * 5.31, 0.0, 1.0);
		BACKLIGHT = base * tint * vec3(0.58, 0.49, 0.21) * tissue;
	} else {
		// Bark stores slopes, relief and pigment, not display colours.
		vec2 wood = UV + vec2(0.317, 2.251) * plant.z;
		vec4 tex = texture(bark, vec2(wood.x, 1.0 - wood.y));
		bool birch = plant.x > 0.5;
		vec2 pore = birch ? wood.yx * vec2(6.32, 2.0) : wood * vec2(4.0, 4.18);
		pore += (tex.ab - 0.5) * vec2(0.034, 0.12);
		vec4 fine = texture(bark, vec2(pore.x, 1.0 - pore.y));
		float root = clamp(1.67 * (1.0 - plant.y), 0.0, 1.0);
		float relief = 1.0 + 0.791 * (tex.b - 0.48) + 0.684 * (fine.b - 0.48);
		base = mix(vec3(0.213, 0.179, 0.146), vec3(0.393, 0.346, 0.281), tex.a);
		if (birch) {
			float paper = smoothstep(0.217, 0.441, fine.b + 0.307 * (tex.a - 0.55) - 0.263 * root);
			base = mix(vec3(0.169, 0.146, 0.136), vec3(0.702, 0.681, 0.637), paper);
			relief = mix(relief, 1.0, 0.41);
		}
		float lichen = smoothstep(0.596, 0.821, 0.64 * fine.a + 0.36 * tex.b + 0.207 * root);
		base = mix(base, vec3(0.347, 0.368, 0.236), lichen * 0.641);
		base *= relief * plant.y * plant.z;
		if (!OUTPUT_IS_SRGB) {
			base *= base;
		}
	}
	ALBEDO = base * tint;
	// Discard holes before writing depth, then soften the surviving edge.
	// The trunk and the overlapping cards share one unsorted MultiMesh.
	if (mask < cutoff - 0.105) {
		discard;
	}
	ALPHA = IN_SHADOW_PASS ? step(cutoff, mask) : smoothstep(cutoff - 0.24, cutoff + 0.24, mask);
	NORMAL = n;
	ROUGHNESS = 1.0;
	FOG = vec4(valley_mist.rgb, mist_weight);
}
