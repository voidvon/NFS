class_name RaceTrackBuilder
extends Node3D

const ROAD_HALF_WIDTH: float = 10.5
const CURB_WIDTH: float = 1.25
const BARRIER_HEIGHT: float = 1.45
const SAMPLE_STEP: float = 4.5

# {"pos": Vector3, "fwd": Vector3, "right": Vector3, "dist": float}
var samples: Array[Dictionary] = []
var total_length: float = 0.0
var bounds_xz: Rect2 = Rect2()


func build_track() -> void:
	_sample_curve()
	_build_ground_collider()
	_build_road_and_barriers()
	_build_start_gantry()
	_build_environment_props()


func get_sample(index: int) -> Dictionary:
	return samples[posmod(index, samples.size())]


func get_minimap_points() -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in range(0, samples.size(), 2):
		var p: Vector3 = samples[i]["pos"]
		pts.append(Vector2(p.x, p.z))
	return pts


func get_closest_sample_index(world_pos: Vector3, hint_idx: int = -1, window: int = 24) -> int:
	var n := samples.size()
	if n == 0:
		return 0
	var best_idx := 0
	var best_d2 := INF
	if hint_idx >= 0:
		for offset in range(-6, window):
			var idx := posmod(hint_idx + offset, n)
			var p: Vector3 = samples[idx]["pos"]
			var d2 := (
				(p.x - world_pos.x) * (p.x - world_pos.x)
				+ (p.z - world_pos.z) * (p.z - world_pos.z)
			)
			if d2 < best_d2:
				best_d2 = d2
				best_idx = idx
		if best_d2 < 900.0:
			return best_idx
	for i in range(n):
		var p: Vector3 = samples[i]["pos"]
		var d2 := (
			(p.x - world_pos.x) * (p.x - world_pos.x) + (p.z - world_pos.z) * (p.z - world_pos.z)
		)
		if d2 < best_d2:
			best_d2 = d2
			best_idx = i
	return best_idx


func get_spawn_transform(back_offset: float, lateral_offset: float) -> Transform3D:
	var dist := fposmod(total_length - back_offset, total_length)
	var idx := 0
	for i in range(samples.size()):
		if float(samples[i]["dist"]) >= dist:
			idx = i
			break
	var s := get_sample(idx)
	var pos: Vector3 = (s["pos"] as Vector3) + (s["right"] as Vector3) * lateral_offset
	pos.y = 0.05
	var fwd: Vector3 = s["fwd"]
	var basis := Basis.looking_at(fwd, Vector3.UP)
	return Transform3D(basis, pos)


func _sample_curve() -> void:
	samples.clear()
	var ctrl_pts: Array[Vector3] = [
		Vector3(0, 0, 0),
		Vector3(0, 0, -145),
		Vector3(60, 0, -245),
		Vector3(185, 0, -255),
		Vector3(270, 0, -165),
		Vector3(265, 0, -35),
		Vector3(200, 0, 48),
		Vector3(235, 0, 148),
		Vector3(155, 0, 220),
		Vector3(42, 0, 195),
		Vector3(-8, 0, 105),
	]

	var curve := Curve3D.new()
	var n := ctrl_pts.size()
	for i in range(n):
		var p_prev := ctrl_pts[posmod(i - 1, n)]
		var p_curr := ctrl_pts[i]
		var p_next := ctrl_pts[posmod(i + 1, n)]
		var tan_dir := (p_next - p_prev) * 0.22
		curve.add_point(p_curr, -tan_dir, tan_dir)
	curve.add_point(
		ctrl_pts[0], -(ctrl_pts[1] - ctrl_pts[n - 1]) * 0.22, (ctrl_pts[1] - ctrl_pts[n - 1]) * 0.22
	)
	curve.bake_interval = 1.5

	total_length = curve.get_baked_length()
	var count := maxi(24, int(round(total_length / SAMPLE_STEP)))
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF

	for i in range(count):
		var d := (float(i) / float(count)) * total_length
		var p := curve.sample_baked(d, true)
		var d_next := fposmod(d + 2.0, total_length)
		var p_next := curve.sample_baked(d_next, true)
		var fwd := p_next - p
		fwd.y = 0.0
		fwd = fwd.normalized()
		var right := fwd.cross(Vector3.UP).normalized()
		samples.append({"pos": p, "fwd": fwd, "right": right, "dist": d})
		min_x = minf(min_x, p.x)
		max_x = maxf(max_x, p.x)
		min_z = minf(min_z, p.z)
		max_z = maxf(max_z, p.z)

	var pad := 45.0
	bounds_xz = Rect2(
		min_x - pad, min_z - pad, (max_x - min_x) + pad * 2.0, (max_z - min_z) + pad * 2.0
	)


