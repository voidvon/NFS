extends Control

const TITLE_FONT: Font = preload("res://resources/lobby_title_font.tres")
const BODY_FONT: Font = preload("res://resources/racing_font.tres")

# Exact reference palette sampled from design mockup
const BAR_TRACK_COLOR := Color(0.886, 0.882, 0.894, 1.0)
const BAR_SLATE_COLOR := Color(0.176, 0.204, 0.255, 1.0)
const BAR_SPEED_LEFT := Color(0.184, 0.243, 0.298, 1.0)
const BAR_SPEED_MID := Color(0.255, 0.510, 0.560, 1.0)
const BAR_SPEED_RIGHT := Color(0.376, 0.875, 0.839, 1.0)

var _stage: ShowroomStage
var _current_car: Dictionary = {}
var _car_load_token: int = 0
var _car_loading_card: PanelContainer
var _car_loading_label: Label
var _car_loading_pct: Label
var _car_loading_bar: ProgressBar

var _bar_values: Dictionary = {
	"speed": 0.72,
	"accel": 0.68,
	"handling": 0.64,
	"nitro": 0.58,
}

# Settings modal state
var _settings_modal: Control
var _settings_open: bool = false
var _set_tilt_btn: Button
var _set_keys_btn: Button
var _set_sens_row: HBoxContainer
var _set_sens_slider: HSlider
var _set_sens_val: Label
var _set_fps_btn: Button
var _set_tod_btn: Button
var _set_music_btn: Button
var _set_audio_btn: Button

@onready var _viewport: SubViewport = $BackgroundViewport/SubViewport
@onready var _bg_container: SubViewportContainer = $BackgroundViewport
@onready var _car_name_label: Label = $UI/CarSpecCard/VBox/CarNameLabel
@onready var _bar_speed: Control = $UI/CarSpecCard/VBox/StatsBox/SpeedRow/BarCanvas
@onready var _bar_accel: Control = $UI/CarSpecCard/VBox/StatsBox/AccelRow/BarCanvas
@onready var _bar_handling: Control = $UI/CarSpecCard/VBox/StatsBox/HandlingRow/BarCanvas
@onready var _bar_nitro: Control = $UI/CarSpecCard/VBox/StatsBox/NitroRow/BarCanvas
@onready var _race_btn: Button = $UI/LeftColumn/MenuCards/RaceBtn
@onready var _roam_btn: Button = $UI/LeftColumn/MenuCards/FreeRoamBtn
@onready var _garage_btn: Button = $UI/LeftColumn/MenuCards/GarageBtn
@onready var _settings_btn: Button = $UI/SettingsBtn
@onready var _gear_icon: TextureRect = $UI/SettingsBtn/GearIcon


func _ready() -> void:
	if OS.has_feature("android") or OS.has_feature("ios"):
		GameState.apply_mobile_viewport_scale(_viewport)

	_stage = ShowroomStage.new()
	_stage.default_yaw_deg = -128.0
	_stage.default_pitch_deg = 13.0
	_stage.default_distance = 6.3
	_stage.screen_shift_right = -0.88
	_stage.auto_rotate = false
	_stage.subtle_camera_drift = true
	_viewport.add_child(_stage)

	_bg_container.gui_input.connect(_stage.handle_input)
	_race_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.go_race_select()
	)
	_roam_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.go_free_roam()
	)
	_garage_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.go_garage()
	)
	_settings_btn.pressed.connect(_toggle_settings_modal)

	_wire_card_hover(_race_btn)
	_wire_card_hover(_roam_btn)
	_wire_card_hover(_garage_btn)
	_wire_gear_hover()
	_wire_stat_bars()

	_build_car_loading_indicator()
	_build_settings_modal()
	if not GameState.mobile_controls_changed.is_connected(_refresh_settings_ui):
		GameState.mobile_controls_changed.connect(_refresh_settings_ui)

	AudioManager.play_music_mode("frontend")
	_refresh_selected_car()


func _exit_tree() -> void:
	if GameState.mobile_controls_changed.is_connected(_refresh_settings_ui):
		GameState.mobile_controls_changed.disconnect(_refresh_settings_ui)


func _unhandled_input(event: InputEvent) -> void:
	if _settings_open:
		if event.is_action_pressed("game_pause"):
			_set_settings_open(false)
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("drive_reset"):
		_stage.reset_view()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
				GameState.go_race_select()
			elif k.keycode == KEY_G:
				GameState.go_garage()
			elif k.keycode == KEY_F:
				GameState.go_free_roam()


