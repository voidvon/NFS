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
##    - Bottom-left continuous Left/Right steering pad.
##    - Bottom-right Brake/Drift + Nitro buttons, plus Right-half Swipe UP for Nitrous.
##    - Touch/hold TOP-EDGE center strip to Brake & Reverse directly.

signal visibility_toggled(shown: bool)
signal control_mode_changed(mode: String)

const TEX_DIR := "res://assets/ui/touch/"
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
const DRIFT_HIGH_SPEED_SI := 8.0
const REVERSE_ENTER_SPEED_SI := 4.5
const STRAIGHT_HARD_BRAKE_SEC := 0.45
const PRESS_SCALE := 0.92
const RELEASE_SCALE := 1.0
const BUTTON_HYSTERESIS_PX := 26.0
const STEER_PAD_PAD_PX := 18.0
const FONT_FALLBACK_SIZE := 12

# Aligned 1:1 with NFS17 (《极品飞车 17》) libapp.so + published/tweaks/tweaks.sb + cars/configs/*.config:
# - tweaks.sb: MaxAccelerometerSteeringAngle = 50.0 deg
# - tweaks.sb: AccelerometerControlSteeringInputMap = (0.02,0) -> (0.40,0.25) -> (0.75,0.50) -> (1.0,1.0)
# - libapp.so (0x24a012..0x24a01c): SensitivityAccelerometer in [0.75, 1.25], default 1.00 (scaled before InputMap)
# - libapp.so (0x110df0) + cars/configs/*.config: wheel_angle = steer_input * MaxSteeringAngle (25..30 deg, avg 27.0 deg)
# - libapp.so (0x398400): 1-sample direct angle (only 12ms micro-filter for MEMS jitter; bypasses keyboard ramp-in)
# - tweaks.sb: SwipeExpireTime = 0.5s, SwipeDistanceThreshold ~= 6.5% viewport height
const NFS17_MAX_ACCEL_ANGLE_DEG := 50.0
const NFS17_CAR_MAX_WHEEL_ANGLE_DEG := 27.0
const TILT_FILTER_TAU_SEC := 0.012
const SWIPE_EXPIRE_SEC := 0.50
const SWIPE_HOLD_GRACE_SEC := 0.060
const SWIPE_PRE_CANCEL_DY_PX := 14.0

var _car: ArcadeCar = null
var _touch_visible: bool = true
var _paused_guard: bool = false
var _control_mode: String = GameState.CONTROL_MODE_BUTTONS
var _tilt_sensitivity: float = 1.0
var _tilt_zero_offset_deg: float = 0.0

# Pointer tracking:
# pointer_id -> {
#   "role": String ("left"|"right"|"brake"|"nitro"|"reverse"|"tilt_left_brake"|"tilt_right_drift"|"swipe_nitro"|"swipe_only"),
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
var _brake_held_time: float = 0.0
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
var _steer_sz: float = 120.0
var _nitro_sz: float = 132.0
var _brake_sz: float = 110.0
var _left_rect: Rect2 = Rect2()
var _right_rect: Rect2 = Rect2()
var _steer_pad_rect: Rect2 = Rect2()
var _steer_mid_x: float = 0.0
var _brake_rect: Rect2 = Rect2()
var _tilt_brake_rect: Rect2 = Rect2()
var _nitro_rect: Rect2 = Rect2()
var _reverse_pill_rect: Rect2 = Rect2()
var _reverse_hit_rect: Rect2 = Rect2()
var _tilt_bar_rect: Rect2 = Rect2()
var _brake_center: Vector2 = Vector2.ZERO
var _tilt_brake_center: Vector2 = Vector2.ZERO
var _nitro_center: Vector2 = Vector2.ZERO
var _brake_label_pos: Vector2 = Vector2.ZERO
var _tilt_brake_label_pos: Vector2 = Vector2.ZERO
var _nitro_label_pos: Vector2 = Vector2.ZERO
var _caption_font_size: int = 12

# Nodes & textures
var _root_canvas: _TouchOverlayCanvas = null
var _left_tex: TextureRect = null
var _right_tex: TextureRect = null
var _brake_tex: TextureRect = null
var _tilt_brake_tex: TextureRect = null
var _nitro_tex: TextureRect = null
var _nitro_halo_tex: TextureRect = null
var _brake_caption: Label = null
var _tilt_brake_caption: Label = null
var _nitro_caption: Label = null
var _reverse_label: Label = null
var _tilt_hint_label: Label = null

var _tex_left_idle: Texture2D = null
var _tex_left_pressed: Texture2D = null
var _tex_right_idle: Texture2D = null
var _tex_right_pressed: Texture2D = null
var _tex_brake_idle: Texture2D = null
var _tex_brake_pressed: Texture2D = null
var _tex_nitro_idle: Texture2D = null
var _tex_nitro_pressed: Texture2D = null
var _tex_ring_glow: Texture2D = null

var _left_scale: float = 1.0
var _right_scale: float = 1.0
var _brake_scale: float = 1.0
var _tilt_brake_scale: float = 1.0
var _nitro_scale: float = 1.0

