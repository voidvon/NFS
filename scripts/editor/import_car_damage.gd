@tool
extends EditorScenePostImport

## Bake the crushed versions once, alongside the original mesh. All seven
## source models face +X, with the left side at -Z, before the game rigs them.
const SHAPES := [&"CrushFL", &"CrushFR", &"CrushRL", &"CrushRR", &"CrushL", &"CrushR"]


func _post_import(scene: Node) -> Object:
	var bounds := AABB()
	var body: Array[MeshInstance3D] = []
	for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
		var box := mi.transform * mi.get_aabb()
		bounds = bounds.merge(box) if bounds.has_surface() else box
		var label := String(mi.name)
		if label.ends_with("_BODY") or label.begins_with("chassis_") or label.begins_with("lights_") \
				or label.begins_with("glasses_") or label.begins_with("detach_"):
			body.append(mi)

	var ferrari := get_source_file().get_file() == "FERRARI_488_CHALLENGE_EVO.glb"
	if ferrari:
		for mi: MeshInstance3D in body.duplicate():
			if String(mi.name) in ["chassis_carpaint_0", "chassis_details_1", "chassis_tiled_carbon_3"]:
				_split_trim(scene, mi, body)
	for mi in body:
		var source := mi.mesh as ArrayMesh
		var result := ArrayMesh.new()
		result.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED
		for key in SHAPES:
			result.add_blend_shape(key)
		for s in source.get_surface_count():
			var arrays := source.surface_get_arrays(s)
			var mat := source.surface_get_material(s)
			# Generate distance levels before adding shape keys. They share
			# the base vertices, so all levels will follow the same folds.
			var base := ImporterMesh.new()
			base.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
			base.generate_lods(25.0, 60.0, [])
			arrays = base.get_surface_arrays(0)
			var lods := {}
			for i in base.get_surface_lod_count(0):
				lods[base.get_surface_lod_size(0, i)] = base.get_surface_lod_indices(0, i)
			var targets: Array[Array] = []
			for key in SHAPES.size():
				targets.append(_crushed_shape(arrays, bounds, key))
			result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, targets, lods)
			result.surface_set_material(s, mat)
			result.surface_set_name(s, source.surface_get_name(s))
		mi.mesh = result
	return scene


# A common displacement field keeps trim, lights and the livery attached
# across UV/material seams. Reorient the normals along the bent sheet.
func _crushed_shape(arrays: Array, bounds: AABB, key: int) -> Array:
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX].duplicate()
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL].duplicate()
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT].duplicate()
	var origin := bounds.get_center()
	origin.y = bounds.position.y
	var half_length := bounds.size.x * 0.5
	const EPS := 0.003
	for i in verts.size():
		var p := verts[i] - origin
		var offset := _fold(p, half_length, key)
		if offset == Vector3.ZERO:
			continue
		verts[i] += offset
		var t := Vector3(tangents[i*4], tangents[i*4+1], tangents[i*4+2])
		var b := normals[i].cross(t)
		t = (t * EPS + _fold(p + t * EPS, half_length, key) - offset).normalized()
		b = b * EPS + _fold(p + b * EPS, half_length, key) - offset
		normals[i] = t.cross(b).normalized()
		tangents[i*4] = t.x
		tangents[i*4+1] = t.y
		tangents[i*4+2] = t.z
	var shape := []
	shape.resize(Mesh.ARRAY_MAX)
	shape[Mesh.ARRAY_VERTEX] = verts
	shape[Mesh.ARRAY_NORMAL] = normals
	shape[Mesh.ARRAY_TANGENT] = tangents
	return shape


