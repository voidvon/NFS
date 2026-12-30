class_name HudMinimap
extends Control

const RadarCell := preload("res://scripts/xiamen_radar_cell.gd")
const BAKE_MAX_DIM_DESKTOP: int = 2048
const BAKE_MAX_DIM_MOBILE: int = 1280
const FADE_SHADER_PATH: String = "res://shaders/hud_minimap_fade.gdshader"
const DEFAULT_FLOATING_RADAR_RADIUS: float = 480.0
const FLOATING_PLAYER_ANCHOR_Y: float = 0.60
const FLOATING_FADE_RADIUS := 0.48
const PLACE_FONT: Font = preload("res://resources/racing_font.tres")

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
var floating_hud_mode: bool = false:
	set(value):
		if floating_hud_mode == value:
			return
		floating_hud_mode = value
		_invalidate_map_cache()
		if is_inside_tree():
			_sync_floating_pipeline()

var radar_radius: float = DEFAULT_FLOATING_RADAR_RADIUS:
	set(value):
		var clamped := maxf(value, 60.0)
		if is_equal_approx(radar_radius, clamped):
			return
		radar_radius = clamped
		_invalidate_map_cache()
var island_polygon: PackedVector2Array = PackedVector2Array()
var islets: Array[PackedVector2Array] = []
var lakes: Array[PackedVector2Array] = []
var parks: Array[PackedVector2Array] = []
var beaches: Array[PackedVector2Array] = []
var radar_streets: Dictionary[Vector2i, RadarCell] = {}
var major_roads: Array = []  # [{"class": String, "pts": PackedVector2Array}]
var landmarks: Array[Dictionary] = []
var place_labels: Dictionary[String, Vector2] = {}
var open_routes: Array[PackedVector2Array] = []
var main_track_polyline: PackedVector2Array = PackedVector2Array():
	set(value):
		main_track_polyline = value
		_invalidate_map_cache()

# Offscreen static map cache (bakes island/road vectors ONCE instead of every frame)
var _bake_vp: SubViewport = null
var _bake_canvas: _StaticMapBakeCanvas = null
var _bake_dirty: bool = true
var _bake_rebake_scheduled: bool = false
var _bake_scale: float = 0.22

# Floating HUD soft-vignette radar pipeline (transparent SubViewport + WebGL2-safe fade shader)
var _radar_vp: SubViewport = null
var _radar_canvas: _FloatingRadarCanvas = null
var _radar_display: TextureRect = null
var _fade_mat: ShaderMaterial = null
var _player_overlay: _PlayerChevronOverlay = null


func _ready() -> void:
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = Vector2(236, 236) if floating_hud_mode else Vector2(180, 180)
	clip_contents = not floating_hud_mode
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sync_floating_pipeline()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and floating_hud_mode:
		_sync_floating_viewport_size()


func _sync_floating_pipeline() -> void:
	clip_contents = not floating_hud_mode
	if not floating_hud_mode:
		if _radar_display != null:
			_radar_display.visible = false
		if _player_overlay != null:
			_player_overlay.visible = false
		return

	if _radar_vp == null:
		_radar_vp = SubViewport.new()
		_radar_vp.name = "FloatingRadarVP"
		_radar_vp.disable_3d = true
		_radar_vp.transparent_bg = true
		_radar_vp.handle_input_locally = false
		_radar_vp.gui_disable_input = true
		_radar_vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
		_radar_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		_radar_vp.canvas_item_default_texture_filter = Viewport.DEFAULT_CANVAS_ITEM_TEXTURE_FILTER_LINEAR
		add_child(_radar_vp)

		_radar_canvas = _FloatingRadarCanvas.new(self)
		_radar_canvas.name = "FloatingRadarCanvas"
		_radar_vp.add_child(_radar_canvas)

		_radar_display = TextureRect.new()
		_radar_display.name = "FloatingRadarDisplay"
		_radar_display.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_radar_display.set_anchors_preset(Control.PRESET_FULL_RECT)
		_radar_display.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_radar_display.stretch_mode = TextureRect.STRETCH_SCALE
		_radar_display.texture = _radar_vp.get_texture()
		var sh := load(FADE_SHADER_PATH) as Shader
		if sh != null:
			_fade_mat = ShaderMaterial.new()
			_fade_mat.shader = sh
			_fade_mat.set_shader_parameter("fade_center", Vector2(0.5, 0.5))
			_fade_mat.set_shader_parameter("fade_radii", Vector2.ONE * FLOATING_FADE_RADIUS)
			_fade_mat.set_shader_parameter("fade_softness", 0.24)
			_radar_display.material = _fade_mat
		add_child(_radar_display)

		_player_overlay = _PlayerChevronOverlay.new(self)
		_player_overlay.name = "PlayerChevronOverlay"
		_player_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(_player_overlay)

	_radar_display.visible = true
	_player_overlay.visible = true
	_sync_floating_viewport_size()
	_request_floating_redraw()