func _build_ground_collider() -> void:
	# Infinite-feel flat floor collision prevents falling through any mesh seam.
	var sb := StaticBody3D.new()
	sb.name = "GroundCollider"
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1200.0, 2.0, 1200.0)
	col.shape = box
	col.position = Vector3(120.0, -1.0, 0.0)
	sb.add_child(col)
	add_child(sb)

	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1200.0, 1200.0)
	ground.mesh = pm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_texture = ProcTextures.get_grass()
	gmat.uv1_scale = Vector3(90.0, 90.0, 1.0)
	gmat.roughness = 0.94
	ground.material_override = gmat
	ground.position = Vector3(120.0, -0.06, 0.0)
	add_child(ground)


func _build_road_and_barriers() -> void:
	var n := samples.size()
	var st_road := SurfaceTool.new()
	st_road.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_curb := SurfaceTool.new()
	st_curb.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_wall := SurfaceTool.new()
	st_wall.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_neon := SurfaceTool.new()
	st_neon.begin(Mesh.PRIMITIVE_TRIANGLES)

	var wall_faces := PackedVector3Array()

	for i in range(n):
		var a := samples[i]
		var b := samples[(i + 1) % n]
		var pa: Vector3 = a["pos"]
		var pb: Vector3 = b["pos"]
		var ra: Vector3 = a["right"]
		var rb: Vector3 = b["right"]
		var va := float(a["dist"]) / 14.0
		var vb := (total_length if i == n - 1 else float(b["dist"])) / 14.0

		# Road surface quad
		var al := pa - ra * ROAD_HALF_WIDTH + Vector3(0.0, 0.0, 0.0)
		var ar := pa + ra * ROAD_HALF_WIDTH + Vector3(0.0, 0.0, 0.0)
		var bl := pb - rb * ROAD_HALF_WIDTH + Vector3(0.0, 0.0, 0.0)
		var br := pb + rb * ROAD_HALF_WIDTH + Vector3(0.0, 0.0, 0.0)
		_add_quad(
			st_road, al, ar, br, bl, Vector2(0, va), Vector2(1, va), Vector2(1, vb), Vector2(0, vb)
		)

		# Curbs + Barriers on both sides
		var outer_off := ROAD_HALF_WIDTH + CURB_WIDTH
		for side: float in [-1.0, 1.0]:
			var ca0: Vector3 = pa + ra * (side * ROAD_HALF_WIDTH) + Vector3(0.0, 0.03, 0.0)
			var ca1: Vector3 = pa + ra * (side * outer_off) + Vector3(0.0, 0.03, 0.0)
			var cb0: Vector3 = pb + rb * (side * ROAD_HALF_WIDTH) + Vector3(0.0, 0.03, 0.0)
			var cb1: Vector3 = pb + rb * (side * outer_off) + Vector3(0.0, 0.03, 0.0)
			var cv0 := float(a["dist"]) / 6.0
			var cv1 := (total_length if i == n - 1 else float(b["dist"])) / 6.0
			if side > 0.0:
				_add_quad(
					st_curb,
					ca0,
					ca1,
					cb1,
					cb0,
					Vector2(0, cv0),
					Vector2(1, cv0),
					Vector2(1, cv1),
					Vector2(0, cv1)
				)
			else:
				_add_quad(
					st_curb,
					ca1,
					ca0,
					cb0,
					cb1,
					Vector2(0, cv0),
					Vector2(1, cv0),
					Vector2(1, cv1),
					Vector2(0, cv1)
				)

			# Outer concrete wall + collision
			var wb_a: Vector3 = pa + ra * (side * outer_off)
			var wb_b: Vector3 = pb + rb * (side * outer_off)
			var wt_a: Vector3 = wb_a + Vector3(0.0, BARRIER_HEIGHT, 0.0)
			var wt_b: Vector3 = wb_b + Vector3(0.0, BARRIER_HEIGHT, 0.0)
			if side > 0.0:
				_add_quad(
					st_wall,
					wb_a,
					wt_a,
					wt_b,
					wb_b,
					Vector2(0, cv0),
					Vector2(1, cv0),
					Vector2(1, cv1),
					Vector2(0, cv1)
				)
			else:
				_add_quad(
					st_wall,
					wb_b,
					wt_b,
					wt_a,
					wb_a,
					Vector2(0, cv1),
					Vector2(1, cv1),
					Vector2(1, cv0),
					Vector2(0, cv0)
				)

			# Collision triangles
			wall_faces.append(wb_a)
			wall_faces.append(wt_a)
			wall_faces.append(wt_b)
			wall_faces.append(wb_a)
			wall_faces.append(wt_b)
			wall_faces.append(wb_b)

			# Neon strip along barrier top
			var nb_a: Vector3 = (
				pa + ra * (side * (outer_off - 0.06)) + Vector3(0.0, BARRIER_HEIGHT - 0.14, 0.0)
			)
			var nb_b: Vector3 = (
				pb + rb * (side * (outer_off - 0.06)) + Vector3(0.0, BARRIER_HEIGHT - 0.14, 0.0)
			)
			var nt_a: Vector3 = nb_a + Vector3(0.0, 0.14, 0.0)
			var nt_b: Vector3 = nb_b + Vector3(0.0, 0.14, 0.0)
			if side > 0.0:
				_add_quad(
					st_neon,
					nb_a,
					nt_a,
					nt_b,
					nb_b,
					Vector2.ZERO,
					Vector2.RIGHT,
					Vector2.ONE,
					Vector2.DOWN
				)
			else:
				_add_quad(
					st_neon,
					nb_b,
					nt_b,
					nt_a,
					nb_a,
					Vector2.ZERO,
					Vector2.RIGHT,
					Vector2.ONE,
					Vector2.DOWN
				)

	var road_mat := StandardMaterial3D.new()
	road_mat.albedo_texture = ProcTextures.get_track_asphalt()
	road_mat.roughness = 0.78
	road_mat.metallic = 0.08
	road_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var road_mi := MeshInstance3D.new()
	road_mi.mesh = st_road.commit()
	road_mi.material_override = road_mat
	add_child(road_mi)

	var curb_mat := StandardMaterial3D.new()
	curb_mat.albedo_texture = ProcTextures.get_curb_stripe()
	curb_mat.roughness = 0.72
	curb_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var curb_mi := MeshInstance3D.new()
	curb_mi.mesh = st_curb.commit()
	curb_mi.material_override = curb_mat
	add_child(curb_mi)

	var wall_mat := StandardMaterial3D.new()
	wall_mat.albedo_color = Color(0.24, 0.27, 0.34, 1.0)
	wall_mat.roughness = 0.85
	wall_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var wall_mi := MeshInstance3D.new()
	wall_mi.mesh = st_wall.commit()
	wall_mi.material_override = wall_mat
	add_child(wall_mi)

	var neon_mat := StandardMaterial3D.new()
	neon_mat.albedo_color = Color(0.98, 0.56, 0.20, 1.0)
	neon_mat.emission_enabled = true
	neon_mat.emission = Color(0.96, 0.45, 0.14, 1.0)
	neon_mat.emission_energy_multiplier = 2.0
	neon_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var neon_mi := MeshInstance3D.new()
	neon_mi.mesh = st_neon.commit()
	neon_mi.material_override = neon_mat
	add_child(neon_mi)

	# Barrier collision body
	var barrier_body := StaticBody3D.new()
	barrier_body.name = "BarrierCollider"
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(wall_faces)
	shape.backface_collision = true
	var col := CollisionShape3D.new()
	col.shape = shape
	barrier_body.add_child(col)
	add_child(barrier_body)


