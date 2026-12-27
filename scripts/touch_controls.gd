class_name TouchControls
extends CanvasLayer

## NFS: Most Wanted (2012 Mobile / 《极品飞车 17》) aligned multi-touch + gravity driving overlay.
##
## Two switchable modes (persisted via GameState.mobile_control_mode):
## 1. CONTROL_MODE_TILT ("tilt", Android/iOS default — aligns with NFS17 AccelerometerControlScheme):
##    - Tilt device left/right to steer (uses tweaks.sb AccelerometerControlSteeringInputMap 4-segment curve).
##    - Hold LEFT half of screen to Brake (auto-reverses once slow/stopped).
##    - Hold RIGHT half of screen + tilt to Drift (handbrake).
##    - Swipe UP anywhere (or tap/hold bottom-right Nitro button) to latch/fire Nitrous
##      (auto-cancels on Brake/Reverse per NFS17 StopNitroWithBrake, or Swipe Down).
##    - Touch/hold TOP-EDGE center strip to Brake & Reverse directly.
## 2. CONTROL_MODE_BUTTONS ("buttons"):
##    - Bottom-left frosted-glass Left/Right steering buttons with a generously expanded touch zone
##      centered on the midpoint between both buttons (left of center = left, right of center = right).
##    - Bottom-right frosted-glass thumb-arc with separate Brake, Drift, and Nitro buttons,
##      plus right-half Swipe UP for Nitrous.
##    - Touch/hold TOP-EDGE center strip to Brake & Reverse directly.

signal visibility_toggled(shown: bool)
signal control_mode_changed(mode: String)

const TEX_DIR := "res://assets/ui/touch/"
const FROSTED_SHADER_PATH := "res://shaders/touch_frosted_glass.gdshader"
const FALLBACK_CJK_FONT_PATH := "res://assets/fonts/YouSheBiaoTiHei-Subset.ttf"

const REF_W := 1344.0
const REF_H := 756.0
const SHADER_PAD_PX := 3.0

const ACTION_LEFT := "drive_left"
const ACTION_RIGHT := "drive_right"
const ACTION_DRIFT := "drive_drift"
const ACTION_BRAKE := "drive_brake"
const ACTION_NITRO := "drive_nitro"
const ALL_ACTIONS: Array[String] = [
	ACTION_LEFT,
	ACTION_RIGHT,
	ACTION_DRIFT,
	ACTION_BRAKE,
	ACTION_NITRO,
]

const MOUSE_POINTER_ID := -100
const REVERSE_ENTER_SPEED_SI := 4.5
const PRESS_SCALE := 0.94
const RELEASE_SCALE := 1.0
const BUTTON_HYSTERESIS_PX := 28.0
const STEER_DRAG_HYSTERESIS_PX := 64.0
const FONT_FALLBACK_SIZE := 12

# Aligned 1:1 with NFS17 (《极品飞车 17》) libapp.so + published/tweaks/tweaks.sb:
# - tweaks.sb: MaxAccelerometerSteeringAngle = 50.0 deg
# - tweaks.sb: AccelerometerControlSteeringInputMap = (0.02,0) -> (0.40,0.25) -> (0.75,0.50) -> (1.0,1.0)
# - libapp.so (0x24a012..0x24a01c): SensitivityAccelerometer in [0.75, 1.25], default 1.00 (scaled before InputMap)
# - libapp.so (0x398400 + 0xf5726): 1-sample direct angle written directly to ArcadeCar.steer_input
# - tweaks.sb: SwipeExpireTime = 0.5s, SwipeDistanceThreshold ~= 6.5% viewport height
const NFS17_MAX_ACCEL_ANGLE_DEG := 50.0
const TILT_FILTER_TAU_SEC := 0.012
const SWIPE_EXPIRE_SEC := 0.50
const SWIPE_HOLD_GRACE_SEC := 0.045
const SWIPE_PRE_CANCEL_DY_PX := 14.0

const ACCENT_STEER := Color(0.55, 0.92, 1.0, 1.0)
const ACCENT_BRAKE := Color(1.0, 0.42, 0.30, 1.0)
const ACCENT_DRIFT := Color(1.0, 0.78, 0.28, 1.0)
const ACCENT_NITRO := Color(0.32, 0.90, 1.0, 1.0)
const ACCENT_NITRO_BOOST := Color(0.48, 0.96, 1.0, 1.0)

var _car: ArcadeCar = null
var _touch_visible: bool = true
var _paused_guard: bool = false
var _control_mode: String = GameState.CONTROL_MODE_BUTTONS
var _tilt_sensitivity: float = 1.0
var _tilt_zero_offset_deg: float = 0.0

# Pointer tracking:
# pointer_id -> {
#   "role": String ("left"|"right"|"brake"|"drift"|"nitro"|"reverse"|"tilt_left_brake"|"tilt_right_drift"|"swipe_nitro"|"swipe_only"),
#   "start_pos": Vector2,
#   "cur_pos": Vector2,
#   "start_time": float,
#   "immediate": bool,
#   "swipe_done": bool,
# }
var _active_pointers: Dictionary = {}
# Actions currently held specifically by TouchControls so physical keyboard stays independent.
var _owned_actions: Dictionary = {}
var _owned_strengths: Dictionary = {}

# Gravity / accelerometer state
var _raw_tilt_deg: float = 0.0
var _filtered_tilt_deg: float = 0.0
var _tilt_steer_value: float = 0.0  # +1 = full left, -1 = full right
var _has_sensor_sample: bool = false
var _use_sim_gravity: bool = false
var _sim_gravity: Vector3 = Vector3(0.0, -9.81, 0.0)

# Brake / drift / reverse / nitro state
var _brake_mode_reverse: bool = false
var _nitro_latched: bool = false
var _swipe_flash_timer: float = 0.0
var _elapsed_sec: float = 0.0

# Live display state
var _nitro_ratio: float = 0.0
var _is_boosting_visual: bool = false
var _pulse_time: float = 0.0
var _left_pressed: bool = false
var _right_pressed: bool = false
var _brake_pressed: bool = false
var _drift_pressed: bool = false
var _nitro_pressed: bool = false
var _reverse_pressed: bool = false

# Responsive geometry cache (updated on viewport resize)
var _vp_size: Vector2 = Vector2(1360.0, 760.0)
var _ui_scale: float = 1.0
var _steer_w: float = 135.0
var _steer_h: float = 139.0
var _action_sz: float = 106.0
var _left_rect: Rect2 = Rect2()
var _right_rect: Rect2 = Rect2()
var _steer_pad_rect: Rect2 = Rect2()
var _steer_mid_x: float = 0.0
var _brake_rect: Rect2 = Rect2()
var _drift_rect: Rect2 = Rect2()
var _tilt_brake_rect: Rect2 = Rect2()
var _nitro_rect: Rect2 = Rect2()
var _reverse_pill_rect: Rect2 = Rect2()
var _reverse_hit_rect: Rect2 = Rect2()
var _tilt_bar_rect: Rect2 = Rect2()
var _brake_center: Vector2 = Vector2.ZERO
var _drift_center: Vector2 = Vector2.ZERO
var _tilt_brake_center: Vector2 = Vector2.ZERO
var _nitro_center: Vector2 = Vector2.ZERO
var _action_label_font_size: int = 21
var _caption_font_size: int = 12

