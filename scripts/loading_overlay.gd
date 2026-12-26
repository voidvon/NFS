extends CanvasLayer

## Lightweight CanvasLayer progressive loading overlay.
## Displays immediately before heavy scene transitions or map/model builds,
## keeping the viewport responsive and showing real threaded progress.

const THEME_RES: Theme = preload("res://resources/showcase_theme.tres")

signal fade_finished

var _root: Control
var _title_label: Label
var _status_label: Label
var _percent_label: Label
var _tip_label: Label
var _progress_bar: ProgressBar
var _pulse_bar: ColorRect

var _is_showing: bool = false
var _target_progress: float = 0.0
var _displayed_progress: float = 0.0
var _pulse_time: float = 0.0
var _fade_tween: Tween = null


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_root.visible = false
	_root.modulate.a = 0.0


func _process(delta: float) -> void:
	if not _is_showing and not _root.visible:
		return
	var lerp_rate := 1.0 - exp(-10.0 * delta)
	_displayed_progress = lerpf(_displayed_progress, _target_progress, lerp_rate)
	if absf(_target_progress - _displayed_progress) < 0.002:
		_displayed_progress = _target_progress
	_progress_bar.value = clampf(_displayed_progress * 100.0, 0.0, 100.0)
	_percent_label.text = "%d%%" % int(round(_progress_bar.value))

	# Subtle sweeping highlight so the user sees activity even during single-step scene work.
	_pulse_time += delta
	var bar_w := _progress_bar.size.x
	if bar_w > 20.0:
		var seg_w := maxf(bar_w * 0.16, 48.0)
		var travel := bar_w + seg_w
		var px := fmod(_pulse_time * 360.0, travel) - seg_w
		_pulse_bar.position = Vector2(px, 0.0)
		_pulse_bar.size = Vector2(seg_w, _progress_bar.size.y)


func show_loading(
	title: String,
	status: String = "准备加载资源…",
	initial_progress: float = 0.0,
	tip: String = "提示：漂移充氮气 · 按 C 切换视角 · 按 H/R 复位赛道"
) -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	_is_showing = true
	_title_label.text = title
	_status_label.text = status
	_tip_label.text = tip
	_tip_label.visible = not tip.is_empty()
	_target_progress = clampf(initial_progress, 0.0, 1.0)
	_displayed_progress = _target_progress
	_progress_bar.value = _displayed_progress * 100.0
	_percent_label.text = "%d%%" % int(round(_progress_bar.value))
	_root.modulate.a = 1.0
	_root.visible = true
	_root.mouse_filter = Control.MOUSE_FILTER_STOP


func set_progress(progress: float, status: String = "") -> void:
	_target_progress = clampf(progress, 0.0, 1.0)
	if not status.is_empty():
		_status_label.text = status


func set_progress_immediate(progress: float, status: String = "") -> void:
	_target_progress = clampf(progress, 0.0, 1.0)
	_displayed_progress = _target_progress
	_progress_bar.value = _displayed_progress * 100.0
	_percent_label.text = "%d%%" % int(round(_progress_bar.value))
	if not status.is_empty():
		_status_label.text = status


func finish_and_hide(hold_sec: float = 0.10) -> void:
	if not _is_showing:
		return
	set_progress_immediate(1.0, "加载完成")
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	if hold_sec > 0.0:
		_fade_tween.tween_interval(hold_sec)
	_fade_tween.tween_property(_root, "modulate:a", 0.0, 0.24).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_fade_tween.tween_callback(_finalize_hide)


func hide_immediately() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	_finalize_hide()


func is_showing() -> bool:
	return _is_showing


func get_progress() -> float:
	return _target_progress


func get_status_text() -> String:
	return _status_label.text if _status_label != null else ""