func _sync_floating_viewport_size() -> void:
	if _radar_vp == null:
		return
	var w := maxi(int(roundf(size.x)), 64)
	var h := maxi(int(roundf(size.y)), 64)
	if _radar_vp.size != Vector2i(w, h):
		_radar_vp.size = Vector2i(w, h)
	if _radar_canvas != null:
		_radar_canvas.position = Vector2.ZERO
		_radar_canvas.size = Vector2(float(w), float(h))
	_request_floating_redraw()


func _request_floating_redraw() -> void:
	if not floating_hud_mode or _radar_vp == null or _radar_canvas == null:
		return
	_radar_canvas.queue_redraw()
	_radar_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if _player_overlay != null:
		_player_overlay.queue_redraw()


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
	place_labels.clear()
	var places: Dictionary = overview.get("radar_places", {})
	for caption in places:
		var point: Array = places[caption]
		place_labels[caption] = Vector2(point[0], point[1])

	var b: Dictionary = overview.get("bounds", {})
	var min_x := float(b.get("min_x", -6400.0))
	var max_x := float(b.get("max_x", 7600.0))
	var min_z := float(b.get("min_z", -7800.0))
	var max_z := float(b.get("max_z", 7800.0))
	world_bounds = Rect2(min_x, min_z, max_x - min_x, max_z - min_z)
	_invalidate_map_cache()


func load_track_only_route(polyline: PackedVector2Array, bounds: Rect2) -> void:
	xiamen_mode = true
	island_polygon = PackedVector2Array()
	islets.clear()
	lakes.clear()
	parks.clear()
	beaches.clear()
	major_roads.clear()
	landmarks.clear()
	place_labels.clear()
	world_bounds = bounds
	main_track_polyline = polyline
	_invalidate_map_cache()


func _invalidate_map_cache() -> void:
	_bake_dirty = true
	if is_inside_tree():
		if floating_hud_mode:
			_ensure_baked_map()
			_request_floating_redraw()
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
		if floating_hud_mode:
			_request_floating_redraw()
		queue_redraw()


func _draw_bake_canvas(canvas: Control) -> void:
	var origin := world_bounds.position
	var sc := _bake_scale
	var xform := func(pt: Vector2) -> Vector2:
		return (pt - origin) * sc

	var ref_scale := (minf(maxf(size.x, 180.0), maxf(size.y, 180.0)) * 0.5) / maxf(radar_radius, 1.0)
	var w_mult := clampf(sc / maxf(ref_scale, 0.01), 0.65, 3.2)

	if floating_hud_mode:
		_draw_floating_roads_on(canvas, xform, w_mult)
		return

	_draw_xiamen_layers_on(canvas, xform, 2.2 * w_mult, 3.4 * w_mult, w_mult)


