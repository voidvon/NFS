extends Node3D

const MIN_TOTAL_RACERS: int = 5
const NUM_AI: int = 5
const COUNTDOWN_SECONDS: float = 3.2
const TIME_TRIAL_LIMIT_SECONDS: float = 180.0

var _world: XiamenWorldManager
var _huandao: HuandaoTrackBuilder
var _env_bundle: Dictionary = {}
var _player_car: ArcadeCar
var _camera: ChaseCamera
var _pause_overlay: PauseOverlay
var _touch_controls: TouchControls
var _touch_user_enabled: bool = false
var _racers: Array[Dictionary] = []

var _is_time_trial: bool = false
var _time_trial_remaining: float = TIME_TRIAL_LIMIT_SECONDS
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
var _hud_area_accum: float = 1.0
var _last_area_name: String = "演武大桥"
var _time_hours: float = XiamenTimeOfDay.HOUR_DAY
var _tod_update_accum: float = 0.0

@onready var _hud: RacingHud = $HUD/RacingHud
@onready var _center_banner: Label = $HUD/CenterBanner
@onready var _wrong_way_label: Label = $HUD/WrongWayLabel
@onready var _finish_panel: Control = $HUD/FinishOverlay
@onready var _finish_rank_label: Label = $HUD/FinishOverlay/Center/Panel/VBox/RankResult
@onready var _finish_time_label: Label = $HUD/FinishOverlay/Center/Panel/VBox/TimeResult
@onready var _retry_btn: Button = $HUD/FinishOverlay/Center/Panel/VBox/Buttons/RetryBtn
@onready var _roam_btn: Button = $HUD/FinishOverlay/Center/Panel/VBox/Buttons/RoamBtn
@onready var _home_btn: Button = $HUD/FinishOverlay/Center/Panel/VBox/Buttons/HomeBtn


