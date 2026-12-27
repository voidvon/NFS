class_name ShowroomStage
extends Node3D

const MIN_PITCH_DEG: float = 2.0
const MAX_PITCH_DEG: float = 48.0
const ORBIT_SENSITIVITY: float = 0.34
const INERTIA_DAMPING: float = 5.2
const PODIUM_BASE_DISTANCE: float = 6.50
const PODIUM_TARGET_CENTER: Vector3 = Vector3(0.0, 0.57, 0.0)

# Rear-3/4 departure preset for Free Roam Match-Cut transition (matches ChaseCamera framing)
const FREE_ROAM_LAUNCH_YAW_DEG: float = -28.0
const FREE_ROAM_LAUNCH_PITCH_DEG: float = 10.2
const FREE_ROAM_LAUNCH_DIST_SCALE: float = 0.88
const FREE_ROAM_LAUNCH_SHIFT_RIGHT: float = 0.0
const FREE_ROAM_LAUNCH_SHIFT_UP: float = -0.14
const FREE_ROAM_LAUNCH_FOV_DEG: float = 36.0

const GARAGE_GLB_PATH: String = "res://assets/models/env/a8_garage_2021.glb"
const LM_MAIN_PATH: String = "res://assets/textures/env/a8_garage_2021_lm.png"
const LM_DETAILS_PATH: String = "res://assets/textures/env/a8_garage_2021_details_lm.png"
const FOG_BAND_TEX_PATH: String = "res://assets/textures/env/a8_garage_fog_band.png"

const LAYER_GARAGE: int = 1
const LAYER_CAR_STUDIO: int = 2

@export var auto_rotate: bool = false
@export var auto_rotate_speed_deg: float = 2.5
@export var default_yaw_deg: float = -128.0
@export var default_pitch_deg: float = 10.8
@export var default_distance: float = 6.3
@export var default_distance_scale: float = 1.0
@export var default_fov: float = 38.0
@export var screen_shift_right: float = -0.88
@export var screen_shift_up: float = 0.0
@export var subtle_camera_drift: bool = true

var _yaw_deg: float = -128.0
var _pitch_deg: float = 10.8
var _distance: float = PODIUM_BASE_DISTANCE
var _fov_deg: float = 38.0
var _screen_shift_right: float = -0.88
var _screen_shift_up: float = 0.0
var _base_distance: float = PODIUM_BASE_DISTANCE
var _min_distance: float = 3.4
var _max_distance: float = 10.2
var _yaw_vel: float = 0.0
var _pitch_vel: float = 0.0
var _dragging: bool = false
var _accent_color: Color = Color(0.38, 0.87, 0.84, 1.0)
var _target_center: Vector3 = PODIUM_TARGET_CENTER
var _goal_yaw_deg: float = -128.0
var _goal_pitch_deg: float = 10.8
var _goal_distance: float = PODIUM_BASE_DISTANCE
var _goal_fov_deg: float = 38.0
var _goal_screen_shift_right: float = -0.88
var _goal_screen_shift_up: float = 0.0
var _transition_rate: float = 6.0
var _has_transition: bool = false
var _launch_cam_tween: Tween = null
var _launch_cam_settled: bool = true
var _drift_time: float = 0.0
var _drift_blend: float = 1.0
var _current_car_id: String = ""

var _camera: Camera3D
var _world_env: Environment
var _car_mount: Node3D
var _garage_root: Node3D
var _bay_root: Node3D
var _fx_root: Node3D
var _hero_spot: SpotLight3D
var _car_overhead: SpotLight3D
var _car_reveal_pulse: float = 0.0
var _studio_light_time: float = 0.0
var _lm_shader: Shader = preload("res://shaders/a8_garage_lm.gdshader")
var _water_shader: Shader = preload("res://shaders/a8_garage_water.gdshader")
var _mist_shader: Shader = preload("res://shaders/a8_garage_mist.gdshader")


func _ready() -> void:
	_yaw_deg = default_yaw_deg
	_pitch_deg = default_pitch_deg
	_base_distance = PODIUM_BASE_DISTANCE
	default_distance = clampf(_base_distance * default_distance_scale, _min_distance, _max_distance)
	_distance = default_distance
	_target_center = PODIUM_TARGET_CENTER
	_fov_deg = default_fov
	_screen_shift_right = screen_shift_right
	_screen_shift_up = screen_shift_up
	_goal_yaw_deg = _yaw_deg
	_goal_pitch_deg = _pitch_deg
	_goal_distance = _distance
	_goal_fov_deg = _fov_deg
	_goal_screen_shift_right = _screen_shift_right
	_goal_screen_shift_up = _screen_shift_up
	_build_environment()
	_build_a8_garage_2021()
	_bay_root = GarageBayBuilder.build_into(self)
	_build_atmosphere_fx()
	_apply_camera_transform()
	if not GameState.graphics_quality_changed.is_connected(_on_graphics_quality_changed):
		GameState.graphics_quality_changed.connect(_on_graphics_quality_changed)


func _exit_tree() -> void:
	if GameState.graphics_quality_changed.is_connected(_on_graphics_quality_changed):
		GameState.graphics_quality_changed.disconnect(_on_graphics_quality_changed)


