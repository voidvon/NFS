extends Node

const MODELS_DIR: String = "res://assets/models"
const HANDLING_JSON_PATH: String = "res://resources/nfsmw_handling.json"
const NFS17_HANDLING_JSON_PATH: String = "res://resources/nfs17_handling.json"
const DEFAULT_CAR_ID: String = "FERRARI_488_CHALLENGE_EVO"
const SETTINGS_PATH: String = "user://settings.cfg"
const PROGRESS_PATH: String = "user://progress.json"
const WEB_STORAGE_SETTINGS_KEY: String = "ludao_nfs_settings_v2"
const WEB_STORAGE_PROGRESS_KEY: String = "ludao_nfs_progress_v1"
const SETTINGS_SCHEMA_VERSION: int = 2
const PROGRESS_SCHEMA_VERSION: int = 1
const DEFAULT_UNLOCKED_STAGE_COUNT: int = 8  # All 8 stages unlocked for immediate highway testing
const CAMERA_VIEW_COUNT: int = 4
const CONTROL_MODE_TILT: String = "tilt"
const CONTROL_MODE_BUTTONS: String = "buttons"
const WEB_TILT_HINTS := {
	"gesture": "轻触屏幕，允许访问运动传感器",
	"permission": "请允许浏览器访问运动传感器",
	"waiting": "正在连接重力感应",
	"insecure": "重力感应需要 HTTPS 安全连接",
	"denied": "请允许网站访问运动传感器后重试",
	"timeout": "未收到运动数据，点击操控方式重试",
	"unsupported": "此浏览器无法使用重力感应",
}
const RACE_MODE_SPRINT: String = "sprint"
const RACE_MODE_TIME_TRIAL: String = "time_trial"
const TIME_MODE_DAY: String = "day"
const TIME_MODE_SUNSET: String = "sunset"
const TIME_MODE_NIGHT: String = "night"
const TIME_MODE_DYNAMIC: String = "dynamic"
const TIME_MODE_ORDER: Array[String] = [
	TIME_MODE_DYNAMIC,
	TIME_MODE_DAY,
	TIME_MODE_SUNSET,
	TIME_MODE_NIGHT,
]
const GRAPHICS_QUALITY_LOW: String = "low"
const GRAPHICS_QUALITY_MEDIUM: String = "medium"
const GRAPHICS_QUALITY_HIGH: String = "high"
const GRAPHICS_QUALITY_ORDER: Array[String] = [
	GRAPHICS_QUALITY_LOW,
	GRAPHICS_QUALITY_MEDIUM,
	GRAPHICS_QUALITY_HIGH,
]
const TARGET_FPS_UNLIMITED: int = 0
const TARGET_FPS_OPTIONS: Array[int] = [30, 60, 90, 120, TARGET_FPS_UNLIMITED]

signal mobile_controls_changed
signal audio_settings_changed
signal time_of_day_changed(mode: String)
signal graphics_quality_changed(quality: String)
signal target_fps_changed(fps: int)
signal progress_changed

const SCENE_BOOT: String = "res://scenes/boot_loading.tscn"
const SCENE_HOME: String = "res://scenes/home.tscn"
const SCENE_GARAGE: String = "res://scenes/garage.tscn"
const SCENE_RACE_SELECT: String = "res://scenes/race_select.tscn"
const SCENE_RACE: String = "res://scenes/race.tscn"
const SCENE_FREE_ROAM: String = "res://scenes/free_roam.tscn"

const MIN_RACE_VEHICLES: int = 5

const RACE_STAGES: Array[Dictionary] = [
	{
		"id": "stage_01",
		"index_str": "01",
		"series": "鹭岛山海赛事",
		"card_title": "鹭江初试",
		"hero_title": "鹭江老城初试",
		"subtitle_en": "LUJIANG HARBOR · STAGE 01",
		"location": "双子塔 → 鹭江道 → 思明老城",
		"length_km": 7.6,
		"difficulty": 2,
		"target_rank": 3,
		"time_mode": "fixed",
		"time_hours": 17.85,
		"weather": "rain",
		"rain_intensity": 0.88,
		"is_circuit": false,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_01.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_01.svg",
	},
	{
		"id": "stage_02",
		"index_str": "02",
		"series": "鹭岛山海赛事",
		"card_title": "鹭洲狐尾",
		"hero_title": "白鹭洲狐尾盘山",
		"subtitle_en": "BAILUZHOU & HUWEI · STAGE 02",
		"location": "沙坡尾 → 白鹭洲 → 狐尾山顶",
		"length_km": 8.0,
		"difficulty": 2,
		"target_rank": 3,
		"time_mode": "fixed",
		"time_hours": 14.5,
		"is_circuit": false,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_02.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_02.svg",
	},
	{
		"id": "stage_03",
		"index_str": "03",
		"series": "鹭岛山海赛事",
		"card_title": "上李怪坡",
		"hero_title": "上李水库怪坡",
		"subtitle_en": "SHANGLI RESERVOIR · STAGE 03",
		"location": "演武大桥 → 上李水库 → 怪坡",
		"length_km": 7.7,
		"difficulty": 3,
		"target_rank": 3,
		"time_mode": "fixed",
		"time_hours": 15.5,
		"is_circuit": false,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_03.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_03.svg",
	},
	{
		"id": "stage_04",
		"index_str": "04",
		"series": "鹭岛山海赛事",
		"card_title": "日落山城",
		"hero_title": "日落山城速降",
		"subtitle_en": "SUNSET DOWNHILL · STAGE 04",
		"location": "怪坡逆降 → 演武日落 → 鹭江",
		"length_km": 10.5,
		"difficulty": 3,
		"target_rank": 2,
		"time_mode": "fixed",
		"time_hours": 17.80,
		"is_circuit": false,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_04.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_04.svg",
	},
	{
		"id": "stage_05",
		"index_str": "05",
		"series": "鹭岛山海赛事",
		"card_title": "梅海盘山",
		"hero_title": "梅海岭盘山战",
		"subtitle_en": "MEIHAILING TOUGE · STAGE 05",
		"location": "文屏 → 梅海岭登顶 → 东山水库",
		"length_km": 8.7,
		"difficulty": 4,
		"target_rank": 2,
		"time_mode": "fixed",
		"time_hours": 18.25,
		"is_circuit": false,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_05.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_05.svg",
	},
	{
		"id": "stage_06",
		"index_str": "06",
		"series": "鹭岛山海赛事",
		"card_title": "狐尾夜巡",
		"hero_title": "狐尾午夜巡航",
		"subtitle_en": "MIDNIGHT HARBOR · STAGE 06",
		"location": "狐尾山夜降 → 白鹭洲 → 双子塔",
		"length_km": 11.1,
		"difficulty": 4,
		"target_rank": 2,
		"time_mode": "fixed",
		"time_hours": 22.5,
		"is_circuit": false,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_06.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_06.svg",
	},
	{
		"id": "stage_07",
		"index_str": "07",
		"series": "鹭岛山海赛事",
		"card_title": "云顶竞逐",
		"hero_title": "云顶峰发卡冲顶",
		"subtitle_en": "YUNDING SUMMIT · STAGE 07",
		"location": "上李水库 → 龙虎19发卡 → 云顶307m",
		"length_km": 11.5,
		"difficulty": 5,
		"target_rank": 1,
		"time_mode": "fixed",
		"time_hours": 0.5,
		"is_circuit": false,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_07.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_07.svg",
	},
	{
		"id": "stage_08",
		"index_str": "08",
		"series": "鹭岛山海赛事",
		"card_title": "鹭岛决战",
		"hero_title": "鹭岛山海决战",
		"subtitle_en": "LUDAO GRAND LOOP · STAGE 08",
		"location": "老城 → 东坪山 → 19发卡速降 → 双子塔",
		"length_km": 20.6,
		"difficulty": 5,
		"target_rank": 1,
		"time_mode": "dynamic",
		"time_hours": 17.55,
		"is_circuit": true,
		"race_mode": RACE_MODE_SPRINT,
		"bg_texture": "res://assets/ui/race_select/bg_stage_08.jpg",
		"thumb_texture": "res://assets/ui/race_select/thumb_stage_08.svg",
	},
]

const CAR_ORDER: Array[String] = [
	"FERRARI_488_CHALLENGE_EVO",
	"AMG_GT_BLACK_SERIES",
	"911GT2",
	"911TURBO",
	"997S",
	"BMWM3GTRE46",
	"BMWM3GTR",
]

const GARAGE_CAR_IDS: Array[String] = [
	"FERRARI_488_CHALLENGE_EVO",
	"AMG_GT_BLACK_SERIES",
	"911GT2",
]

const CAR_META: Dictionary = {
	"FERRARI_488_CHALLENGE_EVO":
	{
		"name": "法拉利 488 Challenge Evo",
		"short_name": "488 Evo",
		"badge": "A8 · S 级",
		"source": "Asphalt 8",
		"accent": Color(0.92, 0.14, 0.16, 1.0),
		"top_speed_kmh": 290.0,
		"accel": 0.94,
		"handling": 0.96,
		"nitro": 0.92,
		"speed_rating": 0.95,
		"summary": "3.9L V8 双涡轮赛道版跃马，极速入弯与长直道氮气冲刺凌厉。",
	},
	"AMG_GT_BLACK_SERIES":
	{
		"name": "梅赛德斯-AMG GT Black Series",
		"short_name": "AMG GT BS",
		"badge": "A8 · S 级",
		"source": "Asphalt 8",
		"accent": Color(0.96, 0.45, 0.14, 1.0),
		"top_speed_kmh": 288.0,
		"accel": 0.92,
		"handling": 0.92,
		"nitro": 0.91,
		"speed_rating": 0.93,
		"summary": "V8 双涡轮赛道猛兽，中后段冲刺厚重、弯道姿态稳健。",
	},
	"BMWM3GTRE46":
	{
		"name": "BMW M3 GTR E46",
		"short_name": "M3 GTR E46",
		"badge": "NFS · 传奇",
		"source": "NFS:MW",
		"accent": Color(0.27, 0.62, 1.0, 1.0),
		"top_speed_kmh": 280.0,
		"accel": 0.88,
		"handling": 0.94,
		"nitro": 0.89,
		"speed_rating": 0.88,
		"summary": "经典赛道宽体神车，弯道响应犀利，出弯迅猛。",
	},
	"BMWM3GTR":
	{
		"name": "BMW M3 GTR 街道版",
		"short_name": "M3 GTR",
		"badge": "NFS · A 级",
		"source": "NFS:MW",
		"accent": Color(0.30, 0.82, 0.90, 1.0),
		"top_speed_kmh": 275.0,
		"accel": 0.85,
		"handling": 0.88,
		"nitro": 0.86,
		"speed_rating": 0.85,
		"summary": "均衡稳健的 V8 街跑，适合在城市街道长距离巡航。",
	},
	"911GT2":
	{
		"name": "Porsche 911 GT2",
		"short_name": "911 GT2",
		"badge": "NFS · S 级",
		"source": "NFS:MW",
		"accent": Color(0.95, 0.56, 0.22, 1.0),
		"top_speed_kmh": 286.0,
		"accel": 0.96,
		"handling": 0.91,
		"nitro": 0.90,
		"speed_rating": 0.92,
		"summary": "后置后驱双涡轮，起步弹射最猛，出弯爆发凌厉。",
	},
	"911TURBO":
	{
		"name": "Porsche 911 Turbo S",
		"short_name": "911 Turbo S",
		"badge": "NFS · A+ 级",
		"source": "NFS:MW",
		"accent": Color(0.42, 0.68, 1.0, 1.0),
		"top_speed_kmh": 282.0,
		"accel": 0.90,
		"handling": 0.91,
		"nitro": 0.88,
		"speed_rating": 0.89,
		"summary": "全能四驱怪兽，制动稳健、容错率高。",
	},
	"997S":
	{
		"name": "Porsche 911 Carrera S",
		"short_name": "911 Carrera S",
		"badge": "NFS · A 级",
		"source": "NFS:MW",
		"accent": Color(0.32, 0.86, 0.64, 1.0),
		"top_speed_kmh": 273.0,
		"accel": 0.83,
		"handling": 0.90,
		"nitro": 0.85,
		"speed_rating": 0.84,
		"summary": "轻盈优雅的 997 世代经典轿跑，山路弯道灵活纯粹。",
	},
}

