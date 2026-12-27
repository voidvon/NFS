class_name CarLightController
extends RefCounted

## Unified per-vehicle exterior lighting controller for ArcadeCar & ShowroomStage.
## - Modern supercars (2020-2021 A8 models: Ferrari 488 Challenge Evo, AMG GT Black Series):
##     Daytime front LED DRL + signature LED taillights always on; brighter at dusk/night/rain/tunnel;
##     strong brake flash + CHMSL / F1 rain brake light; reverse gear white lamps.
## - Classic 2001-2005 performance cars (NFS:MW models: 911 GT2/Turbo/997S, BMW M3 GTR / E46):
##     Daytime front & rear running lights off (brake & reverse still work); auto-lit headlights +
##     rich red taillights at dusk/night/rain/tunnel; strong brake flash + CHMSL; reverse white lamps.
## 100% WebGL 2 (gl_compatibility) & Mobile safe: keeps emission_enabled=true on cloned materials
## so toggling lights never triggers shader relink hitches.

const FERRARI_RING_UV_OFFSET := Vector3(0.267, 0.3501, 0.0)
const FERRARI_REVERSE_UV_CENTER := Vector2(0.178, 0.183)
const FERRARI_REVERSE_UV_RADIUS := 0.082

const DEFAULT_PROFILE: Dictionary = {
	"has_front_drl": false,
	"has_rear_drl": false,
	"front_drl_energy": 0.0,
	"front_night_energy": 2.6,
	"tail_drl_energy": 0.0,
	"tail_night_energy": 2.15,
	"brake_day_energy": 4.6,
	"brake_night_energy": 5.8,
	"reverse_energy": 3.0,
	"headlight_color": Color(0.95, 0.97, 1.0, 1.0),
	"headlight_lum_min": 0.44,
}

# Local GLB coordinates: -X rear, Y up, ±Z sides. Mirror the main lamps only.
const CAR_LIGHT_PROFILES: Dictionary = {
	"FERRARI_488_CHALLENGE_EVO": {
		"tail_centre": Vector3(-1.98, 0.827, 0.82),
		"tail_radius": Vector3(0.30, 0.25, 0.25),
		"has_front_drl": true,
		"has_rear_drl": true,
		"front_drl_energy": 1.85,
		"front_night_energy": 3.5,
		"tail_drl_energy": 1.95,
		"tail_night_energy": 2.35,
		"brake_day_energy": 5.2,
		"brake_night_energy": 6.8,
		"reverse_energy": 3.2,
		"headlight_color": Color(0.92, 0.96, 1.0, 1.0),
		"fix_ferrari_ring_uv": true,
		"synth_ferrari_reverse": true,
	},
	"AMG_GT_BLACK_SERIES": {
		"tail_centre": Vector3(-2.10, 0.73, 0.59),
		"tail_radius": Vector3(0.45, 0.21, 0.42),
		"has_front_drl": true,
		"has_rear_drl": true,
		"front_drl_energy": 1.95,
		"front_night_energy": 3.5,
		"tail_drl_energy": 1.65,
		"tail_night_energy": 2.05,
		"brake_day_energy": 4.8,
		"brake_night_energy": 6.2,
		"reverse_energy": 3.0,
		"headlight_color": Color(0.94, 0.98, 1.0, 1.0),
		"mask_amg_front_only": true,
	},
	"911GT2": {
		"tail_centre": Vector3(-2.06, 0.54, 0.61),
		"has_front_drl": false,
		"has_rear_drl": false,
		"front_drl_energy": 0.0,
		"front_night_energy": 3.0,
		"tail_drl_energy": 0.0,
		"tail_night_energy": 1.38,
		"brake_day_energy": 4.8,
		"brake_night_energy": 6.0,
		"reverse_energy": 3.0,
		"headlight_color": Color(0.96, 0.97, 1.0, 1.0),
		"headlight_lum_min": 0.44,
		"reverse_rect": Rect2(0.04, 0.14, 0.82, 0.38),
		"chmsl_rect": Rect2(0.00, 0.00, 0.35, 0.14),
	},
	"911TURBO": {
		"tail_centre": Vector3(-2.06, 0.54, 0.61),
		"has_front_drl": false,
		"has_rear_drl": false,
		"front_drl_energy": 0.0,
		"front_night_energy": 3.0,
		"tail_drl_energy": 0.0,
		"tail_night_energy": 1.38,
		"brake_day_energy": 4.8,
		"brake_night_energy": 6.0,
		"reverse_energy": 3.0,
		"headlight_color": Color(0.96, 0.97, 1.0, 1.0),
		"headlight_lum_min": 0.44,
		"reverse_rect": Rect2(0.04, 0.14, 0.82, 0.38),
		"chmsl_rect": Rect2(0.00, 0.00, 0.35, 0.14),
	},
	"997S": {
		"tail_centre": Vector3(-2.00, 0.50, 0.61),
		"has_front_drl": false,
		"has_rear_drl": false,
		"front_drl_energy": 0.0,
		"front_night_energy": 3.5,
		"tail_drl_energy": 0.0,
		"tail_night_energy": 1.28,
		"brake_day_energy": 4.6,
		"brake_night_energy": 5.8,
		"reverse_energy": 2.9,
		"headlight_color": Color(0.94, 0.97, 1.0, 1.0),
		"headlight_lum_min": 0.48,
		"reverse_rect": Rect2(0.16, 0.08, 0.74, 0.36),
		"chmsl_rect": Rect2(0.00, 0.75, 1.00, 0.25),
	},
	"BMWM3GTRE46": {
		"tail_centre": Vector3(-1.96, 0.64, 0.56),
		"has_front_drl": false,
		"has_rear_drl": false,
		"front_drl_energy": 0.0,
		"front_night_energy": 3.0,
		"tail_drl_energy": 0.0,
		"tail_night_energy": 1.48,
		"brake_day_energy": 5.0,
		"brake_night_energy": 6.2,
		"reverse_energy": 3.0,
		"headlight_color": Color(1.0, 0.95, 0.84, 1.0),
		"headlight_lum_min": 0.42,
		"reverse_rect": Rect2(0.69, 0.15, 0.23, 0.18),
		"chmsl_rect": Rect2(0.00, 0.00, 0.60, 0.24),
	},
	"BMWM3GTR": {
		"tail_centre": Vector3(-1.96, 0.64, 0.56),
		"has_front_drl": false,
		"has_rear_drl": false,
		"front_drl_energy": 0.0,
		"front_night_energy": 3.0,
		"tail_drl_energy": 0.0,
		"tail_night_energy": 1.45,
		"brake_day_energy": 4.8,
		"brake_night_energy": 6.0,
		"reverse_energy": 3.0,
		"headlight_color": Color(0.96, 0.97, 1.0, 1.0),
		"headlight_lum_min": 0.42,
		"reverse_rect": Rect2(0.69, 0.15, 0.23, 0.18),
		"chmsl_rect": Rect2(0.00, 0.00, 0.60, 0.24),
	},
}

