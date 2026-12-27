#!/usr/bin/env python3
"""Generate high-craft 2048x2048 motorsport liveries & upgraded PBR GLBs for all
remaining NFS: Most Wanted (2005) vehicles in the showcase:

1. BMWM3GTR  — BMW Motorsport 24H Nürburgring #42
               Pearl Alpine White + vector-SDF official BMW_24 upgraded to authentic
               3-stripe BMW M Motorsport swoop (Sky Blue / Royal Blue / M Red),
               carbon rocker skirt, forward-reading #42 door plates, ultra-fine dark
               2x2 twill carbon roof & wing, custom 'M3 GTR 42' plate.
2. 911GT2    — Porsche 911 GT2 Weissach Clubsport #96
               Lava Orange + satin carbon-weave center bonnet/roof/deck stripe with
               twin white pinstripes, sculpted carbon lower aero wedge sweeping into
               side intakes, forward-reading #96 door plates & GT2 CLUBSPORT script,
               ultra-fine dark 2x2 twill carbon GT wing & mirrors, custom '911 GT2 96' plate.
3. 911TURBO  — Porsche 911 Turbo S Le Mans Works Heritage #17
               Pearl Motorsport White upper / Deep Midnight Cobalt lower separated by
               Championship Gold & Racing Crimson twin beltline ribbons, centerline
               heritage stripe flowing onto Turbo S whale-tail, forward-reading #17
               door & hood plates + TURBO S gold script, custom '996 TURBO' plate.
4. 997S      — Porsche 911 Carrera S Stuttgart Cup Emerald Edition #07
               Liquid Metallic Stuttgart Racing Emerald + asymmetric Champagne Gold &
               Alpine White offset racing stripes, Porsche checkered/sliced CARRERA S
               lower side stripe, vintage-modern white #07 door & hood roundels,
               satin carbon rear ducktail lip & mirror caps, custom '997 S 07' plate.

Also upgrades all 4 cars' shared PBR materials (crystal-clear HEADLIGHTGLASS &
CLEARPLASTIC, gleaming forged MAGSILVER wheels, deep matte RUBBER tires, darkened
DOORLINE panel shut-lines, and compact 512x512 dark 2x2 twill CARBONFIBRE replacing
the bloated 2.87 MB legacy grey PNG).
"""

from __future__ import annotations

import argparse
import io
import json
import math
import pathlib
import struct
import sys
from collections import defaultdict
from typing import Callable, Dict, List, Optional, Tuple

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tools"))

import apply_bmw_m3_gtr_livery as bmw_hero  # noqa: E402
from convert_car import (  # noqa: E402
    _align4,
    _classify_shader,
    _image_has_transparency,
    _image_is_blank,
    _normalize,
    _parse_mtl,
    _parse_obj_objects,
    _should_include_object,
    _zup_to_yup,
    install_tailslab_hook,
)

SOURCE_CARS_DIR = pathlib.Path(
    "/Users/voidvon/Downloads/games/Need for Speed Most Wanted C/CARS"
)
FONT_DIR_NFS17 = pathlib.Path(
    "/Users/voidvon/Downloads/games/极品飞车17/extracted/apk_assets/published/fonts"
)
FONT_DIR_REPO = ROOT / "assets" / "fonts"

SKIN_SIZE = 2048

# Part IDs tagged during 3D-to-UV rasterization
PART_BODY = 1
PART_HOOD = 2
PART_MIRROR = 3
PART_SPOILER = 4
PART_BASE = 5


# ---------------------------------------------------------------------------
# Typography & Math Helpers
# ---------------------------------------------------------------------------

def load_font(size: int, style: str = "bold_italic") -> ImageFont.FreeTypeFont:
    if style == "bold_italic":
        candidates = [
            FONT_DIR_NFS17 / "gothamboldita.ttf",
            FONT_DIR_REPO / "ChakraPetch-BoldItalic.ttf",
            FONT_DIR_NFS17 / "gothamblack.ttf",
        ]
    elif style == "black":
        candidates = [
            FONT_DIR_NFS17 / "gothamblack.ttf",
            FONT_DIR_NFS17 / "gothambold.ttf",
            FONT_DIR_REPO / "ChakraPetch-BoldItalic.ttf",
        ]
    elif style == "tech":
        candidates = [
            FONT_DIR_REPO / "ChakraPetch-BoldItalic.ttf",
            FONT_DIR_NFS17 / "gothamboldita.ttf",
            FONT_DIR_NFS17 / "gothamblack.ttf",
        ]
    elif style == "wide":
        candidates = [
            FONT_DIR_REPO / "Michroma-Regular.ttf",
            FONT_DIR_NFS17 / "gothambold.ttf",
        ]
    else:
        candidates = [
            FONT_DIR_NFS17 / "gothambold.ttf",
            FONT_DIR_NFS17 / "gothamblack.ttf",
        ]
    candidates.extend([
        pathlib.Path("/System/Library/Fonts/Supplemental/Arial Black.ttf"),
        pathlib.Path("/System/Library/Fonts/Helvetica.ttc"),
    ])
    for p in candidates:
        if p.exists():
            try:
                return ImageFont.truetype(str(p), size)
            except Exception:
                pass
    return ImageFont.load_default()


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def mix_col(dst: np.ndarray, col: np.ndarray, alpha: np.ndarray) -> np.ndarray:
    a = np.clip(alpha, 0.0, 1.0)[..., None]
    return dst * (1.0 - a) + col[None, None, :] * a


def _img_to_png_bytes(im: Image.Image) -> bytes:
    buf = io.BytesIO()
    im.save(buf, format="PNG", optimize=True)
    return buf.getvalue()


# ---------------------------------------------------------------------------
# Fast 3D-to-UV Rasterizer & Edge Dilation for NFSMW CARSKIN (Z-up: +X fwd, +Y left, +Z up)
# ---------------------------------------------------------------------------

def _classify_skin_part(obj_name: str) -> int:
    up = obj_name.upper()
    if "MIRROR" in up:
        return PART_MIRROR
    if "SPOILER" in up:
        return PART_SPOILER
    if "HOOD" in up:
        return PART_HOOD
    if "_BASE_A" in up:
        return PART_BASE
    return PART_BODY


