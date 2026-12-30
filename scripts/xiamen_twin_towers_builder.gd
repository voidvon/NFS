class_name XiamenTwinTowersBuilder
extends RefCounted

# Sculpted high-fidelity 3D landmark builder for Xiamen Shimao Straits Towers (厦门双子塔 / 世茂海峡大厦).
# Faithfully models:
#   - Twin 300m-class (1:1 landmark) parallel same-direction Bougainvillea/sail towers
#   - Tall nearly-vertical inland-NW mast spine meeting a sweeping convex seaward-SE sail arch
#   - Razor-sharp pointed sail apexes + translucent glazed steel-lattice crowns (top ~14%)
#   - Solid 3D beveled silver-aluminum spine fins (zero degenerate faces or shading seams)
#   - Curved-corner cream-limestone Shimao Emall wave podium with ribbon glazing & canopy

const TOWER_SHADER_PATH: String = "res://shaders/shimao_twin_towers.gdshader"
const TOWER_ALBEDO_TEX_PATH: String = "res://assets/textures/env/twin_tower_facade_albedo.png"
const TOWER_PBR_TEX_PATH: String = "res://assets/textures/env/twin_tower_facade_pbr.png"
const TOWER_SIGNS_TEX_PATH: String = "res://assets/textures/env/twin_tower_signs.png"
const EMALL_STONE_TEX_PATH: String = "res://assets/textures/env/twin_podium_emall_albedo.png"
const EMALL_GLASS_TEX_PATH: String = "res://assets/textures/env/twin_podium_emall_glass.png"
const TOWER_A_HEIGHT := 300.0
const TOWER_B_HEIGHT := 261.0
const RING_COUNT: int = 32
const SEG_COUNT: int = 40
const TEX_BAYS_PER_TILE: float = 32.0


static func build_landmark(
	parent: Node3D,
	tower_a: Vector2,
	tower_b: Vector2,
	base_y: float,
	podium_stone_mat: Material,
	_podium_glass_mat: Material,
	white_steel_mat: Material,
	dark_iron_mat: Material
) -> Node3D:
	# Position cleanly inland of Yanwu Bridge so the Emall podium & towers clear the start gantry
	var mid := (tower_a + tower_b) * 0.5
	var axis_ab := tower_b - tower_a
	var yaw := atan2(axis_ab.x, axis_ab.y)  # +Z points SE (A -> B), +X points NE (inland)

	var root := Node3D.new()
	root.name = "ShimaoTwinTowers"
	root.position = Vector3(mid.x, base_y, mid.y)
	# The geographic axis points straight at the overlook. Turn only the
	# decorative model on its midpoint so both crowns remain visible.
	root.rotation.y = yaw - deg_to_rad(24.0)

	# The authored tower and podium geometry uses half-scale local units.
	root.scale = Vector3.ONE * 2.0
	var half_sep := axis_ab.length() * 0.25
	var tower_mat := _create_tower_material()
	var silver_trim_mat := _create_silver_trim_material()
	var travertine_mat := _create_travertine_material(podium_stone_mat)

	var glass_st := SurfaceTool.new()
	glass_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trim_st := SurfaceTool.new()
	trim_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sign_st := SurfaceTool.new()
	sign_st.begin(Mesh.PRIMITIVE_TRIANGLES)

	for side_v in [-1.0, 1.0]:
		var side: float = float(side_v)
		_append_sail_tower(glass_st, trim_st, sign_st, side, half_sep)

	glass_st.generate_normals()
	glass_st.index()
	var glass_mesh := glass_st.commit()
	glass_mesh.surface_set_material(0, tower_mat)
	var glass_mi := MeshInstance3D.new()
	glass_mi.name = "SailTowersCurtainWall"
	glass_mi.mesh = glass_mesh
	root.add_child(glass_mi)

	trim_st.generate_normals()
	trim_st.index()
	var trim_mesh := trim_st.commit()
	trim_mesh.surface_set_material(0, silver_trim_mat)
	var trim_mi := MeshInstance3D.new()
	trim_mi.name = "SailTowersAluminumSpines"
	trim_mi.mesh = trim_mesh
	root.add_child(trim_mi)

	var sign_mat := _create_sign_material()
	sign_st.generate_normals()
	sign_st.index()
	var sign_mesh := sign_st.commit()
	sign_mesh.surface_set_material(0, sign_mat)
	var sign_mi := MeshInstance3D.new()
	sign_mi.name = "SailTowersCrownSigns"
	sign_mi.mesh = sign_mesh
	root.add_child(sign_mi)

	var emall_glass_mat := _create_emall_glass_material()
	_build_emall_wave_podium(
		root, half_sep, travertine_mat, emall_glass_mat, white_steel_mat, dark_iron_mat
	)

	root.set_meta("tower_mat", tower_mat)
	root.set_meta("sign_mat", sign_mat)
	root.set_meta("emall_glass_mat", emall_glass_mat)
	root.set_meta("travertine_mat", travertine_mat)

	parent.add_child(root)
	return root


