extends Node

const MODELS_DIR: String = "res://assets/models"
const HANDLING_JSON_PATH: String = "res://resources/nfsmw_handling.json"
const DEFAULT_CAR_ID: String = "AMG_GT_BLACK_SERIES"

const SCENE_HOME: String = "res://scenes/home.tscn"
const SCENE_GARAGE: String = "res://scenes/garage.tscn"
const SCENE_RACE: String = "res://scenes/race.tscn"
const SCENE_FREE_ROAM: String = "res://scenes/free_roam.tscn"

const CAR_ORDER: Array[String] = [
	"AMG_GT_BLACK_SERIES",
	"BMWM3GTRE46",
	"BMWM3GTR",
	"911GT2",
	"911TURBO",
	"997S",
]

const CAR_META: Dictionary = {
	"AMG_GT_BLACK_SERIES":
	{
		"name": "梅赛德斯-AMG GT Black Series",
		"short_name": "AMG GT BS",
		"badge": "A8 · S 级",
		"source": "Asphalt 8",
		"accent": Color(0.96, 0.45, 0.14, 1.0),
		"top_speed_kmh": 325.0,
		"accel": 0.94,
		"handling": 0.92,
		"nitro": 0.90,
		"speed_rating": 0.95,
		"summary": "V8 双涡轮赛道猛兽，平衡而暴躁的极速与下压力。",
	},
	"BMWM3GTRE46":
	{
		"name": "BMW M3 GTR E46",
		"short_name": "M3 GTR E46",
		"badge": "NFS · 传奇",
		"source": "NFS:MW",
		"accent": Color(0.27, 0.62, 1.0, 1.0),
		"top_speed_kmh": 308.0,
		"accel": 0.89,
		"handling": 0.95,
		"nitro": 0.88,
		"speed_rating": 0.87,
		"summary": "经典赛道宽体神车，弯道响应犀利，出弯迅猛。",
	},
	"BMWM3GTR":
	{
		"name": "BMW M3 GTR 街道版",
		"short_name": "M3 GTR",
		"badge": "NFS · A 级",
		"source": "NFS:MW",
		"accent": Color(0.30, 0.82, 0.90, 1.0),
		"top_speed_kmh": 295.0,
		"accel": 0.83,
		"handling": 0.88,
		"nitro": 0.84,
		"speed_rating": 0.81,
		"summary": "均衡稳健的 V8 街跑，适合在城市街道长距离巡航。",
	},
	"911GT2":
	{
		"name": "Porsche 911 GT2",
		"short_name": "911 GT2",
		"badge": "NFS · S 级",
		"source": "NFS:MW",
		"accent": Color(0.95, 0.56, 0.22, 1.0),
		"top_speed_kmh": 318.0,
		"accel": 0.92,
		"handling": 0.86,
		"nitro": 0.89,
		"speed_rating": 0.92,
		"summary": "后置后驱双涡轮，直线冲刺猛烈，漂移乐趣十足。",
	},
	"911TURBO":
	{
		"name": "Porsche 911 Turbo S",
		"short_name": "911 Turbo S",
		"badge": "NFS · A 级",
		"source": "NFS:MW",
		"accent": Color(0.42, 0.68, 1.0, 1.0),
		"top_speed_kmh": 310.0,
		"accel": 0.90,
		"handling": 0.90,
		"nitro": 0.86,
		"speed_rating": 0.88,
		"summary": "全能四驱怪兽，起步迅捷、容错率高。",
	},
	"997S":
	{
		"name": "Porsche 911 Carrera S",
		"short_name": "911 Carrera S",
		"badge": "NFS · B 级",
		"source": "NFS:MW",
		"accent": Color(0.32, 0.86, 0.64, 1.0),
		"top_speed_kmh": 288.0,
		"accel": 0.79,
		"handling": 0.89,
		"nitro": 0.82,
		"speed_rating": 0.78,
		"summary": "轻盈优雅的 997 世代经典轿跑，驾驶手感纯粹。",
	},
}

