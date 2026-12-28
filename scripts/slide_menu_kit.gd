class_name SlideMenuKit
extends RefCounted

const TITLE_FONT: Font = preload("res://resources/lobby_title_font.tres")
const SUB_FONT: Font = preload("res://resources/hud_cjk_font.tres")
const BODY_FONT: Font = preload("res://resources/racing_font.tres")

const PANEL_WIDTH: float = 600.0
const SLIDE_OFF_X: float = -740.0
const SETTINGS_ROW_H := 64.0
const SETTINGS_HEADER_H := 94.0

const COLOR_CARD_BG := Color(1.0, 1.0, 1.0, 0.985)
const COLOR_CARD_HOVER := Color(0.98, 0.995, 1.0, 1.0)
const COLOR_CARD_PRESSED := Color(0.915, 0.935, 0.96, 1.0)
const COLOR_INK_DARK := Color(0.067, 0.075, 0.094, 1.0)
const COLOR_INK_ICON := Color(0.078, 0.094, 0.122, 1.0)
const COLOR_INK_SUB := Color(0.35, 0.39, 0.46, 1.0)
const COLOR_CYAN := Color(0.376, 0.875, 0.839, 1.0)
const COLOR_CYAN_MID := Color(0.255, 0.510, 0.560, 1.0)
const COLOR_CYAN_DARK := Color(0.184, 0.243, 0.298, 1.0)
const COLOR_SLATE_DARK := Color(0.110, 0.133, 0.173, 1.0)
const COLOR_BADGE_OFF_BG := Color(0.895, 0.905, 0.922, 1.0)
const COLOR_BADGE_OFF_FG := Color(0.32, 0.36, 0.44, 1.0)
const COLOR_BAR_TRACK := Color(0.886, 0.882, 0.894, 1.0)


static func create_style_bundle() -> Dictionary:
	return {
		"card": make_flat(COLOR_CARD_BG),
		"card_primary": make_flat(COLOR_CARD_BG, 4, 0, COLOR_CYAN),
		"card_hover": make_flat(COLOR_CARD_HOVER, 4, 1, COLOR_CYAN),
		"card_pressed": make_flat(COLOR_CARD_PRESSED, 4, 1, COLOR_CYAN_MID),
		"footer": make_flat(Color(0.105, 0.128, 0.168, 0.94), 1, 1, Color(1.0, 1.0, 1.0, 0.24)),
		"footer_hover": make_flat(Color(0.145, 0.175, 0.228, 0.98), 4, 1, COLOR_CYAN),
		"footer_pressed": make_flat(Color(0.085, 0.102, 0.135, 1.0), 4, 1, COLOR_CYAN_MID),
		"step": make_flat(COLOR_BADGE_OFF_BG),
		"step_hover": make_flat(COLOR_SLATE_DARK),
		"calib": make_flat(COLOR_SLATE_DARK, 3, 0, COLOR_CYAN),
		"calib_hover": make_flat(Color(0.155, 0.195, 0.255, 1.0), 3, 0, COLOR_CYAN),
		"calib_done": make_flat(COLOR_CYAN_MID, 3, 0, COLOR_CYAN),
	}


