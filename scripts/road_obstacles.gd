extends Node3D

## Lightweight, WebGL2-friendly knockable contemporary Xiamen road obstacles.
## Static instances batch into world-space MultiMesh chunks (zero physics bodies);
## Only moving props use the flyer pool. Resting props reuse their original batch slots.

enum Kind {
	CONE = 0,
	WATER_RED = 1,
	WATER_WHITE = 2,
	BOLLARD = 3,
	DRUM = 4,
}

const SHADER := preload("res://shaders/road_obstacle.gdshader")
const CELL_SIZE := 16.0
const CHUNK_SIZE := 360.0
const MAX_FLYERS := 16
const SETTLE_SEC := 0.48
const AIR_DRAG := 0.034  # Quadratic horizontal drag per metre.
const RAIL_CLEARANCE := 0.16  # Includes the 14 cm folded steel lip on stage rails.
const RAIL_SKIN := 0.012
# Base and upper support radii in mesh order, for resting on a side.
const SIDE_RADII := [
	Vector2(0.19, 0.036), Vector2(0.24, 0.12), Vector2(0.24, 0.12),
	Vector2(0.115, 0.044), Vector2(0.29, 0.255),
]
const GRAVITY := 19.5
const FREE_ROAM_RESPAWN_SEC := 24.0
const FREE_ROAM_RESPAWN_DIST_SQ := 75.0 * 75.0
const CONTACT_RELEASE_SEC := 0.2
const PUSH_SPEED := 5.0  # Below this speed a fallen prop slides along the bumper.

# Per-kind gameplay & collision tuning:
# hx, hz: local half-extents (m); hy: half-height (m)
# keep: speed retention factor; jolt: suspension impulse; sfx: light impact loudness
const KIND_SPECS: Array[Dictionary] = [
	{
		"name": "Cone",
		"hx": 0.20,
		"hy": 0.36,
		"hz": 0.20,
		"keep": 0.989,
		"jolt": 0.10,
		"sfx": 0.12,
		"lift_min": 4.2,
		"lift_max": 6.4,
		"launch": 1.24,
		"spin": 9.8,
	},
	{
		"name": "WaterBarrierRed",
		"hx": 0.25,
		"hy": 0.43,
		"hz": 0.74,
		"keep": 0.955,
		"jolt": 0.28,
		"sfx": 0.24,
		"lift_min": 2.5,
		"lift_max": 4.2,
		"launch": 0.96,
		"spin": 5.2,
	},
	{
		"name": "WaterBarrierWhite",
		"hx": 0.25,
		"hy": 0.43,
		"hz": 0.74,
		"keep": 0.955,
		"jolt": 0.28,
		"sfx": 0.24,
		"lift_min": 2.5,
		"lift_max": 4.2,
		"launch": 0.96,
		"spin": 5.2,
	},
	{
		"name": "Bollard",
		"hx": 0.12,
		"hy": 0.39,
		"hz": 0.12,
		"keep": 0.992,
		"jolt": 0.08,
		"sfx": 0.10,
		"lift_min": 3.8,
		"lift_max": 5.6,
		"launch": 1.20,
		"spin": 11.2,
	},
	{
		"name": "CrashDrum",
		"hx": 0.31,
		"hy": 0.46,
		"hz": 0.31,
		"keep": 0.948,
		"jolt": 0.34,
		"sfx": 0.28,
		"lift_min": 2.9,
		"lift_max": 4.7,
		"launch": 1.02,
		"spin": 6.4,
	},
]

static var _shared_meshes: Array[ArrayMesh] = []

var material: ShaderMaterial
var taper_zones: Array[Dictionary] = []

var _items: Array[Item] = []
var _grid: Dictionary = {}  # Vector2i -> Array[int]
var _flyers: Array[Flyer] = []
var _track: HuandaoTrackBuilder
var _wall_cast: ShapeCast3D
var _wall_shapes: Array[SphereShape3D] = []
var _active_flyers: int = 0
var _knocked_indices: Array[int] = []
var _allow_respawn: bool = false
var _committed: bool = false
var _hidden_basis: Basis = Basis.IDENTITY.scaled(Vector3.ZERO)


class Item:
	var kind: int = 0
	var base_xform: Transform3D = Transform3D.IDENTITY
	var pos: Vector3 = Vector3.ZERO
	var sample_idx: int = -1
	var index: int
	var cell := Vector2i.MAX
	var flyer_slot := -1
	var half_size: Vector3
	var rest_pos: Vector3
	var rest_basis: Basis
	var rest_sample: int
	var rest_normal: Vector3
	var rest_floor: float
	var mm: MultiMesh = null
	var mm_index: int = -1
	var intact: bool = true
	var respawn_timer: float = 0.0


