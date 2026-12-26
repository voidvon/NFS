class_name PauseOverlay
extends CanvasLayer

signal resumed
signal restart_requested

@export var restart_label: String = "重新开始"
@export var title_text: String = "游戏暂停"

var _root: Control
var _is_open: bool = false


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_root.visible = false


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


func open() -> void:
	_is_open = true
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
	panel.custom_minimum_size = Vector2(340, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.095, 0.13, 0.96)
	style.border_color = Color(0.32, 0.45, 0.68, 0.75)
	style.set_border_width_all(1)
	style.set_corner_radius_all(16)
	style.content_margin_left = 28.0
	style.content_margin_right = 28.0
	style.content_margin_top = 24.0
	style.content_margin_bottom = 24.0
	panel.add_theme_stylebox_override("panel", style)
	center.add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = title_text
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	vbox.add_child(title)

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


func _make_btn(text: String, bg: Color) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 44)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.add_theme_font_size_override("font_size", 15)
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
	return btn
