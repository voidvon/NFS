class_name ChaseCamera
extends Camera3D

const BUMPER_MARGIN := 0.035  # Screen height reserved below the estimated bumper.
const DOWNHILL_PITCH_PERCENT: float = 1.08
const DOWNHILL_PITCH_MIN_RAD: float = -0.314159  # -18 deg cap for steep mountain grades
const UPHILL_PITCH_MAX_RAD: float = 0.191986  # +11 deg cap for steep climbs
const DOWNHILL_EXTRA_LIFT_M: float = 0.28  # Extra chase height at -10 deg grade so roof clears road
const DOWNHILL_EXTRA_LIFT_MAX_M: float = 0.38
const DOWNHILL_PITCH_RESPONSE_MULT: float = 1.40

var target: ArcadeCar
var view_mode: int = 0

var _presets: Array[Dictionary] = []
var _cfg: Dictionary = {}

var _cam_yaw: float = 0.0
var _smooth_anchor_y: float = 0.0
var _prev_anchor_y: float = 0.0
var _smooth_anchor_vy: float = 0.0
var _smooth_pitch: float = 0.0
var _smooth_lat: float = 0.0
var _smooth_long_z: float = 0.0
var _target_long_z: float = 0.0
var _smooth_nitro_z: float = 0.0
var _airflow := NitroAirflow.new()
var _opponent_airflows: Array[NitroAirflow] = []
var _framing_back := 0.0
var _smooth_roll: float = 0.0
var _smooth_speed_frac_sq: float = 0.0
var scenic_weight := 0.0
var _smooth_fov: float = 50.0
var _smooth_grid_tension: float = 0.0
var _was_shifting: bool = false
var _reverse_timer: float = 0.0
var _probe_ray := PhysicsRayQueryParameters3D.new()
# NFS17 CameraShakeEffect (`0x92aa0..0x93360`): Hermite-eased waypoint shake (ONLY on Nitro & Impact)
var _shake_elapsed: float = 0.0
var _shake_duration: float = 0.065
var _shake_from: Vector2 = Vector2.ZERO
var _shake_to: Vector2 = Vector2.ZERO
var _shake_rng := RandomNumberGenerator.new()
var _initialized: bool = false
var _wreck_mode := false

# Post-race hero close-up orbit state
var _finish_mode: bool = false
var _finish_time: float = 0.0
var _finish_side: float = 1.0
var _finish_from_hood: bool = false
var _finish_entry_pos_rel: Vector3 = Vector3.ZERO
var _finish_entry_look_rel: Vector3 = Vector3.ZERO
var _finish_entry_fov: float = 56.0
var _finish_panel_open: bool = false
var _finish_panel_blend: float = 0.0
var _finish_smooth_yaw: float = 0.0
var _finish_smooth_pos: Vector3 = Vector3.ZERO
var _finish_smooth_look: Vector3 = Vector3.ZERO
var _finish_orbit_phase: float = 0.0


func _ready() -> void:
	# Run strictly AFTER ArcadeCar._physics_process (0) and CarCollisionSolver (5)
	# so camera never trails by 1 extra tick.
	process_physics_priority = 10
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_ON
	_probe_ray.collision_mask = 1
	_shake_rng.seed = 0x17A5F017
	_airflow.multimesh = _make_streams(6)
	add_child(_airflow)
	_build_presets()
	view_mode = clampi(GameState.camera_view_mode, 0, maxi(_presets.size() - 1, 0))
	fov = float(_presets[view_mode]["fov_low"])
	_smooth_fov = fov
	near = 0.35
	far = 900.0


class NitroAirflow extends MultiMeshInstance3D:
	var car: ArcadeCar
	var travel := 0.0
	var flow_material := ShaderMaterial.new()

	func _init() -> void:
		name = "NitroAirflow"
		flow_material.shader = preload("res://shaders/nitro_airflow.gdshader")
		material_override = flow_material
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		top_level = true
		hide()

	func follow(delta: float, local_v: Vector2) -> void:
		# Follow the road after collision resolution, independent of camera shake.
		global_transform = Transform3D(
			Basis.from_euler(Vector3(car.get_road_pitch_rad(), car.get_heading_rad(), 0.0)),
			car.global_position
		)
		if not visible:
			travel = 0.0
			flow_material.set_shader_parameter("half_width", car.get_obb_half_extents().x)
			show()
			reset_physics_interpolation()
		var speed := local_v.length()
		travel += delta * (8.0 + speed * 0.36)
		var intensity := 0.55 + 0.45 * smoothstep(0.0, 55.0, speed) + 0.6 * car.boost_kick
		flow_material.set_shader_parameter("travel", travel)
		flow_material.set_shader_parameter("slip", clampf(local_v.x * 0.025, -0.35, 0.35))
		flow_material.set_shader_parameter("power", maxf(car.boost_power, car.flight.flow) * intensity)


static func _make_streams(count: int) -> MultiMesh:
	# One subdivided strip per stream, one instanced draw per active car.
	var strip := PlaneMesh.new()
	strip.subdivide_depth = 35
	var streams := MultiMesh.new()
	streams.transform_format = MultiMesh.TRANSFORM_3D
	streams.mesh = strip
	streams.instance_count = count
	for i in streams.instance_count:
		streams.set_instance_transform(i, Transform3D.IDENTITY)
	streams.custom_aabb = AABB(Vector3(-6.0, -1.0, -5.0), Vector3(12.0, 3.0, 12.0))
	return streams


