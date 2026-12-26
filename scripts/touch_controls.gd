class_name TouchControls
extends CanvasLayer

## Authentic Asphalt 8-style multi-touch driving overlay (WebGL 2 / gl_compatibility safe).
##
## Integration example (4 lines in free_roam.gd / race.gd `_ready()`):
## ```gdscript
## var _touch_controls := TouchControls.new()
## add_child(_touch_controls)
## _touch_controls.bind_car(_player_car)
## # Optional: press V to toggle via `_touch_controls.set_touch_visible(not _touch_controls.is_touch_visible())`
## ```
## Layout & HUD overlap notes:
## - Layer 35 sits above gameplay HUD (1) and below PauseOverlay (50) / LoadingOverlay (100).
## - Left steering pad sits bottom-left; Brake/Drift & Nitro sit bottom-right in a thumb arc.
## - In `free_roam.gd` / `race.gd`, when `_touch_controls.is_touch_visible()` is true, hide or
##   fade `BottomLeftPanel` (keyboard hints) and shift `BottomRightPanel` (speedometer) upward
##   above the action buttons (or anchor it top-center) so the speed readout never overlaps the
##   nitro/brake icons.
## - Mobile auto-throttle (`auto_throttle_requested`): this overlay intentionally omits a gas
##   pedal to match Asphalt 8 mobile controls. On touch devices, pair with
##   `_player_car.auto_accelerate = true` (already toggleable anytime with the T key).

signal visibility_toggled(shown: bool)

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

var _car: ArcadeCar = null
var _touch_visible: bool = true
var _paused_guard: bool = false

# Pointer tracking: pointer_id (touch index or MOUSE_POINTER_ID) -> "left"|"right"|"brake"|"nitro"
var _active_pointers: Dictionary = {}
# Actions currently held specifically by TouchControls so physical keyboard stays independent.
var _owned_actions: Dictionary = {}

# Brake/drift smart mapping state
var _brake_held_time: float = 0.0
var _brake_mode_reverse: bool = false

# Live display state
var _nitro_ratio: float = 0.0
var _is_boosting_visual: bool = false
var _pulse_time: float = 0.0
var _left_pressed: bool = false
var _right_pressed: bool = false
var _brake_pressed: bool = false
var _nitro_pressed: bool = false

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
var _nitro_rect: Rect2 = Rect2()
var _brake_center: Vector2 = Vector2.ZERO
var _nitro_center: Vector2 = Vector2.ZERO
var _brake_label_pos: Vector2 = Vector2.ZERO
var _nitro_label_pos: Vector2 = Vector2.ZERO
var _caption_font_size: int = 12

# Nodes & textures
var _root_canvas: _TouchOverlayCanvas = null
var _left_tex: TextureRect = null
var _right_tex: TextureRect = null
var _brake_tex: TextureRect = null
var _nitro_tex: TextureRect = null
var _nitro_halo_tex: TextureRect = null
var _brake_caption: Label = null
var _nitro_caption: Label = null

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
var _nitro_scale: float = 1.0
var _pad_sb: StyleBoxFlat = null
var _left_active_sb: StyleBoxFlat = null
var _right_active_sb: StyleBoxFlat = null


func _init() -> void:
	layer = 35
	name = "TouchControls"
	process_mode = Node.PROCESS_MODE_ALWAYS


func _ready() -> void:
	for act in ALL_ACTIONS:
		_owned_actions[act] = false
	_load_textures()
	_build_ui()
	var vp := get_viewport()
	if vp != null:
		vp.size_changed.connect(_relayout)
	_relayout()
	_apply_visibility_state()


func bind_car(car: ArcadeCar) -> void:
	_car = car
	_brake_held_time = 0.0
	_brake_mode_reverse = false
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
		"nitro":
			return _nitro_pressed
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
			return _brake_rect
		"nitro":
			return _nitro_rect
		"steer_pad":
			return _steer_pad_rect
	return Rect2()


