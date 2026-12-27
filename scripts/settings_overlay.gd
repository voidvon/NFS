class_name SettingsOverlay
extends Control

signal opened
signal closed

const TITLE_FONT: Font = preload("res://resources/lobby_title_font.tres")
const SUB_FONT: Font = preload("res://resources/hud_cjk_font.tres")
const BODY_FONT: Font = preload("res://resources/racing_font.tres")

const PANEL_WIDTH: float = 424.0
const SLIDE_OFF_X: float = -560.0

const COLOR_CARD_BG := Color(1.0, 1.0, 1.0, 0.985)
const COLOR_CARD_HOVER := Color(0.98, 0.995, 1.0, 1.0)
const COLOR_CARD_PRESSED := Color(0.915, 0.935, 0.96, 1.0)
const COLOR_INK_DARK := Color(0.067, 0.075, 0.094, 1.0)
const COLOR_INK_SUB := Color(0.35, 0.39, 0.46, 1.0)
const COLOR_CYAN := Color(0.376, 0.875, 0.839, 1.0)
const COLOR_CYAN_MID := Color(0.255, 0.510, 0.560, 1.0)
const COLOR_CYAN_DARK := Color(0.184, 0.243, 0.298, 1.0)
const COLOR_SLATE_DARK := Color(0.110, 0.133, 0.173, 1.0)
const COLOR_BADGE_OFF_BG := Color(0.895, 0.905, 0.922, 1.0)
const COLOR_BADGE_OFF_FG := Color(0.32, 0.36, 0.44, 1.0)
const COLOR_BAR_TRACK := Color(0.886, 0.882, 0.894, 1.0)

var _is_open: bool = false
var _is_animating: bool = false
var _anim_tween: Tween = null
var _sens_tween: Tween = null
var _sens_dragging: bool = false
var _last_tilt_visible: bool = false

var _backdrop: TextureRect
var _close_anchor: Control
var _close_btn: Button
var _close_icon: Control
var _shortcuts_anchor: Control
var _shortcuts_row: HBoxContainer

var _header_card: Control
var _return_card: Button

var _mode_card: Button
var _mode_badge_panel: PanelContainer
var _mode_badge_label: Label
var _mode_sub_label: Label

var _sens_slot: Control
var _sens_card: PanelContainer
var _sens_val_label: Label
var _sens_bar: Control

var _quality_card: Button
var _quality_sub_label: Label
var _quality_badge_panel: PanelContainer
var _quality_badge_label: Label

var _fps_limit_card: Button
var _fps_limit_sub_label: Label
var _fps_limit_badge_panel: PanelContainer
var _fps_limit_badge_label: Label

var _tod_card: Button
var _tod_badge_panel: PanelContainer
var _tod_badge_label: Label

var _fps_card: Button
var _fps_badge_panel: PanelContainer
var _fps_badge_label: Label

var _music_card: Button
var _music_badge_panel: PanelContainer
var _music_badge_label: Label

var _audio_card: Button
var _audio_badge_panel: PanelContainer
var _audio_badge_label: Label

var _sb_card_normal: StyleBoxFlat
var _sb_card_hover: StyleBoxFlat
var _sb_card_pressed: StyleBoxFlat
var _sb_return_normal: StyleBoxFlat
var _sb_return_hover: StyleBoxFlat
var _sb_return_pressed: StyleBoxFlat
var _sb_step_normal: StyleBoxFlat
var _sb_step_hover: StyleBoxFlat

var _shortcuts_data: Array[Dictionary] = [
	{"key": "Enter", "label": "赛事"},
	{"key": "F", "label": "自由模式"},
	{"key": "G", "label": "车库"},
	{"key": "N", "label": "切换时段"},
	{"key": "R", "label": "复位视角"},
	{"key": "ESC", "label": "返回"},
]


func _ready() -> void:
	name = "SettingsOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

	_init_styles()
	_build_ui()
	_rebuild_shortcuts()
	refresh()

	if not GameState.mobile_controls_changed.is_connected(refresh):
		GameState.mobile_controls_changed.connect(refresh)
	if not GameState.audio_settings_changed.is_connected(refresh):
		GameState.audio_settings_changed.connect(refresh)


func _exit_tree() -> void:
	if GameState.mobile_controls_changed.is_connected(refresh):
		GameState.mobile_controls_changed.disconnect(refresh)
	if GameState.audio_settings_changed.is_connected(refresh):
		GameState.audio_settings_changed.disconnect(refresh)


