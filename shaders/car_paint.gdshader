shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

#include "res://shaders/car_ground.gdshaderinc"

// WebGL2 / Mobile friendly multi-layer automotive clearcoat shader.
// Eliminates the flat "white clay / plastic" look without ray tracing via:
//   1. View-angle metallic flop (deepens grazing angles for liquid-metal depth)
//   2. Subtle procedural micro-flake shimmer
//   3. Virtual studio softbox / horizon-split clearcoat reflection modulated by Fresnel
//   4. Native PBR clearcoat glaze over decals & liveries

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec4 albedo_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float metallic_base : hint_range(0.0, 1.0) = 0.72;
uniform float roughness_base : hint_range(0.04, 0.8) = 0.22;
uniform float clearcoat_amount : hint_range(0.0, 1.0) = 1.0;
uniform float clearcoat_rough : hint_range(0.01, 0.3) = 0.055;

// Studio vs Outdoor reflection controls
uniform float studio_mode : hint_range(0.0, 1.0) = 1.0;
uniform float reflection_boost : hint_range(0.0, 1.2) = 0.42;
uniform float flop_strength : hint_range(0.0, 0.65) = 0.34;
uniform float flake_strength : hint_range(0.0, 0.25) = 0.015;
uniform float flake_scale = 420.0;
uniform float rain_wetness : hint_range(0.0, 1.0) = 0.0;

// One mirrored ellipsoid covers both lamps in model space, independent of camera and car yaw.
uniform vec3 tail_centre;
uniform vec3 tail_inv_radius;
uniform float tail_spill = 0.0;

varying vec3 v_local_pos;

// Metres in the grounded car frame. Keep the same program for intact,
// scratched and wrecked cars so the first contact needs no shader swap.
uniform mat4 damage_frame;
uniform vec4 hit_front = vec4(0.0);
uniform vec4 hit_rear = vec4(0.0);
uniform vec4 hit_left = vec4(0.0);
uniform vec4 hit_right = vec4(0.0);
varying vec3 v_body_pos;

float hash31(vec3 p) {
	p = fract(p * vec3(443.8975, 397.2973, 491.1871));
	p += dot(p.zxy, p.yxz + 19.19);
	return fract(p.x * p.y * p.z);
}

// High-contrast virtual reflection probe (softbox strips in studio, crisp sky/horizon outdoors)
vec3 sample_virtual_reflection(vec3 r, float is_studio) {
	float ry = r.y;

	// --- Outdoor coastal track crisp horizon-split reflection ---
	vec3 out_ground = mix(vec3(0.06, 0.07, 0.08), vec3(0.24, 0.25, 0.27), smoothstep(-0.4, 0.0, ry));
	vec3 out_sky = mix(vec3(0.78, 0.86, 0.96), vec3(0.24, 0.44, 0.74), smoothstep(0.0, 0.75, ry));
	vec3 out_env = mix(out_ground, out_sky, smoothstep(-0.02, 0.03, ry));
	float out_horizon = exp(-abs(ry - 0.03) * 16.0);
	out_env += vec3(0.85, 0.88, 0.92) * out_horizon * 0.35;

	// Race cars use only the outdoor profile. Skip the studio strips and their exponentials.
	if (is_studio == 0.0) {
		return out_env;
	}

	// --- Studio dark hangar with crisp overhead LED softbox strips ---
	// Deep moody lower floor bounce vs dark ceiling + vivid overhead light bars
	vec3 studio_floor = mix(vec3(0.04, 0.055, 0.08), vec3(0.16, 0.21, 0.28), smoothstep(-0.45, -0.02, ry));
	vec3 studio_upper = mix(vec3(0.11, 0.145, 0.20), vec3(0.03, 0.04, 0.065), smoothstep(0.0, 0.85, ry));
	vec3 studio_env = mix(studio_floor, studio_upper, smoothstep(-0.04, 0.05, ry));

	// Horizon crisp rim band (simulates bright bay walls / light strip along horizon)
	float horizon_rim = exp(-abs(ry - 0.04) * 14.0) * (0.55 + 0.45 * abs(r.x));
	studio_env += vec3(0.46, 0.58, 0.72) * horizon_rim * 0.55;

	// Primary long overhead softbox light strip sweeping across hood/roof/fenders
	float strip_main = smoothstep(0.42, 0.62, ry) * (1.0 - smoothstep(0.76, 0.90, ry))
		* exp(-abs(r.x * 0.85 + r.z * 0.35) * 4.8);
	// Secondary flanking cool-white LED strip
	float strip_side_a = smoothstep(0.18, 0.30, ry) * (1.0 - smoothstep(0.42, 0.52, ry))
		* exp(-abs(r.z - 0.55) * 5.5);
	float strip_side_b = smoothstep(0.22, 0.34, ry) * (1.0 - smoothstep(0.46, 0.56, ry))
		* exp(-abs(r.z + 0.58) * 5.2);

	studio_env += vec3(1.15, 1.20, 1.28) * strip_main * 1.15;
	studio_env += vec3(0.78, 0.94, 1.12) * strip_side_a * 0.72;
	studio_env += vec3(1.00, 0.92, 0.82) * strip_side_b * 0.55;

	return mix(out_env, studio_env, is_studio);
}

