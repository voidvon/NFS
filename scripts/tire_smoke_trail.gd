class_name TireSmokeTrail
extends MultiMeshInstance3D

# Exhaust and tire smoke share one draw per active car and a single density map.
const MAX_PUFFS_PLAYER_DESKTOP := 32
const MAX_PUFFS_AI_DESKTOP := 14
const MAX_PUFFS_PLAYER_WEB := 22
const MAX_PUFFS_AI_WEB := 10

static var _shared_density: ImageTexture
var smoke_material: ShaderMaterial
var _mm: MultiMesh
var _is_player := true
var _is_lean := false
var _head := 0
var _smoke_time := 0.0
var _expires_at := 0.0
var _emit_accum: Array[float] = [1.0, 0.65]
var _seed_counter := 1


static func _build_density() -> ImageTexture:
	# A soft envelope keeps the noisy edges transparent at every rotation.
	const SIZE := 128
	var noise := FastNoiseLite.new()
	noise.seed = 8123
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.035
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = 4
	var bytes := noise.get_image(SIZE, SIZE).get_data()
	for y in range(SIZE):
		var dy := (y + 0.5) * (2.0 / SIZE) - 1.0
		for x in range(SIZE):
			var dx := (x + 0.5) * (2.0 / SIZE) - 1.0
			var i := y * SIZE + x
			var n := bytes[i] / 255.0
			var edge := 1.0 - smoothstep(0.0, 0.94, dx * dx + dy * dy)
			var density := edge * (0.20 + 0.80 * smoothstep(0.15, 0.90, n))
			bytes[i] = int(255.0 * density)
	var img := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_R8, bytes)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


func configure(is_player_car: bool) -> void:
	_is_player = is_player_car


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	global_transform = Transform3D.IDENTITY
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_is_lean = OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web")

	if _shared_density == null:
		_shared_density = _build_density()
	smoke_material = ShaderMaterial.new()
	smoke_material.shader = preload("res://shaders/tire_smoke.gdshader")
	smoke_material.set_shader_parameter("smoke_tex", _shared_density)

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	_mm.mesh = QuadMesh.new()
	if _is_player:
		_mm.instance_count = MAX_PUFFS_PLAYER_WEB if _is_lean else MAX_PUFFS_PLAYER_DESKTOP
	else:
		_mm.instance_count = MAX_PUFFS_AI_WEB if _is_lean else MAX_PUFFS_AI_DESKTOP
	_mm.visible_instance_count = 0
	multimesh = _mm
	material_override = smoke_material
	# Allow for shader displacement beyond the source transforms.
	extra_cull_margin = 3.0
	visible = false


func set_lighting(
	p_sun_dir: Vector3,
	p_sun_color: Color,
	p_ambient_color: Color,
	p_ground_shadow: Color
) -> void:
	if smoke_material == null:
		return
	var sd := p_sun_dir.normalized() if p_sun_dir.length_squared() > 0.001 else Vector3(0.45, 0.72, 0.52).normalized()
	smoke_material.set_shader_parameter("sun_dir", sd)
	smoke_material.set_shader_parameter("sun_color", p_sun_color)
	smoke_material.set_shader_parameter("ambient_color", p_ambient_color)
	smoke_material.set_shader_parameter("ground_shadow_color", p_ground_shadow)


func clear_smoke() -> void:
	_head = 0
	_emit_accum[0] = 1.0
	_emit_accum[1] = 0.65
	_smoke_time = 0.0
	_expires_at = 0.0
	if _mm != null:
		_mm.visible_instance_count = 0
		smoke_material.set_shader_parameter("smoke_time", 0.0)
	visible = false


func advance_time(delta: float) -> void:
	_smoke_time += delta
	if _smoke_time >= _expires_at:
		clear_smoke()
	else:
		smoke_material.set_shader_parameter("smoke_time", _smoke_time)


func emit_launch_smoke(
	delta: float,
	left_pos: Vector3,
	right_pos: Vector3,
	car_back: Vector3,
	road_up: Vector3,
	strength: float,
	tail_glow: float,
	wetness: float,
	exhaust: bool
) -> void:
	var rate := (9.0 if _is_player else 3.8) if exhaust else (12.0 if _is_player else 5.0)
	if not _is_lean:
		rate *= 1.35
	rate *= 0.45 + 0.55 * strength
	var right := road_up.cross(car_back).normalized()
	var frame := Basis(right, road_up, right.cross(road_up))
	var intensity := strength * lerpf(1.0, 0.88 if exhaust else 0.68, wetness)
	for side in range(2):
		# Stagger outlets. Never build up a backlog of emissions on a slow frame.
		_emit_accum[side] += minf(delta * rate, 1.0)
		if _emit_accum[side] < 1.0:
			continue
		_emit_accum[side] -= 1.0
		_seed_counter = (_seed_counter + 1) & 0x7FFF
		var variation := fposmod(float(_seed_counter) * 0.6180339887 + side * 0.127, 1.0)
		var life := lerpf(0.46, 0.60, variation) if exhaust else lerpf(0.62, 1.02, strength)
		var speed := 1.6 + strength if exhaust else 1.4 + strength * 2.2
		var pos := left_pos if side == 0 else right_pos
		# COLOR.b marks the source so exhaust can fade independently during launch.
		_mm.set_instance_transform(_head, Transform3D(frame, pos))
		_mm.set_instance_color(_head, Color(intensity, tail_glow, float(exhaust), strength))
		_mm.set_instance_custom_data(_head, Color(_smoke_time, life, -speed if side == 0 else speed, variation))
		_head = (_head + 1) % _mm.instance_count
		if _mm.visible_instance_count < _mm.instance_count:
			_mm.visible_instance_count += 1
		_expires_at = maxf(_expires_at, _smoke_time + life)
		visible = true