func add_opponent_airflow(car: ArcadeCar) -> void:
	var flow := NitroAirflow.new()
	flow.car = car
	# Six flank streams plus eight local speed streaks in place of the player's HUD pass.
	flow.multimesh = _make_streams(14) if _opponent_airflows.is_empty() else _opponent_airflows[0].multimesh
	flow.flow_material.set_shader_parameter("opponent", true)
	flow.visibility_range_end = 110.0
	_opponent_airflows.append(flow)
	add_child(flow)


func _update_opponent_airflows(delta: float) -> void:
	for flow in _opponent_airflows:
		var car := flow.car
		if not is_instance_valid(car) or maxf(car.boost_power, car.flight.flow) <= 0.0 or car == target:
			flow.hide()
		else:
			flow.follow(delta, car.get_local_velocity_si())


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
			"back_low": lf_lo_z + 0.25,
			"back_high": lf_hi_z,
			"height_low": lf_lo_y + 0.20,
			"height_high": lf_hi_y,
			"look_at_low_y": la_lo_y,
			"look_at_high_y": la_hi_y,
			"fov_low": 50.0,
			"fov_high": 62.5,
			"lift_low": deg_to_rad(2.4),
			"lift_high": deg_to_rad(0.9),
			"accel_pull_scale": 0.20,
			"scenic_fov_add": 16.0,
			"scenic_back": lf_lo_z,
			"scenic_height": lf_lo_y,
			"fov_nitro": fov_nos,
			"tilt_deg": 1.8,
			"downhill_lift_scale": 1.0,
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
			"downhill_lift_scale": 0.75,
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
	_airflow.car = car
	if _presets.is_empty():
		_build_presets()
	_initialized = false
	snap_immediately()


func cycle_view() -> int:
	if _finish_mode or (is_instance_valid(target) and target.wreck != null):
		return view_mode
	view_mode = (view_mode + 1) % _presets.size()
	GameState.set_camera_view_mode(view_mode)
	if _initialized and target != null and is_instance_valid(target):
		var preset: Dictionary = _presets[view_mode]
		if bool(preset["is_hood"]):
			_airflow.hide()
		_smooth_pitch = _compute_goal_pitch(target.get_local_velocity_si().length(), bool(preset["is_hood"]))
		var pose := _compute_pose(preset, _cam_yaw, _smooth_lat, _smooth_long_z + _smooth_nitro_z, _smooth_speed_frac_sq)
		look_at_from_position(pose["pos"], pose["look"], Vector3.UP)
		_keep_bumper_in_frame(preset, 0.0)
		reset_physics_interpolation()
	return view_mode


func get_view_name() -> String:
	if _presets.is_empty():
		return "追尾"
	return str(_presets[view_mode]["name"])


## Project the direction of travel at the camera's smoothed road pitch. Limit
## lateral movement so the speed lines stay readable even in a broad drift.
func get_motion_center_uv() -> Vector2:
	var center := Vector2(0.5, 0.45)
	if _finish_mode or not is_instance_valid(target):
		return center
	var direction := target.get_world_velocity_dir()
	direction.y = tan(_smooth_pitch)
	if direction.dot(-global_basis.z) < 0.4:
		return center
	var point := unproject_position(global_position + direction * 100.0)
	var uv := point / get_viewport().get_visible_rect().size
	return uv.clamp(Vector2(0.43, 0.36), Vector2(0.57, 0.52))


func snap_immediately() -> void:
	_airflow.hide()
	# A restart can move the entire grid before the next physics tick.
	_update_opponent_airflows(0.0)
	if target == null or not is_instance_valid(target):
		return
	_wreck_mode = false
	if _presets.is_empty():
		_build_presets()
	var preset: Dictionary = _presets[view_mode]
	_cam_yaw = target.get_heading_rad()
	_smooth_anchor_y = target.get_camera_anchor().y
	_prev_anchor_y = _smooth_anchor_y
	_smooth_anchor_vy = 0.0
	_smooth_pitch = _compute_goal_pitch(0.0, bool(preset["is_hood"]))
	_smooth_lat = 0.0
	_smooth_long_z = 0.0
	_target_long_z = 0.0
	_smooth_nitro_z = 0.0
	_smooth_roll = 0.0
	_smooth_speed_frac_sq = 0.0
	_smooth_grid_tension = 0.0
	_was_shifting = false
	_reverse_timer = 0.0
	_shake_elapsed = 0.0
	_shake_from = Vector2.ZERO
	_shake_to = Vector2.ZERO
	_smooth_fov = float(preset["fov_low"]) + scenic_weight * float(preset.get("scenic_fov_add", 0.0))
	fov = _smooth_fov
	var pose := _compute_pose(preset, _cam_yaw, 0.0, 0.0, 0.0)
	look_at_from_position(pose["pos"], pose["look"], Vector3.UP)
	_keep_bumper_in_frame(preset, 0.0)
	reset_physics_interpolation()
	_initialized = true


