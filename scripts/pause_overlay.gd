class_name PauseOverlay
extends CanvasLayer

signal resumed
signal restart_requested

@export var restart_label: String = "重新开始"
@export var title_text: String = "游戏暂停"

var _root: Control
var _is_open: bool = false
var _touch_controls: TouchControls = null

var _tilt_mode_btn: Button
var _btn_mode_btn: Button
var _sens_row: HBoxContainer
var _sens_slider: HSlider
var _sens_val_label: Label
var _calib_btn: Button
var _fps_toggle_btn: Button
var _tod_toggle_btn: Button
var _mode_desc_label: Label


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_refresh_control_settings_ui()
	if not GameState.mobile_controls_changed.is_connected(_refresh_control_settings_ui):
		GameState.mobile_controls_changed.connect(_refresh_control_settings_ui)
	_root.visible = false


func _exit_tree() -> void:
	if GameState.mobile_controls_changed.is_connected(_refresh_control_settings_ui):
		GameState.mobile_controls_changed.disconnect(_refresh_control_settings_ui)


func bind_touch_controls(tc: TouchControls) -> void:
	_touch_controls = tc


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


func open() -> void:
	_is_open = true
	_refresh_control_settings_ui()
	_root.visible = true
	get_tree().paused = true
	AudioManager.play_ui_click()


func close() -> void:
	_is_open = false
	_root.visible = false
	get_tree().paused = false
	AudioManager.play_ui_back()
	resumed.emit()


func is_open() -> bool:
	return _is_open


func _build_ui() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.theme = preload("res://resources/showcase_theme.tres")
	add_child(_root)

	var dimmer := ColorRect.new()
	dimmer.set_anchors_preset(Control.PRESET_FULL_RECT)
	dimmer.color = Color(0.03, 0.04, 0.06, 0.72)
	_root.add_child(dimmer)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(410, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.095, 0.13, 0.96)
	style.border_color = Color(0.32, 0.45, 0.68, 0.75)
	style.set_border_width_all(1)
	style.set_corner_radius_all(16)
	style.content_margin_left = 26.0
	style.content_margin_right = 26.0
	style.content_margin_top = 20.0
	style.content_margin_bottom = 20.0
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = title_text
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 22)
	vbox.add_child(title)

	# --- NFS17 Aligned Mobile Control Settings Block ---
	var ctrl_panel := PanelContainer.new()
	var ctrl_sb := StyleBoxFlat.new()
	ctrl_sb.bg_color = Color(0.05, 0.065, 0.10, 0.85)
	ctrl_sb.border_color = Color(0.28, 0.42, 0.62, 0.45)
	ctrl_sb.set_border_width_all(1)
	ctrl_sb.set_corner_radius_all(10)
	ctrl_sb.content_margin_left = 12.0
	ctrl_sb.content_margin_right = 12.0
	ctrl_sb.content_margin_top = 10.0
	ctrl_sb.content_margin_bottom = 10.0
	ctrl_panel.add_theme_stylebox_override("panel", ctrl_sb)
	vbox.add_child(ctrl_panel)

	var ctrl_vb := VBoxContainer.new()
	ctrl_vb.add_theme_constant_override("separation", 8)
	ctrl_panel.add_child(ctrl_vb)

	var ctrl_hdr_row := HBoxContainer.new()
	ctrl_hdr_row.add_theme_constant_override("separation", 8)
	ctrl_vb.add_child(ctrl_hdr_row)

	var ctrl_hdr := Label.new()
	ctrl_hdr.text = "操控模式（对齐《极品飞车 17》）"
	ctrl_hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctrl_hdr.add_theme_font_size_override("font_size", 13)
	ctrl_hdr.add_theme_color_override("font_color", Color(0.76, 0.88, 1.0, 0.95))
	ctrl_hdr_row.add_child(ctrl_hdr)

	_tod_toggle_btn = _make_btn("动态昼夜", Color(0.16, 0.28, 0.46, 1.0), 26)
	_tod_toggle_btn.custom_minimum_size = Vector2(92, 26)
	_tod_toggle_btn.add_theme_font_size_override("font_size", 11)
	_tod_toggle_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_time_of_day()
	)
	ctrl_hdr_row.add_child(_tod_toggle_btn)

	_fps_toggle_btn = _make_btn("帧率: 开", Color(0.14, 0.28, 0.22, 1.0), 26)
	_fps_toggle_btn.custom_minimum_size = Vector2(82, 26)
	_fps_toggle_btn.add_theme_font_size_override("font_size", 11)
	_fps_toggle_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_fps_overlay_visible(not GameState.show_fps_overlay)
	)
	ctrl_hdr_row.add_child(_fps_toggle_btn)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	ctrl_vb.add_child(mode_row)

	_tilt_mode_btn = _make_btn("重力感应 (NFS17)", Color(0.16, 0.22, 0.32, 1.0), 36)
	_tilt_mode_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tilt_mode_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_mobile_control_mode(GameState.CONTROL_MODE_TILT)
	)
	mode_row.add_child(_tilt_mode_btn)

	_btn_mode_btn = _make_btn("屏幕按键", Color(0.16, 0.22, 0.32, 1.0), 36)
	_btn_mode_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn_mode_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_mobile_control_mode(GameState.CONTROL_MODE_BUTTONS)
	)
	mode_row.add_child(_btn_mode_btn)

	_sens_row = HBoxContainer.new()
	_sens_row.add_theme_constant_override("separation", 8)
	ctrl_vb.add_child(_sens_row)

	var sens_lbl := Label.new()
	sens_lbl.text = "灵敏度"
	sens_lbl.add_theme_font_size_override("font_size", 12)
	sens_lbl.add_theme_color_override("font_color", Color(0.78, 0.84, 0.94, 0.92))
	_sens_row.add_child(sens_lbl)

	_sens_slider = HSlider.new()
	_sens_slider.min_value = 0.5
	_sens_slider.max_value = 1.5
	_sens_slider.step = 0.05
	_sens_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sens_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_sens_slider.value_changed.connect(
		func(val: float) -> void:
			GameState.set_tilt_sensitivity(val)
	)
	_sens_row.add_child(_sens_slider)

	_sens_val_label = Label.new()
	_sens_val_label.custom_minimum_size = Vector2(42, 0)
	_sens_val_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_sens_val_label.add_theme_font_size_override("font_size", 12)
	_sens_row.add_child(_sens_val_label)

	_calib_btn = _make_btn("校准水平", Color(0.14, 0.28, 0.38, 1.0), 30)
	_calib_btn.custom_minimum_size = Vector2(78, 30)
	_calib_btn.add_theme_font_size_override("font_size", 12)
	_calib_btn.pressed.connect(_on_calibrate_pressed)
	_sens_row.add_child(_calib_btn)

	_mode_desc_label = Label.new()
	_mode_desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_mode_desc_label.add_theme_font_size_override("font_size", 11)
	_mode_desc_label.add_theme_color_override("font_color", Color(0.68, 0.78, 0.90, 0.90))
	ctrl_vb.add_child(_mode_desc_label)

	# --- Action Buttons ---
	var resume_btn := _make_btn("继续游戏", Color(0.95, 0.45, 0.14, 1.0))
	resume_btn.pressed.connect(close)
	vbox.add_child(resume_btn)

	var restart_btn := _make_btn(restart_label, Color(0.18, 0.24, 0.34, 1.0))
	restart_btn.pressed.connect(
		func() -> void:
			close()
			restart_requested.emit()
	)
	vbox.add_child(restart_btn)

	var garage_btn := _make_btn("车库（切换车辆）", Color(0.18, 0.24, 0.34, 1.0))
	garage_btn.pressed.connect(GameState.go_garage)
	vbox.add_child(garage_btn)

	var home_btn := _make_btn("返回大厅", Color(0.14, 0.17, 0.24, 1.0))
	home_btn.pressed.connect(GameState.go_home)
	vbox.add_child(home_btn)


