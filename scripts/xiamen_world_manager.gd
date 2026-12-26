class_name XiamenWorldManager
extends Node3D

const StageScenery = preload("res://scripts/stage_scenery.gd")
const MANIFEST_PATH: String = "res://resources/xiamen/xiamen_manifest.json"
const OVERVIEW_PATH: String = "res://resources/xiamen/xiamen_overview.json"
const HEIGHTMAP_BIN_PATH: String = "res://resources/xiamen/xiamen_heightmap.bin"
const HEIGHTMAP_META_PATH: String = "res://resources/xiamen/xiamen_heightmap.json"
const TERRAIN_BIN_PATH: String = "res://resources/xiamen/xiamen_terrain_mesh.bin"
const OCEAN_MASK_PATH: String = "res://resources/xiamen/xiamen_ocean_mask.png"
const COAST_LUT_PATH: String = "res://resources/xiamen/xiamen_coast_lut.png"
const ENV_TEX_DIR: String = "res://assets/textures/env"
const ENV_HQ_TEX_DIR: String = "res://assets/textures/env_hq"
const TERRAIN_TILES_X: int = 8
const TERRAIN_TILES_Z: int = 8

const TWIN_TOWER_A: Vector2 = Vector2(-2164.3, 2946.8)
const TWIN_TOWER_B: Vector2 = Vector2(-2112.3, 3002.0)
const GAOQI_TERM_POS: Vector2 = Vector2(220.0, -2740.0)
const GAOQI_TERM_YAW_DEG: float = 35.0

const CHUNK_SIZE: float = 500.0
const LOAD_RADIUS: int = 2  # 5x5 active streaming window (~2.5 km)
const UNLOAD_RADIUS: int = 3
const MAX_CHUNKS_PER_FRAME: int = 2

const SEA_Y: float = -1.6
const LAKE_Y: float = 0.15
const ISLAND_TOP_Y: float = 0.0

var overview: Dictionary = {}
var manifest: Dictionary = {}
var chunk_index: Dictionary = {}  # Vector2i -> Dictionary metadata
var loaded_chunks: Dictionary = {}  # Vector2i -> Node3D
var pending_queue: Array[Vector2i] = []
var landmarks: Array[Dictionary] = []
var excluded_way_ids: Dictionary = {}  # int -> true (consumed by HuandaoTrackBuilder)

var _last_center_chunk: Vector2i = Vector2i(99999, 99999)
var _materials: Dictionary = {}
var _road_mats: Dictionary = {}
var _bldg_mats: Dictionary = {}
var _bldg_shader: Shader
var _ocean_mat: ShaderMaterial
var hill_materials: Array[ShaderMaterial] = []
var _twin_towers_root: Node3D
var _is_night_mode: bool = false
var _chunk_root: Node3D
var _home_spawn: Transform3D = Transform3D.IDENTITY
var _island_poly: PackedVector2Array = PackedVector2Array()
var _major_roads: Array = []
var _track_builder: HuandaoTrackBuilder
var stage_scenery: StageScenery
var _scatter: XiamenScatterManager
var _sky_atmo: XiamenSkyAtmosphere
var _underpass_ramps: Array[Dictionary] = []  # {a: Vector2, b: Vector2}
var _stage_grid: Dictionary = {}  # Vector2i(cell 40m) -> Array[Vector3(x, y, z)]
var _stage_clear_hw: float = 0.0
var _skipped_buildings_count: int = 0

# Real-world 1:2 DEM heightmap (bilinear lookup for grounding buildings, roads, trees, landmarks)
var _hm_w: int = 0
var _hm_h: int = 0
var _hm_min_x: float = -3800.0
var _hm_max_x: float = 4300.0
var _hm_min_z: float = -4500.0
var _hm_max_z: float = 4400.0
var _hm_data: PackedFloat32Array = PackedFloat32Array()

# Cached terrain RGBA surface-weight lookup grid matching xiamen_terrain.gdshader
const SURF_GRID_W: int = 180
const SURF_GRID_H: int = 198
var _surf_grid: PackedColorArray = PackedColorArray()
var _lake_polys_cache: Array[PackedVector2Array] = []


func set_track_builder(track: HuandaoTrackBuilder) -> void:
	_track_builder = track
	_cache_underpass_ramps()
	_cache_stage_corridor_grid()


func get_scatter_manager() -> XiamenScatterManager:
	return _scatter


func get_sky_atmosphere() -> XiamenSkyAtmosphere:
	return _sky_atmo


func preload_scatter_assets_async(progress_cb: Callable = Callable()) -> void:
	if _scatter == null:
		_scatter = XiamenScatterManager.new()
		_scatter.name = "XiamenScatterManager"
		add_child(_scatter)
	if _sky_atmo == null:
		_sky_atmo = XiamenSkyAtmosphere.new()
		_sky_atmo.name = "XiamenSkyAtmosphere"
		add_child(_sky_atmo)
	await _scatter.preload_assets_async(
		func(p: float) -> void:
			if progress_cb.is_valid():
				progress_cb.call(p * 0.78)
	)
	await _sky_atmo.preload_assets_async(
		func(p: float) -> void:
			if progress_cb.is_valid():
				progress_cb.call(0.78 + p * 0.22)
	)


func build_world() -> void:
	_init_materials()
	_load_heightmap()
	_load_metadata()
	_cache_underpass_ramps()
	_cache_stage_corridor_grid()

	if not _stage_grid.is_empty():
		stage_scenery = StageScenery.new(self, _track_builder)

	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)

	_build_ocean()
	_build_island_shell()
	_build_land_features()
	_build_iconic_landmarks()
	_compute_home_spawn()

	# Synchronously populate immediate spawn neighborhood so first frame is complete.
	var start_pos := _home_spawn.origin
	if _track_builder != null and not _track_builder.samples.is_empty():
		start_pos = _track_builder.get_start_transform().origin
	var start_key := _pos_to_chunk(start_pos)
	_last_center_chunk = start_key
	for dz in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
		for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			var k := Vector2i(start_key.x + dx, start_key.y + dz)
			if chunk_index.has(k) and abs(dx) <= 1 and abs(dz) <= 1:
				_instantiate_chunk(k)
			elif chunk_index.has(k):
				pending_queue.append(k)
	_sort_pending_queue(start_key)

	if _scatter == null:
		_scatter = XiamenScatterManager.new()
		_scatter.name = "XiamenScatterManager"
		add_child(_scatter)
	_scatter.initialize(self, _track_builder, GameState.get_scatter_quality())
	_scatter.build_priority_regions(start_pos)

	if _sky_atmo == null:
		_sky_atmo = XiamenSkyAtmosphere.new()
		_sky_atmo.name = "XiamenSkyAtmosphere"
		add_child(_sky_atmo)
	_sky_atmo.build_atmosphere()


func update_streaming(player_pos: Vector3) -> void:
	var ck := _pos_to_chunk(player_pos)
	if ck != _last_center_chunk:
		_last_center_chunk = ck
		# Queue chunks entering load radius.
		for dz in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
				var k := Vector2i(ck.x + dx, ck.y + dz)
				if chunk_index.has(k) and not loaded_chunks.has(k) and not pending_queue.has(k):
					pending_queue.append(k)
		_sort_pending_queue(ck)

		# Unload distant chunks to keep mobile RAM tightly bounded.
		var to_remove: Array[Vector2i] = []
		for k_var in loaded_chunks.keys():
			var k: Vector2i = k_var
			if maxi(absi(k.x - ck.x), absi(k.y - ck.y)) > UNLOAD_RADIUS:
				to_remove.append(k)
		for k in to_remove:
			var node: Node3D = loaded_chunks[k]
			loaded_chunks.erase(k)
			node.queue_free()

	var built := 0
	while built < MAX_CHUNKS_PER_FRAME and not pending_queue.is_empty():
		var nxt: Vector2i = pending_queue.pop_front()
		if loaded_chunks.has(nxt) or not chunk_index.has(nxt):
			continue
		if maxi(absi(nxt.x - ck.x), absi(nxt.y - ck.y)) > UNLOAD_RADIUS:
			continue
		_instantiate_chunk(nxt)
		built += 1

	if _scatter != null:
		_scatter.update_streaming(player_pos)


func get_home_spawn_transform() -> Transform3D:
	return _home_spawn


func get_teleport_transform(landmark_idx: int) -> Transform3D:
	if landmark_idx < 0 or landmark_idx >= landmarks.size():
		return _home_spawn
	var lm: Dictionary = landmarks[landmark_idx]
	if str(lm.get("kind", "")) == "bg_island":
		return _home_spawn
	var target := Vector2(float(lm["x"]), float(lm["z"]))
	# Snap onto the nearest major road segment facing along the road.
	var best_pos := Vector3(target.x, 0.25, target.y)
	var best_fwd := Vector3(1.0, 0.0, 0.0)
	var best_d2 := INF
	for r_var in _major_roads:
		var r: Dictionary = r_var
		var pts: Array = r.get("pts", [])
		for i in range(pts.size() - 1):
			var p1 := Vector2(float(pts[i][0]), float(pts[i][1]))
			var p2 := Vector2(float(pts[i + 1][0]), float(pts[i + 1][1]))
			var seg := p2 - p1
			var l := seg.length()
			if l < 6.0:
				continue
			var mid := (p1 + p2) * 0.5
			var d2 := mid.distance_squared_to(target)
			if d2 < best_d2:
				best_d2 = d2
				best_pos = Vector3(mid.x, sample_terrain_y(mid.x, mid.y) + 0.45, mid.y)
				best_fwd = Vector3(seg.x / l, 0.0, seg.y / l)
	var basis := Basis.looking_at(best_fwd, Vector3.UP)
	return Transform3D(basis, best_pos)


func sample_terrain_y(x: float, z: float) -> float:
	if _hm_w < 2 or _hm_h < 2 or _hm_data.is_empty():
		return ISLAND_TOP_Y
	var fx := clampf(
		(x - _hm_min_x) / maxf(_hm_max_x - _hm_min_x, 1.0) * float(_hm_w - 1),
		0.0,
		float(_hm_w) - 1.001
	)
	var fz := clampf(
		(z - _hm_min_z) / maxf(_hm_max_z - _hm_min_z, 1.0) * float(_hm_h - 1),
		0.0,
		float(_hm_h) - 1.001
	)
	var ix := int(fx)
	var iz := int(fz)
	var tx := fx - float(ix)
	var tz := fz - float(iz)
	var row0 := iz * _hm_w
	var row1 := (iz + 1) * _hm_w
	var v00 := _hm_data[row0 + ix]
	var v10 := _hm_data[row0 + ix + 1]
	var v01 := _hm_data[row1 + ix]
	var v11 := _hm_data[row1 + ix + 1]
	return lerpf(lerpf(v00, v10, tx), lerpf(v01, v11, tx), tz)


func _load_heightmap() -> void:
	var meta := _read_json(HEIGHTMAP_META_PATH)
	if meta.is_empty() or not FileAccess.file_exists(HEIGHTMAP_BIN_PATH):
		push_warning("Missing Xiamen DEM heightmap; falling back to flat ground.")
		return
	_hm_w = int(meta.get("width", 0))
	_hm_h = int(meta.get("height", 0))
	_hm_min_x = float(meta.get("min_x", -3800.0))
	_hm_max_x = float(meta.get("max_x", 4300.0))
	_hm_min_z = float(meta.get("min_z", -4500.0))
	_hm_max_z = float(meta.get("max_z", 4400.0))
	var f := FileAccess.open(HEIGHTMAP_BIN_PATH, FileAccess.READ)
	if f != null:
		var raw := f.get_buffer(f.get_length())
		_hm_data = raw.to_float32_array()
		f.close()


func get_zone_name(pos: Vector3) -> String:
	var x := pos.x
	var z := pos.z
	if z < -2150.0 and x > -720.0 and x < 950.0 and z < -0.58 * x - 2050.0:
		return "厦门高崎国际机场"
	if x > 1400.0 and z < -900.0:
		return "五缘湾 · 环岛北段"
	if x > 1200.0 and z >= -900.0 and z < 1600.0:
		return "观音山 · 环岛东路"
	if z >= 1600.0 and x > -1250.0:
		if x < 900.0:
			return "胡里山炮台 · 环岛南路"
		return "椰风寨 · 环岛干道"
	if x <= -1250.0 and z >= 600.0:
		if z > 2000.0:
			return "厦门港 · 演武大桥"
		return "思明区 · 鹭江道"
	if x <= -600.0 and z >= 600.0:
		return "思明区 · 鹭江道"
	if x <= -1100.0 and z < 600.0:
		return "东渡港区 · 长岸路"
	if x > -1100.0 and x <= 500.0 and z >= -1100.0 and z < 100.0:
		return "仙岳山 · 仙岳路"
	if z >= 100.0 and z < 1800.0 and x > -600.0 and x <= 1200.0:
		return "厦门站 · 莲花商圈"
	return "湖里区 · 城市主干道"


func get_debug_stats() -> String:
	return "1:2 厦门岛 · 区块 %d/%d" % [loaded_chunks.size(), chunk_index.size()]


func get_overview_bounds() -> Rect2:
	var b: Dictionary = overview.get("bounds", {})
	var min_x := float(b.get("min_x", -3200.0))
	var max_x := float(b.get("max_x", 3800.0))
	var min_z := float(b.get("min_z", -3900.0))
	var max_z := float(b.get("max_z", 3900.0))
	return Rect2(min_x, min_z, max_x - min_x, max_z - min_z)


func _pos_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / CHUNK_SIZE)), int(floor(pos.z / CHUNK_SIZE)))


func _sort_pending_queue(center: Vector2i) -> void:
	pending_queue.sort_custom(
		func(a: Vector2i, b: Vector2i) -> bool:
			var da := (a.x - center.x) * (a.x - center.x) + (a.y - center.y) * (a.y - center.y)
			var db := (b.x - center.x) * (b.x - center.x) + (b.y - center.y) * (b.y - center.y)
			return da < db
	)


