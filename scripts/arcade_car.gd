class_name ArcadeCar
extends CharacterBody3D

# NFS:MW (2005) aligned handling:
# - True SI drivetrain (torque curve, 6/7-speed gearbox, aero drag, weight transfer, downforce)
# - Sub-stepped 2-axle peak-and-drop slip curve + load sensitivity + friction ellipse + TORQUE_SPLIT
# - Physical yaw inertia with bounded Black Box YAW_CONTROL (allows real drift carry AND spinout!)
# - Drift-only Nitrous recharge (zero passive straight-line regen)
const WORLD_SPEED_DIVISOR: float = 1.60
const TIRE_SUBSTEPS: int = 6
const AIR_DENSITY: float = 1.225
const FRONTAL_AREA: float = 2.12
const DRIVETRAIN_EFF: float = 0.90
const ROLLING_RESIST: float = 0.014
const CG_HEIGHT: float = 0.48
const GRAVITY: float = 28.0
const SI_GRAVITY: float = 9.81
const REVERSE_SPEED_SI: float = 14.0
const PEAK_SLIP_FRONT_DEG: float = 8.0
const PEAK_SLIP_REAR_DEG: float = 10.0
const LOAD_SENSITIVITY: float = 0.14
const NOS_CAPACITY_SEC: float = 3.2
const NOS_TORQUE_BOOST: float = 0.58
const DRIFT_NITRO_SLIP_MIN_DEG: float = 9.0
const DRIFT_NITRO_SLIP_MAX_DEG: float = 68.0
const DRIFT_NITRO_MIN_LONG_SI: float = 8.5
const DRIFT_NITRO_RATE: float = 0.135
const DRIFT_EXIT_SLIP_DEG: float = 6.0
const DRIFT_ENTER_SLIP_DEG: float = 10.5
const EBRAKE_RELEASE_DECAY_SEC: float = 0.14
const EBRAKE_CARRY_LAG_SEC: float = 0.25
const EBRAKE_STRAIGHT_ARM_SEC: float = 0.45
const EBRAKE_ARM_HOLD_SEC: float = 0.20
const DRIFT_STEER_THRESHOLD: float = 0.15
const DRIFT_INIT_TARGET_DEG: float = 19.5
const DRIFT_TAP_STEP_DEG: float = 7.0
const DRIFT_HOLD_RAMP_DPS: float = 36.0
const DRIFT_GRACE_SEC: float = 0.45
const DRIFT_GRACE_DECAY_DPS: float = 3.0
const DRIFT_RELEASE_DECAY_DPS: float = 36.0
const DRIFT_COUNTER_DECAY_DPS: float = 92.0
const DRIFT_MAX_TARGET_RWD_DEG: float = 68.0
const DRIFT_MAX_TARGET_AWD_DEG: float = 52.0
const DRIFT_PD_KP: float = 68.0
const DRIFT_PD_KD: float = 11.8
const DRIFT_PD_TIRE_CANCEL: float = 0.78

# Surface physics aligned with NFS:MW simsurface + A8 arcade feel
const SURFACE_PARAMS: Dictionary = {
	"track_asphalt": {"c_rr": 0.014, "extra_drag": 0.00, "grip": 1.00, "nitro": 1.00},
	"bridge_concrete": {"c_rr": 0.015, "extra_drag": 0.00, "grip": 0.98, "nitro": 1.00},
	"runway_concrete": {"c_rr": 0.014, "extra_drag": 0.00, "grip": 1.02, "nitro": 1.00},
	"city_asphalt": {"c_rr": 0.016, "extra_drag": 0.00, "grip": 0.97, "nitro": 1.00},
	"curb": {"c_rr": 0.022, "extra_drag": 0.04, "grip": 0.93, "nitro": 0.95},
	"park_grass": {"c_rr": 0.070, "extra_drag": 0.55, "grip": 0.80, "nitro": 0.35},
	"coastal_grass": {"c_rr": 0.084, "extra_drag": 0.75, "grip": 0.78, "nitro": 0.30},
	"hill_grass": {"c_rr": 0.105, "extra_drag": 0.95, "grip": 0.72, "nitro": 0.25},
	"hill_rock": {"c_rr": 0.105, "extra_drag": 0.95, "grip": 0.72, "nitro": 0.25},
	"sand": {"c_rr": 0.165, "extra_drag": 1.90, "grip": 0.60, "nitro": 0.15},
	"shallow_water": {"c_rr": 0.240, "extra_drag": 3.20, "grip": 0.52, "nitro": 0.00},
}

signal impact_occurred(intensity: float)
signal shifted_gear(new_gear: int)

@export var car_id: String = "AMG_GT_BLACK_SERIES"
@export var is_player: bool = true

var use_external_input: bool = false
var controls_locked: bool = false
var auto_accelerate: bool = false
var analog_steer_direct: bool = false

var current_speed_mps: float = 0.0  # World Godot m/s
var displayed_kmh: float = 0.0  # True SI speed * 3.6
var current_gear: int = 1  # 1..N forward, -1 reverse
var current_rpm: float = 850.0
var redline_rpm: float = 7500.0
var rpm_ratio: float = 0.0
var is_shifting: bool = false
var nitro_amount: float = 0.0
var is_boosting: bool = false
var is_drifting: bool = false
var is_braking: bool = false
var current_surface_type: String = "track_asphalt"
var current_throttle: float = 0.0
var last_steer_rad: float = 0.0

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
var _yaw_control: Array[float] = [0.20, 0.50, 0.80, 1.00]
var _yaw_speed: float = 0.35
var _torque_split: float = 0.0  # 0.0 = RWD, 0.5 = AWD (from attributes.bin tr+0x70)
var _brake_front_ratio: float = 0.64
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
var _ebrake_lock_amount: float = 0.0
var _ebrake_carry_timer: float = 0.0
var _ebrake_arm_timer: float = 0.0
var _ebrake_hold_timer: float = 0.0
var _drift_sign: float = 0.0
var _drift_target_deg: float = 0.0
var _drift_grace_timer: float = 0.0
var _prev_same_steer_on: bool = false
var _shift_timer: float = 0.0
var _visual_roll: float = 0.0
var _visual_pitch: float = 0.0
var _slope_pitch: float = 0.0
var _slope_roll: float = 0.0
var _surf_c_rr: float = ROLLING_RESIST
var _surf_extra_drag: float = 0.0
var _surf_grip_mult: float = 1.0
var _surf_nitro_mult: float = 1.0
var _surf_query_tick: int = 0
var _wall_scraping_prev: bool = false

var _ext_throttle: float = 0.0
var _ext_brake: float = 0.0
var _ext_steer: float = 0.0
var _ext_drift: bool = false
var _ext_nitro: bool = false

var _visual_pivot: Node3D
var _car_visual: Node3D
var _car_half_len: float = 2.25
var _car_half_width: float = 0.98
static var _brakelight_em_cache: Dictionary = {}

var _brake_lights: Array[Dictionary] = []
var _brake_active_state: bool = false
var _brake_state_initialized: bool = false
var _wheel_rigs: Array[Dictionary] = []
var _nitro_flames: Array[MeshInstance3D] = []
var _headlights: Array[SpotLight3D] = []
var _skid_marks: SkidMarkTrail
var _accent_color: Color = Color(0.96, 0.45, 0.14, 1.0)


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	floor_max_angle = deg_to_rad(45.0)
	floor_snap_length = 0.65
	wall_min_slide_angle = 0.0
	safe_margin = 0.02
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


