class_name GarageScreen
extends Control

signal opened
signal closing
signal closed
signal car_selection_changed(car_id: String)
signal race_select_requested

# Shared hero close-up camera preset for Garage (sweeps smoothly across the car's nose from Home)
const CLOSEUP_YAW_DEG := 148.0
const CLOSEUP_PITCH_DEG := 9.6
const CLOSEUP_DIST_SCALE := 0.83
const CLOSEUP_SHIFT_RIGHT := 0.88
const CLOSEUP_SHIFT_UP := -0.14
const CLOSEUP_FOV_DEG := 35.0

const BAR_SLATE_COLOR := Color(0.173, 0.208, 0.259, 1.0)
const BAR_SPEED_LEFT := Color(0.184, 0.243, 0.298, 1.0)
const BAR_SPEED_MID := Color(0.255, 0.510, 0.560, 1.0)
const BAR_SPEED_RIGHT := Color(0.376, 0.875, 0.839, 1.0)

const TOP_BAR_OFF_X := -680.0
const RIGHT_PANEL_OFF_X := 610.0
const BOTTOM_STRIP_OFF_Y := 200.0
const RaceSelectScreenScript = preload("res://scripts/race_select.gd")
const UiMotionFxScript = preload("res://scripts/ui_motion_fx.gd")

@export var overlay_mode: bool = false

var _stage: ShowroomStage
var _shared_stage: ShowroomStage = null
var _is_open: bool = false
var _sub_overlay_active: bool = false
var _is_launching_free_roam: bool = false
var _is_exiting_to_home: bool = false
var _styles: Dictionary = {}
var _cards: Array[Dictionary] = []
var _cars: Array[Dictionary] = []
var _bar_values: Dictionary = {
	"speed": 0.85,
	"accel": 0.85,
	"handling": 0.85,
	"nitro": 0.85,
}
var _bar_display_values: Dictionary = {
	"speed": 0.06,
	"accel": 0.06,
	"handling": 0.06,
	"nitro": 0.06,
}
var _bar_prev_values: Dictionary = {
	"speed": 0.85,
	"accel": 0.85,
	"handling": 0.85,
	"nitro": 0.85,
}
var _bar_delta_flash: float = 0.0
var _stat_anim_tween: Tween = null
var _spec_switch_tween: Tween = null
var _scroll_tween: Tween = null
var _displayed_top_speed: float = 325.0
var _fx_elapsed: float = 0.0
var _selected_card_idx: int = -1
var _current_accent_color: Color = UiMotionFxScript.COLOR_CYAN
var _garage_fx_canvas: Control
var _header_accent_fx: Control
var _right_panel_fx: Control
var _right_panel_sheen: UiMotionFxScript.CardSheenOverlay
var _back_arrow_offset_x: float = 0.0
var _back_icon: Control
var _is_hud_animating: bool = false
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

var _race_select_overlay: RaceSelectScreenScript
var _garage_ui_tween: Tween = null
var _top_bar_anchor: Control
var _right_panel_anchor: Control
var _bottom_strip_anchor: Control

@onready var _bg_container: Control = $BackgroundViewport
@onready var _top_bar: Control = $UI/TopBar
@onready var _right_panel: Control = $UI/RightPanel
@onready var _bottom_strip: Control = $UI/BottomStrip
@onready var _back_btn: Button = $UI/TopBar/BackBtn
@onready var _header_block: VBoxContainer = $UI/TopBar/HeaderBlock
@onready var _accent_rule: ColorRect = $UI/TopBar/HeaderBlock/AccentRule
@onready var _count_label: Label = $UI/TopBar/HeaderBlock/CountLabel
@onready var _car_scroll: ScrollContainer = $UI/BottomStrip/Scroll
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


func set_shared_stage(stage: ShowroomStage) -> void:
	_shared_stage = stage
	if overlay_mode:
		_stage = stage


func is_open() -> bool:
	return _is_open


func is_launching_free_roam() -> bool:
	return _is_launching_free_roam


