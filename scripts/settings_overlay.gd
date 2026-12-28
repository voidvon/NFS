class_name SettingsOverlay
extends Control

signal opened
signal closed

const COLOR_CYAN := SlideMenuKit.COLOR_CYAN
const SLIDE_OFF_X := SlideMenuKit.SLIDE_OFF_X

var _is_open: bool = false
var _is_animating: bool = false
var _anim_tween: Tween = null
var _sens_tween: Tween = null
var _sens_dragging: bool = false
var _last_tilt_visible: bool = false

var _backdrop: TextureRect
var _close_anchor: Control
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

var _styles: Dictionary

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

	_styles = SlideMenuKit.create_style_bundle()
	_build_ui()
	SlideMenuKit.rebuild_shortcuts(_shortcuts_row, _shortcuts_data)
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
		SlideMenuKit.rebuild_shortcuts(_shortcuts_row, _shortcuts_data)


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
		_quality_sub_label.text = GameState.get_graphics_quality_summary()

	if _fps_limit_badge_label != null:
		_fps_limit_badge_label.text = GameState.get_target_fps_label()
		_apply_badge_style(
			_fps_limit_badge_panel,
			_fps_limit_badge_label,
			true,
			SlideMenuKit.get_target_fps_accent_color(GameState.target_fps)
		)
	if _fps_limit_sub_label != null:
		_fps_limit_sub_label.text = GameState.get_target_fps_summary()

	_tod_badge_label.text = GameState.get_time_mode_label()
	_apply_badge_style(_tod_badge_panel, _tod_badge_label, true, SlideMenuKit.get_tod_accent_color(GameState.time_of_day))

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


func _build_ui() -> void:
	_backdrop = SlideMenuKit.build_backdrop(self, close)
	_build_left_stack()
	_close_anchor = SlideMenuKit.build_close_button(
		self, "CloseSettingsBtn", "关闭设置", _styles, close, create_tween
	)
	var shortcuts := SlideMenuKit.build_shortcuts_strip(self)
	_shortcuts_anchor = shortcuts["anchor"]
	_shortcuts_row = shortcuts["row"]


func _build_left_stack() -> void:
	var left_root := Control.new()
	left_root.name = "LeftSettingsColumn"
	left_root.anchor_left = 0.0
	left_root.anchor_right = 0.0
	left_root.anchor_top = 0.0
	left_root.anchor_bottom = 1.0
	left_root.offset_left = 71.0
	left_root.offset_right = 71.0 + SlideMenuKit.PANEL_WIDTH
	left_root.offset_top = 14.0
	left_root.offset_bottom = -14.0
	left_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(left_root)

	var left_vbox := VBoxContainer.new()
	left_vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	left_vbox.alignment = BoxContainer.ALIGNMENT_CENTER
	left_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_vbox.add_theme_constant_override("separation", 0)
	left_root.add_child(left_vbox)

	_header_card = SlideMenuKit.build_header(
		left_vbox, "游戏设置", "SYSTEM SETTINGS · 操控与音画配置", SlideMenuKit.SETTINGS_HEADER_H
	)
	left_vbox.add_child(SlideMenuKit.make_spacer(8.0))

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

	left_vbox.add_child(SlideMenuKit.make_spacer(8.0))
	_return_card = SlideMenuKit.build_footer_row(
		left_vbox, "返回", "ESC", 64.0, _styles, close, _wire_row_hover
	)


func _add_toggle_row(
	parent: VBoxContainer, title_text: String, sub_text: String, on_press: Callable
) -> Dictionary:
	var row := SlideMenuKit.build_setting_row(parent, title_text, sub_text, _styles, on_press)
	_wire_row_hover(row["button"])
	return row


func _build_sensitivity_row(parent: VBoxContainer) -> void:
	var controls := SlideMenuKit.build_sensitivity_row(parent, _styles)
	_sens_slot = controls["slot"]
	_sens_card = controls["card"]
	_sens_val_label = controls["value"]
	_sens_bar = controls["bar"]
	_sens_bar.draw.connect(_draw_sens_bar)
	_sens_bar.gui_input.connect(_on_sens_bar_input)


func _draw_sens_bar() -> void:
	var sz := _sens_bar.size
	if sz.x < 8.0 or sz.y < 8.0:
		return
	var track_h := 8.0
	var y0 := (sz.y - track_h) * 0.5
	_sens_bar.draw_rect(Rect2(0.0, y0, sz.x, track_h), SlideMenuKit.COLOR_BAR_TRACK, true)

	var frac := clampf((GameState.tilt_sensitivity - 0.5) / 1.0, 0.0, 1.0)
	var fill_w := sz.x * frac
	if fill_w > 0.5:
		var segs := 24
		for i in range(segs):
			var t0 := float(i) / float(segs)
			var t1 := float(i + 1) / float(segs)
			var tm := (t0 + t1) * 0.5
			var c := (
				SlideMenuKit.COLOR_CYAN_DARK.lerp(SlideMenuKit.COLOR_CYAN_MID, tm / 0.5)
				if tm < 0.5
				else SlideMenuKit.COLOR_CYAN_MID.lerp(COLOR_CYAN, (tm - 0.5) / 0.5)
			)
			var x0 := t0 * fill_w
			var x1 := minf(t1 * fill_w + 0.6, fill_w)
			_sens_bar.draw_rect(Rect2(x0, y0, x1 - x0, track_h), c, true)

	# Sharp rectangular thumb indicator (0px radius)
	var thumb_w := 6.0
	var thumb_h := 16.0
	var thumb_x := clampf(fill_w - thumb_w * 0.5, 0.0, sz.x - thumb_w)
	var thumb_y := (sz.y - thumb_h) * 0.5
	_sens_bar.draw_rect(Rect2(thumb_x, thumb_y, thumb_w, thumb_h), SlideMenuKit.COLOR_SLATE_DARK, true)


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


func _wire_row_hover(btn: Button, _arrow: Control = null) -> void:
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
	SlideMenuKit.apply_badge({"panel": panel, "label": label}, label.text, active, accent_col)
