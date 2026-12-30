class_name ArcadeCar
extends CharacterBody3D

# Arcade driving model based on NFS: Most Wanted 2012 Mobile / Firemonkeys.
# - RaycastCar (`0x111520`): Downforce, coast/top-speed Drag, SteeringCorrectionTorque (`0x112c60`),
#   DriftAssist road-tangent velocity alignment (`0x112fd0`), AngularVelocityDamping (`0x111ab0`),
#   BrakeDeceleration (`0x112b50`), instant Reverse + ReverseOff recovery (`0x1134e0`)
# - WheelPhysics (`0x12fe60`): 4-wheel lateral-speed FrictionCurve (`0x1301d0`, 4.5-6.0G rail grip)
#   blended with DriftTyreCoefficientCurve (`0x130600`) and slip-dependent speed retention
#   and DriftAngularFactor=0.005 yaw isolation (`0x112630`)
# - DriftController (`0xf6060..0xf6e4e`): 0.75s arming window, continuous slide hold, smooth grip regain
# - Engine (`0xe65d0`) & Nitro (`0xef600`) with driving and drift recharge
const TireSprayTrailScript := preload("res://scripts/tire_spray_trail.gd")
const TireSmokeTrailScript := preload("res://scripts/tire_smoke_trail.gd")
const CarWreck := preload("res://scripts/car_wreck.gd")
const CarDamage := preload("res://scripts/car_damage.gd")
const CollisionSparks := preload("res://scripts/collision_sparks.gd")
# Local arcade rule using MinimumCrashSpeed as a direct hit threshold.
# Both solvers provide closing speed along the contact normal in SI units.
const WRECK_IMPACT_KMH := 165.0
const WRECK_PROTECTION_SEC := 1.5
const PLAYER_HEALTH := 1000.0
const AI_HEALTH := 100.0
const WORLD_SPEED_DIVISOR: float = 1.45
const TIRE_SUBSTEPS: int = 4
const GRAVITY: float = 28.0
const SLOPE_GRAVITY_MPS2: float = 9.5  # Authentic uphill speed loss / downhill momentum on Xiamen passes
const SLOPE_ACCEL_CLAMP: float = 1.90
const NFS17_GRAVITY: float = 10.0  # libapp.so 0x1129c0 normalizes load by mass * 10.0
const WHEEL_STOP_CAP_HZ: float = 18.0  # libapp.so 0x1303cb maxForce = |stopImp| * 18.0
const LOW_SPEED_STOP_SQ: float = 9.0  # libapp.so 0x1303f6 |v|^2 <= 9.0 (3.0 m/s)
const STOP_SPEED_EPS: float = 0.05  # Exact NFS17 PlayerCarController standstill check (libapp.so 0xa56be8)
const STATIC_SNAP_SPEED: float = 0.08  # Clean static stop clamp when coasting to rest (m/s)
const COAST_ROLL_DECEL_MPS2: float = 2.2  # Natural off-throttle rolling resistance + engine braking (m/s^2)
const LOW_SPEED_SETTLE_MPS: float = 2.5  # Low-speed creep settle zone off-throttle (m/s)
const LOW_SPEED_SETTLE_DECEL: float = 3.2  # Extra static friction ramp approaching 0 m/s off-throttle (m/s^2)
const MANUAL_BRAKE_TO_REVERSE_HOLD_SEC: float = 0.38  # Hold dead still at 0 m/s before shifting forward -> R
const MANUAL_REVERSE_TO_FORWARD_HOLD_SEC: float = 0.30  # Hold dead still at 0 m/s before shifting R -> forward
const MANUAL_STANDSTILL_REVERSE_DELAY_SEC: float = 0.04  # Snappy R entry when pressing brake from full stop
const DRIFT_NITRO_SLIP_MIN_DEG: float = 7.0
const DRIFT_NITRO_SLIP_MAX_DEG: float = 72.0
const DRIFT_NITRO_MIN_LONG_SI: float = 8.0
const NITRO_MIN_AMOUNT := 0.005
const DRIVE_NITRO_RATE: float = 0.022  # Full rate at 24 m/s, about 45 s per tank.
const AI_DRIVE_NITRO_RATE: float = 0.038  # Frequent short bursts even on tracks with little drift.
const DRIFT_NITRO_RATE: float = 0.20
# Player drift tuning. All angles are relative to travel, never a target heading.
const DRIFT_ROLL_ENTRY_MPS := 3.0
const DRIFT_ROLL_EXIT_MPS := 2.0
const DRIFT_STRONG_STEER := 0.45
const DRIFT_FULL_SCRUB_DEG := 40.0
const DRIFT_EXTRA_SLIDE_DEG := 18.0
const DRIFT_RECOVERY_YAW_RAD_S := 3.0
const STEER_RETURN_RATE := 7.5

# Surface physics (road surfaces = 100% NFS17 rail grip; off-road surfaces add realistic drag & mild grip drop)
const SURFACE_PARAMS: Dictionary = {
	"track_asphalt": {"extra_drag": 0.00, "roll_decel": 0.00, "grip": 1.00, "nitro": 1.00},
	"bridge_concrete": {"extra_drag": 0.00, "roll_decel": 0.00, "grip": 0.99, "nitro": 1.00},
	"runway_concrete": {"extra_drag": 0.00, "roll_decel": 0.00, "grip": 1.02, "nitro": 1.00},
	"city_asphalt": {"extra_drag": 0.00, "roll_decel": 0.00, "grip": 0.98, "nitro": 1.00},
	"curb": {"extra_drag": 0.05, "roll_decel": 0.15, "grip": 0.95, "nitro": 0.95},
	"park_grass": {"extra_drag": 0.95, "roll_decel": 1.20, "grip": 0.80, "nitro": 0.35},
	"coastal_grass": {"extra_drag": 1.20, "roll_decel": 1.45, "grip": 0.78, "nitro": 0.30},
	"hill_grass": {"extra_drag": 1.50, "roll_decel": 1.85, "grip": 0.72, "nitro": 0.25},
	"hill_rock": {"extra_drag": 1.50, "roll_decel": 1.85, "grip": 0.72, "nitro": 0.25},
	"sand": {"extra_drag": 2.40, "roll_decel": 2.60, "grip": 0.62, "nitro": 0.15},
	"shallow_water": {"extra_drag": 3.80, "roll_decel": 3.80, "grip": 0.54, "nitro": 0.00},
}

signal impact_occurred(intensity: float)
signal wreck_state_changed
signal shifted_gear(new_gear: int)
signal backfire_popped(strength: float)

@export var car_id: String = "FERRARI_488_CHALLENGE_EVO"
@export var is_player: bool = true

var use_external_input: bool = false
var controls_locked: bool = false
var auto_accelerate: bool = false
var analog_steer_direct: bool = false
var finish_auto_braking: bool = false
var finish_brake_scale: float = 1.0

var current_speed_mps: float = 0.0  # World Godot m/s
var displayed_kmh: float = 0.0  # True SI speed * 3.6
var current_gear: int = 1  # 1..N forward, -1 reverse
var current_rpm: float = 900.0
var redline_rpm: float = 7800.0
var rpm_ratio: float = 0.0
var is_shifting: bool = false
var nitro_amount: float = 0.0
var is_boosting: bool = false
var boost_gain_kmh := 0
var _boost_start_kmh := 0.0
var _nitro_requires_release := false
var is_drifting: bool = false
var is_braking: bool = false
var current_surface_type: String = "track_asphalt"
var current_throttle: float = 0.0
var last_steer_rad: float = 0.0
var drift_factor: float = 0.0  # 0.0 = rail grip, 1.0 = full NFS17 drift

# Car specs loaded from res://resources/nfs17_handling.json
var _mass_kg: float = 1500.0
var _yaw_inertia: float = 3030.0
var _wheel_base: float = 2.68
var _cg_to_front: float = 1.25
var _cg_to_rear: float = 1.43
var _wheel_radius: float = 0.33
var _max_steer_angle_deg: float = 30.0
var _brake_decel_kph_s: float = 125.0
var _chassis_roll_damping: float = 0.90
var _ang_vel_damping: float = 0.92
var _downforce_coeff: float = 0.85
var _drag_coeff: float = 2.0
var _max_steer_corr_torque: float = 30000.0
var _car_drift_steer_tq_scale: float = 1.0
var _car_drift_grip_scale: float = 1.0
var _car_drift_speed_loss_scale: float = 1.0
var _front_friction_scale: float = 2.30
var _rear_friction_scale: float = 2.30
var _front_friction_curve: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(5.3, 2.01), Vector2(13.0, 2.0), Vector2(45.0, 2.0)
]
var _rear_friction_curve: Array[Vector2] = [
	Vector2(0.0, 2.0), Vector2(6.5, 2.33), Vector2(13.0, 2.36), Vector2(16.0, 2.40), Vector2(30.0, 2.71), Vector2(45.0, 2.76)
]
var _gear_top_speeds_kph: Array[float] = [120.0, 160.0, 200.0, 240.0, 280.0, 320.0]
var _accel_curve_t_kph: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(2.60, 100.0), Vector2(5.15, 160.0),
	Vector2(8.15, 200.0), Vector2(13.80, 232.0), Vector2(21.50, 252.0), Vector2(32.0, 268.0)
]
var _smooth_accel_v_a: Array[Vector2] = []  # Precomputed (speed_kph, accel_kph_s) smooth decay knots
var _top_speed_kph: float = 268.0
var _idle_rpm: float = 900.0

# Global NFS17 tweaks loaded from res://resources/nfs17_handling.json
var _tw_steer_corr_curve: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(0.2, 0.0), Vector2(0.5, 0.75), Vector2(0.625, 1.0), Vector2(1.0, 1.0)
]
var _tw_drift_steer_corr_curve: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(0.4, 0.8), Vector2(0.5, 1.0), Vector2(1.0, 1.0)
]
var _tw_drift_tyre_curve: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(0.2, 0.1), Vector2(0.5, 0.6), Vector2(0.75, 0.85), Vector2(1.0, 1.0)
]
var _tw_ptr_low_curve: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(0.021, 0.0), Vector2(0.27, 0.052), Vector2(0.5, 0.2), Vector2(0.74, 0.4), Vector2(1.0, 1.0)
]
var _tw_ptr_high_curve: Array[Vector2] = [
	Vector2(0.0, 0.0), Vector2(0.021, 0.0), Vector2(0.3, 0.04), Vector2(0.5, 0.12), Vector2(0.9, 0.4), Vector2(1.0, 0.45)
]
var _tw_ptr_drift_damping: float = 0.80
var _tw_ptr_rise_rate: float = 2.0
var _tw_ptr_opp_rise_rate: float = 4.48
var _tw_ptr_fall_rate: float = 1.0
var _tw_drift_tyre_max_slip_deg: float = 70.0
var _tw_drift_grip_scale: float = 5.95
var _tw_drift_speed_loss_scale: float = 0.10
var _tw_drift_min_loss_angle: float = 14.0
var _tw_drift_max_loss_angle: float = 30.0
var _tw_drift_ang_damping: float = 0.95
var _tw_drift_ang_factor: float = 0.005
var _tw_drift_min_slide_angle: float = 20.0
var _tw_drift_max_slide_angle: float = 30.0
var _tw_drift_min_tq_scale: float = 1.05
var _tw_drift_max_tq_scale: float = 0.0
var _tw_drift_assist_scale: float = 0.60
var _tw_drift_assist_max_imp: float = 655.0
var _tw_drift_steer_window: float = 0.75
var _tw_drift_continue_time: float = 1.0
var _tw_drift_stop_angle: float = 5.0
var _tw_drift_min_speed: float = 10.0
var _tw_drift_max_air_time: float = 2.0
var _tw_drift_cancel_col: float = 15.0
var _tw_regain_grip_rate: float = 0.90
var _tw_wheel_load_filter: float = 0.91
var _tw_reverse_top_kph: float = -100.0
var _tw_reverse_time: float = 0.01
var _tw_reverse_off_accel_scale: float = 2.5
var _tw_nitro_capacity_sec: float = 4.0
var _tw_nitro_accel_scale: float = 1.90
var _tw_nitro_speed_scale: float = 1.15
var _tw_nitro_ai_accel_scale: float = 1.95
var _tw_nitro_ai_speed_scale: float = 1.17

# AI-only rubberband / difficulty pacing multipliers (strictly 1.0 for player)
var ai_accel_scale: float = 1.0
var ai_top_speed_scale: float = 1.0

# Dynamic state in local SI car frame
var _heading_rad: float = 0.0
var _v_long: float = 0.0  # Forward SI m/s (-Z local)
var _v_lat: float = 0.0  # Right SI m/s (+X local)
var _yaw_rate: float = 0.0  # CCW left positive (rad/s around +Y)
var _forward_accel_si: float = 0.0
var _steer_input: float = 0.0  # -1..+1 (left positive)
var _steering_keys: Array[Key] = []
var _keyboard_steering := false
var _digital_steer_raw: float = 0.0  # Pre-curve digital accumulator for keyboard/buttons
var _filt_load_f: float = 1.0
var _filt_load_r: float = 1.0
var _drift_dir: float = 0.0
var _shift_timer: float = 0.0
var _reverse_timer: float = 0.0
var _is_reversing: bool = false
var _brake_was_held: bool = false
var _throttle_was_held: bool = false
var _brake_stop_lock: bool = false
var _forward_stop_lock: bool = false
var _forward_hold_timer: float = 0.0
var flight := preload("res://scripts/car_flight.gd").new()
var _air_time: float = 0.0

# NFS17 DriftController (`0xf6060..0xf6e4e`) state
var _drift_btn_prev: bool = false
var _drift_active: bool = false
var _drift_steer_window_timer: float = 0.0
var _drift_min_hold_timer: float = 0.0
var _drift_continue_timer: float = 0.0
var _drift_fade_t: float = 0.0
var _drift_fade_dur: float = 0.0
var _drift_fade_start: float = 0.0
var _drift_collision_cancel: bool = false

# Road tangent provider for NFS17 DriftAssist (`0x112fd0`)
var _track_builder: HuandaoTrackBuilder = null
var _track_hint_idx: int = -1

# Visual & surface state
# Sprung body relative to the grounded collider: pitch (rad), heave (m), roll (rad).
var _body_pose := Vector3.ZERO
var _body_rate := Vector3.ZERO
var _pit_pose := Vector3.ZERO
var _ground_pitch_rad: float = 0.0
var _wheel_ray := PhysicsRayQueryParameters3D.new()
var _smooth_accel_si: float = 0.0
var _tw_chassis_pitch_damping: float = 0.70
var _impact_cooldown := 0.0
var impact_pulse := 0.0
var wreck: CarWreck
var _damage: CarDamage
var sparks: CollisionSparks
var wreck_protection := 0.0
var health_ratio := 1.0
var _safe_pose := Transform3D.IDENTITY
var _last_ground_pose := Transform3D.IDENTITY
var launch_pulse := 0.0
var on_start_grid := false
var start_countdown_sec: float = -1.0
var grid_rev_limiter: float = 0.0
var launch_wheelspin: float = 0.0
var launch_charge: float = 0.0
var launch_quality: float = 0.0
var launch_boost_triggered: bool = false
var backfire_flash: float = 0.0
var _grid_slot_idx: int = 0
var _grid_phase_seed: float = 0.0
var _grid_time: float = 0.0
var _grid_prev_throttle: float = 0.0
var _grid_lunge_z: float = 0.0
var _grid_lunge_vel: float = 0.0
var _grid_pre_spin: float = 0.0
var _grid_backfire_cd: float = 0.0
var _launch_boost_timer: float = 0.0
var _launch_boost_dur: float = 0.0
var _launch_spin_timer: float = 0.0
var _launch_spin_dur: float = 0.0
var _launch_spin_peak: float = 0.0
var _launch_smoke_allowed: bool = true
var _smoke_trail: TireSmokeTrail = null
var _smoke_material: ShaderMaterial = null
var _smoke_sun_dir: Vector3 = Vector3(0.45, 0.72, 0.52)
var _smoke_sun_col: Color = Color(1.0, 0.95, 0.86)
var _smoke_amb_col: Color = Color(0.62, 0.68, 0.76)
var _smoke_shadow_col: Color = Color(0.24, 0.27, 0.32)
var _surf_extra_drag: float = 0.0
var _surf_roll_decel: float = 0.0
var _surf_grip_mult: float = 1.0
var _surf_nitro_mult: float = 1.0
var _surf_query_tick: int = 0
var _wall_scraping_prev: bool = false
var _wall_contact_timer: float = 0.0
var _wall_impact_cooldown: float = 0.0
var _wall_last_n: Vector3 = Vector3.ZERO
var _wall_last_tan: Vector3 = Vector3.ZERO

var _ext_throttle: float = 0.0
var _ext_brake: float = 0.0
var _ext_steer: float = 0.0
var _ext_drift: bool = false
var _ext_nitro: bool = false

var _visual_pivot: Node3D
var _car_visual: Node3D
var _car_half_len: float = 2.25
var _car_half_width: float = 0.98
var _car_obb_half_len: float = 2.25
var _car_obb_half_width: float = 0.98

var _light_controller: CarLightController = null
var _brake_active_state: bool = false
var _reverse_active_state: bool = false
var _lights_state_initialized: bool = false
var _wheel_rigs: Array[Dictionary] = []
# Tail view measurements in VisualPivot space. Use the midpoint of each
# exhaust pair, or the lower diffuser edge on the side-exit E46.
const JET_OUTLETS := {
	"FERRARI_488_CHALLENGE_EVO": Vector3(0.35, 0.402, 2.23),
	"AMG_GT_BLACK_SERIES": Vector3(0.674, 0.264, 2.20),
	"BMWM3GTRE46": Vector3(0.51, 0.175, 2.25),
	"BMWM3GTR": Vector3(0.28, 0.293, 2.27),
	"911GT2": Vector3(0.45, 0.25, 2.16),
	"911TURBO": Vector3(0.45, 0.25, 2.16),
	"997S": Vector3(0.44, 0.215, 2.17),
}
var _nitro_flames: Array[MeshInstance3D] = []
static var _jet_noise: ImageTexture
var _jet_material: ShaderMaterial
var _jet_phase := 0.0
var boost_power := 0.0
var boost_kick := 0.0
var _headlights: Array[SpotLight3D] = []
var _night_fx_root: Node3D
var _night_front_flare_mat: ShaderMaterial
var _is_night_mode: bool = false
var _ambient_lights_factor: float = 0.0
var _tunnel_light_factor: float = 0.0
var _in_tunnel: bool = false
var _lights_factor: float = 0.0
var _last_synced_lf: float = -1.0
var _rain_wetness: float = 0.0
var _spray_allowed: bool = true
var _spray_trail: TireSprayTrail = null
var _spray_material: ShaderMaterial = null
var _spray_color: Color = Color(0.68, 0.72, 0.78)
var _rear_spray_local_l: Vector3 = Vector3(-0.74, 0.03, 1.45)
var _rear_spray_local_r: Vector3 = Vector3(0.74, 0.03, 1.45)
var _in_tunnel_spray_dry: bool = false
var _skid_marks: SkidMarkTrail
var _accent_color: Color = Color(0.96, 0.45, 0.14, 1.0)


