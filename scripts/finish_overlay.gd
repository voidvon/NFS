class_name FinishOverlay
extends CanvasLayer

signal retry_requested
signal stages_requested
signal home_requested

const ICON_RACE_FLAG: Texture2D = preload("res://assets/ui/home/icon_race_flag.svg")
const COLOR_CORAL := Color(0.961, 0.435, 0.255, 1.0)
const INPUT_GUARD_SEC: float = 0.48
const LETTERBOX_H: float = 30.0

var _styles: Dictionary = {}
var _root: Control
var _backdrop: TextureRect
var _shortcuts_anchor: Control
var _shortcuts_card: PanelContainer
var _shortcuts_row: HBoxContainer

var _banner_root: Control
var _banner_top_bar: ColorRect
var _banner_bot_bar: ColorRect
var _banner_card_anchor: CenterContainer
var _banner_card: PanelContainer
var _banner_eyebrow: Label
var _banner_title: Label
var _banner_sub: Label

var _header_card: Control
var _header_accent: ColorRect
var _header_title: Label
var _header_sub: Label

var _result_card: PanelContainer
var _badge_panel: PanelContainer
var _badge_label: Label
var _dist_label: Label
var _rank_main_label: Label
var _rank_total_label: Label
var _time_title_label: Label
var _time_val_label: Label
var _car_val_label: Label

var _slide_nodes: Array[Control] = []
var _action_buttons: Array[Button] = []
var _bound_hud_nodes: Array[CanvasItem] = []

var _is_open: bool = false
var _is_animating: bool = false
var _input_guard_timer: float = 0.0
var _anim_tween: Tween = null
var _hud_tween: Tween = null
var _banner_tween: Tween = null


func _ready() -> void:
	layer = 55
	process_mode = Node.PROCESS_MODE_ALWAYS
	_styles = SlideMenuKit.create_style_bundle()
	_build_ui()
	(
		SlideMenuKit
		. rebuild_shortcuts(
			_shortcuts_row,
			[
				{"key": "Enter", "label": "再赛一局"},
				{"key": "S", "label": "选择关卡"},
				{"key": "ESC", "label": "返回大厅"},
			]
		)
	)
	_root.visible = false
	if _banner_root != null:
		_banner_root.visible = false


func _process(delta: float) -> void:
	if _input_guard_timer > 0.0:
		_input_guard_timer = maxf(0.0, _input_guard_timer - delta)
		if _input_guard_timer <= 0.0:
			_set_action_buttons_interactive(true)


func _unhandled_input(event: InputEvent) -> void:
	if not _is_open:
		return
	var guarded := _input_guard_timer > 0.0 or _is_animating
	if event.is_action_pressed("game_pause"):
		if not guarded:
			_on_home()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			if not guarded:
				_on_retry()
			get_viewport().set_input_as_handled()
		elif k.keycode == KEY_S:
			if not guarded:
				_on_stages()
			get_viewport().set_input_as_handled()


func bind_hud_nodes(nodes: Array[CanvasItem]) -> void:
	_bound_hud_nodes.clear()
	for n in nodes:
		if n != null:
			_bound_hud_nodes.append(n)


func is_open() -> bool:
	return _is_open


func is_input_guarded() -> bool:
	return _input_guard_timer > 0.0


