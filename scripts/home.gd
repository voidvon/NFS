extends Control

var _stage: ShowroomStage
var _current_car: Dictionary = {}
var _car_load_token: int = 0
var _car_loading_card: PanelContainer
var _car_loading_label: Label
var _car_loading_pct: Label
var _car_loading_bar: ProgressBar

@onready var _viewport: SubViewport = $BackgroundViewport/SubViewport
@onready var _bg_container: SubViewportContainer = $BackgroundViewport
@onready var _badge_panel: PanelContainer = $UI/LeftInfoCard/LeftInfo/BadgeRow/BadgePanel
@onready var _badge_label: Label = $UI/LeftInfoCard/LeftInfo/BadgeRow/BadgePanel/BadgeLabel
@onready var _source_label: Label = $UI/LeftInfoCard/LeftInfo/BadgeRow/SourceLabel
@onready var _car_name_label: Label = $UI/LeftInfoCard/LeftInfo/CarNameLabel
@onready var _car_summary_label: Label = $UI/LeftInfoCard/LeftInfo/CarSummaryLabel
@onready var _stat_speed: ProgressBar = $UI/LeftInfoCard/LeftInfo/StatsBox/SpeedRow/Bar
@onready var _stat_accel: ProgressBar = $UI/LeftInfoCard/LeftInfo/StatsBox/AccelRow/Bar
@onready var _stat_handling: ProgressBar = $UI/LeftInfoCard/LeftInfo/StatsBox/HandlingRow/Bar
@onready var _stat_nitro: ProgressBar = $UI/LeftInfoCard/LeftInfo/StatsBox/NitroRow/Bar
@onready var _speed_val_label: Label = $UI/LeftInfoCard/LeftInfo/StatsBox/SpeedRow/ValLabel
@onready var _race_btn: Button = $UI/RightMenu/RaceBtn
@onready var _roam_btn: Button = $UI/RightMenu/FreeRoamBtn
@onready var _garage_btn: Button = $UI/RightMenu/GarageBtn
@onready var _garage_sub_label: Label = $UI/RightMenu/GarageBtn/Margin/VBox/SubLabel


func _ready() -> void:
	if OS.has_feature("android") or OS.has_feature("ios"):
		GameState.apply_mobile_viewport_scale(_viewport)
	_stage = ShowroomStage.new()
	_stage.default_yaw_deg = 136.0
	_stage.default_pitch_deg = 13.0
	_stage.screen_shift_right = 0.55
	_stage.auto_rotate = true
	_stage.auto_rotate_speed_deg = 3.0
	_viewport.add_child(_stage)

	_bg_container.gui_input.connect(_stage.handle_input)
	_race_btn.pressed.connect(func() -> void: AudioManager.play_ui_click(); GameState.go_race())
	_roam_btn.pressed.connect(func() -> void: AudioManager.play_ui_click(); GameState.go_free_roam())
	_garage_btn.pressed.connect(func() -> void: AudioManager.play_ui_click(); GameState.go_garage())

	_build_car_loading_indicator()
	AudioManager.play_music_mode("frontend")
	_refresh_selected_car()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("drive_reset"):
		_stage.reset_view()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
				GameState.go_race()
			elif k.keycode == KEY_G:
				GameState.go_garage()
			elif k.keycode == KEY_F:
				GameState.go_free_roam()


func _refresh_selected_car() -> void:
	_current_car = GameState.get_selected_car()
	if _current_car.is_empty():
		return
	var car_id := str(_current_car["id"])
	var accent: Color = _current_car["accent"] as Color
	# Immediately paint UI skeleton & showroom hangar before loading the heavy 3D GLB.
	_stage.set_accent_color(accent)

	_car_name_label.text = str(_current_car["name"])
	_car_summary_label.text = str(_current_car["summary"])
	_badge_label.text = str(_current_car["badge"])
	_source_label.text = str(_current_car["source"])
	_speed_val_label.text = "%d km/h" % int(_current_car["top_speed_kmh"])

	_apply_badge_style(accent)
	_apply_bar_fill(_stat_speed, float(_current_car["speed_rating"]), accent)
	_apply_bar_fill(_stat_accel, float(_current_car["accel"]), Color(0.28, 0.78, 1.0, 1.0))
	_apply_bar_fill(_stat_handling, float(_current_car["handling"]), Color(0.32, 0.88, 0.65, 1.0))
	_apply_bar_fill(_stat_nitro, float(_current_car["nitro"]), Color(0.98, 0.68, 0.22, 1.0))

	_garage_sub_label.text = "切换车辆 · %d 辆全部可用" % GameState.get_cars().size()
	_load_selected_car_async(car_id, str(_current_car["short_name"]), accent)


