class_name RacingHud
extends Control

signal pause_pressed

const REF_W: float = 1344.0
const REF_H: float = 756.0
const NITRO_SEGMENTS: int = 4

const HUD_FONT_PATH: String = "res://resources/hud_numeric_font.tres"

# Visibility mode flags (strictly controlled per game mode)
var show_rank: bool = false:
	set(v):
		if show_rank != v:
			show_rank = v
			_layout_children()
			queue_redraw()

var show_countdown: bool = false:
	set(v):
		if show_countdown != v:
			show_countdown = v
			queue_redraw()

var show_progress: bool = false:
	set(v):
		if show_progress != v:
			show_progress = v
			queue_redraw()

# Live telemetry state
var speed_kmh: int = 0
var nitro_ratio: float = 0.0
var is_boosting: bool = false
var rank_current: int = 1
var rank_total: int = 4
var lap_current: int = 1
var lap_total: int = 1
var countdown_seconds: float = 0.0
var race_progress: float = 0.0
var race_finished: bool = false
var area_name: String = "环岛干道"
var time_label: String = ""

var minimap: HudMinimap = null

var _hud_font: Font = null
var _pause_btn: Button = null
var _pause_hovered: bool = false
var _pause_down: bool = false
var _pulse_time: float = 0.0
var _boost_alpha := 0.0
var _start_seconds := -1.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_font = load(HUD_FONT_PATH) as Font
	if _hud_font == null:
		_hud_font = ThemeDB.fallback_font

	minimap = HudMinimap.new()
	minimap.name = "FloatingMinimap"
	minimap.floating_hud_mode = true
	minimap.radar_radius = HudMinimap.DEFAULT_FLOATING_RADAR_RADIUS
	add_child(minimap)

	_pause_btn = Button.new()
	_pause_btn.name = "PauseIconBtn"
	_pause_btn.flat = true
	_pause_btn.focus_mode = Control.FOCUS_NONE
	_pause_btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_pause_btn.tooltip_text = "暂停菜单 (Esc)"
	var empty_sb := StyleBoxEmpty.new()
	_pause_btn.add_theme_stylebox_override("normal", empty_sb)
	_pause_btn.add_theme_stylebox_override("hover", empty_sb)
	_pause_btn.add_theme_stylebox_override("pressed", empty_sb)
	_pause_btn.add_theme_stylebox_override("focus", empty_sb)
	_pause_btn.pressed.connect(func() -> void: pause_pressed.emit())
	_pause_btn.mouse_entered.connect(func() -> void: _pause_hovered = true; queue_redraw())
	_pause_btn.mouse_exited.connect(func() -> void: _pause_hovered = false; _pause_down = false; queue_redraw())
	_pause_btn.button_down.connect(func() -> void: _pause_down = true; queue_redraw())
	_pause_btn.button_up.connect(func() -> void: _pause_down = false; queue_redraw())
	add_child(_pause_btn)

	_layout_children()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout_children()
		queue_redraw()


func _ui_scale() -> float:
	if size.x <= 1.0 or size.y <= 1.0:
		return 1.0
	return clampf(minf(size.x / REF_W, size.y / REF_H), 0.55, 2.2)


func _minimap_top_y(s: float) -> float:
	return (198.0 if show_rank else 26.0) * s


func _layout_children() -> void:
	var s := _ui_scale()
	if minimap != null:
		# Race: sits below rank/lap strip (~198*s). Non-race (Free Roam): shifts cleanly up to top-left (~26*s).
		var map_sz := 246.0 * s
		minimap.position = Vector2(45.0 * s, _minimap_top_y(s))
		minimap.size = Vector2(map_sz, map_sz)
	if _pause_btn != null:
		var hit := 48.0 * s
		_pause_btn.position = Vector2(size.x - 62.0 * s, 12.0 * s)
		_pause_btn.size = Vector2(hit, hit)


func configure_mode(
	p_show_rank: bool,
	p_show_countdown: bool,
	p_show_progress: bool = false
) -> void:
	show_rank = p_show_rank
	show_countdown = p_show_countdown
	show_progress = p_show_progress and not p_show_countdown
	_layout_children()
	queue_redraw()


func set_time_label(p_time_label: String) -> void:
	if p_time_label != time_label:
		time_label = p_time_label
		queue_redraw()


func update_telemetry(
	p_speed_kmh: float,
	p_nitro_ratio: float,
	p_is_boosting: bool = false,
	p_area_name: String = ""
) -> void:
	var dirty := false
	var kmh_i := maxi(int(roundf(p_speed_kmh)), 0)
	if kmh_i != speed_kmh:
		speed_kmh = kmh_i
		dirty = true
	var nr := clampf(p_nitro_ratio, 0.0, 1.0)
	if absf(nr - nitro_ratio) > 0.0015:
		nitro_ratio = nr
		dirty = true
	if p_is_boosting != is_boosting:
		is_boosting = p_is_boosting
		dirty = true
	if not p_area_name.is_empty() and p_area_name != area_name:
		area_name = p_area_name
		dirty = true
	if dirty:
		queue_redraw()


func update_race_info(p_rank: int, p_total: int, p_lap: int = 1, p_total_laps: int = 1) -> void:
	var dirty := false
	if p_rank != rank_current or p_total != rank_total or p_lap != lap_current or p_total_laps != lap_total:
		rank_current = maxi(p_rank, 1)
		rank_total = maxi(p_total, 1)
		lap_current = maxi(p_lap, 1)
		lap_total = maxi(p_total_laps, 1)
		dirty = true
	if dirty and show_rank:
		queue_redraw()


func update_countdown(p_seconds: float) -> void:
	var clamped := maxf(p_seconds, 0.0)
	if absf(clamped - countdown_seconds) > 0.005:
		countdown_seconds = clamped
		if show_countdown:
			queue_redraw()


func update_progress(p_ratio: float, p_finished: bool = false) -> void:
	var clamped := 1.0 if p_finished else clampf(p_ratio, 0.0, 1.0)
	if absf(clamped - race_progress) > 0.0008 or p_finished != race_finished:
		race_progress = clamped
		race_finished = p_finished
		if show_progress:
			queue_redraw()


