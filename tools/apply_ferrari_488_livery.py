#!/usr/bin/env python3
"""Generate Ferrari 488 Challenge Evo 'Corse Clienti #28' livery & upgraded GLB.

Features:
- Iconic Rosso Corsa (#CC1018) metallic clearcoat main bodywork with 3D-space baked
  Corse Clienti #28 factory racing livery (zero UV seams, enhanced AO crevice depth)
- Sculpted factory 3-tone trim preserved & refined:
    * Bianco Avus Pearl White (`carpaint_white` -> `livery_white`) aero slashes, hood scoop
      surround, full lower rocker stripe, rear shoulder slashes, and wing endplate trim
    * Grigio Scuro Gunmetal (`carpaint_gray`) hood/roof spears, sweeping side beltline blade,
      side intake wedges, and rear vent surrounds
- Sleek carbon-black slanted Ferrari Challenge number backing plates on both doors & roof
  with razor-sharp white borders and horizontal Italian Tricolore (Verde/Bianco/Rosso) bars
  aligned directly behind the 3D sculpted non-mirrored '28' race numbers
- Surgically split 3D sculpted '28' race numbers (`livery_number`, crisp gloss racing white)
  on both doors, roof, and nose
- Dedicated clearcoated 2x2 twill carbon rear wing (`wing_carbon_livery`) with non-mirrored
  centered 'FERRARI' wordmark + full-width Italian Tricolore trailing band + '488 EVO' endplates
- Custom 'IT | 488 EVO 28' satin-carbon rear race license plate (replacing Asphalt 8 branding)
- Ultra-fine dark 2x2 twill carbon aero (`tiled_carbon`), deep smoked cabin glass (`glass_windows`),
  crystal-clear optical light lenses (`glass_light`), matte racing slick rubber (`tyres`),
  preserved Scuderia Ferrari shields, Pirelli P ZERO sidewalls, red Ferrari calipers, and
  filtered straight-alpha emissive LEDs (`glows`) with floating headlight flares removed.
"""

import argparse
import json
import math
import struct
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT_DIR))
sys.path.insert(0, str(ROOT_DIR / "tools"))
import apply_amg_p_one_livery as amg  # noqa: E402
import convert_a8_car as a8  # noqa: E402

DEFAULT_PIG = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/models/"
    "car_ferrari_488_challenge_evo.pig"
)
DEFAULT_TEX_DIR = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures"
)
DEFAULT_OUT_GLB = ROOT_DIR / "assets/models/FERRARI_488_CHALLENGE_EVO.glb"
FONT_DIR_NFS17 = Path(
    "/Users/voidvon/Downloads/games/极品飞车17/extracted/apk_assets/published/fonts"
)

# Ferrari Corse Clienti #28 palette (sRGB 0..1)
COL_ROSSO_CORSA = np.array([0.82, 0.055, 0.070], dtype=np.float32)  # Iconic Rosso Corsa
COL_ROSSO_DEEP = np.array([0.58, 0.032, 0.044], dtype=np.float32)  # Deep lower-body crimson
COL_CARBON_DARK = np.array([0.055, 0.062, 0.075], dtype=np.float32)  # Satin carbon backing
COL_BIANCO = np.array([0.84, 0.85, 0.87], dtype=np.float32)  # Studio-balanced Bianco Avus white
COL_GRIGIO_SCURO = np.array([0.16, 0.175, 0.205], dtype=np.float32)  # Grigio Scuro gunmetal
COL_ITA_GREEN = np.array([0.00, 0.56, 0.26], dtype=np.float32)  # Tricolore Verde #008F42
COL_ITA_WHITE = np.array([0.86, 0.87, 0.89], dtype=np.float32)  # Studio-balanced Tricolore Bianco
COL_ITA_RED = np.array([0.84, 0.11, 0.16], dtype=np.float32)  # Tricolore Rosso #D61C29


def load_font(size: int, italic: bool = False) -> ImageFont.FreeTypeFont:
    candidates = (
        [
            FONT_DIR_NFS17 / "gothamboldita.ttf",
            FONT_DIR_NFS17 / "gothamblack.ttf",
            ROOT_DIR / "assets/fonts/RacingSansOne-Regular.ttf",
        ]
        if italic
        else [
            FONT_DIR_NFS17 / "gothamblack.ttf",
            FONT_DIR_NFS17 / "gothambold.ttf",
            Path("/System/Library/Fonts/Supplemental/Arial Black.ttf"),
            Path("/System/Library/Fonts/Helvetica.ttc"),
        ]
    )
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


def box_mask_2d(
    u: np.ndarray,
    v: np.ndarray,
    u0: float,
    u1: float,
    v0: float,
    v1: float,
    feather: float = 0.004,
) -> np.ndarray:
    mu = smoothstep(u0 - feather, u0 + feather, u) * (
        1.0 - smoothstep(u1 - feather, u1 + feather, u)
    )
    mv = smoothstep(v0 - feather, v0 + feather, v) * (
        1.0 - smoothstep(v1 - feather, v1 + feather, v)
    )
    return mu * mv