func _load_metadata() -> void:
	manifest = _read_json(MANIFEST_PATH)
	overview = _read_json(OVERVIEW_PATH)
	for ch_var in manifest.get("chunks", []):
		var ch: Dictionary = ch_var
		var key := Vector2i(int(ch["cx"]), int(ch["cz"]))
		chunk_index[key] = ch

	_island_poly = _to_vec2_array(overview.get("island_polygon", []))
	_major_roads = overview.get("major_roads", [])
	for lm_var in overview.get("landmarks", []):
		landmarks.append(lm_var as Dictionary)


func _compute_home_spawn() -> void:
	var hs: Dictionary = overview.get("home_spawn", {})
	var hx := float(hs.get("x", -2279.0))
	var hz := float(hs.get("z", 2603.0))
	var pos := Vector3(hx, float(hs.get("y", sample_terrain_y(hx, hz) + 0.35)), hz)
	var fwd := Vector3(float(hs.get("fx", 0.87)), 0.0, float(hs.get("fz", -0.48))).normalized()
	_home_spawn = Transform3D(Basis.looking_at(fwd, Vector3.UP), pos)


func _load_tex(fname: String) -> Texture2D:
	var path := "%s/%s" % [ENV_TEX_DIR, fname]
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	return null


func _load_hq_tex(fname: String) -> Texture2D:
	var path := "%s/%s" % [ENV_HQ_TEX_DIR, fname]
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	return null


func _make_bldg_mat(
	tex_file: String,
	mask_file: String = "",
	tint: Color = Color.WHITE,
	base_rough: float = 0.78,
	glass_rough: float = 0.14,
	base_metal: float = 0.05,
	glass_metal: float = 0.62,
	is_hq: bool = false,
	ao_strength: float = 1.0,
	uv_scale: Vector2 = Vector2.ONE
) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = _bldg_shader
	var t := _load_hq_tex(tex_file) if is_hq else _load_tex(tex_file)
	if t != null:
		sm.set_shader_parameter("albedo_tex", t)
	if not mask_file.is_empty():
		var mt := _load_tex(mask_file)
		if mt != null:
			sm.set_shader_parameter("mask_tex", mt)
			sm.set_shader_parameter("use_mask", true)
	sm.set_shader_parameter("tint_color", tint)
	sm.set_shader_parameter("base_roughness", base_rough)
	sm.set_shader_parameter("glass_roughness", glass_rough)
	sm.set_shader_parameter("base_metallic", base_metal)
	sm.set_shader_parameter("glass_metallic", glass_metal)
	sm.set_shader_parameter("ao_strength", ao_strength)
	sm.set_shader_parameter("uv_scale", uv_scale)
	return sm


func _make_tiled_mat(
	tex_file: String,
	tint: Color = Color.WHITE,
	rough: float = 0.85,
	metal: float = 0.05,
	uv_scale: Vector3 = Vector3.ONE,
	triplanar: bool = false,
	world_triplanar: bool = false
) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	var t := _load_tex(tex_file)
	if t != null:
		m.albedo_texture = t
	m.roughness = rough
	m.metallic = metal
	m.uv1_scale = uv_scale
	m.uv1_triplanar = triplanar
	m.uv1_world_triplanar = world_triplanar
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _init_materials() -> void:
	_materials["grass_park"] = _make_tiled_mat(
		"ground_grass_park.png",
		Color(0.94, 1.0, 0.88),
		0.92,
		0.0,
		Vector3(0.04, 0.04, 0.04),
		true,
		true
	)
	_materials["sand"] = _make_tiled_mat(
		"ground_sand.png", Color(1.0, 0.96, 0.88), 0.92, 0.0, Vector3(0.04, 0.04, 0.04), true, true
	)
	_materials["bridge"] = _make_tiled_mat(
		"bridge_concrete.png",
		Color(0.96, 0.96, 0.95),
		0.82,
		0.04,
		Vector3(0.08, 0.08, 0.08),
		true,
		true
	)
	_materials["lake"] = StandardMaterial3D.new()
	var lake_mat: StandardMaterial3D = _materials["lake"]
	lake_mat.albedo_color = Color(0.10, 0.50, 0.66, 1.0)
	lake_mat.roughness = 0.14
	lake_mat.metallic = 0.12

	_bldg_shader = load("res://shaders/xiamen_building.gdshader") as Shader

	_materials["twin_tower"] = _make_bldg_mat(
		"facade_modern_06.png",
		"facade_modern_06_mk.png",
		Color(0.88, 0.96, 1.0),
		0.36,
		0.11,
		0.25,
		0.78,
		false,
		0.35,
		Vector2(0.11, 0.11)
	)
	_materials["twin_podium"] = _make_bldg_mat(
		"facade_stone_light.png",
		"",
		Color(0.94, 0.95, 0.96),
		0.62,
		0.62,
		0.08,
		0.08,
		true,
		0.65,
		Vector2(0.10, 0.10)
	)
	_materials["white_steel"] = StandardMaterial3D.new()
	var ws: StandardMaterial3D = _materials["white_steel"]
	ws.albedo_color = Color(0.92, 0.95, 0.98, 1.0)
	ws.roughness = 0.28
	ws.metallic = 0.58

	_materials["dark_iron"] = StandardMaterial3D.new()
	var di: StandardMaterial3D = _materials["dark_iron"]
	di.albedo_color = Color(0.18, 0.20, 0.22, 1.0)
	di.roughness = 0.45
	di.metallic = 0.72

	_materials["flag_red"] = StandardMaterial3D.new()
	var fr: StandardMaterial3D = _materials["flag_red"]
	fr.albedo_color = Color(0.82, 0.16, 0.14, 1.0)
	fr.roughness = 0.72
	fr.cull_mode = BaseMaterial3D.CULL_DISABLED

	_materials["fort_stone"] = _make_tiled_mat(
		"facade_brick_stone.png",
		Color(0.93, 0.90, 0.84),
		0.88,
		0.04,
		Vector3(0.08, 0.08, 0.08),
		true,
		true
	)
	_materials["heritage_brick_lm"] = _make_bldg_mat(
		"wall_brick_heritage.png",
		"",
		Color(0.96, 0.90, 0.86),
		0.86,
		0.86,
		0.02,
		0.02,
		true,
		0.5,
		Vector2(0.18, 0.18)
	)
	_materials["terracotta_lm"] = _make_bldg_mat(
		"roof_terracotta_tiles.png",
		"",
		Color(1.0, 0.94, 0.90),
		0.76,
		0.76,
		0.03,
		0.03,
		true,
		0.4,
		Vector2(0.22, 0.22)
	)
	_materials["airport_canopy"] = _make_tiled_mat(
		"concrete_panel.png",
		Color(0.92, 0.95, 0.97),
		0.52,
		0.26,
		Vector3(0.05, 0.05, 0.05),
		true,
		true
	)
	_materials["airport_glass"] = _make_bldg_mat(
		"facade_modern_04.png",
		"facade_modern_04_mk.png",
		Color(0.86, 0.94, 1.0),
		0.42,
		0.12,
		0.22,
		0.74,
		false,
		0.3,
		Vector2(0.09, 0.09)
	)

	# Shared road materials (Asphalt 8 tileables, matte specular to avoid grazing-angle shimmer)
	_road_mats["express"] = _make_tiled_mat(
		"road_asphalt_express.png", Color(0.92, 0.94, 0.98), 0.88, 0.02
	)
	_road_mats["coastal"] = _make_tiled_mat(
		"road_asphalt_coastal.png", Color(0.95, 0.96, 0.98), 0.90, 0.02
	)
	_road_mats["basic"] = _make_tiled_mat(
		"road_asphalt_basic.png", Color(0.94, 0.94, 0.96), 0.91, 0.02
	)
	_road_mats["runway"] = _make_tiled_mat("road_concrete.png", Color(0.84, 0.86, 0.88), 0.88, 0.02)
	for rm_var in _road_mats.values():
		var rm := rm_var as StandardMaterial3D
		if rm != null:
			rm.metallic_specular = 0.28

	# Upgraded building facade & structural materials using WebGL 2 xiamen_building.gdshader + _mk gloss masks
	_bldg_mats["modern_light"] = _make_bldg_mat(
		"facade_modern_01.png",
		"facade_modern_01_mk.png",
		Color(0.98, 0.97, 0.95),
		0.74,
		0.15,
		0.05,
		0.56
	)
	_bldg_mats["modern_glass"] = _make_bldg_mat(
		"facade_modern_02.png",
		"facade_modern_02_mk.png",
		Color(0.92, 0.96, 1.0),
		0.58,
		0.12,
		0.14,
		0.70
	)
	_bldg_mats["modern_03"] = _make_bldg_mat(
		"facade_modern_03.png", "", Color(0.96, 0.97, 1.0), 0.38, 0.38, 0.32, 0.32
	)
	_bldg_mats["modern_04"] = _make_bldg_mat(
		"facade_modern_04.png",
		"facade_modern_04_mk.png",
		Color(0.94, 0.97, 1.0),
		0.62,
		0.13,
		0.12,
		0.68
	)
	_bldg_mats["modern_05"] = _make_bldg_mat(
		"facade_modern_05.png",
		"facade_modern_05_mk.png",
		Color(0.98, 0.97, 0.95),
		0.66,
		0.14,
		0.08,
		0.60
	)
	_bldg_mats["modern_06"] = _make_bldg_mat(
		"facade_modern_06.png",
		"facade_modern_06_mk.png",
		Color(0.92, 0.97, 1.0),
		0.50,
		0.12,
		0.18,
		0.74
	)
	_bldg_mats["glass_teal"] = _make_bldg_mat(
		"facade_glass_teal.png", "", Color(0.95, 0.98, 0.98), 0.24, 0.24, 0.54, 0.54, true
	)
	# XMU / Baicheng red-brick buildings: windowed facade tinted warm terracotta + heritage brick ground accents!
	_bldg_mats["brick_warm"] = _make_bldg_mat(
		"facade_modern_01.png",
		"facade_modern_01_mk.png",
		Color(1.06, 0.78, 0.66),
		0.80,
		0.16,
		0.03,
		0.48
	)
	_bldg_mats["heritage_brick"] = _make_bldg_mat(
		"wall_brick_heritage.png", "", Color(0.98, 0.94, 0.90), 0.86, 0.86, 0.02, 0.02, true
	)
	_bldg_mats["coastal_stucco"] = _make_bldg_mat(
		"facade_wall_coastal.png", "", Color(1.0, 0.97, 0.92), 0.82, 0.82, 0.03, 0.03
	)
	_bldg_mats["concrete_port"] = _make_bldg_mat(
		"concrete_port.png", "", Color(0.92, 0.93, 0.92), 0.86, 0.86, 0.06, 0.06
	)
	_bldg_mats["hangar"] = _make_bldg_mat(
		"airport_hangar_wall.png", "", Color(0.94, 0.95, 0.92), 0.64, 0.64, 0.28, 0.28
	)
	# Unified structural bucket (foundation, stone podium, parapet, concrete flat roof, rooftop penthouses)
	_bldg_mats["bldg_struct"] = _make_bldg_mat(
		"facade_stone_light.png", "", Color(0.96, 0.96, 0.95), 0.78, 0.78, 0.05, 0.05, true
	)
	# Minnan terracotta tile pitched roofs (only emitted in chunks with brick_warm / coastal_stucco roofs)
	_bldg_mats["bldg_roof_tile"] = _make_bldg_mat(
		"roof_terracotta_tiles.png", "", Color(1.0, 0.94, 0.90), 0.76, 0.76, 0.03, 0.03, true
	)

	# Atlas columns, rows and night intensity. Leave stone and roofs unlit.
	var window_tiles := {
		"modern_light": Vector3(3, 2, 0.95),
		"modern_glass": Vector3(4, 4, 1.05),
		"modern_03": Vector3(3, 3, 0.82),
		"modern_04": Vector3(3, 4, 1.00),
		"modern_05": Vector3(7, 4, 0.95),
		"modern_06": Vector3(4, 2, 1.05),
		"glass_teal": Vector3(3, 3, 0.90),
		"brick_warm": Vector3(3, 2, 0.88),
	}
	for key in window_tiles:
		_bldg_mats[key].set_shader_parameter("window_tile", window_tiles[key])
	_materials["airport_glass"].set_shader_parameter("window_tile", Vector3(3, 4, 1.5))


func _build_ocean() -> void:
	var sea := MeshInstance3D.new()
	sea.name = "XiamenOcean"
	var mask_tex := _load_ocean_mask_texture()
	var coast_lut_tex := _load_coast_lut_texture()
	var carved_mesh := _build_carved_ocean_mesh(mask_tex)
	if carved_mesh != null:
		sea.mesh = carved_mesh
		sea.position = Vector3(0.0, SEA_Y, 0.0)
	else:
		var pm := PlaneMesh.new()
		pm.size = Vector2(18000.0, 18000.0)
		pm.subdivide_width = 16
		pm.subdivide_depth = 16
		sea.mesh = pm
		sea.position = Vector3(300.0, SEA_Y, 0.0)

	var shader := load("res://shaders/xiamen_ocean.gdshader") as Shader
	var sm := ShaderMaterial.new()
	sm.shader = shader
	sm.set_shader_parameter("mobile_low_cost", OS.has_feature("android") or OS.has_feature("ios"))
	sm.set_shader_parameter("mask_bounds", Vector4(_hm_min_x, _hm_min_z, _hm_max_x, _hm_max_z))
	if coast_lut_tex != null:
		sm.set_shader_parameter("use_coast_lut", true)
		sm.set_shader_parameter("coast_lut", coast_lut_tex)
	if mask_tex != null:
		sm.set_shader_parameter("use_ocean_mask", true)
		sm.set_shader_parameter("ocean_mask", mask_tex)
	_ocean_mat = sm
	sea.material_override = sm
	sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(sea)


