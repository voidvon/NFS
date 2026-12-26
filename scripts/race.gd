extends Node3D

const NUM_AI: int = 3
const COUNTDOWN_SECONDS: float = 3.2

var _world: XiamenWorldManager
var _huandao: HuandaoTrackBuilder
var _player_car: ArcadeCar
var _camera: ChaseCamera
var _pause_overlay: PauseOverlay
var _touch_controls: TouchControls
var _touch_user_enabled: bool = true
var _touch_toggle_btn: Button
var _control_mode_btn: Button
var _racers: Array[Dictionary] = []

var _countdown_timer: float = COUNTDOWN_SECONDS
var _last_countdown_digit: int = -1
var _race_started: bool = false
var _race_finished: bool = false
var _race_elapsed: float = 0.0
var _finish_idx: int = 0
var _start_s: float = 0.0
var _finish_s: float = 1.0
var _race_length_m: float = 1.0
var _finish_counter: int = 0
var _physics_delta: float = 0.0167
var _scene_ready: bool = false
var _rpm_fill_boxes: Array[StyleBoxFlat] = []
var _rpm_bucket: int = -1
var _last_hud_rank: int = -1
var _last_hud_kmh: int = -1
var _last_hud_gear: String = ""
var _last_hud_lap_txt: String = ""
var _last_hud_time_txt: String = ""
var _hud_text_accum: float = 1.0

@onready var _rank_label: Label = $HUD/TopLeftPanel/VBox/RankLabel
@onready var _lap_label: Label = $HUD/TopLeftPanel/VBox/LapLabel
@onready var _time_label: Label = $HUD/TopLeftPanel/VBox/TimeLabel
@onready var _car_label: Label = $HUD/BottomLeftPanel/VBox/CarLabel
@onready var _bottom_left_panel: PanelContainer = $HUD/BottomLeftPanel
@onready var _bottom_right_panel: PanelContainer = $HUD/BottomRightPanel
@onready var _gear_label: Label = $HUD/BottomRightPanel/VBox/SpeedRow/GearLabel
@onready var _speed_label: Label = $HUD/BottomRightPanel/VBox/SpeedRow/SpeedNum
@onready var _rpm_bar: ProgressBar = $HUD/BottomRightPanel/VBox/RpmBar
@onready var _nitro_bar: ProgressBar = $HUD/BottomRightPanel/VBox/NitroBar
@onready var _hint_label: Label = $HUD/BottomLeftPanel/VBox/HintLabel
@onready var _cam_label: Label = $HUD/BottomRightPanel/VBox/CamLabel
@onready var _center_banner: Label = $HUD/CenterBanner
@onready var _wrong_way_label: Label = $HUD/WrongWayLabel
@onready var _minimap: HudMinimap = $HUD/TopRightBox/Minimap
@onready var _pause_btn: Button = $HUD/TopRightBox/PauseBtn
@onready var _finish_panel: Control = $HUD/FinishOverlay
@onready var _finish_rank_label: Label = $HUD/FinishOverlay/Center/Panel/VBox/RankResult
@onready var _finish_time_label: Label = $HUD/FinishOverlay/Center/Panel/VBox/TimeResult
@onready var _retry_btn: Button = $HUD/FinishOverlay/Center/Panel/VBox/Buttons/RetryBtn
@onready var _roam_btn: Button = $HUD/FinishOverlay/Center/Panel/VBox/Buttons/RoamBtn
@onready var _home_btn: Button = $HUD/FinishOverlay/Center/Panel/VBox/Buttons/HomeBtn


