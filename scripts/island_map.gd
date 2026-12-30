extends Control

## North-up vector view. The radar already has the coast, water, landmarks and live car poses.
signal landmark_selected(index: int)

const ROAD_PATH := "res://resources/xiamen/xiamen_map_roads.json"
const SEA := Color("#091321")
const ROUTE := Color("#31eeed")
const PLAYER := Color("#ffcf36")
const OPEN := Color("#e1edf7")
const CLOSED := Color("#50677c")
const PREVIEW := Color("#ac94c6")
const FONT := SlideMenuKit.BODY_FONT
const LANDMARK_FONT_SIZE := 21

var radar: HudMinimap
var excluded: Dictionary
var route: PackedVector2Array
var can_teleport := false
var preview_only := false
var _roads: Dictionary = {}
var _zoom := 1.0
var _center := Vector2.ZERO
var _pressed := false
var _dragging := false
var _press_pos := Vector2.ZERO
var _label_hits: Dictionary = {}


func _ready() -> void:
	clip_contents = true
	resized.connect(queue_redraw)


func reset_view() -> void:
	if _roads.is_empty():
		_load_roads()
	_zoom = 1.0
	_center = radar.world_bounds.get_center()
	_pressed = false
	_dragging = false
	queue_redraw()


func _load_roads() -> void:
	# Batch disconnected line pairs per tier once. No per-frame 3D chunk reads or raster cache.
	var layers = JSON.parse_string(FileAccess.get_file_as_string(ROAD_PATH))
	if not layers is Dictionary:
		push_error("Missing island road data. Rebuild with build_xiamen_data.py --map-only")
		return
	var streets := PackedVector2Array()
	var side_streets := PackedVector2Array()
	for tier in layers:
		var segments := PackedVector2Array()
		for road in layers[tier]:
			if XiamenWorldManager.is_way_excluded(int(road[0]), excluded):
				continue
			var dest := segments
			if tier != "tunnel" and not radar.open_routes.is_empty() and road.size() > 2 and road[2]:
				dest = side_streets if tier == "neighbourhood" else streets
			var points: Array = road[1]
			var prev := Vector2(points[0][0], points[0][1])
			for i in range(1, points.size()):
				var next := Vector2(points[i][0], points[i][1])
				if next != prev:
					dest.append(prev)
					dest.append(next)
				prev = next
		_roads[tier] = segments
	_roads["connected"] = streets
	_roads["side_streets"] = side_streets


func _projection() -> Transform2D:
	var span := radar.world_bounds.size
	var ratio := minf((size.x - 235.0) / span.x, (size.y - 88.0) / span.y) * _zoom
	var origin := size * 0.5 - Vector2(32, 0) - _center * ratio
	return Transform2D(0.0, Vector2.ONE * ratio, 0.0, origin)


func fit_route() -> void:
	if route.size() < 2:
		return
	var bounds := Rect2(route[0], Vector2.ZERO)
	for point in route:
		bounds = bounds.expand(point)
	var fit := minf((size.x - 325.0) / bounds.size.x, (size.y - 165.0) / bounds.size.y)
	_zoom = clampf(fit * _zoom / _projection().x.x, 1.0, 10.0)
	_move_center(bounds.get_center() - _center)


func zoom_by(factor: float, focus := Vector2.INF) -> void:
	var old := _projection()
	if focus == Vector2.INF:
		focus = old * _center
	var before := old.affine_inverse() * focus
	_zoom = clampf(_zoom * factor, 1.0, 10.0)
	_move_center(before - _projection().affine_inverse() * focus)


func _move_center(delta: Vector2) -> void:
	var bounds := radar.world_bounds
	var margin := bounds.size * (0.5 / _zoom)
	_center = (_center + delta).clamp(bounds.position + margin, bounds.end - margin)
	queue_redraw()


func _landmark_at(pos: Vector2) -> int:
	if not can_teleport:
		return -1
	var view := _projection()
	var best := -1
	var distance := 28.0
	for i in _label_hits:
		var lm := radar.landmarks[i]
		var d := pos.distance_to(view * Vector2(lm.x, lm.z))
		if d < distance:
			best = i
			distance = d
		elif best == -1 and _label_hits[i].has_point(pos):
			best = i
	return best


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(1.35, event.position)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(1.0 / 1.35, event.position)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_pressed = true
				_press_pos = event.position
				_dragging = false
			else:
				if _pressed and not _dragging and _press_pos.distance_to(event.position) < 8.0:
					var index := _landmark_at(event.position)
					if index >= 0 and index == _landmark_at(_press_pos):
						landmark_selected.emit(index)
				_pressed = false
		accept_event()
	elif event is InputEventMouseMotion:
		if _pressed and (_dragging or _press_pos.distance_to(event.position) >= 8.0):
			_dragging = true
			_move_center(-event.relative / _projection().x.x)
		mouse_default_cursor_shape = (
			CURSOR_POINTING_HAND
			if _landmark_at(event.position) >= 0
			else (CURSOR_DRAG if _zoom > 1.0 else CURSOR_ARROW)
		)