func _on_graphics_quality_changed(_quality: String) -> void:
	if _world_env == null:
		return
	var prof := GameState.get_graphics_profile(true)
	_world_env.glow_enabled = bool(prof.get("showroom_glow", true))


func _process(delta: float) -> void:
	var dirty := false
	if _has_transition and not _dragging:
		var w := 1.0 - exp(-_transition_rate * delta)
		_yaw_deg += wrapf(_goal_yaw_deg - _yaw_deg, -180.0, 180.0) * w
		_pitch_deg = lerpf(_pitch_deg, _goal_pitch_deg, w)
		_distance = lerpf(_distance, _goal_distance, w)
		_screen_shift_right = lerpf(_screen_shift_right, _goal_screen_shift_right, w)
		_screen_shift_up = lerpf(_screen_shift_up, _goal_screen_shift_up, w)
		_fov_deg = lerpf(_fov_deg, _goal_fov_deg, w)
		if (
			absf(wrapf(_goal_yaw_deg - _yaw_deg, -180.0, 180.0)) < 0.08
			and absf(_pitch_deg - _goal_pitch_deg) < 0.06
			and absf(_distance - _goal_distance) < 0.01
			and absf(_screen_shift_right - _goal_screen_shift_right) < 0.005
			and absf(_screen_shift_up - _goal_screen_shift_up) < 0.005
			and absf(_fov_deg - _goal_fov_deg) < 0.05
		):
			_yaw_deg = _goal_yaw_deg
			_pitch_deg = _goal_pitch_deg
			_distance = _goal_distance
			_screen_shift_right = _goal_screen_shift_right
			_screen_shift_up = _goal_screen_shift_up
			_fov_deg = _goal_fov_deg
			_has_transition = false
		dirty = true
	elif not _dragging:
		if absf(_yaw_vel) > 0.08 or absf(_pitch_vel) > 0.05:
			_yaw_deg += _yaw_vel * delta
			_pitch_deg = clampf(_pitch_deg + _pitch_vel * delta, MIN_PITCH_DEG, MAX_PITCH_DEG)
			var decay := exp(-INERTIA_DAMPING * delta)
			_yaw_vel *= decay
			_pitch_vel *= decay
			dirty = true
		elif auto_rotate:
			_yaw_deg += auto_rotate_speed_deg * delta
			dirty = true
		elif subtle_camera_drift:
			_drift_time += delta
			_drift_blend = minf(_drift_blend + delta * 0.85, 1.0)
			dirty = true

	if dirty:
		_apply_camera_transform()

	# Subtle studio spotlight breathing + smooth overhead reveal settle on car switch (zero camera jitter)
	_studio_light_time += delta
	if _car_reveal_pulse > 0.002:
		_car_reveal_pulse *= exp(-5.4 * delta)
		if _car_reveal_pulse < 0.002:
			_car_reveal_pulse = 0.0
	var breathe := 1.0 + 0.025 * sin(_studio_light_time * 1.15)
	if _hero_spot != null:
		_hero_spot.light_energy = 6.8 * (breathe + _car_reveal_pulse * 0.26)
	if _car_overhead != null:
		_car_overhead.light_energy = 5.2 * (breathe + _car_reveal_pulse * 0.20)


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				reset_view()
				return
			_dragging = mb.pressed
			if _dragging:
				_bake_drift_into_angles()
				_has_transition = false
				_yaw_vel = 0.0
				_pitch_vel = 0.0
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_bake_drift_into_angles()
			_has_transition = false
			_distance = clampf(_distance - 0.38, _min_distance, _max_distance)
			_apply_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_bake_drift_into_angles()
			_has_transition = false
			_distance = clampf(_distance + 0.38, _min_distance, _max_distance)
			_apply_camera_transform()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_yaw_deg -= mm.relative.x * ORBIT_SENSITIVITY
		_pitch_deg = clampf(
			_pitch_deg + mm.relative.y * ORBIT_SENSITIVITY, MIN_PITCH_DEG, MAX_PITCH_DEG
		)
		_yaw_vel = clampf(-mm.velocity.x * ORBIT_SENSITIVITY * 0.4, -260.0, 260.0)
		_pitch_vel = clampf(mm.velocity.y * ORBIT_SENSITIVITY * 0.35, -160.0, 160.0)
		_apply_camera_transform()
	elif event is InputEventPanGesture:
		var pg := event as InputEventPanGesture
		_bake_drift_into_angles()
		_has_transition = false
		_yaw_deg += pg.delta.x * 2.4
		_pitch_deg = clampf(_pitch_deg - pg.delta.y * 1.6, MIN_PITCH_DEG, MAX_PITCH_DEG)
		_apply_camera_transform()
	elif event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		if mg.factor > 0.0:
			_bake_drift_into_angles()
			_has_transition = false
			_distance = clampf(_distance / mg.factor, _min_distance, _max_distance)
			_apply_camera_transform()


func get_current_car_id() -> String:
	return _current_car_id