func _ready() -> void:
	if overlay_mode:
		name = "GarageOverlay"
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_bg_container.visible = false
		_bg_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_stage = _shared_stage
	else:
		GameState.apply_graphics_settings_to_viewport(get_viewport(), true)
		_stage = ShowroomStage.new()
		_stage.default_yaw_deg = CLOSEUP_YAW_DEG
		_stage.default_pitch_deg = CLOSEUP_PITCH_DEG
		_stage.default_distance_scale = CLOSEUP_DIST_SCALE
		_stage.screen_shift_right = CLOSEUP_SHIFT_RIGHT
		_stage.screen_shift_up = CLOSEUP_SHIFT_UP
		_stage.default_fov = CLOSEUP_FOV_DEG
		_stage.auto_rotate = false
		_stage.subtle_camera_drift = true
		add_child(_stage)
		_bg_container.gui_input.connect(
			func(ev: InputEvent) -> void:
				if not _is_launching_free_roam:
					_stage.handle_input(ev)
		)

	_init_styles()
	_setup_back_button()
	_setup_action_buttons()
	_wire_stat_bars()
	_setup_garage_slide_anchors()
	_setup_kinetic_fx()

	_back_btn.pressed.connect(
		func() -> void:
			if _is_blocked_by_sub_overlay():
				return
			AudioManager.play_ui_back()
			if overlay_mode:
				close()
			else:
				_exit_standalone_to_home()
	)
	_race_btn.pressed.connect(
		func() -> void:
			if _is_blocked_by_sub_overlay():
				return
			AudioManager.play_ui_click()
			if overlay_mode:
				race_select_requested.emit()
			else:
				open_race_select()
	)
	_roam_btn.pressed.connect(
		func() -> void:
			if _is_blocked_by_sub_overlay() or _is_launching_free_roam:
				return
			AudioManager.play_ui_click()
			_launch_free_roam()
	)

	_build_car_loading_indicator()
	if not overlay_mode:
		_build_race_select_overlay()
		AudioManager.play_music_mode("frontend")

	_cars = GameState.get_garage_cars()
	_count_label.text = "MY GARAGE · 共 %d 辆已解锁车辆" % _cars.size()
	_build_car_cards()

	if overlay_mode:
		_is_open = false
		visible = false
		_set_offscreen_state()
		_sync_ui_to_index(GameState.get_selected_index(), false, false, false)
		set_process(false)
	else:
		_is_open = true
		visible = true
		_select_index(GameState.get_selected_index(), false)
		_animate_stat_bars(true, false)
		set_process(true)


func _update_process_state() -> void:
	set_process((_is_open and not _sub_overlay_active) or _is_hud_animating)


func _process(delta: float) -> void:
	if not _is_open and not _is_hud_animating:
		set_process(false)
		return
	_fx_elapsed += delta
	if _header_accent_fx != null and _top_bar_anchor != null and _top_bar_anchor.modulate.a > 0.01:
		_header_accent_fx.queue_redraw()
	if _right_panel_fx != null and _right_panel_anchor != null and _right_panel_anchor.modulate.a > 0.01:
		_right_panel_fx.queue_redraw()
	if _right_panel_anchor != null and _right_panel_anchor.modulate.a > 0.01:
		_queue_redraw_bars()
	# Subtle living breathing pulse on active car card square dot
	if _selected_card_idx >= 0 and _selected_card_idx < _cards.size():
		var active_dot := _cards[_selected_card_idx]["dot"] as ColorRect
		if active_dot != null and active_dot.visible:
			active_dot.modulate.a = 0.45 + 0.55 * (0.5 + 0.5 * sin(_fx_elapsed * 5.2))


func _is_blocked_by_sub_overlay() -> bool:
	if _is_launching_free_roam or _is_exiting_to_home:
		return true
	if _sub_overlay_active:
		return true
	if _race_select_overlay != null and _race_select_overlay.is_open():
		return true
	return false


func _exit_standalone_to_home() -> void:
	if _is_exiting_to_home or _is_launching_free_roam:
		return
	_is_exiting_to_home = true
	_car_load_token += 1
	if _car_loading_card != null:
		_car_loading_card.visible = false
	_back_btn.disabled = true
	_race_btn.disabled = true
	_roam_btn.disabled = true
	for entry in _cards:
		var b := entry["btn"] as Button
		if b != null:
			b.disabled = true
	_animate_garage_hud(false, false)
	await get_tree().create_timer(0.22, true).timeout
	if is_inside_tree():
		GameState.go_home()


func _launch_free_roam() -> void:
	if _is_launching_free_roam or _is_blocked_by_sub_overlay():
		return
	_is_launching_free_roam = true
	_car_load_token += 1
	if _car_loading_card != null:
		_car_loading_card.visible = false

	_back_btn.disabled = true
	_race_btn.disabled = true
	_roam_btn.disabled = true
	for entry in _cards:
		var b := entry["btn"] as Button
		if b != null:
			b.disabled = true

	_animate_garage_hud(false, false)
	if _stage != null:
		_set_stage_active(true)
		_stage.transition_to_free_roam_launch(0.56)
	GameState.go_free_roam(_stage)


func _unhandled_input(event: InputEvent) -> void:
	if overlay_mode and not _is_open:
		return
	if _is_blocked_by_sub_overlay():
		return
	if event.is_action_pressed("game_pause"):
		AudioManager.play_ui_back()
		get_viewport().set_input_as_handled()
		if overlay_mode:
			close()
		else:
			_exit_standalone_to_home()
	elif event.is_action_pressed("drive_reset"):
		if _stage != null:
			_stage.reset_view()
		get_viewport().set_input_as_handled()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		if k.keycode == KEY_LEFT:
			_select_index(GameState.get_selected_index() - 1)
			get_viewport().set_input_as_handled()
		elif k.keycode == KEY_RIGHT:
			_select_index(GameState.get_selected_index() + 1)
			get_viewport().set_input_as_handled()
		elif k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			AudioManager.play_ui_back()
			get_viewport().set_input_as_handled()
			if overlay_mode:
				close()
			else:
				_exit_standalone_to_home()


