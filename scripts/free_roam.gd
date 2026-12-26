extends Node3D

var _world: XiamenWorldManager
var _huandao: HuandaoTrackBuilder
var _player_car: ArcadeCar
var _camera: ChaseCamera
var _pause_overlay: PauseOverlay
var _touch_controls: TouchControls
var _touch_user_enabled: bool = true
var _touch_toggle_btn: Button
var _control_mode_btn: Button
var _full_map_panel: PanelContainer
var _full_map: HudMinimap
var _stats_label: Label
var _scene_ready: bool = false
var _rpm_fill_boxes: Array[StyleBoxFlat] = []
var _rpm_bucket: int = -1
var _track_wp_hint: int = HuandaoTrackBuilder.START_SAMPLE_IDX
var _last_hud_kmh: int = -1
var _last_hud_gear: String = ""
var _last_hud_zone: String = ""
var _last_hud_stats: String = ""
var _hud_text_accum: float = 1.0

@onready var _zone_label: Label = $HUD/TopLeftPanel/VBox/ZoneLabel
@onready var _car_label: Label = $HUD/TopLeftPanel/VBox/CarLabel
@onready var _home_btn: Button = $HUD/TopLeftPanel/VBox/HomeBtn
@onready var _minimap: HudMinimap = $HUD/TopRightBox/Minimap
@onready var _pause_btn: Button = $HUD/TopRightBox/PauseBtn
@onready var _bottom_left_panel: PanelContainer = $HUD/BottomLeftPanel
@onready var _bottom_right_panel: PanelContainer = $HUD/BottomRightPanel
@onready var _gear_label: Label = $HUD/BottomRightPanel/VBox/SpeedRow/GearLabel
@onready var _speed_label: Label = $HUD/BottomRightPanel/VBox/SpeedRow/SpeedNum
@onready var _rpm_bar: ProgressBar = $HUD/BottomRightPanel/VBox/RpmBar
@onready var _nitro_bar: ProgressBar = $HUD/BottomRightPanel/VBox/NitroBar
@onready var _hint_label: Label = $HUD/BottomLeftPanel/HintLabel
@onready var _cam_label: Label = $HUD/BottomRightPanel/VBox/CamLabel