func enter_finish_closeup(preferred_side: float = 1.0) -> void:
	_airflow.hide()
	if target == null or not is_instance_valid(target):
		return
	if _presets.is_empty():
		_build_presets()
	var preset: Dictionary = _presets[view_mode]
	_wreck_mode = false
	_finish_from_hood = bool(preset.get("is_hood", false))
	_finish_side = 1.0 if preferred_side >= 0.0 else -1.0
	_finish_mode = true
	_finish_time = 0.0
	_finish_panel_open = false
	_finish_panel_blend = 0.0
	_finish_orbit_phase = 0.0
	_finish_smooth_yaw = target.get_heading_rad()
	_smooth_anchor_y = target.get_camera_anchor().y
	_prev_anchor_y = _smooth_anchor_y
	_smooth_anchor_vy = 0.0
	var origin := Vector3(target.global_position.x, _smooth_anchor_y, target.global_position.z)
	var cur_look := global_position + (-global_transform.basis.z) * 6.0
	_finish_entry_pos_rel = global_position - origin
	_finish_entry_look_rel = cur_look - origin
	_finish_entry_fov = fov
	if _finish_from_hood:
		# Cut cleanly to an exterior low rear-quarter close-up instead of sweeping through the cabin.
		var init_pose := _compute_finish_pose(0.0, 0.0, 0.0)
		_finish_smooth_pos = init_pose["pos"] as Vector3
		_finish_smooth_look = init_pose["look"] as Vector3
		_smooth_fov = 46.0
		fov = _smooth_fov
		look_at_from_position(_finish_smooth_pos, _finish_smooth_look, Vector3.UP)
		reset_physics_interpolation()
	else:
		_finish_smooth_pos = global_position
		_finish_smooth_look = cur_look


func set_finish_panel_open(opened: bool) -> void:
	_finish_panel_open = opened


func exit_finish_closeup() -> void:
	_finish_mode = false
	_finish_time = 0.0
	_finish_panel_open = false
	_finish_panel_blend = 0.0
	_finish_orbit_phase = 0.0


func is_finish_closeup() -> bool:
	return _finish_mode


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


func _sample_nfs17_shake(delta: float, is_hood: bool) -> Vector3:
	# NFS17 CameraShakeEffect (`0x92aa0..0x93360`): zero shake during normal driving;
	# smooth cubic-Hermite eased micro-shake on active Nitro, collisions, and start-grid high-RPM staging.
	var nitro_amp := target.boost_power * 0.0055
	var impact_amp := target.impact_pulse * 0.055
	var grid_amp := 0.0
	if target.on_start_grid and target.controls_locked:
		var high_rev := clampf((target.rpm_ratio - 0.58) / 0.42, 0.0, 1.0)
		grid_amp = high_rev * 0.0014 + target.grid_rev_limiter * 0.0012
	var amp := maxf(maxf(nitro_amp, impact_amp), grid_amp)
	if is_hood:
		amp *= 0.25
	if amp < 0.0002:
		_shake_elapsed = 0.0
		_shake_from = _shake_from.lerp(Vector2.ZERO, 1.0 - exp(-20.0 * delta))
		_shake_to = Vector2.ZERO
		if _shake_from.length_squared() < 1e-8:
			return Vector3.ZERO
		return target.get_right_dir() * _shake_from.x + Vector3.UP * _shake_from.y

	_shake_elapsed += delta
	if _shake_elapsed >= _shake_duration:
		_shake_elapsed = fmod(_shake_elapsed, _shake_duration)
		_shake_from = _shake_to
		_shake_duration = 0.048 if impact_amp > nitro_amp else 0.070
		var ang := _shake_rng.randf_range(0.0, TAU)
		var r := _shake_rng.randf_range(0.45, 1.0) * amp
		_shake_to = Vector2(cos(ang) * r, sin(ang) * r * 0.65)
	var u := clampf(_shake_elapsed / maxf(_shake_duration, 0.01), 0.0, 1.0)
	var h := u * u * (3.0 - 2.0 * u)
	var off := _shake_from.lerp(_shake_to, h)
	return target.get_right_dir() * off.x + Vector3.UP * off.y


func _sample_raycast_slope_lookahead(view_fwd: Vector3, local_slope: float) -> Dictionary:
	if target == null or target.get_world_3d() == null:
		return {"valid": false}
	var space := target.get_world_3d().direct_space_state
	if space == null:
		return {"valid": false}
	_probe_ray.exclude = [target.get_rid()]
	var origin := target.global_position
	var on_paved := target.current_surface_type in [
		"track_asphalt", "bridge_concrete", "runway_concrete", "city_asphalt", "curb"
	]
	var prev_y := origin.y
	var prev_d := 0.0
	var est_tan := clampf(tan(local_slope), -0.35, 0.35)
	var near_slope := local_slope
	var far_slope := local_slope
	var hits := 0
	var probe_dists := [12.0, 26.0]
	for pi in range(probe_dists.size()):
		var d: float = probe_dists[pi]
		var step_d := d - prev_d
		var pred_y := prev_y + est_tan * step_d
		var xz := origin + view_fwd * d
		_probe_ray.from = Vector3(xz.x, pred_y + 3.5, xz.z)
		_probe_ray.to = Vector3(xz.x, pred_y - maxf(6.5, step_d * 0.45), xz.z)
		var hit := space.intersect_ray(_probe_ray)
		if hit.is_empty():
			continue
		var col: Object = hit.get("collider")
		if col == null or col is ArcadeCar:
			continue
		var hit_n: Vector3 = hit.get("normal", Vector3.UP)
		if hit_n.y < 0.65:
			continue
		var st := str(col.get_meta("surface_type", ""))
		if st == "wall":
			continue
		var hit_pos: Vector3 = hit.get("position", xz)
		var chord := atan2(hit_pos.y - origin.y, d)
		# Ignore cliff/rock dropoffs when driving on paved mountain roads without spline coverage.
		if on_paved and st == "terrain" and absf(chord - local_slope) > deg_to_rad(14.0):
			continue
		if hits == 0:
			near_slope = chord
			far_slope = chord
		else:
			far_slope = chord
		est_tan = clampf((hit_pos.y - prev_y) / maxf(step_d, 1.0), -0.36, 0.36)
		prev_y = hit_pos.y
		prev_d = d
		hits += 1
	if hits == 0:
		return {"valid": false}
	return {"valid": true, "near_slope_rad": near_slope, "far_slope_rad": far_slope}


