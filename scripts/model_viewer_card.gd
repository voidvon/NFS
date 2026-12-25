extends PanelContainer

signal view_changed(yaw_deg: float, pitch_deg: float, distance: float, pivot_basis: Basis)

const DEFAULT_YAW_DEG: float = 36.0
const DEFAULT_PITCH_DEG: float = 16.0
const MIN_PITCH_DEG: float = -88.0
const MAX_PITCH_DEG: float = 88.0
const ORBIT_SENSITIVITY: float = 0.38
const PAN_SENSITIVITY: float = 0.65
const FREE_FLIP_SENSITIVITY: float = 0.0085
const PAN_FLIP_SENSITIVITY: float = 0.015
const INERTIA_DAMPING: float = 5.5
const AUTO_ROTATE_SPEED_DEG: float = 20.0
const FREE_ROTATE_SPEED_RAD: float = 0.35
const SMOOTH_SPEED: float = 8.5

@export_file("*.glb") var model_path: String = ""
@export var display_name: String = "3D 模型"
@export var badge_text: String = ""
@export var accent_color: Color = Color(0.28, 0.62, 1.0, 1.0)
@export var initial_yaw_deg: float = DEFAULT_YAW_DEG
@export var initial_pitch_deg: float = DEFAULT_PITCH_DEG

var _yaw_deg: float = DEFAULT_YAW_DEG
var _pitch_deg: float = DEFAULT_PITCH_DEG
var _distance: float = 5.8
var _default_distance: float = 5.8
var _min_distance: float = 2.6
var _max_distance: float = 13.0
var _target_center: Vector3 = Vector3(0.0, 0.65, 0.0)

var _yaw_vel: float = 0.0
var _pitch_vel: float = 0.0
var _flip_vel_x: float = 0.0
var _flip_vel_y: float = 0.0
var _dragging: bool = false
var _hovered: bool = false
var _free_flip: bool = false
var _auto_rotate: bool = false
var _has_transition: bool = false
var _goal_yaw_deg: float = DEFAULT_YAW_DEG
var _goal_pitch_deg: float = DEFAULT_PITCH_DEG
var _goal_distance: float = 5.8
var _goal_basis: Basis = Basis.IDENTITY
var _card_style_idle: StyleBoxFlat
var _card_style_active: StyleBoxFlat
var _last_touch_id: int = -1
var _has_loaded_once: bool = false

@onready var _title_label: Label = $CardMargin/CardVBox/HeaderBar/TitleBox/TitleLabel
@onready var _stats_label: Label = $CardMargin/CardVBox/HeaderBar/TitleBox/StatsLabel
@onready var _badge_panel: PanelContainer = $CardMargin/CardVBox/HeaderBar/BadgePanel
@onready var _badge_label: Label = $CardMargin/CardVBox/HeaderBar/BadgePanel/BadgeLabel
@onready
var _viewport_container: SubViewportContainer = $CardMargin/CardVBox/ViewportFrame/ViewportContainer
@onready var _world: Node3D = $CardMargin/CardVBox/ViewportFrame/ViewportContainer/SubViewport/World
@onready var _camera: Camera3D = _world.get_node("Camera3D") as Camera3D
@onready var _model_pivot: Node3D = _world.get_node("ModelPivot") as Node3D
@onready var _turntable: MeshInstance3D = _world.get_node("Turntable") as MeshInstance3D
@onready var _hint_label: Label = $CardMargin/CardVBox/ViewportFrame/HintOverlay/HintLabel
@onready var _reset_btn: Button = $CardMargin/CardVBox/FooterBar/ResetBtn
@onready var _bottom_btn: Button = $CardMargin/CardVBox/FooterBar/BottomBtn
@onready var _top_btn: Button = $CardMargin/CardVBox/FooterBar/TopBtn
@onready var _free_flip_btn: Button = $CardMargin/CardVBox/FooterBar/FreeFlipBtn
@onready var _auto_rotate_btn: Button = $CardMargin/CardVBox/FooterBar/AutoRotateBtn