static func apply_night_mode(root: Node3D, is_night: bool) -> void:
	apply_time_of_day(
		root,
		XiamenTimeOfDay.evaluate_time(
			XiamenTimeOfDay.HOUR_NIGHT if is_night else XiamenTimeOfDay.HOUR_DAY
		)
	)


static func apply_time_of_day(root: Node3D, state: Dictionary) -> void:
	if root == null or not is_instance_valid(root) or state.is_empty():
		return
	var nf := clampf(float(state.get("night_factor", 0.0)), 0.0, 1.0)
	var tower_mat := root.get_meta("tower_mat", null) as ShaderMaterial
	if tower_mat != null:
		tower_mat.set_shader_parameter("night_factor", nf)
		tower_mat.set_shader_parameter("interior_emit_strength", float(state.get("twin_emit", 0.85)))
		tower_mat.set_shader_parameter("reflection_strength", float(state.get("twin_refl", 0.58)))
		tower_mat.set_shader_parameter("sun_dir_world", state.get("twin_sun_dir", Vector3(0.42, 0.62, 0.66)))
		tower_mat.set_shader_parameter(
			"sky_zenith_color", state.get("twin_sky_zenith", Color(0.11, 0.30, 0.52))
		)
		tower_mat.set_shader_parameter(
			"sky_horizon_color", state.get("twin_sky_horizon", Color(0.68, 0.78, 0.86))
		)
		tower_mat.set_shader_parameter(
			"sea_reflect_color", state.get("twin_sea_refl", Color(0.06, 0.17, 0.25))
		)
		tower_mat.set_shader_parameter(
			"sun_glint_color", state.get("twin_sun_glint", Color(1.0, 0.90, 0.72))
		)

	var sign_mat := root.get_meta("sign_mat", null) as StandardMaterial3D
	if sign_mat != null:
		sign_mat.albedo_color = state.get("twin_sign_color", Color(1.0, 1.0, 1.0, 1.0)) as Color

	var emall_glass_mat := root.get_meta("emall_glass_mat", null) as StandardMaterial3D
	if emall_glass_mat != null:
		emall_glass_mat.emission_energy_multiplier = float(state.get("twin_emall_emit", 0.22))

	var trav_mat := root.get_meta("travertine_mat", null) as StandardMaterial3D
	if trav_mat != null:
		var trav_e := float(state.get("twin_trav_emit", 0.0))
		trav_mat.emission_enabled = trav_e > 0.01
		if trav_e > 0.01:
			trav_mat.emission = Color(0.95, 0.78, 0.52, 1.0)
			trav_mat.emission_energy_multiplier = trav_e
		else:
			trav_mat.emission_energy_multiplier = 0.0


static func _create_tower_material() -> ShaderMaterial:
	var sh := load(TOWER_SHADER_PATH) as Shader
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var alb := load(TOWER_ALBEDO_TEX_PATH) as Texture2D
	var pbr := load(TOWER_PBR_TEX_PATH) as Texture2D
	if alb != null:
		mat.set_shader_parameter("albedo_tex", alb)
	if pbr != null:
		mat.set_shader_parameter("pbr_tex", pbr)
	return mat


static func _create_silver_trim_material() -> StandardMaterial3D:
	# Sleek anodized dark-titanium aluminum matching real Shimao structural spines & roof crane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.24, 0.34, 0.44, 1.0)
	mat.roughness = 0.28
	mat.metallic = 0.62
	mat.metallic_specular = 0.72
	return mat


static func _create_sign_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	var tex := load(TOWER_SIGNS_TEX_PATH) as Texture2D
	mat.albedo_texture = tex
	mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	return mat


static func _create_emall_glass_material() -> StandardMaterial3D:
	# Textured glossy sapphire-blue mall ribbon glass with warm retail interior highlights
	var mat := StandardMaterial3D.new()
	var tex := load(EMALL_GLASS_TEX_PATH) as Texture2D
	if tex != null:
		mat.albedo_texture = tex
		mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		mat.uv1_scale = Vector3(0.045, 0.28, 1.0)
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		mat.emission_enabled = true
		mat.emission_texture = tex
		mat.emission_energy_multiplier = 0.22
	else:
		mat.albedo_color = Color(0.10, 0.22, 0.33, 1.0)
	mat.roughness = 0.14
	mat.metallic = 0.28
	mat.metallic_specular = 0.85
	return mat


static func _create_travertine_material(fallback_mat: Material) -> Material:
	var stone_tex := load(EMALL_STONE_TEX_PATH) as Texture2D
	if stone_tex != null:
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = stone_tex
		mat.albedo_color = Color(0.98, 0.96, 0.92, 1.0)
		mat.roughness = 0.76
		mat.metallic = 0.04
		mat.uv1_scale = Vector3(0.065, 0.065, 1.0)
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		return mat
	if fallback_mat is ShaderMaterial:
		var dup := (fallback_mat as ShaderMaterial).duplicate() as ShaderMaterial
		dup.set_shader_parameter("tint_color", Color(0.94, 0.90, 0.83, 1.0))
		return dup
	return fallback_mat


