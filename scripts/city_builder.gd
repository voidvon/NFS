class_name CityBuilder
extends Node3D

const WORLD_HALF: float = 215.0
const ROAD_COORDS: Array[float] = [-150.0, -50.0, 50.0, 150.0]
const ROAD_WIDTH: float = 18.0
const ROAD_HALF: float = 9.0
const HOME_SPAWN_POS: Vector3 = Vector3(0.0, 0.05, 86.0)
const HOME_MARKER_POS: Vector2 = Vector2(0.0, 108.0)

var road_segments: Array[PackedVector2Array] = []
var minimap_buildings: Array[Rect2] = []

var _facade_mats: Array[StandardMaterial3D] = []
var _pole_mat: StandardMaterial3D
var _bulb_mat: StandardMaterial3D
var _trunk_mat: StandardMaterial3D
var _leaf_mat: StandardMaterial3D
var _home_beam: MeshInstance3D


func build_city() -> void:
	_init_materials()
	_build_ground_and_perimeter()
	_build_road_grid()
	_build_home_district(Vector3(0.0, 0.0, 100.0))
	_build_central_park(Vector3(0.0, 0.0, 0.0))
	_build_downtown_block(Vector3(0.0, 0.0, -100.0), 101, true)
	_build_downtown_block(Vector3(-100.0, 0.0, -100.0), 202, true)
	_build_downtown_block(Vector3(100.0, 0.0, -100.0), 303, true)
	_build_downtown_block(Vector3(-100.0, 0.0, 0.0), 404, false)
	_build_downtown_block(Vector3(100.0, 0.0, 0.0), 505, false)
	_build_neighborhood_block(Vector3(-100.0, 0.0, 100.0), 606)
	_build_neighborhood_block(Vector3(100.0, 0.0, 100.0), 707)
	_build_streetlights()


func get_home_spawn_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY, HOME_SPAWN_POS)


func get_zone_name(pos: Vector3) -> String:
	var zone := "城市主干道"
	if absf(pos.x) < 42.0 and pos.z > 55.0 and pos.z < 145.0:
		zone = "家中 · 住宅区"
	elif absf(pos.x) < 42.0 and absf(pos.z) < 42.0:
		zone = "中央公园"
	elif pos.z < -58.0:
		zone = "市中心商业区"
	elif pos.x > 158.0 or pos.x < -158.0 or pos.z > 158.0 or pos.z < -158.0:
		zone = "外环大道"
	elif pos.x < -58.0 and pos.z > 58.0:
		zone = "西城住宅街区"
	elif pos.x > 58.0 and pos.z > 58.0:
		zone = "东城商业广场"
	return zone


func _process(delta: float) -> void:
	if _home_beam != null:
		_home_beam.rotation.y += delta * 1.1


func _init_materials() -> void:
	for k in range(4):
		var m := StandardMaterial3D.new()
		m.albedo_texture = ProcTextures.get_building_facade(k)
		m.roughness = 0.34
		m.metallic = 0.42
		m.emission_enabled = true
		m.emission_texture = ProcTextures.get_building_facade(k)
		m.emission_energy_multiplier = 0.28
		m.uv1_scale = Vector3(2.0, 3.0, 1.0)
		_facade_mats.append(m)

	_pole_mat = StandardMaterial3D.new()
	_pole_mat.albedo_color = Color(0.20, 0.24, 0.30, 1.0)
	_pole_mat.metallic = 0.65
	_pole_mat.roughness = 0.4

	_bulb_mat = StandardMaterial3D.new()
	_bulb_mat.albedo_color = Color(1.0, 0.92, 0.74, 1.0)
	_bulb_mat.emission_enabled = true
	_bulb_mat.emission = Color(1.0, 0.85, 0.62, 1.0)
	_bulb_mat.emission_energy_multiplier = 3.0

	_trunk_mat = StandardMaterial3D.new()
	_trunk_mat.albedo_color = Color(0.30, 0.20, 0.13, 1.0)

	_leaf_mat = StandardMaterial3D.new()
	_leaf_mat.albedo_color = Color(0.16, 0.40, 0.22, 1.0)
	_leaf_mat.roughness = 0.9