func _ready() -> void:
	_yaw_deg = initial_yaw_deg
	_pitch_deg = initial_pitch_deg
	_setup_styles()
	_connect_signals()
	_title_label.text = display_name
	_badge_label.text = badge_text
	_badge_panel.visible = not badge_text.is_empty()
	_load_model()
	_apply_camera_transform()


func _process(delta: float) -> void:
	var dirty := false

	if _has_transition and not _dragging:
		var weight := 1.0 - exp(-SMOOTH_SPEED * delta)
		_distance = lerpf(_distance, _goal_distance, weight)
		if _free_flip:
			var cur_q := _model_pivot.transform.basis.orthonormalized().get_rotation_quaternion()
			var dst_q := _goal_basis.orthonormalized().get_rotation_quaternion()
			var blended := cur_q.slerp(dst_q, weight)
			_model_pivot.transform.basis = Basis(blended)
			if cur_q.angle_to(dst_q) < 0.005 and absf(_distance - _goal_distance) < 0.02:
				_model_pivot.transform.basis = _goal_basis
				_distance = _goal_distance
				_has_transition = false
		else:
			_yaw_deg = _lerp_angle_deg(_yaw_deg, _goal_yaw_deg, weight)
			_pitch_deg = lerpf(_pitch_deg, _goal_pitch_deg, weight)
			if (
				absf(_angle_diff_deg(_yaw_deg, _goal_yaw_deg)) < 0.1
				and absf(_pitch_deg - _goal_pitch_deg) < 0.1
				and absf(_distance - _goal_distance) < 0.02
			):
				_yaw_deg = _goal_yaw_deg
				_pitch_deg = _goal_pitch_deg
				_distance = _goal_distance
				_has_transition = false
		dirty = true
	elif not _dragging:
		if _free_flip:
			if absf(_flip_vel_x) > 0.002 or absf(_flip_vel_y) > 0.002:
				_rotate_pivot(_flip_vel_x * delta, _flip_vel_y * delta)
				var decay := exp(-INERTIA_DAMPING * delta)
				_flip_vel_x *= decay
				_flip_vel_y *= decay
				dirty = true
			elif _auto_rotate:
				_rotate_pivot(FREE_ROTATE_SPEED_RAD * delta, 0.0)
				dirty = true
		else:
			if absf(_yaw_vel) > 0.05 or absf(_pitch_vel) > 0.05:
				_yaw_deg += _yaw_vel * delta
				_pitch_deg = clampf(_pitch_deg + _pitch_vel * delta, MIN_PITCH_DEG, MAX_PITCH_DEG)
				var decay := exp(-INERTIA_DAMPING * delta)
				_yaw_vel *= decay
				_pitch_vel *= decay
				dirty = true
			elif _auto_rotate:
				_yaw_deg += AUTO_ROTATE_SPEED_DEG * delta
				dirty = true

	if dirty:
		_apply_camera_transform()
		if not _auto_rotate or _dragging:
			view_changed.emit(_yaw_deg, _pitch_deg, _distance, _model_pivot.transform.basis)


func set_model(
	new_model_path: String,
	new_display_name: String,
	new_badge_text: String = "",
	new_accent_color: Color = Color(0.28, 0.62, 1.0, 1.0),
) -> void:
	model_path = new_model_path
	display_name = new_display_name
	badge_text = new_badge_text
	accent_color = new_accent_color
	_clear_inertia()
	_has_transition = false
	_setup_styles()
	_refresh_border()
	_title_label.text = display_name
	_badge_label.text = badge_text
	_badge_panel.visible = not badge_text.is_empty()
	_load_model()
	_apply_camera_transform()


func toggle_auto_rotate() -> bool:
	set_auto_rotate(not _auto_rotate)
	return _auto_rotate


func set_auto_rotate(enabled: bool) -> void:
	_auto_rotate = enabled
	_auto_rotate_btn.set_pressed_no_signal(enabled)


func reset_view() -> void:
	_clear_inertia()
	_goal_yaw_deg = initial_yaw_deg
	_goal_pitch_deg = initial_pitch_deg
	_goal_distance = _default_distance
	_goal_basis = Basis.IDENTITY
	_has_transition = true