func release_all_inputs() -> void:
	_active_pointers.clear()
	_left_pressed = false
	_right_pressed = false
	_brake_pressed = false
	_nitro_pressed = false
	_brake_held_time = 0.0
	_brake_mode_reverse = false
	for act in ALL_ACTIONS:
		_set_action_owned(act, false)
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
	_nitro_tex = _make_icon_rect("NitroBtn", _tex_nitro_idle)
	_root_canvas.add_child(_left_tex)
	_root_canvas.add_child(_right_tex)
	_root_canvas.add_child(_brake_tex)
	_root_canvas.add_child(_nitro_tex)

	_brake_caption = _make_caption("BrakeCaption", "刹车 / 漂移")
	_nitro_caption = _make_caption("NitroCaption", "氮气")
	_root_canvas.add_child(_brake_caption)
	_root_canvas.add_child(_nitro_caption)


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
	_nitro_sz = clampf(minf(h * 0.180, w * 0.120), 74.0, 152.0)
	_brake_sz = roundf(_nitro_sz * 0.84)

	var margin_l := clampf(w * 0.024, 16.0, 36.0)
	var margin_r := clampf(w * 0.024, 16.0, 36.0)
	var margin_b := clampf(h * 0.052, 24.0, 44.0)
	var gap_lr := clampf(_steer_sz * 0.16, 12.0, 22.0)
	var gap_rb := clampf(_nitro_sz * 0.22, 16.0, 32.0)
	var nitro_lift := clampf(h * 0.064, 22.0, 50.0)
	var caption_h := clampf(h * 0.032, 14.0, 20.0)
	_caption_font_size = clampi(int(roundf(_nitro_sz * 0.095)), 10, 13)

	# Bottom-left steering pair: continuous unified pad split down the midpoint.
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

	# Bottom-right thumb arc: Nitro larger & raised on far right, Brake/Drift slightly left & lower.
	var nitro_x := w - margin_r - _nitro_sz
	var nitro_y := h - margin_b - _nitro_sz - nitro_lift
	_nitro_rect = Rect2(nitro_x, nitro_y, _nitro_sz, _nitro_sz)
	_nitro_center = _nitro_rect.get_center()

	var brake_x := nitro_x - gap_rb - _brake_sz
	var brake_y := h - margin_b - _brake_sz
	_brake_rect = Rect2(brake_x, brake_y, _brake_sz, _brake_sz)
	_brake_center = _brake_rect.get_center()

	_brake_label_pos = Vector2(_brake_center.x - _brake_sz * 0.65, _brake_center.y + _brake_sz * 0.48 + 4.0)
	_nitro_label_pos = Vector2(_nitro_center.x - _nitro_sz * 0.60, _nitro_center.y + _nitro_sz * 0.54 + 4.0)

	_place_rect_node(_left_tex, _left_rect)
	_place_rect_node(_right_tex, _right_rect)
	_place_rect_node(_brake_tex, _brake_rect)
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
		_brake_caption.size = Vector2(_brake_sz * 1.30, caption_h)
		_brake_caption.add_theme_font_size_override("font_size", _caption_font_size)
	if _nitro_caption != null:
		_nitro_caption.position = _nitro_label_pos
		_nitro_caption.size = Vector2(_nitro_sz * 1.20, caption_h)
		_nitro_caption.add_theme_font_size_override("font_size", _caption_font_size)

	if _root_canvas != null:
		_root_canvas.queue_redraw()


func _place_rect_node(node: Control, rect: Rect2) -> void:
	if node == null:
		return
	node.position = rect.position
	node.size = rect.size
	node.pivot_offset = rect.size * 0.5


func _input(event: InputEvent) -> void:
	if not _touch_visible or _paused_guard:
		return
	var tree := get_tree()
	if tree != null and tree.paused:
		return

	if event is InputEventScreenTouch:
		var te := event as InputEventScreenTouch
		if te.pressed:
			var hit := _hit_test(te.position, "")
			if not hit.is_empty():
				_active_pointers[te.index] = hit
				_recompute_pointer_states()
				_mark_handled()
		elif _active_pointers.has(te.index):
			_active_pointers.erase(te.index)
			_recompute_pointer_states()
			_mark_handled()
	elif event is InputEventScreenDrag:
		var de := event as InputEventScreenDrag
		if _active_pointers.has(de.index):
			var prev_btn := str(_active_pointers[de.index])
			var next_btn := _hit_test(de.position, prev_btn)
			if next_btn.is_empty():
				_active_pointers.erase(de.index)
			else:
				_active_pointers[de.index] = next_btn
			_recompute_pointer_states()
			_mark_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			var hit := _hit_test(mb.position, "")
			if not hit.is_empty():
				_active_pointers[MOUSE_POINTER_ID] = hit
				_recompute_pointer_states()
				_mark_handled()
		elif _active_pointers.has(MOUSE_POINTER_ID):
			_active_pointers.erase(MOUSE_POINTER_ID)
			_recompute_pointer_states()
			_mark_handled()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if mm.device == InputEvent.DEVICE_ID_EMULATION:
			return
		if _active_pointers.has(MOUSE_POINTER_ID):
			var prev_btn := str(_active_pointers[MOUSE_POINTER_ID])
			var next_btn := _hit_test(mm.position, prev_btn)
			if next_btn.is_empty():
				_active_pointers.erase(MOUSE_POINTER_ID)
			else:
				_active_pointers[MOUSE_POINTER_ID] = next_btn
			_recompute_pointer_states()
			_mark_handled()


