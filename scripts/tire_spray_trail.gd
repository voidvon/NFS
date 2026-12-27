class_name TireSprayTrail
extends MultiMeshInstance3D

# World-space GPU-animated rear-tire flung water splash & droplets (1 draw call/car, 0 bundle bytes).
# Synthesizes a shared 128x128 2x2 realistic water-splash & fine-droplet sprite atlas once in RAM
# at startup (< 3ms), allowing the spatial fragment shader to run branchless with a SINGLE
# texture() fetch (~10x faster on WebGL 2 / mobile GPUs).
#
# Roles packed into COLOR.b:
#   - 0.0 (50%): Translucent flung water-splash spray fans with fine liquid jets (atlas tiles 0 & 1)
#   - 0.5 (35%): Fine scattered flying water droplets & delicate spray beads (atlas tiles 2 & 3)
#   - 1.0 (15%): Whisper-light grounded high-speed tire-track spray wake (>95 km/h)

const MAX_PUFFS_PLAYER_DESKTOP: int = 76
const MAX_PUFFS_AI_DESKTOP: int = 36
const MAX_PUFFS_PLAYER_WEB: int = 56
const MAX_PUFFS_AI_WEB: int = 24
const MAX_SUBSTEPS_DESKTOP: int = 4
const MAX_SUBSTEPS_WEB: int = 3
const TELEPORT_BREAK_DIST: float = 4.5
const ZERO_XFORM: Transform3D = Transform3D(Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO), Vector3.ZERO)

# 50% flung liquid splash fans (0.0), 35% fine flying water drops (0.5), 15% light road wake (1.0)
const KIND_PATTERN: Array[float] = [
	0.0, 0.5, 0.0, 0.5, 0.0, 1.0, 0.0, 0.5, 0.0, 0.5,
	0.0, 1.0, 0.0, 0.5, 0.0, 0.5, 0.0, 0.0, 0.5, 1.0,
]

static var _shared_splash_atlas: ImageTexture = null

var spray_material: ShaderMaterial

var _max_puffs: int = MAX_PUFFS_PLAYER_DESKTOP
var _max_substeps: int = MAX_SUBSTEPS_DESKTOP
var _is_player: bool = true
var _is_lean: bool = false
var _head: int = 0
var _spray_time: float = 0.0
var _last_emit_time: float = -10.0
var _max_active_lifetime: float = 0.42
var _has_prev: Array[bool] = [false, false]
var _prev_pos: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var _prev_emit_time: Array[float] = [0.0, 0.0]
var _emit_seq: Array[int] = [0, 3]
var _seed_counter: int = 1
var _mm: MultiMesh


static func get_shared_splash_atlas() -> ImageTexture:
	if _shared_splash_atlas == null:
		_shared_splash_atlas = _build_splash_atlas()
	return _shared_splash_atlas


