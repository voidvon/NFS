extends RefCounted

## Per-car flight state. Ordinary loss of floor contact (including respawn
## and seams) only advances ArcadeCar's independent drift timer.
const MIN_KMH := 100.0
const MIN_CREST_SPEED := 30.0  # World m/s after WORLD_SPEED_DIVISOR.
const MIN_AIR := 0.22
const MIN_GAP := 0.24
const SUPPORT_STEP := 0.24  # Metres between road probes for a launch candidate.
const ROAD := [&"track_asphalt", &"city_asphalt", &"bridge_concrete", &"runway_concrete"]

var approaching := false
var active := false
var settling := false
var guided := false
var elapsed := 0.0
var earned := 0.0
var result_time := 0.0
var flow := 0.0

var _origin := Vector3.ZERO
var _ground_time := 0.0
var _ground_distance := 0.0
var _cooldown := 0.0
var _coast_time := 0.0
var _cleared := false
var _gate := -1
var _ray := PhysicsRayQueryParameters3D.new()


func _init() -> void:
	_ray.collision_mask = 1


func reset() -> void:
	approaching = false
	active = false
	guided = false
	elapsed = 0.0
	earned = 0.0
	result_time = 0.0
	flow = 0.0
	_ground_time = 0.0
	_ground_distance = 0.0
	_cooldown = 0.0
	_coast_time = 0.0
	_cleared = false
	settling = false
	_gate = -1


func contact() -> void:
	# The car solver runs after move_and_slide, including on the touchdown tick.
	if active or settling or _gate >= 0:
		reset()
	_ground_time = 0.0
	_ground_distance = 0.0


func thrust(car: ArcadeCar, dt: float, speed_scale: float) -> float:
	if car.is_braking or car.controls_locked or car.finish_auto_braking:
		return 0.0
	var accel := 13.0 if guided and elapsed < 0.42 else 0.0
	if car.is_boosting:
		accel = 18.0
	var limit := car._top_speed_kph * maxf(speed_scale, 1.07)
	return minf(accel, maxf(0.0, limit / 3.6 - car._v_long) / dt)


func _road(space: PhysicsDirectSpaceState3D, pos: Vector3, reach: float) -> Dictionary:
	_ray.from = pos + Vector3.UP * reach
	_ray.to = pos - Vector3.UP * reach
	var hit := space.intersect_ray(_ray)
	if hit.is_empty() or hit.normal.y < 0.96 or hit.collider.get_meta("surface_type", "") not in ROAD:
		return {}
	return hit


func _grade(hit: Dictionary, direction: Vector3) -> float:
	return -direction.dot(hit.normal) / hit.normal.y


func _continuous(a: Dictionary, b: Dictionary, direction: Vector3, distance: float) -> bool:
	# The chord slope must lie between the road tangents. Use a grade
	# tolerance so short intervals don't inherit the 5 m probes' 45 mm slack.
	var ga := _grade(a, direction)
	var gb := _grade(b, direction)
	var slope: float = (b.position.y - a.position.y) / distance
	return absf(ga - gb) < 0.105 and slope >= minf(ga, gb) - 0.009 and slope <= maxf(ga, gb) + 0.009


func _follow_road(space: PhysicsDirectSpaceState3D, start: Dictionary, direction: Vector3, distance: float) -> Dictionary:
	var count := ceili(distance / SUPPORT_STEP)
	var step := distance / count
	var prev := start
	for i in range(1, count + 1):
		var p: Vector3 = start.position + direction * (i * step)
		p.y = prev.position.y
		var hit := _road(space, p, 0.30)
		if hit.is_empty() or not _continuous(prev, hit, direction, step):
			return {}
		prev = hit
	return prev


func _crest_speed(space: PhysicsDirectSpaceState3D, pos: Vector3, direction: Vector3, speed: float) -> float:
	var center := _road(space, pos, 0.12)
	if center.is_empty():
		return 0.0
	var front := center
	var rear := center
	for i in range(1, 4):
		var step := direction * (5.0 * i)
		var ahead := _road(space, pos + step, 0.4 + i * 0.85)
		var behind := _road(space, pos - step, 0.4 + i * 0.85)
		if ahead.is_empty() or behind.is_empty():
			return 0.0
		if not _continuous(front, ahead, direction, 5.0) or not _continuous(behind, rear, direction, 5.0):
			return 0.0
		front = ahead
		rear = behind
	var uphill: float = (center.position.y - rear.position.y) / 15.0
	var outgoing: float = (front.position.y - center.position.y) / 15.0
	var drop := uphill - outgoing
	if uphill < 0.035 or outgoing > 0.005 or drop < 0.055 or speed * drop < 2.1:
		return 0.0
	# Allow the car to carry uphill momentum over a rounded, segmented crown.
	var lift := minf(6.0, speed * (uphill + 0.96 * drop))
	if lift - speed * _grade(center, direction) < 2.1:
		return 0.0
	# A step at a change in grade can look like a continuous climb over 5 m.
	# Verify the entire approach that contributed to uphill before using it.
	if _follow_road(space, center, -direction, 15.0).is_empty():
		return 0.0
	return lift


