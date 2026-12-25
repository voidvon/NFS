class_name ArcadeCar
extends CharacterBody3D

# NFS:MW (2005) aligned handling:
# - True SI drivetrain (torque curve, 6/7-speed gearbox, aero drag, weight transfer, downforce)
# - 4-substep 2-axle slip-angle bicycle tire model driven by GLOBAL/attributes.bin values
# - Separate Footbrake (S/Down, shifts weight forward for turn-in) vs Handbrake (Space, kicks rear)
const WORLD_SPEED_DIVISOR: float = 1.60
const TIRE_SUBSTEPS: int = 4
const AIR_DENSITY: float = 1.225
const FRONTAL_AREA: float = 2.12
const DRIVETRAIN_EFF: float = 0.90
const ROLLING_RESIST: float = 0.014
const CG_HEIGHT: float = 0.48
const GRAVITY: float = 28.0
const SI_GRAVITY: float = 9.81
const REVERSE_SPEED_SI: float = 14.0
const DRIFT_MIN_HOLD_SEC: float = 0.18
const DRIFT_MIN_EXIT_KMH: float = 30.0
const DRIFT_EXIT_SLIP_DEG: float = 5.5

@export var car_id: String = "AMG_GT_BLACK_SERIES"
@export var is_player: bool = true

var use_external_input: bool = false
var controls_locked: bool = false
var auto_accelerate: bool = false

var current_speed_mps: float = 0.0  # World Godot m/s
var displayed_kmh: float = 0.0  # True SI speed * 3.6
var current_gear: int = 1  # 1..N forward, -1 reverse
var current_rpm: float = 850.0
var redline_rpm: float = 7500.0
var rpm_ratio: float = 0.0
var is_shifting: bool = false
var nitro_amount: float = 0.45
var is_boosting: bool = false
var is_drifting: bool = false
var is_braking: bool = false

# SI vehicle specs loaded from res://resources/nfsmw_handling.json
var _mass_kg: float = 1450.0
var _torque_curve: Array[float] = [240.0, 360.0, 480.0, 560.0, 580.0, 550.0, 500.0, 450.0, 390.0]
var _idle_rpm: float = 850.0
var _max_rpm: float = 8000.0
var _gears: Array[float] = [3.6, 2.3, 1.6, 1.22, 0.98, 0.82]
var _final_drive: float = 3.44
var _shift_time: float = 0.22
var _wheel_radius: float = 0.33
var _wheel_base: float = 2.60
var _cg_to_front: float = 1.22
var _cg_to_rear: float = 1.38
var _yaw_inertia: float = 2900.0
var _drag_coeff: float = 0.33
var _aero_coeff: float = 0.25
var _turbo_mult: float = 1.0
var _mu_front_static: float = 1.42
var _mu_rear_static: float = 1.48
var _mu_front_dyn: float = 1.22
var _mu_rear_dyn: float = 1.26
var _steering_ratio: float = 1.0
var _brake_decel_si: float = 14.0
var _ebrake_decel_si: float = 9.5

# Dynamic state in local SI car frame
var _heading_rad: float = 0.0
var _v_long: float = 0.0  # Forward SI m/s
var _v_lat: float = 0.0  # Right SI m/s
var _yaw_rate: float = 0.0  # CCW left positive (rad/s)
var _prev_a_long: float = 0.0  # For dynamic weight transfer
var _steer_input: float = 0.0  # Smoothed -1..+1 (left positive)
var _drift_dir: float = 0.0
var _slide_carry: bool = false
var _slide_timer: float = 0.0
var _shift_timer: float = 0.0
var _visual_roll: float = 0.0
var _visual_pitch: float = 0.0

var _ext_throttle: float = 0.0
var _ext_brake: float = 0.0
var _ext_steer: float = 0.0
var _ext_drift: bool = false
var _ext_nitro: bool = false

var _visual_pivot: Node3D
var _car_visual: Node3D
var _car_half_len: float = 2.25
var _car_half_width: float = 0.98
var _brake_meshes: Array[MeshInstance3D] = []
var _nitro_flames: Array[MeshInstance3D] = []
var _headlights: Array[SpotLight3D] = []
var _skid_marks: SkidMarkTrail
var _accent_color: Color = Color(0.96, 0.45, 0.14, 1.0)


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	floor_max_angle = deg_to_rad(45.0)
	floor_snap_length = 0.4
	wall_min_slide_angle = 0.0
	_setup_car()