static var _mask_cache: Dictionary = {}
static var _ferrari_reverse_tex: ImageTexture = null

var _car_id: String = ""
var _profile: Dictionary = DEFAULT_PROFILE
var _entries: Array[Dictionary] = []
var _tail_paint: Array[ShaderMaterial] = []
var _initialized: bool = false
var _last_lf: float = -1.0
var _last_braking: bool = false
var _last_reversing: bool = false


static func get_profile(car_id: String) -> Dictionary:
	return CAR_LIGHT_PROFILES.get(car_id, DEFAULT_PROFILE) as Dictionary


static func has_front_drl(car_id: String) -> bool:
	return bool(get_profile(car_id).get("has_front_drl", false))


static func has_rear_drl(car_id: String) -> bool:
	return bool(get_profile(car_id).get("has_rear_drl", false))


## Configures a static showcase / garage car visual (modern supercars display crisp DRL + signature
## taillights, reverse lamps & brake overlays are cleanly off).
static func setup_showroom_lights(root: Node, car_id: String) -> CarLightController:
	var ctrl := CarLightController.new()
	ctrl.setup(root, car_id)
	ctrl.update(0.0, false, false, true)
	return ctrl


func setup(root: Node, car_id: String) -> void:
	_car_id = car_id
	_profile = get_profile(car_id)
	_entries.clear()
	_tail_paint.clear()
	_initialized = false
	_last_lf = -1.0
	_last_braking = false
	_last_reversing = false
	if root == null:
		return
	_collect(root)


