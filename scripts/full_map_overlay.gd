class_name FullMapOverlay
extends CanvasLayer

signal opened
signal closed
signal waypoint_selected(wp_idx: int)
signal landmark_selected(lm_idx: int)

const LEFT_WIDTH: float = 324.0
const SLIDE_OFF_X: float = -440.0

var _styles: Dictionary = {}
var _root: Control
var _backdrop: TextureRect
var _close_anchor: Control
var _shortcuts_anchor: Control
var _shortcuts_card: PanelContainer
var _shortcuts_row: HBoxContainer

var _left_nodes: Array[Control] = []
var _waypoints_box: VBoxContainer
var _map_card_anchor: Control
var _map_card: PanelContainer
var _minimap: HudMinimap

var _bound_hud: CanvasItem = null
var _is_open: bool = false
var _is_animating: bool = false
var _anim_tween: Tween = null
var _hud_tween: Tween = null


func _ready() -> void:
	layer = 45
	process_mode = Node.PROCESS_MODE_ALWAYS
	_styles = SlideMenuKit.create_style_bundle()
	_build_ui()
	(
		SlideMenuKit
		. rebuild_shortcuts(
			_shortcuts_row,
			[
				{"key": "左键", "label": "点击地标瞬移"},
				{"key": "M / ESC", "label": "返回自由模式"},
			]
		)
	)
	_root.visible = false


func setup_map(overview: Dictionary, track_polyline: PackedVector2Array, waypoints: Array) -> void:
	if _minimap != null:
		_minimap.load_xiamen_overview(overview)
		_minimap.main_track_polyline = track_polyline
	_rebuild_waypoints(waypoints)


func bind_hud(hud_node: CanvasItem) -> void:
	_bound_hud = hud_node


func set_markers(mk: Array[Dictionary]) -> void:
	if _minimap != null:
		_minimap.set_markers(mk)


func is_open() -> bool:
	return _is_open


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


func open() -> void:
	if _is_open:
		return
	var fresh := not _root.visible
	_is_open = true
	_is_animating = true
	AudioManager.play_ui_click()
	_sync_shortcuts_dock()
	_fade_bound_hud(false)

	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()

	_root.visible = true
	if fresh:
		_backdrop.modulate.a = 0.0
		for n in _left_nodes:
			n.position.x = SLIDE_OFF_X
			n.modulate.a = 0.0
		_map_card_anchor.position.x = 36.0
		_map_card_anchor.modulate.a = 0.0
		_close_anchor.position.x = 24.0
		_close_anchor.modulate.a = 0.0
		_shortcuts_anchor.position.y = 18.0
		_shortcuts_anchor.modulate.a = 0.0

	_anim_tween = _new_tween().set_parallel(true)
	_t(_anim_tween, _backdrop, "modulate:a", 1.0, 0.26)
	for i in range(_left_nodes.size()):
		var d := float(i) * 0.028
		_t(
			_anim_tween,
			_left_nodes[i],
			"position:x",
			0.0,
			0.32,
			d,
			Tween.EASE_OUT,
			Tween.TRANS_EXPO
		)
		_t(_anim_tween, _left_nodes[i], "modulate:a", 1.0, 0.18, d)
	_t(_anim_tween, _map_card_anchor, "position:x", 0.0, 0.30, 0.06)
	_t(_anim_tween, _map_card_anchor, "modulate:a", 1.0, 0.24, 0.06)
	_t(_anim_tween, _close_anchor, "position:x", 0.0, 0.24, 0.05)
	_t(_anim_tween, _close_anchor, "modulate:a", 1.0, 0.20, 0.05)
	_t(_anim_tween, _shortcuts_anchor, "position:y", 0.0, 0.26, 0.10)
	_t(_anim_tween, _shortcuts_anchor, "modulate:a", 1.0, 0.22, 0.10)
	_anim_tween.chain().tween_callback(func() -> void: _is_animating = false)
	opened.emit()