class Flyer:
	var slot: int
	var last_car_id: int
	var contact_left: float
	var separation := Vector3.ZERO
	var node: MeshInstance3D = null
	var item: Item
	var sample_idx: int
	var age: float = 0.0
	var slide_time: float
	var slide_basis: Basis
	var floor_normal: Vector3
	var vel: Vector3 = Vector3.ZERO
	var spin_axis: Vector3 = Vector3.RIGHT
	var spin_speed: float = 0.0
	var half_size: Vector3 = Vector3(0.2, 0.35, 0.2)
	var floor_y: float = 0.0
	var rot_basis: Basis = Basis.IDENTITY
	var pos: Vector3 = Vector3.ZERO


func _init() -> void:
	name = "RoadObstacles"
	material = ShaderMaterial.new()
	material.shader = SHADER


func set_allow_respawn(enabled: bool) -> void:
	_allow_respawn = enabled


func set_lighting(lights: float, wetness: float) -> void:
	material.set_shader_parameter("lights", clampf(lights, 0.0, 1.0))
	material.set_shader_parameter("wetness", clampf(wetness, 0.0, 1.0))


func get_obstacle_count() -> int:
	return _items.size()


func get_warmup_meshes() -> Array[ArrayMesh]:
	_ensure_meshes()
	return _shared_meshes


func add_obstacle(kind: int, xform: Transform3D, sample_idx: int = -1) -> void:
	if _committed or kind < 0 or kind >= KIND_SPECS.size():
		return
	var spec: Dictionary = KIND_SPECS[kind]
	var item := Item.new()
	item.kind = kind
	item.base_xform = xform
	item.pos = xform.origin
	item.sample_idx = sample_idx
	item.half_size = Vector3(spec.hx, spec.hy, spec.hz)
	item.index = _items.size()
	_items.append(item)
	_restore_item(item)


# Keep exactly one grid entry per prop, whether upright, moving or lying down.
func _index_at(item: Item, center: Vector3) -> void:
	var key := _cell_key(center)
	if key == item.cell:
		return
	if _grid.has(item.cell):
		var old: Array[int] = _grid[item.cell]
		old.erase(item.index)
		if old.is_empty():
			_grid.erase(item.cell)
	item.cell = key
	if not _grid.has(key):
		_grid[key] = [] as Array[int]
	(_grid[key] as Array[int]).append(item.index)


func _restore_item(item: Item) -> void:
	item.intact = true
	item.respawn_timer = 0.0
	item.flyer_slot = -1
	item.rest_basis = item.base_xform.basis.orthonormalized()
	item.rest_normal = item.rest_basis.y
	item.rest_floor = item.pos.y
	item.rest_pos = item.pos + item.rest_normal * item.half_size.y
	item.rest_sample = item.sample_idx
	_index_at(item, item.rest_pos)
	if item.mm != null:
		item.mm.set_instance_transform(item.mm_index, item.base_xform)


func register_taper_zone(s_min: float, s_max: float, side: int, inset_m: float) -> void:
	taper_zones.append(
		{
			"s_min": s_min,
			"s_max": s_max,
			"side": side,
			"inset": inset_m,
		}
	)


## Returns a gentle lateral boundary when approaching a wide-straight work-zone taper
## so AI drivers weave smoothly past the cones & water barriers like real racers.
func get_taper_avoid_limit(s_m: float, road_hw: float) -> Dictionary:
	for z in taper_zones:
		var s0: float = float(z["s_min"])
		var s1: float = float(z["s_max"])
		if s_m >= s0 - 65.0 and s_m <= s1 + 10.0:
			var side: int = int(z["side"])
			var inset: float = float(z["inset"])
			var blend := 1.0
			if s_m < s0:
				blend = clampf((s_m - (s0 - 65.0)) / 50.0, 0.0, 1.0)
			elif s_m > s1:
				blend = clampf(1.0 - (s_m - s1) / 10.0, 0.0, 1.0)
			# Keep car center inside (road_hw - inset - 1.55m car half-width + margin).
			var edge_limit := maxf(road_hw - (inset + 1.65) * blend, 1.6)
			return {"active": true, "side": side, "limit": edge_limit}
	return {"active": false}