var _last_drawn_nitro_ratio: float = -1.0
var _last_drawn_boosting: bool = false
var _last_drawn_reverse: bool = false
var _last_drawn_tilt: float = 0.0
var _last_drawn_swipe_flash: bool = false
var _last_brake_caption: String = ""
var _last_tilt_brake_caption: String = ""
var _last_reverse_caption: String = ""
var _pulse_accum: float = 0.0

var _pad_sb: StyleBoxFlat = null
var _left_active_sb: StyleBoxFlat = null
var _right_active_sb: StyleBoxFlat = null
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
	_load_textures()
	_build_ui()
	var vp := get_viewport()
	if vp != null:
		vp.size_changed.connect(_relayout)
	_relayout()
	_apply_mode_visibility()
	_apply_visibility_state()


func _sync_from_game_state() -> void:
	_control_mode = GameState.mobile_control_mode
	_tilt_sensitivity = GameState.tilt_sensitivity
	_tilt_zero_offset_deg = GameState.tilt_zero_offset_deg


func _on_game_state_controls_changed() -> void:
	var prev_mode := _control_mode
	_sync_from_game_state()
	if prev_mode != _control_mode:
		release_all_inputs()
		_apply_mode_visibility()
		_relayout()
		control_mode_changed.emit(_control_mode)
	elif _root_canvas != null:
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
	_brake_held_time = 0.0
	_brake_mode_reverse = false
	_nitro_latched = false
	if _car != null and is_instance_valid(_car):
		_car.analog_steer_direct = _touch_visible and is_tilt_mode()
	_sync_car_telemetry()


func set_touch_visible(on: bool) -> void:
	if _touch_visible == on:
		return
	_touch_visible = on
	if not on:
		release_all_inputs()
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
			return _brake_rect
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
	_brake_held_time = 0.0
	_brake_mode_reverse = false
	_nitro_latched = false
	_tilt_steer_value = 0.0
	_filtered_tilt_deg = 0.0
	if _car != null and is_instance_valid(_car):
		_car.analog_steer_direct = false
	for act in ALL_ACTIONS:
		_set_action_analog(act, 0.0)
	_update_visual_textures()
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


func _load_textures() -> void:
	_tex_left_idle = _load_tex("btn_left.png")
	_tex_left_pressed = _load_tex("btn_left_pressed.png")
	_tex_right_idle = _load_tex("btn_right.png")
	_tex_right_pressed = _load_tex("btn_right_pressed.png")
	_tex_brake_idle = _load_tex("btn_brake.png")
	_tex_brake_pressed = _load_tex("btn_brake_pressed.png")
	_tex_nitro_idle = _load_tex("btn_nitro.png")
	_tex_nitro_pressed = _load_tex("btn_nitro_pressed.png")
	_tex_ring_glow = _load_tex("ring_glow.png")


func _load_tex(filename: String) -> Texture2D:
	var path := TEX_DIR + filename
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	push_warning("TouchControls: missing texture %s" % path)
	return null


func _build_ui() -> void:
	_pad_sb = StyleBoxFlat.new()
	_pad_sb.bg_color = Color(0.03, 0.05, 0.09, 0.34)
	_pad_sb.border_color = Color(0.70, 0.86, 1.0, 0.18)
	_pad_sb.set_border_width_all(1)

	_left_active_sb = StyleBoxFlat.new()
	_left_active_sb.bg_color = Color(0.14, 0.78, 1.0, 0.22)
	_left_active_sb.border_color = Color(0.38, 0.92, 1.0, 0.62)
	_left_active_sb.set_border_width_all(2)

	_right_active_sb = StyleBoxFlat.new()
	_right_active_sb.bg_color = Color(0.14, 0.78, 1.0, 0.22)
	_right_active_sb.border_color = Color(0.38, 0.92, 1.0, 0.62)
	_right_active_sb.set_border_width_all(2)

	_reverse_idle_sb = StyleBoxFlat.new()
	_reverse_idle_sb.bg_color = Color(0.04, 0.06, 0.10, 0.44)
	_reverse_idle_sb.border_color = Color(0.72, 0.84, 0.98, 0.26)
	_reverse_idle_sb.set_border_width_all(1)
	_reverse_idle_sb.set_corner_radius_all(14)

	_reverse_active_sb = StyleBoxFlat.new()
	_reverse_active_sb.bg_color = Color(0.86, 0.22, 0.14, 0.82)
	_reverse_active_sb.border_color = Color(1.0, 0.72, 0.36, 0.96)
	_reverse_active_sb.set_border_width_all(2)
	_reverse_active_sb.set_corner_radius_all(14)

	_root_canvas = _TouchOverlayCanvas.new(self)
	_root_canvas.name = "TouchOverlayCanvas"
	_root_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root_canvas)

	_nitro_halo_tex = _make_icon_rect("NitroHalo", _tex_ring_glow)
	_nitro_halo_tex.modulate = Color(0.25, 0.92, 1.0, 0.0)
	_root_canvas.add_child(_nitro_halo_tex)

	_left_tex = _make_icon_rect("LeftBtn", _tex_left_idle)
	_right_tex = _make_icon_rect("RightBtn", _tex_right_idle)
	_brake_tex = _make_icon_rect("BrakeBtn", _tex_brake_idle)
	_tilt_brake_tex = _make_icon_rect("TiltBrakeBtn", _tex_brake_idle)
	_nitro_tex = _make_icon_rect("NitroBtn", _tex_nitro_idle)
	_root_canvas.add_child(_left_tex)
	_root_canvas.add_child(_right_tex)
	_root_canvas.add_child(_brake_tex)
	_root_canvas.add_child(_tilt_brake_tex)
	_root_canvas.add_child(_nitro_tex)

	_brake_caption = _make_caption("BrakeCaption", "刹车 / 漂移")
	_tilt_brake_caption = _make_caption("TiltBrakeCaption", "按住左屏 · 刹车")
	_nitro_caption = _make_caption("NitroCaption", "氮气 / 上滑")
	_reverse_label = _make_caption("ReverseCaption", "▲ 按住屏幕上缘倒车 · R")
	_tilt_hint_label = _make_caption("TiltHintCaption", "倾斜手机转向 · 上滑氮气")
	_tilt_hint_label.add_theme_color_override("font_color", Color(0.80, 0.92, 1.0, 0.70))
	_root_canvas.add_child(_brake_caption)
	_root_canvas.add_child(_tilt_brake_caption)
	_root_canvas.add_child(_nitro_caption)
	_root_canvas.add_child(_reverse_label)
	_root_canvas.add_child(_tilt_hint_label)