func _ready() -> void:
	if not LoadingOverlay.is_showing():
		LoadingOverlay.show_loading(
			"厦门岛自由模式",
			"正在初始化渲染环境…",
			0.08,
			"提示：按 M 打开全岛地图并分段传送 · 按 T 开关自动油门"
		)
	else:
		LoadingOverlay.set_progress(0.42, "正在初始化天空与光照环境…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_setup_environment()

	LoadingOverlay.set_progress(0.50, "正在构建厦门环岛主赛道与隧道…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_huandao = HuandaoTrackBuilder.new()
	_huandao.name = "HuandaoMainTrack"
	add_child(_huandao)
	_huandao.build_track()

	LoadingOverlay.set_progress(0.64, "正在加载厦门岛地形、地标与首屏区块…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_world = XiamenWorldManager.new()
	_world.excluded_way_ids = _huandao.excluded_way_ids
	_world.set_track_builder(_huandao)
	add_child(_world)
	LoadingOverlay.set_progress(0.56, "正在异步加载植被、山石与滨海道具…")
	await _world.preload_scatter_assets_async(
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.56, 0.65, p), "正在异步加载植被、山石与滨海道具…")
	)
	if not is_inside_tree():
		return
	LoadingOverlay.set_progress(0.67, "正在加载厦门岛地形、地标与首屏区块…")
	await get_tree().process_frame
	if not is_inside_tree():
		return
	_world.build_world()

	var car_id := GameState.selected_car_id
	var meta := GameState.get_car_by_id(car_id)
	var short_name := str(meta.get("short_name", car_id))
	LoadingOverlay.set_progress(0.76, "正在异步加载车模 · %s…" % short_name)
	await GameState.preload_car_async(
		car_id,
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.76, 0.87, p), "正在异步加载车模 · %s…" % short_name)
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.88, "正在准备引擎音效与环境声…")
	await AudioManager.preload_drive_audio_async(
		car_id,
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.88, 0.95, p), "正在准备引擎音效与环境声…")
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.96, "正在生成车辆与小地图…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	var start_xform := _huandao.get_start_transform()
	_minimap.load_xiamen_overview(_world.overview)
	_minimap.main_track_polyline = _huandao.route_polyline_2d
	_minimap.home_pos = Vector2(start_xform.origin.x, start_xform.origin.z)
	_minimap.radar_radius = 650.0

	_build_full_map_overlay()
	_stats_label = Label.new()
	_stats_label.add_theme_font_size_override("font_size", 11)
	_stats_label.add_theme_color_override("font_color", Color(0.68, 0.86, 0.94, 0.88))
	$HUD/TopLeftPanel/VBox.add_child(_stats_label)

	var map_btn := Button.new()
	map_btn.custom_minimum_size = Vector2(0, 30)
	map_btn.text = "全岛地图 (M)"
	map_btn.pressed.connect(_toggle_full_map)
	$HUD/TopRightBox.add_child(map_btn)

	_control_mode_btn = Button.new()
	_control_mode_btn.custom_minimum_size = Vector2(0, 28)
	_control_mode_btn.pressed.connect(_toggle_control_mode)
	$HUD/TopRightBox.add_child(_control_mode_btn)

	if not GameState.is_mobile_platform():
		_touch_toggle_btn = Button.new()
		_touch_toggle_btn.custom_minimum_size = Vector2(0, 28)
		_touch_toggle_btn.pressed.connect(_toggle_touch_controls)
		$HUD/TopRightBox.add_child(_touch_toggle_btn)

	_player_car = ArcadeCar.new()
	_player_car.name = "PlayerCar"
	add_child(_player_car)
	_player_car.setup(car_id, true)
	_player_car.reset_to_transform(start_xform)
	_world.update_streaming(start_xform.origin)

	_touch_controls = TouchControls.new()
	add_child(_touch_controls)
	_touch_controls.bind_car(_player_car)
	_touch_controls.visibility_toggled.connect(_on_touch_visibility_toggled)
	if not GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.connect(_sync_touch_controls)
	_set_mouse_filter_ignore_recursive(_bottom_right_panel)
	if _touch_user_enabled:
		_player_car.auto_accelerate = true
	_sync_touch_controls()

	_camera = ChaseCamera.new()
	add_child(_camera)
	_camera.far = 650.0 if (OS.has_feature("android") or OS.has_feature("ios")) else 900.0
	_camera.set_target(_player_car)

	_pause_overlay = PauseOverlay.new()
	_pause_overlay.restart_label = "回到起点"
	_pause_overlay.restart_requested.connect(_teleport_home)
	add_child(_pause_overlay)
	_pause_overlay.bind_touch_controls(_touch_controls)

	_pause_btn.pressed.connect(_pause_overlay.open)
	_home_btn.text = "回到起点 (H)"
	_home_btn.pressed.connect(_teleport_home)

	_car_label.text = str(meta.get("name", car_id))
	AudioManager.play_music_mode("drive")
	AudioManager.attach_player_car(_player_car, car_id)
	_style_nitro_bar()
	_refresh_status_label()
	_update_hud()
	_scene_ready = true

	await get_tree().process_frame
	if is_inside_tree():
		LoadingOverlay.finish_and_hide(0.10)


func _build_full_map_overlay() -> void:
	_full_map_panel = PanelContainer.new()
	_full_map_panel.visible = false
	_full_map_panel.set_anchors_preset(Control.PRESET_CENTER)
	_full_map_panel.offset_left = -380.0
	_full_map_panel.offset_right = 380.0
	_full_map_panel.offset_top = -325.0
	_full_map_panel.offset_bottom = 325.0

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.14, 0.22, 0.92)
	sb.border_color = Color(0.72, 0.88, 0.98, 0.72)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 12.0
	sb.content_margin_bottom = 12.0
	_full_map_panel.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	_full_map_panel.add_child(vb)

	var hdr := HBoxContainer.new()
	var title := Label.new()
	title.text = "厦门岛 1:2 全岛地图 · 青色主赛道：演武大桥 → 软件园二期"
	title.add_theme_font_size_override("font_size", 14)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)
	var close_btn := Button.new()
	close_btn.text = "关闭 (M)"
	close_btn.pressed.connect(_toggle_full_map)
	hdr.add_child(close_btn)
	vb.add_child(hdr)

	# Quick sprint track waypoint buttons
	var wp_row := HBoxContainer.new()
	wp_row.add_theme_constant_override("separation", 6)
	for i in range(_huandao.waypoints.size()):
		var wp: Dictionary = _huandao.waypoints[i]
		var btn := Button.new()
		btn.text = str(wp.get("name", "分段"))
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var wp_idx := i
		btn.pressed.connect(func() -> void: _jump_to_track_waypoint(wp_idx))
		wp_row.add_child(btn)
	vb.add_child(wp_row)

	_full_map = HudMinimap.new()
	_full_map.full_map_mode = true
	_full_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_full_map.custom_minimum_size = Vector2(720, 500)
	_full_map.load_xiamen_overview(_world.overview)
	_full_map.main_track_polyline = _huandao.route_polyline_2d
	_full_map.landmark_selected.connect(_on_landmark_selected)
	vb.add_child(_full_map)

	$HUD.add_child(_full_map_panel)


func _toggle_full_map() -> void:
	_full_map_panel.visible = not _full_map_panel.visible
	_sync_touch_controls()


func _exit_tree() -> void:
	if GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.disconnect(_sync_touch_controls)


func _set_mouse_filter_ignore_recursive(node: Node) -> void:
	if node is Control:
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_set_mouse_filter_ignore_recursive(child)


func _toggle_control_mode() -> void:
	AudioManager.play_ui_click()
	GameState.toggle_mobile_control_mode()
	_sync_touch_controls()


func _toggle_touch_controls() -> void:
	_touch_user_enabled = not _touch_user_enabled
	if _player_car != null:
		_player_car.auto_accelerate = _touch_user_enabled
	_sync_touch_controls()
	_refresh_status_label()


func _sync_touch_controls() -> void:
	var show_touch := _touch_user_enabled and (_full_map_panel == null or not _full_map_panel.visible)
	if _touch_controls != null:
		_touch_controls.set_touch_visible(show_touch)
	if _touch_toggle_btn != null:
		_touch_toggle_btn.text = "触控: %s (V)" % ("开" if _touch_user_enabled else "关")
	if _control_mode_btn != null:
		_control_mode_btn.text = "操控: %s" % GameState.get_mobile_control_mode_label()
		_control_mode_btn.visible = _touch_user_enabled
	_apply_hud_touch_layout(show_touch)


func _on_touch_visibility_toggled(shown: bool) -> void:
	_apply_hud_touch_layout(shown)


func _apply_hud_touch_layout(touch_on: bool) -> void:
	if _bottom_left_panel != null:
		_bottom_left_panel.visible = not touch_on
	if _bottom_right_panel == null:
		return
	if touch_on:
		_bottom_right_panel.grow_vertical = Control.GROW_DIRECTION_END
		_bottom_right_panel.anchor_left = 0.5
		_bottom_right_panel.anchor_right = 0.5
		_bottom_right_panel.anchor_top = 0.0
		_bottom_right_panel.anchor_bottom = 0.0
		_bottom_right_panel.offset_left = -132.0
		_bottom_right_panel.offset_right = 132.0
		_bottom_right_panel.offset_top = 48.0
		_bottom_right_panel.offset_bottom = 178.0
	else:
		_bottom_right_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_bottom_right_panel.anchor_left = 1.0
		_bottom_right_panel.anchor_right = 1.0
		_bottom_right_panel.anchor_top = 1.0
		_bottom_right_panel.anchor_bottom = 1.0
		_bottom_right_panel.offset_left = -304.0
		_bottom_right_panel.offset_right = -24.0
		_bottom_right_panel.offset_top = -148.0
		_bottom_right_panel.offset_bottom = -20.0


func _jump_to_track_waypoint(wp_idx: int) -> void:
	if _player_car == null:
		return
	var xform := _huandao.get_waypoint_transform(wp_idx)
	_player_car.reset_to_transform(xform)
	_world.update_streaming(xform.origin)
	_camera.snap_immediately()
	_full_map_panel.visible = false
	_sync_touch_controls()


func _on_landmark_selected(idx: int) -> void:
	if _player_car == null:
		return
	var xform := _world.get_teleport_transform(idx)
	_player_car.reset_to_transform(xform)
	_world.update_streaming(xform.origin)
	_camera.snap_immediately()
	_full_map_panel.visible = false
	_sync_touch_controls()


func _unhandled_input(event: InputEvent) -> void:
	if not _scene_ready:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		_toggle_full_map()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_V:
		_toggle_touch_controls()
		return
	if event.is_action_pressed("game_pause"):
		if _full_map_panel.visible:
			_full_map_panel.visible = false
			_sync_touch_controls()
		else:
			_pause_overlay.toggle()
	elif event.is_action_pressed("drive_camera"):
		_camera.cycle_view()
		_refresh_status_label()
	elif event.is_action_pressed("drive_auto_accel") and _player_car != null:
		_player_car.auto_accelerate = not _player_car.auto_accelerate
		_refresh_status_label()
	elif event.is_action_pressed("drive_home") or event.is_action_pressed("drive_reset"):
		_teleport_home()


func _refresh_status_label() -> void:
	var auto_txt := "开" if (_player_car != null and _player_car.auto_accelerate) else "关"
	_cam_label.text = "视角: %s (C) · 自动油门: %s (T)" % [_camera.get_view_name(), auto_txt]
	if _player_car != null and _player_car.auto_accelerate:
		_hint_label.text = "A/D 转向 · S 刹车 · Space 甩尾 · Shift 氮气 · V 触控 · M 地图 · H 回起点"
	else:
		_hint_label.text = "WASD 驾驶 · Space 甩尾 · Shift 氮气 · T 自动油门 · V 触控 · M 地图 · H 回起点"


func _process(delta: float) -> void:
	if not _scene_ready:
		return
	if _player_car != null:
		_world.update_streaming(_player_car.global_position)
		if _player_car.global_position.y < -14.0:
			_teleport_home()
	_update_hud(delta)


func _teleport_home() -> void:
	if _player_car == null:
		return
	var hs := _huandao.get_start_transform()
	_player_car.reset_to_transform(hs)
	_world.update_streaming(hs.origin)
	_camera.snap_immediately()


