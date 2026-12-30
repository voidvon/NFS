class_name HuandaoTrackBuilder
extends Node3D

const RoadPotholes := preload("res://scripts/road_potholes.gd")
const RoadLamps := preload("res://scripts/road_lamps.gd")
const RoadObstacles := preload("res://scripts/road_obstacles.gd")

const TRACK_JSON_PATH: String = "res://resources/xiamen/huandao_main_track.json"
const STAGE_NETWORK_JSON_PATH: String = "res://resources/xiamen/xiamen_track_network.json"
const DRIVE_AREA_PATH := "res://resources/xiamen/xiamen_drive_area.bin"
const ENV_TEX_DIR: String = "res://assets/textures/env"
const ENV_MODEL_DIR: String = "res://assets/models/env"
const TRACK_PROP_IDS: Array[String] = [
	"race_barrier_concrete",
	"race_barrier_fence",
	"race_banner_chn",
]
const SEA_Y: float = -1.6
const TRACK_Y_OFFSET: float = 0.18  # Keeps main corridor cleanly above all city road layers
const CURB_WIDTH := 1.4
const CURB_HEIGHT := 0.06
const GUARDRAIL_LAYER := 1 << 2
const CHEVRON_SIZE := Vector3(5.4, 2.65, 0.16)
const CHEVRON_HEIGHT := 2.95
const CHEVRON_MIN_TURN := deg_to_rad(35.0)
const START_SAMPLE_IDX: int = 46  # Yanwu Bridge scenic start (full Twin Towers view ahead)
const TWIN_TOWERS_GANTRY_IDX: int = 114  # Twin Towers plaza gantry & race furniture (clear of overpass)
# Keep the original landmark indices in 12 m units. The 1:1 alignment
# samples the same route every 6 m, including the scenic start and gantry.
const ROUTE_START_IDX := START_SAMPLE_IDX * 2
const ROUTE_GANTRY_IDX := TWIN_TOWERS_GANTRY_IDX * 2

const FINISH_SAMPLE_IDX_OFFSET: int = 16
const TUNNEL_CLEAR_HEIGHT: float = 7.4
const TUNNEL_ARCH_SEGS: int = 8

var track_data: Dictionary = {}
var samples: Array = []
var tunnels: Array = []
# Shared with the streaming world. Removing a cell also retires its light sites.
const TunnelCell := preload("res://scripts/xiamen_radar_cell.gd")
var city_cells: Dictionary[Vector2i, TunnelCell] = {}
var _bg_tunnel_samples: Array = []
var _bg_tunnels: Array = []
var waypoints: Array = []
var excluded_way_ids: Dictionary = {}  # int -> true
var total_length_m: float = 0.0
var road_half_width: float = 11.0
var route_polyline_2d: PackedVector2Array = PackedVector2Array()
var route_bounds_2d: Rect2 = Rect2(-6400.0, -7800.0, 14000.0, 15600.0)
var start_sample_idx: int = ROUTE_START_IDX
var finish_sample_idx: int = 0
var start_gantry_title: String = "起点 · 演武大桥（双子塔）"
var finish_gantry_title: String = "终点 · 软件园二期"
var stage_meta: Dictionary = {}
var _map_stages: Array[Dictionary] = []
var _stage_grid: Dictionary = {}  # 40 m cells. All open race roads, or just the current race.
var _free_roam_routes: Array[PackedVector3Array] = []
var _free_roam_route_hws: Array[PackedFloat32Array] = []
var _free_roam_route_grid: Dictionary = {}  # 40 m cells -> PackedInt32Array of (route_idx << 16) | pt_idx
var stage_clear_hw := 0.0
var stage_edges: Dictionary = {}  # Canonical direction, independent of race start and reversal.
var is_stage_track: bool = false
var has_drive_area := false
var street_aprons: Dictionary = {}  # Chunk segment -> [replaced spans, [vertex, height] pairs]
var street_joins: Dictionary = {}  # Original way -> X, deck Y, Z, opening radius
var _street_cells: Dictionary = {}
var _overpass_cells: Dictionary = {}
const SAMPLE_BLOCK := 64
var _sample_bounds: Array[Rect2] = []
var lamp_indices := PackedInt32Array()
var curve_boards: Array[Transform3D] = []  # Keep the survey for sight-line clearance.
var _race_blocks := PackedByteArray()
var flight_strips := preload("res://scripts/flight_strips.gd").new()
var potholes := RoadPotholes.new()
var obstacles: RoadObstacles = null

var _mats: Dictionary = {}
var _prop_protos: Dictionary = {}  # id -> Array[Dictionary{mesh, xform, mat}]
var _pending_prop_loads: Dictionary = {}
var _night_flares: Array[MultiMeshInstance3D] = []
var _night_flare_mat: StandardMaterial3D
var _tunnel_flare_mat: StandardMaterial3D
var _tunnel_guide_mat: StandardMaterial3D
var _tunnel_light_positions: PackedVector3Array = PackedVector3Array()
var _tunnel_omni_pool: Array[OmniLight3D] = []
var _lights_factor: float = 0.0
var _rain_wetness: float = 0.0
var _rain_ripple_strength: float = 0.55

# One bounded set of projected lights shared by all drivable road surfaces.
const MAX_LIGHT_CARS := 6
var light_cars: Array[ArcadeCar] = []
var _light_origins := PackedVector4Array()
var _light_axes := PackedVector4Array()
var _car_half_extents := PackedVector2Array()
var _road_materials: Array[ShaderMaterial] = []
var _light_count := 0


func preload_track_assets_async() -> void:
	for pid in TRACK_PROP_IDS:
		var path := "%s/%s.glb" % [ENV_MODEL_DIR, pid]
		if not _prop_protos.has(pid) and ResourceLoader.exists(path):
			if ResourceLoader.load_threaded_request(path, "PackedScene") == OK:
				_pending_prop_loads[pid] = path
	while not _pending_prop_loads.is_empty():
		var done: Array[String] = []
		for pid_var in _pending_prop_loads.keys():
			var pid: String = str(pid_var)
			var path: String = str(_pending_prop_loads[pid])
			var st := ResourceLoader.load_threaded_get_status(path)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				var res := ResourceLoader.load_threaded_get(path)
				if res is PackedScene:
					_register_track_prop(pid, res as PackedScene)
				done.append(pid)
			elif (
				st == ResourceLoader.THREAD_LOAD_FAILED
				or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE
			):
				done.append(pid)
		for pid in done:
			_pending_prop_loads.erase(pid)
		if not _pending_prop_loads.is_empty():
			await get_tree().process_frame


func _ensure_track_props_loaded() -> void:
	for pid in TRACK_PROP_IDS:
		if _prop_protos.has(pid):
			continue
		var path := "%s/%s.glb" % [ENV_MODEL_DIR, pid]
		if ResourceLoader.exists(path):
			var res := load(path)
			if res is PackedScene:
				_register_track_prop(pid, res as PackedScene)


func _register_track_prop(pid: String, scene: PackedScene) -> void:
	var root := scene.instantiate()
	if root == null:
		return
	var parts: Array[Dictionary] = []
	_collect_prop_parts(root, Transform3D.IDENTITY, pid, parts)
	root.free()
	if not parts.is_empty():
		_prop_protos[pid] = parts


func _collect_prop_parts(
	node: Node, parent_xf: Transform3D, pid: String, out: Array[Dictionary]
) -> void:
	var cur_xf := parent_xf
	if node is Node3D:
		cur_xf = parent_xf * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var surfaces := mi.mesh.get_surface_count()
			for si in range(surfaces):
				# Keep the imported index LODs and compressed vertex buffers.
				var sm := mi.mesh
				if surfaces > 1:
					var arr := mi.mesh.surface_get_arrays(si)
					if arr.is_empty():
						continue
					var single := ArrayMesh.new()
					single.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
					sm = single
				var raw_mat := mi.get_surface_override_material(si)
				if raw_mat == null:
					raw_mat = mi.mesh.surface_get_material(si)
				var mat: Material
				if raw_mat is BaseMaterial3D:
					var dup := (raw_mat as BaseMaterial3D).duplicate() as StandardMaterial3D
					dup.texture_filter = (
						BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
					)
					if pid == "race_banner_chn":
						dup.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
						dup.alpha_scissor_threshold = 0.42
						dup.cull_mode = BaseMaterial3D.CULL_DISABLED
						dup.roughness = 0.78
					else:
						dup.roughness = maxf(dup.roughness, 0.58)
					mat = dup
				else:
					mat = _mats.get("steel", StandardMaterial3D.new())
				out.append({"mesh": sm, "xform": cur_xf, "mat": mat})
	for child in node.get_children():
		_collect_prop_parts(child, cur_xf, pid, out)


func _prop_cells(xforms: Array[Transform3D]) -> Dictionary:
	# A single route-wide MultiMesh always intersects the camera. Group nearby
	# props in world space so even folded routes and parallel roads cull well.
	var cells := {}
	for xf in xforms:
		var key := Vector2i(floori(xf.origin.x / 360.0), floori(xf.origin.z / 360.0))
		if not cells.has(key):
			cells[key] = [] as Array[Transform3D]
		cells[key].append(xf)
	return cells


func _emit_prop_multimesh(
	node_name: String, pid: String, xforms: Array[Transform3D], cast_shadow: bool
) -> bool:
	if xforms.is_empty() or not _prop_protos.has(pid):
		return false
	var cells := _prop_cells(xforms)
	var distance := 640.0 if GameState.get_scatter_quality() == "low" else 850.0
	var parts: Array = _prop_protos[pid]
	for pi in range(parts.size()):
		var p: Dictionary = parts[pi]
		var part_xf: Transform3D = p["xform"]
		var mat: Material = p["mat"]
		for key: Vector2i in cells:
			var group: Array[Transform3D] = cells[key]
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = p["mesh"] as Mesh
			mm.instance_count = group.size()
			for i in group.size():
				mm.set_instance_transform(i, group[i] * part_xf)
			var mmi := MultiMeshInstance3D.new()
			mmi.name = "%s_p%d_%d_%d" % [node_name, pi, key.x, key.y]
			mmi.multimesh = mm
			mmi.material_override = mat
			mmi.visibility_range_end = distance
			mmi.visibility_range_end_margin = 35.0
			if not cast_shadow:
				mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mmi)
	return true


func build_track() -> void:
	is_stage_track = false
	stage_meta = {}
	stage_edges.clear()
	_bg_tunnel_samples.clear()
	_bg_tunnels.clear()
	start_sample_idx = ROUTE_START_IDX
	start_gantry_title = "起点 · 演武大桥（双子塔）"
	finish_gantry_title = "终点 · 软件园二期"
	_load_data()
	if samples.size() < 4:
		push_warning("HuandaoTrackBuilder: insufficient samples")
		return
	finish_sample_idx = clampi(samples.size() - FINISH_SAMPLE_IDX_OFFSET, 0, samples.size() - 1)
	_init_materials()
	_ensure_track_props_loaded()
	var barriers := _race_barrier_samples()
	lamp_indices = _collect_lamp_indices(barriers)
	_build_road_curbs_and_colliders()
	_build_bridge_piers()
	_build_race_furniture(barriers)
	_build_start_and_finish_gantries()
	flight_strips.build(self)
	_build_road_obstacles()


func build_stage_track(stage_id: String, road_only: bool = false) -> bool:
	is_stage_track = true
	tunnels.clear()
	_bg_tunnel_samples.clear()
	_bg_tunnels.clear()
	waypoints.clear()
	excluded_way_ids.clear()
	if not _load_stage_data(stage_id):
		push_warning("HuandaoTrackBuilder: failed to load stage %s, falling back" % stage_id)
		build_track()
		return false
	if samples.size() < 4:
		push_warning("HuandaoTrackBuilder: insufficient stage samples for %s" % stage_id)
		return false
	_load_background_tunnels()
	_init_materials()
	_ensure_track_props_loaded()
	stage_meta["chevrons"] = _collect_stage_chevrons()
	lamp_indices = _collect_lamp_indices({})
	_build_road_curbs_and_colliders()
	_build_background_mountain_tunnels()
	_build_bridge_piers()
	_build_curve_chevrons()
	_build_start_and_finish_gantries()
	if not road_only:
		_build_stage_start_finish_furniture()
		flight_strips.build(self)
		_build_road_obstacles()
	return true


func get_background_tunnel_source() -> Dictionary:
	if not tunnels.is_empty():
		return {"samples": samples, "tunnels": tunnels}
	return {"samples": _bg_tunnel_samples, "tunnels": _bg_tunnels}


func _load_background_tunnels() -> void:
	if not FileAccess.file_exists(TRACK_JSON_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(TRACK_JSON_PATH))
	if not (parsed is Dictionary):
		return
	var td: Dictionary = parsed
	var raw_samples: Array = td.get("samples", [])
	var def_hw := float(td.get("width_m", 22.0)) * 0.5
	for s_var in raw_samples:
		var s: Dictionary = s_var
		if not s.has("hw"):
			s["hw"] = def_hw
	_bg_tunnel_samples = raw_samples
	_bg_tunnels = td.get("tunnels", [])


func get_start_sample_index() -> int:
	if samples.is_empty():
		return 0
	return clampi(start_sample_idx, 0, samples.size() - 1)


func get_waypoint_transform(wp_idx: int) -> Transform3D:
	if samples.is_empty():
		return Transform3D.IDENTITY
	var s_idx := 12
	if wp_idx >= 0 and wp_idx < waypoints.size():
		s_idx = int((waypoints[wp_idx] as Dictionary).get("sample_idx", 12))
	return get_sample_transform(s_idx)


func get_start_transform() -> Transform3D:
	return get_sample_transform(get_start_sample_index())


func get_sample_transform(idx: int) -> Transform3D:
	var n := samples.size()
	if n == 0:
		return Transform3D.IDENTITY
	var c := clampi(idx, 0, n - 1)
	var s: Dictionary = samples[c]
	var pos := Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET + 0.14, float(s["z"]))
	var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
	if is_stage_track and n >= 3:
		var p_prev := get_sample_pos(maxi(0, c - 1))
		var p_next := get_sample_pos(mini(n - 1, c + 1))
		var tan3 := p_next - p_prev
		if tan3.length_squared() > 0.01:
			fwd = tan3.normalized()
	return Transform3D(Basis.looking_at(fwd, Vector3.UP), pos)


func get_finish_sample_index() -> int:
	if samples.is_empty():
		return 0
	if is_stage_track:
		return clampi(finish_sample_idx, 0, samples.size() - 1)
	return clampi(samples.size() - FINISH_SAMPLE_IDX_OFFSET, 0, samples.size() - 1)


func get_sample_pos(idx: int) -> Vector3:
	if samples.is_empty():
		return Vector3.ZERO
	var s: Dictionary = samples[clampi(idx, 0, samples.size() - 1)]
	return Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET, float(s["z"]))


func get_sample_fwd(idx: int) -> Vector3:
	if samples.is_empty():
		return Vector3.FORWARD
	var s: Dictionary = samples[clampi(idx, 0, samples.size() - 1)]
	return Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()


func get_sample_right(idx: int) -> Vector3:
	if samples.is_empty():
		return Vector3.RIGHT
	var s: Dictionary = samples[clampi(idx, 0, samples.size() - 1)]
	return Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()


func get_sample_distance(idx: int) -> float:
	if samples.is_empty():
		return 0.0
	var s: Dictionary = samples[clampi(idx, 0, samples.size() - 1)]
	return float(s.get("s", 0.0))


func get_sample_half_width(idx: int) -> float:
	if samples.is_empty():
		return road_half_width
	var s: Dictionary = samples[clampi(idx, 0, samples.size() - 1)]
	return float(s.get("hw", road_half_width))


func get_sample_lane_sig(idx: int) -> float:
	if samples.is_empty():
		return 0.0
	var s: Dictionary = samples[clampi(idx, 0, samples.size() - 1)]
	return float(s.get("lane_sig", 0.0))


func get_race_spawn_transform(back_offset_m: float, lateral_offset: float) -> Transform3D:
	if samples.size() < 2:
		return Transform3D.IDENTITY
	var s_idx := clampi(get_start_sample_index(), 1, samples.size() - 1)
	var target_s := maxf(float(samples[s_idx]["s"]) - back_offset_m, 6.0)
	var hi := s_idx
	while hi > 1 and float(samples[hi - 1]["s"]) > target_s:
		hi -= 1
	var lo := hi - 1
	var s0 := float(samples[lo]["s"])
	var s1 := float(samples[hi]["s"])
	var t := clampf((target_s - s0) / maxf(s1 - s0, 0.001), 0.0, 1.0)
	var p0 := get_sample_pos(lo)
	var p1 := get_sample_pos(hi)
	var pos := p0.lerp(p1, t)
	var fwd := get_sample_fwd(lo).lerp(get_sample_fwd(hi), t).normalized()
	if is_stage_track:
		var seg3 := p1 - p0
		if seg3.length_squared() > 0.01:
			fwd = seg3.normalized()
	var right := get_sample_right(lo).lerp(get_sample_right(hi), t).normalized()
	pos += right * lateral_offset + Vector3(0.0, 0.16, 0.0)
	return Transform3D(Basis.looking_at(fwd, Vector3.UP), pos)


func get_closest_sample_index(world_pos: Vector3, hint_idx: int = -1, window: int = 32) -> int:
	var n := samples.size()
	if n == 0:
		return 0
	var best_idx := 0
	var best_d2 := INF
	var y_weight := 4.0 if is_stage_track else 0.0
	if hint_idx >= 0 and hint_idx < n:
		var lo := maxi(0, hint_idx - 12)
		var hi := mini(n - 1, hint_idx + window)
		for i in range(lo, hi + 1):
			var s: Dictionary = samples[i]
			var dx := world_pos.x - float(s["x"])
			var dz := world_pos.z - float(s["z"])
			var dy := world_pos.y - (float(s["y"]) + TRACK_Y_OFFSET)
			var d2 := dx * dx + dz * dz + dy * dy * y_weight
			if d2 < best_d2:
				best_d2 = d2
				best_idx = i
		if best_d2 < 1600.0:
			return best_idx
	if is_stage_track or _sample_bounds.is_empty():
		return _scan_samples(world_pos, 0, n, best_idx, best_d2)
	# North of the main road the hint never comes within 40 m. Reject
	# whole sections before looking up samples for car, camera and weather.
	var xz := Vector2(world_pos.x, world_pos.z)
	for block in _sample_bounds.size():
		var box := _sample_bounds[block]
		if xz.distance_squared_to(xz.clamp(box.position, box.end)) > best_d2:
			continue
		var start := block * SAMPLE_BLOCK
		for i in range(start, mini(start + SAMPLE_BLOCK, n)):
			var s: Dictionary = samples[i]
			var d2 := xz.distance_squared_to(Vector2(s.x, s.z))
			if d2 < best_d2:
				best_d2 = d2
				best_idx = i
	return best_idx


# A bridge can rule out coarse samples beyond its search cells. Fall back
# to the full scan if the local result isn't closer than the omitted points.
func get_bridge_sample_index(world_pos: Vector3, first: int, end: int, radius: float) -> int:
	var idx := _scan_samples(world_pos, first - first % 4, end, -1, radius * radius)
	return idx if idx >= 0 else get_closest_sample_index(world_pos)


func _scan_samples(world_pos: Vector3, first: int, end: int, best_idx: int, best_d2: float) -> int:
	var y_weight := 4.0 if is_stage_track else 0.0
	for i in range(first, end, 4):
		var s: Dictionary = samples[i]
		var dx := world_pos.x - float(s["x"])
		var dz := world_pos.z - float(s["z"])
		var dy := world_pos.y - (float(s["y"]) + TRACK_Y_OFFSET)
		var d2 := dx * dx + dz * dz + dy * dy * y_weight
		if d2 < best_d2:
			best_d2 = d2
			best_idx = i
	if best_idx < 0:
		return -1
	var rlo := maxi(0, best_idx - 5)
	var rhi := mini(samples.size() - 1, best_idx + 5)
	for i in range(rlo, rhi + 1):
		var s: Dictionary = samples[i]
		var dx := world_pos.x - float(s["x"])
		var dz := world_pos.z - float(s["z"])
		var dy := world_pos.y - (float(s["y"]) + TRACK_Y_OFFSET)
		var d2 := dx * dx + dz * dz + dy * dy * y_weight
		if d2 < best_d2:
			best_d2 = d2
			best_idx = i
	return best_idx


func get_section_info(world_pos: Vector3, hint_idx: int = -1) -> Dictionary:
	if samples.is_empty():
		return {}
	var best_i := get_closest_sample_index(world_pos, hint_idx, 36)
	var bs: Dictionary = samples[best_i]
	var dx := world_pos.x - float(bs["x"])
	var dz := world_pos.z - float(bs["z"])
	var best_d2 := dx * dx + dz * dz
	var best_hw := get_sample_half_width(best_i)
	return {
		"sample_idx": best_i,
		"on_track": best_d2 <= (best_hw + 7.5) * (best_hw + 7.5) and absf(world_pos.y - float(bs["y"])) < 4.0,
		"dist_m": sqrt(best_d2),
		"label": str(bs.get("label", "环岛干道")),
		"kind": str(bs.get("kind", "open")),
		"s_m": float(bs.get("s", 0.0)),
		"progress_pct": (float(bs.get("s", 0.0)) / maxf(total_length_m, 1.0)) * 100.0,
	}