func _fold(p: Vector3, half_length: float, key: int) -> Vector3:
	var side := -1.0 if key % 2 == 0 else 1.0
	if key >= 4:
		# Keep the wheel arches and the glass line in place.
		var door := smoothstep(0.52, 0.87, side*p.z) * (1.0 - smoothstep(0.56, 1.16, absf(p.x)))
		door *= smoothstep(0.12, 0.48, p.y) * (1.0 - smoothstep(0.62, 0.95, p.y))
		var edge := maxf(0.0, 1.0 - absf(p.y - 0.54 + 0.13*p.x) * 7.0)
		return Vector3(0.0, -0.045, -side * (0.13 + 0.095*edge)) * door

	# Fold the leading panel back towards the axle. Two oblique ridges
	# lift the bonnet behind the collapsed nose, tapering off at the cowl.
	var front := key < 2
	var axis := 1.0 if front else -1.0
	var depth := half_length - p.x * axis
	if depth >= 1.35:
		return Vector3.ZERO
	var weight := smoothstep(-0.56, 0.56, side*p.z)
	var outer := smoothstep(0.58, 0.94, absf(p.z))
	var crush := 1.0 - smoothstep(0.0, 1.12, depth)
	var crease := depth + 0.19*p.z + 0.055*sin(9.0*p.z)
	var fold := 0.205 * maxf(0.0, 1.0 - absf(crease - 0.57)*3.15)
	fold -= 0.092 * maxf(0.0, 1.0 - absf(crease - 0.26)*4.5)
	fold *= smoothstep(0.3, 0.63, p.y) * (1.0 - outer * 0.82)
	var up := fold - crush * clampf(p.y - 0.28, -0.15, 0.42) * 0.34
	var inward := crush * (0.42 - 0.23*outer)
	return Vector3(-axis*inward, up, -p.z*crush*0.085) * weight * (1.0 if front else 0.8)


# The 488's mirrors and front splitter are separate islands inside three
# chassis meshes. Group connected triangles by position across UV seams.
func _split_trim(scene: Node, mi: MeshInstance3D, body: Array[MeshInstance3D]) -> void:
	var arrays := mi.mesh.surface_get_arrays(0)
	var mat := mi.mesh.surface_get_material(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var faces := {}
	for i in indices.size():
		var p := verts[indices[i]]
		if not faces.has(p):
			faces[p] = []
		faces[p].append(i - i % 3)
	var groups := {"": PackedInt32Array()}
	var visited := {}
	for i in range(0, indices.size(), 3):
		if visited.has(i):
			continue
		var stack: Array[int] = [i]
		var chunk := PackedInt32Array()
		var box := AABB(verts[indices[i]], Vector3.ZERO)
		while not stack.is_empty():
			var face: int = stack.pop_back()
			if visited.has(face):
				continue
			visited[face] = true
			for j in range(face, face + 3):
				var p := verts[indices[j]]
				box = box.expand(p)
				chunk.append(indices[j])
				if faces.has(p):
					stack.append_array(faces[p])
					faces.erase(p)
		var prefix := ""
		if box.position.x > 0.38 and box.end.x < 0.73 and box.position.y > 0.66 and box.end.y < 0.92 and absf(box.get_center().z) > 0.94:
			prefix = "detach_mirror_L_" if box.get_center().z < 0.0 else "detach_mirror_R_"
		elif mat.resource_name == "tiled_carbon" and box.position.x > 1.97 and box.size.z > 1.6:
			# Keep the upper intake surrounds on the chassis when the lip breaks.
			groups["detach_splitter_"] = PackedInt32Array()
			for j in range(0, chunk.size(), 3):
				var top := maxf(verts[chunk[j]].y, maxf(verts[chunk[j+1]].y, verts[chunk[j+2]].y))
				var target := "detach_splitter_" if top < 0.23 else ""
				groups[target].append_array(chunk.slice(j, j+3))
			continue
		if not groups.has(prefix):
			groups[prefix] = PackedInt32Array()
		groups[prefix].append_array(chunk)
	for prefix: String in groups:
		arrays[Mesh.ARRAY_INDEX] = groups[prefix]
		var part := SurfaceTool.new()
		part.create_from_arrays(arrays)
		part.deindex()
		part.index()
		part.set_material(mat)
		if prefix.is_empty():
			mi.mesh = part.commit()
			continue
		var trim := MeshInstance3D.new()
		trim.name = prefix + mat.resource_name
		trim.mesh = part.commit()
		trim.transform = mi.transform
		mi.get_parent().add_child(trim)
		trim.owner = scene
		if prefix == "detach_splitter_":
			body.append(trim)
