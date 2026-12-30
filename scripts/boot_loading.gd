extends Node

## Cold-start cinematic boot loading screen for 鹭岛飞车.
## Renders immediately on Frame 1 with zero blocking 3D loads, streams showroom
## PBR assets + default vehicle GLB + Home scene asynchronously, mounts & warms up
## the live 3D Home scene beneath this CanvasLayer, then splits open like motorized
## hangar doors straight into the fully-loaded 3D podium.

const BACKDROP_SHADER: Shader = preload("res://shaders/boot_backdrop.gdshader")
const TITLE_FONT: Font = preload("res://resources/lobby_title_font.tres")
const SUB_FONT: Font = preload("res://resources/hud_cjk_font.tres")
const NUMERIC_FONT: Font = preload("res://resources/hud_numeric_font.tres")
const BODY_FONT: Font = preload("res://resources/racing_font.tres")

const HERO_BG_PATH: String = "res://assets/ui/race_select/bg_stage_08.jpg"
const CAR_PAINT_SHADER_PATH: String = "res://shaders/car_paint.gdshader"
const SHOWROOM_SHADERS: Array[String] = [
	"res://shaders/a8_garage_lm.gdshader",
	"res://shaders/a8_garage_water.gdshader",
	"res://shaders/a8_garage_mist.gdshader",
]
const SHOWROOM_ASSETS: Array[Dictionary] = [
	{"path": "res://assets/models/env/a8_garage_2021.glb", "hint": "PackedScene"},
	{"path": "res://assets/textures/env/a8_garage_2021_lm.png", "hint": "Texture2D"},
	{"path": "res://assets/textures/env/a8_garage_2021_details_lm.png", "hint": "Texture2D"},
	{"path": "res://assets/textures/env/a8_garage_fog_band.png", "hint": "Texture2D"},
]

const COLOR_CYAN := Color(0.376, 0.875, 0.839, 1.0)
const COLOR_CYAN_MID := Color(0.220, 0.540, 0.600, 1.0)
const COLOR_CYAN_DARK := Color(0.145, 0.245, 0.330, 1.0)
const COLOR_AMBER := Color(0.960, 0.490, 0.160, 1.0)
const COLOR_INK_DARK := Color(0.067, 0.075, 0.094, 1.0)
const COLOR_MUTED := Color(0.560, 0.640, 0.740, 0.85)
const COLOR_SUB := Color(0.840, 0.890, 0.950, 0.92)
const COLOR_PANEL_DARK := Color(0.032, 0.045, 0.072, 0.78)
const COLOR_BORDER_DIM := Color(0.376, 0.875, 0.839, 0.28)

const TIPS: Array[String] = [
	"行驶积攒氮气，漂移充得更快，出弯时释放加速",
	"全岛 8 条厦门实景赛道，含演武大桥与东坪山 19 连发卡弯",
	"在大厅和车库拖动屏幕，可 360° 查看座驾",
]

# Minimum showcase time so fast SSD launches still feel poised rather than flickering.
const MIN_SHOWCASE_SEC: float = 1.65
const MIN_SHOWCASE_SEC_WEB: float = 0.55
const SEGMENT_COUNT: int = 48

var _layer: CanvasLayer
var _root: Control
var _backdrop: ColorRect
var _backdrop_mat: ShaderMaterial
var _fx_canvas: Control

var _top_bar: Control
var _center_block: Control
var _bottom_dock: Control

var _status_dot: ColorRect
var _phase_badge_label: Label
var _status_label: Label
var _percent_label: Label
var _progress_bar: Control
var _tip_label: Label
var _car_ready_panel: PanelContainer
var _car_ready_label: Label
var _car_ready_tag: Label

var _step_rows: Array[Dictionary] = []

var _elapsed: float = 0.0
var _godot_elapsed: float = 0.0
var _target_progress: float = 0.0
var _displayed_progress: float = 0.0
var _bg_fade: float = 0.0
var _bg_fade_target: float = 0.0
var _ready_flash: float = 0.0
var _reveal_split: float = 0.0
var _is_revealing: bool = false
var _boot_finished: bool = false
var _active_step_idx: int = 0
var _tip_index: int = 0
var _tip_timer: float = 0.0
var _selected_car_name: String = ""
var _selected_car_short: String = ""
var _is_web: bool = false
var _web_has_shell: bool = false
var _web_handover_sent: bool = false
var _web_base_progress: float = 0.0
var _stage_offset: int = 0


func _ready() -> void:
	name = "BootLoading"
	process_mode = Node.PROCESS_MODE_ALWAYS
	_is_web = OS.has_feature("web")
	_sync_from_web_shell()
	var car := GameState.get_selected_car()
	_selected_car_name = _format_car_display_name(car)
	_selected_car_short = str(car.get("short_name", GameState.selected_car_id))

	_build_ui()
	if not _web_has_shell:
		_play_intro_stagger()
	call_deferred("_run_boot_pipeline")


func _exit_tree() -> void:
	_notify_web_shell_handover()


func _sync_from_web_shell() -> void:
	if not _is_web or not Engine.has_singleton("JavaScriptBridge"):
		return
	var bridge: Object = Engine.get_singleton("JavaScriptBridge")
	var has_shell := bool(
		bridge.call(
			"eval",
			"Boolean(window.__ludaoBootShell && window.__ludaoBootShell.isActive())",
			true
		)
	)
	if not has_shell:
		return
	_web_has_shell = true
	_stage_offset = 1
	_web_base_progress = maxf(
		_web_base_progress,
		clampf(
			float(bridge.call("eval", "window.__ludaoBootShell.getProgress()", true)),
			0.50,
			0.64
		)
	)
	_displayed_progress = maxf(_displayed_progress, _web_base_progress)
	_target_progress = maxf(_target_progress, _web_base_progress)
	var html_elapsed := float(bridge.call("eval", "window.__ludaoBootShell.getElapsed()", true))
	if html_elapsed > 0.0 and html_elapsed < 3600.0:
		_elapsed = html_elapsed
	var html_tip := int(bridge.call("eval", "window.__ludaoBootShell.getTipIndex()", true))
	if html_tip >= 0 and html_tip < TIPS.size():
		_tip_index = html_tip