func _make_icon_rect(node_name: String, tex: Texture2D) -> TextureRect:
	var tr := TextureRect.new()
	tr.name = node_name
	tr.texture = tex
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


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
	if _tilt_brake_tex != null:
		_tilt_brake_tex.visible = tilt
	if _tilt_brake_caption != null:
		_tilt_brake_caption.visible = tilt
	if _tilt_hint_label != null:
		_tilt_hint_label.visible = tilt
	_last_brake_caption = ""
	_last_tilt_brake_caption = ""
	_last_reverse_caption = ""
	_sync_car_telemetry()
	_update_visual_textures()
	if _root_canvas != null:
		_root_canvas.queue_redraw()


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

	_steer_sz = clampf(minf(h * 0.165, w * 0.110), 68.0, 140.0)
	_nitro_sz = clampf(minf(h * 0.175, w * 0.115), 72.0, 148.0)
	_brake_sz = roundf(_nitro_sz * 0.84)

	var margin_l := clampf(w * 0.024, 16.0, 36.0)
	var margin_r := clampf(w * 0.024, 16.0, 36.0)
	var margin_b := clampf(h * 0.052, 24.0, 44.0)
	var gap_lr := clampf(_steer_sz * 0.16, 12.0, 22.0)
	var gap_rb := clampf(_nitro_sz * 0.22, 16.0, 32.0)
	var nitro_lift := clampf(h * 0.064, 22.0, 50.0)
	var caption_h := clampf(h * 0.032, 14.0, 20.0)
	_caption_font_size = clampi(int(roundf(_nitro_sz * 0.095)), 10, 13)

	# Bottom-left steering pair (Button mode).
	var steer_y := h - margin_b - _steer_sz
	_left_rect = Rect2(margin_l, steer_y, _steer_sz, _steer_sz)
	_right_rect = Rect2(margin_l + _steer_sz + gap_lr, steer_y, _steer_sz, _steer_sz)
	_steer_mid_x = (_left_rect.end.x + _right_rect.position.x) * 0.5
	var pad_pad := clampf(_steer_sz * 0.14, 10.0, STEER_PAD_PAD_PX)
	_steer_pad_rect = Rect2(
		_left_rect.position.x - pad_pad,
		_left_rect.position.y - pad_pad,
		_right_rect.end.x - _left_rect.position.x + pad_pad * 2.0,
		_steer_sz + pad_pad * 2.0
	)
	if _pad_sb != null:
		_pad_sb.set_corner_radius_all(int(clampf(_steer_sz * 0.24, 14.0, 26.0)))
	var half_pad_r := int(clampf(_steer_sz * 0.20, 12.0, 22.0))
	if _left_active_sb != null:
		_left_active_sb.set_corner_radius_all(half_pad_r)
	if _right_active_sb != null:
		_right_active_sb.set_corner_radius_all(half_pad_r)

	# Bottom-left Brake visual anchor (Tilt mode — touching anywhere on left half lights this up).
	var tilt_brake_x := margin_l + clampf(w * 0.012, 8.0, 22.0)
	var tilt_brake_y := h - margin_b - _brake_sz
	_tilt_brake_rect = Rect2(tilt_brake_x, tilt_brake_y, _brake_sz, _brake_sz)
	_tilt_brake_center = _tilt_brake_rect.get_center()
	_tilt_brake_label_pos = Vector2(_tilt_brake_center.x - _brake_sz * 0.78, _tilt_brake_center.y + _brake_sz * 0.48 + 4.0)

	# Bottom-right thumb arc: Nitro raised on far right, Brake/Drift slightly left & lower.
	var nitro_x := w - margin_r - _nitro_sz
	var nitro_y := h - margin_b - _nitro_sz - nitro_lift
	_nitro_rect = Rect2(nitro_x, nitro_y, _nitro_sz, _nitro_sz)
	_nitro_center = _nitro_rect.get_center()

	var brake_x := nitro_x - gap_rb - _brake_sz
	var brake_y := h - margin_b - _brake_sz
	_brake_rect = Rect2(brake_x, brake_y, _brake_sz, _brake_sz)
	_brake_center = _brake_rect.get_center()

	_brake_label_pos = Vector2(_brake_center.x - _brake_sz * 0.75, _brake_center.y + _brake_sz * 0.48 + 4.0)
	_nitro_label_pos = Vector2(_nitro_center.x - _nitro_sz * 0.65, _nitro_center.y + _nitro_sz * 0.54 + 4.0)

	# Top-edge center Reverse strip (clear of TopLeftPanel and TopRightBox).
	var pill_w := clampf(w * 0.22, 204.0, 276.0)
	var pill_h := clampf(h * 0.040, 26.0, 32.0)
	_reverse_pill_rect = Rect2((w - pill_w) * 0.5, 8.0, pill_w, pill_h)
	# Generous upper-center touch band (allows tapping top edge or upper-center HUD area to reverse).
	var hit_left := maxf(324.0, w * 0.25)
	var hit_right := minf(w - 224.0, w * 0.75)
	if hit_right - hit_left < pill_w:
		hit_left = (w - pill_w) * 0.5
		hit_right = hit_left + pill_w
	var hit_h := clampf(h * 0.175, 92.0, 136.0)
	_reverse_hit_rect = Rect2(hit_left, 0.0, hit_right - hit_left, hit_h)

	# Bottom-center minimal tilt steering bar (Tilt mode only).
	var bar_w := clampf(w * 0.14, 130.0, 188.0)
	var bar_h := 8.0
	_tilt_bar_rect = Rect2((w - bar_w) * 0.5, h - 28.0, bar_w, bar_h)

	_place_rect_node(_left_tex, _left_rect)
	_place_rect_node(_right_tex, _right_rect)
	_place_rect_node(_brake_tex, _brake_rect)
	_place_rect_node(_tilt_brake_tex, _tilt_brake_rect)
	_place_rect_node(_nitro_tex, _nitro_rect)

	var halo_sz := _nitro_sz * 1.38
	var halo_rect := Rect2(
		_nitro_center.x - halo_sz * 0.5,
		_nitro_center.y - halo_sz * 0.5,
		halo_sz,
		halo_sz
	)
	_place_rect_node(_nitro_halo_tex, halo_rect)

	if _brake_caption != null:
		_brake_caption.position = _brake_label_pos
		_brake_caption.size = Vector2(_brake_sz * 1.50, caption_h)
		_brake_caption.add_theme_font_size_override("font_size", _caption_font_size)
	if _tilt_brake_caption != null:
		_tilt_brake_caption.position = _tilt_brake_label_pos
		_tilt_brake_caption.size = Vector2(_brake_sz * 1.56, caption_h)
		_tilt_brake_caption.add_theme_font_size_override("font_size", _caption_font_size)
	if _nitro_caption != null:
		_nitro_caption.position = _nitro_label_pos
		_nitro_caption.size = Vector2(_nitro_sz * 1.30, caption_h)
		_nitro_caption.add_theme_font_size_override("font_size", _caption_font_size)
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


