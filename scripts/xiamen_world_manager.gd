class_name XiamenWorldManager
extends Node3D

const FacadeBays = preload("res://scripts/xiamen_facade_bays.gd")
const FACADE_SHADER = preload("res://shaders/xiamen_facade.gdshader")
const StageScenery = preload("res://scripts/stage_scenery.gd")
const Roadside = preload("res://scripts/longhu_grove.gd")
const TunnelBatch := preload("res://scripts/xiamen_tunnel_mesh.gd")
const RadarCell := preload("res://scripts/xiamen_radar_cell.gd")
const MapStream := preload("res://scripts/xiamen_stream.gd")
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

const TWIN_TOWER_A: Vector2 = Vector2(-4328.6, 5893.6)
const TWIN_TOWER_B: Vector2 = Vector2(-4224.6, 6004.0)
const GAOQI_TERM_POS: Vector2 = Vector2(440.0, -5480.0)
const GAOQI_TERM_YAW_DEG: float = 35.0

const LANDMARK_RANGE := 150.0  # World metres from a verified road centre.
const CHUNK_SIZE: float = 500.0
const LOAD_RADIUS: int = 2  # 5x5 active streaming window (~2.5 km)
const UNLOAD_RADIUS: int = 3
const MAX_CHUNKS_PER_FRAME: int = 2
# Soft deadline. A road/collider pair or a single mesh commit is indivisible.
const WEB_STREAM_USEC := 2400
const WEB_SCATTER_RESERVE_USEC := 750

const SEA_Y: float = -1.6
const LAKE_Y: float = 0.15
const LAKE_SURFACE := LAKE_Y + 0.06
const LAKE_LAYER_STEP := 0.002
const ISLAND_TOP_Y: float = 0.0

var overview: Dictionary = {}
var manifest: Dictionary = {}
var _stream: MapStream
var chunk_index: Dictionary = {}  # Vector2i -> Dictionary metadata
# Only the nearby drivable streets are needed by the rotating radar.
var radar_streets: Dictionary[Vector2i, RadarCell] = {}
var loaded_chunks: Dictionary = {}  # Vector2i -> Node3D
var pending_queue: Array[Vector2i] = []
var landmarks: Array[Dictionary] = []
var excluded_way_ids: Dictionary = {}  # int -> true (consumed by HuandaoTrackBuilder)

var _last_center_chunk: Vector2i = Vector2i(99999, 99999)
var _last_ahead_chunk := Vector2i(99999, 99999)
var _building_batches: Array[BuildingBatch] = []
var _materials: Dictionary = {}
var _road_mats: Dictionary = {}
var _bldg_mats: Dictionary = {}
var _bays := FacadeBays.new()
var _bldg_shader: Shader
var _ocean_mat: ShaderMaterial
var hill_materials: Array[ShaderMaterial] = []
var terrain_material: ShaderMaterial
var _twin_towers_root: Node3D
var _is_night_mode: bool = false
var _chunk_root: Node3D
var _home_spawn: Transform3D = Transform3D.IDENTITY
var _island_poly: PackedVector2Array = PackedVector2Array()
var _landmark_spawns: Dictionary = {}
var _track_builder: HuandaoTrackBuilder
var _bridge_ranges: Dictionary[Vector2i, Vector2i] = {}
var _bridge_cell_size := 64.0
var stage_scenery: StageScenery
var _scatter: XiamenScatterManager
var _sky_atmo: XiamenSkyAtmosphere
var _underpass_ramps: Array[Dictionary] = []  # {a: Vector2, b: Vector2}
var _skipped_buildings_count: int = 0

# Real-world 1:1 DEM heightmap (bilinear lookup for grounding buildings, roads, trees, landmarks)
var _hm_w: int = 0
var _hm_h: int = 0
var _hm_min_x: float = -7600.0
var _hm_max_x: float = 8600.0
var _hm_min_z: float = -9000.0
var _hm_max_z: float = 8800.0
var _hm_data: PackedFloat32Array = PackedFloat32Array()

# Cached terrain RGBA surface-weight lookup grid matching xiamen_terrain.gdshader
const SURF_GRID_W: int = 180
const SURF_GRID_H: int = 198
var _surf_grid: PackedColorArray = PackedColorArray()
var _lake_polys_cache: Array[PackedVector2Array] = []


func set_track_builder(track: HuandaoTrackBuilder) -> void:
	_track_builder = track
	if track and track.has_drive_area:
		track.city_cells = radar_streets
	_cache_underpass_ramps()
	_cache_bridge_ranges()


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

	if _track_builder != null and _track_builder.is_stage_track:
		stage_scenery = StageScenery.new(self, _track_builder)

	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)

	_build_ocean()
	_build_island_shell()
	_build_land_features()
	_build_iconic_landmarks()
	_compute_home_spawn()
	_cache_landmark_spawns()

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


## Frame-sliced async version of build_world() so the loading progress UI animates smoothly at 60 FPS.
func build_world_async(on_progress: Callable = Callable(), start_pos := Vector3.INF) -> bool:
	_stream = MapStream.new()
	add_child(_stream)
	_init_materials()
	_load_heightmap()
	_load_metadata()
	_cache_underpass_ramps()

	if _track_builder != null and _track_builder.is_stage_track:
		stage_scenery = StageScenery.new(self, _track_builder)

	_chunk_root = Node3D.new()
	_chunk_root.name = "Chunks"
	add_child(_chunk_root)

	if on_progress.is_valid():
		on_progress.call(0.08, "正在构建厦门海面与海岸地形…")
	await get_tree().process_frame
	if not is_inside_tree():
		return false

	_build_ocean()
	await get_tree().process_frame
	if not is_inside_tree():
		return false
	await _build_island_shell(true)
	if not is_inside_tree():
		return false
	if on_progress.is_valid():
		on_progress.call(0.22, "正在生成岛屿地貌与山体特征…")
	await get_tree().process_frame
	if not is_inside_tree():
		return false

	_build_land_features()
	if on_progress.is_valid():
		on_progress.call(0.32, "正在装配双子塔与演武大桥地标…")
	await get_tree().process_frame
	if not is_inside_tree():
		return false

	_build_iconic_landmarks()
	_compute_home_spawn()
	_cache_landmark_spawns()
	if on_progress.is_valid():
		on_progress.call(0.42, "正在加载起点周边街区…")
	await get_tree().process_frame
	if not is_inside_tree():
		return false

	# Populate immediate spawn neighborhood one chunk per frame so UI stays responsive.
	if not start_pos.is_finite():
		start_pos = _home_spawn.origin
		if _track_builder != null and not _track_builder.samples.is_empty():
			start_pos = _track_builder.get_start_transform().origin
	var start_key := _pos_to_chunk(start_pos)
	_last_center_chunk = start_key
	var immediate_chunks: Array[Vector2i] = []
	for dz in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
		for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			var k := Vector2i(start_key.x + dx, start_key.y + dz)
			if chunk_index.has(k) and abs(dx) <= 1 and abs(dz) <= 1:
				immediate_chunks.append(k)
			elif chunk_index.has(k):
				pending_queue.append(k)
	_sort_pending_queue(start_key)

	if not await _stream.prepare(immediate_chunks, chunk_index):
		return false
	# Start the outer ring before shader warm-up occupies the Web main thread.
	for cell in pending_queue:
		_stream.available(chunk_index[cell])
	var c_total := maxi(immediate_chunks.size(), 1)
	for i in range(immediate_chunks.size()):
		if not is_inside_tree():
			return false
		_instantiate_chunk(immediate_chunks[i])
		if on_progress.is_valid():
			on_progress.call(
				lerpf(0.42, 0.70, float(i + 1) / float(c_total)),
				"正在加载厦门岛首屏街区 (%d/%d)…" % [i + 1, c_total]
			)
		await get_tree().process_frame

	if not is_inside_tree():
		return false
	if _scatter == null:
		_scatter = XiamenScatterManager.new()
		_scatter.name = "XiamenScatterManager"
		add_child(_scatter)
	if on_progress.is_valid():
		on_progress.call(0.73, "正在布置滨海植被与路侧道具…")
	await get_tree().process_frame
	if not is_inside_tree():
		return false
	await _scatter.initialize_async(
		self,
		_track_builder,
		GameState.get_scatter_quality(),
		func(p: float) -> void:
			if on_progress.is_valid():
				on_progress.call(lerpf(0.73, 0.85, p), "正在布置滨海植被与路侧道具…")
	)
	if not is_inside_tree():
		return false
	await _scatter.build_priority_regions_async(
		start_pos,
		func(p: float) -> void:
			if on_progress.is_valid():
				on_progress.call(lerpf(0.85, 0.96, p), "正在装配近景植被与山石区块…")
	)
	if not is_inside_tree():
		return false

	if _sky_atmo == null:
		_sky_atmo = XiamenSkyAtmosphere.new()
		_sky_atmo.name = "XiamenSkyAtmosphere"
		add_child(_sky_atmo)
	_sky_atmo.build_atmosphere()
	if on_progress.is_valid():
		on_progress.call(1.0, "厦门岛世界装配完成")
	await get_tree().process_frame
	return true


