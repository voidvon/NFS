#!/usr/bin/env python3
"""Generate Mercedes-AMG GT Black Series 'P One Edition' (Scheme A) livery & upgraded GLB.

Features:
- 3D-space baked Liquid Silver -> Obsidian Black diagonal gradient (zero UV seams)
- Authentic staggered Mercedes 3-pointed star pattern across the dark rear half
- Razor-sharp Petronas Teal (#00D8C4) racing pinstripes (side skirt crease, hood vents,
  roofline custom trim, rear wing endplate border, wheel outer lip, brake calipers)
- Separate left & right door high-res livery textures (non-mirrored '63' race plate +
  crisp monochrome sponsor badges so both sides read forward cleanly)
- Dedicated rear wing carbon sub-mesh with non-mirrored '///AMG' top wing graphic and
  Petronas Teal framed endplates
- Rich dark 2x2 twill carbon fiber, deep tinted glass, dark sport rubber tires, and
  exported TEXCOORD_1 (A8 side-projection decal UV) for future runtime decals.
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
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT_DIR))
import convert_a8_car as a8  # noqa: E402

DEFAULT_PIG = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/models/"
    "car_mercedes_benz_amg_gt_black_series.pig"
)
DEFAULT_TEX_DIR = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures"
)
DEFAULT_OUT_GLB = ROOT_DIR / "assets/models/AMG_GT_BLACK_SERIES.glb"
FONT_DIR_NFS17 = Path(
    "/Users/voidvon/Downloads/games/极品飞车17/extracted/apk_assets/published/fonts"
)

# Signature P One Edition palette (sRGB 0..1)
COL_SILVER = np.array([0.74, 0.78, 0.83], dtype=np.float32)  # High-Tech Liquid Silver
COL_DARK_SILVER = np.array([0.46, 0.50, 0.56], dtype=np.float32)
COL_OBSIDIAN = np.array([0.075, 0.088, 0.112], dtype=np.float32)  # Deep Obsidian Black
COL_TEAL = np.array([0.0, 0.85, 0.77], dtype=np.float32)  # Petronas Teal #00D9C4
COL_TEAL_BRIGHT = np.array([0.12, 0.96, 0.88], dtype=np.float32)
COL_STAR_SILVER = np.array([0.74, 0.79, 0.86], dtype=np.float32)
COL_BLACK_EDGE = np.array([0.03, 0.035, 0.045], dtype=np.float32)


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


def parse_pig_with_uv1(pig_path: Path, zstd: a8.Zstd06) -> Tuple[List[dict], List[dict]]:
    """Parse A8 .pig keeping both uv0 and uv1 (side decal projection UV)."""
    pd = pig_path.read_bytes()

    def u16(o: int) -> int:
        return struct.unpack_from("<H", pd, o)[0]

    def i16(o: int) -> int:
        return struct.unpack_from("<h", pd, o)[0]

    def u32(o: int) -> int:
        return struct.unpack_from("<I", pd, o)[0]

    def i32(o: int) -> int:
        return struct.unpack_from("<i", pd, o)[0]

    def rstr(o: int) -> Tuple[int, str]:
        n = u16(o)
        return o + 2 + n, pd[o + 2 : o + 2 + n].decode("utf-8", "replace")

    pos = 0
    if u32(pos) != 0x64:
        raise RuntimeError(f"Bad PIG marker in {pig_path}: {u32(pos):#x}")
    pos += 4
    node_count = u16(pos)
    pos += 2
    nodes: List[dict] = []
    for _ in range(node_count):
        pos += 4
        pos, name = rstr(pos)
        pos += 1
        parent = i16(pos)
        pos += 2
        t = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float64)
        pos += 12
        q = np.array(struct.unpack_from("<4f", pd, pos), dtype=np.float64)
        pos += 16
        s = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float64)
        pos += 12
        pos += 6
        nodes.append({"name": name, "parent": parent, "t": t, "q": q, "s": s})

    def world_mat(nid: int) -> np.ndarray:
        m = np.eye(4, dtype=np.float64)
        cur = nid
        while cur >= 0:
            nd = nodes[cur]
            lm = np.eye(4, dtype=np.float64)
            lm[:3, :3] = a8._quat_to_mat(nd["q"]) @ np.diag(nd["s"])
            lm[:3, 3] = nd["t"]
            m = lm @ m
            cur = nd["parent"]
        return m

    for i, nd in enumerate(nodes):
        nd["world"] = world_mat(i)

    pos += 1
    obj_count = u16(pos)
    pos += 2
    objects: List[dict] = []

    for _ in range(obj_count):
        pos += 4
        nid = i32(pos)
        pos += 4
        lod_count = u16(pos)
        pos += 2
        lods: List[Tuple[int, List[dict]]] = []
        for _ in range(lod_count):
            lod_num = pd[pos]
            pos += 1 + 4
            edata = i16(pos)
            pos += 2
            bbox = struct.unpack_from("<6f", pd, pos)
            pos += 24
            mesh_count = u16(pos)
            pos += 2
            meshes: List[dict] = []
            for _ in range(mesh_count):
                pos += 4
                bf = u32(pos)
                pos += 4
                fvf = u32(pos)
                pos += 4 + 12
                if bf & 1:
                    mp = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float32)
                    pos += 12
                    ms = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float32)
                    pos += 12
                else:
                    mp = np.zeros(3, dtype=np.float32)
                    ms = np.ones(3, dtype=np.float32)
                vc = u16(pos)
                pos += 2
                ic = i32(pos)
                pos += 4
                pos, mat_name = rstr(pos)
                tc = i16(pos)
                pos += 2
                texs: List[str] = []
                for _ in range(tc):
                    pos, tn = rstr(pos)
                    texs.append(tn)

                found = pd.find(b"\x26\xb5\x2f\xfd", pos, pos + 40)
                if found == -1:
                    raise RuntimeError(f"Expected zstd v0.6 stream near {pos:#x}")
                pos = found - 8
                csz, usz = struct.unpack_from("<ii", pd, pos)
                pos += 8
                gb = zstd.decompress(pd[pos : pos + csz], usz)
                pos += csz

                for _ in range(edata):
                    _s1, _s2, esz = struct.unpack_from("<hhi", pd, pos)
                    pos += 8
                    if esz == 0:
                        pos += 1
                        ecsz, _eusz = struct.unpack_from("<ii", pd, pos)
                        pos += 8 + ecsz
                    else:
                        pos += esz

                specs = a8._stream_spec(fvf, bf)
                off = 0
                verts = norms = uv0 = uv1 = None
                for snm, st, packed in specs:
                    if snm == "pos":
                        if packed:
                            pr = (
                                np.frombuffer(gb, "<i2", vc * 4, off)
                                .reshape(vc, 4)[:, :3]
                                .astype(np.float32)
                            )
                            verts = mp + (pr / 32767.0) * ms
                        else:
                            verts = (
                                np.frombuffer(gb, "<f4", vc * 3, off).reshape(vc, 3).copy()
                            )
                    elif snm == "nrm":
                        nr = (
                            np.frombuffer(gb, np.int8, vc * 4, off)
                            .reshape(vc, 4)[:, :3]
                            .astype(np.float32)
                        )
                        norms = nr / 127.0
                        lens = np.linalg.norm(norms, axis=1, keepdims=True)
                        norms = np.where(
                            lens > 1e-6, norms / lens, np.array([0, 0, 1], np.float32)
                        )
                    elif snm in ("uv0", "uv1"):
                        if packed:
                            arr = (
                                np.frombuffer(gb, "<i2", vc * 2, off)
                                .reshape(vc, 2)
                                .astype(np.float32)
                                / 32767.0
                            )
                        else:
                            arr = np.frombuffer(gb, "<f4", vc * 2, off).reshape(vc, 2).copy()
                        if snm == "uv0":
                            uv0 = arr
                        else:
                            uv1 = arr
                    off += st * vc

                ib_delta = np.frombuffer(gb, "<i2", ic, len(gb) - ic * 2)
                indices = (np.cumsum(ib_delta, dtype=np.int64) & 0xFFFF).astype(np.uint32)
                meshes.append(
                    {
                        "material": mat_name,
                        "textures": texs,
                        "verts": verts,
                        "norms": norms,
                        "uv0": uv0,
                        "uv1": uv1,
                        "indices": indices,
                        "bbox": bbox,
                    }
                )
            lods.append((lod_num, meshes))
        objects.append({"node_id": nid, "name": nodes[nid]["name"], "lods": lods})

    return nodes, objects


def rasterize_3d_to_uv(
    verts_a8: np.ndarray,
    norms_a8: np.ndarray,
    uv: np.ndarray,
    indices: np.ndarray,
    width: int,
    height: int,
) -> Tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Rasterize 3D A8 positions & normals into UV texture space via barycentric interpolation."""
    pos_map = np.zeros((height, width, 3), dtype=np.float32)
    nrm_map = np.zeros((height, width, 3), dtype=np.float32)
    mask = np.zeros((height, width), dtype=bool)

    tris = indices.reshape(-1, 3)
    px = uv[:, 0] * (width - 1)
    py = uv[:, 1] * (height - 1)

    for i0, i1, i2 in tris:
        x0, y0 = float(px[i0]), float(py[i0])
        x1, y1 = float(px[i1]), float(py[i1])
        x2, y2 = float(px[i2]), float(py[i2])

        area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
        if abs(area) < 1e-6:
            continue

        min_x = max(0, int(math.floor(min(x0, x1, x2))))
        max_x = min(width - 1, int(math.ceil(max(x0, x1, x2))))
        min_y = max(0, int(math.floor(min(y0, y1, y2))))
        max_y = min(height - 1, int(math.ceil(max(y0, y1, y2))))
        if max_x < min_x or max_y < min_y:
            continue

        xs = np.arange(min_x, max_x + 1, dtype=np.float32) + 0.5
        ys = np.arange(min_y, max_y + 1, dtype=np.float32) + 0.5
        gx, gy = np.meshgrid(xs, ys)

        inv_area = 1.0 / area
        w0 = ((x1 - gx) * (y2 - gy) - (x2 - gx) * (y1 - gy)) * inv_area
        w1 = ((x2 - gx) * (y0 - gy) - (x0 - gx) * (y2 - gy)) * inv_area
        w2 = 1.0 - w0 - w1

        inside = (w0 >= -0.02) & (w1 >= -0.02) & (w2 >= -0.02)
        if not np.any(inside):
            continue

        sub_pos = (
            w0[inside, None] * verts_a8[i0]
            + w1[inside, None] * verts_a8[i1]
            + w2[inside, None] * verts_a8[i2]
        )
        sub_nrm = (
            w0[inside, None] * norms_a8[i0]
            + w1[inside, None] * norms_a8[i1]
            + w2[inside, None] * norms_a8[i2]
        )
        ys_idx, xs_idx = np.nonzero(inside)
        pos_map[min_y + ys_idx, min_x + xs_idx] = sub_pos
        nrm_map[min_y + ys_idx, min_x + xs_idx] = sub_nrm
        mask[min_y + ys_idx, min_x + xs_idx] = True

    # Normalize normals
    nl = np.linalg.norm(nrm_map, axis=2, keepdims=True)
    nrm_map = np.where(nl > 1e-6, nrm_map / np.maximum(nl, 1e-6), nrm_map)
    return pos_map, nrm_map, mask


