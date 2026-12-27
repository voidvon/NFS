#!/usr/bin/env python3
"""Process raw Xiamen Island OSM JSONs into 1:2 compressed, 500m-chunked Godot datasets."""

from __future__ import annotations

import argparse
import json
import math
import shutil
from collections import Counter, defaultdict
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import numpy as np
from PIL import Image, ImageDraw

REPO_ROOT = Path(__file__).resolve().parents[2]
RAW_DIR = REPO_ROOT / "tools" / "xiamen" / "raw"
OUT_DIR = REPO_ROOT / "resources" / "xiamen"
CHUNKS_DIR = OUT_DIR / "chunks"
PREVIEW_PNG = REPO_ROOT / "tools" / "xiamen" / "xiamen_1to2_preview.png"

WORLD_SCALE = 0.5  # 1:2 compression
CHUNK_SIZE = 500.0  # meters per streaming chunk
SIMPLIFY_EPS_ROAD = 1.8  # meters (in 1:2 world space)
SIMPLIFY_EPS_COAST = 3.0
SIMPLIFY_EPS_POLY = 2.0
HMAP_BIN = OUT_DIR / "xiamen_heightmap.bin"
HMAP_META = OUT_DIR / "xiamen_heightmap.json"


class HeightSampler:
    def __init__(self, bin_path: Path, meta_path: Path) -> None:
        self.enabled = bin_path.exists() and meta_path.exists()
        if not self.enabled:
            return
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        self.w = int(meta["width"])
        self.h = int(meta["height"])
        self.min_x = float(meta["min_x"])
        self.max_x = float(meta["max_x"])
        self.min_z = float(meta["min_z"])
        self.max_z = float(meta["max_z"])
        self.grid = np.fromfile(bin_path, dtype=np.float32).reshape((self.h, self.w))

    def sample(self, x: float, zc: float) -> float:
        if not self.enabled:
            return 0.0
        fx = max(0.0, min(self.w - 1.001, (x - self.min_x) / (self.max_x - self.min_x) * (self.w - 1)))
        fz = max(0.0, min(self.h - 1.001, (zc - self.min_z) / (self.max_z - self.min_z) * (self.h - 1)))
        ix, iz = int(fx), int(fz)
        tx, tz = fx - ix, fz - iz
        v00 = self.grid[iz, ix]
        v10 = self.grid[iz, ix + 1]
        v01 = self.grid[iz + 1, ix]
        v11 = self.grid[iz + 1, ix + 1]
        return float((v00 * (1.0 - tx) + v10 * tx) * (1.0 - tz) + (v01 * (1.0 - tx) + v11 * tx) * tz)


# Raw OSM way IDs at Yanwu Interchange, Chenggong Interchange, and fragmented coastal
# Yanwu Bridge stubs replaced by complete, elevation-engineered multi-level coastal viaducts.
REPLACED_COASTAL_INTERCHANGE_WAYS = {
    # Yanwu Interchange (演武互通立交, right SE of Twin Towers)
    127162291, 127162298, 127162366, 127162378, 127162575,
    662747831, 1178645234, 1178645235, 1178645236, 1178645237,
    # Chenggong Interchange (成功大道互通立交, NW of Twin Towers, sea flyovers + land ramps)
    127162544, 177861882, 177861904, 127162285, 177861933, 177861912,
    106281064, 127162577,
    # Fragmented Yanwu Bridge coastal stubs replaced by continuous stage-clipped backdrop deck
    127162581, 1551188285, 177861871,
    # Wenping Interchange (文屏立交) Chenggong Ave valley viaducts & upper ramp crossing over Wenping Rd
    128159894, 177694982, 177694945,
    127162583, 177694985, 177695012,
    127162269, 177694989,
}


def _smoothstep01(t: float) -> float:
    t = max(0.0, min(1.0, t))
    return t * t * (3.0 - 2.0 * t)


def _catmull_rom_resample(ctrl_pts: List[Tuple[float, float]], step: float = 5.0) -> np.ndarray:
    pts = np.asarray(ctrl_pts, dtype=np.float64)
    if len(pts) < 2:
        return pts
    p0 = 2.0 * pts[0] - pts[1]
    pN = 2.0 * pts[-1] - pts[-2]
    ext = np.vstack([p0, pts, pN])
    dense = []
    for i in range(1, len(ext) - 2):
        P0, P1, P2, P3 = ext[i - 1], ext[i], ext[i + 1], ext[i + 2]
        seg_len = math.hypot(P2[0] - P1[0], P2[1] - P1[1])
        sub = max(4, int(math.ceil(seg_len / 1.5)))
        for k in range(sub):
            t = k / sub
            t2, t3 = t * t, t * t * t
            pt = 0.5 * (
                (2.0 * P1)
                + (-P0 + P2) * t
                + (2.0 * P0 - 5.0 * P1 + 4.0 * P2 - P3) * t2
                + (-P0 + 3.0 * P1 - 3.0 * P2 + P3) * t3
            )
            dense.append(pt)
    dense.append(pts[-1])
    arr = np.asarray(dense, dtype=np.float64)
    segs = np.hypot(np.diff(arr[:, 0]), np.diff(arr[:, 1]))
    cum = np.concatenate([[0.0], np.cumsum(segs)])
    total = float(cum[-1])
    n_steps = max(2, int(round(total / step)))
    grid = np.linspace(0.0, total, n_steps + 1)
    return np.column_stack([np.interp(grid, cum, arr[:, 0]), np.interp(grid, cum, arr[:, 1])])