func _load_coast_lut_texture() -> Texture2D:
	if ResourceLoader.exists(COAST_LUT_PATH):
		var t := load(COAST_LUT_PATH) as Texture2D
		if t != null:
			return t
	if FileAccess.file_exists(COAST_LUT_PATH):
		var img := Image.load_from_file(COAST_LUT_PATH)
		if img != null and not img.is_empty():
			img.generate_mipmaps()
			return ImageTexture.create_from_image(img)
	return null


func _build_carved_ocean_mesh(mask_tex: Texture2D) -> ArrayMesh:
	var mask_img: Image = null
	if mask_tex != null:
		mask_img = mask_tex.get_image()
	if mask_img == null and FileAccess.file_exists(OCEAN_MASK_PATH):
		mask_img = Image.load_from_file(OCEAN_MASK_PATH)
	if mask_img == null or mask_img.is_empty():
		return null
	if mask_img.is_compressed():
		mask_img.decompress()
	var fmt := mask_img.get_format()
	if fmt != Image.FORMAT_L8 and fmt != Image.FORMAT_RGB8 and fmt != Image.FORMAT_RGBA8:
		mask_img.convert(Image.FORMAT_L8)

	var mw := mask_img.get_width()
	var mh := mask_img.get_height()
	var mdata := mask_img.get_data()
	var bpp := maxi(1, int(mdata.size() / maxi(1, mw * mh)))
	var span_x := maxf(_hm_max_x - _hm_min_x, 1.0)
	var span_z := maxf(_hm_max_z - _hm_min_z, 1.0)

	var is_dry_at := func(wx: float, wz: float) -> bool:
		var u := (wx - _hm_min_x) / span_x
		var v := (wz - _hm_min_z) / span_z
		if u < 0.0 or u > 1.0 or v < 0.0 or v > 1.0:
			return false
		var px := clampi(int(u * float(mw - 1)), 0, mw - 1)
		var pz := clampi(int(v * float(mh - 1)), 0, mh - 1)
		return mdata[(pz * mw + px) * bpp] > 127

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var up := Vector3.UP
	var push_quad := func(x0: float, z0: float, x1: float, z1: float) -> void:
		var a := Vector3(x0, 0.0, z0)
		var b := Vector3(x1, 0.0, z0)
		var c := Vector3(x1, 0.0, z1)
		var d := Vector3(x0, 0.0, z1)
		verts.append(a)
		verts.append(b)
		verts.append(c)
		verts.append(a)
		verts.append(c)
		verts.append(d)
		for _k in range(6):
			norms.append(up)

	# 1. Subdivided island bounding box omitting strictly-dry inland quads (keeps all coastlines & bays
	#    intact while keeping dry Qianpu underpass 100% dry without fragment `discard`).
	var nx := 72
	var nz := 80
	var dx := span_x / float(nx)
	var dz := span_z / float(nz)
	var pad := 45.0
	for iz in range(nz):
		var z0 := _hm_min_z + float(iz) * dz
		var z1 := z0 + dz
		var zm := (z0 + z1) * 0.5
		for ix in range(nx):
			var x0 := _hm_min_x + float(ix) * dx
			var x1 := x0 + dx
			var xm := (x0 + x1) * 0.5
			# Only drop quad if all 9 expanded test points are strictly dry inland.
			var all_dry: bool = (
				is_dry_at.call(x0 - pad, z0 - pad)
				and is_dry_at.call(xm, z0 - pad)
				and is_dry_at.call(x1 + pad, z0 - pad)
				and is_dry_at.call(x0 - pad, zm)
				and is_dry_at.call(xm, zm)
				and is_dry_at.call(x1 + pad, zm)
				and is_dry_at.call(x0 - pad, z1 + pad)
				and is_dry_at.call(xm, z1 + pad)
				and is_dry_at.call(x1 + pad, z1 + pad)
			)
			if not all_dry:
				push_quad.call(x0, z0, x1, z1)

	# 2. Four outer ocean horizon skirts matching exact 18000x18000 bounds centered at (300, 0).
	var ox0 := -8700.0
	var ox1 := 9300.0
	var oz0 := -9000.0
	var oz1 := 9000.0
	# North & South strips
	var sub_out := 8
	for i in range(sub_out):
		var tx0 := lerpf(ox0, ox1, float(i) / float(sub_out))
		var tx1 := lerpf(ox0, ox1, float(i + 1) / float(sub_out))
		push_quad.call(tx0, oz0, tx1, _hm_min_z)
		push_quad.call(tx0, _hm_max_z, tx1, oz1)
	# West & East strips
	for i in range(sub_out):
		var tz0 := lerpf(_hm_min_z, _hm_max_z, float(i) / float(sub_out))
		var tz1 := lerpf(_hm_min_z, _hm_max_z, float(i + 1) / float(sub_out))
		push_quad.call(ox0, tz0, _hm_min_x, tz1)
		push_quad.call(_hm_max_x, tz0, ox1, tz1)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _load_ocean_mask_texture() -> Texture2D:
	if ResourceLoader.exists(OCEAN_MASK_PATH):
		var t := load(OCEAN_MASK_PATH) as Texture2D
		if t != null:
			return t
	if FileAccess.file_exists(OCEAN_MASK_PATH):
		var img := Image.load_from_file(OCEAN_MASK_PATH)
		if img != null and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


func _build_island_shell() -> void:
	var is_mobile := OS.has_feature("android") or OS.has_feature("ios")
	var terrain_shader_path := (
		"res://shaders/xiamen_terrain_mobile.gdshader"
		if is_mobile
		else "res://shaders/xiamen_terrain.gdshader"
	)
	var terrain_shader := load(terrain_shader_path) as Shader
	var tmat := ShaderMaterial.new()
	tmat.shader = terrain_shader
	hill_materials.append(tmat)
	tmat.set_shader_parameter("mobile_low_cost", is_mobile)
	tmat.set_shader_parameter("tex_coastal", _load_hq_tex("ground_grass_deep.png"))
	tmat.set_shader_parameter("tex_hill", _load_hq_tex("ground_grass_soil.png"))
	tmat.set_shader_parameter("tex_canopy", _load_hq_tex("forest_canopy_aerial.png"))
	tmat.set_shader_parameter("tex_park", _load_tex("ground_grass_park.png"))
	tmat.set_shader_parameter("tex_sand", _load_tex("ground_sand.png"))
	var rock_tex := _load_hq_tex("rock_granite_wall_a.png")
	if rock_tex != null:
		tmat.set_shader_parameter("use_tex_rock", true)
		tmat.set_shader_parameter("tex_rock", rock_tex)
		tmat.set_shader_parameter("tile_rock", 0.081)
		tmat.set_shader_parameter("rock_tint", Color(0.92, 0.88, 0.82))
		tmat.set_shader_parameter("rock_tint_strength", 0.30)

	var tile_meshes := _load_terrain_tiles(tmat)
	if tile_meshes.is_empty():
		push_warning("Missing Xiamen DEM terrain mesh binary; island terrain not built.")
		return

	# Spatial 8x8 terrain tile group preserves 100% identical geometry/normals/colors
	# while enabling full frustum culling and broadphase-culled per-tile collision shapes.
	var terrain_root := Node3D.new()
	terrain_root.name = "XiamenIslandTerrain"
	add_child(terrain_root)

	var body := StaticBody3D.new()
	body.name = "IslandGroundCollider"
	body.set_meta("surface_type", "terrain")
	body.set_meta("world_manager_ref", weakref(self))
	add_child(body)

	for i in range(tile_meshes.size()):
		var tmesh: ArrayMesh = tile_meshes[i]
		var mi := MeshInstance3D.new()
		mi.name = "TerrainTile_%d" % i
		mi.mesh = tmesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		terrain_root.add_child(mi)

		var col := CollisionShape3D.new()
		col.shape = tmesh.create_trimesh_shape()
		body.add_child(col)


# The coarse heightmap predates the mountain relief and road cuts. Reuse the
# collider triangles while planting so the forest follows the rendered slopes.
func get_planting_faces() -> PackedVector3Array:
	var faces := PackedVector3Array()
	var body := get_node_or_null("IslandGroundCollider")
	if body != null:
		for tile: CollisionShape3D in body.get_children():
			var shape := tile.shape as ConcavePolygonShape3D
			if shape:
				faces.append_array(shape.get_faces())
	return faces


func _load_terrain_tiles(tmat: Material) -> Array[ArrayMesh]:
	var result: Array[ArrayMesh] = []
	if not FileAccess.file_exists(TERRAIN_BIN_PATH):
		return result
	var f := FileAccess.open(TERRAIN_BIN_PATH, FileAccess.READ)
	if f == null:
		return result
	var magic := f.get_buffer(4).get_string_from_ascii()
	if magic != "XMTR":
		f.close()
		return result
	var _ver := f.get_32()
	var num_verts := int(f.get_32())
	var num_indices := int(f.get_32())
	if num_verts <= 0 or num_indices <= 0:
		f.close()
		return result

	var pos_f := f.get_buffer(num_verts * 12).to_float32_array()
	var nrm_f := f.get_buffer(num_verts * 12).to_float32_array()
	var col_b := f.get_buffer(num_verts * 4)
	var idx_b := f.get_buffer(num_indices * 4)
	f.close()

	var verts := PackedVector3Array()
	verts.resize(num_verts)
	var norms := PackedVector3Array()
	norms.resize(num_verts)
	var cols := PackedColorArray()
	cols.resize(num_verts)

	# Build compact RGBA terrain splat grid (R=coastal_grass, G=hill_grass, B=park_grass, A=sand).
	var g_count := SURF_GRID_W * SURF_GRID_H
	var g_sum_r := PackedFloat32Array()
	var g_sum_g := PackedFloat32Array()
	var g_sum_b := PackedFloat32Array()
	var g_sum_a := PackedFloat32Array()
	var g_cnt := PackedInt32Array()
	g_sum_r.resize(g_count)
	g_sum_g.resize(g_count)
	g_sum_b.resize(g_count)
	g_sum_a.resize(g_count)
	g_cnt.resize(g_count)
	var span_x := maxf(_hm_max_x - _hm_min_x, 1.0)
	var span_z := maxf(_hm_max_z - _hm_min_z, 1.0)

	for i in range(num_verts):
		var o := i * 3
		var vx := pos_f[o]
		var vy := pos_f[o + 1]
		var vz := pos_f[o + 2]
		verts[i] = Vector3(vx, vy, vz)
		norms[i] = Vector3(nrm_f[o], nrm_f[o + 1], nrm_f[o + 2])
		var co := i * 4
		var c := Color8(col_b[co], col_b[co + 1], col_b[co + 2], col_b[co + 3])
		cols[i] = c
		var gx := clampi(
			int((vx - _hm_min_x) / span_x * float(SURF_GRID_W - 1)), 0, SURF_GRID_W - 1
		)
		var gz := clampi(
			int((vz - _hm_min_z) / span_z * float(SURF_GRID_H - 1)), 0, SURF_GRID_H - 1
		)
		var gi := gz * SURF_GRID_W + gx
		g_sum_r[gi] += c.r
		g_sum_g[gi] += c.g
		g_sum_b[gi] += c.b
		g_sum_a[gi] += c.a
		g_cnt[gi] += 1

	_surf_grid.resize(g_count)
	for gi in range(g_count):
		var cnt := g_cnt[gi]
		if cnt > 0:
			var inv := 1.0 / float(cnt)
			_surf_grid[gi] = Color(
				g_sum_r[gi] * inv, g_sum_g[gi] * inv, g_sum_b[gi] * inv, g_sum_a[gi] * inv
			)
		else:
			_surf_grid[gi] = Color(1.0, 0.0, 0.0, 0.0)

	# Partition triangles into 8x8 spatial buckets without modifying any vertex position/normal/color.
	var indices := idx_b.to_int32_array()
	var n_tiles := TERRAIN_TILES_X * TERRAIN_TILES_Z
	var tile_tri_lists: Array[PackedInt32Array] = []
	tile_tri_lists.resize(n_tiles)
	for ti in range(n_tiles):
		tile_tri_lists[ti] = PackedInt32Array()

	var inv_sx := float(TERRAIN_TILES_X) / span_x
	var inv_sz := float(TERRAIN_TILES_Z) / span_z
	for t in range(0, num_indices, 3):
		var i0 := indices[t]
		var i1 := indices[t + 1]
		var i2 := indices[t + 2]
		var v0 := verts[i0]
		var v1 := verts[i1]
		var v2 := verts[i2]
		var cx := (v0.x + v1.x + v2.x) * 0.3333333
		var cz := (v0.z + v1.z + v2.z) * 0.3333333
		if stage_scenery != null and stage_scenery.terrain_cells.has(Vector2i(floori(cx / 64.0), floori(cz / 64.0))):
			stage_scenery.faces.append(v0)
			stage_scenery.faces.append(v1)
			stage_scenery.faces.append(v2)
		var tx := clampi(int((cx - _hm_min_x) * inv_sx), 0, TERRAIN_TILES_X - 1)
		var tz := clampi(int((cz - _hm_min_z) * inv_sz), 0, TERRAIN_TILES_Z - 1)
		var bucket := tile_tri_lists[tz * TERRAIN_TILES_X + tx]
		bucket.append(i0)
		bucket.append(i1)
		bucket.append(i2)
		tile_tri_lists[tz * TERRAIN_TILES_X + tx] = bucket

	var remap := PackedInt32Array()
	remap.resize(num_verts)
	remap.fill(-1)
	var touched := PackedInt32Array()

	for ti in range(n_tiles):
		var src_idx := tile_tri_lists[ti]
		if src_idx.is_empty():
			continue
		var tv := PackedVector3Array()
		var tn := PackedVector3Array()
		var tc := PackedColorArray()
		var tidx := PackedInt32Array()
		tidx.resize(src_idx.size())
		touched.clear()
		var next_v := 0
		for k in range(src_idx.size()):
			var old_v := src_idx[k]
			var new_v := remap[old_v]
			if new_v == -1:
				new_v = next_v
				next_v += 1
				remap[old_v] = new_v
				touched.append(old_v)
				tv.append(verts[old_v])
				tn.append(norms[old_v])
				tc.append(cols[old_v])
			tidx[k] = new_v
		for old_v in touched:
			remap[old_v] = -1

		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = tv
		arrays[Mesh.ARRAY_NORMAL] = tn
		arrays[Mesh.ARRAY_COLOR] = tc
		arrays[Mesh.ARRAY_INDEX] = tidx
		var tmesh := ArrayMesh.new()
		tmesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		tmesh.surface_set_material(0, tmat)
		result.append(tmesh)

	return result


