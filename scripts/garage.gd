extends Control

var _stage: ShowroomStage
var _cards: Array[Button] = []
var _cars: Array[Dictionary] = []
var _car_load_token: int = 0
var _car_loading_card: PanelContainer
var _car_loading_label: Label
var _car_loading_pct: Label
var _car_loading_bar: ProgressBar

@onready var _viewport: SubViewport = $BackgroundViewport/SubViewport
@onready var _bg_container: SubViewportContainer = $BackgroundViewport
@onready var _back_btn: Button = $UI/TopBar/BackBtn
@onready var _count_label: Label = $UI/TopBar/CountLabel
@onready var _car_list: HBoxContainer = $UI/BottomBar/Scroll/CarList
@onready var _badge_label: Label = $UI/RightPanel/VBox/BadgeRow/BadgeLabel
@onready var _source_label: Label = $UI/RightPanel/VBox/BadgeRow/SourceLabel
@onready var _name_label: Label = $UI/RightPanel/VBox/NameLabel
@onready var _summary_label: Label = $UI/RightPanel/VBox/SummaryLabel
@onready var _speed_val: Label = $UI/RightPanel/VBox/SpeedRow/ValLabel
@onready var _speed_bar: ProgressBar = $UI/RightPanel/VBox/SpeedRow/Bar
@onready var _accel_bar: ProgressBar = $UI/RightPanel/VBox/AccelRow/Bar
@onready var _handling_bar: ProgressBar = $UI/RightPanel/VBox/HandlingRow/Bar
@onready var _nitro_bar: ProgressBar = $UI/RightPanel/VBox/NitroRow/Bar
@onready var _status_label: Label = $UI/RightPanel/VBox/StatusLabel
@onready var _race_btn: Button = $UI/RightPanel/VBox/ActionRow/RaceBtn
@onready var _roam_btn: Button = $UI/RightPanel/VBox/ActionRow/RoamBtn


func _ready() -> void:
	if OS.has_feature("android") or OS.has_feature("ios"):
		GameState.apply_mobile_viewport_scale(_viewport)
	_stage = ShowroomStage.new()
	_stage.default_yaw_deg = 142.0
	_stage.default_pitch_deg = 14.0
	_stage.screen_shift_right = 0.72
	_stage.auto_rotate = true
	_stage.auto_rotate_speed_deg = 12.0
	_viewport.add_child(_stage)

	_bg_container.gui_input.connect(_stage.handle_input)
	_back_btn.pressed.connect(func() -> void: AudioManager.play_ui_back(); GameState.go_home())
	_race_btn.pressed.connect(func() -> void: AudioManager.play_ui_click(); GameState.go_race_select())
	_roam_btn.pressed.connect(func() -> void: AudioManager.play_ui_click(); GameState.go_free_roam())

	_build_car_loading_indicator()
	AudioManager.play_music_mode("frontend")
	_cars = GameState.get_cars()
	_count_label.text = "共 %d 辆已解锁车辆" % _cars.size()
	_build_car_cards()
	_select_index(GameState.get_selected_index())


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("game_pause"):
		GameState.go_home()
	elif event.is_action_pressed("drive_reset"):
		_stage.reset_view()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		if k.keycode == KEY_LEFT:
			_select_index(GameState.get_selected_index() - 1)
		elif k.keycode == KEY_RIGHT:
			_select_index(GameState.get_selected_index() + 1)
		elif k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			GameState.go_home()


func _build_car_cards() -> void:
	for c in _car_list.get_children():
		c.queue_free()
	_cards.clear()

	for i in range(_cars.size()):
		var car: Dictionary = _cars[i]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(180, 74)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(_select_index.bind(i))

		var margin := MarginContainer.new()
		margin.set_anchors_preset(Control.PRESET_FULL_RECT)
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		margin.add_theme_constant_override("margin_left", 14)
		margin.add_theme_constant_override("margin_right", 12)
		margin.add_theme_constant_override("margin_top", 10)
		margin.add_theme_constant_override("margin_bottom", 10)
		btn.add_child(margin)

		var vb := VBoxContainer.new()
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_theme_constant_override("separation", 4)
		margin.add_child(vb)

		var top_row := HBoxContainer.new()
		top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_child(top_row)

		var badge := Label.new()
		badge.text = str(car["badge"])
		badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		badge.add_theme_font_size_override("font_size", 11)
		badge.add_theme_color_override(
			"font_color", (car["accent"] as Color).lerp(Color.WHITE, 0.4)
		)
		top_row.add_child(badge)

		var src := Label.new()
		src.text = str(car["source"])
		src.add_theme_font_size_override("font_size", 10)
		src.add_theme_color_override("font_color", Color(0.65, 0.72, 0.84, 0.82))
		top_row.add_child(src)

		var title := Label.new()
		title.text = str(car["short_name"])
		title.add_theme_font_size_override("font_size", 16)
		title.add_theme_color_override("font_color", Color(0.96, 0.98, 1.0, 1.0))
		vb.add_child(title)

		_car_list.add_child(btn)
		_cards.append(btn)


