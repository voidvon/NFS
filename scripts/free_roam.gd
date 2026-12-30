extends Node3D

const MapStream := preload("res://scripts/xiamen_stream.gd")
const RainFxScript := preload("res://scripts/rain_fx_controller.gd")
const WebDriveWarmup := preload("res://scripts/web_drive_warmup.gd")

var _jump_request := 0
var _jump_status := ""
var _world: XiamenWorldManager
var _huandao: HuandaoTrackBuilder
var _env_bundle: Dictionary = {}
var _player_car: ArcadeCar
var _camera: ChaseCamera
var _profile_far := 1050.0
var _rain_fx: Node3D = null
var _pause_overlay: PauseOverlay
var _touch_controls: TouchControls
var _touch_user_enabled: bool = false
var _scene_ready: bool = false
var _track_wp_hint: int = HuandaoTrackBuilder.ROUTE_START_IDX
var _hud_area_accum: float = 1.0
var _last_hud_zone: String = "演武大桥"
var _time_hours: float = XiamenTimeOfDay.HOUR_DAY
var _tod_update_accum: float = 0.0
var _rain_intensity: float = 0.0
var _accum_drive_dist_m: float = 0.0

# A trial launcher can supply the spawn followed by views along its route
# on scene_changed, before the asynchronous world build starts.
var trial_views: Array[Transform3D] = []