func setup(new_car_id: String, player_controlled: bool) -> void:
	car_id = new_car_id
	is_player = player_controlled
	if is_inside_tree():
		_setup_car()


func get_accent_color() -> Color:
	return _accent_color


func get_heading_rad() -> float:
	return _heading_rad


func get_steer_visual() -> float:
	return _steer_input


func get_drift_dir() -> float:
	return _drift_dir


func get_slip_angle_deg() -> float:
	if absf(_v_long) < 2.0:
		return 0.0
	return rad_to_deg(atan2(_v_lat, absf(_v_long)))


func get_gear_label() -> String:
	if current_gear < 0:
		return "R"
	return str(maxi(current_gear, 1))


func set_controls(throttle: float, brake: float, steer: float, drift: bool, nitro: bool) -> void:
	_ext_throttle = clampf(throttle, 0.0, 1.0)
	_ext_brake = clampf(brake, 0.0, 1.0)
	_ext_steer = clampf(steer, -1.0, 1.0)
	_ext_drift = drift
	_ext_nitro = nitro


func reset_to_transform(xf: Transform3D) -> void:
	global_transform = xf
	_heading_rad = xf.basis.get_euler().y
	_v_long = 0.0
	_v_lat = 0.0
	_yaw_rate = 0.0
	_prev_a_long = 0.0
	_steer_input = 0.0
	_drift_dir = 0.0
	_slide_carry = false
	_slide_timer = 0.0
	_shift_timer = 0.0
	current_gear = 1
	current_rpm = _idle_rpm
	rpm_ratio = 0.0
	is_shifting = false
	current_speed_mps = 0.0
	displayed_kmh = 0.0
	velocity = Vector3.ZERO
	_visual_pitch = 0.0
	_visual_roll = 0.0
	is_boosting = false
	is_drifting = false
	if _visual_pivot != null:
		_visual_pivot.rotation = Vector3.ZERO
	if _skid_marks != null:
		_skid_marks.clear_marks()


func get_forward_dir() -> Vector3:
	return Vector3(-sin(_heading_rad), 0.0, -cos(_heading_rad))


func get_right_dir() -> Vector3:
	return Vector3(cos(_heading_rad), 0.0, -sin(_heading_rad))


func _setup_car() -> void:
	for child in get_children():
		child.queue_free()
	_brake_meshes.clear()
	_nitro_flames.clear()
	_headlights.clear()

	var meta := GameState.get_car_by_id(car_id)
	_accent_color = meta.get("accent", Color(0.96, 0.45, 0.14, 1.0)) as Color
	_load_handling_spec(car_id)

	_visual_pivot = Node3D.new()
	_visual_pivot.name = "VisualPivot"
	add_child(_visual_pivot)

	_car_visual = GameState.instantiate_car_visual(car_id)
	_visual_pivot.add_child(_car_visual)

	var bsize: Vector3 = _car_visual.get_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	_car_half_width = maxf(bsize.x * 0.46, 0.82)
	_car_half_len = maxf(bsize.z * 0.46, 1.95)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(_car_half_width * 1.92, 1.05, _car_half_len * 1.88)
	col.shape = box
	col.position = Vector3(0.0, 0.525, 0.0)
	add_child(col)

	_add_lights_and_fx(bsize)
	_skid_marks = SkidMarkTrail.new()
	_skid_marks.name = "SkidMarks"
	add_child(_skid_marks)
	_heading_rad = rotation.y