func _ready() -> void:
	motion_mode = CharacterBody3D.MOTION_MODE_GROUNDED
	# Layer 2 = vehicles; Mask 1 = static road/curb/guardrail/terrain only.
	# Car-to-car contacts are resolved synchronously in CarCollisionSolver (priority 5)
	# so vehicle execution order and CharacterBody3D platform-carry can never cause jitter.
	collision_layer = 2
	collision_mask = 1
	platform_floor_layers = 1
	platform_wall_layers = 0
	max_slides = 6
	floor_max_angle = deg_to_rad(45.0)
	floor_snap_length = 0.65
	floor_stop_on_slope = true
	wall_min_slide_angle = 0.0
	safe_margin = 0.012
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	_wheel_ray.collision_mask = 1
	_wheel_ray.exclude = [get_rid()]
	# Touch buttons synthesize the same actions. Cache the physical bindings once.
	for action in [&"drive_left", &"drive_right"]:
		for event in InputMap.action_get_events(action):
			if event is InputEventKey:
				_steering_keys.append(event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode)
	_setup_car()


func setup(new_car_id: String, player_controlled: bool) -> void:
	car_id = new_car_id
	is_player = player_controlled
	if is_inside_tree():
		_setup_car()


func set_track_builder(tb: HuandaoTrackBuilder) -> void:
	if _track_builder != null:
		_track_builder.light_cars.erase(self)
	_track_builder = tb
	_track_hint_idx = -1
	if tb != null:
		if is_player:
			tb.light_cars.push_front(self)
		else:
			tb.light_cars.append(self)


func road_light_origin(p: Vector3) -> Vector4:
	return Vector4(p.x, p.y, p.z, _car_half_len)


func road_light_axis(forward: Vector3) -> Vector4:
	if wreck != null:
		return Vector4.ZERO
	var dir := Vector2(forward.x, forward.z).normalized()
	return Vector4(dir.x, dir.y, 1.0 if is_player else 0.56, float(_brake_active_state))


func get_accent_color() -> Color:
	return _accent_color


func get_heading_rad() -> float:
	return _heading_rad


func get_steer_visual() -> float:
	return _steer_input


func get_drift_dir() -> float:
	return _drift_dir


func get_drift_factor() -> float:
	return drift_factor


func get_yaw_rate() -> float:
	return _yaw_rate


func get_forward_accel_si() -> float:
	return _forward_accel_si


func get_track_builder() -> HuandaoTrackBuilder:
	return _track_builder


func get_track_hint_idx() -> int:
	return _track_hint_idx


## Smooth world-space camera anchor aligned with the sprung road contact point.
func get_camera_anchor() -> Vector3:
	return global_position + Vector3(0.0, _body_pose.y * 0.5, 0.0)


## Smooth road slope pitch under the car (+ uphill, - downhill) without accel/brake dive.
func get_road_pitch_rad() -> float:
	return _ground_pitch_rad


func get_max_speed_kmh() -> float:
	return _top_speed_kph


func get_local_velocity_si() -> Vector2:
	return Vector2(_v_lat, _v_long)


func get_world_velocity_dir() -> Vector3:
	var spd := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	if spd < 0.5:
		return get_forward_dir()
	var fwd := get_forward_dir()
	var right := get_right_dir()
	return (fwd * _v_long + right * _v_lat).normalized()


## Chassis slip angle in degrees (+ = left drift / sliding right, - = right drift / sliding left).
func get_slip_angle_deg() -> float:
	if sqrt(_v_long * _v_long + _v_lat * _v_lat) < 0.5 or _v_long < 2.0:
		return 0.0
	return rad_to_deg(atan2(_v_lat, _v_long))


func get_gear_label() -> String:
	if current_gear < 0:
		return "R"
	return str(maxi(current_gear, 1))


## Full-lock front-wheel angle from NFS17 car config (25..40 deg).
func get_steering_reference_deg() -> float:
	return _max_steer_angle_deg


func set_controls(throttle: float, brake: float, steer: float, drift: bool, nitro: bool) -> void:
	_ext_throttle = clampf(throttle, 0.0, 1.0)
	_ext_brake = clampf(brake, 0.0, 1.0)
	_ext_steer = clampf(steer, -1.0, 1.0)
	_ext_drift = drift
	_ext_nitro = nitro


func set_finish_auto_brake(enabled: bool, brake_scale: float = 1.0) -> void:
	if enabled and wreck != null:
		recover_from_wreck()
	finish_auto_braking = enabled
	finish_brake_scale = clampf(brake_scale, 0.5, 4.0) if enabled else 1.0
	if enabled:
		is_boosting = false
		_is_reversing = false
		_reverse_timer = 0.0
		_brake_stop_lock = false
		_forward_stop_lock = false
		_forward_hold_timer = 0.0
		if _drift_active:
			_begin_drift_fade_out(true)


func is_finish_stopped() -> bool:
	return sqrt(_v_long * _v_long + _v_lat * _v_lat) <= 0.25


func set_ai_pace_scales(accel_scale: float, speed_scale: float) -> void:
	if is_player:
		return
	ai_accel_scale = clampf(accel_scale, 0.65, 1.30)
	ai_top_speed_scale = clampf(speed_scale, 0.78, 1.16)


func add_ai_nitro(amount: float) -> void:
	if is_player or controls_locked:
		return
	nitro_amount = clampf(nitro_amount + amount, 0.0, 1.0)


func configure_start_grid(active: bool, slot_index: int = 0) -> void:
	on_start_grid = active
	_grid_slot_idx = maxi(slot_index, 0)
	_grid_phase_seed = fposmod(float(_grid_slot_idx) * 0.371 + 0.13, 1.0)
	_grid_time = 0.0
	_grid_prev_throttle = 0.0
	_grid_lunge_z = 0.0
	_grid_lunge_vel = 0.0
	_grid_pre_spin = 0.0
	_grid_backfire_cd = 0.0
	grid_rev_limiter = 0.0
	launch_wheelspin = 0.0
	launch_charge = 0.0
	launch_quality = 0.0
	launch_boost_triggered = false
	backfire_flash = 0.0
	_launch_boost_timer = 0.0
	_launch_boost_dur = 0.0
	_launch_spin_timer = 0.0
	_launch_spin_dur = 0.0
	_launch_spin_peak = 0.0
	if active:
		start_countdown_sec = 3.28
	else:
		start_countdown_sec = -1.0


func trigger_grid_launch() -> void:
	var charge := clampf(launch_charge, 0.0, 1.0)
	on_start_grid = false
	controls_locked = false
	start_countdown_sec = 0.0
	grid_rev_limiter = 0.0
	_grid_pre_spin = 0.0
	launch_quality = charge
	launch_boost_triggered = charge >= 0.72

	var engaged := (not is_player) or auto_accelerate or (Input.get_action_strength("drive_accel") > 0.08)
	if engaged:
		_launch_boost_dur = lerpf(0.30, 0.92, charge)
		_launch_boost_timer = _launch_boost_dur
		_launch_spin_dur = lerpf(0.42, 0.96, charge)
		_launch_spin_timer = _launch_spin_dur
		_launch_spin_peak = lerpf(0.38, 1.0, charge)
		launch_wheelspin = _launch_spin_peak
		launch_pulse = maxf(launch_pulse, lerpf(0.75, 1.38, charge))
		_body_rate.x += lerpf(0.62, 1.26, charge)
		_body_rate.y -= lerpf(0.06, 0.14, charge)
		_body_rate.z -= lerpf(0.24, 0.48, charge)
		_grid_lunge_vel += lerpf(0.32, 0.68, charge)
		if charge >= 0.35:
			backfire_flash = maxf(backfire_flash, lerpf(0.55, 1.0, charge))
			if is_player:
				backfire_popped.emit(clampf(charge, 0.45, 1.0))
	else:
		# Manual-gas player hasn't pressed throttle yet: hold a short grace window so pressing W right after GO still kicks cleanly.
		_launch_boost_dur = 0.35
		_launch_boost_timer = 0.0
		_launch_spin_dur = 0.45
		_launch_spin_timer = 0.0
		_launch_spin_peak = lerpf(0.30, 0.60, charge)
		launch_wheelspin = 0.0


func set_launch_smoke_enabled(enabled: bool) -> void:
	_launch_smoke_allowed = enabled
	if not enabled and _smoke_trail != null:
		_smoke_trail.clear_smoke()


func reset_to_transform(xf: Transform3D) -> void:
	flight.reset()
	var was_wrecked := wreck != null
	if was_wrecked:
		wreck.restore_clock()
		wreck.queue_free()
		wreck = null
	wreck_protection = 0.0
	health_ratio = 1.0
	if _damage:
		_damage.repair()
	if sparks:
		sparks.clear()
	_safe_pose = xf
	_last_ground_pose = xf
	global_transform = xf
	_heading_rad = xf.basis.get_euler().y
	_v_long = 0.0
	_v_lat = 0.0
	_yaw_rate = 0.0
	_forward_accel_si = 0.0
	_steer_input = 0.0
	_digital_steer_raw = 0.0
	_keyboard_steering = false
	_filt_load_f = 1.0
	_filt_load_r = 1.0
	_drift_dir = 0.0
	drift_factor = 0.0
	_drift_btn_prev = false
	_drift_active = false
	_drift_steer_window_timer = 0.0
	_drift_min_hold_timer = 0.0
	_drift_continue_timer = 0.0
	_drift_fade_t = 0.0
	_drift_fade_dur = 0.0
	_drift_fade_start = 0.0
	_drift_collision_cancel = false
	finish_auto_braking = false
	finish_brake_scale = 1.0
	_shift_timer = 0.0
	_reverse_timer = 0.0
	_is_reversing = false
	_brake_was_held = false
	_throttle_was_held = false
	_brake_stop_lock = false
	_forward_stop_lock = false
	_forward_hold_timer = 0.0
	_air_time = 0.0
	_track_hint_idx = -1
	current_gear = 1
	current_rpm = _idle_rpm
	rpm_ratio = 0.0
	is_shifting = false
	current_speed_mps = 0.0
	displayed_kmh = 0.0
	boost_gain_kmh = 0
	_nitro_requires_release = false
	current_throttle = 0.0
	last_steer_rad = 0.0
	current_surface_type = "track_asphalt"
	_surf_extra_drag = 0.0
	_surf_roll_decel = 0.0
	_surf_grip_mult = 1.0
	_surf_nitro_mult = 1.0
	_wall_scraping_prev = false
	_wall_contact_timer = 0.0
	_wall_impact_cooldown = 0.0
	_wall_last_n = Vector3.ZERO
	_wall_last_tan = Vector3.ZERO
	velocity = Vector3.ZERO
	_body_pose = Vector3.ZERO
	_body_rate = Vector3.ZERO
	_pit_pose = Vector3.ZERO
	var xf_fwd := -xf.basis.z
	var xf_horiz := sqrt(xf_fwd.x * xf_fwd.x + xf_fwd.z * xf_fwd.z)
	_ground_pitch_rad = clampf(atan2(xf_fwd.y, maxf(xf_horiz, 0.01)), -0.35, 0.35)
	_smooth_accel_si = 0.0
	_impact_cooldown = 0.0
	impact_pulse = 0.0
	launch_pulse = 0.0
	grid_rev_limiter = 0.0
	launch_wheelspin = 0.0
	launch_charge = 0.0
	launch_quality = 0.0
	launch_boost_triggered = false
	backfire_flash = 0.0
	_grid_time = 0.0
	_grid_prev_throttle = 0.0
	_grid_lunge_z = 0.0
	_grid_lunge_vel = 0.0
	_grid_pre_spin = 0.0
	_grid_backfire_cd = 0.0
	_launch_boost_timer = 0.0
	_launch_boost_dur = 0.0
	_launch_spin_timer = 0.0
	_launch_spin_dur = 0.0
	_launch_spin_peak = 0.0
	boost_power = 0.0
	boost_kick = 0.0
	for flame in _nitro_flames:
		flame.visible = false
	is_boosting = false
	is_drifting = false
	is_braking = false
	if _visual_pivot != null:
		_visual_pivot.transform = Transform3D.IDENTITY
	for wr in _wheel_rigs:
		wr["road_y"] = 0.0
		wr["pit_contact"] = Vector3.INF
		wr["pit_dip"] = 0.0
		wr["smooth_travel"] = 0.0
		(wr["steer_pivot"] as Node3D).position = wr["hub"]
		(wr["steer_pivot"] as Node3D).rotation = Vector3.ZERO
		(wr["spin_pivot"] as Node3D).rotation = Vector3.ZERO
	if _skid_marks != null:
		_skid_marks.clear_marks()
	if _spray_trail != null:
		_spray_trail.clear_spray()
	if _smoke_trail != null:
		_smoke_trail.clear_smoke()
	_in_tunnel = _track_builder != null and _track_builder.is_position_in_tunnel(global_position, _track_hint_idx)
	_tunnel_light_factor = 1.0 if _in_tunnel else 0.0
	_in_tunnel_spray_dry = _in_tunnel and _rain_wetness > 0.05
	_sync_car_lights(maxf(_ambient_lights_factor, _tunnel_light_factor), false, false, true)
	reset_physics_interpolation()
	if was_wrecked:
		wreck_state_changed.emit()


func get_forward_dir() -> Vector3:
	return Vector3(-sin(_heading_rad), 0.0, -cos(_heading_rad))


func get_right_dir() -> Vector3:
	return Vector3(cos(_heading_rad), 0.0, -sin(_heading_rad))


func _setup_car() -> void:
	for child in get_children():
		child.queue_free()
	_light_controller = null
	_brake_active_state = false
	_reverse_active_state = false
	_lights_state_initialized = false
	_wheel_rigs.clear()
	_nitro_flames.clear()
	_headlights.clear()
	_night_fx_root = null
	_night_front_flare_mat = null
	_spray_trail = null
	_spray_material = null
	_smoke_trail = null
	_smoke_material = null
	_in_tunnel = false
	_tunnel_light_factor = 0.0
	_in_tunnel_spray_dry = false
	_is_night_mode = GameState.is_night_mode()
	_ambient_lights_factor = 1.0 if _is_night_mode else 0.0
	_lights_factor = _ambient_lights_factor
	_last_synced_lf = -1.0

	var meta := GameState.get_car_by_id(car_id)
	_accent_color = meta.get("accent", Color(0.96, 0.45, 0.14, 1.0)) as Color
	_load_nfs17_spec(car_id)

	_visual_pivot = Node3D.new()
	_visual_pivot.name = "VisualPivot"
	add_child(_visual_pivot)

	_car_visual = GameState.instantiate_car_visual(car_id)
	_visual_pivot.add_child(_car_visual)
	_rig_car_wheels(_car_visual)

	var bsize: Vector3 = _car_visual.get_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	_car_half_width = maxf(bsize.x * 0.46, 0.82)
	_car_half_len = maxf(bsize.z * 0.46, 1.95)
	# Visual-matched horizontal OBB extents for synchronous car-to-car contact (eliminates
	# side/bumper interpenetration & Z-fighting while letting mirrors graze cleanly).
	_car_obb_half_width = maxf(bsize.x * 0.475, 0.86)
	_car_obb_half_len = maxf(bsize.z * 0.485, 2.02)

	# Compound anti-jitter hull for GodotPhysics3D:
	# - Single central SphereShape3D rides the road cleanly right under CG (eliminates
	#   unpitched front/rear overhang elevation bias on slopes).
	# - Raised beveled octagonal ConvexPolygonShape3D (y = 0.46..1.18m) clears all Xiamen
	#   grades up to 11.7 deg while chamfered front/rear corners glide across 5m segmented
	#   trimesh guardrail seams without snagging.
	var col_hw := _car_obb_half_width * 0.98
	var col_hl := _car_obb_half_len * 0.98
	var ground_r := 0.36
	var box_bottom := 0.46
	var upper_h := 0.72
	var upper_col := CollisionShape3D.new()
	upper_col.name = "BodyBoxCollider"
	upper_col.shape = _build_beveled_body_shape(col_hw, col_hl, upper_h)
	upper_col.position = Vector3(0.0, box_bottom + upper_h * 0.5, 0.0)
	add_child(upper_col)

	var road_skid := CollisionShape3D.new()
	road_skid.name = "CenterRoadSkid"
	var road_sphere := SphereShape3D.new()
	road_sphere.radius = ground_r
	road_skid.shape = road_sphere
	road_skid.position = Vector3(0.0, ground_r, 0.0)
	add_child(road_skid)

	_add_lights_and_fx(bsize)
	_damage = CarDamage.new()
	add_child(_damage)
	_damage.setup(_car_visual, bsize)
	sparks = CollisionSparks.new(is_player)
	add_child(sparks)
	_skid_marks = SkidMarkTrail.new()
	_skid_marks.name = "SkidMarks"
	add_child(_skid_marks)
	_heading_rad = rotation.y


static func _build_beveled_body_shape(half_w: float, half_l: float, height: float) -> ConvexPolygonShape3D:
	var cx := minf(half_w * 0.28, 0.28)
	var cz := minf(half_l * 0.16, 0.36)
	var hy := height * 0.5
	var ring: Array[Vector2] = [
		Vector2(-half_w + cx, -half_l),
		Vector2(half_w - cx, -half_l),
		Vector2(half_w, -half_l + cz),
		Vector2(half_w, half_l - cz),
		Vector2(half_w - cx, half_l),
		Vector2(-half_w + cx, half_l),
		Vector2(-half_w, half_l - cz),
		Vector2(-half_w, -half_l + cz),
	]
	var pts := PackedVector3Array()
	pts.resize(16)
	for i in range(8):
		var p := ring[i]
		pts[i] = Vector3(p.x, -hy, p.y)
		pts[i + 8] = Vector3(p.x, hy, p.y)
	var shape := ConvexPolygonShape3D.new()
	shape.points = pts
	return shape


