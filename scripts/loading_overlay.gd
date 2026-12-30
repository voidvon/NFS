extends CanvasLayer

## Unified CanvasLayer cinematic transition & progressive loading engine.
## Supports three 0px sharp right-angle telemetry modes (WebGL2 & Mobile safe):
## 1. Adopted RaceSelect in-place transition (RaceSelect -> Race)
## 2. Unified freeze-frame telemetry loading (FreeRoam Launch split layout,
##    Return to Home / Garage / Stage Select / generic fallback centered layout)
## 3. Tactical Quick-Wipe (~0.5s zero-reload grid restart & pause teleport)

signal reveal_started
signal fade_finished

const TITLE_FONT: Font = preload("res://resources/lobby_title_font.tres")
const SUB_FONT: Font = preload("res://resources/hud_cjk_font.tres")
const BODY_FONT: Font = preload("res://resources/racing_font.tres")
const NUMERIC_FONT: Font = preload("res://resources/hud_numeric_font.tres")
const BACKDROP_SHADER: Shader = preload("res://shaders/race_select_backdrop.gdshader")
const UiMotionFxScript = preload("res://scripts/ui_motion_fx.gd")
const FALLBACK_BG_PATH: String = "res://assets/ui/race_select/bg_stage_08.jpg"
const FREE_ROAM_INTRO_SETTLE_SEC: float = 0.26
const SCENE_INTRO_SETTLE_SEC: float = 0.24

const COLOR_BG := Color(0.020, 0.030, 0.048, 1.0)
const COLOR_CYAN := Color(0.376, 0.875, 0.839, 1.0)
const COLOR_META_SUB := Color(0.89, 0.93, 0.97, 0.92)

var _is_showing: bool = false
var _target_progress: float = 0.0
var _displayed_progress: float = 0.0
var _fade_tween: Tween = null
var _adopted_host: Control = null

# Unified cinematic telemetry transition layer (reuses shared SegmentedLoadingModule)
# Preserves FreeRoam node names for backwards compatibility.
var _fr_root: Control
var _fr_bg_rect: ColorRect
var _fr_bg_mat: ShaderMaterial
var _fr_center_scrim: ColorRect
var _fr_cinema_scrim: TextureRect
var _fr_brackets: Control
var _fr_top_anchor: Control
var _fr_top_vb: VBoxContainer
var _fr_wings: Control
var _fr_pill_label: Label
var _fr_title_label: Label
var _fr_meta_row: HBoxContainer
var _fr_bottom_anchor: Control
var _fr_bar_center: CenterContainer
var _fr_loading_module: UiMotionFxScript.SegmentedLoadingModule
var _fr_tip_anchor: Control
var _fr_tip_card: PanelContainer
var _fr_tip_label: Label
var _fr_ready_seam: ColorRect
var _fr_captured_tex: Texture2D = null
var _fr_active: bool = false
var _fr_layout_mode: String = "split"  # "split" (Free Roam car showcase) | "center" (Return / Generic)
var _fr_intro_settled: bool = false
var _fr_intro_settle_sec: float = FREE_ROAM_INTRO_SETTLE_SEC
var _fr_revealing: bool = false
var _fr_ready_status: String = "加载完成"
var _fr_elapsed: float = 0.0
var _fr_loading_focus: float = 0.0
var _fr_intro_tween: Tween = null
var _fr_settle_tween: Tween = null

# Tactical quick-wipe layer for zero-reload instant grid restart & pause teleport
var _wipe_root: Control
var _wipe_veil: ColorRect
var _wipe_brackets: Control
var _wipe_center_anchor: Control
var _wipe_wings: Control
var _wipe_pill_label: Label
var _wipe_title_label: Label
var _wipe_sub_label: Label
var _wipe_seam: ColorRect
var _wipe_active: bool = false
var _wipe_elapsed: float = 0.0
var _wipe_tween: Tween = null


func _ready() -> void:
	layer = 100
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_cinema_ui()
	_build_quick_wipe_ui()
	_fr_root.visible = false
	_fr_root.modulate.a = 0.0
	_wipe_root.visible = false
	_wipe_root.modulate.a = 0.0


func _process(delta: float) -> void:
	if _adopted_host != null and is_instance_valid(_adopted_host):
		return
	if _wipe_active:
		_wipe_elapsed += minf(delta, 0.033)
		if _wipe_wings != null and _wipe_root.visible:
			_wipe_wings.queue_redraw()
		if _wipe_brackets != null and _wipe_root.visible:
			_wipe_brackets.queue_redraw()
		return
	if _fr_active:
		_fr_elapsed += minf(delta, 0.033)
		if _fr_loading_module != null:
			_fr_loading_module.tick(delta, _fr_elapsed)
		if _fr_wings != null and _fr_top_anchor != null and _fr_top_anchor.modulate.a > 0.01:
			_fr_wings.queue_redraw()
		if _fr_bg_mat != null and _fr_bg_rect != null and _fr_bg_rect.visible:
			var vp_sz := _get_viewport_size()
			_fr_bg_mat.set_shader_parameter("loading_focus", _fr_loading_focus)
			_fr_bg_mat.set_shader_parameter("viewport_size", vp_sz)