def build_yanwu_coastal_interchanges(track_samples: List[dict], hmap: HeightSampler) -> List[dict]:
    """Build complete, real-world-aligned 3D bridge ramps for Yanwu Interchange (演武互通立交)
    and Chenggong Interchange (成功大道互通立交) along Yanwu Bridge:
      - Yanwu Interchange: elevated HuandaoMainTrack (y=7.6m) passes cleanly over the twin
        Yanwu Rd sea-loop ramps (y=1.9m, 3.5m above sea level -1.6m, 4.6m below upper girder);
        the iconic sea trumpet loop climbs cleanly beside the viaduct and merges straight into
        HuandaoMainTrack's SE straight, while the outer diverge & both land-side ramps also
        connect flush into the mainline.
      - Chenggong Interchange: restores the dropped coastal merge/diverge wings (127162544 &
        177861912) and arches both flyovers cleanly over Yanwu Bridge (y=9.4m and y=13.6m).
    """
    if not track_samples:
        return []
    s_arr = np.array([float(s["s"]) for s in track_samples], dtype=np.float64)
    xy_arr = np.array([[float(s["x"]), float(s["z"])] for s in track_samples], dtype=np.float64)
    y_arr = np.array([float(s["y"]) for s in track_samples], dtype=np.float64)
    rx_arr = np.array([[float(s["rx"]), float(s["rz"])] for s in track_samples], dtype=np.float64)

    def track_pt(s_val: float, lat: float = 0.0) -> Tuple[float, float]:
        x = float(np.interp(s_val, s_arr, xy_arr[:, 0]))
        z = float(np.interp(s_val, s_arr, xy_arr[:, 1]))
        rx = float(np.interp(s_val, s_arr, rx_arr[:, 0]))
        rz = float(np.interp(s_val, s_arr, rx_arr[:, 1]))
        l = math.hypot(rx, rz) or 1.0
        return (x + rx / l * lat, z + rz / l * lat)

    def track_y(s_val: float) -> float:
        return float(np.interp(s_val, s_arr, y_arr))

    def nearest_s_lat(x: float, z: float) -> Tuple[float, float, float]:
        d2 = (xy_arr[:, 0] - x) ** 2 + (xy_arr[:, 1] - z) ** 2
        idx = int(np.argmin(d2))
        dx, dz = x - float(xy_arr[idx, 0]), z - float(xy_arr[idx, 1])
        rx, rz = float(rx_arr[idx, 0]), float(rx_arr[idx, 1])
        l = math.hypot(rx, rz) or 1.0
        lat = (dx * rx + dz * rz) / l
        return float(s_arr[idx]), lat, float(y_arr[idx])

    def merge_target_y(x: float, z: float) -> float:
        # Keep ramp asphalt safely below mainline deck across the full curb footprint (|lat| <= 13m)
        # so tilted quad edges on the 4.5% Yanwu Bridge uphill grade never poke through the lane.
        _s, lat, ty = nearest_s_lat(x, z)
        t = _smoothstep01((abs(lat) - 12.5) / 6.0)
        return ty - 0.22 + 0.16 * t

    def smooth_ys(ys_raw: np.ndarray, iters: int = 10) -> np.ndarray:
        ys = ys_raw.copy()
        for _ in range(iters):
            nxt = ys.copy()
            nxt[1:-1] = 0.25 * ys[:-2] + 0.50 * ys[1:-1] + 0.25 * ys[2:]
            ys = nxt
        return ys

    def make_ramp(
        rid: int,
        name: str,
        ctrl: List[Tuple[float, float]],
        width: float,
        elev_fn,
        step: float = 5.0,
        smooth_iters: int = 10,
    ) -> dict:
        xy = _catmull_rom_resample(ctrl, step=step)
        segs = np.hypot(np.diff(xy[:, 0]), np.diff(xy[:, 1]))
        arc = np.concatenate([[0.0], np.cumsum(segs)])
        tot = float(arc[-1])
        ys_raw = np.array(
            [elev_fn(float(arc[i]), tot, float(xy[i, 0]), float(xy[i, 1])) for i in range(len(xy))],
            dtype=np.float64,
        )
        ys = smooth_ys(ys_raw, iters=smooth_iters)
        # Hard-cap any at-grade vertex inside the mainline corridor below mainline deck so
        # Laplacian smoothing across concave sag curves never lifts ramp asphalt through the road.
        for i in range(len(xy)):
            _sv, lat_v, ty_v = nearest_s_lat(float(xy[i, 0]), float(xy[i, 1]))
            if abs(lat_v) < 16.5 and abs(float(ys[i]) - ty_v) < 2.2:
                ys[i] = min(float(ys[i]), merge_target_y(float(xy[i, 0]), float(xy[i, 1])))
        return {
            "id": rid,
            "name": name,
            "class": "trunk_link",
            "width": width,
            "elevation": round(float(np.max(ys)), 1),
            "bridge": True,
            "preserve_y": True,
            "stub": False,
            "oneway": True,
            "pts": [[round(float(p[0]), 2), round(float(p[1]), 2)] for p in xy],
            "ys": [round(float(v), 2) for v in ys],
        }

    out: List[dict] = []

    # --- 1. Yanwu Interchange Ramp 1: NW Yanwu Bridge -> outer sea sweep -> under elevated bridge -> Yanwu Rd ---
    # Diverges cleanly from mainline centerline just past Twin Towers start gantry (s=684m),
    # crosses the curb at ~20 deg (triggering automatic NO ENTRY roadblock in Free Roam & Stages),
    # descends cleanly above water (y=1.95m), passes under elevated HuandaoMainTrack (y=7.60m),
    # and climbs smoothly onto Yanwu Rd (-2025.0, 3082.4).
    y_yanwu_r1 = hmap.sample(-2025.02, 3082.38) + 0.08
    r1_ctrl = [
        track_pt(698.0, 0.0),
        track_pt(714.0, 6.2),
        track_pt(732.0, 12.8),
        track_pt(756.0, 19.6),
        (-2122.5, 3119.0),
        (-2122.0, 3140.0),
        (-2112.5, 3155.5),
        (-2094.0, 3162.5),
        (-2073.5, 3156.0),
        (-2058.5, 3142.0),
        (-2047.5, 3122.0),
        (-2036.0, 3102.0),
        (-2025.02, 3082.38),
    ]

    def r1_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a <= 44.0:
            return ym
        if a < 158.0:
            return ym + (1.95 - ym) * _smoothstep01((a - 44.0) / 114.0)
        if a <= tot - 50.0:
            return 1.95
        return 1.95 + (y_yanwu_r1 - 1.95) * _smoothstep01((a - (tot - 50.0)) / 50.0)

    out.append(make_ramp(1178645236, "演武互通匝道", r1_ctrl, 6.8, r1_elev))

    # --- 2. Yanwu Interchange Ramp 2: Yanwu Rd -> under elevated bridge -> sea trumpet loop -> merge SE straight ---
    # Passes cleanly under elevated HuandaoMainTrack at y=1.95m (3.55m above sea, 4.53m below upper girder),
    # loops clockwise over the water while climbing smoothly to elevated bridge height (y=7.55m),
    # cruises cleanly outside the viaduct (+16..18m), and merges straight INTO HuandaoMainTrack's SE straight
    # (crossing the curb at ~18 deg for a crisp NO ENTRY barricade in both Free Roam and Race Stages).
    y_yanwu_r2 = hmap.sample(-2026.79, 3081.30) + 0.08
    r2_ctrl = [
        (-2026.79, 3081.30),
        (-2040.5, 3099.0),
        (-2055.0, 3118.0),
        (-2069.0, 3136.5),
        (-2080.5, 3147.5),
        (-2095.5, 3151.5),
        (-2109.0, 3144.5),
        (-2113.5, 3132.0),
        (-2109.0, 3120.5),
        (-2098.5, 3115.5),
        track_pt(816.0, 18.2),
        track_pt(848.0, 17.6),
        track_pt(884.0, 17.0),
        track_pt(926.0, 16.4),
        track_pt(966.0, 15.0),
        track_pt(990.0, 10.6),
        track_pt(1010.0, 4.8),
        track_pt(1028.0, 0.0),
    ]
    r2_preview = _catmull_rom_resample(r2_ctrl, step=5.0)
    r2_arc_p = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(r2_preview[:, 0]), np.diff(r2_preview[:, 1])))])
    half_r2 = len(r2_preview) // 2
    under_target = track_pt(846.0, 0.0)
    over_target = track_pt(855.0, 17.4)
    a_under = float(r2_arc_p[int(np.argmin(np.hypot(r2_preview[:half_r2, 0] - under_target[0], r2_preview[:half_r2, 1] - under_target[1])))])
    a_over = float(r2_arc_p[half_r2 + int(np.argmin(np.hypot(r2_preview[half_r2:, 0] - over_target[0], r2_preview[half_r2:, 1] - over_target[1])))])

    def r2_elev(a: float, _tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a < a_under - 16.0:
            return y_yanwu_r2 + (1.95 - y_yanwu_r2) * _smoothstep01(a / max(a_under - 16.0, 1.0))
        if a <= a_under + 22.0:
            return 1.95
        if a < a_over - 6.0:
            return 1.95 + (7.55 - 1.95) * _smoothstep01((a - (a_under + 22.0)) / max((a_over - 6.0) - (a_under + 22.0), 1.0))
        return ym

    out.append(make_ramp(127162291, "演武互通匝道", r2_ctrl, 6.8, r2_elev))

    # --- 3. Yanwu Interchange Ramp 3: Yanwu Rd -> NW Yanwu Bridge (land-side on-ramp) ---
    y_yanwu_r3 = hmap.sample(-2029.25, 3078.23) + 0.08
    r3_ctrl = [
        (-2029.25, 3078.23),
        (-2046.5, 3088.0),
        (-2067.0, 3089.5),
        track_pt(786.0, -18.2),
        track_pt(756.0, -14.8),
        track_pt(732.0, -9.0),
        track_pt(710.0, -3.2),
        track_pt(694.0, 0.0),
    ]

    def r3_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a >= tot - 65.0:
            return ym
        return y_yanwu_r3 + (ym - y_yanwu_r3) * _smoothstep01(a / max(tot - 65.0, 1.0))

    out.append(make_ramp(1178645237, "演武互通匝道", r3_ctrl, 7.6, r3_elev))

    # --- 4. Yanwu Interchange Ramp 4: SE Yanwu Bridge -> Yanwu Rd (land-side off-ramp) ---
    y_yanwu_r4 = hmap.sample(-2022.96, 3083.13) + 0.08
    r4_ctrl = [
        track_pt(1028.0, 0.0),
        track_pt(1008.0, -5.2),
        track_pt(986.0, -11.4),
        track_pt(960.0, -16.2),
        track_pt(922.0, -18.8),
        (-2019.0, 3123.0),
        (-2028.0, 3105.0),
        (-2022.96, 3083.13),
    ]

    def r4_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a <= 60.0:
            return ym
        return ym + (y_yanwu_r4 - ym) * _smoothstep01((a - 60.0) / max(tot - 60.0, 1.0))

    out.append(make_ramp(1178645234, "演武互通匝道", r4_ctrl, 7.2, r4_elev))

    # --- 5. Chenggong Interchange Flyover A: NW Yanwu Bridge -> sea climb -> flyover OVER bridge -> Chenggong Ave ---
    y_cg_a_end = hmap.sample(-2287.48, 2597.64) + 0.35
    cg_a_ctrl = [
        track_pt(52.0, 0.0),
        track_pt(74.0, 6.0),
        track_pt(96.0, 12.6),
        track_pt(130.0, 16.4),
        track_pt(182.0, 18.2),
        (-2444.0, 2624.0),
        (-2422.0, 2644.0),
        (-2395.0, 2654.0),
        (-2368.0, 2645.0),
        (-2330.0, 2623.0),
        (-2287.48, 2597.64),
    ]
    cg_a_prev = _catmull_rom_resample(cg_a_ctrl, step=6.0)
    cg_a_arc = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(cg_a_prev[:, 0]), np.diff(cg_a_prev[:, 1])))])
    cg_a_cross = track_pt(228.0, 0.0)
    a_cga_cross = float(cg_a_arc[int(np.argmin(np.hypot(cg_a_prev[:, 0] - cg_a_cross[0], cg_a_prev[:, 1] - cg_a_cross[1])))])

    def cg_a_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a <= 48.0:
            return ym
        if a < a_cga_cross - 14.0:
            return ym + (9.4 - ym) * _smoothstep01((a - 48.0) / max((a_cga_cross - 14.0) - 48.0, 1.0))
        if a <= a_cga_cross + 16.0:
            return 9.4
        return 9.4 + (y_cg_a_end - 9.4) * _smoothstep01((a - (a_cga_cross + 16.0)) / max(tot - (a_cga_cross + 16.0), 1.0))

    out.append(make_ramp(177861882, "成功大道互通匝道", cg_a_ctrl, 7.6, cg_a_elev, step=6.0))

    # --- 6. Chenggong Interchange Flyover B: Chenggong Ave -> upper flyover OVER Flyover A & bridge -> sea merge SE ---
    y_cg_b_start = hmap.sample(-2292.71, 2594.51) + 0.35
    cg_b_ctrl = [
        (-2292.71, 2594.51),
        (-2335.0, 2612.0),
        (-2365.0, 2628.0),
        (-2392.0, 2652.0),
        (-2404.0, 2678.0),
        track_pt(308.0, 18.0),
        track_pt(364.0, 17.6),
        track_pt(424.0, 16.2),
        track_pt(452.0, 12.2),
        track_pt(474.0, 6.0),
        track_pt(496.0, 0.0),
    ]
    cg_b_prev = _catmull_rom_resample(cg_b_ctrl, step=6.0)
    cg_b_arc = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(cg_b_prev[:, 0]), np.diff(cg_b_prev[:, 1])))])
    cg_b_cross = track_pt(270.0, 0.0)
    a_cgb_cross = float(cg_b_arc[int(np.argmin(np.hypot(cg_b_prev[:, 0] - cg_b_cross[0], cg_b_prev[:, 1] - cg_b_cross[1])))])

    def cg_b_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a < a_cgb_cross - 14.0:
            return y_cg_b_start + (13.6 - y_cg_b_start) * _smoothstep01(a / max(a_cgb_cross - 14.0, 1.0))
        if a <= a_cgb_cross + 16.0:
            return 13.6
        if a >= tot - 48.0:
            return ym
        return 13.6 + (ym - 13.6) * _smoothstep01((a - (a_cgb_cross + 16.0)) / max((tot - 48.0) - (a_cgb_cross + 16.0), 1.0))

    out.append(make_ramp(177861933, "成功大道互通匝道", cg_b_ctrl, 7.6, cg_b_elev, step=6.0))

    # --- 7. Chenggong Land Ramp SE (106281064): Chenggong Ave -> flush SE merge onto Yanwu Bridge ---
    y_cg_se_start = hmap.sample(-2287.48, 2597.64) + 0.35
    cg_se_ctrl = [
        (-2287.48, 2597.64),
        (-2328.2, 2623.2),
        (-2362.1, 2646.2),
        (-2381.9, 2671.3),
        (-2384.9, 2688.0),
        (-2376.0, 2716.0),
        track_pt(352.0, -16.8),
        track_pt(380.0, -12.0),
        track_pt(404.0, -5.6),
        track_pt(426.0, 0.0),
    ]

    def cg_se_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a >= tot - 56.0:
            return ym
        return y_cg_se_start + (ym - y_cg_se_start) * _smoothstep01(a / max(tot - 56.0, 1.0))

    out.append(make_ramp(106281064, "成功大道互通匝道", cg_se_ctrl, 7.6, cg_se_elev, step=6.0))

    # --- 8. Chenggong Land Ramp NW (127162577): Chenggong Ave -> flush NW merge onto Yanwu Bridge ---
    y_cg_nw_start = hmap.sample(-2275.83, 2584.11) + 0.35
    cg_nw_ctrl = [
        (-2275.83, 2584.11),
        (-2318.6, 2603.1),
        (-2363.4, 2620.2),
        (-2398.3, 2625.6),
        (-2422.2, 2614.7),
        track_pt(174.0, -16.8),
        track_pt(148.0, -12.0),
        track_pt(126.0, -5.6),
        track_pt(106.0, 0.0),
    ]

    def cg_nw_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a >= tot - 56.0:
            return ym
        return y_cg_nw_start + (ym - y_cg_nw_start) * _smoothstep01(a / max(tot - 56.0, 1.0))

    out.append(make_ramp(127162577, "成功大道互通匝道", cg_nw_ctrl, 7.6, cg_nw_elev, step=6.0))

    # --- 9. Yanwu Bridge continuous coastal backdrop for Race Stages (s = 0..1345m) ---
    # Split into 5 overlapping ~270m spans so every chunk streams its own local viaduct cleanly.
    # Skipped in Free Roam (HuandaoMainTrack builds the full 22m ring road) and dynamically
    # clipped around active Race Stages so un-raced halves of Yanwu Bridge never vanish into the sea.
    backdrop_spans = [
        (9000900, 0.0, 276.0),
        (9000901, 270.0, 546.0),
        (9000902, 540.0, 816.0),
        (9000903, 810.0, 1086.0),
        (9000904, 1080.0, 1345.0),
    ]
    for bid, s0, s1 in backdrop_spans:
        n_pts = max(4, int(round((s1 - s0) / 6.0)))
        sg = np.linspace(s0, s1, n_pts + 1)
        bpts = []
        bys = []
        for sv in sg:
            px, pz = track_pt(float(sv), 0.0)
            bpts.append([round(px, 2), round(pz, 2)])
            bys.append(round(track_y(float(sv)) - 0.10, 2))
        out.append({
            "id": bid,
            "name": "演武大桥",
            "class": "trunk",
            "width": 14.5,
            "elevation": round(float(max(bys)), 1),
            "bridge": True,
            "preserve_y": True,
            "backdrop_for_stage": True,
            "stub": False,
            "oneway": False,
            "pts": bpts,
            "ys": bys,
        })

    return out


