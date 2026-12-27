class_name XiamenScatterManager
extends Node3D

const ENV_MODEL_DIR: String = "res://assets/models/env"
const OCEAN_MASK_PATH: String = "res://resources/xiamen/xiamen_ocean_mask.png"

const MASK_W: int = 640
const MASK_H: int = 704
const BIT_WATER: int = 1
const BIT_TRACK: int = 2
const BIT_TUNNEL_ZONE: int = 4
const BIT_ROAD: int = 8
const BIT_BUILDING: int = 16
const BIT_BEACH: int = 32
const BIT_STEEP: int = 64

const REGION_CELL: float = 250.0
const ACTIVE_REGION_RADIUS: int = 3   # 7x7 cells (~1.75 km) around player, fine frustum culling
const UNLOAD_REGION_RADIUS: int = 4   # Keep distant cells unloaded to save mobile/Web VRAM & draw calls
const MAX_REGIONS_PER_FRAME: int = 3

const VIS_END_NEAR: float = 840.0
const VIS_END_FAR: float = 950.0
const SEA_Y: float = -1.6
const TUNNEL_CLEAR_HEIGHT: float = 7.4

const MODEL_IDS: Array[String] = [
	"tree_palm",
	"tree_evergreen",
	"tree_green",
	"tree_pink",
	"tree_pine_chn",
	"bush_b",
	"bush_c",
	"bush_d",
	"plant_potted_a",
	"plant_potted_b",
	"rock_coastal_a",
	"rock_coastal_b",
	"rock_mountain_big",
	"rock_mountain_med",
	"rock_mountain_small",
	"streetlamp_modern",
	"park_lamp",
	"bus_stop",
	"flowerbed",
	"beach_umbrella",
	"beach_umbrella_red",
	"beach_deckchair",
	"lifeguard_chair",
	"park_bench",
	"boat_fishing",
	"boat_speedboat",
	"lighthouse",
	"bldg_coastal_hotel",
	"bldg_highrise_white",
	"bldg_chn_house",
	"bldg_chn_pavilion",
]

var _world: XiamenWorldManager
var _track: HuandaoTrackBuilder
var _quality: String = "medium"

var _min_x: float = -3800.0
var _max_x: float = 4300.0
var _min_z: float = -4500.0
var _max_z: float = 4400.0
var _span_x: float = 8100.0
var _span_z: float = 8900.0
var _excl_mask: PackedByteArray = PackedByteArray()
var _ground_shade := PackedByteArray()
var _ocean_img: Image

# Prototype cache: model_id -> Array[Dictionary{mesh: Mesh, xform: Transform3D, mat: Material, is_foliage: bool}]
var _proto_parts: Dictionary = {}
var _distant_trees: Dictionary = {}
var _pending_loads: Dictionary = {} # model_id -> res_path

# Region streaming: Vector2i -> Dictionary{proto_id: {xforms: Array[Transform3D], colors: Array[Color]}}
var _region_data: Dictionary = {}
var _loaded_regions: Dictionary = {} # Vector2i -> Node3D
var _region_queue: Array[Vector2i] = []
var _last_region_ck: Vector2i = Vector2i(99999, 99999)

var _ahead_region := Vector2i(99999, 99999)
var _region_batch: RegionBatch
var _static_root: Node3D
var _region_root: Node3D
var _landmark_root: Node3D

# All placed items recorded for tunnel clearance auditing: {pos: Vector3, radius: float, sink: float, kind: String}
var _placed_audit_records: Array[Dictionary] = []

# Precomputed building centroids + padded radii for curated .glb building overlap checks
var _bldg_circles: Array[Vector3] = [] # Vector3(cx, cz, approx_radius)
var _portal_cache: Array[Dictionary] = []
var _tunnel_segs: Array[Dictionary] = []
var _stats: Dictionary = {}


func preload_assets_async(progress_cb: Callable = Callable()) -> void:
	var to_load: Array[String] = []
	for mid in MODEL_IDS:
		var path := "%s/%s.glb" % [ENV_MODEL_DIR, mid]
		if not _proto_parts.has(mid) and ResourceLoader.exists(path):
			var err := ResourceLoader.load_threaded_request(path, "PackedScene")
			if err == OK:
				_pending_loads[mid] = path
				to_load.append(mid)
	var total := maxf(float(to_load.size()), 1.0)
	while not _pending_loads.is_empty():
		var done_ids: Array[String] = []
		var partial := 0.0
		for mid_var in _pending_loads.keys():
			var mid: String = str(mid_var)
			var path: String = str(_pending_loads[mid])
			var prog := []
			var st := ResourceLoader.load_threaded_get_status(path, prog)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				var res := ResourceLoader.load_threaded_get(path)
				if res is PackedScene:
					_register_proto_from_scene(mid, res as PackedScene)
				done_ids.append(mid)
			elif st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				push_warning("XiamenScatterManager: failed loading %s" % path)
				done_ids.append(mid)
			elif not prog.is_empty():
				partial += float(prog[0])
		for mid in done_ids:
			_pending_loads.erase(mid)
		if progress_cb.is_valid():
			var completed := total - float(_pending_loads.size()) + partial
			progress_cb.call(clampf(completed / total, 0.0, 1.0))
		if not _pending_loads.is_empty():
			await get_tree().process_frame


func _ensure_protos_loaded_sync() -> void:
	for mid in MODEL_IDS:
		if _proto_parts.has(mid):
			continue
		var path := "%s/%s.glb" % [ENV_MODEL_DIR, mid]
		if ResourceLoader.exists(path):
			var res := load(path)
			if res is PackedScene:
				_register_proto_from_scene(mid, res as PackedScene)


func initialize(world: XiamenWorldManager, track: HuandaoTrackBuilder, quality: String = "medium") -> void:
	var t0 := Time.get_ticks_msec()
	_world = world
	_track = track
	_quality = quality
	_min_x = world._hm_min_x
	_max_x = world._hm_max_x
	_min_z = world._hm_min_z
	_max_z = world._hm_max_z
	_span_x = maxf(_max_x - _min_x, 1.0)
	_span_z = maxf(_max_z - _min_z, 1.0)

	_ensure_protos_loaded_sync()

	_static_root = Node3D.new()
	_static_root.name = "ScatterStaticProps"
	add_child(_static_root)
	_region_root = Node3D.new()
	_region_root.name = "ScatterRegions"
	add_child(_region_root)
	_landmark_root = Node3D.new()
	_landmark_root.name = "ScatterCuratedBuildings"
	add_child(_landmark_root)

	_cache_tunnels()
	_ground_shade.resize(MASK_W * MASK_H)
	_ground_shade.fill(0)
	_build_exclusion_mask()
	var ground := _scatter_mountain_and_park_regions()
	_build_trackside_props()
	_build_beach_props()
	_build_boats(ground)
	_build_curated_landmarks_and_buildings()
	_upload_ground_shade()

	_stats["build_ms"] = Time.get_ticks_msec() - t0
	_stats["regions_total"] = _region_data.size()


## Frame-sliced async version of initialize() so the loading progress bar keeps animating smoothly.
func initialize_async(
	world: XiamenWorldManager,
	track: HuandaoTrackBuilder,
	quality: String = "medium",
	on_progress: Callable = Callable()
) -> void:
	var t0 := Time.get_ticks_msec()
	_world = world
	_track = track
	_quality = quality
	_min_x = world._hm_min_x
	_max_x = world._hm_max_x
	_min_z = world._hm_min_z
	_max_z = world._hm_max_z
	_span_x = maxf(_max_x - _min_x, 1.0)
	_span_z = maxf(_max_z - _min_z, 1.0)

	_ensure_protos_loaded_sync()

	_static_root = Node3D.new()
	_static_root.name = "ScatterStaticProps"
	add_child(_static_root)
	_region_root = Node3D.new()
	_region_root.name = "ScatterRegions"
	add_child(_region_root)
	_landmark_root = Node3D.new()
	_landmark_root.name = "ScatterCuratedBuildings"
	add_child(_landmark_root)

	_cache_tunnels()
	_ground_shade.resize(MASK_W * MASK_H)
	_ground_shade.fill(0)
	_build_exclusion_mask()
	if on_progress.is_valid():
		on_progress.call(0.20)
	await get_tree().process_frame
	if not is_inside_tree():
		return

	var ground := _scatter_mountain_and_park_regions()
	if on_progress.is_valid():
		on_progress.call(0.45)
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_build_trackside_props()
	if on_progress.is_valid():
		on_progress.call(0.65)
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_build_beach_props()
	_build_boats(ground)
	if on_progress.is_valid():
		on_progress.call(0.82)
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_build_curated_landmarks_and_buildings()
	_upload_ground_shade()
	_stats["build_ms"] = Time.get_ticks_msec() - t0
	_stats["regions_total"] = _region_data.size()
	if on_progress.is_valid():
		on_progress.call(1.0)
	await get_tree().process_frame


func _upload_ground_shade() -> void:
	# Reuse the placement grid, with texel centres aligned to _world_to_mask.
	# Only the terrain samples this map. Bridges and the race surface stay clear.
	var scale_x := float(MASK_W - 1) / (MASK_W * _span_x)
	var scale_z := float(MASK_H - 1) / (MASK_H * _span_z)
	var uv := Vector4(scale_x, scale_z, 0.5 / MASK_W - _min_x * scale_x, 0.5 / MASK_H - _min_z * scale_z)
	var image := Image.create_from_data(MASK_W, MASK_H, false, Image.FORMAT_R8, _ground_shade)
	_world.terrain_material.set_shader_parameter("ground_shade", ImageTexture.create_from_image(image))
	_world.terrain_material.set_shader_parameter("shade_uv", uv)
	_ground_shade.clear()


func build_priority_regions(spawn_pos: Vector3) -> void:
	var ck := _pos_to_region(spawn_pos)
	_last_region_ck = ck
	_region_queue.clear()
	for dz in range(-ACTIVE_REGION_RADIUS, ACTIVE_REGION_RADIUS + 1):
		for dx in range(-ACTIVE_REGION_RADIUS, ACTIVE_REGION_RADIUS + 1):
			var rk := Vector2i(ck.x + dx, ck.y + dz)
			if _region_data.has(rk):
				if abs(dx) <= 2 and abs(dz) <= 2:
					_instantiate_region(rk)
				else:
					_region_queue.append(rk)
	_sort_region_queue(ck)
	_stats["regions_loaded"] = _loaded_regions.size()


func build_priority_regions_async(spawn_pos: Vector3, on_progress: Callable = Callable()) -> void:
	var ck := _pos_to_region(spawn_pos)
	_last_region_ck = ck
	_region_queue.clear()
	var priority_keys: Array[Vector2i] = []
	for dz in range(-ACTIVE_REGION_RADIUS, ACTIVE_REGION_RADIUS + 1):
		for dx in range(-ACTIVE_REGION_RADIUS, ACTIVE_REGION_RADIUS + 1):
			var rk := Vector2i(ck.x + dx, ck.y + dz)
			if _region_data.has(rk):
				if abs(dx) <= 2 and abs(dz) <= 2:
					priority_keys.append(rk)
				else:
					_region_queue.append(rk)
	_sort_region_queue(ck)

	var total := maxi(priority_keys.size(), 1)
	var frame_budget_start := Time.get_ticks_usec()
	for i in range(priority_keys.size()):
		if not is_inside_tree():
			return
		_instantiate_region(priority_keys[i])
		if on_progress.is_valid():
			on_progress.call(float(i + 1) / float(total))
		if Time.get_ticks_usec() - frame_budget_start >= 10000:
			await get_tree().process_frame
			frame_budget_start = Time.get_ticks_usec()
	_stats["regions_loaded"] = _loaded_regions.size()


