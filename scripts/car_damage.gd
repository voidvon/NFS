extends MultiMeshInstance3D

## Each car owns its paint uniforms, detachable groups and one bounded burst.
## None of the debris participates in vehicle or world collision detection.
enum { FRONT, REAR, LEFT, RIGHT }
const HIT_UNIFORMS := [&"hit_front", &"hit_rear", &"hit_left", &"hit_right"]
const PARTS := {
	"detach_bumper_B_": REAR,
	"detach_trunk_": REAR,
	"detach_door_L_": LEFT,
	"detach_door_R_": RIGHT,
	"detach_mirror_L_": LEFT,
	"detach_mirror_R_": RIGHT,
	"detach_splitter_": FRONT,
}
const CHIP_COUNT := 12
const CHIP_LIFE := 0.72
const PART_LIFE := 1.35
const CHIP_MIN_KMH := 28.0
const FULL_DENT_KMH := 105.0
const DETACH_DAMAGE := 0.72

var _half: Vector3
var _paints: Array[ShaderMaterial] = []
var _hits := [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]
var _panels: Array[MeshInstance3D] = []
var _weights := PackedFloat32Array([0, 0, 0, 0, 0, 0])
var _parts: Array[Part] = []
var _burst_age := CHIP_LIFE
var _drift := Vector3.ZERO
var _floor_y := 0.0
static var _hidden_plate: StandardMaterial3D
static var _shard: ArrayMesh


class Part extends Node3D:
	var zone: int
	var threshold := DETACH_DAMAGE
	var mount: Vector3
	var age := 0.0
	var speed: Vector3
	var spin: Vector3
	var half_size: Vector3
	var road: Plane
	# Only merged bodies have a plate surface to mask while the copy flies.
	var body: MeshInstance3D
	var surface: int
	var original: Material

	func launch(outward: Vector3, drift: Vector3, ground: Plane) -> void:
		top_level = true
		show()
		age = 0.0
		road = ground
		# Different lift and spin keep the wing and bumper from flying in lockstep.
		var lift := 4.5 if body else 2.6 + mount.y
		speed = drift + outward * 2.6 + Vector3.UP * lift
		spin = outward.cross(Vector3.UP) * (lift * 1.6) + Vector3.UP * 2.0
		reset_physics_interpolation()

	func advance(delta: float) -> void:
		age += delta
		speed.y -= 12.0 * delta
		position += speed * delta
		basis = basis.rotated(spin.normalized(), spin.length() * delta)
		# Project the rotating box on the road normal without a physics body.
		var radius := (basis.transposed() * road.normal).abs().dot(half_size)
		var depth := radius - road.distance_to(position)
		if depth > 0.0:
			position += road.normal * depth
			if speed.dot(road.normal) < 0.0:
				speed = speed.slide(road.normal) * 0.65 - speed.project(road.normal) * 0.32
				spin *= 0.65
		if age >= PART_LIFE:
			hide()

	func restore() -> void:
		top_level = false
		transform = Transform3D(Basis.IDENTITY, mount)
		if body:
			body.set_surface_override_material(surface, original)
			hide()
		else:
			show()
		reset_physics_interpolation()


func setup(visual: Node3D, size: Vector3) -> void:
	name = "DamageDebris"
	_half = size * 0.5
	top_level = true
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	hide()
	set_physics_process(false)
	var groups := {}
	var inverse := visual.global_transform.affine_inverse()
	for node in visual.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if not mi.mesh:
			continue
		if mi.get_blend_shape_count() == _weights.size() and mi.find_blend_shape_by_name(&"CrushFL") == 0:
			_panels.append(mi)
		for s in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(s)
			if mat is ShaderMaterial and mat.shader and mat.shader.resource_path == CarPaintEnhancer.CAR_PAINT_SHADER_PATH:
				mat.set_shader_parameter(&"damage_frame", inverse * mi.global_transform)
				_paints.append(mat)
			elif mat and mat.resource_name.to_lower() == "licenseplate__licenseplate":
				_bind_plate(visual, mi, s, inverse * mi.global_transform)
		for prefix: String in PARTS:
			if String(mi.name).begins_with(prefix):
				if not groups.has(prefix):
					groups[prefix] = []
				groups[prefix].append(mi)
				break
	# Move the existing meshes together about their own centre. Do not
	# duplicate geometry or break references held by the lighting controller.
	for prefix: String in PARTS:
		if not groups.has(prefix):
			continue
		var bounds := AABB()
		for mi: MeshInstance3D in groups[prefix]:
			var box := inverse * mi.global_transform * mi.get_aabb()
			bounds = bounds.merge(box) if bounds.has_surface() else box
		var part := _mount(visual, PARTS[prefix], bounds.get_center())
		if prefix.begins_with("detach_mirror_"):
			part.threshold = 0.40
		elif prefix == "detach_trunk_":
			part.threshold = 0.90
		part.half_size = bounds.size * 0.5
		for mi: MeshInstance3D in groups[prefix]:
			mi.reparent(part, true)

	if not _shard:
		_shard = _make_shard()
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = _shard
	multimesh.instance_count = CHIP_COUNT
	for i in CHIP_COUNT:
		var tone := 0.12 + 0.66 * fmod(i * 0.618, 1.0)
		multimesh.set_instance_color(i, Color(tone, tone, tone * 1.06))