def build_wenping_interchange(hmap: HeightSampler) -> List[dict]:
    """Build elevation-engineered viaduct spans for Wenping Interchange (文屏立交),
    where Chenggong Ave (成功大道) and its upper flyover ramp cross cleanly ~6 m overhead
    between Wucun Tunnel and Wanshishan Tunnel above ground-level Wenping Rd (文屏路)."""

    def make_viaduct(
        rid: int,
        name: str,
        rclass: str,
        ctrl: List[Tuple[float, float]],
        width: float,
        elev_fn,
        step: float = 5.0,
    ) -> dict:
        xy = _catmull_rom_resample(ctrl, step=step)
        segs = np.hypot(np.diff(xy[:, 0]), np.diff(xy[:, 1]))
        arc = np.concatenate([[0.0], np.cumsum(segs)])
        tot = float(arc[-1])
        ys = np.array([elev_fn(float(arc[i]), tot) for i in range(len(xy))], dtype=np.float64)
        for _ in range(6):
            nxt = ys.copy()
            nxt[1:-1] = 0.25 * ys[:-2] + 0.50 * ys[1:-1] + 0.25 * ys[2:]
            ys = nxt
        return {
            "id": rid,
            "name": name,
            "class": rclass,
            "width": width,
            "elevation": round(float(np.max(ys)), 1),
            "bridge": True,
            "preserve_y": True,
            "stub": False,
            "oneway": True,
            "pts": [[round(float(p[0]), 2), round(float(p[1]), 2)] for p in xy],
            "ys": [round(float(v), 2) for v in ys],
        }

    out: List[dict] = []

    # 1. Chenggong Ave Southbound (Wucun Tunnel hillside -> Wanshishan Tunnel hillside)
    sb_ctrl = [
        (-882.0, 1560.0),
        (-891.1, 1565.9),
        (-912.0, 1578.6),
        (-928.5, 1588.6),
        (-948.2, 1602.4),
        (-972.0, 1625.7),
        (-988.2, 1647.1),
        (-999.2, 1667.3),
        (-1007.5, 1683.9),
        (-1011.5, 1692.0),
    ]
    sb_y0 = 18.8
    sb_y1 = 23.0
    out.append(
        make_viaduct(
            177694982,
            "成功大道",
            "trunk",
            sb_ctrl,
            8.6,
            lambda a, tot: sb_y0 + (sb_y1 - sb_y0) * (a / max(tot, 1.0)) + 0.65 * math.sin((a / max(tot, 1.0)) * math.pi),
            step=6.0,
        )
    )

    # 2. Chenggong Ave Northbound (Wanshishan Tunnel hillside -> Wucun Tunnel hillside)
    nb_ctrl = [
        (-1002.0, 1689.5),
        (-997.7, 1680.3),
        (-990.0, 1663.6),
        (-978.0, 1648.0),
        (-964.2, 1632.0),
        (-941.2, 1609.8),
        (-924.5, 1596.1),
        (-909.8, 1586.0),
        (-887.8, 1574.1),
        (-878.5, 1568.2),
    ]
    nb_y0 = 21.6
    nb_y1 = 18.5
    out.append(
        make_viaduct(
            177694985,
            "成功大道",
            "trunk",
            nb_ctrl,
            8.6,
            lambda a, tot: nb_y0 + (nb_y1 - nb_y0) * (a / max(tot, 1.0)) + 1.25 * math.sin((a / max(tot, 1.0)) * math.pi),
            step=6.0,
        )
    )

    # 3. Wenping Interchange Upper Flyover Ramp (Houdixi/ramp -> Wanshishan Tunnel merge)
    ramp_ctrl = [
        (-1036.4, 1603.5),
        (-1028.5, 1610.2),
        (-1021.7, 1616.0),
        (-1012.1, 1621.9),
        (-1004.1, 1628.2),
        (-996.3, 1639.7),
        (-997.9, 1647.3),
        (-1004.4, 1663.4),
        (-1006.9, 1671.4),
        (-1005.7, 1680.4),
    ]
    rm_y0 = hmap.sample(*ramp_ctrl[0]) + 0.10
    rm_y1 = hmap.sample(*ramp_ctrl[-1]) + 0.12

    def ramp_elev(a: float, tot: float) -> float:
        if a <= 52.0:
            return rm_y0 + (21.5 - rm_y0) * _smoothstep01(a / 52.0)
        return 21.5 + (rm_y1 - 21.5) * _smoothstep01((a - 52.0) / max(tot - 52.0, 1.0))

    out.append(
        make_viaduct(
            127162269,
            "文屏立交匝道",
            "trunk_link",
            ramp_ctrl,
            6.8,
            ramp_elev,
            step=5.0,
        )
    )

    return out


def resample_with_terrain(
    pts: List[Tuple[float, float]],
    hmap: HeightSampler,
    is_bridge: bool,
    base_elev: float,
    step: float = 18.0,
    is_link: bool = False,
) -> Tuple[List[Tuple[float, float]], List[float]]:
    out_pts: List[Tuple[float, float]] = [pts[0]]
    for i in range(len(pts) - 1):
        x1, z1 = pts[i]
        x2, z2 = pts[i + 1]
        d = math.hypot(x2 - x1, z2 - z1)
        segs = max(1, int(math.ceil(d / step)))
        for s in range(1, segs + 1):
            t = s / segs
            out_pts.append((round(x1 + (x2 - x1) * t, 2), round(z1 + (z2 - z1) * t, 2)))
    if not is_bridge:
        ys = [round(hmap.sample(x, z), 2) for x, z in out_pts]
        return out_pts, ys
    # Bridges smoothly span between end terrain heights while clearing valleys/water
    y0 = hmap.sample(out_pts[0][0], out_pts[0][1])
    y1 = hmap.sample(out_pts[-1][0], out_pts[-1][1])
    n = len(out_pts)
    ys: List[float] = []
    for i, (x, z) in enumerate(out_pts):
        u = i / max(n - 1, 1)
        ground_y = hmap.sample(x, z)
        span_y = y0 + (y1 - y0) * u
        bump = 0.0 if is_link else math.sin(u * math.pi) * min(base_elev * 0.45, 3.2)
        ys.append(round(max(ground_y + 0.35, span_y + bump), 2))
    return out_pts, ys

# Center reference near center of Xiamen Island
REF_LAT = 24.492
REF_LON = 118.126
METERS_PER_DEG_LAT = 110760.0
METERS_PER_DEG_LON = 111320.0 * math.cos(math.radians(REF_LAT))

ROAD_WIDTHS = {
    "trunk": 22.0,
    "motorway": 24.0,
    "trunk_link": 13.0,
    "motorway_link": 13.0,
    "primary": 18.0,
    "primary_link": 12.0,
    "secondary": 15.0,
    "tertiary": 13.0,
    "runway": 36.0,
    "taxiway": 14.0,
    "apron": 16.0,
}

# Landmarks in real (lat, lon) for zone tagging & preview verification
LANDMARKS = [
    ("厦门高崎国际机场", 24.5440, 118.1277, "airport"),
    ("五缘湾", 24.5250, 118.1745, "bay"),
    ("观音山", 24.4910, 118.1915, "coast"),
    ("仙岳山", 24.4970, 118.1060, "hill"),
    ("厦门站", 24.4682, 118.1165, "cbd"),
    ("胡里山炮台", 24.4295, 118.1085, "fort"),
    ("厦门港 · 演武大桥", 24.4425, 118.0785, "home"),
    ("东渡港区", 24.5025, 118.0785, "port"),
    ("鼓浪屿", 24.4468, 118.0672, "bg_island"),
]

# HUD labels only. Keep the full-map landmarks and their teleport indices separate.
# WGS84, © OpenStreetMap contributors (ODbL, https://www.openstreetmap.org/copyright).
# n / w / r = node / way / relation. For large sites use a point on the road-facing side.
# (caption, lat, lon, label dx, label dz). Offsets in game meters place the text
# beside the timed routes and main road, with space for the player and upright text.
RADAR_PLACES = [
    # 演武大桥、环岛干道
    ("演武大桥", 24.44391, 118.07848,  125, -125),  # w1551188287
    ("沙坡尾", 24.44217, 118.08330,   40,  -20),  # n4601158130
    ("双子塔", 24.43834, 118.08370,  110,  -25),  # w465113960 世茂海峡大厦
    ("厦门大学", 24.43704, 118.09288,  -10,  -20),  # w560033573 建南大礼堂
    ("白城沙滩", 24.43402, 118.09812,  -70,  110),  # w164688343
    ("胡里山炮台", 24.43154, 118.10158,   30,  125),  # n3126479317
    ("白城隧道", 24.43601, 118.10535,  -35, -165),  # w152446097
    ("曾山", 24.43598, 118.12613,   10,  -80),  # n10211231337
    ("塔头水库", 24.43772, 118.13542,   10,    0),  # w279720906
    ("金山寨隧道", 24.44465, 118.13599,  150,  120),  # w129196381
    ("会计学院", 24.44618, 118.14348,   10,    0),  # w565175639
    ("黄厝", 24.44884, 118.15267,    0,    0),  # n12434770357
    ("椰风寨", 24.45061, 118.16340,  -10,   10),  # n2857673774
    ("云海山庄", 24.45597, 118.16491,   85,  125),  # n2857656480
    ("前埔南路", 24.45970, 118.16760,  -50,  -75),  # w127162466
    ("会展中心", 24.46995, 118.17908,   10,    0),  # w625213693
    ("前埔村", 24.47512, 118.17174,    0,    0),  # n1649875298
    ("岭兜村", 24.47860, 118.17937, -120,  -50),  # r5138395
    ("软件园二期", 24.48366, 118.17998,  -90,  -40),  # w765488965
    # 鹭江、思明老城、白鹭洲、狐尾山
    ("鹭江道", 24.44963, 118.07581, -115,   80),  # w72239230
    ("和平码头", 24.45245, 118.07263, -140,   55),  # n10856330206
    ("轮渡码头", 24.45737, 118.06821,  -55,  -85),  # w732161916
    ("中山路", 24.45654, 118.07468,  -40,   65),  # w127162549
    ("镇海路", 24.45342, 118.07814,   25,  130),  # n10753243861
    ("中山公园", 24.46156, 118.08508,    0,    0),  # w167145870
    ("植物园", 24.45659, 118.08915,   60,    0),  # n4780427277 游客服务中心
    ("将军祠", 24.46373, 118.09527,  -25, -120),  # n7089628658
    ("思北", 24.46297, 118.07563,  -20, -100),  # n1408154720
    ("二市", 24.46605, 118.08887,   55,  -55),  # n1408154858
    ("白鹭洲公园", 24.47765, 118.08699,  140,  -55),  # r17975677
    ("筼筜湖", 24.47580, 118.07950,   10,   60),  # r3243088 西湖区
    ("海湾公园", 24.47606, 118.07120,    0,    0),  # w1250798676
    ("邮轮中心", 24.48518, 118.07020,    0,    0),  # w160424437
    ("狐尾山", 24.48501, 118.08082,    0,    0),  # w475862695
    # 环岛南路、上李、文屏及东坪山
    ("科技中学", 24.43199, 118.11324,  -20,  -90),  # w693346279
    ("曾厝垵", 24.42915, 118.12047,    0,    0),  # n4601158125
    ("上李新村", 24.44026, 118.11702,  155,   30),  # n9898804804
    ("上李水库", 24.44680, 118.12318,   20,  130),  # w164682514
    ("植物园东门", 24.45022, 118.11875, -150,  100),  # n7519911539
    ("文屏路", 24.45634, 118.11327,  -80,  115),  # w129196428
    ("文屏立交", 24.46168, 118.10740,  -70,  155),  # n2465595348
    ("金榜山", 24.46777, 118.10498,    0,    0),  # n11428245058
    ("厦门站", 24.47033, 118.11110,  -35,  -15),  # n928056895
    ("梧村山", 24.46427, 118.11610,    0,    0),  # n6270763985
    ("望湖塔", 24.44165, 118.12811,  -30,   45),  # w1320744137
    ("龙虎北路", 24.44999, 118.13094, -165,   45),  # n2815371401
    ("东坪山路", 24.45947, 118.12430,  150,  -60),  # n1761713041 站南路上山方向
    ("东坪山社", 24.45352, 118.12969,   85, -170),  # n11423294176
    ("东山社", 24.46420, 118.13771, -100,  155),  # n11423294177
    ("东山水库", 24.47104, 118.13687,   65,  145),  # w253441230
    ("云顶岩", 24.46497, 118.15088,   80,    0),  # n7523722677
]


def project(lat: float, lon: float) -> Tuple[float, float]:
    """Convert (lat, lon) to Godot (x, z) in 1:2 meters (+X East, -Z North)."""
    x = (lon - REF_LON) * METERS_PER_DEG_LON * WORLD_SCALE
    z = -(lat - REF_LAT) * METERS_PER_DEG_LAT * WORLD_SCALE
    return (round(x, 2), round(z, 2))


def build_radar_places() -> Dict[str, Tuple[float, float]]:
    """Fixed label centers in map space. Never move labels in response to car heading."""
    places = {}
    for name, lat, lon, dx, dz in RADAR_PLACES:
        x, z = project(lat, lon)
        places[name] = (round(x + dx, 2), round(z + dz, 2))
    return places


def rdp(pts: List[Tuple[float, float]], eps: float) -> List[Tuple[float, float]]:
    """Iterative Ramer-Douglas-Peucker simplification."""
    if len(pts) <= 2:
        return pts
    arr = np.asarray(pts, dtype=np.float64)
    keep = np.zeros(len(pts), dtype=bool)
    keep[0] = True
    keep[-1] = True
    stack = [(0, len(pts) - 1)]
    eps2 = eps * eps
    while stack:
        a, b = stack.pop()
        if b <= a + 1:
            continue
        pa = arr[a]
        pb = arr[b]
        ab = pb - pa
        ab2 = float(np.dot(ab, ab))
        seg = arr[a + 1 : b]
        if ab2 < 1e-9:
            d2 = np.sum((seg - pa) ** 2, axis=1)
        else:
            t = np.clip(np.dot(seg - pa, ab) / ab2, 0.0, 1.0)
            proj = pa + t[:, None] * ab
            d2 = np.sum((seg - proj) ** 2, axis=1)
        idx = int(np.argmax(d2))
        if d2[idx] > eps2:
            mid = a + 1 + idx
            keep[mid] = True
            stack.append((a, mid))
            stack.append((mid, b))
    return [pts[i] for i in range(len(pts)) if keep[i]]


def poly_area(pts: List[Tuple[float, float]]) -> float:
    if len(pts) < 3:
        return 0.0
    s = 0.0
    n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        s += x1 * y2 - x2 * y1
    return 0.5 * s


def point_in_poly(pt: Tuple[float, float], poly: List[Tuple[float, float]]) -> bool:
    x, y = pt
    inside = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, yi = poly[i]
        xj, yj = poly[j]
        if ((yi > y) != (yj > y)) and (x < (xj - xi) * (y - yi) / ((yj - yi) or 1e-12) + xi):
            inside = not inside
        j = i
    return inside


def stitch_coastlines(elements: List[dict]) -> Tuple[List[Tuple[float, float]], List[dict]]:
    """Stitch OSM coastline ways into closed rings; identify Xiamen Island + background islets."""
    closed_rings = []
    open_ways = []
    for e in elements:
        if e.get("tags", {}).get("natural") != "coastline":
            continue
        nodes = e.get("nodes", [])
        geom = e.get("geometry", [])
        if len(nodes) < 2 or len(geom) != len(nodes):
            continue
        pts = [project(p["lat"], p["lon"]) for p in geom]
        nm = e.get("tags", {}).get("name", "")
        if nodes[0] == nodes[-1]:
            closed_rings.append({"pts": pts[:-1], "name": nm, "area": abs(poly_area(pts[:-1]))})
        else:
            open_ways.append({"nodes": nodes, "pts": pts, "name": nm})

    # Stitch open ways by matching end node ID -> start node ID
    by_start: Dict[int, List[int]] = defaultdict(list)
    for i, w in enumerate(open_ways):
        by_start[w["nodes"][0]].append(i)
    used = set()
    for i, w in enumerate(open_ways):
        if i in used:
            continue
        chain_nodes = list(w["nodes"])
        chain_pts = list(w["pts"])
        used.add(i)
        name = w["name"]
        for _ in range(200):
            end_node = chain_nodes[-1]
            if end_node == chain_nodes[0]:
                break
            cands = [j for j in by_start.get(end_node, []) if j not in used]
            if not cands:
                break
            j = cands[0]
            used.add(j)
            nw = open_ways[j]
            chain_nodes.extend(nw["nodes"][1:])
            chain_pts.extend(nw["pts"][1:])
            if not name and nw["name"]:
                name = nw["name"]
        if len(chain_pts) >= 4 and chain_nodes[0] == chain_nodes[-1]:
            ring = chain_pts[:-1]
            closed_rings.append({"pts": ring, "name": name, "area": abs(poly_area(ring))})

    # Also keep long open fragments near our bbox as mainland shoreline hint (optional visual)
    closed_rings.sort(key=lambda r: -r["area"])
    if not closed_rings:
        raise RuntimeError("No closed coastline ring found!")

    # Xiamen Island is the largest closed ring whose centroid is near (0, 0)
    main_ring = None
    for r in closed_rings:
        xs = [p[0] for p in r["pts"]]
        zs = [p[1] for p in r["pts"]]
        cx = sum(xs) / len(xs)
        cz = sum(zs) / len(zs)
        if abs(cx) < 1500 and abs(cz) < 1500 and r["area"] > 10_000_000:
            main_ring = r
            break
    if main_ring is None:
        main_ring = closed_rings[0]

    main_pts = rdp(main_ring["pts"] + [main_ring["pts"][0]], SIMPLIFY_EPS_COAST)[:-1]
    islets = []
    for r in closed_rings:
        if r is main_ring:
            continue
        if r["area"] < 4000:
            continue
        xs = [p[0] for p in r["pts"]]
        zs = [p[1] for p in r["pts"]]
        cx, cz = sum(xs) / len(xs), sum(zs) / len(zs)
        if abs(cx) > 5200 or abs(cz) > 5000:
            continue
        spts = rdp(r["pts"] + [r["pts"][0]], SIMPLIFY_EPS_COAST)[:-1]
        if len(spts) >= 3:
            islets.append({"name": r["name"], "pts": spts, "area": round(r["area"], 1)})
    return main_pts, islets


