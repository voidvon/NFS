extends Node3D

const MapStream := preload("res://scripts/xiamen_stream.gd")
const RainFxScript := preload("res://scripts/rain_fx_controller.gd")
const WebDriveWarmup := preload("res://scripts/web_drive_warmup.gd")
const CarCollisionSolverScript := preload("res://scripts/car_collision_solver.gd")

const MIN_TOTAL_RACERS: int = 5
const NUM_AI: int = 5
const COUNTDOWN_SECONDS: float = 3.0
const COUNTDOWN_PREROLL: float = 0.28
const COUNTDOWN_GO_HOLD: float = 1.05
const TIME_TRIAL_LIMIT_SECONDS: float = 180.0
const FINISH_MIN_CLOSEUP_SEC: float = 2.65
const FINISH_STOP_HOLD_SEC: float = 0.85
const FINISH_MAX_SEQUENCE_SEC: float = 4.20
const FINISH_SAFE_END_MARGIN_M: float = 5.5

var _world: XiamenWorldManager = null
var _huandao: HuandaoTrackBuilder
var _env_bundle: Dictionary = {}
var _player_car: ArcadeCar
var _car_collision_solver: Node = null
var _camera: ChaseCamera
var _rain_fx: Node3D = null
var _pause_overlay: PauseOverlay
var _finish_overlay: FinishOverlay
var _touch_controls: TouchControls
var _touch_user_enabled: bool = false
var _racers: Array[Dictionary] = []

var _stage: Dictionary = {}
var _stage_id: String = "stage_01"
var _stage_banner: String = "01 · 鹭岛山海赛"
var _stage_dynamic_time: bool = false
var _user_overrode_time: bool = false
var _is_time_trial: bool = false
var _time_trial_remaining: float = TIME_TRIAL_LIMIT_SECONDS
var _countdown_timer: float = COUNTDOWN_SECONDS
var _last_countdown_digit: int = -1
var _race_started: bool = false
var _race_finished: bool = false
var _finish_seq_active: bool = false
var _finish_seq_elapsed: float = 0.0
var _finish_seq_stopped_t: float = 0.0
var _finish_timed_out: bool = false
var _finish_pending_info: Dictionary = {}
var _race_elapsed: float = 0.0
var _start_idx: int = 0
var _finish_idx: int = 0
var _start_s: float = 0.0
var _finish_s: float = 1.0
var _race_length_m: float = 1.0
var _finish_counter: int = 0
var _physics_delta: float = 0.0167
var _scene_ready: bool = false
var _hud_area_accum: float = 1.0
var _last_area_name: String = "鹭江初试"
var _time_hours: float = XiamenTimeOfDay.HOUR_DAY
var _tod_update_accum: float = 0.0
var _rain_intensity: float = 0.0
var _user_overrode_rain: bool = false
var _ai_sample_radius: PackedFloat32Array = PackedFloat32Array()
var _ai_sample_turn_sign: PackedFloat32Array = PackedFloat32Array()
var _stage_difficulty: int = 3
var _ai_profile: Dictionary = {}