func prepare_destination(pos: Vector3) -> bool:
	if _stream == null:
		return true
	var center := _pos_to_chunk(pos)
	var cells: Array[Vector2i] = []
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			cells.append(center + Vector2i(dx, dz))
	return await _stream.prepare(cells, chunk_index)


func _queue_chunks(center: Vector2i) -> void:
	for dz in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
		for dx in range(-LOAD_RADIUS, LOAD_RADIUS + 1):
			var k := center + Vector2i(dx, dz)
			if chunk_index.has(k) and not loaded_chunks.has(k) and not pending_queue.has(k):
				pending_queue.append(k)


func update_streaming(player_pos: Vector3, velocity := Vector3.ZERO) -> void:
	var web := OS.has_feature("web")
	var deadline := Time.get_ticks_usec() + WEB_STREAM_USEC if web else 0
	var ck := _pos_to_chunk(player_pos)
	# Request the next strip before crossing a boundary. The real player
	# position still controls unloading, including immediately after a warp.
	var lookahead := velocity.limit_length(65.0) if web else Vector3.ZERO
	var ahead_key := _pos_to_chunk(player_pos + lookahead)
	var changed := ck != _last_center_chunk
	if changed or ahead_key != _last_ahead_chunk:
		_last_ahead_chunk = ahead_key
		if changed:
			_queue_chunks(ck)
		if ahead_key != ck:
			_queue_chunks(ahead_key)
		_sort_pending_queue(ck)
	if changed:
		_last_center_chunk = ck
		# Unload distant chunks to keep mobile RAM tightly bounded.
		var to_remove: Array[Vector2i] = []
		for k_var in loaded_chunks.keys():
			var k: Vector2i = k_var
			if maxi(absi(k.x - ck.x), absi(k.y - ck.y)) > UNLOAD_RADIUS:
				to_remove.append(k)
		for k in to_remove:
			var node: Node3D = loaded_chunks[k]
			loaded_chunks.erase(k)
			radar_streets.erase(k)
			node.queue_free()
		for i in range(_building_batches.size() - 1, -1, -1):
			if _building_batches[i].node.is_queued_for_deletion():
				_building_batches.remove_at(i)

	var chunk_deadline := deadline - WEB_SCATTER_RESERVE_USEC if web else 0
	var built := 0
	# Only a teleport can interrupt a partially built chunk. Install the new
	# road immediately and give its buildings priority over the previous batch.
	if web and chunk_index.has(ck) and not loaded_chunks.has(ck) \
			and (_stream == null or _stream.available(chunk_index[ck])):
		pending_queue.erase(ck)
		_instantiate_chunk(ck, chunk_deadline)
		built += 1
	# Visit a missing cell at most once per frame. A slow request must not
	# block building another page, or spin while the browser waits for I/O.
	var remaining := pending_queue.size()
	while built < MAX_CHUNKS_PER_FRAME and (not _building_batches.is_empty() or not pending_queue.is_empty()):
		if web and Time.get_ticks_usec() >= chunk_deadline:
			break
		if not _building_batches.is_empty():
			if not _advance_buildings(_building_batches.front(), chunk_deadline):
				break
			_building_batches.pop_front()
			built += 1
			continue
		if remaining <= 0:
			break
		remaining -= 1
		var nxt: Vector2i = pending_queue.pop_front()
		if loaded_chunks.has(nxt) or not chunk_index.has(nxt):
			continue
		if maxi(absi(nxt.x - ck.x), absi(nxt.y - ck.y)) > UNLOAD_RADIUS:
			continue
		if _stream != null and not _stream.available(chunk_index[nxt]):
			pending_queue.append(nxt)
			continue
		_instantiate_chunk(nxt, chunk_deadline)
		built += 1

	if _scatter != null:
		_scatter.update_streaming(player_pos, lookahead, deadline)


func get_home_spawn_transform() -> Transform3D:
	return _home_spawn


func get_teleport_transform(landmark_idx: int) -> Transform3D:
	return _landmark_spawns.get(landmark_idx, _home_spawn)


func can_teleport_to(landmark_idx: int) -> bool:
	return _landmark_spawns.has(landmark_idx)


func _cache_landmark_spawns() -> void:
	_landmark_spawns.clear()
	if not _track_builder or _track_builder.is_stage_track:
		return
	var deck := TriangleMesh.new()
	if _track_builder.has_drive_area:
		var surface: MeshInstance3D = _track_builder.get_node("OpenStageRoads")
		deck.create_from_faces(surface.mesh.get_faces())
	for index in landmarks.size():
		var lm := landmarks[index]
		if lm.kind == "bg_island":
			continue
		var target := Vector2(lm.x, lm.z)
		var best := LANDMARK_RANGE * LANDMARK_RANGE
		# Choose a real road pose. Stay clear of the barriers at dead ends.
		var nearest := _track_builder.get_closest_sample_index(Vector3(target.x, 0, target.y))
		var pose := _track_builder.get_sample_transform(clampi(nearest, 2, _track_builder.samples.size() - 3))
		var d2 := target.distance_squared_to(Vector2(pose.origin.x, pose.origin.z))
		if d2 <= best:
			best = d2
			_landmark_spawns[index] = pose
		if _track_builder.has_drive_area:
			for stage in _track_builder.get_map_stages():
				var line: PackedVector2Array = stage.line
				for i in range(2, line.size() - 2):
					d2 = target.distance_squared_to(line[i])
					if d2 >= best:
						continue
					var point := Vector3(line[i].x, 0, line[i].y)
					var hit := deck.intersect_segment(point + Vector3.UP * 420, point - Vector3.UP * 12)
					if hit.is_empty():
						continue
					var dir := (line[i + 1] - line[i - 1]).normalized()
					var basis := Basis.looking_at(Vector3(dir.x, 0, dir.y), Vector3.UP)
					_landmark_spawns[index] = Transform3D(basis, hit.position + Vector3.UP * 0.28)
					best = d2
		if not _landmark_spawns.has(index) and lm.has("street"):
			var st: Array = lm.street
			var street_pos := Vector3(st[0], st[1] + 0.53, st[2])
			var direction := Vector3(st[3], 0, st[4]).normalized()
			_landmark_spawns[index] = Transform3D(Basis.looking_at(direction, Vector3.UP), street_pos)
		lm["can_jump"] = can_teleport_to(index)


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
	_hm_min_x = float(meta.get("min_x", -7600.0))
	_hm_max_x = float(meta.get("max_x", 8600.0))
	_hm_min_z = float(meta.get("min_z", -9000.0))
	_hm_max_z = float(meta.get("max_z", 8800.0))
	var f := FileAccess.open(HEIGHTMAP_BIN_PATH, FileAccess.READ)
	if f != null:
		var raw := f.get_buffer(f.get_length())
		_hm_data = raw.to_float32_array()
		f.close()


func get_zone_name(pos: Vector3, heading: Vector3 = Vector3.ZERO, section: String = "") -> String:
	var forward := Vector2(heading.x, heading.z).normalized()
	var best := {"score": INF, "name": ""}
	for cell in radar_streets.values():
		cell.find_street(pos, forward, best)
	# Different stages can give the very same street two section titles.
	# Use its street name there, retaining descriptive titles on mountain roads.
	if not best.name.is_empty() and not section.contains(best.name):
		return best.name
	if not section.is_empty():
		return section

	# Unnamed streets use the nearest local place, never a guessed road across town.
	var here := Vector2(pos.x, pos.z)
	var places: Dictionary = overview.get("radar_places", {})
	var nearest := ""
	var distance_sq := 850.0 * 850.0
	for caption: String in places:
		var p: Array = places[caption]
		var d2 := here.distance_squared_to(Vector2(p[0], p[1]))
		if d2 < distance_sq:
			nearest = caption
			distance_sq = d2
	if nearest.is_empty():
		return "厦门岛"
	return nearest if distance_sq <= 220.0 * 220.0 else nearest + "附近"


func get_debug_stats() -> String:
	return "1:1 厦门岛 · 区块 %d/%d" % [loaded_chunks.size(), chunk_index.size()]


func get_overview_bounds() -> Rect2:
	var b: Dictionary = overview.get("bounds", {})
	var min_x := float(b.get("min_x", -6400.0))
	var max_x := float(b.get("max_x", 7600.0))
	var min_z := float(b.get("min_z", -7800.0))
	var max_z := float(b.get("max_z", 7800.0))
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
	for lm_var in overview.get("landmarks", []):
		landmarks.append(lm_var as Dictionary)


func _compute_home_spawn() -> void:
	if _track_builder != null:
		_home_spawn = _track_builder.get_start_transform()
		return
	var hs: Dictionary = overview.get("home_spawn", {})
	var hx := float(hs.get("x", -4558.0))
	var hz := float(hs.get("z", 5206.0))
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


