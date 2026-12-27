class_name XiamenSkyAtmosphere
extends Node3D

const ENV_MODEL_DIR: String = "res://assets/models/env"
const SEA_Y: float = -1.6
const SKY_ASSET_IDS: Array[String] = [
	"sky_balloons_a",
	"sky_balloons_b",
	"sky_paragliders",
	"sky_helicopter",
	"sky_seagull",
	"sky_clouds",
	"sky_islands_bg",
	"sky_mtn_panoramas",
]

var _scenes: Dictionary = {}  # id -> PackedScene
var _pending: Dictionary = {}  # id -> res_path

var _anim_time: float = 0.0
var _balloons: Array[Dictionary] = []  # {node, base_pos, amp, freq, phase, yaw_speed, base_yaw}
var _paragliders: Array[Dictionary] = []  # {node, center, rx, rz, alt, speed, phase, scale}
var _seagulls: Array[Dictionary] = []  # {node, center, rx, rz, alt, speed, phase, bob_amp, scale}
var _clouds: Array[Dictionary] = []  # {node, base_pos, drift_x, drift_z, phase}

var _heli_root: Node3D
var _heli_rotor_top: Node3D
var _heli_rotor_tail: Node3D
var _heli_night_fx: Node3D
var _heli_phase: float = 0.25  # Starts right over Yanwu Bridge / Baicheng Bay ahead of start line!
var _balloons_root: Node3D
var _paragliders_root: Node3D
var _seagulls_root: Node3D
var _balloon_mats: Array[StandardMaterial3D] = []
var _cloud_mats: Array[StandardMaterial3D] = []
var _heli_fx_entries: Array[Dictionary] = []  # {mat, base_color}
var _is_night_mode: bool = false
var _last_tod_state: Dictionary = {}
var _stats: Dictionary = {}


func preload_assets_async(progress_cb: Callable = Callable()) -> void:
	var to_load: Array[String] = []
	for aid in SKY_ASSET_IDS:
		var path := "%s/%s.glb" % [ENV_MODEL_DIR, aid]
		if not _scenes.has(aid) and ResourceLoader.exists(path):
			if ResourceLoader.load_threaded_request(path, "PackedScene") == OK:
				_pending[aid] = path
				to_load.append(aid)
	var total := maxf(float(to_load.size()), 1.0)
	while not _pending.is_empty():
		var done: Array[String] = []
		var partial := 0.0
		for aid_var in _pending.keys():
			var aid: String = str(aid_var)
			var path: String = str(_pending[aid])
			var prog := []
			var st := ResourceLoader.load_threaded_get_status(path, prog)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				var res := ResourceLoader.load_threaded_get(path)
				if res is PackedScene:
					_scenes[aid] = res
				done.append(aid)
			elif (
				st == ResourceLoader.THREAD_LOAD_FAILED
				or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE
			):
				push_warning("XiamenSkyAtmosphere: failed loading %s" % path)
				done.append(aid)
			elif not prog.is_empty():
				partial += float(prog[0])
		for aid in done:
			_pending.erase(aid)
		if progress_cb.is_valid():
			var completed := total - float(_pending.size()) + partial
			progress_cb.call(clampf(completed / total, 0.0, 1.0))
		if not _pending.is_empty():
			await get_tree().process_frame


func _ensure_loaded_sync() -> void:
	for aid in SKY_ASSET_IDS:
		if _scenes.has(aid):
			continue
		var path := "%s/%s.glb" % [ENV_MODEL_DIR, aid]
		if ResourceLoader.exists(path):
			var res := load(path)
			if res is PackedScene:
				_scenes[aid] = res


func build_atmosphere() -> void:
	_ensure_loaded_sync()
	var is_mobile := OS.has_feature("android") or OS.has_feature("ios")
	_build_hot_air_balloons(is_mobile)
	_build_paragliders(is_mobile)
	_build_patrol_helicopter()
	_build_seagull_flocks(is_mobile)
	_build_3d_clouds(is_mobile)
	_build_offshore_islands_and_mountains(is_mobile)
	if not _last_tod_state.is_empty():
		apply_time_of_day(_last_tod_state)
	else:
		set_night_mode(_is_night_mode)
	_update_dynamic_actors(0.0)


