extends Node3D

const TOTAL_LAPS: int = 2
const NUM_AI: int = 3
const COUNTDOWN_SECONDS: float = 3.2

var _track: RaceTrackBuilder
var _player_car: ArcadeCar
var _camera: ChaseCamera
var _pause_overlay: PauseOverlay
var _racers: Array[Dictionary] = []

var _countdown_timer: float = COUNTDOWN_SECONDS
var _race_started: bool = false
var _race_finished: bool = false
var _race_elapsed: float = 0.0
var _player_lap_start: float = 0.0
var _best_lap_time: float = INF

@onready var _rank_label: Label = $HUD/TopLeftPanel/VBox/RankLabel
@onready var _lap_label: Label = $HUD/TopLeftPanel/VBox/LapLabel
@onready var _time_label: Label = $HUD/TopLeftPanel/VBox/TimeLabel
@onready var _car_label: Label = $HUD/BottomLeftPanel/VBox/CarLabel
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
	_setup_environment()

	_track = RaceTrackBuilder.new()
	add_child(_track)
	_track.build_track()

	_minimap.world_bounds = _track.bounds_xz
	_minimap.track_points = _track.get_minimap_points()

	_camera = ChaseCamera.new()
	add_child(_camera)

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
	_style_nitro_bar()
	_refresh_status_label()
	_update_hud(0.0)


func _unhandled_input(event: InputEvent) -> void:
	if _race_finished:
		return
	if event.is_action_pressed("game_pause"):
		_pause_overlay.toggle()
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
		_hint_label.text = "A/D 转向 · S 刹车/倒车 · Space 手刹甩尾 · Shift 氮气 · T 自动油门 · C 视角"
	else:
		_hint_label.text = "W/S 油门刹车 · A/D 转向 · Space 手刹甩尾 · Shift 氮气 · T 自动油门 · C 视角"


func _process(delta: float) -> void:
	if not _race_started:
		_countdown_timer -= delta
		if _countdown_timer > 0.0:
			var digit := int(ceil(_countdown_timer))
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


func _physics_process(_delta: float) -> void:
	var n := _track.samples.size()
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
		var cur_wp := _track.get_closest_sample_index(car.global_position, prev_wp, 28)
		r["wp"] = cur_wp

		# Sequential sector tracking prevents false/reverse lap counting.
		var sector := int((float(cur_wp) / float(n)) * 4.0)
		var max_sector := int(r["max_sector"])
		if sector == max_sector + 1:
			r["max_sector"] = sector
		if prev_wp > int(n * 0.75) and cur_wp < int(n * 0.25) and max_sector >= 2:
			var lap := int(r["lap"])
			if bool(r["is_player"]) and _race_started and not _race_finished:
				var lap_time := _race_elapsed - _player_lap_start
				_best_lap_time = minf(_best_lap_time, lap_time)
				_player_lap_start = _race_elapsed
			lap += 1
			r["lap"] = lap
			r["max_sector"] = 0
			if bool(r["is_player"]) and lap > TOTAL_LAPS and not _race_finished:
				_finish_race()

		var lap_val := int(r["lap"])
		# Cars starting slightly behind s=0 on lap 1 get negative local distance until crossing s=0.
		var local_dist := float(cur_wp)
		if lap_val == 1 and int(r["max_sector"]) == 0 and cur_wp > int(n * 0.75):
			local_dist = float(cur_wp - n)
		r["score"] = float(lap_val - 1) * float(n) + local_dist

		if not bool(r["is_player"]) and _race_started:
			_drive_ai(r, player_progress)


func _drive_ai(r: Dictionary, player_progress: float) -> void:
	var car: ArcadeCar = r["car"] as ArcadeCar
	var wp := int(r["wp"])
	var look_idx := wp + 6
	var target_s := _track.get_sample(look_idx)
	var lane := float(r["lane"])
	var target_pos: Vector3 = (target_s["pos"] as Vector3) + (target_s["right"] as Vector3) * lane
	var to_target := target_pos - car.global_position
	to_target.y = 0.0
	if to_target.length_squared() < 1.0:
		car.set_controls(0.8, 0.0, 0.0, false, false)
		return
	var dir := to_target.normalized()
	var fwd := car.get_forward_dir()
	var cross_y := fwd.cross(dir).y
	var dot_val := fwd.dot(dir)
	var steer := clampf(cross_y * 3.0, -1.0, 1.0)
	if dot_val < 0.0:
		steer = 1.0 if cross_y >= 0.0 else -1.0

	var base_skill := float(r["skill"])
	var gap := player_progress - float(r["score"])
	var rubber := clampf(gap * 0.008, -0.10, 0.14)
	var throttle := clampf(base_skill + rubber, 0.65, 1.0)
	if absf(steer) > 0.55:
		throttle *= 0.72
	var use_nitro := absf(steer) < 0.14 and gap > 6.0 and car.nitro_amount > 0.45
	car.set_controls(throttle, 0.0, steer, absf(steer) > 0.85, use_nitro)


