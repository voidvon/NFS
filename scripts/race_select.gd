class_name RaceSelectScreen
extends Control

signal opened
signal opened_settled
signal closing
signal closed
signal loading_intro_settled

const TITLE_FONT: Font = preload("res://resources/race_select_title_font.tres")
const UI_FONT: Font = preload("res://resources/race_select_ui_font.tres")
const UI_BOLD_FONT: Font = preload("res://resources/race_select_ui_bold_font.tres")
const NUMERIC_FONT: Font = preload("res://resources/hud_numeric_font.tres")
const BODY_FONT: Font = preload("res://resources/racing_font.tres")
const RACE_BG_SHADER: Shader = preload("res://shaders/race_select_backdrop.gdshader")
const UiMotionFxScript = preload("res://scripts/ui_motion_fx.gd")

const ICON_ARROW_LEFT: Texture2D = preload("res://assets/ui/race_select/icon_arrow_left.svg")
const ICON_ARROW_RIGHT: Texture2D = preload("res://assets/ui/home/icon_arrow_right.svg")
const ICON_SETTINGS: Texture2D = preload("res://assets/ui/home/icon_settings.svg")
const ICON_LOCK: Texture2D = preload("res://assets/ui/race_select/icon_lock.svg")
const ICON_STAR_FILLED: Texture2D = preload("res://assets/ui/race_select/icon_star_filled.svg")
const ICON_STAR_EMPTY: Texture2D = preload("res://assets/ui/race_select/icon_star_empty.svg")

const BASE_DARK_BG := Color(0.067, 0.090, 0.110, 1.0)

const CARD_GAP := 16
const CARD_MIN_W := 224.0
const CARD_SELECTED_H := 212.0
const CARD_UNSELECTED_H := 166.0

const HERO_SLIDE_OFF_X := -780.0
const TOP_RIGHT_SLIDE_OFF_X := 420.0
const BOTTOM_SLIDE_OFF_Y := 310.0

const HERO_ACCENT_WIDTH := 220.0
const LOADING_BAR_WIDTH := UiMotionFxScript.SegmentedLoadingModule.DEFAULT_WIDTH
const LOADING_SEGMENT_COUNT := 36
const LOADING_INTRO_SETTLE_SEC := 0.42

static var _shared_tex_cache: Dictionary = {}

@export var overlay_mode: bool = false
@export var back_button_text: String = "返回主页"
@export var play_standalone_intro: bool = true

var _stages: Array[Dictionary] = []
var _selected_idx: int = 0
var _card_entries: Array[Dictionary] = []

var _is_open: bool = false
var _is_animating: bool = false
var _is_launching_race: bool = false
var _is_revealing_race: bool = false
var _loading_intro_settled: bool = false
var _transition_tween: Tween = null
var _pending_tex_paths: Array[String] = []
var _preload_started: bool = false

# Background & scrim nodes
var _bg_layer: Control
var _stage_bg_shader_rect: ColorRect
var _stage_bg_mat: ShaderMaterial
var _active_bg_tex: Texture2D = null
var _empty_bg_backdrop: TextureRect
var _left_scrim: TextureRect
var _bot_scrim: TextureRect
var _loading_scrim: TextureRect
var _race_fx_canvas: Control
var _bg_fade_tween: Tween
var _bg_blend: float = 1.0
var _bg_switch_dir: float = 1.0
var _bg_switch_flash: float = 0.0
var _loading_focus: float = 0.0
var _fx_elapsed: float = 0.0
var _stage_age: float = 10.0

# In-place Variant A loading UI nodes & state (reuses shared SegmentedLoadingModule)
var _loading_layer: Control
var _loading_module: UiMotionFxScript.SegmentedLoadingModule
var _loading_tip_anchor: Control
var _loading_tip_card: PanelContainer
var _loading_tip_label: Label
var _ready_seam: ColorRect
var _loading_morph_tween: Tween = null
var _loading_reveal_tween: Tween = null

# Top-right nav nodes
var _top_right_anchor: Control
var _top_right_nav: HBoxContainer
var _back_btn: Button
var _back_arrow: TextureRect
var _back_lbl: Label
var _settings_btn: Button
var _gear_icon: TextureRect
var _settings_dim_tween: Tween = null

# Hero section nodes
var _hero_anchor: Control
var _hero_root: Control
var _hero_accent_fx: Control
var _hero_slide_items: Array[Dictionary] = []
var _hero_switch_tween: Tween = null
var _kicker_label: Label
var _hero_title_label: Label
var _subtitle_en_label: Label
var _meta_row: HBoxContainer
var _meta_left_label: Label
var _stars_row: HBoxContainer
var _meta_right_label: Label
var _enter_btn: Button
var _enter_btn_fx: UiMotionFxScript.CardSheenOverlay
var _enter_btn_label: Label
var _enter_btn_arrow_wrap: Control
var _enter_btn_arrow: TextureRect
var _enter_btn_lock: TextureRect
var _record_card: PanelContainer
var _record_kicker_label: Label
var _record_value_label: Label

# Bottom carousel nodes
var _bottom_anchor: Control
var _bottom_wrap: Control
var _section_label: Label
var _cards_scroll: ScrollContainer
var _cards_scroll_tween: Tween = null
var _connector_canvas: Control
var _cards_row: HBoxContainer

# Reusable styles
var _sb_card_selected: StyleBoxFlat
var _sb_card_unselected: StyleBoxFlat
var _sb_card_unselected_hover: StyleBoxFlat
var _sb_preview_selected: StyleBoxFlat
var _sb_preview_unselected: StyleBoxFlat
var _sb_cta_unlocked: StyleBoxFlat
var _sb_cta_unlocked_hover: StyleBoxFlat
var _sb_cta_unlocked_pressed: StyleBoxFlat
var _sb_cta_locked: StyleBoxFlat

# Full-screen animated settings overlay (shared with Home screen)
var _settings_overlay: SettingsOverlay


func _ready() -> void:
	name = "RaceSelect" if not overlay_mode else "RaceSelectOverlay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP if overlay_mode else Control.MOUSE_FILTER_PASS

	_stages = GameState.get_race_stages()
	_selected_idx = clampi(GameState.selected_race_stage_index, 0, maxi(_stages.size() - 1, 0))

	_init_styleboxes()
	_build_background_layers()
	_build_top_right_controls()
	_build_hero_block()
	_build_stage_selector_strip()
	_build_loading_ui()
	_build_settings_overlay()

	if not resized.is_connected(_on_viewport_resized):
		resized.connect(_on_viewport_resized)

	_apply_stage_selection(_selected_idx, false)
	if not GameState.progress_changed.is_connected(_on_progress_changed):
		GameState.progress_changed.connect(_on_progress_changed)

	if overlay_mode:
		_is_open = false
		visible = false
		_set_offscreen_state()
		call_deferred("start_background_preload")
	else:
		_is_open = true
		visible = true
		AudioManager.play_music_mode("frontend")
		start_background_preload()
		if play_standalone_intro:
			_play_standalone_intro_deferred()


func _exit_tree() -> void:
	if GameState.progress_changed.is_connected(_on_progress_changed):
		GameState.progress_changed.disconnect(_on_progress_changed)


func _on_progress_changed() -> void:
	_apply_stage_selection(_selected_idx, false)


func _update_process_state() -> void:
	set_process(
		not _pending_tex_paths.is_empty() or _is_open or _is_animating or _is_launching_race
	)


func _process(delta: float) -> void:
	if _is_open or _is_animating or _is_launching_race:
		_fx_elapsed += delta
		_stage_age += delta
		if _is_launching_race and _loading_module != null:
			_loading_module.tick(delta, _fx_elapsed)
		if _stage_bg_mat != null:
			var disp_p := _loading_module.get_displayed_progress() if _loading_module != null else 0.0
			_stage_bg_mat.set_shader_parameter("time_sec", _fx_elapsed)
			_stage_bg_mat.set_shader_parameter("stage_age", _stage_age)
			_stage_bg_mat.set_shader_parameter("blend", _bg_blend)
			_stage_bg_mat.set_shader_parameter("switch_dir", _bg_switch_dir)
			_stage_bg_mat.set_shader_parameter("switch_flash", _bg_switch_flash)
			_stage_bg_mat.set_shader_parameter("loading_focus", _loading_focus)
			_stage_bg_mat.set_shader_parameter("loading_progress", disp_p)
			_stage_bg_mat.set_shader_parameter("viewport_size", size)
		if _hero_accent_fx != null and _hero_anchor != null and _hero_anchor.modulate.a > 0.01:
			_hero_accent_fx.queue_redraw()
		if (
			not _is_launching_race
			and _connector_canvas != null
			and _connector_canvas.modulate.a > 0.01
		):
			_connector_canvas.queue_redraw()

	if _pending_tex_paths.is_empty():
		_update_process_state()
		return
	var i := _pending_tex_paths.size() - 1
	while i >= 0:
		var path := _pending_tex_paths[i]
		if _shared_tex_cache.has(path):
			_pending_tex_paths.remove_at(i)
			_on_texture_ready(path, _shared_tex_cache[path] as Texture2D)
			i -= 1
			continue
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_LOADED:
			var res := ResourceLoader.load_threaded_get(path) as Texture2D
			_pending_tex_paths.remove_at(i)
			if res != null:
				_shared_tex_cache[path] = res
				_on_texture_ready(path, res)
		elif st == ResourceLoader.THREAD_LOAD_FAILED or st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			_pending_tex_paths.remove_at(i)
			var fallback := load(path) as Texture2D
			if fallback != null:
				_shared_tex_cache[path] = fallback
				_on_texture_ready(path, fallback)
		i -= 1
	_update_process_state()


func is_open() -> bool:
	return _is_open


func set_back_button_text(txt: String) -> void:
	back_button_text = txt
	if _back_lbl != null:
		_back_lbl.text = txt
	if _back_btn != null:
		_back_btn.tooltip_text = "%s (ESC)" % txt


func start_background_preload() -> void:
	if _preload_started:
		return
	_preload_started = true
	var ordered_paths: Array[String] = []
	# Prioritize active stage background & curve thumbnail first for instant reveal
	if _selected_idx >= 0 and _selected_idx < _stages.size():
		var active_stage := _stages[_selected_idx]
		_append_unique_path(ordered_paths, str(active_stage.get("bg_texture", "")))
		_append_unique_path(ordered_paths, str(active_stage.get("thumb_texture", "")))
	# Next: all lightweight SVG curve thumbnails
	for st in _stages:
		_append_unique_path(ordered_paths, str(st.get("thumb_texture", "")))
	# Finally: remaining stage background photos
	for st in _stages:
		_append_unique_path(ordered_paths, str(st.get("bg_texture", "")))

	var use_sub_threads := not OS.has_feature("web")
	for path in ordered_paths:
		if _shared_tex_cache.has(path):
			_on_texture_ready(path, _shared_tex_cache[path] as Texture2D)
			continue
		if not ResourceLoader.exists(path):
			continue
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			var err := ResourceLoader.load_threaded_request(path, "Texture2D", use_sub_threads)
			if err != OK:
				var sync_tex := load(path) as Texture2D
				if sync_tex != null:
					_shared_tex_cache[path] = sync_tex
					_on_texture_ready(path, sync_tex)
				continue
		if not _pending_tex_paths.has(path):
			_pending_tex_paths.append(path)
	_update_process_state()


func _append_unique_path(arr: Array[String], path: String) -> void:
	if not path.is_empty() and not arr.has(path):
		arr.append(path)


func _on_texture_ready(path: String, tex: Texture2D) -> void:
	if tex == null:
		return
	for entry in _card_entries:
		var ci := int(entry["index"])
		if ci < 0 or ci >= _stages.size():
			continue
		var st := _stages[ci]
		var is_sel := ci == _selected_idx
		if str(st.get("bg_texture", "")) == path:
			var bg_thumb := entry["bg_thumb_tex"] as TextureRect
			var curve_margin := entry["curve_margin"] as MarginContainer
			bg_thumb.texture = tex
			if is_sel:
				bg_thumb.visible = true
				curve_margin.visible = false
		if str(st.get("thumb_texture", "")) == path:
			var curve_thumb := entry["curve_thumb_tex"] as TextureRect
			var curve_margin := entry["curve_margin"] as MarginContainer
			var bg_thumb := entry["bg_thumb_tex"] as TextureRect
			curve_thumb.texture = tex
			curve_thumb.visible = true
			if not is_sel or bg_thumb.texture == null:
				curve_margin.visible = true

	if _selected_idx >= 0 and _selected_idx < _stages.size():
		var active_bg := str(_stages[_selected_idx].get("bg_texture", ""))
		if active_bg == path and _active_bg_tex != tex:
			_set_hero_background_texture(tex, visible and _is_open, 1.0)