func set_night_mode(is_night: bool) -> void:
	apply_time_of_day(
		XiamenTimeOfDay.evaluate_time(
			XiamenTimeOfDay.HOUR_NIGHT if is_night else XiamenTimeOfDay.HOUR_DAY
		)
	)


func apply_time_of_day(state: Dictionary) -> void:
	if state.is_empty():
		return
	_last_tod_state = state
	var nf := clampf(float(state.get("night_factor", 0.0)), 0.0, 1.0)
	var lf := clampf(float(state.get("lights_factor", nf)), 0.0, 1.0)
	var show_day_actors := float(state.get("day_actors_visible", 1.0 - nf)) >= 0.45
	_is_night_mode = nf >= 0.5

	if _balloons_root != null and is_instance_valid(_balloons_root):
		_balloons_root.visible = show_day_actors
	if _paragliders_root != null and is_instance_valid(_paragliders_root):
		_paragliders_root.visible = show_day_actors
	if _seagulls_root != null and is_instance_valid(_seagulls_root):
		_seagulls_root.visible = show_day_actors

	var show_heli_fx := lf > 0.15
	if _heli_night_fx != null and is_instance_valid(_heli_night_fx):
		_heli_night_fx.visible = show_heli_fx
	for entry in _heli_fx_entries:
		var m := entry["mat"] as StandardMaterial3D
		var bc := entry["base_color"] as Color
		if m != null:
			m.albedo_color = Color(bc.r * lf, bc.g * lf, bc.b * lf, 1.0)

	var cloud_col := state.get("cloud_color", Color(1.0, 0.99, 0.97, 0.68)) as Color
	for cm in _cloud_mats:
		if cm != null:
			cm.albedo_color = cloud_col


func get_stats() -> Dictionary:
	return _stats.duplicate()


func _process(delta: float) -> void:
	_anim_time += delta
	_update_dynamic_actors(delta)


