class_name ShowroomStage
extends Node3D

const MIN_PITCH_DEG: float = -4.0
const MAX_PITCH_DEG: float = 68.0
const ORBIT_SENSITIVITY: float = 0.34
const INERTIA_DAMPING: float = 5.2

@export var auto_rotate: bool = true
@export var auto_rotate_speed_deg: float = 11.0
@export var default_yaw_deg: float = 138.0
@export var default_pitch_deg: float = 13.0
@export var default_distance: float = 6.2
@export var screen_shift_right: float = 0.0

var _yaw_deg: float = 138.0
var _pitch_deg: float = 13.0
var _distance: float = 6.2
var _min_distance: float = 3.6
var _max_distance: float = 11.5
var _yaw_vel: float = 0.0
var _pitch_vel: float = 0.0
var _dragging: bool = false
var _accent_color: Color = Color(0.96, 0.45, 0.14, 1.0)
var _target_center: Vector3 = Vector3(0.0, 0.56, 0.0)
var _goal_yaw_deg: float = 138.0
var _goal_pitch_deg: float = 13.0
var _goal_distance: float = 6.2
var _has_transition: bool = false

var _camera: Camera3D
var _car_mount: Node3D
var _turntable_mat: ShaderMaterial
var _strip_mats: Array[StandardMaterial3D] = []
var _spot_light: SpotLight3D


func _ready() -> void:
	_yaw_deg = default_yaw_deg
	_pitch_deg = default_pitch_deg
	_distance = default_distance
	_build_environment()
	_build_hangar_geometry()
	_apply_camera_transform()


func _process(delta: float) -> void:
	var dirty := false
	if _has_transition and not _dragging:
		var w := 1.0 - exp(-7.0 * delta)
		_yaw_deg += wrapf(_goal_yaw_deg - _yaw_deg, -180.0, 180.0) * w
		_pitch_deg = lerpf(_pitch_deg, _goal_pitch_deg, w)
		_distance = lerpf(_distance, _goal_distance, w)
		if (
			absf(wrapf(_goal_yaw_deg - _yaw_deg, -180.0, 180.0)) < 0.15
			and absf(_pitch_deg - _goal_pitch_deg) < 0.12
			and absf(_distance - _goal_distance) < 0.02
		):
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

	if dirty:
		_apply_camera_transform()


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				reset_view()
				return
			_dragging = mb.pressed
			if _dragging:
				_has_transition = false
				_yaw_vel = 0.0
				_pitch_vel = 0.0
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_has_transition = false
			_distance = clampf(_distance - 0.42, _min_distance, _max_distance)
			_apply_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_has_transition = false
			_distance = clampf(_distance + 0.42, _min_distance, _max_distance)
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
		_has_transition = false
		_yaw_deg += pg.delta.x * 2.4
		_pitch_deg = clampf(_pitch_deg - pg.delta.y * 1.6, MIN_PITCH_DEG, MAX_PITCH_DEG)
		_apply_camera_transform()
	elif event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		if mg.factor > 0.0:
			_has_transition = false
			_distance = clampf(_distance / mg.factor, _min_distance, _max_distance)
			_apply_camera_transform()


func show_car(car_id: String, accent: Color) -> void:
	for child in _car_mount.get_children():
		_car_mount.remove_child(child)
		child.queue_free()

	var visual := GameState.instantiate_car_visual(car_id)
	_car_mount.add_child(visual)

	var bsize: Vector3 = visual.get_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	_target_center = Vector3(0.0, bsize.y * 0.34, 0.0)
	var radius := bsize.length() * 0.5
	default_distance = clampf(radius * 2.68, 5.8, 8.2)
	_min_distance = maxf(radius * 1.35, 3.3)
	_max_distance = radius * 4.5
	_goal_distance = default_distance
	_distance = clampf(_distance, _min_distance, _max_distance)

	set_accent_color(accent)
	_apply_camera_transform()


func set_accent_color(accent: Color) -> void:
	_accent_color = accent
	if _turntable_mat != null:
		_turntable_mat.set_shader_parameter("ring_color", accent)
	for mat in _strip_mats:
		mat.albedo_color = accent.lerp(Color.WHITE, 0.35)
		mat.emission = accent
	if _spot_light != null:
		_spot_light.light_color = accent.lerp(Color.WHITE, 0.72)


func reset_view() -> void:
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_goal_yaw_deg = default_yaw_deg
	_goal_pitch_deg = default_pitch_deg
	_goal_distance = default_distance
	_has_transition = true


func set_camera_angles(yaw_deg: float, pitch_deg: float, distance: float) -> void:
	_has_transition = false
	_yaw_deg = yaw_deg
	_pitch_deg = pitch_deg
	_distance = distance
	_apply_camera_transform()


