extends Node
## Free-roam road mirror with optional Strada-style temporal reconstruction.
## See resources/xiamen/strada/LICENSE.txt for the original optics code.
## Toggle with F7 in free roam, or launch with -- --longhu-taa.
## The HUD stays on the root viewport. Only the auxiliary lens is jittered.
const OFFSETS := [
	Vector2(1, -3), Vector2(-1, 3), Vector2(5, 1), Vector2(-3, -5),
	Vector2(-5, 5), Vector2(7, -7), Vector2(-7, -1), Vector2(3, 7)
]
const CAPTURE_LAYER := 1 << 19
const RoadMirror := preload("res://scripts/longhu_road_mirror.gd")

var enabled := "--longhu-taa" in OS.get_cmdline_user_args()
var mirror: RoadMirror
var _can_resolve := false
var _shadows := preload("res://scripts/longhu_sun_cache.gd").new()
var _camera: ChaseCamera
var _world: XiamenWorldManager
var _bundle: Dictionary
var _main: Viewport
var _scene: SubViewport
var _lens: Camera3D
var _history: Array[SubViewport] = []
var _resolve := ShaderMaterial.new()
var _display := ShaderMaterial.new()
var _present: ColorRect
var _background: ShaderMaterial
var _valid := false
var _mask := 0
var _index := 0
var _last_view: Transform3D
var _last_car: Transform3D
var _last_projection: Projection
var _last_mode := -1
var _last_time := ""
var _active := false
var _warmup := 0
var _sky_params: Array[StringName] = []


static func install(camera: ChaseCamera, world: XiamenWorldManager, bundle: Dictionary, trial := false) -> void:
	if not world._track_builder.has_drive_area:
		return
	var node := new()
	node._can_resolve = RenderingServer.get_current_rendering_method() == "gl_compatibility"
	node.name = "LonghuTemporal"
	node._camera = camera
	node._world = world
	node._bundle = bundle
	node.enabled = node._can_resolve and (trial or node.enabled)
	camera.add_child(node)
	# Mobile and ordinary free roam can render the road mirror directly.
	# Only the GL temporal path needs the extra scene and history targets.
	if node.enabled:
		node._build()
	node.mirror = RoadMirror.new()
	node.mirror.setup(node._scene if node.enabled else node, world._track_builder, camera.target, bundle.env)


func _ready() -> void:
	_main = get_viewport()
	_mask = _camera.cull_mask
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 100
	RenderingServer.frame_pre_draw.connect(_draw_frame)


func _exit_tree() -> void:
	RenderingServer.frame_pre_draw.disconnect(_draw_frame)
	if mirror:
		mirror.release()
	if _active:
		_shadows.release()
		_camera.cull_mask = _mask
		_main.disable_3d = false


func _unhandled_key_input(event: InputEvent) -> void:
	if _can_resolve and event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F7:
		enabled = not enabled


func _rect(shader_material: ShaderMaterial) -> TextureRect:
	var rect := TextureRect.new()
	rect.material = shader_material
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return rect


func _quad(shader: Shader, priority: int) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = priority
	var surface := QuadMesh.new()
	surface.size = Vector2(2, 2)
	var quad := MeshInstance3D.new()
	quad.layers = CAPTURE_LAYER
	quad.mesh = surface
	quad.position.z = -1.0
	quad.material_override = mat
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lens.add_child(quad)
	return mat


func _build() -> void:
	_resolve.shader = preload("res://shaders/longhu_resolve.gdshader")
	for i in 2:
		var vp := SubViewport.new()
		vp.disable_3d = true
		vp.transparent_bg = true
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		# Nested viewports draw child-first. Only the destination history is updated.
		var parent: Node = self if i == 0 else _history[0]
		parent.add_child(vp)
		_history.append(vp)
	_scene = SubViewport.new()
	_scene.world_3d = _camera.get_world_3d()
	_scene.transparent_bg = true
	_scene.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	# Keep this texture RGBA8. Scaling it in the GL renderer leaves only
	# two alpha bits for depth. Resize the actual viewport in _process.
	_scene.scaling_3d_scale = 1.0
	_scene.msaa_3d = Viewport.MSAA_DISABLED
	_history[1].add_child(_scene)
	_lens = Camera3D.new()
	_lens.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_scene.add_child(_lens)
	_background = _quad(preload("res://shaders/longhu_sky.gdshader"), -127)
	for u in _background.shader.get_shader_uniform_list():
		_sky_params.append(u.name)
	_quad(preload("res://shaders/longhu_depth.gdshader"), 127)
	var overlay := _quad(preload("res://shaders/longhu_sun.gdshader"), -126)
	_shadows.setup(_scene, _bundle.sun, overlay)
	for vp in _history:
		var pass_rect := _rect(_resolve)
		pass_rect.texture = _scene.get_texture()
		vp.add_child(pass_rect)
	_display.shader = preload("res://shaders/longhu_present.gdshader")
	_present = ColorRect.new()
	_present.material = _display
	_present.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_present.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_present)