func close(play_back_sfx: bool = true) -> void:
	if not _is_open:
		return
	_is_open = false
	_is_animating = true
	if play_back_sfx:
		AudioManager.play_ui_back()
	_fade_bound_hud(true)

	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()

	_anim_tween = _new_tween().set_parallel(true)
	var cnt := _left_nodes.size()
	for i in range(cnt):
		var d := float(cnt - 1 - i) * 0.010
		_t(
			_anim_tween,
			_left_nodes[i],
			"position:x",
			SLIDE_OFF_X,
			0.20,
			d,
			Tween.EASE_IN,
			Tween.TRANS_QUAD
		)
		_t(_anim_tween, _left_nodes[i], "modulate:a", 0.0, 0.14, d, Tween.EASE_IN, Tween.TRANS_QUAD)

	_t(_anim_tween, _map_card_anchor, "position:x", 36.0, 0.18, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _map_card_anchor, "modulate:a", 0.0, 0.16, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _close_anchor, "position:x", 24.0, 0.16, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _close_anchor, "modulate:a", 0.0, 0.14, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _shortcuts_anchor, "position:y", 18.0, 0.16, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _shortcuts_anchor, "modulate:a", 0.0, 0.14, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _backdrop, "modulate:a", 0.0, 0.22, 0.05, Tween.EASE_IN_OUT)
	_anim_tween.chain().tween_callback(
		func() -> void:
			_is_animating = false
			if not _is_open:
				_root.visible = false
				closed.emit()
	)


func _new_tween() -> Tween:
	return create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)


func _t(
	tw: Tween,
	obj: Object,
	prop: String,
	val: Variant,
	dur: float,
	delay: float = 0.0,
	ease_t: Tween.EaseType = Tween.EASE_OUT,
	trans: Tween.TransitionType = Tween.TRANS_CUBIC
) -> void:
	var p := tw.tween_property(obj, prop, val, dur).set_trans(trans).set_ease(ease_t)
	if delay > 0.0:
		p.set_delay(delay)


func _fade_bound_hud(show_hud: bool) -> void:
	if _bound_hud == null or not is_instance_valid(_bound_hud):
		return
	if _hud_tween != null and _hud_tween.is_valid():
		_hud_tween.kill()
	_hud_tween = _new_tween()
	var a := 1.0 if show_hud else 0.0
	var dur := 0.20 if show_hud else 0.14
	var delay := 0.12 if show_hud else 0.0
	_t(_hud_tween, _bound_hud, "modulate:a", a, dur, delay)


func _sync_shortcuts_dock() -> void:
	if _shortcuts_card == null:
		return
	if GameState.show_fps_overlay:
		_shortcuts_card.offset_left = -220.0
		_shortcuts_card.offset_right = -220.0
		_shortcuts_card.offset_top = -21.0
		_shortcuts_card.offset_bottom = -21.0
	else:
		_shortcuts_card.offset_left = -56.0
		_shortcuts_card.offset_right = -56.0
		_shortcuts_card.offset_top = -24.0
		_shortcuts_card.offset_bottom = -24.0


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "FullMapRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	_backdrop = SlideMenuKit.build_backdrop(_root, func() -> void: close())
	_build_left_column()
	_build_right_map_card()
	_close_anchor = SlideMenuKit.build_close_button(
		_root, "CloseMapBtn", "返回自由模式 (M / ESC)", _styles, func() -> void: close(), _new_tween
	)
	var close_btn := _close_anchor.get_node_or_null("CloseMapBtn") as Button
	if close_btn != null:
		close_btn.offset_left = -104.0
		close_btn.offset_top = 36.0
		close_btn.offset_right = -56.0
		close_btn.offset_bottom = 84.0

	var strip := SlideMenuKit.build_shortcuts_strip(_root)
	_shortcuts_anchor = strip["anchor"] as Control
	_shortcuts_card = strip["card"] as PanelContainer
	_shortcuts_row = strip["row"] as HBoxContainer


func _build_left_column() -> void:
	var left_root := Control.new()
	left_root.name = "LeftMapColumn"
	left_root.anchor_bottom = 1.0
	left_root.offset_left = 56.0
	left_root.offset_right = 56.0 + LEFT_WIDTH
	left_root.offset_top = 36.0
	left_root.offset_bottom = -36.0
	left_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(left_root)

	var vbox := VBoxContainer.new()
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_theme_constant_override("separation", 0)
	left_root.add_child(vbox)

	# Header slot
	var header_slot := _make_left_slot(94.0)
	vbox.add_child(header_slot)
	var header := Control.new()
	header.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_slot.add_child(header)

	var hvb := VBoxContainer.new()
	hvb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hvb.add_theme_constant_override("separation", 5)
	header.add_child(hvb)

	var accent := ColorRect.new()
	accent.custom_minimum_size = Vector2(36.0, 3.0)
	accent.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	accent.color = SlideMenuKit.COLOR_CYAN
	accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hvb.add_child(accent)

	var title := SlideMenuKit.make_label("全岛地图", SlideMenuKit.TITLE_FONT, 46, Color.WHITE)
	title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.44))
	title.add_theme_constant_override("shadow_offset_y", 3)
	hvb.add_child(title)
	hvb.add_child(
		SlideMenuKit.make_label(
			"XIAMEN ISLAND · 1:2 环岛分段传送", SlideMenuKit.SUB_FONT, 12, Color(0.84, 0.88, 0.94, 0.88)
		)
	)

	vbox.add_child(SlideMenuKit.make_spacer(14.0))

	_waypoints_box = VBoxContainer.new()
	_waypoints_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_waypoints_box.add_theme_constant_override("separation", 8)
	vbox.add_child(_waypoints_box)

	vbox.add_child(SlideMenuKit.make_spacer(14.0))

	var foot_slot := _make_left_slot(48.0)
	vbox.add_child(foot_slot)
	var foot_btn := _build_back_footer(foot_slot)
	_left_nodes = [header, foot_btn]


