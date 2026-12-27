class_name ChaseCamera
extends Camera3D

# 100% NFS 17 (`ChaseCameraController`, libapp.so 0x94a70 + tweaks.sb) aligned dynamic chase camera:
# - Velocity-blended heading: 2D SLERP(carFwd, velDir, speedBlend * lerp(0.38, 0.84, driftFactor))
# - Low-slung speed-reactive LookFrom/LookAt (Y: 1.45->1.20, Z: 4.70->4.00, LookAtY: 0.40->0.80)
# - Dynamic FOV (50 -> 75 deg + 8 deg Nitro)
# - Authentic accel pull (+0.50m), brake push (-0.45m), gear-shift punch (-0.60m), nitro pull (+0.31m)
# - Lateral cornering sway (max 0.47m @ 11 m/s lateral speed) applied to LookFrom & LookAt
var target: ArcadeCar
var view_mode: int = 0

var _presets: Array[Dictionary] = []
var _cfg: Dictionary = {}

var _cam_yaw: float = 0.0
var _smooth_lat: float = 0.0
var _smooth_long_z: float = 0.0
var _target_long_z: float = 0.0
var _smooth_nitro_z: float = 0.0
var _smooth_roll: float = 0.0
var _smooth_fov: float = 50.0
var _was_shifting: bool = false
var _reverse_timer: float = 0.0
var _shake_time: float = 0.0
var _initialized: bool = false


func _ready() -> void:
	# Run strictly AFTER ArcadeCar._physics_process so camera never trails by 1 extra tick.
	process_physics_priority = 10
	_build_presets()
	fov = float(_presets[0]["fov_low"])
	_smooth_fov = fov
	near = 0.35
	far = 900.0


func _build_presets() -> void:
	_cfg = GameState.get_nfs17_camera_spec()
	# NFS17 TargetTransform sits at the RigidBody CoM (~0.45m above wheel contact), whereas
	# ArcadeCar origin sits flush on the road surface (y = 0). Add CoM height offset so the
	# camera looks cleanly over the roof/spoiler onto the road ahead just like NFS17!
	var lf_lo_y := float(_cfg.get("look_from_low_y", 1.45)) + 0.40
	var lf_hi_y := float(_cfg.get("look_from_high_y", 1.20)) + 0.44
	var lf_lo_z := float(_cfg.get("look_from_low_z", 4.70)) + 0.45
	var lf_hi_z := float(_cfg.get("look_from_high_z", 4.00)) + 0.55
	var la_lo_y := float(_cfg.get("look_at_low_y", 0.40)) + 0.62
	var la_hi_y := float(_cfg.get("look_at_high_y", 0.80)) + 0.48
	var fov_lo := float(_cfg.get("fov_low", 50.0)) + 6.0
	var fov_hi := float(_cfg.get("fov_high", 75.0)) + 2.0
	var fov_nos := float(_cfg.get("nitro_max_fov", 8.0))

	_presets = [
		{
			"name": "追尾",
			"nfs17_chase": true,
			"back_low": lf_lo_z,
			"back_high": lf_hi_z,
			"height_low": lf_lo_y,
			"height_high": lf_hi_y,
			"look_at_low_y": la_lo_y,
			"look_at_high_y": la_hi_y,
			"fov_low": fov_lo,
			"fov_high": fov_hi,
			"fov_nitro": fov_nos,
			"tilt_deg": 1.8,
			"is_hood": false,
		},
		{
			"name": "远距",
			"nfs17_chase": true,
			"back_low": lf_lo_z + 0.85,
			"back_high": lf_hi_z + 0.75,
			"height_low": lf_lo_y + 0.30,
			"height_high": lf_hi_y + 0.32,
			"look_at_low_y": la_lo_y + 0.18,
			"look_at_high_y": la_hi_y + 0.14,
			"fov_low": fov_lo + 4.0,
			"fov_high": fov_hi + 2.0,
			"fov_nitro": fov_nos,
			"tilt_deg": 2.2,
			"is_hood": false,
		},
		{
			"name": "车头",
			"nfs17_chase": false,
			"back_low": -1.75,
			"back_high": -1.75,
			"height_low": 1.12,
			"height_high": 1.10,
			"look_ahead": 30.0,
			"look_height": 0.96,
			"fov_low": 62.0,
			"fov_high": 74.0,
			"fov_nitro": 6.0,
			"tilt_deg": 1.2,
			"is_hood": true,
		},
		{
			"name": "保险杠",
			"nfs17_chase": false,
			"back_low": -2.35,
			"back_high": -2.35,
			"height_low": 0.62,
			"height_high": 0.58,
			"look_ahead": 32.0,
			"look_height": 0.62,
			"fov_low": 65.0,
			"fov_high": 76.0,
			"fov_nitro": 6.5,
			"tilt_deg": 1.0,
			"is_hood": true,
		},
	]