func set_markers(new_markers: Array[Dictionary]) -> void:
	markers = new_markers
	if not is_visible_in_tree():
		return
	if floating_hud_mode:
		_ensure_baked_map()
		_request_floating_redraw()
	else:
		queue_redraw()


func _map_point(p: Vector2) -> Vector2:
	var pad := 14.0
	var inner := size - Vector2(pad * 2.0, pad * 2.0)
	var u := (p.x - world_bounds.position.x) / maxf(world_bounds.size.x, 1.0)
	var v := (p.y - world_bounds.position.y) / maxf(world_bounds.size.y, 1.0)
	return Vector2(pad + u * inner.x, pad + v * inner.y)


func _floating_anchor(csz: Vector2) -> Vector2:
	return Vector2(csz.x * 0.5, csz.y * FLOATING_PLAYER_ANCHOR_Y)


func _map_radar_point(
	p: Vector2,
	center: Vector2,
	heading: float,
	scale_px: float,
	canvas_sz: Vector2 = Vector2.ZERO,
	anchor_override: Vector2 = Vector2(-1.0, -1.0)
) -> Vector2:
	var sz := canvas_sz if canvas_sz != Vector2.ZERO else size
	var anchor := anchor_override if anchor_override.x >= 0.0 else sz * 0.5
	var d := p - center
	var cs := cos(heading)
	var sn := sin(heading)
	var rx := d.x * cs - d.y * sn
	var ry := d.x * sn + d.y * cs
	return anchor + Vector2(rx, ry) * scale_px


func _resolve_player_marker() -> Dictionary:
	var center := home_pos
	var heading := 0.0
	var p_col := Color(1.0, 0.84, 0.22, 1.0)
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
	return {
		"idx": player_idx,
		"center": center,
		"heading": heading,
		"color": p_col,
	}


func _draw() -> void:
	if floating_hud_mode:
		# Handled by _radar_vp + _radar_display (soft radial fade) + _player_overlay
		return

	if xiamen_mode:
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


func _draw_floating_radar_on(canvas: Control) -> void:
	if not xiamen_mode:
		return
	_ensure_baked_map()

	var pinfo := _resolve_player_marker()
	var player_idx := int(pinfo["idx"])
	var center: Vector2 = pinfo["center"] as Vector2
	var heading: float = float(pinfo["heading"])
	var csz := canvas.size
	var anchor := _floating_anchor(csz)
	var scale_px := (minf(csz.x, csz.y) * 0.5) / maxf(radar_radius, 1.0)
	var view := Transform2D(heading, Vector2.ONE * scale_px, 0.0, anchor).translated_local(-center)

	var ui_s := clampf(minf(csz.x, csz.y) / 236.0, 0.65, 1.8)
	# The forward edge of the mask is farther from the car than the rear edge.
	var extent := Vector2.ONE * radar_radius * 1.2
	var visible_area := Rect2(center - extent, extent * 2.0)
	var nearby: Array[RadarCell] = []
	for cell: RadarCell in radar_streets.values():
		if cell.bounds.intersects(visible_area):
			nearby.append(cell)
	for cell in nearby:
		if not cell.tunnel_lines.is_empty():
			canvas.draw_multiline(view * cell.tunnel_lines, Color(0.37, 0.79, 1.0, 0.94), 2.8 * ui_s, true)
	for cell in nearby:
		if not cell.minor.is_empty():
			canvas.draw_multiline(view * cell.minor, Color(0.68, 0.84, 0.91, 0.82), 1.65 * ui_s, true)
		if not cell.local.is_empty():
			canvas.draw_multiline(view * cell.local, Color(0.77, 0.88, 0.95, 0.92), 2.5 * ui_s, true)
		if not cell.major.is_empty():
			canvas.draw_multiline(view * cell.major, Color(0.88, 0.95, 1.0, 0.96), 3.4 * ui_s, true)

	if _bake_vp != null:
		var tex := _bake_vp.get_texture()
		if tex != null:
			canvas.draw_set_transform_matrix(view)
			canvas.draw_texture_rect(tex, world_bounds, false)
			canvas.draw_set_transform_matrix(Transform2D.IDENTITY)

	_draw_place_labels(canvas, view, ui_s, nearby)

	# Draw rival markers as glossy pearl-white dots with dark metallic ring (1:1 reference)
	for i in range(markers.size()):
		if i == player_idx:
			continue
		var m: Dictionary = markers[i]
		var rp := view * (m["pos"] as Vector2)
		if rp.x < -16.0 or rp.y < -16.0 or rp.x > csz.x + 16.0 or rp.y > csz.y + 16.0:
			continue
		var r := 4.5 * ui_s
		# Soft outer shadow
		canvas.draw_circle(rp + Vector2(0.0, 1.2 * ui_s), r + 1.6 * ui_s, Color(0.02, 0.06, 0.10, 0.40))
		# Crisp dark steel border ring
		canvas.draw_circle(rp, r + 1.15 * ui_s, Color(0.18, 0.28, 0.36, 0.88))
		# Frosted pearl-silver disc
		canvas.draw_circle(rp, r, Color(0.84, 0.90, 0.95, 0.96))
		# Upper-left white specular sheen
		canvas.draw_circle(rp + Vector2(-0.8 * ui_s, -1.0 * ui_s), r * 0.58, Color(0.98, 1.0, 1.0, 0.92))


