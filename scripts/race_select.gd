extends Control

const TITLE_FONT: Font = preload("res://resources/race_select_title_font.tres")
const UI_FONT: Font = preload("res://resources/race_select_ui_font.tres")
const UI_BOLD_FONT: Font = preload("res://resources/race_select_ui_bold_font.tres")

const ICON_ARROW_LEFT: Texture2D = preload("res://assets/ui/race_select/icon_arrow_left.svg")
const ICON_ARROW_RIGHT: Texture2D = preload("res://assets/ui/home/icon_arrow_right.svg")
const ICON_SETTINGS: Texture2D = preload("res://assets/ui/home/icon_settings.svg")
const ICON_LOCK: Texture2D = preload("res://assets/ui/race_select/icon_lock.svg")
const ICON_STAR_FILLED: Texture2D = preload("res://assets/ui/race_select/icon_star_filled.svg")
const ICON_STAR_EMPTY: Texture2D = preload("res://assets/ui/race_select/icon_star_empty.svg")

const BASE_DARK_BG := Color(0.067, 0.090, 0.110, 1.0)

const CARD_GAP := 19
const CARD_SELECTED_H := 154.0
const CARD_UNSELECTED_H := 124.0

var _stages: Array[Dictionary] = []
var _selected_idx: int = 0
var _card_entries: Array[Dictionary] = []

# Background & scrim nodes
var _stage_bg_prev_rect: TextureRect
var _stage_bg_rect: TextureRect
var _empty_bg_backdrop: TextureRect
var _bg_fade_tween: Tween
var _tex_cache: Dictionary = {}

# Top-right nav nodes
var _top_right_nav: HBoxContainer
var _back_btn: Button
var _settings_btn: Button
var _gear_icon: TextureRect
var _nav_fade_tween: Tween = null

# Hero section nodes
var _kicker_label: Label
var _hero_title_label: Label
var _subtitle_en_label: Label
var _meta_left_label: Label
var _stars_row: HBoxContainer
var _meta_right_label: Label
var _enter_btn: Button
var _enter_btn_label: Label
var _enter_btn_arrow_wrap: Control
var _enter_btn_arrow: TextureRect
var _enter_btn_lock: TextureRect

# Bottom carousel nodes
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
	_stages = GameState.get_race_stages()
	_selected_idx = clampi(GameState.selected_race_stage_index, 0, maxi(_stages.size() - 1, 0))

	_init_styleboxes()
	_build_background_layers()
	_build_top_right_controls()
	_build_hero_block()
	_build_stage_selector_strip()
	_build_settings_overlay()

	AudioManager.play_music_mode("frontend")
	_apply_stage_selection(_selected_idx, false)


func _unhandled_input(event: InputEvent) -> void:
	if _settings_overlay != null and _settings_overlay.is_open():
		if event.is_action_pressed("game_pause"):
			_settings_overlay.close()
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("game_pause"):
		AudioManager.play_ui_back()
		GameState.go_home()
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
		elif k.keycode == KEY_RIGHT:
			if _selected_idx < _stages.size() - 1:
				AudioManager.play_ui_click()
				_apply_stage_selection(_selected_idx + 1, true)
		elif k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER:
			_on_enter_race_pressed()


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
	# 1. Deep charcoal base color matching mockup left side (#11171C)
	var base := ColorRect.new()
	base.name = "BaseBg"
	base.set_anchors_preset(Control.PRESET_FULL_RECT)
	base.color = BASE_DARK_BG
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(base)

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
	add_child(_empty_bg_backdrop)

	# 3. Stage full-bleed background slot (with smooth crossfade underlay)
	_stage_bg_prev_rect = TextureRect.new()
	_stage_bg_prev_rect.name = "StageBgPrevTexture"
	_stage_bg_prev_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage_bg_prev_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_stage_bg_prev_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_stage_bg_prev_rect.visible = false
	_stage_bg_prev_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage_bg_prev_rect)

	_stage_bg_rect = TextureRect.new()
	_stage_bg_rect.name = "StageBgTexture"
	_stage_bg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_stage_bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_stage_bg_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_stage_bg_rect.visible = false
	_stage_bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_stage_bg_rect)

	# 4. Left-to-right dark gradient scrim (matches exact dark-left vignette of reference)
	var left_grad := Gradient.new()
	left_grad.offsets = PackedFloat32Array([0.0, 0.15, 0.34, 0.56, 1.0])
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

	var left_scrim := TextureRect.new()
	left_scrim.name = "LeftScrim"
	left_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	left_scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	left_scrim.stretch_mode = TextureRect.STRETCH_SCALE
	left_scrim.texture = left_tex
	left_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(left_scrim)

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

	var bot_scrim := TextureRect.new()
	bot_scrim.name = "BottomScrim"
	bot_scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	bot_scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bot_scrim.stretch_mode = TextureRect.STRETCH_SCALE
	bot_scrim.texture = bot_tex
	bot_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bot_scrim)


