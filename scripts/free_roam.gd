extends Node3D

var _city: CityBuilder
var _player_car: ArcadeCar
var _camera: ChaseCamera
var _pause_overlay: PauseOverlay

@onready var _zone_label: Label = $HUD/TopLeftPanel/VBox/ZoneLabel
@onready var _car_label: Label = $HUD/TopLeftPanel/VBox/CarLabel
@onready var _home_btn: Button = $HUD/TopLeftPanel/VBox/HomeBtn
@onready var _minimap: HudMinimap = $HUD/TopRightBox/Minimap
@onready var _pause_btn: Button = $HUD/TopRightBox/PauseBtn
@onready var _gear_label: Label = $HUD/BottomRightPanel/VBox/SpeedRow/GearLabel
@onready var _speed_label: Label = $HUD/BottomRightPanel/VBox/SpeedRow/SpeedNum
@onready var _rpm_bar: ProgressBar = $HUD/BottomRightPanel/VBox/RpmBar
@onready var _nitro_bar: ProgressBar = $HUD/BottomRightPanel/VBox/NitroBar
@onready var _hint_label: Label = $HUD/BottomLeftPanel/HintLabel
@onready var _cam_label: Label = $HUD/BottomRightPanel/VBox/CamLabel


func _ready() -> void:
	_setup_environment()

	_city = CityBuilder.new()
	add_child(_city)
	_city.build_city()

	_minimap.world_bounds = Rect2(-220.0, -220.0, 440.0, 440.0)
	_minimap.road_segments = _city.road_segments
	_minimap.buildings = _city.minimap_buildings
	_minimap.home_pos = CityBuilder.HOME_MARKER_POS
	_minimap.show_home_marker = true

	var car_id := GameState.selected_car_id
	_player_car = ArcadeCar.new()
	_player_car.name = "PlayerCar"
	add_child(_player_car)
	_player_car.setup(car_id, true)
	_player_car.reset_to_transform(_city.get_home_spawn_transform())

	_camera = ChaseCamera.new()
	add_child(_camera)
	_camera.set_target(_player_car)

	_pause_overlay = PauseOverlay.new()
	_pause_overlay.restart_label = "回到家中"
	_pause_overlay.restart_requested.connect(_teleport_home)
	add_child(_pause_overlay)

	_pause_btn.pressed.connect(_pause_overlay.open)
	_home_btn.pressed.connect(_teleport_home)

	var meta := GameState.get_car_by_id(car_id)
	_car_label.text = str(meta.get("name", car_id))
	_style_nitro_bar()
	_refresh_status_label()
	_update_hud()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("game_pause"):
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
		_hint_label.text = "A/D 转向 · S 刹车 · Space 手刹甩尾 · Shift 氮气 · T 自动油门 · H 回家 · C 视角"
	else:
		_hint_label.text = "WASD 油门刹车转向 · Space 手刹甩尾 · Shift 氮气 · T 自动油门 · H 回家 · C 视角"


func _process(_delta: float) -> void:
	_update_hud()


func _teleport_home() -> void:
	if _player_car == null:
		return
	_player_car.reset_to_transform(_city.get_home_spawn_transform())
	_camera.snap_immediately()


func _update_hud() -> void:
	if _player_car == null:
		return
	_zone_label.text = _city.get_zone_name(_player_car.global_position)
	_gear_label.text = _player_car.get_gear_label()
	_speed_label.text = "%d" % int(round(_player_car.displayed_kmh))
	_rpm_bar.value = _player_car.rpm_ratio * 100.0
	_update_rpm_color(_player_car.rpm_ratio)
	_nitro_bar.value = _player_car.nitro_amount * 100.0
	(
		_minimap
		. set_markers(
			[
				{
					"pos": Vector2(_player_car.global_position.x, _player_car.global_position.z),
					"color": _player_car.get_accent_color(),
					"heading": _player_car.rotation.y,
					"size": 5.5,
				}
			]
		)
	)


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
	sky_mat.sky_top_color = Color(0.08, 0.16, 0.34, 1.0)
	sky_mat.sky_horizon_color = Color(0.72, 0.48, 0.36, 1.0)
	sky_mat.ground_bottom_color = Color(0.08, 0.10, 0.14, 1.0)
	sky_mat.ground_horizon_color = Color(0.32, 0.28, 0.30, 1.0)
	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.88
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.08
	env.glow_enabled = true
	env.glow_intensity = 0.22
	env.glow_bloom = 0.04
	env.fog_enabled = true
	env.fog_light_color = Color(0.45, 0.40, 0.46, 1.0)
	env.fog_density = 0.0020

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-32.0, 145.0, 0.0)
	sun.light_color = Color(1.0, 0.88, 0.72, 1.0)
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)