func get_yaw_rate() -> float:
	return _yaw_rate


## True 360-deg chassis slip angle (-180..+180 deg) so spinouts past 90 deg are never masked.
func get_slip_angle_deg() -> float:
	if sqrt(_v_long * _v_long + _v_lat * _v_lat) < 2.0:
		return 0.0
	return rad_to_deg(atan2(_v_lat, _v_long))


func get_gear_label() -> String:
	if current_gear < 0:
		return "R"
	return str(maxi(current_gear, 1))


func _compute_grip_lock_deg(abs_kmh: float) -> float:
	if abs_kmh <= 60.0:
		return lerpf(17.5, 12.6, abs_kmh / 60.0)
	if abs_kmh <= 150.0:
		return lerpf(12.6, 6.2, (abs_kmh - 60.0) / 90.0)
	return lerpf(6.2, 2.7, clampf((abs_kmh - 150.0) / 150.0, 0.0, 1.0))


## Current effective full-lock front-wheel reference angle (deg) used to map NFS17 target wheel angle
## (steer_input * 27 deg from libapp.so RaycastCar::GetSteeringAngle) 1:1 into ArcadeCar steering.
func get_steering_reference_deg() -> float:
	var speed_si_total := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	var abs_kmh := speed_si_total * 3.6
	var grip_lock := _compute_grip_lock_deg(abs_kmh)
	var slide_open := 0.0
	if _slide_carry or _ebrake_lock_amount > 0.25:
		slide_open = clampf((absf(get_slip_angle_deg()) - 7.0) / 12.0, 0.0, 1.0)
	if slide_open <= 0.001:
		return grip_lock
	var drift_ref := minf(lerpf(32.0, 24.0, clampf(abs_kmh / 260.0, 0.0, 1.0)), 18.0)
	return lerpf(grip_lock, drift_ref, slide_open)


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
	_ebrake_lock_amount = 0.0
	_ebrake_carry_timer = 0.0
	_ebrake_arm_timer = 0.0
	_ebrake_hold_timer = 0.0
	_drift_sign = 0.0
	_drift_target_deg = 0.0
	_drift_grace_timer = 0.0
	_prev_same_steer_on = false
	_shift_timer = 0.0
	current_gear = 1
	current_rpm = _idle_rpm
	rpm_ratio = 0.0
	is_shifting = false
	current_speed_mps = 0.0
	displayed_kmh = 0.0
	current_throttle = 0.0
	last_steer_rad = 0.0
	current_surface_type = "track_asphalt"
	_surf_c_rr = ROLLING_RESIST
	_surf_extra_drag = 0.0
	_surf_grip_mult = 1.0
	_surf_nitro_mult = 1.0
	_wall_scraping_prev = false
	velocity = Vector3.ZERO
	_visual_pitch = 0.0
	_visual_roll = 0.0
	_slope_pitch = 0.0
	_slope_roll = 0.0
	is_boosting = false
	is_drifting = false
	if _visual_pivot != null:
		_visual_pivot.rotation = Vector3.ZERO
	for wr in _wheel_rigs:
		(wr["steer_pivot"] as Node3D).rotation = Vector3.ZERO
		(wr["spin_pivot"] as Node3D).rotation = Vector3.ZERO
	if _skid_marks != null:
		_skid_marks.clear_marks()


func get_forward_dir() -> Vector3:
	return Vector3(-sin(_heading_rad), 0.0, -cos(_heading_rad))


func get_right_dir() -> Vector3:
	return Vector3(cos(_heading_rad), 0.0, -sin(_heading_rad))