func _wire_card_hover(btn: Button) -> void:
	var arrow := btn.get_node_or_null("Margin/VBox/BottomRow/ArrowWrap/ArrowRect") as Control
	if arrow == null:
		return
	btn.mouse_entered.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(arrow, "position:x", 10.0, 0.16)
	)
	btn.mouse_exited.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(arrow, "position:x", 6.0, 0.16)
	)


func _wire_gear_hover() -> void:
	_settings_btn.mouse_entered.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_gear_icon, "rotation_degrees", 35.0, 0.22)
	)
	_settings_btn.mouse_exited.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_gear_icon, "rotation_degrees", 0.0, 0.22)
	)


func _wire_stat_bars() -> void:
	_bar_speed.draw.connect(_draw_stat_bar.bind(_bar_speed, "speed", true))
	_bar_accel.draw.connect(_draw_stat_bar.bind(_bar_accel, "accel", false))
	_bar_handling.draw.connect(_draw_stat_bar.bind(_bar_handling, "handling", false))
	_bar_nitro.draw.connect(_draw_stat_bar.bind(_bar_nitro, "nitro", false))


func _draw_stat_bar(ctrl: Control, key: String, is_cyan_gradient: bool) -> void:
	var sz := ctrl.size
	if sz.x < 4.0 or sz.y < 4.0:
		return
	var bar_h := 7.0
	var radius := bar_h * 0.5
	var y0 := (sz.y - bar_h) * 0.5
	var cy := sz.y * 0.5

	# Full capsule track (light neutral grey matching reference)
	_draw_capsule(ctrl, 0.0, y0, sz.x, bar_h, BAR_TRACK_COLOR)

	var frac := clampf(float(_bar_values.get(key, 0.5)), 0.06, 1.0)
	var fill_w := maxf(sz.x * frac, bar_h)
	if not is_cyan_gradient:
		_draw_capsule(ctrl, 0.0, y0, fill_w, bar_h, BAR_SLATE_COLOR)
		return

	# Smooth dark-slate to vibrant-cyan gradient capsule for "极速" bar
	var segs := 28
	var inner_start := radius
	var inner_end := maxf(fill_w - radius, radius)
	var span := maxf(inner_end - inner_start, 0.001)
	ctrl.draw_circle(Vector2(radius, cy), radius, BAR_SPEED_LEFT)
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var tm := (t0 + t1) * 0.5
		var c := _sample_speed_gradient(tm)
		var x0 := inner_start + t0 * span
		var x1 := inner_start + t1 * span + 0.6
		ctrl.draw_rect(Rect2(x0, y0, x1 - x0, bar_h), c, true)
	ctrl.draw_circle(Vector2(inner_end, cy), radius, BAR_SPEED_RIGHT)


func _sample_speed_gradient(t: float) -> Color:
	if t < 0.48:
		return BAR_SPEED_LEFT.lerp(BAR_SPEED_MID, t / 0.48)
	return BAR_SPEED_MID.lerp(BAR_SPEED_RIGHT, (t - 0.48) / 0.52)


func _draw_capsule(ctrl: Control, x: float, y: float, w: float, h: float, col: Color) -> void:
	var r := minf(h * 0.5, w * 0.5)
	var cy := y + h * 0.5
	ctrl.draw_circle(Vector2(x + r, cy), r, col)
	if w > r * 2.0:
		ctrl.draw_rect(Rect2(x + r, y, w - r * 2.0, h), col, true)
		ctrl.draw_circle(Vector2(x + w - r, cy), r, col)


func _format_lobby_car_name(car: Dictionary) -> String:
	var cid := str(car.get("id", ""))
	const DISPLAY_NAMES := {
		"AMG_GT_BLACK_SERIES": "AMG GT Black Series",
		"BMWM3GTRE46": "宝马 M3 GTR E46",
		"BMWM3GTR": "宝马 M3 GTR",
		"911GT2": "保时捷 911 GT2",
		"911TURBO": "保时捷 911 Turbo S",
		"997S": "保时捷 911 Carrera S",
	}
	if DISPLAY_NAMES.has(cid):
		return str(DISPLAY_NAMES[cid])
	return str(car.get("short_name", car.get("name", cid)))