func _update_dynamic_actors(delta: float) -> void:
	var t := _anim_time

	for b in _balloons:
		var node: Node3D = b["node"]
		var bp: Vector3 = b["base_pos"]
		var dy := sin(t * float(b["freq"]) + float(b["phase"])) * float(b["amp"])
		node.position = Vector3(bp.x, bp.y + dy, bp.z)
		node.rotation.y = float(b["base_yaw"]) + t * float(b["yaw_speed"])

	for pg in _paragliders:
		var node: Node3D = pg["node"]
		var c: Vector3 = pg["center"]
		var ang := t * float(pg["speed"]) + float(pg["phase"])
		var rx: float = float(pg["rx"])
		var rz: float = float(pg["rz"])
		var px := c.x + cos(ang) * rx
		var pz := c.z + sin(ang) * rz
		var py := float(pg["alt"]) + sin(ang * 2.0) * 2.4
		var vx := -sin(ang) * rx
		var vz := cos(ang) * rz
		var fwd := Vector3(vx, 0.0, vz).normalized()
		var sc: float = float(pg["scale"])
		var basis := Basis.looking_at(fwd, Vector3.UP)
		basis = basis.rotated(fwd, 0.14)  # Gentle inward glide bank
		node.transform = Transform3D(basis.scaled(Vector3.ONE * sc), Vector3(px, py, pz))

	for sg in _seagulls:
		var node: Node3D = sg["node"]
		var c: Vector3 = sg["center"]
		var ang := t * float(sg["speed"]) + float(sg["phase"])
		var rx: float = float(sg["rx"])
		var rz: float = float(sg["rz"])
		var px := c.x + cos(ang) * rx
		var pz := c.z + sin(ang) * rz
		var py := float(sg["alt"]) + sin(t * 2.4 + float(sg["phase"])) * float(sg["bob_amp"])
		var vx := -sin(ang) * rx
		var vz := cos(ang) * rz
		var fwd := Vector3(vx, 0.0, vz).normalized()
		var sc: float = float(sg["scale"])
		var basis := Basis.looking_at(fwd, Vector3.UP)
		basis = basis.rotated(fwd, 0.22 + 0.08 * sin(t * 1.9 + float(sg["phase"])))
		node.transform = Transform3D(basis.scaled(Vector3.ONE * sc), Vector3(px, py, pz))

	if _heli_root != null:
		# Sweeping scenic coastal patrol loop above Yanwu Bridge & Baicheng Bay
		_heli_phase += delta * 0.055
		var a := _heli_phase
		var hpos := _eval_heli_path(a)
		var hnext := _eval_heli_path(a + 0.03)
		var hfwd := hnext - hpos
		hfwd.y = 0.0
		if hfwd.length_squared() > 0.0001:
			hfwd = hfwd.normalized()
		else:
			hfwd = Vector3.FORWARD
		var hb := Basis.looking_at(hfwd, Vector3.UP)
		hb = hb.rotated(hfwd, 0.12 * sin(a * 2.0))
		hb = hb.rotated(hb.x, -0.06)  # Slight nose-down forward cruise pitch
		_heli_root.transform = Transform3D(hb.scaled(Vector3.ONE * 1.25), hpos)
		if _heli_rotor_top != null:
			_heli_rotor_top.rotate_y(delta * 22.0)
		if _heli_rotor_tail != null:
			_heli_rotor_tail.rotate_x(delta * 30.0)

	for cl in _clouds:
		var node: Node3D = cl["node"]
		var bp: Vector3 = cl["base_pos"]
		var drift := sin(t * 0.025 + float(cl["phase"])) * 24.0
		node.position = Vector3(
			bp.x + drift * float(cl["drift_x"]), bp.y, bp.z + drift * float(cl["drift_z"])
		)


func _eval_heli_path(a: float) -> Vector3:
	# Wide scenic oval over Yanwu Bridge -> Baicheng Bay -> Twin Towers coastal air corridor
	var cx := -1880.0
	var cz := 3190.0
	var x := cx + cos(a) * 320.0
	var z := cz + sin(a) * 160.0 + sin(a * 2.0) * 40.0
	var y := 48.0 + sin(a * 1.5) * 6.0
	return Vector3(x, y, z)


func _extract_named_meshes(aid: String) -> Dictionary:
	var out: Dictionary = {}
	if not _scenes.has(aid):
		return out
	var root := (_scenes[aid] as PackedScene).instantiate()
	if root == null:
		return out
	_walk_named_meshes(root, out)
	root.free()
	return out


func _walk_named_meshes(node: Node, out: Dictionary) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null and mi.mesh.get_surface_count() > 0:
			# Each sky variant has its own mesh. Retain its imported distance LODs.
			var mesh := mi.mesh
			if mesh.get_surface_count() > 1:
				var first := ArrayMesh.new()
				first.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.surface_get_arrays(0))
				mesh = first
			out[node.name] = {"mesh": mesh, "mat": mi.get_active_material(0)}
	for c in node.get_children():
		_walk_named_meshes(c, out)


func _prep_mat(raw_mat: Material, kind: String) -> StandardMaterial3D:
	var m: StandardMaterial3D
	if raw_mat is BaseMaterial3D:
		m = (raw_mat as BaseMaterial3D).duplicate() as StandardMaterial3D
	else:
		m = StandardMaterial3D.new()
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	match kind:
		"balloon":
			m.roughness = 0.78
			m.metallic = 0.0
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"paraglider":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold = 0.40
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.roughness = 0.80
			m.metallic = 0.0
		"seagull":
			m.roughness = 0.72
			m.metallic = 0.0
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"cloud":
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.albedo_color = Color(1.0, 0.99, 0.97, 0.68)
		"island":
			m.roughness = 0.92
			m.metallic = 0.0
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
		"mtn_alpha":
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
			m.alpha_scissor_threshold = 0.42
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.roughness = 0.92
			m.metallic = 0.0
		"mtn_solid":
			m.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.roughness = 0.92
			m.metallic = 0.0
	return m


