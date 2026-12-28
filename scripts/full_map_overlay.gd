class_name FullMapOverlay
extends CanvasLayer

signal closed(teleported: bool)
signal waypoint_selected(wp_idx: int)
signal landmark_selected(lm_idx: int)

const IslandMap = preload("res://scripts/island_map.gd")
const TITLE := SlideMenuKit.TITLE_FONT
const BODY := SlideMenuKit.BODY_FONT
const SIDEBAR_WIDTH := 488.0
const MAP_BUTTON_SIZE := 68.0
const CYAN := IslandMap.ROUTE
const MUTED := Color("#a3bdd0")

var _root: Control
var _sidebar: VBoxContainer
var _tabs: HBoxContainer
var _waypoints: VBoxContainer
var _stages: VBoxContainer
var _hint: Label
var _route_key: ColorRect
var _route_label: Label
var _back: Button
var _map: IslandMap
var _is_open := false
var _anim: Tween
var _track: HuandaoTrackBuilder
var _stage_routes: Array[Dictionary] = []
var _coast_route := PackedVector2Array()
var _current_stage := 0
var _selected_stage := 0


func _ready() -> void:
	layer = 51
	process_mode = Node.PROCESS_MODE_ALWAYS
	_root = ColorRect.new()
	_root.name = "FullMapRoot"
	_root.color = IslandMap.SEA
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)
	_root.hide()
	_build_map()
	_build_sidebar()


func setup_map(radar: HudMinimap, track: HuandaoTrackBuilder) -> void:
	_map.radar = radar
	_map.excluded = track.excluded_way_ids
	_track = track
	_tabs.visible = not track.is_stage_track
	if track.is_stage_track:
		return
	for i in range(track.get_start_sample_index(), track.get_finish_sample_index() + 1):
		var point := track.get_sample_pos(i)
		_coast_route.append(Vector2(point.x, point.z))
	for i in range(track.waypoints.size()):
		var wp: Dictionary = track.waypoints[i]
		var btn := _row(_waypoints, i, wp.name, "›")
		btn.pressed.connect(_jump_to_waypoint.bind(i))


func open(from_pause: bool) -> void:
	if _is_open:
		return
	_is_open = true
	GameState.set_fps_overlay_temporarily_hidden(true)
	_back.text = "返回暂停菜单" if from_pause else "返回驾驶"
	AudioManager.play_ui_click()
	_root.show()
	if _track.is_stage_track:
		_load_stages()
		_selected_stage = _current_stage
	_show_routes(_track.is_stage_track)
	if _anim != null:
		_anim.kill()
	_anim = create_tween().set_parallel().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_anim.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_anim.tween_property(_root, "modulate:a", 1.0, 0.21).from(0.0)
	_anim.tween_property(_sidebar, "position:x", 52.0, 0.28).from(-100.0)


func close(teleported := false) -> void:
	if not _is_open:
		return
	_is_open = false
	if not teleported:
		AudioManager.play_ui_back()
	_anim.kill()
	_anim = create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_anim.tween_property(_root, "modulate:a", 0.0, 0.16)
	_anim.tween_callback(
		func() -> void:
			_root.hide()
			GameState.set_fps_overlay_temporarily_hidden(false)
			closed.emit(teleported)
	)


func _jump_to_waypoint(index: int) -> void:
	if _is_open and _map.can_teleport:
		AudioManager.play_ui_click()
		waypoint_selected.emit(index)
		close(true)


func _jump_to_landmark(index: int) -> void:
	if _is_open and _map.can_teleport and _map.radar.landmarks[index].get("can_jump", false):
		AudioManager.play_ui_click()
		landmark_selected.emit(index)
		close(true)


func _load_stages() -> void:
	if not _stage_routes.is_empty():
		return
	_stage_routes = _track.get_map_stages()
	for index in range(_stage_routes.size()):
		var stage := _stage_routes[index]
		var distance := "%.1f km" % stage.length_km
		if stage.id == _track.stage_meta.get("id", ""):
			_current_stage = index
			distance = "本场   " + distance
		var btn := _row(_stages, index, stage.title, distance)
		btn.toggle_mode = true
		btn.pressed.connect(_select_stage.bind(index))


