extends Control

const BODY_FONT: Font = preload("res://resources/racing_font.tres")
const GARAGE_SCENE: PackedScene = preload("res://scenes/garage.tscn")
const GarageScreenScript = preload("res://scripts/garage.gd")
const RaceSelectScreenScript = preload("res://scripts/race_select.gd")
const UiMotionFxScript = preload("res://scripts/ui_motion_fx.gd")

# Home lobby wide hero camera preset
const HOME_YAW_DEG := -128.0
const HOME_PITCH_DEG := 10.8
const HOME_DIST_SCALE := 1.0
const HOME_SHIFT_RIGHT := -0.88
const HOME_SHIFT_UP := 0.0
const HOME_FOV_DEG := 38.0

# Exact reference palette sampled from design mockup
const BAR_TRACK_COLOR := Color(0.886, 0.882, 0.894, 1.0)
const BAR_SLATE_COLOR := Color(0.176, 0.204, 0.255, 1.0)
const BAR_SPEED_LEFT := Color(0.184, 0.243, 0.298, 1.0)
const BAR_SPEED_MID := Color(0.255, 0.510, 0.560, 1.0)
const BAR_SPEED_RIGHT := Color(0.376, 0.875, 0.839, 1.0)

var _stage: ShowroomStage
var defer_boot_entrance: bool = false
var _defer_return_entrance: bool = false
var _return_to_garage: bool = false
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
var _bar_display_values: Dictionary = {
	"speed": 0.06,
	"accel": 0.06,
	"handling": 0.06,
	"nitro": 0.06,
}
var _bar_anim_tween: Tween = null
var _bars_primed: bool = false
var _fx_elapsed: float = 0.0
var _home_fx_canvas: Control
var _brand_accent_fx: Control
var _spec_top_fx: Control
var _card_fx_map: Dictionary = {}
var _card_hover_tweens: Dictionary = {}
var _car_accent_color: Color = UiMotionFxScript.COLOR_CYAN

# Full-screen animated overlays
var _settings_overlay: SettingsOverlay
var _garage_overlay: GarageScreenScript
var _race_select_overlay: RaceSelectScreenScript
var _race_select_return_to_garage: bool = false
var _is_launching_free_roam: bool = false
var _lobby_ui_tween: Tween = null
var _left_slide_nodes: Array[Control] = []
var _top_right_anchor: Control

const LOBBY_LEFT_OFF_X := -600.0
const LOBBY_RIGHT_OFF_X := 500.0

@onready var _bg_container: Control = $BackgroundViewport
@onready var _left_column: Control = $UI/LeftColumn
@onready var _brand_block: Control = $UI/LeftColumn/BrandBlock
@onready var _top_right_row: Control = $UI/TopRightRow
@onready var _car_spec_card: PanelContainer = $UI/TopRightRow/CarSpecCard
@onready var _car_name_label: Label = $UI/TopRightRow/CarSpecCard/VBox/CarNameLabel
@onready var _stats_box: VBoxContainer = $UI/TopRightRow/CarSpecCard/VBox/StatsBox
@onready var _bar_speed: Control = _stats_box.get_node("SpeedRow/BarCanvas") as Control
@onready var _bar_accel: Control = _stats_box.get_node("AccelRow/BarCanvas") as Control
@onready var _bar_handling: Control = _stats_box.get_node("HandlingRow/BarCanvas") as Control
@onready var _bar_nitro: Control = _stats_box.get_node("NitroRow/BarCanvas") as Control
@onready var _race_btn: Button = $UI/LeftColumn/MenuCards/RaceBtn
@onready var _roam_btn: Button = $UI/LeftColumn/MenuCards/FreeRoamBtn
@onready var _garage_btn: Button = $UI/LeftColumn/MenuCards/GarageBtn
@onready var _settings_btn: Button = $UI/TopRightRow/SettingsBtn
@onready var _gear_icon: TextureRect = $UI/TopRightRow/SettingsBtn/GearIcon