func begin_finish_sequence(info: Dictionary) -> void:
	var timed_out := bool(info.get("timed_out", false))
	var passed := bool(info.get("passed", false))
	var rank := int(info.get("rank", 1))
	var total := maxi(int(info.get("total_racers", 6)), 1)
	var elapsed_str := str(info.get("elapsed_str", "00:00.0"))
	var stage_title := str(info.get("stage_title", "01 · 鹭岛赛事"))
	var accent := SlideMenuKit.COLOR_CYAN if passed else COLOR_CORAL

	var banner_sb := SlideMenuKit.make_flat(Color(0.032, 0.044, 0.068, 0.84), 4, 0, accent)
	banner_sb.content_margin_left = 22.0
	banner_sb.content_margin_right = 24.0
	banner_sb.content_margin_top = 12.0
	banner_sb.content_margin_bottom = 12.0
	_banner_card.add_theme_stylebox_override("panel", banner_sb)

	_banner_eyebrow.add_theme_color_override("font_color", accent)
	if timed_out:
		_banner_eyebrow.text = "TIME EXPIRED"
		_banner_title.text = "时间耗尽"
		_banner_sub.text = "未在限时内完赛  ·  %s" % stage_title
	else:
		_banner_eyebrow.text = "GOAL ACHIEVED" if passed else "RACE FINISHED"
		_banner_title.text = "冲线完成"
		_banner_sub.text = "第 %d 名 / %d  ·  用时 %s" % [rank, total, elapsed_str]

	_fade_bound_hud(false)
	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()

	_banner_root.visible = true
	_banner_root.modulate.a = 1.0
	_banner_top_bar.offset_bottom = 0.0
	_banner_bot_bar.offset_top = 0.0
	_banner_card_anchor.position.y = 30.0
	_banner_card.modulate.a = 0.0

	_banner_tween = _new_tween().set_parallel(true)
	_t(_banner_tween, _banner_top_bar, "offset_bottom", LETTERBOX_H, 0.34, 0.0, Tween.EASE_OUT, Tween.TRANS_EXPO)
	_t(_banner_tween, _banner_bot_bar, "offset_top", -LETTERBOX_H, 0.34, 0.0, Tween.EASE_OUT, Tween.TRANS_EXPO)
	_t(_banner_tween, _banner_card_anchor, "position:y", 48.0, 0.38, 0.05, Tween.EASE_OUT, Tween.TRANS_EXPO)
	_t(_banner_tween, _banner_card, "modulate:a", 1.0, 0.24, 0.05)


func _fade_out_finish_banner() -> void:
	if _banner_root == null or not _banner_root.visible:
		return
	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()
	_banner_tween = _new_tween().set_parallel(true)
	_t(_banner_tween, _banner_card_anchor, "position:y", 28.0, 0.20, 0.0, Tween.EASE_IN, Tween.TRANS_QUAD)
	_t(_banner_tween, _banner_card, "modulate:a", 0.0, 0.18, 0.0, Tween.EASE_IN)
	_t(_banner_tween, _banner_top_bar, "offset_bottom", 0.0, 0.24, 0.0, Tween.EASE_IN_OUT)
	_t(_banner_tween, _banner_bot_bar, "offset_top", 0.0, 0.24, 0.0, Tween.EASE_IN_OUT)
	_banner_tween.chain().tween_callback(func() -> void: _banner_root.visible = false)


func _set_action_buttons_interactive(interactive: bool) -> void:
	var mode := Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	for btn in _action_buttons:
		if is_instance_valid(btn):
			btn.mouse_filter = mode