def rasterize_nfsmw_skin_3d(
    positions: List[Tuple[float, float, float]],
    uvs: List[Tuple[float, float]],
    normals: List[Tuple[float, float, float]],
    objects: Dict[str, dict],
    size: int = SKIN_SIZE,
) -> Tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Rasterize 3D Z-up positions, normals, and part IDs into CARSKIN UV space."""
    pos_map = np.zeros((size, size, 3), dtype=np.float32)
    nrm_map = np.zeros((size, size, 3), dtype=np.float32)
    part_map = np.zeros((size, size), dtype=np.uint8)
    mask = np.zeros((size, size), dtype=bool)

    pos_arr = np.asarray(positions, dtype=np.float32)
    nrm_arr = (
        np.asarray(normals, dtype=np.float32)
        if normals
        else np.zeros((1, 3), dtype=np.float32)
    )
    uv_arr = np.asarray(uvs, dtype=np.float32) if uvs else np.zeros((1, 2), dtype=np.float32)
    n_nrm = len(normals)
    n_uv = len(uvs)

    scale = float(size - 1)

    for oname, mmap in objects.items():
        inc, _ = _should_include_object(oname, False)
        if not inc or _classify_shader(oname) != "CARSKIN":
            continue
        pid = _classify_skin_part(oname)
        for ts in mmap.values():
            for tri in ts:
                (vi0, ti0, ni0), (vi1, ti1, ni1), (vi2, ti2, ni2) = tri
                if not (0 <= ti0 < n_uv and 0 <= ti1 < n_uv and 0 <= ti2 < n_uv):
                    continue
                x0, y0 = float(uv_arr[ti0, 0]) * scale, float(uv_arr[ti0, 1]) * scale
                x1, y1 = float(uv_arr[ti1, 0]) * scale, float(uv_arr[ti1, 1]) * scale
                x2, y2 = float(uv_arr[ti2, 0]) * scale, float(uv_arr[ti2, 1]) * scale

                area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
                if abs(area) < 1e-5:
                    continue

                min_x = max(0, int(math.floor(min(x0, x1, x2))))
                max_x = min(size - 1, int(math.ceil(max(x0, x1, x2))))
                min_y = max(0, int(math.floor(min(y0, y1, y2))))
                max_y = min(size - 1, int(math.ceil(max(y0, y1, y2))))
                if max_x < min_x or max_y < min_y:
                    continue

                xs = np.arange(min_x, max_x + 1, dtype=np.float32) + 0.5
                ys = np.arange(min_y, max_y + 1, dtype=np.float32) + 0.5
                gx, gy = np.meshgrid(xs, ys)

                inv_a = 1.0 / area
                w0 = ((x1 - gx) * (y2 - gy) - (x2 - gx) * (y1 - gy)) * inv_a
                w1 = ((x2 - gx) * (y0 - gy) - (x0 - gx) * (y2 - gy)) * inv_a
                w2 = 1.0 - w0 - w1

                inside = (w0 >= -0.02) & (w1 >= -0.02) & (w2 >= -0.02)
                if not np.any(inside):
                    continue

                p0, p1, p2 = pos_arr[vi0], pos_arr[vi1], pos_arr[vi2]
                n0 = nrm_arr[ni0] if 0 <= ni0 < n_nrm else np.array([0, 0, 1], np.float32)
                n1 = nrm_arr[ni1] if 0 <= ni1 < n_nrm else np.array([0, 0, 1], np.float32)
                n2 = nrm_arr[ni2] if 0 <= ni2 < n_nrm else np.array([0, 0, 1], np.float32)

                sub_pos = (
                    w0[inside, None] * p0
                    + w1[inside, None] * p1
                    + w2[inside, None] * p2
                )
                sub_nrm = (
                    w0[inside, None] * n0
                    + w1[inside, None] * n1
                    + w2[inside, None] * n2
                )
                ys_i, xs_i = np.nonzero(inside)
                pos_map[min_y + ys_i, min_x + xs_i] = sub_pos
                nrm_map[min_y + ys_i, min_x + xs_i] = sub_nrm
                part_map[min_y + ys_i, min_x + xs_i] = pid
                mask[min_y + ys_i, min_x + xs_i] = True

    nl = np.linalg.norm(nrm_map, axis=2, keepdims=True)
    nrm_map = np.where(nl > 1e-6, nrm_map / np.maximum(nl, 1e-6), nrm_map)
    return pos_map, nrm_map, part_map, mask


def dilate_rgb(rgb: np.ndarray, mask: np.ndarray, iters: int = 16) -> np.ndarray:
    """Pad UV islands outward so mipmaps never sample black seam bleed."""
    out = rgb.copy()
    cur = mask.copy()
    for _ in range(iters):
        if np.all(cur):
            break
        acc = np.zeros_like(out)
        cnt = np.zeros(cur.shape, dtype=np.float32)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            sm = np.roll(cur, (dy, dx), axis=(0, 1))
            sc = np.roll(out, (dy, dx), axis=(0, 1))
            if dy == 1:
                sm[0, :] = False
            elif dy == -1:
                sm[-1, :] = False
            if dx == 1:
                sm[:, 0] = False
            elif dx == -1:
                sm[:, -1] = False
            acc += np.where(sm[..., None], sc, 0.0)
            cnt += sm.astype(np.float32)
        fill = (~cur) & (cnt > 0)
        if not np.any(fill):
            break
        out[fill] = acc[fill] / cnt[fill, None]
        cur[fill] = True
    return out


def compute_sculptural_ao(
    pos_map: np.ndarray, nrm_map: np.ndarray, valid_mask: np.ndarray
) -> np.ndarray:
    """Compute crisp studio sculptural shading & lower-body grounding AO directly in 2K UV."""
    z = pos_map[..., 2]
    nz = nrm_map[..., 2]
    if not np.any(valid_mask):
        return np.ones(z.shape, dtype=np.float32)
    z_min = float(np.percentile(z[valid_mask], 1))
    z_max = float(np.percentile(z[valid_mask], 99))
    z_span = max(z_max - z_min, 1e-4)
    z_norm = np.clip((z - z_min) / z_span, 0.0, 1.0)

    # Grounding rocker darkening + upper-panel directional lift + undercut depth
    ground_ao = 0.85 + 0.15 * smoothstep(0.02, 0.35, z_norm)
    hemi = 0.89 + 0.13 * (0.5 + 0.5 * np.clip(nz, -1.0, 1.0))
    undercut = np.where(nz < -0.15, 0.92, 1.0)
    shade = np.clip(ground_ao * hemi * undercut, 0.78, 1.04)
    shade[~valid_mask] = 1.0

    # Gentle smoothing at half-res to avoid any low-poly facet edges
    half = shade.shape[0] // 2
    im = Image.fromarray((np.clip(shade, 0.5, 1.2) * 200.0).astype(np.uint8)).resize(
        (half, half), Image.Resampling.BILINEAR
    )
    im = im.filter(ImageFilter.GaussianBlur(radius=3.0)).resize(
        (shade.shape[1], shade.shape[0]), Image.Resampling.BILINEAR
    )
    return np.asarray(im, dtype=np.float32) / 200.0


# ---------------------------------------------------------------------------
# 3D Decal Projection Helpers (Guarantees 100% Upright, Forward-Reading Graphics!)
# ---------------------------------------------------------------------------

def composite_side_decal_3d(
    canvas: np.ndarray,
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    valid_mask: np.ndarray,
    part_map: np.ndarray,
    decal_rgba: Image.Image,
    is_left_side: bool,
    x_min: float,
    x_max: float,
    z_min: float,
    z_max: float,
    min_abs_y: float = 0.72,
    min_abs_ny: float = 0.58,
    guard_out: Optional[np.ndarray] = None,
) -> np.ndarray:
    """Project an RGBA side graphic onto LEFT (+Y) or RIGHT (-Y) flank in 3D Z-up space.

    Orientation verified by right-hand rule (+X forward, +Y left, +Z up):
    - Looking at LEFT flank (+Y) from outside: FRONT (+X) is on LEFT (u=0), REAR (-X) is on RIGHT (u=1)
    - Looking at RIGHT flank (-Y) from outside: REAR (-X) is on LEFT (u=0), FRONT (+X) is on RIGHT (u=1)
    - Both sides: TOP (+Z) is v=0, BOTTOM (-Z) is v=1.
    """
    out = canvas.copy()
    arr = np.asarray(decal_rgba.convert("RGBA"), dtype=np.float32) / 255.0
    dh, dw, _ = arr.shape

    x = pos_map[..., 0]
    y = pos_map[..., 1]
    z = pos_map[..., 2]
    ny = nrm_map[..., 1]

    if is_left_side:
        side_ok = (y > min_abs_y) & (ny > min_abs_ny)
        u = (x_max - x) / max(x_max - x_min, 1e-5)
    else:
        side_ok = (y < -min_abs_y) & (ny < -min_abs_ny)
        u = (x - x_min) / max(x_max - x_min, 1e-5)

    v = (z_max - z) / max(z_max - z_min, 1e-5)
    not_mirror = part_map != PART_MIRROR
    in_box = valid_mask & side_ok & not_mirror & (u >= 0.0) & (u <= 1.0) & (v >= 0.0) & (v <= 1.0)
    if not np.any(in_box):
        return out

    fx = np.clip(u[in_box] * (dw - 1), 0.0, dw - 1.001)
    fy = np.clip(v[in_box] * (dh - 1), 0.0, dh - 1.001)
    ix = fx.astype(np.int32)
    iy = fy.astype(np.int32)
    wx = (fx - ix)[:, None]
    wy = (fy - iy)[:, None]

    samp = (
        arr[iy, ix] * (1.0 - wx) * (1.0 - wy)
        + arr[iy, ix + 1] * wx * (1.0 - wy)
        + arr[iy + 1, ix] * (1.0 - wx) * wy
        + arr[iy + 1, ix + 1] * wx * wy
    )
    # Feather slightly near extreme curvature where |ny| approaches threshold
    ny_w = smoothstep(min_abs_ny, min_abs_ny + 0.14, np.abs(ny[in_box]))[:, None]
    alpha = samp[:, 3:4] * ny_w
    rgb = samp[:, :3]
    out[in_box] = out[in_box] * (1.0 - alpha) + rgb * alpha
    if guard_out is not None:
        guard_out[in_box] = np.maximum(guard_out[in_box], alpha[:, 0])
    return out


def composite_top_decal_3d(
    canvas: np.ndarray,
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    valid_mask: np.ndarray,
    decal_rgba: Image.Image,
    x_min: float,
    x_max: float,
    y_min: float,
    y_max: float,
    face_front: bool = True,
    min_nz: float = 0.58,
    guard_out: Optional[np.ndarray] = None,
) -> np.ndarray:
    """Project an RGBA top graphic onto hood/roof/rear deck.

    - face_front=True: upright when standing IN FRONT of the car looking back
      (so -Y is Left u=0, +Y is Right u=1, rear x_min is Top v=0, front x_max is Bottom v=1).
    - face_front=False: upright when standing BEHIND the car looking forward
      (so +Y is Left u=0, -Y is Right u=1, front x_max is Top v=0, rear x_min is Bottom v=1).
    """
    out = canvas.copy()
    arr = np.asarray(decal_rgba.convert("RGBA"), dtype=np.float32) / 255.0
    dh, dw, _ = arr.shape

    x = pos_map[..., 0]
    y = pos_map[..., 1]
    nz = nrm_map[..., 2]

    if face_front:
        u = (y - y_min) / max(y_max - y_min, 1e-5)
        v = (x - x_min) / max(x_max - x_min, 1e-5)
    else:
        u = (y_max - y) / max(y_max - y_min, 1e-5)
        v = (x_max - x) / max(x_max - x_min, 1e-5)

    in_box = (
        valid_mask
        & (nz > min_nz)
        & (u >= 0.0)
        & (u <= 1.0)
        & (v >= 0.0)
        & (v <= 1.0)
    )
    if not np.any(in_box):
        return out

    fx = np.clip(u[in_box] * (dw - 1), 0.0, dw - 1.001)
    fy = np.clip(v[in_box] * (dh - 1), 0.0, dh - 1.001)
    ix = fx.astype(np.int32)
    iy = fy.astype(np.int32)
    wx = (fx - ix)[:, None]
    wy = (fy - iy)[:, None]

    samp = (
        arr[iy, ix] * (1.0 - wx) * (1.0 - wy)
        + arr[iy, ix + 1] * wx * (1.0 - wy)
        + arr[iy + 1, ix] * (1.0 - wx) * wy
        + arr[iy + 1, ix + 1] * wx * wy
    )
    nz_w = smoothstep(min_nz, min_nz + 0.14, nz[in_box])[:, None]
    alpha = samp[:, 3:4] * nz_w
    rgb = samp[:, :3]
    out[in_box] = out[in_box] * (1.0 - alpha) + rgb * alpha
    if guard_out is not None:
        guard_out[in_box] = np.maximum(guard_out[in_box], alpha[:, 0])
    return out


# ---------------------------------------------------------------------------
# Procedural Satin Carbon Micro-Weave Pattern (for painted carbon stripes)
# ---------------------------------------------------------------------------

def eval_carbon_weave_3d(x: np.ndarray, y: np.ndarray, base: float = 0.052, amp: float = 0.024) -> np.ndarray:
    """Subtle fine 2x2 twill shimmer for painted carbon stripes in 3D meters."""
    cell = 0.012  # 1.2 cm micro-weave scale
    u = x / cell
    v = y / cell
    cu = np.floor(u).astype(np.int32) % 4
    cv = np.floor(v).astype(np.int32) % 4
    fu = u - np.floor(u)
    fv = v - np.floor(v)
    is_warp = ((cu + cv) % 4) < 2
    wave = np.where(is_warp, np.sin(fu * math.pi), np.sin(fv * math.pi) * 0.72)
    lum = base + amp * wave
    return np.stack([lum * 0.96, lum * 0.99, lum * 1.06], axis=-1).astype(np.float32)


# ---------------------------------------------------------------------------
# Reusable Crisp Motorsport Door Graphic / Number Plate / License Plate Renderers
# ---------------------------------------------------------------------------

def render_slanted_race_plate_and_strip(
    number_str: str,
    header_str: str,
    lower_script: str,
    sponsors: List[str],
    accent_bars: List[Tuple[int, int, int]],
    lower_script_color: Tuple[int, int, int, int],
    mirror_layout: bool = False,
    plate_bg: Tuple[int, int, int, int] = (14, 17, 23, 242),
    plate_border: Tuple[int, int, int, int] = (232, 236, 242, 240),
    num_color: Tuple[int, int, int, int] = (246, 249, 252, 255),
    hdr_bg: Tuple[int, int, int, int] = (238, 242, 246, 248),
    hdr_fg: Tuple[int, int, int, int] = (14, 18, 24, 255),
    width: int = 1280,
    height: int = 560,
    show_lower_script: bool = True,
    plate_scale: float = 1.0,
) -> Image.Image:
    """Render an ultra-crisp forward-reading motorsport door plate + sponsor stack + side script.

    - mirror_layout=False (LEFT door, +Y): FRONT is on LEFT -> sponsors sit near LEFT edge,
      number plate centered slightly right.
    - mirror_layout=True (RIGHT door, -Y): FRONT is on RIGHT -> sponsors sit near RIGHT edge,
      number plate centered slightly left.
    ALL text & numbers remain 100% left-to-right forward-reading on both sides!
    """
    img = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # --- 1. Slanted GT Number Plate ---
    pw = int(width * 0.30 * plate_scale)
    ph = int(height * 0.50 * plate_scale)
    skew = int(ph * 0.14)
    py0 = int(height * 0.12)
    px0 = int(width * (0.38 if mirror_layout else 0.30))

    plate_poly = [
        (px0 + skew, py0),
        (px0 + pw + skew, py0),
        (px0 + pw, py0 + ph),
        (px0, py0 + ph),
    ]
    # Soft drop shadow behind plate for crisp separation on light or vibrant paint
    shadow_poly = [(x + 5, y + 6) for (x, y) in plate_poly]
    draw.polygon(shadow_poly, fill=(0, 0, 0, 95))
    draw.polygon(plate_poly, fill=plate_bg)
    draw.line(plate_poly + [plate_poly[0]], fill=plate_border, width=5)

    # Leading-edge multi-stripe accent bar(s) inside plate
    total_bar_w = int(pw * 0.095)
    n_bars = max(len(accent_bars), 1)
    single_w = max(total_bar_w // n_bars, 4)
    if not mirror_layout:
        bx = px0
        for col in accent_bars:
            bar_poly = [
                (bx + skew, py0 + 3),
                (bx + skew + single_w, py0 + 3),
                (bx + single_w, py0 + ph - 3),
                (bx, py0 + ph - 3),
            ]
            draw.polygon(bar_poly, fill=(col[0], col[1], col[2], 255))
            bx += single_w
        hdr_x0 = px0 + skew + total_bar_w + 5
        hdr_x1 = px0 + pw + skew - 5
        num_x0 = px0 + total_bar_w
        num_w = pw - total_bar_w
    else:
        bx = px0 + pw - total_bar_w
        for col in accent_bars:
            bar_poly = [
                (bx + skew, py0 + 3),
                (bx + skew + single_w, py0 + 3),
                (bx + single_w, py0 + ph - 3),
                (bx, py0 + ph - 3),
            ]
            draw.polygon(bar_poly, fill=(col[0], col[1], col[2], 255))
            bx += single_w
        hdr_x0 = px0 + skew + 5
        hdr_x1 = px0 + pw + skew - total_bar_w - 5
        num_x0 = px0
        num_w = pw - total_bar_w

    # Top header strip
    hdr_h = int(ph * 0.21)
    hdr_skew = int(hdr_h * 0.14)
    hdr_poly = [
        (hdr_x0, py0 + 4),
        (hdr_x1, py0 + 4),
        (hdr_x1 - hdr_skew, py0 + hdr_h),
        (hdr_x0 - hdr_skew, py0 + hdr_h),
    ]
    draw.polygon(hdr_poly, fill=hdr_bg)

    font_hdr = load_font(int(hdr_h * 0.56), style="bold_italic")
    hb = draw.textbbox((0, 0), header_str, font=font_hdr)
    hw = hb[2] - hb[0]
    hh = hb[3] - hb[1]
    hx = (hdr_x0 + hdr_x1 - hdr_skew) * 0.5 - hw * 0.5 - hb[0]
    hy = py0 + 4 + (hdr_h - 4 - hh) * 0.48 - hb[1]
    draw.text((hx, hy), header_str, font=font_hdr, fill=hdr_fg)

    # Crisp race number
    font_num = load_font(int(ph * 0.66), style="bold_italic")
    nb = draw.textbbox((0, 0), number_str, font=font_num)
    nw, nh = nb[2] - nb[0], nb[3] - nb[1]
    nx_pos = num_x0 + (num_w - nw) * 0.5 - nb[0] + int(skew * 0.25)
    ny_pos = py0 + hdr_h + (ph - hdr_h - nh) * 0.44 - nb[1]
    draw.text((nx_pos + 4, ny_pos + 4), number_str, font=font_num, fill=(0, 0, 0, 170))
    draw.text((nx_pos, ny_pos), number_str, font=font_num, fill=num_color)

    # --- 2. Front-Edge Vertical Monochrome Sponsor Micro-Stack ---
    if sponsors:
        font_sp = load_font(int(height * 0.042), style="black")
        sp_w = int(width * 0.165)
        sp_h = int(height * 0.064)
        sp_x = int(width * 0.785) if mirror_layout else int(width * 0.052)
        sp_y0 = int(height * 0.26)
        lead_col = accent_bars[0] if accent_bars else (235, 240, 245)
        for idx, lbl in enumerate(sponsors):
            yy = sp_y0 + idx * int(height * 0.088)
            draw.rectangle([sp_x, yy, sp_x + sp_w, yy + sp_h], fill=(14, 18, 24, 210))
            tb = draw.textbbox((0, 0), lbl, font=font_sp)
            tw, th = tb[2] - tb[0], tb[3] - tb[1]
            ty = yy + (sp_h - th) * 0.48 - tb[1]
            if not mirror_layout:
                draw.rectangle([sp_x, yy, sp_x + 7, yy + sp_h], fill=(*lead_col, 250))
                draw.text((sp_x + 16, ty), lbl, font=font_sp, fill=(242, 245, 250, 245))
            else:
                draw.rectangle([sp_x + sp_w - 7, yy, sp_x + sp_w, yy + sp_h], fill=(*lead_col, 250))
                draw.text((sp_x + sp_w - 16 - tw - tb[0], ty), lbl, font=font_sp, fill=(242, 245, 250, 245))

    # --- 3. Lower-Door Bold Motorsport Side Script ---
    if show_lower_script and lower_script:
        font_low = load_font(int(height * 0.104), style="tech")
        lb = draw.textbbox((0, 0), lower_script, font=font_low)
        lw, lh = lb[2] - lb[0], lb[3] - lb[1]
        lx = (width - lw) * 0.5 - lb[0]
        ly = int(height * 0.785) - lh * 0.5 - lb[1]
        # Flanking racing slash bars aligned dead-center with text midline
        bar_h = int(height * 0.032)
        bar_y0 = int(height * 0.785) - bar_h // 2
        s_col = accent_bars[0] if accent_bars else (240, 240, 240)
        gap = 26
        left_x1 = int(lx + lb[0] - gap)
        right_x0 = int(lx + lb[2] + gap)
        if left_x1 > 30:
            draw.polygon([
                (38 + 14, bar_y0),
                (left_x1 + 14, bar_y0),
                (left_x1, bar_y0 + bar_h),
                (38, bar_y0 + bar_h),
            ], fill=(*s_col, 240))
        if right_x0 < width - 38:
            draw.polygon([
                (right_x0 + 14, bar_y0),
                (width - 38 + 14, bar_y0),
                (width - 38, bar_y0 + bar_h),
                (right_x0, bar_y0 + bar_h),
            ], fill=(*s_col, 240))
        draw.text((lx + 3, ly + 3), lower_script, font=font_low, fill=(0, 0, 0, 175))
        draw.text((lx, ly), lower_script, font=font_low, fill=lower_script_color)

    return img


def render_vintage_roundel_door_graphic(
    number_str: str,
    header_str: str,
    lower_script: str,
    sponsors: List[str],
    gold_rgb: Tuple[int, int, int],
    emerald_dark_rgb: Tuple[int, int, int],
    mirror_layout: bool = False,
    width: int = 1280,
    height: int = 560,
) -> Image.Image:
    """Render a classic-modern Stuttgart Cup racing roundel + Porsche checkered side script."""
    img = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # --- 1. Classic White Motorsport Oval Roundel with Gold & Dark-Emerald Double Ring ---
    cx = int(width * (0.46 if mirror_layout else 0.54))
    cy = int(height * 0.36)
    rx = int(width * 0.145)
    ry = int(height * 0.285)

    # Subtle drop shadow
    draw.ellipse([cx - rx + 5, cy - ry + 6, cx + rx + 5, cy + ry + 6], fill=(0, 0, 0, 95))
    # Outer champagne-gold ring
    draw.ellipse([cx - rx - 7, cy - ry - 7, cx + rx + 7, cy + ry + 7], fill=(*gold_rgb, 255))
    # Crisp dark emerald thin separator ring
    draw.ellipse([cx - rx - 1, cy - ry - 1, cx + rx + 1, cy + ry + 1], fill=(*emerald_dark_rgb, 255))
    # Clean alpine-white studio-balanced disc
    draw.ellipse([cx - rx + 6, cy - ry + 6, cx + rx - 6, cy + ry - 6], fill=(238, 241, 244, 255))

    # Top tiny curved/straight cup caption inside roundel
    font_hdr = load_font(int(ry * 0.175), style="black")
    hb = draw.textbbox((0, 0), header_str, font=font_hdr)
    draw.text(
        (cx - (hb[2] - hb[0]) * 0.5 - hb[0], cy - int(ry * 0.64) - hb[1]),
        header_str,
        font=font_hdr,
        fill=(*emerald_dark_rgb, 235),
    )
    # Thin gold accent line under header
    draw.rectangle([cx - int(rx * 0.44), cy - int(ry * 0.38), cx + int(rx * 0.44), cy - int(ry * 0.35)], fill=(*gold_rgb, 255))

    # Bold motorsport number '07'
    font_num = load_font(int(ry * 1.10), style="bold_italic")
    nb = draw.textbbox((0, 0), number_str, font=font_num)
    nw, nh = nb[2] - nb[0], nb[3] - nb[1]
    draw.text(
        (cx - nw * 0.5 - nb[0], cy + int(ry * 0.14) - nh * 0.5 - nb[1]),
        number_str,
        font=font_num,
        fill=(14, 34, 28, 255),
    )

    # --- 2. Front-Edge Monochrome Motorsport Sponsor Badges ---
    font_sp = load_font(int(height * 0.041), style="black")
    sp_w = int(width * 0.16)
    sp_h = int(height * 0.060)
    sp_x = int(width * 0.785) if mirror_layout else int(width * 0.055)
    sp_y0 = int(height * 0.21)
    for idx, lbl in enumerate(sponsors):
        yy = sp_y0 + idx * int(height * 0.086)
        draw.rectangle([sp_x, yy, sp_x + sp_w, yy + sp_h], fill=(10, 24, 19, 212))
        tb = draw.textbbox((0, 0), lbl, font=font_sp)
        tw, th = tb[2] - tb[0], tb[3] - tb[1]
        ty = yy + (sp_h - th) * 0.48 - tb[1]
        if not mirror_layout:
            draw.rectangle([sp_x, yy, sp_x + 7, yy + sp_h], fill=(*gold_rgb, 255))
            draw.text((sp_x + 16, ty), lbl, font=font_sp, fill=(242, 245, 242, 245))
        else:
            draw.rectangle([sp_x + sp_w - 7, yy, sp_x + sp_w, yy + sp_h], fill=(*gold_rgb, 255))
            draw.text((sp_x + sp_w - 16 - tw - tb[0], ty), lbl, font=font_sp, fill=(242, 245, 242, 245))

    # --- 3. Classic Porsche Lower-Flank Heritage Side Stripe + 'CARRERA S' ---
    band_y0 = int(height * 0.72)
    band_y1 = int(height * 0.89)
    mid_y = (band_y0 + band_y1) // 2
    # Top & bottom razor champagne-gold border pinstripes
    draw.rectangle([16, band_y0, width - 16, band_y0 + 10], fill=(*gold_rgb, 255))
    draw.rectangle([16, band_y1 - 10, width - 16, band_y1], fill=(*gold_rgb, 255))
    # Inner dark backing strip
    draw.rectangle([16, band_y0 + 12, width - 16, band_y1 - 12], fill=(10, 26, 20, 222))

    # Centered 'CARRERA S' heritage lettering in crisp bold Alpine White
    font_cs = load_font(int((band_y1 - band_y0) * 0.72), style="bold_italic")
    cb = draw.textbbox((0, 0), lower_script, font=font_cs)
    cw, ch = cb[2] - cb[0], cb[3] - cb[1]
    lx = (width - cw) * 0.5 - cb[0]
    ly = mid_y - ch * 0.5 - cb[1]
    draw.text((lx + 2, ly + 2), lower_script, font=font_cs, fill=(0, 0, 0, 190))
    draw.text((lx, ly), lower_script, font=font_cs, fill=(246, 248, 244, 255))

    # Classic Porsche diagonal speed-chequers flanking both ends of 'CARRERA S'
    left_end = int(lx + cb[0] - 28)
    right_start = int(lx + cb[2] + 28)
    row_h = (band_y1 - band_y0 - 28) // 2
    sq_w = 24
    skew = 10
    for x0_span, x1_span in ((28, left_end), (right_start, width - 28)):
        if x1_span - x0_span < sq_w:
            continue
        col_i = 0
        xx = x0_span
        while xx + sq_w <= x1_span:
            for row_i in range(2):
                if (col_i + row_i) % 2 == 0:
                    yy0 = band_y0 + 14 + row_i * row_h
                    yy1 = yy0 + row_h - 2
                    poly = [
                        (xx + skew, yy0),
                        (xx + sq_w + skew - 2, yy0),
                        (xx + sq_w - 2, yy1),
                        (xx, yy1),
                    ]
                    draw.polygon(poly, fill=(*gold_rgb, 240))
            xx += sq_w
            col_i += 1

    return img


def render_hood_mini_plate(
    number_str: str,
    accent_bars: List[Tuple[int, int, int]],
    style: str = "slanted",
    gold_rgb: Tuple[int, int, int] = (223, 180, 84),
    dark_rgb: Tuple[int, int, int] = (14, 18, 24),
    size: int = 512,
) -> Image.Image:
    """Render a crisp compact hood race number plate or vintage roundel."""
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    if style == "roundel":
        pad = 36
        draw.ellipse([pad, pad, size - pad, size - pad], fill=(*gold_rgb, 255))
        draw.ellipse([pad + 12, pad + 12, size - pad - 12, size - pad - 12], fill=(*dark_rgb, 255))
        draw.ellipse([pad + 22, pad + 22, size - pad - 22, size - pad - 22], fill=(238, 241, 244, 255))
        font_n = load_font(int(size * 0.44), style="bold_italic")
        nb = draw.textbbox((0, 0), number_str, font=font_n)
        draw.text(
            ((size - (nb[2] - nb[0])) * 0.5 - nb[0], (size - (nb[3] - nb[1])) * 0.47 - nb[1]),
            number_str,
            font=font_n,
            fill=(*dark_rgb, 255),
        )
        return img

    # Slanted compact GT plate
    x0, y0, x1, y1 = 44, 88, size - 68, size - 88
    sk = 36
    poly = [(x0 + sk, y0), (x1 + sk, y0), (x1, y1), (x0, y1)]
    draw.polygon(poly, fill=(*dark_rgb, 244))
    draw.line(poly + [poly[0]], fill=(236, 240, 244, 248), width=8)
    # Top accent stripe(s)
    bh = 22
    n_b = max(len(accent_bars), 1)
    bw = (x1 - x0 - 16) / n_b
    for i, col in enumerate(accent_bars):
        bx0 = x0 + sk + 8 + i * bw
        bx1 = bx0 + bw
        draw.polygon(
            [(bx0, y0 + 8), (bx1, y0 + 8), (bx1 - 4, y0 + 8 + bh), (bx0 - 4, y0 + 8 + bh)],
            fill=(*col, 255),
        )
    font_n = load_font(int((y1 - y0) * 0.66), style="bold_italic")
    nb = draw.textbbox((0, 0), number_str, font=font_n)
    draw.text(
        ((x0 + x1 + sk) * 0.5 - (nb[2] - nb[0]) * 0.5 - nb[0], y0 + 26 + (y1 - y0 - 26 - (nb[3] - nb[1])) * 0.46 - nb[1]),
        number_str,
        font=font_n,
        fill=(246, 249, 252, 255),
    )
    return img


def make_custom_license_plate(
    plate_text: str,
    accent_colors: List[Tuple[int, int, int]],
    bg_rgb: Tuple[int, int, int] = (16, 19, 26),
    eu_tag: str = "D",
) -> Image.Image:
    """Create a razor-sharp 512x256 motorsport rear license plate (2:1 matches NFSMW UV)."""
    W, H = 512, 256
    img = Image.new("RGB", (W, H), bg_rgb)
    draw = ImageDraw.Draw(img)

    # Outer satin border frame
    draw.rectangle([4, 4, W - 5, H - 5], outline=(214, 220, 228), width=5)

    # Left Euro-Motorsport blue band ('D')
    eu_w = 58
    draw.rectangle([10, 10, 10 + eu_w, H - 11], fill=(18, 56, 148))
    # Subtle gold star ring motif at top of EU strip
    cx_eu, cy_eu = 10 + eu_w // 2, 58
    for k in range(8):
        ang = k * math.pi / 4.0
        sx = cx_eu + int(14 * math.cos(ang))
        sy = cy_eu + int(14 * math.sin(ang))
        draw.ellipse([sx - 2, sy - 2, sx + 2, sy + 2], fill=(244, 206, 56))
    font_eu = load_font(44, style="black")
    eb = draw.textbbox((0, 0), eu_tag, font=font_eu)
    draw.text(
        (cx_eu - (eb[2] - eb[0]) * 0.5 - eb[0], H - 72 - eb[1]),
        eu_tag,
        font=font_eu,
        fill=(246, 248, 252),
    )

    # Bottom motorsport color accent bar(s)
    bar_x0 = 18 + eu_w
    bar_x1 = W - 16
    bar_y0 = H - 28
    bar_y1 = H - 14
    n_c = max(len(accent_colors), 1)
    seg = (bar_x1 - bar_x0) / n_c
    for i, col in enumerate(accent_colors):
        draw.rectangle(
            [int(bar_x0 + i * seg), bar_y0, int(bar_x0 + (i + 1) * seg), bar_y1],
            fill=col,
        )

    # Bold plate registration text
    font_txt = load_font(80, style="bold_italic")
    tb = draw.textbbox((0, 0), plate_text, font=font_txt)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    max_w = (bar_x1 - bar_x0) - 20
    if tw > max_w:
        scale_f = max_w / max(tw, 1)
        font_txt = load_font(max(36, int(80 * scale_f)), style="bold_italic")
        tb = draw.textbbox((0, 0), plate_text, font=font_txt)
        tw, th = tb[2] - tb[0], tb[3] - tb[1]
    tx = bar_x0 + ((bar_x1 - bar_x0) - tw) * 0.5 - tb[0]
    ty = 16 + ((bar_y0 - 16) - th) * 0.46 - tb[1]
    draw.text((tx, ty), plate_text, font=font_txt, fill=(246, 249, 252))
    return img


# ---------------------------------------------------------------------------
# Livery 1: BMW M3 GTR 街道版 — BMW Motorsport 24H Nürburgring #42
# ---------------------------------------------------------------------------

def extract_bmw_24_vinyl() -> Tuple[Image.Image, Image.Image]:
    install_tailslab_hook()
    from library import require_file
    from serializers.bitmaps import nfsu_texture_pack_textures, nfsu_texture_to_image

    vbin = SOURCE_CARS_DIR / "BMWM3GTR" / "VINYLS.BIN"
    _, _, data = require_file(str(vbin))
    pack = data["chunks"][0]["data"]

    col_im: Optional[Image.Image] = None
    msk_im: Optional[Image.Image] = None
    for tex in nfsu_texture_pack_textures(pack):
        nm = tex[0]["name"].upper()
        if nm == "BMWM3GTR_BMW_24":
            col_im = nfsu_texture_to_image(*tex, indexed=False).convert("RGBA")
        elif nm in ("BMWM3GTR_BMW_24_MASK", "BMWM3GTR_BMW_24_MAS", "BMWM3GTR_BMW_24_MA"):
            msk_im = nfsu_texture_to_image(*tex, indexed=False).convert("RGBA")
    if col_im is None or msk_im is None:
        raise RuntimeError(f"Could not find BMWM3GTR_BMW_24 + mask in {vbin}")
    return col_im, msk_im


def build_bmwm3gtr_livery(
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    part_map: np.ndarray,
    valid_mask: np.ndarray,
) -> Tuple[Image.Image, Image.Image]:
    """BMW Motorsport 24H Nürburgring #42: Alpine White + 3-stripe M Motorsport swoop + #42."""
    # Studio-balanced Pearl Alpine White + rich authentic BMW M Motorsport Tri-Color palette
    COL_WHITE = np.array([0.855, 0.872, 0.896], dtype=np.float32)
    COL_M_SKY = np.array([0.00, 0.58, 0.88], dtype=np.float32)      # Rich BMW M Light Blue
    COL_M_ROYAL = np.array([0.068, 0.195, 0.525], dtype=np.float32) # Deep BMW M Royal Navy
    COL_M_RED = np.array([0.74, 0.024, 0.042], dtype=np.float32)    # Deep Liquid BMW M Crimson (no pink shift!)
    COL_CARBON = np.array([0.055, 0.062, 0.075], dtype=np.float32)

    print("  [BMWM3GTR] Extracting & vector-reconstructing official BMW_24 vinyl at 2048x2048...")
    c_im, m_im = extract_bmw_24_vinyl()
    c_arr = np.asarray(c_im, dtype=np.float32)
    m_arr = np.asarray(m_im, dtype=np.float32)[..., 1]

    outer_512 = m_arr >= 128.0
    # In BMW_24, red pixels have high R and low B; royal-blue pixels have high B and low R
    red_512 = outer_512 & ((c_arr[..., 0] - c_arr[..., 2]) > 45.0)

    # Reconstruct silky-smooth C2 vector masks at 2048x2048 (zero stair-stepping!)
    outer_2k = bmw_hero._rasterize_smooth_vector_mask(outer_512, out_size=SKIN_SIZE)
    red_2k = bmw_hero._rasterize_smooth_vector_mask(red_512, out_size=SKIN_SIZE)
    blue_2k = np.clip(outer_2k - red_2k, 0.0, 1.0)

    # Carve an authentic BMW M Sky Blue intermediate ribbon cleanly along the red/royal-blue seam!
    d_from_red = bmw_hero.edt2d(red_2k < 0.5)
    sky_ribbon = blue_2k * (1.0 - smoothstep(23.0, 29.0, d_from_red))
    # Subtle thin white separator (2.5px)
    hairline_w = outer_2k * (1.0 - smoothstep(0.8, 3.2, np.abs(d_from_red - 1.5))) * 0.45

    canvas = np.broadcast_to(COL_WHITE, (SKIN_SIZE, SKIN_SIZE, 3)).copy()
    guard = np.zeros((SKIN_SIZE, SKIN_SIZE), dtype=np.float32)

    # Layer BMW M Royal Blue -> BMW M Sky Blue -> BMW M Red
    canvas = mix_col(canvas, COL_M_ROYAL, blue_2k)
    canvas = mix_col(canvas, COL_M_SKY, sky_ribbon)
    canvas = mix_col(canvas, COL_M_RED, red_2k)
    canvas = mix_col(canvas, COL_WHITE, hairline_w)
    guard = np.maximum(guard, np.clip(outer_2k * 0.40, 0.0, 1.0))

    # 3D-space sculpted satin carbon lower rocker sill + front splitter apron
    x = pos_map[..., 0]
    y = pos_map[..., 1]
    z = pos_map[..., 2]
    ax = np.abs(y)
    ny = nrm_map[..., 1]
    nx = nrm_map[..., 0]
    nz = nrm_map[..., 2]

    # Close the tiny original BMW_24 UV seam gap at the extreme right-rear bumper corner
    rear_corner_fix = (
        smoothstep(-1.82, -1.92, x)
        * smoothstep(-0.56, -0.66, y)
        * (1.0 - smoothstep(0.50, 0.56, z))
        * (1.0 - np.clip(outer_2k, 0.0, 1.0))
    )
    canvas = mix_col(canvas, COL_M_ROYAL, rear_corner_fix)

    carbon_pat = eval_carbon_weave_3d(x, y)

    # Lower side sill carbon skirt between & wrapping under wheel arches (z < 0.142)
    side_skirt = (
        smoothstep(0.55, 0.78, np.abs(ny))
        * smoothstep(0.72, 0.82, ax)
        * (1.0 - smoothstep(0.128, 0.148, z))
    )
    # Front bumper lower motorsport lip apron (x > 2.22, z < 0.165)
    front_lip = (
        smoothstep(2.18, 2.26, x)
        * (1.0 - smoothstep(0.145, 0.168, z))
        * smoothstep(0.25, 0.60, nx)
    )
    # Rear bumper lower diffuser apron (x < -1.96, z < 0.24)
    rear_diff = (
        smoothstep(-1.96, -2.02, x)
        * (1.0 - smoothstep(0.22, 0.25, z))
        * smoothstep(-0.35, -0.70, nx)
    )
    # Side mirror UV island in BMWM3GTR sits cleanly in bottom-left corner (u < 0.08, v > 0.92)
    yy_uv, xx_uv = np.mgrid[0:SKIN_SIZE, 0:SKIN_SIZE]
    mirror_uv = ((xx_uv < int(SKIN_SIZE * 0.085)) & (yy_uv > int(SKIN_SIZE * 0.915))).astype(np.float32)
    carb_m = np.clip(np.maximum.reduce([side_skirt, front_lip, rear_diff, mirror_uv]), 0.0, 1.0)
    canvas = canvas * (1.0 - carb_m[..., None]) + carbon_pat * carb_m[..., None]

    # Razor-thin BMW M Sky Blue speed pinstripe right above the carbon rocker skirt
    sill_pin = (
        smoothstep(0.58, 0.80, np.abs(ny))
        * smoothstep(0.74, 0.84, ax)
        * smoothstep(-0.74, -0.62, x)
        * (1.0 - smoothstep(1.06, 1.18, x))
        * (1.0 - smoothstep(0.008, 0.013, np.abs(z - 0.156)))
    )
    canvas = mix_col(canvas, COL_M_SKY, sill_pin)
    guard = np.maximum(guard, sill_pin * 0.7)

    # Crisp 3-bar M Motorsport accent badge on the front hood nose (X in [2.04, 2.20])
    hood_nose_ok = smoothstep(0.55, 0.78, nz) * smoothstep(2.04, 2.08, x) * (1.0 - smoothstep(2.16, 2.20, x))
    u_diag = (y - 0.08) + 0.42 * (x - 2.10)
    m_b1 = hood_nose_ok * (1.0 - smoothstep(0.010, 0.015, np.abs(u_diag - 0.042)))
    m_b2 = hood_nose_ok * (1.0 - smoothstep(0.010, 0.015, np.abs(u_diag - 0.000)))
    m_b3 = hood_nose_ok * (1.0 - smoothstep(0.010, 0.015, np.abs(u_diag + 0.042)))
    canvas = mix_col(canvas, COL_M_SKY, m_b1)
    canvas = mix_col(canvas, COL_M_ROYAL, m_b2)
    canvas = mix_col(canvas, COL_M_RED, m_b3)
    guard = np.maximum(guard, np.clip(m_b1 + m_b2 + m_b3, 0.0, 1.0) * 0.55)

    # Forward-reading BMW Motorsport '#42' door plates + sponsors on BOTH doors
    m_bars = [(0, 152, 224), (18, 52, 138), (196, 18, 28)]
    decal_l = render_slanted_race_plate_and_strip(
        number_str="42",
        header_str="BMW MOTORSPORT",
        lower_script="M3 GTR  //  24H",
        sponsors=["MICHELIN", "CASTROL", "BBS"],
        accent_bars=m_bars,
        lower_script_color=(244, 247, 250, 252),
        mirror_layout=False,
        plate_bg=(14, 18, 26, 244),
        plate_scale=0.96,
    )
    decal_r = render_slanted_race_plate_and_strip(
        number_str="42",
        header_str="BMW MOTORSPORT",
        lower_script="M3 GTR  //  24H",
        sponsors=["MICHELIN", "CASTROL", "BBS"],
        accent_bars=m_bars,
        lower_script_color=(244, 247, 250, 252),
        mirror_layout=True,
        plate_bg=(14, 18, 26, 244),
        plate_scale=0.96,
    )
    # Dark backing ribbon centered precisely behind the lower script (z_center ~ 0.288 for z=[0.17..0.72])
    script_band = (
        smoothstep(0.60, 0.80, np.abs(ny))
        * smoothstep(0.75, 0.84, ax)
        * smoothstep(-0.56, -0.48, x)
        * (1.0 - smoothstep(0.96, 1.04, x))
        * smoothstep(0.242, 0.252, z)
        * (1.0 - smoothstep(0.326, 0.336, z))
    )
    canvas = mix_col(canvas, COL_CARBON, script_band * 0.90)

    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_l,
        is_left_side=True, x_min=-0.62, x_max=1.04, z_min=0.17, z_max=0.72,
        min_abs_y=0.72, min_abs_ny=0.58, guard_out=guard,
    )
    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_r,
        is_left_side=False, x_min=-0.62, x_max=1.04, z_min=0.17, z_max=0.72,
        min_abs_y=0.72, min_abs_ny=0.58, guard_out=guard,
    )

    # Apply subtle 3D sculptural shading / grounding AO
    ao = compute_sculptural_ao(pos_map, nrm_map, valid_mask)
    eff_ao = ao * (1.0 - 0.55 * guard) + 1.0 * (0.55 * guard)
    canvas = np.clip(canvas * eff_ao[..., None], 0.0, 1.0)
    canvas = dilate_rgb(canvas, valid_mask, iters=18)

    skin_im = Image.fromarray((np.clip(canvas, 0.0, 1.0) * 255.0).astype(np.uint8))
    plate_im = make_custom_license_plate("M3 GTR 42", m_bars, bg_rgb=(15, 19, 28))
    return skin_im, plate_im