func _queue_regions(center: Vector2i) -> void:
	for dz in range(-ACTIVE_REGION_RADIUS, ACTIVE_REGION_RADIUS + 1):
		for dx in range(-ACTIVE_REGION_RADIUS, ACTIVE_REGION_RADIUS + 1):
			var rk := center + Vector2i(dx, dz)
			if _region_data.has(rk) and not _loaded_regions.has(rk) and not _region_queue.has(rk):
				_region_queue.append(rk)


func update_streaming(player_pos: Vector3, lookahead := Vector3.ZERO, deadline := 0) -> void:
	if _region_data.is_empty():
		return
	var ck := _pos_to_region(player_pos)
	var next := _pos_to_region(player_pos + lookahead)
	var changed := ck != _last_region_ck
	if changed or next != _ahead_region:
		_ahead_region = next
		if changed:
			_queue_regions(ck)
		if next != ck:
			_queue_regions(next)
		_sort_region_queue(ck)

	if changed:
		_last_region_ck = ck
		var drop: Array[Vector2i] = []
		for rk_var in _loaded_regions.keys():
			var rk: Vector2i = rk_var
			if maxi(absi(rk.x - ck.x), absi(rk.y - ck.y)) > UNLOAD_REGION_RADIUS:
				drop.append(rk)
		for rk in drop:
			(_loaded_regions[rk] as Node3D).queue_free()
			_loaded_regions.erase(rk)
			if _region_batch and rk == _region_batch.key:
				_region_batch = null

	var built := 0
	while built < MAX_REGIONS_PER_FRAME and (_region_batch or not _region_queue.is_empty()):
		if deadline and Time.get_ticks_usec() >= deadline:
			break
		if _region_batch:
			if not _advance_region(_region_batch, deadline):
				break
			_region_batch = null
			built += 1
			continue
		var nxt: Vector2i = _region_queue.pop_front()
		if _loaded_regions.has(nxt) or not _region_data.has(nxt):
			continue
		if maxi(absi(nxt.x - ck.x), absi(nxt.y - ck.y)) > UNLOAD_REGION_RADIUS:
			continue
		_instantiate_region(nxt, deadline)
		built += 1
	_stats["regions_loaded"] = _loaded_regions.size()


func force_load_all_regions() -> void:
	if _region_batch:
		_advance_region(_region_batch, 0)
		_region_batch = null
	for rk_var in _region_data.keys():
		var rk: Vector2i = rk_var
		if not _loaded_regions.has(rk):
			_instantiate_region(rk)
	_stats["regions_loaded"] = _loaded_regions.size()


func get_stats() -> Dictionary:
	return _stats.duplicate()


func audit_tunnel_clearance() -> Dictionary:
	var intruders: Array[Dictionary] = []
	for rec in _placed_audit_records:
		var pos: Vector3 = rec["pos"]
		var rad: float = float(rec["radius"])
		var sink: float = float(rec["sink"])
		var kind: String = str(rec["kind"])
		var top_y: float = pos.y + float(rec.get("height", 6.0))
		if kind == "boat":
			continue
		# Check portals
		var hit_reason := ""
		for pt in _portal_cache:
			var p: Vector3 = pt["pos"]
			var fwd: Vector3 = pt["fwd"]
			var right: Vector3 = pt["right"]
			var dx := pos.x - p.x
			var dz := pos.z - p.z
			var du := dx * fwd.x + dz * fwd.z
			var dv := absf(dx * right.x + dz * right.z)
			if du >= -16.0 and du <= 42.0 and dv <= _track.road_half_width + 20.0:
				hit_reason = "portal_%s" % str(pt["name"])
				break
		if hit_reason.is_empty():
			for seg in _tunnel_segs:
				var a: Vector2 = seg["a"]
				var b: Vector2 = seg["b"]
				var ab := b - a
				var l2 := ab.length_squared()
				if l2 < 0.01:
					continue
				var t := clampf(((pos.x - a.x) * ab.x + (pos.z - a.y) * ab.y) / l2, 0.0, 1.0)
				var cx := a.x + ab.x * t
				var cz := a.y + ab.y * t
				var d_lat := Vector2(pos.x - cx, pos.z - cz).length()
				var road_y := lerpf(float(seg["ya"]), float(seg["yb"]), t)
				var is_up := bool(seg["underpass"])
				var clear_h := 7.0 if is_up else TUNNEL_CLEAR_HEIGHT
				if is_up:
					if d_lat <= _track.road_half_width + 16.0 and pos.y < road_y + 12.0:
						hit_reason = "underpass_%s" % str(seg["name"])
						break
				else:
					if d_lat <= _track.road_half_width + 3.0 + rad:
						var base_y := pos.y - sink
						if base_y <= road_y + clear_h + 2.5 and top_y >= road_y - 1.0:
							hit_reason = "bore_%s_cover=%.1f" % [str(seg["name"]), base_y - (road_y + clear_h)]
							break
		if not hit_reason.is_empty():
			intruders.append({"pos": pos, "kind": kind, "reason": hit_reason})
	return {"checked": _placed_audit_records.size(), "intruding_props": intruders.size(), "samples": intruders.slice(0, 8)}


func _register_proto_from_scene(mid: String, scene: PackedScene) -> void:
	var root := scene.instantiate()
	if root == null:
		return
	var parts: Array[Dictionary] = []
	_collect_mesh_parts(root, Transform3D.IDENTITY, mid, parts)
	root.free()
	if not parts.is_empty():
		_proto_parts[mid] = parts
		if mid in ["tree_evergreen", "tree_green", "tree_pink"]:
			for p in parts:
				if p.mat is ShaderMaterial:
					_distant_trees[mid] = {
						"mesh": _distant_tree_mesh(mid), "mat": p.mat, "xform": p.xform
					}
					break


func _collect_mesh_parts(node: Node, parent_xf: Transform3D, mid: String, out: Array[Dictionary]) -> void:
	var cur_xf := parent_xf
	if node is Node3D:
		cur_xf = parent_xf * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var sc := mi.mesh.get_surface_count()
			for si in range(sc):
				# Keep the importer-generated LODs on the single-surface tree parts.
				var surf_mesh := mi.mesh if sc == 1 else _extract_single_surface_mesh(mi.mesh, si)
				var raw_mat := mi.get_surface_override_material(si)
				if raw_mat == null:
					raw_mat = mi.mesh.surface_get_material(si)
				var mat := _prepare_prop_material(raw_mat, mid, surf_mesh.get_aabb())
				var is_foliage := mid.begins_with("tree_") or mid.begins_with("bush_") or mid.begins_with("plant_")
				out.append({
					"mesh": surf_mesh,
					"xform": cur_xf,
					"mat": mat,
					"is_foliage": is_foliage,
				})
	for child in node.get_children():
		_collect_mesh_parts(child, cur_xf, mid, out)


func _extract_single_surface_mesh(src: Mesh, surf_idx: int) -> ArrayMesh:
	var out := ArrayMesh.new()
	var arrays := src.surface_get_arrays(surf_idx)
	if not arrays.is_empty():
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return out


func _prepare_prop_material(raw_mat: Material, mid: String, bounds: AABB) -> Material:
	if not (raw_mat is BaseMaterial3D):
		var fm := StandardMaterial3D.new()
		fm.roughness = 0.85
		return fm
	var m := (raw_mat as BaseMaterial3D).duplicate() as StandardMaterial3D
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var woody := mid.begins_with("tree_") or mid.begins_with("bush_")
	# The evergreen trunk also carries glTF MASK, although its UVs only use bark.
	if mid == "tree_evergreen" and bounds.size.x < 2.0:
		m.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
	if woody and m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and m.albedo_texture:
		var leaves := ShaderMaterial.new()
		leaves.shader = preload("res://shaders/xiamen_foliage.gdshader")
		leaves.set_shader_parameter("atlas", m.albedo_texture)
		leaves.set_shader_parameter("center", bounds.get_center())
		leaves.set_shader_parameter("extent", bounds.size * 0.5)
		leaves.set_shader_parameter("blossom", mid == "tree_pink")
		leaves.set_shader_parameter("needles", mid == "tree_pine_chn")
		return leaves
	var is_cutout_candidate := (
		mid.begins_with("plant_potted_")
		or mid == "flowerbed"
	)
	var is_glass_bus_stop := (mid == "bus_stop" and m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED)
	if is_glass_bus_stop:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.roughness = 0.16
		m.metallic = 0.25
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	elif is_cutout_candidate and m.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
		# Respect glTF alphaMode: keep opaque trunks/pots single-sided OPAQUE for TBDR Early-Z,
		# and use strict ALPHA_SCISSOR cutout only on actual foliage/flower alpha surfaces.
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		m.alpha_scissor_threshold = 0.42
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		# Keep the source alpha cutout. The leaf atlases already include baked highlights.
		m.albedo_color *= Color(0.78, 0.74, 0.79)
		m.metallic_specular = 0.15
		m.roughness = 0.95
		m.metallic = 0.0
		m.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	elif woody:
		m.albedo_color *= Color(0.69, 0.66, 0.63)
		m.metallic = 0.0
		m.metallic_specular = 0.13
		m.roughness = 0.95
	elif mid.begins_with("rock_"):
		m.roughness = 0.90
		m.metallic = 0.02
	elif mid.begins_with("bldg_") or mid == "lighthouse":
		m.roughness = 0.72
		m.metallic = 0.08
	else:
		m.roughness = maxf(m.roughness, 0.58)
	# Enable per-instance MultiMesh sRGB color tinting cleanly for vegetation & rocks.
	if mid.begins_with("tree_") or mid.begins_with("bush_") or mid.begins_with("rock_") or mid == "beach_umbrella":
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
	return m


func _tex_has_alpha(tex: Texture2D) -> bool:
	if tex == null:
		return false
	var img := tex.get_image()
	if img == null or img.is_empty():
		return false
	var fmt := img.get_format()
	return fmt == Image.FORMAT_RGBA8 or fmt == Image.FORMAT_LA8 or fmt == Image.FORMAT_RGBAF or fmt == Image.FORMAT_RGBAH


func _cache_tunnels() -> void:
	_portal_cache.clear()
	_tunnel_segs.clear()
	if _track == null:
		return
	var src := _track.get_background_tunnel_source()
	var samples: Array = src.get("samples", [])
	var tunnel_list: Array = src.get("tunnels", [])
	if samples.is_empty() or tunnel_list.is_empty():
		return
	for t_var in tunnel_list:
		var t: Dictionary = t_var
		var t_name := str(t.get("name", "隧道"))
		var t_kind := str(t.get("tunnel_kind", "mountain"))
		var is_up := (t_kind == "underpass")
		var i0 := clampi(int(t.get("start_idx", 0)), 0, samples.size() - 2)
		var i1 := clampi(int(t.get("end_idx", i0 + 1)), i0 + 1, samples.size() - 1)
		var portal_pairs: Array = [[i0, -1.0], [i1, 1.0]]
		if is_up:
			portal_pairs = [
				[clampi(int(t.get("ramp_start_idx", i0)), 0, samples.size() - 1), -1.0],
				[clampi(int(t.get("covered_start_idx", i0)), 0, samples.size() - 1), -1.0],
				[clampi(int(t.get("covered_end_idx", i1)), 0, samples.size() - 1), 1.0],
				[clampi(int(t.get("ramp_end_idx", i1)), 0, samples.size() - 1), 1.0],
			]
		for pp in portal_pairs:
			var s: Dictionary = samples[int(pp[0])]
			var d_sign: float = float(pp[1])
			_portal_cache.append({
				"name": t_name,
				"pos": Vector3(float(s["x"]), float(s["y"]) + HuandaoTrackBuilder.TRACK_Y_OFFSET, float(s["z"])),
				"fwd": Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized() * d_sign,
				"right": Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized(),
				"underpass": is_up,
			})
		var seg_i0 := clampi(int(t.get("ramp_start_idx", i0)), 0, samples.size() - 2) if is_up else i0
		var seg_i1 := clampi(int(t.get("ramp_end_idx", i1)), seg_i0 + 1, samples.size() - 1) if is_up else i1
		for i in range(seg_i0, seg_i1):
			var sa: Dictionary = samples[i]
			var sb: Dictionary = samples[i + 1]
			_tunnel_segs.append({
				"name": t_name,
				"underpass": is_up,
				"a": Vector2(float(sa["x"]), float(sa["z"])),
				"b": Vector2(float(sb["x"]), float(sb["z"])),
				"ya": float(sa["y"]) + HuandaoTrackBuilder.TRACK_Y_OFFSET,
				"yb": float(sb["y"]) + HuandaoTrackBuilder.TRACK_Y_OFFSET,
			})