# Nodes, materials & textures
var _root_canvas: _TouchOverlayCanvas = null
var _back_buffer_copy: BackBufferCopy = null
var _left_tex: TextureRect = null
var _right_tex: TextureRect = null
var _brake_tex: TextureRect = null
var _drift_tex: TextureRect = null
var _tilt_brake_tex: TextureRect = null
var _nitro_tex: TextureRect = null
var _brake_caption: Label = null
var _drift_caption: Label = null
var _tilt_brake_caption: Label = null
var _nitro_caption: Label = null
var _reverse_label: Label = null
var _tilt_hint_label: Label = null

var _frosted_shader: Shader = null
var _left_mat: ShaderMaterial = null
var _right_mat: ShaderMaterial = null
var _brake_mat: ShaderMaterial = null
var _drift_mat: ShaderMaterial = null
var _tilt_brake_mat: ShaderMaterial = null
var _nitro_mat: ShaderMaterial = null

var _tex_steer_left: Texture2D = null
var _tex_steer_right: Texture2D = null
var _tex_brake_icon: Texture2D = null
var _tex_drift_icon: Texture2D = null
var _tex_nitro_icon: Texture2D = null
var _action_label_font: Font = null

var _left_scale: float = 1.0
var _right_scale: float = 1.0
var _brake_scale: float = 1.0
var _drift_scale: float = 1.0
var _tilt_brake_scale: float = 1.0
var _nitro_scale: float = 1.0

var _left_press_anim: float = 0.0
var _right_press_anim: float = 0.0
var _brake_press_anim: float = 0.0
var _drift_press_anim: float = 0.0
var _tilt_brake_press_anim: float = 0.0
var _nitro_press_anim: float = 0.0

var _last_drawn_nitro_ratio: float = -1.0
var _last_drawn_boosting: bool = false
var _last_drawn_reverse: bool = false
var _last_drawn_tilt: float = 0.0
var _last_drawn_swipe_flash: bool = false
var _last_brake_caption: String = ""
var _last_drift_caption: String = ""
var _last_tilt_brake_caption: String = ""
var _last_nitro_caption: String = ""
var _last_reverse_caption: String = ""
var _pulse_accum: float = 0.0

var _reverse_idle_sb: StyleBoxFlat = null
var _reverse_active_sb: StyleBoxFlat = null


func _init() -> void:
	layer = 35
	name = "TouchControls"
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	for act in ALL_ACTIONS:
		_owned_actions[act] = false
		_owned_strengths[act] = 0.0
	_sync_from_game_state()
	if not GameState.mobile_controls_changed.is_connected(_on_game_state_controls_changed):
		GameState.mobile_controls_changed.connect(_on_game_state_controls_changed)
	_load_resources()
	_build_ui()
	var vp := get_viewport()
	if vp != null:
		vp.size_changed.connect(_relayout)
	_relayout()
	_apply_mode_visibility()
	_apply_visibility_state()


func _sync_from_game_state() -> void:
	_control_mode = GameState.get_active_mobile_control_mode()
	_tilt_sensitivity = GameState.tilt_sensitivity
	_tilt_zero_offset_deg = GameState.tilt_zero_offset_deg


func _on_game_state_controls_changed() -> void:
	var prev_mode := _control_mode
	_sync_from_game_state()
	if prev_mode != _control_mode:
		release_all_inputs()
		if _car != null and is_instance_valid(_car):
			_car.analog_steer_direct = _touch_visible and is_tilt_mode()
		_apply_mode_visibility()
		_relayout()
		control_mode_changed.emit(_control_mode)
	elif _root_canvas != null:
		_update_tilt_hint()
		_root_canvas.queue_redraw()


func set_control_mode(mode: String) -> void:
	GameState.set_mobile_control_mode(mode)


func get_control_mode() -> String:
	return _control_mode


func is_tilt_mode() -> bool:
	return _control_mode == GameState.CONTROL_MODE_TILT


func get_current_raw_tilt_deg() -> float:
	return _raw_tilt_deg


func get_tilt_steer_value() -> float:
	return _tilt_steer_value


func is_nitro_latched() -> bool:
	return _nitro_latched


func calibrate_tilt_zero() -> float:
	var raw := _sample_raw_tilt_deg()
	if not _has_sensor_sample:
		return NAN
	GameState.set_tilt_zero_offset_deg(raw)
	_filtered_tilt_deg = 0.0
	return GameState.tilt_zero_offset_deg


## For automated verification / desktop testing without physical Android sensors.
func set_simulated_gravity(g: Vector3, enabled: bool = true) -> void:
	_use_sim_gravity = enabled
	_sim_gravity = g


func bind_car(car: ArcadeCar) -> void:
	if _car != null and is_instance_valid(_car) and _car != car:
		_car.analog_steer_direct = false
	_car = car
	_brake_mode_reverse = false
	_nitro_latched = false
	if _car != null and is_instance_valid(_car):
		_car.analog_steer_direct = _touch_visible and is_tilt_mode()
	_sync_car_telemetry()


func set_touch_visible(on: bool) -> void:
	if _touch_visible == on:
		if on and _car != null and is_instance_valid(_car):
			_car.analog_steer_direct = is_tilt_mode()
		return
	_touch_visible = on
	if not on:
		release_all_inputs()
	elif _car != null and is_instance_valid(_car):
		_car.analog_steer_direct = is_tilt_mode()
	_apply_visibility_state()
	visibility_toggled.emit(_touch_visible)


func is_touch_visible() -> bool:
	return _touch_visible


func is_button_pressed(btn_id: String) -> bool:
	match btn_id:
		"left":
			return _left_pressed
		"right":
			return _right_pressed
		"brake":
			return _brake_pressed
		"drift":
			return _drift_pressed
		"nitro":
			return _nitro_pressed or _nitro_latched
		"reverse":
			return _reverse_pressed
	return false


func is_action_owned(action_name: String) -> bool:
	return bool(_owned_actions.get(action_name, false))


func get_button_rect(btn_id: String) -> Rect2:
	match btn_id:
		"left":
			return _left_rect
		"right":
			return _right_rect
		"brake":
			return _tilt_brake_rect if is_tilt_mode() else _brake_rect
		"drift":
			return _drift_rect
		"nitro":
			return _nitro_rect
		"steer_pad":
			return _steer_pad_rect
		"reverse":
			return _reverse_pill_rect
		"reverse_hit":
			return _reverse_hit_rect
	return Rect2()


func release_all_inputs() -> void:
	_active_pointers.clear()
	_left_pressed = false
	_right_pressed = false
	_brake_pressed = false
	_drift_pressed = false
	_nitro_pressed = false
	_reverse_pressed = false
	_brake_mode_reverse = false
	_nitro_latched = false
	_tilt_steer_value = 0.0
	_filtered_tilt_deg = 0.0
	if _car != null and is_instance_valid(_car):
		_car.analog_steer_direct = false
	for act in ALL_ACTIONS:
		_set_action_analog(act, 0.0)
	_update_visual_materials()
	if _root_canvas != null:
		_root_canvas.queue_redraw()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_PAUSED:
			_paused_guard = true
			release_all_inputs()
		NOTIFICATION_UNPAUSED:
			_paused_guard = false
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			release_all_inputs()


func _exit_tree() -> void:
	if GameState.mobile_controls_changed.is_connected(_on_game_state_controls_changed):
		GameState.mobile_controls_changed.disconnect(_on_game_state_controls_changed)
	release_all_inputs()


func _load_resources() -> void:
	_tex_steer_left = _load_tex("icon_steer_left.png")
	_tex_steer_right = _load_tex("icon_steer_right.png")
	_tex_brake_icon = _load_tex("icon_brake.png")
	_tex_drift_icon = _load_tex("icon_drift.png")
	_tex_nitro_icon = _load_tex("icon_nitro.png")

	if ResourceLoader.exists(FROSTED_SHADER_PATH):
		_frosted_shader = load(FROSTED_SHADER_PATH) as Shader
	else:
		push_warning("TouchControls: missing shader %s" % FROSTED_SHADER_PATH)

	_action_label_font = _build_upright_cjk_font()