func _show_routes(stages: bool) -> void:
	if stages:
		_load_stages()
	_tabs.get_child(0).button_pressed = not stages
	_tabs.get_child(1).button_pressed = stages
	_stages.visible = stages
	_waypoints.visible = not stages
	_map.can_teleport = not stages and not _track.is_stage_track
	if stages and not _stage_routes.is_empty():
		_select_stage(_selected_stage, false)
	else:
		_map.route = _coast_route if _map.can_teleport else _map.radar.main_track_polyline
		_hint.text = "点击分段或白色地标传送至开放道路" if _map.can_teleport else "当前赛道"
		_map.reset_view()


func _select_stage(index: int, focus := true) -> void:
	_selected_stage = index
	for btn in _stages.get_children():
		btn.button_pressed = btn.get_index() == index
	var stage := _stage_routes[index]
	_map.route = stage.line
	_map.preview_only = _track.is_stage_track and index != _current_stage
	_route_key.color = IslandMap.PREVIEW if _map.preview_only else CYAN
	_route_label.text = "赛事预览" if _map.preview_only else "当前路线"
	_hint.text = "仅供预览 · 本场未开放" if _map.preview_only else stage.location
	if focus:
		_map.fit_route()
	else:
		_map.reset_view()


func _build_sidebar() -> void:
	var panel := ColorRect.new()
	panel.color = Color("#0d1b2b")
	panel.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	panel.offset_right = SIDEBAR_WIDTH
	_root.add_child(panel)
	_sidebar = VBoxContainer.new()
	_sidebar.name = "MapSidebar"
	_sidebar.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
	_sidebar.offset_top = 14
	_sidebar.offset_bottom = -14
	_sidebar.offset_left = 52
	_sidebar.offset_right = SIDEBAR_WIDTH - 28
	_sidebar.alignment = BoxContainer.ALIGNMENT_CENTER
	_sidebar.add_theme_constant_override("separation", 8)
	_root.add_child(_sidebar)
	var heading := HBoxContainer.new()
	heading.add_theme_constant_override("separation", 16)
	_sidebar.add_child(heading)
	heading.add_child(SlideMenuKit.make_label("全岛地图", TITLE, 46, Color.WHITE))
	heading.add_child(SlideMenuKit.make_label("XIAMEN", SlideMenuKit.SUB_FONT, 21, CYAN))

	_tabs = HBoxContainer.new()
	_sidebar.add_child(_tabs)
	for caption in ["分段传送", "赛事路线"]:
		var btn := _button(caption, 60)
		btn.toggle_mode = true
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_show_routes.bind(caption == "赛事路线"))
		_tabs.add_child(btn)

	_waypoints = VBoxContainer.new()
	_stages = VBoxContainer.new()
	for list in [_waypoints, _stages]:
		list.size_flags_vertical = Control.SIZE_EXPAND_FILL
		list.add_theme_constant_override("separation", 6)
		_sidebar.add_child(list)
	_hint = SlideMenuKit.make_label("", BODY, 22, MUTED)
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_sidebar.add_child(_hint)
	_back = _button("", 64)
	_back.name = "BackFromMap"
	_back.pressed.connect(close)
	_sidebar.add_child(_back)


func _button(caption: String, height: float) -> Button:
	var btn := Button.new()
	btn.custom_minimum_size = Vector2(height, height)
	btn.text = caption
	var normal := SlideMenuKit.make_flat(Color("#192c40"))
	var hover := SlideMenuKit.make_flat(Color("#223e52"), 3, 0, CYAN)
	var active := SlideMenuKit.make_flat(Color("#16505d"), 3, 0, CYAN)
	SlideMenuKit.style_btn(btn, normal, hover, active)
	btn.add_theme_stylebox_override("hover_pressed", active)
	btn.add_theme_font_override("font", TITLE)
	btn.add_theme_font_size_override("font_size", 27)
	btn.add_theme_color_override("font_color", Color("#e8f3ff"))
	btn.add_theme_color_override("font_pressed_color", CYAN)
	return btn


