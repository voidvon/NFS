extends RefCounted

## Compatibility compiles programs on first draw, including distinct variants for
## instancing, headlights and tunnel lights. Render under the loading overlay only.
const CHASE_OFFSET := Vector3(0.0, 1.64, 4.55)
const MAX_PREVIEW_DISTANCE := 1550.0


static func run(
	world: XiamenWorldManager, track: HuandaoTrackBuilder, player: ArcadeCar,
	camera: ChaseCamera, hud: RacingHud, trial_views: Array[Transform3D] = []
) -> void:
	if not LoadingOverlay.is_showing() or track.samples.is_empty() or not player:
		return
	# The temporal pass follows the chase camera and renders to a different GL
	# target. Warming only a separate root camera still stalls on first boost.
	var trial := not trial_views.is_empty()
	var preview: Camera3D = camera if trial else Camera3D.new()
	var old_far := camera.far
	var old_interpolation := camera.physics_interpolation_mode
	if trial:
		camera.set_physics_process(false)
	else:
		preview.name = "WebDrivePreview"
		world.add_child(preview)
	preview.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	preview.fov = 104.0
	preview.near = camera.near
	preview.far = old_far * 1.25
	var samples := _material_samples(world, track, player, trial)
	# Airflow uses INSTANCE_ID, so a plain material quad misses its WebGL program.
	var airflow := MultiMeshInstance3D.new()
	airflow.multimesh = camera._airflow.multimesh
	airflow.material_override = camera._airflow.material_override
	airflow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	airflow.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	airflow.position = Vector3(0, -1, -10)
	samples.add_child(airflow)
	preview.add_child(samples)

	# Keep the starting grid fixed, including free roam with auto-acceleration.
	var paused_cars: Array[ArcadeCar] = []
	for car in track.light_cars:
		if is_instance_valid(car) and car.is_physics_processing():
			paused_cars.append(car)
			car.set_physics_process(false)
	var lights: Array[SpotLight3D] = []
	var travel_lights := Node3D.new()
	preview.add_child(travel_lights)
	for lamp in player._headlights:
		if lamp.visible:
			lights.append(lamp)
			var copy := lamp.duplicate() as SpotLight3D
			copy.position -= CHASE_OFFSET
			travel_lights.add_child(copy)

	# One extra light at the grid warms the car paint, which the travelling
	# camera alone cannot cover. Do not move the real car into the tunnel.
	var overhead := OmniLight3D.new()
	overhead.omni_range = 34.0
	overhead.position = Vector3(0, 4, -10)
	preview.add_child(overhead)
	var views := trial_views if trial else _road_views(track)
	var grid_frames := 2 if not trial and track.tunnels.is_empty() else 4
	var count := grid_frames + views.size()
	var tree := world.get_tree()
	var wet := trial and player._rain_wetness > 0.0
	var progress_start := 0.988 if wet else 0.97
	var progress_end := 0.988 if trial and not wet else 0.995
	var message := "正在预热夜间灯光与雨景…" if wet else "正在预热赛道光照与材质…"
	for i in count:
		if not is_instance_valid(world) or not world.is_inside_tree():
			return
		if not LoadingOverlay.is_showing():
			break
		if trial:
			world.update_streaming(player.global_position)
		LoadingOverlay.set_progress(lerpf(progress_start, progress_end, float(i) / count), message)
		var at_grid := i < grid_frames
		var pose := player.global_transform if at_grid else views[i - grid_frames]
		preview.global_transform = pose.translated_local(CHASE_OFFSET)
		preview.make_current()
		# Draw once with the headlights on, then once with them off.
		# Keep the effects in view until the temporal history is presenting.
		samples.visible = at_grid if trial else i < 2
		overhead.visible = not trial and at_grid and i >= 2
		travel_lights.visible = not at_grid
		for light in lights:
			light.visible = at_grid and i % 2 == 0
		track.update_tunnel_lights(preview.global_position - preview.global_basis.z * 14.0)
		if i == 0 or (trial and i == 2):
			hud.warmup_boost_layers()
		await RenderingServer.frame_post_draw
		await tree.process_frame

	if not is_instance_valid(world) or not world.is_inside_tree():
		return
	for light in lights:
		light.show()
	for car in paused_cars:
		car.set_physics_process(true)
	camera.make_current()
	if trial:
		for item in [samples, travel_lights, overhead]:
			item.hide()
			item.queue_free()
		camera.far = old_far
		camera.physics_interpolation_mode = old_interpolation
		camera.snap_immediately()
		camera.set_physics_process(true)
		# Discard the last preview pose before the overlay is removed.
		await RenderingServer.frame_post_draw
		if not is_instance_valid(world) or not world.is_inside_tree():
			return
	else:
		preview.hide()
		preview.queue_free()
	track.update_tunnel_lights(camera.global_position - camera.global_basis.z * 14.0)
	track.update_road_lights()


