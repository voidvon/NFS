class_name PauseOverlay
extends CanvasLayer

signal opened
signal resumed
signal restart_requested

enum Page { MAIN, SETTINGS }

const ICON_MAP: Texture2D = preload("res://assets/ui/home/icon_free_roam.svg")
const ICON_GARAGE: Texture2D = preload("res://assets/ui/home/icon_garage.svg")
const ICON_SETTINGS: Texture2D = preload("res://assets/ui/home/icon_settings.svg")

@export var restart_label: String = "重新开始"
@export var restart_subtitle: String = "RESTART · 重新出发"
@export var title_text: String = "游戏暂停"
@export var subtitle_text: String = "GAME PAUSED · 赛道驾驶已暂停"

# PauseOverlay owns pause and HUD state for both map entry paths.
var full_map := FullMapOverlay.new()
var _map_active := false

var _styles: Dictionary = {}
var _root: Control
var _backdrop: TextureRect
var _close_anchor: Control
var _shortcuts_anchor: Control
var _shortcuts_card: PanelContainer
var _shortcuts_row: HBoxContainer

var _main_page: VBoxContainer
var _main_nodes: Array[Control] = []
var _settings_entry_sub: Label

var _settings_page: VBoxContainer
var _settings_header: Control
var _mode_card: Button
var _mode_sub_label: Label
var _quality_sub_label: Label
var _fps_limit_sub_label: Label
var _sens_slot: Control
var _sens_card: PanelContainer
var _sens_val_label: Label
var _sens_bar: Control
var _calib_btn: Button
var _settings_tail_nodes: Array[Control] = []
var _badges: Dictionary = {}

var _is_open: bool = false
var _is_animating: bool = false
var _exiting_scene: bool = false
var _current_page: Page = Page.MAIN
var _anim_tween: Tween = null
var _hud_tween: Tween = null
var _sens_tween: Tween = null
var _sens_dragging: bool = false
var _last_tilt_visible: bool = false

var _touch_controls: TouchControls = null
var _bound_hud_nodes: Array[CanvasItem] = []

var _shortcuts_data: Array[Dictionary] = [
	{"key": "WASD", "label": "驾驶"},
	{"key": "Space", "label": "漂移"},
	{"key": "Shift", "label": "氮气"},
	{"key": "C", "label": "视角"},
	{"key": "R", "label": "复位"},
	{"key": "N", "label": "时段"},
	{"key": "ESC", "label": "继续"},
]


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(full_map)
	full_map.closed.connect(_on_map_closed)
	_styles = SlideMenuKit.create_style_bundle()
	_build_ui()
	SlideMenuKit.rebuild_shortcuts(_shortcuts_row, _shortcuts_data)
	_refresh_ui()
	if not GameState.mobile_controls_changed.is_connected(_refresh_ui):
		GameState.mobile_controls_changed.connect(_refresh_ui)
	if not GameState.audio_settings_changed.is_connected(_refresh_ui):
		GameState.audio_settings_changed.connect(_refresh_ui)
	if not GameState.time_of_day_changed.is_connected(_on_time_of_day_changed):
		GameState.time_of_day_changed.connect(_on_time_of_day_changed)
	_root.visible = false


func _exit_tree() -> void:
	if GameState.mobile_controls_changed.is_connected(_refresh_ui):
		GameState.mobile_controls_changed.disconnect(_refresh_ui)
	if GameState.audio_settings_changed.is_connected(_refresh_ui):
		GameState.audio_settings_changed.disconnect(_refresh_ui)
	if GameState.time_of_day_changed.is_connected(_on_time_of_day_changed):
		GameState.time_of_day_changed.disconnect(_on_time_of_day_changed)


func _unhandled_input(event: InputEvent) -> void:
	if _exiting_scene or LoadingOverlay.is_showing():
		return
	var map_key: bool = event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_M
	if _map_active:
		if map_key or event.is_action_pressed("game_pause"):
			full_map.close()
			get_viewport().set_input_as_handled()
		return
	if map_key and _is_open and _current_page == Page.MAIN:
		open_map()
		get_viewport().set_input_as_handled()
		return
	if not event.is_action_pressed("game_pause"):
		return
	if _is_open:
		if _current_page == Page.SETTINGS:
			show_main_page()
		else:
			close()
		get_viewport().set_input_as_handled()
	elif _root != null and _root.visible:
		open()
		get_viewport().set_input_as_handled()


