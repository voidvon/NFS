// Free Roam can retain puddles in dry weather. Races only get them in rain.
uniform bool open_road = false;
uniform bool residual_puddles = true;
uniform float mirror_weight = 0.0;
uniform sampler2D road_mirror : source_color, filter_linear, repeat_disable;
uniform mat4 mirror_projection;
uniform vec3 mirror_anchor;
uniform vec3 mirror_normal;

// Strada surface.js (resources/xiamen/strada/LICENSE.txt). A ViewportTexture
// has no mip chain. Filter the clean projection before adding grain to the UVs.
vec4 wet_reflection(vec3 position, vec3 v, vec3 n, vec2 bump, float wet, float water, float paint) {
	vec3 rel = road_position - mirror_anchor;
	vec4 clip = mirror_projection * vec4(rel, 1.0);
	vec2 uv = clip.xy / max(0.001, clip.w) * vec2(0.5, -0.5) + 0.5;
	vec2 texel = 1.0 / vec2(textureSize(road_mirror, 0));
	vec2 spread = fwidth(uv) * 0.25 + texel * mix(1.15, 0.23, water);
	spread = min(spread, texel * 2.5);
	uv += bump * mix(0.092, 0.010, water);
	vec2 margin = min(uv, 1.0 - uv);
	float fade = smoothstep(0.0, 0.05, min(margin.x, margin.y));
	fade *= 1.0 - smoothstep(18.0, 58.0, length(position));
	fade *= 1.0 - smoothstep(0.45, 2.5, abs(dot(rel, mirror_normal)));
	if (wet <= 0.001 || fade <= 0.0 || clip.w <= 0.0) {
		return vec4(0.0);
	}
	vec3 reflected = textureLod(road_mirror, uv + spread, 0.0).rgb;
	reflected += textureLod(road_mirror, uv - spread, 0.0).rgb;
	spread.y = -spread.y;
	reflected += textureLod(road_mirror, uv + spread, 0.0).rgb;
	reflected += textureLod(road_mirror, uv - spread, 0.0).rgb;
	float fres = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.16);
	float weight = (0.033 + 0.316 * fres) * 0.51 * wet + (0.31 + 0.36 * fres) * water + 0.036 * fres * wet;
	return vec4(reflected * 0.25, weight * fade * (1.0 - 0.34 * paint));
}

// One potential wet stretch per 88 m cell. Keep it inside the cell with a dry
// margin, and use world coordinates so junctions and reverse routes agree.
float puddle_zone(vec2 world_xz) {
	const float cell_size = 88.0;
	vec2 grid = world_xz / cell_size;
	vec3 seed = _rain_hash32(floor(grid));
	vec2 center = 0.3 + 0.4 * seed.xy;
	float radius = mix(8.0, 14.0, seed.z);
	float distance_m = length(fract(grid) - center) * cell_size;
	return 1.0 - smoothstep(radius - 3.0, radius, distance_m);
}

// Two channels from the same world-space samples: depth and retention.
vec2 low_spot(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = smoothstep(vec2(0.0), vec2(1.0), fract(p));
	vec2 a = mix(_rain_hash32(cell).xy, _rain_hash32(cell + vec2(1.0, 0.0)).xy, f.x);
	vec2 b = mix(_rain_hash32(cell + vec2(0.0, 1.0)).xy, _rain_hash32(cell + vec2(1.0)).xy, f.x);
	return mix(a, b, f.y) - 0.5;
}

// x = wetness of the asphalt, y = standing water. Keep the same low spots
// as rainfall changes. Only rain wets the aggregate between pools.
vec2 road_water(float exposure, float pit, float grit, float patches, float streaks, float polish, float verge) {
	float rain = rain_wetness * exposure;
	if (exposure <= 0.0 || (!open_road && rain <= 0.0)) {
		return vec2(0.0);
	}
	float zone = puddle_zone(road_position.xz);
	if (zone <= 0.0) {
		return vec2(rain, 0.0);
	}
	vec2 spot = low_spot(road_position.xz * 0.36);
	// Only poorly drained patches and actual potholes hold standing water.
	float retention = smoothstep(0.24, 0.32, spot.y);
	if (!open_road) {
		float field = -patches * 2.55 + streaks * 0.95 + polish * 0.22 + verge * 0.14 - grit * 0.45;
		return vec2(rain, max(pit, retention * smoothstep(0.08, 0.48, field)) * rain * zone);
	}
	float basin = spot.x;
	float depth = 0.66 * basin - 1.35 * patches + 0.52 * streaks - 0.22 * grit + 0.042 * polish + 0.087 * verge;
	float residual = max(pit, retention * smoothstep(0.162, 0.315, depth));
	float field = -patches * 2.9 + streaks * 0.95 + polish * 0.14 + verge * 0.09 - grit * 0.33 + 0.15 * basin;
	float fill = smoothstep(0.0, 0.91, rain_wetness);
	float flood = max(residual, retention * smoothstep(0.032, 0.21, field));
	float pool = mix(residual_puddles ? residual : 0.0, flood, fill) * exposure * zone * 0.95;
	return vec2(max(rain, pool), pool);
}

// Run the projection derivatives over the entire quad, even at puddle edges.
// Shallow water still receives the lamp streaks computed by road_light_ex.
vec3 water_reflection(vec3 position, vec3 v, vec3 n, mat4 inv_view, vec2 bump, float wet,
		float water, float paint, inout vec3 albedo, inout float rough, inout float spec) {
	vec4 mirror = vec4(0.0);
	if (mirror_weight > 0.0) {
		mirror = wet_reflection(position, v, n, bump, wet, water, paint);
	}
	if (wet <= 0.001) {
		return vec3(0.0);
	}
	vec3 sky = rain_sky_reflection(v, n, inv_view, water, wet);
	if (open_road) {
		float weight = mirror.a * mirror_weight;
		rough = mix(rough, 0.70 - 0.20 * water, wet);
		albedo *= (1.0 - wet * (0.22 + 0.12 * water)) * (1.0 - weight);
		spec *= (1.0 - 0.96 * wet) * (1.0 - weight);
		sky = mix(sky * (1.0 - 0.82 * wet), mirror.rgb * 0.8, weight);
	}
	return sky;
}
