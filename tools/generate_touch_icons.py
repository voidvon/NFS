#!/usr/bin/env python3
"""Generate crisp 1:1 supersampled touch button icons for TouchControls.

Outputs transparent RGBA PNGs into assets/ui/touch/:
  - icon_steer_left.png   (256x264, aspect 135:139)
  - icon_steer_right.png  (256x264, horizontal mirror of left)
  - icon_brake.png        (256x256, 106x106 circle coordinate space)
  - icon_drift.png        (256x256, 106x106 circle coordinate space)
  - icon_nitro.png        (256x256, 106x106 circle coordinate space)
"""

from __future__ import annotations

import math
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

REPO_ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = REPO_ROOT / "assets" / "ui" / "touch"


def _add_drop_shadow(
    img: Image.Image,
    offset: tuple[float, float] = (0.0, 3.0),
    blur_radius: float = 5.0,
    opacity: float = 0.28,
) -> Image.Image:
    w, h = img.size
    alpha = img.split()[3]
    shadow_alpha = alpha.point(lambda a: int(a * opacity))
    shadow = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    ox, oy = int(round(offset[0])), int(round(offset[1]))
    shadow.paste((0, 0, 0, 255), (ox, oy), shadow_alpha)
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=blur_radius))
    return Image.alpha_composite(shadow, img)


def _apply_vertical_gradient(
    mask_l: Image.Image,
    top_rgba: tuple[int, int, int, int],
    bot_rgba: tuple[int, int, int, int],
    y0: float,
    y1: float,
) -> Image.Image:
    w, h = mask_l.size
    m = np.array(mask_l, dtype=np.float32) / 255.0
    ys = np.linspace(0.0, float(h - 1), h, dtype=np.float32)[:, None]
    t = np.clip((ys - y0) / max(y1 - y0, 1.0), 0.0, 1.0)
    out = np.zeros((h, w, 4), dtype=np.float32)
    for c in range(4):
        col_v = top_rgba[c] * (1.0 - t) + bot_rgba[c] * t
        out[:, :, c] = col_v
    out[:, :, 3] *= m
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), mode="RGBA")


def _sample_cubic(
    p0: tuple[float, float],
    p1: tuple[float, float],
    p2: tuple[float, float],
    p3: tuple[float, float],
    steps: int = 48,
) -> list[tuple[float, float]]:
    pts: list[tuple[float, float]] = []
    for i in range(steps + 1):
        t = i / steps
        mt = 1.0 - t
        x = (
            mt * mt * mt * p0[0]
            + 3.0 * mt * mt * t * p1[0]
            + 3.0 * mt * t * t * p2[0]
            + t * t * t * p3[0]
        )
        y = (
            mt * mt * mt * p0[1]
            + 3.0 * mt * mt * t * p1[1]
            + 3.0 * mt * t * t * p2[1]
            + t * t * t * p3[1]
        )
        pts.append((x, y))
    return pts


def _rounded_polygon_mask(
    size: tuple[int, int],
    verts: list[tuple[float, float]],
    radius: float,
) -> Image.Image:
    """Exact rounded convex polygon mask via inset half-plane SDF."""
    w, h = size
    # Vertices in clockwise order in screen space (y down).
    # Compute outward normals and inset lines by radius.
    n = len(verts)
    normals: list[tuple[float, float]] = []
    consts: list[float] = []
    for i in range(n):
        ax, ay = verts[i]
        bx, by = verts[(i + 1) % n]
        ex, ey = bx - ax, by - ay
        el = math.hypot(ex, ey)
        # For CW polygon in y-down screen space, outward normal is (ey, -ex) / el
        nx, ny = ey / el, -ex / el
        c = ax * nx + ay * ny - radius
        normals.append((nx, ny))
        consts.append(c)

    # Intersect adjacent inset lines to find inset polygon vertices.
    inset_verts: list[tuple[float, float]] = []
    for i in range(n):
        n1x, n1y = normals[i]
        c1 = consts[i]
        n2x, n2y = normals[(i + 1) % n]
        c2 = consts[(i + 1) % n]
        det = n1x * n2y - n1y * n2x
        ix = (c1 * n2y - c2 * n1y) / det
        iy = (n1x * c2 - n2x * c1) / det
        inset_verts.append((ix, iy))

    ys, xs = np.mgrid[0:h, 0:w].astype(np.float32)
    inside = np.ones((h, w), dtype=bool)
    for (nx, ny), c in zip(normals, consts):
        inside &= (xs * nx + ys * ny) <= c

    min_d2 = np.full((h, w), 1e18, dtype=np.float32)
    for i in range(n):
        ax, ay = inset_verts[i]
        bx, by = inset_verts[(i + 1) % n]
        vx, vy = bx - ax, by - ay
        wx, wy = xs - ax, ys - ay
        t = np.clip((wx * vx + wy * vy) / (vx * vx + vy * vy + 1e-8), 0.0, 1.0)
        dx = wx - vx * t
        dy = wy - vy * t
        d2 = dx * dx + dy * dy
        min_d2 = np.minimum(min_d2, d2)

    d = np.sqrt(min_d2)
    sdf = np.where(inside, -d, d) - radius
    alpha = np.clip(0.5 - sdf, 0.0, 1.0)
    return Image.fromarray((alpha * 255.0).astype(np.uint8), mode="L")