func _refresh_selected_car() -> void:
	_current_car = GameState.get_selected_car()
	if _current_car.is_empty():
		return
	var car_id := str(_current_car["id"])
	var accent: Color = _current_car["accent"] as Color
	_stage.set_accent_color(accent)

	var display_name := _format_lobby_car_name(_current_car)
	_car_name_label.text = display_name
	var title_sz := 21 if display_name.length() <= 14 else 18
	_car_name_label.add_theme_font_size_override("font_size", title_sz)

	# Map ratings cleanly so bars leave tasteful track headroom matching the reference mockup
	var target_speed := clampf(float(_current_car["speed_rating"]) * 0.78, 0.25, 0.94)
	var target_accel := clampf(float(_current_car["accel"]) * 0.80, 0.25, 0.94)
	var target_handling := clampf(float(_current_car["handling"]) * 0.76, 0.25, 0.94)
	var target_nitro := clampf(float(_current_car["nitro"]) * 0.70, 0.25, 0.94)

	_bar_values["speed"] = target_speed
	_bar_values["accel"] = target_accel
	_bar_values["handling"] = target_handling
	_bar_values["nitro"] = target_nitro
	_queue_redraw_bars()

	_load_selected_car_async(car_id, str(_current_car["short_name"]), accent)


func _queue_redraw_bars() -> void:
	_bar_speed.queue_redraw()
	_bar_accel.queue_redraw()
	_bar_handling.queue_redraw()
	_bar_nitro.queue_redraw()


func _load_selected_car_async(car_id: String, short_name: String, accent: Color) -> void:
	_car_load_token += 1
	var tok := _car_load_token
	if GameState.is_car_cached(car_id):
		_car_loading_card.visible = false
		_stage.show_car(car_id, accent)
		return

	_set_car_loading_progress(0.0, "正在加载 3D 车模 · %s" % short_name)
	_car_loading_card.visible = true
	await get_tree().process_frame
	if tok != _car_load_token or not is_inside_tree():
		return

	var ok := await GameState.preload_car_async(
		car_id,
		func(p: float) -> void:
			if tok == _car_load_token and is_inside_tree():
				_set_car_loading_progress(p, "正在加载 3D 车模 · %s" % short_name),
		func() -> bool: return tok != _car_load_token or not is_inside_tree()
	)
	if tok != _car_load_token or not is_inside_tree():
		return
	if ok:
		_set_car_loading_progress(1.0, "3D 车模就绪 · %s" % short_name)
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
	_car_loading_card.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_car_loading_card.offset_left = -336.0
	_car_loading_card.offset_right = -72.0
	_car_loading_card.offset_top = -104.0
	_car_loading_card.offset_bottom = -44.0

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 1.0, 1.0, 0.985)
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
	_car_loading_label.add_theme_font_override("font", BODY_FONT)
	_car_loading_label.add_theme_font_size_override("font_size", 12)
	_car_loading_label.add_theme_color_override("font_color", Color(0.14, 0.16, 0.21, 0.96))
	top_row.add_child(_car_loading_label)

	_car_loading_pct = Label.new()
	_car_loading_pct.add_theme_font_override("font", BODY_FONT)
	_car_loading_pct.add_theme_font_size_override("font_size", 12)
	_car_loading_pct.add_theme_color_override("font_color", BAR_SPEED_MID)
	top_row.add_child(_car_loading_pct)

	_car_loading_bar = ProgressBar.new()
	_car_loading_bar.custom_minimum_size = Vector2(0, 6)
	_car_loading_bar.max_value = 100.0
	_car_loading_bar.show_percentage = false
	_car_loading_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = BAR_TRACK_COLOR
	bg.set_corner_radius_all(3)
	var fg := StyleBoxFlat.new()
	fg.bg_color = BAR_SPEED_RIGHT
	fg.set_corner_radius_all(3)
	_car_loading_bar.add_theme_stylebox_override("background", bg)
	_car_loading_bar.add_theme_stylebox_override("fill", fg)
	vb.add_child(_car_loading_bar)

	$UI.add_child(_car_loading_card)


func _set_car_loading_progress(ratio: float, text: String) -> void:
	var clamped := clampf(ratio, 0.0, 1.0)
	_car_loading_label.text = text
	_car_loading_pct.text = "%d%%" % int(round(clamped * 100.0))
	_car_loading_bar.value = clamped * 100.0


func _toggle_settings_modal() -> void:
	_set_settings_open(not _settings_open)