func _build_ground_and_perimeter() -> void:
	# Flat drivable ground collider spanning entire city.
	var ground_body := StaticBody3D.new()
	var gcol := CollisionShape3D.new()
	var gbox := BoxShape3D.new()
	gbox.size = Vector3(600.0, 2.0, 600.0)
	gcol.shape = gbox
	gcol.position = Vector3(0.0, -1.0, 0.0)
	ground_body.add_child(gcol)
	add_child(ground_body)

	var base_mesh := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(600.0, 600.0)
	base_mesh.mesh = pm
	var bmat := StandardMaterial3D.new()
	bmat.albedo_color = Color(0.18, 0.20, 0.24, 1.0)
	bmat.roughness = 0.92
	base_mesh.material_override = bmat
	base_mesh.position.y = -0.02
	add_child(base_mesh)

	# Perimeter walls keeping players neatly inside the city
	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.24, 0.28, 0.36, 1.0)
	wall_mat.roughness = 0.78

	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.30, 0.78, 1.0, 1.0)
	trim_mat.emission_enabled = true
	trim_mat.emission = Color(0.24, 0.72, 1.0, 1.0)
	trim_mat.emission_energy_multiplier = 1.6

	var len_span := WORLD_HALF * 2.0
	var walls: Array[Dictionary] = [
		{"pos": Vector3(0, 1.2, -WORLD_HALF), "size": Vector3(len_span, 2.4, 2.0)},
		{"pos": Vector3(0, 1.2, WORLD_HALF), "size": Vector3(len_span, 2.4, 2.0)},
		{"pos": Vector3(-WORLD_HALF, 1.2, 0), "size": Vector3(2.0, 2.4, len_span)},
		{"pos": Vector3(WORLD_HALF, 1.2, 0), "size": Vector3(2.0, 2.4, len_span)},
	]
	for w in walls:
		var pos: Vector3 = w["pos"]
		var sz: Vector3 = w["size"]
		_add_static_box(pos, sz, wall_mat, false)
		var trim_sz := Vector3(sz.x, 0.16, sz.z)
		_add_mesh_box(Vector3(pos.x, 2.38, pos.z), trim_sz, trim_mat)


func _build_road_grid() -> void:
	road_segments.clear()
	var asphalt_mat := StandardMaterial3D.new()
	asphalt_mat.albedo_texture = ProcTextures.get_city_asphalt()
	asphalt_mat.uv1_scale = Vector3(12.0, 12.0, 1.0)
	asphalt_mat.roughness = 0.80

	var stripe_mat := StandardMaterial3D.new()
	stripe_mat.albedo_color = Color(0.95, 0.78, 0.24, 1.0)
	stripe_mat.roughness = 0.65

	var white_mat := StandardMaterial3D.new()
	white_mat.albedo_color = Color(0.88, 0.90, 0.94, 1.0)

	var span := WORLD_HALF * 2.0
	for rc in ROAD_COORDS:
		# North-South road
		_add_mesh_box(Vector3(rc, 0.0, 0.0), Vector3(ROAD_WIDTH, 0.02, span), asphalt_mat)
		road_segments.append(
			PackedVector2Array([Vector2(rc, -WORLD_HALF), Vector2(rc, WORLD_HALF)])
		)
		# East-West road
		_add_mesh_box(Vector3(0.0, 0.005, rc), Vector3(span, 0.02, ROAD_WIDTH), asphalt_mat)
		road_segments.append(
			PackedVector2Array([Vector2(-WORLD_HALF, rc), Vector2(WORLD_HALF, rc)])
		)

		# Dashed centerlines avoiding intersections
		for d in range(-200, 204, 12):
			if _near_road_coord(float(d), ROAD_HALF + 3.0):
				continue
			_add_mesh_box(Vector3(rc, 0.022, float(d)), Vector3(0.32, 0.01, 5.2), stripe_mat)
			_add_mesh_box(Vector3(float(d), 0.022, rc), Vector3(5.2, 0.01, 0.32), stripe_mat)

	# Crosswalks at intersections
	for rx in ROAD_COORDS:
		for rz in ROAD_COORDS:
			for stripe_off in [-6.0, -3.6, -1.2, 1.2, 3.6, 6.0]:
				_add_mesh_box(
					Vector3(rx + stripe_off, 0.024, rz - ROAD_HALF - 1.8),
					Vector3(1.1, 0.01, 2.8),
					white_mat,
				)
				_add_mesh_box(
					Vector3(rx + stripe_off, 0.024, rz + ROAD_HALF + 1.8),
					Vector3(1.1, 0.01, 2.8),
					white_mat,
				)
				_add_mesh_box(
					Vector3(rx - ROAD_HALF - 1.8, 0.024, rz + stripe_off),
					Vector3(2.8, 0.01, 1.1),
					white_mat,
				)
				_add_mesh_box(
					Vector3(rx + ROAD_HALF + 1.8, 0.024, rz + stripe_off),
					Vector3(2.8, 0.01, 1.1),
					white_mat,
				)


