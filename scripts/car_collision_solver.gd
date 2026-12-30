class_name CarCollisionSolver
extends Node

## Synchronous multi-vehicle 2D XZ OBB (SAT) collision solver.
## Runs at process_physics_priority = 5: strictly AFTER all ArcadeCar._physics_process (0)
## move against Layer 1 road/guardrails and BEFORE ChaseCamera._physics_process (10).
## Eliminates execution-order asymmetry, CharacterBody3D moving-platform jumps,
## max_slides exhaustion stalls, and visual bumper/side interpenetration.

const SOLVER_ITERATIONS: int = 3
const VERTICAL_OVERLAP_MAX: float = 1.35
const SEPARATION_SLOP: float = 0.002
const MAX_SEP_PER_PASS: float = 0.35
const TANGENT_FRICTION: float = 0.04

var _cars: Array[ArcadeCar] = []


func _ready() -> void:
	process_physics_priority = 5


func set_cars(cars: Array[ArcadeCar]) -> void:
	_cars.clear()
	for car in cars:
		if car != null:
			_cars.append(car)


func register_car(car: ArcadeCar) -> void:
	if car != null and not _cars.has(car):
		_cars.append(car)


func clear_cars() -> void:
	_cars.clear()


func _physics_process(_delta: float) -> void:
	var n := _cars.size()
	if n < 2:
		return

	for _iter in range(SOLVER_ITERATIONS):
		var any_contact := false
		for i in range(n - 1):
			var car_a := _cars[i]
			if car_a == null or not is_instance_valid(car_a) or not car_a.is_inside_tree():
				continue
			for j in range(i + 1, n):
				var car_b := _cars[j]
				if car_b == null or not is_instance_valid(car_b) or not car_b.is_inside_tree():
					continue
				if car_a.controls_locked and car_b.controls_locked:
					continue
				if _resolve_pair(car_a, car_b):
					any_contact = true
		if not any_contact:
			break


