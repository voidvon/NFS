class_name ChaseCamera
extends Camera3D

# Camera presets calibrated from NFS:MW (2005) GLOBAL/attributes.bin `camerainfo`
# (converted 4:3 horizontal FOV -> 16:9 vertical FOV), with car-frame distance lock
# so the car never shrinks or runs away from the camera at high speed!
var target: ArcadeCar
var view_mode: int = 0

var _presets: Array[Dictionary] = []

var _cam_yaw: float = 0.0
var _smooth_lat: float = 0.0
var _smooth_roll: float = 0.0
var _smooth_pull: float = 0.0
var _smooth_accel_offset: float = 0.0
var _prev_speed: float = 0.0
var _shake_time: float = 0.0
var _initialized: bool = false


func _ready() -> void:
	# Run strictly AFTER ArcadeCar._physics_process so camera never trails by 1 extra tick.
	process_physics_priority = 10
	_build_presets_from_nfsmw()
	fov = float(_presets[0]["fov_low"])
	near = 0.35
	far = 900.0


func _build_presets_from_nfsmw() -> void:
	var close_spec := GameState.get_camera_spec("close")
	var far_spec := GameState.get_camera_spec("far")
	var hood_spec := GameState.get_camera_spec("hood")
	var bumper_spec := GameState.get_camera_spec("bumper")
	var drift_spec := GameState.get_camera_spec("drift")

	var close_base := absf(float(close_spec.get("lag_low_m", -4.70)))
	var close_h_lo := float(close_spec.get("height_low_m", 1.62))
	var close_h_hi := float(close_spec.get("height_high_m", 1.70))
	var close_fov := float(close_spec.get("vfov_low", 62.5))

	var far_base := absf(float(far_spec.get("lag_low_m", -5.44)))
	var far_h_lo := float(far_spec.get("height_low_m", 1.70))
	var far_h_hi := float(far_spec.get("height_high_m", 1.85))
	var far_fov := float(far_spec.get("vfov_low", 73.7))

	var hood_fov_lo := float(hood_spec.get("vfov_low", 64.4))
	var hood_fov_hi := float(hood_spec.get("vfov_high", 73.7))
	var bumper_fov_lo := float(bumper_spec.get("vfov_low", 67.1))
	var bumper_fov_hi := float(bumper_spec.get("vfov_high", 73.7))
	var drift_fov_hi := clampf(float(drift_spec.get("vfov_high", 70.0)), 64.0, 74.0)

	_presets = [
		{
			"name": "近距",
			"back_low": close_base,
			"back_high": close_base + 0.55,
			"height_low": close_h_lo,
			"height_high": close_h_hi,
			"look_ahead": 18.0,
			"look_height": 1.06,
			"fov_low": close_fov,
			"fov_high": close_fov + 6.5,
			"fov_nitro": 5.0,
			"yaw_rate": 7.6,
			"yaw_rate_drift": 4.4,
			"tilt_deg": 2.2,
			"lat_swing": 0.62,
			"nitro_pull": 0.28,
			"is_hood": false,
		},
		{
			"name": "远距",
			"back_low": far_base,
			"back_high": far_base + 0.72,
			"height_low": far_h_lo,
			"height_high": far_h_hi,
			"look_ahead": 16.5,
			"look_height": 1.12,
			"fov_low": minf(far_fov, 69.0),
			"fov_high": minf(far_fov + 3.0, 74.0),
			"fov_nitro": 4.5,
			"yaw_rate": 5.8,
			"yaw_rate_drift": 3.5,
			"tilt_deg": 2.8,
			"lat_swing": 0.88,
			"nitro_pull": 0.34,
			"is_hood": false,
		},
		{
			"name": "漂移",
			"back_low": close_base + 0.45,
			"back_high": close_base + 0.95,
			"height_low": close_h_lo + 0.14,
			"height_high": close_h_hi + 0.20,
			"look_ahead": 16.5,
			"look_height": 1.08,
			"fov_low": 64.0,
			"fov_high": drift_fov_hi,
			"fov_nitro": 4.8,
			"yaw_rate": 5.5,
			"yaw_rate_drift": 3.1,
			"tilt_deg": 3.5,
			"lat_swing": 1.25,
			"nitro_pull": 0.30,
			"is_hood": false,
		},
		{
			"name": "车头",
			"back_low": -1.75,
			"back_high": -1.75,
			"height_low": 1.12,
			"height_high": 1.10,
			"look_ahead": 30.0,
			"look_height": 0.96,
			"fov_low": hood_fov_lo,
			"fov_high": hood_fov_hi,
			"fov_nitro": 4.5,
			"yaw_rate": 24.0,
			"yaw_rate_drift": 24.0,
			"tilt_deg": 1.4,
			"lat_swing": 0.0,
			"nitro_pull": 0.0,
			"is_hood": true,
		},
		{
			"name": "保险杠",
			"back_low": -2.35,
			"back_high": -2.35,
			"height_low": 0.66,
			"height_high": 0.62,
			"look_ahead": 32.0,
			"look_height": 0.72,
			"fov_low": bumper_fov_lo,
			"fov_high": bumper_fov_hi,
			"fov_nitro": 5.0,
			"yaw_rate": 24.0,
			"yaw_rate_drift": 24.0,
			"tilt_deg": 1.2,
			"lat_swing": 0.0,
			"nitro_pull": 0.0,
			"is_hood": true,
		},
	]


func set_target(car: ArcadeCar) -> void:
	target = car
	if _presets.is_empty():
		_build_presets_from_nfsmw()
	_initialized = false
	snap_immediately()