func _add_quad(
	st: SurfaceTool,
	p0: Vector3,
	p1: Vector3,
	p2: Vector3,
	p3: Vector3,
	uv0: Vector2,
	uv1: Vector2,
	uv2: Vector2,
	uv3: Vector2,
) -> void:
	var n := (p1 - p0).cross(p3 - p0).normalized()
	if n == Vector3.ZERO:
		n = Vector3.UP
	st.set_normal(n)
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_normal(n)
	st.set_uv(uv1)
	st.add_vertex(p1)
	st.set_normal(n)
	st.set_uv(uv2)
	st.add_vertex(p2)

	st.set_normal(n)
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_normal(n)
	st.set_uv(uv2)
	st.add_vertex(p2)
	st.set_normal(n)
	st.set_uv(uv3)
	st.add_vertex(p3)


func _build_start_gantry() -> void:
	var s := get_sample(0)
	var pos: Vector3 = s["pos"]
	var fwd: Vector3 = s["fwd"]
	var gantry := Node3D.new()
	gantry.position = pos
	gantry.basis = Basis.looking_at(fwd, Vector3.UP)
	add_child(gantry)

	# Checkered paint stripe across road
	var line_mi := MeshInstance3D.new()
	var line_bm := BoxMesh.new()
	line_bm.size = Vector3(ROAD_HALF_WIDTH * 2.0, 0.03, 2.8)
	line_mi.mesh = line_bm
	var line_mat := StandardMaterial3D.new()
	line_mat.albedo_texture = ProcTextures.get_checkered()
	line_mat.roughness = 0.7
	line_mi.material_override = line_mat
	line_mi.position = Vector3(0.0, 0.02, 0.0)
	gantry.add_child(line_mi)

	var pillar_mat := StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(0.14, 0.16, 0.22, 1.0)
	pillar_mat.metallic = 0.55
	pillar_mat.roughness = 0.45

	var span := ROAD_HALF_WIDTH + CURB_WIDTH + 0.8
	for sx in [-1.0, 1.0]:
		var p := MeshInstance3D.new()
		var pbox := BoxMesh.new()
		pbox.size = Vector3(1.1, 8.2, 1.1)
		p.mesh = pbox
		p.material_override = pillar_mat
		p.position = Vector3(sx * span, 4.1, 0.0)
		gantry.add_child(p)

	var banner := MeshInstance3D.new()
	var bbox := BoxMesh.new()
	bbox.size = Vector3(span * 2.0 + 1.2, 1.65, 0.9)
	banner.mesh = bbox
	var bmat := StandardMaterial3D.new()
	bmat.albedo_texture = ProcTextures.get_checkered()
	bmat.emission_enabled = true
	bmat.emission_texture = ProcTextures.get_checkered()
	bmat.emission_energy_multiplier = 0.45
	banner.material_override = bmat
	banner.position = Vector3(0.0, 7.6, 0.0)
	gantry.add_child(banner)

	var accent_bar := MeshInstance3D.new()
	var abox := BoxMesh.new()
	abox.size = Vector3(span * 2.0 + 1.4, 0.24, 1.05)
	accent_bar.mesh = abox
	var amat := StandardMaterial3D.new()
	amat.albedo_color = Color(0.98, 0.48, 0.14, 1.0)
	amat.emission_enabled = true
	amat.emission = Color(0.98, 0.48, 0.14, 1.0)
	amat.emission_energy_multiplier = 2.6
	accent_bar.material_override = amat
	accent_bar.position = Vector3(0.0, 6.65, 0.0)
	gantry.add_child(accent_bar)