def _draw_chevron_with_rim(
    ss_w: int,
    ss_h: int,
    pts: list[tuple[float, float]],
    fill_top: tuple[int, int, int, int],
    fill_bot: tuple[int, int, int, int],
    rim_top: tuple[int, int, int, int],
    rim_bot: tuple[int, int, int, int],
    rim_width: float,
) -> Image.Image:
    # Fill mask
    fill_mask = Image.new("L", (ss_w, ss_h), 0)
    ImageDraw.Draw(fill_mask).polygon(pts, fill=255)
    y_min = min(p[1] for p in pts)
    y_max = max(p[1] for p in pts)
    fill_img = _apply_vertical_gradient(fill_mask, fill_top, fill_bot, y_min, y_max)

    # Crisp rim along polygon perimeter (clipped inside + slight AA edge)
    rim_mask = Image.new("L", (ss_w, ss_h), 0)
    draw_r = ImageDraw.Draw(rim_mask)
    w_px = max(2, int(round(rim_width)))
    closed = pts + [pts[0]]
    draw_r.line(closed, fill=255, width=w_px, joint="curve")
    # Crisp sharp miter corners by drawing filled circles only minimally or keeping line crisp
    # Mask rim to inside+1px of chevron so inner/outer silhouette stays razor sharp
    rim_img = _apply_vertical_gradient(rim_mask, rim_top, rim_bot, y_min, y_max)
    return Image.alpha_composite(fill_img, rim_img)


def generate_steer_icons() -> tuple[Image.Image, Image.Image]:
    # Reference button box: 135 x 139 px -> output 256 x 264, supersampled 4x (1024 x 1056)
    out_w, out_h = 256, 264
    ss = 4
    w, h = out_w * ss, out_h * ss
    sx = w / 135.0
    sy = h / 139.0

    def p(x: float, y: float) -> tuple[float, float]:
        return (x * sx, y * sy)

    # Front (left) larger chevron — exact reference coords in 135x139 space:
    front_pts = [
        p(37.0, 69.5),
        p(74.5, 31.0),
        p(74.5, 46.5),
        p(51.5, 69.5),
        p(74.5, 92.5),
        p(74.5, 108.0),
    ]
    # Trailing (right) slightly smaller & softer chevron:
    back_pts = [
        p(66.5, 69.5),
        p(96.5, 39.0),
        p(96.5, 52.0),
        p(79.3, 69.5),
        p(96.5, 87.0),
        p(96.5, 100.0),
    ]

    canvas = Image.new("RGBA", (w, h), (0, 0, 0, 0))

    back_img = _draw_chevron_with_rim(
        w,
        h,
        back_pts,
        fill_top=(224, 230, 238, 114),
        fill_bot=(190, 198, 208, 82),
        rim_top=(255, 255, 255, 178),
        rim_bot=(230, 236, 244, 138),
        rim_width=1.40 * sx,
    )
    front_img = _draw_chevron_with_rim(
        w,
        h,
        front_pts,
        fill_top=(244, 248, 254, 184),
        fill_bot=(206, 213, 222, 134),
        rim_top=(255, 255, 255, 232),
        rim_bot=(238, 243, 250, 196),
        rim_width=1.55 * sx,
    )

    canvas = Image.alpha_composite(canvas, back_img)
    canvas = Image.alpha_composite(canvas, front_img)
    canvas = _add_drop_shadow(canvas, offset=(0.0, 1.5 * sy), blur_radius=2.2 * sx, opacity=0.22)

    left_icon = canvas.resize((out_w, out_h), Image.Resampling.LANCZOS)
    right_icon = left_icon.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
    return left_icon, right_icon


