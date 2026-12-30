extends RefCounted
## Local road mirror shared by all open roads. Based on Strada's renderer.js,
## fidelity.js and surface.js (resources/xiamen/strada/LICENSE.txt).
const Grove := preload("res://scripts/longhu_grove.gd")
const SCALE := 0.344
const REACH := 130.0
const MAX_PIXELS := 195000.0

var enabled := true
var residual_puddles := true
var _roads: Array[ShaderMaterial] = []
var _viewport := SubViewport.new()
var _eye := Camera3D.new()
var _deck := TriangleMesh.new()
var _last_view: Transform3D
var _last_fov := 0.0
var _age := 0
var _valid := false
var _residual := true
var _rain := false


func setup(parent: Node, track: HuandaoTrackBuilder, player: ArcadeCar, environment: Environment) -> void:
	# These two meshes are the actual road surfaces, including junction pads
	# and the ring. Build one acceleration structure, independent of route count.
	var faces := PackedVector3Array()
	for name in ["OpenStageRoads", "MainRoadAsphalt"]:
		var surface := track.get_node(name) as MeshInstance3D
		_roads.append(surface.mesh.surface_get_material(0) as ShaderMaterial)
		faces.append_array(surface.mesh.get_faces())
	_deck.create_from_faces(faces)
	_viewport.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_viewport.world_3d = track.get_world_3d()
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	parent.add_child(_viewport)
	_eye.cull_mask = Grove.MIRROR_LAYER
	_eye.environment = environment
	_viewport.add_child(_eye)
	# Only opt in geometry above the road. In particular, never sample the
	# mirror from its own render pass or render the temporal fullscreen quads.
	for item in track.get_children():
		if item is GeometryInstance3D and (item.name in [&"MainRoadGuardrails", &"MainRoadCurbs",
				&"CurveChevronBoards", &"CurveChevronPosts"] or item.name.begins_with("Streetlamps_")):
			item.layers |= Grove.MIRROR_LAYER
	for part: MeshInstance3D in player._visual_pivot.find_children("*", "MeshInstance3D", true, false):
		if part.mesh is ArrayMesh:
			part.layers |= Grove.MIRROR_LAYER
	_set_roads(&"road_mirror", _viewport.get_texture())


func attach_to(scene: SubViewport) -> void:
	_viewport.reparent(scene, false)
	_valid = false
	_set_roads(&"mirror_weight", 0.0)


func _set_roads(key: StringName, value: Variant) -> void:
	for mat in _roads:
		mat.set_shader_parameter(key, value)


func release() -> void:
	_set_roads(&"road_mirror", null)
	_set_roads(&"mirror_weight", 0.0)
	_set_roads(&"residual_puddles", true)


func _surface(p: Vector3) -> Vector3:
	var hit := _deck.intersect_segment(p + Vector3.UP * 2.8, p - Vector3.UP * 3.4)
	return hit.get("position", Vector3.INF)


func _plane(at: Vector3) -> Plane:
	# A local height gradient accounts for grade and banking without scanning
	# the map or using the physics world. Filter across triangle seams. At
	# edges use the opposite sample alone if a neighbour falls off the deck.
	var center := _surface(at)
	if not center.is_finite():
		return Plane(Vector3.UP, at)
	var dx := _grade(center, Vector3.RIGHT * 5.0)
	var dz := _grade(center, Vector3.BACK * 5.0)
	return Plane(Vector3(-dx, 1.0, -dz).normalized(), center)


func _grade(center: Vector3, offset: Vector3) -> float:
	var a := _surface(center - offset)
	var b := _surface(center + offset)
	if not a.is_finite():
		return (b.y - center.y) / offset.length() if b.is_finite() else 0.0
	if not b.is_finite():
		return (center.y - a.y) / offset.length()
	return (b.y - a.y) / (2.0 * offset.length())


# Keep each texture paired with its original projection between updates.
# Return true on a cut so the temporal pass discards the old road colour.
func advance(camera: ChaseCamera, size: Vector2i, view: Transform3D, car: Vector3,
		visible: bool, raining: bool, cut: bool, busy: bool) -> bool:
	var changed := raining != _rain or _residual != residual_puddles
	_rain = raining
	if _residual != residual_puddles:
		_residual = residual_puddles
		_set_roads(&"residual_puddles", residual_puddles)
	if not visible or not enabled or not (residual_puddles or raining):
		if _valid:
			_valid = false
			_set_roads(&"mirror_weight", 0.0)
			changed = true
		return changed

	var scale := minf(SCALE, sqrt(MAX_PIXELS / maxf(1.0, size.x * size.y)))
	var extent := Vector2i((Vector2(size) * scale).round()).max(Vector2i(2, 2))
	var reset := not _valid or changed or cut or extent != _viewport.size
	var travel := view.origin.distance_squared_to(_last_view.origin)
	var turn := view.basis.z.dot(_last_view.basis.z)
	var urgent := travel > 2.56 or turn < 0.9986 or absf(camera.fov - _last_fov) > 1.0
	_age += 1
	if not reset:
		var moving := travel > 0.001 or turn < 0.99999
		var interval := (2 if raining else 3) if moving else 8
		# Defer a second busy frame if a streaming update invalidated
		# the previous shadow map. Camera cuts always take priority.
		if (busy and _age <= interval + 1) or (not urgent and _age < interval):
			return false

	if _viewport.size != extent:
		_viewport.size = extent
	var plane := _plane(car)
	var up := plane.normal
	var anchor := plane.project(car)
	var eye := view.origin - 2.0 * up * plane.distance_to(view.origin)
	var basis := Basis.looking_at((-view.basis.z).bounce(up), view.basis.y.bounce(up))
	_eye.global_transform = Transform3D(basis, eye)
	_eye.set_perspective(camera.fov + 4.0, camera.near, REACH)
	_eye.force_update_transform()
	var relative := Transform3D(basis, eye - anchor)
	var project := _eye.get_camera_projection() * Projection(relative.affine_inverse())
	_set_roads("mirror_anchor", anchor)
	_set_roads("mirror_normal", up)
	_set_roads("mirror_projection", project)
	if not _valid:
		_set_roads(&"mirror_weight", 1.0)
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_last_view = view
	_last_fov = camera.fov
	_age = 0
	_valid = true
	return reset