func _process(delta: float) -> void:
	if is_boosting or _boost_alpha > 0.0:
		_boost_alpha = move_toward(_boost_alpha, 1.0 if is_boosting else 0.0, delta * (12.0 if is_boosting else 5.0))
		_pulse_time = _pulse_time + delta * 9.0 if _boost_alpha > 0.0 else 0.0
		queue_redraw()


func update_start_lights(seconds: float) -> void:
	_start_seconds = seconds
	queue_redraw()


func _draw_start_lights(s: float) -> void:
	var go := _start_seconds <= 0.0
	var digit := ceili(_start_seconds)
	var age := -_start_seconds if go else digit - _start_seconds
	var kick := exp(-11.0 * age)
	var opacity := 1.0 - smoothstep(0.38, 0.8, age) if go else 1.0 - smoothstep(0.78, 1.0, age)
	var ink := Color(0.025, 0.055, 0.11, opacity * 0.88)
	var signal_color := Color(0.18, 1.0, 0.88, opacity) if go else Color(1.0, 0.24, 0.07, opacity)
	var text := "GO!" if go else str(digit)
	var origin := Vector2(size.x * 0.5, size.y * 0.32 - (age * 38.0 * s if go else 0.0))
	var zoom := s * (1.0 + 0.38 * kick + (0.32 * age if go else 0.0))
	draw_set_transform(origin, 0.0, Vector2.ONE * zoom)
	var font := get_theme_default_font()
	var font_size := 122 if go else 144
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var baseline := Vector2(-width * 0.5, font_size * 0.32)
	draw_string_outline(font, baseline + Vector2(0, 2), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 11, ink)
	draw_string(font, baseline + Vector2(0, 4), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, signal_color)
	draw_string(font, baseline, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(Color.WHITE, opacity))
	draw_set_transform(origin, 0.0, Vector2.ONE * s)
	var spread := 124.0 + age * 160.0 if go else 70.0 + kick * 52.0
	for dir: float in [-1.0, 1.0]:
		var a := Vector2(dir * spread, 0.0)
		var b := a + Vector2(dir * 135.0, 0.0)
		draw_polygon(PackedVector2Array([a, a + Vector2.DOWN * 4.0, b + Vector2.DOWN, b]),
			PackedColorArray([signal_color, signal_color, Color(signal_color, 0.0), Color(signal_color, 0.0)]))
		for i in range(3):
			var v := a + Vector2(dir * (5.0 + 10.0 * i), 0)
			draw_line(v + Vector2(-4,-9), v + Vector2(4,9), ink, 7.0, true)
			draw_line(v + Vector2(-4,-9), v + Vector2(4,9), Color(Color.WHITE, opacity), 4.0, true)
	if not go:
		for i in range(3):
			var rect := Rect2(-57.0 + i * 39.0, 65.0, 36.0, 7.0)
			draw_rect(rect.grow(2.0), ink)
			if i <= 3 - digit:
				draw_rect(rect, signal_color)
	draw_set_transform(Vector2.ZERO)


func _draw_boost_edges(s: float) -> void:
	var center := size * Vector2(0.5, 0.40)
	var fade := Color(0.04, 0.47, 1.0, 0.0)
	var speed := clampf(speed_kmh / 220.0, 0.0, 1.0)
	for dir: float in [-1.0, 1.0]:
		var edge := Vector2(center.x * (1.0 + dir), 0)
		var inner := edge - Vector2(size.x * 0.19 * dir, 0.0)
		var bottom := Vector2.DOWN * size.y
		var tint := Color(fade, 0.22 * _boost_alpha)
		draw_polygon(PackedVector2Array([edge, inner, inner + bottom, edge + bottom]),
			PackedColorArray([tint, fade, fade, tint]))
		# Project short tapered streaks towards each edge. Leave the road ahead clear.
		for i in range(22):
			var seed := float(i) + dir * 0.23
			var u := fposmod(seed * 0.618, 1.0)
			var t := fposmod(_pulse_time * (0.26 + u * 0.18) + seed * 0.373, 1.0)
			var ray := edge + bottom * (u * 1.38 - 0.12) - center
			var tip := center + ray * (0.59 + t * 0.65)
			var tail := tip - ray * (0.06 + 0.10 * u + 0.09 * speed)
			var normal := ray.orthogonal().normalized() * s * (0.7 + 2.8 * t)
			var bright := Color(0.68, 0.95, 1.0, _boost_alpha * t * 0.85)
			draw_polygon(PackedVector2Array([tail, tip - normal, tip + normal]),
				PackedColorArray([fade, bright, bright]))


func _draw() -> void:
	var s := _ui_scale()
	var w := size.x
	var cx := w * 0.5

	if _boost_alpha > 0.0:
		_draw_boost_edges(s)
	_draw_top_atmosphere_strip(w, s)
	_draw_speed_and_nitro(cx, s)
	if show_rank:
		_draw_rank_and_lap(s)
	if show_countdown:
		_draw_countdown_panel(w, s)
	elif show_progress:
		_draw_progress_panel(w, s)
	_draw_pause_icon(w, s)
	_draw_minimap_area_label(s)
	if _start_seconds > -0.8:
		_draw_start_lights(s)


func _draw_top_atmosphere_strip(w: float, s: float) -> void:
	# Subtle dark gradient across top sky so crisp white speed & HUD elements always read clearly
	var h_grad := 136.0 * s
	var pts := PackedVector2Array([
		Vector2(0.0, 0.0),
		Vector2(w, 0.0),
		Vector2(w, h_grad),
		Vector2(0.0, h_grad),
	])
	var cols := PackedColorArray([
		Color(0.03, 0.05, 0.09, 0.34),
		Color(0.03, 0.05, 0.09, 0.34),
		Color(0.03, 0.05, 0.09, 0.0),
		Color(0.03, 0.05, 0.09, 0.0),
	])
	draw_polygon(pts, cols)


func _draw_h_gradient_rect(x0: float, x1: float, y0: float, y1: float, c_left: Color, c_right: Color) -> void:
	var pts := PackedVector2Array([
		Vector2(x0, y0),
		Vector2(x1, y0),
		Vector2(x1, y1),
		Vector2(x0, y1),
	])
	var cols := PackedColorArray([c_left, c_right, c_right, c_left])
	draw_polygon(pts, cols)