func show_result(info: Dictionary) -> void:
	var timed_out := bool(info.get("timed_out", false))
	var passed := bool(info.get("passed", false))
	var rank := int(info.get("rank", 1))
	var total := maxi(int(info.get("total_racers", 6)), 1)
	var target_rank := int(info.get("target_rank", 3))
	var elapsed_str := str(info.get("elapsed_str", "00:00.0"))
	var stage_title := str(info.get("stage_title", "01 · 鹭岛赛事"))
	var dist_km := float(info.get("distance_km", 0.0))
	var car_name := str(info.get("car_name", "AMG GT"))
	var first_clear := bool(info.get("first_clear", false))
	var is_new_best_time := bool(info.get("is_new_best_time", false))
	var best_time_sec := float(info.get("best_time_sec", 0.0))

	var accent := SlideMenuKit.COLOR_CYAN if passed else COLOR_CORAL
	_header_accent.color = accent

	if timed_out:
		_header_title.text = "时间耗尽"
		_header_sub.text = "TIME EXPIRED · %s" % stage_title
		_rank_main_label.text = "倒计时结束"
		_rank_main_label.add_theme_font_size_override("font_size", 32)
		_rank_total_label.visible = false
		_apply_outcome_badge("未在限时内完赛", accent)
	else:
		_header_title.text = "目标达成" if passed else "比赛结束"
		_header_sub.text = "RACE FINISHED · %s" % stage_title
		_rank_main_label.text = "第 %d 名" % rank
		_rank_main_label.add_theme_font_size_override("font_size", 46)
		_rank_total_label.text = "/ %d" % total
		_rank_total_label.visible = true
		var badge_txt := "目标达成"
		if first_clear:
			badge_txt = "首次通关 · 进度已保存"
		elif passed and is_new_best_time:
			badge_txt = "目标达成 · 新纪录"
		elif not passed:
			badge_txt = "未达前 %d 名" % target_rank
		_apply_outcome_badge(badge_txt, accent)

	var card_sb := SlideMenuKit.make_flat(SlideMenuKit.COLOR_CARD_BG, 4, 0, accent)
	card_sb.content_margin_left = 20.0
	card_sb.content_margin_right = 20.0
	card_sb.content_margin_top = 14.0
	card_sb.content_margin_bottom = 14.0
	_result_card.add_theme_stylebox_override("panel", card_sb)

	_dist_label.text = "%.2f KM" % dist_km
	if _time_title_label != null:
		if not timed_out and is_new_best_time:
			_time_title_label.text = "总用时 / NEW BEST"
			_time_title_label.add_theme_color_override("font_color", SlideMenuKit.COLOR_CYAN_MID)
		elif best_time_sec > 0.0:
			_time_title_label.text = "总用时 / 最佳 %s" % GameState.format_race_time(best_time_sec)
			_time_title_label.add_theme_color_override("font_color", SlideMenuKit.COLOR_INK_SUB)
		else:
			_time_title_label.text = "总用时 / TIME"
			_time_title_label.add_theme_color_override("font_color", SlideMenuKit.COLOR_INK_SUB)
	_time_val_label.text = elapsed_str
	_car_val_label.text = car_name
	_sync_shortcuts_dock()

	_is_open = true
	_is_animating = true
	_input_guard_timer = INPUT_GUARD_SEC
	_set_action_buttons_interactive(false)
	_root.visible = true
	_fade_out_finish_banner()
	_fade_bound_hud(false)

	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()

	_backdrop.modulate.a = 0.0
	for n in _slide_nodes:
		n.position.x = SlideMenuKit.SLIDE_OFF_X
		n.modulate.a = 0.0
	_shortcuts_anchor.position.y = 18.0
	_shortcuts_anchor.modulate.a = 0.0

	_anim_tween = _new_tween().set_parallel(true)
	_t(_anim_tween, _backdrop, "modulate:a", 1.0, 0.32)
	for i in range(_slide_nodes.size()):
		var d := float(i) * 0.044
		_t(
			_anim_tween,
			_slide_nodes[i],
			"position:x",
			0.0,
			0.38,
			d,
			Tween.EASE_OUT,
			Tween.TRANS_EXPO
		)
		_t(_anim_tween, _slide_nodes[i], "modulate:a", 1.0, 0.22, d)
	_t(_anim_tween, _shortcuts_anchor, "position:y", 0.0, 0.28, 0.14)
	_t(_anim_tween, _shortcuts_anchor, "modulate:a", 1.0, 0.24, 0.14)
	_anim_tween.chain().tween_callback(func() -> void: _is_animating = false)


func close_instant() -> void:
	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	if _hud_tween != null and _hud_tween.is_valid():
		_hud_tween.kill()
	if _banner_tween != null and _banner_tween.is_valid():
		_banner_tween.kill()
	_is_open = false
	_is_animating = false
	_input_guard_timer = 0.0
	_set_action_buttons_interactive(true)
	_root.visible = false
	if _banner_root != null:
		_banner_root.visible = false
	for n in _bound_hud_nodes:
		if is_instance_valid(n):
			n.modulate.a = 1.0