func _select_index(index: int) -> void:
	if _cars.is_empty():
		return
	var clamped := posmod(index, _cars.size())
	var car: Dictionary = _cars[clamped]
	var car_id := str(car["id"])
	if car_id != GameState.selected_car_id:
		AudioManager.play_ui_swipe()
	GameState.select_car(car_id)

	var accent: Color = car["accent"] as Color
	var short_name := str(car["short_name"])
	_stage.set_accent_color(accent)
	_badge_label.text = str(car["badge"])
	_badge_label.add_theme_color_override("font_color", accent.lerp(Color.WHITE, 0.45))
	_source_label.text = str(car["source"])
	_name_label.text = str(car["name"])
	_summary_label.text = str(car["summary"])
	_speed_val.text = "%d km/h" % int(car["top_speed_kmh"])

	_style_bar(_speed_bar, float(car["speed_rating"]), accent)
	_style_bar(_accel_bar, float(car["accel"]), Color(0.28, 0.78, 1.0, 1.0))
	_style_bar(_handling_bar, float(car["handling"]), Color(0.32, 0.88, 0.65, 1.0))
	_style_bar(_nitro_bar, float(car["nitro"]), Color(0.98, 0.68, 0.22, 1.0))

	for i in range(_cards.size()):
		_style_card(_cards[i], _cars[i]["accent"] as Color, i == clamped)

	_load_car_async(car_id, short_name, accent)


func _load_car_async(car_id: String, short_name: String, accent: Color) -> void:
	_car_load_token += 1
	var tok := _car_load_token
	if GameState.is_car_cached(car_id):
		_car_loading_card.visible = false
		_status_label.text = "当前已装备此车辆（大厅 / 赛事 / 自由模式生效）"
		_stage.show_car(car_id, accent)
		return

	_status_label.text = "正在异步加载 3D 模型，UI 仍可自由切换…"
	_set_car_loading_progress(0.0, "正在加载 3D 模型 · %s" % short_name, accent)
	_car_loading_card.visible = true
	await get_tree().process_frame
	if tok != _car_load_token or not is_inside_tree():
		return

	var ok := await GameState.preload_car_async(
		car_id,
		func(p: float) -> void:
			if tok == _car_load_token and is_inside_tree():
				_set_car_loading_progress(p, "正在加载 3D 模型 · %s" % short_name, accent),
		func() -> bool:
			return tok != _car_load_token or not is_inside_tree()
	)
	if tok != _car_load_token or not is_inside_tree():
		return
	if ok:
		_set_car_loading_progress(1.0, "模型就绪 · %s" % short_name, accent)
		await get_tree().process_frame
		if tok != _car_load_token or not is_inside_tree():
			return
		_stage.show_car(car_id, accent)
		_car_loading_card.visible = false
		_status_label.text = "当前已装备此车辆（大厅 / 赛事 / 自由模式生效）"
	else:
		_car_loading_label.text = "模型加载失败：%s" % short_name
		_status_label.text = "模型加载失败，请重试"


func _build_car_loading_indicator() -> void:
	_car_loading_card = PanelContainer.new()
	_car_loading_card.name = "CarLoadingIndicator"
	_car_loading_card.visible = false
	_car_loading_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_car_loading_card.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_car_loading_card.offset_left = -350.0
	_car_loading_card.offset_right = 0.0
	_car_loading_card.offset_top = -208.0
	_car_loading_card.offset_bottom = -140.0
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.045, 0.062, 0.10, 0.86)
	sb.border_color = Color(0.32, 0.44, 0.62, 0.60)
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
	_style_bar(_car_loading_bar, clamped, accent)


func _style_card(btn: Button, accent: Color, active: bool) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = (
		Color(accent.r * 0.25, accent.g * 0.25, accent.b * 0.25, 0.94)
		if active
		else Color(0.08, 0.10, 0.145, 0.84)
	)
	sb.border_color = accent if active else Color(0.28, 0.34, 0.46, 0.65)
	sb.border_width_left = 4 if active else 2
	sb.border_width_top = 2 if active else 1
	sb.border_width_right = 2 if active else 1
	sb.border_width_bottom = 2 if active else 1
	sb.set_corner_radius_all(10)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = sb.bg_color.lightened(0.08)
	btn.add_theme_stylebox_override("normal", sb)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", hover)


func _style_bar(bar: ProgressBar, value_norm: float, color: Color) -> void:
	bar.value = value_norm * 100.0
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(1.0, 1.0, 1.0, 0.12)
	bg.set_corner_radius_all(4)
	var fg := StyleBoxFlat.new()
	fg.bg_color = color
	fg.set_corner_radius_all(4)
	bar.add_theme_stylebox_override("background", bg)
	bar.add_theme_stylebox_override("fill", fg)