static func _sample_tower_profile(t: float) -> Dictionary:
	# Razor-crisp nearly vertical mast spine rising straight to the sharp pointed sail apex
	var u_mast := 14.0 + 0.35 * sin(t * PI)

	# Authentic Shimao sail profile (matching real coastal & inland photos):
	# Broad, stately wind-filled sail belly through mid-upper height (t <= 0.48),
	# then a generous sculptural convex arc sweeping sharply across to meet the straight mast
	# at an unmistakable sharp pointed sail tip at t = 1.0.
	var chord: float
	if t <= 0.48:
		chord = 30.8 + 4.0 * sin((t / 0.48) * (PI * 0.5))
	else:
		var s := clampf((t - 0.48) / 0.52, 0.0, 1.0)
		chord = 34.8 * pow(maxf(0.0, 1.0 - pow(s, 2.32)), 0.74)
	var u_belly := u_mast - chord

	# Perpendicular half-width (Bougainvillea curved-triangle petal breadth)
	var half_v: float
	if t <= 0.52:
		half_v = 11.8 + 1.1 * sin((t / 0.52) * (PI * 0.5))
	else:
		var sv := clampf((t - 0.52) / 0.48, 0.0, 1.0)
		half_v = 12.9 * pow(maxf(0.0, 1.0 - pow(sv, 2.45)), 0.68)

	return {
		"u_mast": u_mast,
		"u_belly": u_belly,
		"chord": chord,
		"half_v": half_v,
	}


static func _ring_t(ri: int) -> float:
	# Concentrate extra vertical rings in the upper curved sail arch (t = 0.60..1.00)
	# so the sweeping sail silhouette & pointed tip stay silky smooth.
	var f := float(ri) / float(RING_COUNT)
	if f <= 0.45:
		return (f / 0.45) * 0.58
	var u := (f - 0.45) / 0.55
	return 0.58 + 0.42 * (1.0 - pow(1.0 - u, 1.35))