func _load_handling_spec(id: String) -> void:
	var spec := GameState.get_handling_spec(id)
	if spec.is_empty():
		return

	_mass_kg = maxf(float(spec.get("mass_kg", 1450.0)), 800.0)
	_idle_rpm = float(spec.get("idle_rpm", 850.0))
	redline_rpm = float(spec.get("redline_rpm", 7500.0))
	_max_rpm = float(spec.get("max_rpm", redline_rpm + 600.0))
	_final_drive = float(spec.get("final_drive", 3.44))
	_shift_time = clampf(float(spec.get("shift_time", 0.22)) * 0.70, 0.09, 0.22)
	_wheel_radius = maxf(float(spec.get("wheel_radius_rear", 0.33)), 0.25)
	_wheel_base = clampf(float(spec.get("wheel_base", 2.60)), 2.0, 3.2)
	var front_bias := clampf(float(spec.get("front_weight_bias", 0.53)), 0.42, 0.62)
	_cg_to_front = _wheel_base * (1.0 - front_bias)
	_cg_to_rear = _wheel_base * front_bias
	_yaw_inertia = _mass_kg * (0.28 * _wheel_base * _wheel_base + 0.55)

	_drag_coeff = clampf(float(spec.get("drag_coeff", 0.33)), 0.24, 0.55)
	_aero_coeff = clampf(float(spec.get("aero_coeff", 0.24)), 0.08, 0.60)
	_steering_ratio = clampf(float(spec.get("steering_ratio", 1.0)), 0.80, 1.25)

	var tq_raw: Array = spec.get("torque_curve", [])
	if tq_raw.size() >= 2:
		_torque_curve.clear()
		for val in tq_raw:
			_torque_curve.append(float(val))

	var g_raw: Array = spec.get("gears", [])
	if not g_raw.is_empty():
		_gears.clear()
		for val in g_raw:
			_gears.append(float(val))

	var src := str(spec.get("source", ""))
	var boost := float(spec.get("turbo_boost", 0.0))
	_turbo_mult = 1.0 if src == "estimated_real_spec" else (1.0 + boost * 0.45)

	# NFS:MW arcade-enhanced tire grip (~2.2-2.9 g envelope for responsive cornering).
	var sf := float(spec.get("static_grip_front", 2.0))
	var sr := float(spec.get("static_grip_rear", 2.1))
	var df := float(spec.get("dynamic_grip_front", 1.8))
	var dr := float(spec.get("dynamic_grip_rear", 1.85))
	var gsf := float(spec.get("grip_scale_front", 1.0))
	var gsr := float(spec.get("grip_scale_rear", 1.0))
	_mu_front_static = clampf(sf * lerpf(1.12, 1.24, gsf - 1.0), 1.85, 2.85)
	_mu_rear_static = clampf(sr * lerpf(1.10, 1.22, gsr - 1.0), 1.80, 2.75)
	_mu_front_dyn = clampf(df * 1.02, 1.55, 2.40)
	_mu_rear_dyn = clampf(dr * 1.00, 1.50, 2.35)

	var brake_sum := float(spec.get("brake_front", 450.0)) + float(spec.get("brake_rear", 450.0))
	_brake_decel_si = clampf(lerpf(12.5, 17.5, (brake_sum - 600.0) / 600.0), 11.5, 18.5)
	_ebrake_decel_si = clampf(float(spec.get("ebrake", 700.0)) / 145.0, 4.4, 6.8)

	current_rpm = _idle_rpm
	current_gear = 1


func _sample_torque_nm(rpm: float) -> float:
	var n := _torque_curve.size()
	if n == 0:
		return 400.0
	if n == 1:
		return _torque_curve[0]
	var u := clampf((rpm - _idle_rpm) / maxf(redline_rpm - _idle_rpm, 1.0), 0.0, 1.0)
	var fidx := u * float(n - 1)
	var i0 := mini(int(fidx), n - 2)
	var frac := fidx - float(i0)
	return lerpf(_torque_curve[i0], _torque_curve[i0 + 1], frac) * _turbo_mult