func _get_viewport_size() -> Vector2:
	if _fr_root != null and _fr_root.size.x >= 64.0 and _fr_root.size.y >= 64.0:
		return _fr_root.size
	var vp := get_viewport()
	if vp != null:
		return vp.get_visible_rect().size
	return Vector2(1360.0, 760.0)


func _clear_adopted_host() -> void:
	if _adopted_host != null and is_instance_valid(_adopted_host):
		_adopted_host.queue_free()
	_adopted_host = null


func _reset_quick_wipe_layer() -> void:
	if _wipe_tween != null and _wipe_tween.is_valid():
		_wipe_tween.kill()
		_wipe_tween = null
	_wipe_active = false
	_wipe_elapsed = 0.0
	if _wipe_root != null:
		_wipe_root.visible = false
		_wipe_root.modulate.a = 0.0
		_wipe_root.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _reset_cinema_layer() -> void:
	if _fr_intro_tween != null and _fr_intro_tween.is_valid():
		_fr_intro_tween.kill()
		_fr_intro_tween = null
	if _fr_settle_tween != null and _fr_settle_tween.is_valid():
		_fr_settle_tween.kill()
		_fr_settle_tween = null
	_fr_active = false
	_fr_intro_settled = false
	_fr_revealing = false
	_fr_loading_focus = 0.0
	_fr_captured_tex = null
	if _fr_bg_mat != null:
		_fr_bg_mat.set_shader_parameter("has_curr", 0.0)
		_fr_bg_mat.set_shader_parameter("curr_tex", null)
	if _fr_bg_rect != null:
		_fr_bg_rect.visible = false
		_fr_bg_rect.modulate.a = 1.0
	if _fr_center_scrim != null:
		_fr_center_scrim.visible = false
		_fr_center_scrim.modulate.a = 0.0
	if _fr_root != null:
		_fr_root.visible = false
		_fr_root.modulate.a = 0.0
		_fr_root.mouse_filter = Control.MOUSE_FILTER_IGNORE


func begin_free_roam_launch(
	car_display_name: String,
	time_text: String,
	tip: String = "提示：按 M 打开全岛地图并分段传送 · 按 N 切换时段 · 按 C 切换视角",
	initial_progress: float = 0.04,
	status: String = "正在异步加载场景资源…"
) -> void:
	begin_scene_transition(
		{
			"layout": "split",
			"tag": "FREE ROAM · 自由探索",
			"title": "厦门岛自由模式",
			"meta": ["演武大桥起点", "环岛干道 & 8 条山海路线", car_display_name, time_text],
			"meta_highlight_idx": 2,
			"milestones": ["01 场景准备", "02 环岛赛道", "03 厦门岛地标", "04 座驾音效"],
			"milestone_thresholds": PackedFloat32Array([0.0, 0.42, 0.62, 0.85]),
			"tip": tip,
			"initial_progress": initial_progress,
			"status": status,
			"ready_status": "演武大桥就绪 · 即将自由出发",
			"intro_settle_sec": FREE_ROAM_INTRO_SETTLE_SEC,
		}
	)


func begin_scene_transition(config: Dictionary) -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	_clear_adopted_host()
	_reset_quick_wipe_layer()
	_reset_cinema_layer()

	_is_showing = true
	_fr_active = true
	_fr_layout_mode = str(config.get("layout", "center"))
	_fr_intro_settled = false
	_fr_intro_settle_sec = float(config.get("intro_settle_sec", SCENE_INTRO_SETTLE_SEC))
	_fr_revealing = false
	_fr_elapsed = 0.0
	_fr_loading_focus = 0.0
	_fr_ready_status = str(config.get("ready_status", "加载完成 · 正在进入画面"))

	var initial_progress := clampf(float(config.get("initial_progress", 0.0)), 0.0, 1.0)
	var status := str(config.get("status", "准备切换场景…"))
	var tip := str(config.get("tip", ""))
	_target_progress = initial_progress
	_displayed_progress = initial_progress

	if _fr_pill_label != null:
		_fr_pill_label.text = str(config.get("tag", "LOADING · 场景切换"))
	if _fr_title_label != null:
		_fr_title_label.text = str(config.get("title", "正在加载…"))

	var raw_meta: Variant = config.get("meta", [])
	var meta_items: Array[String] = []
	if raw_meta is Array:
		for item in raw_meta as Array:
			var s := str(item).strip_edges()
			if not s.is_empty():
				meta_items.append(s)
	_set_meta_items(meta_items, int(config.get("meta_highlight_idx", -1)))

	if _fr_tip_label != null:
		_fr_tip_label.text = tip
	if _fr_tip_anchor != null:
		_fr_tip_anchor.visible = not tip.is_empty()
		_fr_tip_anchor.position = Vector2(0.0, 16.0)
		_fr_tip_anchor.modulate.a = 0.0

	if _fr_loading_module != null:
		var raw_ms: Variant = config.get("milestones", [])
		var ms_labels: Array[String] = []
		if raw_ms is Array:
			for m in raw_ms as Array:
				ms_labels.append(str(m))
		var ms_thresh: PackedFloat32Array = config.get(
			"milestone_thresholds", PackedFloat32Array()
		)
		_fr_loading_module.set_milestones(ms_labels, ms_thresh)
		_fr_loading_module.reset(initial_progress, status)

	_apply_cinema_layout()

	_fr_bg_rect.visible = false
	_fr_bg_rect.modulate.a = 1.0
	_fr_center_scrim.visible = _fr_layout_mode == "center"
	_fr_center_scrim.modulate.a = 0.0
	_fr_cinema_scrim.modulate.a = 0.0
	_fr_brackets.modulate.a = 0.0
	_fr_top_anchor.position = Vector2(0.0, -18.0)
	_fr_top_anchor.modulate.a = 0.0
	_fr_bottom_anchor.position = Vector2(0.0, 24.0)
	_fr_bottom_anchor.modulate.a = 0.0
	_fr_ready_seam.visible = false

	_fr_root.modulate.a = 1.0
	_fr_root.visible = true
	# Block stray clicks while transition camera/capture runs
	_fr_root.mouse_filter = Control.MOUSE_FILTER_STOP

	if config.has("backdrop") and config["backdrop"] is Texture2D:
		commit_scene_backdrop(
			config["backdrop"] as Texture2D, bool(config.get("instant_backdrop", true))
		)