# Called at the HUD area refresh rate. Free roam can follow the route either way.
func get_road_hint(idx: int, heading: Vector3, speed_mps: float, finish_idx: int = -1) -> String:
	if idx < 0 or idx >= samples.size() or speed_mps < 5.0:
		return ""
	var alignment := heading.dot(get_sample_fwd(idx))
	if absf(alignment) < 0.5 or (finish_idx >= 0 and alignment < 0.0):
		return ""
	var step := 1 if alignment > 0.0 else -1
	var end := mini(finish_idx, samples.size() - 1) if finish_idx >= 0 else samples.size() - 1
	var origin := get_sample_distance(idx)
	var ahead := clampf(speed_mps * 2.7, 38.0, 145.0)
	var kind := str(samples[idx].get("kind", "open"))
	var section := ""
	var i := idx + step
	while i >= 0 and i <= end and absf(get_sample_distance(i) - origin) <= ahead:
		var bend := _hint_peak(i, end)
		if bend != 0.0:
			# Group tight switchbacks so the sign does not flip with each apex.
			var j := i + step
			var apex := get_sample_distance(i)
			var gap := clampf(speed_mps * 2.0, 40.0, 80.0)
			while j >= 0 and j <= end and absf(get_sample_distance(j) - apex) <= gap:
				if _hint_peak(j, end) * bend < 0.0:
					return "前方连续弯道  ·  控制车速"
				j += step
			return _bend_hint(bend * step)
		var next_kind := str(samples[i].get("kind", "open"))
		if next_kind != kind and section.is_empty():
			if kind == "tunnel":
				section = "即将驶出隧道  ·  注意光线变化"
			elif next_kind == "tunnel":
				section = "前方隧道  ·  保持车距"
			elif next_kind == "ramp":
				section = "前方匝道  ·  提前减速"
			elif next_kind == "bridge":
				section = "前方上桥  ·  注意两侧护栏"
		i += step
	return section


func get_branch_info(pos: Vector3, heading: Vector3, speed_mps: float) -> Dictionary:
	var result := {"label": "", "hint": ""}
	var ahead := clampf(speed_mps * 2.7, 38.0, 110.0)
	var road := _query_free_roam_route_slope_lookahead(pos, heading, ahead * 0.42, ahead)
	if not road.valid or road.dist_sq > pow(road.half_width + 3.0, 2):
		return result
	for section in _map_stages[road.route_idx].sections:
		if road.sample_idx >= section.first and road.sample_idx <= section.last:
			result.label = section.label
			break
	if speed_mps < 5.0 or road.align_abs < 0.65:
		return result
	if absf(road.bend_rad) >= deg_to_rad(20.0):
		result.hint = _bend_hint(road.bend_rad)
	elif road.far_slope_rad < deg_to_rad(-6.0):
		result.hint = "前方下坡  ·  控制车速"
	return result


static func _bend_hint(bend: float) -> String:
	var side := "左" if bend > 0.0 else "右"
	if absf(bend) >= deg_to_rad(28.0):
		return "前方%s急弯  ·  提前减速" % side
	return "前方%s弯  ·  注意入弯速度" % side


# Same six-sample bend window as the apex markers. Only announce local peaks.
func _hint_peak(idx: int, end: int) -> float:
	if idx < 4 or idx + 4 > end:
		return 0.0
	var bend := _sample_bend(idx)
	var angle := absf(bend)
	if angle < deg_to_rad(20.0) or angle < absf(_sample_bend(idx - 1)) or angle < absf(_sample_bend(idx + 1)):
		return 0.0
	return bend


func _sample_bend(idx: int) -> float:
	return get_sample_fwd(idx - 3).signed_angle_to(get_sample_fwd(idx + 3), Vector3.UP)


func _load_data() -> void:
	if not FileAccess.file_exists(TRACK_JSON_PATH):
		push_warning("Missing track data: %s" % TRACK_JSON_PATH)
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(TRACK_JSON_PATH))
	if not (parsed is Dictionary):
		return
	track_data = parsed
	samples = track_data.get("samples", [])
	tunnels = track_data.get("tunnels", [])
	waypoints = track_data.get("waypoints", [])
	total_length_m = float(track_data.get("total_length_m", 0.0))
	road_half_width = float(track_data.get("width_m", 22.0)) * 0.5
	for s_var in samples:
		var s: Dictionary = s_var
		if not s.has("hw"):
			s["hw"] = road_half_width
		if not s.has("lane_sig"):
			s["lane_sig"] = -1.0
	_sample_bounds.clear()
	for start in range(0, samples.size(), SAMPLE_BLOCK):
		var box := Rect2(Vector2(samples[start].x, samples[start].z), Vector2.ZERO)
		for i in range(start + 1, mini(start + SAMPLE_BLOCK, samples.size())):
			box = box.expand(Vector2(samples[i].x, samples[i].z))
		_sample_bounds.append(box)
	for wid in track_data.get("excluded_way_ids", []):
		excluded_way_ids[int(wid)] = true

	route_polyline_2d.clear()
	for i in range(0, samples.size(), 2):
		var s: Dictionary = samples[i]
		route_polyline_2d.append(Vector2(float(s["x"]), float(s["z"])))
	if not samples.is_empty():
		var last: Dictionary = samples[samples.size() - 1]
		route_polyline_2d.append(Vector2(float(last["x"]), float(last["z"])))


func _cache_stage_point(point: Vector3, hw: float = -1.0) -> void:
	var cell := Vector2i(floori(point.x / 40.0), floori(point.z / 40.0))
	if not _stage_grid.has(cell):
		_stage_grid[cell] = [] as Array[Vector4]
	var sample_hw := hw if hw > 0.0 else road_half_width
	_stage_grid[cell].append(Vector4(point.x, point.y, point.z, sample_hw))


func is_within_stage_corridor(px: float, pz: float, margin: float, chord_pad: float = 0.0) -> bool:
	if _stage_grid.is_empty():
		return false
	var cx := int(floor(px / 40.0))
	var cz := int(floor(pz / 40.0))
	var chord2 := chord_pad * chord_pad
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := Vector2i(cx + dx, cz + dz)
			if not _stage_grid.has(k):
				continue
			var bucket: Array[Vector4] = _stage_grid[k]
			for sp in bucket:
				var ddx := px - sp.x
				var ddz := pz - sp.z
				var r := sp.w + margin
				if ddx * ddx + ddz * ddz < r * r + chord2:
					return true
	return false


func _index_clearance(cells: Dictionary, join: Vector4) -> void:
	var cell := Vector2i(floori(join.x / 40.0), floori(join.z / 40.0))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var key := cell + Vector2i(dx, dz)
			if not cells.has(key):
				cells[key] = []
			cells[key].append(join)


func under_overpass(pos: Vector3, margin: float, height: float) -> bool:
	var key := Vector2i(floori(pos.x / 40.0), floori(pos.z / 40.0))
	for point: Vector4 in _overpass_cells.get(key, []):
		if point.y < pos.y - 0.5 or point.y > pos.y + height + 1.1:
			continue
		# Half the six-metre spacing covers the gap between deck samples.
		var reach := point.w + margin
		if Vector2(point.x - pos.x, point.z - pos.z).length_squared() < reach * reach + 9.0:
			return true
	return false


func at_street_join(pos: Vector3, margin: float, height_margin := 2.2) -> bool:
	var key := Vector2i(floori(pos.x / 40.0), floori(pos.z / 40.0))
	for point: Vector4 in _street_cells.get(key, []):
		if absf(point.y - pos.y) < height_margin and Vector2(point.x - pos.x, point.z - pos.z).length() < point.w + margin:
			return true
	return false


func at_open_junction(pos: Vector3, margin: float) -> bool:
	if not has_drive_area:
		return false
	return at_street_join(pos, margin) or is_within_stage_corridor(pos.x, pos.z, margin + 0.8)


func nearest_stage_sample(px: float, pz: float, max_r: float) -> Vector4:
	# Returns Vector4(min_dist, track_y, sample_hw, 0); x >= 9999.0 if outside max_r
	if _stage_grid.is_empty():
		return Vector4(99999.0, 0.0, 0.0, 0.0)
	var cx := int(floor(px / 40.0))
	var cz := int(floor(pz / 40.0))
	var best_d2 := max_r * max_r
	var best_y := 0.0
	var best_hw := 0.0
	var found := false
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := Vector2i(cx + dx, cz + dz)
			if not _stage_grid.has(k):
				continue
			var bucket: Array[Vector4] = _stage_grid[k]
			for sp in bucket:
				var ddx := px - sp.x
				var ddz := pz - sp.z
				var d2 := ddx * ddx + ddz * ddz
				if d2 < best_d2:
					best_d2 = d2
					best_y = sp.y
					best_hw = sp.w
					found = true
	if not found:
		return Vector4(99999.0, 0.0, 0.0, 0.0)
	return Vector4(sqrt(best_d2), best_y, best_hw, 0.0)


func get_map_stages() -> Array[Dictionary]:
	if _map_stages.is_empty():
		_read_stage_network()
	return _map_stages


func _read_stage_network() -> Dictionary:
	if not FileAccess.file_exists(STAGE_NETWORK_JSON_PATH):
		push_warning("Missing stage track network: %s" % STAGE_NETWORK_JSON_PATH)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(STAGE_NETWORK_JSON_PATH))
	if not (parsed is Dictionary):
		return {}
	# The Free Roam deck and the map both use only the timed sections.
	_stage_grid.clear()
	_free_roam_routes.clear()
	_free_roam_route_hws.clear()
	_free_roam_route_grid.clear()
	stage_clear_hw = 0.0
	_map_stages.clear()
	for stage in parsed.get("stages", []):
		var line := PackedVector2Array()
		var hws := PackedFloat32Array()
		var route_pts := PackedVector3Array()
		var elevated := PackedByteArray()
		var stage_fb_hw := float(stage.get("width_m", 13.0)) * 0.5
		if not is_stage_track:
			stage_clear_hw = maxf(stage_clear_hw, stage_fb_hw + 0.8)
		var r_idx := _free_roam_routes.size()
		var s_start := int(stage.start_idx)
		var s_end := int(stage.finish_idx)
		for i in range(s_start, s_end + 1):
			var pt: Array = stage.pts[i]
			var pt_hw := float(pt[5]) if pt.size() >= 6 else stage_fb_hw
			line.append(Vector2(pt[0], pt[2]))
			hws.append(pt_hw)
			if not is_stage_track:
				var h := float(pt[1]) + TRACK_Y_OFFSET
				var p3 := Vector3(pt[0], h, pt[2])
				var local_i := route_pts.size()
				route_pts.append(p3)
				elevated.append(int(pt[3]))
				_cache_stage_point(p3, pt_hw)
				if (local_i & 1) == 0 or i == s_end:
					var cell := Vector2i(floori(p3.x / 40.0), floori(p3.z / 40.0))
					var bucket: PackedInt32Array = _free_roam_route_grid.get(cell, PackedInt32Array())
					bucket.append((r_idx << 16) | local_i)
					_free_roam_route_grid[cell] = bucket
		if not is_stage_track and route_pts.size() >= 2:
			_free_roam_routes.append(route_pts)
			_free_roam_route_hws.append(hws)
		# Label spans use the full racing spline, including start and runoff.
		# Store local offsets so shared streets can be planted exactly once.
		var sections: Array[Dictionary] = []
		if not is_stage_track:
			for k in mini(stage.label_spans.size(), stage.edges.size()):
				var span: Array = stage.label_spans[k]
				sections.append({"id": stage.edges[k].id, "label": span[2],
					"first": maxi(0, int(span[0]) - s_start),
					"last": mini(s_end, int(span[1])) - s_start})
		_map_stages.append({
			"sections": sections, "elevated": elevated,
			"id": stage.id, "title": stage.card_title, "location": stage.location,
			"length_km": stage.length_km, "line": line, "hws": hws,
		})
	return parsed


## Queries slope and signed horizontal bend ahead of `world_pos` along `heading_xz`.
## Works on the active track (`samples`) AND on all 8 open Free Roam mountain/branch routes.
func query_road_slope_lookahead(
	world_pos: Vector3,
	heading_xz: Vector3,
	near_dist: float,
	far_dist: float,
	hint_idx: int = -1
) -> Dictionary:
	var fwd := Vector3(heading_xz.x, 0.0, heading_xz.z)
	if fwd.length_squared() < 1e-4:
		return {"valid": false}
	fwd = fwd.normalized()

	var main_res := _query_samples_slope_lookahead(world_pos, fwd, near_dist, far_dist, hint_idx)
	if is_stage_track:
		return main_res
	if bool(main_res.get("valid", false)) and float(main_res.get("align_abs", 0.0)) >= 0.65:
		return main_res

	var roam_res := _query_free_roam_route_slope_lookahead(world_pos, fwd, near_dist, far_dist)
	if bool(roam_res.get("valid", false)):
		if not bool(main_res.get("valid", false)):
			return roam_res
		if float(roam_res.get("align_abs", 0.0)) > float(main_res.get("align_abs", 0.0)) + 0.08:
			return roam_res
		if float(roam_res.get("dist_sq", INF)) < float(main_res.get("dist_sq", INF)):
			return roam_res
	return main_res


func _query_samples_slope_lookahead(
	world_pos: Vector3, fwd: Vector3, near_dist: float, far_dist: float, hint_idx: int
) -> Dictionary:
	var n := samples.size()
	if n < 2:
		return {"valid": false}
	var idx := get_closest_sample_index(world_pos, hint_idx, 28)
	var cur_p := get_sample_pos(idx)
	var dx := world_pos.x - cur_p.x
	var dz := world_pos.z - cur_p.z
	var d2 := dx * dx + dz * dz
	var max_r := maxf(get_sample_half_width(idx) + 11.0, 22.0)
	if d2 > max_r * max_r or absf(world_pos.y - cur_p.y) > 6.5:
		return {"valid": false}

	var road_fwd := get_sample_fwd(idx)
	var align := fwd.dot(road_fwd)
	var dir_sign := 1 if align >= 0.0 else -1
	var start_p := _project_onto_samples(world_pos, idx, dir_sign)
	var near_res := _march_samples_point(idx, start_p, dir_sign, near_dist)
	var far_res := _march_samples_point(idx, start_p, dir_sign, far_dist)
	var near_slope := _calc_slope_rad(start_p, near_res["pos"] as Vector3, float(near_res["horiz"]), near_res["tan"] as Vector3)
	var far_slope := _calc_slope_rad(start_p, far_res["pos"] as Vector3, float(far_res["horiz"]), far_res["tan"] as Vector3)
	return {
		"valid": true,
		"near_slope_rad": near_slope,
		"far_slope_rad": far_slope,
		"bend_rad": _road_bend(start_p, near_res["pos"], far_res["pos"]),
		"half_width": get_sample_half_width(idx),
		"align_abs": absf(align),
		"dist_sq": d2,
		"cur_y": start_p.y,
	}


func _project_onto_samples(world_pos: Vector3, idx: int, dir_sign: int) -> Vector3:
	var n := samples.size()
	var p0 := get_sample_pos(idx)
	var nxt := idx + dir_sign
	if is_stage_track:
		nxt = clampi(nxt, 0, n - 1)
	else:
		nxt = posmod(nxt, n)
	var p1 := get_sample_pos(nxt)
	var seg_xz := Vector2(p1.x - p0.x, p1.z - p0.z)
	var seg_len2 := seg_xz.length_squared()
	if seg_len2 < 1e-4:
		return p0
	var t := clampf(Vector2(world_pos.x - p0.x, world_pos.z - p0.z).dot(seg_xz) / seg_len2, 0.0, 1.0)
	return p0.lerp(p1, t)


func _march_samples_point(start_idx: int, start_p: Vector3, dir_sign: int, target_dist: float) -> Dictionary:
	var n := samples.size()
	var prev_p := start_p
	var cur_i := start_idx
	var acc := 0.0
	var last_tan := Vector3.ZERO
	for _step in range(48):
		var nxt_i := cur_i + dir_sign
		if is_stage_track:
			if nxt_i < 0 or nxt_i >= n:
				break
		else:
			nxt_i = posmod(nxt_i, n)
		var nxt_p := get_sample_pos(nxt_i)
		var seg_h := Vector2(nxt_p.x - prev_p.x, nxt_p.z - prev_p.z).length()
		if seg_h > 1e-4:
			last_tan = nxt_p - prev_p
			if acc + seg_h >= target_dist:
				var frac := clampf((target_dist - acc) / seg_h, 0.0, 1.0)
				return {"pos": prev_p.lerp(nxt_p, frac), "horiz": target_dist, "tan": last_tan}
			acc += seg_h
		prev_p = nxt_p
		cur_i = nxt_i
	if last_tan.length_squared() < 1e-6:
		var back_i := clampi(cur_i - dir_sign, 0, n - 1) if is_stage_track else posmod(cur_i - dir_sign, n)
		last_tan = get_sample_pos(cur_i) - get_sample_pos(back_i)
	return {"pos": prev_p, "horiz": acc, "tan": last_tan}


func _query_free_roam_route_slope_lookahead(
	world_pos: Vector3, fwd: Vector3, near_dist: float, far_dist: float
) -> Dictionary:
	if _free_roam_route_grid.is_empty():
		return {"valid": false}
	var cx := floori(world_pos.x / 40.0)
	var cz := floori(world_pos.z / 40.0)
	var best_r := -1
	var best_i := -1
	var best_score := INF
	var best_d2 := INF
	var best_align := 0.0

	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := Vector2i(cx + dx, cz + dz)
			if not _free_roam_route_grid.has(k):
				continue
			var bucket: PackedInt32Array = _free_roam_route_grid[k]
			for packed in bucket:
				var r_idx := packed >> 16
				var p_idx := packed & 0xFFFF
				var route: PackedVector3Array = _free_roam_routes[r_idx]
				var p := route[p_idx]
				var ddx := world_pos.x - p.x
				var ddz := world_pos.z - p.z
				var d2 := ddx * ddx + ddz * ddz
				var hw := _free_roam_route_hws[r_idx][p_idx]
				var max_r := maxf(hw + 10.0, 20.0)
				if d2 > max_r * max_r:
					continue
				var dy := world_pos.y - p.y
				if absf(dy) > 6.5:
					continue
				var p_prev := route[maxi(0, p_idx - 1)]
				var p_next := route[mini(route.size() - 1, p_idx + 1)]
				var tan_xz := Vector3(p_next.x - p_prev.x, 0.0, p_next.z - p_prev.z)
				if tan_xz.length_squared() < 1e-4:
					continue
				tan_xz = tan_xz.normalized()
				var align := fwd.dot(tan_xz)
				var abs_align := absf(align)
				if abs_align < 0.25:
					continue
				var score := d2 + dy * dy * 4.0 + (1.0 - abs_align) * 140.0
				if score < best_score:
					best_score = score
					best_r = r_idx
					best_i = p_idx
					best_d2 = d2
					best_align = align

	if best_r < 0:
		return {"valid": false}

	var route: PackedVector3Array = _free_roam_routes[best_r]
	var rn := route.size()
	var lo := maxi(0, best_i - 2)
	var hi := mini(rn - 1, best_i + 2)
	var refined_i := best_i
	var refined_d2 := INF
	for i in range(lo, hi + 1):
		var rp := route[i]
		var rdx := world_pos.x - rp.x
		var rdz := world_pos.z - rp.z
		var rdy := world_pos.y - rp.y
		var rd2 := rdx * rdx + rdz * rdz + rdy * rdy * 4.0
		if rd2 < refined_d2:
			refined_d2 = rd2
			refined_i = i
	best_i = refined_i
	best_d2 = Vector2(world_pos.x - route[best_i].x, world_pos.z - route[best_i].z).length_squared()

	var p_prev := route[maxi(0, best_i - 1)]
	var p_next := route[mini(rn - 1, best_i + 1)]
	var rtan := Vector3(p_next.x - p_prev.x, 0.0, p_next.z - p_prev.z)
	if rtan.length_squared() > 1e-4:
		best_align = fwd.dot(rtan.normalized())
	var dir_sign := 1 if best_align >= 0.0 else -1

	var start_p := route[best_i]
	var nxt_i := clampi(best_i + dir_sign, 0, rn - 1)
	if nxt_i != best_i:
		var seg_xz := Vector2(route[nxt_i].x - start_p.x, route[nxt_i].z - start_p.z)
		var seg_len2 := seg_xz.length_squared()
		if seg_len2 > 1e-4:
			var t := clampf(
				Vector2(world_pos.x - start_p.x, world_pos.z - start_p.z).dot(seg_xz) / seg_len2,
				0.0,
				1.0
			)
			start_p = start_p.lerp(route[nxt_i], t)

	var near_res := _march_route_point(route, best_i, start_p, dir_sign, near_dist)
	var far_res := _march_route_point(route, best_i, start_p, dir_sign, far_dist)
	var near_slope := _calc_slope_rad(start_p, near_res["pos"] as Vector3, float(near_res["horiz"]), near_res["tan"] as Vector3)
	var far_slope := _calc_slope_rad(start_p, far_res["pos"] as Vector3, float(far_res["horiz"]), far_res["tan"] as Vector3)
	return {
		"valid": true,
		"near_slope_rad": near_slope,
		"far_slope_rad": far_slope,
		"bend_rad": _road_bend(start_p, near_res["pos"], far_res["pos"]),
		"route_idx": best_r,
		"sample_idx": best_i,
		"half_width": _free_roam_route_hws[best_r][best_i],
		"align_abs": absf(best_align),
		"dist_sq": best_d2,
		"cur_y": start_p.y,
	}


func _march_route_point(
	route: PackedVector3Array, start_idx: int, start_p: Vector3, dir_sign: int, target_dist: float
) -> Dictionary:
	var n := route.size()
	var prev_p := start_p
	var cur_i := start_idx
	var acc := 0.0
	var last_tan := Vector3.ZERO
	for _step in range(48):
		var nxt_i := cur_i + dir_sign
		if nxt_i < 0 or nxt_i >= n:
			break
		var nxt_p := route[nxt_i]
		var seg_h := Vector2(nxt_p.x - prev_p.x, nxt_p.z - prev_p.z).length()
		if seg_h > 1e-4:
			last_tan = nxt_p - prev_p
			if acc + seg_h >= target_dist:
				var frac := clampf((target_dist - acc) / seg_h, 0.0, 1.0)
				return {"pos": prev_p.lerp(nxt_p, frac), "horiz": target_dist, "tan": last_tan}
			acc += seg_h
		prev_p = nxt_p
		cur_i = nxt_i
	if last_tan.length_squared() < 1e-6:
		var back_i := clampi(cur_i - dir_sign, 0, n - 1)
		last_tan = route[cur_i] - route[back_i]
	return {"pos": prev_p, "horiz": acc, "tan": last_tan}


# Compare chords in travel order. Measuring from the projected road point
# keeps a lane change on a straight from turning the camera. At an open
# route's end the two points may coincide with the start.
static func _road_bend(start: Vector3, near_point: Vector3, far_point: Vector3) -> float:
	var a := near_point - start
	var b := far_point - start
	a.y = 0.0
	b.y = 0.0
	if a.length_squared() < 1.0 or b.length_squared() < 1.0:
		return 0.0
	return a.signed_angle_to(b, Vector3.UP)


