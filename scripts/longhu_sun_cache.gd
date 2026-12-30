extends RefCounted
## Longhu's tree casters only. Adapted from Strada src/sun-cache.js and
## src/renderer.js. License in resources/xiamen/strada/LICENSE.txt.
const SIZE := 1024
const SPAN := 96.0
const HALF_DEPTH := 100.0
const STEP := 19.65

var refreshing := false
var _maps: Array[SubViewport] = []
var _eyes: Array[Camera3D] = []
var _proxies: Array[MultiMeshInstance3D] = []
var _sources: Array[Node] = []
var _depth := ShaderMaterial.new()
var _apply: ShaderMaterial
var _slot := 0
var _anchor: Vector3
var _heading: Vector3
var _age := 1.0
var _casting := false
var _retries := 0
var _light: DirectionalLight3D
var _matrices: Array[Transform3D] = [Transform3D.IDENTITY, Transform3D.IDENTITY]


func setup(parent: SubViewport, light: DirectionalLight3D, overlay: ShaderMaterial) -> void:
	_light = light
	_apply = overlay
	_apply.set_shader_parameter("pixel", Vector2.ONE / SIZE)
	_depth.shader = preload("res://shaders/longhu_sun_depth.gdshader")
	var forest := World3D.new()
	for i in 2:
		var vp := SubViewport.new()
		# This light-space camera jumps between anchors. Interpolation from
		# its previous transform would freeze the wrong view in a one-shot map.
		vp.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		vp.world_3d = forest
		vp.size = Vector2i(SIZE, SIZE)
		vp.transparent_bg = true
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		vp.msaa_3d = Viewport.MSAA_DISABLED
		vp.scaling_3d_scale = 1.0
		parent.add_child(vp)
		var cam := Camera3D.new()
		cam.set_orthogonal(SPAN, 0.01, 2.0 * HALF_DEPTH)
		vp.add_child(cam)
		_maps.append(vp)
		_eyes.append(cam)


func release() -> void:
	for source in _sources:
		if is_instance_valid(source):
			source.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_sources.clear()
	_casting = false
	for proxy in _proxies:
		proxy.hide()
		proxy.multimesh = null
	_age = 1.0


func _sync(nodes: Array[Node]) -> void:
	release()
	_sources = nodes
	for i in nodes.size():
		var source := nodes[i] as MultiMeshInstance3D
		if i == 0:
			_depth.set_shader_parameter("botany", source.material_override.get_shader_parameter("botany"))
		if i == _proxies.size():
			var item := MultiMeshInstance3D.new()
			item.material_override = _depth
			item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_maps[0].add_child(item)
			_proxies.append(item)
		var proxy := _proxies[i]
		proxy.multimesh = source.multimesh
		proxy.transform = source.global_transform
		proxy.show()


func advance(view: Transform3D, dt: float, visible: bool) -> void:
	# The viewport property can still read UPDATE_ONCE after the server has
	# consumed that request. Track submissions on this frame explicitly.
	refreshing = false
	var nodes := _light.get_tree().get_nodes_in_group(&"longhu_casters")
	for i in range(nodes.size() - 1, -1, -1):
		if not nodes[i].is_visible_in_tree():
			nodes.remove_at(i)
	var reset := nodes != _sources
	if reset:
		_sync(nodes)
	if nodes.is_empty():
		_apply.set_shader_parameter("strength", 0.0)
		return
	var light := _light.global_basis.orthonormalized()
	var shift := _anchor.distance_to(view.origin)
	var turn := light.z.dot(_eyes[_slot].basis.z)
	# A viewport can be created while the window is occluded. Refresh on
	# the warm-up draws as well, before disabling the engine's tree shadows.
	if reset or not visible or shift > STEP or turn < 0.99995 or _heading.dot(view.basis.z) < 0.80:
		_age = 1.0 if reset or not visible or shift > 26.0 or turn < 0.99 else 0.0
		_slot = 1 - _slot
		_anchor = view.origin
		_heading = view.basis.z
		var center := _anchor - view.basis.z * 16.0
		# Snap in light space. At a fixed sun angle, both buffers share the same texel grid.
		var p := light.inverse() * center
		p.x = snappedf(p.x, SPAN / SIZE)
		p.y = snappedf(p.y, SPAN / SIZE)
		var eye := Transform3D(light, light * p + light.z * HALF_DEPTH)
		_eyes[_slot].transform = eye
		_eyes[_slot].force_update_transform()
		_retries = 2
		_maps[_slot].render_target_update_mode = SubViewport.UPDATE_ONCE
		refreshing = true
		var unit := Vector3(1.0 / SPAN, -1.0 / SPAN, 1.0 / (2.0 * HALF_DEPTH))
		_matrices[_slot] = Transform3D(Basis.from_scale(unit), Vector3(0.5, 0.5, 1.0)) * eye.affine_inverse()
		_apply.set_shader_parameter("sun_now", _maps[_slot].get_texture())
		_apply.set_shader_parameter("sun_then", _maps[1 - _slot].get_texture())
	elif _retries > 0:
		# New streaming instances can miss the first culling pass. Keep the
		# same slot and retry briefly. A clear map on an open stretch is valid.
		var vp := _maps[_slot]
		if vp.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME) == 0:
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			refreshing = true
			_retries -= 1
		else:
			_retries = 0
	if visible != _casting:
		_casting = visible
		var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if visible else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for source in _sources:
			source.cast_shadow = mode
	_apply.set_shader_parameter("strength", clampf(_light.light_energy * 0.218, 0.0, 0.36))
	_apply.set_shader_parameter("history_weight", 1.0 - smoothstep(0.0, 0.205, _age))
	_age += dt


func project(view: Transform3D) -> void:
	_apply.set_shader_parameter("light_now", Projection(_matrices[_slot] * view))
	_apply.set_shader_parameter("light_then", Projection(_matrices[1 - _slot] * view))