func show_car(car_id: String, accent: Color) -> void:
	if car_id == _current_car_id and _car_mount != null and _car_mount.get_child_count() > 0:
		set_accent_color(accent)
		return
	var had_previous_car := not _current_car_id.is_empty()
	_current_car_id = car_id
	for child in _car_mount.get_children():
		_car_mount.remove_child(child)
		child.queue_free()

	var visual := GameState.instantiate_car_visual(car_id)
	CarPaintEnhancer.set_studio_mode(visual, true)
	CarLightController.setup_showroom_lights(visual, car_id)
	# Put hero car on both Layer 1 (casts shadow on podium) & Layer 2 (receives crisp studio lighting)
	_set_layers_recursive(visual, LAYER_GARAGE | LAYER_CAR_STUDIO)
	_car_mount.add_child(visual)

	var bsize: Vector3 = visual.get_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	if _bay_root != null:
		var shadow_mi := _bay_root.get_node_or_null("CarFloorContactShadow") as MeshInstance3D
		if shadow_mi != null:
			var qm := shadow_mi.mesh as QuadMesh
			if qm != null:
				qm.size = Vector2(bsize.x * 1.28, bsize.z * 1.18)
			shadow_mi.visible = true

	# Keep the podium camera completely steady (no target jump, no zoom pulse, no drift snap)
	# when browsing between vehicles on the same turntable; add only a clean studio spotlight reveal settle.
	if had_previous_car:
		_car_reveal_pulse = 1.0
	set_accent_color(accent)


func set_accent_color(accent: Color) -> void:
	_accent_color = accent


func _bake_drift_into_angles() -> void:
	if _drift_blend > 0.001 and subtle_camera_drift and not auto_rotate:
		_yaw_deg += sin(_drift_time * 0.24) * 1.1 * _drift_blend
		_pitch_deg = clampf(
			_pitch_deg + sin(_drift_time * 0.19) * 0.30 * _drift_blend,
			MIN_PITCH_DEG,
			MAX_PITCH_DEG
		)
	_drift_time = 0.0
	_drift_blend = 0.0


func transition_to_preset(
	yaw_deg: float,
	pitch_deg: float,
	distance_scale: float,
	shift_right: float,
	shift_up: float = 0.0,
	fov_deg: float = 38.0,
	immediate: bool = false,
	rate: float = 5.8
) -> void:
	default_yaw_deg = yaw_deg
	default_pitch_deg = pitch_deg
	default_distance_scale = distance_scale
	screen_shift_right = shift_right
	screen_shift_up = shift_up
	default_fov = fov_deg
	default_distance = clampf(_base_distance * default_distance_scale, _min_distance, _max_distance)

	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_bake_drift_into_angles()

	_goal_yaw_deg = default_yaw_deg
	_goal_pitch_deg = default_pitch_deg
	_goal_distance = default_distance
	_goal_screen_shift_right = screen_shift_right
	_goal_screen_shift_up = screen_shift_up
	_goal_fov_deg = default_fov

	if immediate:
		_has_transition = false
		_yaw_deg = _goal_yaw_deg
		_pitch_deg = _goal_pitch_deg
		_distance = _goal_distance
		_screen_shift_right = _goal_screen_shift_right
		_screen_shift_up = _goal_screen_shift_up
		_fov_deg = _goal_fov_deg
		_apply_camera_transform()
	else:
		_transition_rate = rate
		_has_transition = true


func freeze_camera() -> void:
	if _launch_cam_tween != null and _launch_cam_tween.is_valid():
		_launch_cam_tween.kill()
		_launch_cam_tween = null
	_launch_cam_settled = true
	_dragging = false
	auto_rotate = false
	subtle_camera_drift = false
	_has_transition = false
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_bake_drift_into_angles()
	_apply_camera_transform()


func is_free_roam_launch_settled() -> bool:
	return _launch_cam_settled