def generate_brake_icon() -> Image.Image:
    # Reference circle box: 106 x 106 -> output 256 x 256, supersampled 4x (1024 x 1024)
    out_sz = 256
    ss = 4
    sz = out_sz * ss
    s = sz / 106.0

    # Inverted rounded trapezoid centered at (53, 51.5)
    # Top edge y=35.5, x in [20.5, 85.5] (width 65)
    # Bottom edge y=68.0, x in [31.5, 74.5] (width 43)
    verts = [
        (20.5 * s, 35.5 * s),
        (85.5 * s, 35.5 * s),
        (74.5 * s, 68.0 * s),
        (31.5 * s, 68.0 * s),
    ]
    pedal_mask = _rounded_polygon_mask((sz, sz), verts, radius=6.0 * s)

    # Three tapered horizontal stadium cutouts
    cut_mask = Image.new("L", (sz, sz), 0)
    draw_c = ImageDraw.Draw(cut_mask)
    slots = [
        (43.4, 46.5, 3.6),
        (51.8, 39.0, 3.6),
        (60.2, 31.5, 3.6),
    ]
    for cy_ref, sw_ref, sh_ref in slots:
        x0 = (53.0 - sw_ref * 0.5) * s
        x1 = (53.0 + sw_ref * 0.5) * s
        y0 = (cy_ref - sh_ref * 0.5) * s
        y1 = (cy_ref + sh_ref * 0.5) * s
        draw_c.rounded_rectangle([x0, y0, x1, y1], radius=sh_ref * 0.5 * s, fill=255)

    # Subtract cutouts cleanly from pedal mask
    p_arr = np.array(pedal_mask, dtype=np.float32)
    c_arr = np.array(cut_mask, dtype=np.float32)
    final_m = np.clip(p_arr - c_arr, 0.0, 255.0).astype(np.uint8)
    final_mask = Image.fromarray(final_m, mode="L")

    # Subtle pearlescent metallic gradient (bright white top -> soft silver bottom)
    pedal_img = _apply_vertical_gradient(
        final_mask,
        top_rgba=(255, 255, 255, 240),
        bot_rgba=(210, 215, 222, 198),
        y0=35.0 * s,
        y1=68.5 * s,
    )

    # Subtle bright top bevel highlight inside the pedal silhouette
    bevel_shift = Image.new("L", (sz, sz), 0)
    bevel_shift.paste(final_mask, (0, int(round(1.4 * s))))
    bevel_edge = np.clip(
        np.array(final_mask, dtype=np.float32) - np.array(bevel_shift, dtype=np.float32),
        0.0,
        255.0,
    )
    bevel_rgba = np.zeros((sz, sz, 4), dtype=np.uint8)
    bevel_rgba[:, :, 0:3] = 255
    bevel_rgba[:, :, 3] = np.clip(bevel_edge * 0.55, 0, 255).astype(np.uint8)
    pedal_img = Image.alpha_composite(pedal_img, Image.fromarray(bevel_rgba, mode="RGBA"))

    pedal_img = _add_drop_shadow(pedal_img, offset=(0.0, 1.8 * s), blur_radius=2.6 * s, opacity=0.30)
    return pedal_img.resize((out_sz, out_sz), Image.Resampling.LANCZOS)