var settings_path: String = SETTINGS_PATH
var progress_path: String = PROGRESS_PATH
var selected_car_id: String = DEFAULT_CAR_ID
var current_race_mode: String = RACE_MODE_SPRINT
var selected_race_stage_index: int = 0
var unlocked_race_stage_count: int = DEFAULT_UNLOCKED_STAGE_COUNT
var time_of_day: String = TIME_MODE_DYNAMIC
var dynamic_time_hours: float = 16.0  # Starts in golden afternoon -> flows smoothly into sunset & night
var mobile_control_mode: String = CONTROL_MODE_BUTTONS
var web_tilt_hint: String = ""
var web_tilt_deg: float = NAN
var _web_tilt: JavaScriptObject
var _web_ipad_checked: bool = false
var _web_is_ipad: bool = false
var tilt_sensitivity: float = 1.0
var tilt_zero_offset_deg: float = 0.0
var desktop_auto_accelerate: bool = false
var camera_view_mode: int = 0
var show_fps_overlay: bool = false
var target_fps: int = 60
var graphics_quality: String = GRAPHICS_QUALITY_MEDIUM
var music_enabled: bool = true
var master_audio_enabled: bool = true
var _stage_progress: Dictionary = {}
var _career_stats: Dictionary = _make_default_career_stats()
var _pending_distance_km: float = 0.0
var _active_is_showroom: bool = false
var _cars: Array[Dictionary] = []
var _garage_cars: Array[Dictionary] = []
var _handling_data: Dictionary = {}
var _nfs17_data: Dictionary = {}
var _scene_cache: Dictionary = {}
var _resource_cache: Dictionary = {}
var _transition_in_progress: bool = false
var _pending_home_mode: String = ""
var _pending_home_entrance: bool = false
var _fps_layer: CanvasLayer = null
var _fps_panel: PanelContainer = null
var _fps_main_label: Label = null
var _fps_sub_label: Label = null
var _fps_accum_t: float = 0.0
var _fps_accum_frames: int = 0
var _fps_max_dt: float = 0.0
var _fps_last_scene_name: String = ""


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_reset_settings_to_defaults()
	_reset_progress_state_to_defaults()
	_load_user_settings()
	_sync_web_tilt()
	_load_user_progress()
	apply_audio_settings()
	apply_frame_rate_settings()
	var root_vp := get_viewport()
	if root_vp != null and not root_vp.size_changed.is_connected(_on_root_viewport_resized):
		root_vp.size_changed.connect(_on_root_viewport_resized)
	call_deferred("apply_graphics_settings_to_viewport", root_vp, false)
	_register_driving_actions()
	_load_handling_data()
	_discover_cars()
	if not has_garage_car(selected_car_id) and not _garage_cars.is_empty():
		selected_car_id = str(_garage_cars[0]["id"])
	_clamp_selected_race_stage()
	_build_fps_overlay()


func _notification(what: int) -> void:
	if (
		what == NOTIFICATION_WM_CLOSE_REQUEST
		or what == NOTIFICATION_APPLICATION_PAUSED
		or what == NOTIFICATION_APPLICATION_FOCUS_OUT
	):
		if _pending_distance_km >= 0.01:
			flush_driven_distance()


func _process(delta: float) -> void:
	if _web_tilt != null:
		_poll_web_tilt()
	if _fps_layer == null or not show_fps_overlay:
		return
	_fps_accum_t += delta
	_fps_accum_frames += 1
	if delta > _fps_max_dt:
		_fps_max_dt = delta
	if _fps_accum_t < 0.25:
		return
	var avg_dt := _fps_accum_t / float(maxi(_fps_accum_frames, 1))
	var fps_val := int(roundf(1.0 / maxf(avg_dt, 0.0001)))
	var avg_ms := avg_dt * 1000.0
	var peak_ms := _fps_max_dt * 1000.0
	_fps_accum_t = 0.0
	_fps_accum_frames = 0
	_fps_max_dt = 0.0

	_update_fps_overlay_dock()
	if _fps_main_label != null:
		_fps_main_label.text = "%d FPS · %.1fms" % [fps_val, avg_ms]
		var col := Color(0.32, 0.96, 0.56, 1.0)
		var ref_fps := 60 if target_fps <= 0 else mini(target_fps, 60)
		if fps_val < int(roundf(float(ref_fps) * 0.58)):
			col = Color(1.0, 0.34, 0.26, 1.0)
		elif fps_val < int(roundf(float(ref_fps) * 0.87)):
			col = Color(1.0, 0.78, 0.24, 1.0)
		_fps_main_label.add_theme_color_override("font_color", col)
	if _fps_sub_label != null:
		var vp := get_viewport()
		var scale_3d := vp.scaling_3d_scale if vp != null else 1.0
		var aa_parts: Array[String] = []
		if vp != null:
			match vp.msaa_3d:
				Viewport.MSAA_2X:
					aa_parts.append("2xMSAA")
				Viewport.MSAA_4X:
					aa_parts.append("4xMSAA")
				Viewport.MSAA_8X:
					aa_parts.append("8xMSAA")
			if vp.screen_space_aa == Viewport.SCREEN_SPACE_AA_FXAA:
				aa_parts.append("FXAA")
		var aa_txt := "+".join(aa_parts) if not aa_parts.is_empty() else "无AA"
		# Leave the brake button and the map legend clear on narrow screens.
		var in_drive := _fps_last_scene_name in ["Race", "FreeRoam"]
		var separator := "\n" if in_drive else " · "
		_fps_sub_label.text = "峰值 %.0fms%s%s %.0f%% · %s" % [
			peak_ms, separator, get_graphics_quality_label(), scale_3d * 100.0, aa_txt
		]


func set_fps_overlay_visible(on: bool) -> void:
	show_fps_overlay = on
	if _fps_layer != null:
		_fps_layer.visible = on
	_save_user_settings()
	mobile_controls_changed.emit()


func set_fps_overlay_temporarily_hidden(hidden: bool) -> void:
	if _fps_layer == null:
		return
	_fps_layer.visible = false if hidden else show_fps_overlay


func get_car_display_name(car: Dictionary = {}) -> String:
	var c := car if not car.is_empty() else get_selected_car()
	var cid := str(c.get("id", selected_car_id))
	const DISPLAY_NAMES := {
		"FERRARI_488_CHALLENGE_EVO": "法拉利 488 Evo",
		"AMG_GT_BLACK_SERIES": "AMG GT Black Series",
		"BMWM3GTRE46": "宝马 M3 GTR E46",
		"BMWM3GTR": "宝马 M3 GTR",
		"911GT2": "保时捷 911 GT2",
		"911TURBO": "保时捷 911 Turbo S",
		"997S": "保时捷 911 Carrera S",
	}
	if DISPLAY_NAMES.has(cid):
		return str(DISPLAY_NAMES[cid])
	return str(c.get("short_name", c.get("name", cid)))


func _build_fps_overlay() -> void:
	_fps_layer = CanvasLayer.new()
	_fps_layer.name = "FpsOverlay"
	_fps_layer.layer = 95
	_fps_layer.process_mode = Node.PROCESS_MODE_ALWAYS
	_fps_layer.visible = show_fps_overlay
	add_child(_fps_layer)

	_fps_panel = PanelContainer.new()
	_fps_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.045, 0.08, 0.76)
	sb.border_color = Color(0.45, 0.65, 0.88, 0.55)
	sb.set_border_width_all(1)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 6.0
	sb.content_margin_bottom = 6.0
	_fps_panel.add_theme_stylebox_override("panel", sb)
	_fps_layer.add_child(_fps_panel)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 1)
	_fps_panel.add_child(vb)

	_fps_main_label = Label.new()
	_fps_main_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_main_label.text = "-- FPS · --ms"
	_fps_main_label.add_theme_font_size_override("font_size", 22)
	_fps_main_label.add_theme_color_override("font_color", Color(0.32, 0.96, 0.56, 1.0))
	_fps_main_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	_fps_main_label.add_theme_constant_override("shadow_offset_y", 1)
	vb.add_child(_fps_main_label)

	_fps_sub_label = Label.new()
	_fps_sub_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_sub_label.text = "峰值 --ms"
	_fps_sub_label.add_theme_font_size_override("font_size", 18)
	_fps_sub_label.add_theme_color_override("font_color", Color(0.76, 0.86, 0.96, 0.92))
	vb.add_child(_fps_sub_label)
	_update_fps_overlay_dock()


func _update_fps_overlay_dock() -> void:
	if _fps_panel == null:
		return
	var tree := get_tree()
	var sc: Node = tree.current_scene if tree != null else null
	var sc_name: String = str(sc.name) if sc != null else ""
	if sc_name == _fps_last_scene_name:
		return
	_fps_last_scene_name = sc_name
	if sc_name == "Race" or sc_name == "FreeRoam":
		# Sit cleanly in Bottom-Right so it never overlaps the mid-left minimap or top HUD strips.
		_fps_panel.anchor_left = 1.0
		_fps_panel.anchor_right = 1.0
		_fps_panel.anchor_top = 1.0
		_fps_panel.anchor_bottom = 1.0
		_fps_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		_fps_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_fps_panel.offset_left = -226.0
		_fps_panel.offset_right = -20.0
		_fps_panel.offset_top = -104.0
		_fps_panel.offset_bottom = -16.0
	else:
		# Home / Garage: sit cleanly at Top-Center so it never overlaps the Top-Right gear button or spec card.
		_fps_panel.anchor_left = 0.5
		_fps_panel.anchor_right = 0.5
		_fps_panel.anchor_top = 0.0
		_fps_panel.anchor_bottom = 0.0
		_fps_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_fps_panel.offset_left = -96.0
		_fps_panel.offset_right = 96.0
		_fps_panel.offset_top = 14.0
		_fps_panel.offset_bottom = 60.0