func _add_lights_and_fx(bsize: Vector3) -> void:
	var half_w := bsize.x * 0.27
	var front_z := -bsize.z * 0.49
	var rear_z := bsize.z * 0.475

	if is_player:
		for sx in [-1.0, 1.0]:
			var spot := SpotLight3D.new()
			spot.position = Vector3(sx * half_w, 0.68, front_z)
			spot.rotation_degrees = Vector3(-9.0, 0.0, 0.0)
			spot.light_color = Color(0.95, 0.97, 1.0, 1.0)
			spot.light_energy = 2.4
			spot.spot_range = 30.0
			spot.spot_angle = 28.0
			spot.spot_attenuation = 0.85
			_visual_pivot.add_child(spot)
			_headlights.append(spot)

	for sx in [-1.0, 1.0]:
		var tail := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.24, 0.055, 0.03)
		tail.mesh = bm
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(1.0, 0.16, 0.12, 1.0)
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.14, 0.10, 1.0)
		mat.emission_energy_multiplier = 3.2
		tail.material_override = mat
		tail.position = Vector3(sx * half_w, 0.72, rear_z)
		tail.visible = false
		_visual_pivot.add_child(tail)
		_brake_meshes.append(tail)

	# Sleek compact twin exhaust nitro jets (won't stretch off the bottom edge on close cam).
	var flame_mat := StandardMaterial3D.new()
	flame_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	flame_mat.albedo_color = Color(0.32, 0.78, 1.0, 0.88)
	flame_mat.emission_enabled = true
	flame_mat.emission = Color(0.24, 0.68, 1.0, 1.0)
	flame_mat.emission_energy_multiplier = 4.2
	flame_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	for sx in [-1.0, 1.0]:
		var flame := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.01
		cone.bottom_radius = 0.068
		cone.height = 0.44
		flame.mesh = cone
		flame.material_override = flame_mat
		flame.rotation.x = PI * 0.5
		flame.position = Vector3(sx * bsize.x * 0.19, 0.30, rear_z + 0.24)
		flame.visible = false
		_visual_pivot.add_child(flame)
		_nitro_flames.append(flame)

	var sh := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(bsize.x * 1.15, bsize.z * 1.12)
	sh.mesh = quad
	var sh_mat := StandardMaterial3D.new()
	sh_mat.albedo_color = Color(0.02, 0.025, 0.035, 0.42)
	sh_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sh_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sh.material_override = sh_mat
	sh.rotation.x = -PI * 0.5
	sh.position.y = 0.02
	add_child(sh)