func _finalize_hide() -> void:
	_is_showing = false
	_root.visible = false
	_root.modulate.a = 0.0
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_tween = null
	fade_finished.emit()


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "LoadingRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = THEME_RES
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# Fullscreen coastal-night gradient backdrop (opaque so previous scene never ghosts).
	var bg := ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.032, 0.044, 0.072, 1.0)
	_root.add_child(bg)

	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	grad.colors = PackedColorArray([
		Color(0.08, 0.19, 0.34, 0.42),
		Color(0.04, 0.09, 0.18, 0.16),
		Color(0.032, 0.044, 0.072, 0.0),
	])
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill = GradientTexture2D.FILL_LINEAR
	grad_tex.fill_from = Vector2(0.5, 0.0)
	grad_tex.fill_to = Vector2(0.5, 1.0)
	grad_tex.width = 64
	grad_tex.height = 128
	var top_glow := TextureRect.new()
	top_glow.set_anchors_preset(Control.PRESET_FULL_RECT)
	top_glow.texture = grad_tex
	top_glow.stretch_mode = TextureRect.STRETCH_SCALE
	top_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(top_glow)

	var stripe_orange := ColorRect.new()
	stripe_orange.set_anchors_preset(Control.PRESET_TOP_WIDE)
	stripe_orange.offset_bottom = 4.0
	stripe_orange.color = Color(0.96, 0.45, 0.14, 0.95)
	_root.add_child(stripe_orange)

	# Decorative bottom racing stripe
	var stripe_cyan := ColorRect.new()
	stripe_cyan.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	stripe_cyan.offset_top = -3.0
	stripe_cyan.color = Color(0.24, 0.78, 1.0, 0.72)
	_root.add_child(stripe_cyan)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 56)
	margin.add_theme_constant_override("margin_right", 56)
	margin.add_theme_constant_override("margin_top", 44)
	margin.add_theme_constant_override("margin_bottom", 44)
	_root.add_child(margin)

	var outer_vb := VBoxContainer.new()
	outer_vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_child(outer_vb)

	# Top-left brand header matching home.tscn
	var brand_row := HBoxContainer.new()
	brand_row.add_theme_constant_override("separation", 12)
	outer_vb.add_child(brand_row)

	var pill := PanelContainer.new()
	var pill_sb := StyleBoxFlat.new()
	pill_sb.bg_color = Color(0.96, 0.45, 0.14, 0.94)
	pill_sb.set_corner_radius_all(4)
	pill_sb.content_margin_left = 14.0
	pill_sb.content_margin_right = 18.0
	pill_sb.content_margin_top = 4.0
	pill_sb.content_margin_bottom = 4.0
	pill.add_theme_stylebox_override("panel", pill_sb)
	brand_row.add_child(pill)

	var logo_lbl := Label.new()
	logo_lbl.text = "鹭岛飞车"
	logo_lbl.add_theme_font_size_override("font_size", 18)
	logo_lbl.add_theme_color_override("font_color", Color.WHITE)
	pill.add_child(logo_lbl)

	var sub_lbl := Label.new()
	sub_lbl.text = "3D 街道竞速"
	sub_lbl.add_theme_font_size_override("font_size", 20)
	sub_lbl.add_theme_color_override("font_color", Color(0.84, 0.89, 0.96, 0.92))
	brand_row.add_child(sub_lbl)

	# Spacer pushes card toward center-bottom for clean framing
	var spacer_top := Control.new()
	spacer_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer_vb.add_child(spacer_top)

	# Centered loading card
	var center := CenterContainer.new()
	outer_vb.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(640, 0)
	var card_sb := StyleBoxFlat.new()
	card_sb.bg_color = Color(0.055, 0.075, 0.118, 0.92)
	card_sb.border_color = Color(0.30, 0.44, 0.64, 0.60)
	card_sb.set_border_width_all(1)
	card_sb.set_corner_radius_all(14)
	card_sb.content_margin_left = 30.0
	card_sb.content_margin_right = 30.0
	card_sb.content_margin_top = 24.0
	card_sb.content_margin_bottom = 24.0
	card.add_theme_stylebox_override("panel", card_sb)
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	card.add_child(vb)

	var title_row := HBoxContainer.new()
	vb.add_child(title_row)

	_title_label = Label.new()
	_title_label.text = "正在加载…"
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.add_theme_font_size_override("font_size", 24)
	_title_label.add_theme_color_override("font_color", Color(0.97, 0.98, 1.0, 1.0))
	title_row.add_child(_title_label)

	_percent_label = Label.new()
	_percent_label.text = "0%"
	_percent_label.add_theme_font_size_override("font_size", 22)
	_percent_label.add_theme_color_override("font_color", Color(0.96, 0.56, 0.24, 1.0))
	title_row.add_child(_percent_label)

	# Progress bar track with clipped animated pulse sheen
	_progress_bar = ProgressBar.new()
	_progress_bar.custom_minimum_size = Vector2(0, 12)
	_progress_bar.max_value = 100.0
	_progress_bar.value = 0.0
	_progress_bar.show_percentage = false
	_progress_bar.clip_contents = true
	var pbg := StyleBoxFlat.new()
	pbg.bg_color = Color(1.0, 1.0, 1.0, 0.11)
	pbg.set_corner_radius_all(6)
	var pfg := StyleBoxFlat.new()
	pfg.bg_color = Color(0.96, 0.48, 0.16, 1.0)
	pfg.set_corner_radius_all(6)
	_progress_bar.add_theme_stylebox_override("background", pbg)
	_progress_bar.add_theme_stylebox_override("fill", pfg)
	vb.add_child(_progress_bar)

	_pulse_bar = ColorRect.new()
	_pulse_bar.color = Color(1.0, 0.92, 0.78, 0.22)
	_pulse_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pulse_bar.size = Vector2(96.0, 12.0)
	_progress_bar.add_child(_pulse_bar)

	_status_label = Label.new()
	_status_label.text = "准备加载资源…"
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.add_theme_color_override("font_color", Color(0.70, 0.84, 0.96, 0.92))
	vb.add_child(_status_label)

	var spacer_bottom := Control.new()
	spacer_bottom.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer_vb.add_child(spacer_bottom)

	_tip_label = Label.new()
	_tip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_tip_label.add_theme_font_size_override("font_size", 12)
	_tip_label.add_theme_color_override("font_color", Color(0.62, 0.70, 0.82, 0.80))
	outer_vb.add_child(_tip_label)
