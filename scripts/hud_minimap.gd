class_name HudMinimap
extends Control

signal landmark_selected(landmark_idx: int)

const BAKE_MAX_DIM_DESKTOP: int = 1536
const BAKE_MAX_DIM_MOBILE: int = 1280

var world_bounds: Rect2 = Rect2(-220.0, -220.0, 440.0, 440.0)
var track_points: PackedVector2Array = PackedVector2Array()
var road_segments: Array[PackedVector2Array] = []
var buildings: Array[Rect2] = []
var home_pos: Vector2 = Vector2.ZERO
var show_home_marker: bool = false
# {"pos": Vector2, "color": Color, "heading": float, "size": float}
var markers: Array[Dictionary] = []

# Xiamen Island coastal radar & full-map mode
var xiamen_mode: bool = false
var full_map_mode: bool = false
var radar_radius: float = 650.0
var island_polygon: PackedVector2Array = PackedVector2Array()
var islets: Array[PackedVector2Array] = []
var lakes: Array[PackedVector2Array] = []
var parks: Array[PackedVector2Array] = []
var beaches: Array[PackedVector2Array] = []
var major_roads: Array = []  # [{"class": String, "pts": PackedVector2Array}]
var landmarks: Array[Dictionary] = []
var main_track_polyline: PackedVector2Array = PackedVector2Array():
	set(value):
		main_track_polyline = value
		_invalidate_map_cache()

# Offscreen static map cache (bakes 12,500+ island vector vertices ONCE instead of every frame)
var _bake_vp: SubViewport = null
var _bake_canvas: _StaticMapBakeCanvas = null
var _bake_dirty: bool = true
var _bake_rebake_scheduled: bool = false
var _bake_scale: float = 0.15


func _ready() -> void:
	if not full_map_mode:
		custom_minimum_size = Vector2(180, 180)
	clip_contents = true
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	mouse_filter = Control.MOUSE_FILTER_STOP if full_map_mode else Control.MOUSE_FILTER_IGNORE


func load_xiamen_overview(overview: Dictionary) -> void:
	xiamen_mode = true
	island_polygon = _to_vec2_array(overview.get("island_polygon", []))
	islets.clear()
	for isl_var in overview.get("islets", []):
		var isl: Dictionary = isl_var
		islets.append(_to_vec2_array(isl.get("pts", [])))
	lakes.clear()
	for lk_var in overview.get("lakes", []):
		var lk: Dictionary = lk_var
		lakes.append(_to_vec2_array(lk.get("pts", [])))
	parks.clear()
	for pk_var in overview.get("parks", []):
		var pk: Dictionary = pk_var
		parks.append(_to_vec2_array(pk.get("pts", [])))
	beaches.clear()
	for bc_var in overview.get("beaches", []):
		var bc: Dictionary = bc_var
		beaches.append(_to_vec2_array(bc.get("pts", [])))
	major_roads.clear()
	for r_var in overview.get("major_roads", []):
		var r: Dictionary = r_var
		major_roads.append({"class": str(r.get("class", "primary")), "pts": _to_vec2_array(r.get("pts", []))})
	landmarks.clear()
	for lm_var in overview.get("landmarks", []):
		landmarks.append(lm_var as Dictionary)

	var b: Dictionary = overview.get("bounds", {})
	var min_x := float(b.get("min_x", -3200.0))
	var max_x := float(b.get("max_x", 3800.0))
	var min_z := float(b.get("min_z", -3900.0))
	var max_z := float(b.get("max_z", 3900.0))
	world_bounds = Rect2(min_x, min_z, max_x - min_x, max_z - min_z)
	_invalidate_map_cache()


func _invalidate_map_cache() -> void:
	_bake_dirty = true
	if is_inside_tree():
		queue_redraw()


func _ensure_baked_map() -> void:
	if not _bake_dirty or not xiamen_mode:
		return
	var span_x := maxf(world_bounds.size.x, 1.0)
	var span_z := maxf(world_bounds.size.y, 1.0)
	var max_dim := BAKE_MAX_DIM_MOBILE if (OS.has_feature("android") or OS.has_feature("ios")) else BAKE_MAX_DIM_DESKTOP
	_bake_scale = float(max_dim) / maxf(span_x, span_z)
	var tex_w := clampi(int(round(span_x * _bake_scale)), 64, max_dim)
	var tex_h := clampi(int(round(span_z * _bake_scale)), 64, max_dim)

	if _bake_vp == null:
		_bake_vp = SubViewport.new()
		_bake_vp.name = "StaticMapCacheVP"
		_bake_vp.disable_3d = true
		_bake_vp.transparent_bg = true
		_bake_vp.handle_input_locally = false
		_bake_vp.gui_disable_input = true
		_bake_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
		_bake_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR
		add_child(_bake_vp)

		_bake_canvas = _StaticMapBakeCanvas.new(self)
		_bake_canvas.name = "BakeCanvas"
		_bake_vp.add_child(_bake_canvas)

	_bake_vp.size = Vector2i(tex_w, tex_h)
	_bake_canvas.position = Vector2.ZERO
	_bake_canvas.size = Vector2(float(tex_w), float(tex_h))
	_bake_canvas.queue_redraw()
	_bake_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	_bake_dirty = false
	if not _bake_rebake_scheduled:
		_bake_rebake_scheduled = true
		call_deferred("_finish_bake_refresh")