func _exit_to_scene(on_ready: Callable) -> void:
	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	_is_animating = true
	_anim_tween = _new_tween().set_parallel(true)
	var count := _slide_nodes.size()
	for i in range(count):
		var d := float(count - 1 - i) * 0.010
		_t(_anim_tween, _slide_nodes[i], "position:x", SlideMenuKit.SLIDE_OFF_X, 0.16, d, Tween.EASE_IN, Tween.TRANS_QUAD)
		_t(_anim_tween, _slide_nodes[i], "modulate:a", 0.0, 0.12, d, Tween.EASE_IN, Tween.TRANS_QUAD)
	_t(_anim_tween, _shortcuts_anchor, "position:y", 18.0, 0.14, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _shortcuts_anchor, "modulate:a", 0.0, 0.12, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _backdrop, "modulate:a", 0.0, 0.16, 0.0, Tween.EASE_IN_OUT)
	_anim_tween.chain().tween_callback(
		func() -> void:
			_root.visible = false
			_is_animating = false
			if on_ready.is_valid():
				on_ready.call()
	)


func _on_retry() -> void:
	if not _is_open or _input_guard_timer > 0.0 or LoadingOverlay.is_showing() or GameState.is_transition_in_progress():
		return
	_is_open = false
	AudioManager.play_ui_click()
	retry_requested.emit()


func _on_stages() -> void:
	if not _is_open or _input_guard_timer > 0.0 or LoadingOverlay.is_showing() or GameState.is_transition_in_progress():
		return
	_is_open = false
	AudioManager.play_ui_click()
	_exit_to_scene(func() -> void: stages_requested.emit())


func _on_home() -> void:
	if not _is_open or _input_guard_timer > 0.0 or LoadingOverlay.is_showing() or GameState.is_transition_in_progress():
		return
	_is_open = false
	AudioManager.play_ui_back()
	_exit_to_scene(func() -> void: home_requested.emit())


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
	if _bound_hud_nodes.is_empty():
		return
	if _hud_tween != null and _hud_tween.is_valid():
		_hud_tween.kill()
	_hud_tween = _new_tween().set_parallel(true)
	var a := 1.0 if show_hud else 0.0
	for n in _bound_hud_nodes:
		if is_instance_valid(n):
			_t(_hud_tween, n, "modulate:a", a, 0.18)


func _apply_outcome_badge(txt: String, accent: Color) -> void:
	_badge_label.text = txt
	var sb := SlideMenuKit.make_flat(SlideMenuKit.COLOR_SLATE_DARK, 3, 0, accent)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	_badge_panel.add_theme_stylebox_override("panel", sb)


func _sync_shortcuts_dock() -> void:
	if _shortcuts_card == null:
		return
	if GameState.show_fps_overlay:
		_shortcuts_card.offset_left = -220.0
		_shortcuts_card.offset_right = -220.0
		_shortcuts_card.offset_top = -21.0
		_shortcuts_card.offset_bottom = -21.0
	else:
		_shortcuts_card.offset_left = -72.0
		_shortcuts_card.offset_right = -72.0
		_shortcuts_card.offset_top = -44.0
		_shortcuts_card.offset_bottom = -44.0


func _build_ui() -> void:
	_build_finish_banner_ui()

	_root = Control.new()
	_root.name = "FinishOverlayRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	_backdrop = SlideMenuKit.build_backdrop(_root, func() -> void: pass)
	_build_left_stack()
	var strip := SlideMenuKit.build_shortcuts_strip(_root)
	_shortcuts_anchor = strip["anchor"] as Control
	_shortcuts_card = strip["card"] as PanelContainer
	_shortcuts_row = strip["row"] as HBoxContainer