func open(immediate_camera: bool = false) -> void:
	if _is_launching_free_roam:
		return
	if _is_open and overlay_mode:
		return
	var starting_fresh := not visible
	_is_open = true
	_sub_overlay_active = false
	visible = true

	if starting_fresh:
		_set_offscreen_state()

	_sync_ui_to_index(GameState.get_selected_index(), false, true, false)

	if _stage != null:
		_stage.auto_rotate = false
		_stage.subtle_camera_drift = true
		_stage.transition_to_preset(
			CLOSEUP_YAW_DEG,
			CLOSEUP_PITCH_DEG,
			CLOSEUP_DIST_SCALE,
			CLOSEUP_SHIFT_RIGHT,
			CLOSEUP_SHIFT_UP,
			CLOSEUP_FOV_DEG,
			immediate_camera,
			5.8
		)

	opened.emit()
	_animate_garage_hud(true)
	_animate_stat_bars(true, false)
	_update_process_state()


func close() -> void:
	if not _is_open or _is_launching_free_roam:
		return
	_is_open = false
	_sub_overlay_active = false
	_car_load_token += 1
	if _car_loading_card != null:
		_car_loading_card.visible = false
	closing.emit()
	_animate_garage_hud(false, true)


func set_hud_hidden_for_sub_overlay(hidden: bool) -> void:
	_sub_overlay_active = hidden
	if hidden and _car_loading_card != null:
		_car_loading_card.visible = false
	_animate_garage_hud(not hidden, false)
	_update_process_state()


func open_race_select() -> void:
	if overlay_mode:
		race_select_requested.emit()
		return
	if _race_select_overlay != null:
		_race_select_overlay.open()


func _set_offscreen_state() -> void:
	if _top_bar_anchor != null:
		_top_bar_anchor.position = Vector2(TOP_BAR_OFF_X, 0.0)
		_top_bar_anchor.modulate.a = 0.0
	if _right_panel_anchor != null:
		_right_panel_anchor.position = Vector2(RIGHT_PANEL_OFF_X, 0.0)
		_right_panel_anchor.modulate.a = 0.0
	if _bottom_strip_anchor != null:
		_bottom_strip_anchor.position = Vector2(0.0, BOTTOM_STRIP_OFF_Y)
		_bottom_strip_anchor.modulate.a = 0.0
	if _garage_fx_canvas != null:
		_garage_fx_canvas.modulate.a = 0.0


func _setup_kinetic_fx() -> void:
	# 1. Fullscreen sharp 0px viewport telemetry hairline & corner L-brackets
	_garage_fx_canvas = Control.new()
	_garage_fx_canvas.name = "GarageTelemetryFx"
	_garage_fx_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_garage_fx_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_garage_fx_canvas.draw.connect(_draw_garage_telemetry_fx)
	$UI.add_child(_garage_fx_canvas)
	$UI.move_child(_garage_fx_canvas, 0)

	# 2. Replace static AccentRule visual with gliding highlight rule + animated >>> chevrons
	if _accent_rule != null:
		_accent_rule.visible = false
	_header_accent_fx = Control.new()
	_header_accent_fx.name = "HeaderAccentFx"
	_header_accent_fx.custom_minimum_size = Vector2(120.0, 10.0)
	_header_accent_fx.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_header_accent_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header_accent_fx.draw.connect(_draw_header_accent_fx)
	_header_block.add_child(_header_accent_fx)
	_header_block.move_child(_header_accent_fx, 0)

	# 3. RightPanel outer edge-to-edge top 3px accent rail & car-switch glossy sheen
	# Mounted in _right_panel_anchor (outside PanelContainer content margins) and synced to _right_panel rect
	_right_panel_fx = Control.new()
	_right_panel_fx.name = "RightPanelTopAccentFx"
	_right_panel_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_right_panel_fx.draw.connect(_draw_right_panel_fx)
	_right_panel_anchor.add_child(_right_panel_fx)

	_right_panel_sheen = UiMotionFxScript.CardSheenOverlay.new()
	_right_panel_sheen.accent_color = UiMotionFxScript.COLOR_CYAN
	_right_panel_sheen.sheen_color = Color(0.46, 0.94, 0.92, 0.18)
	_right_panel_sheen.show_rail = false
	_right_panel_sheen.show_corners = false
	_right_panel_anchor.add_child(_right_panel_sheen)
	_right_panel_sheen.set_anchors_preset(Control.PRESET_TOP_LEFT)

	var sync_right_overlays := func() -> void:
		var r := _right_panel.get_rect()
		_right_panel_fx.position = r.position
		_right_panel_fx.size = r.size
		_right_panel_sheen.position = r.position
		_right_panel_sheen.size = r.size
	_right_panel.item_rect_changed.connect(sync_right_overlays)
	_right_panel.resized.connect(sync_right_overlays)
	call_deferred("_sync_right_panel_overlays")


func _draw_garage_telemetry_fx() -> void:
	UiMotionFxScript.draw_telemetry_frame(
		_garage_fx_canvas, _fx_elapsed, UiMotionFxScript.COLOR_CYAN, 0.88, false, Vector2.ZERO, 18.0, 15.0
	)