func commit_free_roam_backdrop(captured_tex: Texture2D = null) -> void:
	commit_scene_backdrop(captured_tex, captured_tex != null)


func commit_scene_backdrop(captured_tex: Texture2D = null, instant_backdrop: bool = true) -> void:
	if not _fr_active:
		return
	var tex := captured_tex
	var use_freeze_handoff := 1.0
	if tex == null:
		use_freeze_handoff = 1.0
		if ResourceLoader.exists(FALLBACK_BG_PATH):
			tex = load(FALLBACK_BG_PATH) as Texture2D

	_fr_captured_tex = tex
	_fr_elapsed = 0.0
	_fr_loading_focus = 0.0
	var vp_sz := _get_viewport_size()

	if _fr_bg_mat != null:
		_fr_bg_mat.set_shader_parameter("viewport_size", vp_sz)
		_fr_bg_mat.set_shader_parameter("time_sec", 0.0)
		_fr_bg_mat.set_shader_parameter("stage_age", 10.0)
		_fr_bg_mat.set_shader_parameter("blend", 1.0)
		_fr_bg_mat.set_shader_parameter("has_prev", 0.0)
		_fr_bg_mat.set_shader_parameter("switch_flash", 0.0)
		_fr_bg_mat.set_shader_parameter("loading_focus", 0.0)
		_fr_bg_mat.set_shader_parameter(
			"loading_progress",
			_fr_loading_module.get_displayed_progress() if _fr_loading_module != null else 0.0
		)
		_fr_bg_mat.set_shader_parameter("freeze_handoff", use_freeze_handoff)
		if tex != null:
			_fr_bg_mat.set_shader_parameter("curr_tex", tex)
			_fr_bg_mat.set_shader_parameter("curr_tex_size", Vector2(tex.get_size()))
			_fr_bg_mat.set_shader_parameter("has_curr", 1.0)
		else:
			_fr_bg_mat.set_shader_parameter("has_curr", 0.0)

	_fr_bg_rect.visible = true
	_fr_bg_rect.modulate.a = 1.0 if instant_backdrop else 0.0

	if _fr_intro_tween != null and _fr_intro_tween.is_valid():
		_fr_intro_tween.kill()
	_fr_intro_tween = create_tween().set_parallel(true)
	_fr_intro_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)

	if not instant_backdrop:
		(
			_fr_intro_tween
			. tween_property(_fr_bg_rect, "modulate:a", 1.0, 0.22)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)

	# Gentle static contrast settle (zero background zoom/pan during heavy world/scene load)
	(
		_fr_intro_tween
		. tween_method(func(v: float) -> void: _fr_loading_focus = v, 0.0, 1.0, 0.36)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	if _fr_layout_mode == "center":
		_fr_center_scrim.visible = true
		(
			_fr_intro_tween
			. tween_property(_fr_center_scrim, "modulate:a", 1.0, 0.30)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)
	(
		_fr_intro_tween
		. tween_property(_fr_cinema_scrim, "modulate:a", 1.0, 0.34)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fr_intro_tween
		. tween_property(_fr_brackets, "modulate:a", 1.0, 0.28)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fr_intro_tween
		. tween_property(_fr_top_anchor, "position:y", 0.0, 0.34)
		. set_trans(Tween.TRANS_EXPO)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fr_intro_tween
		. tween_property(_fr_top_anchor, "modulate:a", 1.0, 0.24)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fr_intro_tween
		. tween_property(_fr_bottom_anchor, "position:y", 0.0, 0.34)
		. set_delay(0.03)
		. set_trans(Tween.TRANS_EXPO)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fr_intro_tween
		. tween_property(_fr_bottom_anchor, "modulate:a", 1.0, 0.24)
		. set_delay(0.03)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	if _fr_tip_anchor != null and _fr_tip_anchor.visible:
		(
			_fr_intro_tween
			. tween_property(_fr_tip_anchor, "position:y", 0.0, 0.30)
			. set_delay(0.08)
			. set_trans(Tween.TRANS_EXPO)
			. set_ease(Tween.EASE_OUT)
		)
		(
			_fr_intro_tween
			. tween_property(_fr_tip_anchor, "modulate:a", 1.0, 0.22)
			. set_delay(0.08)
			. set_trans(Tween.TRANS_CUBIC)
			. set_ease(Tween.EASE_OUT)
		)

	if _fr_settle_tween != null and _fr_settle_tween.is_valid():
		_fr_settle_tween.kill()
	_fr_settle_tween = create_tween()
	_fr_settle_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	_fr_settle_tween.tween_interval(maxf(_fr_intro_settle_sec, 0.04))
	_fr_settle_tween.tween_callback(func() -> void: _fr_intro_settled = true)


func is_free_roam_active() -> bool:
	return _fr_active


func is_free_roam_intro_settled() -> bool:
	return _fr_intro_settled


func is_scene_intro_settled() -> bool:
	return _fr_intro_settled


func is_quick_wiping() -> bool:
	return _wipe_active


func play_quick_wipe(
	tag_text: String,
	title_text: String,
	subtitle_text: String,
	on_midpoint: Callable,
	fade_in_sec: float = 0.16,
	hold_sec: float = 0.10,
	fade_out_sec: float = 0.28
) -> void:
	if _wipe_active or _is_showing:
		return
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	_clear_adopted_host()
	_reset_cinema_layer()
	_reset_quick_wipe_layer()

	_wipe_active = true
	_wipe_elapsed = 0.0
	_wipe_pill_label.text = tag_text
	_wipe_title_label.text = title_text
	_wipe_sub_label.text = subtitle_text
	_wipe_sub_label.visible = not subtitle_text.is_empty()

	var vp_sz := _get_viewport_size()
	_wipe_seam.pivot_offset = Vector2(vp_sz.x * 0.5, 1.0)
	_wipe_seam.scale = Vector2(0.0, 1.0)
	_wipe_seam.modulate.a = 0.94

	_wipe_veil.modulate.a = 0.0
	_wipe_brackets.modulate.a = 0.0
	_wipe_center_anchor.position = Vector2(0.0, 14.0)
	_wipe_center_anchor.modulate.a = 0.0
	_wipe_root.modulate.a = 1.0
	_wipe_root.visible = true
	_wipe_root.mouse_filter = Control.MOUSE_FILTER_STOP

	# Phase 1: Crisp obsidian veil + cyan horizontal scanline sweep in
	_wipe_tween = create_tween().set_parallel(true)
	_wipe_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	(
		_wipe_tween
		. tween_property(_wipe_veil, "modulate:a", 1.0, fade_in_sec)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_wipe_tween
		. tween_property(_wipe_brackets, "modulate:a", 1.0, fade_in_sec)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_wipe_tween
		. tween_property(_wipe_center_anchor, "position:y", 0.0, fade_in_sec + 0.04)
		. set_trans(Tween.TRANS_EXPO)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_wipe_tween
		. tween_property(_wipe_center_anchor, "modulate:a", 1.0, fade_in_sec)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_wipe_tween
		. tween_property(_wipe_seam, "scale:x", 1.0, fade_in_sec + 0.04)
		. set_trans(Tween.TRANS_EXPO)
		. set_ease(Tween.EASE_OUT)
	)
	await _wipe_tween.finished
	if not _wipe_active or not is_inside_tree():
		return

	# Midpoint: Run instant grid reset / teleport while viewport is 100% covered
	if on_midpoint.is_valid():
		on_midpoint.call()

	# Wait 2 rendered frames so physics interpolation & camera snap settle cleanly underneath
	await get_tree().process_frame
	if not _wipe_active or not is_inside_tree():
		return
	await get_tree().process_frame
	if not _wipe_active or not is_inside_tree():
		return

	# Phase 2: Brief poised hold -> smooth fade-out onto reset grid
	_wipe_tween = create_tween()
	_wipe_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	if hold_sec > 0.0:
		_wipe_tween.tween_interval(hold_sec)
	_wipe_tween.tween_callback(func() -> void: reveal_started.emit())
	(
		_wipe_tween
		. tween_property(_wipe_seam, "modulate:a", 0.0, 0.14)
		. set_trans(Tween.TRANS_QUAD)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_wipe_tween
		. parallel()
		. tween_property(_wipe_root, "modulate:a", 0.0, fade_out_sec)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_wipe_tween
		. parallel()
		. tween_property(_wipe_center_anchor, "position:y", -10.0, fade_out_sec)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	await _wipe_tween.finished
	_reset_quick_wipe_layer()
	fade_finished.emit()


func adopt_race_select(
	host: Control,
	tip: String = "提示：行驶充氮，漂移和腾空落地可额外补氮 · 按 Shift 释放氮气 · 按 C 切换视角",
	initial_progress: float = 0.04,
	status: String = "正在异步加载场景资源…"
) -> bool:
	if host == null or not is_instance_valid(host) or not host.has_method("enter_in_place_loading"):
		return false
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	_reset_quick_wipe_layer()
	_reset_cinema_layer()
	if _adopted_host != null and _adopted_host != host:
		_clear_adopted_host()

	_is_showing = true
	_target_progress = clampf(initial_progress, 0.0, 1.0)
	_displayed_progress = _target_progress

	if host.get_parent() == null:
		add_child(host)
	elif host.get_parent() != self:
		host.reparent(self, false)
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_adopted_host = host
	host.call("enter_in_place_loading", tip, initial_progress, status)
	return true


func show_loading(
	title: String,
	status: String = "准备加载资源…",
	initial_progress: float = 0.0,
	tip: String = "提示：行驶充氮，漂移和腾空落地可额外补氮 · 按 C 切换视角 · 按 H/R 复位赛道"
) -> void:
	begin_scene_transition(
		{
			"layout": "center",
			"tag": "LOADING · 资源加载中",
			"title": title,
			"meta": ["鹭岛飞车", "3D 街道竞速"],
			"meta_highlight_idx": 0,
			"milestones": [],
			"tip": tip,
			"initial_progress": initial_progress,
			"status": status,
			"ready_status": "加载完成",
			"intro_settle_sec": 0.16,
		}
	)
	commit_scene_backdrop(null, true)


func set_progress(progress: float, status: String = "") -> void:
	_target_progress = clampf(progress, 0.0, 1.0)
	if _adopted_host != null and is_instance_valid(_adopted_host):
		_adopted_host.call("set_loading_progress", progress, status)
		return
	if _fr_active and _fr_loading_module != null:
		_fr_loading_module.set_progress(progress, status)


func set_progress_immediate(progress: float, status: String = "") -> void:
	_target_progress = clampf(progress, 0.0, 1.0)
	_displayed_progress = _target_progress
	if _adopted_host != null and is_instance_valid(_adopted_host):
		_adopted_host.call("set_loading_progress_immediate", progress, status)
		return
	if _fr_active and _fr_loading_module != null:
		_fr_loading_module.set_progress_immediate(progress, status)


func finish_and_hide(hold_sec: float = 0.10) -> void:
	if not _is_showing:
		return
	if _adopted_host != null and is_instance_valid(_adopted_host):
		reveal_started.emit()
		_adopted_host.call("finish_loading_and_reveal", hold_sec, Callable(self, "_finalize_hide"))
		return
	if _fr_active:
		_finish_cinema_and_reveal(hold_sec)
		return
	_finalize_hide()


func hide_immediately() -> void:
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
		_fade_tween = null
	_finalize_hide()


func is_showing() -> bool:
	return _is_showing or _wipe_active


func has_adopted_host() -> bool:
	return _adopted_host != null and is_instance_valid(_adopted_host)


func get_progress() -> float:
	if _adopted_host != null and is_instance_valid(_adopted_host) and _adopted_host.has_method("get_loading_progress"):
		return float(_adopted_host.call("get_loading_progress"))
	if _fr_active and _fr_loading_module != null:
		return _fr_loading_module.get_target_progress()
	return _target_progress


func get_status_text() -> String:
	if _adopted_host != null and is_instance_valid(_adopted_host) and _adopted_host.has_method("get_loading_status_text"):
		return str(_adopted_host.call("get_loading_status_text"))
	if _fr_active and _fr_loading_module != null:
		return _fr_loading_module.get_status_text()
	return ""


func _finalize_hide() -> void:
	_clear_adopted_host()
	_reset_cinema_layer()
	_reset_quick_wipe_layer()
	_is_showing = false
	_fade_tween = null
	fade_finished.emit()


func _finish_cinema_and_reveal(hold_sec: float = 0.10) -> void:
	if _fr_revealing:
		return
	_fr_revealing = true
	if _fr_loading_module != null:
		_fr_loading_module.set_progress_immediate(1.0, _fr_ready_status)
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()

	var vp_sz := _get_viewport_size()
	_fr_ready_seam.pivot_offset = Vector2(vp_sz.x * 0.5, 1.0)
	_fr_ready_seam.scale = Vector2(0.0, 1.0)
	_fr_ready_seam.modulate.a = 0.96
	_fr_ready_seam.visible = true

	_fade_tween = create_tween()
	_fade_tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	if hold_sec > 0.0:
		_fade_tween.tween_interval(hold_sec)

	# Phase 1: Brief crisp 2px cyan ignition seam pulse at 100% READY
	(
		_fade_tween
		. tween_property(_fr_ready_seam, "scale:x", 1.0, 0.14)
		. set_trans(Tween.TRANS_EXPO)
		. set_ease(Tween.EASE_OUT)
	)
	_fade_tween.tween_callback(func() -> void: reveal_started.emit())

	# Phase 2: Smooth fade-out with gentle -12px upward lift
	(
		_fade_tween
		. tween_property(_fr_ready_seam, "modulate:a", 0.0, 0.14)
		. set_trans(Tween.TRANS_QUAD)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fade_tween
		. parallel()
		. tween_property(_fr_root, "modulate:a", 0.0, 0.30)
		. set_delay(0.02)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fade_tween
		. parallel()
		. tween_property(_fr_top_anchor, "position:y", -12.0, 0.30)
		. set_delay(0.02)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	(
		_fade_tween
		. parallel()
		. tween_property(_fr_bottom_anchor, "position:y", -12.0, 0.30)
		. set_delay(0.02)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)
	_fade_tween.tween_callback(_finalize_hide)


func _make_flat(
	bg: Color, b_left: int = 0, b_other: int = 0, b_col: Color = Color.TRANSPARENT
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	if b_left > 0 or b_other > 0:
		sb.border_width_left = b_left
		sb.border_width_top = b_other
		sb.border_width_right = b_other
		sb.border_width_bottom = b_other
		sb.border_color = b_col
	return sb


func _make_label(txt: String, font_res: Font, sz: int, col: Color) -> Label:
	var lbl := Label.new()
	lbl.text = txt
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_override("font", font_res)
	lbl.add_theme_font_size_override("font_size", sz)
	lbl.add_theme_color_override("font_color", col)
	return lbl


func _make_meta_dot() -> Control:
	var wrap := CenterContainer.new()
	wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dot := ColorRect.new()
	dot.custom_minimum_size = Vector2(6.0, 6.0)
	dot.color = COLOR_CYAN
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	wrap.add_child(dot)
	return wrap


func _set_meta_items(items: Array[String], highlight_idx: int = -1) -> void:
	if _fr_meta_row == null:
		return
	for ch in _fr_meta_row.get_children():
		ch.queue_free()
	_fr_meta_row.visible = not items.is_empty()
	for i in range(items.size()):
		if i > 0:
			_fr_meta_row.add_child(_make_meta_dot())
		var col := Color.WHITE if i == highlight_idx else COLOR_META_SUB
		var lbl := _make_label(items[i], BODY_FONT, 23, col)
		lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.72))
		lbl.add_theme_constant_override("shadow_offset_y", 1)
		_fr_meta_row.add_child(lbl)


func _apply_cinema_layout() -> void:
	var vp_sz := _get_viewport_size()
	var bar_w := minf(
		UiMotionFxScript.SegmentedLoadingModule.DEFAULT_WIDTH, maxf(vp_sz.x - 96.0, 280.0)
	)
	if _fr_loading_module != null:
		_fr_loading_module.set_bar_width(bar_w)

	if _fr_top_vb == null or _fr_bar_center == null:
		return

	if _fr_layout_mode == "center":
		var mid_y := vp_sz.y * 0.5
		_fr_top_vb.set_anchors_preset(Control.PRESET_TOP_WIDE)
		_fr_top_vb.offset_top = clampf(mid_y - 196.0, 42.0, mid_y - 150.0)
		_fr_top_vb.offset_bottom = _fr_top_vb.offset_top + 178.0
		_fr_bar_center.set_anchors_preset(Control.PRESET_TOP_WIDE)
		_fr_bar_center.offset_top = _fr_top_vb.offset_bottom + 18.0
		_fr_bar_center.offset_bottom = _fr_bar_center.offset_top + 148.0
	else:
		# Split layout (Free Roam Launch): Top minimal header + clear middle + bottom bar
		_fr_top_vb.set_anchors_preset(Control.PRESET_TOP_WIDE)
		_fr_top_vb.offset_top = 28.0
		_fr_top_vb.offset_bottom = 202.0
		_fr_bar_center.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		_fr_bar_center.offset_top = -232.0
		_fr_bar_center.offset_bottom = -88.0


func _build_cinema_ui() -> void:
	_fr_root = Control.new()
	_fr_root.name = "FreeRoamTransitionRoot"
	_fr_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_root.resized.connect(_apply_cinema_layout)
	add_child(_fr_root)

	# 1. Seamless freeze-frame backdrop shader (0px zoom/pan when freeze_handoff = 1.0)
	_fr_bg_rect = ColorRect.new()
	_fr_bg_rect.name = "FreeRoamBackdropRect"
	_fr_bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_bg_rect.color = Color.WHITE
	_fr_bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_bg_rect.visible = false
	_fr_bg_mat = ShaderMaterial.new()
	_fr_bg_mat.shader = BACKDROP_SHADER
	_fr_bg_mat.set_shader_parameter("freeze_handoff", 1.0)
	_fr_bg_mat.set_shader_parameter("has_curr", 0.0)
	_fr_bg_mat.set_shader_parameter("has_prev", 0.0)
	_fr_bg_mat.set_shader_parameter("blend", 1.0)
	_fr_bg_rect.material = _fr_bg_mat
	_fr_root.add_child(_fr_bg_rect)

	# 1b. Uniform obsidian veil used only in "center" layout so centered text stays crisp over bright frames
	_fr_center_scrim = ColorRect.new()
	_fr_center_scrim.name = "CenterFocusScrim"
	_fr_center_scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_center_scrim.color = Color(0.016, 0.028, 0.048, 0.64)
	_fr_center_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_center_scrim.visible = false
	_fr_center_scrim.modulate.a = 0.0
	_fr_root.add_child(_fr_center_scrim)

	# 2. Top & bottom cinema scrim (leaves middle 55% clear in split mode)
	var scrim_grad := Gradient.new()
	scrim_grad.offsets = PackedFloat32Array([0.0, 0.22, 0.38, 0.64, 0.82, 1.0])
	scrim_grad.colors = PackedColorArray(
		[
			Color(0.016, 0.031, 0.055, 0.88),
			Color(0.016, 0.031, 0.055, 0.44),
			Color(0.016, 0.031, 0.055, 0.03),
			Color(0.016, 0.031, 0.055, 0.03),
			Color(0.016, 0.031, 0.055, 0.64),
			Color(0.016, 0.031, 0.055, 0.94),
		]
	)
	var scrim_tex := GradientTexture2D.new()
	scrim_tex.gradient = scrim_grad
	scrim_tex.fill = GradientTexture2D.FILL_LINEAR
	scrim_tex.fill_from = Vector2(0.5, 0.0)
	scrim_tex.fill_to = Vector2(0.5, 1.0)
	scrim_tex.width = 16
	scrim_tex.height = 128

	_fr_cinema_scrim = TextureRect.new()
	_fr_cinema_scrim.name = "FreeRoamCinemaScrim"
	_fr_cinema_scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_cinema_scrim.texture = scrim_tex
	_fr_cinema_scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_fr_cinema_scrim.stretch_mode = TextureRect.STRETCH_SCALE
	_fr_cinema_scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_cinema_scrim.modulate.a = 0.0
	_fr_root.add_child(_fr_cinema_scrim)

	# 3. Sharp 0px viewport corner L-brackets matching Home & BootLoading
	_fr_brackets = Control.new()
	_fr_brackets.name = "FreeRoamTelemetryBrackets"
	_fr_brackets.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_brackets.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_brackets.modulate.a = 0.0
	_fr_brackets.draw.connect(
		func() -> void:
			UiMotionFxScript.draw_telemetry_frame(
				_fr_brackets, _fr_elapsed, COLOR_CYAN, 0.90, false, Vector2.ZERO, 20.0, 16.0
			)
	)
	_fr_root.add_child(_fr_brackets)

	# 4. Header anchor (top in split layout, centered in center layout)
	_fr_top_anchor = Control.new()
	_fr_top_anchor.name = "FreeRoamTopHeaderAnchor"
	_fr_top_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_top_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_top_anchor.modulate.a = 0.0
	_fr_root.add_child(_fr_top_anchor)

	_fr_top_vb = VBoxContainer.new()
	_fr_top_vb.name = "FreeRoamTopHeader"
	_fr_top_vb.set_anchors_preset(Control.PRESET_TOP_WIDE)
	_fr_top_vb.offset_top = 34.0
	_fr_top_vb.offset_bottom = 176.0
	_fr_top_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_top_vb.add_theme_constant_override("separation", 7)
	_fr_top_anchor.add_child(_fr_top_vb)

	var wings_center := CenterContainer.new()
	wings_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_top_vb.add_child(wings_center)

	_fr_wings = Control.new()
	_fr_wings.name = "FreeRoamSymWings"
	_fr_wings.custom_minimum_size = Vector2(220.0, 12.0)
	_fr_wings.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_wings.draw.connect(
		func() -> void:
			UiMotionFxScript.draw_symmetrical_wings(_fr_wings, _fr_elapsed, 1.0, false)
	)
	wings_center.add_child(_fr_wings)

	var pill_center := CenterContainer.new()
	pill_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_top_vb.add_child(pill_center)

	var pill_panel := PanelContainer.new()
	pill_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pill_sb := StyleBoxFlat.new()
	pill_sb.bg_color = Color(0.043, 0.071, 0.110, 0.84)
	pill_sb.border_width_left = 3
	pill_sb.border_width_right = 1
	pill_sb.border_color = COLOR_CYAN
	pill_sb.content_margin_left = 12.0
	pill_sb.content_margin_right = 12.0
	pill_sb.content_margin_top = 5.0
	pill_sb.content_margin_bottom = 5.0
	pill_panel.add_theme_stylebox_override("panel", pill_sb)
	pill_center.add_child(pill_panel)

	_fr_pill_label = _make_label("FREE ROAM · 自由探索", SUB_FONT, 20, COLOR_CYAN)
	pill_panel.add_child(_fr_pill_label)

	_fr_title_label = _make_label("厦门岛自由模式", TITLE_FONT, 56, Color.WHITE)
	_fr_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_fr_title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.65))
	_fr_title_label.add_theme_constant_override("shadow_offset_y", 3)
	_fr_top_vb.add_child(_fr_title_label)

	var meta_center := CenterContainer.new()
	meta_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_top_vb.add_child(meta_center)

	_fr_meta_row = HBoxContainer.new()
	_fr_meta_row.name = "FreeRoamMetaRow"
	_fr_meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_meta_row.add_theme_constant_override("separation", 10)
	meta_center.add_child(_fr_meta_row)

	# 5. Shared 580px 36-segment RPM loading module (identical component to Race Select)
	_fr_bottom_anchor = Control.new()
	_fr_bottom_anchor.name = "FreeRoamBottomBarAnchor"
	_fr_bottom_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_bottom_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_bottom_anchor.modulate.a = 0.0
	_fr_root.add_child(_fr_bottom_anchor)

	_fr_bar_center = CenterContainer.new()
	_fr_bar_center.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_fr_bar_center.offset_top = -196.0
	_fr_bar_center.offset_bottom = -80.0
	_fr_bar_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_bottom_anchor.add_child(_fr_bar_center)

	_fr_loading_module = UiMotionFxScript.SegmentedLoadingModule.new()
	_fr_loading_module.name = "FreeRoamLoadingModule"
	_fr_loading_module.setup(
		UiMotionFxScript.SegmentedLoadingModule.DEFAULT_WIDTH, BODY_FONT, NUMERIC_FONT
	)
	_fr_bar_center.add_child(_fr_loading_module)

	# 6. Bottom whisper-light 0px tip strip
	_fr_tip_anchor = Control.new()
	_fr_tip_anchor.name = "FreeRoamTipAnchor"
	_fr_tip_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fr_tip_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_tip_anchor.modulate.a = 0.0
	_fr_root.add_child(_fr_tip_anchor)

	var tip_center := CenterContainer.new()
	tip_center.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	tip_center.offset_top = -80.0
	tip_center.offset_bottom = -24.0
	tip_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_tip_anchor.add_child(tip_center)

	_fr_tip_card = PanelContainer.new()
	_fr_tip_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tip_sb := _make_flat(Color(0.043, 0.063, 0.094, 0.78), 3, 0, COLOR_CYAN)
	tip_sb.content_margin_left = 18.0
	tip_sb.content_margin_right = 18.0
	tip_sb.content_margin_top = 10.0
	tip_sb.content_margin_bottom = 10.0
	_fr_tip_card.add_theme_stylebox_override("panel", tip_sb)
	tip_center.add_child(_fr_tip_card)

	_fr_tip_label = _make_label("", BODY_FONT, 23, Color(0.84, 0.89, 0.94, 0.90))
	_fr_tip_card.add_child(_fr_tip_label)

	# 7. 100% READY crisp 2px horizontal cyan ignition seam
	_fr_ready_seam = ColorRect.new()
	_fr_ready_seam.name = "FreeRoamReadySeam"
	_fr_ready_seam.anchor_left = 0.0
	_fr_ready_seam.anchor_right = 1.0
	_fr_ready_seam.anchor_top = 0.5
	_fr_ready_seam.anchor_bottom = 0.5
	_fr_ready_seam.offset_top = -1.0
	_fr_ready_seam.offset_bottom = 1.0
	_fr_ready_seam.color = Color(0.86, 1.0, 0.99, 0.96)
	_fr_ready_seam.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fr_ready_seam.visible = false
	_fr_root.add_child(_fr_ready_seam)


func _build_quick_wipe_ui() -> void:
	_wipe_root = Control.new()
	_wipe_root.name = "QuickWipeRoot"
	_wipe_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wipe_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_wipe_root)

	_wipe_veil = ColorRect.new()
	_wipe_veil.name = "QuickWipeVeil"
	_wipe_veil.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wipe_veil.color = Color(0.016, 0.026, 0.044, 0.96)
	_wipe_veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe_root.add_child(_wipe_veil)

	_wipe_brackets = Control.new()
	_wipe_brackets.name = "QuickWipeBrackets"
	_wipe_brackets.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wipe_brackets.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe_brackets.draw.connect(
		func() -> void:
			UiMotionFxScript.draw_telemetry_frame(
				_wipe_brackets, _wipe_elapsed, COLOR_CYAN, 0.85, false, Vector2.ZERO, 20.0, 16.0
			)
	)
	_wipe_root.add_child(_wipe_brackets)

	_wipe_seam = ColorRect.new()
	_wipe_seam.name = "QuickWipeSeam"
	_wipe_seam.anchor_left = 0.0
	_wipe_seam.anchor_right = 1.0
	_wipe_seam.anchor_top = 0.5
	_wipe_seam.anchor_bottom = 0.5
	_wipe_seam.offset_top = 66.0
	_wipe_seam.offset_bottom = 68.0
	_wipe_seam.color = Color(0.46, 0.92, 0.89, 0.80)
	_wipe_seam.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe_root.add_child(_wipe_seam)

	_wipe_center_anchor = Control.new()
	_wipe_center_anchor.name = "QuickWipeCenterAnchor"
	_wipe_center_anchor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wipe_center_anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe_root.add_child(_wipe_center_anchor)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe_center_anchor.add_child(center)

	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 8)
	center.add_child(vb)

	var wings_c := CenterContainer.new()
	wings_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(wings_c)

	_wipe_wings = Control.new()
	_wipe_wings.custom_minimum_size = Vector2(220.0, 12.0)
	_wipe_wings.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe_wings.draw.connect(
		func() -> void:
			UiMotionFxScript.draw_symmetrical_wings(_wipe_wings, _wipe_elapsed, 1.0, false)
	)
	wings_c.add_child(_wipe_wings)

	var pill_c := CenterContainer.new()
	pill_c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(pill_c)

	var pill_panel := PanelContainer.new()
	pill_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pill_sb := StyleBoxFlat.new()
	pill_sb.bg_color = Color(0.043, 0.071, 0.110, 0.90)
	pill_sb.border_width_left = 3
	pill_sb.border_width_right = 1
	pill_sb.border_color = COLOR_CYAN
	pill_sb.content_margin_left = 12.0
	pill_sb.content_margin_right = 12.0
	pill_sb.content_margin_top = 5.0
	pill_sb.content_margin_bottom = 5.0
	pill_panel.add_theme_stylebox_override("panel", pill_sb)
	pill_c.add_child(pill_panel)

	_wipe_pill_label = _make_label("RESTART RACE · 重新发车", SUB_FONT, 20, COLOR_CYAN)
	pill_panel.add_child(_wipe_pill_label)

	_wipe_title_label = _make_label("01 · 鹭江老城初试", TITLE_FONT, 54, Color.WHITE)
	_wipe_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_wipe_title_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.65))
	_wipe_title_label.add_theme_constant_override("shadow_offset_y", 3)
	vb.add_child(_wipe_title_label)

	_wipe_sub_label = _make_label("发车格重置 · 全员就位", BODY_FONT, 20, COLOR_META_SUB)
	_wipe_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(_wipe_sub_label)
