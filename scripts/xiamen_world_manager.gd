class_name XiamenWorldManager
extends Node3D

const MANIFEST_PATH: String = "res://resources/xiamen/xiamen_manifest.json"
const OVERVIEW_PATH: String = "res://resources/xiamen/xiamen_overview.json"
const HEIGHTMAP_BIN_PATH: String = "res://resources/xiamen/xiamen_heightmap.bin"
const HEIGHTMAP_META_PATH: String = "res://resources/xiamen/xiamen_heightmap.json"
const TERRAIN_BIN_PATH: String = "res://resources/xiamen/xiamen_terrain_mesh.bin"
const OCEAN_MASK_PATH: String = "res://resources/xiamen/xiamen_ocean_mask.png"
const ENV_TEX_DIR: String = "res://assets/textures/env"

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
var _tree_trunk_mesh: CylinderMesh
var _tree_crown_mesh: SphereMesh
var _chunk_root: Node3D
var _home_spawn: Transform3D = Transform3D.IDENTITY
var _island_poly: PackedVector2Array = PackedVector2Array()
var _major_roads: Array = []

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


func build_world() -> void:
	_init_materials()
	_load_heightmap()
	_load_metadata()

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
	var fx := clampf((x - _hm_min_x) / maxf(_hm_max_x - _hm_min_x, 1.0) * float(_hm_w - 1), 0.0, float(_hm_w) - 1.001)
	var fz := clampf((z - _hm_min_z) / maxf(_hm_max_z - _hm_min_z, 1.0) * float(_hm_h - 1), 0.0, float(_hm_h) - 1.001)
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
	_materials["grass_island"] = _make_tiled_mat(
		"ground_grass_coastal.png", Color(0.95, 1.0, 0.92), 0.94, 0.0, Vector3(0.035, 0.035, 0.035), true, true
	)
	_materials["grass_hill"] = _make_tiled_mat(
		"ground_grass_hill.png", Color(0.90, 0.98, 0.84), 0.95, 0.0, Vector3(0.02, 0.02, 0.02), true, true
	)
	_materials["grass_park"] = _make_tiled_mat(
		"ground_grass_park.png", Color(0.94, 1.0, 0.88), 0.92, 0.0, Vector3(0.04, 0.04, 0.04), true, true
	)
	_materials["sand"] = _make_tiled_mat(
		"ground_sand.png", Color(1.0, 0.96, 0.88), 0.92, 0.0, Vector3(0.04, 0.04, 0.04), true, true
	)
	_materials["bridge"] = _make_tiled_mat(
		"bridge_concrete.png", Color(0.96, 0.96, 0.95), 0.82, 0.04, Vector3(0.08, 0.08, 0.08), true, true
	)
	_materials["lake"] = StandardMaterial3D.new()
	var lake_mat: StandardMaterial3D = _materials["lake"]
	lake_mat.albedo_color = Color(0.10, 0.50, 0.66, 1.0)
	lake_mat.roughness = 0.14
	lake_mat.metallic = 0.12

	_materials["twin_tower"] = _make_tiled_mat(
		"facade_modern_04.png", Color(0.86, 0.95, 1.0), 0.18, 0.72, Vector3(0.03, 0.03, 0.03), true, true
	)
	_materials["white_steel"] = StandardMaterial3D.new()
	var ws: StandardMaterial3D = _materials["white_steel"]
	ws.albedo_color = Color(0.92, 0.95, 0.98, 1.0)
	ws.roughness = 0.32
	ws.metallic = 0.55

	_materials["fort_stone"] = _make_tiled_mat(
		"facade_brick_stone.png", Color(0.95, 0.92, 0.86), 0.88, 0.05, Vector3(0.08, 0.08, 0.08), true, true
	)
	_materials["tree_bark"] = _make_tiled_mat("veg_bark.png", Color.WHITE, 0.92, 0.0)
	_materials["tree_leaf"] = StandardMaterial3D.new()
	var tl: StandardMaterial3D = _materials["tree_leaf"]
	tl.albedo_color = Color(0.19, 0.48, 0.24, 1.0)
	tl.roughness = 0.88

	# Shared road materials (Asphalt 8 tileables, matte specular to avoid grazing-angle shimmer)
	_road_mats["express"] = _make_tiled_mat("road_asphalt_express.png", Color(0.92, 0.94, 0.98), 0.88, 0.02)
	_road_mats["coastal"] = _make_tiled_mat("road_asphalt_coastal.png", Color(0.95, 0.96, 0.98), 0.90, 0.02)
	_road_mats["basic"] = _make_tiled_mat("road_asphalt_basic.png", Color(0.94, 0.94, 0.96), 0.91, 0.02)
	_road_mats["runway"] = _make_tiled_mat("road_concrete.png", Color(0.84, 0.86, 0.88), 0.88, 0.02)
	for rm_var in _road_mats.values():
		var rm := rm_var as StandardMaterial3D
		if rm != null:
			rm.metallic_specular = 0.28

	# Shared building facade materials mapped to real-meter UVs
	_bldg_mats["modern_glass"] = _make_tiled_mat("facade_modern_02.png", Color(0.92, 0.96, 1.0), 0.22, 0.62)
	_bldg_mats["modern_light"] = _make_tiled_mat("facade_modern_01.png", Color(0.98, 0.97, 0.94), 0.56, 0.16)
	_bldg_mats["brick_warm"] = _make_tiled_mat("facade_brick_warm.png", Color(0.98, 0.92, 0.88), 0.82, 0.04)
	_bldg_mats["concrete_port"] = _make_tiled_mat("concrete_port.png", Color(0.92, 0.93, 0.92), 0.86, 0.08)
	_bldg_mats["hangar"] = _make_tiled_mat("airport_hangar_wall.png", Color(0.94, 0.95, 0.92), 0.64, 0.32)
	_bldg_mats["coastal_stucco"] = _make_tiled_mat("facade_wall_coastal.png", Color(1.0, 0.97, 0.92), 0.80, 0.04)

	# Reusable lightweight tree meshes for MultiMeshInstance3D
	_tree_trunk_mesh = CylinderMesh.new()
	_tree_trunk_mesh.top_radius = 0.28
	_tree_trunk_mesh.bottom_radius = 0.42
	_tree_trunk_mesh.height = 4.5
	_tree_trunk_mesh.radial_segments = 6
	_tree_trunk_mesh.material = _materials["tree_bark"]

	_tree_crown_mesh = SphereMesh.new()
	_tree_crown_mesh.radius = 2.9
	_tree_crown_mesh.height = 4.6
	_tree_crown_mesh.radial_segments = 8
	_tree_crown_mesh.rings = 4
	_tree_crown_mesh.material = _materials["tree_leaf"]