func _draw_shadow_string(
	font: Font,
	pos: Vector2,
	text: String,
	font_size: int,
	color: Color,
	shadow_alpha: float = 0.48,
	shadow_offset: Vector2 = Vector2(0.0, 2.0)
) -> void:
	draw_string(font, pos + shadow_offset * 1.45, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.0, 0.0, 0.0, shadow_alpha * 0.45))
	draw_string(font, pos + shadow_offset, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(0.0, 0.0, 0.0, shadow_alpha))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _draw_quad_4col(x0: float, x1: float, y0: float, y1: float, c_tl: Color, c_tr: Color, c_br: Color, c_bl: Color) -> void:
	var pts := PackedVector2Array([
		Vector2(x0, y0),
		Vector2(x1, y0),
		Vector2(x1, y1),
		Vector2(x0, y1),
	])
	draw_polygon(pts, PackedColorArray([c_tl, c_tr, c_br, c_bl]))


# ==============================================================================
# Top-Left: Rank ("第 1 /6 名") + Lap ("1/3 圈") — visible ONLY in Race modes
# ==============================================================================
func _draw_rank_and_lap(s: float) -> void:
	# Upper dark glass band behind "第 1 /6 名" with soft feathered top edge (matches ref_topleft)
	var y_fade_top := 36.0 * s
	var y_core_top := 72.0 * s
	var y_div := 135.0 * s
	var y_bot := 174.0 * s
	var w_upper_mid := 230.0 * s
	var w_upper_end := 380.0 * s

	var c_top_0 := Color(0.04, 0.06, 0.10, 0.0)
	var c_mid_l := Color(0.04, 0.06, 0.10, 0.44)
	var c_mid_m := Color(0.04, 0.06, 0.10, 0.24)
	# Feathered top skirt (y_fade_top -> y_core_top)
	_draw_quad_4col(0.0, w_upper_mid, y_fade_top, y_core_top, c_top_0, c_top_0, c_mid_m, c_mid_l)
	_draw_quad_4col(w_upper_mid, w_upper_end, y_fade_top, y_core_top, c_top_0, c_top_0, c_top_0, c_mid_m)
	# Solid-top-to-divider core (y_core_top -> y_div)
	_draw_h_gradient_rect(0.0, w_upper_mid, y_core_top, y_div, c_mid_l, c_mid_m)
	_draw_h_gradient_rect(w_upper_mid, w_upper_end, y_core_top, y_div, c_mid_m, c_top_0)

	# Lower dark glass band behind "1/3 圈"
	var w_lower_mid := 130.0 * s
	var w_lower_end := 238.0 * s
	_draw_h_gradient_rect(0.0, w_lower_mid, y_div, y_bot, Color(0.04, 0.06, 0.10, 0.36), Color(0.04, 0.06, 0.10, 0.20))
	_draw_h_gradient_rect(w_lower_mid, w_lower_end, y_div, y_bot, Color(0.04, 0.06, 0.10, 0.20), Color(0.04, 0.06, 0.10, 0.0))

	# Crisp thin silver-white horizontal divider line fading smoothly rightward
	var line_h := maxf(1.4 * s, 1.0)
	_draw_h_gradient_rect(
		0.0,
		220.0 * s,
		y_div - line_h * 0.5,
		y_div + line_h * 0.5,
		Color(0.92, 0.96, 1.0, 0.82),
		Color(0.86, 0.92, 0.98, 0.48)
	)
	_draw_h_gradient_rect(
		220.0 * s,
		380.0 * s,
		y_div - line_h * 0.5,
		y_div + line_h * 0.5,
		Color(0.86, 0.92, 0.98, 0.48),
		Color(0.86, 0.92, 0.98, 0.0)
	)

	# Typography: "第" + huge "1" + "/6" + "名" (unified bundled font: Michroma + YouSheBiaoTiHei)
	var base_y := 119.0 * s
	var x := 51.0 * s
	var cjk_sz := maxi(int(roundf(38.0 * s)), 12)
	var big_rank_sz := maxi(int(roundf(50.0 * s)), 16)
	var total_sz := maxi(int(roundf(29.0 * s)), 11)

	var col_label := Color(0.88, 0.92, 0.96, 0.97)
	var col_white := Color(1.0, 1.0, 1.0, 1.0)
	var sh_off := Vector2(0.0, 2.2 * s)

	# "第"
	_draw_shadow_string(_hud_font, Vector2(x, base_y), "第", cjk_sz, col_label, 0.52, sh_off)
	x += _hud_font.get_string_size("第", HORIZONTAL_ALIGNMENT_LEFT, -1, cjk_sz).x + 8.0 * s

	# Large rank digit in Michroma
	var rank_str := str(rank_current)
	_draw_shadow_string(_hud_font, Vector2(x, base_y + 1.0 * s), rank_str, big_rank_sz, col_white, 0.56, Vector2(0.0, 2.6 * s))
	x += _hud_font.get_string_size(rank_str, HORIZONTAL_ALIGNMENT_LEFT, -1, big_rank_sz).x + 10.0 * s

	# "/total" in Michroma
	var slash_total := "/%d" % rank_total
	_draw_shadow_string(_hud_font, Vector2(x, base_y - 0.5 * s), slash_total, total_sz, col_label, 0.48, sh_off)
	x += _hud_font.get_string_size(slash_total, HORIZONTAL_ALIGNMENT_LEFT, -1, total_sz).x + 10.0 * s

	# "名"
	_draw_shadow_string(_hud_font, Vector2(x, base_y), "名", cjk_sz, col_label, 0.52, sh_off)

	# Second line: "1/3 圈"
	var lap_y := 163.0 * s
	var lap_x := 53.0 * s
	var lap_num_sz := maxi(int(roundf(18.0 * s)), 10)
	var lap_cjk_sz := maxi(int(roundf(21.0 * s)), 10)
	var lap_num_txt := "%d/%d" % [lap_current, lap_total]
	_draw_shadow_string(_hud_font, Vector2(lap_x, lap_y), lap_num_txt, lap_num_sz, Color(0.92, 0.95, 0.98, 0.96), 0.52, Vector2(0.0, 1.5 * s))
	var lap_num_w := _hud_font.get_string_size(lap_num_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, lap_num_sz).x
	_draw_shadow_string(_hud_font, Vector2(lap_x + lap_num_w + 6.0 * s, lap_y + 0.5 * s), "圈", lap_cjk_sz, Color(0.90, 0.94, 0.98, 0.95), 0.52, Vector2(0.0, 1.5 * s))