func _compute_goal_pitch(spd_si: float, is_hood: bool) -> float:
	# Hybrid NFS17 Pitch Look-Ahead (`0x957a0`) + Free Roam stage-network & terrain fallback:
	# - Looks ahead 0.75s (16..65m) on both main tracks and all 8 open mountain/branch routes.
	# - Falls back to local 4-wheel road pitch + chained raycast probes off-network.
	# - Asymmetric response: uphill preserves NFS17 0.60x framing; downhill tracks 1.08x so
	#   the camera lifts cleanly over the roof/spoiler on steep -10 deg Xiamen mountain descents.
	var car_fwd := target.get_forward_dir()
	var view_fwd := car_fwd
	if not is_hood:
		var cam_fwd := Vector3(-sin(_cam_yaw), 0.0, -cos(_cam_yaw))
		if cam_fwd.dot(car_fwd) < -0.35:
			view_fwd = -car_fwd
		elif spd_si > 4.0:
			var vel_xz := target.get_world_velocity_dir()
			vel_xz.y = 0.0
			if vel_xz.length_squared() > 0.01 and vel_xz.dot(car_fwd) > 0.25:
				view_fwd = vel_xz.normalized()

	var local_slope := target.get_road_pitch_rad()
	if view_fwd.dot(car_fwd) < 0.0:
		local_slope = -local_slope

	var look_near := clampf(spd_si * 0.32, 10.0, 24.0)
	var look_far := clampf(spd_si * 0.75, 16.0, 65.0)
	var eff_slope := local_slope
	var tb: HuandaoTrackBuilder = target.get_track_builder()
	var road_q: Dictionary = (
		tb.query_road_slope_lookahead(target.global_position, view_fwd, look_near, look_far, target.get_track_hint_idx())
		if tb != null
		else {"valid": false}
	)
	if bool(road_q.get("valid", false)):
		var near_s := float(road_q.get("near_slope_rad", local_slope))
		var far_s := float(road_q.get("far_slope_rad", near_s))
		var align_w := clampf((float(road_q.get("align_abs", 1.0)) - 0.25) / 0.55, 0.0, 1.0)
		var ahead_s := lerpf(near_s, far_s, 0.55)
		if near_s < -0.015 or far_s < -0.015:
			# Anticipate downhill crests early while keeping valley transitions smooth.
			var desc_s := minf(near_s, far_s)
			ahead_s = lerpf(ahead_s, desc_s, 0.60)
		if local_slope < -0.015:
			ahead_s = minf(ahead_s, lerpf(ahead_s, local_slope, 0.45))
		eff_slope = lerpf(local_slope, ahead_s, align_w)
	else:
		var ray_q := _sample_raycast_slope_lookahead(view_fwd, local_slope)
		if bool(ray_q.get("valid", false)):
			var near_r := float(ray_q.get("near_slope_rad", local_slope))
			var far_r := float(ray_q.get("far_slope_rad", near_r))
			var ahead_r := lerpf(near_r, far_r, 0.50)
			if near_r < -0.015 or far_r < -0.015:
				ahead_r = lerpf(ahead_r, minf(near_r, far_r), 0.55)
			eff_slope = lerpf(local_slope, ahead_r, 0.72)

	if is_hood:
		return clampf(eff_slope, deg_to_rad(-16.0), deg_to_rad(14.0))

	if eff_slope < 0.0:
		# Do not damp downhill pitch during Nitro: losing elevation at high speed would re-occlude the road.
		return clampf(eff_slope * DOWNHILL_PITCH_PERCENT, DOWNHILL_PITCH_MIN_RAD, 0.0)

	var pitch_pct := float(_cfg.get("pitch_percent", 0.60))
	if target.is_boosting:
		pitch_pct *= (1.0 - float(_cfg.get("nitro_pitch_damping", 0.20)))
	return clampf(eff_slope * pitch_pct, 0.0, UPHILL_PITCH_MAX_RAD)


func _update_nfs17_pitch(delta: float, spd_si: float, is_hood: bool) -> void:
	var goal_pitch := _compute_goal_pitch(spd_si, is_hood)
	var pitch_spd := float(_cfg.get("pitch_speed", 3.0))
	if is_hood:
		pitch_spd = maxf(pitch_spd * 2.2, 6.5)
	elif goal_pitch < _smooth_pitch:
		# Lift promptly when cresting into a downhill so the car never hides the drop ahead.
		pitch_spd *= DOWNHILL_PITCH_RESPONSE_MULT
	_smooth_pitch = lerpf(_smooth_pitch, goal_pitch, 1.0 - exp(-pitch_spd * delta))


func _enforce_camera_ground_clearance(cam_pos: Vector3, back_dist: float) -> Vector3:
	var min_y := _smooth_anchor_y - sin(maxf(_smooth_pitch, 0.0)) * back_dist + 0.55
	var out := cam_pos
	out.y = maxf(out.y, min_y)
	if target != null and target.get_world_3d() != null:
		var space := target.get_world_3d().direct_space_state
		if space != null and (_smooth_pitch > 0.03 or out.y < _smooth_anchor_y + 1.05):
			_probe_ray.exclude = [target.get_rid()]
			_probe_ray.from = Vector3(out.x, out.y + 1.6, out.z)
			_probe_ray.to = Vector3(out.x, out.y - 0.9, out.z)
			var hit := space.intersect_ray(_probe_ray)
			if not hit.is_empty():
				var col: Object = hit.get("collider")
				var hit_n: Vector3 = hit.get("normal", Vector3.UP)
				if col != null and not (col is ArcadeCar) and hit_n.y > 0.65 and str(col.get_meta("surface_type", "")) != "wall":
					out.y = maxf(out.y, (hit.get("position", out) as Vector3).y + 0.62)
	return out