func _ready() -> void:
	GameState.apply_graphics_settings_to_viewport(get_viewport(), true)

	var start_in_garage := GameState.consume_pending_home_mode() == "garage"
	var defer_return := GameState.consume_pending_home_entrance() and not defer_boot_entrance
	_defer_return_entrance = defer_return
	_return_to_garage = start_in_garage and defer_return

	_stage = ShowroomStage.new()
	if start_in_garage and defer_return:
		# Begin slightly offset from Garage closeup so revealing from LoadingOverlay glides cleanly in.
		_stage.default_yaw_deg = GarageScreenScript.CLOSEUP_YAW_DEG + 8.0
		_stage.default_pitch_deg = GarageScreenScript.CLOSEUP_PITCH_DEG + 1.0
		_stage.default_distance_scale = GarageScreenScript.CLOSEUP_DIST_SCALE * 1.06
		_stage.screen_shift_right = GarageScreenScript.CLOSEUP_SHIFT_RIGHT + 0.08
		_stage.screen_shift_up = GarageScreenScript.CLOSEUP_SHIFT_UP
		_stage.default_fov = GarageScreenScript.CLOSEUP_FOV_DEG + 1.5
	elif start_in_garage:
		_stage.default_yaw_deg = GarageScreenScript.CLOSEUP_YAW_DEG
		_stage.default_pitch_deg = GarageScreenScript.CLOSEUP_PITCH_DEG
		_stage.default_distance_scale = GarageScreenScript.CLOSEUP_DIST_SCALE
		_stage.screen_shift_right = GarageScreenScript.CLOSEUP_SHIFT_RIGHT
		_stage.screen_shift_up = GarageScreenScript.CLOSEUP_SHIFT_UP
		_stage.default_fov = GarageScreenScript.CLOSEUP_FOV_DEG
	elif defer_boot_entrance:
		# Begin slightly wider & angled so revealing from BootLoading sweeps cleanly into hero framing.
		_stage.default_yaw_deg = HOME_YAW_DEG + 12.0
		_stage.default_pitch_deg = HOME_PITCH_DEG + 1.4
		_stage.default_distance_scale = HOME_DIST_SCALE * 1.10
		_stage.screen_shift_right = HOME_SHIFT_RIGHT - 0.12
		_stage.screen_shift_up = HOME_SHIFT_UP
		_stage.default_fov = HOME_FOV_DEG + 2.2
	elif defer_return:
		# Subtle arrival settle angle when returning from Race / FreeRoam / RaceSelect
		_stage.default_yaw_deg = HOME_YAW_DEG + 8.0
		_stage.default_pitch_deg = HOME_PITCH_DEG + 1.0
		_stage.default_distance_scale = HOME_DIST_SCALE * 1.06
		_stage.screen_shift_right = HOME_SHIFT_RIGHT - 0.08
		_stage.screen_shift_up = HOME_SHIFT_UP
		_stage.default_fov = HOME_FOV_DEG + 1.4
	else:
		_stage.default_yaw_deg = HOME_YAW_DEG
		_stage.default_pitch_deg = HOME_PITCH_DEG
		_stage.default_distance_scale = HOME_DIST_SCALE
		_stage.screen_shift_right = HOME_SHIFT_RIGHT
		_stage.screen_shift_up = HOME_SHIFT_UP
		_stage.default_fov = HOME_FOV_DEG
	_stage.default_distance = 6.3
	_stage.auto_rotate = false
	_stage.subtle_camera_drift = true
	add_child(_stage)

	_bg_container.gui_input.connect(
		func(ev: InputEvent) -> void:
			if not defer_boot_entrance and not _defer_return_entrance and not _is_launching_any_mode():
				_stage.handle_input(ev)
	)
	_race_btn.pressed.connect(
		func() -> void:
			if _is_any_overlay_open() or _is_launching_any_mode():
				return
			AudioManager.play_ui_click()
			open_race_select()
	)
	_roam_btn.pressed.connect(
		func() -> void:
			if _is_any_overlay_open() or _is_launching_any_mode():
				return
			AudioManager.play_ui_click()
			_launch_free_roam()
	)
	_garage_btn.pressed.connect(
		func() -> void:
			if _is_any_overlay_open() or _is_launching_any_mode():
				return
			AudioManager.play_ui_click()
			open_garage()
	)
	_settings_btn.pressed.connect(_toggle_settings)

	_setup_lobby_slide_slots()
	_setup_kinetic_fx()
	_wire_card_hover(_race_btn, 0)
	_wire_card_hover(_roam_btn, 1)
	_wire_card_hover(_garage_btn, 2)
	_wire_gear_hover()
	_wire_stat_bars()

	_build_car_loading_indicator()
	_build_garage_overlay()
	_build_settings_overlay()
	_build_race_select_overlay()

	_refresh_selected_car(
		true, not defer_boot_entrance and not _defer_return_entrance and not start_in_garage
	)

	if _defer_return_entrance:
		_set_lobby_hud_offscreen_immediate()
	elif start_in_garage:
		AudioManager.play_music_mode("frontend")
		_set_lobby_hud_offscreen_immediate()
		_garage_overlay.open(true)
	elif defer_boot_entrance:
		_set_lobby_hud_offscreen_immediate()
	else:
		AudioManager.play_music_mode("frontend")
		_animate_stat_bars(true)