static func _build_splash_atlas() -> ImageTexture:
	# 128x128 RGBA8 atlas (4 tiles of 64x64):
	#   Tile 0 (0,0) & Tile 1 (1,0): Translucent torn water-splash fan (curved liquid jets + fine mist core + crisp fine flecks)
	#   Tile 2 (0,1) & Tile 3 (1,1): Dense spray of realistic fine flying water droplets (0.55..1.25 px, zero giant snowballs)
	# Channels: R = translucent liquid alpha mask, G = specular glint highlight, B = inner body, A = 255.
	const ATLAS_SZ: int = 128
	const TILE_SZ: int = 64
	var bytes := PackedByteArray()
	bytes.resize(ATLAS_SZ * ATLAS_SZ * 4)
	for i in range(0, bytes.size(), 4):
		bytes[i + 3] = 255

	# Native C++ FastNoiseLite images for delicate irregular water-spray breakup.
	var n_mid := FastNoiseLite.new()
	n_mid.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_mid.frequency = 0.115
	n_mid.fractal_type = FastNoiseLite.FRACTAL_FBM
	n_mid.fractal_octaves = 2
	n_mid.seed = 2311
	var img_m0 := n_mid.get_image(TILE_SZ, TILE_SZ)
	n_mid.seed = 5827
	var img_m1 := n_mid.get_image(TILE_SZ, TILE_SZ)

	var n_fine := FastNoiseLite.new()
	n_fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n_fine.frequency = 0.24
	n_fine.fractal_type = FastNoiseLite.FRACTAL_FBM
	n_fine.fractal_octaves = 2
	n_fine.seed = 7753
	var img_f0 := n_fine.get_image(TILE_SZ, TILE_SZ)
	n_fine.seed = 9187
	var img_f1 := n_fine.get_image(TILE_SZ, TILE_SZ)

	var m_bufs: Array[PackedByteArray] = [img_m0.get_data(), img_m1.get_data()]
	var f_bufs: Array[PackedByteArray] = [img_f0.get_data(), img_f1.get_data()]

	# Tiles 0 & 1: Delicate translucent water-splash spray fans (v=0 tire-side, v=1 trailing wake).
	for tile_idx in range(2):
		var ox := tile_idx * TILE_SZ
		var mb := m_bufs[tile_idx]
		var fb := f_bufs[tile_idx]

		# 1) Soft, irregular translucent water-spray veil at the core of the burst (never opaque chalk!).
		for ty in range(TILE_SZ):
			var v := (float(ty) + 0.5) / float(TILE_SZ)
			var w_env := lerpf(0.48, 0.88, clampf(v / 0.36, 0.0, 1.0)) * (1.0 - clampf((v - 0.45) / 0.52, 0.0, 1.0))
			var y_env := clampf((v - 0.04) / 0.16, 0.0, 1.0) * (1.0 - clampf((v - 0.30) / 0.64, 0.0, 1.0))
			if y_env <= 0.001:
				continue
			for tx in range(TILE_SZ):
				var u := (float(tx) + 0.5) / float(TILE_SZ)
				var px := u * 2.0 - 1.0
				var idx_n := ty * TILE_SZ + tx
				var nm := float(mb[idx_n]) / 255.0
				var nf := float(fb[idx_n]) / 255.0

				# Gentle organic curl warp so spray filaments flow and tear like splashing water.
				var sx := clampi(tx + int((nm - 0.5) * 10.0), 0, TILE_SZ - 1)
				var sy := clampi(ty + int((nf - 0.5) * 8.0), 0, TILE_SZ - 1)
				var w_idx := sy * TILE_SZ + sx
				var liquid := (float(mb[w_idx]) * 0.45 + float(fb[w_idx]) * 0.55) / 255.0

				var xn := px / maxf(w_env, 0.14)
				var x_env := 1.0 - clampf(xn * xn, 0.0, 1.0)
				x_env *= x_env
				var env := x_env * y_env
				var val := liquid * (0.35 + 0.90 * env)

				# Airy broken water spray (leaves crisp clear air gaps, max ~0.48 alpha in veil).
				var veil := clampf((val - 0.36) / 0.38, 0.0, 1.0)
				veil = veil * veil * (3.0 - 2.0 * veil) * 0.48
				if veil <= 0.005:
					continue
				var glint := clampf((val - 0.56) / 0.30, 0.0, 1.0) * 0.42 * (1.0 - v * 0.5)

				var p_off := (ty * ATLAS_SZ + ox + tx) * 4
				bytes[p_off] = mini(255, int(veil * 255.0))
				bytes[p_off + 1] = mini(255, int(glint * 255.0))
				bytes[p_off + 2] = mini(255, int(veil * 200.0))

		# 2) Paint 8 organic slightly-curved tearing liquid splash jets fanning backward from tire core!
		var rng := RandomNumberGenerator.new()
		rng.seed = 31019 + tile_idx * 1021
		for j in range(8):
			var start_u := rng.randf_range(0.32, 0.68)
			var start_v := rng.randf_range(0.08, 0.28)
			var jet_len := rng.randf_range(0.30, 0.58)
			var fan_dx := (start_u - 0.5) * rng.randf_range(0.45, 0.95) + rng.randf_range(-0.10, 0.10)
			var curve_k := rng.randf_range(-0.08, 0.08)
			var base_r := rng.randf_range(0.85, 1.55)
			var peak_a := rng.randf_range(0.42, 0.72)
			var steps := 11
			for st in range(steps):
				var frac := float(st) / float(steps - 1)
				# Break jet organically into intermittent droplets along the tail (frac > 0.45)
				if frac > 0.45 and rng.randf() < (frac - 0.35) * 0.65:
					continue
				var su := start_u + fan_dx * frac + curve_k * frac * frac + rng.randf_range(-0.015, 0.015)
				var sv := start_v + jet_len * frac
				if su < 0.08 or su > 0.92 or sv < 0.06 or sv > 0.94:
					continue
				var ang := atan2(fan_dx + 2.0 * curve_k * frac, jet_len)
				var rx := base_r * lerpf(1.10, 0.55, frac)
				var ry := rx * rng.randf_range(2.2, 3.6)
				var a := peak_a * sin(clampf(frac, 0.05, 0.98) * PI) * rng.randf_range(0.75, 1.15)
				_stamp_droplet(bytes, ATLAS_SZ, ox, 0, TILE_SZ, su * TILE_SZ, sv * TILE_SZ, rx, ry, ang, clampf(a, 0.15, 0.85))

		# 3) Stamp 32 fine sparkling water droplets breaking off around the splash fan!
		for _d in range(32):
			var du := clampf(lerpf(0.10, 0.90, (rng.randf() + rng.randf()) * 0.5), 0.10, 0.90)
			var dv := rng.randf_range(0.10, 0.92)
			var fan_ang := atan2((du - 0.5) * 0.55, maxf(dv + 0.08, 0.18)) + rng.randf_range(-0.24, 0.24)
			var rx := rng.randf_range(0.55, 1.15)
			var ry := rx * rng.randf_range(2.0, 3.8)
			var peak := rng.randf_range(0.32, 0.78)
			_stamp_droplet(bytes, ATLAS_SZ, ox, 0, TILE_SZ, du * TILE_SZ, dv * TILE_SZ, rx, ry, fan_ang, peak)

	# Tiles 2 & 3 (bottom row): Crisp realistic fine flying water droplets & delicate spray beads!
	for tile_idx in range(2):
		var ox := tile_idx * TILE_SZ
		var oy := TILE_SZ
		var rng := RandomNumberGenerator.new()
		rng.seed = 61813 + tile_idx * 1409

		# Whisper-soft core binding spray (alpha <= 0.14) so droplets read as cohesive rain spray.
		for ty in range(TILE_SZ):
			var v := (float(ty) + 0.5) / float(TILE_SZ)
			var dy := (v - 0.45) / 0.44
			if absf(dy) >= 1.0:
				continue
			for tx in range(TILE_SZ):
				var u := (float(tx) + 0.5) / float(TILE_SZ)
				var dx := (u - 0.5) / 0.40
				var r2 := dx * dx + dy * dy
				if r2 >= 1.0:
					continue
				var nf := float(f_bufs[tile_idx][ty * TILE_SZ + tx]) / 255.0
				var mist := (1.0 - r2) * (1.0 - r2) * clampf((nf - 0.30) / 0.55, 0.0, 1.0) * 0.15
				if mist > 0.005:
					var p_off := ((oy + ty) * ATLAS_SZ + ox + tx) * 4
					bytes[p_off] = mini(255, int(mist * 255.0))

		# 56 crisp, realistically-sized flying water droplets (0.55..1.30 px wide, 2.2..4.5:1 streaks)
		for i in range(56):
			var u_tri := (rng.randf() + rng.randf()) * 0.5
			var du := clampf(lerpf(0.09, 0.91, u_tri), 0.09, 0.91)
			var dv := rng.randf_range(0.08, 0.92)
			var fan_ang := atan2((du - 0.5) * 0.58, maxf(dv + 0.12, 0.20)) + rng.randf_range(-0.24, 0.24)
			var rx: float
			var ry: float
			var peak: float
			if i < 12:
				# Primary flying water splash drops (still crisp & fine, ~1.2-2.0 cm real size, NEVER giant blobs!)
				rx = rng.randf_range(0.95, 1.35)
				ry = rx * rng.randf_range(2.2, 3.6)
				peak = rng.randf_range(0.58, 0.88)
			elif i < 32:
				# Medium streaking water droplets
				rx = rng.randf_range(0.68, 1.05)
				ry = rx * rng.randf_range(2.4, 4.2)
				peak = rng.randf_range(0.42, 0.76)
			else:
				# Fine glittering micro-spray flecks for airy watery depth
				rx = rng.randf_range(0.50, 0.78)
				ry = rx * rng.randf_range(2.0, 3.6)
				peak = rng.randf_range(0.28, 0.62)
			_stamp_droplet(bytes, ATLAS_SZ, ox, oy, TILE_SZ, du * TILE_SZ, dv * TILE_SZ, rx, ry, fan_ang, peak)

	var img := Image.create_from_data(ATLAS_SZ, ATLAS_SZ, false, Image.FORMAT_RGBA8, bytes)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _stamp_droplet(
	bytes: PackedByteArray,
	atlas_sz: int,
	tile_ox: int,
	tile_oy: int,
	tile_sz: int,
	cx: float,
	cy: float,
	rx: float,
	ry: float,
	angle: float,
	peak: float
) -> void:
	var pad := int(ceilf(maxf(rx, ry))) + 2
	var x0 := maxi(2, int(floorf(cx)) - pad)
	var x1 := mini(tile_sz - 3, int(ceilf(cx)) + pad)
	var y0 := maxi(2, int(floorf(cy)) - pad)
	var y1 := mini(tile_sz - 3, int(ceilf(cy)) + pad)
	var ca := cos(angle)
	var sa := sin(angle)
	var inv_ry := 1.0 / maxf(ry, 0.45)

	for ty in range(y0, y1 + 1):
		var dy := (float(ty) + 0.5) - cy
		for tx in range(x0, x1 + 1):
			var dx := (float(tx) + 0.5) - cx
			var lx := dx * ca - dy * sa
			var ly := dx * sa + dy * ca
			# Slender organic droplet: slightly fuller glistening front head (-ly), fine trailing tail (+ly).
			var ny := ly * inv_ry
			var taper := lerpf(1.15, 0.52, clampf(ny * 0.5 + 0.5, 0.0, 1.0))
			var nx := lx / maxf(rx * taper, 0.35)
			var d2 := nx * nx + ny * ny
			if d2 >= 1.0:
				continue
			var m := 1.0 - clampf((d2 - 0.14) / 0.86, 0.0, 1.0)
			m = m * m * (3.0 - 2.0 * m) * peak
			var head_hi := clampf(1.0 - (ny + 0.25) * 0.85, 0.25, 1.0)
			var g := m * m * head_hi

			var p_off := ((tile_oy + ty) * atlas_sz + (tile_ox + tx)) * 4
			var r_val := mini(255, int(m * 255.0))
			var g_val := mini(255, int(g * 255.0))
			if r_val > bytes[p_off]:
				bytes[p_off] = r_val
			if g_val > bytes[p_off + 1]:
				bytes[p_off + 1] = g_val