def synthesize_ferrari_body_paint(
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    occ_rgb: np.ndarray,
    occ_mk: Optional[np.ndarray],
) -> np.ndarray:
    """Evaluate Ferrari 488 Challenge Evo 'Corse Clienti #28' livery in 3D A8 space."""
    x = pos_map[..., 0]
    y = pos_map[..., 1]
    z = pos_map[..., 2]
    nx = nrm_map[..., 0]
    nz = nrm_map[..., 2]
    ax = np.abs(x)

    # 1. Base coat: vibrant Rosso Corsa with subtle deeper crimson richness near lower rocker
    z_rich = smoothstep(0.18, 0.62, z)
    paint = (
        COL_ROSSO_DEEP * (1.0 - z_rich[..., None])
        + COL_ROSSO_CORSA * z_rich[..., None]
    )

    # Track un-darkened graphic mask so crisp white/tricolore stay luminous
    graphic_luma_guard = np.zeros_like(x, dtype=np.float32)

    # 2. Lower rocker carbon-black aero skirt transition (below sculpted white rocker stripe)
    # The sculpted carpaint_white rocker stripe runs around z ~ 0.25..0.31 along the doors.
    # Grounding the extreme lower pinch weld (z < 0.235) in satin carbon gives slammed race stance.
    rocker_side = (
        smoothstep(0.55, 0.80, np.abs(nx))
        * smoothstep(0.78, 0.90, ax)
        * smoothstep(-0.98, -0.82, y)
        * (1.0 - smoothstep(0.86, 1.02, y))
        * (1.0 - smoothstep(0.215, 0.250, z))
    )
    paint = paint * (1.0 - rocker_side[..., None] * 0.92) + COL_CARBON_DARK * (
        rocker_side[..., None] * 0.92
    )

    # 3. Corse Clienti Door Number Backing Plate (aligned behind sculpted 3D '28' on BOTH doors)
    # Sculpted '28' sits at Y=[-0.880, -0.320], Z=[0.385, 0.561], |X|=[0.96, 0.99]
    door_zone = smoothstep(0.62, 0.84, np.abs(nx)) * smoothstep(0.82, 0.92, ax)
    door_outer = box_mask_2d(y, z, -0.945, -0.255, 0.348, 0.628, feather=0.004) * door_zone
    door_inner = box_mask_2d(y, z, -0.933, -0.267, 0.360, 0.616, feather=0.004) * door_zone
    door_border = np.clip(door_outer - door_inner, 0.0, 1.0)

    # Horizontal Italian Tricolore header bar inside top of door plate (stacked in Z -> 100% identical L/R)
    bar_y = smoothstep(-0.927, -0.919, y) * (1.0 - smoothstep(-0.273, -0.265, y)) * door_zone
    bar_green = bar_y * smoothstep(0.598, 0.602, z) * (1.0 - smoothstep(0.612, 0.616, z))
    bar_white = bar_y * smoothstep(0.586, 0.590, z) * (1.0 - smoothstep(0.598, 0.602, z))
    bar_red = bar_y * smoothstep(0.574, 0.578, z) * (1.0 - smoothstep(0.586, 0.590, z))
    # Subtle thin white separator line below tricolor header
    bar_sep = bar_y * smoothstep(0.568, 0.571, z) * (1.0 - smoothstep(0.573, 0.576, z))

    paint = paint * (1.0 - door_outer[..., None]) + COL_CARBON_DARK * door_outer[..., None]
    paint = paint * (1.0 - door_border[..., None]) + COL_BIANCO * door_border[..., None]
    paint = paint * (1.0 - bar_green[..., None]) + COL_ITA_GREEN * bar_green[..., None]
    paint = paint * (1.0 - bar_white[..., None]) + COL_ITA_WHITE * bar_white[..., None]
    paint = paint * (1.0 - bar_red[..., None]) + COL_ITA_RED * bar_red[..., None]
    paint = paint * (1.0 - bar_sep[..., None] * 0.45) + COL_BIANCO * (bar_sep[..., None] * 0.45)
    graphic_luma_guard = np.maximum(
        graphic_luma_guard,
        np.clip(door_border + bar_green + bar_white + bar_red, 0.0, 1.0),
    )

    # 4. Roof Center Corse Clienti Carbon Spine + Tricolore Ribbons (framing sculpted '28' on roof!)
    # Sculpted roof '28' sits at X=[-0.251, 0.247], Y=[-0.058, 0.095], Z=[1.233, 1.241]
    # Twin sculpted carpaint_gray spears run along |X| ~ 0.30..0.38 on the roof (Y in [-0.45, +0.60])
    roof_facing = smoothstep(0.62, 0.85, nz) * smoothstep(1.10, 1.18, z)
    roof_panel = (
        (1.0 - smoothstep(0.285, 0.296, ax))
        * smoothstep(-0.46, -0.42, y)
        * (1.0 - smoothstep(0.42, 0.48, y))
        * roof_facing
    )
    # Crisp thin white edge lines framing the carbon roof spine cleanly inside the gray spears
    roof_edge_w = (
        smoothstep(0.273, 0.279, ax)
        * (1.0 - smoothstep(0.288, 0.295, ax))
        * smoothstep(-0.45, -0.41, y)
        * (1.0 - smoothstep(0.41, 0.46, y))
        * roof_facing
    )
    # Horizontal Italian Tricolore band across front of roof panel (Y in [-0.30, -0.175], ahead of '28')
    # Stacked in Y -> 100% symmetric in |X|, zero UV mirroring issues!
    roof_tri_x = (1.0 - smoothstep(0.268, 0.275, ax)) * roof_facing
    rt_green = roof_tri_x * smoothstep(-0.300, -0.294, y) * (1.0 - smoothstep(-0.262, -0.256, y))
    rt_white = roof_tri_x * smoothstep(-0.260, -0.254, y) * (1.0 - smoothstep(-0.222, -0.216, y))
    rt_red = roof_tri_x * smoothstep(-0.220, -0.214, y) * (1.0 - smoothstep(-0.182, -0.176, y))

    # Matching slim Tricolore accent bar behind roof '28' (Y in [+0.20, +0.275])
    rb_green = roof_tri_x * smoothstep(0.200, 0.205, y) * (1.0 - smoothstep(0.223, 0.228, y))
    rb_white = roof_tri_x * smoothstep(0.225, 0.230, y) * (1.0 - smoothstep(0.248, 0.253, y))
    rb_red = roof_tri_x * smoothstep(0.250, 0.255, y) * (1.0 - smoothstep(0.273, 0.278, y))

    paint = paint * (1.0 - roof_panel[..., None]) + COL_CARBON_DARK * roof_panel[..., None]
    paint = paint * (1.0 - roof_edge_w[..., None]) + COL_BIANCO * roof_edge_w[..., None]
    for mask_c, col_c in (
        (rt_green + rb_green, COL_ITA_GREEN),
        (rt_white + rb_white, COL_ITA_WHITE),
        (rt_red + rb_red, COL_ITA_RED),
    ):
        mc = np.clip(mask_c, 0.0, 1.0)
        paint = paint * (1.0 - mc[..., None]) + col_c * mc[..., None]
        graphic_luma_guard = np.maximum(graphic_luma_guard, mc)
    graphic_luma_guard = np.maximum(graphic_luma_guard, roof_edge_w)

    # 5. Front nose subtle carbon backing behind 'nose_28' (X=[-0.092, 0.087], Y=[-2.126, -2.070])
    # Nestled cleanly inside the white hood V-scoop frame so nose '28' pops starkly!
    nose_facing = smoothstep(0.45, 0.72, nz) * smoothstep(0.60, 0.65, z)
    nose_pad = (
        (1.0 - smoothstep(0.115, 0.125, ax))
        * smoothstep(-2.165, -2.155, y)
        * (1.0 - smoothstep(-2.035, -2.025, y))
        * nose_facing
    )
    paint = paint * (1.0 - nose_pad[..., None]) + COL_CARBON_DARK * nose_pad[..., None]

    # 6. Multiply baked Asphalt 8 AO with crisp panel crevice depth
    ao = occ_rgb.mean(axis=2)
    ao_shaped = np.clip((ao - 0.03) / 0.93, 0.0, 1.0) ** 1.15
    if occ_mk is not None:
        mk_r = occ_mk[..., 0]
        mk_g = occ_mk[..., 1]
        seam_factor = np.clip(mk_g - mk_r, 0.0, 1.0)
        ao_shaped *= 1.0 - 0.20 * seam_factor

    # Keep graphic accents clean & luminous while preserving natural AO shading
    ao_final = ao_shaped * (1.0 - 0.35 * graphic_luma_guard) + 0.35 * graphic_luma_guard
    out = paint * (0.16 + 0.84 * ao_final[..., None])
    return np.clip(out, 0.0, 1.0)