func _near_road_coord(val: float, margin: float) -> bool:
	for rc in ROAD_COORDS:
		if absf(val - rc) < margin:
			return true
	return false


func _build_home_district(center: Vector3) -> void:
	# Lush residential lawn lot
	var lawn_mat := StandardMaterial3D.new()
	lawn_mat.albedo_texture = ProcTextures.get_grass()
	lawn_mat.uv1_scale = Vector3(12.0, 12.0, 1.0)
	lawn_mat.roughness = 0.92
	_add_mesh_box(center + Vector3(0.0, 0.01, 0.0), Vector3(76.0, 0.03, 76.0), lawn_mat)

	# Concrete driveway from street (z=59) straight to garage & front court (z=116)
	var drive_mat := StandardMaterial3D.new()
	drive_mat.albedo_color = Color(0.32, 0.34, 0.38, 1.0)
	drive_mat.roughness = 0.85
	_add_mesh_box(Vector3(0.0, 0.028, 86.0), Vector3(16.0, 0.03, 56.0), drive_mat)
	_add_mesh_box(Vector3(10.0, 0.028, 108.0), Vector3(24.0, 0.03, 18.0), drive_mat)

	# Modern villa main house
	var stucco_mat := StandardMaterial3D.new()
	stucco_mat.albedo_color = Color(0.68, 0.66, 0.62, 1.0)
	stucco_mat.roughness = 0.85

	var dark_trim_mat := StandardMaterial3D.new()
	dark_trim_mat.albedo_color = Color(0.16, 0.19, 0.24, 1.0)
	dark_trim_mat.roughness = 0.45

	var warm_win_mat := StandardMaterial3D.new()
	warm_win_mat.albedo_color = Color(0.95, 0.82, 0.56, 1.0)
	warm_win_mat.emission_enabled = true
	warm_win_mat.emission = Color(1.0, 0.76, 0.42, 1.0)
	warm_win_mat.emission_energy_multiplier = 0.92

	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.46, 0.29, 0.18, 1.0)
	wood_mat.roughness = 0.78

	# Main house volume (left/back of lot)
	_add_static_box(Vector3(-8.0, 4.5, 121.0), Vector3(22.0, 9.0, 14.0), stucco_mat, true)
	# Upper cantilever terrace floor
	_add_mesh_box(Vector3(-6.0, 9.3, 119.0), Vector3(26.0, 0.8, 18.0), dark_trim_mat)
	# Wood porch accent
	_add_mesh_box(Vector3(-8.0, 0.12, 112.0), Vector3(16.0, 0.22, 5.0), wood_mat)
	# Warm glowing windows facing driveway & street
	_add_mesh_box(Vector3(-12.5, 3.0, 113.9), Vector3(6.2, 3.2, 0.2), warm_win_mat)
	_add_mesh_box(Vector3(-2.5, 3.0, 113.9), Vector3(3.6, 3.4, 0.2), warm_win_mat)
	_add_mesh_box(Vector3(-8.0, 6.8, 113.9), Vector3(14.0, 2.2, 0.2), warm_win_mat)
	# Porch light
	var porch_light := OmniLight3D.new()
	porch_light.position = Vector3(-4.0, 4.2, 109.0)
	porch_light.light_color = Color(1.0, 0.82, 0.56, 1.0)
	porch_light.light_energy = 1.15
	porch_light.omni_range = 16.0
	add_child(porch_light)

	# Attached open garage bay beside the house
	_add_static_box(Vector3(14.0, 3.0, 125.0), Vector3(16.0, 6.0, 2.0), stucco_mat, true)
	_add_static_box(Vector3(21.5, 3.0, 118.0), Vector3(1.5, 6.0, 16.0), stucco_mat, true)
	_add_mesh_box(Vector3(13.5, 6.0, 117.5), Vector3(18.0, 0.8, 17.5), dark_trim_mat)
	# Glowing garage light strip
	var g_strip := StandardMaterial3D.new()
	g_strip.albedo_color = Color(0.55, 0.92, 1.0, 1.0)
	g_strip.emission_enabled = true
	g_strip.emission = Color(0.32, 0.86, 1.0, 1.0)
	g_strip.emission_energy_multiplier = 2.6
	_add_mesh_box(Vector3(13.5, 5.5, 109.2), Vector3(15.0, 0.22, 0.35), g_strip)

	# Floating emerald-gold Home beacon ring above driveway entrance
	var beacon_mat := StandardMaterial3D.new()
	beacon_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beacon_mat.albedo_color = Color(0.24, 0.92, 0.62, 0.72)
	beacon_mat.emission_enabled = true
	beacon_mat.emission = Color(0.24, 0.92, 0.62, 1.0)
	beacon_mat.emission_energy_multiplier = 2.4
	beacon_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	_home_beam = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 2.6
	torus.outer_radius = 3.1
	_home_beam.mesh = torus
	_home_beam.material_override = beacon_mat
	_home_beam.position = Vector3(0.0, 0.14, 102.0)
	add_child(_home_beam)

	# Low garden hedges flanking driveway entrance
	var hedge_mat := StandardMaterial3D.new()
	hedge_mat.albedo_color = Color(0.14, 0.34, 0.18, 1.0)
	hedge_mat.roughness = 0.92
	_add_mesh_box(Vector3(-19.0, 0.9, 66.0), Vector3(20.0, 1.8, 1.8), hedge_mat)
	_add_mesh_box(Vector3(19.0, 0.9, 66.0), Vector3(20.0, 1.8, 1.8), hedge_mat)

	# Yard trees around home lot
	for tp in [
		Vector3(-28, 0, 74),
		Vector3(-30, 0, 102),
		Vector3(-28, 0, 128),
		Vector3(29, 0, 76),
		Vector3(31, 0, 114),
		Vector3(30, 0, 132),
	]:
		_spawn_tree(tp, 1.05)