func _place_rect_node(node: Control, rect: Rect2) -> void:
	if node == null:
		return
	node.position = rect.position
	node.size = rect.size
	node.pivot_offset = rect.size * 0.5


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
	# Direct press on bottom-left brake icon or bottom-right drift icon feels snappier if immediate.
	if hit == "tilt_left_brake" and pos.distance_to(_tilt_brake_center) <= _brake_sz * 0.62:
		immediate = true
	elif hit == "tilt_right_drift" and pos.distance_to(_brake_center) <= _brake_sz * 0.62:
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

	# Button mode continuous slide-between-left-and-right / hysteresis.
	if not is_tilt_mode() and (role == "left" or role == "right" or role == "brake" or role == "nitro"):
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


func _hit_test_press(pos: Vector2) -> String:
	# 1. Top-edge center Reverse zone (shared by BOTH Tilt & Button modes).
	if _reverse_hit_rect.has_point(pos):
		return "reverse"

	# 2. Bottom-right Nitro button (always directly clickable in both modes).
	var nitro_r := _nitro_sz * 0.56 + 6.0
	if pos.distance_to(_nitro_center) <= nitro_r:
		return "nitro"

	if is_tilt_mode():
		# NFS17 Tilt Mode:
		# - Left half of screen = Brake / Reverse
		# - Right half of screen = Drift (handbrake)
		# - Swipe UP anywhere = Nitrous
		if pos.x < _vp_size.x * 0.5:
			return "tilt_left_brake"
		return "tilt_right_drift"

	# Button Mode:
	if _steer_pad_rect.has_point(pos):
		return "left" if pos.x < _steer_mid_x else "right"

	var brake_r := _brake_sz * 0.58 + 6.0
	if pos.distance_to(_brake_center) <= brake_r:
		return "brake"

	# Right-half open space in Button mode still listens for NFS17 Swipe-Up Nitrous!
	if pos.x >= _vp_size.x * 0.5:
		return "swipe_only"

	return ""