static func _append_sail_tower(
	glass_st: SurfaceTool, trim_st: SurfaceTool, sign_st: SurfaceTool, side: float, half_sep: float
) -> void:
	# Parallel same-direction twin sails matching real Xiamen Shimao Straits Towers:
	# Both Tower A (-Z, NW) and Tower B (+Z, SE) share the exact same orientation!
	# +u points from the curved seaward-SE sail belly toward the straight inland-NW mast spine:
	#   - From inland NE looking SW: curved sail on LEFT, straight mast on RIGHT
	#   - From Yanwu Bridge / Gulangyu looking NE: straight mast on LEFT, curved sail on RIGHT
	#   - From Baicheng Beach (SE) looking NW: curved sail on LEFT (seaward), straight mast on RIGHT
	var dir_u := Vector2(0.38, -0.925).normalized()
	var dir_v := Vector2(-dir_u.y, dir_u.x)
	var base_center := Vector2(0.0, side * half_sep)
	var height := (TOWER_A_HEIGHT if side < 0.0 else TOWER_B_HEIGHT) * 0.5 - 1.85

	var rings_pts: Array[Array] = []
	var rings_t: PackedFloat32Array = PackedFloat32Array()
	var rings_perim_u: Array[PackedFloat32Array] = []

	for ri in range(RING_COUNT + 1):
		var t := _ring_t(ri)
		var y := t * height
		var prof := _sample_tower_profile(t)
		var u_mast: float = prof["u_mast"]
		var u_belly: float = prof["u_belly"]
		var half_v: float = prof["half_v"]

		# Keep final ring tiny (0.18m) before closing to a true razor apex vertex so normals stay crisp
		var u_belly_r := minf(u_belly, u_mast - 0.22) if ri == RING_COUNT else u_belly
		var half_v_r := maxf(half_v, 0.14) if ri == RING_COUNT else half_v

		var pts_r: Array[Vector3] = []
		var arc_u := PackedFloat32Array()
		arc_u.resize(SEG_COUNT + 1)

		for si in range(SEG_COUNT):
			var ang := TAU * float(si) / float(SEG_COUNT)
			var c := cos(ang)
			var s := sin(ang)
			# Bougainvillea / curved-airfoil cross-section:
			#   ang = 0      -> crisp knife-blade mast edge (u = u_mast, v = 0)
			#   ang = +-110d -> subtly proud curved-triangle petal shoulders
			#   ang = pi     -> sweeping convex sail belly (u = u_belly, v = 0)
			var x_norm := 0.5 * (c + 1.0)
			var u_val := lerpf(u_belly_r, u_mast, x_norm)
			# Taper sharply toward the mast leading edge (x_norm -> 1) while staying broad on the sail
			var shoulder := 0.72 + 0.42 * pow(1.0 - x_norm, 0.75) - 0.16 * pow(x_norm, 2.2)
			# Add subtle 3-petal triangular character from Gensler's Bougainvillea plan
			var tri_mod := 1.0 + 0.065 * cos(3.0 * ang)
			var v_val := s * half_v_r * shoulder * tri_mod

			var xz := base_center + dir_u * u_val + dir_v * v_val
			pts_r.append(Vector3(xz.x, y, xz.y))

		# Accumulate true horizontal arc length (meters / 1.85m bay) for distortion-free mullion UVs
		var accum := 0.0
		arc_u[0] = 0.0
		for si in range(SEG_COUNT):
			var p_cur: Vector3 = pts_r[si]
			var p_nxt: Vector3 = pts_r[(si + 1) % SEG_COUNT]
			accum += p_cur.distance_to(p_nxt)
			arc_u[si + 1] = accum / 1.85

		rings_pts.append(pts_r)
		rings_t.append(t)
		rings_perim_u.append(arc_u)

	# Build smooth curved curtain-wall body quads
	for ri in range(RING_COUNT):
		var r0: Array = rings_pts[ri]
		var r1: Array = rings_pts[ri + 1]
		var t0 := rings_t[ri]
		var t1 := rings_t[ri + 1]
		var u_arr0: PackedFloat32Array = rings_perim_u[ri]
		var u_arr1: PackedFloat32Array = rings_perim_u[ri + 1]
		var ao0 := clampf(lerpf(0.78, 1.0, t0 / 0.14), 0.78, 1.0)
		var ao1 := clampf(lerpf(0.78, 1.0, t1 / 0.14), 0.78, 1.0)

		for si in range(SEG_COUNT):
			var sn := (si + 1) % SEG_COUNT
			var ang0 := TAU * float(si) / float(SEG_COUNT)
			var ang1 := TAU * float(sn) / float(SEG_COUNT)
			# Encode facade character into vertex color:
			#   R = vertical-fin prominence (strongest near mast edge ang ~ 0)
			#   G = horizontal-ribbon prominence (strongest across convex sail belly ang ~ PI)
			var c0 := _facade_zone_color(ang0, t0, ao0)
			var c1 := _facade_zone_color(ang1, t0, ao0)
			var c2 := _facade_zone_color(ang1, t1, ao1)
			var c3 := _facade_zone_color(ang0, t1, ao1)

			var p00: Vector3 = r0[si]
			var p10: Vector3 = r0[sn]
			var p11: Vector3 = r1[sn]
			var p01: Vector3 = r1[si]

			# Tile 32-bay facade texture seamlessly (2 full tiles = 64 crisp glass units around perimeter)
			var u_tile0 := float(si) / float(SEG_COUNT) * 2.0
			var u_tile1 := float(si + 1) / float(SEG_COUNT) * 2.0
			var arc_tile0 := u_arr0[si] / TEX_BAYS_PER_TILE
			var arc_tile1 := u_arr0[si + 1] / TEX_BAYS_PER_TILE
			var arc_tile2 := u_arr1[si + 1] / TEX_BAYS_PER_TILE
			var arc_tile3 := u_arr1[si] / TEX_BAYS_PER_TILE
			var w0 := clampf((t0 - 0.62) / 0.38, 0.0, 0.45)
			var w1 := clampf((t1 - 0.62) / 0.38, 0.0, 0.45)
			var u00 := lerpf(u_tile0, arc_tile0, w0)
			var u10 := lerpf(u_tile1, arc_tile1, w0)
			var u11 := lerpf(u_tile1, arc_tile2, w1)
			var u01 := lerpf(u_tile0, arc_tile3, w1)

			_push_quad_4col(
				glass_st,
				p00,
				p10,
				p11,
				p01,
				Vector2(u00, t0),
				Vector2(u10, t0),
				Vector2(u11, t1),
				Vector2(u01, t1),
				c0,
				c1,
				c2,
				c3
			)

	# Close sharp pointed sail apex with a clean silver-steel crown peak cap
	var top_ring: Array = rings_pts[RING_COUNT]
	var top_prof := _sample_tower_profile(1.0)
	var apex_xz := base_center + dir_u * float(top_prof["u_mast"])
	var apex_pt := Vector3(apex_xz.x, height + 1.85, apex_xz.y)
	for si in range(SEG_COUNT):
		var sn := (si + 1) % SEG_COUNT
		var p0: Vector3 = top_ring[si]
		var p1: Vector3 = top_ring[sn]
		trim_st.set_color(Color.WHITE)
		trim_st.set_uv(Vector2(0.0, 0.0))
		trim_st.add_vertex(p0)
		trim_st.set_uv(Vector2(1.0, 0.0))
		trim_st.add_vertex(p1)
		trim_st.set_uv(Vector2(0.5, 1.0))
		trim_st.add_vertex(apex_pt)

	# Solid 3D beveled silver-aluminum spine ribs (zero-seam architectural fins):
	# 1. Tall mast leading-edge spine (si = 0, facing +dir_u)
	_append_solid_spine_rib(
		trim_st, rings_pts, 0, Vector3(dir_u.x, 0.0, dir_u.y), 0.72, 0.52, apex_pt
	)
	# 2. Sweeping outer curved sail-arch ridge (si = SEG_COUNT / 2, facing -dir_u)
	_append_solid_spine_rib(
		trim_st, rings_pts, SEG_COUNT / 2, Vector3(-dir_u.x, 0.0, -dir_u.y), 0.68, 0.58, apex_pt
	)
	# 3. Signature diagonal sweeping facade seam ribs separating vertical/horizontal facade zones
	_append_diagonal_seam_rib(trim_st, rings_pts, base_center, 1.0)
	_append_diagonal_seam_rib(trim_st, rings_pts, base_center, -1.0)

	# 4. Subtle rooftop BMU maintenance crane/fin silhouette at the pointed apex
	var crane_base := apex_pt + Vector3(0.0, -0.45, 0.0)
	var crane_dir := Vector3(-dir_u.x, 0.0, -dir_u.y)
	_push_box_prism(trim_st, crane_base, crane_base + Vector3(0.0, 2.6, 0.0), 0.24, 0.24)
	_push_box_prism(
		trim_st,
		crane_base + Vector3(0.0, 2.35, 0.0) - crane_dir * 0.9,
		crane_base + Vector3(0.0, 2.75, 0.0) + crane_dir * 2.8,
		0.18,
		0.18
	)

	# 5. Flush curved architectural crown branding signs right below the lattice crown:
	#    Tower B (side = +1, SE, left in inland view) -> "C O N R A D" (top half of atlas)
	#    Tower A (side = -1, NW, right in inland view) -> "SHIMAO 世茂" (bottom half of atlas)
	var v_top := 0.02 if side > 0.0 else 0.52
	var v_bot := 0.48 if side > 0.0 else 0.98
	_append_curved_crown_sign(sign_st, rings_pts, rings_t, base_center, v_top, v_bot)