def stitch_relation_outers(relation_el: dict) -> List[List[Tuple[float, float]]]:
    """Stitch outer ways of an OSM multipolygon relation into closed projected rings."""
    segs = []
    for m in relation_el.get("members", []):
        if m.get("type") != "way" or m.get("role") != "outer":
            continue
        geom = m.get("geometry", [])
        if len(geom) < 2:
            continue
        pts = [project(p["lat"], p["lon"]) for p in geom]
        segs.append(pts)
    used = set()
    rings: List[List[Tuple[float, float]]] = []
    for i in range(len(segs)):
        if i in used:
            continue
        used.add(i)
        chain = list(segs[i])
        for _ in range(len(segs) + 5):
            if math.hypot(chain[0][0] - chain[-1][0], chain[0][1] - chain[-1][1]) < 1.5:
                break
            best_j = -1
            best_rev = False
            best_d = 12.0
            for j in range(len(segs)):
                if j in used:
                    continue
                d_fwd = math.hypot(segs[j][0][0] - chain[-1][0], segs[j][0][1] - chain[-1][1])
                d_rev = math.hypot(segs[j][-1][0] - chain[-1][0], segs[j][-1][1] - chain[-1][1])
                if d_fwd < best_d:
                    best_d, best_j, best_rev = d_fwd, j, False
                if d_rev < best_d:
                    best_d, best_j, best_rev = d_rev, j, True
            if best_j < 0:
                break
            used.add(best_j)
            nxt = list(reversed(segs[best_j])) if best_rev else segs[best_j]
            chain.extend(nxt[1:])
        if len(chain) >= 4:
            if math.hypot(chain[0][0] - chain[-1][0], chain[0][1] - chain[-1][1]) < 20.0:
                spts = rdp(chain[:-1] + [chain[0]], SIMPLIFY_EPS_POLY)[:-1]
                if len(spts) >= 3:
                    rings.append(spts)
    return rings


def min_dist_to_poly_edges(pt: Tuple[float, float], poly: List[Tuple[float, float]]) -> float:
    px, pz = pt
    arr = np.asarray(poly, dtype=np.float64)
    a = arr
    b = np.roll(arr, -1, axis=0)
    ab = b - a
    ap = np.array([px, pz], dtype=np.float64) - a
    ab2 = np.sum(ab * ab, axis=1)
    ab2 = np.where(ab2 < 1e-9, 1e-9, ab2)
    t = np.clip(np.sum(ap * ab, axis=1) / ab2, 0.0, 1.0)
    proj = a + t[:, None] * ab
    d2 = np.sum((proj - np.array([px, pz], dtype=np.float64)) ** 2, axis=1)
    return float(math.sqrt(float(np.min(d2))))


def clip_polyline_to_island(
    pts: List[Tuple[float, float]],
    island_poly: List[Tuple[float, float]],
    sea_margin: float = 220.0,
) -> Tuple[List[List[Tuple[float, float]]], bool]:
    """Keep polyline portions inside island or within sea_margin meters of coast."""
    # Resample long spans at ~25m intervals for accurate clipping
    dense: List[Tuple[float, float]] = [pts[0]]
    for i in range(len(pts) - 1):
        x1, z1 = pts[i]
        x2, z2 = pts[i + 1]
        d = math.hypot(x2 - x1, z2 - z1)
        steps = max(1, int(d / 25.0))
        for s in range(1, steps + 1):
            t = s / steps
            dense.append((round(x1 + (x2 - x1) * t, 2), round(z1 + (z2 - z1) * t, 2)))

    clipped_any = False
    runs: List[List[Tuple[float, float]]] = []
    cur: List[Tuple[float, float]] = []
    for p in dense:
        inside = point_in_poly(p, island_poly)
        ok = inside or (min_dist_to_poly_edges(p, island_poly) <= sea_margin)
        if ok:
            cur.append(p)
        else:
            clipped_any = True
            if len(cur) >= 2:
                runs.append(rdp(cur, SIMPLIFY_EPS_ROAD))
            cur = []
    if len(cur) >= 2:
        runs.append(rdp(cur, SIMPLIFY_EPS_ROAD))
    return runs, clipped_any


def dist_to_bbox(pts: List[Tuple[float, float]], minx: float, maxx: float, minz: float, maxz: float) -> bool:
    return any(minx <= x <= maxx and minz <= z <= maxz for x, z in pts)


def classify_district(x: float, z: float) -> str:
    # Approx 1:2 Godot coords (+X East, -Z North)
    # Tightened airport footprint along Gaoqi runway corridor
    if z < -2150 and x > -720 and x < 920 and (z < -0.58 * x - 2050):
        return "airport"
    if x > 1400 and z < -900:
        return "wuyuan_bay"
    if x > 1200 and z >= -900 and z < 1600:
        return "guanyinshan"
    if z >= 1600 and x > -600:
        return "huandao_south"
    if x <= -600 and z >= 600:
        return "siming_harbor"
    if x <= -1100 and z < 600:
        return "dongdu_port"
    if x > -1100 and x <= 500 and z >= -1100 and z < 100:
        return "xianyue_hill"
    return "cbd_central"


def infer_building_style_height(tags: dict, area: float, district: str) -> Tuple[str, float]:
    h_str = tags.get("height", "").replace("m", "").strip()
    lv_str = tags.get("building:levels", "").strip()
    btype = tags.get("building", "yes")
    height = 0.0
    if h_str:
        try:
            height = float(h_str.split(";")[0]) * WORLD_SCALE
        except ValueError:
            height = 0.0
    if height <= 0.0 and lv_str:
        try:
            height = float(lv_str.split(";")[0]) * 3.3 * WORLD_SCALE
        except ValueError:
            height = 0.0

    # Sensible coastal city defaults in 1:2 world height (clamped so skyline feels impressive!)
    if height <= 0.0:
        if btype in ("house", "detached"):
            height = 7.0
        elif btype in ("industrial", "warehouse"):
            height = 10.0
        elif btype in ("school", "hospital", "civic", "public"):
            height = 15.0
        elif btype in ("commercial", "office", "hotel"):
            height = 36.0 if area > 400 else 24.0
        elif btype in ("apartments", "residential"):
            height = 28.0 if area > 350 else 18.0
        else:
            if district == "cbd_central":
                height = 30.0 if area > 500 else 18.0
            elif district == "airport":
                height = 12.0 if area > 800 else 8.0
            elif district == "dongdu_port":
                height = 11.0
            elif district == "siming_harbor":
                height = 14.0 if area > 300 else 9.0
            else:
                height = 18.0 if area > 450 else 11.0
    height = max(5.0, min(95.0, round(height, 1)))

    if district == "airport":
        style = "hangar"
    elif district == "huandao_south" and btype in ("yes", "house", "detached"):
        style = "coastal_stucco"
    elif district == "siming_harbor" and height <= 16.0:
        style = "brick_warm"
    elif district == "dongdu_port" or btype in ("industrial", "warehouse"):
        style = "concrete_port"
    elif btype in ("office", "commercial", "hotel") or height >= 26.0:
        style = "modern_glass"
    else:
        style = "modern_light"
    return style, height


def chunk_key(x: float, z: float) -> Tuple[int, int]:
    return (int(math.floor(x / CHUNK_SIZE)), int(math.floor(z / CHUNK_SIZE)))


