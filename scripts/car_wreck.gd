extends RigidBody3D

## Temporary chassis for a wreck. The driving collider stays at the impact
## point so a tumbling car cannot cross checkpoints or shove other racers.
const DURATION := 4.0
const SLOW_DURATION := 3.5
const SLOW_SCALE := 0.25
const AI_DURATION := SLOW_DURATION * SLOW_SCALE + (DURATION - SLOW_DURATION)

var elapsed := 0.0
var normal := Vector3.ZERO
var center := Vector3.ZERO
var _player := false
var _previous_time_scale := 0.0


func launch(
	pose: Transform3D, size: Vector3, hit_normal: Vector3, outgoing: Vector3,
	impact_mps: float, player: bool
) -> void:
	_player = player
	normal = hit_normal
	center = Vector3.UP * size.y * 0.5
	top_level = true
	collision_layer = 0
	collision_mask = 1
	continuous_cd = true
	linear_damp = 0.35
	angular_damp = 0.15
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.friction = 1.0
	physics_material_override.bounce = 0.22
	var hull := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size * Vector3(0.91, 0.96, 0.91)
	hull.shape = box
	add_child(hull)
	global_transform = pose.translated_local(center).translated(normal * 0.12)

	# Use the impact direction in the chassis frame for pitch and roll.
	# The driving solver has already exchanged momentum with the obstacle.
	var strength := clampf(inverse_lerp(10.0, 30.0, impact_mps), 0.0, 1.0)
	var side := normal.dot(pose.basis.x)
	var front := normal.dot(pose.basis.z)
	var roll_sign := -1.0 if side < 0.0 else 1.0
	var spin := pose.basis * Vector3(
		-front * lerpf(1.8, 4.5, strength),
		-side * 2.1,
		roll_sign * lerpf(1.0, 4.0, strength) * (0.55 + absf(side))
	)
	linear_velocity = outgoing.slide(normal).limit_length(15.0) + normal * lerpf(2.0, 5.0, strength)
	linear_velocity.y = lerpf(2.2, 5.6, strength)
	angular_velocity = spin
	reset_physics_interpolation()
	if player:
		_previous_time_scale = Engine.time_scale
		Engine.time_scale = _previous_time_scale * SLOW_SCALE


func advance(delta: float) -> bool:
	# Count the cinematic in real seconds. AI wrecks use simulation time
	# and never own the clock, even in a simultaneous head-on collision.
	elapsed += delta / SLOW_SCALE if _previous_time_scale > 0.0 else delta
	if elapsed >= SLOW_DURATION:
		restore_clock()
	return elapsed >= (DURATION if _player else AI_DURATION)


func restore_clock() -> void:
	if _previous_time_scale > 0.0:
		Engine.time_scale = _previous_time_scale
		_previous_time_scale = 0.0


func _notification(what: int) -> void:
	# Pause menus and the map must stay at their usual speed.
	if _previous_time_scale > 0.0:
		if what == NOTIFICATION_PAUSED:
			Engine.time_scale = _previous_time_scale
		elif what == NOTIFICATION_UNPAUSED:
			Engine.time_scale = _previous_time_scale * SLOW_SCALE


func _exit_tree() -> void:
	restore_clock()