func _build_hot_air_balloons(is_mobile: bool) -> void:
	var set_a := _extract_named_meshes("sky_balloons_a")
	var set_b := _extract_named_meshes("sky_balloons_b")
	var variants: Array[Dictionary] = []
	for d in [set_a, set_b]:
		for k in ["Balloon_0", "Balloon_1", "Balloon_2", "Balloon_3"]:
			if d.has(k):
				var item: Dictionary = d[k]
				var bmat := _prep_mat(item["mat"], "balloon")
				if bmat is StandardMaterial3D:
					_balloon_mats.append(bmat as StandardMaterial3D)
				variants.append({"mesh": item["mesh"], "mat": bmat})
	if variants.is_empty():
		return

	var root := Node3D.new()
	root.name = "HotAirBalloons"
	_balloons_root = root
	add_child(root)

	# Curated placements along the entire 7.35 km Huandao coastal skyline:
	# [pos, variant_idx, scale, amp_m, freq, phase, yaw_speed]
	var specs := [
		# --- Start Line & Yanwu Bridge immediate sightline (4 iconic colorful balloons!) ---
		[Vector3(-1890.0, 44.0, 3260.0), 0, 1.08, 4.2, 0.42, 0.0, 0.06],
		[Vector3(-1640.0, 66.0, 3390.0), 6, 1.22, 5.0, 0.36, 1.2, -0.05],
		[Vector3(-1980.0, 58.0, 3470.0), 2, 1.14, 4.6, 0.39, 2.3, 0.04],
		[Vector3(-1480.0, 52.0, 3280.0), 4, 1.04, 3.8, 0.46, 3.1, -0.06],
		# --- Baicheng / Hulishan / Zengcuo'an open coastal vista ---
		[Vector3(-620.0, 56.0, 3410.0), 1, 1.16, 4.8, 0.38, 0.7, 0.05],
		[Vector3(-260.0, 76.0, 3520.0), 3, 1.22, 5.2, 0.34, 1.9, -0.04],
		[Vector3(180.0, 66.0, 3350.0), 0, 1.08, 4.4, 0.41, 2.8, 0.05],
		# --- Huandao East / Huangcuo / Yefengzhai sweeping sea boulevard ---
		[Vector3(1560.0, 54.0, 2360.0), 4, 1.14, 4.6, 0.40, 0.4, -0.05],
		[Vector3(1940.0, 72.0, 2380.0), 6, 1.24, 5.2, 0.35, 1.6, 0.04],
		[Vector3(2360.0, 60.0, 2040.0), 2, 1.16, 4.5, 0.42, 2.5, -0.06],
		[Vector3(2680.0, 74.0, 1500.0), 3, 1.18, 4.8, 0.37, 3.6, 0.05],
		# --- Guanyinshan / Software Park II Finish skyline ---
		[Vector3(2990.0, 56.0, 760.0), 3, 1.12, 4.2, 0.44, 1.1, -0.05],
		[Vector3(3140.0, 70.0, 320.0), 0, 1.18, 4.8, 0.38, 2.2, 0.04],
	]

	var limit := 10 if is_mobile else specs.size()
	for idx in range(mini(limit, specs.size())):
		var sp: Array = specs[idx]
		var v: Dictionary = variants[int(sp[1]) % variants.size()]
		var mi := MeshInstance3D.new()
		mi.name = "Balloon_%d" % idx
		mi.mesh = v["mesh"] as Mesh
		mi.material_override = v["mat"] as Material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var sc: float = float(sp[2])
		mi.scale = Vector3.ONE * sc
		mi.position = sp[0]
		root.add_child(mi)
		(
			_balloons
			. append(
				{
					"node": mi,
					"base_pos": sp[0],
					"amp": float(sp[3]),
					"freq": float(sp[4]),
					"phase": float(sp[5]),
					"yaw_speed": float(sp[6]),
					"base_yaw": float(idx) * 0.9,
				}
			)
		)
	_stats["balloons"] = _balloons.size()