func _build_environment() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.04, 0.055, 0.095, 1.0)
	sky_mat.sky_horizon_color = Color(0.14, 0.19, 0.28, 1.0)
	sky_mat.ground_bottom_color = Color(0.03, 0.038, 0.06, 1.0)
	sky_mat.ground_horizon_color = Color(0.10, 0.13, 0.19, 1.0)
	sky_mat.energy_multiplier = 1.15
	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.042, 0.052, 0.078, 1.0)
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.05
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.1
	var is_mobile := OS.has_feature("android") or OS.has_feature("ios")
	env.ssao_enabled = not is_mobile
	env.ssao_intensity = 1.1
	env.glow_enabled = not is_mobile
	env.glow_intensity = 0.34
	env.glow_bloom = 0.08
	env.fog_enabled = true
	env.fog_light_color = Color(0.06, 0.08, 0.125, 1.0)
	env.fog_density = 0.018

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var key_light := DirectionalLight3D.new()
	key_light.rotation_degrees = Vector3(-42.0, 38.0, 0.0)
	key_light.light_color = Color(1.0, 0.96, 0.91, 1.0)
	key_light.light_energy = 1.55
	key_light.shadow_enabled = true
	key_light.shadow_blur = 1.8
	key_light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	key_light.directional_shadow_max_distance = 22.0
	add_child(key_light)

	var rim_light := DirectionalLight3D.new()
	rim_light.rotation_degrees = Vector3(-24.0, -142.0, 0.0)
	rim_light.light_color = Color(0.62, 0.80, 1.0, 1.0)
	rim_light.light_energy = 1.0
	add_child(rim_light)

	_spot_light = SpotLight3D.new()
	_spot_light.position = Vector3(0.0, 6.2, 0.0)
	_spot_light.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	_spot_light.light_energy = 4.6
	_spot_light.spot_range = 14.0
	_spot_light.spot_angle = 48.0
	_spot_light.spot_attenuation = 0.8
	add_child(_spot_light)

	_camera = Camera3D.new()
	_camera.fov = 40.0
	_camera.near = 0.1
	_camera.far = 120.0
	add_child(_camera)

	_car_mount = Node3D.new()
	_car_mount.name = "CarMount"
	add_child(_car_mount)


func _build_hangar_geometry() -> void:
	# Glossy hangar floor
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(72.0, 72.0)
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_texture = ProcTextures.get_hangar_floor()
	floor_mat.uv1_scale = Vector3(24.0, 24.0, 1.0)
	floor_mat.roughness = 0.34
	floor_mat.metallic = 0.28
	floor_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	var floor_mi := MeshInstance3D.new()
	floor_mi.mesh = floor_mesh
	floor_mi.material_override = floor_mat
	floor_mi.position.y = -0.012
	add_child(floor_mi)

	# Glowing turntable disc
	var tt_mesh := QuadMesh.new()
	tt_mesh.size = Vector2(6.6, 6.6)
	_turntable_mat = ShaderMaterial.new()
	_turntable_mat.shader = preload("res://shaders/turntable.gdshader")
	_turntable_mat.set_shader_parameter("base_color", Color(0.08, 0.095, 0.13, 1.0))
	_turntable_mat.set_shader_parameter("ring_color", _accent_color)
	_turntable_mat.set_shader_parameter("disc_radius", 3.1)
	_turntable_mat.set_shader_parameter("inner_fade", 0.65)
	var tt_mi := MeshInstance3D.new()
	tt_mi.mesh = tt_mesh
	tt_mi.material_override = _turntable_mat
	tt_mi.rotation.x = -PI * 0.5
	tt_mi.position.y = -0.002
	add_child(tt_mi)

	# Surrounding architectural light pillars (Asphalt 8 hangar vibe)
	var pillar_mat := StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(0.09, 0.105, 0.14, 1.0)
	pillar_mat.roughness = 0.65
	pillar_mat.metallic = 0.35

	var accent_strip_mat := StandardMaterial3D.new()
	accent_strip_mat.albedo_color = _accent_color.lerp(Color.WHITE, 0.35)
	accent_strip_mat.emission_enabled = true
	accent_strip_mat.emission = _accent_color
	accent_strip_mat.emission_energy_multiplier = 2.4
	_strip_mats.append(accent_strip_mat)

	var cool_strip_mat := StandardMaterial3D.new()
	cool_strip_mat.albedo_color = Color(0.75, 0.88, 1.0, 1.0)
	cool_strip_mat.emission_enabled = true
	cool_strip_mat.emission = Color(0.45, 0.72, 1.0, 1.0)
	cool_strip_mat.emission_energy_multiplier = 1.65

	var num_pillars := 10
	var ring_radius := 13.5
	for i in range(num_pillars):
		var angle := (TAU / float(num_pillars)) * float(i)
		var px := cos(angle) * ring_radius
		var pz := sin(angle) * ring_radius

		var pillar := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.65, 9.0, 1.2)
		pillar.mesh = box
		pillar.material_override = pillar_mat
		pillar.position = Vector3(px, 4.5, pz)
		pillar.look_at_from_position(pillar.position, Vector3(0.0, 4.5, 0.0), Vector3.UP)
		add_child(pillar)

		var strip := MeshInstance3D.new()
		var sbox := BoxMesh.new()
		sbox.size = Vector3(0.10, 6.2, 0.10)
		strip.mesh = sbox
		strip.material_override = accent_strip_mat if (i % 2 == 0) else cool_strip_mat
		strip.position = Vector3(0.0, -0.4, -0.62)
		pillar.add_child(strip)

	# Overhead studio light strips
	for offset_z in [-2.8, 0.0, 2.8]:
		var beam := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(9.5, 0.10, 0.32)
		beam.mesh = bm
		beam.material_override = cool_strip_mat if offset_z != 0.0 else accent_strip_mat
		beam.position = Vector3(0.0, 6.8, offset_z)
		add_child(beam)


func _apply_camera_transform() -> void:
	if _camera == null:
		return
	var yaw := deg_to_rad(_yaw_deg)
	var pitch := deg_to_rad(_pitch_deg)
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
	# Shift look target toward camera's local right so car renders cleanly left of right-side menu.
	if absf(screen_shift_right) > 0.001:
		var cam_right := _camera.global_transform.basis.x
		var shifted_target := _target_center + cam_right * screen_shift_right
		_camera.look_at_from_position(cam_pos + cam_right * screen_shift_right, shifted_target)