static func _append_curved_crown_sign(
	st: SurfaceTool,
	rings_pts: Array[Array],
	rings_t: PackedFloat32Array,
	base_center: Vector2,
	v_top: float,
	v_bot: float
) -> void:
	# Span t ~ 0.812..0.842 (~4.6m tall) to match the 768x224 sign strip 1:1 without squishing
	var ri_bot := 0
	var ri_top := rings_t.size() - 2
	for ri in range(rings_t.size()):
		if rings_t[ri] <= 0.812:
			ri_bot = ri
		if rings_t[ri] <= 0.842:
			ri_top = ri
	if ri_top <= ri_bot:
		return

	# Place crisp curved sign strips centered on BOTH broad faces (inland & seaward)
	# Increasing si moves right-to-left when viewed from outside -> flip_u = true reads left-to-right
	var face_ranges := [[4, 16, true], [24, 36, true]]
	for fr_var in face_ranges:
		var fr: Array = fr_var
		var si_start: int = fr[0]
		var si_end: int = fr[1]
		var flip_u: bool = fr[2]
		var span := float(si_end - si_start)
		var r_bot: Array = rings_pts[ri_bot]
		var r_top: Array = rings_pts[ri_top]
		for si in range(si_start, si_end):
			var sn := si + 1
			var p00: Vector3 = r_bot[si]
			var p10: Vector3 = r_bot[sn]
			var p11: Vector3 = r_top[sn]
			var p01: Vector3 = r_top[si]
			var n00 := Vector3(p00.x - base_center.x, 0.0, p00.z - base_center.y).normalized()
			var n10 := Vector3(p10.x - base_center.x, 0.0, p10.z - base_center.y).normalized()
			var n11 := Vector3(p11.x - base_center.x, 0.0, p11.z - base_center.y).normalized()
			var n01 := Vector3(p01.x - base_center.x, 0.0, p01.z - base_center.y).normalized()
			var lift := 0.65
			var f0 := float(si - si_start) / span
			var f1 := float(sn - si_start) / span
			var u0 := (1.0 - f0) if flip_u else f0
			var u1 := (1.0 - f1) if flip_u else f1
			_push_quad_4col(
				st,
				p00 + n00 * lift,
				p10 + n10 * lift,
				p11 + n11 * lift,
				p01 + n01 * lift,
				Vector2(u0, v_bot),
				Vector2(u1, v_bot),
				Vector2(u1, v_top),
				Vector2(u0, v_top),
				Color.WHITE,
				Color.WHITE,
				Color.WHITE,
				Color.WHITE
			)


static func _facade_zone_color(ang: float, t: float, ao: float) -> Color:
	# Diagonal transition curving gracefully up from lower sail toward upper mast (tower_03.jpg)
	var c := cos(ang)  # +1 at mast edge, -1 at convex sail belly
	var diag_shift := lerpf(-0.18, 0.28, t)
	var mast_w := smoothstep(-0.22 + diag_shift, 0.32 + diag_shift, c)
	var vert_zone := lerpf(0.32, 1.0, mast_w)
	var horiz_zone := lerpf(1.0, 0.42, mast_w)
	var crown_f := smoothstep(0.85, 0.90, t)
	return Color(vert_zone, horiz_zone, crown_f, ao)


