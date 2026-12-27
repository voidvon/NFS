class_name TireSmokeTrail
extends MultiMeshInstance3D

# World-space GPU-animated rear-tire burnout & launch smoke (1 draw call/car, 0 bundle bytes).
# Synthesizes a shared 256x256 (4 x 128x128) domain-warped turbulent smoke atlas once in RAM
# with pre-baked 3D billow normals (G, B) and optical thickness (A) for realistic volume shading.

const MAX_PUFFS_PLAYER_DESKTOP: int = 56
const MAX_PUFFS_AI_DESKTOP: int = 24
const MAX_PUFFS_PLAYER_WEB: int = 34
const MAX_PUFFS_AI_WEB: int = 14
const ZERO_XFORM: Transform3D = Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)

static var _shared_smoke_atlas: ImageTexture = null

var smoke_material: ShaderMaterial

var _max_puffs: int = MAX_PUFFS_PLAYER_DESKTOP
var _is_player: bool = true
var _is_lean: bool = false
var _head: int = 0
var _smoke_time: float = 0.0
var _last_emit_time: float = -10.0
var _emit_accum: Array[float] = [0.0, 0.37]
var _next_gap: Array[float] = [0.85, 1.12]
var _emit_count: Array[int] = [0, 1]
var _max_active_lifetime: float = 1.25
var _seed_counter: int = 1
var _mm: MultiMesh


static func get_shared_smoke_atlas() -> ImageTexture:
	if _shared_smoke_atlas == null:
		_shared_smoke_atlas = _build_smoke_atlas()
	return _shared_smoke_atlas