func _finish_bake_refresh() -> void:
	_bake_rebake_scheduled = false
	if is_inside_tree():
		queue_redraw()


func _draw_bake_canvas(canvas: Control) -> void:
	var origin := world_bounds.position
	var sc := _bake_scale
	var xform := func(pt: Vector2) -> Vector2:
		return (pt - origin) * sc

	# Match exact visual line thickness on the 180x180 radar (and scale naturally in full-map mode).
	var ref_scale := (minf(size.x, size.y) * 0.5) / maxf(radar_radius, 1.0)
	if full_map_mode:
		var inner := size - Vector2(56.0, 56.0)
		ref_scale = minf(inner.x / maxf(world_bounds.size.x, 1.0), inner.y / maxf(world_bounds.size.y, 1.0))
	var w_mult := clampf(sc / maxf(ref_scale, 0.01), 0.75, 3.0)
	var minor_w := (1.4 if full_map_mode else 2.2) * w_mult
	var major_w := (2.6 if full_map_mode else 3.4) * w_mult
	_draw_xiamen_layers_on(canvas, xform, minor_w, major_w, full_map_mode, w_mult)


func set_markers(new_markers: Array[Dictionary]) -> void:
	markers = new_markers
	if is_visible_in_tree():
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if not full_map_mode or not xiamen_mode:
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		var click: Vector2 = event.position
		var best_idx := -1
		var best_d := 34.0
		for i in range(landmarks.size()):
			var lm: Dictionary = landmarks[i]
			if str(lm.get("kind", "")) == "bg_island":
				continue
			var lp := _map_full_point(Vector2(float(lm["x"]), float(lm["z"])))
			var d := lp.distance_to(click)
			if d < best_d:
				best_d = d
				best_idx = i
		if best_idx >= 0:
			landmark_selected.emit(best_idx)


func _map_point(p: Vector2) -> Vector2:
	var pad := 14.0
	var inner := size - Vector2(pad * 2.0, pad * 2.0)
	var u := (p.x - world_bounds.position.x) / maxf(world_bounds.size.x, 1.0)
	var v := (p.y - world_bounds.position.y) / maxf(world_bounds.size.y, 1.0)
	return Vector2(pad + u * inner.x, pad + v * inner.y)


func _map_full_point(p: Vector2) -> Vector2:
	var pad := 28.0
	var inner := size - Vector2(pad * 2.0, pad * 2.0)
	var scale_f := minf(inner.x / maxf(world_bounds.size.x, 1.0), inner.y / maxf(world_bounds.size.y, 1.0))
	var ox := (size.x - world_bounds.size.x * scale_f) * 0.5
	var oy := (size.y - world_bounds.size.y * scale_f) * 0.5
	return Vector2(ox + (p.x - world_bounds.position.x) * scale_f, oy + (p.y - world_bounds.position.y) * scale_f)


func _map_radar_point(p: Vector2, center: Vector2, heading: float, scale_px: float) -> Vector2:
	# Rotate so player's forward faces UP on the radar.
	var d := p - center
	var cs := cos(heading)
	var sn := sin(heading)
	var rx := d.x * cs - d.y * sn
	var ry := d.x * sn + d.y * cs
	return size * 0.5 + Vector2(rx, ry) * scale_px