func _build_exclusion_mask() -> void:
	_excl_mask.resize(MASK_W * MASK_H)
	_excl_mask.fill(0)

	# 1. Ocean mask (water = dry <= 127)
	var o_path := OCEAN_MASK_PATH
	if ResourceLoader.exists(o_path):
		var o_tex := load(o_path) as Texture2D
		if o_tex != null:
			_ocean_img = o_tex.get_image()
	if _ocean_img == null and FileAccess.file_exists(o_path):
		_ocean_img = Image.load_from_file(o_path)
	if _ocean_img != null and not _ocean_img.is_empty():
		if _ocean_img.is_compressed():
			_ocean_img.decompress()
		var b_src_fmt := _ocean_img.get_format()
		if b_src_fmt != Image.FORMAT_L8 and b_src_fmt != Image.FORMAT_RGB8 and b_src_fmt != Image.FORMAT_RGBA8:
			_ocean_img.convert(Image.FORMAT_L8)

	if _ocean_img != null and not _ocean_img.is_empty():
		var ow := _ocean_img.get_width()
		var oh := _ocean_img.get_height()
		var o_raw := _ocean_img.get_data()
		var bpp := maxi(1, int(o_raw.size() / maxi(1, ow * oh)))
		for gz in range(MASK_H):
			var v := float(gz) / float(MASK_H - 1)
			var oy := clampi(int(v * float(oh - 1)), 0, oh - 1)
			var row_o := gz * MASK_W
			var src_row := oy * ow * bpp
			for gx in range(MASK_W):
				var u := float(gx) / float(MASK_W - 1)
				var ox := clampi(int(u * float(ow - 1)), 0, ow - 1)
				if o_raw[src_row + ox * bpp] <= 127:
					_excl_mask[row_o + gx] |= BIT_WATER

	# 2. Lakes (padded 10m) & Beaches (steep slopes checked directly per candidate for speed)
	for lk_var in _world.overview.get("lakes", []):
		var pts := _to_vec2_array((lk_var as Dictionary).get("pts", []))
		if pts.size() >= 3:
			_rasterize_poly(pts, BIT_WATER, 10.0)
	for bc_var in _world.overview.get("beaches", []):
		var pts := _to_vec2_array((bc_var as Dictionary).get("pts", []))
		if pts.size() >= 3:
			_rasterize_poly(pts, BIT_BEACH, 0.0)

	# 4. Main track corridor + tunnel portals/zones
	if _track != null and _track.samples.size() >= 2:
		var samples := _track.samples
		var hw := _track.road_half_width
		for i in range(samples.size() - 1):
			var a: Dictionary = samples[i]
			var b: Dictionary = samples[i + 1]
			var kind := str(a.get("kind", "open"))
			var seg_hw := maxf(_track.get_sample_half_width(i), _track.get_sample_half_width(i + 1))
			var pad := 34.0 if kind == "ramp" else (seg_hw + 7.5)
			_rasterize_segment(
				Vector2(float(a["x"]), float(a["z"])),
				Vector2(float(b["x"]), float(b["z"])),
				pad,
				BIT_TRACK
			)
		if _track.has_drive_area:
			for stage in _track.get_map_stages():
				var line: PackedVector2Array = stage.line
				var hws: PackedFloat32Array = stage.get("hws", PackedFloat32Array())
				for i in range(1, line.size()):
					var shw := maxf(hws[i - 1], hws[i]) if hws.size() == line.size() else _track.stage_clear_hw
					_rasterize_segment(line[i - 1], line[i], shw + 3.0, BIT_TRACK)
		var tunnel_hw := maxf(hw, 11.0)
		for pt in _portal_cache:
			var p3: Vector3 = pt["pos"]
			var fwd: Vector3 = pt["fwd"]
			var p0 := Vector2(p3.x - fwd.x * 16.0, p3.z - fwd.z * 16.0)
			var p1 := Vector2(p3.x + fwd.x * 48.0, p3.z + fwd.z * 48.0)
			_rasterize_segment(p0, p1, tunnel_hw + 26.0, BIT_TUNNEL_ZONE)
		for seg in _tunnel_segs:
			var pad_t := (tunnel_hw + 27.0) if bool(seg["underpass"]) else (tunnel_hw + 12.0)
			_rasterize_segment(seg["a"], seg["b"], pad_t, BIT_TUNNEL_ZONE)

	# 5. All 160 chunk roads + buildings (lightweight one-shot scan, ~1.8 MB JSON)
	_bldg_circles.clear()
	for ch_var in _world.manifest.get("chunks", []):
		var ch: Dictionary = ch_var
		var data := _world._read_json(str(ch["file"]))
		for r_var in data.get("roads", []):
			var r: Dictionary = r_var
			var rid := int(r.get("id", -1))
			# Skip OSM ways replaced by HuandaoMainTrack so trackside palms/bus stops aren't self-blocked!
			if _world.excluded_way_ids.has(rid) or _world.excluded_way_ids.has(int(rid / 10)) or _world.excluded_way_ids.has(int(rid / 100)):
				continue
			var rclass := str(r.get("class", "secondary"))
			var rw := float(r.get("width", 14.0)) * 0.5
			var extra := 18.0 if (rclass == "runway" or rclass == "taxiway" or rclass == "apron") else 4.5
			var rpts := _to_vec2_array(r.get("pts", []))
			for i in range(rpts.size() - 1):
				_rasterize_segment(rpts[i], rpts[i + 1], rw + extra, BIT_ROAD)
		for b_var in data.get("buildings", []):
			var b: Dictionary = b_var
			var bpts := _to_vec2_array(b.get("pts", []))
			if bpts.size() < 3:
				continue
			_rasterize_poly(bpts, BIT_BUILDING, 4.0)
			var cx := float(b.get("cx", bpts[0].x))
			var cz := float(b.get("cz", bpts[0].y))
			var rmax := 4.0
			for bp in bpts:
				rmax = maxf(rmax, Vector2(cx, cz).distance_to(bp))
			_bldg_circles.append(Vector3(cx, cz, rmax + 4.0))

	# 6. Airport apron keep-clear polygon (no stray trees inside runways)
	_rasterize_rect(-720.0, 950.0, -3400.0, -2150.0, BIT_ROAD)


func _sample_terrain_ny(x: float, z: float) -> float:
	var eps := 8.0
	var hx := _world.sample_terrain_y(x + eps, z) - _world.sample_terrain_y(x - eps, z)
	var hz := _world.sample_terrain_y(x, z + eps) - _world.sample_terrain_y(x, z - eps)
	var gx := hx / (eps * 2.0)
	var gz := hz / (eps * 2.0)
	return 1.0 / sqrt(1.0 + gx * gx + gz * gz)


func _world_to_mask(x: float, z: float) -> Vector2i:
	var gx := clampi(int(round((x - _min_x) / _span_x * float(MASK_W - 1))), 0, MASK_W - 1)
	var gz := clampi(int(round((z - _min_z) / _span_z * float(MASK_H - 1))), 0, MASK_H - 1)
	return Vector2i(gx, gz)


func _rasterize_rect(x0: float, x1: float, z0: float, z1: float, bit: int) -> void:
	var p0 := _world_to_mask(x0, z0)
	var p1 := _world_to_mask(x1, z1)
	for gz in range(mini(p0.y, p1.y), maxi(p0.y, p1.y) + 1):
		var row_o := gz * MASK_W
		for gx in range(mini(p0.x, p1.x), maxi(p0.x, p1.x) + 1):
			_excl_mask[row_o + gx] |= bit


func _rasterize_segment(a: Vector2, b: Vector2, half_w: float, bit: int) -> void:
	var cell_m := _span_x / float(MASK_W - 1)
	var r_px := maxi(1, int(ceil(half_w / cell_m)))
	var ga := _world_to_mask(a.x, a.y)
	var gb := _world_to_mask(b.x, b.y)
	var steps := maxi(1, int(ceil(maxf(absf(float(gb.x - ga.x)), absf(float(gb.y - ga.y))))))
	var r2 := r_px * r_px
	for s in range(steps + 1):
		var t := float(s) / float(steps)
		var cx := int(round(lerpf(float(ga.x), float(gb.x), t)))
		var cy := int(round(lerpf(float(ga.y), float(gb.y), t)))
		if bit == BIT_BUILDING:
			_ground_shade[cy * MASK_W + cx] = 255
		var z0 := maxi(0, cy - r_px)
		var z1 := mini(MASK_H - 1, cy + r_px)
		var x0 := maxi(0, cx - r_px)
		var x1 := mini(MASK_W - 1, cx + r_px)
		for gz in range(z0, z1 + 1):
			var dz := gz - cy
			var row_o := gz * MASK_W
			for gx in range(x0, x1 + 1):
				var dx := gx - cx
				if dx * dx + dz * dz <= r2:
					_excl_mask[row_o + gx] |= bit


func _rasterize_poly(pts: PackedVector2Array, bit: int, pad_m: float) -> void:
	var bb := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		bb = bb.expand(p)
	bb = bb.grow(pad_m)
	var p0 := _world_to_mask(bb.position.x, bb.position.y)
	var p1 := _world_to_mask(bb.end.x, bb.end.y)
	var step_x := _span_x / float(MASK_W - 1)
	var step_z := _span_z / float(MASK_H - 1)
	for gz in range(p0.y, p1.y + 1):
		var wz := _min_z + float(gz) * step_z
		var row_o := gz * MASK_W
		for gx in range(p0.x, p1.x + 1):
			var wx := _min_x + float(gx) * step_x
			if Geometry2D.is_point_in_polygon(Vector2(wx, wz), pts):
				_excl_mask[row_o + gx] |= bit
	if pad_m > 0.5:
		for i in range(pts.size()):
			_rasterize_segment(pts[i], pts[(i + 1) % pts.size()], pad_m, bit)


func is_point_blocked(x: float, z: float, bits: int) -> bool:
	var g := _world_to_mask(x, z)
	return (_excl_mask[g.y * MASK_W + g.x] & bits) != 0


func is_dry_ocean(x: float, z: float) -> bool:
	if _ocean_img == null or _ocean_img.is_empty():
		return true
	var u := clampf((x - _min_x) / _span_x, 0.0, 1.0)
	var v := clampf((z - _min_z) / _span_z, 0.0, 1.0)
	var ox := clampi(int(u * float(_ocean_img.get_width() - 1)), 0, _ocean_img.get_width() - 1)
	var oy := clampi(int(v * float(_ocean_img.get_height() - 1)), 0, _ocean_img.get_height() - 1)
	return _ocean_img.get_pixel(ox, oy).r > 0.5


