extends RefCounted
## Built and retired with one streaming cell. Keep the exact drivable runs
## after stage clipping and height correction, including unnamed roads.

const STREET_NAMES := {
	"Chenggong Avenue": "成功大道", "Dianqian 1st Road": "殿前一路",
	"Hubin East Road": "湖滨东路", "Hubin Nan Lu": "湖滨南路",
	"Jiahe Road": "嘉禾路", "Lüling Road": "吕岭路",
}

class Street:
	var name: String
	var bounds: Rect2
	var points: PackedVector2Array
	var heights: PackedFloat32Array
	var y_offset: float
	var width: float
	var radii: PackedFloat32Array

	func radius(i: int, t: float) -> float:
		return width*.5 if radii.is_empty() else lerpf(radii[i-1], radii[i], t)

var streets: Array[Street] = []
var covered: Array[Street] = []
var tunnel_lines := PackedVector2Array()
var lights := PackedVector3Array()
var minor := PackedVector2Array()
var local := PackedVector2Array()
var major := PackedVector2Array()
var bounds: Rect2


func add_road(road: Dictionary, points: PackedVector2Array, heights: PackedFloat32Array,
		y_offset: float, draw_line := true, radii := PackedFloat32Array()) -> void:
	var street := Street.new()
	var raw := str(road.get("name", "")).strip_edges()
	street.name = STREET_NAMES.get(raw, raw.get_slice(" ", 0))
	street.radii = radii
	street.width = float(road.get("width", 0.))
	for radius in radii:
		street.width = maxf(street.width, radius*2.)
	street.points = points
	street.heights = heights
	street.y_offset = y_offset
	street.bounds = Rect2(points[0], Vector2.ZERO)
	var lines := local
	match road["class"]:
		"residential", "service", "living_street", "unclassified":
			lines = minor
		"trunk", "motorway", "primary":
			lines = major
	var in_tunnel := bool(road.get("tunnel", false))
	var station := float(road.get("station", 0))
	if in_tunnel:
		covered.append(street)
		lines = tunnel_lines
	for i in range(1, points.size()):
		if in_tunnel:
			var length := points[i-1].distance_to(points[i])
			var lamp := ceilf(station / 12.0)*12.0
			if lamp < station + length:
				var t := (lamp-station)/length
				var p := points[i-1].lerp(points[i], t)
				lights.append(Vector3(p.x, lerpf(heights[i-1], heights[i], t)+y_offset+4.95, p.y))
			station += length
		if draw_line:
			lines.append(points[i - 1])
			lines.append(points[i])
		street.bounds = street.bounds.expand(points[i])
	street.bounds = street.bounds.grow(street.width * 0.5 + 1.0)
	bounds = street.bounds if streets.is_empty() else bounds.merge(street.bounds)
	streets.append(street)


func find_street(pos: Vector3, forward: Vector2, best: Dictionary) -> void:
	var here := Vector2(pos.x, pos.z)
	if not bounds.has_point(here):
		return
	for street in streets:
		if not street.bounds.has_point(here):
			continue
		var points := street.points
		for i in range(1, points.size()):
			var a := points[i - 1]
			var axis := points[i] - a
			var length_sq := axis.length_squared()
			if length_sq < 0.001:
				continue
			var t := clampf((here - a).dot(axis) / length_sq, 0.0, 1.0)
			var distance := here.distance_to(a + axis * t)
			if distance > street.radius(i, t) + 1.0:
				continue
			var y := lerpf(street.heights[i - 1], street.heights[i], t) + street.y_offset
			var dy := absf(pos.y - y)
			if dy > 3.0:
				continue
			# Prefer the same deck and travel axis at junctions, in either direction.
			var alignment := absf(forward.dot(axis)) / sqrt(length_sq)
			var score := distance + dy * 2.0 + (1.0 - alignment) * 4.0
			if score < best.score:
				best.score = score
				best.name = street.name


func shelters(pos: Vector3) -> bool:
	var here := Vector2(pos.x, pos.z)
	if covered.is_empty() or not bounds.has_point(here):
		return false
	for run in covered:
		if not run.bounds.has_point(here):
			continue
		for i in range(1, run.points.size()):
			var a := run.points[i-1]
			var axis := run.points[i]-a
			var t := (here-a).dot(axis)/axis.length_squared()
			# Adjacent normals diverge on the outside of a curve. Include
			# the joint disk there without extending beyond either portal.
			if (t < 0.0 and i == 1) or (t > 1.0 and i == run.points.size()-1):
				continue
			t = clampf(t, 0., 1.)
			if here.distance_to(a + axis*t) > run.radius(i, t) + .25:
				continue
			var dy := pos.y - lerpf(run.heights[i-1], run.heights[i], t) - run.y_offset
			if dy > -.45 and dy < 5.8:
				return true
	return false