func transition_to_free_roam_launch(duration: float = 0.48) -> void:
	if _launch_cam_tween != null and _launch_cam_tween.is_valid():
		_launch_cam_tween.kill()
	_dragging = false
	auto_rotate = false
	subtle_camera_drift = false
	_has_transition = false
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_bake_drift_into_angles()
	_launch_cam_settled = false

	var start_yaw := _yaw_deg
	var delta_yaw := wrapf(FREE_ROAM_LAUNCH_YAW_DEG - start_yaw, -180.0, 180.0)
	var start_pitch := _pitch_deg
	var start_dist := _distance
	var goal_dist := clampf(_base_distance * FREE_ROAM_LAUNCH_DIST_SCALE, _min_distance, _max_distance)
	var start_shift_r := _screen_shift_right
	var start_shift_u := _screen_shift_up
	var start_fov := _fov_deg

	default_yaw_deg = FREE_ROAM_LAUNCH_YAW_DEG
	default_pitch_deg = FREE_ROAM_LAUNCH_PITCH_DEG
	default_distance_scale = FREE_ROAM_LAUNCH_DIST_SCALE
	default_distance = goal_dist
	screen_shift_right = FREE_ROAM_LAUNCH_SHIFT_RIGHT
	screen_shift_up = FREE_ROAM_LAUNCH_SHIFT_UP
	default_fov = FREE_ROAM_LAUNCH_FOV_DEG

	var dur := maxf(duration, 0.05)
	_launch_cam_tween = create_tween()
	_launch_cam_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	(
		_launch_cam_tween
		. tween_method(
			func(t: float) -> void:
				_yaw_deg = start_yaw + delta_yaw * t
				_pitch_deg = lerpf(start_pitch, FREE_ROAM_LAUNCH_PITCH_DEG, t)
				_distance = lerpf(start_dist, goal_dist, t)
				_screen_shift_right = lerpf(start_shift_r, FREE_ROAM_LAUNCH_SHIFT_RIGHT, t)
				_screen_shift_up = lerpf(start_shift_u, FREE_ROAM_LAUNCH_SHIFT_UP, t)
				_fov_deg = lerpf(start_fov, FREE_ROAM_LAUNCH_FOV_DEG, t)
				_apply_camera_transform(),
			0.0,
			1.0,
			dur
		)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	_launch_cam_tween.tween_callback(
		func() -> void:
			_yaw_deg = FREE_ROAM_LAUNCH_YAW_DEG
			_pitch_deg = FREE_ROAM_LAUNCH_PITCH_DEG
			_distance = goal_dist
			_screen_shift_right = FREE_ROAM_LAUNCH_SHIFT_RIGHT
			_screen_shift_up = FREE_ROAM_LAUNCH_SHIFT_UP
			_fov_deg = FREE_ROAM_LAUNCH_FOV_DEG
			_apply_camera_transform()
			_launch_cam_settled = true
			_launch_cam_tween = null
	)


func reset_view() -> void:
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_bake_drift_into_angles()
	_goal_yaw_deg = default_yaw_deg
	_goal_pitch_deg = default_pitch_deg
	_goal_distance = default_distance
	_goal_screen_shift_right = screen_shift_right
	_goal_screen_shift_up = screen_shift_up
	_goal_fov_deg = default_fov
	_transition_rate = 6.8
	_has_transition = true


func set_camera_angles(yaw_deg: float, pitch_deg: float, distance: float) -> void:
	_has_transition = false
	_bake_drift_into_angles()
	_yaw_deg = yaw_deg
	_pitch_deg = pitch_deg
	_distance = distance
	_apply_camera_transform()


func _set_layers_recursive(node: Node, mask: int) -> void:
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = mask
	for child in node.get_children():
		_set_layers_recursive(child, mask)


func _build_environment() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	# Deep moody dark-slate twilight sky matching authentic Asphalt 8 2021 Garage tone
	sky_mat.sky_top_color = Color(0.015, 0.022, 0.036, 1.0)
	sky_mat.sky_horizon_color = Color(0.065, 0.088, 0.125, 1.0)
	sky_mat.sky_curve = 0.28
	sky_mat.ground_bottom_color = Color(0.010, 0.014, 0.020, 1.0)
	sky_mat.ground_horizon_color = Color(0.045, 0.058, 0.080, 1.0)
	sky_mat.ground_curve = 0.22
	sky_mat.sun_angle_max = 12.0
	sky_mat.sun_curve = 0.16
	sky_mat.energy_multiplier = 0.58

	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.34
	env.ambient_light_sky_contribution = 0.85
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.98
	env.tonemap_white = 4.2
	var prof := GameState.get_graphics_profile(true)
	# Keep SSAO off for Mobile & WebGL2 compatibility
	env.ssao_enabled = false
	env.glow_enabled = bool(prof.get("showroom_glow", true))
	_world_env = env
	env.glow_intensity = 0.38
	env.glow_bloom = 0.10
	env.glow_hdr_threshold = 0.96
	# Depth haze so far concrete walls soften into moody smoky atmosphere
	env.fog_enabled = true
	env.fog_light_color = Color(0.11, 0.14, 0.19, 1.0)
	env.fog_light_energy = 0.52
	env.fog_density = 0.0095
	env.fog_sky_affect = 0.05

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# --- LAYER 1 (GARAGE ARCHITECTURE + PODIUM SHADOW) ---
	# Focused overhead spotlight illuminating ONLY the podium & casting grounded car shadow
	_hero_spot = SpotLight3D.new()
	_hero_spot.name = "PodiumSpot"
	_hero_spot.light_cull_mask = LAYER_GARAGE
	_hero_spot.position = Vector3(-1.5, 6.4, -1.7)
	_hero_spot.look_at_from_position(Vector3(-1.5, 6.4, -1.7), Vector3(0.0, 0.1, 0.0), Vector3.UP)
	_hero_spot.light_color = Color(0.92, 0.96, 1.0, 1.0)
	_hero_spot.light_energy = 6.8
	_hero_spot.spot_range = 15.0
	_hero_spot.spot_angle = 41.0
	_hero_spot.spot_attenuation = 1.25
	_hero_spot.shadow_enabled = true
	_hero_spot.shadow_blur = 2.0
	# WebGL needs more bias to avoid self-shadow bands on curved glass and paint.
	_hero_spot.shadow_bias = 0.20 if OS.has_feature("web") else 0.03
	add_child(_hero_spot)

	# Soft overhead cool fill in front of the service bay (raised high so no harsh floor hotspot)
	var front_blue := OmniLight3D.new()
	front_blue.name = "FrontBlueFloorBounce"
	front_blue.light_cull_mask = LAYER_GARAGE
	front_blue.position = Vector3(-1.4, 2.35, -3.4)
	front_blue.light_color = Color(0.54, 0.74, 0.96, 1.0)
	front_blue.light_energy = 0.45
	front_blue.omni_range = 7.5
	front_blue.omni_attenuation = 1.45
	add_child(front_blue)

	# Cool cyan-ice ambient lift over the indoor water pool & sloped ramp edge
	var water_light := OmniLight3D.new()
	water_light.name = "WaterPoolCyanBounce"
	water_light.light_cull_mask = LAYER_GARAGE
	water_light.position = Vector3(1.0, 2.2, 16.0)
	water_light.light_color = Color(0.32, 0.78, 0.98, 1.0)
	water_light.light_energy = 1.9
	water_light.omni_range = 18.0
	water_light.omni_attenuation = 1.35
	add_child(water_light)

	# Warm golden-cream distant glow peeking behind the left foggy corridor opening
	var warm_left := OmniLight3D.new()
	warm_left.name = "LeftCorridorWarmGlow"
	warm_left.light_cull_mask = LAYER_GARAGE
	warm_left.position = Vector3(13.2, 3.6, -2.6)
	warm_left.light_color = Color(1.0, 0.80, 0.58, 1.0)
	warm_left.light_energy = 1.10
	warm_left.omni_range = 16.0
	warm_left.omni_attenuation = 1.45
	add_child(warm_left)

	# Smooth top-down wall wash over the roll-up shutter door & adjacent tire rack (no point hotspot)
	var shutter_light := SpotLight3D.new()
	shutter_light.name = "ShutterDoorWashLight"
	shutter_light.light_cull_mask = LAYER_GARAGE
	shutter_light.position = Vector3(10.5, 4.35, 6.2)
	shutter_light.look_at_from_position(
		Vector3(10.5, 4.35, 6.2), Vector3(12.45, 1.35, 6.0), Vector3.UP
	)
	shutter_light.light_color = Color(0.84, 0.91, 1.0, 1.0)
	shutter_light.light_energy = 3.8
	shutter_light.spot_range = 11.5
	shutter_light.spot_angle = 58.0
	shutter_light.spot_attenuation = 1.25
	add_child(shutter_light)

	# Warm workshop under-cabinet task spill over the mechanic workbench & tool chest
	var bench_light := OmniLight3D.new()
	bench_light.name = "WorkbenchTaskLight"
	bench_light.light_cull_mask = LAYER_GARAGE
	bench_light.position = Vector3(9.8, 2.05, 8.25)
	bench_light.light_color = Color(1.0, 0.88, 0.72, 1.0)
	bench_light.light_energy = 2.2
	bench_light.omni_range = 7.8
	bench_light.omni_attenuation = 1.45
	add_child(bench_light)

	# Subtle garage bay light on the opposite -X workshop wall for 360-degree Garage orbit
	var opp_light := OmniLight3D.new()
	opp_light.name = "OppositeBayLight"
	opp_light.light_cull_mask = LAYER_GARAGE
	opp_light.position = Vector3(-6.2, 2.75, -0.4)
	opp_light.light_color = Color(0.88, 0.92, 1.0, 1.0)
	opp_light.light_energy = 2.0
	opp_light.omni_range = 9.0
	opp_light.omni_attenuation = 1.45
	add_child(opp_light)

	# Soft wash light on the rear industrial shutter door (visible when orbiting behind car)
	var rear_shutter_light := SpotLight3D.new()
	rear_shutter_light.name = "RearShutterWashLight"
	rear_shutter_light.light_cull_mask = LAYER_GARAGE
	rear_shutter_light.position = Vector3(0.0, 4.35, -10.8)
	rear_shutter_light.look_at_from_position(
		Vector3(0.0, 4.35, -10.8), Vector3(0.0, 1.35, -13.15), Vector3.UP
	)
	rear_shutter_light.light_color = Color(0.84, 0.90, 1.0, 1.0)
	rear_shutter_light.light_energy = 3.2
	rear_shutter_light.spot_range = 10.0
	rear_shutter_light.spot_angle = 56.0
	rear_shutter_light.spot_attenuation = 1.25
	add_child(rear_shutter_light)

	# --- LAYER 2 (HERO CAR STUDIO LIGHTING - VIVID PAINT AGAINST DARK HANGAR) ---
	var car_key := DirectionalLight3D.new()
	car_key.name = "CarStudioKey"
	car_key.light_cull_mask = LAYER_CAR_STUDIO
	car_key.rotation_degrees = Vector3(-48.0, 26.0, 0.0)
	car_key.light_color = Color(1.0, 0.98, 0.94, 1.0)
	car_key.light_energy = 1.58
	car_key.shadow_enabled = false
	add_child(car_key)

	var car_rim := DirectionalLight3D.new()
	car_rim.name = "CarStudioRim"
	car_rim.light_cull_mask = LAYER_CAR_STUDIO
	car_rim.rotation_degrees = Vector3(-18.0, -148.0, 0.0)
	car_rim.light_color = Color(0.68, 0.86, 1.0, 1.0)
	car_rim.light_energy = 1.18
	car_rim.shadow_enabled = false
	add_child(car_rim)

	var car_fill := DirectionalLight3D.new()
	car_fill.name = "CarStudioFill"
	car_fill.light_cull_mask = LAYER_CAR_STUDIO
	car_fill.rotation_degrees = Vector3(-24.0, -42.0, 0.0)
	car_fill.light_color = Color(0.82, 0.88, 1.0, 1.0)
	car_fill.light_energy = 0.62
	car_fill.shadow_enabled = false
	add_child(car_fill)

	_car_overhead = SpotLight3D.new()
	_car_overhead.name = "CarOverheadSoftbox"
	_car_overhead.light_cull_mask = LAYER_CAR_STUDIO
	_car_overhead.position = Vector3(0.0, 5.2, 0.0)
	_car_overhead.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	_car_overhead.light_color = Color(0.96, 0.98, 1.0, 1.0)
	_car_overhead.light_energy = 5.2
	_car_overhead.spot_range = 12.0
	_car_overhead.spot_angle = 54.0
	_car_overhead.spot_attenuation = 0.72
	add_child(_car_overhead)

	# Local reflection probe for high-contrast dark studio + ceiling strip reflections on car paint
	var probe := ReflectionProbe.new()
	probe.name = "GarageReflectionProbe"
	probe.position = Vector3(0.0, 2.5, 0.0)
	probe.size = Vector3(44.0, 18.0, 56.0)
	probe.intensity = 1.15
	probe.cull_mask = LAYER_GARAGE
	probe.ambient_mode = ReflectionProbe.AMBIENT_COLOR
	probe.ambient_color = Color(0.11, 0.14, 0.19, 1.0)
	probe.ambient_color_energy = 0.85
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	add_child(probe)

	_camera = Camera3D.new()
	_camera.fov = 38.0
	_camera.near = 0.1
	_camera.far = 3600.0
	_camera.cull_mask = LAYER_GARAGE | LAYER_CAR_STUDIO
	_camera.current = true
	add_child(_camera)

	_car_mount = Node3D.new()
	_car_mount.name = "CarMount"
	add_child(_car_mount)


func _build_a8_garage_2021() -> void:
	if not ResourceLoader.exists(GARAGE_GLB_PATH):
		push_warning("ShowroomStage: missing %s" % GARAGE_GLB_PATH)
		return
	var packed := GameState.get_cached_resource(GARAGE_GLB_PATH) as PackedScene
	if packed == null:
		packed = load(GARAGE_GLB_PATH) as PackedScene
	if packed == null:
		push_warning("ShowroomStage: failed to load %s" % GARAGE_GLB_PATH)
		return

	_garage_root = packed.instantiate() as Node3D
	_garage_root.name = "A8Garage2021"
	add_child(_garage_root)
	_set_layers_recursive(_garage_root, LAYER_GARAGE)

	var lm_main := GameState.get_cached_resource(LM_MAIN_PATH) as Texture2D
	if lm_main == null:
		lm_main = load(LM_MAIN_PATH) as Texture2D
	var lm_details := GameState.get_cached_resource(LM_DETAILS_PATH) as Texture2D
	if lm_details == null:
		lm_details = load(LM_DETAILS_PATH) as Texture2D
	_upgrade_garage_materials(_garage_root, lm_main, lm_details)


func _upgrade_garage_materials(node: Node, lm_main: Texture2D, lm_details: Texture2D) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var mesh := mi.mesh
		if mesh != null:
			var scount := mesh.get_surface_count()
			for s in range(scount):
				var mat := mi.get_active_material(s)
				if mat == null:
					continue
				var mname := mat.resource_name
				var std := mat as StandardMaterial3D
				var base_tex: Texture2D = std.albedo_texture if std != null else null

				if mname.begins_with("lm_") or mname.begins_with("lmdet_"):
					var lm_tex := lm_details if mname.begins_with("lmdet_") else lm_main
					if base_tex != null and lm_tex != null:
						var sm := ShaderMaterial.new()
						sm.shader = _lm_shader
						sm.set_shader_parameter("albedo_tex", base_tex)
						sm.set_shader_parameter("lightmap_tex", lm_tex)
						var is_marble := mname.contains("marble")
						var is_metal := mname.contains("metal")
						var is_dark := mname.contains("dark")
						var is_underwater := mname.contains("underwater")
						var is_details := mname.begins_with("lmdet_")
						if is_marble:
							# Dark wet-polished charcoal podium & hangar floor with rich mottled concrete detail
							sm.set_shader_parameter("tint_color", Vector3(0.76, 0.80, 0.86))
							sm.set_shader_parameter("lm_energy", 0.74)
							sm.set_shader_parameter("lm_contrast", 1.32)
							sm.set_shader_parameter("lm_emission_share", 0.34)
							sm.set_shader_parameter("lm_min_floor", 0.048)
							sm.set_shader_parameter("albedo_direct_scale", 0.84)
							sm.set_shader_parameter("roughness_val", 0.19)
							sm.set_shader_parameter("metallic_val", 0.12)
							sm.set_shader_parameter("specular_val", 0.88)
							sm.set_shader_parameter("floor_gloss_boost", 0.95)
							sm.set_shader_parameter("fresnel_sheen", 0.12)
							sm.set_shader_parameter("fresnel_color", Vector3(0.30, 0.40, 0.56))
						elif is_underwater:
							sm.set_shader_parameter("tint_color", Vector3(0.18, 0.34, 0.44))
							sm.set_shader_parameter("lm_energy", 0.42)
							sm.set_shader_parameter("lm_contrast", 1.60)
							sm.set_shader_parameter("lm_emission_share", 0.25)
							sm.set_shader_parameter("lm_min_floor", 0.012)
							sm.set_shader_parameter("albedo_direct_scale", 0.35)
							sm.set_shader_parameter("roughness_val", 0.78)
						else:
							# Deep charcoal concrete walls, sloped ramp & louvered columns (readable dark geometry)
							var wall_energy := 0.64 if is_dark else (0.70 if is_details else 0.68)
							sm.set_shader_parameter("tint_color", Vector3(0.78, 0.80, 0.85))
							sm.set_shader_parameter("lm_energy", wall_energy)
							sm.set_shader_parameter("lm_contrast", 1.44 if is_dark else 1.38)
							sm.set_shader_parameter("lm_emission_share", 0.38)
							sm.set_shader_parameter("lm_min_floor", 0.036 if is_dark else 0.044)
							sm.set_shader_parameter("albedo_direct_scale", 0.54)
							sm.set_shader_parameter("roughness_val", 0.34 if is_metal else 0.66)
							sm.set_shader_parameter("metallic_val", 0.62 if is_metal else 0.04)
							sm.set_shader_parameter("specular_val", 0.52)
							sm.set_shader_parameter("floor_gloss_boost", 0.0)
							sm.set_shader_parameter(
								"fresnel_sheen", 0.035 if not is_details else 0.0
							)
						mi.set_surface_override_material(s, sm)
				elif mname.begins_with("glow_"):
					var gm := StandardMaterial3D.new()
					gm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
					gm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					gm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
					gm.cull_mode = BaseMaterial3D.CULL_DISABLED
					gm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
					gm.albedo_texture = base_tex
					if mname == "glow_glow_softlight1":
						# Keep the circular podium outer halo ultra-subtle so the amber ring dominates
						gm.albedo_color = Color(0.22, 0.44, 0.78, 0.025)
					elif mi.name == "glow_back":
						# Keep back wall vertical panel glow subtle dark-moody rather than blinding white
						gm.albedo_color = Color(0.72, 0.80, 0.90, 0.14)
					elif mname.contains("blue"):
						gm.albedo_color = Color(0.26, 0.56, 1.0, 0.22)
					elif mname.contains("floor"):
						gm.albedo_color = Color(0.45, 0.66, 0.92, 0.07)
					elif mname == "glow_glow_large_soft":
						# Gentle warm haze peeking behind the far left corridor wall
						gm.albedo_color = Color(1.0, 0.84, 0.64, 0.10)
					elif mname.contains("soft"):
						gm.albedo_color = Color(0.42, 0.64, 0.88, 0.06)
					elif mname.contains("ies"):
						gm.albedo_color = Color(0.92, 0.88, 0.82, 0.10)
					else:
						# Crisp thin white architectural LED light strips on dark walls & ramp
						gm.albedo_color = Color(0.96, 0.98, 1.0, 0.86)
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					mi.set_surface_override_material(s, gm)
				elif mname == "water_water_pool":
					var wsm := ShaderMaterial.new()
					wsm.shader = _water_shader
					if base_tex != null:
						wsm.set_shader_parameter("water_tex", base_tex)
					wsm.set_shader_parameter("deep_color", Vector3(0.032, 0.072, 0.105))
					wsm.set_shader_parameter("shallow_edge_color", Vector3(0.36, 0.72, 0.86))
					wsm.set_shader_parameter("sky_reflect_color", Vector3(0.22, 0.42, 0.56))
					wsm.set_shader_parameter("edge_glow_strength", 0.78)
					wsm.set_shader_parameter("alpha_val", 0.94)
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					mi.set_surface_override_material(s, wsm)
				elif mname == "water_water_lighten_vc":
					var wlm := StandardMaterial3D.new()
					wlm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
					wlm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					wlm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
					wlm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
					wlm.vertex_color_use_as_albedo = true
					wlm.albedo_texture = base_tex
					wlm.albedo_color = Color(0.46, 0.84, 0.98, 0.36)
					wlm.render_priority = 1
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					mi.set_surface_override_material(s, wlm)
				elif mname == "water_water_pool_refl":
					# Prevent z-fighting with water_water_pool (custom shader handles ripples)
					var wrm := StandardMaterial3D.new()
					wrm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					wrm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
					wrm.albedo_color = Color(0.0, 0.0, 0.0, 0.0)
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					mi.set_surface_override_material(s, wrm)
				elif mname.begins_with("bg_") or mname.begins_with("cloud_"):
					var bm := StandardMaterial3D.new()
					bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
					bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					bm.cull_mode = BaseMaterial3D.CULL_DISABLED
					bm.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
					bm.albedo_texture = base_tex
					bm.vertex_color_use_as_albedo = true
					if mname.contains("mist"):
						bm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
						bm.albedo_color = Color(0.28, 0.38, 0.52, 0.14)
					elif mname.begins_with("cloud_"):
						bm.albedo_color = Color(0.22, 0.28, 0.38, 0.55)
					else:
						bm.albedo_color = Color(0.18, 0.24, 0.34, 0.92)
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					mi.set_surface_override_material(s, bm)
				elif mname == "decal_roadmarks":
					# Subtle painted amber epoxy garage floor lane stripes
					var dm := StandardMaterial3D.new()
					dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
					dm.albedo_texture = base_tex
					dm.albedo_color = Color(0.95, 0.68, 0.28, 0.78)
					dm.emission_enabled = true
					dm.emission_texture = base_tex
					dm.emission = Color(0.88, 0.50, 0.12, 1.0)
					dm.emission_energy_multiplier = 0.22
					dm.roughness = 0.42
					dm.vertex_color_use_as_albedo = true
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					mi.set_surface_override_material(s, dm)

	for child in node.get_children():
		_upgrade_garage_materials(child, lm_main, lm_details)


func _build_atmosphere_fx() -> void:
	_fx_root = Node3D.new()
	_fx_root.name = "A8AtmosphereFX"
	add_child(_fx_root)

	var fog_band_tex := GameState.get_cached_resource(FOG_BAND_TEX_PATH) as Texture2D
	if fog_band_tex == null:
		fog_band_tex = load(FOG_BAND_TEX_PATH) as Texture2D
	if fog_band_tex == null:
		return

	# Clean, uncluttered low mist curtains with soft depth-buffer & floor fade (zero hard seams)
	# 1. Left far corridor wall base (soft warm-grey mist)
	_add_mist_ribbon(
		fog_band_tex,
		Vector3(10.6, 1.42, -2.4),
		Vector3(0.0, -76.0, 0.0),
		Vector2(18.0, 2.6),
		Color(0.80, 0.78, 0.76, 0.22),
		Vector2(0.011, 0.0),
		Vector2(-0.007, 0.0),
		0.12
	)
	# 2. Water pool & sloped ramp edge (delicate icy-cyan mist)
	_add_mist_ribbon(
		fog_band_tex,
		Vector3(-1.0, 1.18, 15.0),
		Vector3(0.0, -14.0, 0.0),
		Vector2(24.0, 2.5),
		Color(0.58, 0.78, 0.88, 0.20),
		Vector2(0.010, 0.0),
		Vector2(-0.006, 0.0),
		-0.07
	)
	# 3. Opposite-side far surround mist for seamless 360-degree garage orbit
	_add_mist_ribbon(
		fog_band_tex,
		Vector3(-11.2, 1.45, 1.5),
		Vector3(0.0, 84.0, 0.0),
		Vector2(20.0, 2.7),
		Color(0.62, 0.70, 0.80, 0.15),
		Vector2(0.009, 0.0),
		Vector2(-0.005, 0.0),
		0.12
	)


func _add_mist_ribbon(
	tex: Texture2D,
	pos: Vector3,
	rot_deg: Vector3,
	quad_size: Vector2,
	col: Color,
	speed_a: Vector2,
	speed_b: Vector2,
	floor_y: float
) -> void:
	var mi := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = quad_size
	mi.mesh = qm
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.layers = LAYER_GARAGE
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.sorting_offset = 1.5

	var sm := ShaderMaterial.new()
	sm.shader = _mist_shader
	sm.set_shader_parameter("fog_tex", tex)
	sm.set_shader_parameter("fog_color", col)
	sm.set_shader_parameter("scroll_speed_a", speed_a)
	sm.set_shader_parameter("scroll_speed_b", speed_b)
	sm.set_shader_parameter("floor_y", floor_y)
	sm.set_shader_parameter("floor_fade_h", 0.92)
	mi.material_override = sm
	_fx_root.add_child(mi)


func _apply_camera_transform() -> void:
	if _camera == null:
		return
	_camera.fov = _fov_deg
	var drift_yaw := 0.0
	var drift_pitch := 0.0
	if subtle_camera_drift and not auto_rotate and not _dragging and not _has_transition:
		drift_yaw = sin(_drift_time * 0.24) * 1.1 * _drift_blend
		drift_pitch = sin(_drift_time * 0.19) * 0.30 * _drift_blend

	var yaw := deg_to_rad(_yaw_deg + drift_yaw)
	var pitch := deg_to_rad(_pitch_deg + drift_pitch)
	var offset := (
		Vector3(
			cos(pitch) * sin(yaw),
			sin(pitch),
			cos(pitch) * cos(yaw),
		)
		* _distance
	)
	var cam_pos := _target_center + offset
	_camera.look_at_from_position(cam_pos, _target_center, Vector3.UP)
	if absf(_screen_shift_right) > 0.001 or absf(_screen_shift_up) > 0.001:
		var cam_basis := _camera.global_transform.basis
		var shift_vec := cam_basis.x * _screen_shift_right + cam_basis.y * _screen_shift_up
		_camera.look_at_from_position(
			cam_pos + shift_vec, _target_center + shift_vec, Vector3.UP
		)