func _build_upright_cjk_font() -> Font:
	# Clean upright geometric sans-serif matching the design ("刹车", "漂移", "氮气").
	var sys := SystemFont.new()
	sys.font_names = PackedStringArray([
		"PingFang SC",
		"Hiragino Sans GB",
		"Noto Sans CJK SC",
		"Source Han Sans SC",
		"Microsoft YaHei",
		"Droid Sans Fallback",
		"Sans-Serif",
	])
	sys.font_weight = 500
	sys.font_italic = false
	sys.subpixel_positioning = TextServer.SUBPIXEL_POSITIONING_AUTO

	var fb_variation := FontVariation.new()
	if ResourceLoader.exists(FALLBACK_CJK_FONT_PATH):
		fb_variation.base_font = load(FALLBACK_CJK_FONT_PATH) as Font
		# Counter-skew YouSheBiaoTiHei slightly so Web/headless fallback stays upright.
		fb_variation.variation_transform = Transform2D(Vector2(1.0, 0.0), Vector2(0.14, 1.0), Vector2.ZERO)

	var fv := FontVariation.new()
	fv.base_font = sys
	if fb_variation.base_font != null:
		fv.fallbacks = [fb_variation]
	fv.spacing_glyph = 1
	return fv


func _load_tex(filename: String) -> Texture2D:
	var path := TEX_DIR + filename
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	push_warning("TouchControls: missing texture %s" % path)
	return null


func _make_frosted_material(shape_mode: int, accent: Color) -> ShaderMaterial:
	if _frosted_shader == null:
		return null
	var mat := ShaderMaterial.new()
	mat.shader = _frosted_shader
	mat.set_shader_parameter("shape_mode", shape_mode)
	mat.set_shader_parameter("accent_color", accent)
	mat.set_shader_parameter("pressed", 0.0)
	mat.set_shader_parameter("glow_amount", 0.0)
	mat.set_shader_parameter("icon_alpha", 1.0)
	mat.set_shader_parameter("glass_opacity", 1.0)
	return mat


func _build_ui() -> void:
	_reverse_idle_sb = StyleBoxFlat.new()
	_reverse_idle_sb.bg_color = Color(0.04, 0.06, 0.10, 0.44)
	_reverse_idle_sb.border_color = Color(0.72, 0.84, 0.98, 0.26)
	_reverse_idle_sb.set_border_width_all(1)

	_reverse_active_sb = StyleBoxFlat.new()
	_reverse_active_sb.bg_color = Color(0.86, 0.22, 0.14, 0.82)
	_reverse_active_sb.border_color = Color(1.0, 0.72, 0.36, 0.96)
	_reverse_active_sb.set_border_width_all(2)

	_root_canvas = _TouchOverlayCanvas.new(self)
	_root_canvas.name = "TouchOverlayCanvas"
	_root_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root_canvas)

	# Single shared viewport back-buffer copy so all frosted-glass buttons blur the live 3D road once.
	_back_buffer_copy = BackBufferCopy.new()
	_back_buffer_copy.name = "TouchGlassBackBuffer"
	_back_buffer_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	_root_canvas.add_child(_back_buffer_copy)

	_left_mat = _make_frosted_material(1, ACCENT_STEER)
	_right_mat = _make_frosted_material(2, ACCENT_STEER)
	_brake_mat = _make_frosted_material(0, ACCENT_BRAKE)
	_drift_mat = _make_frosted_material(0, ACCENT_DRIFT)
	_tilt_brake_mat = _make_frosted_material(0, ACCENT_BRAKE)
	_nitro_mat = _make_frosted_material(0, ACCENT_NITRO)

	_left_tex = _make_icon_rect("LeftBtn", _tex_steer_left, _left_mat)
	_right_tex = _make_icon_rect("RightBtn", _tex_steer_right, _right_mat)
	_brake_tex = _make_icon_rect("BrakeBtn", _tex_brake_icon, _brake_mat)
	_drift_tex = _make_icon_rect("DriftBtn", _tex_drift_icon, _drift_mat)
	_tilt_brake_tex = _make_icon_rect("TiltBrakeBtn", _tex_brake_icon, _tilt_brake_mat)
	_nitro_tex = _make_icon_rect("NitroBtn", _tex_nitro_icon, _nitro_mat)

	_root_canvas.add_child(_left_tex)
	_root_canvas.add_child(_right_tex)
	_root_canvas.add_child(_tilt_brake_tex)
	_root_canvas.add_child(_brake_tex)
	_root_canvas.add_child(_drift_tex)
	_root_canvas.add_child(_nitro_tex)

	_brake_caption = _make_action_label("BrakeCaption", "刹车")
	_drift_caption = _make_action_label("DriftCaption", "漂移")
	_nitro_caption = _make_action_label("NitroCaption", "氮气")
	_tilt_brake_caption = _make_action_label("TiltBrakeCaption", "刹车")
	_reverse_label = _make_caption("ReverseCaption", "▲ 按住屏幕上缘倒车 · R")
	_tilt_hint_label = _make_caption("TiltHintCaption", "")
	_tilt_hint_label.add_theme_color_override("font_color", Color(0.80, 0.92, 1.0, 0.70))

	_root_canvas.add_child(_brake_caption)
	_root_canvas.add_child(_drift_caption)
	_root_canvas.add_child(_nitro_caption)
	_root_canvas.add_child(_tilt_brake_caption)
	_root_canvas.add_child(_reverse_label)
	_root_canvas.add_child(_tilt_hint_label)


func _make_icon_rect(node_name: String, tex: Texture2D, mat: ShaderMaterial) -> TextureRect:
	var tr := TextureRect.new()
	tr.name = node_name
	tr.texture = tex
	tr.material = mat
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


func _make_action_label(node_name: String, text_val: String) -> Label:
	var lbl := Label.new()
	lbl.name = node_name
	lbl.text = text_val
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _action_label_font != null:
		lbl.add_theme_font_override("font", _action_label_font)
	lbl.add_theme_font_size_override("font_size", 21)
	lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.96))
	lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.55))
	lbl.add_theme_constant_override("shadow_offset_x", 0)
	lbl.add_theme_constant_override("shadow_offset_y", 1)
	lbl.add_theme_constant_override("shadow_outline_size", 3)
	return lbl


func _make_caption(node_name: String, text_val: String) -> Label:
	var lbl := Label.new()
	lbl.name = node_name
	lbl.text = text_val
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lbl.add_theme_font_size_override("font_size", FONT_FALLBACK_SIZE)
	lbl.add_theme_color_override("font_color", Color(0.92, 0.96, 1.0, 0.88))
	lbl.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.72))
	lbl.add_theme_constant_override("shadow_offset_x", 0)
	lbl.add_theme_constant_override("shadow_offset_y", 1)
	return lbl