def dilate_rgb(rgb: np.ndarray, mask: np.ndarray, iters: int = 12) -> np.ndarray:
    """Pad UV islands outward so mipmaps never bleed black seams."""
    out = rgb.copy()
    cur = mask.copy()
    for _ in range(iters):
        if np.all(cur):
            break
        # 4-neighbor average into unfilled pixels
        acc = np.zeros_like(out)
        cnt = np.zeros(cur.shape, dtype=np.float32)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            shifted_m = np.roll(cur, (dy, dx), axis=(0, 1))
            shifted_c = np.roll(out, (dy, dx), axis=(0, 1))
            if dy == 1:
                shifted_m[0, :] = False
            elif dy == -1:
                shifted_m[-1, :] = False
            if dx == 1:
                shifted_m[:, 0] = False
            elif dx == -1:
                shifted_m[:, -1] = False
            acc += np.where(shifted_m[..., None], shifted_c, 0.0)
            cnt += shifted_m.astype(np.float32)
        fill = (~cur) & (cnt > 0)
        if not np.any(fill):
            break
        out[fill] = acc[fill] / cnt[fill, None]
        cur[fill] = True
    return out


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / (edge1 - edge0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def evaluate_three_pointed_star_sdf(
    u: np.ndarray, v: np.ndarray, radius: float = 0.34, thinness: float = 0.165
) -> np.ndarray:
    """Vectorized crisp Mercedes 3-pointed star coverage in local cell coords [-0.5, 0.5]."""
    # 3 arms at angles 90 deg (top), 210 deg (bottom-left), 330 deg (bottom-right)
    # Using triangular blade SDF per arm: tapered from hub (r=0, width=thinness*radius) to tip (r=radius, width=0).
    cov = np.zeros_like(u, dtype=np.float32)
    angles = (math.pi * 0.5, math.pi * 0.5 + 2.0 * math.pi / 3.0, math.pi * 0.5 + 4.0 * math.pi / 3.0)
    for ang in angles:
        ca, sa = math.cos(ang), math.sin(ang)
        along = u * ca + v * sa  # 0 at hub -> radius at tip
        perp = np.abs(-u * sa + v * ca)
        t = np.clip(along / radius, 0.0, 1.0)
        # Sharp tapered diamond/needle blade width
        half_w = radius * thinness * (1.0 - t) ** 1.15
        # Soft anti-aliased edge
        edge = 0.014
        in_len = smoothstep(-0.025 * radius, 0.015 * radius, along) * (
            1.0 - smoothstep(radius - edge, radius + edge, along)
        )
        in_w = 1.0 - smoothstep(half_w - edge, half_w + edge, perp)
        cov = np.maximum(cov, in_len * in_w)
    return cov


def compute_p_one_star_field(
    x: np.ndarray, y: np.ndarray, z: np.ndarray, nx: np.ndarray, ny: np.ndarray, nz: np.ndarray
) -> Tuple[np.ndarray, np.ndarray]:
    """Compute staggered Mercedes-AMG F1 star pattern intensity & teal-accent star mask."""
    # Cylindrical unwrap around the car body spine (y along length, theta around hull)
    # This wraps cleanly from lower side -> rear haunch -> rear quarter -> trunk edge with minimal stretch!
    ax = np.abs(x)
    theta = np.arctan2(z - 0.38, np.maximum(ax, 0.05))  # radians, ~[-0.2, 1.57]
    # Arc length approx: radius ~ 0.85 m so arc_s = theta * 0.88
    p_u = y  # meters front->rear
    p_v = theta * 0.86  # meters bottom->top around flank

    # Two staggered layers of 3-pointed stars (primary medium stars + interstitial micro stars)
    # Tilt grid slightly by -10 deg for aerodynamic forward momentum
    ang = math.radians(-8.0)
    ca, sa = math.cos(ang), math.sin(ang)
    ru = p_u * ca - p_v * sa
    rv = p_u * sa + p_v * ca

    def hex_star_layer(
        gu: np.ndarray, gv: np.ndarray, spacing: float, rad: float, thin: float, seed_off: float
    ) -> Tuple[np.ndarray, np.ndarray]:
        su = gu / spacing
        sv = gv / (spacing * 0.866)
        row = np.floor(sv)
        su_shift = su - 0.5 * (np.mod(row, 2.0))
        col = np.floor(su_shift)
        # Local cell coordinates in [-0.5, 0.5]
        lu = (su_shift - col) - 0.5
        lv = (sv - row) - 0.5
        # Deterministic cell hash for slight size variation & rare teal accent stars
        h = np.sin(col * 127.1 + row * 311.7 + seed_off) * 43758.5453
        h = h - np.floor(h)
        h2 = np.sin(col * 269.5 + row * 183.3 + seed_off) * 19583.21
        h2 = h2 - np.floor(h2)
        # Keep stars nicely proportioned (slight organic size modulation 0.82..1.12)
        local_rad = rad * (0.84 + 0.28 * h)
        # Slight vertical stretch compensation because sv used 0.866
        cov = evaluate_three_pointed_star_sdf(lu, lv * 0.866, radius=local_rad, thinness=thin)
        # Brightness variation per star (0.65..1.0) so field shimmers organically
        bright = 0.62 + 0.38 * h2
        # ~7% of stars get a subtle Petronas Teal tint
        is_teal = (h > 0.925).astype(np.float32) * cov
        return cov * bright, is_teal

    # Primary stars (spacing ~ 15.5 cm)
    s1, t1 = hex_star_layer(ru, rv, spacing=0.155, rad=0.31, thin=0.155, seed_off=1.3)
    # Offset micro-stars nested between primary stars (spacing ~ 15.5 cm, shifted half-cell)
    s2, t2 = hex_star_layer(
        ru + 0.0775, rv + 0.067, spacing=0.155, rad=0.185, thin=0.175, seed_off=7.9
    )

    star_val = np.clip(np.maximum(s1, s2 * 0.72), 0.0, 1.0)
    teal_star = np.clip(np.maximum(t1, t2 * 0.8), 0.0, 1.0)

    # Fade stars strictly into the dark rear transition & rear half
    s_diag = y + 0.44 * (z - 0.54)
    # Start softly emerging at s_diag = -0.05, reach full clarity at s_diag = 0.68
    fade_in = smoothstep(-0.08, 0.62, s_diag)
    # Keep stars off the extreme bottom undertray and rear diffuser lip (z < 0.24)
    z_ok = smoothstep(0.24, 0.34, z)
    # Avoid putting stars right on the flat rear bumper license plate recess (y > 2.22, |x| < 0.40)
    plate_clear = 1.0 - smoothstep(2.14, 2.24, y) * (1.0 - smoothstep(0.32, 0.46, ax))

    mask = fade_in * z_ok * plate_clear
    return star_val * mask, teal_star * mask


def synthesize_p_one_base_paint(
    pos_map: np.ndarray,
    nrm_map: np.ndarray,
    valid_mask: np.ndarray,
    occ_rgb: np.ndarray,
    occ_mk: Optional[np.ndarray],
    is_custom_trim: bool = False,
) -> np.ndarray:
    """Evaluate Scheme A (P One Edition) paint & pinstripes in 3D space onto any UV map."""
    x = pos_map[..., 0]
    y = pos_map[..., 1]
    z = pos_map[..., 2]
    nx = nrm_map[..., 0]
    ny = nrm_map[..., 1]
    nz = nrm_map[..., 2]
    ax = np.abs(x)

    if is_custom_trim:
        # Roofline U-shaped trim: deep obsidian black with a razor 1.2cm Petronas Teal outer pinstripe
        # (Keep rear deck platform clean obsidian black — no oversized teal slab under the rear window!)
        base = np.broadcast_to(COL_OBSIDIAN, pos_map.shape).copy()
        # Crisp thin teal accent along the outer roofline rails (|x| near 0.51..0.555, y < 1.98)
        edge_teal = (
            smoothstep(0.500, 0.518, ax)
            * (1.0 - smoothstep(0.548, 0.572, ax))
            * (1.0 - smoothstep(1.88, 2.02, y))
        )
        teal_m = np.clip(edge_teal * 0.92, 0.0, 1.0)
        base = base * (1.0 - teal_m[..., None]) + COL_TEAL * teal_m[..., None]
        ao = np.clip(occ_rgb.mean(axis=2), 0.25, 1.0)
        out = base * (0.35 + 0.65 * ao[..., None])
        return np.clip(out, 0.0, 1.0)

    # 1. Diagonal Silver -> Obsidian Black base coat transition
    # Front (y ~ -2.2) = High-Tech Liquid Silver; Rear (y ~ +2.3) = Obsidian Black
    s_diag = y + 0.44 * (z - 0.54)
    t_dark = smoothstep(-0.32, 0.56, s_diag)
    # Subtle silver depth modulation (slightly richer steel-silver toward lower body)
    silver_tone = COL_SILVER * (0.90 + 0.10 * smoothstep(0.20, 0.75, z))[..., None]
    paint = silver_tone * (1.0 - t_dark[..., None]) + COL_OBSIDIAN * t_dark[..., None]

    # 2. Subtle dark charcoal side-intake & fender-gill accent framing
    # Slightly darken the deep recess behind front wheel arch (y in [-1.05, -0.58], z in [0.22, 0.62])
    # purely naturally via AO below.

    # 3. Staggered Mercedes 3-pointed star pattern across rear black half
    star_cov, teal_star = compute_p_one_star_field(x, y, z, nx, ny, nz)
    # Metallic silver stars with refined opacity (0.48) so they feel like luxury factory airbrush
    star_alpha = star_cov * 0.52
    paint = paint * (1.0 - star_alpha[..., None]) + COL_STAR_SILVER * star_alpha[..., None]
    # Rare faint Petronas Teal accent stars
    t_alpha = teal_star * 0.65
    paint = paint * (1.0 - t_alpha[..., None]) + COL_TEAL_BRIGHT * t_alpha[..., None]

    # 4. Crisp Petronas Teal racing pinstripes (restrained, razor-sharp, bordered in black)
    # 4A. Lower side-flank continuous speed line (runs along front fender -> door bottom -> rear arch)
    # Located cleanly along the sculpted sill crease at z ~ 0.305..0.338
    side_facing = smoothstep(0.45, 0.72, np.abs(nx)) * smoothstep(0.68, 0.78, ax)
    # Slight upward aerodynamic sweep from front (-0.98) to rear (+1.05)
    z_line_center = 0.298 + 0.022 * ((y + 0.95) / 2.0)
    dist_side_line = np.abs(z - z_line_center)
    y_span_side = smoothstep(-0.96, -0.82, y) * (1.0 - smoothstep(0.86, 1.00, y))
    side_border = (1.0 - smoothstep(0.018, 0.024, dist_side_line)) * side_facing * y_span_side
    side_teal = (1.0 - smoothstep(0.010, 0.014, dist_side_line)) * side_facing * y_span_side

    # 4B. Twin sculpted hood vent framing stripes (flanking the central powerdome next to carbon vents)
    # Hood central dome lies at y in [-1.96, -0.62], |x| tapers from ~0.23 at nose to ~0.34 near cowl
    hood_facing = smoothstep(0.62, 0.85, nz) * smoothstep(0.55, 0.64, z)
    y_hood_t = np.clip((y - (-1.92)) / ((-0.66) - (-1.92)), 0.0, 1.0)
    x_hood_line = 0.215 + 0.135 * y_hood_t  # Follows central powerdome crease cleanly
    dist_hood_line = np.abs(ax - x_hood_line)
    y_span_hood = smoothstep(-1.90, -1.78, y) * (1.0 - smoothstep(-0.74, -0.64, y))
    # Subtle dark inner track + razor 1.1cm teal edge
    hood_border = (1.0 - smoothstep(0.015, 0.021, dist_hood_line)) * hood_facing * y_span_hood
    hood_teal = (1.0 - smoothstep(0.007, 0.011, dist_hood_line)) * hood_facing * y_span_hood

    # 4C. Subtle front bumper lower intake blade highlight (very thin teal whisker near front corners)
    front_blade = (
        smoothstep(-2.14, -2.02, -y)  # y < -2.02
        * smoothstep(0.42, 0.52, ax)
        * (1.0 - smoothstep(0.82, 0.90, ax))
        * (1.0 - smoothstep(0.009, 0.014, np.abs(z - 0.195)))
        * smoothstep(-0.3, -0.65, ny)
    )

    # 4D. Subtle rear fender arch shoulder pinstripe accent along top of rear bumper lip
    rear_accent = (
        smoothstep(2.12, 2.20, y)
        * (1.0 - smoothstep(0.008, 0.013, np.abs(z - 0.445)))
        * smoothstep(0.40, 0.50, ax)
        * (1.0 - smoothstep(0.80, 0.88, ax))
        * smoothstep(0.45, 0.72, ny)
    )

    border_m = np.clip(np.maximum(side_border, hood_border), 0.0, 1.0)
    teal_m = np.clip(
        np.maximum.reduce([side_teal, hood_teal, front_blade * 0.9, rear_accent * 0.85]),
        0.0,
        1.0,
    )

    # Apply dark backing border first, then crisp Petronas Teal pinstripe
    paint = paint * (1.0 - border_m[..., None] * 0.82) + COL_BLACK_EDGE * (
        border_m[..., None] * 0.82
    )
    paint = paint * (1.0 - teal_m[..., None]) + COL_TEAL * teal_m[..., None]

    # 5. Multiply baked Asphalt 8 AO with enhanced crevice contrast (kills washed-out plastic look!)
    ao = occ_rgb.mean(axis=2)
    # Remap AO: preserve crisp panel gaps & deep shadows while keeping clean surfaces rich
    ao_shaped = np.clip((ao - 0.04) / 0.92, 0.0, 1.0) ** 1.18
    # Use occ_mk green channel (when available) to deepen dark seam borders subtly
    if occ_mk is not None:
        mk_r = occ_mk[..., 0]
        mk_g = occ_mk[..., 1]
        # Seam edges in A8 occ_mk have high G and low R (bright green rim around UV panels)
        seam_factor = np.clip(mk_g - mk_r, 0.0, 1.0)
        ao_shaped *= 1.0 - 0.22 * seam_factor

    # Keep teal stripes luminous even in lower-body shadow so they stay crisp
    ao_final = ao_shaped * (1.0 - 0.45 * teal_m) + 0.45 * teal_m
    out = paint * (0.14 + 0.86 * ao_final[..., None])

    return np.clip(out, 0.0, 1.0)


def draw_amg_slashes(
    draw: ImageDraw.ImageDraw, x: float, y: float, height: float, color, slant: float = 0.45
) -> float:
    """Draw the iconic 5 progressive AMG slanted bars; returns total width consumed."""
    # Widths grow progressively left -> right like the genuine ///AMG emblem
    widths = [height * 0.14, height * 0.18, height * 0.22, height * 0.27, height * 0.34]
    gap = height * 0.13
    dx = height * slant
    cx = x
    for w in widths:
        pts = [
            (cx + dx, y),
            (cx + dx + w, y),
            (cx + w, y + height),
            (cx, y + height),
        ]
        draw.polygon(pts, fill=color)
        cx += w + gap
    return (cx - x) + height * 0.18


def render_door_decal_overlay(
    width: int = 1024, height: int = 512, mirror_layout: bool = False
) -> Image.Image:
    """Render ultra-crisp forward-reading race plate '63' + monochrome sponsor strip.

    When mirror_layout=False (LEFT door): sponsors sit on the LEFT (front of door), plate centered-right.
    When mirror_layout=True (RIGHT door): sponsors sit on the RIGHT (front of door), plate centered-left,
    while ALL text & numbers remain 100% forward-reading left-to-right!
    """
    img = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # --- 1. Sleek Modern GT Race Number Plate '63' ---
    pw, ph = int(width * 0.31), int(height * 0.42)
    skew = int(ph * 0.14)
    py0 = int(height * 0.25)
    px0 = int(width * (0.42 if mirror_layout else 0.25))

    # Outer slanted parallelogram plate (deep carbon-black backing)
    plate_poly = [
        (px0 + skew, py0),
        (px0 + pw + skew, py0),
        (px0 + pw, py0 + ph),
        (px0, py0 + ph),
    ]
    draw.polygon(plate_poly, fill=(14, 17, 23, 238))

    # Crisp thin silver outer frame
    draw.line(plate_poly + [plate_poly[0]], fill=(210, 218, 228, 230), width=4)

    # Leading-edge Petronas Teal slanted accent bar inside plate
    bar_w = int(pw * 0.068)
    if not mirror_layout:
        teal_poly = [
            (px0 + skew, py0),
            (px0 + skew + bar_w, py0),
            (px0 + bar_w, py0 + ph),
            (px0, py0 + ph),
        ]
        hdr_x0, hdr_x1 = px0 + skew + bar_w + 4, px0 + pw + skew - 4
        num_area_x0, num_area_w = px0 + bar_w, pw - bar_w
    else:
        teal_poly = [
            (px0 + pw + skew - bar_w, py0),
            (px0 + pw + skew, py0),
            (px0 + pw, py0 + ph),
            (px0 + pw - bar_w, py0 + ph),
        ]
        hdr_x0, hdr_x1 = px0 + skew + 4, px0 + pw + skew - bar_w - 4
        num_area_x0, num_area_w = px0, pw - bar_w
    draw.polygon(teal_poly, fill=(0, 218, 198, 255))

    # Top header strip inside plate: crisp white bar with 'AMG MOTORSPORT'
    hdr_h = int(ph * 0.21)
    hdr_skew = int(hdr_h * 0.14)
    hdr_poly = [
        (hdr_x0, py0 + 4),
        (hdr_x1, py0 + 4),
        (hdr_x1 - hdr_skew, py0 + hdr_h),
        (hdr_x0 - hdr_skew, py0 + hdr_h),
    ]
    draw.polygon(hdr_poly, fill=(238, 242, 248, 245))

    font_hdr = load_font(int(hdr_h * 0.56), italic=True)
    hb = draw.textbbox((0, 0), "AMG MOTORSPORT", font=font_hdr)
    hw = hb[2] - hb[0]
    hx = (hdr_x0 + hdr_x1 - hdr_skew) * 0.5 - hw * 0.5 - hb[0]
    draw.text(
        (hx, py0 + int(hdr_h * 0.20)),
        "AMG MOTORSPORT",
        font=font_hdr,
        fill=(14, 18, 24, 255),
    )

    # Giant razor-sharp race number '63'
    font_num = load_font(int(ph * 0.68), italic=True)
    num_text = "63"
    bbox = draw.textbbox((0, 0), num_text, font=font_num)
    nw, nh = bbox[2] - bbox[0], bbox[3] - bbox[1]
    nx_pos = num_area_x0 + (num_area_w - nw) * 0.5 - bbox[0] + 6
    ny_pos = py0 + hdr_h + (ph - hdr_h - nh) * 0.44 - bbox[1]
    draw.text((nx_pos + 3, ny_pos + 3), num_text, font=font_num, fill=(0, 0, 0, 170))
    draw.text((nx_pos, ny_pos), num_text, font=font_num, fill=(246, 249, 252, 255))

    # --- 2. Refined Lower-Door Monochrome Motorsport Wordmark ---
    font_sub = load_font(int(height * 0.054), italic=True)
    sx = int(width * (0.37 if mirror_layout else 0.21))
    sy = int(height * 0.735)
    slash_w = draw_amg_slashes(draw, sx, sy + 2, height * 0.043, (0, 222, 200, 245), slant=0.38)
    draw.text(
        (sx + slash_w + 6, sy - 2),
        "AMG  //  P ONE EDITION",
        font=font_sub,
        fill=(238, 243, 248, 232),
    )

    # --- 3. Minimalist Vertical Sponsor Micro-Stack always near the FRONT edge of each door ---
    font_sp = load_font(int(height * 0.036), italic=False)
    sp_w = int(width * 0.140)
    sp_x = int(width * 0.805) if mirror_layout else int(width * 0.055)
    sp_y0 = int(height * 0.43)
    sponsors = ["PETRONAS", "MICHELIN", "BREMBO"]
    for idx, label in enumerate(sponsors):
        yy = sp_y0 + idx * int(height * 0.072)
        draw.rectangle(
            [sp_x - 6, yy - 4, sp_x + sp_w, yy + int(height * 0.052)],
            fill=(16, 20, 26, 178),
        )
        if not mirror_layout:
            draw.rectangle(
                [sp_x - 6, yy - 4, sp_x - 1, yy + int(height * 0.052)],
                fill=(0, 218, 198, 235),
            )
            draw.text((sp_x + 6, yy + 1), label, font=font_sp, fill=(238, 243, 248, 240))
        else:
            draw.rectangle(
                [sp_x + sp_w - 5, yy - 4, sp_x + sp_w, yy + int(height * 0.052)],
                fill=(0, 218, 198, 235),
            )
            tb = draw.textbbox((0, 0), label, font=font_sp)
            tw = tb[2] - tb[0]
            draw.text(
                (sp_x + sp_w - 12 - tw, yy + 1),
                label,
                font=font_sp,
                fill=(238, 243, 248, 240),
            )

    return img


def composite_door_decal_onto_uv(
    base_rgb: np.ndarray,
    pos_map: np.ndarray,
    valid_mask: np.ndarray,
    decal_rgba: Image.Image,
    is_left_door: bool,
) -> np.ndarray:
    """Project forward-reading door decal onto the cropped door UV map using 3D (y, z)."""
    out = base_rgb.copy()
    arr = np.asarray(decal_rgba, dtype=np.float32) / 255.0
    dh, dw, _ = arr.shape

    y = pos_map[..., 1]
    z = pos_map[..., 2]

    # Door physical bounds: y in [-0.35, 0.90], z in [0.24, 0.88]
    u_raw = (y - (-0.35)) / (0.90 - (-0.35))
    # On LEFT side (+X), viewing from outside puts FRONT (-Y) on LEFT, REAR (+Y) on RIGHT -> u = u_raw
    # On RIGHT side (-X), viewing from outside puts REAR (+Y) on LEFT, FRONT (-Y) on RIGHT -> u = 1 - u_raw
    u = u_raw if is_left_door else (1.0 - u_raw)
    v = (0.88 - z) / (0.88 - 0.24)

    in_box = valid_mask & (u >= 0.0) & (u <= 1.0) & (v >= 0.0) & (v <= 1.0)
    if not np.any(in_box):
        return out

    # Bilinear sample decal_rgba
    fx = np.clip(u[in_box] * (dw - 1), 0.0, dw - 1.001)
    fy = np.clip(v[in_box] * (dh - 1), 0.0, dh - 1.001)
    x0 = fx.astype(np.int32)
    y0 = fy.astype(np.int32)
    wx = (fx - x0)[:, None]
    wy = (fy - y0)[:, None]

    c00 = arr[y0, x0]
    c10 = arr[y0, x0 + 1]
    c01 = arr[y0 + 1, x0]
    c11 = arr[y0 + 1, x0 + 1]
    samp = (
        c00 * (1.0 - wx) * (1.0 - wy)
        + c10 * wx * (1.0 - wy)
        + c01 * (1.0 - wx) * wy
        + c11 * wx * wy
    )
    alpha = samp[:, 3:4]
    rgb = samp[:, :3]
    out[in_box] = out[in_box] * (1.0 - alpha) + rgb * alpha
    return out


def make_dark_carbon_texture(src_carbon_png: Optional[Path] = None, size: int = 256) -> Image.Image:
    """Create a fine-scale, high-contrast dark 2x2 twill carbon texture matching A8's native UV tiling density."""
    if src_carbon_png is not None and src_carbon_png.exists():
        # Preserve A8's native ultra-fine 64x64 weave frequency so hood vents & roof look like real woven carbon!
        src = Image.open(src_carbon_png).convert("RGB")
        arr = np.asarray(src, dtype=np.float32) / 255.0
        lum = arr.mean(axis=2)
        lo, hi = float(np.percentile(lum, 5)), float(np.percentile(lum, 95))
        norm = np.clip((lum - lo) / max(hi - lo, 0.05), 0.0, 1.0)
        # Deep luxury clearcoated black carbon range: dark valley 0.045, bright twill crest 0.185
        val = 0.042 + 0.148 * (norm ** 1.15)
        rgb = np.stack([val * 0.95, val * 0.99, val * 1.07], axis=2)
        # Tile 2x2 into 128x128 cleanly for crisp mipmapping
        unit = Image.fromarray((np.clip(rgb, 0.0, 1.0) * 255.0).astype(np.uint8))
        out = Image.new("RGB", (unit.width * 2, unit.height * 2))
        for ty in (0, unit.height):
            for tx in (0, unit.width):
                out.paste(unit, (tx, ty))
        return out

    yy, xx = np.mgrid[0:size, 0:size]
    pitch = 2
    tx = (xx // pitch) % 4
    ty = (yy // pitch) % 4
    phase = (tx + ty) % 4
    is_warp = phase < 2
    val = np.where(is_warp, 0.16, 0.065)
    rgb = np.stack([val * 0.95, val * 0.99, val * 1.07], axis=2)
    return Image.fromarray((np.clip(rgb, 0.0, 1.0) * 255.0).astype(np.uint8))


def make_rear_wing_livery_texture(carbon_tile: Image.Image) -> Image.Image:
    """Create a 1024x512 atlas for the dual-blade carbon rear wing:
      - Top half (v in [0.0, 0.55]): Upper wing blade top surface with giant centered '///AMG' + teal trailing edge
      - Bottom-left (u in [0.0, 0.5], v in [0.55, 1.0]): Left endplate outer face (safe-inset teal frame + 'AMG GT')
      - Bottom-right (u in [0.5, 1.0], v in [0.55, 1.0]): Right endplate outer face (safe-inset teal frame + 'AMG GT')
    """
    W, H = 1024, 512
    # Tile ultra-fine dark carbon across entire atlas
    tile = carbon_tile.resize((64, 64), Image.LANCZOS)
    atlas = Image.new("RGB", (W, H))
    for ty in range(0, H, 64):
        for tx in range(0, W, 64):
            atlas.paste(tile, (tx, ty))

    draw = ImageDraw.Draw(atlas)

    # --- Top wing blade (u: left->right across car X, v: leading edge 0.03 -> trailing edge 0.52) ---
    draw.rectangle([28, int(H * 0.468), W - 28, int(H * 0.494)], fill=(0, 218, 198))
    draw.rectangle([48, int(H * 0.058), W - 48, int(H * 0.068)], fill=(175, 185, 198))

    font_amg = load_font(124, italic=True)
    amg_txt = "AMG"
    tb = draw.textbbox((0, 0), amg_txt, font=font_amg)
    tw, th = tb[2] - tb[0], tb[3] - tb[1]
    slash_h = th * 0.94
    est_slash_w = slash_h * 2.18
    total_w = est_slash_w + tw + 16
    start_x = (W - total_w) * 0.5
    center_y = int(H * 0.258) - th * 0.5

    used_sw = draw_amg_slashes(
        draw, start_x, center_y + 4, slash_h, color=(0, 224, 204), slant=0.38
    )
    draw.text(
        (start_x + used_sw - 4 - tb[0], center_y - tb[1]),
        amg_txt,
        font=font_amg,
        fill=(244, 248, 252),
    )

    # --- Endplates: keep graphic tightly inside the safe middle trapezoid (never clipped by slanted corners!) ---
    font_ep = load_font(42, italic=True)
    for is_right, ox in ((False, int(W * 0.03)), (True, int(W * 0.53))):
        ew = int(W * 0.44)
        eh = int(H * 0.36)
        oy = int(H * 0.59)
        # Clean horizontal Petronas Teal speed accent bars top & bottom inside safe zone
        draw.rectangle([ox + 80, oy + eh - 46, ox + ew - 80, oy + eh - 36], fill=(0, 220, 200))
        # Centered crisp '///AMG' + '63' safely inset from slanted leading/trailing edges
        cx_mid = ox + ew * 0.5 + (8 if not is_right else -8)
        label = "AMG GT"
        eb = draw.textbbox((0, 0), label, font=font_ep)
        lw, lh = eb[2] - eb[0], eb[3] - eb[1]
        cy_mid = oy + int(eh * 0.48) - lh * 0.5
        draw.text(
            (cx_mid - lw * 0.5 - eb[0], cy_mid - eb[1]),
            label,
            font=font_ep,
            fill=(244, 248, 252),
        )

    return atlas


def paint_custom_license_plate(body_img: Image.Image) -> Image.Image:
    """Paint a custom 'AMG GT · 63' P One Edition license plate into the exact plate UV box."""
    out = body_img.copy()
    W, H = out.size
    # Verified license plate rect in AMG GT BS _occ UV0: u=[0.614..0.985], v=[0.008..0.090]
    x0, y0 = int(W * 0.614), int(H * 0.008)
    x1, y1 = int(W * 0.985), int(H * 0.090)
    pw, ph = x1 - x0, y1 - y0
    draw = ImageDraw.Draw(out)
    # Deep satin-black plate backing + thin silver frame + Petronas Teal left badge bar
    draw.rectangle([x0, y0, x1, y1], fill=(16, 19, 25))
    draw.rectangle([x0 + 4, y0 + 4, x1 - 4, y1 - 4], outline=(190, 202, 215), width=4)
    bar_w = int(pw * 0.11)
    draw.rectangle([x0 + 6, y0 + 6, x0 + 6 + bar_w, y1 - 6], fill=(0, 214, 194))
    # Crisp 'P1' tag in teal bar
    font_tag = load_font(int(ph * 0.36), italic=True)
    tb = draw.textbbox((0, 0), "P1", font=font_tag)
    draw.text(
        (x0 + 6 + (bar_w - (tb[2] - tb[0])) * 0.5 - tb[0], y0 + (ph - (tb[3] - tb[1])) * 0.48 - tb[1]),
        "P1",
        font=font_tag,
        fill=(12, 16, 22),
    )
    # Main plate registration: 'AMG GT · 63'
    font_plate = load_font(int(ph * 0.52), italic=True)
    ptxt = "AMG GT 63"
    pb = draw.textbbox((0, 0), ptxt, font=font_plate)
    tx = x0 + bar_w + 16 + ((pw - bar_w - 22) - (pb[2] - pb[0])) * 0.5 - pb[0]
    ty = y0 + (ph - (pb[3] - pb[1])) * 0.46 - pb[1]
    draw.text((tx, ty), ptxt, font=font_plate, fill=(242, 246, 250))
    return out


def upgrade_df_rims_and_calipers(df_src: Path, out_png: Path) -> Path:
    """Paint the P One Edition Petronas Teal wheel outer lip & caliper finish onto _df.png."""
    img = Image.open(df_src).convert("RGB")
    arr = np.asarray(img, dtype=np.float32) / 255.0
    H, W, _ = arr.shape

    # 1. Wheel outer rim lip strip: verified in UV probe at u=[0.71..0.996], v=[0.552..0.570]
    y0, y1 = int(H * 0.550), int(H * 0.573)
    x0, x1 = int(W * 0.708), int(W * 0.998)
    lip_lum = np.clip(arr[y0:y1, x0:x1].mean(axis=2), 0.35, 1.0)
    # Replace silver rim lip with signature Petronas Teal metallic ring!
    arr[y0:y1, x0:x1] = np.clip(COL_TEAL * (0.42 + 0.65 * lip_lum[..., None]), 0.0, 1.0)

    # 2. Brake caliper (verified at u=[0.368..0.740], v=[0.866..0.992])
    # Mask precisely inside the arched caliper silhouette so we never bleed into the small vents at left.
    cy0, cy1 = int(H * 0.864), int(H * 0.996)
    cx0, cx1 = int(W * 0.368), int(W * 0.742)
    cal = arr[cy0:cy1, cx0:cx1]
    ch, cw, _ = cal.shape
    # Build polygon mask matching the arched AMG caliper UV silhouette
    cal_mask_im = Image.new("L", (cw, ch), 0)
    cd = ImageDraw.Draw(cal_mask_im)
    cd.polygon(
        [
            (int(cw * 0.01), int(ch * 0.68)),
            (int(cw * 0.16), int(ch * 0.18)),
            (int(cw * 0.35), int(ch * 0.02)),
            (int(cw * 0.66), int(ch * 0.02)),
            (int(cw * 0.86), int(ch * 0.18)),
            (int(cw * 0.99), int(ch * 0.68)),
            (int(cw * 0.78), int(ch * 0.99)),
            (int(cw * 0.22), int(ch * 0.99)),
        ],
        fill=255,
    )
    in_cal_poly = (np.asarray(cal_mask_im, dtype=np.float32) / 255.0)
    lum = cal.mean(axis=2)
    # Only tint caliper surface (avoid pure black background < 0.025 and keep bright white text > 0.42 white)
    is_body = in_cal_poly * smoothstep(0.025, 0.075, lum) * (1.0 - smoothstep(0.32, 0.52, lum))
    is_text = in_cal_poly * smoothstep(0.36, 0.56, lum)
    # Rich shaded Petronas Teal metallic caliper body
    cal_shade = np.clip((lum - 0.03) / 0.24, 0.28, 1.05)
    teal_body = COL_TEAL * (0.68 * cal_shade[..., None])
    new_cal = cal * (1.0 - is_body[..., None]) + teal_body * is_body[..., None]
    # Make white lettering extra crisp
    new_cal = new_cal * (1.0 - is_text[..., None] * 0.35) + np.ones_like(new_cal) * (
        is_text[..., None] * 0.35
    )
    arr[cy0:cy1, cx0:cx1] = np.clip(new_cal, 0.0, 1.0)

    Image.fromarray((np.clip(arr, 0.0, 1.0) * 255.0).astype(np.uint8)).save(out_png)
    return out_png


def compact_mesh_uv1(
    verts: np.ndarray,
    norms: Optional[np.ndarray],
    uv0: Optional[np.ndarray],
    uv1: Optional[np.ndarray],
    indices: np.ndarray,
) -> Tuple[np.ndarray, Optional[np.ndarray], Optional[np.ndarray], Optional[np.ndarray], np.ndarray]:
    used, inv = np.unique(indices, return_inverse=True)
    return (
        verts[used].astype(np.float32),
        norms[used].astype(np.float32) if norms is not None else None,
        uv0[used].astype(np.float32) if uv0 is not None else None,
        uv1[used].astype(np.float32) if uv1 is not None else None,
        inv.astype(np.uint32),
    )


def build_p_one_glb(
    pig_path: Path,
    tex_dir: Path,
    out_glb: Path,
    preview_dir: Optional[Path] = None,
) -> dict:
    zstd_path, astcenc = a8._resolve_tool_paths(ROOT_DIR / "tools/a8")
    zstd = a8.Zstd06(zstd_path)

    print(f"Parsing {pig_path.name} with UV0 + UV1...")
    nodes, objects = parse_pig_with_uv1(pig_path, zstd)

    tex_index = {p.name.lower(): p for p in tex_dir.iterdir() if p.is_file()}

    with tempfile.TemporaryDirectory(prefix="amg_p_one_") as tmp:
        work_dir = Path(tmp)

        # Decode base AMG textures
        def decode_tga(name: str) -> Path:
            src = tex_index[name.lower()]
            dst = work_dir / (src.stem + ".png")
            if not dst.exists():
                a8.decode_pvr_astc_to_png(src, dst, zstd, astcenc, srgb=True)
            return dst

        occ_png = decode_tga("car_Mercedes_Benz_AMG_GT_Black_Series_Occ.tga")
        occ_mk_png = decode_tga("car_Mercedes_Benz_AMG_GT_Black_Series_Occ_mk.tga")
        df_png = decode_tga("car_Mercedes_Benz_AMG_GT_Black_Series_Df.tga")
        glow_png = decode_tga("car_Mercedes_Benz_AMG_GT_Black_Series_Glows.tga")
        tyre_png = decode_tga("car_tyres_new_occ.tga")
        src_carbon_png = decode_tga("car_tiled_carbon_02_al.tga")

        # Upgrade DF texture with Petronas Teal rim outer ring & brake calipers
        df_p_one_png = work_dir / "amg_p_one_df.png"
        upgrade_df_rims_and_calipers(df_png, df_p_one_png)

        # Glow alpha
        glow_alpha_png = work_dir / "amg_p_one_glow_alpha.png"
        a8.make_glow_alpha_png(glow_png, glow_alpha_png)

        # Crisp dark native-frequency twill carbon texture (eliminates coarse oversized tiles!)
        carbon_img = make_dark_carbon_texture(src_carbon_png)
        carbon_png = work_dir / "amg_p_one_carbon.png"
        carbon_img.save(carbon_png)

        # Rear wing dedicated carbon + '///AMG' + teal endplates atlas
        wing_img = make_rear_wing_livery_texture(carbon_img)
        wing_png = work_dir / "amg_p_one_wing.png"
        wing_img.save(wing_png)

        # Prepare body & custom-trim geometry for 3D-space livery baking
        occ_raw = Image.open(occ_png).convert("RGB")
        occ_mk_raw = Image.open(occ_mk_png).convert("RGB")

        # Collect world-space A8 triangles for chassis carpaint, carpaint_custom, door_L, door_R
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

        # --- Bake 1: Chassis main carpaint + carpaint_custom onto 2048x2048 ---
        BODY_SZ = 2048
        occ_2k = np.asarray(occ_raw.resize((BODY_SZ, BODY_SZ), Image.LANCZOS), dtype=np.float32) / 255.0
        mk_2k = np.asarray(occ_mk_raw.resize((BODY_SZ, BODY_SZ), Image.LANCZOS), dtype=np.float32) / 255.0

        print("Baking 3D-aligned P One Edition body livery (2048x2048)...")
        bv, bn, buv, bidx = collect_mesh("chassis", "carpaint")
        b_pos, b_nrm, b_mask = rasterize_3d_to_uv(bv, bn, buv, bidx, BODY_SZ, BODY_SZ)
        body_rgb = synthesize_p_one_base_paint(b_pos, b_nrm, b_mask, occ_2k, mk_2k, is_custom_trim=False)
        body_rgb = dilate_rgb(body_rgb, b_mask, iters=16)

        # Also bake carpaint_custom onto its own clean region of a 512x512 custom-trim texture
        TRIM_SZ = 512
        cv, cn, cuv, cidx = collect_mesh("chassis", "carpaint_custom")
        occ_512 = np.asarray(occ_raw.resize((TRIM_SZ, TRIM_SZ), Image.LANCZOS), dtype=np.float32) / 255.0
        c_pos, c_nrm, c_mask = rasterize_3d_to_uv(cv, cn, cuv, cidx, TRIM_SZ, TRIM_SZ)
        trim_rgb = synthesize_p_one_base_paint(c_pos, c_nrm, c_mask, occ_512, None, is_custom_trim=True)
        trim_rgb = dilate_rgb(trim_rgb, c_mask, iters=12)

        body_livery_png = work_dir / "amg_p_one_body.png"
        body_pil = Image.fromarray((np.clip(body_rgb, 0.0, 1.0) * 255.0).astype(np.uint8))
        body_pil = paint_custom_license_plate(body_pil)
        body_pil.save(body_livery_png, optimize=True)
        trim_livery_png = work_dir / "amg_p_one_trim.png"
        Image.fromarray((np.clip(trim_rgb, 0.0, 1.0) * 255.0).astype(np.uint8)).save(
            trim_livery_png, optimize=True
        )

        # --- Bake 2: Dedicated Left & Right Door 1024x1024 cropped high-res liveries ---
        # Door UV0 lies tightly inside u=[0.37, 0.565], v=[0.035, 0.415]; remapping to [0..1] gives
        # ~5x pixel density on race number '63' and sponsors, with ZERO mirroring!
        DOOR_U0, DOOR_U1 = 0.370, 0.565
        DOOR_V0, DOOR_V1 = 0.035, 0.415
        DOOR_W, DOOR_H = 768, 1024

        occ_crop = occ_raw.crop(
            (
                int(DOOR_U0 * occ_raw.width),
                int(DOOR_V0 * occ_raw.height),
                int(DOOR_U1 * occ_raw.width),
                int(DOOR_V1 * occ_raw.height),
            )
        ).resize((DOOR_W, DOOR_H), Image.LANCZOS)
        mk_crop = occ_mk_raw.crop(
            (
                int(DOOR_U0 * occ_mk_raw.width),
                int(DOOR_V0 * occ_mk_raw.height),
                int(DOOR_U1 * occ_mk_raw.width),
                int(DOOR_V1 * occ_mk_raw.height),
            )
        ).resize((DOOR_W, DOOR_H), Image.LANCZOS)
        occ_door_arr = np.asarray(occ_crop, dtype=np.float32) / 255.0
        mk_door_arr = np.asarray(mk_crop, dtype=np.float32) / 255.0

        door_decal_L = render_door_decal_overlay(1024, 512, mirror_layout=False)
        door_decal_R = render_door_decal_overlay(1024, 512, mirror_layout=True)

        door_pngs: Dict[str, Path] = {}
        for side_key, node_nm, is_left, decal_im in (
            ("door_L", "detach_door_L_40_pivot", True, door_decal_L),
            ("door_R", "detach_door_R_40_pivot", False, door_decal_R),
        ):
            print(f"Baking razor-sharp {side_key} livery ({DOOR_W}x{DOOR_H}, forward-reading)...")
            dv, dn, duv, didx = collect_mesh(node_nm, "carpaint")
            remapped = np.column_stack(
                [
                    (duv[:, 0] - DOOR_U0) / (DOOR_U1 - DOOR_U0),
                    (duv[:, 1] - DOOR_V0) / (DOOR_V1 - DOOR_V0),
                ]
            ).astype(np.float32)
            d_pos, d_nrm, d_mask = rasterize_3d_to_uv(dv, dn, remapped, didx, DOOR_W, DOOR_H)
            d_base = synthesize_p_one_base_paint(
                d_pos, d_nrm, d_mask, occ_door_arr, mk_door_arr, is_custom_trim=False
            )
            d_final = composite_door_decal_onto_uv(d_base, d_pos, d_mask, decal_im, is_left)
            d_final = dilate_rgb(d_final, d_mask, iters=14)
            dp = work_dir / f"amg_p_one_{side_key}.png"
            Image.fromarray((np.clip(d_final, 0.0, 1.0) * 255.0).astype(np.uint8)).save(
                dp, optimize=True
            )
            door_pngs[side_key] = dp

        if preview_dir is not None:
            preview_dir.mkdir(parents=True, exist_ok=True)
            for p in (
                body_livery_png,
                door_pngs["door_L"],
                door_pngs["door_R"],
                wing_png,
                df_p_one_png,
                carbon_png,
            ):
                Image.open(p).save(preview_dir / p.name)
            door_decal_L.save(preview_dir / "amg_p_one_door_decal_L.png")
            door_decal_R.save(preview_dir / "amg_p_one_door_decal_R.png")

        # --- Assemble GLB parts (transforming to showcase coords + splitting wing & doors) ---
        prepared_parts: List[dict] = []
        for obj in objects:
            name = obj["name"]
            if name in a8.SKIP_NODE_NAMES:
                continue
            lods = sorted(obj["lods"], key=lambda x: x[0])
            if not lods:
                continue
            lod_num, meshes = lods[0]
            wm = nodes[obj["node_id"]]["world"]
            rot = wm[:3, :3].astype(np.float32)
            trans = wm[:3, 3].astype(np.float32)

            for mi, m in enumerate(meshes):
                v_a8 = m["verts"] @ rot.T + trans
                n_a8 = m["norms"] @ rot.T if m["norms"] is not None else None
                idx = m["indices"]
                if name == "lights_position_front_and_back":
                    idx = a8.filter_light_flares(v_a8, idx, max_front_y=-2.40)
                    if len(idx) == 0:
                        continue

                mat_key = m["material"]
                uv0 = m["uv0"].copy() if m["uv0"] is not None else None
                uv1 = m["uv1"].copy() if m["uv1"] is not None else None

                # Special split 1: Left & Right door carpaint get cropped non-mirrored UVs + dedicated materials
                if name == "detach_door_L_40_pivot" and mat_key == "carpaint" and uv0 is not None:
                    uv0 = np.column_stack(
                        [
                            (uv0[:, 0] - DOOR_U0) / (DOOR_U1 - DOOR_U0),
                            (uv0[:, 1] - DOOR_V0) / (DOOR_V1 - DOOR_V0),
                        ]
                    ).astype(np.float32)
                    mat_key = "carpaint_door_L"
                elif name == "detach_door_R_40_pivot" and mat_key == "carpaint" and uv0 is not None:
                    uv0 = np.column_stack(
                        [
                            (uv0[:, 0] - DOOR_U0) / (DOOR_U1 - DOOR_U0),
                            (uv0[:, 1] - DOOR_V0) / (DOOR_V1 - DOOR_V0),
                        ]
                    ).astype(np.float32)
                    mat_key = "carpaint_door_R"

                # Special split 2: Split rear wing upper top surface & outer endplates from chassis/tiled_carbon
                if name == "chassis" and mat_key == "tiled_carbon" and n_a8 is not None:
                    tris = idx.reshape(-1, 3)
                    ctr = v_a8[tris].mean(axis=1)
                    tnrm = n_a8[tris].mean(axis=1)
                    wing_zone = (ctr[:, 1] > 1.65) & (ctr[:, 2] > 0.92)
                    upper_top = (
                        wing_zone
                        & (ctr[:, 2] > 1.14)
                        & (tnrm[:, 2] > 0.45)
                        & (np.abs(ctr[:, 0]) < 0.775)
                    )
                    endplate_L = (
                        wing_zone & (ctr[:, 0] > 0.76) & (tnrm[:, 0] > 0.55)
                    )
                    endplate_R = (
                        wing_zone & (ctr[:, 0] < -0.76) & (tnrm[:, 0] < -0.55)
                    )
                    special_mask = upper_top | endplate_L | endplate_R
                    regular_tris = tris[~special_mask]

                    # Emit regular dark carbon triangles first
                    if len(regular_tris) > 0:
                        vr, nr, u0r, u1r, ir = compact_mesh_uv1(
                            v_a8, n_a8, uv0, uv1, regular_tris.reshape(-1)
                        )
                        v_g = vr @ a8.A8_TO_SHOWCASE_MAT.T
                        n_g = nr @ a8.A8_TO_SHOWCASE_MAT.T
                        nl = np.linalg.norm(n_g, axis=1, keepdims=True)
                        n_g = np.where(nl > 1e-6, n_g / nl, np.array([0, 1, 0], np.float32))
                        prepared_parts.append(
                            {
                                "name": f"{name}_tiled_carbon_{mi}",
                                "material": "tiled_carbon",
                                "verts": v_g,
                                "norms": n_g,
                                "uv0": u0r,
                                "uv1": u1r,
                                "indices": ir,
                            }
                        )

                    # Emit branded rear-wing faces with custom projected UVs onto wing_png
                    wing_verts_list = []
                    wing_norms_list = []
                    wing_uv0_list = []
                    wing_idx_list = []
                    v_cursor = 0

                    def add_wing_group(sub_tris: np.ndarray, uv_fn):
                        nonlocal v_cursor
                        if len(sub_tris) == 0:
                            return
                        vs, ns, _, _, isub = compact_mesh_uv1(
                            v_a8, n_a8, None, None, sub_tris.reshape(-1)
                        )
                        uvs = uv_fn(vs)
                        wing_verts_list.append(vs)
                        wing_norms_list.append(ns)
                        wing_uv0_list.append(uvs)
                        wing_idx_list.append(isub + v_cursor)
                        v_cursor += len(vs)

                    # Top blade: X in [-0.785, +0.785] -> u in [0.97, 0.03] (so +X left is on left from behind!)
                    # Y in [1.85, 2.33] -> v in [0.03, 0.51] (leading edge top, trailing edge bottom)
                    add_wing_group(
                        tris[upper_top],
                        lambda pts: np.column_stack(
                            [
                                np.clip(0.5 - (pts[:, 0] / 0.79) * 0.47, 0.02, 0.98),
                                np.clip(0.03 + ((pts[:, 1] - 1.84) / 0.50) * 0.48, 0.02, 0.52),
                            ]
                        ).astype(np.float32),
                    )
                    # Left endplate (+X, looking from +X: front -Y is left, rear +Y is right)
                    add_wing_group(
                        tris[endplate_L],
                        lambda pts: np.column_stack(
                            [
                                np.clip(0.03 + ((pts[:, 1] - 1.74) / 0.43) * 0.44, 0.02, 0.48),
                                np.clip(0.59 + ((1.235 - pts[:, 2]) / 0.165) * 0.36, 0.58, 0.96),
                            ]
                        ).astype(np.float32),
                    )
                    # Right endplate (-X, looking from -X: rear +Y is left, front -Y is right)
                    add_wing_group(
                        tris[endplate_R],
                        lambda pts: np.column_stack(
                            [
                                np.clip(0.53 + ((2.17 - pts[:, 1]) / 0.43) * 0.44, 0.52, 0.98),
                                np.clip(0.59 + ((1.235 - pts[:, 2]) / 0.165) * 0.36, 0.58, 0.96),
                            ]
                        ).astype(np.float32),
                    )

                    if wing_verts_list:
                        wv = np.vstack(wing_verts_list)
                        wn = np.vstack(wing_norms_list)
                        wuv = np.vstack(wing_uv0_list)
                        wi = np.concatenate(wing_idx_list).astype(np.uint32)
                        v_g = wv @ a8.A8_TO_SHOWCASE_MAT.T
                        n_g = wn @ a8.A8_TO_SHOWCASE_MAT.T
                        nl = np.linalg.norm(n_g, axis=1, keepdims=True)
                        n_g = np.where(nl > 1e-6, n_g / nl, np.array([0, 1, 0], np.float32))
                        prepared_parts.append(
                            {
                                "name": f"{name}_wing_carbon_livery_{mi}",
                                "material": "wing_carbon_livery",
                                "verts": v_g,
                                "norms": n_g,
                                "uv0": wuv,
                                "uv1": None,
                                "indices": wi,
                            }
                        )
                    continue

                v_c, n_c, u0_c, u1_c, i_c = compact_mesh_uv1(v_a8, n_a8, uv0, uv1, idx)
                if len(i_c) == 0:
                    continue
                v_g = v_c @ a8.A8_TO_SHOWCASE_MAT.T
                n_g = n_c @ a8.A8_TO_SHOWCASE_MAT.T if n_c is not None else None
                if n_g is not None:
                    nl = np.linalg.norm(n_g, axis=1, keepdims=True)
                    n_g = np.where(nl > 1e-6, n_g / nl, np.array([0, 1, 0], np.float32))
                prepared_parts.append(
                    {
                        "name": f"{name}_{mat_key}_{mi}",
                        "material": mat_key,
                        "verts": v_g,
                        "norms": n_g,
                        "uv0": u0_c,
                        "uv1": u1_c,
                        "indices": i_c,
                    }
                )

        # Ground & center identically to convert_a8_car.py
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

        # Register textures
        t_body = add_png_texture(body_livery_png, "amg_p_one_body", repeat=False)
        t_trim = add_png_texture(trim_livery_png, "amg_p_one_trim", repeat=False)
        t_door_l = add_png_texture(door_pngs["door_L"], "amg_p_one_door_L", repeat=False)
        t_door_r = add_png_texture(door_pngs["door_R"], "amg_p_one_door_R", repeat=False)
        t_carbon = add_png_texture(carbon_png, "amg_p_one_carbon", repeat=True)
        t_wing = add_png_texture(wing_png, "amg_p_one_wing", repeat=False)
        t_df = add_png_texture(df_p_one_png, "amg_p_one_df", repeat=False)
        t_glow = add_png_texture(glow_alpha_png, "amg_p_one_glows", repeat=False)
        t_tyre = add_png_texture(tyre_png, "amg_p_one_tyres", repeat=False)

        materials: List[dict] = []
        mat_idx_map: Dict[str, int] = {}

        def reg_mat(key: str, mdict: dict) -> int:
            idx = len(materials)
            materials.append(mdict)
            mat_idx_map[key] = idx
            return idx

        def carpaint_dict(mname: str, tidx: int) -> dict:
            return {
                "name": mname,
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": tidx},
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "metallicFactor": 0.78,
                    "roughnessFactor": 0.21,
                },
                "extensions": {
                    "KHR_materials_clearcoat": {
                        "clearcoatFactor": 1.0,
                        "clearcoatRoughnessFactor": 0.055,
                    }
                },
            }

        reg_mat("carpaint", carpaint_dict("carpaint", t_body))
        reg_mat("carpaint_door_L", carpaint_dict("carpaint_door_L", t_door_l))
        reg_mat("carpaint_door_R", carpaint_dict("carpaint_door_R", t_door_r))
        reg_mat("carpaint_custom", carpaint_dict("carpaint_custom", t_trim))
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
            "rims",
            {
                "name": "rims",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_df},
                    "baseColorFactor": [0.92, 0.94, 0.96, 1.0],
                    "metallicFactor": 0.78,
                    "roughnessFactor": 0.25,
                },
            },
        )
        reg_mat(
            "tires",
            {
                "name": "tires",
                "pbrMetallicRoughness": {
                    "baseColorTexture": {"index": t_tyre},
                    "baseColorFactor": [0.36, 0.37, 0.40, 1.0],
                    "metallicFactor": 0.0,
                    "roughnessFactor": 0.84,
                },
            },
        )
        reg_mat(
            "glass",
            {
                "name": "glass",
                "pbrMetallicRoughness": {
                    "baseColorFactor": [0.022, 0.032, 0.048, 0.80],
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
            "glow",
            {
                "name": "glow",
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
        for det_key in ("details", "details_plus"):
            reg_mat(
                det_key,
                {
                    "name": det_key,
                    "pbrMetallicRoughness": {
                        "baseColorTexture": {"index": t_df},
                        "baseColorFactor": [0.92, 0.93, 0.95, 1.0],
                        "metallicFactor": 0.36,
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
            "asset": {"version": "2.0", "generator": "apply_amg_p_one_livery.py"},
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

    stats = build_p_one_glb(args.pig, args.tex_dir, args.out, args.preview_dir)
    print("Exported:", json.dumps(stats, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