# ---------------------------------------------------------------------------
# Livery 2: Porsche 911 GT2 — Weissach Clubsport #96
# ---------------------------------------------------------------------------

def build_911gt2_livery(
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    part_map: np.ndarray,
    valid_mask: np.ndarray,
) -> Tuple[Image.Image, Image.Image]:
    """Porsche 911 GT2 Weissach Clubsport #96: Lava Orange + Carbon Center Stripe + Aero Wedge."""
    COL_ORANGE = np.array([0.87, 0.275, 0.042], dtype=np.float32)       # Iconic Porsche Lava Orange
    COL_ORANGE_DEEP = np.array([0.66, 0.175, 0.025], dtype=np.float32)  # Deep lower orange richness
    COL_WHITE = np.array([0.89, 0.90, 0.92], dtype=np.float32)          # Studio-safe Titanium White
    COL_GRAPHITE = np.array([0.22, 0.24, 0.27], dtype=np.float32)
    COL_CARBON_DARK = np.array([0.052, 0.058, 0.068], dtype=np.float32)

    x = pos_map[..., 0]
    y = pos_map[..., 1]
    z = pos_map[..., 2]
    ax = np.abs(y)
    nx = nrm_map[..., 0]
    ny = nrm_map[..., 1]
    nz = nrm_map[..., 2]

    # 1. Vibrant Lava Orange base with subtle vertical depth modulation
    z_grad = smoothstep(0.14, 0.65, z)
    canvas = COL_ORANGE_DEEP * (1.0 - z_grad[..., None]) + COL_ORANGE * z_grad[..., None]
    guard = np.zeros((SKIN_SIZE, SKIN_SIZE), dtype=np.float32)

    carbon_pat = eval_carbon_weave_3d(x, y, base=0.050, amp=0.026)

    # 2. Weissach Carbon-Weave Center Bonnet -> Roof -> Engine Deck Stripe
    # Taper gently toward front bumper nose and extend cleanly over the nose lip
    t_nose = smoothstep(0.50, 2.05, x)
    half_w = 0.252 - 0.048 * t_nose
    top_facing = np.maximum(
        smoothstep(0.40, 0.70, nz) * smoothstep(0.28, 0.42, z),
        smoothstep(1.88, 2.02, x) * smoothstep(0.25, 0.34, z) * smoothstep(0.25, 0.55, nx),
    )

    center_carb = (1.0 - smoothstep(half_w - 0.005, half_w + 0.005, ax)) * top_facing
    # Twin razor-sharp Titanium White pinstripes flanking the carbon center band
    pin_w_dist = np.abs(ax - (half_w + 0.022))
    pin_white = (1.0 - smoothstep(0.009, 0.013, pin_w_dist)) * top_facing
    # Subtle outer thin graphite shadow line
    pin_g_dist = np.abs(ax - (half_w + 0.040))
    pin_graph = (1.0 - smoothstep(0.005, 0.008, pin_g_dist)) * top_facing

    canvas = canvas * (1.0 - center_carb[..., None]) + carbon_pat * center_carb[..., None]
    canvas = mix_col(canvas, COL_WHITE, pin_white)
    canvas = mix_col(canvas, COL_GRAPHITE, pin_graph * 0.85)
    guard = np.maximum(guard, pin_white * 0.65)

    # 3. Sculpted Lower Rocker Carbon Aero Skirt + Clean Rear Haunch Intake Sweep
    side_facing = smoothstep(0.45, 0.74, np.abs(ny)) * smoothstep(0.68, 0.80, ax)
    # Rises cleanly behind the door script (starting at X=-0.38) up into the GT2 side intercooler scoop
    wedge_z = 0.198 + 0.25 * smoothstep(-0.38, -0.84, x) * (1.0 - smoothstep(-1.18, -1.46, x))
    rocker_carb = (1.0 - smoothstep(wedge_z - 0.008, wedge_z + 0.008, z)) * side_facing
    # Crisp Titanium White edge accent riding right on top of the carbon aero wedge!
    rocker_pin = (
        (1.0 - smoothstep(0.008, 0.013, np.abs(z - (wedge_z + 0.014))))
        * side_facing
        * smoothstep(-1.46, -1.32, x)
        * (1.0 - smoothstep(1.35, 1.50, x))
    )

    # Front bumper lower chin & intake framing (x > 1.88, z < 0.22)
    front_chin = smoothstep(1.86, 1.98, x) * (1.0 - smoothstep(0.18, 0.22, z))
    # Rear bumper lower valance (x < -2.02, z < 0.26)
    rear_val = smoothstep(-2.02, -2.10, x) * (1.0 - smoothstep(0.24, 0.27, z)) * smoothstep(-0.35, -0.70, nx)

    lower_carb = np.clip(np.maximum.reduce([rocker_carb, front_chin, rear_val]), 0.0, 1.0)
    canvas = canvas * (1.0 - lower_carb[..., None]) + carbon_pat * lower_carb[..., None]
    canvas = mix_col(canvas, COL_WHITE, rocker_pin)
    guard = np.maximum(guard, rocker_pin * 0.7)

    # 4. Forward-Reading '#96' Door Plates + 'GT2 CLUBSPORT' Lower Script + Sponsors
    gt2_bars = [(232, 78, 15), (242, 245, 248)]
    decal_l = render_slanted_race_plate_and_strip(
        number_str="96",
        header_str="PORSCHE MOTORSPORT",
        lower_script="GT2 CLUBSPORT",
        sponsors=["MOBIL 1", "MICHELIN", "BREMBO"],
        accent_bars=gt2_bars,
        lower_script_color=(244, 246, 248, 252),
        mirror_layout=False,
        plate_bg=(13, 15, 20, 245),
        plate_scale=0.98,
    )
    decal_r = render_slanted_race_plate_and_strip(
        number_str="96",
        header_str="PORSCHE MOTORSPORT",
        lower_script="GT2 CLUBSPORT",
        sponsors=["MOBIL 1", "MICHELIN", "BREMBO"],
        accent_bars=gt2_bars,
        lower_script_color=(244, 246, 248, 252),
        mirror_layout=True,
        plate_bg=(13, 15, 20, 245),
        plate_scale=0.98,
    )
    # 911GT2 arches at X=-1.22 and X=+1.13 -> clean door span X=[-0.72, +0.66], Z=[0.18, 0.72]
    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_l,
        is_left_side=True, x_min=-0.72, x_max=0.66, z_min=0.18, z_max=0.72,
        min_abs_y=0.70, min_abs_ny=0.56, guard_out=guard,
    )
    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_r,
        is_left_side=False, x_min=-0.72, x_max=0.66, z_min=0.18, z_max=0.72,
        min_abs_y=0.70, min_abs_ny=0.56, guard_out=guard,
    )

    # 6. Hood Nose Mini Race Plate '#96' centered cleanly on the carbon hood stripe
    hood_plate = render_hood_mini_plate("96", gt2_bars, style="slanted", dark_rgb=(14, 16, 22))
    canvas = composite_top_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, hood_plate,
        x_min=1.34, x_max=1.74, y_min=-0.19, y_max=0.19,
        face_front=True, min_nz=0.55, guard_out=guard,
    )

    ao = compute_sculptural_ao(pos_map, nrm_map, valid_mask)
    eff_ao = ao * (1.0 - 0.50 * guard) + 1.0 * (0.50 * guard)
    canvas = np.clip(canvas * eff_ao[..., None], 0.0, 1.0)
    canvas = dilate_rgb(canvas, valid_mask, iters=18)

    skin_im = Image.fromarray((np.clip(canvas, 0.0, 1.0) * 255.0).astype(np.uint8))
    plate_im = make_custom_license_plate("911 GT2 96", gt2_bars, bg_rgb=(15, 17, 22))
    return skin_im, plate_im


