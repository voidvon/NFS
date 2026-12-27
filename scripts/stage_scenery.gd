extends RefCounted

# Per-edge planting palette, understorey, interval in 5 m samples and scenic accent.
const PROFILES := {
	"S1": ["tree_palm", "flowerbed", 4, "bus_stop"],
	"S2": ["tree_palm", "rock_coastal_a", 4, "park_bench"],
	"S3": ["tree_green", "plant_potted_a", 3, "bus_stop"],
	"S4": ["tree_evergreen", "bush_b", 3, "rock_mountain_med"],
	"S5": ["tree_green", "flowerbed", 3, "bldg_chn_pavilion"],
	"S6": ["tree_evergreen", "rock_mountain_small", 2, "bldg_chn_pavilion"],
	"S7": ["tree_green", "plant_potted_b", 4, "bus_stop"],
	"F1": ["tree_palm", "rock_coastal_b", 4, "park_bench"],
	"F2": ["tree_evergreen", "bush_b", 2, "rock_mountain_med"],
	"F3": ["tree_green", "bush_c", 2, "rock_mountain_med"],
	"F4": ["tree_evergreen", "bush_d", 3, "rock_mountain_small"],
	"M1": ["tree_pine_chn", "rock_mountain_small", 3, "rock_mountain_med"],
	"M2": ["tree_pink", "bush_c", 2, "bldg_chn_pavilion"],
	"M3": ["tree_evergreen", "bush_d", 3, "bldg_chn_pavilion"],
	"M4": ["tree_pine_chn", "rock_mountain_med", 5, "rock_mountain_big"],
}
const BLOCKED := (
	XiamenScatterManager.BIT_BUILDING
	| XiamenScatterManager.BIT_ROAD
	| XiamenScatterManager.BIT_WATER
	| XiamenScatterManager.BIT_TUNNEL_ZONE
)
const UP := Vector3.UP
# Single-channel lettering baked by tools/xiamen/build_street_labels.py.
const LABEL_EDGES := ["S1", "S2", "S3", "S4", "S5", "S6", "S7", "F1", "F2", "F3", "F4", "M1", "M2", "M3", "M4"]
const LABEL_FINISH := 32
var world: XiamenWorldManager
var track: HuandaoTrackBuilder
var material := ShaderMaterial.new()
var terrain_cells := {}
var faces := PackedVector3Array()
var _terrain := TriangleMesh.new()
var _regions := {}
var _decks := {}
var _edge_ids := PackedStringArray()
var _bounds := {}
var _occupied := {}
var _chevrons := {}
var _signs := {}
var _street_boards := {}
var _low := false
var _count := 0


func _init(owner_world: XiamenWorldManager, route: HuandaoTrackBuilder) -> void:
	world = owner_world
	track = route
	material.shader = preload("res://shaders/stage_scenery.gdshader")
	material.set_shader_parameter("granite", world._load_hq_tex("rock_granite_wall_a.png"))
	material.set_shader_parameter("stone", world._load_tex("facade_brick_stone.png"))
	material.set_shader_parameter("concrete", world._load_tex("bridge_concrete.png"))
	material.set_shader_parameter("shopfront", world._load_tex("facade_modern_01.png"))
	material.set_shader_parameter("lettering", world._load_tex("street_labels.png"))
	# The baked road cut is up to several metres below the raw DEM. Index only
	# nearby terrain triangles so roots sit on the actual surface, even at hairpins.
	var last := Vector2i(99999, 99999)
	for s in track.samples:
		var cell := Vector2i(floori(s.x / 64.0), floori(s.z / 64.0))
		if cell != last:
			for x in range(-2, 3):
				for z in range(-2, 3):
					terrain_cells[cell + Vector2i(x, z)] = true
			last = cell