func is_open() -> bool:
	return _is_open


func set_shortcuts(items: Array[Dictionary]) -> void:
	_shortcuts_data = items
	if _shortcuts_row != null:
		_rebuild_shortcuts()


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


func open() -> void:
	if _is_open:
		return
	var starting_fresh := not visible
	_is_open = true
	_is_animating = true
	AudioManager.play_ui_click()

	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	if _sens_tween != null and _sens_tween.is_valid():
		_sens_tween.kill()

	_last_tilt_visible = GameState.get_active_mobile_control_mode() == GameState.CONTROL_MODE_TILT
	refresh()
	visible = true

	var slide_nodes := _get_visible_slide_nodes()
	if starting_fresh:
		_backdrop.modulate.a = 0.0
		for node in slide_nodes:
			node.position.x = SLIDE_OFF_X
			node.modulate.a = 0.0
		_close_anchor.position.x = 24.0
		_close_anchor.modulate.a = 0.0
		_shortcuts_anchor.position.y = 18.0
		_shortcuts_anchor.modulate.a = 0.0

	_anim_tween = create_tween().set_parallel(true)
	_tw(_anim_tween, _backdrop, "modulate:a", 1.0, 0.28, 0.0, Tween.TRANS_CUBIC, Tween.EASE_OUT)

	for i in range(slide_nodes.size()):
		var node := slide_nodes[i]
		var delay := float(i) * 0.038
		_tw(_anim_tween, node, "position:x", 0.0, 0.34, delay, Tween.TRANS_EXPO, Tween.EASE_OUT)
		_tw(_anim_tween, node, "modulate:a", 1.0, 0.20, delay, Tween.TRANS_CUBIC, Tween.EASE_OUT)

	_tw(
		_anim_tween, _close_anchor, "position:x", 0.0, 0.26, 0.05, Tween.TRANS_CUBIC, Tween.EASE_OUT
	)
	_tw(
		_anim_tween, _close_anchor, "modulate:a", 1.0, 0.22, 0.05, Tween.TRANS_CUBIC, Tween.EASE_OUT
	)
	_tw(
		_anim_tween,
		_shortcuts_anchor,
		"position:y",
		0.0,
		0.28,
		0.10,
		Tween.TRANS_CUBIC,
		Tween.EASE_OUT
	)
	_tw(
		_anim_tween,
		_shortcuts_anchor,
		"modulate:a",
		1.0,
		0.24,
		0.10,
		Tween.TRANS_CUBIC,
		Tween.EASE_OUT
	)
	_anim_tween.chain().tween_callback(func() -> void: _is_animating = false)
	opened.emit()