func _draw_header_accent_fx() -> void:
	var cy := 5.0
	var bar_w := 36.0
	var cyan := UiMotionFxScript.COLOR_CYAN
	_header_accent_fx.draw_rect(Rect2(0.0, cy - 1.5, bar_w, 3.0), cyan, true)
	var p := fmod(_fx_elapsed * 0.76, 1.8)
	if p < 1.0:
		var px := p * bar_w
		var x0 := clampf(px - 6.0, 0.0, bar_w)
		var x1 := clampf(px + 6.0, 0.0, bar_w)
		if x1 > x0:
			_header_accent_fx.draw_rect(
				Rect2(x0, cy - 1.5, x1 - x0, 3.0), Color(0.95, 1.0, 1.0, 0.95), true
			)
	UiMotionFxScript.draw_chevrons(
		_header_accent_fx, Vector2(bar_w + 10.0, cy), _fx_elapsed, cyan, 3, 0.78, 8.8, 3.5
	)


func _sync_right_panel_overlays() -> void:
	if _right_panel == null:
		return
	var r := _right_panel.get_rect()
	if _right_panel_fx != null:
		_right_panel_fx.position = r.position
		_right_panel_fx.size = r.size
	if _right_panel_sheen != null:
		_right_panel_sheen.position = r.position
		_right_panel_sheen.size = r.size


func _draw_right_panel_fx() -> void:
	var sz := _right_panel_fx.size
	if sz.x < 24.0 or sz.y < 24.0:
		return
	var ac := _current_accent_color
	_right_panel_fx.draw_rect(Rect2(0.0, 0.0, sz.x, 3.0), ac, true)
	var cycle := fmod(_fx_elapsed * 0.62, 2.9)
	if cycle < 1.0:
		var px := cycle * sz.x
		var pw := 56.0
		var x0 := clampf(px - pw * 0.5, 0.0, sz.x)
		var x1 := clampf(px + pw * 0.5, 0.0, sz.x)
		if x1 > x0:
			_right_panel_fx.draw_rect(
				Rect2(x0, 0.0, x1 - x0, 3.0), Color(0.96, 1.0, 1.0, 0.92), true
			)


func _setup_garage_slide_anchors() -> void:
	_top_bar_anchor = _wrap_in_fullscreen_anchor(_top_bar, "TopBarSlideAnchor")
	_right_panel_anchor = _wrap_in_fullscreen_anchor(_right_panel, "RightPanelSlideAnchor")
	_bottom_strip_anchor = _wrap_in_fullscreen_anchor(_bottom_strip, "BottomStripSlideAnchor")


func _wrap_in_fullscreen_anchor(ctrl: Control, anchor_name: String) -> Control:
	var parent := ctrl.get_parent()
	var idx := ctrl.get_index()
	var anchor := Control.new()
	anchor.name = anchor_name
	anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(anchor)
	parent.move_child(anchor, idx)
	ctrl.reparent(anchor, false)
	return anchor


func _set_stage_active(active: bool) -> void:
	if _stage == null:
		return
	_stage.set_process(active)


func _build_race_select_overlay() -> void:
	_race_select_overlay = RaceSelectScreenScript.new()
	_race_select_overlay.overlay_mode = true
	_race_select_overlay.back_button_text = "返回车库"
	_race_select_overlay.opened.connect(_animate_garage_hud.bind(false, false))
	_race_select_overlay.opened_settled.connect(
		func() -> void:
			if _race_select_overlay != null and _race_select_overlay.is_open():
				_set_stage_active(false)
	)
	_race_select_overlay.closing.connect(
		func() -> void:
			_set_stage_active(true)
			_animate_garage_hud(true, false)
	)
	$UI.add_child(_race_select_overlay)