static func _calc_slope_rad(start_p: Vector3, end_p: Vector3, horiz: float, fallback_tan: Vector3) -> float:
	if horiz >= 2.5:
		return atan2(end_p.y - start_p.y, horiz)
	var th := sqrt(fallback_tan.x * fallback_tan.x + fallback_tan.z * fallback_tan.z)
	if th >= 0.5:
		return atan2(fallback_tan.y, th)
	return 0.0


func _load_stage_data(stage_id: String) -> bool:
	var parsed := _read_stage_network()
	var stages_arr: Array = parsed.get("stages", [])
	if stages_arr.is_empty():
		return false

	var chosen: Dictionary = stages_arr[0] as Dictionary
	for st_var in stages_arr:
		var st: Dictionary = st_var as Dictionary
		if str(st.get("id", "")) == stage_id:
			chosen = st
			break

	stage_meta = chosen
	stage_edges.clear()
	for edge in parsed.get("shared_edges", []):
		for leg in chosen.get("edges", []):
			if edge["id"] == leg["id"]:
				stage_edges[edge["id"]] = edge
				break
	road_half_width = float(chosen.get("width_m", 13.0)) * 0.5
	stage_clear_hw = road_half_width
	start_sample_idx = int(chosen.get("start_idx", 12))
	finish_sample_idx = int(chosen.get("finish_idx", 0))
	start_gantry_title = str(chosen.get("start_title", "起点"))
	finish_gantry_title = str(chosen.get("finish_title", "终点"))
	for wid in chosen.get("excluded_way_ids", []):
		excluded_way_ids[int(wid)] = true

	var raw_pts: Array = chosen.get("pts", [])
	var n := raw_pts.size()
	if n < 4:
		return false

	var label_spans: Array = chosen.get("label_spans", [])
	var pos_arr := PackedVector3Array()
	pos_arr.resize(n)
	var is_bridge_arr := PackedByteArray()
	is_bridge_arr.resize(n)
	var surf_y_arr := PackedFloat32Array()
	surf_y_arr.resize(n)
	var hw_arr := PackedFloat32Array()
	hw_arr.resize(n)
	var lsig_arr := PackedFloat32Array()
	lsig_arr.resize(n)
	var max_hw := 0.0
	for i in range(n):
		var p: Array = raw_pts[i]
		pos_arr[i] = Vector3(float(p[0]), float(p[1]), float(p[2]))
		var p_hw := float(p[5]) if p.size() >= 6 else road_half_width
		var p_lsig := float(p[6]) if p.size() >= 7 else 0.0
		hw_arr[i] = p_hw
		lsig_arr[i] = p_lsig
		max_hw = maxf(max_hw, p_hw)
		_cache_stage_point(pos_arr[i] + Vector3.UP * TRACK_Y_OFFSET, p_hw)
		is_bridge_arr[i] = 1 if (p.size() >= 4 and int(p[3]) != 0) else 0
		surf_y_arr[i] = float(p[4]) if p.size() >= 5 else float(p[1])
	if max_hw > 0.0:
		stage_clear_hw = max_hw

	samples.clear()
	samples.resize(n)
	var cum_s := 0.0
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF

	for i in range(n):
		var cur := pos_arr[i]
		if i > 0:
			var prev := pos_arr[i - 1]
			cum_s += Vector2(cur.x - prev.x, cur.z - prev.z).length()
		var p_prev := pos_arr[maxi(0, i - 1)]
		var p_next := pos_arr[mini(n - 1, i + 1)]
		var dir2 := Vector2(p_next.x - p_prev.x, p_next.z - p_prev.z)
		if dir2.length_squared() < 1e-6:
			dir2 = Vector2(0.0, -1.0)
		else:
			dir2 = dir2.normalized()
		# Right vector in Godot XZ plane (+Y up): forward (fx, 0, fz) -> right (-fz, 0, fx)
		var rx := -dir2.y
		var rz := dir2.x
		var lbl := str(chosen.get("card_title", "鹭岛赛道"))
		for sp_var in label_spans:
			var sp: Array = sp_var
			if sp.size() >= 3 and i >= int(sp[0]) and i <= int(sp[1]):
				lbl = str(sp[2])
				break
		samples[i] = {
			"s": cum_s,
			"x": cur.x,
			"y": cur.y,
			"surface_y": surf_y_arr[i],
			"z": cur.z,
			"fx": dir2.x,
			"fz": dir2.y,
			"rx": rx,
			"rz": rz,
			"hw": hw_arr[i],
			"lane_sig": lsig_arr[i],
			"kind": "bridge" if is_bridge_arr[i] == 1 else "open",
			"label": lbl,
		}
		if cur.x < min_x:
			min_x = cur.x
		if cur.x > max_x:
			max_x = cur.x
		if cur.z < min_z:
			min_z = cur.z
		if cur.z > max_z:
			max_z = cur.z

	total_length_m = cum_s
	start_sample_idx = clampi(start_sample_idx, 1, n - 2)
	finish_sample_idx = clampi(finish_sample_idx, start_sample_idx + 1, n - 1)
	var pad := 320.0
	route_bounds_2d = Rect2(
		min_x - pad,
		min_z - pad,
		maxf(max_x - min_x + pad * 2.0, 640.0),
		maxf(max_z - min_z + pad * 2.0, 640.0)
	)

	route_polyline_2d.clear()
	for i in range(0, n, 2):
		var cur := pos_arr[i]
		route_polyline_2d.append(Vector2(cur.x, cur.z))
	route_polyline_2d.append(Vector2(pos_arr[n - 1].x, pos_arr[n - 1].z))
	return true


func _load_tex(fname: String) -> Texture2D:
	var p := "%s/%s" % [ENV_TEX_DIR, fname]
	return load(p) as Texture2D if ResourceLoader.exists(p) else null


func _make_mat(
	tex_name: String,
	tint: Color,
	rough: float,
	metal: float = 0.05,
	cull_disabled: bool = false,
	uv_scale: Vector3 = Vector3.ONE,
	triplanar: bool = false
) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	if not tex_name.is_empty():
		m.albedo_texture = _load_tex(tex_name)
	m.roughness = rough
	m.metallic = metal
	m.uv1_scale = uv_scale
	m.uv1_triplanar = triplanar
	m.uv1_world_triplanar = triplanar
	if cull_disabled:
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m


func _roam_asphalt() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/roam_asphalt.gdshader")
	mat.set_shader_parameter("aggregate", _load_tex("road_asphalt_coastal.png"))
	mat.set_shader_parameter("wear", _load_tex("road_asphalt_basic.png"))
	return mat


func _init_materials() -> void:
	potholes = RoadPotholes.new()
	_road_materials.clear()
	_light_origins.resize(MAX_LIGHT_CARS)
	_light_axes.resize(MAX_LIGHT_CARS)
	_car_half_extents.resize(MAX_LIGHT_CARS)
	_light_count = 0
	var asphalt := ShaderMaterial.new()
	asphalt.shader = preload("res://shaders/stage_asphalt.gdshader")
	asphalt.set_shader_parameter("aggregate", _load_tex("road_asphalt_coastal.png"))
	asphalt.set_shader_parameter("wear", _load_tex("road_asphalt_basic.png"))
	asphalt.set_shader_parameter("half_width", road_half_width)
	asphalt.set_shader_parameter("ring_road", not is_stage_track)
	_mats["asphalt"] = asphalt
	if is_stage_track:
		var barrier := ShaderMaterial.new()
		barrier.shader = preload("res://shaders/stage_barrier.gdshader")
		barrier.set_shader_parameter("concrete", _load_tex("bridge_concrete.png"))
		_mats["guardrail"] = barrier
		# Square paving texels across the 1.4 m shoulder.
		_mats["curb"] = _make_mat(
			"sidewalk_a.png", Color(0.93, 0.90, 0.86), 0.93, 0.0, false, Vector3(0.5, 2.98, 1.0)
		)
	else:
		_mats["curb"] = _make_mat("sidewalk_a.png", Color(0.92, 0.93, 0.95), 0.88, 0.03)
		_mats["guardrail"] = _make_mat("fence_concrete.png", Color(0.95, 0.96, 0.98), 0.65, 0.18)
	_road_materials.append(_mats["asphalt"])
	_mats["curb"].vertex_color_use_as_albedo = true
	_mats["curb"].vertex_color_is_srgb = false
	_mats["concrete"] = _make_mat(
		"bridge_concrete.png",
		Color(0.94, 0.95, 0.94),
		0.86,
		0.04,
		false,
		Vector3(0.08, 0.08, 0.08),
		true
	)
	var apron_mat := StandardMaterial3D.new()
	apron_mat.albedo_color = Color(0.76, 0.78, 0.80)
	var apron_tex_path := "res://assets/textures/env_hq/roof_concrete_clean.png"
	if ResourceLoader.exists(apron_tex_path):
		apron_mat.albedo_texture = load(apron_tex_path) as Texture2D
	else:
		var fallback_apron := "res://assets/textures/env/concrete_port.png"
		if ResourceLoader.exists(fallback_apron):
			apron_mat.albedo_texture = load(fallback_apron) as Texture2D
	apron_mat.roughness = 0.88
	apron_mat.metallic = 0.02
	apron_mat.uv1_scale = Vector3(0.08, 0.08, 0.08)
	apron_mat.uv1_triplanar = true
	apron_mat.uv1_world_triplanar = true
	apron_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_mats["coping_apron"] = apron_mat
	var tunnel_inner := _make_mat(
		"concrete_panel.png",
		Color(0.42, 0.44, 0.48),
		0.86,
		0.05,
		false,
		Vector3(0.08, 0.08, 0.08),
		true
	)
	tunnel_inner.emission_enabled = true
	tunnel_inner.emission = Color(0.56, 0.44, 0.30, 1.0)
	tunnel_inner.emission_energy_multiplier = 0.18
	_mats["tunnel_inner"] = tunnel_inner
	_mats["tunnel_portal"] = _make_mat(
		"concrete_panel.png",
		Color(0.86, 0.88, 0.89),
		0.82,
		0.05,
		false,
		Vector3(0.06, 0.06, 0.06),
		true
	)

	var light_mat := StandardMaterial3D.new()
	light_mat.albedo_color = Color(1.0, 0.94, 0.78, 1.0)
	light_mat.emission_enabled = true
	light_mat.emission = Color(1.0, 0.88, 0.62, 1.0)
	light_mat.emission_energy_multiplier = 3.2
	_mats["tunnel_led"] = light_mat

	var steel_mat := StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.84, 0.88, 0.94, 1.0)
	steel_mat.roughness = 0.34
	steel_mat.metallic = 0.65
	_mats["steel"] = steel_mat

	var sign_green := StandardMaterial3D.new()
	sign_green.albedo_color = Color(0.06, 0.42, 0.28, 1.0)
	sign_green.roughness = 0.42
	sign_green.metallic = 0.18
	_mats["sign_green"] = sign_green

	var start_mat := StandardMaterial3D.new()
	start_mat.albedo_color = Color(0.06, 0.44, 0.72, 1.0)
	start_mat.roughness = 0.38
	start_mat.metallic = 0.15
	_mats["start_banner"] = start_mat

	var finish_mat := StandardMaterial3D.new()
	finish_mat.albedo_color = Color(0.84, 0.24, 0.08, 1.0)
	finish_mat.roughness = 0.38
	finish_mat.metallic = 0.15
	_mats["finish_banner"] = finish_mat


# The same closed perimeter runs through loaded and unloaded city chunks. At a
# junction only its outer edge gets a wall, never the seam between the two roads.
func _append_boundary(
	visual: SurfaceTool, walls: SurfaceTool, a: Vector3, b: Vector3, u: float, closed: bool
) -> void:
	var inward := Vector3.UP.cross(b - a).normalized()
	var top := Vector3.UP * (1.43 if closed else 0.88)
	var uv_a := Vector2(u, 0)
	var uv_b := Vector2(u + a.distance_to(b), 0)
	var uv_h := Vector2(0, top.y)
	if not closed:
		uv_a = Vector2(uv_a.x * 0.15, 1)
		uv_b = Vector2(uv_b.x * 0.15, 1)
		uv_h = Vector2.UP
	_push_inward_wall_quad_uv(
		visual, a, b, b + top, a + top, inward, uv_a, uv_b, uv_b + uv_h, uv_a + uv_h
	)
	# Extend the collider below the curb and above the visible panel for jumps.
	_push_inward_wall_quad_uv(
		walls, a - Vector3.UP, b - Vector3.UP, b + Vector3.UP * 5, a + Vector3.UP * 5,
		inward, Vector2.ZERO, Vector2.ONE, Vector2.ONE, Vector2.ZERO
	)


func _build_drive_area(
	file: FileAccess,
	curbs: SurfaceTool,
	rail: SurfaceTool,
	walls: SurfaceTool,
	blocks: SurfaceTool,
	has_markings: bool,
	lamps: RoadLamps
) -> bool:
	var length := file.get_32()
	var payload := file.get_buffer(file.get_length() - file.get_position())
	var data := payload.decompress(length, FileAccess.COMPRESSION_DEFLATE)
	if data.size() != length or length < 12:
		return false
	var vertices := data.decode_u32(0)
	var spans := data.decode_u32(4)
	var count := data.decode_u32(8)
	var flags := 12 + vertices * 12
	var indices := flags + spans
	var marks_off := indices + count * 2
	var expected_len := marks_off + (vertices * 9 if has_markings else 0)
	if spans > vertices or count % 3 != 0 or expected_len != length:
		return false
	var points := data.slice(12, flags).to_vector3_array()
	for i in points.size():
		points[i].y += TRACK_Y_OFFSET
	var mark_s := PackedFloat32Array()
	var vn_off := 0
	var hw_off := 0
	var ls_off := 0
	var mk_off := 0
	var pools := PackedFloat32Array()
	if has_markings:
		mark_s = data.slice(marks_off, marks_off + vertices * 4).to_float32_array()
		vn_off = marks_off + vertices * 4
		hw_off = vn_off + vertices * 2
		ls_off = hw_off + vertices
		mk_off = ls_off + vertices
		pools = lamps.bake_branches(points, data.slice(flags, indices), data.slice(mk_off), under_overpass)
		# The branch deck has no side beam. Return its edge down to each
		# bracket, following the slope, in the existing opaque curb batch.
		curbs.set_color(Color(0.38, 0.40, 0.44))
		for i in lamps.branch_mounts:
			var span := points[i + 1] - points[i]
			var mid := points[i] + span * 0.5
			var half := span * (0.34 / span.length())
			var down := Vector3.DOWN * 0.56
			_push_inward_wall_quad_uv(
				curbs, mid - half, mid + half, mid + half + down, mid - half + down,
				span.cross(Vector3.UP), Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN
			)
	var deck := SurfaceTool.new()
	deck.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(indices, marks_off, 2):
		var vi := data.decode_u16(i)
		var point := points[vi]
		if has_markings:
			var v_n := float(data.decode_s16(vn_off + vi * 2)) / 4096.0
			var v_hw := 4.0 + float(data[hw_off + vi]) * 0.05
			var v_ls := float(data.decode_s8(ls_off + vi)) / 127.0
			var v_mk := float(data[mk_off + vi]) / 255.0
			deck.set_uv(Vector2(mark_s[vi], v_n))
			deck.set_uv2(Vector2(v_hw, v_ls))
			deck.set_color(Color(pools[vi], 0.0, 0.0, v_mk))
		else:
			deck.set_uv(Vector2(point.x, point.z) * 0.15)
			deck.set_uv2(Vector2(6.5, 0.0))
			deck.set_color(Color(0.0, 0.0, 0.0, 0.0))
		deck.add_vertex(point)
	deck.generate_normals()
	deck.index()
	var mesh := deck.commit()
	var asphalt := _roam_asphalt()
	_mats["roam_asphalt"] = asphalt
	_mats["asphalt"].set_shader_parameter("open_road", true)
	asphalt.set_shader_parameter("open_road", true)
	_road_materials.append(asphalt)
	mesh.surface_set_material(0, asphalt)
	var surface := MeshInstance3D.new()
	surface.name = "OpenStageRoads"
	surface.mesh = mesh
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(surface)
	_add_track_collider("OpenStageCollider", mesh, "track_asphalt")

	_build_roam_chevrons(points, data.slice(flags, indices))
	(_mats["guardrail"] as StandardMaterial3D).cull_mode = BaseMaterial3D.CULL_DISABLED
	var u := 0.0
	for i in range(spans - 1):
		var kind := data[flags + i]
		if kind == 0:
			continue
		if i == 0 or data[flags + i - 1] != kind:
			u = 0.0
			if kind == 2:
				# Centre the repeating signs on the whole barricade, including bends.
				var run := 0.0
				var j := i
				while j < spans - 1 and data[flags + j] == 2:
					run += points[j].distance_to(points[j + 1])
					j += 1
				u = -run * 0.5 + 2.0 * (maxf(1, roundf(run / 4.0)) - 1.0)
		var a := points[i]
		var b := points[i + 1]
		_append_boundary(blocks if kind == 2 else rail, walls, a, b, u, kind == 2)
		u += a.distance_to(b)
	return true


func _add_track_collider(body_name: String, mesh: ArrayMesh, surface: String) -> void:
	var body := StaticBody3D.new()
	body.name = body_name
	if surface == "wall":
		# Keep layer 1 for cars and cameras. Flying props query only vertical walls.
		body.collision_layer |= GUARDRAIL_LAYER
	body.set_meta("surface_type", surface)
	var col := CollisionShape3D.new()
	col.shape = mesh.create_trimesh_shape()
	body.add_child(col)
	add_child(body)


func _collect_lamp_indices(barriers: Dictionary) -> PackedInt32Array:
	# Advance a pair to the next clear sample, keeping the light pools and
	# street-name sign exclusions tied to the final positions.
	var occupied := barriers.duplicate()
	var start := get_start_sample_index() if is_stage_track else ROUTE_GANTRY_IDX
	for gate: int in [start, get_finish_sample_index()]:
		occupied[gate] = true
		if is_stage_track:
			occupied[gate - 3] = true
			occupied[gate + 3] = true
	for sign in stage_meta.get("chevrons", []):
		occupied[int(sign[0])] = true
	var indices := PackedInt32Array()
	var last_s := -999.0
	for i in samples.size():
		var s: Dictionary = samples[i]
		if float(s.s) - last_s < 42.0 or occupied.has(i) or s.get("kind", "") in ["tunnel", "ramp"]:
			continue
		last_s = float(s.s)
		indices.append(i)
	return indices


# RGB: stage = braking, cornering, both lanterns; ring road = left lantern,
# right lantern, tunnel LED. Bake at the actual fixtures, after junction cuts.
func _build_road_lighting(lamps: RoadLamps) -> PackedColorArray:
	var data := PackedColorArray()
	data.resize(samples.size())
	data.fill(Color.BLACK)
	if is_stage_track:
		for i in samples.size():
			var fwd := get_sample_fwd(i)
			var braking := smoothstep(0.025, 0.38, 1.0 - fwd.dot(get_sample_fwd(i + 7)))
			var turn := (get_sample_fwd(i + 3) - get_sample_fwd(i - 3)).dot(get_sample_right(i))
			data[i] = Color(braking, clampf(0.5 + turn * 0.48, 0.0, 1.0), 0.0)
	else:
		_build_tunnels(data)
	_build_streetlamps(data, lamps)
	return data


func _bake_pool(data: PackedColorArray, idx: int, channel: int, radius: float) -> void:
	var origin := get_sample_distance(idx)
	for step: int in [-1, 1]:
		var i := idx
		while i >= 0 and i < data.size():
			var weight := 1.0 - absf(get_sample_distance(i) - origin) / radius
			if weight <= 0.0:
				break
			var c := data[i]
			c[channel] = maxf(c[channel], weight)
			data[i] = c
			i += step


# Each segment has its own vertices. Use four bands of the spare alpha channel
# to identify the finish and interpolate across the segment without decals.
enum RoadDetail { JOINT, CROSSING, COVER, REPAIR }


func has_roadblock(i: int, side: int) -> bool:
	var slot := 2 * i + (1 if side > 0 else 0)
	return slot >= 0 and slot < _race_blocks.size() and _race_blocks[slot] != 0


func _stage_details(blocks: PackedByteArray) -> Dictionary:
	var details := {}
	var last_crossing := -INF
	var last_joint := -INF
	var last_cover := -INF
	var last_repair := -INF
	for k in mini(stage_meta.label_spans.size(), stage_meta.edges.size()):
		var span: Array = stage_meta.label_spans[k]
		var urban: bool = stage_meta.edges[k].id in ["S2", "S3", "S4", "S5", "S7", "F1"]
		var first := maxi(int(span[0]), get_start_sample_index() + 12)
		var end := mini(int(span[1]) + 1, get_finish_sample_index() - 10)
		for i in range(first, end):
			var s := get_sample_distance(i)
			var junction := blocks[2 * i] or blocks[2 * i + 1]
			if samples[i].kind == "bridge":
				if s - last_joint >= 48.0:
					details[i] = RoadDetail.JOINT
					last_joint = s
			elif urban and junction:
				# Place one crossing on the approach to a straight city junction.
				if (
					s - last_crossing > 180.0 and not (blocks[2 * i - 2] or blocks[2 * i - 1])
					and samples[i - 1].kind == "open"
					and get_sample_fwd(i - 4).dot(get_sample_fwd(i + 4)) > 0.97
				):
					details[i - 1] = RoadDetail.CROSSING
					last_crossing = s
			elif urban and s - last_cover > 125.0 and i % 7 == 2:
				details[i] = RoadDetail.COVER
				last_cover = s
			elif not junction and s - last_repair > 210.0 and (i * 17) % 37 < 3:
				details[i] = RoadDetail.REPAIR
				last_repair = s
	return details


func _ring_details() -> Dictionary:
	var details := {}
	var last_joint := -INF
	var rng := RandomNumberGenerator.new()
	rng.seed = 7819
	var next_pit := 300.0
	for i in range(1, samples.size() - 1):
		var s := get_sample_distance(i)
		if str(samples[i].get("kind", "")) == "bridge":
			if s - last_joint >= 48.0:
				details[i] = RoadDetail.JOINT
				last_joint = s
		elif s >= next_pit and samples[i].kind == "open" and samples[i + 1].kind == "open":
			potholes.place(get_sample_pos(i), get_sample_right(i), get_sample_half_width(i), rng, _mats.asphalt)
			next_pit = s + rng.randf_range(300.0, 495.0)
	return details