func _draw() -> void:
	if radar == null or size.x < 240.0 or size.y < 100.0:
		return
	var view := _projection()
	var scale_px := view.x.x
	var step := 1000.0 if _zoom < 1.8 else (500.0 if _zoom < 3.6 else 250.0)
	var spacing := step * scale_px
	var grid := Color("#1a3044", 0.53)
	var x := fposmod(view.origin.x, spacing)
	while x < size.x:
		draw_line(Vector2(x, 0), Vector2(x, size.y), grid)
		x += spacing
	var y := fposmod(view.origin.y, spacing)
	while y < size.y:
		draw_line(Vector2(0, y), Vector2(size.x, y), grid)
		y += spacing

	for island in radar.islets:
		_draw_land(view * island, Color("#172636"))
	_draw_land(view * radar.island_polygon, Color("#1e3041"))
	for park in radar.parks:
		if park.size() >= 3:
			draw_colored_polygon(view * park, Color("#1c3a42"))
	for lake in radar.lakes:
		if lake.size() >= 3:
			draw_colored_polygon(view * lake, SEA)

	var width := sqrt(_zoom)
	var detail := smoothstep(1.0, 3.5, _zoom)
	_draw_roads(view, "neighbourhood", Color("#354555"), 0.64 * width)
	_draw_roads(view, "side_streets", Color("#4e6879").lerp(Color("#8ba6b6"), detail), 0.83 * width)
	_draw_roads(view, "tunnel", Color("#5ba8cc"), 1.32 * width)
	_draw_roads(view, "local", Color("#394e60"), 0.95 * width)
	_draw_roads(view, "arterial", Color("#455c70"), 1.32 * width)
	_draw_roads(view, "express", CLOSED, 1.75 * width)
	_draw_roads(view, "connected", Color("#97b1c2"), 1.45 * width)
	for line in radar.open_routes:
		draw_polyline(view * line, OPEN, 2.8 * width, true)
	if radar.main_track_polyline.size() > 1:
		draw_polyline(view * radar.main_track_polyline, OPEN, 3.1 * width, true)
	if route.size() > 1:
		var path := view * route
		var color := PREVIEW if preview_only else ROUTE
		draw_polyline(path, Color("#031327", 0.85), 7.0 * width, true)
		draw_polyline(path, Color(color, 0.17), 12.0 * width, true)
		draw_polyline(path, color, 3.8 * width, true)
		if not preview_only:
			draw_polyline(path, Color("#c5ffff"), 1.1 * width, true)
		draw_circle(path[0], 7.0, SEA, true, -1, true)
		draw_circle(path[0], 5.0, color, true, -1, true)
		_draw_finish(path[-1])

	_draw_landmarks(view)
	_draw_cars(view)
	_draw_scale(spacing, int(step))
	var north := Vector2(56, 72)
	draw_circle(north, 24, Color(SEA, 0.85))
	draw_circle(north, 24, Color("#46637a"), false, 1.0, true)
	draw_colored_polygon(
		PackedVector2Array(
			[
				north + Vector2(0, -15),
				north + Vector2(9, 11),
				north + Vector2(0, 6),
				north + Vector2(-9, 11)
			]
		),
		Color.WHITE
	)
	draw_string(FONT, north + Vector2(-6, -30), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 16)


func _draw_land(points: PackedVector2Array, color: Color) -> void:
	if points.size() < 3:
		return
	draw_colored_polygon(points, color)
	points.append(points[0])
	draw_polyline(points, Color("#196b88", 0.22), 6.0, true)
	draw_polyline(points, Color("#47718a"), 1.3, true)


func _draw_roads(view: Transform2D, tier: String, color: Color, width: float) -> void:
	var lines: PackedVector2Array = _roads.get(tier, PackedVector2Array())
	if not lines.is_empty():
		draw_multiline(view * lines, color, width, true)