func close() -> void:
	if not _is_open:
		return
	_is_open = false
	_is_animating = true
	_sens_dragging = false
	AudioManager.play_ui_back()

	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	if _sens_tween != null and _sens_tween.is_valid():
		_sens_tween.kill()

	var slide_nodes := _get_visible_slide_nodes()
	_anim_tween = create_tween().set_parallel(true)

	var count := slide_nodes.size()
	for i in range(count):
		var node := slide_nodes[i]
		var delay := float(count - 1 - i) * 0.012
		_tw(
			_anim_tween,
			node,
			"position:x",
			SLIDE_OFF_X,
			0.22,
			delay,
			Tween.TRANS_QUAD,
			Tween.EASE_IN
		)
		_tw(_anim_tween, node, "modulate:a", 0.0, 0.16, delay, Tween.TRANS_QUAD, Tween.EASE_IN)

	_tw(_anim_tween, _close_anchor, "position:x", 24.0, 0.18, 0.0, Tween.TRANS_CUBIC, Tween.EASE_IN)
	_tw(_anim_tween, _close_anchor, "modulate:a", 0.0, 0.16, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(
		_anim_tween,
		_shortcuts_anchor,
		"position:y",
		18.0,
		0.18,
		0.0,
		Tween.TRANS_CUBIC,
		Tween.EASE_IN
	)
	_tw(
		_anim_tween,
		_shortcuts_anchor,
		"modulate:a",
		0.0,
		0.16,
		0.0,
		Tween.TRANS_QUAD,
		Tween.EASE_IN
	)
	_tw(_anim_tween, _backdrop, "modulate:a", 0.0, 0.24, 0.06, Tween.TRANS_CUBIC, Tween.EASE_IN_OUT)
	_anim_tween.chain().tween_callback(
		func() -> void:
			_is_animating = false
			if not _is_open:
				visible = false
	)
	closed.emit()


func _tw(
	tw: Tween,
	obj: Object,
	prop: String,
	val: Variant,
	dur: float,
	delay: float,
	trans: Tween.TransitionType,
	ease_type: Tween.EaseType
) -> void:
	var tweener := tw.tween_property(obj, prop, val, dur).set_trans(trans).set_ease(ease_type)
	if delay > 0.0:
		tweener.set_delay(delay)


func refresh() -> void:
	if _mode_badge_label == null:
		return

	var is_tilt := GameState.get_active_mobile_control_mode() == GameState.CONTROL_MODE_TILT
	_mode_badge_label.text = GameState.get_mobile_control_mode_label()
	_mode_sub_label.text = "MOBILE CONTROLS · 点击切换" if GameState.web_tilt_hint.is_empty() else GameState.web_tilt_hint
	_apply_badge_style(_mode_badge_panel, _mode_badge_label, true, COLOR_CYAN)

	var tilt_changed := is_tilt != _last_tilt_visible
	_last_tilt_visible = is_tilt
	_sens_slot.visible = is_tilt
	if is_tilt and tilt_changed and _is_open and not _is_animating:
		_animate_sens_reveal()
	elif is_tilt and not _is_animating:
		_sens_card.position.x = 0.0
		_sens_card.modulate.a = 1.0

	_sens_val_label.text = "%d%%" % int(roundf(GameState.tilt_sensitivity * 100.0))
	_sens_bar.queue_redraw()

	if _quality_badge_label != null:
		_quality_badge_label.text = GameState.get_graphics_quality_label()
		_apply_badge_style(
			_quality_badge_panel,
			_quality_badge_label,
			true,
			SlideMenuKit.get_graphics_quality_accent_color(GameState.graphics_quality)
		)
	if _quality_sub_label != null:
		_quality_sub_label.text = "GRAPHICS · %s" % GameState.get_graphics_quality_summary()

	if _fps_limit_badge_label != null:
		_fps_limit_badge_label.text = GameState.get_target_fps_label()
		_apply_badge_style(
			_fps_limit_badge_panel,
			_fps_limit_badge_label,
			true,
			SlideMenuKit.get_target_fps_accent_color(GameState.target_fps)
		)
	if _fps_limit_sub_label != null:
		_fps_limit_sub_label.text = "FRAME RATE · %s" % GameState.get_target_fps_summary()

	_tod_badge_label.text = GameState.get_time_mode_label()
	_apply_badge_style(_tod_badge_panel, _tod_badge_label, true, _get_tod_accent_color())

	_fps_badge_label.text = "开启" if GameState.show_fps_overlay else "关闭"
	_apply_badge_style(_fps_badge_panel, _fps_badge_label, GameState.show_fps_overlay, COLOR_CYAN)

	var music_on := GameState.is_music_enabled()
	_music_badge_label.text = "开启" if music_on else "关闭"
	_apply_badge_style(_music_badge_panel, _music_badge_label, music_on, COLOR_CYAN)

	var master_on := GameState.is_master_audio_enabled()
	_audio_badge_label.text = "开启" if master_on else "关闭"
	_apply_badge_style(_audio_badge_panel, _audio_badge_label, master_on, COLOR_CYAN)


func _get_visible_slide_nodes() -> Array[Control]:
	var nodes: Array[Control] = [_header_card, _mode_card]
	if _sens_slot != null and _sens_slot.visible:
		nodes.append(_sens_card)
	nodes.append_array(
		[
			_quality_card,
			_fps_limit_card,
			_tod_card,
			_fps_card,
			_music_card,
			_audio_card,
			_return_card,
		]
	)
	return nodes


func _animate_sens_reveal() -> void:
	if _sens_tween != null and _sens_tween.is_valid():
		_sens_tween.kill()
	_sens_card.position.x = -120.0
	_sens_card.modulate.a = 0.0
	_sens_tween = create_tween().set_parallel(true)
	_tw(_sens_tween, _sens_card, "position:x", 0.0, 0.24, 0.0, Tween.TRANS_EXPO, Tween.EASE_OUT)
	_tw(_sens_tween, _sens_card, "modulate:a", 1.0, 0.18, 0.0, Tween.TRANS_CUBIC, Tween.EASE_OUT)


func _make_flat(
	bg: Color, b_left: int = 0, b_other: int = 0, b_col: Color = Color.TRANSPARENT
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	if b_left > 0 or b_other > 0:
		sb.border_width_left = b_left
		sb.border_width_top = b_other
		sb.border_width_right = b_other
		sb.border_width_bottom = b_other
		sb.border_color = b_col
	return sb


func _make_label(text_val: String, font_res: Font, sz: int, col: Color) -> Label:
	var lbl := Label.new()
	lbl.text = text_val
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_override("font", font_res)
	lbl.add_theme_font_size_override("font_size", sz)
	lbl.add_theme_color_override("font_color", col)
	return lbl


func _init_styles() -> void:
	_sb_card_normal = _make_flat(COLOR_CARD_BG)
	_sb_card_hover = _make_flat(COLOR_CARD_HOVER, 4, 1, COLOR_CYAN)
	_sb_card_pressed = _make_flat(COLOR_CARD_PRESSED, 4, 1, COLOR_CYAN_MID)
	_sb_return_normal = _make_flat(
		Color(0.105, 0.128, 0.168, 0.94), 1, 1, Color(1.0, 1.0, 1.0, 0.24)
	)
	_sb_return_hover = _make_flat(Color(0.145, 0.175, 0.228, 0.98), 4, 1, COLOR_CYAN)
	_sb_return_pressed = _make_flat(Color(0.085, 0.102, 0.135, 1.0), 4, 1, COLOR_CYAN_MID)
	_sb_step_normal = _make_flat(COLOR_BADGE_OFF_BG)
	_sb_step_hover = _make_flat(COLOR_SLATE_DARK)


func _build_ui() -> void:
	_build_backdrop()
	_build_left_stack()
	_build_close_button()
	_build_shortcuts_strip()


func _build_backdrop() -> void:
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.42, 1.0])
	grad.colors = PackedColorArray(
		[
			Color(0.032, 0.040, 0.058, 0.93),
			Color(0.035, 0.044, 0.064, 0.84),
			Color(0.040, 0.050, 0.072, 0.56),
		]
	)
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.width = 256
	tex.height = 4
	tex.fill_from = Vector2(0.0, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)

	_backdrop = TextureRect.new()
	_backdrop.name = "BackdropScrim"
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.texture = tex
	_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop.stretch_mode = TextureRect.STRETCH_SCALE
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	_backdrop.gui_input.connect(
		func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton:
				var mb := ev as InputEventMouseButton
				if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
					close()
	)
	add_child(_backdrop)