func _resolve_pair(car_a: ArcadeCar, car_b: ArcadeCar) -> bool:
	if car_a.ignores_car_contacts() or car_b.ignores_car_contacts():
		return false
	var pos_a := car_a.global_position
	var pos_b := car_b.global_position
	if absf(pos_a.y - pos_b.y) > VERTICAL_OVERLAP_MAX:
		return false

	var ext_a := car_a.get_obb_half_extents()
	var ext_b := car_b.get_obb_half_extents()
	var dx := pos_b.x - pos_a.x
	var dz := pos_b.z - pos_a.z
	var rad_sum := sqrt(ext_a.x * ext_a.x + ext_a.y * ext_a.y) + sqrt(ext_b.x * ext_b.x + ext_b.y * ext_b.y) + 0.15
	if dx * dx + dz * dz > rad_sum * rad_sum:
		return false

	var fwd_a := car_a.get_forward_dir()
	var right_a := car_a.get_right_dir()
	var fwd_b := car_b.get_forward_dir()
	var right_b := car_b.get_right_dir()

	# 2D XZ Separating Axis Theorem across the 4 orthonormal OBB face normals.
	var min_overlap := INF
	var nx := right_a.x
	var nz := right_a.z

	var axes_x := PackedFloat32Array([right_a.x, fwd_a.x, right_b.x, fwd_b.x])
	var axes_z := PackedFloat32Array([right_a.z, fwd_a.z, right_b.z, fwd_b.z])
	for k in range(4):
		var ux := axes_x[k]
		var uz := axes_z[k]
		var proj_a := absf(ux * right_a.x + uz * right_a.z) * ext_a.x + absf(ux * fwd_a.x + uz * fwd_a.z) * ext_a.y
		var proj_b := absf(ux * right_b.x + uz * right_b.z) * ext_b.x + absf(ux * fwd_b.x + uz * fwd_b.z) * ext_b.y
		var dist := dx * ux + dz * uz
		var ov := proj_a + proj_b - absf(dist)
		if ov <= 0.0:
			return false
		if ov < min_overlap:
			min_overlap = ov
			if dist < -1e-6:
				nx = -ux
				nz = -uz
			elif dist > 1e-6:
				nx = ux
				nz = uz
			else:
				# Coincident centers fallback: separate deterministically along car A's right axis.
				nx = right_a.x
				nz = right_a.z

	var sep := min_overlap - SEPARATION_SLOP
	if sep <= 0.0:
		return false
	sep = minf(sep, MAX_SEP_PER_PASS)

	var normal := Vector3(nx, 0.0, nz)
	var inv_a := 1.0 / maxf(car_a.get_mass_kg(), 400.0)
	var inv_b := 1.0 / maxf(car_b.get_mass_kg(), 400.0)
	var inv_sum := inv_a + inv_b

	var want_a_len := sep * (inv_a / inv_sum)
	var want_b_len := sep * (inv_b / inv_sum)
	var got_a := car_a.apply_horizontal_separation(-normal * want_a_len)
	var got_b := car_b.apply_horizontal_separation(normal * want_b_len)

	var got_a_proj := clampf(-got_a.dot(normal), 0.0, want_a_len)
	var got_b_proj := clampf(got_b.dot(normal), 0.0, want_b_len)
	var blocked_a := maxf(want_a_len - got_a_proj, 0.0)
	var blocked_b := maxf(want_b_len - got_b_proj, 0.0)

	# Wall-pinning redistribution: if one car is pressed flush against a guardrail,
	# transfer the blocked separation to the unpinned car so neither clips nor escapes the rail.
	var a_pinned := blocked_a > 0.002
	var b_pinned := blocked_b > 0.002
	if b_pinned and not a_pinned:
		car_a.apply_horizontal_separation(-normal * blocked_b)
	elif a_pinned and not b_pinned:
		car_b.apply_horizontal_separation(normal * blocked_a)

	# Exchange closing momentum cleanly (gentle restitution on door-to-door rubs,
	# firmer bounce on heavy impacts, tiny tangential scrape friction).
	var vel_a := car_a.get_world_velocity_si()
	var vel_b := car_b.get_world_velocity_si()
	var closing := (vel_a - vel_b).dot(normal)
	if closing > 0.01:
		var eff_inv_a := inv_a * (0.25 if (a_pinned and not b_pinned) else 1.0)
		var eff_inv_b := inv_b * (0.25 if (b_pinned and not a_pinned) else 1.0)
		var eff_inv_sum := eff_inv_a + eff_inv_b
		var restitution := lerpf(0.04, 0.14, clampf((closing - 2.0) / 14.0, 0.0, 1.0))
		var j_n := (1.0 + restitution) * closing / eff_inv_sum
		var tangent := Vector3(-nz, 0.0, nx)
		var rel_t := (vel_a - vel_b).dot(tangent)
		var j_t := clampf(-rel_t / eff_inv_sum, -TANGENT_FRICTION * j_n, TANGENT_FRICTION * j_n)
		var impulse := normal * j_n + tangent * j_t
		var contact := Vector3.INF
		if closing > ArcadeCar.CollisionSparks.MIN_HIT or absf(rel_t) > ArcadeCar.CollisionSparks.MIN_SLIDE:
			# Midpoint of the overlapping faces. At an angle one face reduces
			# to the striking corner. Work relative to A to retain precision.
			var offset := pos_b - pos_a
			var edge_a := _contact_edge(right_a, fwd_a, ext_a, normal, tangent)
			var edge_b := _contact_edge(right_b, fwd_b, ext_b, -normal, tangent)
			edge_b += Vector2.ONE * offset.dot(tangent)
			var along := (maxf(edge_a.x, edge_b.x) + minf(edge_a.y, edge_b.y)) * 0.5
			var depth := absf(normal.dot(right_a)) * ext_a.x + absf(normal.dot(fwd_a)) * ext_a.y
			contact = pos_a + normal * (depth - min_overlap * 0.5) + tangent * along
			# Emit once for the pair, before either impulse can start a wreck.
			var emitter := car_b if car_b.is_player else car_a
			var other := car_a if emitter == car_b else car_b
			if not (emitter.controls_locked or emitter.on_start_grid or emitter.finish_auto_braking):
				var point := contact
				point.y = (pos_a.y + pos_b.y) * 0.5 + 0.62
				var carry := ((vel_a + vel_b) * (0.25 / ArcadeCar.WORLD_SPEED_DIVISOR)).limit_length(12.0)
				var travel := tangent if carry.dot(tangent) >= 0.0 else -tangent
				emitter.sparks.contact(point, normal, travel, closing, absf(rel_t), other.get_instance_id(), carry)
		car_a.apply_car_collision_impulse(-impulse * eff_inv_a, closing, true, contact)
		car_b.apply_car_collision_impulse(impulse * eff_inv_b, closing, true, contact)

	return true


func _contact_edge(
	right: Vector3, forward: Vector3, ext: Vector2, outward: Vector3, tangent: Vector3
) -> Vector2:
	var x := right.dot(outward)
	var z := forward.dot(outward)
	if absf(x) < 0.025:
		return Vector2(-ext.x, ext.x)
	if absf(z) < 0.025:
		return Vector2(-ext.y, ext.y)
	var corner := right * (signf(x) * ext.x) + forward * (signf(z) * ext.y)
	return Vector2.ONE * corner.dot(tangent)