func _physics_process(delta: float) -> void:
	var raw_throttle := 0.0
	var raw_brake := 0.0
	var raw_steer := 0.0
	var raw_ebrake := false
	var raw_nitro := false

	if not controls_locked:
		if use_external_input:
			raw_throttle = _ext_throttle
			raw_brake = _ext_brake
			raw_steer = _ext_steer
			raw_ebrake = _ext_drift
			raw_nitro = _ext_nitro
		elif is_player:
			raw_throttle = Input.get_action_strength("drive_accel")
			raw_brake = Input.get_action_strength("drive_brake")
			raw_steer = (
				Input.get_action_strength("drive_left") - Input.get_action_strength("drive_right")
			)
			raw_ebrake = Input.is_action_pressed("drive_drift")
			raw_nitro = Input.is_action_pressed("drive_nitro")
			if auto_accelerate and raw_brake < 0.05:
				raw_throttle = maxf(raw_throttle, 1.0)

	# Crisp, instant NFS:MW keyboard steering response with fast return-to-center.
	var steer_resp := (12.0 if absf(raw_steer) > 0.05 else 16.0) / _steering_ratio
	_steer_input = move_toward(_steer_input, raw_steer, steer_resp * delta)

	is_boosting = raw_nitro and nitro_amount > 0.02 and _v_long > 4.0
	if is_boosting:
		nitro_amount = maxf(0.0, nitro_amount - delta * 0.26)
	else:
		var slip_abs := absf(get_slip_angle_deg())
		var regen := 0.025 if absf(_v_long) > 18.0 else 0.01
		if slip_abs > 10.0 and absf(_v_long) > 12.0:
			regen += 0.16
		nitro_amount = minf(1.0, nitro_amount + delta * regen)

	# Compute longitudinal drive force from real NFS:MW engine & gearbox.
	var f_drive := _step_drivetrain_si(delta, raw_throttle, raw_brake)
	is_braking = raw_brake > 0.08 and _v_long > 2.5

	# Speed-sensitive steering lock (agile in city streets, steady on highways).
	var abs_kmh := absf(_v_long) * 3.6
	var max_steer_deg := 34.0
	if abs_kmh <= 60.0:
		max_steer_deg = lerpf(36.0, 29.0, abs_kmh / 60.0)
	elif abs_kmh <= 150.0:
		max_steer_deg = lerpf(29.0, 18.0, (abs_kmh - 60.0) / 90.0)
	else:
		max_steer_deg = lerpf(18.0, 10.5, clampf((abs_kmh - 150.0) / 150.0, 0.0, 1.0))
	if raw_ebrake:
		max_steer_deg *= 1.20
	var steer_rad := _steer_input * deg_to_rad(max_steer_deg)

	# NFS:MW handbrake drift hold & exit rules:
	# - Pull Space while steering above ~32 km/h -> enter drift (_slide_carry = true).
	# - Releasing Space does NOT cancel immediately (0.18s grace + smooth carry while sliding).
	# - Exit only when speed < 30 km/h, OR slip angle naturally recovers < 5.5 deg,
	#   OR straight Nitro launch cancels the remaining slide.
	var slip_deg_now := absf(get_slip_angle_deg())
	var kmh_now := absf(_v_long) * 3.6
	if raw_ebrake and absf(_steer_input) > 0.12 and kmh_now > 32.0:
		if not _slide_carry:
			_slide_timer = 0.0
		_slide_carry = true
		if _drift_dir == 0.0:
			_drift_dir = signf(_steer_input)
	elif _slide_carry:
		_slide_timer += delta
		var past_grace := _slide_timer >= DRIFT_MIN_HOLD_SEC
		var too_slow := kmh_now < DRIFT_MIN_EXIT_KMH
		var slip_recovered := not raw_ebrake and past_grace and slip_deg_now < DRIFT_EXIT_SLIP_DEG
		var nitro_exit := is_boosting and past_grace and absf(raw_steer) < 0.25
		if too_slow or slip_recovered or nitro_exit:
			_slide_carry = false
			_slide_timer = 0.0
			_drift_dir = 0.0

	# Sub-stepped 2-axle slip-angle bicycle model for crisp, jitter-free tire physics.
	var sub_dt := delta / float(TIRE_SUBSTEPS)
	for _s in range(TIRE_SUBSTEPS):
		_step_bicycle_substep(sub_dt, f_drive, raw_throttle, raw_brake, raw_ebrake, steer_rad)

	var slip_deg := absf(get_slip_angle_deg())
	is_drifting = (_slide_carry or slip_deg > 10.5) and absf(_v_long) > 8.5
	if is_drifting and absf(_v_lat) > 0.6:
		# Left turn throws tail RIGHT (+_v_lat); positive _drift_dir tells ChaseCamera to swing
		# outward (+cam_right) and tilt LEFT into the apex!
		_drift_dir = signf(_v_lat)
	elif not _slide_carry:
		_drift_dir = 0.0

	var fwd := get_forward_dir()
	var right := get_right_dir()
	var world_fwd := _v_long / WORLD_SPEED_DIVISOR
	var world_lat := _v_lat / WORLD_SPEED_DIVISOR

	velocity.x = fwd.x * world_fwd + right.x * world_lat
	velocity.z = fwd.z * world_fwd + right.z * world_lat
	if is_on_floor():
		velocity.y = -0.2
	else:
		velocity.y = maxf(velocity.y - GRAVITY * delta, -40.0)

	move_and_slide()

	# Clean wall scrape forgiveness along barrier tangent.
	if get_slide_collision_count() > 0:
		var col := get_slide_collision(0)
		var wall_n := col.get_normal()
		if absf(wall_n.y) < 0.35:
			wall_n.y = 0.0
			wall_n = wall_n.normalized()
			var wall_tan := Vector3(-wall_n.z, 0.0, wall_n.x)
			if wall_tan.dot(fwd) < 0.0:
				wall_tan = -wall_tan
			if fwd.dot(wall_n) < -0.15 and fwd.dot(wall_tan) > 0.25:
				var tan_yaw := atan2(-wall_tan.x, -wall_tan.z)
				_heading_rad = lerp_angle(_heading_rad, tan_yaw, 1.0 - exp(-10.0 * delta))
			var flat_vel := Vector3(velocity.x, 0.0, velocity.z) * WORLD_SPEED_DIVISOR
			var aligned_si := flat_vel.dot(wall_tan)
			if aligned_si < _v_long * 0.82:
				_v_long = lerpf(_v_long, maxf(aligned_si, 0.0), 0.28)
			_v_lat *= 0.35
			_yaw_rate *= 0.35

	rotation.y = _heading_rad
	current_speed_mps = sqrt(_v_long * _v_long + _v_lat * _v_lat) / WORLD_SPEED_DIVISOR
	displayed_kmh = absf(_v_long) * 3.6

	# Emit rear-tire rubber skid marks strictly during active drift or locked handbrake.
	if _skid_marks != null:
		var locked_straight := raw_ebrake and absf(_v_long) > 4.0
		if is_drifting or locked_straight:
			var rear_center := global_position - fwd * (_car_half_len * 0.62)
			var rear_l := rear_center - right * (_car_half_width * 0.78)
			var rear_r := rear_center + right * (_car_half_width * 0.78)
			var mark_strength := 0.85 if locked_straight else clampf(slip_deg / 18.0, 0.55, 1.0)
			_skid_marks.emit_wheels(rear_l, rear_r, right, mark_strength)
		else:
			_skid_marks.break_trail()

	_update_visuals(delta, raw_throttle, _steer_input, is_braking)


