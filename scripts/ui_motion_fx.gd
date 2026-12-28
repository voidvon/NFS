class_name UiMotionFx
extends RefCounted

## Shared 0px right-angle kinetic racing-editorial UI motion helpers.
## Unifies the motion language of BootLoading across Home, Race Select, and Garage
## using pure CanvasItem _draw() primitives & lightweight Tweens (100% WebGL2 / Mobile safe).

const COLOR_CYAN := Color(0.376, 0.875, 0.839, 1.0)
const COLOR_CYAN_MID := Color(0.255, 0.510, 0.560, 1.0)
const COLOR_CYAN_DARK := Color(0.184, 0.243, 0.298, 1.0)
const COLOR_AMBER := Color(0.960, 0.520, 0.180, 1.0)


class CardSheenOverlay:
	extends Control

	var accent_color: Color = UiMotionFx.COLOR_CYAN
	var sheen_color: Color = Color(0.82, 0.99, 0.98, 0.34)
	var rail_width: float = 4.0
	var rail_progress: float = 0.0
	var sheen_progress: float = -1.0
	var corner_alpha: float = 0.0
	var pinned_rail: bool = false
	var show_rail: bool = true
	var show_top_bar: bool = false
	var show_corners: bool = true
	var idle_sheen_interval: float = 0.0
	var _idle_timer: float = 0.0
	var _hovered: bool = false
	var _rail_tw: Tween = null
	var _sheen_tw: Tween = null


	func _ready() -> void:
		name = "KineticCardFx"
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		clip_contents = true
		set_process(idle_sheen_interval > 0.0)


	func _process(delta: float) -> void:
		if idle_sheen_interval <= 0.0:
			set_process(false)
			return
		if not is_visible_in_tree():
			return
		_idle_timer += delta
		if _idle_timer >= idle_sheen_interval:
			_idle_timer = 0.0
			if not _hovered:
				trigger_sheen(0.62)


	func set_hovered(active: bool) -> void:
		_hovered = active
		if _rail_tw != null and _rail_tw.is_valid():
			_rail_tw.kill()
		var target_rail := 1.0 if (active or pinned_rail) else 0.0
		var target_corner := 1.0 if active else 0.0
		_rail_tw = create_tween().set_parallel(true)
		_rail_tw.tween_method(
			func(v: float) -> void:
				rail_progress = v
				queue_redraw(),
			rail_progress,
			target_rail,
			0.18 if active else 0.16
		).set_trans(Tween.TRANS_EXPO if active else Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_rail_tw.tween_method(
			func(v: float) -> void:
				corner_alpha = v
				queue_redraw(),
			corner_alpha,
			target_corner,
			0.16
		).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		if active:
			_idle_timer = 0.0
			trigger_sheen(0.42)


	func set_pinned(pinned: bool, animate: bool = true) -> void:
		pinned_rail = pinned
		var target := 1.0 if (pinned or _hovered) else 0.0
		if not animate:
			if _rail_tw != null and _rail_tw.is_valid():
				_rail_tw.kill()
			rail_progress = target
			queue_redraw()
			return
		if _rail_tw != null and _rail_tw.is_valid():
			_rail_tw.kill()
		_rail_tw = create_tween()
		_rail_tw.tween_method(
			func(v: float) -> void:
				rail_progress = v
				queue_redraw(),
			rail_progress,
			target,
			0.22
		).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_OUT)


	func trigger_sheen(duration: float = 0.44) -> void:
		if not is_inside_tree():
			return
		if _sheen_tw != null and _sheen_tw.is_valid():
			_sheen_tw.kill()
		sheen_progress = -0.35
		queue_redraw()
		_sheen_tw = create_tween()
		_sheen_tw.tween_method(
			func(v: float) -> void:
				sheen_progress = v
				queue_redraw(),
			-0.35,
			1.45,
			duration
		).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_sheen_tw.tween_callback(
			func() -> void:
				sheen_progress = -1.0
				queue_redraw()
		)


	func _draw() -> void:
		var sz := size
		if sz.x < 8.0 or sz.y < 8.0:
			return

		# 1. Crisp slanted glossy light ribbon sweep (0px clipped inside card rect)
		if sheen_progress >= -0.35 and sheen_progress <= 1.45:
			var cx := sheen_progress * sz.x
			var slant := sz.y * 0.34
			var half_w := maxf(sz.x * 0.13, 28.0)
			var core_w := half_w * 0.36
			var fade := sin(clampf((sheen_progress + 0.35) / 1.80, 0.0, 1.0) * PI)
			var outer_col := Color(sheen_color.r, sheen_color.g, sheen_color.b, sheen_color.a * fade)
			var core_col := Color(1.0, 1.0, 1.0, minf(sheen_color.a * 1.45, 0.56) * fade)
			var poly_outer := PackedVector2Array(
				[
					Vector2(cx - half_w + slant, 0.0),
					Vector2(cx + half_w + slant, 0.0),
					Vector2(cx + half_w - slant, sz.y),
					Vector2(cx - half_w - slant, sz.y),
				]
			)
			draw_colored_polygon(poly_outer, outer_col)
			var poly_core := PackedVector2Array(
				[
					Vector2(cx - core_w + slant, 0.0),
					Vector2(cx + core_w + slant, 0.0),
					Vector2(cx + core_w - slant, sz.y),
					Vector2(cx - core_w - slant, sz.y),
				]
			)
			draw_colored_polygon(poly_core, core_col)

		# 2. Razor-sharp left accent rail growing cleanly from center
		if show_rail and rail_progress > 0.005:
			var rh := sz.y * clampf(rail_progress, 0.0, 1.0)
			var ry := (sz.y - rh) * 0.5
			draw_rect(Rect2(0.0, ry, rail_width, rh), accent_color, true)

		# 3. Optional top accent bar (used on active cards / featured panels)
		if show_top_bar and rail_progress > 0.005:
			var rw := sz.x * clampf(rail_progress, 0.0, 1.0)
			var rx := (sz.x - rw) * 0.5
			draw_rect(Rect2(rx, 0.0, rw, 3.0), accent_color, true)

		# 4. Crisp 0px architectural hover corner ticks (top-right & bottom-right)
		if show_corners and corner_alpha > 0.01:
			var arm := 7.0
			var pad := 4.0
			var col := Color(accent_color.r, accent_color.g, accent_color.b, corner_alpha * 0.82)
			# Top-right tick
			draw_line(
				Vector2(sz.x - pad - arm, pad), Vector2(sz.x - pad, pad), col, 1.5
			)
			draw_line(
				Vector2(sz.x - pad, pad), Vector2(sz.x - pad, pad + arm), col, 1.5
			)
			# Bottom-right tick
			draw_line(
				Vector2(sz.x - pad - arm, sz.y - pad), Vector2(sz.x - pad, sz.y - pad), col, 1.5
			)
			draw_line(
				Vector2(sz.x - pad, sz.y - pad), Vector2(sz.x - pad, sz.y - pad - arm), col, 1.5
			)