func _apply_mode_visibility() -> void:
	var tilt := is_tilt_mode()
	if _left_tex != null:
		_left_tex.visible = not tilt
	if _right_tex != null:
		_right_tex.visible = not tilt
	if _brake_tex != null:
		_brake_tex.visible = not tilt
	if _brake_caption != null:
		_brake_caption.visible = not tilt
	if _tilt_brake_tex != null:
		_tilt_brake_tex.visible = tilt
	if _tilt_brake_caption != null:
		_tilt_brake_caption.visible = tilt
	if _drift_tex != null:
		_drift_tex.visible = true
	if _drift_caption != null:
		_drift_caption.visible = true
	if _nitro_tex != null:
		_nitro_tex.visible = true
	if _nitro_caption != null:
		_nitro_caption.visible = true
	_update_tilt_hint()
	_last_brake_caption = ""
	_last_drift_caption = ""
	_last_tilt_brake_caption = ""
	_last_nitro_caption = ""
	_last_reverse_caption = ""
	_sync_car_telemetry()
	_update_visual_materials()
	if _root_canvas != null:
		_root_canvas.queue_redraw()


func _update_tilt_hint() -> void:
	if _tilt_hint_label == null:
		return
	var hint := GameState.web_tilt_hint
	_tilt_hint_label.visible = is_tilt_mode() or not hint.is_empty()
	_tilt_hint_label.text = "自动油门 · 倾斜手机转向 · 上滑氮气" if hint.is_empty() else hint


func _apply_visibility_state() -> void:
	visible = _touch_visible
	if _root_canvas != null:
		_root_canvas.visible = _touch_visible
		_root_canvas.queue_redraw()


func apply_layout_size(size_px: Vector2) -> void:
	_relayout(size_px)


func _relayout(override_size: Vector2 = Vector2.ZERO) -> void:
	if override_size.x > 1.0 and override_size.y > 1.0:
		_vp_size = override_size
	else:
		var vp := get_viewport()
		if vp != null:
			var vs := vp.get_visible_rect().size
			if vs.x > 1.0 and vs.y > 1.0:
				_vp_size = vs

	var w := _vp_size.x
	var h := _vp_size.y
	var s := clampf(minf(w / REF_W, h / REF_H), 0.55, 2.2)
	_ui_scale = s

	# 1. Top-center Reverse strip (unchanged — upper half stays untouched).
	var pill_w := clampf(w * 0.19, 188.0, 248.0)
	var pill_h := clampf(h * 0.036, 24.0, 30.0)
	var pill_y := roundf(142.0 * s)
	_reverse_pill_rect = Rect2((w - pill_w) * 0.5, pill_y, pill_w, pill_h)
	var hit_left := maxf(324.0 * s, w * 0.25)
	var hit_right := minf(w - 224.0 * s, w * 0.75)
	if hit_right - hit_left < pill_w:
		hit_left = (w - pill_w) * 0.5
		hit_right = hit_left + pill_w
	var hit_h := maxf(clampf(h * 0.175, 92.0, 136.0), _reverse_pill_rect.end.y + 8.0)
	_reverse_hit_rect = Rect2(hit_left, 0.0, hit_right - hit_left, hit_h)

	# 2. Bottom-left Steering pair (1:1 aligned to 1344x756 reference):
	#    Left  = (65, 551, 135, 139) -> bottom margin 66, left margin 65
	#    Right = (238, 551, 135, 139) -> gap 38, midpoint X = 219
	_steer_w = roundf(135.0 * s)
	_steer_h = roundf(139.0 * s)
	var steer_margin_l := roundf(65.0 * s)
	var steer_margin_b := roundf(66.0 * s)
	var steer_gap := roundf(38.0 * s)
	var steer_y := h - steer_margin_b - _steer_h
	_left_rect = Rect2(steer_margin_l, steer_y, _steer_w, _steer_h)
	_right_rect = Rect2(steer_margin_l + _steer_w + steer_gap, steer_y, _steer_w, _steer_h)
	_steer_mid_x = (_left_rect.end.x + _right_rect.position.x) * 0.5

	# 3. Bottom-right 3 circular action buttons (1:1 aligned to 1344x756 reference, d = 106):
	#    Brake center = (1053, 651) -> (w - 291*s, h - 105*s)
	#    Drift center = (1109, 527) -> (w - 235*s, h - 229*s)
	#    Nitro center = (1234, 475) -> (w - 110*s, h - 281*s)
	_action_sz = roundf(106.0 * s)
	var half_act := _action_sz * 0.5
	_brake_center = Vector2(roundf(w - 291.0 * s), roundf(h - 105.0 * s))
	_drift_center = Vector2(roundf(w - 235.0 * s), roundf(h - 229.0 * s))
	_nitro_center = Vector2(roundf(w - 110.0 * s), roundf(h - 281.0 * s))
	_brake_rect = Rect2(_brake_center - Vector2(half_act, half_act), Vector2(_action_sz, _action_sz))
	_drift_rect = Rect2(_drift_center - Vector2(half_act, half_act), Vector2(_action_sz, _action_sz))
	_nitro_rect = Rect2(_nitro_center - Vector2(half_act, half_act), Vector2(_action_sz, _action_sz))

	# Generously expanded steering touch zone centered around _steer_mid_x:
	# - Spans from left screen edge (x = 0) well past the Right button
	# - Spans from bottom screen edge (y = h) generously upward into the lower half
	# - Left of _steer_mid_x = Left steer, Right of _steer_mid_x = Right steer
	var right_reach := minf(w * 0.48, maxf(_steer_mid_x * 2.15, _right_rect.end.x + 125.0 * s))
	var max_steer_right := _brake_center.x - _action_sz * 0.72
	right_reach = minf(right_reach, maxf(max_steer_right, _right_rect.end.x + 16.0 * s))
	var steer_top := maxf(_reverse_hit_rect.end.y + 8.0, minf(steer_y - _steer_h * 1.15, h * 0.48))
	_steer_pad_rect = Rect2(0.0, steer_top, right_reach, maxf(h - steer_top, _steer_h))

	# 4. Tilt Mode bottom-left Brake anchor (matches circular frosted glass style & height).
	_tilt_brake_center = Vector2(roundf(110.0 * s), roundf(h - 105.0 * s))
	_tilt_brake_rect = Rect2(_tilt_brake_center - Vector2(half_act, half_act), Vector2(_action_sz, _action_sz))

	# Bottom-center minimal tilt steering bar (Tilt mode only).
	var bar_w := clampf(w * 0.14, 130.0, 188.0)
	var bar_h := 8.0
	_tilt_bar_rect = Rect2((w - bar_w) * 0.5, h - 28.0, bar_w, bar_h)

	_action_label_font_size = maxi(int(roundf(21.5 * s)), 12)
	_caption_font_size = clampi(int(roundf(12.0 * s)), 10, 14)

	_place_frosted_button(_left_tex, _left_mat, _left_rect, s)
	_place_frosted_button(_right_tex, _right_mat, _right_rect, s)
	_place_frosted_button(_brake_tex, _brake_mat, _brake_rect, s)
	_place_frosted_button(_drift_tex, _drift_mat, _drift_rect, s)
	_place_frosted_button(_tilt_brake_tex, _tilt_brake_mat, _tilt_brake_rect, s)
	_place_frosted_button(_nitro_tex, _nitro_mat, _nitro_rect, s)

	# Action captions straddle the bottom rim of each 106px circle (center.y + 42*s, 1:1 with ref).
	var lbl_w := roundf(_action_sz * 1.55)
	var lbl_h := roundf(30.0 * s)
	var lbl_off_y := roundf(42.0 * s)
	_place_action_label(_brake_caption, _brake_center + Vector2(0.0, lbl_off_y), lbl_w, lbl_h)
	_place_action_label(_drift_caption, _drift_center + Vector2(0.0, lbl_off_y), lbl_w, lbl_h)
	_place_action_label(_nitro_caption, _nitro_center + Vector2(0.0, lbl_off_y), lbl_w, lbl_h)
	_place_action_label(_tilt_brake_caption, _tilt_brake_center + Vector2(0.0, lbl_off_y), lbl_w, lbl_h)

	if _reverse_label != null:
		_reverse_label.position = _reverse_pill_rect.position
		_reverse_label.size = _reverse_pill_rect.size
		_reverse_label.add_theme_font_size_override("font_size", clampi(_caption_font_size, 11, 13))
	if _tilt_hint_label != null:
		_tilt_hint_label.position = Vector2(_tilt_bar_rect.position.x - 40.0, _tilt_bar_rect.position.y - 20.0)
		_tilt_hint_label.size = Vector2(_tilt_bar_rect.size.x + 80.0, 16.0)
		_tilt_hint_label.add_theme_font_size_override("font_size", maxi(_caption_font_size - 1, 10))

	if _root_canvas != null:
		_root_canvas.queue_redraw()