func is_mobile_platform() -> bool:
	if (
		OS.has_feature("android")
		or OS.has_feature("ios")
		or OS.has_feature("web_android")
		or OS.has_feature("web_ios")
	):
		return true
	if OS.has_feature("web"):
		if not _web_ipad_checked:
			_web_ipad_checked = true
			if Engine.has_singleton("JavaScriptBridge"):
				var bridge: Object = Engine.get_singleton("JavaScriptBridge")
				_web_is_ipad = bool(
					bridge.call(
						"eval",
						"navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1",
						true
					)
				)
		return _web_is_ipad
	return false


func _stop_web_tilt() -> void:
	if _web_tilt != null:
		_web_tilt.stop()
		_web_tilt = null
	web_tilt_deg = NAN


func _exit_tree() -> void:
	_stop_web_tilt()


func _sync_web_tilt() -> void:
	_stop_web_tilt()
	web_tilt_hint = ""
	if not OS.has_feature("web") or not is_mobile_platform() or mobile_control_mode != CONTROL_MODE_TILT:
		return
	if Engine.has_singleton("JavaScriptBridge"):
		var bridge: Object = Engine.get_singleton("JavaScriptBridge")
		if not bool(bridge.call("eval", "Boolean(window.ludaoTilt)", true)):
			bridge.call("eval", FileAccess.get_file_as_string("res://scripts/web_tilt.js"), true)
		_web_tilt = bridge.call("get_interface", "ludaoTilt")
	if _web_tilt == null:
		web_tilt_hint = WEB_TILT_HINTS["unsupported"]
		return
	_web_tilt.start()
	_poll_web_tilt(false)


func _poll_web_tilt(notify: bool = true) -> void:
	var sample: Variant = _web_tilt.read()
	web_tilt_deg = NAN
	if sample == null:
		return
	var previous_hint := web_tilt_hint
	if sample is float or sample is int:
		web_tilt_deg = float(sample)
		web_tilt_hint = ""
	else:
		web_tilt_hint = WEB_TILT_HINTS.get(sample, WEB_TILT_HINTS["unsupported"])
		if sample not in ["gesture", "permission", "waiting"]:
			_stop_web_tilt()
	if notify and previous_hint != web_tilt_hint:
		mobile_controls_changed.emit()


func get_active_mobile_control_mode() -> String:
	# Keep the saved preference intact when this browser cannot deliver tilt.
	return mobile_control_mode if web_tilt_hint.is_empty() else CONTROL_MODE_BUTTONS


func set_mobile_control_mode(mode: String) -> void:
	var norm := CONTROL_MODE_TILT if mode == CONTROL_MODE_TILT else CONTROL_MODE_BUTTONS
	if mobile_control_mode == norm:
		return
	mobile_control_mode = norm
	_sync_web_tilt()
	_save_user_settings()
	mobile_controls_changed.emit()


func toggle_mobile_control_mode() -> String:
	if not web_tilt_hint.is_empty():
		if _web_tilt == null:
			_sync_web_tilt()
			mobile_controls_changed.emit()
		return get_active_mobile_control_mode()
	var next_mode := CONTROL_MODE_BUTTONS if mobile_control_mode == CONTROL_MODE_TILT else CONTROL_MODE_TILT
	set_mobile_control_mode(next_mode)
	return get_active_mobile_control_mode()


func get_mobile_control_mode_label() -> String:
	return "重力感应" if get_active_mobile_control_mode() == CONTROL_MODE_TILT else "屏幕按键"


func set_tilt_sensitivity(val: float) -> void:
	var clamped := clampf(val, 0.5, 1.6)
	if absf(tilt_sensitivity - clamped) < 0.005:
		return
	tilt_sensitivity = clamped
	_save_user_settings()
	mobile_controls_changed.emit()


func set_tilt_zero_offset_deg(deg_val: float) -> void:
	tilt_zero_offset_deg = clampf(deg_val, -25.0, 25.0)
	_save_user_settings()
	mobile_controls_changed.emit()


func _normalize_time_mode(mode: String) -> String:
	if mode in TIME_MODE_ORDER:
		return mode
	return TIME_MODE_DYNAMIC


func is_night_mode() -> bool:
	if time_of_day == TIME_MODE_NIGHT:
		return true
	if time_of_day == TIME_MODE_DYNAMIC:
		var h := fposmod(dynamic_time_hours, 24.0)
		return h < 5.4 or h >= 18.8
	return false


func is_dynamic_time_mode() -> bool:
	return time_of_day == TIME_MODE_DYNAMIC


func get_active_time_hours() -> float:
	match time_of_day:
		TIME_MODE_DAY:
			return XiamenTimeOfDay.HOUR_DAY
		TIME_MODE_SUNSET:
			return XiamenTimeOfDay.HOUR_SUNSET
		TIME_MODE_NIGHT:
			return XiamenTimeOfDay.HOUR_NIGHT
		_:
			return dynamic_time_hours


func get_time_mode_label(mode: String = "") -> String:
	var m := time_of_day if mode.is_empty() else mode
	match m:
		TIME_MODE_DAY:
			return "晴朗白天"
		TIME_MODE_SUNSET:
			return "滨海日落"
		TIME_MODE_NIGHT:
			return "午夜霓虹"
		_:
			return "动态昼夜"


func set_time_of_day(mode: String) -> void:
	var norm := _normalize_time_mode(mode)
	if time_of_day == norm:
		return
	time_of_day = norm
	_save_user_settings()
	time_of_day_changed.emit(time_of_day)
	mobile_controls_changed.emit()


func cycle_time_of_day() -> String:
	var idx := TIME_MODE_ORDER.find(time_of_day)
	var next_mode := TIME_MODE_ORDER[(idx + 1) % TIME_MODE_ORDER.size()]
	set_time_of_day(next_mode)
	return time_of_day


func toggle_time_of_day() -> bool:
	cycle_time_of_day()
	return is_night_mode()


func _make_default_career_stats() -> Dictionary:
	return {
		"total_races": 0,
		"total_wins": 0,
		"total_clears": 0,
		"total_distance_km": 0.0,
		"last_played_stage_id": "",
		"last_played_car_id": "",
	}


func _reset_settings_to_defaults() -> void:
	mobile_control_mode = CONTROL_MODE_TILT if is_mobile_platform() else CONTROL_MODE_BUTTONS
	tilt_sensitivity = 1.0
	tilt_zero_offset_deg = 0.0
	desktop_auto_accelerate = false
	camera_view_mode = 0
	show_fps_overlay = false
	target_fps = _get_default_target_fps()
	time_of_day = TIME_MODE_DYNAMIC
	graphics_quality = _get_default_graphics_quality()
	music_enabled = true
	master_audio_enabled = true
	selected_car_id = DEFAULT_CAR_ID
	selected_race_stage_index = 0


func _reset_progress_state_to_defaults() -> void:
	unlocked_race_stage_count = clampi(DEFAULT_UNLOCKED_STAGE_COUNT, 1, maxi(RACE_STAGES.size(), 1))
	_stage_progress.clear()
	_career_stats = _make_default_career_stats()
	_pending_distance_km = 0.0


func _clamp_selected_race_stage() -> void:
	var max_stage := maxi(RACE_STAGES.size() - 1, 0)
	var max_unlocked := clampi(unlocked_race_stage_count - 1, 0, max_stage)
	selected_race_stage_index = clampi(selected_race_stage_index, 0, max_unlocked)


func is_music_enabled() -> bool:
	return music_enabled


func set_music_enabled(enabled: bool) -> void:
	if music_enabled == enabled:
		apply_audio_settings()
		return
	music_enabled = enabled
	apply_audio_settings()
	_save_user_settings()
	audio_settings_changed.emit()
	mobile_controls_changed.emit()


func toggle_music_enabled() -> bool:
	set_music_enabled(not music_enabled)
	return music_enabled


func is_master_audio_enabled() -> bool:
	return master_audio_enabled


func set_master_audio_enabled(enabled: bool) -> void:
	if master_audio_enabled == enabled:
		apply_audio_settings()
		return
	master_audio_enabled = enabled
	apply_audio_settings()
	_save_user_settings()
	audio_settings_changed.emit()
	mobile_controls_changed.emit()


func toggle_master_audio_enabled() -> bool:
	set_master_audio_enabled(not master_audio_enabled)
	return master_audio_enabled


func apply_audio_settings() -> void:
	var master_idx := AudioServer.get_bus_index("Master")
	if master_idx >= 0:
		AudioServer.set_bus_mute(master_idx, not master_audio_enabled)
	var music_idx := AudioServer.get_bus_index("Music")
	if music_idx >= 0:
		AudioServer.set_bus_mute(music_idx, not music_enabled)


func set_camera_view_mode(mode: int) -> void:
	var norm := posmod(mode, CAMERA_VIEW_COUNT)
	if camera_view_mode == norm:
		return
	camera_view_mode = norm
	_save_user_settings()


func set_desktop_auto_accelerate(enabled: bool) -> void:
	if desktop_auto_accelerate == enabled:
		return
	desktop_auto_accelerate = enabled
	_save_user_settings()


func _web_storage_get(key: String) -> String:
	if not OS.has_feature("web") or not Engine.has_singleton("JavaScriptBridge"):
		return ""
	var bridge: Object = Engine.get_singleton("JavaScriptBridge")
	var js := (
		"(function(){try{return window.localStorage.getItem('%s')||'';}catch(e){return '';}})()"
		% key
	)
	var b64_val: Variant = bridge.call("eval", js)
	var b64 := str(b64_val) if b64_val != null else ""
	if b64.is_empty():
		return ""
	return Marshalls.base64_to_utf8(b64)


func _web_storage_set(key: String, text: String) -> void:
	if not OS.has_feature("web") or not Engine.has_singleton("JavaScriptBridge"):
		return
	var bridge: Object = Engine.get_singleton("JavaScriptBridge")
	var b64 := Marshalls.utf8_to_base64(text)
	var js := (
		"(function(){try{window.localStorage.setItem('%s','%s');}catch(e){}})()"
		% [key, b64]
	)
	bridge.call("eval", js)