func commit(scatter_low: bool = false) -> void:
	if _committed:
		return
	_committed = true
	_track = get_parent() as HuandaoTrackBuilder
	if _items.is_empty():
		return
	_ensure_meshes()

	# Group static instances by (kind, 360m world chunk) so distant props frustum-cull cleanly.
	var buckets: Dictionary = {}  # Vector3i(kind, cx, cz) -> Array[int]
	for i in range(_items.size()):
		var item: Item = _items[i]
		var cx := floori(item.pos.x / CHUNK_SIZE)
		var cz := floori(item.pos.z / CHUNK_SIZE)
		var bkey := Vector3i(item.kind, cx, cz)
		if not buckets.has(bkey):
			buckets[bkey] = [] as Array[int]
		(buckets[bkey] as Array[int]).append(i)

	var vis_end := 280.0 if scatter_low else 390.0
	for bkey_var in buckets:
		var bkey: Vector3i = bkey_var
		var indices: Array[int] = buckets[bkey]
		var kind := bkey.x
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _shared_meshes[kind]
		mm.instance_count = indices.size()
		for slot in range(indices.size()):
			var item: Item = _items[indices[slot]]
			item.mm = mm
			item.mm_index = slot
			mm.set_instance_transform(slot, item.base_xform)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "%s_%d_%d" % [str(KIND_SPECS[kind]["name"]), bkey.y, bkey.z]
		mmi.multimesh = mm
		mmi.material_override = material
		mmi.visibility_range_end = vis_end
		mmi.visibility_range_end_margin = 28.0
		if scatter_low:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mmi)

	# A single manual cast serves the whole pool. Bound every rotation, including
	# the final tip onto a side, without allocating a physics body per prop.
	_wall_cast = ShapeCast3D.new()
	_wall_cast.enabled = false
	_wall_cast.collision_mask = HuandaoTrackBuilder.GUARDRAIL_LAYER
	_wall_cast.max_results = 1
	add_child(_wall_cast)
	for spec in KIND_SPECS:
		var sphere := SphereShape3D.new()
		sphere.radius = Vector3(spec.hx, spec.hy, spec.hz).length() + RAIL_CLEARANCE
		_wall_shapes.append(sphere)

	# Pre-allocate fixed flying debris pool (zero dynamic node allocation during races).
	_flyers.clear()
	for fi in range(MAX_FLYERS):
		var mi := MeshInstance3D.new()
		mi.name = "Flyer_%d" % fi
		mi.mesh = _shared_meshes[Kind.CONE]
		mi.material_override = material
		if scatter_low:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		var f := Flyer.new()
		f.slot = fi
		f.node = mi
		_flyers.append(f)


func reset_all() -> void:
	for idx in _knocked_indices:
		var item: Item = _items[idx]
		_restore_item(item)
	_knocked_indices.clear()
	for f in _flyers:
		f.item = null
		f.node.visible = false
	_active_flyers = 0


func step_cars(cars: Array[ArcadeCar], delta: float) -> void:
	if not _committed or _items.is_empty():
		return
	var dt := minf(delta, 0.05)

	# 1. Check car OBBs against nearby spatial hash cells.
	var player_pos := Vector3.ZERO
	var has_player := false
	for car in cars:
		if car == null or not is_instance_valid(car) or car.wreck != null:
			continue
		var cpos := car.global_position
		if car.is_player:
			player_pos = cpos
			has_player = true
		var ccell := _cell_key(cpos)
		var obb := car.get_obb_half_extents()
		var car_hw := obb.x + 0.04
		var car_hl := obb.y + 0.06
		var car_fwd := car.get_forward_dir()
		car_fwd.y = 0.0
		car_fwd = car_fwd.normalized() if car_fwd.length_squared() > 1e-6 else Vector3.FORWARD
		var car_right := car.get_right_dir()
		car_right.y = 0.0
		car_right = car_right.normalized() if car_right.length_squared() > 1e-6 else Vector3.RIGHT
		var car_vel := car.velocity.slide(Vector3.UP)

		for dz in range(-1, 2):
			for dx in range(-1, 2):
				var list_var: Variant = _grid.get(Vector2i(ccell.x + dx, ccell.y + dz))
				if list_var == null:
					continue
				var list: Array[int] = list_var
				for item_idx in list:
					_check_car_contact(_items[item_idx], car, car_fwd, car_right, car_vel, car_hw, car_hl, dt)

	# 2. Advance active flying obstacles.
	if _active_flyers > 0:
		for f in _flyers:
			if f.item != null:
				_step_flyer(f, dt)

	# 3. In Free Roam, silently restore knocked props once player is far away.
	if _allow_respawn and has_player and not _knocked_indices.is_empty():
		var write_i := 0
		for read_i in range(_knocked_indices.size()):
			var idx := _knocked_indices[read_i]
			var item: Item = _items[idx]
			item.respawn_timer -= dt
			var far_enough := (
				item.pos.distance_squared_to(player_pos) >= FREE_ROAM_RESPAWN_DIST_SQ
				and item.rest_pos.distance_squared_to(player_pos) >= FREE_ROAM_RESPAWN_DIST_SQ
			)
			if item.flyer_slot < 0 and item.respawn_timer <= 0.0 and far_enough:
				_restore_item(item)
			else:
				_knocked_indices[write_i] = idx
				write_i += 1
		_knocked_indices.resize(write_i)


