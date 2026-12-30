extends RefCounted

## Surveyed straights on the half-scale map. A changed route must be checked
## again before placing a strip, even if the same index is still in range.
# Each pair gives the takeoff sample and expected route sample count.
const SITES := {
	"roam": Vector2i(99, 1228),
	"stage_01": Vector2i(96, 771),
	"stage_02": Vector2i(315, 806),
	"stage_03": Vector2i(96, 797),
	"stage_04": Vector2i(693, 1073),
	"stage_06": Vector2i(985, 1106),
	"stage_08": Vector2i(1960, 2036),
}
const LANE := 4.5
const WIDTH := 4.0
const LENGTH := 28.0
const STRIP := preload("res://shaders/flight_strip.gdshader")
var gates: Array[Transform3D] = []
var material: ShaderMaterial


func build(track: HuandaoTrackBuilder) -> void:
	gates.clear()
	material = null
	var site: Vector2i = SITES.get(track.stage_meta.get("id", "roam"), Vector2i.ZERO)
	var idx := site.x
	if track.samples.size() != site.y or idx < 6 or idx + 20 >= site.y:
		return
	var line := track.get_sample_distance(idx)
	var right := track.get_sample_right(idx)
	var center := track.get_sample_pos(idx)
	for i in range(idx - 6, idx + 21):
		var delta := track.get_sample_pos(i) - center
		if absf(delta.dot(right)) > 2.0 or absf(delta.y) > 2.2 or track.get_sample_half_width(i) < 8.0 \
				or track.samples[i].kind in ["tunnel", "ramp"] or track.has_roadblock(i, 1):
			return
	if track.obstacles != null:
		for zone in track.obstacles.taper_zones:
			if zone.side == 1 and zone.s_min < line + 85.0 and zone.s_max > line - LENGTH:
				return
	var gate := Transform3D(Basis.looking_at(track.get_sample_fwd(idx)), center + right * LANE)
	gates.append(gate)

	# No collider. Both the final painted edge and the crossing test use gate.
	var mesh := SurfaceTool.new()
	mesh.begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for i in range(idx - 6, idx + 1):
		var s := track.get_sample_distance(i) - line + LENGTH
		if s < 0.0 and track.get_sample_distance(i + 1) < line - LENGTH:
			continue
		var pos := track.get_sample_pos(i) - gate.origin + Vector3.UP * 0.045
		for u in [0.0, 1.0]:
			mesh.set_uv(Vector2(u, s))
			mesh.add_vertex(pos + track.get_sample_right(i) * (LANE + (u - 0.5) * WIDTH))
	material = ShaderMaterial.new()
	material.shader = STRIP
	var strip := MeshInstance3D.new()
	strip.name = "FlightStrip%d" % idx
	strip.position = gate.origin
	strip.mesh = mesh.commit()
	strip.material_override = material
	strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	strip.visibility_range_end = 240.0
	track.add_child(strip)


func approach(pos: Vector3, heading: Vector3, armed: int) -> int:
	for i in gates.size():
		var gate := gates[i]
		var local := gate.inverse() * pos
		if local.z < 0.0 or local.z > 65.0 or absf(local.y) > 0.45:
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
	return absf(x) <= WIDTH * 0.5 and absf(LANE + landing) <= 7.0