static func _build_smoke_atlas() -> ImageTexture:
	# 256x256 RGBA8 atlas (4 tiles of 128x128):
	#   Tiles 0 & 1 (top row): Dense domain-warped cauliflower rubber-smoke billows
	#   Tiles 2 & 3 (bottom row): Airy curling wispy smoke tendrils with open negative space
	# Channels:
	#   R = turbulent smoke alpha/density (erodes organically as particles age)
	#   G = tangent-space normal X (0.5 = flat)
	#   B = tangent-space normal Y (0.5 = flat)
	#   A = optical thickness (higher in core billows, thinner on translucent rim wisps)
	const ATLAS_SZ: int = 256
	const TILE_SZ: int = 128
	var bytes := PackedByteArray()
	bytes.resize(ATLAS_SZ * ATLAS_SZ * 4)

	var n_warp_x := FastNoiseLite.new()
	n_warp_x.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_warp_x.frequency = 0.036
	n_warp_x.fractal_type = FastNoiseLite.FRACTAL_FBM
	n_warp_x.fractal_octaves = 3

	var n_warp_y := FastNoiseLite.new()
	n_warp_y.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_warp_y.frequency = 0.036
	n_warp_y.fractal_type = FastNoiseLite.FRACTAL_FBM
	n_warp_y.fractal_octaves = 3

	var n_billow := FastNoiseLite.new()
	n_billow.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_billow.frequency = 0.052
	n_billow.fractal_type = FastNoiseLite.FRACTAL_FBM
	n_billow.fractal_octaves = 4
	n_billow.fractal_gain = 0.56

	var n_detail := FastNoiseLite.new()
	n_detail.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_detail.frequency = 0.135
	n_detail.fractal_type = FastNoiseLite.FRACTAL_FBM
	n_detail.fractal_octaves = 3
	n_detail.fractal_gain = 0.52

	var dens_buf := PackedFloat32Array()
	dens_buf.resize(TILE_SZ * TILE_SZ)
	var height_buf := PackedFloat32Array()
	height_buf.resize(TILE_SZ * TILE_SZ)

	for tile_idx in range(4):
		var is_wisp := tile_idx >= 2
		var ox := (tile_idx % 2) * TILE_SZ
		var oy := (tile_idx / 2) * TILE_SZ

		n_warp_x.seed = 2111 + tile_idx * 733
		n_warp_y.seed = 5437 + tile_idx * 919
		n_billow.seed = 8123 + tile_idx * 1109
		n_detail.seed = 13217 + tile_idx * 1451

		var wx_b := n_warp_x.get_image(TILE_SZ, TILE_SZ).get_data()
		var wy_b := n_warp_y.get_image(TILE_SZ, TILE_SZ).get_data()
		var bl_b := n_billow.get_image(TILE_SZ, TILE_SZ).get_data()
		var dt_b := n_detail.get_image(TILE_SZ, TILE_SZ).get_data()

		var rng := RandomNumberGenerator.new()
		rng.seed = 29101 + tile_idx * 827

		# Asymmetric cluster of varied-size turbulent eddies (never a uniform symmetric circle).
		var lobes: Array[Vector4] = []
		var lobe_count := 7 if is_wisp else 9
		for li in range(lobe_count):
			var ang := float(li) * (TAU / float(lobe_count)) + rng.randf_range(-0.42, 0.42)
			var dist := rng.randf_range(0.04, 0.25) if li > 0 else rng.randf_range(0.0, 0.08)
			var lx := 0.5 + cos(ang) * dist
			var ly := 0.5 + sin(ang) * dist
			var lr := rng.randf_range(0.15, 0.28) if is_wisp else rng.randf_range(0.17, 0.31)
			var lw := rng.randf_range(0.55, 1.05)
			lobes.append(Vector4(lx, ly, lr, lw))

		dens_buf.fill(0.0)
		height_buf.fill(0.0)

		var warp_px := 18.0 if is_wisp else 14.5
		for ty in range(TILE_SZ):
			var v := (float(ty) + 0.5) / float(TILE_SZ)
			for tx in range(TILE_SZ):
				var u := (float(tx) + 0.5) / float(TILE_SZ)
				var raw_idx := ty * TILE_SZ + tx

				# Domain warp coordinates to carve curling fluid eddies & jagged wispy filaments.
				var wdx := (float(wx_b[raw_idx]) / 255.0 - 0.5) * 2.0
				var wdy := (float(wy_b[raw_idx]) / 255.0 - 0.5) * 2.0
				var sx := clampi(tx + int(roundf(wdx * warp_px)), 0, TILE_SZ - 1)
				var sy := clampi(ty + int(roundf(wdy * warp_px)), 0, TILE_SZ - 1)
				var s_idx := sy * TILE_SZ + sx

				# Secondary subtle swirl warp for fine curling edges.
				var wu := clampf(u + wdx * (0.11 if is_wisp else 0.085), 0.0, 1.0)
				var wv := clampf(v + wdy * (0.11 if is_wisp else 0.085), 0.0, 1.0)

				var dx0 := (u - 0.5) * 2.0
				var dy0 := (v - 0.5) * 2.0
				var radial := sqrt(dx0 * dx0 + dy0 * dy0)
				if radial >= 0.97:
					continue
				var outer_cut := 1.0 - smoothstep(0.62, 0.96, radial)

				var lobe_val := 0.0
				var lobe_peak := 0.0
				for lb in lobes:
					var ddx := wu - lb.x
					var ddy := wv - lb.y
					var d2 := (ddx * ddx + ddy * ddy) / maxf(lb.z * lb.z, 0.008)
					if d2 < 1.0:
						var w := 1.0 - d2
						var contrib := w * w * lb.w
						lobe_val += contrib * 0.42
						lobe_peak = maxf(lobe_peak, contrib)

				var nb := float(bl_b[s_idx]) / 255.0
				var nd := float(dt_b[s_idx]) / 255.0
				# Billowy ridge inversion creates crisp rounded smoke puffs with darker crevices.
				var billow := 1.0 - absf(nb * 2.0 - 1.0)
				var ridge := billow * 0.62 + nd * 0.38

				var base_shape := clampf(lobe_val * 0.68 + lobe_peak * 0.46, 0.0, 1.25)
				var carved: float
				if is_wisp:
					# More open negative space & elongated curling filaments.
					carved = (base_shape * (0.35 + 1.15 * ridge) - 0.22) * outer_cut
					carved = clampf(carved * 1.48, 0.0, 1.0)
				else:
					carved = (base_shape * (0.48 + 0.96 * ridge) - 0.14) * outer_cut
					carved = clampf(carved * 1.38, 0.0, 1.0)

				var density := smoothstep(0.03, 0.84, carved)
				dens_buf[raw_idx] = density
				# Height field combines macro lobe dome + meso billow ridges for crisp 3D normal baking.
				height_buf[raw_idx] = density * (0.55 + 0.45 * billow) + 0.18 * nd * density

		# Bake tangent-space normal map (G, B) from height_buf via central differences.
		var grad_scale := 3.6 if is_wisp else 4.4
		for ty in range(TILE_SZ):
			var y_m := maxi(ty - 1, 0)
			var y_p := mini(ty + 1, TILE_SZ - 1)
			for tx in range(TILE_SZ):
				var x_m := maxi(tx - 1, 0)
				var x_p := mini(tx + 1, TILE_SZ - 1)
				var raw_idx := ty * TILE_SZ + tx
				var d := dens_buf[raw_idx]
				var p_off := ((oy + ty) * ATLAS_SZ + ox + tx) * 4
				if d <= 0.002:
					bytes[p_off] = 0
					bytes[p_off + 1] = 128
					bytes[p_off + 2] = 128
					bytes[p_off + 3] = 0
					continue
				var gx := (height_buf[ty * TILE_SZ + x_m] - height_buf[ty * TILE_SZ + x_p]) * grad_scale
				# UV.y increases downward on Image, so flip Y so +ny points upward on screen.
				var gy := (height_buf[y_p * TILE_SZ + tx] - height_buf[y_m * TILE_SZ + tx]) * grad_scale
				var nx := clampf(gx, -0.92, 0.92)
				var ny := clampf(gy, -0.92, 0.92)
				var thick := clampf(height_buf[raw_idx] * (0.82 if is_wisp else 1.05), 0.0, 1.0)
				bytes[p_off] = mini(255, int(d * 255.0))
				bytes[p_off + 1] = clampi(int((nx * 0.5 + 0.5) * 255.0), 0, 255)
				bytes[p_off + 2] = clampi(int((ny * 0.5 + 0.5) * 255.0), 0, 255)
				bytes[p_off + 3] = mini(255, int(thick * 255.0))

	var img := Image.create_from_data(ATLAS_SZ, ATLAS_SZ, false, Image.FORMAT_RGBA8, bytes)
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
	if _is_player:
		_max_puffs = MAX_PUFFS_PLAYER_WEB if _is_lean else MAX_PUFFS_PLAYER_DESKTOP
	else:
		_max_puffs = MAX_PUFFS_AI_WEB if _is_lean else MAX_PUFFS_AI_DESKTOP

	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)

	smoke_material = ShaderMaterial.new()
	smoke_material.shader = preload("res://shaders/tire_smoke.gdshader")
	smoke_material.set_shader_parameter("smoke_time", 0.0)
	smoke_material.set_shader_parameter("sun_dir", Vector3(0.45, 0.72, 0.52).normalized())
	smoke_material.set_shader_parameter("sun_color", Color(1.0, 0.95, 0.86))
	smoke_material.set_shader_parameter("ambient_color", Color(0.62, 0.68, 0.76))
	smoke_material.set_shader_parameter("ground_shadow_color", Color(0.24, 0.27, 0.32))
	smoke_material.set_shader_parameter("smoke_tex", get_shared_smoke_atlas())

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	_mm.mesh = quad
	_mm.instance_count = _max_puffs

	for i in range(_max_puffs):
		_mm.set_instance_transform(i, ZERO_XFORM)
		_mm.set_instance_color(i, Color(0.0, 0.0, 0.0, 0.0))
		_mm.set_instance_custom_data(i, Color(0.0, 0.0, 0.0, 0.0))

	multimesh = _mm
	material_override = smoke_material
	custom_aabb = AABB(Vector3(-5000.0, -150.0, -5000.0), Vector3(10000.0, 600.0, 10000.0))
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
	_emit_accum = [0.0, 0.37]
	_next_gap = [0.85, 1.12]
	_emit_count = [0, 1]
	_last_emit_time = _smoke_time - 10.0
	if _mm != null:
		for i in range(_max_puffs):
			_mm.set_instance_transform(i, ZERO_XFORM)
			_mm.set_instance_color(i, Color(0.0, 0.0, 0.0, 0.0))
			_mm.set_instance_custom_data(i, Color(0.0, 0.0, 0.0, 0.0))
	visible = false