func _physics_process(delta: float) -> void:
	# Opponents remain visible in hood view and while the player's camera changes mode.
	_update_opponent_airflows(delta)
	if target == null or not is_instance_valid(target):
		_airflow.hide()
		return
	if _presets.is_empty():
		_build_presets()
	if not _initialized:
		snap_immediately()
		return
	if _finish_mode:
		_update_finish_closeup(delta)
		return
	if target.wreck != null:
		_airflow.hide()
		_update_wreck_camera()
		return
	if _wreck_mode:
		snap_immediately()
		return

	var preset: Dictionary = _presets[view_mode]
	var is_hood := bool(preset["is_hood"])
	var local_v := target.get_local_velocity_si()  # x = lat m/s, y = fwd m/s
	var v_lat := local_v.x
	var v_fwd := local_v.y
	var spd_mag := local_v.length()
	if is_hood or maxf(target.boost_power, target.flight.flow) <= 0.0:
		_airflow.hide()
	else:
		_airflow.follow(delta, local_v)
	var max_kph := maxf(target.get_max_speed_kmh(), 240.0)
	var fov_max_frac := float(_cfg.get("fov_max_speed_fraction", 0.85))
	var norm_spd := clampf(target.displayed_kmh / max_kph, 0.0, 1.0)
	var t_spd := clampf(norm_spd / maxf(fov_max_frac, 0.1), 0.0, 1.0)
	var speed_frac_sq := t_spd * t_spd
	_smooth_speed_frac_sq = lerpf(_smooth_speed_frac_sq, speed_frac_sq, 1.0 - exp(-8.0 * delta))

	# Velocity-feedforward vertical anchor using measured smooth climb/descent rate:
	# zero steady-state lag on hills, immune to 1-frame post-slide velocity.y spikes.
	var anchor := target.get_camera_anchor()
	var meas_vy := clampf((anchor.y - _prev_anchor_y) / maxf(delta, 0.001), -12.0, 12.0)
	_prev_anchor_y = anchor.y
	_smooth_anchor_vy = lerpf(_smooth_anchor_vy, meas_vy, 1.0 - exp(-12.0 * delta))
	_smooth_anchor_y += _smooth_anchor_vy * delta
	_smooth_anchor_y = lerpf(_smooth_anchor_y, anchor.y, 1.0 - exp(-20.0 * delta))
	_smooth_anchor_y = clampf(_smooth_anchor_y, anchor.y - 0.30, anchor.y + 0.30)

	var grid_goal := 0.0
	if target.on_start_grid and target.controls_locked:
		grid_goal = clampf(target.launch_charge * 0.72 + target.rpm_ratio * 0.28, 0.0, 1.0)
	var grid_rate := 4.5 if grid_goal > _smooth_grid_tension else 10.5
	_smooth_grid_tension = lerpf(_smooth_grid_tension, grid_goal, 1.0 - exp(-grid_rate * delta))

	var launch_kick := target.launch_pulse * 0.52
	var shake_vec := _sample_nfs17_shake(delta, is_hood)
	var extra_fov := float(preset["fov_nitro"]) * target.boost_power - 1.8 * _smooth_grid_tension
	extra_fov += (launch_kick + target.boost_kick) * 3.8
	extra_fov += target.flight.flow * (1.0 - target.boost_power) * (2.0 if is_hood else 5.0)
	# Widen quickly on ignition, then settle into the preset's sustained FOV.
	# Keep the lower views gentler and leave the normal release filter intact.
	# Cap rapid re-presses at the normal peak of a full-power ignition.
	var surge := minf(target.boost_kick * target.boost_power, 0.62)
	extra_fov += surge * (2.5 if is_hood else 10.0)
	var fov_rate := 7.5 if is_hood else clampf(float(_cfg.get("fov_filter", 10.0)) * 0.65, 3.0, 12.0)
	fov_rate += surge * (20.0 if is_hood else 32.0)
	var fov_weight := 1.0 - exp(-fov_rate * delta)

	_update_nfs17_pitch(delta, spd_mag, is_hood)
	if is_hood:
		_cam_yaw = target.get_heading_rad()
		var roll_src := clampf(target.get_steer_visual() * 0.65, -1.0, 1.0) * t_spd
		_smooth_roll = lerpf(_smooth_roll, deg_to_rad(float(preset["tilt_deg"])) * roll_src, 1.0 - exp(-8.0 * delta))
		var pose_h := _compute_pose(preset, _cam_yaw, 0.0, 0.0, _smooth_speed_frac_sq)
		var pos_h: Vector3 = pose_h["pos"] + shake_vec
		look_at_from_position(pos_h, pose_h["look"], Vector3.UP)
		if absf(_smooth_roll) > 0.0005:
			global_transform.basis = global_transform.basis.rotated(-global_transform.basis.z, -_smooth_roll)
		var target_fov_h := lerpf(float(preset["fov_low"]), float(preset["fov_high"]), speed_frac_sq) + extra_fov
		_smooth_fov = lerpf(_smooth_fov, target_fov_h, fov_weight)
		fov = _smooth_fov
		return

	# 1. Follow the car and its travel direction. Road look-ahead only affects pitch.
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
		# Keep the bumper low under sustained throttle. Full boost keeps its original pull.
		acc_ext *= lerpf(float(preset.get("accel_pull_scale", 1.0)), 1.0, target.boost_power)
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

	# Peak with the FOV impulse instead of snapping backwards on the first tick.
	var extra_back := _smooth_long_z + _smooth_nitro_z + 0.22 * launch_kick + 0.52 * surge - 0.30 * _smooth_grid_tension
	var pose := _compute_pose(preset, _cam_yaw, _smooth_lat, extra_back, _smooth_speed_frac_sq)
	var raw_pos: Vector3 = (pose["pos"] as Vector3) - Vector3(0.0, 0.065 * _smooth_grid_tension, 0.0)
	var final_pos: Vector3 = _enforce_camera_ground_clearance(
		raw_pos, float(pose.get("back", 4.5))
	)
	var final_look: Vector3 = pose["look"]

	final_pos += shake_vec

	look_at_from_position(final_pos, final_look, Vector3.UP)
	if absf(_smooth_roll) > 0.0005:
		var view_fwd := -global_transform.basis.z
		global_transform.basis = global_transform.basis.rotated(view_fwd, -_smooth_roll)

	# 6. Speed-dependent lens with a separate transient ignition impulse.
	var target_fov := (
		lerpf(float(preset["fov_low"]), float(preset["fov_high"]), speed_frac_sq)
		+ extra_fov + scenic_weight * float(preset.get("scenic_fov_add", 0.0))
	)
	_smooth_fov = lerpf(_smooth_fov, target_fov, fov_weight)
	fov = _smooth_fov
	_keep_bumper_in_frame(preset, delta)