func _setup_car() -> void:
	for child in get_children():
		child.queue_free()
	_brake_lights.clear()
	_brake_state_initialized = false
	_wheel_rigs.clear()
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
	_rig_car_wheels(_car_visual)

	var bsize: Vector3 = _car_visual.get_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	_car_half_width = maxf(bsize.x * 0.46, 0.82)
	_car_half_len = maxf(bsize.z * 0.46, 1.95)

	# Compound anti-ghost-edge hull for GodotPhysics3D (no internal-edge removal on Web WASM):
	# - Upper BoxShape3D (lifted r=0.34m above ground) keeps exact 1:1 car width/length & crisp wall normals.
	# - Four corner wheel SphereShape3D skids (r=0.34m, bottoms flush at y=0.0) eliminate sharp lower edges
	#   so coplanar road triangles & micro-steps (<0.06m) never trigger horizontal ghost-edge collisions.
	var col_w := _car_half_width * 1.92
	var col_l := _car_half_len * 1.88
	var wheel_r := 0.34
	var upper_h := 1.05 - wheel_r
	var upper_col := CollisionShape3D.new()
	upper_col.name = "BodyBoxCollider"
	var upper_box := BoxShape3D.new()
	upper_box.size = Vector3(col_w, upper_h, col_l)
	upper_col.shape = upper_box
	upper_col.position = Vector3(0.0, wheel_r + upper_h * 0.5, 0.0)
	add_child(upper_col)

	var sx_off := maxf(col_w * 0.5 - wheel_r, 0.05)
	var sz_off := maxf(col_l * 0.5 - wheel_r, 0.10)
	var corner_tags := [["FL", -1.0, -1.0], ["FR", 1.0, -1.0], ["RL", -1.0, 1.0], ["RR", 1.0, 1.0]]
	for entry in corner_tags:
		var wc := CollisionShape3D.new()
		wc.name = "WheelSkid_%s" % str(entry[0])
		var ws := SphereShape3D.new()
		ws.radius = wheel_r
		wc.shape = ws
		wc.position = Vector3(float(entry[1]) * sx_off, wheel_r, float(entry[2]) * sz_off)
		add_child(wc)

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

	# Load NFS:MW (2005) attributes.bin v2 handling traits (RWD/AWD split, YAW_CONTROL, brake bias).
	_torque_split = clampf(float(spec.get("torque_split", 0.0)), 0.0, 1.0)
	_yaw_speed = clampf(float(spec.get("yaw_speed", 0.35)), 0.10, 1.20)
	var yc_raw: Array = spec.get("yaw_control", [])
	if yc_raw.size() >= 4:
		_yaw_control = [
			float(yc_raw[0]),
			float(yc_raw[1]),
			float(yc_raw[2]),
			float(yc_raw[3]),
		]
	else:
		_yaw_control = [0.20, 0.50, 0.80, 1.00]

	var bf := maxf(float(spec.get("brake_front", 450.0)), 1.0)
	var br := maxf(float(spec.get("brake_rear", 450.0)), 1.0)
	var block := clampf(float(spec.get("brake_lock", 3.2)), 1.5, 5.0)
	_brake_front_ratio = clampf((bf / (bf + br)) + (block - 3.0) * 0.04, 0.54, 0.72)

	# Calibrated peak-and-drop street/track tire grip so rear can genuinely break loose & spin out.
	var sf := float(spec.get("static_grip_front", 2.0))
	var sr := float(spec.get("static_grip_rear", 2.1))
	var df := float(spec.get("dynamic_grip_front", 1.8))
	var dr := float(spec.get("dynamic_grip_rear", 1.85))
	var gsf := float(spec.get("grip_scale_front", 1.0))
	var gsr := float(spec.get("grip_scale_rear", 1.0))
	_mu_front_static = clampf(sf * lerpf(1.00, 1.12, gsf - 1.0) * 1.14, 1.65, 2.62)
	_mu_rear_static = clampf(sr * lerpf(1.00, 1.12, gsr - 1.0) * 1.14, 1.68, 2.69)
	_mu_front_dyn = clampf(df * 1.12, 1.40, 2.40)
	_mu_rear_dyn = clampf(dr * 1.08, 1.41, 2.47)

	var brake_sum := bf + br
	_brake_decel_si = clampf(lerpf(12.5, 17.5, (brake_sum - 600.0) / 600.0), 11.5, 18.5)
	_ebrake_decel_si = clampf(float(spec.get("ebrake", 700.0)) / 92.0, 6.8, 10.5)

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

	if is_player and not (OS.has_feature("android") or OS.has_feature("ios")):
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

	_collect_brake_lights(_car_visual)
	_apply_brake_lights(false)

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

	# Steering response:
	# - Keyboard / digital buttons: speed-sensitive ramp-in prevents tiny A/D taps snapping to full lock
	# - Analog gravity tilt (aligned with NFS17 libapp.so 0xf5726): direct immediate follow without keyboard lag
	var speed_si_total := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	var abs_kmh := speed_si_total * 3.6
	var is_counter_cmd := (_v_lat * raw_steer < -0.5) and _v_long > 4.0
	if analog_steer_direct and not use_external_input:
		var direct_resp := 28.0 if not is_counter_cmd else 36.0
		_steer_input = move_toward(_steer_input, raw_steer, direct_resp * delta)
	else:
		var ramp_in := lerpf(6.2, 3.6, clampf(abs_kmh / 240.0, 0.0, 1.0))
		if is_counter_cmd:
			ramp_in *= 1.65  # Snappy counter-steer response when catching a slide!
		var steer_resp := (ramp_in if absf(raw_steer) > 0.05 else 11.5) * clampf(_steering_ratio, 0.85, 1.15)
		_steer_input = move_toward(_steer_input, raw_steer, steer_resp * delta)

	is_boosting = (not controls_locked) and raw_nitro and nitro_amount > 0.005 and _v_long > 4.0
	if is_boosting:
		nitro_amount = maxf(0.0, nitro_amount - delta / NOS_CAPACITY_SEC)
	elif not controls_locked and is_on_floor():
		# STRICT drift-only nitro recharge (zero passive regen while cruising, braking, parked, or spinning >68 deg).
		var slip_abs_now := absf(get_slip_angle_deg())
		var speed_si_now := sqrt(_v_long * _v_long + _v_lat * _v_lat)
		if (
			_v_long > DRIFT_NITRO_MIN_LONG_SI
			and slip_abs_now >= DRIFT_NITRO_SLIP_MIN_DEG
			and slip_abs_now <= DRIFT_NITRO_SLIP_MAX_DEG
		):
			var slip_factor := clampf((slip_abs_now - DRIFT_NITRO_SLIP_MIN_DEG) / 24.0, 0.20, 1.15)
			var speed_factor := clampf(speed_si_now / 36.0, 0.35, 1.25)
			nitro_amount = minf(1.0, nitro_amount + delta * DRIFT_NITRO_RATE * slip_factor * speed_factor * _surf_nitro_mult)

	# Compute longitudinal drive force from real NFS:MW engine & gearbox.
	current_throttle = raw_throttle
	var prev_gear := current_gear
	var f_drive := _step_drivetrain_si(delta, raw_throttle, raw_brake)
	if current_gear != prev_gear and current_gear > 0:
		shifted_gear.emit(current_gear)
	is_braking = (raw_brake > 0.08 and _v_long > 2.5) or (raw_throttle > 0.08 and _v_long < -0.5)

	# Update continuous handbrake lock buffer (0..1) + straight-tap arming window using raw_steer
	# so even an ultra-light 0.08s tap initiates a small drift cleanly without lag swallowing it.
	var eff_ebrake := raw_ebrake or _ebrake_hold_timer > 0.0
	if raw_ebrake:
		_ebrake_lock_amount = 1.0
		_ebrake_carry_timer = EBRAKE_CARRY_LAG_SEC
		if not _slide_carry and absf(raw_steer) < DRIFT_STEER_THRESHOLD and speed_si_total > 8.0:
			_ebrake_arm_timer = EBRAKE_STRAIGHT_ARM_SEC
	else:
		if (
			_ebrake_arm_timer > 0.0
			and absf(raw_steer) > DRIFT_STEER_THRESHOLD
			and not _slide_carry
			and speed_si_total > 8.0
		):
			_ebrake_hold_timer = EBRAKE_ARM_HOLD_SEC
			_ebrake_lock_amount = 1.0
			_ebrake_carry_timer = maxf(_ebrake_carry_timer, EBRAKE_CARRY_LAG_SEC)
			_ebrake_arm_timer = 0.0
			eff_ebrake = true
		elif _ebrake_hold_timer > 0.0:
			_ebrake_hold_timer = maxf(0.0, _ebrake_hold_timer - delta)
			_ebrake_lock_amount = 1.0
			_ebrake_carry_timer = maxf(_ebrake_carry_timer, EBRAKE_CARRY_LAG_SEC)
		else:
			_ebrake_lock_amount = move_toward(_ebrake_lock_amount, 0.0, delta / EBRAKE_RELEASE_DECAY_SEC)
			_ebrake_carry_timer = maxf(0.0, _ebrake_carry_timer - delta)
			_ebrake_arm_timer = maxf(0.0, _ebrake_arm_timer - delta)

	# Speed-sensitive steering lock (matches NFS:MW DoHumanSteering):
	# - Calm, grip-planted lock across 30..220 km/h so ordinary A/D taps & S-curves never trigger unintended drift
	# - Only open drift_lock during active handbrake slide carry, slip buildup inside a slide, or counter-steer!
	var grip_lock := _compute_grip_lock_deg(abs_kmh)
	var slip_deg_now := absf(get_slip_angle_deg())
	var drift_lock := lerpf(32.0, 24.0, clampf(abs_kmh / 260.0, 0.0, 1.0))
	var slide_open := 0.0
	if _slide_carry or _ebrake_lock_amount > 0.25:
		slide_open = clampf((slip_deg_now - 7.0) / 12.0, 0.0, 1.0)
	if is_counter_cmd and (_slide_carry or slip_deg_now > 8.0):
		slide_open = maxf(slide_open, 0.85)
	var max_steer_deg := lerpf(grip_lock, drift_lock, slide_open)
	if _ebrake_lock_amount > 0.15 and not is_counter_cmd and slip_deg_now < 12.0:
		var init_lock := clampf(grip_lock * 1.25, 11.5, 18.5)
		max_steer_deg = maxf(max_steer_deg, lerpf(grip_lock, init_lock, _ebrake_lock_amount))
	var steer_rad := _steer_input * deg_to_rad(max_steer_deg)
	last_steer_rad = steer_rad

	# Accessible handbrake-gated drift-intent state machine:
	# - Ordinary A/D steering (no Space) NEVER enters _slide_carry
	# - Ultra-light Space+A/D or Space-then-A/D tap starts a small controllable drift immediately
	# - Continuous hold OR repeated taps smoothly stack larger angles; counter-steer unwinds crisply
	var awd_t := clampf(_torque_split * 2.0, 0.0, 1.0)
	var max_target_deg := lerpf(DRIFT_MAX_TARGET_RWD_DEG, DRIFT_MAX_TARGET_AWD_DEG, awd_t)
	var can_init_drift := (eff_ebrake or _ebrake_lock_amount > 0.15) and _v_long > 8.0 and speed_si_total > 9.0
	if not _slide_carry:
		if can_init_drift and absf(raw_steer) > DRIFT_STEER_THRESHOLD:
			_slide_carry = true
			_drift_sign = signf(raw_steer)
			_drift_target_deg = DRIFT_INIT_TARGET_DEG
			_drift_grace_timer = DRIFT_GRACE_SEC
			_prev_same_steer_on = true
	else:
		var same_cmd := raw_steer * _drift_sign
		if speed_si_total < 6.0 or slip_deg_now > 95.0:
			_slide_carry = false
			_drift_sign = 0.0
			_drift_target_deg = 0.0
			_drift_grace_timer = 0.0
			_prev_same_steer_on = false
		elif same_cmd > DRIFT_STEER_THRESHOLD:
			if not _prev_same_steer_on:
				_drift_target_deg = minf(max_target_deg, _drift_target_deg + DRIFT_TAP_STEP_DEG)
			else:
				_drift_target_deg = minf(max_target_deg, _drift_target_deg + DRIFT_HOLD_RAMP_DPS * same_cmd * delta)
			_drift_grace_timer = DRIFT_GRACE_SEC
			_prev_same_steer_on = true
		elif same_cmd < -DRIFT_STEER_THRESHOLD:
			var cs_mag := smoothstep(0.12, 0.85, absf(same_cmd))
			_drift_target_deg = maxf(0.0, _drift_target_deg - DRIFT_COUNTER_DECAY_DPS * cs_mag * delta)
			if absf(same_cmd) > 0.45:
				_drift_grace_timer = 0.0
			_prev_same_steer_on = false
			if _drift_target_deg <= 1.0 and slip_deg_now < 8.5:
				if raw_ebrake and absf(raw_steer) > DRIFT_STEER_THRESHOLD:
					_drift_sign = signf(raw_steer)
					_drift_target_deg = DRIFT_INIT_TARGET_DEG
					_drift_grace_timer = DRIFT_GRACE_SEC
					_prev_same_steer_on = true
				else:
					_slide_carry = false
					_drift_sign = 0.0
					_drift_target_deg = 0.0
		else:
			_prev_same_steer_on = false
			if _drift_grace_timer > 0.0:
				_drift_grace_timer = maxf(0.0, _drift_grace_timer - delta)
				if not raw_ebrake:
					_drift_target_deg = maxf(0.0, _drift_target_deg - DRIFT_GRACE_DECAY_DPS * delta)
			elif raw_ebrake:
				_drift_target_deg = move_toward(
					_drift_target_deg,
					minf(_drift_target_deg, DRIFT_INIT_TARGET_DEG + 1.5),
					DRIFT_RELEASE_DECAY_DPS * 0.65 * delta
				)
			else:
				_drift_target_deg = maxf(0.0, _drift_target_deg - DRIFT_RELEASE_DECAY_DPS * delta)
				if _drift_target_deg <= 0.5 and slip_deg_now < DRIFT_EXIT_SLIP_DEG:
					_slide_carry = false
					_drift_sign = 0.0
					_drift_target_deg = 0.0

	# Update ground surface resistance / grip once per physics tick (smoothed for seamless curb/off-road transitions).
	_update_ground_surface(delta)

	# Sub-stepped 2-axle peak-and-drop tire physics:
	# Keep full 6 substeps (360 Hz) for player feel; use 2 substeps for AI cars to save mobile CPU.
	var substeps := TIRE_SUBSTEPS if is_player else 2
	var sub_dt := delta / float(substeps)
	for _s in range(substeps):
		_step_bicycle_substep(sub_dt, f_drive, raw_throttle, raw_brake, raw_ebrake, steer_rad, raw_steer)

	var slip_deg := absf(get_slip_angle_deg())
	var speed_si_post := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	# Require real chassis slip (>4.5 deg) before flagging visual/camera drift so ChaseCamera doesn't
	# prematurely flatten yaw follow at slip = -0.26 deg during handbrake turn-in.
	is_drifting = is_on_floor() and ((_slide_carry and slip_deg > 4.5) or (slip_deg > DRIFT_ENTER_SLIP_DEG and _v_long > 6.0)) and speed_si_post > 6.0
	if is_drifting:
		# Smooth continuous factor (-1..+1) so tank-slappers never snap ChaseCamera instantaneously.
		_drift_dir = clampf(_v_lat / 8.0, -1.0, 1.0)
	else:
		_drift_dir = move_toward(_drift_dir, 0.0, delta * 4.5)

	var fwd := get_forward_dir()
	var right := get_right_dir()
	var world_fwd := _v_long / WORLD_SPEED_DIVISOR
	var world_lat := _v_lat / WORLD_SPEED_DIVISOR

	var pre_vel_si := fwd * _v_long + right * _v_lat
	var pre_speed_si := pre_vel_si.length()
	velocity.x = fwd.x * world_fwd + right.x * world_lat
	velocity.z = fwd.z * world_fwd + right.z * world_lat
	if is_on_floor():
		velocity.y = 0.0
	else:
		velocity.y = maxf(velocity.y - GRAVITY * delta, -40.0)

	move_and_slide()

	# Angle-based forgiving wall scrape solver:
	# - Scans ALL slide collisions (index 0 is frequently the floor).
	# - Recomputes post-hit velocity from incoming velocity & weighted inward wall normal
	#   instead of move_and_slide() velocity.xz (which collapses to 0 via n0.cross(n1) on curved seams).
	# - Shallow scrapes (5-35 deg) preserve tangential momentum with light drag;
	#   heavy/head-on hits (51-85+ deg) blend in crush deceleration.
	var n_cols := get_slide_collision_count()
	if n_cols > 0 and pre_speed_si > 0.2:
		var avg_n := Vector3.ZERO
		var best_n := Vector3.ZERO
		var best_approach := 0.0
		var wall_hits := 0
		for ci in range(n_cols):
			var c := get_slide_collision(ci)
			var cn := c.get_normal()
			if absf(cn.y) >= 0.35:
				continue
			cn.y = 0.0
			if cn.length_squared() < 1e-6:
				continue
			cn = cn.normalized()
			var approach := -pre_vel_si.dot(cn)
			if approach > 0.01:
				wall_hits += 1
				avg_n += cn * approach
				if approach > best_approach:
					best_approach = approach
					best_n = cn
		if wall_hits > 0:
			var wall_n := avg_n.normalized() if avg_n.length_squared() > 1e-6 else best_n
			var approach_si := maxf(-pre_vel_si.dot(wall_n), 0.0)
			var sin_theta := clampf(approach_si / pre_speed_si, 0.0, 1.0)
			var wall_tan := Vector3(-wall_n.z, 0.0, wall_n.x)
			var v_tan := pre_vel_si.dot(wall_tan)
			if v_tan < 0.0:
				wall_tan = -wall_tan
				v_tan = -v_tan

			if approach_si > 3.2 and (not _wall_scraping_prev or approach_si > 10.0):
				impact_occurred.emit(clampf(approach_si / 26.0, 0.14, 1.0))
			_wall_scraping_prev = true

			var scrape_drag_si := lerpf(1.8, 3.8, clampf(sin_theta / 0.6, 0.0, 1.0))
			var crush_mult := lerpf(1.0, 0.35, smoothstep(0.78, 0.97, sin_theta))
			var keep_speed := maxf(v_tan * crush_mult - scrape_drag_si * delta, 0.0)

			var bounce_si := clampf(approach_si * lerpf(0.14, 0.12, sin_theta), 0.0, 2.6)
			if sin_theta < 0.35 and pre_speed_si > 8.0:
				bounce_si = maxf(bounce_si, 0.35)

			if _v_long > 4.0 and sin_theta < 0.80 and fwd.dot(wall_n) < -0.05 and fwd.dot(wall_tan) > 0.25:
				var tan_yaw := atan2(-wall_tan.x, -wall_tan.z)
				var align_rate := lerpf(16.0, 10.0, clampf(sin_theta / 0.7, 0.0, 1.0))
				_heading_rad = lerp_angle(_heading_rad, tan_yaw, 1.0 - exp(-align_rate * delta))

			var out_vel_si := wall_tan * keep_speed + wall_n * bounce_si
			var post_fwd := get_forward_dir()
			var post_right := get_right_dir()
			_v_long = out_vel_si.dot(post_fwd)
			_v_lat = out_vel_si.dot(post_right)
			_yaw_rate *= 0.25
			velocity.x = out_vel_si.x / WORLD_SPEED_DIVISOR
			velocity.z = out_vel_si.z / WORLD_SPEED_DIVISOR

			# Recover horizontal slide travel lost when move_and_slide() stalled on a curved seam crease.
			var moved_flat := Vector3(get_real_velocity().x, 0.0, get_real_velocity().z).length() * WORLD_SPEED_DIVISOR
			if sin_theta < 0.55 and moved_flat < keep_speed * 0.65:
				move_and_collide((wall_tan * (keep_speed - moved_flat) / WORLD_SPEED_DIVISOR) * delta)
		else:
			_wall_scraping_prev = false
	else:
		_wall_scraping_prev = false

	rotation.y = _heading_rad
	var speed_si_end := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	current_speed_mps = speed_si_end / WORLD_SPEED_DIVISOR
	displayed_kmh = speed_si_end * 3.6

	# Emit rear-tire rubber skid marks strictly while grounded during active drift or locked handbrake.
	if _skid_marks != null:
		var locked_straight := raw_ebrake and speed_si_end > 4.0
		if is_on_floor() and (is_drifting or locked_straight):
			var rear_center := global_position - fwd * (_car_half_len * 0.62)
			var rear_l := rear_center - right * (_car_half_width * 0.78)
			var rear_r := rear_center + right * (_car_half_width * 0.78)
			var mark_strength := 0.85 if locked_straight else clampf((slip_deg - 8.0) / 20.0, 0.18, 1.0)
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
		var rev_factor := clampf((REVERSE_SPEED_SI + _v_long) / 2.5, 0.0, 1.0)
		return -raw_brake * _mass_kg * 6.5 * rev_factor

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
		if is_boosting:
			f_drive *= (1.0 + NOS_TORQUE_BOOST)
		f_drive = minf(f_drive, _mass_kg * SI_GRAVITY * (1.65 if is_boosting else 1.32))
		if current_gear == _gears.size() and raw_rpm > shift_rpm * 1.02:
			f_drive = 0.0
	elif is_boosting:
		f_drive = _mass_kg * SI_GRAVITY * 0.42
	return f_drive