func _step_drivetrain_si(delta: float, raw_throttle: float, raw_brake: float) -> float:
	if _v_long <= 0.35 and raw_brake > 0.05 and raw_throttle < 0.05:
		current_gear = -1
		current_rpm = clampf(
			_idle_rpm + absf(_v_long) / REVERSE_SPEED_SI * (redline_rpm * 0.55),
			_idle_rpm,
			redline_rpm
		)
		rpm_ratio = clampf((current_rpm - _idle_rpm) / maxf(redline_rpm - _idle_rpm, 1.0), 0.0, 1.0)
		is_shifting = false
		return -raw_brake * _mass_kg * 7.5 if _v_long > -REVERSE_SPEED_SI else 0.0

	if current_gear < 1:
		current_gear = 1

	var gear_idx := clampi(current_gear - 1, 0, _gears.size() - 1)
	var gr := _gears[gear_idx]
	var wheel_rpm := (maxf(_v_long, 0.0) / (TAU * _wheel_radius)) * 60.0
	var raw_rpm := wheel_rpm * gr * _final_drive
	var shift_rpm := redline_rpm * (1.06 if is_boosting else 1.0)

	if _shift_timer > 0.0:
		_shift_timer -= delta
		is_shifting = true
	else:
		is_shifting = false
		if raw_rpm >= shift_rpm and current_gear < _gears.size():
			current_gear += 1
			_shift_timer = _shift_time
			is_shifting = true
			gear_idx = current_gear - 1
			gr = _gears[gear_idx]
			raw_rpm = wheel_rpm * gr * _final_drive
		elif current_gear > 1:
			var prev_rpm := wheel_rpm * _gears[gear_idx - 1] * _final_drive
			if raw_rpm < redline_rpm * 0.52 and prev_rpm < redline_rpm * 0.80:
				current_gear -= 1
				gear_idx = current_gear - 1
				gr = _gears[gear_idx]
				raw_rpm = wheel_rpm * gr * _final_drive

	current_rpm = clampf(maxf(_idle_rpm, raw_rpm), _idle_rpm, _max_rpm)
	rpm_ratio = clampf((current_rpm - _idle_rpm) / maxf(redline_rpm - _idle_rpm, 1.0), 0.0, 1.0)

	var f_drive := 0.0
	if not is_shifting and raw_throttle > 0.01:
		var tq := _sample_torque_nm(minf(current_rpm, shift_rpm))
		f_drive = tq * gr * _final_drive * DRIVETRAIN_EFF * raw_throttle / _wheel_radius
		if is_drifting and not _slide_carry:
			f_drive *= 0.90
		elif _slide_carry:
			# Sustain power-slide momentum smoothly without stalling the rear.
			f_drive *= 0.82
		f_drive = minf(f_drive, _mass_kg * SI_GRAVITY * 1.18)
		if current_gear == _gears.size() and raw_rpm > shift_rpm * 1.02:
			f_drive = 0.0
	if is_boosting:
		f_drive += _mass_kg * SI_GRAVITY * 0.34
	return f_drive