# ---------------------------------------------------------------------------
# Livery 3: Porsche 911 Turbo S — Le Mans Works Heritage #17
# ---------------------------------------------------------------------------

def build_911turbo_livery(
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    part_map: np.ndarray,
    valid_mask: np.ndarray,
) -> Tuple[Image.Image, Image.Image]:
    """Porsche 911 Turbo S Le Mans Works #17: Pearl White / Midnight Cobalt + Gold & Crimson."""
    COL_WHITE = np.array([0.855, 0.875, 0.900], dtype=np.float32)       # Pearl Motorsport White
    COL_COBALT = np.array([0.048, 0.145, 0.375], dtype=np.float32)      # Luminous Midnight Cobalt Blue
    COL_COBALT_DEEP = np.array([0.025, 0.085, 0.245], dtype=np.float32)
    COL_GOLD = np.array([0.86, 0.65, 0.20], dtype=np.float32)           # Championship Gold
    COL_CRIMSON = np.array([0.82, 0.095, 0.155], dtype=np.float32)      # Racing Crimson Red
    COL_CARBON = np.array([0.055, 0.062, 0.075], dtype=np.float32)

    x = pos_map[..., 0]
    y = pos_map[..., 1]
    z = pos_map[..., 2]
    ax = np.abs(y)
    ny = nrm_map[..., 1]
    nz = nrm_map[..., 2]

    # 1. Classic Porsche Works Horizontal Split:
    #    Sweeps aerodynamically from low nose (Z=0.41 at X=+2.1) -> mid-door (Z=0.49) -> rear haunch (Z=0.55 at X=-2.2)
    z_split = 0.485 - 0.033 * x + 0.012 * np.clip(-x - 0.8, 0.0, 1.4)
    # Keep front hood & roof & upper deck Pearl White; lower body Midnight Cobalt
    is_lower = 1.0 - smoothstep(z_split - 0.006, z_split + 0.006, z)
    # On the front nose face (x > 1.75), keep the whole bumper below Z=0.43 Cobalt and hood above White
    cobalt_grad = (
        COL_COBALT_DEEP * (1.0 - smoothstep(0.08, 0.45, z)[..., None])
        + COL_COBALT * smoothstep(0.08, 0.45, z)[..., None]
    )
    canvas = COL_WHITE * (1.0 - is_lower[..., None]) + cobalt_grad * is_lower[..., None]
    guard = np.zeros((SKIN_SIZE, SKIN_SIZE), dtype=np.float32)

    # 2. Iconic Championship Gold + Racing Crimson Twin Beltline Ribbon right on the split!
    #    Gold upper ribbon (2.5 cm) | thin White/Cobalt gap | Crimson lower ribbon (2.2 cm)
    dz = z - z_split
    not_top_flat = 1.0 - smoothstep(0.84, 0.94, nz)
    band_gold = (1.0 - smoothstep(0.011, 0.015, np.abs(dz - 0.018))) * not_top_flat
    band_red = (1.0 - smoothstep(0.010, 0.014, np.abs(dz + 0.016))) * not_top_flat
    # Keep ribbon off the rear wing spoiler assembly itself
    not_spoiler = (part_map != PART_SPOILER).astype(np.float32)
    band_gold *= not_spoiler
    band_red *= not_spoiler

    canvas = mix_col(canvas, COL_GOLD, band_gold)
    canvas = mix_col(canvas, COL_CRIMSON, band_red)
    guard = np.maximum(guard, np.clip(band_gold + band_red, 0.0, 1.0) * 0.72)

    # 3. Works Centerline Motorsport Racing Stripe flowing Hood -> Roof -> Rear Whale-Tail Spoiler!
    #    Terminate cleanly above the front beltline and flow continuously over the whale-tail blade
    is_spoiler_f = (part_map == PART_SPOILER).astype(np.float32)
    above_belt = smoothstep(z_split + 0.015, z_split + 0.032, z)
    top_ok = np.maximum(
        smoothstep(0.42, 0.70, nz) * above_belt,
        is_spoiler_f * smoothstep(0.18, 0.45, nz),
    )
    # Central Midnight Cobalt spine (half_w = 0.105) flanked by Gold (0.018) + Crimson (0.016) pinstripes!
    s_cob = (1.0 - smoothstep(0.098, 0.106, ax)) * top_ok
    s_gld = (1.0 - smoothstep(0.008, 0.013, np.abs(ax - 0.125))) * top_ok
    s_red = (1.0 - smoothstep(0.007, 0.012, np.abs(ax - 0.150))) * top_ok

    canvas = mix_col(canvas, COL_COBALT, s_cob)
    canvas = mix_col(canvas, COL_GOLD, s_gld)
    canvas = mix_col(canvas, COL_CRIMSON, s_red)
    guard = np.maximum(guard, np.clip(s_gld + s_red, 0.0, 1.0) * 0.65)

    # 4. Sculpted Side Mirrors: clean deep Midnight Cobalt caps
    is_mirror = (part_map == PART_MIRROR).astype(np.float32)
    if np.any(is_mirror > 0):
        canvas = mix_col(canvas, COL_COBALT, is_mirror)

    # 5. Turbo S Whale-Tail Spoiler Blade Accent:
    #    Keep spoiler top crisp Pearl White with continuing centerline stripes, plus sleek Cobalt outer tips!
    is_spoiler = is_spoiler_f
    if np.any(is_spoiler > 0):
        sp_tips = is_spoiler * smoothstep(0.44, 0.48, ax)
        sp_pin = is_spoiler * (1.0 - smoothstep(0.007, 0.012, np.abs(ax - 0.435)))
        canvas = mix_col(canvas, COL_COBALT, sp_tips)
        canvas = mix_col(canvas, COL_GOLD, sp_pin)
        guard = np.maximum(guard, sp_pin * 0.6)

    # 6. Lower Rocker Satin Carbon Grounding Lip (z < 0.13)
    rocker_lip = (1.0 - smoothstep(0.115, 0.135, z)) * smoothstep(0.45, 0.72, np.abs(ny))
    canvas = mix_col(canvas, COL_CARBON, rocker_lip * 0.90)

    # 7. Forward-Reading Le Mans Works '#17' Door Plates + Gold 'TURBO S' Side Script + Sponsors
    works_bars = [(220, 166, 52), (214, 26, 40)]
    decal_l = render_slanted_race_plate_and_strip(
        number_str="17",
        header_str="WORKS RACING",
        lower_script="PORSCHE  ·  TURBO S",
        sponsors=["TAG HEUER", "MOBIL 1", "MICHELIN"],
        accent_bars=works_bars,
        lower_script_color=(232, 186, 78, 255),
        mirror_layout=False,
        plate_bg=(11, 24, 58, 245),
        plate_border=(236, 192, 86, 248),
        hdr_bg=(242, 245, 250, 250),
        hdr_fg=(12, 26, 62, 255),
        plate_scale=0.96,
    )
    decal_r = render_slanted_race_plate_and_strip(
        number_str="17",
        header_str="WORKS RACING",
        lower_script="PORSCHE  ·  TURBO S",
        sponsors=["TAG HEUER", "MOBIL 1", "MICHELIN"],
        accent_bars=works_bars,
        lower_script_color=(232, 186, 78, 255),
        mirror_layout=True,
        plate_bg=(11, 24, 58, 245),
        plate_border=(236, 192, 86, 248),
        hdr_bg=(242, 245, 250, 250),
        hdr_fg=(12, 26, 62, 255),
        plate_scale=0.96,
    )
    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_l,
        is_left_side=True, x_min=-0.74, x_max=0.66, z_min=0.14, z_max=0.69,
        min_abs_y=0.70, min_abs_ny=0.56, guard_out=guard,
    )
    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_r,
        is_left_side=False, x_min=-0.74, x_max=0.66, z_min=0.14, z_max=0.69,
        min_abs_y=0.70, min_abs_ny=0.56, guard_out=guard,
    )

    # 8. Compact Hood Race Plate '#17' centered on the front hood centerline stripe
    hood_plate = render_hood_mini_plate("17", works_bars, style="slanted", dark_rgb=(11, 24, 58))
    canvas = composite_top_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, hood_plate,
        x_min=1.34, x_max=1.74, y_min=-0.19, y_max=0.19,
        face_front=True, min_nz=0.55, guard_out=guard,
    )

    ao = compute_sculptural_ao(pos_map, nrm_map, valid_mask)
    eff_ao = ao * (1.0 - 0.50 * guard) + 1.0 * (0.50 * guard)
    canvas = np.clip(canvas * eff_ao[..., None], 0.0, 1.0)
    canvas = dilate_rgb(canvas, valid_mask, iters=18)

    skin_im = Image.fromarray((np.clip(canvas, 0.0, 1.0) * 255.0).astype(np.uint8))
    plate_im = make_custom_license_plate("996 TURBO", works_bars, bg_rgb=(10, 24, 58))
    return skin_im, plate_im