func _process(delta: float) -> void:
	if defer_boot_entrance or _defer_return_entrance or _is_any_overlay_open() or _is_launching_any_mode():
		return
	_fx_elapsed += delta
	if _brand_accent_fx != null and _brand_block.modulate.a > 0.01:
		_brand_accent_fx.queue_redraw()
	if _spec_top_fx != null and _top_right_anchor != null and _top_right_anchor.modulate.a > 0.01:
		_spec_top_fx.queue_redraw()
	if _top_right_anchor != null and _top_right_anchor.modulate.a > 0.01:
		_queue_redraw_bars()


func is_hero_car_ready() -> bool:
	return _stage != null and not _stage.get_current_car_id().is_empty()


func play_boot_entrance(hud_delay: float = 0.22) -> void:
	if not defer_boot_entrance:
		return
	defer_boot_entrance = false
	AudioManager.play_music_mode("frontend")
	if _stage != null:
		_stage.auto_rotate = false
		_stage.subtle_camera_drift = true
		_stage.transition_to_preset(
			HOME_YAW_DEG,
			HOME_PITCH_DEG,
			HOME_DIST_SCALE,
			HOME_SHIFT_RIGHT,
			HOME_SHIFT_UP,
			HOME_FOV_DEG,
			false,
			4.0
		)
	if hud_delay > 0.0:
		await get_tree().create_timer(hud_delay).timeout
		if not is_inside_tree() or _is_any_overlay_open():
			return
	_animate_lobby_hud(true)
	_animate_stat_bars(true)
	_trigger_card_welcome_wave()


func play_return_entrance() -> void:
	if not _defer_return_entrance:
		return
	_defer_return_entrance = false
	AudioManager.play_music_mode("frontend")
	if _return_to_garage:
		_return_to_garage = false
		if _garage_overlay != null:
			_garage_overlay.open(false)
		return
	if _stage != null:
		_stage.auto_rotate = false
		_stage.subtle_camera_drift = true
		_stage.transition_to_preset(
			HOME_YAW_DEG,
			HOME_PITCH_DEG,
			HOME_DIST_SCALE,
			HOME_SHIFT_RIGHT,
			HOME_SHIFT_UP,
			HOME_FOV_DEG,
			false,
			4.6
		)
	_animate_lobby_hud(true)
	_animate_stat_bars(true)
	_trigger_card_welcome_wave()


func _unhandled_input(event: InputEvent) -> void:
	if defer_boot_entrance or _defer_return_entrance or _is_launching_any_mode():
		return
	if _race_select_overlay != null and _race_select_overlay.is_open():
		return
	if _garage_overlay != null and _garage_overlay.is_open():
		return
	if _settings_overlay != null and _settings_overlay.is_open():
		if event.is_action_pressed("game_pause"):
			_settings_overlay.close()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("drive_reset"):
		_stage.reset_view()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo:
			if k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
				AudioManager.play_ui_click()
				open_race_select()
			elif k.keycode == KEY_G:
				AudioManager.play_ui_click()
				open_garage()
			elif k.keycode == KEY_F:
				AudioManager.play_ui_click()
				_launch_free_roam()


func is_launching_free_roam() -> bool:
	return _is_launching_free_roam


func _is_launching_any_mode() -> bool:
	if _is_launching_free_roam:
		return true
	if _garage_overlay != null and _garage_overlay.is_launching_free_roam():
		return true
	return false


func _launch_free_roam() -> void:
	if _is_launching_any_mode() or defer_boot_entrance or _defer_return_entrance or _is_any_overlay_open():
		return
	_is_launching_free_roam = true
	_car_load_token += 1
	if _car_loading_card != null:
		_car_loading_card.visible = false

	_race_btn.disabled = true
	_roam_btn.disabled = true
	_garage_btn.disabled = true
	_settings_btn.disabled = true
	var roam_fx = _card_fx_map.get(_roam_btn, null)
	if roam_fx != null:
		roam_fx.trigger_sheen(0.32)

	_animate_lobby_hud(false)
	if _stage != null:
		_set_stage_active(true)
		_stage.transition_to_free_roam_launch(0.48)
	GameState.go_free_roam(_stage)


