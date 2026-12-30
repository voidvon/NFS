extends Node

# The core lives for the page lifetime. A world owns only its pending HTTP
# requests and a bounded cache of raw bytes. JSON is parsed one cell at a time.
const INDEX := "res://resources/xiamen/xiamen_manifest.json"
const CORE := "user://map_xiamen.pck"
const MAX_PAGES := 16
const MAX_REQUESTS := 4
var _pages := {}
var _fetching := {}
var _retry_after := {}


static func _url(path: String) -> String:
	var document = JavaScriptBridge.get_interface("document")
	return str(JavaScriptBridge.create_object("URL", path, document.baseURI).href)


static func _mount(owner_node: Node) -> bool:
	var document = JavaScriptBridge.get_interface("document")
	var tag = document.querySelector("meta[name=xiamen-map]")
	var version := str(tag.content) if tag != null else ""
	var http := HTTPRequest.new()
	http.download_file = CORE
	http.timeout = 60.0
	owner_node.add_child(http)
	var ok := false
	if http.request(_url("map_xiamen.pck?v=" + version)) == OK:
		var result: Array = await http.request_completed
		ok = result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200
	http.queue_free()
	if not ok or (not version.is_empty() and not FileAccess.get_sha256(CORE).begins_with(version)):
		return false
	return ProjectSettings.load_resource_pack(CORE, false) and FileAccess.file_exists(INDEX)


static func ensure_core(owner_node: Node) -> bool:
	if not OS.has_feature("web") or FileAccess.file_exists(INDEX):
		return true
	for attempt in 2:
		LoadingOverlay.set_progress(0.43, "正在下载厦门岛地形和路网…" if attempt == 0 else "正在重试下载地图…")
		if await _mount(owner_node):
			return true
		await owner_node.get_tree().create_timer(0.6).timeout
	return false


static func return_on_error(owner_node: Node) -> void:
	LoadingOverlay.set_progress(0.95, "地图加载失败，请检查网络后重试。正在返回大厅…")
	await owner_node.get_tree().create_timer(2.0).timeout
	LoadingOverlay.hide_immediately()
	GameState.go_home()


func _fetch(path: String, raw_size: int) -> void:
	_fetching[path] = true
	var http := HTTPRequest.new()
	http.timeout = 10.0
	http.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(http)
	var raw := PackedByteArray()
	if http.request(_url(path)) == OK:
		var result: Array = await http.request_completed
		if result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200:
			var body: PackedByteArray = result[3]
			var hash := HashingContext.new()
			hash.start(HashingContext.HASH_SHA256)
			hash.update(body)
			if hash.finish().hex_encode().begins_with(path.get_file().get_basename()):
				raw = body.decompress(raw_size, FileAccess.COMPRESSION_DEFLATE)
	http.queue_free()
	_fetching.erase(path)
	if raw.size() != raw_size:
		_retry_after[path] = Time.get_ticks_msec() + 1500
		push_warning("Retrying Xiamen page: ", path)
		return
	_retry_after.erase(path)
	if _pages.size() >= MAX_PAGES:
		_pages.erase(_pages.keys()[0])
	_pages[path] = raw


func available(meta: Dictionary) -> bool:
	if not meta.has("page") or _pages.has(meta.page):
		return true
	if _fetching.size() < MAX_REQUESTS and not _fetching.has(meta.page) \
			and Time.get_ticks_msec() >= _retry_after.get(meta.page, 0):
		_fetch(meta.page, int(meta.page_bytes))
	return false


func prepare(cells: Array[Vector2i], index: Dictionary) -> bool:
	var until := Time.get_ticks_msec() + 25000
	while Time.get_ticks_msec() < until:
		var complete := true
		for cell in cells:
			if index.has(cell) and not available(index[cell]):
				complete = false
		if complete:
			return true
		await get_tree().process_frame
	return false


func read_cell(meta: Dictionary) -> Dictionary:
	var raw: PackedByteArray = _pages[meta.page]
	_pages.erase(meta.page)
	_pages[meta.page] = raw
	var start := int(meta.offset)
	return JSON.parse_string(raw.slice(start, start + int(meta.bytes)).get_string_from_utf8())