func sync_view_from(yaw_deg: float, pitch_deg: float, distance: float, pivot_basis: Basis) -> void:
	if _dragging:
		return
	_has_transition = false
	_clear_inertia()
	_yaw_deg = yaw_deg
	_pitch_deg = pitch_deg
	_distance = clampf(distance, _min_distance, _max_distance)
	if _free_flip:
		_model_pivot.transform.basis = pivot_basis.orthonormalized()
	_apply_camera_transform()


func _setup_styles() -> void:
	_card_style_idle = StyleBoxFlat.new()
	_card_style_idle.bg_color = Color(0.09, 0.105, 0.14, 0.96)
	_card_style_idle.set_border_width_all(1)
	_card_style_idle.border_color = Color(0.22, 0.27, 0.35, 0.8)
	_card_style_idle.set_corner_radius_all(14)

	_card_style_active = _card_style_idle.duplicate() as StyleBoxFlat
	_card_style_active.border_color = accent_color.lerp(Color.WHITE, 0.15)
	_card_style_active.set_border_width_all(2)

	add_theme_stylebox_override("panel", _card_style_idle)

	var badge_style := StyleBoxFlat.new()
	badge_style.bg_color = Color(accent_color.r, accent_color.g, accent_color.b, 0.18)
	badge_style.border_color = Color(accent_color.r, accent_color.g, accent_color.b, 0.65)
	badge_style.set_border_width_all(1)
	badge_style.set_corner_radius_all(10)
	badge_style.content_margin_left = 10.0
	badge_style.content_margin_right = 10.0
	badge_style.content_margin_top = 3.0
	badge_style.content_margin_bottom = 3.0
	_badge_panel.add_theme_stylebox_override("panel", badge_style)
	_badge_label.add_theme_color_override("font_color", accent_color.lerp(Color.WHITE, 0.45))

	var turntable_mat := _turntable.get_active_material(0) as ShaderMaterial
	if turntable_mat != null:
		turntable_mat = turntable_mat.duplicate() as ShaderMaterial
		turntable_mat.set_shader_parameter("ring_color", accent_color)
		_turntable.set_surface_override_material(0, turntable_mat)


func _connect_signals() -> void:
	_viewport_container.gui_input.connect(_on_viewport_gui_input)
	_viewport_container.mouse_entered.connect(_on_viewport_mouse_entered)
	_viewport_container.mouse_exited.connect(_on_viewport_mouse_exited)
	_reset_btn.pressed.connect(reset_view)
	_bottom_btn.pressed.connect(_on_bottom_pressed)
	_top_btn.pressed.connect(_on_top_pressed)
	_free_flip_btn.toggled.connect(_on_free_flip_toggled)
	_auto_rotate_btn.toggled.connect(_on_auto_rotate_toggled)


func _load_model() -> void:
	for child in _model_pivot.get_children():
		_model_pivot.remove_child(child)
		child.queue_free()
	if model_path.is_empty():
		_stats_label.text = "未指定模型路径"
		return
	var packed := load(model_path) as PackedScene
	if packed == null:
		_stats_label.text = "加载失败: %s" % model_path.get_file()
		push_error("Failed to load model: %s" % model_path)
		return
	var instance := packed.instantiate()
	var holder := Node3D.new()
	holder.name = "ModelHolder"
	holder.add_child(instance)
	_model_pivot.add_child(holder)

	var stats := _collect_bounds_and_stats(instance)
	var bounds: AABB = stats["bounds"]
	if bounds.size != Vector3.ZERO:
		var center := bounds.get_center()
		# Shift model so its center sits at ModelPivot origin for smooth 3D flipping.
		holder.position = -center
		_model_pivot.position = Vector3(0.0, center.y - bounds.position.y + 0.002, 0.0)
		_target_center = _model_pivot.position - Vector3(0.0, 0.22, 0.0)
		var radius := bounds.size.length() * 0.5
		_default_distance = clampf(radius * 2.38, 5.0, 11.0)
		_min_distance = maxf(radius * 1.15, 2.2)
		_max_distance = radius * 5.6
		if not _has_loaded_once:
			_distance = _default_distance
			_has_loaded_once = true
		else:
			_distance = clampf(_distance, _min_distance, _max_distance)
		_goal_distance = _default_distance
		_stats_label.text = (
			"%d 三角面 · %.2f × %.2f × %.2f m"
			% [
				int(stats["triangles"]),
				bounds.size.x,
				bounds.size.z,
				bounds.size.y,
			]
		)
	else:
		_stats_label.text = model_path.get_file()