func _process(delta: float) -> void:
	var active := _can_resolve and enabled and _camera.current and is_instance_valid(_camera.target)
	if active and _scene == null:
		_build()
		mirror.attach_to(_scene)
	if active != _active:
		if not active:
			_shadows.release()
		_camera.cull_mask = _mask & ~CAPTURE_LAYER if active else _mask
		_active = active
		_lens.visible = active
		_scene.render_target_update_mode = SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
		_valid = false
		_warmup = 2
		_present.hide()
		_main.disable_3d = false
	if not active:
		return
	# A Window's viewport texture can include the canvas stretch a second time on HiDPI.
	var extent := Vector2(GameState._get_viewport_physical_size(_main))
	var density := minf(_main.scaling_3d_scale, sqrt(1630000.0 / (extent.x * extent.y)))
	var size := Vector2i((extent * density).round()).max(Vector2i(2, 2))
	var scale := clampf(sqrt(2100000.0 / (size.x * size.y)), 1.0, 1.53)
	var output := Vector2i((Vector2(size) * scale).round().min(extent))
	if _scene.size != size or _history[0].size != output:
		_scene.size = size
		for vp in _history:
			vp.size = output
		_valid = false
		_warmup = 2
	_display.set_shader_parameter("scaled", _main.scaling_3d_scale < 0.999)
	_shadows.advance(_camera.get_global_transform_interpolated(), delta, _warmup == 0)
	if _present.visible != (_warmup == 0):
		_main.disable_3d = _warmup == 0
		_present.visible = _warmup == 0


func _draw_frame() -> void:
	if not mirror or not is_instance_valid(_camera.target):
		return
	var size := _scene.size if _active else Vector2i(GameState._get_viewport_physical_size(_main))
	var view := _camera.get_global_transform_interpolated()
	var car := _camera.target.get_global_transform_interpolated()
	var dt := get_process_delta_time()
	var mode := _camera.view_mode
	var cut := (LoadingOverlay.is_showing()
		or dt > 0.136 or _last_mode != mode or _last_time != GameState.time_of_day
		or _last_view.origin.distance_squared_to(view.origin) > 64.0 or _last_view.basis.z.dot(view.basis.z) < 0.94)
	var raining := _world._track_builder._rain_wetness > 0.0
	var exposed := _camera.current and not _camera.target._in_tunnel
	var reset := mirror.advance(_camera, size, view, car.origin, exposed, raining,
			cut, _active and _shadows.refreshing)
	cut = cut or reset
	if not _active:
		_last_view = view
		_last_mode = mode
		_last_time = GameState.time_of_day
		return
	cut = cut or _warmup > 0 or not _valid
	_shadows.project(view)
	if cut:
		_last_car = car
		_last_view = view
	var sky: ShaderMaterial = _bundle.sky_mat
	for param in _sky_params:
		_background.set_shader_parameter(param, sky.get_shader_parameter(param))
	var jitter: Vector2 = OFFSETS[_index % 8] / 16.0 if not cut else Vector2.ZERO
	var height := _camera.near * 2.0 * tan(deg_to_rad(_camera.fov) * 0.5)
	_lens.global_transform = view
	_lens.force_update_transform()
	_lens.set_frustum(height, jitter * (height / size.y), _camera.near, _camera.far)
	var proj := Projection.create_perspective(_camera.fov, float(size.x) / size.y, _camera.near, _camera.far)
	if cut:
		_last_projection = proj
	# Work in camera space to keep precision at island coordinates. Reproject
	# the car with its own transform even when the chase camera accelerates.
	var vehicle_from_view := car.affine_inverse() * view
	var old_view := _last_view.affine_inverse()
	var previous_body := old_view * _last_car * vehicle_from_view
	var bounds := _camera.target.get_obb_half_extents()
	_resolve.set_shader_parameter("vehicle_from_view", Projection(vehicle_from_view))
	_resolve.set_shader_parameter("half_bounds", Vector3(bounds.x + 0.15, 1.9, bounds.y + 0.15))
	_resolve.set_shader_parameter("previous_body", _last_projection * Projection(previous_body))
	_resolve.set_shader_parameter("previous_clip", _last_projection * Projection(old_view * view))
	_resolve.set_shader_parameter("lens", Vector2(1.0 / proj.x.x, 1.0 / proj.y.y))
	_resolve.set_shader_parameter("offset", Vector2(-jitter.x, jitter.y))
	var carry := clampf(0.798 - 3.23 * maxf(0, dt - 1.0 / 60.0), 0.46, 0.798)
	_resolve.set_shader_parameter("carry", 0.0 if cut else carry)
	var dest := _history[_index % 2]
	_resolve.set_shader_parameter("history", _history[1 - _index % 2].get_texture())
	dest.render_target_update_mode = SubViewport.UPDATE_ONCE
	_display.set_shader_parameter("resolved", dest.get_texture())
	_last_car = car
	_last_view = view
	_last_projection = proj
	_last_mode = mode
	_last_time = GameState.time_of_day
	_valid = true
	_index += 1
	_warmup = maxi(0, _warmup - 1)