func _set_settings_open(open: bool) -> void:
	_settings_open = open
	if open:
		_refresh_settings_ui()
		AudioManager.play_ui_click()
	else:
		AudioManager.play_ui_back()
	if _settings_modal != null:
		_settings_modal.visible = open


func _build_settings_modal() -> void:
	_settings_modal = Control.new()
	_settings_modal.name = "LobbySettingsModal"
	_settings_modal.set_anchors_preset(Control.PRESET_FULL_RECT)
	_settings_modal.visible = false
	$UI.add_child(_settings_modal)

	var dimmer := ColorRect.new()
	dimmer.set_anchors_preset(Control.PRESET_FULL_RECT)
	dimmer.color = Color(0.05, 0.06, 0.08, 0.56)
	dimmer.gui_input.connect(
		func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
				_set_settings_open(false)
	)
	_settings_modal.add_child(dimmer)

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_settings_modal.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(400, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 1.0, 1.0, 0.99)
	sb.content_margin_left = 24.0
	sb.content_margin_right = 24.0
	sb.content_margin_top = 20.0
	sb.content_margin_bottom = 20.0
	card.add_theme_stylebox_override("panel", sb)
	center.add_child(card)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	card.add_child(vb)

	var header := HBoxContainer.new()
	vb.add_child(header)

	var title := Label.new()
	title.text = "游戏设置"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_override("font", TITLE_FONT)
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", Color(0.067, 0.075, 0.094, 1.0))
	header.add_child(title)

	var close_btn := _make_modal_btn("关闭", false, 32)
	close_btn.custom_minimum_size = Vector2(68, 32)
	close_btn.pressed.connect(func() -> void: _set_settings_open(false))
	header.add_child(close_btn)

	# Control mode
	var mode_lbl := Label.new()
	mode_lbl.text = "移动端操控方式"
	mode_lbl.add_theme_font_override("font", BODY_FONT)
	mode_lbl.add_theme_font_size_override("font_size", 13)
	mode_lbl.add_theme_color_override("font_color", Color(0.32, 0.36, 0.42, 1.0))
	vb.add_child(mode_lbl)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 10)
	vb.add_child(mode_row)

	_set_tilt_btn = _make_modal_btn("重力感应", false, 38)
	_set_tilt_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_tilt_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_mobile_control_mode(GameState.CONTROL_MODE_TILT)
	)
	mode_row.add_child(_set_tilt_btn)

	_set_keys_btn = _make_modal_btn("屏幕按键", false, 38)
	_set_keys_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_keys_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_mobile_control_mode(GameState.CONTROL_MODE_BUTTONS)
	)
	mode_row.add_child(_set_keys_btn)

	_set_sens_row = HBoxContainer.new()
	_set_sens_row.add_theme_constant_override("separation", 10)
	vb.add_child(_set_sens_row)

	var sens_lbl := Label.new()
	sens_lbl.text = "倾斜灵敏度"
	sens_lbl.add_theme_font_override("font", BODY_FONT)
	sens_lbl.add_theme_font_size_override("font_size", 13)
	sens_lbl.add_theme_color_override("font_color", Color(0.20, 0.24, 0.30, 1.0))
	_set_sens_row.add_child(sens_lbl)

	_set_sens_slider = HSlider.new()
	_set_sens_slider.min_value = 0.5
	_set_sens_slider.max_value = 1.5
	_set_sens_slider.step = 0.05
	_set_sens_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_sens_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_set_sens_slider.value_changed.connect(
		func(v: float) -> void: GameState.set_tilt_sensitivity(v)
	)
	_set_sens_row.add_child(_set_sens_slider)

	_set_sens_val = Label.new()
	_set_sens_val.custom_minimum_size = Vector2(44, 0)
	_set_sens_val.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_set_sens_val.add_theme_font_override("font", BODY_FONT)
	_set_sens_val.add_theme_font_size_override("font_size", 13)
	_set_sens_val.add_theme_color_override("font_color", Color(0.14, 0.18, 0.24, 1.0))
	_set_sens_row.add_child(_set_sens_val)

	# Display & Audio toggles
	var opt_lbl := Label.new()
	opt_lbl.text = "画面与音频"
	opt_lbl.add_theme_font_override("font", BODY_FONT)
	opt_lbl.add_theme_font_size_override("font_size", 13)
	opt_lbl.add_theme_color_override("font_color", Color(0.32, 0.36, 0.42, 1.0))
	vb.add_child(opt_lbl)

	var opt_row := HBoxContainer.new()
	opt_row.add_theme_constant_override("separation", 8)
	vb.add_child(opt_row)

	_set_fps_btn = _make_modal_btn("帧率显示: 关", false, 36)
	_set_fps_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_fps_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.set_fps_overlay_visible(not GameState.show_fps_overlay)
	)
	opt_row.add_child(_set_fps_btn)

	_set_tod_btn = _make_modal_btn("动态昼夜", false, 36)
	_set_tod_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_tod_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			GameState.cycle_time_of_day()
	)
	opt_row.add_child(_set_tod_btn)

	_set_music_btn = _make_modal_btn("音乐: 开", false, 36)
	_set_music_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_music_btn.pressed.connect(
		func() -> void:
			var idx := AudioServer.get_bus_index("Music")
			if idx >= 0:
				AudioServer.set_bus_mute(idx, not AudioServer.is_bus_mute(idx))
			AudioManager.play_ui_click()
			_refresh_settings_ui()
	)
	opt_row.add_child(_set_music_btn)

	_set_audio_btn = _make_modal_btn("总音频: 开", false, 36)
	_set_audio_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_set_audio_btn.pressed.connect(
		func() -> void:
			var idx := AudioServer.get_bus_index("Master")
			if idx >= 0:
				AudioServer.set_bus_mute(idx, not AudioServer.is_bus_mute(idx))
			_refresh_settings_ui()
	)
	opt_row.add_child(_set_audio_btn)

	var hint := Label.new()
	hint.text = "快捷键：Enter 赛事 · F 自由模式 · G 车库 · N 切换时段(白天/日落/夜间/动态) · R 复位视角"
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.add_theme_font_override("font", BODY_FONT)
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", Color(0.45, 0.49, 0.56, 1.0))
	vb.add_child(hint)


