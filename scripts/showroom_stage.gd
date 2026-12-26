class_name ShowroomStage
extends Node3D

const MIN_PITCH_DEG: float = 2.0
const MAX_PITCH_DEG: float = 54.0
const ORBIT_SENSITIVITY: float = 0.34
const INERTIA_DAMPING: float = 5.2

@export var auto_rotate: bool = false
@export var auto_rotate_speed_deg: float = 4.0
@export var default_yaw_deg: float = -54.0
@export var default_pitch_deg: float = 8.5
@export var default_distance: float = 5.25
@export var screen_shift_right: float = -0.92
@export var subtle_camera_drift: bool = true

var _yaw_deg: float = -54.0
var _pitch_deg: float = 8.5
var _distance: float = 5.25
var _min_distance: float = 3.5
var _max_distance: float = 9.5
var _yaw_vel: float = 0.0
var _pitch_vel: float = 0.0
var _dragging: bool = false
var _accent_color: Color = Color(0.38, 0.87, 0.84, 1.0)
var _target_center: Vector3 = Vector3(0.0, 0.68, 0.0)
var _goal_yaw_deg: float = -54.0
var _goal_pitch_deg: float = 8.5
var _goal_distance: float = 5.25
var _has_transition: bool = false
var _drift_time: float = 0.0

var _camera: Camera3D
var _car_mount: Node3D
var _fill_light: SpotLight3D
var _concrete_shader: Shader = preload("res://shaders/showroom_concrete.gdshader")


func _ready() -> void:
	_yaw_deg = default_yaw_deg
	_pitch_deg = default_pitch_deg
	_distance = default_distance
	_build_environment()
	_build_concrete_pavilion()
	_build_exterior_racetrack_vista()
	_apply_camera_transform()


func _process(delta: float) -> void:
	var dirty := false
	if _has_transition and not _dragging:
		var w := 1.0 - exp(-7.0 * delta)
		_yaw_deg += wrapf(_goal_yaw_deg - _yaw_deg, -180.0, 180.0) * w
		_pitch_deg = lerpf(_pitch_deg, _goal_pitch_deg, w)
		_distance = lerpf(_distance, _goal_distance, w)
		if (
			absf(wrapf(_goal_yaw_deg - _yaw_deg, -180.0, 180.0)) < 0.15
			and absf(_pitch_deg - _goal_pitch_deg) < 0.12
			and absf(_distance - _goal_distance) < 0.02
		):
			_has_transition = false
		dirty = true
	elif not _dragging:
		if absf(_yaw_vel) > 0.08 or absf(_pitch_vel) > 0.05:
			_yaw_deg += _yaw_vel * delta
			_pitch_deg = clampf(_pitch_deg + _pitch_vel * delta, MIN_PITCH_DEG, MAX_PITCH_DEG)
			var decay := exp(-INERTIA_DAMPING * delta)
			_yaw_vel *= decay
			_pitch_vel *= decay
			dirty = true
		elif auto_rotate:
			_yaw_deg += auto_rotate_speed_deg * delta
			dirty = true
		elif subtle_camera_drift:
			_drift_time += delta
			dirty = true

	if dirty:
		_apply_camera_transform()


func handle_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				reset_view()
				return
			_dragging = mb.pressed
			if _dragging:
				_has_transition = false
				_yaw_vel = 0.0
				_pitch_vel = 0.0
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_has_transition = false
			_distance = clampf(_distance - 0.38, _min_distance, _max_distance)
			_apply_camera_transform()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_has_transition = false
			_distance = clampf(_distance + 0.38, _min_distance, _max_distance)
			_apply_camera_transform()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_yaw_deg -= mm.relative.x * ORBIT_SENSITIVITY
		_pitch_deg = clampf(
			_pitch_deg + mm.relative.y * ORBIT_SENSITIVITY, MIN_PITCH_DEG, MAX_PITCH_DEG
		)
		_yaw_vel = clampf(-mm.velocity.x * ORBIT_SENSITIVITY * 0.4, -260.0, 260.0)
		_pitch_vel = clampf(mm.velocity.y * ORBIT_SENSITIVITY * 0.35, -160.0, 160.0)
		_apply_camera_transform()
	elif event is InputEventPanGesture:
		var pg := event as InputEventPanGesture
		_has_transition = false
		_yaw_deg += pg.delta.x * 2.4
		_pitch_deg = clampf(_pitch_deg - pg.delta.y * 1.6, MIN_PITCH_DEG, MAX_PITCH_DEG)
		_apply_camera_transform()
	elif event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		if mg.factor > 0.0:
			_has_transition = false
			_distance = clampf(_distance / mg.factor, _min_distance, _max_distance)
			_apply_camera_transform()