# Both modes use the timed splines. Only seed each shared road once on the open deck.
func _place_stage_potholes(stage: Dictionary, details: Dictionary, used_edges: Dictionary) -> void:
	var mat: ShaderMaterial = _mats.asphalt if is_stage_track else _mats.roam_asphalt
	var rng := RandomNumberGenerator.new()
	var points: Array = stage.pts
	for k in mini(stage.label_spans.size(), stage.edges.size()):
		var edge: String = stage.edges[k].id
		if used_edges.has(edge) or edge == "S4":  # Zhonggushan tunnel corridor
			continue
		used_edges[edge] = true
		var span: Array = stage.label_spans[k]
		var first := maxi(int(span[0]), int(stage.start_idx)) + 12
		var end := mini(int(span[1]), int(stage.finish_idx)) - 10
		var mountain := edge.begins_with("M") or edge in ["S6", "F2", "F3", "F4"]
		rng.seed = edge.hash()
		var i := first + rng.randi_range(3, 12)
		while i < end:
			var p: Array = points[i]
			if int(p[3]) != 0 or details.has(i) or has_roadblock(i, -1) or has_roadblock(i, 1):
				i += 1
				continue
			var a: Array = points[i - 1]
			var b: Array = points[i + 1]
			var right := Vector3(a[2] - b[2], 0, b[0] - a[0]).normalized()
			var pos := Vector3(p[0], p[1] + TRACK_Y_OFFSET, p[2])
			var hw := float(p[5]) if p.size() >= 6 else float(stage.width_m) * 0.5
			# The open deck is cut out around the ring, including its kerbs.
			# Allow for half a coarse sample step and the lateral wheel offset.
			var clearance := hw + road_half_width + 2.0
			if is_stage_track or _scan_samples(pos, 0, samples.size(), -1, clearance * clearance + 144.0) < 0:
				potholes.place(pos, right, hw, rng, mat)
			# 5 m per sample. Keep the wider arterials cleaner than mountain passes.
			if mountain:
				i += rng.randi_range(20, 40)
			elif hw >= 7.5:
				i += rng.randi_range(60, 100)
			else:
				i += rng.randi_range(30, 60)


func _build_road_curbs_and_colliders() -> void:
	var lamps := RoadLamps.new()
	var road_st := SurfaceTool.new()
	road_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var curb_st := SurfaceTool.new()
	curb_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rail_st := SurfaceTool.new()
	rail_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var col_st := SurfaceTool.new()
	col_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var curb_col_st := SurfaceTool.new()
	curb_col_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var wall_col_st := SurfaceTool.new()
	wall_col_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var deck_skirt_st := SurfaceTool.new()
	deck_skirt_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var block_st := SurfaceTool.new()
	block_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var block_mat := ShaderMaterial.new()
	block_mat.shader = preload("res://shaders/road_closed.gdshader")
	_race_blocks.clear()
	street_joins.clear()
	street_aprons.clear()
	_street_cells.clear()
	_overpass_cells.clear()
	has_drive_area = false
	var file := FileAccess.open(DRIVE_AREA_PATH, FileAccess.READ)
	var magic := file.get_buffer(4).get_string_from_ascii() if file else ""
	if file and (magic == "XDA3" or magic == "XDA2"):
		var header := file.get_pascal_string()
		if is_stage_track:
			_race_blocks.resize((samples.size() - 1) * 2)
			var masks: Dictionary = JSON.parse_string(header)
			for slot in masks.get(stage_meta.id, []):
				if int(slot) >= 0 and int(slot) < _race_blocks.size():
					_race_blocks[int(slot)] = 1
		else:
			var info: Dictionary = JSON.parse_string(header)
			street_aprons = info.get("roam_aprons", {})
			for op in info.get("roam_openings", []):
				var join := Vector4(op[0], op[2], op[1], op[3])
				var rid := int(op[4])
				if not street_joins.has(rid):
					street_joins[rid] = []
				street_joins[rid].append(join)
				_index_clearance(_street_cells, join)
			# Extra asphalt inside the bend needs a flat curb and no lamp or
			# plant roots. Only the original openings affect street heights.
			for corner in info.get("roam_corners", []):
				_index_clearance(_street_cells, Vector4(corner[0], corner[2], corner[1], corner[3]))
			for deck in info.get("roam_overpasses", []):
				_index_clearance(_overpass_cells, Vector4(deck[0], deck[2], deck[1], deck[3]))
			has_drive_area = _build_drive_area(
				file, curb_st, rail_st, wall_col_st, block_st, magic == "XDA3", lamps
			)
	var open_stages: Array = []
	if has_drive_area:
		open_stages = _read_stage_network().get("stages", [])
	else:
		if not is_stage_track:
			push_error("Missing drive area. Rebuild with tools/xiamen/build_drive_area.py")
		# Close the absolute ends only, leaving all six grid slots and the full runoff.
		for idx in [0, samples.size() - 1]:
			var p := get_sample_pos(idx)
			var end_woff := get_sample_half_width(idx) + CURB_WIDTH
			var side := get_sample_right(idx) * end_woff * (1.0 if idx == 0 else -1.0)
			_append_boundary(block_st, wall_col_st, p - side, p + side, -end_woff, true)
	var surface_data := _build_road_lighting(lamps)
	var wall_col_h := 5.0
	var bridge_section := 0
	var details := _stage_details(_race_blocks) if not _race_blocks.is_empty() else (
		_ring_details() if not is_stage_track else {}
	)
	if is_stage_track:
		_place_stage_potholes(stage_meta, details, {})
	elif has_drive_area:
		var used_edges := {}
		for stage in open_stages:
			_place_stage_potholes(stage, {}, used_edges)
	for i in range(samples.size() - 1):
		var a: Dictionary = samples[i]
		var b: Dictionary = samples[i + 1]
		var pa := Vector3(float(a["x"]), float(a["y"]) + TRACK_Y_OFFSET, float(a["z"]))
		var pb := Vector3(float(b["x"]), float(b["y"]) + TRACK_Y_OFFSET, float(b["z"]))
		var ra := Vector3(float(a["rx"]), 0.0, float(a["rz"]))
		var rb := Vector3(float(b["rx"]), 0.0, float(b["rz"]))
		var sa := float(a["s"])
		var sb := float(b["s"])
		var hw_a := get_sample_half_width(i)
		var hw_b := get_sample_half_width(i + 1)
		var wall_off_a := hw_a + CURB_WIDTH
		var wall_off_b := hw_b + CURB_WIDTH
		var uv2_a := Vector2(hw_a, get_sample_lane_sig(i))
		var uv2_b := Vector2(hw_b, get_sample_lane_sig(i + 1))
		# Cull road and underside in short sections. Collision stays continuous.
		var section := floori(sa / 480.0)
		if section != bridge_section:
			_commit_road_surface(road_st, "AsphaltSection_%d" % bridge_section, _mats["asphalt"])
			road_st = SurfaceTool.new()
			road_st.begin(Mesh.PRIMITIVE_TRIANGLES)
			_commit_road_surface(deck_skirt_st, "MainBridgeSkirts_%d" % bridge_section, _mats["concrete"], true)
			deck_skirt_st = SurfaceTool.new()
			deck_skirt_st.begin(Mesh.PRIMITIVE_TRIANGLES)
			bridge_section = section
		# Both stages and the Huandao ring road use metres along the centreline for shader lane markings.
		var u0 := sa
		var u1 := sb

		var ca := surface_data[i]
		var cb := surface_data[i + 1]
		if details.has(i):
			ca.a = (details[i] + 0.125) * 0.25
			cb.a = (details[i] + 0.875) * 0.25
		# U follows the centreline, V spans the full width from left to right; UV2 carries (hw, lane_sig).
		var r0 := pa - ra * hw_a
		var r1 := pa + ra * hw_a
		var r2 := pb + rb * hw_b
		var r3 := pb - rb * hw_b
		_push_up_quad_uv(
			road_st,
			r0,
			r1,
			r2,
			r3,
			Vector2(u0, 0.0),
			Vector2(u0, 1.0),
			Vector2(u1, 1.0),
			Vector2(u1, 0.0),
			ca, ca, cb, cb,
			uv2_a, uv2_a, uv2_b, uv2_b, true
		)
		_push_up_quad_uv(
			col_st, r0, r1, r2, r3, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN
		)
		if is_stage_track:
			# Solid underside concrete slab so elevated mountain hairpins look solid from below
			var u_off := Vector3(0.0, -1.1, 0.0)
			var b0 := pa - ra * wall_off_a + u_off
			var b1 := pa + ra * wall_off_a + u_off
			var b2 := pb + rb * wall_off_b + u_off
			var b3 := pb - rb * wall_off_b + u_off
			_push_inward_wall_quad_uv(
				deck_skirt_st,
				b0,
				b1,
				b2,
				b3,
				Vector3.DOWN,
				Vector2(sa * 0.08, 0.0),
				Vector2(sa * 0.08, 1.0),
				Vector2(sb * 0.08, 1.0),
				Vector2(sb * 0.08, 0.0),
			)

		# Left and right shoulders/curbs + sleek low guardrail wall
		var is_bridge := str(a.get("kind", "")) == "bridge"
		var rail_h := 0.92 if (is_bridge or is_stage_track) else 0.78  # Clear side guardrail framing
		for side_v in [-1.0, 1.0]:
			var side: float = float(side_v)
			var c_in_a: Vector3 = pa + ra * (side * hw_a)
			var c_out_a: Vector3 = pa + ra * (side * wall_off_a)
			var c_in_b: Vector3 = pb + rb * (side * hw_b)
			var c_out_b: Vector3 = pb + rb * (side * wall_off_b)
			# Share the height of each curb vertex with its neighbouring quad.
			var flat_a := has_drive_area and at_street_join(c_out_a, 1.0)
			var flat_b := has_drive_area and at_street_join(c_out_b, 1.0)
			var lift_in := Vector3.ZERO
			var lift_out := Vector3.UP * CURB_HEIGHT
			_push_up_quad_uv(
				curb_st,
				c_in_a + lift_in,
				c_out_a if flat_a else c_out_a + lift_out,
				c_out_b if flat_b else c_out_b + lift_out,
				c_in_b + lift_in,
				Vector2(0.0, sa * 0.12),
				Vector2(1.0, sa * 0.12),
				Vector2(1.0, sb * 0.12),
				Vector2(0.0, sb * 0.12),
				Color(0.93, 0.93, 0.94), Color(0.38, 0.40, 0.44),
				Color(0.38, 0.40, 0.44), Color(0.93, 0.93, 0.94)
			)
			_push_up_quad_uv(
				curb_col_st,
				c_in_a + lift_in,
				c_out_a if flat_a else c_out_a + lift_out,
				c_out_b if flat_b else c_out_b + lift_out,
				c_in_b + lift_in,
				Vector2.ZERO,
				Vector2.RIGHT,
				Vector2.ONE,
				Vector2.DOWN
			)

			var inward_n := -(ra + rb).normalized() * side
			# Concrete side beam underneath elevated bridge deck (ends at y=0 to avoid coplanar overlap with guardrail)
			if is_bridge or pa.y > 0.6 or pb.y > 0.6:
				var sk_in_a := -ra * (side * 0.25)
				var sk_in_b := -rb * (side * 0.25)
				_push_inward_wall_quad_uv(
					deck_skirt_st,
					c_out_a + Vector3(0.0, -1.1, 0.0),
					c_out_b + Vector3(0.0, -1.1, 0.0),
					c_out_b,
					c_out_a,
					-inward_n,
					Vector2(sa * 0.08, 1.0),
					Vector2(sb * 0.08, 1.0),
					Vector2(sb * 0.08, 0.0),
					Vector2(sa * 0.08, 0.0),
				)
				_push_inward_wall_quad_uv(
					deck_skirt_st,
					c_out_a + sk_in_a + Vector3(0.0, -1.1, 0.0),
					c_out_b + sk_in_b + Vector3(0.0, -1.1, 0.0),
					c_out_b + sk_in_b,
					c_out_a + sk_in_a,
					inward_n,
					Vector2(sa * 0.08, 1.0),
					Vector2(sb * 0.08, 1.0),
					Vector2(sb * 0.08, 0.0),
					Vector2(sa * 0.08, 0.0),
				)
			if has_drive_area:
				continue
			if has_roadblock(i, side):
				var start := c_out_a if side > 0 else c_out_b
				var end := c_out_b if side > 0 else c_out_a
				_append_boundary(block_st, wall_col_st, start, end, -0.5 * start.distance_to(end), true)
				continue
			# Outer low barrier visual (two separated single-sided faces: 0.10m thick, zero Z-fighting)
			# + single-sided inward-facing collision wall
			var w0 := c_out_a
			var w1 := c_out_b
			var w2 := c_out_b + Vector3(0.0, rail_h, 0.0)
			var w3 := c_out_a + Vector3(0.0, rail_h, 0.0)
			var rail_thick_a := ra * (side * 0.10)
			var rail_thick_b := rb * (side * 0.10)
			_push_inward_wall_quad_uv(
				rail_st,
				w0,
				w1,
				w2,
				w3,
				inward_n,
				Vector2(sa * 0.15, 1.0),
				Vector2(sb * 0.15, 1.0),
				Vector2(sb * 0.15, 0.0),
				Vector2(sa * 0.15, 0.0)
			)
			_push_inward_wall_quad_uv(
				rail_st,
				w0 + rail_thick_a,
				w1 + rail_thick_b,
				w2 + rail_thick_b,
				w3 + rail_thick_a,
				-inward_n,
				Vector2(sa * 0.15, 1.0),
				Vector2(sb * 0.15, 1.0),
				Vector2(sb * 0.15, 0.0),
				Vector2(sa * 0.15, 0.0),
			)
			_push_inward_wall_quad_uv(
				wall_col_st,
				w0,
				w1,
				c_out_b + Vector3(0.0, wall_col_h, 0.0),
				c_out_a + Vector3(0.0, wall_col_h, 0.0),
				inward_n,
				Vector2.ZERO,
				Vector2.ONE,
				Vector2.ONE,
				Vector2.ZERO,
			)

	_commit_road_surface(deck_skirt_st, "MainBridgeSkirts_%d" % bridge_section, _mats["concrete"], true)
	_commit_road_surface(block_st, "ClosedRoadBarriers", block_mat)
	_commit_road_surface(road_st, "MainRoadAsphalt", _mats["asphalt"])
	_commit_road_surface(curb_st, "MainRoadCurbs", _mats["curb"])
	_commit_road_surface(rail_st, "MainRoadGuardrails", _mats["guardrail"])

	# Separate road / curb / barrier collision bodies with semantic surface_type metadata.
	for cpair in [
		["HuandaoMainCollider", col_st, "track_asphalt"],
		["HuandaoMainCurbCollider", curb_col_st, "curb"],
		["HuandaoMainWallCollider", wall_col_st, "wall"],
	]:
		var cst: SurfaceTool = cpair[1]
		cst.generate_normals()
		var cmesh := cst.commit()
		if cmesh.get_surface_count() == 0:
			continue
		_add_track_collider(str(cpair[0]), cmesh, str(cpair[2]))


func _commit_road_surface(st: SurfaceTool, label: String, material: Material, shadow := false) -> void:
	st.generate_normals()
	st.index()
	var mesh := st.commit()
	if mesh.get_surface_count() == 0:
		return
	mesh.surface_set_material(0, material)
	var mi := MeshInstance3D.new()
	mi.name = label
	mi.mesh = mesh
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_bridge_piers() -> void:
	var pier_xforms: Array[Transform3D] = []
	var last_s := -999.0
	for i in range(samples.size()):
		var s: Dictionary = samples[i]
		var kind := str(s.get("kind", ""))
		if kind != "bridge":
			continue
		var y := float(s["y"]) + TRACK_Y_OFFSET
		var surf_y := float(s.get("surface_y", SEA_Y))
		var bottom_y := minf(SEA_Y - 1.5, surf_y - 3.0)
		var pier_h := (y - 0.5) - bottom_y
		if pier_h < 1.2:
			continue
		var cur_s := float(s["s"])
		if cur_s - last_s < 46.0:
			continue
		var px := float(s["x"])
		var pz := float(s["z"])
		# Keep piers clear of the Yanwu Interchange lower underpass ramps crossing beneath the viaduct.
		if Vector2(px, pz).distance_to(Vector2(-4102.0, 6240.0)) < 24.0:
			continue
		last_s = cur_s
		var p := Vector3(px, 0.0, pz)
		var r := Vector3(float(s["rx"]), 0.0, float(s["rz"]))
		var cy := bottom_y + pier_h * 0.5
		var pier_off := clampf(get_sample_half_width(i) * 0.62, 3.6, 7.2)
		for side_v in [-pier_off, pier_off]:
			var side: float = float(side_v)
			var pos: Vector3 = p + r * side + Vector3(0.0, cy, 0.0)
			pier_xforms.append(Transform3D(Basis.from_scale(Vector3(1.0, pier_h, 1.0)), pos))

	if pier_xforms.is_empty():
		return
	var pm := CylinderMesh.new()
	pm.top_radius = 1.25
	pm.bottom_radius = 1.45
	pm.height = 1.0
	pm.radial_segments = 8
	pm.material = _mats["concrete"]
	_add_multimesh("BridgePiers", pm, pier_xforms, false)


func _build_tunnels(data: PackedColorArray) -> void:
	var inner_st := SurfaceTool.new()
	inner_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trench_st := SurfaceTool.new()
	trench_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	trench_st.set_smooth_group(-1)  # Flat per-face normals prevent 90° wall/cap bleeding & sawtooth shadow bands
	var coping_st := SurfaceTool.new()
	coping_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var led_xforms: Array[Transform3D] = []
	var tunnel_flare_xforms: Array[Transform3D] = []
	var tunnel_guide_xforms: Array[Transform3D] = []
	_tunnel_light_positions.clear()

	var arch_segs := 12

	for t_var in tunnels:
		var t: Dictionary = t_var
		var t_name := str(t.get("name", "隧道"))
		var t_kind := str(t.get("tunnel_kind", "mountain"))

		if t_kind == "underpass":
			var ci0_u := clampi(int(t.get("covered_start_idx", t["start_idx"])), 0, samples.size() - 1)
			var ci1_u := clampi(int(t.get("covered_end_idx", t["end_idx"])), ci0_u, samples.size() - 1)
			var u_wall_r := get_sample_half_width((ci0_u + ci1_u) / 2) + 1.65
			_build_underpass_tunnel(
				t,
				t_name,
				u_wall_r,
				inner_st,
				trench_st,
				coping_st,
				led_xforms,
				tunnel_flare_xforms,
				data,
				tunnel_guide_xforms
			)
			continue

		var i0 := clampi(int(t["start_idx"]), 0, samples.size() - 2)
		var i1 := clampi(int(t["end_idx"]), i0 + 1, samples.size() - 1)
		var t_hw := get_sample_half_width((i0 + i1) / 2)
		var arch_r := t_hw + 1.65  # 0.15m clearance behind 0.10m-thick guardrail outer face

		# Smooth single-sided strictly inward-facing arch vault shell for mountain bore tunnels
		inner_st.set_smooth_group(0)
		for i in range(i0, i1):
			var a: Dictionary = samples[i]
			var b: Dictionary = samples[i + 1]
			var pa := Vector3(float(a["x"]), float(a["y"]) + TRACK_Y_OFFSET, float(a["z"]))
			var pb := Vector3(float(b["x"]), float(b["y"]) + TRACK_Y_OFFSET, float(b["z"]))
			var ra := Vector3(float(a["rx"]), 0.0, float(a["rz"]))
			var rb := Vector3(float(b["rx"]), 0.0, float(b["rz"]))
			var va := float(a["s"]) * 0.08
			var vb := float(b["s"]) * 0.08
			var center_mid := (pa + pb) * 0.5 + Vector3(0.0, TUNNEL_CLEAR_HEIGHT * 0.35, 0.0)

			for k in range(arch_segs):
				var t0 := float(k) / float(arch_segs)
				var t1 := float(k + 1) / float(arch_segs)
				var ang0 := PI * t0
				var ang1 := PI * t1
				var off0 := Vector2(-cos(ang0) * arch_r, sin(ang0) * TUNNEL_CLEAR_HEIGHT)
				var off1 := Vector2(-cos(ang1) * arch_r, sin(ang1) * TUNNEL_CLEAR_HEIGHT)
				var y0 := -1.2 if k == 0 else off0.y
				var y1 := -1.2 if k == arch_segs - 1 else off1.y
				var v0 := pa + ra * off0.x + Vector3(0.0, y0, 0.0)
				var v1 := pa + ra * off1.x + Vector3(0.0, y1, 0.0)
				var v2 := pb + rb * off1.x + Vector3(0.0, y1, 0.0)
				var v3 := pb + rb * off0.x + Vector3(0.0, y0, 0.0)
				var qmid := (v0 + v1 + v2 + v3) * 0.25
				var inward_n := (center_mid - qmid).normalized()
				_push_inward_wall_quad_uv(
					inner_st,
					v0,
					v1,
					v2,
					v3,
					inward_n,
					Vector2(t0 * 2.0, va),
					Vector2(t1 * 2.0, va),
					Vector2(t1 * 2.0, vb),
					Vector2(t0 * 2.0, vb),
				)

		var last_ls := -999.0
		for i in range(i0 + 1, i1):
			var s: Dictionary = samples[i]
			var cs := float(s["s"])
			if cs - last_ls < 16.0:
				continue
			last_ls = cs
			var road_y := float(s["y"]) + TRACK_Y_OFFSET
			var p := Vector3(
				float(s["x"]),
				road_y + TUNNEL_CLEAR_HEIGHT - 0.55,
				float(s["z"])
			)
			var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
			var rgt := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()
			var led_basis := Basis.looking_at(fwd, Vector3.UP)
			led_xforms.append(Transform3D(led_basis, p))
			_tunnel_light_positions.append(p - Vector3(0.0, 0.45, 0.0))
			tunnel_flare_xforms.append(Transform3D(Basis.IDENTITY, p - Vector3(0.0, 0.28, 0.0)))
			_bake_pool(data, i, 2, 18.0)
			var g_hw := get_sample_half_width(i)
			for side: float in [-1.0, 1.0]:
				var gp: Vector3 = (
					Vector3(float(s["x"]), road_y + 1.35, float(s["z"]))
					+ rgt * (side * (g_hw + 1.12))
				)
				tunnel_guide_xforms.append(Transform3D(led_basis, gp))

		var default_portal_mesh := _build_tunnel_portal_mesh(arch_r, arch_segs)
		for end_pair in [[i0, -1.0], [i1, 1.0]]:
			var idx: int = end_pair[0]
			var dir_sign: float = end_pair[1]
			var wings := _get_portal_wings(t_name, dir_sign)
			var pmesh := (
				default_portal_mesh
				if is_equal_approx(wings.x, 17.0) and is_equal_approx(wings.y, 17.0)
				else _build_tunnel_portal_mesh(arch_r, arch_segs, wings.x, wings.y)
			)
			_add_tunnel_portal(idx, dir_sign, t_name, pmesh)

	for pair in [
		[
			"HuandaoTunnelsShell",
			inner_st,
			_mats["tunnel_inner"],
			GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		],
		[
			"UnderpassRetainingWalls",
			trench_st,
			_mats["tunnel_portal"],
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		],
		[
			"UnderpassCopingApron",
			coping_st,
			_mats["coping_apron"],
			GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		],
	]:
		var st: SurfaceTool = pair[1]
		st.generate_normals()
		var mesh := st.commit()
		if mesh.get_surface_count() > 0:
			mesh.surface_set_material(0, pair[2])
			var mi := MeshInstance3D.new()
			mi.name = pair[0]
			mi.mesh = mesh
			mi.cast_shadow = pair[3]
			add_child(mi)

	if not led_xforms.is_empty():
		var led_m := BoxMesh.new()
		led_m.size = Vector3(5.6, 0.22, 1.45)
		led_m.material = _mats["tunnel_led"]
		_add_multimesh("TunnelCeilingLights", led_m, led_xforms, false)

	_build_tunnel_lighting_fx(tunnel_flare_xforms, tunnel_guide_xforms)