func _build_left_stack() -> void:
	var left_root := Control.new()
	left_root.name = "LeftSettingsColumn"
	left_root.anchor_left = 0.0
	left_root.anchor_right = 0.0
	left_root.anchor_top = 0.0
	left_root.anchor_bottom = 1.0
	left_root.offset_left = 71.0
	left_root.offset_right = 71.0 + PANEL_WIDTH
	left_root.offset_top = 24.0
	left_root.offset_bottom = -24.0
	left_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(left_root)

	var left_vbox := VBoxContainer.new()
	left_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	left_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	left_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_theme_constant_override("separation", 0)
	left_root.add_child(left_vbox)

	# Header block inside plain slot so VBoxContainer never resets position.x
	var header_slot := _make_slot(88.0)
	left_vbox.add_child(header_slot)

	_header_card = Control.new()
	_header_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_header_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_slot.add_child(_header_card)

	var header_vb := VBoxContainer.new()
	header_vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	header_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_vb.add_theme_constant_override("separation", 5)
	_header_card.add_child(header_vb)

	var accent_bar := ColorRect.new()
	accent_bar.custom_minimum_size = Vector2(36.0, 3.0)
	accent_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	accent_bar.color = COLOR_CYAN
	accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header_vb.add_child(accent_bar)

	var title := _make_label("游戏设置", TITLE_FONT, 48, Color.WHITE)
	title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.44))
	title.add_theme_constant_override("shadow_offset_y", 3)
	header_vb.add_child(title)

	var sub := _make_label("SYSTEM SETTINGS · 操控与音画配置", SUB_FONT, 13, Color(0.84, 0.88, 0.94, 0.88))
	header_vb.add_child(sub)

	var sp_head := Control.new()
	sp_head.custom_minimum_size = Vector2(0.0, 10.0)
	sp_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_child(sp_head)

	# Vertical list of setting buttons
	var items_vbox := VBoxContainer.new()
	items_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	items_vbox.add_theme_constant_override("separation", 6)
	left_vbox.add_child(items_vbox)

	var mode_item := _add_toggle_row(
		items_vbox,
		"操控方式",
		"MOBILE CONTROLS · 点击切换",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.toggle_mobile_control_mode()
	)
	_mode_card = mode_item["button"] as Button
	_mode_sub_label = mode_item["sub_label"] as Label
	_mode_badge_panel = mode_item["badge_panel"] as PanelContainer
	_mode_badge_label = mode_item["badge_label"] as Label

	_build_sensitivity_row(items_vbox)

	var quality_item := _add_toggle_row(
		items_vbox,
		"画面质量",
		"GRAPHICS · 点击切换抗锯齿与分辨率",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_graphics_quality()
	)
	_quality_card = quality_item["button"] as Button
	_quality_sub_label = quality_item["sub_label"] as Label
	_quality_badge_panel = quality_item["badge_panel"] as PanelContainer
	_quality_badge_label = quality_item["badge_label"] as Label

	var fps_limit_item := _add_toggle_row(
		items_vbox,
		"帧率上限",
		"FRAME RATE · 点击切换目标帧率",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_target_fps()
	)
	_fps_limit_card = fps_limit_item["button"] as Button
	_fps_limit_sub_label = fps_limit_item["sub_label"] as Label
	_fps_limit_badge_panel = fps_limit_item["badge_panel"] as PanelContainer
	_fps_limit_badge_label = fps_limit_item["badge_label"] as Label

	var tod_item := _add_toggle_row(
		items_vbox,
		"赛道时段",
		"TIME OF DAY · 点击循环切换",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_time_of_day()
	)
	_tod_card = tod_item["button"] as Button
	_tod_badge_panel = tod_item["badge_panel"] as PanelContainer
	_tod_badge_label = tod_item["badge_label"] as Label

	var fps_item := _add_toggle_row(
		items_vbox,
		"帧率显示",
		"FPS MONITOR · 实时性能监测",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_fps_overlay_visible(not GameState.show_fps_overlay)
	)
	_fps_card = fps_item["button"] as Button
	_fps_badge_panel = fps_item["badge_panel"] as PanelContainer
	_fps_badge_label = fps_item["badge_label"] as Label

	var music_item := _add_toggle_row(
		items_vbox,
		"背景音乐",
		"MUSIC · 极品飞车17 原声",
		func() -> void:
			GameState.toggle_music_enabled()
			AudioManager.play_ui_click()
	)
	_music_card = music_item["button"] as Button
	_music_badge_panel = music_item["badge_panel"] as PanelContainer
	_music_badge_label = music_item["badge_label"] as Label

	var audio_item := _add_toggle_row(
		items_vbox,
		"游戏总音频",
		"MASTER AUDIO · 全局静音开关",
		func() -> void:
			var now_on := GameState.toggle_master_audio_enabled()
			if now_on:
				AudioManager.play_ui_click()
	)
	_audio_card = audio_item["button"] as Button
	_audio_badge_panel = audio_item["badge_panel"] as PanelContainer
	_audio_badge_label = audio_item["badge_label"] as Label

	var sp_foot := Control.new()
	sp_foot.custom_minimum_size = Vector2(0.0, 10.0)
	sp_foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_child(sp_foot)

	_build_return_row(left_vbox)


