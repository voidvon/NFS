extends Control

const BAR_SLATE_COLOR := Color(0.173, 0.208, 0.259, 1.0)
const BAR_SPEED_LEFT := Color(0.184, 0.243, 0.298, 1.0)
const BAR_SPEED_MID := Color(0.255, 0.510, 0.560, 1.0)
const BAR_SPEED_RIGHT := Color(0.376, 0.875, 0.839, 1.0)

var _stage: ShowroomStage
var _styles: Dictionary = {}
var _cards: Array[Dictionary] = []
var _cars: Array[Dictionary] = []
var _bar_values: Dictionary = {
	"speed": 0.85,
	"accel": 0.85,
	"handling": 0.85,
	"nitro": 0.85,
}
var _car_load_token: int = 0
var _car_loading_card: PanelContainer
var _car_loading_label: Label
var _car_loading_pct: Label
var _car_loading_bar: ProgressBar

var _sb_card_active: StyleBoxFlat
var _sb_card_idle: StyleBoxFlat
var _sb_card_idle_hover: StyleBoxFlat
var _sb_cta_primary: StyleBoxFlat
var _sb_cta_primary_hover: StyleBoxFlat
var _sb_cta_primary_pressed: StyleBoxFlat
var _sb_cta_secondary: StyleBoxFlat
var _sb_cta_secondary_hover: StyleBoxFlat
var _sb_cta_secondary_pressed: StyleBoxFlat

@onready var _viewport: SubViewport = $BackgroundViewport/SubViewport
@onready var _bg_container: SubViewportContainer = $BackgroundViewport
@onready var _back_btn: Button = $UI/TopBar/BackBtn
@onready var _count_label: Label = $UI/TopBar/HeaderBlock/CountLabel
@onready var _car_list: HBoxContainer = $UI/BottomStrip/Scroll/CarList
@onready var _badge_panel: PanelContainer = $UI/RightPanel/VBox/BadgeRow/BadgePanel
@onready var _badge_label: Label = $UI/RightPanel/VBox/BadgeRow/BadgePanel/BadgeLabel
@onready var _source_label: Label = $UI/RightPanel/VBox/BadgeRow/SourceLabel
@onready var _equip_tag: PanelContainer = $UI/RightPanel/VBox/BadgeRow/EquipTag
@onready var _equip_label: Label = $UI/RightPanel/VBox/BadgeRow/EquipTag/EquipLabel
@onready var _name_label: Label = $UI/RightPanel/VBox/NameLabel
@onready var _summary_label: Label = $UI/RightPanel/VBox/SummaryLabel
@onready var _stats_box: VBoxContainer = $UI/RightPanel/VBox/StatsBox
@onready var _speed_val: Label = _stats_box.get_node("SpeedRow/ValLabel") as Label
@onready var _speed_bar: Control = _stats_box.get_node("SpeedRow/Bar") as Control
@onready var _accel_bar: Control = _stats_box.get_node("AccelRow/Bar") as Control
@onready var _handling_bar: Control = _stats_box.get_node("HandlingRow/Bar") as Control
@onready var _nitro_bar: Control = _stats_box.get_node("NitroRow/Bar") as Control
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

	_init_styles()
	_setup_back_button()
	_setup_action_buttons()
	_wire_stat_bars()

	_bg_container.gui_input.connect(_stage.handle_input)
	_back_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_back()
			GameState.go_home()
	)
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

	_build_car_loading_indicator()
	AudioManager.play_music_mode("frontend")
	_cars = GameState.get_cars()
	_count_label.text = "MY GARAGE · 共 %d 辆已解锁车辆" % _cars.size()
	_build_car_cards()
	_select_index(GameState.get_selected_index())


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("game_pause"):
		AudioManager.play_ui_back()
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