func _build_paragliders(is_mobile: bool) -> void:
	var raw := _extract_named_meshes("sky_paragliders")
	var variants: Array[Dictionary] = []
	for k in ["Paraglider_0", "Paraglider_1", "Paraglider_2", "Paraglider_3"]:
		if raw.has(k):
			var item: Dictionary = raw[k]
			variants.append({"mesh": item["mesh"], "mat": _prep_mat(item["mat"], "paraglider")})
	if variants.is_empty():
		return

	var root := Node3D.new()
	root.name = "CoastalParagliders"
	_paragliders_root = root
	add_child(root)

	# [center, rx, rz, alt, speed, phase, scale, variant]
	var specs := [
		[Vector3(-1560.0, 0.0, 2900.0), 110.0, 75.0, 86.0, 0.14, 0.3, 0.95, 0],
		[Vector3(-1240.0, 0.0, 2820.0), 125.0, 85.0, 102.0, -0.12, 2.1, 0.90, 1],
		[Vector3(-280.0, 0.0, 2940.0), 120.0, 80.0, 96.0, 0.13, 1.2, 0.95, 2],
		[Vector3(1180.0, 0.0, 2320.0), 130.0, 85.0, 98.0, -0.13, 0.8, 0.95, 3],
		[Vector3(1860.0, 0.0, 2180.0), 140.0, 95.0, 88.0, 0.12, 2.6, 0.92, 0],
		[Vector3(2460.0, 0.0, 1540.0), 120.0, 90.0, 92.0, -0.14, 1.7, 0.90, 1],
	]

	var limit := 4 if is_mobile else specs.size()
	for idx in range(mini(limit, specs.size())):
		var sp: Array = specs[idx]
		var v: Dictionary = variants[int(sp[7]) % variants.size()]
		var mi := MeshInstance3D.new()
		mi.name = "Paraglider_%d" % idx
		mi.mesh = v["mesh"] as Mesh
		mi.material_override = v["mat"] as Material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		(
			_paragliders
			. append(
				{
					"node": mi,
					"center": sp[0],
					"rx": float(sp[1]),
					"rz": float(sp[2]),
					"alt": float(sp[3]),
					"speed": float(sp[4]),
					"phase": float(sp[5]),
					"scale": float(sp[6]),
				}
			)
		)
	_stats["paragliders"] = _paragliders.size()


func _build_patrol_helicopter() -> void:
	if not _scenes.has("sky_helicopter"):
		return
	var inst := (_scenes["sky_helicopter"] as PackedScene).instantiate()
	if inst == null:
		return
	_heli_root = Node3D.new()
	_heli_root.name = "PatrolHelicopter"
	_heli_root.add_child(inst)
	_prepare_heli_nodes(inst)
	_build_heli_night_fx()
	add_child(_heli_root)
	_stats["helicopter"] = 1