float bruise(vec3 p, vec4 hit, vec3 scale) {
	vec3 d = (p - hit.xyz) * scale;
	return hit.w * max(0.0, 1.0 - dot(d, d));
}

// Interpolate sparse chips into continuous, tapered scratches. Noise is
// evaluated only on scuffed paint, never in screen space.
float scuff_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	vec4 h = fract(vec4(0.0, 0.1031, 0.11369, 0.21679) + dot(cell, vec2(0.1031, 0.11369)));
	h *= h + 31.32;
	h = fract(h * (h + h));
	return mix(mix(h.x, h.y, f.x), mix(h.z, h.w, f.x), f.y);
}

void vertex() {
	v_local_pos = VERTEX;
	v_car_up = normalize(MODELVIEW_MATRIX[1].xyz);
	// Shape keys have already crushed the trim, panels and lights together.
	v_body_pos = (damage_frame * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec4 tex = texture(albedo_tex, UV);
	vec3 base_col = tex.rgb * albedo_tint.rgb;
	float luma = dot(base_col, vec3(0.299, 0.587, 0.114));

	// Preserve clean luminous saturation on teal/white decals, apply deeper metallic flop on body paint
	float sat = max(base_col.r, max(base_col.g, base_col.b)) - min(base_col.r, min(base_col.g, base_col.b));
	float paint_mask = 1.0 - smoothstep(0.35, 0.72, sat);

	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float ndotv = clamp(dot(n, v), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 4.2);

	// 1. Metallic Flop: rich bright core at facing angle, deep liquid-steel dropoff at oblique angles
	float flop = mix(1.0 - flop_strength * (0.45 + 0.55 * paint_mask), 1.08, pow(ndotv, 0.75));
	// Keep dark obsidian blacks deeply grounded, boost silver metallic presence
	vec3 shaded_albedo = base_col * flop;

	// 2. Ultra-fine metallic flake micro-glint (distance/derivative anti-aliased to prevent shimmering)
	vec3 flake_coord = v_local_pos * flake_scale;
	float flake_aa = 1.0 - smoothstep(0.35, 1.35, length(fwidth(flake_coord)));
	// At driving distances the AA mask removes the flakes entirely.
	if (flake_aa > 0.0 && flake_strength > 0.0) {
		float flake = hash31(floor(flake_coord));
		float flake_spark = smoothstep(0.84, 0.995, flake) * pow(ndotv, 2.2) * smoothstep(0.08, 0.35, luma) * flake_aa;
		shaded_albedo += mix(base_col, vec3(0.88, 0.93, 1.0), 0.28) * flake_spark * flake_strength * paint_mask;
	}

	// 3. Adaptive metallic & roughness: bright matte/vinyl decals look slightly less metallic than raw paint
	float dyn_metallic = metallic_base * mix(0.38, 1.0, paint_mask) * mix(0.88, 1.0, smoothstep(0.05, 0.25, luma));
	float dyn_roughness = mix(roughness_base + 0.07, roughness_base, paint_mask);

	// 4. Virtual studio/sky clearcoat reflection stripe (gives wet-glass sheen without ray tracing)
	vec3 r_view = reflect(-v, n);
	float blocked = road_occlusion(v_body_pos.y, r_view) * (1.0 - studio_mode);
	RADIANCE = vec4(0.0, 0.0, 0.0, blocked);
	vec3 r_world = normalize((INV_VIEW_MATRIX * vec4(r_view, 0.0)).xyz);
	vec3 virt_refl = sample_virtual_reflection(r_world, studio_mode);
	float outdoor_wet = rain_wetness * (1.0 - studio_mode);
	if (outdoor_wet > 0.001) {
		// Rain-slicked clearcoat reflects cooler overcast sky & sharper wet horizon glints.
		vec3 rain_env = mix(vec3(0.05, 0.07, 0.10), vec3(0.54, 0.60, 0.72), smoothstep(-0.08, 0.42, r_world.y));
		virt_refl = mix(virt_refl, rain_env, outdoor_wet * 0.55);
	}

	// Clearcoat dielectric Fresnel (F0 = 0.045) + subtle base metallic reflection contribution
	float coat_fresnel = 0.045 + 0.955 * fresnel;
	// Attenuate reflection inside deeply occluded panel crevices (very low luma AO seams)
	float ao_guard = smoothstep(0.012, 0.065, luma);
	vec3 refl_tint = mix(vec3(1.0), base_col * 1.15 + vec3(0.18), 0.28 * paint_mask);
	float wet_boost = 1.0 + 0.42 * outdoor_wet;
	vec3 clearcoat_glint = virt_refl * refl_tint * coat_fresnel * reflection_boost * wet_boost * (0.45 + 0.55 * ao_guard);

	ALBEDO = clamp(shaded_albedo * mix(1.0, 0.92, outdoor_wet), vec3(0.0), vec3(1.0));
	METALLIC = dyn_metallic;
	ROUGHNESS = mix(dyn_roughness, max(dyn_roughness * 0.72, 0.08), outdoor_wet);
	SPECULAR = mix(0.72, 0.92, outdoor_wet);
	// Mobile samples the clearcoat reflection separately from RADIANCE.
	CLEARCOAT = clearcoat_amount * (1.0 - blocked);
	CLEARCOAT_ROUGHNESS = mix(clearcoat_rough, 0.018, outdoor_wet);
	EMISSION = clearcoat_glint * (1.0 - blocked);
	if (hit_front.w + hit_rear.w + hit_left.w + hit_right.w > 0.0) {
		// Work per pixel so thin raised stripes and the coarser body below
		// them share the same chips, even after a change in mesh detail.
		vec3 p = v_body_pos;
		vec3 ends = vec3(0.99, 2.15, 1.23);
		vec3 sides = vec3(1.55, 2.34, 0.61);
		float bumper = max(bruise(p, hit_front, ends), bruise(p, hit_rear, ends));
		float door = max(bruise(p, hit_left, sides), bruise(p, hit_right, sides));
		float damage = max(bumper, door);
		if (damage > 0.015) {
			vec2 uv = door > bumper ? vec2(p.z, p.y) : vec2(p.x, p.y - 0.58 * abs(p.z));
			float torn = scuff_noise(uv * vec2(9.0, 17.0));
			uv.y += 0.083 * uv.x + 0.009 * torn;
			float grooves = scuff_noise(uv * vec2(2.8, 55.0));
			float grain = scuff_noise(uv * vec2(38.0, 103.0));
			float cuts = scuff_noise(vec2(uv.x * 5.6, (uv.y - 0.075 * uv.x) * 122.0));
			float depth = 0.35 * grooves + 0.18 * cuts + 0.28 * torn + 0.19 * grain;
			float mask = smoothstep(0.025, 0.30, damage);
			depth += min(damage, 0.85) * 0.18;
			float wear = smoothstep(0.53, 0.73, depth) * mask;
			float scrape = smoothstep(0.72, 0.81, depth) * mask;
			float glint = smoothstep(0.76, 0.93, cuts) * wear;
			ALBEDO = mix(ALBEDO, vec3(0.044, 0.039, 0.035), wear);
			ALBEDO = mix(ALBEDO, vec3(0.24, 0.26, 0.28) + grain * 0.3, max(scrape, glint));
			METALLIC = mix(METALLIC, 0.16 + 0.5 * scrape, wear);
			ROUGHNESS = mix(ROUGHNESS, 0.89 - 0.39 * scrape, wear);
			CLEARCOAT *= 1.0 - wear;
			EMISSION = EMISSION * (1.0 - wear) + vec3(0.08) * glint;
		}
	}
	if (tail_spill > 0.0) {
		vec3 delta = (vec3(v_local_pos.xy, abs(v_local_pos.z)) - tail_centre) * tail_inv_radius;
		float falloff = max(1.0 - dot(delta, delta), 0.0);
		vec3 red = OUTPUT_IS_SRGB ? vec3(1.0, 0.065, 0.025) : vec3(1.0, 0.012, 0.004);
		EMISSION += red * (tail_spill * falloff * falloff * falloff * (0.55 + 0.45 * ao_guard));
	}
}
