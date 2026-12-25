class_name ProcTextures
extends RefCounted

static var _cache: Dictionary = {}


static func get_track_asphalt() -> ImageTexture:
	if _cache.has("track_asphalt"):
		return _cache["track_asphalt"] as ImageTexture
	var w := 256
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 104729
	for y in range(h):
		for x in range(w):
			var u := float(x) / float(w)
			var noise := rng.randf_range(-0.024, 0.024)
			var base := 0.14 + noise
			var col := Color(base, base + 0.005, base + 0.015, 1.0)
			# Solid edge white lines
			if (u > 0.035 and u < 0.055) or (u > 0.945 and u < 0.965):
				col = Color(0.86, 0.88, 0.92, 1.0)
			# Subtle tire wear bands
			elif (u > 0.20 and u < 0.36) or (u > 0.64 and u < 0.80):
				col = col.darkened(0.08)
			# Center dashed line
			if u > 0.492 and u < 0.508 and (y % 64) < 34:
				col = Color(0.95, 0.78, 0.24, 1.0)
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["track_asphalt"] = tex
	return tex


static func get_city_asphalt() -> ImageTexture:
	if _cache.has("city_asphalt"):
		return _cache["city_asphalt"] as ImageTexture
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261
	for y in range(size):
		for x in range(size):
			var n := rng.randf_range(-0.022, 0.022)
			var v := 0.15 + n
			img.set_pixel(x, y, Color(v, v + 0.005, v + 0.014, 1.0))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["city_asphalt"] = tex
	return tex


static func get_curb_stripe() -> ImageTexture:
	if _cache.has("curb_stripe"):
		return _cache["curb_stripe"] as ImageTexture
	var w := 64
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in range(h):
		var is_red := (y / 32) % 2 == 0
		var col := Color(0.86, 0.18, 0.16, 1.0) if is_red else Color(0.93, 0.94, 0.96, 1.0)
		for x in range(w):
			img.set_pixel(x, y, col)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["curb_stripe"] = tex
	return tex


static func get_checkered() -> ImageTexture:
	if _cache.has("checkered"):
		return _cache["checkered"] as ImageTexture
	var w := 256
	var h := 64
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var cell := 16
	for y in range(h):
		for x in range(w):
			var white := ((x / cell) + (y / cell)) % 2 == 0
			var c := Color(0.94, 0.96, 0.98, 1.0) if white else Color(0.08, 0.09, 0.12, 1.0)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["checkered"] = tex
	return tex


static func get_hangar_floor() -> ImageTexture:
	if _cache.has("hangar_floor"):
		return _cache["hangar_floor"] as ImageTexture
	var size := 256
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for y in range(size):
		for x in range(size):
			var n := rng.randf_range(-0.008, 0.008)
			var base := Color(0.075 + n, 0.088 + n, 0.118 + n, 1.0)
			if x < 2 or y < 2 or (x >= 127 and x <= 128) or (y >= 127 and y <= 128):
				base = Color(0.14, 0.18, 0.25, 1.0)
			img.set_pixel(x, y, base)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["hangar_floor"] = tex
	return tex


static func get_grass() -> ImageTexture:
	if _cache.has("grass"):
		return _cache["grass"] as ImageTexture
	var size := 128
	var img := Image.create(size, size, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7771
	for y in range(size):
		for x in range(size):
			var n := rng.randf_range(-0.035, 0.035)
			img.set_pixel(
				x,
				y,
				Color(
					clampf(0.17 + n * 0.6, 0.0, 1.0),
					clampf(0.32 + n, 0.0, 1.0),
					clampf(0.18 + n * 0.5, 0.0, 1.0),
					1.0
				)
			)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache["grass"] = tex
	return tex


static func get_building_facade(palette_idx: int) -> ImageTexture:
	var key := "facade_%d" % palette_idx
	if _cache.has(key):
		return _cache[key] as ImageTexture

	var palettes: Array[Dictionary] = [
		{
			"wall": Color(0.16, 0.20, 0.27, 1.0),
			"dark": Color(0.09, 0.12, 0.18, 1.0),
			"lit_a": Color(0.95, 0.80, 0.56, 1.0),
			"lit_b": Color(0.55, 0.78, 0.98, 1.0),
		},
		{
			"wall": Color(0.22, 0.24, 0.29, 1.0),
			"dark": Color(0.11, 0.13, 0.17, 1.0),
			"lit_a": Color(0.98, 0.84, 0.62, 1.0),
			"lit_b": Color(0.74, 0.86, 0.96, 1.0),
		},
		{
			"wall": Color(0.14, 0.18, 0.24, 1.0),
			"dark": Color(0.08, 0.11, 0.16, 1.0),
			"lit_a": Color(0.45, 0.86, 0.96, 1.0),
			"lit_b": Color(0.98, 0.76, 0.45, 1.0),
		},
		{
			"wall": Color(0.30, 0.27, 0.25, 1.0),
			"dark": Color(0.16, 0.15, 0.15, 1.0),
			"lit_a": Color(0.98, 0.88, 0.68, 1.0),
			"lit_b": Color(0.90, 0.74, 0.55, 1.0),
		},
	]
	var pal: Dictionary = palettes[posmod(palette_idx, palettes.size())]
	var w := 128
	var h := 256
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001 + palette_idx * 313

	img.fill(pal["wall"] as Color)
	var cols := 8
	var rows := 16
	var cw := w / cols
	var ch := h / rows
	for r in range(rows):
		for c in range(cols):
			var roll := rng.randf()
			var wc: Color = pal["dark"] as Color
			if roll > 0.72:
				wc = pal["lit_a"] as Color
			elif roll > 0.54:
				wc = pal["lit_b"] as Color
			elif roll > 0.35:
				wc = (pal["dark"] as Color).lightened(0.14)
			for py in range(r * ch + 3, (r + 1) * ch - 3):
				for px in range(c * cw + 2, (c + 1) * cw - 2):
					img.set_pixel(px, py, wc)
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex
