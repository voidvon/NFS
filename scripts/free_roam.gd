extends Node3D

var _world: XiamenWorldManager
var _huandao: HuandaoTrackBuilder
var _env_bundle: Dictionary = {}
var _player_car: ArcadeCar
var _camera: ChaseCamera
var _pause_overlay: PauseOverlay
var _touch_controls: TouchControls
var _touch_user_enabled: bool = false
var _full_map_panel: PanelContainer
var _full_map: HudMinimap
var _scene_ready: bool = false
var _track_wp_hint: int = HuandaoTrackBuilder.START_SAMPLE_IDX
var _hud_area_accum: float = 1.0
var _last_hud_zone: String = "演武大桥"
var _time_hours: float = XiamenTimeOfDay.HOUR_DAY
var _tod_update_accum: float = 0.0

@onready var _hud: RacingHud = $HUD/RacingHud


func _ready() -> void:
	if not LoadingOverlay.is_showing():
		LoadingOverlay.show_loading(
			"厦门岛自由模式", "正在初始化渲染环境…", 0.08, "提示：按 M 打开全岛地图 · 按 N 切换白天/日落/夜间/动态时间"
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
	await _huandao.preload_track_assets_async()
	if not is_inside_tree():
		return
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
		func(p: float) -> void: LoadingOverlay.set_progress(lerpf(0.88, 0.95, p), "正在准备引擎音效与环境声…")
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.96, "正在生成车辆与小地图…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	# Free Roam: hide both Rank and Countdown; keep speedometer, curved nitro bar, floating minimap & pause icon.
	_hud.configure_mode(false, false)

	var start_xform := _huandao.get_start_transform()
	_hud.minimap.load_xiamen_overview(_world.overview)
	_hud.minimap.main_track_polyline = _huandao.route_polyline_2d
	_hud.minimap.home_pos = Vector2(start_xform.origin.x, start_xform.origin.z)
	_hud.minimap.radar_radius = 240.0

	_build_full_map_overlay()

	_player_car = ArcadeCar.new()
	_player_car.name = "PlayerCar"
	add_child(_player_car)
	_player_car.setup(car_id, true)
	_player_car.set_track_builder(_huandao)
	_player_car.reset_to_transform(start_xform)
	_world.update_streaming(start_xform.origin)

	_touch_controls = TouchControls.new()
	add_child(_touch_controls)
	_touch_controls.bind_car(_player_car)
	if not GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.connect(_sync_touch_controls)
	_sync_touch_controls()

	_camera = ChaseCamera.new()
	add_child(_camera)
	_camera.far = 950.0 if (OS.has_feature("android") or OS.has_feature("ios")) else 1450.0
	_camera.set_target(_player_car)

	_pause_overlay = PauseOverlay.new()
	_pause_overlay.restart_label = "回到起点"
	_pause_overlay.restart_requested.connect(_teleport_home)
	add_child(_pause_overlay)
	_pause_overlay.bind_touch_controls(_touch_controls)

	_hud.pause_pressed.connect(_pause_overlay.open)

	if not GameState.time_of_day_changed.is_connected(_on_time_mode_changed):
		GameState.time_of_day_changed.connect(_on_time_mode_changed)
	_on_time_mode_changed(GameState.time_of_day)

	AudioManager.play_music_mode("drive")
	AudioManager.attach_player_car(_player_car, car_id)
	_update_hud(1.0)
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
	if GameState.time_of_day_changed.is_connected(_on_time_mode_changed):
		GameState.time_of_day_changed.disconnect(_on_time_mode_changed)


func _on_time_mode_changed(_mode: String) -> void:
	_time_hours = GameState.get_active_time_hours()
	_tod_update_accum = 0.0
	_apply_time_hours(_time_hours)


func _apply_time_hours(hours: float) -> void:
	var cars: Array = [_player_car] if _player_car != null else []
	var state := XiamenTimeOfDay.apply_time_to_scene(_env_bundle, hours, _world, _huandao, cars)
	if _hud != null:
		var clk := XiamenTimeOfDay.format_clock(hours)
		var phase := str(state.get("phase_name", ""))
		var suffix := " · 动态" if GameState.is_dynamic_time_mode() else ""
		_hud.set_time_label("%s %s%s" % [clk, phase, suffix])


func _toggle_touch_controls() -> void:
	_touch_user_enabled = not _touch_user_enabled
	if _player_car != null:
		_player_car.auto_accelerate = _touch_user_enabled
	_sync_touch_controls()


func _sync_touch_controls() -> void:
	var show_touch := (
		_touch_user_enabled and (_full_map_panel == null or not _full_map_panel.visible)
	)
	if _touch_controls != null:
		_touch_controls.set_touch_visible(show_touch)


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
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_N:
		GameState.cycle_time_of_day()
		return
	if event.is_action_pressed("game_pause"):
		if _full_map_panel.visible:
			_full_map_panel.visible = false
			_sync_touch_controls()
		else:
			_pause_overlay.toggle()
	elif event.is_action_pressed("drive_camera"):
		_camera.cycle_view()
	elif event.is_action_pressed("drive_auto_accel") and _player_car != null:
		_player_car.auto_accelerate = not _player_car.auto_accelerate
	elif event.is_action_pressed("drive_home") or event.is_action_pressed("drive_reset"):
		_teleport_home()


func _process(delta: float) -> void:
	if not _scene_ready:
		return
	if GameState.is_dynamic_time_mode():
		_time_hours = fposmod(_time_hours + delta * XiamenTimeOfDay.DYNAMIC_HOURS_PER_SEC, 24.0)
		GameState.dynamic_time_hours = _time_hours
		_tod_update_accum += delta
		if _tod_update_accum >= 0.05:
			_tod_update_accum = 0.0
			_apply_time_hours(_time_hours)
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
	if _player_car == null or _hud == null:
		return
	_hud_area_accum += delta
	if _hud_area_accum >= 0.12:
		_hud_area_accum = 0.0
		var sec := _huandao.get_section_info(_player_car.global_position, _track_wp_hint)
		if sec.has("sample_idx"):
			_track_wp_hint = int(sec["sample_idx"])
		if bool(sec.get("on_track", false)):
			_last_hud_zone = str(sec.get("label", "环岛干道"))
		else:
			_last_hud_zone = _world.get_zone_name(_player_car.global_position)

	_hud.update_telemetry(
		_player_car.displayed_kmh, _player_car.nitro_amount, _player_car.is_boosting, _last_hud_zone
	)

	var mk: Array[Dictionary] = [
		{
			"pos": Vector2(_player_car.global_position.x, _player_car.global_position.z),
			"color": Color(1.0, 0.84, 0.22, 1.0),
			"heading": _player_car.rotation.y,
			"size": 5.5,
		}
	]
	_hud.minimap.set_markers(mk)
	if _full_map_panel != null and _full_map_panel.visible:
		_full_map.set_markers(mk)


func _setup_environment() -> void:
	_time_hours = GameState.get_active_time_hours()
	_env_bundle = XiamenTimeOfDay.create_environment_at_hour(self, _time_hours)