func _build_tunnel_lighting_fx(
	flare_xforms: Array[Transform3D],
	guide_xforms: Array[Transform3D],
) -> void:
	if not flare_xforms.is_empty():
		var fmat := StandardMaterial3D.new()
		var fpath := "%s/fx_night_flare.png" % ENV_TEX_DIR
		if ResourceLoader.exists(fpath):
			fmat.albedo_texture = load(fpath) as Texture2D
		fmat.albedo_color = Color(1.05, 0.86, 0.58, 1.0)
		fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		fmat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		fmat.disable_fog = true
		fmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		fmat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_tunnel_flare_mat = fmat

		var fm := QuadMesh.new()
		fm.size = Vector2(6.6, 1.9)
		fm.material = fmat
		_add_multimesh("TunnelLampFlares", fm, flare_xforms, false)

	if not guide_xforms.is_empty():
		var gmat := StandardMaterial3D.new()
		gmat.albedo_color = Color(1.0, 0.90, 0.68, 1.0)
		gmat.emission_enabled = true
		gmat.emission = Color(1.0, 0.82, 0.44, 1.0)
		gmat.emission_energy_multiplier = 2.6
		_tunnel_guide_mat = gmat

		var gm := BoxMesh.new()
		gm.size = Vector3(0.14, 0.26, 2.8)
		gm.material = gmat
		_add_multimesh("TunnelSideGuides", gm, guide_xforms, false)

	# 3-light dynamic OmniLight3D ceiling pool (WebGL 2 & Mobile safe, zero shadows):
	# Snaps onto the 3 nearest tunnel LED fixtures around the camera/car so real overhead
	# warm highlights sweep across the car hood & asphalt inside covered tunnels.
	for old_l in _tunnel_omni_pool:
		if old_l != null and is_instance_valid(old_l):
			old_l.queue_free()
	_tunnel_omni_pool.clear()
	for idx in range(3):
		var ol := OmniLight3D.new()
		ol.name = "TunnelPoolLight_%d" % idx
		ol.light_color = Color(1.0, 0.87, 0.68, 1.0)
		ol.light_energy = 3.2
		ol.omni_range = 34.0
		ol.omni_attenuation = 0.92
		ol.shadow_enabled = false
		ol.visible = false
		add_child(ol)
		_tunnel_omni_pool.append(ol)


func update_road_lights() -> void:
	if _lights_factor <= 0.02 and _light_count == 0:
		return
	var count := 0
	if _lights_factor > 0.02:
		var camera := get_viewport().get_camera_3d()
		for car in light_cars:
			if not is_instance_valid(car) or not car.is_visible_in_tree():
				continue
			# Match the rendered car between physics ticks, especially at racing speed.
			var xf := car.get_global_transform_interpolated()
			var axis := car.road_light_axis(-xf.basis.z)
			if not car.is_player and camera != null:
				var dist := xf.origin.distance_to(camera.global_position)
				if dist >= 110.0:
					continue
				axis.z *= 1.0 - smoothstep(75.0, 110.0, dist)
			_light_origins[count] = car.road_light_origin(xf.origin)
			_light_axes[count] = axis
			_car_half_extents[count] = car.get_obb_half_extents()
			count += 1
			if count == MAX_LIGHT_CARS:
				break
	for mat in _road_materials:
		_update_headlight_uniforms(mat, count)
		if count > 0:
			mat.set_shader_parameter("car_half_extents", _car_half_extents)
	if obstacles != null:
		_update_headlight_uniforms(obstacles.material, count)
	_light_count = count


func _update_headlight_uniforms(mat: ShaderMaterial, count: int) -> void:
	if count != _light_count:
		mat.set_shader_parameter("light_count", count)
	if count > 0:
		mat.set_shader_parameter("light_origins", _light_origins)
		mat.set_shader_parameter("light_axes", _light_axes)


func _physics_process(delta: float) -> void:
	if obstacles != null and not light_cars.is_empty():
		obstacles.step_cars(light_cars, delta)


func reset_obstacles() -> void:
	if obstacles != null:
		obstacles.reset_all()


func _process(_delta: float) -> void:
	update_road_lights()
	var vp := get_viewport()
	if vp == null:
		return
	var cam := vp.get_camera_3d()
	if cam == null:
		return
	potholes.update_view(cam.global_position)
	if _tunnel_light_positions.is_empty() or _tunnel_omni_pool.is_empty():
		return
	var focus := cam.global_position - cam.global_basis.z * 14.0
	update_tunnel_lights(focus, cam.global_position)


func update_tunnel_lights(focus_pos: Vector3, eye := Vector3.INF) -> void:
	var sites := _tunnel_light_positions
	var city := eye.is_finite() and _city_shelters(eye)
	if city:
		sites = PackedVector3Array()
		for cell in city_cells.values():
			if not cell.lights.is_empty() and cell.bounds.grow(60).has_point(Vector2(eye.x, eye.z)):
				sites.append_array(cell.lights)
		focus_pos = eye.lerp(focus_pos, 0.58)
	var n := sites.size()
	if _tunnel_omni_pool.is_empty():
		return
	const MAX_DIST_SQ: float = 95.0 * 95.0
	var best_idx: Array[int] = [-1, -1, -1]
	var best_d2: Array[float] = [MAX_DIST_SQ, MAX_DIST_SQ, MAX_DIST_SQ]

	for i in range(n):
		var d2 := focus_pos.distance_squared_to(sites[i])
		if d2 < best_d2[2]:
			if d2 < best_d2[0]:
				best_d2[2] = best_d2[1]
				best_idx[2] = best_idx[1]
				best_d2[1] = best_d2[0]
				best_idx[1] = best_idx[0]
				best_d2[0] = d2
				best_idx[0] = i
			elif d2 < best_d2[1]:
				best_d2[2] = best_d2[1]
				best_idx[2] = best_idx[1]
				best_d2[1] = d2
				best_idx[1] = i
			else:
				best_d2[2] = d2
				best_idx[2] = i

	var base_energy := lerpf(2.8, 4.8, _lights_factor) * (0.34 if city else 1.0)
	for slot in range(mini(_tunnel_omni_pool.size(), 3)):
		var ol := _tunnel_omni_pool[slot]
		var li := best_idx[slot]
		if li < 0:
			ol.visible = false
			continue
		var dist := sqrt(best_d2[slot])
		var fade := clampf(1.0 - (dist - 55.0) / 40.0, 0.0, 1.0)
		ol.visible = fade > 0.02
		if ol.visible:
			ol.omni_range = 10.0 if city else 34.0
			ol.global_position = sites[li]
			ol.light_energy = base_energy * fade


func _build_underpass_tunnel(
	t: Dictionary,
	t_name: String,
	wall_r: float,
	inner_st: SurfaceTool,
	trench_st: SurfaceTool,
	coping_st: SurfaceTool,
	led_xforms: Array[Transform3D],
	tunnel_flare_xforms: Array[Transform3D],
	data: PackedColorArray,
	tunnel_guide_xforms: Array[Transform3D],
) -> void:
	var ri0 := clampi(int(t.get("ramp_start_idx", t["start_idx"])), 0, samples.size() - 2)
	var ci0 := clampi(int(t.get("covered_start_idx", t["start_idx"])), ri0 + 1, samples.size() - 2)
	var ci1 := clampi(int(t.get("covered_end_idx", t["end_idx"])), ci0 + 1, samples.size() - 1)
	var ri1 := clampi(int(t.get("ramp_end_idx", t["end_idx"])), ci1 + 1, samples.size() - 1)
	var surf_y := float(t.get("surface_y", 5.2))
	var wall_thick := 0.45  # Solid wall thickness eliminates 0m double-sided shadow acne & Z-fighting
	var apron_y := surf_y + 0.36
	var wall_top_y := apron_y + 0.65  # Matches former parapet lip top in a single continuous wall
	var apron_w := 20.0  # Seals widened terrain cutout edges cleanly under concrete sidewalk apron
	var box_h := 7.0  # Clean rectangular cut-and-cover headroom beneath city ground (5.2m)

	# 1. Open-air U-trench retaining walls (solid 0.45m thick, single-sided faces) + top coping aprons on BOTH ramps
	for span_idx in range(2):
		var s_lo: int = ri0 if span_idx == 0 else ci1
		var s_hi: int = ci0 if span_idx == 0 else ri1
		for i in range(s_lo, s_hi):
			var a: Dictionary = samples[i]
			var b: Dictionary = samples[i + 1]
			var pa := Vector3(float(a["x"]), float(a["y"]) + TRACK_Y_OFFSET, float(a["z"]))
			var pb := Vector3(float(b["x"]), float(b["y"]) + TRACK_Y_OFFSET, float(b["z"]))
			var ra := Vector3(float(a["rx"]), 0.0, float(a["rz"]))
			var rb := Vector3(float(b["rx"]), 0.0, float(b["rz"]))
			var sa := float(a["s"]) * 0.08
			var sb := float(b["s"]) * 0.08

			for side_v in [-1.0, 1.0]:
				var side: float = float(side_v)
				var inward_n := -(ra + rb).normalized() * side
				var base_a := pa + ra * (side * wall_r)
				var base_b := pb + rb * (side * wall_r)
				var out_a := pa + ra * (side * (wall_r + wall_thick))
				var out_b := pb + rb * (side * (wall_r + wall_thick))
				var top_ay := maxf(wall_top_y, pa.y + 1.05)
				var top_by := maxf(wall_top_y, pb.y + 1.05)
				var top_a := Vector3(base_a.x, top_ay, base_a.z)
				var top_b := Vector3(base_b.x, top_by, base_b.z)
				var out_top_a := Vector3(out_a.x, top_ay, out_a.z)
				var out_top_b := Vector3(out_b.x, top_by, out_b.z)
				var bot_a := base_a + Vector3(0.0, -0.8, 0.0)
				var bot_b := base_b + Vector3(0.0, -0.8, 0.0)
				var out_bot_a := out_a + Vector3(0.0, -0.8, 0.0)
				var out_bot_b := out_b + Vector3(0.0, -0.8, 0.0)
				# Inner face (strictly inward) + outer face (+0.45m, strictly outward) + top cap (strictly up)
				_push_inward_wall_quad_uv(
					trench_st,
					bot_a,
					bot_b,
					top_b,
					top_a,
					inward_n,
					Vector2(sa, 1.0),
					Vector2(sb, 1.0),
					Vector2(sb, 0.0),
					Vector2(sa, 0.0)
				)
				_push_inward_wall_quad_uv(
					trench_st,
					out_bot_a,
					out_bot_b,
					out_top_b,
					out_top_a,
					-inward_n,
					Vector2(sa, 1.0),
					Vector2(sb, 1.0),
					Vector2(sb, 0.0),
					Vector2(sa, 0.0)
				)
				_push_up_quad_uv(
					trench_st,
					top_a,
					out_top_a,
					out_top_b,
					top_b,
					Vector2(sa, 0.0),
					Vector2(sa, 0.1),
					Vector2(sb, 0.1),
					Vector2(sb, 0.0)
				)
				# Seal open outer ramp ends (ri0 and ri1)
				if (span_idx == 0 and i == s_lo) or (span_idx == 1 and i == s_hi - 1):
					var is_start := span_idx == 0 and i == s_lo
					var end_n := (
						-Vector3(float(a["fx"]), 0.0, float(a["fz"])).normalized()
						if is_start
						else Vector3(float(b["fx"]), 0.0, float(b["fz"])).normalized()
					)
					var eb_in := bot_a if is_start else bot_b
					var eb_out := out_bot_a if is_start else out_bot_b
					var et_out := out_top_a if is_start else out_top_b
					var et_in := top_a if is_start else top_b
					_push_inward_wall_quad_uv(
						trench_st,
						eb_in,
						eb_out,
						et_out,
						et_in,
						end_n,
						Vector2(0.0, 1.0),
						Vector2(0.1, 1.0),
						Vector2(0.1, 0.0),
						Vector2(0.0, 0.0)
					)

				# Wide horizontal coping collar starts outside the solid retaining wall (no coplanar overlap)
				var ap_in_a := Vector3(out_a.x, apron_y, out_a.z)
				var ap_in_b := Vector3(out_b.x, apron_y, out_b.z)
				var ap_out_a := Vector3(base_a.x, apron_y, base_a.z) + ra * (side * apron_w)
				var ap_out_b := Vector3(base_b.x, apron_y, base_b.z) + rb * (side * apron_w)
				_push_up_quad_uv(
					coping_st,
					ap_in_a,
					ap_out_a,
					ap_out_b,
					ap_in_b,
					Vector2(0.0, sa),
					Vector2(1.0, sa),
					Vector2(1.0, sb),
					Vector2(0.0, sb)
				)

	# 2. Covered rectangular cut-and-cover underpass box underneath surface ground & cross-roads
	#    Single-sided inward interior shell + 0.45m/0.50m separated outward shadow-blocking shell
	#    eliminates both coplanar opposing faces and grazing sawtooth shadow acne at the roof-wall seam.
	var outer_wall_r := wall_r + wall_thick
	var outer_roof_h := box_h + 0.50  # Still ~0.72m below 5.20m surface terrain
	inner_st.set_smooth_group(-1)  # Crisp 90° box-tunnel wall/ceiling normals
	for i in range(ci0, ci1):
		var a: Dictionary = samples[i]
		var b: Dictionary = samples[i + 1]
		var pa := Vector3(float(a["x"]), float(a["y"]) + TRACK_Y_OFFSET, float(a["z"]))
		var pb := Vector3(float(b["x"]), float(b["y"]) + TRACK_Y_OFFSET, float(b["z"]))
		var ra := Vector3(float(a["rx"]), 0.0, float(a["rz"]))
		var rb := Vector3(float(b["rx"]), 0.0, float(b["rz"]))
		var sa := float(a["s"]) * 0.08
		var sb := float(b["s"]) * 0.08
		var right_n := (ra + rb).normalized()

		var bl_a := pa - ra * wall_r + Vector3(0.0, -0.8, 0.0)
		var bl_b := pb - rb * wall_r + Vector3(0.0, -0.8, 0.0)
		var tl_a := pa - ra * wall_r + Vector3(0.0, box_h, 0.0)
		var tl_b := pb - rb * wall_r + Vector3(0.0, box_h, 0.0)
		var tr_a := pa + ra * wall_r + Vector3(0.0, box_h, 0.0)
		var tr_b := pb + rb * wall_r + Vector3(0.0, box_h, 0.0)
		var br_a := pa + ra * wall_r + Vector3(0.0, -0.8, 0.0)
		var br_b := pb + rb * wall_r + Vector3(0.0, -0.8, 0.0)

		# Inner single-sided walls + flat ceiling (strictly inward)
		_push_inward_wall_quad_uv(
			inner_st,
			bl_a,
			bl_b,
			tl_b,
			tl_a,
			right_n,
			Vector2(sa, 1.0),
			Vector2(sb, 1.0),
			Vector2(sb, 0.0),
			Vector2(sa, 0.0)
		)
		_push_inward_wall_quad_uv(
			inner_st,
			br_a,
			br_b,
			tr_b,
			tr_a,
			-right_n,
			Vector2(sa, 1.0),
			Vector2(sb, 1.0),
			Vector2(sb, 0.0),
			Vector2(sa, 0.0)
		)
		_push_inward_wall_quad_uv(
			inner_st,
			tl_a,
			tl_b,
			tr_b,
			tr_a,
			Vector3.DOWN,
			Vector2(0.0, sa),
			Vector2(0.0, sb),
			Vector2(1.0, sb),
			Vector2(1.0, sa)
		)

		# Outer shadow-blocking box shell separated by 0.45m (walls) and 0.50m (roof)
		var obl_a := pa - ra * outer_wall_r + Vector3(0.0, -0.8, 0.0)
		var obl_b := pb - rb * outer_wall_r + Vector3(0.0, -0.8, 0.0)
		var otl_a := pa - ra * outer_wall_r + Vector3(0.0, outer_roof_h, 0.0)
		var otl_b := pb - rb * outer_wall_r + Vector3(0.0, outer_roof_h, 0.0)
		var otr_a := pa + ra * outer_wall_r + Vector3(0.0, outer_roof_h, 0.0)
		var otr_b := pb + rb * outer_wall_r + Vector3(0.0, outer_roof_h, 0.0)
		var obr_a := pa + ra * outer_wall_r + Vector3(0.0, -0.8, 0.0)
		var obr_b := pb + rb * outer_wall_r + Vector3(0.0, -0.8, 0.0)

		_push_inward_wall_quad_uv(
			trench_st,
			obl_a,
			obl_b,
			otl_b,
			otl_a,
			-right_n,
			Vector2(sa, 1.0),
			Vector2(sb, 1.0),
			Vector2(sb, 0.0),
			Vector2(sa, 0.0)
		)
		_push_inward_wall_quad_uv(
			trench_st,
			obr_a,
			obr_b,
			otr_b,
			otr_a,
			right_n,
			Vector2(sa, 1.0),
			Vector2(sb, 1.0),
			Vector2(sb, 0.0),
			Vector2(sa, 0.0)
		)
		_push_up_quad_uv(
			trench_st,
			otl_a,
			otr_a,
			otr_b,
			otl_b,
			Vector2(0.0, sa),
			Vector2(1.0, sa),
			Vector2(1.0, sb),
			Vector2(0.0, sb)
		)

	# Warm overhead LED strips + road pools + wall guides inside covered underpass box every 14m
	var last_ls := -999.0
	for i in range(ci0 + 1, ci1):
		var s: Dictionary = samples[i]
		var cs := float(s["s"])
		if cs - last_ls < 14.0:
			continue
		last_ls = cs
		var road_y := float(s["y"]) + TRACK_Y_OFFSET
		var p := Vector3(float(s["x"]), road_y + box_h - 0.25, float(s["z"]))
		var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
		var rgt := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()
		var led_basis := Basis.looking_at(fwd, Vector3.UP)
		led_xforms.append(Transform3D(led_basis, p))
		_tunnel_light_positions.append(p - Vector3(0.0, 0.35, 0.0))
		tunnel_flare_xforms.append(Transform3D(Basis.IDENTITY, p - Vector3(0.0, 0.20, 0.0)))
		_bake_pool(data, i, 2, 18.0)
		for side: float in [-1.0, 1.0]:
			var gp: Vector3 = (
				Vector3(float(s["x"]), road_y + 1.20, float(s["z"]))
				+ rgt * (side * (wall_r - 0.16))
			)
			tunnel_guide_xforms.append(Transform3D(led_basis, gp))

	# Add warm approach lighting pools & wall guides on open underpass entry/exit ramps too
	for ramp_range in [[ri0, ci0], [ci1, ri1]]:
		var r_last_s := -999.0
		for i in range(int(ramp_range[0]) + 1, int(ramp_range[1])):
			var s: Dictionary = samples[i]
			var cs := float(s["s"])
			if cs - r_last_s < 18.0:
				continue
			r_last_s = cs
			var road_y := float(s["y"]) + TRACK_Y_OFFSET
			var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
			var rgt := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()
			var led_basis := Basis.looking_at(fwd, Vector3.UP)
			_bake_pool(data, i, 2, 18.0)
			for side: float in [-1.0, 1.0]:
				var gp: Vector3 = (
					Vector3(float(s["x"]), road_y + 1.15, float(s["z"]))
					+ rgt * (side * (wall_r - 0.16))
				)
				tunnel_guide_xforms.append(Transform3D(led_basis, gp))

	# 3. Clean portal headwalls & green signs at both underground entrances (strictly outside z >= 0
	#    so top_beam bottom never overlaps the covered tunnel roof ceiling).
	for end_pair in [[ci0, -1.0], [ci1, 1.0]]:
		var idx: int = end_pair[0]
		var dir_sign: float = end_pair[1]
		var s: Dictionary = samples[idx]
		var pos := Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET, float(s["z"]))
		var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized() * (-dir_sign)
		var portal := Node3D.new()
		portal.position = pos
		portal.basis = Basis.looking_at(fwd, Vector3.UP)

		var head_h := maxf(wall_top_y + 0.08 - (pos.y + box_h), 2.28)
		var top_beam := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(wall_r * 2.0 + 16.0, head_h, 1.6)
		bm.material = _mats["tunnel_portal"]
		top_beam.mesh = bm
		top_beam.position = Vector3(0.0, box_h + head_h * 0.5, 0.80)
		portal.add_child(top_beam)

		var sign_plate := MeshInstance3D.new()
		var sp := BoxMesh.new()
		sp.size = Vector3(14.5, 2.1, 0.34)
		sp.material = _mats["sign_green"]
		sign_plate.mesh = sp
		sign_plate.position = Vector3(0.0, box_h + 1.05, 1.82)
		portal.add_child(sign_plate)

		var lbl := Label3D.new()
		lbl.text = t_name
		lbl.font_size = 78
		lbl.pixel_size = 0.017
		lbl.modulate = Color.WHITE
		lbl.outline_size = 8
		lbl.position = Vector3(0.0, box_h + 1.05, 2.08)
		portal.add_child(lbl)
		add_child(portal)