static func _parse_curve_vec2(raw: Variant, fallback: Array[Vector2]) -> Array[Vector2]:
	if not (raw is Array):
		return fallback
	var arr := raw as Array
	if arr.size() < 2:
		return fallback
	var out: Array[Vector2] = []
	for item in arr:
		if item is Array and (item as Array).size() >= 2:
			var pair := item as Array
			out.append(Vector2(float(pair[0]), float(pair[1])))
	return out if out.size() >= 2 else fallback


static func _eval_piecewise(pts: Array[Vector2], x: float) -> float:
	var n := pts.size()
	if n == 0:
		return 0.0
	if x <= pts[0].x:
		return pts[0].y
	if x >= pts[n - 1].x:
		return pts[n - 1].y
	for i in range(n - 1):
		var p0 := pts[i]
		var p1 := pts[i + 1]
		if x <= p1.x:
			var span := maxf(p1.x - p0.x, 0.00001)
			return lerpf(p0.y, p1.y, (x - p0.x) / span)
	return pts[n - 1].y


func _load_nfs17_spec(id: String) -> void:
	var tw := GameState.get_nfs17_tweaks()
	if not tw.is_empty():
		_tw_steer_corr_curve = _parse_curve_vec2(tw.get("steering_correction_torque_scale"), _tw_steer_corr_curve)
		_tw_drift_steer_corr_curve = _parse_curve_vec2(tw.get("drift_steering_correction_torque_scale"), _tw_drift_steer_corr_curve)
		_tw_drift_tyre_curve = _parse_curve_vec2(tw.get("drift_tyre_coefficient_curve"), _tw_drift_tyre_curve)
		_tw_ptr_low_curve = _parse_curve_vec2(tw.get("pointer_low_speed_steering_map"), _tw_ptr_low_curve)
		_tw_ptr_high_curve = _parse_curve_vec2(tw.get("pointer_high_speed_steering_map"), _tw_ptr_high_curve)
		_tw_ptr_drift_damping = clampf(float(tw.get("pointer_drift_damping", 0.80)), 0.25, 1.0)
		_tw_ptr_rise_rate = maxf(float(tw.get("pointer_rise_rate", 2.0)), 0.5)
		_tw_ptr_opp_rise_rate = maxf(float(tw.get("pointer_opposite_rise_rate", 4.48)), 1.0)
		_tw_ptr_fall_rate = maxf(float(tw.get("pointer_fall_rate", 1.0)), 0.5)
		_tw_drift_tyre_max_slip_deg = float(tw.get("drift_tyre_max_slip_angle_deg", 70.0))
		_tw_drift_grip_scale = float(tw.get("drift_grip_scale", 5.95))
		_tw_drift_speed_loss_scale = float(tw.get("drift_speed_loss_scale", 0.10))
		_tw_drift_min_loss_angle = float(tw.get("drift_min_speed_loss_angle_deg", 14.0))
		_tw_drift_max_loss_angle = float(tw.get("drift_max_speed_loss_angle_deg", 30.0))
		_tw_drift_ang_damping = float(tw.get("drift_angular_velocity_damping", 0.95))
		_tw_drift_ang_factor = float(tw.get("drift_angular_factor", 0.005))
		_tw_drift_min_slide_angle = float(tw.get("drift_min_sliding_angle_deg", 20.0))
		_tw_drift_max_slide_angle = float(tw.get("drift_max_sliding_angle_deg", 30.0))
		_tw_drift_min_tq_scale = float(tw.get("drift_min_steering_torque_scale", 1.05))
		_tw_drift_max_tq_scale = float(tw.get("drift_max_steering_torque_scale", 0.0))
		_tw_drift_assist_scale = float(tw.get("drift_assist_scale", 0.60))
		_tw_drift_assist_max_imp = float(tw.get("drift_assist_max_impulse", 655.0))
		_tw_drift_steer_window = float(tw.get("drift_steering_window_length", 0.75))
		_tw_drift_continue_time = float(tw.get("drift_continue_time", 1.0))
		_tw_drift_stop_angle = float(tw.get("drift_stop_angle_deg", 5.0))
		_tw_drift_min_speed = float(tw.get("drift_min_speed_mps", 10.0))
		_tw_drift_max_air_time = float(tw.get("drift_max_airborne_time", 2.0))
		_tw_drift_cancel_col = float(tw.get("drift_cancel_collision_force", 15.0))
		_tw_regain_grip_rate = maxf(float(tw.get("car_regain_grip_rate", 0.90)), 0.25)
		_tw_wheel_load_filter = clampf(float(tw.get("car_wheel_load_scale_filter_speed", 0.91)), 0.1, 0.999)
		_tw_chassis_pitch_damping = clampf(float(tw.get("chassis_pitch_damping", 0.70)), 0.2, 0.95)
		_tw_reverse_top_kph = float(tw.get("reverse_top_speed_kph", -100.0))
		_tw_reverse_time = float(tw.get("reverse_time", 0.01))
		_tw_reverse_off_accel_scale = float(tw.get("reverse_off_accel_scale", 2.5))
		_tw_nitro_capacity_sec = float(tw.get("nitro_capacity_sec", 4.0))
		var n_amin := float(tw.get("nitro_min_accel_scale", 2.50))
		var n_amax := float(tw.get("nitro_max_accel_scale", 2.70))
		var n_smin := float(tw.get("nitro_min_speed_scale", 1.15))
		var n_smax := float(tw.get("nitro_max_speed_scale", 1.17))
		_tw_nitro_accel_scale = 0.5 * (n_amin + n_amax)
		_tw_nitro_speed_scale = 0.5 * (n_smin + n_smax)
		_tw_nitro_ai_accel_scale = float(tw.get("nitro_ai_accel_scale", 2.65))
		_tw_nitro_ai_speed_scale = float(tw.get("nitro_ai_speed_scale", 1.17))

	var spec := GameState.get_nfs17_car_spec(id)
	if not spec.is_empty():
		_mass_kg = maxf(float(spec.get("mass_kg", 1500.0)), 900.0)
		_yaw_inertia = maxf(float(spec.get("yaw_inertia", 3030.0)), 1400.0)
		_wheel_base = clampf(float(spec.get("wheel_base", 2.68)), 2.1, 3.2)
		_cg_to_front = clampf(float(spec.get("cg_to_front", _wheel_base * 0.47)), 0.8, 1.9)
		_cg_to_rear = clampf(float(spec.get("cg_to_rear", _wheel_base - _cg_to_front)), 0.8, 1.9)
		_wheel_radius = maxf(float(spec.get("wheel_radius", 0.33)), 0.25)
		_max_steer_angle_deg = clampf(float(spec.get("max_steering_angle_deg", 30.0)), 20.0, 45.0)
		_brake_decel_kph_s = clampf(float(spec.get("brake_decel_kph_s", 100.0)), 60.0, 180.0)
		_chassis_roll_damping = clampf(float(spec.get("chassis_roll_damping", 0.90)), 0.5, 0.98)
		_ang_vel_damping = clampf(float(spec.get("angular_velocity_damping", 0.90)), 0.5, 0.98)
		_downforce_coeff = maxf(float(spec.get("downforce_coeff", 0.82)), 0.1)
		_drag_coeff = maxf(float(spec.get("drag_coeff", 2.0)), 0.5)
		_max_steer_corr_torque = maxf(float(spec.get("max_steering_correction_torque", 30000.0)), 10000.0)
		_car_drift_steer_tq_scale = maxf(float(spec.get("drift_steering_torque_scale", 1.0)), 0.3)
		_car_drift_grip_scale = maxf(float(spec.get("drift_grip_scale", 1.0)), 0.3)
		_car_drift_speed_loss_scale = clampf(float(spec.get("drift_speed_loss_scale", 1.0)), 0.1, 2.0)
		_front_friction_scale = maxf(float(spec.get("front_friction_scale", 2.26)), 1.2)
		_rear_friction_scale = maxf(float(spec.get("rear_friction_scale", 2.26)), 1.2)
		_front_friction_curve = _parse_curve_vec2(spec.get("front_friction_curve"), _front_friction_curve)
		_rear_friction_curve = _parse_curve_vec2(spec.get("rear_friction_curve"), _rear_friction_curve)
		_accel_curve_t_kph = _parse_curve_vec2(spec.get("accel_curve_t_kph"), _accel_curve_t_kph)

		var g_raw: Variant = spec.get("gear_top_speeds_kph", [])
		if g_raw is Array and not (g_raw as Array).is_empty():
			_gear_top_speeds_kph.clear()
			for gv in (g_raw as Array):
				_gear_top_speeds_kph.append(float(gv))
		_top_speed_kph = _gear_top_speeds_kph[_gear_top_speeds_kph.size() - 1]
		if not _accel_curve_t_kph.is_empty():
			_top_speed_kph = maxf(_top_speed_kph, _accel_curve_t_kph[_accel_curve_t_kph.size() - 1].y)

	_rebuild_smooth_accel_curve()

	# Optional redline hint from legacy handling spec so tachometer matches each engine's sound character.
	var legacy := GameState.get_handling_spec(id)
	if not legacy.is_empty():
		_idle_rpm = float(legacy.get("idle_rpm", 900.0))
		redline_rpm = float(legacy.get("redline_rpm", 7800.0))
	current_rpm = _idle_rpm
	current_gear = 1


func _add_lights_and_fx(bsize: Vector3) -> void:
	var half_w := bsize.x * 0.27
	var front_z := -bsize.z * 0.49
	var rear_z := bsize.z * 0.475

	if is_player and not (OS.has_feature("android") or OS.has_feature("ios")):
		var head_col: Color = CarLightController.get_profile(car_id).get(
			"headlight_color", Color(0.92, 0.96, 1.0, 1.0)
		) as Color
		for sx in [-1.0, 1.0]:
			var spot := SpotLight3D.new()
			spot.position = Vector3(sx * half_w, 0.68, front_z)
			spot.rotation_degrees = Vector3(-5.0, -sx * 3.0, 0.0)
			spot.light_color = head_col
			_set_headlight(spot, _lights_factor)
			_visual_pivot.add_child(spot)
			_headlights.append(spot)

	_build_night_light_fx(bsize, half_w, front_z)

	_light_controller = CarLightController.new()
	_light_controller.setup(_car_visual, car_id)
	_sync_car_lights(_lights_factor, false, false, true)

	# One tileable density map for every exhaust, including opponents.
	if _jet_noise == null:
		var flow := FastNoiseLite.new()
		flow.seed = 2012
		flow.frequency = 0.0625
		flow.fractal_octaves = 4
		var density := flow.get_seamless_image(128, 128)
		density.generate_mipmaps()
		_jet_noise = ImageTexture.create_from_image(density)
	_jet_material = ShaderMaterial.new()
	_jet_material.shader = preload("res://shaders/nitro_jet.gdshader")
	_jet_material.set_shader_parameter("flow_tex", _jet_noise)
	var jet := QuadMesh.new()
	jet.subdivide_depth = 1  # Middle row anchors the glow at the exhaust lip.
	jet.material = _jet_material
	var nozzle: Vector3 = JET_OUTLETS.get(car_id, Vector3(bsize.x * 0.17, 0.32, rear_z))
	for sx in [-1.0, 1.0]:
		var flame := MeshInstance3D.new()
		flame.mesh = jet
		flame.scale.x = sx
		flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		flame.extra_cull_margin = 2.0
		flame.position = Vector3(sx * nozzle.x, nozzle.y, nozzle.z)
		flame.visible = false
		_visual_pivot.add_child(flame)
		_nitro_flames.append(flame)

	_build_tire_spray_fx(bsize)


func _build_tire_spray_fx(bsize: Vector3) -> void:
	# Anchor spray strictly to each model's real RL / RR rear tire contact patches (inside fenders).
	var fallback_x := maxf(bsize.x * 0.36, 0.64)
	var fallback_z := bsize.z * 0.34
	_rear_spray_local_l = Vector3(-fallback_x, 0.03, fallback_z)
	_rear_spray_local_r = Vector3(fallback_x, 0.03, fallback_z)
	for wr in _wheel_rigs:
		var ck: String = str(wr.get("corner", ""))
		if ck == "RL" or ck == "RR":
			var hub: Vector3 = wr["hub"]
			var rad: float = maxf(float(wr.get("radius", 0.33)), 0.24)
			var contact := Vector3(hub.x, 0.03, hub.z + rad * 0.72)
			if ck == "RL":
				_rear_spray_local_l = contact
			else:
				_rear_spray_local_r = contact

	_spray_trail = TireSprayTrailScript.new()
	_spray_trail.name = "RearTireRainSpray"
	_spray_trail.configure(is_player)
	add_child(_spray_trail)
	_spray_material = _spray_trail.spray_material
	_spray_trail.set_spray_color(_spray_color)

	_smoke_trail = TireSmokeTrailScript.new()
	_smoke_trail.name = "RearTireLaunchSmoke"
	_smoke_trail.configure(is_player)
	add_child(_smoke_trail)
	_smoke_material = _smoke_trail.smoke_material
	_smoke_trail.set_lighting(_smoke_sun_dir, _smoke_sun_col, _smoke_amb_col, _smoke_shadow_col)


func set_rain_spray_enabled(enabled: bool) -> void:
	_spray_allowed = enabled
	if not enabled and _spray_trail != null:
		_spray_trail.clear_spray()


func _set_headlight(spot: SpotLight3D, lf: float) -> void:
	# Keep spotlights visible so WebGL warmup always compiles the headlight variant;
	# a 0.01 floor in clear daylight is invisible while smoothly ramping up at dusk,
	# night, rain, and inside tunnels to illuminate opponents, walls, and signs.
	spot.light_energy = lerpf(0.01, 2.70, smoothstep(0.02, 0.85, lf))
	spot.spot_range = lerpf(28.0, 56.0, lf)
	spot.spot_angle = lerpf(28.0, 34.0, lf)
	spot.spot_attenuation = lerpf(0.85, 0.72, lf)


# Lens centres in VisualPivot space (right side, mirrored for the left).
const LENS_CENTRES := {
	"FERRARI_488_CHALLENGE_EVO": [Vector3(0.76, 0.68, -2.19), Vector3(0.82, 0.83, 2.055)],
	"AMG_GT_BLACK_SERIES": [Vector3(0.72, 0.63, -2.12), Vector3(0.61, 0.74, 2.20)],
	"911GT2": [Vector3(0.62, 0.66, -2.01), Vector3(0.62, 0.73, 2.16)],
	"911TURBO": [Vector3(0.62, 0.66, -2.01), Vector3(0.62, 0.73, 2.16)],
	"997S": [Vector3(0.62, 0.65, -1.94), Vector3(0.62, 0.71, 2.15)],
	"BMWM3GTRE46": [Vector3(0.60, 0.56, -2.13), Vector3(0.61, 0.75, 2.20)],
	"BMWM3GTR": [Vector3(0.60, 0.61, -2.14), Vector3(0.61, 0.81, 2.20)],
}


func _build_night_light_fx(
	bsize: Vector3, half_w: float, front_z: float
) -> void:
	_night_fx_root = Node3D.new()
	_night_fx_root.name = "NightLightFX"
	_night_fx_root.visible = _is_night_mode
	_visual_pivot.add_child(_night_fx_root)
	var centres: Array = LENS_CENTRES.get(car_id, [
		Vector3(half_w * 1.18, bsize.y * 0.46, front_z - 0.06),
	])
	_night_front_flare_mat = _add_lens_pair(centres[0], Vector2(1.88, 0.94), Vector3(1.4, 1.6, 1.9))


func _add_lens_pair(centre: Vector3, size: Vector2, tint: Vector3) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/car_lens.gdshader")
	mat.set_shader_parameter("tint", tint)
	mat.set_shader_parameter("intensity", _lights_factor)
	var quad := QuadMesh.new()
	quad.size = size
	quad.material = mat
	for side: float in [-1.0, 1.0]:
		var lens := MeshInstance3D.new()
		lens.mesh = quad
		lens.position = Vector3(centre.x * side, centre.y, centre.z)
		lens.rotation.y = PI if centre.z < 0.0 else 0.0
		lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_night_fx_root.add_child(lens)
	return mat


func set_night_mode(is_night: bool) -> void:
	apply_time_of_day(
		XiamenTimeOfDay.evaluate_time(
			XiamenTimeOfDay.HOUR_NIGHT if is_night else XiamenTimeOfDay.HOUR_DAY
		)
	)


func apply_time_of_day(state: Dictionary) -> void:
	if state.is_empty():
		return
	var lf := clampf(float(state.get("lights_factor", 0.0)), 0.0, 1.0)
	var wet := clampf(float(state.get("road_wetness", 0.0)), 0.0, 1.0)
	var nf := clampf(float(state.get("night_factor", 0.0)), 0.0, 1.0)
	_ambient_lights_factor = lf
	_rain_wetness = wet
	_in_tunnel_spray_dry = _in_tunnel and _rain_wetness > 0.05

	_spray_color = Color(0.74, 0.79, 0.84).lerp(Color(0.24, 0.30, 0.40), nf)
	if _spray_trail != null:
		_spray_trail.set_spray_color(_spray_color)
	var light_rot_deg: Vector3 = state.get("light_rot_deg", Vector3(-38.0, -25.0, 0.0)) as Vector3
	var sun_basis := Basis.from_euler(
		Vector3(deg_to_rad(light_rot_deg.x), deg_to_rad(light_rot_deg.y), deg_to_rad(light_rot_deg.z))
	)
	_smoke_sun_dir = sun_basis.z.normalized()
	var sc_raw: Color = state.get("light_color", Color(1.0, 0.96, 0.88)) as Color
	var s_energy := clampf(float(state.get("light_energy", 1.0)), 0.15, 1.35)
	var rain_mute := lerpf(1.0, 0.52, wet)
	_smoke_sun_col = Color(
		clampf(sc_raw.r * s_energy * rain_mute, 0.10, 1.15),
		clampf(sc_raw.g * s_energy * rain_mute, 0.10, 1.15),
		clampf(sc_raw.b * s_energy * rain_mute, 0.12, 1.15)
	)
	var amb_raw: Color = state.get("ambient_color", Color(0.68, 0.75, 0.84)) as Color
	var amb_e := clampf(float(state.get("ambient_energy", 0.80)), 0.25, 1.10)
	_smoke_amb_col = Color(
		clampf(lerpf(amb_raw.r, 0.78, 0.28) * amb_e, 0.14, 0.92),
		clampf(lerpf(amb_raw.g, 0.80, 0.28) * amb_e, 0.16, 0.94),
		clampf(lerpf(amb_raw.b, 0.84, 0.28) * amb_e, 0.20, 0.98)
	).lerp(Color(0.26, 0.31, 0.42), nf * 0.65)
	_smoke_shadow_col = _smoke_amb_col * lerpf(0.42, 0.34, nf)
	if _smoke_trail != null:
		_smoke_trail.set_lighting(_smoke_sun_dir, _smoke_sun_col, _smoke_amb_col, _smoke_shadow_col)
	if _car_visual != null and is_instance_valid(_car_visual):
		CarPaintEnhancer.set_rain_wetness(_car_visual, wet)

	var eff_lf := maxf(_ambient_lights_factor, _tunnel_light_factor)
	_sync_car_lights(eff_lf, _brake_active_state, _reverse_active_state, true)