func _build_top_right_controls() -> void:
	_top_right_nav = HBoxContainer.new()
	_top_right_nav.name = "TopRightNav"
	_top_right_nav.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_top_right_nav.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_top_right_nav.offset_top = 44.0
	_top_right_nav.offset_bottom = 92.0
	_top_right_nav.offset_right = -72.0
	_top_right_nav.offset_left = -280.0
	_top_right_nav.alignment = BoxContainer.ALIGNMENT_END
	_top_right_nav.add_theme_constant_override("separation", 14)
	add_child(_top_right_nav)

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

	# Back to Home button ("← 返回主页") — matched 48px height & sharp white style with Home
	_back_btn = Button.new()
	_back_btn.name = "BackHomeBtn"
	_back_btn.custom_minimum_size = Vector2(140.0, 48.0)
	_back_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	_back_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_back_btn.focus_mode = Control.FOCUS_NONE
	_back_btn.tooltip_text = "返回主页 (ESC)"
	_back_btn.add_theme_stylebox_override("normal", nav_normal)
	_back_btn.add_theme_stylebox_override("hover", nav_hover)
	_back_btn.add_theme_stylebox_override("pressed", nav_pressed)
	_back_btn.add_theme_stylebox_override("focus", nav_hover)
	_back_btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_back()
			GameState.go_home()
	)
	_top_right_nav.add_child(_back_btn)

	var back_center := CenterContainer.new()
	back_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	back_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back_btn.add_child(back_center)

	var back_inner := HBoxContainer.new()
	back_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back_inner.alignment = BoxContainer.ALIGNMENT_CENTER
	back_inner.add_theme_constant_override("separation", 8)
	back_center.add_child(back_inner)

	var back_arrow := TextureRect.new()
	back_arrow.custom_minimum_size = Vector2(20.0, 20.0)
	back_arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back_arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	back_arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	back_arrow.texture = ICON_ARROW_LEFT
	back_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back_inner.add_child(back_arrow)

	var back_lbl := Label.new()
	back_lbl.text = "返回主页"
	back_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	back_lbl.add_theme_font_override("font", UI_FONT)
	back_lbl.add_theme_font_size_override("font_size", 16)
	back_lbl.add_theme_color_override("font_color", Color(0.067, 0.075, 0.094, 1.0))
	back_inner.add_child(back_lbl)

	# Settings gear button — matched 48×48 square & 24×24 icon with Home
	_settings_btn = Button.new()
	_settings_btn.name = "SettingsBtn"
	_settings_btn.custom_minimum_size = Vector2(48.0, 48.0)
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
	_gear_icon.offset_left = -12.0
	_gear_icon.offset_top = -12.0
	_gear_icon.offset_right = 12.0
	_gear_icon.offset_bottom = 12.0
	_gear_icon.pivot_offset = Vector2(12.0, 12.0)
	_gear_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_gear_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_gear_icon.texture = ICON_SETTINGS
	_gear_icon.modulate = Color(0.078, 0.094, 0.122, 1.0)
	_gear_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_settings_btn.add_child(_gear_icon)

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
	var hero := Control.new()
	hero.name = "HeroInfo"
	hero.set_anchors_preset(Control.PRESET_TOP_LEFT)
	hero.offset_left = 56.0
	hero.offset_top = 0.0
	hero.offset_right = 760.0
	hero.offset_bottom = 480.0
	hero.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hero)

	# Kicker: "01 / 08 · 鹭岛环岛赛事"
	_kicker_label = Label.new()
	_kicker_label.name = "KickerLabel"
	_kicker_label.position = Vector2(0.0, 138.0)
	_kicker_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_kicker_label.add_theme_font_override("font", UI_FONT)
	_kicker_label.add_theme_font_size_override("font_size", 20)
	_kicker_label.add_theme_color_override("font_color", Color(0.84, 0.87, 0.91, 0.92))
	hero.add_child(_kicker_label)

	# Hero Title: "环岛极速赛"
	_hero_title_label = Label.new()
	_hero_title_label.name = "HeroTitleLabel"
	_hero_title_label.position = Vector2(-3.0, 174.0)
	_hero_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hero_title_label.add_theme_font_override("font", TITLE_FONT)
	_hero_title_label.add_theme_font_size_override("font_size", 104)
	_hero_title_label.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 1.0))
	_hero_title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.34))
	_hero_title_label.add_theme_constant_override("shadow_offset_x", 0)
	_hero_title_label.add_theme_constant_override("shadow_offset_y", 3)
	hero.add_child(_hero_title_label)

	# English Subtitle: "ISLAND CIRCUIT · STAGE 01"
	_subtitle_en_label = Label.new()
	_subtitle_en_label.name = "SubtitleEnLabel"
	_subtitle_en_label.position = Vector2(1.0, 290.0)
	_subtitle_en_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_subtitle_en_label.add_theme_font_override("font", UI_FONT)
	_subtitle_en_label.add_theme_font_size_override("font_size", 16)
	_subtitle_en_label.add_theme_color_override("font_color", Color(0.76, 0.79, 0.83, 0.86))
	hero.add_child(_subtitle_en_label)

	# Meta Row: "海滨环岛路 · 全长 4.2 KM · 难度 ★★☆☆☆ · 目标: 前 3 名"
	var meta_row := HBoxContainer.new()
	meta_row.name = "MetaRow"
	meta_row.position = Vector2(1.0, 331.0)
	meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta_row.add_theme_constant_override("separation", 0)
	hero.add_child(meta_row)

	_meta_left_label = Label.new()
	_meta_left_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meta_left_label.add_theme_font_override("font", UI_FONT)
	_meta_left_label.add_theme_font_size_override("font_size", 15)
	_meta_left_label.add_theme_color_override("font_color", Color(0.84, 0.87, 0.91, 0.90))
	meta_row.add_child(_meta_left_label)

	var stars_margin := MarginContainer.new()
	stars_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stars_margin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stars_margin.add_theme_constant_override("margin_top", 1)
	meta_row.add_child(stars_margin)

	_stars_row = HBoxContainer.new()
	_stars_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stars_row.add_theme_constant_override("separation", 2)
	stars_margin.add_child(_stars_row)

	for i in range(5):
		var star := TextureRect.new()
		star.custom_minimum_size = Vector2(14.0, 14.0)
		star.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		star.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		star.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_stars_row.add_child(star)

	_meta_right_label = Label.new()
	_meta_right_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_meta_right_label.add_theme_font_override("font", UI_FONT)
	_meta_right_label.add_theme_font_size_override("font_size", 15)
	_meta_right_label.add_theme_color_override("font_color", Color(0.84, 0.87, 0.91, 0.90))
	meta_row.add_child(_meta_right_label)

	# Primary CTA Button: "进入比赛 →"
	_enter_btn = Button.new()
	_enter_btn.name = "EnterRaceBtn"
	_enter_btn.position = Vector2(0.0, 385.0)
	_enter_btn.size = Vector2(194.0, 59.0)
	_enter_btn.custom_minimum_size = Vector2(194.0, 59.0)
	_enter_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_enter_btn.focus_mode = Control.FOCUS_NONE
	_enter_btn.pressed.connect(_on_enter_race_pressed)
	hero.add_child(_enter_btn)

	var cta_center := CenterContainer.new()
	cta_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	cta_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_enter_btn.add_child(cta_center)

	var cta_inner := HBoxContainer.new()
	cta_inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cta_inner.alignment = BoxContainer.ALIGNMENT_CENTER
	cta_inner.add_theme_constant_override("separation", 10)
	cta_center.add_child(cta_inner)

	_enter_btn_lock = TextureRect.new()
	_enter_btn_lock.custom_minimum_size = Vector2(16.0, 16.0)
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
	_enter_btn_label.add_theme_font_size_override("font_size", 22)
	_enter_btn_label.add_theme_color_override("font_color", Color(0.075, 0.094, 0.118, 1.0))
	cta_inner.add_child(_enter_btn_label)

	_enter_btn_arrow_wrap = Control.new()
	_enter_btn_arrow_wrap.custom_minimum_size = Vector2(24.0, 24.0)
	_enter_btn_arrow_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_enter_btn_arrow_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cta_inner.add_child(_enter_btn_arrow_wrap)

	_enter_btn_arrow = TextureRect.new()
	_enter_btn_arrow.position = Vector2(1.0, 3.0)
	_enter_btn_arrow.size = Vector2(20.0, 20.0)
	_enter_btn_arrow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_enter_btn_arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_enter_btn_arrow.texture = ICON_ARROW_RIGHT
	_enter_btn_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_enter_btn_arrow_wrap.add_child(_enter_btn_arrow)

	_enter_btn.mouse_entered.connect(
		func() -> void:
			if not GameState.is_race_stage_unlocked(_selected_idx):
				return
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_enter_btn_arrow, "position:x", 6.0, 0.16)
	)
	_enter_btn.mouse_exited.connect(
		func() -> void:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(_enter_btn_arrow, "position:x", 1.0, 0.16)
	)