func _tire_mu_curve(abs_alpha: float, mu_static: float, mu_dyn: float, peak_rad: float, deep_floor: float = 0.66, decay_scale: float = 1.05) -> float:
	var u := abs_alpha / maxf(peak_rad, 0.01)
	if u <= 1.0:
		return mu_static * sin(u * PI * 0.5)
	# Post-peak falloff drops cleanly below dynamic grip deep in slide -> enables exhilarating drift carry & real spinouts!
	var drop := exp(-(u - 1.0) / decay_scale)
	return lerpf(mu_dyn * deep_floor, mu_static, drop)


func _load_factor(fz: float) -> float:
	var fz_ref := 0.5 * _mass_kg * SI_GRAVITY
	return clampf(1.0 - LOAD_SENSITIVITY * (fz / maxf(fz_ref, 1.0) - 1.0), 0.78, 1.14)


func _step_bicycle_substep(
	dt: float,
	f_drive: float,
	raw_throttle: float,
	raw_brake: float,
	raw_ebrake: bool,
	steer_rad: float,
	raw_steer: float,
) -> void:
	var v_total := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	var f_aero := 0.5 * AIR_DENSITY * (_drag_coeff + _surf_extra_drag) * FRONTAL_AREA * _v_long * absf(_v_long)
	var f_down := 0.5 * AIR_DENSITY * _aero_coeff * FRONTAL_AREA * v_total * v_total
	if is_boosting:
		f_down *= 1.15
	var f_roll := _surf_c_rr * _mass_kg * SI_GRAVITY * signf(_v_long)
	var rev_to_fwd_brake := raw_throttle > 0.05 and _v_long < -0.3
	var eff_f_drive := 0.0 if rev_to_fwd_brake else f_drive
	var f_brake_mag := 0.0
	if rev_to_fwd_brake:
		f_brake_mag = -_mass_kg * _brake_decel_si * raw_throttle
	elif current_gear > 0 and raw_brake > 0.01 and absf(_v_long) > 0.3:
		f_brake_mag = _mass_kg * _brake_decel_si * raw_brake * signf(_v_long)
	# Smooth handbrake drag curve eliminates the 4.1x cliff at |steer|=0.12 (no +0.87g front-load shock!).
	# Slightly stronger trail-brake drag while turning trims excess entry speed into tight bends.
	var eb_steer_t := smoothstep(0.0, 0.28, absf(_steer_input))
	var eb_drag_mult := lerpf(0.58, 0.36, eb_steer_t)
	var f_ebrake_mag := (
		_mass_kg * (_ebrake_decel_si * eb_drag_mult) * signf(_v_long)
		if (raw_ebrake and absf(_v_long) > 0.35)
		else 0.0
	)
	var f_eng_brk := (
		_mass_kg * (0.75 if _slide_carry else 1.45) * signf(_v_long)
		if (raw_throttle < 0.01 and raw_brake < 0.01 and not raw_ebrake and absf(_v_long) > 0.5)
		else 0.0
	)

	# Dynamic weight transfer (braking / lift-off loads front and lightens rear -> sharper turn-in & tail rotation!).
	# Soften coasting lift-off pitch shift during normal grip driving so releasing W while tapping A/D never snap-spins.
	var wt := _mass_kg * _prev_a_long * (CG_HEIGHT / _wheel_base)
	if not _slide_carry and _ebrake_lock_amount < 0.05 and raw_throttle < 0.05:
		wt *= 0.35
	var fz_front := clampf(
		_mass_kg * SI_GRAVITY * (_cg_to_rear / _wheel_base) - wt + 0.45 * f_down,
		0.20 * _mass_kg * SI_GRAVITY,
		0.95 * _mass_kg * SI_GRAVITY
	)
	var fz_rear := clampf(
		_mass_kg * SI_GRAVITY * (_cg_to_front / _wheel_base) + wt + 0.55 * f_down,
		0.20 * _mass_kg * SI_GRAVITY,
		0.95 * _mass_kg * SI_GRAVITY
	)

	var lf_front := _load_factor(fz_front)
	var lf_rear := _load_factor(fz_rear)
	var f_lat_front := 0.0
	var f_lat_rear := 0.0

	# Low-speed kinematic fallback checks TOTAL ground speed (never stops sideways spinouts!).
	if v_total < 4.0:
		var kin_yaw := (_v_long / _wheel_base) * tan(steer_rad)
		_yaw_rate = lerpf(_yaw_rate, kin_yaw, clampf(14.0 * dt, 0.0, 1.0))
		_v_lat = move_toward(_v_lat, 0.0, 16.0 * dt)
	else:
		var v_ref := maxf(absf(_v_long), 4.5)
		var v_dir := 1.0 if _v_long >= 0.0 else -1.0
		var v_lat_f := _v_lat - _cg_to_front * _yaw_rate
		var v_lat_r := _v_lat + _cg_to_rear * _yaw_rate
		var alpha_f := atan2(v_lat_f, v_ref) + steer_rad * v_dir
		var alpha_r := atan2(v_lat_r, v_ref)

		# True peak-and-drop slip curves: front stays biting while rear drops steeply past peak
		# -> crisp handbrake kick-out, thrilling drift carry, and REAL uncorrected spinout!
		var beta_now := atan2(_v_lat, maxf(absf(_v_long), 5.0))
		var abs_beta_now := absf(beta_now)
		var is_drift_tire := _slide_carry or _ebrake_lock_amount > 0.05
		var mu_f_peak := _mu_front_static * _surf_grip_mult * (1.06 if is_boosting else 1.0)
		var mu_r_peak := _mu_rear_static * _surf_grip_mult
		# Keep strong apex-biting grip through drifts (esp. tight bends) so rear stays controllable
		# instead of icing out into the outer guardrail, while front still leads the nose inward.
		var f_deep_floor := 1.14 if is_drift_tire else 0.94
		var r_deep_floor := 0.76 if is_drift_tire else 1.02
		var r_decay_scale := 1.48 if is_drift_tire else 1.25
		var mu_f := _tire_mu_curve(absf(alpha_f), mu_f_peak, _mu_front_dyn * _surf_grip_mult, deg_to_rad(PEAK_SLIP_FRONT_DEG), f_deep_floor, 1.05)
		var mu_r := _tire_mu_curve(absf(alpha_r), mu_r_peak, _mu_rear_dyn * _surf_grip_mult, deg_to_rad(PEAK_SLIP_REAR_DEG), r_deep_floor, r_decay_scale)

		# Smooth handbrake rear grip release driven by _ebrake_lock_amount buffer (prevents tap-release snap-back).
		# Keep enough lateral bite during turn-in so the car carves the bend instead of sliding straight out.
		if _ebrake_lock_amount > 0.001:
			mu_r *= lerpf(1.0, 0.40, _ebrake_lock_amount)

		# Combined traction/friction ellipse driven by real TORQUE_SPLIT (RWD vs AWD)!
		# Handbrake already drops mu_r above, so weight f_ebrake_mag lightly to avoid double-crushing rear grip.
		var f_drive_f := eff_f_drive * _torque_split
		var f_drive_r := eff_f_drive * (1.0 - _torque_split)
		var f_brake_f := f_brake_mag * _brake_front_ratio
		var f_brake_r := f_brake_mag * (1.0 - _brake_front_ratio)
		var f_long_f_dem := absf(f_drive_f) + absf(f_brake_f)
		var f_long_r_dem := absf(f_drive_r) + absf(f_brake_r) + absf(f_ebrake_mag) * 0.25

		var cap_f := maxf(mu_f_peak * lf_front * fz_front, 1.0)
		var cap_r := maxf(mu_r_peak * lf_rear * fz_rear, 1.0)
		var u_f := minf(f_long_f_dem / cap_f, 0.96)
		var u_r := minf(f_long_r_dem / cap_r, 0.96)
		var lat_budget_f := sqrt(maxf(1.0 - u_f * u_f, 0.44))
		var lat_budget_r := sqrt(maxf(1.0 - u_r * u_r, 0.44 if is_drift_tire else 0.08))

		f_lat_front = -signf(alpha_f) * mu_f * lf_front * fz_front * lat_budget_f
		f_lat_rear = -signf(alpha_r) * mu_r * lf_rear * fz_rear * lat_budget_r

		# Pure physical yaw moment from front/rear axles.
		var tau_tires := -f_lat_front * _cg_to_front * cos(steer_rad) + f_lat_rear * _cg_to_rear
		var beta := beta_now
		var abs_beta := abs_beta_now

		if _slide_carry and _drift_sign != 0.0 and _v_long > 4.0:
			# Critically-damped drift-attitude PD torque tracks light taps, stacked multi-taps,
			# continuous holds, and counter-steer unwinds while keeping real tire lateral bite intact.
			var tgt_rad := _drift_sign * deg_to_rad(_drift_target_deg)
			var slip_err := tgt_rad - beta
			var awd_t := clampf(_torque_split * 2.0, 0.0, 1.0)
			var awd_damp := lerpf(1.0, 0.88, awd_t)
			var t_scale := 1.0
			if raw_steer * _drift_sign > 0.75 and abs_beta > deg_to_rad(52.0) and _torque_split < 0.25:
				# Sustained full-lock RWD drifts can still push past 52 deg into a real spinout.
				t_scale = clampf(1.0 - (abs_beta - deg_to_rad(52.0)) / deg_to_rad(20.0), 0.0, 1.0)
			var tau_pd := (DRIFT_PD_KP * awd_damp * slip_err - DRIFT_PD_KD * _yaw_rate) * _yaw_inertia * t_scale
			var tire_cancel := DRIFT_PD_TIRE_CANCEL * t_scale
			var yaw_acc := (tau_tires * (1.0 - tire_cancel) + tau_pd) / _yaw_inertia
			_yaw_rate += yaw_acc * dt
		else:
			# Bounded Black Box YAW_CONTROL stabilizer for calm normal grip driving & self-centering.
			var tau_yc := 0.0
			var tau_cs := 0.0
			if _v_long > 0.5:
				var yc_rear := lerpf(_yaw_control[2], _yaw_control[3], clampf(abs_beta / deg_to_rad(20.0), 0.0, 1.0))
				var spin_fade := clampf(1.0 - (abs_beta - deg_to_rad(20.0)) / deg_to_rad(20.0), 0.0, 1.0)
				if _ebrake_lock_amount > 0.001:
					spin_fade *= lerpf(1.0, 0.12, _ebrake_lock_amount)
				tau_yc = -signf(beta) * yc_rear * 0.11 * 5.8 * minf(abs_beta, 0.60) * spin_fade * _mass_kg * SI_GRAVITY * _cg_to_rear

				# Counter-steer assist (ONLY when steering opposite to tail swing: _steer_input * beta < 0).
				if _steer_input * beta < -0.02 and abs_beta < deg_to_rad(82.0):
					tau_cs = _steer_input * (0.62 + 0.35 * _yaw_speed) * minf(abs_beta, 0.85) * _mass_kg * SI_GRAVITY * _cg_to_front

			var c_damp := 0.90
			if absf(_steer_input) < 0.15 and abs_beta < deg_to_rad(22.0):
				c_damp += 0.42  # Authentic front caster self-centering when player lets go of A/D
			var damp := _yaw_rate * _yaw_inertia * c_damp
			var yaw_acc := (tau_tires + tau_yc + tau_cs - damp) / _yaw_inertia
			_yaw_rate += yaw_acc * dt

	# Soften steering scrub drag slightly during forward power-slides (keeps NFS drift speed & flow exhilarating!)
	var scrub_mult := 0.34 if ((_slide_carry or absf(_v_lat) > 3.5) and _v_long > 5.0 and not raw_brake > 0.05) else 0.85
	var a_long_ext := (
		(eff_f_drive - f_aero - f_roll - f_brake_mag - f_ebrake_mag - f_eng_brk + f_lat_front * sin(steer_rad) * scrub_mult)
		/ _mass_kg
	)
	var a_lat_ext := (f_lat_front * cos(steer_rad) + f_lat_rear) / _mass_kg

	var dv_long := a_long_ext - _v_lat * _yaw_rate
	var dv_lat := a_lat_ext + _v_long * _yaw_rate

	_prev_a_long = clampf(a_long_ext, -18.0, 14.0)
	_v_long += dv_long * dt
	_v_lat += dv_lat * dt
	_heading_rad += _yaw_rate * dt

	if raw_throttle < 0.01 and raw_brake < 0.01 and not raw_ebrake and sqrt(_v_long * _v_long + _v_lat * _v_lat) < 0.28:
		_v_long = 0.0
		_v_lat = 0.0
		_yaw_rate = 0.0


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

	# Align car chassis smoothly to real terrain/tunnel ramp slope normal.
	var goal_sp := 0.0
	var goal_sr := 0.0
	if is_on_floor():
		var fn := get_floor_normal()
		var local_n := global_transform.basis.inverse() * fn
		goal_sp = clampf(atan2(local_n.z, maxf(local_n.y, 0.2)), deg_to_rad(-18.0), deg_to_rad(18.0))
		goal_sr = clampf(atan2(-local_n.x, maxf(local_n.y, 0.2)), deg_to_rad(-12.0), deg_to_rad(12.0))
	var sw := 1.0 - exp(-10.0 * delta)
	_slope_pitch = lerpf(_slope_pitch, goal_sp, sw)
	_slope_roll = lerpf(_slope_roll, goal_sr, sw)
	_visual_pivot.rotation = Vector3(_visual_pitch + _slope_pitch, 0.0, _visual_roll + _slope_roll)

	if is_inside_tree():
		_apply_brake_lights(braking)

	# Drive 4-wheel rolling spin (matching exact Godot world speed) & front-wheel steering angle.
	if not _wheel_rigs.is_empty():
		var world_v_long := _v_long / WORLD_SPEED_DIVISOR
		for wr in _wheel_rigs:
			var rad := maxf(float(wr["radius"]), 0.22)
			var spin_p: Node3D = wr["spin_pivot"] as Node3D
			spin_p.rotation.x = fmod(spin_p.rotation.x - (world_v_long * delta / rad), TAU)
			if bool(wr["is_front"]):
				(wr["steer_pivot"] as Node3D).rotation.y = last_steer_rad

	var pulse := 0.86 + 0.28 * sin(Time.get_ticks_msec() * 0.06)
	for flame in _nitro_flames:
		flame.visible = is_boosting
		if is_boosting:
			flame.scale = Vector3(1.0, pulse, 1.0)