func open() -> void:
	if _is_open and overlay_mode:
		return
	var starting_fresh := not visible
	_is_open = true
	_is_animating = true
	_stage_age = 0.0
	_update_process_state()
	start_background_preload()

	_selected_idx = clampi(GameState.selected_race_stage_index, 0, maxi(_stages.size() - 1, 0))
	_apply_stage_selection(_selected_idx, false)

	if _transition_tween != null and _transition_tween.is_valid():
		_transition_tween.kill()
	if _hero_switch_tween != null and _hero_switch_tween.is_valid():
		_hero_switch_tween.kill()
	if _settings_dim_tween != null and _settings_dim_tween.is_valid():
		_settings_dim_tween.kill()

	_hero_anchor.modulate.a = 1.0
	_bottom_anchor.modulate.a = 1.0
	_hero_anchor.position = Vector2.ZERO
	_bottom_anchor.position = Vector2.ZERO

	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_bg_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	if starting_fresh:
		_set_offscreen_state()

	_play_enter_animation()
	opened.emit()


func close() -> void:
	if _is_launching_race:
		return
	if not overlay_mode:
		if not _is_open:
			return
		_is_open = false
		_is_animating = true
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_enter_btn.disabled = true
		_back_btn.disabled = true
		_settings_btn.disabled = true
		AudioManager.play_ui_back()
		_slide_out_ui_only()
		await get_tree().create_timer(0.20, true).timeout
		if is_inside_tree():
			GameState.go_home()
		return
	if not _is_open:
		return
	if _settings_overlay != null and _settings_overlay.is_open():
		_settings_overlay.close()
	_is_open = false
	_is_animating = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	AudioManager.play_ui_back()
	closing.emit()

	if _transition_tween != null and _transition_tween.is_valid():
		_transition_tween.kill()
	if _hero_switch_tween != null and _hero_switch_tween.is_valid():
		_hero_switch_tween.kill()

	_transition_tween = create_tween().set_parallel(true)

	# 1. Hero items reverse-stagger out to the left edge
	var hero_count := _hero_slide_items.size()
	for i in range(hero_count):
		var item := _hero_slide_items[i]
		var node := item["node"] as Control
		var rest_x := float(item["rest_x"])
		var delay := float(hero_count - 1 - i) * 0.014
		_tw(
			_transition_tween,
			node,
			"position:x",
			rest_x + HERO_SLIDE_OFF_X,
			0.22,
			delay,
			Tween.TRANS_QUAD,
			Tween.EASE_IN
		)
		_tw(_transition_tween, node, "modulate:a", 0.0, 0.16, delay, Tween.TRANS_QUAD, Tween.EASE_IN)

	# 2. Top-right nav slides out to the right edge
	_tw(
		_transition_tween,
		_top_right_anchor,
		"position:x",
		TOP_RIGHT_SLIDE_OFF_X,
		0.20,
		0.0,
		Tween.TRANS_QUAD,
		Tween.EASE_IN
	)
	_tw(
		_transition_tween,
		_top_right_anchor,
		"modulate:a",
		0.0,
		0.15,
		0.0,
		Tween.TRANS_QUAD,
		Tween.EASE_IN
	)

	# 3. Bottom connector dots fade immediately; cards & section header slide out downward
	_tw(_transition_tween, _connector_canvas, "modulate:a", 0.0, 0.10, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(
		_transition_tween,
		_section_label,
		"position:y",
		BOTTOM_SLIDE_OFF_Y,
		0.20,
		0.02,
		Tween.TRANS_QUAD,
		Tween.EASE_IN
	)
	_tw(_transition_tween, _section_label, "modulate:a", 0.0, 0.15, 0.02, Tween.TRANS_QUAD, Tween.EASE_IN)

	var card_count := _card_entries.size()
	for i in range(card_count):
		var btn := _card_entries[i]["button"] as Control
		var delay := float(card_count - 1 - i) * 0.012
		_tw_card_slide_y(
			_transition_tween,
			btn,
			BOTTOM_SLIDE_OFF_Y,
			0.22,
			delay,
			Tween.TRANS_QUAD,
			Tween.EASE_IN
		)
		_tw(_transition_tween, btn, "modulate:a", 0.0, 0.15, delay, Tween.TRANS_QUAD, Tween.EASE_IN)

	# 4. Full-bleed stage backdrop fades out to reveal Home / Garage showroom underneath
	_tw(
		_transition_tween,
		_bg_layer,
		"modulate:a",
		0.0,
		0.26,
		0.05,
		Tween.TRANS_CUBIC,
		Tween.EASE_IN_OUT
	)

	_transition_tween.chain().tween_callback(
		func() -> void:
			_is_animating = false
			if not _is_open:
				visible = false
				_update_process_state()
				closed.emit()
	)


func _slide_out_ui_only() -> void:
	if _transition_tween != null and _transition_tween.is_valid():
		_transition_tween.kill()
	if _hero_switch_tween != null and _hero_switch_tween.is_valid():
		_hero_switch_tween.kill()
	_transition_tween = create_tween().set_parallel(true)
	var hero_count := _hero_slide_items.size()
	for i in range(hero_count):
		var item := _hero_slide_items[i]
		var node := item["node"] as Control
		var rest_x := float(item["rest_x"])
		var delay := float(hero_count - 1 - i) * 0.010
		_tw(_transition_tween, node, "position:x", rest_x + HERO_SLIDE_OFF_X, 0.18, delay, Tween.TRANS_QUAD, Tween.EASE_IN)
		_tw(_transition_tween, node, "modulate:a", 0.0, 0.13, delay, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_transition_tween, _top_right_anchor, "position:x", TOP_RIGHT_SLIDE_OFF_X, 0.16, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_transition_tween, _top_right_anchor, "modulate:a", 0.0, 0.12, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_transition_tween, _connector_canvas, "modulate:a", 0.0, 0.08, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_transition_tween, _section_label, "position:y", BOTTOM_SLIDE_OFF_Y, 0.16, 0.01, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_transition_tween, _section_label, "modulate:a", 0.0, 0.12, 0.01, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_transition_tween, _left_scrim, "modulate:a", 0.0, 0.16, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	if _race_fx_canvas != null:
		_tw(_transition_tween, _race_fx_canvas, "modulate:a", 0.0, 0.14, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	var card_count := _card_entries.size()
	for i in range(card_count):
		var btn := _card_entries[i]["button"] as Control
		var delay := float(card_count - 1 - i) * 0.008
		_tw_card_slide_y(_transition_tween, btn, BOTTOM_SLIDE_OFF_Y, 0.18, delay, Tween.TRANS_QUAD, Tween.EASE_IN)
		_tw(_transition_tween, btn, "modulate:a", 0.0, 0.12, delay, Tween.TRANS_QUAD, Tween.EASE_IN)


func _play_standalone_intro_deferred() -> void:
	_set_offscreen_state()
	_bg_layer.modulate.a = 1.0
	if LoadingOverlay.is_showing():
		await LoadingOverlay.reveal_started
		if not is_inside_tree():
			return
	else:
		await get_tree().process_frame
		if not is_inside_tree():
			return
	_is_animating = true
	_play_enter_animation(false)


func _set_offscreen_state() -> void:
	_bg_layer.modulate.a = 0.0
	for item in _hero_slide_items:
		var node := item["node"] as Control
		node.position.x = float(item["rest_x"]) + HERO_SLIDE_OFF_X
		node.modulate.a = 0.0
	_top_right_anchor.position.x = TOP_RIGHT_SLIDE_OFF_X
	_top_right_anchor.modulate.a = 0.0
	_section_label.position.y = BOTTOM_SLIDE_OFF_Y
	_section_label.modulate.a = 0.0
	_connector_canvas.modulate.a = 0.0
	for entry in _card_entries:
		var btn := entry["button"] as Control
		_set_card_slide_y(btn, BOTTOM_SLIDE_OFF_Y)
		btn.modulate.a = 0.0


func _play_enter_animation(fade_bg: bool = true) -> void:
	if _transition_tween != null and _transition_tween.is_valid():
		_transition_tween.kill()
	if _hero_switch_tween != null and _hero_switch_tween.is_valid():
		_hero_switch_tween.kill()
	_transition_tween = create_tween().set_parallel(true)

	# 1. Stage photo backdrop smoothly fades in after brief lead-in so outgoing buttons visibly exit
	if fade_bg:
		_tw(
			_transition_tween,
			_bg_layer,
			"modulate:a",
			1.0,
			0.28,
			0.06,
			Tween.TRANS_CUBIC,
			Tween.EASE_OUT
		)

	# 2. Left hero block elements stagger-slide in from outside the left viewport edge
	for i in range(_hero_slide_items.size()):
		var item := _hero_slide_items[i]
		var node := item["node"] as Control
		var rest_x := float(item["rest_x"])
		var delay := 0.08 + float(i) * 0.032
		_tw(
			_transition_tween,
			node,
			"position:x",
			rest_x,
			0.34,
			delay,
			Tween.TRANS_EXPO,
			Tween.EASE_OUT
		)
		_tw(
			_transition_tween,
			node,
			"modulate:a",
			1.0,
			0.20,
			delay,
			Tween.TRANS_CUBIC,
			Tween.EASE_OUT
		)

	# 3. Top-right navigation slides in from outside the right viewport edge
	_tw(
		_transition_tween,
		_top_right_anchor,
		"position:x",
		0.0,
		0.30,
		0.09,
		Tween.TRANS_EXPO,
		Tween.EASE_OUT
	)
	_tw(
		_transition_tween,
		_top_right_anchor,
		"modulate:a",
		1.0,
		0.20,
		0.09,
		Tween.TRANS_CUBIC,
		Tween.EASE_OUT
	)

	# 4. Bottom section header & 8 stage cards cascade up from outside the bottom viewport edge
	_tw(
		_transition_tween,
		_section_label,
		"position:y",
		0.0,
		0.30,
		0.09,
		Tween.TRANS_EXPO,
		Tween.EASE_OUT
	)
	_tw(
		_transition_tween,
		_section_label,
		"modulate:a",
		1.0,
		0.18,
		0.09,
		Tween.TRANS_CUBIC,
		Tween.EASE_OUT
	)

	for i in range(_card_entries.size()):
		var btn := _card_entries[i]["button"] as Control
		var delay := 0.10 + float(i) * 0.022
		_tw_card_slide_y(
			_transition_tween,
			btn,
			0.0,
			0.34,
			delay,
			Tween.TRANS_EXPO,
			Tween.EASE_OUT
		)
		_tw(
			_transition_tween,
			btn,
			"modulate:a",
			1.0,
			0.20,
			delay,
			Tween.TRANS_CUBIC,
			Tween.EASE_OUT
		)

	_tw(
		_transition_tween,
		_connector_canvas,
		"modulate:a",
		1.0,
		0.20,
		0.28,
		Tween.TRANS_CUBIC,
		Tween.EASE_OUT
	)

	_transition_tween.chain().tween_callback(
		func() -> void:
			_is_animating = false
			if _is_open:
				for entry in _card_entries:
					var b := entry["button"] as Control
					b.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
				_connector_canvas.queue_redraw()
				if _enter_btn_fx != null and GameState.is_race_stage_unlocked(_selected_idx):
					_enter_btn_fx.trigger_sheen(0.52)
				opened_settled.emit()
	)


func _tw(
	tw: Tween,
	obj: Object,
	prop: String,
	val: Variant,
	dur: float,
	delay: float,
	trans: Tween.TransitionType,
	ease_type: Tween.EaseType
) -> void:
	var tweener := tw.tween_property(obj, prop, val, dur).set_trans(trans).set_ease(ease_type)
	if delay > 0.0:
		tweener.set_delay(delay)


func _set_card_slide_y(btn: Control, y: float) -> void:
	btn.offset_left = 0.0
	btn.offset_right = 0.0
	btn.offset_top = y
	btn.offset_bottom = y


func _tw_card_slide_y(
	tw: Tween,
	btn: Control,
	target_y: float,
	dur: float,
	delay: float,
	trans: Tween.TransitionType,
	ease_type: Tween.EaseType
) -> void:
	btn.offset_left = 0.0
	btn.offset_right = 0.0
	_tw(tw, btn, "offset_top", target_y, dur, delay, trans, ease_type)
	_tw(tw, btn, "offset_bottom", target_y, dur, delay, trans, ease_type)


func _input(event: InputEvent) -> void:
	if _is_launching_race and not _is_revealing_race:
		if event is InputEventKey or event is InputEventMouseButton:
			var vp := get_viewport()
			if vp != null:
				vp.set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if _is_launching_race:
		return
	if overlay_mode and not _is_open:
		return
	if _settings_overlay != null and _settings_overlay.is_open():
		if event.is_action_pressed("game_pause"):
			_settings_overlay.close()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("game_pause"):
		close()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey:
		var k := event as InputEventKey
		if not k.pressed or k.echo:
			return
		if k.keycode == KEY_LEFT:
			if _selected_idx > 0:
				AudioManager.play_ui_click()
				_apply_stage_selection(_selected_idx - 1, true)
			get_viewport().set_input_as_handled()
		elif k.keycode == KEY_RIGHT:
			if _selected_idx < _stages.size() - 1:
				AudioManager.play_ui_click()
				_apply_stage_selection(_selected_idx + 1, true)
			get_viewport().set_input_as_handled()
		elif k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			_on_enter_race_pressed()
			get_viewport().set_input_as_handled()


func _init_styleboxes() -> void:
	_sb_card_selected = StyleBoxFlat.new()
	_sb_card_selected.bg_color = Color(0.955, 0.962, 0.972, 0.99)
	_sb_card_selected.shadow_size = 18
	_sb_card_selected.shadow_color = Color(0.0, 0.0, 0.0, 0.36)
	_sb_card_selected.shadow_offset = Vector2(0.0, 6.0)

	_sb_card_unselected = StyleBoxFlat.new()
	_sb_card_unselected.bg_color = Color(0.21, 0.24, 0.27, 0.56)
	_sb_card_unselected.set_border_width_all(1)
	_sb_card_unselected.border_color = Color(1.0, 1.0, 1.0, 0.28)

	_sb_card_unselected_hover = StyleBoxFlat.new()
	_sb_card_unselected_hover.bg_color = Color(0.27, 0.31, 0.35, 0.70)
	_sb_card_unselected_hover.set_border_width_all(1)
	_sb_card_unselected_hover.border_color = Color(1.0, 1.0, 1.0, 0.58)

	_sb_preview_selected = StyleBoxFlat.new()
	_sb_preview_selected.bg_color = Color(0.145, 0.175, 0.210, 1.0)
	_sb_preview_selected.set_border_width_all(1)
	_sb_preview_selected.border_color = Color(0.0, 0.0, 0.0, 0.08)

	_sb_preview_unselected = StyleBoxFlat.new()
	_sb_preview_unselected.bg_color = Color(0.11, 0.135, 0.165, 0.34)
	_sb_preview_unselected.set_border_width_all(1)
	_sb_preview_unselected.border_color = Color(1.0, 1.0, 1.0, 0.16)

	_sb_cta_unlocked = StyleBoxFlat.new()
	_sb_cta_unlocked.bg_color = Color(1.0, 1.0, 1.0, 0.99)
	_sb_cta_unlocked.shadow_size = 16
	_sb_cta_unlocked.shadow_color = Color(0.0, 0.0, 0.0, 0.30)
	_sb_cta_unlocked.shadow_offset = Vector2(0.0, 4.0)

	_sb_cta_unlocked_hover = _sb_cta_unlocked.duplicate() as StyleBoxFlat
	_sb_cta_unlocked_hover.bg_color = Color(0.94, 0.97, 1.0, 1.0)

	_sb_cta_unlocked_pressed = _sb_cta_unlocked.duplicate() as StyleBoxFlat
	_sb_cta_unlocked_pressed.bg_color = Color(0.87, 0.91, 0.95, 1.0)

	_sb_cta_locked = StyleBoxFlat.new()
	_sb_cta_locked.bg_color = Color(1.0, 1.0, 1.0, 0.16)
	_sb_cta_locked.set_border_width_all(1)
	_sb_cta_locked.border_color = Color(1.0, 1.0, 1.0, 0.30)


func _build_background_layers() -> void:
	_bg_layer = Control.new()
	_bg_layer.name = "BgLayer"
	_bg_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bg_layer.mouse_filter = Control.MOUSE_FILTER_STOP if overlay_mode else Control.MOUSE_FILTER_IGNORE
	add_child(_bg_layer)

	# 1. Deep charcoal base color matching mockup left side (#11171C)
	var base := ColorRect.new()
	base.name = "BaseBg"
	base.set_anchors_preset(Control.PRESET_FULL_RECT)
	base.color = BASE_DARK_BG
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_layer.add_child(base)

	# 2. Subtle empty-stage studio atmosphere (visible when stage bg_texture is empty)
	var studio_grad := Gradient.new()
	studio_grad.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	studio_grad.colors = PackedColorArray(
		[
			Color(0.155, 0.192, 0.232, 0.95),
			Color(0.095, 0.125, 0.155, 0.95),
			Color(0.067, 0.090, 0.110, 1.0),
		]
	)
	var studio_tex := GradientTexture2D.new()
	studio_tex.gradient = studio_grad
	studio_tex.fill = GradientTexture2D.FILL_RADIAL
	studio_tex.fill_from = Vector2(0.72, 0.36)
	studio_tex.fill_to = Vector2(0.14, 0.92)
	studio_tex.width = 512
	studio_tex.height = 288

	_empty_bg_backdrop = TextureRect.new()
	_empty_bg_backdrop.name = "EmptyBgBackdrop"
	_empty_bg_backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	_empty_bg_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_empty_bg_backdrop.stretch_mode = TextureRect.STRETCH_SCALE
	_empty_bg_backdrop.texture = studio_tex
	_empty_bg_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_layer.add_child(_empty_bg_backdrop)

	# 3. Stage full-bleed kinetic shader backdrop (Ken Burns + directional crossfade + subtle atmospheric wisps)
	_stage_bg_shader_rect = ColorRect.new()
	_stage_bg_shader_rect.name = "StageBgShaderRect"
	_stage_bg_shader_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage_bg_shader_rect.color = BASE_DARK_BG
	_stage_bg_shader_rect.visible = false
	_stage_bg_shader_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage_bg_mat = ShaderMaterial.new()
	_stage_bg_mat.shader = RACE_BG_SHADER
	_stage_bg_shader_rect.material = _stage_bg_mat
	_bg_layer.add_child(_stage_bg_shader_rect)

	# 4. Left-to-right dark gradient scrim (matches exact dark-left vignette of reference)
	var left_grad := Gradient.new()
	left_grad.offsets = PackedFloat32Array([0.0, 0.15, 0.40, 0.78, 1.0])
	left_grad.colors = PackedColorArray(
		[
			Color(0.063, 0.086, 0.106, 1.0),
			Color(0.063, 0.086, 0.106, 0.97),
			Color(0.063, 0.086, 0.106, 0.54),
			Color(0.063, 0.086, 0.106, 0.0),
			Color(0.063, 0.086, 0.106, 0.0),
		]
	)
	var left_tex := GradientTexture2D.new()
	left_tex.gradient = left_grad
	left_tex.fill = GradientTexture2D.FILL_LINEAR
	left_tex.fill_from = Vector2(0.0, 0.5)
	left_tex.fill_to = Vector2(1.0, 0.5)
	left_tex.width = 512
	left_tex.height = 8

	_left_scrim = TextureRect.new()
	_left_scrim.name = "LeftScrim"
	_left_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_left_scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_left_scrim.stretch_mode = TextureRect.STRETCH_SCALE
	_left_scrim.texture = left_tex
	_left_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_layer.add_child(_left_scrim)

	# 5. Bottom vignette scrim behind the 8-card carousel
	var bot_grad := Gradient.new()
	bot_grad.offsets = PackedFloat32Array([0.0, 0.62, 0.86, 1.0])
	bot_grad.colors = PackedColorArray(
		[
			Color(0.055, 0.075, 0.095, 0.0),
			Color(0.055, 0.075, 0.095, 0.0),
			Color(0.055, 0.075, 0.095, 0.52),
			Color(0.055, 0.075, 0.095, 0.76),
		]
	)
	var bot_tex := GradientTexture2D.new()
	bot_tex.gradient = bot_grad
	bot_tex.fill = GradientTexture2D.FILL_LINEAR
	bot_tex.fill_from = Vector2(0.5, 0.0)
	bot_tex.fill_to = Vector2(0.5, 1.0)
	bot_tex.width = 8
	bot_tex.height = 256

	_bot_scrim = TextureRect.new()
	_bot_scrim.name = "BottomScrim"
	_bot_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_bot_scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bot_scrim.stretch_mode = TextureRect.STRETCH_SCALE
	_bot_scrim.texture = bot_tex
	_bot_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_layer.add_child(_bot_scrim)

	# 5b. Centered atmospheric focus scrim (fades in during in-place Loading)
	var load_grad := Gradient.new()
	load_grad.offsets = PackedFloat32Array([0.0, 0.52, 1.0])
	load_grad.colors = PackedColorArray(
		[
			Color(0.039, 0.059, 0.086, 0.76),
			Color(0.039, 0.059, 0.086, 0.60),
			Color(0.031, 0.047, 0.071, 0.86),
		]
	)
	var load_tex := GradientTexture2D.new()
	load_tex.gradient = load_grad
	load_tex.fill = GradientTexture2D.FILL_RADIAL
	load_tex.fill_from = Vector2(0.5, 0.48)
	load_tex.fill_to = Vector2(1.0, 0.98)
	load_tex.width = 256
	load_tex.height = 144

	_loading_scrim = TextureRect.new()
	_loading_scrim.name = "LoadingFocusScrim"
	_loading_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_loading_scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_loading_scrim.stretch_mode = TextureRect.STRETCH_SCALE
	_loading_scrim.texture = load_tex
	_loading_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_scrim.modulate.a = 0.0
	_loading_scrim.visible = false
	_bg_layer.add_child(_loading_scrim)

	# 6. Sharp 0px viewport telemetry hairline & corner L-brackets
	_race_fx_canvas = Control.new()
	_race_fx_canvas.name = "RaceTelemetryFx"
	_race_fx_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_race_fx_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_race_fx_canvas.draw.connect(_draw_race_telemetry_fx)
	_bg_layer.add_child(_race_fx_canvas)


func _draw_race_telemetry_fx() -> void:
	UiMotionFxScript.draw_telemetry_frame(
		_race_fx_canvas, _fx_elapsed, UiMotionFxScript.COLOR_CYAN, 0.85, false, Vector2.ZERO, 20.0, 15.0
	)


func _draw_hero_accent_fx() -> void:
	UiMotionFxScript.draw_symmetrical_wings(_hero_accent_fx, _fx_elapsed, _loading_focus, true)


func _build_top_right_controls() -> void:
	_top_right_anchor = Control.new()
	_top_right_anchor.name = "TopRightSlideAnchor"
	_top_right_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_top_right_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_top_right_anchor)

	_top_right_nav = HBoxContainer.new()
	_top_right_nav.name = "TopRightNav"
	_top_right_nav.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_top_right_nav.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_top_right_nav.offset_top = 34.0
	_top_right_nav.offset_bottom = 98.0
	_top_right_nav.offset_right = -56.0
	_top_right_nav.offset_left = -380.0
	_top_right_nav.alignment = BoxContainer.ALIGNMENT_END
	_top_right_nav.add_theme_constant_override("separation", 16)
	_top_right_anchor.add_child(_top_right_nav)

	var nav_normal := StyleBoxFlat.new()
	nav_normal.bg_color = Color(1.0, 1.0, 1.0, 0.985)

	var nav_hover := StyleBoxFlat.new()
	nav_hover.bg_color = Color(0.98, 0.995, 1.0, 1.0)
	nav_hover.border_width_left = 2
	nav_hover.border_width_top = 1
	nav_hover.border_width_right = 1
	nav_hover.border_width_bottom = 1
	nav_hover.border_color = Color(0.38, 0.87, 0.84, 0.72)

	var nav_pressed := StyleBoxFlat.new()
	nav_pressed.bg_color = Color(0.92, 0.94, 0.96, 1.0)
	nav_pressed.border_width_left = 2
	nav_pressed.border_width_top = 1
	nav_pressed.border_width_right = 1
	nav_pressed.border_width_bottom = 1
	nav_pressed.border_color = Color(0.28, 0.76, 0.74, 0.85)

	# Back to Home button ("← 返回主页") — matched 64px height & sharp white style with Home
	_back_btn = Button.new()
	_back_btn.name = "BackHomeBtn"
	_back_btn.custom_minimum_size = Vector2(196.0, 64.0)
	_back_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_back_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_back_btn.focus_mode = Control.FOCUS_NONE
	_back_btn.tooltip_text = "%s (ESC)" % back_button_text
	_back_btn.add_theme_stylebox_override("normal", nav_normal)
	_back_btn.add_theme_stylebox_override("hover", nav_hover)
	_back_btn.add_theme_stylebox_override("pressed", nav_pressed)
	_back_btn.add_theme_stylebox_override("focus", nav_hover)
	_back_btn.pressed.connect(close)
	_top_right_nav.add_child(_back_btn)

	var back_center := CenterContainer.new()
	back_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	back_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back_btn.add_child(back_center)

	var back_inner := HBoxContainer.new()
	back_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back_inner.alignment = BoxContainer.ALIGNMENT_CENTER
	back_inner.add_theme_constant_override("separation", 10)
	back_center.add_child(back_inner)

	var back_arrow_wrap := Control.new()
	back_arrow_wrap.custom_minimum_size = Vector2(26.0, 26.0)
	back_arrow_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back_arrow_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back_inner.add_child(back_arrow_wrap)

	_back_arrow = TextureRect.new()
	_back_arrow.position = Vector2(0.0, -1.5)
	_back_arrow.size = Vector2(26.0, 26.0)
	_back_arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_back_arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_back_arrow.texture = ICON_ARROW_LEFT
	_back_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back_arrow_wrap.add_child(_back_arrow)

	UiMotionFxScript.attach_card_fx(
		_back_btn, UiMotionFxScript.COLOR_CYAN, Color(0.46, 0.92, 0.90, 0.24), 3.0
	)
	_back_btn.mouse_entered.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			tw.tween_property(_back_arrow, "position:x", -4.0, 0.16)
	)
	_back_btn.mouse_exited.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_back_arrow, "position:x", 0.0, 0.16)
	)

	_back_lbl = Label.new()
	_back_lbl.text = back_button_text
	_back_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back_lbl.add_theme_font_override("font", UI_BOLD_FONT)
	_back_lbl.add_theme_font_size_override("font_size", 26)
	_back_lbl.add_theme_color_override("font_color", Color(0.067, 0.075, 0.094, 1.0))
	back_inner.add_child(_back_lbl)

	# Settings gear button — matched 64×64 square & 32×32 icon with Home
	_settings_btn = Button.new()
	_settings_btn.name = "SettingsBtn"
	_settings_btn.custom_minimum_size = Vector2(64.0, 64.0)
	_settings_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_settings_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_settings_btn.focus_mode = Control.FOCUS_NONE
	_settings_btn.tooltip_text = "游戏设置"
	_settings_btn.add_theme_stylebox_override("normal", nav_normal)
	_settings_btn.add_theme_stylebox_override("hover", nav_hover)
	_settings_btn.add_theme_stylebox_override("pressed", nav_pressed)
	_settings_btn.add_theme_stylebox_override("focus", nav_hover)
	_settings_btn.pressed.connect(_toggle_settings)
	_top_right_nav.add_child(_settings_btn)

	_gear_icon = TextureRect.new()
	_gear_icon.set_anchors_preset(Control.PRESET_CENTER)
	_gear_icon.offset_left = -16.0
	_gear_icon.offset_top = -16.0
	_gear_icon.offset_right = 16.0
	_gear_icon.offset_bottom = 16.0
	_gear_icon.pivot_offset = Vector2(16.0, 16.0)
	_gear_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_gear_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_gear_icon.texture = ICON_SETTINGS
	_gear_icon.modulate = Color(0.078, 0.094, 0.122, 1.0)
	_gear_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_settings_btn.add_child(_gear_icon)

	var rs_gear_fx := UiMotionFxScript.attach_card_fx(
		_settings_btn, UiMotionFxScript.COLOR_CYAN, Color(0.50, 0.94, 0.92, 0.28), 3.0
	)
	rs_gear_fx.show_rail = false
	rs_gear_fx.show_top_bar = true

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