func advance_time(delta: float) -> void:
	if delta <= 0.0:
		return
	_smoke_time += delta
	if smoke_material != null:
		smoke_material.set_shader_parameter("smoke_time", _smoke_time)
	if visible and (_smoke_time - _last_emit_time) > (_max_active_lifetime + 0.14):
		visible = false


func emit_launch_smoke(
	delta: float,
	left_pos: Vector3,
	right_pos: Vector3,
	car_right: Vector3,
	road_up: Vector3,
	car_fwd: Vector3,
	intensity: float,
	eject_speed: float,
	tail_glow: float,
	spin_heat: float,
	wisp_bias: float = 0.0
) -> void:
	if _mm == null or intensity <= 0.02:
		return

	var up_n := road_up.normalized() if road_up.length_squared() > 0.01 else Vector3.UP
	var back_raw := -car_fwd
	back_raw -= up_n * back_raw.dot(up_n)
	var back_n := back_raw.normalized() if back_raw.length_squared() > 0.001 else Vector3.BACK
	var right_raw := up_n.cross(back_n)
	if right_raw.length_squared() < 0.001:
		right_raw = car_right
	var right_n := right_raw.normalized()
	if right_n.dot(car_right) < 0.0:
		right_n = -right_n
	back_n = right_n.cross(up_n).normalized()
	var frame := Basis(right_n, up_n, back_n)

	var base_rate := (13.0 if _is_lean else 20.0) if _is_player else (5.5 if _is_lean else 9.0)
	var rate := base_rate * clampf(0.32 + 0.85 * intensity, 0.0, 1.25)
	var positions: Array[Vector3] = [left_pos, right_pos]
	var clamped_eject := clampf(eject_speed, 0.8, 8.5)

	# Asynchronous per-wheel accumulators break mirror symmetry so left & right plumes billow organically.
	for side_idx in range(2):
		_emit_accum[side_idx] += delta * rate
		var emitted := 0
		while _emit_accum[side_idx] >= _next_gap[side_idx] and emitted < 3:
			_emit_accum[side_idx] -= _next_gap[side_idx]
			emitted += 1
			_seed_counter = (_seed_counter + 1) & 0x7FFF
			var seed_val := fposmod(float(_seed_counter) * 0.6180339887 + float(side_idx) * 0.431, 1.0)
			var jitter_r := fposmod(seed_val * 13.37 + 0.29, 1.0)
			_next_gap[side_idx] = lerpf(0.72, 1.28, jitter_r)

			var cnt: int = _emit_count[side_idx]
			_emit_count[side_idx] = cnt + 1
			# Alternate dense ground billows (0.0) with airy rising wisps (1.0); pre-launch favors wisps.
			var is_wisp := (wisp_bias >= 0.75) or ((cnt % 3) == 1) or (jitter_r < wisp_bias)
			var role := 1.0 if is_wisp else 0.0

			var base_life := lerpf(0.78, 1.24, spin_heat) * (1.16 if is_wisp else 0.92)
			var life := base_life * lerpf(0.84, 1.18, seed_val)
			_max_active_lifetime = maxf(_max_active_lifetime, life)

			# Small organic jitter along tire contact patch so puffs never stack on one single pixel.
			var pos_j := positions[side_idx] \
				+ right_n * ((jitter_r - 0.5) * 0.16) \
				+ back_n * ((seed_val - 0.5) * 0.14)
			var signed_ej := -clamped_eject if side_idx == 0 else clamped_eject

			var slot := _head
			_mm.set_instance_transform(slot, Transform3D(frame, pos_j))
			_mm.set_instance_color(
				slot,
				Color(clampf(intensity, 0.0, 1.0), clampf(tail_glow, 0.0, 1.0), role, clampf(spin_heat, 0.0, 1.0))
			)
			_mm.set_instance_custom_data(slot, Color(_smoke_time, life, signed_ej, seed_val))

			_head = (_head + 1) % _max_puffs
			_last_emit_time = _smoke_time
			visible = true