func _keep_bumper_in_frame(preset: Dictionary, delta: float) -> void:
	if not preset.has("lift_low"):
		return
	# In camera space, z - y / slope is the extra distance needed to fit
	# a point above the lower margin. Test the car's footprint at bumper
	# height, allowing for the rounded ends, with no mesh reads or raycasts.
	var slope := (1.0 - 2.0 * BUMPER_MARGIN) * tan(deg_to_rad(fov * 0.5))
	var plane := global_basis.z - global_basis.y / slope
	var body := Basis.from_euler(Vector3(target.get_road_pitch_rad(), target.get_heading_rad(), 0.0))
	var half := target.get_obb_half_extents()
	var centre := target.get_camera_anchor() + body.y * 0.18
	var distance := plane.dot(centre - global_position)
	distance += absf(plane.dot(body.z)) * half.y + absf(plane.dot(body.x)) * half.x * 0.52
	# Cover sudden braking immediately, release smoothly after the crest.
	var required := maxf(distance, 0.0)
	if delta <= 0.0 or required >= _framing_back:
		_framing_back = required
	else:
		_framing_back = lerpf(_framing_back, required, 1.0 - exp(-9.0 * delta))
	if _framing_back > 0.001:
		global_position += global_basis.z * _framing_back


func _compute_pose(
	preset: Dictionary, yaw_rad: float, lat_offset: float, extra_back: float, speed_frac_sq: float
) -> Dictionary:
	var raw_origin := target.global_position
	var origin := Vector3(raw_origin.x, _smooth_anchor_y, raw_origin.z)
	var cam_fwd := Vector3(-sin(yaw_rad), 0.0, -cos(yaw_rad))
	var cam_right := Vector3(cos(yaw_rad), 0.0, -sin(yaw_rad))
	var car_fwd := target.get_forward_dir()

	if bool(preset["is_hood"]):
		var height_h := lerpf(float(preset["height_low"]), float(preset["height_high"]), speed_frac_sq)
		var hood_pitch := clampf(_smooth_pitch, deg_to_rad(-16.0), deg_to_rad(14.0))
		var cp_h := cos(hood_pitch)
		var sp_h := sin(hood_pitch)
		var pitched_car_fwd := car_fwd * cp_h + Vector3.UP * sp_h
		var pitched_car_up := -car_fwd * sp_h + Vector3.UP * cp_h
		var pos_h := origin - pitched_car_fwd * float(preset["back_low"]) + pitched_car_up * height_h
		var look_h := origin + pitched_car_fwd * float(preset["look_ahead"]) + pitched_car_up * float(preset["look_height"])
		return {"pos": pos_h, "look": look_h, "back": 0.0}

	var back := lerpf(float(preset["back_low"]), float(preset["back_high"]), speed_frac_sq) + extra_back
	var height := lerpf(float(preset["height_low"]), float(preset["height_high"]), speed_frac_sq)
	var look_y := lerpf(float(preset["look_at_low_y"]), float(preset["look_at_high_y"]), speed_frac_sq)
	# Preserve the original framing of the tower crowns at Yanwu.
	if scenic_weight > 0.0 and preset.has("scenic_back"):
		back = lerpf(back, float(preset.scenic_back) + extra_back, scenic_weight)
		height = lerpf(height, float(preset.scenic_height), scenic_weight)
		look_y += 0.48 * scenic_weight
	var downhill_t := clampf(-_smooth_pitch / deg_to_rad(10.8), 0.0, DOWNHILL_EXTRA_LIFT_MAX_M / DOWNHILL_EXTRA_LIFT_M)
	var lift_scale := float(preset.get("downhill_lift_scale", 1.0))
	var eff_height := height + downhill_t * DOWNHILL_EXTRA_LIFT_M * lift_scale

	# True NFS17 3D quaternion pitch (`0x96a60`): rotate LookFrom around cam_right by `_smooth_pitch`,
	# and pitch LookAt with the road/car plane (`0x6f5970`) so downhill arcs lift cleanly over the roof.
	var cp := cos(_smooth_pitch)
	var sp := sin(_smooth_pitch)
	var pitched_fwd := cam_fwd * cp + Vector3.UP * sp
	var pitched_up := -cam_fwd * sp + Vector3.UP * cp
	var lat_from_sc := float(_cfg.get("lat_to_look_from_scale", 1.0))
	var lat_at_sc := float(_cfg.get("lat_to_look_at_scale", 1.0))
	var lat_vec := -cam_right * lat_offset

	var pos := origin - pitched_fwd * back + pitched_up * eff_height + lat_vec * lat_from_sc
	var look := origin + pitched_up * look_y + lat_vec * lat_at_sc
	if preset.has("lift_low"):
		# Aim higher without changing the road pitch, anchor or hood views.
		var speed := smoothstep(2.0, 70.0, target.displayed_kmh / 3.6)
		var lift := lerpf(float(preset.lift_low), float(preset.lift_high), speed)
		look = pos + (look - pos).rotated(cam_right, lift * (1.0 - scenic_weight))
	return {"pos": pos, "look": look, "back": back}


