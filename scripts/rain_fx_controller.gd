class_name RainFxController
extends Node3D

# Clean, minimalist 3D spatial rain controller (inspired by NFS17's clean rain aesthetic):
# - 1 draw-call MultiMeshInstance3D of GPU-wrapped 3D raindrops (0 CPU particle loop, 0 textures)
# - True 3D depth occlusion around/behind the player car & perspective-radiating velocity streaks
# - Zero screen/lens droplet overlays (clean viewport, zero framebuffer copies)
# - Zero-raycast tunnel shelter fade via HuandaoTrackBuilder.is_position_in_tunnel()

const RAIN_STREAKS_SHADER_PATH: String = "res://shaders/rain_streaks_3d.gdshader"

const BOX_SIZE := Vector3(20.0, 10.5, 22.0)
const FORWARD_OFFSET := 8.5
const HEIGHT_OFFSET := 1.9

var _camera: Camera3D = null
var _target_car: ArcadeCar = null
var _track: HuandaoTrackBuilder = null

var _multi_mesh_inst: MultiMeshInstance3D = null
var _multi_mesh: MultiMesh = null
var _rain_mat: ShaderMaterial = null
var _quad_mesh: ArrayMesh = null

var _base_rain_intensity: float = 0.0
var _effective_rain: float = 0.0
var _tunnel_factor: float = 1.0  # 1.0 = open sky, 0.0 = sheltered inside tunnel
var _rain_time: float = 0.0
var _smooth_cam_vel: Vector3 = Vector3.ZERO
var _prev_cam_pos: Vector3 = Vector3.ZERO
var _has_prev_cam: bool = false
var _quality: String = GameState.GRAPHICS_QUALITY_MEDIUM
var _instance_count: int = 520
var _tunnel_check_accum: float = 0.0


func setup(camera: Camera3D, car: ArcadeCar, track: HuandaoTrackBuilder = null) -> void:
	_camera = camera
	_target_car = car
	_track = track
	_has_prev_cam = false
	_ensure_nodes()
	apply_graphics_quality(GameState.graphics_quality)
	_sync_visibility()


func set_target_car(car: ArcadeCar) -> void:
	_target_car = car


func set_rain_intensity(intensity: float) -> void:
	_base_rain_intensity = clampf(intensity, 0.0, 1.0)
	if _base_rain_intensity <= 0.005:
		_effective_rain = 0.0
	_sync_visibility()


func get_rain_intensity() -> float:
	return _base_rain_intensity


func apply_time_of_day(state: Dictionary) -> void:
	if state.is_empty():
		return
	var nf := clampf(float(state.get("night_factor", 0.0)), 0.0, 1.0)
	var dusk_w := sin(nf * PI)
	# Restrained atmospheric silver-cool daylight -> warm-violet dusk -> cool streetlight night.
	var col_day := Color(0.86, 0.91, 0.98)
	var col_dusk := Color(0.90, 0.85, 0.92)
	var col_night := Color(0.76, 0.85, 0.98)
	var rain_col := col_day.lerp(col_night, nf).lerp(col_dusk, dusk_w * 0.50)
	if _rain_mat != null:
		_rain_mat.set_shader_parameter("rain_color", rain_col)


func apply_graphics_quality(quality: String) -> void:
	_quality = quality
	var target_count := 520
	match quality:
		GameState.GRAPHICS_QUALITY_LOW:
			target_count = 320
		GameState.GRAPHICS_QUALITY_MEDIUM:
			target_count = 520
		_:
			target_count = 760

	if target_count != _instance_count or (_multi_mesh != null and _multi_mesh.instance_count != target_count):
		_instance_count = target_count
		_populate_multimesh(_instance_count)
	_sync_visibility()


func _ensure_nodes() -> void:
	if _quad_mesh == null:
		_quad_mesh = _build_streak_quad()

	if _multi_mesh_inst == null:
		_rain_mat = ShaderMaterial.new()
		_rain_mat.shader = load(RAIN_STREAKS_SHADER_PATH) as Shader
		_rain_mat.set_shader_parameter("rain_intensity", 0.0)
		_rain_mat.set_shader_parameter("box_size", BOX_SIZE)
		_rain_mat.set_shader_parameter("wind_world", Vector3(1.1, -15.8, 0.6))

		_multi_mesh = MultiMesh.new()
		_multi_mesh.transform_format = MultiMesh.TRANSFORM_3D
		_multi_mesh.use_custom_data = true
		_multi_mesh.mesh = _quad_mesh
		_populate_multimesh(_instance_count)

		_multi_mesh_inst = MultiMeshInstance3D.new()
		_multi_mesh_inst.name = "RainStreaks3D"
		_multi_mesh_inst.multimesh = _multi_mesh
		_multi_mesh_inst.material_override = _rain_mat
		_multi_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_multi_mesh_inst.extra_cull_margin = 48.0
		_multi_mesh_inst.visible = false
		add_child(_multi_mesh_inst)