func _update_ground_surface(delta: float) -> void:
	var query_interval := 3 if is_player else 10
	_surf_query_tick = (_surf_query_tick + 1) % query_interval
	if is_on_floor() and _surf_query_tick == 0 and get_world_3d() != null:
		var detected := ""
		var space := get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(
			global_position + Vector3(0.0, 0.75, 0.0),
			global_position + Vector3(0.0, -1.45, 0.0)
		)
		q.exclude = [get_rid()]
		var hit := space.intersect_ray(q)
		if not hit.is_empty():
			var col_obj: Object = hit.get("collider")
			if col_obj != null:
				var st := str(col_obj.get_meta("surface_type", "track_asphalt"))
				if st == "terrain":
					var wm_ref = col_obj.get_meta("world_manager_ref", null)
					if wm_ref is WeakRef:
						var wm = (wm_ref as WeakRef).get_ref()
						if wm != null and wm.has_method("sample_surface_type"):
							var hit_n: Vector3 = hit.get("normal", Vector3.UP)
							detected = str(wm.sample_surface_type(hit.get("position", global_position), hit_n.y))
				elif st != "wall":
					detected = st
		if not detected.is_empty() and SURFACE_PARAMS.has(detected):
			current_surface_type = detected
	var sp: Dictionary = SURFACE_PARAMS.get(current_surface_type, SURFACE_PARAMS["track_asphalt"])
	var blend := 1.0 - exp(-8.0 * delta)
	_surf_c_rr = lerpf(_surf_c_rr, float(sp["c_rr"]), blend)
	_surf_extra_drag = lerpf(_surf_extra_drag, float(sp["extra_drag"]), blend)
	_surf_grip_mult = lerpf(_surf_grip_mult, float(sp["grip"]), blend)
	_surf_nitro_mult = lerpf(_surf_nitro_mult, float(sp["nitro"]), blend)