func _init_styles() -> void:
	_styles = SlideMenuKit.create_style_bundle()
	_sb_card_active = SlideMenuKit.make_flat(
		SlideMenuKit.COLOR_CARD_BG, 4, 0, SlideMenuKit.COLOR_CYAN
	)
	_sb_card_idle = SlideMenuKit.make_flat(
		Color(0.082, 0.100, 0.132, 0.86), 1, 1, Color(1.0, 1.0, 1.0, 0.22)
	)
	_sb_card_idle_hover = SlideMenuKit.make_flat(
		Color(0.130, 0.158, 0.205, 0.94), 4, 1, SlideMenuKit.COLOR_CYAN
	)
	_sb_cta_primary = SlideMenuKit.make_flat(
		SlideMenuKit.COLOR_SLATE_DARK, 4, 0, SlideMenuKit.COLOR_CYAN
	)
	_sb_cta_primary_hover = SlideMenuKit.make_flat(
		Color(0.155, 0.192, 0.252, 1.0), 4, 0, SlideMenuKit.COLOR_CYAN
	)
	_sb_cta_primary_pressed = SlideMenuKit.make_flat(
		Color(0.080, 0.098, 0.130, 1.0), 4, 0, SlideMenuKit.COLOR_CYAN_MID
	)
	_sb_cta_secondary = SlideMenuKit.make_flat(
		Color(0.935, 0.942, 0.958, 1.0), 1, 1, Color(0.82, 0.84, 0.88, 1.0)
	)
	_sb_cta_secondary_hover = SlideMenuKit.make_flat(
		SlideMenuKit.COLOR_SLATE_DARK, 4, 0, SlideMenuKit.COLOR_CYAN
	)
	_sb_cta_secondary_pressed = SlideMenuKit.make_flat(
		Color(0.080, 0.098, 0.130, 1.0), 4, 0, SlideMenuKit.COLOR_CYAN_MID
	)


func _setup_back_button() -> void:
	SlideMenuKit.style_btn(
		_back_btn,
		_styles["card"] as StyleBox,
		_styles["card_hover"] as StyleBox,
		_styles["card_pressed"] as StyleBox
	)
	var icon := Control.new()
	icon.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	icon.offset_left = -12.0
	icon.offset_top = -12.0
	icon.offset_right = 12.0
	icon.offset_bottom = 12.0
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(
		func() -> void:
			var col := SlideMenuKit.COLOR_INK_ICON
			var cy := icon.size.y * 0.5
			icon.draw_line(Vector2(19.0, cy), Vector2(5.5, cy), col, 2.2, true)
			icon.draw_line(Vector2(11.5, cy - 5.5), Vector2(5.0, cy), col, 2.2, true)
			icon.draw_line(Vector2(11.5, cy + 5.5), Vector2(5.0, cy), col, 2.2, true)
	)
	_back_btn.add_child(icon)


func _setup_action_buttons() -> void:
	SlideMenuKit.style_btn(
		_race_btn, _sb_cta_primary, _sb_cta_primary_hover, _sb_cta_primary_pressed
	)
	SlideMenuKit.style_btn(
		_roam_btn, _sb_cta_secondary, _sb_cta_secondary_hover, _sb_cta_secondary_pressed
	)
	_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_SLATE_DARK, SlideMenuKit.COLOR_CYAN)


func _apply_pill_style(panel: PanelContainer, bg: Color, accent: Color) -> void:
	var sb := SlideMenuKit.make_flat(bg, 3, 0, accent)
	sb.content_margin_left = 8.0
	sb.content_margin_right = 8.0
	sb.content_margin_top = 3.0
	sb.content_margin_bottom = 3.0
	panel.add_theme_stylebox_override("panel", sb)


func _wire_stat_bars() -> void:
	_speed_bar.draw.connect(_draw_stat_bar.bind(_speed_bar, "speed", true))
	_accel_bar.draw.connect(_draw_stat_bar.bind(_accel_bar, "accel", false))
	_handling_bar.draw.connect(_draw_stat_bar.bind(_handling_bar, "handling", false))
	_nitro_bar.draw.connect(_draw_stat_bar.bind(_nitro_bar, "nitro", false))


func _draw_stat_bar(ctrl: Control, key: String, is_cyan_gradient: bool) -> void:
	var sz := ctrl.size
	if sz.x < 4.0 or sz.y < 4.0:
		return
	var bar_h := 7.0
	var y0 := (sz.y - bar_h) * 0.5
	ctrl.draw_rect(Rect2(0.0, y0, sz.x, bar_h), SlideMenuKit.COLOR_BAR_TRACK, true)

	var frac := clampf(float(_bar_values.get(key, 0.5)), 0.06, 1.0)
	var fill_w := maxf(sz.x * frac, bar_h)
	if not is_cyan_gradient:
		ctrl.draw_rect(Rect2(0.0, y0, fill_w, bar_h), BAR_SLATE_COLOR, true)
		return

	var segs := 28
	for i in range(segs):
		var t0 := float(i) / float(segs)
		var t1 := float(i + 1) / float(segs)
		var tm := (t0 + t1) * 0.5
		var c := (
			BAR_SPEED_LEFT.lerp(BAR_SPEED_MID, tm / 0.48)
			if tm < 0.48
			else BAR_SPEED_MID.lerp(BAR_SPEED_RIGHT, (tm - 0.48) / 0.52)
		)
		var x0 := t0 * fill_w
		ctrl.draw_rect(Rect2(x0, y0, minf(t1 * fill_w + 0.6, fill_w) - x0, bar_h), c, true)