func _setup_kinetic_fx() -> void:
	# 1. Fullscreen sharp 0px viewport telemetry hairline + corner L-brackets (echoes BootLoading)
	_home_fx_canvas = Control.new()
	_home_fx_canvas.name = "HomeTelemetryFx"
	_home_fx_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_home_fx_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_home_fx_canvas.draw.connect(_draw_home_telemetry_fx)
	$UI.add_child(_home_fx_canvas)
	$UI.move_child(_home_fx_canvas, 0)

	# 2. Brand block top cyan architectural rule with gliding highlight + animated >>> chevrons
	_brand_accent_fx = Control.new()
	_brand_accent_fx.name = "BrandAccentFx"
	_brand_accent_fx.custom_minimum_size = Vector2(220.0, 12.0)
	_brand_accent_fx.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_brand_accent_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_brand_accent_fx.draw.connect(_draw_brand_accent_fx)
	_brand_block.add_child(_brand_accent_fx)
	_brand_block.move_child(_brand_accent_fx, 0)

	# 3. CarSpecCard crisp top 3px live accent rail & subtle gliding packet
	_spec_top_fx = Control.new()
	_spec_top_fx.name = "SpecTopAccentFx"
	_spec_top_fx.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_spec_top_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_spec_top_fx.draw.connect(_draw_spec_card_fx)
	_car_spec_card.add_child(_spec_top_fx)

	# 4. Crisp hover sheen on Settings square button
	var gear_fx := UiMotionFxScript.attach_card_fx(
		_settings_btn,
		UiMotionFxScript.COLOR_CYAN,
		Color(0.50, 0.94, 0.92, 0.28),
		3.0,
		0.0,
		0.0
	)
	gear_fx.show_rail = false
	gear_fx.show_top_bar = true


func _draw_home_telemetry_fx() -> void:
	UiMotionFxScript.draw_telemetry_frame(
		_home_fx_canvas, _fx_elapsed, UiMotionFxScript.COLOR_CYAN, 0.90, false, Vector2.ZERO, 20.0, 16.0
	)


func _draw_brand_accent_fx() -> void:
	var cy := 5.0
	var bar_w := 44.0
	var cyan := UiMotionFxScript.COLOR_CYAN
	_brand_accent_fx.draw_rect(Rect2(0.0, cy - 1.5, bar_w, 3.0), cyan, true)
	# Smooth gliding white-cyan packet along the rule
	var p := fmod(_fx_elapsed * 0.72, 1.8)
	if p < 1.0:
		var px := p * bar_w
		var pw := 14.0
		var x0 := clampf(px - pw * 0.5, 0.0, bar_w)
		var x1 := clampf(px + pw * 0.5, 0.0, bar_w)
		if x1 > x0:
			_brand_accent_fx.draw_rect(
				Rect2(x0, cy - 1.5, x1 - x0, 3.0), Color(0.94, 1.0, 1.0, 0.95), true
			)
	# Subtle animated triple chevrons beside the cyan accent rule
	UiMotionFxScript.draw_chevrons(
		_brand_accent_fx, Vector2(bar_w + 12.0, cy), _fx_elapsed, cyan, 3, 0.78, 9.5, 3.8
	)


func _draw_spec_card_fx() -> void:
	if _car_spec_card == null:
		return
	var card_sz := _car_spec_card.size
	if card_sz.x < 20.0 or card_sz.y < 20.0:
		return
	# Offset out of PanelContainer content_margin so accent rail sits flush on outer card edge
	var ox := -_spec_top_fx.position.x
	var oy := -_spec_top_fx.position.y
	var cyan := UiMotionFxScript.COLOR_CYAN
	# Razor-sharp 3px top accent bar flush across outer top edge of CarSpecCard
	_spec_top_fx.draw_rect(Rect2(ox, oy, card_sz.x, 3.0), cyan, true)
	var cycle := fmod(_fx_elapsed * 0.65, 2.8)
	if cycle < 1.0:
		var px := cycle * card_sz.x
		var pw := 48.0
		var x0 := clampf(px - pw * 0.5, 0.0, card_sz.x)
		var x1 := clampf(px + pw * 0.5, 0.0, card_sz.x)
		if x1 > x0:
			_spec_top_fx.draw_rect(
				Rect2(ox + x0, oy, x1 - x0, 3.0), Color(0.95, 1.0, 1.0, 0.92), true
			)
	# Crisp 5x5 pulsing live telemetry square tucked cleanly in outer top-right corner
	var pulse := 0.38 + 0.62 * (0.5 + 0.5 * sin(_fx_elapsed * 4.8))
	_spec_top_fx.draw_rect(
		Rect2(ox + card_sz.x - 13.0, oy + 8.0, 5.0, 5.0),
		Color(_car_accent_color.r, _car_accent_color.g, _car_accent_color.b, pulse),
		true
	)