func _ready() -> void:
	if not LoadingOverlay.is_showing():
		LoadingOverlay.show_loading(
			"厦门环岛冲刺赛",
			"正在初始化渲染环境…",
			0.08,
			"提示：仅漂移可充氮气 · 按 Shift 释放氮气 · 按 R 复位赛道"
		)
	else:
		LoadingOverlay.set_progress(0.42, "正在初始化天空与光照环境…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_setup_environment()

	LoadingOverlay.set_progress(0.48, "正在构建厦门环岛主赛道与隧道…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_huandao = HuandaoTrackBuilder.new()
	_huandao.name = "HuandaoMainTrack"
	add_child(_huandao)
	_huandao.build_track()

	LoadingOverlay.set_progress(0.60, "正在加载厦门岛地形、地标与首屏区块…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_world = XiamenWorldManager.new()
	_world.excluded_way_ids = _huandao.excluded_way_ids
	_world.set_track_builder(_huandao)
	add_child(_world)
	LoadingOverlay.set_progress(0.52, "正在异步加载植被、山石与滨海道具…")
	await _world.preload_scatter_assets_async(
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.52, 0.61, p), "正在异步加载植被、山石与滨海道具…")
	)
	if not is_inside_tree():
		return
	LoadingOverlay.set_progress(0.63, "正在加载厦门岛地形、地标与首屏区块…")
	await get_tree().process_frame
	if not is_inside_tree():
		return
	_world.build_world()

	var player_id := GameState.selected_car_id
	var ai_ids := GameState.get_ai_car_ids(player_id, NUM_AI)
	var all_ids: Array[String] = []
	for id in ai_ids:
		all_ids.append(id)
	all_ids.append(player_id)

	LoadingOverlay.set_progress(0.70, "正在异步加载赛车模型…")
	await GameState.preload_cars_async(
		all_ids,
		func(p: float, idx: int, total: int, short_name: String) -> void:
			var label := (
				"正在异步加载赛车模型 (%d/%d) · %s" % [mini(idx + 1, total), total, short_name]
				if not short_name.is_empty()
				else "赛车模型加载完成"
			)
			LoadingOverlay.set_progress(lerpf(0.70, 0.88, p), label)
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.89, "正在准备引擎音效与环境声…")
	await AudioManager.preload_drive_audio_async(
		player_id,
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.89, 0.95, p), "正在准备引擎音效与环境声…")
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.96, "正在摆放发车格与小地图…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_finish_idx = _huandao.get_finish_sample_index()
	_start_s = _huandao.get_sample_distance(HuandaoTrackBuilder.START_SAMPLE_IDX)
	_finish_s = _huandao.get_sample_distance(_finish_idx)
	_race_length_m = maxf(_finish_s - _start_s, 1.0)

	var start_xf := _huandao.get_start_transform()
	_minimap.load_xiamen_overview(_world.overview)
	_minimap.main_track_polyline = _huandao.route_polyline_2d
	_minimap.home_pos = Vector2(start_xf.origin.x, start_xf.origin.z)
	_minimap.radar_radius = 650.0

	_camera = ChaseCamera.new()
	add_child(_camera)
	_camera.far = 650.0 if (OS.has_feature("android") or OS.has_feature("ios")) else 900.0

	_pause_overlay = PauseOverlay.new()
	_pause_overlay.restart_label = "重新开始本场赛事"
	_pause_overlay.restart_requested.connect(GameState.go_race)
	add_child(_pause_overlay)

	_pause_btn.pressed.connect(_pause_overlay.open)
	_retry_btn.pressed.connect(GameState.go_race)
	_roam_btn.pressed.connect(GameState.go_free_roam)
	_home_btn.pressed.connect(GameState.go_home)
	_finish_panel.visible = false
	_wrong_way_label.visible = false

	_spawn_racers()
	_control_mode_btn = Button.new()
	_control_mode_btn.custom_minimum_size = Vector2(0, 28)
	_control_mode_btn.pressed.connect(_toggle_control_mode)
	$HUD/TopRightBox.add_child(_control_mode_btn)

	if not GameState.is_mobile_platform():
		_touch_toggle_btn = Button.new()
		_touch_toggle_btn.custom_minimum_size = Vector2(0, 28)
		_touch_toggle_btn.pressed.connect(_toggle_touch_controls)
		$HUD/TopRightBox.add_child(_touch_toggle_btn)

	_touch_controls = TouchControls.new()
	add_child(_touch_controls)
	_pause_overlay.bind_touch_controls(_touch_controls)
	if _player_car != null:
		_touch_controls.bind_car(_player_car)
		if _touch_user_enabled:
			_player_car.auto_accelerate = true
	_touch_controls.visibility_toggled.connect(_on_touch_visibility_toggled)
	if not GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.connect(_sync_touch_controls)
	_set_mouse_filter_ignore_recursive(_bottom_right_panel)
	_sync_touch_controls()

	AudioManager.play_music_mode("drive")
	if _player_car != null:
		AudioManager.attach_player_car(_player_car, GameState.selected_car_id)
	_style_nitro_bar()
	_refresh_status_label()
	_update_hud(0.0)
	_countdown_timer = COUNTDOWN_SECONDS
	_scene_ready = true

	await get_tree().process_frame
	if is_inside_tree():
		LoadingOverlay.finish_and_hide(0.10)