func _make_city_road_mat(tint: Vector3, paint_strength: float) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://shaders/city_road.gdshader")
	sm.set_shader_parameter("aggregate", _load_tex("road_asphalt_coastal.png"))
	sm.set_shader_parameter("wear", _load_tex("road_asphalt_basic.png"))
	sm.set_shader_parameter("tint", tint)
	sm.set_shader_parameter("paint_strength", paint_strength)
	return sm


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
	_materials["parapet"] = _make_tiled_mat("fence_concrete.png", Color(0.95, 0.96, 0.98), 0.65, 0.18)
	# The bright half of the concrete atlas washes out in open sunlight.
	_materials["girder"] = _make_tiled_mat(
		"bridge_concrete.png", Color(0.60, 0.61, 0.62), 0.91, 0.0, Vector3.ONE * 0.08, true, true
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

	# Procedural markings for background city roads (zero extra textures, matched asphalt & specular).
	var lining := ShaderMaterial.new()
	lining.shader = preload("res://shaders/xiamen_tunnel.gdshader")
	lining.set_shader_parameter("concrete", _load_tex("fence_concrete.png"))
	_materials["tunnel"] = lining
	var dry := _make_city_road_mat(Vector3.ONE, 0.96)
	dry.set_shader_parameter("covered", true)
	_road_mats["tunnel"] = dry
	_road_mats["express"] = _make_city_road_mat(Vector3(0.95, 0.97, 1.02), 0.88)
	_road_mats["coastal"] = _make_city_road_mat(Vector3(1.00, 1.00, 1.00), 0.82)
	_road_mats["basic"] = _make_city_road_mat(Vector3(1.04, 1.01, 0.97), 0.76)
	_road_mats["runway"] = _make_tiled_mat("road_concrete.png", Color(0.84, 0.86, 0.88), 0.92, 0.0)
	(_road_mats["runway"] as StandardMaterial3D).metallic_specular = 0.13

	# Keep the eight window patterns in separate mipmapped layers. Only the
	# shadow policy splits the wall geometry into two draws per city chunk.
	var facade := ShaderMaterial.new()
	facade.shader = FACADE_SHADER
	_bays.configure(facade)
	facade.set_shader_parameter("plaster", _load_tex("concrete_port.png"))
	facade.set_shader_parameter("brick", _load_tex("facade_brick_warm.png"))
	facade.set_shader_parameter("stone", _load_hq_tex("facade_stone_light.png"))
	facade.set_shader_parameter("hangar", _load_tex("airport_hangar_wall.png"))
	_bldg_mats["facade"] = facade
	# Unified structural bucket (foundation, stone podium, parapet, concrete flat roof, rooftop penthouses)
	_bldg_mats["bldg_struct"] = _make_bldg_mat(
		"facade_stone_light.png", "", Color(0.96, 0.96, 0.95), 0.78, 0.78, 0.05, 0.05, true
	)
	# Minnan terracotta tile pitched roofs (only emitted in chunks with brick_warm / coastal_stucco roofs)
	_bldg_mats["bldg_roof_tile"] = _make_bldg_mat(
		"roof_terracotta_tiles.png", "", Color(1.0, 0.94, 0.90), 0.76, 0.76, 0.03, 0.03, true
	)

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
		pm.size = Vector2(26000.0, 26000.0)
		pm.subdivide_width = 16
		pm.subdivide_depth = 16
		sea.mesh = pm
		sea.position = Vector3(300.0, SEA_Y, 0.0)

	var shader := load("res://shaders/xiamen_ocean.gdshader") as Shader
	var sm := ShaderMaterial.new()
	sm.shader = shader
	sm.set_shader_parameter("ripple_noise", _load_hq_tex("forest_canopy_aerial.png"))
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

	# 2. Four outer ocean horizon skirts matching exact 26000x26000 bounds centered at (300, 0).
	var ox0 := -12700.0
	var ox1 := 13300.0
	var oz0 := -13000.0
	var oz1 := 13000.0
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


func _build_island_shell(slice_frames := false) -> void:
	var is_mobile := OS.has_feature("android") or OS.has_feature("ios")
	var terrain_shader_path := (
		"res://shaders/xiamen_terrain_mobile.gdshader"
		if is_mobile
		else "res://shaders/xiamen_terrain.gdshader"
	)
	var terrain_shader := load(terrain_shader_path) as Shader
	var tmat := ShaderMaterial.new()
	tmat.shader = terrain_shader
	terrain_material = tmat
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

	# Keep all tiles available for planting and immediate map jumps. Spread
	# trimesh creation over loading frames before any vehicle can move.
	var deadline := Time.get_ticks_usec() + 5000
	for i in range(tile_meshes.size()):
		if slice_frames and (i == 0 or Time.get_ticks_usec() >= deadline):
			await get_tree().process_frame
			if not is_inside_tree():
				return
			deadline = Time.get_ticks_usec() + 5000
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
		"LakesOverview", lake_polys, LAKE_SURFACE, LAKE_LAYER_STEP, 0.02, _materials["lake"]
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


func _nearest_stage_sample(px: float, pz: float, max_r: float) -> Vector4:
	return _track_builder.nearest_stage_sample(px, pz, max_r)


func _should_skip_building(
	pts: PackedVector2Array, cx: float, cz: float, height: float, style: String, district: String
) -> bool:
	# 1. Skip the 2 original OSM tower boxes and overlapping Emall podium box replaced by sculpted Shimao Twin Towers.
	if district == "siming_harbor":
		var c := Vector2(cx, cz)
		if height >= 85.0 and (c.distance_to(TWIN_TOWER_A) < 68.0 or c.distance_to(TWIN_TOWER_B) < 68.0):
			return true
		var twin_mid := (TWIN_TOWER_A + TWIN_TOWER_B) * 0.5
		if c.distance_to(twin_mid) < 68.0 and height <= 36.0:
			return true
	# 2. Skip hangars overlapping the upgraded Gaoqi Airport Terminal footprint.
	if style == "hangar":
		var rel := Vector2(cx, cz) - GAOQI_TERM_POS
		var ang := deg_to_rad(-GAOQI_TERM_YAW_DEG)
		var lx := rel.x * cos(ang) - rel.y * sin(ang)
		var lz := rel.x * sin(ang) + rel.y * cos(ang)
		if absf(lx) < 114.0 and absf(lz) < 36.0:
			return true
	# 3. Skip buildings clipping Qianpu Underpass ramp retaining walls (near Qianpu).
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
	if _track_builder != null and _track_builder.stage_clear_hw > 0:
		var max_r := _track_builder.stage_clear_hw + 27.0
		if _nearest_stage_sample(cx, cz, max_r).x < max_r:
			for bp in pts:
				if _track_builder.is_within_stage_corridor(bp.x, bp.y, 3.0):
					return true
			for i in range(pts.size()):
				var mid := (pts[i] + pts[(i + 1) % pts.size()]) * 0.5
				if _track_builder.is_within_stage_corridor(mid.x, mid.y, 3.0):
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

	# 1. REAL Xiamen Twin Towers (Shimao Straits Towers) flanking ROUTE_GANTRY_IDX=228 on Yanwu Bridge!
	_build_shimao_twin_towers(root)

	# 2. Hulishan Fort moved onto dry coastal bluff (-1840, 6736) with octagonal bastion & seawall skirt
	_build_hulishan_fort(root)

	# 3. Wuyuan Bay butterfly twin-rib steel arch bridge spanning bay mouth (4920, -5040)
	_build_wuyuan_bay_arch(root)

	# 4. Gaoqi Airport Minnan wave-canopy terminal + ATC tower (440, -5480)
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
	if _track_builder and _track_builder.has_drive_area:
		for part: MeshInstance3D in _twin_towers_root.find_children("*", "MeshInstance3D", true, false):
			part.layers |= Roadside.MIRROR_LAYER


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
	_is_night_mode = nf >= 0.5
	if stage_scenery != null:
		stage_scenery.material.set_shader_parameter("night", nf)

	var mist: Color = state.get("fog_color", Color(0.74, 0.87, 0.96))
	mist.a = float(state.get("fog_density", 0.00058))
	for hill in hill_materials:
		hill.set_shader_parameter("valley_mist", mist)

	var road_sheen := clampf(float(state.get("road_sheen", 0.0)), 0.0, 1.0)
	var road_wet := clampf(float(state.get("road_wetness", 0.0)), 0.0, 1.0)
	for rm_var in _road_mats.values():
		var rm := rm_var as ShaderMaterial
		if rm != null:
			rm.set_shader_parameter("sheen", road_sheen)
			rm.set_shader_parameter("rain_wetness", road_wet)

	for bm_var in _bldg_mats.values():
		var bm := bm_var as ShaderMaterial
		if bm != null:
			bm.set_shader_parameter("night_factor", nf)
	for mm_var in _materials.values():
		var mm := mm_var as ShaderMaterial
		if mm != null:
			mm.set_shader_parameter("night_factor", nf)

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
	# Grounded on dry coastal bluff (-1840, 6736) with deep seawall foundation to SEA_Y - 3.0
	var fx := -1840.0
	var fz := 6736.0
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
	# Twin tilted butterfly white steel arches spanning Wuyuan Bay mouth (4920, -5040)
	var arch_root := Node3D.new()
	arch_root.name = "WuyuanBayArch"
	arch_root.position = Vector3(4920.0, 0.0, -5040.0)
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


static func is_way_excluded(rid: int, excluded: Dictionary) -> bool:
	# Segment IDs are separate from the original OSM way ID.
	return excluded.has(rid)


class BuildingBatch:
	var node: Node3D
	var buildings: Array
	var cursor := 0
	var storefronts := SurfaceTool.new()
	var has_shops := false
	var facades := {}
	var structure := SurfaceTool.new()
	var roof := SurfaceTool.new()
	var struct_tris := 0
	var roof_tris := 0


func _instantiate_chunk(key: Vector2i, deadline := 0) -> void:
	var meta: Dictionary = chunk_index[key]
	var data := _stream.read_cell(meta) if meta.has("page") else _read_json(str(meta["file"]))
	var chunk_node := Node3D.new()
	chunk_node.name = "Chunk_%d_%d" % [key.x, key.y]

	# 1. Merged road ribbons grouped by asphalt/concrete class
	var roads: Array = data.get("roads", [])
	var radar_cell := RadarCell.new()
	var lining: TunnelBatch
	var road_sts: Dictionary = {}
	var bridge_struct_st := SurfaceTool.new()
	bridge_struct_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	bridge_struct_st.set_smooth_group(-1)
	var bridge_struct_tris := 0
	var parapets := SurfaceTool.new()
	parapets.begin(Mesh.PRIMITIVE_TRIANGLES)
	parapets.set_smooth_group(-1)
	# Capture the same upward triangles for physics as we emit the visual
	# ribbon. Avoid a second miter pass, normal generation and temporary meshes.
	var road_faces := PackedVector3Array()
	var bridge_faces := PackedVector3Array()
	var ramp_walls := PackedVector3Array()
	var runway_faces := PackedVector3Array()
	var pier_xforms: Array[Transform3D] = []
	var ramp_pier_xforms: Array[Transform3D] = []

	for r_var in roads:
		var r: Dictionary = r_var
		var rid := int(r.get("way_id", r["id"]))
		# The seamless Free Roam deck supersedes the old partial copies in city chunks.
		if _track_builder != null and _track_builder.has_drive_area and r.get("stage_network", false):
			continue
		if is_way_excluded(rid, excluded_way_ids):
			continue
		var is_stage_backdrop := bool(r.get("backdrop_for_stage", false))
		if is_stage_backdrop and (_track_builder == null or not _track_builder.is_stage_track):
			continue
		var rclass := str(r.get("class", "secondary"))
		var tunnel := bool(r.get("tunnel", false))
		var mat_key := "tunnel" if tunnel else _road_mat_key(rclass)
		var width := float(r.get("width", 14.0))
		# A common tunnel datum keeps the shared pavement flush at underground forks.
		var y_base := 0.20 if tunnel or r.has("shared_left") else _road_layer_y(rclass, rid)
		var is_bridge := bool(r.get("bridge", false))
		var preserve_y := bool(r.get("preserve_y", false))
		var pts := _to_vec2_array(r.get("pts", []))
		if pts.size() < 2:
			continue
		var ys_raw: Array = r.get("ys", [])
		var ys := _to_float_array(ys_raw, pts, y_base)
		# Remove the surface class offset at the seam with a tunnel. Even a
		# few centimetres of exposed asphalt can catch a car climbing out.
		for portal_vertex in r.get("portal_nodes", []):
			ys[int(portal_vertex)] += 0.20 - y_base
		var replaced := PackedInt32Array()
		var sub_runs: Array = []
		if is_stage_backdrop:
			# Keep only the un-raced stretches of Yanwu Bridge in Stage mode, overlapping 1 vertex
			# tucked cleanly behind the Stage start/finish barricade so the bridge stays continuous.
			var n_pts := pts.size()
			var uncov: Array[bool] = []
			uncov.resize(n_pts)
			for vi in range(n_pts):
				uncov[vi] = not _track_builder.is_within_stage_corridor(pts[vi].x, pts[vi].y, 3.5)
			var k := 0
			while k < n_pts:
				if not uncov[k]:
					k += 1
					continue
				var j := k
				while j < n_pts and uncov[j]:
					j += 1
				var s_i := maxi(0, k - 3)
				var e_i := mini(n_pts - 1, j + 2)
				if e_i - s_i >= 1:
					var sp := PackedVector2Array()
					var sy := PackedFloat32Array()
					for ii in range(s_i, e_i + 1):
						sp.append(pts[ii])
						sy.append(ys[ii] - (0.18 if not uncov[ii] else 0.0))
					sub_runs.append([sp, sy])
				k = j
			if sub_runs.is_empty():
				continue
		else:
			if _track_builder != null and _track_builder.stage_clear_hw > 0 and not preserve_y:
				# Prevent Free Roam chunk road ribbons/colliders from poking above or Z-fighting
				# with the active stage highway deck; sink overlapping vertices cleanly below deck.
				var max_clamp_r := _track_builder.stage_clear_hw + width * 0.5 + 3.5
				var overlap_cnt := 0
				var inside_deck_cnt := 0
				for vi in range(pts.size()):
					var hit := _nearest_stage_sample(pts[vi].x, pts[vi].y, max_clamp_r)
					if hit.x < hit.z + width * 0.5 + 3.5:
						overlap_cnt += 1
						if hit.x < hit.z - 0.25:
							inside_deck_cnt += 1
						var cap_y := hit.y - y_base - (0.9 if _track_builder.has_drive_area else 0.52)
						# In a race a wide, closed side street can cross a steep
						# downhill. Its lower corner must also clear the deck.
						if _track_builder.is_stage_track:
							var axis := pts[mini(vi + 1, pts.size() - 1)] - pts[maxi(vi - 1, 0)]
							var offset := axis.normalized().orthogonal() * (width * 0.5)
							for edge: Vector2 in [pts[vi] + offset, pts[vi] - offset]:
								var near := _nearest_stage_sample(edge.x, edge.y, max_clamp_r)
								if near.x < near.z + 3.5:
									cap_y = minf(cap_y, near.y - y_base - 0.52)
						if ys[vi] > cap_y:
							ys[vi] = cap_y
				# Skip chunk roads completely enclosed inside the seamless Free Roam deck (e.g. parallel
				# opposite carriageways) so sunken ribbons never poke out beside coastal bridges or beaches.
				if _track_builder.has_drive_area and inside_deck_cnt == pts.size():
					# The stage supplies the surface here, but the original way
					# still identifies the street (e.g. 白鹭洲路 on S5 and S7).
					if r.get("connected", false) and not str(r.get("name", "")).is_empty():
						radar_cell.add_road(r, pts, ys, y_base, false)
					continue
				# If a synthetic Free Roam stage-network road is fully covered by the active stage, skip duplicating it
				if bool(r.get("stage_network", false)) and overlap_cnt >= maxi(2, pts.size() - 1):
					continue
			if _track_builder != null and _track_builder.has_drive_area:
				# Blend only the joining road. Other levels keep their engineered clearance.
				for join: Vector4 in _track_builder.street_joins.get(rid, []):
					for vi in pts.size():
						var d := pts[vi].distance_to(Vector2(join.x, join.z))
						ys[vi] = lerpf(join.y - y_base - 0.04, ys[vi], smoothstep(9.0, 32.0, d))
				# The drive mesh already owns these approach spans. Use the same
				# edge height on the remaining street, even across chunk cuts.
				var apron: Array = _track_builder.street_aprons.get(r.get("segment", ""), [])
				if not apron.is_empty():
					replaced = PackedInt32Array(apron[0])
					for node: Array in apron[1]:
						ys[int(node[0])] = float(node[1]) + 0.18 - y_base
			if replaced.size() == pts.size() - 1:
				if r.get("connected", false):
					radar_cell.add_road(r, pts, ys, y_base)
				continue
			sub_runs.append([pts, ys])
		if not road_sts.has(mat_key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			road_sts[mat_key] = st
		var rst: SurfaceTool = road_sts[mat_key]
		for run_pair in sub_runs:
			var r_pts: PackedVector2Array = run_pair[0]
			var r_ys: PackedFloat32Array = run_pair[1]
			var neighbours := PackedVector2Array([Vector2.INF, Vector2.INF])
			if r.has("prev") and r_pts[0] == pts[0]:
				neighbours[0] = Vector2(r.prev[0], r.prev[1])
			if r.has("next") and r_pts[-1] == pts[-1]:
				neighbours[1] = Vector2(r.next[0], r.next[1])
			if (tunnel or r.get("connected", false)) and _track_builder and _track_builder.has_drive_area:
				radar_cell.add_road(r, r_pts, r_ys, y_base)
			var use_markings := mat_key != "runway"
			# Wide two-lane mountain roads still have only a centre divider.
			var lane_mode := 0.0
			if r.get("oneway", false) and r.has("lanes"):
				lane_mode = -1.0 - clampi(int(r.lanes), 1, 4)
			elif r.has("inner_edge"):
				# Some one-way records only carry their full carriageway width.
				lane_mode = -1.0 - clampi(roundi((width - 1.5) / 3.6), 1, 4)
			elif use_markings and int(r.get("lanes", 0)) != 2:
				lane_mode = _city_road_lane_mode(rclass, width)
			var allow_pits: bool = width >= 10.0 and not is_bridge and not rclass.ends_with("_link") and not r.get("tunnel", false)
			# One cross section for the asphalt, roadbed, barriers and collision.
			var offsets := _road_offsets(r_pts, neighbours, width * 0.5)
			_append_road_ribbon(
				rst,
				r_pts,
				r_ys,
				width,
				y_base,
				0.08 if mat_key == "runway" else 1.0,
				use_markings,
				lane_mode,
				allow_pits, offsets,
				bridge_faces if is_bridge else (runway_faces if mat_key == "runway" else road_faces),
				float(r.get("station", 0.0)), r.get("shared_left", []), replaced, r.get("inner_edge", [])
			)
			if tunnel:
				if lining == null:
					lining = TunnelBatch.new()
				lining.append(r, r_pts, r_ys, offsets, y_base)
				continue

			if use_markings:
				var structure: Array = r.get("structure", [])
				var merge: Array = r.get("merge", []) if _track_builder and _track_builder.has_drive_area else []
				bridge_struct_tris += _append_road_structure(
					bridge_struct_st, parapets, r_pts, r_ys, offsets, y_base, width,
					is_bridge, is_stage_backdrop, structure, float(r.get("fill", 2.5)), merge, ramp_walls,
					r.get("shared_left", []), r.get("depth_limits", []), replaced
				)
				# Pier sites are checked against all lower decks before streaming.
				# The clipped race backdrop has its own local sample indices.
				var distance := 0.0
				for i in r_pts.size() - 1:
					if replaced.has(i):
						continue
					if is_stage_backdrop:
						distance += r_pts[i].distance_to(r_pts[i+1])
						if distance < 42.0:
							continue
						distance = 0.0
					elif structure.is_empty() or not (int(structure[i]) & SPAN_PIER):
						continue
					var axis := r_pts[i + 1] - r_pts[i]
					var basis := Basis.looking_at(Vector3(axis.x, 0.0, axis.y))
					var mid := r_pts[i].lerp(r_pts[i + 1], 0.5)
					var sites: Array = r.get("pier_offsets", {}).get(str(i), [0.0])
					var top := (r_ys[i] + r_ys[i + 1]) * 0.5 + y_base - 0.72
					var head := Vector3(mid.x, top, mid.y)
					if _track_builder and _track_builder.is_stage_track and _track_builder.is_within_stage_corridor(mid.x, mid.y, 4.5):
						continue
					bridge_struct_tris += _append_pier_cap(bridge_struct_st, head, basis, width, sites)
					for shift in sites:
						var p := head + basis.x * float(shift)
						var bottom := minf(sample_terrain_y(p.x, p.z), SEA_Y) - 1.5
						var height := top - bottom
						if height < 0.1:
							continue
						var xf := Transform3D(basis.scaled(Vector3(1.0, height, 1.0)),
								Vector3(p.x, bottom + height * 0.5, p.z))
						if (preserve_y or width < 9.0) and absf(shift) < width * 0.5:
							ramp_pier_xforms.append(xf)
						else:
							pier_xforms.append(xf)
			if allow_pits and mat_key != "runway" and _track_builder and not _track_builder.is_stage_track:
				_place_city_potholes(chunk_node, rid, mat_key, r_pts, r_ys, width, y_base)

	# Medians own their geometry, so the opposite carriageway may stream in
	# from a different cell without duplicating a single triangle or barrier.
	for strip: Dictionary in data.get("medians", []):
		var mat_key := "tunnel" if strip.tunnel else _road_mat_key(strip["class"])
		if not road_sts.has(mat_key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			road_sts[mat_key] = st
		if lining == null:
			lining = TunnelBatch.new()
		bridge_struct_tris += _append_median(strip, road_sts[mat_key], bridge_struct_st,
				bridge_faces if strip.bridge else road_faces, lining, radar_cell)
	if lining != null:
		lining.finish(chunk_node, _materials["tunnel"], HuandaoTrackBuilder.GUARDRAIL_LAYER)

	for mat_key in road_sts.keys():
		var rst: SurfaceTool = road_sts[mat_key]
		rst.generate_normals()
		rst.index()
		var mesh := rst.commit()
		mesh.surface_set_material(0, _road_mats[mat_key])
		var rmi := MeshInstance3D.new()
		rmi.mesh = mesh
		rmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(rmi)

	for col_spec in [
		["ChunkRoadCollider", road_faces, "city_asphalt"],
		["ChunkBridgeCollider", bridge_faces, "bridge_concrete"],
		["RampGuardrails", ramp_walls, "wall"],
		["ChunkRunwayCollider", runway_faces, "runway_concrete"],
	]:
		var faces: PackedVector3Array = col_spec[1]
		if col_spec[2] == "wall" and not (_track_builder and _track_builder.has_drive_area):
			continue
		if faces.is_empty():
			continue
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(faces)
		var body := StaticBody3D.new()
		body.name = col_spec[0]
		if col_spec[2] == "wall":
			body.collision_layer |= HuandaoTrackBuilder.GUARDRAIL_LAYER
		body.set_meta("surface_type", col_spec[2])
		var collider := CollisionShape3D.new()
		collider.shape = shape
		body.add_child(collider)
		chunk_node.add_child(body)

	if bridge_struct_tris > 0:
		bridge_struct_st.generate_normals()
		bridge_struct_st.index()
		var bs_mesh := bridge_struct_st.commit()
		bs_mesh.surface_set_material(0, _materials["girder"])
		if not ramp_walls.is_empty():
			parapets.generate_normals()
			parapets.index()
			parapets.commit(bs_mesh)
			bs_mesh.surface_set_material(1, _materials["parapet"])
		var bs_mi := MeshInstance3D.new()
		bs_mi.name = "BridgeDeckGirders"
		bs_mi.mesh = bs_mesh
		bs_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(bs_mi)

	if not pier_xforms.is_empty():
		var pier_mesh := BoxMesh.new()
		# The corners stay inside the 1.7 m clearance used by the bake.
		pier_mesh.size = Vector3(2.6, 1.0, 1.8)
		pier_mesh.material = _materials["girder"]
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

	if not ramp_pier_xforms.is_empty():
		var r_pier := CylinderMesh.new()
		r_pier.top_radius = 0.95
		r_pier.bottom_radius = 1.12
		r_pier.height = 1.0
		r_pier.radial_segments = 8
		r_pier.material = _materials["girder"]
		var mm_rpier := MultiMesh.new()
		mm_rpier.transform_format = MultiMesh.TRANSFORM_3D
		mm_rpier.mesh = r_pier
		mm_rpier.instance_count = ramp_pier_xforms.size()
		for i in range(ramp_pier_xforms.size()):
			mm_rpier.set_instance_transform(i, ramp_pier_xforms[i])
		var mmi_rpier := MultiMeshInstance3D.new()
		mmi_rpier.name = "InterchangeRampPiers"
		mmi_rpier.multimesh = mm_rpier
		mmi_rpier.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		chunk_node.add_child(mmi_rpier)

	# Roads and their collision enter the tree together. Buildings can follow.
	_chunk_root.add_child(chunk_node)
	loaded_chunks[key] = chunk_node
	if not radar_cell.streets.is_empty():
		radar_streets[key] = radar_cell
	var buildings: Array = data.get("buildings", [])
	if buildings.is_empty():
		return
	var batch := BuildingBatch.new()
	batch.node = chunk_node
	batch.buildings = buildings
	if stage_scenery != null:
		batch.storefronts.begin(Mesh.PRIMITIVE_TRIANGLES)
	for surface: SurfaceTool in [batch.structure, batch.roof]:
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_smooth_group(-1)
	if not _advance_buildings(batch, deadline):
		_building_batches.push_front(batch)


func _advance_buildings(batch: BuildingBatch, deadline: int) -> bool:
	while batch.cursor < batch.buildings.size():
		if deadline and Time.get_ticks_usec() >= deadline:
			return false
		var b: Dictionary = batch.buildings[batch.cursor]
		batch.cursor += 1
		var style := str(b.get("style", "modern_light"))
		var district := str(b.get("district", ""))
		if not _bays.layers.has(style):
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
		var streetside := (
			stage_scenery != null and h > 5.4 and style not in ["hangar", "concrete_port"]
			and _nearest_stage_sample(cx, cz, 40.0).x < 40.0
		)
		if streetside and base_y < 28.0:
			if stage_scenery.storefront(batch.storefronts, _ensure_cw_xz(pts), base_y, seed_h):
				batch.has_shops = true
		var mat_key := _pick_building_facade_key(style, h, seed_h)
		var lobby_st: SurfaceTool
		if style in ["hangar", "concrete_port"]:
			# Loading bays only belong on the ground. Tall depots get office
			# windows above the doors; low sheds are a single high span.
			if h > 13.0:
				lobby_st = _facade_surface(batch.facades, style)
				mat_key = "office_fins"
		elif h >= 8.5:
			lobby_st = _facade_surface(batch.facades, "lobby")
		var added := _append_building_detailed(
			_facade_surface(batch.facades, mat_key),
			lobby_st,
			batch.structure,
			batch.roof,
			pts,
			base_y,
			h,
			style,
			mat_key,
			seed_h,
			streetside
		)
		batch.struct_tris += int(added.x)
		batch.roof_tris += int(added.y)

	# Commit each surface once, even when generation spans many frames.
	if deadline and Time.get_ticks_usec() >= deadline:
		return false
	if batch.has_shops:
		stage_scenery.commit(batch.storefronts, batch.node, "ShopFronts", 310.0)
		batch.has_shops = false
	for mat_key in batch.facades.keys():
		if deadline and Time.get_ticks_usec() >= deadline:
			return false
		var bst: SurfaceTool = batch.facades[mat_key]
		bst.generate_normals()
		bst.index()
		var bmesh := bst.commit()
		bmesh.surface_set_material(0, _bldg_mats["facade"])
		var bmi := MeshInstance3D.new()
		bmi.name = "Bldg_%s" % str(mat_key)
		bmi.mesh = bmesh
		if _track_builder and _track_builder.has_drive_area:
			bmi.layers |= Roadside.MIRROR_LAYER
		# Keep directional shadows crisp on main vertical shafts; skip small roof/industrial details
		bmi.cast_shadow = (
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			if mat_key == "shop"
			else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		)
		batch.node.add_child(bmi)
		batch.facades.erase(mat_key)

	if batch.struct_tris > 0:
		if deadline and Time.get_ticks_usec() >= deadline:
			return false
		batch.structure.generate_normals()
		batch.structure.index()
		var smesh := batch.structure.commit()
		smesh.surface_set_material(0, _bldg_mats["bldg_struct"])
		var smi := MeshInstance3D.new()
		smi.name = "Bldg_Struct"
		smi.mesh = smesh
		smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		batch.node.add_child(smi)
		batch.struct_tris = 0

	if batch.roof_tris > 0:
		if deadline and Time.get_ticks_usec() >= deadline:
			return false
		batch.roof.generate_normals()
		batch.roof.index()
		var rtmesh := batch.roof.commit()
		rtmesh.surface_set_material(0, _bldg_mats["bldg_roof_tile"])
		var rtmi := MeshInstance3D.new()
		rtmi.name = "Bldg_RoofTile"
		rtmi.mesh = rtmesh
		rtmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		batch.node.add_child(rtmi)

	return true


func _facade_surface(surfaces: Dictionary, style: String) -> SurfaceTool:
	var key := "shop" if style in ["hangar", "lobby"] else "facade"
	if not surfaces.has(key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		# Never average normals across the corners of adjacent walls.
		st.set_smooth_group(-1)
		surfaces[key] = st
	return surfaces[key]


func _pick_building_facade_key(style: String, height: float, seed_h: int) -> String:
	var roll := (seed_h >> 4) % 100
	match style:
		"modern_glass":
			return "office_fins" if roll < 48 else "modern_glass"
		"modern_light":
			return "coastal_stucco" if roll < 38 and height < 24.0 else "modern_light"
		"brick_warm":
			if roll < 48:
				return "brick_warm"
			return "coastal_stucco" if roll < 78 else "modern_light"
		_:
			return style


# X is the bay width, Y the floor height. Snap both axes to whole modules.
func _facade_uv_meters(mat_key: String) -> Vector2:
	match mat_key:
		"brick_warm":
			return Vector2(4.1, 3.25)
		"coastal_stucco":
			return Vector2(4.0, 3.05)
		"modern_glass":
			return Vector2(2.9, 3.45)
		"office_fins":
			return Vector2(4.2, 3.45)
		"concrete_port", "hangar":
			return Vector2(8.6, 10.0)
		_:
			return Vector2(3.65, 3.1)


func _bldg_tint_linear(mat_key: String, seed_h: int) -> Color:
	var mix_t := float((seed_h >> 8) % 101) / 100.0
	var value := 0.88 + float((seed_h >> 16) % 13) * 0.01
	var srgb: Color
	match mat_key:
		"brick_warm":
			srgb = Color("9d5442").lerp(Color("c8926e"), mix_t)
		"modern_glass", "office_fins":
			srgb = Color("456372").lerp(Color("8ba2ad"), mix_t)
		"concrete_port", "hangar":
			srgb = Color("8797a1").lerp(Color("d7d3c5"), mix_t)
		"coastal_stucco":
			srgb = Color("d4ad89").lerp(Color("fbf3e6"), mix_t)
		_:
			srgb = Color("afbdc3").lerp(Color("f3dcc0"), mix_t)
	return (srgb * value).srgb_to_linear()


func _srgb_lin(r: float, g: float, b: float, a: float = 1.0) -> Color:
	var c := Color(r, g, b).srgb_to_linear()
	return Color(c.r, c.g, c.b, a)


func _append_building_detailed(
	wall_st: SurfaceTool,
	lobby_st: SurfaceTool,
	struct_st: SurfaceTool,
	roof_tile_st: SurfaceTool,
	pts: PackedVector2Array,
	base_y: float,
	height: float,
	style: String,
	mat_key: String,
	seed_h: int,
	streetside: bool
) -> Vector2i:
	var cw_pts := _ensure_cw_xz(pts)
	var n := cw_pts.size()
	var struct_tris := 0
	var tile_tris := 0

	var foot_y := base_y - 4.0
	var top_y := base_y + height
	var has_podium := lobby_st != null
	var depot := style in ["hangar", "concrete_port"]
	var pod_h := 0.0
	if has_podium:
		pod_h = 6.2 if depot else clampf(height * 0.22, 3.2, 4.8)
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

	# 2. Glazed ground floor and projecting stone sill below the upper floors.
	if has_podium:
		lobby_st.set_uv2(_bays.layers[style if depot else "lobby"])
		var pod_color := Color("64717d") if style == "modern_glass" else Color("d6c8b4")
		var stone := _bldg_tint_linear(style, seed_h) if depot else pod_color.srgb_to_linear()
		stone *= 0.76 + float(seed_h % 24) * 0.01
		var frontage := 7.6 if depot else 4.1
		var pod_bot := Color(stone, 0.58)
		var pod_top := Color(stone, 0.94)
		var pod_out := 0.28 if (area >= 120.0 and n <= 12) else 0.0
		var p_pts := _inset_polygon_safe(cw_pts, -pod_out, area) if pod_out > 0.0 else cw_pts
		for i in range(n):
			var a := p_pts[i]
			var b := p_pts[(i + 1) % n]
			var seg_len := a.distance_to(b)
			if seg_len < 0.4:
				continue
			_push_wall_quad_col(
				lobby_st,
				Vector3(a.x, base_y, a.y),
				Vector3(b.x, base_y, b.y),
				Vector3(b.x, shaft_y0, b.y),
				Vector3(a.x, shaft_y0, a.y),
				maxf(1.0, roundf(seg_len / frontage)),
				1.0,
				pod_bot,
				pod_top
			)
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
	wall_st.set_uv2(_bays.layers[mat_key])
	var uv_m := _facade_uv_meters(mat_key)
	var base_tint := _bldg_tint_linear(mat_key, seed_h)
	var col_bot := Color(base_tint.r, base_tint.g, base_tint.b, 0.74 if has_podium else 0.60)
	var col_top := Color(base_tint.r, base_tint.g, base_tint.b, 0.94)
	var shaft_h := maxf(top_y - shaft_y0, 0.5)
	var v_rep := 1.0 if depot and not has_podium else maxf(1.0, roundf(shaft_h / uv_m.y))
	for i in range(n):
		var a := cw_pts[i]
		var b := cw_pts[(i + 1) % n]
		var seg_len := a.distance_to(b)
		if seg_len < 0.4:
			continue
		var u_rep := maxf(1.0, roundf(seg_len / uv_m.x))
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

	# Nearby stacked balconies and cornices need a silhouette at grazing
	# angles. Use the existing structural mesh, never a node per floor.
	if streetside and n <= 12 and area >= 65.0 and v_rep > 1.0:
		var balcony := mat_key == "coastal_stucco"
		var rim := _inset_polygon_safe(cw_pts, -0.48 if balcony else -0.22, area)
		var slab := _srgb_lin(0.93, 0.91, 0.86)
		var shade := _srgb_lin(0.48, 0.47, 0.45)
		var stride := 1 if balcony else (3 if style == "modern_glass" else 2)
		var floor_h := shaft_h / v_rep
		for floor_i in range(stride, int(v_rep), stride):
			var y := shaft_y0 + floor_h * floor_i
			for i in n:
				var j := (i + 1) % n
				var a := Vector3(cw_pts[i].x, y, cw_pts[i].y)
				var b := Vector3(cw_pts[j].x, y, cw_pts[j].y)
				var oa := Vector3(rim[i].x, y, rim[i].y)
				var ob := Vector3(rim[j].x, y, rim[j].y)
				var lip := Vector3.UP * (0.20 if balcony else 0.13)
				var u := a.distance_to(b) * 0.22
				_push_wall_quad_col(struct_st, a, b, ob, oa, u, 0.15, shade, slab)
				_push_wall_quad_col(struct_st, oa, ob, ob + lip, oa + lip, u, 0.1, slab, slab)
				_push_wall_quad_col(struct_st, oa + lip, ob + lip, b + lip, a + lip, u, 0.15, slab, slab)
				struct_tris += 6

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
					if height < 68.0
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


func _city_road_lane_mode(rclass: String, width: float) -> float:
	if rclass in ["trunk_link", "motorway_link"] and width < 10.0:
		return -2.0
	if width >= 19.5:
		return -1.0
	if width >= 13.8:
		return 1.0
	return 0.0


func _place_city_potholes(
	chunk: Node3D, way_id: int, mat_key: String, pts: PackedVector2Array,
	ys: PackedFloat32Array, width: float, y_base: float
) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = way_id
	var gap := Vector2(150, 300) if mat_key == "basic" else Vector2(300, 500)
	var remaining := rng.randf_range(30.0, gap.y)
	for i in range(1, pts.size()):
		var segment := pts[i] - pts[i - 1]
		var length := segment.length()
		while remaining < length:
			var t := remaining / length
			var p := pts[i - 1] + segment * t
			var y := lerpf(ys[i - 1], ys[i], t) + y_base
			var right := Vector3(-segment.y, 0.0, segment.x) / length
			_track_builder.potholes.place(
				Vector3(p.x, y, p.y), right, width * 0.5, rng, _road_mats[mat_key], chunk
			)
			remaining += rng.randf_range(gap.x, gap.y)
		remaining -= length


func _road_offsets(pts: PackedVector2Array, neighbours: PackedVector2Array, half: float) -> PackedVector2Array:
	var offsets := PackedVector2Array()
	for i in pts.size():
		var a := pts[i - 1] if i > 0 else neighbours[0]
		var b := pts[i + 1] if i + 1 < pts.size() else neighbours[1]
		var incoming := (pts[i] - a).normalized() if a.is_finite() else (b - pts[i]).normalized()
		var outgoing := (b - pts[i]).normalized() if b.is_finite() else incoming
		var tangent := incoming + outgoing
		tangent = tangent.normalized() if tangent.length() >= 0.05 else outgoing
		offsets.append(Vector2(-tangent.y, tangent.x) * (half / maxf(tangent.dot(outgoing), 0.55)))
	return offsets


func _append_road_ribbon(
	st: SurfaceTool,
	pts: PackedVector2Array,
	ys: PackedFloat32Array,
	width: float,
	y_off: float,
	uv_tile: float,
	use_markings: bool,
	lane_mode: float,
	allow_pits: bool,
	offsets: PackedVector2Array,
	faces: PackedVector3Array,
	station := 0.0, shared_left: Array = [], replaced := PackedInt32Array(), inner_edge: Array = []
) -> void:
	# The offline bake checks spacing. Never drop a vertex here: the
	# span mask and its collision faces share the exact sample indices.
	var half := width * 0.5
	var uv2_val := Vector2(half if allow_pits else -half, lane_mode)
	var dist := station
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i+1]
		var ya := ys[i] + y_off
		var yb := ys[i+1] + y_off
		var slen := a.distance_to(b)
		if replaced.has(i):
			dist += slen
			continue
		var oa := offsets[i]
		var ob := offsets[i + 1]
		var p0 := Vector3(a.x - oa.x, ya, a.y - oa.y)
		var p1 := Vector3(a.x + oa.x, ya, a.y + oa.y)
		var p2 := Vector3(b.x + ob.x, yb, b.y + ob.y)
		var p3 := Vector3(b.x - ob.x, yb, b.y - ob.y)
		# Paired decks use a common crossfall. Keep the outside shoulder
		# and use the exact baked seam for both asphalt and wheel rays.
		if not inner_edge.is_empty() and shared_left[i]:
			var start: Array = inner_edge[i]
			var end: Array = inner_edge[i + 1]
			p0 = Vector3(start[0], start[2] + y_off, start[1])
			p3 = Vector3(end[0], end[2] + y_off, end[1])
		var v0 := dist * uv_tile
		var v1 := (dist + slen) * uv_tile
		# A shared left shoulder uses a dashed lane separator, with no verge.
		uv2_val.y = lane_mode - 10.0 if not shared_left.is_empty() and shared_left[i] else lane_mode
		var u00 := Vector2(v0, 0.0) if use_markings else Vector2(0.0, v0)
		var u10 := Vector2(v0, 1.0) if use_markings else Vector2(1.0, v0)
		var u11 := Vector2(v1, 1.0) if use_markings else Vector2(1.0, v1)
		var u01 := Vector2(v1, 0.0) if use_markings else Vector2(0.0, v1)
		_push_up_tri_uv(st, p0, p1, p2, u00, u10, u11, uv2_val, use_markings, faces)
		_push_up_tri_uv(st, p0, p2, p3, u00, u11, u01, uv2_val, use_markings, faces)
		dist += slen


func _append_median(strip: Dictionary, st: SurfaceTool, girder: SurfaceTool,
		faces: PackedVector3Array, lining: TunnelBatch, radar: RadarCell) -> int:
	var sections: Array = strip.sections
	var points := PackedVector2Array()
	var heights := PackedFloat32Array()
	var right := PackedVector3Array()
	var left := PackedVector3Array()
	var half := PackedFloat32Array()
	var tris := 0
	for row: Array in sections:
		var a := Vector3(row[1], row[3]+0.20, row[2])
		var b := Vector3(row[4], row[6]+0.20, row[5])
		right.append(a)
		left.append(b)
		var mid := (a+b)*.5
		points.append(Vector2(mid.x, mid.z))
		heights.append(mid.y)
		half.append(a.distance_to(b)*.5)
	# Register the infill for weather, lighting and street names, without a
	# third line on the map. Its width varies at each cross section.
	if _track_builder and _track_builder.has_drive_area:
		radar.add_road(strip, points, heights, 0., false, half)
	for i in sections.size()-1:
		var j := i+1
		var s := float(sections[i][0])
		var end := float(sections[j][0])
		var layout := Vector2(-.5*(half[i]+half[j]), 8.)
		if strip.tunnel:
			s -= TunnelBatch.NOSE
			end -= TunnelBatch.NOSE
			layout.y += float(strip.length) - 2.*TunnelBatch.NOSE
		var a := Vector2(s, -half[i])
		var b := Vector2(s, half[i])
		var c := Vector2(end, half[j])
		var d := Vector2(end, -half[j])
		_push_up_tri_uv(st, left[i], right[i], left[j], a, b, d, layout, true, faces)
		_push_up_tri_uv(st, left[j], right[i], right[j], d, b, c, layout, true, faces)
		if strip.bridge:
			var down := Vector3.DOWN * 1.10
			_push_oriented_quad(girder, left[i]+down, right[i]+down, right[j]+down, left[j]+down, Vector3.DOWN)
			tris += 2
	lining.append_median(strip, left, right)
	return tris


func _push_oriented_quad(
	st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, desired_n: Vector3,
		u0 := 0.0, u1 := 1.0
) -> void:
	var n := (p2 - p0).cross(p1 - p0)
	if n.dot(desired_n) >= 0.0:
		st.set_uv(Vector2(u0, 1.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(u1, 1.0))
		st.add_vertex(p1)
		st.set_uv(Vector2(u1, 0.0))
		st.add_vertex(p2)
		st.set_uv(Vector2(u0, 1.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(u1, 0.0))
		st.add_vertex(p2)
		st.set_uv(Vector2(u0, 0.0))
		st.add_vertex(p3)
	else:
		st.set_uv(Vector2(u0, 1.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(u1, 0.0))
		st.add_vertex(p2)
		st.set_uv(Vector2(u1, 1.0))
		st.add_vertex(p1)
		st.set_uv(Vector2(u0, 1.0))
		st.add_vertex(p0)
		st.set_uv(Vector2(u0, 0.0))
		st.add_vertex(p3)
		st.set_uv(Vector2(u1, 0.0))
		st.add_vertex(p2)


func _cache_bridge_ranges() -> void:
	# Index only the current centreline; the free-roam corridor also includes
	# other routes. Each cell stores a half-open span in original sample order.
	_bridge_ranges.clear()
	if _track_builder == null:
		return
	# Even the widest parapet test only reaches 4.8 m past the track edge.
	_bridge_cell_size = maxf(64.0, maxf(_track_builder.stage_clear_hw, _track_builder.road_half_width) + 5.0)
	for i in _track_builder.samples.size():
		var p := _track_builder.get_sample_pos(i)
		var cell := Vector2i(floori(p.x / _bridge_cell_size), floori(p.z / _bridge_cell_size))
		var span: Vector2i = _bridge_ranges.get(cell, Vector2i(i, i + 1))
		_bridge_ranges[cell] = Vector2i(span.x, i + 1)


func _bridge_track_index(point: Vector2) -> int:
	if _bridge_ranges.is_empty():
		return -1
	# Reject distant race samples cheaply using the existing 40 m corridor grid.
	if _track_builder.is_stage_track and _track_builder.stage_clear_hw + 5.0 <= 40.0:
		if not _track_builder.is_within_stage_corridor(point.x, point.y, 5.0):
			return -1
	# Any omitted sample is at least one cell width away in X or Z.
	var center := Vector2i(floori(point.x / _bridge_cell_size), floori(point.y / _bridge_cell_size))
	var first := _track_builder.samples.size()
	var end := 0
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var key := center + Vector2i(dx, dz)
			if _bridge_ranges.has(key):
				var span := _bridge_ranges[key]
				first = mini(first, span.x)
				end = maxi(end, span.y)
	if first >= end:
		return -1
	return _track_builder.get_bridge_sample_index(Vector3(point.x, 0.0, point.y), first, end, _bridge_cell_size)


# Bit layout shared with tools/xiamen/build_road_supports.py.
const SPAN_LEFT := 1
const SPAN_RIGHT := 2
const SPAN_PIER := 4
const SPAN_DECK := 8
const SPAN_ABUTMENT := 16


func _append_pier_cap(st: SurfaceTool, top: Vector3, basis: Basis, width: float, sites: Array) -> int:
	# A flared pier head or a transverse beam spanning a lower street.
	# Both use the existing girder batch and the same column instances.
	var lo := float(sites.front())
	var hi := float(sites.back())
	var wing := minf(width * 0.34, 4.6)
	var reach := maxf(absf(lo), absf(hi))
	var depth := 1.05 if reach < width * 0.5 else 1.55
	var left := top + basis.x * minf(-wing, lo - 1.45)
	var right := top + basis.x * maxf(wing, hi + 1.45)
	var bottom := top + Vector3.DOWN * depth
	var foot_l := bottom + basis.x * (minf(lo, 0.0) - 1.36)
	var foot_r := bottom + basis.x * (maxf(hi, 0.0) + 1.36)
	var end := basis.z * 1.12
	for e: Vector3 in [-end, end]:
		_push_oriented_quad(st, foot_l + e, foot_r + e, right + e, left + e, e)
	_push_oriented_quad(st, foot_l - end, foot_l + end, left + end, left - end, -basis.x)
	_push_oriented_quad(st, foot_r - end, foot_r + end, right + end, right - end, basis.x)
	_push_oriented_quad(st, foot_l - end, foot_r - end, foot_r + end, foot_l + end, Vector3.DOWN)
	_push_oriented_quad(st, left - end, right - end, right + end, left + end, Vector3.UP)
	return 12


func _append_road_structure(
	st: SurfaceTool, parapets: SurfaceTool,
	pts: PackedVector2Array, ys: PackedFloat32Array, offsets: PackedVector2Array,
	y_off: float, width: float, is_bridge: bool, backdrop: bool, structure: Array,
	fill: float, merge: Array, ramp_walls: PackedVector3Array, shared_left: Array, depth_limits: Array, replaced: PackedInt32Array
) -> int:
	var tris := 0
	var u := 0.0
	for i in pts.size() - 1:
		if replaced.has(i):
			continue
		var j := i + 1
		var a := Vector3(pts[i].x, ys[i] + y_off, pts[i].y)
		var b := Vector3(pts[j].x, ys[j] + y_off, pts[j].y)
		var ra := Vector3(offsets[i].x, 0.0, offsets[i].y)
		var rb := Vector3(offsets[j].x, 0.0, offsets[j].y)
		var flags := int(structure[i]) if not structure.is_empty() else 0
		var deck := is_bridge or (flags & SPAN_DECK) != 0
		var u0 := u
		u += a.distance_to(b) * 0.15
		if not merge.is_empty():
			var forward: bool = merge[0] < merge[1]
			if (j < merge[0] if forward else i > merge[0]):
				continue
			# The shore end can share one shoulder with a slip road.
			# Beyond the first junction use the exposed sides independently.
			if (i < merge[3] if forward else j > merge[3]):
				flags &= ~(SPAN_LEFT | SPAN_RIGHT)
				for side in [-1, 1]:
					var start := int(merge[0] if side == merge[2] else merge[1])
					if (i >= start if forward else j <= start):
						flags |= SPAN_LEFT if side < 0 else SPAN_RIGHT
		elif backdrop:
			var center := (a + b) * 0.5
			var idx := _bridge_track_index(Vector2(center.x, center.z))
			flags = SPAN_LEFT | SPAN_RIGHT
			if idx >= 0:
				var sp := _track_builder.get_sample_pos(idx)
				var d := Vector2(center.x - sp.x, center.z - sp.z).length()
				if d < _track_builder.get_sample_half_width(idx) - 0.5:
					continue
				if d < _track_builder.get_sample_half_width(idx) + 4.0:
					flags = 0
		var normal := Vector3(a.z - b.z, 0, b.x - a.x).normalized()
		var depth := (0.82 if width < 8.0 else 1.10) if deck else fill
		if flags & SPAN_ABUTMENT:
			depth = 2.65
		# Centimetres of available space above a tunnel, baked per span.
		if not depth_limits.is_empty():
			depth = minf(depth, float(depth_limits[i]) * .01)
		if not deck and not (flags & (SPAN_LEFT | SPAN_RIGHT)):
			if depth <= 0.0:
				continue
			# Retaining faces reach into the actual terrain on both sides.
			var down := Vector3.DOWN * depth
			_push_oriented_quad(st, a-ra+down, b-rb+down, b-rb, a-ra, -normal)
			_push_oriented_quad(st, a+ra+down, b+rb+down, b+rb, a+ra, normal)
			tris += 4
			continue

		var down := Vector3.DOWN * depth
		var scale_out := 1.0 + 0.72 / width
		if deck and depth > 0.0:
			_push_oriented_quad(st, a-ra*scale_out+down, a+ra*scale_out+down,
					b+rb*scale_out+down, b-rb*scale_out+down, Vector3.DOWN)
			tris += 2
		for side in [-1, 1]:
			if side == -1 and not shared_left.is_empty() and shared_left[i]:
				continue
			var out_n := normal * float(side)
			var ia := a + ra * float(side)
			var ib := b + rb * float(side)
			var oa := a + ra * (float(side) * scale_out)
			var ob := b + rb * (float(side) * scale_out)
			var rail := (flags & (SPAN_LEFT if side < 0 else SPAN_RIGHT)) != 0
			var up := Vector3.UP * (0.92 if rail else 0.0)
			if depth > 0.0 or rail:
				_push_oriented_quad(st, oa+down, ob+down, ob+up, oa+up, out_n)
				tris += 2
			_push_oriented_quad(st, ia+up, oa+up, ob+up, ib+up, Vector3.UP)
			tris += 2
			if not rail:
				continue
			_push_oriented_quad(parapets, ia, ib, ib+up, ia+up, -out_n, u0, u)
			# Close exposed ends at slip roads. Collision faces point inward.
			var bit := SPAN_LEFT if side < 0 else SPAN_RIGHT
			if i == 0 or structure.is_empty() or not (int(structure[i-1]) & bit):
				_push_oriented_quad(st, ia, oa, oa+up, ia+up, a-b)
				tris += 2
			if j == pts.size()-1 or structure.is_empty() or not (int(structure[j]) & bit):
				_push_oriented_quad(st, ib, ob, ob+up, ib+up, b-a)
				tris += 2
			var p := ia if side > 0 else ib
			var q := ib if side > 0 else ia
			var wall := Vector3.UP * 1.5
			ramp_walls.append_array(PackedVector3Array([p, q, q+wall, p, q+wall, p+wall]))
	return tris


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
	st: SurfaceTool,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	ua: Vector2,
	ub: Vector2,
	uc: Vector2,
	uv2_val: Vector2 = Vector2.ZERO,
	use_uv2: bool = false,
	faces: Variant = null
) -> void:
	# Godot front-face winding is clockwise; ensure +Y upward normal.
	var n := (c - a).cross(b - a)
	if faces != null:
		faces.append(a)
		faces.append(b if n.y >= 0.0 else c)
		faces.append(c if n.y >= 0.0 else b)
	if n.y >= 0.0:
		if use_uv2:
			st.set_uv2(uv2_val)
		st.set_uv(ua)
		st.add_vertex(a)
		if use_uv2:
			st.set_uv2(uv2_val)
		st.set_uv(ub)
		st.add_vertex(b)
		if use_uv2:
			st.set_uv2(uv2_val)
		st.set_uv(uc)
		st.add_vertex(c)
	else:
		if use_uv2:
			st.set_uv2(uv2_val)
		st.set_uv(ua)
		st.add_vertex(a)
		if use_uv2:
			st.set_uv2(uv2_val)
		st.set_uv(uc)
		st.add_vertex(c)
		if use_uv2:
			st.set_uv2(uv2_val)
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