func _draw_landmarks(view: Transform2D) -> void:
	_label_hits.clear()
	var reserved: Array[Rect2] = []
	var captions := {}
	for i in range(radar.landmarks.size()):
		var lm := radar.landmarks[i]
		var p := view * Vector2(lm.x, lm.z)
		if lm.kind == "bg_island" or not Rect2(Vector2.ZERO, size).has_point(p):
			continue
		var accessible := lm.get("can_jump", false) as bool
		var muted := can_teleport and not accessible
		var ink := Color("#8298ac") if muted else Color("#e7f5ff")
		var caption: String = lm.name
		var w := FONT.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, LANDMARK_FONT_SIZE).x + 14
		var left: bool = lm.kind in ["port", "home", "fort", "hill"]
		if p.x - w < 28:
			left = false
		elif p.x + w > size.x - 152:
			left = true
		var side := -1.0 if left else 1.0
		var end := p + Vector2(19 * side, 19 if lm.kind == "fort" else -19)
		var box := Rect2((end - Vector2(w if left else 0.0, 18)).round(), Vector2(w, 36))
		reserved.append(box.expand(p).grow(10))
		captions["演武大桥" if lm.kind == "home" else caption] = true
		draw_line(p, end, ink, 1.0, true)
		draw_rect(box, Color(SEA, 0.90))
		draw_string(
			FONT,
			box.position + Vector2(7, 5 + FONT.get_ascent(LANDMARK_FONT_SIZE)),
			caption,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			LANDMARK_FONT_SIZE,
			ink
		)
		draw_circle(p, 6.0, SEA, true, -1, true)
		draw_circle(p, 4.5, ink, false, 2.0, true)
		if accessible:
			_label_hits[i] = box.grow(7.0)
		elif muted:
			draw_line(p + Vector2(-3, 0), p + Vector2(3, 0), ink, 1.8)
	if _zoom >= 2.0:
		_draw_places(view, reserved, captions)


func _draw_places(view: Transform2D, reserved: Array[Rect2], captions: Dictionary) -> void:
	# Text only. Keep the teleport hit targets, cars and map controls clear.
	var safe := Rect2(12, 12, size.x - 152, size.y - 96)
	reserved.append(Rect2(0, 0, 92, 110))
	reserved.append(Rect2(size - Vector2(202, 220), Vector2(202, 220)))
	for marker in radar.markers:
		reserved.append(Rect2(view * (marker.pos as Vector2), Vector2.ZERO).grow(21))
	if route.size() > 1:
		for point in [route[0], route[-1]]:
			reserved.append(Rect2(view * (point as Vector2), Vector2.ZERO).grow(25))
	for caption in radar.place_labels:
		var p := view * radar.place_labels[caption]
		if not safe.has_point(p) or captions.has(caption):
			continue
		var extent := FONT.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 17)
		var box := Rect2((p - extent * 0.5).round(), extent)
		if not safe.encloses(box) or reserved.any(func(r: Rect2): return r.intersects(box)):
			continue
		var baseline := box.position + Vector2(0, FONT.get_ascent(17))
		draw_string_outline(FONT, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, 5, SEA)
		draw_string(FONT, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color("#c2dbe9"))
		reserved.append(box.grow(12))


func _draw_finish(p: Vector2) -> void:
	draw_line(p, p + Vector2(0, -22), Color.WHITE, 2.0)
	var corner := (p + Vector2(1, -22)).round()
	draw_rect(Rect2(corner, Vector2(16, 12)), SEA)
	for row in range(3):
		for col in range(4):
			if (row + col) % 2 == 0:
				draw_rect(Rect2(corner + Vector2(col, row) * 4, Vector2(4, 4)), Color.WHITE)


func _draw_cars(view: Transform2D) -> void:
	for m in radar.markers:
		if not m.has("heading"):
			draw_circle(view * (m.pos as Vector2), 4, Color.WHITE, true, -1, true)
	for m in radar.markers:
		if not m.has("heading"):
			continue
		var p := view * (m.pos as Vector2)
		draw_circle(p, 18, Color(PLAYER, 0.18), true, -1, true)
		var arrow := (
			Transform2D(-float(m.heading), p)
			* PackedVector2Array(
				[Vector2(0, -16), Vector2(12, 11), Vector2(0, 6), Vector2(-12, 11)]
			)
		)
		draw_colored_polygon(arrow, PLAYER)
		arrow.append(arrow[0])
		draw_polyline(arrow, SEA, 2.0, true)


func _draw_scale(length_px: float, meters: int) -> void:
	var p := Vector2(32, size.y - 38)
	draw_rect(Rect2(p - Vector2(10, 38), Vector2(length_px + 20, 48)), Color(SEA, 0.88))
	var text := "1 km" if meters == 1000 else "%d m" % meters
	draw_string(FONT, p + Vector2(0, -9), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color.WHITE)
	draw_polyline(
		PackedVector2Array(
			[p + Vector2.UP * 5, p, p + Vector2(length_px, 0), p + Vector2(length_px, -5)]
		),
		Color.WHITE,
		2
	)