func _place_frosted_button(node: TextureRect, mat: ShaderMaterial, rect: Rect2, s: float) -> void:
	if node == null:
		return
	var padded_pos := rect.position - Vector2(SHADER_PAD_PX, SHADER_PAD_PX)
	var padded_sz := rect.size + Vector2(SHADER_PAD_PX * 2.0, SHADER_PAD_PX * 2.0)
	node.position = padded_pos
	node.size = padded_sz
	node.pivot_offset = padded_sz * 0.5
	if mat != null:
		mat.set_shader_parameter("box_size", padded_sz)
		mat.set_shader_parameter("blur_px", clampf(5.5 * s, 3.0, 10.0))


func _place_action_label(lbl: Label, center_pos: Vector2, width_px: float, height_px: float) -> void:
	if lbl == null:
		return
	lbl.position = Vector2(roundf(center_pos.x - width_px * 0.5), roundf(center_pos.y - height_px * 0.5))
	lbl.size = Vector2(width_px, height_px)
	lbl.add_theme_font_size_override("font_size", _action_label_font_size)


## Handles drags & releases ONLY for pointers already captured by TouchControls so slides over HUD never drop.
func _input(event: InputEvent) -> void:
	if not _touch_visible or _paused_guard:
		return
	var tree := get_tree()
	if tree != null and tree.paused:
		return

	if event is InputEventScreenTouch:
		var te := event as InputEventScreenTouch
		if not te.pressed and _active_pointers.has(te.index):
			_handle_pointer_release(te.index)
			_mark_handled()
	elif event is InputEventScreenDrag:
		var de := event as InputEventScreenDrag
		if _active_pointers.has(de.index):
			_handle_pointer_move(de.index, de.position)
			_mark_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if not mb.pressed and _active_pointers.has(MOUSE_POINTER_ID):
			_handle_pointer_release(MOUSE_POINTER_ID)
			_mark_handled()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if mm.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if _active_pointers.has(MOUSE_POINTER_ID):
			_handle_pointer_move(MOUSE_POINTER_ID, mm.position)
			_mark_handled()


## Handles NEW pointer presses AFTER GUI Buttons (Pause/Map/Home/Mode) so HUD buttons always win clicks.
func _unhandled_input(event: InputEvent) -> void:
	if not _touch_visible or _paused_guard:
		return
	var tree := get_tree()
	if tree != null and tree.paused:
		return

	if event is InputEventScreenTouch:
		var te := event as InputEventScreenTouch
		if te.pressed:
			if _handle_pointer_press(te.index, te.position):
				_mark_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			if _handle_pointer_press(MOUSE_POINTER_ID, mb.position):
				_mark_handled()


func _mark_handled() -> void:
	var vp := get_viewport()
	if vp != null:
		vp.set_input_as_handled()


func _handle_pointer_press(pointer_id: int, pos: Vector2) -> bool:
	var hit := _hit_test_press(pos)
	if hit.is_empty():
		return false
	var immediate := hit != "tilt_left_brake" and hit != "tilt_right_drift" and hit != "swipe_only"
	# Direct press on Tilt brake/drift visual anchor feels snappier if immediate.
	if hit == "tilt_left_brake" and pos.distance_to(_tilt_brake_center) <= _action_sz * 0.64:
		immediate = true
	elif hit == "tilt_right_drift" and pos.distance_to(_drift_center) <= _action_sz * 0.64:
		immediate = true

	# Tapping Nitro button while latched cancels latched nitro (or re-fires if holding).
	if hit == "nitro" and _nitro_latched:
		_nitro_latched = false

	_active_pointers[pointer_id] = {
		"role": hit,
		"start_pos": pos,
		"cur_pos": pos,
		"start_time": _elapsed_sec,
		"immediate": immediate,
		"swipe_done": false,
	}
	_recompute_pointer_states()
	return true


func _handle_pointer_move(pointer_id: int, pos: Vector2) -> void:
	var entry: Dictionary = _active_pointers[pointer_id]
	entry["cur_pos"] = pos
	var role := str(entry["role"])

	# NFS17 Swipe Up / Down gesture detection (aligned with tweaks.sb SwipeExpireTime=0.5s).
	var can_swipe := (
		role == "tilt_left_brake"
		or role == "tilt_right_drift"
		or role == "swipe_only"
		or role == "brake"
		or role == "drift"
		or role == "nitro"
	)
	if can_swipe and not bool(entry["swipe_done"]):
		var age := _elapsed_sec - float(entry["start_time"])
		if age <= SWIPE_EXPIRE_SEC:
			var delta_v := pos - (entry["start_pos"] as Vector2)
			var thresh := clampf(_vp_size.y * 0.065, 42.0, 68.0)
			if -delta_v.y >= thresh and -delta_v.y > absf(delta_v.x) * 1.15:
				# Swipe UP -> Latch Nitrous ON (NFS17 core mechanic)!
				entry["swipe_done"] = true
				entry["role"] = "swipe_nitro"
				if _nitro_ratio > 0.015:
					_nitro_latched = true
					_swipe_flash_timer = 0.42
				_active_pointers[pointer_id] = entry
				_recompute_pointer_states()
				return
			elif delta_v.y >= thresh and delta_v.y > absf(delta_v.x) * 1.15 and _nitro_latched:
				# Swipe DOWN -> Cancel latched Nitrous early!
				entry["swipe_done"] = true
				_nitro_latched = false
				if role == "swipe_only":
					entry["role"] = "swipe_nitro"
				_active_pointers[pointer_id] = entry
				_recompute_pointer_states()
				return

	# Button mode continuous slide-between-left-and-right / action cluster hysteresis.
	if not is_tilt_mode() and (role == "left" or role == "right" or role == "brake" or role == "drift" or role == "nitro"):
		var next_btn := _hit_test_button_drag(pos, role)
		if next_btn.is_empty():
			_active_pointers.erase(pointer_id)
		else:
			entry["role"] = next_btn
			_active_pointers[pointer_id] = entry
	else:
		_active_pointers[pointer_id] = entry

	_recompute_pointer_states()


func _handle_pointer_release(pointer_id: int) -> void:
	_active_pointers.erase(pointer_id)
	_recompute_pointer_states()


func _hit_test_action_cluster(pos: Vector2, current_btn: String = "") -> String:
	var base_r := _action_sz * 0.625  # ~66px radius at s=1.0 (forgiving margin around 53px visual rim)
	var hyst := BUTTON_HYSTERESIS_PX * _ui_scale

	var best_role := ""
	var best_dist := INF
	var candidates := [
		["brake", _brake_center, base_r + (hyst if current_btn == "brake" else 0.0)],
		["drift", _drift_center, base_r + (hyst if current_btn == "drift" else 0.0)],
		["nitro", _nitro_center, base_r + (hyst if current_btn == "nitro" else 0.0)],
	]
	for item in candidates:
		var r_name: String = item[0]
		var center: Vector2 = item[1]
		var max_r: float = item[2]
		var dist := pos.distance_to(center)
		if dist <= max_r and dist < best_dist:
			best_dist = dist
			best_role = r_name
	return best_role


