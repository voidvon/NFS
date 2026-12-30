extends RefCounted
## Compact planting sites from build_woodland.py. Only skyline trees live for
## the whole scene. Other crowns are created and retired with their 250 m cell.

const Grove := preload("res://scripts/longhu_grove.gd")
const FILE := "res://resources/xiamen/xiamen_woodland.bin"
const LOW := 2
const VERGE := 4
var _data := PackedByteArray()
var _count := 0 # Number of sites and byte stride between the four packed planes.
var _cells := {} # Vector4i(first, end of skyline, end of woodland, end of street)
var _blocks := {}
var _mesh: ArrayMesh
var _fill: ShaderMaterial
var _scatter: XiamenScatterManager


func prepare(scatter: XiamenScatterManager, mesh: ArrayMesh, leaves: ShaderMaterial) -> void:
	var f := FileAccess.open(FILE, FileAccess.READ)
	if not f or f.get_buffer(4).get_string_from_ascii() != "XFW1" or f.get_32() != scatter.REGION_CELL:
		push_error("Rebuild the Xiamen woodland with tools/xiamen/rebuild.py")
		return
	_scatter = scatter
	_mesh = mesh
	_fill = leaves.duplicate()
	_fill.set_shader_parameter("canopy_fill", true)
	scatter._world.hill_materials.append(_fill)
	var cell_count := f.get_32()
	_count = f.get_32()
	var index := f.get_buffer(cell_count * 14) # Cell X, Z and five 16-bit population counts.
	if cell_count == 0 or index.size() != cell_count * 14 or _count == 0:
		push_error("Truncated Xiamen woodland index")
		return
	var offset := 0
	var trees := 0
	var sky := 0
	var crowns := 0
	for i in range(0, index.size(), 14):
		var key := Vector2i(index.decode_s16(i), index.decode_s16(i + 2))
		var distant := index.decode_u16(i + 4)
		var woods := distant + index.decode_u16(i + 6) + index.decode_u16(i + 8)
		var end := offset + woods + index.decode_u16(i + 10) + index.decode_u16(i + 12)
		_cells[key] = Vector4i(offset, offset + distant, offset + woods, end)
		if distant:
			var block := Vector2i(floori(key.x / 3.0), floori(key.y / 3.0))
			if not _blocks.has(block):
				_blocks[block] = [] as Array[Vector2i]
			_blocks[block].append(key)
		if end > offset + distant and not scatter._region_data.has(key):
			scatter._region_data[key] = {}
		trees += index.decode_u16(i + 10)
		sky += distant
		crowns += woods
		offset = end
	_data = f.get_buffer(f.get_length() - f.get_position()).decompress(_count * 4, FileAccess.COMPRESSION_DEFLATE)
	if offset != _count or _data.size() != _count * 4:
		_cells.clear()
		_blocks.clear()
		push_error("Invalid Xiamen woodland index")
		return
	scatter._stats["groves"] = crowns
	scatter._stats["skyline"] = sky
	scatter._stats["street_trees"] = trees
	scatter._stats["verges"] = _count - crowns - trees


func build_skyline(slice_frames := false, progress := Callable()) -> void:
	var deadline := Time.get_ticks_usec() + 5500
	var done := 0
	for block: Vector2i in _blocks:
		var count := 0
		for cell: Vector2i in _blocks[block]:
			var span: Vector4i = _cells[cell]
			count += span.y - span.x
		var mm := _batch(count)
		var cursor := 0
		for cell: Vector2i in _blocks[block]:
			var span: Vector4i = _cells[cell]
			_crowns(mm, cell, span.x, span.y, cursor, true)
			cursor += span.y - span.x
		_attach(mm, _scatter._static_root, "HillCanopy_%d_%d" % [block.x, block.y], true)
		done += 1
		if slice_frames and Time.get_ticks_usec() >= deadline:
			if progress.is_valid():
				progress.call(0.34 + 0.10 * done / _blocks.size())
			await _scatter.get_tree().process_frame
			if not is_instance_valid(_scatter) or not _scatter.is_inside_tree():
				return
			deadline = Time.get_ticks_usec() + 5500
	_blocks.clear()