static func _road_views(track: HuandaoTrackBuilder) -> Array[Transform3D]:
	var start := track.get_start_sample_index()
	var finish := track.get_finish_sample_index()
	var origin := track.get_sample_distance(start)
	var limit := minf(origin + MAX_PREVIEW_DISTANCE, track.get_sample_distance(finish))
	var distances: Array[float] = []
	# Cover the approach, first light activation, portal and interior. Use
	# sample distances so moving the spawn or changing the route still works.
	for tunnel: Dictionary in track.tunnels:
		var entry := track.get_sample_distance(int(tunnel.get("covered_start_idx", tunnel.start_idx)))
		if entry < origin or entry > limit:
			continue
		for offset: float in [-94.0, -78.0, -44.0, -24.0, -4.0, 80.0]:
			distances.append(entry + offset)
		# The exit mixes the last overhead lights with open-road materials.
		# Only preview the first tunnel, even if its far portal is past the
		# approach window. The preview never moves the streaming center.
		var exit_s := track.get_sample_distance(int(tunnel.get("covered_end_idx", tunnel.end_idx)))
		for offset: float in [-64.0, -42.0, 0.0, 36.0]:
			distances.append(exit_s + offset)
		limit = entry - 110.0
		break
	var next := origin + 15.0
	while next <= limit:
		distances.append(next)
		next += 210.0
	distances.sort()
	var views: Array[Transform3D] = []
	var idx := start
	for distance in distances:
		if distance < origin or distance > track.get_sample_distance(finish):
			continue
		while idx < finish and track.get_sample_distance(idx) < distance:
			idx += 1
		views.append(track.get_sample_transform(idx))
	return views


