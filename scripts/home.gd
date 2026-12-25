extends Control

var _stage: ShowroomStage
var _current_car: Dictionary = {}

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
	_stage = ShowroomStage.new()
	_stage.default_yaw_deg = 136.0
	_stage.default_pitch_deg = 13.0
	_stage.screen_shift_right = 0.55
	_stage.auto_rotate = true
	_stage.auto_rotate_speed_deg = 9.0
	_viewport.add_child(_stage)

	_bg_container.gui_input.connect(_stage.handle_input)
	_race_btn.pressed.connect(GameState.go_race)
	_roam_btn.pressed.connect(GameState.go_free_roam)
	_garage_btn.pressed.connect(GameState.go_garage)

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
	var accent: Color = _current_car["accent"] as Color
	_stage.show_car(str(_current_car["id"]), accent)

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
