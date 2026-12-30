extends RefCounted
## One lining mesh and one collision shape per streamed cell. Coordinates in
## UV are metres along and up the wall. UV2 selects wall, vault or portal.

const ROOF := 5.8
const NOSE := 36.0
const SPRING := 3.65
const ARCH := [Vector2(.92, 4.68), Vector2(.64, 5.46), Vector2(.32, 5.8), Vector2(0, 5.8)]
var _mesh := SurfaceTool.new()
var _solid := PackedVector3Array()


func _init() -> void:
	_mesh.begin(Mesh.PRIMITIVE_TRIANGLES)


func _panel(a: Vector3, b: Vector3, c: Vector3, d: Vector3, u: float, end: float,
		v: float, top: float, kind: float, half: float) -> void:
	_mesh.set_uv2(Vector2(kind, half))
	var corners := [a, b, c, d]
	for p in [0, 1, 2, 0, 2, 3]:
		_mesh.set_uv(Vector2(end if p == 1 or p == 2 else u, top if p >= 2 else v))
		_mesh.add_vertex(corners[p])


func _collision(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	_solid.append_array(PackedVector3Array([a, b, c, a, c, d]))


func append(road: Dictionary, pts: PackedVector2Array, ys: PackedFloat32Array,
		offsets: PackedVector2Array, y_base: float) -> void:
	var half := float(road.width) * 0.5
	var s := float(road.station)
	var clips: Dictionary = road.get("wall_ends", {})
	var boundary := int(road.get("boundary", 0))
	# A portal ending at the centre of a crossing street has open
	# pavement before the arch. Keep the lining and collider together.
	var inset: Array = road.get("portal_inset", [0, 0])
	var first := int(inset[0])
	var last := pts.size() - 2 - int(inset[1])
	var up := Vector3.UP
	for i in pts.size() - 1:
		if i < first or i > last:
			s += pts[i].distance_to(pts[i+1])
			continue
		var a := Vector3(pts[i].x, ys[i] + y_base, pts[i].y)
		var b := Vector3(pts[i+1].x, ys[i+1] + y_base, pts[i+1].y)
		var ra := Vector3(offsets[i].x, 0, offsets[i].y)
		var rb := Vector3(offsets[i+1].x, 0, offsets[i+1].y)
		var flags := int(road.lining[i])
		var end := s + pts[i].distance_to(pts[i+1])
		var trimmed: Array = clips.get(str(i), [])
		var ca := a + up * ROOF
		var cb := b + up * ROOF
		_collision(ca-ra, cb-rb, cb+rb, ca+ra)
		# The flat centre continues across the open throat of a slip road.
		for side: int in [-1, 1]:
			var x := ra * side
			var z := rb * side
			var bit := 1 if side < 0 else 2
			if not (flags & bit):
				_panel(ca, cb, cb+z, ca+x, s, end, 0.0, half, 1, half)
				for interval: Array in trimmed:
					if int(interval[0]) != bit:
						continue
					var lo := float(interval[1])
					var hi := float(interval[2])
					var u := (a+x).lerp(b+z, lo)
					var v := (a+x).lerp(b+z, hi)
					_collision(u-up*.25, v-up*.25, v+up*ROOF, u+up*ROOF)
					_panel(u-up*.25, v-up*.25, v+up*ROOF, u+up*ROOF, lerpf(s,end,lo), lerpf(s,end,hi), -.25, ROOF, 0, half)
				continue
			var l := a+x
			var r := b+z
			_collision(l-up*0.25, r-up*0.25, cb+z, ca+x)
			_panel(l-up*0.25, r-up*0.25, r+up*SPRING, l+up*SPRING, s, end, -0.25, SPRING, 0, half)
			var last_l := l + up*SPRING
			var last_r := r + up*SPRING
			var last_w := half
			# Close the haunch above the arch. At merges it meets the flat soffit.
			_panel(last_l, last_r, cb+z, ca+x, s, end, SPRING, ROOF, 3, half)
			# A portal can protrude from the hillside. Give it a concrete outside
			# face, including the apron below the road, on both sides of the tube.
			if (i < 12 and (int(road.portals) & 1)) or (i >= pts.size()-13 and (int(road.portals) & 2)):
				var outer_a := l + x.normalized()*.075
				var outer_b := r + z.normalized()*.075
				_panel(outer_a-up*2., outer_b-up*2., outer_b+up*ROOF, outer_a+up*ROOF, s, end, -2., ROOF, 4, half)
			_panel(ca+up*.03, cb+up*.03, cb+z+up*.03, ca+x+up*.03, s, end, 0., half, 3, half)
			for arc: Vector2 in ARCH:
				var next_l := a + up*arc.y + x*arc.x
				var next_r := b + up*arc.y + z*arc.x
				_panel(last_l, last_r, next_r, next_l, s, end, last_w, arc.x*half, 1, half)
				last_w = arc.x*half
				last_l = next_l
				last_r = next_r
		if i == first and int(road.portals) & 1:
			_portal(a, ra, half, (a-b).normalized())
		if i == last and int(road.portals) & 2:
			_portal(b, rb, half, (b-a).normalized())
		if i == 0 and boundary & 1:
			_boundary(a, ra, (a-b).normalized(), half)
		if i == pts.size()-2 and boundary & 2:
			_boundary(b, rb, (b-a).normalized(), half)
		s = end


func _divider_face(a: Vector3, b: Vector3, height: float, kind: float) -> void:
	var bottom := Vector3.DOWN*.2
	var up := Vector3.UP*height
	var half := a.distance_to(b)*.5
	_collision(a+bottom, b+bottom, b+up, a+up)
	_panel(a+bottom, b+bottom, b+up, a+up, -half, half, -.2, height, kind, half)


func _splitter(sections: Array, left: PackedVector3Array, right: PackedVector3Array,
		start: int, step: int) -> void:
	# Taper the rock between the two bores to a conspicuous, solid nose.
	# Follow the road grade and curvature all the way to the tip.
	var i := start
	var l := left[i]
	var r := right[i]
	var up := Vector3.UP*ROOF
	var down := Vector3.DOWN*.2
	var distance := 0.0
	while distance < NOSE:
		var j := i+step
		var ds := absf(float(sections[j][0])-float(sections[i][0]))
		var end := minf(NOSE, distance+ds)
		var t := (end-distance)/ds
		var a := left[i].lerp(left[j], t)
		var b := right[i].lerp(right[j], t)
		var inset := .5*maxf(0., 1.-1.65/a.distance_to(b))*end/NOSE
		var nl := a.lerp(b, inset)
		var nr := b.lerp(a, inset)
		_panel(l+down, nl+down, nl+up, l+up, distance, end, -.2, ROOF, 8, 1.)
		_panel(r+down, nr+down, nr+up, r+up, distance, end, -.2, ROOF, 8, 1.)
		_collision(l+down, nl+down, nl+up, l+up)
		_collision(r+down, nr+down, nr+up, r+up)
		i = j
		l = nl
		r = nr
		distance = end
	_divider_face(l, r, ROOF, 6)


func append_median(strip: Dictionary, left: PackedVector3Array, right: PackedVector3Array) -> void:
	var sections: Array = strip.sections
	var last := sections.size()-1
	if strip.tunnel:
		var up := Vector3.UP*ROOF
		for i in last:
			var j := i+1
			var a := left[i]+up
			var b := left[j]+up
			var c := right[j]+up
			var d := right[i]+up
			var width := .5*(a.distance_to(d)+b.distance_to(c))
			_panel(a, b, c, d, sections[i][0], sections[j][0], 0., 1., 7, width)
			_collision(a, b, c, d)
	for side in 2:
		var k := 0 if side == 0 else last
		if not is_equal_approx(float(sections[k][0]), 0. if side == 0 else float(strip.length)):
			continue
		match int(strip.ends[side]):
			1: # Full headwall between the two portals, flush with the mouths.
				_divider_face(left[k], right[k], 6.66, 6)
			3:
				_splitter(sections, left, right, k, 1 if side == 0 else -1)


func _boundary(center: Vector3, offset: Vector3, outward: Vector3, half: float) -> void:
	# Short runout past the final island ramp. Both directions of Haicang
	# continue offshore beyond the playable map. Keep the gore itself clear.
	var run := outward * 10.0
	var left := center-offset
	var right := center+offset
	var up := Vector3.UP * ROOF
	_panel(left, right, right+run, left+run, -half, half, 0, 10, 4, half)
	_panel(left+up, right+up, right+up+run, left+up+run, -half, half, 0, 10, 4, half)
	_collision(left, right, right+run, left+run)
	for edge: Vector3 in [left, right]:
		_panel(edge, edge+run, edge+run+up, edge+up, 0, 10, 0, ROOF, 0, half)
		_collision(edge, edge+run, edge+run+up, edge+up)
	_panel(left+run, right+run, right+run+up, left+run+up, -half, half, 0, ROOF, 5, half)
	_collision(left+run, right+run, right+run+up, left+run+up)


func _portal(center: Vector3, offset: Vector3, half: float, outward: Vector3) -> void:
	# Solid spandrels between the arched lining and the rectangular headwall.
	var rim := center + outward*0.08
	for side: int in [-1, 1]:
		var axis := offset * side
		var outer := axis + axis.normalized()*.62
		var a := rim + axis
		var b := rim + outer
		_panel(a, b, b+Vector3.UP*6.66, a+Vector3.UP*6.66, 0, .62, 0, 6.66, 2, half)
		_panel(b, b-outward*1.2, b-outward*1.2+Vector3.UP*6.66, b+Vector3.UP*6.66, 0, 1.2, 0, 6.66, 3, half)
		var prev := Vector2(1, SPRING)
		for arc: Vector2 in ARCH:
			var x := rim + axis*prev.x
			var y := rim + axis*arc.x
			_panel(x+Vector3.UP*prev.y, y+Vector3.UP*arc.y, y+Vector3.UP*5.81, x+Vector3.UP*5.81,
					prev.x*half, arc.x*half, 3.65, 5.81, 3, half)
			prev = arc
		_panel(rim+Vector3.UP*5.81, b+Vector3.UP*5.81, b+Vector3.UP*6.66, rim+Vector3.UP*6.66,
				0, half+.62, 5.81, 6.66, 3, half)
		_panel(rim+Vector3.UP*6.66, b+Vector3.UP*6.66, b+Vector3.UP*6.66-outward*1.2,
				rim+Vector3.UP*6.66-outward*1.2, 0, half+.62, 0, 1.2, 3, half)


func finish(parent: Node3D, material: Material, wall_layer: int) -> void:
	if _solid.is_empty():
		return
	_mesh.index()
	var instance := MeshInstance3D.new()
	instance.name = "TunnelLining"
	instance.mesh = _mesh.commit()
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(instance)
	var shape := ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(_solid)
	var body := StaticBody3D.new()
	body.name = "TunnelWalls"
	body.collision_layer |= wall_layer
	body.set_meta("surface_type", "wall")
	var collider := CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	parent.add_child(body)