# ---------------------------------------------------------------------------
# Livery 4: Porsche 911 Carrera S (997) — Stuttgart Cup Emerald Edition #07
# ---------------------------------------------------------------------------

def build_997s_livery(
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    part_map: np.ndarray,
    valid_mask: np.ndarray,
) -> Tuple[Image.Image, Image.Image]:
    """Porsche 997 Carrera S Stuttgart Cup #07: Liquid Metallic Emerald + Champagne Gold & Roundels."""
    COL_EMERALD = np.array([0.042, 0.395, 0.285], dtype=np.float32)       # Stuttgart Racing Emerald
    COL_EMERALD_DEEP = np.array([0.018, 0.215, 0.155], dtype=np.float32)  # Deep forest lower richness
    COL_GOLD = np.array([0.87, 0.70, 0.31], dtype=np.float32)             # Championship Champagne Gold
    COL_WHITE = np.array([0.88, 0.90, 0.89], dtype=np.float32)            # Crisp Alpine White
    COL_CARBON = np.array([0.048, 0.058, 0.056], dtype=np.float32)

    x = pos_map[..., 0]
    y = pos_map[..., 1]
    z = pos_map[..., 2]
    ax = np.abs(y)
    nx = nrm_map[..., 0]
    ny = nrm_map[..., 1]
    nz = nrm_map[..., 2]

    # 1. Liquid Metallic Stuttgart Racing Emerald base coat
    z_grad = smoothstep(0.08, 0.62, z)
    canvas = COL_EMERALD_DEEP * (1.0 - z_grad[..., None]) + COL_EMERALD * z_grad[..., None]
    guard = np.zeros((SKIN_SIZE, SKIN_SIZE), dtype=np.float32)
    carbon_pat = eval_carbon_weave_3d(x, y, base=0.046, amp=0.022)

    # 2. Iconic Asymmetric Porsche Offset Motorsport Stripes (driver side +Y, centered at Y=+0.21)
    #    Runs cleanly across front nose -> hood -> roof -> rear engine grille deck!
    top_or_nose = np.maximum(
        smoothstep(0.42, 0.72, nz) * smoothstep(0.28, 0.42, z),
        smoothstep(1.92, 2.08, x) * smoothstep(0.22, 0.34, z) * smoothstep(0.35, 0.65, nx),
    )
    d_off = np.abs(y - 0.205)
    # Main wide Champagne Gold stripe (16 cm total -> half_w 0.080)
    st_gold = (1.0 - smoothstep(0.075, 0.082, d_off)) * top_or_nose
    # Inner dark-carbon subtle shadow gap (at 0.090) + crisp Alpine White flanking stripes (at 0.106)
    st_dark = (1.0 - smoothstep(0.005, 0.009, np.abs(d_off - 0.090))) * top_or_nose
    st_white = (1.0 - smoothstep(0.011, 0.015, np.abs(d_off - 0.112))) * top_or_nose
    # Secondary narrower Champagne Gold companion pin on inner centerline side (Y = +0.048)
    st_pin = (1.0 - smoothstep(0.009, 0.013, np.abs(y - 0.045))) * top_or_nose

    canvas = mix_col(canvas, COL_GOLD, st_gold)
    canvas = mix_col(canvas, COL_CARBON, st_dark * 0.90)
    canvas = mix_col(canvas, COL_WHITE, st_white)
    canvas = mix_col(canvas, COL_GOLD, st_pin)
    guard = np.maximum(guard, np.clip(st_gold + st_white + st_pin, 0.0, 1.0) * 0.62)

    # 3. Satin Carbon-Weave Rear Ducktail Spoiler Accent + Pure Sleek Satin Carbon Mirror Caps
    is_mirror = (part_map == PART_MIRROR).astype(np.float32)
    if np.any(is_mirror > 0):
        canvas = canvas * (1.0 - is_mirror[..., None]) + carbon_pat * is_mirror[..., None]

    is_spoiler = (part_map == PART_SPOILER).astype(np.float32)
    if np.any(is_spoiler > 0):
        # Trailing lip of ducktail spoiler in sleek satin carbon + thin gold trailing pinstripe
        sp_lip = is_spoiler * smoothstep(-1.92, -2.00, x)
        sp_gold = is_spoiler * (1.0 - smoothstep(0.008, 0.014, np.abs(x + 1.93)))
        canvas = canvas * (1.0 - sp_lip[..., None]) + carbon_pat * sp_lip[..., None]
        canvas = mix_col(canvas, COL_GOLD, sp_gold)
        guard = np.maximum(guard, sp_gold * 0.6)

    # 4. Lower Rocker Carbon Sill Apron & Front/Rear Diffuser Lip (z < 0.125)
    side_facing = smoothstep(0.45, 0.72, np.abs(ny)) * smoothstep(0.68, 0.78, ax)
    rocker_carb = (1.0 - smoothstep(0.105, 0.128, z)) * side_facing
    front_lip = smoothstep(1.98, 2.08, x) * (1.0 - smoothstep(0.10, 0.13, z))
    rear_lip = smoothstep(-2.02, -2.10, x) * (1.0 - smoothstep(0.14, 0.175, z))
    carb_all = np.clip(np.maximum.reduce([rocker_carb, front_lip, rear_lip]), 0.0, 1.0)
    canvas = canvas * (1.0 - carb_all[..., None]) + carbon_pat * carb_all[..., None]

    # 5. Classic Vintage-Modern White Motorsport Roundel '#07' + Checkered 'CARRERA S' Side Stripe
    gold_255 = (224, 180, 78)
    em_dark_255 = (12, 42, 32)
    decal_l = render_vintage_roundel_door_graphic(
        number_str="07",
        header_str="STUTTGART",
        lower_script="CARRERA S",
        sponsors=["PIRELLI", "MOBIL 1", "BILSTEIN"],
        gold_rgb=gold_255,
        emerald_dark_rgb=em_dark_255,
        mirror_layout=False,
    )
    decal_r = render_vintage_roundel_door_graphic(
        number_str="07",
        header_str="STUTTGART",
        lower_script="CARRERA S",
        sponsors=["PIRELLI", "MOBIL 1", "BILSTEIN"],
        gold_rgb=gold_255,
        emerald_dark_rgb=em_dark_255,
        mirror_layout=True,
    )
    # 997S arches at X=-1.16 and X=+1.18 -> door span X=[-0.70, +0.72], Z=[0.11, 0.68]
    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_l,
        is_left_side=True, x_min=-0.72, x_max=0.72, z_min=0.11, z_max=0.68,
        min_abs_y=0.70, min_abs_ny=0.56, guard_out=guard,
    )
    canvas = composite_side_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, part_map, decal_r,
        is_left_side=False, x_min=-0.72, x_max=0.72, z_min=0.11, z_max=0.68,
        min_abs_y=0.70, min_abs_ny=0.56, guard_out=guard,
    )

    # 6. Balanced Hood Mini-Roundel '#07' on passenger side (Y in [-0.42, -0.04], X in [1.34, 1.72])
    hood_rnd = render_hood_mini_plate(
        "07", [gold_255], style="roundel", gold_rgb=gold_255, dark_rgb=em_dark_255
    )
    canvas = composite_top_decal_3d(
        canvas, pos_map, nrm_map, valid_mask, hood_rnd,
        x_min=1.34, x_max=1.72, y_min=-0.42, y_max=-0.04,
        face_front=True, min_nz=0.55, guard_out=guard,
    )

    ao = compute_sculptural_ao(pos_map, nrm_map, valid_mask)
    eff_ao = ao * (1.0 - 0.50 * guard) + 1.0 * (0.50 * guard)
    canvas = np.clip(canvas * eff_ao[..., None], 0.0, 1.0)
    canvas = dilate_rgb(canvas, valid_mask, iters=18)

    skin_im = Image.fromarray((np.clip(canvas, 0.0, 1.0) * 255.0).astype(np.uint8))
    plate_im = make_custom_license_plate("997 S 07", [gold_255, (238, 242, 240)], bg_rgb=(10, 44, 34))
    return skin_im, plate_im