func _make_slot(height: float) -> Control:
	var slot := Control.new()
	slot.custom_minimum_size = Vector2(PANEL_WIDTH, height)
	slot.clip_contents = false
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return slot


func _add_toggle_row(
	parent: VBoxContainer, title_text: String, sub_text: String, on_press: Callable
) -> Dictionary:
	var slot := _make_slot(50.0)
	parent.add_child(slot)

	var btn := Button.new()
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_stylebox_override("normal", _sb_card_normal)
	btn.add_theme_stylebox_override("hover", _sb_card_hover)
	btn.add_theme_stylebox_override("pressed", _sb_card_pressed)
	btn.add_theme_stylebox_override("focus", _sb_card_hover)
	btn.pressed.connect(on_press)
	_wire_row_hover(btn)
	slot.add_child(btn)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	btn.add_child(margin)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 12)
	margin.add_child(row)

	var text_vb := VBoxContainer.new()
	text_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	text_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_vb.add_theme_constant_override("separation", 2)
	row.add_child(text_vb)

	text_vb.add_child(_make_label(title_text, TITLE_FONT, 19, COLOR_INK_DARK))
	var sub_lbl := _make_label(sub_text, BODY_FONT, 11, COLOR_INK_SUB)
	text_vb.add_child(sub_lbl)

	var badge_panel := PanelContainer.new()
	badge_panel.custom_minimum_size = Vector2(102.0, 28.0)
	badge_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	badge_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(badge_panel)

	var badge_label := _make_label("", BODY_FONT, 13, Color.WHITE)
	badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge_panel.add_child(badge_label)

	return {
		"button": btn,
		"sub_label": sub_lbl,
		"badge_panel": badge_panel,
		"badge_label": badge_label,
	}