## Precomputes smooth continuous (speed_kph -> accel_kph_s) knots from _accel_curve_t_kph
## so acceleration decays smoothly on every km/h all the way to 0.0 at top speed (asymptotic drag feel).
func _rebuild_smooth_accel_curve() -> void:
	_smooth_accel_v_a.clear()
	var n := _accel_curve_t_kph.size()
	if n < 2:
		return
	var seg_slopes: Array[float] = []
	for i in range(n - 1):
		var p0 := _accel_curve_t_kph[i]
		var p1 := _accel_curve_t_kph[i + 1]
		var dt_seg := maxf(p1.x - p0.x, 0.01)
		seg_slopes.append(maxf((p1.y - p0.y) / dt_seg, 0.01))
	for i in range(n):
		var a_node := 0.0
		if i == 0:
			a_node = seg_slopes[0] * 1.16
		elif i == n - 1:
			a_node = 0.0
		else:
			var s0 := seg_slopes[i - 1]
			var s1 := seg_slopes[i]
			a_node = (2.0 * s0 * s1) / maxf(s0 + s1, 0.001)
		_smooth_accel_v_a.append(Vector2(_accel_curve_t_kph[i].y, a_node))


## Evaluates continuous speed-decaying engine acceleration in km/h/s (faster = progressively harder to accelerate).
func _sample_nfs17_accel_kph_s(v_kph_scaled: float) -> float:
	if _smooth_accel_v_a.size() < 2:
		_rebuild_smooth_accel_curve()
	var n := _smooth_accel_v_a.size()
	if n < 2:
		return 30.0
	if v_kph_scaled <= _smooth_accel_v_a[0].x:
		return _smooth_accel_v_a[0].y
	if v_kph_scaled >= _smooth_accel_v_a[n - 1].x:
		return 0.0
	for i in range(n - 1):
		var p0 := _smooth_accel_v_a[i]
		var p1 := _smooth_accel_v_a[i + 1]
		if v_kph_scaled <= p1.x:
			var span := maxf(p1.x - p0.x, 0.01)
			return lerpf(p0.y, p1.y, (v_kph_scaled - p0.x) / span)
	return 0.0


func _can_drift_at_speed(speed_si: float, steer_intent: float) -> bool:
	if _v_long <= 0.0 or _is_reversing:
		return false
	var min_speed := _tw_drift_min_speed
	if is_player and not use_external_input and is_on_floor():
		# Full steering can break traction while rolling. Use hysteresis near rest.
		var rolling_speed := DRIFT_ROLL_EXIT_MPS if _drift_active else DRIFT_ROLL_ENTRY_MPS
		min_speed = lerpf(min_speed, rolling_speed, smoothstep(DRIFT_STRONG_STEER, 1.0, absf(steer_intent)))
	return speed_si > min_speed


# Blend grip recovery and damping continuously with the actual rotation rate.
func _drift_yaw_load() -> float:
	if not is_player or use_external_input or finish_auto_braking:
		return 0.0
	return clampf(absf(_yaw_rate) / DRIFT_RECOVERY_YAW_RAD_S, 0.0, 1.0)


func _drift_steering_load() -> float:
	if not _drift_active or not is_player or use_external_input or _v_long <= 0.0:
		return 0.0
	# Positive steering and rightward slip both describe a left drift.
	if _steer_input * _v_lat < 0.0:
		return 0.0  # Counter-steering should unwind the slide.
	return smoothstep(DRIFT_STRONG_STEER, 1.0, absf(_steer_input))


# Keep the steering window and grip fade common to all drift angles.
func _update_drift_controller(delta: float, raw_drift_btn: bool, slip_abs_deg: float, steer_intent: float) -> void:
	var grounded := is_on_floor()
	if grounded:
		_air_time = 0.0
	else:
		_air_time += delta

	var speed_si_now := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	var can_drift_speed := _can_drift_at_speed(speed_si_now, steer_intent)
	var has_steer := absf(_steer_input) > 0.001 or absf(steer_intent) > 0.05
	var pressed_now := raw_drift_btn and not _drift_btn_prev
	var released_now := (not raw_drift_btn) and _drift_btn_prev
	_drift_btn_prev = raw_drift_btn

	if pressed_now and not _drift_active:
		_drift_steer_window_timer = _tw_drift_steer_window
		if has_steer and can_drift_speed and grounded:
			_start_drift()
	elif released_now:
		if _drift_active:
			_begin_drift_fade_out(false)
		_drift_steer_window_timer = 0.0

	if not _drift_active:
		if _drift_steer_window_timer > 0.0:
			_drift_steer_window_timer = maxf(0.0, _drift_steer_window_timer - delta)
			if raw_drift_btn and has_steer and can_drift_speed and grounded:
				_start_drift()
		elif raw_drift_btn and has_steer and can_drift_speed and grounded and drift_factor < 0.25:
			# Allows continuous hold into a bend to initiate drift seamlessly on turn-in.
			_start_drift()

	if _drift_active:
		drift_factor = 1.0
		_drift_min_hold_timer = maxf(0.0, _drift_min_hold_timer - delta)
		if _drift_min_hold_timer <= 0.0:
			if slip_abs_deg < _tw_drift_stop_angle:
				if _drift_continue_timer <= 0.0:
					_drift_continue_timer = _tw_drift_continue_time
				else:
					_drift_continue_timer -= delta
					if _drift_continue_timer <= 0.0:
						_begin_drift_fade_out(false)
			else:
				_drift_continue_timer = 0.0

		if (not can_drift_speed) or (_air_time > _tw_drift_max_air_time) or _drift_collision_cancel:
			_begin_drift_fade_out(false)
	elif _drift_fade_dur > 0.0:
		# Exact NFS17 CarRegainGripRate cubic Hermite fade (`0xf0a54..0xf0b28`: 2u^3 - 3u^2 + 1)
		_drift_fade_t += delta
		var u := clampf(_drift_fade_t / _drift_fade_dur, 0.0, 1.0)
		var h := (2.0 * u * u * u) - (3.0 * u * u) + 1.0
		drift_factor = _drift_fade_start * h
		if u >= 1.0:
			drift_factor = 0.0
			_drift_fade_dur = 0.0
	else:
		drift_factor = 0.0


func _start_drift() -> void:
	_drift_active = true
	drift_factor = 1.0
	_drift_steer_window_timer = 0.0
	_drift_min_hold_timer = 1.0
	_drift_continue_timer = 0.0
	_drift_fade_dur = 0.0
	_drift_collision_cancel = false


func _begin_drift_fade_out(fast: bool) -> void:
	_drift_active = false
	_drift_steer_window_timer = 0.0
	_drift_continue_timer = 0.0
	_drift_collision_cancel = false
	_drift_fade_start = drift_factor
	_drift_fade_t = 0.0
	var recovery := 1.0 if fast else _drift_yaw_load()
	var base_dur := lerpf(1.0 / _tw_regain_grip_rate, 0.48, recovery) * maxf(drift_factor, 0.1)
	_drift_fade_dur = maxf(base_dur, 0.12)


func _nitro_recharge_rate(slip: float, speed_si: float) -> float:
	if _is_reversing:
		return 0.0
	var drive_rate := DRIVE_NITRO_RATE if is_player else AI_DRIVE_NITRO_RATE
	var rate := drive_rate * clampf((_v_long - 2.0) / 22.0, 0.0, 1.0)
	if _v_long > DRIFT_NITRO_MIN_LONG_SI and slip >= DRIFT_NITRO_SLIP_MIN_DEG and slip <= DRIFT_NITRO_SLIP_MAX_DEG:
		var slip_f := clampf((slip - DRIFT_NITRO_SLIP_MIN_DEG) / 18.0, 0.25, 1.25)
		var spd_f := clampf(speed_si / 38.0, 0.40, 1.35)
		rate += DRIFT_NITRO_RATE * slip_f * spd_f
	return rate


func _steering_key_held() -> bool:
	for code in _steering_keys:
		if Input.is_physical_key_pressed(code):
			return true
	return false


func _update_digital_steering(delta: float, raw_steer: float, raw_drift_btn: bool, speed_si: float) -> void:
	var target := signf(raw_steer) if absf(raw_steer) > 0.02 else 0.0
	# Preserve the source through key-up so keyboard return does not use touch decay.
	if target != 0.0:
		_keyboard_steering = _steering_key_held()
	var crossing := _digital_steer_raw * target < -0.0001
	var rate: float
	var drift_entry := false
	if _keyboard_steering:
		# The drift controller runs later in this tick. Respond to Space immediately.
		var counter := drift_factor > 0.15 and get_slip_angle_deg() * target < -3.0
		drift_entry = (
			raw_drift_btn and target != 0.0 and not counter
			and is_on_floor() and _can_drift_at_speed(speed_si, raw_steer)
		)
		if drift_entry:
			# Start with enough lock to break traction even on a short tap.
			_digital_steer_raw = target * maxf(0.36, _digital_steer_raw * target)
			rate = 3.2
		elif crossing or target == 0.0:
			rate = STEER_RETURN_RATE
		else:
			rate = 1.6 if counter else 2.5
	else:
		# NFS17 PointerControlScheme for touch buttons.
		rate = _tw_ptr_opp_rise_rate if crossing else _tw_ptr_rise_rate
		if target == 0.0:
			# Do not leave the touch wheel turned long after releasing a fast slide.
			rate = lerpf(_tw_ptr_fall_rate, STEER_RETURN_RATE, drift_factor * _drift_yaw_load())
	_digital_steer_raw = move_toward(_digital_steer_raw, target, rate * delta)

	var spd_t := clampf((speed_si - 8.89) / 8.89, 0.0, 1.0)
	var drift_damp := lerpf(1.0, _tw_ptr_drift_damping, drift_factor)
	var mapped_in := clampf(absf(_digital_steer_raw) * drift_damp, 0.0, 1.0)
	var lo_val := _eval_piecewise(_tw_ptr_low_curve, mapped_in)
	var hi_val := _eval_piecewise(_tw_ptr_high_curve, mapped_in)
	var steer := lerpf(lo_val, hi_val, spd_t)
	if _keyboard_steering:
		# Retain the speed map for sustained turns and lift its near-zero response for taps.
		steer = maxf(steer, absf(_digital_steer_raw) * (0.56 if drift_entry else 0.30))
	_steer_input = signf(_digital_steer_raw) * steer