static func _material_samples(
	world: XiamenWorldManager, track: HuandaoTrackBuilder, player: ArcadeCar, trial: bool
) -> Node3D:
	var root := Node3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(0.35, 0.35)
	# Exercise a nonzero shape weight under the overlay. Keep both the
	# scratch shader and the morph on a preview instance off the real grid.
	var damage := player._damage
	if not damage._panels.is_empty() and not damage._paints.is_empty():
		var panel := MeshInstance3D.new()
		panel.mesh = damage._panels[0].mesh
		panel.set_blend_shape_value(0, 0.5)
		var paint := damage._paints[0].duplicate() as ShaderMaterial
		paint.set_shader_parameter(&"hit_front", Vector4(0.0, 0.6, -2.0, 0.8))
		panel.material_override = paint
		panel.position = Vector3(-1, 0, -8)
		panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(panel)
	# Warm the instanced fragments and the mask for a lost plate.
	var chips := MultiMeshInstance3D.new()
	chips.multimesh = MultiMesh.new()
	chips.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	chips.multimesh.use_colors = true
	chips.multimesh.mesh = player._damage.multimesh.mesh
	chips.multimesh.instance_count = 1
	chips.multimesh.set_instance_transform(0, Transform3D.IDENTITY)
	chips.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	chips.position = Vector3(0, -1, -5)
	root.add_child(chips)
	# Exercise the spark shader's instanced variant without emitting on the grid.
	var sparks := MultiMeshInstance3D.new()
	sparks.multimesh = ArcadeCar.CollisionSparks.make_mesh(1)
	sparks.multimesh.set_instance_transform(0, Transform3D.IDENTITY)
	sparks.multimesh.set_instance_color(0, Color(0.3, 0.5, 1.0, 0.0))
	sparks.multimesh.set_instance_custom_data(0, Color(8.0, 2.0, 0.0, 0.0))
	sparks.material_override = player.sparks.material_override
	sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sparks.position = Vector3(0, -1, -5)
	root.add_child(sparks)
	if ArcadeCar.CarDamage._hidden_plate:
		_sample_mesh(root, quad, ArcadeCar.CarDamage._hidden_plate, Vector3(0, -1, -6))
	# Cover the strip, first boost and buildings entering the headlight cone.
	if track.flight_strips.material:
		_sample_mesh(root, quad, track.flight_strips.material, Vector3(-1, -1, -12))
	if player._jet_material:
		_sample_mesh(root, quad, player._jet_material, Vector3(0, -1, -16))
	for key in ["facade", "bldg_struct"]:
		var mat := world._bldg_mats.get(key) as Material
		if mat:
			_sample_mesh(root, quad, mat, Vector3(1, -1, -16))

	# During dynamic dusk the lens crosses its visibility threshold just after
	# launch. The spray and lens shaders each need only one representative draw.
	if player._night_front_flare_mat:
		_sample_mesh(root, quad, player._night_front_flare_mat, Vector3(0, 0, -12))
	for car in track.light_cars:
		if is_instance_valid(car) and car._rain_wetness > 0.0 and car._spray_allowed and car._spray_trail and car._spray_material:
			var spray_mm := MultiMesh.new()
			spray_mm.transform_format = MultiMesh.TRANSFORM_3D
			spray_mm.use_colors = true
			spray_mm.use_custom_data = true
			spray_mm.mesh = quad
			spray_mm.instance_count = 1
			spray_mm.set_instance_transform(0, Transform3D.IDENTITY)
			spray_mm.set_instance_color(0, Color(1.0, 0.5, 0.0, 0.0))
			spray_mm.set_instance_custom_data(0, Color(0.0, 0.5, 1.2, 0.5))
			var spray_sample := MultiMeshInstance3D.new()
			spray_sample.multimesh = spray_mm
			spray_sample.material_override = car._spray_material
			spray_sample.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			spray_sample.position = Vector3(0, 0, -12)
			root.add_child(spray_sample)
			break
	for car in track.light_cars:
		if is_instance_valid(car) and car._launch_smoke_allowed and car._smoke_trail and car._smoke_material:
			var smoke_mm := MultiMesh.new()
			smoke_mm.transform_format = MultiMesh.TRANSFORM_3D
			smoke_mm.use_colors = true
			smoke_mm.use_custom_data = true
			smoke_mm.mesh = quad
			smoke_mm.instance_count = 1
			smoke_mm.set_instance_transform(0, Transform3D.IDENTITY)
			smoke_mm.set_instance_color(0, Color(0.8, 0.6, 0.5, 1.0))
			smoke_mm.set_instance_custom_data(0, Color(0.0, 0.8, 3.0, 0.5))
			var smoke_sample := MultiMeshInstance3D.new()
			smoke_sample.multimesh = smoke_mm
			smoke_sample.material_override = car._smoke_material
			smoke_sample.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			smoke_sample.position = Vector3(0, 0, -12)
			root.add_child(smoke_sample)
			break

	# The trial samples the actual roadside meshes in both directions.
	if trial:
		# At dusk the streetlamp billboards appear before environment glow
		# switches on. The night sweep alone misses this GL variant.
		if not track._night_flares.is_empty() and player._rain_wetness <= 0.0:
			var flare := MultiMeshInstance3D.new()
			flare.multimesh = MultiMesh.new()
			flare.multimesh.transform_format = MultiMesh.TRANSFORM_3D
			flare.multimesh.mesh = track._night_flares[0].multimesh.mesh
			flare.multimesh.instance_count = 1
			flare.multimesh.set_instance_transform(0, Transform3D.IDENTITY)
			flare.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			flare.position = Vector3(0, 0, -12)
			root.add_child(flare)
		return root

	# The towers can first appear kilometres later. Use their existing materials
	# outside the headlight cone, including the directional shadow pass.
	var towers := world._twin_towers_root
	if towers:
		for key in ["tower_mat", "emall_glass_mat", "sign_mat"]:
			_sample_mesh(root, quad, towers.get_meta(key), Vector3(20, 4, -16), true)

	var sky := world.get_sky_atmosphere()
	if sky and sky._heli_night_fx:
		for item in sky._heli_night_fx.get_children():
			if item is MeshInstance3D:
				_sample_mesh(root, quad, item.mesh.surface_get_material(0), Vector3(1, 1, -70))

	# Use the same materials and instanced path as the streamed models, without
	# loading extra assets or constructing the distant regions themselves.
	var scatter := world.get_scatter_manager()
	var materials := {}
	for parts in scatter._proto_parts.values() + track._prop_protos.values():
		for part in parts:
			if part.mat:
				materials[part.mat] = true
	for part in scatter._distant_trees.values():
		if part.mat:
			materials[part.mat] = true
	if track.obstacles != null and track.obstacles.material != null:
		var obs_mat: Material = track.obstacles.material
		materials[obs_mat] = true
		var obs_meshes := track.obstacles.get_warmup_meshes()
		if not obs_meshes.is_empty():
			# Warm up single-mesh flyer path as well as instanced MultiMesh path.
			_sample_mesh(root, obs_meshes[0], obs_mat, Vector3(0.0, -1.0, -14.0))
	var group := MultiMesh.new()
	group.transform_format = MultiMesh.TRANSFORM_3D
	group.mesh = quad
	group.instance_count = 1
	group.set_instance_transform(0, Transform3D.IDENTITY)
	var i := 0
	for material: Material in materials:
		var sample := MultiMeshInstance3D.new()
		sample.multimesh = group
		sample.material_override = material
		# Inside the cone as well as the camera frustum, even in daylight.
		sample.position = Vector3((i % 16 - 8) * 0.4, floorf(i / 16.0) * 0.4 - 2.0, -18)
		root.add_child(sample)
		i += 1
	return root


static func _sample_mesh(
	parent: Node3D, mesh: Mesh, material: Material, pos: Vector3, cast_shadows := false
) -> void:
	var sample := MeshInstance3D.new()
	sample.mesh = mesh
	sample.material_override = material
	if not cast_shadows:
		sample.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sample.position = pos
	parent.add_child(sample)