func _load_user_settings() -> void:
	var cfg := ConfigFile.new()
	var loaded := cfg.load(settings_path) == OK
	if not loaded and OS.has_feature("web") and settings_path == SETTINGS_PATH:
		var web_txt := _web_storage_get(WEB_STORAGE_SETTINGS_KEY)
		if not web_txt.is_empty():
			loaded = cfg.parse(web_txt) == OK
	if not loaded:
		return
	var default_mode := CONTROL_MODE_TILT if is_mobile_platform() else CONTROL_MODE_BUTTONS
	var loaded_mode := str(cfg.get_value("controls", "mode", default_mode))
	mobile_control_mode = CONTROL_MODE_TILT if loaded_mode == CONTROL_MODE_TILT else CONTROL_MODE_BUTTONS
	tilt_sensitivity = clampf(float(cfg.get_value("controls", "tilt_sensitivity", 1.0)), 0.5, 1.6)
	tilt_zero_offset_deg = clampf(float(cfg.get_value("controls", "tilt_zero_offset_deg", 0.0)), -25.0, 25.0)
	desktop_auto_accelerate = bool(cfg.get_value("controls", "desktop_auto_accelerate", false))
	camera_view_mode = posmod(int(cfg.get_value("controls", "camera_view_mode", 0)), CAMERA_VIEW_COUNT)
	show_fps_overlay = bool(cfg.get_value("display", "show_fps_overlay", false))
	target_fps = _normalize_target_fps(
		int(cfg.get_value("display", "target_fps", _get_default_target_fps()))
	)
	var loaded_tod := str(cfg.get_value("display", "time_of_day", TIME_MODE_DYNAMIC))
	time_of_day = _normalize_time_mode(loaded_tod)
	var loaded_q := str(
		cfg.get_value("display", "graphics_quality", _get_default_graphics_quality())
	)
	graphics_quality = _normalize_graphics_quality(loaded_q)
	music_enabled = bool(cfg.get_value("audio", "music_enabled", true))
	master_audio_enabled = bool(cfg.get_value("audio", "master_audio_enabled", true))
	var loaded_car := str(cfg.get_value("preferences", "selected_car_id", DEFAULT_CAR_ID))
	if not loaded_car.is_empty():
		selected_car_id = loaded_car
	selected_race_stage_index = clampi(
		int(cfg.get_value("preferences", "selected_race_stage_index", 0)),
		0,
		maxi(RACE_STAGES.size() - 1, 0)
	)


func _save_user_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(settings_path)
	cfg.set_value("meta", "schema_version", SETTINGS_SCHEMA_VERSION)
	cfg.set_value("controls", "mode", mobile_control_mode)
	cfg.set_value("controls", "tilt_sensitivity", tilt_sensitivity)
	cfg.set_value("controls", "tilt_zero_offset_deg", tilt_zero_offset_deg)
	cfg.set_value("controls", "desktop_auto_accelerate", desktop_auto_accelerate)
	cfg.set_value("controls", "camera_view_mode", camera_view_mode)
	cfg.set_value("display", "show_fps_overlay", show_fps_overlay)
	cfg.set_value("display", "target_fps", target_fps)
	cfg.set_value("display", "time_of_day", time_of_day)
	cfg.set_value("display", "graphics_quality", graphics_quality)
	cfg.set_value("audio", "music_enabled", music_enabled)
	cfg.set_value("audio", "master_audio_enabled", master_audio_enabled)
	cfg.set_value("preferences", "selected_car_id", selected_car_id)
	cfg.set_value("preferences", "selected_race_stage_index", selected_race_stage_index)
	var err := cfg.save(settings_path)
	if err != OK:
		push_warning("GameState: failed to save settings to %s (err=%d)" % [settings_path, err])
	if OS.has_feature("web") and settings_path == SETTINGS_PATH:
		_web_storage_set(WEB_STORAGE_SETTINGS_KEY, cfg.encode_to_text())


func _normalize_stage_record(raw: Dictionary) -> Dictionary:
	return {
		"cleared": bool(raw.get("cleared", false)),
		"best_rank": maxi(int(raw.get("best_rank", 0)), 0),
		"best_time_sec": maxf(float(raw.get("best_time_sec", 0.0)), 0.0),
		"best_car_id": str(raw.get("best_car_id", "")),
		"plays": maxi(int(raw.get("plays", 0)), 0),
		"clears": maxi(int(raw.get("clears", 0)), 0),
		"wins": maxi(int(raw.get("wins", 0)), 0),
		"last_played_unix": maxi(int(raw.get("last_played_unix", 0)), 0),
	}


func _load_user_progress() -> void:
	var txt := ""
	if FileAccess.file_exists(progress_path):
		txt = FileAccess.get_file_as_string(progress_path)
	elif OS.has_feature("web") and progress_path == PROGRESS_PATH:
		txt = _web_storage_get(WEB_STORAGE_PROGRESS_KEY)
	if txt.is_empty():
		return
	var parsed: Variant = JSON.parse_string(txt)
	if not (parsed is Dictionary):
		push_warning("GameState: invalid progress file %s" % progress_path)
		return
	var data := parsed as Dictionary
	var max_stages := maxi(RACE_STAGES.size(), 1)
	unlocked_race_stage_count = clampi(
		int(data.get("unlocked_race_stage_count", DEFAULT_UNLOCKED_STAGE_COUNT)),
		1,
		max_stages
	)
	var raw_career: Variant = data.get("career", {})
	if raw_career is Dictionary:
		var c := raw_career as Dictionary
		_career_stats = {
			"total_races": maxi(int(c.get("total_races", 0)), 0),
			"total_wins": maxi(int(c.get("total_wins", 0)), 0),
			"total_clears": maxi(int(c.get("total_clears", 0)), 0),
			"total_distance_km": maxf(float(c.get("total_distance_km", 0.0)), 0.0),
			"last_played_stage_id": str(c.get("last_played_stage_id", "")),
			"last_played_car_id": str(c.get("last_played_car_id", "")),
		}
	_stage_progress.clear()
	var raw_stages: Variant = data.get("stages", {})
	if raw_stages is Dictionary:
		for stage_id in (raw_stages as Dictionary).keys():
			var item: Variant = (raw_stages as Dictionary)[stage_id]
			if item is Dictionary:
				_stage_progress[str(stage_id)] = _normalize_stage_record(item as Dictionary)


func _save_user_progress() -> void:
	if _pending_distance_km > 0.0:
		_career_stats["total_distance_km"] = (
			float(_career_stats.get("total_distance_km", 0.0)) + _pending_distance_km
		)
		_pending_distance_km = 0.0
	var payload := {
		"schema_version": PROGRESS_SCHEMA_VERSION,
		"unlocked_race_stage_count": unlocked_race_stage_count,
		"career": _career_stats,
		"stages": _stage_progress,
	}
	var json_txt := JSON.stringify(payload, "\t")
	var f := FileAccess.open(progress_path, FileAccess.WRITE)
	if f != null:
		f.store_string(json_txt)
		f.close()
	else:
		push_warning("GameState: failed to save progress to %s" % progress_path)
	if OS.has_feature("web") and progress_path == PROGRESS_PATH:
		_web_storage_set(WEB_STORAGE_PROGRESS_KEY, json_txt)


func reload_user_data() -> void:
	_reset_settings_to_defaults()
	_reset_progress_state_to_defaults()
	_load_user_settings()
	_sync_web_tilt()
	_load_user_progress()
	if not _garage_cars.is_empty() and not has_garage_car(selected_car_id):
		selected_car_id = str(_garage_cars[0]["id"])
	_clamp_selected_race_stage()
	apply_audio_settings()
	apply_frame_rate_settings()
	if _fps_layer != null:
		_fps_layer.visible = show_fps_overlay
	apply_graphics_settings_to_viewport(get_viewport(), _active_is_showroom)
	audio_settings_changed.emit()
	time_of_day_changed.emit(time_of_day)
	graphics_quality_changed.emit(graphics_quality)
	target_fps_changed.emit(target_fps)
	mobile_controls_changed.emit()
	progress_changed.emit()


func save_all_user_data() -> void:
	_save_user_settings()
	_save_user_progress()


func reset_progress() -> void:
	_reset_progress_state_to_defaults()
	_clamp_selected_race_stage()
	_save_user_progress()
	progress_changed.emit()


func format_race_time(sec: float) -> String:
	var clamped := maxf(sec, 0.0)
	var mins := int(clamped / 60.0)
	var rem := fmod(clamped, 60.0)
	return "%02d:%04.1f" % [mins, rem]


func get_stage_progress(stage_id: String) -> Dictionary:
	if _stage_progress.has(stage_id):
		return _normalize_stage_record(_stage_progress[stage_id] as Dictionary)
	return _normalize_stage_record({})


func get_stage_progress_by_index(idx: int) -> Dictionary:
	if idx < 0 or idx >= RACE_STAGES.size():
		return _normalize_stage_record({})
	return get_stage_progress(str(RACE_STAGES[idx].get("id", "")))


func is_stage_cleared(stage_id: String) -> bool:
	return bool(get_stage_progress(stage_id).get("cleared", false))


func get_cleared_stage_count() -> int:
	var count := 0
	for st in RACE_STAGES:
		if is_stage_cleared(str(st.get("id", ""))):
			count += 1
	return count


func get_career_stats() -> Dictionary:
	var stats := _career_stats.duplicate(true)
	stats["total_distance_km"] = (
		float(stats.get("total_distance_km", 0.0)) + _pending_distance_km
	)
	stats["cleared_stages"] = get_cleared_stage_count()
	stats["total_stages"] = RACE_STAGES.size()
	return stats


func add_driven_distance_km(km: float) -> void:
	if km <= 0.0:
		return
	_pending_distance_km += km
	if _pending_distance_km >= 0.5:
		flush_driven_distance()


func flush_driven_distance() -> void:
	if _pending_distance_km <= 0.0:
		return
	_save_user_progress()
	progress_changed.emit()


func record_race_result(
	stage_idx: int,
	rank: int,
	elapsed_sec: float,
	passed: bool,
	timed_out: bool,
	distance_km: float,
	car_id: String
) -> Dictionary:
	var clamped_idx := clampi(stage_idx, 0, maxi(RACE_STAGES.size() - 1, 0))
	var stage_id := (
		str(RACE_STAGES[clamped_idx].get("id", "stage_01"))
		if not RACE_STAGES.is_empty()
		else "stage_01"
	)
	var rec := get_stage_progress(stage_id)
	var was_cleared := bool(rec["cleared"])
	var prev_best_rank := int(rec["best_rank"])
	var prev_best_time := float(rec["best_time_sec"])

	rec["plays"] = int(rec["plays"]) + 1
	rec["last_played_unix"] = int(Time.get_unix_time_from_system())

	var first_clear := passed and not was_cleared
	if passed:
		rec["cleared"] = true
		rec["clears"] = int(rec["clears"]) + 1

	var is_new_best_rank := false
	var is_new_best_time := false
	if not timed_out:
		if rank == 1:
			rec["wins"] = int(rec["wins"]) + 1
		if rank > 0 and (prev_best_rank <= 0 or rank < prev_best_rank):
			rec["best_rank"] = rank
			is_new_best_rank = true
		if elapsed_sec > 0.0 and (prev_best_time <= 0.0 or elapsed_sec < prev_best_time):
			rec["best_time_sec"] = snappedf(elapsed_sec, 0.01)
			rec["best_car_id"] = car_id
			is_new_best_time = true

	_stage_progress[stage_id] = rec

	_career_stats["total_races"] = int(_career_stats.get("total_races", 0)) + 1
	if not timed_out and rank == 1:
		_career_stats["total_wins"] = int(_career_stats.get("total_wins", 0)) + 1
	if passed:
		_career_stats["total_clears"] = int(_career_stats.get("total_clears", 0)) + 1
	_career_stats["total_distance_km"] = (
		float(_career_stats.get("total_distance_km", 0.0)) + maxf(distance_km, 0.0)
	)
	_career_stats["last_played_stage_id"] = stage_id
	_career_stats["last_played_car_id"] = car_id

	var unlocked_next_stage := false
	if passed and clamped_idx + 2 > unlocked_race_stage_count:
		var next_count := mini(clamped_idx + 2, RACE_STAGES.size())
		if next_count > unlocked_race_stage_count:
			unlocked_race_stage_count = next_count
			unlocked_next_stage = true

	_save_user_progress()
	progress_changed.emit()

	return {
		"stage_id": stage_id,
		"first_clear": first_clear,
		"is_new_best_rank": is_new_best_rank,
		"is_new_best_time": is_new_best_time,
		"unlocked_next_stage": unlocked_next_stage,
		"best_rank": int(rec["best_rank"]),
		"best_time_sec": float(rec["best_time_sec"]),
		"cleared": bool(rec["cleared"]),
		"cleared_count": get_cleared_stage_count(),
		"total_stages": RACE_STAGES.size(),
	}


