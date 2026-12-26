class_name XiamenTimeOfDay
extends RefCounted

# Continuous 24-hour Day / Coastal Sunset / Asphalt 8-Style Night lighting & post-FX controller.
# Mirrors Asphalt 8 Barcelona Sunset & Tokyo Night sky/bloom pipelines (WebGL 2 & Mobile safe):
#   - 2-band panoramic skyboxes with seamless dual-atlas crossfade (no pop during dynamic cycle)
#   - Smooth 24h keyframe interpolation: Dawn -> Sunny Day -> Golden Sunset -> Blue Hour -> Neon Night
#   - Zero extra real-time streetlamp lights; all city/road/car night lights fade smoothly with lights_factor

const DAY_SKY_PATH: String = "res://assets/textures/env/sky_coastal_chn.png"
const SUNSET_SKY_PATH: String = "res://assets/textures/env/sky_sunset_coastal.png"
const NIGHT_SKY_PATH: String = "res://assets/textures/env/sky_night_tokyo.png"
const SKY_SHADER_PATH: String = "res://shaders/xiamen_sky.gdshader"

const DAY_SUN_DIR: Vector3 = Vector3(0.55, 0.42, -0.72)
const SUNSET_SUN_DIR: Vector3 = Vector3(0.76, 0.16, 0.63)
const DAWN_SUN_DIR: Vector3 = Vector3(0.94, 0.19, -0.28)
const NIGHT_MOON_DIR: Vector3 = Vector3(-0.38, 0.48, 0.79)

# Canonical fixed hours for each static preset
const HOUR_DAY: float = 13.5
const HOUR_SUNSET: float = 17.85
const HOUR_NIGHT: float = 23.0
const HOUR_DAWN: float = 5.85

# Free Roam dynamic cycle speed: 1 full 24h day = 8 real minutes (20 sec per game-hour)
const DYNAMIC_HOURS_PER_SEC: float = 24.0 / 480.0