func _refresh_settings_ui() -> void:
	if _set_tilt_btn == null:
		return
	var is_tilt := GameState.mobile_control_mode == GameState.CONTROL_MODE_TILT
	_style_modal_btn(_set_tilt_btn, is_tilt)
	_style_modal_btn(_set_keys_btn, not is_tilt)
	_set_sens_row.visible = is_tilt
	_set_sens_slider.set_value_no_signal(GameState.tilt_sensitivity)
	_set_sens_val.text = "%d%%" % int(roundf(GameState.tilt_sensitivity * 100.0))

	_set_fps_btn.text = "帧率: 开" if GameState.show_fps_overlay else "帧率: 关"
	_style_modal_btn(_set_fps_btn, GameState.show_fps_overlay)

	_set_tod_btn.text = GameState.get_time_mode_label()
	_style_modal_btn(_set_tod_btn, GameState.time_of_day != GameState.TIME_MODE_DAY)

	var music_idx := AudioServer.get_bus_index("Music")
	var music_on := music_idx < 0 or not AudioServer.is_bus_mute(music_idx)
	_set_music_btn.text = "音乐: 开" if music_on else "音乐: 关"
	_style_modal_btn(_set_music_btn, music_on)

	var master_idx := AudioServer.get_bus_index("Master")
	var master_on := master_idx < 0 or not AudioServer.is_bus_mute(master_idx)
	_set_audio_btn.text = "音频: 开" if master_on else "音频: 关"
	_style_modal_btn(_set_audio_btn, master_on)


func _make_modal_btn(label: String, active: bool, min_h: int = 36) -> Button:
	var b := Button.new()
	b.text = label
	b.custom_minimum_size = Vector2(0, min_h)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_override("font", BODY_FONT)
	b.add_theme_font_size_override("font_size", 13)
	_style_modal_btn(b, active)
	return b


func _style_modal_btn(b: Button, active: bool) -> void:
	var sb := StyleBoxFlat.new()
	sb.set_corner_radius_all(8)
	sb.bg_color = BAR_SLATE_COLOR if active else Color(0.93, 0.94, 0.96, 1.0)
	var hover := sb.duplicate() as StyleBoxFlat
	hover.bg_color = sb.bg_color.lightened(0.08) if active else Color(0.87, 0.89, 0.92, 1.0)
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", hover)
	var fg := Color.WHITE if active else Color(0.16, 0.19, 0.24, 1.0)
	b.add_theme_color_override("font_color", fg)
	b.add_theme_color_override("font_hover_color", fg)
	b.add_theme_color_override("font_pressed_color", fg)