func _draw_place_labels(canvas: Control, view: Transform2D, ui_s: float, nearby: Array[RadarCell]) -> void:
	var center := canvas.size * 0.5
	var radius := minf(canvas.size.x, canvas.size.y) * FLOATING_FADE_RADIUS
	var anchor := _floating_anchor(canvas.size)
	var reserved: Array[Rect2] = [Rect2(anchor, Vector2.ZERO).grow(15.0 * ui_s)]
	# The bottom of the floating viewport overlaps the HUD section title.
	reserved.append(Rect2(0.0, canvas.size.y * 0.86, canvas.size.x, canvas.size.y * 0.14))
	for marker in markers:
		if not marker.has("heading"):
			reserved.append(Rect2(view * (marker.pos as Vector2), Vector2.ZERO).grow(7.0 * ui_s))

	# Place names have priority. Keep street anchors on the actual loaded runs
	# and show just one copy when a road crosses cells or has two carriageways.
	var labels: Array[Dictionary] = []
	for caption in place_labels:
		var p := view * place_labels[caption]
		var distance := p.distance_to(center)
		if distance < radius:
			labels.append({"text": caption, "p": p, "priority": distance, "street": false})
	for cell in nearby:
		for road in cell.streets:
			if road.name.is_empty() or road.bounds.size.length_squared() < 60.0 * 60.0:
				continue
			var p := view * road.points[road.points.size() >> 1]
			var distance := p.distance_to(center)
			if distance < radius and p.distance_to(anchor) > 36.0 * ui_s:
				labels.append({"text": road.name, "p": p, "priority": radius + distance, "street": true})
	labels.sort_custom(func(a, b): return a.priority < b.priority)

	var drawn := {}
	var street_count := 0
	for label in labels:
		var caption: String = label.text
		if drawn.has(caption) or (label.street and street_count >= 2):
			continue
		# Transform only the center, so the glyphs stay upright through turns.
		var font_size := maxi(11, roundi((13.0 if label.street else 15.0) * ui_s))
		var outline := maxi(2, roundi(4.0 * ui_s))
		var extent := PLACE_FONT.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		var box := Rect2(label.p - extent * 0.5, extent)
		if not label.street and box.grow(outline).intersects(reserved[0]):
			box.position.y = reserved[0].position.y - extent.y - outline
		# Pull long names slightly inward before the vignette clips an end glyph.
		var limit := maxf(0.0, radius * 0.85 - extent.x * 0.5)
		var dx := box.get_center().x - center.x
		box.position.x += clampf(clampf(dx, -limit, limit) - dx, -18.0 * ui_s, 18.0 * ui_s)
		var edge := (box.get_center() - center).abs() + extent * 0.5
		var alpha := 1.0 - smoothstep(0.90, 1.04, edge.length() / radius)
		if alpha < 0.2 or reserved.any(func(r: Rect2): return r.intersects(box.grow(outline))):
			continue
		var baseline := (box.position + Vector2(0.0, PLACE_FONT.get_ascent(font_size))).round()
		var ink := Color("#bfe5f4") if label.street else Color("#f0faff")
		canvas.draw_string_outline(PLACE_FONT, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size, outline, Color(0.025, 0.065, 0.11, 0.90 * alpha))
		canvas.draw_string(PLACE_FONT, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT,
			-1, font_size, Color(ink, alpha))
		reserved.append(box.grow(outline + 2))
		drawn[caption] = true
		if label.street:
			street_count += 1
		if drawn.size() >= 4:
			break