func _mark_handled() -> void:
	var vp := get_viewport()
	if vp != null:
		vp.set_input_as_handled()


func _hit_test(pos: Vector2, current_btn: String) -> String:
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
	var n := false
	for btn in _active_pointers.values():
		match str(btn):
			"left":
				l = true
			"right":
				r = true
			"brake":
				b = true
			"nitro":
				n = true

	var brake_just_released := _brake_pressed and not b
	_left_pressed = l
	_right_pressed = r
	_brake_pressed = b
	_nitro_pressed = n
	if brake_just_released:
		_brake_held_time = 0.0
		_brake_mode_reverse = false

	_set_action_owned(ACTION_LEFT, _left_pressed)
	_set_action_owned(ACTION_RIGHT, _right_pressed)
	_set_action_owned(ACTION_NITRO, _nitro_pressed)
	# Apply immediate brake/drift mapping even before next _process tick (important for taps & tests).
	_update_brake_mapping(0.0)
	_update_visual_textures()
	if _root_canvas != null:
		_root_canvas.queue_redraw()


func _set_action_owned(action_name: String, want_press: bool) -> void:
	var was_owned := bool(_owned_actions.get(action_name, false))
	if want_press == was_owned:
		return
	_owned_actions[action_name] = want_press
	if not InputMap.has_action(action_name):
		return
	if want_press:
		if not Input.is_action_pressed(action_name):
			Input.action_press(action_name)
	else:
		if not _is_physical_key_held(action_name):
			Input.action_release(action_name)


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

	_pulse_time += delta
	_sync_car_telemetry()
	_update_brake_mapping(delta)
	_update_visual_animations(delta)
	_update_visual_textures()
	if _root_canvas != null:
		_root_canvas.queue_redraw()


func _sync_car_telemetry() -> void:
	if _car != null and is_instance_valid(_car):
		_nitro_ratio = clampf(_car.nitro_amount, 0.0, 1.0)
		_is_boosting_visual = _car.is_boosting
		if _brake_caption != null:
			var speed_si := _car.displayed_kmh / 3.6
			var show_rev := _car.current_gear == -1 or speed_si < REVERSE_ENTER_SPEED_SI or _brake_mode_reverse
			_brake_caption.text = "刹车 / 倒车" if show_rev else "刹车 / 漂移"
	else:
		_nitro_ratio = 0.0
		_is_boosting_visual = false
		if _brake_caption != null:
			_brake_caption.text = "刹车 / 漂移"


func _update_brake_mapping(delta: float) -> void:
	if not _brake_pressed:
		_brake_held_time = 0.0
		_brake_mode_reverse = false
		_set_action_owned(ACTION_DRIFT, false)
		_set_action_owned(ACTION_BRAKE, false)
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
			# Intermediate 4.5..8.0 m/s zone: smooth braking down toward stop/reverse.
			want_drift = false
			want_brake = true

	_set_action_owned(ACTION_DRIFT, want_drift)
	_set_action_owned(ACTION_BRAKE, want_brake)


func _update_visual_animations(delta: float) -> void:
	var spd := minf(delta * 18.0, 1.0)
	_left_scale = lerpf(_left_scale, PRESS_SCALE if _left_pressed else RELEASE_SCALE, spd)
	_right_scale = lerpf(_right_scale, PRESS_SCALE if _right_pressed else RELEASE_SCALE, spd)
	_brake_scale = lerpf(_brake_scale, PRESS_SCALE if _brake_pressed else RELEASE_SCALE, spd)
	_nitro_scale = lerpf(_nitro_scale, PRESS_SCALE if _nitro_pressed else RELEASE_SCALE, spd)

	if _left_tex != null:
		_left_tex.scale = Vector2.ONE * _left_scale
	if _right_tex != null:
		_right_tex.scale = Vector2.ONE * _right_scale
	if _brake_tex != null:
		_brake_tex.scale = Vector2.ONE * _brake_scale
	if _nitro_tex != null:
		_nitro_tex.scale = Vector2.ONE * _nitro_scale


