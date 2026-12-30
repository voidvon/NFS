extends MultiMeshInstance3D

## World-space sparks. Only emission writes instances. The shader integrates
## flight with simulation time so pause and wreck slow motion also affect trails.
const MIN_HIT := 2.2
const MIN_SLIDE := 6.0
const RAIL := 0
var _rng := RandomNumberGenerator.new()
var _player: bool
var _time := 0.0
var _expires := 0.0
var _head := 0
var _next_hit: Dictionary[int, float] = {}
var _next_scrape: Dictionary[int, float] = {}


func _init(player := true) -> void:
	_player = player


static func make_mesh(capacity: int) -> MultiMesh:
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.use_custom_data = true
	mesh.mesh = QuadMesh.new()
	mesh.instance_count = capacity
	return mesh


func _ready() -> void:
	name = "CollisionSparks"
	top_level = true
	global_transform = Transform3D.IDENTITY
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	process_physics_priority = -1
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 12.0
	multimesh = make_mesh(128 if _player else 64)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://shaders/collision_sparks.gdshader")
	material_override = mat
	clear()


func clear() -> void:
	hide()
	set_physics_process(false)
	_head = 0
	_time = 0.0
	_expires = 0.0
	_next_hit.clear()
	_next_scrape.clear()
	multimesh.visible_instance_count = 0
	material_override.set_shader_parameter(&"spark_time", 0.0)


func _physics_process(delta: float) -> void:
	_time += delta
	if _time >= _expires:
		clear()
	else:
		material_override.set_shader_parameter(&"spark_time", _time)


func contact(
	point: Vector3, normal: Vector3, tangent: Vector3, closing: float, slide: float,
	source := RAIL, carry := Vector3.ZERO
) -> void:
	# Key by the other car so a pile-up can strike both sides in one frame.
	var burst: bool = closing > MIN_HIT and _time >= _next_hit.get(source, 0.0)
	if not burst and (slide <= MIN_SLIDE or _time < _next_scrape.get(source, 0.0)):
		return
	if burst:
		_next_hit[source] = _time + 0.16
	_next_scrape[source] = _time + 0.045
	var power := clampf(closing / 28.0 if burst else slide / 60.0, 0.0, 1.0)
	var count := roundi(10 + 44 * power) if burst else roundi(4 + 9 * power)
	if not _player:
		count = maxi(2, count >> 1)
	# Adapt the mobile impact_sparks_high/heavy layers: short hot streaks,
	# slower embers, and a brief glow where the surfaces meet.
	_write(point, carry, 0.105 if burst else 0.055, power, true)
	var trailing := smoothstep(0.0, maxf(1.0, closing), slide)
	for i in count:
		var ember := i % 4 == 0
		var speed := _rng.randf_range(2.0, 5.0) if ember else _rng.randf_range(7.0, 17.0)
		speed *= lerpf(0.65, 1.15, power)
		var along := -1.0 if _rng.randf() < 0.5 + 0.46 * trailing else 1.0
		var across := _rng.randf_range(-0.36, 0.36)
		var lift := _rng.randf_range(-0.12, 0.85 if burst else 0.54)
		# Keep low streaks in the gap. Some of the higher ones fan over the rail.
		if source == RAIL:
			if i % 3 == 1:
				lift = _rng.randf_range(0.52, 1.12)
				across = -absf(across)
			else:
				across = absf(across) * 0.28
		var direction := (tangent * along + normal * across + Vector3.UP * lift).normalized()
		var velocity := carry + direction * speed
		var life := _rng.randf_range(0.3, 0.56) if ember else _rng.randf_range(0.12, 0.34)
		var origin := point + tangent * _rng.randf_range(-0.12, 0.12)
		_write(origin, velocity, life, power, false)
	var used := multimesh.visible_instance_count
	if used < multimesh.instance_count:
		multimesh.visible_instance_count = mini(used + count + 1, multimesh.instance_count)
	show()
	set_physics_process(true)


func _write(point: Vector3, velocity: Vector3, life: float, power: float, flash: bool) -> void:
	multimesh.set_instance_transform(_head, Transform3D(Basis.IDENTITY, point))
	multimesh.set_instance_custom_data(_head, Color(velocity.x, velocity.y, velocity.z, _time))
	multimesh.set_instance_color(_head, Color(life, _rng.randf(), power, float(flash)))
	_head = (_head + 1) % multimesh.instance_count
	_expires = maxf(_expires, _time + life)