func _get_default_target_fps() -> int:
	if is_mobile_platform():
		return 60
	return TARGET_FPS_UNLIMITED


func _normalize_target_fps(fps: int) -> int:
	if fps in TARGET_FPS_OPTIONS:
		return fps
	return _get_default_target_fps()


func get_target_fps_label(fps: int = -1) -> String:
	var norm := target_fps if fps < 0 else _normalize_target_fps(fps)
	if norm <= 0:
		return "不限"
	return "%d FPS" % norm


func get_target_fps_summary(fps: int = -1) -> String:
	var norm := target_fps if fps < 0 else _normalize_target_fps(fps)
	match norm:
		30:
			return "省电控温 · 30 帧上限"
		60:
			return "标准流畅 · 60 帧上限"
		90:
			return "高刷顺滑 · 90 帧上限"
		120:
			return "极致丝滑 · 120 帧上限"
		_:
			return "不限帧率 · 释放全部性能"


func apply_frame_rate_settings() -> void:
	Engine.max_fps = maxi(target_fps, 0)
	if is_mobile_platform() and DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)


func set_target_fps(fps: int) -> void:
	var norm := _normalize_target_fps(fps)
	if target_fps == norm:
		apply_frame_rate_settings()
		return
	target_fps = norm
	apply_frame_rate_settings()
	_save_user_settings()
	target_fps_changed.emit(target_fps)
	mobile_controls_changed.emit()


func cycle_target_fps() -> int:
	var idx := TARGET_FPS_OPTIONS.find(target_fps)
	var next_fps := TARGET_FPS_OPTIONS[(idx + 1) % TARGET_FPS_OPTIONS.size()]
	set_target_fps(next_fps)
	return target_fps


func _get_default_graphics_quality() -> String:
	if is_mobile_platform() or OS.has_feature("web"):
		return GRAPHICS_QUALITY_MEDIUM
	return GRAPHICS_QUALITY_HIGH


func _normalize_graphics_quality(q: String) -> String:
	if q in GRAPHICS_QUALITY_ORDER:
		return q
	return _get_default_graphics_quality()


func get_graphics_quality_label(q: String = "") -> String:
	var norm := graphics_quality if q.is_empty() else _normalize_graphics_quality(q)
	match norm:
		GRAPHICS_QUALITY_LOW:
			return "流畅"
		GRAPHICS_QUALITY_HIGH:
			return "高清"
		_:
			return "均衡"


func get_graphics_quality_summary(q: String = "") -> String:
	var norm := graphics_quality if q.is_empty() else _normalize_graphics_quality(q)
	if is_mobile_platform():
		match norm:
			GRAPHICS_QUALITY_LOW:
				return "性能优先 · 720p + FXAA 抗锯齿"
			GRAPHICS_QUALITY_HIGH:
				return "超清细节 · 原生高分 + 4x MSAA"
			_:
				return "推荐清晰 · 960p + 2x MSAA + FXAA"
	match norm:
		GRAPHICS_QUALITY_LOW:
			return "性能优先 · 80% 分辨率 + FXAA"
		GRAPHICS_QUALITY_HIGH:
			return "满血画质 · 100% 原生 + 4x MSAA"
		_:
			return "清晰流畅 · 90% + 2x MSAA + FXAA"


func set_graphics_quality(q: String) -> void:
	var norm := _normalize_graphics_quality(q)
	if graphics_quality == norm:
		return
	graphics_quality = norm
	_save_user_settings()
	apply_graphics_settings_to_viewport(get_viewport(), _active_is_showroom)
	graphics_quality_changed.emit(graphics_quality)
	mobile_controls_changed.emit()


func cycle_graphics_quality() -> String:
	var idx := GRAPHICS_QUALITY_ORDER.find(graphics_quality)
	var next_q := GRAPHICS_QUALITY_ORDER[(idx + 1) % GRAPHICS_QUALITY_ORDER.size()]
	set_graphics_quality(next_q)
	return graphics_quality


func get_scatter_quality(q: String = "") -> String:
	var norm := graphics_quality if q.is_empty() else _normalize_graphics_quality(q)
	if norm == GRAPHICS_QUALITY_LOW:
		return "low"
	if is_mobile_platform():
		# Keep Balanced fast on mobile while granting medium foliage/tree shadows on High.
		return "medium" if norm == GRAPHICS_QUALITY_HIGH else "low"
	return "medium"


func _get_viewport_physical_size(vp: Viewport) -> Vector2i:
	if vp == get_viewport():
		var win_sz := DisplayServer.window_get_size()
		if win_sz.x > 64 and win_sz.y > 64:
			return win_sz
	if vp is SubViewport:
		var sv_sz := (vp as SubViewport).size
		if sv_sz.x > 0 and sv_sz.y > 0:
			return sv_sz
	var rect_sz := Vector2i(vp.get_visible_rect().size)
	if rect_sz.x > 0 and rect_sz.y > 0:
		return rect_sz
	return Vector2i(1360, 760)


func _compute_mobile_3d_scale(short_edge: int, target_short_edge: float, min_s: float, max_s: float) -> float:
	if short_edge <= 0:
		return max_s
	if float(short_edge) <= target_short_edge:
		return max_s
	return clampf(target_short_edge / float(short_edge), min_s, max_s)


func get_graphics_profile(is_showroom: bool = false, q: String = "") -> Dictionary:
	var norm := graphics_quality if q.is_empty() else _normalize_graphics_quality(q)
	var is_mobile := is_mobile_platform()
	var is_web := OS.has_feature("web")

	if is_mobile:
		match norm:
			GRAPHICS_QUALITY_LOW:
				return {
					"quality": norm,
					"target_short_edge": 900.0 if is_showroom else 720.0,
					"min_scale": 0.78 if is_showroom else 0.62,
					"max_scale": 0.92 if is_showroom else 0.80,
					"msaa_3d": Viewport.MSAA_2X if is_showroom else Viewport.MSAA_DISABLED,
					"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
					"anisotropy": Viewport.ANISOTROPY_4X,
					"debanding": false,
					"shadow_size": 1024,
					"soft_shadow_quality": RenderingServer.SHADOW_QUALITY_SOFT_LOW,
					"shadow_mode": DirectionalLight3D.SHADOW_ORTHOGONAL,
					"shadow_max_distance": 65.0,
					"camera_far": 820.0,
					"showroom_glow": false,
				}
			GRAPHICS_QUALITY_HIGH:
				return {
					"quality": norm,
					"target_short_edge": 1440.0 if is_showroom else 1220.0,
					"min_scale": 0.95 if is_showroom else 0.90,
					"max_scale": 1.0,
					"msaa_3d": Viewport.MSAA_4X,
					"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
					"anisotropy": Viewport.ANISOTROPY_16X,
					"debanding": true,
					"shadow_size": 2048,
					"soft_shadow_quality": RenderingServer.SHADOW_QUALITY_SOFT_HIGH,
					"shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
					"shadow_max_distance": 145.0,
					"camera_far": 1350.0,
					"showroom_glow": true,
				}
			_:
				# Balanced (Mobile default): crisp anti-aliased visuals without hurting 60 FPS target.
				return {
					"quality": norm,
					"target_short_edge": 1080.0 if is_showroom else 960.0,
					"min_scale": 0.90 if is_showroom else 0.80,
					"max_scale": 1.0 if is_showroom else 0.95,
					"msaa_3d": Viewport.MSAA_4X if is_showroom else Viewport.MSAA_2X,
					"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
					"anisotropy": Viewport.ANISOTROPY_8X,
					"debanding": true,
					"shadow_size": 2048,
					"soft_shadow_quality": RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM,
					"shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
					"shadow_max_distance": 105.0,
					"camera_far": 1050.0,
					"showroom_glow": true,
				}

	# Desktop & Desktop Web presets
	match norm:
		GRAPHICS_QUALITY_LOW:
			return {
				"quality": norm,
				"fixed_scale": 0.90 if is_showroom else 0.80,
				"msaa_3d": Viewport.MSAA_2X if is_showroom else Viewport.MSAA_DISABLED,
				"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
				"anisotropy": Viewport.ANISOTROPY_4X,
				"debanding": false,
				"shadow_size": 1024,
				"soft_shadow_quality": RenderingServer.SHADOW_QUALITY_SOFT_LOW,
				"shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
				"shadow_max_distance": 100.0,
				"camera_far": 1150.0,
				"showroom_glow": false,
			}
		GRAPHICS_QUALITY_MEDIUM:
			return {
				"quality": norm,
				"fixed_scale": 1.0 if is_showroom else 0.90,
				"msaa_3d": Viewport.MSAA_4X if is_showroom else Viewport.MSAA_2X,
				"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
				"anisotropy": Viewport.ANISOTROPY_8X,
				"debanding": true,
				"shadow_size": 2048,
				"soft_shadow_quality": RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM,
				"shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
				"shadow_max_distance": 130.0,
				"camera_far": 1350.0,
				"showroom_glow": true,
			}
		_:
			return {
				"quality": norm,
				"fixed_scale": 1.0,
				"msaa_3d": Viewport.MSAA_2X if is_web and not is_showroom else Viewport.MSAA_4X,
				"screen_space_aa": Viewport.SCREEN_SPACE_AA_FXAA,
				"anisotropy": Viewport.ANISOTROPY_16X,
				"debanding": true,
				"shadow_size": 2048 if is_web else 4096,
				"soft_shadow_quality": RenderingServer.SHADOW_QUALITY_SOFT_HIGH,
				"shadow_mode": DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
				"shadow_max_distance": 150.0,
				"camera_far": 1450.0,
				"showroom_glow": true,
			}