func _rebuild_waypoints(waypoints: Array) -> void:
	for child in _waypoints_box.get_children():
		child.queue_free()

	var header: Control = _left_nodes[0]
	var foot_btn: Control = _left_nodes[_left_nodes.size() - 1]
	_left_nodes = [header]

	for i in range(waypoints.size()):
		var wp: Dictionary = waypoints[i]
		var wp_name := str(wp.get("name", "分段 %d" % (i + 1)))
		var wp_idx := i

		var slot := _make_left_slot(50.0)
		_waypoints_box.add_child(slot)

		var btn := Button.new()
		btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		SlideMenuKit.style_btn(
			btn,
			_styles["card"] as StyleBox,
			_styles["card_hover"] as StyleBox,
			_styles["card_pressed"] as StyleBox
		)
		btn.pressed.connect(
			func() -> void:
				AudioManager.play_ui_click()
				waypoint_selected.emit(wp_idx)
				close(false)
		)
		slot.add_child(btn)

		var m := SlideMenuKit.make_margin(14, 14, 8, 8)
		btn.add_child(m)
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_theme_constant_override("separation", 11)
		m.add_child(row)

		var idx_box := PanelContainer.new()
		idx_box.custom_minimum_size = Vector2(30.0, 26.0)
		idx_box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		idx_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		idx_box.add_theme_stylebox_override(
			"panel",
			SlideMenuKit.make_flat(SlideMenuKit.COLOR_SLATE_DARK, 3, 0, SlideMenuKit.COLOR_CYAN)
		)
		row.add_child(idx_box)

		var idx_lbl := SlideMenuKit.make_label(
			"%02d" % (i + 1), SlideMenuKit.BODY_FONT, 11, Color.WHITE
		)
		idx_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		idx_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		idx_box.add_child(idx_lbl)

		var name_lbl := SlideMenuKit.make_label(
			wp_name, SlideMenuKit.TITLE_FONT, 18, SlideMenuKit.COLOR_INK_DARK
		)
		name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_lbl)

		var arrow_wrap := Control.new()
		arrow_wrap.custom_minimum_size = Vector2(22.0, 14.0)
		arrow_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		arrow_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(arrow_wrap)

		var arrow := _make_right_arrow_icon()
		arrow.position = Vector2(2.0, 0.0)
		arrow.size = Vector2(18.0, 14.0)
		arrow_wrap.add_child(arrow)

		_wire_row_hover(btn, arrow)
		_left_nodes.append(btn)

	_left_nodes.append(foot_btn)


func _build_back_footer(slot: Control) -> Button:
	var btn := Button.new()
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	SlideMenuKit.style_btn(
		btn,
		_styles["footer"] as StyleBox,
		_styles["footer_hover"] as StyleBox,
		_styles["footer_pressed"] as StyleBox
	)
	btn.pressed.connect(func() -> void: close())
	_wire_row_hover(btn)
	slot.add_child(btn)

	var m := SlideMenuKit.make_margin(16, 14, 0, 0)
	btn.add_child(m)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 10)
	m.add_child(row)

	var arrow := Control.new()
	arrow.custom_minimum_size = Vector2(18.0, 18.0)
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.draw.connect(
		func() -> void:
			var cy := arrow.size.y * 0.5
			arrow.draw_line(Vector2(15.0, cy), Vector2(3.5, cy), Color.WHITE, 2.0, true)
			arrow.draw_line(Vector2(8.5, cy - 5.0), Vector2(3.0, cy), Color.WHITE, 2.0, true)
			arrow.draw_line(Vector2(8.5, cy + 5.0), Vector2(3.0, cy), Color.WHITE, 2.0, true)
	)
	row.add_child(arrow)

	var lbl := SlideMenuKit.make_label("返回自由模式", SlideMenuKit.TITLE_FONT, 19, Color.WHITE)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(lbl)

	var tag := PanelContainer.new()
	tag.custom_minimum_size = Vector2(58.0, 24.0)
	tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.add_theme_stylebox_override("panel", SlideMenuKit.make_flat(Color(1.0, 1.0, 1.0, 0.12)))
	row.add_child(tag)

	var tag_lbl := SlideMenuKit.make_label(
		"M / ESC", SlideMenuKit.BODY_FONT, 10, Color(0.86, 0.90, 0.96, 0.92)
	)
	tag_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tag.add_child(tag_lbl)
	return btn


