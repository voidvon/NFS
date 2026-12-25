extends Camera3D

@export var target: Vector3 = Vector3(0.1, 0.65, 0.0)
@export var distance: float = 5.8
@export var min_distance: float = 2.2
@export var max_distance: float = 16.0
@export var yaw_deg: float = 35.0
@export var pitch_deg: float = 16.0
@export var orbit_speed: float = 0.35
@export var pan_speed: float = 0.005
@export var zoom_step: float = 0.6

var _dragging_orbit: bool = false
var _dragging_pan: bool = false
var _default_target: Vector3
var _default_distance: float
var _default_yaw: float
var _default_pitch: float


func _ready() -> void:
	_default_target = target
	_default_distance = distance
	_default_yaw = yaw_deg
	_default_pitch = pitch_deg
	_update_transform()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging_orbit = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_RIGHT or mb.button_index == MOUSE_BUTTON_MIDDLE:
			_dragging_pan = mb.pressed
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			distance = clampf(distance - zoom_step, min_distance, max_distance)
			_update_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			distance = clampf(distance + zoom_step, min_distance, max_distance)
			_update_transform()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging_orbit:
			yaw_deg -= mm.relative.x * orbit_speed
			pitch_deg = clampf(pitch_deg + mm.relative.y * orbit_speed, -5.0, 82.0)
			_update_transform()
		elif _dragging_pan:
			var right := global_transform.basis.x
			var up := global_transform.basis.y
			target -= right * mm.relative.x * pan_speed * distance * 0.25
			target += up * mm.relative.y * pan_speed * distance * 0.25
			_update_transform()
	elif event.is_action_pressed("reset_camera"):
		target = _default_target
		distance = _default_distance
		yaw_deg = _default_yaw
		pitch_deg = _default_pitch
		_update_transform()


func _update_transform() -> void:
	var yaw := deg_to_rad(yaw_deg)
	var pitch := deg_to_rad(pitch_deg)
	var offset := (
		Vector3(
			cos(pitch) * cos(yaw),
			sin(pitch),
			cos(pitch) * sin(yaw),
		)
		* distance
	)
	global_position = target + offset
	look_at(target, Vector3.UP)