func bind_touch_controls(tc: TouchControls) -> void:
	_touch_controls = tc


func bind_hud(hud_node: CanvasItem) -> void:
	_bound_hud_nodes.clear()
	if hud_node != null:
		_bound_hud_nodes.append(hud_node)


func bind_hud_nodes(nodes: Array[CanvasItem]) -> void:
	_bound_hud_nodes.clear()
	for n in nodes:
		if n != null:
			_bound_hud_nodes.append(n)


func set_shortcuts(items: Array[Dictionary]) -> void:
	_shortcuts_data = items
	if _shortcuts_row != null:
		SlideMenuKit.rebuild_shortcuts(_shortcuts_row, _shortcuts_data)


func is_open() -> bool:
	return _is_open or _map_active


func open_map() -> void:
	if _map_active or (_root.visible and not _is_open):
		return
	_map_active = true
	_root.hide()
	if not _is_open:
		get_tree().paused = true
		_fade_bound_hud(false)
		opened.emit()
	full_map.open(_is_open)


func _on_map_closed(teleported: bool) -> void:
	_map_active = false
	if _is_open and not teleported:
		_root.show()
		return
	_close_instant()
	_fade_bound_hud(true)
	resumed.emit()


func get_current_page() -> int:
	return _current_page


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


func open() -> void:
	if is_open() or _exiting_scene or LoadingOverlay.is_showing():
		return
	var fresh := not _root.visible
	_is_open = true
	_is_animating = true
	_current_page = Page.MAIN
	get_tree().paused = true
	AudioManager.play_ui_click()

	_kill_anim_tweens()
	_last_tilt_visible = GameState.get_active_mobile_control_mode() == GameState.CONTROL_MODE_TILT
	_main_page.visible = true
	_settings_page.visible = false
	_refresh_ui()
	_root.visible = true
	_fade_bound_hud(false)

	var nodes := _get_page_slide_nodes(Page.MAIN)
	if fresh:
		_backdrop.modulate.a = 0.0
		for n in nodes:
			n.position.x = SlideMenuKit.SLIDE_OFF_X
			n.modulate.a = 0.0
		_close_anchor.position.x = 24.0
		_close_anchor.modulate.a = 0.0
		_shortcuts_anchor.position.y = 18.0
		_shortcuts_anchor.modulate.a = 0.0

	_anim_tween = _new_tween().set_parallel(true)
	_t(_anim_tween, _backdrop, "modulate:a", 1.0, 0.28)
	_slide_in(_anim_tween, nodes, 0.34, 0.20, 0.038)
	_t(_anim_tween, _close_anchor, "position:x", 0.0, 0.26, 0.05)
	_t(_anim_tween, _close_anchor, "modulate:a", 1.0, 0.22, 0.05)
	_t(_anim_tween, _shortcuts_anchor, "position:y", 0.0, 0.28, 0.10)
	_t(_anim_tween, _shortcuts_anchor, "modulate:a", 1.0, 0.24, 0.10)
	_anim_tween.chain().tween_callback(func() -> void: _is_animating = false)
	opened.emit()


func close() -> void:
	if not _is_open or _exiting_scene:
		return
	_is_open = false
	_is_animating = true
	_sens_dragging = false
	AudioManager.play_ui_back()
	_fade_bound_hud(true)

	_kill_anim_tweens()
	var nodes := _get_page_slide_nodes(_current_page)
	_anim_tween = _new_tween().set_parallel(true)
	_slide_out(_anim_tween, nodes, 0.22, 0.16, 0.012)
	_t(_anim_tween, _close_anchor, "position:x", 24.0, 0.18, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _close_anchor, "modulate:a", 0.0, 0.16, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _shortcuts_anchor, "position:y", 18.0, 0.18, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _shortcuts_anchor, "modulate:a", 0.0, 0.16, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _backdrop, "modulate:a", 0.0, 0.24, 0.06, Tween.EASE_IN_OUT)
	_anim_tween.chain().tween_callback(
		func() -> void:
			_is_animating = false
			if not _is_open:
				_root.visible = false
				get_tree().paused = false
				resumed.emit()
	)


func show_settings_page() -> void:
	if not _is_open or _current_page == Page.SETTINGS:
		return
	AudioManager.play_ui_click()
	_switch_page(Page.SETTINGS)