static func attach_card_fx(
	target: Control,
	accent: Color = COLOR_CYAN,
	sheen_col: Color = Color(0.56, 0.94, 0.92, 0.26),
	rail_w: float = 4.0,
	idle_interval: float = 0.0,
	start_phase: float = 0.0
) -> CardSheenOverlay:
	var fx := CardSheenOverlay.new()
	fx.accent_color = accent
	fx.sheen_color = sheen_col
	fx.rail_width = rail_w
	fx.idle_sheen_interval = idle_interval
	fx._idle_timer = start_phase
	target.add_child(fx)
	if target is BaseButton:
		var btn := target as BaseButton
		btn.mouse_entered.connect(func() -> void: fx.set_hovered(true))
		btn.mouse_exited.connect(func() -> void: fx.set_hovered(false))
	return fx


## Draws minimal 0px architectural viewport corner framing:
## - Clean 0px corner L-brackets at all 4 viewport corners
## - Optional subtle animated racing chevrons (>>>)
static func draw_telemetry_frame(
	canvas: Control,
	elapsed: float,
	accent: Color = COLOR_CYAN,
	alpha_scale: float = 1.0,
	show_chevrons: bool = false,
	chevron_pos: Vector2 = Vector2.ZERO,
	bracket_pad: float = 18.0,
	bracket_arm: float = 15.0
) -> void:
	var sz := canvas.size
	if sz.x < 120.0 or sz.y < 120.0 or alpha_scale <= 0.005:
		return

	# Crisp 0px architectural L-brackets at all 4 viewport corners
	var brk_col := Color(accent.r, accent.g, accent.b, 0.44 * alpha_scale)
	var thick := 1.4
	# Top-Left
	canvas.draw_line(
		Vector2(bracket_pad, bracket_pad), Vector2(bracket_pad + bracket_arm, bracket_pad), brk_col, thick
	)
	canvas.draw_line(
		Vector2(bracket_pad, bracket_pad), Vector2(bracket_pad, bracket_pad + bracket_arm), brk_col, thick
	)
	# Top-Right
	canvas.draw_line(
		Vector2(sz.x - bracket_pad, bracket_pad),
		Vector2(sz.x - bracket_pad - bracket_arm, bracket_pad),
		brk_col,
		thick
	)
	canvas.draw_line(
		Vector2(sz.x - bracket_pad, bracket_pad),
		Vector2(sz.x - bracket_pad, bracket_pad + bracket_arm),
		brk_col,
		thick
	)
	# Bottom-Left
	canvas.draw_line(
		Vector2(bracket_pad, sz.y - bracket_pad),
		Vector2(bracket_pad + bracket_arm, sz.y - bracket_pad),
		brk_col,
		thick
	)
	canvas.draw_line(
		Vector2(bracket_pad, sz.y - bracket_pad),
		Vector2(bracket_pad, sz.y - bracket_pad - bracket_arm),
		brk_col,
		thick
	)
	# Bottom-Right
	canvas.draw_line(
		Vector2(sz.x - bracket_pad, sz.y - bracket_pad),
		Vector2(sz.x - bracket_pad - bracket_arm, sz.y - bracket_pad),
		brk_col,
		thick
	)
	canvas.draw_line(
		Vector2(sz.x - bracket_pad, sz.y - bracket_pad),
		Vector2(sz.x - bracket_pad, sz.y - bracket_pad - bracket_arm),
		brk_col,
		thick
	)

	# Optional subtle animated triple chevrons (>>>)
	if show_chevrons:
		draw_chevrons(canvas, chevron_pos, elapsed, accent, 3, 0.62 * alpha_scale)