func _unhandled_input(event: InputEvent) -> void:
	if not _scene_ready or _race_finished:
		return
	if event.is_action_pressed("game_pause"):
		_pause_overlay.toggle()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_V:
		_toggle_touch_controls()
	elif event.is_action_pressed("drive_camera"):
		_camera.cycle_view()
		_refresh_status_label()
	elif event.is_action_pressed("drive_auto_accel") and _player_car != null:
		_player_car.auto_accelerate = not _player_car.auto_accelerate
		_refresh_status_label()
	elif event.is_action_pressed("drive_reset") and _race_started:
		_reset_player_to_track()


func _refresh_status_label() -> void:
	var auto_txt := "开" if (_player_car != null and _player_car.auto_accelerate) else "关"
	_cam_label.text = "视角: %s (C) · 自动油门: %s (T)" % [_camera.get_view_name(), auto_txt]
	if _player_car != null and _player_car.auto_accelerate:
		_hint_label.text = "A/D 转向 · S 刹车/倒车 · Space 手刹甩尾 · Shift 氮气 · R 复位赛道 · C 视角"
	else:
		_hint_label.text = "W/S 油门刹车 · A/D 转向 · Space 手刹甩尾 · Shift 氮气 · R 复位赛道 · C 视角"


func _process(delta: float) -> void:
	if not _scene_ready:
		return
	if _player_car != null:
		_world.update_streaming(_player_car.global_position)
		if _player_car.global_position.y < -14.0:
			_reset_player_to_track()

	if not _race_started:
		_countdown_timer -= delta
		if _countdown_timer > 0.0:
			var digit := int(ceil(_countdown_timer))
			if digit != _last_countdown_digit:
				_last_countdown_digit = digit
				AudioManager.play_countdown_tick(false)
			_center_banner.visible = true
			_center_banner.text = str(digit)
			(
				_center_banner
				. add_theme_color_override(
					"font_color",
					Color(1.0, 0.72, 0.25, 1.0) if digit > 1 else Color(1.0, 0.35, 0.22, 1.0),
				)
			)
		else:
			_race_started = true
			AudioManager.play_countdown_tick(true)
			_center_banner.text = "GO!"
			_center_banner.add_theme_color_override("font_color", Color(0.32, 0.96, 0.62, 1.0))
			for r in _racers:
				(r["car"] as ArcadeCar).controls_locked = false
			var tw := create_tween()
			tw.tween_interval(0.75)
			tw.tween_callback(func() -> void: _center_banner.visible = false)
	elif not _race_finished:
		_race_elapsed += delta

	_update_hud(delta)


func _physics_process(delta: float) -> void:
	if not _scene_ready:
		return
	_physics_delta = delta
	var n := _huandao.samples.size()
	if n == 0:
		return

	var player_progress := 0.0
	for r in _racers:
		if bool(r["is_player"]):
			player_progress = float(r["score"])
			break

	for r in _racers:
		var car: ArcadeCar = r["car"] as ArcadeCar
		var prev_wp := int(r["wp"])
		var cur_wp := _huandao.get_closest_sample_index(car.global_position, prev_wp, 36)
		r["wp"] = cur_wp

		if not bool(r["is_player"]):
			if car.global_position.y < -14.0:
				car.reset_to_transform(_huandao.get_sample_transform(cur_wp))
				r["stuck_t"] = 0.0
			elif _race_started and not bool(r["finished"]):
				var t_fwd := _huandao.get_sample_fwd(cur_wp)
				var bad := car.current_speed_mps < 4.0 or car.get_forward_dir().dot(t_fwd) < -0.45
				r["stuck_t"] = (float(r.get("stuck_t", 0.0)) + _physics_delta) if bad else 0.0
				if float(r["stuck_t"]) > 2.5:
					car.reset_to_transform(_huandao.get_sample_transform(cur_wp))
					r["stuck_t"] = 0.0

		if not bool(r["finished"]):
			var s_m := _huandao.get_sample_distance(cur_wp)
			r["s_m"] = s_m
			r["score"] = s_m
			if _race_started and cur_wp >= _finish_idx:
				r["finished"] = true
				_finish_counter += 1
				r["finish_order"] = _finish_counter
				r["score"] = _finish_s + 10000.0 - float(_finish_counter) * 100.0
				if bool(r["is_player"]) and not _race_finished:
					_finish_race()

		if not bool(r["is_player"]) and _race_started:
			if bool(r["finished"]):
				car.set_controls(0.0, 0.55, 0.0, false, false)
			else:
				_drive_ai(r, player_progress)