func _check_car_contact(
	item: Item, car: ArcadeCar, car_fwd: Vector3, car_right: Vector3,
	car_vel: Vector3, car_hw: float, car_hl: float, dt: float
) -> void:
	var f: Flyer = _flyers[item.flyer_slot] if item.flyer_slot >= 0 else null
	var center := f.pos if f else item.rest_pos
	var rel := center - car.global_position
	if rel.length_squared() > 25.0:
		return
	# Project all three local axes. The old vertical axis can now lie
	# across the lane, especially for fallen cones and bollards.
	var inv := (f.rot_basis if f else item.rest_basis).transposed()
	var height := (inv * Vector3.UP).abs().dot(item.half_size)
	if rel.y - height > 1.35 or rel.y + height < -0.25:
		return
	var lx := rel.dot(car_right)
	var lz := rel.dot(car_fwd)
	var width := car_hw + (inv * car_right).abs().dot(item.half_size)
	var length := car_hl + (inv * car_fwd).abs().dot(item.half_size)
	var px := width - absf(lx)
	var pz := length - absf(lz)
	if px <= 0.0 or pz <= 0.0:
		return
	var normal := car_right * signf(lx) if px < pz else car_fwd * signf(lz)
	var depth := minf(px, pz)
	# Deep overlap after a fast tick: use the face we entered through,
	# even if the prop has already passed the car's centre.
	var prev_rel := rel + (car_vel - (f.vel if f else Vector3.ZERO)) * dt
	var prev_z := prev_rel.dot(car_fwd)
	var prev_x := prev_rel.dot(car_right)
	if absf(prev_z) >= length:
		normal = car_fwd * signf(prev_z)
		depth = length - rel.dot(normal)
	elif absf(prev_x) >= width:
		normal = car_right * signf(prev_x)
		depth = width - rel.dot(normal)
	if f == null:
		if car_vel.length_squared() < 0.0025 or prev_rel.dot(car_vel) < -0.01:
			return
		_knock_item(item.index, car, car_vel, car_fwd, car_right, lx)
		f = _flyers[item.flyer_slot]
	_push_flyer(f, car, normal, depth, lx)


# Resolve contact for the entire push. Only a new impact gets sound and speed loss.
func _push_flyer(f: Flyer, car: ArcadeCar, normal: Vector3, depth: float, lx: float) -> void:
	var new_hit := f.contact_left <= 0.0 or f.last_car_id != car.get_instance_id()
	if not new_hit:
		f.contact_left = CONTACT_RELEASE_SEC
	var closing := (car.velocity - f.vel).dot(normal)
	# Include the separation in the rail sweep, even when pinned against a wall.
	if closing > 0.0 or car.velocity.dot(normal) > 0.0:
		f.separation += normal * depth
	if closing <= 0.0:
		return
	f.item.respawn_timer = FREE_ROAM_RESPAWN_SEC
	f.vel += normal * closing * (1.15 if closing > PUSH_SPEED else 1.0)
	if closing > PUSH_SPEED and new_hit:
		f.last_car_id = car.get_instance_id()
		f.contact_left = CONTACT_RELEASE_SEC
		f.vel.y = maxf(f.vel.y, minf(closing * 0.14, 3.5))
		f.spin_axis = normal.cross(Vector3.UP)
		f.spin_speed = minf(closing * 0.4, 9.0)
		f.age = 0.0
		f.slide_time = 0.0
		_hit_feedback(f.item, car, 1.0 if lx >= 0.0 else -1.0, 0.55)


func _move_against_rails(f: Flyer, dt: float) -> void:
	_wall_cast.shape = _wall_shapes[f.item.kind]
	# Sweep to first contact, then sweep the deflected remainder once for corners.
	# Probe above the curb where the vertical collider spans the full road edge.
	var remaining := dt
	for _pass in 2:
		var motion := f.vel.slide(Vector3.UP) * remaining + f.separation
		f.separation = Vector3.ZERO
		if motion.length_squared() < 1e-10:
			break
		_wall_cast.position = Vector3(f.pos.x, f.floor_y + 1.0, f.pos.z)
		_wall_cast.target_position = motion
		_wall_cast.force_shapecast_update()
		# At triangle seams the sweep may find a safe fraction without a
		# contact normal. Still stop at that fraction and retry next tick.
		var safe := _wall_cast.get_closest_collision_safe_fraction()
		f.pos += motion * safe
		if not _wall_cast.is_colliding():
			break
		var normal := _wall_cast.get_collision_normal(0).slide(Vector3.UP).normalized()
		f.pos += normal * RAIL_SKIN
		var incoming := f.vel.dot(normal)
		if incoming < 0.0:
			# Reduce the normal speed while preserving the glide down the rail.
			f.vel -= normal * (1.33 * incoming)
			f.spin_speed *= 0.78
		remaining *= 1.0 - safe