var selected_car_id: String = DEFAULT_CAR_ID
var _cars: Array[Dictionary] = []
var _handling_data: Dictionary = {}
var _scene_cache: Dictionary = {}


func _ready() -> void:
	_register_driving_actions()
	_load_handling_data()
	_discover_cars()
	if not has_car(selected_car_id) and not _cars.is_empty():
		selected_car_id = str(_cars[0]["id"])


func _load_handling_data() -> void:
	if not FileAccess.file_exists(HANDLING_JSON_PATH):
		push_warning("GameState: missing %s" % HANDLING_JSON_PATH)
		return
	var text := FileAccess.get_file_as_string(HANDLING_JSON_PATH)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		_handling_data = parsed as Dictionary


func get_handling_spec(car_id: String) -> Dictionary:
	var cars_map: Dictionary = _handling_data.get("cars", {})
	if cars_map.has(car_id):
		return cars_map[car_id] as Dictionary
	return {}


func get_camera_spec(preset_name: String) -> Dictionary:
	var cams: Dictionary = _handling_data.get("cameras", {})
	if cams.has(preset_name):
		return cams[preset_name] as Dictionary
	return {}


func _register_driving_actions() -> void:
	_ensure_action("drive_accel", [KEY_W, KEY_UP])
	_ensure_action("drive_brake", [KEY_S, KEY_DOWN])
	_ensure_action("drive_left", [KEY_A, KEY_LEFT])
	_ensure_action("drive_right", [KEY_D, KEY_RIGHT])
	_ensure_action("drive_drift", [KEY_SPACE])
	_ensure_action("drive_nitro", [KEY_SHIFT])
	_ensure_action("drive_reset", [KEY_R])
	_ensure_action("drive_camera", [KEY_C])
	_ensure_action("drive_home", [KEY_H])
	_ensure_action("drive_auto_accel", [KEY_T])
	_ensure_action("game_pause", [KEY_ESCAPE])


func _ensure_action(action_name: String, keycodes: Array[int]) -> void:
	if not InputMap.has_action(action_name):
		InputMap.add_action(action_name)
	if not InputMap.action_get_events(action_name).is_empty():
		return
	for code in keycodes:
		var ev := InputEventKey.new()
		ev.physical_keycode = code as Key
		ev.keycode = code as Key
		InputMap.action_add_event(action_name, ev)


func _discover_cars() -> void:
	_cars.clear()
	var found: Dictionary = {}
	var dir := DirAccess.open(MODELS_DIR)
	if dir != null:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while not fname.is_empty():
			if not dir.current_is_dir() and fname.to_lower().ends_with(".glb"):
				var id := fname.get_basename()
				found[id] = MODELS_DIR.path_join(fname)
			fname = dir.get_next()
		dir.list_dir_end()

	for id in CAR_ORDER:
		if found.has(id):
			_cars.append(_make_car_entry(id, found[id]))
			found.erase(id)

	var extras := found.keys()
	extras.sort()
	for id in extras:
		_cars.append(_make_car_entry(str(id), found[id]))


func _make_car_entry(id: String, path: String) -> Dictionary:
	var meta: Dictionary = CAR_META.get(id, {})
	return {
		"id": id,
		"path": path,
		"name": str(meta.get("name", id)),
		"short_name": str(meta.get("short_name", id)),
		"badge": str(meta.get("badge", "未知")),
		"source": str(meta.get("source", "Custom")),
		"accent": meta.get("accent", Color(0.28, 0.62, 1.0, 1.0)),
		"top_speed_kmh": float(meta.get("top_speed_kmh", 290.0)),
		"accel": float(meta.get("accel", 0.80)),
		"handling": float(meta.get("handling", 0.82)),
		"nitro": float(meta.get("nitro", 0.80)),
		"speed_rating": float(meta.get("speed_rating", 0.80)),
		"summary": str(meta.get("summary", "已解锁车辆")),
	}