func _hit_test_press(pos: Vector2) -> String:
	# 1. Top-edge center Reverse zone (shared by BOTH Tilt & Button modes).
	if _reverse_hit_rect.has_point(pos):
		return "reverse"

	if is_tilt_mode():
		# Bottom-right Nitro button directly clickable in Tilt mode.
		if pos.distance_to(_nitro_center) <= _action_sz * 0.625:
			return "nitro"
		# NFS17 Tilt Mode:
		# - Left half of screen = Brake / Reverse
		# - Right half of screen = Drift (handbrake)
		# - Swipe UP anywhere = Nitrous
		if pos.x < _vp_size.x * 0.5:
			return "tilt_left_brake"
		return "tilt_right_drift"

	# Button Mode:
	# 2. Expanded steering touch zone centered on _steer_mid_x (left of center = left, right = right).
	if _steer_pad_rect.has_point(pos):
		return "left" if pos.x < _steer_mid_x else "right"

	# 3. Bottom-right 3-button thumb arc (Brake / Drift / Nitro) with nearest-center selection.
	var act_hit := _hit_test_action_cluster(pos, "")
	if not act_hit.is_empty():
		return act_hit

	# 4. Right-half open space in Button mode still listens for NFS17 Swipe-Up Nitrous!
	if pos.x >= _vp_size.x * 0.5:
		return "swipe_only"

	return ""


func _hit_test_button_drag(pos: Vector2, current_btn: String) -> String:
	# Steering pointers stay dedicated to Left/Right steering with generous drag hysteresis,
	# flipping seamlessly across _steer_mid_x without ever bleeding into right-side action buttons.
	if current_btn == "left" or current_btn == "right":
		var expand := STEER_DRAG_HYSTERESIS_PX * _ui_scale
		var max_right := minf(_vp_size.x * 0.56, _brake_center.x - _action_sz * 0.70)
		var min_top := _reverse_hit_rect.end.y
		var steer_drag_zone := Rect2(
			0.0,
			maxf(min_top, _steer_pad_rect.position.y - expand),
			minf(_steer_pad_rect.size.x + expand, max_right),
			_vp_size.y - maxf(min_top, _steer_pad_rect.position.y - expand)
		)
		if steer_drag_zone.has_point(pos):
			return "left" if pos.x < _steer_mid_x else "right"
		return ""

	# Right-side action pointers stay within the Brake / Drift / Nitro cluster.
	return _hit_test_action_cluster(pos, current_btn)


func _recompute_pointer_states() -> void:
	var l := false
	var r := false
	var b := false
	var d := false
	var n := false
	var rev := false

	for entry_v in _active_pointers.values():
		var entry: Dictionary = entry_v
		var role := str(entry["role"])
		var immediate := bool(entry["immediate"])
		var age := _elapsed_sec - float(entry["start_time"])
		var dy_up := (entry["start_pos"] as Vector2).y - (entry["cur_pos"] as Vector2).y

		match role:
			"left":
				l = true
			"right":
				r = true
			"brake":
				b = true
			"drift":
				d = true
			"nitro":
				n = true
			"reverse":
				rev = true
			"tilt_left_brake":
				# Brief grace if finger is rapidly flicking upward so swipe-up never blips brakes.
				if immediate or (age >= SWIPE_HOLD_GRACE_SEC and dy_up < SWIPE_PRE_CANCEL_DY_PX):
					b = true
			"tilt_right_drift":
				if immediate or (age >= SWIPE_HOLD_GRACE_SEC and dy_up < SWIPE_PRE_CANCEL_DY_PX):
					d = true

	# NFS17 StopNitroWithBrake: braking or reversing immediately cancels latched nitrous.
	if rev or b:
		_nitro_latched = false

	var brake_just_released := _brake_pressed and not b and not rev
	_left_pressed = l
	_right_pressed = r
	_brake_pressed = b
	_drift_pressed = d
	_nitro_pressed = n
	_reverse_pressed = rev
	if brake_just_released:
		_brake_mode_reverse = false

	if not is_tilt_mode():
		_set_action_analog(ACTION_LEFT, 1.0 if _left_pressed else 0.0)
		_set_action_analog(ACTION_RIGHT, 1.0 if _right_pressed else 0.0)

	var want_nitro := _nitro_pressed or _nitro_latched
	_set_action_analog(ACTION_NITRO, 1.0 if want_nitro else 0.0)
	_update_brake_mapping(0.0)
	_update_visual_materials()
	if _root_canvas != null:
		_root_canvas.queue_redraw()


func _set_action_analog(action_name: String, strength: float) -> void:
	var s := clampf(strength, 0.0, 1.0)
	var want_press := s > 0.004
	var was_owned := bool(_owned_actions.get(action_name, false))
	var prev_s := float(_owned_strengths.get(action_name, 0.0))

	if not want_press:
		if not was_owned:
			return
		_owned_actions[action_name] = false
		_owned_strengths[action_name] = 0.0
		if InputMap.has_action(action_name) and not _is_physical_key_held(action_name):
			Input.action_release(action_name)
		return

	if was_owned and absf(s - prev_s) < 0.004:
		return
	_owned_actions[action_name] = true
	_owned_strengths[action_name] = s
	if not InputMap.has_action(action_name):
		return
	# Never downgrade a physical key press (which is always 1.0).
	if _is_physical_key_held(action_name):
		return
	Input.action_press(action_name, s)


func _is_physical_key_held(action_name: String) -> bool:
	if not InputMap.has_action(action_name):
		return false
	for ev in InputMap.action_get_events(action_name):
		if ev is InputEventKey:
			var ke := ev as InputEventKey
			var pcode := ke.physical_keycode if ke.physical_keycode != KEY_NONE else ke.keycode
			if pcode != KEY_NONE and Input.is_physical_key_pressed(pcode):
				return true
	return false


## Computes raw screen-plane roll angle in degrees from Godot's display-rotated gravity vector:
## - Level landscape: ~0 deg
## - Tilted LEFT (left edge down, steering wheel CCW): negative deg
## - Tilted RIGHT (right edge down, steering wheel CW): positive deg
func _sample_raw_tilt_deg() -> float:
	if not _use_sim_gravity and OS.has_feature("web"):
		_has_sensor_sample = is_finite(GameState.web_tilt_deg)
		return GameState.web_tilt_deg if _has_sensor_sample else 0.0
	var g := _sim_gravity if _use_sim_gravity else Input.get_gravity()
	if not _use_sim_gravity and g.length_squared() < 0.01:
		g = Input.get_accelerometer()
	var g_len := g.length()
	if g_len < 0.25:
		_has_sensor_sample = false
		return 0.0
	_has_sensor_sample = true
	return rad_to_deg(asin(clampf(g.x / g_len, -1.0, 1.0)))


## Exact 4-segment NFS17 AccelerometerControlSteeringInputMap piecewise curve (from tweaks.sb):
## (0.02, 0.00) -> (0.40, 0.25) -> (0.75, 0.50) -> (1.00, 1.00)
static func map_nfs17_tilt_curve(abs_norm: float) -> float:
	var u := clampf(abs_norm, 0.0, 1.0)
	if u <= 0.02:
		return 0.0
	if u <= 0.40:
		return lerpf(0.0, 0.25, (u - 0.02) / 0.38)
	if u <= 0.75:
		return lerpf(0.25, 0.50, (u - 0.40) / 0.35)
	return lerpf(0.50, 1.00, (u - 0.75) / 0.25)