func _notify_web_shell_handover() -> void:
	if not _web_has_shell or _web_handover_sent:
		return
	_web_handover_sent = true
	if Engine.has_singleton("JavaScriptBridge"):
		var bridge: Object = Engine.get_singleton("JavaScriptBridge")
		bridge.call("eval", "window.__ludaoBootShell && window.__ludaoBootShell.handover()", true)


func _input(event: InputEvent) -> void:
	# Block stray input from reaching the mounted Home scene until shutter reveal finishes.
	if not _boot_finished and (event is InputEventKey or event is InputEventMouseButton):
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()


func _process(delta: float) -> void:
	_elapsed += delta
	_godot_elapsed += delta

	# Smoothly track displayed progress without jitter or backward steps.
	var rate := 8.5 if not _is_revealing else 18.0
	var lerp_w := 1.0 - exp(-rate * delta)
	_displayed_progress = lerpf(_displayed_progress, _target_progress, lerp_w)
	if absf(_target_progress - _displayed_progress) < 0.002:
		_displayed_progress = _target_progress

	if _bg_fade < _bg_fade_target:
		_bg_fade = minf(_bg_fade + delta * 2.4, _bg_fade_target)

	var pct_int := int(roundf(clampf(_displayed_progress, 0.0, 1.0) * 100.0))
	if _percent_label != null:
		_percent_label.text = "%02d%%" % pct_int
		if pct_int >= 100:
			_percent_label.add_theme_color_override("font_color", COLOR_CYAN)

	if _status_dot != null:
		var blink := 0.45 + 0.55 * (0.5 + 0.5 * sin(_elapsed * 7.5))
		_status_dot.color = Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, blink)

	if not _is_revealing:
		_tip_timer += delta
		if _tip_timer >= 3.2 and _tip_label != null:
			_tip_timer = 0.0
			_tip_index = (_tip_index + 1) % TIPS.size()
			_tip_label.text = TIPS[_tip_index]

	# Pulse active step row dot smoothly.
	for i in range(_step_rows.size()):
		var row: Dictionary = _step_rows[i]
		if str(row["state"]) == "active":
			var pulse := 0.50 + 0.50 * (0.5 + 0.5 * sin(_elapsed * 9.0))
			var box := row["badge_box"] as PanelContainer
			if box != null:
				box.modulate.a = pulse

	if _backdrop_mat != null:
		var vp_sz := get_viewport().get_visible_rect().size
		_backdrop_mat.set_shader_parameter("time_sec", _elapsed)
		_backdrop_mat.set_shader_parameter("progress", _displayed_progress)
		_backdrop_mat.set_shader_parameter("bg_fade", _bg_fade)
		_backdrop_mat.set_shader_parameter("ready_flash", _ready_flash)
		_backdrop_mat.set_shader_parameter("reveal_split", _reveal_split)
		_backdrop_mat.set_shader_parameter("viewport_size", vp_sz)

	if _fx_canvas != null:
		_fx_canvas.queue_redraw()
	if _progress_bar != null:
		_progress_bar.queue_redraw()


func _format_car_display_name(car: Dictionary) -> String:
	var cid := str(car.get("id", GameState.selected_car_id))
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
	return str(car.get("short_name", cid))


func _set_stage_state(idx: int, state: String) -> void:
	_apply_row_state(idx + _stage_offset, state)


func _apply_row_state(row_idx: int, state: String) -> void:
	if row_idx < 0 or row_idx >= _step_rows.size():
		return
	var row: Dictionary = _step_rows[row_idx]
	row["state"] = state
	var num_lbl := row["num"] as Label
	var title_lbl := row["title"] as Label
	var tag_lbl := row["tag"] as Label
	var badge_box := row["badge_box"] as PanelContainer
	var badge_lbl := row["badge_lbl"] as Label

	match state:
		"done":
			badge_box.modulate.a = 1.0
			badge_box.add_theme_stylebox_override("panel", _make_flat(COLOR_CYAN))
			badge_lbl.text = "OK"
			badge_lbl.add_theme_color_override("font_color", COLOR_INK_DARK)
			num_lbl.add_theme_color_override("font_color", COLOR_CYAN)
			title_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.98))
			tag_lbl.add_theme_color_override("font_color", Color(0.76, 0.88, 0.92, 0.86))
		"active":
			_active_step_idx = row_idx
			badge_box.modulate.a = 1.0
			badge_box.add_theme_stylebox_override(
				"panel", _make_flat(Color(0.08, 0.19, 0.24, 0.96), 2, 1, COLOR_CYAN)
			)
			badge_lbl.text = "RUN"
			badge_lbl.add_theme_color_override("font_color", COLOR_CYAN)
			num_lbl.add_theme_color_override("font_color", Color.WHITE)
			title_lbl.add_theme_color_override("font_color", Color.WHITE)
			tag_lbl.add_theme_color_override("font_color", COLOR_CYAN)
			if _phase_badge_label != null:
				_phase_badge_label.text = "STAGE %02d / %02d" % [row_idx + 1, _step_rows.size()]
		_:
			badge_box.modulate.a = 1.0
			badge_box.add_theme_stylebox_override(
				"panel", _make_flat(Color(0.08, 0.11, 0.16, 0.85), 0, 1, Color(0.28, 0.36, 0.48, 0.45))
			)
			badge_lbl.text = "WAIT"
			badge_lbl.add_theme_color_override("font_color", COLOR_MUTED)
			num_lbl.add_theme_color_override("font_color", COLOR_MUTED)
			title_lbl.add_theme_color_override("font_color", Color(0.68, 0.74, 0.82, 0.68))
			tag_lbl.add_theme_color_override("font_color", Color(0.64, 0.72, 0.82, 0.82))