static func make_flat(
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


static func make_label(txt: String, font_res: Font, sz: int, col: Color) -> Label:
	var lbl := Label.new()
	lbl.text = txt
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_override("font", font_res)
	lbl.add_theme_font_size_override("font_size", sz)
	lbl.add_theme_color_override("font_color", col)
	return lbl


static func make_slot(h: float) -> Control:
	var slot := Control.new()
	slot.custom_minimum_size = Vector2(PANEL_WIDTH, h)
	slot.clip_contents = false
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return slot


static func make_spacer(h: float) -> Control:
	var sp := Control.new()
	sp.custom_minimum_size = Vector2(0.0, h)
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return sp


static func make_margin(l: int, r: int, t: int, b: int) -> MarginContainer:
	var m := MarginContainer.new()
	m.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_theme_constant_override("margin_left", l)
	m.add_theme_constant_override("margin_right", r)
	m.add_theme_constant_override("margin_top", t)
	m.add_theme_constant_override("margin_bottom", b)
	return m


static func style_btn(btn: Button, n: StyleBox, h: StyleBox, p: StyleBox) -> void:
	btn.focus_mode = Control.FOCUS_NONE
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_stylebox_override("normal", n)
	btn.add_theme_stylebox_override("hover", h)
	btn.add_theme_stylebox_override("pressed", p)
	btn.add_theme_stylebox_override("focus", h)


static func build_backdrop(parent: Control, on_click: Callable) -> TextureRect:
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

	var backdrop := TextureRect.new()
	backdrop.name = "BackdropScrim"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.texture = tex
	backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	backdrop.stretch_mode = TextureRect.STRETCH_SCALE
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.gui_input.connect(
		func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton:
				var mb := ev as InputEventMouseButton
				if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
					on_click.call()
	)
	parent.add_child(backdrop)
	return backdrop


static func build_header(
	parent: VBoxContainer, h_title: String, h_sub: String, slot_h: float
) -> Control:
	var slot := make_slot(slot_h)
	parent.add_child(slot)
	var card := Control.new()
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(card)

	var vb := VBoxContainer.new()
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 2)
	card.add_child(vb)

	var accent := ColorRect.new()
	accent.custom_minimum_size = Vector2(36.0, 3.0)
	accent.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	accent.color = COLOR_CYAN
	accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(accent)

	var title := make_label(h_title, TITLE_FONT, 46 if slot_h == SETTINGS_HEADER_H else 52, Color.WHITE)
	title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.44))
	title.add_theme_constant_override("shadow_offset_y", 3)
	vb.add_child(title)
	vb.add_child(make_label(h_sub, SUB_FONT, 19, Color(0.84, 0.88, 0.94, 0.88)))
	return card


# Both settings screens use the same height budget, including the optional tilt row.
static func build_setting_row(
	parent: VBoxContainer, title: String, detail: String, styles: Dictionary, on_press: Callable
) -> Dictionary:
	var slot := make_slot(SETTINGS_ROW_H)
	parent.add_child(slot)
	var btn := Button.new()
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	style_btn(btn, styles["card"], styles["card_hover"], styles["card_pressed"])
	btn.pressed.connect(on_press)
	slot.add_child(btn)

	var margin := make_margin(20, 16, 0, 0)
	btn.add_child(margin)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 12)
	margin.add_child(row)
	var labels := VBoxContainer.new()
	labels.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	labels.alignment = BoxContainer.ALIGNMENT_CENTER
	labels.mouse_filter = Control.MOUSE_FILTER_IGNORE
	labels.add_theme_constant_override("separation", 0)
	row.add_child(labels)
	labels.add_child(make_label(title, TITLE_FONT, 28, COLOR_INK_DARK))
	var sub := make_label(detail, BODY_FONT, 19, COLOR_INK_SUB)
	sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	labels.add_child(sub)

	var badge := PanelContainer.new()
	badge.custom_minimum_size = Vector2(142, 42)
	badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(badge)
	var value := make_label("", BODY_FONT, 24, Color.WHITE)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.add_child(value)
	return {"button": btn, "sub_label": sub, "badge_panel": badge, "badge_label": value}