func _build_hero_block() -> void:
	_hero_anchor = Control.new()
	_hero_anchor.name = "HeroSlideAnchor"
	_hero_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hero_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hero_anchor)

	_hero_root = Control.new()
	_hero_root.name = "HeroInfo"
	_hero_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_hero_root.offset_left = 56.0
	_hero_root.offset_top = 0.0
	_hero_root.offset_right = 960.0
	_hero_root.offset_bottom = 480.0
	_hero_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hero_anchor.add_child(_hero_root)

	# Cyan architectural accent rail + animated >>> chevrons right above Kicker
	_hero_accent_fx = Control.new()
	_hero_accent_fx.name = "HeroAccentFx"
	_hero_accent_fx.position = Vector2(0.0, 72.0)
	_hero_accent_fx.size = Vector2(HERO_ACCENT_WIDTH, 12.0)
	_hero_accent_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hero_accent_fx.draw.connect(_draw_hero_accent_fx)
	_hero_root.add_child(_hero_accent_fx)

	# Kicker: "01 / 08 · 鹭岛环岛赛事"
	_kicker_label = Label.new()
	_kicker_label.name = "KickerLabel"
	_kicker_label.position = Vector2(0.0, 90.0)
	_kicker_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_kicker_label.add_theme_font_override("font", UI_BOLD_FONT)
	_kicker_label.add_theme_font_size_override("font_size", 28)
	_kicker_label.add_theme_color_override("font_color", Color(0.88, 0.91, 0.95, 0.94))
	_kicker_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.62))
	_kicker_label.add_theme_constant_override("shadow_offset_x", 0)
	_kicker_label.add_theme_constant_override("shadow_offset_y", 2)
	_kicker_label.add_theme_constant_override("shadow_outline_size", 3)
	_hero_root.add_child(_kicker_label)

	# Hero Title: "环岛极速赛"
	_hero_title_label = Label.new()
	_hero_title_label.name = "HeroTitleLabel"
	_hero_title_label.position = Vector2(-3.0, 130.0)
	_hero_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hero_title_label.add_theme_font_override("font", TITLE_FONT)
	_hero_title_label.add_theme_font_size_override("font_size", 98)
	_hero_title_label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 1.0))
	_hero_title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.34))
	_hero_title_label.add_theme_constant_override("shadow_offset_x", 0)
	_hero_title_label.add_theme_constant_override("shadow_offset_y", 3)
	_hero_root.add_child(_hero_title_label)

	# English Subtitle: "ISLAND CIRCUIT · STAGE 01"
	_subtitle_en_label = Label.new()
	_subtitle_en_label.name = "SubtitleEnLabel"
	_subtitle_en_label.position = Vector2(1.0, 244.0)
	_subtitle_en_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_subtitle_en_label.add_theme_font_override("font", UI_BOLD_FONT)
	_subtitle_en_label.add_theme_font_size_override("font_size", 24)
	_subtitle_en_label.add_theme_color_override("font_color", Color(0.82, 0.86, 0.91, 0.92))
	_subtitle_en_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.62))
	_subtitle_en_label.add_theme_constant_override("shadow_offset_x", 0)
	_subtitle_en_label.add_theme_constant_override("shadow_offset_y", 2)
	_subtitle_en_label.add_theme_constant_override("shadow_outline_size", 3)
	_hero_root.add_child(_subtitle_en_label)

	# Meta Row: "海滨环岛路 · 全长 4.2 KM · 难度 ★★☆☆☆ · 目标: 前 3 名"
	_meta_row = HBoxContainer.new()
	_meta_row.name = "MetaRow"
	_meta_row.position = Vector2(1.0, 284.0)
	_meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meta_row.add_theme_constant_override("separation", 0)
	_hero_root.add_child(_meta_row)

	_meta_left_label = Label.new()
	_meta_left_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meta_left_label.add_theme_font_override("font", UI_FONT)
	_meta_left_label.add_theme_font_size_override("font_size", 24)
	_meta_left_label.add_theme_color_override("font_color", Color(0.92, 0.95, 0.98, 0.96))
	_meta_left_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.72))
	_meta_left_label.add_theme_constant_override("shadow_offset_x", 0)
	_meta_left_label.add_theme_constant_override("shadow_offset_y", 2)
	_meta_left_label.add_theme_constant_override("shadow_outline_size", 4)
	_meta_row.add_child(_meta_left_label)

	var stars_margin := MarginContainer.new()
	stars_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stars_margin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stars_margin.add_theme_constant_override("margin_bottom", 3)
	_meta_row.add_child(stars_margin)

	_stars_row = HBoxContainer.new()
	_stars_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stars_row.add_theme_constant_override("separation", 4)
	stars_margin.add_child(_stars_row)

	for i in range(5):
		var star := TextureRect.new()
		star.custom_minimum_size = Vector2(22.0, 22.0)
		star.pivot_offset = Vector2(11.0, 11.0)
		star.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		star.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		star.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_stars_row.add_child(star)

	_meta_right_label = Label.new()
	_meta_right_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meta_right_label.add_theme_font_override("font", UI_FONT)
	_meta_right_label.add_theme_font_size_override("font_size", 24)
	_meta_right_label.add_theme_color_override("font_color", Color(0.92, 0.95, 0.98, 0.96))
	_meta_right_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.72))
	_meta_right_label.add_theme_constant_override("shadow_offset_x", 0)
	_meta_right_label.add_theme_constant_override("shadow_offset_y", 2)
	_meta_right_label.add_theme_constant_override("shadow_outline_size", 4)
	_meta_row.add_child(_meta_right_label)

	# Primary CTA Button: "进入比赛 →"
	_enter_btn = Button.new()
	_enter_btn.name = "EnterRaceBtn"
	_enter_btn.position = Vector2(0.0, 340.0)
	_enter_btn.size = Vector2(256.0, 74.0)
	_enter_btn.custom_minimum_size = Vector2(256.0, 74.0)
	_enter_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_enter_btn.focus_mode = Control.FOCUS_NONE
	_enter_btn.pressed.connect(_on_enter_race_pressed)
	_hero_root.add_child(_enter_btn)

	# Saved Stage Progress & Best Record card beside CTA button (0px sharp corners)
	_record_card = PanelContainer.new()
	_record_card.name = "StageRecordCard"
	_record_card.position = Vector2(272.0, 340.0)
	_record_card.custom_minimum_size = Vector2(348.0, 74.0)
	_record_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hero_root.add_child(_record_card)

	var rec_vb := VBoxContainer.new()
	rec_vb.alignment = BoxContainer.ALIGNMENT_CENTER
	rec_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rec_vb.add_theme_constant_override("separation", 4)
	_record_card.add_child(rec_vb)

	_record_kicker_label = Label.new()
	_record_kicker_label.text = "关卡进度 · STAGE RECORD"
	_record_kicker_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_record_kicker_label.add_theme_font_override("font", UI_BOLD_FONT)
	_record_kicker_label.add_theme_font_size_override("font_size", 19)
	_record_kicker_label.add_theme_color_override("font_color", Color(0.68, 0.78, 0.86, 0.90))
	rec_vb.add_child(_record_kicker_label)

	_record_value_label = Label.new()
	_record_value_label.text = "尚未挑战 · 暂无成绩"
	_record_value_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_record_value_label.add_theme_font_override("font", UI_BOLD_FONT)
	_record_value_label.add_theme_font_size_override("font_size", 24)
	_record_value_label.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0, 0.96))
	rec_vb.add_child(_record_value_label)

	_hero_slide_items = [
		{"node": _hero_accent_fx, "rest_x": 0.0},
		{"node": _kicker_label, "rest_x": 0.0},
		{"node": _hero_title_label, "rest_x": -3.0},
		{"node": _subtitle_en_label, "rest_x": 1.0},
		{"node": _meta_row, "rest_x": 1.0},
		{"node": _enter_btn, "rest_x": 0.0},
		{"node": _record_card, "rest_x": 272.0},
	]

	_enter_btn_fx = UiMotionFxScript.attach_card_fx(
		_enter_btn,
		UiMotionFxScript.COLOR_CYAN,
		Color(0.48, 0.94, 0.92, 0.30),
		4.0,
		4.4,
		2.0
	)

	var cta_center := CenterContainer.new()
	cta_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	cta_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_enter_btn.add_child(cta_center)

	var cta_inner := HBoxContainer.new()
	cta_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cta_inner.alignment = BoxContainer.ALIGNMENT_CENTER
	cta_inner.add_theme_constant_override("separation", 12)
	cta_center.add_child(cta_inner)

	_enter_btn_lock = TextureRect.new()
	_enter_btn_lock.custom_minimum_size = Vector2(24.0, 24.0)
	_enter_btn_lock.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_enter_btn_lock.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_enter_btn_lock.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_enter_btn_lock.texture = ICON_LOCK
	_enter_btn_lock.modulate = Color(0.86, 0.89, 0.93, 0.85)
	_enter_btn_lock.visible = false
	_enter_btn_lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cta_inner.add_child(_enter_btn_lock)

	_enter_btn_label = Label.new()
	_enter_btn_label.text = "进入比赛"
	_enter_btn_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_enter_btn_label.add_theme_font_override("font", UI_BOLD_FONT)
	_enter_btn_label.add_theme_font_size_override("font_size", 32)
	_enter_btn_label.add_theme_color_override("font_color", Color(0.075, 0.094, 0.118, 1.0))
	cta_inner.add_child(_enter_btn_label)

	_enter_btn_arrow_wrap = Control.new()
	_enter_btn_arrow_wrap.custom_minimum_size = Vector2(30.0, 30.0)
	_enter_btn_arrow_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_enter_btn_arrow_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cta_inner.add_child(_enter_btn_arrow_wrap)

	_enter_btn_arrow = TextureRect.new()
	_enter_btn_arrow.position = Vector2(1.0, 1.0)
	_enter_btn_arrow.size = Vector2(28.0, 28.0)
	_enter_btn_arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_enter_btn_arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_enter_btn_arrow.texture = ICON_ARROW_RIGHT
	_enter_btn_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_enter_btn_arrow_wrap.add_child(_enter_btn_arrow)

	_enter_btn.mouse_entered.connect(
		func() -> void:
			if not GameState.is_race_stage_unlocked(_selected_idx):
				return
			var tw := create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			tw.tween_property(_enter_btn_arrow, "position:x", 8.0, 0.16)
	)
	_enter_btn.mouse_exited.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_enter_btn_arrow, "position:x", 1.0, 0.16)
	)