func _build_ocean() -> void:
	var sea := MeshInstance3D.new()
	sea.name = "XiamenOcean"
	var pm := PlaneMesh.new()
	pm.size = Vector2(18000.0, 18000.0)
	pm.subdivide_width = 16
	pm.subdivide_depth = 16
	sea.mesh = pm
	var shader := load("res://shaders/xiamen_ocean.gdshader") as Shader
	var sm := ShaderMaterial.new()
	sm.shader = shader
	# Mask ocean inside dry Xiamen Island interior so deep urban underpasses (e.g. Qianpu Tunnel) stay dry.
	var mask_tex := _load_ocean_mask_texture()
	if mask_tex != null:
		sm.set_shader_parameter("use_ocean_mask", true)
		sm.set_shader_parameter("ocean_mask", mask_tex)
		sm.set_shader_parameter("mask_bounds", Vector4(_hm_min_x, _hm_min_z, _hm_max_x, _hm_max_z))
	sea.material_override = sm
	sea.position = Vector3(300.0, SEA_Y, 0.0)
	sea.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(sea)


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
	var mesh := _load_terrain_mesh()
	if mesh == null:
		push_warning("Missing Xiamen DEM terrain mesh binary; island terrain not built.")
		return

	var terrain_shader := load("res://shaders/xiamen_terrain.gdshader") as Shader
	var tmat := ShaderMaterial.new()
	tmat.shader = terrain_shader
	tmat.set_shader_parameter("tex_coastal", _load_tex("ground_grass_coastal.png"))
	tmat.set_shader_parameter("tex_hill", _load_tex("ground_grass_hill.png"))
	tmat.set_shader_parameter("tex_park", _load_tex("ground_grass_park.png"))
	tmat.set_shader_parameter("tex_sand", _load_tex("ground_sand.png"))
	mesh.surface_set_material(0, tmat)

	var mi := MeshInstance3D.new()
	mi.name = "XiamenIslandTerrain"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

	# Exact drivable terrain collider carved identically around tunnel mouths & Qianpu underpass trench.
	var body := StaticBody3D.new()
	body.name = "IslandGroundCollider"
	body.set_meta("surface_type", "terrain")
	body.set_meta("world_manager_ref", weakref(self))
	var col := CollisionShape3D.new()
	col.shape = mesh.create_trimesh_shape()
	body.add_child(col)
	add_child(body)