func _draw_player_chevron_on(canvas: Control) -> void:
	if not xiamen_mode:
		return
	var csz := canvas.size
	var mp := _floating_anchor(csz)
	var s := clampf(minf(csz.x, csz.y) / 236.0, 0.65, 1.8)

	# Notched golden-yellow navigation chevron pointing UP (1:1 reference image)
	var tip := mp + Vector2(0.0, -12.4 * s)
	var right_wing := mp + Vector2(10.2 * s, 8.0 * s)
	var notch := mp + Vector2(0.0, 3.6 * s)
	var left_wing := mp + Vector2(-10.2 * s, 8.0 * s)

	var shadow_off := Vector2(0.0, 2.6 * s)
	var shadow_poly := PackedVector2Array([
		tip + shadow_off,
		right_wing + shadow_off + Vector2(1.0 * s, 0.8 * s),
		notch + shadow_off,
		left_wing + shadow_off + Vector2(-1.0 * s, 0.8 * s),
	])
	canvas.draw_colored_polygon(shadow_poly, Color(0.04, 0.04, 0.02, 0.45))

	# Full golden base
	var base_poly := PackedVector2Array([tip, right_wing, notch, left_wing])
	canvas.draw_colored_polygon(base_poly, Color(1.0, 0.83, 0.18, 1.0))

	# Subtle sunlit highlight on left facet + warmer amber tone on right facet for 3D crispness
	var left_facet := PackedVector2Array([tip, notch, left_wing])
	canvas.draw_colored_polygon(left_facet, Color(1.0, 0.90, 0.34, 0.55))
	var right_facet := PackedVector2Array([tip, right_wing, notch])
	canvas.draw_colored_polygon(right_facet, Color(0.96, 0.72, 0.08, 0.36))

	# Crisp thin golden-cream rim
	var outline := PackedVector2Array([tip, right_wing, notch, left_wing, tip])
	canvas.draw_polyline(outline, Color(1.0, 0.95, 0.65, 0.92), 1.15 * s, true)


