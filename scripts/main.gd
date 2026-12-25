extends Node3D

const CAR_MODELS: Array[String] = [
	"res://assets/models/BMWM3GTRE46.glb",
	"res://assets/models/BMWM3GTR.glb",
]

var _car_index: int = 0
var _current_car: Node = null

@onready var _car_root: Node3D = $CarRoot
@onready var _status_label: Label = $HUD/StatusLabel


func _ready() -> void:
	_load_car(_car_index)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("switch_car"):
		_car_index = (_car_index + 1) % CAR_MODELS.size()
		_load_car(_car_index)


func _load_car(index: int) -> void:
	if _current_car != null:
		_current_car.queue_free()
		_current_car = null
	var model_path := CAR_MODELS[index]
	var scene := load(model_path) as PackedScene
	if scene == null:
		_status_label.text = "Failed to load: %s" % model_path
		push_error("Failed to load car model: %s" % model_path)
		return
	_current_car = scene.instantiate()
	_car_root.add_child(_current_car)
	var car_name := model_path.get_file().get_basename()
	var hints := "Left-drag: Orbit  Right-drag: Pan  Scroll: Zoom  Tab: Switch  R: Reset"
	_status_label.text = "%s  |  %s" % [car_name, hints]
