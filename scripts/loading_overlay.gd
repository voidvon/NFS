extends CanvasLayer

## Lightweight CanvasLayer progressive loading overlay.
## Displays immediately before heavy scene transitions or map/model builds,
## keeping the viewport responsive and showing real threaded progress.

signal fade_finished

const TITLE_FONT: Font = preload("res://resources/lobby_title_font.tres")
const SUB_FONT: Font = preload("res://resources/hud_cjk_font.tres")
const BODY_FONT: Font = preload("res://resources/racing_font.tres")

const COLOR_BG := Color(0.032, 0.040, 0.058, 1.0)
const COLOR_CARD_BG := Color(1.0, 1.0, 1.0, 0.985)
const COLOR_INK_DARK := Color(0.067, 0.075, 0.094, 1.0)
const COLOR_INK_SUB := Color(0.35, 0.39, 0.46, 1.0)
const COLOR_SLATE_DARK := Color(0.110, 0.133, 0.173, 1.0)
const COLOR_CYAN := Color(0.376, 0.875, 0.839, 1.0)
const COLOR_CYAN_MID := Color(0.255, 0.510, 0.560, 1.0)
const COLOR_CYAN_DARK := Color(0.184, 0.243, 0.298, 1.0)
const COLOR_BAR_TRACK := Color(0.886, 0.882, 0.894, 1.0)