func _hit_test_button_drag(pos: Vector2, current_btn: String) -> String:
	var steer_expand := BUTTON_HYSTERESIS_PX if (current_btn == "left" or current_btn == "right") else 0.0
	var steer_zone := _steer_pad_rect.grow(steer_expand)
	if steer_zone.has_point(pos):
		return "left" if pos.x < _steer_mid_x else "right"

	var nitro_r := _nitro_sz * 0.56 + (BUTTON_HYSTERESIS_PX if current_btn == "nitro" else 6.0)
	var brake_r := _brake_sz * 0.58 + (BUTTON_HYSTERESIS_PX if current_btn == "brake" else 6.0)
	var dn := pos.distance_to(_nitro_center)
	var db := pos.distance_to(_brake_center)
	var in_nitro := dn <= nitro_r
	var in_brake := db <= brake_r
	if in_nitro and in_brake:
		return "nitro" if (dn <= db) else "brake"
	if in_nitro:
		return "nitro"
	if in_brake:
		return "brake"
	return ""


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
			"nitro":
				n = true
			"reverse":
				rev = true
			"tilt_left_brake":
				# Brief 60ms grace if finger is rapidly flicking upward so swipe-up never blips brakes.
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
		_brake_held_time = 0.0
		_brake_mode_reverse = false

	if not is_tilt_mode():
		_set_action_analog(ACTION_LEFT, 1.0 if _left_pressed else 0.0)
		_set_action_analog(ACTION_RIGHT, 1.0 if _right_pressed else 0.0)

	var want_nitro := _nitro_pressed or _nitro_latched
	_set_action_analog(ACTION_NITRO, 1.0 if want_nitro else 0.0)
	_update_brake_mapping(0.0)
	_update_visual_textures()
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

	# Exact NFS17 pipeline (libapp.so 0x1345f0 -> 0x1346d0 -> 0x110df0):
	# 1. norm = |tilt_deg| / 50.0 (tweaks.sb MaxAccelerometerSteeringAngle)
	# 2. scaled = clamp(norm * sensitivity, 0, 1)
	# 3. nfs17_steer = AccelerometerControlSteeringInputMap(scaled)
	# 4. target_wheel_deg = nfs17_steer * 27.0 (avg NFS17 car MaxSteeringAngle: 25..30 deg)
	# 5. normalize against ArcadeCar's current full-lock wheel angle so real turning matches NFS17 1:1 at every speed.
	var abs_norm := clampf(absf(_filtered_tilt_deg) / NFS17_MAX_ACCEL_ANGLE_DEG, 0.0, 1.0)
	var scaled := clampf(abs_norm * clampf(_tilt_sensitivity, 0.5, 1.5), 0.0, 1.0)
	var nfs17_steer := map_nfs17_tilt_curve(scaled)
	var target_wheel_deg := nfs17_steer * NFS17_CAR_MAX_WHEEL_ANGLE_DEG
	var car_ref_deg := _car.get_steering_reference_deg() if (_car != null and is_instance_valid(_car)) else 10.0
	var mapped := clampf(target_wheel_deg / maxf(car_ref_deg, 2.5), 0.0, 1.0)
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

	# Re-evaluate pending Tilt-mode left/right pointers once the 60ms swipe grace elapses.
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
	_update_visual_textures()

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
	var tilt := is_tilt_mode()
	var cap_txt := "按住右屏 · 漂移" if tilt else "刹车 / 漂移"
	var tilt_brk_txt := "按住左屏 · 刹车"
	var rev_txt := "▲ 点击屏幕上缘倒车 · R"
	var in_reverse := _reverse_pressed

	if _car != null and is_instance_valid(_car):
		_nitro_ratio = clampf(_car.nitro_amount, 0.0, 1.0)
		_is_boosting_visual = _car.is_boosting
		var speed_si := _car.displayed_kmh / 3.6
		var show_rev := _car.current_gear == -1 or speed_si < REVERSE_ENTER_SPEED_SI or _brake_mode_reverse
		if not tilt:
			cap_txt = "刹车 / 倒车" if show_rev else "刹车 / 漂移"
		else:
			tilt_brk_txt = "按住左屏 · 倒车" if show_rev else "按住左屏 · 刹车"
		if _reverse_pressed or _car.current_gear == -1:
			in_reverse = true
	else:
		_nitro_ratio = 0.0
		_is_boosting_visual = false

	if in_reverse:
		rev_txt = "◀ 倒车中 · R ▶"

	if _brake_caption != null and cap_txt != _last_brake_caption:
		_last_brake_caption = cap_txt
		_brake_caption.text = cap_txt
	if _tilt_brake_caption != null and tilt_brk_txt != _last_tilt_brake_caption:
		_last_tilt_brake_caption = tilt_brk_txt
		_tilt_brake_caption.text = tilt_brk_txt
	if _reverse_label != null and rev_txt != _last_reverse_caption:
		_last_reverse_caption = rev_txt
		_reverse_label.text = rev_txt