func _build_heli_night_fx() -> void:
	if _heli_root == null:
		return
	_heli_night_fx = Node3D.new()
	_heli_night_fx.name = "HeliNightFX"
	_heli_night_fx.visible = _is_night_mode
	_heli_fx_entries.clear()

	var flare_tex: Texture2D = null
	var fpath := "res://assets/textures/env/fx_night_flare.png"
	if ResourceLoader.exists(fpath):
		flare_tex = load(fpath) as Texture2D

	var beacon_specs := [
		[Vector3(-1.4, 0.3, 0.0), Color(2.2, 0.22, 0.16, 1.0), Vector2(2.6, 1.4)],
		[Vector3(1.4, 0.3, 0.0), Color(0.24, 2.0, 0.55, 1.0), Vector2(2.6, 1.4)],
		[Vector3(0.0, 1.1, 4.2), Color(2.4, 0.25, 0.18, 1.0), Vector2(2.8, 1.6)],
	]
	for b_var in beacon_specs:
		var b: Array = b_var
		var qm := QuadMesh.new()
		qm.size = b[2] as Vector2
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = flare_tex
		mat.albedo_color = b[1] as Color
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_heli_fx_entries.append({"mat": mat, "base_color": b[1] as Color})
		qm.material = mat
		var mi := MeshInstance3D.new()
		mi.mesh = qm
		mi.position = b[0] as Vector3
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_heli_night_fx.add_child(mi)

	# Soft downward night coastal patrol searchlight cone
	var cone_m := CylinderMesh.new()
	cone_m.top_radius = 0.25
	cone_m.bottom_radius = 6.5
	cone_m.height = 42.0
	cone_m.radial_segments = 12
	cone_m.cap_top = false
	cone_m.cap_bottom = false
	var cone_mat := StandardMaterial3D.new()
	cone_mat.albedo_color = Color(0.18, 0.22, 0.30, 1.0)
	cone_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cone_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	cone_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	cone_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_heli_fx_entries.append({"mat": cone_mat, "base_color": Color(0.18, 0.22, 0.30, 1.0)})
	cone_m.material = cone_mat
	var cone_mi := MeshInstance3D.new()
	cone_mi.mesh = cone_m
	cone_mi.position = Vector3(0.0, -21.0, -8.5)
	cone_mi.rotation_degrees = Vector3(-22.0, 0.0, 0.0)
	cone_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_heli_night_fx.add_child(cone_mi)

	_heli_root.add_child(_heli_night_fx)