func _load_terrain_mesh() -> ArrayMesh:
	if not FileAccess.file_exists(TERRAIN_BIN_PATH):
		return null
	var f := FileAccess.open(TERRAIN_BIN_PATH, FileAccess.READ)
	if f == null:
		return null
	var magic := f.get_buffer(4).get_string_from_ascii()
	if magic != "XMTR":
		f.close()
		return null
	var _ver := f.get_32()
	var num_verts := int(f.get_32())
	var num_indices := int(f.get_32())
	if num_verts <= 0 or num_indices <= 0:
		f.close()
		return null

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
		var gx := clampi(int((vx - _hm_min_x) / span_x * float(SURF_GRID_W - 1)), 0, SURF_GRID_W - 1)
		var gz := clampi(int((vz - _hm_min_z) / span_z * float(SURF_GRID_H - 1)), 0, SURF_GRID_H - 1)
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
			_surf_grid[gi] = Color(g_sum_r[gi] * inv, g_sum_g[gi] * inv, g_sum_b[gi] * inv, g_sum_a[gi] * inv)
		else:
			_surf_grid[gi] = Color(1.0, 0.0, 0.0, 0.0)

	var indices := idx_b.to_int32_array()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


func _build_land_features() -> void:
	# Parks & beaches are now splatted directly onto XiamenIslandTerrain (zero Z-fighting, 1 draw call).
	# Keep inner lakes (Yundang Lake etc.) as flat water sheets at LAKE_Y.
	var lake_polys: Array = overview.get("lakes", [])
	_lake_polys_cache.clear()
	for item_var in lake_polys:
		var pts := _to_vec2_array((item_var as Dictionary).get("pts", []))
		if pts.size() >= 3:
			_lake_polys_cache.append(pts)
	_add_merged_flat_polys("LakesOverview", lake_polys, LAKE_Y + 0.06, 0.002, 0.02, _materials["lake"])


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
	var gx := clampi(int((world_pos.x - _hm_min_x) / maxf(_hm_max_x - _hm_min_x, 1.0) * float(SURF_GRID_W - 1)), 0, SURF_GRID_W - 1)
	var gz := clampi(int((world_pos.z - _hm_min_z) / maxf(_hm_max_z - _hm_min_z, 1.0) * float(SURF_GRID_H - 1)), 0, SURF_GRID_H - 1)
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
		var py := y_off + float(poly_idx) * y_step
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