@onready var _hud: RacingHud = $HUD/RacingHud
@onready var _wrong_way_label: Label = $HUD/WrongWayLabel


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	get_tree().physics_interpolation = true
	GameState.apply_graphics_settings_to_viewport(get_viewport(), false)
	_touch_user_enabled = GameState.is_mobile_platform()
	_stage = GameState.get_selected_race_stage()
	_stage_id = str(_stage.get("id", "stage_01"))
	_stage_dynamic_time = str(_stage.get("time_mode", "fixed")) == "dynamic"
	_user_overrode_time = false
	_rain_intensity = clampf(float(_stage.get("rain_intensity", 0.0)), 0.0, 1.0)
	_user_overrode_rain = false
	_is_time_trial = (
		GameState.current_race_mode == GameState.RACE_MODE_TIME_TRIAL
		or GameState.is_stage_time_trial(_stage)
	)
	_time_trial_remaining = GameState.get_stage_time_limit(_stage, TIME_TRIAL_LIMIT_SECONDS)
	_stage_banner = "%s · %s" % [
		str(_stage.get("index_str", "01")),
		str(_stage.get("hero_title", "鹭岛山海赛")),
	]
	var stage_banner := _stage_banner

	if not LoadingOverlay.is_showing():
		LoadingOverlay.show_loading(
			stage_banner,
			"正在初始化天空与光照环境…",
			0.08,
			"提示：行驶充氮，漂移和腾空落地可额外补氮 · 按 Shift 释放氮气 · 按 R 复位赛道"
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

	LoadingOverlay.set_progress(0.50, "正在构建 %s 完整公路…" % stage_banner)
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_huandao = HuandaoTrackBuilder.new()
	_huandao.name = "StageHighwayTrack"
	add_child(_huandao)
	await _huandao.preload_track_assets_async()
	if not is_inside_tree():
		return
	_huandao.build_stage_track(_stage_id, false)
	if not _is_time_trial and GameState.is_stage_time_trial(_huandao.stage_meta):
		_is_time_trial = true
		_time_trial_remaining = GameState.get_stage_time_limit(
			_huandao.stage_meta, _time_trial_remaining
		)

	LoadingOverlay.set_progress(0.54, "正在对齐厦门岛地形、海景与地标…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_world = XiamenWorldManager.new()
	_world.excluded_way_ids = _huandao.excluded_way_ids
	_world.set_track_builder(_huandao)
	add_child(_world)
	await _world.preload_scatter_assets_async(
		func(p: float) -> void:
			LoadingOverlay.set_progress(lerpf(0.54, 0.62, p), "正在异步加载植被、山石与海港地标…")
	)
	if not is_inside_tree():
		return
	var world_ready := await _world.build_world_async(
		func(p: float, msg: String) -> void:
			LoadingOverlay.set_progress(lerpf(0.62, 0.74, p), msg)
	)
	if not is_inside_tree():
		return
	if not world_ready:
		await MapStream.return_on_error(self)
		return

	var player_id := GameState.selected_car_id
	_stage_difficulty = clampi(int(_stage.get("difficulty", 3)), 1, 5)
	_ai_profile = _get_ai_difficulty_profile(_stage_difficulty)
	var ai_count := maxi(NUM_AI, MIN_TOTAL_RACERS - 1)
	var ai_ids := GameState.get_ai_car_ids(player_id, ai_count, _stage_difficulty)
	var all_ids: Array[String] = []
	for id in ai_ids:
		all_ids.append(id)
	all_ids.append(player_id)

	LoadingOverlay.set_progress(0.75, "正在异步加载赛车模型…")
	await GameState.preload_cars_async(
		all_ids,
		func(p: float, idx: int, total: int, short_name: String) -> void:
			var label := (
				"正在异步加载赛车模型 (%d/%d) · %s" % [mini(idx + 1, total), total, short_name]
				if not short_name.is_empty()
				else "赛车模型加载完成"
			)
			LoadingOverlay.set_progress(lerpf(0.75, 0.88, p), label)
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.88, "正在准备引擎音效与环境声…")
	await AudioManager.preload_drive_audio_async(
		player_id,
		func(p: float) -> void: LoadingOverlay.set_progress(lerpf(0.88, 0.95, p), "正在准备引擎音效与环境声…")
	)
	if not is_inside_tree():
		return

	LoadingOverlay.set_progress(0.96, "正在摆放发车格与小地图…")
	await get_tree().process_frame
	if not is_inside_tree():
		return

	_start_idx = _huandao.get_start_sample_index()
	_finish_idx = _huandao.get_finish_sample_index()
	_start_s = _huandao.get_sample_distance(_start_idx)
	_finish_s = _huandao.get_sample_distance(_finish_idx)
	_race_length_m = maxf(_finish_s - _start_s, 1.0)
	_last_area_name = str(_stage.get("card_title", "鹭岛赛道"))
	_build_ai_corner_profile()

	# Rank is shown in all races; Top-right shows Countdown in Time Trial, or Progress % otherwise.
	_hud.configure_mode(true, _is_time_trial, not _is_time_trial)
	if _is_time_trial:
		_hud.update_countdown(_time_trial_remaining)
	else:
		_hud.update_progress(0.0, false)

	var start_xf := _huandao.get_start_transform()
	_hud.minimap.load_xiamen_overview(_world.overview)
	_hud.minimap.main_track_polyline = _huandao.route_polyline_2d
	_hud.minimap.home_pos = Vector2(start_xf.origin.x, start_xf.origin.z)
	_hud.minimap.radar_radius = HudMinimap.DEFAULT_FLOATING_RADAR_RADIUS

	_camera = ChaseCamera.new()
	add_child(_camera)
	_apply_graphics_quality()

	_pause_overlay = PauseOverlay.new()
	_pause_overlay.subtitle_text = "RACE PAUSED · %s" % stage_banner
	_pause_overlay.restart_label = "重新开始本场赛事"
	_pause_overlay.restart_subtitle = "RESTART RACE · 重新发车"
	(
		_pause_overlay
		. set_shortcuts(
			[
				{"key": "WASD", "label": "驾驶"},
				{"key": "Space", "label": "漂移"},
				{"key": "Shift", "label": "氮气"},
				{"key": "M", "label": "全岛地图"},
				{"key": "C", "label": "视角"},
				{"key": "R", "label": "复位"},
				{"key": "N", "label": "时段"},
				{"key": "Y", "label": "晴/雨"},
				{"key": "ESC", "label": "继续"},
			]
		)
	)
	_pause_overlay.restart_requested.connect(_restart_current_mode)
	_pause_overlay.opened.connect(_sync_touch_controls)
	_pause_overlay.resumed.connect(_sync_touch_controls)
	add_child(_pause_overlay)
	_pause_overlay.full_map.setup_map(_hud.minimap, _huandao)
	_pause_overlay.bind_hud_nodes([_hud, _wrong_way_label])

	_hud.pause_pressed.connect(_on_pause_pressed)

	_finish_overlay = FinishOverlay.new()
	_finish_overlay.retry_requested.connect(_restart_current_mode)
	_finish_overlay.stages_requested.connect(GameState.go_race_select)
	_finish_overlay.home_requested.connect(GameState.go_home)
	add_child(_finish_overlay)
	_finish_overlay.bind_hud_nodes([_hud, _wrong_way_label])
	_wrong_way_label.visible = false

	_spawn_racers()

	_rain_fx = RainFxScript.new()
	_rain_fx.name = "RainFxController"
	add_child(_rain_fx)
	_rain_fx.setup(_camera, _player_car, _huandao)
	_rain_fx.set_rain_intensity(_rain_intensity)
	_apply_graphics_quality()

	_touch_controls = TouchControls.new()
	add_child(_touch_controls)
	_pause_overlay.bind_touch_controls(_touch_controls)
	if _player_car != null:
		_touch_controls.bind_car(_player_car)
		_player_car.wreck_state_changed.connect(_sync_touch_controls)
	if not GameState.mobile_controls_changed.is_connected(_sync_touch_controls):
		GameState.mobile_controls_changed.connect(_sync_touch_controls)
	_sync_touch_controls()

	if not GameState.time_of_day_changed.is_connected(_on_time_mode_changed):
		GameState.time_of_day_changed.connect(_on_time_mode_changed)
	if not GameState.graphics_quality_changed.is_connected(_on_graphics_quality_changed):
		GameState.graphics_quality_changed.connect(_on_graphics_quality_changed)
	_apply_time_hours(_time_hours)

	if OS.has_feature("web"):
		await WebDriveWarmup.run(_world, _huandao, _player_car, _camera, _hud)
		if not is_inside_tree():
			return

	AudioManager.play_music_mode("drive")
	if _player_car != null:
		AudioManager.attach_player_car(_player_car, GameState.selected_car_id)
	AudioManager.set_countdown_ducking(true)
	_update_hud(0.0)
	_countdown_timer = COUNTDOWN_SECONDS + COUNTDOWN_PREROLL
	_last_countdown_digit = -1
	_scene_ready = true

	await get_tree().process_frame
	if is_inside_tree():
		LoadingOverlay.finish_and_hide(0.10)


func _restart_current_mode() -> void:
	if LoadingOverlay.is_showing() or GameState.is_transition_in_progress():
		return
	if _scene_ready and _huandao != null and not _racers.is_empty():
		LoadingOverlay.play_quick_wipe(
			"RESTART RACE · 重新发车",
			_stage_banner,
			"发车格重置 · 全员就位",
			_perform_in_place_restart
		)
		return
	if _is_time_trial:
		GameState.go_time_trial()
	else:
		GameState.go_race()


func _perform_in_place_restart() -> void:
	if _pause_overlay != null:
		_pause_overlay.close_instant_for_restart()
	if _finish_overlay != null:
		_finish_overlay.close_instant()
	get_tree().paused = false

	_race_started = false
	_race_finished = false
	_finish_seq_active = false
	_finish_seq_elapsed = 0.0
	_finish_seq_stopped_t = 0.0
	_finish_timed_out = false
	_finish_pending_info.clear()
	_race_elapsed = 0.0
	_finish_counter = 0
	_time_trial_remaining = GameState.get_stage_time_limit(_stage, TIME_TRIAL_LIMIT_SECONDS)
	_countdown_timer = COUNTDOWN_SECONDS + COUNTDOWN_PREROLL
	_last_countdown_digit = -1
	_hud_area_accum = 1.0
	if _wrong_way_label != null:
		_wrong_way_label.visible = false

	if not _user_overrode_time:
		_time_hours = float(_stage.get("time_hours", GameState.get_active_time_hours()))
		_tod_update_accum = 0.0
	if not _user_overrode_rain:
		_rain_intensity = clampf(float(_stage.get("rain_intensity", 0.0)), 0.0, 1.0)
	_apply_time_hours(_time_hours)
	if _huandao != null:
		_huandao.reset_obstacles()

	for i in range(_racers.size()):
		var r: Dictionary = _racers[i]
		var car := r["car"] as ArcadeCar
		var xf := r["spawn_xf"] as Transform3D
		var is_p := bool(r["is_player"])
		if car != null:
			car.reset_to_transform(xf)
			car.set_finish_auto_brake(false)
			car.use_external_input = not is_p
			car.nitro_amount = 0.0
			car.controls_locked = true
			car.configure_start_grid(true, i)
			car.start_countdown_sec = _countdown_timer
			car.set_ai_pace_scales(1.0, 1.0)
			car.set_controls(0.0, 0.0, 0.0, false, false)
		var wp := _huandao.get_closest_sample_index(xf.origin, _start_idx, 24)
		var s_m := _huandao.get_sample_distance(wp)
		r["wp"] = wp
		r["s_m"] = s_m
		r["score"] = s_m - float(i) * 0.01
		r["finished"] = false
		r["finish_order"] = 0
		r["dyn_lane"] = float(r.get("lane", 0.0))
		r["nitro_burst_t"] = 0.0
		r["nitro_cd"] = 0.0
		r["stuck_t"] = 0.0
		r["launch_delay"] = 0.0 if is_p else (0.03 + 0.024 * float((i * 3 + 1) % 5))

	if _player_car != null and _world != null:
		_world.update_streaming(_player_car.global_position)
	if _camera != null:
		_camera.exit_finish_closeup()
		_camera.snap_immediately()
	if _hud != null:
		_hud.set_pause_button_enabled(true)
		_hud.configure_mode(true, _is_time_trial, not _is_time_trial)
		if _is_time_trial:
			_hud.update_countdown(_time_trial_remaining)
		else:
			_hud.update_progress(0.0, false)
		_hud.update_start_lights(_countdown_timer)
	_sync_touch_controls()
	AudioManager.play_music_mode("drive")
	AudioManager.set_countdown_ducking(true)
	_update_hud(1.0)


func _unhandled_input(event: InputEvent) -> void:
	if not _scene_ready or _race_finished:
		return
	if event.is_action_pressed("game_pause"):
		_pause_overlay.toggle()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M:
		_pause_overlay.open_map()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_V:
		_toggle_touch_controls()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_N:
		GameState.cycle_time_of_day()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_Y:
		_toggle_rain_weather()
	elif event.is_action_pressed("drive_camera"):
		_camera.cycle_view()
	elif event.is_action_pressed("drive_auto_accel") and _player_car != null:
		_player_car.auto_accelerate = not _player_car.auto_accelerate
		if not _touch_user_enabled:
			GameState.set_desktop_auto_accelerate(_player_car.auto_accelerate)
	elif event.is_action_pressed("drive_reset") and _race_started:
		_reset_player_to_track()


func _process(delta: float) -> void:
	if not _scene_ready:
		return
	var dynamic_active := (
		GameState.is_dynamic_time_mode() if _user_overrode_time else _stage_dynamic_time
	)
	if dynamic_active:
		# Stage 08 dynamic dusk->night flows smoothly (~1 game hour per 75s)
		var rate := XiamenTimeOfDay.DYNAMIC_HOURS_PER_SEC if _user_overrode_time else (1.0 / 75.0)
		_time_hours = fposmod(_time_hours + delta * rate, 24.0)
		if _user_overrode_time:
			GameState.dynamic_time_hours = _time_hours
		_tod_update_accum += delta
		if _tod_update_accum >= 0.05:
			_tod_update_accum = 0.0
			_apply_time_hours(_time_hours)
	if _player_car != null:
		if _world != null:
			_world.update_streaming(_player_car.global_position, _player_car.velocity)
		if not _race_finished and _player_car.wreck == null:
			var p_track_y := _get_racer_track_y(true)
			if _player_car.global_position.y < p_track_y - 14.0:
				_reset_player_to_track()

	if not _race_started:
		if LoadingOverlay.is_showing():
			for r in _racers:
				var car := r["car"] as ArcadeCar
				if car != null:
					car.start_countdown_sec = COUNTDOWN_SECONDS + COUNTDOWN_PREROLL
			return
		var cd_dt := minf(delta, 0.05)
		_countdown_timer -= cd_dt
		for r in _racers:
			var car := r["car"] as ArcadeCar
			if car != null:
				car.start_countdown_sec = _countdown_timer
		var p_rpm := _player_car.rpm_ratio if _player_car != null else 0.0
		var p_charge := _player_car.launch_charge if _player_car != null else 0.0
		var manual_hint := _player_car != null and not _player_car.auto_accelerate
		if _countdown_timer > COUNTDOWN_SECONDS:
			_hud.update_start_lights(_countdown_timer, p_rpm, p_charge, manual_hint, false)
		elif _countdown_timer > 0.0:
			_hud.update_start_lights(_countdown_timer, p_rpm, p_charge, manual_hint, false)
			var digit := clampi(int(ceil(_countdown_timer)), 1, 3)
			if digit != _last_countdown_digit:
				_last_countdown_digit = digit
				AudioManager.play_countdown_step(digit)
		else:
			_race_started = true
			AudioManager.set_countdown_ducking(false)
			AudioManager.play_countdown_step(0)
			for r in _racers:
				var car := r["car"] as ArcadeCar
				if car == null:
					continue
				if bool(r["is_player"]) or float(r.get("launch_delay", 0.0)) <= 0.001:
					car.trigger_grid_launch()
					r["launch_delay"] = 0.0
			var boosted := _player_car != null and _player_car.launch_boost_triggered
			_hud.update_start_lights(_countdown_timer, p_rpm, p_charge, false, boosted)
	elif not _race_finished:
		if _countdown_timer > -COUNTDOWN_GO_HOLD:
			_countdown_timer -= minf(delta, 0.05)
			var boosted := _player_car != null and _player_car.launch_boost_triggered
			_hud.update_start_lights(_countdown_timer, 0.0, 0.0, false, boosted)
		_race_elapsed += delta
		if _is_time_trial:
			_time_trial_remaining = maxf(_time_trial_remaining - delta, 0.0)
			if _time_trial_remaining <= 0.0:
				_finish_race(true)
	elif _finish_seq_active:
		var fin_dt := minf(delta, 0.05)
		_finish_seq_elapsed += fin_dt
		if _player_car == null or _player_car.is_finish_stopped():
			_finish_seq_stopped_t += fin_dt
		else:
			_finish_seq_stopped_t = 0.0
		var ready_by_stop := (
			_finish_seq_elapsed >= FINISH_MIN_CLOSEUP_SEC
			and _finish_seq_stopped_t >= FINISH_STOP_HOLD_SEC
		)
		if ready_by_stop or _finish_seq_elapsed >= FINISH_MAX_SEQUENCE_SEC:
			_reveal_finish_overlay()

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
		if car.wreck != null:
			r["stuck_t"] = 0.0
			r["nitro_burst_t"] = 0.0
			continue
		var prev_wp := int(r["wp"])
		var cur_wp := _huandao.get_closest_sample_index(car.global_position, prev_wp, 36)
		r["wp"] = cur_wp

		if not bool(r["is_player"]):
			var road_y := _huandao.get_sample_pos(cur_wp).y
			if car.global_position.y < road_y - 14.0:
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

		if bool(r["is_player"]) and _race_finished:
			_drive_finish_autopilot(r, true)
		elif not bool(r["is_player"]) and _race_started:
			var l_delay := float(r.get("launch_delay", 0.0))
			if l_delay > 0.0:
				l_delay = maxf(0.0, l_delay - _physics_delta)
				r["launch_delay"] = l_delay
				if l_delay <= 0.0:
					car.trigger_grid_launch()
				else:
					car.start_countdown_sec = 0.0
					continue
			if bool(r["finished"]):
				_drive_finish_autopilot(r, false)
			elif _race_finished and _is_ai_close_behind_player(car, cur_wp):
				_drive_finish_autopilot(r, false)
			else:
				_drive_ai(r, player_progress)


func _get_ai_difficulty_profile(diff: int) -> Dictionary:
	match diff:
		1, 2:
			return {
				"skill_min": 0.86,
				"skill_max": 0.94,
				"lat_g": 33.5,
				"brake_a": 23.5,
				"rb_catch_accel": 1.10,
				"rb_catch_speed": 1.06,
				"rb_wait_accel": 0.87,
				"rb_wait_speed": 0.92,
			}
		3:
			return {
				"skill_min": 0.89,
				"skill_max": 0.97,
				"lat_g": 35.5,
				"brake_a": 25.0,
				"rb_catch_accel": 1.13,
				"rb_catch_speed": 1.08,
				"rb_wait_accel": 0.90,
				"rb_wait_speed": 0.94,
			}
		4:
			return {
				"skill_min": 0.92,
				"skill_max": 1.00,
				"lat_g": 37.2,
				"brake_a": 26.5,
				"rb_catch_accel": 1.16,
				"rb_catch_speed": 1.09,
				"rb_wait_accel": 0.92,
				"rb_wait_speed": 0.96,
			}
		_:
			return {
				"skill_min": 0.95,
				"skill_max": 1.03,
				"lat_g": 38.8,
				"brake_a": 27.5,
				"rb_catch_accel": 1.18,
				"rb_catch_speed": 1.10,
				"rb_wait_accel": 0.94,
				"rb_wait_speed": 0.97,
			}


func _build_ai_corner_profile() -> void:
	var n := _huandao.samples.size()
	_ai_sample_radius.resize(n)
	_ai_sample_turn_sign.resize(n)
	for i in range(n):
		var best_r := 1200.0
		for half_win in [2, 4]:
			var lo := maxi(0, i - half_win)
			var hi := mini(n - 1, i + half_win)
			if hi <= lo:
				continue
			var f_lo := _huandao.get_sample_fwd(lo)
			var f_hi := _huandao.get_sample_fwd(hi)
			var dtheta := acos(clampf(f_lo.dot(f_hi), -1.0, 1.0))
			if dtheta > 0.002:
				var span_m := maxf(
					_huandao.get_sample_distance(hi) - _huandao.get_sample_distance(lo), 4.0
				)
				best_r = minf(best_r, span_m / dtheta)
		_ai_sample_radius[i] = clampf(best_r, 12.0, 1200.0)

		var lo_s := maxi(0, i - 2)
		var hi_s := mini(n - 1, i + 3)
		var r_mid := _huandao.get_sample_right(i)
		var f_ahead := _huandao.get_sample_fwd(hi_s)
		var f_back := _huandao.get_sample_fwd(lo_s)
		var bend_lat := (f_ahead - f_back).dot(r_mid)
		_ai_sample_turn_sign[i] = clampf(bend_lat / 0.42, -1.0, 1.0)


func _drive_ai(r: Dictionary, player_progress: float) -> void:
	var car: ArcadeCar = r["car"] as ArcadeCar
	var n := _huandao.samples.size()
	if n < 4 or _ai_sample_radius.size() != n:
		car.set_controls(0.85, 0.0, 0.0, false, false)
		return

	var wp := clampi(int(r["wp"]), 0, n - 1)
	var cur_s := _huandao.get_sample_distance(wp)
	var base_skill := float(r["skill"])
	var kmh := car.displayed_kmh
	var v_world := car.current_speed_mps

	# 1. Racing-line apex biasing + clean lateral overtaking avoidance
	# Look ahead along variable-width 2/4/6-lane sections so AIs merge smoothly before lane drops
	var local_hw := _huandao.get_sample_half_width(wp)
	var min_hw_ahead := minf(
		local_hw,
		minf(
			_huandao.get_sample_half_width(mini(wp + 5, n - 1)),
			_huandao.get_sample_half_width(mini(wp + 11, n - 1))
		)
	)
	var safe_hw := maxf(min_hw_ahead - 2.15, 2.0)
	var base_lane := float(r["lane"])
	var apex_steps := clampi(int(roundf(clampf(v_world * 0.55, 16.0, 36.0) / 5.0)), 3, 8)
	var apex_idx := mini(wp + apex_steps, n - 1)
	var turn_sign := _ai_sample_turn_sign[apex_idx]
	var desired_lane := base_lane
	if absf(turn_sign) > 0.14:
		var apex_lane := turn_sign * safe_hw * 0.68
		desired_lane = lerpf(base_lane, apex_lane, clampf(absf(turn_sign) * 1.15, 0.0, 0.85))

	# Gentle separation from nearby cars slightly ahead so AIs overtake smoothly
	var car_pos := car.global_position
	var road_fwd := _huandao.get_sample_fwd(wp)
	var road_right := _huandao.get_sample_right(wp)
	for other_r in _racers:
		var other_car := other_r["car"] as ArcadeCar
		if other_car == car or other_car.ignores_car_contacts():
			continue
		var rel := other_car.global_position - car_pos
		var fwd_d := rel.dot(road_fwd)
		if fwd_d > -1.5 and fwd_d < 16.0:
			var lat_d := rel.dot(road_right)
			if absf(lat_d) < 3.0:
				var dodge := -2.8 if lat_d >= 0.0 else 2.8
				desired_lane += dodge * clampf(1.0 - absf(lat_d) / 3.0, 0.25, 1.0)
	desired_lane = clampf(desired_lane, -safe_hw, safe_hw)
	if _huandao.obstacles != null:
		var taper := _huandao.obstacles.get_taper_avoid_limit(cur_s, local_hw)
		if bool(taper.get("active", false)):
			var t_side: int = int(taper["side"])
			var t_lim: float = float(taper["limit"])
			if t_side > 0:
				desired_lane = minf(desired_lane, t_lim)
			else:
				desired_lane = maxf(desired_lane, -t_lim)
	var dyn_lane := move_toward(float(r.get("dyn_lane", base_lane)), desired_lane, 4.6 * _physics_delta)
	r["dyn_lane"] = dyn_lane

	# 2. NFS17-style short dynamic steering lookahead (14m..30m)
	var look_dist_m := clampf(v_world * 0.40, 14.0, 30.0)
	var look_steps := clampi(int(roundf(look_dist_m / 5.0)), 3, 7)
	var look_idx := mini(wp + look_steps, n - 1)
	var target_pos := (
		_huandao.get_sample_pos(look_idx) + _huandao.get_sample_right(look_idx) * dyn_lane
	)
	var to_target := target_pos - car_pos
	to_target.y = 0.0
	if to_target.length_squared() < 1.0:
		car.set_controls(0.92, 0.0, 0.0, false, false)
		return
	var dir := to_target.normalized()
	var fwd := car.get_forward_dir()
	var cross_y := fwd.cross(dir).y
	var dot_val := fwd.dot(dir)
	var slip_deg := car.get_slip_angle_deg()
	var yaw_rate := car.get_yaw_rate()

	var steer := cross_y * 2.15 - deg_to_rad(slip_deg) * 0.55 - yaw_rate * 0.14
	if dot_val < 0.0:
		steer = 0.90 if cross_y >= 0.0 else -0.90
	steer = clampf(steer, -0.95, 0.95)

	# 3. Physics-based curvature speed & kinematic braking planner
	var lat_g := float(_ai_profile.get("lat_g", 36.5)) * clampf(base_skill, 0.86, 1.08)
	var brake_a := float(_ai_profile.get("brake_a", 25.5)) * clampf(base_skill, 0.88, 1.08)
	var scan_steps := clampi(int(roundf(maxf(v_world * 2.2, 45.0) / 5.0)), 9, 24)
	var min_allowed_si := 120.0
	var near_min_r := 1200.0
	for k in range(1, scan_steps + 1):
		var idx := mini(wp + k, n - 1)
		var r_w := _ai_sample_radius[idx]
		if k <= 6 and r_w < near_min_r:
			near_min_r = r_w
		var v_corner_si := sqrt(ArcadeCar.WORLD_SPEED_DIVISOR * lat_g * r_w)
		var dist_m := maxf(_huandao.get_sample_distance(idx) - cur_s - 6.0, 0.0)
		var v_allowed_si := sqrt(
			v_corner_si * v_corner_si + 2.0 * brake_a * (dist_m * ArcadeCar.WORLD_SPEED_DIVISOR)
		)
		if v_allowed_si < min_allowed_si:
			min_allowed_si = v_allowed_si

	var target_kmh := min_allowed_si * 3.6
	var throttle := 1.0
	var brake := 0.0
	if kmh > target_kmh + 6.0:
		throttle = 0.0
		brake = clampf((kmh - target_kmh) / 46.0, 0.22, 0.96)
	elif kmh > target_kmh - 4.0:
		throttle = clampf((target_kmh + 6.0 - kmh) / 10.0, 0.28, 0.92)

	# Only intervene for genuine off-angle recoveries (no slowdowns on clean fast bends)
	if absf(cross_y) > 0.56 and kmh > 108.0:
		throttle = 0.0
		brake = maxf(brake, 0.62)
	elif absf(slip_deg) > 22.0 and kmh > 95.0:
		throttle *= 0.65

	# 4. NFS17-style bidirectional rubberbanding (smooth physical pace scaling, zero teleporting)
	var gap_m := player_progress - float(r["score"])
	var rel_gap := gap_m - float(r.get("target_gap_m", 0.0))
	var dist_to_finish := maxf(_finish_s - cur_s, 0.0)

	var base_accel := clampf(base_skill, 0.85, 1.06)
	var base_speed := clampf(0.94 + (base_skill - 0.90) * 0.55, 0.91, 1.04)
	var rb_catch_accel := float(_ai_profile.get("rb_catch_accel", 1.16))
	var rb_catch_speed := float(_ai_profile.get("rb_catch_speed", 1.09))
	var rb_wait_accel := float(_ai_profile.get("rb_wait_accel", 0.91))
	var rb_wait_speed := float(_ai_profile.get("rb_wait_speed", 0.94))

	var accel_scale := base_accel
	var speed_scale := base_speed
	if rel_gap > 14.0:
		var t_catch := clampf((rel_gap - 14.0) / 115.0, 0.0, 1.0)
		accel_scale = lerpf(base_accel, rb_catch_accel, t_catch)
		speed_scale = lerpf(base_speed, rb_catch_speed, t_catch)
	elif rel_gap < -38.0 and dist_to_finish > 360.0:
		var t_wait := clampf((-rel_gap - 38.0) / 150.0, 0.0, 1.0)
		accel_scale = lerpf(base_accel, rb_wait_accel, t_wait)
		speed_scale = lerpf(base_speed, rb_wait_speed, t_wait)
	car.set_ai_pace_scales(accel_scale, speed_scale)

	# Allow corner exits and passing moves, but cut immediately for braking or loss of grip.
	var prev_burst_t := float(r.get("nitro_burst_t", 0.0))
	var burst_t := maxf(prev_burst_t - _physics_delta, 0.0)
	var nitro_cd := maxf(float(r.get("nitro_cd", 0.0)) - _physics_delta, 0.0)
	var can_boost := (
		not _race_finished
		and brake < 0.01
		and throttle > 0.8
		and target_kmh > kmh + 8.0
		and absf(steer) < 0.42
		and absf(slip_deg) < 14.0
		and kmh > 75.0
	)
	if prev_burst_t > 0.0:
		if burst_t <= 0.0 or not can_boost or car.nitro_amount <= ArcadeCar.NITRO_MIN_AMOUNT:
			burst_t = 0.0
			nitro_cd = 1.6
	elif can_boost and near_min_r > 55.0 and nitro_cd <= 0.0:
		# Vary the charge target by slot so cars can attack in succession.
		var threshold := 0.18 + 0.025 * float(NUM_AI - int(r["grid_rank"]))
		if dist_to_finish < 360.0:
			threshold = 0.10
		elif rel_gap > 16.0:
			threshold -= 0.04
		if car.nitro_amount >= threshold:
			burst_t = 1.65
	r["nitro_burst_t"] = burst_t
	r["nitro_cd"] = nitro_cd
	car.set_controls(throttle, brake, steer, false, burst_t > 0.0)


func _spawn_racers() -> void:
	var player_id := GameState.selected_car_id
	var ai_count := maxi(NUM_AI, MIN_TOTAL_RACERS - 1)
	var ai_ids := GameState.get_ai_car_ids(player_id, ai_count, _stage_difficulty)
	var start_hw := _huandao.get_sample_half_width(_huandao.get_start_sample_index())
	var max_lane := clampf(start_hw - 2.5, 2.2, 4.2)
	var slots: Array[Dictionary] = [
		{"back": 8.0, "lane": -max_lane},
		{"back": 14.5, "lane": max_lane},
		{"back": 21.0, "lane": -max_lane},
		{"back": 27.5, "lane": max_lane},
		{"back": 34.0, "lane": -max_lane},
		{"back": 40.5, "lane": max_lane},
	]
	var all_ids: Array[String] = []
	for id in ai_ids:
		all_ids.append(id)
	all_ids.append(player_id)

	var skill_min := float(_ai_profile.get("skill_min", 0.90))
	var skill_max := float(_ai_profile.get("skill_max", 1.00))
	var lanes: Array[float] = [
		-max_lane * 0.72,
		max_lane * 0.72,
		-max_lane * 0.32,
		max_lane * 0.32,
		-max_lane * 0.55,
	]
	var target_gaps: Array[float] = [-16.0, 6.0, 26.0, 48.0, 72.0]

	var solver_cars: Array[ArcadeCar] = []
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
		car.configure_start_grid(true, i)
		solver_cars.append(car)

		var wp := _huandao.get_closest_sample_index(xf.origin, _start_idx, 24)
		var s_m := _huandao.get_sample_distance(wp)
		var t_skill := 1.0 - float(i) / float(maxi(ai_count - 1, 1))
		var ai_skill := lerpf(skill_min, skill_max, clampf(t_skill, 0.0, 1.0))
		var base_lane := lanes[i % lanes.size()]
		(
			_racers
			. append(
				{
					"car": car,
					"is_player": is_p,
					"spawn_xf": xf,
					"wp": wp,
					"s_m": s_m,
					"score": s_m - float(i) * 0.01,
					"finished": false,
					"finish_order": 0,
					"skill": ai_skill,
					"lane": base_lane,
					"dyn_lane": base_lane,
					"grid_rank": i + 1,
					"target_gap_m": target_gaps[mini(i, target_gaps.size() - 1)],
					"nitro_burst_t": 0.0,
					"nitro_cd": 0.0,
					"launch_delay": 0.0 if is_p else (0.03 + 0.024 * float((i * 3 + 1) % 5)),
				}
			)
		)
		if is_p:
			_player_car = car
			_player_car.auto_accelerate = _touch_user_enabled or GameState.desktop_auto_accelerate
			if _world != null:
				_world.update_streaming(xf.origin)
			_camera.set_target(car)
		else:
			_camera.add_opponent_airflow(car)

	if _car_collision_solver == null:
		_car_collision_solver = CarCollisionSolverScript.new()
		_car_collision_solver.name = "CarCollisionSolver"
		add_child(_car_collision_solver)
	_car_collision_solver.call("set_cars", solver_cars)


func _get_racer_track_y(for_player: bool) -> float:
	for r in _racers:
		if bool(r["is_player"]) == for_player:
			return _huandao.get_sample_pos(int(r["wp"])).y
	return _huandao.get_sample_pos(_start_idx).y


func _reset_player_to_track() -> void:
	if _player_car == null:
		return
	var hint := _start_idx
	for r in _racers:
		if bool(r["is_player"]):
			hint = int(r["wp"])
			break
	var wp := _huandao.get_closest_sample_index(_player_car.global_position, hint, 40)
	var xf := _huandao.get_sample_transform(wp)
	_player_car.reset_to_transform(xf)
	if _world != null:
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
	if AudioManager != null:
		AudioManager.set_countdown_ducking(false)
	if get_tree() != null:
		get_tree().physics_interpolation = false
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
		_camera.far = float(prof.get("camera_far", 1050.0))
	var q := GameState.graphics_quality
	var ripple_q := 0.0 if q == GameState.GRAPHICS_QUALITY_LOW else (
		0.52 if q == GameState.GRAPHICS_QUALITY_MEDIUM else 1.0
	)
	if _huandao != null and is_instance_valid(_huandao):
		_huandao.set_rain_ripple_quality(ripple_q)
	if _rain_fx != null and is_instance_valid(_rain_fx):
		_rain_fx.apply_graphics_quality(q)
	for r in _racers:
		var c := r.get("car") as ArcadeCar
		if c != null and is_instance_valid(c):
			var is_p := bool(r.get("is_player", false))
			var allow_spray := (
				q == GameState.GRAPHICS_QUALITY_HIGH
				or (q == GameState.GRAPHICS_QUALITY_MEDIUM and is_p)
			)
			c.set_rain_spray_enabled(allow_spray)
			var allow_smoke := (q != GameState.GRAPHICS_QUALITY_LOW) or is_p
			c.set_launch_smoke_enabled(allow_smoke)


func _toggle_rain_weather() -> void:
	_user_overrode_rain = true
	var default_rain := clampf(float(_stage.get("rain_intensity", 0.88)), 0.65, 1.0)
	_rain_intensity = 0.0 if _rain_intensity > 0.05 else default_rain
	_apply_time_hours(_time_hours)


func set_rain_intensity_override(intensity: float) -> void:
	_user_overrode_rain = true
	_rain_intensity = clampf(intensity, 0.0, 1.0)
	_apply_time_hours(_time_hours)


func _on_time_mode_changed(_mode: String) -> void:
	_user_overrode_time = true
	_time_hours = GameState.get_active_time_hours()
	_tod_update_accum = 0.0
	_apply_time_hours(_time_hours)


func _apply_time_hours(hours: float) -> void:
	var cars: Array = []
	for r in _racers:
		var c := r.get("car") as ArcadeCar
		if c != null:
			cars.append(c)
	var state := XiamenTimeOfDay.apply_time_to_scene(
		_env_bundle, hours, _world, _huandao, cars, _rain_intensity
	)
	if _rain_fx != null and is_instance_valid(_rain_fx):
		_rain_fx.set_rain_intensity(_rain_intensity)
		_rain_fx.apply_time_of_day(state)
	if _hud != null:
		var clk := XiamenTimeOfDay.format_clock(hours)
		var phase := str(state.get("phase_name", ""))
		var is_dyn := GameState.is_dynamic_time_mode() if _user_overrode_time else _stage_dynamic_time
		var suffix := " · 动态" if is_dyn else ""
		if _rain_intensity > 0.05:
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
		and not _race_finished
		and (_pause_overlay == null or not _pause_overlay.is_open())
	)
	if _player_car != null and _touch_user_enabled:
		_player_car.auto_accelerate = true
	if _touch_controls != null:
		_touch_controls.set_touch_visible(show_touch)


func _on_pause_pressed() -> void:
	if not _scene_ready or _race_finished or _pause_overlay == null:
		return
	_pause_overlay.open()


func _is_ai_close_behind_player(ai_car: ArcadeCar, ai_wp: int) -> bool:
	if _player_car == null or ai_car == null:
		return false
	var to_player := _player_car.global_position - ai_car.global_position
	var dist_sq := to_player.length_squared()
	if dist_sq > 900.0:
		return false
	var road_fwd := _huandao.get_sample_fwd(ai_wp)
	var fwd_gap := to_player.dot(road_fwd)
	return fwd_gap > -2.0 and fwd_gap < 28.0


func _choose_finish_camera_side() -> float:
	if _player_car == null or _huandao == null or _huandao.samples.is_empty():
		return 1.0
	var p_wp := _finish_idx
	for r in _racers:
		if bool(r["is_player"]):
			p_wp = int(r["wp"])
			break
	var sample_pos := _huandao.get_sample_pos(p_wp)
	var road_right := _huandao.get_sample_right(p_wp)
	var lat_off := (_player_car.global_position - sample_pos).dot(road_right)
	# Orbit toward the wider open interior of the road so walls/guardrails stay clear of the close-up lens.
	return -1.0 if lat_off > 0.6 else 1.0


func _drive_finish_autopilot(r: Dictionary, is_player_racer: bool) -> void:
	var car: ArcadeCar = r["car"] as ArcadeCar
	if car == null:
		return
	var n := _huandao.samples.size()
	if n < 2:
		car.set_finish_auto_brake(true, 1.0)
		car.set_controls(0.0, 1.0, 0.0, false, false)
		return

	if car.is_finish_stopped():
		car.set_finish_auto_brake(true, 1.0)
		car.set_controls(0.0, 0.35, 0.0, false, false)
		return

	var wp := clampi(int(r["wp"]), 0, n - 1)
	var sample_pos := _huandao.get_sample_pos(wp)
	var road_fwd := _huandao.get_sample_fwd(wp)
	var road_right := _huandao.get_sample_right(wp)
	var car_pos := car.global_position
	var car_fwd := car.get_forward_dir()
	var local_hw := _huandao.get_sample_half_width(wp)
	var safe_hw := maxf(local_hw - 2.2, 1.8)
	var cur_lat := (car_pos - sample_pos).dot(road_right)

	var steer := 0.0
	if car_fwd.dot(road_fwd) > 0.25 and absf(cur_lat) < local_hw + 5.0:
		var target_lane := clampf(cur_lat * 0.85, -safe_hw, safe_hw)
		if not is_player_racer and _player_car != null:
			var p_lat := (_player_car.global_position - sample_pos).dot(road_right)
			var pref := float(r.get("lane", 0.0))
			if absf(pref - p_lat) < 3.8:
				pref = -safe_hw * 0.72 if p_lat >= 0.0 else safe_hw * 0.72
			target_lane = clampf(pref, -safe_hw, safe_hw)

		var look_m := clampf(car.current_speed_mps * 0.42, 10.0, 22.0)
		var look_steps := clampi(int(roundf(look_m / 5.0)), 2, 5)
		var look_idx := wp + look_steps
		var target_pos: Vector3
		if look_idx < n:
			target_pos = _huandao.get_sample_pos(look_idx) + _huandao.get_sample_right(look_idx) * target_lane
		else:
			var extra_m := float(look_idx - (n - 1)) * 5.0
			var end_p := _huandao.get_sample_pos(n - 1)
			var end_f := _huandao.get_sample_fwd(n - 1)
			var end_r := _huandao.get_sample_right(n - 1)
			target_pos = end_p + end_f * extra_m + end_r * target_lane

		var to_target := target_pos - car_pos
		to_target.y = 0.0
		if to_target.length_squared() > 0.5:
			var dir := to_target.normalized()
			var cross_y := car_fwd.cross(dir).y
			var slip_deg := car.get_slip_angle_deg()
			var yaw_rate := car.get_yaw_rate()
			steer = clampf(cross_y * 2.1 - deg_to_rad(slip_deg) * 0.50 - yaw_rate * 0.14, -0.85, 0.85)

	# Adaptive runoff braking: guarantees a smooth, grounded stop well before the end of the road/bridge deck.
	var along := (car_pos - sample_pos).dot(road_fwd)
	var exact_s := _huandao.get_sample_distance(wp) + clampf(along, -5.0, 5.0)
	var track_end_s := _huandao.get_sample_distance(n - 1)
	var safe_stop_s := maxf(track_end_s - FINISH_SAFE_END_MARGIN_M, _finish_s + 4.0)
	var rem_m := maxf(safe_stop_s - exact_s, 0.8)

	var v_world := maxf(car.current_speed_mps, 0.0)
	var a_req_si := (v_world * v_world * ArcadeCar.WORLD_SPEED_DIVISOR) / (2.0 * rem_m)
	var brake_scale := 1.0
	var brake_cmd := 1.0

	if rem_m > 48.0 or a_req_si < 22.0:
		brake_scale = 1.0
		brake_cmd = clampf(0.68 + v_world * 0.008, 0.65, 1.0)
		if is_player_racer and not _finish_timed_out and _finish_seq_elapsed < 0.22 and car.displayed_kmh < 165.0:
			brake_cmd = lerpf(0.35, brake_cmd, clampf(_finish_seq_elapsed / 0.22, 0.0, 1.0))
	else:
		brake_scale = clampf((a_req_si * 1.15) / 28.0, 1.0, 3.6)
		brake_cmd = 1.0

	car.set_finish_auto_brake(true, brake_scale)
	car.set_controls(0.0, brake_cmd, steer, false, false)


func _finish_race(timed_out: bool = false) -> void:
	if _race_finished:
		return
	if _pause_overlay != null and _pause_overlay.is_open():
		_pause_overlay.close_instant_for_restart()
		get_tree().paused = false
	_race_finished = true
	_finish_seq_active = true
	_finish_seq_elapsed = 0.0
	_finish_seq_stopped_t = 0.0
	_finish_timed_out = timed_out
	if _hud != null:
		_hud.set_pause_button_enabled(false)
		if _is_time_trial:
			_hud.update_countdown(_time_trial_remaining)
		elif not timed_out:
			_hud.update_progress(1.0, true)
	if _wrong_way_label != null:
		_wrong_way_label.visible = false
	_sync_touch_controls()
	var rank := _compute_player_rank()
	var target_rank := int(_stage.get("target_rank", 3))
	var passed := (not timed_out) and rank <= target_rank
	var progress_res := GameState.record_race_result(
		GameState.selected_race_stage_index,
		rank,
		_race_elapsed,
		passed,
		timed_out,
		_race_length_m / 1000.0,
		GameState.selected_car_id
	)
	AudioManager.play_finish(passed)
	if _player_car != null:
		_player_car.use_external_input = true
		_player_car.controls_locked = false
		_player_car.set_finish_auto_brake(true, 1.0)
	if _camera != null:
		_camera.enter_finish_closeup(_choose_finish_camera_side())
	var st_title := "%s · %s" % [
		str(_stage.get("index_str", "01")),
		str(_stage.get("card_title", "鹭岛赛事")),
	]
	var car_meta := GameState.get_selected_car()
	_finish_pending_info = {
		"timed_out": timed_out,
		"passed": passed,
		"rank": rank,
		"total_racers": _racers.size(),
		"target_rank": target_rank,
		"elapsed_str": _format_time(_race_elapsed),
		"stage_title": st_title,
		"distance_km": _race_length_m / 1000.0,
		"car_name": str(car_meta.get("short_name", GameState.selected_car_id)),
		"is_time_trial": _is_time_trial,
		"first_clear": bool(progress_res.get("first_clear", false)),
		"is_new_best_time": bool(progress_res.get("is_new_best_time", false)),
		"is_new_best_rank": bool(progress_res.get("is_new_best_rank", false)),
		"best_time_sec": float(progress_res.get("best_time_sec", 0.0)),
		"best_rank": int(progress_res.get("best_rank", 0)),
	}
	if _finish_overlay != null:
		_finish_overlay.begin_finish_sequence(_finish_pending_info)


func _reveal_finish_overlay() -> void:
	if not _finish_seq_active:
		return
	_finish_seq_active = false
	if _camera != null:
		_camera.set_finish_panel_open(true)
	AudioManager.play_finish_overlay_in(bool(_finish_pending_info.get("passed", false)))
	if _finish_overlay != null:
		_finish_overlay.show_result(_finish_pending_info)


func _update_hud(delta: float) -> void:
	if _player_car == null or _hud == null:
		return
	var rank := _compute_player_rank()
	_hud.update_race_info(rank, _racers.size(), 1, 1)

	var p_wp := _start_idx
	var p_finished := false
	for r in _racers:
		if bool(r["is_player"]):
			p_wp = int(r["wp"])
			p_finished = bool(r["finished"])
			break

	_hud_area_accum += delta
	if _hud_area_accum >= 0.12:
		_hud_area_accum = 0.0
		if not _huandao.samples.is_empty():
			var distance := _player_car.global_position.distance_to(_huandao.get_sample_pos(p_wp))
			var on_route := distance <= _huandao.get_sample_half_width(p_wp) + 7.5
			_hud.set_road_hint(_huandao.get_road_hint(
				p_wp, _player_car.get_forward_dir(), _player_car.current_speed_mps, _finish_idx
			) if on_route and _race_started and not _race_finished else "")
			_last_area_name = str(
				(_huandao.samples[clampi(p_wp, 0, _huandao.samples.size() - 1)] as Dictionary).get(
					"label", str(_stage.get("card_title", "鹭岛赛道"))
				)
			)

	_hud.update_condition(_player_car, delta)
	_hud.update_telemetry(
		_player_car.displayed_kmh,
		_player_car.nitro_amount,
		_player_car.is_boosting,
		_last_area_name
	)
	if _is_time_trial:
		_hud.update_countdown(_time_trial_remaining)
	else:
		var p_ratio := 1.0
		if not p_finished and not _huandao.samples.is_empty():
			var sample_pos := _huandao.get_sample_pos(p_wp)
			var sample_fwd := _huandao.get_sample_fwd(p_wp)
			var along := (_player_car.global_position - sample_pos).dot(sample_fwd)
			var s_exact := _huandao.get_sample_distance(p_wp) + clampf(along, -6.0, 6.0)
			p_ratio = clampf((s_exact - _start_s) / _race_length_m, 0.0, 1.0)
		_hud.update_progress(p_ratio, p_finished)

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
	_time_hours = float(_stage.get("time_hours", GameState.get_active_time_hours()))
	_env_bundle = XiamenTimeOfDay.create_environment_at_hour(
		self, _time_hours, GameState.get_graphics_profile(false)
	)