func _prepare_heli_nodes(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var raw_mat := mi.mesh.surface_get_material(0)
			if raw_mat is BaseMaterial3D:
				var m := (raw_mat as BaseMaterial3D).duplicate() as StandardMaterial3D
				m.roughness = 0.36
				m.metallic = 0.38
				mi.material_override = m
		if node.name == "RotorTop":
			_heli_rotor_top = mi
		elif node.name == "RotorTail":
			_heli_rotor_tail = mi
	for c in node.get_children():
		_prepare_heli_nodes(c)


func _build_seagull_flocks(is_mobile: bool) -> void:
	var raw := _extract_named_meshes("sky_seagull")
	if raw.is_empty():
		return
	var item: Dictionary = raw.values()[0]
	var mesh: Mesh = item["mesh"] as Mesh
	var mat := _prep_mat(item["mat"], "seagull")

	var root := Node3D.new()
	root.name = "CoastalSeagulls"
	_seagulls_root = root
	add_child(root)

	# 3 scenic coastal flocks: Yanwu Bridge sea side, Baicheng/Hulishan cove, Huandao East bay
	var flocks := [
		[Vector3(-1960.0, 0.0, 3190.0), 55.0, 40.0, 22.0, 5],
		[Vector3(-560.0, 0.0, 3220.0), 65.0, 45.0, 26.0, 4],
		[Vector3(1980.0, 0.0, 2140.0), 75.0, 50.0, 24.0, 5],
	]
	var idx := 0
	for fl_var in flocks:
		var fl: Array = fl_var
		var center: Vector3 = fl[0]
		var rx_base: float = float(fl[1])
		var rz_base: float = float(fl[2])
		var alt_base: float = float(fl[3])
		var count: int = mini(int(fl[4]), 3 if is_mobile else int(fl[4]))
		for k in range(count):
			var mi := MeshInstance3D.new()
			mi.name = "Seagull_%d" % idx
			mi.mesh = mesh
			mi.material_override = mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			root.add_child(mi)
			var spread := float(k) / float(maxi(count, 1))
			(
				_seagulls
				. append(
					{
						"node": mi,
						"center":
						center + Vector3(sin(spread * TAU) * 14.0, 0.0, cos(spread * TAU) * 14.0),
						"rx": rx_base + float(k % 3) * 11.0,
						"rz": rz_base + float((k + 1) % 3) * 9.0,
						"alt": alt_base + float(k) * 2.8,
						"speed": 0.34 + float(k % 3) * 0.04,
						"phase": spread * TAU + float(idx) * 0.4,
						"bob_amp": 1.1 + float(k % 2) * 0.6,
						"scale": 1.35 + float(k % 3) * 0.15,
					}
				)
			)
			idx += 1
	_stats["seagulls"] = _seagulls.size()


func _build_3d_clouds(is_mobile: bool) -> void:
	var raw := _extract_named_meshes("sky_clouds")
	var variants: Array[Dictionary] = []
	for i in range(6):
		var k := "Cloud_%d" % i
		if raw.has(k):
			var item: Dictionary = raw[k]
			var cmat := _prep_mat(item["mat"], "cloud")
			if cmat is StandardMaterial3D:
				_cloud_mats.append(cmat as StandardMaterial3D)
			variants.append({"mesh": item["mesh"], "mat": cmat})
	if variants.is_empty():
		return

	var root := Node3D.new()
	root.name = "LayeredClouds3D"
	add_child(root)

	# [pos, yaw_deg, scale, variant]
	var specs := [
		[Vector3(-1650.0, 175.0, 3520.0), 25.0, 1.05, 0],
		[Vector3(-1200.0, 205.0, 2780.0), -18.0, 1.25, 1],
		[Vector3(-420.0, 190.0, 3680.0), 40.0, 1.15, 2],
		[Vector3(380.0, 225.0, 2720.0), -35.0, 1.30, 3],
		[Vector3(1220.0, 195.0, 2680.0), 15.0, 1.15, 4],
		[Vector3(1980.0, 180.0, 2540.0), 55.0, 1.20, 5],
		[Vector3(2760.0, 210.0, 1680.0), 82.0, 1.15, 0],
		[Vector3(3150.0, 185.0, 740.0), 105.0, 1.10, 2],
		[Vector3(-2320.0, 215.0, 3380.0), -50.0, 1.20, 4],
		[Vector3(620.0, 235.0, 1850.0), 12.0, 1.35, 1],
	]

	var limit := 6 if is_mobile else specs.size()
	for idx in range(mini(limit, specs.size())):
		var sp: Array = specs[idx]
		var v: Dictionary = variants[int(sp[3]) % variants.size()]
		var mi := MeshInstance3D.new()
		mi.name = "Cloud3D_%d" % idx
		mi.mesh = v["mesh"] as Mesh
		mi.material_override = v["mat"] as Material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = sp[0]
		mi.rotation_degrees.y = float(sp[1])
		mi.scale = Vector3.ONE * float(sp[2])
		root.add_child(mi)
		(
			_clouds
			. append(
				{
					"node": mi,
					"base_pos": sp[0],
					"drift_x": cos(deg_to_rad(float(sp[1]))),
					"drift_z": sin(deg_to_rad(float(sp[1]))),
					"phase": float(idx) * 0.85,
				}
			)
		)
	_stats["clouds_3d"] = _clouds.size()


func _build_offshore_islands_and_mountains(is_mobile: bool) -> void:
	var root := Node3D.new()
	root.name = "HorizonIslandsAndMountains"
	add_child(root)

	# 1. Offshore 3D Background Islands sitting cleanly on open sea horizon (verified dry-free!)
	var isl_raw := _extract_named_meshes("sky_islands_bg")
	var isl_variants: Array[Dictionary] = []
	for k in ["Island_0", "Island_1"]:
		if isl_raw.has(k):
			var item: Dictionary = isl_raw[k]
			isl_variants.append({"mesh": item["mesh"], "mat": _prep_mat(item["mat"], "island")})

	var isl_count := 0
	if not isl_variants.is_empty():
		# [pos_xz, yaw_deg, scale_xz, scale_y, variant]
		var isl_specs := [
			[Vector2(-1520.0, 3960.0), 14.0, 0.44, 0.78, 0],
			[Vector2(-350.0, 4080.0), -20.0, 0.48, 0.82, 1],
			[Vector2(980.0, 3880.0), 32.0, 0.46, 0.78, 0],
			[Vector2(2360.0, 2940.0), 68.0, 0.46, 0.76, 1],
			[Vector2(3280.0, 1740.0), 96.0, 0.46, 0.78, 0],
			[Vector2(3820.0, 620.0), 112.0, 0.44, 0.74, 1],
		]
		var lim := 4 if is_mobile else isl_specs.size()
		for idx in range(mini(lim, isl_specs.size())):
			var sp: Array = isl_specs[idx]
			var v: Dictionary = isl_variants[int(sp[4]) % isl_variants.size()]
			var xz: Vector2 = sp[0]
			var mi := MeshInstance3D.new()
			mi.name = "OffshoreIsland_%d" % idx
			mi.mesh = v["mesh"] as Mesh
			mi.material_override = v["mat"] as Material
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.position = Vector3(xz.x, SEA_Y - 14.0, xz.y)
			mi.rotation_degrees.y = float(sp[1])
			mi.scale = Vector3(float(sp[2]), float(sp[3]), float(sp[2]))
			root.add_child(mi)
			isl_count += 1

	# 2. Subtropical Green Mountain Panoramas framing distant sea/coast skyline
	var mtn_raw := _extract_named_meshes("sky_mtn_panoramas")
	var mtn_groups: Array[Array] = []
	for gi in range(4):
		var grp: Array[Dictionary] = []
		for suf in ["solid", "alpha"]:
			var k := "MtnRidge_%d_%s" % [gi, suf]
			if mtn_raw.has(k):
				var item: Dictionary = mtn_raw[k]
				(
					grp
					. append(
						{
							"mesh": item["mesh"],
							"mat":
							_prep_mat(item["mat"], "mtn_alpha" if suf == "alpha" else "mtn_solid"),
						}
					)
				)
		if not grp.is_empty():
			mtn_groups.append(grp)

	var mtn_count := 0
	if not mtn_groups.is_empty():
		# Distant lush green ridges tucked cleanly behind offshore bay & inland horizon
		# [pos_xz, base_y, yaw_deg, scale_xz, scale_y, group_idx]
		var mtn_specs := [
			[Vector2(-2480.0, 4180.0), SEA_Y - 18.0, 102.0, 0.34, 0.30, 1],
			[Vector2(-1060.0, 4240.0), SEA_Y - 18.0, 82.0, 0.36, 0.30, 1],
			[Vector2(2880.0, 2660.0), SEA_Y - 18.0, 148.0, 0.34, 0.28, 3],
			[Vector2(3620.0, 1260.0), SEA_Y - 18.0, 178.0, 0.36, 0.30, 1],
		]
		var lim := 2 if is_mobile else mtn_specs.size()
		for idx in range(mini(lim, mtn_specs.size())):
			var sp: Array = mtn_specs[idx]
			var grp: Array = mtn_groups[int(sp[5]) % mtn_groups.size()]
			var holder := Node3D.new()
			holder.name = "DistantMountainRidge_%d" % idx
			var xz: Vector2 = sp[0]
			holder.position = Vector3(xz.x, float(sp[1]), xz.y)
			holder.rotation_degrees.y = float(sp[2])
			holder.scale = Vector3(float(sp[3]), float(sp[4]), float(sp[3]))
			for part in grp:
				var mi := MeshInstance3D.new()
				mi.mesh = part["mesh"] as Mesh
				mi.material_override = part["mat"] as Material
				mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				holder.add_child(mi)
			root.add_child(holder)
			mtn_count += 1

	_stats["offshore_islands"] = isl_count
	_stats["distant_mountains"] = mtn_count