func _get_portal_wings(t_name: String, dir_sign: float) -> Vector2:
	# Baicheng Tunnel west entry sits right beside F1 (Yanwu Bridge -> Baicheng coastal road);
	# trim the south (+X) wing so it seals the terrain cutout cleanly without encroaching on F1.
	if t_name == "白城隧道" and dir_sign < 0.0:
		return Vector2(17.0, 9.8)
	return Vector2(17.0, 17.0)


func _build_background_mountain_tunnels() -> void:
	if _bg_tunnel_samples.is_empty() or _bg_tunnels.is_empty():
		return
	var inner_st := SurfaceTool.new()
	inner_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cap_st := SurfaceTool.new()
	cap_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var road_st := SurfaceTool.new()
	road_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var skirt_st := SurfaceTool.new()
	skirt_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var led_xforms: Array[Transform3D] = []
	var guide_xforms: Array[Transform3D] = []
	var arch_segs := 12
	var n_bg := _bg_tunnel_samples.size()
	var emitted_road_segs := {}

	var bg_hw := func(i: int) -> float:
		return float((_bg_tunnel_samples[clampi(i, 0, n_bg - 1)] as Dictionary).get("hw", 11.0))

	var emit_road_seg := func(i: int, inside_tunnel: bool) -> void:
		if i < 0 or i >= n_bg - 1 or emitted_road_segs.has(i):
			return
		var a: Dictionary = _bg_tunnel_samples[i]
		var b: Dictionary = _bg_tunnel_samples[i + 1]
		var hw_a: float = bg_hw.call(i)
		var hw_b: float = bg_hw.call(i + 1)
		if not inside_tunnel:
			# Keep scenic approach road decks clear of the active stage road and its guardrail.
			var mid_x := 0.5 * (float(a["x"]) + float(b["x"]))
			var mid_z := 0.5 * (float(a["z"]) + float(b["z"]))
			var ns := nearest_stage_sample(mid_x, mid_z, 36.0)
			if ns.x < maxf(hw_a, hw_b) + ns.z + 0.95:
				return
		emitted_road_segs[i] = true
		var y_bias := 0.0 if inside_tunnel else -0.02
		var pa := Vector3(float(a["x"]), float(a["y"]) + TRACK_Y_OFFSET + y_bias, float(a["z"]))
		var pb := Vector3(float(b["x"]), float(b["y"]) + TRACK_Y_OFFSET + y_bias, float(b["z"]))
		var ra := Vector3(float(a["rx"]), 0.0, float(a["rz"]))
		var rb := Vector3(float(b["rx"]), 0.0, float(b["rz"]))
		var sa := float(a["s"])
		var sb := float(b["s"])
		var lsig_a := float(a.get("lane_sig", -1.0))
		var lsig_b := float(b.get("lane_sig", -1.0))
		var r0 := pa - ra * hw_a
		var r1 := pa + ra * hw_a
		var r2 := pb + rb * hw_b
		var r3 := pb - rb * hw_b
		var lit := Color(0.0, 0.0, 0.72 if inside_tunnel else 0.0, 0.0)
		_push_up_quad_uv(
			road_st,
			r0, r1, r2, r3,
			Vector2(sa, 0.0), Vector2(sa, 1.0), Vector2(sb, 1.0), Vector2(sb, 0.0),
			lit, lit, lit, lit,
			Vector2(hw_a, lsig_a), Vector2(hw_a, lsig_a), Vector2(hw_b, lsig_b), Vector2(hw_b, lsig_b),
			true
		)
		if not inside_tunnel:
			var curb_w := 1.15
			for side_v in [-1.0, 1.0]:
				var side: float = float(side_v)
				var ca_in: Vector3 = pa + ra * (side * hw_a)
				var ca_out: Vector3 = pa + ra * (side * (hw_a + curb_w))
				var cb_in: Vector3 = pb + rb * (side * hw_b)
				var cb_out: Vector3 = pb + rb * (side * (hw_b + curb_w))
				var cmid := (ca_out + cb_out) * 0.5
				var cns := nearest_stage_sample(cmid.x, cmid.z, 24.0)
				if cns.x < cns.z + 1.55:
					continue
				var inward_n := -(ra + rb).normalized() * side
				_push_up_quad_uv(
					skirt_st,
					ca_in, ca_out, cb_out, cb_in,
					Vector2(0.0, sa * 0.1), Vector2(0.2, sa * 0.1), Vector2(0.2, sb * 0.1), Vector2(0.0, sb * 0.1)
				)
				# Low outer parapet + deep bridge underside beam so elevated approaches seal cleanly
				var rail_h := 0.85
				var beam_bot := -2.6
				_push_inward_wall_quad_uv(
					skirt_st,
					ca_out + Vector3(0.0, beam_bot, 0.0),
					cb_out + Vector3(0.0, beam_bot, 0.0),
					cb_out + Vector3(0.0, rail_h, 0.0),
					ca_out + Vector3(0.0, rail_h, 0.0),
					-inward_n,
					Vector2(sa * 0.08, 1.0), Vector2(sb * 0.08, 1.0), Vector2(sb * 0.08, 0.0), Vector2(sa * 0.08, 0.0)
				)
				_push_inward_wall_quad_uv(
					skirt_st,
					ca_out + Vector3(0.0, 0.0, 0.0),
					cb_out + Vector3(0.0, 0.0, 0.0),
					cb_out + Vector3(0.0, rail_h, 0.0),
					ca_out + Vector3(0.0, rail_h, 0.0),
					inward_n,
					Vector2(sa * 0.08, 1.0), Vector2(sb * 0.08, 1.0), Vector2(sb * 0.08, 0.0), Vector2(sa * 0.08, 0.0)
				)

	for t_var in _bg_tunnels:
		var t: Dictionary = t_var
		if str(t.get("tunnel_kind", "mountain")) != "mountain":
			continue
		var t_name := str(t.get("name", "隧道"))
		var i0 := clampi(int(t.get("start_idx", 0)), 0, n_bg - 2)
		var i1 := clampi(int(t.get("end_idx", i0 + 1)), i0 + 1, n_bg - 1)
		var mid_i := (i0 + i1) / 2
		var t_hw: float = bg_hw.call(mid_i)
		var arch_r := t_hw + 1.65
		var default_portal_mesh := _build_tunnel_portal_mesh(arch_r, arch_segs)

		for end_pair in [[i0, -1.0], [i1, 1.0]]:
			var idx: int = end_pair[0]
			var dir_sign: float = end_pair[1]
			var wings := _get_portal_wings(t_name, dir_sign)
			var pmesh := (
				default_portal_mesh
				if is_equal_approx(wings.x, 17.0) and is_equal_approx(wings.y, 17.0)
				else _build_tunnel_portal_mesh(arch_r, arch_segs, wings.x, wings.y)
			)
			_add_tunnel_portal(idx, dir_sign, t_name, pmesh, _bg_tunnel_samples)

			# Short receding arched tunnel interior throat (up to 14 samples ~84m deep) + dark end cap
			var throat_segs := mini(14, maxi(2, (i1 - i0) / 2))
			var seg_lo: int = i0 if dir_sign < 0.0 else maxi(i0, i1 - throat_segs)
			var seg_hi: int = mini(i1, i0 + throat_segs) if dir_sign < 0.0 else i1

			inner_st.set_smooth_group(0)
			for i in range(seg_lo, seg_hi):
				emit_road_seg.call(i, true)
				var a: Dictionary = _bg_tunnel_samples[i]
				var b: Dictionary = _bg_tunnel_samples[i + 1]
				var pa := Vector3(float(a["x"]), float(a["y"]) + TRACK_Y_OFFSET, float(a["z"]))
				var pb := Vector3(float(b["x"]), float(b["y"]) + TRACK_Y_OFFSET, float(b["z"]))
				var ra := Vector3(float(a["rx"]), 0.0, float(a["rz"]))
				var rb := Vector3(float(b["rx"]), 0.0, float(b["rz"]))
				var va := float(a["s"]) * 0.08
				var vb := float(b["s"]) * 0.08
				var center_mid := (pa + pb) * 0.5 + Vector3(0.0, TUNNEL_CLEAR_HEIGHT * 0.35, 0.0)
				for k in range(arch_segs):
					var t0 := float(k) / float(arch_segs)
					var t1 := float(k + 1) / float(arch_segs)
					var ang0 := PI * t0
					var ang1 := PI * t1
					var off0 := Vector2(-cos(ang0) * arch_r, sin(ang0) * TUNNEL_CLEAR_HEIGHT)
					var off1 := Vector2(-cos(ang1) * arch_r, sin(ang1) * TUNNEL_CLEAR_HEIGHT)
					var y0 := -2.6 if k == 0 else off0.y
					var y1 := -2.6 if k == arch_segs - 1 else off1.y
					var v0 := pa + ra * off0.x + Vector3(0.0, y0, 0.0)
					var v1 := pa + ra * off1.x + Vector3(0.0, y1, 0.0)
					var v2 := pb + rb * off1.x + Vector3(0.0, y1, 0.0)
					var v3 := pb + rb * off0.x + Vector3(0.0, y0, 0.0)
					var qmid := (v0 + v1 + v2 + v3) * 0.25
					var inward_n := (center_mid - qmid).normalized()
					_push_inward_wall_quad_uv(
						inner_st, v0, v1, v2, v3, inward_n,
						Vector2(t0 * 2.0, va), Vector2(t1 * 2.0, va), Vector2(t1 * 2.0, vb), Vector2(t0 * 2.0, vb)
					)

			# Dark bulkhead cap closing the far end of the throat so sky/ocean never peeks through
			var cap_i: int = seg_hi if dir_sign < 0.0 else seg_lo
			var cs: Dictionary = _bg_tunnel_samples[cap_i]
			var cp := Vector3(float(cs["x"]), float(cs["y"]) + TRACK_Y_OFFSET, float(cs["z"]))
			var cr := Vector3(float(cs["rx"]), 0.0, float(cs["rz"]))
			var cfwd := Vector3(float(cs["fx"]), 0.0, float(cs["fz"])).normalized()
			var cap_n := cfwd * dir_sign
			var c_center := cp + Vector3(0.0, 0.0, 0.0)
			for k in range(arch_segs):
				var ang0 := PI * float(k) / float(arch_segs)
				var ang1 := PI * float(k + 1) / float(arch_segs)
				var p0 := cp + cr * (-cos(ang0) * (arch_r + 0.4)) + Vector3(0.0, -1.2 if k == 0 else sin(ang0) * (TUNNEL_CLEAR_HEIGHT + 0.4), 0.0)
				var p1 := cp + cr * (-cos(ang1) * (arch_r + 0.4)) + Vector3(0.0, -1.2 if k == arch_segs - 1 else sin(ang1) * (TUNNEL_CLEAR_HEIGHT + 0.4), 0.0)
				_push_oriented_tri_uv(cap_st, c_center, p0, p1, cap_n, Vector2.ZERO, Vector2.RIGHT, Vector2.ONE)

			# Warm ceiling LEDs & side guide reflectors inside the throat
			var last_ls := -999.0
			for i in range(seg_lo + 1, seg_hi):
				var s: Dictionary = _bg_tunnel_samples[i]
				var cur_s := float(s["s"])
				if cur_s - last_ls < 16.0:
					continue
				last_ls = cur_s
				var road_y := float(s["y"]) + TRACK_Y_OFFSET
				var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
				var rgt := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()
				var led_basis := Basis.looking_at(fwd, Vector3.UP)
				led_xforms.append(Transform3D(led_basis, Vector3(float(s["x"]), road_y + TUNNEL_CLEAR_HEIGHT - 0.55, float(s["z"]))))
				var g_hw: float = bg_hw.call(i)
				for side: float in [-1.0, 1.0]:
					guide_xforms.append(
						Transform3D(
							led_basis,
							Vector3(float(s["x"]), road_y + 1.35, float(s["z"])) + rgt * (side * (g_hw + 1.12))
						)
					)

			# Short approach road bridge/deck connecting nearby city roads smoothly into the portal mouth
			var app_lo: int = maxi(0, i0 - 7) if dir_sign < 0.0 else i1
			var app_hi: int = i0 if dir_sign < 0.0 else mini(n_bg - 1, i1 + 7)
			for i in range(app_lo, app_hi):
				emit_road_seg.call(i, false)

	inner_st.generate_normals()
	var inner_mesh := inner_st.commit()
	if inner_mesh.get_surface_count() > 0:
		inner_mesh.surface_set_material(0, _mats["tunnel_inner"])
		var inner_mi := MeshInstance3D.new()
		inner_mi.name = "ScenicTunnelsShell"
		inner_mi.mesh = inner_mesh
		inner_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(inner_mi)

	cap_st.generate_normals()
	var cap_mesh := cap_st.commit()
	if cap_mesh.get_surface_count() > 0:
		var cap_mat := StandardMaterial3D.new()
		cap_mat.albedo_color = Color(0.05, 0.055, 0.065, 1.0)
		cap_mat.roughness = 0.96
		cap_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		cap_mesh.surface_set_material(0, cap_mat)
		var cap_mi := MeshInstance3D.new()
		cap_mi.name = "ScenicTunnelCaps"
		cap_mi.mesh = cap_mesh
		cap_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(cap_mi)

	road_st.generate_normals()
	road_st.index()
	var road_mesh := road_st.commit()
	if road_mesh.get_surface_count() > 0:
		var bg_asphalt := ShaderMaterial.new()
		bg_asphalt.shader = preload("res://shaders/stage_asphalt.gdshader")
		bg_asphalt.set_shader_parameter("aggregate", _load_tex("road_asphalt_coastal.png"))
		bg_asphalt.set_shader_parameter("wear", _load_tex("road_asphalt_basic.png"))
		bg_asphalt.set_shader_parameter("half_width", 8.75)
		bg_asphalt.set_shader_parameter("ring_road", true)
		_road_materials.append(bg_asphalt)
		road_mesh.surface_set_material(0, bg_asphalt)
		var road_mi := MeshInstance3D.new()
		road_mi.name = "ScenicTunnelRoads"
		road_mi.mesh = road_mesh
		road_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(road_mi)

	skirt_st.generate_normals()
	skirt_st.index()
	var skirt_mesh := skirt_st.commit()
	if skirt_mesh.get_surface_count() > 0:
		skirt_mesh.surface_set_material(0, _mats["concrete"])
		var skirt_mi := MeshInstance3D.new()
		skirt_mi.name = "ScenicTunnelApproaches"
		skirt_mi.mesh = skirt_mesh
		skirt_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(skirt_mi)

	if not led_xforms.is_empty():
		var led_m := BoxMesh.new()
		led_m.size = Vector3(5.6, 0.22, 1.45)
		led_m.material = _mats["tunnel_led"]
		_add_multimesh("ScenicTunnelLights", led_m, led_xforms, false)

	if not guide_xforms.is_empty():
		var gmat := StandardMaterial3D.new()
		gmat.albedo_color = Color(1.0, 0.90, 0.68, 1.0)
		gmat.emission_enabled = true
		gmat.emission = Color(1.0, 0.82, 0.44, 1.0)
		gmat.emission_energy_multiplier = 2.4
		_tunnel_guide_mat = gmat
		var gm := BoxMesh.new()
		gm.size = Vector3(0.14, 0.26, 2.8)
		gm.material = gmat
		_add_multimesh("ScenicTunnelGuides", gm, guide_xforms, false)


func _build_tunnel_portal_mesh(
	arch_r: float, arch_segs: int, left_wing: float = 17.0, right_wing: float = 17.0
) -> ArrayMesh:
	# Unified watertight concrete portal headwall with exact arched cutout matching the
	# tunnel vault shell (eliminating upper-corner spandrel holes and box-wall overlaps).
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var clear_h := TUNNEL_CLEAR_HEIGHT
	var outer_l := arch_r + left_wing
	var outer_r := arch_r + right_wing
	var top_y := clear_h + 6.2
	var bot_y := -2.2
	var arch_bot_y := -1.2
	var z_front := 2.75
	var z_back := -2.75
	var back_pad := 0.55  # Rear cutout flares outside vault shell on curved/sloped entries
	var rim_w := 0.55
	var rim_d := 0.22
	var z_rim := z_front + rim_d

	var inner_pts: Array[Vector2] = []
	var back_pts: Array[Vector2] = []
	var rim_pts: Array[Vector2] = []
	for k in range(arch_segs + 1):
		var ang := PI * float(k) / float(arch_segs)
		var ca := -cos(ang)
		var sa := sin(ang)
		var is_foot := (k == 0 or k == arch_segs)
		inner_pts.append(Vector2(ca * arch_r, arch_bot_y if is_foot else sa * clear_h))
		back_pts.append(
			Vector2(ca * (arch_r + back_pad), arch_bot_y if is_foot else sa * (clear_h + back_pad))
		)
		rim_pts.append(
			Vector2(ca * (arch_r + rim_w), arch_bot_y if is_foot else sa * (clear_h + rim_w))
		)

	var uv_xy := func(x: float, y: float) -> Vector2:
		return Vector2(x * 0.08, y * 0.08)
	var uv_zy := func(z: float, y: float) -> Vector2:
		return Vector2(z * 0.08, y * 0.08)
	var uv_xz := func(x: float, z: float) -> Vector2:
		return Vector2(x * 0.08, z * 0.08)

	# 1. Flat architectural concrete faces (front, back, perimeter, front collar ring)
	st.set_smooth_group(-1)

	# Front headwall face (+Z): left/right full-height wings + spandrels & top fascia above arch
	for side_pair in [[-outer_l, -arch_r], [arch_r, outer_r]]:
		var xa: float = side_pair[0]
		var xb: float = side_pair[1]
		for y_pair in [[bot_y, arch_bot_y], [arch_bot_y, top_y]]:
			var ya: float = y_pair[0]
			var yb: float = y_pair[1]
			_push_inward_wall_quad_uv(
				st,
				Vector3(xa, ya, z_front),
				Vector3(xb, ya, z_front),
				Vector3(xb, yb, z_front),
				Vector3(xa, yb, z_front),
				Vector3(0.0, 0.0, 1.0),
				uv_xy.call(xa, ya),
				uv_xy.call(xb, ya),
				uv_xy.call(xb, yb),
				uv_xy.call(xa, yb),
			)
	for k in range(arch_segs):
		var a := inner_pts[k]
		var b := inner_pts[k + 1]
		_push_inward_wall_quad_uv(
			st,
			Vector3(a.x, a.y, z_front),
			Vector3(b.x, b.y, z_front),
			Vector3(b.x, top_y, z_front),
			Vector3(a.x, top_y, z_front),
			Vector3(0.0, 0.0, 1.0),
			uv_xy.call(a.x, a.y),
			uv_xy.call(b.x, b.y),
			uv_xy.call(b.x, top_y),
			uv_xy.call(a.x, top_y),
		)

	# Back headwall face (-Z): slightly expanded cutout so curved/sloped tunnel vaults never clip
	var back_r := arch_r + back_pad
	for side_pair in [[-outer_l, -back_r], [back_r, outer_r]]:
		var xa: float = side_pair[0]
		var xb: float = side_pair[1]
		for y_pair in [[bot_y, arch_bot_y], [arch_bot_y, top_y]]:
			var ya: float = y_pair[0]
			var yb: float = y_pair[1]
			_push_inward_wall_quad_uv(
				st,
				Vector3(xa, ya, z_back),
				Vector3(xb, ya, z_back),
				Vector3(xb, yb, z_back),
				Vector3(xa, yb, z_back),
				Vector3(0.0, 0.0, -1.0),
				uv_xy.call(xa, ya),
				uv_xy.call(xb, ya),
				uv_xy.call(xb, yb),
				uv_xy.call(xa, yb),
			)
	for k in range(arch_segs):
		var a := back_pts[k]
		var b := back_pts[k + 1]
		_push_inward_wall_quad_uv(
			st,
			Vector3(a.x, a.y, z_back),
			Vector3(b.x, b.y, z_back),
			Vector3(b.x, top_y, z_back),
			Vector3(a.x, top_y, z_back),
			Vector3(0.0, 0.0, -1.0),
			uv_xy.call(a.x, a.y),
			uv_xy.call(b.x, b.y),
			uv_xy.call(b.x, top_y),
			uv_xy.call(a.x, top_y),
		)

	# Outer perimeter box shell (top, left flank, right flank)
	_push_inward_wall_quad_uv(
		st,
		Vector3(-outer_l, top_y, z_front),
		Vector3(outer_r, top_y, z_front),
		Vector3(outer_r, top_y, z_back),
		Vector3(-outer_l, top_y, z_back),
		Vector3(0.0, 1.0, 0.0),
		uv_xz.call(-outer_l, z_front),
		uv_xz.call(outer_r, z_front),
		uv_xz.call(outer_r, z_back),
		uv_xz.call(-outer_l, z_back),
	)
	for side_info in [[-1.0, -outer_l], [1.0, outer_r]]:
		var side_x: float = side_info[0]
		var x_edge: float = side_info[1]
		_push_inward_wall_quad_uv(
			st,
			Vector3(x_edge, bot_y, z_front),
			Vector3(x_edge, bot_y, z_back),
			Vector3(x_edge, top_y, z_back),
			Vector3(x_edge, top_y, z_front),
			Vector3(side_x, 0.0, 0.0),
			uv_zy.call(z_front, bot_y),
			uv_zy.call(z_back, bot_y),
			uv_zy.call(z_back, top_y),
			uv_zy.call(z_front, top_y),
		)

	# Front protruding concrete arch portal collar face (+Z at z_rim)
	for k in range(arch_segs):
		var ia := inner_pts[k]
		var ib := inner_pts[k + 1]
		var oa := rim_pts[k]
		var ob := rim_pts[k + 1]
		_push_inward_wall_quad_uv(
			st,
			Vector3(ia.x, ia.y, z_rim),
			Vector3(ib.x, ib.y, z_rim),
			Vector3(ob.x, ob.y, z_rim),
			Vector3(oa.x, oa.y, z_rim),
			Vector3(0.0, 0.0, 1.0),
			uv_xy.call(ia.x, ia.y),
			uv_xy.call(ib.x, ib.y),
			uv_xy.call(ob.x, ob.y),
			uv_xy.call(oa.x, oa.y),
		)

	# 2. Smooth curved outer edge of protruding concrete arch collar
	st.set_smooth_group(2)
	for k in range(arch_segs):
		var oa := rim_pts[k]
		var ob := rim_pts[k + 1]
		var seg := ob - oa
		var out_n := Vector3(-seg.y, seg.x, 0.0).normalized()
		var t0 := float(k) / float(arch_segs)
		var t1 := float(k + 1) / float(arch_segs)
		_push_inward_wall_quad_uv(
			st,
			Vector3(oa.x, oa.y, z_front),
			Vector3(ob.x, ob.y, z_front),
			Vector3(ob.x, ob.y, z_rim),
			Vector3(oa.x, oa.y, z_rim),
			out_n,
			Vector2(t0 * 2.0, z_front * 0.08),
			Vector2(t1 * 2.0, z_front * 0.08),
			Vector2(t1 * 2.0, z_rim * 0.08),
			Vector2(t0 * 2.0, z_rim * 0.08),
		)

	# 3. Smooth inner arch soffit from z_rim flush to tunnel vault mouth at z = 0.0
	st.set_smooth_group(1)
	for k in range(arch_segs):
		var ia := inner_pts[k]
		var ib := inner_pts[k + 1]
		var seg := ib - ia
		var in_n := Vector3(seg.y, -seg.x, 0.0).normalized()
		var t0 := float(k) / float(arch_segs)
		var t1 := float(k + 1) / float(arch_segs)
		_push_inward_wall_quad_uv(
			st,
			Vector3(ia.x, ia.y, z_rim),
			Vector3(ib.x, ib.y, z_rim),
			Vector3(ib.x, ib.y, 0.0),
			Vector3(ia.x, ia.y, 0.0),
			in_n,
			Vector2(t0 * 2.0, z_rim * 0.08),
			Vector2(t1 * 2.0, z_rim * 0.08),
			Vector2(t1 * 2.0, 0.0),
			Vector2(t0 * 2.0, 0.0),
		)

	# 4. Flared rear sealing sleeve from z = 0.0 to z_back (tucked outside vault shell)
	st.set_smooth_group(3)
	for k in range(arch_segs):
		var ia := inner_pts[k]
		var ib := inner_pts[k + 1]
		var ba := back_pts[k]
		var bb := back_pts[k + 1]
		var seg := ib - ia
		var in_n := Vector3(seg.y, -seg.x, 0.0).normalized()
		var t0 := float(k) / float(arch_segs)
		var t1 := float(k + 1) / float(arch_segs)
		_push_inward_wall_quad_uv(
			st,
			Vector3(ia.x, ia.y, 0.0),
			Vector3(ib.x, ib.y, 0.0),
			Vector3(bb.x, bb.y, z_back),
			Vector3(ba.x, ba.y, z_back),
			in_n,
			Vector2(t0 * 2.0, 0.0),
			Vector2(t1 * 2.0, 0.0),
			Vector2(t1 * 2.0, z_back * 0.08),
			Vector2(t0 * 2.0, z_back * 0.08),
		)

	st.generate_normals()
	var mesh := st.commit()
	if mesh.get_surface_count() > 0:
		mesh.surface_set_material(0, _mats["tunnel_portal"])
	return mesh