func _load_selected_car_async(car_id: String, short_name: String, accent: Color) -> void:
	_car_load_token += 1
	var tok := _car_load_token
	if GameState.is_car_cached(car_id):
		_car_loading_card.visible = false
		_stage.show_car(car_id, accent)
		return

	_set_car_loading_progress(0.0, "正在加载 3D 车模 · %s" % short_name, accent)
	_car_loading_card.visible = true
	# Ensure UI skeleton and inline progress bar render on screen before loading starts.
	await get_tree().process_frame
	if tok != _car_load_token or not is_inside_tree():
		return

	var ok := await GameState.preload_car_async(
		car_id,
		func(p: float) -> void:
			if tok == _car_load_token and is_inside_tree():
				_set_car_loading_progress(p, "正在加载 3D 车模 · %s" % short_name, accent),
		func() -> bool:
			return tok != _car_load_token or not is_inside_tree()
	)
	if tok != _car_load_token or not is_inside_tree():
		return
	if ok:
		_set_car_loading_progress(1.0, "3D 车模就绪 · %s" % short_name, accent)
		await get_tree().process_frame
		if tok != _car_load_token or not is_inside_tree():
			return
		_stage.show_car(car_id, accent)
		_car_loading_card.visible = false
	else:
		_car_loading_label.text = "车模加载失败：%s" % short_name


func _build_car_loading_indicator() -> void:
	_car_loading_card = PanelContainer.new()
	_car_loading_card.name = "CarLoadingIndicator"
	_car_loading_card.visible = false
	_car_loading_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_car_loading_card.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_car_loading_card.offset_left = -310.0
	_car_loading_card.offset_right = 40.0
	_car_loading_card.offset_top = -124.0
	_car_loading_card.offset_bottom = -56.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.045, 0.062, 0.10, 0.84)
	sb.border_color = Color(0.32, 0.44, 0.62, 0.58)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(10)
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 10.0
	sb.content_margin_bottom = 10.0
	_car_loading_card.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 6)
	_car_loading_card.add_child(vb)

	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(top_row)

	_car_loading_label = Label.new()
	_car_loading_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_car_loading_label.add_theme_font_size_override("font_size", 12)
	_car_loading_label.add_theme_color_override("font_color", Color(0.84, 0.90, 0.98, 0.95))
	top_row.add_child(_car_loading_label)

	_car_loading_pct = Label.new()
	_car_loading_pct.add_theme_font_size_override("font_size", 12)
	_car_loading_pct.add_theme_color_override("font_color", Color(0.96, 0.58, 0.24, 1.0))
	top_row.add_child(_car_loading_pct)

	_car_loading_bar = ProgressBar.new()
	_car_loading_bar.custom_minimum_size = Vector2(0, 7)
	_car_loading_bar.max_value = 100.0
	_car_loading_bar.show_percentage = false
	_car_loading_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(_car_loading_bar)

	$UI.add_child(_car_loading_card)


func _set_car_loading_progress(ratio: float, text: String, accent: Color) -> void:
	var clamped := clampf(ratio, 0.0, 1.0)
	_car_loading_label.text = text
	_car_loading_pct.text = "%d%%" % int(round(clamped * 100.0))
	_car_loading_pct.add_theme_color_override("font_color", accent.lerp(Color.WHITE, 0.35))
	_apply_bar_fill(_car_loading_bar, clamped, accent)


func _apply_badge_style(accent: Color) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(accent.r, accent.g, accent.b, 0.22)
	sb.border_color = Color(accent.r, accent.g, accent.b, 0.82)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 3.0
	sb.content_margin_bottom = 3.0
	_badge_panel.add_theme_stylebox_override("panel", sb)
	_badge_label.add_theme_color_override("font_color", accent.lerp(Color.WHITE, 0.48))


func _apply_bar_fill(bar: ProgressBar, value_norm: float, color: Color) -> void:
	bar.value = value_norm * 100.0
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(1.0, 1.0, 1.0, 0.12)
	bg.set_corner_radius_all(4)
	var fg := StyleBoxFlat.new()
	fg.bg_color = color
	fg.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