func is_safe_from_tunnels(x: float, z: float, terrain_y: float, prop_radius: float, root_sink: float) -> bool:
	var hw := maxf(_track.road_half_width, 11.0) if _track != null else 11.0
	# 1. Strict portal apron & sightline cone exclusion
	for pt in _portal_cache:
		var p: Vector3 = pt["pos"]
		var fwd: Vector3 = pt["fwd"]
		var right: Vector3 = pt["right"]
		var dx := x - p.x
		var dz := z - p.z
		var du := dx * fwd.x + dz * fwd.z
		var dv := absf(dx * right.x + dz * right.z)
		if du >= -18.0 and du <= 48.0 and dv <= hw + 26.0:
			return false
	# 2. Lateral + overburden clearance above every tunnel segment
	for seg in _tunnel_segs:
		var a: Vector2 = seg["a"]
		var b: Vector2 = seg["b"]
		var ab := b - a
		var l2 := ab.length_squared()
		if l2 < 0.01:
			continue
		var t := clampf(((x - a.x) * ab.x + (z - a.y) * ab.y) / l2, 0.0, 1.0)
		var cx := a.x + ab.x * t
		var cz := a.y + ab.y * t
		var d_lat := Vector2(x - cx, z - cz).length()
		var is_up := bool(seg["underpass"])
		if is_up:
			if d_lat <= 38.0:
				return false
		else:
			if d_lat <= 42.0:
				var road_y := lerpf(float(seg["ya"]), float(seg["yb"]), t)
				var cover := (terrain_y - root_sink) - (road_y + TUNNEL_CLEAR_HEIGHT)
				if d_lat <= 24.0 + prop_radius:
					var req := 10.5 if prop_radius >= 2.2 else 7.0
					if cover < req:
						return false
				elif cover < 5.5:
					return false
	return true


func _is_clear_of_bldg_circles(x: float, z: float, radius: float) -> bool:
	for c in _bldg_circles:
		var dx := x - c.x
		var dz := z - c.y
		var rr := c.z + radius
		if dx * dx + dz * dz < rr * rr:
			return false
	return true


func _add_to_region(mid: String, xf: Transform3D, col: Color, audit_radius: float = 0.0, audit_sink: float = 0.0, audit_height: float = 6.0, audit_kind: String = "tree") -> void:
	if not _proto_parts.has(mid):
		return
	var rk := _pos_to_region(xf.origin)
	if not _region_data.has(rk):
		_region_data[rk] = {}
	var bucket: Dictionary = _region_data[rk]
	if not bucket.has(mid):
		bucket[mid] = {"xforms": [] as Array[Transform3D], "colors": [] as Array[Color]}
	var entry: Dictionary = bucket[mid]
	(entry["xforms"] as Array[Transform3D]).append(xf)
	(entry["colors"] as Array[Color]).append(col)
	if mid.begins_with("tree_") or mid.begins_with("rock_"):
		var cell := _world_to_mask(xf.origin.x, xf.origin.z)
		var slot := cell.y * MASK_W + cell.x
		_ground_shade[slot] = maxi(_ground_shade[slot], 145)
	if audit_radius > 0.0:
		_placed_audit_records.append({
			"pos": xf.origin,
			"radius": audit_radius,
			"sink": audit_sink,
			"height": audit_height,
			"kind": audit_kind,
		})


func _plant_surface(ground: TriangleMesh, x: float, z: float) -> Vector2:
	var hit := ground.intersect_segment(Vector3(x, 260, z), Vector3(x, -6, z))
	return Vector2(hit.position.y, absf(hit.normal.y)) if not hit.is_empty() else Vector2(SEA_Y, 0.0)


# Two fixed crossing planes, using the same atlas, shading and tint as the
# nearby crown. Green and pink share a branch atlas with bark in the lower right.
func _distant_tree_mesh(mid: String) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for axis in [Vector3.RIGHT, Vector3.BACK]:
		if mid == "tree_evergreen":
			_tree_card(st, axis, 5.5, -0.2, 6.7, Rect2(0.004, 0.004, 0.242, 0.242))
		else:
			_tree_card(st, axis.rotated(Vector3.UP, 0.35), 0.43, 0.0, 5.6, Rect2(0.79, 0.65, 0.11, 0.34))
			var branch := Rect2(0.007, 0.507 if mid == "tree_pink" else 0.007, 0.486, 0.486)
			_tree_card(st, axis, 8.2, 1.8, 10.1, branch)
			_tree_card(st, axis.rotated(Vector3.UP, PI * 0.25), 6.5, 2.2, 9.2, branch)
	st.index()
	return st.commit()


func _tree_card(st: SurfaceTool, axis: Vector3, width: float, bottom: float, top: float, uv: Rect2) -> void:
	for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.ONE, Vector2.DOWN]:
		st.set_uv(uv.position + corner * uv.size)
		st.add_vertex(axis * ((corner.x - 0.5) * width) + Vector3.UP * lerpf(top, bottom, corner.y))


# Four intersecting sprays from the evergreen atlas share one mesh and material.
# Their planes stay fixed in the world, including when the car rounds a bend.
func _grove_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cards := [
		# atlas cell, lateral offset, width, height
		[Vector2(1, 0), Vector2(0, 0), 12.5, 13.0],
		[Vector2(1, 3), Vector2(-2, 1), 12.0, 11.0],
		[Vector2(2, 3), Vector2(2, 1), 12.5, 10.0],
		[Vector2(0, 0), Vector2(0, -2), 13.0, 9.0],
	]
	for i in cards.size():
		var card: Array = cards[i]
		var origin: Vector2 = card[1]
		var axis := Vector2.from_angle(i * PI * 0.25)
		for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN]:
			var p := origin + axis * (corner.x - 0.5) * float(card[2])
			st.set_uv((Vector2(card[0]) + Vector2(0.04, 0.04) + corner * 0.92) * 0.25)
			st.add_vertex(Vector3(p.x, (1.0 - corner.y) * float(card[3]) - 1.6, p.y))
		for idx: int in [0, 1, 2, 0, 2, 3]:
			st.add_index(i * 4 + idx)
	# Distant hills only need the two perpendicular cards. Reuse the vertices
	# and change the index buffer per block, without another draw or shadow pass.
	var mesh := ArrayMesh.new()
	var far_indices := PackedInt32Array([0, 1, 2, 0, 2, 3, 8, 9, 10, 8, 10, 11])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays(), [], {0.65: far_indices})
	return mesh