func _build_finish_banner_ui() -> void:
	_banner_root = Control.new()
	_banner_root.name = "FinishCinematicBanner"
	_banner_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_banner_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_banner_root)

	_banner_top_bar = ColorRect.new()
	_banner_top_bar.anchor_left = 0.0
	_banner_top_bar.anchor_right = 1.0
	_banner_top_bar.anchor_top = 0.0
	_banner_top_bar.anchor_bottom = 0.0
	_banner_top_bar.offset_top = 0.0
	_banner_top_bar.offset_bottom = 0.0
	_banner_top_bar.color = Color(0.016, 0.024, 0.040, 0.86)
	_banner_top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner_root.add_child(_banner_top_bar)

	_banner_bot_bar = ColorRect.new()
	_banner_bot_bar.anchor_left = 0.0
	_banner_bot_bar.anchor_right = 1.0
	_banner_bot_bar.anchor_top = 1.0
	_banner_bot_bar.anchor_bottom = 1.0
	_banner_bot_bar.offset_top = 0.0
	_banner_bot_bar.offset_bottom = 0.0
	_banner_bot_bar.color = Color(0.016, 0.024, 0.040, 0.86)
	_banner_bot_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner_root.add_child(_banner_bot_bar)

	_banner_card_anchor = CenterContainer.new()
	_banner_card_anchor.name = "FinishCalloutAnchor"
	_banner_card_anchor.anchor_left = 0.0
	_banner_card_anchor.anchor_right = 1.0
	_banner_card_anchor.anchor_top = 0.0
	_banner_card_anchor.anchor_bottom = 0.0
	_banner_card_anchor.offset_top = 48.0
	_banner_card_anchor.offset_bottom = 176.0
	_banner_card_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner_root.add_child(_banner_card_anchor)

	_banner_card = PanelContainer.new()
	_banner_card.name = "FinishCalloutCard"
	_banner_card.custom_minimum_size = Vector2(360.0, 0.0)
	_banner_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner_card_anchor.add_child(_banner_card)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 3)
	_banner_card.add_child(vb)

	_banner_eyebrow = SlideMenuKit.make_label(
		"RACE FINISHED", SlideMenuKit.SUB_FONT, 12, SlideMenuKit.COLOR_CYAN
	)
	_banner_eyebrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_banner_eyebrow)

	_banner_title = SlideMenuKit.make_label("冲线完成", SlideMenuKit.TITLE_FONT, 34, Color.WHITE)
	_banner_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner_title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.48))
	_banner_title.add_theme_constant_override("shadow_offset_y", 2)
	vb.add_child(_banner_title)

	_banner_sub = SlideMenuKit.make_label(
		"第 1 名 / 6  ·  用时 00:00.0",
		SlideMenuKit.BODY_FONT,
		13,
		Color(0.86, 0.90, 0.96, 0.92)
	)
	_banner_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_banner_sub)


func _build_left_stack() -> void:
	var left_root := Control.new()
	left_root.name = "LeftFinishColumn"
	left_root.anchor_bottom = 1.0
	left_root.offset_left = 71.0
	left_root.offset_right = 71.0 + SlideMenuKit.PANEL_WIDTH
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

	_build_header_slot(vbox)
	vbox.add_child(SlideMenuKit.make_spacer(20.0))
	_build_result_card(vbox)
	vbox.add_child(SlideMenuKit.make_spacer(14.0))

	var actions := VBoxContainer.new()
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.add_theme_constant_override("separation", 11)
	vbox.add_child(actions)

	var retry_btn := _add_action_row(
		actions, "再赛一局", "RETRY RACE · 重新挑战本场赛事", _make_restart_icon(), true, _on_retry
	)
	var stages_btn := _add_action_row(
		actions,
		"选择关卡",
		"STAGE SELECT · 切换鹭岛巡回赛关卡",
		_make_tex_icon(ICON_RACE_FLAG, Color.WHITE),
		false,
		_on_stages
	)

	vbox.add_child(SlideMenuKit.make_spacer(16.0))
	var home_btn := SlideMenuKit.build_footer_row(
		vbox, "返回大厅", "HOME", 52.0, _styles, _on_home, _wire_row_hover
	)
	_slide_nodes = [_header_card, _result_card, retry_btn, stages_btn, home_btn]
	_action_buttons = [retry_btn, stages_btn, home_btn]