static func draw_chevrons(
	canvas: Control,
	origin: Vector2,
	elapsed: float,
	accent: Color = COLOR_CYAN,
	count: int = 3,
	max_alpha: float = 0.72,
	spacing: float = 11.0,
	half_h: float = 4.5
) -> void:
	for k in range(count):
		var wave := 0.20 + 0.80 * pow(maxf(sin(elapsed * 4.4 - float(k) * 0.85), 0.0), 2.0)
		var cx := origin.x + float(k) * spacing
		var col := Color(accent.r, accent.g, accent.b, wave * max_alpha)
		canvas.draw_line(
			Vector2(cx, origin.y - half_h), Vector2(cx + half_h, origin.y), col, 1.7
		)
		canvas.draw_line(
			Vector2(cx + half_h, origin.y), Vector2(cx, origin.y + half_h), col, 1.7
		)


## Draws a sharp 0px racing stat bar with:
## - Smooth animated value fill
## - Periodic sweeping specular sheen along the cyan speed gradient bar
## - Hot bright leading-edge tip + optional stat-change delta flash (cyan gain / amber loss)
static func draw_kinetic_stat_bar(
	ctrl: Control,
	value: float,
	elapsed: float,
	is_cyan_gradient: bool,
	track_col: Color,
	slate_col: Color,
	prev_value: float = -1.0,
	delta_flash: float = 0.0,
	phase_offset: float = 0.0
) -> void:
	var sz := ctrl.size
	if sz.x < 4.0 or sz.y < 4.0:
		return
	var bar_h := 10.0
	var y0 := (sz.y - bar_h) * 0.5

	# Full right-angle neutral track
	ctrl.draw_rect(Rect2(0.0, y0, sz.x, bar_h), track_col, true)

	# Subtle telemetry quarter ticks on track
	for q in range(1, 4):
		var qx := sz.x * (float(q) * 0.25)
		ctrl.draw_rect(Rect2(qx, y0, 1.0, bar_h), Color(1.0, 1.0, 1.0, 0.55), true)

	var frac := clampf(value, 0.02, 1.0)
	var fill_w := maxf(sz.x * frac, 4.0)

	# Periodic gentle sheen sweep (every 3.6s)
	var cycle := fmod(elapsed + phase_offset, 3.6)
	var sheen_norm := -1.0
	if cycle < 0.95:
		sheen_norm = lerpf(-0.22, 1.22, cycle / 0.95)

	if not is_cyan_gradient:
		ctrl.draw_rect(Rect2(0.0, y0, fill_w, bar_h), slate_col, true)
		if sheen_norm >= -0.20 and sheen_norm <= 1.20:
			var sx := sheen_norm * fill_w
			var sw := maxf(fill_w * 0.16, 12.0)
			var x0 := clampf(sx - sw * 0.5, 0.0, fill_w)
			var x1 := clampf(sx + sw * 0.5, 0.0, fill_w)
			if x1 > x0:
				ctrl.draw_rect(
					Rect2(x0, y0, x1 - x0, bar_h), Color(0.55, 0.72, 0.82, 0.26), true
				)
	else:
		var segs := 28
		for i in range(segs):
			var t0 := float(i) / float(segs)
			var t1 := float(i + 1) / float(segs)
			var tm := (t0 + t1) * 0.5
			var c := (
				COLOR_CYAN_DARK.lerp(COLOR_CYAN_MID, tm / 0.48)
				if tm < 0.48
				else COLOR_CYAN_MID.lerp(COLOR_CYAN, (tm - 0.48) / 0.52)
			)
			if sheen_norm >= -0.20 and sheen_norm <= 1.20:
				var dist := absf(tm - sheen_norm)
				var glint := exp(-dist * dist * 46.0) * 0.62
				c = c.lerp(Color(0.95, 1.0, 1.0, 1.0), glint)
			var x0 := t0 * fill_w
			var x1 := minf(t1 * fill_w + 0.6, fill_w)
			ctrl.draw_rect(Rect2(x0, y0, x1 - x0, bar_h), c, true)
		# Crisp bright leading edge tip on the speed bar
		var tip_w := minf(3.0, fill_w)
		ctrl.draw_rect(
			Rect2(fill_w - tip_w, y0, tip_w, bar_h), Color(0.86, 1.0, 0.99, 0.92), true
		)

	# Stat delta highlight when switching cars in Garage (cyan gain / warm amber loss)
	if delta_flash > 0.01 and prev_value >= 0.0:
		var prev_w := clampf(prev_value, 0.02, 1.0) * sz.x
		var diff := fill_w - prev_w
		if absf(diff) > 1.5:
			if diff > 0.0:
				# Gain segment glow
				ctrl.draw_rect(
					Rect2(prev_w, y0, diff, bar_h),
					Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, delta_flash * 0.85),
					true
				)
			else:
				# Loss ghost bar fading smoothly
				ctrl.draw_rect(
					Rect2(fill_w, y0, -diff, bar_h),
					Color(COLOR_AMBER.r, COLOR_AMBER.g, COLOR_AMBER.b, delta_flash * 0.72),
					true
				)