# ==============================================================================
# Top-Center: Speed ("248 公里/小时") + Curved Framing Line + 4-Segment Nitro Bar
# (NO "氮气" text/icon per user instruction)
# ==============================================================================
func _draw_speed_and_nitro(cx: float, s: float) -> void:
	# 1. Speed number (refined compact size) + "公里/小时"
	var spd_str := str(speed_kmh)
	var spd_sz := maxi(int(roundf(50.0 * s)), 18)
	var unit_sz := maxi(int(roundf(19.0 * s)), 10)
	var spd_w := _hud_font.get_string_size(spd_str, HORIZONTAL_ALIGNMENT_LEFT, -1, spd_sz).x

	var spd_base_y := 73.0 * s
	var spd_x := cx - spd_w * 0.5
	_draw_shadow_string(_hud_font, Vector2(spd_x, spd_base_y), spd_str, spd_sz, Color(1.0, 1.0, 1.0, 1.0), 0.45, Vector2(0.0, 2.3 * s))

	var unit_x := spd_x + spd_w + 10.0 * s
	_draw_shadow_string(_hud_font, Vector2(unit_x, spd_base_y - 1.0 * s), "公里/小时", unit_sz, Color(0.90, 0.94, 0.98, 0.94), 0.48, Vector2(0.0, 1.8 * s))

	# 2. Curved framing hairline above the nitro bar with graceful S-curve side flares
	_draw_center_framing_hairline(cx, s)

	# 3. Curved 4-segment glowing nitro bar
	_draw_curved_nitro_bar(cx, s)


func _nitro_top_y(u: float, s: float) -> float:
	# u in [-1, 1]: outer ends at y=99*s, center dips smoothly down to y=113.5*s
	return (99.0 + 14.5 * (1.0 - u * u)) * s


func _nitro_bot_y(u: float, s: float) -> float:
	# Bar thickness ~17.5*s across the arc
	return (116.0 + 15.0 * (1.0 - u * u)) * s


func _draw_center_framing_hairline(cx: float, s: float) -> void:
	var hw := 207.0 * s
	var lift := 8.5 * s
	var pts := PackedVector2Array()
	var cols := PackedColorArray()

	# Left upward S-curve flare fading in from transparent
	var p_left_end := Vector2(cx - 216.0 * s, _nitro_top_y(-1.04, s) - lift)
	var p_left_start := Vector2(cx - 284.0 * s, 48.0 * s)
	var c1_l := Vector2(cx - 256.0 * s, 54.0 * s)
	var c2_l := Vector2(cx - 238.0 * s, p_left_end.y - 3.0 * s)
	var flare_steps := 14
	for i in range(flare_steps):
		var t := float(i) / float(flare_steps)
		var pt := _cubic_bezier(p_left_start, c1_l, c2_l, p_left_end, t)
		pts.append(pt)
		cols.append(Color(0.88, 0.94, 0.99, 0.66 * smoothstep(0.0, 1.0, t)))

	# Central curved arc hugging above the nitro bar
	var arc_steps := 36
	for i in range(arc_steps + 1):
		var frac := float(i) / float(arc_steps)
		var u := lerpf(-1.04, 1.04, frac)
		pts.append(Vector2(cx + u * hw, _nitro_top_y(u, s) - lift))
		cols.append(Color(0.88, 0.94, 0.99, 0.66))

	# Right upward S-curve flare fading out to transparent
	var p_right_start := Vector2(cx + 216.0 * s, _nitro_top_y(1.04, s) - lift)
	var p_right_end := Vector2(cx + 284.0 * s, 48.0 * s)
	var c1_r := Vector2(cx + 238.0 * s, p_right_start.y - 3.0 * s)
	var c2_r := Vector2(cx + 256.0 * s, 54.0 * s)
	for i in range(1, flare_steps + 1):
		var t := float(i) / float(flare_steps)
		var pt := _cubic_bezier(p_right_start, c1_r, c2_r, p_right_end, t)
		pts.append(pt)
		cols.append(Color(0.88, 0.94, 0.99, 0.66 * (1.0 - smoothstep(0.0, 1.0, t))))

	draw_polyline_colors(pts, cols, maxf(1.35 * s, 1.0), true)