func update(lights_factor: float, braking: bool, reversing: bool, force: bool = false) -> void:
	var lf := clampf(lights_factor, 0.0, 1.0)
	if (
		not force
		and _initialized
		and _last_braking == braking
		and _last_reversing == reversing
		and absf(_last_lf - lf) < 0.015
	):
		return
	_initialized = true
	_last_lf = lf
	_last_braking = braking
	_last_reversing = reversing

	var front_drl := bool(_profile.get("has_front_drl", false))
	var rear_drl := bool(_profile.get("has_rear_drl", false))
	var front_drl_e := float(_profile.get("front_drl_energy", 0.0))
	var front_night_e := float(_profile.get("front_night_energy", 2.6))
	var tail_drl_e := float(_profile.get("tail_drl_energy", 0.0))
	var tail_night_e := float(_profile.get("tail_night_energy", 2.15))
	var brake_day_e := float(_profile.get("brake_day_energy", 4.6))
	var brake_night_e := float(_profile.get("brake_night_energy", 5.8))
	var reverse_e := float(_profile.get("reverse_energy", 3.0))
	var head_col := _profile.get("headlight_color", Color(0.95, 0.97, 1.0, 1.0)) as Color
	var brake_e := lerpf(brake_day_e, brake_night_e, lf)
	var tail_on := rear_drl or lf > (0.05 if reversing else 0.02)
	var tail_e := lerpf(tail_drl_e if rear_drl else 0.0, tail_night_e, lf)
	var spill := tail_e * lerpf(0.035, 0.085, lf)
	if braking:
		spill = brake_e * 0.08
	elif not tail_on:
		spill = 0.0
	for paint in _tail_paint:
		paint.set_shader_parameter(&"tail_spill", spill)

	for entry in _entries:
		var kind: String = str(entry["kind"])
		var mi := entry["mesh"] as MeshInstance3D
		var mat := entry["mat"] as BaseMaterial3D
		if mi == null or not is_instance_valid(mi) or mat == null:
			continue

		if kind == "overlay_brake":
			mi.visible = braking
			if braking:
				mat.albedo_color = Color(1.0, 0.92, 0.88, 1.0)
				mat.emission_enabled = true
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				mat.emission = Color(1.0, 0.26, 0.14, 1.0)
				mat.emission_energy_multiplier = brake_e

		elif kind == "position_back":
			var show_tail := rear_drl or braking or lf > 0.02
			mi.visible = show_tail
			if show_tail:
				mat.emission_enabled = true
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				if braking:
					mat.albedo_color = Color(1.0, 0.90, 0.84, 1.0)
					mat.emission = Color(1.0, 0.26, 0.14, 1.0)
					mat.emission_energy_multiplier = brake_e * 0.92
				else:
					var alpha := lerpf(0.88 if rear_drl else 0.0, 0.98, lf)
					mat.albedo_color = Color(
						lerpf(0.86, 0.96, lf),
						lerpf(0.20, 0.24, lf),
						lerpf(0.16, 0.18, lf),
						clampf(alpha, 0.0, 1.0)
					)
					mat.emission = Color(1.0, 0.12, 0.06, 1.0)
					mat.emission_energy_multiplier = tail_e

		elif kind == "position_front":
			var show_front := front_drl or lf > 0.02
			mi.visible = show_front
			if show_front:
				var base_fe := front_drl_e if front_drl else 0.0
				var fe := lerpf(base_fe, front_night_e, lf)
				var fa := lerpf(0.90 if front_drl else 0.0, 1.0, lf)
				mat.albedo_color = Color(head_col.r, head_col.g, head_col.b, clampf(fa, 0.0, 1.0))
				mat.emission_enabled = true
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				mat.emission = head_col
				mat.emission_energy_multiplier = fe

		elif kind == "overlay_reverse":
			mi.visible = reversing
			if reversing:
				mat.albedo_color = Color(0.98, 0.99, 1.0, 0.96)
				mat.emission_enabled = true
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				mat.emission = Color(0.96, 0.98, 1.0, 1.0)
				mat.emission_energy_multiplier = reverse_e * lerpf(0.90, 1.15, lf)

		elif kind == "lens_tail":
			var masks: Dictionary = entry["masks"]
			mat.emission_enabled = true
			mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
			mat.emission = Color(1.0, 1.0, 1.0, 1.0)
			if braking and reversing:
				mat.emission_texture = masks.get("brake_rev", masks.get("brake"))
				mat.emission_energy_multiplier = brake_e
			elif braking:
				mat.emission_texture = masks.get("brake")
				mat.emission_energy_multiplier = brake_e
			elif reversing:
				if tail_on:
					mat.emission_texture = masks.get("tail_rev", masks.get("rev"))
					mat.emission_energy_multiplier = lerpf(reverse_e, maxf(reverse_e, tail_night_e * 1.45), lf)
				else:
					mat.emission_texture = masks.get("rev")
					mat.emission_energy_multiplier = reverse_e
			elif tail_on:
				mat.emission_texture = masks.get("tail")
				mat.emission_energy_multiplier = tail_e
			else:
				mat.emission_texture = masks.get("tail")
				mat.emission_energy_multiplier = 0.0

		elif kind == "lens_head":
			mat.emission_enabled = true
			mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
			mat.emission = head_col
			if front_drl or lf > 0.02:
				var base_he := front_drl_e if front_drl else 0.0
				mat.emission_energy_multiplier = lerpf(base_he, front_night_e, lf)
			else:
				mat.emission_energy_multiplier = 0.0