func prepare(scatter: XiamenScatterManager) -> void:
	_low = scatter._quality == "low" or OS.has_feature("web")
	if not faces.is_empty():
		_terrain.create_from_faces(faces)
	faces.clear()
	terrain_cells.clear()
	for cv in track.stage_meta.get("chevrons", []):
		_chevrons[Vector2i(int(cv[0]), int(cv[1]))] = true
	_edge_ids.resize(track.samples.size())
	var spans: Array = track.stage_meta.label_spans
	for k in mini(spans.size(), track.stage_meta.edges.size()):
		var span: Array = spans[k]
		for i in range(int(span[0]), mini(int(span[1]) + 1, _edge_ids.size())):
			_edge_ids[i] = track.stage_meta.edges[k].id
	var next_km := 1
	var next_warning := 130.0
	var start := track.get_sample_distance(track.get_start_sample_index())
	for i in track.samples.size() - 1:
		var meters := track.get_sample_distance(i) - start
		if not track.has_roadblock(i, 1) and not _chevrons.has(Vector2i(i, 1)) and i < track.get_finish_sample_index() - 15:
			if meters >= 1000.0 * next_km:
				_signs[i] = next_km
				next_km += 1
			elif meters >= next_warning and i + 12 < track.samples.size():
				if track.get_sample_fwd(i).dot(track.get_sample_fwd(i + 12)) < 0.3:
					_signs[i] = -1
					next_warning = meters + 300.0
		var rk := scatter._pos_to_region(track.get_sample_pos(i))
		if not _regions.has(rk):
			_regions[rk] = []
		_regions[rk].append(i)
		# Some bridge cells have no trees, but still need the road trim.
		if not scatter._region_data.has(rk):
			scatter._region_data[rk] = {}
	# Place a name once per road, outside the barrier. Omit crowded bends
	# and avoid gantries, warning boards, kilometre markers and lamp posts.
	var lamps := track.lamp_indices
	for span: Array in spans:
		var first := maxi(int(span[0]) + 12, track.get_start_sample_index() + 24)
		var last := mini(int(span[1]), track.get_finish_sample_index() - 20)
		for i in range(first, mini(last, first + 40)):
			var row := LABEL_EDGES.find(_edge_ids[i])
			if row < 0 or track.get_sample_fwd(i - 4).dot(track.get_sample_fwd(i + 5)) < 0.94:
				continue
			if lamps.has(i - 1) or lamps.has(i) or lamps.has(i + 1) or lamps.has(i + 2):
				continue
			var blocked := false
			for j in range(i - 5, i + 6):
				if track.has_roadblock(j, 1) or _chevrons.has(Vector2i(j, 1)) or _signs.has(j):
					blocked = true
					break
			if blocked:
				continue
			var out := track.get_sample_right(i)
			var foot := track.get_sample_pos(i).lerp(track.get_sample_pos(i + 1), 0.5)
			var pos := foot + out * (track.get_sample_half_width(i) + 5.4)
			if scatter.is_point_blocked(pos.x, pos.z, XiamenScatterManager.BIT_BUILDING):
				continue
			if clear_of_track(pos, 1.3) and _ground(pos).y < pos.y + 1.3:
				_street_boards[i] = row
				break
	for mid in scatter._proto_parts:
		var bounds := AABB()
		for part in scatter._proto_parts[mid]:
			bounds = bounds.merge(part.xform * part.mesh.get_aabb())
		_bounds[mid] = bounds
	for id in track.stage_edges:
		if PROFILES.has(id):
			_plant_edge(scatter, id, track.stage_edges[id].pts)
	_occupied.clear()
	scatter._stats["trackside"] = _count
	scatter._stats["road_regions"] = _regions.size()


func _ground(p: Vector3) -> Vector3:
	var hit := _terrain.intersect_segment(p + UP * 160.0, p - UP * 180.0)
	return hit.position if not hit.is_empty() else Vector3(p.x, world.sample_terrain_y(p.x, p.z), p.z)