func _update_hud(delta: float = 0.08) -> void:
	if _player_car == null:
		return
	_hud_text_accum += delta
	if _hud_text_accum >= 0.08:
		_hud_text_accum = 0.0
		var sec := _huandao.get_section_info(_player_car.global_position, _track_wp_hint)
		if sec.has("sample_idx"):
			_track_wp_hint = int(sec["sample_idx"])
		var fps := Engine.get_frames_per_second()
		var zone_txt := ""
		var stats_txt := ""
		if bool(sec.get("on_track", false)):
			zone_txt = str(sec.get("label", "环岛干道"))
			stats_txt = "主赛道 %.0f%% · %.2f/%.2f km · 区块 %d/%d · %d FPS" % [
				float(sec.get("progress_pct", 0.0)),
				float(sec.get("s_m", 0.0)) / 1000.0,
				_huandao.total_length_m / 1000.0,
				_world.loaded_chunks.size(),
				_world.chunk_index.size(),
				fps,
			]
		else:
			zone_txt = _world.get_zone_name(_player_car.global_position)
			stats_txt = "%s · %d FPS" % [_world.get_debug_stats(), fps]
		if zone_txt != _last_hud_zone:
			_last_hud_zone = zone_txt
			_zone_label.text = zone_txt
		if stats_txt != _last_hud_stats:
			_last_hud_stats = stats_txt
			_stats_label.text = stats_txt

	var gear_txt := _player_car.get_gear_label()
	if gear_txt != _last_hud_gear:
		_last_hud_gear = gear_txt
		_gear_label.text = gear_txt
	var kmh_i := int(round(_player_car.displayed_kmh))
	if kmh_i != _last_hud_kmh:
		_last_hud_kmh = kmh_i
		_speed_label.text = "%d" % kmh_i
	_rpm_bar.value = _player_car.rpm_ratio * 100.0
	_update_rpm_color(_player_car.rpm_ratio)
	_nitro_bar.value = _player_car.nitro_amount * 100.0

	var mk: Array[Dictionary] = [
		{
			"pos": Vector2(_player_car.global_position.x, _player_car.global_position.z),
			"color": _player_car.get_accent_color(),
			"heading": _player_car.rotation.y,
			"size": 5.5,
		}
	]
	_minimap.set_markers(mk)
	if _full_map_panel != null and _full_map_panel.visible:
		_full_map.set_markers(mk)


func _style_nitro_bar() -> void:
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(1.0, 1.0, 1.0, 0.14)
	bg.set_corner_radius_all(5)
	var fg := StyleBoxFlat.new()
	fg.bg_color = Color(0.24, 0.78, 1.0, 1.0)
	fg.set_corner_radius_all(5)
	_nitro_bar.add_theme_stylebox_override("background", bg)
	_nitro_bar.add_theme_stylebox_override("fill", fg)

	var rbg := StyleBoxFlat.new()
	rbg.bg_color = Color(1.0, 1.0, 1.0, 0.12)
	rbg.set_corner_radius_all(3)
	_rpm_bar.add_theme_stylebox_override("background", rbg)
	_update_rpm_color(0.0)


func _update_rpm_color(ratio: float) -> void:
	if _rpm_fill_boxes.is_empty():
		for col in [Color(0.45, 0.86, 0.56, 1.0), Color(0.98, 0.70, 0.22, 1.0), Color(1.0, 0.25, 0.18, 1.0)]:
			var sb := StyleBoxFlat.new()
			sb.bg_color = col
			sb.set_corner_radius_all(3)
			_rpm_fill_boxes.append(sb)
	var bucket := 2 if ratio > 0.88 else (1 if ratio > 0.65 else 0)
	if bucket != _rpm_bucket:
		_rpm_bucket = bucket
		_rpm_bar.add_theme_stylebox_override("fill", _rpm_fill_boxes[bucket])


func _setup_environment() -> void:
	var env := Environment.new()
	var sky_shader := load("res://shaders/xiamen_sky.gdshader") as Shader
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = sky_shader
	var sky_tex := load("res://assets/textures/env/sky_coastal_chn.png") as Texture2D
	if sky_tex != null:
		sky_mat.set_shader_parameter("sky_atlas", sky_tex)
	sky_mat.set_shader_parameter("sun_dir", Vector3(0.55, 0.42, -0.72))

	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.95
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.04
	env.glow_enabled = false
	env.fog_enabled = true
	env.fog_light_color = Color(0.74, 0.87, 0.96, 1.0)
	env.fog_density = 0.00058
	env.fog_sky_affect = 0.18

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, -38.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.88, 1.0)
	sun.light_energy = 1.38
	sun.shadow_enabled = true
	if OS.has_feature("android") or OS.has_feature("ios"):
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_max_distance = 75.0
	else:
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = 150.0
	add_child(sun)