func _update_wreck_camera() -> void:
	var body := target.wreck
	var t := body.elapsed
	# Frame from the open side of the hit. Keep the horizon independent of
	# chassis rotation and follow the physical center, even when inverted.
	var focus := body.global_position
	var outward := body.normal.rotated(Vector3.UP, 0.54 + 0.14 * t)
	var distance := lerpf(10.0, 9.0, smoothstep(0.2, 3.5, t))
	var desired := focus + outward * distance + Vector3.UP * (1.4 + 0.25 * t)
	var pos := _resolve_camera_clearance(focus - Vector3.UP * 0.78, desired)
	# A vertical car can occupy nearly its full length in screen height.
	# Keep the lower caption clear even when a wall pushes the lens inward.
	var extent := target.get_obb_half_extents().y
	var framing := 2.0 * rad_to_deg(atan(1.78 * extent / maxf(pos.distance_to(focus), 0.1)))
	focus.y -= extent * 0.22
	var wobble := exp(-4.0 * t) * 0.12
	focus += Vector3(sin(41.0 * t), cos(34.0 * t), 0.0) * wobble
	fov = clampf(framing, 40.0, 85.0) + 5.0 * exp(-6.0 * t)
	look_at_from_position(pos, focus, Vector3.UP)
	if not _wreck_mode:
		_wreck_mode = true
		reset_physics_interpolation()


func _resolve_camera_clearance(car_origin: Vector3, desired_pos: Vector3) -> Vector3:
	var out := desired_pos
	if target == null or target.get_world_3d() == null:
		return out
	var space := target.get_world_3d().direct_space_state
	if space == null:
		return out

	_probe_ray.exclude = [target.get_rid()]

	# 1. Pull camera inward if a static guardrail, tunnel wall, or cliff lies between car and camera.
	var pivot := car_origin + Vector3(0.0, 0.78, 0.0)
	var to_cam := out - pivot
	var dist := to_cam.length()
	if dist > 0.5:
		var dir := to_cam / dist
		_probe_ray.from = pivot + dir * 0.65
		_probe_ray.to = out + dir * 0.25
		var wall_hit := space.intersect_ray(_probe_ray)
		if not wall_hit.is_empty():
			var col: Object = wall_hit.get("collider")
			if col != null and not (col is ArcadeCar):
				var hit_p: Vector3 = wall_hit.get("position", out)
				var safe_d := clampf(pivot.distance_to(hit_p) - 0.45, 2.75, dist)
				out = pivot + dir * safe_d

	# 2. Enforce clean ground clearance above road/terrain beneath camera.
	_probe_ray.from = Vector3(out.x, out.y + 1.8, out.z)
	_probe_ray.to = Vector3(out.x, out.y - 1.5, out.z)
	var g_hit := space.intersect_ray(_probe_ray)
	if not g_hit.is_empty():
		var gcol: Object = g_hit.get("collider")
		var gn: Vector3 = g_hit.get("normal", Vector3.UP)
		if gcol != null and not (gcol is ArcadeCar) and gn.y > 0.60 and str(gcol.get_meta("surface_type", "")) != "wall":
			out.y = maxf(out.y, (g_hit.get("position", out) as Vector3).y + 0.50)

	return out