func _build_sensitivity_row(parent: VBoxContainer) -> void:
	_sens_slot = _make_slot(64.0)
	parent.add_child(_sens_slot)

	_sens_card = PanelContainer.new()
	_sens_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sb := StyleBoxFlat.new()
	sb.bg_color = COLOR_CARD_BG
	sb.border_width_left = 4
	sb.border_color = COLOR_CYAN
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 9.0
	_sens_card.add_theme_stylebox_override("panel", sb)
	_sens_slot.add_child(_sens_card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	_sens_card.add_child(vb)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	vb.add_child(top_row)

	top_row.add_child(_make_label("倾斜灵敏度", TITLE_FONT, 17, COLOR_INK_DARK))

	var sub := _make_label("TILT SENSITIVITY", BODY_FONT, 11, COLOR_INK_SUB)
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_row.add_child(sub)

	_sens_val_label = _make_label("100%", BODY_FONT, 14, COLOR_SLATE_DARK)
	_sens_val_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top_row.add_child(_sens_val_label)

	var bar_row := HBoxContainer.new()
	bar_row.add_theme_constant_override("separation", 8)
	vb.add_child(bar_row)

	var minus_btn := _make_step_button("-")
	minus_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_tilt_sensitivity(GameState.tilt_sensitivity - 0.05)
	)
	bar_row.add_child(minus_btn)

	_sens_bar = Control.new()
	_sens_bar.custom_minimum_size = Vector2(0.0, 22.0)
	_sens_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sens_bar.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_sens_bar.draw.connect(_draw_sens_bar)
	_sens_bar.gui_input.connect(_on_sens_bar_input)
	bar_row.add_child(_sens_bar)

	var plus_btn := _make_step_button("+")
	plus_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_tilt_sensitivity(GameState.tilt_sensitivity + 0.05)
	)
	bar_row.add_child(plus_btn)


func _make_step_button(glyph: String) -> Button:
	var btn := Button.new()
	btn.text = glyph
	btn.custom_minimum_size = Vector2(28.0, 22.0)
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_override("font", BODY_FONT)
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_stylebox_override("normal", _sb_step_normal)
	btn.add_theme_stylebox_override("hover", _sb_step_hover)
	btn.add_theme_stylebox_override("pressed", _sb_step_hover)
	btn.add_theme_color_override("font_color", COLOR_SLATE_DARK)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	return btn


func _draw_sens_bar() -> void:
	var sz := _sens_bar.size
	if sz.x < 8.0 or sz.y < 8.0:
		return
	var track_h := 8.0
	var y0 := (sz.y - track_h) * 0.5
	_sens_bar.draw_rect(Rect2(0.0, y0, sz.x, track_h), COLOR_BAR_TRACK, true)

	var frac := clampf((GameState.tilt_sensitivity - 0.5) / 1.0, 0.0, 1.0)
	var fill_w := sz.x * frac
	if fill_w > 0.5:
		var segs := 24
		for i in range(segs):
			var t0 := float(i) / float(segs)
			var t1 := float(i + 1) / float(segs)
			var tm := (t0 + t1) * 0.5
			var c := (
				COLOR_CYAN_DARK.lerp(COLOR_CYAN_MID, tm / 0.5)
				if tm < 0.5
				else COLOR_CYAN_MID.lerp(COLOR_CYAN, (tm - 0.5) / 0.5)
			)
			var x0 := t0 * fill_w
			var x1 := minf(t1 * fill_w + 0.6, fill_w)
			_sens_bar.draw_rect(Rect2(x0, y0, x1 - x0, track_h), c, true)

	# Sharp rectangular thumb indicator (0px radius)
	var thumb_w := 6.0
	var thumb_h := 16.0
	var thumb_x := clampf(fill_w - thumb_w * 0.5, 0.0, sz.x - thumb_w)
	var thumb_y := (sz.y - thumb_h) * 0.5
	_sens_bar.draw_rect(Rect2(thumb_x, thumb_y, thumb_w, thumb_h), COLOR_SLATE_DARK, true)