static func _make_shard() -> ArrayMesh:
	# A tapered, folded sliver with two faces that catch different highlights.
	var shard := SurfaceTool.new()
	shard.begin(Mesh.PRIMITIVE_TRIANGLES)
	var tip := Vector3(-0.055, 0, 0.008)
	var end := Vector3(0.031, 0.009, -0.002)
	for v in [tip, Vector3(0.006, -0.003, -0.017), end, tip, end, Vector3(0.009, 0, 0.012)]:
		shard.add_vertex(v)
	shard.generate_normals()
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = true
	mat.metallic = 0.58
	mat.roughness = 0.34
	shard.set_material(mat)
	return shard.commit()


func _mount(visual: Node3D, zone: int, centre: Vector3) -> Part:
	var part := Part.new()
	part.zone = zone
	part.mount = centre
	part.position = centre
	visual.add_child(part)
	_parts.append(part)
	return part


func _bind_plate(visual: Node3D, mi: MeshInstance3D, s: int, frame: Transform3D) -> void:
	# These five GLBs share a single four-vertex rear plate material slot.
	# Copy only that quad at spawn, never edit the cached vehicle mesh.
	var arrays := mi.mesh.surface_get_arrays(s)
	if arrays.is_empty() or arrays[Mesh.ARRAY_VERTEX].size() != 4:
		return
	var quad := ArrayMesh.new()
	quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	quad.surface_set_material(0, mi.get_active_material(s))
	var part := _mount(visual, REAR, frame * quad.get_aabb().get_center())
	part.half_size = (frame * quad.get_aabb()).size * 0.5
	part.body = mi
	part.surface = s
	part.original = mi.get_surface_override_material(s)
	part.hide()
	var plate := MeshInstance3D.new()
	plate.mesh = quad
	plate.transform = part.transform.affine_inverse() * frame
	part.add_child(plate)
	if not _hidden_plate:
		_hidden_plate = StandardMaterial3D.new()
		_hidden_plate.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_hidden_plate.albedo_color = Color.TRANSPARENT
		_hidden_plate.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED


func _set_crush(key: int, weight: float) -> void:
	_weights[key] = weight
	for mesh in _panels:
		var part := mesh.get_parent() as Part
		if not part or not part.top_level:
			mesh.set_blend_shape_value(key, weight)


func _crush(zone: int, point: Vector3, force: float) -> void:
	# The two halves of an end can collapse independently. A later hit on
	# the other corner should never straighten the previously crushed one.
	if zone < LEFT:
		_add_crush(zone * 2, force * (1.0 - 0.9 * smoothstep(0.08, 0.78, point.x)))
		_add_crush(zone * 2 + 1, force * (1.0 - 0.9 * smoothstep(0.08, 0.78, -point.x)))
	else:
		# A side contact past the door should buckle the near fender.
		var corner := smoothstep(0.70, 1.65, absf(point.z))
		var end := FRONT if point.z < 0.0 else REAR
		_add_crush(zone + 2, force * (1.0 - corner))
		_add_crush(end * 2 + zone - LEFT, force * corner)


func _add_crush(key: int, amount: float) -> void:
	var old := _weights[key]
	if amount > 0.0 and old < 1.0:
		_set_crush(key, minf(1.0, maxf(amount, old + amount * 0.55)))