func show_main_page() -> void:
	if not _is_open or _current_page == Page.MAIN:
		return
	AudioManager.play_ui_back()
	_switch_page(Page.MAIN)


func _switch_page(target: Page) -> void:
	var prev := _current_page
	_current_page = target
	_is_animating = true
	_sens_dragging = false
	_kill_anim_tweens()

	_anim_tween = _new_tween().set_parallel(true)
	_slide_out(_anim_tween, _get_page_slide_nodes(prev), 0.17, 0.13, 0.010)
	_anim_tween.chain().tween_callback(func() -> void: _enter_page(target))


func _enter_page(target: Page) -> void:
	if not _is_open:
		return
	_last_tilt_visible = GameState.get_active_mobile_control_mode() == GameState.CONTROL_MODE_TILT
	_main_page.visible = target == Page.MAIN
	_settings_page.visible = target == Page.SETTINGS
	_refresh_ui()

	var nodes := _get_page_slide_nodes(target)
	for n in nodes:
		n.position.x = SlideMenuKit.SLIDE_OFF_X
		n.modulate.a = 0.0
	_anim_tween = _new_tween().set_parallel(true)
	_slide_in(_anim_tween, nodes, 0.30, 0.18, 0.032)
	_anim_tween.chain().tween_callback(func() -> void: _is_animating = false)


func close_instant_for_restart() -> void:
	_close_instant()
	for n in _bound_hud_nodes:
		if is_instance_valid(n):
			n.modulate.a = 1.0
	resumed.emit()


func _close_instant() -> void:
	_kill_anim_tweens()
	if _hud_tween != null and _hud_tween.is_valid():
		_hud_tween.kill()
	_is_open = false
	_is_animating = false
	_exiting_scene = false
	_sens_dragging = false
	_root.visible = false
	get_tree().paused = false


func _exit_to_scene(action: Callable) -> void:
	if _exiting_scene or LoadingOverlay.is_showing() or GameState.is_transition_in_progress():
		return
	_exiting_scene = true
	_is_open = false
	_is_animating = true
	_sens_dragging = false
	_kill_anim_tweens()

	# Slide out Pause cards & gradient while keeping 3D track paused & HUD hidden so the
	# transition captures a crisp HUD-free frozen 3D frame with zero abrupt snap.
	var nodes := _get_page_slide_nodes(_current_page)
	_anim_tween = _new_tween().set_parallel(true)
	_slide_out(_anim_tween, nodes, 0.16, 0.12, 0.008)
	_t(_anim_tween, _close_anchor, "position:x", 24.0, 0.14, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _close_anchor, "modulate:a", 0.0, 0.12, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _shortcuts_anchor, "position:y", 18.0, 0.14, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _shortcuts_anchor, "modulate:a", 0.0, 0.12, 0.0, Tween.EASE_IN)
	_t(_anim_tween, _backdrop, "modulate:a", 0.0, 0.16, 0.0, Tween.EASE_IN_OUT)
	_anim_tween.chain().tween_callback(
		func() -> void:
			_root.visible = false
			_is_animating = false
			if action.is_valid():
				action.call()
	)


func _new_tween() -> Tween:
	return create_tween().set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)


func _kill_anim_tweens() -> void:
	if _anim_tween != null and _anim_tween.is_valid():
		_anim_tween.kill()
	if _sens_tween != null and _sens_tween.is_valid():
		_sens_tween.kill()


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


func _slide_in(tw: Tween, nodes: Array[Control], dur: float, a_dur: float, step: float) -> void:
	for i in range(nodes.size()):
		var d := float(i) * step
		_t(tw, nodes[i], "position:x", 0.0, dur, d, Tween.EASE_OUT, Tween.TRANS_EXPO)
		_t(tw, nodes[i], "modulate:a", 1.0, a_dur, d)


func _slide_out(tw: Tween, nodes: Array[Control], dur: float, a_dur: float, step: float) -> void:
	var n := nodes.size()
	for i in range(n):
		var d := float(n - 1 - i) * step
		var ox := SlideMenuKit.SLIDE_OFF_X
		_t(tw, nodes[i], "position:x", ox, dur, d, Tween.EASE_IN, Tween.TRANS_QUAD)
		_t(tw, nodes[i], "modulate:a", 0.0, a_dur, d, Tween.EASE_IN, Tween.TRANS_QUAD)