func _collect_bounds_and_stats(root: Node) -> Dictionary:
	var has_bounds := false
	var merged := AABB()
	var triangles := 0
	var stack: Array[Dictionary] = [{"node": root, "xform": Transform3D.IDENTITY}]

	while not stack.is_empty():
		var item: Dictionary = stack.pop_back()
		var node: Node = item["node"]
		var xform: Transform3D = item["xform"]
		if node is Node3D and node != root:
			xform = xform * (node as Node3D).transform
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			if mi.mesh != null:
				var aabb := xform * mi.get_aabb()
				if not has_bounds:
					merged = aabb
					has_bounds = true
				else:
					merged = merged.merge(aabb)
				for s in range(mi.mesh.get_surface_count()):
					var arrays := mi.mesh.surface_get_arrays(s)
					if arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] != null:
						var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
						triangles += indices.size() / 3
					elif arrays.size() > Mesh.ARRAY_VERTEX and arrays[Mesh.ARRAY_VERTEX] != null:
						var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
						triangles += verts.size() / 3
		for child in node.get_children():
			stack.push_back({"node": child, "xform": xform})

	return {"bounds": merged, "triangles": triangles}


func _on_viewport_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				reset_view()
				return
			_dragging = mb.pressed
			if _dragging:
				_has_transition = false
				_clear_inertia()
			_refresh_border()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_by(-0.45)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_by(0.45)
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_apply_drag_delta(mm.relative, mm.velocity)
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed and _last_touch_id == -1:
			_last_touch_id = st.index
			_dragging = true
			_has_transition = false
			_clear_inertia()
			_refresh_border()
		elif not st.pressed and st.index == _last_touch_id:
			_last_touch_id = -1
			_dragging = false
			_refresh_border()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _last_touch_id:
			_apply_drag_delta(sd.relative, sd.velocity)
	elif event is InputEventPanGesture:
		var pg := event as InputEventPanGesture
		_has_transition = false
		if _free_flip:
			_rotate_pivot(-pg.delta.x * PAN_FLIP_SENSITIVITY, -pg.delta.y * PAN_FLIP_SENSITIVITY)
			_flip_vel_x = -pg.delta.x * PAN_FLIP_SENSITIVITY * 18.0
			_flip_vel_y = -pg.delta.y * PAN_FLIP_SENSITIVITY * 18.0
		else:
			_yaw_deg += pg.delta.x * PAN_SENSITIVITY * 4.0
			_pitch_deg = clampf(
				_pitch_deg - pg.delta.y * PAN_SENSITIVITY * 3.0, MIN_PITCH_DEG, MAX_PITCH_DEG
			)
			_yaw_vel = pg.delta.x * PAN_SENSITIVITY * 30.0
			_pitch_vel = -pg.delta.y * PAN_SENSITIVITY * 22.0
		_apply_camera_transform()
		view_changed.emit(_yaw_deg, _pitch_deg, _distance, _model_pivot.transform.basis)
	elif event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		if mg.factor > 0.0:
			_has_transition = false
			_distance = clampf(_distance / mg.factor, _min_distance, _max_distance)
			_apply_camera_transform()
			view_changed.emit(_yaw_deg, _pitch_deg, _distance, _model_pivot.transform.basis)