func _physics_process(delta: float) -> void:
	if wreck != null:
		if wreck.advance(delta):
			recover_from_wreck()
		else:
			_visual_pivot.global_transform = wreck.global_transform.translated_local(-wreck.center)
		return
	wreck_protection = maxf(0.0, wreck_protection - delta)
	_impact_cooldown = maxf(0.0, _impact_cooldown - delta)
	impact_pulse *= exp(-12.0 * delta)
	launch_pulse *= exp(-5.5 * delta)
	var raw_throttle := 0.0
	var raw_brake := 0.0
	var raw_steer := 0.0
	var raw_drift_btn := false
	var raw_nitro := false

	if finish_auto_braking:
		raw_throttle = 0.0
		raw_brake = _ext_brake
		raw_steer = _ext_steer
		raw_drift_btn = false
		raw_nitro = false
	elif not controls_locked:
		if use_external_input:
			raw_throttle = _ext_throttle
			raw_brake = _ext_brake
			raw_steer = _ext_steer
			raw_drift_btn = _ext_drift
			raw_nitro = _ext_nitro
		elif is_player:
			raw_throttle = Input.get_action_strength("drive_accel")
			raw_brake = Input.get_action_strength("drive_brake")
			raw_steer = (
				Input.get_action_strength("drive_left") - Input.get_action_strength("drive_right")
			)
			raw_drift_btn = Input.is_action_pressed("drive_drift")
			raw_nitro = Input.is_action_pressed("drive_nitro")
			if auto_accelerate and raw_brake < 0.05:
				raw_throttle = maxf(raw_throttle, 1.0)

	# 1. NFS17 Steering Input (`0xf5726` direct for Tilt; `PointerControlScheme` speed-mapped for digital buttons/keys)
	var pre_speed_si := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	var pre_kmh := pre_speed_si * 3.6
	if use_external_input or finish_auto_braking:
		# AI / finish-autopilot controller: crisp follow with high-speed stability cap
		var ai_cap := lerpf(1.0, 0.70, clampf((pre_kmh - 90.0) / 170.0, 0.0, 1.0))
		_steer_input = move_toward(_steer_input, clampf(raw_steer, -ai_cap, ai_cap), 11.5 * delta)
	elif analog_steer_direct:
		# 1:1 NFS17 AccelerometerControlScheme (`0xf5726`): direct write, zero lag, zero double-mapping!
		_steer_input = clampf(raw_steer, -1.0, 1.0)
	else:
		_update_digital_steering(delta, raw_steer, raw_drift_btn, pre_speed_si)

	# 2. Longitudinal Pedal / Brake-to-Stop / Reverse State Machine
	# - auto_accelerate == true: matches NFS17 Mobile PlayerCarController (`0xf4e30..0xf5195`,
	#   0.05 m/s standstill threshold + `0xf589f` OnBrakeInputEvent reverse re-entry).
	# - auto_accelerate == false (Manual W/S): opposing pedal acts as zero-overshoot BrakeHelper
	#   (`0x110e70`) first and holds cleanly at 0.0 m/s for a brief grace window before switching
	#   direction, eliminating creeping and forward/backward ping-ponging when stopping.
	var throttle_pressed := raw_throttle > 0.05
	var brake_pressed := raw_brake > 0.05
	var eff_throttle := 0.0
	var eff_brake := 0.0
	var holding_stop := false

	if finish_auto_braking:
		# Post-finish auto-brake: decelerate smoothly to a locked standstill (never shifts into Reverse).
		_is_reversing = false
		_reverse_timer = 0.0
		_brake_stop_lock = false
		_forward_stop_lock = false
		_forward_hold_timer = 0.0
		eff_throttle = 0.0
		if absf(_v_long) <= 0.14 and absf(_v_lat) <= 0.28:
			eff_brake = maxf(raw_brake, 0.25)
			holding_stop = true
		else:
			eff_brake = clampf(raw_brake, 0.0, 1.0)
	elif auto_accelerate:
		_brake_stop_lock = false
		_forward_stop_lock = false
		_forward_hold_timer = 0.0
		if absf(_v_long) < STOP_SPEED_EPS and brake_pressed:
			_reverse_timer += delta
		elif _v_long < -STOP_SPEED_EPS and brake_pressed and not _brake_was_held:
			# NFS17 OnBrakeInputEvent (`0xf589f`): brake pressed while already reversing re-engages R
			_reverse_timer = _tw_reverse_time
			_is_reversing = true
		elif not _is_reversing:
			_reverse_timer = 0.0

		if _is_reversing:
			if not brake_pressed:
				_is_reversing = false
				_reverse_timer = 0.0
				eff_throttle = raw_throttle
				eff_brake = 0.0
			else:
				eff_throttle = raw_brake
				eff_brake = 0.0
		elif _reverse_timer >= _tw_reverse_time and brake_pressed:
			_is_reversing = true
			eff_throttle = raw_brake
			eff_brake = 0.0
		else:
			eff_throttle = raw_throttle
			eff_brake = raw_brake
	else:
		if not brake_pressed:
			_brake_stop_lock = false
			_reverse_timer = 0.0
		if not throttle_pressed:
			_forward_stop_lock = false
			_forward_hold_timer = 0.0

		if brake_pressed and throttle_pressed:
			# Both pedals pressed: brake cleanly to 0 and hold still
			_is_reversing = false
			_brake_stop_lock = true
			_forward_stop_lock = true
			_reverse_timer = 0.0
			_forward_hold_timer = 0.0
			eff_throttle = 0.0
			eff_brake = maxf(raw_brake, 1.0)
			holding_stop = absf(_v_long) <= STOP_SPEED_EPS
		elif brake_pressed:
			if not _brake_was_held and _v_long > STOP_SPEED_EPS:
				_brake_stop_lock = true
				_reverse_timer = 0.0
			if _v_long > STOP_SPEED_EPS:
				# Moving forward -> brake smoothly to exact 0.0 without premature reverse entry
				_is_reversing = false
				_brake_stop_lock = true
				_reverse_timer = 0.0
				eff_throttle = 0.0
				eff_brake = raw_brake
			elif _is_reversing or (_v_long < -STOP_SPEED_EPS and not _brake_stop_lock):
				# Already reversing or pressing S while rolling backwards -> reverse drive
				_is_reversing = true
				_brake_stop_lock = false
				eff_throttle = raw_brake
				eff_brake = 0.0
			else:
				# Standstill (|v_long| <= 0.05): hold firmly at 0.0 during grace window, then shift into R
				_reverse_timer += delta
				var rev_delay := MANUAL_BRAKE_TO_REVERSE_HOLD_SEC if _brake_stop_lock else MANUAL_STANDSTILL_REVERSE_DELAY_SEC
				if _reverse_timer >= rev_delay:
					_is_reversing = true
					_brake_stop_lock = false
					eff_throttle = raw_brake
					eff_brake = 0.0
				else:
					_is_reversing = false
					eff_throttle = 0.0
					eff_brake = raw_brake
					holding_stop = true
		elif throttle_pressed:
			_is_reversing = false
			if not _throttle_was_held and _v_long < -STOP_SPEED_EPS:
				_forward_stop_lock = true
				_forward_hold_timer = 0.0
			if _v_long < -STOP_SPEED_EPS:
				# Moving backward -> W acts as clean zero-overshoot brake-to-stop
				_forward_stop_lock = true
				_forward_hold_timer = 0.0
				eff_throttle = 0.0
				eff_brake = raw_throttle
			elif _forward_stop_lock:
				# Just braked from reverse to 0.0 -> hold dead still briefly so tap-to-stop works cleanly
				_forward_hold_timer += delta
				if _forward_hold_timer >= MANUAL_REVERSE_TO_FORWARD_HOLD_SEC:
					_forward_stop_lock = false
					eff_throttle = raw_throttle
					eff_brake = 0.0
				else:
					eff_throttle = 0.0
					eff_brake = raw_throttle
					holding_stop = true
			else:
				eff_throttle = raw_throttle
				eff_brake = 0.0
		else:
			_is_reversing = false
			eff_throttle = 0.0
			eff_brake = 0.0

	_brake_was_held = brake_pressed
	_throttle_was_held = throttle_pressed

	# NFS17 StopNitroWithBrake + Nitro activation and recharge
	var was_boosting := is_boosting
	# A held button must not repeatedly ignite tiny amounts of recovered fuel.
	if not raw_nitro:
		_nitro_requires_release = false
	elif is_player and nitro_amount <= NITRO_MIN_AMOUNT:
		_nitro_requires_release = true
	if raw_brake > 0.05 or _is_reversing or _nitro_requires_release:
		is_boosting = false
	else:
		is_boosting = (not controls_locked) and raw_nitro and nitro_amount > NITRO_MIN_AMOUNT

	if is_boosting and not was_boosting:
		_boost_start_kmh = displayed_kmh
	boost_kick = 1.0 if is_boosting and not was_boosting else boost_kick * exp(-7.5 * delta)
	boost_power = move_toward(boost_power, 1.0 if is_boosting else 0.0, delta * (14.0 if is_boosting else 5.5))

	var slip_deg_pre := get_slip_angle_deg()
	var slip_abs_pre := absf(slip_deg_pre)
	if is_boosting:
		eff_throttle = 1.0
		nitro_amount = maxf(0.0, nitro_amount - delta / _tw_nitro_capacity_sec)
	elif not controls_locked and not finish_auto_braking and is_on_floor():
		var rate := _nitro_recharge_rate(slip_abs_pre, pre_speed_si)
		nitro_amount = minf(1.0, nitro_amount + delta * rate * _surf_nitro_mult)

	# 3. NFS17 DriftController (`0xf65b0`)
	_update_drift_controller(delta, raw_drift_btn, slip_abs_pre, raw_steer)
	if _drift_active and is_player and not use_external_input and not analog_steer_direct:
		# Restore the digital wheel's travel as the rear steps out or the car slows.
		var signed_slip := slip_deg_pre * raw_steer
		var lock_by_slip := smoothstep(_tw_drift_stop_angle, _tw_drift_min_slide_angle, signed_slip)
		var lock_by_speed := 1.0 - smoothstep(7.0, 15.0, pre_speed_si)
		if _digital_steer_raw * raw_steer > 0.0 and signed_slip >= -3.0:
			_steer_input = lerpf(_steer_input, _digital_steer_raw, maxf(lock_by_slip, lock_by_speed))
	if finish_auto_braking and drift_factor > 0.0:
		drift_factor = move_toward(drift_factor, 0.0, delta * 3.2)

	# 4. NFS17 AngularVelocityDamping (`0x111ab0`): Bullet setDamping(0, lerp(carDamp, 0.95, driftFactor))
	var ang_damp := lerpf(_ang_vel_damping, _tw_drift_ang_damping, drift_factor)
	_yaw_rate *= pow(maxf(1.0 - ang_damp, 0.001), delta)
	if drift_factor > 0.0 and is_on_floor() and absf(raw_steer) < 0.05:
		_yaw_rate *= exp(-11.0 * _drift_yaw_load() * drift_factor * delta)

	# 5. Ground surface & Gear / RPM update (`0xe6900`)
	_update_ground_surface(delta)
	_grid_backfire_cd = maxf(0.0, _grid_backfire_cd - delta)
	backfire_flash = maxf(0.0, backfire_flash - delta * 6.5)
	current_throttle = eff_throttle
	var grid_staging := on_start_grid and controls_locked
	if grid_staging:
		_grid_time += delta
		var staged_th := _compute_grid_staging_throttle()
		current_throttle = staged_th
		# High-RPM throttle lift triggers a crisp exhaust backfire pop (authentic supercar rev blip).
		var th_drop := _grid_prev_throttle - staged_th
		if th_drop > 0.14 and rpm_ratio > 0.50 and _grid_backfire_cd <= 0.0:
			backfire_flash = maxf(backfire_flash, clampf(0.48 + rpm_ratio * 0.52, 0.50, 1.0))
			_grid_backfire_cd = 0.24
			if is_player:
				backfire_popped.emit(clampf(rpm_ratio, 0.45, 1.0))
	else:
		grid_rev_limiter = move_toward(grid_rev_limiter, 0.0, delta * 9.0)
		_grid_pre_spin = move_toward(_grid_pre_spin, 0.0, delta * 8.0)

	# Release post-GO launch wheelspin & launch-control boost window.
	if _launch_boost_timer > 0.0:
		if eff_throttle > 0.10 and not _is_reversing:
			_launch_boost_timer = maxf(0.0, _launch_boost_timer - delta)
		else:
			_launch_boost_timer = maxf(0.0, _launch_boost_timer - delta * 3.0)
	if _launch_spin_timer > 0.0:
		var spd_kph_now := maxf(_v_long * 3.6, 0.0)
		if eff_throttle > 0.10 and not _is_reversing and spd_kph_now < 56.0:
			_launch_spin_timer = maxf(0.0, _launch_spin_timer - delta)
			var u_spin := _launch_spin_timer / maxf(_launch_spin_dur, 0.05)
			var spd_fade := 1.0 - smoothstep(26.0, 56.0, spd_kph_now)
			launch_wheelspin = _launch_spin_peak * u_spin * (0.45 + 0.55 * u_spin) * spd_fade
		else:
			_launch_spin_timer = 0.0
			launch_wheelspin = move_toward(launch_wheelspin, 0.0, delta * 8.0)
	elif not grid_staging:
		launch_wheelspin = move_toward(launch_wheelspin, 0.0, delta * 8.0)

	is_braking = (
		grid_staging
		or (eff_brake > 0.08 and (absf(_v_long) > 0.15 or holding_stop))
		or (raw_throttle > 0.08 and _v_long < -0.15)
	)
	_update_gearbox_and_rpm(delta)

	# 6. NFS17 Downforce (`0x111f40`) + Logarithmic Wheel Load Filter (`0x12fd14`)
	var grounded := is_on_floor()
	var nom_f := 0.5 * _mass_kg * NFS17_GRAVITY * (_cg_to_rear / _wheel_base)
	var nom_r := 0.5 * _mass_kg * NFS17_GRAVITY * (_cg_to_front / _wheel_base)
	var f_down := _downforce_coeff * _v_long * _v_long
	var raw_lf := (log(1.0 + (nom_f + 0.25 * f_down) / maxf(nom_f, 1.0)) / log(2.0)) if grounded else 0.0
	var raw_lr := (log(1.0 + (nom_r + 0.25 * f_down) / maxf(nom_r, 1.0)) / log(2.0)) if grounded else 0.0
	var load_alpha := 1.0 - pow(1.0 - _tw_wheel_load_filter, delta)
	_filt_load_f = lerpf(_filt_load_f, raw_lf, load_alpha)
	_filt_load_r = lerpf(_filt_load_r, raw_lr, load_alpha)
	var load_f := (_filt_load_f * nom_f) if grounded else 0.0  # per front wheel (N)
	var load_r := (_filt_load_r * nom_r) if grounded else 0.0  # per rear wheel (N)
	var norm_scaled_load := (2.0 * load_f + 2.0 * load_r) / (_mass_kg * NFS17_GRAVITY)

	# 7. Exact NFS17 Engine Drive Force (`0x112a00` + `0xe65d0`)
	var f_drive := 0.0
	var base_speed_scale := (clampf(ai_top_speed_scale, 0.78, 1.16) if not is_player else 1.0)
	var base_accel_scale := (clampf(ai_accel_scale, 0.65, 1.30) if not is_player else 1.0)
	var nitro_spd_mult := (_tw_nitro_ai_speed_scale if not is_player else _tw_nitro_speed_scale)
	var nitro_acc_mult := (_tw_nitro_ai_accel_scale if not is_player else _tw_nitro_accel_scale)
	var eff_speed_scale := base_speed_scale * (nitro_spd_mult if is_boosting else 1.0)
	var eff_accel_scale := base_accel_scale * (nitro_acc_mult if is_boosting else 1.0)
	var eff_top_kph := _top_speed_kph * eff_speed_scale
	if eff_throttle > 0.005:
		if _is_reversing:
			if _v_long * 3.6 > _tw_reverse_top_kph:
				# Strong snappy NFS17 reverse acceleration (`0xe68a2`)
				var rev_accel_mps2 := clampf(absf(_tw_reverse_top_kph) / 3.6 * 0.45, 8.0, 14.0)
				f_drive = -minf(norm_scaled_load, 1.0) * _mass_kg * rev_accel_mps2 * eff_throttle
		else:
			var rev_off_mult := _tw_reverse_off_accel_scale if (auto_accelerate and _v_long < -0.15) else 1.0
			var launch_mult := 1.0
			if _launch_boost_timer > 0.0 and _launch_boost_dur > 0.01:
				var u_lb := clampf(_launch_boost_timer / _launch_boost_dur, 0.0, 1.0)
				launch_mult = 1.0 + 0.22 * launch_quality * (u_lb * u_lb * (3.0 - 2.0 * u_lb))
			var v_kph_q := maxf(_v_long * 3.6, 0.0) / maxf(eff_speed_scale, 0.1)
			var acc_kph_s := _sample_nfs17_accel_kph_s(v_kph_q) * eff_accel_scale * rev_off_mult * launch_mult
			f_drive = minf(norm_scaled_load, 1.0) * _mass_kg * (acc_kph_s / 3.6) * eff_throttle

	# The tyres are unloaded in flight. Only the strip or actual nitro supplies thrust.
	if not grounded and flight.active:
		var thrust := 0.0
		if flight.guided and flight.elapsed < 0.44:
			thrust = 13.0
		if is_boosting:
			thrust = maxf(thrust, 18.0)
		var limit := _top_speed_kph * maxf(eff_speed_scale, 1.07) / 3.6
		f_drive = _mass_kg * minf(thrust, maxf(0.0, limit - _v_long) / delta)

	# Gentle mountain grade gravity component (uphill works harder, downhill gains momentum)
	var slope_accel_si := 0.0
	if grounded and absf(_v_long) > 3.0:
		var floor_n := get_floor_normal()
		slope_accel_si = clampf(
			get_forward_dir().dot(floor_n) * SLOPE_GRAVITY_MPS2,
			-SLOPE_ACCEL_CLAMP,
			SLOPE_ACCEL_CLAMP
		)

	# 8. Sub-stepped NFS17 WheelPhysics (`0x12fe60`) + SteeringCorrectionTorque (`0x112c60`) + Braking (`0x112b50`)
	var steer_rad := _steer_input * deg_to_rad(_max_steer_angle_deg)
	last_steer_rad = steer_rad
	var prev_v_long := _v_long
	var substeps := TIRE_SUBSTEPS if is_player else 2
	var sub_dt := delta / float(substeps)
	for _s in range(substeps):
		_step_nfs17_substep(
			sub_dt,
			grounded,
			f_drive,
			eff_throttle,
			eff_brake,
			holding_stop,
			steer_rad,
			load_f,
			load_r,
			norm_scaled_load,
			eff_top_kph,
			slope_accel_si
		)

	# 9. NFS17 DriftAssist (`0x112fd0`): gentle track-tangent velocity alignment while drifting!
	if drift_factor > 0.001 and grounded and _track_builder != null:
		_apply_nfs17_drift_assist(delta)

	if grounded and eff_throttle > 0.1 and prev_v_long < 0.3 and _v_long >= 0.3:
		launch_pulse = maxf(launch_pulse, 1.0)
		_body_rate.x += 0.42
		# Manual-gas player who pressed throttle right after GO still gets a crisp mini wheelspin kick.
		if _launch_spin_timer <= 0.0 and _launch_spin_peak > 0.05:
			_launch_spin_dur = 0.48
			_launch_spin_timer = _launch_spin_dur
			launch_wheelspin = _launch_spin_peak
			_launch_spin_peak = 0.0
	_forward_accel_si = (_v_long - prev_v_long) / maxf(delta, 0.001)

	var slip_deg_post := get_slip_angle_deg()
	var slip_abs_post := absf(slip_deg_post)
	var speed_si_post := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	var sliding := (drift_factor > 0.20 and slip_abs_post > 4.0) or (slip_abs_post > 11.0 and _v_long > 8.0)
	is_drifting = grounded and sliding and (speed_si_post > 8.0 or _drift_active)
	if is_drifting:
		_drift_dir = clampf(_v_lat / 8.0, -1.0, 1.0)
	else:
		_drift_dir = move_toward(_drift_dir, 0.0, delta * 5.0)

	# 10. Move character body in Godot world space with continuous slope tracking.
	# Apply heading BEFORE move_and_slide() so the beveled hull sweeps with this tick's
	# orientation instead of rotating corners into guardrails after collision resolution.
	rotation.y = _heading_rad
	var fwd := get_forward_dir()
	var right := get_right_dir()
	var pre_vel_si := fwd * _v_long + right * _v_lat
	var horizontal := pre_vel_si / WORLD_SPEED_DIVISOR
	velocity.x = horizontal.x
	velocity.z = horizontal.z
	var fn := get_floor_normal() if grounded else Vector3.UP
	var slope_vy := -horizontal.dot(fn) / maxf(fn.y, 0.40)
	var lift := flight.before_move(self, delta, horizontal, slope_vy)
	if lift > 0.0:
		velocity.y = lift
		launch_pulse = 1.0 if flight.guided else 0.42
	elif grounded:
		velocity.y = slope_vy - 0.15
	else:
		velocity.y = maxf(velocity.y - GRAVITY * delta, -40.0)

	var fall_speed := -velocity.y
	move_and_slide()
	if grounded and not is_on_floor() and lift <= 0.0:
		apply_floor_snap()
	if not grounded and is_on_floor() and _air_time > 0.10:
		_body_rate.y -= minf(fall_speed * 0.20, 1.6)

	# 11. Smooth continuous guardrail glide solver (zero bounce-rehit chatter, rate-capped alignment)
	_resolve_contacts(delta, fwd, pre_vel_si)
	if wreck != null:
		return
	flight.after_move(self, delta)
	# Keep a grounded point one interval behind us, including on side roads
	# that have no race sample. Never record a roll, jump or rail scrape.
	if is_on_floor() and _wall_contact_timer <= 0.0 and not is_drifting and _v_long > 0.0:
		if global_position.distance_squared_to(_last_ground_pose.origin) >= 36.0:
			_safe_pose = _last_ground_pose
			_last_ground_pose = global_transform.translated(Vector3.UP * 0.14)

	rotation.y = _heading_rad
	var speed_si_end := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	current_speed_mps = speed_si_end / WORLD_SPEED_DIVISOR
	displayed_kmh = speed_si_end * 3.6
	if is_boosting:
		# Keep the last boosted physics tick for the brief post-boost readout.
		boost_gain_kmh = maxi(0, roundi(displayed_kmh) - roundi(_boost_start_kmh))

	# Rear-tire skid marks during active drift, hard braking, or launch wheelspin
	if _skid_marks != null:
		var hard_brake_skid := (
			(eff_brake > 0.6 and speed_si_end > 8.0)
			or (finish_auto_braking and eff_brake > 0.48 and speed_si_end > 6.5)
		)
		var launch_skid := (not grid_staging) and launch_wheelspin > 0.22 and _v_long > 0.30
		if is_on_floor() and (is_drifting or hard_brake_skid or launch_skid):
			var rear_center := global_position - fwd * (_car_half_len * 0.62)
			var rear_l := rear_center - right * (_car_half_width * 0.78)
			var rear_r := rear_center + right * (_car_half_width * 0.78)
			var mark_strength := 0.80 if hard_brake_skid else (
				clampf(launch_wheelspin * 0.92, 0.26, 0.92) if launch_skid
				else clampf(maxf(drift_factor * 0.85, (slip_abs_post - 6.0) / 20.0), 0.22, 1.0)
			)
			_skid_marks.emit_wheels(rear_l, rear_r, right, mark_strength)
		else:
			_skid_marks.break_trail()

	_update_visuals(delta, _steer_input, is_braking, slip_deg_post)
	_grid_prev_throttle = current_throttle


static func _bell_pulse(x: float, center: float, half_w: float) -> float:
	var u := clampf(1.0 - absf(x - center) / maxf(half_w, 0.01), 0.0, 1.0)
	return u * u * (3.0 - 2.0 * u)


## Generates rhythmic NFS17-style start-grid revving ("3 -> 2 -> 1 -> GO!"):
## - Auto-accelerate player: crisp 3-beat staging blips locking into redline launch control on "1".
## - Manual-gas player: immediate 1:1 live revving when pressing W/Up; subtle warm-up blips if untouched.
## - AI opponents: staggered individual rev personalities so the whole grid feels alive and eager to bolt.
func _compute_grid_staging_throttle() -> float:
	var t := start_countdown_sec
	if t > 3.02:
		return 0.08
	if is_player:
		var manual_gas := 0.0 if use_external_input else Input.get_action_strength("drive_accel")
		if auto_accelerate:
			if t > 2.04:
				# "3": punchy first rev blip & lift
				return 0.14 + 0.68 * _bell_pulse(t, 2.60, 0.34)
			elif t > 1.02:
				# "2": deeper second rev & crisp partial lift
				return 0.28 + 0.68 * _bell_pulse(t, 1.58, 0.40)
			else:
				# "1": full-throttle launch-control hold into GO!
				var ramp := clampf((1.02 - t) / 0.16, 0.0, 1.0)
				return lerpf(0.55, 1.0, ramp)
		if manual_gas > 0.05:
			return manual_gas
		# Gentle untouched idle staging blips so the car still breathes eagerly on the grid;
		# pressing W/Up immediately surges into full redline Launch Control.
		if t > 2.04:
			return 0.10 + 0.44 * _bell_pulse(t, 2.60, 0.30)
		elif t > 1.02:
			return 0.18 + 0.50 * _bell_pulse(t, 1.56, 0.34)
		else:
			return 0.54 + 0.08 * sin(_grid_time * 13.0)

	# Staggered AI rev choreography based on grid slot seed (5 distinct personalities).
	var p := _grid_phase_seed
	var shift3 := lerpf(-0.18, 0.16, p)
	var shift2 := lerpf(-0.16, 0.18, fposmod(p * 1.73 + 0.29, 1.0))
	var aggro := lerpf(0.76, 1.0, fposmod(p * 2.41 + 0.17, 1.0))
	if t > 2.00:
		return 0.12 + 0.72 * aggro * _bell_pulse(t, 2.58 + shift3, 0.30)
	elif t > 0.96:
		var b1 := _bell_pulse(t, 1.62 + shift2, 0.30)
		var b2 := _bell_pulse(t, 1.18 + shift2 * 0.5, 0.18) * (0.75 if (_grid_slot_idx % 2 == 0) else 0.0)
		return 0.22 + 0.76 * aggro * maxf(b1, b2)
	else:
		var hold_ramp := clampf((0.96 - t) / 0.18, 0.0, 1.0)
		return lerpf(0.45, lerpf(0.84, 1.0, aggro), hold_ramp)