func _draw() -> void:
	if xiamen_mode:
		if full_map_mode:
			_draw_xiamen_full()
		else:
			_draw_xiamen_radar()
		return

	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.055, 0.09, 0.78), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.42, 0.56, 0.78, 0.65), false, 1.5)

	for b in buildings:
		var tl := _map_point(b.position)
		var br := _map_point(b.position + b.size)
		draw_rect(Rect2(tl, br - tl), Color(0.24, 0.30, 0.42, 0.72), true)

	for seg in road_segments:
		if seg.size() >= 2:
			var mapped := PackedVector2Array()
			for pt in seg:
				mapped.append(_map_point(pt))
			draw_polyline(mapped, Color(0.62, 0.70, 0.82, 0.82), 5.0, true)

	if track_points.size() >= 3:
		var pts := PackedVector2Array()
		for pt in track_points:
			pts.append(_map_point(pt))
		pts.append(pts[0])
		draw_polyline(pts, Color(0.22, 0.28, 0.38, 0.95), 9.0, true)
		draw_polyline(pts, Color(0.84, 0.89, 0.96, 0.92), 3.0, true)
		draw_circle(pts[0], 4.0, Color(0.98, 0.48, 0.16, 1.0))

	if show_home_marker:
		var hp := _map_point(home_pos)
		draw_circle(hp, 6.5, Color(0.24, 0.90, 0.62, 0.92))
		draw_circle(hp, 3.0, Color.WHITE)

	for m in markers:
		var mp := _map_point(m["pos"] as Vector2)
		var col: Color = m["color"] as Color
		var rad := float(m.get("size", 4.5))
		if m.has("heading"):
			_draw_arrow(mp, float(m["heading"]), rad, col)
		else:
			draw_circle(mp, rad, col)


func _draw_xiamen_radar() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.26, 0.62, 0.82, 0.90), true)

	var center := home_pos
	var heading := 0.0
	var p_col := Color(0.98, 0.48, 0.16, 1.0)
	var player_idx := -1
	for i in range(markers.size()):
		if (markers[i] as Dictionary).has("heading"):
			player_idx = i
			break
	if player_idx < 0 and not markers.is_empty():
		player_idx = 0
	if player_idx >= 0:
		var mp: Dictionary = markers[player_idx]
		center = mp["pos"] as Vector2
		heading = float(mp.get("heading", 0.0))
		p_col = mp.get("color", p_col) as Color
	var scale_px := (minf(size.x, size.y) * 0.5) / radar_radius

	_ensure_baked_map()
	if _bake_vp != null:
		var tex := _bake_vp.get_texture()
		if tex != null:
			# Transform2D(heading, size*0.5) matches _map_radar_point pixel-for-pixel in 1 draw call.
			draw_set_transform(size * 0.5, heading, Vector2.ONE)
			draw_texture_rect(
				tex,
				Rect2((world_bounds.position - center) * scale_px, world_bounds.size * scale_px),
				false
			)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Draw rival / non-player markers on radar before player arrow
	for i in range(markers.size()):
		if i == player_idx:
			continue
		var m: Dictionary = markers[i]
		var rp: Vector2 = _map_radar_point(m["pos"] as Vector2, center, heading, scale_px)
		var rcol: Color = m.get("color", Color(0.42, 0.80, 1.0, 0.95)) as Color
		var rad := float(m.get("size", 4.2))
		draw_circle(rp, rad + 1.2, Color(0.04, 0.08, 0.14, 0.85))
		draw_circle(rp, rad, rcol)

	# Player centered facing UP
	_draw_arrow(size * 0.5, 0.0, 5.5, p_col)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.86, 0.94, 1.0, 0.78), false, 2.0)

	# North indicator dot on rim
	var north_pt := size * 0.5 + Vector2(sin(heading), -cos(heading)) * (minf(size.x, size.y) * 0.42)
	draw_circle(north_pt, 9.0, Color(0.06, 0.14, 0.24, 0.86))
	var fnt := ThemeDB.fallback_font
	draw_string(fnt, north_pt + Vector2(-4.0, 4.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.42, 0.34))


func _draw_xiamen_full() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.22, 0.56, 0.76, 0.94), true)

	_ensure_baked_map()
	if _bake_vp != null:
		var tex := _bake_vp.get_texture()
		if tex != null:
			var tl := _map_full_point(world_bounds.position)
			var br := _map_full_point(world_bounds.end)
			draw_texture_rect(tex, Rect2(tl, br - tl), false)

	# Draw clickable landmark pins
	var fnt := ThemeDB.fallback_font
	for lm in landmarks:
		var lp := _map_full_point(Vector2(float(lm["x"]), float(lm["z"])))
		var kind := str(lm.get("kind", ""))
		var col := Color(0.96, 0.34, 0.24) if kind == "home" else (
			Color(0.32, 0.56, 0.44) if kind == "bg_island" else Color(0.10, 0.28, 0.54)
		)
		draw_circle(lp, 6.5 if kind != "bg_island" else 4.5, col)
		draw_circle(lp, 6.5 if kind != "bg_island" else 4.5, Color.WHITE, false, 1.5)
		draw_string(
			fnt,
			lp + Vector2(9.0, 4.0),
			str(lm.get("name", "")),
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			13,
			Color(0.06, 0.12, 0.20, 0.92)
		)

	for m in markers:
		var mp := _map_full_point(m["pos"] as Vector2)
		var mcol: Color = m.get("color", Color.ORANGE) as Color
		if (m as Dictionary).has("heading"):
			_draw_arrow(mp, float(m.get("heading", 0.0)), 6.5, mcol)
		else:
			draw_circle(mp, float(m.get("size", 4.5)), mcol)

	draw_rect(Rect2(Vector2.ZERO, size), Color(0.86, 0.94, 1.0, 0.75), false, 2.0)


