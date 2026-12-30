extends RefCounted

# Separate from the drift controller's airborne timer: bumps and respawns never
# arm a jump. Only the normal CharacterBody3D sweep can confirm a landing.
const MIN_KMH := 100.0
const MIN_AIR := 0.22
const MAX_AIR := 1.65
const ROAD := [&"track_asphalt", &"bridge_concrete", &"runway_concrete", &"city_asphalt"]
var approaching := false
var active := false
var guided := false
var elapsed := 0.0
var earned := 0.0
var result_time := 0.0
var flow := 0.0
var _ground_time := 0.0
var _cooldown := 0.0
var _coast_time := 0.0
var _origin := Vector3.ZERO
var _ray := PhysicsRayQueryParameters3D.new()


func reset() -> void:
	approaching = false
	active = false
	guided = false
	elapsed = 0.0
	earned = 0.0
	result_time = 0.0
	flow = 0.0
	_ground_time = 0.0
	_cooldown = 0.0
	_coast_time = 0.0


func _road_at(space: PhysicsDirectSpaceState3D, point: Vector3, reach: float) -> Dictionary:
	_ray.collision_mask = 1
	_ray.from = point + Vector3.UP * reach
	_ray.to = point - Vector3.UP * reach
	var hit := space.intersect_ray(_ray)
	if hit.is_empty() or hit.normal.y < 0.95 or hit.collider.get_meta("surface_type", "") not in ROAD:
		return {}
	return hit


func _crest_speed(car: ArcadeCar, horizontal: Vector3, slope_vy: float) -> float:
	# Confirm a convex crest against the next piece of road. A kerb, isolated
	# step or missing deck must not turn into a jump.
	var speed := horizontal.length()
	if speed < 30.0 or slope_vy < speed * 0.04:
		return 0.0
	var space := car.get_world_3d().direct_space_state
	var direction := horizontal / speed
	var ahead := _road_at(space, car.global_position + direction * 5.0, 1.45)
	if ahead.is_empty():
		return 0.0
	var next_grade: float = -direction.dot(ahead.normal) / ahead.normal.y
	var separation := slope_vy - next_grade * speed
	if separation < 2.55 or separation < 0.065 * speed:
		return 0.0
	var rise: float = ahead.position.y - car.global_position.y
	# Wait until the break is within roughly two metres. Launching earlier
	# would let the uphill road catch the car before it clears the crest.
	if rise < next_grade * 5.0 - 0.15 or rise > next_grade * 5.0 + separation / speed * 2.2:
		return 0.0
	var behind := _road_at(space, car.global_position - direction * 4.0, 1.2)
	if behind.is_empty() or car.global_position.y - behind.position.y < 0.12:
		return 0.0
	var landing := _road_at(space, car.global_position + direction * 18.0, 4.0)
	if landing.is_empty() or absf(landing.position.y - ahead.position.y - next_grade * 13.0) > 1.6:
		return 0.0
	return minf(12.5, slope_vy + minf(1.75, separation * 0.32))


func before_move(car: ArcadeCar, dt: float, horizontal: Vector3, slope_vy: float) -> float:
	_cooldown = maxf(_cooldown - dt, 0.0)
	result_time = maxf(result_time - dt, 0.0)
	flow = move_toward(flow, 0.75 if active and guided else 0.0, dt * 4.5)
	_ground_time = _ground_time + dt if car.is_on_floor() else 0.0
	if car.controls_locked or car.finish_auto_braking or car.on_start_grid:
		reset()
		return 0.0
	approaching = false
	if active or _ground_time < 0.14 or _cooldown > 0.0 or car._v_long < 3.0:
		return 0.0
	if car.is_braking or car.is_drifting or car._wall_contact_timer > 0.0 or car._in_tunnel or car.current_surface_type not in ROAD:
		return 0.0
	var track := car.get_track_builder()
	if track != null and car.is_player:
		approaching = track.flight_strips.approaching(car.global_position, car.get_forward_dir())
	if car._v_long < MIN_KMH / 3.6:
		return 0.0
	var pad_lift := lerpf(10.5, 14.0, smoothstep(MIN_KMH, 265.0, car.displayed_kmh))
	var flight_distance := (horizontal.length() + 4.0) * (2.0 * pad_lift / ArcadeCar.GRAVITY)
	var pad := track != null and track.flight_strips.crosses(
		car.global_position, horizontal * dt, car.get_forward_dir(), flight_distance
	)
	var lift := pad_lift if pad else _crest_speed(car, horizontal, slope_vy)
	if lift <= 0.0:
		return 0.0
	active = true
	guided = pad
	elapsed = 0.0
	_coast_time = 0.0
	earned = 0.0
	result_time = 0.0
	_origin = car.global_position
	_cooldown = 1.6
	return lift


func after_move(car: ArcadeCar, dt: float) -> void:
	if not active:
		return
	if car.is_on_ceiling() or car._wall_contact_timer > 0.0 or car._v_long < 10.0 or elapsed > MAX_AIR:
		active = false
		return
	if not car.is_on_floor():
		elapsed += dt
		if not car.is_boosting:
			_coast_time += dt
		return
	active = false
	if elapsed < MIN_AIR or car.global_position.distance_to(_origin) < 6.0 or absf(car.global_position.y - _origin.y) > 6.0:
		return
	# The surface cache is only refreshed every few grounded ticks.
	if _road_at(car.get_world_3d().direct_space_state, car.global_position, 0.30).is_empty():
		return
	result_time = 1.25
	if not car.is_boosting:
		earned = minf(1.0 - car.nitro_amount, minf(0.22, _coast_time * 0.20))
		car.nitro_amount += earned