func _build_land_features() -> void:
	# Parks & beaches are now splatted directly onto XiamenIslandTerrain (zero Z-fighting, 1 draw call).
	# Keep inner lakes (Yundang Lake etc.) as flat water sheets at LAKE_Y.
	var lake_polys: Array = overview.get("lakes", [])
	_lake_polys_cache.clear()
	for item_var in lake_polys:
		var pts := _to_vec2_array((item_var as Dictionary).get("pts", []))
		if pts.size() >= 3:
			_lake_polys_cache.append(pts)
	_add_merged_flat_polys(
		"LakesOverview", lake_polys, LAKE_Y + 0.06, 0.002, 0.02, _materials["lake"]
	)


## Returns the terrain ground material matching xiamen_terrain.gdshader + shallow water check.
func sample_surface_type(world_pos: Vector3, floor_normal_y: float = 1.0) -> String:
	if world_pos.y < SEA_Y + 0.15:
		return "shallow_water"
	if world_pos.y < LAKE_Y + 0.25:
		var p2 := Vector2(world_pos.x, world_pos.z)
		for lp in _lake_polys_cache:
			if Geometry2D.is_point_in_polygon(p2, lp):
				return "shallow_water"
	if _surf_grid.is_empty():
		return "coastal_grass"
	var gx := clampi(
		int((world_pos.x - _hm_min_x) / maxf(_hm_max_x - _hm_min_x, 1.0) * float(SURF_GRID_W - 1)),
		0,
		SURF_GRID_W - 1
	)
	var gz := clampi(
		int((world_pos.z - _hm_min_z) / maxf(_hm_max_z - _hm_min_z, 1.0) * float(SURF_GRID_H - 1)),
		0,
		SURF_GRID_H - 1
	)
	var c: Color = _surf_grid[gz * SURF_GRID_W + gx]
	var w_sum := maxf(c.r + c.g + c.b + c.a, 0.001)
	var w_g := c.g / w_sum
	var w_b := c.b / w_sum
	var w_a := c.a / w_sum
	if w_a >= 0.45:
		return "sand"
	if (1.0 - floor_normal_y) > 0.18:
		return "hill_rock"
	if w_b >= 0.45:
		return "park_grass"
	if w_g >= 0.45:
		return "hill_grass"
	return "coastal_grass"


func _add_merged_flat_polys(
	node_name: String, items: Array, y_off: float, y_step: float, uv_scale: float, mat: Material
) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var added := 0
	for poly_idx in range(items.size()):
		var item: Dictionary = items[poly_idx]
		var pts := _to_vec2_array(item.get("pts", []))
		if pts.size() < 3:
			continue
		var tris := Geometry2D.triangulate_polygon(pts)
		if tris.is_empty():
			continue
		var py := float(item.get("water_y", y_off)) + float(poly_idx) * y_step
		for t in range(0, tris.size(), 3):
			var p0 := pts[tris[t]]
			var p1 := pts[tris[t + 1]]
			var p2 := pts[tris[t + 2]]
			_push_up_tri(
				st,
				Vector3(p0.x, py, p0.y),
				Vector3(p1.x, py, p1.y),
				Vector3(p2.x, py, p2.y),
				uv_scale
			)
			added += 1
	if added == 0:
		return
	st.generate_normals()
	var m := st.commit()
	m.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _cache_underpass_ramps() -> void:
	_underpass_ramps.clear()
	if _track_builder == null or _track_builder.samples.is_empty():
		return
	var samples := _track_builder.samples
	for t_var in _track_builder.tunnels:
		var t: Dictionary = t_var
		if str(t.get("tunnel_kind", "")) != "underpass":
			continue
		var ri0 := clampi(int(t.get("ramp_start_idx", t["start_idx"])), 0, samples.size() - 2)
		var ci0 := clampi(
			int(t.get("covered_start_idx", t["start_idx"])), ri0 + 1, samples.size() - 2
		)
		var ci1 := clampi(int(t.get("covered_end_idx", t["end_idx"])), ci0 + 1, samples.size() - 1)
		var ri1 := clampi(int(t.get("ramp_end_idx", t["end_idx"])), ci1 + 1, samples.size() - 1)
		for span in [[ri0, ci0], [ci1, ri1]]:
			for i in range(int(span[0]), int(span[1])):
				var sa: Dictionary = samples[i]
				var sb: Dictionary = samples[i + 1]
				(
					_underpass_ramps
					. append(
						{
							"a": Vector2(float(sa["x"]), float(sa["z"])),
							"b": Vector2(float(sb["x"]), float(sb["z"])),
						}
					)
				)


func _cache_stage_corridor_grid() -> void:
	_stage_grid.clear()
	_stage_clear_hw = 0.0
	if _track_builder == null or not _track_builder.is_stage_track or _track_builder.samples.is_empty():
		return
	_stage_clear_hw = _track_builder.road_half_width
	for s_var in _track_builder.samples:
		var s: Dictionary = s_var
		var px := float(s["x"])
		var py := float(s["y"]) + HuandaoTrackBuilder.TRACK_Y_OFFSET
		var pz := float(s["z"])
		var ck := Vector2i(int(floor(px / 40.0)), int(floor(pz / 40.0)))
		if not _stage_grid.has(ck):
			_stage_grid[ck] = [] as Array[Vector3]
		(_stage_grid[ck] as Array[Vector3]).append(Vector3(px, py, pz))


func _nearest_stage_sample(px: float, pz: float, max_r: float) -> Vector4:
	# Returns Vector4(min_dist, track_y, 0, 0); x >= 9999.0 if outside max_r
	if _stage_grid.is_empty():
		return Vector4(99999.0, 0.0, 0.0, 0.0)
	var cx := int(floor(px / 40.0))
	var cz := int(floor(pz / 40.0))
	var best_d2 := max_r * max_r
	var best_y := 0.0
	var found := false
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := Vector2i(cx + dx, cz + dz)
			if not _stage_grid.has(k):
				continue
			var bucket: Array[Vector3] = _stage_grid[k]
			for sp in bucket:
				var ddx := px - sp.x
				var ddz := pz - sp.z
				var d2 := ddx * ddx + ddz * ddz
				if d2 < best_d2:
					best_d2 = d2
					best_y = sp.y
					found = true
	if not found:
		return Vector4(99999.0, 0.0, 0.0, 0.0)
	return Vector4(sqrt(best_d2), best_y, 0.0, 0.0)


func _should_skip_building(
	pts: PackedVector2Array, cx: float, cz: float, height: float, style: String, district: String
) -> bool:
	# 1. Skip the 2 original 95m OSM tower boxes and overlapping Emall podium box replaced by sculpted Shimao Twin Towers.
	if district == "siming_harbor":
		var c := Vector2(cx, cz)
		if height >= 85.0 and (c.distance_to(TWIN_TOWER_A) < 34.0 or c.distance_to(TWIN_TOWER_B) < 34.0):
			return true
		var twin_mid := (TWIN_TOWER_A + TWIN_TOWER_B) * 0.5
		if c.distance_to(twin_mid) < 34.0 and height <= 18.0:
			return true
	# 2. Skip hangars overlapping the upgraded Gaoqi Airport Terminal footprint.
	if style == "hangar":
		var rel := Vector2(cx, cz) - GAOQI_TERM_POS
		var ang := deg_to_rad(-GAOQI_TERM_YAW_DEG)
		var lx := rel.x * cos(ang) - rel.y * sin(ang)
		var lz := rel.x * sin(ang) + rel.y * cos(ang)
		if absf(lx) < 114.0 and absf(lz) < 36.0:
			return true
	# 3. Skip buildings clipping Qianpu Underpass ramp retaining walls (Chunk_4_2 / Chunk_5_2).
	if not _underpass_ramps.is_empty():
		var hw_clear := 16.5
		var hw2 := hw_clear * hw_clear
		for bp in pts:
			for seg in _underpass_ramps:
				if _dist_sq_pt_seg(bp, seg["a"], seg["b"]) < hw2:
					return true
		for i in range(pts.size()):
			var mid := (pts[i] + pts[(i + 1) % pts.size()]) * 0.5
			for seg in _underpass_ramps:
				if _dist_sq_pt_seg(mid, seg["a"], seg["b"]) < hw2:
					return true
	# 4. Belt-and-suspenders guard: skip any building overlapping the active stage highway corridor.
	if not _stage_grid.is_empty():
		var clear_r := _stage_clear_hw + 3.0
		if _nearest_stage_sample(cx, cz, clear_r + 24.0).x < clear_r + 24.0:
			for bp in pts:
				if _nearest_stage_sample(bp.x, bp.y, clear_r).x < clear_r:
					return true
			for i in range(pts.size()):
				var mid := (pts[i] + pts[(i + 1) % pts.size()]) * 0.5
				if _nearest_stage_sample(mid.x, mid.y, clear_r).x < clear_r:
					return true
	return false