func _add_tunnel_portal(
	idx: int, dir_sign: float, t_name: String, portal_mesh: ArrayMesh, src_samples: Array = []
) -> void:
	var use_samples := samples if src_samples.is_empty() else src_samples
	var s: Dictionary = use_samples[idx]
	var pos := Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET, float(s["z"]))
	var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized() * (-dir_sign)
	var portal := Node3D.new()
	portal.position = pos
	portal.basis = Basis.looking_at(fwd, Vector3.UP)

	var headwall := MeshInstance3D.new()
	headwall.mesh = portal_mesh
	portal.add_child(headwall)

	var sign_y := TUNNEL_CLEAR_HEIGHT + 1.90
	var sign_plate := MeshInstance3D.new()
	var sp := BoxMesh.new()
	sp.size = Vector3(15.0, 2.4, 0.36)
	sp.material = _mats["sign_green"]
	sign_plate.mesh = sp
	sign_plate.position = Vector3(0.0, sign_y, 2.95)
	portal.add_child(sign_plate)

	var lbl := Label3D.new()
	lbl.text = t_name
	lbl.font_size = 84
	lbl.pixel_size = 0.017
	lbl.modulate = Color(1.0, 1.0, 1.0, 1.0)
	lbl.outline_size = 8
	lbl.position = Vector3(0.0, sign_y, 3.22)
	portal.add_child(lbl)

	add_child(portal)


func _build_streetlamps(data: PackedColorArray, lamps: RoadLamps) -> void:
	for i in lamp_indices:
		var pos := get_sample_pos(i)
		var right := get_sample_right(i)
		for side: int in [-1, 1]:
			var inward := -right * side
			var edge := pos - inward * (get_sample_half_width(i) + CURB_WIDTH)
			# Keep the entire mounting bracket out of open junctions.
			var base := edge - inward * RoadLamps.SETBACK
			if has_drive_area and under_overpass(base, RoadLamps.LENS.x, RoadLamps.LENS.y):
				continue
			if has_drive_area and (at_street_join(base, 3.0) or is_within_stage_corridor(base.x, base.z, 0.8 + RoadLamps.SETBACK, 2.55)):
				continue
			lamps.place(edge, inward)
			if not is_stage_track:
				_bake_pool(data, i, 0 if side < 0 else 1, RoadLamps.REACH)
		if is_stage_track:
			_bake_pool(data, i, 2, RoadLamps.REACH)

	if lamps.placements.is_empty():
		return
	var lamp_mat := ShaderMaterial.new()
	lamp_mat.shader = preload("res://shaders/stage_lamp.gdshader")
	_mats["streetlamp"] = lamp_mat
	var mesh := lamps.make_mesh()
	mesh.surface_set_material(0, lamp_mat)
	var flare := _make_streetlamp_flare()
	var low := GameState.get_scatter_quality() == "low"
	var cells := _prop_cells(lamps.placements)
	for key: Vector2i in cells:
		var group: Array[Transform3D] = cells[key]
		var poles := _add_multimesh("Streetlamps_%d_%d" % [key.x, key.y], mesh, group, false)
		poles.visibility_range_end = 420.0 if low else 600.0
		poles.visibility_range_end_margin = 35.0
		poles.lod_bias = 0.5
		# Off-screen and distant cells never submit transparent quads.
		var heads: Array[Transform3D] = []
		for xf in group:
			heads.append(Transform3D(Basis.IDENTITY, xf * RoadLamps.LENS))
		var glow := _add_multimesh("LampFlares_%d_%d" % [key.x, key.y], flare, heads, false)
		glow.visibility_range_end = 270.0 if low else 380.0
		glow.visibility_range_end_margin = 25.0
		glow.visible = _lights_factor > 0.02
		_night_flares.append(glow)


func _make_streetlamp_flare() -> QuadMesh:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _load_tex("fx_night_flare.png")
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	# Fog adds a non-black rectangle to the additive billboard at sunset.
	mat.disable_fog = true
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_night_flare_mat = mat
	var quad := QuadMesh.new()
	quad.size = Vector2(3.3, 2.6)
	quad.material = mat
	return quad


func set_night_mode(is_night: bool) -> void:
	apply_time_of_day(
		XiamenTimeOfDay.evaluate_time(
			XiamenTimeOfDay.HOUR_NIGHT if is_night else XiamenTimeOfDay.HOUR_DAY
		)
	)


func apply_time_of_day(state: Dictionary) -> void:
	if state.is_empty():
		return
	var lf := clampf(float(state.get("lights_factor", 0.0)), 0.0, 1.0)
	var sheen := clampf(float(state.get("road_sheen", lf)), 0.0, 1.0)
	var wet := clampf(float(state.get("road_wetness", 0.0)), 0.0, 1.0)
	var rain_zenith := state.get("rain_sky_zenith", Color(0.18, 0.22, 0.32)) as Color
	var rain_horizon := state.get("rain_sky_horizon", Color(0.46, 0.44, 0.50)) as Color
	var show_fx := lf > 0.02
	if show_fx != (_lights_factor > 0.02):
		for glow in _night_flares:
			glow.visible = show_fx
	_lights_factor = lf
	_rain_wetness = wet

	if _mats.has("streetlamp"):
		_mats["streetlamp"].set_shader_parameter("lights", lf)
	if _night_flare_mat != null:
		_night_flare_mat.albedo_color = Color(1.06 * lf, 0.89 * lf, 0.66 * lf)

	for asphalt in _road_materials:
		asphalt.set_shader_parameter("sheen", sheen)
		asphalt.set_shader_parameter("lamps", lf)
		asphalt.set_shader_parameter("rain_wetness", wet)
		asphalt.set_shader_parameter("rain_ripple_strength", _rain_ripple_strength * wet)
		asphalt.set_shader_parameter("rain_sky_zenith", rain_zenith)
		asphalt.set_shader_parameter("rain_sky_horizon", rain_horizon)

	var start_b := _mats.get("start_banner") as StandardMaterial3D
	if start_b != null:
		start_b.emission_enabled = show_fx
		start_b.emission = Color(0.14, 0.58, 0.96, 1.0)
		start_b.emission_energy_multiplier = 1.25 * lf

	var finish_b := _mats.get("finish_banner") as StandardMaterial3D
	if finish_b != null:
		finish_b.emission_enabled = show_fx
		finish_b.emission = Color(0.98, 0.34, 0.12, 1.0)
		finish_b.emission_energy_multiplier = 1.25 * lf

	var sign_g := _mats.get("sign_green") as StandardMaterial3D
	if sign_g != null:
		sign_g.emission_enabled = show_fx
		sign_g.emission = Color(0.08, 0.46, 0.30, 1.0)
		sign_g.emission_energy_multiplier = 0.55 * lf

	# Richly lit highway tunnels at dusk & night (warm indirect bounce + overhead LED pools + side guides)
	var t_inner := _mats.get("tunnel_inner") as StandardMaterial3D
	if t_inner != null:
		t_inner.emission_enabled = true
		t_inner.emission = Color(0.56, 0.44, 0.30, 1.0)
		t_inner.emission_energy_multiplier = lerpf(0.18, 0.34, lf)

	var t_led := _mats.get("tunnel_led") as StandardMaterial3D
	if t_led != null:
		t_led.emission_energy_multiplier = lerpf(2.8, 4.2, lf)

	if _tunnel_flare_mat != null:
		var tf := lerpf(0.22, 0.82, lf)
		_tunnel_flare_mat.albedo_color = Color(1.05 * tf, 0.86 * tf, 0.58 * tf, 1.0)

	if _tunnel_guide_mat != null:
		_tunnel_guide_mat.emission_energy_multiplier = lerpf(1.4, 2.8, lf)

	if _mats.has("chevron"):
		_mats["chevron"].set_shader_parameter("lights", lf)
	if obstacles != null:
		obstacles.set_lighting(lf, wet)


## Adjusts near-camera puddle raindrop ripple detail per graphics quality profile (0 on low).
func set_rain_ripple_quality(strength: float) -> void:
	_rain_ripple_strength = clampf(strength, 0.0, 1.0)
	for asphalt in _road_materials:
		asphalt.set_shader_parameter("rain_ripple_strength", _rain_ripple_strength * _rain_wetness)


## Zero-raycast tunnel shelter check so overhead rain curtains fade cleanly inside tunnels.
func _city_shelters(pos: Vector3) -> bool:
	for cell in city_cells.values():
		if cell.shelters(pos):
			return true
	return false


func is_position_in_tunnel(pos: Vector3, hint_idx: int = -1) -> bool:
	if _city_shelters(pos):
		return true
	if samples.is_empty() or tunnels.is_empty():
		return false
	var idx := get_closest_sample_index(pos, hint_idx, 24)
	var s: Dictionary = samples[idx]
	if str(s.get("kind", "")) != "tunnel" or absf(pos.y - float(s["y"])) > TUNNEL_CLEAR_HEIGHT:
		return false
	var dx := pos.x - float(s["x"])
	var dz := pos.z - float(s["z"])
	var hw := get_sample_half_width(idx) + 4.5
	return (dx * dx + dz * dz) <= (hw * hw)


# Stage points are spaced about 5 m apart. Measure a whole 30 m turn so a
# single kink doesn't trigger a warning or flip the arrows in an S-bend.
func _collect_stage_chevrons() -> Array:
	var signs := []
	var last_s := -INF
	for i in range(start_sample_idx + 4, finish_sample_idx - 3):
		var s := get_sample_distance(i)
		if s - last_s < 9.0:
			continue
		var bend := _sample_bend(i)
		if absf(bend) < CHEVRON_MIN_TURN:
			continue
		var side := int(signf(bend)) # positive yaw turns left, outside on the right
		var local := get_sample_fwd(i - 1).signed_angle_to(get_sample_fwd(i + 1), Vector3.UP)
		if local * side < deg_to_rad(2.0):
			continue
		signs.append([i, side])
		last_s = s
	return signs


func _build_curve_chevrons() -> void:
	var boards: Array[Transform3D] = []
	for cv in stage_meta.get("chevrons", []):
		var i := int(cv[0])
		var side := int(cv[1])
		var outward := get_sample_right(i) * side
		var edge := get_sample_pos(i) + outward * (get_sample_half_width(i) + CURB_WIDTH)
		# Toe the face towards the driving line so the next board stays visible.
		var face := (-get_sample_fwd(i) - outward * 0.72).normalized()
		boards.append(_chevron_transform(edge, outward, face, side > 0))
	_build_chevron_meshes(boards)


# In free roam several routes share asphalt. Follow the actual perimeter once
# so signs never straddle an open junction or double up on a shared section.
func _build_roam_chevrons(points: PackedVector3Array, flags: PackedByteArray) -> void:
	var boards: Array[Transform3D] = []
	var distance := INF
	var run := 0
	for i in range(flags.size() - 1):
		if flags[i] != 1:
			run = 0
			distance = INF
			continue
		run += 1
		if run < 8:
			continue
		# Four uninterrupted rail segments on either side. The deck is to
		# the left of each directed segment, so only left turns are outside.
		var mid := i - 3
		distance += points[mid - 1].distance_to(points[mid])
		if distance < 10.0:
			continue
		var a := points[mid] - points[mid - 4]
		var b := points[mid + 4] - points[mid]
		a.y = 0.0
		b.y = 0.0
		var bend := a.signed_angle_to(b, Vector3.UP)
		if bend < deg_to_rad(11.0) or bend > deg_to_rad(47.0):
			continue
		# Compare entry and exit headings like _sample_bend. A short kink
		# in the rail alone shouldn't advertise a sharp turn.
		var entry := points[mid - 2] - points[mid - 4]
		var exit := points[mid + 4] - points[mid + 2]
		entry.y = 0.0
		exit.y = 0.0
		if entry.signed_angle_to(exit, Vector3.UP) < CHEVRON_MIN_TURN:
			continue
		var prev := points[mid] - points[mid - 1]
		var next := points[mid + 1] - points[mid]
		prev.y = 0.0
		next.y = 0.0
		var local := prev.signed_angle_to(next, Vector3.UP)
		if local < deg_to_rad(0.5) or local > deg_to_rad(24.0):
			continue
		var tangent := (prev.normalized() + next.normalized()).normalized()
		boards.append(_chevron_transform(points[mid], tangent.cross(Vector3.UP), -tangent, true))
		distance = 0.0
	_build_chevron_meshes(boards)


func _chevron_transform(edge: Vector3, outward: Vector3, face: Vector3, left: bool) -> Transform3D:
	# The shader draws a right arrow along local +X. Roll the whole board for
	# a left turn. Its reverse naturally reads the other way in free roam.
	var basis := Basis.looking_at(face, Vector3.UP, true)
	if left:
		basis = Basis(-basis.x, -basis.y, basis.z)
	var setback := 0.32 + CHEVRON_SIZE.x * 0.5 * absf(basis.x.dot(outward))
	return Transform3D(basis, edge + outward * setback + Vector3.UP * CHEVRON_HEIGHT)


func _build_chevron_meshes(boards: Array[Transform3D]) -> void:
	curve_boards = boards
	if boards.is_empty():
		return
	var posts: Array[Transform3D] = []
	var post_height := CHEVRON_HEIGHT - CHEVRON_SIZE.y * 0.5 + 0.15
	for board in boards:
		for side: int in [-1, 1]:
			var pos := board.origin + board.basis.x * (side * CHEVRON_SIZE.x * 0.32)
			pos.y += post_height * 0.5 - CHEVRON_HEIGHT
			posts.append(Transform3D(board.basis, pos))
	var post := BoxMesh.new()
	post.size = Vector3(0.15, post_height, 0.13)
	post.material = _mats["steel"]
	_add_multimesh("CurveChevronPosts", post, posts, false)

	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/curve_chevron.gdshader")
	mat.set_shader_parameter("board_size", Vector2(CHEVRON_SIZE.x, CHEVRON_SIZE.y))
	mat.set_shader_parameter("two_way", not is_stage_track)
	_mats["chevron"] = mat
	var board := BoxMesh.new()
	board.size = CHEVRON_SIZE
	board.material = mat
	_add_multimesh("CurveChevronBoards", board, boards, false)


func _build_stage_start_finish_furniture() -> void:
	# Clean start/finish vertical race banners aligned dynamically to each stage's actual gantries.
	var banner_xforms: Array[Transform3D] = []
	var s_idx := get_start_sample_index()
	var f_idx := get_finish_sample_index()
	for b_idx_var in [s_idx - 3, s_idx + 3, f_idx - 3, f_idx + 3]:
		var bi := clampi(int(b_idx_var), 0, samples.size() - 1)
		var s: Dictionary = samples[bi]
		var p := Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET, float(s["z"]))
		var r := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()
		var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
		var b_mat := Basis.looking_at(fwd, Vector3.UP).scaled(Vector3.ONE * 0.44)
		var hw_b := get_sample_half_width(bi)
		for sv in [-1.0, 1.0]:
			var sd: float = float(sv)
			var pos := p + r * (sd * (hw_b + 2.35))
			banner_xforms.append(Transform3D(b_mat, pos))
	_emit_prop_multimesh("StageRaceBanners", "race_banner_chn", banner_xforms, false)


func _race_barrier_samples() -> Dictionary:
	var barriers := {}
	var finish_idx := get_finish_sample_index()
	# Concrete red/white chevron barriers along outer shoulders of key corners & start/finish corridors
	var barrier_spans := [
		[ROUTE_GANTRY_IDX - 14, ROUTE_GANTRY_IDX + 16, 0, 12.0],  # Twin Towers corridor both sides
		[356, 428, 1, 12.5],  # Yanwu Bridge sea-side sweeping curve
		[784, 848, 0, 13.0],  # Zengcuo'an open sprint
		[1710, 1824, 1, 13.0],  # Huandao East coastal curve 1
		[1936, 2040, 1, 13.0],  # Huandao East coastal curve 2
		[finish_idx - 16, finish_idx + 8, 0, 12.0],  # Software Park II finish corridor
	]
	for span_var in barrier_spans:
		var span: Array = span_var
		var i0 := clampi(int(span[0]), 0, samples.size() - 1)
		var i1 := clampi(int(span[1]), i0, samples.size() - 1)
		var side_mode: int = int(span[2])  # 0 = both, -1 = left, 1 = right
		var spacing: float = float(span[3])
		var last_bs := -999.0
		for i in range(i0, i1 + 1):
			var s: Dictionary = samples[i]
			var kind := str(s.get("kind", "open"))
			if kind == "tunnel" or kind == "ramp":
				continue
			var cs := float(s["s"])
			if cs - last_bs < spacing:
				continue
			last_bs = cs
			barriers[i] = side_mode
	return barriers