var _root: Control
var _title_label: Label
var _status_label: Label
var _percent_label: Label
var _tip_card: PanelContainer
var _tip_label: Label
var _progress_bar: Control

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
	_percent_label.text = "%d%%" % int(roundf(clampf(_displayed_progress, 0.0, 1.0) * 100.0))
	_pulse_time += delta
	if _progress_bar != null:
		_progress_bar.queue_redraw()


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
	_tip_card.visible = not tip.is_empty()
	_target_progress = clampf(initial_progress, 0.0, 1.0)
	_displayed_progress = _target_progress
	_percent_label.text = "%d%%" % int(roundf(_displayed_progress * 100.0))
	if _progress_bar != null:
		_progress_bar.queue_redraw()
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
	_percent_label.text = "%d%%" % int(roundf(_displayed_progress * 100.0))
	if _progress_bar != null:
		_progress_bar.queue_redraw()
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
	(
		_fade_tween
		. tween_property(_root, "modulate:a", 0.0, 0.24)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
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


func _make_label(txt: String, font_res: Font, sz: int, col: Color) -> Label:
	var lbl := Label.new()
	lbl.text = txt
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_override("font", font_res)
	lbl.add_theme_font_size_override("font_size", sz)
	lbl.add_theme_color_override("font_color", col)
	return lbl


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "LoadingRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	# Fullscreen deep obsidian canvas (opaque so previous scene never ghosts)
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = COLOR_BG
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(bg)

	# Subtle atmospheric horizontal gradient glow
	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	grad.colors = PackedColorArray(
		[
			Color(0.075, 0.135, 0.185, 0.36),
			Color(0.042, 0.068, 0.105, 0.14),
			Color(0.032, 0.040, 0.058, 0.0),
		]
	)
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill = GradientTexture2D.FILL_LINEAR
	grad_tex.fill_from = Vector2(0.0, 0.0)
	grad_tex.fill_to = Vector2(1.0, 1.0)
	grad_tex.width = 128
	grad_tex.height = 128
	var glow := TextureRect.new()
	glow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	glow.texture = grad_tex
	glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	glow.stretch_mode = TextureRect.STRETCH_SCALE
	glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(glow)

	# Razor-sharp top cyan racing rule
	var top_rule := ColorRect.new()
	top_rule.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top_rule.offset_bottom = 3.0
	top_rule.color = COLOR_CYAN
	top_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(top_rule)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 71)
	margin.add_theme_constant_override("margin_right", 71)
	margin.add_theme_constant_override("margin_top", 48)
	margin.add_theme_constant_override("margin_bottom", 44)
	_root.add_child(margin)

	var outer_vb := VBoxContainer.new()
	outer_vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outer_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(outer_vb)

	# Top-left brand header matching home.tscn
	var brand_vb := VBoxContainer.new()
	brand_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	brand_vb.add_theme_constant_override("separation", 5)
	outer_vb.add_child(brand_vb)

	var brand_rule := ColorRect.new()
	brand_rule.custom_minimum_size = Vector2(36.0, 3.0)
	brand_rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	brand_rule.color = COLOR_CYAN
	brand_rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	brand_vb.add_child(brand_rule)

	var logo_lbl := _make_label("鹭岛飞车", TITLE_FONT, 46, Color.WHITE)
	logo_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.44))
	logo_lbl.add_theme_constant_override("shadow_offset_y", 3)
	brand_vb.add_child(logo_lbl)
	brand_vb.add_child(
		_make_label("3D 街道竞速 · LUDAO RACING", SUB_FONT, 13, Color(0.84, 0.88, 0.94, 0.85))
	)

	var sp_top := Control.new()
	sp_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sp_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer_vb.add_child(sp_top)

	# Pure-white 0px sharp centered loading card
	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer_vb.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(660.0, 0.0)
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var card_sb := _make_flat(COLOR_CARD_BG, 4, 0, COLOR_CYAN)
	card_sb.content_margin_left = 28.0
	card_sb.content_margin_right = 28.0
	card_sb.content_margin_top = 24.0
	card_sb.content_margin_bottom = 24.0
	card.add_theme_stylebox_override("panel", card_sb)
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 14)
	card.add_child(vb)

	var head_row := HBoxContainer.new()
	head_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head_row.add_theme_constant_override("separation", 12)
	vb.add_child(head_row)

	var left_head := VBoxContainer.new()
	left_head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_head.add_theme_constant_override("separation", 6)
	head_row.add_child(left_head)

	var tag_panel := PanelContainer.new()
	tag_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	tag_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tag_sb := _make_flat(COLOR_SLATE_DARK, 3, 0, COLOR_CYAN)
	tag_sb.content_margin_left = 8.0
	tag_sb.content_margin_right = 8.0
	tag_sb.content_margin_top = 3.0
	tag_sb.content_margin_bottom = 3.0
	tag_panel.add_theme_stylebox_override("panel", tag_sb)
	left_head.add_child(tag_panel)
	tag_panel.add_child(_make_label("LOADING · 资源加载中", BODY_FONT, 10, Color.WHITE))

	_title_label = _make_label("正在加载…", TITLE_FONT, 30, COLOR_INK_DARK)
	left_head.add_child(_title_label)

	_percent_label = _make_label("0%", TITLE_FONT, 34, COLOR_SLATE_DARK)
	_percent_label.size_flags_vertical = Control.SIZE_SHRINK_END
	_percent_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head_row.add_child(_percent_label)

	# Sharp 0px custom-drawn cyan gradient progress bar with sweeping highlight
	_progress_bar = Control.new()
	_progress_bar.custom_minimum_size = Vector2(0.0, 10.0)
	_progress_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_bar.draw.connect(_draw_progress_bar)
	vb.add_child(_progress_bar)

	_status_label = _make_label("准备加载资源…", BODY_FONT, 13, COLOR_INK_SUB)
	vb.add_child(_status_label)

	var sp_bot := Control.new()
	sp_bot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sp_bot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer_vb.add_child(sp_bot)

	# Bottom sharp dark-slate tip strip matching shortcuts bar
	var tip_center := CenterContainer.new()
	tip_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer_vb.add_child(tip_center)

	_tip_card = PanelContainer.new()
	_tip_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tip_sb := _make_flat(Color(0.055, 0.070, 0.095, 0.88), 3, 0, COLOR_CYAN)
	tip_sb.content_margin_left = 16.0
	tip_sb.content_margin_right = 16.0
	tip_sb.content_margin_top = 9.0
	tip_sb.content_margin_bottom = 9.0
	_tip_card.add_theme_stylebox_override("panel", tip_sb)
	tip_center.add_child(_tip_card)

	_tip_label = _make_label("", BODY_FONT, 12, Color(0.82, 0.87, 0.94, 0.92))
	_tip_card.add_child(_tip_label)


func _draw_progress_bar() -> void:
	var sz := _progress_bar.size
	if sz.x < 4.0 or sz.y < 2.0:
		return
	_progress_bar.draw_rect(Rect2(Vector2.ZERO, sz), COLOR_BAR_TRACK, true)

	var frac := clampf(_displayed_progress, 0.0, 1.0)
	var fill_w := sz.x * frac
	if fill_w > 0.5:
		var segs := 32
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
			_progress_bar.draw_rect(
				Rect2(x0, 0.0, minf(t1 * fill_w + 0.6, fill_w) - x0, sz.y), c, true
			)

	# Sweeping sharp sheen pulse
	var seg_w := maxf(sz.x * 0.14, 52.0)
	var travel := sz.x + seg_w
	var px := fmod(_pulse_time * 360.0, travel) - seg_w
	var clip_x0 := maxf(px, 0.0)
	var clip_x1 := minf(px + seg_w, sz.x)
	if clip_x1 > clip_x0:
		_progress_bar.draw_rect(
			Rect2(clip_x0, 0.0, clip_x1 - clip_x0, sz.y), Color(1.0, 1.0, 1.0, 0.24), true
		)