func _ready() -> void:
	_is_time_trial = GameState.current_race_mode == GameState.RACE_MODE_TIME_TRIAL
	_time_trial_remaining = TIME_TRIAL_LIMIT_SECONDS

	if not LoadingOverlay.is_showing():
		LoadingOverlay.show_loading(
			"厦门环岛计时赛" if _is_time_trial else "厦门环岛冲刺赛",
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
	await _huandao.preload_track_assets_async()
	if not is_inside_tree():
		return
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
	var ai_count := maxi(NUM_AI, MIN_TOTAL_RACERS - 1)
	var ai_ids := GameState.get_ai_car_ids(player_id, ai_count)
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
		func(p: float) -> void: LoadingOverlay.set_progress(lerpf(0.89, 0.95, p), "正在准备引擎音效与环境声…")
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

	# Rank is shown in all races; Countdown is shown ONLY in Time Trial mode.
	_hud.configure_mode(true, _is_time_trial)
	_hud.update_countdown(_time_trial_remaining)

	var start_xf := _huandao.get_start_transform()
	_hud.minimap.load_xiamen_overview(_world.overview)
	_hud.minimap.main_track_polyline = _huandao.route_polyline_2d
	_hud.minimap.home_pos = Vector2(start_xf.origin.x, start_xf.origin.z)
	_hud.minimap.radar_radius = 240.0

	_camera = ChaseCamera.new()
	add_child(_camera)
	_camera.far = 950.0 if (OS.has_feature("android") or OS.has_feature("ios")) else 1450.0

	_pause_overlay = PauseOverlay.new()
	_pause_overlay.restart_label = "重新开始本场赛事"
	_pause_overlay.restart_requested.connect(_restart_current_mode)
	add_child(_pause_overlay)

	_hud.pause_pressed.connect(_pause_overlay.open)
	_retry_btn.pressed.connect(_restart_current_mode)
	_roam_btn.pressed.connect(GameState.go_free_roam)
	_home_btn.pressed.connect(GameState.go_home)
	_finish_panel.visible = false
	_wrong_way_label.visible = false

	_spawn_racers()

	_touch_controls = TouchControls.new()
	add_child(_touch_controls)
	_pause_overlay.bind_touch_controls(_touch_controls)
	if _player_car != null:
		_touch_controls.bind_car(_player_car)
	if not GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.connect(_sync_touch_controls)
	_sync_touch_controls()

	if not GameState.time_of_day_changed.is_connected(_on_time_mode_changed):
		GameState.time_of_day_changed.connect(_on_time_mode_changed)
	_on_time_mode_changed(GameState.time_of_day)

	AudioManager.play_music_mode("drive")
	if _player_car != null:
		AudioManager.attach_player_car(_player_car, GameState.selected_car_id)
	_update_hud(0.0)
	_countdown_timer = COUNTDOWN_SECONDS
	_scene_ready = true

	await get_tree().process_frame
	if is_inside_tree():
		LoadingOverlay.finish_and_hide(0.10)


func _restart_current_mode() -> void:
	if _is_time_trial:
		GameState.go_time_trial()
	else:
		GameState.go_race()


func _unhandled_input(event: InputEvent) -> void:
	if not _scene_ready or _race_finished:
		return
	if event.is_action_pressed("game_pause"):
		_pause_overlay.toggle()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_V:
		_toggle_touch_controls()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_N:
		GameState.cycle_time_of_day()
	elif event.is_action_pressed("drive_camera"):
		_camera.cycle_view()
	elif event.is_action_pressed("drive_auto_accel") and _player_car != null:
		_player_car.auto_accelerate = not _player_car.auto_accelerate
	elif event.is_action_pressed("drive_reset") and _race_started:
		_reset_player_to_track()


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
		if _is_time_trial:
			_time_trial_remaining = maxf(_time_trial_remaining - delta, 0.0)
			if _time_trial_remaining <= 0.0:
				_finish_race(true)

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
					_finish_race(false)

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

	var steer := cross_y * 1.45 - deg_to_rad(slip_deg) * 0.85 - yaw_rate * 0.18
	if dot_val < 0.0:
		steer = 0.65 if cross_y >= 0.0 else -0.65
	steer = clampf(steer, -0.75, 0.75)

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
	var use_nitro := (
		absf(steer) < 0.14 and absf(slip_deg) < 8.0 and gap_m > 25.0 and car.nitro_amount > 0.30
	)
	car.set_controls(throttle, brake, steer, false, use_nitro)


func _spawn_racers() -> void:
	var player_id := GameState.selected_car_id
	var ai_count := maxi(NUM_AI, MIN_TOTAL_RACERS - 1)
	var ai_ids := GameState.get_ai_car_ids(player_id, ai_count)
	var slots: Array[Dictionary] = [
		{"back": 8.0, "lane": -3.8},
		{"back": 14.0, "lane": 3.8},
		{"back": 20.0, "lane": -3.8},
		{"back": 26.0, "lane": 3.8},
		{"back": 32.0, "lane": -3.8},
		{"back": 38.0, "lane": 3.8},
	]
	var all_ids: Array[String] = []
	for id in ai_ids:
		all_ids.append(id)
	all_ids.append(player_id)

	var skills: Array[float] = [0.92, 0.89, 0.86, 0.83, 0.80]
	var lanes: Array[float] = [-3.8, 3.8, -1.6, 1.6, -3.2]

	for i in range(all_ids.size()):
		var cid := all_ids[i]
		var is_p := i == all_ids.size() - 1
		var slot: Dictionary = slots[mini(i, slots.size() - 1)]
		var xf := _huandao.get_race_spawn_transform(float(slot["back"]), float(slot["lane"]))

		var car := ArcadeCar.new()
		car.name = "PlayerCar" if is_p else ("AICar_%d" % i)
		add_child(car)
		car.setup(cid, is_p)
		car.set_track_builder(_huandao)
		car.use_external_input = not is_p
		car.controls_locked = true
		car.reset_to_transform(xf)

		var wp := _huandao.get_closest_sample_index(
			xf.origin, HuandaoTrackBuilder.START_SAMPLE_IDX, 24
		)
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
			_player_car.auto_accelerate = false
			_world.update_streaming(xf.origin)
			_camera.set_target(car)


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
	if GameState.time_of_day_changed.is_connected(_on_time_mode_changed):
		GameState.time_of_day_changed.disconnect(_on_time_mode_changed)


func _on_time_mode_changed(_mode: String) -> void:
	_time_hours = GameState.get_active_time_hours()
	_tod_update_accum = 0.0
	_apply_time_hours(_time_hours)


func _apply_time_hours(hours: float) -> void:
	var cars: Array = []
	for r in _racers:
		var c := r.get("car") as ArcadeCar
		if c != null:
			cars.append(c)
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
	var show_touch := _touch_user_enabled and not _race_finished
	if _touch_controls != null:
		_touch_controls.set_touch_visible(show_touch)


func _finish_race(timed_out: bool = false) -> void:
	_race_finished = true
	_sync_touch_controls()
	var rank := _compute_player_rank()
	AudioManager.play_finish(not timed_out and rank == 1)
	_player_car.controls_locked = true
	_finish_panel.visible = true
	if timed_out:
		_finish_rank_label.text = "倒计时结束"
		_finish_time_label.text = "未能在限定时间内完赛 · 厦门环岛计时赛"
	else:
		_finish_rank_label.text = "第 %d 名 / %d" % [rank, _racers.size()]
		_finish_time_label.text = (
			"总用时 %s  ·  厦门环岛冲刺 %.2f km" % [_format_time(_race_elapsed), _race_length_m / 1000.0]
		)


func _update_hud(delta: float) -> void:
	if _player_car == null or _hud == null:
		return
	var rank := _compute_player_rank()
	_hud.update_race_info(rank, _racers.size(), 1, 1)

	var p_wp := HuandaoTrackBuilder.START_SAMPLE_IDX
	for r in _racers:
		if bool(r["is_player"]):
			p_wp = int(r["wp"])
			break

	_hud_area_accum += delta
	if _hud_area_accum >= 0.12:
		_hud_area_accum = 0.0
		if not _huandao.samples.is_empty():
			_last_area_name = str(
				(_huandao.samples[clampi(p_wp, 0, _huandao.samples.size() - 1)] as Dictionary).get(
					"label", "环岛干道"
				)
			)

	_hud.update_telemetry(
		_player_car.displayed_kmh,
		_player_car.nitro_amount,
		_player_car.is_boosting,
		_last_area_name
	)
	if _is_time_trial:
		_hud.update_countdown(_time_trial_remaining)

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
			"color": Color(1.0, 0.84, 0.22, 1.0) if is_p else Color(0.92, 0.96, 1.0, 0.96),
			"size": 5.5 if is_p else 5.0,
		}
		if is_p:
			m["heading"] = c.rotation.y
		markers.append(m)
	_hud.minimap.set_markers(markers)


func _format_time(sec: float) -> String:
	var mins := int(sec / 60.0)
	var rem := fmod(sec, 60.0)
	return "%02d:%04.1f" % [mins, rem]


func _setup_environment() -> void:
	_time_hours = GameState.get_active_time_hours()
	_env_bundle = XiamenTimeOfDay.create_environment_at_hour(self, _time_hours)