func clear_of_track(p: Vector3, radius: float) -> bool:
	# During mountain planting the corridor grid is still available. Only
	# groves near the route need a precise search through road samples.
	if not terrain_cells.is_empty() and not terrain_cells.has(Vector2i(floori(p.x / 64.0), floori(p.z / 64.0))):
		return true
	# A segment is at most 5.02 m. Inflate by its half-step in quadrature
	# to cover the gap between nearest samples using each sample's exact local half-width.
	return not track.is_within_stage_corridor(p.x, p.z, 1.65 + radius, 2.55)


func _place(
	scatter: XiamenScatterManager, mid: String, p: Vector3, outward: Vector3, size: float, angle: float
) -> bool:
	if not _bounds.has(mid) or scatter.is_point_blocked(p.x, p.z, BLOCKED):
		return false
	var box: AABB = _bounds[mid]
	var radius := Vector2(maxf(-box.position.x, box.end.x), maxf(-box.position.z, box.end.z)).length() * size
	if mid == "bldg_chn_pavilion":
		radius = maxf(radius, 5.7)
	if not clear_of_track(p, radius):
		return false
	var cell := Vector2i(floori(p.x / 16.0), floori(p.z / 16.0))
	var hard := (
		mid
		in ["park_bench", "bus_stop", "bldg_chn_pavilion", "flowerbed", "plant_potted_a", "plant_potted_b"]
	)
	var footprint := radius if hard else radius * 0.55
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for other: Vector3 in _occupied.get(cell + Vector2i(dx, dz), []):
				if Vector2(p.x - other.x, p.z - other.z).length() < footprint + other.y:
					return false
	var base := _ground(p)
	if base.y < 0.12 or not scatter.is_dry_ocean(p.x, p.z):
		return false
	var sink := 0.12
	if hard:
		var tangent := outward.cross(UP)
		for d: Vector3 in [tangent, -tangent, outward, -outward]:
			var probe := p + d * radius * 0.83
			if absf(_ground(probe).y - base.y) > 0.43 or scatter.is_point_blocked(probe.x, probe.z, BLOCKED):
				return false
	elif mid.begins_with("rock"):
		sink = box.size.y * size * 0.27
	var basis := Basis.looking_at(-outward, UP) if hard else Basis(UP, angle)
	if mid == "park_bench":
		basis = Basis.looking_at(outward.cross(UP), UP)
	if mid == "bldg_chn_pavilion":
		var key := scatter._pos_to_region(base)
		if not _decks.has(key):
			_decks[key] = []
		base.y += 0.50
		_decks[key].append(Transform3D(basis, base))
	var stretch := Vector3.ONE
	if mid.begins_with("tree_"):
		# Vary crown proportions inside the horizontal clearance checked above.
		stretch = Vector3(0.94 + 0.06 * sin(angle), 0.99 + 0.13 * cos(3.0 * angle), 1.0)
	var xf := Transform3D(basis.scaled(stretch * size), base - UP * sink)
	var tone := 0.89 + 0.10 * sin(angle * 3.0)
	var tint := Color(tone, tone * 1.03, tone * 0.96)
	scatter._add_to_region(mid, xf, tint, radius, sink, box.size.y * size * stretch.y, "stage_" + mid)
	if not _occupied.has(cell):
		_occupied[cell] = []
	_occupied[cell].append(Vector3(p.x, footprint, p.z))
	_count += 1
	return true