func _step_bicycle_substep(
	dt: float,
	f_drive: float,
	raw_throttle: float,
	raw_brake: float,
	raw_ebrake: bool,
	steer_rad: float,
) -> void:
	var f_aero := 0.5 * AIR_DENSITY * _drag_coeff * FRONTAL_AREA * _v_long * absf(_v_long)
	var f_down := 0.5 * AIR_DENSITY * _aero_coeff * FRONTAL_AREA * _v_long * _v_long
	var f_roll := ROLLING_RESIST * _mass_kg * SI_GRAVITY * signf(_v_long)
	var f_brake := (
		_mass_kg * _brake_decel_si * raw_brake * signf(_v_long)
		if (raw_brake > 0.01 and _v_long > 0.3)
		else 0.0
	)
	var f_ebrake := (
		(
			_mass_kg
			* (_ebrake_decel_si if absf(_steer_input) > 0.12 else _ebrake_decel_si * 1.85)
			* signf(_v_long)
		)
		if (raw_ebrake and absf(_v_long) > 0.4)
		else 0.0
	)
	var f_eng_brk := (
		_mass_kg * 1.8 * signf(_v_long)
		if (raw_throttle < 0.01 and raw_brake < 0.01 and not raw_ebrake and absf(_v_long) > 0.5)
		else 0.0
	)

	# Dynamic weight transfer (braking shifts load forward -> sharper front bite & tail rotation!).
	var wt := _mass_kg * _prev_a_long * (CG_HEIGHT / _wheel_base)
	var fz_front := clampf(
		_mass_kg * SI_GRAVITY * (_cg_to_rear / _wheel_base) - wt + 0.45 * f_down,
		0.22 * _mass_kg * SI_GRAVITY,
		0.95 * _mass_kg * SI_GRAVITY
	)
	var fz_rear := clampf(
		_mass_kg * SI_GRAVITY * (_cg_to_front / _wheel_base) + wt + 0.55 * f_down,
		0.22 * _mass_kg * SI_GRAVITY,
		0.95 * _mass_kg * SI_GRAVITY
	)

	# Low-speed kinematic steering avoids slip-angle singularities while parking/reversing.
	var f_lat_front := 0.0
	var f_lat_rear := 0.0
	if absf(_v_long) < 4.5:
		var kin_yaw := (_v_long / _wheel_base) * tan(steer_rad)
		_yaw_rate = lerpf(_yaw_rate, kin_yaw, clampf(16.0 * dt, 0.0, 1.0))
		_v_lat = move_toward(_v_lat, 0.0, 22.0 * dt)
	else:
		var v_ref := maxf(absf(_v_long), 5.0)
		var v_dir := 1.0 if _v_long >= 0.0 else -1.0
		# Axle lateral velocities (left steer +yaw_rate moves front LEFT/-right, rear RIGHT/+right)
		var v_lat_f := _v_lat - _cg_to_front * _yaw_rate
		var v_lat_r := _v_lat + _cg_to_rear * _yaw_rate
		var alpha_f := atan2(v_lat_f, v_ref) + steer_rad * v_dir
		var alpha_r := atan2(v_lat_r, v_ref)

		# Blend static -> dynamic grip with slip angle.
		var sf_blend := clampf(absf(alpha_f) / deg_to_rad(14.0), 0.0, 1.0)
		var sr_blend := clampf(absf(alpha_r) / deg_to_rad(14.0), 0.0, 1.0)
		var mu_f := lerpf(_mu_front_static, _mu_front_dyn, sf_blend * 0.65)
		var mu_r := lerpf(_mu_rear_static, _mu_rear_dyn, sr_blend * 0.65)
		var sliding_now := raw_ebrake or _slide_carry
		if raw_ebrake and absf(_steer_input) > 0.12:
			# Initiation: cut rear lateral grip sharply so tail steps out cleanly.
			mu_r *= 0.42
			mu_f *= 0.96
		elif _slide_carry:
			# Sustain carry: keep rear in controllable sliding plateau after releasing Space.
			mu_r *= 0.60
			mu_f *= 0.98

		# Smooth Pacejka-lite lateral force curve (sharp bite, progressive plateau).
		var k_stiff := 8.5
		f_lat_front = -mu_f * fz_front * tanh(k_stiff * alpha_f)
		f_lat_rear = -mu_r * fz_rear * tanh(k_stiff * alpha_r)

		# Yaw moment from front/rear axles + light damping.
		var tau := -f_lat_front * _cg_to_front * cos(steer_rad) + f_lat_rear * _cg_to_rear
		var damp := _yaw_rate * _yaw_inertia * (0.58 if sliding_now else 0.72)
		var yaw_acc := (tau - damp) / _yaw_inertia
		_yaw_rate += yaw_acc * dt

		# Black Box-style arcade turn-in assist & drift angle control.
		var abs_kmh_s := absf(_v_long) * 3.6
		var agility_scale := clampf((_mu_front_static / 2.25) * (2.65 / _wheel_base), 0.78, 1.22)
		var target_dps := lerpf(98.0, 38.0, clampf((abs_kmh_s - 50.0) / 240.0, 0.0, 1.0))
		if raw_ebrake and absf(_steer_input) > 0.12:
			# Crisp hairpin initiation without spinning like a top!
			target_dps *= 1.18
		elif _slide_carry:
			target_dps *= 1.08
		var assist_yaw := _steer_input * deg_to_rad(target_dps) * agility_scale * v_dir
		if _slide_carry and not raw_ebrake:
			# During slide carry, steer modulates drift angle smoothly; counter-steer unwinds cleanly.
			var carry_yaw := _drift_dir * deg_to_rad(18.0) + assist_yaw * 0.85
			_yaw_rate = lerpf(_yaw_rate, carry_yaw, clampf(6.5 * dt, 0.0, 1.0))
		else:
			var assist_rate := 8.5 if absf(_steer_input) > 0.05 else 11.0
			_yaw_rate = lerpf(_yaw_rate, assist_yaw, clampf(assist_rate * dt, 0.0, 1.0))

		# Grip vs carry lateral slip shaping:
		# - Normal grip keeps car firmly planted.
		# - Handbrake/carry builds & holds an authentic ~20-30 deg power-slide angle (no 45+ spin).
		if not sliding_now:
			_v_lat = lerpf(_v_lat, 0.0, clampf(6.8 * dt, 0.0, 1.0))
		elif raw_ebrake and absf(_steer_input) > 0.12:
			var kick_lat := _steer_input * absf(_v_long) * 0.44 * v_dir
			_v_lat = lerpf(_v_lat, kick_lat, clampf(3.8 * dt, 0.0, 1.0))
		elif _slide_carry:
			var max_lat := absf(_v_long) * 0.44  # ~24-28 deg controllable NFS:MW power-slide angle
			if absf(_v_lat) > max_lat:
				_v_lat = lerpf(_v_lat, signf(_v_lat) * max_lat, clampf(8.5 * dt, 0.0, 1.0))
			if absf(_steer_input) < 0.08:
				# Releasing steering smoothly unwinds the drift back to straight grip.
				_v_lat = lerpf(_v_lat, 0.0, clampf(5.5 * dt, 0.0, 1.0))
			elif _steer_input * _drift_dir < -0.2:
				# Counter-steering catches and straightens the tail immediately.
				_v_lat = lerpf(_v_lat, 0.0, clampf(6.8 * dt, 0.0, 1.0))
		elif absf(alpha_r) > deg_to_rad(30.0):
			_yaw_rate *= 1.0 - clampf(4.0 * dt, 0.0, 0.5)

	var a_long_ext := (
		(f_drive - f_aero - f_roll - f_brake - f_ebrake - f_eng_brk - f_lat_front * sin(steer_rad))
		/ _mass_kg
	)
	var a_lat_ext := (f_lat_front * cos(steer_rad) + f_lat_rear) / _mass_kg

	# Rotating-frame Coriolis terms (+v_long*yaw throws car outward cleanly in corners).
	var dv_long := a_long_ext - _v_lat * _yaw_rate
	var dv_lat := a_lat_ext + _v_long * _yaw_rate

	_prev_a_long = clampf(a_long_ext, -18.0, 14.0)
	_v_long += dv_long * dt
	_v_lat += dv_lat * dt
	_heading_rad += _yaw_rate * dt

	if raw_throttle < 0.01 and raw_brake < 0.01 and not raw_ebrake and absf(_v_long) < 0.22:
		_v_long = 0.0
	if raw_brake > 0.01 and current_gear >= 1 and _v_long < 0.0:
		_v_long = 0.0


func _update_visuals(delta: float, _throttle: float, steer: float, braking: bool) -> void:
	if _visual_pivot == null:
		return
	var target_pitch := -clampf(_prev_a_long / 14.0, -0.8, 0.8) * 0.036
	if braking:
		target_pitch = maxf(target_pitch, 0.032)
	var speed_norm := clampf(current_speed_mps / 36.0, 0.0, 1.0)
	var target_roll := -steer * 0.052 * speed_norm - clampf(_v_lat / 18.0, -0.4, 0.4) * 0.035

	var w := 1.0 - exp(-11.0 * delta)
	_visual_pitch = lerpf(_visual_pitch, target_pitch, w)
	_visual_roll = lerpf(_visual_roll, target_roll, w)
	_visual_pivot.rotation = Vector3(_visual_pitch, 0.0, _visual_roll)

	for tail in _brake_meshes:
		tail.visible = braking

	var pulse := 0.86 + 0.28 * sin(Time.get_ticks_msec() * 0.06)
	for flame in _nitro_flames:
		flame.visible = is_boosting
		if is_boosting:
			flame.scale = Vector3(1.0, pulse, 1.0)