static func _append_solid_spine_rib(
	st: SurfaceTool,
	rings_pts: Array[Array],
	edge_si: int,
	out_dir: Vector3,
	out_depth: float,
	half_thick: float,
	apex_pt: Vector3
) -> void:
	# Extrudes a closed 3-sided beveled aluminum channel protruding cleanly along the edge curve
	var side_dir := Vector3(-out_dir.z, 0.0, out_dir.x).normalized()
	var n_rings := rings_pts.size()
	for ri in range(n_rings - 1):
		var t0 := float(ri) / float(n_rings - 1)
		var t1 := float(ri + 1) / float(n_rings - 1)
		var scale0 := lerpf(1.0, 0.42, pow(t0, 2.0))
		var scale1 := lerpf(1.0, 0.42, pow(t1, 2.0))

		var p0: Vector3 = (rings_pts[ri] as Array)[edge_si]
		var p1: Vector3 = (rings_pts[ri + 1] as Array)[edge_si]

		# Embed inner back slightly (-0.35m) inside tower hull so zero gap ever shows
		var a_l := p0 - out_dir * 0.35 - side_dir * (half_thick * scale0)
		var a_r := p0 - out_dir * 0.35 + side_dir * (half_thick * scale0)
		var a_fl := p0 + out_dir * (out_depth * scale0) - side_dir * (half_thick * 0.62 * scale0)
		var a_fr := p0 + out_dir * (out_depth * scale0) + side_dir * (half_thick * 0.62 * scale0)

		var b_l := p1 - out_dir * 0.35 - side_dir * (half_thick * scale1)
		var b_r := p1 - out_dir * 0.35 + side_dir * (half_thick * scale1)
		var b_fl := p1 + out_dir * (out_depth * scale1) - side_dir * (half_thick * 0.62 * scale1)
		var b_fr := p1 + out_dir * (out_depth * scale1) + side_dir * (half_thick * 0.62 * scale1)

		_push_trim_quad(st, a_l, a_fl, b_fl, b_l)
		_push_trim_quad(st, a_fl, a_fr, b_fr, b_fl)
		_push_trim_quad(st, a_fr, a_r, b_r, b_fr)

	# Taper final rib segment cleanly into the pointed apex
	var p_top: Vector3 = (rings_pts[n_rings - 1] as Array)[edge_si]
	var tl := p_top + out_dir * (out_depth * 0.42) - side_dir * (half_thick * 0.25)
	var tr := p_top + out_dir * (out_depth * 0.42) + side_dir * (half_thick * 0.25)
	st.set_color(Color.WHITE)
	st.set_uv(Vector2(0, 0))
	st.add_vertex(tl)
	st.set_uv(Vector2(1, 0))
	st.add_vertex(tr)
	st.set_uv(Vector2(0.5, 1))
	st.add_vertex(apex_pt)


static func _append_diagonal_seam_rib(
	st: SurfaceTool, rings_pts: Array[Array], base_center: Vector2, sign_v: float
) -> void:
	# Traces the signature diagonal architectural fin seen in tower_03.jpg from base toward upper mast
	var n_rings := rings_pts.size()
	var pts_curve: Array[Vector3] = []
	var dirs_curve: Array[Vector3] = []
	for ri in range(n_rings):
		var t := _ring_t(ri)
		# Sweep smoothly from ang ~ 98 deg at base toward ang ~ 34 deg near crown
		var target_ang := deg_to_rad(lerpf(98.0, 34.0, pow(t, 0.85))) * sign_v
		if target_ang < 0.0:
			target_ang += TAU
		var f_idx := (target_ang / TAU) * float(SEG_COUNT)
		var i0 := int(floorf(f_idx)) % SEG_COUNT
		var i1 := (i0 + 1) % SEG_COUNT
		var frac := f_idx - floorf(f_idx)
		var r: Array = rings_pts[ri]
		var p: Vector3 = (r[i0] as Vector3).lerp(r[i1] as Vector3, frac)
		var n_out := Vector3(p.x - base_center.x, 0.0, p.z - base_center.y).normalized()
		pts_curve.append(p)
		dirs_curve.append(n_out)

	for ri in range(n_rings - 2):
		var p0 := pts_curve[ri]
		var p1 := pts_curve[ri + 1]
		var n0 := dirs_curve[ri]
		var n1 := dirs_curve[ri + 1]
		var s0 := Vector3(-n0.z, 0.0, n0.x)
		var s1 := Vector3(-n1.z, 0.0, n1.x)
		var d := 0.36
		var ht := 0.24
		var p0_l := p0 - s0 * ht
		var p0_fl := p0 + n0 * d - s0 * (ht * 0.5)
		var p0_fr := p0 + n0 * d + s0 * (ht * 0.5)
		var p0_r := p0 + s0 * ht
		var p1_l := p1 - s1 * ht
		var p1_fl := p1 + n1 * d - s1 * (ht * 0.5)
		var p1_fr := p1 + n1 * d + s1 * (ht * 0.5)
		var p1_r := p1 + s1 * ht
		_push_trim_quad(st, p0_l, p0_fl, p1_fl, p1_l)
		_push_trim_quad(st, p0_fl, p0_fr, p1_fr, p1_fl)
		_push_trim_quad(st, p0_fr, p0_r, p1_r, p1_fr)