func configure(is_player_car: bool) -> void:
	_is_player = is_player_car


func _ready() -> void:
	top_level = true
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	global_transform = Transform3D.IDENTITY
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	_is_lean = OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("web")
	_max_substeps = MAX_SUBSTEPS_WEB if _is_lean else MAX_SUBSTEPS_DESKTOP
	if _is_player:
		_max_puffs = MAX_PUFFS_PLAYER_WEB if _is_lean else MAX_PUFFS_PLAYER_DESKTOP
	else:
		_max_puffs = MAX_PUFFS_AI_WEB if _is_lean else MAX_PUFFS_AI_DESKTOP

	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)

	spray_material = ShaderMaterial.new()
	spray_material.shader = preload("res://shaders/tire_spray.gdshader")
	spray_material.set_shader_parameter("spray_time", 0.0)
	spray_material.set_shader_parameter("spray_color", Color(0.74, 0.79, 0.84))
	spray_material.set_shader_parameter("splash_tex", get_shared_splash_atlas())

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
	material_override = spray_material
	custom_aabb = AABB(Vector3(-5000.0, -150.0, -5000.0), Vector3(10000.0, 600.0, 10000.0))
	visible = false


func set_spray_color(col: Color) -> void:
	if spray_material != null:
		spray_material.set_shader_parameter("spray_color", col)