func _animate_garage_hud(show_hud: bool, hide_on_finish: bool = false) -> void:
	if _garage_ui_tween != null and _garage_ui_tween.is_valid():
		_garage_ui_tween.kill()
	_is_hud_animating = true
	_update_process_state()
	_garage_ui_tween = create_tween().set_parallel(true)

	if show_hud:
		if _garage_fx_canvas != null:
			(
				_garage_ui_tween
				. tween_property(_garage_fx_canvas, "modulate:a", 1.0, 0.28)
				. set_delay(0.10)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_OUT)
			)
		(
			_garage_ui_tween
			. tween_property(_top_bar_anchor, "position:x", 0.0, 0.36)
			. set_delay(0.10)
			. set_trans(Tween.TRANS_EXPO)
			. set_ease(Tween.EASE_OUT)
		)
		(
			_garage_ui_tween
			. tween_property(_top_bar_anchor, "modulate:a", 1.0, 0.22)
			. set_delay(0.10)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)
		(
			_garage_ui_tween
			. tween_property(_right_panel_anchor, "position:x", 0.0, 0.36)
			. set_delay(0.14)
			. set_trans(Tween.TRANS_EXPO)
			. set_ease(Tween.EASE_OUT)
		)
		(
			_garage_ui_tween
			. tween_property(_right_panel_anchor, "modulate:a", 1.0, 0.22)
			. set_delay(0.14)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)
		(
			_garage_ui_tween
			. tween_property(_bottom_strip_anchor, "position:y", 0.0, 0.36)
			. set_delay(0.16)
			. set_trans(Tween.TRANS_EXPO)
			. set_ease(Tween.EASE_OUT)
		)
		(
			_garage_ui_tween
			. tween_property(_bottom_strip_anchor, "modulate:a", 1.0, 0.22)
			. set_delay(0.16)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)
		# Subtle per-card vertical wave cascade on garage open
		for i in range(_cards.size()):
			var btn := _cards[i]["btn"] as Button
			var rest_top := 2.0 if i == _selected_card_idx else 6.0
			btn.offset_top = rest_top + 24.0
			btn.offset_bottom = (rest_top - 6.0) + 24.0
			btn.modulate.a = 0.0
			var d := 0.16 + float(i) * 0.024
			_garage_ui_tween.tween_property(btn, "offset_top", rest_top, 0.30).set_delay(d).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			_garage_ui_tween.tween_property(btn, "offset_bottom", rest_top - 6.0, 0.30).set_delay(d).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			_garage_ui_tween.tween_property(btn, "modulate:a", 1.0, 0.20).set_delay(d).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_garage_ui_tween.chain().tween_callback(
			func() -> void:
				_is_hud_animating = false
				_update_process_state()
		)
	else:
		if _garage_fx_canvas != null:
			(
				_garage_ui_tween
				. tween_property(_garage_fx_canvas, "modulate:a", 0.0, 0.16)
				. set_trans(Tween.TRANS_QUAD)
				. set_ease(Tween.EASE_IN)
			)
		(
			_garage_ui_tween
			. tween_property(_top_bar_anchor, "position:x", TOP_BAR_OFF_X, 0.22)
			. set_trans(Tween.TRANS_QUAD)
			. set_ease(Tween.EASE_IN)
		)
		(
			_garage_ui_tween
			. tween_property(_top_bar_anchor, "modulate:a", 0.0, 0.16)
			. set_trans(Tween.TRANS_QUAD)
			. set_ease(Tween.EASE_IN)
		)
		(
			_garage_ui_tween
			. tween_property(_right_panel_anchor, "position:x", RIGHT_PANEL_OFF_X, 0.22)
			. set_trans(Tween.TRANS_QUAD)
			. set_ease(Tween.EASE_IN)
		)
		(
			_garage_ui_tween
			. tween_property(_right_panel_anchor, "modulate:a", 0.0, 0.16)
			. set_trans(Tween.TRANS_QUAD)
			. set_ease(Tween.EASE_IN)
		)
		(
			_garage_ui_tween
			. tween_property(_bottom_strip_anchor, "position:y", BOTTOM_STRIP_OFF_Y, 0.22)
			. set_trans(Tween.TRANS_QUAD)
			. set_ease(Tween.EASE_IN)
		)
		(
			_garage_ui_tween
			. tween_property(_bottom_strip_anchor, "modulate:a", 0.0, 0.16)
			. set_trans(Tween.TRANS_QUAD)
			. set_ease(Tween.EASE_IN)
		)
		_garage_ui_tween.chain().tween_callback(
			func() -> void:
				_is_hud_animating = false
				if hide_on_finish and not _is_open:
					visible = false
					closed.emit()
				_update_process_state()
		)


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
	var back_fx := UiMotionFxScript.attach_card_fx(
		_back_btn, UiMotionFxScript.COLOR_CYAN, Color(0.50, 0.94, 0.92, 0.28), 3.0
	)
	back_fx.show_rail = false
	back_fx.show_top_bar = true

	_back_icon = Control.new()
	_back_icon.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_back_icon.offset_left = -16.0
	_back_icon.offset_top = -16.0
	_back_icon.offset_right = 16.0
	_back_icon.offset_bottom = 16.0
	_back_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back_icon.draw.connect(
		func() -> void:
			var col := SlideMenuKit.COLOR_INK_ICON
			var cy := _back_icon.size.y * 0.5
			var ox := _back_arrow_offset_x
			_back_icon.draw_line(Vector2(25.0 + ox, cy), Vector2(7.0 + ox, cy), col, 2.8, true)
			_back_icon.draw_line(
				Vector2(15.0 + ox, cy - 7.5), Vector2(6.5 + ox, cy), col, 2.8, true
			)
			_back_icon.draw_line(
				Vector2(15.0 + ox, cy + 7.5), Vector2(6.5 + ox, cy), col, 2.8, true
			)
	)
	_back_btn.add_child(_back_icon)

	_back_btn.mouse_entered.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			tw.tween_method(
				func(v: float) -> void:
					_back_arrow_offset_x = v
					_back_icon.queue_redraw(),
				_back_arrow_offset_x,
				-3.2,
				0.16
			)
	)
	_back_btn.mouse_exited.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_method(
				func(v: float) -> void:
					_back_arrow_offset_x = v
					_back_icon.queue_redraw(),
				_back_arrow_offset_x,
				0.0,
				0.16
			)
	)


func _setup_action_buttons() -> void:
	SlideMenuKit.style_btn(
		_race_btn, _sb_cta_primary, _sb_cta_primary_hover, _sb_cta_primary_pressed
	)
	SlideMenuKit.style_btn(
		_roam_btn, _sb_cta_secondary, _sb_cta_secondary_hover, _sb_cta_secondary_pressed
	)
	var race_fx := UiMotionFxScript.attach_card_fx(
		_race_btn, UiMotionFxScript.COLOR_CYAN, Color(0.54, 0.96, 0.94, 0.28), 4.0, 5.4, 2.6
	)
	race_fx.set_pinned(true, false)
	UiMotionFxScript.attach_card_fx(
		_roam_btn, UiMotionFxScript.COLOR_CYAN, Color(0.50, 0.94, 0.92, 0.24), 4.0
	)
	_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_SLATE_DARK, SlideMenuKit.COLOR_CYAN)