func _plant_edge(scatter: XiamenScatterManager, id: String, pts: Array) -> void:
	var palette: Array = PROFILES[id]
	var woodland := id in ["S4", "S6", "F2", "F3", "F4", "M1", "M2", "M3", "M4"]
	var rng := RandomNumberGenerator.new()
	rng.seed = id.hash()
	var last_feature := -60
	for i in range(1, pts.size() - 1):
		var xyz: Array = pts[i]
		var p := Vector3(xyz[0], xyz[1], xyz[2])
		var prev: Array = pts[i - 1]
		var next: Array = pts[i + 1]
		var right := Vector3(prev[2] - next[2], 0, next[0] - prev[0]).normalized()
		if right.is_zero_approx():
			continue
		for sign_i: int in [-1, 1]:
			var outward := right * sign_i
			var angle := rng.randf() * TAU
			var wave := sin(i * 0.089 + sign_i * 2.0)
			var bridge := xyz.size() > 3 and int(xyz[3]) != 0
			var edge_hw := float(xyz[4]) if xyz.size() >= 5 else 6.5
			var offset := (edge_hw + 14.5) if bridge else (edge_hw + 8.3)
			if i - last_feature >= 72 and i % 3 == 0:
				var feature: String = palette[3]
				var scale := 0.48 if feature.begins_with("bldg") or feature.ends_with("big") else 0.87
				if _place(scatter, feature, p + outward * (offset + 5.0), outward, scale, angle):
					last_feature = i
			var along := outward.cross(UP)
			var drift := 2.4 * sin(angle * 2.0)
			if (i + sign_i) % int(palette[2]) == 0 and wave > -0.85:
				var mid: String = palette[0]
				if id == "M2" and (wave < 0.2 or sin(angle) > 0.55):
					mid = "tree_green"
				elif woodland and cos(angle * 3.0) > 0.45:
					mid = "tree_green" if mid == "tree_evergreen" else "tree_evergreen"
				var size := 0.94 + 0.20 * cos(angle)
				if mid == "tree_pine_chn":
					size *= 0.67
				elif mid == "tree_evergreen":
					size *= 1.38
				var trunk := p + outward * (offset + 3.5 + 2.7 * sin(angle)) + along * drift
				_place(scatter, mid, trunk, outward, size, angle)
				if not _low and wave > -0.12 and not bridge:
					var back := "tree_evergreen" if woodland else mid
					var height := 1.78 + 0.46 * sin(angle) if woodland else size * 1.08
					_place(scatter, back, p + outward * (edge_hw + 21.5 + 5.0 * cos(angle)) - along * drift, outward, height, angle + 2.4)
			# Lower branches and shrubs grow in pockets with occasional open views.
			if woodland and not bridge and wave + 0.55 * cos(angle) > -0.18:
				var shrub := p + outward * (edge_hw + 9.9 + 3.4 * cos(angle)) - along * drift
				_place(scatter, "bush_b", shrub, outward, 0.76 + 0.35 * sin(angle), angle)
				if not _low and sin(angle) > -0.12:
					_place(scatter, "bush_d", shrub + outward * 3.8 + along * 2.2, outward, 1.23, angle + 1.3)
			if id in ["S3", "S4", "S5", "S7"] and not bridge and i % 5 == 0:
				_place(scatter, "tree_green", p + outward * (edge_hw + 26.5 + 4.0 * sin(angle)), outward, 1.2, angle)
			if not bridge and wave > 0.3 and not _low and i % 3 == 1:
				_place(scatter, "bush_c", p + outward * (edge_hw + 8.5 + sin(angle)), outward, 0.88, angle)
			if bridge or (i + sign_i) % (3 if _low else 2) != 0:
				continue
			var under: String = palette[1]
			if id == "S5" and i % 19 == 0:
				under = "park_bench"
			elif wave < -0.35:
				under = "bush_c"
			var size := 0.69 + 0.18 * sin(angle)
			_place(scatter, under, p + outward * (edge_hw + 5.3 + cos(angle)), outward, size, angle)


# One opaque surface per streaming cell. UV2 stores the finish and emissive gain.
func _quad(
	st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, finish := 0.0, glow := 0.0
) -> void:
	var normal := (d - a).cross(b - a)
	if normal.length_squared() < 0.00000001:
		return
	st.set_normal(normal.normalized())
	st.set_color(color)
	st.set_uv2(Vector2(finish, glow))
	var w := 1.0 if finish >= LABEL_FINISH else a.distance_to(b)
	var h := 1.0 if finish >= LABEL_FINISH else a.distance_to(d)
	st.set_uv(Vector2.ZERO)
	st.add_vertex(a)
	st.set_uv(Vector2(w, 0))
	st.add_vertex(b)
	st.set_uv(Vector2(w, h))
	st.add_vertex(c)
	st.add_vertex(c)
	st.set_uv(Vector2(0, h))
	st.add_vertex(d)
	st.set_uv(Vector2.ZERO)
	st.add_vertex(a)