func _fade_bound_hud(show_hud: bool) -> void:
	if _bound_hud_nodes.is_empty():
		return
	if _hud_tween != null and _hud_tween.is_valid():
		_hud_tween.kill()
	_hud_tween = _new_tween().set_parallel(true)
	var a := 1.0 if show_hud else 0.0
	var dur := 0.20 if show_hud else 0.14
	var delay := 0.14 if show_hud else 0.0
	for n in _bound_hud_nodes:
		if is_instance_valid(n):
			_t(_hud_tween, n, "modulate:a", a, dur, delay)


func _get_page_slide_nodes(page: Page) -> Array[Control]:
	if page == Page.SETTINGS:
		var nodes: Array[Control] = [_settings_header, _mode_card]
		if _sens_slot != null and _sens_slot.visible:
			nodes.append(_sens_card)
		nodes.append_array(_settings_tail_nodes)
		return nodes
	return _main_nodes


func _on_time_of_day_changed(_mode: String) -> void:
	_refresh_ui()


func _refresh_ui() -> void:
	if _badges.is_empty():
		return
	var is_tilt := GameState.get_active_mobile_control_mode() == GameState.CONTROL_MODE_TILT
	var mode_text := GameState.get_mobile_control_mode_label()
	var quality_text := GameState.get_graphics_quality_label()
	var fps_limit_text := GameState.get_target_fps_label()
	var tod_text := GameState.get_time_mode_label()

	if _settings_entry_sub != null:
		_settings_entry_sub.text = (
			"SETTINGS · %s画质 · %s · %s" % [quality_text, fps_limit_text, mode_text]
		)
	if _mode_sub_label != null:
		_mode_sub_label.text = ("自动油门 · 倾斜转向 · 左刹右漂 · 上滑氮气" if is_tilt else "自动油门 · 左下转向 · 右下刹漂氮 · 上滑氮气")
		if not GameState.web_tilt_hint.is_empty():
			_mode_sub_label.text = GameState.web_tilt_hint
	if _quality_sub_label != null:
		_quality_sub_label.text = "GRAPHICS · %s" % GameState.get_graphics_quality_summary()
	if _fps_limit_sub_label != null:
		_fps_limit_sub_label.text = "FRAME RATE · %s" % GameState.get_target_fps_summary()

	SlideMenuKit.apply_badge(_badges["mode"], mode_text, true, SlideMenuKit.COLOR_CYAN)
	var tilt_changed := is_tilt != _last_tilt_visible
	_last_tilt_visible = is_tilt
	_sens_slot.visible = is_tilt
	var in_settings := _is_open and _current_page == Page.SETTINGS
	if is_tilt and tilt_changed and in_settings and not _is_animating:
		_animate_sens_reveal()
	elif is_tilt and not _is_animating:
		_sens_card.position.x = 0.0
		_sens_card.modulate.a = 1.0

	_sens_val_label.text = "%d%%" % int(roundf(GameState.tilt_sensitivity * 100.0))
	_sens_bar.queue_redraw()
	if _calib_btn != null:
		_calib_btn.text = "校准水平"
		_calib_btn.add_theme_stylebox_override("normal", _styles["calib"] as StyleBox)

	SlideMenuKit.apply_badge(
		_badges["quality"],
		quality_text,
		true,
		SlideMenuKit.get_graphics_quality_accent_color(GameState.graphics_quality)
	)
	SlideMenuKit.apply_badge(
		_badges["fps_limit"],
		fps_limit_text,
		true,
		SlideMenuKit.get_target_fps_accent_color(GameState.target_fps)
	)
	SlideMenuKit.apply_badge(
		_badges["tod"], tod_text, true, SlideMenuKit.get_tod_accent_color(GameState.time_of_day)
	)
	var fps_on := GameState.show_fps_overlay
	SlideMenuKit.apply_badge(
		_badges["fps"], "开启" if fps_on else "关闭", fps_on, SlideMenuKit.COLOR_CYAN
	)
	var music_on := GameState.is_music_enabled()
	SlideMenuKit.apply_badge(
		_badges["music"], "开启" if music_on else "关闭", music_on, SlideMenuKit.COLOR_CYAN
	)
	var master_on := GameState.is_master_audio_enabled()
	SlideMenuKit.apply_badge(
		_badges["audio"], "开启" if master_on else "关闭", master_on, SlideMenuKit.COLOR_CYAN
	)
	_sync_shortcuts_dock()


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


