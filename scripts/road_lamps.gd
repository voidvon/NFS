extends RefCounted

## Local +X points across the barrier towards the traffic. The lens, its glow
## and the baked pool on the open deck share the same physical position.
const LENS := Vector3(3.65, 8.10, 0.0)
const REACH := 34.0
const BRANCH_SPACING := 48.0
# Measured from the traffic-facing wall. Allow for the 16 cm cap on race
# barriers, the full half-width of the foot and some clearance on bends.
const FOOT_HALF_WIDTH := 0.24
const SETBACK := 0.16 + FOOT_HALF_WIDTH + 0.10

var placements: Array[Transform3D] = []
var branch_mounts := PackedInt32Array()
var _surface := SurfaceTool.new()
var _vertices := 0
var _far := PackedInt32Array()


func place(edge: Vector3, inward: Vector3) -> Vector3:
	var base := edge - inward * SETBACK
	placements.append(Transform3D(Basis(inward, Vector3.UP, inward.cross(Vector3.UP)), base))
	return base + inward * LENS.x


# XDA3 stores the outside perimeter of the union of all driveable roads. Walk
# that edge once, even where several routes share the same piece of asphalt.
func bake_branches(
	points: PackedVector3Array, flags: PackedByteArray, markings: PackedByteArray,
	under_overpass: Callable
) -> PackedFloat32Array:
	var cells := {}
	var distance := 0.0
	for i in flags.size() - 1:
		if flags[i] == 0:
			distance = 0.0
			continue
		var span := points[i + 1] - points[i]
		distance += span.length()
		# Unmarked perimeter includes the ring, merge pads and intersection mouths.
		if distance < BRANCH_SPACING or flags[i] != 1 or mini(markings[i], markings[i + 1]) < 128:
			continue
		# A short remnant at a fork may put the foot across an adjoining panel.
		if Vector2(span.x, span.z).length_squared() < 1.0:
			continue
		var inward := Vector3.UP.cross(span).normalized()
		var edge := points[i].lerp(points[i + 1], 0.5)
		if under_overpass.call(edge - inward * SETBACK, LENS.x, LENS.y):
			continue
		var center := place(edge, inward)
		branch_mounts.append(i)
		distance = 0.0
		# Register the footprint in neighbouring cells at build time. Each deck
		# vertex then needs just one lookup, independent of total route length.
		var cell := _cell(center)
		for x in range(cell.x - 1, cell.x + 2):
			for z in range(cell.y - 1, cell.y + 2):
				var key := Vector2i(x, z)
				if not cells.has(key):
					cells[key] = [] as Array[Vector3]
				cells[key].append(center)
	var weights := PackedFloat32Array()
	weights.resize(points.size())
	for i in points.size():
		var p := points[i]
		var key := _cell(p)
		if not cells.has(key):
			continue
		var nearest := REACH * REACH
		for center: Vector3 in cells[key]:
			if absf(p.y - center.y) < 4.0:
				nearest = minf(nearest, p.distance_squared_to(center))
		weights[i] = 1.0 - sqrt(nearest) / REACH
	return weights


static func _cell(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / REACH), floori(p.z / REACH))


# Sections run up the tapered shaft and turn into the swept arm. Each pair
# describes the outer and inner edges in XY, with half breadth stored in Z.
# Keep the silhouette at distance by connecting just the ends of each strip.
func _strip(profile: PackedVector3Array, paint: Color, cap := false) -> void:
	var start := _vertices
	_surface.set_color(paint)
	for i in range(0, profile.size(), 2):
		var a := profile[i]
		var b := profile[i + 1]
		var across := Vector3(b.x - a.x, b.y - a.y, 0.0).normalized()
		for j in 4:
			var p := a if j == 0 or j == 3 else b
			var side := -1.0 if j < 2 else 1.0
			var n := -across if j == 0 or j == 3 else across
			_surface.set_normal((n + Vector3.BACK * side).normalized())
			_surface.add_vertex(Vector3(p.x, p.y, p.z * side))
		_vertices += 4
		if i == 0:
			continue
		var end := _vertices - 4
		for j in 4:
			var k := (j + 1) % 4
			for idx: int in [end - 4 + j, end - 4 + k, end + k, end - 4 + j, end + k, end + j]:
				_surface.add_index(idx)
			if i == profile.size() - 2:
				_far.append_array(PackedInt32Array([start + j, start + k, end + k, start + j, end + k, end + j]))
	if cap:
		for idx: int in [0, 1, 2, 0, 2, 3]:
			_surface.add_index(_vertices - 4 + idx)
			_far.append(_vertices - 4 + idx)


func make_mesh() -> ArrayMesh:
	_surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Alpha tags the satin metal, the blue marker and the warm diffuser.
	var steel := Color(0.52, 0.62, 0.70, 0.0)
	var graphite := Color(0.18, 0.25, 0.32, 0.0)
	# Cantilever back into the slab below the rail, including on bridges.
	var foot := FOOT_HALF_WIDTH
	_strip([
		Vector3(SETBACK + 0.12, -0.55, 0.23), Vector3(SETBACK + 0.12, -0.12, 0.23),
		Vector3(-foot, -0.29, 0.23), Vector3(-foot, -0.12, 0.23),
	], graphite, true)
	_strip([
		Vector3(-foot, -0.12, 0.22), Vector3(foot, -0.12, 0.22),
		Vector3(-0.19, 1.08, 0.17), Vector3(0.19, 1.08, 0.17),
		Vector3(-0.14, 1.22, 0.13), Vector3(0.14, 1.22, 0.13),
	], graphite)
	_strip([
		Vector3(-0.14, 1.22, 0.13), Vector3(0.14, 1.22, 0.13),
		Vector3(-0.12, 5.40, 0.10), Vector3(0.10, 5.40, 0.10),
		Vector3(-0.07, 6.40, 0.10), Vector3(0.17, 6.31, 0.10),
	], steel)
	_strip([
		Vector3(-0.07, 6.40, 0.10), Vector3(0.17, 6.31, 0.10),
		Vector3(0.03, 6.75, 0.10), Vector3(0.28, 6.61, 0.10),
	], Color(0.12, 0.65, 0.82, 0.5))
	_strip([
		Vector3(0.03, 6.75, 0.10), Vector3(0.28, 6.61, 0.10),
		Vector3(0.38, 7.35, 0.10), Vector3(0.57, 7.12, 0.10),
		Vector3(1.03, 7.89, 0.11), Vector3(1.13, 7.62, 0.11),
		Vector3(1.86, 8.20, 0.13), Vector3(1.92, 7.98, 0.13),
		Vector3(2.68, 8.34, 0.22), Vector3(2.70, 8.15, 0.22),
	], steel)
	_strip([
		Vector3(2.68, 8.34, 0.22), Vector3(2.70, 8.15, 0.22),
		Vector3(3.37, 8.40, 0.32), Vector3(3.37, 8.15, 0.32),
		Vector3(4.44, 8.36, 0.27), Vector3(4.44, 8.15, 0.27),
		Vector3(4.78, 8.28, 0.09), Vector3(4.78, 8.22, 0.09),
	], graphite, true)
	_strip([
		Vector3(2.92, 8.155, 0.23), Vector3(3.04, 8.04, 0.18),
		Vector3(4.40, 8.155, 0.24), Vector3(4.28, 8.04, 0.18),
	], Color(0.94, 0.93, 0.82, 1.0), true)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _surface.commit_to_arrays(), [], {0.32: _far})
	return mesh
