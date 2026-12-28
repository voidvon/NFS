extends RefCounted

## One static, sparse index for both the asphalt shaders and player suspension.
## Centres are at least 64 m apart, so a 32 m view never needs a list of uniforms.
const SPACING := 64.0

class Pit:
	var center: Vector3
	var radius: float
	var material: ShaderMaterial
	var surface: String

	# Sweep the wheel between physics ticks. A fast car can travel more than
	# a whole pothole diameter in one tick. Ignore jumps between road levels.
	func wheel_dip(previous: Vector3, contact: Vector3) -> float:
		if absf(contact.y - center.y) > 0.65:
			return 0.0
		var offset := Vector2(center.x - contact.x, center.z - contact.z)
		var back := Vector2(previous.x - contact.x, previous.z - contact.z)
		var length_sq := back.length_squared()
		if length_sq > 0.000001 and length_sq < 9.0 and absf(previous.y - contact.y) < 0.65:
			offset -= back * clampf(offset.dot(back) / length_sq, 0.0, 1.0)
		var depth := lerpf(0.01, 0.03, (radius - 0.15) / 0.25)
		return depth * (1.0 - smoothstep(0.04, 1.0, offset.length_squared() / (radius * radius)))


var _cells: Dictionary[Vector2i, Pit] = {}
var _visible: Pit


func _cell(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / SPACING), floori(p.z / SPACING))


func nearby(p: Vector3, distance: float) -> Pit:
	var cell := _cell(p)
	for z in range(cell.y - 1, cell.y + 2):
		for x in range(cell.x - 1, cell.x + 2):
			var pit: Pit = _cells.get(Vector2i(x, z))
			if pit != null and pit.center.distance_squared_to(p) < distance * distance:
				return pit
	return null


func place(
	centerline: Vector3, right: Vector3, half_width: float, rng: RandomNumberGenerator,
	material: ShaderMaterial, chunk: Node3D = null
) -> void:
	# Offset from the lane centre towards a wheel path, clear of paint and kerbs.
	var lanes := 3 if half_width >= 9.9 else (2 if half_width >= 7.5 else 1)
	var lane_width := (half_width - 0.58) / lanes
	var lane_center := (rng.randi_range(0, 2 * lanes - 1) + 0.5 - lanes) * lane_width
	var offset := minf(lane_width * 0.23, rng.randf_range(0.64, 0.9))
	var pos := centerline + right * (lane_center + (offset if rng.randi() & 1 else -offset))
	var radius := rng.randf_range(0.19, 0.4)
	var key := _cell(pos)
	if _cells.has(key) or nearby(pos, SPACING) != null:
		return
	var pit := Pit.new()
	pit.center = pos
	pit.radius = radius
	pit.material = material
	pit.surface = "city_asphalt" if chunk != null else "track_asphalt"
	_cells[key] = pit
	if chunk != null:
		chunk.tree_exiting.connect(func(): _cells.erase(key), CONNECT_ONE_SHOT)


func update_view(camera_pos: Vector3) -> void:
	var pit := nearby(camera_pos, SPACING * 0.5)
	if pit == _visible:
		return
	if _visible != null:
		_visible.material.set_shader_parameter("pothole", Vector4.ZERO)
	_visible = pit
	if pit != null:
		var p := pit.center
		pit.material.set_shader_parameter("pothole", Vector4(p.x, p.y, p.z, pit.radius))