func _animate_sens_reveal() -> void:
	if _sens_tween != null and _sens_tween.is_valid():
		_sens_tween.kill()
	_sens_card.position.x = -120.0
	_sens_card.modulate.a = 0.0
	_sens_tween = _new_tween().set_parallel(true)
	_t(_sens_tween, _sens_card, "position:x", 0.0, 0.24, 0.0, Tween.EASE_OUT, Tween.TRANS_EXPO)
	_t(_sens_tween, _sens_card, "modulate:a", 1.0, 0.18)


func _on_backdrop_clicked() -> void:
	if _exiting_scene or LoadingOverlay.is_showing():
		return
	if _current_page == Page.SETTINGS:
		show_main_page()
	else:
		close()


func _on_restart_pressed() -> void:
	if not _is_open or _exiting_scene or LoadingOverlay.is_showing():
		return
	AudioManager.play_ui_click()
	restart_requested.emit()
	if LoadingOverlay.is_quick_wiping():
		# Listener will call close_instant_for_restart() cleanly at the opaque wipe midpoint.
		return
	if LoadingOverlay.is_showing():
		_close_instant()
	else:
		close()


func _on_garage_pressed() -> void:
	if not _is_open or _exiting_scene or LoadingOverlay.is_showing():
		return
	AudioManager.play_ui_click()
	_exit_to_scene(Callable(GameState, "go_garage"))


func _on_home_pressed() -> void:
	if not _is_open or _exiting_scene or LoadingOverlay.is_showing():
		return
	AudioManager.play_ui_back()
	_exit_to_scene(Callable(GameState, "go_home"))


func _on_calibrate_pressed() -> void:
	AudioManager.play_ui_click()
	var offset := NAN
	if _touch_controls != null and is_instance_valid(_touch_controls):
		offset = _touch_controls.calibrate_tilt_zero()
	elif not OS.has_feature("web"):
		var g := Input.get_gravity()
		if g.length_squared() < 0.01:
			g = Input.get_accelerometer()
		if g.length() >= 0.25:
			offset = rad_to_deg(asin(clampf(g.x / g.length(), -1.0, 1.0)))
			GameState.set_tilt_zero_offset_deg(offset)
	if _calib_btn != null:
		if not is_finite(offset):
			_calib_btn.text = "暂无数据"
			return
		_calib_btn.text = "已校准"
		_calib_btn.add_theme_stylebox_override("normal", _styles["calib_done"] as StyleBox)


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "PauseOverlayRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	_backdrop = SlideMenuKit.build_backdrop(_root, _on_backdrop_clicked)
	_build_left_column()
	_close_anchor = SlideMenuKit.build_close_button(
		_root, "ClosePauseBtn", "继续游戏 (ESC)", _styles, close, _new_tween
	)
	var strip := SlideMenuKit.build_shortcuts_strip(_root)
	_shortcuts_anchor = strip["anchor"] as Control
	_shortcuts_card = strip["card"] as PanelContainer
	_shortcuts_row = strip["row"] as HBoxContainer


func _build_left_column() -> void:
	var left_root := Control.new()
	left_root.name = "LeftPauseColumn"
	left_root.anchor_bottom = 1.0
	left_root.offset_left = 71.0
	left_root.offset_right = 71.0 + SlideMenuKit.PANEL_WIDTH
	left_root.offset_top = 24.0
	left_root.offset_bottom = -24.0
	left_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(left_root)

	_build_main_page(left_root)
	_build_settings_page(left_root)