## Shared 0px 36-segment cyan RPM loading progress bar used across Race Select and Free Roam.
## Features per-segment ignition pop, precision top/bottom rails, laser leading cursor,
## quarter-mark ticks, and 100% overdrive sweep (pure lightweight 2D _draw(), WebGL2 safe).
static func draw_segmented_loading_bar(
	ctrl: Control,
	progress: float,
	elapsed: float,
	segment_count: int = 36,
	seg_flash: PackedFloat32Array = PackedFloat32Array(),
	ready_wave: float = -1.0
) -> void:
	var sz := ctrl.size
	if sz.x < 40.0 or sz.y < 14.0:
		return

	var segs := maxi(segment_count, 8)
	var top_pad := 4.0
	var bar_h := 14.0
	var gap := 3.0
	var seg_w := (sz.x - gap * float(segs - 1)) / float(segs)
	var frac := clampf(progress, 0.0, 1.0)
	var exact_fill := frac * float(segs)
	var sweep_pos := fmod(elapsed * 24.0, float(segs) + 14.0) - 7.0

	# Top 1px precision guard rail & bottom 1px housing rail
	ctrl.draw_rect(Rect2(0.0, 0.0, sz.x, 1.0), Color(0.42, 0.68, 0.78, 0.24), true)
	ctrl.draw_rect(
		Rect2(0.0, top_pad + bar_h + 4.0, sz.x, 1.0), Color(0.42, 0.62, 0.74, 0.36), true
	)

	# Soft trailing afterglow behind the active leading edge
	if frac > 0.01 and frac < 0.998:
		var lead_x := frac * sz.x
		var glow_w := minf(42.0, lead_x)
		var glow_steps := 4
		for g in range(glow_steps):
			var gt := float(g + 1) / float(glow_steps)
			var gw := glow_w * gt
			var ga := (1.0 - gt * 0.78) * 0.14
			ctrl.draw_rect(
				Rect2(lead_x - gw, top_pad - 1.0, gw, bar_h + 2.0),
				Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, ga),
				true
			)

	for i in range(segs):
		var x := float(i) * (seg_w + gap)
		var t := float(i) / float(maxi(segs - 1, 1))
		var seg_fill := clampf(exact_fill - float(i), 0.0, 1.0)
		var pop := seg_flash[i] if i < seg_flash.size() else 0.0

		# Crisp 0px unfilled segment track
		ctrl.draw_rect(
			Rect2(x, top_pad, seg_w, bar_h), Color(1.0, 1.0, 1.0, 0.12), true
		)
		if seg_fill > 0.01:
			var base_col := (
				COLOR_CYAN_DARK.lerp(COLOR_CYAN_MID, t / 0.5)
				if t < 0.5
				else COLOR_CYAN_MID.lerp(COLOR_CYAN, (t - 0.5) / 0.5)
			)
			var sweep_d := absf(float(i) - sweep_pos)
			var sheen := exp(-sweep_d * sweep_d * 0.14) * 0.42
			var tip_boost := 0.0
			if exact_fill < float(segs) and absf(float(i) - (exact_fill - 0.5)) < 1.2:
				tip_boost = 0.58
			elif frac >= 0.999:
				tip_boost = 0.24
			var ready_boost := 0.0
			if ready_wave >= 0.0 and ready_wave <= 1.5:
				var rw_d := absf(t - ready_wave)
				ready_boost = exp(-rw_d * rw_d * 64.0) * 0.85
			var white_mix := clampf(sheen + tip_boost + pop * 0.72 + ready_boost, 0.0, 0.96)
			var fill_col := base_col.lerp(Color(0.94, 1.0, 1.0, 1.0), white_mix)

			# Subtle 2px vertical ignition kick as each new segment lights up
			var kick := pop * 2.0
			ctrl.draw_rect(
				Rect2(x, top_pad - kick * 0.5, seg_w * seg_fill, bar_h + kick),
				fill_col,
				true
			)

	# Razor-sharp 2px vertical laser cursor at the leading edge
	if frac > 0.005 and frac < 0.998:
		var cx := clampf(frac * sz.x - 1.0, 0.0, sz.x - 2.0)
		ctrl.draw_rect(
			Rect2(cx, top_pad - 2.0, 2.0, bar_h + 4.0), Color(0.92, 1.0, 1.0, 0.96), true
		)

	# Sharp 0px quarter-mark ruler ticks (0%, 25%, 50%, 75%, 100%)
	for q in range(5):
		var qf := float(q) * 0.25
		var qx := clampf(sz.x * qf, 0.0, sz.x - 2.0)
		var lit := frac >= qf - 0.005
		var qcol := COLOR_CYAN if lit else Color(0.55, 0.69, 0.78, 0.38)
		var qh := 6.0 if lit else 4.0
		ctrl.draw_rect(Rect2(qx, top_pad + bar_h + 4.0, 2.0, qh), qcol, true)