func _build_stage_selector_strip() -> void:
	_bottom_anchor = Control.new()
	_bottom_anchor.name = "BottomSlideAnchor"
	_bottom_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bottom_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bottom_anchor)

	_bottom_wrap = Control.new()
	_bottom_wrap.name = "StageSelectorArea"
	_bottom_wrap.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_bottom_wrap.offset_left = 56.0
	_bottom_wrap.offset_right = -56.0
	_bottom_wrap.offset_top = -296.0
	_bottom_wrap.offset_bottom = -22.0
	_bottom_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bottom_anchor.add_child(_bottom_wrap)

	# Section label: "关卡选择"
	_section_label = Label.new()
	_section_label.name = "SectionLabel"
	_section_label.position = Vector2(0.0, 0.0)
	_section_label.text = "关卡选择"
	_section_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_section_label.add_theme_font_override("font", UI_BOLD_FONT)
	_section_label.add_theme_font_size_override("font_size", 30)
	_section_label.add_theme_color_override("font_color", Color(0.97, 0.98, 0.99, 0.98))
	_section_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.45))
	_section_label.add_theme_constant_override("shadow_offset_x", 0)
	_section_label.add_theme_constant_override("shadow_offset_y", 2)
	_bottom_wrap.add_child(_section_label)

	# Scrollable horizontal strip host so all 8 enlarged cards remain touch-friendly on every aspect ratio
	_cards_scroll = ScrollContainer.new()
	_cards_scroll.name = "CardsScroll"
	_cards_scroll.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_cards_scroll.offset_top = -(CARD_SELECTED_H + 14.0)
	_cards_scroll.offset_bottom = 0.0
	_cards_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_cards_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_cards_scroll.follow_focus = true
	_cards_scroll.scroll_started.connect(_stop_card_scroll)
	_cards_scroll.get_h_scroll_bar().changed.connect(_on_cards_resized)
	_bottom_wrap.add_child(_cards_scroll)

	var strip := MarginContainer.new()
	strip.name = "CardsStrip"
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.size_flags_vertical = Control.SIZE_EXPAND_FILL
	strip.add_theme_constant_override("margin_top", 8)
	strip.add_theme_constant_override("margin_bottom", 6)
	strip.add_theme_constant_override("margin_left", 0)
	strip.add_theme_constant_override("margin_right", 0)
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cards_scroll.add_child(strip)

	# Dotted connector line layer behind the cards
	_connector_canvas = Control.new()
	_connector_canvas.name = "ConnectorLines"
	_connector_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_connector_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_connector_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_connector_canvas.draw.connect(_draw_connector_dots)
	strip.add_child(_connector_canvas)

	_cards_row = HBoxContainer.new()
	_cards_row.name = "CardsRow"
	_cards_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cards_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_cards_row.add_theme_constant_override("separation", CARD_GAP)
	_cards_row.resized.connect(func() -> void: _connector_canvas.queue_redraw())
	strip.add_child(_cards_row)

	_card_entries.clear()
	for i in range(_stages.size()):
		var stage := _stages[i]
		var entry := _create_stage_card(i, stage)
		_cards_row.add_child(entry["slot"] as Control)
		_card_entries.append(entry)