func _build_main_page(parent: Control) -> void:
	_main_page = VBoxContainer.new()
	_main_page.name = "PauseMainPage"
	_main_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_main_page.alignment = BoxContainer.ALIGNMENT_CENTER
	_main_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_main_page.add_theme_constant_override("separation", 0)
	parent.add_child(_main_page)

	var header := SlideMenuKit.build_header(_main_page, title_text, subtitle_text, 108.0)
	_main_page.add_child(SlideMenuKit.make_spacer(22.0))

	var items := VBoxContainer.new()
	items.mouse_filter = Control.MOUSE_FILTER_IGNORE
	items.add_theme_constant_override("separation", 12)
	_main_page.add_child(items)

	var resume := _add_action_row(items, "继续游戏", "RESUME · 返回赛道驾驶", _make_play_icon(), true, close)
	var map_entry := _add_action_row(
		items, "全岛地图", "ISLAND MAP · 查看路网与赛事路线", _make_tex_icon(ICON_MAP, Color.WHITE), false, open_map
	)
	var restart := _add_action_row(
		items, restart_label, restart_subtitle, _make_restart_icon(), false, _on_restart_pressed
	)
	var settings := _add_action_row(
		items,
		"游戏设置",
		"SETTINGS · 操控与音画配置",
		_make_tex_icon(ICON_SETTINGS, SlideMenuKit.COLOR_INK_ICON),
		false,
		show_settings_page
	)
	_settings_entry_sub = settings["sub"] as Label
	var garage := _add_action_row(
		items,
		"车库换车",
		"GARAGE · 切换座驾并重新出发",
		_make_tex_icon(ICON_GARAGE, Color.WHITE),
		false,
		_on_garage_pressed
	)

	_main_page.add_child(SlideMenuKit.make_spacer(18.0))
	var home_btn := SlideMenuKit.build_footer_row(
		_main_page, "返回大厅", "HOME", 52.0, _styles, _on_home_pressed, _wire_row_hover
	)
	_main_nodes = [
		header,
		resume["btn"] as Control,
		map_entry["btn"] as Control,
		restart["btn"] as Control,
		settings["btn"] as Control,
		garage["btn"] as Control,
		home_btn,
	]


func _build_settings_page(parent: Control) -> void:
	_settings_page = VBoxContainer.new()
	_settings_page.name = "PauseSettingsPage"
	_settings_page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_page.alignment = BoxContainer.ALIGNMENT_CENTER
	_settings_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_settings_page.add_theme_constant_override("separation", 0)
	_settings_page.visible = false
	parent.add_child(_settings_page)

	_settings_header = SlideMenuKit.build_header(
		_settings_page, "游戏设置", "IN-GAME SETTINGS · 操控与音画配置", 88.0
	)
	_settings_page.add_child(SlideMenuKit.make_spacer(10.0))

	var items := VBoxContainer.new()
	items.mouse_filter = Control.MOUSE_FILTER_IGNORE
	items.add_theme_constant_override("separation", 6)
	_settings_page.add_child(items)

	var mode_res := _add_toggle_row(
		items,
		"mode",
		"操控方式",
		"MOBILE CONTROLS · 点击切换",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.toggle_mobile_control_mode()
	)
	_mode_card = mode_res["btn"] as Button
	_mode_sub_label = mode_res["sub"] as Label

	_build_sensitivity_row(items)

	var quality_res := _add_toggle_row(
		items,
		"quality",
		"画面质量",
		"GRAPHICS · 点击切换抗锯齿与分辨率",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_graphics_quality()
	)
	_quality_sub_label = quality_res["sub"] as Label

	var fps_limit_res := _add_toggle_row(
		items,
		"fps_limit",
		"帧率上限",
		"FRAME RATE · 点击切换目标帧率",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_target_fps()
	)
	_fps_limit_sub_label = fps_limit_res["sub"] as Label

	var tod_res := _add_toggle_row(
		items,
		"tod",
		"赛道时段",
		"TIME OF DAY · 实时切换光照",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_time_of_day()
	)
	var fps_res := _add_toggle_row(
		items,
		"fps",
		"帧率显示",
		"FPS MONITOR · 实时性能监测",
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_fps_overlay_visible(not GameState.show_fps_overlay)
	)
	var music_res := _add_toggle_row(
		items,
		"music",
		"背景音乐",
		"MUSIC · 极品飞车17 原声",
		func() -> void:
			GameState.toggle_music_enabled()
			AudioManager.play_ui_click()
	)
	var audio_res := _add_toggle_row(
		items,
		"audio",
		"游戏总音频",
		"MASTER AUDIO · 全局静音开关",
		func() -> void:
			var now_on := GameState.toggle_master_audio_enabled()
			if now_on:
				AudioManager.play_ui_click()
	)

	_settings_page.add_child(SlideMenuKit.make_spacer(10.0))
	var back_btn := SlideMenuKit.build_footer_row(
		_settings_page, "返回暂停菜单", "ESC", 44.0, _styles, show_main_page, _wire_row_hover
	)
	_settings_tail_nodes = [
		quality_res["btn"] as Control,
		fps_limit_res["btn"] as Control,
		tod_res["btn"] as Control,
		fps_res["btn"] as Control,
		music_res["btn"] as Control,
		audio_res["btn"] as Control,
		back_btn,
	]