func _build_hill_canopy(faces: PackedVector3Array) -> void:
	var leaves: ShaderMaterial
	for mid: String in _proto_parts:
		if mid.begins_with("tree_") or mid.begins_with("bush_"):
			for part in _proto_parts[mid]:
				if part.mat is ShaderMaterial:
					_world.hill_materials.append(part.mat)
					part.mat.set_shader_parameter("breeze", _quality != "low" and not OS.has_feature("web"))
					if mid == "tree_evergreen":
						leaves = part.mat.duplicate()
	if leaves == null:
		return
	leaves.set_shader_parameter("breeze", false)
	leaves.set_shader_parameter("center", Vector3(0, 5, 0))
	leaves.set_shader_parameter("extent", Vector3(7, 6, 7))
	_world.hill_materials.append(leaves)
	var mesh := _grove_mesh()
	mesh.surface_set_material(0, leaves)
	var rng := RandomNumberGenerator.new()
	rng.seed = 84017
	var blocks := {}
	var low_cost := _quality == "low" or OS.has_feature("web")
	var density := 1.0 / (298.0 if low_cost else 178.0)
	var blocked := BIT_WATER | BIT_TRACK | BIT_TUNNEL_ZONE | BIT_ROAD | BIT_BUILDING | BIT_BEACH
	var total := 0
	# Sample by horizontal area, not vertex count. The DEM changes resolution
	# from 12 to 36 metres and a fixed count would expose the tile boundaries.
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		if a.y < 10.0:
			continue
		var ab := faces[i + 1] - a
		var ac := faces[i + 2] - a
		var normal := ab.cross(ac)
		var slope_y := absf(normal.y) / maxf(normal.length(), 0.001)
		if slope_y < 0.42:
			continue
		var shelter := smoothstep(0.42, 0.83, slope_y)
		var amount := absf(normal.y) * 0.5 * density * smoothstep(10.0, 34.0, a.y) * lerpf(0.48, 1.0, shelter)
		for _j in int(amount + rng.randf()):
			var r := sqrt(rng.randf())
			var p := a + ab.lerp(ac, rng.randf()) * r
			# Consume all random values before exclusions. Changing race routes
			# must not move the remaining groves on the same mountain.
			var size := rng.randf_range(0.64, 1.15) * lerpf(0.58, 1.0, shelter)
			var height := size * rng.randf_range(0.66, 1.08)
			var yaw := rng.randf() * TAU
			if is_point_blocked(p.x, p.z, blocked):
				continue
			if _world.stage_scenery != null and not _world.stage_scenery.clear_of_track(p, size * 8.4):
				continue
			var key := Vector2i(floori(p.x / 600.0), floori(p.z / 600.0))
			if not blocks.has(key):
				blocks[key] = [] as Array[Transform3D]
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3(size, height, size))
			blocks[key].append(Transform3D(basis, p))
			total += 1
	# Coarser than roadside streaming. Keep ridge silhouettes beyond the last
	# 250 m region, with whole-block frustum culling and no shadow pass.
	for key: Vector2i in blocks:
		var group: Array[Transform3D] = blocks[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = mesh
		mm.instance_count = group.size()
		for i in group.size():
			mm.set_instance_transform(i, group[i])
			var value := rng.randf_range(0.47, 0.84)
			mm.set_instance_color(i, Color(value * rng.randf_range(0.78, 1.06), value, value * 0.95))
		var node := MultiMeshInstance3D.new()
		node.name = "HillCanopy_%d_%d" % [key.x, key.y]
		node.multimesh = mm
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.visibility_range_end = 2100.0 if low_cost else 2900.0
		_static_root.add_child(node)
	_stats["groves"] = total


func _scatter_mountain_and_park_regions() -> TriangleMesh:
	var faces := _world.get_planting_faces()
	if faces.is_empty():
		return null
	var ground := TriangleMesh.new()
	ground.create_from_faces(faces)
	_build_hill_canopy(faces)
	faces.clear()
	var scale_mult := 0.65 if _quality == "low" else (1.25 if _quality == "high" else 1.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261226

	var tree_count := 0
	var bush_count := 0
	var rock_count := 0

	var zones := [
		# name, x0, x1, z0, z1, min_y, grid_step, tree_target, rock_target, big_skyline
		["baicheng_wulaofeng", -1950.0, -350.0, 2380.0, 3320.0, 9.5, 17.0, 1380, 185, false],
		["zengshan", -400.0, 360.0, 2580.0, 3320.0, 10.5, 16.0, 980, 125, false],
		["jinshanzhai_moxinshan", 300.0, 1520.0, 1800.0, 3120.0, 10.5, 22.0, 1080, 165, false],
		["dongping_wanshi", -600.0, 1450.0, 1180.0, 2400.0, 16.0, 32.0, 820, 115, true],
		["xianyue", -1800.0, 420.0, -1020.0, 320.0, 12.5, 30.0, 620, 85, true],
	]

	var excl_bits := BIT_WATER | BIT_TRACK | BIT_ROAD | BIT_BUILDING | BIT_BEACH

	for z_var in zones:
		var z_arr: Array = z_var
		var x0: float = float(z_arr[1])
		var x1: float = float(z_arr[2])
		var z0: float = float(z_arr[3])
		var z1: float = float(z_arr[4])
		var min_y: float = float(z_arr[5])
		var step: float = float(z_arr[6]) / sqrt(scale_mult)
		var max_trees := int(round(float(z_arr[7]) * scale_mult))
		var max_rocks := int(round(float(z_arr[8]) * scale_mult))
		var big_skyline := bool(z_arr[9])

		# Gather ALL valid candidates across the whole mountain bbox first, then shuffle deterministically
		# so southern/tunnel-facing slopes get equal dense forest coverage instead of starving quota!
		var tree_cands: Array[Vector3] = [] # Vector3(px, pz, ty)
		var rock_cands: Array[Vector4] = [] # Vector4(px, pz, ty, ny)
		var z_cur := z0
		while z_cur <= z1:
			var x_cur := x0
			while x_cur <= x1:
				var px := x_cur + rng.randf_range(-step * 0.45, step * 0.45)
				var pz := z_cur + rng.randf_range(-step * 0.45, step * 0.45)
				var surface := _plant_surface(ground, px, pz)
				var ty := surface.x
				if ty >= min_y and not is_point_blocked(px, pz, excl_bits):
					var ny := surface.y
					var n_outcrop := sin(px * 0.017) * cos(pz * 0.019) + 0.5 * sin((px + pz) * 0.031)
					if (ny >= 0.58 and ny < 0.90) or n_outcrop > 0.58:
						rock_cands.append(Vector4(px, pz, ty, ny))
					if ny >= 0.70:
						tree_cands.append(Vector3(px, pz, ty))
				x_cur += step
			z_cur += step

		# Deterministic Fisher-Yates shuffle
		for idx in range(tree_cands.size() - 1, 0, -1):
			var sw := rng.randi_range(0, idx)
			var tmp := tree_cands[idx]
			tree_cands[idx] = tree_cands[sw]
			tree_cands[sw] = tmp
		for idx in range(rock_cands.size() - 1, 0, -1):
			var sw := rng.randi_range(0, idx)
			var tmp4 := rock_cands[idx]
			rock_cands[idx] = rock_cands[sw]
			rock_cands[sw] = tmp4

		var z_rocks := 0
		for rc in rock_cands:
			if z_rocks >= max_rocks:
				break
			var px := rc.x; var pz := rc.y; var ty := rc.z; var ny := rc.w
			var near_tunnel := is_point_blocked(px, pz, BIT_TUNNEL_ZONE)
			var is_big := (ny < 0.86) and rng.randf() < 0.36
			var r_mid := "rock_mountain_big" if is_big else ("rock_mountain_med" if rng.randf() < 0.58 else "rock_mountain_small")
			var r_sc := rng.randf_range(0.45, 0.96) if is_big else (rng.randf_range(0.85, 1.95) if r_mid == "rock_mountain_med" else rng.randf_range(0.95, 2.3))
			var r_rad := (9.5 if is_big else 2.8) * r_sc
			var r_sink := (2.6 if is_big else 0.7) * r_sc
			if near_tunnel and not is_safe_from_tunnels(px, pz, ty, r_rad, r_sink):
				continue
			var basis_r := Basis.from_euler(Vector3(rng.randf_range(-0.18, 0.18), rng.randf() * TAU, rng.randf_range(-0.18, 0.18))).scaled(Vector3(r_sc, r_sc * rng.randf_range(0.85, 1.18), r_sc))
			var col_r := Color(rng.randf_range(0.86, 1.06), rng.randf_range(0.84, 1.04), rng.randf_range(0.82, 1.02))
			_add_to_region(r_mid, Transform3D(basis_r, Vector3(px, ty - r_sink, pz)), col_r, r_rad, r_sink, r_rad * 1.1, "rock")
			z_rocks += 1
			rock_count += 1
			if z_rocks < max_rocks and rng.randf() < 0.42:
				var cx2 := px + rng.randf_range(-9.0, 9.0)
				var cz2 := pz + rng.randf_range(-9.0, 9.0)
				var ty2 := _plant_surface(ground, cx2, cz2).x
				if ty2 >= min_y and not is_point_blocked(cx2, cz2, excl_bits):
					if not is_point_blocked(cx2, cz2, BIT_TUNNEL_ZONE) or is_safe_from_tunnels(cx2, cz2, ty2, 2.6, 0.6):
						var s2 := rng.randf_range(0.8, 1.75)
						var b2 := Basis.from_euler(Vector3(rng.randf_range(-0.2, 0.2), rng.randf() * TAU, rng.randf_range(-0.2, 0.2))).scaled(Vector3(s2, s2 * 0.92, s2))
						_add_to_region("rock_mountain_small", Transform3D(b2, Vector3(cx2, ty2 - 0.35 * s2, cz2)), col_r, 2.2 * s2, 0.35 * s2, 3.0 * s2, "rock")
						z_rocks += 1
						rock_count += 1

		var z_trees := 0
		for tc in tree_cands:
			if z_trees >= max_trees:
				break
			var px := tc.x; var pz := tc.y; var ty := tc.z
			var near_tunnel := is_point_blocked(px, pz, BIT_TUNNEL_ZONE)
			var roll := rng.randf()
			var mid := "tree_evergreen"
			var sc := 1.0
			var sink := 0.35
			var rad := 3.2
			var h_est := 14.0
			var is_bush := false
			# Reserve tall pines for occasional breaks in the lower evergreen canopy.
			if big_skyline:
				if roll < 0.29:
					mid = "tree_pine_chn"
					sc = rng.randf_range(0.78, 1.18)
					sink = 0.30 * sc
					rad = 3.8 * sc * 0.52
					h_est = 16.8 * sc
				elif roll < 0.84:
					mid = "tree_evergreen"
					sc = rng.randf_range(1.54, 2.55)
					sink = 0.28 * sc
					rad = 2.6 * sc * 0.55
					h_est = 6.5 * sc
				else:
					is_bush = true
					mid = "bush_b" if rng.randf() < 0.5 else "bush_d"
					sc = rng.randf_range(1.4, 2.5)
					sink = 0.18 * sc
					rad = 1.6 * sc
					h_est = 3.4 * sc
			elif roll < 0.16:
				mid = "tree_pine_chn"
				sc = rng.randf_range(0.67, 1.04)
				sink = 0.30 * sc
				rad = 3.8 * sc * 0.52
				h_est = 16.8 * sc
			elif roll < 0.78:
				mid = "tree_evergreen"
				sc = rng.randf_range(1.24, 2.31)
				sink = 0.26 * sc
				rad = 2.6 * sc * 0.55
				h_est = 6.5 * sc
			elif roll < 0.85:
				mid = "tree_green"
				sc = rng.randf_range(1.0, 1.55)
				sink = 0.20 * sc
				rad = 3.0 * sc * 0.55
				h_est = 9.9 * sc
			elif roll < 0.89:
				mid = "tree_pink"
				sc = rng.randf_range(0.9, 1.4)
				sink = 0.20 * sc
				rad = 2.8 * sc * 0.55
				h_est = 9.9 * sc
			else:
				is_bush = true
				mid = "bush_b" if rng.randf() < 0.5 else "bush_d"
				sc = rng.randf_range(1.25, 2.25)
				sink = 0.18 * sc
				rad = 1.6 * sc
				h_est = 3.4 * sc

			if near_tunnel and not is_safe_from_tunnels(px, pz, ty, rad, sink):
				continue
			var yaw := rng.randf() * TAU
			var tilt := Vector3(rng.randf_range(-0.06, 0.06), yaw, rng.randf_range(-0.06, 0.06))
			var b_t := Basis.from_euler(tilt).scaled(Vector3(sc * rng.randf_range(0.9, 1.14), sc, sc * rng.randf_range(0.9, 1.14)))
			var col_t := (
				Color(rng.randf_range(0.88, 1.08), rng.randf_range(0.86, 1.04), rng.randf_range(0.88, 1.04))
				if mid == "tree_pink"
				else Color(rng.randf_range(0.76, 1.08), rng.randf_range(0.84, 1.12), rng.randf_range(0.72, 0.98))
			)
			_add_to_region(mid, Transform3D(b_t, Vector3(px, ty - sink, pz)), col_t, rad, sink, h_est, "bush" if is_bush else "tree")
			z_trees += 1
			if is_bush:
				bush_count += 1
			else:
				tree_count += 1

	# Urban parks & low-elevation green spaces (replacing old SphereMesh lollipop trees)
	var park_budget := int(round(480.0 * scale_mult))
	var park_added := 0
	for pk_var in _world.overview.get("parks", []):
		if park_added >= park_budget:
			break
		var pts := _to_vec2_array((pk_var as Dictionary).get("pts", []))
		if pts.size() < 3:
			continue
		var bb := Rect2(pts[0], Vector2.ZERO)
		for p in pts:
			bb = bb.expand(p)
		var area_est := bb.size.x * bb.size.y * 0.6
		var cnt := clampi(int(area_est / 2200.0), 3, 28)
		for _i in range(cnt):
			if park_added >= park_budget:
				break
			var px := rng.randf_range(bb.position.x, bb.end.x)
			var pz := rng.randf_range(bb.position.y, bb.end.y)
			if not Geometry2D.is_point_in_polygon(Vector2(px, pz), pts):
				continue
			if is_point_blocked(px, pz, excl_bits):
				continue
			var surface := _plant_surface(ground, px, pz)
			var ty := surface.x
			if ty < 0.8 or surface.y < 0.85:
				continue
			if is_point_blocked(px, pz, BIT_TUNNEL_ZONE) and not is_safe_from_tunnels(px, pz, ty, 3.0, 0.25):
				continue
			var roll := rng.randf()
			var mid := "tree_green" if roll < 0.42 else ("tree_palm" if roll < 0.66 else ("tree_evergreen" if roll < 0.82 else ("tree_pink" if roll < 0.92 else "bush_c")))
			var sc := rng.randf_range(1.15, 1.85) if mid == "tree_evergreen" else rng.randf_range(0.85, 1.28)
			var sink := 0.2 * sc
			var b_t := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(Vector3.ONE * sc)
			var col_t := Color(rng.randf_range(0.84, 1.08), rng.randf_range(0.88, 1.10), rng.randf_range(0.80, 1.02))
			_add_to_region(mid, Transform3D(b_t, Vector3(px, ty - sink, pz)), col_t, 2.5 * sc, sink, 9.0 * sc, "tree")
			park_added += 1
			if mid == "bush_c":
				bush_count += 1
			else:
				tree_count += 1

	_stats["trees"] = tree_count
	_stats["bushes"] = bush_count
	_stats["rocks"] = rock_count
	return ground


func _build_trackside_props() -> void:
	if _track == null or _track.samples.is_empty():
		return
	if _track.is_stage_track:
		if _world.stage_scenery != null:
			_world.stage_scenery.prepare(self)
		return
	var samples := _track.samples
	var hw := _track.road_half_width
	var batches: Dictionary = {} # mid -> {xforms, colors}
	var rng := RandomNumberGenerator.new()
	rng.seed = 4096

	var add_static := func(mid: String, xf: Transform3D, col: Color, audit_r: float = 0.0, audit_h: float = 6.0, audit_k: String = "prop") -> void:
		if not _proto_parts.has(mid) or (_track != null and _track.at_open_junction(xf.origin, 2.0)):
			return
		if not batches.has(mid):
			batches[mid] = {"xforms": [] as Array[Transform3D], "colors": [] as Array[Color]}
		var e: Dictionary = batches[mid]
		(e["xforms"] as Array[Transform3D]).append(xf)
		(e["colors"] as Array[Color]).append(col)
		if audit_r > 0.0:
			_placed_audit_records.append({"pos": xf.origin, "radius": audit_r, "sink": 0.15, "height": audit_h, "kind": audit_k})

	var last_palm_yanwu := -999.0
	var last_east_palm := -999.0
	var last_east_land := -999.0
	var last_bus_stop := -999.0
	var last_flower := -999.0
	var last_bench := -999.0
	var bus_stop_count := 0

	for i in range(samples.size()):
		var s: Dictionary = samples[i]
		var cs := float(s["s"])
		var kind := str(s.get("kind", "open"))
		if kind == "tunnel" or kind == "ramp":
			continue
		var p := Vector3(float(s["x"]), float(s["y"]) + HuandaoTrackBuilder.TRACK_Y_OFFSET, float(s["z"]))
		var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
		var right := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()

		# 1. Yanwu Bridge land side (-r) coastal promenade palms + Twin Towers plaza framing
		if i <= 220:
			if cs - last_palm_yanwu >= 22.0:
				var off_l := 22.0 if (i >= 104 and i <= 126) else 20.5
				var px := p.x - right.x * off_l
				var pz := p.z - right.z * off_l
				if is_dry_ocean(px, pz) and not is_point_blocked(px, pz, BIT_BUILDING | BIT_WATER):
					var ty := _world.sample_terrain_y(px, pz)
					if absf(ty - p.y) < 12.0:
						var sc := rng.randf_range(0.96, 1.32)
						var b := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(Vector3.ONE * sc)
						add_static.call("tree_palm", Transform3D(b, Vector3(px, ty - 0.18, pz)), Color(rng.randf_range(0.9, 1.06), rng.randf_range(0.94, 1.08), rng.randf_range(0.86, 1.0)), 2.0, 12.0 * sc, "tree")
						last_palm_yanwu = cs
						# Plaza lamp & flowerbed around Twin Towers start line
						if i >= 100 and i <= 130 and (i % 3 == 0):
							var fx := p.x - right.x * 16.5
							var fz := p.z - right.z * 16.5
							if is_dry_ocean(fx, fz) and not is_point_blocked(fx, fz, BIT_BUILDING | BIT_WATER):
								var fty := _world.sample_terrain_y(fx, fz)
								add_static.call("flowerbed", Transform3D(Basis.looking_at(fwd, Vector3.UP).scaled(Vector3.ONE * 1.25), Vector3(fx, fty, fz)), Color.WHITE, 0.0, 2.0, "prop")
								var lx := p.x - right.x * 24.5
								var lz := p.z - right.z * 24.5
								if is_dry_ocean(lx, lz) and not is_point_blocked(lx, lz, BIT_BUILDING | BIT_WATER):
									add_static.call("park_lamp", Transform3D(Basis.looking_at(fwd, Vector3.UP), Vector3(lx, _world.sample_terrain_y(lx, lz), lz)), Color.WHITE, 0.0, 3.6, "prop")

		# 2. Open scenic sections: Zengcuo'an, Huandao East, Software Park II
		elif kind == "open":
			var hw_i := _track.get_sample_half_width(i)
			# Sea side (+r): Palm colonnade + flowerbeds + park benches
			if cs - last_east_palm >= 20.0:
				var sx := p.x + right.x * (hw_i + 5.5)
				var sz := p.z + right.z * (hw_i + 5.5)
				var sty := _world.sample_terrain_y(sx, sz)
				if is_dry_ocean(sx, sz) and not is_point_blocked(sx, sz, BIT_BUILDING | BIT_WATER) and is_safe_from_tunnels(sx, sz, sty, 2.2, 0.2):
					var sc := rng.randf_range(0.95, 1.35)
					var b := Basis.from_euler(Vector3(rng.randf_range(-0.04, 0.04), rng.randf() * TAU, rng.randf_range(-0.04, 0.04))).scaled(Vector3.ONE * sc)
					add_static.call("tree_palm", Transform3D(b, Vector3(sx, sty - 0.16, sz)), Color(rng.randf_range(0.88, 1.06), rng.randf_range(0.92, 1.08), rng.randf_range(0.84, 1.0)), 2.2, 12.0 * sc, "tree")
					last_east_palm = cs

			# Flowerbed planters between sea-side palms
			if cs - last_flower >= 40.0:
				var fx := p.x + right.x * (hw_i + 3.8)
				var fz := p.z + right.z * (hw_i + 3.8)
				var fty := _world.sample_terrain_y(fx, fz)
				if is_dry_ocean(fx, fz) and not is_point_blocked(fx, fz, BIT_BUILDING | BIT_WATER) and is_safe_from_tunnels(fx, fz, fty, 1.0, 0.1):
					add_static.call("flowerbed", Transform3D(Basis.looking_at(fwd, Vector3.UP).scaled(Vector3.ONE * 1.15), Vector3(fx, fty - 0.05, fz)), Color.WHITE, 0.0, 2.0, "prop")
					last_flower = cs

			# Promenade benches facing the sea along Huandao East
			if i >= 795 and i <= 1030 and cs - last_bench >= 90.0:
				var bx := p.x + right.x * (hw_i + 4.6)
				var bz := p.z + right.z * (hw_i + 4.6)
				var bty := _world.sample_terrain_y(bx, bz)
				if is_dry_ocean(bx, bz) and not is_point_blocked(bx, bz, BIT_BUILDING | BIT_WATER) and is_safe_from_tunnels(bx, bz, bty, 1.2, 0.0):
					var b_rot := Basis.looking_at(right, Vector3.UP)
					add_static.call("park_bench", Transform3D(b_rot, Vector3(bx, bty - 0.04, bz)), Color.WHITE, 0.0, 1.3, "prop")
					last_bench = cs

			# Land side (-r): alternating shade trees & flowering pink accents
			if cs - last_east_land >= 24.0:
				var lx := p.x - right.x * (hw_i + 6.5)
				var lz := p.z - right.z * (hw_i + 6.5)
				var lty := _world.sample_terrain_y(lx, lz)
				if is_dry_ocean(lx, lz) and not is_point_blocked(lx, lz, BIT_BUILDING | BIT_WATER) and is_safe_from_tunnels(lx, lz, lty, 2.6, 0.2):
					var r := rng.randf()
					var mid := "tree_palm" if r < 0.38 else ("tree_green" if r < 0.80 else "tree_pink")
					var sc := rng.randf_range(0.95, 1.35)
					var b := Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(Vector3.ONE * sc)
					var col := Color(rng.randf_range(0.90, 1.06), rng.randf_range(0.90, 1.08), rng.randf_range(0.86, 1.02))
					add_static.call(mid, Transform3D(b, Vector3(lx, lty - 0.16, lz)), col, 2.5, 10.0 * sc, "tree")
					last_east_land = cs

			# Bus stops on land side every ~430m along scenic open boulevard
			if bus_stop_count < 6 and cs - last_bus_stop >= 430.0 and ((i >= 382 and i <= 402) or (i >= 800 and i <= 1030) or (i >= 1142 and i <= 1185)):
				var bsx := p.x - right.x * (hw_i + 4.4)
				var bsz := p.z - right.z * (hw_i + 4.4)
				var bsty := _world.sample_terrain_y(bsx, bsz)
				if is_dry_ocean(bsx, bsz) and not is_point_blocked(bsx, bsz, BIT_BUILDING | BIT_WATER) and is_safe_from_tunnels(bsx, bsz, bsty, 4.0, 0.1):
					# Face bus stop toward the road center (+right)
					var bs_basis := Basis.looking_at(right, Vector3.UP)
					add_static.call("bus_stop", Transform3D(bs_basis, Vector3(bsx, bsty - 0.06, bsz)), Color.WHITE, 0.0, 4.6, "prop")
					last_bus_stop = cs
					bus_stop_count += 1

	var total_props := 0
	for mid_var in batches.keys():
		var mid: String = str(mid_var)
		var e: Dictionary = batches[mid]
		var xforms: Array[Transform3D] = e["xforms"]
		var colors: Array[Color] = e["colors"]
		for bi in range(xforms.size()):
			_add_to_region(mid, xforms[bi], colors[bi])
		total_props += xforms.size()
	_stats["trackside"] = total_props


func _build_beach_props() -> void:
	var beaches: Array = _world.overview.get("beaches", [])
	var batches: Dictionary = {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 8192

	var add_b := func(mid: String, xf: Transform3D, col: Color) -> void:
		if not _proto_parts.has(mid) or (_track != null and _track.at_open_junction(xf.origin, 2.0)):
			return
		if not batches.has(mid):
			batches[mid] = {"xforms": [] as Array[Transform3D], "colors": [] as Array[Color]}
		var e: Dictionary = batches[mid]
		(e["xforms"] as Array[Transform3D]).append(xf)
		(e["colors"] as Array[Color]).append(col)

	# Use ACTUAL rendered dry golden sandy strips inland of OSM tidal beach polygons!
	# Verified from ocean_mask + heightmap so 0 umbrellas/chairs spawn underwater.
	var beach_strips := [
		{"name": "baicheng", "rect": Rect2(-1990.0, 3062.0, 360.0, 96.0), "sets": 18, "lifeguards": 2, "palms": 18, "rocks": 10},
		{"name": "hulishan_east", "rect": Rect2(-820.0, 3335.0, 310.0, 95.0), "sets": 10, "lifeguards": 1, "palms": 10, "rocks": 8},
		{"name": "zengcuoan_south", "rect": Rect2(320.0, 3320.0, 320.0, 120.0), "sets": 10, "lifeguards": 1, "palms": 10, "rocks": 8},
		{"name": "huangcuo_yefeng", "rect": Rect2(840.0, 2080.0, 1450.0, 1180.0), "sets": 28, "lifeguards": 3, "palms": 22, "rocks": 12},
		{"name": "huizhan", "rect": Rect2(2360.0, 1260.0, 520.0, 680.0), "sets": 16, "lifeguards": 2, "palms": 14, "rocks": 8},
	]

	var track_hw := _track.road_half_width if _track != null else 11.0
	var total := 0
	var beach_detail: Dictionary = {}

	for cfg_var in beach_strips:
		var cfg: Dictionary = cfg_var
		var bname: String = str(cfg["name"])
		var bb: Rect2 = cfg["rect"]

		var placed_pts: Array[Vector2] = []
		var tries := 0
		var sets_done := 0
		while sets_done < int(cfg["sets"]) and tries < int(cfg["sets"]) * 50:
			tries += 1
			var px := rng.randf_range(bb.position.x, bb.end.x)
			var pz := rng.randf_range(bb.position.y, bb.end.y)
			var pv := Vector2(px, pz)
			if not (is_dry_ocean(px, pz) and is_dry_ocean(px + 4.0, pz) and is_dry_ocean(px - 4.0, pz) and is_dry_ocean(px, pz + 4.0) and is_dry_ocean(px, pz - 4.0)):
				continue
			var ty := _world.sample_terrain_y(px, pz)
			if ty < SEA_Y + 0.7 or ty > 5.4:
				continue
			if _track != null:
				var ci := _track.get_closest_sample_index(Vector3(px, ty, pz))
				var sp := _track.get_sample_pos(ci)
				if Vector2(px, pz).distance_to(Vector2(sp.x, sp.z)) < _track.get_sample_half_width(ci) + 9.0:
					continue
			if is_point_blocked(px, pz, BIT_BUILDING | BIT_ROAD | BIT_TUNNEL_ZONE):
				continue
			var too_close := false
			for q in placed_pts:
				if q.distance_squared_to(pv) < 13.0 * 13.0:
					too_close = true
					break
			if too_close:
				continue
			placed_pts.append(pv)

			var umb_mid := "beach_umbrella_red" if (sets_done % 2 == 0) else "beach_umbrella"
			var u_sc := 1.25 if umb_mid == "beach_umbrella_red" else 0.92
			var sea_yaw := rng.randf_range(-0.35, 0.35)
			add_b.call(umb_mid, Transform3D(Basis.from_euler(Vector3(0.0, sea_yaw, 0.0)).scaled(Vector3.ONE * u_sc), Vector3(px, ty - 0.06, pz)), Color.WHITE)
			total += 1
			for side_v in [-1.95, 1.95]:
				var side: float = float(side_v)
				var cx := px + side
				var cz := pz + 1.45
				var cty := _world.sample_terrain_y(cx, cz)
				add_b.call("beach_deckchair", Transform3D(Basis.from_euler(Vector3(0.0, sea_yaw + PI * 0.5, 0.0)).scaled(Vector3.ONE * 0.85), Vector3(cx, cty - 0.02, cz)), Color.WHITE)
				total += 1
			sets_done += 1
		beach_detail[bname] = sets_done

		var lg_done := 0
		var lg_tries := 0
		while lg_done < int(cfg["lifeguards"]) and lg_tries < 180:
			lg_tries += 1
			var lx := rng.randf_range(bb.position.x, bb.end.x)
			var lz := rng.randf_range(bb.position.y, bb.end.y)
			if not (is_dry_ocean(lx, lz) and is_dry_ocean(lx, lz - 5.0) and is_dry_ocean(lx, lz + 5.0)):
				continue
			var lty := _world.sample_terrain_y(lx, lz)
			if lty < SEA_Y + 0.9 or lty > 5.8:
				continue
			if _track != null:
				var ci := _track.get_closest_sample_index(Vector3(lx, lty, lz))
				var sp := _track.get_sample_pos(ci)
				if Vector2(lx, lz).distance_to(Vector2(sp.x, sp.z)) < track_hw + 9.0:
					continue
			if is_point_blocked(lx, lz, BIT_BUILDING | BIT_ROAD | BIT_TUNNEL_ZONE):
				continue
			add_b.call("lifeguard_chair", Transform3D(Basis.from_euler(Vector3(0.0, rng.randf_range(-0.3, 0.3), 0.0)).scaled(Vector3.ONE * 0.72), Vector3(lx, lty - 0.08, lz)), Color.WHITE)
			total += 1
			lg_done += 1

		var p_done := 0
		var p_tries := 0
		while p_done < int(cfg["palms"]) and p_tries < 260:
			p_tries += 1
			var tx := rng.randf_range(bb.position.x - 10.0, bb.end.x + 10.0)
			var tz := rng.randf_range(bb.position.y - 12.0, bb.end.y + 4.0)
			if not is_dry_ocean(tx, tz) or is_point_blocked(tx, tz, BIT_BUILDING | BIT_ROAD | BIT_TRACK | BIT_TUNNEL_ZONE):
				continue
			var tty := _world.sample_terrain_y(tx, tz)
			if tty < SEA_Y + 1.6 or tty > 9.5:
				continue
			var sc := rng.randf_range(0.92, 1.38)
			add_b.call("tree_palm", Transform3D(Basis.from_euler(Vector3(rng.randf_range(-0.07, 0.07), rng.randf() * TAU, rng.randf_range(-0.07, 0.07))).scaled(Vector3.ONE * sc), Vector3(tx, tty - 0.16, tz)), Color(rng.randf_range(0.88, 1.06), rng.randf_range(0.92, 1.08), rng.randf_range(0.84, 1.0)))
			total += 1
			p_done += 1

		var r_done := 0
		var r_tries := 0
		while r_done < int(cfg["rocks"]) and r_tries < 180:
			r_tries += 1
			var rx := rng.randf_range(bb.position.x - 10.0, bb.end.x + 10.0)
			var rz := rng.randf_range(bb.position.y - 10.0, bb.end.y + 6.0)
			if not is_dry_ocean(rx, rz) or is_point_blocked(rx, rz, BIT_BUILDING | BIT_ROAD | BIT_TRACK | BIT_TUNNEL_ZONE):
				continue
			var rty := _world.sample_terrain_y(rx, rz)
			if rty < SEA_Y + 0.5 or rty > 7.5:
				continue
			var rmid := "rock_coastal_a" if rng.randf() < 0.5 else "rock_coastal_b"
			var rsc := rng.randf_range(0.85, 1.75)
			add_b.call(rmid, Transform3D(Basis.from_euler(Vector3(0.0, rng.randf() * TAU, 0.0)).scaled(Vector3.ONE * rsc), Vector3(rx, rty - 0.25 * rsc, rz)), Color(rng.randf_range(0.86, 1.06), rng.randf_range(0.86, 1.04), rng.randf_range(0.82, 1.0)))
			total += 1
			r_done += 1

	for mid_var in batches.keys():
		var mid: String = str(mid_var)
		var e: Dictionary = batches[mid]
		var bxforms: Array[Transform3D] = e["xforms"]
		var bcolors: Array[Color] = e["colors"]
		for bi in range(bxforms.size()):
			_add_to_region(mid, bxforms[bi], bcolors[bi])
	_stats["beach"] = total
	_stats["beach_sets"] = beach_detail


func _build_boats(ground: TriangleMesh) -> void:
	var fish_xf: Array[Transform3D] = []
	var speed_xf: Array[Transform3D] = []
	var moorings := PackedVector2Array()
	var rng := RandomNumberGenerator.new()
	rng.seed = 12345

	# Keep room for two full-length hulls and their wavelets at any heading.
	var reserve_berth := func(point: Vector2) -> bool:
		for other in moorings:
			if point.distance_squared_to(other) < 40.0 * 40.0:
				return false
		moorings.append(point)
		return true

	var try_place_boat := func(x: float, z: float, yaw: float, is_fish: bool, sc: float = 1.0) -> bool:
		# Beach fills and road embankments in the rendered DEM can extend past
		# the water mask. Reuse the planting mesh and test the hull footprint.
		for offset: Vector2 in [Vector2.ZERO, Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			var p := Vector2(x, z) + offset * (16.0 * maxf(sc, 1.0))
			if is_dry_ocean(p.x, p.y):
				return false
			if ground != null and _plant_surface(ground, p.x, p.y).x > SEA_Y:
				return false
		var y_base := (SEA_Y - 1.35 * sc) if is_fish else (SEA_Y - 0.72 * sc)
		var b := Basis.from_euler(Vector3(rng.randf_range(-0.02, 0.02), yaw, rng.randf_range(-0.02, 0.02))).scaled(Vector3.ONE * sc)
		if not reserve_berth.call(Vector2(x, z)):
			return false
		if is_fish:
			fish_xf.append(Transform3D(b, Vector3(x, y_base, z)))
		else:
			speed_xf.append(Transform3D(b, Vector3(x, y_base, z)))
		return true

	if _track != null and not _track.is_stage_track and _track.samples.size() > 1170:
		var samples := _track.samples
		# 1. Yanwu Bridge offshore sea (+r = 115..320m) — immediately visible from start!
		for i_var in [18, 42, 68, 92, 110, 128, 146, 166, 184, 202, 214, 155]:
			var i: int = int(i_var)
			var s: Dictionary = samples[i]
			var off := rng.randf_range(115.0, 290.0)
			var bx := float(s["x"]) + float(s["rx"]) * off
			var bz := float(s["z"]) + float(s["rz"]) * off
			var yaw := atan2(float(s["fx"]), float(s["fz"])) + rng.randf_range(-0.35, 0.35)
			var is_fish: bool = (i % 3 != 0)
			var sc := rng.randf_range(0.88, 1.15) if is_fish else rng.randf_range(0.95, 1.25)
			try_place_boat.call(bx, bz, yaw, is_fish, sc)

		# 2. Huandao East offshore sea (+r = 320..920m)
		for i_var in [805, 840, 880, 920, 955, 990, 1025, 1065, 1110, 1165]:
			var i: int = int(i_var)
			var s: Dictionary = samples[i]
			for off_var in [280.0, 460.0, 660.0, 840.0]:
				var off: float = float(off_var)
				var bx: float = float(s["x"]) + float(s["rx"]) * (off + rng.randf_range(-30.0, 40.0))
				var bz: float = float(s["z"]) + float(s["rz"]) * (off + rng.randf_range(-30.0, 40.0))
				var yaw := atan2(float(s["fx"]), float(s["fz"])) + rng.randf_range(-0.4, 0.4)
				var is_fish := (rng.randf() < 0.45)
				if try_place_boat.call(bx, bz, yaw, is_fish, rng.randf_range(0.9, 1.25)):
					break
	else:
		# Coordinate-based harbor boats along Yanwu Bridge / Gulangyu channel for all 8 stages
		for _b in range(18):
			var bx := rng.randf_range(-2980.0, -1480.0)
			var bz := rng.randf_range(2150.0, 3420.0)
			try_place_boat.call(bx, bz, rng.randf() * TAU, rng.randf() < 0.65, rng.randf_range(0.88, 1.20))

	# 3. Wuyuan Bay yacht / speedboat cluster
	for _k in range(10):
		var bx := rng.randf_range(2220.0, 2540.0)
		var bz := rng.randf_range(-2580.0, -2120.0)
		try_place_boat.call(bx, bz, rng.randf() * TAU, false, rng.randf_range(0.85, 1.15))

	# 4. Yundang Lake (lakes[9]) calm speedboats
	var lakes: Array = _world.overview.get("lakes", [])
	var lake_y := XiamenWorldManager.LAKE_SURFACE
	if lakes.size() > 9:
		lake_y = float(lakes[9].get("water_y", lake_y)) + 9 * XiamenWorldManager.LAKE_LAYER_STEP
		var lpts := _to_vec2_array((lakes[9] as Dictionary).get("pts", []))
		if lpts.size() >= 3:
			var lbb := Rect2(lpts[0], Vector2.ZERO)
			for p in lpts:
				lbb = lbb.expand(p)
			var done := 0
			var tries := 0
			while done < 4 and tries < 100:
				tries += 1
				var lx := rng.randf_range(lbb.position.x, lbb.end.x)
				var lz := rng.randf_range(lbb.position.y, lbb.end.y)
				var center := Vector2(lx, lz)
				var clear := true
				for offset: Vector2 in [Vector2.ZERO, Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
					if not Geometry2D.is_point_in_polygon(center + offset * 10.0, lpts):
						clear = false
						break
				if not clear or not reserve_berth.call(center):
					continue
				var yaw := rng.randf() * TAU
				speed_xf.append(Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * 0.55), Vector3(lx, lake_y - 0.40, lz)))
				done += 1

	# All moored hulls in a cell share a single two-triangle waterline mesh.
	var ripples := _quality != "low" and not OS.has_feature("web")
	if ripples:
		var waterline := ShaderMaterial.new()
		waterline.shader = preload("res://shaders/xiamen_waterline.gdshader")
		_proto_parts["waterline"] = [{
			"mesh": PlaneMesh.new(), "mat": waterline, "xform": Transform3D.IDENTITY, "is_foliage": false
		}]
	for mid in ["boat_fishing", "boat_speedboat"]:
		if not _proto_parts.has(mid):
			continue
		var fishing: bool = mid == "boat_fishing"
		for xf: Transform3D in (fish_xf if fishing else speed_xf):
			_add_to_region(mid, xf, Color.WHITE)
			if ripples:
				# Fishing boats run along local X, speedboats along Z. Keep
				# the wavelets horizontal even when the boat is heeled.
				var axis := xf.basis.x if fishing else xf.basis.z
				var scale := axis.length()
				axis.y = 0.0
				var size := Vector3(5.2, 1.0, 16.0) if fishing else Vector3(3.2, 1.0, 9.6)
				var basis := Basis.looking_at(axis, Vector3.UP).scaled_local(size * scale)
				var pos := xf.origin
				pos.y = (lake_y if pos.y > SEA_Y else SEA_Y) + 0.035
				_add_to_region("waterline", Transform3D(basis, pos), Color.WHITE)
	_stats["boats"] = fish_xf.size() + speed_xf.size()
	if not fish_xf.is_empty():
		_stats["sample_boat"] = [fish_xf[0].origin.x, fish_xf[0].origin.y, fish_xf[0].origin.z]


func _build_curated_landmarks_and_buildings() -> void:
	var placed := 0

	# 1. Coastal lighthouses (0.50-0.55x scale = ~31-34m tall)
	var lh_candidates := [
		[Vector2(-795.0, 3380.0), 0.52, 0.0],   # Near Hulishan eastern headland
		[Vector2(-2835.0, 2605.0), 0.55, 0.8],  # Opposite harbor / Gulangyu channel point
		[Vector2(2645.0, -2440.0), 0.48, 2.2],  # Wuyuan Bay eastern breakwater
	]
	for item in lh_candidates:
		var pos: Vector2 = item[0]
		var sc: float = float(item[1])
		if is_dry_ocean(pos.x, pos.y) and not is_point_blocked(pos.x, pos.y, BIT_ROAD | BIT_TRACK):
			if _spawn_glb_node("lighthouse", Vector3(pos.x, _world.sample_terrain_y(pos.x, pos.y) - 0.6, pos.y), float(item[2]), sc, false):
				placed += 1

	# 2. Chinese pavilions on scenic hilltops (Wulaofeng / Xianyue)
	var pav_candidates := [
		[Vector2(-1155.0, 2675.0), 0.95, 0.3],
		[Vector2(-1015.0, -275.0), 1.0, 1.1],
	]
	for item in pav_candidates:
		var pos: Vector2 = item[0]
		if is_dry_ocean(pos.x, pos.y) and not is_point_blocked(pos.x, pos.y, BIT_TRACK | BIT_ROAD | BIT_TUNNEL_ZONE):
			if _spawn_glb_node("bldg_chn_pavilion", Vector3(pos.x, _world.sample_terrain_y(pos.x, pos.y) - 1.5, pos.y), float(item[2]), float(item[1]), true):
				placed += 1

	# 3. Curated A8 coastal hotels, white highrises, & traditional houses (strictly zero overlap!)
	var bldg_candidates := [
		# Yanwu inland greenbelt north of Twin Towers
		["bldg_coastal_hotel", Vector2(-2320.0, 2410.0), 0.82, -0.5, 42.0],
		["bldg_highrise_white", Vector2(-2240.0, 2540.0), 0.92, 0.6, 24.0],
		# Zengcuo'an / Baicheng foothill heritage houses
		["bldg_chn_house", Vector2(-1320.0, 2920.0), 0.90, 0.1, 16.0],
		["bldg_chn_house", Vector2(-560.0, 2920.0), 0.88, -0.2, 16.0],
		["bldg_chn_house", Vector2(-430.0, 2945.0), 0.92, 0.4, 16.0],
		# Huandao East / Convention / Guanyinshan skyline accents
		["bldg_coastal_hotel", Vector2(1460.0, 1980.0), 0.88, -0.35, 44.0],
		["bldg_highrise_white", Vector2(1680.0, 1960.0), 1.05, 0.0, 26.0],
		["bldg_coastal_hotel", Vector2(1980.0, 1790.0), 0.92, 0.72, 46.0],
		["bldg_highrise_white", Vector2(2235.0, 1520.0), 0.98, 0.95, 25.0],
		["bldg_highrise_white", Vector2(2525.0, 790.0), 1.08, 1.15, 26.0],
		# Wuyuan Bay resort anchors
		["bldg_coastal_hotel", Vector2(2260.0, -1960.0), 0.85, 0.2, 44.0],
		["bldg_highrise_white", Vector2(2680.0, -2140.0), 1.0, -0.4, 25.0],
	]

	for bc in bldg_candidates:
		var mid: String = str(bc[0])
		var pos: Vector2 = bc[1]
		var sc: float = float(bc[2])
		var yaw: float = float(bc[3])
		var rad: float = float(bc[4]) * sc
		if not is_dry_ocean(pos.x, pos.y):
			continue
		if is_point_blocked(pos.x, pos.y, BIT_TRACK | BIT_ROAD | BIT_TUNNEL_ZONE | BIT_BEACH | BIT_WATER):
			continue
		if not _is_clear_of_bldg_circles(pos.x, pos.y, rad):
			continue
		var ty := _world.sample_terrain_y(pos.x, pos.y)
		if _sample_terrain_ny(pos.x, pos.y) < 0.86:
			continue
		if _spawn_glb_node(mid, Vector3(pos.x, ty - 2.0, pos.y), yaw, sc, true):
			_bldg_circles.append(Vector3(pos.x, pos.y, rad))
			placed += 1

	_stats["curated_buildings"] = placed


func _spawn_glb_node(mid: String, pos: Vector3, yaw: float, sc: float, cast_shadow: bool) -> bool:
	if not _proto_parts.has(mid):
		return false
	var holder := Node3D.new()
	holder.name = "Hero_%s" % mid
	holder.position = pos
	holder.rotation.y = yaw
	holder.scale = Vector3.ONE * sc
	var parts: Array = _proto_parts[mid]
	for p_var in parts:
		var p: Dictionary = p_var
		var mi := MeshInstance3D.new()
		mi.mesh = p["mesh"] as Mesh
		mi.material_override = p["mat"] as Material
		mi.transform = p["xform"] as Transform3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visibility_range_end = VIS_END_FAR
		mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		holder.add_child(mi)
	_landmark_root.add_child(holder)
	return true


class RegionBatch:
	var node := Node3D.new()
	var key: Vector2i
	var models: Array
	var cursor := 0
	var roadside: SurfaceTool
	var road_cursor := 0


func _instantiate_region(rk: Vector2i, deadline := 0) -> void:
	var batch := RegionBatch.new()
	batch.key = rk
	batch.models = _region_data[rk].keys()
	batch.node.name = "ScatterRegion_%d_%d" % [rk.x, rk.y]
	# Parent immediately for cleanup on warp/exit, but reveal the complete cell at once.
	batch.node.hide()
	_region_root.add_child(batch.node)
	_loaded_regions[rk] = batch.node
	if not _advance_region(batch, deadline):
		_region_batch = batch


func _advance_region(batch: RegionBatch, deadline: int) -> bool:
	var bucket: Dictionary = _region_data[batch.key]
	while batch.cursor < batch.models.size():
		if deadline and Time.get_ticks_usec() >= deadline:
			return false
		var mid := str(batch.models[batch.cursor])
		batch.cursor += 1
		var entry: Dictionary = bucket[mid]
		var vis_end := VIS_END_FAR if (mid == "tree_pine_chn" or mid == "rock_mountain_big" or mid == "tree_evergreen") else VIS_END_NEAR
		if mid == "waterline":
			vis_end = 380.0
		if mid.begins_with("bush_") or mid.begins_with("plant_") or mid in ["flowerbed", "park_bench"]:
			vis_end = 240.0 if _quality == "low" or OS.has_feature("web") else 350.0
		# Use the existing short-range sun cascade for trunks and crowns on desktop.
		var shadow := mid.begins_with("tree_") and _quality != "low" and not OS.has_feature("web")
		_emit_proto_multimesh(batch.node, mid, entry["xforms"], entry["colors"], vis_end, shadow)
	if _world.stage_scenery != null and not _world.stage_scenery.advance_region(batch, deadline):
		return false
	batch.node.show()
	return true


func _uses_instance_color(mid: String) -> bool:
	return mid.begins_with("tree_") or mid.begins_with("bush_") or mid.begins_with("rock_") or mid == "beach_umbrella"


func _emit_proto_multimesh(
	parent: Node3D,
	mid: String,
	xforms: Array[Transform3D],
	colors: Array[Color],
	vis_end: float,
	cast_shadow: bool
) -> void:
	if xforms.is_empty() or not _proto_parts.has(mid):
		return
	var use_col := (colors.size() == xforms.size()) and _uses_instance_color(mid)
	var palette := Color(0.56, 0.60, 0.55) if mid.begins_with("bush_") else Color.WHITE
	var parts: Array = _proto_parts[mid]
	var distant := _distant_trees.has(mid)
	var switch_at := 0.0
	var bounds := AABB()
	if distant:
		# Both ranges must measure from the same point. Include the region's
		# radius so no tree close to the camera ever switches to a card.
		var local: AABB = _distant_trees[mid].xform * _distant_trees[mid].mesh.get_aabb()
		for part in parts:
			local = local.merge(part.xform * part.mesh.get_aabb())
		bounds = xforms[0] * local
		for xf in xforms:
			bounds = bounds.merge(xf * local)
		# Keep all full trees inside the 150 m maximum shadow distance. Low
		# quality and Web skip tree shadows and can switch a little earlier.
		var near_distance := 160.0 if cast_shadow else 110.0
		switch_at = near_distance + bounds.size.length() * 0.5
	for pi in range(parts.size() + int(distant)):
		var far_tree := pi == parts.size()
		var p: Dictionary = _distant_trees[mid] if far_tree else parts[pi]
		var part_xf: Transform3D = p["xform"]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = use_col
		mm.mesh = p["mesh"] as Mesh
		mm.instance_count = xforms.size()
		for i in range(xforms.size()):
			var xf := xforms[i] * part_xf
			mm.set_instance_transform(i, xf)
			if use_col:
				mm.set_instance_color(i, colors[i] * palette)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = mid + "_far" if far_tree else "%s_p%d" % [mid, pi]
		mmi.multimesh = mm
		if distant:
			mmi.custom_aabb = bounds
		if not far_tree and p.is_foliage:
			# Preserve the near silhouette, but let the imported branch LODs
			# take over before the whole region switches to crossed cards.
			mmi.lod_bias = 0.34
		mmi.material_override = p["mat"] as Material
		if far_tree or not cast_shadow:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mmi.visibility_range_begin = switch_at if far_tree else 0.0
		mmi.visibility_range_end = switch_at if distant and not far_tree else vis_end
		parent.add_child(mmi)


func _pos_to_region(pos: Vector3) -> Vector2i:
	return Vector2i(int(floor(pos.x / REGION_CELL)), int(floor(pos.z / REGION_CELL)))


func _sort_region_queue(center: Vector2i) -> void:
	_region_queue.sort_custom(
		func(a: Vector2i, b: Vector2i) -> bool:
			var da := (a.x - center.x) * (a.x - center.x) + (a.y - center.y) * (a.y - center.y)
			var db := (b.x - center.x) * (b.x - center.x) + (b.y - center.y) * (b.y - center.y)
			return da < db
	)


func _to_vec2_array(raw_pts: Array) -> PackedVector2Array:
	var arr := PackedVector2Array()
	arr.resize(raw_pts.size())
	for i in range(raw_pts.size()):
		var pt: Array = raw_pts[i]
		arr[i] = Vector2(float(pt[0]), float(pt[1]))
	return arr
