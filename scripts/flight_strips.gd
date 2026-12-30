extends RefCounted

# Surveyed straight sections on the 1:1 network. Always leave the centre lane open.
const SITES := {
	"roam": [117, 1664, 2058],
	"stage_01": [46], "stage_02": [160], "stage_03": [192], "stage_04": [1606],
	"stage_05": [123], "stage_06": [1752], "stage_07": [192], "stage_08": [59, 3544],
}
const WIDTH := 4.6
const LENGTH := 28.0
const MATERIAL := preload("res://shaders/flight_strip.gdshader")
var gates: Array[Transform3D] = []


func build(track: HuandaoTrackBuilder) -> void:
	gates.clear()
	var key := str(track.stage_meta.get("id", "roam"))
	var mat := ShaderMaterial.new()
	mat.shader = MATERIAL
	for idx: int in SITES.get(key, []):
		if idx < 7 or idx + 20 >= track.samples.size():
			continue
		var right := track.get_sample_right(idx)
		var center := track.get_sample_pos(idx)
		var lane := minf(4.5, track.get_sample_half_width(idx) * 0.44)
		var clear := true
		for i in range(idx - 6, idx + 21):
			var offset := track.get_sample_pos(i) - center
			if absf(offset.dot(right)) > 2.0 or absf(offset.y) > 2.2 or track.get_sample_half_width(i) < 8.0 or track.samples[i].kind == "tunnel":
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
		for i in range(idx - 6, idx + 1):
			var s := track.get_sample_distance(i) - end_s + LENGTH
			if s < 0.0 and track.get_sample_distance(i + 1) < end_s - LENGTH:
				continue
			var pos := track.get_sample_pos(i) - gate.origin + Vector3.UP * 0.045
			for u in [0.0, 1.0]:
				mesh.set_uv(Vector2(u, s))
				mesh.add_vertex(pos + track.get_sample_right(i) * (lane + (u - 0.5) * WIDTH))
		strip.mesh = mesh.commit()
		strip.material_override = mat
		track.add_child(strip)


func approaching(pos: Vector3, heading: Vector3) -> bool:
	for gate in gates:
		var rel := pos - gate.origin
		var distance := rel.dot(gate.basis.z)
		if distance < 0.0 or distance > 68.0 or absf(rel.y) > 1.4:
			continue
		if absf(rel.dot(gate.basis.x)) < WIDTH * 0.65 and heading.dot(-gate.basis.z) > 0.94:
			return true
	return false


func crosses(pos: Vector3, motion: Vector3, heading: Vector3, flight_distance: float) -> bool:
	for gate in gates:
		var rel := pos - gate.origin
		if rel.length_squared() > 36.0 or absf(rel.y) > 0.42:
			continue
		var forward := -gate.basis.z
		var remaining := -rel.dot(forward)
		var travel := motion.dot(forward)
		if remaining < 0.0 or remaining >= travel or heading.dot(forward) < 0.96:
			continue
		var lateral := (rel + motion * (remaining / travel)).dot(gate.basis.x)
		# Reject a sideways cut that would land outside this straight.
		var landing := lateral + motion.normalized().dot(gate.basis.x) * flight_distance
		if absf(lateral) <= WIDTH * 0.5 and landing >= -7.0 and landing <= 2.8:
			return true
	return false