def generate_drift_icon() -> Image.Image:
    # Reference circle box: 106 x 106 -> output 256 x 256, supersampled 4x (1024 x 1024)
    out_sz = 256
    ss = 4
    sz = out_sz * ss
    s = sz / 106.0

    def sc(pts: list[tuple[float, float]]) -> list[tuple[float, float]]:
        return [(x * s, y * s) for x, y in pts]

    # Left sweeping S-curve tire skid mark (with sleek V-notch motion tail at bottom)
    left_outer = _sample_cubic((61.5, 22.8), (37.5, 24.5), (36.0, 31.8), (47.0, 38.2), 40)
    left_outer += _sample_cubic((47.0, 38.2), (59.5, 45.0), (54.5, 57.5), (18.0, 72.8), 48)[1:]

    left_inner_rev = _sample_cubic((45.0, 74.2), (65.5, 58.2), (68.5, 44.5), (52.5, 36.2), 48)
    left_inner_rev += _sample_cubic((52.5, 36.2), (43.8, 31.2), (46.8, 25.2), (62.6, 23.1), 40)[1:]

    # Build left ribbon polygon with sharp motion notch at bottom
    left_poly = (
        left_outer
        + [(28.5, 73.2), (51.0, 56.5), (37.5, 74.2), (45.0, 74.2)]
        + left_inner_rev[1:]
    )

    # Right parallel sweeping S-curve tire skid mark (wider foreground sweep + V-notch tail)
    right_outer = _sample_cubic((64.2, 23.0), (50.0, 25.5), (50.2, 31.2), (60.5, 36.8), 40)
    right_outer += _sample_cubic((60.5, 36.8), (76.2, 45.0), (72.0, 59.5), (54.5, 74.2), 48)[1:]

    right_inner_rev = _sample_cubic((76.0, 74.2), (87.5, 56.2), (83.2, 40.8), (65.2, 33.8), 48)
    right_inner_rev += _sample_cubic((65.2, 33.8), (55.0, 29.6), (57.0, 25.0), (65.8, 23.2), 40)[1:]

    right_poly = (
        right_outer
        + [(62.0, 74.2), (72.5, 57.5), (68.8, 74.2), (76.0, 74.2)]
        + right_inner_rev[1:]
    )

    mask = Image.new("L", (sz, sz), 0)
    draw = ImageDraw.Draw(mask)
    draw.polygon(sc(left_poly), fill=255)
    draw.polygon(sc(right_poly), fill=255)

    # Apply smooth pearlescent gradient + soft fade at the bottom-most motion streaks
    m_arr = np.array(mask, dtype=np.float32) / 255.0
    ys = np.linspace(0.0, float(sz - 1), sz, dtype=np.float32)[:, None]
    xs = np.linspace(0.0, float(sz - 1), sz, dtype=np.float32)[None, :]

    # Vertical color gradient
    t_v = np.clip((ys - 22.0 * s) / (52.0 * s), 0.0, 1.0)
    # Softly feather bottom trailing ends (y > 56*s) and far-left wispy tip (x < 36*s)
    fade_bot = 1.0 - 0.44 * np.clip((ys - 56.0 * s) / (19.0 * s), 0.0, 1.0) ** 1.25
    fade_left_tip = 1.0 - 0.62 * np.clip((35.0 * s - xs) / (17.0 * s), 0.0, 1.0) ** 1.2

    out = np.zeros((sz, sz, 4), dtype=np.float32)
    out[:, :, 0] = 255.0 * (1.0 - t_v) + 226.0 * t_v
    out[:, :, 1] = 255.0 * (1.0 - t_v) + 230.0 * t_v
    out[:, :, 2] = 255.0 * (1.0 - t_v) + 236.0 * t_v
    out[:, :, 3] = (248.0 * (1.0 - t_v) + 215.0 * t_v) * m_arr * fade_bot * fade_left_tip

    drift_img = Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), mode="RGBA")
    drift_img = _add_drop_shadow(drift_img, offset=(0.0, 1.6 * s), blur_radius=2.4 * s, opacity=0.28)
    return drift_img.resize((out_sz, out_sz), Image.Resampling.LANCZOS)


