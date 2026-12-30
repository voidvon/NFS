extends SceneTree

# Keep the Godot filesystem paths intact. Group adjacent 500 m cells for
# transport only, so each cell can still be parsed and retired independently.
const SOURCE := "res://resources/xiamen/"
const TARGET := "res://build/web/"
const MANIFEST := "xiamen_manifest.json"
const GROUP_SIDE := 3

func _initialize() -> void:
	quit(_pack())


func _pack() -> int:
	var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SOURCE + MANIFEST))
	var groups := {}
	for entry in manifest.chunks:
		var cell := Vector2i(int(entry.cx), int(entry.cz))
		var key := (Vector2(cell) / GROUP_SIDE).floor()
		if not groups.has(key):
			groups[key] = []
		groups[key].append(entry)
	var packed_size := 0
	for entries in groups.values():
		var raw := PackedByteArray()
		for entry in entries:
			var chunk := FileAccess.get_file_as_bytes(entry.file)
			if chunk.is_empty() or chunk.size() != int(entry.bytes):
				push_error("Stale or missing Xiamen chunk: ", entry.file)
				return 1
			entry.offset = raw.size()
			raw.append_array(chunk)
		var compressed := raw.compress(FileAccess.COMPRESSION_DEFLATE)
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(compressed)
		var name := "map_xiamen/chunks/" + hash.finish().hex_encode().left(24) + ".bin"
		var out := FileAccess.open(TARGET + name, FileAccess.WRITE)
		if out == null or compressed.is_empty() or not out.store_buffer(compressed):
			return 1
		out.close()
		packed_size += compressed.size()
		for entry in entries:
			entry.page = name
			entry.page_bytes = raw.size()
	var index := "res://build/web_manifest.json"
	var file := FileAccess.open(index, FileAccess.WRITE)
	if file == null or not file.store_string(JSON.stringify(manifest)):
		return 1
	file.close()
	var pack := PCKPacker.new()
	if pack.pck_start(TARGET + "map_xiamen.pck") != OK:
		return 1
	for name in DirAccess.get_files_at(SOURCE):
		if name == "env_textures_manifest.json" or name.get_extension() not in ["json", "bin"]:
			continue
		var path := SOURCE + name
		if pack.add_file(path, index if name == MANIFEST else path) != OK:
			push_error("Cannot pack ", path)
			return 1
	if pack.flush() != OK:
		return 1
	print("Web map: ", manifest.chunks.size(), " cells, ", groups.size(), " pages, ", packed_size, " bytes")
	return 0