func apply_graphics_settings_to_viewport(vp: Viewport = null, is_showroom: bool = false) -> void:
	var target_vp := vp if vp != null else get_viewport()
	if target_vp == null:
		return
	if target_vp == get_viewport():
		_active_is_showroom = is_showroom

	var prof := get_graphics_profile(is_showroom)
	var scale_3d := 1.0
	if prof.has("fixed_scale"):
		scale_3d = float(prof["fixed_scale"])
	else:
		var phys_sz := _get_viewport_physical_size(target_vp)
		var short_edge := mini(phys_sz.x, phys_sz.y)
		scale_3d = _compute_mobile_3d_scale(
			short_edge,
			float(prof["target_short_edge"]),
			float(prof["min_scale"]),
			float(prof["max_scale"])
		)

	target_vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	target_vp.scaling_3d_scale = scale_3d
	target_vp.msaa_3d = int(prof["msaa_3d"]) as Viewport.MSAA
	target_vp.screen_space_aa = (
		Viewport.SCREEN_SPACE_AA_DISABLED
		if OS.has_feature("web")
		else (int(prof["screen_space_aa"]) as Viewport.ScreenSpaceAA)
	)
	target_vp.anisotropic_filtering_level = int(prof["anisotropy"]) as Viewport.AnisotropicFiltering
	target_vp.use_debanding = bool(prof["debanding"])

	RenderingServer.directional_shadow_atlas_set_size(int(prof["shadow_size"]), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(
		int(prof["soft_shadow_quality"]) as RenderingServer.ShadowQuality
	)


func _on_root_viewport_resized() -> void:
	apply_graphics_settings_to_viewport(get_viewport(), _active_is_showroom)


## Backwards-compatible wrapper for legacy callers.
func apply_mobile_viewport_scale(vp: Viewport) -> void:
	apply_graphics_settings_to_viewport(vp, _active_is_showroom)


func _load_handling_data() -> void:
	if FileAccess.file_exists(NFS17_HANDLING_JSON_PATH):
		var n17_text := FileAccess.get_file_as_string(NFS17_HANDLING_JSON_PATH)
		var n17_parsed: Variant = JSON.parse_string(n17_text)
		if n17_parsed is Dictionary:
			_nfs17_data = n17_parsed as Dictionary
	else:
		push_warning("GameState: missing %s" % NFS17_HANDLING_JSON_PATH)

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


func get_nfs17_car_spec(car_id: String) -> Dictionary:
	var cars_map: Dictionary = _nfs17_data.get("cars", {})
	if cars_map.has(car_id):
		return cars_map[car_id] as Dictionary
	if cars_map.has(DEFAULT_CAR_ID):
		return cars_map[DEFAULT_CAR_ID] as Dictionary
	return {}


func get_nfs17_tweaks() -> Dictionary:
	return _nfs17_data.get("tweaks", {}) as Dictionary


func get_nfs17_camera_spec() -> Dictionary:
	return _nfs17_data.get("chase_camera", {}) as Dictionary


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
			if not dir.current_is_dir():
				var clean := fname
				if clean.ends_with(".remap"):
					clean = clean.trim_suffix(".remap")
				elif clean.ends_with(".import"):
					clean = clean.trim_suffix(".import")
				if clean.to_lower().ends_with(".glb"):
					var id := clean.get_basename()
					var path := MODELS_DIR.path_join(clean)
					if not found.has(id) and ResourceLoader.exists(path):
						found[id] = path
			fname = dir.get_next()
		dir.list_dir_end()
	for id in CAR_ORDER:
		if not found.has(id):
			var path := MODELS_DIR.path_join("%s.glb" % id)
			if ResourceLoader.exists(path):
				found[id] = path

	for id in CAR_ORDER:
		if found.has(id):
			_cars.append(_make_car_entry(id, found[id]))
			found.erase(id)

	var extras := found.keys()
	extras.sort()
	for id in extras:
		_cars.append(_make_car_entry(str(id), found[id]))

	_garage_cars.clear()
	for id in GARAGE_CAR_IDS:
		for car in _cars:
			if str(car["id"]) == id:
				_garage_cars.append(car)
				break
	if _garage_cars.is_empty():
		_garage_cars.assign(_cars)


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


func get_garage_cars() -> Array[Dictionary]:
	return _garage_cars


func has_car(car_id: String) -> bool:
	for car in _cars:
		if str(car["id"]) == car_id:
			return true
	return false


func has_garage_car(car_id: String) -> bool:
	for car in _garage_cars:
		if str(car["id"]) == car_id:
			return true
	return false


func get_car_by_id(car_id: String) -> Dictionary:
	for car in _cars:
		if str(car["id"]) == car_id:
			return car
	if not _garage_cars.is_empty():
		return _garage_cars[0]
	if not _cars.is_empty():
		return _cars[0]
	return {}


func get_selected_car() -> Dictionary:
	return get_car_by_id(selected_car_id)


func get_selected_index() -> int:
	for i in range(_garage_cars.size()):
		if str(_garage_cars[i]["id"]) == selected_car_id:
			return i
	return 0


func select_car(car_id: String) -> void:
	if not has_garage_car(car_id):
		return
	if selected_car_id == car_id:
		return
	selected_car_id = car_id
	_save_user_settings()


func get_ai_car_ids(exclude_id: String, count: int, difficulty: int = 3) -> Array[String]:
	# Tiered opponent grid ordering (inspired by NFS17 event car pools):
	# Slot 0 starts P1 with highest AI skill; higher-difficulty stages drop slower cars and lead with S/A+ rivals.
	var preferred_order: Array[String]
	if difficulty >= 4:
		preferred_order = [
			"FERRARI_488_CHALLENGE_EVO",
			"AMG_GT_BLACK_SERIES",
			"911GT2",
			"BMWM3GTRE46",
			"911TURBO",
			"BMWM3GTR",
			"997S",
		]
	elif difficulty == 3:
		preferred_order = [
			"AMG_GT_BLACK_SERIES",
			"FERRARI_488_CHALLENGE_EVO",
			"911GT2",
			"911TURBO",
			"BMWM3GTRE46",
			"BMWM3GTR",
			"997S",
		]
	else:
		preferred_order = [
			"AMG_GT_BLACK_SERIES",
			"BMWM3GTRE46",
			"911TURBO",
			"911GT2",
			"BMWM3GTR",
			"FERRARI_488_CHALLENGE_EVO",
			"997S",
		]

	var available: Dictionary = {}
	for car in _cars:
		available[str(car["id"])] = true

	var pool: Array[String] = []
	for cid in preferred_order:
		if cid != exclude_id and available.has(cid):
			pool.append(cid)
	for car in _cars:
		var cid := str(car["id"])
		if cid != exclude_id and not pool.has(cid):
			pool.append(cid)
	if pool.is_empty() and not _cars.is_empty():
		pool.append(str(_cars[0]["id"]))
	var result: Array[String] = []
	if pool.is_empty():
		return result
	for i in range(count):
		result.append(pool[i % pool.size()])
	return result


func get_race_stages() -> Array[Dictionary]:
	return RACE_STAGES


func is_race_stage_unlocked(idx: int) -> bool:
	return idx >= 0 and idx < unlocked_race_stage_count


func select_race_stage(idx: int) -> void:
	var clamped := clampi(idx, 0, maxi(RACE_STAGES.size() - 1, 0))
	if selected_race_stage_index == clamped:
		return
	selected_race_stage_index = clamped
	_save_user_settings()


func get_selected_race_stage() -> Dictionary:
	if RACE_STAGES.is_empty():
		return {}
	var idx := clampi(selected_race_stage_index, 0, RACE_STAGES.size() - 1)
	return RACE_STAGES[idx]


func is_stage_time_trial(stage: Dictionary) -> bool:
	if stage.is_empty():
		return false
	return (
		str(stage.get("race_mode", RACE_MODE_SPRINT)) == RACE_MODE_TIME_TRIAL
		or bool(stage.get("is_time_trial", false))
	)


func get_stage_time_limit(stage: Dictionary, default_seconds: float = 180.0) -> float:
	var limit := float(stage.get("time_limit_sec", 0.0))
	return limit if limit > 0.0 else default_seconds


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
	CarPaintEnhancer.enhance_car(outer, car_id, false)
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


func is_car_cached(car_id: String) -> bool:
	var car := get_car_by_id(car_id)
	var path := str(car.get("path", ""))
	return not path.is_empty() and _scene_cache.has(path)


func get_car_path(car_id: String) -> String:
	var car := get_car_by_id(car_id)
	return str(car.get("path", ""))


func get_cached_resource(path: String) -> Resource:
	if _resource_cache.has(path):
		return _resource_cache[path] as Resource
	if _scene_cache.has(path):
		return _scene_cache[path] as Resource
	return null


func preload_resource_async(
	path: String,
	type_hint: String = "",
	on_progress: Callable = Callable()
) -> Resource:
	if path.is_empty():
		return null
	var existing := get_cached_resource(path)
	if existing != null:
		if on_progress.is_valid():
			on_progress.call(1.0)
		return existing
	if not ResourceLoader.exists(path):
		if on_progress.is_valid():
			on_progress.call(1.0)
		return null

	var use_sub_threads := not OS.has_feature("web")
	var progress_arr: Array = []
	var status := ResourceLoader.load_threaded_get_status(path, progress_arr)
	if status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		var err := ResourceLoader.load_threaded_request(path, type_hint, use_sub_threads)
		if err != OK:
			var sync_res := load(path)
			if sync_res != null:
				_resource_cache[path] = sync_res
				if sync_res is PackedScene:
					_scene_cache[path] = sync_res
			if on_progress.is_valid():
				on_progress.call(1.0)
			return sync_res

	while true:
		var cached := get_cached_resource(path)
		if cached != null:
			if on_progress.is_valid():
				on_progress.call(1.0)
			return cached
		progress_arr.clear()
		status = ResourceLoader.load_threaded_get_status(path, progress_arr)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			var loaded_res := ResourceLoader.load_threaded_get(path)
			if loaded_res != null:
				_resource_cache[path] = loaded_res
				if loaded_res is PackedScene:
					_scene_cache[path] = loaded_res
			if on_progress.is_valid():
				on_progress.call(1.0)
			return loaded_res
		elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			var fallback := load(path)
			if fallback != null:
				_resource_cache[path] = fallback
				if fallback is PackedScene:
					_scene_cache[path] = fallback
			if on_progress.is_valid():
				on_progress.call(1.0)
			return fallback
		else:
			if on_progress.is_valid():
				var pct := float(progress_arr[0]) if not progress_arr.is_empty() else 0.0
				on_progress.call(clampf(pct, 0.0, 0.99))
		await get_tree().process_frame
	return null


## Asynchronously loads a car's GLB PackedScene via ResourceLoader threaded API
## and caches it in _scene_cache so subsequent instantiate_car_visual() calls are instant.
func preload_car_async(
	car_id: String,
	on_progress: Callable = Callable(),
	should_abort: Callable = Callable()
) -> bool:
	var path := get_car_path(car_id)
	if path.is_empty():
		return false
	if _scene_cache.has(path):
		if on_progress.is_valid():
			on_progress.call(1.0)
		return true

	var use_sub_threads := not OS.has_feature("web")
	var progress_arr: Array = []
	var status := ResourceLoader.load_threaded_get_status(path, progress_arr)
	if status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		var err := ResourceLoader.load_threaded_request(path, "PackedScene", use_sub_threads)
		if err != OK:
			push_warning("GameState: threaded request failed (%d) for %s, falling back to load()" % [err, path])
			var sync_packed := load(path) as PackedScene
			if sync_packed != null:
				_scene_cache[path] = sync_packed
				if on_progress.is_valid():
					on_progress.call(1.0)
				return true
			return false

	while true:
		if should_abort.is_valid() and bool(should_abort.call()):
			return false
		if _scene_cache.has(path):
			if on_progress.is_valid():
				on_progress.call(1.0)
			return true
		progress_arr.clear()
		status = ResourceLoader.load_threaded_get_status(path, progress_arr)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			var loaded_res := ResourceLoader.load_threaded_get(path) as PackedScene
			if loaded_res != null:
				_scene_cache[path] = loaded_res
				if on_progress.is_valid():
					on_progress.call(1.0)
				return true
			return false
		elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			push_warning("GameState: threaded load failed (%d) for %s, falling back to load()" % [status, path])
			var fallback := load(path) as PackedScene
			if fallback != null:
				_scene_cache[path] = fallback
				if on_progress.is_valid():
					on_progress.call(1.0)
				return true
			return false
		else:
			if on_progress.is_valid():
				var pct := float(progress_arr[0]) if not progress_arr.is_empty() else 0.0
				on_progress.call(clampf(pct, 0.0, 0.99))
		await get_tree().process_frame
	return false


func preload_cars_async(
	car_ids: Array[String],
	on_progress: Callable = Callable()
) -> void:
	var total := maxi(car_ids.size(), 1)
	for i in range(car_ids.size()):
		var cid := car_ids[i]
		var meta := get_car_by_id(cid)
		var short_name := str(meta.get("short_name", cid))
		var base := float(i) / float(total)
		var span := 1.0 / float(total)
		if on_progress.is_valid():
			on_progress.call(base, i, total, short_name)
		await preload_car_async(
			cid,
			func(p: float) -> void:
				if on_progress.is_valid():
					on_progress.call(base + p * span, i, total, short_name)
		)
	if on_progress.is_valid():
		on_progress.call(1.0, car_ids.size(), car_ids.size(), "")


func consume_pending_home_mode() -> String:
	var mode := _pending_home_mode
	_pending_home_mode = ""
	return mode


func consume_pending_home_entrance() -> bool:
	var pending := _pending_home_entrance
	_pending_home_entrance = false
	return pending


func is_transition_in_progress() -> bool:
	return _transition_in_progress


func go_home() -> void:
	_pending_home_mode = ""
	var cur := get_tree().current_scene
	if cur != null and cur.has_method("return_to_lobby"):
		cur.call("return_to_lobby")
		return
	_pending_home_entrance = true
	var car_name := get_car_display_name()
	var time_text := "%s %s" % [
		XiamenTimeOfDay.format_clock(get_active_time_hours()),
		get_time_mode_label(),
	]
	_navigate_cinema_scene(
		SCENE_HOME,
		{
			"layout": "center",
			"tag": "RETURN TO LOBBY · 返回主展厅",
			"title": "返回鹭岛大厅",
			"meta": ["鹭岛 3D 展厅", car_name, time_text],
			"meta_highlight_idx": 1,
			"milestones": ["01 离开当前画面", "02 3D 展厅场景", "03 座驾就位", "04 大厅就绪"],
			"milestone_thresholds": PackedFloat32Array([0.0, 0.30, 0.64, 0.86]),
			"tip": "在大厅拖动屏幕，可 360° 查看座驾" if is_mobile_platform() else "提示：在大厅可拖拽 360° 审车 · 按 G 进入车库 · 按 F 自由巡航",
			"initial_progress": 0.04,
			"status": "正在准备返回主展厅…",
			"ready_status": "展厅就绪 · 欢迎回到大厅",
			"intro_settle_sec": 0.24,
		},
		false,
		true
	)


func go_garage() -> void:
	var cur := get_tree().current_scene
	if cur != null and cur.has_method("open_garage"):
		cur.call("open_garage")
		return
	_pending_home_mode = "garage"
	_pending_home_entrance = true
	var car_name := get_car_display_name()
	_navigate_cinema_scene(
		SCENE_HOME,
		{
			"layout": "center",
			"tag": "MY GARAGE · 车辆整备",
			"title": "进入专属车库",
			"meta": ["专属展车工位", car_name, "共 %d 辆已解锁座驾" % maxi(_garage_cars.size(), 1)],
			"meta_highlight_idx": 1,
			"milestones": ["01 离开赛道", "02 3D 展厅场景", "03 座驾整备", "04 车库就绪"],
			"milestone_thresholds": PackedFloat32Array([0.0, 0.30, 0.64, 0.86]),
			"tip": "点选下方卡片切换车辆，拖动屏幕查看座驾" if is_mobile_platform() else "提示：点击下方卡片或按左右方向键切换车辆 · 拖拽可 360° 自由审车",
			"initial_progress": 0.04,
			"status": "正在准备进入车库…",
			"ready_status": "车库就绪 · 准备审车整备",
			"intro_settle_sec": 0.24,
		},
		false,
		true
	)


func go_race_select() -> void:
	var cur := get_tree().current_scene
	if cur != null and cur.has_method("open_race_select"):
		cur.call("open_race_select")
		return
	var car_name := get_car_display_name()
	var cleared := get_cleared_stage_count()
	var total := maxi(RACE_STAGES.size(), 1)
	_navigate_cinema_scene(
		SCENE_RACE_SELECT,
		{
			"layout": "center",
			"tag": "STAGE SELECT · 赛事选关",
			"title": "鹭岛山海赛事",
			"meta": ["厦门全岛 8 条实景赛道", "已通关 %d/%d 关" % [cleared, total], car_name],
			"meta_highlight_idx": 2,
			"milestones": ["01 结算归档", "02 赛事画廊", "03 关卡预览", "04 选关就绪"],
			"milestone_thresholds": PackedFloat32Array([0.0, 0.32, 0.68, 0.90]),
			"tip": "左右滑动浏览关卡，选好后点击「进入比赛」" if is_mobile_platform() else "提示：按左右方向键切换关卡 · 点击「进入比赛」即刻出发",
			"initial_progress": 0.04,
			"status": "正在准备赛事画廊…",
			"ready_status": "赛历就绪 · 请选择赛事关卡",
			"intro_settle_sec": 0.24,
		},
		false,
		false
	)


func go_race(transition_host: Control = null) -> void:
	var st := get_selected_race_stage()
	var is_tt := is_stage_time_trial(st)
	current_race_mode = RACE_MODE_TIME_TRIAL if is_tt else RACE_MODE_SPRINT
	var title := (
		"%s · %s" % [str(st.get("index_str", "01")), str(st.get("hero_title", "鹭岛山海赛"))]
		if not st.is_empty()
		else ("厦门环岛计时赛" if is_tt else "厦门山海冲刺赛")
	)
	var tip := (
		"提示：在倒计时结束前冲过终点 · 行驶充氮，漂移和腾空落地可额外补氮"
		if is_tt
		else "提示：行驶充氮，漂移和腾空落地可额外补氮 · 按 Shift 释放氮气 · 按 C 切换视角"
	)
	if is_mobile_platform() and not is_tt:
		tip = "行驶充氮，漂移和腾空落地可额外补氮，点击氮气按钮或向上滑动释放"
	if transition_host != null:
		_navigate_async(
			SCENE_RACE,
			title,
			tip,
			true,
			transition_host
		)
		return
	var stage_bg: Texture2D = null
	var bg_path := str(st.get("bg_texture", ""))
	if not bg_path.is_empty() and ResourceLoader.exists(bg_path):
		stage_bg = load(bg_path) as Texture2D
	_navigate_cinema_scene(
		SCENE_RACE,
		{
			"layout": "center",
			"tag": "RACE EVENT · 赛事加载",
			"title": title,
			"meta": [str(st.get("location", "厦门环岛赛道")), get_car_display_name()],
			"meta_highlight_idx": 1,
			"milestones": ["01 赛场场景", "02 赛道地标", "03 参赛车阵", "04 引擎发车"],
			"milestone_thresholds": PackedFloat32Array([0.0, 0.42, 0.74, 0.88]),
			"tip": tip,
			"initial_progress": 0.04,
			"status": "正在异步加载赛场场景…",
			"ready_status": "赛场就绪 · 即将进入发车格",
			"intro_settle_sec": 0.22,
			"preset_backdrop": stage_bg,
		},
		true,
		false
	)


func go_time_trial() -> void:
	current_race_mode = RACE_MODE_TIME_TRIAL
	go_race(null)


func go_free_roam(showroom_stage: Node = null) -> void:
	var tip := "提示：按 M 打开全岛地图并分段传送 · 按 N 切换时段 · 按 C 切换视角"
	if is_mobile_platform():
		tip = "点击暂停打开全岛地图，选择路段或白色地标传送"
	if showroom_stage != null and is_instance_valid(showroom_stage):
		_navigate_free_roam_from_showroom(showroom_stage, tip)
		return
	_navigate_cinema_scene(
		SCENE_FREE_ROAM,
		{
			"layout": "center",
			"tag": "FREE ROAM · 自由探索",
			"title": "厦门岛自由模式",
			"meta": ["演武大桥起点", get_car_display_name(), get_time_mode_label()],
			"meta_highlight_idx": 1,
			"milestones": ["01 场景准备", "02 环岛赛道", "03 厦门岛地标", "04 座驾音效"],
			"milestone_thresholds": PackedFloat32Array([0.0, 0.42, 0.62, 0.85]),
			"tip": tip,
			"initial_progress": 0.04,
			"status": "正在异步加载场景资源…",
			"ready_status": "演武大桥就绪 · 即将自由出发",
			"intro_settle_sec": 0.22,
		},
		true,
		false
	)


func _capture_viewport_snapshot() -> Texture2D:
	var captured_tex: Texture2D = null
	set_fps_overlay_temporarily_hidden(true)
	await get_tree().process_frame
	# Race frame_post_draw against a short process_frame cap so occluded/backgrounded
	# windows (macOS Metal / Web tab switch) can never deadlock scene navigation.
	var drew := [false]
	var on_draw := func() -> void: drew[0] = true
	RenderingServer.frame_post_draw.connect(on_draw, CONNECT_ONE_SHOT)
	for _i in range(4):
		if drew[0]:
			break
		await get_tree().process_frame
	if RenderingServer.frame_post_draw.is_connected(on_draw):
		RenderingServer.frame_post_draw.disconnect(on_draw)
	var root_vp := get_tree().root
	if root_vp != null and root_vp.get_texture() != null:
		var img := root_vp.get_texture().get_image()
		if img != null and not img.is_empty():
			captured_tex = ImageTexture.create_from_image(img)
	set_fps_overlay_temporarily_hidden(false)
	return captured_tex


func _navigate_cinema_scene(
	scene_path: String,
	config: Dictionary,
	keep_overlay_open: bool,
	warmup_home_arrival: bool = false
) -> void:
	if _transition_in_progress:
		return
	_transition_in_progress = true

	# Capture a crisp static snapshot of the outgoing scene BEFORE unpausing or starting loads.
	var captured_tex: Texture2D = null
	var instant_backdrop := true
	var preset_bg: Variant = config.get("preset_backdrop", null)
	if preset_bg is Texture2D:
		captured_tex = preset_bg as Texture2D
		instant_backdrop = false
	else:
		var cur_scene := get_tree().current_scene
		if cur_scene != null and is_instance_valid(cur_scene) and cur_scene.has_method("get_transition_backdrop_texture"):
			var scene_tex: Variant = cur_scene.call("get_transition_backdrop_texture")
			if scene_tex is Texture2D:
				captured_tex = scene_tex as Texture2D
		if captured_tex == null:
			captured_tex = await _capture_viewport_snapshot()

	LoadingOverlay.begin_scene_transition(config)
	LoadingOverlay.commit_scene_backdrop(captured_tex, instant_backdrop and captured_tex != null)

	# Finish lightweight 2D header & 36-seg bar glide-in at full uncontested FPS before loading begins.
	while not LoadingOverlay.is_scene_intro_settled():
		await get_tree().process_frame

	get_tree().paused = false

	var load_end := 0.38 if keep_overlay_open else (0.62 if warmup_home_arrival else 0.86)
	LoadingOverlay.set_progress(0.08, "正在异步加载场景资源…")
	var packed := await _load_scene_threaded(scene_path, 0.08, load_end)
	if packed == null:
		push_error("GameState: failed to load scene %s" % scene_path)
		_pending_home_entrance = false
		LoadingOverlay.hide_immediately()
		_transition_in_progress = false
		return

	if warmup_home_arrival:
		var car_id := selected_car_id
		var short_name := get_car_display_name()
		LoadingOverlay.set_progress(0.66, "正在校验座驾资源 · %s…" % short_name)
		await preload_car_async(
			car_id,
			func(p: float) -> void:
				LoadingOverlay.set_progress(lerpf(0.66, 0.82, p), "正在校验座驾资源 · %s…" % short_name)
		)
		LoadingOverlay.set_progress(0.86, "正在装配 3D 展厅并预热画面…")
		await get_tree().process_frame
	elif keep_overlay_open:
		LoadingOverlay.set_progress(0.40, "场景就绪，正在初始化赛道与资源…")
		await get_tree().process_frame
	else:
		LoadingOverlay.set_progress(0.90, "正在装配界面并预热首帧…")
		await get_tree().process_frame

	var err := get_tree().change_scene_to_packed(packed)
	if err != OK:
		push_error("GameState: change_scene_to_packed failed (%d) for %s" % [err, scene_path])
		_pending_home_entrance = false
		LoadingOverlay.hide_immediately()
		_transition_in_progress = false
		return

	await get_tree().process_frame
	if warmup_home_arrival:
		var home_scene := get_tree().current_scene
		var wait_frames := 0
		while (
			home_scene != null
			and is_instance_valid(home_scene)
			and home_scene.has_method("is_hero_car_ready")
			and not bool(home_scene.call("is_hero_car_ready"))
			and wait_frames < 120
		):
			await get_tree().process_frame
			wait_frames += 1

		# Render 3 GPU warmup frames behind the opaque overlay so showroom reflections & paint compile cleanly
		for f in range(3):
			LoadingOverlay.set_progress(0.90 + float(f + 1) * 0.03, "正在预热 3D 光影与材质…")
			await get_tree().process_frame

		if home_scene != null and is_instance_valid(home_scene) and home_scene.has_method("play_return_entrance"):
			LoadingOverlay.reveal_started.connect(
				func() -> void:
					if is_instance_valid(home_scene) and home_scene.has_method("play_return_entrance"):
						home_scene.call("play_return_entrance"),
				CONNECT_ONE_SHOT
			)
		_transition_in_progress = false
		LoadingOverlay.finish_and_hide(0.06)
		return

	if not keep_overlay_open:
		LoadingOverlay.set_progress(0.96, "正在进入画面…")
		await get_tree().process_frame
		await get_tree().process_frame
		_transition_in_progress = false
		LoadingOverlay.finish_and_hide(0.06)
		return

	_transition_in_progress = false


func _navigate_free_roam_from_showroom(showroom_stage: Node, tip: String) -> void:
	if _transition_in_progress:
		return
	_transition_in_progress = true
	get_tree().paused = false

	var car_name := get_car_display_name()
	var time_text := "%s %s" % [
		XiamenTimeOfDay.format_clock(get_active_time_hours()),
		get_time_mode_label(),
	]
	LoadingOverlay.begin_free_roam_launch(
		car_name, time_text, tip, 0.0, "准备出发…"
	)

	# Stage 1 (Zero background loading!): Dedicate 100% CPU/GPU to the smooth 3D camera sweep
	# to Rear-3/4 Launch + HUD slide-out so the angle switch runs at full uncontested FPS.
	var wait_elapsed := 0.0
	var prev_us := Time.get_ticks_usec()
	while wait_elapsed < 0.85:
		if (
			not is_instance_valid(showroom_stage)
			or not showroom_stage.has_method("is_free_roam_launch_settled")
			or (wait_elapsed >= 0.24 and bool(showroom_stage.call("is_free_roam_launch_settled")))
		):
			break
		await get_tree().process_frame
		var now_us := Time.get_ticks_usec()
		wait_elapsed += clampf(float(now_us - prev_us) / 1000000.0, 0.0, 0.05)
		prev_us = now_us

	# Stage 2: Lock the 3D showroom still at the Rear-3/4 pose, capture a clean 1-frame snapshot
	# (FPS overlay hidden for 1 frame), and let the static backdrop + top header + shared 36-seg bar
	# glide cleanly into place BEFORE any heavy scene or world loading starts.
	if is_instance_valid(showroom_stage):
		if showroom_stage.has_method("freeze_camera"):
			showroom_stage.call("freeze_camera")
		showroom_stage.set_process(false)

	var captured_tex := await _capture_viewport_snapshot()
	LoadingOverlay.commit_free_roam_backdrop(captured_tex)

	# Finish the lightweight 2D header & 36-seg bar glide-in at full FPS before loading begins.
	while not LoadingOverlay.is_free_roam_intro_settled():
		await get_tree().process_frame

	# Stage 3: Camera & backdrop are now 100% static — begin loading FreeRoam scene & Xiamen world.
	LoadingOverlay.set_progress(0.04, "正在异步加载场景资源…")
	var packed := await _load_scene_threaded(SCENE_FREE_ROAM, 0.06, 0.38)
	if packed == null:
		push_error("GameState: failed to load scene %s" % SCENE_FREE_ROAM)
		LoadingOverlay.hide_immediately()
		_transition_in_progress = false
		return

	LoadingOverlay.set_progress(0.40, "场景就绪，正在初始化赛道与资源…")
	await get_tree().process_frame

	var err := get_tree().change_scene_to_packed(packed)
	if err != OK:
		push_error("GameState: change_scene_to_packed failed (%d) for %s" % [err, SCENE_FREE_ROAM])
		LoadingOverlay.hide_immediately()
		_transition_in_progress = false
		return

	await get_tree().process_frame
	_transition_in_progress = false


func _navigate_async(
	scene_path: String,
	title: String,
	tip: String,
	keep_overlay_open: bool,
	transition_host: Control = null
) -> void:
	if _transition_in_progress:
		return
	_transition_in_progress = true
	get_tree().paused = false

	var host_was_current_scene := (
		transition_host != null
		and is_instance_valid(transition_host)
		and get_tree().current_scene == transition_host
	)
	var use_adopted_host := (
		transition_host != null
		and LoadingOverlay.adopt_race_select(
			transition_host, tip, 0.04, "正在异步加载场景资源…"
		)
	)
	if not use_adopted_host:
		LoadingOverlay.show_loading(title, "正在异步加载场景资源…", 0.06, tip)
	# Paint the first frame of the transition/loading UI before starting scene loading work.
	await get_tree().process_frame

	var target_max := 0.38 if keep_overlay_open else 0.90
	var packed := await _load_scene_threaded(scene_path, 0.08, target_max)
	if packed == null:
		push_error("GameState: failed to load scene %s" % scene_path)
		LoadingOverlay.hide_immediately()
		_transition_in_progress = false
		return

	# Let the smooth 0.42s in-place centering & slide-out animation finish before
	# triggering the synchronous scene swap so the glide never hitches on fast SSDs.
	if use_adopted_host:
		while (
			is_instance_valid(transition_host)
			and transition_host.has_method("is_loading_intro_settled")
			and not bool(transition_host.call("is_loading_intro_settled"))
		):
			await get_tree().process_frame

	if keep_overlay_open:
		LoadingOverlay.set_progress(0.40, "场景就绪，正在初始化赛道与资源…")
	else:
		LoadingOverlay.set_progress(0.95, "正在进入画面…")
	await get_tree().process_frame

	var cur_scene := get_tree().current_scene
	if use_adopted_host and (host_was_current_scene or cur_scene == null or cur_scene == transition_host):
		# Standalone RaceSelect was reparented into LoadingOverlay; mount new scene directly
		# without letting change_scene_to_packed() free our live transition host.
		var new_scene := packed.instantiate()
		if new_scene == null:
			push_error("GameState: failed to instantiate scene %s" % scene_path)
			LoadingOverlay.hide_immediately()
			_transition_in_progress = false
			return
		get_tree().root.add_child(new_scene)
		get_tree().current_scene = new_scene
	else:
		var err := get_tree().change_scene_to_packed(packed)
		if err != OK:
			push_error("GameState: change_scene_to_packed failed (%d) for %s" % [err, scene_path])
			LoadingOverlay.hide_immediately()
			_transition_in_progress = false
			return

	await get_tree().process_frame
	_transition_in_progress = false
	if not keep_overlay_open:
		LoadingOverlay.finish_and_hide(0.08)


func _load_scene_threaded(path: String, p_start: float, p_end: float) -> PackedScene:
	var use_sub_threads := not OS.has_feature("web")
	var progress_arr: Array = []
	var status := ResourceLoader.load_threaded_get_status(path, progress_arr)
	if status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		var err := ResourceLoader.load_threaded_request(path, "PackedScene", use_sub_threads)
		if err != OK:
			push_warning("GameState: scene threaded request failed (%d) for %s, falling back" % [err, path])
			return load(path) as PackedScene

	while true:
		progress_arr.clear()
		status = ResourceLoader.load_threaded_get_status(path, progress_arr)
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			LoadingOverlay.set_progress(p_end, "场景资源加载完成")
			return ResourceLoader.load_threaded_get(path) as PackedScene
		elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			push_warning("GameState: scene threaded load failed (%d) for %s, falling back" % [status, path])
			return load(path) as PackedScene
		else:
			var raw := float(progress_arr[0]) if not progress_arr.is_empty() else 0.0
			LoadingOverlay.set_progress(lerpf(p_start, p_end, clampf(raw, 0.0, 1.0)), "正在异步加载场景资源…")
		await get_tree().process_frame
	return null