func _drive_ai(r: Dictionary, player_progress: float) -> void:
	var car: ArcadeCar = r["car"] as ArcadeCar
	var n := _huandao.samples.size()
	var wp := int(r["wp"])
	var look_steps := clampi(int(car.current_speed_mps * 0.34), 6, 18)
	var look_idx := mini(wp + look_steps, n - 1)
	var lane := float(r["lane"])
	var target_pos := _huandao.get_sample_pos(look_idx) + _huandao.get_sample_right(look_idx) * lane
	var to_target := target_pos - car.global_position
	to_target.y = 0.0
	if to_target.length_squared() < 1.0:
		car.set_controls(0.82, 0.0, 0.0, false, false)
		return
	var dir := to_target.normalized()
	var fwd := car.get_forward_dir()
	var cross_y := fwd.cross(dir).y
	var dot_val := fwd.dot(dir)
	var slip_deg := car.get_slip_angle_deg()
	var yaw_rate := car.get_yaw_rate()

	# Stability-aware AI steering (counter-steers + yaw damping; never blindly yanks handbrake!)
	var steer := cross_y * 2.1 - deg_to_rad(slip_deg) * 1.15 - yaw_rate * 0.16
	if dot_val < 0.0:
		steer = 1.0 if cross_y >= 0.0 else -1.0
	steer = clampf(steer, -1.0, 1.0)

	var base_skill := float(r["skill"])
	var gap_m := player_progress - float(r["score"])
	var rubber := clampf(gap_m * 0.0007, -0.10, 0.14)
	var throttle := clampf(base_skill + rubber, 0.68, 1.0)
	var brake := 0.0
	if absf(steer) > 0.42:
		throttle *= 0.62
	if absf(slip_deg) > 10.0:
		throttle *= 0.45
	if absf(cross_y) > 0.30 and car.displayed_kmh > 140.0:
		throttle = 0.0
		brake = 0.45
	if absf(cross_y) > 0.60 and car.displayed_kmh > 95.0:
		throttle = 0.0
		brake = 0.70
	var use_nitro := absf(steer) < 0.14 and absf(slip_deg) < 8.0 and gap_m > 25.0 and car.nitro_amount > 0.30
	car.set_controls(throttle, brake, steer, false, use_nitro)


func _spawn_racers() -> void:
	var player_id := GameState.selected_car_id
	var ai_ids := GameState.get_ai_car_ids(player_id, NUM_AI)
	var slots: Array[Dictionary] = [
		{"back": 8.0, "lane": -3.8},
		{"back": 14.0, "lane": 3.8},
		{"back": 20.0, "lane": -3.8},
		{"back": 26.0, "lane": 3.8},
	]
	var all_ids: Array[String] = []
	for id in ai_ids:
		all_ids.append(id)
	all_ids.append(player_id)

	var skills: Array[float] = [0.91, 0.87, 0.84]
	var lanes: Array[float] = [-3.8, 3.8, -1.2]

	for i in range(all_ids.size()):
		var cid := all_ids[i]
		var is_p := i == all_ids.size() - 1
		var slot: Dictionary = slots[mini(i, slots.size() - 1)]
		var xf := _huandao.get_race_spawn_transform(float(slot["back"]), float(slot["lane"]))

		var car := ArcadeCar.new()
		car.name = "PlayerCar" if is_p else ("AICar_%d" % i)
		add_child(car)
		car.setup(cid, is_p)
		car.use_external_input = not is_p
		car.controls_locked = true
		car.reset_to_transform(xf)

		var wp := _huandao.get_closest_sample_index(xf.origin, HuandaoTrackBuilder.START_SAMPLE_IDX, 24)
		var s_m := _huandao.get_sample_distance(wp)
		(
			_racers
			. append(
				{
					"car": car,
					"is_player": is_p,
					"wp": wp,
					"s_m": s_m,
					"score": s_m - float(i) * 0.01,
					"finished": false,
					"finish_order": 0,
					"skill": skills[i % skills.size()],
					"lane": lanes[i % lanes.size()],
				}
			)
		)
		if is_p:
			_player_car = car
			# NFS:MW (2005) default: manual throttle (press T anytime for auto-accelerate).
			_player_car.auto_accelerate = false
			_world.update_streaming(xf.origin)
			_camera.set_target(car)
			var meta := GameState.get_car_by_id(cid)
			_car_label.text = str(meta.get("name", cid))