# Follow the strip where the prop was placed, including on stacked bridge decks.
# Advance the segment hint locally instead of searching the full track per frame.
func _follow_road(f: Flyer) -> void:
	if _track == null or f.sample_idx < 0:
		return
	var i := f.sample_idx
	var last := _track.samples.size() - 2
	# Use the road cross-sections so the outer shoulder follows bends too.
	while i > 0 and (f.pos - _track.get_sample_pos(i)).dot(_track.get_sample_fwd(i)) < 0.0:
		i -= 1
	while i < last and (f.pos - _track.get_sample_pos(i + 1)).dot(_track.get_sample_fwd(i + 1)) > 0.0:
		i += 1
	f.sample_idx = i
	var a := _track.get_sample_pos(i)
	var b := _track.get_sample_pos(i + 1)
	var from_a := (f.pos - a).dot(_track.get_sample_fwd(i))
	var to_b := (b - f.pos).dot(_track.get_sample_fwd(i + 1))
	var t := clampf(from_a / maxf(from_a + to_b, 0.0001), 0.0, 1.0)
	var center := a.lerp(b, t)
	var right := _track.get_sample_right(i).lerp(_track.get_sample_right(i + 1), t).normalized()
	var normal := right.cross(b - a).normalized()
	if absf(normal.y) > 0.5:
		f.floor_normal = normal if normal.y > 0.0 else -normal
	f.floor_y = center.y
	var width := lerpf(_track.get_sample_half_width(i), _track.get_sample_half_width(i + 1), t)
	var offset := (f.pos - center).dot(right)
	if (i == 0 and from_a < 0.0) or (i == last and to_b < 0.0):
		f.pos = center + right * offset + Vector3.UP * (f.pos.y - center.y)
		f.vel = right * f.vel.dot(right) + Vector3.UP * f.vel.y
	# At open junctions there may be no wall. Keep props on the sloping shoulder.
	var shoulder := HuandaoTrackBuilder.CURB_WIDTH
	var limit := width + shoulder - _wall_shapes[f.item.kind].radius
	var lateral := absf(offset)
	if lateral > limit:
		var outward := right * signf(offset)
		f.pos -= outward * (lateral - limit)
		f.vel -= outward * maxf(f.vel.dot(outward), 0.0) * 1.33
		lateral = limit
	f.floor_y += HuandaoTrackBuilder.CURB_HEIGHT * maxf(lateral - width, 0.0) / shoulder


func _step_flyer(f: Flyer, dt: float) -> void:
	f.age += dt
	f.contact_left -= dt
	if f.slide_time == 0.0:
		var drag := 1.0 / (1.0 + AIR_DRAG * Vector2(f.vel.x, f.vel.z).length() * dt)
		f.vel.x *= drag
		f.vel.z *= drag
	f.vel.y -= GRAVITY * dt
	f.pos.y += f.vel.y * dt
	_move_against_rails(f, dt)
	_follow_road(f)
	if f.slide_time == 0.0:
		f.rot_basis = f.rot_basis.rotated(f.spin_axis, f.spin_speed * dt).orthonormalized()
		var ext_y := (f.rot_basis.inverse() * f.floor_normal).abs().dot(f.half_size) / f.floor_normal.y
		if f.pos.y <= f.floor_y + ext_y:
			f.pos.y = f.floor_y + ext_y
			if f.vel.y < -1.8 and f.age < 1.25:
				f.vel *= Vector3(0.62, -0.38, 0.62)
				f.spin_speed *= 0.70
			elif f.vel.y <= 0.0:
				f.slide_basis = f.rot_basis
				f.slide_time = dt
	if f.slide_time > 0.0:
		f.vel.y = 0.0
		f.vel *= exp(-8.0 * dt)
		_set_side_pose(f, smoothstep(0.0, SETTLE_SEC, f.slide_time))
		if f.slide_time >= SETTLE_SEC and f.vel.length_squared() < 0.025:
			_park_flyer(f)
			return
		f.slide_time += dt
	_index_at(f.item, f.pos)
	f.node.transform = Transform3D(f.rot_basis, f.pos - f.rot_basis.y * f.half_size.y)


# Lay the long axis along the pavement, with the narrower end tilted down.
func _set_side_pose(f: Flyer, weight: float) -> void:
	var up := f.floor_normal
	var direction := f.slide_basis.y.slide(up)
	if direction.length_squared() < 0.001:
		direction = f.slide_basis.z.slide(up)
	direction = direction.normalized()
	var side := 1.0 if f.slide_basis.x.dot(up) >= 0.0 else -1.0
	var radii: Vector2 = SIDE_RADII[f.item.kind]
	var slope := (radii.x - radii.y) / (2.0 * f.half_size.y)
	var x := (up + direction * slope).normalized() * side
	var y := (direction - up * slope).normalized()
	var target := Basis(x, y, x.cross(y))
	f.rot_basis = f.slide_basis.slerp(target, weight)
	var height := (f.rot_basis.inverse() * up).abs().dot(f.half_size)
	var rest_height := (radii.x + radii.y) * 0.5 * absf(x.dot(up))
	f.pos.y = f.floor_y + lerpf(height, rest_height, weight) / up.y