func _wheel_corner_key(nlow: String) -> String:
	if nlow.contains("_fl") or nlow.ends_with("fl") or nlow.contains("wheelfl") or nlow.contains("caliper_fl"):
		return "FL"
	if nlow.contains("_fr") or nlow.ends_with("fr") or nlow.contains("wheelfr") or nlow.contains("caliper_fr"):
		return "FR"
	if nlow.contains("_rl") or nlow.contains("_bl") or nlow.contains("wheelbl") or nlow.contains("wheelrl") or nlow.contains("caliper_bl") or nlow.contains("caliper_rl"):
		return "RL"
	if nlow.contains("_rr") or nlow.contains("_br") or nlow.contains("wheelbr") or nlow.contains("wheelrr") or nlow.contains("caliper_br") or nlow.contains("caliper_rr"):
		return "RR"
	return ""


func _local_xform_to(ancestor: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != ancestor:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


func _rig_car_wheels(visual_root: Node3D) -> void:
	if visual_root == null or _visual_pivot == null:
		return
	var wheel_groups: Dictionary = {"FL": [], "FR": [], "RL": [], "RR": []}
	var caliper_groups: Dictionary = {"FL": [], "FR": [], "RL": [], "RR": []}
	var stack: Array[Node] = [visual_root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				var nlow := mi.name.to_lower()
				if not nlow.contains("light") and not nlow.contains("glow"):
					var is_wheel := nlow.contains("wheel")
					var is_cal := nlow.contains("brake") or nlow.contains("caliper")
					if is_wheel or is_cal:
						var ck := _wheel_corner_key(nlow)
						if not ck.is_empty():
							if is_wheel:
								(wheel_groups[ck] as Array).append(mi)
							else:
								(caliper_groups[ck] as Array).append(mi)
		for ch in cur.get_children():
			stack.push_back(ch)

	for ck in ["FL", "FR", "RL", "RR"]:
		var w_list: Array = wheel_groups[ck]
		if w_list.is_empty():
			continue
		var has_bb := false
		var merged := AABB()
		var w_xfs: Array[Transform3D] = []
		for mi_var in w_list:
			var mi := mi_var as MeshInstance3D
			var xf := _local_xform_to(_visual_pivot, mi)
			w_xfs.append(xf)
			var bb := xf * mi.get_aabb()
			if not has_bb:
				merged = bb
				has_bb = true
			else:
				merged = merged.merge(bb)
		if not has_bb:
			continue
		var hub_center := merged.get_center()
		var vis_radius := maxf(merged.size.y * 0.5, 0.22)
		var steer_pivot := Node3D.new()
		steer_pivot.name = "WheelSteer_%s" % ck
		steer_pivot.position = hub_center
		_visual_pivot.add_child(steer_pivot)

		var spin_pivot := Node3D.new()
		spin_pivot.name = "WheelSpin_%s" % ck
		steer_pivot.add_child(spin_pivot)

		var shift_inv := Transform3D(Basis.IDENTITY, -hub_center)
		for i in range(w_list.size()):
			var mi := w_list[i] as MeshInstance3D
			var rel_xf := shift_inv * w_xfs[i]
			mi.get_parent().remove_child(mi)
			spin_pivot.add_child(mi)
			mi.transform = rel_xf

		for cal_var in (caliper_groups[ck] as Array):
			var cmi := cal_var as MeshInstance3D
			var cxf := _local_xform_to(_visual_pivot, cmi)
			var crel := shift_inv * cxf
			cmi.get_parent().remove_child(cmi)
			steer_pivot.add_child(cmi)
			cmi.transform = crel

		_wheel_rigs.append({
			"corner": ck,
			"steer_pivot": steer_pivot,
			"spin_pivot": spin_pivot,
			"radius": vis_radius,
			"is_front": ck == "FL" or ck == "FR",
		})


func _collect_brake_lights(root: Node) -> void:
	if root == null:
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		if cur is MeshInstance3D:
			var mi := cur as MeshInstance3D
			if mi.mesh != null:
				var nlow := mi.name.to_lower()
				if nlow.contains("lights_brakes"):
					var mat := _clone_surface_material(mi, 0)
					if mat != null:
						_brake_lights.append({"kind": "overlay_brake", "mesh": mi, "mat": mat})
				elif nlow.contains("lights_position_back"):
					var mat := _clone_surface_material(mi, 0)
					if mat != null:
						_brake_lights.append({"kind": "position_back", "mesh": mi, "mat": mat})
				elif nlow.contains("lights_position_front_and_back"):
					var mat := _clone_surface_material(mi, 0)
					if mat != null:
						# Keep front DRLs steady (don't flash on brake) while softening rear running glow.
						mat.albedo_color = Color(0.88, 0.88, 0.88, 0.68)
						mat.emission_enabled = true
						mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
						mat.emission = Color(1.0, 1.0, 1.0, 1.0)
						mat.emission_energy_multiplier = 0.45
				else:
					for s in range(mi.mesh.get_surface_count()):
						var src := mi.get_active_material(s)
						if not (src is BaseMaterial3D):
							continue
						var mlow := (src as BaseMaterial3D).resource_name.to_lower()
						var is_tail_lens := (
							mlow.contains("__brakelight")
							or mlow == "brakelight"
							or mlow.contains("taillight")
						)
						if not is_tail_lens:
							continue
						var mat := _clone_surface_material(mi, s)
						if mat != null:
							var em_tex := _get_red_emission_mask(mat.albedo_texture)
							if em_tex != null:
								mat.emission_texture = em_tex
							_brake_lights.append({"kind": "lens_emissive", "mesh": mi, "mat": mat})
		for child in cur.get_children():
			stack.push_back(child)


func _clone_surface_material(mi: MeshInstance3D, surf_idx: int) -> BaseMaterial3D:
	var src := mi.get_active_material(surf_idx)
	if not (src is BaseMaterial3D):
		return null
	var cloned := (src as BaseMaterial3D).duplicate() as BaseMaterial3D
	mi.set_surface_override_material(surf_idx, cloned)
	return cloned


func _get_red_emission_mask(src_tex: Texture2D) -> Texture2D:
	if src_tex == null:
		return null
	var key := src_tex.resource_path if not src_tex.resource_path.is_empty() else str(src_tex.get_rid().get_id())
	if _brakelight_em_cache.has(key):
		return _brakelight_em_cache[key] as Texture2D
	var img := src_tex.get_image()
	if img == null or img.is_empty():
		return src_tex
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	var out_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		for x in range(w):
			var c := img.get_pixel(x, y)
			var redness := clampf((c.r - maxf(c.g, c.b) - 0.12) / 0.35, 0.0, 1.0)
			if redness > 0.01:
				out_img.set_pixel(x, y, Color(c.r * redness, c.g * redness * 0.45, c.b * redness * 0.25, 1.0))
			else:
				out_img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 1.0))
	var out_tex := ImageTexture.create_from_image(out_img)
	_brakelight_em_cache[key] = out_tex
	return out_tex