func _build_iconic_landmarks() -> void:
	var root := Node3D.new()
	root.name = "IconicLandmarks"
	add_child(root)

	# 1. Xiamen Twin Towers (Shimao Straits Tower) beside Xiamen Harbor road
	var twin_y := sample_terrain_y(-2065.0, 2365.0) - 2.0
	var twin_base := Node3D.new()
	twin_base.name = "ShimaoTwinTowers"
	twin_base.position = Vector3(-2065.0, twin_y, 2365.0)
	twin_base.rotation.y = deg_to_rad(32.0)
	for side in [-1.0, 1.0]:
		var tower := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(26.0, 148.0, 44.0)
		bm.material = _materials["twin_tower"]
		tower.mesh = bm
		tower.position = Vector3(side * 28.0, 74.0, 0.0)
		twin_base.add_child(tower)
	var podium := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(92.0, 16.0, 56.0)
	pm.material = _materials["bridge"]
	podium.mesh = pm
	podium.position = Vector3(0.0, 8.0, 0.0)
	twin_base.add_child(podium)
	root.add_child(twin_base)

	# 2. Hulishan Fort stone bastion grounded on real coastal bluff
	var fort_y := sample_terrain_y(-920.0, 3420.0)
	var fort := MeshInstance3D.new()
	fort.name = "HulishanFort"
	var fm := CylinderMesh.new()
	fm.top_radius = 38.0
	fm.bottom_radius = 46.0
	fm.height = 18.0
	fm.radial_segments = 10
	fm.material = _materials["fort_stone"]
	fort.mesh = fm
	fort.position = Vector3(-920.0, fort_y + 4.5, 3420.0)
	root.add_child(fort)

	# 3. Wuyuan Bay iconic white steel arch bridge silhouette
	var arch := MeshInstance3D.new()
	arch.name = "WuyuanBayArch"
	var tm := TorusMesh.new()
	tm.inner_radius = 74.0
	tm.outer_radius = 81.0
	tm.rings = 24
	tm.ring_segments = 8
	tm.material = _materials["white_steel"]
	arch.mesh = tm
	arch.position = Vector3(2460.0, -6.0, -2520.0)
	arch.rotation_degrees = Vector3(90.0, 38.0, 0.0)
	arch.scale = Vector3(1.0, 0.45, 0.58)
	root.add_child(arch)

	# 4. Gaoqi Airport terminal canopy grounded on real tarmac elevation
	var term_y := sample_terrain_y(220.0, -2740.0)
	var term := MeshInstance3D.new()
	term.name = "GaoqiTerminal"
	var tbm := BoxMesh.new()
	tbm.size = Vector3(210.0, 18.0, 48.0)
	tbm.material = _materials["white_steel"]
	term.mesh = tbm
	term.position = Vector3(220.0, term_y + 8.0, -2740.0)
	term.rotation_degrees = Vector3(0.0, 35.0, 0.0)
	root.add_child(term)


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
		if excluded_way_ids.has(rid) or excluded_way_ids.has(int(rid / 10)) or excluded_way_ids.has(int(rid / 100)):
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
						pier_xforms.append(Transform3D(Basis.from_scale(Vector3(1.0, h_p, 1.0)), Vector3(p2.x, ground_py + h_p * 0.5, p2.y)))
		elif mat_key == "runway":
			# Airport runways/taxiways/aprons must have concrete colliders (avoid terrain grass penalty).
			_append_road_ribbon(runway_col_st, pts, ys, width, y_base, 0.08)
			runway_tri_count += (pts.size() - 1) * 2
		elif rclass in ["motorway", "trunk", "primary", "secondary", "tertiary", "motorway_link", "trunk_link", "primary_link", "secondary_link"]:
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

	# 2. Merged buildings grouped by facade material style (grounded onto DEM slopes)
	var buildings: Array = data.get("buildings", [])
	var bldg_sts: Dictionary = {}
	for b_var in buildings:
		var b: Dictionary = b_var
		var style := str(b.get("style", "modern_light"))
		if not _bldg_mats.has(style):
			style = "modern_light"
		var pts := _to_vec2_array(b.get("pts", []))
		if pts.size() < 3:
			continue
		var h := float(b.get("height", 14.0))
		var base_y := float(b.get("base_y", sample_terrain_y(float(b.get("cx", pts[0].x)), float(b.get("cz", pts[0].y)))))
		if not bldg_sts.has(style):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			bldg_sts[style] = st
		_append_building(bldg_sts[style] as SurfaceTool, pts, base_y, h)

	for style in bldg_sts.keys():
		var bst: SurfaceTool = bldg_sts[style]
		bst.generate_normals()
		var bmesh := bst.commit()
		bmesh.surface_set_material(0, _bldg_mats[style])
		var bmi := MeshInstance3D.new()
		bmi.mesh = bmesh
		bmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		chunk_node.add_child(bmi)

	# 3. Instanced coastal trees along parks/forests inside this chunk (single MultiMesh pair!)
	var tree_transforms := _scatter_chunk_trees(data.get("land", []), key)
	if not tree_transforms.is_empty():
		var mm_trunk := MultiMesh.new()
		mm_trunk.transform_format = MultiMesh.TRANSFORM_3D
		mm_trunk.mesh = _tree_trunk_mesh
		mm_trunk.instance_count = tree_transforms.size()

		var mm_crown := MultiMesh.new()
		mm_crown.transform_format = MultiMesh.TRANSFORM_3D
		mm_crown.mesh = _tree_crown_mesh
		mm_crown.instance_count = tree_transforms.size()

		for i in range(tree_transforms.size()):
			var base_t: Transform3D = tree_transforms[i]
			var s := base_t.basis.get_scale().x
			mm_trunk.set_instance_transform(
				i, Transform3D(base_t.basis, base_t.origin + Vector3(0.0, 2.25 * s, 0.0))
			)
			mm_crown.set_instance_transform(
				i, Transform3D(base_t.basis, base_t.origin + Vector3(0.0, 5.2 * s, 0.0))
			)

		var mmi_trunk := MultiMeshInstance3D.new()
		mmi_trunk.multimesh = mm_trunk
		mmi_trunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(mmi_trunk)

		var mmi_crown := MultiMeshInstance3D.new()
		mmi_crown.multimesh = mm_crown
		mmi_crown.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(mmi_crown)

	_chunk_root.add_child(chunk_node)
	loaded_chunks[key] = chunk_node