func _park_flyer(f: Flyer) -> void:
	var item := f.item
	item.flyer_slot = -1
	item.rest_pos = f.pos
	item.rest_basis = f.rot_basis
	item.rest_floor = f.floor_y
	item.rest_normal = f.floor_normal
	item.rest_sample = f.sample_idx
	_index_at(item, f.pos)
	item.mm.set_instance_transform(item.mm_index, Transform3D(f.rot_basis, f.pos - f.rot_basis.y * item.half_size.y))
	f.node.visible = false
	f.item = null
	_active_flyers -= 1


func _take_flyer() -> Flyer:
	var oldest := _flyers[0]
	for f in _flyers:
		if f.item == null:
			return f
		if f.age > oldest.age:
			oldest = f
	# A dense pile-up can fill the pool. Keep the outgoing prop on the road.
	oldest.slide_basis = oldest.rot_basis
	_set_side_pose(oldest, 1.0)
	_park_flyer(oldest)
	return oldest


func _knock_item(
	item_idx: int,
	car: ArcadeCar,
	car_vel: Vector3,
	car_fwd: Vector3,
	car_right: Vector3,
	local_x: float
) -> void:
	var item: Item = _items[item_idx]
	var fallen := not item.intact
	if not fallen:
		_knocked_indices.append(item_idx)
	item.intact = false
	item.respawn_timer = FREE_ROAM_RESPAWN_SEC
	item.mm.set_instance_transform(item.mm_index, Transform3D(_hidden_basis, item.rest_pos))

	var spec: Dictionary = KIND_SPECS[item.kind]
	var speed_w := Vector2(car_vel.x, car_vel.z).length()
	var speed_t := clampf(speed_w / 42.0, 0.0, 1.0)
	var side_sign := 1.0 if local_x >= 0.0 else -1.0

	# Start exactly at the current pose, even after multiple impacts on a slope.
	var f := _take_flyer()
	_active_flyers += 1
	item.flyer_slot = f.slot
	f.item = item
	f.last_car_id = car.get_instance_id()
	f.contact_left = CONTACT_RELEASE_SEC
	f.separation = Vector3.ZERO
	f.sample_idx = item.rest_sample
	f.floor_normal = item.rest_normal
	f.slide_time = 0.0
	f.age = 0.0
	f.half_size = item.half_size
	f.floor_y = item.rest_floor
	f.rot_basis = item.rest_basis
	f.pos = item.rest_pos
	f.node.mesh = _shared_meshes[item.kind]
	f.node.transform = Transform3D(f.rot_basis, f.pos - f.rot_basis.y * f.half_size.y)
	f.node.visible = true
	if fallen and speed_w < PUSH_SPEED:
		f.slide_basis = f.rot_basis
		f.slide_time = SETTLE_SEC
		f.vel = car_vel.slide(Vector3.UP)
		f.spin_speed = 0.0
		return

	var forward_dir := (
		Vector3(car_vel.x, 0.0, car_vel.z).normalized()
		if speed_w > 1.0
		else car_fwd
	)
	# Deterministic per-obstacle scatter so sweeping a row fans out organically instead of in lockstep.
	var h1 := fposmod(sin(float(item_idx + 1) * 12.9898) * 43758.5453, 1.0)
	var h2 := fposmod(sin(float(item_idx + 1) * 78.233) * 19341.1234, 1.0)
	var h3 := fposmod(sin(float(item_idx + 1) * 39.425) * 28173.7711, 1.0)
	var lateral_kick := side_sign * lerpf(2.4, 7.6, speed_t) * lerpf(0.68, 1.38, h1)
	var lift := lerpf(float(spec["lift_min"]), float(spec["lift_max"]), speed_t) * lerpf(0.76, 1.32, h2)
	var launch_spd := maxf(speed_w * float(spec["launch"]) * lerpf(0.84, 1.18, h3), 7.0)
	f.vel = forward_dir * launch_spd + car_right * lateral_kick + Vector3.UP * lift
	var tumble := (
		forward_dir.cross(Vector3.UP) * lerpf(0.7, 1.3, h2)
		+ Vector3.UP * (side_sign * lerpf(0.25, 0.85, h1))
		+ forward_dir * lerpf(-0.35, 0.35, h3)
	)
	f.spin_axis = tumble.normalized() if tumble.length_squared() > 1e-5 else Vector3.RIGHT
	f.spin_speed = float(spec["spin"]) * lerpf(0.65, 1.45, speed_t) * lerpf(0.78, 1.28, h1)
	if fallen:
		f.vel.y *= 0.65
		f.spin_speed *= 0.8
	_hit_feedback(item, car, side_sign, 0.55 if fallen else 1.0)


