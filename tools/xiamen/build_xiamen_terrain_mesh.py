#!/usr/bin/env python3
"""Build crisp 3D Xiamen Island terrain mesh binary with DEM heights, landuse splat weights,
exact mountain tunnel portal cutouts, and Qianpu underpass open-air U-trench slot."""

from __future__ import annotations

import json
import math
import struct
from pathlib import Path

from xiamen_geo import MAP, unproject
from typing import List, Optional, Tuple

import numpy as np
import shapely as sh
from PIL import Image, ImageDraw

REPO_ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = MAP
HMAP_BIN = OUT_DIR / "xiamen_heightmap.bin"
HMAP_META = OUT_DIR / "xiamen_heightmap.json"
OVERVIEW_JSON = OUT_DIR / "xiamen_overview.json"
MANIFEST_JSON = OUT_DIR / "xiamen_manifest.json"
TRACK_JSON = OUT_DIR / "huandao_main_track.json"
STAGE_NET_JSON = OUT_DIR / "xiamen_track_network.json"
TERRAIN_BIN = OUT_DIR / "xiamen_terrain_mesh.bin"
DEM_Z14_NPY = REPO_ROOT / "tools" / "xiamen" / "raw" / "dem_z14" / "xiamen_south_dem_z14.npy"
DEM_Z14_META = REPO_ROOT / "tools" / "xiamen" / "raw" / "dem_z14" / "meta.json"


SEA_Y = -1.6
SKIRT_BOTTOM_Y = -3.8
TRACK_HALF_W = 11.0
TRACK_Y_OFFSET = 0.18
TUNNEL_CLEAR_H = 7.4
PORTAL_BEAM_TOP_H = 13.6  # Matches HuandaoTrackBuilder: 7.4m vault + 6.2m concrete headwall
FINE_CELL = 12.0   # Local terrain grid spacing around mountain tunnels & Qianpu underpass
COARSE_CELL = 60.0  # Integer multiple of FINE_CELL


class HeightSampler:
    def __init__(self, bin_path: Path, meta_path: Path) -> None:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        self.meta = meta
        self.w = int(meta["width"])
        self.h = int(meta["height"])
        self.min_x = float(meta["min_x"])
        self.max_x = float(meta["max_x"])
        self.min_z = float(meta["min_z"])
        self.max_z = float(meta["max_z"])
        self.grid = np.fromfile(bin_path, dtype=np.float32).reshape((self.h, self.w))

    def sample_vec(self, xx: np.ndarray, zz: np.ndarray) -> np.ndarray:
        fx = np.clip((xx - self.min_x) / (self.max_x - self.min_x) * (self.w - 1), 0.0, self.w - 1.001)
        fz = np.clip((zz - self.min_z) / (self.max_z - self.min_z) * (self.h - 1), 0.0, self.h - 1.001)
        ix = np.floor(fx).astype(np.int32)
        iz = np.floor(fz).astype(np.int32)
        tx = fx - ix
        tz = fz - iz
        v00 = self.grid[iz, ix]
        v10 = self.grid[iz, ix + 1]
        v01 = self.grid[iz + 1, ix]
        v11 = self.grid[iz + 1, ix + 1]
        return ((v00 * (1.0 - tx) + v10 * tx) * (1.0 - tz) + (v01 * (1.0 - tx) + v11 * tx) * tz).astype(np.float32)


def rasterize_polys_bounds(
    polys: List[List[Tuple[float, float]]],
    min_x: float,
    max_x: float,
    min_z: float,
    max_z: float,
    w: int,
    h: int,
) -> np.ndarray:
    img = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(img)
    sx = (w - 1) / (max_x - min_x)
    sz = (h - 1) / (max_z - min_z)
    for poly in polys:
        if len(poly) < 3:
            continue
        pts = [((p[0] - min_x) * sx, (p[1] - min_z) * sz) for p in poly]
        draw.polygon(pts, fill=255)
    return np.asarray(img, dtype=np.uint8) > 127


def build_strip_poly(samples: List[dict], i0: int, i1: int, half_w: float) -> List[Tuple[float, float]]:
    """Build closed 2D corridor polygon along track samples [i0..i1] with width 2*half_w."""
    left = []
    right = []
    for k in range(i0, i1 + 1):
        s = samples[k]
        px, pz = float(s["x"]), float(s["z"])
        rx, rz = float(s["rx"]), float(s["rz"])
        left.append((px - rx * half_w, pz - rz * half_w))
        right.append((px + rx * half_w, pz + rz * half_w))
    return left + list(reversed(right))


def dist_to_segment_vec(
    px: np.ndarray, pz: np.ndarray, ax: float, az: float, bx: float, bz: float
) -> Tuple[np.ndarray, np.ndarray]:
    abx, abz = bx - ax, bz - az
    ab2 = abx * abx + abz * abz
    if ab2 < 1e-8:
        return np.hypot(px - ax, pz - az), np.zeros_like(px)
    t = np.clip(((px - ax) * abx + (pz - az) * abz) / ab2, 0.0, 1.0)
    cx = ax + t * abx
    cz = az + t * abz
    return np.hypot(px - cx, pz - cz), t