func _update_visual_textures() -> void:
	if _left_tex != null:
		_left_tex.texture = _tex_left_pressed if _left_pressed else _tex_left_idle
		_left_tex.modulate = Color(1.0, 1.0, 1.0, 0.98 if _left_pressed else 0.86)
	if _right_tex != null:
		_right_tex.texture = _tex_right_pressed if _right_pressed else _tex_right_idle
		_right_tex.modulate = Color(1.0, 1.0, 1.0, 0.98 if _right_pressed else 0.86)
	if _brake_tex != null:
		_brake_tex.texture = _tex_brake_pressed if _brake_pressed else _tex_brake_idle
		_brake_tex.modulate = Color(1.0, 1.0, 1.0, 1.0 if _brake_pressed else 0.92)

	var has_nitro := _nitro_ratio > 0.015
	var nitro_active := _nitro_pressed or _is_boosting_visual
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
		# Note: ring_glow.png is natively electric cyan — keep RGB white so it never shifts green!
		if nitro_active and has_nitro:
			halo_alpha = 0.0  # Drawn as true amber-gold radial glow arcs in _draw_overlay().
		elif _nitro_ratio >= 0.98:
			halo_alpha = 0.34 + 0.24 * pulse
			halo_scale = 0.96 + 0.05 * pulse
		elif has_nitro:
			halo_alpha = 0.06 + 0.06 * pulse
			halo_scale = 0.94
		_nitro_halo_tex.modulate = Color(1.0, 1.0, 1.0, halo_alpha)
		_nitro_halo_tex.scale = Vector2.ONE * halo_scale


func _draw_overlay(canvas: Control) -> void:
	# 1. Unified Asphalt 8-style translucent glass pad behind Left/Right steering arrows.
	if _pad_sb != null:
		canvas.draw_style_box(_pad_sb, _steer_pad_rect)

	# Subtle divider tick between left and right halves.
	var div_top := _steer_pad_rect.position.y + _steer_pad_rect.size.y * 0.22
	var div_bot := _steer_pad_rect.end.y - _steer_pad_rect.size.y * 0.22
	canvas.draw_line(
		Vector2(_steer_mid_x, div_top),
		Vector2(_steer_mid_x, div_bot),
		Color(0.80, 0.92, 1.0, 0.16),
		1.5,
		true
	)

	# Active side highlight bloom inside the steering pad.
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

	# 2. Brake/Drift circular backing + press feedback halo (hugs inner icon rim cleanly).
	var brake_bg_r := _brake_sz * 0.435
	canvas.draw_circle(_brake_center, brake_bg_r, Color(0.03, 0.05, 0.09, 0.38))
	if _brake_pressed:
		var halo_c := Color(1.0, 0.34, 0.20, 0.82) if _brake_mode_reverse else Color(0.22, 0.90, 1.0, 0.78)
		canvas.draw_arc(_brake_center, brake_bg_r * 1.11, 0.0, TAU, 56, Color(halo_c.r, halo_c.g, halo_c.b, 0.22), maxf(8.0, _brake_sz * 0.085), true)
		canvas.draw_arc(_brake_center, brake_bg_r * 1.08, 0.0, TAU, 56, halo_c, maxf(3.0, _brake_sz * 0.034), true)
	elif _brake_mode_reverse:
		canvas.draw_arc(_brake_center, brake_bg_r * 1.05, 0.0, TAU, 56, Color(1.0, 0.42, 0.25, 0.36), 2.0, true)

	# 3. Nitro circular backing + live charge progress arc (tightly hugs A8 flame icon rim).
	var nitro_bg_r := _nitro_sz * 0.435
	var arc_r := _nitro_sz * 0.505
	var arc_w := maxf(4.0, _nitro_sz * 0.044)
	canvas.draw_circle(_nitro_center, nitro_bg_r, Color(0.03, 0.05, 0.09, 0.42))

	# Track ring
	canvas.draw_arc(_nitro_center, arc_r, 0.0, TAU, 64, Color(1.0, 1.0, 1.0, 0.16), arc_w, true)
	canvas.draw_arc(_nitro_center, arc_r + arc_w * 0.60, 0.0, TAU, 64, Color(0.0, 0.0, 0.0, 0.26), 1.5, true)

	# True amber-gold concentric glow when actively boosting (no cyan->green tint artifacts!).
	var has_nitro := _nitro_ratio > 0.015
	var nitro_active := _nitro_pressed or _is_boosting_visual
	var pulse := 0.5 + 0.5 * sin(_pulse_time * 5.2)
	if nitro_active and has_nitro:
		canvas.draw_arc(_nitro_center, arc_r + arc_w * (0.65 + 0.35 * pulse), 0.0, TAU, 64, Color(1.0, 0.66, 0.10, 0.20 + 0.10 * pulse), maxf(10.0, _nitro_sz * 0.10), true)
		canvas.draw_arc(_nitro_center, arc_r + arc_w * 0.25, 0.0, TAU, 64, Color(1.0, 0.78, 0.18, 0.36 + 0.14 * pulse), maxf(6.0, _nitro_sz * 0.058), true)

	# Filled nitro arc starting at 12 o'clock (-PI/2) clockwise.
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
		# Crisp leading spark dot on the charge arc tip.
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