func _clear_path(space: PhysicsDirectSpaceState3D, pos: Vector3, direction: Vector3, distance: float) -> bool:
	# Walk the same layer up to the predicted landing, checking the roof
	# and both wheel paths. Only run this scan for an actual launch candidate.
	var prev := _road(space, pos, 0.12)
	if prev.is_empty():
		return false
	var side := direction.cross(Vector3.UP)
	# Check for short gaps between the coarser roof and landing probes.
	var count := ceili(distance / 0.85)
	var step := distance / count
	for i in range(count + 1):
		if i > 0:
			prev = _follow_road(space, prev, direction, step)
			if prev.is_empty():
				return false
		if i % 4 == 0 or i == count:
			_ray.from = prev.position + Vector3.UP * 0.2
			_ray.to = prev.position + Vector3.UP * 8.0
			if not space.intersect_ray(_ray).is_empty():
				return false
		if i >= count - 1:
			for offset in [-1.2, 1.2]:
				if _road(space, prev.position + side * offset, 0.35).is_empty():
					return false
	return true


func before_move(car: ArcadeCar, dt: float, horizontal: Vector3, slope_vy: float) -> float:
	approaching = false
	if car.controls_locked or car.finish_auto_braking or car.on_start_grid:
		reset()
		return 0.0
	_cooldown = maxf(0.0, _cooldown - dt)
	result_time = maxf(0.0, result_time - dt)
	flow = move_toward(flow, 0.76 if active and guided else 0.0, dt * 5.0)
	if car.is_on_floor():
		_ground_time += dt
		_ground_distance += car.get_position_delta().slide(Vector3.UP).length()
	else:
		_ground_time = 0.0
		_ground_distance = 0.0
	if active or settling or _cooldown > 0.0:
		return 0.0
	if _ground_time < 0.15 or car._v_long < 3.0 or car.is_braking or car.is_drifting \
			or car._wall_contact_timer > 0.0 or car._in_tunnel or car.wreck_protection > 0.0:
		_gate = -1
		return 0.0

	var pos := car.global_position
	var speed := horizontal.length()
	var direction := horizontal / speed
	var track := car.get_track_builder()
	var pad := false
	var lift := lerpf(10.5, 13.0, smoothstep(MIN_KMH, 265.0, car._v_long * 3.6))
	# Budget for thrust during the flight. A natural crest can also land
	# farther down the hillside, so allow another 6% downslope below.
	var distance := (speed + 5.0) * 2.0 * lift / ArcadeCar.GRAVITY
	if track != null:
		var strips := track.flight_strips
		_gate = strips.approach(pos, car.get_forward_dir(), _gate)
		approaching = _gate >= 0
		pad = approaching and car._v_long * 3.6 >= MIN_KMH and strips.crosses(_gate, pos, horizontal * dt, distance)
	if not pad:
		# Cheap rejection for level roads, sustained climbs and sharp steering.
		if speed < MIN_CREST_SPEED or _ground_distance < 10.0 or slope_vy < speed * 0.002 \
				or slope_vy > speed * 0.12 or absf(car.get_yaw_rate()) > 0.38:
			return 0.0
		lift = _crest_speed(car.get_world_3d().direct_space_state, pos, direction, speed)
		if lift <= 0.0:
			return 0.0
		if track != null:
			var road := track.query_road_slope_lookahead(pos, direction, 8.0, 24.0, car.get_track_hint_idx())
			if road.valid and absf(road.bend_rad) > 0.14:
				return 0.0
		distance = maxf(15.0, (speed + 3.0) * 2.0 * (lift + speed * 0.06) / ArcadeCar.GRAVITY)
	if not _clear_path(car.get_world_3d().direct_space_state, pos, direction, distance):
		return 0.0
	reset()
	guided = pad
	active = true
	_origin = pos
	_cooldown = 1.6
	return lift


func after_move(car: ArcadeCar, dt: float) -> void:
	if not active and not settling:
		return
	var pos := car.global_position
	if car.is_on_ceiling() or car.is_on_wall() or car._v_long < 10.0 or car._wall_contact_timer > 0.0 or car._in_tunnel \
			or elapsed > 1.65 or absf(pos.y - _origin.y) > 6.0:
		reset()
		return
	var space := car.get_world_3d().direct_space_state
	if active and not car.is_on_floor():
		elapsed += dt
		if not car.is_boosting:
			_coast_time += dt
		if not _cleared:
			var road := _road(space, pos, 4.0)
			_cleared = not road.is_empty() and pos.y - road.position.y >= MIN_GAP
		return
	var travel := Vector2(pos.x - _origin.x, pos.z - _origin.z)
	if not car.is_on_floor() or not _cleared or elapsed < MIN_AIR or travel.length() < 6.0 \
			or _road(space, pos, 0.15).is_empty():
		reset()
		return
	active = false
	# Latch disqualification through confirmation even if the driver
	# releases nitro immediately after touching down.
	if car.is_boosting or car.is_drifting:
		_coast_time = 0.0
	if not settling:
		settling = true
		return
	# Leave the second grounded sweep cancellable until all physics callbacks
	# (including the priority-5 car solver in races) have processed this tick.
	_commit_landing.call_deferred(car)


func _commit_landing(car: ArcadeCar) -> void:
	if not settling:
		return  # A contact or reset cancelled the pending landing.
	if not is_instance_valid(car) or not car.is_inside_tree() or car.is_queued_for_deletion() \
			or car.wreck != null or car.controls_locked or car.on_start_grid or car.finish_auto_braking:
		reset()
		return
	settling = false
	result_time = 1.25
	earned = minf(1.0 - car.nitro_amount, minf(0.22, _coast_time * 0.20))
	car.nitro_amount += earned