def smoothstep_vec(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    t = np.clip((x - edge0) / max(edge1 - edge0, 1e-6), 0.0, 1.0)
    return (t * t * (3.0 - 2.0 * t)).astype(np.float32)


def gaussian_smooth_2d(arr: np.ndarray, sigma: float = 0.75) -> np.ndarray:
    radius = max(1, int(math.ceil(sigma * 3.0)))
    ax = np.arange(-radius, radius + 1, dtype=np.float32)
    k = np.exp(-(ax * ax) / (2.0 * sigma * sigma))
    k /= np.sum(k)
    tmp = np.apply_along_axis(lambda r: np.convolve(np.pad(r, radius, mode="edge"), k, mode="valid"), 1, arr)
    out = np.apply_along_axis(lambda c: np.convolve(np.pad(c, radius, mode="edge"), k, mode="valid"), 0, tmp)
    return out.astype(np.float32)


class DemZ14Sampler:
    """High-res (~8.7m/px) Terrarium z=14 real-world elevation sampler (1:1 meters)."""

    def __init__(self, npy_path: Path, meta_path: Path) -> None:
        self.available = npy_path.exists() and meta_path.exists()
        if not self.available:
            return
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        self.z = int(meta["z"])
        self.x0 = float(meta["x0"])
        self.y0 = float(meta["y0"])
        raw = np.load(npy_path).astype(np.float32)
        # Light smoothing removes 1m SRTM stair-steps while preserving >97% of real peak altitude.
        self.mosaic = gaussian_smooth_2d(np.maximum(raw, 0.0), sigma=0.75)
        self.h, self.w = self.mosaic.shape

    def sample_vec(self, xx: np.ndarray, zz: np.ndarray) -> Tuple[np.ndarray, np.ndarray]:
        if not self.available:
            return np.zeros_like(xx, dtype=np.float32), np.zeros(xx.shape, dtype=bool)
        lat, lon = unproject(xx, zz)
        n = 2.0 ** self.z
        fx = (lon + 180.0) / 360.0 * n
        lat_r = np.radians(lat)
        fy = (1.0 - np.log(np.tan(lat_r) + 1.0 / np.cos(lat_r)) / math.pi) / 2.0 * n
        px = (fx - self.x0) * 256.0
        py = (fy - self.y0) * 256.0
        in_bounds = (px >= 1.0) & (px <= self.w - 2.001) & (py >= 1.0) & (py <= self.h - 2.001)
        px_c = np.clip(px, 0.0, self.w - 1.001)
        py_c = np.clip(py, 0.0, self.h - 1.001)
        ix = np.floor(px_c).astype(np.int32)
        iy = np.floor(py_c).astype(np.int32)
        tx = px_c - ix
        ty = py_c - iy
        v00 = self.mosaic[iy, ix]
        v10 = self.mosaic[iy, ix + 1]
        v01 = self.mosaic[iy + 1, ix]
        v11 = self.mosaic[iy + 1, ix + 1]
        vals = ((v00 * (1.0 - tx) + v10 * tx) * (1.0 - ty) + (v01 * (1.0 - tx) + v11 * tx) * ty).astype(np.float32)
        return vals, in_bounds


def min_dist_to_segments_grid(
    xx: np.ndarray,
    zz: np.ndarray,
    xs: np.ndarray,
    zs: np.ndarray,
    segs: List[dict],
    max_pad: float,
) -> np.ndarray:
    nx, nz = len(xs), len(zs)
    out = np.full(xx.shape, 9999.0, dtype=np.float32)
    for seg in segs:
        ax, az = seg["ax"], seg["az"]
        bx, bz = seg["bx"], seg["bz"]
        minx, maxx = min(ax, bx) - max_pad, max(ax, bx) + max_pad
        minz, maxz = min(az, bz) - max_pad, max(az, bz) + max_pad
        ix0 = max(0, int(np.searchsorted(xs, minx)) - 1)
        ix1 = min(nx, int(np.searchsorted(xs, maxx)) + 1)
        iz0 = max(0, int(np.searchsorted(zs, minz)) - 1)
        iz1 = min(nz, int(np.searchsorted(zs, maxz)) + 1)
        if ix1 <= ix0 or iz1 <= iz0:
            continue
        d, _ = dist_to_segment_vec(xx[iz0:iz1, ix0:ix1], zz[iz0:iz1, ix0:ix1], ax, az, bx, bz)
        cur = out[iz0:iz1, ix0:ix1]
        cur[:] = np.minimum(cur, d)
    return out


def compute_base_elevation(
    xx: np.ndarray,
    zz: np.ndarray,
    xs: np.ndarray,
    zs: np.ndarray,
    hmap: HeightSampler,
    dem_z14: DemZ14Sampler,
    tunnel_segs: List[dict],
    open_segs: List[dict],
    city_road_segs: List[dict],
    portal_guards: List[dict],
) -> np.ndarray:
    """Base z=13 heightmap everywhere + smooth 1:1 real-world Terrarium z=14 uplift on mountain tunnel ridges."""
    base_y = hmap.sample_vec(xx, zz)
    if not dem_z14.available or not tunnel_segs:
        return base_y

    z14_y, in_b = dem_z14.sample_vec(xx, zz)
    # Only evaluate uplift where z=14 covers the point and sits taller than z=13 base
    cand = in_b & (z14_y > base_y)
    if not np.any(cand):
        return base_y

    d_tun = min_dist_to_segments_grid(xx, zz, xs, zs, tunnel_segs, max_pad=620.0)
    # Full 1:1 real-world height across each tunnel ridge & nearby peak (e.g. Baicheng 75m / north peak 148m),
    # tapering cleanly back to z=13 city datum between 260m and 580m outside the tunnel line.
    w_prox = 1.0 - smoothstep_vec(260.0, 580.0, d_tun)
    w_elev = smoothstep_vec(10.0, 22.0, z14_y)
    w_lift = w_prox * w_elev

    # Keep non-excluded city roads on hillside flanks aligned with their baked z=13 elevations.
    if city_road_segs and np.any(w_lift > 0.001):
        d_city = min_dist_to_segments_grid(xx, zz, xs, zs, city_road_segs, max_pad=76.0)
        w_city = smoothstep_vec(22.0, 68.0, d_city)
        # Never suppress real mountain height right over the tunnel bore itself.
        over_bore = d_tun <= 26.0
        w_lift *= np.where(over_bore, 1.0, w_city)

    # Keep open/bridge Huandao road segments aligned with track_y, WITHOUT letting approach roads
    # collapse mountain ridges behind the tunnel portal planes!
    if open_segs and np.any(w_lift > 0.001):
        d_open = min_dist_to_segments_grid(xx, zz, xs, zs, open_segs, max_pad=75.0)
        w_open = smoothstep_vec(18.0, 64.0, d_open)
        behind_portal = np.zeros(xx.shape, dtype=bool)
        for pg in portal_guards:
            rx = xx - pg["px"]
            rz = zz - pg["pz"]
            along = rx * pg["ifx"] + rz * pg["ifz"]
            lat = np.abs(-rx * pg["ifz"] + rz * pg["ifx"])
            behind_portal |= (along >= -1.0) & (along <= 120.0) & (lat <= 54.0)
        w_open = np.where(behind_portal | (d_tun <= 22.0), 1.0, w_open)
        w_lift *= w_open

    return (base_y + (z14_y - base_y) * w_lift * cand).astype(np.float32)


def build_grid_surface(
    xs: np.ndarray,
    zs: np.ndarray,
    hmap: HeightSampler,
    dem_z14: DemZ14Sampler,
    land_mask_fn,
    park_mask_fn,
    beach_mask_fn,
    cutout_polys: List[dict],
    fine_cells: np.ndarray,
    coarse_y: np.ndarray,
    open_samples: List[dict],
    covered_samples: List[dict],
    all_tunnel_segs: List[dict],
    city_road_segs: List[dict],
    portal_guards: List[dict],
    stage_open_segs: Optional[List[dict]] = None,
    is_fine: bool = False,
    recess_open: bool = True,
    streets: Optional[np.ndarray] = None,
) -> Tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Build a vertex-indexed triangle surface for a rectangular (xs, zs) grid."""
    nx, nz = len(xs), len(zs)
    xx, zz = np.meshgrid(xs, zs)
    yy = compute_base_elevation(
        xx, zz, xs, zs, hmap, dem_z14,
        all_tunnel_segs, open_samples, city_road_segs, portal_guards,
    )

    land = land_mask_fn(xx, zz)
    park = park_mask_fn(xx, zz)
    beach = beach_mask_fn(xx, zz)

    # Gently drop coastal edge vertices (land pixels neighboring water) below sea level
    # so the terrain hugs the shoreline naturally with zero floating steps.
    pad = np.pad(land, 1, mode="constant", constant_values=False)
    is_inner = (
        pad[1:-1, 1:-1]
        & pad[:-2, 1:-1]
        & pad[2:, 1:-1]
        & pad[1:-1, :-2]
        & pad[1:-1, 2:]
    )
    is_water = ~land
    yy = np.where(is_water, SKIRT_BOTTOM_Y, yy)

    # Smooth organic hillside cover envelope over covered mountain tunnel vaults:
    # - Ensures >= 2.4m cover above vault everywhere AND backs the 13.6m portal headwall cleanly
    #   behind each mouth (so zero blue-sky slit appears behind the concrete lintel).
    # - Uses a smooth cosine shoulder out to 58m laterally so low coastal ends (e.g. Baicheng east toe)
    #   blend naturally into adjacent ground instead of forming flat-topped rectangular dikes.
    if covered_samples:
        req_min = np.full(yy.shape, -9999.0, dtype=np.float32)
        for seg in covered_samples:
            ax, az, ay = seg["ax"], seg["az"], seg["ay"]
            bx, bz, by = seg["bx"], seg["bz"], seg["by"]
            center_req = seg["cover_h"]
            pad_r = 62.0
            minx, maxx = min(ax, bx) - pad_r, max(ax, bx) + pad_r
            minz, maxz = min(az, bz) - pad_r, max(az, bz) + pad_r
            ix0 = max(0, int(np.searchsorted(xs, minx)) - 1)
            ix1 = min(nx, int(np.searchsorted(xs, maxx)) + 1)
            iz0 = max(0, int(np.searchsorted(zs, minz)) - 1)
            iz1 = min(nz, int(np.searchsorted(zs, maxz)) + 1)
            if ix1 <= ix0 or iz1 <= iz0:
                continue
            sxx = xx[iz0:iz1, ix0:ix1]
            szz = zz[iz0:iz1, ix0:ix1]
            sland = land[iz0:iz1, ix0:ix1]
            d, t = dist_to_segment_vec(sxx, szz, ax, az, bx, bz)
            in_env = (d <= 58.0) & sland
            if not np.any(in_env):
                continue
            base_deck = (ay + (by - ay) * t) + TRACK_Y_OFFSET
            top_req = base_deck + center_req
            # Flat crest across vault width (0..hw+4m), smooth cosine hillside shoulder out to 58m
            flat_r = float(seg.get("half_w", TRACK_HALF_W)) + 4.0
            bell_t = np.clip((d - flat_r) / max(58.0 - flat_r, 1.0), 0.0, 1.0)
            bell = np.power(0.5 * (1.0 + np.cos(math.pi * bell_t)), 1.35)
            local_base = yy[iz0:iz1, ix0:ix1]
            # Only lift vertices whose natural z=14 terrain falls below the cover envelope.
            target = np.maximum(local_base, local_base + (top_req - local_base) * bell)
            # Keep portal-side front lip open: never lift vertices within 3.5m of any portal headwall plane.
            allow = in_env.copy()
            for pg in portal_guards:
                rx = sxx - pg["px"]
                rz = szz - pg["pz"]
                along = rx * pg["ifx"] + rz * pg["ifz"]
                lat = np.abs(-rx * pg["ifz"] + rz * pg["ifx"])
                # Close to this portal and in front of/on the headwall
                allow &= ~((along < 4.5) & (along > -26.0) & (lat < 36.0))
            if np.any(allow):
                rm = req_min[iz0:iz1, ix0:ix1]
                rm[allow] = np.maximum(rm[allow], target[allow])
                req_min[iz0:iz1, ix0:ix1] = rm
        yy = np.where(req_min > -9000.0, np.maximum(yy, req_min), yy)

    # Gently recess terrain directly beneath open & approach/bridge sections of HuandaoMainTrack
    # so diagonal terrain triangles NEVER poke up through the asphalt deck or bury the car!
    # Crucially, never let approach road segments recess mountain vertices BEHIND a tunnel portal plane!
    if recess_open and open_samples:
        extra_core = 8.0 if is_fine else 42.0
        sh_width = 12.0 if is_fine else 14.0
        min_d_arr = np.full(yy.shape, 999.0, dtype=np.float32)
        ref_y_arr = yy.copy()
        open_hw_arr = np.full(yy.shape, TRACK_HALF_W, dtype=np.float32)
        for seg in open_samples:
            ax, az, ay = seg["ax"], seg["az"], seg["ay"]
            bx, bz, by = seg["bx"], seg["bz"], seg["by"]
            hw_seg = float(seg.get("half_w", TRACK_HALF_W))
            pad_r = hw_seg + extra_core + sh_width + 6.0
            minx, maxx = min(ax, bx) - pad_r, max(ax, bx) + pad_r
            minz, maxz = min(az, bz) - pad_r, max(az, bz) + pad_r
            ix0 = max(0, int(np.searchsorted(xs, minx)) - 1)
            ix1 = min(nx, int(np.searchsorted(xs, maxx)) + 1)
            iz0 = max(0, int(np.searchsorted(zs, minz)) - 1)
            iz1 = min(nz, int(np.searchsorted(zs, maxz)) + 1)
            if ix1 <= ix0 or iz1 <= iz0:
                continue
            sxx = xx[iz0:iz1, ix0:ix1]
            szz = zz[iz0:iz1, ix0:ix1]
            d, t = dist_to_segment_vec(sxx, szz, ax, az, bx, bz)
            # Protect mountain faces sitting behind any tunnel portal headwall plane!
            for pg in portal_guards:
                rx = sxx - pg["px"]
                rz = szz - pg["pz"]
                along = rx * pg["ifx"] + rz * pg["ifz"]
                lat = np.abs(-rx * pg["ifz"] + rz * pg["ifx"])
                shielded = (along > -1.0) & (along < 92.0) & (lat < 54.0)
                if np.any(shielded):
                    d = np.where(shielded, 999.0, d)
            cur = min_d_arr[iz0:iz1, ix0:ix1]
            better = d < cur
            if np.any(better):
                cur[better] = d[better]
                ry = (ay + (by - ay) * t).astype(np.float32)
                ry_slice = ref_y_arr[iz0:iz1, ix0:ix1]
                ry_slice[better] = ry[better]
                hw_slice = open_hw_arr[iz0:iz1, ix0:ix1]
                hw_slice[better] = hw_seg
                min_d_arr[iz0:iz1, ix0:ix1] = cur
                ref_y_arr[iz0:iz1, ix0:ix1] = ry_slice
                open_hw_arr[iz0:iz1, ix0:ix1] = hw_slice

        core_margin = open_hw_arr + extra_core
        max_margin = core_margin + sh_width
        in_core = (min_d_arr < core_margin) & land
        in_shoulder = (min_d_arr >= core_margin) & (min_d_arr < max_margin) & land
        core_drop = 0.90 if is_fine else 1.65
        sh_drop = 0.65 if is_fine else 1.15
        yy = np.where(in_core, np.minimum(yy, ref_y_arr - core_drop), yy)
        if np.any(in_shoulder):
            w = 1.0 - (min_d_arr[in_shoulder] - core_margin[in_shoulder]) / sh_width
            w = np.clip(w, 0.0, 1.0)
            target = np.minimum(yy[in_shoulder], ref_y_arr[in_shoulder] - sh_drop)
            yy[in_shoulder] = yy[in_shoulder] * (1.0 - w) + target * w

    # Sculpt smooth roadbed cut & embankment beneath all 15 shared 8-stage highways so
    # steep mountain switchbacks never get clipped by diagonal terrain triangles and never float.
    if recess_open and stage_open_segs:
        st_min_d = np.full(yy.shape, 999.0, dtype=np.float32)
        st_ref_y = yy.copy()
        st_hw = np.full(yy.shape, 6.5, dtype=np.float32)
        extra_core = 6.2 if is_fine else 38.0
        sh_w_st = 16.0 if is_fine else 20.0
        for seg in stage_open_segs:
            ax, az, ay = seg["ax"], seg["az"], seg["ay"]
            bx, bz, by = seg["bx"], seg["bz"], seg["by"]
            hw_s = float(seg.get("half_w", 6.5))
            pad_r = hw_s + extra_core + sh_w_st + 4.0
            minx, maxx = min(ax, bx) - pad_r, max(ax, bx) + pad_r
            minz, maxz = min(az, bz) - pad_r, max(az, bz) + pad_r
            ix0 = max(0, int(np.searchsorted(xs, minx)) - 1)
            ix1 = min(nx, int(np.searchsorted(xs, maxx)) + 1)
            iz0 = max(0, int(np.searchsorted(zs, minz)) - 1)
            iz1 = min(nz, int(np.searchsorted(zs, maxz)) + 1)
            if ix1 <= ix0 or iz1 <= iz0:
                continue
            sxx = xx[iz0:iz1, ix0:ix1]
            szz = zz[iz0:iz1, ix0:ix1]
            d, t = dist_to_segment_vec(sxx, szz, ax, az, bx, bz)
            # Protect only the actual Huandao portal headwall & vault (±22m), leaving F1 at 31.4m clear
            for pg in portal_guards:
                rx = sxx - pg["px"]
                rz = szz - pg["pz"]
                along = rx * pg["ifx"] + rz * pg["ifz"]
                lat = np.abs(-rx * pg["ifz"] + rz * pg["ifx"])
                shielded = (along > -1.0) & (along < 92.0) & (lat < 22.0)
                if np.any(shielded):
                    d = np.where(shielded, 999.0, d)
            cur = st_min_d[iz0:iz1, ix0:ix1]
            better = d < cur
            if np.any(better):
                cur[better] = d[better]
                ry = (ay + (by - ay) * t).astype(np.float32)
                ry_sl = st_ref_y[iz0:iz1, ix0:ix1]
                ry_sl[better] = ry[better]
                hw_sl = st_hw[iz0:iz1, ix0:ix1]
                hw_sl[better] = hw_s
                st_min_d[iz0:iz1, ix0:ix1] = cur
                st_ref_y[iz0:iz1, ix0:ix1] = ry_sl
                st_hw[iz0:iz1, ix0:ix1] = hw_sl

        core_r_st = st_hw + extra_core
        max_r_st = core_r_st + sh_w_st
        in_core_st = (st_min_d < core_r_st) & land
        in_sh_st = (st_min_d >= core_r_st) & (st_min_d < max_r_st) & land
        st_drop = 0.85 if is_fine else 1.25
        # Shave down hillside crests poking above road deck; gently raise shallow dips (<3.8m) to form embankment
        core_target = np.minimum(yy, st_ref_y - st_drop)
        embank_ok = in_core_st & ((st_ref_y - yy) > 1.25) & ((st_ref_y - yy) < 4.0)
        core_target = np.where(embank_ok, st_ref_y - 0.90, core_target)
        yy = np.where(in_core_st, core_target, yy)
        if np.any(in_sh_st):
            w = 1.0 - (st_min_d[in_sh_st] - core_r_st[in_sh_st]) / sh_w_st
            w = np.clip(w, 0.0, 1.0)
            w = w * w * (3.0 - 2.0 * w)
            target_sh = np.minimum(yy[in_sh_st], st_ref_y[in_sh_st] - 0.55)
            yy[in_sh_st] = yy[in_sh_st] * (1.0 - w) + target_sh * w

    # Lower the ground only where a terrain triangle would cover a road.
    # One correction per vertex, taking the worst overlap across all samples.
    if streets is not None:
        step = xs[1] - xs[0]
        u, v = (streets[:, 0] - xs[0]) / step, (streets[:, 1] - zs[0]) / step
        ix, iz = u.astype(int), v.astype(int)
        fx, fz = u - ix, v - iz
        mid_x, mid_z = ix + (fx > fz), iz + (fz >= fx)
        ground = (yy[iz, ix] * (1 - np.maximum(fx, fz)) +
                  yy[mid_z, mid_x] * np.abs(fx - fz) + yy[iz + 1, ix + 1] * np.minimum(fx, fz))
        drop = np.maximum(ground - streets[:, 2] + 0.36, 0)
        lower = np.zeros_like(yy)
        for row, col in ((iz, ix), (mid_z, mid_x), (iz + 1, ix + 1)):
            np.maximum.at(lower, (row, col), drop)
        yy -= lower

    c_land = land[:-1, :-1] | land[:-1, 1:] | land[1:, :-1] | land[1:, 1:]
    if not is_fine:
        coarse_y[:] = yy
        keep = c_land & ~fine_cells
    else:
        # Snap only external patch edges, using the actual adjacent coarse heights.
        # Internal edges of overlapping road and portal patches remain full detail.
        ratio = int(COARSE_CELL / FINE_CELL)
        assert ratio * FINE_CELL == COARSE_CELL
        keep = c_land & fine_cells.repeat(ratio, 0).repeat(ratio, 1)
        for cells, heights, target in ((fine_cells, coarse_y, yy), (fine_cells.T, coarse_y.T, yy.T)):
            rows, cols = np.nonzero(np.diff(np.pad(cells, ((1, 1), (0, 0))), axis=0))
            for k in range(ratio + 1):
                target[rows * ratio, cols * ratio + k] = (
                    heights[rows, cols] * (1 - k / ratio) + heights[rows, cols + 1] * (k / ratio)
                )

    # Compute vertex-based cutout mask (used to drop trench/portal quads AND build watertight rock-cut skirts).
    c_cut = np.zeros(keep.shape, dtype=bool)
    if cutout_polys:
        v_cut = np.zeros(yy.shape, dtype=bool)
        for seg in cutout_polys:
            ax, az = seg["ax"], seg["az"]
            bx, bz = seg["bx"], seg["bz"]
            hw = seg["half_w"]
            pad_r = hw + 2.0
            minx, maxx = min(ax, bx) - pad_r, max(ax, bx) + pad_r
            minz, maxz = min(az, bz) - pad_r, max(az, bz) + pad_r
            ix0 = max(0, int(np.searchsorted(xs, minx)) - 1)
            ix1 = min(nx, int(np.searchsorted(xs, maxx)) + 1)
            iz0 = max(0, int(np.searchsorted(zs, minz)) - 1)
            iz1 = min(nz, int(np.searchsorted(zs, maxz)) + 1)
            if ix1 <= ix0 or iz1 <= iz0:
                continue
            d, _ = dist_to_segment_vec(xx[iz0:iz1, ix0:ix1], zz[iz0:iz1, ix0:ix1], ax, az, bx, bz)
            v_cut[iz0:iz1, ix0:ix1] |= d <= hw
        c_cut = v_cut[:-1, :-1] | v_cut[:-1, 1:] | v_cut[1:, :-1] | v_cut[1:, 1:]
        # Keep continuous ground quads strictly below road deck and in front of mountain portal mouths
        # so approach terrain never breaks into detached floor-cap squares with blue ocean cracks.
        if is_fine and portal_guards and np.any(c_cut):
            cand_kz, cand_kx = np.nonzero(c_cut & c_land)
            for qz, qx in zip(cand_kz, cand_kx):
                mx = float(0.5 * (xx[qz, qx] + xx[qz + 1, qx + 1]))
                mz = float(0.5 * (zz[qz, qx] + zz[qz + 1, qx + 1]))
                best_d = 999.0
                best_pg = None
                for pg in portal_guards:
                    dd = math.hypot(mx - pg["px"], mz - pg["pz"])
                    if dd < best_d:
                        best_d = dd
                        best_pg = pg
                if best_pg is None or best_d > 68.0:
                    continue
                corners_x = (xx[qz, qx], xx[qz, qx + 1], xx[qz + 1, qx + 1], xx[qz + 1, qx])
                corners_z = (zz[qz, qx], zz[qz, qx + 1], zz[qz + 1, qx + 1], zz[qz + 1, qx])
                corners_y = (yy[qz, qx], yy[qz, qx + 1], yy[qz + 1, qx + 1], yy[qz + 1, qx])
                max_along = max(
                    float((cx_v - best_pg["px"]) * best_pg["ifx"] + (cz_v - best_pg["pz"]) * best_pg["ifz"])
                    for cx_v, cz_v in zip(corners_x, corners_z)
                )
                if max_along <= 1.0 and float(max(corners_y)) <= best_pg["deck_y"] - 0.15:
                    c_cut[qz, qx] = False
        keep &= ~c_cut

    if not np.any(keep):
        return (
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 3), dtype=np.float32),
            np.zeros((0, 4), dtype=np.uint8),
            np.zeros((0,), dtype=np.uint32),
        )

    # Compute smooth heightfield normals on full grid
    dx = float(xs[1] - xs[0])
    dz = float(zs[1] - zs[0])
    dy_dx = np.gradient(yy, dx, axis=1)
    dy_dz = np.gradient(yy, dz, axis=0)
    nx_arr = -dy_dx
    ny_arr = np.ones_like(yy)
    nz_arr = -dy_dz
    nlen = np.maximum(np.sqrt(nx_arr * nx_arr + ny_arr * ny_arr + nz_arr * nz_arr), 1e-6)
    nx_arr /= nlen
    ny_arr /= nlen
    nz_arr /= nlen

    # Landuse RGBA vertex weights for xiamen_terrain.gdshader:
    # R = grass_coastal, G = grass_hill (slopes & high elevation), B = grass_park, A = sand
    slope = 1.0 - ny_arr
    elev_w = np.clip((yy - 14.0) / 68.0, 0.0, 1.0)
    hill_w = np.clip(np.maximum(elev_w, slope * 4.2), 0.0, 1.0)
    # Near coastline edges without high cliffs, blend sandy shore
    shore_w = np.where(land & (~is_inner) & (yy < 6.5), 0.72, 0.0).astype(np.float32)
    sand_w = np.maximum(beach.astype(np.float32), shore_w)
    park_w = np.where(park, 0.92, 0.0).astype(np.float32) * (1.0 - sand_w)
    hill_w = hill_w * (1.0 - sand_w * 0.85)
    coastal_w = np.clip(1.0 - np.maximum(hill_w, np.maximum(park_w, sand_w)), 0.0, 1.0)
    # Normalize weights so R+G+B+A = 255
    wsum = np.maximum(coastal_w + hill_w + park_w + sand_w, 1e-5)
    col_r = np.clip(coastal_w / wsum * 255.0, 0, 255).astype(np.uint8)
    col_g = np.clip(hill_w / wsum * 255.0, 0, 255).astype(np.uint8)
    col_b = np.clip(park_w / wsum * 255.0, 0, 255).astype(np.uint8)
    col_a = np.clip(sand_w / wsum * 255.0, 0, 255).astype(np.uint8)

    # Compact active vertices
    used_v = np.zeros((nz, nx), dtype=bool)
    used_v[:-1, :-1] |= keep
    used_v[:-1, 1:] |= keep
    used_v[1:, :-1] |= keep
    used_v[1:, 1:] |= keep

    vid = np.full((nz, nx), -1, dtype=np.int32)
    v_coords = np.nonzero(used_v)
    num_v = len(v_coords[0])
    vid[v_coords] = np.arange(num_v, dtype=np.int32)

    positions = np.stack([xx[v_coords], yy[v_coords], zz[v_coords]], axis=1).astype(np.float32)
    normals = np.stack([nx_arr[v_coords], ny_arr[v_coords], nz_arr[v_coords]], axis=1).astype(np.float32)
    colors = np.stack([col_r[v_coords], col_g[v_coords], col_b[v_coords], col_a[v_coords]], axis=1).astype(np.uint8)

    kz, kx = np.nonzero(keep)
    i00 = vid[kz, kx]
    i10 = vid[kz, kx + 1]
    i01 = vid[kz + 1, kx]
    i11 = vid[kz + 1, kx + 1]
    # Godot clockwise winding for +Y upward normal: (p00, p10, p11) and (p00, p11, p01)
    # Check: (p11 - p00) x (p10 - p00) = (dx,0,dz) x (dx,0,0) = (0, +dx*dz, 0) -> UP!
    t1 = np.stack([i00, i10, i11], axis=1)
    t2 = np.stack([i00, i11, i01], axis=1)
    indices = np.concatenate([t1, t2], axis=0).astype(np.uint32).reshape(-1)

    # Seal EVERY mountain portal cutout boundary edge with a double-sided rocky hillside skirt
    # so zero sky holes appear above portal lintels and zero ocean slits appear beside wing walls!
    if is_fine and np.any(c_cut) and portal_guards:
        skirt_pos = []
        skirt_nrm = []
        skirt_col = []
        skirt_idx = []
        sv_off = len(positions)
        cut_kz, cut_kx = np.nonzero(keep)
        nz_q, nx_q = keep.shape

        # Precompute horizontal watertight floor/roof cap elevations for dropped mountain portal quads:
        # - Behind headwall (all corners along >= -2.5m): cap at deck_y + 12.1m (safely inside 13.6m lintel)
        # - Straddling/front of headwall (min_along < -2.5m): cap below local road deck so ocean stays sealed
        drop_kz, drop_kx = np.nonzero(c_cut & c_land)
        cap_y_map = {}
        for qz, qx in zip(drop_kz, drop_kx):
            mx = float(0.5 * (xx[qz, qx] + xx[qz + 1, qx + 1]))
            mz = float(0.5 * (zz[qz, qx] + zz[qz + 1, qx + 1]))
            best_d = 999.0
            best_pg = None
            for pg in portal_guards:
                dd = math.hypot(mx - pg["px"], mz - pg["pz"])
                if dd < best_d:
                    best_d = dd
                    best_pg = pg
            if best_pg is None or best_d > 68.0:
                continue
            corners_x = (xx[qz, qx], xx[qz, qx + 1], xx[qz + 1, qx + 1], xx[qz + 1, qx])
            corners_z = (zz[qz, qx], zz[qz, qx + 1], zz[qz + 1, qx + 1], zz[qz + 1, qx])
            min_along = min(
                float((cx_v - best_pg["px"]) * best_pg["ifx"] + (cz_v - best_pg["pz"]) * best_pg["ifz"])
                for cx_v, cz_v in zip(corners_x, corners_z)
            )
            deck_y = best_pg["deck_y"]
            if min_along >= -2.5:
                cap_y = deck_y + 12.1
            else:
                local_decks = [
                    min(seg["ay"], seg["by"]) + TRACK_Y_OFFSET
                    for seg in open_samples
                    if math.hypot(0.5 * (seg["ax"] + seg["bx"]) - mx, 0.5 * (seg["az"] + seg["bz"]) - mz) < 42.0
                ]
                ref_floor = min(local_decks) if local_decks else deck_y
                min_corner_y = float(min(yy[qz, qx], yy[qz, qx + 1], yy[qz + 1, qx + 1], yy[qz + 1, qx]))
                cap_y = min(ref_floor - 1.35, min_corner_y)
            cap_y_map[(int(qz), int(qx))] = (cap_y, best_pg)
            p00 = [float(xx[qz, qx]), cap_y, float(zz[qz, qx])]
            p10 = [float(xx[qz, qx + 1]), cap_y, float(zz[qz, qx + 1])]
            p11 = [float(xx[qz + 1, qx + 1]), cap_y, float(zz[qz + 1, qx + 1])]
            p01 = [float(xx[qz + 1, qx]), cap_y, float(zz[qz + 1, qx])]
            skirt_pos.extend([p00, p10, p11, p01])
            skirt_nrm.extend([[0.0, 1.0, 0.0]] * 4)
            skirt_col.extend([[0, 255, 0, 0]] * 4)
            skirt_idx.extend([sv_off, sv_off + 1, sv_off + 2, sv_off, sv_off + 2, sv_off + 3])
            sv_off += 4

        def add_skirt_edge(
            p0z: int, p0x: int, p1z: int, p1x: int, n_out: Tuple[float, float], drop_cell: Tuple[int, int]
        ) -> None:
            nonlocal sv_off
            ax, ay, az = float(xx[p0z, p0x]), float(yy[p0z, p0x]), float(zz[p0z, p0x])
            bx, by, bz = float(xx[p1z, p1x]), float(yy[p1z, p1x]), float(zz[p1z, p1x])
            mx, mz = 0.5 * (ax + bx), 0.5 * (az + bz)
            best_d = 999.0
            best_pg = None
            for pg in portal_guards:
                dd = math.hypot(mx - pg["px"], mz - pg["pz"])
                if dd < best_d:
                    best_d = dd
                    best_pg = pg
            if best_pg is None or best_d > 68.0:
                return
            deck_y = best_pg["deck_y"]
            rax, raz = ax - best_pg["px"], az - best_pg["pz"]
            rbx, rbz = bx - best_pg["px"], bz - best_pg["pz"]
            along_a = rax * best_pg["ifx"] + raz * best_pg["ifz"]
            along_b = rbx * best_pg["ifx"] + rbz * best_pg["ifz"]
            lat_a = -rax * best_pg["ifz"] + raz * best_pg["ifx"]
            lat_b = -rbx * best_pg["ifz"] + rbz * best_pg["ifx"]
            bore_r = float(best_pg.get("hw", TRACK_HALF_W)) + 3.5
            edge_min_lat = 0.0 if (lat_a * lat_b <= 0.0) else min(abs(lat_a), abs(lat_b))
            edge_touches_bore = edge_min_lat < bore_r
            cap_entry = cap_y_map.get(drop_cell)
            cap_floor = cap_entry[0] if (cap_entry is not None and cap_entry[0] < deck_y) else None

            def drop_y(vy: float, along: float, lat: float) -> float:
                if edge_touches_bore or abs(lat) < bore_r:
                    if along < -1.0 and max(along_a, along_b) < -1.0:
                        # Seal vertical step between approach ground and a lower floor cap (stays below road deck!)
                        if cap_floor is not None and vy <= deck_y + 0.1 and vy > cap_floor + 0.05:
                            return cap_floor - 0.15
                        return vy
                    # Behind/atop portal concrete headwall: stop safely inside concrete lintel (11.8m > 7.4m clear)
                    return min(vy, deck_y + 11.8)
                # Outside wing walls (entire edge |lat| >= bore_r): drop cleanly below road deck to seal side flanks
                target_b = deck_y - 2.6
                if cap_floor is not None:
                    target_b = min(target_b, cap_floor - 0.15)
                return min(vy, target_b)

            ay_b = drop_y(ay, along_a, lat_a)
            by_b = drop_y(by, along_b, lat_b)
            if ay - ay_b < 0.08 and by - by_b < 0.08:
                return
            nx_e, nz_e = n_out[0], n_out[1]
            skirt_pos.extend([
                [ax, ay, az], [bx, by, bz], [bx, by_b, bz], [ax, ay_b, az],
            ])
            skirt_nrm.extend([
                [nx_e, 0.28, nz_e], [nx_e, 0.28, nz_e], [nx_e, 0.28, nz_e], [nx_e, 0.28, nz_e],
            ])
            skirt_col.extend([[0, 255, 0, 0]] * 4)
            skirt_idx.extend([
                sv_off, sv_off + 1, sv_off + 2, sv_off, sv_off + 2, sv_off + 3,
                sv_off, sv_off + 2, sv_off + 1, sv_off, sv_off + 3, sv_off + 2,
            ])
            sv_off += 4

        for qz, qx in zip(cut_kz, cut_kx):
            # North neighbor (qz - 1) dropped by c_cut
            if qz > 0 and c_cut[qz - 1, qx] and not keep[qz - 1, qx]:
                add_skirt_edge(qz, qx, qz, qx + 1, (0.0, -1.0), (int(qz - 1), int(qx)))
            # South neighbor (qz + 1) dropped by c_cut
            if qz + 1 < nz_q and c_cut[qz + 1, qx] and not keep[qz + 1, qx]:
                add_skirt_edge(qz + 1, qx, qz + 1, qx + 1, (0.0, 1.0), (int(qz + 1), int(qx)))
            # West neighbor (qx - 1) dropped by c_cut
            if qx > 0 and c_cut[qz, qx - 1] and not keep[qz, qx - 1]:
                add_skirt_edge(qz, qx, qz + 1, qx, (-1.0, 0.0), (int(qz), int(qx - 1)))
            # East neighbor (qx + 1) dropped by c_cut
            if qx + 1 < nx_q and c_cut[qz, qx + 1] and not keep[qz, qx + 1]:
                add_skirt_edge(qz, qx + 1, qz + 1, qx + 1, (1.0, 0.0), (int(qz), int(qx + 1)))

        # Seal vertical steps between adjacent lower floor-cap quads (e.g. sloped approach caps)
        for (qz, qx), (cy_a, pg_a) in cap_y_map.items():
            if cy_a >= pg_a["deck_y"]:
                continue
            for dz_n, dx_n, p0, p1, n_out in (
                (0, 1, (qz, qx + 1), (qz + 1, qx + 1), (1.0, 0.0)),
                (1, 0, (qz + 1, qx), (qz + 1, qx + 1), (0.0, 1.0)),
            ):
                nb = cap_y_map.get((qz + dz_n, qx + dx_n))
                if nb is None or nb[0] >= pg_a["deck_y"]:
                    continue
                cy_b = nb[0]
                if abs(cy_a - cy_b) < 0.05:
                    continue
                y_hi, y_lo = max(cy_a, cy_b), min(cy_a, cy_b) - 0.1
                ax, az = float(xx[p0[0], p0[1]]), float(zz[p0[0], p0[1]])
                bx, bz = float(xx[p1[0], p1[1]]), float(zz[p1[0], p1[1]])
                skirt_pos.extend([[ax, y_hi, az], [bx, y_hi, bz], [bx, y_lo, bz], [ax, y_lo, az]])
                skirt_nrm.extend([[n_out[0], 0.28, n_out[1]]] * 4)
                skirt_col.extend([[0, 255, 0, 0]] * 4)
                skirt_idx.extend([
                    sv_off, sv_off + 1, sv_off + 2, sv_off, sv_off + 2, sv_off + 3,
                    sv_off, sv_off + 2, sv_off + 1, sv_off, sv_off + 3, sv_off + 2,
                ])
                sv_off += 4

        if skirt_idx:
            positions = np.concatenate([positions, np.asarray(skirt_pos, dtype=np.float32)], axis=0)
            normals = np.concatenate([normals, np.asarray(skirt_nrm, dtype=np.float32)], axis=0)
            # Re-normalize skirt normals
            sl = np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-6)
            normals = (normals / sl).astype(np.float32)
            colors = np.concatenate([colors, np.asarray(skirt_col, dtype=np.uint8)], axis=0)
            indices = np.concatenate([indices, np.asarray(skirt_idx, dtype=np.uint32)], axis=0)

    return positions, normals, colors, indices


def load_city_road_segments(excl_way_ids: set, bounds: Tuple[float, float, float, float]) -> List[dict]:
    """Load non-excluded city road segments overlapping the mountain tunnel belt to keep them unburied."""
    if not MANIFEST_JSON.exists():
        return []
    manifest = json.loads(MANIFEST_JSON.read_text(encoding="utf-8"))
    bx0, bx1, bz0, bz1 = bounds
    segs: List[dict] = []
    for ch in manifest.get("chunks", []):
        cx, cz = int(ch["cx"]), int(ch["cz"])
        # A road is stored only once, in its first cell, and can reach the next one.
        if ((cx + 2) * 500.0 < bx0 or (cx - 1) * 500.0 > bx1 or
                (cz + 2) * 500.0 < bz0 or (cz - 1) * 500.0 > bz1):
            continue
        cf = OUT_DIR / "chunks" / Path(ch["file"]).name
        if not cf.exists():
            continue
        cd = json.loads(cf.read_text(encoding="utf-8"))
        for r in cd.get("roads", []):
            rid = int(r.get("way_id", r["id"]))
            if rid in excl_way_ids or r.get("tunnel"):
                continue
            pts = r.get("pts", [])
            for k in range(len(pts) - 1):
                ax, az = float(pts[k][0]), float(pts[k][1])
                bx, bz = float(pts[k + 1][0]), float(pts[k + 1][1])
                if max(ax, bx) < bx0 or min(ax, bx) > bx1 or max(az, bz) < bz0 or min(az, bz) > bz1:
                    continue
                segs.append({"ax": ax, "az": az, "bx": bx, "bz": bz})
    return segs


def main() -> int:
    hmap = HeightSampler(HMAP_BIN, HMAP_META)
    dem_z14 = DemZ14Sampler(DEM_Z14_NPY, DEM_Z14_META)
    print(f"DEM z=14 loaded: available={dem_z14.available}" + (f" ({dem_z14.w}x{dem_z14.h})" if dem_z14.available else ""))
    overview = json.loads(OVERVIEW_JSON.read_text(encoding="utf-8"))
    track = json.loads(TRACK_JSON.read_text(encoding="utf-8"))
    samples = track["samples"]
    tunnels = track["tunnels"]
    excl_way_ids = {int(w) for w in track.get("excluded_way_ids", [])}

    meta = hmap.meta
    min_x, max_x = float(meta["min_x"]), float(meta["max_x"])
    min_z, max_z = float(meta["min_z"]), float(meta["max_z"])

    # High-res 2D mask lookup (2048x2048 -> ~8.5m precision!)
    MW, MH = 2048, 2048
    island_poly = overview["island_polygon"]
    islet_polys = [isl["pts"] for isl in overview.get("islets", []) if len(isl.get("pts", [])) >= 3]
    park_polys = [pk["pts"] for pk in overview.get("parks", []) if len(pk.get("pts", [])) >= 3]
    beach_polys = [bc["pts"] for bc in overview.get("beaches", []) if len(bc.get("pts", [])) >= 3]

    land_m = rasterize_polys_bounds([island_poly] + islet_polys, min_x, max_x, min_z, max_z, MW, MH)
    park_m = rasterize_polys_bounds(park_polys, min_x, max_x, min_z, max_z, MW, MH)
    beach_m = rasterize_polys_bounds(beach_polys, min_x, max_x, min_z, max_z, MW, MH)

    def make_sampler(mask: np.ndarray):
        def fn(xx: np.ndarray, zz: np.ndarray) -> np.ndarray:
            ix = np.clip(np.round((xx - min_x) / (max_x - min_x) * (MW - 1)).astype(np.int32), 0, MW - 1)
            iz = np.clip(np.round((zz - min_z) / (max_z - min_z) * (MH - 1)).astype(np.int32), 0, MH - 1)
            return mask[iz, ix]
        return fn

    land_fn = make_sampler(land_m)
    park_fn = make_sampler(park_m)
    beach_fn = make_sampler(beach_m)

    # Collect open/bridge road segments, full mountain tunnel segments (for z=14 ridge uplift),
    # portal half-space guards (so open approach roads never recess terrain behind a portal headwall),
    # and covered vault segments (starting >= 1 sample inside mouth with organic portal backing).
    open_segs: List[dict] = []
    covered_segs: List[dict] = []
    all_tunnel_segs: List[dict] = []
    portal_guards: List[dict] = []
    m_tunnels = [t for t in tunnels if t["tunnel_kind"] == "mountain"]

    for t in m_tunnels:
        i0, i1 = int(t["start_idx"]), int(t["end_idx"])
        # Entry portal: inward direction is +f
        s0 = samples[i0]
        portal_guards.append({
            "px": float(s0["x"]), "pz": float(s0["z"]),
            "ifx": float(s0["fx"]), "ifz": float(s0["fz"]),
            "deck_y": float(s0["y"]) + TRACK_Y_OFFSET,
            "hw": float(s0.get("hw", TRACK_HALF_W)),
        })
        # Exit portal: inward direction is -f
        s1 = samples[i1]
        portal_guards.append({
            "px": float(s1["x"]), "pz": float(s1["z"]),
            "ifx": -float(s1["fx"]), "ifz": -float(s1["fz"]),
            "deck_y": float(s1["y"]) + TRACK_Y_OFFSET,
            "hw": float(s1.get("hw", TRACK_HALF_W)),
        })
        for k in range(i0, i1):
            a, b = samples[k], samples[k + 1]
            all_tunnel_segs.append({
                "ax": float(a["x"]), "az": float(a["z"]),
                "bx": float(b["x"]), "bz": float(b["z"]),
            })
            # Inside vault cover starts >= 1 sample (6m) past mouth; rise gently above portal lintel
            # (13.9m -> 19.6m at 24..42m in) so even straight-on driver sightlines see green mountain
            # resting flush atop every concrete portal headwall, blending into the real z=14 ridge!
            d_in = min(float(a["s"]) - float(s0["s"]), float(s1["s"]) - float(a["s"]))
            if d_in >= 5.0:
                if d_in < 12.0:
                    cover_h = (TUNNEL_CLEAR_H + 2.6) + (PORTAL_BEAM_TOP_H + 1.0 - (TUNNEL_CLEAR_H + 2.6)) * ((d_in - 5.0) / 7.0)
                elif d_in < 24.0:
                    cover_h = (PORTAL_BEAM_TOP_H + 1.0) + 5.2 * ((d_in - 12.0) / 12.0)
                elif d_in < 44.0:
                    cover_h = PORTAL_BEAM_TOP_H + 6.2
                elif d_in < 68.0:
                    cover_h = (PORTAL_BEAM_TOP_H + 6.2) + ((TUNNEL_CLEAR_H + 2.4) - (PORTAL_BEAM_TOP_H + 6.2)) * ((d_in - 44.0) / 24.0)
                else:
                    cover_h = TUNNEL_CLEAR_H + 2.4
                covered_segs.append({
                    "ax": float(a["x"]), "az": float(a["z"]), "ay": float(a["y"]),
                    "bx": float(b["x"]), "bz": float(b["z"]), "by": float(b["y"]),
                    "half_w": max(float(a.get("hw", TRACK_HALF_W)), float(b.get("hw", TRACK_HALF_W))),
                    "cover_h": float(cover_h),
                })

    for i in range(len(samples) - 1):
        a, b = samples[i], samples[i + 1]
        if a["kind"] in ("open", "bridge"):
            open_segs.append({
                "ax": float(a["x"]), "az": float(a["z"]), "ay": float(a["y"]),
                "bx": float(b["x"]), "bz": float(b["z"]), "by": float(b["y"]),
                "half_w": max(float(a.get("hw", TRACK_HALF_W)), float(b.get("hw", TRACK_HALF_W))),
            })

    # Load city roads inside bounding box of all mountain tunnels (+650m margin)
    if m_tunnels:
        txs = [float(samples[k]["x"]) for t in m_tunnels for k in range(int(t["start_idx"]), int(t["end_idx"]) + 1)]
        tzs = [float(samples[k]["z"]) for t in m_tunnels for k in range(int(t["start_idx"]), int(t["end_idx"]) + 1)]
        city_bounds = (min(txs) - 650.0, max(txs) + 650.0, min(tzs) - 650.0, max(tzs) + 650.0)
        city_road_segs = load_city_road_segments(excl_way_ids, city_bounds)
        print(f"Loaded {len(city_road_segs)} city road guard segments near southern tunnel ridges")
    else:
        city_road_segs = []

    # Load all 15 shared 8-stage corridors so Free Roam terrain aligns 100% cleanly beneath every stage:
    # 1) Protect mountain stage roads (M1..M4, F2..F3) from 1:1 dem_z14 tunnel-ridge uplift (zero buried roads!)
    # 2) Add crisp 12m fine terrain patches along steep mountain switchbacks for clean roadbed molding!
    stage_open_segs: List[dict] = []
    stage_hill_rects: List[Tuple[float, float, float, float]] = []
    if not STAGE_NET_JSON.exists():
        raise FileNotFoundError("Rebuild the stage network before baking terrain")
    else:
        snet = json.loads(STAGE_NET_JSON.read_text(encoding="utf-8"))
        # Include every stage's exact smoothed spline (captures joint seams & runoff ends cleanly)
        for st_obj in snet.get("stages", []):
            pts_s = st_obj.get("pts", [])
            hw_s = float(st_obj.get("width_m", 13.0)) * 0.5
            for k in range(len(pts_s) - 1):
                pa, pb = pts_s[k], pts_s[k + 1]
                br_a = int(pa[3]) if len(pa) > 3 else 0
                br_b = int(pb[3]) if len(pb) > 3 else 0
                if br_a == 1 and br_b == 1:
                    continue
                hw_a = float(pa[5]) if len(pa) >= 6 else hw_s
                hw_b = float(pb[5]) if len(pb) >= 6 else hw_s
                stage_open_segs.append({
                    "ax": float(pa[0]), "az": float(pa[2]), "ay": float(pa[1]),
                    "bx": float(pb[0]), "bz": float(pb[2]), "by": float(pb[1]),
                    "half_w": max(hw_a, hw_b),
                })
        for se in snet.get("shared_edges", []):
            pts_e = se.get("pts", [])
            hw_e = float(se.get("width_m", 13.0)) * 0.5
            rkind_e = str(se.get("road_kind", "city"))
            eid_e = str(se.get("id", ""))
            hx_list: List[float] = []
            hz_list: List[float] = []
            for k in range(len(pts_e) - 1):
                pa, pb = pts_e[k], pts_e[k + 1]
                br_a = int(pa[3]) if len(pa) > 3 else 0
                br_b = int(pb[3]) if len(pb) > 3 else 0
                if br_a == 1 and br_b == 1:
                    continue
                city_road_segs.append({
                    "ax": float(pa[0]), "az": float(pa[2]),
                    "bx": float(pb[0]), "bz": float(pb[2]),
                })
                if rkind_e in ("touge", "foothill") or eid_e in ("S4", "S6"):
                    hx_list.append(float(pa[0]))
                    hz_list.append(float(pa[2]))
            # Tile fine 12m patches along steep mountain edges in compact ~360m boxes (keeps mesh lean!)
            if hx_list:
                pad_s = 36.0
                stride = 24  # ~120m chunks along spline -> tight corridor envelope, zero wasted flat boxes
                for s_i in range(0, len(hx_list), stride):
                    sub_x = hx_list[s_i : s_i + stride + 1]
                    sub_z = hz_list[s_i : s_i + stride + 1]
                    rx0 = math.floor((min(sub_x) - pad_s) / COARSE_CELL) * COARSE_CELL
                    rx1 = math.ceil((max(sub_x) + pad_s) / COARSE_CELL) * COARSE_CELL
                    rz0 = math.floor((min(sub_z) - pad_s) / COARSE_CELL) * COARSE_CELL
                    rz1 = math.ceil((max(sub_z) + pad_s) / COARSE_CELL) * COARSE_CELL
                    stage_hill_rects.append((rx0, rx1, rz0, rz1))
        print(f"Loaded {len(stage_open_segs)} stage road segments + {len(stage_hill_rects)} mountain fine patch tiles")

    # Build exact segment-distance cutout corridors & fine 12m patch bounds for:
    # 1) Both portal mouths of every mountain tunnel (narrow slot just behind 5.5m headwall!)
    # 2) FULL length + flanks of all mountain tunnels (crisp 12m ridge geometry matching z=14 DEM!)
    # 3) Entire open-air descending & ascending ramps of Qianpu underpass!
    cutout_segs: List[dict] = []
    fine_rects: List[Tuple[float, float, float, float]] = []

    def add_cutout_range(i0: int, i1: int, pad_extra: float) -> None:
        a_i = max(0, i0)
        b_i = min(len(samples) - 1, i1)
        for k in range(a_i, b_i):
            a, b = samples[k], samples[k + 1]
            hw_seg = max(float(a.get("hw", TRACK_HALF_W)), float(b.get("hw", TRACK_HALF_W)))
            cutout_segs.append({
                "ax": float(a["x"]), "az": float(a["z"]),
                "bx": float(b["x"]), "bz": float(b["z"]),
                "half_w": hw_seg + pad_extra,
            })

    def add_patch_for_range(i0: int, i1: int, pad: float = 44.0) -> None:
        xs_r = [float(samples[k]["x"]) for k in range(max(0, i0), min(len(samples), i1 + 1))]
        zs_r = [float(samples[k]["z"]) for k in range(max(0, i0), min(len(samples), i1 + 1))]
        rx0 = math.floor((min(xs_r) - pad) / COARSE_CELL) * COARSE_CELL
        rx1 = math.ceil((max(xs_r) + pad) / COARSE_CELL) * COARSE_CELL
        rz0 = math.floor((min(zs_r) - pad) / COARSE_CELL) * COARSE_CELL
        rz1 = math.ceil((max(zs_r) + pad) / COARSE_CELL) * COARSE_CELL
        fine_rects.append((rx0, rx1, rz0, rz1))

    for t in tunnels:
        if t["tunnel_kind"] == "underpass":
            ri0 = int(t["ramp_start_idx"])
            ci0 = int(t["covered_start_idx"])
            ci1 = int(t["covered_end_idx"])
            ri1 = int(t["ramp_end_idx"])
            add_cutout_range(ri0 - 1, ci0 + 1, 2.4)
            add_cutout_range(ci1 - 1, ri1 + 1, 2.4)
            add_patch_for_range(ri0 - 1, ci0 + 1, pad=44.0)
            add_patch_for_range(ci1 - 1, ri1 + 1, pad=44.0)
        else:
            i0 = int(t["start_idx"])
            i1 = int(t["end_idx"])
            # Cut ONLY the tight mouth slice right at the portal headwall (NOT 24m out onto the approach bridge!),
            # eliminating blue ocean slits beside approach roads while our rock-cut skirt seals behind the lintel.
            add_cutout_range(max(0, i0 - 1), min(i1, i0 + 1), 1.4)
            add_cutout_range(max(i0, i1 - 1), min(len(samples) - 1, i1 + 1), 1.4)
            # Full-length crisp 12m patch covering the entire mountain tunnel & ridge flank
            add_patch_for_range(i0 - 6, i1 + 6, pad=126.0)

    # Also handle tight saddle gaps (<100m, e.g. Jinshanzhai -> Moxinshan 48m viaduct):
    # cut only the narrow roadway corridor and let the rock-cut canyon skirts wall both sides cleanly!
    for idx in range(len(m_tunnels) - 1):
        ta, tb = m_tunnels[idx], m_tunnels[idx + 1]
        if 0.0 < float(tb["start_s"]) - float(ta["end_s"]) < 100.0:
            g0, g1 = int(ta["end_idx"]), int(tb["start_idx"])
            add_cutout_range(g0, g1, 2.0)
            add_patch_for_range(g0 - 3, g1 + 3, pad=72.0)

    # Include mountain stage fine patches in the 12m watertight patch set (snaps to exact 60m coarse grid!)
    fine_rects.extend(stage_hill_rects)

    # Union in coarse cell space. Never fill a bounding box around a whole mountain.
    cx0 = math.floor(min_x / COARSE_CELL) * COARSE_CELL
    cx1 = math.ceil(max_x / COARSE_CELL) * COARSE_CELL
    cz0 = math.floor(min_z / COARSE_CELL) * COARSE_CELL
    cz1 = math.ceil(max_z / COARSE_CELL) * COARSE_CELL
    c_xs = np.arange(cx0, cx1 + 1.0, COARSE_CELL, dtype=np.float32)
    c_zs = np.arange(cz0, cz1 + 1.0, COARSE_CELL, dtype=np.float32)

    all_pos = []
    all_nrm = []
    all_col = []
    all_idx = []
    v_offset = 0

    def append_part(pos, nrm, col, idx):
        nonlocal v_offset
        if len(idx) == 0:
            return
        all_pos.append(pos)
        all_nrm.append(nrm)
        all_col.append(col)
        all_idx.append(idx + v_offset)
        v_offset += len(pos)

    fine_cells = np.zeros((len(c_zs) - 1, len(c_xs) - 1), dtype=bool)
    for x0, x1, z0, z1 in fine_rects:
        i0, i1 = np.searchsorted(c_xs, [x0, x1])
        j0, j1 = np.searchsorted(c_zs, [z0, z1])
        fine_cells[j0:j1, i0:i1] = True
    coarse_y = np.empty((len(c_zs), len(c_xs)), dtype=np.float32)
    streets = []
    # Free Roam lowers overlapping side streets under the stage deck.
    # Match the actual timed splines and reserve room for the lowered
    # collision surface as well, including the transition out of a junction.
    with (OUT_DIR / "xiamen_drive_area.bin").open("rb") as deck:
        magic, size = struct.unpack("<4sI", deck.read(8))
        if magic != b"XDA3":
            raise ValueError("Rebuild the XDA3 drive area before baking terrain")
        joins = {}
        for x, z, y, radius, way_id in json.loads(deck.read(size))["roam_openings"]:
            joins.setdefault(way_id, []).append((x, z, y))
    timed = np.array([(p[0], p[2], p[1], p[5]) for stage in snet["stages"]
                      for p in stage["pts"][stage["start_idx"]:stage["finish_idx"] + 1]])
    stage_index = sh.STRtree(sh.points(timed[:, :2]))
    bores, galleries = [], []
    for entry in json.loads(MANIFEST_JSON.read_text())["chunks"]:
        chunk = json.loads((OUT_DIR / "chunks" / Path(entry["file"]).name).read_text())
        for strip in chunk.get("medians", []):
            p = np.asarray(strip["sections"])[:, 1:].reshape(-1, 2, 3)
            if strip["tunnel"]:
                galleries.append(p)
            elif not strip["bridge"] or strip["ids"][0] == 177694985:
                streets.extend(p.mean(axis=1))
        for road in chunk["roads"]:
            if road.get("tunnel"):
                bores.append(road)
                continue
            if road.get("way_id", road["id"]) in excl_way_ids or road.get("stage_network"):
                continue
            pts = np.array(road["pts"])
            if road.get("preserve_y"):
                # Engineered ramps retain their own level under a flyover.
                # Clear both shoulders on the bank as well as the centre.
                if "merge" in road or ("shared_left" in road and (not road["bridge"] or road["id"] in (177694982, 177694985))):
                    tangent = np.gradient(pts, axis=0)
                    normal = tangent[:, ::-1] * [-1, 1] / np.linalg.norm(tangent, axis=1)[:, None]
                    for side in (-0.5, 0, 0.5):
                        edge = pts + normal * side * road["width"]
                        streets.extend(np.column_stack((edge, road["ys"])))
                continue
            near = timed[stage_index.nearest(sh.points(pts))]
            overlap = np.linalg.norm(near[:, :2] - pts, axis=1) < near[:, 3] + road["width"] * 0.5 + 3.5
            # 0.90 m deck clearance and up to 0.27 m of per-way height offset.
            heights = np.where(overlap, np.minimum(road["ys"], near[:, 2] + TRACK_Y_OFFSET - 1.17), road["ys"])
            # Mirror the 9..32 m blend at open junctions. Take the lower
            # surface so closed-race scenery is also clear of the ground.
            for x, z, y in joins.get(road.get("way_id", road["id"]), ()):
                t = np.clip((np.linalg.norm(pts - [x, z], axis=1) - 9.0) / 23.0, 0.0, 1.0)
                t = t * t * (3.0 - 2.0 * t)
                heights = np.minimum(heights, (y - 0.31) * (1.0 - t) + heights * t)
            # Probe the interpolated asphalt between samples as well. A road
            # crossing a coarse triangle edge can be buried even at a clear pair of ends.
            for i, ((x, z), y) in enumerate(zip(road["pts"], heights)):
                if not (cx0 < x < cx1 and cz0 < z < cz1):
                    continue
                streets.append((x, z, y))
                if i:
                    a, b = road["pts"][i - 1]
                    if cx0 < a < cx1 and cz0 < b < cz1:
                        for t in (0.25, 0.5, 0.75):
                            streets.append((x + t * (a - x), z + t * (b - z),
                                            y + t * (heights[i - 1] - y)))
    common = dict(hmap=hmap, dem_z14=dem_z14, land_mask_fn=land_fn, park_mask_fn=park_fn,
                  beach_mask_fn=beach_fn, open_samples=open_segs, covered_samples=covered_segs,
                  all_tunnel_segs=all_tunnel_segs, city_road_segs=city_road_segs,
                  portal_guards=portal_guards, stage_open_segs=stage_open_segs)
    append_part(*build_grid_surface(c_xs, c_zs, cutout_polys=[], fine_cells=fine_cells,
                                   coarse_y=coarse_y, streets=np.asarray(streets), **common))

    # Evaluate the southern relief once and compact just the marked cells.
    rows, cols = np.nonzero(fine_cells)
    lo, hi = rows.min(), rows.max() + 1
    left, right = cols.min(), cols.max() + 1
    f_xs = np.arange(c_xs[left], c_xs[right] + 1, FINE_CELL, dtype=np.float32)
    f_zs = np.arange(c_zs[lo], c_zs[hi] + 1, FINE_CELL, dtype=np.float32)
    # A runoff may pass a higher hairpin. Nearest-spline sculpting alone
    # can select the wrong branch at a triangle corner. Check both ends and
    # the midpoint of every non-bridge segment on the actual fine grid.
    roadbed = np.array([(seg["ax"] + t * (seg["bx"] - seg["ax"]),
                         seg["az"] + t * (seg["bz"] - seg["az"]),
                         seg["ay"] + t * (seg["by"] - seg["ay"]))
                        for seg in stage_open_segs for t in (0.0, 0.5, 1.0)])
    # Southern neighbourhoods use the fine surface too. Protect city
    # streets here as well as on the coarse grid, keeping tunnel cuts.
    roadbed = np.vstack((roadbed, np.asarray(streets)))
    within = ((roadbed[:, 0] > f_xs[0]) & (roadbed[:, 0] < f_xs[-1]) &
              (roadbed[:, 1] > f_zs[0]) & (roadbed[:, 1] < f_zs[-1]))
    append_part(*build_grid_surface(f_xs, f_zs, cutout_polys=cutout_segs, is_fine=True,
                                   streets=roadbed[within],
                                   fine_cells=fine_cells[lo:hi, left:right],
                                   coarse_y=coarse_y[lo:hi + 1, left:right + 1], **common))

    pos_all = np.concatenate(all_pos, axis=0).astype(np.float32)
    nrm_all = np.concatenate(all_nrm, axis=0).astype(np.float32)
    col_all = np.concatenate(all_col, axis=0).astype(np.uint8)
    idx_all = np.concatenate(all_idx, axis=0).astype(np.uint32)

    if bores:
        from city_tunnels import cut_terrain
        pos_all, nrm_all, col_all, idx_all = cut_terrain(bores, galleries, pos_all, nrm_all, col_all, idx_all)

    # Binary layout: magic "XMTR", version u32=1, num_verts u32, num_indices u32,
    # followed by positions (3*f32*V), normals (3*f32*V), colors (4*u8*V), indices (u32*I).
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    with open(TERRAIN_BIN, "wb") as f:
        f.write(b"XMTR")
        f.write(struct.pack("<III", 1, len(pos_all), len(idx_all)))
        f.write(pos_all.tobytes())
        f.write(nrm_all.tobytes())
        f.write(col_all.tobytes())
        f.write(idx_all.tobytes())

    print(
        f"Saved {TERRAIN_BIN} ({TERRAIN_BIN.stat().st_size / 1048576:.2f} MB): "
        f"{len(pos_all)} verts, {len(idx_all) // 3} tris, {fine_cells.sum()} refined cells"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