func _update_brake_mapping(delta: float) -> void:
	# 1. Dedicated Top-Edge Reverse strip always wins: pure strong brake -> seamless R gear!
	if _reverse_pressed:
		_brake_mode_reverse = true
		_set_action_analog(ACTION_DRIFT, 0.0)
		_set_action_analog(ACTION_BRAKE, 1.0)
		return

	# 2. NFS17 Tilt Mode: explicit split (Left half = Brake/Reverse, Right half = Drift).
	if is_tilt_mode():
		var want_brake_t := _brake_pressed
		var want_drift_t := _drift_pressed and not want_brake_t
		if want_brake_t and _car != null and is_instance_valid(_car):
			var speed_si_t := _car.displayed_kmh / 3.6
			_brake_mode_reverse = (_car.current_gear == -1 or speed_si_t < REVERSE_ENTER_SPEED_SI)
		else:
			_brake_mode_reverse = false
		_set_action_analog(ACTION_DRIFT, 1.0 if want_drift_t else 0.0)
		_set_action_analog(ACTION_BRAKE, 1.0 if want_brake_t else 0.0)
		return

	# 3. Button Mode: smart single Brake/Drift button (high speed = Drift, low speed/straight = Brake/Reverse).
	if not _brake_pressed:
		_brake_held_time = 0.0
		_brake_mode_reverse = false
		_set_action_analog(ACTION_DRIFT, 0.0)
		_set_action_analog(ACTION_BRAKE, 0.0)
		return

	_brake_held_time += delta
	var want_drift := false
	var want_brake := false

	if _car == null or not is_instance_valid(_car):
		want_drift = true
	else:
		var speed_si := _car.displayed_kmh / 3.6
		var gear := _car.current_gear
		if gear == -1 or speed_si < REVERSE_ENTER_SPEED_SI:
			_brake_mode_reverse = true
		elif speed_si > DRIFT_HIGH_SPEED_SI:
			_brake_mode_reverse = false

		if _brake_mode_reverse:
			want_drift = false
			want_brake = true
		elif speed_si > DRIFT_HIGH_SPEED_SI:
			want_drift = true
			var steering := _left_pressed or _right_pressed
			if not steering and _brake_held_time > STRAIGHT_HARD_BRAKE_SEC:
				want_brake = true
		else:
			want_drift = false
			want_brake = true

	_set_action_analog(ACTION_DRIFT, 1.0 if want_drift else 0.0)
	_set_action_analog(ACTION_BRAKE, 1.0 if want_brake else 0.0)


func _update_visual_animations(delta: float) -> void:
	var spd := minf(delta * 18.0, 1.0)
	var right_action_pressed := _drift_pressed if is_tilt_mode() else _brake_pressed
	var nitro_lit := _nitro_pressed or _nitro_latched
	_left_scale = lerpf(_left_scale, PRESS_SCALE if _left_pressed else RELEASE_SCALE, spd)
	_right_scale = lerpf(_right_scale, PRESS_SCALE if _right_pressed else RELEASE_SCALE, spd)
	_brake_scale = lerpf(_brake_scale, PRESS_SCALE if right_action_pressed else RELEASE_SCALE, spd)
	_tilt_brake_scale = lerpf(_tilt_brake_scale, PRESS_SCALE if _brake_pressed else RELEASE_SCALE, spd)
	_nitro_scale = lerpf(_nitro_scale, PRESS_SCALE if nitro_lit else RELEASE_SCALE, spd)

	if _left_tex != null:
		_left_tex.scale = Vector2.ONE * _left_scale
	if _right_tex != null:
		_right_tex.scale = Vector2.ONE * _right_scale
	if _brake_tex != null:
		_brake_tex.scale = Vector2.ONE * _brake_scale
	if _tilt_brake_tex != null:
		_tilt_brake_tex.scale = Vector2.ONE * _tilt_brake_scale
	if _nitro_tex != null:
		_nitro_tex.scale = Vector2.ONE * _nitro_scale