func _draw_curved_nitro_bar(cx: float, s: float) -> void:
	var hw := 207.0 * s
	var gap_half := 0.0085  # ~3.5px gap between adjacent segments
	var outer_chamfer := 0.052  # ~10.8px bottom-edge inward slant at outer ends (\___/)
	var boost_glow := 0.14 * (0.5 + 0.5 * sin(_pulse_time)) if (is_boosting and nitro_ratio > 0.01) else 0.0

	# Soft lower cyan underglow ribbon beneath the nitro bar
	_draw_nitro_underglow(cx, hw, s, boost_glow)

	for seg in range(NITRO_SEGMENTS):
		var raw_t0 := float(seg) / float(NITRO_SEGMENTS)
		var raw_t1 := float(seg + 1) / float(NITRO_SEGMENTS)

		# Normalized u in [-1, 1] for top and bottom edges of this segment
		var u_top0 := lerpf(-1.0, 1.0, raw_t0) + (gap_half if seg > 0 else 0.0)
		var u_top1 := lerpf(-1.0, 1.0, raw_t1) - (gap_half if seg < NITRO_SEGMENTS - 1 else 0.0)
		var u_bot0 := u_top0 + (outer_chamfer if seg == 0 else 0.005 * (u_top0))
		var u_bot1 := u_top1 - (outer_chamfer if seg == NITRO_SEGMENTS - 1 else -0.005 * (u_top1))

		# 1. Dark smoky glass background for the whole segment
		_draw_curved_strip_quad(
			cx, hw, s, u_top0, u_top1, u_bot0, u_bot1,
			Color(0.05, 0.11, 0.17, 0.54),
			Color(0.08, 0.15, 0.22, 0.48),
			Color(0.05, 0.11, 0.17, 0.54),
			Color(0.08, 0.15, 0.22, 0.48)
		)

		# 2. Filled cyan-to-ice-white energy gradient inside this segment
		var seg_fill := clampf((nitro_ratio - raw_t0) / (raw_t1 - raw_t0), 0.0, 1.0)
		if seg_fill > 0.004:
			var f_top1 := lerpf(u_top0, u_top1, seg_fill)
			var f_bot1 := lerpf(u_bot0, u_bot1, seg_fill)
			_draw_curved_nitro_fill(cx, hw, s, u_top0, f_top1, u_bot0, f_bot1, raw_t0, lerpf(raw_t0, raw_t1, seg_fill), boost_glow)

			# Subtle diagonal translucent shimmer stripes inside filled segments (matching ref Segment 3)
			_draw_segment_diagonal_sheen(cx, hw, s, u_top0, f_top1, u_bot0, f_bot1, raw_t0, lerpf(raw_t0, raw_t1, seg_fill))

		# 3. Crisp rim border around each segment
		var is_lit := seg_fill > 0.02
		var rim_col := Color(0.68, 0.95, 1.0, 0.92) if is_lit else Color(0.56, 0.74, 0.86, 0.44)
		var rim_w := (1.45 if is_lit else 1.15) * s
		_draw_curved_strip_outline(cx, hw, s, u_top0, u_top1, u_bot0, u_bot1, rim_col, rim_w)

	# 4. Bright glowing energy flare anchored cleanly inside the active segment's leading fill edge
	if nitro_ratio > 0.015 and nitro_ratio < 0.995:
		var active_seg := clampi(int(floor(nitro_ratio * float(NITRO_SEGMENTS))), 0, NITRO_SEGMENTS - 1)
		var seg_t0 := float(active_seg) / float(NITRO_SEGMENTS)
		var seg_t1 := float(active_seg + 1) / float(NITRO_SEGMENTS)
		var local_f := clampf((nitro_ratio - seg_t0) / (seg_t1 - seg_t0), 0.0, 1.0)
		var seg_ut0 := lerpf(-1.0, 1.0, seg_t0) + (gap_half if active_seg > 0 else 0.0)
		var seg_ut1 := lerpf(-1.0, 1.0, seg_t1) - (gap_half if active_seg < NITRO_SEGMENTS - 1 else 0.0)
		var seg_ub0 := seg_ut0 + (outer_chamfer if active_seg == 0 else 0.005 * seg_ut0)
		var seg_ub1 := seg_ut1 - (outer_chamfer if active_seg == NITRO_SEGMENTS - 1 else -0.005 * seg_ut1)
		var tip_ut := lerpf(seg_ut0, seg_ut1, local_f)
		var tip_ub := lerpf(seg_ub0, seg_ub1, local_f)
		var tip_top := Vector2(cx + tip_ut * hw, _nitro_top_y(tip_ut, s))
		var tip_bot := Vector2(cx + tip_ub * hw, _nitro_bot_y(tip_ub, s))
		var tip_mid := (tip_top + tip_bot) * 0.5
		# Soft cyan bloom around the fill tip
		draw_circle(tip_mid, 14.0 * s, Color(0.46, 0.94, 1.0, 0.24 + boost_glow * 0.4))
		draw_circle(tip_mid, 7.5 * s, Color(0.84, 1.0, 1.0, 0.45 + boost_glow * 0.4))
		# Razor-bright white flare edge matching segment edge slope
		draw_line(tip_top - Vector2(0.0, 1.5 * s), tip_bot + Vector2(0.0, 2.0 * s), Color(0.96, 1.0, 1.0, 0.98), 2.5 * s, true)


func _draw_nitro_underglow(cx: float, hw: float, s: float, boost_glow: float) -> void:
	var steps := 36
	var pts := PackedVector2Array()
	var cols_soft := PackedColorArray()
	var cols_line := PackedColorArray()
	for i in range(steps + 1):
		var t := float(i) / float(steps)
		var u := lerpf(-0.92, 0.92, t)
		var edge_fade := sin(t * PI)
		var filled_fac := 1.0 if t <= nitro_ratio + 0.04 else 0.18
		var glow_a := edge_fade * filled_fac
		pts.append(Vector2(cx + u * hw, _nitro_bot_y(u, s) + 4.0 * s))
		cols_soft.append(Color(0.32, 0.88, 1.0, (0.28 + boost_glow * 0.45) * glow_a))
		cols_line.append(Color(0.68, 0.96, 1.0, (0.62 + boost_glow * 0.35) * glow_a))
	draw_polyline_colors(pts, cols_soft, 6.5 * s, true)
	draw_polyline_colors(pts, cols_line, maxf(1.35 * s, 1.0), true)


func _nitro_color_at(t: float, boost_glow: float) -> Color:
	# Smooth gradient: deep electric azure -> sky blue -> aqua -> glowing ice-white near tip
	var c0 := Color(0.24, 0.60, 1.0, 0.92)
	var c1 := Color(0.36, 0.84, 1.0, 0.95)
	var c2 := Color(0.64, 0.96, 1.0, 0.98)
	var c3 := Color(0.90, 1.0, 1.0, 1.0)
	var base: Color
	if t < 0.35:
		base = c0.lerp(c1, t / 0.35)
	elif t < 0.72:
		base = c1.lerp(c2, (t - 0.35) / 0.37)
	else:
		base = c2.lerp(c3, clampf((t - 0.72) / 0.28, 0.0, 1.0))

	# Extra icy white glow right near the moving tip
	var tip_dist := absf(nitro_ratio - t)
	if tip_dist < 0.14:
		var hot := 1.0 - (tip_dist / 0.14)
		base = base.lerp(Color(0.94, 1.0, 1.0, 1.0), hot * hot * 0.58)
	if boost_glow > 0.0:
		base = base.lerp(Color(0.92, 1.0, 1.0, 1.0), boost_glow * 0.7)
	return base