func _update_tilt_steering(delta: float) -> void:
	var tilt_active := is_tilt_mode() and _touch_visible
	if _car != null and is_instance_valid(_car):
		_car.analog_steer_direct = tilt_active
	if not is_tilt_mode():
		_tilt_steer_value = 0.0
		return

	_raw_tilt_deg = _sample_raw_tilt_deg()
	if not _has_sensor_sample:
		_filtered_tilt_deg = move_toward(_filtered_tilt_deg, 0.0, delta * 180.0)
		_tilt_steer_value = 0.0
		_set_action_analog(ACTION_LEFT, 0.0)
		_set_action_analog(ACTION_RIGHT, 0.0)
		return

	var rel_deg := _raw_tilt_deg - _tilt_zero_offset_deg
	var alpha := 1.0 - exp(-delta / TILT_FILTER_TAU_SEC)
	_filtered_tilt_deg = lerpf(_filtered_tilt_deg, rel_deg, alpha)

	var abs_norm := clampf(absf(_filtered_tilt_deg) / NFS17_MAX_ACCEL_ANGLE_DEG, 0.0, 1.0)
	var scaled := clampf(abs_norm * clampf(_tilt_sensitivity, 0.5, 1.5), 0.0, 1.0)
	var mapped := map_nfs17_tilt_curve(scaled)
	# Negative tilt_deg (left edge down) => positive steer (+drive_left).
	_tilt_steer_value = -signf(_filtered_tilt_deg) * mapped

	if _tilt_steer_value > 0.004:
		_set_action_analog(ACTION_LEFT, _tilt_steer_value)
		_set_action_analog(ACTION_RIGHT, 0.0)
	elif _tilt_steer_value < -0.004:
		_set_action_analog(ACTION_LEFT, 0.0)
		_set_action_analog(ACTION_RIGHT, -_tilt_steer_value)
	else:
		_set_action_analog(ACTION_LEFT, 0.0)
		_set_action_analog(ACTION_RIGHT, 0.0)


func _process(delta: float) -> void:
	var tree := get_tree()
	if tree != null and tree.paused:
		if not _paused_guard:
			_paused_guard = true
			release_all_inputs()
		return
	_paused_guard = false

	if not _touch_visible:
		return

	_elapsed_sec += delta
	_pulse_time += delta
	if _swipe_flash_timer > 0.0:
		_swipe_flash_timer = maxf(0.0, _swipe_flash_timer - delta)

	# Re-evaluate pending Tilt-mode left/right pointers once the swipe grace elapses.
	if not _active_pointers.is_empty():
		var need_recompute := false
		for entry_v in _active_pointers.values():
			var entry: Dictionary = entry_v
			var role := str(entry["role"])
			if (role == "tilt_left_brake" or role == "tilt_right_drift") and not bool(entry["immediate"]):
				if (_elapsed_sec - float(entry["start_time"])) >= SWIPE_HOLD_GRACE_SEC:
					entry["immediate"] = true
					need_recompute = true
		if need_recompute:
			_recompute_pointer_states()

	var prev_nitro := _nitro_ratio
	var prev_boost := _is_boosting_visual
	var prev_rev := _brake_mode_reverse
	_update_tilt_steering(delta)
	_sync_car_telemetry()

	# Auto-release latched nitro when tank empties.
	if _nitro_latched and _nitro_ratio <= 0.008:
		_nitro_latched = false
	_set_action_analog(ACTION_NITRO, 1.0 if (_nitro_pressed or _nitro_latched) else 0.0)

	_update_brake_mapping(delta)
	_update_visual_animations(delta)
	_update_visual_materials()

	var nitro_changed := absf(_nitro_ratio - _last_drawn_nitro_ratio) > 0.004 or absf(_nitro_ratio - prev_nitro) > 0.004
	var tilt_changed := is_tilt_mode() and absf(_tilt_steer_value - _last_drawn_tilt) > 0.015
	var flash_now := _swipe_flash_timer > 0.0
	var state_changed := (
		(_is_boosting_visual != _last_drawn_boosting)
		or (_is_boosting_visual != prev_boost)
		or (_brake_mode_reverse != _last_drawn_reverse)
		or (_brake_mode_reverse != prev_rev)
		or (flash_now != _last_drawn_swipe_flash)
		or flash_now
	)
	var needs_pulse := (_nitro_ratio >= 0.98) or ((_nitro_pressed or _nitro_latched or _is_boosting_visual) and _nitro_ratio > 0.015)
	var pulse_due := false
	if needs_pulse:
		_pulse_accum += delta
		if _pulse_accum >= 0.033:
			_pulse_accum = 0.0
			pulse_due = true
	else:
		_pulse_accum = 0.0

	if _root_canvas != null and (nitro_changed or tilt_changed or state_changed or pulse_due):
		_last_drawn_nitro_ratio = _nitro_ratio
		_last_drawn_boosting = _is_boosting_visual
		_last_drawn_reverse = _brake_mode_reverse
		_last_drawn_tilt = _tilt_steer_value
		_last_drawn_swipe_flash = flash_now
		_root_canvas.queue_redraw()


func _sync_car_telemetry() -> void:
	var rev_txt := "▲ 点击屏幕上缘倒车 · R"
	var in_reverse := _reverse_pressed

	if _car != null and is_instance_valid(_car):
		_nitro_ratio = clampf(_car.nitro_amount, 0.0, 1.0)
		_is_boosting_visual = _car.is_boosting
		if _reverse_pressed or _car.current_gear == -1:
			in_reverse = true
	else:
		_nitro_ratio = 0.0
		_is_boosting_visual = false

	if in_reverse:
		rev_txt = "◀ 倒车中 · R ▶"

	if _brake_caption != null and _last_brake_caption != "刹车":
		_last_brake_caption = "刹车"
		_brake_caption.text = "刹车"
	if _drift_caption != null and _last_drift_caption != "漂移":
		_last_drift_caption = "漂移"
		_drift_caption.text = "漂移"
	if _nitro_caption != null and _last_nitro_caption != "氮气":
		_last_nitro_caption = "氮气"
		_nitro_caption.text = "氮气"
	if _tilt_brake_caption != null and _last_tilt_brake_caption != "刹车":
		_last_tilt_brake_caption = "刹车"
		_tilt_brake_caption.text = "刹车"
	if _reverse_label != null and rev_txt != _last_reverse_caption:
		_last_reverse_caption = rev_txt
		_reverse_label.text = rev_txt


func _update_brake_mapping(_delta: float) -> void:
	# 1. Dedicated Top-Edge Reverse strip always wins: pure strong brake -> seamless R gear!
	if _reverse_pressed:
		_brake_mode_reverse = true
		_set_action_analog(ACTION_DRIFT, 0.0)
		_set_action_analog(ACTION_BRAKE, 1.0)
		return

	# 2. Explicit NFS17 split in BOTH Tilt Mode and Button Mode:
	#    - Brake button / left-screen hold -> pure ACTION_BRAKE (brakes cleanly & enters R when stopped)
	#    - Drift button / right-screen hold -> pure ACTION_DRIFT (handbrake / drift initiation)
	var want_brake := _brake_pressed
	var want_drift := _drift_pressed and not want_brake
	if want_brake and _car != null and is_instance_valid(_car):
		var speed_si := _car.displayed_kmh / 3.6
		_brake_mode_reverse = (_car.current_gear == -1 or speed_si < REVERSE_ENTER_SPEED_SI)
	else:
		_brake_mode_reverse = false

	_set_action_analog(ACTION_BRAKE, 1.0 if want_brake else 0.0)
	_set_action_analog(ACTION_DRIFT, 1.0 if want_drift else 0.0)