func _reset_player_to_track() -> void:
	if _player_car == null:
		return
	var hint := HuandaoTrackBuilder.START_SAMPLE_IDX
	for r in _racers:
		if bool(r["is_player"]):
			hint = int(r["wp"])
			break
	var wp := _huandao.get_closest_sample_index(_player_car.global_position, hint, 40)
	var xf := _huandao.get_sample_transform(wp)
	_player_car.reset_to_transform(xf)
	_world.update_streaming(xf.origin)
	_camera.snap_immediately()


func _compute_player_rank() -> int:
	var p_score := 0.0
	for r in _racers:
		if bool(r["is_player"]):
			p_score = float(r["score"])
			break
	var rank := 1
	for r in _racers:
		if not bool(r["is_player"]) and float(r["score"]) > p_score:
			rank += 1
	return rank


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
	var show_touch := _touch_user_enabled and not _race_finished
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
	if _wrong_way_label != null:
		_wrong_way_label.offset_top = 186.0 if touch_on else 72.0
		_wrong_way_label.offset_bottom = 232.0 if touch_on else 118.0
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


func _finish_race() -> void:
	_race_finished = true
	_sync_touch_controls()
	var rank := _compute_player_rank()
	AudioManager.play_finish(rank == 1)
	_player_car.controls_locked = true
	_finish_panel.visible = true
	_finish_rank_label.text = "第 %d 名 / %d" % [rank, _racers.size()]
	_finish_time_label.text = (
		"总用时 %s  ·  厦门环岛冲刺 %.2f km"
		% [_format_time(_race_elapsed), _race_length_m / 1000.0]
	)


func _update_hud(delta: float) -> void:
	if _player_car == null:
		return
	var rank := _compute_player_rank()
	if rank != _last_hud_rank:
		_last_hud_rank = rank
		_rank_label.text = "%d / %d" % [rank, _racers.size()]

	var p_wp := HuandaoTrackBuilder.START_SAMPLE_IDX
	var p_s := _start_s
	for r in _racers:
		if bool(r["is_player"]):
			p_wp = int(r["wp"])
			p_s = float(r["s_m"])
			break

	_hud_text_accum += delta
	if _hud_text_accum >= 0.08:
		_hud_text_accum = 0.0
		var driven_m := clampf(p_s - _start_s, 0.0, _race_length_m)
		var pct := clampf((driven_m / _race_length_m) * 100.0, 0.0, 100.0)
		var sec_label := str((_huandao.samples[clampi(p_wp, 0, _huandao.samples.size() - 1)] as Dictionary).get("label", "环岛干道"))
		var lap_txt := "进度 %.0f%% · %.2f / %.2f km" % [pct, driven_m / 1000.0, _race_length_m / 1000.0]
		if lap_txt != _last_hud_lap_txt:
			_last_hud_lap_txt = lap_txt
			_lap_label.text = lap_txt
		var time_txt := "%s · %s · %d FPS" % [_format_time(_race_elapsed), sec_label, Engine.get_frames_per_second()]
		if time_txt != _last_hud_time_txt:
			_last_hud_time_txt = time_txt
			_time_label.text = time_txt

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

	# Wrong way indicator
	var track_fwd := _huandao.get_sample_fwd(p_wp)
	var going_wrong := (
		_player_car.get_forward_dir().dot(track_fwd) < -0.35 and _player_car.current_speed_mps > 3.0
	)
	_wrong_way_label.visible = going_wrong and not _race_finished

	var markers: Array[Dictionary] = []
	for r in _racers:
		var c: ArcadeCar = r["car"] as ArcadeCar
		var is_p := bool(r["is_player"])
		var m := {
			"pos": Vector2(c.global_position.x, c.global_position.z),
			"color": Color(0.98, 0.50, 0.14, 1.0) if is_p else Color(0.42, 0.80, 1.0, 0.95),
			"size": 5.5 if is_p else 4.2,
		}
		if is_p:
			m["heading"] = c.rotation.y
		markers.append(m)
	_minimap.set_markers(markers)


func _format_time(sec: float) -> String:
	var mins := int(sec / 60.0)
	var rem := fmod(sec, 60.0)
	return "%02d:%04.1f" % [mins, rem]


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