func hit(pose: Transform3D, normal: Vector3, contact: Vector3, kmh: float,
		velocity: Vector3, wrecked: bool, slide_kmh := 0.0) -> void:
	var outward := -(pose.basis.inverse() * normal)
	var point := pose.affine_inverse() * contact if contact.is_finite() else Vector3.ZERO
	var zone: int
	# The collision hull is narrower than the body. Project its contact onto
	# the paint, retaining the lateral offset even on a glancing corner hit.
	if absf(outward.z) >= absf(outward.x):
		zone = FRONT if outward.z < 0.0 else REAR
		point.z = signf(outward.z) * _half.z * 0.93
		point.x = clampf(point.x, -_half.x * 0.8, _half.x * 0.8)
	else:
		zone = LEFT if outward.x < 0.0 else RIGHT
		point.x = signf(outward.x) * _half.x * 0.9
		point.z = clampf(point.z, -_half.z * 0.85, _half.z * 0.85)
	point.y = clampf(point.y, _half.y * 0.78, _half.y * 1.15)
	var previous: Vector4 = _hits[zone]
	var force := 1.0 if wrecked else clampf((kmh - 8.0) / (FULL_DENT_KMH - 8.0), 0.0, 1.0)
	if force > 0.0:
		_crush(zone, point, force)
	# Sliding along a rail strips paint without spending health or
	# accumulating a full crush from repeated low-energy contacts.
	var scuff := clampf(slide_kmh / 150.0, 0.0, 0.62)
	var severity := maxf(scuff, clampf(kmh / FULL_DENT_KMH, 0.16, 1.0))
	if scuff > force and zone >= LEFT:
		point.z *= 0.40
	if force == 0.0 and previous.w >= severity:
		return
	var mark := Vector4(point.x, point.y, point.z, severity)
	if previous.w > 0.0:
		# A small tap cannot move a deep dent to the other end of a panel.
		mark = previous.lerp(mark, severity / (severity + previous.w))
		mark.w = clampf(previous.w + force * 0.55, severity, 1.0)
	if wrecked:
		mark.w = 1.0
	_hits[zone] = mark
	for paint in _paints:
		paint.set_shader_parameter(HIT_UNIFORMS[zone], mark)

	if not wrecked and kmh < CHIP_MIN_KMH:
		return
	var drift := velocity.slide(normal).limit_length(12.0)
	for part in _parts:
		if part.zone != zone or part.top_level or mark.w < part.threshold:
			continue
		if zone >= LEFT and not wrecked and absf(point.z - part.mount.z) > 1.2:
			continue
		if part.body:
			part.body.set_surface_override_material(part.surface, _hidden_plate)
		# Throw the splitter sideways along the barrier, away from the nose.
		var direction := -normal
		if zone == FRONT:
			direction = pose.basis.x * (-1.0 if point.x < 0.0 else 1.0)
		part.launch(direction, drift, Plane(pose.basis.y.normalized(), pose.origin))
		if not wrecked and force < 0.96:
			break
	global_transform = Transform3D(Basis.looking_at(normal, Vector3.UP), pose * point)
	_drift = global_basis.inverse() * drift
	_floor_y = pose.origin.y - global_position.y + 0.025
	_burst_age = 0.035
	var limit := 6 if GameState.graphics_quality == "low" else CHIP_COUNT
	multimesh.visible_instance_count = clampi(roundi(force * limit), 3, limit)
	_update_chips()
	reset_physics_interpolation()
	show()
	set_physics_process(true)


func _update_chips() -> void:
	var t := _burst_age
	for i in multimesh.visible_instance_count:
		var v := Vector3(sin(i * 2.4 + 0.7) * 4.6, 1.3 + (i % 4) * 1.12, 0.6 - (i % 3))
		var p := (_drift + v) * t
		p.y = maxf(_floor_y, p.y - 6.0 * t * t)
		var rot := Basis(Vector3(1, 0, i % 3 - 1).normalized(), i * 1.87 + t * (13 + i))
		rot = rot.scaled_local(Vector3(0.42 + 0.23 * (i % 4), 0.65, 0.5 + 0.32 * (i % 3)))
		multimesh.set_instance_transform(i, Transform3D(rot, p))


func _physics_process(delta: float) -> void:
	_burst_age += delta
	if _burst_age < CHIP_LIFE:
		_update_chips()
	else:
		hide()
	var active := visible
	for part in _parts:
		if part.top_level and part.visible:
			part.advance(delta)
			active = active or part.visible
	set_physics_process(active)


func repair() -> void:
	hide()
	set_physics_process(false)
	for part in _parts:
		if part.top_level:
			part.restore()
	for i in _weights.size():
		if _weights[i] > 0.0:
			_set_crush(i, 0.0)
	for i in _hits.size():
		if _hits[i].w > 0.0:
			_hits[i] = Vector4.ZERO
			for paint in _paints:
				paint.set_shader_parameter(HIT_UNIFORMS[i], Vector4.ZERO)