func _add_action_row(
	parent: VBoxContainer,
	row_title: String,
	row_sub: String,
	icon_ctrl: Control,
	is_primary: bool,
	on_press: Callable
) -> Dictionary:
	var slot := SlideMenuKit.make_slot(68.0)
	parent.add_child(slot)

	var btn := Button.new()
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sb_n := (_styles["card_primary"] if is_primary else _styles["card"]) as StyleBox
	SlideMenuKit.style_btn(
		btn, sb_n, _styles["card_hover"] as StyleBox, _styles["card_pressed"] as StyleBox
	)
	btn.pressed.connect(on_press)
	slot.add_child(btn)

	var m := SlideMenuKit.make_margin(22, 20, 10, 10)
	btn.add_child(m)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 12)
	m.add_child(row)

	var text_vb := VBoxContainer.new()
	text_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	text_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text_vb.add_theme_constant_override("separation", 3)
	row.add_child(text_vb)
	text_vb.add_child(
		SlideMenuKit.make_label(row_title, SlideMenuKit.TITLE_FONT, 24, SlideMenuKit.COLOR_INK_DARK)
	)
	var sub_lbl := SlideMenuKit.make_label(
		row_sub, SlideMenuKit.BODY_FONT, 11, SlideMenuKit.COLOR_INK_SUB
	)
	text_vb.add_child(sub_lbl)

	var right_vb := VBoxContainer.new()
	right_vb.custom_minimum_size = Vector2(30.0, 0.0)
	right_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	right_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right_vb.add_theme_constant_override("separation", 5)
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
	return {"btn": btn, "sub": sub_lbl}


func _add_toggle_row(
	parent: VBoxContainer, key: String, row_title: String, row_sub: String, on_press: Callable
) -> Dictionary:
	var slot := SlideMenuKit.make_slot(50.0)
	parent.add_child(slot)

	var btn := Button.new()
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	SlideMenuKit.style_btn(
		btn,
		_styles["card"] as StyleBox,
		_styles["card_hover"] as StyleBox,
		_styles["card_pressed"] as StyleBox
	)
	btn.pressed.connect(on_press)
	_wire_row_hover(btn)
	slot.add_child(btn)

	var m := SlideMenuKit.make_margin(20, 18, 5, 5)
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
		SlideMenuKit.make_label(row_title, SlideMenuKit.TITLE_FONT, 19, SlideMenuKit.COLOR_INK_DARK)
	)
	var sub_lbl := SlideMenuKit.make_label(
		row_sub, SlideMenuKit.BODY_FONT, 11, SlideMenuKit.COLOR_INK_SUB
	)
	text_vb.add_child(sub_lbl)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(102.0, 28.0)
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(panel)

	var lbl := SlideMenuKit.make_label("", SlideMenuKit.BODY_FONT, 13, Color.WHITE)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	panel.add_child(lbl)
	_badges[key] = {"panel": panel, "label": lbl}
	return {"btn": btn, "sub": sub_lbl}


func _build_sensitivity_row(parent: VBoxContainer) -> void:
	_sens_slot = SlideMenuKit.make_slot(66.0)
	parent.add_child(_sens_slot)

	_sens_card = PanelContainer.new()
	_sens_card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var sb := SlideMenuKit.make_flat(SlideMenuKit.COLOR_CARD_BG, 4, 0, SlideMenuKit.COLOR_CYAN)
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	_sens_card.add_theme_stylebox_override("panel", sb)
	_sens_slot.add_child(_sens_card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	_sens_card.add_child(vb)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 8)
	vb.add_child(top_row)
	top_row.add_child(
		SlideMenuKit.make_label("倾斜灵敏度", SlideMenuKit.TITLE_FONT, 17, SlideMenuKit.COLOR_INK_DARK)
	)

	var sub := SlideMenuKit.make_label(
		"TILT", SlideMenuKit.BODY_FONT, 11, SlideMenuKit.COLOR_INK_SUB
	)
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sub.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_row.add_child(sub)

	_sens_val_label = SlideMenuKit.make_label(
		"100%", SlideMenuKit.BODY_FONT, 13, SlideMenuKit.COLOR_SLATE_DARK
	)
	_sens_val_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_sens_val_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_row.add_child(_sens_val_label)

	_calib_btn = Button.new()
	_calib_btn.text = "校准水平"
	_calib_btn.custom_minimum_size = Vector2(76.0, 24.0)
	SlideMenuKit.style_btn(
		_calib_btn,
		_styles["calib"] as StyleBox,
		_styles["calib_hover"] as StyleBox,
		_styles["calib_done"] as StyleBox
	)
	_calib_btn.add_theme_font_override("font", SlideMenuKit.BODY_FONT)
	_calib_btn.add_theme_font_size_override("font_size", 11)
	_calib_btn.add_theme_color_override("font_color", Color.WHITE)
	_calib_btn.add_theme_color_override("font_hover_color", Color.WHITE)
	_calib_btn.pressed.connect(_on_calibrate_pressed)
	top_row.add_child(_calib_btn)

	var bar_row := HBoxContainer.new()
	bar_row.add_theme_constant_override("separation", 8)
	vb.add_child(bar_row)
	bar_row.add_child(_make_step_btn("-", -0.05))

	_sens_bar = Control.new()
	_sens_bar.custom_minimum_size = Vector2(0.0, 22.0)
	_sens_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sens_bar.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_sens_bar.draw.connect(_draw_sens_bar)
	_sens_bar.gui_input.connect(_on_sens_bar_input)
	bar_row.add_child(_sens_bar)
	bar_row.add_child(_make_step_btn("+", 0.05))