func _build_car_cards() -> void:
	for c in _car_list.get_children():
		c.queue_free()
	_cards.clear()

	for i in range(_cars.size()):
		var car: Dictionary = _cars[i]
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(194, 84)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(_select_index.bind(i))

		var margin := SlideMenuKit.make_margin(15, 14, 11, 11)
		btn.add_child(margin)

		var vb := VBoxContainer.new()
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_theme_constant_override("separation", 6)
		margin.add_child(vb)

		var top_row := HBoxContainer.new()
		top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_row.add_theme_constant_override("separation", 6)
		vb.add_child(top_row)

		var badge_panel := PanelContainer.new()
		badge_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_row.add_child(badge_panel)

		var badge_lbl := SlideMenuKit.make_label(
			str(car["badge"]), SlideMenuKit.BODY_FONT, 10, Color.WHITE
		)
		badge_panel.add_child(badge_lbl)

		var spd_lbl := SlideMenuKit.make_label(
			"%d km/h" % int(car["top_speed_kmh"]),
			SlideMenuKit.BODY_FONT,
			10,
			SlideMenuKit.COLOR_INK_SUB
		)
		spd_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spd_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		top_row.add_child(spd_lbl)

		var bot_row := HBoxContainer.new()
		bot_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bot_row.add_theme_constant_override("separation", 6)
		vb.add_child(bot_row)

		var title := SlideMenuKit.make_label(
			str(car["short_name"]), SlideMenuKit.TITLE_FONT, 19, Color.WHITE
		)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		bot_row.add_child(title)

		var active_dot := ColorRect.new()
		active_dot.custom_minimum_size = Vector2(7.0, 7.0)
		active_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		active_dot.color = SlideMenuKit.COLOR_CYAN
		active_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bot_row.add_child(active_dot)

		_car_list.add_child(btn)
		(
			_cards
			. append(
				{
					"btn": btn,
					"badge_panel": badge_panel,
					"badge_lbl": badge_lbl,
					"spd_lbl": spd_lbl,
					"title": title,
					"dot": active_dot,
				}
			)
		)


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
	_apply_pill_style(_badge_panel, SlideMenuKit.COLOR_SLATE_DARK, accent)
	_source_label.text = str(car["source"])
	_name_label.text = str(car["name"])
	_summary_label.text = str(car["summary"])
	_speed_val.text = "%d km/h" % int(car["top_speed_kmh"])

	_bar_values["speed"] = float(car["speed_rating"])
	_bar_values["accel"] = float(car["accel"])
	_bar_values["handling"] = float(car["handling"])
	_bar_values["nitro"] = float(car["nitro"])
	_speed_bar.queue_redraw()
	_accel_bar.queue_redraw()
	_handling_bar.queue_redraw()
	_nitro_bar.queue_redraw()

	for i in range(_cards.size()):
		_style_car_card(_cards[i], _cars[i]["accent"] as Color, i == clamped)

	_load_car_async(car_id, short_name, accent)


func _load_car_async(car_id: String, short_name: String, accent: Color) -> void:
	_car_load_token += 1
	var tok := _car_load_token
	if GameState.is_car_cached(car_id):
		_car_loading_card.visible = false
		_equip_label.text = "已装备"
		_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_SLATE_DARK, SlideMenuKit.COLOR_CYAN)
		_status_label.text = "已装备 · 大厅 / 赛事 / 自由模式同步生效"
		_stage.show_car(car_id, accent)
		return

	_equip_label.text = "加载中"
	_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_CYAN_MID, SlideMenuKit.COLOR_CYAN)
	_status_label.text = "正在异步加载 3D 模型，可自由切换…"
	_set_car_loading_progress(0.0, "正在加载 3D 模型 · %s" % short_name)
	_car_loading_card.visible = true
	await get_tree().process_frame
	if tok != _car_load_token or not is_inside_tree():
		return

	var ok := await GameState.preload_car_async(
		car_id,
		func(p: float) -> void:
			if tok == _car_load_token and is_inside_tree():
				_set_car_loading_progress(p, "正在加载 3D 模型 · %s" % short_name),
		func() -> bool: return tok != _car_load_token or not is_inside_tree()
	)
	if tok != _car_load_token or not is_inside_tree():
		return
	if ok:
		_set_car_loading_progress(1.0, "模型就绪 · %s" % short_name)
		await get_tree().process_frame
		if tok != _car_load_token or not is_inside_tree():
			return
		_stage.show_car(car_id, accent)
		_car_loading_card.visible = false
		_equip_label.text = "已装备"
		_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_SLATE_DARK, SlideMenuKit.COLOR_CYAN)
		_status_label.text = "已装备 · 大厅 / 赛事 / 自由模式同步生效"
	else:
		_car_loading_label.text = "模型加载失败：%s" % short_name
		_equip_label.text = "失败"
		_status_label.text = "模型加载失败，请重试"