func _create_stage_card(idx: int, stage: Dictionary) -> Dictionary:
	# Plain Control slot so HBoxContainer manages width/height while inner Button slides freely
	var slot := Control.new()
	slot.name = "StageCardSlot_%02d" % (idx + 1)
	slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slot.size_flags_vertical = Control.SIZE_SHRINK_END
	slot.custom_minimum_size = Vector2(CARD_MIN_W, CARD_UNSELECTED_H)
	slot.clip_contents = false
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var btn := Button.new()
	btn.name = "StageCard_%02d" % (idx + 1)
	# Allow drags on the button face to reach the horizontal ScrollContainer.
	btn.mouse_filter = Control.MOUSE_FILTER_PASS
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.focus_mode = Control.FOCUS_NONE
	btn.pressed.connect(
		func() -> void:
			if _is_launching_race or (overlay_mode and not _is_open):
				return
			AudioManager.play_ui_click()
			_apply_stage_selection(idx, true)
	)
	slot.add_child(btn)
	btn.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	btn.offset_left = 0.0
	btn.offset_top = 0.0
	btn.offset_right = 0.0
	btn.offset_bottom = 0.0

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(margin)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 6)
	margin.add_child(vb)

	# Preview thumbnail box: full-bleed scene photo when selected, crisp curve SVG when unselected
	var preview_panel := PanelContainer.new()
	preview_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_panel.clip_contents = true
	preview_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(preview_panel)

	var preview_stack := Control.new()
	preview_stack.set_anchors_preset(Control.PRESET_FULL_RECT)
	preview_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_panel.add_child(preview_stack)

	var bg_thumb_tex := TextureRect.new()
	bg_thumb_tex.name = "BgThumbTex"
	bg_thumb_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg_thumb_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg_thumb_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg_thumb_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg_thumb_tex.visible = false
	var bg_path := str(stage.get("bg_texture", ""))
	var loaded_bg := _get_cached_texture(bg_path)
	if loaded_bg != null:
		bg_thumb_tex.texture = loaded_bg
	preview_stack.add_child(bg_thumb_tex)

	var curve_margin := MarginContainer.new()
	curve_margin.name = "CurveThumbMargin"
	curve_margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	curve_margin.add_theme_constant_override("margin_left", 6)
	curve_margin.add_theme_constant_override("margin_right", 6)
	curve_margin.add_theme_constant_override("margin_top", 4)
	curve_margin.add_theme_constant_override("margin_bottom", 4)
	curve_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview_stack.add_child(curve_margin)

	var curve_thumb_tex := TextureRect.new()
	curve_thumb_tex.name = "CurveThumbTex"
	curve_thumb_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	curve_thumb_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	curve_thumb_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	curve_thumb_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var thumb_path := str(stage.get("thumb_texture", ""))
	var loaded_thumb := _get_cached_texture(thumb_path)
	if loaded_thumb != null:
		curve_thumb_tex.texture = loaded_thumb
	curve_thumb_tex.visible = curve_thumb_tex.texture != null
	curve_margin.add_child(curve_thumb_tex)

	# Sharp 0px cleared status tag inside preview corner
	var clear_badge := PanelContainer.new()
	clear_badge.name = "ClearedBadge"
	clear_badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	clear_badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	clear_badge.offset_left = -6.0
	clear_badge.offset_right = -6.0
	clear_badge.offset_top = 6.0
	clear_badge.offset_bottom = 32.0
	clear_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clear_badge.visible = false
	var cb_sb := StyleBoxFlat.new()
	cb_sb.bg_color = Color(0.055, 0.082, 0.118, 0.88)
	cb_sb.border_width_left = 2
	cb_sb.border_color = UiMotionFxScript.COLOR_CYAN
	cb_sb.content_margin_left = 8.0
	cb_sb.content_margin_right = 8.0
	cb_sb.content_margin_top = 2.0
	cb_sb.content_margin_bottom = 2.0
	clear_badge.add_theme_stylebox_override("panel", cb_sb)
	preview_stack.add_child(clear_badge)

	var clear_badge_lbl := Label.new()
	clear_badge_lbl.text = "已通关"
	clear_badge_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	clear_badge_lbl.add_theme_font_override("font", UI_BOLD_FONT)
	clear_badge_lbl.add_theme_font_size_override("font_size", 19)
	clear_badge_lbl.add_theme_color_override("font_color", UiMotionFxScript.COLOR_CYAN)
	clear_badge.add_child(clear_badge_lbl)

	# Footer labels block
	var footer_margin := MarginContainer.new()
	footer_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(footer_margin)

	var footer_vb := VBoxContainer.new()
	footer_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer_vb.add_theme_constant_override("separation", 3)
	footer_margin.add_child(footer_vb)

	var title_row := HBoxContainer.new()
	title_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_theme_constant_override("separation", 5)
	footer_vb.add_child(title_row)

	var title_lbl := Label.new()
	title_lbl.text = (
		"%s · %s" % [str(stage.get("index_str", "01")), str(stage.get("card_title", ""))]
	)
	title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_lbl.add_theme_font_override("font", UI_FONT)
	title_lbl.add_theme_font_size_override("font_size", 27)
	title_row.add_child(title_lbl)

	var lock_wrap := MarginContainer.new()
	lock_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lock_wrap.add_theme_constant_override("margin_bottom", 3)
	lock_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(lock_wrap)

	var lock_icon := TextureRect.new()
	lock_icon.custom_minimum_size = Vector2(18.0, 18.0)
	lock_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lock_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	lock_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	lock_icon.texture = ICON_LOCK
	lock_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lock_wrap.add_child(lock_icon)

	var sub_lbl := Label.new()
	sub_lbl.text = "当前关卡"
	sub_lbl.clip_text = true
	sub_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sub_lbl.add_theme_font_override("font", UI_FONT)
	sub_lbl.add_theme_font_size_override("font_size", 22)
	sub_lbl.add_theme_color_override("font_color", Color(0.36, 0.40, 0.46, 1.0))
	footer_vb.add_child(sub_lbl)

	# Sharp 0px sheen & top cyan accent bar overlay for stage card
	var card_fx := UiMotionFxScript.attach_card_fx(
		btn,
		UiMotionFxScript.COLOR_CYAN,
		Color(0.54, 0.96, 0.94, 0.24),
		3.0
	)
	card_fx.show_rail = false
	card_fx.show_top_bar = true
	card_fx.show_corners = false

	var entry := {
		"index": idx,
		"slot": slot,
		"button": btn,
		"margin": margin,
		"vbox": vb,
		"preview_panel": preview_panel,
		"bg_thumb_tex": bg_thumb_tex,
		"curve_margin": curve_margin,
		"curve_thumb_tex": curve_thumb_tex,
		"footer_margin": footer_margin,
		"title_row": title_row,
		"title_lbl": title_lbl,
		"lock_wrap": lock_wrap,
		"lock_icon": lock_icon,
		"sub_lbl": sub_lbl,
		"clear_badge": clear_badge,
		"clear_badge_lbl": clear_badge_lbl,
		"fx": card_fx,
		"hover_tw": null,
		"height_tw": null,
	}

	btn.mouse_entered.connect(
		func() -> void:
			if _is_animating or (overlay_mode and not _is_open) or idx == _selected_idx:
				return
			var old_tw: Tween = entry["hover_tw"]
			if old_tw != null and old_tw.is_valid():
				old_tw.kill()
			var tw := create_tween().set_parallel(true)
			entry["hover_tw"] = tw
			_tw_card_slide_y(tw, btn, -6.0, 0.16, 0.0, Tween.TRANS_EXPO, Tween.EASE_OUT)
			tw.tween_property(curve_thumb_tex, "modulate", Color(0.76, 0.98, 0.96, 1.0), 0.16)
	)
	btn.mouse_exited.connect(
		func() -> void:
			if _is_animating or (overlay_mode and not _is_open):
				return
			var old_tw: Tween = entry["hover_tw"]
			if old_tw != null and old_tw.is_valid():
				old_tw.kill()
			var tw := create_tween().set_parallel(true)
			entry["hover_tw"] = tw
			_tw_card_slide_y(tw, btn, 0.0, 0.16, 0.0, Tween.TRANS_CUBIC, Tween.EASE_OUT)
			var is_open := GameState.is_race_stage_unlocked(idx)
			var rest_mod := Color(1.0, 1.0, 1.0, 0.96 if idx == _selected_idx else (0.92 if is_open else 0.72))
			tw.tween_property(curve_thumb_tex, "modulate", rest_mod, 0.16)
	)

	return entry


func _draw_connector_dots() -> void:
	if _card_entries.size() < 2:
		return
	var line_y := CARD_SELECTED_H - CARD_UNSELECTED_H * 0.5
	var cyan := UiMotionFxScript.COLOR_CYAN
	var total_gaps := _card_entries.size() - 1
	var dots_per_gap := 4
	var total_dots := total_gaps * dots_per_gap
	var pulse_pos := fmod(_fx_elapsed * 9.5, float(total_dots) + 10.0) - 4.0

	for i in range(total_gaps):
		var s0 := _card_entries[i]["slot"] as Control
		var s1 := _card_entries[i + 1]["slot"] as Control
		var gap_start := s0.position.x + s0.size.x
		var gap_end := s1.position.x
		var gap_w := gap_end - gap_start
		if gap_w <= 6.0:
			continue
		var step := (gap_w - 6.0) / float(dots_per_gap - 1)
		var passed := i < _selected_idx
		for k in range(dots_per_gap):
			var global_idx := float(i * dots_per_gap + k)
			var x := gap_start + 3.0 + float(k) * step
			var d := absf(global_idx - pulse_pos)
			var wave := exp(-d * d * 0.28)
			var base_col := Color(cyan.r, cyan.g, cyan.b, 0.72) if passed else Color(1.0, 1.0, 1.0, 0.42)
			var col := base_col.lerp(Color(0.88, 1.0, 1.0, 0.98), wave * 0.85)
			var dot_sz := 2.0 + wave * 1.4
			_connector_canvas.draw_rect(
				Rect2(x - dot_sz * 0.5, line_y - dot_sz * 0.5, dot_sz, dot_sz), col, true
			)