func _on_calibrate_pressed() -> void:
	AudioManager.play_ui_click()
	var offset := 0.0
	if _touch_controls != null and is_instance_valid(_touch_controls):
		offset = _touch_controls.calibrate_tilt_zero()
	else:
		var g := Input.get_gravity()
		if g.length_squared() < 0.01:
			g = Input.get_accelerometer()
		if g.length() >= 0.25:
			offset = rad_to_deg(asin(clampf(g.x / g.length(), -1.0, 1.0)))
		GameState.set_tilt_zero_offset_deg(offset)
	if _calib_btn != null:
		_calib_btn.text = "已校准"


func _refresh_control_settings_ui() -> void:
	if _tilt_mode_btn == null:
		return
	var is_tilt := GameState.mobile_control_mode == GameState.CONTROL_MODE_TILT
	_apply_btn_color(_tilt_mode_btn, Color(0.14, 0.56, 0.86, 1.0) if is_tilt else Color(0.14, 0.18, 0.26, 1.0))
	_apply_btn_color(_btn_mode_btn, Color(0.14, 0.56, 0.86, 1.0) if not is_tilt else Color(0.14, 0.18, 0.26, 1.0))

	if _sens_row != null:
		_sens_row.visible = is_tilt
	if _sens_slider != null:
		_sens_slider.set_value_no_signal(GameState.tilt_sensitivity)
	if _sens_val_label != null:
		_sens_val_label.text = "%d%%" % int(roundf(GameState.tilt_sensitivity * 100.0))
	if _calib_btn != null:
		_calib_btn.text = "校准水平"
	if _tod_toggle_btn != null:
		_tod_toggle_btn.text = GameState.get_time_mode_label()
		var tod_bg := Color(0.20, 0.46, 0.70, 1.0)
		match GameState.time_of_day:
			GameState.TIME_MODE_SUNSET:
				tod_bg = Color(0.76, 0.38, 0.16, 1.0)
			GameState.TIME_MODE_NIGHT:
				tod_bg = Color(0.22, 0.30, 0.62, 1.0)
			GameState.TIME_MODE_DYNAMIC:
				tod_bg = Color(0.14, 0.48, 0.44, 1.0)
		_apply_btn_color(_tod_toggle_btn, tod_bg)
	if _fps_toggle_btn != null:
		_fps_toggle_btn.text = "帧率: 开" if GameState.show_fps_overlay else "帧率: 关"
		_apply_btn_color(
			_fps_toggle_btn,
			Color(0.14, 0.42, 0.28, 1.0) if GameState.show_fps_overlay else Color(0.18, 0.20, 0.26, 1.0)
		)
	if _mode_desc_label != null:
		if is_tilt:
			_mode_desc_label.text = "倾斜转向 · 按住左屏刹车 · 按住右屏漂移 · 上滑氮气 · 点击屏幕上缘倒车"
		else:
			_mode_desc_label.text = "左下左右转向 · 右下刹车/漂移/氮气 · 右侧上滑氮气 · 点击屏幕上缘倒车"


func _make_btn(text: String, bg: Color, min_h: int = 42) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, min_h)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_size_override("font_size", 14)
	_apply_btn_color(btn, bg)
	return btn


func _apply_btn_color(btn: Button, bg: Color) -> void:
	var normal := StyleBoxFlat.new()
	normal.bg_color = bg
	normal.set_corner_radius_all(10)
	normal.border_color = bg.lightened(0.28)
	normal.set_border_width_all(1)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = bg.lightened(0.14)
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", hover)
