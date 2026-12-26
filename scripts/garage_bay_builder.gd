class_name GarageBayBuilder
extends RefCounted

const LAYER_GARAGE: int = 1


static func build_into(parent: Node3D) -> Node3D:
	var root := Node3D.new()
	root.name = "GarageBayArchitecture"
	parent.add_child(root)

	var mats := _create_materials()
	_build_flat_service_bay_floor(root, mats)
	_build_car_contact_shadow(root)
	_build_overhead_light_gantry(root, mats)
	_build_shutter_door(
		root, mats, "MainShutterDoor", Vector3(12.46, 0.0, 6.95), -90.0, 4.3, 3.7, true
	)
	_build_shutter_door(
		root, mats, "RearShutterDoor", Vector3(0.0, 0.0, -13.18), 0.0, 5.4, 3.8, false
	)
	_build_mechanic_workbench(root, mats, Vector3(10.05, 0.0, 9.38), 180.0)
	_build_tire_rack(root, mats, Vector3(11.65, 0.0, 3.72), -90.0, 4)
	_build_shop_barrels_and_tank(root, mats, Vector3(8.05, 0.0, 9.20))
	_build_opposite_wall_bay(root, mats)
	return root


static func _create_materials() -> Dictionary:
	var m: Dictionary = {}

	var dark_steel := StandardMaterial3D.new()
	dark_steel.albedo_color = Color(0.11, 0.125, 0.145, 1.0)
	dark_steel.metallic = 0.72
	dark_steel.roughness = 0.36
	m["dark_steel"] = dark_steel

	var shutter_slat := StandardMaterial3D.new()
	shutter_slat.albedo_color = Color(0.17, 0.19, 0.22, 1.0)
	shutter_slat.metallic = 0.64
	shutter_slat.roughness = 0.32
	m["shutter_slat"] = shutter_slat

	var brushed_steel := StandardMaterial3D.new()
	brushed_steel.albedo_color = Color(0.56, 0.60, 0.65, 1.0)
	brushed_steel.metallic = 0.88
	brushed_steel.roughness = 0.26
	m["brushed_steel"] = brushed_steel

	var grate_steel := StandardMaterial3D.new()
	grate_steel.albedo_color = Color(0.28, 0.31, 0.36, 1.0)
	grate_steel.metallic = 0.76
	grate_steel.roughness = 0.36
	m["grate_steel"] = grate_steel

	var drain_trough := StandardMaterial3D.new()
	drain_trough.albedo_color = Color(0.025, 0.03, 0.038, 1.0)
	drain_trough.metallic = 0.2
	drain_trough.roughness = 0.82
	m["drain_trough"] = drain_trough

	var tool_red := StandardMaterial3D.new()
	tool_red.albedo_color = Color(0.62, 0.10, 0.09, 1.0)
	tool_red.metallic = 0.38
	tool_red.roughness = 0.30
	m["tool_red"] = tool_red

	var cabinet_charcoal := StandardMaterial3D.new()
	cabinet_charcoal.albedo_color = Color(0.09, 0.10, 0.12, 1.0)
	cabinet_charcoal.metallic = 0.45
	cabinet_charcoal.roughness = 0.44
	m["cabinet_charcoal"] = cabinet_charcoal

	var rubber := StandardMaterial3D.new()
	rubber.albedo_color = Color(0.055, 0.058, 0.065, 1.0)
	rubber.metallic = 0.04
	rubber.roughness = 0.84
	m["rubber"] = rubber

	var rim_alloy := StandardMaterial3D.new()
	rim_alloy.albedo_color = Color(0.32, 0.35, 0.40, 1.0)
	rim_alloy.metallic = 0.85
	rim_alloy.roughness = 0.24
	m["rim_alloy"] = rim_alloy

	var safety_amber := StandardMaterial3D.new()
	safety_amber.albedo_color = Color(0.92, 0.60, 0.12, 1.0)
	safety_amber.metallic = 0.12
	safety_amber.roughness = 0.42
	m["safety_amber"] = safety_amber

	var bay_paint_white := StandardMaterial3D.new()
	bay_paint_white.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bay_paint_white.albedo_color = Color(0.72, 0.76, 0.82, 0.42)
	bay_paint_white.roughness = 0.58
	bay_paint_white.metallic = 0.04
	m["bay_paint_white"] = bay_paint_white

	var bay_paint_amber := StandardMaterial3D.new()
	bay_paint_amber.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bay_paint_amber.albedo_color = Color(0.94, 0.64, 0.20, 0.62)
	bay_paint_amber.emission_enabled = true
	bay_paint_amber.emission = Color(0.88, 0.52, 0.12, 1.0)
	bay_paint_amber.emission_energy_multiplier = 0.12
	bay_paint_amber.roughness = 0.50
	m["bay_paint_amber"] = bay_paint_amber

	var led_cool := StandardMaterial3D.new()
	led_cool.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led_cool.albedo_color = Color(0.95, 0.98, 1.0, 1.0)
	m["led_cool"] = led_cool

	var led_warm := StandardMaterial3D.new()
	led_warm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led_warm.albedo_color = Color(1.0, 0.90, 0.74, 1.0)
	m["led_warm"] = led_warm

	var led_status := StandardMaterial3D.new()
	led_status.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led_status.albedo_color = Color(0.28, 0.94, 0.82, 1.0)
	m["led_status"] = led_status

	var monitor_screen := StandardMaterial3D.new()
	var tele_tex := _create_telemetry_screen_tex()
	monitor_screen.albedo_texture = tele_tex
	monitor_screen.albedo_color = Color(0.85, 0.92, 0.96, 1.0)
	monitor_screen.emission_enabled = true
	monitor_screen.emission_texture = tele_tex
	monitor_screen.emission = Color(0.72, 0.92, 1.0, 1.0)
	monitor_screen.emission_energy_multiplier = 0.92
	monitor_screen.roughness = 0.16
	m["monitor_screen"] = monitor_screen

	var barrel_blue := StandardMaterial3D.new()
	barrel_blue.albedo_color = Color(0.12, 0.22, 0.34, 1.0)
	barrel_blue.metallic = 0.58
	barrel_blue.roughness = 0.34
	m["barrel_blue"] = barrel_blue

	return m


static func _add_box(
	parent: Node3D,
	size: Vector3,
	pos: Vector3,
	mat: Material,
	rot_deg: Vector3 = Vector3.ZERO,
	cast_shadow: bool = false
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.material_override = mat
	mi.layers = LAYER_GARAGE
	mi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shadow
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	parent.add_child(mi)
	return mi


static func _add_cyl(
	parent: Node3D,
	radius: float,
	height: float,
	pos: Vector3,
	mat: Material,
	rot_deg: Vector3 = Vector3.ZERO,
	segs: int = 16
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = segs
	mi.mesh = cm
	mi.position = pos
	mi.rotation_degrees = rot_deg
	mi.material_override = mat
	mi.layers = LAYER_GARAGE
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func _add_floor_strip(
	parent: Node3D, pos: Vector3, size_xz: Vector2, mat: Material
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = size_xz
	mi.mesh = qm
	mi.position = pos
	mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	mi.material_override = mat
	mi.layers = LAYER_GARAGE
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


static func _build_flat_service_bay_floor(root: Node3D, mats: Dictionary) -> void:
	var bay := Node3D.new()
	bay.name = "FlatServiceBayMarkings"
	root.add_child(bay)

	var y := 0.004
	var half_w := 1.88
	var half_l := 3.05
	var w_mat: Material = mats["bay_paint_white"]
	var a_mat: Material = mats["bay_paint_amber"]

	# Crisp architectural L-corner parking bay markings flush on the flat concrete floor
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_floor_strip(
				bay, Vector3(sx * half_w, y, sz * (half_l - 0.38)), Vector2(0.065, 0.78), w_mat
			)
			_add_floor_strip(
				bay, Vector3(sx * (half_w - 0.36), y, sz * half_l), Vector2(0.76, 0.065), w_mat
			)

	# Dashed longitudinal side guide rails
	for sx in [-1.0, 1.0]:
		for z_dash in [-1.55, 0.0, 1.55]:
			_add_floor_strip(bay, Vector3(sx * half_w, y, z_dash), Vector2(0.055, 0.85), w_mat)

	# Subtle front tire stop bar (amber accent matching garage lane stripes)
	_add_floor_strip(bay, Vector3(0.0, y, -2.55), Vector2(2.30, 0.075), a_mat)
	for sx in [-1.0, 1.0]:
		_add_floor_strip(bay, Vector3(sx * 1.15, y, -2.42), Vector2(0.075, 0.32), a_mat)

	# Dual flush stainless-steel floor drainage trenches along both sides of the bay
	var trough_mat: Material = mats["drain_trough"]
	var steel_mat: Material = mats["grate_steel"]
	for sx: float in [-1.0, 1.0]:
		var dx: float = sx * 2.52
		_add_floor_strip(bay, Vector3(dx, 0.003, 0.0), Vector2(0.24, 6.40), trough_mat)
		_add_floor_strip(bay, Vector3(dx - 0.125, 0.005, 0.0), Vector2(0.022, 6.42), steel_mat)
		_add_floor_strip(bay, Vector3(dx + 0.125, 0.005, 0.0), Vector2(0.022, 6.42), steel_mat)
		for i in range(-18, 19):
			_add_floor_strip(
				bay, Vector3(dx, 0.005, float(i) * 0.17), Vector2(0.22, 0.032), steel_mat
			)


static func _build_car_contact_shadow(root: Node3D) -> void:
	# Soft rounded-rect under-car ambient occlusion shadow so car tires feel 100% planted on floor
	var sz := 128
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)
	for iy in range(sz):
		var ny := (float(iy) / float(sz - 1)) * 2.0 - 1.0
		for ix in range(sz):
			var nx := (float(ix) / float(sz - 1)) * 2.0 - 1.0
			# Superellipse footprint matching sedan/coupe undercarriage
			var d := pow(absf(nx), 2.6) + pow(absf(ny), 3.2)
			var core := clampf(1.0 - smoothstep(0.28, 0.96, d), 0.0, 1.0)
			var alpha := core * core * 0.76
			img.set_pixel(ix, iy, Color(0.0, 0.0, 0.0, alpha))

	var tex := ImageTexture.create_from_image(img)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.albedo_texture = tex
	mat.albedo_color = Color(0.0, 0.0, 0.0, 1.0)

	var mi := MeshInstance3D.new()
	mi.name = "CarFloorContactShadow"
	var qm := QuadMesh.new()
	qm.size = Vector2(2.65, 5.45)
	mi.mesh = qm
	mi.position = Vector3(0.0, 0.006, 0.0)
	mi.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	mi.material_override = mat
	mi.layers = LAYER_GARAGE
	mi.visible = false
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


static func _build_overhead_light_gantry(root: Node3D, mats: Dictionary) -> void:
	var rig := Node3D.new()
	rig.name = "OverheadGarageLightRig"
	rig.position = Vector3(0.0, 4.25, 0.0)
	root.add_child(rig)

	var frame_mat: Material = mats["dark_steel"]
	var led_mat: Material = mats["led_cool"]
	var gw := 4.30
	var gl := 6.40

	# Perimeter anodized aluminum frame
	_add_box(rig, Vector3(gw, 0.11, 0.14), Vector3(0.0, 0.0, -gl * 0.5), frame_mat)
	_add_box(rig, Vector3(gw, 0.11, 0.14), Vector3(0.0, 0.0, gl * 0.5), frame_mat)
	_add_box(rig, Vector3(0.14, 0.11, gl), Vector3(-gw * 0.5, 0.0, 0.0), frame_mat)
	_add_box(rig, Vector3(0.14, 0.11, gl), Vector3(gw * 0.5, 0.0, 0.0), frame_mat)

	# Perimeter & cross frosted LED diffuser light bars (gives crisp studio reflections on car!)
	_add_box(rig, Vector3(gw - 0.18, 0.025, 0.075), Vector3(0.0, -0.055, -gl * 0.5), led_mat)
	_add_box(rig, Vector3(gw - 0.18, 0.025, 0.075), Vector3(0.0, -0.055, gl * 0.5), led_mat)
	_add_box(rig, Vector3(0.075, 0.025, gl - 0.18), Vector3(-gw * 0.5, -0.055, 0.0), led_mat)
	_add_box(rig, Vector3(0.075, 0.025, gl - 0.18), Vector3(gw * 0.5, -0.055, 0.0), led_mat)
	for z_bar in [-1.55, 0.0, 1.55]:
		_add_box(rig, Vector3(gw - 0.24, 0.09, 0.10), Vector3(0.0, 0.0, z_bar), frame_mat)
		_add_box(rig, Vector3(gw - 0.28, 0.024, 0.068), Vector3(0.0, -0.05, z_bar), led_mat)

	# 4 slim steel suspension cables rising into the concrete hangar ceiling
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_cyl(
				rig,
				0.018,
				7.6,
				Vector3(sx * (gw * 0.5 - 0.15), 3.85, sz * (gl * 0.5 - 0.15)),
				frame_mat,
				Vector3.ZERO,
				8
			)


static func _build_shutter_door(
	root: Node3D,
	mats: Dictionary,
	node_name: String,
	pos: Vector3,
	rot_y_deg: float,
	door_w: float,
	door_h: float,
	with_bollards: bool
) -> void:
	var door := Node3D.new()
	door.name = node_name
	door.position = pos
	door.rotation_degrees = Vector3(0.0, rot_y_deg, 0.0)
	root.add_child(door)

	var frame_mat: Material = mats["dark_steel"]
	var slat_mat: Material = mats["shutter_slat"]
	var led_mat: Material = mats["led_cool"]
	var status_mat: Material = mats["led_status"]
	var amber_mat: Material = mats["safety_amber"]

	# Dark recessed backing plate + corrugated horizontal steel slats (local +Z faces inward)
	_add_box(door, Vector3(door_w, door_h, 0.08), Vector3(0.0, door_h * 0.5, -0.04), frame_mat)
	var slat_count := 15
	var slat_step := (door_h - 0.14) / float(slat_count)
	for i in range(slat_count):
		var sy := 0.10 + (float(i) + 0.5) * slat_step
		_add_box(
			door, Vector3(door_w - 0.24, slat_step * 0.72, 0.055), Vector3(0.0, sy, 0.022), slat_mat
		)

	# Heavy steel side tracks & top shutter roll housing box
	_add_box(
		door,
		Vector3(0.18, door_h + 0.45, 0.24),
		Vector3(-door_w * 0.5 - 0.06, (door_h + 0.45) * 0.5, 0.06),
		frame_mat
	)
	_add_box(
		door,
		Vector3(0.18, door_h + 0.45, 0.24),
		Vector3(door_w * 0.5 + 0.06, (door_h + 0.45) * 0.5, 0.06),
		frame_mat
	)
	_add_box(door, Vector3(door_w + 0.34, 0.46, 0.38), Vector3(0.0, door_h + 0.22, 0.12), frame_mat)

	# Sleek overhead industrial LED wall-pack bar above the shutter door
	_add_box(door, Vector3(door_w * 0.78, 0.06, 0.12), Vector3(0.0, door_h + 0.02, 0.34), frame_mat)
	_add_box(door, Vector3(door_w * 0.72, 0.03, 0.05), Vector3(0.0, door_h - 0.015, 0.35), led_mat)

	# Compact electronic bay-status control box on the left door jamb
	_add_box(door, Vector3(0.20, 0.32, 0.08), Vector3(-door_w * 0.5 - 0.26, 1.55, 0.06), frame_mat)
	_add_box(
		door, Vector3(0.12, 0.045, 0.02), Vector3(-door_w * 0.5 - 0.26, 1.63, 0.11), status_mat
	)

	# Safety steel bollards guarding both door jambs
	if with_bollards:
		for sx: float in [-1.0, 1.0]:
			var bx: float = sx * (door_w * 0.5 + 0.24)
			_add_cyl(door, 0.085, 0.92, Vector3(bx, 0.46, 0.42), frame_mat, Vector3.ZERO, 12)
			_add_cyl(door, 0.089, 0.14, Vector3(bx, 0.76, 0.42), amber_mat, Vector3.ZERO, 12)


static func _build_mechanic_workbench(
	root: Node3D, mats: Dictionary, pos: Vector3, rot_y_deg: float
) -> void:
	var bench := Node3D.new()
	bench.name = "MechanicWorkbench"
	bench.position = pos
	bench.rotation_degrees = Vector3(0.0, rot_y_deg, 0.0)
	root.add_child(bench)

	var cab_mat: Material = mats["cabinet_charcoal"]
	var red_mat: Material = mats["tool_red"]
	var steel_mat: Material = mats["brushed_steel"]
	var frame_mat: Material = mats["dark_steel"]
	var led_warm: Material = mats["led_warm"]
	var screen_mat: Material = mats["monitor_screen"]

	# Main 3.2m modular motorsport workbench (local +Z faces toward car)
	var bw := 3.25
	var bh := 0.94
	var bd := 0.76
	_add_box(bench, Vector3(bw, 0.06, bd + 0.04), Vector3(0.0, bh, 0.0), steel_mat)

	# Left & center crimson-red rolling mechanic tool drawers
	for cx in [-1.02, 0.0]:
		_add_box(
			bench,
			Vector3(0.96, bh - 0.10, bd - 0.06),
			Vector3(cx, (bh - 0.10) * 0.5 + 0.06, -0.02),
			red_mat
		)
		for dy in [0.22, 0.40, 0.58, 0.75]:
			_add_box(bench, Vector3(0.84, 0.022, 0.03), Vector3(cx, dy, bd * 0.5 - 0.03), steel_mat)
			_add_box(
				bench, Vector3(0.90, 0.13, 0.015), Vector3(cx, dy - 0.02, bd * 0.5 - 0.045), red_mat
			)

	# Right charcoal heavy storage cabinet with double doors
	_add_box(
		bench,
		Vector3(0.98, bh - 0.10, bd - 0.06),
		Vector3(1.04, (bh - 0.10) * 0.5 + 0.06, -0.02),
		cab_mat
	)
	_add_box(bench, Vector3(0.022, 0.34, 0.03), Vector3(0.96, 0.52, bd * 0.5 - 0.03), steel_mat)
	_add_box(bench, Vector3(0.022, 0.34, 0.03), Vector3(1.12, 0.52, bd * 0.5 - 0.03), steel_mat)

	# Tall dark-steel backsplash pegboard & upper wall-mounted locker cabinets
	_add_box(bench, Vector3(bw, 1.32, 0.06), Vector3(0.0, bh + 0.66, -bd * 0.5 + 0.03), frame_mat)
	_add_box(bench, Vector3(bw, 0.58, 0.42), Vector3(0.0, bh + 1.48, -bd * 0.5 + 0.21), cab_mat)
	# Crisp crimson accent stripe & warm under-cabinet LED task light bar
	_add_box(
		bench, Vector3(bw - 0.08, 0.04, 0.02), Vector3(0.0, bh + 1.24, -bd * 0.5 + 0.42), red_mat
	)
	_add_box(
		bench, Vector3(bw - 0.30, 0.028, 0.05), Vector3(0.0, bh + 1.18, -bd * 0.5 + 0.28), led_warm
	)

	# Organized metallic mechanic wrenches & sockets mounted on the left/center pegboard
	for wi in range(7):
		var wx := -1.32 + float(wi) * 0.16
		var wh := 0.34 - float(wi % 4) * 0.045
		_add_box(
			bench, Vector3(0.026, wh, 0.018), Vector3(wx, bh + 0.68, -bd * 0.5 + 0.07), steel_mat
		)
	_add_box(
		bench, Vector3(1.18, 0.024, 0.04), Vector3(-0.84, bh + 0.90, -bd * 0.5 + 0.08), red_mat
	)

	# Telemetry / ECU diagnostic monitor station on right worktop
	_add_box(bench, Vector3(0.08, 0.24, 0.06), Vector3(0.86, bh + 0.15, -0.08), frame_mat)
	_add_box(bench, Vector3(0.78, 0.46, 0.04), Vector3(0.86, bh + 0.45, -0.05), frame_mat)
	_add_box(bench, Vector3(0.72, 0.40, 0.015), Vector3(0.86, bh + 0.45, -0.025), screen_mat)


static func _create_telemetry_screen_tex() -> ImageTexture:
	# Crisp dark-mode ECU dyno & telemetry chart texture (zero external image files)
	var w := 128
	var h := 72
	var img := Image.create(w, h, false, Image.FORMAT_RGB8)
	var bg := Color(0.04, 0.075, 0.11, 1.0)
	var grid := Color(0.09, 0.16, 0.22, 1.0)
	var cyan := Color(0.24, 0.86, 0.84, 1.0)
	var amber := Color(0.95, 0.62, 0.18, 1.0)
	var header := Color(0.12, 0.26, 0.34, 1.0)

	for y in range(h):
		for x in range(w):
			var c := bg
			if y < 10:
				c = header
			elif x % 16 == 0 or y % 12 == 0:
				c = grid
			img.set_pixel(x, y, c)

	# Dyno torque/power curves across left 76 px
	for x in range(8, 78):
		var t := float(x - 8) / 70.0
		var y_pwr := int(round(56.0 - sin(t * 2.35) * 34.0 - t * 6.0))
		var y_trq := int(round(54.0 - sin(t * 2.85 + 0.35) * 26.0))
		for dy in [-1, 0]:
			if y_pwr + dy >= 12 and y_pwr + dy < h - 4:
				img.set_pixel(x, y_pwr + dy, cyan)
			if y_trq + dy >= 12 and y_trq + dy < h - 4:
				img.set_pixel(x, y_trq + dy, amber)

	# Right-side 4 compact diagnostic bar meters
	var bars := [0.84, 0.68, 0.92, 0.55]
	for bi in range(4):
		var by := 18 + bi * 12
		var fill_w := int(round(float(bars[bi]) * 34.0))
		for x in range(86, 120):
			for dy in range(5):
				var bc := (cyan if bi != 2 else amber) if (x - 86) < fill_w else grid
				img.set_pixel(x, by + dy, bc)

	return ImageTexture.create_from_image(img)


static func _build_tire_rack(
	root: Node3D, mats: Dictionary, pos: Vector3, rot_y_deg: float, tires_per_row: int
) -> void:
	var rack := Node3D.new()
	rack.name = "MotorsportTireRack"
	rack.position = pos
	rack.rotation_degrees = Vector3(0.0, rot_y_deg, 0.0)
	root.add_child(rack)

	var frame_mat: Material = mats["dark_steel"]
	var red_mat: Material = mats["tool_red"]
	var rubber_mat: Material = mats["rubber"]
	var alloy_mat: Material = mats["rim_alloy"]

	var rw := float(tires_per_row) * 0.36 + 0.44
	var rh := 2.15
	var rd := 0.66

	# 4 vertical heavy-duty steel uprights
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_box(
				rack,
				Vector3(0.065, rh, 0.065),
				Vector3(sx * (rw * 0.5), rh * 0.5, sz * (rd * 0.5)),
				frame_mat
			)

	# 2 horizontal tire-cradle tiers + top shelf beam
	for ty in [0.42, 1.32]:
		_add_box(rack, Vector3(rw, 0.06, 0.05), Vector3(0.0, ty, -rd * 0.34), red_mat)
		_add_box(rack, Vector3(rw, 0.06, 0.05), Vector3(0.0, ty, rd * 0.34), red_mat)
		_add_box(rack, Vector3(0.05, 0.05, rd), Vector3(-rw * 0.5, ty, 0.0), frame_mat)
		_add_box(rack, Vector3(0.05, 0.05, rd), Vector3(rw * 0.5, ty, 0.0), frame_mat)
	_add_box(rack, Vector3(rw, 0.05, rd), Vector3(0.0, rh - 0.03, 0.0), frame_mat)

	# Stacked slick racing tires sitting neatly in both cradles
	var torus := TorusMesh.new()
	torus.inner_radius = 0.19
	torus.outer_radius = 0.335
	torus.rings = 18
	torus.ring_segments = 12

	var rim := CylinderMesh.new()
	rim.top_radius = 0.21
	rim.bottom_radius = 0.21
	rim.height = 0.22
	rim.radial_segments = 14

	for ty in [0.74, 1.64]:
		for i in range(tires_per_row):
			var tx := (float(i) - float(tires_per_row - 1) * 0.5) * 0.34
			var t_mi := MeshInstance3D.new()
			t_mi.mesh = torus
			t_mi.position = Vector3(tx, ty, 0.0)
			t_mi.rotation_degrees = Vector3(0.0, 0.0, 90.0)
			t_mi.scale = Vector3(1.0, 1.55, 1.0)
			t_mi.material_override = rubber_mat
			t_mi.layers = LAYER_GARAGE
			t_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			rack.add_child(t_mi)

			var r_mi := MeshInstance3D.new()
			r_mi.mesh = rim
			r_mi.position = Vector3(tx, ty, 0.0)
			r_mi.rotation_degrees = Vector3(0.0, 0.0, 90.0)
			r_mi.material_override = alloy_mat
			r_mi.layers = LAYER_GARAGE
			r_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			rack.add_child(r_mi)


static func _build_shop_barrels_and_tank(root: Node3D, mats: Dictionary, pos: Vector3) -> void:
	var grp := Node3D.new()
	grp.name = "ShopBarrelsAndTank"
	grp.position = pos
	root.add_child(grp)

	# 2 steel racing-fuel / motor-oil drums with embossed ribs tucked beside workbench
	var drum_positions := [Vector3(0.0, 0.0, 0.0), Vector3(-0.68, 0.0, 0.10)]
	var drum_mats: Array[Material] = [mats["barrel_blue"], mats["cabinet_charcoal"]]
	for i in range(2):
		var dp: Vector3 = drum_positions[i]
		_add_cyl(grp, 0.28, 0.86, dp + Vector3(0.0, 0.43, 0.0), drum_mats[i], Vector3.ZERO, 18)
		for ry in [0.28, 0.58, 0.85]:
			_add_cyl(
				grp,
				0.292,
				0.025,
				dp + Vector3(0.0, ry, 0.0),
				mats["brushed_steel"],
				Vector3.ZERO,
				18
			)

	# Tall nitrogen tire-inflation cylinder tucked beside the drums
	_add_cyl(grp, 0.125, 1.46, Vector3(-1.18, 0.73, 0.08), mats["dark_steel"], Vector3.ZERO, 14)
	_add_cyl(grp, 0.045, 0.16, Vector3(-1.18, 1.52, 0.08), mats["safety_amber"], Vector3.ZERO, 10)


static func _build_opposite_wall_bay(root: Node3D, mats: Dictionary) -> void:
	# Furnish the -X concrete wall (X = -8.1) so 360-degree Garage orbit feels equally authentic
	_build_tire_rack(root, mats, Vector3(-7.82, 0.0, 2.35), 90.0, 4)
	_build_mechanic_workbench(root, mats, Vector3(-7.78, 0.0, -2.35), 90.0)

	# Vertical illuminated bay tube on the -X concrete wall edge
	_add_box(root, Vector3(0.08, 3.10, 0.12), Vector3(-8.22, 1.95, 4.32), mats["dark_steel"])
	_add_box(root, Vector3(0.03, 2.86, 0.06), Vector3(-8.16, 1.95, 4.32), mats["led_cool"])