func _dist_sq_pt_seg(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	if l2 < 0.001:
		return p.distance_squared_to(a)
	var t := clampf((p - a).dot(ab) / l2, 0.0, 1.0)
	return p.distance_squared_to(a + ab * t)


func _build_iconic_landmarks() -> void:
	var root := Node3D.new()
	root.name = "IconicLandmarks"
	add_child(root)

	# 1. REAL Xiamen Twin Towers (Shimao Straits Towers) flanking START_SAMPLE_IDX=114 on Yanwu Bridge!
	_build_shimao_twin_towers(root)

	# 2. Hulishan Fort moved onto dry coastal bluff (-920, 3368) with octagonal bastion & seawall skirt
	_build_hulishan_fort(root)

	# 3. Wuyuan Bay butterfly twin-rib steel arch bridge spanning bay mouth (2460, -2520)
	_build_wuyuan_bay_arch(root)

	# 4. Gaoqi Airport Minnan wave-canopy terminal + ATC tower (220, -2740)
	_build_gaoqi_terminal(root)


func _build_shimao_twin_towers(parent: Node3D) -> void:
	var base_y := (
		minf(
			sample_terrain_y(TWIN_TOWER_A.x, TWIN_TOWER_A.y),
			sample_terrain_y(TWIN_TOWER_B.x, TWIN_TOWER_B.y)
		)
		- 1.0
	)
	_twin_towers_root = XiamenTwinTowersBuilder.build_landmark(
		parent,
		TWIN_TOWER_A,
		TWIN_TOWER_B,
		base_y,
		_materials["twin_podium"],
		_materials["airport_glass"],
		_materials["white_steel"],
		_materials["dark_iron"]
	)


func set_night_mode(is_night: bool) -> void:
	apply_time_of_day(
		XiamenTimeOfDay.evaluate_time(
			XiamenTimeOfDay.HOUR_NIGHT if is_night else XiamenTimeOfDay.HOUR_DAY
		)
	)


func apply_time_of_day(state: Dictionary) -> void:
	if state.is_empty():
		return
	var nf := clampf(float(state.get("night_factor", 0.0)), 0.0, 1.0)
	var sheen := clampf(float(state.get("road_sheen", nf)), 0.0, 1.0)
	_is_night_mode = nf >= 0.5
	if stage_scenery != null:
		stage_scenery.material.set_shader_parameter("night", nf)

	var mist: Color = state.get("fog_color", Color(0.74, 0.87, 0.96))
	mist.a = float(state.get("fog_density", 0.00058))
	for hill in hill_materials:
		hill.set_shader_parameter("valley_mist", mist)

	for bm_var in _bldg_mats.values():
		var bm := bm_var as ShaderMaterial
		if bm != null:
			bm.set_shader_parameter("night_factor", nf)
	for mm_var in _materials.values():
		var mm := mm_var as ShaderMaterial
		if mm != null:
			mm.set_shader_parameter("night_factor", nf)

	# Asphalt 8 sleek dusk/night-road specular sheen (balanced roughness avoids headlight hotspots)
	var road_r := lerpf(0.89, 0.50, sheen)
	var road_s := lerpf(0.28, 0.62, sheen)
	for rm_var in _road_mats.values():
		var rm := rm_var as StandardMaterial3D
		if rm != null:
			rm.roughness = road_r
			rm.metallic_specular = road_s

	if _ocean_mat != null:
		_ocean_mat.set_shader_parameter("shallow_color", state.get("ocean_shallow", Color(0.065, 0.44, 0.48)))
		_ocean_mat.set_shader_parameter("mid_color", state.get("ocean_mid", Color(0.028, 0.23, 0.42)))
		_ocean_mat.set_shader_parameter("deep_color", state.get("ocean_deep", Color(0.018, 0.12, 0.28)))
		_ocean_mat.set_shader_parameter("horizon_color", state.get("ocean_horizon", Color(0.72, 0.86, 0.96)))
		_ocean_mat.set_shader_parameter("foam_color", state.get("ocean_foam", Color(0.86, 0.94, 0.96)))
		_ocean_mat.set_shader_parameter("sun_tint", state.get("ocean_sun_tint", Color(1.0, 0.96, 0.88)))
		_ocean_mat.set_shader_parameter("sun_dir", state.get("sun_dir", XiamenTimeOfDay.DAY_SUN_DIR))
		_ocean_mat.set_shader_parameter(
			"sky_lower_horizon", state.get("ocean_sky_lower_horizon", Color(0.485, 0.691, 0.860))
		)
		_ocean_mat.set_shader_parameter(
			"sky_lower_deep", state.get("ocean_sky_lower_deep", Color(0.022, 0.179, 0.420))
		)
		_ocean_mat.set_shader_parameter("sss_strength", float(state.get("ocean_sss", 1.0)))
		_ocean_mat.set_shader_parameter("glint_strength", float(state.get("ocean_glint", 0.58)))

	XiamenTwinTowersBuilder.apply_time_of_day(_twin_towers_root, state)
	if _sky_atmo != null and is_instance_valid(_sky_atmo):
		_sky_atmo.apply_time_of_day(state)


func _push_double_fin(st: SurfaceTool, a: Vector3, b: Vector3, ext: Vector3, _thick: float) -> void:
	var c := b + ext
	var d := a + ext
	st.set_color(Color.WHITE)
	st.set_uv(Vector2(0, 0))
	st.add_vertex(a)
	st.set_uv(Vector2(1, 0))
	st.add_vertex(b)
	st.set_uv(Vector2(1, 1))
	st.add_vertex(c)
	st.set_uv(Vector2(0, 0))
	st.add_vertex(a)
	st.set_uv(Vector2(1, 1))
	st.add_vertex(c)
	st.set_uv(Vector2(0, 1))
	st.add_vertex(d)
	# Opposite face for thin aluminum fins
	st.set_uv(Vector2(0, 0))
	st.add_vertex(a)
	st.set_uv(Vector2(1, 1))
	st.add_vertex(c)
	st.set_uv(Vector2(1, 0))
	st.add_vertex(b)
	st.set_uv(Vector2(0, 0))
	st.add_vertex(a)
	st.set_uv(Vector2(0, 1))
	st.add_vertex(d)
	st.set_uv(Vector2(1, 1))
	st.add_vertex(c)


func _build_hulishan_fort(parent: Node3D) -> void:
	# Grounded on dry coastal bluff (-920, 3368) with deep seawall foundation to SEA_Y - 3.0
	var fx := -920.0
	var fz := 3368.0
	var fy := sample_terrain_y(fx, fz)
	var fort := Node3D.new()
	fort.name = "HulishanFort"
	fort.position = Vector3(fx, fy, fz)

	var base_skirt_h := maxf(fy - (SEA_Y - 3.0) + 2.0, 12.0)
	var seawall := MeshInstance3D.new()
	var sm := CylinderMesh.new()
	sm.top_radius = 40.0
	sm.bottom_radius = 48.0
	sm.height = base_skirt_h
	sm.radial_segments = 8
	sm.material = _materials["fort_stone"]
	seawall.mesh = sm
	seawall.position = Vector3(0.0, 2.0 - base_skirt_h * 0.5, 0.0)
	fort.add_child(seawall)

	# Upper stone parapet ring with crenellated merlons
	for i in range(8):
		var a := float(i) / 8.0 * TAU + PI / 8.0
		var wall := MeshInstance3D.new()
		var wm := BoxMesh.new()
		wm.size = Vector3(28.5, 4.8, 4.2)
		wm.material = _materials["fort_stone"]
		wall.mesh = wm
		wall.position = Vector3(sin(a) * 35.0, 4.2, cos(a) * 35.0)
		wall.rotation.y = a
		fort.add_child(wall)
		for m in [-9.0, 0.0, 9.0]:
			var mer := MeshInstance3D.new()
			var mm := BoxMesh.new()
			mm.size = Vector3(4.2, 2.1, 4.6)
			mm.material = _materials["fort_stone"]
			mer.mesh = mm
			var loc := Vector3(m, 7.6, 0.0).rotated(Vector3.UP, a)
			mer.position = Vector3(sin(a) * 35.0, 0.0, cos(a) * 35.0) + loc
			mer.rotation.y = a
			fort.add_child(mer)

	# Inner grass courtyard lawn
	var lawn := MeshInstance3D.new()
	var lm := CylinderMesh.new()
	lm.top_radius = 33.0
	lm.bottom_radius = 33.0
	lm.height = 0.6
	lm.radial_segments = 8
	lm.material = _materials["grass_park"]
	lawn.mesh = lm
	lawn.position = Vector3(0.0, 2.1, 0.0)
	fort.add_child(lawn)

	# Historic red-brick garrison hall + terracotta pitched roof inside fort
	var hall := MeshInstance3D.new()
	var hm := BoxMesh.new()
	hm.size = Vector3(24.0, 6.2, 11.0)
	hm.material = _materials["heritage_brick_lm"]
	hall.mesh = hm
	hall.position = Vector3(0.0, 5.2, -10.0)
	fort.add_child(hall)

	var hroof := MeshInstance3D.new()
	var hrm := PrismMesh.new()
	hrm.size = Vector3(26.0, 3.8, 13.0)
	hrm.material = _materials["terracotta_lm"]
	hroof.mesh = hrm
	hroof.position = Vector3(0.0, 10.1, -10.0)
	fort.add_child(hroof)

	# Krupp coastal cannon mount + barrel facing south toward Taiwan Strait
	var mount := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 7.5
	cm.bottom_radius = 8.2
	cm.height = 3.2
	cm.radial_segments = 12
	cm.material = _materials["bridge"]
	mount.mesh = cm
	mount.position = Vector3(0.0, 3.8, 11.0)
	fort.add_child(mount)

	var barrel := MeshInstance3D.new()
	var bm := CylinderMesh.new()
	bm.top_radius = 0.55
	bm.bottom_radius = 1.05
	bm.height = 14.5
	bm.radial_segments = 8
	bm.material = _materials["dark_iron"]
	barrel.mesh = bm
	barrel.position = Vector3(0.0, 6.8, 15.8)
	barrel.rotation_degrees = Vector3(78.0, 0.0, 0.0)
	fort.add_child(barrel)

	# Flagpole & red pennant
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.14
	pm.bottom_radius = 0.24
	pm.height = 24.0
	pm.radial_segments = 6
	pm.material = _materials["white_steel"]
	pole.mesh = pm
	pole.position = Vector3(-16.0, 14.0, 6.0)
	fort.add_child(pole)

	var flag := MeshInstance3D.new()
	var fm := BoxMesh.new()
	fm.size = Vector3(5.8, 3.2, 0.18)
	fm.material = _materials["flag_red"]
	flag.mesh = fm
	flag.position = Vector3(-13.0, 24.2, 6.0)
	fort.add_child(flag)

	parent.add_child(fort)


func _build_wuyuan_bay_arch(parent: Node3D) -> void:
	# Twin tilted butterfly white steel arches spanning Wuyuan Bay mouth (2460, -2520)
	var arch_root := Node3D.new()
	arch_root.name = "WuyuanBayArch"
	arch_root.position = Vector3(2460.0, 0.0, -2520.0)
	arch_root.rotation_degrees = Vector3(0.0, 38.0, 0.0)

	var span := 178.0
	var deck_y := 6.8
	var rise := 48.0

	var deck := MeshInstance3D.new()
	var dm := BoxMesh.new()
	dm.size = Vector3(span + 44.0, 2.2, 18.0)
	dm.material = _materials["bridge"]
	deck.mesh = dm
	deck.position = Vector3(0.0, deck_y, 0.0)
	arch_root.add_child(deck)

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs := 20
	for side_v in [-1.0, 1.0]:
		var side: float = float(side_v)
		for i in range(segs):
			var t0 := float(i) / float(segs)
			var t1 := float(i + 1) / float(segs)
			var x0 := lerpf(-span * 0.5, span * 0.5, t0)
			var x1 := lerpf(-span * 0.5, span * 0.5, t1)
			var h0 := sin(t0 * PI) * rise
			var h1 := sin(t1 * PI) * rise
			var z0 := side * (9.2 + h0 * 0.24)
			var z1 := side * (9.2 + h1 * 0.24)
			var p0 := Vector3(x0, deck_y + h0, z0)
			var p1 := Vector3(x1, deck_y + h1, z1)
			_push_double_fin(st, p0, p1, Vector3(0.0, 3.2, side * 0.8), 1.4)
			if i > 0 and i % 2 == 0:
				# Vertical suspender cable down to bridge deck
				_push_double_fin(
					st, Vector3(x0, deck_y + 0.5, side * 8.4), p0, Vector3(0.38, 0.0, 0.0), 0.2
				)
	st.generate_normals()
	var am := st.commit()
	am.surface_set_material(0, _materials["white_steel"])
	var ami := MeshInstance3D.new()
	ami.mesh = am
	arch_root.add_child(ami)

	for side_v in [-1.0, 1.0]:
		var abut := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(22.0, 16.0, 26.0)
		bm.material = _materials["bridge"]
		abut.mesh = bm
		abut.position = Vector3(float(side_v) * (span * 0.5 + 10.0), deck_y - 6.0, 0.0)
		arch_root.add_child(abut)

	parent.add_child(arch_root)


func _build_gaoqi_terminal(parent: Node3D) -> void:
	var ty := sample_terrain_y(GAOQI_TERM_POS.x, GAOQI_TERM_POS.y) - 0.5
	var root := Node3D.new()
	root.name = "GaoqiTerminal"
	root.position = Vector3(GAOQI_TERM_POS.x, ty, GAOQI_TERM_POS.y)
	root.rotation_degrees = Vector3(0.0, GAOQI_TERM_YAW_DEG, 0.0)

	# Glass main concourse hall + stone base
	var hall := MeshInstance3D.new()
	var hm := BoxMesh.new()
	hm.size = Vector3(186.0, 14.5, 44.0)
	hm.material = _materials["airport_glass"]
	hall.mesh = hm
	hall.position = Vector3(0.0, 7.25, 0.0)
	root.add_child(hall)

	# Swept Minnan swallow-tail wave canopy roof
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var xs := 14
	var w_half := 104.0
	var d_half := 29.0
	for i in range(xs):
		var t0 := float(i) / float(xs)
		var t1 := float(i + 1) / float(xs)
		var x0 := lerpf(-w_half, w_half, t0)
		var x1 := lerpf(-w_half, w_half, t1)
		var e0 := 15.2 + sin(t0 * PI * 3.0) * 1.9 + pow(absf(t0 - 0.5) * 2.0, 2.2) * 3.8
		var e1 := 15.2 + sin(t1 * PI * 3.0) * 1.9 + pow(absf(t1 - 0.5) * 2.0, 2.2) * 3.8
		var c0 := e0 + 3.4
		var c1 := e1 + 3.4
		_push_up_tri(
			st, Vector3(x0, e0, -d_half), Vector3(x1, e1, -d_half), Vector3(x1, c1, 0.0), 0.04
		)
		_push_up_tri(st, Vector3(x0, e0, -d_half), Vector3(x1, c1, 0.0), Vector3(x0, c0, 0.0), 0.04)
		_push_up_tri(st, Vector3(x0, c0, 0.0), Vector3(x1, c1, 0.0), Vector3(x1, e1, d_half), 0.04)
		_push_up_tri(
			st, Vector3(x0, c0, 0.0), Vector3(x1, e1, d_half), Vector3(x0, e0, d_half), 0.04
		)
	st.generate_normals()
	var roof_mesh := st.commit()
	roof_mesh.surface_set_material(0, _materials["airport_canopy"])
	var roof_mi := MeshInstance3D.new()
	roof_mi.mesh = roof_mesh
	root.add_child(roof_mi)

	# Side boarding finger piers
	for side_v in [-1.0, 1.0]:
		var pier := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(22.0, 9.5, 58.0)
		pm.material = _materials["airport_glass"]
		pier.mesh = pm
		pier.position = Vector3(float(side_v) * 78.0, 4.75, 42.0)
		root.add_child(pier)

	# Air-traffic control tower (44m tall) beside terminal
	var shaft := MeshInstance3D.new()
	var sm := CylinderMesh.new()
	sm.top_radius = 4.2
	sm.bottom_radius = 3.2
	sm.height = 36.0
	sm.radial_segments = 8
	sm.material = _materials["white_steel"]
	shaft.mesh = sm
	shaft.position = Vector3(-118.0, 18.0, -18.0)
	root.add_child(shaft)

	var cab := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 6.8
	cm.bottom_radius = 5.0
	cm.height = 5.8
	cm.radial_segments = 8
	cm.material = _materials["airport_glass"]
	cab.mesh = cm
	cab.position = Vector3(-118.0, 38.8, -18.0)
	root.add_child(cab)

	var cap := MeshInstance3D.new()
	var cpm := CylinderMesh.new()
	cpm.top_radius = 3.0
	cpm.bottom_radius = 7.4
	cpm.height = 2.4
	cpm.radial_segments = 8
	cpm.material = _materials["white_steel"]
	cap.mesh = cpm
	cap.position = Vector3(-118.0, 42.9, -18.0)
	root.add_child(cap)

	parent.add_child(root)


func _instantiate_chunk(key: Vector2i) -> void:
	var meta: Dictionary = chunk_index[key]
	var data := _read_json(str(meta["file"]))
	var chunk_node := Node3D.new()
	chunk_node.name = "Chunk_%d_%d" % [key.x, key.y]

	# 1. Merged road ribbons grouped by asphalt/concrete class
	var roads: Array = data.get("roads", [])
	var road_sts: Dictionary = {}
	var bridge_col_st := SurfaceTool.new()
	bridge_col_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bridge_tri_count := 0
	var road_col_st := SurfaceTool.new()
	road_col_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var road_tri_count := 0
	var runway_col_st := SurfaceTool.new()
	runway_col_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var runway_tri_count := 0
	var pier_xforms: Array[Transform3D] = []

	for r_var in roads:
		var r: Dictionary = r_var
		var rid := int(r.get("id", -1))
		if (
			excluded_way_ids.has(rid)
			or excluded_way_ids.has(int(rid / 10))
			or excluded_way_ids.has(int(rid / 100))
		):
			continue
		var rclass := str(r.get("class", "secondary"))
		var mat_key := _road_mat_key(rclass)
		var width := float(r.get("width", 14.0))
		var y_base := _road_layer_y(rclass, rid)
		var is_bridge := bool(r.get("bridge", false))
		var pts := _to_vec2_array(r.get("pts", []))
		if pts.size() < 2:
			continue
		var ys_raw: Array = r.get("ys", [])
		var ys := _to_float_array(ys_raw, pts, y_base)
		if not _stage_grid.is_empty():
			# Prevent Free Roam chunk road ribbons/colliders from poking above or Z-fighting
			# with the active stage highway deck; sink overlapping vertices cleanly below deck.
			var clamp_r := _stage_clear_hw + width * 0.5 + 3.5
			var overlap_cnt := 0
			for vi in range(pts.size()):
				var hit := _nearest_stage_sample(pts[vi].x, pts[vi].y, clamp_r)
				if hit.x < clamp_r:
					overlap_cnt += 1
					var cap_y := hit.y - y_base - 0.52
					if ys[vi] > cap_y:
						ys[vi] = cap_y
			# If a synthetic Free Roam stage-network road is fully covered by the active stage, skip duplicating it
			if bool(r.get("stage_network", false)) and overlap_cnt >= maxi(2, pts.size() - 1):
				continue
		if not road_sts.has(mat_key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			road_sts[mat_key] = st
		var rst: SurfaceTool = road_sts[mat_key]
		# road_asphalt_express.png paints lane dashes horizontally along U, so swap UV axes for expressways.
		_append_road_ribbon(
			rst, pts, ys, width, y_base, 0.08 if mat_key == "runway" else 0.05, mat_key == "express"
		)

		if is_bridge:
			_append_road_ribbon(bridge_col_st, pts, ys, width, y_base, 0.05)
			bridge_tri_count += (pts.size() - 1) * 2
			# Concrete piers grounded cleanly down to sea bed or valley terrain
			var accum := 0.0
			for i in range(pts.size() - 1):
				var p1 := pts[i]
				var p2 := pts[i + 1]
				var d := p1.distance_to(p2)
				accum += d
				if accum >= 85.0:
					accum = 0.0
					var top_py := ys[i + 1] + y_base
					var ground_py := minf(sample_terrain_y(p2.x, p2.y), SEA_Y) - 1.5
					var h_p := top_py - ground_py
					if h_p > 1.2:
						pier_xforms.append(
							Transform3D(
								Basis.from_scale(Vector3(1.0, h_p, 1.0)),
								Vector3(p2.x, ground_py + h_p * 0.5, p2.y)
							)
						)
		elif mat_key == "runway":
			# Airport runways/taxiways/aprons must have concrete colliders (avoid terrain grass penalty).
			_append_road_ribbon(runway_col_st, pts, ys, width, y_base, 0.08)
			runway_tri_count += (pts.size() - 1) * 2
		elif (
			rclass
			in [
				"motorway",
				"trunk",
				"primary",
				"secondary",
				"tertiary",
				"motorway_link",
				"trunk_link",
				"primary_link",
				"secondary_link"
			]
		):
			# Add collider on arterial, tertiary & link ramps so tires sit directly on visible asphalt.
			_append_road_ribbon(road_col_st, pts, ys, width, y_base, 0.05)
			road_tri_count += (pts.size() - 1) * 2

	for mat_key in road_sts.keys():
		var rst: SurfaceTool = road_sts[mat_key]
		rst.generate_normals()
		var mesh := rst.commit()
		mesh.surface_set_material(0, _road_mats[mat_key])
		var rmi := MeshInstance3D.new()
		rmi.mesh = mesh
		rmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(rmi)

	for col_spec in [
		["ChunkRoadCollider", road_col_st, road_tri_count, "city_asphalt"],
		["ChunkBridgeCollider", bridge_col_st, bridge_tri_count, "bridge_concrete"],
		["ChunkRunwayCollider", runway_col_st, runway_tri_count, "runway_concrete"],
	]:
		if int(col_spec[2]) <= 0:
			continue
		var cst: SurfaceTool = col_spec[1]
		cst.generate_normals()
		var bc_mesh := cst.commit()
		var b_body := StaticBody3D.new()
		b_body.name = str(col_spec[0])
		b_body.set_meta("surface_type", str(col_spec[3]))
		var b_col := CollisionShape3D.new()
		b_col.shape = bc_mesh.create_trimesh_shape()
		b_body.add_child(b_col)
		chunk_node.add_child(b_body)

	if not pier_xforms.is_empty():
		var pier_mesh := BoxMesh.new()
		pier_mesh.size = Vector3(3.2, 1.0, 3.2)
		pier_mesh.material = _materials["bridge"]
		var mm_pier := MultiMesh.new()
		mm_pier.transform_format = MultiMesh.TRANSFORM_3D
		mm_pier.mesh = pier_mesh
		mm_pier.instance_count = pier_xforms.size()
		for i in range(pier_xforms.size()):
			mm_pier.set_instance_transform(i, pier_xforms[i])
		var mmi_pier := MultiMeshInstance3D.new()
		mmi_pier.multimesh = mm_pier
		mmi_pier.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(mmi_pier)

	# 2. Detailed multi-part buildings grouped by facade material style + unified structural/roof buckets
	var storefronts := SurfaceTool.new()
	var has_shops := false
	if stage_scenery != null:
		storefronts.begin(Mesh.PRIMITIVE_TRIANGLES)
	var buildings: Array = data.get("buildings", [])
	var bldg_sts: Dictionary = {}
	var struct_st := SurfaceTool.new()
	struct_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var roof_tile_st := SurfaceTool.new()
	roof_tile_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var struct_tris := 0
	var roof_tile_tris := 0

	for b_var in buildings:
		var b: Dictionary = b_var
		var style := str(b.get("style", "modern_light"))
		var district := str(b.get("district", ""))
		if not _bldg_mats.has(style):
			style = "modern_light"
		var pts := _to_vec2_array(b.get("pts", []))
		if pts.size() < 3:
			continue
		var h := float(b.get("height", 14.0))
		var cx := float(b.get("cx", pts[0].x))
		var cz := float(b.get("cz", pts[0].y))
		if _should_skip_building(pts, cx, cz, h, style, district):
			_skipped_buildings_count += 1
			continue
		var base_y := float(b.get("base_y", sample_terrain_y(cx, cz)))
		var seed_h := absi(hash(Vector2i(int(round(cx * 2.0)), int(round(cz * 2.0)))))
		if stage_scenery != null and h > 5.4 and base_y < 28.0 and style != "hangar":
			if _nearest_stage_sample(cx, cz, 40.0).x < 40.0:
				if stage_scenery.storefront(storefronts, _ensure_cw_xz(pts), base_y, seed_h):
					has_shops = true
		var mat_key := _pick_building_facade_key(style, h, seed_h)
		if not bldg_sts.has(mat_key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			bldg_sts[mat_key] = st
		var added := _append_building_detailed(
			bldg_sts[mat_key] as SurfaceTool,
			struct_st,
			roof_tile_st,
			pts,
			base_y,
			h,
			style,
			mat_key,
			seed_h
		)
		struct_tris += int(added.x)
		roof_tile_tris += int(added.y)

	if has_shops:
		stage_scenery.commit(storefronts, chunk_node, "ShopFronts", 310.0)
	for mat_key in bldg_sts.keys():
		var bst: SurfaceTool = bldg_sts[mat_key]
		bst.generate_normals()
		var bmesh := bst.commit()
		bmesh.surface_set_material(0, _bldg_mats[mat_key])
		var bmi := MeshInstance3D.new()
		bmi.name = "Bldg_%s" % str(mat_key)
		bmi.mesh = bmesh
		# Keep directional shadows crisp on main vertical shafts; skip small roof/industrial details
		bmi.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if str(mat_key) == "hangar"
			else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		)
		chunk_node.add_child(bmi)

	if struct_tris > 0:
		struct_st.generate_normals()
		var smesh := struct_st.commit()
		smesh.surface_set_material(0, _bldg_mats["bldg_struct"])
		var smi := MeshInstance3D.new()
		smi.name = "Bldg_Struct"
		smi.mesh = smesh
		smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(smi)

	if roof_tile_tris > 0:
		roof_tile_st.generate_normals()
		var rtmesh := roof_tile_st.commit()
		rtmesh.surface_set_material(0, _bldg_mats["bldg_roof_tile"])
		var rtmi := MeshInstance3D.new()
		rtmi.name = "Bldg_RoofTile"
		rtmi.mesh = rtmesh
		rtmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(rtmi)

	_chunk_root.add_child(chunk_node)
	loaded_chunks[key] = chunk_node


func _pick_building_facade_key(style: String, height: float, seed_h: int) -> String:
	var m := seed_h % 100
	match style:
		"modern_light":
			if height >= 24.0:
				return "modern_05" if m < 45 else ("modern_03" if m < 75 else "modern_04")
			if m < 32:
				return "modern_light"
			if m < 58:
				return "modern_05"
			if m < 78:
				return "modern_03"
			if m < 92:
				return "modern_04"
			return "coastal_stucco"
		"modern_glass":
			if m < 32:
				return "modern_glass"
			if m < 64:
				return "modern_06"
			if m < 84:
				return "modern_04"
			return "glass_teal"
		"brick_warm":
			# Give XMU / Baicheng buildings crisp windows (74%) + warm stucco / heritage brick accents (26%)
			if m < 74:
				return "brick_warm"
			if m < 90:
				return "coastal_stucco"
			return "heritage_brick"
		"coastal_stucco":
			return "coastal_stucco" if m < 62 else "modern_05"
		"concrete_port":
			return "concrete_port"
		"hangar":
			return "hangar"
		_:
			return "modern_light"


func _facade_uv_meters(mat_key: String) -> Vector2:
	match mat_key:
		"modern_light", "brick_warm":
			return Vector2(9.2, 6.8)  # 2 window rows -> 3.4m/floor
		"modern_03":
			return Vector2(9.0, 9.9)  # 3 window rows
		"modern_04":
			return Vector2(9.6, 13.0)  # 4 window rows
		"modern_05":
			return Vector2(9.6, 12.8)  # 4 window rows
		"modern_06":
			return Vector2(9.2, 6.8)
		"modern_glass":
			return Vector2(9.2, 13.2)
		"glass_teal":
			return Vector2(10.0, 10.2)  # 3 window rows
		"heritage_brick":
			return Vector2(5.5, 4.8)
		"coastal_stucco":
			return Vector2(7.5, 6.2)
		_:
			return Vector2(11.0, 9.0)


func _bldg_tint_linear(style: String, mat_key: String, seed_h: int) -> Color:
	var r1 := float((seed_h >> 3) % 100) / 100.0
	var r2 := float((seed_h >> 10) % 100) / 100.0
	var srgb := Color.WHITE
	if style == "brick_warm" and mat_key == "brick_warm":
		# Subtle Jiageng warm terracotta / burnt sienna / sandstone red diversity
		srgb = Color(lerpf(0.92, 1.08, r1), lerpf(0.84, 1.02, r2), lerpf(0.80, 0.96, r2))
	elif style == "brick_warm" and mat_key == "coastal_stucco":
		srgb = Color(lerpf(0.94, 1.04, r1), lerpf(0.88, 0.98, r1), lerpf(0.76, 0.88, r2))
	elif mat_key in ["modern_glass", "modern_06", "glass_teal", "modern_04"]:
		srgb = Color(lerpf(0.84, 1.02, r1), lerpf(0.90, 1.04, r2), lerpf(0.94, 1.10, r2))
	elif mat_key == "concrete_port" or mat_key == "hangar":
		var v := lerpf(0.80, 1.04, r1)
		srgb = Color(v * 0.98, v, v * 1.02)
	else:
		var v := lerpf(0.86, 1.08, r1)
		var warm := lerpf(-0.04, 0.04, r2)
		srgb = Color(v + warm, v + warm * 0.4, v - warm)
	var lin := srgb.srgb_to_linear()
	return Color(lin.r, lin.g, lin.b, 1.0)


func _srgb_lin(r: float, g: float, b: float, a: float = 1.0) -> Color:
	var c := Color(r, g, b).srgb_to_linear()
	return Color(c.r, c.g, c.b, a)


func _append_building_detailed(
	wall_st: SurfaceTool,
	struct_st: SurfaceTool,
	roof_tile_st: SurfaceTool,
	pts: PackedVector2Array,
	base_y: float,
	height: float,
	style: String,
	mat_key: String,
	seed_h: int
) -> Vector2i:
	var cw_pts := _ensure_cw_xz(pts)
	var n := cw_pts.size()
	var struct_tris := 0
	var tile_tris := 0

	var foot_y := base_y - 4.0
	var top_y := base_y + height
	var has_podium := height >= 9.5 and style != "hangar"
	var pod_h := (clampf(height * 0.22, 3.0, 4.4) if height < 34.0 else 5.6) if has_podium else 0.0
	var shaft_y0 := base_y + pod_h

	# Compute centroid, bounding box, and area
	var centroid := Vector2.ZERO
	var bb := Rect2(cw_pts[0], Vector2.ZERO)
	var signed_area := 0.0
	for i in range(n):
		var p1 := cw_pts[i]
		var p2 := cw_pts[(i + 1) % n]
		centroid += p1
		bb = bb.expand(p1)
		signed_area += p1.x * p2.y - p2.x * p1.y
	centroid /= float(n)
	var area := absf(signed_area) * 0.5
	var min_side := minf(bb.size.x, bb.size.y)

	# 1. Foundation skirt (dark AO grounded into slope)
	var foot_col_bot := _srgb_lin(0.46, 0.45, 0.44, 0.68)
	var foot_col_top := _srgb_lin(0.68, 0.66, 0.63, 0.90)
	for i in range(n):
		var a := cw_pts[i]
		var b := cw_pts[(i + 1) % n]
		var seg_len := a.distance_to(b)
		if seg_len < 0.4:
			continue
		_push_wall_quad_col(
			struct_st,
			Vector3(a.x, foot_y, a.y),
			Vector3(b.x, foot_y, b.y),
			Vector3(b.x, base_y, b.y),
			Vector3(a.x, base_y, a.y),
			seg_len / 7.5,
			4.0 / 6.0,
			foot_col_bot,
			foot_col_top
		)
		struct_tris += 2

	# 2. Ground-floor stone/slate podium + subtle projecting belt band
	if has_podium:
		var pod_bot := (
			_srgb_lin(0.86, 0.80, 0.72, 0.78)
			if style == "brick_warm"
			else (
				_srgb_lin(0.40, 0.44, 0.48, 0.78)
				if style == "modern_glass"
				else _srgb_lin(0.84, 0.82, 0.78, 0.78)
			)
		)
		var pod_top := (
			_srgb_lin(0.95, 0.90, 0.82, 0.98)
			if style == "brick_warm"
			else (
				_srgb_lin(0.54, 0.58, 0.63, 0.96)
				if style == "modern_glass"
				else _srgb_lin(0.92, 0.90, 0.87, 0.96)
			)
		)
		var pod_out := 0.28 if (area >= 120.0 and n <= 12) else 0.0
		var p_pts := _inset_polygon_safe(cw_pts, -pod_out, area) if pod_out > 0.0 else cw_pts
		for i in range(n):
			var a := p_pts[i]
			var b := p_pts[(i + 1) % n]
			var seg_len := a.distance_to(b)
			if seg_len < 0.4:
				continue
			_push_wall_quad_col(
				struct_st,
				Vector3(a.x, base_y, a.y),
				Vector3(b.x, base_y, b.y),
				Vector3(b.x, shaft_y0, b.y),
				Vector3(a.x, shaft_y0, a.y),
				seg_len / 3.8,
				pod_h / 3.0,
				pod_bot,
				pod_top
			)
			struct_tris += 2
		if pod_out > 0.0:
			var ledge_col := _srgb_lin(0.92, 0.91, 0.89, 1.0)
			for i in range(n):
				var oa := p_pts[i]
				var ob := p_pts[(i + 1) % n]
				var ia := cw_pts[i]
				var ib := cw_pts[(i + 1) % n]
				_push_up_tri_col(
					struct_st,
					Vector3(oa.x, shaft_y0, oa.y),
					Vector3(ob.x, shaft_y0, ob.y),
					Vector3(ib.x, shaft_y0, ib.y),
					0.14,
					ledge_col
				)
				_push_up_tri_col(
					struct_st,
					Vector3(oa.x, shaft_y0, oa.y),
					Vector3(ib.x, shaft_y0, ib.y),
					Vector3(ia.x, shaft_y0, ia.y),
					0.14,
					ledge_col
				)
				struct_tris += 2

	# 3. Main windowed/curtain-wall shaft with linear hue/value tint + baked vertical AO
	var uv_m := _facade_uv_meters(mat_key)
	var base_tint := _bldg_tint_linear(style, mat_key, seed_h)
	var col_bot := Color(base_tint.r, base_tint.g, base_tint.b, 0.86 if has_podium else 0.72)
	var col_top := Color(base_tint.r, base_tint.g, base_tint.b, 0.94)
	var shaft_h := maxf(top_y - shaft_y0, 0.5)
	for i in range(n):
		var a := cw_pts[i]
		var b := cw_pts[(i + 1) % n]
		var seg_len := a.distance_to(b)
		if seg_len < 0.4:
			continue
		var u_rep := maxf(0.5, seg_len / uv_m.x)
		var v_rep := maxf(0.5, shaft_h / uv_m.y)
		_push_wall_quad_col(
			wall_st,
			Vector3(a.x, shaft_y0, a.y),
			Vector3(b.x, shaft_y0, b.y),
			Vector3(b.x, top_y, b.y),
			Vector3(a.x, top_y, a.y),
			u_rep,
			v_rep,
			col_bot,
			col_top
		)

	# 4. Roof assembly: Minnan terracotta pitched hip roof (brick_warm/coastal) OR parapet + concrete roof + penthouses
	var use_tile_pitched := (
		(style == "brick_warm" and area >= 24.0 and area <= 1100.0)
		or (style == "coastal_stucco" and area >= 30.0 and area <= 420.0 and (seed_h % 2 == 0))
	)
	var convex_ok := use_tile_pitched and n <= 12 and _is_fan_valid_cw(cw_pts, centroid)

	if convex_ok:
		var eave_pts := _inset_polygon_safe(cw_pts, -0.45, area)
		var ridge_h := clampf(min_side * 0.22, 1.35, 3.3)
		var apex := Vector3(centroid.x, top_y + ridge_h, centroid.y)
		var tile_col := _srgb_lin(
			lerpf(0.92, 1.06, float(seed_h % 100) / 100.0),
			lerpf(0.84, 0.96, float((seed_h >> 4) % 100) / 100.0),
			0.88,
			1.0
		)
		var eave_col := Color(tile_col.r, tile_col.g, tile_col.b, 0.84)
		for i in range(n):
			var p0 := eave_pts[i]
			var p1 := eave_pts[(i + 1) % n]
			var seg_len := p0.distance_to(p1)
			var u0 := 0.0
			var u1 := maxf(1.0, seg_len * 0.34)
			var um := u1 * 0.5
			var v_top := maxf(
				1.0,
				(
					(
						Vector2(centroid.x - (p0.x + p1.x) * 0.5, centroid.y - (p0.y + p1.y) * 0.5)
						. length()
					)
					* 0.36
				)
			)
			_push_up_tri_uv_col(
				roof_tile_st,
				Vector3(p0.x, top_y - 0.1, p0.y),
				Vector3(p1.x, top_y - 0.1, p1.y),
				apex,
				Vector2(u0, 0.0),
				Vector2(u1, 0.0),
				Vector2(um, v_top),
				eave_col,
				eave_col,
				tile_col
			)
			tile_tris += 1
		# White fascia eave underside
		var trim_col := _srgb_lin(0.90, 0.87, 0.82, 0.92)
		for i in range(n):
			var p0 := eave_pts[i]
			var p1 := eave_pts[(i + 1) % n]
			_push_wall_quad_col(
				struct_st,
				Vector3(p0.x, top_y - 0.42, p0.y),
				Vector3(p1.x, top_y - 0.42, p1.y),
				Vector3(p1.x, top_y - 0.08, p1.y),
				Vector3(p0.x, top_y - 0.08, p0.y),
				1.0,
				0.25,
				trim_col,
				trim_col
			)
			struct_tris += 2
	else:
		# Flat recessed architectural roof + miter-inset parapet + rooftop equipment / setback crown
		var para_h := (
			0.0
			if style == "hangar"
			else (clampf(0.55 + height * 0.012, 0.60, 1.05) if height >= 6.5 else 0.0)
		)
		var inner_pts := (
			_inset_polygon_safe(cw_pts, 0.45, area)
			if (para_h > 0.0 and area >= 40.0)
			else PackedVector2Array()
		)
		var roof_col := (
			_srgb_lin(0.76, 0.39, 0.31, 0.96)
			if style == "brick_warm"
			else (
				_srgb_lin(0.38, 0.41, 0.45, 0.98)
				if height >= 24.0
				else (
					_srgb_lin(0.54, 0.58, 0.62, 0.98)
					if (style == "concrete_port" or style == "hangar")
					else _srgb_lin(0.64, 0.64, 0.62, 0.98)
				)
			)
		)
		var roof_st := roof_tile_st if style == "brick_warm" else struct_st
		var roof_uv := 0.24 if style == "brick_warm" else 0.09
		var tris := Geometry2D.triangulate_polygon(cw_pts)
		var roof_y := top_y + (0.04 if para_h == 0.0 else 0.0)
		for t in range(0, tris.size(), 3):
			var p0 := cw_pts[tris[t]]
			var p1 := cw_pts[tris[t + 1]]
			var p2 := cw_pts[tris[t + 2]]
			_push_up_tri_col(
				roof_st,
				Vector3(p0.x, roof_y, p0.y),
				Vector3(p1.x, roof_y, p1.y),
				Vector3(p2.x, roof_y, p2.y),
				roof_uv,
				Color.WHITE if style == "brick_warm" else roof_col
			)
			if style == "brick_warm":
				tile_tris += 1
			else:
				struct_tris += 1

		if para_h > 0.0:
			var p_out_col := _srgb_lin(0.86, 0.85, 0.84, 0.96)
			var p_cap_col := _srgb_lin(0.92, 0.92, 0.93, 1.0)
			for i in range(n):
				var oa := cw_pts[i]
				var ob := cw_pts[(i + 1) % n]
				var seg_len := oa.distance_to(ob)
				if seg_len < 0.4:
					continue
				_push_wall_quad_col(
					struct_st,
					Vector3(oa.x, top_y, oa.y),
					Vector3(ob.x, top_y, ob.y),
					Vector3(ob.x, top_y + para_h, ob.y),
					Vector3(oa.x, top_y + para_h, oa.y),
					seg_len / 6.0,
					0.35,
					p_out_col,
					p_cap_col
				)
				struct_tris += 2
				if inner_pts.size() == n:
					var ia := inner_pts[i]
					var ib := inner_pts[(i + 1) % n]
					_push_up_tri_col(
						struct_st,
						Vector3(oa.x, top_y + para_h, oa.y),
						Vector3(ob.x, top_y + para_h, ob.y),
						Vector3(ib.x, top_y + para_h, ib.y),
						0.16,
						p_cap_col
					)
					_push_up_tri_col(
						struct_st,
						Vector3(oa.x, top_y + para_h, oa.y),
						Vector3(ib.x, top_y + para_h, ib.y),
						Vector3(ia.x, top_y + para_h, ia.y),
						0.16,
						p_cap_col
					)
					# Inner parapet return face
					_push_wall_quad_col(
						struct_st,
						Vector3(ib.x, top_y, ib.y),
						Vector3(ia.x, top_y, ia.y),
						Vector3(ia.x, top_y + para_h, ia.y),
						Vector3(ib.x, top_y + para_h, ib.y),
						seg_len / 6.0,
						0.35,
						p_out_col,
						p_cap_col
					)
					struct_tris += 4

		# Rooftop penthouse / HVAC box / setback crown for larger buildings
		if area >= 100.0 and height >= 9.0 and style != "hangar":
			var ph_scale := lerpf(0.30, 0.48, float((seed_h >> 6) % 100) / 100.0)
			if height >= 34.0:
				ph_scale = 0.56
			var hw := maxf(bb.size.x * 0.5 * ph_scale, 2.2)
			var hd := maxf(bb.size.y * 0.5 * ph_scale, 2.2)
			var corners := [
				centroid + Vector2(-hw, -hd),
				centroid + Vector2(hw, -hd),
				centroid + Vector2(hw, hd),
				centroid + Vector2(-hw, hd),
			]
			var inside_ok := true
			for cr in corners:
				if not Geometry2D.is_point_in_polygon(cr, cw_pts):
					inside_ok = false
					break
			if inside_ok:
				var ph_h := clampf(2.4 + (height - 10.0) * 0.08, 2.2, 6.2)
				var ph_c := (
					_srgb_lin(0.60, 0.63, 0.67, 0.94)
					if height < 34.0
					else _srgb_lin(0.46, 0.52, 0.58, 0.96)
				)
				var ph_top := _srgb_lin(0.76, 0.78, 0.80, 1.0)
				var ph_pts := _ensure_cw_xz(PackedVector2Array(corners))
				for i in range(4):
					var a := ph_pts[i]
					var b := ph_pts[(i + 1) % 4]
					_push_wall_quad_col(
						struct_st,
						Vector3(a.x, top_y, a.y),
						Vector3(b.x, top_y, b.y),
						Vector3(b.x, top_y + ph_h, b.y),
						Vector3(a.x, top_y + ph_h, a.y),
						1.5,
						1.0,
						ph_c,
						ph_top
					)
					struct_tris += 2
				_push_up_tri_col(
					struct_st,
					Vector3(ph_pts[0].x, top_y + ph_h, ph_pts[0].y),
					Vector3(ph_pts[1].x, top_y + ph_h, ph_pts[1].y),
					Vector3(ph_pts[2].x, top_y + ph_h, ph_pts[2].y),
					0.12,
					ph_top
				)
				_push_up_tri_col(
					struct_st,
					Vector3(ph_pts[0].x, top_y + ph_h, ph_pts[0].y),
					Vector3(ph_pts[2].x, top_y + ph_h, ph_pts[2].y),
					Vector3(ph_pts[3].x, top_y + ph_h, ph_pts[3].y),
					0.12,
					ph_top
				)
				struct_tris += 2
				# Tall skyline spire/beacon frame for >=65m towers
				if height >= 65.0:
					var sp_r := 0.7
					var sp_h := 11.5
					var s_pts := _ensure_cw_xz(
						PackedVector2Array(
							[
								centroid + Vector2(-sp_r, -sp_r),
								centroid + Vector2(sp_r, -sp_r),
								centroid + Vector2(sp_r, sp_r),
								centroid + Vector2(-sp_r, sp_r),
							]
						)
					)
					var s_col := _srgb_lin(0.92, 0.94, 0.96, 1.0)
					for i in range(4):
						var a := s_pts[i]
						var b := s_pts[(i + 1) % 4]
						_push_wall_quad_col(
							struct_st,
							Vector3(a.x, top_y + ph_h, a.y),
							Vector3(b.x, top_y + ph_h, b.y),
							Vector3(b.x, top_y + ph_h + sp_h, b.y),
							Vector3(a.x, top_y + ph_h + sp_h, a.y),
							0.5,
							2.0,
							s_col,
							s_col
						)
						struct_tris += 2

	return Vector2i(struct_tris, tile_tris)


func _inset_polygon_safe(
	cw_pts: PackedVector2Array, inset_m: float, orig_area: float
) -> PackedVector2Array:
	var n := cw_pts.size()
	var out := PackedVector2Array()
	out.resize(n)
	for i in range(n):
		var prev := cw_pts[(i - 1 + n) % n]
		var cur := cw_pts[i]
		var nxt := cw_pts[(i + 1) % n]
		var d0 := (cur - prev).normalized()
		var d1 := (nxt - cur).normalized()
		# For CW XZ (area < 0), inward normal points LEFT of edge direction (d.y, -d.x)
		var n0 := Vector2(d0.y, -d0.x)
		var n1 := Vector2(d1.y, -d1.x)
		var bisect := n0 + n1
		var bl := bisect.length()
		if bl < 0.15:
			out[i] = cur + n1 * inset_m
		else:
			bisect /= bl
			var denom := maxf(bisect.dot(n1), 0.55)
			out[i] = cur + bisect * clampf(inset_m / denom, -1.8, 1.8)
	if inset_m > 0.0:
		var a2 := 0.0
		for i in range(n):
			var p1 := out[i]
			var p2 := out[(i + 1) % n]
			a2 += p1.x * p2.y - p2.x * p1.y
		if absf(a2) * 0.5 < orig_area * 0.35 or a2 > 0.0:
			return PackedVector2Array()
	return out


func _is_fan_valid_cw(cw_pts: PackedVector2Array, center: Vector2) -> bool:
	var n := cw_pts.size()
	for i in range(n):
		var a := cw_pts[i]
		var b := cw_pts[(i + 1) % n]
		# Cross product in XZ plane matching CW (area < 0)
		var tri_area2 := (a.x - center.x) * (b.y - center.y) - (b.x - center.x) * (a.y - center.y)
		if tri_area2 >= -0.05:
			return false
	return true


func _push_up_tri_col(
	st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, uv_scale: float, col: Color
) -> void:
	_push_up_tri_uv_col(
		st,
		a,
		b,
		c,
		Vector2(a.x * uv_scale, a.z * uv_scale),
		Vector2(b.x * uv_scale, b.z * uv_scale),
		Vector2(c.x * uv_scale, c.z * uv_scale),
		col,
		col,
		col
	)


func _push_up_tri_uv_col(
	st: SurfaceTool,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	ua: Vector2,
	ub: Vector2,
	uc: Vector2,
	ca: Color,
	cb: Color,
	cc: Color
) -> void:
	var n := (c - a).cross(b - a)
	if n.y >= 0.0:
		st.set_color(ca)
		st.set_uv(ua)
		st.add_vertex(a)
		st.set_color(cb)
		st.set_uv(ub)
		st.add_vertex(b)
		st.set_color(cc)
		st.set_uv(uc)
		st.add_vertex(c)
	else:
		st.set_color(ca)
		st.set_uv(ua)
		st.add_vertex(a)
		st.set_color(cc)
		st.set_uv(uc)
		st.add_vertex(c)
		st.set_color(cb)
		st.set_uv(ub)
		st.add_vertex(b)


func _push_wall_quad_col(
	st: SurfaceTool,
	v0: Vector3,
	v1: Vector3,
	v2: Vector3,
	v3: Vector3,
	u_rep: float,
	v_rep: float,
	col_bot: Color,
	col_top: Color
) -> void:
	st.set_color(col_bot)
	st.set_uv(Vector2(0.0, v_rep))
	st.add_vertex(v0)
	st.set_color(col_top)
	st.set_uv(Vector2(u_rep, 0.0))
	st.add_vertex(v2)
	st.set_color(col_bot)
	st.set_uv(Vector2(u_rep, v_rep))
	st.add_vertex(v1)
	st.set_color(col_bot)
	st.set_uv(Vector2(0.0, v_rep))
	st.add_vertex(v0)
	st.set_color(col_top)
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(v3)
	st.set_color(col_top)
	st.set_uv(Vector2(u_rep, 0.0))
	st.add_vertex(v2)


func _push_quad_col_uv(
	st: SurfaceTool,
	p00: Vector3,
	p10: Vector3,
	p11: Vector3,
	p01: Vector3,
	u00: Vector2,
	u10: Vector2,
	u11: Vector2,
	u01: Vector2,
	col_bot: Color,
	col_top: Color
) -> void:
	# Outward-facing CW winding for counter-clockwise (ang increasing) loft rings around +Y
	st.set_color(col_bot)
	st.set_uv(u00)
	st.add_vertex(p00)
	st.set_color(col_bot)
	st.set_uv(u10)
	st.add_vertex(p10)
	st.set_color(col_top)
	st.set_uv(u11)
	st.add_vertex(p11)
	st.set_color(col_bot)
	st.set_uv(u00)
	st.add_vertex(p00)
	st.set_color(col_top)
	st.set_uv(u11)
	st.add_vertex(p11)
	st.set_color(col_top)
	st.set_uv(u01)
	st.add_vertex(p01)


func _road_mat_key(rclass: String) -> String:
	match rclass:
		"motorway", "trunk", "trunk_link", "motorway_link":
			return "express"
		"primary", "primary_link":
			return "coastal"
		"runway", "taxiway", "apron":
			return "runway"
		_:
			return "basic"


func _road_layer_y(rclass: String, way_id: int = 0) -> float:
	# Deterministic per-way micro-offset (0..16mm) within each 20-25mm class band eliminates
	# coplanar Z-fighting at same-class intersections while staying well below HuandaoMainTrack.
	var micro := float(posmod(way_id * 73 + 19, 17)) * 0.001
	match rclass:
		"motorway", "trunk":
			return 0.245 + micro
		"primary":
			return 0.220 + micro
		"trunk_link", "motorway_link", "primary_link":
			return 0.195 + micro
		"secondary":
			return 0.170 + micro
		"runway":
			return 0.150 + micro
		_:
			return 0.130 + micro


func _append_road_ribbon(
	st: SurfaceTool,
	pts: PackedVector2Array,
	ys: PackedFloat32Array,
	width: float,
	y_off: float,
	uv_tile: float,
	swap_uv: bool = false
) -> void:
	# Build a continuous terrain-following miter-joined ribbon with zero corner cracks.
	var clean := PackedVector2Array()
	var clean_y := PackedFloat32Array()
	for i in range(pts.size()):
		var p := pts[i]
		if clean.is_empty() or clean[clean.size() - 1].distance_to(p) >= 0.5:
			clean.append(p)
			clean_y.append(ys[i] + y_off)
	var m := clean.size()
	if m < 2:
		return

	var half := width * 0.5
	var seg_normals: Array[Vector2] = []
	seg_normals.resize(m - 1)
	for i in range(m - 1):
		var dir := (clean[i + 1] - clean[i]).normalized()
		seg_normals[i] = Vector2(-dir.y, dir.x)

	var offsets: Array[Vector2] = []
	offsets.resize(m)
	for j in range(m):
		if j == 0:
			offsets[j] = seg_normals[0] * half
		elif j == m - 1:
			offsets[j] = seg_normals[m - 2] * half
		else:
			var n_prev := seg_normals[j - 1]
			var n_next := seg_normals[j]
			var miter := n_prev + n_next
			var mlen := miter.length()
			if mlen < 0.05:
				offsets[j] = n_next * half
			else:
				miter /= mlen
				var denom := maxf(miter.dot(n_next), 0.55)
				offsets[j] = miter * (half / denom)

	var dist := 0.0
	for i in range(m - 1):
		var a := clean[i]
		var b := clean[i + 1]
		var ya := clean_y[i]
		var yb := clean_y[i + 1]
		var slen := a.distance_to(b)
		var oa := offsets[i]
		var ob := offsets[i + 1]
		var p0 := Vector3(a.x - oa.x, ya, a.y - oa.y)
		var p1 := Vector3(a.x + oa.x, ya, a.y + oa.y)
		var p2 := Vector3(b.x + ob.x, yb, b.y + ob.y)
		var p3 := Vector3(b.x - ob.x, yb, b.y - ob.y)
		var v0 := dist * uv_tile
		var v1 := (dist + slen) * uv_tile
		var u00 := Vector2(v0, 0.0) if swap_uv else Vector2(0.0, v0)
		var u10 := Vector2(v0, 1.0) if swap_uv else Vector2(1.0, v0)
		var u11 := Vector2(v1, 1.0) if swap_uv else Vector2(1.0, v1)
		var u01 := Vector2(v1, 0.0) if swap_uv else Vector2(0.0, v1)
		_push_up_tri_uv(st, p0, p1, p2, u00, u10, u11)
		_push_up_tri_uv(st, p0, p2, p3, u00, u11, u01)
		dist += slen


func _to_float_array(raw_ys: Array, pts: PackedVector2Array, _y_off: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(pts.size())
	if raw_ys.size() == pts.size():
		for i in range(pts.size()):
			out[i] = float(raw_ys[i])
	else:
		for i in range(pts.size()):
			out[i] = sample_terrain_y(pts[i].x, pts[i].y)
	return out


func _append_building(
	st: SurfaceTool, pts: PackedVector2Array, base_y: float, height: float
) -> void:
	var cw_pts := _ensure_cw_xz(pts)
	var n := cw_pts.size()
	var uv_w := 14.0
	var uv_h := 12.0
	var foot_y := base_y - 4.0  # Foundation skirt prevents floating on hillside slopes
	var top_y := base_y + height
	var full_h := top_y - foot_y
	# Walls guaranteed outward-facing
	for i in range(n):
		var a := cw_pts[i]
		var b := cw_pts[(i + 1) % n]
		var seg_len := a.distance_to(b)
		if seg_len < 0.4:
			continue
		var v0 := Vector3(a.x, foot_y, a.y)
		var v1 := Vector3(b.x, foot_y, b.y)
		var v2 := Vector3(b.x, top_y, b.y)
		var v3 := Vector3(a.x, top_y, a.y)
		var u_rep := maxf(1.0, seg_len / uv_w)
		var v_rep := maxf(1.0, full_h / uv_h)
		_push_wall_quad(st, v0, v1, v2, v3, u_rep, v_rep)
	# Flat roof cap
	var tris := Geometry2D.triangulate_polygon(cw_pts)
	for t in range(0, tris.size(), 3):
		var p0 := cw_pts[tris[t]]
		var p1 := cw_pts[tris[t + 1]]
		var p2 := cw_pts[tris[t + 2]]
		_push_up_tri(
			st,
			Vector3(p0.x, top_y, p0.y),
			Vector3(p1.x, top_y, p1.y),
			Vector3(p2.x, top_y, p2.y),
			0.02
		)


func _ensure_cw_xz(pts: PackedVector2Array) -> PackedVector2Array:
	# For XZ mapped to Vector2(x, z), outward wall normal for edge a->b points right of (b-a) when area < 0.
	var area := 0.0
	var n := pts.size()
	for i in range(n):
		var p1 := pts[i]
		var p2 := pts[(i + 1) % n]
		area += p1.x * p2.y - p2.x * p1.y
	if area > 0.0:
		var rev := pts.duplicate()
		rev.reverse()
		return rev
	return pts


func _triangulate_poly_mesh(
	pts: PackedVector2Array, y: float, uv_scale: float, mat: Material
) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := Geometry2D.triangulate_polygon(pts)
	for t in range(0, tris.size(), 3):
		var p0 := pts[tris[t]]
		var p1 := pts[tris[t + 1]]
		var p2 := pts[tris[t + 2]]
		_push_up_tri(
			st, Vector3(p0.x, y, p0.y), Vector3(p1.x, y, p1.y), Vector3(p2.x, y, p2.y), uv_scale
		)
	st.generate_normals()
	var m := st.commit()
	m.surface_set_material(0, mat)
	return m


func _push_up_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, uv_scale: float) -> void:
	_push_up_tri_uv(
		st,
		a,
		b,
		c,
		Vector2(a.x * uv_scale, a.z * uv_scale),
		Vector2(b.x * uv_scale, b.z * uv_scale),
		Vector2(c.x * uv_scale, c.z * uv_scale),
	)


func _push_up_tri_uv(
	st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2
) -> void:
	# Godot front-face winding is clockwise; ensure +Y upward normal.
	var n := (c - a).cross(b - a)
	if n.y >= 0.0:
		st.set_uv(ua)
		st.add_vertex(a)
		st.set_uv(ub)
		st.add_vertex(b)
		st.set_uv(uc)
		st.add_vertex(c)
	else:
		st.set_uv(ua)
		st.add_vertex(a)
		st.set_uv(uc)
		st.add_vertex(c)
		st.set_uv(ub)
		st.add_vertex(b)


func _push_quad_outward(
	st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3
) -> void:
	# For _ensure_cw_xz (area < 0), (v0, v2, v1) is clockwise front-face pointing outward in Godot.
	st.set_uv(Vector2(0, 0))
	st.add_vertex(v0)
	st.set_uv(Vector2(1, 1))
	st.add_vertex(v2)
	st.set_uv(Vector2(1, 0))
	st.add_vertex(v1)
	st.set_uv(Vector2(0, 0))
	st.add_vertex(v0)
	st.set_uv(Vector2(0, 1))
	st.add_vertex(v3)
	st.set_uv(Vector2(1, 1))
	st.add_vertex(v2)


func _push_wall_quad(
	st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3, u_rep: float, v_rep: float
) -> void:
	# For _ensure_cw_xz (area < 0), (v0, v2, v1) is clockwise front-face pointing outward in Godot.
	st.set_uv(Vector2(0.0, v_rep))
	st.add_vertex(v0)
	st.set_uv(Vector2(u_rep, 0.0))
	st.add_vertex(v2)
	st.set_uv(Vector2(u_rep, v_rep))
	st.add_vertex(v1)
	st.set_uv(Vector2(0.0, v_rep))
	st.add_vertex(v0)
	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(v3)
	st.set_uv(Vector2(u_rep, 0.0))
	st.add_vertex(v2)


func _to_vec2_array(raw_pts: Array) -> PackedVector2Array:
	var arr := PackedVector2Array()
	arr.resize(raw_pts.size())
	for i in range(raw_pts.size()):
		var pt: Array = raw_pts[i]
		arr[i] = Vector2(float(pt[0]), float(pt[1]))
	return arr


func _read_json(res_path: String) -> Dictionary:
	if not FileAccess.file_exists(res_path):
		push_warning("Missing Xiamen data file: %s" % res_path)
		return {}
	var txt := FileAccess.get_file_as_string(res_path)
	var parsed = JSON.parse_string(txt)
	if parsed is Dictionary:
		return parsed
	return {}