func _apply_pill_style(panel: PanelContainer, bg: Color, accent: Color) -> void:
	var sb := SlideMenuKit.make_flat(bg, 3, 0, accent)
	sb.content_margin_left = 10.0
	sb.content_margin_right = 10.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	panel.add_theme_stylebox_override("panel", sb)


func _wire_stat_bars() -> void:
	_speed_bar.draw.connect(_draw_stat_bar.bind(_speed_bar, "speed", true))
	_accel_bar.draw.connect(_draw_stat_bar.bind(_accel_bar, "accel", false))
	_handling_bar.draw.connect(_draw_stat_bar.bind(_handling_bar, "handling", false))
	_nitro_bar.draw.connect(_draw_stat_bar.bind(_nitro_bar, "nitro", false))


func _queue_redraw_bars() -> void:
	_speed_bar.queue_redraw()
	_accel_bar.queue_redraw()
	_handling_bar.queue_redraw()
	_nitro_bar.queue_redraw()


func _draw_stat_bar(ctrl: Control, key: String, is_cyan_gradient: bool) -> void:
	var phase := 0.0
	match key:
		"accel":
			phase = 0.22
		"handling":
			phase = 0.44
		"nitro":
			phase = 0.66
	var cur_val := float(_bar_display_values.get(key, _bar_values.get(key, 0.5)))
	var prev_val := float(_bar_prev_values.get(key, -1.0))
	UiMotionFxScript.draw_kinetic_stat_bar(
		ctrl,
		cur_val,
		_fx_elapsed,
		is_cyan_gradient,
		SlideMenuKit.COLOR_BAR_TRACK,
		BAR_SLATE_COLOR,
		prev_val,
		_bar_delta_flash,
		phase
	)


