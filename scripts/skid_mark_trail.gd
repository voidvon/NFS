class_name SkidMarkTrail
extends MultiMeshInstance3D

const MAX_QUADS_DESKTOP: int = 560
const MAX_QUADS_MOBILE: int = 240
const MIN_STEP_DIST: float = 0.28
const MARK_WIDTH: float = 0.28
const MARK_Y_OFFSET: float = 0.055
const ZERO_XFORM: Transform3D = Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)

var _max_quads: int = MAX_QUADS_DESKTOP
var _head: int = 0
var _count: int = 0
var _alphas: PackedFloat32Array = PackedFloat32Array()
var _has_prev: Array[bool] = [false, false]
var _prev_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _prev_right: Array[Vector3] = [Vector3.RIGHT, Vector3.RIGHT]
var _mm: MultiMesh


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	global_transform = Transform3D.IDENTITY
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_max_quads = MAX_QUADS_MOBILE if (OS.has_feature("android") or OS.has_feature("ios")) else MAX_QUADS_DESKTOP

	# Pre-allocated fixed-size MultiMesh ring buffer: O(1) emit, zero ArrayMesh rebuilds or GC.
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	quad.orientation = PlaneMesh.FACE_Y

	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color.WHITE
	mat.roughness = 0.94
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.mesh = quad
	_mm.instance_count = _max_quads
	_alphas.resize(_max_quads)
	_alphas.fill(0.0)
	for i in range(_max_quads):
		_mm.set_instance_transform(i, ZERO_XFORM)
		_mm.set_instance_color(i, Color(0.03, 0.03, 0.036, 0.0))

	multimesh = _mm
	material_override = mat
	custom_aabb = AABB(Vector3(-5000.0, -100.0, -5000.0), Vector3(10000.0, 500.0, 10000.0))


func clear_marks() -> void:
	_head = 0
	_count = 0
	_has_prev = [false, false]
	_alphas.fill(0.0)
	if _mm != null:
		for i in range(_max_quads):
			_mm.set_instance_transform(i, ZERO_XFORM)
			_mm.set_instance_color(i, Color(0.03, 0.03, 0.036, 0.0))


func break_trail() -> void:
	_has_prev[0] = false
	_has_prev[1] = false


func emit_wheels(
	left_pos: Vector3, right_pos: Vector3, wheel_right: Vector3, strength: float
) -> void:
	if _mm == null:
		return
	var positions: Array[Vector3] = [left_pos, right_pos]
	var flat_right := Vector3(wheel_right.x, 0.0, wheel_right.z).normalized()
	if flat_right == Vector3.ZERO:
		flat_right = Vector3.RIGHT
	var alpha := clampf(strength, 0.0, 1.0) * 0.85

	for i in range(2):
		var cur := Vector3(positions[i].x, positions[i].y + MARK_Y_OFFSET, positions[i].z)
		if not _has_prev[i]:
			_prev_pos[i] = cur
			_prev_right[i] = flat_right
			_has_prev[i] = true
			continue

		var seg := cur - _prev_pos[i]
		var dist := seg.length()
		if dist < MIN_STEP_DIST:
			continue
		# Guard against teleports (reset / home button) drawing long streaks across the map.
		if dist > 4.5:
			_prev_pos[i] = cur
			_prev_right[i] = flat_right
			continue

		var mid := (_prev_pos[i] + cur) * 0.5
		var avg_right := (_prev_right[i] + flat_right).normalized()
		if avg_right.length_squared() < 0.001:
			avg_right = flat_right
		var seg_dir := seg / dist
		var up := Vector3.UP
		var basis := Basis(avg_right * MARK_WIDTH, up, seg_dir * dist)
		var slot := _head
		_mm.set_instance_transform(slot, Transform3D(basis, mid))
		_alphas[slot] = alpha
		_mm.set_instance_color(slot, Color(0.03, 0.03, 0.036, alpha))

		_head = (_head + 1) % _max_quads
		_count = mini(_count + 1, _max_quads)

		# Smoothly fade oldest tail window in O(1) as the ring advances.
		if _count >= _max_quads:
			var fade_len := mini(24, _max_quads / 5)
			for f in range(fade_len):
				var old_idx := (_head + f) % _max_quads
				var age_fade := clampf(float(f + 1) / float(fade_len), 0.12, 1.0)
				_mm.set_instance_color(old_idx, Color(0.03, 0.03, 0.036, _alphas[old_idx] * age_fade))

		_prev_pos[i] = cur
		_prev_right[i] = flat_right