static func _build_emall_wave_podium(
	root: Node3D,
	half_sep: float,
	podium_stone_mat: Material,
	podium_glass_mat: Material,
	white_steel_mat: Material,
	dark_iron_mat: Material
) -> void:
	# Authentic Shimao Emall podium (ref_00.jpg & tower_03.jpg):
	#   1. Recessed dark glazed retail ground floor (y = -3.0 .. 5.2)
	#   2. Sculpted rounded-corner cream travertine limestone main volume (y = 5.2 .. 15.8)
	#   3. Continuous panoramic ribbon-glass window band wrapped around rounded curves
	#   4. Stepped upper terrace & curved silver-white overhanging wave roof canopy
	var pod_half_z := half_sep + 18.5
	var pod_half_x := 18.5
	var corner_r := 7.5

	# Ground retail glazed arcade (slightly recessed under overhanging limestone upper mass)
	var ground_mesh := _make_rounded_prism_mesh(
		pod_half_x - 1.4, pod_half_z - 1.4, corner_r - 0.8, -3.0, 5.4, 8
	)
	ground_mesh.surface_set_material(0, podium_glass_mat)
	var ground_mi := MeshInstance3D.new()
	ground_mi.name = "EmallGroundArcade"
	ground_mi.mesh = ground_mesh
	root.add_child(ground_mi)

	# Lower cream limestone belt (above retail arcade, below ribbon glass)
	var stone_low_mesh := _make_rounded_prism_mesh(pod_half_x, pod_half_z, corner_r, 5.2, 7.6, 8)
	stone_low_mesh.surface_set_material(0, podium_stone_mat)
	var stone_low_mi := MeshInstance3D.new()
	stone_low_mi.name = "EmallStoneLower"
	stone_low_mi.mesh = stone_low_mesh
	root.add_child(stone_low_mi)

	# Continuous curved panoramic ribbon window band (matches ref_00.jpg!)
	var ribbon_mesh := _make_rounded_prism_mesh(
		pod_half_x - 0.25, pod_half_z - 0.25, corner_r - 0.15, 7.5, 10.7, 8
	)
	ribbon_mesh.surface_set_material(0, podium_glass_mat)
	var ribbon_mi := MeshInstance3D.new()
	ribbon_mi.name = "EmallRibbonGlass"
	ribbon_mi.mesh = ribbon_mesh
	root.add_child(ribbon_mi)

	# Upper cream travertine limestone facade (tall clean rounded mass above ribbon glass)
	var stone_hi_mesh := _make_rounded_prism_mesh(pod_half_x, pod_half_z, corner_r, 10.6, 15.4, 8)
	stone_hi_mesh.surface_set_material(0, podium_stone_mat)
	var stone_hi_mi := MeshInstance3D.new()
	stone_hi_mi.name = "EmallStoneUpper"
	stone_hi_mi.mesh = stone_hi_mesh
	root.add_child(stone_hi_mi)

	# Recessed shadow groove + overhanging white-silver wave roof canopy
	var groove_mesh := _make_rounded_prism_mesh(
		pod_half_x - 0.9, pod_half_z - 0.9, corner_r - 0.5, 15.3, 16.3, 8
	)
	groove_mesh.surface_set_material(0, dark_iron_mat)
	var groove_mi := MeshInstance3D.new()
	groove_mi.name = "EmallParapetGroove"
	groove_mi.mesh = groove_mesh
	root.add_child(groove_mi)

	var canopy_mesh := _make_rounded_prism_mesh(
		pod_half_x + 1.0, pod_half_z + 1.0, corner_r + 0.6, 16.2, 17.5, 8
	)
	canopy_mesh.surface_set_material(0, white_steel_mat)
	var canopy_mi := MeshInstance3D.new()
	canopy_mi.name = "EmallWaveCanopy"
	canopy_mi.mesh = canopy_mesh
	root.add_child(canopy_mi)

	# Stepped central Emall sky-atrium pavilion between the twin towers
	var atrium_mesh := _make_rounded_prism_mesh(
		pod_half_x - 4.5, half_sep - 14.5, 5.0, 17.4, 21.2, 6
	)
	atrium_mesh.surface_set_material(0, podium_stone_mat)
	var atrium_mi := MeshInstance3D.new()
	atrium_mi.name = "EmallCentralAtrium"
	atrium_mi.mesh = atrium_mesh
	root.add_child(atrium_mi)

	var atrium_cap := _make_rounded_prism_mesh(
		pod_half_x - 3.8, half_sep - 13.8, 5.4, 21.1, 22.0, 6
	)
	atrium_cap.surface_set_material(0, white_steel_mat)
	var atrium_cap_mi := MeshInstance3D.new()
	atrium_cap_mi.name = "EmallAtriumCap"
	atrium_cap_mi.mesh = atrium_cap
	root.add_child(atrium_cap_mi)