func _collect(root: Node) -> void:
	var fix_ferrari_uv := bool(_profile.get("fix_ferrari_ring_uv", false))
	var synth_ferrari_rev := bool(_profile.get("synth_ferrari_reverse", false))
	var mask_amg_front := bool(_profile.get("mask_amg_front_only", false))
	var head_lum_min := float(_profile.get("headlight_lum_min", 0.44))
	var centre: Vector3 = _profile.get("tail_centre", Vector3.ZERO)
	var radius: Vector3 = _profile.get("tail_radius", Vector3(0.48, 0.25, 0.42))

	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				var nlow := mi.name.to_lower()
				if nlow.contains("lights_brakes"):
					var mat := _clone_surface_material(mi, 0)
					if mat != null:
						mat.emission_enabled = true
						mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
						_entries.append({"kind": "overlay_brake", "mesh": mi, "mat": mat})
				elif nlow.contains("lights_position_back"):
					var mat := _clone_surface_material(mi, 0)
					if mat != null:
						if fix_ferrari_uv:
							# Ferrari 488 GLB maps lights_position_back onto an unpainted slot in
							# f488_glows.png; offsetting UV onto the exact matching twin-ring red
							# band restores crisp circular LED taillights without touching the GLB.
							mat.uv1_offset = FERRARI_RING_UV_OFFSET
						mat.emission_enabled = true
						mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
						_entries.append({"kind": "position_back", "mesh": mi, "mat": mat})
				elif nlow.contains("lights_position_front_and_back"):
					var mat := _clone_surface_material(mi, 0)
					if mat != null:
						if mask_amg_front and mat.albedo_texture != null:
							var front_tex := _get_amg_front_only_tex(mat.albedo_texture)
							if front_tex != null:
								mat.albedo_texture = front_tex
								mat.emission_texture = front_tex
						mat.emission_enabled = true
						mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
						_entries.append({"kind": "position_front", "mesh": mi, "mat": mat})
				elif nlow.contains("lights_reverse"):
					var mat := _clone_surface_material(mi, 0)
					if mat != null:
						if synth_ferrari_rev:
							var rev_tex := _get_ferrari_reverse_tex()
							mat.albedo_texture = rev_tex
							mat.emission_texture = rev_tex
						mat.emission_enabled = true
						mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
						mi.visible = false
						_entries.append({"kind": "overlay_reverse", "mesh": mi, "mat": mat})
				else:
					for s in range(mi.mesh.get_surface_count()):
						var src := mi.get_active_material(s)
						if src is ShaderMaterial and centre != Vector3.ZERO:
							var paint := src as ShaderMaterial
							if (
								paint.shader != null
								and paint.shader.resource_path == CarPaintEnhancer.CAR_PAINT_SHADER_PATH
								and mi.get_aabb().position.x < centre.x + radius.x
							):
								paint.set_shader_parameter(&"tail_centre", centre)
								paint.set_shader_parameter(&"tail_inv_radius", radius.inverse())
								_tail_paint.append(paint)
							continue
						if not (src is BaseMaterial3D):
							continue
						var mlow := (src as BaseMaterial3D).resource_name.to_lower()
						var is_tail_lens := (
							mlow.contains("__brakelight")
							or mlow == "brakelight"
							or mlow.contains("taillight")
						)
						var is_head_lens := (
							mlow.contains("__headlightreflector")
							or mlow == "headlightreflector"
						)
						if is_tail_lens:
							var mat := _clone_surface_material(mi, s)
							if mat != null:
								var masks := _get_nfsmw_tail_masks(mat.albedo_texture)
								if not masks.is_empty():
									mat.emission_texture = masks.get("tail")
								mat.emission_enabled = true
								mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
								mat.emission = Color(1.0, 1.0, 1.0, 1.0)
								mat.emission_energy_multiplier = 0.0
								_entries.append({
									"kind": "lens_tail",
									"mesh": mi,
									"mat": mat,
									"masks": masks,
								})
						elif is_head_lens:
							var mat := _clone_surface_material(mi, s)
							if mat != null:
								var h_tex := _get_nfsmw_headlight_mask(mat.albedo_texture, head_lum_min)
								if h_tex != null:
									mat.emission_texture = h_tex
								mat.emission_enabled = true
								mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
								mat.emission = _profile.get("headlight_color", Color.WHITE) as Color
								mat.emission_energy_multiplier = 0.0
								_entries.append({
									"kind": "lens_head",
									"mesh": mi,
									"mat": mat,
								})
		for child in cur.get_children():
			stack.push_back(child)