func clear_spray() -> void:
	_head = 0
	_last_emit_time = _spray_time - 10.0
	_has_prev = [false, false]
	if _mm != null:
		for i in range(_max_puffs):
			_mm.set_instance_transform(i, ZERO_XFORM)
			_mm.set_instance_color(i, Color(0.0, 0.0, 0.0, 0.0))
			_mm.set_instance_custom_data(i, Color(0.0, 0.0, 0.0, 0.0))
	visible = false


func break_trail() -> void:
	_has_prev[0] = false
	_has_prev[1] = false


func advance_time(delta: float) -> void:
	if delta <= 0.0:
		return
	_spray_time += delta
	if spray_material != null:
		spray_material.set_shader_parameter("spray_time", _spray_time)
	# Auto-hide once all emitted splash particles have landed/dissipated (0 draw calls when dry/idle).
	if visible and (_spray_time - _last_emit_time) > (_max_active_lifetime + 0.08):
		visible = false


func emit_rear_wheels(
	left_pos: Vector3,
	right_pos: Vector3,
	car_right: Vector3,
	road_up: Vector3,
	vel_dir: Vector3,
	kmh: float,
	wetness: float,
	drift: float,
	tail_glow: float
) -> void:
	if _mm == null:
		return

	var up_n := road_up.normalized() if road_up.length_squared() > 0.01 else Vector3.UP
	var back_raw := -vel_dir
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

	var spd_t := clampf((kmh - 22.0) / 145.0, 0.0, 1.0)
	var speed_100 := clampf(kmh * 0.01, 0.22, 3.20)
	var amp := clampf(wetness * (0.36 + 0.64 * spd_t) * (1.0 + 0.25 * drift), 0.0, 1.0)
	if amp <= 0.015:
		break_trail()
		return

	# Lean spacing on Web/Mobile keeps overdraw ultra-low while keeping AI splash trails continuous.
	var step_dist := lerpf(0.28, 0.56, spd_t) if _is_lean else lerpf(0.25, 0.48, spd_t)
	if not _is_player:
		step_dist *= 1.65 if _is_lean else 1.45

	var positions: Array[Vector3] = [left_pos, right_pos]
	var pattern_len := KIND_PATTERN.size()

	for side_idx in range(2):
		var cur := positions[side_idx]
		if not _has_prev[side_idx]:
			_prev_pos[side_idx] = cur
			_prev_emit_time[side_idx] = _spray_time
			_has_prev[side_idx] = true
			continue

		var seg := cur - _prev_pos[side_idx]
		var dist := seg.length()
		if dist < step_dist:
			continue
		if dist > TELEPORT_BREAK_DIST:
			_prev_pos[side_idx] = cur
			_prev_emit_time[side_idx] = _spray_time
			continue

		var sub_count := mini(_max_substeps, int(floor(dist / step_dist)))
		var dt_span := clampf(_spray_time - _prev_emit_time[side_idx], 0.0, 0.12)
		var signed_speed := -speed_100 if side_idx == 0 else speed_100

		for s in range(1, sub_count + 1):
			var frac := float(s) / float(sub_count)
			var emit_pos := _prev_pos[side_idx].lerp(cur, frac)
			var emit_t := _spray_time - dt_span * (1.0 - frac)

			var seq := _emit_seq[side_idx]
			_emit_seq[side_idx] = (seq + 1) % pattern_len
			var kind := KIND_PATTERN[seq]

			_seed_counter = (_seed_counter + 1) & 0x7FFF
			var seed_val := fposmod(float(_seed_counter) * 0.6180339887 + float(side_idx) * 0.37, 1.0)

			var base_life: float
			if kind < 0.25:
				base_life = lerpf(0.18, 0.29, spd_t) * (1.0 + 0.14 * drift)
			elif kind < 0.75:
				base_life = lerpf(0.20, 0.34, spd_t) * (1.0 + 0.12 * drift)
			else:
				base_life = lerpf(0.24, 0.38, spd_t) * (1.0 + 0.14 * drift)
			var life := base_life * lerpf(0.86, 1.14, seed_val)
			_max_active_lifetime = maxf(_max_active_lifetime, life)

			var slot := _head
			_mm.set_instance_transform(slot, Transform3D(frame, emit_pos))
			_mm.set_instance_color(slot, Color(amp, clampf(tail_glow, 0.0, 1.0), kind, clampf(drift, 0.0, 1.0)))
			_mm.set_instance_custom_data(slot, Color(emit_t, life, signed_speed, seed_val))

			_head = (_head + 1) % _max_puffs
			_last_emit_time = _spray_time
			visible = true

		_prev_pos[side_idx] = cur
		_prev_emit_time[side_idx] = _spray_time
