extends RefCounted

## One repeating architectural bay per array layer. Each linear channel is a
## light-weighted coverage: plaster/brick, stone trim, glass, painted metal.
## Bake the recess shadows once, so a distant block costs the same two texture
## reads as a close one, without individual window meshes or additional passes.
const WALL := Color(1, 0, 0, 0)
const STONE := Color(0, 1, 0, 0)
const GLASS := Color(0, 0, 1, 0)
const METAL := Color(0, 0, 0, 1)
const SIZE := 128

# Window tint, trim, indoor light and masonry texture. UV2 stores the
# array layer and the masonry index, both constant across a whole wall.
const STYLES := {
	"brick_warm": ["3e4a4f", "decbb2", 0.83, 1],
	"coastal_stucco": ["425865", "ede9df", 0.85, 0],
	"modern_light": ["435664", "e7e6df", 0.87, 0],
	"modern_glass": ["47637b", "b7ccd5", 0.73, 2],
	"office_fins": ["3e5966", "ced6d6", 0.73, 2],
	"concrete_port": ["3a505d", "aeb6b7", 0.55, 0],
	"hangar": ["374f5d", "9ca8af", 0.55, 3],
	"lobby": ["2c414d", "dad6cb", 1.12, 2],
}

var _bay: Image
var layers := {}


func configure(material: ShaderMaterial) -> void:
	var images: Array[Image] = []
	var glass := PackedVector4Array()
	var trim := PackedVector3Array()
	for style: String in STYLES:
		var params: Array = STYLES[style]
		var pane := Color(params[0]).srgb_to_linear()
		var frame := Color(params[1]).srgb_to_linear()
		layers[style] = Vector2(images.size(), params[3])
		images.append(_make_image(style))
		glass.append(Vector4(pane.r, pane.g, pane.b, params[2]))
		trim.append(Vector3(frame.r, frame.g, frame.b))
	var bays := Texture2DArray.new()
	bays.create_from_images(images)
	material.set_shader_parameter("bay", bays)
	material.set_shader_parameter("glass_palette", glass)
	material.set_shader_parameter("trim_palette", trim)
	_bay = null


func _make_image(style: String) -> Image:
	_bay = Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	_bay.fill(WALL)
	match style:
		"brick_warm":
			_minnan()
		"modern_light":
			_apartment()
		"coastal_stucco":
			_loggia()
		"modern_glass", "office_fins":
			_curtain_wall(style == "office_fins")
		"concrete_port", "hangar":
			_warehouse(style == "hangar")
		"lobby":
			_shopfront()
	_bay.generate_mipmaps()
	return _bay


func _rect(x: int, y: int, width: int, height: int, channel: Color, light := 1.0) -> void:
	_bay.fill_rect(Rect2i(x, y, width, height), channel * light)


func _band(y: int, height: int, channel: Color, light := 1.0) -> void:
	_rect(0, y, SIZE, height, channel, light)


# Recessed casement with a darker reveal, transom and sill. Rectangles use
# absolute bay coordinates, with y = 0 at the top of the storey.
func _frame(x: int, y: int, w: int, h: int, lights: int) -> void:
	_rect(x, y, w, h, METAL, 0.27)
	_rect(x + 3, y + 3, w - 6, h - 6, GLASS, 0.48)
	_rect(x + 5, y + 9, w - 9, h - 13, GLASS, 0.82)
	_rect(x + 5, y + 14, w - 9, h - 18, GLASS)
	_rect(x + 2, y + 20, w - 4, 2, METAL, 0.50)
	_rect(x + 2, y + 22, w - 4, 1, STONE, 0.27)
	for i in range(1, lights):
		var bar := x + roundi(float(w * i) / lights)
		_rect(bar - 1, y + 2, 2, h - 4, METAL, 0.46)
		_rect(bar + 1, y + 3, 1, h - 6, STONE, 0.35)
	_rect(x, y + h, w, 2, STONE, 0.95)
	_rect(x, y + h + 2, w, 3, METAL, 0.6)


func _minnan() -> void:
	_band(0, 9, WALL, 0.64)
	_band(0, 4, WALL, 0.36)
	# Paired tall windows with pale stone surrounds and shallow segmental arches.
	for x in [18, 68]:
		_rect(x + 2, 32, 42, 67, WALL, 0.43)
		_rect(x + 1, 32, 40, 67, STONE, 0.63)
		for i in 42:
			var lift := roundi(8.0 * (1.0 - pow((i - 20.5) / 20.5, 2)))
			_rect(x + i, 31 - lift, 1, 8 + lift, STONE, 0.82)
			if i >= 4 and i < 38:
				_rect(x + i, 37 - lift, 1, 3 + lift, METAL, 0.42)
		_frame(x + 4, 37, 34, 56, 2)
		_rect(x - 2, 98, 46, 4, STONE)
		_rect(x, 102, 45, 4, WALL, 0.41)
	_band(119, 3, WALL, 0.68)
	_band(124, 4, STONE, 0.80)