@onready var _hud: RacingHud = $HUD/RacingHud


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	get_tree().physics_interpolation = true
	GameState.apply_graphics_settings_to_viewport(get_viewport(), false)
	_touch_user_enabled = GameState.is_mobile_platform()
	if not LoadingOverlay.is_showing():
		LoadingOverlay.show_loading(
			"厦门岛自由模式", "正在初始化渲染环境…", 0.08, "提示：暂停菜单或 M 打开全岛地图 · 按 N 切换白天/日落/夜间/动态时间"
		)
	else:
		LoadingOverlay.set_progress(0.42, "正在初始化天空与光照环境…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	if not await MapStream.ensure_core(self):
		await MapStream.return_on_error(self)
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

	LoadingOverlay.set_progress(0.54, "正在异步加载植被、山石与滨海道具…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_world = XiamenWorldManager.new()
	_world.excluded_way_ids = _huandao.excluded_way_ids
	_world.set_track_builder(_huandao)
	add_child(_world)
	await _world.preload_scatter_assets_async(
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.54, 0.62, p), "正在异步加载植被、山石与滨海道具…")
	)
	if not is_inside_tree():
		return

	var trial := not trial_views.is_empty()
	var start_xform := trial_views[0] if trial else _huandao.get_start_transform()
	var world_ready := await _world.build_world_async(
		func(p: float, msg: String) -> void:
			LoadingOverlay.set_progress(lerpf(0.62, 0.84, p), msg),
		start_xform.origin
	)
	if not is_inside_tree():
		return
	if not world_ready:
		await MapStream.return_on_error(self)
		return

	var car_id := GameState.selected_car_id
	var meta := GameState.get_car_by_id(car_id)
	var short_name := str(meta.get("short_name", car_id))
	LoadingOverlay.set_progress(0.85, "正在校验座驾资源 · %s…" % short_name)
	await GameState.preload_car_async(
		car_id,
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.85, 0.89, p), "正在校验座驾资源 · %s…" % short_name)
	)
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.90, "正在准备引擎音效与环境声…")
	await AudioManager.preload_drive_audio_async(
		car_id,
		func(p: float) -> void: LoadingOverlay.set_progress(lerpf(0.90, 0.96, p), "正在准备引擎音效与环境声…")
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.97, "正在生成车辆与小地图…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	# Free Roam: hide both Rank and Countdown; keep speedometer, curved nitro bar, floating minimap & pause icon.
	_hud.configure_mode(false, false)

	_hud.minimap.load_xiamen_overview(_world.overview)
	if _huandao.has_drive_area:
		_hud.minimap.radar_streets = _world.radar_streets
		for stage in _huandao.get_map_stages():
			_hud.minimap.open_routes.append(stage.line)
	_hud.minimap.main_track_polyline = _huandao.route_polyline_2d
	_hud.minimap.home_pos = Vector2(start_xform.origin.x, start_xform.origin.z)
	_hud.minimap.radar_radius = HudMinimap.DEFAULT_FLOATING_RADAR_RADIUS

	_player_car = ArcadeCar.new()
	_player_car.name = "PlayerCar"
	add_child(_player_car)
	_player_car.setup(car_id, true)
	_player_car.auto_accelerate = _touch_user_enabled or GameState.desktop_auto_accelerate
	_player_car.set_track_builder(_huandao)
	_player_car.reset_to_transform(start_xform)
	_world.update_streaming(start_xform.origin)

	_touch_controls = TouchControls.new()
	add_child(_touch_controls)
	_touch_controls.bind_car(_player_car)
	_player_car.wreck_state_changed.connect(_sync_touch_controls)
	if not GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.connect(_sync_touch_controls)
	_sync_touch_controls()

	_camera = ChaseCamera.new()
	add_child(_camera)
	_update_scenic_view()
	_camera.set_target(_player_car)

	_rain_fx = RainFxScript.new()
	_rain_fx.name = "RainFxController"
	add_child(_rain_fx)
	_rain_fx.setup(_camera, _player_car, _huandao)
	_rain_fx.set_rain_intensity(_rain_intensity)
	_apply_graphics_quality()

	_pause_overlay = PauseOverlay.new()
	_pause_overlay.full_map.waypoint_selected.connect(_jump_to_track_waypoint)
	_pause_overlay.full_map.landmark_selected.connect(_on_landmark_selected)
	_pause_overlay.subtitle_text = "FREE ROAM PAUSED · 厦门岛自由模式"
	_pause_overlay.restart_label = "回到起点"
	_pause_overlay.restart_subtitle = "TELEPORT START · 传送回演武大桥"
	(
		_pause_overlay
		. set_shortcuts(
			[
				{"key": "WASD", "label": "驾驶"},
				{"key": "Space", "label": "漂移"},
				{"key": "Shift", "label": "氮气"},
				{"key": "M", "label": "全岛地图"},
				{"key": "C", "label": "视角"},
				{"key": "N", "label": "时段"},
				{"key": "Y", "label": "晴/雨"},
				{"key": "ESC", "label": "继续"},
			]
		)
	)
	_pause_overlay.restart_requested.connect(_teleport_home_from_pause)
	_pause_overlay.opened.connect(_sync_touch_controls)
	_pause_overlay.resumed.connect(_sync_touch_controls)
	add_child(_pause_overlay)
	_pause_overlay.full_map.setup_map(_hud.minimap, _huandao)
	_pause_overlay.bind_touch_controls(_touch_controls)
	_pause_overlay.bind_hud(_hud)

	_hud.pause_pressed.connect(_pause_overlay.open)

	if not GameState.time_of_day_changed.is_connected(_on_time_mode_changed):
		GameState.time_of_day_changed.connect(_on_time_mode_changed)
	if not GameState.graphics_quality_changed.is_connected(_on_graphics_quality_changed):
		GameState.graphics_quality_changed.connect(_on_graphics_quality_changed)
	_on_time_mode_changed(GameState.time_of_day)

	preload("res://scripts/longhu_temporal.gd").install(_camera, _world, _env_bundle, trial)
	if trial or OS.has_feature("web"):
		await WebDriveWarmup.run(_world, _huandao, _player_car, _camera, _hud, trial_views)
		if not is_inside_tree():
			return
	if trial and LoadingOverlay.is_showing():
		await _warm_trial_weather()
		if not is_inside_tree():
			return

	AudioManager.play_music_mode("drive")
	AudioManager.attach_player_car(_player_car, car_id)
	_update_hud(1.0)
	_scene_ready = true

	await get_tree().process_frame
	if is_inside_tree():
		LoadingOverlay.finish_and_hide(0.10)


func _exit_tree() -> void:
	if get_tree() != null:
		get_tree().physics_interpolation = false
	if _accum_drive_dist_m >= 10.0:
		GameState.add_driven_distance_km(_accum_drive_dist_m / 1000.0)
		_accum_drive_dist_m = 0.0
	GameState.flush_driven_distance()
	if GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.disconnect(_sync_touch_controls)
	if GameState.time_of_day_changed.is_connected(_on_time_mode_changed):
		GameState.time_of_day_changed.disconnect(_on_time_mode_changed)
	if GameState.graphics_quality_changed.is_connected(_on_graphics_quality_changed):
		GameState.graphics_quality_changed.disconnect(_on_graphics_quality_changed)


func _on_graphics_quality_changed(_quality: String) -> void:
	_apply_graphics_quality()


func _apply_graphics_quality() -> void:
	var prof := GameState.get_graphics_profile(false)
	XiamenTimeOfDay.apply_graphics_quality(_env_bundle, prof)
	if _camera != null:
		_profile_far = float(prof.get("camera_far", 1050.0))
		_update_scenic_view()
	var q := GameState.graphics_quality
	var ripple_q := 0.0 if q == GameState.GRAPHICS_QUALITY_LOW else (
		0.52 if q == GameState.GRAPHICS_QUALITY_MEDIUM else 1.0
	)
	if _huandao != null and is_instance_valid(_huandao):
		_huandao.set_rain_ripple_quality(ripple_q)
	if _rain_fx != null and is_instance_valid(_rain_fx):
		_rain_fx.apply_graphics_quality(q)
	if _player_car != null and is_instance_valid(_player_car):
		_player_car.set_rain_spray_enabled(q != GameState.GRAPHICS_QUALITY_LOW)


func _update_scenic_view() -> void:
	# Frame the tower crowns while stationary at the Yanwu overlook. Restore
	# the normal chase lens as the car pulls away, including on Low (820 m).
	var start := _huandao.get_sample_pos(HuandaoTrackBuilder.ROUTE_START_IDX)
	var distance := _player_car.global_position.distance_to(start)
	var near_start := 1.0 - smoothstep(5.0, 75.0, distance)
	_camera.scenic_weight = near_start * (1.0 - smoothstep(1.0, 12.0, _player_car.current_speed_mps))
	_camera.far = lerpf(_profile_far, maxf(_profile_far, 930.0), near_start)


func _toggle_rain_weather() -> void:
	_rain_intensity = 0.0 if _rain_intensity > 0.05 else 0.88
	_apply_time_hours(_time_hours)


func _on_time_mode_changed(_mode: String) -> void:
	_time_hours = GameState.get_active_time_hours()
	_tod_update_accum = 0.0
	_apply_time_hours(_time_hours)


func _warm_trial_weather() -> void:
	# At night the headlight cones reach more meshes around the bends.
	# Sample every other view without changing the user's time or rain state.
	var views := trial_views.slice(0, trial_views.size(), 2)
	_apply_time_hours(XiamenTimeOfDay.HOUR_NIGHT, 0.88)
	await get_tree().process_frame
	if not is_inside_tree():
		return
	await WebDriveWarmup.run(_world, _huandao, _player_car, _camera, _hud, views)
	if not is_inside_tree():
		return
	_apply_time_hours(_time_hours)
	await get_tree().process_frame
	if is_inside_tree():
		await RenderingServer.frame_post_draw


func _apply_time_hours(hours: float, rain: float = _rain_intensity) -> void:
	var cars: Array = [_player_car] if _player_car != null else []
	var state := XiamenTimeOfDay.apply_time_to_scene(
		_env_bundle, hours, _world, _huandao, cars, rain
	)
	if _rain_fx != null and is_instance_valid(_rain_fx):
		_rain_fx.set_rain_intensity(rain)
		_rain_fx.apply_time_of_day(state)
	if _hud != null:
		var clk := XiamenTimeOfDay.format_clock(hours)
		var phase := str(state.get("phase_name", ""))
		var suffix := " · 动态" if GameState.is_dynamic_time_mode() else ""
		if rain > 0.05:
			suffix += " · 雨"
		_hud.set_time_label("%s %s%s" % [clk, phase, suffix])


func _toggle_touch_controls() -> void:
	_touch_user_enabled = not _touch_user_enabled
	if _player_car != null:
		_player_car.auto_accelerate = _touch_user_enabled or GameState.desktop_auto_accelerate
	_sync_touch_controls()


func _sync_touch_controls() -> void:
	var show_touch := (
		_touch_user_enabled
		and _player_car != null and _player_car.wreck == null
		and (_pause_overlay == null or not _pause_overlay.is_open())
	)
	if _player_car != null and _touch_user_enabled:
		_player_car.auto_accelerate = true
	if _touch_controls != null:
		_touch_controls.set_touch_visible(show_touch)


func _jump_to_track_waypoint(wp_idx: int) -> void:
	if _player_car == null:
		return
	_jump_request += 1
	_jump_status = ""
	var xform := _huandao.get_waypoint_transform(wp_idx)
	_track_wp_hint = _huandao.get_closest_sample_index(xform.origin)
	_player_car.reset_to_transform(xform)
	_hud_area_accum = 1.0
	_world.update_streaming(xform.origin)
	_update_scenic_view()
	_camera.snap_immediately()
	_sync_touch_controls()


func _on_landmark_selected(idx: int) -> void:
	if _player_car == null or not _world.can_teleport_to(idx):
		return
	var xform := _world.get_teleport_transform(idx)
	_jump_request += 1
	var request := _jump_request
	_jump_status = "正在加载目的地街区…"
	var ready_to_jump := await _world.prepare_destination(xform.origin)
	if request != _jump_request or not is_inside_tree():
		return
	_jump_status = ""
	if not ready_to_jump:
		_jump_status = "目的地加载失败，请重试"
		await get_tree().create_timer(2.0).timeout
		if request == _jump_request:
			_jump_status = ""
		return
	_track_wp_hint = _huandao.get_closest_sample_index(xform.origin)
	_player_car.reset_to_transform(xform)
	_hud_area_accum = 1.0
	_world.update_streaming(xform.origin)
	_update_scenic_view()
	_camera.snap_immediately()
	_sync_touch_controls()


func _unhandled_input(event: InputEvent) -> void:
	if not _scene_ready:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		_pause_overlay.open_map()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_V:
		_toggle_touch_controls()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_N:
		GameState.cycle_time_of_day()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_Y:
		_toggle_rain_weather()
		return
	if event.is_action_pressed("game_pause"):
		_pause_overlay.toggle()
	elif event.is_action_pressed("drive_camera"):
		_camera.cycle_view()
	elif event.is_action_pressed("drive_auto_accel") and _player_car != null:
		_player_car.auto_accelerate = not _player_car.auto_accelerate
		if not _touch_user_enabled:
			GameState.set_desktop_auto_accelerate(_player_car.auto_accelerate)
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
		if _player_car.current_speed_mps > 0.5:
			_accum_drive_dist_m += _player_car.current_speed_mps * delta
			if _accum_drive_dist_m >= 500.0:
				GameState.add_driven_distance_km(_accum_drive_dist_m / 1000.0)
				_accum_drive_dist_m = 0.0
		_update_scenic_view()
		_world.update_streaming(_player_car.global_position, _player_car.velocity)
		if _player_car.global_position.y < -14.0:
			_teleport_home()
	_update_hud(delta)


func _teleport_home_from_pause() -> void:
	if LoadingOverlay.is_showing() or GameState.is_transition_in_progress():
		return
	LoadingOverlay.play_quick_wipe(
		"TELEPORT START · 传送回起点",
		"演武大桥起点",
		"演武大桥观景段 · 远眺双子塔归位",
		func() -> void:
			if _pause_overlay != null:
				_pause_overlay.close_instant_for_restart()
			_teleport_home(),
		0.14,
		0.06,
		0.24
	)


func _teleport_home() -> void:
	if _player_car == null:
		return
	_jump_request += 1
	_jump_status = ""
	var hs := _huandao.get_start_transform()
	_track_wp_hint = HuandaoTrackBuilder.ROUTE_START_IDX
	_player_car.reset_to_transform(hs)
	_hud_area_accum = 1.0
	_world.update_streaming(hs.origin)
	_update_scenic_view()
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
		var on_main := bool(sec.get("on_track", false)) and absf(
			_player_car.global_position.y - _huandao.get_sample_pos(_track_wp_hint).y
		) <= 6.5
		if not _jump_status.is_empty():
			_hud.set_road_hint(_jump_status)
		elif on_main:
			_hud.set_road_hint(_huandao.get_road_hint(
				_track_wp_hint, _player_car.get_forward_dir(), _player_car.current_speed_mps
			))
			_last_hud_zone = str(sec.get("label", "环岛干道"))
		else:
			var forward := _player_car.get_forward_dir()
			var branch := _huandao.get_branch_info(
				_player_car.global_position, forward, _player_car.current_speed_mps
			)
			_hud.set_road_hint(branch.hint)
			_last_hud_zone = _world.get_zone_name(_player_car.global_position, forward, branch.label)

	_hud.update_condition(_player_car, delta)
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


func _setup_environment() -> void:
	_time_hours = GameState.get_active_time_hours()
	_env_bundle = XiamenTimeOfDay.create_environment_at_hour(
		self, _time_hours, GameState.get_graphics_profile(false)
	)