func show_car(car_id: String, accent: Color) -> void:
	for child in _car_mount.get_children():
		_car_mount.remove_child(child)
		child.queue_free()

	var visual := GameState.instantiate_car_visual(car_id)
	_car_mount.add_child(visual)

	var bsize: Vector3 = visual.get_meta("bounds_size", Vector3(2.0, 1.3, 4.5))
	_target_center = Vector3(0.0, bsize.y * 0.48, 0.0)
	var radius := bsize.length() * 0.5
	default_distance = clampf(radius * 2.15, 4.85, 6.2)
	_min_distance = maxf(radius * 1.30, 3.2)
	_max_distance = radius * 3.8
	_goal_distance = default_distance
	_distance = default_distance

	set_accent_color(accent)
	_apply_camera_transform()


func set_accent_color(accent: Color) -> void:
	_accent_color = accent


func reset_view() -> void:
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_drift_time = 0.0
	_goal_yaw_deg = default_yaw_deg
	_goal_pitch_deg = default_pitch_deg
	_goal_distance = default_distance
	_has_transition = true


func set_camera_angles(yaw_deg: float, pitch_deg: float, distance: float) -> void:
	_has_transition = false
	_yaw_deg = yaw_deg
	_pitch_deg = pitch_deg
	_distance = distance
	_apply_camera_transform()


func _build_environment() -> void:
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	# Clean cool-blue zenith (visible through skylight) transitioning into warm golden-hour horizon
	sky_mat.sky_top_color = Color(0.42, 0.57, 0.74, 1.0)
	sky_mat.sky_horizon_color = Color(0.95, 0.84, 0.70, 1.0)
	sky_mat.sky_curve = 0.22
	sky_mat.ground_bottom_color = Color(0.32, 0.30, 0.28, 1.0)
	sky_mat.ground_horizon_color = Color(0.76, 0.70, 0.62, 1.0)
	sky_mat.ground_curve = 0.14
	sky_mat.sun_angle_max = 28.0
	sky_mat.sun_curve = 0.10
	sky_mat.energy_multiplier = 1.25

	var sky := Sky.new()
	sky.sky_material = sky_mat

	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.88
	env.ambient_light_sky_contribution = 0.85
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.06
	env.tonemap_white = 4.2
	var is_mobile := OS.has_feature("android") or OS.has_feature("ios")
	var is_web := OS.has_feature("web")
	env.ssao_enabled = (not is_mobile) and (not is_web)
	env.ssao_radius = 1.15
	env.ssao_intensity = 1.35
	env.glow_enabled = not is_mobile
	env.glow_intensity = 0.22
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.15
	env.fog_enabled = true
	env.fog_light_color = Color(0.95, 0.85, 0.72, 1.0)
	env.fog_light_energy = 0.95
	env.fog_sun_scatter = 0.45
	env.fog_density = 0.0042
	env.fog_sky_affect = 0.22

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# Golden-hour low-angle sun streaming from exterior track opening (+X, -Z direction) into the pavilion
	var sun_light := DirectionalLight3D.new()
	sun_light.name = "GoldenSunLight"
	# Points from exterior left-horizon toward the car and right concrete wall
	sun_light.rotation_degrees = Vector3(-13.5, 162.0, 0.0)
	sun_light.light_color = Color(1.0, 0.88, 0.72, 1.0)
	sun_light.light_energy = 2.35
	sun_light.shadow_enabled = true
	sun_light.shadow_blur = 1.65
	sun_light.shadow_bias = 0.03
	sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun_light.directional_shadow_max_distance = 55.0
	add_child(sun_light)

	# Cool soft skylight fill pouring through the overhead concrete skylight opening
	var sky_fill := DirectionalLight3D.new()
	sky_fill.name = "SkylightFill"
	sky_fill.rotation_degrees = Vector3(-62.0, -35.0, 0.0)
	sky_fill.light_color = Color(0.78, 0.88, 1.0, 1.0)
	sky_fill.light_energy = 0.62
	add_child(sky_fill)

	# Subtle warm ground-bounce key on the rear-left hero side of the car
	_fill_light = SpotLight3D.new()
	_fill_light.name = "HeroBounceSpot"
	_fill_light.position = Vector3(-4.2, 2.9, 2.4)
	_fill_light.look_at_from_position(_fill_light.position, Vector3(0.0, 0.65, 0.2), Vector3.UP)
	_fill_light.light_color = Color(1.0, 0.94, 0.86, 1.0)
	_fill_light.light_energy = 2.6
	_fill_light.spot_range = 14.0
	_fill_light.spot_angle = 46.0
	_fill_light.spot_attenuation = 0.85
	add_child(_fill_light)

	# Subtle reflection probe so the car's clearcoat reflects the concrete pavilion & golden exterior
	var probe := ReflectionProbe.new()
	probe.name = "PavilionReflectionProbe"
	probe.position = Vector3(0.0, 2.2, 0.0)
	probe.size = Vector3(26.0, 11.0, 26.0)
	probe.intensity = 0.82
	probe.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	add_child(probe)

	_camera = Camera3D.new()
	_camera.fov = 37.0
	_camera.near = 0.1
	_camera.far = 260.0
	add_child(_camera)

	_car_mount = Node3D.new()
	_car_mount.name = "CarMount"
	add_child(_car_mount)