func _hit_feedback(item: Item, car: ArcadeCar, side: float, strength: float) -> void:
	var spec := KIND_SPECS[item.kind]
	car.apply_soft_obstacle_hit(
		lerpf(1.0, float(spec["keep"]), strength),
		float(spec["jolt"]) * strength,
		float(spec["sfx"]) * strength,
		side
	)


func _cell_key(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CELL_SIZE), floori(p.z / CELL_SIZE))


# ---------------------------------------------------------------------------
# Shared, single-surface meshes. COLOR.a selects rubber / plastic / tape.
# UV2.x marks only the faces carrying a printed or moulded pattern.
# ---------------------------------------------------------------------------

const PLAIN := 0.0
const BARRIER_FACE := 1.0
const DRUM_WRAP := 2.0
const RUBBER := Color(0.095, 0.096, 0.10, 0.0)
const GRAPHITE := Color(0.125, 0.13, 0.14, 0.5)
const AMBER := Color(0.83, 0.505, 0.034, 0.5)
const AMBER_TAPE := Color(0.91, 0.64, 0.065, 1.0)


static func _ensure_meshes() -> void:
	if not _shared_meshes.is_empty():
		return
	_shared_meshes = [
		_build_cone_mesh(),
		_build_water_barrier_mesh(true),
		_build_water_barrier_mesh(false),
		_build_bollard_mesh(),
		_build_drum_mesh(),
	]


static func _build_cone_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var orange := Color(0.85, 0.255, 0.032, 0.5)
	var silver := Color(0.71, 0.725, 0.72, 1.0)
	_shell(st, [
		[0.0, 0.186, 0.186], [0.009, 0.188, 0.188], [0.036, 0.182, 0.182],
		[0.048, 0.173, 0.173],
	], 0.037, RUBBER)
	# Rolled foot, two reflective sleeves and a turned-in, hollow neck.
	_round(st, 16, [
		[0.048, 0.16], [0.06, 0.16, orange], [0.072, 0.145, orange],
		[0.276, 0.112, orange], [0.28, 0.113, orange], [0.39, 0.095, silver],
		[0.393, 0.093, orange], [0.49, 0.077, orange], [0.59, 0.061, silver],
		[0.688, 0.042, orange], [0.715, 0.037, orange], [0.72, 0.036, orange],
		[0.72, 0.027, orange], [0.709, 0.024, orange],
		[0.656, 0.027, Color(0.33, 0.07, 0.018, 0.5)], [0.656, 0.0, RUBBER],
	])
	st.index()
	return st.commit()


static func _build_water_barrier_mesh(is_red: bool) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var body := Color(0.72, 0.067, 0.057, 0.5) if is_red else Color(0.65, 0.65, 0.618, 0.5)
	# Continuous bevels around the skirt, shoulder, recessed sign bed and top.
	_shell(st, [
		[0.0, 0.229, 0.73], [0.016, 0.238, 0.74], [0.132, 0.221, 0.74],
		[0.15, 0.216, 0.733], [0.345, 0.146, 0.717], [0.369, 0.14, 0.714],
		[0.578, 0.127, 0.705], [0.59, 0.118, 0.703], [0.751, 0.11, 0.694],
		[0.76, 0.117, 0.693], [0.819, 0.113, 0.688], [0.846, 0.108, 0.677],
		[0.86, 0.086, 0.66],
	], 0.032, body, BARRIER_FACE)
	_round(st, 12, [
		[0.86, 0.077], [0.868, 0.07, body], [0.868, 0.052, body],
		[0.876, 0.052, RUBBER], [0.876, 0.059, GRAPHITE],
		[0.89, 0.059, GRAPHITE], [0.895, 0.051, GRAPHITE], [0.895, 0.0, GRAPHITE],
	])
	st.index()
	return st.commit()


static func _build_bollard_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_round(st, 12, [
		[0.0, 0.0], [0.0, 0.115, RUBBER], [0.027, 0.112, RUBBER],
		[0.042, 0.105, RUBBER], [0.042, 0.068, RUBBER], [0.057, 0.06, GRAPHITE],
		[0.074, 0.06, GRAPHITE], [0.081, 0.054, GRAPHITE], [0.20, 0.054, AMBER],
		[0.32, 0.053, GRAPHITE], [0.44, 0.052, AMBER_TAPE], [0.56, 0.051, GRAPHITE],
		[0.69, 0.05, AMBER_TAPE], [0.754, 0.046, GRAPHITE], [0.773, 0.044, GRAPHITE],
		[0.78, 0.032, GRAPHITE], [0.78, 0.0, GRAPHITE],
	])
	var bolt := Color(0.37, 0.36, 0.34, 0.5)
	for i in 4:
		var offset := Vector3.RIGHT.rotated(Vector3.UP, PI * 0.5 * i) * 0.086
		_round(st, 6, [[0.042, 0.012], [0.051, 0.01, bolt], [0.051, 0.0, bolt]], offset)
	st.index()
	return st.commit()