func _build_environment_props() -> void:
	# Streetlamps around the perimeter
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.22, 0.25, 0.32, 1.0)
	pole_mat.metallic = 0.65
	pole_mat.roughness = 0.4

	var bulb_mat := StandardMaterial3D.new()
	bulb_mat.albedo_color = Color(1.0, 0.94, 0.80, 1.0)
	bulb_mat.emission_enabled = true
	bulb_mat.emission = Color(1.0, 0.88, 0.68, 1.0)
	bulb_mat.emission_energy_multiplier = 3.2

	var step_idx := 10
	for i in range(0, samples.size(), step_idx):
		var s := samples[i]
		var side := -1.0 if ((i / step_idx) % 2 == 0) else 1.0
		var p: Vector3 = (
			(s["pos"] as Vector3)
			+ (s["right"] as Vector3) * (side * (ROAD_HALF_WIDTH + CURB_WIDTH + 1.4))
		)
		var pole := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.22, 7.2, 0.22)
		pole.mesh = pm
		pole.material_override = pole_mat
		pole.position = p + Vector3(0.0, 3.6, 0.0)
		add_child(pole)

		var arm := MeshInstance3D.new()
		var am := BoxMesh.new()
		am.size = Vector3(2.4, 0.16, 0.16)
		arm.mesh = am
		arm.material_override = pole_mat
		arm.position = Vector3(-side * 1.1, 3.55, 0.0)
		pole.basis = Basis.looking_at(s["fwd"] as Vector3, Vector3.UP)
		pole.add_child(arm)

		var bulb := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.9, 0.14, 0.34)
		bulb.mesh = bm
		bulb.material_override = bulb_mat
		bulb.position = Vector3(-side * 1.9, 3.45, 0.0)
		pole.add_child(bulb)

	# Stylized city skyline & trees well clear of track
	var rng := RandomNumberGenerator.new()
	rng.seed = 8088
	var facade_mats: Array[StandardMaterial3D] = []
	for k in range(4):
		var m := StandardMaterial3D.new()
		m.albedo_texture = ProcTextures.get_building_facade(k)
		m.roughness = 0.35
		m.metallic = 0.45
		m.emission_enabled = true
		m.emission_texture = ProcTextures.get_building_facade(k)
		m.emission_energy_multiplier = 0.25
		m.uv1_scale = Vector3(2.0, 3.0, 1.0)
		facade_mats.append(m)

	var tree_trunk_mat := StandardMaterial3D.new()
	tree_trunk_mat.albedo_color = Color(0.28, 0.20, 0.13, 1.0)
	var tree_leaf_mat := StandardMaterial3D.new()
	tree_leaf_mat.albedo_color = Color(0.16, 0.38, 0.20, 1.0)
	tree_leaf_mat.roughness = 0.9

	for _b in range(56):
		var cand := Vector3(
			rng.randf_range(bounds_xz.position.x - 40.0, bounds_xz.end.x + 40.0),
			0.0,
			rng.randf_range(bounds_xz.position.y - 40.0, bounds_xz.end.y + 40.0),
		)
		var bw := rng.randf_range(16.0, 34.0)
		var bd := rng.randf_range(16.0, 34.0)
		var clearance := ROAD_HALF_WIDTH + CURB_WIDTH + maxf(bw, bd) * 0.72 + 12.0
		if _distance_to_track(cand) < clearance:
			continue
		var bh := rng.randf_range(22.0, 78.0)
		var bldg := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(bw, bh, bd)
		bldg.mesh = bm
		bldg.material_override = facade_mats[rng.randi_range(0, facade_mats.size() - 1)]
		bldg.position = Vector3(cand.x, bh * 0.5, cand.z)
		add_child(bldg)

	for _t in range(72):
		var cand := Vector3(
			rng.randf_range(bounds_xz.position.x, bounds_xz.end.x),
			0.0,
			rng.randf_range(bounds_xz.position.y, bounds_xz.end.y),
		)
		if _distance_to_track(cand) < ROAD_HALF_WIDTH + CURB_WIDTH + 6.5:
			continue
		var tree := Node3D.new()
		tree.position = cand
		var trunk := MeshInstance3D.new()
		var tm := CylinderMesh.new()
		tm.top_radius = 0.25
		tm.bottom_radius = 0.35
		tm.height = 3.2
		trunk.mesh = tm
		trunk.material_override = tree_trunk_mat
		trunk.position.y = 1.6
		tree.add_child(trunk)

		var crown := MeshInstance3D.new()
		var cm := SphereMesh.new()
		cm.radius = rng.randf_range(2.2, 3.4)
		cm.height = cm.radius * 1.9
		crown.mesh = cm
		crown.material_override = tree_leaf_mat
		crown.position.y = 4.2
		tree.add_child(crown)
		add_child(tree)


func _distance_to_track(pos: Vector3) -> float:
	var best_d2 := INF
	for i in range(0, samples.size(), 2):
		var p: Vector3 = samples[i]["pos"]
		var d2 := (p.x - pos.x) * (p.x - pos.x) + (p.z - pos.z) * (p.z - pos.z)
		if d2 < best_d2:
			best_d2 = d2
	return sqrt(best_d2)