func _set_boot_progress(ratio: float, status_text: String = "") -> void:
	var clamped := clampf(ratio, 0.0, 1.0)
	var mapped := lerpf(_web_base_progress, 1.0, clamped) if _web_has_shell else clamped
	_target_progress = maxf(_target_progress, mapped)
	if not status_text.is_empty() and _status_label != null:
		_status_label.text = status_text


func _mark_car_badge_ready() -> void:
	if _car_ready_panel == null:
		return
	var sb := _make_flat(Color(1.0, 1.0, 1.0, 0.97), 4, 0, COLOR_CYAN)
	sb.content_margin_left = 16.0
	sb.content_margin_right = 16.0
	sb.content_margin_top = 9.0
	sb.content_margin_bottom = 9.0
	_car_ready_panel.add_theme_stylebox_override("panel", sb)
	if _car_ready_tag != null:
		_car_ready_tag.text = "3D 车模就绪"
		_car_ready_tag.add_theme_color_override("font_color", COLOR_CYAN_MID)
	if _car_ready_label != null:
		_car_ready_label.add_theme_color_override("font_color", COLOR_INK_DARK)


func _run_boot_pipeline() -> void:
	# Allow Frame 1 of the animated Boot UI to paint immediately before heavy threaded requests.
	await get_tree().process_frame
	if not is_inside_tree():
		return

	if _web_has_shell:
		# Load the lightweight Xiamen Twin Towers backdrop BEFORE fading out the HTML shell
		# and show it at full opacity immediately so the crossfade has zero dark flash.
		var bg_res := await GameState.preload_resource_async(HERO_BG_PATH, "Texture2D")
		if not is_inside_tree():
			return
		if bg_res is Texture2D and _backdrop_mat != null:
			var tex := bg_res as Texture2D
			_backdrop_mat.set_shader_parameter("bg_tex", tex)
			_backdrop_mat.set_shader_parameter("tex_size", Vector2(tex.get_size()))
			_bg_fade = 1.0
			_bg_fade_target = 1.0
			_backdrop_mat.set_shader_parameter("bg_fade", 1.0)

		# Re-sync progress, animation clock, and tip right before handover so both frames match 1:1.
		_sync_from_web_shell()
		if _tip_label != null and _tip_index >= 0 and _tip_index < TIPS.size():
			_tip_label.text = TIPS[_tip_index]
		if _percent_label != null:
			_percent_label.text = "%02d%%" % int(roundf(clampf(_displayed_progress, 0.0, 1.0) * 100.0))
		if _backdrop_mat != null:
			_backdrop_mat.set_shader_parameter("time_sec", _elapsed)
			_backdrop_mat.set_shader_parameter("progress", _displayed_progress)
			_backdrop_mat.set_shader_parameter("viewport_size", get_viewport().get_visible_rect().size)
		if _fx_canvas != null:
			_fx_canvas.queue_redraw()
		if _progress_bar != null:
			_progress_bar.queue_redraw()

		# Present at least 2 WebGL frames with the fully-matched backdrop before crossfading out the HTML shell.
		await get_tree().process_frame
		if not is_inside_tree():
			return
		await get_tree().process_frame
		if not is_inside_tree():
			return
		_notify_web_shell_handover()
	else:
		# Desktop / native: quickly stream the lightweight Xiamen Twin Towers backdrop so it blooms in smoothly.
		var bg_res := await GameState.preload_resource_async(HERO_BG_PATH, "Texture2D")
		if bg_res is Texture2D and _backdrop_mat != null:
			var tex := bg_res as Texture2D
			_backdrop_mat.set_shader_parameter("bg_tex", tex)
			_backdrop_mat.set_shader_parameter("tex_size", Vector2(tex.get_size()))
			_bg_fade_target = 1.0

	# --- STAGE 1 (0.02 -> 0.20): Core PBR shaders & frontend audio ---
	_set_stage_state(0, "active")
	_set_boot_progress(0.04, "正在初始化渲染管线与音频系统…")

	var paint_shader := await GameState.preload_resource_async(CAR_PAINT_SHADER_PATH, "Shader")
	if paint_shader is Shader:
		CarPaintEnhancer.set_cached_shader(paint_shader as Shader)
	_set_boot_progress(0.09)

	for i in range(SHOWROOM_SHADERS.size()):
		await GameState.preload_resource_async(SHOWROOM_SHADERS[i], "Shader")
		_set_boot_progress(0.09 + 0.04 * float(i + 1) / float(SHOWROOM_SHADERS.size()))

	await AudioManager.preload_frontend_audio_async(
		func(p: float) -> void: _set_boot_progress(0.13 + p * 0.07)
	)
	_set_stage_state(0, "done")
	_set_boot_progress(0.20)
	await get_tree().process_frame

	# --- STAGE 2 (0.20 -> 0.52): 3D Showroom GLB + Baked Lightmaps + Home Scene ---
	_set_stage_state(1, "active")
	_set_boot_progress(0.22, "正在加载 3D 展厅与光影烘焙…")

	var asset_count := SHOWROOM_ASSETS.size()
	for i in range(asset_count):
		var item: Dictionary = SHOWROOM_ASSETS[i]
		var seg_start := 0.22 + 0.22 * float(i) / float(asset_count)
		var seg_span := 0.22 / float(asset_count)
		await GameState.preload_resource_async(
			str(item["path"]),
			str(item["hint"]),
			func(p: float) -> void: _set_boot_progress(seg_start + p * seg_span)
		)

	_set_boot_progress(0.45, "正在预加载大厅界面场景…")
	var home_packed := await GameState.preload_resource_async(
		GameState.SCENE_HOME,
		"PackedScene",
		func(p: float) -> void: _set_boot_progress(0.45 + p * 0.07)
	) as PackedScene
	_set_stage_state(1, "done")
	_set_boot_progress(0.52)
	await get_tree().process_frame

	# --- STAGE 3 (0.52 -> 0.84): Selected Hero Vehicle 3D GLB ---
	_set_stage_state(2, "active")
	_set_boot_progress(0.54, "正在装载默认座驾 · %s…" % _selected_car_name)

	var car_id := GameState.selected_car_id
	await GameState.preload_car_async(
		car_id,
		func(p: float) -> void:
			_set_boot_progress(0.54 + p * 0.30, "正在装载默认座驾 · %s…" % _selected_car_name)
	)
	_mark_car_badge_ready()
	_set_stage_state(2, "done")
	_set_boot_progress(0.84)
	await get_tree().process_frame

	# --- STAGE 4 (0.84 -> 1.00): Mount real 3D Home beneath BootLayer & GPU Warmup ---
	_set_stage_state(3, "active")
	_set_boot_progress(0.87, "正在装配首页并预热首帧画面…")

	if home_packed == null:
		home_packed = load(GameState.SCENE_HOME) as PackedScene

	var home_node: Node = null
	if home_packed != null:
		home_node = home_packed.instantiate()
		home_node.set("defer_boot_entrance", true)
		var root_vp := get_tree().root
		root_vp.add_child(home_node)
		# Place Home before BootLoading so its 3D viewport renders cleanly behind our CanvasLayer (110).
		var my_idx := get_index()
		if my_idx > 0:
			root_vp.move_child(home_node, my_idx)
		get_tree().current_scene = home_node

		_set_boot_progress(0.92, "正在编译 3D 材质与展厅反射…")

		# Wait until Home confirms the 3D hero car is mounted on the podium (typically immediate).
		var wait_frames := 0
		while home_node.has_method("is_hero_car_ready") and not bool(home_node.call("is_hero_car_ready")) and wait_frames < 180:
			await get_tree().process_frame
			wait_frames += 1

		# Render 4 full warmup frames behind the opaque shutter so GPU shaders & ReflectionProbe
		# finish compiling completely before the user sees a single frame of Home.
		for f in range(4):
			_set_boot_progress(0.94 + float(f + 1) * 0.014)
			await get_tree().process_frame

	# Respect a clean minimum showcase beat on ultra-fast SSDs so the intro reads smoothly.
	var min_showcase := MIN_SHOWCASE_SEC_WEB if _web_has_shell else MIN_SHOWCASE_SEC
	while _godot_elapsed < min_showcase:
		var remain_t := clampf(_godot_elapsed / maxf(min_showcase, 0.01), 0.0, 1.0)
		_set_boot_progress(lerpf(0.94, 0.995, remain_t))
		await get_tree().process_frame

	# Snap cleanly to 100% READY state.
	_set_stage_state(3, "done")
	_target_progress = 1.0
	_displayed_progress = 1.0
	if _phase_badge_label != null:
		_phase_badge_label.text = "SYSTEM READY"
	if _status_label != null:
		_status_label.text = "引擎就绪 · 全部资源已加载完成"
		_status_label.add_theme_color_override("font_color", COLOR_CYAN)
	if _percent_label != null:
		_percent_label.text = "100%"
		_percent_label.add_theme_color_override("font_color", COLOR_CYAN)

	AudioManager.play_boot_ready()
	await _play_shutter_reveal(home_node)