def synthesize_accent_paint(
    occ_rgb: np.ndarray,
    base_col: np.ndarray,
    ao_floor: float = 0.45,
) -> np.ndarray:
    """Tint sculpted factory accent trim (`carpaint_white` / `carpaint_gray`) cleanly with AO."""
    ao = np.clip(occ_rgb.mean(axis=2), 0.18, 1.0)
    shade = ao_floor + (1.0 - ao_floor) * ao
    return np.clip(base_col[None, None, :] * shade[..., None], 0.0, 1.0)


def make_ferrari_wing_livery_texture(carbon_tile: Image.Image) -> Image.Image:
    """Create a 1024x512 clearcoated carbon atlas for the 488 Challenge Evo rear wing:
      - Top half (v in [0.0, 0.55]): Upper wing blade with centered white 'FERRARI' +
        full-width Italian Tricolore trailing-edge stripe
      - Bottom-left (u in [0.0, 0.5], v in [0.55, 1.0]): Left outer carbon endplate ('488 EVO' + Tricolore)
      - Bottom-right (u in [0.5, 1.0], v in [0.55, 1.0]): Right outer carbon endplate ('488 EVO' + Tricolore)
    """
    W, H = 1024, 512
    tile = carbon_tile.resize((64, 64), Image.LANCZOS)
    atlas = Image.new("RGB", (W, H))
    for ty in range(0, H, 64):
        for tx in range(0, W, 64):
            atlas.paste(tile, (tx, ty))

    draw = ImageDraw.Draw(atlas)

    # --- Top wing blade (v: leading edge ~0.04 -> trailing edge ~0.51) ---
    # Subtle thin white leading-edge highlight
    draw.rectangle([36, int(H * 0.052), W - 36, int(H * 0.064)], fill=(228, 232, 238))

    # Crisp full-width Italian Tricolore trailing-edge band (Verde / Bianco / Rosso)
    band_y0 = int(H * 0.432)
    band_h = 11
    draw.rectangle([24, band_y0, W - 24, band_y0 + band_h], fill=(0, 148, 70))
    draw.rectangle(
        [24, band_y0 + band_h, W - 24, band_y0 + band_h * 2], fill=(246, 248, 250)
    )
    draw.rectangle(
        [24, band_y0 + band_h * 2, W - 24, band_y0 + band_h * 3], fill=(218, 28, 40)
    )

    # Bold centered white 'FERRARI' wordmark across the 2.05m wing span
    font_ferrari = load_font(112, italic=True)
    word = "FERRARI"
    tb = draw.textbbox((0, 0), word, font=font_ferrari)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    tx = (W - tw) * 0.5 - tb[0]
    ty = int(H * 0.235) - th * 0.5 - tb[1]
    # Crisp dark drop shadow for depth on carbon weave
    draw.text((tx + 4, ty + 4), word, font=font_ferrari, fill=(8, 10, 14))
    draw.text((tx, ty), word, font=font_ferrari, fill=(248, 250, 252))

    # --- Outer Carbon Endplates (keep cleanly inside safe middle zone, ahead of white trailing lip) ---
    font_ep_big = load_font(54, italic=True)
    font_ep_sub = load_font(24, italic=True)
    for is_right, ox in ((False, int(W * 0.03)), (True, int(W * 0.53))):
        ew = int(W * 0.44)
        eh = int(H * 0.36)
        oy = int(H * 0.59)
        # Note: sculpted carpaint_white covers the trailing edge, so center graphics slightly toward leading side
        shift_x = -26 if not is_right else 26
        cx_mid = ox + ew * 0.5 + shift_x

        # Italian Tricolore short horizontal bar above text
        bw = 170
        bx0 = int(cx_mid - bw * 0.5)
        by0 = oy + int(eh * 0.24)
        draw.rectangle([bx0, by0, bx0 + bw // 3, by0 + 9], fill=(0, 148, 70))
        draw.rectangle([bx0 + bw // 3, by0, bx0 + (2 * bw) // 3, by0 + 9], fill=(246, 248, 250))
        draw.rectangle([bx0 + (2 * bw) // 3, by0, bx0 + bw, by0 + 9], fill=(218, 28, 40))

        # Main label '488 EVO'
        lbl = "488 EVO"
        eb = draw.textbbox((0, 0), lbl, font=font_ep_big)
        lw, lh = eb[2] - eb[0], eb[3] - eb[1]
        draw.text(
            (cx_mid - lw * 0.5 - eb[0], oy + int(eh * 0.49) - lh * 0.5 - eb[1]),
            lbl,
            font=font_ep_big,
            fill=(248, 250, 252),
        )

        # Sub-caption 'CHALLENGE'
        sub = "CHALLENGE"
        sb = draw.textbbox((0, 0), sub, font=font_ep_sub)
        sw, sh = sb[2] - sb[0], sb[3] - sb[1]
        draw.text(
            (cx_mid - sw * 0.5 - sb[0], oy + int(eh * 0.76) - sh * 0.5 - sb[1]),
            sub,
            font=font_ep_sub,
            fill=(220, 34, 44),
        )

    return atlas


def make_ferrari_license_plate_texture() -> Image.Image:
    """Create a 512x512 plate texture matching 488 licenseplate UV0=[0.01..1.00, 0.486..0.729]."""
    W, H = 512, 512
    img = Image.new("RGB", (W, H), (14, 16, 22))
    draw = ImageDraw.Draw(img)

    # Active plate rect in UV space: v in [0.480, 0.735]
    x0, y0, x1, y1 = 4, int(H * 0.482), W - 4, int(H * 0.734)
    pw, ph = x1 - x0, y1 - y0

    # Deep satin-black plate backing + thin white border
    draw.rectangle([x0, y0, x1, y1], fill=(16, 18, 24))
    draw.rectangle([x0 + 3, y0 + 3, x1 - 3, y1 - 3], outline=(212, 218, 226), width=3)

    # Left Italian Tricolore vertical badge strip
    bar_w = int(pw * 0.13)
    stri_w = bar_w // 3
    draw.rectangle([x0 + 6, y0 + 6, x0 + 6 + stri_w, y1 - 6], fill=(0, 148, 70))
    draw.rectangle(
        [x0 + 6 + stri_w, y0 + 6, x0 + 6 + stri_w * 2, y1 - 6], fill=(246, 248, 250)
    )
    draw.rectangle(
        [x0 + 6 + stri_w * 2, y0 + 6, x0 + 6 + bar_w, y1 - 6], fill=(218, 28, 40)
    )

    # Crisp '488 EVO 28' registration text
    font_plate = load_font(int(ph * 0.52), italic=True)
    ptxt = "488 EVO 28"
    pb = draw.textbbox((0, 0), ptxt, font=font_plate)
    tx = x0 + bar_w + 14 + ((pw - bar_w - 20) - (pb[2] - pb[0])) * 0.5 - pb[0]
    ty = y0 + (ph - (pb[3] - pb[1])) * 0.47 - pb[1]
    draw.text((tx, ty), ptxt, font=font_plate, fill=(246, 248, 252))

    # Subtle Rosso Corsa bottom pin accent
    draw.rectangle([x0 + 6 + bar_w + 8, y1 - 11, x1 - 10, y1 - 7], fill=(218, 28, 40))
    return img


def make_number_28_texture(df_png: Path) -> Image.Image:
    """Create a dedicated texture for sculpted 3D '28' preserving its exact stroke vs counter-hole UV split.

    In A8's _df.png swatch [u=0.720..0.785, v=0.455..0.525]:
    - Dark pixels (top half, v < 0.483) map to the bold '28' digit strokes -> crisp Racing White
    - Brighter gray pixels (bottom half, v >= 0.483) map to the outer bevel & inner counter holes -> Carbon Black
    """
    src = Image.open(df_png).convert("RGB")
    arr = np.asarray(src, dtype=np.float32) / 255.0
    lum = arr.mean(axis=2)
    # Threshold cleanly separates dark stroke region (~0.04) from gray hole/outline region (~0.55)
    is_stroke = lum < 0.28
    out = np.empty_like(arr)
    out[is_stroke] = np.array([0.88, 0.90, 0.92], dtype=np.float32)  # Crisp Racing White (bloom-safe)
    out[~is_stroke] = np.array([0.06, 0.07, 0.09], dtype=np.float32)  # Deep Carbon Black holes/outline
    return Image.fromarray((out * 255.0).astype(np.uint8))


def _split_race_number_28_mask(
    v_a8: np.ndarray, uv0: np.ndarray, tris: np.ndarray
) -> np.ndarray:
    """Return boolean mask of triangles belonging strictly to the 4 sculpted 3D '28' numbers."""
    ctr = v_a8[tris].mean(axis=1)
    uc = uv0[tris].mean(axis=1)
    in_swatch = (
        (uc[:, 0] > 0.720)
        & (uc[:, 0] < 0.785)
        & (uc[:, 1] > 0.455)
        & (uc[:, 1] < 0.525)
    )
    door_l = (
        (ctr[:, 0] > 0.88)
        & (ctr[:, 1] > -0.90)
        & (ctr[:, 1] < -0.28)
        & (ctr[:, 2] > 0.36)
        & (ctr[:, 2] < 0.60)
    )
    door_r = (
        (ctr[:, 0] < -0.88)
        & (ctr[:, 1] > -0.90)
        & (ctr[:, 1] < -0.28)
        & (ctr[:, 2] > 0.36)
        & (ctr[:, 2] < 0.60)
    )
    roof = (
        (np.abs(ctr[:, 0]) < 0.30)
        & (ctr[:, 1] > -0.10)
        & (ctr[:, 1] < 0.14)
        & (ctr[:, 2] > 1.20)
    )
    nose = (
        (np.abs(ctr[:, 0]) < 0.13)
        & (ctr[:, 1] > -2.16)
        & (ctr[:, 1] < -2.04)
        & (ctr[:, 2] > 0.64)
        & (ctr[:, 2] < 0.72)
    )
    return in_swatch & (door_l | door_r | roof | nose)


def build_ferrari_488_glb(
    pig_path: Path,
    tex_dir: Path,
    out_glb: Path,
    preview_dir: Optional[Path] = None,
) -> dict:
    zstd_path, astcenc = a8._resolve_tool_paths(ROOT_DIR / "tools/a8")
    zstd = a8.Zstd06(zstd_path)

    print(f"Parsing {pig_path.name} with UV0 + UV1...")
    nodes, objects = amg.parse_pig_with_uv1(pig_path, zstd)
    tex_index = {p.name.lower(): p for p in tex_dir.iterdir() if p.is_file()}

    with tempfile.TemporaryDirectory(prefix="ferrari_488_") as tmp:
        work_dir = Path(tmp)

        def decode_tga(name: str) -> Path:
            src = tex_index[name.lower()]
            dst = work_dir / (src.stem + ".png")
            if not dst.exists():
                a8.decode_pvr_astc_to_png(src, dst, zstd, astcenc, srgb=True)
            return dst

        occ_png = decode_tga("car_Ferrari_488_Challenge_EVO_occ.tga")
        occ_mk_png = decode_tga("car_Ferrari_488_Challenge_EVO_occ_mk.tga")
        df_png = decode_tga("car_Ferrari_488_Challenge_EVO_df.tga")
        glow_png = decode_tga("car_Ferrari_488_Challenge_EVO_glows.tga")
        tyre_png = decode_tga("car_tyres_new_occ.tga")
        bottom_png = decode_tga("car_bottom_df.tga")
        src_carbon_png = decode_tga("car_tiled_carbon_02_al.tga")

        glow_alpha_png = work_dir / "f488_glow_alpha.png"
        a8.make_glow_alpha_png(glow_png, glow_alpha_png)

        # Ultra-fine dark 2x2 twill carbon texture
        carbon_img = amg.make_dark_carbon_texture(src_carbon_png)
        carbon_png = work_dir / "f488_carbon.png"
        carbon_img.save(carbon_png, optimize=True)

        # Branded Ferrari Challenge carbon rear wing atlas
        wing_img = make_ferrari_wing_livery_texture(carbon_img)
        wing_png = work_dir / "f488_wing.png"
        wing_img.save(wing_png, optimize=True)

        # Bespoke '488 EVO 28' Italian rear race license plate
        plate_img = make_ferrari_license_plate_texture()
        plate_png = work_dir / "f488_plate.png"
        plate_img.save(plate_png, optimize=True)

        # Dedicated two-tone texture for sculpted 3D '28' numbers (white strokes + carbon holes/outline)
        num_png = work_dir / "f488_num_28.png"
        make_number_28_texture(df_png).save(num_png, optimize=True)

        occ_raw = Image.open(occ_png).convert("RGB")
        occ_mk_raw = Image.open(occ_mk_png).convert("RGB")

        def collect_mesh(obj_name: str, mat_name: str):
            for obj in objects:
                if obj["name"] != obj_name:
                    continue
                lod0 = sorted(obj["lods"], key=lambda x: x[0])[0][1]
                wm = nodes[obj["node_id"]]["world"]
                rot = wm[:3, :3].astype(np.float32)
                trans = wm[:3, 3].astype(np.float32)
                for m in lod0:
                    if m["material"] == mat_name:
                        v_a8 = m["verts"] @ rot.T + trans
                        n_a8 = m["norms"] @ rot.T
                        nl = np.linalg.norm(n_a8, axis=1, keepdims=True)
                        n_a8 = np.where(nl > 1e-6, n_a8 / nl, np.array([0, 0, 1], np.float32))
                        return v_a8, n_a8, m["uv0"], m["indices"]
            raise RuntimeError(f"Missing {obj_name}/{mat_name}")

        # --- Bake 1: 2048x2048 3D-aligned Rosso Corsa Corse Clienti #28 body livery ---
        BODY_SZ = 2048
        occ_2k = np.asarray(occ_raw.resize((BODY_SZ, BODY_SZ), Image.LANCZOS), dtype=np.float32) / 255.0
        mk_2k = np.asarray(occ_mk_raw.resize((BODY_SZ, BODY_SZ), Image.LANCZOS), dtype=np.float32) / 255.0

        print("Baking 3D-aligned Ferrari 488 Challenge Evo livery (2048x2048)...")
        bv, bn, buv, bidx = collect_mesh("chassis", "carpaint")
        b_pos, b_nrm, b_mask = amg.rasterize_3d_to_uv(bv, bn, buv, bidx, BODY_SZ, BODY_SZ)
        body_rgb = synthesize_ferrari_body_paint(b_pos, b_nrm, occ_2k, mk_2k)
        body_rgb = amg.dilate_rgb(body_rgb, b_mask, iters=16)

        body_livery_png = work_dir / "f488_body_livery.png"
        Image.fromarray((np.clip(body_rgb, 0.0, 1.0) * 255.0).astype(np.uint8)).save(
            body_livery_png, optimize=True
        )

        # --- Bake 2: Crisp Bianco Avus & Grigio Scuro AO-shaded trim textures (512x512) ---
        TRIM_SZ = 512
        occ_512 = np.asarray(occ_raw.resize((TRIM_SZ, TRIM_SZ), Image.LANCZOS), dtype=np.float32) / 255.0
        white_rgb = synthesize_accent_paint(occ_512, COL_BIANCO, ao_floor=0.48)
        gray_rgb = synthesize_accent_paint(occ_512, COL_GRIGIO_SCURO, ao_floor=0.35)

        white_trim_png = work_dir / "f488_trim_white.png"
        gray_trim_png = work_dir / "f488_trim_gray.png"
        Image.fromarray((white_rgb * 255.0).astype(np.uint8)).save(white_trim_png, optimize=True)
        Image.fromarray((gray_rgb * 255.0).astype(np.uint8)).save(gray_trim_png, optimize=True)

        if preview_dir is not None:
            preview_dir.mkdir(parents=True, exist_ok=True)
            for p in (body_livery_png, wing_png, plate_png, carbon_png, white_trim_png, gray_trim_png):
                Image.open(p).save(preview_dir / p.name)

        # --- Assemble GLB parts (transforming to showcase coords + wing & '28' splits) ---
        prepared_parts: List[dict] = []
        for obj in objects:
            name = obj["name"]
            if name in a8.SKIP_NODE_NAMES:
                continue
            lods = sorted(obj["lods"], key=lambda x: x[0])
            if not lods:
                continue
            _lod_num, meshes = lods[0]
            wm = nodes[obj["node_id"]]["world"]
            rot = wm[:3, :3].astype(np.float32)
            trans = wm[:3, 3].astype(np.float32)

            for mi, m in enumerate(meshes):
                v_a8 = m["verts"] @ rot.T + trans
                n_a8 = m["norms"] @ rot.T if m["norms"] is not None else None
                idx = m["indices"]

                # Drop floating headlight flare quads sticking far ahead of bumper (Y ~ -4.02)
                if name == "lights_position_front_and_back":
                    before = len(idx) // 3
                    idx = a8.filter_light_flares(v_a8, idx, max_front_y=-2.45)
                    if len(idx) == 0:
                        continue
                    after = len(idx) // 3
                    if after != before:
                        print(f"  filtered {before - after} light-flare tris from {name}")

                mat_key = m["material"]
                uv0 = m["uv0"].copy() if m["uv0"] is not None else None
                uv1 = m["uv1"].copy() if m["uv1"] is not None else None

                # Map raw A8 material names to our upgraded PBR materials
                if mat_key == "carbon_fiber":
                    mat_key = "tiled_carbon"
                elif mat_key == "carpaint_white":
                    # Avoid high-metallic clamp in CarPaintEnhancer so Bianco Avus stays luminous white!
                    mat_key = "livery_white"

                # Special split 1: Surgically split sculpted 3D '28' race numbers from chassis/details
                if name == "chassis" and mat_key == "details" and uv0 is not None:
                    tris = idx.reshape(-1, 3)
                    num_mask = _split_race_number_28_mask(v_a8, uv0, tris)
                    if np.any(num_mask):
                        print(f"  split {int(num_mask.sum())} sculpted '28' number tris from chassis/details")
                        for sub_name, sub_mat, sub_tris in (
                            (f"{name}_details_{mi}", "details", tris[~num_mask]),
                            (f"{name}_livery_number_{mi}", "livery_number", tris[num_mask]),
                        ):
                            if len(sub_tris) == 0:
                                continue
                            vc, nc, u0c, u1c, ic = amg.compact_mesh_uv1(
                                v_a8, n_a8, uv0, uv1, sub_tris.reshape(-1)
                            )
                            vg = vc @ a8.A8_TO_SHOWCASE_MAT.T
                            ng = nc @ a8.A8_TO_SHOWCASE_MAT.T if nc is not None else None
                            if ng is not None:
                                nl = np.linalg.norm(ng, axis=1, keepdims=True)
                                ng = np.where(nl > 1e-6, ng / nl, np.array([0, 1, 0], np.float32))
                            prepared_parts.append(
                                {
                                    "name": sub_name,
                                    "material": sub_mat,
                                    "verts": vg,
                                    "norms": ng,
                                    "uv0": u0c,
                                    "uv1": u1c,
                                    "indices": ic,
                                }
                            )
                        continue

                # Special split 2: Split huge GT rear wing top blade & outer endplates on detach_trunk_75
                if name == "detach_trunk_75" and mat_key == "tiled_carbon" and n_a8 is not None:
                    tris = idx.reshape(-1, 3)
                    ctr = v_a8[tris].mean(axis=1)
                    tnrm = n_a8[tris].mean(axis=1)
                    upper_top = (
                        (ctr[:, 2] > 1.20)
                        & (tnrm[:, 2] > 0.50)
                        & (np.abs(ctr[:, 0]) < 1.00)
                    )
                    endplate_l = (ctr[:, 0] > 0.98) & (tnrm[:, 0] > 0.50)
                    endplate_r = (ctr[:, 0] < -0.98) & (tnrm[:, 0] < -0.50)
                    special_mask = upper_top | endplate_l | endplate_r
                    regular_tris = tris[~special_mask]

                    if len(regular_tris) > 0:
                        vr, nr, u0r, u1r, ir = amg.compact_mesh_uv1(
                            v_a8, n_a8, uv0, uv1, regular_tris.reshape(-1)
                        )
                        vg = vr @ a8.A8_TO_SHOWCASE_MAT.T
                        ng = nr @ a8.A8_TO_SHOWCASE_MAT.T
                        nl = np.linalg.norm(ng, axis=1, keepdims=True)
                        ng = np.where(nl > 1e-6, ng / nl, np.array([0, 1, 0], np.float32))
                        prepared_parts.append(
                            {
                                "name": f"{name}_tiled_carbon_{mi}",
                                "material": "tiled_carbon",
                                "verts": vg,
                                "norms": ng,
                                "uv0": u0r,
                                "uv1": u1r,
                                "indices": ir,
                            }
                        )

                    wing_v_list, wing_n_list, wing_uv_list, wing_i_list = [], [], [], []
                    v_cursor = 0

                    def add_wing_group(sub_tris: np.ndarray, uv_fn):
                        nonlocal v_cursor
                        if len(sub_tris) == 0:
                            return
                        vs, ns, _, _, isub = amg.compact_mesh_uv1(
                            v_a8, n_a8, None, None, sub_tris.reshape(-1)
                        )
                        wing_v_list.append(vs)
                        wing_n_list.append(ns)
                        wing_uv_list.append(uv_fn(vs))
                        wing_i_list.append(isub + v_cursor)
                        v_cursor += len(vs)

                    # Top blade: X=[-1.025..+1.025] -> u=[0.97..0.03] (+X left appears left from rear!)
                    # Y=[1.987..2.250] -> v=[0.04..0.51] (leading edge top -> trailing edge bottom)
                    add_wing_group(
                        tris[upper_top],
                        lambda pts: np.column_stack(
                            [
                                np.clip(0.5 - (pts[:, 0] / 1.03) * 0.47, 0.02, 0.98),
                                np.clip(0.04 + ((pts[:, 1] - 1.985) / 0.270) * 0.47, 0.02, 0.53),
                            ]
                        ).astype(np.float32),
                    )
                    # Left outer endplate (+X, looking from +X: front -Y is left, rear +Y is right)
                    add_wing_group(
                        tris[endplate_l],
                        lambda pts: np.column_stack(
                            [
                                np.clip(0.03 + ((pts[:, 1] - 1.90) / 0.36) * 0.44, 0.02, 0.48),
                                np.clip(0.59 + ((1.29 - pts[:, 2]) / 0.35) * 0.36, 0.58, 0.96),
                            ]
                        ).astype(np.float32),
                    )
                    # Right outer endplate (-X, looking from -X: rear +Y is left, front -Y is right)
                    add_wing_group(
                        tris[endplate_r],
                        lambda pts: np.column_stack(
                            [
                                np.clip(0.53 + ((2.26 - pts[:, 1]) / 0.36) * 0.44, 0.52, 0.98),
                                np.clip(0.59 + ((1.29 - pts[:, 2]) / 0.35) * 0.36, 0.58, 0.96),
                            ]
                        ).astype(np.float32),
                    )

                    if wing_v_list:
                        wv = np.vstack(wing_v_list)
                        wn = np.vstack(wing_n_list)
                        wuv = np.vstack(wing_uv_list)
                        wi = np.concatenate(wing_i_list).astype(np.uint32)
                        vg = wv @ a8.A8_TO_SHOWCASE_MAT.T
                        ng = wn @ a8.A8_TO_SHOWCASE_MAT.T
                        nl = np.linalg.norm(ng, axis=1, keepdims=True)
                        ng = np.where(nl > 1e-6, ng / nl, np.array([0, 1, 0], np.float32))
                        prepared_parts.append(
                            {
                                "name": f"{name}_wing_carbon_livery_{mi}",
                                "material": "wing_carbon_livery",
                                "verts": vg,
                                "norms": ng,
                                "uv0": wuv,
                                "uv1": None,
                                "indices": wi,
                            }
                        )
                    continue

                vc, nc, u0c, u1c, ic = amg.compact_mesh_uv1(v_a8, n_a8, uv0, uv1, idx)
                if len(ic) == 0:
                    continue
                vg = vc @ a8.A8_TO_SHOWCASE_MAT.T
                ng = nc @ a8.A8_TO_SHOWCASE_MAT.T if nc is not None else None
                if ng is not None:
                    nl = np.linalg.norm(ng, axis=1, keepdims=True)
                    ng = np.where(nl > 1e-6, ng / nl, np.array([0, 1, 0], np.float32))
                prepared_parts.append(
                    {
                        "name": f"{name}_{mat_key}_{mi}",
                        "material": mat_key,
                        "verts": vg,
                        "norms": ng,
                        "uv0": u0c,
                        "uv1": u1c,
                        "indices": ic,
                    }
                )

        # Ground & center identically to convert_a8_car.py / apply_amg_p_one_livery.py
        all_v = np.vstack([p["verts"] for p in prepared_parts])
        min_y = float(all_v[:, 1].min())
        center_x = 0.5 * (float(all_v[:, 0].min()) + float(all_v[:, 0].max()))
        center_z = 0.5 * (float(all_v[:, 2].min()) + float(all_v[:, 2].max()))
        offset = np.array([center_x, min_y, center_z], dtype=np.float32)
        for p in prepared_parts:
            p["verts"] = p["verts"] - offset

        # Build GLB binary
        blob = bytearray()
        buffer_views: List[dict] = []
        accessors: List[dict] = []
        images: List[dict] = []
        textures: List[dict] = []
        samplers: List[dict] = [
            {"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497},  # repeat
            {"magFilter": 9729, "minFilter": 9987, "wrapS": 33071, "wrapT": 33071},  # clamp
        ]

        def pad4() -> None:
            r = len(blob) % 4
            if r:
                blob.extend(b"\x00" * (4 - r))

        def add_bv(data: bytes, target: Optional[int] = None) -> int:
            pad4()
            off = len(blob)
            blob.extend(data)
            bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
            if target is not None:
                bv["target"] = target
            idx = len(buffer_views)
            buffer_views.append(bv)
            return idx

        def add_acc(bv: int, ctype: int, count: int, atype: str, amin=None, amax=None) -> int:
            acc = {"bufferView": bv, "componentType": ctype, "count": count, "type": atype}
            if amin is not None:
                acc["min"] = amin
            if amax is not None:
                acc["max"] = amax
            idx = len(accessors)
            accessors.append(acc)
            return idx

        tex_cache: Dict[str, int] = {}

        def add_png_texture(img_path: Path, name: str, repeat: bool = False) -> int:
            key = f"{name}:{repeat}"
            if key in tex_cache:
                return tex_cache[key]
            bv = add_bv(img_path.read_bytes())
            img_idx = len(images)
            images.append({"bufferView": bv, "mimeType": "image/png", "name": name})
            tex_idx = len(textures)
            textures.append({"source": img_idx, "sampler": 0 if repeat else 1})
            tex_cache[key] = tex_idx
            return tex_idx

        t_body = add_png_texture(body_livery_png, "f488_body_livery", repeat=False)
        t_white = add_png_texture(white_trim_png, "f488_trim_white", repeat=False)
        t_gray = add_png_texture(gray_trim_png, "f488_trim_gray", repeat=False)
        t_carbon = add_png_texture(carbon_png, "f488_carbon", repeat=True)
        t_wing = add_png_texture(wing_png, "f488_wing", repeat=False)
        t_plate = add_png_texture(plate_png, "f488_plate", repeat=False)
        t_df = add_png_texture(df_png, "f488_df", repeat=False)
        t_glow = add_png_texture(glow_alpha_png, "f488_glows", repeat=False)
        t_tyre = add_png_texture(tyre_png, "f488_tyres", repeat=False)
        t_bottom = add_png_texture(bottom_png, "f488_bottom", repeat=False)
        t_num = add_png_texture(num_png, "f488_num_white", repeat=False)

        materials: List[dict] = []
        mat_idx_map: Dict[str, int] = {}

        def reg_mat(key: str, mdict: dict) -> int:
            idx = len(materials)
            materials.append(mdict)
            mat_idx_map[key] = idx
            return idx

        reg_mat(
            "carpaint",
            {
                "name": "carpaint",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_body},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.62,
                    "roughnessFactor": 0.20,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 1.0,
                        "clearcoatRoughnessFactor": 0.05,
                    }
                },
            },
        )
        reg_mat(
            "livery_white",
            {
                "name": "livery_white",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_white},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.10,
                    "roughnessFactor": 0.24,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 0.95,
                        "clearcoatRoughnessFactor": 0.07,
                    }
                },
            },
        )
        reg_mat(
            "carpaint_gray",
            {
                "name": "carpaint_gray",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_gray},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.68,
                    "roughnessFactor": 0.24,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 0.95,
                        "clearcoatRoughnessFactor": 0.07,
                    }
                },
            },
        )
        reg_mat(
            "livery_number",
            {
                "name": "livery_number",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_num},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.08,
                    "roughnessFactor": 0.18,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 0.95,
                        "clearcoatRoughnessFactor": 0.06,
                    }
                },
            },
        )
        reg_mat(
            "tiled_carbon",
            {
                "name": "tiled_carbon",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_carbon},
                    "baseColorFactor": [0.95, 0.96, 1.0, 1.0],
                    "metallicFactor": 0.34,
                    "roughnessFactor": 0.26,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 0.85,
                        "clearcoatRoughnessFactor": 0.09,
                    }
                },
            },
        )
        reg_mat(
            "wing_carbon_livery",
            {
                "name": "wing_carbon_livery",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_wing},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.28,
                    "roughnessFactor": 0.24,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 0.92,
                        "clearcoatRoughnessFactor": 0.07,
                    }
                },
            },
        )
        reg_mat(
            "licenseplate",
            {
                "name": "licenseplate",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_plate},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.22,
                    "roughnessFactor": 0.28,
                },
            },
        )
        reg_mat(
            "rims",
            {
                "name": "rims",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_df},
                    "baseColorFactor": [0.96, 0.96, 0.98, 1.0],
                    "metallicFactor": 0.48,
                    "roughnessFactor": 0.30,
                },
            },
        )
        reg_mat(
            "tyres",
            {
                "name": "tyres",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_tyre},
                    "baseColorFactor": [0.34, 0.35, 0.38, 1.0],
                    "metallicFactor": 0.0,
                    "roughnessFactor": 0.86,
                },
            },
        )
        reg_mat(
            "bottom",
            {
                "name": "bottom",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_bottom},
                    "baseColorFactor": [0.75, 0.75, 0.78, 1.0],
                    "metallicFactor": 0.15,
                    "roughnessFactor": 0.75,
                },
            },
        )
        reg_mat(
            "glass_windows",
            {
                "name": "glass_windows",
                "pbrMetallicRoughness": {
                    "baseColorFactor": [0.022, 0.032, 0.048, 0.82],
                    "metallicFactor": 0.22,
                    "roughnessFactor": 0.04,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 1.0,
                        "clearcoatRoughnessFactor": 0.03,
                    }
                },
                "alphaMode": "BLEND",
                "doubleSided": True,
            },
        )
        reg_mat(
            "glass_light",
            {
                "name": "glass_light",
                "pbrMetallicRoughness": {
                    "baseColorFactor": [0.10, 0.12, 0.16, 0.16],
                    "metallicFactor": 0.08,
                    "roughnessFactor": 0.02,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 1.0,
                        "clearcoatRoughnessFactor": 0.02,
                    }
                },
                "alphaMode": "BLEND",
                "doubleSided": True,
            },
        )
        reg_mat(
            "glows",
            {
                "name": "glows",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_glow},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.0,
                    "roughnessFactor": 0.2,
                },
                "emissiveTexture": {"index": t_glow},
                "emissiveFactor": [1.0, 1.0, 1.0],
                "alphaMode": "BLEND",
                "doubleSided": True,
            },
        )
        reg_mat(
            "details",
            {
                "name": "details",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_df},
                    "baseColorFactor": [0.95, 0.95, 0.97, 1.0],
                    "metallicFactor": 0.34,
                    "roughnessFactor": 0.38,
                },
            },
        )

        gltf_meshes: List[dict] = []
        gltf_nodes: List[dict] = []
        total_verts = 0
        total_tris = 0

        for p in prepared_parts:
            v = p["verts"].astype(np.float32)
            bv_v = add_bv(v.tobytes(), target=34962)
            acc_v = add_acc(
                bv_v,
                5126,
                len(v),
                "VEC3",
                amin=[float(x) for x in v.min(axis=0)],
                amax=[float(x) for x in v.max(axis=0)],
            )
            attrs = {"POSITION": acc_v}
            if p["norms"] is not None:
                n = p["norms"].astype(np.float32)
                bv_n = add_bv(n.tobytes(), target=34962)
                attrs["NORMAL"] = add_acc(bv_n, 5126, len(n), "VEC3")
            if p["uv0"] is not None:
                u0 = p["uv0"].astype(np.float32)
                bv_u0 = add_bv(u0.tobytes(), target=34962)
                attrs["TEXCOORD_0"] = add_acc(bv_u0, 5126, len(u0), "VEC2")
            if p["uv1"] is not None:
                u1 = p["uv1"].astype(np.float32)
                bv_u1 = add_bv(u1.tobytes(), target=34962)
                attrs["TEXCOORD_1"] = add_acc(bv_u1, 5126, len(u1), "VEC2")

            ind = p["indices"].astype(np.uint32)
            bv_i = add_bv(ind.tobytes(), target=34963)
            acc_i = add_acc(bv_i, 5125, len(ind), "SCALAR")

            m_idx = mat_idx_map.get(p["material"], mat_idx_map["details"])
            mesh_idx = len(gltf_meshes)
            gltf_meshes.append(
                {
                    "name": p["name"],
                    "primitives": [{"attributes": attrs, "indices": acc_i, "material": m_idx}],
                }
            )
            gltf_nodes.append({"name": p["name"], "mesh": mesh_idx})
            total_verts += len(v)
            total_tris += len(ind) // 3

        gltf = {
            "asset": {"version": "2.0", "generator": "apply_ferrari_488_livery.py"},
            "scene": 0,
            "scenes": [{"nodes": list(range(len(gltf_nodes)))}],
            "nodes": gltf_nodes,
            "meshes": gltf_meshes,
            "materials": materials,
            "samplers": samplers,
            "textures": textures,
            "images": images,
            "accessors": accessors,
            "bufferViews": buffer_views,
            "buffers": [{"byteLength": len(blob)}],
            "extensionsUsed": ["KHR_materials_clearcoat"],
        }

        json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
        while len(json_bytes) % 4:
            json_bytes += b" "
        pad4()
        bin_bytes = bytes(blob)
        total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_bytes)

        out_glb.parent.mkdir(parents=True, exist_ok=True)
        with open(out_glb, "wb") as f:
            f.write(struct.pack("<III", 0x46546C67, 2, total_len))
            f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
            f.write(json_bytes)
            f.write(struct.pack("<II", len(bin_bytes), 0x004E4942))
            f.write(bin_bytes)

        final_v = all_v - offset
        dims = final_v.max(axis=0) - final_v.min(axis=0)
        return {
            "out": str(out_glb),
            "bytes": total_len,
            "mb": round(total_len / (1024 * 1024), 2),
            "parts": len(prepared_parts),
            "verts": total_verts,
            "tris": total_tris,
            "images": len(images),
            "materials": len(materials),
            "dims_m": [round(float(x), 3) for x in dims],
            "y_range": [round(float(final_v[:, 1].min()), 4), round(float(final_v[:, 1].max()), 4)],
        }


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--pig", type=Path, default=DEFAULT_PIG)
    ap.add_argument("--tex-dir", type=Path, default=DEFAULT_TEX_DIR)
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT_GLB)
    ap.add_argument("--preview-dir", type=Path, default=None)
    args = ap.parse_args()

    stats = build_ferrari_488_glb(args.pig, args.tex_dir, args.out, args.preview_dir)
    print("Exported:", json.dumps(stats, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