# ---------------------------------------------------------------------------
# Car Specifications & Unified Upgraded GLB Packer
# ---------------------------------------------------------------------------

CAR_SPECS: Dict[str, dict] = {
    "BMWM3GTR": {
        "title": "BMW M3 GTR — BMW Motorsport 24H Nürburgring #42",
        "builder": build_bmwm3gtr_livery,
        "skin_metallic": 0.64,
        "skin_roughness": 0.20,
        "rim_factor": [0.95, 0.97, 1.0, 1.0],
        "rim_metallic": 0.66,
        "rim_roughness": 0.23,
        "carbon_uv_scale": 3.4,
        "tire_mat": "BMWM3GTR_TIRE",
    },
    "911GT2": {
        "title": "Porsche 911 GT2 — Weissach Clubsport #96",
        "builder": build_911gt2_livery,
        "skin_metallic": 0.60,
        "skin_roughness": 0.19,
        "rim_factor": [0.91, 0.93, 0.96, 1.0],
        "rim_metallic": 0.66,
        "rim_roughness": 0.23,
        "carbon_uv_scale": 3.2,
        "tire_mat": "911GT2_TIRE",
    },
    "911TURBO": {
        "title": "Porsche 911 Turbo S — Le Mans Works Heritage #17",
        "builder": build_911turbo_livery,
        "skin_metallic": 0.72,
        "skin_roughness": 0.20,
        "rim_factor": [0.96, 0.98, 1.0, 1.0],
        "rim_metallic": 0.66,
        "rim_roughness": 0.22,
        "carbon_uv_scale": 1.0,
        "tire_mat": "911TURBO_TIRE",
    },
    "997S": {
        "title": "Porsche 911 Carrera S (997) — Stuttgart Cup Emerald #07",
        "builder": build_997s_livery,
        "skin_metallic": 0.76,
        "skin_roughness": 0.20,
        "rim_factor": [0.96, 0.95, 0.92, 1.0],
        "rim_metallic": 0.66,
        "rim_roughness": 0.22,
        "carbon_uv_scale": 1.0,
        "tire_mat": "997S_TIRE",
    },
}