func _apply_drag_delta(relative: Vector2, velocity: Vector2) -> void:
	_has_transition = false
	if _free_flip:
		var rx := relative.x * FREE_FLIP_SENSITIVITY
		var ry := relative.y * FREE_FLIP_SENSITIVITY
		_rotate_pivot(rx, ry)
		_flip_vel_x = clampf(velocity.x * FREE_FLIP_SENSITIVITY * 0.55, -7.0, 7.0)
		_flip_vel_y = clampf(velocity.y * FREE_FLIP_SENSITIVITY * 0.55, -7.0, 7.0)
	else:
		_yaw_deg += relative.x * ORBIT_SENSITIVITY
		_pitch_deg = clampf(
			_pitch_deg + relative.y * ORBIT_SENSITIVITY, MIN_PITCH_DEG, MAX_PITCH_DEG
		)
		_yaw_vel = clampf(velocity.x * ORBIT_SENSITIVITY * 0.45, -360.0, 360.0)
		_pitch_vel = clampf(velocity.y * ORBIT_SENSITIVITY * 0.45, -240.0, 240.0)
	_apply_camera_transform()
	view_changed.emit(_yaw_deg, _pitch_deg, _distance, _model_pivot.transform.basis)


func _rotate_pivot(angle_y_rad: float, angle_x_rad: float) -> void:
	var cam_right := _camera.global_transform.basis.x.normalized()
	var rot_y := Quaternion(Vector3.UP, angle_y_rad)
	var rot_x := Quaternion(cam_right, angle_x_rad)
	var current := _model_pivot.transform.basis.orthonormalized().get_rotation_quaternion()
	var updated := (rot_x * rot_y * current).normalized()
	_model_pivot.transform.basis = Basis(updated)


func _zoom_by(step: float) -> void:
	_has_transition = false
	_distance = clampf(_distance + step, _min_distance, _max_distance)
	_apply_camera_transform()
	view_changed.emit(_yaw_deg, _pitch_deg, _distance, _model_pivot.transform.basis)


func _apply_camera_transform() -> void:
	var yaw := deg_to_rad(_yaw_deg)
	var pitch := deg_to_rad(_pitch_deg)
	var offset := (
		Vector3(
			cos(pitch) * cos(yaw),
			sin(pitch),
			cos(pitch) * sin(yaw),
		)
		* _distance
	)
	_camera.global_position = _target_center + offset
	_camera.look_at(_target_center, Vector3.UP)


func _clear_inertia() -> void:
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_flip_vel_x = 0.0
	_flip_vel_y = 0.0


func _on_bottom_pressed() -> void:
	_clear_inertia()
	if _free_flip:
		_goal_basis = Basis(Vector3.RIGHT, PI) * Basis(Vector3.UP, deg_to_rad(32.0))
	else:
		_goal_yaw_deg = 32.0
		_goal_pitch_deg = -42.0
	_goal_distance = _default_distance * 1.05
	_has_transition = true


func _on_top_pressed() -> void:
	_clear_inertia()
	if _free_flip:
		_goal_basis = Basis(Vector3.RIGHT, -PI * 0.44) * Basis(Vector3.UP, deg_to_rad(90.0))
	else:
		_goal_yaw_deg = 90.0
		_goal_pitch_deg = 74.0
	_goal_distance = _default_distance * 1.02
	_has_transition = true


func _on_free_flip_toggled(enabled: bool) -> void:
	_free_flip = enabled
	_clear_inertia()
	_has_transition = false
	_turntable.visible = not enabled
	if enabled:
		_hint_label.text = "自由翻转已开启 · 任意方向 360° 翻转 · 双击复位"
	else:
		_model_pivot.transform.basis = Basis.IDENTITY
		_hint_label.text = "拖拽/双指滑动翻转 · 滚轮/捏合缩放 · 双击复位"
		_apply_camera_transform()


func _on_auto_rotate_toggled(enabled: bool) -> void:
	_auto_rotate = enabled


func _on_viewport_mouse_entered() -> void:
	_hovered = true
	_refresh_border()


func _on_viewport_mouse_exited() -> void:
	_hovered = false
	_refresh_border()


func _refresh_border() -> void:
	if _dragging or _hovered:
		add_theme_stylebox_override("panel", _card_style_active)
	else:
		add_theme_stylebox_override("panel", _card_style_idle)


func _angle_diff_deg(from_deg: float, to_deg: float) -> float:
	return wrapf(to_deg - from_deg, -180.0, 180.0)


func _lerp_angle_deg(from_deg: float, to_deg: float, weight: float) -> float:
	return from_deg + _angle_diff_deg(from_deg, to_deg) * weight