## Shared symmetrical cyan editorial accent bar ([72px fade wing — 54px bar — 72px fade wing]).
## Also supports smooth morphing from left-aligned [40px bar >>>] when morph < 1.0.
static func draw_symmetrical_wings(
	ctrl: Control,
	elapsed: float,
	morph: float = 1.0,
	show_chevrons_when_left: bool = false
) -> void:
	var sz := ctrl.size
	var total_w := maxf(sz.x, 220.0)
	var cy := maxf(sz.y * 0.5, 5.0)
	var m := clampf(morph, 0.0, 1.0)
	var bar_w := lerpf(40.0, 54.0, m)
	var bar_x := lerpf(0.0, (total_w - bar_w) * 0.5, m)

	if m > 0.02:
		var wing_len := 72.0 * m
		var wing_gap := 10.0
		var segs := 8
		var seg_w := wing_len / float(segs)
		for i in range(segs):
			var frac := float(i + 1) / float(segs)
			var a := frac * 0.72 * m
			var col := Color(COLOR_CYAN.r, COLOR_CYAN.g, COLOR_CYAN.b, a)
			var lx := (bar_x - wing_gap - wing_len) + float(i) * seg_w
			ctrl.draw_rect(Rect2(lx, cy - 0.5, seg_w + 0.5, 1.0), col, true)
			var rx := (bar_x + bar_w + wing_gap) + float(segs - 1 - i) * seg_w
			ctrl.draw_rect(Rect2(rx, cy - 0.5, seg_w + 0.5, 1.0), col, true)

	ctrl.draw_rect(Rect2(bar_x, cy - 1.5, bar_w, 3.0), COLOR_CYAN, true)
	var p := fmod(elapsed * 0.78, 1.9)
	if p < 1.0:
		var px := bar_x + p * bar_w
		var x0 := clampf(px - 7.0, bar_x, bar_x + bar_w)
		var x1 := clampf(px + 7.0, bar_x, bar_x + bar_w)
		if x1 > x0:
			ctrl.draw_rect(
				Rect2(x0, cy - 1.5, x1 - x0, 3.0), Color(0.95, 1.0, 1.0, 0.94), true
			)

	if show_chevrons_when_left:
		var chev_a := clampf(1.0 - m * 2.2, 0.0, 1.0)
		if chev_a > 0.01:
			draw_chevrons(
				ctrl,
				Vector2(bar_x + bar_w + 11.0, cy),
				elapsed,
				COLOR_CYAN,
				3,
				0.78 * chev_a,
				9.0,
				3.6
			)