static func build_sensitivity_row(
	parent: VBoxContainer, styles: Dictionary, on_calibrate := Callable()
) -> Dictionary:
	var slot := make_slot(SETTINGS_ROW_H)
	parent.add_child(slot)
	var card := PanelContainer.new()
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := make_flat(COLOR_CARD_BG, 4, 0, COLOR_CYAN)
	bg.content_margin_left = 18
	bg.content_margin_right = 12
	bg.content_margin_top = 5
	bg.content_margin_bottom = 5
	card.add_theme_stylebox_override("panel", bg)
	slot.add_child(card)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	card.add_child(row)
	row.add_child(make_label("倾斜灵敏度", TITLE_FONT, 24, COLOR_INK_DARK))
	var value := make_label("100%", BODY_FONT, 22, COLOR_SLATE_DARK)
	value.custom_minimum_size.x = 64
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value)
	var bar := Control.new()
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	for delta in [-0.05, 0.05]:
		var step := Button.new()
		step.text = "-" if delta < 0 else "+"
		step.custom_minimum_size = Vector2(56, 54)
		style_btn(step, styles["step"], styles["step_hover"], styles["step_hover"])
		step.add_theme_font_override("font", BODY_FONT)
		step.add_theme_font_size_override("font_size", 30)
		step.add_theme_color_override("font_color", COLOR_SLATE_DARK)
		step.add_theme_color_override("font_hover_color", Color.WHITE)
		step.add_theme_color_override("font_pressed_color", Color.WHITE)
		step.pressed.connect(
			func() -> void:
				AudioManager.play_ui_click()
				GameState.set_tilt_sensitivity(GameState.tilt_sensitivity + delta)
		)
		row.add_child(step)
		if delta < 0:
			row.add_child(bar)
	var calibrate: Button
	if on_calibrate.is_valid():
		calibrate = Button.new()
		calibrate.text = "校准水平"
		calibrate.custom_minimum_size.x = 112
		style_btn(calibrate, styles["calib"], styles["calib_hover"], styles["calib_done"])
		calibrate.add_theme_font_override("font", BODY_FONT)
		calibrate.add_theme_font_size_override("font_size", 22)
		calibrate.add_theme_color_override("font_color", Color.WHITE)
		calibrate.pressed.connect(on_calibrate)
		row.add_child(calibrate)
	return {"slot": slot, "card": card, "bar": bar, "value": value, "calibrate": calibrate}


static func build_footer_row(
	parent: VBoxContainer,
	label_text: String,
	tag_text: String,
	height: float,
	styles: Dictionary,
	on_press: Callable,
	wire_hover: Callable
) -> Button:
	var slot := make_slot(height)
	parent.add_child(slot)

	var btn := Button.new()
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	style_btn(
		btn,
		styles["footer"] as StyleBox,
		styles["footer_hover"] as StyleBox,
		styles["footer_pressed"] as StyleBox
	)
	btn.pressed.connect(on_press)
	wire_hover.call(btn, null)
	slot.add_child(btn)

	var m := make_margin(20, 18, 0, 0)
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

	var lbl := make_label(label_text, TITLE_FONT, 28, Color.WHITE)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(lbl)

	var tag := PanelContainer.new()
	tag.custom_minimum_size = Vector2(78.0, 36.0)
	tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tag.visible = tag_text != "ESC" or not GameState.is_mobile_platform()
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.add_theme_stylebox_override("panel", make_flat(Color(1.0, 1.0, 1.0, 0.12)))
	row.add_child(tag)

	var tag_lbl := make_label(tag_text, BODY_FONT, 18, Color(0.86, 0.90, 0.96, 0.92))
	tag_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	tag.add_child(tag_lbl)
	return btn


static func build_close_button(
	parent: Control,
	btn_name: String,
	tooltip: String,
	styles: Dictionary,
	on_press: Callable,
	tween_factory: Callable
) -> Control:
	var anchor := Control.new()
	anchor.name = "CloseAnchor"
	anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(anchor)

	var btn := Button.new()
	btn.name = btn_name
	btn.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	btn.offset_left = -120.0
	btn.offset_top = 34.0
	btn.offset_right = -56.0
	btn.offset_bottom = 98.0
	btn.tooltip_text = tooltip
	style_btn(
		btn,
		styles["card"] as StyleBox,
		styles["card_hover"] as StyleBox,
		styles["card_pressed"] as StyleBox
	)
	btn.pressed.connect(on_press)
	anchor.add_child(btn)

	var icon := Control.new()
	icon.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	icon.offset_left = -16.0
	icon.offset_top = -16.0
	icon.offset_right = 16.0
	icon.offset_bottom = 16.0
	icon.pivot_offset = Vector2(16.0, 16.0)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(
		func() -> void:
			var pad := 4.0
			var sz := icon.size
			icon.draw_line(
				Vector2(pad, pad), Vector2(sz.x - pad, sz.y - pad), COLOR_INK_ICON, 3.0, true
			)
			icon.draw_line(
				Vector2(sz.x - pad, pad), Vector2(pad, sz.y - pad), COLOR_INK_ICON, 3.0, true
			)
	)
	btn.add_child(icon)

	btn.mouse_entered.connect(
		func() -> void:
			var tw: Tween = tween_factory.call()
			(
				tw
				. tween_property(icon, "rotation_degrees", 90.0, 0.22)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_OUT)
			)
	)
	btn.mouse_exited.connect(
		func() -> void:
			var tw: Tween = tween_factory.call()
			(
				tw
				. tween_property(icon, "rotation_degrees", 0.0, 0.22)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_OUT)
			)
	)
	return anchor