func _batch(n: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _mesh
	mm.instance_count = n
	return mm


func _position(cell: Vector2i, i: int) -> Vector3:
	var h := _data[i + _count * 2] | ((_data[i + _count * 3] & 15) << 8)
	return Vector3(cell.x * XiamenScatterManager.REGION_CELL + _data[i], h * 0.125,
			cell.y * XiamenScatterManager.REGION_CELL + _data[i + _count])


func _crowns(mm: MultiMesh, cell: Vector2i, first: int, end: int, cursor: int, skyline: bool) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 84017 + cell.x * 9031 + cell.y * 7307 + int(skyline)
	for i in range(first, end):
		var p := _position(cell, i)
		var low := _data[i + _count * 3] >> 4 == LOW
		var width := rng.randf_range(1.10, 1.64) * (1.13 if skyline else 1.0)
		var height := rng.randf_range(0.72, 1.03) * width
		if low:
			width *= 0.83
			height *= 0.68
		var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(width, height, width))
		mm.set_instance_transform(cursor, Transform3D(basis, p))
		var warmth := 0.5 + 0.5 * sin(p.x * 0.032 + p.z * 0.056)
		var patch := 0.90 + 0.10 * sin(p.z * 0.045 - p.x * 0.021)
		var light := rng.randf_range(0.45, 0.92) * patch * (1.0 if skyline else 0.81)
		mm.set_instance_color(cursor, Color((0.52 + 0.45 * warmth) * light, light, (1.22 - 0.51 * warmth) * light))
		cursor += 1


func _attach(mm: MultiMesh, parent: Node, label: String, skyline: bool) -> void:
	var node := MultiMeshInstance3D.new()
	node.name = label
	node.multimesh = mm
	if not skyline:
		node.material_override = _fill
	if _scatter._track.has_drive_area:
		node.layers |= Grove.MIRROR_LAYER
	node.lod_bias = 0.48 if OS.has_feature("web") or _scatter._quality == "low" else 0.72
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = 2200.0 if skyline else 930.0
	parent.add_child(node)


func plant_cell(cell: Vector2i, parent: Node) -> void:
	if not _cells.has(cell):
		return
	var span: Vector4i = _cells[cell]
	if span.z > span.y:
		var mm := _batch(span.z - span.y)
		_crowns(mm, cell, span.y, span.z, 0, false)
		_attach(mm, parent, "Woodland", false)
	if span.w > span.z:
		_plant_street(parent, cell, span.z, span.w)


func _plant_street(parent: Node, cell: Vector2i, first: int, end: int) -> void:
	# Share the original Strada mesh and its built-in atlas LOD. Keep a single
	# dominant species on each block to batch both sides of a street together.
	var rng := RandomNumberGenerator.new()
	rng.seed = 118126 + cell.x * 937 + cell.y * 7369
	var id: String = Grove.TREE_PREFIX + Grove.ROADSIDE[rng.randi_range(0, Grove.ROADSIDE.size() - 1)]
	var has_trees := _scatter._proto_parts.has(id)
	var low := _scatter._quality == "low" or OS.has_feature("web")
	for shrub in [false, true]:
		var model: String = id if has_trees else "tree_evergreen"
		if shrub:
			model = Grove.THICKET if _scatter._proto_parts.has(Grove.THICKET) else "bush_b"
		var xforms: Array[Transform3D] = []
		var colors: Array[Color] = []
		for i in range(first, end):
			if (_data[i + _count * 3] >> 4 == VERGE) != shrub:
				continue
			var p := _position(cell, i)
			var size := rng.randf_range(0.69, 0.91) if has_trees else rng.randf_range(1.10, 1.45)
			if shrub:
				size = rng.randf_range(1.25, 1.95) if model == Grove.THICKET else 0.74
			var basis := Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(size, size * rng.randf_range(0.93, 1.18), size))
			xforms.append(Transform3D(basis, p - Vector3.UP * 0.13))
			var light := rng.randf_range(0.82, 1.03)
			colors.append(Color(rng.randf_range(0.77, 1.0) * light, light, rng.randf_range(0.83, 1.0) * light))
		var distance := 215.0 if shrub else (460.0 if low else 600.0)
		_scatter._emit_proto_multimesh(parent, "Street_" + model, model, xforms, colors,
				distance, not shrub and (has_trees or not low))