func _build_stage_selector_strip() -> void:
	var bottom_wrap := Control.new()
	bottom_wrap.name = "StageSelectorArea"
	bottom_wrap.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_wrap.offset_left = 56.0
	bottom_wrap.offset_right = -56.0
	bottom_wrap.offset_top = -234.0
	bottom_wrap.offset_bottom = -42.0
	bottom_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bottom_wrap)

	# Section label: "关卡选择"
	var sec_lbl := Label.new()
	sec_lbl.name = "SectionLabel"
	sec_lbl.position = Vector2(0.0, 0.0)
	sec_lbl.text = "关卡选择"
	sec_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sec_lbl.add_theme_font_override("font", UI_BOLD_FONT)
	sec_lbl.add_theme_font_size_override("font_size", 19)
	sec_lbl.add_theme_color_override("font_color", Color(0.97, 0.98, 0.99, 0.96))
	bottom_wrap.add_child(sec_lbl)

	# Strip host (height 156px, starting right under "关卡选择" at y=28)
	var strip := Control.new()
	strip.name = "CardsStrip"
	strip.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	strip.offset_top = -CARD_SELECTED_H
	strip.offset_bottom = 0.0
	strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_wrap.add_child(strip)

	# Dotted connector line layer behind the cards
	_connector_canvas = Control.new()
	_connector_canvas.name = "ConnectorLines"
	_connector_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_connector_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_connector_canvas.draw.connect(_draw_connector_dots)
	strip.add_child(_connector_canvas)

	_cards_row = HBoxContainer.new()
	_cards_row.name = "CardsRow"
	_cards_row.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cards_row.add_theme_constant_override("separation", CARD_GAP)
	_cards_row.resized.connect(func() -> void: _connector_canvas.queue_redraw())
	strip.add_child(_cards_row)

	_card_entries.clear()
	for i in range(_stages.size()):
		var stage := _stages[i]
		var entry := _create_stage_card(i, stage)
		_cards_row.add_child(entry["button"] as Button)
		_card_entries.append(entry)


