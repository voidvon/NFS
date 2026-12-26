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
	var bar_h := 7.0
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