func _update_gearbox_and_rpm(delta: float) -> void:
	if _shift_timer > 0.0:
		_shift_timer = maxf(0.0, _shift_timer - delta)
		is_shifting = _shift_timer > 0.0
	else:
		is_shifting = false

	if on_start_grid and controls_locked:
		current_gear = 1
		var target_r := clampf(current_throttle * 0.96, 0.0, 0.98)
		var cur_r := clampf((current_rpm - _idle_rpm) / maxf(redline_rpm - _idle_rpm, 1.0), 0.0, 1.0)
		var rate := 14.5 if target_r > cur_r else 5.6
		cur_r = lerpf(cur_r, target_r, 1.0 - exp(-rate * delta))

		# Launch-control rev limiter bounce near redline (drives NFS17 *_limiter.wav + periodic backfire pops).
		var on_limiter := current_throttle > 0.76 and cur_r > 0.79
		if on_limiter:
			var lim_hz := 14.5 + _grid_phase_seed * 3.5
			var cyc := fposmod(_grid_time * lim_hz, 1.0)
			var bounce := -0.055 * (1.0 - cyc) if cyc < 0.38 else 0.030 * ((cyc - 0.38) / 0.62)
			cur_r = clampf(0.895 + bounce, 0.82, 0.97)
			grid_rev_limiter = move_toward(grid_rev_limiter, 1.0, delta * 12.0)
			if cyc < 0.12 and _grid_backfire_cd <= 0.0:
				backfire_flash = maxf(backfire_flash, lerpf(0.42, 0.82, fposmod(_grid_time * 3.7 + _grid_phase_seed, 1.0)))
				_grid_backfire_cd = 0.28 + 0.16 * fposmod(_grid_time * 1.9 + _grid_phase_seed, 1.0)
		else:
			grid_rev_limiter = move_toward(grid_rev_limiter, 0.0, delta * 11.0)

		# Subtle rear-tire strain creep when pinned high during the final second before GO!
		var want_prespin := (
			start_countdown_sec <= 1.25
			and current_throttle > 0.74
			and cur_r > 0.72
		)
		_grid_pre_spin = move_toward(_grid_pre_spin, (1.0 if want_prespin else 0.0), delta * 6.5)

		# Track live launch charge (peaks cleanly in the sweet/redline launch-control band).
		var raw_charge := clampf((cur_r - 0.22) / 0.66, 0.0, 1.0)
		if on_limiter:
			raw_charge = maxf(raw_charge, 0.95)
		launch_charge = lerpf(launch_charge, raw_charge, 1.0 - exp(-10.0 * delta))

		current_rpm = lerpf(_idle_rpm, redline_rpm, cur_r)
		rpm_ratio = cur_r
		return

	if _is_reversing or (_v_long < -0.35 and current_gear < 0):
		current_gear = -1
		var rev_frac := clampf(absf(_v_long * 3.6) / maxf(absf(_tw_reverse_top_kph), 40.0), 0.0, 1.0)
		current_rpm = lerpf(_idle_rpm, redline_rpm * 0.75, rev_frac)
		rpm_ratio = clampf((current_rpm - _idle_rpm) / maxf(redline_rpm - _idle_rpm, 1.0), 0.0, 1.0)
		return

	var prev_gear := current_gear
	var v_kph := maxf(_v_long * 3.6, 0.0)
	var spd_scale := _tw_nitro_speed_scale if is_boosting else 1.0
	var n_gears := _gear_top_speeds_kph.size()
	var target_gear := n_gears
	for i in range(n_gears):
		if v_kph <= _gear_top_speeds_kph[i] * spd_scale:
			target_gear = i + 1
			break
	target_gear = clampi(target_gear, 1, n_gears)
	if prev_gear > 0 and target_gear > prev_gear:
		_shift_timer = 0.11
		is_shifting = true
		_body_rate.x -= 0.19 * current_throttle
		shifted_gear.emit(target_gear)
	current_gear = target_gear

	var lo_kph := 0.0 if current_gear <= 1 else (_gear_top_speeds_kph[current_gear - 2] * spd_scale * 0.62)
	var hi_kph := _gear_top_speeds_kph[current_gear - 1] * spd_scale
	var g_frac := clampf((v_kph - lo_kph) / maxf(hi_kph - lo_kph, 10.0), 0.0, 1.0)
	var target_rpm := lerpf(_idle_rpm + (redline_rpm - _idle_rpm) * (0.0 if current_gear == 1 else 0.36), redline_rpm, g_frac)
	if current_gear == 1:
		var launch_rpm := maxf(0.35, 0.35 + 0.42 * launch_wheelspin)
		target_rpm = maxf(target_rpm, lerpf(_idle_rpm, redline_rpm, launch_rpm * current_throttle))
	current_rpm = lerpf(current_rpm, target_rpm, 1.0 - exp(-16.0 * delta))
	rpm_ratio = clampf((current_rpm - _idle_rpm) / maxf(redline_rpm - _idle_rpm, 1.0), 0.0, 1.0)


func _step_nfs17_substep(
	dt: float,
	grounded: bool,
	f_drive: float,
	eff_throttle: float,
	eff_brake: float,
	holding_stop: bool,
	steer_rad: float,
	load_f: float,
	load_r: float,
	norm_scaled_load: float,
	eff_top_kph: float,
	slope_accel_si: float = 0.0,
) -> void:
	if grounded and holding_stop:
		_v_long = 0.0
		_v_lat = 0.0
		_yaw_rate = 0.0
		return

	var spd := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	# NFS17 slip angle sign: + when nose is RIGHT of vel (v_lat < 0), - when nose is LEFT (v_lat > 0).
	var nfs17_slip_deg := (-rad_to_deg(atan2(_v_lat, _v_long))) if (_v_long > 2.0 and spd > 0.5) else 0.0
	var abs_slip_deg := absf(nfs17_slip_deg)

	# 1. Aerodynamic drag ONLY when coasting (throttle == 0) or above top speed (`0x112090`) + off-road resistance
	var f_drag := 0.0
	if eff_throttle <= 0.005 or (_v_long * 3.6 > eff_top_kph):
		f_drag += _drag_coeff * _v_long * absf(_v_long)
	if _surf_extra_drag > 0.001:
		f_drag += _surf_extra_drag * _v_long * absf(_v_long)
	if eff_throttle > 0.005 and _surf_roll_decel > 0.001 and absf(_v_long) > 0.2:
		f_drag += _mass_kg * _surf_roll_decel * signf(_v_long)

	# 2. WheelPhysics (`0x1301d0` Grip + `0x130600` Drift + `0x12fe60` Blend)
	var f_f_long := 0.0
	var f_f_lat := 0.0
	var f_r_long := 0.0
	var f_r_lat := 0.0
	var tau_tires := 0.0
	var tau_steer := 0.0
	var steering_load := _drift_steering_load()
	if grounded:
		var cs := cos(steer_rad)
		var sn := sin(steer_rad)

		# Front axle (2 wheels combined)
		var vf_lat_car := _v_lat - _cg_to_front * _yaw_rate
		var vf_w_lat := _v_long * sn + vf_lat_car * cs
		var vf_sq := _v_long * _v_long + vf_lat_car * vf_lat_car
		var m_eff_f := 1.0 / (1.0 / _mass_kg + (_cg_to_front * cs) * (_cg_to_front * cs) / _yaw_inertia)
		var max_f_f := absf(m_eff_f * vf_w_lat) * WHEEL_STOP_CAP_HZ
		var gf_mag := 0.0
		if absf(vf_w_lat) > 0.0001:
			if vf_sq <= LOW_SPEED_STOP_SQ:
				gf_mag = -signf(vf_w_lat) * max_f_f
			else:
				var cf := _eval_piecewise(_front_friction_curve, absf(vf_w_lat)) * _front_friction_scale * _surf_grip_mult
				gf_mag = -signf(vf_w_lat) * minf(load_f * cf, max_f_f)
		var gf_long_c := 2.0 * gf_mag * sn
		var gf_lat_c := 2.0 * gf_mag * cs

		# Rear axle (2 wheels combined)
		var vr_w_lat := _v_lat + _cg_to_rear * _yaw_rate
		var vr_sq := _v_long * _v_long + vr_w_lat * vr_w_lat
		var m_eff_r := 1.0 / (1.0 / _mass_kg + (_cg_to_rear * _cg_to_rear) / _yaw_inertia)
		var max_f_r := absf(m_eff_r * vr_w_lat) * WHEEL_STOP_CAP_HZ
		var gr_mag := 0.0
		if absf(vr_w_lat) > 0.0001:
			if vr_sq <= LOW_SPEED_STOP_SQ:
				gr_mag = -signf(vr_w_lat) * max_f_r
			else:
				var cr := _eval_piecewise(_rear_friction_curve, absf(vr_w_lat)) * _rear_friction_scale * _surf_grip_mult
				gr_mag = -signf(vr_w_lat) * minf(load_r * cr, max_f_r)
		var gr_long_c := 0.0
		var gr_lat_c := 2.0 * gr_mag

		if drift_factor > 0.0001:
			# NFS17 DriftTyreCoefficientCurve (`0x130600..0x130dad`)
			var norm_slip := clampf(nfs17_slip_deg / maxf(_tw_drift_tyre_max_slip_deg, 1.0), -1.0, 1.0)
			var dc := _eval_piecewise(_tw_drift_tyre_curve, absf(norm_slip))
			var gscale := _car_drift_grip_scale * _tw_drift_grip_scale * _surf_grip_mult
			var sgn_s := signf(norm_slip)
			var vl_d := (_v_long / spd) if spd > 0.5 else 1.0
			var vt_d := (_v_lat / spd) if spd > 0.5 else 0.0

			# A shallow drift cancels most of the force opposing travel. As the
			# tires scrub sideways under lock, retain more of that force on both axles.
			var scrub := steering_load * smoothstep(_tw_drift_min_loss_angle, DRIFT_FULL_SCRUB_DEG, abs_slip_deg)
			var loss_scale := lerpf(_car_drift_speed_loss_scale * _tw_drift_speed_loss_scale, 1.0, scrub)
			var loss_range := maxf(_tw_drift_max_loss_angle - _tw_drift_min_loss_angle, 0.1)

			# Front axle
			var df_mag := sgn_s * dc * gscale * _front_friction_scale * load_f * 2.0
			var df_l := df_mag * sn
			var df_t := df_mag * cs
			if spd > 0.5:
				var dot_wf := clampf(cs * vl_d - sn * vt_d, -1.0, 1.0)
				var ang_f := rad_to_deg(acos(dot_wf))
				var t_lf := clampf((ang_f - _tw_drift_min_loss_angle) / loss_range, 0.0, 1.0)
				var rem_f := 1.0 - loss_scale * t_lf
				var dot_fv_f := df_l * vl_d + df_t * vt_d
				df_l -= vl_d * dot_fv_f * rem_f
				df_t -= vt_d * dot_fv_f * rem_f

			# Rear axle
			var dr_mag := sgn_s * dc * gscale * _rear_friction_scale * load_r * 2.0
			var dr_l := 0.0
			var dr_t := dr_mag
			if spd > 0.5:
				var ang_r := rad_to_deg(acos(clampf(vl_d, -1.0, 1.0)))
				var t_lr := clampf((ang_r - _tw_drift_min_loss_angle) / loss_range, 0.0, 1.0)
				var rem_r := 1.0 - loss_scale * t_lr
				var dot_fv_r := dr_l * vl_d + dr_t * vt_d
				dr_l -= vl_d * dot_fv_r * rem_r
				dr_t -= vt_d * dot_fv_r * rem_r

			f_f_long = lerpf(gf_long_c, df_l, drift_factor)
			f_f_lat = lerpf(gf_lat_c, df_t, drift_factor)
			f_r_long = lerpf(gr_long_c, dr_l, drift_factor)
			f_r_lat = lerpf(gr_lat_c, dr_t, drift_factor)
		else:
			f_f_long = gf_long_c
			f_f_lat = gf_lat_c
			f_r_long = gr_long_c
			f_r_lat = gr_lat_c

		# Tire yaw torque wrapped by DriftAngularFactor=0.005 (`0x112630`)!
		var af := lerpf(1.0, _tw_drift_ang_factor, drift_factor)
		tau_tires = (-_cg_to_front * f_f_lat + _cg_to_rear * f_r_lat) * af

		# NFS17 SteeringCorrectionTorque (`0x10cfc0..0x10d1f4`)
		var abs_steer := absf(_steer_input)
		var steer_sign := signf(_steer_input)
		var normal_tq := _eval_piecewise(_tw_steer_corr_curve, abs_steer) * (eff_throttle if not _is_reversing else 0.0)
		var tq_scale := normal_tq
		if drift_factor > 0.0001:
			var in_sc := _eval_piecewise(_tw_drift_steer_corr_curve, abs_steer)
			# Allow more yaw under lock. At high sideways speed, ease back toward
			# the normal slip limit before the front tires slide broadside.
			var usable_lock := steering_load * (1.0 - smoothstep(30.0, 56.0, absf(_v_lat)))
			var slide_limit := _tw_drift_min_slide_angle + DRIFT_EXTRA_SLIDE_DEG * usable_lock
			var t_a := clampf(
				(abs_slip_deg - slide_limit) / maxf(_tw_drift_max_slide_angle - _tw_drift_min_slide_angle, 0.1),
				0.0,
				1.0
			)
			var ang_sc := lerpf(_tw_drift_min_tq_scale, _tw_drift_max_tq_scale, t_a)
			var drift_tq := in_sc * _car_drift_steer_tq_scale * ang_sc
			if is_player and not use_external_input:
				drift_tq *= smoothstep(0.0, DRIFT_ROLL_ENTRY_MPS, spd)  # Fade as the car comes to rest.
			tq_scale = lerpf(normal_tq, drift_tq, drift_factor)
		tau_steer = steer_sign * tq_scale * norm_scaled_load * _max_steer_corr_torque

	# 3. Integrate linear & angular velocities in local car frame
	var a_long := (f_drive - f_drag + f_f_long + f_r_long) / _mass_kg + slope_accel_si
	var a_lat := (f_f_lat + f_r_lat) / _mass_kg
	var dv_long := a_long - _v_lat * _yaw_rate
	var dv_lat := a_lat + _v_long * _yaw_rate

	_v_long += dv_long * dt
	_v_lat += dv_lat * dt
	_yaw_rate += ((tau_tires + tau_steer) / _yaw_inertia) * dt
	_heading_rad += _yaw_rate * dt

	# 4. Exact NFS17 Braking (`0x112b50` + `0x110e70`): clamped stopping impulse opposing longitudinal speed
	if grounded and eff_brake > 0.005:
		var b_scale := finish_brake_scale if finish_auto_braking else 1.0
		var brake_decel := (_brake_decel_kph_s / 3.6) * minf(norm_scaled_load, 1.0) * eff_brake * b_scale
		if absf(_v_long) > 0.0:
			_v_long = move_toward(_v_long, 0.0, brake_decel * dt)
		if finish_auto_braking:
			_v_lat = move_toward(_v_lat, 0.0, brake_decel * 0.65 * dt)
			if absf(_v_long) < 6.0:
				_yaw_rate = move_toward(_yaw_rate, 0.0, 9.0 * dt)
		if absf(_v_long) <= STOP_SPEED_EPS and sqrt(_v_long * _v_long + _v_lat * _v_lat) < 0.8:
			_v_long = 0.0
			_v_lat = move_toward(_v_lat, 0.0, brake_decel * dt)
			_yaw_rate = move_toward(_yaw_rate, 0.0, 18.0 * dt)
	elif grounded and eff_throttle <= 0.005:
		# Natural off-throttle rolling resistance + engine braking + gentle low-speed settle
		# (overshoot-free move_toward prevents creeping forever at low speed on road surfaces)
		var coast_decel := COAST_ROLL_DECEL_MPS2 + _surf_roll_decel
		# Ease engine drag at walking speed while the tires are sliding.
		coast_decel -= COAST_ROLL_DECEL_MPS2 * 0.55 * steering_load * (1.0 - smoothstep(3.0, 6.0, spd))
		var spd_long := absf(_v_long)
		if spd_long < LOW_SPEED_SETTLE_MPS:
			coast_decel += lerpf(LOW_SPEED_SETTLE_DECEL, 0.0, spd_long / LOW_SPEED_SETTLE_MPS)
		_v_long = move_toward(_v_long, 0.0, coast_decel * dt)
		if spd_long < 1.0:
			_v_lat = move_toward(_v_lat, 0.0, coast_decel * 1.5 * dt)
			_yaw_rate = move_toward(_yaw_rate, 0.0, 10.0 * dt)

	# Clean static stop when no pedals are pressed
	if grounded and eff_throttle < 0.01 and eff_brake < 0.01 and sqrt(_v_long * _v_long + _v_lat * _v_lat) < STATIC_SNAP_SPEED:
		_v_long = 0.0
		_v_lat = 0.0
		_yaw_rate = 0.0


## NFS17 DriftAssist (`0x112fd0`): gently aligns drift velocity toward road tangent (clamped to 655 N*s).
func _apply_nfs17_drift_assist(delta: float) -> void:
	if _track_builder == null or _track_builder.samples.is_empty():
		return
	var idx := _track_builder.get_closest_sample_index(global_position, _track_hint_idx, 28)
	_track_hint_idx = idx
	var road_pos := _track_builder.get_sample_pos(idx)
	var dx := global_position.x - road_pos.x
	var dz := global_position.z - road_pos.z
	if dx * dx + dz * dz > 484.0:  # > 22m off road centerline (free roam off-road)
		return
	var road_tan := _track_builder.get_sample_fwd(idx)
	road_tan.y = 0.0
	if road_tan.length_squared() < 0.01:
		return
	road_tan = road_tan.normalized()

	var fwd := get_forward_dir()
	var right := get_right_dir()
	var vel_w := fwd * _v_long + right * _v_lat
	var spd := vel_w.length()
	if spd < 6.0:
		return
	var d := vel_w.dot(road_tan)
	if absf(d) < spd * 0.25:
		return
	var s := 1.0 if d > 0.0 else -1.0
	var desired := road_tan * (s * spd)
	var diff := desired - vel_w
	var impulse := diff * (_tw_drift_assist_scale * _mass_kg * 30.0 * delta)
	# Frame-rate invariant clamp matching NFS17's 30 Hz physics cap (655 N*s per 1/30s tick)
	var max_imp := _tw_drift_assist_max_imp * (30.0 * delta)
	var mag := impulse.length()
	if mag > max_imp and mag > 0.0001:
		impulse *= (max_imp / mag)
	# Yield road alignment when the driver steers into a large slide.
	var slide := smoothstep(_tw_drift_min_loss_angle, _tw_drift_max_loss_angle, absf(get_slip_angle_deg()))
	impulse *= drift_factor * (1.0 - _drift_steering_load() * slide)
	var dv_w := impulse / _mass_kg
	_v_long += dv_w.dot(fwd)
	_v_lat += dv_w.dot(right)