func _build_car_loading_indicator() -> void:
	_car_loading_card = PanelContainer.new()
	_car_loading_card.name = "CarLoadingIndicator"
	_car_loading_card.visible = false
	_car_loading_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_car_loading_card.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	_car_loading_card.offset_left = 44.0
	_car_loading_card.offset_right = 374.0
	_car_loading_card.offset_top = -196.0
	_car_loading_card.offset_bottom = -138.0
	var sb := SlideMenuKit.make_flat(SlideMenuKit.COLOR_CARD_BG, 4, 0, SlideMenuKit.COLOR_CYAN)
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

	_car_loading_label = SlideMenuKit.make_label(
		"", SlideMenuKit.BODY_FONT, 12, SlideMenuKit.COLOR_INK_DARK
	)
	_car_loading_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(_car_loading_label)

	_car_loading_pct = SlideMenuKit.make_label(
		"0%", SlideMenuKit.BODY_FONT, 12, SlideMenuKit.COLOR_CYAN_MID
	)
	top_row.add_child(_car_loading_pct)

	_car_loading_bar = ProgressBar.new()
	_car_loading_bar.custom_minimum_size = Vector2(0, 6)
	_car_loading_bar.max_value = 100.0
	_car_loading_bar.show_percentage = false
	_car_loading_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_car_loading_bar.add_theme_stylebox_override(
		"background", SlideMenuKit.make_flat(SlideMenuKit.COLOR_BAR_TRACK)
	)
	_car_loading_bar.add_theme_stylebox_override(
		"fill", SlideMenuKit.make_flat(SlideMenuKit.COLOR_CYAN)
	)
	vb.add_child(_car_loading_bar)

	$UI.add_child(_car_loading_card)


func _set_car_loading_progress(ratio: float, text: String) -> void:
	var clamped := clampf(ratio, 0.0, 1.0)
	_car_loading_label.text = text
	_car_loading_pct.text = "%d%%" % int(round(clamped * 100.0))
	_car_loading_bar.value = clamped * 100.0


func _style_car_card(entry: Dictionary, accent: Color, active: bool) -> void:
	var btn := entry["btn"] as Button
	var badge_panel := entry["badge_panel"] as PanelContainer
	var badge_lbl := entry["badge_lbl"] as Label
	var spd_lbl := entry["spd_lbl"] as Label
	var title := entry["title"] as Label
	var dot := entry["dot"] as ColorRect

	if active:
		SlideMenuKit.style_btn(
			btn,
			_sb_card_active,
			_styles["card_hover"] as StyleBox,
			_styles["card_pressed"] as StyleBox
		)
		_apply_pill_style(badge_panel, SlideMenuKit.COLOR_SLATE_DARK, accent)
		badge_lbl.add_theme_color_override("font_color", Color.WHITE)
		spd_lbl.add_theme_color_override("font_color", SlideMenuKit.COLOR_INK_SUB)
		title.add_theme_color_override("font_color", SlideMenuKit.COLOR_INK_DARK)
		dot.visible = true
	else:
		SlideMenuKit.style_btn(btn, _sb_card_idle, _sb_card_idle_hover, _sb_card_idle_hover)
		var idle_badge := SlideMenuKit.make_flat(Color(1.0, 1.0, 1.0, 0.10), 2, 0, accent)
		idle_badge.content_margin_left = 6.0
		idle_badge.content_margin_right = 6.0
		idle_badge.content_margin_top = 2.0
		idle_badge.content_margin_bottom = 2.0
		badge_panel.add_theme_stylebox_override("panel", idle_badge)
		badge_lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.96, 0.92))
		spd_lbl.add_theme_color_override("font_color", Color(0.70, 0.76, 0.85, 0.82))
		title.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0, 0.95))
		dot.visible = false