static func _make_rounded_prism_mesh(
	hx: float, hz: float, radius: float, y0: float, y1: float, corner_steps: int
) -> ArrayMesh:
	var r := clampf(radius, 0.5, minf(hx, hz) - 0.5)
	var ix := hx - r
	var iz := hz - r
	var poly := PackedVector2Array()
	var corners := [
		Vector2(ix, iz),
		Vector2(-ix, iz),
		Vector2(-ix, -iz),
		Vector2(ix, -iz),
	]
	var start_angs := [0.0, PI * 0.5, PI, PI * 1.5]
	for ci in range(4):
		var cc: Vector2 = corners[ci]
		var a0: float = start_angs[ci]
		for k in range(corner_steps + 1):
			var a := a0 + (PI * 0.5) * (float(k) / float(corner_steps))
			poly.append(Vector2(cc.x + cos(a) * r, cc.y + sin(a) * r))

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := poly.size()
	var perim := 0.0
	var h := y1 - y0
	st.set_smooth_group(1)
	for i in range(n):
		var p0 := poly[i]
		var p1 := poly[(i + 1) % n]
		var seg_l := p0.distance_to(p1)
		var u0 := perim
		var u1 := perim + seg_l
		perim = u1
		var v00 := Vector3(p0.x, y0, p0.y)
		var v10 := Vector3(p1.x, y0, p1.y)
		var v11 := Vector3(p1.x, y1, p1.y)
		var v01 := Vector3(p0.x, y1, p0.y)
		# Outward-facing CW winding matching tower rings (increasing ang around +Y)
		_push_quad_4col(
			st,
			v00,
			v10,
			v11,
			v01,
			Vector2(u0, 0.0),
			Vector2(u1, 0.0),
			Vector2(u1, h),
			Vector2(u0, h),
			Color(0.95, 0.94, 0.92, 0.88),
			Color(0.95, 0.94, 0.92, 0.88),
			Color(0.98, 0.97, 0.95, 1.0),
			Color(0.98, 0.97, 0.95, 1.0)
		)

	# Flat roof cap in separate smooth group so roof normals stay strictly +Y
	st.set_smooth_group(2)
	var roof_c := Vector3(0.0, y1, 0.0)
	for i in range(n):
		var p0 := poly[i]
		var p1 := poly[(i + 1) % n]
		st.set_color(Color(0.96, 0.96, 0.96, 1.0))
		st.set_uv(Vector2(0.0, 0.0))
		st.add_vertex(roof_c)
		st.set_uv(Vector2(p0.x * 0.1, p0.y * 0.1))
		st.add_vertex(Vector3(p0.x, y1, p0.y))
		st.set_uv(Vector2(p1.x * 0.1, p1.y * 0.1))
		st.add_vertex(Vector3(p1.x, y1, p1.y))

	st.generate_normals()
	return st.commit()


static func _push_quad_4col(
	st: SurfaceTool,
	p00: Vector3,
	p10: Vector3,
	p11: Vector3,
	p01: Vector3,
	uv00: Vector2,
	uv10: Vector2,
	uv11: Vector2,
	uv01: Vector2,
	c00: Color,
	c10: Color,
	c11: Color,
	c01: Color
) -> void:
	st.set_color(c00)
	st.set_uv(uv00)
	st.add_vertex(p00)
	st.set_color(c10)
	st.set_uv(uv10)
	st.add_vertex(p10)
	st.set_color(c11)
	st.set_uv(uv11)
	st.add_vertex(p11)

	st.set_color(c00)
	st.set_uv(uv00)
	st.add_vertex(p00)
	st.set_color(c11)
	st.set_uv(uv11)
	st.add_vertex(p11)
	st.set_color(c01)
	st.set_uv(uv01)
	st.add_vertex(p01)


static func _push_trim_quad(
	st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3
) -> void:
	_push_quad_4col(
		st,
		a,
		b,
		c,
		d,
		Vector2(0.0, 0.0),
		Vector2(1.0, 0.0),
		Vector2(1.0, 1.0),
		Vector2(0.0, 1.0),
		Color.WHITE,
		Color.WHITE,
		Color.WHITE,
		Color.WHITE
	)


static func _push_box_prism(
	st: SurfaceTool, p0: Vector3, p1: Vector3, rx: float, rz: float
) -> void:
	var dir := (p1 - p0).normalized()
	var ref := Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT
	var side_a := dir.cross(ref).normalized() * rx
	var side_b := dir.cross(side_a).normalized() * rz
	var a0 := p0 - side_a - side_b
	var a1 := p0 + side_a - side_b
	var a2 := p0 + side_a + side_b
	var a3 := p0 - side_a + side_b
	var b0 := p1 - side_a - side_b
	var b1 := p1 + side_a - side_b
	var b2 := p1 + side_a + side_b
	var b3 := p1 - side_a + side_b
	_push_trim_quad(st, a0, a1, b1, b0)
	_push_trim_quad(st, a1, a2, b2, b1)
	_push_trim_quad(st, a2, a3, b3, b2)
	_push_trim_quad(st, a3, a0, b0, b3)
	_push_trim_quad(st, b0, b1, b2, b3)
