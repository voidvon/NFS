extends RefCounted
## A small kit of native meshes for the Longhu hillside. UV2 holds the surface
## type and wind weight. Instance colours are reserved for local pigment.
const FERN := 2
const GRASS := 3
const BUSH := 4
const BLOOM := 5

var _st := SurfaceTool.new()
var _rng := RandomNumberGenerator.new()
var _next := 0
var _near := PackedInt32Array()
var _middle := PackedInt32Array()


func _begin(seed_value: int) -> void:
	_rng.seed = seed_value
	_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_next = 0
	_near.clear()
	_middle.clear()


func _point(p: Vector3, uv: Vector2, n: Vector3, kind: int, flex: float) -> void:
	_st.set_uv(uv)
	_st.set_uv2(Vector2(kind, flex))
	_st.set_normal(n.normalized())
	_st.add_vertex(p)
	_next += 1


func _face(a: int, b: int, c: int, d: int, level: int) -> void:
	var face := PackedInt32Array([a, b, c, a, c, d])
	_near.append_array(face)
	if level == 1:
		_middle.append_array(face)


func _finish(first: float) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var arrays := _st.commit_to_arrays()
	arrays[Mesh.ARRAY_INDEX] = _near
	var lods := {first: _middle}
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods)
	return mesh


# Atlas cells are 128 px square. Bend the outer tips away from the midrib.
func _spray(foot: Vector3, up: Vector3, width: float, angle: float, cell: int,
		kind: int, level: int, normal: Vector3, crop := 1.0) -> void:
	var start := _next
	var side := Vector3(cos(angle), 0, sin(angle)) * (0.5 * width)
	var tile := Vector2(cell % 4, floori(cell / 4.0))
	var bow := Vector3(-side.z, 0.0, side.x) * 0.25
	var spans := 2 if kind == FERN else 1
	for i in spans + 1:
		var t := float(i) / spans
		var spine := foot + up * t + bow * (4.0 * t * (1.0 - t))
		if kind == FERN:
			spine.y += 0.42 * (4.0 * t * (1.0 - t)) * width
		for sign_x: float in [-1.0, 1.0]:
			var corner := side * sign_x
			var texel := Vector2(0.5 + 0.484 * sign_x, 0.014 + (1.0 - t) * 0.972 * crop)
			var n := normal + corner * (0.6 / width) + Vector3.UP * (t - 0.5)
			_point(spine + corner, (tile + texel) * 0.25, n, kind, t)
		if i:
			var k := start + i * 2
			_face(k - 2, k - 1, k + 1, k, level)


func understory(flowering: bool) -> ArrayMesh:
	_begin(335 if flowering else 821)
	for i in 7:
		var a := i * 2.4
		var radial := Vector3(cos(a), 0, sin(a))
		if flowering:
			var root := radial * 0.52
			_spray(root - Vector3.UP * 0.06, Vector3.UP * _rng.randf_range(1.1, 1.7), 1.93,
				a + 1.1, [0, 1, 2][i % 3], BUSH, 1 if i < 4 else 0, radial + Vector3.UP)
		else:
			_spray(Vector3.ZERO, radial * _rng.randf_range(0.55, 1.14) + Vector3.UP * (0.94 - i * 0.116),
				0.79, a + PI * 0.5, 11, FERN, 1 if i < 4 else 0, radial * 0.39 + Vector3.UP)
	if flowering:
		# Small warm flowers sit in groups just above the dark leafy mound.
		for i in 18:
			var a := i * 2.4
			var d := _rng.randf_range(0.25, 1.25)
			var center := Vector3(cos(a) * d, 1.26 - d * 0.54, sin(a) * d)
			for j in 3:
				var p := center + Vector3(_rng.randf_range(-0.14, 0.14),
					_rng.randf_range(-0.13, 0.13), _rng.randf_range(-0.14, 0.14))
				var w := _rng.randf_range(0.068, 0.149)
				_spray(p, Vector3.UP * w, w, a + 1.27 + j * 1.26, 0, BLOOM, 1 if j == 0 else 0, Vector3.UP)
	return _finish(0.036)


func thicket() -> ArrayMesh:
	_begin(707)
	for i in 6:
		var a := i * 2.4
		var radial := Vector3(cos(a), 0, sin(a))
		var height := 1.35 + 0.61 * sin(i * 2.79)
		_spray(radial * 0.5 - Vector3.UP * 0.12, Vector3.UP * height + radial * 0.55,
			2.18, a + 1.53, [0, 1, 2, 3, 5, 7][i], BUSH, 1 if i < 3 else 0, radial + Vector3.UP)
	return _finish(0.053)


func verge() -> ArrayMesh:
	_begin(172)
	for i in 5:
		var a := i * 2.4
		var radial := Vector3(cos(a), 0, sin(a))
		_spray(radial * 0.28, Vector3.UP * _rng.randf_range(0.85, 1.28) + radial * 0.19,
			1.46, a, 12, GRASS, 1 if i < 2 else 0, Vector3.UP, 0.5)
	return _finish(0.023)