func _compute_finish_pose(t_sec: float, orbit_phase: float, panel_blend: float) -> Dictionary:
	var raw_origin := target.global_position
	var origin := Vector3(raw_origin.x, _smooth_anchor_y, raw_origin.z)
	var car_fwd := Vector3(-sin(_finish_smooth_yaw), 0.0, -cos(_finish_smooth_yaw))
	var car_right := Vector3(cos(_finish_smooth_yaw), 0.0, -sin(_finish_smooth_yaw))

	# Smooth 3-act close-up sweep:
	# - Act 1 (0..2.35s): sweeps from rear-quarter -> tight low flank close-up (3.85m, 0.88m high)
	#   while car auto-brakes -> hero front-3/4 close-up (~130 deg, 4.40m).
	# - Act 2 (standstill hold & panel open): gentle showroom orbit around front-3/4,
	#   smoothly framing the car into the open right 60% of the screen beside FinishOverlay.
	var u_sweep := clampf(t_sec / 2.35, 0.0, 1.0)
	var ease_sweep := 1.0 - pow(1.0 - u_sweep, 2.6)
	var flank_bell := sin(u_sweep * PI)
	var drift_wave := sin(orbit_phase * 0.36) * 0.22 * smoothstep(1.85, 3.10, t_sec)
	var azim := lerpf(0.42, 2.26, ease_sweep) + drift_wave

	var base_radius := lerpf(4.78, 4.65, ease_sweep) - 0.34 * flank_bell
	var radius := lerpf(base_radius, 5.45, panel_blend)
	var base_height := lerpf(1.20, 1.14, ease_sweep) - 0.22 * flank_bell
	var height := lerpf(base_height, 1.24, panel_blend)

	var offset_dir := (-car_fwd * cos(azim) + car_right * (_finish_side * sin(azim))).normalized()
	var slope_rad := clampf(target.get_road_pitch_rad(), deg_to_rad(-14.0), deg_to_rad(14.0))
	var slope_dy := offset_dir.dot(car_fwd) * sin(slope_rad) * radius

	var desired_pos := origin + offset_dir * radius + Vector3(0.0, height + slope_dy, 0.0)
	var safe_pos := _resolve_camera_clearance(origin, desired_pos)

	var look_y := lerpf(0.64, 0.58, ease_sweep)
	var base_look := origin + car_fwd * (0.16 * ease_sweep) + Vector3(0.0, look_y, 0.0)
	if panel_blend > 0.001:
		var view_fwd_xz := base_look - safe_pos
		view_fwd_xz.y = 0.0
		if view_fwd_xz.length_squared() > 1e-4:
			var cam_right_xz := view_fwd_xz.normalized().cross(Vector3.UP).normalized()
			var vp_sz := get_viewport().get_visible_rect().size if get_viewport() != null else Vector2(1344.0, 756.0)
			var aspect := vp_sz.x / maxf(vp_sz.y, 1.0)
			var aspect_scale := clampf((aspect - 1.25) / 0.52, 0.28, 1.0)
			base_look -= cam_right_xz * (1.02 * aspect_scale * panel_blend)

	var roll_rad := deg_to_rad(1.65) * flank_bell * _finish_side * (1.0 - panel_blend)
	return {"pos": safe_pos, "look": base_look, "roll": roll_rad}


func _update_finish_closeup(delta: float) -> void:
	_finish_time += delta
	if _finish_time > 1.85:
		_finish_orbit_phase += delta

	var anchor := target.get_camera_anchor()
	var meas_vy := clampf((anchor.y - _prev_anchor_y) / maxf(delta, 0.001), -12.0, 12.0)
	_prev_anchor_y = anchor.y
	_smooth_anchor_vy = lerpf(_smooth_anchor_vy, meas_vy, 1.0 - exp(-12.0 * delta))
	_smooth_anchor_y += _smooth_anchor_vy * delta
	_smooth_anchor_y = lerpf(_smooth_anchor_y, anchor.y, 1.0 - exp(-18.0 * delta))
	_smooth_anchor_y = clampf(_smooth_anchor_y, anchor.y - 0.30, anchor.y + 0.30)

	_finish_smooth_yaw = lerp_angle(_finish_smooth_yaw, target.get_heading_rad(), 1.0 - exp(-5.5 * delta))
	var panel_goal := 1.0 if _finish_panel_open else 0.0
	_finish_panel_blend = lerpf(_finish_panel_blend, panel_goal, 1.0 - exp(-4.8 * delta))

	var pose := _compute_finish_pose(_finish_time, _finish_orbit_phase, _finish_panel_blend)
	var goal_pos: Vector3 = pose["pos"] as Vector3
	var goal_look: Vector3 = pose["look"] as Vector3
	var goal_roll: float = float(pose["roll"])

	var origin := Vector3(target.global_position.x, _smooth_anchor_y, target.global_position.z)
	if not _finish_from_hood and _finish_time < 0.58:
		var u_in := clampf(_finish_time / 0.58, 0.0, 1.0)
		var e_in := u_in * u_in * (3.0 - 2.0 * u_in)
		var entry_pos_now := origin + _finish_entry_pos_rel
		var entry_look_now := origin + _finish_entry_look_rel
		var cur_pos := entry_pos_now.lerp(goal_pos, e_in)
		var cur_look := entry_look_now.lerp(goal_look, e_in)
		_finish_smooth_pos = _resolve_camera_clearance(origin, cur_pos)
		_finish_smooth_look = cur_look
	else:
		var pos_k := 1.0 - exp(-9.5 * delta)
		var look_k := 1.0 - exp(-11.0 * delta)
		_finish_smooth_pos = _finish_smooth_pos.lerp(goal_pos, pos_k)
		_finish_smooth_look = _finish_smooth_look.lerp(goal_look, look_k)

	_smooth_roll = lerpf(_smooth_roll, goal_roll, 1.0 - exp(-6.0 * delta))
	look_at_from_position(_finish_smooth_pos, _finish_smooth_look, Vector3.UP)
	if absf(_smooth_roll) > 0.0005:
		var view_fwd := -global_transform.basis.z
		global_transform.basis = global_transform.basis.rotated(view_fwd, -_smooth_roll)

	var target_fov := lerpf(42.0, 44.0, _finish_panel_blend)
	_smooth_fov = lerpf(_smooth_fov, target_fov, 1.0 - exp(-5.2 * delta))
	fov = _smooth_fov