func _apartment() -> void:
	_band(0, 8, WALL, 0.77)
	_band(0, 3, WALL, 0.43)
	_rect(8, 21, 86, 77, STONE, 0.78)
	_frame(11, 24, 80, 68, 3)
	_rect(7, 97, 89, 4, STONE)
	_rect(8, 101, 89, 4, WALL, 0.47)
	# Screened service shaft, with a louvred grille at the slab edge.
	_rect(102, 0, 20, 128, METAL, 0.67)
	_rect(105, 0, 16, 128, METAL)
	_rect(105, 25, 14, 52, GLASS, 0.58)
	# Condenser case, fan and louvres share the existing bay mask.
	_rect(94, 85, 33, 26, WALL, 0.34)
	_rect(94, 82, 32, 23, STONE, 0.78)
	_rect(94, 82, 32, 2, STONE)
	for y in range(-8, 9):
		var r := roundi(sqrt(72 - y * y))
		_rect(105 - r, 94 + y, 2 * r + 1, 1, METAL, 0.53 if y % 2 else 1.0)
	_rect(103, 92, 5, 5, STONE, 0.54)
	for y in range(87, 102, 3):
		_rect(116, y, 7, 1, METAL)
	_band(120, 3, WALL, 0.56)
	_band(123, 5, STONE, 0.92)


func _loggia() -> void:
	_band(0, 112, WALL, 0.48)
	_band(0, 30, WALL, 0.26)
	_frame(16, 15, 96, 93, 4)
	_rect(0, 0, 9, 114, STONE, 0.92)
	_rect(9, 0, 5, 114, WALL, 0.32)
	_rect(119, 0, 9, 114, STONE, 0.92)
	for x in range(10, 119, 7):
		_rect(x, 77, 2, 32, METAL, 0.42)
		_rect(x + 2, 77, 1, 32, STONE, 0.47)
	_band(74, 1, STONE)
	_band(75, 3, METAL, 0.53)
	_band(105, 3, METAL)
	_band(108, 4, STONE)
	_band(112, 11, WALL)
	_band(123, 5, STONE, 0.57)


func _curtain_wall(fins: bool) -> void:
	_band(0, 128, METAL)
	_band(0, 6, METAL, 0.32)
	_band(6, 87, GLASS, 0.95)
	_band(6, 7, GLASS, 0.56)
	_band(93, 2, METAL, 0.38)
	_band(95, 1, STONE, 0.63)
	_band(96, 19, WALL, 0.63)
	_band(115, 4, METAL, 0.42)
	_band(119, 3, STONE, 0.70 if fins else 0.30)
	for x in range(0, 128, 32 if fins else 64):
		_rect(x, 0, 2, 118, METAL, 0.32)
		_rect(x + 2, 0, 1, 118, STONE, 0.54)
	if fins:
		_rect(0, 0, 7, 128, STONE, 0.85)
		_rect(7, 0, 4, 128, METAL)
		_rect(11, 6, 7, 87, GLASS, 0.40)
	else:
		_band(27, 2, METAL, 0.56)
		_band(29, 1, STONE, 0.36)


func _warehouse(hangar: bool) -> void:
	_band(0, 8, WALL, 0.57)
	_band(0, 3, METAL)
	_rect(0, 0, 6, 128, METAL)
	_rect(6, 0, 2, 128, WALL, 0.48)
	_frame(12, 14, 110, 29, 6)
	_rect(11, 53, 112, 75, METAL, 0.49)
	_rect(14, 57, 106, 71, WALL, 0.70)
	for y in range(60, 128, 4 if hangar else 8):
		_rect(14, y, 106, 1, METAL)
	_rect(65, 57, 2, 71, METAL)
	_band(124, 4, METAL, 0.58)


func _shopfront() -> void:
	_band(0, 128, WALL, 0.75)
	_band(0, 4, STONE)
	_band(4, 3, WALL, 0.38)
	_band(18, 2, METAL, 0.51)
	_band(20, 3, STONE, 0.90)
	_rect(10, 23, 108, 96, METAL, 0.33)
	_frame(15, 28, 98, 86, 4)
	_rect(40, 50, 48, 72, METAL, 0.45)
	for x in [43, 66]:
		_rect(x, 52, 20, 66, GLASS, 0.74)
		_rect(x, 90, 20, 2, STONE, 0.44)
	for x in [0, 118]:
		_rect(x, 23, 10, 96, STONE, 0.69)
	for y in range(31, 119, 16):
		for x in [0, 118]:
			_rect(x, y, 10, 1, WALL, 0.48)
	_band(120, 2, STONE, 0.78)
	_band(122, 6, METAL)