func _strip(
	st: SurfaceTool,
	a: Vector3,
	b: Vector3,
	ra: Vector3,
	rb: Vector3,
	from: Vector2,
	to: Vector2,
	color: Color,
	finish := 0.0,
	glow := 0.0
) -> void:
	_quad(
		st,
		a + ra * from.x + UP * from.y,
		b + rb * from.x + UP * from.y,
		b + rb * to.x + UP * to.y,
		a + ra * to.x + UP * to.y,
		color,
		finish,
		glow
	)


func advance_region(batch: XiamenScatterManager.RegionBatch, deadline: int) -> bool:
	if not _regions.has(batch.key) and not _decks.has(batch.key):
		return true
	if deadline and Time.get_ticks_usec() >= deadline:
		return false
	# Keep one mesh per region. A warp that discards the region also drops its surface.
	if batch.roadside == null:
		batch.roadside = SurfaceTool.new()
		batch.roadside.begin(Mesh.PRIMITIVE_TRIANGLES)
		for deck: Transform3D in _decks.get(batch.key, []):
			_viewing_deck(batch.roadside, deck)
	var samples: Array = _regions.get(batch.key, [])
	while batch.road_cursor < samples.size():
		if deadline and Time.get_ticks_usec() >= deadline:
			return false
		var i: int = samples[batch.road_cursor]
		_roadside(batch.roadside, i, -1)
		_roadside(batch.roadside, i, 1)
		batch.road_cursor += 1
	if deadline and Time.get_ticks_usec() >= deadline:
		return false
	commit(batch.roadside, batch.node, "Roadside", 310.0 if _low else 465.0)
	return true


func _viewing_deck(st: SurfaceTool, xf: Transform3D) -> void:
	var x := xf.basis.x * 4.0
	var z := xf.basis.z * 4.0
	var corners := [xf.origin - x - z, xf.origin + x - z, xf.origin + x + z, xf.origin - x + z]
	_quad(st, corners[0], corners[1], corners[2], corners[3], Color(0.78, 0.73, 0.61), 2)
	for j in 4:
		var a: Vector3 = corners[j]
		var b: Vector3 = corners[(j + 1) % 4]
		_quad(st, a, b, b - UP * 2.0, a - UP * 2.0, Color(0.62, 0.57, 0.52), 2)
		if j != 0:
			_quad(st, a, b, b + UP * 0.65, a + UP * 0.65, Color(0.33, 0.22, 0.15))
			_quad(
				st, a + UP * 0.65, b + UP * 0.65, b + UP * 0.75, a + UP * 0.75, Color(1, 0.55, 0.21), 0, 1.2
			)


func commit(st: SurfaceTool, parent: Node3D, label: String, distance: float) -> void:
	st.index()
	var node := MeshInstance3D.new()
	node.name = label
	node.mesh = st.commit()
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.visibility_range_end = distance
	node.visibility_range_end_margin = 20.0
	parent.add_child(node)