func _play_shutter_reveal(home_node: Node) -> void:
	_is_revealing = true

	# Brief crisp ignition flare along the center seam at 100% READY.
	var flare_tw := create_tween()
	flare_tw.tween_method(func(v: float) -> void: _ready_flash = v, 0.0, 1.0, 0.14).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)
	flare_tw.tween_interval(0.10)
	await flare_tw.finished
	if not is_inside_tree():
		return

	# Trigger Home's cinematic camera settle & staggered HUD card entrance as the doors part.
	if home_node != null and is_instance_valid(home_node) and home_node.has_method("play_boot_entrance"):
		home_node.call("play_boot_entrance")

	# Two-blade motorized shutter split + clean UI slide-out.
	var reveal_tw := create_tween().set_parallel(true)
	if _top_bar != null:
		reveal_tw.tween_property(_top_bar, "position:y", -120.0, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		reveal_tw.tween_property(_top_bar, "modulate:a", 0.0, 0.18)
	if _center_block != null:
		reveal_tw.tween_property(_center_block, "position:x", -160.0, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		reveal_tw.tween_property(_center_block, "modulate:a", 0.0, 0.18)
	if _bottom_dock != null:
		reveal_tw.tween_property(_bottom_dock, "position:y", _bottom_dock.position.y + 140.0, 0.24).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
		reveal_tw.tween_property(_bottom_dock, "modulate:a", 0.0, 0.18)
	if _fx_canvas != null:
		reveal_tw.tween_property(_fx_canvas, "modulate:a", 0.0, 0.20)

	reveal_tw.tween_method(
		func(v: float) -> void: _ready_flash = v, 1.0, 0.0, 0.22
	).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	reveal_tw.tween_method(
		func(v: float) -> void: _reveal_split = v, 0.0, 1.0, 0.46
	).set_delay(0.04).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN_OUT)

	await reveal_tw.finished
	_boot_finished = true
	if _root != null:
		_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	queue_free()


func _play_intro_stagger() -> void:
	if _top_bar != null:
		_top_bar.modulate.a = 0.0
	if _center_block != null:
		_center_block.modulate.a = 0.0
	if _bottom_dock != null:
		_bottom_dock.modulate.a = 0.0

	var tw := create_tween().set_parallel(true)
	if _top_bar != null:
		tw.tween_property(_top_bar, "modulate:a", 1.0, 0.26).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if _center_block != null:
		tw.tween_property(_center_block, "modulate:a", 1.0, 0.34).set_delay(0.05).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	if _bottom_dock != null:
		tw.tween_property(_bottom_dock, "modulate:a", 1.0, 0.32).set_delay(0.08).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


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


func _build_ui() -> void:
	_layer = CanvasLayer.new()
	_layer.name = "BootCanvasLayer"
	_layer.layer = 110
	add_child(_layer)

	_root = Control.new()
	_root.name = "BootRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_layer.add_child(_root)

	# Fullscreen kinetic shader backdrop
	_backdrop = ColorRect.new()
	_backdrop.name = "BackdropShader"
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = Color(0.024, 0.032, 0.050, 1.0)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop_mat = ShaderMaterial.new()
	_backdrop_mat.shader = BACKDROP_SHADER
	_backdrop_mat.set_shader_parameter("time_sec", _elapsed)
	_backdrop_mat.set_shader_parameter("progress", _displayed_progress)
	var init_vp := get_viewport()
	if init_vp != null:
		_backdrop_mat.set_shader_parameter("viewport_size", init_vp.get_visible_rect().size)
	_backdrop.material = _backdrop_mat
	_root.add_child(_backdrop)

	# Fullscreen sharp 0px architectural vector HUD overlay (corner reticles, rails, chevrons)
	_fx_canvas = Control.new()
	_fx_canvas.name = "HudVectorFx"
	_fx_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fx_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx_canvas.draw.connect(_draw_hud_fx)
	_root.add_child(_fx_canvas)

	# Outer responsive margin layout matching home.tscn & custom_shell.html
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 60)
	margin.add_theme_constant_override("margin_right", 60)
	margin.add_theme_constant_override("margin_top", 26)
	margin.add_theme_constant_override("margin_bottom", 28)
	_root.add_child(margin)

	var main_vb := VBoxContainer.new()
	main_vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	main_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_vb.add_theme_constant_override("separation", 0)
	margin.add_child(main_vb)

	# 1. TOP TELEMETRY RAIL
	var top_wrap := Control.new()
	top_wrap.custom_minimum_size = Vector2(0.0, 40.0)
	top_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_vb.add_child(top_wrap)

	_top_bar = HBoxContainer.new()
	_top_bar.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_bar.add_theme_constant_override("separation", 14)
	top_wrap.add_child(_top_bar)

	var dot_wrap := CenterContainer.new()
	dot_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_bar.add_child(dot_wrap)
	_status_dot = ColorRect.new()
	_status_dot.custom_minimum_size = Vector2(10.0, 10.0)
	_status_dot.color = COLOR_CYAN
	_status_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dot_wrap.add_child(_status_dot)

	_top_bar.add_child(_make_label("LUDAO RACING // XIAMEN STREET EDITION", NUMERIC_FONT, 15, COLOR_SUB))
	var vsep := ColorRect.new()
	vsep.custom_minimum_size = Vector2(1.0, 16.0)
	vsep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vsep.color = Color(0.55, 0.72, 0.82, 0.35)
	vsep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_bar.add_child(vsep)
	_top_bar.add_child(_make_label("SYS.BOOT v4.8", NUMERIC_FONT, 15, COLOR_CYAN))

	var top_spacer := Control.new()
	top_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_top_bar.add_child(top_spacer)

	_top_bar.add_child(_make_label("24°26'N · 118°04'E // 厦门岛", BODY_FONT, 15, COLOR_MUTED))

	var phase_panel := PanelContainer.new()
	phase_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var phase_sb := _make_flat(COLOR_PANEL_DARK, 3, 1, COLOR_CYAN)
	phase_sb.content_margin_left = 12.0
	phase_sb.content_margin_right = 12.0
	phase_sb.content_margin_top = 5.0
	phase_sb.content_margin_bottom = 5.0
	phase_panel.add_theme_stylebox_override("panel", phase_sb)
	_top_bar.add_child(phase_panel)
	var total_stages := 4 + _stage_offset
	_phase_badge_label = _make_label(
		"STAGE %02d / %02d" % [_stage_offset + 1, total_stages], NUMERIC_FONT, 17, COLOR_CYAN
	)
	phase_panel.add_child(_phase_badge_label)

	var sp_mid_top := Control.new()
	sp_mid_top.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sp_mid_top.size_flags_stretch_ratio = 0.82
	sp_mid_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_vb.add_child(sp_mid_top)

	# 2. CENTER-LEFT BRAND LOCKUP & LIVE PIPELINE CHECKLIST
	var center_slot := Control.new()
	center_slot.custom_minimum_size = Vector2(760.0, 454.0 if _web_has_shell else 414.0)
	center_slot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	center_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_vb.add_child(center_slot)

	_center_block = VBoxContainer.new()
	_center_block.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_center_block.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center_block.add_theme_constant_override("separation", 12)
	center_slot.add_child(_center_block)

	var eyebrow_row := HBoxContainer.new()
	eyebrow_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	eyebrow_row.add_theme_constant_override("separation", 12)
	_center_block.add_child(eyebrow_row)

	var accent_bar := ColorRect.new()
	accent_bar.custom_minimum_size = Vector2(44.0, 4.0)
	accent_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	accent_bar.color = COLOR_CYAN
	accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	eyebrow_row.add_child(accent_bar)

	var eyebrow_panel := PanelContainer.new()
	eyebrow_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var eb_sb := _make_flat(Color(0.055, 0.085, 0.130, 0.88), 3, 0, COLOR_CYAN)
	eb_sb.content_margin_left = 12.0
	eb_sb.content_margin_right = 12.0
	eb_sb.content_margin_top = 5.0
	eb_sb.content_margin_bottom = 5.0
	eyebrow_panel.add_theme_stylebox_override("panel", eb_sb)
	eyebrow_row.add_child(eyebrow_panel)
	eyebrow_panel.add_child(_make_label("鹭岛实景街道竞速 · ENGINE BOOT", BODY_FONT, 20, Color.WHITE))

	var brand_vb := VBoxContainer.new()
	brand_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	brand_vb.add_theme_constant_override("separation", 4)
	_center_block.add_child(brand_vb)

	var logo_lbl := _make_label("鹭岛飞车", TITLE_FONT, 86, Color.WHITE)
	logo_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.56))
	logo_lbl.add_theme_constant_override("shadow_offset_x", 0)
	logo_lbl.add_theme_constant_override("shadow_offset_y", 4)
	brand_vb.add_child(logo_lbl)

	var sub_lbl := _make_label("3D 街道竞速 · LUDAO RACING", SUB_FONT, 24, Color(0.88, 0.93, 0.98, 0.92))
	sub_lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.55))
	sub_lbl.add_theme_constant_override("shadow_offset_y", 2)
	brand_vb.add_child(sub_lbl)

	var mid_gap := Control.new()
	mid_gap.custom_minimum_size = Vector2(0.0, 6.0)
	mid_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_center_block.add_child(mid_gap)

	# Sharp 0px telemetry checklist card (1px subtle steel border + vivid 3px cyan left rail)
	var pipe_panel := PanelContainer.new()
	pipe_panel.custom_minimum_size = Vector2(740.0, 0.0)
	pipe_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	pipe_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pipe_sb := _make_flat(COLOR_PANEL_DARK, 1, 1, COLOR_BORDER_DIM)
	pipe_sb.content_margin_left = 0.0
	pipe_sb.content_margin_right = 0.0
	pipe_sb.content_margin_top = 0.0
	pipe_sb.content_margin_bottom = 0.0
	pipe_panel.add_theme_stylebox_override("panel", pipe_sb)
	_center_block.add_child(pipe_panel)

	var pipe_hb := HBoxContainer.new()
	pipe_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pipe_hb.add_theme_constant_override("separation", 0)
	pipe_panel.add_child(pipe_hb)

	var pipe_rail := ColorRect.new()
	pipe_rail.custom_minimum_size = Vector2(3.0, 0.0)
	pipe_rail.color = COLOR_CYAN
	pipe_rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pipe_hb.add_child(pipe_rail)

	var pipe_margin := MarginContainer.new()
	pipe_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pipe_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pipe_margin.add_theme_constant_override("margin_left", 18)
	pipe_margin.add_theme_constant_override("margin_right", 20)
	pipe_margin.add_theme_constant_override("margin_top", 14)
	pipe_margin.add_theme_constant_override("margin_bottom", 14)
	pipe_hb.add_child(pipe_margin)

	var pipe_vb := VBoxContainer.new()
	pipe_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pipe_vb.add_theme_constant_override("separation", 7)
	pipe_margin.add_child(pipe_vb)

	var step_defs: Array[Dictionary] = []
	if _web_has_shell:
		step_defs.append({"num": "01", "title": "网页引擎与核心资源包", "tag": "WASM & PCK"})
	step_defs.append_array([
		{"num": "%02d" % (_stage_offset + 1), "title": "渲染管线与音频系统", "tag": "SHADERS & AUDIO"},
		{"num": "%02d" % (_stage_offset + 2), "title": "3D 展厅与光影资产", "tag": "SHOWROOM PBR"},
		{"num": "%02d" % (_stage_offset + 3), "title": "默认座驾 3D 车模", "tag": _selected_car_short.to_upper()},
		{"num": "%02d" % (_stage_offset + 4), "title": "首页装配与首帧预热", "tag": "SCENE & GPU WARMUP"},
	])
	for sd in step_defs:
		var r := HBoxContainer.new()
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		r.add_theme_constant_override("separation", 14)
		pipe_vb.add_child(r)

		var num_lbl := _make_label(str(sd["num"]), NUMERIC_FONT, 19, COLOR_MUTED)
		num_lbl.custom_minimum_size = Vector2(40.0, 0.0)
		r.add_child(num_lbl)

		var badge_box := PanelContainer.new()
		badge_box.custom_minimum_size = Vector2(80.0, 32.0)
		badge_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var b_sb := _make_flat(Color(0.08, 0.11, 0.16, 0.85), 0, 1, Color(0.28, 0.36, 0.48, 0.45))
		b_sb.content_margin_left = 6.0
		b_sb.content_margin_right = 6.0
		b_sb.content_margin_top = 2.0
		b_sb.content_margin_bottom = 2.0
		badge_box.add_theme_stylebox_override("panel", b_sb)
		r.add_child(badge_box)

		var badge_lbl := _make_label("WAIT", NUMERIC_FONT, 17, COLOR_MUTED)
		badge_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge_box.add_child(badge_lbl)

		var title_lbl := _make_label(str(sd["title"]), BODY_FONT, 24, Color(0.70, 0.76, 0.84, 0.72))
		title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		r.add_child(title_lbl)

		var tag_lbl := _make_label(str(sd["tag"]), NUMERIC_FONT, 17, Color(0.50, 0.58, 0.68, 0.60))
		tag_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		r.add_child(tag_lbl)

		_step_rows.append(
			{
				"state": "wait",
				"num": num_lbl,
				"badge_box": badge_box,
				"badge_lbl": badge_lbl,
				"title": title_lbl,
				"tag": tag_lbl,
			}
		)

	var sp_mid_bot := Control.new()
	sp_mid_bot.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sp_mid_bot.size_flags_stretch_ratio = 1.0
	sp_mid_bot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_vb.add_child(sp_mid_bot)

	# 3. BOTTOM FULL-WIDTH KINETIC TELEMETRY PROGRESS DOCK
	var dock_slot := Control.new()
	dock_slot.custom_minimum_size = Vector2(0.0, 170.0)
	dock_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_vb.add_child(dock_slot)

	_bottom_dock = VBoxContainer.new()
	_bottom_dock.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bottom_dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bottom_dock.add_theme_constant_override("separation", 10)
	dock_slot.add_child(_bottom_dock)

	var head_row := HBoxContainer.new()
	head_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head_row.add_theme_constant_override("separation", 16)
	_bottom_dock.add_child(head_row)

	var left_stat := VBoxContainer.new()
	left_stat.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_stat.size_flags_vertical = Control.SIZE_SHRINK_END
	left_stat.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_stat.add_theme_constant_override("separation", 4)
	head_row.add_child(left_stat)

	left_stat.add_child(_make_label("SYSTEM STREAMING // 异步流式资源装载", NUMERIC_FONT, 15, COLOR_CYAN))
	var init_status := "正在初始化渲染管线与音频系统…" if _web_has_shell else "正在初始化引擎资源…"
	_status_label = _make_label(init_status, BODY_FONT, 27, Color.WHITE)
	_status_label.clip_text = true
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	left_stat.add_child(_status_label)

	var init_pct := int(roundf(clampf(_displayed_progress, 0.0, 1.0) * 100.0))
	_percent_label = _make_label("%02d%%" % init_pct, NUMERIC_FONT, 54, Color.WHITE)
	_percent_label.size_flags_vertical = Control.SIZE_SHRINK_END
	_percent_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_percent_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.45))
	_percent_label.add_theme_constant_override("shadow_offset_y", 2)
	head_row.add_child(_percent_label)

	# 48-segment razor-sharp racing RPM telemetry progress bar
	_progress_bar = Control.new()
	_progress_bar.custom_minimum_size = Vector2(0.0, 26.0)
	_progress_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_bar.draw.connect(_draw_progress_bar)
	_bottom_dock.add_child(_progress_bar)

	# Footer strip: rotating tip + vehicle readiness badge
	var foot_row := HBoxContainer.new()
	foot_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	foot_row.add_theme_constant_override("separation", 16)
	_bottom_dock.add_child(foot_row)

	var tip_panel := PanelContainer.new()
	tip_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	tip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tip_sb := _make_flat(COLOR_PANEL_DARK, 3, 0, COLOR_CYAN)
	tip_sb.content_margin_left = 16.0
	tip_sb.content_margin_right = 18.0
	tip_sb.content_margin_top = 9.0
	tip_sb.content_margin_bottom = 9.0
	tip_panel.add_theme_stylebox_override("panel", tip_sb)
	foot_row.add_child(tip_panel)
	_tip_label = _make_label(TIPS[_tip_index], BODY_FONT, 23, Color(0.84, 0.89, 0.95, 0.92))
	tip_panel.add_child(_tip_label)

	var foot_spacer := Control.new()
	foot_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	foot_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	foot_row.add_child(foot_spacer)

	_car_ready_panel = PanelContainer.new()
	_car_ready_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var car_sb := _make_flat(COLOR_PANEL_DARK, 3, 1, COLOR_BORDER_DIM)
	car_sb.content_margin_left = 16.0
	car_sb.content_margin_right = 16.0
	car_sb.content_margin_top = 9.0
	car_sb.content_margin_bottom = 9.0
	_car_ready_panel.add_theme_stylebox_override("panel", car_sb)
	foot_row.add_child(_car_ready_panel)

	var car_hb := HBoxContainer.new()
	car_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	car_hb.add_theme_constant_override("separation", 12)
	_car_ready_panel.add_child(car_hb)

	_car_ready_tag = _make_label("默认座驾", BODY_FONT, 20, COLOR_CYAN)
	car_hb.add_child(_car_ready_tag)
	_car_ready_label = _make_label(_selected_car_name, BODY_FONT, 23, Color.WHITE)
	car_hb.add_child(_car_ready_label)

	if _web_has_shell:
		_apply_row_state(0, "done")
		_apply_row_state(1, "active")