func _update_visual_textures() -> void:
	var tilt := is_tilt_mode()
	var right_action_pressed := _drift_pressed if tilt else _brake_pressed

	if _left_tex != null:
		_left_tex.texture = _tex_left_pressed if _left_pressed else _tex_left_idle
		_left_tex.modulate = Color(1.0, 1.0, 1.0, 0.98 if _left_pressed else 0.86)
	if _right_tex != null:
		_right_tex.texture = _tex_right_pressed if _right_pressed else _tex_right_idle
		_right_tex.modulate = Color(1.0, 1.0, 1.0, 0.98 if _right_pressed else 0.86)
	if _brake_tex != null:
		_brake_tex.texture = _tex_brake_pressed if right_action_pressed else _tex_brake_idle
		_brake_tex.modulate = Color(1.0, 1.0, 1.0, 1.0 if right_action_pressed else (0.76 if tilt else 0.92))
	if _tilt_brake_tex != null:
		_tilt_brake_tex.texture = _tex_brake_pressed if _brake_pressed else _tex_brake_idle
		_tilt_brake_tex.modulate = Color(1.0, 0.82, 0.78, 1.0 if _brake_pressed else 0.74)

	var has_nitro := _nitro_ratio > 0.015
	var nitro_active := _nitro_pressed or _nitro_latched or _is_boosting_visual
	if _nitro_tex != null:
		_nitro_tex.texture = _tex_nitro_pressed if (nitro_active and has_nitro) else _tex_nitro_idle
		if not has_nitro:
			_nitro_tex.modulate = Color(0.68, 0.78, 0.86, 0.48)
		elif nitro_active:
			_nitro_tex.modulate = Color(1.0, 1.0, 1.0, 1.0)
		else:
			_nitro_tex.modulate = Color(1.0, 1.0, 1.0, 0.95)

	if _nitro_halo_tex != null:
		var pulse := 0.5 + 0.5 * sin(_pulse_time * 5.2)
		var halo_alpha := 0.0
		var halo_scale := 1.0
		if nitro_active and has_nitro:
			halo_alpha = 0.0
		elif _nitro_ratio >= 0.98:
			halo_alpha = 0.34 + 0.24 * pulse
			halo_scale = 0.96 + 0.05 * pulse
		elif has_nitro:
			halo_alpha = 0.06 + 0.06 * pulse
			halo_scale = 0.94
		_nitro_halo_tex.modulate = Color(1.0, 1.0, 1.0, halo_alpha)
		_nitro_halo_tex.scale = Vector2.ONE * halo_scale