func set_target(car: ArcadeCar) -> void:
	target = car
	if _presets.is_empty():
		_build_presets()
	_initialized = false
	snap_immediately()


func cycle_view() -> int:
	view_mode = (view_mode + 1) % _presets.size()
	return view_mode


func get_view_name() -> String:
	if _presets.is_empty():
		return "追尾"
	return str(_presets[view_mode]["name"])


func snap_immediately() -> void:
	if target == null or not is_instance_valid(target):
		return
	if _presets.is_empty():
		_build_presets()
	var preset: Dictionary = _presets[view_mode]
	_cam_yaw = target.get_heading_rad()
	_smooth_lat = 0.0
	_smooth_long_z = 0.0
	_target_long_z = 0.0
	_smooth_nitro_z = 0.0
	_smooth_roll = 0.0
	_was_shifting = false
	_reverse_timer = 0.0
	_smooth_fov = float(preset["fov_low"])
	fov = _smooth_fov
	var pose := _compute_pose(preset, _cam_yaw, 0.0, 0.0, 0.0)
	look_at_from_position(pose["pos"], pose["look"], Vector3.UP)
	_initialized = true


static func _slerp_dir_xz(a: Vector3, b: Vector3, w: float) -> Vector3:
	var d := clampf(a.x * b.x + a.z * b.z, -1.0, 1.0)
	if d > 0.999:
		var lin := a * (1.0 - w) + b * w
		lin.y = 0.0
		return lin.normalized() if lin.length_squared() > 1e-6 else a
	var theta := acos(d)
	var sin_t := sin(theta)
	if absf(sin_t) < 1e-5:
		return a
	var inv_s := 1.0 / sin_t
	var res := a * (sin((1.0 - w) * theta) * inv_s) + b * (sin(w * theta) * inv_s)
	res.y = 0.0
	return res.normalized() if res.length_squared() > 1e-6 else a