func _draw_hud_fx() -> void:
	var sz := _fx_canvas.size
	if sz.x < 100.0 or sz.y < 100.0:
		return

	# Top razor-sharp 3px cyan racing rail + high-speed gliding packet
	_fx_canvas.draw_rect(Rect2(0.0, 0.0, sz.x, 3.0), Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, 0.72), true)
	var pkt_w := maxf(sz.x * 0.16, 140.0)
	var pkt_x := fmod(_elapsed * 520.0, sz.x + pkt_w) - pkt_w
	var c0 := maxf(pkt_x, 0.0)
	var c1 := minf(pkt_x + pkt_w, sz.x)
	if c1 > c0:
		_fx_canvas.draw_rect(Rect2(c0, 0.0, c1 - c0, 3.0), Color(0.92, 1.0, 1.0, 0.92), true)

	# Bottom subtle hairline framing rule
	_fx_canvas.draw_rect(Rect2(0.0, sz.y - 2.0, sz.x, 2.0), Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, 0.30), true)

	# Crisp 0px architectural L-brackets at all 4 viewport corners
	var pad := 22.0
	var arm := 20.0
	var brk_col := Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, 0.62)
	var thick := 1.5
	# Top-Left
	_fx_canvas.draw_line(Vector2(pad, pad), Vector2(pad + arm, pad), brk_col, thick)
	_fx_canvas.draw_line(Vector2(pad, pad), Vector2(pad, pad + arm), brk_col, thick)
	# Top-Right
	_fx_canvas.draw_line(Vector2(sz.x - pad, pad), Vector2(sz.x - pad - arm, pad), brk_col, thick)
	_fx_canvas.draw_line(Vector2(sz.x - pad, pad), Vector2(sz.x - pad, pad + arm), brk_col, thick)
	# Bottom-Left
	_fx_canvas.draw_line(Vector2(pad, sz.y - pad), Vector2(pad + arm, sz.y - pad), brk_col, thick)
	_fx_canvas.draw_line(Vector2(pad, sz.y - pad), Vector2(pad, sz.y - pad - arm), brk_col, thick)
	# Bottom-Right
	_fx_canvas.draw_line(Vector2(sz.x - pad, sz.y - pad), Vector2(sz.x - pad - arm, sz.y - pad), brk_col, thick)
	_fx_canvas.draw_line(Vector2(sz.x - pad, sz.y - pad), Vector2(sz.x - pad, sz.y - pad - arm), brk_col, thick)

	# Right-margin vertical architectural elevation scale ticks (echoes 0-307m Xiamen elevation)
	var rx := sz.x - 30.0
	var ry0 := sz.y * 0.24
	var ry1 := sz.y * 0.68
	_fx_canvas.draw_line(Vector2(rx, ry0), Vector2(rx, ry1), Color(0.55, 0.72, 0.82, 0.20), 1.0)
	var tick_n := 16
	for i in range(tick_n + 1):
		var t := float(i) / float(tick_n)
		var ty := lerpf(ry0, ry1, t)
		var major := (i % 4 == 0)
		var tw := 9.0 if major else 4.0
		var active_tick := (1.0 - t) <= _displayed_progress
		var tc := Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, 0.72 if major else 0.42) if active_tick else Color(0.55, 0.70, 0.80, 0.22)
		_fx_canvas.draw_line(Vector2(rx - tw, ty), Vector2(rx, ty), tc, 1.5 if major else 1.0)

	# Animated racing triple-chevrons (>>>) pulsing near upper-right telemetry accent
	var chev_x0 := sz.x - 134.0
	var chev_y := 96.0
	for k in range(4):
		var wave := 0.22 + 0.78 * pow(maxf(sin(_elapsed * 5.2 - float(k) * 0.85), 0.0), 2.0)
		var cx := chev_x0 + float(k) * 14.0
		var cc := Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, wave * 0.78)
		_fx_canvas.draw_line(Vector2(cx, chev_y - 6.0), Vector2(cx + 6.0, chev_y), cc, 2.0)
		_fx_canvas.draw_line(Vector2(cx + 6.0, chev_y), Vector2(cx, chev_y + 6.0), cc, 2.0)