func _update_visual_animations(delta: float) -> void:
	var spd := minf(delta * 20.0, 1.0)
	var nitro_lit := _nitro_pressed or _nitro_latched

	_left_scale = lerpf(_left_scale, PRESS_SCALE if _left_pressed else RELEASE_SCALE, spd)
	_right_scale = lerpf(_right_scale, PRESS_SCALE if _right_pressed else RELEASE_SCALE, spd)
	_brake_scale = lerpf(_brake_scale, PRESS_SCALE if _brake_pressed else RELEASE_SCALE, spd)
	_drift_scale = lerpf(_drift_scale, PRESS_SCALE if _drift_pressed else RELEASE_SCALE, spd)
	_tilt_brake_scale = lerpf(_tilt_brake_scale, PRESS_SCALE if _brake_pressed else RELEASE_SCALE, spd)
	_nitro_scale = lerpf(_nitro_scale, PRESS_SCALE if nitro_lit else RELEASE_SCALE, spd)

	_left_press_anim = lerpf(_left_press_anim, 1.0 if _left_pressed else 0.0, spd)
	_right_press_anim = lerpf(_right_press_anim, 1.0 if _right_pressed else 0.0, spd)
	_brake_press_anim = lerpf(_brake_press_anim, 1.0 if _brake_pressed else 0.0, spd)
	_drift_press_anim = lerpf(_drift_press_anim, 1.0 if _drift_pressed else 0.0, spd)
	_tilt_brake_press_anim = lerpf(_tilt_brake_press_anim, 1.0 if _brake_pressed else 0.0, spd)
	_nitro_press_anim = lerpf(_nitro_press_anim, 1.0 if nitro_lit else 0.0, spd)

	if _left_tex != null:
		_left_tex.scale = Vector2.ONE * _left_scale
	if _right_tex != null:
		_right_tex.scale = Vector2.ONE * _right_scale
	if _brake_tex != null:
		_brake_tex.scale = Vector2.ONE * _brake_scale
	if _drift_tex != null:
		_drift_tex.scale = Vector2.ONE * _drift_scale
	if _tilt_brake_tex != null:
		_tilt_brake_tex.scale = Vector2.ONE * _tilt_brake_scale
	if _nitro_tex != null:
		_nitro_tex.scale = Vector2.ONE * _nitro_scale


func _update_visual_materials() -> void:
	if _left_mat != null:
		_left_mat.set_shader_parameter("pressed", _left_press_anim)
	if _right_mat != null:
		_right_mat.set_shader_parameter("pressed", _right_press_anim)
	if _brake_mat != null:
		_brake_mat.set_shader_parameter("pressed", _brake_press_anim)
		_brake_mat.set_shader_parameter("glow_amount", 0.35 if _brake_mode_reverse else 0.0)
	if _tilt_brake_mat != null:
		_tilt_brake_mat.set_shader_parameter("pressed", _tilt_brake_press_anim)
		_tilt_brake_mat.set_shader_parameter("glow_amount", 0.35 if _brake_mode_reverse else 0.0)
	if _drift_mat != null:
		_drift_mat.set_shader_parameter("pressed", _drift_press_anim)

	var has_nitro := _nitro_ratio > 0.015
	var nitro_active := (_nitro_pressed or _nitro_latched or _is_boosting_visual) and has_nitro
	if _nitro_mat != null:
		var pulse := 0.5 + 0.5 * sin(_pulse_time * 5.2)
		var nitro_glow := 0.0
		if nitro_active:
			nitro_glow = 0.72 + 0.18 * pulse
		elif _nitro_ratio >= 0.98:
			nitro_glow = 0.24 + 0.14 * pulse
		_nitro_mat.set_shader_parameter("pressed", _nitro_press_anim if has_nitro else _nitro_press_anim * 0.45)
		_nitro_mat.set_shader_parameter("glow_amount", nitro_glow)
		_nitro_mat.set_shader_parameter("accent_color", ACCENT_NITRO_BOOST if nitro_active else ACCENT_NITRO)
		_nitro_mat.set_shader_parameter("icon_alpha", 1.0 if has_nitro else 0.86)


func _draw_overlay(canvas: Control) -> void:
	var tilt := is_tilt_mode()

	# 0. Top-Edge Reverse pill (upper half — kept identical).
	var rev_active := _reverse_pressed or (_car != null and is_instance_valid(_car) and _car.current_gear == -1)
	if rev_active:
		canvas.draw_rect(Rect2(_reverse_hit_rect.position.x, 0.0, _reverse_hit_rect.size.x, 5.0), Color(1.0, 0.30, 0.18, 0.85))
		if _reverse_active_sb != null:
			canvas.draw_style_box(_reverse_active_sb, _reverse_pill_rect)
	elif _reverse_idle_sb != null:
		canvas.draw_style_box(_reverse_idle_sb, _reverse_pill_rect)

	# 1. Tilt Mode minimal live steering bar at bottom-center.
	if tilt:
		canvas.draw_rect(_tilt_bar_rect, Color(0.03, 0.05, 0.09, 0.54))
		var bar_mid_x := _tilt_bar_rect.position.x + _tilt_bar_rect.size.x * 0.5
		var bar_mid_y := _tilt_bar_rect.position.y + _tilt_bar_rect.size.y * 0.5
		canvas.draw_line(
			Vector2(bar_mid_x, _tilt_bar_rect.position.y - 3.0),
			Vector2(bar_mid_x, _tilt_bar_rect.end.y + 3.0),
			Color(0.85, 0.94, 1.0, 0.55),
			1.5,
			true
		)
		var half_w := _tilt_bar_rect.size.x * 0.48
		var offset_x := clampf(-_tilt_steer_value, -1.0, 1.0) * half_w
		if absf(offset_x) > 1.5:
			var fill_x := minf(bar_mid_x, bar_mid_x + offset_x)
			var fill_w := absf(offset_x)
			var bar_col := Color(0.24, 0.90, 1.0, 0.88) if not _drift_pressed else Color(1.0, 0.72, 0.20, 0.94)
			canvas.draw_rect(Rect2(fill_x, _tilt_bar_rect.position.y + 1.0, fill_w, _tilt_bar_rect.size.y - 2.0), bar_col)
		canvas.draw_circle(Vector2(bar_mid_x + offset_x, bar_mid_y), 5.0, Color(1.0, 1.0, 1.0, 0.95))

	# 2. Subtle swipe-up burst ring visual feedback around Nitro button when triggered by swipe.
	if _swipe_flash_timer > 0.0:
		var t_flash := clampf(_swipe_flash_timer / 0.42, 0.0, 1.0)
		var ring_r := _action_sz * 0.52 * (1.04 + (1.0 - t_flash) * 0.34)
		canvas.draw_arc(_nitro_center, ring_r, 0.0, TAU, 48, Color(0.38, 0.94, 1.0, t_flash * 0.82), 4.0 * t_flash + 1.0, true)


class _TouchOverlayCanvas:
	extends Control

	var _owner_layer: TouchControls = null

	func _init(owner_layer: TouchControls) -> void:
		_owner_layer = owner_layer

	func _draw() -> void:
		if _owner_layer != null:
			_owner_layer._draw_overlay(self)