func _roadside(st: SurfaceTool, i: int, side: int) -> void:
	var id := _edge_ids[i]
	var upland := id.begins_with("M") or id in ["S6", "F2", "F3", "F4"]
	var waterside := id in ["S1", "S2", "S5", "S7", "F1"]
	var ra := track.get_sample_right(i) * side
	var rb := track.get_sample_right(i + 1) * side
	var width_a := track.get_sample_half_width(i) + 1.4
	var width_b := track.get_sample_half_width(i + 1) + 1.4
	var a := track.get_sample_pos(i) + ra * width_a
	var b := track.get_sample_pos(i + 1) + rb * width_b
	var bridge: bool = track.samples[i].kind == "bridge"
	var bend := (track.get_sample_fwd(i + 1) - track.get_sample_fwd(i)).dot(ra)
	var outside := bend < -0.075 or _chevrons.has(Vector2i(i, side))
	# A recessed grate and contrasting curb sit on the existing sloping shoulder.
	_strip(st, a, b, ra, rb, Vector2(-1.28, 0.015), Vector2(-1.02, 0.025), Color(0.13, 0.15, 0.16), 3)
	_strip(
		st,
		a,
		b,
		ra,
		rb,
		Vector2(-0.99, 0.03),
		Vector2(-0.66, 0.045),
		Color(0.67, 0.34, 0.052) if outside else Color(0.35, 0.33, 0.29),
		4
	)
	if i % 23 == 7:
		_strip(
			st,
			a.lerp(b, 0.18),
			a.lerp(b, 0.71),
			ra,
			rb,
			Vector2(-1.87, 0.012),
			Vector2(-1.44, 0.012),
			Color(0.21, 0.22, 0.24),
			1
		)
	# Junctions already have a full-width closure; leave its reflective face clear.
	if track.has_roadblock(i, side):
		if not track.has_roadblock(i - 1, side):
			_crash_drum(st, a.lerp(b, 0.10), b - a, ra)
		if not track.has_roadblock(i + 1, side):
			_crash_drum(st, a.lerp(b, 0.90), b - a, rb)
		return
	# Folded steel profile over the existing solid barrier, retaining its collision plane.
	if upland or bridge:
		_strip(st, a, b, ra, rb, Vector2(-0.035, 0.48), Vector2(-0.14, 0.65), Color(0.15, 0.16, 0.17), -1)
		_strip(st, a, b, ra, rb, Vector2(-0.14, 0.65), Vector2(-0.035, 0.78), Color(0.29, 0.30, 0.31), -1)
	_strip(st, a, b, ra, rb, Vector2(-0.06, 0.94), Vector2(0.16, 0.94), Color(0.26, 0.27, 0.27), -1)
	if waterside or outside:
		# Short reflective inserts instead of a continuous luminous ribbon.
		var tint := Color(0.90, 0.35, 0.03) if outside else Color(0.61, 0.72, 0.76)
		_strip(
			st, a.lerp(b, 0.43), a.lerp(b, 0.57), ra.lerp(rb, 0.43), ra.lerp(rb, 0.57),
			Vector2(-0.03, 0.817), Vector2(-0.03, 0.896), tint, 0, 0.84
		)
	if (
		(i % (2 if upland else 4) == 0 or outside)
		and not _chevrons.has(Vector2i(i, side))
		and not _signs.has(i)
		and not _street_boards.has(i)
	):
		var mid := a.lerp(b, 0.52)
		var out := ra.lerp(rb, 0.52).normalized()
		var wing := (b - a).normalized() * 0.065 + out * 0.085
		var pole := mid - out * 0.02
		_quad(
			st,
			pole - wing + UP * 0.91,
			pole + wing + UP * 0.91,
			pole + wing + UP * 1.46,
			pole - wing + UP * 1.46,
			Color(0.85, 0.84, 0.73),
			5
		)
	if side == 1 and _signs.has(i):
		_marker(st, a.lerp(b, 0.5) + ra * 0.21, ra, _signs[i])
	if side == 1 and _street_boards.has(i):
		_street_board(st, a.lerp(b, 0.5), ra, _street_boards[i])
	if bridge:
		return
	if upland:
		_cut(st, a, b, ra, rb, id)
	elif bend < 0.12 and clear_of_track(a + ra * 2.2, 1.15) and clear_of_track(b + rb * 2.2, 1.15):
		# Pavement with a return down to the recessed terrain.
		var pa := a + ra * 2.7
		var pb := b + rb * 2.7
		_quad(st, a, b, pb, pa, Color(0.61, 0.59, 0.53), 2)
		_quad(st, pa, pb, pb - UP * 2.3, pa - UP * 2.3, Color(0.35, 0.33, 0.30), 2)