func _make_step_btn(glyph: String, delta_val: float) -> Button:
	var btn := Button.new()
	btn.text = glyph
	btn.custom_minimum_size = Vector2(28.0, 22.0)
	var sb_h := _styles["step_hover"] as StyleBox
	SlideMenuKit.style_btn(btn, _styles["step"] as StyleBox, sb_h, sb_h)
	btn.add_theme_font_override("font", SlideMenuKit.BODY_FONT)
	btn.add_theme_font_size_override("font_size", 14)
	btn.add_theme_color_override("font_color", SlideMenuKit.COLOR_SLATE_DARK)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_tilt_sensitivity(GameState.tilt_sensitivity + delta_val)
	)
	return btn


func _draw_sens_bar() -> void:
	var sz := _sens_bar.size
	if sz.x < 8.0 or sz.y < 8.0:
		return
	var y0 := (sz.y - 8.0) * 0.5
	_sens_bar.draw_rect(Rect2(0.0, y0, sz.x, 8.0), SlideMenuKit.COLOR_BAR_TRACK, true)

	var frac := clampf((GameState.tilt_sensitivity - 0.5) / 1.0, 0.0, 1.0)
	var fill_w := sz.x * frac
	if fill_w > 0.5:
		for i in range(24):
			var t0 := float(i) / 24.0
			var t1 := float(i + 1) / 24.0
			var tm := (t0 + t1) * 0.5
			var c := (
				SlideMenuKit.COLOR_CYAN_DARK.lerp(SlideMenuKit.COLOR_CYAN_MID, tm / 0.5)
				if tm < 0.5
				else SlideMenuKit.COLOR_CYAN_MID.lerp(SlideMenuKit.COLOR_CYAN, (tm - 0.5) / 0.5)
			)
			var x0 := t0 * fill_w
			_sens_bar.draw_rect(Rect2(x0, y0, minf(t1 * fill_w + 0.6, fill_w) - x0, 8.0), c, true)

	var tx := clampf(fill_w - 3.0, 0.0, sz.x - 6.0)
	_sens_bar.draw_rect(
		Rect2(tx, (sz.y - 16.0) * 0.5, 6.0, 16.0), SlideMenuKit.COLOR_SLATE_DARK, true
	)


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
	var ratio := clampf(local_x / maxf(_sens_bar.size.x, 1.0), 0.0, 1.0)
	GameState.set_tilt_sensitivity(roundf((0.5 + ratio) * 20.0) / 20.0)


func _make_tex_icon(tex: Texture2D, tint: Color) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = tex
	tr.custom_minimum_size = Vector2(22.0, 22.0)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.modulate = tint
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


func _make_play_icon() -> Control:
	var ctrl := Control.new()
	ctrl.custom_minimum_size = Vector2(22.0, 22.0)
	ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ctrl.draw.connect(
		func() -> void:
			ctrl.draw_colored_polygon(
				PackedVector2Array([Vector2(6.0, 3.5), Vector2(18.5, 11.0), Vector2(6.0, 18.5)]),
				SlideMenuKit.COLOR_INK_ICON
			)
	)
	return ctrl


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
