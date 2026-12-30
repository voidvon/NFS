extends RefCounted
## Strada roadside vegetation. Use the timed edges in free roam, keeping
## the original Longhu showcase in the two separate race scenes.
const GroveMesh := preload("res://scripts/longhu_grove_mesh.gd")
const GroveShader := preload("res://shaders/longhu_grove.gdshader")
const ROUTE := "stage_07"
const CENTRE := 0.338
const HALF_STEPS := 35  # The road network uses 5 m survey intervals.
const TREE_LIBRARY := "res://resources/xiamen/strada/trees.res"
const TREE_PREFIX := "tree_longhu_"
const MIRROR_LAYER := 1 << 17
const ROADSIDE := ["oak", "maple", "birch"]
const HILLSIDE := ["fir", "cypress"]
const CANOPY := "canopy"
const BANK := "bank"
const THICKET := "bush_longhu_thicket"
const FERN := "bush_longhu_fern"
const BLOOM := "bush_longhu_azalea"
const GRASS := "bush_longhu_grass"

var _scatter: XiamenScatterManager
var _ground: TriangleMesh
var _rng := RandomNumberGenerator.new()
var _stems := {}
var _sign_cells := {}
var _ring_cells := {}
var _strips: Array[Dictionary] = []
var _counts := {}
var _signs := PackedVector3Array()
var _approaches := PackedVector3Array()


func _atlas(id: String) -> Texture2D:
	for part in _scatter._proto_parts.get(id, []):
		if part.mat is ShaderMaterial:
			return part.mat.get_shader_parameter("atlas")
	return null


static func applies(track: HuandaoTrackBuilder) -> bool:
	if track == null:
		return false
	if track.is_stage_track:
		return track.stage_meta.get("id", "") in [ROUTE, "stage_08"]
	return track.has_drive_area


static func load_trees_async(scatter: XiamenScatterManager) -> MeshLibrary:
	var path := TREE_LIBRARY
	if OS.has_feature("web") and not ResourceLoader.exists(path):
		path = await _web_library(scatter)
		if path.is_empty():
			return null
	if ResourceLoader.load_threaded_request(path, "MeshLibrary") != OK:
		push_warning("Cannot request Longhu trees: " + path)
		return null
	while ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		await scatter.get_tree().process_frame
		if not is_instance_valid(scatter) or not scatter.is_inside_tree():
			return null
	return ResourceLoader.load_threaded_get(path) as MeshLibrary


# The Web map payload is separate from the startup PCK. Reuse it within this page.
static var _web_path := ""


static func _web_library(scatter: XiamenScatterManager) -> String:
	if not _web_path.is_empty():
		return _web_path
	var url = JavaScriptBridge.create_object("URL", "map_xiamen/trees.res",
			JavaScriptBridge.get_interface("document").baseURI)
	var request := HTTPRequest.new()
	request.download_file = "user://longhu_trees.res"
	request.timeout = 45.0
	scatter.add_child(request)
	if request.request(str(url.href)) == OK:
		var result: Array = await request.request_completed
		if result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200:
			_web_path = request.download_file
	request.queue_free()
	if _web_path.is_empty():
		push_warning("Failed to load Longhu trees from " + str(url.href))
	return _web_path


func plant(scatter: XiamenScatterManager, ground: TriangleMesh, trees: MeshLibrary) -> void:
	_prepare(scatter, ground, trees)
	for strip in _strips:
		_plant_strip(strip, strip.first, strip.last)


func plant_async(scatter: XiamenScatterManager, ground: TriangleMesh, trees: MeshLibrary,
		progress: Callable) -> void:
	_prepare(scatter, ground, trees)
	var deadline := Time.get_ticks_usec() + 6000
	for k in _strips.size():
		var strip := _strips[k]
		for first in range(strip.first, strip.last, 16):
			_plant_strip(strip, first, mini(first + 16, strip.last))
			if Time.get_ticks_usec() >= deadline:
				if progress.is_valid():
					progress.call(0.48 + 0.16 * float(k) / _strips.size())
				await scatter.get_tree().process_frame
				if not is_instance_valid(scatter) or not scatter.is_inside_tree():
					return
				deadline = Time.get_ticks_usec() + 6000