func _spawn_racers() -> void:
	var player_id := GameState.selected_car_id
	var ai_ids := GameState.get_ai_car_ids(player_id, NUM_AI)
	var slots: Array[Dictionary] = [
		{"back": 8.0, "lane": -3.6},
		{"back": 13.5, "lane": 3.6},
		{"back": 19.0, "lane": -3.6},
		{"back": 24.5, "lane": 3.6},
	]
	var all_ids: Array[String] = []
	for id in ai_ids:
		all_ids.append(id)
	all_ids.append(player_id)

	var skills: Array[float] = [0.90, 0.86, 0.82]
	var lanes: Array[float] = [-3.4, 0.0, 3.4]

	for i in range(all_ids.size()):
		var cid := all_ids[i]
		var is_p := i == all_ids.size() - 1
		var slot: Dictionary = slots[mini(i, slots.size() - 1)]
		var xf := _track.get_spawn_transform(float(slot["back"]), float(slot["lane"]))

		var car := ArcadeCar.new()
		car.name = "PlayerCar" if is_p else ("AICar_%d" % i)
		add_child(car)
		car.setup(cid, is_p)
		car.use_external_input = not is_p
		car.controls_locked = true
		car.reset_to_transform(xf)

		var wp := _track.get_closest_sample_index(xf.origin)
		(
			_racers
			. append(
				{
					"car": car,
					"is_player": is_p,
					"wp": wp,
					"lap": 1,
					"max_sector": 0,
					"score": -float(i),
					"skill": skills[i % skills.size()],
					"lane": lanes[i % lanes.size()],
				}
			)
		)
		if is_p:
			_player_car = car
			# NFS:MW (2005) default: manual throttle (press T anytime for auto-accelerate).
			_player_car.auto_accelerate = false
			_camera.set_target(car)
			var meta := GameState.get_car_by_id(cid)
			_car_label.text = str(meta.get("name", cid))


func _reset_player_to_track() -> void:
	if _player_car == null:
		return
	var wp := _track.get_closest_sample_index(_player_car.global_position)
	var s := _track.get_sample(wp)
	var pos: Vector3 = s["pos"]
	pos.y = 0.25
	var basis := Basis.looking_at(s["fwd"] as Vector3, Vector3.UP)
	_player_car.reset_to_transform(Transform3D(basis, pos))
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


func _finish_race() -> void:
	_race_finished = true
	var rank := _compute_player_rank()
	_player_car.controls_locked = true
	_finish_panel.visible = true
	_finish_rank_label.text = "第 %d 名 / %d" % [rank, _racers.size()]
	var best_txt := _format_time(_best_lap_time) if _best_lap_time < INF else "--:--.-"
	_finish_time_label.text = "总用时 %s  ·  最快单圈 %s" % [_format_time(_race_elapsed), best_txt]


func _update_hud(_delta: float) -> void:
	if _player_car == null:
		return
	var rank := _compute_player_rank()
	_rank_label.text = "%d / %d" % [rank, _racers.size()]
	var p_lap := 1
	var p_wp := 0
	for r in _racers:
		if bool(r["is_player"]):
			p_lap = mini(int(r["lap"]), TOTAL_LAPS)
			p_wp = int(r["wp"])
			break
	_lap_label.text = "第 %d / %d 圈" % [p_lap, TOTAL_LAPS]
	_time_label.text = _format_time(_race_elapsed)
	_gear_label.text = _player_car.get_gear_label()
	_speed_label.text = "%d" % int(round(_player_car.displayed_kmh))
	_rpm_bar.value = _player_car.rpm_ratio * 100.0
	_update_rpm_color(_player_car.rpm_ratio)
	_nitro_bar.value = _player_car.nitro_amount * 100.0

	# Wrong way indicator
	var track_fwd: Vector3 = _track.get_sample(p_wp)["fwd"]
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
			"size": 5.2 if is_p else 4.0,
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
	var fg := StyleBoxFlat.new()
	fg.bg_color = (
		Color(1.0, 0.25, 0.18, 1.0)
		if ratio > 0.88
		else Color(0.98, 0.70, 0.22, 1.0) if ratio > 0.65 else Color(0.45, 0.86, 0.56, 1.0)
	)
	fg.set_corner_radius_all(3)
	_rpm_bar.add_theme_stylebox_override("fill", fg)


func _setup_environment() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.11, 0.22, 0.44, 1.0)
	sky_mat.sky_horizon_color = Color(0.84, 0.54, 0.36, 1.0)
	sky_mat.ground_bottom_color = Color(0.10, 0.12, 0.16, 1.0)
	sky_mat.ground_horizon_color = Color(0.42, 0.34, 0.32, 1.0)
	sky_mat.sun_angle_max = 14.0
	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.85
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.08
	env.glow_enabled = true
	env.glow_intensity = 0.22
	env.glow_bloom = 0.04
	env.fog_enabled = true
	env.fog_light_color = Color(0.55, 0.45, 0.46, 1.0)
	env.fog_density = 0.0022

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-28.0, 132.0, 0.0)
	sun.light_color = Color(1.0, 0.86, 0.68, 1.0)
	sun.light_energy = 1.18
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)
