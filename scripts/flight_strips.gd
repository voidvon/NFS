extends RefCounted

# Surveyed straight sections on the 1:1 network. Always leave the centre lane open.
const SITES := {
	"roam": [117, 1664, 2058],
	"stage_01": [46], "stage_02": [138], "stage_03": [192], "stage_04": [1606],
	"stage_05": [123], "stage_06": [1752], "stage_07": [104], "stage_08": [59, 3544],
}
const SAMPLE_COUNTS := {
	"roam": 2454,
	"stage_01": 1535, "stage_02": 1622, "stage_03": 1575, "stage_04": 2134,
	"stage_05": 1762, "stage_06": 2237, "stage_07": 2328, "stage_08": 4147,
}
const WIDTH := 4.0
const LENGTH := 28.0
const MATERIAL := preload("res://shaders/flight_strip.gdshader")
var gates: Array[Transform3D] = []
var material: ShaderMaterial
var _lines := PackedFloat32Array()
var _lanes := PackedFloat32Array()
var _approach_grades := PackedFloat32Array()


# Reserve the right-hand approach and landing before placing road works.
func overlaps_taper(start: float, end: float) -> bool:
	for line in _lines:
		if start < line + 85.0 and end > line - LENGTH:
			return true
	return false


func build(track: HuandaoTrackBuilder) -> void:
	gates.clear()
	_lines.clear()
	_lanes.clear()
	_approach_grades.clear()
	material = null
	var key := str(track.stage_meta.get("id", "roam"))
	if track.samples.size() != SAMPLE_COUNTS.get(key, -1):
		return
	for idx: int in SITES.get(key, []):
		if idx < 7 or idx + 20 >= track.samples.size():
			continue
		var right := track.get_sample_right(idx)
		var center := track.get_sample_pos(idx)
		var lane := minf(4.5, track.get_sample_half_width(idx) * 0.44)
		var clear := true
		for i in range(idx - 6, idx + 21):
			var offset := track.get_sample_pos(i) - center
			if absf(offset.dot(right)) > 2.0 or absf(offset.y) > 2.2 or track.get_sample_half_width(i) < 8.0 \
					or track.samples[i].kind in ["tunnel", "ramp"] or track.has_roadblock(i, 1):
				clear = false
				break
		if not clear:
			continue
		var gate := Transform3D(Basis.looking_at(track.get_sample_fwd(idx)), center + right * lane)
		gates.append(gate)
		var strip := MeshInstance3D.new()
		strip.name = "FlightStrip%d" % idx
		strip.position = gate.origin
		strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		strip.visibility_range_end = 255.0
		var mesh := SurfaceTool.new()
		mesh.begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
		var end_s := track.get_sample_distance(idx)
		_lines.append(end_s)
		_lanes.append(lane)
		# Measure approach height along the road. The S08 entry is half a
		# metre above its takeoff line, despite being on the same deck.
		var entry := track.get_sample_pos(idx - 6)
		_approach_grades.append((entry.y - center.y) / (end_s - track.get_sample_distance(idx - 6)))
		for i in range(idx - 6, idx + 1):
			var s := track.get_sample_distance(i) - end_s + LENGTH
			if s < 0.0 and track.get_sample_distance(i + 1) < end_s - LENGTH:
				continue
			var pos := track.get_sample_pos(i) - gate.origin + Vector3.UP * 0.045
			for u in [0.0, 1.0]:
				mesh.set_uv(Vector2(u, s))
				mesh.add_vertex(pos + track.get_sample_right(i) * (lane + (u - 0.5) * WIDTH))
		strip.mesh = mesh.commit()
		if material == null:
			material = ShaderMaterial.new()
			material.shader = MATERIAL
		strip.material_override = material
		track.add_child(strip)


func approach(pos: Vector3, heading: Vector3, armed: int) -> int:
	for i in gates.size():
		var gate := gates[i]
		var local := gate.inverse() * pos
		if local.z < 0.0 or local.z > 65.0 or absf(local.y - _approach_grades[i] * local.z) > 0.45:
			continue
		# Enter from the upstream end. Resetting inside or cutting across
		# the last arrow cannot arm a launch.
		if local.z < LENGTH and armed != i:
			continue
		if absf(local.x) <= WIDTH * 0.5 and heading.dot(-gate.basis.z) > 0.97:
			return i
	return -1


func crosses(index: int, pos: Vector3, motion: Vector3, distance: float) -> bool:
	var gate := gates[index]
	var local := gate.inverse() * pos
	var delta := gate.basis.inverse() * motion
	if local.z < 0.0 or local.z >= -delta.z or absf(local.y) > 0.20:
		return false
	var x := local.x + delta.x * (local.z / -delta.z)
	var landing := x + delta.normalized().x * distance
	return absf(x) <= WIDTH * 0.5 and absf(_lanes[index] + landing) <= 7.0