func _crash_drum(st: SurfaceTool, base: Vector3, along: Vector3, out: Vector3) -> void:
	# The back sits flush against the panel, entirely within the curb strip.
	var x := Vector3(along.x, 0, along.z).normalized() * 0.32
	var z := -out * 0.32
	var lip := UP * 0.89
	var rim := [base - x, base - x * 0.71 + z * 0.71, base + z, base + x * 0.71 + z * 0.71, base + x]
	for j in 4:
		var a: Vector3 = rim[j]
		var b: Vector3 = rim[j + 1]
		_quad(st, a, b, b + lip, a + lip, Color(0.95, 0.24, 0.012), 7)
	_quad(st, rim[0] + lip, rim[1] + lip, rim[2] + lip, base + lip, Color(0.14, 0.14, 0.13))
	_quad(st, base + lip, rim[2] + lip, rim[3] + lip, rim[4] + lip, Color(0.14, 0.14, 0.13))


func _cut(st: SurfaceTool, a: Vector3, b: Vector3, ra: Vector3, rb: Vector3, id: String) -> void:
	# Start and end at the same cross-section as adjoining segments. A downhill
	# shoulder falls away into gravel instead of carrying a wall across the view.
	var foot_a := a + ra * 1.6
	var foot_b := b + rb * 1.6
	var far_a := a + ra * 5.0
	var far_b := b + rb * 5.0
	if not clear_of_track(foot_a, 0.5) or not clear_of_track(foot_b, 0.5):
		return
	var ground_a := _ground(foot_a)
	var ground_b := _ground(foot_b)
	_quad(
		st, a - UP * 0.1, b - UP * 0.1, ground_b - UP * 0.3, ground_a - UP * 0.3, Color(0.57, 0.53, 0.44), 1
	)
	var rise_a := world.sample_terrain_y(far_a.x, far_a.z) - a.y
	var rise_b := world.sample_terrain_y(far_b.x, far_b.z) - b.y
	if maxf(rise_a, rise_b) <= 1.0 or not clear_of_track(far_a, 2.65) or not clear_of_track(far_b, 2.65):
		return
	if not clear_of_track((far_a + far_b) * 0.5, 2.65):
		return
	var ha := clampf((rise_a - 1.0) * 1.32, 0.0, 7.5)
	var hb := clampf((rise_b - 1.0) * 1.32, 0.0, 7.5)
	var top_a := foot_a + ra * (0.32 * ha) + UP * ha
	var top_b := foot_b + rb * (0.32 * hb) + UP * hb
	var rock := ha + hb > 5.0 or id == "M4"
	var tone := Color(0.70, 0.79, 0.71) if id in ["F2", "M3"] else Color(0.94, 0.86, 0.76)
	_quad(st, ground_a - UP, ground_b - UP, top_b, top_a, tone, 1 if rock else 2)
	_quad(st, top_a, top_b, _ground(far_b) - UP * 0.45, _ground(far_a) - UP * 0.45, tone, 1)