func _on_sens_bar_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton:
		var mb := ev as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_sens_dragging = mb.pressed
			if mb.pressed:
				_update_sens_from_x(mb.position.x)
	elif ev is InputEventMouseMotion and _sens_dragging:
		_update_sens_from_x((ev as InputEventMouseMotion).position.x)


func _update_sens_from_x(local_x: float) -> void:
	var w := maxf(_sens_bar.size.x, 1.0)
	var ratio := clampf(local_x / w, 0.0, 1.0)
	var stepped := roundf((0.5 + ratio * 1.0) * 20.0) / 20.0
	GameState.set_tilt_sensitivity(stepped)


func _build_return_row(parent: VBoxContainer) -> void:
	var slot := _make_slot(44.0)
	parent.add_child(slot)

	_return_card = Button.new()
	_return_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_return_card.focus_mode = Control.FOCUS_NONE
	_return_card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_return_card.add_theme_stylebox_override("normal", _sb_return_normal)
	_return_card.add_theme_stylebox_override("hover", _sb_return_hover)
	_return_card.add_theme_stylebox_override("pressed", _sb_return_pressed)
	_return_card.add_theme_stylebox_override("focus", _sb_return_hover)
	_return_card.pressed.connect(close)
	_wire_row_hover(_return_card)
	slot.add_child(_return_card)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 18)
	_return_card.add_child(margin)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 10)
	margin.add_child(row)

	var arrow := Control.new()
	arrow.custom_minimum_size = Vector2(18.0, 18.0)
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.draw.connect(_draw_back_arrow.bind(arrow))
	row.add_child(arrow)

	var lbl := Label.new()
	lbl.text = "返回"
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_override("font", TITLE_FONT)
	lbl.add_theme_font_size_override("font_size", 20)
	lbl.add_theme_color_override("font_color", Color.WHITE)
	row.add_child(lbl)

	var esc_tag := PanelContainer.new()
	esc_tag.custom_minimum_size = Vector2(46.0, 24.0)
	esc_tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	esc_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var esc_sb := StyleBoxFlat.new()
	esc_sb.bg_color = Color(1.0, 1.0, 1.0, 0.12)
	esc_tag.add_theme_stylebox_override("panel", esc_sb)
	row.add_child(esc_tag)

	var esc_lbl := Label.new()
	esc_lbl.text = "ESC"
	esc_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	esc_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	esc_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	esc_lbl.add_theme_font_override("font", BODY_FONT)
	esc_lbl.add_theme_font_size_override("font_size", 11)
	esc_lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.96, 0.92))
	esc_tag.add_child(esc_lbl)


func _draw_back_arrow(ctrl: Control) -> void:
	var cy := ctrl.size.y * 0.5
	var col := Color.WHITE
	ctrl.draw_line(Vector2(15.0, cy), Vector2(3.5, cy), col, 2.0, true)
	ctrl.draw_line(Vector2(8.5, cy - 5.0), Vector2(3.0, cy), col, 2.0, true)
	ctrl.draw_line(Vector2(8.5, cy + 5.0), Vector2(3.0, cy), col, 2.0, true)


func _build_close_button() -> void:
	_close_anchor = Control.new()
	_close_anchor.name = "CloseAnchor"
	_close_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_close_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_close_anchor)

	_close_btn = Button.new()
	_close_btn.name = "CloseSettingsBtn"
	_close_btn.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_close_btn.offset_left = -120.0
	_close_btn.offset_top = 44.0
	_close_btn.offset_right = -72.0
	_close_btn.offset_bottom = 92.0
	_close_btn.focus_mode = Control.FOCUS_NONE
	_close_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_close_btn.tooltip_text = "关闭设置"
	_close_btn.add_theme_stylebox_override("normal", _sb_card_normal)
	_close_btn.add_theme_stylebox_override("hover", _sb_card_hover)
	_close_btn.add_theme_stylebox_override("pressed", _sb_card_pressed)
	_close_btn.add_theme_stylebox_override("focus", _sb_card_hover)
	_close_btn.pressed.connect(close)
	_close_anchor.add_child(_close_btn)

	_close_icon = Control.new()
	_close_icon.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_close_icon.offset_left = -12.0
	_close_icon.offset_top = -12.0
	_close_icon.offset_right = 12.0
	_close_icon.offset_bottom = 12.0
	_close_icon.pivot_offset = Vector2(12.0, 12.0)
	_close_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_close_icon.draw.connect(_draw_close_icon)
	_close_btn.add_child(_close_icon)

	_close_btn.mouse_entered.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_close_icon, "rotation_degrees", 90.0, 0.22)
	)
	_close_btn.mouse_exited.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_close_icon, "rotation_degrees", 0.0, 0.22)
	)