func _row(parent: VBoxContainer, index: int, caption: String, suffix: String) -> Button:
	var btn := _button("", 54)
	btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(btn)
	var margin := SlideMenuKit.make_margin(16, 14, 0, 0)
	btn.add_child(margin)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 14)
	margin.add_child(row)
	row.add_child(SlideMenuKit.make_label("%02d" % (index + 1), BODY, 22, CYAN))
	var label := SlideMenuKit.make_label(caption, TITLE, 25, Color.WHITE)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	row.add_child(SlideMenuKit.make_label(suffix, BODY, 21, MUTED))
	return btn


func _build_map() -> void:
	_map = IslandMap.new()
	_map.name = "IslandMap"
	_map.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_map.offset_left = SIDEBAR_WIDTH
	_map.landmark_selected.connect(_jump_to_landmark)
	_root.add_child(_map)

	var close_btn := _button("×", MAP_BUTTON_SIZE)
	close_btn.name = "CloseMapBtn"
	close_btn.add_theme_font_override("font", BODY)
	close_btn.add_theme_font_size_override("font_size", 42)
	close_btn.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	close_btn.position = Vector2(-52 - MAP_BUTTON_SIZE, 34)
	close_btn.pressed.connect(close)
	_root.add_child(close_btn)

	var zoom := VBoxContainer.new()
	zoom.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	zoom.offset_left = -52 - MAP_BUTTON_SIZE
	zoom.offset_top = -118
	zoom.offset_right = -52
	zoom.offset_bottom = 118
	zoom.add_theme_constant_override("separation", 10)
	zoom.alignment = BoxContainer.ALIGNMENT_CENTER
	_root.add_child(zoom)
	for caption in ["+", "−", "全岛"]:
		var btn := _button(caption, MAP_BUTTON_SIZE)
		btn.add_theme_font_override("font", BODY)
		btn.add_theme_font_size_override("font_size", 23 if caption == "全岛" else 36)
		if caption == "全岛":
			btn.pressed.connect(_map.reset_view)
		else:
			btn.pressed.connect(_map.zoom_by.bind(1.6 if caption == "+" else 1.0 / 1.6))
		zoom.add_child(btn)

	var plate := PanelContainer.new()
	plate.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	plate.offset_left = -194
	plate.offset_top = -212
	plate.offset_bottom = -58
	plate.offset_right = -36
	plate.add_theme_stylebox_override("panel", SlideMenuKit.make_flat(Color(IslandMap.SEA, 0.93)))
	_root.add_child(plate)
	var margin := SlideMenuKit.make_margin(13, 10, 10, 10)
	plate.add_child(margin)
	var legend := VBoxContainer.new()
	legend.add_theme_constant_override("separation", 7)
	margin.add_child(legend)
	for entry in [
		[IslandMap.PLAYER, "我的位置"],
		[CYAN, "当前路线"],
		[IslandMap.OPEN, "可通行"],
		[IslandMap.CLOSED, "未开放"]
	]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		legend.add_child(row)
		var line := ColorRect.new()
		line.custom_minimum_size = Vector2(21, 3)
		line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.color = entry[0]
		row.add_child(line)
		var label := SlideMenuKit.make_label(entry[1], BODY, 21, Color("#d3e4f1"))
		row.add_child(label)
		if entry[0] == CYAN:
			_route_key = line
			_route_label = label

	var credit := SlideMenuKit.make_label("© OpenStreetMap contributors", BODY, 16, MUTED)
	credit.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	credit.offset_left = -320
	credit.offset_right = -40
	credit.offset_top = -48
	credit.offset_bottom = -20
	credit.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_root.add_child(credit)