func _create_stage_card(idx: int, stage: Dictionary) -> Dictionary:
	var btn := Button.new()
	btn.name = "StageCard_%02d" % (idx + 1)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_vertical = Control.SIZE_SHRINK_END
	btn.custom_minimum_size = Vector2(0.0, CARD_UNSELECTED_H)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.focus_mode = Control.FOCUS_NONE
	btn.pressed.connect(
		func() -> void:
			AudioManager.play_ui_click()
			_apply_stage_selection(idx, true)
	)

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
	var loaded_bg := _load_cached_texture(bg_path)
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
	var loaded_thumb := _load_cached_texture(thumb_path)
	if loaded_thumb != null:
		curve_thumb_tex.texture = loaded_thumb
	curve_thumb_tex.visible = curve_thumb_tex.texture != null
	curve_margin.add_child(curve_thumb_tex)

	# Footer labels block
	var footer_margin := MarginContainer.new()
	footer_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(footer_margin)

	var footer_vb := VBoxContainer.new()
	footer_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer_vb.add_theme_constant_override("separation", 1)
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
	title_lbl.add_theme_font_size_override("font_size", 13)
	title_row.add_child(title_lbl)

	var lock_icon := TextureRect.new()
	lock_icon.custom_minimum_size = Vector2(11.0, 11.0)
	lock_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lock_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	lock_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	lock_icon.texture = ICON_LOCK
	lock_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_row.add_child(lock_icon)

	var sub_lbl := Label.new()
	sub_lbl.text = "当前关卡"
	sub_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sub_lbl.add_theme_font_override("font", UI_FONT)
	sub_lbl.add_theme_font_size_override("font_size", 11)
	sub_lbl.add_theme_color_override("font_color", Color(0.45, 0.49, 0.55, 1.0))
	footer_vb.add_child(sub_lbl)

	return {
		"index": idx,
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
		"lock_icon": lock_icon,
		"sub_lbl": sub_lbl,
	}