func _animate_stat_bars(from_zero: bool, show_delta: bool) -> void:
	if _stat_anim_tween != null and _stat_anim_tween.is_valid():
		_stat_anim_tween.kill()
	var keys := ["speed", "accel", "handling", "nitro"]
	if from_zero:
		for k in keys:
			_bar_display_values[k] = 0.05
			_bar_prev_values[k] = -1.0
		_bar_delta_flash = 0.0
		_queue_redraw_bars()

	_stat_anim_tween = create_tween().set_parallel(true)
	for i in range(keys.size()):
		var k: String = keys[i]
		var start_v := float(_bar_display_values.get(k, 0.06))
		var end_v := float(_bar_values.get(k, 0.5))
		var delay := (0.16 if from_zero else 0.0) + float(i) * (0.045 if from_zero else 0.028)
		_stat_anim_tween.tween_method(
			func(v: float) -> void:
				_bar_display_values[k] = v
				_queue_redraw_bars(),
			start_v,
			end_v,
			0.44 if from_zero else 0.36
		).set_delay(delay).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)

	if show_delta:
		_bar_delta_flash = 1.0
		_stat_anim_tween.tween_method(
			func(v: float) -> void:
				_bar_delta_flash = v
				_queue_redraw_bars(),
			1.0,
			0.0,
			0.68
		).set_delay(0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	var target_kmh := float(_cars[clampi(_selected_card_idx, 0, maxi(_cars.size() - 1, 0))]["top_speed_kmh"]) if not _cars.is_empty() else 325.0
	var start_kmh := target_kmh * 0.65 if from_zero else _displayed_top_speed
	_stat_anim_tween.tween_method(
		func(v: float) -> void:
			_displayed_top_speed = v
			_speed_val.text = "%d km/h" % int(roundf(v)),
		start_kmh,
		target_kmh,
		0.42 if from_zero else 0.32
	).set_delay(0.16 if from_zero else 0.0).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


func _build_car_cards() -> void:
	for c in _car_list.get_children():
		c.queue_free()
	_cards.clear()

	for i in range(_cars.size()):
		var car: Dictionary = _cars[i]
		# Plain slot provides 6px top headroom for crisp hover/active vertical lift inside ScrollContainer
		var slot := Control.new()
		slot.name = "CarCardSlot_%d" % i
		slot.custom_minimum_size = Vector2(260, 114)
		slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot.size_flags_vertical = Control.SIZE_SHRINK_END
		slot.clip_contents = false
		slot.mouse_filter = Control.MOUSE_FILTER_IGNORE

		var btn := Button.new()
		btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		btn.offset_top = 6.0
		btn.offset_bottom = 0.0
		btn.focus_mode = Control.FOCUS_NONE
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(_select_index.bind(i))
		slot.add_child(btn)

		var margin := SlideMenuKit.make_margin(18, 16, 8, 8)
		btn.add_child(margin)

		var vb := VBoxContainer.new()
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.add_theme_constant_override("separation", 8)
		margin.add_child(vb)

		var top_row := HBoxContainer.new()
		top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_row.add_theme_constant_override("separation", 8)
		vb.add_child(top_row)

		var badge_panel := PanelContainer.new()
		badge_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_row.add_child(badge_panel)

		var badge_lbl := SlideMenuKit.make_label(
			str(car["badge"]), SlideMenuKit.BODY_FONT, 20, Color.WHITE
		)
		badge_panel.add_child(badge_lbl)

		var spd_lbl := SlideMenuKit.make_label(
			"%d km/h" % int(car["top_speed_kmh"]),
			SlideMenuKit.BODY_FONT,
			20,
			SlideMenuKit.COLOR_INK_SUB
		)
		spd_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		spd_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		top_row.add_child(spd_lbl)

		var bot_row := HBoxContainer.new()
		bot_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bot_row.add_theme_constant_override("separation", 8)
		vb.add_child(bot_row)

		var title := SlideMenuKit.make_label(
			str(car["short_name"]), SlideMenuKit.TITLE_FONT, 30, Color.WHITE
		)
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		bot_row.add_child(title)

		var active_dot := ColorRect.new()
		active_dot.custom_minimum_size = Vector2(9.0, 9.0)
		active_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		active_dot.color = SlideMenuKit.COLOR_CYAN
		active_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bot_row.add_child(active_dot)

		var card_fx := UiMotionFxScript.attach_card_fx(
			btn, SlideMenuKit.COLOR_CYAN, Color(0.54, 0.96, 0.94, 0.24), 4.0
		)
		card_fx.show_corners = false

		_car_list.add_child(slot)
		var entry := {
			"index": i,
			"slot": slot,
			"btn": btn,
			"badge_panel": badge_panel,
			"badge_lbl": badge_lbl,
			"spd_lbl": spd_lbl,
			"title": title,
			"dot": active_dot,
			"fx": card_fx,
			"lift_tw": null,
		}
		_cards.append(entry)

		btn.mouse_entered.connect(
			func() -> void:
				if _is_hud_animating:
					return
				_animate_card_lift(entry, 0.0)
		)
		btn.mouse_exited.connect(
			func() -> void:
				if _is_hud_animating:
					return
				_animate_card_lift(entry, 2.0 if i == _selected_card_idx else 6.0)
		)


func _animate_card_lift(entry: Dictionary, target_top: float) -> void:
	var btn := entry["btn"] as Button
	if btn == null:
		return
	var old_tw: Tween = entry["lift_tw"]
	if old_tw != null and old_tw.is_valid():
		old_tw.kill()
	var tw := create_tween().set_parallel(true)
	entry["lift_tw"] = tw
	tw.tween_property(btn, "offset_top", target_top, 0.16).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	tw.tween_property(btn, "offset_bottom", target_top - 6.0, 0.16).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


func _smooth_scroll_to_card(slot: Control) -> void:
	if _car_scroll == null or slot == null:
		return
	var view_w := _car_scroll.size.x
	if view_w <= 10.0:
		_car_scroll.ensure_control_visible(slot)
		return
	var cur_scroll := float(_car_scroll.scroll_horizontal)
	var target_scroll := cur_scroll
	var left_edge := slot.position.x
	var right_edge := slot.position.x + slot.size.x
	if left_edge < cur_scroll:
		target_scroll = left_edge
	elif right_edge > cur_scroll + view_w:
		target_scroll = right_edge - view_w
	if absf(target_scroll - cur_scroll) < 2.0:
		return
	if _scroll_tween != null and _scroll_tween.is_valid():
		_scroll_tween.kill()
	_scroll_tween = create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_scroll_tween.tween_property(_car_scroll, "scroll_horizontal", int(roundf(target_scroll)), 0.24)


func _select_index(index: int, play_sound: bool = true) -> void:
	_sync_ui_to_index(index, play_sound, true, play_sound)


func _sync_ui_to_index(
	index: int, play_sound: bool, update_stage: bool, animate_switch: bool = true
) -> void:
	if _cars.is_empty():
		return
	var clamped := posmod(index, _cars.size())
	var car: Dictionary = _cars[clamped]
	var car_id := str(car["id"])
	var changed := car_id != GameState.selected_car_id
	_selected_card_idx = clamped
	if play_sound and changed:
		AudioManager.play_ui_swipe()
	GameState.select_car(car_id)

	var accent: Color = car["accent"] as Color
	_current_accent_color = accent
	var short_name := str(car["short_name"])
	if update_stage and _stage != null:
		_stage.set_accent_color(accent)
	_badge_label.text = str(car["badge"])
	_apply_pill_style(_badge_panel, SlideMenuKit.COLOR_SLATE_DARK, accent)
	_source_label.text = str(car["source"])
	_name_label.text = str(car["name"])
	# Break at the first clause so engine codes and final punctuation stay with the text.
	_summary_label.text = "，\n".join(str(car["summary"]).split("，", true, 1))

	if animate_switch and changed:
		for k in ["speed", "accel", "handling", "nitro"]:
			_bar_prev_values[k] = float(_bar_display_values.get(k, _bar_values.get(k, 0.5)))

	_bar_values["speed"] = float(car["speed_rating"])
	_bar_values["accel"] = float(car["accel"])
	_bar_values["handling"] = float(car["handling"])
	_bar_values["nitro"] = float(car["nitro"])

	if animate_switch and changed:
		_animate_stat_bars(false, true)
		_play_spec_switch_pulse()
	else:
		_displayed_top_speed = float(car["top_speed_kmh"])
		_speed_val.text = "%d km/h" % int(car["top_speed_kmh"])
		for k in ["speed", "accel", "handling", "nitro"]:
			_bar_display_values[k] = float(_bar_values[k])
			_bar_prev_values[k] = -1.0
		_bar_delta_flash = 0.0
		_queue_redraw_bars()

	for i in range(_cards.size()):
		var is_sel := i == clamped
		_style_car_card(_cards[i], _cars[i]["accent"] as Color, is_sel)
		var cfx := _cards[i]["fx"] as UiMotionFxScript.CardSheenOverlay
		if cfx != null:
			cfx.set_pinned(is_sel, animate_switch)
			if is_sel and animate_switch and changed:
				cfx.trigger_sheen(0.42)
		if not _is_hud_animating:
			if animate_switch:
				_animate_card_lift(_cards[i], 2.0 if is_sel else 6.0)
			else:
				var b := _cards[i]["btn"] as Button
				var rest_top := 2.0 if is_sel else 6.0
				b.offset_top = rest_top
				b.offset_bottom = rest_top - 6.0
	if clamped >= 0 and clamped < _cards.size() and _car_scroll != null:
		if animate_switch:
			_smooth_scroll_to_card(_cards[clamped]["slot"] as Control)
		else:
			_car_scroll.ensure_control_visible(_cards[clamped]["slot"] as Control)

	if changed:
		car_selection_changed.emit(car_id)

	if update_stage:
		_load_car_async(car_id, short_name, accent)


func _play_spec_switch_pulse() -> void:
	if _spec_switch_tween != null and _spec_switch_tween.is_valid():
		_spec_switch_tween.kill()
	if _right_panel_sheen != null:
		_right_panel_sheen.trigger_sheen(0.42)
	_name_label.modulate.a = 0.28
	_summary_label.modulate.a = 0.28
	_spec_switch_tween = create_tween().set_parallel(true)
	_spec_switch_tween.tween_property(_name_label, "modulate:a", 1.0, 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_spec_switch_tween.tween_property(_summary_label, "modulate:a", 1.0, 0.24).set_delay(0.03).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func _load_car_async(car_id: String, short_name: String, accent: Color) -> void:
	_car_load_token += 1
	var tok := _car_load_token
	if _stage != null and _stage.get_current_car_id() == car_id:
		_car_loading_card.visible = false
		_equip_label.text = "已装备"
		_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_SLATE_DARK, SlideMenuKit.COLOR_CYAN)
		_status_label.text = "已装备 · 大厅 / 赛事 / 自由模式同步生效"
		_stage.set_accent_color(accent)
		return
	if GameState.is_car_cached(car_id):
		_car_loading_card.visible = false
		_equip_label.text = "已装备"
		_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_SLATE_DARK, SlideMenuKit.COLOR_CYAN)
		_status_label.text = "已装备 · 大厅 / 赛事 / 自由模式同步生效"
		if _stage != null:
			_stage.show_car(car_id, accent)
		return

	_equip_label.text = "加载中"
	_apply_pill_style(_equip_tag, SlideMenuKit.COLOR_CYAN_MID, SlideMenuKit.COLOR_CYAN)
	_status_label.text = "正在异步加载 3D 模型，可自由切换…"
	_set_car_loading_progress(0.0, "正在加载 3D 模型 · %s" % short_name)
	_car_loading_card.visible = not _sub_overlay_active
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
		if _stage != null:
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
	_car_loading_card.offset_left = 56.0
	_car_loading_card.offset_right = 440.0
	_car_loading_card.offset_top = -236.0
	_car_loading_card.offset_bottom = -156.0
	var sb := SlideMenuKit.make_flat(SlideMenuKit.COLOR_CARD_BG, 4, 0, SlideMenuKit.COLOR_CYAN)
	sb.content_margin_left = 18.0
	sb.content_margin_right = 18.0
	sb.content_margin_top = 12.0
	sb.content_margin_bottom = 12.0
	_car_loading_card.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 8)
	_car_loading_card.add_child(vb)

	var top_row := HBoxContainer.new()
	top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(top_row)

	_car_loading_label = SlideMenuKit.make_label(
		"", SlideMenuKit.BODY_FONT, 22, SlideMenuKit.COLOR_INK_DARK
	)
	_car_loading_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_row.add_child(_car_loading_label)

	_car_loading_pct = SlideMenuKit.make_label(
		"0%", SlideMenuKit.BODY_FONT, 22, SlideMenuKit.COLOR_CYAN_MID
	)
	top_row.add_child(_car_loading_pct)

	_car_loading_bar = ProgressBar.new()
	_car_loading_bar.custom_minimum_size = Vector2(0, 10)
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
		idle_badge.content_margin_left = 8.0
		idle_badge.content_margin_right = 8.0
		idle_badge.content_margin_top = 3.0
		idle_badge.content_margin_bottom = 3.0
		badge_panel.add_theme_stylebox_override("panel", idle_badge)
		badge_lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.96, 0.92))
		spd_lbl.add_theme_color_override("font_color", Color(0.70, 0.76, 0.85, 0.82))
		title.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0, 0.95))
		dot.visible = false