func _draw_xiamen_layers_on(
	canvas: Control,
	xform: Callable,
	minor_w: float,
	major_w: float,
	is_full: bool,
	w_mult: float = 1.0
) -> void:
	for isl in islets:
		if isl.size() >= 3:
			canvas.draw_colored_polygon(_map_poly(isl, xform), Color(0.76, 0.84, 0.72, 1.0))

	if island_polygon.size() >= 3:
		var mapped := _map_poly(island_polygon, xform)
		canvas.draw_colored_polygon(mapped, Color(0.92, 0.93, 0.88, 1.0))
		canvas.draw_polyline(mapped, Color(0.32, 0.56, 0.64, 0.9), 1.5 * w_mult, true)

	for pk in parks:
		if pk.size() >= 3:
			canvas.draw_colored_polygon(_map_poly(pk, xform), Color(0.60, 0.80, 0.52, 0.95))
	for bc in beaches:
		if bc.size() >= 3:
			canvas.draw_colored_polygon(_map_poly(bc, xform), Color(0.95, 0.86, 0.64, 0.95))
	for lk in lakes:
		if lk.size() >= 3:
			canvas.draw_colored_polygon(_map_poly(lk, xform), Color(0.34, 0.68, 0.86, 1.0))

	for r_var in major_roads:
		var r: Dictionary = r_var
		var pts: PackedVector2Array = r["pts"]
		if pts.size() < 2:
			continue
		var cls := str(r["class"])
		var col := Color(0.92, 0.66, 0.28, 0.95)
		var wd := minor_w
		if cls == "trunk" or cls == "motorway":
			col = Color(0.16, 0.64, 0.44, 0.96)
			wd = major_w
		elif cls == "runway":
			col = Color(0.22, 0.25, 0.30, 1.0)
			wd = major_w * 1.6
		elif is_full:
			wd = minor_w
		canvas.draw_polyline(_map_poly(pts, xform), col, wd, true)

	# Flagship Huandao main sprint corridor highlight (Siming -> Software Park II)
	if main_track_polyline.size() >= 2:
		var mapped_main := _map_poly(main_track_polyline, xform)
		canvas.draw_polyline(mapped_main, Color(0.05, 0.14, 0.24, 0.85), major_w + 2.6 * w_mult, true)
		canvas.draw_polyline(mapped_main, Color(0.14, 0.86, 1.0, 0.98), major_w + 0.6 * w_mult, true)
		var end_r := (5.0 if is_full else 3.5) * w_mult
		canvas.draw_circle(mapped_main[0], end_r, Color(0.22, 0.95, 0.56))
		canvas.draw_circle(mapped_main[mapped_main.size() - 1], end_r, Color(1.0, 0.36, 0.22))


func _draw_arrow(mp: Vector2, heading: float, rad: float, col: Color) -> void:
	var fwd := Vector2(-sin(heading), -cos(heading))
	var side := Vector2(-fwd.y, fwd.x)
	var tri := PackedVector2Array(
		[
			mp + fwd * (rad * 1.85),
			mp - fwd * (rad * 1.05) + side * (rad * 1.05),
			mp - fwd * (rad * 1.05) - side * (rad * 1.05),
		]
	)
	draw_colored_polygon(tri, col)


func _map_poly(pts: PackedVector2Array, xform: Callable) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(pts.size())
	for i in range(pts.size()):
		out[i] = xform.call(pts[i])
	return out


func _to_vec2_array(raw_pts: Array) -> PackedVector2Array:
	var arr := PackedVector2Array()
	arr.resize(raw_pts.size())
	for i in range(raw_pts.size()):
		var pt: Array = raw_pts[i]
		arr[i] = Vector2(float(pt[0]), float(pt[1]))
	return arr


class _StaticMapBakeCanvas:
	extends Control

	var _owner_map: HudMinimap = null

	func _init(owner_map: HudMinimap) -> void:
		_owner_map = owner_map
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if _owner_map != null:
			_owner_map._draw_bake_canvas(self)