func _build_central_park(center: Vector3) -> void:
	var grass_mat := StandardMaterial3D.new()
	grass_mat.albedo_texture = ProcTextures.get_grass()
	grass_mat.uv1_scale = Vector3(14.0, 14.0, 1.0)
	grass_mat.roughness = 0.94
	_add_mesh_box(center + Vector3(0.0, 0.01, 0.0), Vector3(76.0, 0.03, 76.0), grass_mat)

	# Stone plaza crosspaths
	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.45, 0.46, 0.48, 1.0)
	stone_mat.roughness = 0.84
	_add_mesh_box(center + Vector3(0.0, 0.024, 0.0), Vector3(12.0, 0.03, 76.0), stone_mat)
	_add_mesh_box(center + Vector3(0.0, 0.024, 0.0), Vector3(76.0, 0.03, 12.0), stone_mat)

	# Glowing central fountain ring
	var ring := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 9.0
	cm.bottom_radius = 9.4
	cm.height = 0.9
	ring.mesh = cm
	ring.material_override = stone_mat
	ring.position = center + Vector3(0.0, 0.45, 0.0)
	add_child(ring)

	var sb := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var cs := CylinderShape3D.new()
	cs.radius = 9.3
	cs.height = 1.4
	col.shape = cs
	col.position = center + Vector3(0.0, 0.7, 0.0)
	sb.add_child(col)
	add_child(sb)

	var water := MeshInstance3D.new()
	var wm := CylinderMesh.new()
	wm.top_radius = 8.0
	wm.bottom_radius = 8.0
	wm.height = 0.96
	water.mesh = wm
	var wmat := StandardMaterial3D.new()
	wmat.albedo_color = Color(0.18, 0.62, 0.88, 1.0)
	wmat.roughness = 0.14
	wmat.metallic = 0.25
	wmat.emission_enabled = true
	wmat.emission = Color(0.12, 0.46, 0.72, 1.0)
	wmat.emission_energy_multiplier = 0.55
	water.material_override = wmat
	water.position = center + Vector3(0.0, 0.48, 0.0)
	add_child(water)

	# Park trees in the 4 quadrants
	for qx in [-24.0, 24.0]:
		for qz in [-24.0, 24.0]:
			_spawn_tree(center + Vector3(qx - 6.0, 0.0, qz - 5.0), 1.1)
			_spawn_tree(center + Vector3(qx + 7.0, 0.0, qz + 6.0), 0.95)