func _draw_curved_nitro_fill(
	cx: float,
	hw: float,
	s: float,
	u_top0: float,
	u_top1: float,
	u_bot0: float,
	u_bot1: float,
	t0: float,
	t1: float,
	boost_glow: float
) -> void:
	var sub := 10
	for i in range(sub):
		var a := float(i) / float(sub)
		var b := float(i + 1) / float(sub)
		var ut_a := lerpf(u_top0, u_top1, a)
		var ut_b := lerpf(u_top0, u_top1, b)
		var ub_a := lerpf(u_bot0, u_bot1, a)
		var ub_b := lerpf(u_bot0, u_bot1, b)
		var col_a := _nitro_color_at(lerpf(t0, t1, a), boost_glow)
		var col_b := _nitro_color_at(lerpf(t0, t1, b), boost_glow)
		var col_a_bot := col_a.lightened(0.10)
		var col_b_bot := col_b.lightened(0.10)
		var quad := PackedVector2Array([
			Vector2(cx + ut_a * hw, _nitro_top_y(ut_a, s)),
			Vector2(cx + ut_b * hw, _nitro_top_y(ut_b, s)),
			Vector2(cx + ub_b * hw, _nitro_bot_y(ub_b, s)),
			Vector2(cx + ub_a * hw, _nitro_bot_y(ub_a, s)),
		])
		draw_polygon(quad, PackedColorArray([col_a, col_b, col_b_bot, col_a_bot]))

		# Subtle upper glass specular highlight
		var mid_a := Vector2(cx + lerpf(ut_a, ub_a, 0.34) * hw, lerpf(_nitro_top_y(ut_a, s), _nitro_bot_y(ub_a, s), 0.34))
		var mid_b := Vector2(cx + lerpf(ut_b, ub_b, 0.34) * hw, lerpf(_nitro_top_y(ut_b, s), _nitro_bot_y(ub_b, s), 0.34))
		var hi_quad := PackedVector2Array([
			Vector2(cx + ut_a * hw, _nitro_top_y(ut_a, s)),
			Vector2(cx + ut_b * hw, _nitro_top_y(ut_b, s)),
			mid_b,
			mid_a,
		])
		draw_polygon(
			hi_quad,
			PackedColorArray([
				Color(1.0, 1.0, 1.0, 0.24),
				Color(1.0, 1.0, 1.0, 0.24),
				Color(1.0, 1.0, 1.0, 0.0),
				Color(1.0, 1.0, 1.0, 0.0),
			])
		)


func _draw_segment_diagonal_sheen(
	cx: float,
	hw: float,
	s: float,
	u_top0: float,
	u_top1: float,
	u_bot0: float,
	u_bot1: float,
	t0: float,
	t1: float
) -> void:
	# Subtle translucent diagonal energy stripes across brighter upper segments (like ref Segment 3)
	var span := u_top1 - u_top0
	if span < 0.03:
		return
	var step_u := 0.034
	var u := u_top0 + 0.025
	while u < u_top1 - 0.02:
		var frac := (u - u_top0) / maxf(span, 0.001)
		var t_here := lerpf(t0, t1, frac)
		var alpha := clampf((t_here - 0.32) * 0.42, 0.06, 0.26)
		var u_b := clampf(u - 0.022, u_bot0 + 0.008, u_bot1 - 0.008)
		var p_top := Vector2(cx + u * hw, _nitro_top_y(u, s) + 1.5 * s)
		var p_bot := Vector2(cx + u_b * hw, _nitro_bot_y(u_b, s) - 1.5 * s)
		draw_line(p_top, p_bot, Color(1.0, 1.0, 1.0, alpha), 1.8 * s, true)
		u += step_u


func _draw_curved_strip_quad(
	cx: float,
	hw: float,
	s: float,
	u_top0: float,
	u_top1: float,
	u_bot0: float,
	u_bot1: float,
	c_tl: Color,
	c_bl: Color,
	c_tr: Color,
	c_br: Color
) -> void:
	var sub := 10
	for i in range(sub):
		var a := float(i) / float(sub)
		var b := float(i + 1) / float(sub)
		var ut_a := lerpf(u_top0, u_top1, a)
		var ut_b := lerpf(u_top0, u_top1, b)
		var ub_a := lerpf(u_bot0, u_bot1, a)
		var ub_b := lerpf(u_bot0, u_bot1, b)
		var quad := PackedVector2Array([
			Vector2(cx + ut_a * hw, _nitro_top_y(ut_a, s)),
			Vector2(cx + ut_b * hw, _nitro_top_y(ut_b, s)),
			Vector2(cx + ub_b * hw, _nitro_bot_y(ub_b, s)),
			Vector2(cx + ub_a * hw, _nitro_bot_y(ub_a, s)),
		])
		var ct_a := c_tl.lerp(c_tr, a)
		var ct_b := c_tl.lerp(c_tr, b)
		var cb_a := c_bl.lerp(c_br, a)
		var cb_b := c_bl.lerp(c_br, b)
		draw_polygon(quad, PackedColorArray([ct_a, ct_b, cb_b, cb_a]))


func _draw_curved_strip_outline(
	cx: float,
	hw: float,
	s: float,
	u_top0: float,
	u_top1: float,
	u_bot0: float,
	u_bot1: float,
	col: Color,
	width_px: float
) -> void:
	var sub := 10
	var loop := PackedVector2Array()
	for i in range(sub + 1):
		var a := float(i) / float(sub)
		var ut := lerpf(u_top0, u_top1, a)
		loop.append(Vector2(cx + ut * hw, _nitro_top_y(ut, s)))
	for i in range(sub, -1, -1):
		var a := float(i) / float(sub)
		var ub := lerpf(u_bot0, u_bot1, a)
		loop.append(Vector2(cx + ub * hw, _nitro_bot_y(ub, s)))
	loop.append(loop[0])
	draw_polyline(loop, col, maxf(width_px, 1.0), true)


# ==============================================================================
# Top-Right Shared Glass Strip (Countdown in Time Trial / Progress % in Race)
# ==============================================================================
func _draw_top_right_glass_band(
	w: float,
	s: float,
	x_fade: float,
	x_mid: float,
	y_top: float,
	y_bot: float
) -> void:
	# Right-anchored smoky translucent glass strip fading smoothly leftward
	_draw_h_gradient_rect(x_fade, x_mid, y_top, y_bot, Color(0.04, 0.07, 0.11, 0.0), Color(0.04, 0.07, 0.11, 0.50))
	_draw_h_gradient_rect(x_mid, w, y_top, y_bot, Color(0.04, 0.07, 0.11, 0.50), Color(0.04, 0.07, 0.11, 0.66))

	# Crisp top & bottom silver-white hairlines fading smoothly leftward
	var lh := maxf(1.35 * s, 1.0)
	for ly in [y_top, y_bot]:
		_draw_h_gradient_rect(x_fade, x_mid, ly - lh * 0.5, ly + lh * 0.5, Color(0.88, 0.93, 0.98, 0.0), Color(0.88, 0.93, 0.98, 0.52))
		_draw_h_gradient_rect(x_mid, w, ly - lh * 0.5, ly + lh * 0.5, Color(0.88, 0.93, 0.98, 0.52), Color(0.92, 0.96, 1.0, 0.78))