func cycle_view() -> int:
	view_mode = (view_mode + 1) % _presets.size()
	return view_mode


func get_view_name() -> String:
	if _presets.is_empty():
		return "近距"
	return str(_presets[view_mode]["name"])


func snap_immediately() -> void:
	if target == null or not is_instance_valid(target):
		return
	if _presets.is_empty():
		_build_presets_from_nfsmw()
	_cam_yaw = target.get_heading_rad()
	_smooth_lat = 0.0
	_smooth_roll = 0.0
	_smooth_pull = 0.0
	_smooth_accel_offset = 0.0
	_prev_speed = target.current_speed_mps
	var desired := _compute_desired(_cam_yaw, 0.0, 0.0, 0.0)
	look_at_from_position(desired["pos"], desired["look"], Vector3.UP)
	_initialized = true


func _physics_process(delta: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	if _presets.is_empty():
		_build_presets_from_nfsmw()

	var preset: Dictionary = _presets[view_mode]
	var is_hood := bool(preset["is_hood"])
	var car_yaw := target.get_heading_rad()
	var steer_vis := target.get_steer_visual()
	var drift_dir := target.get_drift_dir()
	var cur_spd := target.current_speed_mps
	var spd_ratio := clampf(target.displayed_kmh / 320.0, 0.0, 1.0)

	if not _initialized:
		snap_immediately()
		return

	# Tiny bounded elastic kick on hard acceleration/braking/shifts (±0.20 m max).
	var inst_accel := (cur_spd - _prev_speed) / maxf(delta, 0.001)
	_prev_speed = cur_spd
	var goal_accel_off := 0.0 if is_hood else clampf(inst_accel * 0.022, -0.16, 0.20)
	_smooth_accel_offset = lerpf(_smooth_accel_offset, goal_accel_off, 1.0 - exp(-6.0 * delta))

	var yaw_rate := float(preset["yaw_rate_drift"] if target.is_drifting else preset["yaw_rate"])
	_cam_yaw = lerp_angle(_cam_yaw, car_yaw, 1.0 - exp(-yaw_rate * delta))

	var lat_source := (drift_dir * 1.15 if target.is_drifting else steer_vis * 0.65) * spd_ratio
	var goal_lat := lat_source * float(preset["lat_swing"])
	_smooth_lat = lerpf(_smooth_lat, goal_lat, 1.0 - exp(-5.6 * delta))

	var goal_pull := float(preset["nitro_pull"]) if target.is_boosting else 0.0
	_smooth_pull = lerpf(_smooth_pull, goal_pull, 1.0 - exp(-6.5 * delta))

	var tilt_source := (drift_dir * 1.0 if target.is_drifting else steer_vis * 0.72) * spd_ratio
	var goal_roll := deg_to_rad(float(preset["tilt_deg"])) * tilt_source
	_smooth_roll = lerpf(_smooth_roll, goal_roll, 1.0 - exp(-6.5 * delta))

	var extra_back := _smooth_accel_offset + _smooth_pull
	var desired := _compute_desired(_cam_yaw, _smooth_lat, extra_back, spd_ratio)
	var final_pos: Vector3 = desired["pos"]
	var final_look: Vector3 = desired["look"]
	# Relative to target elevation so camera dives cleanly inside underground underpasses (y < 0).
	final_pos.y = maxf(final_pos.y, target.global_position.y + 0.55)

	if target.is_boosting:
		_shake_time += delta * 52.0
		var amp := 0.018 if is_hood else 0.028
		final_pos += Vector3(sin(_shake_time) * amp, cos(_shake_time * 1.37) * amp * 0.65, 0.0)

	look_at_from_position(final_pos, final_look, Vector3.UP)
	if absf(_smooth_roll) > 0.0005:
		var view_fwd := -global_transform.basis.z
		global_transform.basis = global_transform.basis.rotated(view_fwd, -_smooth_roll)

	var target_fov := (
		lerpf(float(preset["fov_low"]), float(preset["fov_high"]), spd_ratio)
		+ (float(preset["fov_nitro"]) if target.is_boosting else 0.0)
	)
	fov = lerpf(fov, target_fov, 1.0 - exp(-6.5 * delta))


func _compute_desired(
	yaw_rad: float, lat_offset: float, extra_back: float, spd_ratio: float
) -> Dictionary:
	var preset: Dictionary = _presets[view_mode]
	var origin := target.global_position
	var cam_fwd := Vector3(-sin(yaw_rad), 0.0, -cos(yaw_rad))
	var cam_right := Vector3(cos(yaw_rad), 0.0, -sin(yaw_rad))
	var car_fwd := target.get_forward_dir()

	var back := lerpf(float(preset["back_low"]), float(preset["back_high"]), spd_ratio) + extra_back
	var height := lerpf(float(preset["height_low"]), float(preset["height_high"]), spd_ratio)
	if bool(preset["is_hood"]):
		var pos_h := origin - cam_fwd * float(preset["back_low"]) + Vector3(0.0, height, 0.0)
		var look_h := (
			origin
			+ car_fwd * float(preset["look_ahead"])
			+ Vector3(0.0, float(preset["look_height"]), 0.0)
		)
		return {"pos": pos_h, "look": look_h}

	var pos := origin - cam_fwd * back + cam_right * lat_offset + Vector3(0.0, height, 0.0)
	var look := (
		origin
		+ car_fwd * float(preset["look_ahead"])
		+ Vector3(0.0, float(preset["look_height"]), 0.0)
	)
	return {"pos": pos, "look": look}