func _get_cached_texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if _shared_tex_cache.has(path):
		return _shared_tex_cache[path] as Texture2D
	return null


func _set_hero_background_texture(tex: Texture2D, animate: bool, dir: float = 1.0) -> void:
	if _bg_fade_tween != null and _bg_fade_tween.is_valid():
		_bg_fade_tween.kill()
	if tex != null and _stage_bg_mat != null:
		var had_prev := _active_bg_tex != null and _active_bg_tex != tex
		var prev_tex := _active_bg_tex
		_active_bg_tex = tex
		_stage_age = 0.0
		_bg_switch_dir = dir

		_stage_bg_mat.set_shader_parameter("curr_tex", tex)
		_stage_bg_mat.set_shader_parameter("curr_tex_size", Vector2(tex.get_size()))
		_stage_bg_mat.set_shader_parameter("has_curr", 1.0)
		_stage_bg_mat.set_shader_parameter("switch_dir", _bg_switch_dir)
		_stage_bg_shader_rect.visible = true

		if animate and had_prev:
			_stage_bg_mat.set_shader_parameter("prev_tex", prev_tex)
			_stage_bg_mat.set_shader_parameter("prev_tex_size", Vector2(prev_tex.get_size()))
			_stage_bg_mat.set_shader_parameter("has_prev", 1.0)
			_bg_blend = 0.0
			_bg_switch_flash = 0.0
			_stage_bg_mat.set_shader_parameter("blend", 0.0)
			_stage_bg_mat.set_shader_parameter("switch_flash", 0.0)
			_empty_bg_backdrop.visible = false
			_bg_fade_tween = create_tween().set_parallel(true)
			_bg_fade_tween.tween_method(
				func(v: float) -> void: _bg_blend = v, 0.0, 1.0, 0.36
			).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			_bg_fade_tween.tween_method(
				func(v: float) -> void: _bg_switch_flash = v, 0.0, 1.0, 0.42
			).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
			_bg_fade_tween.chain().tween_callback(
				func() -> void:
					_bg_blend = 1.0
					_bg_switch_flash = 0.0
					if _stage_bg_mat != null:
						_stage_bg_mat.set_shader_parameter("has_prev", 0.0)
						_stage_bg_mat.set_shader_parameter("blend", 1.0)
						_stage_bg_mat.set_shader_parameter("switch_flash", 0.0)
			)
		elif animate and not had_prev:
			_stage_bg_mat.set_shader_parameter("has_prev", 0.0)
			_bg_blend = 0.0
			_bg_switch_flash = 0.0
			_stage_bg_mat.set_shader_parameter("blend", 0.0)
			_bg_fade_tween = create_tween()
			_bg_fade_tween.tween_method(
				func(v: float) -> void: _bg_blend = v, 0.0, 1.0, 0.28
			).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			_bg_fade_tween.finished.connect(
				func() -> void: _empty_bg_backdrop.visible = false
			)
		else:
			_stage_bg_mat.set_shader_parameter("has_prev", 0.0)
			_bg_blend = 1.0
			_bg_switch_flash = 0.0
			_stage_bg_mat.set_shader_parameter("blend", 1.0)
			_stage_bg_mat.set_shader_parameter("switch_flash", 0.0)
			_empty_bg_backdrop.visible = false
	else:
		_active_bg_tex = null
		if _stage_bg_mat != null:
			_stage_bg_mat.set_shader_parameter("has_curr", 0.0)
			_stage_bg_mat.set_shader_parameter("has_prev", 0.0)
		if _stage_bg_shader_rect != null:
			_stage_bg_shader_rect.visible = false
		_empty_bg_backdrop.visible = true


func _play_hero_stage_switch_anim(dir: float, diff_stars: int) -> void:
	if _is_animating:
		return
	if _hero_switch_tween != null and _hero_switch_tween.is_valid():
		_hero_switch_tween.kill()
	_hero_switch_tween = create_tween().set_parallel(true)

	var anim_rows := [
		{"node": _kicker_label, "rest_x": 0.0},
		{"node": _hero_title_label, "rest_x": -3.0},
		{"node": _subtitle_en_label, "rest_x": 1.0},
		{"node": _meta_row, "rest_x": 1.0},
		{"node": _record_card, "rest_x": 272.0},
	]
	for i in range(anim_rows.size()):
		var node := anim_rows[i]["node"] as Control
		var rest_x := float(anim_rows[i]["rest_x"])
		var delay := float(i) * 0.024
		node.position.x = rest_x + dir * 24.0
		node.modulate.a = 0.16
		_tw(_hero_switch_tween, node, "position:x", rest_x, 0.26, delay, Tween.TRANS_EXPO, Tween.EASE_OUT)
		_tw(_hero_switch_tween, node, "modulate:a", 1.0, 0.18, delay, Tween.TRANS_CUBIC, Tween.EASE_OUT)

	# Sequential difficulty star pop-in cascade
	for i in range(mini(diff_stars, _stars_row.get_child_count())):
		var star := _stars_row.get_child(i) as TextureRect
		star.scale = Vector2(0.45, 0.45)
		_tw(
			_hero_switch_tween,
			star,
			"scale",
			Vector2.ONE,
			0.22,
			0.06 + float(i) * 0.036,
			Tween.TRANS_BACK,
			Tween.EASE_OUT
		)

	if _enter_btn_fx != null and GameState.is_race_stage_unlocked(_selected_idx):
		_enter_btn_fx.trigger_sheen(0.44)


func _apply_stage_selection(idx: int, animate: bool) -> void:
	if _stages.is_empty():
		return
	var prev_idx := _selected_idx
	_selected_idx = clampi(idx, 0, _stages.size() - 1)
	var switch_dir := 1.0 if _selected_idx >= prev_idx else -1.0
	var actually_changed := _selected_idx != prev_idx
	GameState.select_race_stage(_selected_idx)
	var stage := _stages[_selected_idx]
	var unlocked := GameState.is_race_stage_unlocked(_selected_idx)

	# Update hero background slot (with smooth directional crossfade when switching stages)
	var bg_path := str(stage.get("bg_texture", ""))
	var tex := _get_cached_texture(bg_path)
	if tex != null:
		_set_hero_background_texture(tex, animate, switch_dir)
	elif _active_bg_tex == null:
		_empty_bg_backdrop.visible = true

	# Update hero texts
	_kicker_label.text = (
		"%s / %02d · %s"
		% [
			str(stage.get("index_str", "01")),
			_stages.size(),
			str(stage.get("series", "鹭岛环岛赛事")),
		]
	)
	_hero_title_label.text = str(stage.get("hero_title", "环岛极速赛"))
	_subtitle_en_label.text = str(stage.get("subtitle_en", "ISLAND CIRCUIT · STAGE 01"))
	_meta_left_label.text = (
		"%s · 全长 %.1f KM · 难度 "
		% [
			str(stage.get("location", "海滨环岛路")),
			float(stage.get("length_km", 4.2)),
		]
	)
	_meta_right_label.text = " · 目标: 前 %d 名" % int(stage.get("target_rank", 3))

	var cleared_total := GameState.get_cleared_stage_count()
	if _section_label != null:
		_section_label.text = "关卡选择  ·  已通关 %d / %d" % [cleared_total, _stages.size()]

	var stage_rec := GameState.get_stage_progress(str(stage.get("id", "")))
	_update_hero_record_card(stage_rec)

	var diff := clampi(int(stage.get("difficulty", 2)), 0, 5)
	for i in range(_stars_row.get_child_count()):
		var star := _stars_row.get_child(i) as TextureRect
		if i < diff:
			star.texture = ICON_STAR_FILLED
			star.modulate = Color(1.0, 1.0, 1.0, 0.98)
		else:
			star.texture = ICON_STAR_EMPTY
			star.modulate = Color(1.0, 1.0, 1.0, 0.56)

	# Update primary CTA button
	if unlocked:
		_enter_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		_enter_btn.add_theme_stylebox_override("normal", _sb_cta_unlocked)
		_enter_btn.add_theme_stylebox_override("hover", _sb_cta_unlocked_hover)
		_enter_btn.add_theme_stylebox_override("pressed", _sb_cta_unlocked_pressed)
		_enter_btn_label.text = "进入比赛"
		_enter_btn_label.add_theme_color_override("font_color", Color(0.075, 0.094, 0.118, 1.0))
		_enter_btn_arrow_wrap.visible = true
		_enter_btn_lock.visible = false
		if _enter_btn_fx != null:
			_enter_btn_fx.visible = true
	else:
		_enter_btn.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN
		_enter_btn.add_theme_stylebox_override("normal", _sb_cta_locked)
		_enter_btn.add_theme_stylebox_override("hover", _sb_cta_locked)
		_enter_btn.add_theme_stylebox_override("pressed", _sb_cta_locked)
		_enter_btn_label.text = "暂未解锁"
		_enter_btn_label.add_theme_color_override("font_color", Color(0.86, 0.89, 0.93, 0.88))
		_enter_btn_arrow_wrap.visible = false
		_enter_btn_lock.visible = true
		if _enter_btn_fx != null:
			_enter_btn_fx.visible = false

	if animate and actually_changed:
		_play_hero_stage_switch_anim(switch_dir, diff)

	# Update all 8 stage cards
	for entry in _card_entries:
		var ci := int(entry["index"])
		var is_sel := ci == _selected_idx
		var is_open := GameState.is_race_stage_unlocked(ci)
		var slot := entry["slot"] as Control
		var btn := entry["button"] as Button
		var margin := entry["margin"] as MarginContainer
		var vb := entry["vbox"] as VBoxContainer
		var preview_panel := entry["preview_panel"] as PanelContainer
		var bg_thumb_tex := entry["bg_thumb_tex"] as TextureRect
		var curve_margin := entry["curve_margin"] as MarginContainer
		var curve_thumb_tex := entry["curve_thumb_tex"] as TextureRect
		var footer_margin := entry["footer_margin"] as MarginContainer
		var title_row := entry["title_row"] as HBoxContainer
		var title_lbl := entry["title_lbl"] as Label
		var lock_wrap := entry["lock_wrap"] as MarginContainer
		var lock_icon := entry["lock_icon"] as TextureRect
		var sub_lbl := entry["sub_lbl"] as Label
		var clear_badge := entry["clear_badge"] as PanelContainer
		var clear_badge_lbl := entry["clear_badge_lbl"] as Label
		var card_fx := entry["fx"] as UiMotionFxScript.CardSheenOverlay
		var st_rec := GameState.get_stage_progress(str(_stages[ci].get("id", "")))
		var is_cleared := bool(st_rec.get("cleared", false))
		var best_rank := int(st_rec.get("best_rank", 0))

		if clear_badge != null:
			clear_badge.visible = is_cleared
			if is_cleared and clear_badge_lbl != null:
				clear_badge_lbl.text = "第 %d 名" % best_rank if best_rank > 0 else "已通关"

		var target_h := CARD_SELECTED_H if is_sel else CARD_UNSELECTED_H
		var old_h_tw: Tween = entry.get("height_tw", null)
		if old_h_tw != null and old_h_tw.is_valid():
			old_h_tw.kill()
		if animate:
			var tw := create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
			entry["height_tw"] = tw
			tw.tween_property(slot, "custom_minimum_size:y", target_h, 0.20)
		else:
			slot.custom_minimum_size = Vector2(CARD_MIN_W, target_h)

		if not _is_animating:
			var old_hover_tw: Tween = entry.get("hover_tw", null)
			if old_hover_tw != null and old_hover_tw.is_valid():
				old_hover_tw.kill()
			_set_card_slide_y(btn, 0.0)

		if is_sel:
			if card_fx != null:
				card_fx.set_pinned(true, animate)
				if animate and actually_changed:
					card_fx.trigger_sheen(0.42)
			btn.add_theme_stylebox_override("normal", _sb_card_selected)
			btn.add_theme_stylebox_override("hover", _sb_card_selected)
			btn.add_theme_stylebox_override("pressed", _sb_card_selected)
			margin.add_theme_constant_override("margin_left", 7)
			margin.add_theme_constant_override("margin_right", 7)
			margin.add_theme_constant_override("margin_top", 7)
			margin.add_theme_constant_override("margin_bottom", 8)
			vb.add_theme_constant_override("separation", 6)
			preview_panel.add_theme_stylebox_override("panel", _sb_preview_selected)
			var has_bg_thumb := bg_thumb_tex.texture != null
			bg_thumb_tex.visible = has_bg_thumb
			curve_margin.visible = not has_bg_thumb
			curve_thumb_tex.modulate = Color(1.0, 1.0, 1.0, 0.96)
			footer_margin.add_theme_constant_override("margin_left", 2)
			footer_margin.add_theme_constant_override("margin_right", 2)
			footer_margin.add_theme_constant_override("margin_top", 1)
			footer_margin.add_theme_constant_override("margin_bottom", 1)
			title_row.alignment = BoxContainer.ALIGNMENT_BEGIN
			title_lbl.add_theme_font_override("font", UI_FONT)
			title_lbl.add_theme_font_size_override("font_size", 27)
			title_lbl.add_theme_color_override("font_color", Color(0.08, 0.10, 0.13, 1.0))
			lock_wrap.visible = not is_open
			lock_icon.visible = not is_open
			lock_icon.modulate = Color(0.36, 0.40, 0.46, 0.90)
			sub_lbl.visible = true
			if not is_open:
				sub_lbl.text = "通关前置解锁"
			elif is_cleared and best_rank > 0:
				sub_lbl.text = "已通关 · 第%d名" % best_rank
			elif is_cleared:
				sub_lbl.text = "已通关"
			elif best_rank > 0:
				sub_lbl.text = "最佳 · 第%d名" % best_rank
			else:
				sub_lbl.text = "当前关卡"
		else:
			if card_fx != null:
				card_fx.set_pinned(false, animate)
			btn.add_theme_stylebox_override("normal", _sb_card_unselected)
			btn.add_theme_stylebox_override("hover", _sb_card_unselected_hover)
			btn.add_theme_stylebox_override("pressed", _sb_card_unselected_hover)
			margin.add_theme_constant_override("margin_left", 6)
			margin.add_theme_constant_override("margin_right", 6)
			margin.add_theme_constant_override("margin_top", 7)
			margin.add_theme_constant_override("margin_bottom", 8)
			vb.add_theme_constant_override("separation", 6)
			preview_panel.add_theme_stylebox_override("panel", _sb_preview_unselected)
			bg_thumb_tex.visible = false
			curve_margin.visible = curve_thumb_tex.texture != null
			curve_thumb_tex.modulate = Color(1.0, 1.0, 1.0, 0.92 if is_open else 0.72)
			footer_margin.add_theme_constant_override("margin_left", 0)
			footer_margin.add_theme_constant_override("margin_right", 0)
			footer_margin.add_theme_constant_override("margin_top", 0)
			footer_margin.add_theme_constant_override("margin_bottom", 0)
			title_row.alignment = BoxContainer.ALIGNMENT_CENTER
			title_lbl.add_theme_font_override("font", UI_FONT)
			title_lbl.add_theme_font_size_override("font_size", 27)
			title_lbl.add_theme_color_override("font_color", Color(0.92, 0.94, 0.96, 0.94))
			lock_wrap.visible = not is_open
			lock_icon.visible = not is_open
			lock_icon.modulate = Color(0.78, 0.82, 0.86, 0.80)
			sub_lbl.visible = false

	if _selected_idx >= 0 and _selected_idx < _card_entries.size():
		call_deferred("_smooth_scroll_to_stage_card", _selected_idx, animate)
	_connector_canvas.call_deferred("queue_redraw")