def generate_nitro_icon() -> Image.Image:
    # Reference circle box: 106 x 106 -> output 256 x 256, supersampled 4x (1024 x 1024)
    out_sz = 256
    ss = 4
    sz = out_sz * ss
    s = sz / 106.0

    # Draw upright bottle in local centered space, then rotate 41 deg CW to upper-right!
    # Center of upright work canvas:
    cx, cy = sz * 0.5, sz * 0.5
    mask = Image.new("L", (sz, sz), 0)
    draw = ImageDraw.Draw(mask)

    # 1. Bottle tank body (rounded bottom + tapered shoulders into short neck)
    half_w = 13.4
    bot_y = 27.5
    shoulder_start_y = -6.0
    neck_top_y = -17.5
    neck_hw = 5.4

    # Right half from top-neck to bottom-center
    right_side: list[tuple[float, float]] = [(0.0, neck_top_y), (neck_hw, neck_top_y)]
    right_side += _sample_cubic(
        (neck_hw, neck_top_y + 1.0),
        (neck_hw + 0.6, -13.5),
        (half_w, -13.0),
        (half_w, shoulder_start_y),
        28,
    )
    # Right side straight down to rounded bottom corner
    br_r = 5.5
    right_side.append((half_w, bot_y - br_r))
    for i in range(1, 17):
        ang = 0.0 + (math.pi * 0.5) * (i / 16.0)
        right_side.append((half_w - br_r + math.cos(ang) * br_r, bot_y - br_r + math.sin(ang) * br_r))
    right_side.append((0.0, bot_y))

    # Mirror for left side
    left_side = [(-x, y) for (x, y) in reversed(right_side[1:-1])]
    body_pts = [(cx + x * s, cy + y * s) for (x, y) in (right_side + left_side)]
    draw.polygon(body_pts, fill=255)

    # 2. Collar ring (crisp gap above neck_top_y)
    col_hw = 8.4
    col_y0, col_y1 = -23.8, -19.2
    draw.rounded_rectangle(
        [cx - col_hw * s, cy + col_y0 * s, cx + col_hw * s, cy + col_y1 * s],
        radius=1.4 * s,
        fill=255,
    )

    # 3. Valve cap (crisp gap above collar)
    cap_hw = 5.0
    cap_y0, cap_y1 = -31.2, -25.6
    draw.rounded_rectangle(
        [cx - cap_hw * s, cy + cap_y0 * s, cx + cap_hw * s, cy + cap_y1 * s],
        radius=1.3 * s,
        fill=255,
    )

    # 4. Sharp lightning bolt cutout inside tank body (aligned steeply along bottle axis)
    bolt = [
        (0.5, -9.8),
        (-6.2, 6.2),
        (-0.5, 5.2),
        (-1.2, 20.2),
        (6.4, 3.2),
        (0.6, 4.2),
    ]
    bolt_pts = [(cx + x * s, cy + y * s) for (x, y) in bolt]
    draw.polygon(bolt_pts, fill=0)

    # Rotate 40 deg clockwise (PIL rotate is CCW, so -40.0)
    rot_mask = mask.rotate(-40.0, resample=Image.Resampling.BICUBIC, expand=False)

    # Shift slightly to exact reference visual center
    dx_px = int(round(1.0 * s))
    dy_px = int(round(-3.0 * s))
    shifted_mask = Image.new("L", (sz, sz), 0)
    shifted_mask.paste(rot_mask, (dx_px, dy_px))

    # Diagonal metallic pearlescent gradient (brightest upper-right -> soft silver lower-left)
    m_arr = np.array(shifted_mask, dtype=np.float32) / 255.0
    ys = np.linspace(0.0, float(sz - 1), sz, dtype=np.float32)[:, None]
    xs = np.linspace(0.0, float(sz - 1), sz, dtype=np.float32)[None, :]
    # Progress from upper-right (76, 22) to lower-left (30, 74)
    t_diag = np.clip(((76.0 * s - xs) * 0.65 + (ys - 22.0 * s) * 0.75) / (68.0 * s), 0.0, 1.0)
    out = np.zeros((sz, sz, 4), dtype=np.float32)
    out[:, :, 0] = 255.0 * (1.0 - t_diag) + 206.0 * t_diag
    out[:, :, 1] = 255.0 * (1.0 - t_diag) + 212.0 * t_diag
    out[:, :, 2] = 255.0 * (1.0 - t_diag) + 220.0 * t_diag
    out[:, :, 3] = (246.0 * (1.0 - t_diag) + 196.0 * t_diag) * m_arr

    nitro_img = Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), mode="RGBA")
    nitro_img = _add_drop_shadow(nitro_img, offset=(0.0, 1.6 * s), blur_radius=2.4 * s, opacity=0.28)
    return nitro_img.resize((out_sz, out_sz), Image.Resampling.LANCZOS)


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    left_ic, right_ic = generate_steer_icons()
    brake_ic = generate_brake_icon()
    drift_ic = generate_drift_icon()
    nitro_ic = generate_nitro_icon()

    outputs = {
        "icon_steer_left.png": left_ic,
        "icon_steer_right.png": right_ic,
        "icon_brake.png": brake_ic,
        "icon_drift.png": drift_ic,
        "icon_nitro.png": nitro_ic,
    }
    for fname, img in outputs.items():
        path = OUT_DIR / fname
        img.save(path, format="PNG", optimize=True)
        print(f"Wrote {path.relative_to(REPO_ROOT)} ({img.size[0]}x{img.size[1]}, {path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()