func _draw_floating_roads_on(canvas: Control, xform: Callable, w_mult: float) -> void:
	# Only races need the overview as a backdrop. Free roam draws the live
	# street ribbons instead, without closed ways or duplicate overview lines.
	if open_routes.is_empty():
		for road in major_roads:
			var pts: PackedVector2Array = road.pts
			if pts.size() >= 2 and road["class"] != "runway":
				canvas.draw_polyline(_map_poly(pts, xform), Color(0.31, 0.40, 0.49, 0.42), 2.0 * w_mult, true)
	for line in open_routes:
		canvas.draw_polyline(_map_poly(line, xform), Color(0.89, 0.95, 1.0), 4.2 * w_mult, true)

	# 2. Active main Huandao racing route: luminous icy-cyan glowing road ribbon (1:1 reference)
	if main_track_polyline.size() >= 2:
		var mapped_main := _map_poly(main_track_polyline, xform)
		# Wide soft outer cyan halo
		canvas.draw_polyline(mapped_main, Color(0.22, 0.86, 1.0, 0.16), 14.5 * w_mult, true)
		canvas.draw_polyline(mapped_main, Color(0.36, 0.92, 1.0, 0.28), 10.5 * w_mult, true)
		# Crisp luminous icy-cyan outer edges
		canvas.draw_polyline(mapped_main, Color(0.62, 0.97, 1.0, 0.86), 7.4 * w_mult, true)
		# Translucent frosted pearl-white road fill
		canvas.draw_polyline(mapped_main, Color(0.87, 0.95, 0.97, 0.80), 5.2 * w_mult, true)
		# Soft inner luminous highlight
		canvas.draw_polyline(mapped_main, Color(0.96, 0.99, 1.0, 0.35), 2.6 * w_mult, true)


func _draw_xiamen_radar() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.26, 0.62, 0.82, 0.90), true)

	var pinfo := _resolve_player_marker()
	var player_idx := int(pinfo["idx"])
	var center: Vector2 = pinfo["center"] as Vector2
	var heading: float = float(pinfo["heading"])
	var p_col: Color = pinfo["color"] as Color
	var scale_px := (minf(size.x, size.y) * 0.5) / radar_radius

	_ensure_baked_map()
	if _bake_vp != null:
		var tex := _bake_vp.get_texture()
		if tex != null:
			draw_set_transform(size * 0.5, heading, Vector2.ONE)
			draw_texture_rect(
				tex,
				Rect2((world_bounds.position - center) * scale_px, world_bounds.size * scale_px),
				false
			)
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	for i in range(markers.size()):
		if i == player_idx:
			continue
		var m: Dictionary = markers[i]
		var rp: Vector2 = _map_radar_point(m["pos"] as Vector2, center, heading, scale_px)
		var rcol: Color = m.get("color", Color(0.42, 0.80, 1.0, 0.95)) as Color
		var rad := float(m.get("size", 4.2))
		draw_circle(rp, rad + 1.2, Color(0.04, 0.08, 0.14, 0.85))
		draw_circle(rp, rad, rcol)

	_draw_arrow(size * 0.5, 0.0, 5.5, p_col)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.86, 0.94, 1.0, 0.78), false, 2.0)

	var north_pt := size * 0.5 + Vector2(sin(heading), -cos(heading)) * (minf(size.x, size.y) * 0.42)
	draw_circle(north_pt, 9.0, Color(0.06, 0.14, 0.24, 0.86))
	var fnt := ThemeDB.fallback_font
	draw_string(fnt, north_pt + Vector2(-4.0, 4.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.42, 0.34))


func _draw_xiamen_layers_on(
	canvas: Control,
	xform: Callable,
	minor_w: float,
	major_w: float,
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
		canvas.draw_polyline(_map_poly(pts, xform), col, wd, true)

	if main_track_polyline.size() >= 2:
		var mapped_main := _map_poly(main_track_polyline, xform)
		canvas.draw_polyline(mapped_main, Color(0.05, 0.14, 0.24, 0.85), major_w + 2.6 * w_mult, true)
		canvas.draw_polyline(mapped_main, Color(0.14, 0.86, 1.0, 0.98), major_w + 0.6 * w_mult, true)
		var end_r := 3.5 * w_mult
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


class _FloatingRadarCanvas:
	extends Control

	var _owner_map: HudMinimap = null

	func _init(owner_map: HudMinimap) -> void:
		_owner_map = owner_map
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if _owner_map != null:
			_owner_map._draw_floating_radar_on(self)


class _PlayerChevronOverlay:
	extends Control

	var _owner_map: HudMinimap = null

	func _init(owner_map: HudMinimap) -> void:
		_owner_map = owner_map
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		if _owner_map != null:
			_owner_map._draw_player_chevron_on(self)