func _stop_card_scroll() -> void:
	if _cards_scroll_tween != null and _cards_scroll_tween.is_valid():
		_cards_scroll_tween.kill()


func _on_cards_resized() -> void:
	# Wait for the HBoxContainer to lay out the cards at their new widths.
	call_deferred("_smooth_scroll_to_stage_card", _selected_idx, false)


func _smooth_scroll_to_stage_card(idx: int, animate: bool) -> void:
	_stop_card_scroll()
	if _cards_scroll == null or idx < 0 or idx >= _card_entries.size():
		return
	var slot := _card_entries[idx]["slot"] as Control
	if slot == null:
		return
	var view_w := _cards_scroll.size.x
	if view_w <= 10.0:
		return
	var total_w := _cards_row.size.x
	if total_w <= view_w + 2.0:
		return
	var target_center := slot.position.x + slot.size.x * 0.5
	var desired := clampf(target_center - view_w * 0.5, 0.0, maxf(total_w - view_w, 0.0))
	if not animate:
		_cards_scroll.scroll_horizontal = int(roundf(desired))
		return
	_cards_scroll_tween = create_tween().set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	_cards_scroll_tween.tween_property(
		_cards_scroll, "scroll_horizontal", int(roundf(desired)), 0.26
	)


func _update_hero_record_card(rec: Dictionary) -> void:
	if _record_card == null:
		return
	var cleared := bool(rec.get("cleared", false))
	var best_rank := int(rec.get("best_rank", 0))
	var best_time := float(rec.get("best_time_sec", 0.0))
	var plays := int(rec.get("plays", 0))

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.055, 0.075, 0.102, 0.78)
	sb.border_width_left = 3
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.border_color = (
		UiMotionFxScript.COLOR_CYAN if cleared else Color(1.0, 1.0, 1.0, 0.24)
	)
	sb.content_margin_left = 14.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 8.0
	sb.content_margin_bottom = 8.0
	_record_card.add_theme_stylebox_override("panel", sb)

	if cleared:
		_record_kicker_label.text = "已通关  ·  BEST RECORD"
		_record_kicker_label.add_theme_color_override("font_color", UiMotionFxScript.COLOR_CYAN)
		var time_txt := GameState.format_race_time(best_time) if best_time > 0.0 else "--:--.-"
		var rank_txt := "第 %d 名" % best_rank if best_rank > 0 else "已达标"
		_record_value_label.text = "最佳 %s  ·  %s" % [rank_txt, time_txt]
		_record_value_label.add_theme_color_override("font_color", Color.WHITE)
	elif best_rank > 0 or best_time > 0.0:
		_record_kicker_label.text = "历史记录  ·  BEST RECORD"
		_record_kicker_label.add_theme_color_override("font_color", Color(0.84, 0.89, 0.95, 0.86))
		var time_txt := GameState.format_race_time(best_time) if best_time > 0.0 else "--:--.-"
		var rank_txt := "第 %d 名" % best_rank if best_rank > 0 else "已完赛"
		_record_value_label.text = "最佳 %s  ·  %s" % [rank_txt, time_txt]
		_record_value_label.add_theme_color_override("font_color", Color(0.95, 0.97, 1.0, 0.95))
	elif plays > 0:
		_record_kicker_label.text = "关卡进度  ·  ATTEMPTED"
		_record_kicker_label.add_theme_color_override("font_color", Color(0.76, 0.83, 0.90, 0.82))
		_record_value_label.text = "已挑战 %d 次 · 尚未完赛" % plays
		_record_value_label.add_theme_color_override("font_color", Color(0.84, 0.89, 0.94, 0.90))
	else:
		_record_kicker_label.text = "关卡进度  ·  STAGE RECORD"
		_record_kicker_label.add_theme_color_override("font_color", Color(0.68, 0.76, 0.84, 0.80))
		_record_value_label.text = "尚未挑战 · 暂无成绩"
		_record_value_label.add_theme_color_override("font_color", Color(0.82, 0.87, 0.93, 0.86))


func _on_enter_race_pressed() -> void:
	if _is_launching_race:
		return
	if overlay_mode and not _is_open:
		return
	if not GameState.is_race_stage_unlocked(_selected_idx):
		AudioManager.play_ui_back()
		return
	AudioManager.play_ui_click()
	GameState.go_race(self)


func _toggle_settings() -> void:
	if _is_launching_race:
		return
	if overlay_mode and not _is_open:
		return
	if _settings_overlay != null:
		_settings_overlay.toggle()


func _build_settings_overlay() -> void:
	_settings_overlay = SettingsOverlay.new()
	(
		_settings_overlay
		. set_shortcuts(
			[
				{"key": "← / →", "label": "切换关卡"},
				{"key": "Enter", "label": "进入比赛"},
				{"key": "ESC", "label": "返回"},
			]
		)
	)
	_settings_overlay.opened.connect(_animate_chrome_for_settings.bind(false))
	_settings_overlay.closed.connect(_animate_chrome_for_settings.bind(true))
	add_child(_settings_overlay)


func _animate_chrome_for_settings(show_chrome: bool) -> void:
	if _is_launching_race or (overlay_mode and not _is_open):
		return
	if _settings_dim_tween != null and _settings_dim_tween.is_valid():
		_settings_dim_tween.kill()
	var target_a := 1.0 if show_chrome else 0.0
	var dur := 0.24 if show_chrome else 0.16
	var delay := 0.12 if show_chrome else 0.0
	var ease_t := Tween.EASE_OUT if show_chrome else Tween.EASE_IN
	_settings_dim_tween = create_tween().set_parallel(true)
	_tw(_settings_dim_tween, _top_right_anchor, "modulate:a", target_a, dur, delay, Tween.TRANS_CUBIC, ease_t)
	_tw(_settings_dim_tween, _top_right_anchor, "position:x", 0.0 if show_chrome else 64.0, dur, delay, Tween.TRANS_CUBIC, ease_t)
	_tw(_settings_dim_tween, _hero_anchor, "modulate:a", target_a, dur, delay, Tween.TRANS_CUBIC, ease_t)
	_tw(_settings_dim_tween, _hero_anchor, "position:x", 0.0 if show_chrome else -180.0, dur, delay, Tween.TRANS_CUBIC, ease_t)
	_tw(_settings_dim_tween, _bottom_anchor, "modulate:a", target_a, dur, delay, Tween.TRANS_CUBIC, ease_t)
	_tw(_settings_dim_tween, _bottom_anchor, "position:y", 0.0 if show_chrome else 96.0, dur, delay, Tween.TRANS_CUBIC, ease_t)


func _build_loading_ui() -> void:
	_loading_layer = Control.new()
	_loading_layer.name = "InPlaceLoadingLayer"
	_loading_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_loading_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_layer.visible = false
	add_child(_loading_layer)

	# Shared progress module below the centered title
	_loading_module = UiMotionFxScript.SegmentedLoadingModule.new()
	_loading_module.name = "CenteredLoadingModule"
	_loading_module.segment_count = LOADING_SEGMENT_COUNT
	_loading_module.setup(LOADING_BAR_WIDTH, BODY_FONT, NUMERIC_FONT)
	_loading_module.set_milestones(
		["01 赛场场景", "02 赛道地标", "03 参赛车阵", "04 引擎发车"],
		PackedFloat32Array([0.0, 0.42, 0.74, 0.88])
	)
	_loading_module.modulate.a = 0.0
	_loading_layer.add_child(_loading_module)

	# Bottom whisper-light 0px tip strip (slides up gently in a plain full-rect anchor)
	_loading_tip_anchor = Control.new()
	_loading_tip_anchor.name = "LoadingTipAnchor"
	_loading_tip_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_loading_tip_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_tip_anchor.modulate.a = 0.0
	_loading_layer.add_child(_loading_tip_anchor)

	var tip_center := CenterContainer.new()
	tip_center.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	tip_center.offset_top = -88.0
	tip_center.offset_bottom = -32.0
	tip_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_tip_anchor.add_child(tip_center)

	_loading_tip_card = PanelContainer.new()
	_loading_tip_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tip_sb := StyleBoxFlat.new()
	tip_sb.bg_color = Color(0.043, 0.063, 0.094, 0.76)
	tip_sb.border_width_left = 3
	tip_sb.border_color = UiMotionFxScript.COLOR_CYAN
	tip_sb.content_margin_left = 18.0
	tip_sb.content_margin_right = 18.0
	tip_sb.content_margin_top = 10.0
	tip_sb.content_margin_bottom = 10.0
	_loading_tip_card.add_theme_stylebox_override("panel", tip_sb)
	tip_center.add_child(_loading_tip_card)

	_loading_tip_label = Label.new()
	_loading_tip_label.text = ""
	_loading_tip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_loading_tip_label.add_theme_font_override("font", BODY_FONT)
	_loading_tip_label.add_theme_font_size_override("font_size", 23)
	_loading_tip_label.add_theme_color_override("font_color", Color(0.84, 0.89, 0.94, 0.90))
	_loading_tip_card.add_child(_loading_tip_label)

	# 100% READY crisp horizontal cyan ignition seam (brief flash before smooth fade-out)
	_ready_seam = ColorRect.new()
	_ready_seam.name = "ReadySeam"
	_ready_seam.anchor_left = 0.0
	_ready_seam.anchor_right = 1.0
	_ready_seam.anchor_top = 0.5
	_ready_seam.anchor_bottom = 0.5
	_ready_seam.offset_top = -1.0
	_ready_seam.offset_bottom = 1.0
	_ready_seam.color = Color(0.86, 1.0, 0.99, 0.96)
	_ready_seam.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ready_seam.visible = false
	_loading_layer.add_child(_ready_seam)


func _on_viewport_resized() -> void:
	if _is_launching_race and _loading_intro_settled and not _is_revealing_race:
		_snap_loading_centered_layout()


func is_launching_race() -> bool:
	return _is_launching_race


func is_loading_intro_settled() -> bool:
	return _loading_intro_settled


func get_loading_progress() -> float:
	return _loading_module.get_target_progress() if _loading_module != null else 0.0