func get_obb_half_extents() -> Vector2:
	return Vector2(_car_obb_half_width, _car_obb_half_len)


func get_mass_kg() -> float:
	return _mass_kg


func get_world_velocity_si() -> Vector3:
	return get_forward_dir() * _v_long + get_right_dir() * _v_lat


## Tactile speed dip, chassis suspension jolt & light SFX when sweeping soft road obstacles.
func apply_soft_obstacle_hit(
	speed_keep: float, jolt: float, sfx_intensity: float, side_sign: float
) -> void:
	if wreck != null:
		return
	var speed_sq := _v_long * _v_long + _v_lat * _v_lat
	if speed_sq > 16.0:
		var keep := clampf(speed_keep, 0.85, 1.0)
		_v_long *= keep
		_v_lat *= lerpf(keep, 1.0, 0.45)
		var out_si := get_forward_dir() * _v_long + get_right_dir() * _v_lat
		velocity.x = out_si.x / WORLD_SPEED_DIVISOR
		velocity.z = out_si.z / WORLD_SPEED_DIVISOR
	var spd_scale := clampf(sqrt(speed_sq) / 45.0, 0.25, 1.0)
	_body_rate.x -= jolt * 1.45 * spd_scale
	_body_rate.y -= jolt * 0.55 * spd_scale
	_body_rate.z += side_sign * jolt * 1.30 * spd_scale
	if is_player and sfx_intensity > 0.01:
		impact_occurred.emit(clampf(sfx_intensity * lerpf(0.65, 1.15, spd_scale), 0.05, 0.33))


## Translates the car horizontally along the current road plane while stopping cleanly at
## Layer 1 guardrails. Queries motion 4cm above road level so CenterRoadSkid never triggers
## vertical recovery pops against the floor. Returns the actual XZ displacement applied.
func apply_horizontal_separation(delta_xz: Vector3) -> Vector3:
	var horiz := Vector3(delta_xz.x, 0.0, delta_xz.z)
	if horiz.length_squared() < 1e-10:
		return Vector3.ZERO
	var on_ground := is_on_floor()
	var fn := get_floor_normal() if on_ground else Vector3.UP
	var motion := horiz
	if on_ground:
		motion.y = -(motion.x * fn.x + motion.z * fn.z) / maxf(fn.y, 0.45)

	var query_xf := global_transform
	query_xf.origin.y += 0.04
	var params := PhysicsTestMotionParameters3D.new()
	params.from = query_xf
	params.motion = motion
	params.margin = 0.008
	params.recovery_as_collision = false
	var res := PhysicsTestMotionResult3D.new()
	var hit := PhysicsServer3D.body_test_motion(get_rid(), params, res)

	var travel := res.get_travel() if hit else motion
	var total_xz := Vector3(travel.x, 0.0, travel.z)

	if hit:
		var cn := res.get_collision_normal()
		var rem := res.get_remainder()
		var rem_xz := Vector3(rem.x, 0.0, rem.z)
		if absf(cn.y) < 0.45:
			# Guardrail contact: slide only the tangent remainder parallel to the wall.
			var wn := Vector3(cn.x, 0.0, cn.z)
			if wn.length_squared() > 1e-6:
				wn = wn.normalized()
				rem_xz -= wn * minf(rem_xz.dot(wn), 0.0)
		if rem_xz.length_squared() > 1e-8:
			var slide_m := rem_xz
			if on_ground:
				slide_m.y = -(slide_m.x * fn.x + slide_m.z * fn.z) / maxf(fn.y, 0.45)
			params.from = query_xf
			params.from.origin += travel
			params.motion = slide_m
			var res2 := PhysicsTestMotionResult3D.new()
			var hit2 := PhysicsServer3D.body_test_motion(get_rid(), params, res2)
			var travel2 := res2.get_travel() if hit2 else slide_m
			total_xz += Vector3(travel2.x, 0.0, travel2.z)

	var final_dy := -(total_xz.x * fn.x + total_xz.z * fn.z) / maxf(fn.y, 0.45) if on_ground else 0.0
	global_position += Vector3(total_xz.x, final_dy, total_xz.z)
	return total_xz


func ignores_car_contacts() -> bool:
	return wreck != null or wreck_protection > 0.0


func _take_impact(
	speed_si: float, normal: Vector3, wall: bool, fresh: bool, contact := Vector3.INF,
	slide_si := 0.0
) -> void:
	if controls_locked or on_start_grid or finish_auto_braking or ignores_car_contacts():
		return
	var kmh := speed_si * 3.6
	var direct_hit := kmh >= WRECK_IMPACT_KMH
	# NFS17 wall and car damage curves (0xe8d04, 0xe8e28). A sustained
	# scrape or another solver pass must not spend health every tick.
	if not direct_hit and not fresh:
		return
	if kmh < (25.0 if wall else 5.0):
		if wall and (kmh >= 8.0 or slide_si > 6.0):
			_damage.hit(global_transform, normal, contact, 0.0, velocity, false, slide_si * 3.6)
		return
	var damage := (
		lerpf(1.0, 50.0, clampf((kmh - 25.0) / 225.0, 0.0, 1.0)) if wall
		else lerpf(15.0, 100.0, clampf((kmh - 5.0) / 175.0, 0.0, 1.0))
	)
	var remaining := health_ratio - damage / (PLAYER_HEALTH if is_player else AI_HEALTH)
	if not direct_hit and remaining <= 0.0 and not is_player and damage < 35.0:
		return
	var fatal := direct_hit or remaining <= 0.0
	_damage.hit(global_transform, normal, contact, kmh, velocity, fatal, slide_si * 3.6)
	if fatal:
		_start_wreck(speed_si, normal)
	else:
		health_ratio = remaining


func _start_wreck(speed_si: float, normal: Vector3) -> void:
	flight.reset()
	health_ratio = 0.0
	wreck = CarWreck.new()
	add_child(wreck)
	var size: Vector3 = _car_visual.get_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	wreck.launch(_visual_pivot.global_transform, size, normal, velocity, speed_si, is_player)
	velocity = Vector3.ZERO
	_v_long = 0.0
	_v_lat = 0.0
	_yaw_rate = 0.0
	current_speed_mps = 0.0
	displayed_kmh = 0.0
	boost_gain_kmh = 0
	_nitro_requires_release = false
	current_throttle = 0.0
	current_rpm = _idle_rpm
	rpm_ratio = 0.0
	is_shifting = false
	is_boosting = false
	is_braking = false
	is_drifting = false
	drift_factor = 0.0
	boost_power = 0.0
	boost_kick = 0.0
	launch_wheelspin = 0.0
	for flame in _nitro_flames:
		flame.visible = false
	_skid_marks.break_trail()
	_sync_car_lights(0.0, false, false, true)
	impact_pulse = 1.0
	wreck_state_changed.emit()
	impact_occurred.emit(1.0)


func recover_from_wreck() -> void:
	if wreck == null:
		return
	var xf := _safe_pose
	if _track_builder != null and not _track_builder.samples.is_empty():
		var idx := _track_builder.get_closest_sample_index(global_position, _track_hint_idx)
		if _track_builder.is_stage_track:
			xf = _track_builder.get_sample_transform(idx - 1)
		else:
			# On the main road, face along it instead of pointing back into
			# the guardrail. Keep the saved pose for side roads and underpasses.
			var offset := global_position - _track_builder.get_sample_pos(idx)
			if absf(offset.y) < 1.5 and offset.length() <= _track_builder.get_sample_half_width(idx) + 2.0:
				var reverse := _track_builder.get_sample_fwd(idx).dot(-_safe_pose.basis.z) < -0.1
				xf = _track_builder.get_sample_transform(idx + 1 if reverse else idx - 1)
				if reverse:
					xf.basis = xf.basis.rotated(Vector3.UP, PI)
	reset_to_transform(xf)
	wreck_protection = WRECK_PROTECTION_SEC


func apply_car_collision_impulse(
	dv: Vector3, closing: float, emit_feedback: bool = true, contact := Vector3.INF
) -> void:
	if ignores_car_contacts():
		return
	var fwd := get_forward_dir()
	var right := get_right_dir()
	var longitudinal := dv.dot(fwd)
	var lateral := dv.dot(right)
	_v_long += longitudinal
	_v_lat += lateral
	var world_si := fwd * _v_long + right * _v_lat
	velocity.x = world_si.x / WORLD_SPEED_DIVISOR
	velocity.z = world_si.z / WORLD_SPEED_DIVISOR
	var speed_si := sqrt(_v_long * _v_long + _v_lat * _v_lat)
	current_speed_mps = speed_si / WORLD_SPEED_DIVISOR
	displayed_kmh = speed_si * 3.6
	if emit_feedback and closing > 2.2 and not dv.is_zero_approx():
		flight.active = false
		_take_impact(closing, dv.normalized(), false, _impact_cooldown <= 0.0, contact)
		if wreck != null:
			return
	if emit_feedback and closing > 2.2 and _impact_cooldown <= 0.0:
		_impact_cooldown = 0.16
		impact_pulse = clampf(closing / 24.0, 0.10, 0.95)
		_body_rate.x += clampf(longitudinal * 0.065, -0.55, 0.55)
		_body_rate.z += clampf(lateral * 0.08, -0.60, 0.60)
		impact_occurred.emit(impact_pulse)
		if _drift_active and closing > _tw_drift_cancel_col:
			_drift_collision_cancel = true


func _resolve_contacts(delta: float, fwd: Vector3, pre_vel_si: Vector3) -> void:
	_wall_impact_cooldown = maxf(0.0, _wall_impact_cooldown - delta)
	var n_cols := get_slide_collision_count()
	var avg_n := Vector3.ZERO
	var best_n := Vector3.ZERO
	var best_contact := Vector3.INF
	var best_is_rail := false
	var best_approach := 0.0
	var wall_hits := 0
	for ci in range(n_cols):
		var c := get_slide_collision(ci)
		for hit in range(c.get_collision_count()):
			var cn := c.get_normal(hit)
			if absf(cn.y) >= 0.35:
				continue
			cn.y = 0.0
			if cn.length_squared() < 1e-6:
				continue
			cn = cn.normalized()
			var collider := c.get_collider(hit)
			if collider is ArcadeCar:
				continue
			var approach := -pre_vel_si.dot(cn)
			if approach > 0.01:
				wall_hits += 1
				avg_n += cn * approach
				if approach > best_approach:
					best_approach = approach
					best_n = cn
					best_contact = c.get_position(hit)
					best_is_rail = collider != null and collider.get_meta("surface_type", "") == "wall"

	var pre_speed_si := pre_vel_si.length()
	# Even one tick of throttle against a blocked nose must lose its inward
	# velocity, or the drivetrain accumulates speed while the body stands still.
	if wall_hits <= 0:
		_wall_scraping_prev = false
		if _wall_contact_timer > 0.0:
			var grace_w := clampf(_wall_contact_timer / 0.14, 0.0, 1.0)
			_wall_contact_timer = maxf(0.0, _wall_contact_timer - delta)
			# Smoothly tapered follow-through alignment right after a rail brush so heading never
			# freezes abruptly on micro-gaps between 5m curved wall segments. Skip if steering away
			# or actively drifting so light scrapes do not keep pulling the car straight.
			var right_now := get_right_dir()
			var steering_away := (-right_now * _steer_input).dot(_wall_last_n) > 0.12
			if not steering_away and not _drift_active and _v_long > 4.0 and _wall_last_tan.length_squared() > 0.5:
				if fwd.dot(_wall_last_n) < -0.02 and fwd.dot(_wall_last_tan) > 0.25:
					var tan_yaw_g := atan2(-_wall_last_tan.x, -_wall_last_tan.z)
					var yaw_err_g := wrapf(tan_yaw_g - _heading_rad, -PI, PI)
					var cap_g := 1.9 * grace_w
					var omega_g := clampf(yaw_err_g * 6.5 * grace_w, -cap_g, cap_g)
					var extra_g := omega_g - (_yaw_rate if (_yaw_rate * yaw_err_g > 0.0) else 0.0)
					if extra_g * yaw_err_g > 0.0:
						_heading_rad = wrapf(_heading_rad + extra_g * delta, -PI, PI)
					_yaw_rate = lerpf(_yaw_rate, omega_g * 0.65, 1.0 - exp(-12.0 * delta))
		return

	var raw_wall_n := avg_n.normalized() if avg_n.length_squared() > 1e-6 else best_n
	var approach_si := maxf(-pre_vel_si.dot(raw_wall_n), 0.0)
	if approach_si <= 0.01:
		return

	# Exponentially smooth wall normal for heading alignment across 5m segmented curve seams
	# while using raw_wall_n for velocity projection so velocity never points back into the wall.
	var continuing_rail := _wall_contact_timer > 0.0 and _wall_last_n.dot(raw_wall_n) > 0.70
	if continuing_rail:
		_wall_last_n = _wall_last_n.lerp(raw_wall_n, 1.0 - exp(-22.0 * delta)).normalized()
	else:
		_wall_last_n = raw_wall_n

	var sin_theta := clampf(approach_si / pre_speed_si, 0.0, 1.0)
	var wall_tan := Vector3(-raw_wall_n.z, 0.0, raw_wall_n.x)
	var v_tan := pre_vel_si.dot(wall_tan)
	if v_tan < 0.0:
		wall_tan = -wall_tan
		v_tan = -v_tan

	var align_tan := Vector3(-_wall_last_n.z, 0.0, _wall_last_n.x)
	if align_tan.dot(wall_tan) < 0.0:
		align_tan = -align_tan
	_wall_last_tan = align_tan

	# Trigger impact audio/camera feedback only on fresh hits or sharp high-energy slams,
	# never repeatedly during continuous smooth rail gliding.
	var fresh_hit := not continuing_rail
	# A flat wall can return either corner of the contact face. Centre a
	# square-on hit so it compresses both sides of the nose or tail.
	if absf(best_n.dot(fwd)) > 0.99:
		best_contact -= get_right_dir() * get_right_dir().dot(best_contact - global_position)
	if best_is_rail and not (controls_locked or on_start_grid or finish_auto_braking or ignores_car_contacts()):
		# The collision wall extends above the visible rail. Keep sparks at the body seam.
		var point := best_contact + best_n * 0.04
		point.y = global_position.y + clampf(point.y - global_position.y, 0.48, 0.76)
		var hit_speed := best_approach if fresh_hit or best_approach > 11.0 else 0.0
		sparks.contact(point, best_n, wall_tan, hit_speed, v_tan)
	_take_impact(best_approach, best_n, true, fresh_hit and _wall_impact_cooldown <= 0.0,
			best_contact, absf(v_tan))
	if wreck != null:
		return
	if _wall_impact_cooldown <= 0.0 and approach_si > 3.6 and (fresh_hit or approach_si > 11.0):
		var wall_intensity := clampf(approach_si / 26.0, 0.14, 1.0)
		impact_occurred.emit(wall_intensity)
		if approach_si > 7.0:
			impact_pulse = maxf(impact_pulse, clampf((approach_si - 4.0) / 24.0, 0.12, 0.80))
		_wall_impact_cooldown = 0.22
	# Exact NFS17 RaycastCar::OnCollision (`0x10f514..0x10f5d8`):
	# Only fresh contact (`0x3e9`) while actively drifting (`car+0x140`) with normal closing
	# speed > DriftCancelCollisionForce (15.0 m/s = 54 km/h) triggers drift exit; continuing
	# guardrail scrapes do not cancel drift.
	if fresh_hit and _drift_active and approach_si > _tw_drift_cancel_col:
		_drift_collision_cancel = true
	var keeping_drift := _drift_active and not _drift_collision_cancel
	_wall_scraping_prev = true
	_wall_contact_timer = 0.14

	var scrape_drag_si := lerpf(1.2, 3.4, clampf(sin_theta / 0.6, 0.0, 1.0))
	var crush_mult := lerpf(1.0, 0.35, smoothstep(0.78, 0.97, sin_theta))
	var keep_speed := maxf(v_tan * crush_mult - scrape_drag_si * delta, 0.0)

	# Zero artificial rebound on shallow/medium scrapes (sin_theta <= 0.42, ~25 deg):
	# eliminates the 8-15 Hz bounce -> detach -> re-hit sawtooth loop completely.
	# Fade out restitution at walking speed so sustained throttle can't
	# repeatedly push the car off the rail and back into it.
	var bounce_t := smoothstep(0.42, 0.85, sin_theta) * smoothstep(0.5, 1.5, approach_si)
	var bounce_si := clampf(approach_si * 0.14 * bounce_t, 0.0, 2.0)

	# Smooth rate-limited heading alignment toward the smoothed wall tangent (no single-frame
	# +5..7.5 deg snaps, zero spin-out kick). While actively drifting through a light scrape
	# (below DriftCancelCollisionForce), soften alignment & yaw damping so the rail guides the
	# car without abruptly erasing slip angle.
	if _v_long > 3.5 and sin_theta < 0.82 and fwd.dot(_wall_last_n) < -0.015 and fwd.dot(align_tan) > 0.20:
		var tan_yaw := atan2(-align_tan.x, -align_tan.z)
		var yaw_err := wrapf(tan_yaw - _heading_rad, -PI, PI)
		var max_align_rad_s := lerpf(1.9, 2.9, clampf(sin_theta / 0.65, 0.0, 1.0))
		var align_gain := 4.0 if keeping_drift else 7.2
		if keeping_drift:
			max_align_rad_s *= 0.45
		var align_omega := clampf(yaw_err * align_gain, -max_align_rad_s, max_align_rad_s)
		var already_omega := _yaw_rate if (_yaw_rate * yaw_err > 0.0) else 0.0
		var extra_omega := align_omega - already_omega
		if extra_omega * yaw_err > 0.0:
			_heading_rad = wrapf(_heading_rad + extra_omega * delta, -PI, PI)
		# Keep angular velocity continuous with alignment while damping rotation into the wall.
		if _yaw_rate * yaw_err < 0.0:
			_yaw_rate *= 0.60 if keeping_drift else 0.25
		var yaw_lerp_rate := 10.0 if keeping_drift else 18.0
		_yaw_rate = lerpf(_yaw_rate, align_omega * 0.72, 1.0 - exp(-yaw_lerp_rate * delta))
	else:
		var rail_yaw_damp := 5.0 if keeping_drift else 12.0
		_yaw_rate *= exp(-rail_yaw_damp * delta)

	var out_vel_si := wall_tan * keep_speed + raw_wall_n * bounce_si
	var post_fwd := get_forward_dir()
	var post_right := get_right_dir()
	_v_long = out_vel_si.dot(post_fwd)
	_v_lat = out_vel_si.dot(post_right)
	velocity.x = out_vel_si.x / WORLD_SPEED_DIVISOR
	velocity.z = out_vel_si.z / WORLD_SPEED_DIVISOR


