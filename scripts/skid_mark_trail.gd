class_name SkidMarkTrail
extends MeshInstance3D

const MAX_QUADS: int = 560
const MIN_STEP_DIST: float = 0.28
const MARK_WIDTH: float = 0.28
const MARK_Y_OFFSET: float = 0.034

var _quads: Array[Dictionary] = []  # {"p0","p1","p2","p3","alpha"}
var _has_prev: Array[bool] = [false, false]
var _prev_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _prev_right: Array[Vector3] = [Vector3.RIGHT, Vector3.RIGHT]
var _array_mesh: ArrayMesh
var _dirty: bool = false


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_array_mesh = ArrayMesh.new()
	mesh = _array_mesh

	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color.WHITE
	mat.roughness = 0.94
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	material_override = mat


func clear_marks() -> void:
	_quads.clear()
	_has_prev = [false, false]
	_array_mesh.clear_surfaces()
	_dirty = false


func break_trail() -> void:
	_has_prev[0] = false
	_has_prev[1] = false


func emit_wheels(
	left_pos: Vector3, right_pos: Vector3, wheel_right: Vector3, strength: float
) -> void:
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

		var dist := cur.distance_to(_prev_pos[i])
		if dist < MIN_STEP_DIST:
			continue
		# Guard against teleports (reset / home button) drawing long streaks across the map.
		if dist > 4.5:
			_prev_pos[i] = cur
			_prev_right[i] = flat_right
			continue

		var half_w := MARK_WIDTH * 0.5
		var p0 := _prev_pos[i] - _prev_right[i] * half_w
		var p1 := _prev_pos[i] + _prev_right[i] * half_w
		var p2 := cur + flat_right * half_w
		var p3 := cur - flat_right * half_w
		_quads.append({"p0": p0, "p1": p1, "p2": p2, "p3": p3, "alpha": alpha})
		if _quads.size() > MAX_QUADS:
			_quads.pop_front()

		_prev_pos[i] = cur
		_prev_right[i] = flat_right
		_dirty = true


func _process(_delta: float) -> void:
	if _dirty:
		_rebuild_mesh()
		_dirty = false


func _rebuild_mesh() -> void:
	_array_mesh.clear_surfaces()
	var count := _quads.size()
	if count == 0:
		return

	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	verts.resize(count * 6)
	normals.resize(count * 6)
	colors.resize(count * 6)

	var up := Vector3.UP
	for i in range(count):
		var q: Dictionary = _quads[i]
		# Gently fade oldest 20% of ring buffer so disappearing marks never pop abruptly.
		var age_fade := clampf(float(i + 1) / maxf(float(count) * 0.22, 1.0), 0.15, 1.0)
		var col := Color(0.03, 0.03, 0.036, float(q["alpha"]) * age_fade)
		var vi := i * 6
		var p0: Vector3 = q["p0"]
		var p1: Vector3 = q["p1"]
		var p2: Vector3 = q["p2"]
		var p3: Vector3 = q["p3"]

		verts[vi] = p0
		verts[vi + 1] = p1
		verts[vi + 2] = p2
		verts[vi + 3] = p0
		verts[vi + 4] = p2
		verts[vi + 5] = p3
		for k in range(6):
			normals[vi + k] = up
			colors[vi + k] = col

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	_array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