func _prepare(scatter: XiamenScatterManager, ground: TriangleMesh, trees: MeshLibrary) -> void:
	if ground == null:
		return
	_scatter = scatter
	_ground = ground
	var atlas := _atlas("tree_evergreen")
	var shrubs := _atlas("bush_b")
	if atlas == null or shrubs == null:
		return
	var material := ShaderMaterial.new()
	material.shader = GroveShader
	material.set_shader_parameter("woodland", atlas)
	material.set_shader_parameter("shrubs", shrubs)
	scatter._world.hill_materials.append(material)
	var kit := GroveMesh.new()
	var meshes := {FERN: kit.understory(false), BLOOM: kit.understory(true), GRASS: kit.verge(), THICKET: kit.thicket()}
	for id in meshes:
		scatter._proto_parts[id] = [{"mesh": meshes[id], "mat": material,
			"xform": Transform3D.IDENTITY, "is_foliage": false}]

	if trees != null:
		# Share geometry and textures, but keep fog settings local to this world.
		var tree_material := trees.get_item_mesh(0).surface_get_material(0).duplicate() as ShaderMaterial
		scatter._world.hill_materials.append(tree_material)
		for index in trees.get_item_list():
			var id := TREE_PREFIX + trees.get_item_name(index)
			scatter._proto_parts[id] = [{"mesh": trees.get_item_mesh(index), "mat": tree_material,
				"xform": Transform3D.IDENTITY, "is_foliage": false}]

	_collect_strips(scatter._track)
	_index_signs(scatter._track)
	scatter._stats["longhu"] = _counts


func _collect_strips(track: HuandaoTrackBuilder) -> void:
	var used := {}
	for route in track.get_map_stages():
		var line: PackedVector2Array = route.line
		if line.size() < 2 or route.hws.size() != line.size():
			continue
		if track.is_stage_track:
			if route.id == ROUTE:
				var centre := roundi((line.size() - 1) * CENTRE)
				if centre >= HALF_STEPS and centre + HALF_STEPS < line.size():
					_strips.append({"route": route, "first": centre - HALF_STEPS,
						"last": centre + HALF_STEPS, "id": "M1"})
			continue
		for section in route.sections:
			if used.has(section.id) or section.last <= section.first:
				continue
			used[section.id] = true
			var strip: Dictionary = section.duplicate()
			strip.route = route
			_strips.append(strip)
	if track.is_stage_track:
		return

	# The ring has its own deck. Keep both sides of portals and ramps clear,
	# including where an open street crosses a ramp or runs alongside it.
	var ring := PackedVector2Array()
	var widths := PackedFloat32Array()
	var raised := PackedByteArray()
	for i in track.samples.size():
		var p := track.get_sample_pos(i)
		var pos := Vector2(p.x, p.z)
		var hw := track.get_sample_half_width(i)
		ring.append(pos)
		widths.append(hw)
		raised.append(int(track.samples[i].kind != "open"))
		_index(_ring_cells, pos, 32.0, Vector3(p.x, p.z, hw))
	_strips.append({"id": "ring", "first": 0, "last": ring.size() - 1,
		"route": {"line": ring, "hws": widths, "elevated": raised}})


# Store candidates in adjacent cells once. Each placement then has one lookup
# per exclusion type instead of scanning every stem or road sign on the island.
func _index(grid: Dictionary, p: Vector2, step: float, value: Variant) -> void:
	var key := Vector2i((p / step).floor())
	for z in range(-1, 2):
		for x in range(-1, 2):
			var k := key + Vector2i(x, z)
			if not grid.has(k):
				grid[k] = []
			grid[k].append(value)


func _index_signs(track: HuandaoTrackBuilder) -> void:
	var stations := {}
	for strip in _strips:
		var line: PackedVector2Array = strip.route.line
		for i in range(strip.first, strip.last + 1, 2):
			var key := Vector2i((line[i] / 32.0).floor())
			if not stations.has(key):
				stations[key] = []
			stations[key].append([line, i])
	for board in track.curve_boards:
		var pos := Vector2(board.origin.x, board.origin.z)
		var nearest := -1
		var distance := 32.0 * 32.0
		var path := PackedVector2Array()
		var key := Vector2i((pos / 32.0).floor())
		for z in range(-1, 2):
			for x in range(-1, 2):
				for entry in stations.get(key + Vector2i(x, z), []):
					var line: PackedVector2Array = entry[0]
					var at: int = entry[1]
					var d := line[at].distance_squared_to(pos)
					if d < distance:
						distance = d
						nearest = at
						path = line
		if nearest < 0:
			continue
		_index(_sign_cells, pos, 50.0, _signs.size())
		_signs.append(board.origin)
		for j in [nearest - 8, nearest + 8]:
			var at := path[clampi(j, 0, path.size() - 1)]
			var road := track.nearest_stage_sample(at.x, at.y, 8.0)
			_approaches.append(Vector3(at.x, road.y + 2.5 if road.x < 8.0 else board.origin.y, at.y))