func _draw_overlay(canvas: Control) -> void:
	var tilt := is_tilt_mode()

	# 0. Top-Edge Reverse pill (always visible in both modes; lights crimson when reversing).
	var rev_active := _reverse_pressed or (_car != null and is_instance_valid(_car) and _car.current_gear == -1)
	if rev_active:
		# Subtle top-edge red strip glow so player feels instant tactile response.
		canvas.draw_rect(Rect2(_reverse_hit_rect.position.x, 0.0, _reverse_hit_rect.size.x, 5.0), Color(1.0, 0.30, 0.18, 0.85))
		if _reverse_active_sb != null:
			canvas.draw_style_box(_reverse_active_sb, _reverse_pill_rect)
	elif _reverse_idle_sb != null:
		canvas.draw_style_box(_reverse_idle_sb, _reverse_pill_rect)

	if not tilt:
		# 1A. Button Mode: Unified translucent glass pad behind Left/Right steering arrows.
		if _pad_sb != null:
			canvas.draw_style_box(_pad_sb, _steer_pad_rect)

		var div_top := _steer_pad_rect.position.y + _steer_pad_rect.size.y * 0.22
		var div_bot := _steer_pad_rect.end.y - _steer_pad_rect.size.y * 0.22
		canvas.draw_line(
			Vector2(_steer_mid_x, div_top),
			Vector2(_steer_mid_x, div_bot),
			Color(0.80, 0.92, 1.0, 0.16),
			1.5,
			true
		)

		if _left_pressed and _left_active_sb != null:
			var lr := Rect2(
				_steer_pad_rect.position + Vector2(3.0, 3.0),
				Vector2(_steer_mid_x - _steer_pad_rect.position.x - 4.0, _steer_pad_rect.size.y - 6.0)
			)
			canvas.draw_style_box(_left_active_sb, lr)
		if _right_pressed and _right_active_sb != null:
			var rr := Rect2(
				Vector2(_steer_mid_x + 1.0, _steer_pad_rect.position.y + 3.0),
				Vector2(_steer_pad_rect.end.x - _steer_mid_x - 4.0, _steer_pad_rect.size.y - 6.0)
			)
			canvas.draw_style_box(_right_active_sb, rr)
	else:
		# 1B. Tilt Mode: Left-side Brake backing + subtle live bottom-center Tilt steering meter.
		var tb_r := _brake_sz * 0.435
		canvas.draw_circle(_tilt_brake_center, tb_r, Color(0.03, 0.05, 0.09, 0.34))
		if _brake_pressed:
			var brk_col := Color(1.0, 0.30, 0.18, 0.86)
			canvas.draw_arc(_tilt_brake_center, tb_r * 1.12, 0.0, TAU, 48, Color(brk_col.r, brk_col.g, brk_col.b, 0.24), maxf(8.0, _brake_sz * 0.085), true)
			canvas.draw_arc(_tilt_brake_center, tb_r * 1.08, 0.0, TAU, 48, brk_col, maxf(3.0, _brake_sz * 0.034), true)

		# Live tilt bar at bottom-center.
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
		# Note: _tilt_steer_value > 0 = turning LEFT, so visual marker moves LEFT (-x).
		var half_w := _tilt_bar_rect.size.x * 0.48
		var offset_x := clampf(-_tilt_steer_value, -1.0, 1.0) * half_w
		if absf(offset_x) > 1.5:
			var fill_x := minf(bar_mid_x, bar_mid_x + offset_x)
			var fill_w := absf(offset_x)
			var bar_col := Color(0.24, 0.90, 1.0, 0.88) if not _drift_pressed else Color(1.0, 0.72, 0.20, 0.94)
			canvas.draw_rect(Rect2(fill_x, _tilt_bar_rect.position.y + 1.0, fill_w, _tilt_bar_rect.size.y - 2.0), bar_col)
		canvas.draw_circle(Vector2(bar_mid_x + offset_x, bar_mid_y), 5.0, Color(1.0, 1.0, 1.0, 0.95))

	# 2. Right Brake/Drift circular backing + press feedback halo.
	var brake_bg_r := _brake_sz * 0.435
	canvas.draw_circle(_brake_center, brake_bg_r, Color(0.03, 0.05, 0.09, 0.36))
	var right_action_pressed := _drift_pressed if tilt else _brake_pressed
	if right_action_pressed:
		var halo_c := Color(0.22, 0.90, 1.0, 0.82)
		if not tilt and _brake_mode_reverse:
			halo_c = Color(1.0, 0.34, 0.20, 0.82)
		elif tilt:
			halo_c = Color(1.0, 0.72, 0.20, 0.86)
		canvas.draw_arc(_brake_center, brake_bg_r * 1.11, 0.0, TAU, 56, Color(halo_c.r, halo_c.g, halo_c.b, 0.22), maxf(8.0, _brake_sz * 0.085), true)
		canvas.draw_arc(_brake_center, brake_bg_r * 1.08, 0.0, TAU, 56, halo_c, maxf(3.0, _brake_sz * 0.034), true)
	elif not tilt and _brake_mode_reverse:
		canvas.draw_arc(_brake_center, brake_bg_r * 1.05, 0.0, TAU, 56, Color(1.0, 0.42, 0.25, 0.36), 2.0, true)

	# 3. Nitro circular backing + live charge progress arc.
	var nitro_bg_r := _nitro_sz * 0.435
	var arc_r := _nitro_sz * 0.505
	var arc_w := maxf(4.0, _nitro_sz * 0.044)
	canvas.draw_circle(_nitro_center, nitro_bg_r, Color(0.03, 0.05, 0.09, 0.42))

	canvas.draw_arc(_nitro_center, arc_r, 0.0, TAU, 64, Color(1.0, 1.0, 1.0, 0.16), arc_w, true)
	canvas.draw_arc(_nitro_center, arc_r + arc_w * 0.60, 0.0, TAU, 64, Color(0.0, 0.0, 0.0, 0.26), 1.5, true)

	var has_nitro := _nitro_ratio > 0.015
	var nitro_active := _nitro_pressed or _nitro_latched or _is_boosting_visual
	var pulse := 0.5 + 0.5 * sin(_pulse_time * 5.2)
	if nitro_active and has_nitro:
		canvas.draw_arc(_nitro_center, arc_r + arc_w * (0.65 + 0.35 * pulse), 0.0, TAU, 64, Color(1.0, 0.66, 0.10, 0.20 + 0.10 * pulse), maxf(10.0, _nitro_sz * 0.10), true)
		canvas.draw_arc(_nitro_center, arc_r + arc_w * 0.25, 0.0, TAU, 64, Color(1.0, 0.78, 0.18, 0.36 + 0.14 * pulse), maxf(6.0, _nitro_sz * 0.058), true)

	# Swipe-up burst ring visual feedback.
	if _swipe_flash_timer > 0.0:
		var t_flash := clampf(_swipe_flash_timer / 0.42, 0.0, 1.0)
		canvas.draw_arc(_nitro_center, arc_r * (1.08 + (1.0 - t_flash) * 0.36), 0.0, TAU, 48, Color(0.30, 0.94, 1.0, t_flash * 0.85), 5.0 * t_flash + 1.0, true)

	if _nitro_ratio > 0.005:
		var arc_col := Color(0.16, 0.88, 1.0, 0.96)
		if nitro_active and has_nitro:
			arc_col = Color(1.0, 0.82, 0.22, 1.0)
		elif _nitro_ratio >= 0.98:
			arc_col = Color(0.35 + 0.25 * pulse, 0.96, 1.0, 0.98)
		elif _nitro_ratio < 0.15:
			arc_col = Color(0.32, 0.62, 0.80, 0.72)

		var end_angle := -PI * 0.5 + TAU * clampf(_nitro_ratio, 0.0, 1.0)
		canvas.draw_arc(_nitro_center, arc_r, -PI * 0.5, end_angle, 64, arc_col, arc_w, true)
		var tip := _nitro_center + Vector2(cos(end_angle), sin(end_angle)) * arc_r
		canvas.draw_circle(tip, arc_w * 0.68, Color(1.0, 1.0, 1.0, 0.96))


class _TouchOverlayCanvas:
	extends Control

	var _owner_layer: TouchControls = null

	func _init(owner_layer: TouchControls) -> void:
		_owner_layer = owner_layer

	func _draw() -> void:
		if _owner_layer != null:
			_owner_layer._draw_overlay(self)