func _draw_progress_bar() -> void:
	var sz := _progress_bar.size
	if sz.x < 40.0 or sz.y < 10.0:
		return

	var bar_h := 15.0
	var gap := 3.0
	var seg_w := (sz.x - gap * float(SEGMENT_COUNT - 1)) / float(SEGMENT_COUNT)
	var frac := clampf(_displayed_progress, 0.0, 1.0)
	var exact_fill := frac * float(SEGMENT_COUNT)
	var sweep_pos := fmod(_elapsed * 32.0, float(SEGMENT_COUNT) + 14.0) - 7.0

	# Subtle 1px housing rule under segments
	_progress_bar.draw_rect(
		Rect2(0.0, bar_h + 4.0, sz.x, 1.0), Color(0.42, 0.62, 0.74, 0.34), true
	)

	for i in range(SEGMENT_COUNT):
		var x := float(i) * (seg_w + gap)
		var t := float(i) / float(maxi(SEGMENT_COUNT - 1, 1))
		var seg_fill := clampf(exact_fill - float(i), 0.0, 1.0)

		# Dark sharp unfilled segment
		_progress_bar.draw_rect(
			Rect2(x, 0.0, seg_w, bar_h), Color(0.11, 0.16, 0.23, 0.72), true
		)
		if seg_fill > 0.01:
			var base_col := (
				COLOR_CYAN_DARK.lerp(COLOR_CYAN_MID, t / 0.5)
				if t < 0.5
				else COLOR_CYAN_MID.lerp(COLOR_CYAN, (t - 0.5) / 0.5)
			)
			# Sweeping specular pulse across filled segments
			var sweep_d := absf(float(i) - sweep_pos)
			var sheen := exp(-sweep_d * sweep_d * 0.12) * 0.42
			# Bright hot leading edge tip
			var tip_boost := 0.0
			if exact_fill < float(SEGMENT_COUNT) and absf(float(i) - (exact_fill - 0.5)) < 1.25:
				tip_boost = 0.55
			elif frac >= 0.999:
				tip_boost = 0.24 + _ready_flash * 0.65

			var fill_col := base_col.lerp(Color(0.92, 1.0, 1.0, 1.0), clampf(sheen + tip_boost, 0.0, 0.95))
			_progress_bar.draw_rect(
				Rect2(x, 0.0, seg_w * seg_fill, bar_h), fill_col, true
			)

	# Sharp quarter-mark ruler ticks along the baseline (0%, 25%, 50%, 75%, 100%)
	for q in range(5):
		var qf := float(q) * 0.25
		var qx := clampf(sz.x * qf, 0.0, sz.x - 2.0)
		var lit := frac >= qf - 0.005
		var qcol := COLOR_CYAN if lit else Color(0.48, 0.62, 0.74, 0.40)
		_progress_bar.draw_rect(Rect2(qx, bar_h + 4.0, 2.0, 7.0), qcol, true)