func _make_concrete_mat(
	base_col: Color,
	dark_col: Color,
	roughness_val: float,
	panel_w: float,
	panel_h: float,
	seam: float,
	ties: float,
	floor_mode: float = 0.0,
	n_scale: float = 1.0
) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _concrete_shader
	m.set_shader_parameter("base_color", Vector3(base_col.r, base_col.g, base_col.b))
	m.set_shader_parameter("dark_tint", Vector3(dark_col.r, dark_col.g, dark_col.b))
	m.set_shader_parameter("base_roughness", roughness_val)
	m.set_shader_parameter("metallic_val", 0.04 if floor_mode > 0.5 else 0.015)
	m.set_shader_parameter("panel_width", panel_w)
	m.set_shader_parameter("panel_height", panel_h)
	m.set_shader_parameter("seam_strength", seam)
	m.set_shader_parameter("tie_hole_strength", ties)
	m.set_shader_parameter("is_floor", floor_mode)
	m.set_shader_parameter("noise_scale", n_scale)
	return m


func _add_box(
	parent: Node3D,
	box_size: Vector3,
	pos: Vector3,
	mat: Material,
	rot_deg: Vector3 = Vector3.ZERO,
	cast_shadow: bool = true
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = box_size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	parent.add_child(mi)
	return mi


func _build_concrete_pavilion() -> void:
	var arch := Node3D.new()
	arch.name = "ConcretePavilion"
	add_child(arch)

	# 1. Polished architectural concrete floor slab
	var floor_mat := _make_concrete_mat(
		Color(0.56, 0.54, 0.51),
		Color(0.35, 0.34, 0.32),
		0.33,
		3.2,
		3.2,
		0.52,
		0.0,
		1.0,
		0.85
	)
	var floor_mi := MeshInstance3D.new()
	var floor_plane := PlaneMesh.new()
	floor_plane.size = Vector2(36.0, 36.0)
	floor_mi.mesh = floor_plane
	floor_mi.material_override = floor_mat
	floor_mi.position = Vector3(1.5, -0.008, 0.5)
	arch.add_child(floor_mi)

	# Subtle dark contact shadow disc directly beneath the car to ground the tires richly
	var wall_mat := _make_concrete_mat(
		Color(0.58, 0.56, 0.52),
		Color(0.38, 0.37, 0.35),
		0.82,
		2.4,
		1.5,
		0.55,
		0.72,
		0.0,
		1.0
	)
	var dark_wall_mat := _make_concrete_mat(
		Color(0.36, 0.36, 0.35),
		Color(0.20, 0.21, 0.22),
		0.86,
		2.6,
		1.6,
		0.45,
		0.50,
		0.0,
		1.0
	)
	var beam_mat := _make_concrete_mat(
		Color(0.54, 0.53, 0.50),
		Color(0.35, 0.35, 0.34),
		0.80,
		2.8,
		1.4,
		0.48,
		0.42,
		0.0,
		0.95
	)

	# Camera looks from (-X, +Z) toward (+X, -Z).
	# Build a brutalist pit-garage concrete portal framing the exterior golden-hour racetrack:
	#
	# A. Right-side monumental architectural concrete wall (frames car rear & top-right UI card)
	_add_box(arch, Vector3(1.4, 7.6, 22.0), Vector3(6.8, 3.8, 2.2), wall_mat)
	# Recessed vertical reveal / secondary buttress along right wall for geometric shadow play
	_add_box(arch, Vector3(1.8, 7.6, 5.2), Vector3(7.4, 3.8, -10.8), wall_mat)
	# Rear-right concrete wall behind camera-right (prevents void when orbiting)
	_add_box(arch, Vector3(16.0, 7.6, 1.4), Vector3(0.0, 3.8, 12.6), dark_wall_mat)

	# B. Left-side massive shadowed concrete pier/wall (sits behind left white title & menu cards!)
	# Positioned at (-X, -Z) side of the opening so screen-left has rich dark-concrete contrast
	_add_box(arch, Vector3(2.8, 7.6, 7.5), Vector3(-4.6, 3.8, -8.2), dark_wall_mat)
	_add_box(arch, Vector3(1.6, 7.6, 11.0), Vector3(-9.2, 3.8, 2.5), dark_wall_mat)

	# C. Hero overhead concrete beams & skylight opening (signature architectural geometry in reference)
	# Main deep lintel spanning over the exterior portal opening (from left pier to right wall)
	_add_box(arch, Vector3(14.5, 1.55, 1.8), Vector3(1.1, 4.35, -5.6), beam_mat)
	# Recessed upper fascia beam stepping back above the portal
	_add_box(arch, Vector3(15.5, 1.8, 2.6), Vector3(1.4, 5.85, -4.4), beam_mat)

	# Right-side cantilevered concrete ceiling soffit covering the car rear & right bay
	_add_box(arch, Vector3(10.5, 1.15, 12.5), Vector3(4.2, 5.05, 1.2), beam_mat)
	# Cross-beam on camera-left framing the bright rectangular skylight opening!
	_add_box(arch, Vector3(6.2, 1.35, 11.5), Vector3(-7.0, 5.35, 1.5), dark_wall_mat)
	# Transverse sky-frame beam near camera top
	_add_box(arch, Vector3(17.5, 1.4, 2.2), Vector3(-0.8, 5.6, 5.6), beam_mat)
	# Diagonal dramatic structural rib crossing upper-left skylight frame (mirrors reference beam silhouette)
	_add_box(arch, Vector3(10.2, 1.15, 1.35), Vector3(-2.6, 5.15, -1.8), beam_mat, Vector3(0.0, 14.0, 0.0))

	# Concrete curb edge where pavilion slab meets exterior pit apron
	_add_box(arch, Vector3(12.0, 0.14, 0.45), Vector3(0.4, 0.07, -14.2), beam_mat, Vector3.ZERO, false)


func _build_exterior_racetrack_vista() -> void:
	var ext := Node3D.new()
	ext.name = "ExteriorRacetrackVista"
	add_child(ext)

	# Materials (lightweight StandardMaterial3D — 100% WebGL2 & Mobile safe)
	var grass_mat := StandardMaterial3D.new()
	grass_mat.albedo_color = Color(0.32, 0.39, 0.24, 1.0)
	grass_mat.roughness = 0.94

	var asphalt_mat := StandardMaterial3D.new()
	asphalt_mat.albedo_color = Color(0.24, 0.25, 0.27, 1.0)
	asphalt_mat.roughness = 0.72

	var curb_red_mat := StandardMaterial3D.new()
	curb_red_mat.albedo_color = Color(0.76, 0.22, 0.18, 1.0)
	curb_red_mat.roughness = 0.82

	var curb_white_mat := StandardMaterial3D.new()
	curb_white_mat.albedo_color = Color(0.88, 0.87, 0.84, 1.0)
	curb_white_mat.roughness = 0.82

	var barrier_mat := StandardMaterial3D.new()
	barrier_mat.albedo_color = Color(0.72, 0.71, 0.69, 1.0)
	barrier_mat.roughness = 0.75

	var grandstand_roof_mat := StandardMaterial3D.new()
	grandstand_roof_mat.albedo_color = Color(0.86, 0.85, 0.82, 1.0)
	grandstand_roof_mat.roughness = 0.60

	var grandstand_body_mat := StandardMaterial3D.new()
	grandstand_body_mat.albedo_color = Color(0.56, 0.55, 0.53, 1.0)
	grandstand_body_mat.roughness = 0.84

	var seat_tier_mat := StandardMaterial3D.new()
	seat_tier_mat.albedo_color = Color(0.42, 0.43, 0.45, 1.0)
	seat_tier_mat.roughness = 0.88

	var hill_near_mat := StandardMaterial3D.new()
	hill_near_mat.albedo_color = Color(0.46, 0.45, 0.39, 1.0)
	hill_near_mat.roughness = 0.96

	var hill_far_mat := StandardMaterial3D.new()
	hill_far_mat.albedo_color = Color(0.64, 0.60, 0.54, 1.0)
	hill_far_mat.roughness = 0.98

	# Wide exterior meadow ground beyond the concrete apron
	var meadow := MeshInstance3D.new()
	var mp := PlaneMesh.new()
	mp.size = Vector2(260.0, 220.0)
	meadow.mesh = mp
	meadow.material_override = grass_mat
	meadow.position = Vector3(25.0, -0.06, -110.0)
	ext.add_child(meadow)

	# Curved racetrack sweeping across the exterior view (centered around z = -34..-42)
	var track_segments := 22
	var arc_center := Vector3(16.0, 0.0, -56.0)
	var arc_radius := 28.0
	for i in range(track_segments):
		var a0 := deg_to_rad(145.0 - float(i) * 5.4)
		var a1 := deg_to_rad(145.0 - float(i + 1) * 5.4)
		var amid := (a0 + a1) * 0.5
		var pos := arc_center + Vector3(cos(amid) * arc_radius, 0.0, sin(amid) * arc_radius)
		var seg_len := arc_radius * absf(a1 - a0) * 1.18
		var yaw := atan2(cos(amid), -sin(amid))

		# Asphalt strip
		_add_box(ext, Vector3(seg_len, 0.06, 9.2), Vector3(pos.x, -0.01, pos.z), asphalt_mat, Vector3(0.0, rad_to_deg(yaw), 0.0), false)

		# Inner & outer red/white racing curbs
		var c_mat := curb_red_mat if (i % 2 == 0) else curb_white_mat
		var r_in := arc_radius - 4.95
		var p_in := arc_center + Vector3(cos(amid) * r_in, 0.02, sin(amid) * r_in)
		_add_box(ext, Vector3(seg_len * 0.96, 0.09, 0.85), p_in, c_mat, Vector3(0.0, rad_to_deg(yaw), 0.0), false)

		var r_out := arc_radius + 4.95
		var p_out := arc_center + Vector3(cos(amid) * r_out, 0.02, sin(amid) * r_out)
		_add_box(ext, Vector3(seg_len * 0.96, 0.09, 0.85), p_out, c_mat, Vector3(0.0, rad_to_deg(yaw), 0.0), false)

		# Outer low white track barrier wall
		var r_bar := arc_radius + 7.2
		var p_bar := arc_center + Vector3(cos(amid) * r_bar, 0.45, sin(amid) * r_bar)
		_add_box(ext, Vector3(seg_len * 1.02, 0.9, 0.35), p_bar, barrier_mat, Vector3(0.0, rad_to_deg(yaw), 0.0), false)

	# Mid-ground modern racing circuit grandstand (positioned cleanly in the portal opening above the car roof!)
	var gs := Node3D.new()
	gs.name = "CircuitGrandstand"
	gs.position = Vector3(13.5, 0.0, -34.0)
	gs.rotation_degrees = Vector3(0.0, -26.0, 0.0)
	ext.add_child(gs)
	# Base wall + stepped seating tiers
	_add_box(gs, Vector3(24.0, 1.5, 7.5), Vector3(0.0, 0.75, 0.0), grandstand_body_mat, Vector3.ZERO, false)
	for tier in range(5):
		var ty := 1.85 + float(tier) * 0.62
		var tz := -0.4 - float(tier) * 1.05
		_add_box(gs, Vector3(23.4, 0.48, 0.92), Vector3(0.0, ty, tz), seat_tier_mat, Vector3.ZERO, false)
	# Back wall
	_add_box(gs, Vector3(24.0, 6.2, 0.6), Vector3(0.0, 3.1, -5.6), grandstand_body_mat, Vector3.ZERO, false)
	# Sleek cantilevered white roof slab
	_add_box(gs, Vector3(25.8, 0.55, 9.6), Vector3(0.0, 6.8, -1.2), grandstand_roof_mat, Vector3(5.0, 0.0, 0.0), false)
	# Support columns
	for col_x in [-10.5, -3.5, 3.5, 10.5]:
		_add_box(gs, Vector3(0.32, 6.4, 0.32), Vector3(col_x, 3.2, -4.8), barrier_mat, Vector3.ZERO, false)

	# Soft rolling distant hills silhouetted against the warm golden horizon
	var hill_specs: Array[Dictionary] = [
		{"pos": Vector3(-28.0, -4.0, -118.0), "scale": Vector3(46.0, 12.5, 22.0), "mat": hill_near_mat},
		{"pos": Vector3(22.0, -5.0, -132.0), "scale": Vector3(62.0, 15.0, 26.0), "mat": hill_far_mat},
		{"pos": Vector3(84.0, -4.5, -116.0), "scale": Vector3(52.0, 13.5, 24.0), "mat": hill_near_mat},
		{"pos": Vector3(-72.0, -5.0, -98.0), "scale": Vector3(42.0, 11.0, 22.0), "mat": hill_far_mat},
	]
	for spec in hill_specs:
		var h_mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 2.0
		sm.radial_segments = 24
		sm.rings = 12
		h_mi.mesh = sm
		h_mi.material_override = spec["mat"] as Material
		h_mi.position = spec["pos"] as Vector3
		h_mi.scale = spec["scale"] as Vector3
		h_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ext.add_child(h_mi)


func _apply_camera_transform() -> void:
	if _camera == null:
		return
	var drift_yaw := 0.0
	var drift_pitch := 0.0
	if subtle_camera_drift and not auto_rotate and not _dragging and not _has_transition:
		drift_yaw = sin(_drift_time * 0.24) * 1.1
		drift_pitch = cos(_drift_time * 0.19) * 0.32

	var yaw := deg_to_rad(_yaw_deg + drift_yaw)
	var pitch := deg_to_rad(_pitch_deg + drift_pitch)
	var offset := (
		Vector3(
			cos(pitch) * sin(yaw),
			sin(pitch),
			cos(pitch) * cos(yaw),
		)
		* _distance
	)
	var cam_pos := _target_center + offset
	_camera.look_at_from_position(cam_pos, _target_center, Vector3.UP)
	# Shift camera laterally so the hero car frames cleanly to the right of the left-side UI stack.
	if absf(screen_shift_right) > 0.001:
		var cam_right := _camera.global_transform.basis.x
		var shifted_target := _target_center + cam_right * screen_shift_right
		_camera.look_at_from_position(cam_pos + cam_right * screen_shift_right, shifted_target, Vector3.UP)