func _physics_process(delta: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	if _presets.is_empty():
		_build_presets()
	if not _initialized:
		snap_immediately()
		return

	var preset: Dictionary = _presets[view_mode]
	var is_hood := bool(preset["is_hood"])
	var local_v := target.get_local_velocity_si()  # x = lat m/s, y = fwd m/s
	var v_lat := local_v.x
	var v_fwd := local_v.y
	var spd_mag := local_v.length()
	var max_kph := maxf(target.get_max_speed_kmh(), 240.0)
	var fov_max_frac := float(_cfg.get("fov_max_speed_fraction", 0.85))
	var norm_spd := clampf(target.displayed_kmh / max_kph, 0.0, 1.0)
	var t_spd := clampf(norm_spd / maxf(fov_max_frac, 0.1), 0.0, 1.0)
	var speed_frac_sq := t_spd * t_spd
	# Short impulses at launch, ignition and impact. Cruise keeps a stable horizon.
	_shake_time = fmod(_shake_time + delta * 55.0, TAU * 100.0)
	var kick := target.launch_pulse * 0.65 + target.boost_kick
	var shake := target.boost_power * 0.009 + kick * 0.018 + target.impact_pulse * 0.095
	var jitter := target.get_right_dir() * sin(_shake_time) + Vector3.UP * cos(_shake_time * 1.37) * 0.75
	var extra_fov := float(preset["fov_nitro"]) * target.boost_power + kick * 5.0

	if is_hood:
		_cam_yaw = target.get_heading_rad()
		var roll_src := clampf(target.get_steer_visual() * 0.65, -1.0, 1.0) * t_spd
		_smooth_roll = lerpf(_smooth_roll, deg_to_rad(float(preset["tilt_deg"])) * roll_src, 1.0 - exp(-8.0 * delta))
		var pose_h := _compute_pose(preset, _cam_yaw, 0.0, 0.0, speed_frac_sq)
		var pos_h: Vector3 = pose_h["pos"]
		pos_h += jitter * shake * 0.5
		look_at_from_position(pos_h, pose_h["look"], Vector3.UP)
		if absf(_smooth_roll) > 0.0005:
			global_transform.basis = global_transform.basis.rotated(-global_transform.basis.z, -_smooth_roll)
		var target_fov_h := lerpf(float(preset["fov_low"]), float(preset["fov_high"]), speed_frac_sq) + extra_fov
		_smooth_fov = lerpf(_smooth_fov, target_fov_h, 1.0 - exp(-7.5 * delta))
		fov = _smooth_fov
		return

	# 1. Exact NFS17 Heading / Yaw Update (`0x95010`)
	var car_fwd := target.get_forward_dir()
	var vel_dir := target.get_world_velocity_dir()
	var signed_spd := (spd_mag if v_fwd > 0.0 else (-spd_mag if v_fwd < 0.0 else 0.0))
	if signed_spd < -0.5:
		_reverse_timer += delta
	else:
		_reverse_timer = 0.0

	var min_rev_time := float(_cfg.get("min_reverse_time", 2.0))
	var min_rev_mps := float(_cfg.get("min_reverse_speed_kph", 25.0)) / 3.6
	var target_dir := car_fwd
	if _reverse_timer > min_rev_time and v_fwd < -min_rev_mps:
		target_dir = -car_fwd
	elif spd_mag > 0.5:
		var start_sw := float(_cfg.get("start_switch_speed_mps", 4.0))
		var end_sw := maxf(float(_cfg.get("end_switch_speed_mps", 5.0)), 0.5)
		var speed_blend := clampf((signed_spd - start_sw) / end_sw, 0.0, 1.0)
		var vel_fac_grip := float(_cfg.get("vel_dir_factor", 0.38))
		var vel_fac_drift := float(_cfg.get("drift_vel_dir_factor", 0.84))
		var vel_factor := lerpf(vel_fac_grip, vel_fac_drift, target.get_drift_factor())
		target_dir = _slerp_dir_xz(car_fwd, vel_dir, speed_blend * vel_factor)

	var target_yaw := atan2(-target_dir.x, -target_dir.z)
	var yaw_err := wrapf(target_yaw - _cam_yaw, -PI, PI)
	var yaw_speed := float(_cfg.get("yaw_speed", 5.0))
	_cam_yaw = wrapf(_cam_yaw + clampf(delta * yaw_speed, 0.0, 1.0) * yaw_err, -PI, PI)

	# 2. Exact NFS17 Lateral Sway (`0x96180`)
	var lat_max_spd := maxf(float(_cfg.get("lat_max_speed", 11.0)), 1.0)
	var lat_max_off := float(_cfg.get("lat_max_offset", 0.47))
	var lat_filt := clampf(float(_cfg.get("lat_filter", 0.86)), 0.05, 0.999)
	var target_lat := clampf(v_lat / lat_max_spd, -1.0, 1.0) * lat_max_off
	_smooth_lat += (target_lat - _smooth_lat) * (1.0 - pow(1.0 - lat_filt, delta))

	# 3. Exact NFS17 Longitudinal Accel / Brake / Gear-Shift Punch (`0x96440`)
	var target_z := 0.0
	var z_filt := float(_cfg.get("decel_filter", 0.85))
	var shift_lim := float(_cfg.get("gear_change_limit", -0.19))
	if absf(v_fwd) < 0.05:
		target_z = 0.0
		z_filt = float(_cfg.get("decel_filter", 0.85))
	elif target.is_braking:
		target_z = -float(_cfg.get("decel_extent", 0.45))
		z_filt = float(_cfg.get("decel_filter", 0.85))
	elif target.is_shifting and _smooth_long_z > shift_lim:
		if _was_shifting:
			target_z = _target_long_z
			z_filt = float(_cfg.get("gear_change_filter", 0.70))
		else:
			target_z = maxf(_smooth_long_z - float(_cfg.get("gear_change_extent", 0.60)), shift_lim)
			z_filt = float(_cfg.get("gear_change_filter", 0.70))
	else:
		var acc_max := maxf(float(_cfg.get("accel_max", 7.7)), 1.0)
		var acc_ext := float(_cfg.get("accel_extent", 0.50))
		target_z = acc_ext * clampf(target.get_forward_accel_si() / acc_max, 0.0, 1.0)
		z_filt = float(_cfg.get("accel_filter", 0.76))
	_target_long_z = target_z
	_smooth_long_z += (target_z - _smooth_long_z) * (1.0 - pow(1.0 - clampf(z_filt, 0.05, 0.999), delta))
	_was_shifting = target.is_shifting

	# 4. Exact NFS17 Nitro Longitudinal Pull (`0x94bff`)
	var nos_off := float(_cfg.get("nitro_max_look_from_offset", 0.31))
	var nos_filt := clampf(float(_cfg.get("nitro_look_from_filter", 0.60)), 0.05, 0.999)
	var target_nos_z := nos_off * target.boost_power
	_smooth_nitro_z += (target_nos_z - _smooth_nitro_z) * (1.0 - pow(1.0 - nos_filt, delta * 8.0))

	# 5. Subtle horizon bank into corners/drifts
	var roll_src := (target.get_drift_dir() * 0.90 if target.is_drifting else target.get_steer_visual() * 0.65) * t_spd
	var goal_roll := deg_to_rad(float(preset["tilt_deg"])) * roll_src
	_smooth_roll = lerpf(_smooth_roll, goal_roll, 1.0 - exp(-6.5 * delta))

	var extra_back := _smooth_long_z + _smooth_nitro_z + 0.20 * kick
	var pose := _compute_pose(preset, _cam_yaw, _smooth_lat, extra_back, speed_frac_sq)
	var final_pos: Vector3 = pose["pos"]
	var final_look: Vector3 = pose["look"]
	final_pos.y = maxf(final_pos.y, target.global_position.y + 0.55)

	final_pos += jitter * shake

	look_at_from_position(final_pos, final_look, Vector3.UP)
	if absf(_smooth_roll) > 0.0005:
		var view_fwd := -global_transform.basis.z
		global_transform.basis = global_transform.basis.rotated(view_fwd, -_smooth_roll)

	# 6. Dynamic NFS17 FOV (50 -> 75 + 8 Nitro) (`0x95d00`)
	var target_fov := (
		lerpf(float(preset["fov_low"]), float(preset["fov_high"]), speed_frac_sq)
		+ extra_fov
	)
	var fov_filt_rate := clampf(float(_cfg.get("fov_filter", 10.0)) * 0.65, 3.0, 12.0)
	_smooth_fov = lerpf(_smooth_fov, target_fov, 1.0 - exp(-fov_filt_rate * delta))
	fov = _smooth_fov


func _compute_pose(
	preset: Dictionary, yaw_rad: float, lat_offset: float, extra_back: float, speed_frac_sq: float
) -> Dictionary:
	var origin := target.global_position
	var cam_fwd := Vector3(-sin(yaw_rad), 0.0, -cos(yaw_rad))
	var cam_right := Vector3(cos(yaw_rad), 0.0, -sin(yaw_rad))
	var car_fwd := target.get_forward_dir()

	if bool(preset["is_hood"]):
		var height_h := lerpf(float(preset["height_low"]), float(preset["height_high"]), speed_frac_sq)
		var pos_h := origin - cam_fwd * float(preset["back_low"]) + Vector3(0.0, height_h, 0.0)
		var look_h := origin + car_fwd * float(preset["look_ahead"]) + Vector3(0.0, float(preset["look_height"]), 0.0)
		return {"pos": pos_h, "look": look_h}

	var back := lerpf(float(preset["back_low"]), float(preset["back_high"]), speed_frac_sq) + extra_back
	var height := lerpf(float(preset["height_low"]), float(preset["height_high"]), speed_frac_sq)
	var look_y := lerpf(float(preset["look_at_low_y"]), float(preset["look_at_high_y"]), speed_frac_sq)
	var lat_from_sc := float(_cfg.get("lat_to_look_from_scale", 1.0))
	var lat_at_sc := float(_cfg.get("lat_to_look_at_scale", 1.0))
	var lat_vec := -cam_right * lat_offset

	var pos := origin - cam_fwd * back + lat_vec * lat_from_sc + Vector3(0.0, height, 0.0)
	var look := origin + lat_vec * lat_at_sc + Vector3(0.0, look_y, 0.0)
	return {"pos": pos, "look": look}