static func _smooth01(x: float) -> float:
	var t := clampf(x, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _preset_day() -> Dictionary:
	return {
		"sky_path": DAY_SKY_PATH,
		"sky_yaw_offset": 0.0,
		"sky_exposure": 1.0,
		"sun_dir": DAY_SUN_DIR.normalized(),
		"sun_color": Color(1.0, 0.96, 0.86, 1.0),
		"horizon_tint": Color(0.76, 0.89, 0.98, 1.0),
		"ocean_bounce": Color(0.16, 0.46, 0.68, 1.0),
		"horizon_blend_strength": 0.42,
		"sun_glow_strength": 1.6,
		"ambient_color": Color(0.74, 0.84, 0.94, 1.0),
		"ambient_sky_contrib": 1.0,
		"ambient_energy": 0.95,
		"tonemap_exposure": 1.04,
		"fog_color": Color(0.74, 0.87, 0.96, 1.0),
		"fog_density": 0.00058,
		"fog_sky_affect": 0.18,
		"glow_intensity": 0.0,
		"glow_strength": 0.80,
		"glow_bloom": 0.0,
		"glow_hdr_threshold": 1.25,
		"glow_hdr_scale": 1.60,
		"light_rot_deg": Vector3(-42.0, -38.0, 0.0),
		"light_color": Color(1.0, 0.96, 0.88, 1.0),
		"light_energy": 1.38,
		"night_factor": 0.0,
		"lights_factor": 0.0,
		"road_sheen": 0.0,
		"day_actors_visible": 1.0,
		"cloud_color": Color(1.0, 0.99, 0.97, 0.68),
		# Ocean
		"ocean_shallow": Color(0.065, 0.44, 0.48),
		"ocean_mid": Color(0.028, 0.23, 0.42),
		"ocean_deep": Color(0.018, 0.12, 0.28),
		"ocean_horizon": Color(0.72, 0.86, 0.96),
		"ocean_foam": Color(0.86, 0.94, 0.96),
		"ocean_sun_tint": Color(1.0, 0.96, 0.88),
		"ocean_sky_lower_horizon": Color(0.485, 0.691, 0.860),
		"ocean_sky_lower_deep": Color(0.022, 0.179, 0.420),
		"ocean_sss": 1.0,
		"ocean_glint": 0.58,
		# Twin Towers
		"twin_emit": 0.85,
		"twin_refl": 0.58,
		"twin_sun_dir": Vector3(0.42, 0.62, 0.66),
		"twin_sky_zenith": Color(0.11, 0.30, 0.52),
		"twin_sky_horizon": Color(0.68, 0.78, 0.86),
		"twin_sea_refl": Color(0.06, 0.17, 0.25),
		"twin_sun_glint": Color(1.0, 0.90, 0.72),
		"twin_sign_color": Color(1.0, 1.0, 1.0, 1.0),
		"twin_emall_emit": 0.22,
		"twin_trav_emit": 0.0,
	}


static func _preset_sunset() -> Dictionary:
	# Golden Coastal Sunset inspired by Asphalt 8 Barcelona Sunset & Xiamen Bay dusk:
	# low fiery amber sun over the Taiwan Strait horizon ahead-right of Yanwu Bridge,
	# peach-lavender sky, molten gold sea reflections, and Twin Towers sapphire glass glowing
	# with early interior windows & CONRAD/世茂 signs.
	return {
		"sky_path": SUNSET_SKY_PATH,
		"sky_yaw_offset": 0.44,
		"sky_exposure": 1.08,
		"sun_dir": SUNSET_SUN_DIR.normalized(),
		"sun_color": Color(1.0, 0.68, 0.34, 1.0),
		"horizon_tint": Color(0.88, 0.56, 0.36, 1.0),
		"ocean_bounce": Color(0.16, 0.17, 0.24, 1.0),
		"horizon_blend_strength": 0.36,
		"sun_glow_strength": 2.45,
		"ambient_color": Color(0.58, 0.44, 0.46, 1.0),
		"ambient_sky_contrib": 0.62,
		"ambient_energy": 0.80,
		"tonemap_exposure": 1.08,
		"fog_color": Color(0.70, 0.48, 0.40, 1.0),
		"fog_density": 0.00062,
		"fog_sky_affect": 0.20,
		"glow_intensity": 0.36,
		"glow_strength": 0.88,
		"glow_bloom": 0.11,
		"glow_hdr_threshold": 1.10,
		"glow_hdr_scale": 1.75,
		"light_rot_deg": Vector3(-15.0, 50.0, 0.0),
		"light_color": Color(1.0, 0.64, 0.34, 1.0),
		"light_energy": 1.12,
		"night_factor": 0.48,
		"lights_factor": 0.50,
		"road_sheen": 0.36,
		"day_actors_visible": 1.0,
		"cloud_color": Color(1.0, 0.74, 0.54, 0.64),
		# Ocean (deep twilight teal with blazing golden sun trail)
		"ocean_shallow": Color(0.055, 0.24, 0.30),
		"ocean_mid": Color(0.024, 0.12, 0.24),
		"ocean_deep": Color(0.015, 0.062, 0.155),
		"ocean_horizon": Color(0.82, 0.52, 0.38),
		"ocean_foam": Color(0.84, 0.68, 0.58),
		"ocean_sun_tint": Color(1.0, 0.66, 0.30),
		"ocean_sky_lower_horizon": Color(0.68, 0.44, 0.36),
		"ocean_sky_lower_deep": Color(0.055, 0.095, 0.21),
		"ocean_sss": 0.52,
		"ocean_glint": 1.55,
		# Twin Towers (matches real sunset photo: sapphire-indigo glass + warm room lights + glowing signs)
		"twin_emit": 2.05,
		"twin_refl": 0.56,
		"twin_sun_dir": SUNSET_SUN_DIR.normalized(),
		"twin_sky_zenith": Color(0.14, 0.20, 0.38),
		"twin_sky_horizon": Color(0.88, 0.58, 0.44),
		"twin_sea_refl": Color(0.08, 0.12, 0.20),
		"twin_sun_glint": Color(1.0, 0.68, 0.34),
		"twin_sign_color": Color(1.85, 2.05, 2.35, 1.0),
		"twin_emall_emit": 1.55,
		"twin_trav_emit": 0.14,
	}


static func _preset_dawn() -> Dictionary:
	# Fresh coastal sunrise over the East Taiwan Strait (reuses sunset atlas rotated toward ENE)
	return {
		"sky_path": SUNSET_SKY_PATH,
		"sky_yaw_offset": 0.58,
		"sky_exposure": 1.06,
		"sun_dir": DAWN_SUN_DIR.normalized(),
		"sun_color": Color(1.0, 0.78, 0.56, 1.0),
		"horizon_tint": Color(0.84, 0.68, 0.62, 1.0),
		"ocean_bounce": Color(0.14, 0.24, 0.36, 1.0),
		"horizon_blend_strength": 0.40,
		"sun_glow_strength": 1.95,
		"ambient_color": Color(0.54, 0.56, 0.68, 1.0),
		"ambient_sky_contrib": 0.70,
		"ambient_energy": 0.80,
		"tonemap_exposure": 1.06,
		"fog_color": Color(0.68, 0.62, 0.64, 1.0),
		"fog_density": 0.00062,
		"fog_sky_affect": 0.20,
		"glow_intensity": 0.24,
		"glow_strength": 0.84,
		"glow_bloom": 0.07,
		"glow_hdr_threshold": 1.15,
		"glow_hdr_scale": 1.70,
		"light_rot_deg": Vector3(-14.0, 102.0, 0.0),
		"light_color": Color(1.0, 0.76, 0.54, 1.0),
		"light_energy": 1.05,
		"night_factor": 0.28,
		"lights_factor": 0.26,
		"road_sheen": 0.28,
		"day_actors_visible": 1.0,
		"cloud_color": Color(1.0, 0.86, 0.78, 0.66),
		# Ocean
		"ocean_shallow": Color(0.052, 0.30, 0.36),
		"ocean_mid": Color(0.022, 0.16, 0.30),
		"ocean_deep": Color(0.014, 0.08, 0.19),
		"ocean_horizon": Color(0.82, 0.66, 0.60),
		"ocean_foam": Color(0.86, 0.80, 0.78),
		"ocean_sun_tint": Color(1.0, 0.78, 0.54),
		"ocean_sky_lower_horizon": Color(0.64, 0.56, 0.58),
		"ocean_sky_lower_deep": Color(0.04, 0.11, 0.25),
		"ocean_sss": 0.68,
		"ocean_glint": 1.25,
		# Twin Towers
		"twin_emit": 1.45,
		"twin_refl": 0.58,
		"twin_sun_dir": DAWN_SUN_DIR.normalized(),
		"twin_sky_zenith": Color(0.14, 0.26, 0.46),
		"twin_sky_horizon": Color(0.86, 0.70, 0.64),
		"twin_sea_refl": Color(0.07, 0.15, 0.24),
		"twin_sun_glint": Color(1.0, 0.80, 0.58),
		"twin_sign_color": Color(1.45, 1.60, 1.85, 1.0),
		"twin_emall_emit": 0.85,
		"twin_trav_emit": 0.08,
	}


static func _preset_night() -> Dictionary:
	return {
		"sky_path": NIGHT_SKY_PATH,
		"sky_yaw_offset": 0.0,
		"sky_exposure": 1.0,
		"sun_dir": NIGHT_MOON_DIR.normalized(),
		"sun_color": Color(0.76, 0.87, 1.0, 1.0),
		"horizon_tint": Color(0.095, 0.145, 0.255, 1.0),
		"ocean_bounce": Color(0.024, 0.052, 0.105, 1.0),
		"horizon_blend_strength": 0.54,
		"sun_glow_strength": 0.95,
		"ambient_color": Color(0.20, 0.29, 0.46, 1.0),
		"ambient_sky_contrib": 0.45,
		"ambient_energy": 0.62,
		"tonemap_exposure": 1.12,
		"fog_color": Color(0.058, 0.092, 0.175, 1.0),
		"fog_density": 0.00068,
		"fog_sky_affect": 0.20,
		"glow_intensity": 0.58,
		"glow_strength": 0.92,
		"glow_bloom": 0.16,
		"glow_hdr_threshold": 1.02,
		"glow_hdr_scale": 1.85,
		"light_rot_deg": Vector3(-32.0, 154.0, 0.0),
		"light_color": Color(0.64, 0.79, 1.0, 1.0),
		"light_energy": 0.58,
		"night_factor": 1.0,
		"lights_factor": 1.0,
		"road_sheen": 1.0,
		"day_actors_visible": 0.0,
		"cloud_color": Color(0.24, 0.31, 0.46, 0.48),
		# Ocean
		"ocean_shallow": Color(0.015, 0.075, 0.135),
		"ocean_mid": Color(0.008, 0.036, 0.095),
		"ocean_deep": Color(0.004, 0.018, 0.055),
		"ocean_horizon": Color(0.095, 0.145, 0.255),
		"ocean_foam": Color(0.32, 0.42, 0.56),
		"ocean_sun_tint": Color(0.76, 0.88, 1.0),
		"ocean_sky_lower_horizon": Color(0.068, 0.105, 0.195),
		"ocean_sky_lower_deep": Color(0.014, 0.034, 0.078),
		"ocean_sss": 0.14,
		"ocean_glint": 1.18,
		# Twin Towers
		"twin_emit": 2.75,
		"twin_refl": 0.44,
		"twin_sun_dir": NIGHT_MOON_DIR.normalized(),
		"twin_sky_zenith": Color(0.025, 0.055, 0.135),
		"twin_sky_horizon": Color(0.14, 0.22, 0.36),
		"twin_sea_refl": Color(0.015, 0.035, 0.085),
		"twin_sun_glint": Color(0.68, 0.84, 1.0),
		"twin_sign_color": Color(2.35, 2.55, 2.85, 1.0),
		"twin_emall_emit": 2.35,
		"twin_trav_emit": 0.26,
	}


static func _lerp_angle_deg(a: float, b: float, t: float) -> float:
	var diff := fposmod(b - a + 180.0, 360.0) - 180.0
	return a + diff * t


static func _blend_presets(a: Dictionary, b: Dictionary, raw_t: float, hours: float) -> Dictionary:
	var t := clampf(raw_t, 0.0, 1.0)
	var out: Dictionary = {}
	out["time_hours"] = hours
	out["sky_path_a"] = str(a["sky_path"])
	out["sky_path_b"] = str(b["sky_path"])
	out["sky_yaw_offset_a"] = float(a["sky_yaw_offset"])
	out["sky_yaw_offset_b"] = float(b["sky_yaw_offset"])
	out["sky_blend"] = t

	var float_keys := [
		"sky_exposure",
		"horizon_blend_strength",
		"sun_glow_strength",
		"ambient_sky_contrib",
		"ambient_energy",
		"tonemap_exposure",
		"fog_density",
		"fog_sky_affect",
		"glow_intensity",
		"glow_strength",
		"glow_bloom",
		"glow_hdr_threshold",
		"glow_hdr_scale",
		"light_energy",
		"night_factor",
		"lights_factor",
		"road_sheen",
		"day_actors_visible",
		"ocean_sss",
		"ocean_glint",
		"twin_emit",
		"twin_refl",
		"twin_emall_emit",
		"twin_trav_emit",
	]
	for k in float_keys:
		out[k] = lerpf(float(a[k]), float(b[k]), t)

	var color_keys := [
		"sun_color",
		"horizon_tint",
		"ocean_bounce",
		"ambient_color",
		"fog_color",
		"light_color",
		"cloud_color",
		"ocean_shallow",
		"ocean_mid",
		"ocean_deep",
		"ocean_horizon",
		"ocean_foam",
		"ocean_sun_tint",
		"ocean_sky_lower_horizon",
		"ocean_sky_lower_deep",
		"twin_sky_zenith",
		"twin_sky_horizon",
		"twin_sea_refl",
		"twin_sun_glint",
		"twin_sign_color",
	]
	for k in color_keys:
		out[k] = (a[k] as Color).lerp(b[k] as Color, t)

	var sd_a := a["sun_dir"] as Vector3
	var sd_b := b["sun_dir"] as Vector3
	var sd := sd_a.lerp(sd_b, t)
	out["sun_dir"] = sd.normalized() if sd.length_squared() > 0.0001 else Vector3(0.0, 0.5, -0.86)

	var tsd_a := a["twin_sun_dir"] as Vector3
	var tsd_b := b["twin_sun_dir"] as Vector3
	var tsd := tsd_a.lerp(tsd_b, t)
	out["twin_sun_dir"] = tsd.normalized() if tsd.length_squared() > 0.0001 else Vector3(0.0, 0.5, 0.86)

	var lr_a := a["light_rot_deg"] as Vector3
	var lr_b := b["light_rot_deg"] as Vector3
	out["light_rot_deg"] = Vector3(
		lerpf(lr_a.x, lr_b.x, t),
		_lerp_angle_deg(lr_a.y, lr_b.y, t),
		lerpf(lr_a.z, lr_b.z, t)
	)
	out["is_night"] = float(out["night_factor"]) >= 0.5
	return out


## Evaluates continuous 24h lighting/sky/material parameters for any clock hour in [0, 24).
static func evaluate_time(time_hours: float) -> Dictionary:
	var h := fposmod(time_hours, 24.0)
	var day := _preset_day()
	var sunset := _preset_sunset()
	var dawn := _preset_dawn()
	var night := _preset_night()

	var state: Dictionary
	if h < 4.75:
		state = _blend_presets(night, night, 0.0, h)
	elif h < 5.85:
		var t := _smooth01((h - 4.75) / (5.85 - 4.75))
		state = _blend_presets(night, dawn, t, h)
	elif h < 7.5:
		var t := _smooth01((h - 5.85) / (7.5 - 5.85))
		state = _blend_presets(dawn, day, t, h)
	elif h < 15.75:
		state = _blend_presets(day, day, 0.0, h)
		# Gentle daytime sun arc drift so shadows slowly shift while cruising in daytime
		var arc := clampf((h - 7.5) / (15.75 - 7.5), 0.0, 1.0)
		var base_rot := state["light_rot_deg"] as Vector3
		state["light_rot_deg"] = Vector3(
			lerpf(-28.0, -44.0, sin(arc * PI) * 0.85 + 0.15),
			lerpf(28.0, -52.0, arc),
			base_rot.z
		)
	elif h < 17.85:
		var t := _smooth01((h - 15.75) / (17.85 - 15.75))
		state = _blend_presets(day, sunset, t, h)
	elif h < 19.35:
		var t := _smooth01((h - 17.85) / (19.35 - 17.85))
		state = _blend_presets(sunset, night, t, h)
		# Smoothly dip direct light & sun/moon corona across the horizon handoff (sun sets -> moon rises)
		var handoff := sin(t * PI)
		state["light_energy"] = float(state["light_energy"]) * (1.0 - 0.32 * handoff)
		state["sun_glow_strength"] = float(state["sun_glow_strength"]) * (1.0 - 0.78 * handoff)
		var sc := state["sun_color"] as Color
		state["sun_color"] = sc * (1.0 - 0.68 * handoff)
	else:
		state = _blend_presets(night, night, 0.0, h)

	state["phase_name"] = get_phase_name(h)
	return state


static func get_phase_name(time_hours: float) -> String:
	var h := fposmod(time_hours, 24.0)
	if h < 5.0 or h >= 19.5:
		return "午夜霓虹"
	if h < 7.25:
		return "海上日出"
	if h < 16.0:
		return "晴朗白天"
	if h < 18.6:
		return "滨海日落"
	return "暮色初上"


static func format_clock(time_hours: float) -> String:
	var h := fposmod(time_hours, 24.0)
	var hh := int(floor(h)) % 24
	var mm := int(floor((h - floor(h)) * 60.0)) % 60
	return "%02d:%02d" % [hh, mm]


static func create_environment(
	parent: Node3D, initial_night: bool = false, graphics_profile: Dictionary = {}
) -> Dictionary:
	return create_environment_at_hour(
		parent, HOUR_NIGHT if initial_night else HOUR_DAY, graphics_profile
	)


static func create_environment_at_hour(
	parent: Node3D, initial_hours: float = HOUR_DAY, graphics_profile: Dictionary = {}
) -> Dictionary:
	var env := Environment.new()
	var sky_shader := load(SKY_SHADER_PATH) as Shader
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = sky_shader

	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.fog_enabled = true

	var we := WorldEnvironment.new()
	we.name = "XiamenWorldEnvironment"
	we.environment = env
	parent.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "XiamenSunMoonLight"
	sun.shadow_enabled = true
	parent.add_child(sun)

	var tex_cache: Dictionary = {
		DAY_SKY_PATH: load(DAY_SKY_PATH) as Texture2D,
		SUNSET_SKY_PATH: load(SUNSET_SKY_PATH) as Texture2D,
		NIGHT_SKY_PATH: load(NIGHT_SKY_PATH) as Texture2D,
	}

	var bundle := {
		"env": env,
		"sky_mat": sky_mat,
		"we": we,
		"sun": sun,
		"tex_cache": tex_cache,
		"last_sky_a": "",
		"last_sky_b": "",
	}
	apply_graphics_quality(bundle, graphics_profile)
	apply_environment_state(bundle, evaluate_time(initial_hours))
	return bundle


static func apply_graphics_quality(bundle: Dictionary, profile: Dictionary = {}) -> void:
	if bundle.is_empty():
		return
	var sun := bundle.get("sun") as DirectionalLight3D
	if sun == null:
		return
	var default_mode: int = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	var default_dist: float = 105.0 if (OS.has_feature("android") or OS.has_feature("ios")) else 150.0
	sun.directional_shadow_mode = (
		int(profile.get("shadow_mode", default_mode)) as DirectionalLight3D.ShadowMode
	)
	sun.directional_shadow_max_distance = float(profile.get("shadow_max_distance", default_dist))


static func apply_environment(bundle: Dictionary, is_night: bool) -> void:
	apply_environment_state(bundle, evaluate_time(HOUR_NIGHT if is_night else HOUR_DAY))


static func apply_environment_state(bundle: Dictionary, state: Dictionary) -> void:
	if bundle.is_empty() or state.is_empty():
		return
	var env := bundle.get("env") as Environment
	var sky_mat := bundle.get("sky_mat") as ShaderMaterial
	var sun := bundle.get("sun") as DirectionalLight3D
	if env == null or sky_mat == null or sun == null:
		return

	var tex_cache: Dictionary = bundle.get("tex_cache", {})
	var path_a := str(state.get("sky_path_a", DAY_SKY_PATH))
	var path_b := str(state.get("sky_path_b", path_a))
	var sky_blend := float(state.get("sky_blend", 0.0))

	if str(bundle.get("last_sky_a", "")) != path_a:
		var tex_a := tex_cache.get(path_a, null) as Texture2D
		if tex_a == null:
			tex_a = load(path_a) as Texture2D
			tex_cache[path_a] = tex_a
		if tex_a != null:
			sky_mat.set_shader_parameter("sky_atlas", tex_a)
		bundle["last_sky_a"] = path_a

	if sky_blend > 0.001 and str(bundle.get("last_sky_b", "")) != path_b:
		var tex_b := tex_cache.get(path_b, null) as Texture2D
		if tex_b == null:
			tex_b = load(path_b) as Texture2D
			tex_cache[path_b] = tex_b
		if tex_b != null:
			sky_mat.set_shader_parameter("sky_atlas_b", tex_b)
		bundle["last_sky_b"] = path_b

	sky_mat.set_shader_parameter("sky_blend", sky_blend)
	sky_mat.set_shader_parameter("sky_yaw_offset_a", float(state.get("sky_yaw_offset_a", 0.0)))
	sky_mat.set_shader_parameter("sky_yaw_offset_b", float(state.get("sky_yaw_offset_b", 0.0)))
	sky_mat.set_shader_parameter("sky_exposure", float(state.get("sky_exposure", 1.0)))
	sky_mat.set_shader_parameter("sun_dir", state.get("sun_dir", DAY_SUN_DIR))
	sky_mat.set_shader_parameter("sun_color", state.get("sun_color", Color(1.0, 0.96, 0.86, 1.0)))
	sky_mat.set_shader_parameter("horizon_tint", state.get("horizon_tint", Color(0.76, 0.89, 0.98, 1.0)))
	sky_mat.set_shader_parameter("ocean_bounce", state.get("ocean_bounce", Color(0.16, 0.46, 0.68, 1.0)))
	sky_mat.set_shader_parameter("horizon_blend_strength", float(state.get("horizon_blend_strength", 0.42)))
	sky_mat.set_shader_parameter("sun_glow_strength", float(state.get("sun_glow_strength", 1.6)))

	var sky_contrib := float(state.get("ambient_sky_contrib", 1.0))
	if sky_contrib >= 0.98:
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	else:
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = state.get("ambient_color", Color(0.20, 0.29, 0.46, 1.0))
		env.ambient_light_sky_contribution = sky_contrib
	env.ambient_light_energy = float(state.get("ambient_energy", 0.95))
	env.tonemap_exposure = float(state.get("tonemap_exposure", 1.04))
	env.fog_light_color = state.get("fog_color", Color(0.74, 0.87, 0.96, 1.0))
	env.fog_density = float(state.get("fog_density", 0.00058))
	env.fog_sky_affect = float(state.get("fog_sky_affect", 0.18))

	var glow_i := float(state.get("glow_intensity", 0.0))
	if glow_i > 0.02:
		env.glow_enabled = true
		env.glow_normalized = false
		env.glow_intensity = glow_i
		env.glow_strength = float(state.get("glow_strength", 0.90))
		env.glow_bloom = float(state.get("glow_bloom", 0.12))
		env.glow_hdr_threshold = float(state.get("glow_hdr_threshold", 1.05))
		env.glow_hdr_scale = float(state.get("glow_hdr_scale", 1.80))
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	else:
		env.glow_enabled = false

	sun.rotation_degrees = state.get("light_rot_deg", Vector3(-42.0, -38.0, 0.0))
	sun.light_color = state.get("light_color", Color(1.0, 0.96, 0.88, 1.0))
	sun.light_energy = float(state.get("light_energy", 1.38))


static func apply_to_scene(
	bundle: Dictionary,
	is_night: bool,
	world: XiamenWorldManager = null,
	track: HuandaoTrackBuilder = null,
	cars: Array = []
) -> void:
	apply_time_to_scene(bundle, HOUR_NIGHT if is_night else HOUR_DAY, world, track, cars)


static func apply_time_to_scene(
	bundle: Dictionary,
	time_hours: float,
	world: XiamenWorldManager = null,
	track: HuandaoTrackBuilder = null,
	cars: Array = []
) -> Dictionary:
	var state := evaluate_time(time_hours)
	apply_environment_state(bundle, state)
	if world != null and is_instance_valid(world):
		world.apply_time_of_day(state)
	if track != null and is_instance_valid(track):
		track.apply_time_of_day(state)
	for car_var in cars:
		if car_var != null and is_instance_valid(car_var):
			var obj := car_var as Object
			if obj.has_method("apply_time_of_day"):
				obj.call("apply_time_of_day", state)
			elif obj.has_method("set_night_mode"):
				obj.call("set_night_mode", bool(state.get("is_night", false)))
	return state