func _build_downtown_block(center: Vector3, seed_val: int, tall: bool) -> void:
	var plaza_mat := StandardMaterial3D.new()
	plaza_mat.albedo_color = Color(0.24, 0.26, 0.31, 1.0)
	plaza_mat.roughness = 0.82
	_add_mesh_box(center + Vector3(0.0, 0.01, 0.0), Vector3(76.0, 0.03, 76.0), plaza_mat)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	var accent_mat := StandardMaterial3D.new()
	var ac: Color = [
		Color(0.28, 0.78, 1.0),
		Color(0.98, 0.52, 0.18),
		Color(0.35, 0.92, 0.68),
	][seed_val % 3]
	accent_mat.albedo_color = ac
	accent_mat.emission_enabled = true
	accent_mat.emission = ac
	accent_mat.emission_energy_multiplier = 2.0

	var offsets: Array[Vector2] = [
		Vector2(-19.0, -19.0),
		Vector2(19.0, -19.0),
		Vector2(-19.0, 19.0),
		Vector2(19.0, 19.0),
	]
	for off in offsets:
		var bw := rng.randf_range(22.0, 29.0)
		var bd := rng.randf_range(22.0, 29.0)
		var bh := rng.randf_range(38.0, 86.0) if tall else rng.randf_range(18.0, 42.0)
		var pos := center + Vector3(off.x, bh * 0.5, off.y)
		var mat := _facade_mats[rng.randi_range(0, _facade_mats.size() - 1)]
		_add_static_box(pos, Vector3(bw, bh, bd), mat, true)
		_add_mesh_box(
			center + Vector3(off.x, bh + 0.35, off.y), Vector3(bw + 0.6, 0.7, bd + 0.6), accent_mat
		)


func _build_neighborhood_block(center: Vector3, seed_val: int) -> void:
	var plaza_mat := StandardMaterial3D.new()
	plaza_mat.albedo_color = Color(0.26, 0.28, 0.32, 1.0)
	plaza_mat.roughness = 0.85
	_add_mesh_box(center + Vector3(0.0, 0.01, 0.0), Vector3(76.0, 0.03, 76.0), plaza_mat)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	for off in [Vector2(-20.0, -18.0), Vector2(20.0, 18.0)]:
		var bw := rng.randf_range(20.0, 26.0)
		var bd := rng.randf_range(18.0, 24.0)
		var bh := rng.randf_range(12.0, 22.0)
		var mat := _facade_mats[rng.randi_range(0, _facade_mats.size() - 1)]
		_add_static_box(center + Vector3(off.x, bh * 0.5, off.y), Vector3(bw, bh, bd), mat, true)

	_spawn_tree(center + Vector3(20.0, 0.0, -20.0), 1.15)
	_spawn_tree(center + Vector3(-20.0, 0.0, 20.0), 1.15)
	_spawn_tree(center + Vector3(0.0, 0.0, 0.0), 1.0)


func _build_streetlights() -> void:
	for rc in ROAD_COORDS:
		for d in [-190.0, -100.0, -28.0, 28.0, 100.0, 190.0]:
			_spawn_lamp(Vector3(rc + ROAD_HALF + 1.4, 0.0, d), -1.0)
			_spawn_lamp(Vector3(d, 0.0, rc - ROAD_HALF - 1.4), 1.0)


func _spawn_lamp(pos: Vector3, side: float) -> void:
	var pole := MeshInstance3D.new()
	var pm := BoxMesh.new()
	pm.size = Vector3(0.22, 7.0, 0.22)
	pole.mesh = pm
	pole.material_override = _pole_mat
	pole.position = pos + Vector3(0.0, 3.5, 0.0)
	add_child(pole)

	var bulb := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.9, 0.16, 0.4)
	bulb.mesh = bm
	bulb.material_override = _bulb_mat
	bulb.position = Vector3(side * 0.8, 3.45, 0.0)
	pole.add_child(bulb)


func _spawn_tree(pos: Vector3, scale_factor: float) -> void:
	var tree := Node3D.new()
	tree.position = pos
	tree.scale = Vector3.ONE * scale_factor
	var trunk := MeshInstance3D.new()
	var tm := CylinderMesh.new()
	tm.top_radius = 0.25
	tm.bottom_radius = 0.36
	tm.height = 3.2
	trunk.mesh = tm
	trunk.material_override = _trunk_mat
	trunk.position.y = 1.6
	tree.add_child(trunk)

	var crown := MeshInstance3D.new()
	var cm := SphereMesh.new()
	cm.radius = 2.6
	cm.height = 4.6
	crown.mesh = cm
	crown.material_override = _leaf_mat
	crown.position.y = 4.2
	tree.add_child(crown)
	add_child(tree)


func _add_mesh_box(pos: Vector3, sz: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = sz
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	return mi


func _add_static_box(pos: Vector3, sz: Vector3, mat: Material, add_to_map: bool) -> void:
	_add_mesh_box(pos, sz, mat)
	var sb := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = sz
	col.shape = box
	col.position = pos
	sb.add_child(col)
	add_child(sb)
	if add_to_map:
		minimap_buildings.append(Rect2(pos.x - sz.x * 0.5, pos.z - sz.z * 0.5, sz.x, sz.z))