func _apply_brake_lights(braking: bool) -> void:
	if _brake_state_initialized and _brake_active_state == braking:
		return
	_brake_state_initialized = true
	_brake_active_state = braking
	for entry in _brake_lights:
		var kind: String = str(entry["kind"])
		var mi := entry["mesh"] as MeshInstance3D
		var mat := entry["mat"] as BaseMaterial3D
		if mi == null or mat == null:
			continue
		if kind == "overlay_brake":
			mi.visible = braking
			if braking:
				mat.albedo_color = Color(1.0, 0.88, 0.86, 1.0)
				mat.emission_enabled = true
				mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
				mat.emission = Color(1.0, 0.22, 0.14, 1.0)
				mat.emission_energy_multiplier = 4.2
		elif kind == "position_back":
			mi.visible = true
			mat.emission_enabled = true
			mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
			if braking:
				mat.albedo_color = Color(1.0, 0.88, 0.86, 1.0)
				mat.emission = Color(1.0, 0.22, 0.14, 1.0)
				mat.emission_energy_multiplier = 3.0
			else:
				mat.albedo_color = Color(0.62, 0.20, 0.18, 0.55)
				mat.emission = Color(0.85, 0.12, 0.08, 1.0)
				mat.emission_energy_multiplier = 0.50
		elif kind == "lens_emissive":
			mat.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
			if braking:
				mat.emission_enabled = true
				mat.emission = Color(1.0, 0.16, 0.06, 1.0)
				mat.emission_energy_multiplier = 4.0
			else:
				mat.emission_enabled = false
				mat.emission_energy_multiplier = 0.0