## Reusable 0px 36-segment telemetry loading module (live dot + >>> chevrons + status + % +
## segmented ignition bar + optional lightweight 4-stage milestone stepper).
## Shared identically by Race Select in-place loading and Free Roam loading.
class SegmentedLoadingModule:
	extends VBoxContainer

	const DEFAULT_WIDTH := 760.0
	const DEFAULT_SEGMENTS := 36

	var live_dot: ColorRect
	var chevron_fx: Control
	var status_label: Label
	var pct_label: Label
	var bar_canvas: Control
	var milestones_canvas: Control
	var segment_count: int = DEFAULT_SEGMENTS
	var target_progress: float = 0.0
	var displayed_progress: float = 0.0
	var _elapsed: float = 0.0
	var _body_font: Font = null
	var _seg_flash: PackedFloat32Array = PackedFloat32Array()
	var _last_lit_seg: int = -1
	var _ready_wave: float = -1.0
	var _milestone_labels: Array[String] = []
	var _milestone_thresholds: PackedFloat32Array = PackedFloat32Array()


	func setup(
		bar_width: float,
		body_font: Font,
		numeric_font: Font,
		initial_status: String = "正在异步加载场景资源…"
	) -> void:
		_body_font = body_font
		custom_minimum_size = Vector2(bar_width, 0.0)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_theme_constant_override("separation", 8)
		_seg_flash.resize(segment_count)
		_seg_flash.fill(0.0)

		var head_row := HBoxContainer.new()
		head_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head_row.add_theme_constant_override("separation", 12)
		add_child(head_row)

		var status_row := HBoxContainer.new()
		status_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		status_row.size_flags_vertical = Control.SIZE_SHRINK_END
		status_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		status_row.add_theme_constant_override("separation", 8)
		head_row.add_child(status_row)

		var dot_wrap := CenterContainer.new()
		dot_wrap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dot_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
		status_row.add_child(dot_wrap)

		live_dot = ColorRect.new()
		live_dot.custom_minimum_size = Vector2(10.0, 10.0)
		live_dot.color = UiMotionFx.COLOR_CYAN
		live_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dot_wrap.add_child(live_dot)

		chevron_fx = Control.new()
		chevron_fx.custom_minimum_size = Vector2(28.0, 16.0)
		chevron_fx.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		chevron_fx.mouse_filter = Control.MOUSE_FILTER_IGNORE
		chevron_fx.draw.connect(_draw_status_chevrons)
		status_row.add_child(chevron_fx)

		status_label = Label.new()
		status_label.text = initial_status
		status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		status_label.clip_text = true
		status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		status_label.add_theme_font_override("font", body_font)
		status_label.add_theme_font_size_override("font_size", 25)
		status_label.add_theme_color_override("font_color", Color(0.89, 0.93, 0.97, 0.94))
		status_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.62))
		status_label.add_theme_constant_override("shadow_offset_y", 1)
		status_row.add_child(status_label)

		pct_label = Label.new()
		pct_label.text = "00%"
		pct_label.size_flags_vertical = Control.SIZE_SHRINK_END
		pct_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		pct_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pct_label.add_theme_font_override("font", numeric_font)
		pct_label.add_theme_font_size_override("font_size", 38)
		pct_label.add_theme_color_override("font_color", Color.WHITE)
		pct_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.55))
		pct_label.add_theme_constant_override("shadow_offset_y", 2)
		head_row.add_child(pct_label)

		bar_canvas = Control.new()
		bar_canvas.name = "SegmentedLoadingBar"
		bar_canvas.custom_minimum_size = Vector2(0.0, 32.0)
		bar_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar_canvas.draw.connect(_draw_bar)
		add_child(bar_canvas)

		milestones_canvas = Control.new()
		milestones_canvas.name = "MilestoneStepper"
		milestones_canvas.custom_minimum_size = Vector2(0.0, 42.0)
		milestones_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		milestones_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
		milestones_canvas.visible = false
		milestones_canvas.draw.connect(_draw_milestones)
		add_child(milestones_canvas)


	func set_milestones(labels: Array[String], thresholds: PackedFloat32Array) -> void:
		_milestone_labels = labels
		_milestone_thresholds = thresholds
		if milestones_canvas != null:
			milestones_canvas.visible = not labels.is_empty()
			milestones_canvas.queue_redraw()


	func reset(initial_progress: float, status: String) -> void:
		var clamped := clampf(initial_progress, 0.0, 1.0)
		target_progress = clamped
		displayed_progress = clamped
		_seg_flash.resize(segment_count)
		_seg_flash.fill(0.0)
		_last_lit_seg = int(floor(clamped * float(segment_count))) - 1
		_ready_wave = -1.0
		if status_label != null:
			status_label.text = status
		if pct_label != null:
			var pct_int := int(roundf(clamped * 100.0))
			pct_label.text = "%02d%%" % pct_int
			pct_label.add_theme_color_override(
				"font_color", UiMotionFx.COLOR_CYAN if pct_int >= 100 else Color.WHITE
			)
		if bar_canvas != null:
			bar_canvas.queue_redraw()
		if milestones_canvas != null and milestones_canvas.visible:
			milestones_canvas.queue_redraw()


	func set_progress(progress: float, status: String = "") -> void:
		target_progress = maxf(target_progress, clampf(progress, 0.0, 1.0))
		if not status.is_empty() and status_label != null:
			status_label.text = status


	func set_progress_immediate(progress: float, status: String = "") -> void:
		var clamped := clampf(progress, 0.0, 1.0)
		target_progress = clamped
		displayed_progress = clamped
		_last_lit_seg = int(floor(clamped * float(segment_count))) - 1
		if clamped >= 0.999 and _ready_wave < 0.0:
			_ready_wave = 0.0
		if pct_label != null:
			var pct_int := int(roundf(clamped * 100.0))
			pct_label.text = "%02d%%" % pct_int
			pct_label.add_theme_color_override(
				"font_color", UiMotionFx.COLOR_CYAN if pct_int >= 100 else Color.WHITE
			)
		if not status.is_empty() and status_label != null:
			status_label.text = status
		if bar_canvas != null:
			bar_canvas.queue_redraw()
		if milestones_canvas != null and milestones_canvas.visible:
			milestones_canvas.queue_redraw()


	func tick(delta: float, elapsed: float) -> void:
		# Clamp visual delta so occasional heavy load frames never cause harsh jump/teleport
		var vis_dt := minf(delta, 0.033)
		_elapsed = elapsed
		var lerp_rate := 1.0 - exp(-11.0 * vis_dt)
		displayed_progress = lerpf(displayed_progress, target_progress, lerp_rate)
		if absf(target_progress - displayed_progress) < 0.002:
			displayed_progress = target_progress

		# Trigger crisp per-segment ignition flash whenever new segments cross into lit state
		if _seg_flash.size() != segment_count:
			_seg_flash.resize(segment_count)
			_seg_flash.fill(0.0)
		var cur_lit := int(floor(clampf(displayed_progress, 0.0, 1.0) * float(segment_count))) - 1
		if cur_lit > _last_lit_seg:
			for s in range(maxi(_last_lit_seg + 1, 0), mini(cur_lit + 1, segment_count)):
				_seg_flash[s] = 1.0
			_last_lit_seg = cur_lit
		var decay := exp(-7.2 * vis_dt)
		for i in range(_seg_flash.size()):
			if _seg_flash[i] > 0.005:
				_seg_flash[i] *= decay
			elif _seg_flash[i] > 0.0:
				_seg_flash[i] = 0.0

		# 100% READY fast cyan-white overdrive sweep across all 36 segments
		if displayed_progress >= 0.999 and _ready_wave < 0.0:
			_ready_wave = 0.0
		if _ready_wave >= 0.0 and _ready_wave <= 1.5:
			_ready_wave += vis_dt * 4.8

		var pct_int := int(roundf(clampf(displayed_progress, 0.0, 1.0) * 100.0))
		if pct_label != null:
			pct_label.text = "%02d%%" % pct_int
			if pct_int >= 100:
				pct_label.add_theme_color_override("font_color", UiMotionFx.COLOR_CYAN)
		if live_dot != null:
			var blink := 0.35 + 0.65 * (0.5 + 0.5 * sin(elapsed * 6.2))
			var c := UiMotionFx.COLOR_CYAN
			live_dot.color = Color(c.r, c.g, c.b, blink)
		if chevron_fx != null and visible:
			chevron_fx.queue_redraw()
		if bar_canvas != null and visible:
			bar_canvas.queue_redraw()
		if milestones_canvas != null and milestones_canvas.visible and visible:
			milestones_canvas.queue_redraw()


	func set_bar_width(w: float) -> void:
		custom_minimum_size = Vector2(w, 0.0)
		size = Vector2(w, get_combined_minimum_size().y)


	func get_target_progress() -> float:
		return target_progress


	func get_displayed_progress() -> float:
		return displayed_progress


	func get_status_text() -> String:
		return status_label.text if status_label != null else ""


	func _draw_status_chevrons() -> void:
		UiMotionFx.draw_chevrons(
			chevron_fx, Vector2(1.0, chevron_fx.size.y * 0.5), _elapsed, UiMotionFx.COLOR_CYAN, 3, 0.80, 7.2, 3.0
		)


	func _draw_bar() -> void:
		UiMotionFx.draw_segmented_loading_bar(
			bar_canvas, displayed_progress, _elapsed, segment_count, _seg_flash, _ready_wave
		)


	func _draw_milestones() -> void:
		var count := _milestone_labels.size()
		if count <= 0 or _body_font == null:
			return
		var sz := milestones_canvas.size
		if sz.x < 120.0 or sz.y < 14.0:
			return
		var gap := 8.0
		var cell_w := (sz.x - gap * float(count - 1)) / float(count)
		var cell_h := sz.y
		var frac := clampf(displayed_progress, 0.0, 1.0)
		var cyan := UiMotionFx.COLOR_CYAN

		for i in range(count):
			var x := float(i) * (cell_w + gap)
			var start_p := _milestone_thresholds[i] if i < _milestone_thresholds.size() else float(i) / float(count)
			var end_p := (
				_milestone_thresholds[i + 1]
				if (i + 1) < _milestone_thresholds.size()
				else 1.0
			)
			var is_done := frac >= end_p - 0.005 or frac >= 0.998
			var is_active := (not is_done) and frac >= start_p - 0.005
			var cell_rect := Rect2(x, 0.0, cell_w, cell_h)

			if is_done:
				milestones_canvas.draw_rect(cell_rect, Color(0.055, 0.130, 0.155, 0.78), true)
				milestones_canvas.draw_rect(Rect2(x, 0.0, 3.0, cell_h), cyan, true)
				milestones_canvas.draw_rect(
					Rect2(x, cell_h - 1.5, cell_w, 1.5), Color(cyan.r, cyan.g, cyan.b, 0.65), true
				)
			elif is_active:
				var pulse := 0.55 + 0.45 * (0.5 + 0.5 * sin(_elapsed * 7.2))
				milestones_canvas.draw_rect(cell_rect, Color(0.050, 0.078, 0.118, 0.84), true)
				milestones_canvas.draw_rect(
					Rect2(x, 0.0, 3.0, cell_h), Color(cyan.r, cyan.g, cyan.b, pulse), true
				)
				var span := maxf(end_p - start_p, 0.01)
				var local_p := clampf((frac - start_p) / span, 0.05, 1.0)
				milestones_canvas.draw_rect(
					Rect2(x, cell_h - 2.0, cell_w * local_p, 2.0), cyan, true
				)
			else:
				milestones_canvas.draw_rect(cell_rect, Color(0.045, 0.062, 0.092, 0.52), true)
				milestones_canvas.draw_rect(
					Rect2(x, 0.0, 2.0, cell_h), Color(0.45, 0.56, 0.68, 0.30), true
				)

			# Small crisp 0px status square on the right of each milestone cell
			var dot_sz := 6.0
			var dot_pos := Vector2(x + cell_w - 13.0, (cell_h - dot_sz) * 0.5)
			if is_done:
				milestones_canvas.draw_rect(Rect2(dot_pos, Vector2(dot_sz, dot_sz)), cyan, true)
			elif is_active:
				var dp := 0.40 + 0.60 * (0.5 + 0.5 * sin(_elapsed * 7.2))
				milestones_canvas.draw_rect(
					Rect2(dot_pos, Vector2(dot_sz, dot_sz)), Color(cyan.r, cyan.g, cyan.b, dp), true
				)
			else:
				milestones_canvas.draw_rect(
					Rect2(dot_pos, Vector2(dot_sz, dot_sz)), Color(0.50, 0.60, 0.70, 0.30), true
				)

			var txt_col := (
				cyan
				if is_done
				else (Color.WHITE if is_active else Color(0.64, 0.72, 0.80, 0.66))
			)
			var fsz := 21
			var baseline_y := (cell_h + float(fsz) * 0.72) * 0.5
			milestones_canvas.draw_string(
				_body_font,
				Vector2(x + 11.0, baseline_y),
				_milestone_labels[i],
				HORIZONTAL_ALIGNMENT_LEFT,
				cell_w - 28.0,
				fsz,
				txt_col
			)