func get_loading_status_text() -> String:
	return _loading_module.get_status_text() if _loading_module != null else ""


func set_loading_progress(progress: float, status: String = "") -> void:
	if _loading_module != null:
		_loading_module.set_progress(progress, status)


func set_loading_progress_immediate(progress: float, status: String = "") -> void:
	if _loading_module != null:
		_loading_module.set_progress_immediate(progress, status)


func _compute_centered_loading_layout() -> Dictionary:
	var vp_sz := size if (size.x > 64.0 and size.y > 64.0) else get_viewport_rect().size
	var vp_w := maxf(vp_sz.x, 640.0)
	var vp_h := maxf(vp_sz.y, 400.0)
	var hero_origin_x := _hero_root.position.x
	var bar_w := minf(LOADING_BAR_WIDTH, maxf(vp_w - 112.0, 280.0))

	# Reset cached sizes so each line reports its true rendered width for the active stage
	_kicker_label.reset_size()
	_hero_title_label.reset_size()
	_subtitle_en_label.reset_size()
	_meta_row.reset_size()

	var y_shift := clampf((vp_h - 420.0) * 0.5 - 20.0 - 72.0, 12.0, 140.0)
	var hero_specs: Array[Dictionary] = [
		{"node": _hero_accent_fx, "base_y": 72.0, "width": HERO_ACCENT_WIDTH},
		{"node": _kicker_label, "base_y": 90.0, "width": _kicker_label.get_combined_minimum_size().x},
		{"node": _hero_title_label, "base_y": 130.0, "width": _hero_title_label.get_combined_minimum_size().x},
		{"node": _subtitle_en_label, "base_y": 244.0, "width": _subtitle_en_label.get_combined_minimum_size().x},
		{"node": _meta_row, "base_y": 284.0, "width": _meta_row.get_combined_minimum_size().x},
	]
	for spec in hero_specs:
		var line_w := float(spec["width"])
		spec["target_x"] = roundf((vp_w - line_w) * 0.5 - hero_origin_x)
		spec["target_y"] = roundf(float(spec["base_y"]) + y_shift)

	var meta_h := maxf(_meta_row.get_combined_minimum_size().y, 32.0)
	var mod_x := roundf((vp_w - bar_w) * 0.5)
	var mod_y := roundf(minf(284.0 + y_shift + meta_h + 30.0, vp_h - 236.0))

	return {
		"vp_size": Vector2(vp_w, vp_h),
		"bar_w": bar_w,
		"mod_pos": Vector2(mod_x, mod_y),
		"hero_specs": hero_specs,
	}


func _snap_loading_centered_layout() -> void:
	var layout := _compute_centered_loading_layout()
	var bar_w := float(layout["bar_w"])
	var mod_pos := layout["mod_pos"] as Vector2
	for spec in layout["hero_specs"]:
		var node := spec["node"] as Control
		node.position = Vector2(float(spec["target_x"]), float(spec["target_y"]))
	_loading_module.custom_minimum_size = Vector2(bar_w, 0.0)
	_loading_module.size = Vector2(bar_w, _loading_module.get_combined_minimum_size().y)
	_loading_module.position = mod_pos


func enter_in_place_loading(
	tip: String,
	initial_progress: float = 0.04,
	status: String = "正在异步加载场景资源…"
) -> void:
	if _is_launching_race:
		return
	_is_launching_race = true
	_is_revealing_race = false
	_loading_intro_settled = false
	_is_open = true
	_is_animating = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = true
	modulate.a = 1.0

	if GameState.progress_changed.is_connected(_on_progress_changed):
		GameState.progress_changed.disconnect(_on_progress_changed)
	if _settings_overlay != null and _settings_overlay.is_open():
		_settings_overlay.visible = false
	if _transition_tween != null and _transition_tween.is_valid():
		_transition_tween.kill()
	if _hero_switch_tween != null and _hero_switch_tween.is_valid():
		_hero_switch_tween.kill()
	if _settings_dim_tween != null and _settings_dim_tween.is_valid():
		_settings_dim_tween.kill()
	if _loading_morph_tween != null and _loading_morph_tween.is_valid():
		_loading_morph_tween.kill()
	if _loading_reveal_tween != null and _loading_reveal_tween.is_valid():
		_loading_reveal_tween.kill()

	# Normalize root anchors in case user triggered launch mid-entrance animation
	_bg_layer.modulate.a = 1.0
	_hero_anchor.position = Vector2.ZERO
	_hero_anchor.modulate.a = 1.0
	_bottom_anchor.position = Vector2.ZERO
	_bottom_anchor.modulate.a = 1.0
	_top_right_anchor.modulate.a = 1.0
	_top_right_anchor.position = Vector2.ZERO

	# Disable hover/clicks on outgoing interactive buttons immediately
	_enter_btn.disabled = true
	_back_btn.disabled = true
	_settings_btn.disabled = true
	for entry in _card_entries:
		var old_tw: Tween = entry.get("hover_tw", null)
		if old_tw != null and old_tw.is_valid():
			old_tw.kill()
		(entry["button"] as Button).disabled = true

	if _enter_btn_fx != null:
		_enter_btn_fx.trigger_sheen(0.32)

	# Configure shared Variant A loading progress UI
	_loading_module.reset(initial_progress, status)
	_loading_tip_label.text = tip
	_loading_tip_anchor.visible = not tip.is_empty()
	_ready_seam.visible = false

	var layout := _compute_centered_loading_layout()
	var bar_w := float(layout["bar_w"])
	var mod_pos := layout["mod_pos"] as Vector2
	var hero_specs: Array = layout["hero_specs"]

	_loading_layer.visible = true
	_loading_module.set_bar_width(bar_w)
	_loading_module.position = Vector2(mod_pos.x, mod_pos.y + 28.0)
	_loading_module.modulate.a = 0.0

	_loading_tip_anchor.position = Vector2(0.0, 16.0)
	_loading_tip_anchor.modulate.a = 0.0

	_loading_scrim.visible = true
	_loading_scrim.modulate.a = 0.0

	_loading_morph_tween = create_tween().set_parallel(true)
	_loading_morph_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)

	# 1. CTA button & stage record card slide out left (0-250ms, QUAD_IN)
	_tw(_loading_morph_tween, _record_card, "position:x", -560.0, 0.22, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_loading_morph_tween, _record_card, "modulate:a", 0.0, 0.16, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_loading_morph_tween, _enter_btn, "position:x", -440.0, 0.23, 0.03, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_loading_morph_tween, _enter_btn, "modulate:a", 0.0, 0.17, 0.03, Tween.TRANS_QUAD, Tween.EASE_IN)

	# 2. Top-right navigation slides out right
	_tw(_loading_morph_tween, _top_right_anchor, "position:x", TOP_RIGHT_SLIDE_OFF_X, 0.22, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_loading_morph_tween, _top_right_anchor, "modulate:a", 0.0, 0.16, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)

	# 3. Bottom connector dots fade immediately; header & 8 stage cards stagger-slide out downward
	_tw(_loading_morph_tween, _connector_canvas, "modulate:a", 0.0, 0.10, 0.0, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_loading_morph_tween, _section_label, "position:y", BOTTOM_SLIDE_OFF_Y, 0.22, 0.02, Tween.TRANS_QUAD, Tween.EASE_IN)
	_tw(_loading_morph_tween, _section_label, "modulate:a", 0.0, 0.16, 0.02, Tween.TRANS_QUAD, Tween.EASE_IN)

	var card_count := _card_entries.size()
	for i in range(card_count):
		var btn := _card_entries[i]["button"] as Control
		var delay := float(card_count - 1 - i) * 0.012
		_tw_card_slide_y(_loading_morph_tween, btn, BOTTOM_SLIDE_OFF_Y, 0.22, delay, Tween.TRANS_QUAD, Tween.EASE_IN)
		_tw(_loading_morph_tween, btn, "modulate:a", 0.0, 0.15, delay, Tween.TRANS_QUAD, Tween.EASE_IN)

	# 4. Backdrop pushes subtly forward + asymmetric LeftScrim cross-morphs into centered focus veil
	(
		_loading_morph_tween
		. tween_method(func(v: float) -> void: _loading_focus = v, _loading_focus, 1.0, 0.48)
		. set_delay(0.04)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	_tw(_loading_morph_tween, _left_scrim, "modulate:a", 0.0, 0.42, 0.04, Tween.TRANS_CUBIC, Tween.EASE_OUT)
	_tw(_loading_morph_tween, _bot_scrim, "modulate:a", 0.0, 0.42, 0.04, Tween.TRANS_CUBIC, Tween.EASE_OUT)
	_tw(_loading_morph_tween, _loading_scrim, "modulate:a", 1.0, 0.46, 0.04, Tween.TRANS_CUBIC, Tween.EASE_OUT)

	# 5. Five hero lines glide individually to true horizontal & optical vertical center
	for i in range(hero_specs.size()):
		var spec: Dictionary = hero_specs[i]
		var node := spec["node"] as Control
		var delay := 0.06 + float(i) * 0.026
		_tw(_loading_morph_tween, node, "position:x", float(spec["target_x"]), 0.44, delay, Tween.TRANS_EXPO, Tween.EASE_OUT)
		_tw(_loading_morph_tween, node, "position:y", float(spec["target_y"]), 0.44, delay, Tween.TRANS_EXPO, Tween.EASE_OUT)
		_tw(_loading_morph_tween, node, "modulate:a", 1.0, 0.22, delay, Tween.TRANS_CUBIC, Tween.EASE_OUT)

	# 6. Variant A centered segmented RPM telemetry bar slides up + fades in below metadata
	_tw(_loading_morph_tween, _loading_module, "position:y", mod_pos.y, 0.40, 0.22, Tween.TRANS_EXPO, Tween.EASE_OUT)
	_tw(_loading_morph_tween, _loading_module, "modulate:a", 1.0, 0.28, 0.22, Tween.TRANS_CUBIC, Tween.EASE_OUT)

	if _loading_tip_anchor.visible:
		_tw(_loading_morph_tween, _loading_tip_anchor, "position:y", 0.0, 0.36, 0.30, Tween.TRANS_EXPO, Tween.EASE_OUT)
		_tw(_loading_morph_tween, _loading_tip_anchor, "modulate:a", 1.0, 0.28, 0.30, Tween.TRANS_CUBIC, Tween.EASE_OUT)

	# Mark intro settled once buttons are gone and centering has locked in (~0.42s),
	# so heavy change_scene_to_packed() never causes a mid-glide frame hitch.
	var settle_tw := create_tween()
	settle_tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	settle_tw.tween_interval(LOADING_INTRO_SETTLE_SEC)
	settle_tw.tween_callback(
		func() -> void:
			_loading_intro_settled = true
			loading_intro_settled.emit()
	)

	_update_process_state()


func finish_loading_and_reveal(hold_sec: float = 0.10, on_finished: Callable = Callable()) -> void:
	if _is_revealing_race:
		return
	_is_revealing_race = true
	set_loading_progress_immediate(1.0, "赛场就绪 · 即将进入发车格")

	if _loading_reveal_tween != null and _loading_reveal_tween.is_valid():
		_loading_reveal_tween.kill()

	var vp_sz := size if (size.x > 64.0 and size.y > 64.0) else get_viewport_rect().size
	_ready_seam.pivot_offset = Vector2(vp_sz.x * 0.5, 1.0)
	_ready_seam.scale = Vector2(0.0, 1.0)
	_ready_seam.modulate.a = 0.95
	_ready_seam.visible = true

	_loading_reveal_tween = create_tween()
	_loading_reveal_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	if hold_sec > 0.0:
		_loading_reveal_tween.tween_interval(hold_sec)

	# Phase 1: Brief crisp cyan center seam pulse at 100% READY
	(
		_loading_reveal_tween
		. tween_property(_ready_seam, "scale:x", 1.0, 0.14)
		. set_trans(Tween.TRANS_EXPO)
		. set_ease(Tween.EASE_OUT)
	)

	# Phase 2: Smooth fade-out into live 3D starting grid with gentle upward release drift
	var mod_y := _loading_module.position.y if _loading_module != null else 0.0
	(
		_loading_reveal_tween
		. tween_property(_ready_seam, "modulate:a", 0.0, 0.14)
		. set_trans(Tween.TRANS_QUAD)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_loading_reveal_tween
		. parallel()
		. tween_property(self, "modulate:a", 0.0, 0.30)
		. set_delay(0.02)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_loading_reveal_tween
		. parallel()
		. tween_property(_hero_anchor, "position:y", -12.0, 0.30)
		. set_delay(0.02)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_loading_reveal_tween
		. parallel()
		. tween_property(_loading_module, "position:y", mod_y - 12.0, 0.30)
		. set_delay(0.02)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)

	_loading_reveal_tween.tween_callback(
		func() -> void:
			mouse_filter = Control.MOUSE_FILTER_IGNORE
			if on_finished.is_valid():
				on_finished.call()
	)