# Heights are relative to the chassis origin. The player gets one probe per
# hub. AI and models without four distinct wheels use the contact plane.
func _sample_suspension() -> Vector3:
	_pit_pose = Vector3.ZERO
	if not is_on_floor():
		for wr in _wheel_rigs:
			wr["road_y"] = -0.08
			wr["pit_contact"] = Vector3.INF
			wr["pit_dip"] = 0.0
		return Vector3.ZERO
	var n := global_transform.basis.inverse() * get_floor_normal()
	var pitch := clampf(atan2(n.z, n.y), -0.31, 0.31)
	var roll := clampf(atan2(-n.x, n.y), -0.21, 0.21)
	var probe := is_player and _wheel_rigs.size() == 4
	var pit := (
		_track_builder.potholes.nearby(global_position, 6.0) if probe and _track_builder != null else null
	)
	var space := get_world_3d().direct_space_state
	var height_sum := 0.0
	for wr in _wheel_rigs:
		var hub: Vector3 = wr["hub"]
		var h := hub.x * tan(roll) - hub.z * tan(pitch)
		if probe:
			var point := to_global(Vector3(hub.x, 0.0, hub.z))
			_wheel_ray.from = point + Vector3.UP * 0.65
			_wheel_ray.to = point - Vector3.UP * 0.85
			var hit := space.intersect_ray(_wheel_ray)
			var grounded: bool = not hit.is_empty() and hit.normal.y > 0.65 and not hit.collider is ArcadeCar
			if grounded:
				h = hit.position.y - point.y
			if pit != null and grounded and hit.collider.get_meta("surface_type", "") == pit.surface:
				var contact: Vector3 = hit.position
				var last: Vector3 = wr.pit_contact
				var dip := pit.wheel_dip(last if last.is_finite() else contact, contact)
				# A short impulse keeps a single-tick crossing perceptible at speed.
				# At rest the wheel settles without retriggering the spring.
				var onset := maxf(0.0, dip - float(wr.pit_dip)) * smoothstep(1.0, 14.0, current_speed_mps)
				_body_rate += Vector3(signf(hub.z) * 3.4, -4.0, -signf(hub.x) * 5.0) * onset
				wr.pit_contact = contact
				wr.pit_dip = dip
			elif wr.pit_contact != Vector3.INF:
				wr.pit_contact = Vector3.INF
				wr.pit_dip = 0.0
		wr["road_y"] = h
		height_sum += h
	if not probe:
		return Vector3(pitch, 0.0, roll)
	# Wheel order is FL, FR, RL, RR. Average both axles to reject seam normals.
	var fl: Dictionary = _wheel_rigs[0]
	var fr: Dictionary = _wheel_rigs[1]
	var rl: Dictionary = _wheel_rigs[2]
	var rr: Dictionary = _wheel_rigs[3]
	var wheelbase := maxf(rl.hub.z - fl.hub.z, 1.0)
	var track := maxf(fr.hub.x - fl.hub.x, 1.0)
	pitch = atan((fl.road_y + fr.road_y - rl.road_y - rr.road_y) / (2.0 * wheelbase))
	roll = atan((fr.road_y + rr.road_y - fl.road_y - rl.road_y) / (2.0 * track))
	if pit != null:
		_pit_pose.x = (rl.pit_dip + rr.pit_dip - fl.pit_dip - fr.pit_dip) / (2.0 * wheelbase)
		_pit_pose.z = (fl.pit_dip + rl.pit_dip - fr.pit_dip - rr.pit_dip) / (2.0 * track)
		for wr in _wheel_rigs:
			wr.road_y -= wr.pit_dip
			_pit_pose.y -= wr.pit_dip * 0.25
	return Vector3(clampf(pitch, -0.31, 0.31), clampf(height_sum * 0.25, -0.06, 0.06), clampf(roll, -0.21, 0.21))


func _update_visuals(delta: float, steer: float, braking: bool, slip_deg: float) -> void:
	if _visual_pivot == null:
		return
	var goal := _sample_suspension()
	if is_on_floor():
		_ground_pitch_rad = lerpf(_ground_pitch_rad, goal.x, 1.0 - exp(-14.0 * delta))
	else:
		_ground_pitch_rad = lerpf(_ground_pitch_rad, 0.0, 1.0 - exp(-2.0 * delta))
		if flight.active:
			goal.x = clampf(atan2(velocity.y, maxf(current_speed_mps, 1.0)) * 0.55, -0.115, 0.16)
	# Potholes affect only the visual rig. Keep slope lookahead on the real road.
	goal += _pit_pose
	# NFS17 ChassisPitchDamping (0.70) & ChassisRollDamping (0.85-0.95): taut, planted supercar
	# body motion with critically damped suspension and zero artificial engine vibration jitter.
	_smooth_accel_si = lerpf(_smooth_accel_si, _forward_accel_si, 1.0 - exp(-10.0 * delta))
	var pitch_scale := lerpf(1.0, 0.55, _tw_chassis_pitch_damping)
	goal.x += clampf(_smooth_accel_si * 0.0028 * pitch_scale, -0.032, 0.026)
	goal.y -= 0.011 * launch_pulse
	var speed_norm := clampf(current_speed_mps / 30.0, 0.0, 1.0)
	var roll_scale := lerpf(1.0, 0.35, _chassis_roll_damping)
	goal.z += (-steer * 0.055 * speed_norm - clampf(_v_lat / 18.0, -0.45, 0.45) * 0.036) * roll_scale

	# Start-grid eager launch-control body dynamics: brake-stand squat, longitudinal engine torque
	# rock, subtle forward lunge against held brakes, and crisp redline tremor (zero collider drift).
	var grid_staging := on_start_grid and controls_locked
	var target_lunge_z := 0.0
	var grid_vibe_y := 0.0
	var grid_vibe_roll := 0.0
	if grid_staging:
		var d_th := current_throttle - _grid_prev_throttle
		if d_th > 0.015:
			_body_rate.x += d_th * 1.72
			_body_rate.z -= d_th * 1.05
			_grid_lunge_vel -= d_th * 1.18
		elif d_th < -0.015:
			_body_rate.x += d_th * 0.96
			_body_rate.z -= d_th * 0.50
			_grid_lunge_vel -= d_th * 0.48

		var hold_load := clampf(current_throttle * (0.42 + 0.58 * rpm_ratio), 0.0, 1.0)
		var strain_wave := sin(_grid_time * (12.5 + _grid_phase_seed * 3.5))
		var lim_pulse := grid_rev_limiter * (0.65 * sin(_grid_time * (28.0 + _grid_phase_seed * 6.0)) + 0.35 * strain_wave)
		goal.x += hold_load * 0.040 + 0.0085 * lim_pulse
		goal.y -= hold_load * 0.020
		goal.z -= hold_load * 0.016 + 0.0060 * lim_pulse
		target_lunge_z = -(hold_load * 0.125 + 0.022 * lim_pulse)

		var vibe_amp := clampf((rpm_ratio - 0.30) / 0.70, 0.0, 1.0) * (0.0026 + 0.0024 * grid_rev_limiter)
		var vibe_ph := _grid_time * (48.0 + _grid_phase_seed * 14.0)
		grid_vibe_y = sin(vibe_ph) * vibe_amp
		grid_vibe_roll = cos(vibe_ph * 0.73) * vibe_amp * 1.45

	# Critically/over-damped suspension spring (zeta ~ 1.08): smooth response, zero ringing.
	var steps := maxi(1, ceili(delta * 120.0))
	var dt := delta / steps
	for i in range(steps):
		var stiff := Vector3(121.0, 144.0, 121.0)
		var damp := Vector3(24.0, 26.0, 24.0)
		_body_rate += ((goal - _body_pose) * stiff - _body_rate * damp) * dt
		_body_pose += _body_rate * dt
		_grid_lunge_vel += ((target_lunge_z - _grid_lunge_z) * 145.0 - _grid_lunge_vel * 22.0) * dt
		_grid_lunge_z += _grid_lunge_vel * dt
	_body_pose.y = clampf(_body_pose.y, -0.08, 0.08)
	_grid_lunge_z = clampf(_grid_lunge_z, -0.16, 0.04)
	_visual_pivot.position.y = _body_pose.y + grid_vibe_y
	_visual_pivot.position.z = _grid_lunge_z
	_visual_pivot.rotation = Vector3(_body_pose.x, 0.0, _body_pose.z + grid_vibe_roll)

	var target_tunnel_lf := 1.0 if _in_tunnel else 0.0
	if absf(_tunnel_light_factor - target_tunnel_lf) > 0.001:
		_tunnel_light_factor = move_toward(_tunnel_light_factor, target_tunnel_lf, delta * 3.8)
	var eff_lf := maxf(_ambient_lights_factor, _tunnel_light_factor)
	var reversing_now := (not grid_staging) and (current_gear < 0 or _is_reversing)
	if is_inside_tree():
		_sync_car_lights(eff_lf, braking, reversing_now)

	# Player wheels follow the tire solver. Only AI uses cosmetic counter-steer.
	# + NFS17 launch wheelspin (extra rear angular velocity during standing-start bite & final pre-GO strain).
	if not _wheel_rigs.is_empty():
		var world_v_long := _v_long / WORLD_SPEED_DIVISOR
		var vis_steer_rad := last_steer_rad
		if not is_player:
			var counter_deg := clampf(-slip_deg, -_max_steer_angle_deg, _max_steer_angle_deg)
			vis_steer_rad = lerpf(last_steer_rad, deg_to_rad(counter_deg), drift_factor)
		var wheel_blend := 1.0 - exp(-26.0 * delta)
		var extra_rear_spin := 0.0
		if grid_staging and _grid_pre_spin > 0.02:
			# Pulsing tire creep against held brakes right before GO!
			var creep_wave := 0.45 + 0.55 * maxf(sin(_grid_time * 18.0 + _grid_phase_seed * TAU), 0.0)
			extra_rear_spin = _grid_pre_spin * creep_wave * 9.5
		elif launch_wheelspin > 0.02:
			extra_rear_spin = launch_wheelspin * 28.0
		for wr in _wheel_rigs:
			var hub: Vector3 = wr["hub"]
			var raw_travel := clampf(wr.road_y - (_visual_pivot.transform * hub).y + hub.y, -0.055, 0.065)
			var smooth_travel := lerpf(float(wr.get("smooth_travel", 0.0)), raw_travel, wheel_blend)
			wr["smooth_travel"] = smooth_travel
			(wr["steer_pivot"] as Node3D).position = hub + Vector3.UP * smooth_travel
			var rad := maxf(float(wr["radius"]), 0.22)
			var spin_p: Node3D = wr["spin_pivot"] as Node3D
			var is_front := bool(wr["is_front"])
			var spin_step := (world_v_long * delta / rad) + (0.0 if is_front else extra_rear_spin * delta)
			spin_p.rotation.x = fmod(spin_p.rotation.x - spin_step, TAU)
			if is_front:
				(wr["steer_pivot"] as Node3D).rotation.y = vis_steer_rad

	var show_nitro := boost_power > 0.0
	var show_backfire := (not show_nitro) and backfire_flash > 0.02
	for flame in _nitro_flames:
		flame.visible = show_nitro or show_backfire
	if show_nitro:
		_jet_phase = fmod(_jet_phase + delta * 42.0, TAU * 100.0)
		# Short, wider ignition pulse followed by a steadier stream at speed.
		var jet_length := 0.86 + 0.50 * speed_norm + 0.32 * boost_kick
		_jet_material.set_shader_parameter("kick", boost_kick)
		_jet_material.set_shader_parameter("is_backfire", false)
		_jet_material.set_shader_parameter("power", boost_power)
		_jet_material.set_shader_parameter("phase", _jet_phase)
		_jet_material.set_shader_parameter("jet_length", maxf(0.12, jet_length * boost_power))
	elif show_backfire:
		_jet_phase = fmod(_jet_phase + delta * 68.0, TAU * 100.0)
		var pop_len := lerpf(0.24, 0.56, backfire_flash) + 0.04 * sin(_jet_phase)
		_jet_material.set_shader_parameter("is_backfire", true)
		_jet_material.set_shader_parameter("power", clampf(backfire_flash * 1.15, 0.0, 1.0))
		_jet_material.set_shader_parameter("phase", _jet_phase)
		_jet_material.set_shader_parameter("jet_length", pop_len)

func _update_launch_smoke(delta: float) -> void:
	if not _launch_smoke_allowed or _smoke_trail == null:
		return
	# Keep the last puffs moving after throttle release and across GO.
	if _smoke_trail.visible:
		_smoke_trail.advance_time(delta)
	var exhaust := on_start_grid and controls_locked
	var strength := launch_wheelspin
	if exhaust:
		# Ignore idle revs. Respond to the engine even before the tires start to spin.
		strength = smoothstep(0.70, 0.90, current_throttle) * smoothstep(0.55, 0.82, rpm_ratio)
	if strength <= 0.08 or not is_on_floor():
		return
	if not is_player:
		var cam := get_viewport().get_camera_3d()
		if cam != null and global_position.distance_squared_to(cam.global_position) > 4200.0:
			return

	var xf := get_global_transform_interpolated()
	var left: Vector3
	var right: Vector3
	if exhaust:
		# Use the same model-specific outlets and body motion as the backfire jets.
		var body := xf * _visual_pivot.transform
		left = body * _nitro_flames[0].position
		right = body * _nitro_flames[1].position
	else:
		left = xf * (_rear_spray_local_l + Vector3(0.0, 0.01, 0.04))
		right = xf * (_rear_spray_local_r + Vector3(0.0, 0.01, 0.04))
	var tail := 0.30 * _lights_factor + (0.72 if _brake_active_state else 0.0)
	_smoke_trail.emit_launch_smoke(
		delta, left, right, xf.basis.z, get_floor_normal(), strength,
		clampf(tail, 0.0, 1.0), _rain_wetness, exhaust
	)


func _process(delta: float) -> void:
	_update_launch_smoke(delta)

	if _spray_trail == null:
		return
	if _rain_wetness <= 0.05 and not _spray_trail.visible:
		return
	_spray_trail.advance_time(delta)
	var want_spray := (
		_spray_allowed
		and _rain_wetness > 0.05
		and not _in_tunnel_spray_dry
		and is_on_floor()
		and _v_long > 5.0
		and displayed_kmh > 22.0
	)
	if not want_spray:
		_spray_trail.break_trail()
		return
	if not is_player:
		var cam := get_viewport().get_camera_3d()
		if cam != null and global_position.distance_squared_to(cam.global_position) > 4900.0:
			_spray_trail.break_trail()
			return
	var xf := get_global_transform_interpolated()
	var left_w := xf * _rear_spray_local_l
	var right_w := xf * _rear_spray_local_r
	var car_right := xf.basis.x.normalized()
	var road_up := get_floor_normal() if is_on_floor() else Vector3.UP
	var vel_dir := get_world_velocity_dir()
	var tail_lit := 0.35 * _lights_factor + (0.65 if _brake_active_state else 0.0)
	_spray_trail.emit_rear_wheels(
		left_w,
		right_w,
		car_right,
		road_up,
		vel_dir,
		displayed_kmh,
		_rain_wetness,
		drift_factor,
		clampf(tail_lit, 0.0, 1.0)
	)


func _update_ground_surface(delta: float) -> void:
	var query_interval := 3 if is_player else 10
	_surf_query_tick = (_surf_query_tick + 1) % query_interval
	if _surf_query_tick == 0 and _track_builder != null:
		_in_tunnel = _track_builder.is_position_in_tunnel(global_position, _track_hint_idx)
	elif _track_builder == null:
		_in_tunnel = false
	_in_tunnel_spray_dry = _in_tunnel and _rain_wetness > 0.05
	if is_on_floor() and _surf_query_tick == 0 and get_world_3d() != null:
		var detected := ""
		var space := get_world_3d().direct_space_state
		var q := PhysicsRayQueryParameters3D.create(
			global_position + Vector3(0.0, 0.75, 0.0),
			global_position + Vector3(0.0, -1.45, 0.0)
		)
		q.collision_mask = 1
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
	_surf_extra_drag = lerpf(_surf_extra_drag, float(sp["extra_drag"]), blend)
	_surf_roll_decel = lerpf(_surf_roll_decel, float(sp["roll_decel"]), blend)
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
			"hub": hub_center,
			"road_y": 0.0,
			"pit_contact": Vector3.INF,
			"pit_dip": 0.0,
			"smooth_travel": 0.0,
			"steer_pivot": steer_pivot,
			"spin_pivot": spin_pivot,
			"radius": vis_radius,
			"is_front": ck == "FL" or ck == "FR",
		})


func _sync_car_lights(
	eff_lf: float, braking: bool, reversing: bool, force: bool = false
) -> void:
	var lf := clampf(eff_lf, 0.0, 1.0)
	var lf_changed := absf(_last_synced_lf - lf) >= 0.015
	if (
		not force
		and _lights_state_initialized
		and not lf_changed
		and _brake_active_state == braking
		and _reverse_active_state == reversing
	):
		return
	_lights_state_initialized = true
	_brake_active_state = braking
	_reverse_active_state = reversing
	_lights_factor = lf
	_is_night_mode = lf >= 0.35

	if force or lf_changed:
		_last_synced_lf = lf
		var show_fx := lf > 0.03
		if _night_fx_root != null and is_instance_valid(_night_fx_root):
			_night_fx_root.visible = show_fx
		if _night_front_flare_mat != null:
			_night_front_flare_mat.set_shader_parameter("intensity", lf)
		for spot in _headlights:
			if is_instance_valid(spot):
				_set_headlight(spot, lf)

	if _light_controller != null:
		_light_controller.update(lf, braking, reversing, force)