func _build_right_map_card() -> void:
	_map_card_anchor = Control.new()
	_map_card_anchor.name = "MapCardAnchor"
	_map_card_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_map_card_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_map_card_anchor)

	_map_card = PanelContainer.new()
	_map_card.name = "FullMapCard"
	_map_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_map_card.offset_left = 408.0
	_map_card.offset_top = 100.0
	_map_card.offset_right = -56.0
	_map_card.offset_bottom = -78.0

	var sb := StyleBoxFlat.new()
	sb.bg_color = SlideMenuKit.COLOR_CARD_BG
	sb.border_width_top = 4
	sb.border_color = SlideMenuKit.COLOR_CYAN
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 14.0
	sb.content_margin_bottom = 16.0
	_map_card.add_theme_stylebox_override("panel", sb)
	_map_card_anchor.add_child(_map_card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	_map_card.add_child(vb)

	var top_bar := HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 12)
	vb.add_child(top_bar)

	top_bar.add_child(
		SlideMenuKit.make_label(
			"厦门岛 1:2 实景路网", SlideMenuKit.TITLE_FONT, 19, SlideMenuKit.COLOR_INK_DARK
		)
	)
	var hint := SlideMenuKit.make_label(
		"点击地图地标点或左侧分段即可瞬移", SlideMenuKit.BODY_FONT, 11, SlideMenuKit.COLOR_INK_SUB
	)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_bar.add_child(hint)

	top_bar.add_child(_make_legend_chip(Color(0.14, 0.86, 1.0, 1.0), "主赛道"))
	top_bar.add_child(_make_legend_chip(Color(0.22, 0.90, 0.56, 1.0), "起点"))
	top_bar.add_child(_make_legend_chip(Color(0.96, 0.36, 0.22, 1.0), "终点"))

	_minimap = HudMinimap.new()
	_minimap.full_map_mode = true
	_minimap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_minimap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_minimap.landmark_selected.connect(
		func(idx: int) -> void:
			AudioManager.play_ui_click()
			landmark_selected.emit(idx)
			close(false)
	)
	vb.add_child(_minimap)


func _make_legend_chip(col: Color, label_txt: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", 5)

	var sw := ColorRect.new()
	sw.custom_minimum_size = Vector2(10.0, 10.0)
	sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sw.color = col
	sw.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(sw)

	hb.add_child(
		SlideMenuKit.make_label(label_txt, SlideMenuKit.BODY_FONT, 11, SlideMenuKit.COLOR_INK_SUB)
	)
	return hb


func _make_left_slot(h: float) -> Control:
	var slot := Control.new()
	slot.custom_minimum_size = Vector2(LEFT_WIDTH, h)
	slot.clip_contents = false
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return slot


func _make_right_arrow_icon() -> Control:
	var ctrl := Control.new()
	ctrl.custom_minimum_size = Vector2(18.0, 14.0)
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ctrl.draw.connect(
		func() -> void:
			var col := SlideMenuKit.COLOR_INK_ICON
			var cy := ctrl.size.y * 0.5
			ctrl.draw_line(Vector2(2.0, cy), Vector2(15.0, cy), col, 1.8, true)
			ctrl.draw_line(Vector2(10.5, cy - 4.2), Vector2(15.5, cy), col, 1.8, true)
			ctrl.draw_line(Vector2(10.5, cy + 4.2), Vector2(15.5, cy), col, 1.8, true)
	)
	return ctrl


func _wire_row_hover(btn: Button, arrow: Control = null) -> void:
	btn.mouse_entered.connect(
		func() -> void:
			if not _is_open or _is_animating:
				return
			var tw := _new_tween().set_parallel(true)
			_t(tw, btn, "position:x", 5.0, 0.14)
			if arrow != null:
				_t(tw, arrow, "position:x", 6.0, 0.14)
	)
	btn.mouse_exited.connect(
		func() -> void:
			var tw := _new_tween().set_parallel(true)
			if _is_open and not _is_animating:
				_t(tw, btn, "position:x", 0.0, 0.14)
			if arrow != null:
				_t(tw, arrow, "position:x", 2.0, 0.14)
	)