func _build_streak_quad() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	# Unit quad centered at origin: x in [-0.5, 0.5], y in [-0.5, 0.5].
	# UV.y = 0 at trailing tail (-0.5), UV.y = 1 at leading head (+0.5).
	var bl := Vector3(-0.5, -0.5, 0.0)
	var br := Vector3(0.5, -0.5, 0.0)
	var tr := Vector3(0.5, 0.5, 0.0)
	var tl := Vector3(-0.5, 0.5, 0.0)

	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(bl)
	st.set_uv(Vector2(1.0, 0.0))
	st.add_vertex(br)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(tr)

	st.set_uv(Vector2(0.0, 0.0))
	st.add_vertex(bl)
	st.set_uv(Vector2(1.0, 1.0))
	st.add_vertex(tr)
	st.set_uv(Vector2(0.0, 1.0))
	st.add_vertex(tl)

	return st.commit()


func _populate_multimesh(count: int) -> void:
	if _multi_mesh == null:
		return
	_multi_mesh.instance_count = count
	var rng := RandomNumberGenerator.new()
	rng.seed = 20121030
	# Quasi-stratified horizontal distribution so raindrops never clump unnaturally.
	var ident := Transform3D.IDENTITY
	for i in range(count):
		_multi_mesh.set_instance_transform(i, ident)
		var rx := fposmod((float(i) + rng.randf()) / float(maxi(count, 1)) * 17.0, 1.0)
		var ry := rng.randf()
		var rz := fposmod((float(i) + rng.randf()) / float(maxi(count, 1)) * 29.0, 1.0)
		var style_seed := rng.randf()
		_multi_mesh.set_instance_custom_data(i, Color(rx, ry, rz, style_seed))


func _sync_visibility() -> void:
	var active := _base_rain_intensity > 0.005
	if _multi_mesh_inst != null:
		_multi_mesh_inst.visible = active


func _process(delta: float) -> void:
	if _base_rain_intensity <= 0.005 or _camera == null or not is_instance_valid(_camera):
		return

	var cam_pos := _camera.global_position
	var cam_fwd := -_camera.global_transform.basis.z
	cam_fwd.y = 0.0
	if cam_fwd.length_squared() > 1e-5:
		cam_fwd = cam_fwd.normalized()
	else:
		cam_fwd = Vector3.FORWARD

	# Center 3D rain box slightly ahead of camera so ~20% of drops pass between camera & car
	# and ~80% fall around/ahead of the player car with genuine 3D occlusion.
	var box_center := cam_pos + cam_fwd * FORWARD_OFFSET + Vector3(0.0, HEIGHT_OFFSET, 0.0)
	global_position = box_center
	global_rotation = Vector3.ZERO

	# Throttle tunnel shelter checks to ~10 Hz (zero raycasts, pure sample lookup).
	_tunnel_check_accum += delta
	if _tunnel_check_accum >= 0.10:
		_tunnel_check_accum = 0.0
		var sheltered := false
		if _track != null and is_instance_valid(_track):
			var hint := _target_car.get_track_hint_idx() if (_target_car != null and is_instance_valid(_target_car)) else -1
			sheltered = _track.is_position_in_tunnel(cam_pos, hint)
		var target_tunnel := 0.0 if sheltered else 1.0
		_tunnel_factor = move_toward(_tunnel_factor, target_tunnel, 0.38)

	var target_eff := _base_rain_intensity * _tunnel_factor
	_effective_rain = lerpf(_effective_rain, target_eff, 1.0 - exp(-10.0 * delta))

	# Camera world velocity drives true 3D perspective radiation of rain streaks.
	var raw_vel := Vector3.ZERO
	if _target_car != null and is_instance_valid(_target_car):
		raw_vel = _target_car.get_world_velocity_dir() * _target_car.current_speed_mps
	elif _has_prev_cam and delta > 0.0001:
		var dpos := cam_pos - _prev_cam_pos
		if dpos.length_squared() < 225.0:
			raw_vel = dpos / delta
	_prev_cam_pos = cam_pos
	_has_prev_cam = true

	_smooth_cam_vel = _smooth_cam_vel.lerp(raw_vel, 1.0 - exp(-12.0 * delta))
	_rain_time += delta

	if _rain_mat != null:
		_rain_mat.set_shader_parameter("rain_intensity", _effective_rain)
		_rain_mat.set_shader_parameter("rain_time", _rain_time)
		_rain_mat.set_shader_parameter("box_center", box_center)
		_rain_mat.set_shader_parameter("cam_vel_world", _smooth_cam_vel)
	if _multi_mesh_inst != null:
		_multi_mesh_inst.visible = _effective_rain > 0.008