func _plant_strip(strip: Dictionary, first: int, last: int) -> void:
	var line: PackedVector2Array = strip.route.line
	var widths: PackedFloat32Array = strip.route.hws
	var raised: PackedByteArray = strip.route.elevated
	var centre := roundi((line.size() - 1) * CENTRE)
	var mountain: bool = strip.id.begins_with("M") or strip.id in ["F2", "F3", "F4", "S6"]
	var salt := 0 if strip.id == "M1" else str(strip.id).hash()
	for i in range(first, last):
		if not raised.is_empty() and (raised[i] != 0 or raised[i + 1] != 0):
			continue
		var along := line[i].direction_to(line[i + 1])
		var edge := line[i].lerp(line[i + 1], 0.5)
		var hw := maxf(widths[i], widths[i + 1])
		var t := float(i - centre)
		var density := 0.78 if mountain else 0.51
		if strip.id == "M1":
			var showcase := 1.0 - smoothstep(27.0, 35.0, absf(t + 0.5))
			density = showcase if _scatter._track.is_stage_track else maxf(density, showcase)
		for side: int in [-1, 1]:
			var out := along.orthogonal() * side
			# Islands of young growth and sunny gaps continue across cell boundaries.
			_rng.seed = salt + 75131 + i * 937 + side * 37
			var cover := sin(t * 0.43 + 0.87 * side) + 0.52 * cos(t * 0.82)
			var warmth := 0.5 + 0.5 * sin(t * 0.34 - 1.65 * side)
			if _rng.randf() < density * (0.67 + 0.25 * cover):
				var p := edge + out * (hw + _rng.randf_range(3.5, 6.5)) + along * _rng.randf_range(-1.35, 1.35)
				var scale := _rng.randf_range(0.84, 1.24)
				# Where a road sign needs the verge, try the bank instead.
				if not _place(CANOPY, p, scale, warmth):
					_place(CANOPY, p + out * 3.2, scale, warmth)
			for j in (2 if mountain else 0):
				if _rng.randf() < density * 0.79:
					var p := edge + out * (hw + 10.0 + 7.5 * j + _rng.randf_range(-2.6, 3.6))
					_place(BANK, p + along * _rng.randf_range(-2.5, 2.5), _rng.randf_range(0.82, 1.55), warmth)
			_rng.seed = salt + 5393 + i * 223 + side * 61
			var flowers := sin(t * 0.72 + side) > 0.05
			for j in (10 if mountain else 7):
				if _rng.randf() > density * (0.85 + cover * 0.16):
					continue
				var kind := GRASS if j < 4 else (BLOOM if j < 7 and flowers else FERN)
				var offset := _rng.randf_range(1.5, 2.8) if j < 4 else _rng.randf_range(2.55, 5.25)
				var p := edge + along * _rng.randf_range(-2.5, 2.5) + out * (hw + offset)
				_place(kind, p, _rng.randf_range(0.78, 1.51), warmth)
			_rng.seed = salt + 7263 + i * 551 + side * 41
			for j in (4 if mountain else 2):
				if _rng.randf() > density * (0.69 + 0.24 * cover):
					continue
				var p := edge + out * (hw + _rng.randf_range(4.55, 11.24)) + along * _rng.randf_range(-2.7, 2.7)
				_place(THICKET, p, _rng.randf_range(0.93, 1.98), warmth)


