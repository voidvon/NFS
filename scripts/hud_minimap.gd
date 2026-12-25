class_name HudMinimap
extends Control

var world_bounds: Rect2 = Rect2(-220.0, -220.0, 440.0, 440.0)
var track_points: PackedVector2Array = PackedVector2Array()
var road_segments: Array[PackedVector2Array] = []
var buildings: Array[Rect2] = []
var home_pos: Vector2 = Vector2.ZERO
var show_home_marker: bool = false
# {"pos": Vector2, "color": Color, "heading": float, "size": float}
var markers: Array[Dictionary] = []


func _ready() -> void:
	custom_minimum_size = Vector2(180, 180)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_markers(new_markers: Array[Dictionary]) -> void:
	markers = new_markers
	queue_redraw()


func _map_point(p: Vector2) -> Vector2:
	var pad := 14.0
	var inner := size - Vector2(pad * 2.0, pad * 2.0)
	var u := (p.x - world_bounds.position.x) / maxf(world_bounds.size.x, 1.0)
	var v := (p.y - world_bounds.position.y) / maxf(world_bounds.size.y, 1.0)
	return Vector2(pad + u * inner.x, pad + v * inner.y)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.055, 0.09, 0.78), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.42, 0.56, 0.78, 0.65), false, 1.5)

	# City blocks (free roam)
	for b in buildings:
		var tl := _map_point(b.position)
		var br := _map_point(b.position + b.size)
		draw_rect(Rect2(tl, br - tl), Color(0.24, 0.30, 0.42, 0.72), true)

	# City road segments
	for seg in road_segments:
		if seg.size() >= 2:
			var mapped := PackedVector2Array()
			for pt in seg:
				mapped.append(_map_point(pt))
			draw_polyline(mapped, Color(0.62, 0.70, 0.82, 0.82), 5.0, true)

	# Track polyline (race)
	if track_points.size() >= 3:
		var pts := PackedVector2Array()
		for pt in track_points:
			pts.append(_map_point(pt))
		pts.append(pts[0])
		draw_polyline(pts, Color(0.22, 0.28, 0.38, 0.95), 9.0, true)
		draw_polyline(pts, Color(0.84, 0.89, 0.96, 0.92), 3.0, true)
		# Start line dot
		draw_circle(pts[0], 4.0, Color(0.98, 0.48, 0.16, 1.0))

	# Home marker
	if show_home_marker:
		var hp := _map_point(home_pos)
		draw_circle(hp, 6.5, Color(0.24, 0.90, 0.62, 0.92))
		draw_circle(hp, 3.0, Color.WHITE)

	# Vehicles
	for m in markers:
		var mp := _map_point(m["pos"] as Vector2)
		var col: Color = m["color"] as Color
		var rad := float(m.get("size", 4.5))
		if m.has("heading"):
			var h := float(m["heading"])
			var fwd := Vector2(-sin(h), -cos(h))
			var side := Vector2(-fwd.y, fwd.x)
			var tri := PackedVector2Array(
				[
					mp + fwd * (rad * 1.75),
					mp - fwd * (rad * 1.05) + side * (rad * 1.05),
					mp - fwd * (rad * 1.05) - side * (rad * 1.05),
				]
			)
			draw_colored_polygon(tri, col)
		else:
			draw_circle(mp, rad, col)