# ==============================================================================
# Top-Right: Race Progress Band ("⚑ 进度 42%") — Non-Time-Trial Race Modes
# ==============================================================================
func _draw_progress_panel(w: float, s: float) -> void:
	var y_top := 84.0 * s
	var y_bot := 135.0 * s
	var x_fade := w - 375.0 * s
	var x_mid := w - 235.0 * s
	_draw_top_right_glass_band(w, s, x_fade, x_mid, y_top, y_bot)

	var clamped_ratio := 1.0 if race_finished else clampf(race_progress, 0.0, 1.0)
	var pct_int := 100 if race_finished else mini(int(floorf(clamped_ratio * 100.0)), 99)
	var num_str := str(pct_int)

	var num_sz := maxi(int(roundf(34.0 * s)), 13)
	var pct_sz := maxi(int(roundf(22.0 * s)), 10)
	var lbl_sz := maxi(int(roundf(24.0 * s)), 10)

	var pct_w := _hud_font.get_string_size("%", HORIZONTAL_ALIGNMENT_LEFT, -1, pct_sz).x
	var num_w := _hud_font.get_string_size(num_str, HORIZONTAL_ALIGNMENT_LEFT, -1, num_sz).x
	var slot_w := maxf(
		_hud_font.get_string_size("88", HORIZONTAL_ALIGNMENT_LEFT, -1, num_sz).x,
		num_w
	)
	var lbl_w := _hud_font.get_string_size("进度", HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_sz).x

	var right_margin := 46.0 * s
	var base_y := 119.5 * s
	var pct_x := w - right_margin - pct_w
	var num_x := pct_x - 4.0 * s - num_w
	var lbl_x := pct_x - 4.0 * s - slot_w - 13.0 * s - lbl_w
	var flag_w := 17.0 * s
	var flag_h := 20.0 * s
	var flag_origin := Vector2(lbl_x - 12.0 * s - flag_w, (y_top + y_bot) * 0.5 - flag_h * 0.5 + 0.5 * s)

	_draw_progress_flag_icon(flag_origin, flag_w, flag_h, s)
	_draw_shadow_string(
		_hud_font,
		Vector2(lbl_x, base_y - 1.0 * s),
		"进度",
		lbl_sz,
		Color(0.86, 0.91, 0.96, 0.96),
		0.48,
		Vector2(0.0, 1.8 * s)
	)

	var num_col := Color(0.76, 0.98, 1.0, 1.0) if pct_int >= 100 else Color(1.0, 1.0, 1.0, 1.0)
	_draw_shadow_string(
		_hud_font,
		Vector2(num_x, base_y + 0.5 * s),
		num_str,
		num_sz,
		num_col,
		0.52,
		Vector2(0.0, 2.0 * s)
	)
	_draw_shadow_string(
		_hud_font,
		Vector2(pct_x, base_y - 2.0 * s),
		"%",
		pct_sz,
		Color(0.86, 0.92, 0.98, 0.96),
		0.48,
		Vector2(0.0, 1.8 * s)
	)

	# Sharp 0px-radius cyan progress bar anchored flush along the bottom edge of the band
	var bar_x0 := flag_origin.x
	var bar_x1 := w - right_margin
	var bar_h := maxf(3.0 * s, 2.0)
	var bar_y0 := y_bot - bar_h
	draw_rect(Rect2(bar_x0, bar_y0, bar_x1 - bar_x0, bar_h), Color(0.86, 0.92, 0.98, 0.22), true)
	var fill_w := (bar_x1 - bar_x0) * clamped_ratio
	if fill_w > 0.5:
		_draw_h_gradient_rect(
			bar_x0,
			bar_x0 + fill_w,
			bar_y0,
			y_bot,
			Color(0.24, 0.66, 1.0, 0.94),
			Color(0.70, 0.97, 1.0, 1.0)
		)
		if clamped_ratio < 0.995:
			var tip_w := maxf(2.5 * s, 1.5)
			draw_rect(
				Rect2(maxf(bar_x0, bar_x0 + fill_w - tip_w), bar_y0 - 0.5 * s, tip_w, bar_h + 1.0 * s),
				Color(0.96, 1.0, 1.0, 0.98),
				true
			)


func _draw_progress_flag_icon(origin: Vector2, width: float, height: float, s: float) -> void:
	var pole_w := maxf(2.0 * s, 1.2)
	var sh := Vector2(0.0, 1.5 * s)
	var col_sh := Color(0.0, 0.0, 0.0, 0.45)
	var col_fg := Color(0.90, 0.94, 0.98, 0.96)
	var col_dim := Color(0.90, 0.94, 0.98, 0.24)

	var flag_x := origin.x + pole_w + 1.0 * s
	var flag_y := origin.y + 0.5 * s
	var flag_w := maxf(width - pole_w - 1.0 * s, 4.0)
	var flag_h := height * 0.56
	var cols := 3
	var rows := 2
	var cell_w := flag_w / float(cols)
	var cell_h := flag_h / float(rows)

	# Drop shadow pass
	draw_rect(Rect2(origin + sh, Vector2(pole_w, height)), col_sh, true)
	draw_rect(Rect2(Vector2(flag_x, flag_y) + sh, Vector2(flag_w, flag_h)), col_sh, false, maxf(1.3 * s, 1.0))

	# Crisp vertical pole (0px radius)
	draw_rect(Rect2(origin, Vector2(pole_w, height)), col_fg, true)

	# Crisp 3x2 checkered racing flag (strictly sharp rectangles)
	for r in range(rows):
		for c in range(cols):
			var cell_rect := Rect2(
				flag_x + float(c) * cell_w,
				flag_y + float(r) * cell_h,
				cell_w,
				cell_h
			)
			var is_bright := ((r + c) % 2) == 0
			draw_rect(cell_rect, col_fg if is_bright else col_dim, true)
	draw_rect(Rect2(flag_x, flag_y, flag_w, flag_h), col_fg, false, maxf(1.3 * s, 1.0))


