class_name CarPaintEnhancer
extends RefCounted

const CAR_PAINT_SHADER_PATH: String = "res://shaders/car_paint.gdshader"
const CARBON_SHADER := preload("res://shaders/car_carbon.gdshader")

static var _cached_shader: Shader = null


static func set_cached_shader(s: Shader) -> void:
	if s != null:
		_cached_shader = s


static func _get_shader() -> Shader:
	if _cached_shader == null and ResourceLoader.exists(CAR_PAINT_SHADER_PATH):
		_cached_shader = load(CAR_PAINT_SHADER_PATH) as Shader
	return _cached_shader


## Upgrades automotive paint materials on an instantiated car visual so surfaces
## exhibit deep metallic flop, subtle flake, and clearcoat light-strip reflections
## without ray tracing (100% WebGL2 / Mobile compatible).
static func enhance_car(root: Node, _car_id: String = "", is_studio: bool = false) -> void:
	var paint_shader := _get_shader()
	if paint_shader == null or root == null:
		return
	_walk_and_enhance(root, paint_shader, is_studio)


## Toggles studio vs outdoor reflection profile on an already-enhanced car visual.
static func set_studio_mode(root: Node, is_studio: bool) -> void:
	if root == null:
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			var mesh := mi.mesh
			if mesh != null:
				for s in range(mesh.get_surface_count()):
					var mat := mi.get_surface_override_material(s)
					if mat is ShaderMaterial:
						var sm := mat as ShaderMaterial
						if sm.shader == _cached_shader or sm.shader == CARBON_SHADER:
							sm.set_shader_parameter("studio_mode", 1.0 if is_studio else 0.0)
						if sm.shader == _cached_shader:
							sm.set_shader_parameter("reflection_boost", 0.44 if is_studio else 0.24)
		for child in node.get_children():
			stack.push_back(child)


## Updates wet-clearcoat response on an already-enhanced car visual (zero extra texture cost).
static func set_rain_wetness(root: Node, wetness: float) -> void:
	if root == null:
		return
	var w := clampf(wetness, 0.0, 1.0)
	var paint_shader := _get_shader()
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			var mesh := mi.mesh
			if mesh != null:
				for s in range(mesh.get_surface_count()):
					var mat := mi.get_surface_override_material(s)
					if mat is ShaderMaterial:
						var sm := mat as ShaderMaterial
						if sm.shader == paint_shader:
							sm.set_shader_parameter("rain_wetness", w)
		for child in node.get_children():
			stack.push_back(child)


static func _walk_and_enhance(node: Node, paint_shader: Shader, is_studio: bool) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var mesh := mi.mesh
		if mesh != null:
			var scount := mesh.get_surface_count()
			for s in range(scount):
				var mat := mi.get_active_material(s)
				if mat == null or not (mat is StandardMaterial3D):
					continue
				var std := mat as StandardMaterial3D
				if std.albedo_texture == null:
					continue
				var mname := std.resource_name.to_lower()
				var is_paint := (
					mname == "carpaint" or mname.begins_with("carpaint_") or mname.contains("skin1")
				)
				var is_carbon_livery := (
					mname == "wing_carbon_livery" or mname.contains("carbonfiber")
				)
				# The 488's stripes and numbers are separate raised surfaces.
				var is_trim := mname == "livery_white" or mname == "livery_number"
				# The wing and mirrors share the weave but never enter the road falloff.
				if mname == "tiled_carbon" and mi.get_aabb().position.y < 0.50:
					var carbon := ShaderMaterial.new()
					carbon.shader = CARBON_SHADER
					carbon.set_shader_parameter("albedo_tex", std.albedo_texture)
					carbon.set_shader_parameter("albedo_tint", std.albedo_color)
					carbon.set_shader_parameter("metallic_base", std.metallic)
					carbon.set_shader_parameter("roughness_base", std.roughness)
					carbon.set_shader_parameter("studio_mode", 1.0 if is_studio else 0.0)
					mi.set_surface_override_material(s, carbon)
				elif is_paint:
					var sm := ShaderMaterial.new()
					sm.shader = paint_shader
					sm.set_shader_parameter("albedo_tex", std.albedo_texture)
					sm.set_shader_parameter("albedo_tint", std.albedo_color)
					sm.set_shader_parameter("metallic_base", clampf(std.metallic, 0.55, 0.82))
					sm.set_shader_parameter("roughness_base", clampf(std.roughness, 0.16, 0.28))
					sm.set_shader_parameter("clearcoat_amount", 1.0)
					sm.set_shader_parameter("clearcoat_rough", 0.055)
					sm.set_shader_parameter("studio_mode", 1.0 if is_studio else 0.0)
					sm.set_shader_parameter("reflection_boost", 0.44 if is_studio else 0.24)
					sm.set_shader_parameter("flop_strength", 0.34)
					sm.set_shader_parameter("flake_strength", 0.015)
					mi.set_surface_override_material(s, sm)
				elif is_carbon_livery or is_trim:
					var csm := ShaderMaterial.new()
					csm.shader = paint_shader
					csm.set_shader_parameter("albedo_tex", std.albedo_texture)
					csm.set_shader_parameter("albedo_tint", Color(1.0, 1.0, 1.0, 1.0))
					csm.set_shader_parameter("metallic_base", std.metallic if is_trim else 0.32)
					csm.set_shader_parameter("roughness_base", std.roughness if is_trim else 0.24)
					csm.set_shader_parameter("clearcoat_amount", 0.92)
					csm.set_shader_parameter("clearcoat_rough", 0.07)
					csm.set_shader_parameter("studio_mode", 1.0 if is_studio else 0.0)
					csm.set_shader_parameter("reflection_boost", 0.28 if is_studio else 0.16)
					csm.set_shader_parameter("flop_strength", 0.16)
					csm.set_shader_parameter("flake_strength", 0.0)
					mi.set_surface_override_material(s, csm)
	for child in node.get_children():
		_walk_and_enhance(child, paint_shader, is_studio)