# Attach a recessed shop window, striped canvas and projecting sign only to
# existing road-facing buildings. Their streaming lifetime follows the building.
func storefront(st: SurfaceTool, pts: PackedVector2Array, base: float, seed: int) -> bool:
	var best := 38.0
	var left := Vector3.ZERO
	var right := Vector3.ZERO
	var out := Vector3.ZERO
	for j in pts.size():
		var a := pts[j]
		var b := pts[(j + 1) % pts.size()]
		var axis := b - a
		if axis.length() < 6.0:
			continue
		var mid := (a + b) * 0.5
		var facing := Vector2(-axis.y, axis.x).normalized()
		var front := mid + facing * 2.0
		var dist := world._nearest_stage_sample(mid.x, mid.y, best)
		if dist.x >= best or absf(dist.y - base) > 4.2:
			continue
		if world._nearest_stage_sample(front.x, front.y, best).x > dist.x - 1.15:
			continue
		var half := axis.normalized() * minf(8.0, axis.length() * 0.42)
		left = Vector3(mid.x - half.x, base, mid.y - half.y)
		right = Vector3(mid.x + half.x, base, mid.y + half.y)
		out = Vector3(facing.x, 0, facing.y)
		best = dist.x
	if best == 38.0:
		return false
	for k in 6:
		if not clear_of_track(left.lerp(right, k / 5.0) + out * 1.9, 0.8):
			return false
	var canvas: Color = [
		Color(0.62, 0.09, 0.045), Color(0.03, 0.32, 0.32), Color(0.84, 0.42, 0.07), Color(0.1, 0.21, 0.42)
	][seed % 4]
	var frame := Color(0.09, 0.10, 0.105)
	var glass := Color(0.13, 0.23, 0.26) if seed % 3 == 0 else Color(0.32, 0.22, 0.13)
	_strip(st, left, right, out, out, Vector2(0.39, -0.3), Vector2(0.39, 2.85), frame)
	var bays := maxi(2, roundi(left.distance_to(right) / 2.6))
	for bay in bays:
		var a := left.lerp(right, (bay + 0.04) / bays)
		var b := left.lerp(right, (bay + 0.96) / bays)
		_strip(
			st,
			a,
			b,
			out,
			out,
			Vector2(0.425, 0.21),
			Vector2(0.425, 2.6),
			glass,
			9,
			1.1 if (bay + seed) % 4 else 0.14
		)
		if bay % 2 == 0:
			_strip(st, a, b, out, out, Vector2(0.45, 2.25), Vector2(0.45, 2.33), Color(1, 0.78, 0.49), 0, 1.8)
	_strip(st, left, right, out, out, Vector2(0.26, 3.38), Vector2(1.79, 2.86), canvas, 6)
	_strip(st, left, right, out, out, Vector2(1.79, 2.86), Vector2(1.79, 2.58), canvas, 6)
	var anchor := left.lerp(right, 0.12) + UP * 3.83
	var blade := anchor + out * 1.76
	var lettering := LABEL_FINISH + LABEL_EDGES.size() + seed % 5
	_quad(st, anchor, blade, blade + UP * 0.86, anchor + UP * 0.86, canvas, lettering, 0.55)
	return true


func _street_board(st: SurfaceTool, base: Vector3, out: Vector3, row: int) -> void:
	var axis := (out - out.cross(UP) * 0.14).normalized()
	var post := base + out * 0.21
	var top := post + UP * 2.05
	_quad(st, post - axis * 0.09, post + axis * 0.09, top + axis * 0.09, top - axis * 0.09, Color(0.31, 0.34, 0.37))
	var a := post + UP * 2.05 - axis * 0.22
	var b := a + axis * 4.1
	var enamel := Color(0.012, 0.17, 0.34) if row < 11 else Color(0.012, 0.19, 0.12)
	_quad(st, a, b, b + UP * 1.55, a + UP * 1.55, enamel, LABEL_FINISH + row, 0.32)


func _marker(st: SurfaceTool, base: Vector3, out: Vector3, km: int) -> void:
	# Inward cant keeps boards readable in the chase camera.
	var dir := (out + out.cross(UP) * 0.22).normalized()
	var a := base - dir * 0.52
	var b := base + dir * 0.52
	_quad(
		st,
		base - dir * 0.06,
		base + dir * 0.06,
		base + dir * 0.06 + UP * 1.9,
		base - dir * 0.06 + UP * 1.9,
		Color(0.4, 0.43, 0.44)
	)
	var color := Color(0.025, 0.28, 0.22) if km >= 0 else Color(0.96, 0.49, 0.02)
	_quad(
		st,
		a + UP * 1.45,
		b + UP * 1.45,
		b + UP * 2.46,
		a + UP * 2.46,
		color,
		10.0 + km if km >= 0 else 8.0,
		0.36
	)