func _draw_close_icon() -> void:
	var pad := 5.0
	var sz := _close_icon.size
	var col := Color(0.078, 0.094, 0.122, 1.0)
	_close_icon.draw_line(Vector2(pad, pad), Vector2(sz.x - pad, sz.y - pad), col, 2.2, true)
	_close_icon.draw_line(Vector2(sz.x - pad, pad), Vector2(pad, sz.y - pad), col, 2.2, true)


func _build_shortcuts_strip() -> void:
	_shortcuts_anchor = Control.new()
	_shortcuts_anchor.name = "ShortcutsAnchor"
	_shortcuts_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shortcuts_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shortcuts_anchor)

	var card := PanelContainer.new()
	card.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	card.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	card.offset_left = -72.0
	card.offset_right = -72.0
	card.offset_top = -44.0
	card.offset_bottom = -44.0
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.055, 0.070, 0.095, 0.80)
	sb.border_width_left = 3
	sb.border_color = COLOR_CYAN
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	card.add_theme_stylebox_override("panel", sb)
	_shortcuts_anchor.add_child(card)

	_shortcuts_row = HBoxContainer.new()
	_shortcuts_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shortcuts_row.add_theme_constant_override("separation", 14)
	card.add_child(_shortcuts_row)


func _rebuild_shortcuts() -> void:
	for child in _shortcuts_row.get_children():
		child.queue_free()

	for entry in _shortcuts_data:
		var item := HBoxContainer.new()
		item.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item.add_theme_constant_override("separation", 6)
		_shortcuts_row.add_child(item)

		var cap := PanelContainer.new()
		cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var cap_sb := StyleBoxFlat.new()
		cap_sb.bg_color = Color(1.0, 1.0, 1.0, 0.14)
		cap_sb.content_margin_left = 6.0
		cap_sb.content_margin_right = 6.0
		cap_sb.content_margin_top = 2.0
		cap_sb.content_margin_bottom = 2.0
		cap.add_theme_stylebox_override("panel", cap_sb)
		item.add_child(cap)

		var key_lbl := Label.new()
		key_lbl.text = str(entry.get("key", ""))
		key_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		key_lbl.add_theme_font_override("font", BODY_FONT)
		key_lbl.add_theme_font_size_override("font_size", 11)
		key_lbl.add_theme_color_override("font_color", Color.WHITE)
		cap.add_child(key_lbl)

		var desc_lbl := Label.new()
		desc_lbl.text = str(entry.get("label", ""))
		desc_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		desc_lbl.add_theme_font_override("font", BODY_FONT)
		desc_lbl.add_theme_font_size_override("font_size", 11)
		desc_lbl.add_theme_color_override("font_color", Color(0.78, 0.83, 0.90, 0.92))
		item.add_child(desc_lbl)


func _wire_row_hover(btn: Button) -> void:
	btn.mouse_entered.connect(
		func() -> void:
			if not _is_open or _is_animating:
				return
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(btn, "position:x", 6.0, 0.14)
	)
	btn.mouse_exited.connect(
		func() -> void:
			if not _is_open or _is_animating:
				return
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(btn, "position:x", 0.0, 0.14)
	)


func _apply_badge_style(
	panel: PanelContainer, label: Label, active: bool, accent_col: Color
) -> void:
	var sb := StyleBoxFlat.new()
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	if active:
		sb.bg_color = COLOR_SLATE_DARK
		sb.border_width_left = 3
		sb.border_color = accent_col
		label.add_theme_color_override("font_color", Color.WHITE)
	else:
		sb.bg_color = COLOR_BADGE_OFF_BG
		label.add_theme_color_override("font_color", COLOR_BADGE_OFF_FG)
	panel.add_theme_stylebox_override("panel", sb)


func _get_tod_accent_color() -> Color:
	match GameState.time_of_day:
		GameState.TIME_MODE_DAY:
			return Color(0.306, 0.659, 0.941, 1.0)
		GameState.TIME_MODE_SUNSET:
			return Color(0.961, 0.545, 0.231, 1.0)
		GameState.TIME_MODE_NIGHT:
			return Color(0.486, 0.424, 0.965, 1.0)
		_:
			return COLOR_CYAN