func _draw_connector_dots() -> void:
	if _card_entries.size() < 2:
		return
	var line_y := CARD_SELECTED_H - CARD_UNSELECTED_H * 0.5
	var dot_col := Color(1.0, 1.0, 1.0, 0.44)
	for i in range(_card_entries.size() - 1):
		var b0 := _card_entries[i]["button"] as Button
		var b1 := _card_entries[i + 1]["button"] as Button
		var gap_start := b0.position.x + b0.size.x
		var gap_end := b1.position.x
		var gap_w := gap_end - gap_start
		if gap_w <= 6.0:
			continue
		var count := 4
		var step := (gap_w - 6.0) / float(count - 1)
		for k in range(count):
			var x := gap_start + 3.0 + float(k) * step
			_connector_canvas.draw_rect(Rect2(x - 1.0, line_y - 1.0, 2.0, 2.0), dot_col, true)


func _load_cached_texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	if _tex_cache.has(path):
		return _tex_cache[path] as Texture2D
	if not ResourceLoader.exists(path):
		return null
	var tex := load(path) as Texture2D
	if tex != null:
		_tex_cache[path] = tex
	return tex


func _apply_stage_selection(idx: int, animate: bool) -> void:
	if _stages.is_empty():
		return
	_selected_idx = clampi(idx, 0, _stages.size() - 1)
	GameState.select_race_stage(_selected_idx)
	var stage := _stages[_selected_idx]
	var unlocked := GameState.is_race_stage_unlocked(_selected_idx)

	# Update hero background slot (with smooth crossfade when switching stages)
	var bg_path := str(stage.get("bg_texture", ""))
	var tex := _load_cached_texture(bg_path)
	if _bg_fade_tween != null and _bg_fade_tween.is_valid():
		_bg_fade_tween.kill()
	if tex != null:
		if animate and _stage_bg_rect.visible and _stage_bg_rect.texture != null and _stage_bg_rect.texture != tex:
			_stage_bg_prev_rect.texture = _stage_bg_rect.texture
			_stage_bg_prev_rect.visible = true
			_stage_bg_rect.texture = tex
			_stage_bg_rect.modulate.a = 0.0
			_stage_bg_rect.visible = true
			_empty_bg_backdrop.visible = false
			_bg_fade_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			_bg_fade_tween.tween_property(_stage_bg_rect, "modulate:a", 1.0, 0.26)
			_bg_fade_tween.finished.connect(
				func() -> void:
					_stage_bg_prev_rect.visible = false
			)
		else:
			_stage_bg_prev_rect.visible = false
			_stage_bg_rect.texture = tex
			_stage_bg_rect.modulate.a = 1.0
			_stage_bg_rect.visible = true
			_empty_bg_backdrop.visible = false
	else:
		_stage_bg_prev_rect.visible = false
		_stage_bg_rect.texture = null
		_stage_bg_rect.visible = false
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
	else:
		_enter_btn.mouse_default_cursor_shape = Control.CURSOR_FORBIDDEN
		_enter_btn.add_theme_stylebox_override("normal", _sb_cta_locked)
		_enter_btn.add_theme_stylebox_override("hover", _sb_cta_locked)
		_enter_btn.add_theme_stylebox_override("pressed", _sb_cta_locked)
		_enter_btn_label.text = "暂未解锁"
		_enter_btn_label.add_theme_color_override("font_color", Color(0.86, 0.89, 0.93, 0.88))
		_enter_btn_arrow_wrap.visible = false
		_enter_btn_lock.visible = true

	# Update all 8 stage cards
	for entry in _card_entries:
		var ci := int(entry["index"])
		var is_sel := ci == _selected_idx
		var is_open := GameState.is_race_stage_unlocked(ci)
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
		var lock_icon := entry["lock_icon"] as TextureRect
		var sub_lbl := entry["sub_lbl"] as Label

		var target_h := CARD_SELECTED_H if is_sel else CARD_UNSELECTED_H
		if animate:
			var tw := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
			tw.tween_property(btn, "custom_minimum_size:y", target_h, 0.18)
		else:
			btn.custom_minimum_size = Vector2(0.0, target_h)

		if is_sel:
			btn.add_theme_stylebox_override("normal", _sb_card_selected)
			btn.add_theme_stylebox_override("hover", _sb_card_selected)
			btn.add_theme_stylebox_override("pressed", _sb_card_selected)
			margin.add_theme_constant_override("margin_left", 7)
			margin.add_theme_constant_override("margin_right", 7)
			margin.add_theme_constant_override("margin_top", 7)
			margin.add_theme_constant_override("margin_bottom", 8)
			vb.add_theme_constant_override("separation", 7)
			preview_panel.add_theme_stylebox_override("panel", _sb_preview_selected)
			var has_bg_thumb := bg_thumb_tex.texture != null
			bg_thumb_tex.visible = has_bg_thumb
			curve_margin.visible = not has_bg_thumb
			curve_thumb_tex.modulate = Color(1.0, 1.0, 1.0, 0.96)
			footer_margin.add_theme_constant_override("margin_left", 3)
			footer_margin.add_theme_constant_override("margin_right", 3)
			footer_margin.add_theme_constant_override("margin_top", 2)
			footer_margin.add_theme_constant_override("margin_bottom", 2)
			title_row.alignment = BoxContainer.ALIGNMENT_BEGIN
			title_lbl.add_theme_font_override("font", UI_BOLD_FONT)
			title_lbl.add_theme_font_size_override("font_size", 13)
			title_lbl.add_theme_color_override("font_color", Color(0.08, 0.10, 0.13, 1.0))
			lock_icon.visible = not is_open
			lock_icon.modulate = Color(0.36, 0.40, 0.46, 0.90)
			sub_lbl.visible = true
			sub_lbl.text = "当前关卡" if is_open else "通关前置解锁"
		else:
			btn.add_theme_stylebox_override("normal", _sb_card_unselected)
			btn.add_theme_stylebox_override("hover", _sb_card_unselected_hover)
			btn.add_theme_stylebox_override("pressed", _sb_card_unselected_hover)
			margin.add_theme_constant_override("margin_left", 8)
			margin.add_theme_constant_override("margin_right", 8)
			margin.add_theme_constant_override("margin_top", 8)
			margin.add_theme_constant_override("margin_bottom", 9)
			vb.add_theme_constant_override("separation", 8)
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
			title_lbl.add_theme_font_size_override("font_size", 13)
			title_lbl.add_theme_color_override("font_color", Color(0.92, 0.94, 0.96, 0.92))
			lock_icon.visible = not is_open
			lock_icon.modulate = Color(0.78, 0.82, 0.86, 0.80)
			sub_lbl.visible = false

	_connector_canvas.call_deferred("queue_redraw")


func _on_enter_race_pressed() -> void:
	if not GameState.is_race_stage_unlocked(_selected_idx):
		AudioManager.play_ui_back()
		return
	AudioManager.play_ui_click()
	GameState.go_race()


func _toggle_settings() -> void:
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
	_settings_overlay.opened.connect(_fade_top_nav.bind(false))
	_settings_overlay.closed.connect(_fade_top_nav.bind(true))
	add_child(_settings_overlay)


func _fade_top_nav(show_nav: bool) -> void:
	if _top_right_nav == null:
		return
	if _nav_fade_tween != null and _nav_fade_tween.is_valid():
		_nav_fade_tween.kill()
	var target_a := 1.0 if show_nav else 0.0
	var dur := 0.20 if show_nav else 0.14
	var delay := 0.16 if show_nav else 0.0
	_nav_fade_tween = create_tween()
	(
		_nav_fade_tween
		. tween_property(_top_right_nav, "modulate:a", target_a, dur)
		. set_delay(delay)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