static func _clone_surface_material(mi: MeshInstance3D, surf_idx: int) -> BaseMaterial3D:
	var src := mi.get_active_material(surf_idx)
	if not (src is BaseMaterial3D):
		return null
	var cloned := (src as BaseMaterial3D).duplicate() as BaseMaterial3D
	mi.set_surface_override_material(surf_idx, cloned)
	return cloned


static func _texture_cache_key(tex: Texture2D) -> String:
	if tex == null:
		return ""
	return tex.resource_path if not tex.resource_path.is_empty() else str(tex.get_rid().get_id())


static func _extract_rgba8(tex: Texture2D) -> Image:
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	return img


static func _get_amg_front_only_tex(src_tex: Texture2D) -> Texture2D:
	var key := "amg_front|" + _texture_cache_key(src_tex)
	if _mask_cache.has(key):
		return _mask_cache[key] as Texture2D
	var img := _extract_rgba8(src_tex)
	if img == null:
		return src_tex
	var w := img.get_width()
	var h := img.get_height()
	var cut_x := int(roundf(0.775 * float(w)))
	var cut_y := int(roundf(0.255 * float(h)))
	for y in range(cut_y):
		for x in range(cut_x):
			img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
	var out_tex := ImageTexture.create_from_image(img)
	_mask_cache[key] = out_tex
	return out_tex


static func _get_ferrari_reverse_tex() -> ImageTexture:
	if _ferrari_reverse_tex != null:
		return _ferrari_reverse_tex
	const SZ: int = 64
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in range(SZ):
		var v := (float(y) + 0.5) / float(SZ)
		for x in range(SZ):
			var u := (float(x) + 0.5) / float(SZ)
			var du := u - FERRARI_REVERSE_UV_CENTER.x
			var dv := v - FERRARI_REVERSE_UV_CENTER.y
			var dist := sqrt(du * du + dv * dv)
			# Crisp inner LED lamp disc right inside the twin circular taillight housings.
			var core := 1.0 - smoothstep(FERRARI_REVERSE_UV_RADIUS * 0.48, FERRARI_REVERSE_UV_RADIUS, dist)
			if core > 0.01:
				var a := clampf(core * 1.12, 0.0, 1.0)
				img.set_pixel(x, y, Color(0.96 * core, 0.98 * core, 1.0 * core, a))
			else:
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
	_ferrari_reverse_tex = ImageTexture.create_from_image(img)
	return _ferrari_reverse_tex