func _build_race_furniture(barriers: Dictionary) -> void:
	var barrier_xforms: Array[Transform3D] = []
	var fence_xforms: Array[Transform3D] = []
	var banner_xforms: Array[Transform3D] = []
	var finish_idx := get_finish_sample_index()
	for i: int in barriers:
		var side_mode: int = barriers[i]
		var b_mat := Basis.looking_at(get_sample_fwd(i), Vector3.UP).scaled(Vector3(0.88, 0.88, 0.96))
		for side: int in [-1, 1]:
			if side_mode != 0 and side_mode != side:
				continue
			var pos := get_sample_pos(i) + get_sample_right(i) * (side * (get_sample_half_width(i) + 2.08))
			if not at_open_junction(pos, 6.0):
				barrier_xforms.append(Transform3D(b_mat, pos))

	# Metal spectator mesh fences flanking Start & Finish gantries
	var fence_spans := [
		[ROUTE_GANTRY_IDX - 6, ROUTE_GANTRY_IDX + 8],
		[finish_idx - 8, finish_idx + 4],
	]
	for fspan_var in fence_spans:
		var fspan: Array = fspan_var
		var i0 := clampi(int(fspan[0]), 0, samples.size() - 1)
		var i1 := clampi(int(fspan[1]), i0, samples.size() - 1)
		var last_fs := -999.0
		for i in range(i0, i1 + 1):
			var s: Dictionary = samples[i]
			var cs := float(s["s"])
			if cs - last_fs < 8.8:
				continue
			last_fs = cs
			var p := Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET, float(s["z"]))
			var r := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()
			var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
			var b_mat := Basis.looking_at(fwd, Vector3.UP).scaled(Vector3(1.0, 0.82, 1.0))
			var hw_f := get_sample_half_width(i)
			for sv in [-1.0, 1.0]:
				var sd: float = float(sv)
				var pos := p + r * (sd * (hw_f + 2.68))
				if not at_street_join(pos, 5.0):
					fence_xforms.append(Transform3D(b_mat, pos))

	# Festive vertical banners framing Start, Yanwu Curve, Huandao East Showcase & Finish
	for b_idx_var in [
		ROUTE_GANTRY_IDX - 4,
		ROUTE_GANTRY_IDX + 4,
		390,
		1790,
		finish_idx - 4,
		finish_idx + 4,
	]:
		var bi := clampi(int(b_idx_var), 0, samples.size() - 1)
		var s: Dictionary = samples[bi]
		var p := Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET, float(s["z"]))
		var r := Vector3(float(s["rx"]), 0.0, float(s["rz"])).normalized()
		var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
		# Banner plane faces +-Z in local coords; align face toward oncoming traffic (+fwd / -fwd)
		var b_mat := Basis.looking_at(fwd, Vector3.UP).scaled(Vector3.ONE * 0.44)
		var hw_b := get_sample_half_width(bi)
		for sv in [-1.0, 1.0]:
			var sd: float = float(sv)
			var pos := p + r * (sd * (hw_b + 3.15))
			if not at_street_join(pos, 2.0):
				banner_xforms.append(Transform3D(b_mat, pos))

	_emit_prop_multimesh("HuandaoRaceBarriers", "race_barrier_concrete", barrier_xforms, false)
	_emit_prop_multimesh("HuandaoRaceFences", "race_barrier_fence", fence_xforms, false)
	_emit_prop_multimesh("HuandaoRaceBanners", "race_banner_chn", banner_xforms, false)


func _build_road_obstacles() -> void:
	if obstacles != null and is_instance_valid(obstacles):
		obstacles.queue_free()
		obstacles = null
	if samples.size() < 12:
		return

	obstacles = RoadObstacles.new()
	# Reuse the map's unmarked surface tiles as detail masks, not colour maps.
	obstacles.material.set_shader_parameter("wear", _load_tex("road_asphalt_basic.png"))
	obstacles.material.set_shader_parameter("patina", _load_tex("bridge_concrete.png"))
	obstacles.material.set_shader_parameter("light_count", _light_count)
	obstacles.set_allow_respawn(not is_stage_track)
	add_child(obstacles)

	var n := samples.size()
	var s_idx := get_start_sample_index()
	var f_idx := get_finish_sample_index()
	var start_s := get_sample_distance(s_idx)
	var finish_s := get_sample_distance(f_idx)
	var rng := RandomNumberGenerator.new()
	rng.seed = str(stage_meta.get("id", "huandao_ring")).hash() ^ 0x51A3E1

	# 1. Start / Finish & Twin Towers corridor framing (outer shoulders only).
	if not is_stage_track:
		# Yanwu Bridge scenic start: sea-side yellow-black reflective bollards leading to Twin Towers.
		_place_obstacle_run(
			start_s + 52.0,
			start_s + 112.0,
			6.0,
			1,
			0.48,
			RoadObstacles.Kind.BOLLARD,
			s_idx
		)
		# Twin Towers start gantry corridor: alternating red/white water barriers + crash drums.
		var tt_s := get_sample_distance(ROUTE_GANTRY_IDX)
		for side: int in [-1, 1]:
			_place_water_barrier_run(tt_s - 26.0, tt_s - 12.0, side, 0.56, ROUTE_GANTRY_IDX - 6, true)
			_place_water_barrier_run(tt_s + 12.0, tt_s + 26.0, side, 0.56, ROUTE_GANTRY_IDX, false)
	else:
		# Stage launch & finish corridors: frame only when road is wide enough (>= 8.5m half-width).
		if get_sample_half_width(s_idx) >= 8.5:
			for side: int in [-1, 1]:
				_place_water_barrier_run(start_s + 20.0, start_s + 36.0, side, 0.54, s_idx, true)
		if get_sample_half_width(f_idx) >= 8.5:
			for side: int in [-1, 1]:
				_place_water_barrier_run(finish_s - 38.0, finish_s - 18.0, side, 0.54, maxi(f_idx - 12, 0), true)

	# 2. Wide-straight municipal work / chicane taper zones (6-lane arterials only, hw >= 9.0m).
	var taper_ranges: Array[Vector2] = []
	var max_tapers := 3 if is_stage_track else 5
	var last_taper_s := start_s + 220.0 - 720.0
	var taper_side := 1 if (rng.randi() & 1) == 0 else -1
	var scan_start := s_idx + 28 if is_stage_track else ROUTE_START_IDX + 24
	var scan_end := f_idx - 28 if is_stage_track else n - 32
	var i := scan_start
	while i < scan_end and taper_ranges.size() < max_tapers:
		var cur_s := get_sample_distance(i)
		if cur_s - last_taper_s < 720.0 or cur_s > finish_s - 200.0:
			i += 2
			continue
		if _can_place_taper_zone(i, taper_side):
			_place_taper_zone(cur_s, taper_side, i)
			taper_ranges.append(Vector2(cur_s - 18.0, cur_s + 72.0))
			last_taper_s = cur_s
			taper_side = -taper_side
			i += 24
			continue
		i += 2

	# 3. Apex clip cones (inside curb) + outer-shoulder yellow-black reflective bollards on curves.
	var last_apex_s := -INF
	var last_bollard_s := -INF
	var curve_start := maxi(s_idx + 14, 4)
	var curve_end := mini(f_idx - 12, n - 5)
	for ci in range(curve_start, curve_end):
		if str(samples[ci].get("kind", "open")) == "tunnel":
			continue
		var cs := get_sample_distance(ci)
		if _in_any_range(cs, taper_ranges):
			continue
		var bend := _sample_bend(ci)
		var abs_bend := absf(bend)
		if abs_bend < deg_to_rad(15.0):
			continue
		# Wait for local curvature peak so cones hug the true apex.
		var prev_bend := absf(_sample_bend(ci - 1))
		var next_bend := absf(_sample_bend(ci + 1))
		if abs_bend < prev_bend or abs_bend < next_bend:
			continue
		var outside_side := 1 if bend > 0.0 else -1
		var inside_side := -outside_side
		var hw := get_sample_half_width(ci)

		# Inside apex clip cones (4 cones spaced 3.8m) on medium-to-sharp bends.
		if abs_bend >= deg_to_rad(18.0) and cs - last_apex_s >= 150.0:
			var inset := 0.80 if hw >= 8.5 else 0.56
			if _place_obstacle_run(
				cs - 5.7, cs + 5.7, 3.8, inside_side, inset, RoadObstacles.Kind.CONE, ci
			) > 0:
				last_apex_s = cs

		# Outside shoulder reflective yellow-black bollards (6 posts spaced 5.0m) + entry crash drums.
		if cs - last_bollard_s >= 135.0:
			if _place_obstacle_run(
				cs - 12.5, cs + 12.5, 5.0, outside_side, 0.44, RoadObstacles.Kind.BOLLARD, ci
			) > 0:
				last_bollard_s = cs
				if abs_bend >= deg_to_rad(28.0) and hw >= 6.0:
					var drum_inset := 0.62 if hw >= 7.5 else 0.50
					_place_single_at_s(
						cs - 16.2, outside_side, drum_inset, RoadObstacles.Kind.DRUM, maxi(ci - 4, 0)
					)
					_place_single_at_s(
						cs - 15.2, outside_side, drum_inset, RoadObstacles.Kind.DRUM, maxi(ci - 4, 0)
					)

	# 4. In Free Roam, line bridge ramp shoulders with crisp yellow-black delineator bollards.
	if not is_stage_track:
		var last_ramp_s := -INF
		for ri in range(4, n - 4):
			if str(samples[ri].get("kind", "open")) != "ramp":
				continue
			var rs := get_sample_distance(ri)
			if rs - last_ramp_s < 7.0 or _in_any_range(rs, taper_ranges):
				continue
			if _place_single_at_s(rs, 1, 0.46, RoadObstacles.Kind.BOLLARD, ri):
				last_ramp_s = rs

	obstacles.set_lighting(_lights_factor, _rain_wetness)
	obstacles.commit(GameState.get_scatter_quality() == "low")


func _in_any_range(s_val: float, ranges: Array[Vector2]) -> bool:
	for r in ranges:
		if s_val >= r.x and s_val <= r.y:
			return true
	return false


func _sample_pose_at_s(target_s: float, hint_i: int) -> Dictionary:
	var n := samples.size()
	if n < 2:
		return {}
	var i := clampi(hint_i, 0, n - 2)
	while i > 0 and get_sample_distance(i) > target_s:
		i -= 1
	while i < n - 2 and get_sample_distance(i + 1) < target_s:
		i += 1
	var s0 := get_sample_distance(i)
	var s1 := get_sample_distance(i + 1)
	var t := clampf((target_s - s0) / maxf(s1 - s0, 0.001), 0.0, 1.0)
	var p0 := get_sample_pos(i)
	var p1 := get_sample_pos(i + 1)
	var pos := p0.lerp(p1, t)
	var right := get_sample_right(i).lerp(get_sample_right(i + 1), t)
	right.y = 0.0
	right = right.normalized() if right.length_squared() > 1e-6 else Vector3.RIGHT
	var seg := (p1 - p0)
	if seg.length_squared() < 1e-6:
		seg = get_sample_fwd(i)
	else:
		seg = seg.normalized()
	var up := right.cross(seg)
	if up.length_squared() < 1e-6:
		up = Vector3.UP
	else:
		up = up.normalized()
		if up.y < 0.0:
			up = -up
	var z_axis := right.cross(up).normalized()
	var basis := Basis(right, up, z_axis).orthonormalized()
	var hw := lerpf(get_sample_half_width(i), get_sample_half_width(i + 1), t)
	var kind_a := str(samples[i].get("kind", "open"))
	var kind_b := str(samples[i + 1].get("kind", "open"))
	return {
		"idx": i,
		"pos": pos,
		"right": right,
		"basis": basis,
		"hw": hw,
		"kind": kind_a,
		"tunnel": kind_a == "tunnel" or kind_b == "tunnel",
	}


func _can_place_at(pose: Dictionary, side: int, pos: Vector3) -> bool:
	if pose.is_empty() or bool(pose.get("tunnel", false)):
		return false
	var idx: int = int(pose["idx"])
	if is_stage_track:
		if has_roadblock(idx, side) or has_roadblock(mini(idx + 1, samples.size() - 1), side):
			return false
	elif at_street_join(pos, 4.0):
		return false
	elif str(pose.get("kind", "open")) == "open":
		# Probe 3.4m beyond the curb so parallel shared highways still allow shoulder props
		# while perpendicular side-street junctions stay completely unobstructed.
		var hw: float = float(pose["hw"])
		var probe: Vector3 = (pose["pos"] as Vector3) + (pose["right"] as Vector3) * (float(side) * (hw + 3.4))
		if at_open_junction(probe, 1.5):
			return false
	return true


func _place_single_at_s(
	target_s: float, side: int, inset_from_edge: float, kind: int, hint_i: int, yaw_offset: float = 0.0
) -> bool:
	var pose := _sample_pose_at_s(target_s, hint_i)
	if pose.is_empty():
		return false
	var hw: float = float(pose["hw"])
	var lat := float(side) * maxf(hw - inset_from_edge, 0.5)
	var pos: Vector3 = (pose["pos"] as Vector3) + (pose["right"] as Vector3) * lat
	if not _can_place_at(pose, side, pos):
		return false
	var basis: Basis = pose["basis"] as Basis
	if absf(yaw_offset) > 0.001:
		basis = basis.rotated(basis.y, yaw_offset)
	obstacles.add_obstacle(kind, Transform3D(basis, pos), int(pose["idx"]))
	return true


func _place_obstacle_run(
	s_start: float,
	s_end: float,
	spacing: float,
	side: int,
	inset_from_edge: float,
	kind: int,
	hint_i: int
) -> int:
	var placed := 0
	var cur_s := s_start
	while cur_s <= s_end + 0.05:
		if _place_single_at_s(cur_s, side, inset_from_edge, kind, hint_i):
			placed += 1
		cur_s += spacing
	return placed


func _place_water_barrier_run(
	s_start: float,
	s_end: float,
	side: int,
	inset_from_edge: float,
	hint_i: int,
	with_lead_drum: bool
) -> void:
	if with_lead_drum:
		_place_single_at_s(s_start - 1.35, side, inset_from_edge + 0.08, RoadObstacles.Kind.DRUM, hint_i)
	var cur_s := s_start
	var idx := 0
	while cur_s <= s_end + 0.05:
		var kind := (
			RoadObstacles.Kind.WATER_RED if (idx % 2 == 0) else RoadObstacles.Kind.WATER_WHITE
		)
		_place_single_at_s(cur_s, side, inset_from_edge, kind, hint_i)
		cur_s += 1.72
		idx += 1


func _can_place_taper_zone(start_i: int, side: int) -> bool:
	var n := samples.size()
	var s0 := get_sample_distance(start_i)
	if side > 0 and flight_strips.overlaps_taper(s0, s0 + 48.0):
		return false
	var total_bend := 0.0
	var j := maxi(start_i - 3, 2)
	while j < n - 3 and get_sample_distance(j) <= s0 + 72.0:
		var kind := str(samples[j].get("kind", "open"))
		if kind == "tunnel" or kind == "ramp":
			return false
		if get_sample_half_width(j) < 8.75:
			return false
		if is_stage_track and has_roadblock(j, side):
			return false
		if not is_stage_track:
			var probe := get_sample_pos(j) + get_sample_right(j) * (float(side) * (get_sample_half_width(j) + 3.4))
			if at_street_join(probe, 4.0) or (kind == "open" and at_open_junction(probe, 1.5)):
				return false
		var local := absf(get_sample_fwd(j - 1).signed_angle_to(get_sample_fwd(j + 1), Vector3.UP))
		if local > deg_to_rad(5.0):
			return false
		total_bend += local
		if total_bend > deg_to_rad(14.0):
			return false
		j += 1
	return get_sample_distance(mini(j, n - 1)) >= s0 + 68.0


func _place_taper_zone(s0: float, side: int, hint_i: int) -> void:
	# 5-cone municipal lead-in taper easing 2.75m inward from the outer curb.
	for k in range(5):
		var u := float(k) / 4.0
		var inset := lerpf(0.70, 2.75, u)
		_place_single_at_s(s0 + u * 24.0, side, inset, RoadObstacles.Kind.CONE, hint_i)
	# Two yellow-black crash drums buffering the work-zone nose.
	_place_single_at_s(s0 + 26.2, side, 2.48, RoadObstacles.Kind.DRUM, hint_i)
	_place_single_at_s(s0 + 26.6, side, 1.58, RoadObstacles.Kind.DRUM, hint_i)
	# Six alternating red/white water-filled plastic barriers forming the shoulder corridor.
	for b in range(6):
		var b_kind := (
			RoadObstacles.Kind.WATER_RED if (b % 2 == 0) else RoadObstacles.Kind.WATER_WHITE
		)
		_place_single_at_s(s0 + 29.2 + float(b) * 1.72, side, 2.55, b_kind, hint_i)
	# Two exit cones guiding traffic back to the full highway width.
	_place_single_at_s(s0 + 42.5, side, 1.65, RoadObstacles.Kind.CONE, hint_i)
	_place_single_at_s(s0 + 47.5, side, 0.72, RoadObstacles.Kind.CONE, hint_i)
	obstacles.register_taper_zone(s0, s0 + 48.0, side, 2.85)


func _build_start_and_finish_gantries() -> void:
	var start_gantry_idx := get_start_sample_index() if is_stage_track else ROUTE_GANTRY_IDX
	_add_gantry(start_gantry_idx, start_gantry_title, _mats["start_banner"])
	_add_gantry(get_finish_sample_index(), finish_gantry_title, _mats["finish_banner"])


func _add_gantry(idx: int, title: String, banner_mat: Material) -> void:
	var c := clampi(idx, 0, samples.size() - 1)
	var s: Dictionary = samples[c]
	var g := Node3D.new()
	g.position = Vector3(float(s["x"]), float(s["y"]) + TRACK_Y_OFFSET, float(s["z"]))
	var fwd := Vector3(float(s["fx"]), 0.0, float(s["fz"])).normalized()
	g.basis = Basis.looking_at(fwd, Vector3.UP)

	# Crisp checkered road paint stripe under the gantry
	var gantry_hw := get_sample_half_width(c)
	var line_mi := MeshInstance3D.new()
	var line_qm := QuadMesh.new()
	line_qm.size = Vector2(gantry_hw * 2.0, 2.6)
	line_mi.mesh = line_qm
	var line_mat := StandardMaterial3D.new()
	line_mat.albedo_texture = ProcTextures.get_checkered()
	line_mat.roughness = 0.85
	line_mat.metallic = 0.02
	line_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	line_mi.material_override = line_mat
	line_mi.rotation.x = -PI * 0.5
	line_mi.position = Vector3(0.0, 0.032, 0.0)
	line_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	g.add_child(line_mi)

	var span := gantry_hw * 2.0 + 3.2
	for side in [-1.0, 1.0]:
		var leg := MeshInstance3D.new()
		var lm := BoxMesh.new()
		lm.size = Vector3(0.95, 9.2, 0.95)
		lm.material = _mats["steel"]
		leg.mesh = lm
		leg.position = Vector3(side * (span * 0.5), 4.6, 0.0)
		g.add_child(leg)

	var banner := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(span + 1.2, 2.3, 0.75)
	bm.material = banner_mat
	banner.mesh = bm
	banner.position = Vector3(0.0, 8.8, 0.0)
	g.add_child(banner)

	var lbl := Label3D.new()
	lbl.text = title
	lbl.font_size = 78
	lbl.pixel_size = 0.016
	lbl.modulate = Color.WHITE
	lbl.outline_size = 6
	lbl.position = Vector3(0.0, 8.8, 0.48)
	g.add_child(lbl)

	var lbl_back := lbl.duplicate() as Label3D
	lbl_back.position = Vector3(0.0, 8.8, -0.48)
	lbl_back.rotation_degrees = Vector3(0.0, 180.0, 0.0)
	g.add_child(lbl_back)

	add_child(g)


func _add_multimesh(
	node_name: String, mesh: Mesh, xforms: Array[Transform3D], cast_shadow: bool
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	add_child(mmi)
	return mmi


func _push_up_quad_uv(
	st: SurfaceTool,
	p0: Vector3,
	p1: Vector3,
	p2: Vector3,
	p3: Vector3,
	u0: Vector2,
	u1: Vector2,
	u2: Vector2,
	u3: Vector2,
	c0 := Color.TRANSPARENT, c1 := Color.TRANSPARENT,
	c2 := Color.TRANSPARENT, c3 := Color.TRANSPARENT,
	uv2_0 := Vector2.ZERO, uv2_1 := Vector2.ZERO,
	uv2_2 := Vector2.ZERO, uv2_3 := Vector2.ZERO,
	use_uv2 := false,
) -> void:
	_push_up_tri_uv(st, p0, p1, p2, u0, u1, u2, c0, c1, c2, uv2_0, uv2_1, uv2_2, use_uv2)
	_push_up_tri_uv(st, p0, p2, p3, u0, u2, u3, c0, c2, c3, uv2_0, uv2_2, uv2_3, use_uv2)


func _push_up_tri_uv(
	st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2,
	ca: Color, cb: Color, cc: Color,
	uv2a := Vector2.ZERO, uv2b := Vector2.ZERO, uv2c := Vector2.ZERO,
	use_uv2 := false,
) -> void:
	var flip := (c - a).cross(b - a).y < 0.0
	if ca.a > 0.0:
		st.set_color(ca)
	if use_uv2:
		st.set_uv2(uv2a)
	st.set_uv(ua)
	st.add_vertex(a)
	if ca.a > 0.0:
		st.set_color(cc if flip else cb)
	if use_uv2:
		st.set_uv2(uv2c if flip else uv2b)
	st.set_uv(uc if flip else ub)
	st.add_vertex(c if flip else b)
	if ca.a > 0.0:
		st.set_color(cb if flip else cc)
	if use_uv2:
		st.set_uv2(uv2b if flip else uv2c)
	st.set_uv(ub if flip else uc)
	st.add_vertex(b if flip else c)


func _push_inward_wall_quad_uv(
	st: SurfaceTool,
	p0: Vector3,
	p1: Vector3,
	p2: Vector3,
	p3: Vector3,
	inward_n: Vector3,
	u0: Vector2,
	u1: Vector2,
	u2: Vector2,
	u3: Vector2,
) -> void:
	_push_oriented_tri_uv(st, p0, p1, p2, inward_n, u0, u1, u2)
	_push_oriented_tri_uv(st, p0, p2, p3, inward_n, u0, u2, u3)


func _push_oriented_tri_uv(
	st: SurfaceTool,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	target_n: Vector3,
	ua: Vector2,
	ub: Vector2,
	uc: Vector2
) -> void:
	var n := (c - a).cross(b - a)
	if n.dot(target_n) >= 0.0:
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


func _push_double_quad_uv(
	st: SurfaceTool,
	p0: Vector3,
	p1: Vector3,
	p2: Vector3,
	p3: Vector3,
	u0: Vector2,
	u1: Vector2,
	u2: Vector2,
	u3: Vector2,
) -> void:
	st.set_uv(u0)
	st.add_vertex(p0)
	st.set_uv(u1)
	st.add_vertex(p1)
	st.set_uv(u2)
	st.add_vertex(p2)
	st.set_uv(u0)
	st.add_vertex(p0)
	st.set_uv(u2)
	st.add_vertex(p2)
	st.set_uv(u3)
	st.add_vertex(p3)

	st.set_uv(u0)
	st.add_vertex(p0)
	st.set_uv(u2)
	st.add_vertex(p2)
	st.set_uv(u1)
	st.add_vertex(p1)
	st.set_uv(u0)
	st.add_vertex(p0)
	st.set_uv(u3)
	st.add_vertex(p3)
	st.set_uv(u2)
	st.add_vertex(p2)