func _scatter_chunk_trees(land_items: Array, key: Vector2i) -> Array[Transform3D]:
	var result: Array[Transform3D] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(Vector2i(key.x + 101, key.y + 307))
	var max_trees := 64
	for item_var in land_items:
		var item: Dictionary = item_var
		var kind := str(item.get("kind", ""))
		if kind != "park" and kind != "forest":
			continue
		var pts := _to_vec2_array(item.get("pts", []))
		if pts.size() < 3:
			continue
		var bb := Rect2(pts[0], Vector2.ZERO)
		for p in pts:
			bb = bb.expand(p)
		var count := clampi(int(float(item.get("area", 2000.0)) / 950.0), 2, 18)
		for _i in range(count):
			if result.size() >= max_trees:
				return result
			var tx := rng.randf_range(bb.position.x, bb.end.x)
			var tz := rng.randf_range(bb.position.y, bb.end.y)
			if Geometry2D.is_point_in_polygon(Vector2(tx, tz), pts):
				var ty := sample_terrain_y(tx, tz) - 0.35
				var sc := rng.randf_range(0.85, 1.45)
				var b := Basis.from_scale(Vector3(sc, sc, sc))
				result.append(Transform3D(b, Vector3(tx, ty, tz)))
	return result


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


func _append_building(st: SurfaceTool, pts: PackedVector2Array, base_y: float, height: float) -> void:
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


func _triangulate_poly_mesh(pts: PackedVector2Array, y: float, uv_scale: float, mat: Material) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tris := Geometry2D.triangulate_polygon(pts)
	for t in range(0, tris.size(), 3):
		var p0 := pts[tris[t]]
		var p1 := pts[tris[t + 1]]
		var p2 := pts[tris[t + 2]]
		_push_up_tri(st, Vector3(p0.x, y, p0.y), Vector3(p1.x, y, p1.y), Vector3(p2.x, y, p2.y), uv_scale)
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
		st.set_uv(ua); st.add_vertex(a)
		st.set_uv(ub); st.add_vertex(b)
		st.set_uv(uc); st.add_vertex(c)
	else:
		st.set_uv(ua); st.add_vertex(a)
		st.set_uv(uc); st.add_vertex(c)
		st.set_uv(ub); st.add_vertex(b)


func _push_quad_outward(st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3) -> void:
	# For _ensure_cw_xz (area < 0), (v0, v2, v1) is clockwise front-face pointing outward in Godot.
	st.set_uv(Vector2(0, 0)); st.add_vertex(v0)
	st.set_uv(Vector2(1, 1)); st.add_vertex(v2)
	st.set_uv(Vector2(1, 0)); st.add_vertex(v1)
	st.set_uv(Vector2(0, 0)); st.add_vertex(v0)
	st.set_uv(Vector2(0, 1)); st.add_vertex(v3)
	st.set_uv(Vector2(1, 1)); st.add_vertex(v2)


func _push_wall_quad(
	st: SurfaceTool, v0: Vector3, v1: Vector3, v2: Vector3, v3: Vector3, u_rep: float, v_rep: float
) -> void:
	# For _ensure_cw_xz (area < 0), (v0, v2, v1) is clockwise front-face pointing outward in Godot.
	st.set_uv(Vector2(0.0, v_rep)); st.add_vertex(v0)
	st.set_uv(Vector2(u_rep, 0.0)); st.add_vertex(v2)
	st.set_uv(Vector2(u_rep, v_rep)); st.add_vertex(v1)
	st.set_uv(Vector2(0.0, v_rep)); st.add_vertex(v0)
	st.set_uv(Vector2(0.0, 0.0)); st.add_vertex(v3)
	st.set_uv(Vector2(u_rep, 0.0)); st.add_vertex(v2)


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
