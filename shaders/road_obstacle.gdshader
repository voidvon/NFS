shader_type spatial;

uniform float lights : hint_range(0.0, 1.0) = 0.0;
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform int light_count = 0;
uniform highp vec4 light_origins[6];
uniform vec4 light_axes[6];
uniform sampler2D wear : repeat_enable, filter_linear_mipmap;
uniform sampler2D patina : repeat_enable, filter_linear_mipmap;

varying float local_y;
varying highp vec3 world_pos;

void vertex() {
	local_y = VERTEX.y;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

// Follow the road shader's pair of dipped beams. Keep only the strongest
// return so a pack of cars doesn't blow out the warning colours.
float headlight_return(vec3 normal_world) {
	float light = 0.0;
	for (int i = 0; i < light_count; i++) {
		vec3 offset = world_pos - light_origins[i].xyz;
		vec4 axis = light_axes[i];
		float d = dot(offset.xz, axis.xy) - light_origins[i].w;
		if (d < -0.4 || d > 48.0) { continue; }
		float x = abs(dot(offset.xz, vec2(-axis.y, axis.x)));
		float width = min(1.35 + 0.34 * d, 8.3);
		float beam = 1.0 - smoothstep(0.06 * width, width, abs(x - 0.67 - 0.032 * d));
		beam *= 1.0 - smoothstep(0.6, 1.8, abs(offset.y - 0.5) - 0.085 * d);
		beam *= smoothstep(-0.4, 0.7, d) * (1.0 - smoothstep(5.0, 22.0 + 22.0 * axis.z, d));
		float incident = smoothstep(-0.08, 0.48, dot(-normalize(offset), normal_world));
		light = max(light, beam * incident * axis.z);
	}
	return light;
}

// Signed distance from the lip of a rounded recess.
float recess(vec2 p, vec2 half_size, float radius) {
	vec2 q = abs(p) - half_size + radius;
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
}

// Average the two colours when a complete repeat fits in one pixel.
float diagonal(float phase, float pixel) {
	float half_px = clamp(0.5 * pixel, 0.002, 0.25);
	float edge = abs(fract(phase) - 0.5);
	float stripe = smoothstep(0.25 - half_px, 0.25 + half_px, edge);
	return mix(stripe, 0.5, smoothstep(0.45, 1.0, pixel));
}

void fragment() {
	// Local UVs stay attached through flight and when parked in a MultiMesh.
	// Sample just the weathered, unpainted strip of the bridge tile.
	float grain = texture(wear, UV).r - 0.23;
	float rub = texture(wear, UV * vec2(0.25, 2.8) + vec2(0.16, 0.44)).r - 0.23;
	float marks = texture(patina, vec2(UV.x, 0.38 - local_y * 0.35)).g - 0.44;
	float grit = clamp(1.5 * grain + 0.9 * marks, -0.27, 0.24);
	vec2 pixel = max(fwidth(UV), vec2(0.0001));
	float detail = 1.0 - smoothstep(0.005, 0.025, max(pixel.x, pixel.y));
	float rubber = 1.0 - step(0.25, COLOR.a);
	float tape = step(0.75, COLOR.a);
	vec3 pigment = COLOR.rgb;
	float shade = 1.0;
	float relief = 0.0;

	if (UV2.x > 1.5) {
		// Six black slashes wrap the drum without a join at the back.
		float black = diagonal(6.0 * UV.x + 2.7 * UV.y, dot(pixel, vec2(6.0, 2.7)));
		pigment = mix(pigment, vec3(0.084, 0.082, 0.08), black);
		tape *= 1.0 - black;
	} else if (UV2.x > 0.5) {
		// Water barrier. Keep the warning sheet inside the moulded rail.
		float edge = max(abs(UV.x) - 0.625, abs(UV.y - 0.670) - 0.067);
		float aa = max(pixel.x, pixel.y) * 0.55;
		tape = 1.0 - smoothstep(-aa, aa, edge);
		float slash = diagonal(dot(UV, vec2(4.0, 3.5)), dot(pixel, vec2(4.0, 3.5)));
		vec3 sheet = mix(vec3(0.755, 0.769, 0.75), vec3(0.716, 0.057, 0.038), slash);
		pigment = mix(pigment, sheet, tape);
		shade -= 0.38 * (1.0 - smoothstep(0.0, 0.006, abs(edge))) * detail;

		// Six pressed ribs above two forklift pockets. Relief also bends the
		// specular highlight instead of painting a fixed highlight into the UV.
		float rib_center = (clamp(floor(UV.x / 0.208), -3.0, 2.0) + 0.5) * 0.208;
		vec2 rib = UV - vec2(rib_center, 0.466);
		float groove = recess(rib, vec2(0.057, 0.084), 0.034);
		float pocket = recess(vec2(abs(UV.x) - 0.37, UV.y - 0.023), vec2(0.106, 0.064), 0.016);
		float inset = 1.0 - smoothstep(-0.015, 0.006, groove);
		float slot = 1.0 - smoothstep(-0.006 - aa, 0.003 + aa, pocket);
		shade *= (1.0 - 0.32 * inset * detail) * (1.0 - 0.92 * slot);
		relief = -(0.011 * inset + 0.007 * slot) * detail;
	}

	// Scuffed high spots, darker vertical streaks and tyre spray at the foot.
	float dirt = 1.0 - smoothstep(0.015, 0.235, local_y + 0.29 * grain + 0.38 * marks);
	float scuff = smoothstep(0.063, 0.19, abs(rub)) * detail;
	float dust = clamp(dirt * (0.48 - grit) + scuff * 0.35, 0.0, 0.85);
	pigment = mix(pigment, vec3(0.245, 0.213, 0.176), dust);
	shade *= (0.76 + 0.24 * smoothstep(0.0, 0.115, local_y)) * (1.0 + grit - rub * 0.6);
	// Embossed microprisms in the reflective film, filtered out at driving distance.
	vec2 grid = vec2(UV.x + UV.y, UV.x - UV.y) * 68.0;
	vec2 cell = abs(fract(grid) - 0.5);
	float prism = smoothstep(0.37, 0.49, max(cell.x, cell.y));
	shade *= 1.0 - 0.13 * tape * prism * (1.0 - smoothstep(0.20, 0.52, 68.0 * (pixel.x + pixel.y)));

	// Screen-space surface gradient. Works on bevels and curved parts without tangents.
	relief += grain * detail * (0.0008 + 0.001 * rubber);
	vec3 dx = dFdx(VERTEX);
	vec3 dy = dFdy(VERTEX);
	vec3 rx = cross(dy, NORMAL);
	vec3 ry = cross(NORMAL, dx);
	float det = dot(dx, rx);
	vec3 grad = dFdx(relief) * rx + dFdy(relief) * ry;
	NORMAL = normalize(NORMAL - sign(det) * grad / max(abs(det), 0.0000001));

	vec3 col = pigment * pigment * shade * (0.73 - 0.12 * wetness);
	ALBEDO = OUTPUT_IS_SRGB ? sqrt(col) * 0.71 : col;
	ROUGHNESS = clamp(0.42 + 0.38 * rubber - 0.14 * tape + 0.28 * dust + 0.6 * grit - 0.15 * wetness, 0.18, 0.92);
	SPECULAR = (0.39 - 0.17 * rubber + 0.15 * tape) * (1.0 - 0.7 * dust);
	float facing = clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float retro = (0.24 + 0.76 * facing * facing) * tape * (1.0 - dust);
	float beam = headlight_return(mat3(INV_VIEW_MATRIX) * NORMAL);
	float gain = 0.12 * retro + beam * (0.37 + 1.8 * retro);
	EMISSION = ALBEDO * lights * gain * (OUTPUT_IS_SRGB ? 0.70 : 1.0);
}