# ==============================================================================
# Top-Right: Countdown Band ("⏱ 倒计时 01:42.36") — ONLY in Time Trial mode
# ==============================================================================
func _draw_countdown_panel(w: float, s: float) -> void:
	var y_top := 84.0 * s
	var y_bot := 135.0 * s
	var x_fade := w - 415.0 * s
	var x_mid := w - 260.0 * s
	_draw_top_right_glass_band(w, s, x_fade, x_mid, y_top, y_bot)

	# Format "MM:SS.cc"
	var total_cs := int(floor(maxf(countdown_seconds, 0.0) * 100.0))
	var mins := total_cs / 6000
	var secs := (total_cs % 6000) / 100
	var cs := total_cs % 100
	var time_str := "%02d:%02d.%02d" % [mins, secs, cs]

	var time_sz := maxi(int(roundf(30.0 * s)), 12)
	var lbl_sz := maxi(int(roundf(24.0 * s)), 10)
	var time_w := _hud_font.get_string_size(time_str, HORIZONTAL_ALIGNMENT_LEFT, -1, time_sz).x
	var lbl_w := _hud_font.get_string_size("倒计时", HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_sz).x

	var right_margin := 46.0 * s
	var base_y := 120.5 * s
	var time_x := w - right_margin - time_w
	var lbl_x := time_x - 13.0 * s - lbl_w
	var icon_center := Vector2(lbl_x - 20.0 * s, (y_top + y_bot) * 0.5 + 1.5 * s)

	_draw_stopwatch_icon(icon_center, 10.5 * s, s)
	_draw_shadow_string(_hud_font, Vector2(lbl_x, base_y - 1.0 * s), "倒计时", lbl_sz, Color(0.86, 0.91, 0.96, 0.96), 0.48, Vector2(0.0, 1.8 * s))

	var time_col := Color(1.0, 0.44, 0.34, 1.0) if countdown_seconds <= 10.0 else Color(1.0, 1.0, 1.0, 1.0)
	_draw_shadow_string(_hud_font, Vector2(time_x, base_y), time_str, time_sz, time_col, 0.52, Vector2(0.0, 2.0 * s))


func _draw_stopwatch_icon(center: Vector2, radius: float, s: float) -> void:
	var stroke := maxf(2.0 * s, 1.2)
	var sh := Vector2(0.0, 1.5 * s)
	var col_sh := Color(0.0, 0.0, 0.0, 0.45)
	var col_fg := Color(0.90, 0.94, 0.98, 0.96)

	# Drop shadow pass
	draw_arc(center + sh, radius, 0.0, TAU, 28, col_sh, stroke, true)
	draw_line(center + sh + Vector2(-4.2 * s, -radius - 3.6 * s), center + sh + Vector2(4.2 * s, -radius - 3.6 * s), col_sh, stroke * 1.1, true)

	# Main crisp stopwatch circle
	draw_arc(center, radius, 0.0, TAU, 28, col_fg, stroke, true)
	# Top crown stem & bar
	draw_line(center + Vector2(0.0, -radius), center + Vector2(0.0, -radius - 3.6 * s), col_fg, stroke, true)
	draw_line(center + Vector2(-4.2 * s, -radius - 3.6 * s), center + Vector2(4.2 * s, -radius - 3.6 * s), col_fg, stroke * 1.15, true)
	# Top-right angled pusher button
	var ang := -PI * 0.25
	var p_in := center + Vector2(cos(ang), sin(ang)) * (radius + 0.5 * s)
	var p_out := center + Vector2(cos(ang), sin(ang)) * (radius + 3.4 * s)
	draw_line(p_in, p_out, col_fg, stroke * 1.05, true)

	# Filled quarter-pie sector in top-right quadrant (exact match to reference icon)
	var pie_r := radius * 0.64
	var pie := PackedVector2Array([center])
	var pie_steps := 8
	for i in range(pie_steps + 1):
		var a := lerpf(-PI * 0.5, 0.0, float(i) / float(pie_steps))
		pie.append(center + Vector2(cos(a), sin(a)) * pie_r)
	draw_colored_polygon(pie, col_fg)


# ==============================================================================
# Top-Right: Minimal Pause Icon ("||")
# ==============================================================================
func _draw_pause_icon(w: float, s: float) -> void:
	var bar_w := 5.6 * s
	var bar_h := 20.0 * s
	var gap := 5.6 * s
	var x0 := w - 45.0 * s
	var y0 := 25.5 * s
	var alpha := 1.0 if (_pause_hovered or _pause_down) else 0.90
	var scale_boost := 0.94 if _pause_down else (1.06 if _pause_hovered else 1.0)
	var bw := bar_w * scale_boost
	var bh := bar_h * scale_boost
	var dy := (bar_h - bh) * 0.5

	for idx in range(2):
		var rx := x0 + float(idx) * (bar_w + gap) + (bar_w - bw) * 0.5
		var ry := y0 + dy
		draw_rect(Rect2(rx, ry + 1.8 * s, bw, bh), Color(0.0, 0.0, 0.0, 0.42), true)
		draw_rect(Rect2(rx, ry, bw, bh), Color(0.92, 0.95, 0.98, alpha), true)


# ==============================================================================
# Mid-Left / Top-Left: Area/Section Label underneath the floating minimap
# ==============================================================================
func _draw_minimap_area_label(s: float) -> void:
	if area_name.is_empty():
		return
	var lbl_sz := maxi(int(roundf(21.0 * s)), 11)
	var tw := _hud_font.get_string_size(area_name, HORIZONTAL_ALIGNMENT_LEFT, -1, lbl_sz).x
	var center_x := (45.0 + 123.0) * s
	var base_y := _minimap_top_y(s) + 238.0 * s
	_draw_shadow_string(
		_hud_font,
		Vector2(center_x - tw * 0.5, base_y),
		area_name,
		lbl_sz,
		Color(0.96, 0.98, 1.0, 0.96),
		0.72,
		Vector2(0.0, 1.8 * s)
	)
	if not time_label.is_empty():
		var sub_sz := maxi(int(roundf(13.0 * s)), 9)
		var stw := _hud_font.get_string_size(time_label, HORIZONTAL_ALIGNMENT_LEFT, -1, sub_sz).x
		_draw_shadow_string(
			_hud_font,
			Vector2(center_x - stw * 0.5, base_y + 20.0 * s),
			time_label,
			sub_sz,
			Color(0.86, 0.92, 1.0, 0.88),
			0.65,
			Vector2(0.0, 1.4 * s)
		)


func _cubic_bezier(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return u * u * u * p0 + 3.0 * u * u * t * p1 + 3.0 * u * t * t * p2 + t * t * t * p3