func _trigger_card_welcome_wave() -> void:
	var btns: Array[Button] = [_race_btn, _roam_btn, _garage_btn]
	for i in range(btns.size()):
		var fx = _card_fx_map.get(btns[i], null)
		if fx != null:
			var delay := 0.24 + float(i) * 0.09
			var tw := create_tween()
			tw.tween_interval(delay)
			tw.tween_callback(func() -> void: fx.trigger_sheen(0.46))


func _wire_card_hover(btn: Button, idx: int = 0) -> void:
	var margin := btn.get_node_or_null("Margin") as Control
	var arrow := btn.get_node_or_null("Margin/VBox/BottomRow/ArrowWrap/ArrowRect") as Control
	var icon := btn.get_node_or_null("Margin/VBox/TopRow/IconWrap/IconRect") as Control
	if icon != null:
		icon.pivot_offset = Vector2(18.0, 18.0)

	# Attach 0px cyan left rail expansion + diagonal glossy sheen + architectural corner ticks
	# Staggered idle sheen creates a gentle wave down the 3 cards every 7.2s
	var fx := UiMotionFxScript.attach_card_fx(
		btn,
		UiMotionFxScript.COLOR_CYAN,
		Color(0.46, 0.92, 0.90, 0.24),
		4.0,
		7.2,
		5.4 - float(idx) * 0.32
	)
	_card_fx_map[btn] = fx

	btn.mouse_entered.connect(
		func() -> void:
			var prev_tw: Tween = _card_hover_tweens.get(btn, null)
			if prev_tw != null and prev_tw.is_valid():
				prev_tw.kill()
			var tw := create_tween().set_parallel(true)
			_card_hover_tweens[btn] = tw
			if arrow != null:
				tw.tween_property(arrow, "position:x", 11.0, 0.18).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			if margin != null:
				tw.tween_property(margin, "position:x", 5.0, 0.18).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			if icon != null:
				tw.tween_property(icon, "scale", Vector2(1.13, 1.13), 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
				tw.tween_property(icon, "rotation_degrees", 6.0, 0.18).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	)
	btn.mouse_exited.connect(
		func() -> void:
			var prev_tw: Tween = _card_hover_tweens.get(btn, null)
			if prev_tw != null and prev_tw.is_valid():
				prev_tw.kill()
			var tw := create_tween().set_parallel(true)
			_card_hover_tweens[btn] = tw
			if arrow != null:
				tw.tween_property(arrow, "position:x", 6.0, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			if margin != null:
				tw.tween_property(margin, "position:x", 0.0, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			if icon != null:
				tw.tween_property(icon, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
				tw.tween_property(icon, "rotation_degrees", 0.0, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	)
	btn.button_down.connect(
		func() -> void:
			if margin != null:
				var tw := create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
				tw.tween_property(margin, "position:x", 2.0, 0.06)
	)
	btn.button_up.connect(
		func() -> void:
			if margin != null and btn.is_hovered():
				var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
				tw.tween_property(margin, "position:x", 5.0, 0.12)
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
	var phase := 0.0
	match key:
		"accel":
			phase = 0.22
		"handling":
			phase = 0.44
		"nitro":
			phase = 0.66
	var val := float(_bar_display_values.get(key, _bar_values.get(key, 0.5)))
	UiMotionFxScript.draw_kinetic_stat_bar(
		ctrl,
		val,
		_fx_elapsed,
		is_cyan_gradient,
		BAR_TRACK_COLOR,
		BAR_SLATE_COLOR,
		-1.0,
		0.0,
		phase
	)


func _animate_stat_bars(from_zero: bool = false) -> void:
	if _bar_anim_tween != null and _bar_anim_tween.is_valid():
		_bar_anim_tween.kill()
	var keys := ["speed", "accel", "handling", "nitro"]
	if from_zero:
		for k in keys:
			_bar_display_values[k] = 0.05
		_queue_redraw_bars()
	_bars_primed = true
	_bar_anim_tween = create_tween().set_parallel(true)
	for i in range(keys.size()):
		var k: String = keys[i]
		var start_v := float(_bar_display_values.get(k, 0.06))
		var end_v := float(_bar_values.get(k, 0.5))
		var delay := (0.14 if from_zero else 0.02) + float(i) * 0.048
		_bar_anim_tween.tween_method(
			func(v: float) -> void:
				_bar_display_values[k] = v
				_queue_redraw_bars(),
			start_v,
			end_v,
			0.44 if from_zero else 0.34
		).set_delay(delay).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


func _format_lobby_car_name(car: Dictionary) -> String:
	var cid := str(car.get("id", ""))
	const DISPLAY_NAMES := {
		"FERRARI_488_CHALLENGE_EVO": "法拉利 488 Evo",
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


func _refresh_selected_car(load_stage_car: bool = true, animate_bars: bool = true) -> void:
	_current_car = GameState.get_selected_car()
	if _current_car.is_empty():
		return
	var car_id := str(_current_car["id"])
	var accent: Color = _current_car["accent"] as Color
	_car_accent_color = accent
	if _stage != null:
		_stage.set_accent_color(accent)

	var display_name := _format_lobby_car_name(_current_car)
	_car_name_label.text = display_name
	var title_sz := 30 if display_name.length() <= 14 else 26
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
	if animate_bars and _bars_primed:
		_animate_stat_bars(false)
	else:
		_bar_display_values["speed"] = target_speed
		_bar_display_values["accel"] = target_accel
		_bar_display_values["handling"] = target_handling
		_bar_display_values["nitro"] = target_nitro
		_queue_redraw_bars()

	if load_stage_car:
		_load_selected_car_async(car_id, str(_current_car["short_name"]), accent)


func _queue_redraw_bars() -> void:
	_bar_speed.queue_redraw()
	_bar_accel.queue_redraw()
	_bar_handling.queue_redraw()
	_bar_nitro.queue_redraw()


func _load_selected_car_async(car_id: String, short_name: String, accent: Color) -> void:
	_car_load_token += 1
	var tok := _car_load_token
	if _stage != null and _stage.get_current_car_id() == car_id:
		_car_loading_card.visible = false
		_stage.set_accent_color(accent)
		return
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
	_car_loading_card.offset_left = -400.0
	_car_loading_card.offset_right = -60.0
	_car_loading_card.offset_top = -114.0
	_car_loading_card.offset_bottom = -38.0

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1.0, 1.0, 1.0, 0.985)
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

	_car_loading_label = Label.new()
	_car_loading_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_car_loading_label.add_theme_font_override("font", BODY_FONT)
	_car_loading_label.add_theme_font_size_override("font_size", 22)
	_car_loading_label.add_theme_color_override("font_color", Color(0.14, 0.16, 0.21, 0.96))
	top_row.add_child(_car_loading_label)

	_car_loading_pct = Label.new()
	_car_loading_pct.add_theme_font_override("font", BODY_FONT)
	_car_loading_pct.add_theme_font_size_override("font_size", 22)
	_car_loading_pct.add_theme_color_override("font_color", BAR_SPEED_MID)
	top_row.add_child(_car_loading_pct)

	_car_loading_bar = ProgressBar.new()
	_car_loading_bar.custom_minimum_size = Vector2(0, 10)
	_car_loading_bar.max_value = 100.0
	_car_loading_bar.show_percentage = false
	_car_loading_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = BAR_TRACK_COLOR
	var fg := StyleBoxFlat.new()
	fg.bg_color = BAR_SPEED_RIGHT
	_car_loading_bar.add_theme_stylebox_override("background", bg)
	_car_loading_bar.add_theme_stylebox_override("fill", fg)
	vb.add_child(_car_loading_bar)

	$UI.add_child(_car_loading_card)


func _set_car_loading_progress(ratio: float, text: String) -> void:
	var clamped := clampf(ratio, 0.0, 1.0)
	_car_loading_label.text = text
	_car_loading_pct.text = "%d%%" % int(round(clamped * 100.0))
	_car_loading_bar.value = clamped * 100.0


func _is_any_overlay_open() -> bool:
	if _settings_overlay != null and _settings_overlay.is_open():
		return true
	if _garage_overlay != null and _garage_overlay.is_open():
		return true
	if _race_select_overlay != null and _race_select_overlay.is_open():
		return true
	return false


func open_garage(immediate_camera: bool = false) -> void:
	if _garage_overlay == null:
		return
	if _settings_overlay != null and _settings_overlay.is_open():
		_settings_overlay.close()
	if _race_select_overlay != null and _race_select_overlay.is_open():
		if _garage_overlay.is_open():
			_race_select_return_to_garage = true
			_race_select_overlay.close()
			return
		_race_select_return_to_garage = false
		_race_select_overlay.close()
	_garage_overlay.open(immediate_camera)


func open_race_select() -> void:
	if _race_select_overlay == null:
		return
	if _settings_overlay != null and _settings_overlay.is_open():
		_settings_overlay.close()
	if _garage_overlay != null and _garage_overlay.is_open():
		_open_race_select_from_garage()
		return
	_race_select_return_to_garage = false
	_race_select_overlay.set_back_button_text("返回主页")
	_race_select_overlay.open()


func _open_race_select_from_garage() -> void:
	if _race_select_overlay == null:
		return
	_race_select_return_to_garage = true
	_race_select_overlay.set_back_button_text("返回车库")
	if _garage_overlay != null:
		_garage_overlay.set_hud_hidden_for_sub_overlay(true)
	_race_select_overlay.open()


func return_to_lobby() -> void:
	_race_select_return_to_garage = false
	if _race_select_overlay != null and _race_select_overlay.is_open():
		_race_select_overlay.close()
	if _garage_overlay != null and _garage_overlay.is_open():
		_garage_overlay.close()
	if _settings_overlay != null and _settings_overlay.is_open():
		_settings_overlay.close()


func _toggle_settings() -> void:
	if _is_launching_any_mode():
		return
	if _race_select_overlay != null and _race_select_overlay.is_open():
		return
	if _garage_overlay != null and _garage_overlay.is_open():
		return
	if _settings_overlay != null:
		_settings_overlay.toggle()


func _setup_lobby_slide_slots() -> void:
	_wrap_in_vbox_slot(_brand_block)
	_wrap_in_vbox_slot(_race_btn)
	_wrap_in_vbox_slot(_roam_btn)
	_wrap_in_vbox_slot(_garage_btn)
	_left_slide_nodes = [_brand_block, _race_btn, _roam_btn, _garage_btn]
	_top_right_anchor = _wrap_in_fullscreen_anchor(_top_right_row, "TopRightSlideAnchor")


func _wrap_in_vbox_slot(ctrl: Control) -> Control:
	var parent := ctrl.get_parent()
	var idx := ctrl.get_index()
	var slot := Control.new()
	slot.name = "%sSlideSlot" % ctrl.name
	slot.custom_minimum_size = ctrl.get_combined_minimum_size()
	slot.size_flags_horizontal = ctrl.size_flags_horizontal
	slot.size_flags_vertical = ctrl.size_flags_vertical
	slot.clip_contents = false
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(slot)
	parent.move_child(slot, idx)
	ctrl.reparent(slot, false)
	ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ctrl.minimum_size_changed.connect(
		func() -> void: slot.custom_minimum_size = ctrl.get_combined_minimum_size()
	)
	return slot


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


func _transition_stage_to_home(immediate: bool = false) -> void:
	if _stage == null:
		return
	_stage.auto_rotate = false
	_stage.subtle_camera_drift = true
	_stage.transition_to_preset(
		HOME_YAW_DEG,
		HOME_PITCH_DEG,
		HOME_DIST_SCALE,
		HOME_SHIFT_RIGHT,
		HOME_SHIFT_UP,
		HOME_FOV_DEG,
		immediate,
		5.8
	)


func _set_lobby_hud_offscreen_immediate() -> void:
	for node in _left_slide_nodes:
		node.position.x = LOBBY_LEFT_OFF_X
		node.modulate.a = 0.0
	if _top_right_anchor != null:
		_top_right_anchor.position.x = LOBBY_RIGHT_OFF_X
		_top_right_anchor.modulate.a = 0.0
	if _home_fx_canvas != null:
		_home_fx_canvas.modulate.a = 0.0


func _build_garage_overlay() -> void:
	_garage_overlay = GARAGE_SCENE.instantiate() as GarageScreenScript
	_garage_overlay.overlay_mode = true
	_garage_overlay.set_shared_stage(_stage)
	_garage_overlay.opened.connect(
		func() -> void:
			_car_load_token += 1
			if _car_loading_card != null:
				_car_loading_card.visible = false
			_animate_lobby_hud(false)
	)
	_garage_overlay.car_selection_changed.connect(
		func(_car_id: String) -> void: _refresh_selected_car(false)
	)
	_garage_overlay.race_select_requested.connect(_open_race_select_from_garage)
	_garage_overlay.closing.connect(
		func() -> void:
			_set_stage_active(true)
			_transition_stage_to_home(false)
			_refresh_selected_car(true, true)
			_on_overlay_closed()
	)
	$UI.add_child(_garage_overlay)


func _build_settings_overlay() -> void:
	_settings_overlay = SettingsOverlay.new()
	(
		_settings_overlay
		. set_shortcuts(
			[
				{"key": "Enter", "label": "赛事"},
				{"key": "F", "label": "自由模式"},
				{"key": "G", "label": "车库"},
				{"key": "N", "label": "切换时段"},
				{"key": "R", "label": "复位视角"},
				{"key": "ESC", "label": "返回"},
			]
		)
	)
	_settings_overlay.opened.connect(_animate_lobby_hud.bind(false))
	_settings_overlay.closed.connect(_on_overlay_closed)
	$UI.add_child(_settings_overlay)


func _build_race_select_overlay() -> void:
	_race_select_overlay = RaceSelectScreenScript.new()
	_race_select_overlay.overlay_mode = true
	_race_select_overlay.back_button_text = "返回主页"
	_race_select_overlay.opened.connect(
		func() -> void:
			if not _race_select_return_to_garage:
				_animate_lobby_hud(false)
	)
	_race_select_overlay.opened_settled.connect(
		func() -> void:
			if _race_select_overlay != null and _race_select_overlay.is_open():
				_set_stage_active(false)
	)
	_race_select_overlay.closing.connect(
		func() -> void:
			_set_stage_active(true)
			if (
				_race_select_return_to_garage
				and _garage_overlay != null
				and _garage_overlay.is_open()
			):
				_race_select_return_to_garage = false
				_garage_overlay.set_hud_hidden_for_sub_overlay(false)
			else:
				_race_select_return_to_garage = false
				_on_overlay_closed()
	)
	$UI.add_child(_race_select_overlay)


func _on_overlay_closed() -> void:
	if _is_any_overlay_open():
		return
	_animate_lobby_hud(true)


func _animate_lobby_hud(show_hud: bool) -> void:
	if _lobby_ui_tween != null and _lobby_ui_tween.is_valid():
		_lobby_ui_tween.kill()
	_lobby_ui_tween = create_tween().set_parallel(true)

	var count := _left_slide_nodes.size()
	if show_hud:
		for i in range(count):
			var node := _left_slide_nodes[i]
			var delay := 0.08 + float(i) * 0.036
			(
				_lobby_ui_tween
				. tween_property(node, "position:x", 0.0, 0.34)
				. set_delay(delay)
				. set_trans(Tween.TRANS_EXPO)
				. set_ease(Tween.EASE_OUT)
			)
			(
				_lobby_ui_tween
				. tween_property(node, "modulate:a", 1.0, 0.20)
				. set_delay(delay)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_OUT)
			)
		if _top_right_anchor != null:
			(
				_lobby_ui_tween
				. tween_property(_top_right_anchor, "position:x", 0.0, 0.32)
				. set_delay(0.10)
				. set_trans(Tween.TRANS_EXPO)
				. set_ease(Tween.EASE_OUT)
			)
			(
				_lobby_ui_tween
				. tween_property(_top_right_anchor, "modulate:a", 1.0, 0.20)
				. set_delay(0.10)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_OUT)
			)
		if _home_fx_canvas != null:
			(
				_lobby_ui_tween
				. tween_property(_home_fx_canvas, "modulate:a", 1.0, 0.26)
				. set_delay(0.10)
				. set_trans(Tween.TRANS_CUBIC)
				. set_ease(Tween.EASE_OUT)
			)
	else:
		for i in range(count):
			var node := _left_slide_nodes[i]
			var delay := float(count - 1 - i) * 0.016
			(
				_lobby_ui_tween
				. tween_property(node, "position:x", LOBBY_LEFT_OFF_X, 0.22)
				. set_delay(delay)
				. set_trans(Tween.TRANS_QUAD)
				. set_ease(Tween.EASE_IN)
			)
			(
				_lobby_ui_tween
				. tween_property(node, "modulate:a", 0.0, 0.16)
				. set_delay(delay)
				. set_trans(Tween.TRANS_QUAD)
				. set_ease(Tween.EASE_IN)
			)
		if _top_right_anchor != null:
			(
				_lobby_ui_tween
				. tween_property(_top_right_anchor, "position:x", LOBBY_RIGHT_OFF_X, 0.22)
				. set_trans(Tween.TRANS_QUAD)
				. set_ease(Tween.EASE_IN)
			)
			(
				_lobby_ui_tween
				. tween_property(_top_right_anchor, "modulate:a", 0.0, 0.16)
				. set_trans(Tween.TRANS_QUAD)
				. set_ease(Tween.EASE_IN)
			)
		if _home_fx_canvas != null:
			(
				_lobby_ui_tween
				. tween_property(_home_fx_canvas, "modulate:a", 0.0, 0.16)
				. set_trans(Tween.TRANS_QUAD)
				. set_ease(Tween.EASE_IN)
			)