static func _build_drum_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Recess the underside between contact rings, visible when the drum rolls.
	# The wrap sits between two raised hoops below the stepped lid.
	_round(st, 20, [
		[0.025, 0.0], [0.025, 0.091, GRAPHITE], [0.006, 0.103, RUBBER],
		[0.006, 0.12, RUBBER], [0.018, 0.13, GRAPHITE], [0.018, 0.22, GRAPHITE],
		[0.0, 0.234, RUBBER], [0.0, 0.275, RUBBER], [0.015, 0.289, RUBBER],
		[0.075, 0.287, RUBBER], [0.09, 0.274, RUBBER], [0.187, 0.272, AMBER],
		[0.20, 0.281, AMBER], [0.222, 0.281, AMBER], [0.235, 0.271, AMBER],
		[0.266, 0.271, GRAPHITE], [0.66, 0.253, AMBER_TAPE, DRUM_WRAP],
		[0.69, 0.253, GRAPHITE], [0.702, 0.262, AMBER], [0.722, 0.262, AMBER],
		[0.734, 0.251, AMBER], [0.765, 0.251, AMBER], [0.832, 0.248, AMBER_TAPE],
		[0.856, 0.248, AMBER], [0.871, 0.256, GRAPHITE], [0.897, 0.256, GRAPHITE],
		[0.908, 0.246, GRAPHITE], [0.908, 0.227, GRAPHITE], [0.895, 0.215, RUBBER],
		[0.895, 0.06, GRAPHITE], [0.921, 0.06, GRAPHITE], [0.925, 0.052, GRAPHITE],
		[0.925, 0.0, GRAPHITE],
	])
	st.index()
	return st.commit()


# Each row gives height, radius, then the finish of the span ending here.
# Traversing inwards or downwards also builds lids and hollow interiors.
static func _round(st: SurfaceTool, sides: int, profile: Array, offset := Vector3.ZERO) -> void:
	var ring := PackedVector3Array()
	for i in sides:
		var angle := TAU * i / sides
		ring.append(Vector3(cos(angle), 0.0, sin(angle)))
	ring.append(ring[0])
	for j in range(1, profile.size()):
		var lo: Array = profile[j - 1]
		var hi: Array = profile[j]
		var dy: float = hi[0] - lo[0]
		var dr: float = hi[1] - lo[1]
		st.set_color(hi[2])
		st.set_uv2(Vector2(hi[3] if hi.size() > 3 else PLAIN, 0.0))
		var corners := [0, 1, 2, 0, 2, 3]
		if lo[1] == 0.0:
			corners = [0, 2, 3]
		elif hi[1] == 0.0:
			corners = [0, 1, 2]
		for i in sides:
			for k in corners:
				var point := lo if k < 2 else hi
				var edge := i + 1 if k == 1 or k == 2 else i
				var p := ring[edge] * float(point[1]) + Vector3.UP * float(point[0])
				var n := (ring[edge] * dy - Vector3.UP * dr).normalized()
				st.set_normal(n)
				st.set_uv(Vector2(p.x, p.z) if dy == 0.0 else Vector2(float(edge) / sides, p.y))
				st.add_vertex(p + offset)


# Chamfered rectangular sections, specified as [height, half width, half length].
static func _shell(st: SurfaceTool, profile: Array, bevel: float, col: Color, pattern := PLAIN) -> void:
	var prev := PackedVector3Array()
	st.set_color(col)
	for j in profile.size():
		var y: float = profile[j][0]
		var x: float = profile[j][1]
		var z: float = profile[j][2]
		var ring := PackedVector3Array([
			Vector3(-x + bevel, y, -z), Vector3(x - bevel, y, -z),
			Vector3(x, y, -z + bevel), Vector3(x, y, z - bevel),
			Vector3(x - bevel, y, z), Vector3(-x + bevel, y, z),
			Vector3(-x, y, z - bevel), Vector3(-x, y, -z + bevel),
		])
		for i in 8:
			var b := (i + 1) % 8
			if j == 0 or j == profile.size() - 1:
				st.set_normal(Vector3.DOWN if j == 0 else Vector3.UP)
				st.set_uv2(Vector2.ZERO)
				for p: Vector3 in [Vector3(0, y, 0), ring[b if j == 0 else i], ring[i if j == 0 else b]]:
					st.set_uv(Vector2(p.x, p.z))
					st.add_vertex(p)
			if j > 0:
				var broad := i == 2 or i == 6
				st.set_uv2(Vector2(pattern if broad else PLAIN, 0.0))
				st.set_normal((ring[i] - prev[i]).cross(prev[b] - prev[i]).normalized())
				for p: Vector3 in [prev[i], prev[b], ring[b], prev[i], ring[b], ring[i]]:
					st.set_uv(Vector2(p.z if broad else p.x, p.y))
					st.add_vertex(p)
		prev = ring