func _build_header_slot(parent: VBoxContainer) -> void:
	var slot := SlideMenuKit.make_slot(108.0)
	parent.add_child(slot)

	_header_card = Control.new()
	_header_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_header_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(_header_card)

	var vb := VBoxContainer.new()
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 6)
	_header_card.add_child(vb)

	_header_accent = ColorRect.new()
	_header_accent.custom_minimum_size = Vector2(36.0, 3.0)
	_header_accent.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_header_accent.color = SlideMenuKit.COLOR_CYAN
	_header_accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(_header_accent)

	_header_title = SlideMenuKit.make_label("比赛结束", SlideMenuKit.TITLE_FONT, 52, Color.WHITE)
	_header_title.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.44))
	_header_title.add_theme_constant_override("shadow_offset_y", 3)
	vb.add_child(_header_title)

	_header_sub = SlideMenuKit.make_label(
		"RACE FINISHED", SlideMenuKit.SUB_FONT, 13, Color(0.84, 0.88, 0.94, 0.88)
	)
	vb.add_child(_header_sub)


func _build_result_card(parent: VBoxContainer) -> void:
	var slot := SlideMenuKit.make_slot(186.0)
	parent.add_child(slot)

	_result_card = PanelContainer.new()
	_result_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_result_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(_result_card)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 8)
	_result_card.add_child(vb)

	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(top_row)

	_badge_panel = PanelContainer.new()
	_badge_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_row.add_child(_badge_panel)

	_badge_label = SlideMenuKit.make_label("目标达成", SlideMenuKit.BODY_FONT, 12, Color.WHITE)
	_badge_panel.add_child(_badge_label)

	_dist_label = SlideMenuKit.make_label(
		"0.00 KM", SlideMenuKit.BODY_FONT, 12, SlideMenuKit.COLOR_INK_SUB
	)
	_dist_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_dist_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_dist_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top_row.add_child(_dist_label)

	var rank_row := HBoxContainer.new()
	rank_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rank_row.add_theme_constant_override("separation", 8)
	vb.add_child(rank_row)

	_rank_main_label = SlideMenuKit.make_label(
		"第 1 名", SlideMenuKit.TITLE_FONT, 46, SlideMenuKit.COLOR_INK_DARK
	)
	rank_row.add_child(_rank_main_label)

	_rank_total_label = SlideMenuKit.make_label(
		"/ 6", SlideMenuKit.TITLE_FONT, 22, SlideMenuKit.COLOR_INK_SUB
	)
	_rank_total_label.size_flags_vertical = Control.SIZE_SHRINK_END
	rank_row.add_child(_rank_total_label)

	var div := ColorRect.new()
	div.custom_minimum_size = Vector2(0.0, 1.0)
	div.color = Color(0.886, 0.894, 0.914, 1.0)
	div.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(div)

	var meta_row := HBoxContainer.new()
	meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta_row.add_theme_constant_override("separation", 18)
	vb.add_child(meta_row)

	var time_vb := VBoxContainer.new()
	time_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	time_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	time_vb.add_theme_constant_override("separation", 2)
	meta_row.add_child(time_vb)
	_time_title_label = SlideMenuKit.make_label(
		"总用时 / TIME", SlideMenuKit.BODY_FONT, 10, SlideMenuKit.COLOR_INK_SUB
	)
	time_vb.add_child(_time_title_label)
	_time_val_label = SlideMenuKit.make_label(
		"00:00.0", SlideMenuKit.TITLE_FONT, 20, SlideMenuKit.COLOR_INK_DARK
	)
	time_vb.add_child(_time_val_label)

	var car_vb := VBoxContainer.new()
	car_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	car_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	car_vb.add_theme_constant_override("separation", 2)
	meta_row.add_child(car_vb)
	car_vb.add_child(
		SlideMenuKit.make_label(
			"座驾 / VEHICLE", SlideMenuKit.BODY_FONT, 10, SlideMenuKit.COLOR_INK_SUB
		)
	)
	_car_val_label = SlideMenuKit.make_label(
		"AMG GT", SlideMenuKit.BODY_FONT, 13, SlideMenuKit.COLOR_SLATE_DARK
	)
	_car_val_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	car_vb.add_child(_car_val_label)