static func build_shortcuts_strip(parent: Control) -> Dictionary:
	var anchor := Control.new()
	anchor.name = "ShortcutsAnchor"
	anchor.visible = not GameState.is_mobile_platform()
	anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(anchor)

	var card := PanelContainer.new()
	card.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	card.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	card.grow_vertical = Control.GROW_DIRECTION_BEGIN
	card.offset_left = -72.0
	card.offset_right = -72.0
	card.offset_top = -44.0
	card.offset_bottom = -44.0
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := make_flat(Color(0.055, 0.070, 0.095, 0.80), 3, 0, COLOR_CYAN)
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	card.add_theme_stylebox_override("panel", sb)
	anchor.add_child(card)

	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 14)
	card.add_child(row)
	return {"anchor": anchor, "card": card, "row": row}


static func rebuild_shortcuts(row: HBoxContainer, items: Array[Dictionary]) -> void:
	for child in row.get_children():
		child.queue_free()
	for entry in items:
		var item := HBoxContainer.new()
		item.mouse_filter = Control.MOUSE_FILTER_IGNORE
		item.add_theme_constant_override("separation", 6)
		row.add_child(item)

		var cap := PanelContainer.new()
		cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var cap_sb := make_flat(Color(1.0, 1.0, 1.0, 0.14))
		cap_sb.content_margin_left = 6.0
		cap_sb.content_margin_right = 6.0
		cap_sb.content_margin_top = 2.0
		cap_sb.content_margin_bottom = 2.0
		cap.add_theme_stylebox_override("panel", cap_sb)
		item.add_child(cap)

		cap.add_child(make_label(str(entry.get("key", "")), BODY_FONT, 11, Color.WHITE))
		item.add_child(
			make_label(str(entry.get("label", "")), BODY_FONT, 11, Color(0.78, 0.83, 0.90, 0.92))
		)


static func apply_badge(
	entry: Dictionary, text_val: String, active: bool, accent_col: Color
) -> void:
	var panel := entry["panel"] as PanelContainer
	var label := entry["label"] as Label
	label.text = text_val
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


static func get_tod_accent_color(mode: String) -> Color:
	match mode:
		"day":
			return Color(0.306, 0.659, 0.941, 1.0)
		"sunset":
			return Color(0.961, 0.545, 0.231, 1.0)
		"night":
			return Color(0.486, 0.424, 0.965, 1.0)
		_:
			return COLOR_CYAN


static func get_graphics_quality_accent_color(quality: String) -> Color:
	match quality:
		"low":
			return Color(0.32, 0.84, 0.56, 1.0)
		"high":
			return Color(0.96, 0.62, 0.22, 1.0)
		_:
			return COLOR_CYAN


static func get_target_fps_accent_color(fps: int) -> Color:
	match fps:
		30:
			return Color(0.32, 0.84, 0.56, 1.0)
		90:
			return Color(0.306, 0.659, 0.941, 1.0)
		120:
			return Color(0.96, 0.62, 0.22, 1.0)
		0:
			return Color(0.96, 0.36, 0.32, 1.0)
		_:
			return COLOR_CYAN