func _get_nfsmw_tail_masks(src_tex: Texture2D) -> Dictionary:
	if src_tex == null:
		return {}
	var key := "nfsmw_tail|%s|%s" % [_car_id, _texture_cache_key(src_tex)]
	if _mask_cache.has(key):
		return _mask_cache[key] as Dictionary
	var img := _extract_rgba8(src_tex)
	if img == null:
		return {"tail": src_tex, "brake": src_tex, "rev": src_tex, "tail_rev": src_tex, "brake_rev": src_tex}

	var w := img.get_width()
	var h := img.get_height()
	var rev_rect: Rect2 = _profile.get("reverse_rect", Rect2()) as Rect2
	var chmsl_rect: Rect2 = _profile.get("chmsl_rect", Rect2()) as Rect2
	var has_rev_rect := rev_rect.size.x > 0.0 and rev_rect.size.y > 0.0
	var has_chmsl_rect := chmsl_rect.size.x > 0.0 and chmsl_rect.size.y > 0.0

	var tail_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var brake_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rev_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var tail_rev_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var brake_rev_img := Image.create(w, h, false, Image.FORMAT_RGBA8)

	for y in range(h):
		var v := (float(y) + 0.5) / float(h)
		for x in range(w):
			var u := (float(x) + 0.5) / float(w)
			var c := img.get_pixel(x, y)
			var redness := clampf((c.r - maxf(c.g, c.b) - 0.10) / 0.30, 0.0, 1.0)
			var lum := 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
			var mx := maxf(c.r, maxf(c.g, c.b))
			var mn := minf(c.r, minf(c.g, c.b))
			var sat := (mx - mn) / maxf(mx, 0.001)

			var in_chmsl := has_chmsl_rect and chmsl_rect.has_point(Vector2(u, v))
			var in_rev := has_rev_rect and rev_rect.has_point(Vector2(u, v))

			var tail_col := Color(0.0, 0.0, 0.0, 1.0)
			if redness > 0.01 and not in_chmsl:
				var r_v := clampf(c.r * 1.18, 0.0, 1.0) * redness
				tail_col = Color(r_v, c.g * 0.20 * redness, c.b * 0.08 * redness, 1.0)

			var brake_col := tail_col
			if in_chmsl:
				if redness > 0.01:
					var r_c := clampf(c.r * 1.20, 0.0, 1.0) * redness
					brake_col = Color(r_c, c.g * 0.22 * redness, c.b * 0.08 * redness, 1.0)
				elif lum > 0.36:
					# Clear-lens CHMSL bar (e.g., 997S, BMW E46) glows rich red on brake press.
					var b_c := clampf((lum - 0.30) / 0.55, 0.0, 1.0)
					brake_col = Color(0.95 * b_c, 0.12 * b_c, 0.05 * b_c, 1.0)

			var rev_col := Color(0.0, 0.0, 0.0, 1.0)
			if in_rev and sat < 0.28 and lum > 0.44:
				var rw := clampf((lum - 0.36) / 0.52, 0.0, 1.0)
				rev_col = Color(rw * 0.96, rw * 0.98, rw, 1.0)

			var tr_col := Color(
				clampf(tail_col.r * 0.66 + rev_col.r, 0.0, 1.0),
				clampf(tail_col.g * 0.66 + rev_col.g, 0.0, 1.0),
				clampf(tail_col.b * 0.66 + rev_col.b, 0.0, 1.0),
				1.0
			)
			var br_col := Color(
				clampf(brake_col.r + rev_col.r * 0.78, 0.0, 1.0),
				clampf(brake_col.g + rev_col.g * 0.78, 0.0, 1.0),
				clampf(brake_col.b + rev_col.b * 0.78, 0.0, 1.0),
				1.0
			)

			tail_img.set_pixel(x, y, tail_col)
			brake_img.set_pixel(x, y, brake_col)
			rev_img.set_pixel(x, y, rev_col)
			tail_rev_img.set_pixel(x, y, tr_col)
			brake_rev_img.set_pixel(x, y, br_col)

	var bundle := {
		"tail": ImageTexture.create_from_image(tail_img),
		"brake": ImageTexture.create_from_image(brake_img),
		"rev": ImageTexture.create_from_image(rev_img),
		"tail_rev": ImageTexture.create_from_image(tail_rev_img),
		"brake_rev": ImageTexture.create_from_image(brake_rev_img),
	}
	_mask_cache[key] = bundle
	return bundle


static func _get_nfsmw_headlight_mask(src_tex: Texture2D, lum_min: float) -> Texture2D:
	if src_tex == null:
		return null
	var key := "nfsmw_head|%.2f|%s" % [lum_min, _texture_cache_key(src_tex)]
	if _mask_cache.has(key):
		return _mask_cache[key] as Texture2D
	var img := _extract_rgba8(src_tex)
	if img == null:
		return src_tex
	var w := img.get_width()
	var h := img.get_height()
	var out_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var c := img.get_pixel(x, y)
			var lum := 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
			# Exclude orange/amber corner turn-signal housings so only main white headlamp optics glow.
			var is_amber := (c.r - c.b) > 0.24 and c.g < 0.76 and c.r > 0.42
			if is_amber or lum <= lum_min:
				out_img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 1.0))
			else:
				var t := clampf((lum - lum_min) / maxf(0.95 - lum_min, 0.15), 0.0, 1.0)
				var g := pow(t, 1.25)
				out_img.set_pixel(x, y, Color(g, g, g, 1.0))
	var out_tex := ImageTexture.create_from_image(out_img)
	_mask_cache[key] = out_tex
	return out_tex