def build_map_roads() -> None:
    """Bake the road centerlines without loading any chunks in the map UI."""
    manifest = json.loads((OUT_DIR / "xiamen_manifest.json").read_text(encoding="utf-8"))
    layers = {"local": [], "arterial": [], "express": []}
    for chunk in manifest["chunks"]:
        path = CHUNKS_DIR / Path(chunk["file"]).name
        for road in json.loads(path.read_text(encoding="utf-8"))["roads"]:
            kind = road["class"]
            if kind in ("apron", "taxiway", "runway") or len(road["pts"]) < 2:
                continue
            if kind in ("motorway", "trunk"):
                layer = "express"
            elif kind == "primary" or road.get("stage_network"):
                layer = "arterial"
            else:
                layer = "local"
            # Keep the endpoints of each run. At full zoom a world meter is < 1 px.
            points = rdp(road["pts"], 1.5)
            # The active race and Free Roam replace different OSM ways at runtime.
            layers[layer].append([road["id"], [[round(x), round(z)] for x, z in points]])

    path = OUT_DIR / "xiamen_map_roads.json"
    path.write_text(json.dumps(layers, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Island map: {sum(map(len, layers.values()))} roads, {path.stat().st_size} bytes")


def main() -> int:
    hmap = HeightSampler(HMAP_BIN, HMAP_META)
    core = json.load(open(RAW_DIR / "xiamen_core.json", encoding="utf-8"))
    extra = json.load(open(RAW_DIR / "xiamen_extra.json", encoding="utf-8"))
    bldg = json.load(open(RAW_DIR / "xiamen_buildings.json", encoding="utf-8"))

    # 1. Coastline & islets
    island_poly, islets = stitch_coastlines(core["elements"])
    ixs = [p[0] for p in island_poly]
    izs = [p[1] for p in island_poly]
    minx, maxx = min(ixs), max(ixs)
    minz, maxz = min(izs), max(izs)
    island_area_km2 = abs(poly_area(island_poly)) / 1_000_000.0
    print(
        f"Xiamen Island ring: {len(island_poly)} pts, "
        f"bbox X=[{minx:.0f},{maxx:.0f}] ({maxx-minx:.0f}m) "
        f"Z=[{minz:.0f},{maxz:.0f}] ({maxz-minz:.0f}m), "
        f"area={island_area_km2:.2f} km^2, islets={len(islets)}"
    )

    # 2. Roads & Airport ways
    roads = []
    road_sources = core["elements"] + [
        e for e in extra["elements"] if "highway" in e.get("tags", {})
    ]
    seen_way_ids = set()
    # Load main track corridors so:
    # 1) Surface roads crossing mountain tunnels (unless >=8.4m above roof) or open-air underpass ramps are cleanly split/skipped
    #    (fixes Moxishan exit 云顶南路 invisible wall + Qianpu ramp cross-roads!).
    # 2) Surface roads overlapping open/bridge decks are clamped cleanly below deck height (never burying car).
    track_open_pts = np.zeros((0, 4), dtype=np.float64)
    blocked_tunnel_pts = np.zeros((0, 4), dtype=np.float64)
    underpass_pts = np.zeros((0, 2), dtype=np.float64)
    tsamples: List[dict] = []
    track_path = OUT_DIR / "huandao_main_track.json"
    if track_path.exists():
        td = json.loads(track_path.read_text(encoding="utf-8"))
        tsamples = td.get("samples", [])
        default_hw = float(td.get("width_m", 22.0)) * 0.5
        op_list = []
        blk_list = []
        q_list = []
        # Map sample idx -> tunnel_kind
        mt_idx = set()
        up_ramp_idx = set()
        for tr in td.get("tunnels", []):
            if tr.get("tunnel_kind") == "mountain":
                for k in range(max(0, int(tr["start_idx"])), min(len(tsamples), int(tr["end_idx"]) + 1)):
                    mt_idx.add(k)
            elif tr.get("tunnel_kind") == "underpass":
                ri0, ci0 = int(tr["ramp_start_idx"]), int(tr["covered_start_idx"])
                ci1, ri1 = int(tr["covered_end_idx"]), int(tr["ramp_end_idx"])
                for k in range(max(0, ri0 - 1), min(len(tsamples), ci0 + 2)):
                    up_ramp_idx.add(k)
                for k in range(max(0, ci1 - 1), min(len(tsamples), ri1 + 2)):
                    up_ramp_idx.add(k)
                for k in range(max(0, ri0 - 4), min(len(tsamples), ri1 + 5)):
                    q_list.append([tsamples[k]["x"], tsamples[k]["z"]])
        for k, s in enumerate(tsamples):
            shw = float(s.get("hw", default_hw))
            if s.get("kind") in ("open", "bridge"):
                op_list.append([s["x"], s["z"], s["y"], shw])
            if k in mt_idx or k in up_ramp_idx:
                blk_list.append([s["x"], s["z"], s["y"], shw])
        if op_list:
            track_open_pts = np.asarray(op_list, dtype=np.float64)
        if blk_list:
            blocked_tunnel_pts = np.asarray(blk_list, dtype=np.float64)
        if q_list:
            underpass_pts = np.asarray(q_list, dtype=np.float64)

    def clip_against_blocked(pts_in: List[Tuple[float, float]], ys_in: List[float], road_half_w: float) -> List[Tuple[List[Tuple[float, float]], List[float]]]:
        if len(blocked_tunnel_pts) == 0 or len(pts_in) < 2:
            return [(pts_in, ys_in)]
        # Check subdivided points every 4m per segment so perpendicular crossings can't jump over corridor
        out_runs: List[Tuple[List[Tuple[float, float]], List[float]]] = []
        cur_p: List[Tuple[float, float]] = []
        cur_y: List[float] = []
        for si in range(len(pts_in) - 1):
            ax, az = pts_in[si]
            bx, bz = pts_in[si + 1]
            ya, yb = ys_in[si], ys_in[si + 1]
            d_seg = math.hypot(bx - ax, bz - az)
            steps = max(1, int(math.ceil(d_seg / 4.0)))
            seg_blocked = False
            for st_i in range(steps + 1):
                tt = st_i / steps
                qx = ax + (bx - ax) * tt
                qz = az + (bz - az) * tt
                qy = ya + (yb - ya) * tt
                d2 = (blocked_tunnel_pts[:, 0] - qx) ** 2 + (blocked_tunnel_pts[:, 1] - qz) ** 2
                mi = int(np.argmin(d2))
                clear_r = float(blocked_tunnel_pts[mi, 3]) + road_half_w + 2.2
                if d2[mi] < clear_r * clear_r:
                    # Only allow surface road crossing cleanly >= 8.4m overhead (e.g. covered box roof)
                    if qy < float(blocked_tunnel_pts[mi, 2]) + 8.4:
                        seg_blocked = True
                        break
            if seg_blocked:
                if len(cur_p) >= 2:
                    out_runs.append((cur_p, cur_y))
                cur_p = []
                cur_y = []
            else:
                if not cur_p:
                    cur_p.append((ax, az))
                    cur_y.append(ya)
                cur_p.append((bx, bz))
                cur_y.append(yb)
        if len(cur_p) >= 2:
            out_runs.append((cur_p, cur_y))
        return out_runs

    # Also load the 15 shared 8-stage corridors so:
    # 1) Missing mountain/old-town stage roads (e.g. Longhu North, Meihailing, Dongpingshan, Yunding, Huwei)
    #    are injected into Free Roam chunks & overview minimap -> 100% unified Xiamen Island map!
    # 2) Buildings overlapping widened 12-14m stage corridors are cleanly excluded in BOTH modes.
    stage_net_path = OUT_DIR / "xiamen_track_network.json"
    stage_shared_edges: List[dict] = []
    stage_corridor_pts = np.zeros((0, 3), dtype=np.float64)  # [x, z, clear_r]
    if stage_net_path.exists():
        sn = json.loads(stage_net_path.read_text(encoding="utf-8"))
        stage_shared_edges = sn.get("shared_edges", [])
        sc_list = []
        for se in stage_shared_edges:
            fallback_hw = float(se.get("width_m", 13.0)) * 0.5
            for p in se.get("pts", []):
                hw = float(p[4]) if len(p) >= 5 else fallback_hw
                sc_list.append([float(p[0]), float(p[2]), hw + 3.0])
        # Also include exact smoothed timed race splines (corners can shift >10m from raw OSM edges).
        for st in sn.get("stages", []):
            fallback_hw = float(st.get("width_m", 13.0)) * 0.5
            s_i0 = int(st.get("start_idx", 0))
            s_i1 = int(st.get("finish_idx", len(st.get("pts", [])) - 1))
            for p in st.get("pts", [])[max(0, s_i0 - 12) : s_i1 + 12]:
                hw = float(p[5]) if len(p) >= 6 else fallback_hw
                sc_list.append([float(p[0]), float(p[2]), hw + 3.0])
        if sc_list:
            stage_corridor_pts = np.asarray(sc_list, dtype=np.float64)

    for e in road_sources:
        wid = e["id"]
        if wid in seen_way_ids or wid in REPLACED_COASTAL_INTERCHANGE_WAYS:
            continue
        t = e.get("tags", {})
        rclass = t.get("highway") or t.get("aeroway")
        if not rclass or rclass not in ROAD_WIDTHS:
            continue
        seen_way_ids.add(wid)
        geom = e.get("geometry", [])
        if len(geom) < 2:
            continue
        pts = [project(p["lat"], p["lon"]) for p in geom]
        # Keep roads that touch the island (plus small buffer for coastal bridges)
        if not dist_to_bbox(pts, minx - 250, maxx + 250, minz - 250, maxz + 250):
            continue
        mid = pts[len(pts) // 2]
        is_inside = point_in_poly(pts[0], island_poly) or point_in_poly(pts[-1], island_poly) or point_in_poly(mid, island_poly)
        if not is_inside and rclass != "runway":
            continue
        layer_raw = t.get("layer", "0")
        try:
            layer = int(layer_raw.split(";")[0])
        except ValueError:
            layer = 0
        is_bridge = t.get("bridge") in ("yes", "viaduct")
        is_tunnel = t.get("tunnel") == "yes"
        # Trim subsea tunnels / cross-sea bridges cleanly to keep island compact
        margin = 35.0 if is_tunnel else 220.0
        runs, clipped = clip_polyline_to_island(pts, island_poly, sea_margin=margin)
        if not runs:
            continue
        elev = 0.0
        if is_tunnel:
            elev = 0.0
        elif is_bridge and layer > 0:
            elev = min(14.0, layer * 7.5)
        elif is_bridge:
            elev = 6.5
        elif layer > 0:
            elev = min(12.0, layer * 6.5)

        for ri, rpts in enumerate(runs):
            if is_tunnel:
                # Skip painting surface asphalt over non-main-track underground tunnels on hillsides
                continue
            is_link = rclass.endswith("_link")
            rpts_d, ys = resample_with_terrain(rpts, hmap, is_bridge, elev, step=18.0, is_link=is_link)
            road_half_w = ROAD_WIDTHS[rclass] * 0.5
            sub_runs = clip_against_blocked(rpts_d, ys, road_half_w)
            for sri, (sp, sy) in enumerate(sub_runs):
                if len(track_open_pts) > 0:
                    # Clamp any side road/ramp vertex overlapping HuandaoMainTrack's open/bridge
                    # corridor safely below its deck so no overlapping asphalt edge ever blocks/buries the car.
                    for vi, (vx, vz) in enumerate(sp):
                        # Never yank vertices right next to a tunnel crossing downward into a V-dip
                        if len(blocked_tunnel_pts) > 0:
                            bd2 = (blocked_tunnel_pts[:, 0] - vx) ** 2 + (blocked_tunnel_pts[:, 1] - vz) ** 2
                            bmi = int(np.argmin(bd2))
                            if bd2[bmi] < (float(blocked_tunnel_pts[bmi, 3]) + road_half_w + 4.0) ** 2:
                                continue
                        d2 = (track_open_pts[:, 0] - vx) ** 2 + (track_open_pts[:, 1] - vz) ** 2
                        mi = int(np.argmin(d2))
                        clamp_r = float(track_open_pts[mi, 3]) + road_half_w + 3.0
                        if d2[mi] < clamp_r * clamp_r:
                            cap_y = float(track_open_pts[mi, 2]) - 0.35
                            if sy[vi] > cap_y:
                                sy[vi] = round(cap_y, 2)
                rid_out = wid if (ri == 0 and sri == 0) else (wid * 100 + ri * 10 + sri)
                roads.append(
                    {
                        "id": rid_out,
                        "name": t.get("name", ""),
                        "class": rclass,
                        "width": ROAD_WIDTHS[rclass],
                        "elevation": round(elev, 1),
                        "bridge": is_bridge,
                        "stub": clipped,
                        "oneway": t.get("oneway") == "yes",
                        "pts": sp,
                        "ys": sy,
                    }
                )

    # 2b. Inject missing segments of the 15 shared 8-stage mountain/old-town corridors into Free Roam
    #     so every mountain touge road (Shangli/Longhu/Meihailing/Dongpingshan/Yunding/Huwei) is
    #     physically built & drivable in Free Roam and visible on the Free Roam island minimap!
    injected_stage_roads = 0
    if stage_shared_edges:
        existing_road_pts_list = [pt for r in roads for pt in r["pts"]]
        if len(track_open_pts) > 0:
            existing_road_pts_list.extend([(float(p[0]), float(p[1])) for p in track_open_pts])
        existing_arr = np.asarray(existing_road_pts_list, dtype=np.float64) if existing_road_pts_list else np.zeros((0, 2))
        next_synth_id = 9000100
        for se in stage_shared_edges:
            epts = se.get("pts", [])
            if len(epts) < 2:
                continue
            rkind = str(se.get("road_kind", "touge"))
            ewidth = float(se.get("width_m", 12.5))
            elabel = str(se.get("label", se.get("id", "山海公路")))
            # For touge edges (M1..M4, S6), always keep full smooth mountain road in Free Roam;
            # for city/foothill edges, inject only stretches > 12m away from existing Free Roam roads.
            keep_flags = []
            for p in epts:
                px, py, pz = float(p[0]), float(p[1]), float(p[2])
                if rkind == "touge" or len(existing_arr) == 0:
                    keep_flags.append(True)
                else:
                    d2 = (existing_arr[:, 0] - px) ** 2 + (existing_arr[:, 1] - pz) ** 2
                    keep_flags.append(float(np.min(d2)) > 12.0 * 12.0)
            # Dilate by 2 samples so injected runs connect cleanly into existing Free Roam streets
            kf = list(keep_flags)
            for k in range(len(keep_flags)):
                if keep_flags[k]:
                    for d in (-2, -1, 1, 2):
                        if 0 <= k + d < len(kf):
                            kf[k + d] = True
            # Split into contiguous runs (every 2nd point = ~10m step for lean JSON)
            k = 0
            while k < len(epts):
                if not kf[k]:
                    k += 1
                    continue
                j = k
                while j < len(epts) and kf[j]:
                    j += 1
                if j - k >= 3:
                    idxs = list(range(k, j, 2))
                    if idxs[-1] != j - 1:
                        idxs.append(j - 1)
                    sp = [[round(float(epts[ii][0]), 2), round(float(epts[ii][2]), 2)] for ii in idxs]
                    sy = [round(float(epts[ii][1]) - 0.14, 2) for ii in idxs]
                    has_br = any(int(epts[ii][3]) == 1 for ii in idxs if len(epts[ii]) > 3)
                    seg_widths = [float(epts[ii][4]) * 2.0 for ii in idxs if len(epts[ii]) >= 5]
                    run_w = round(sum(seg_widths) / len(seg_widths), 1) if seg_widths else ewidth
                    roads.append(
                        {
                            "id": next_synth_id,
                            "name": elabel,
                            "class": "tertiary",
                            "stage_network": True,
                            "width": run_w,
                            "elevation": 0.0,
                            "bridge": has_br,
                            "stub": False,
                            "oneway": False,
                            "pts": sp,
                            "ys": sy,
                        }
                    )
                    next_synth_id += 1
                    injected_stage_roads += 1
                k = j
    print(f"Injected {injected_stage_roads} shared 8-stage mountain/old-town road runs into Free Roam chunks")

    # 2c. Inject complete, elevation-engineered Yanwu, Chenggong & Wenping interchange viaducts
    coastal_ramps = build_yanwu_coastal_interchanges(tsamples, hmap)
    roads.extend(coastal_ramps)
    wenping_viaducts = build_wenping_interchange(hmap)
    roads.extend(wenping_viaducts)
    print(f"Built {len(coastal_ramps)} coastal interchange ramps (Yanwu & Chenggong) + {len(wenping_viaducts)} Wenping viaducts")

    # 3. Landuse polygons (water, park, forest/wood, beach)
    land_polys = []
    for e in extra["elements"]:
        t = e.get("tags", {})
        if "highway" in t:
            continue
        geom = e.get("geometry", [])
        if len(geom) < 4:
            continue
        kind = None
        if t.get("natural") == "water" or t.get("landuse") == "reservoir":
            kind = "water"
        elif t.get("natural") == "beach":
            kind = "beach"
        elif t.get("natural") == "wood" or t.get("landuse") == "forest":
            kind = "forest"
        elif t.get("leisure") == "park":
            kind = "park"
        if not kind:
            continue
        pts = [project(p["lat"], p["lon"]) for p in geom]
        if pts[0] != pts[-1]:
            continue
        pts = pts[:-1]
        if len(pts) < 3:
            continue
        cx = sum(p[0] for p in pts) / len(pts)
        cz = sum(p[1] for p in pts) / len(pts)
        if not point_in_poly((cx, cz), island_poly):
            continue
        area = abs(poly_area(pts))
        if area < 300:
            continue
        spts = rdp(pts + [pts[0]], SIMPLIFY_EPS_POLY)[:-1]
        if len(spts) < 3:
            continue
        land_polys.append(
            {
                "kind": kind,
                "name": t.get("name", ""),
                "area": round(area, 1),
                "pts": spts,
            }
        )

    # 3b. Yundang Lake & relation-based inner lakes
    yd_path = RAW_DIR / "xiamen_yundang.json"
    if yd_path.exists():
        yd = json.load(open(yd_path, encoding="utf-8"))
        for el in yd.get("elements", []):
            if el.get("type") != "relation":
                continue
            nm = el.get("tags", {}).get("name", "")
            for ring in stitch_relation_outers(el):
                area = abs(poly_area(ring))
                if area < 500:
                    continue
                land_polys.append(
                    {
                        "kind": "water",
                        "name": nm,
                        "area": round(area, 1),
                        "pts": ring,
                    }
                )

    # 4. Buildings inside Xiamen Island (skip buildings clipping Qianpu underpass OR 8-stage corridors)
    buildings = []
    skipped_underpass_bldgs = 0
    skipped_stage_bldgs = 0
    style_counts = Counter()
    for e in bldg["elements"]:
        geom = e.get("geometry", [])
        if len(geom) < 4:
            continue
        pts = [project(p["lat"], p["lon"]) for p in geom]
        if pts[0] != pts[-1]:
            continue
        pts = pts[:-1]
        if len(pts) < 3:
            continue
        cx = sum(p[0] for p in pts) / len(pts)
        cz = sum(p[1] for p in pts) / len(pts)
        if not (minx <= cx <= maxx and minz <= cz <= maxz):
            continue
        if not point_in_poly((cx, cz), island_poly):
            continue
        area = abs(poly_area(pts))
        if area < 16.0:
            continue
        spts = rdp(pts + [pts[0]], 1.2)[:-1]
        if len(spts) < 3:
            continue
        if len(underpass_pts) > 0:
            dc = float(np.min(np.hypot(underpass_pts[:, 0] - cx, underpass_pts[:, 1] - cz)))
            if dc < 65.0:
                min_vd = min(
                    float(np.min(np.hypot(underpass_pts[:, 0] - px, underpass_pts[:, 1] - pz)))
                    for px, pz in spts
                )
                if min_vd < 16.5:
                    skipped_underpass_bldgs += 1
                    continue
        if len(stage_corridor_pts) > 0:
            dc_s = np.hypot(stage_corridor_pts[:, 0] - cx, stage_corridor_pts[:, 1] - cz)
            if float(np.min(dc_s)) < 48.0:
                hit_stage = False
                for px, pz in spts:
                    dv = np.hypot(stage_corridor_pts[:, 0] - px, stage_corridor_pts[:, 1] - pz)
                    mi = int(np.argmin(dv))
                    if dv[mi] < float(stage_corridor_pts[mi, 2]):
                        hit_stage = True
                        break
                if not hit_stage:
                    # Also check edge midpoints so long walls cannot slice across road edge
                    for si in range(len(spts)):
                        mx = 0.5 * (spts[si][0] + spts[(si + 1) % len(spts)][0])
                        mz = 0.5 * (spts[si][1] + spts[(si + 1) % len(spts)][1])
                        dv = np.hypot(stage_corridor_pts[:, 0] - mx, stage_corridor_pts[:, 1] - mz)
                        mi = int(np.argmin(dv))
                        if dv[mi] < float(stage_corridor_pts[mi, 2]):
                            hit_stage = True
                            break
                if hit_stage:
                    skipped_stage_bldgs += 1
                    continue
        district = classify_district(cx, cz)
        style, height = infer_building_style_height(e.get("tags", {}), area, district)
        style_counts[style] += 1
        base_y = round(min(hmap.sample(p[0], p[1]) for p in spts), 2)
        buildings.append(
            {
                "cx": round(cx, 1),
                "cz": round(cz, 1),
                "base_y": base_y,
                "height": height,
                "style": style,
                "district": district,
                "pts": spts,
            }
        )

    # 5. Split into 500m x 500m chunks
    chunks: Dict[Tuple[int, int], dict] = defaultdict(
        lambda: {"roads": [], "buildings": [], "land": []}
    )
    for r in roads:
        keys = set()
        for x, z in r["pts"]:
            keys.add(chunk_key(x, z))
        # Also mark midpoint of long segments
        for i in range(len(r["pts"]) - 1):
            x1, z1 = r["pts"][i]
            x2, z2 = r["pts"][i + 1]
            dist = math.hypot(x2 - x1, z2 - z1)
            steps = max(1, int(dist / (CHUNK_SIZE * 0.45)))
            for s in range(1, steps):
                t = s / steps
                keys.add(chunk_key(x1 + (x2 - x1) * t, z1 + (z2 - z1) * t))
        # Owner chunk = first vertex chunk (prevents double-spawning road segments if needed)
        owner = chunk_key(r["pts"][0][0], r["pts"][0][1])
        chunks[owner]["roads"].append(r)

    for b in buildings:
        chunks[chunk_key(b["cx"], b["cz"])]["buildings"].append(b)

    for lp in land_polys:
        cx = sum(p[0] for p in lp["pts"]) / len(lp["pts"])
        cz = sum(p[1] for p in lp["pts"]) / len(lp["pts"])
        chunks[chunk_key(cx, cz)]["land"].append(lp)

    # Write clean outputs
    if CHUNKS_DIR.exists():
        shutil.rmtree(CHUNKS_DIR)
    CHUNKS_DIR.mkdir(parents=True, exist_ok=True)

    chunk_index = []
    total_chunk_bytes = 0
    for (cx, cz), data in sorted(chunks.items()):
        fname = f"chunk_{cx}_{cz}.json"
        payload = {
            "cx": cx,
            "cz": cz,
            "origin": [cx * CHUNK_SIZE, cz * CHUNK_SIZE],
            "size": CHUNK_SIZE,
            "roads": data["roads"],
            "buildings": data["buildings"],
            "land": data["land"],
        }
        p = CHUNKS_DIR / fname
        txt = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
        p.write_text(txt, encoding="utf-8")
        sz = p.stat().st_size
        total_chunk_bytes += sz
        chunk_index.append(
            {
                "cx": cx,
                "cz": cz,
                "file": f"res://resources/xiamen/chunks/{fname}",
                "roads": len(data["roads"]),
                "buildings": len(data["buildings"]),
                "land": len(data["land"]),
                "bytes": sz,
            }
        )

    # Landmark Godot coords
    lm_out = []
    for name, lat, lon, kind in LANDMARKS:
        x, z = project(lat, lon)
        lm_out.append({"name": name, "x": x, "z": z, "kind": kind})

    # Find exact drivable home spawn right on 演武大桥 / 鹭江道 coastal road near 厦门港
    home_target = next((lm for lm in lm_out if lm["kind"] == "home"), {"x": -1900.0, "z": 2700.0})
    best_spawn = {"x": home_target["x"], "y": 0.05, "z": home_target["z"], "fx": 0.7, "fz": 0.7}
    best_d2 = 1e18
    for r in roads:
        if r["class"] not in ("trunk", "primary", "secondary"):
            continue
        if r["elevation"] > 1.0:
            continue
        pts = r["pts"]
        for i in range(len(pts) - 1):
            x1, z1 = pts[i]
            x2, z2 = pts[i + 1]
            dx, dz = x2 - x1, z2 - z1
            l = math.hypot(dx, dz)
            if l < 8.0:
                continue
            mx, mz = 0.5 * (x1 + x2), 0.5 * (z1 + z2)
            d2 = (mx - home_target["x"]) ** 2 + (mz - home_target["z"]) ** 2
            if d2 < best_d2:
                best_d2 = d2
                best_pos_y = hmap.sample(mx, mz)
                best_spawn = {
                    "x": round(mx, 2),
                    "y": round(best_pos_y + 0.30, 2),
                    "z": round(mz, 2),
                    "fx": round(dx / l, 4),
                    "fz": round(dz / l, 4),
                    "road": r["name"],
                }

    def infer_lake_water_y(lpts: List[Tuple[float, float]]) -> float:
        cx_l = sum(p[0] for p in lpts) / len(lpts)
        cz_l = sum(p[1] for p in lpts) / len(lpts)
        ys_l = [hmap.sample(cx_l, cz_l)] + [hmap.sample(p[0], p[1]) for p in lpts[:: max(1, len(lpts) // 8)]]
        med_y = float(np.median(ys_l))
        if med_y < 5.0:
            return 0.21
        return round(float(np.percentile(ys_l, 30)) + 0.12, 2)

    # Overview file for HLOD island shell & dynamic minimap
    overview = {
        "scale": WORLD_SCALE,
        "chunk_size": CHUNK_SIZE,
        "bounds": {
            "min_x": round(minx, 1),
            "max_x": round(maxx, 1),
            "min_z": round(minz, 1),
            "max_z": round(maxz, 1),
        },
        "home_spawn": best_spawn,
        "island_polygon": island_poly,
        "islets": islets,
        "lakes": [
            {"name": lp["name"], "water_y": infer_lake_water_y(lp["pts"]), "pts": lp["pts"]}
            for lp in land_polys
            if lp["kind"] == "water" and lp["area"] > 8000.0
        ],
        "parks": [
            {"name": lp["name"], "pts": lp["pts"]}
            for lp in land_polys
            if lp["kind"] in ("forest", "park") and lp["area"] > 15000.0
        ],
        "beaches": [
            {"name": lp["name"], "pts": lp["pts"]}
            for lp in land_polys
            if lp["kind"] == "beach"
        ],
        "landmarks": lm_out,
        "radar_places": build_radar_places(),
        "major_roads": [
            {"name": r["name"], "class": r["class"], "width": r["width"], "pts": r["pts"]}
            for r in roads
            if r["class"] in ("trunk", "motorway", "primary", "runway") or r.get("stage_network")
        ],
    }
    ov_path = OUT_DIR / "xiamen_overview.json"
    ov_path.write_text(json.dumps(overview, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    manifest = {
        "scale": WORLD_SCALE,
        "ref_lat": REF_LAT,
        "ref_lon": REF_LON,
        "chunk_size": CHUNK_SIZE,
        "island_area_km2": round(island_area_km2, 2),
        "bounds_m": overview["bounds"],
        "counts": {
            "coast_pts": len(island_poly),
            "islets": len(islets),
            "roads": len(roads),
            "buildings": len(buildings),
            "land_polys": len(land_polys),
            "chunks": len(chunk_index),
        },
        "building_styles": dict(style_counts),
        "total_chunk_bytes": total_chunk_bytes,
        "overview_file": "res://resources/xiamen/xiamen_overview.json",
        "chunks": chunk_index,
    }
    man_path = OUT_DIR / "xiamen_manifest.json"
    man_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    build_map_roads()

    # 6. Render crisp verification preview PNG
    W, H = 1400, 1400
    pad = 500.0
    vx0, vx1 = minx - pad, maxx + pad
    vz0, vz1 = minz - pad, maxz + pad
    span = max(vx1 - vx0, vz1 - vz0)
    sc = (W - 60) / span
    ox = (W - (vx1 - vx0) * sc) * 0.5
    oz = (H - (vz1 - vz0) * sc) * 0.5

    def to_px(pt: Tuple[float, float]) -> Tuple[float, float]:
        return (ox + (pt[0] - vx0) * sc, oz + (pt[1] - vz0) * sc)

    img = Image.new("RGB", (W, H), (140, 198, 232))  # bright coastal ocean
    draw = ImageDraw.Draw(img)

    # 500m chunk grid
    gx0 = int(math.floor(vx0 / CHUNK_SIZE))
    gx1 = int(math.ceil(vx1 / CHUNK_SIZE))
    gz0 = int(math.floor(vz0 / CHUNK_SIZE))
    gz1 = int(math.ceil(vz1 / CHUNK_SIZE))
    for gx in range(gx0, gx1 + 1):
        p1 = to_px((gx * CHUNK_SIZE, vz0))
        p2 = to_px((gx * CHUNK_SIZE, vz1))
        draw.line([p1, p2], fill=(120, 180, 215), width=1)
    for gz in range(gz0, gz1 + 1):
        p1 = to_px((vx0, gz * CHUNK_SIZE))
        p2 = to_px((vx1, gz * CHUNK_SIZE))
        draw.line([p1, p2], fill=(120, 180, 215), width=1)

    # Background islets (Gulangyu etc.)
    for isl in islets:
        draw.polygon([to_px(p) for p in isl["pts"]], fill=(204, 216, 185), outline=(105, 145, 130))

    # Xiamen Island land
    draw.polygon([to_px(p) for p in island_poly], fill=(235, 236, 224), outline=(72, 132, 148))

    # Landuse polygons
    land_colors = {
        "forest": (132, 186, 118),
        "park": (158, 208, 138),
        "water": (110, 178, 220),
        "beach": (240, 218, 162),
    }
    for kind_order in ("park", "forest", "beach", "water"):
        for lp in land_polys:
            if lp["kind"] == kind_order:
                draw.polygon([to_px(p) for p in lp["pts"]], fill=land_colors[kind_order])

    # Buildings
    for b in buildings:
        col = (155, 168, 186) if b["style"] == "modern_glass" else (188, 182, 170)
        draw.polygon([to_px(p) for p in b["pts"]], fill=col)

    # Roads
    road_styles = {
        "secondary": ((150, 158, 168), 2),
        "tertiary": ((165, 172, 182), 2),
        "primary_link": ((236, 168, 72), 2),
        "trunk_link": ((60, 172, 120), 2),
        "primary": ((236, 168, 72), 3),
        "trunk": ((36, 164, 112), 4),
        "motorway": ((36, 164, 112), 5),
        "taxiway": ((110, 116, 128), 2),
        "runway": ((42, 48, 58), 7),
    }
    for cls in ("taxiway", "tertiary", "secondary", "primary_link", "trunk_link", "primary", "trunk", "motorway", "runway"):
        col, wd = road_styles[cls]
        for r in roads:
            if r["class"] == cls:
                draw.line([to_px(p) for p in r["pts"]], fill=col, width=wd)

    # Highlight occupied chunks faintly on border
    for lm in lm_out:
        px, py = to_px((lm["x"], lm["z"]))
        c = (230, 60, 50) if lm["kind"] == "home" else (28, 66, 128)
        draw.ellipse([px - 6, py - 6, px + 6, py + 6], fill=c, outline=(255, 255, 255), width=2)

    img.save(PREVIEW_PNG)

    print(f"Roads kept: {len(roads)}, Land polys: {len(land_polys)}, Buildings: {len(buildings)} (skipped {skipped_underpass_bldgs} underpass, {skipped_stage_bldgs} stage-corridor)")
    print(f"Building styles: {dict(style_counts)}")
    print(f"Chunks: {len(chunk_index)} ({total_chunk_bytes/1048576:.2f} MB JSON)")
    print(f"Overview: {ov_path} ({ov_path.stat().st_size/1024:.1f} KB)")
    print(f"Preview map: {PREVIEW_PNG}")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--map-only", action="store_true", help="Rebuild just the map from existing chunks")
    if parser.parse_args().map_only:
        build_map_roads()
    else:
        raise SystemExit(main())