func _place(kind: String, p: Vector2, size: float, warmth: float) -> bool:
	const BLOCKED := (XiamenScatterManager.BIT_WATER
		| XiamenScatterManager.BIT_BUILDING | XiamenScatterManager.BIT_TUNNEL_ZONE)
	# BIT_TRACK pads the entire road by several metres. Test the actual
	# drivable corridor instead, including other arms of a hairpin.
	var tree := kind == CANOPY or kind == BANK
	if tree and not _scatter._proto_parts.has(TREE_PREFIX + "oak"):
		return false
	var margin := 2.94 if tree else (1.22 if kind == GRASS else 1.91)
	if _scatter.is_point_blocked(p.x, p.y, BLOCKED):
		return false
	for sample: Vector3 in _ring_cells.get(Vector2i((p / 32.0).floor()), []):
		var limit := sample.z + margin
		if p.distance_squared_to(Vector2(sample.x, sample.y)) < limit * limit + 9.1:
			return false
	if _scatter._track.is_within_stage_corridor(p.x, p.y, margin, 2.55):
		return false
	# The chunk map also contains an obsolete copy of M1. Only use its broad
	# road mask outside the precisely surveyed section.
	if (_scatter.is_point_blocked(p.x, p.y, XiamenScatterManager.BIT_ROAD)
			and not _scatter.is_point_blocked(p.x, p.y, XiamenScatterManager.BIT_TRACK)):
		return false
	var hit := _ground.intersect_segment(Vector3(p.x, 360, p.y), Vector3(p.x, 1, p.y))
	if hit.is_empty():
		return false
	var n: Vector3 = hit.normal
	if n.y < 0.0:
		n = -n
	if n.y < (0.47 if tree else 0.59):
		return false
	var base: Vector3 = hit.position
	# The hillside cut can put roots several metres below the new asphalt.
	if _scatter._track.has_drive_area and _scatter._track.at_street_join(base, margin, 5.0):
		return false
	var height := size
	# Keep the same planting sites when varying species and foliage colour.
	var species := ""
	if tree:
		var selection := RandomNumberGenerator.new()
		selection.seed = hash(p)
		if kind == CANOPY:
			species = ROADSIDE[selection.randi_range(0, ROADSIDE.size() - 1)]
		else:
			species = HILLSIDE[0] if selection.randf() < 0.74 else HILLSIDE[1]
	for i: int in _sign_cells.get(Vector2i((p / 50.0).floor()), []):
		var sign_pos := _signs[i]
		var sign_xz := Vector2(sign_pos.x, sign_pos.z)
		var distance_sq := p.distance_squared_to(sign_xz)
		if tree:
			# The crown on a downhill slope may sit at eye level even when
			# the trunk is well outside the line of sight.
			if distance_sq < 4.8 * 4.8:
				return false
			if distance_sq > 50.0 * 50.0:
				continue
			for j in 2:
				var eye := _approaches[2 * i + j]
				var ray := Vector2(eye.x, eye.z) - sign_xz
				var t := clampf(ray.dot(p - sign_xz) / maxf(ray.length_squared(), 0.01), 0.0, 1.0)
				var sight_y := lerpf(sign_pos.y, eye.y, t)
				var clearance := lerpf(3.55, 1.2, t)
				var lateral := p.distance_to(sign_xz + ray * t)
				if lateral < clearance:
					return false
				var reach := (8.5 if kind == CANOPY else 5.1) * size
				if lateral < clearance + reach and base.y + 15.5 * height > sight_y - 1.8:
					# A higher fork preserves the shade without hiding arrows.
					var low_leaf := 3.5 if kind == CANOPY else (0.34 if species == "cypress" else 2.3)
					height = maxf(height, (sight_y + 1.8 - base.y) / low_leaf)
					if height > size * 1.36:
						return false
		elif distance_sq < 4.5 * 4.5:
			size = minf(size, (sign_pos.y - 1.48 - base.y) / 2.0)
			height = size
			if size < 0.39:
				return false
	if tree:
		for stem: Vector2 in _stems.get(Vector2i((p / 5.0).floor()), []):
			if p.distance_squared_to(stem) < 19.36:
				return false
		var road := _scatter._track.nearest_stage_sample(p.x, p.y, 19.0)
		if road.x < road.z + 8.0 and base.y + 5.6 * height < road.y + 4.4:
			return false
		_index(_stems, p, 5.0, p)
	var tilt := 0.12 if tree else 0.83
	var basis := Basis(Quaternion(Vector3.UP, Vector3.UP.slerp(n, tilt))) * Basis(Vector3.UP, _rng.randf() * TAU)
	basis = basis.scaled_local(Vector3(size * _rng.randf_range(0.86, 1.17), height, size))
	var tint := Color(0.71, 0.95, 0.83).lerp(Color(1.17, 1.03, 0.67), warmth)
	var value: float
	if tree:
		# Strada scatter.js varies pigment separately from the baked branch shade.
		var autumn := _rng.randf() < 0.24 and species == "maple"
		var hue := lerpf(1.169, 1.356, warmth) if autumn else lerpf(0.911, 1.116, warmth)
		tint = Color(hue, 1.025 - hue * 0.025, 1.18 - 0.18 * hue)
		value = _rng.randf_range(0.758, 1.081) * (0.893 if autumn else 1.0)
		kind = TREE_PREFIX + species
	else:
		value = _rng.randf_range(0.80, 1.12)
	var color := Color(tint.r * value, tint.g * value, tint.b * value)
	if kind == BLOOM:
		color.a = 1.0 if warmth > 0.75 else 0.0  # Petal colour, independent of bush tint.
	var sink := 0.08 if tree else 0.075 * size
	var xf := Transform3D(basis, base - Vector3.UP * sink)
	var top := 2.0
	if tree:
		var model: Mesh = _scatter._proto_parts[kind][0].mesh
		top = model.get_aabb().end.y
		# A crown can poke through a bridge even with the trunk off the shoulder.
		var bounds := xf * model.get_aabb()
		var radius := maxf(bounds.size.x, bounds.size.z) * 0.5
		if _scatter._track.under_overpass(base, radius, bounds.end.y - base.y):
			return false
	_scatter._add_to_region(kind, xf, color, 0.52 * size, sink, height * top, kind)
	_counts[kind] = _counts.get(kind, 0) + 1
	return true
