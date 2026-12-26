extends Control

const MODELS_DIR: String = "res://assets/models"
const CAR_ORDER: Array[String] = [
	"FERRARI_488_CHALLENGE_EVO",
	"AMG_GT_BLACK_SERIES",
	"BMWM3GTRE46",
	"BMWM3GTR",
	"911GT2",
	"911TURBO",
	"997S",
]
const CAR_META: Dictionary = {
	"FERRARI_488_CHALLENGE_EVO":
	{
		"name": "法拉利 488 Challenge Evo",
		"badge": "A8 · 488 Challenge Evo",
		"accent": Color(0.92, 0.14, 0.16, 1.0),
	},
	"AMG_GT_BLACK_SERIES":
	{
		"name": "梅赛德斯-AMG GT Black Series",
		"badge": "A8 · GT Black Series",
		"accent": Color(0.95, 0.42, 0.14, 1.0),
	},
	"BMWM3GTRE46":
	{
		"name": "BMW M3 GTR E46",
		"badge": "E46 赛道版",
		"accent": Color(0.27, 0.58, 1.0, 1.0),
	},
	"BMWM3GTR":
	{
		"name": "BMW M3 GTR",
		"badge": "街道版",
		"accent": Color(0.32, 0.80, 0.88, 1.0),
	},
	"911GT2":
	{
		"name": "Porsche 911 GT2",
		"badge": "911 GT2",
		"accent": Color(0.95, 0.48, 0.25, 1.0),
	},
	"911TURBO":
	{
		"name": "Porsche 911 Turbo S",
		"badge": "911 Turbo S",
		"accent": Color(0.38, 0.66, 1.0, 1.0),
	},
	"997S":
	{
		"name": "Porsche 911 Carrera S",
		"badge": "997 Carrera S",
		"accent": Color(0.35, 0.84, 0.64, 1.0),
	},
}

var _cars: Array[Dictionary] = []
var _tab_buttons: Array[Button] = []
var _current_index: int = 0
var _button_group: ButtonGroup = ButtonGroup.new()

@onready var _switcher_row: HBoxContainer = $RootMargin/RootVBox/SwitcherBar/SwitcherScroll/TabsRow
@onready var _counter_label: Label = $RootMargin/RootVBox/TopBar/NavRow/CounterLabel
@onready var _prev_btn: Button = $RootMargin/RootVBox/TopBar/NavRow/PrevBtn
@onready var _next_btn: Button = $RootMargin/RootVBox/TopBar/NavRow/NextBtn
@onready var _viewer_card: Control = $RootMargin/RootVBox/ViewerCard


func _ready() -> void:
	_discover_cars()
	_build_tabs()
	_prev_btn.pressed.connect(_on_prev_pressed)
	_next_btn.pressed.connect(_on_next_pressed)
	if not _cars.is_empty():
		_select_car(0)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("reset_camera"):
		_viewer_card.reset_view()
	elif event.is_action_pressed("switch_car"):
		_on_next_pressed()
	elif event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if key.keycode == KEY_LEFT:
			_on_prev_pressed()
		elif key.keycode == KEY_RIGHT:
			_on_next_pressed()
		elif key.keycode == KEY_SPACE:
			_viewer_card.toggle_auto_rotate()


func _discover_cars() -> void:
	_cars.clear()
	var found: Dictionary = {}
	var dir := DirAccess.open(MODELS_DIR)
	if dir != null:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while not fname.is_empty():
			if not dir.current_is_dir():
				var clean := fname
				if clean.ends_with(".remap"):
					clean = clean.trim_suffix(".remap")
				elif clean.ends_with(".import"):
					clean = clean.trim_suffix(".import")
				if clean.to_lower().ends_with(".glb"):
					var id := clean.get_basename()
					var path := MODELS_DIR.path_join(clean)
					if not found.has(id) and ResourceLoader.exists(path):
						found[id] = path
			fname = dir.get_next()
		dir.list_dir_end()
	for id in CAR_ORDER:
		if not found.has(id):
			var path := MODELS_DIR.path_join("%s.glb" % id)
			if ResourceLoader.exists(path):
				found[id] = path

	for id in CAR_ORDER:
		if found.has(id):
			_cars.append(_make_car_entry(id, found[id]))
			found.erase(id)

	var extras := found.keys()
	extras.sort()
	for id in extras:
		_cars.append(_make_car_entry(str(id), found[id]))


func _make_car_entry(id: String, path: String) -> Dictionary:
	var meta: Dictionary = CAR_META.get(id, {})
	return {
		"id": id,
		"path": path,
		"name": str(meta.get("name", id)),
		"badge": str(meta.get("badge", id)),
		"accent": meta.get("accent", Color(0.28, 0.62, 1.0, 1.0)),
	}


func _build_tabs() -> void:
	for child in _switcher_row.get_children():
		child.queue_free()
	_tab_buttons.clear()

	for i in range(_cars.size()):
		var car: Dictionary = _cars[i]
		var btn := Button.new()
		btn.text = str(car["name"])
		btn.toggle_mode = true
		btn.button_group = _button_group
		btn.custom_minimum_size = Vector2(0, 34)
		btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		btn.pressed.connect(_on_tab_pressed.bind(i))
		_switcher_row.add_child(btn)
		_tab_buttons.append(btn)

	var multi := _cars.size() > 1
	_prev_btn.disabled = not multi
	_next_btn.disabled = not multi


func _select_car(index: int) -> void:
	if _cars.is_empty():
		return
	_current_index = posmod(index, _cars.size())
	var car: Dictionary = _cars[_current_index]
	(
		_viewer_card
		. set_model(
			str(car["path"]),
			str(car["name"]),
			str(car["badge"]),
			car["accent"] as Color,
		)
	)
	for i in range(_tab_buttons.size()):
		_tab_buttons[i].set_pressed_no_signal(i == _current_index)
	_counter_label.text = "%d / %d" % [_current_index + 1, _cars.size()]


func _on_tab_pressed(index: int) -> void:
	_select_car(index)


func _on_prev_pressed() -> void:
	_select_car(_current_index - 1)


func _on_next_pressed() -> void:
	_select_car(_current_index + 1)