def pack_upgraded_nfsmw_car(car_id: str, preview_dir: Optional[pathlib.Path] = None) -> None:
    spec = CAR_SPECS[car_id]
    export_dir = ROOT / "out" / car_id
    out_glb = export_dir / f"{car_id}.glb"
    asset_glb = ROOT / "assets" / "models" / f"{car_id}.glb"

    obj_path = export_dir / "geometry.obj"
    mtl_path = export_dir / "material.mtl"
    car_json_path = export_dir / "car.json"

    print(f"\n================ {spec['title']} ================")
    mtl_mats = _parse_mtl(mtl_path)
    car_info = json.loads(car_json_path.read_text(encoding="utf-8"))
    car_name = car_info.get("car", car_id)

    print(f"[1/4] Parsing {car_id} geometry.obj & rasterizing 3D coordinates to 2048x2048 UV...")
    positions, uvs, normals, objects = _parse_obj_objects(obj_path)
    pos_map, nrm_map, part_map, valid_mask = rasterize_nfsmw_skin_3d(
        positions, uvs, normals, objects, size=SKIN_SIZE
    )

    print(f"[2/4] Synthesizing bespoke 2048x2048 livery + custom license plate + PBR textures...")
    builder: Callable = spec["builder"]
    skin_im, plate_im = builder(pos_map, nrm_map, part_map, valid_mask)
    carbon_im = bmw_hero.build_dark_twill_carbon(512)
    doorline_im = bmw_hero.build_dark_doorline(export_dir / "assets" / "DOORLINE.png")

    if preview_dir is not None:
        preview_dir.mkdir(parents=True, exist_ok=True)
        skin_im.save(preview_dir / f"{car_id}_SKIN1_2048.png")
        plate_im.save(preview_dir / f"{car_id}_PLATE.png")

    override_pngs: Dict[str, bytes] = {
        f"assets/{car_id}_SKIN1.png": _img_to_png_bytes(skin_im),
        "assets/CARBONFIBRE.png": _img_to_png_bytes(carbon_im),
        "assets/DOORLINE.png": _img_to_png_bytes(doorline_im),
        "assets/LICENSEPLATE.png": _img_to_png_bytes(plate_im),
    }

    wheels_meta = car_info.get("wheels", [])
    ground_lift = 0.0
    if wheels_meta:
        min_tire_z = min(w["position"][2] - w["radius"] for w in wheels_meta)
        ground_lift = -min_tire_z

    grouped_tris: Dict[str, Dict[Tuple[Optional[str], str], list]] = {
        "body": defaultdict(list),
        "front_wheel": defaultdict(list),
        "front_brake": defaultdict(list),
        "rear_brake": defaultdict(list),
    }

    for obj_name, mat_map in objects.items():
        inc, grp = _should_include_object(obj_name, False)
        if not inc:
            continue
        shader = _classify_shader(obj_name)
        for mat_name, tris in mat_map.items():
            if not tris:
                continue
            grouped_tris[grp][(mat_name, shader)].extend(tris)

    gltf: dict = {
        "asset": {
            "version": "2.0",
            "generator": f"TailsLab + NFS-MW Bespoke Livery Packer ({car_id})",
        },
        "scene": 0,
        "scenes": [{"name": car_name, "nodes": []}],
        "nodes": [],
        "meshes": [],
        "materials": [],
        "textures": [],
        "images": [],
        "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}],
        "buffers": [],
        "bufferViews": [],
        "accessors": [],
    }
    binary = bytearray()

    def add_buffer_view(raw_bytes: bytes, target: Optional[int] = None) -> int:
        _align4(binary)
        bv = {"buffer": 0, "byteOffset": len(binary), "byteLength": len(raw_bytes)}
        if target is not None:
            bv["target"] = target
        binary.extend(raw_bytes)
        gltf["bufferViews"].append(bv)
        return len(gltf["bufferViews"]) - 1

    texture_cache: Dict[str, int] = {}

    def get_texture_index(rel_path: str) -> Optional[int]:
        if rel_path in texture_cache:
            return texture_cache[rel_path]
        img_path = export_dir / rel_path
        if rel_path in override_pngs:
            raw = override_pngs[rel_path]
        else:
            if not img_path.exists() or _image_is_blank(img_path):
                return None
            raw = img_path.read_bytes()
        bv_idx = add_buffer_view(raw)
        img_idx = len(gltf["images"])
        gltf["images"].append({"bufferView": bv_idx, "mimeType": "image/png", "name": img_path.stem})
        tex_idx = len(gltf["textures"])
        gltf["textures"].append({"sampler": 0, "source": img_idx, "name": img_path.stem})
        texture_cache[rel_path] = tex_idx
        return tex_idx

    material_cache: Dict[Tuple[Optional[str], str], int] = {}

    def get_material_index(mat_name: Optional[str], shader: str) -> int:
        key = (mat_name, shader)
        if key in material_cache:
            return material_cache[key]
        mtl = mtl_mats.get(mat_name or "", {})
        rel_tex = mtl.get("map_Kd")
        alpha_mode = mtl.get("alpha_mode", "opaque")
        tex_idx = get_texture_index(rel_tex) if rel_tex else None

        pbr: dict = {"metallicFactor": 0.0, "roughnessFactor": 0.65}
        mat: dict = {
            "name": f"{mat_name or 'untextured'}__{shader}" if shader else (mat_name or "untextured"),
            "pbrMetallicRoughness": pbr,
            "doubleSided": True,
        }

        if shader == "CARSKIN":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = float(spec["skin_metallic"])
            pbr["roughnessFactor"] = float(spec["skin_roughness"])
        elif shader == "ALUMINUM":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [0.78, 0.82, 0.88, 1.0]
            pbr["metallicFactor"] = 0.78
            pbr["roughnessFactor"] = 0.26
        elif shader == "CHROME":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [0.92, 0.94, 0.97, 1.0]
            pbr["metallicFactor"] = 0.90
            pbr["roughnessFactor"] = 0.16
        elif shader == "MAGSILVER":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = list(spec["rim_factor"])
            pbr["metallicFactor"] = float(spec["rim_metallic"])
            pbr["roughnessFactor"] = float(spec["rim_roughness"])
        elif shader in ("CARBONFIBER", "CARBONFIBER2"):
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.28
            pbr["roughnessFactor"] = 0.24
        elif shader == "RUBBER":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            if mat_name == spec["tire_mat"]:
                pbr["baseColorFactor"] = [0.38, 0.39, 0.42, 1.0]
            else:
                pbr["baseColorFactor"] = [0.54, 0.55, 0.58, 1.0]
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.86
        elif shader == "WINDSHIELD":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                pbr["baseColorFactor"] = [0.68, 0.76, 0.84, 0.54]
            else:
                pbr["baseColorFactor"] = [0.06, 0.09, 0.12, 0.54]
            pbr["metallicFactor"] = 0.12
            pbr["roughnessFactor"] = 0.06
            mat["alphaMode"] = "BLEND"
        elif shader == "WINDOWMASK":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 0.88]
            else:
                pbr["baseColorFactor"] = [0.02, 0.02, 0.02, 0.88]
            pbr["roughnessFactor"] = 0.32
            mat["alphaMode"] = "BLEND"
        elif shader == "HEADLIGHTGLASS":
            # Crystal-clear optical glass cover so projector lenses gleam cleanly (no foggy milk)
            pbr["baseColorFactor"] = [0.90, 0.94, 1.0, 0.085]
            pbr["metallicFactor"] = 0.05
            pbr["roughnessFactor"] = 0.035
            mat["alphaMode"] = "BLEND"
        elif shader == "CLEARPLASTIC":
            # Clear glossy fog/turn-signal lens glass (e.g., 997S front bumper lenses)
            pbr["baseColorFactor"] = [0.76, 0.82, 0.88, 0.14]
            pbr["metallicFactor"] = 0.08
            pbr["roughnessFactor"] = 0.05
            mat["alphaMode"] = "BLEND"
        elif shader == "HEADLIGHTREFLECTOR":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.72
            pbr["roughnessFactor"] = 0.18
        elif shader == "BRAKELIGHT":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            else:
                pbr["baseColorFactor"] = [0.75, 0.04, 0.04, 1.0]
            pbr["metallicFactor"] = 0.06
            pbr["roughnessFactor"] = 0.14
        elif shader == "DULLPLASTIC":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["metallicFactor"] = 0.04
            pbr["roughnessFactor"] = 0.72
        elif shader == "MOLDINGS":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [0.34, 0.35, 0.38, 1.0]
            pbr["metallicFactor"] = 0.08
            pbr["roughnessFactor"] = 0.55
        elif shader == "DIABLOHP":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.85
            mat["alphaMode"] = "BLEND"
        elif shader == "LICENSEPLATE":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.12
            pbr["roughnessFactor"] = 0.30
        elif shader in ("CALIPER", "CALIPERDECAL"):
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["metallicFactor"] = 0.25
            pbr["roughnessFactor"] = 0.28
        elif shader == "BRAKEDISC":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["metallicFactor"] = 0.78
            pbr["roughnessFactor"] = 0.32
            mat["alphaMode"] = "MASK"
            mat["alphaCutoff"] = 0.45
        else:
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                has_trans = (rel_tex in override_pngs) or (
                    rel_tex and _image_has_transparency(export_dir / rel_tex)
                )
                if alpha_mode == "blend" and has_trans:
                    mat["alphaMode"] = "BLEND"
                elif alpha_mode == "cutout" and has_trans:
                    mat["alphaMode"] = "MASK"
                    mat["alphaCutoff"] = 0.45
            else:
                kd = mtl.get("Kd", [0.55, 0.55, 0.58])
                pbr["baseColorFactor"] = [kd[0], kd[1], kd[2], 1.0]

        idx = len(gltf["materials"])
        gltf["materials"].append(mat)
        material_cache[key] = idx
        return idx

    carbon_uv_scale = float(spec["carbon_uv_scale"])

    def build_mesh(mesh_name: str, mat_tris: Dict[Tuple[Optional[str], str], list]) -> Optional[int]:
        primitives = []
        for (mat_name, shader), tris in mat_tris.items():
            if not tris:
                continue
            uv_mul = carbon_uv_scale if shader in ("CARBONFIBER", "CARBONFIBER2") else 1.0
            v_map: Dict[Tuple[int, int, int], int] = {}
            out_pos: List[Tuple[float, float, float]] = []
            out_nrm: List[Tuple[float, float, float]] = []
            out_uv: List[Tuple[float, float]] = []
            out_idx: List[int] = []
            has_uv = False
            has_nrm = False

            for tri in tris:
                for corner in tri:
                    gi = v_map.get(corner)
                    if gi is None:
                        vi, vti, vni = corner
                        p = _zup_to_yup(positions[vi])
                        out_pos.append(p)
                        if 0 <= vni < len(normals):
                            out_nrm.append(_normalize(_zup_to_yup(normals[vni])))
                            has_nrm = True
                        else:
                            out_nrm.append((0.0, 1.0, 0.0))
                        if 0 <= vti < len(uvs):
                            u0, v0 = uvs[vti]
                            out_uv.append((u0 * uv_mul, v0 * uv_mul))
                            has_uv = True
                        else:
                            out_uv.append((0.0, 0.0))
                        gi = len(out_pos) - 1
                        v_map[corner] = gi
                    out_idx.append(gi)

            if not out_pos or not out_idx:
                continue

            xs = [p[0] for p in out_pos]
            ys = [p[1] for p in out_pos]
            zs = [p[2] for p in out_pos]

            pos_bv = add_buffer_view(b"".join(struct.pack("<3f", *p) for p in out_pos), target=34962)
            pos_acc = len(gltf["accessors"])
            gltf["accessors"].append({
                "bufferView": pos_bv,
                "componentType": 5126,
                "count": len(out_pos),
                "type": "VEC3",
                "min": [min(xs), min(ys), min(zs)],
                "max": [max(xs), max(ys), max(zs)],
            })
            attrs = {"POSITION": pos_acc}

            if has_nrm:
                nrm_bv = add_buffer_view(b"".join(struct.pack("<3f", *n) for n in out_nrm), target=34962)
                nrm_acc = len(gltf["accessors"])
                gltf["accessors"].append({
                    "bufferView": nrm_bv,
                    "componentType": 5126,
                    "count": len(out_nrm),
                    "type": "VEC3",
                })
                attrs["NORMAL"] = nrm_acc

            if has_uv:
                uv_bv = add_buffer_view(b"".join(struct.pack("<2f", *t) for t in out_uv), target=34962)
                uv_acc = len(gltf["accessors"])
                gltf["accessors"].append({
                    "bufferView": uv_bv,
                    "componentType": 5126,
                    "count": len(out_uv),
                    "type": "VEC2",
                })
                attrs["TEXCOORD_0"] = uv_acc

            if len(out_pos) < 65536:
                idx_bytes = b"".join(struct.pack("<H", i) for i in out_idx)
                comp_type = 5123
            else:
                idx_bytes = b"".join(struct.pack("<I", i) for i in out_idx)
                comp_type = 5125
            idx_bv = add_buffer_view(idx_bytes, target=34963)
            idx_acc = len(gltf["accessors"])
            gltf["accessors"].append({
                "bufferView": idx_bv,
                "componentType": comp_type,
                "count": len(out_idx),
                "type": "SCALAR",
            })

            primitives.append({
                "attributes": attrs,
                "indices": idx_acc,
                "material": get_material_index(mat_name, shader),
            })

        if not primitives:
            return None
        mesh_idx = len(gltf["meshes"])
        gltf["meshes"].append({"name": mesh_name, "primitives": primitives})
        return mesh_idx

    print(f"[3/4] Packing self-contained glTF 2.0 binary (.glb) for {car_id}...")
    root_children = []
    body_mesh = build_mesh(f"{car_name}_BODY", grouped_tris["body"])
    if body_mesh is not None:
        node_idx = len(gltf["nodes"])
        gltf["nodes"].append({"name": f"{car_name}_BODY", "mesh": body_mesh})
        root_children.append(node_idx)

    if wheels_meta:
        wheel_mesh = build_mesh(f"{car_name}_WHEEL", grouped_tris["front_wheel"])
        fbrake_mesh = build_mesh(f"{car_name}_FRONT_BRAKE", grouped_tris["front_brake"])
        rbrake_mesh = build_mesh(f"{car_name}_REAR_BRAKE", grouped_tris["rear_brake"])

        raw_ys = [positions[vi][1] for ts in grouped_tris["front_wheel"].values() for tri in ts for vi, _, _ in tri]
        raw_wheel_w = (max(raw_ys) - min(raw_ys)) if raw_ys else 0.228
        raw_rs = [
            math.hypot(positions[vi][0], positions[vi][2])
            for ts in grouped_tris["front_wheel"].values()
            for tri in ts
            for vi, _, _ in tri
        ]
        raw_r = max(raw_rs) if raw_rs else 0.330

        labels = {0: "FL", 1: "FR", 2: "RR", 3: "RL"}
        for w in wheels_meta:
            idx = w["index"]
            pos_zup = w["position"]
            pos_yup = list(_zup_to_yup(tuple(pos_zup)))
            is_left = pos_zup[1] > 0
            rot = [0.0, 1.0, 0.0, 0.0] if is_left else [0.0, 0.0, 0.0, 1.0]
            sx = w["radius"] / raw_r if raw_r > 1e-4 else 1.0
            sz = w["width"] / raw_wheel_w if raw_wheel_w > 1e-4 else 1.0
            wname = labels.get(idx, f"W{idx}")
            if wheel_mesh is not None:
                ni = len(gltf["nodes"])
                gltf["nodes"].append({
                    "name": f"{car_name}_WHEEL_{wname}",
                    "mesh": wheel_mesh,
                    "translation": pos_yup,
                    "rotation": rot,
                    "scale": [sx, sx, sz],
                })
                root_children.append(ni)
            bmesh = fbrake_mesh if idx in (0, 1) else rbrake_mesh
            if bmesh is not None:
                inward = -0.05 if is_left else 0.05
                bpos = list(_zup_to_yup((pos_zup[0], pos_zup[1] + inward, pos_zup[2])))
                bi = len(gltf["nodes"])
                gltf["nodes"].append({
                    "name": f"{car_name}_BRAKE_{wname}",
                    "mesh": bmesh,
                    "translation": bpos,
                    "rotation": rot,
                })
                root_children.append(bi)

    root_idx = len(gltf["nodes"])
    gltf["nodes"].append({
        "name": car_name,
        "translation": [0.0, ground_lift, 0.0],
        "children": root_children,
    })
    gltf["scenes"][0]["nodes"].append(root_idx)

    _align4(binary)
    gltf["buffers"].append({"byteLength": len(binary)})
    json_bytes = bytearray(json.dumps(gltf, separators=(",", ":")).encode("utf-8"))
    _align4(json_bytes, b" ")

    total_len = 12 + 8 + len(json_bytes) + 8 + len(binary)
    glb_bytes = (
        struct.pack("<4sII", b"glTF", 2, total_len)
        + struct.pack("<I4s", len(json_bytes), b"JSON")
        + bytes(json_bytes)
        + struct.pack("<I4s", len(binary), b"BIN\x00")
        + bytes(binary)
    )

    print(f"[4/4] Writing {out_glb.name} & {asset_glb.relative_to(ROOT)}...")
    for target_path in (out_glb, asset_glb):
        target_path.parent.mkdir(parents=True, exist_ok=True)
        target_path.write_bytes(glb_bytes)
    print(f"      Done: {car_id}.glb = {total_len / (1024 * 1024):.2f} MB (images={len(gltf['images'])})")


def main() -> None:
    parser = argparse.ArgumentParser(description="Apply bespoke 2048x2048 liveries to remaining NFSMW cars.")
    parser.add_argument(
        "--cars",
        nargs="+",
        choices=list(CAR_SPECS.keys()),
        default=list(CAR_SPECS.keys()),
        help="Cars to process (default: all 4 remaining NFSMW vehicles).",
    )
    parser.add_argument(
        "--preview-dir",
        type=pathlib.Path,
        default=None,
        help="Optional directory to save generated 2048x2048 SKIN1 & plate preview PNGs.",
    )
    args = parser.parse_args()

    for car_id in args.cars:
        pack_upgraded_nfsmw_car(car_id, preview_dir=args.preview_dir)


if __name__ == "__main__":
    main()