func get_cars() -> Array[Dictionary]:
	return _cars


func has_car(car_id: String) -> bool:
	for car in _cars:
		if str(car["id"]) == car_id:
			return true
	return false


func get_car_by_id(car_id: String) -> Dictionary:
	for car in _cars:
		if str(car["id"]) == car_id:
			return car
	if not _cars.is_empty():
		return _cars[0]
	return {}


func get_selected_car() -> Dictionary:
	return get_car_by_id(selected_car_id)


func get_selected_index() -> int:
	for i in range(_cars.size()):
		if str(_cars[i]["id"]) == selected_car_id:
			return i
	return 0


func select_car(car_id: String) -> void:
	if has_car(car_id):
		selected_car_id = car_id


func get_ai_car_ids(exclude_id: String, count: int) -> Array[String]:
	var pool: Array[String] = []
	for car in _cars:
		var cid := str(car["id"])
		if cid != exclude_id:
			pool.append(cid)
	var result: Array[String] = []
	for i in range(mini(count, pool.size())):
		result.append(pool[i])
	return result


## Returns a Node3D whose child car model faces Godot forward (-Z),
## centered horizontally around X=0, Z=0, with wheels grounded at Y=0.
## Metadata: "bounds_size" (Vector3 after orientation).
func instantiate_car_visual(car_id: String) -> Node3D:
	var car := get_car_by_id(car_id)
	var path := str(car.get("path", ""))
	if path.is_empty():
		return Node3D.new()
	var packed := _get_packed_scene(path)
	if packed == null:
		push_error("GameState: failed to load model %s" % path)
		return Node3D.new()

	var instance := packed.instantiate()
	var bounds := compute_model_bounds(instance)
	var outer := Node3D.new()
	outer.name = "CarVisual_%s" % car_id

	var orient := Node3D.new()
	orient.name = "OrientForward"
	# Source GLBs (both NFS:MW and Asphalt 8) face +X with -Z left; +90° Y maps +X -> -Z.
	orient.rotation.y = PI * 0.5
	outer.add_child(orient)

	var inner := Node3D.new()
	inner.name = "ModelInner"
	if bounds.size != Vector3.ZERO:
		var center := bounds.get_center()
		inner.position = Vector3(-center.x, -bounds.position.y, -center.z)
		outer.set_meta("bounds_size", Vector3(bounds.size.z, bounds.size.y, bounds.size.x))
	else:
		outer.set_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	inner.add_child(instance)
	orient.add_child(inner)
	return outer


func compute_model_bounds(root: Node) -> AABB:
	var has_bounds := false
	var merged := AABB()
	var stack: Array[Dictionary] = [{"node": root, "xform": Transform3D.IDENTITY}]

	while not stack.is_empty():
		var item: Dictionary = stack.pop_back()
		var node: Node = item["node"]
		var xform: Transform3D = item["xform"]
		if node is Node3D and node != root:
			xform = xform * (node as Node3D).transform
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			if mi.mesh != null:
				var aabb := xform * mi.get_aabb()
				if not has_bounds:
					merged = aabb
					has_bounds = true
				else:
					merged = merged.merge(aabb)
		for child in node.get_children():
			stack.push_back({"node": child, "xform": xform})
	return merged


func _get_packed_scene(path: String) -> PackedScene:
	if _scene_cache.has(path):
		return _scene_cache[path] as PackedScene
	var packed := load(path) as PackedScene
	if packed != null:
		_scene_cache[path] = packed
	return packed


func go_home() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file(SCENE_HOME)


func go_garage() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file(SCENE_GARAGE)


func go_race() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file(SCENE_RACE)


func go_free_roam() -> void:
	get_tree().paused = false
	get_tree().change_scene_to_file(SCENE_FREE_ROAM)