func _add_action_row(
	parent: VBoxContainer,
	row_title: String,
	row_sub: String,
	icon_ctrl: Control,
	is_primary: bool,
	on_press: Callable
) -> Button:
	var slot := SlideMenuKit.make_slot(64.0)
	parent.add_child(slot)

	var btn := Button.new()
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sb_n := (_styles["card_primary"] if is_primary else _styles["card"]) as StyleBox
	SlideMenuKit.style_btn(
		btn, sb_n, _styles["card_hover"] as StyleBox, _styles["card_pressed"] as StyleBox
	)
	btn.pressed.connect(on_press)
	slot.add_child(btn)

	var m := SlideMenuKit.make_margin(22, 20, 9, 9)
	btn.add_child(m)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 12)
	m.add_child(row)

	var text_vb := VBoxContainer.new()
	text_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	text_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_vb.add_theme_constant_override("separation", 2)
	row.add_child(text_vb)
	text_vb.add_child(
		SlideMenuKit.make_label(row_title, SlideMenuKit.TITLE_FONT, 23, SlideMenuKit.COLOR_INK_DARK)
	)
	text_vb.add_child(
		SlideMenuKit.make_label(row_sub, SlideMenuKit.BODY_FONT, 11, SlideMenuKit.COLOR_INK_SUB)
	)

	var right_vb := VBoxContainer.new()
	right_vb.custom_minimum_size = Vector2(30.0, 0.0)
	right_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_vb.add_theme_constant_override("separation", 4)
	row.add_child(right_vb)
	icon_ctrl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	right_vb.add_child(icon_ctrl)

	var arrow_wrap := Control.new()
	arrow_wrap.custom_minimum_size = Vector2(24.0, 14.0)
	arrow_wrap.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	arrow_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_vb.add_child(arrow_wrap)

	var arrow := _make_right_arrow_icon()
	arrow.position = Vector2(3.0, 0.0)
	arrow.size = Vector2(18.0, 14.0)
	arrow_wrap.add_child(arrow)

	_wire_row_hover(btn, arrow)
	return btn


func _make_tex_icon(tex: Texture2D, tint: Color) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = tex
	tr.custom_minimum_size = Vector2(22.0, 22.0)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.modulate = tint
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


func _make_restart_icon() -> Control:
	var ctrl := Control.new()
	ctrl.custom_minimum_size = Vector2(22.0, 22.0)
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ctrl.draw.connect(
		func() -> void:
			var col := SlideMenuKit.COLOR_INK_ICON
			var c := Vector2(11.0, 11.2)
			var r := 6.8
			var a_end := PI * 1.78
			ctrl.draw_arc(c, r, PI * 0.16, a_end, 24, col, 2.0, true)
			var tip := c + Vector2(cos(a_end), sin(a_end)) * r
			var tan_v := Vector2(-sin(a_end), cos(a_end))
			ctrl.draw_line(tip, tip - tan_v.rotated(0.62) * 5.2, col, 2.0, true)
			ctrl.draw_line(tip, tip - tan_v.rotated(-0.62) * 5.2, col, 2.0, true)
	)
	return ctrl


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
			_t(tw, btn, "position:x", 6.0, 0.14)
			if arrow != null:
				_t(tw, arrow, "position:x", 7.0, 0.14)
	)
	btn.mouse_exited.connect(
		func() -> void:
			var tw := _new_tween().set_parallel(true)
			if _is_open and not _is_animating:
				_t(tw, btn, "position:x", 0.0, 0.14)
			if arrow != null:
				_t(tw, arrow, "position:x", 3.0, 0.14)
	)
