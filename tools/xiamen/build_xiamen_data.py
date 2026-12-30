#!/usr/bin/env python3
"""Process raw Xiamen Island OSM JSONs into 1:1, 500m-chunked Godot datasets."""

from __future__ import annotations

import argparse
import heapq
import json
import math
from collections import Counter, defaultdict
from pathlib import Path

from xiamen_geo import MAP, PREVIEWS, REF_LAT, REF_LON, WORLD_SCALE, project
from typing import Dict, List, Optional, Tuple

import numpy as np
import shapely as sh
from PIL import Image, ImageDraw

REPO_ROOT = Path(__file__).resolve().parents[2]
RAW_DIR = REPO_ROOT / "tools" / "xiamen" / "raw"
OUT_DIR = MAP
CHUNKS_DIR = OUT_DIR / "chunks"
PREVIEW_PNG = PREVIEWS / "xiamen_1to1_preview.png"

CHUNK_SIZE = 500.0  # meters per streaming chunk
SIMPLIFY_EPS_ROAD = 1.8  # meters (in 1:1 world space)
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

    axis = sh.LineString(xy_arr)
    station = np.r_[0, np.cumsum(np.linalg.norm(np.diff(xy_arr, axis=0), axis=1))]
    curb = np.array([s["hw"] + 1.4 for s in track_samples])

    def merge_target_y(x: float, z: float) -> float:
        # The trunk_link surface offset is 0.195..0.211 m vs 0.18 on the deck.
        return float(np.interp(axis.project(sh.Point(x, z)), station, y_arr)) - 0.06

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
        # Walk outwards from the designed centreline tie-in BEFORE chunking.
        # The outer edge emerges first, then the inner edge leaves the curb.
        # Later crossings of the same viaduct are on another level.
        points = sh.points(xy)
        s = sh.line_locate_point(axis, points)
        dist = sh.distance(points, axis)
        direction = 1 if dist[0] < dist[-1] else -1
        assert min(dist[0], dist[-1]) < 0.1
        lateral = dist - np.interp(s, station, curb)
        order = range(len(xy))[::direction]
        outer = next(i for i in order if lateral[i] >= -width / 2)
        inner = next(i for i in order if lateral[i] >= width / 2)
        tangent = xy[outer+1] - xy[outer-1]
        delta = xy[outer] - np.array(axis.interpolate(s[outer]).coords[0])
        side = 1 if tangent[0]*delta[1] > tangent[1]*delta[0] else -1
        # Match the local deck grade across the entire overlap, then ease
        # into the engineered arch rather than releasing a hard height cap.
        blend = np.clip((arc - arc[inner]) * direction / 90.0, 0, 1)
        blend = blend * blend * (3 - 2 * blend)
        deck = np.interp(s, station, y_arr) - 0.06
        ys = deck + blend * (ys - deck)
        return {
            "id": rid,
            "name": name,
            "class": "trunk_link",
            "width": width,
            "elevation": round(float(np.max(ys)), 1),
            "bridge": True,
            "preserve_y": True,
            "merge": [outer, inner, side],
            "stub": False,
            "oneway": True,
            "pts": [[round(float(p[0]), 2), round(float(p[1]), 2)] for p in xy],
            "ys": [round(float(v), 2) for v in ys],
        }

    out: List[dict] = []

    # --- 1. Yanwu Interchange Ramp 1: NW Yanwu Bridge -> outer sea sweep -> under elevated bridge -> Yanwu Rd ---
    # Diverges cleanly from mainline centerline just past Twin Towers start gantry (s=1368m),
    # crosses the curb at ~20 deg,
    # descends cleanly above water (y=1.95m), passes under elevated HuandaoMainTrack (y=7.60m),
    # and climbs smoothly onto Yanwu Rd (-4050.0, 6164.8).
    y_yanwu_r1 = hmap.sample(-4050.04, 6164.76) + 0.08
    r1_ctrl = [
        track_pt(1396.0, 0.0),
        track_pt(1428.0, 6.2),
        track_pt(1464.0, 12.8),
        track_pt(1512.0, 19.6),
        (-4245.0, 6238.0),
        (-4244.0, 6280.0),
        (-4225.0, 6311.0),
        (-4188.0, 6325.0),
        (-4147.0, 6312.0),
        (-4117.0, 6284.0),
        (-4095.0, 6244.0),
        (-4072.0, 6204.0),
        (-4050.04, 6164.76),
    ]

    def r1_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a <= 88.0:
            return ym
        if a < 316.0:
            return ym + (1.95 - ym) * _smoothstep01((a - 88.0) / 228.0)
        if a <= tot - 50.0:
            return 1.95
        return 1.95 + (y_yanwu_r1 - 1.95) * _smoothstep01((a - (tot - 50.0)) / 50.0)

    out.append(make_ramp(1178645236, "演武互通匝道", r1_ctrl, 6.8, r1_elev))

    # --- 2. Yanwu Interchange Ramp 2: Yanwu Rd -> under elevated bridge -> sea trumpet loop -> merge SE straight ---
    # Passes cleanly under elevated HuandaoMainTrack at y=1.95m (3.55m above sea, 4.53m below upper girder),
    # loops clockwise over the water while climbing smoothly to elevated bridge height (y=7.55m),
    # cruises cleanly outside the viaduct (+16..18m), and merges straight INTO HuandaoMainTrack's SE straight
    # (crossing the curb at ~18 deg; drive-area generation decides which exits to open).
    y_yanwu_r2 = hmap.sample(-4053.58, 6162.6) + 0.08
    r2_ctrl = [
        (-4053.58, 6162.6),
        (-4081.0, 6198.0),
        (-4110.0, 6236.0),
        (-4138.0, 6273.0),
        (-4161.0, 6295.0),
        (-4191.0, 6303.0),
        (-4218.0, 6289.0),
        (-4227.0, 6264.0),
        (-4218.0, 6241.0),
        (-4197.0, 6231.0),
        track_pt(1632.0, 18.2),
        track_pt(1696.0, 17.6),
        track_pt(1768.0, 18.6),
        track_pt(1852.0, 17.6),
        track_pt(1932.0, 15.0),
        track_pt(1980.0, 10.6),
        track_pt(2020.0, 4.8),
        track_pt(2056.0, 0.0),
    ]
    r2_preview = _catmull_rom_resample(r2_ctrl, step=5.0)
    r2_arc_p = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(r2_preview[:, 0]), np.diff(r2_preview[:, 1])))])
    half_r2 = len(r2_preview) // 2
    under_target = track_pt(1692.0, 0.0)
    over_target = track_pt(1710.0, 17.4)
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
    y_yanwu_r3 = hmap.sample(-4058.5, 6156.46) + 0.08
    r3_ctrl = [
        (-4058.5, 6156.46),
        (-4093.0, 6176.0),
        (-4134.0, 6179.0),
        track_pt(1572.0, -18.2),
        track_pt(1512.0, -14.8),
        track_pt(1464.0, -9.0),
        track_pt(1420.0, -3.2),
        track_pt(1388.0, 0.0),
    ]

    def r3_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a >= tot - 65.0:
            return ym
        return y_yanwu_r3 + (ym - y_yanwu_r3) * _smoothstep01(a / max(tot - 65.0, 1.0))

    out.append(make_ramp(1178645237, "演武互通匝道", r3_ctrl, 7.6, r3_elev))

    # --- 4. Yanwu Interchange Ramp 4: SE Yanwu Bridge -> Yanwu Rd (land-side off-ramp) ---
    y_yanwu_r4 = hmap.sample(-4045.92, 6166.26) + 0.08
    r4_ctrl = [
        track_pt(2056.0, 0.0),
        track_pt(2016.0, -5.2),
        track_pt(1972.0, -11.4),
        track_pt(1920.0, -16.2),
        track_pt(1844.0, -18.8),
        (-4038.0, 6246.0),
        (-4056.0, 6210.0),
        (-4045.92, 6166.26),
    ]

    def r4_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a <= 60.0:
            return ym
        return ym + (y_yanwu_r4 - ym) * _smoothstep01((a - 60.0) / max(tot - 60.0, 1.0))

    out.append(make_ramp(1178645234, "演武互通匝道", r4_ctrl, 7.2, r4_elev))

    # --- 5. Chenggong Interchange Flyover A: NW Yanwu Bridge -> sea climb -> flyover OVER bridge -> Chenggong Ave ---
    y_cg_a_end = hmap.sample(-4574.96, 5195.28) + 0.35
    cg_a_ctrl = [
        track_pt(104.0, 0.0),
        track_pt(148.0, 6.0),
        track_pt(192.0, 12.6),
        track_pt(260.0, 16.4),
        track_pt(364.0, 18.2),
        (-4888.0, 5248.0),
        (-4844.0, 5288.0),
        (-4790.0, 5308.0),
        (-4736.0, 5290.0),
        (-4660.0, 5246.0),
        (-4574.96, 5195.28),
    ]
    cg_a_prev = _catmull_rom_resample(cg_a_ctrl, step=6.0)
    cg_a_arc = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(cg_a_prev[:, 0]), np.diff(cg_a_prev[:, 1])))])
    cg_a_cross = track_pt(456.0, 0.0)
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

    cg_a = make_ramp(177861882, "成功大道互通匝道", cg_a_ctrl, 7.6, cg_a_elev, step=6.0)
    out.append(cg_a)

    # --- 6. Chenggong Interchange Flyover B: Chenggong Ave -> upper flyover OVER Flyover A & bridge -> sea merge SE ---
    y_cg_b_start = hmap.sample(-4585.42, 5189.02) + 0.35
    cg_b_ctrl = [
        (-4585.42, 5189.02),
        (-4670.0, 5224.0),
        (-4730.0, 5256.0),
        (-4784.0, 5304.0),
        (-4827.0, 5348.0),
        track_pt(616.0, 18.0),
        track_pt(728.0, 19.2),
        track_pt(848.0, 17.4),
        track_pt(904.0, 12.2),
        track_pt(948.0, 6.0),
        track_pt(992.0, 0.0),
    ]
    cg_b_prev = _catmull_rom_resample(cg_b_ctrl, step=6.0)
    cg_b_arc = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(cg_b_prev[:, 0]), np.diff(cg_b_prev[:, 1])))])
    cg_b_cross = track_pt(524.0, 0.0)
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

    cg_b = make_ramp(177861933, "成功大道互通匝道", cg_b_ctrl, 7.6, cg_b_elev, step=6.0)
    out.append(cg_b)

    # On the city bank each land ramp shares pavement with its flyover
    # before peeling away towards the two ends of connector 127162536.
    line_a, line_b = [sh.LineString(np.column_stack((r["pts"], r["ys"]))) for r in (cg_a, cg_b)]

    # --- 7. Chenggong Land Ramp SE (106281064): Chenggong Ave -> flush SE merge onto Yanwu Bridge ---
    cg_se_ctrl = [
        (-4574.96, 5195.28),
        (-4656.4, 5246.4),
        (-4724.2, 5292.4),
        (-4763.8, 5342.6),
        (-4769.8, 5376.0),
        (-4752.0, 5432.0),
        track_pt(704.0, -16.8),
        track_pt(760.0, -12.0),
        track_pt(808.0, -5.6),
        track_pt(852.0, 0.0),
    ]

    def cg_se_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a >= tot - 56.0:
            return ym
        shared = line_a.interpolate(line_a.project(sh.Point(x, z))).z
        connector = hmap.sample(-4749.54, 5317.44) + 0.35
        if a < 220:
            return shared + (connector - shared) * _smoothstep01((a - 170) / 50)
        return connector + (ym - connector) * _smoothstep01((a - 220) / (tot - 290))

    out.append(make_ramp(106281064, "成功大道互通匝道", cg_se_ctrl, 7.6, cg_se_elev, step=6.0))

    # --- 8. Chenggong Land Ramp NW (127162577): Chenggong Ave -> flush NW merge onto Yanwu Bridge ---
    y_cg_nw_start = hmap.sample(-4551.66, 5168.22) + 0.35
    cg_nw_ctrl = [
        (-4551.66, 5168.22),
        (-4637.2, 5206.2),
        (-4726.8, 5240.4),
        (-4796.6, 5251.2),
        (-4844.4, 5229.4),
        track_pt(348.0, -16.8),
        track_pt(296.0, -12.0),
        track_pt(252.0, -5.6),
        track_pt(212.0, 0.0),
    ]

    def cg_nw_elev(a: float, tot: float, x: float, z: float) -> float:
        ym = merge_target_y(x, z)
        if a >= tot - 56.0:
            return ym
        shared = line_b.interpolate(line_b.project(sh.Point(x, z))).z
        shared += (y_cg_nw_start - shared) * (1 - _smoothstep01(a / 45))
        connector = hmap.sample(-4796.65, 5251.11) + 0.35
        if a < 258:
            return shared + (connector - shared) * _smoothstep01((a - 155) / 103)
        return connector + (ym - connector) * _smoothstep01((a - 268) / (tot - 328))

    out.append(make_ramp(127162577, "成功大道互通匝道", cg_nw_ctrl, 7.6, cg_nw_elev, step=6.0))

    # --- 9. Yanwu Bridge continuous coastal backdrop for Race Stages (s = 0..2690m) ---
    # Split into 5 overlapping ~540m spans so every chunk streams its own local viaduct cleanly.
    # Skipped in Free Roam (HuandaoMainTrack builds the full 22m ring road) and dynamically
    # clipped around active Race Stages so un-raced halves of Yanwu Bridge never vanish into the sea.
    backdrop_spans = [
        (9000900, 0.0, 552.0),
        (9000901, 540.0, 1092.0),
        (9000902, 1080.0, 1632.0),
        (9000903, 1620.0, 2172.0),
        (9000904, 2160.0, 2690.0),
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
        (-1782.2, 3131.8),
        (-1824.0, 3157.2),
        (-1857.0, 3177.2),
        (-1896.4, 3204.8),
        (-1944.0, 3251.4),
        (-1976.4, 3294.2),
        (-1998.4, 3334.6),
        (-2015.0, 3367.8),
    ]
    sb_y0 = 37.6
    sb_y1 = 46.0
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
        (-1995.4, 3360.6),
        (-1980.0, 3327.2),
        (-1956.0, 3296.0),
        (-1928.4, 3264.0),
        (-1882.4, 3219.6),
        (-1849.0, 3192.2),
        (-1819.6, 3172.0),
        (-1775.6, 3148.2),
    ]
    nb_y0 = 43.2
    nb_y1 = 37.0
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
        (-2072.8, 3207.0),
        (-2057.0, 3220.4),
        (-2043.4, 3232.0),
        (-2024.2, 3243.8),
        (-2008.2, 3256.4),
        (-1992.6, 3279.4),
        (-1995.8, 3294.6),
        (-2008.8, 3326.8),
        (-2013.8, 3342.8),
        (-2011.4, 3360.8),
    ]
    rm_y0 = hmap.sample(*ramp_ctrl[0]) + 0.10
    rm_y1 = hmap.sample(*ramp_ctrl[-1]) + 0.12

    def ramp_elev(a: float, tot: float) -> float:
        if a <= 104.0:
            return rm_y0 + (43.0 - rm_y0) * _smoothstep01(a / 104.0)
        return 43.0 + (rm_y1 - 43.0) * _smoothstep01((a - 104.0) / max(tot - 104.0, 1.0))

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
        ys = [round(hmap.sample(x, z), 2) if hmap else 0.0 for x, z in out_pts]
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


def align_northern_bridges(roads: List[dict], hmap: HeightSampler) -> None:
    """Give the northern viaducts their OSM levels, including across way splits.

    DEM is a ground datum. A separate arch per way used to drop a flyover
    back into the lower street every time its OSM ID changed. Propagate a
    maximum 10% approach grade along connected roads only, never across an
    XZ intersection. The southern stage and tunnel profiles are independent.
    """
    adjacent = defaultdict(list)
    deck = {}
    for road in roads:
        if road["class"] in ("apron", "taxiway", "runway"):
            continue
        pts = road["pts"]
        for a, b in zip(pts, pts[1:]):
            if max(a[1], b[1]) < 0:
                loss = math.dist(a, b) * 0.10
                adjacent[a].append((b, loss))
                adjacent[b].append((a, loss))
        if road["bridge"] and max(p[1] for p in pts) < -300:
            for pt in pts:
                target = hmap.sample(*pt) + road["elevation"]
                deck[pt] = max(deck.get(pt, 0), target)
    queue = [(-height, pt) for pt, height in deck.items()]
    heapq.heapify(queue)
    while queue:
        neg_y, pt = heapq.heappop(queue)
        if -neg_y < deck[pt]:
            continue
        for neighbour, loss in adjacent[pt]:
            height = -neg_y - loss
            if height > deck.get(neighbour, 0):
                deck[neighbour] = height
                heapq.heappush(queue, (-height, neighbour))
    for road in roads:
        for i, pt in enumerate(road["pts"]):
            if pt in deck:
                road["ys"][i] = max(road["ys"][i], round(deck[pt], 2))


def limit_street_grades(roads):
    """Carve DEM spikes without welding flyovers to the street below.

    Propagate only along shared road nodes. Lowering the high side keeps
    existing tunnel clearances and does not raise an approach through a deck.
    """
    streets = [r for r in roads if not r["bridge"] and r["class"] not in ("runway", "apron", "taxiway")]
    heights = {}
    edges = defaultdict(list)
    for road in streets:
        for pt, y in zip(road["pts"], road["ys"]):
            heights[pt] = min(y, heights.get(pt, y))
        for a, b in zip(road["pts"], road["pts"][1:]):
            rise = 0.175 * math.dist(a, b)
            edges[a].append((b, rise))
            edges[b].append((a, rise))
    queue = [(y, p) for p, y in heights.items()
             if any(y + rise < heights[q] for q, rise in edges[p])]
    heapq.heapify(queue)
    while queue:
        y, p = heapq.heappop(queue)
        if y > heights[p]:
            continue
        for q, rise in edges[p]:
            if y + rise < heights[q]:
                heights[q] = y + rise
                heapq.heappush(queue, (y + rise, q))
    for road in streets:
        road["ys"] = [round(heights[p], 2) for p in road["pts"]]


def fit_hubin_interchange(streets):
    """Hubin West (OSM layer 1) passes below the two layer 2 loops
    and above the local approaches to Hubin North. Fit game clearances
    along complete bridge chains, including the split at the north bank.
    """
    roads = {r["id"]: r for r in streets}
    lower, upper = 17.6, 25.8

    def grade(wid, start, end, profile):
        r = roads[wid]
        s = np.r_[0., np.cumsum(np.linalg.norm(np.diff(r["pts"], axis=0), axis=1))]
        stations = [0., *(t for t, h in profile), s[-1]]
        levels = [r["ys"][0] if start is None else start, *(h for t, h in profile),
                  r["ys"][-1] if end is None else end]
        assert np.all(np.diff(stations) > 0)
        r.update(ys=np.interp(s, stations, levels).round(2).tolist(), preserve_y=True)

    grade(395908110, None, None, [(225, lower), (319, lower)])
    grade(474170724, None, lower, [(110, lower)])
    grade(307466292, lower, None, [(62, lower)])
    grade(127162393, None, 23., [(110, lower), (202, lower), (424, 23.)])
    grade(177861876, 23., None, [(35, 23.)])
    for wid in (177861892, 177861898):
        r = roads[wid]
        r.update(ys=np.interp([-p[0] for p in r["pts"]],
                              [5300, 5340, 5390, 5460], [upper, upper, upper, 23.]).round(2).tolist(),
                 preserve_y=True)
    grade(127162306, None, upper, [(216, upper)])
    grade(177861890, upper, None, [(124, upper)])


def fit_street_links(streets):
    """Restore shared heights where bridge and portal fitting moved only one arm."""
    roads = {r["id"]: r for r in streets}

    def axis(r):
        return sh.LineString(np.column_stack((r["pts"], r["ys"])))

    # Near the western Xianyue interchange the three-lane decks are
    # 12.8 m wide on axes only 6 m apart. Move both carriageways and
    # their linked ramps together, tapering to the existing outer nodes.
    for wid in (106281057, 472104818):
        roads[wid].update(width=12.8, lanes=3)
    shifted = {}
    for sign, group in ((1, (472104816, 106281057, 472104829, 472104820, 128827174)),
                        (-1, (431528750, 472104818, 128827181, 179613783))):
        for wid in group:
            for x, z in roads[wid]["pts"]:
                dz = np.interp(x, [-3800, -3663, -3580, -3460, -3370, -3190],
                               [0., 2.35, 2.1, 3.85, 3.1, 0.])
                if dz:
                    shifted[x, z] = (x, round(float(z + sign*dz), 2))
    for r in streets:
        r["pts"] = [shifted.get(tuple(p), p) for p in r["pts"]]
        for key in ("prev", "next"):
            if key in r:
                r[key] = shifted.get(tuple(r[key]), r[key])

    # Single-lane branches running beside the Chenggong frontage road.
    # Keep the rising outside lane clear until the bridge has headroom.
    for wid in (761103010, 761103014, 474164518):
        roads[wid].update(width=5.6, lanes=1)
    for wid in (761103010, 761103019):
        r = roads[wid]
        for i, (x, z) in enumerate(r["pts"]):
            shift = np.interp(z, [-1320, -1255, -1238, -1220], [0., 2.35, .8, 0.])
            r["pts"][i] = (round(float(x-shift), 2), z)

    # Xianyue, Chenggong and Huoju North: the slip road shares the crown of the
    # viaduct until the full width of the two pavements has separated.
    for main, slip, step in ((472104816, 472104829, -1), (431528750, 474164510, -1),
                             (472104816, 472104820, -1), (431528750, 128827181, 1),
                             (472104816, 128827174, -1), (431528750, 179613783, 1),
                             (177498688, 761103010, 1), (761103010, 761103014, 1),
                             (773644008, 773644012, 1)):
        trunk, link = roads[main], roads[slip]
        line = axis(trunk)
        for i, xy in enumerate(link["pts"][::step]):
            p = sh.Point(xy)
            gap = line.distance(p) - (trunk["width"] + link["width"])*.5
            if gap > 2. or (i == len(link["pts"])-1 and slip not in (472104820, 128827181)):
                break
            j = i if step == 1 else -1-i
            blend = _smoothstep01((gap + .5) / 2.5)
            y = line.interpolate(line.project(p)).z
            link["ys"][j] = round(y + (link["ys"][j]-y)*blend, 2)

    # At the east end of Xianyue, wide default ribbons put two ramps
    # underneath their own elevated road. Give each a single lane between
    # the through lanes and frontage road before starting the descent.
    for wid in (129281109, 129281164, 106281060):
        roads[wid].update(width=9.2, lanes=2)
    frontage = roads[129281109]
    for i, (x, z) in enumerate(frontage["pts"]):
        shift = np.interp(x, [2469, 2517, 2570, 2600, 2650], [0., 2.7, 3.6, 3.6, 0.])
        frontage["pts"][i] = (x, round(float(z-shift), 2))
    side = roads[281268634]["pts"]
    side[-1] = min(frontage["pts"], key=lambda p: math.dist(p, side[-1]))
    for main, slip, surface, step in ((177694926, 129281183, 129281109, 1),
                                      (177861873, 129281192, 129281164, -1)):
        upper, lower, link = axis(roads[main]), axis(roads[surface]), roads[slip]
        link.update(width=5.6, lanes=1, bridge=True, preserve_y=True)
        pts = link["pts"][::step]
        d = np.r_[0., np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
        levels = [upper.interpolate(upper.project(sh.Point(pts[2]))).z,
                  lower.interpolate(lower.project(sh.Point(pts[-3]))).z]
        for i, (xy, s) in enumerate(zip(pts, d)):
            p = sh.Point(xy)
            top = upper.interpolate(upper.project(p))
            bottom = lower.interpolate(lower.project(p))
            j = i if step == 1 else -1-i
            if i and i < len(pts)-1:
                offset = min(1., s/32., (d[-1]-s)/28.)
                z = top.y - step*8.15
                if d[-1]-s < 28:
                    z = bottom.y + offset*(z-bottom.y)
                else:
                    z = top.y + offset*(z-top.y)
                link["pts"][j] = (xy[0], round(z, 2))
            if i <= 2:
                y = top.z
            elif i >= len(pts)-3:
                y = bottom.z
            else:
                y = np.interp(s, [d[2], d[-3]], levels)
            link["ys"][j] = round(float(y), 2)

    # One block south of Huoju East. Hold the underground passage level
    # through the T and ease the three surface approaches into it.
    north, west, south = (roads[k] for k in (1449314187, 1451413303, 1586866166))
    h = north["ys"][-1]
    for r, i in ((north, -2), (west, -1)):
        r["ys"][i-2:i] = [round(h+4.25, 2), round(h+1.9, 2)]
        r["ys"][i] = h
        p, q = np.asarray(r["pts"][i]), np.asarray(r["pts"][i-1])
        pad = p + (q-p)*(5.5/math.dist(p, q))
        if "portal_nodes" in r:
            r["portal_nodes"] = [j + (j >= len(r["pts"])+i) for j in r["portal_nodes"]]
        r["pts"].insert(i, tuple(pad.round(2).tolist()))
        r["ys"].insert(i, h)
    south["ys"][2] = round(h+2.75, 2)
    for wid in (715353451, 1449314190):
        r = roads[wid]
        r["ys"][2] = round(r["ys"][0]+2.75, 2)


def grade_street_junctions(streets, bores, stages, coast):
    """Give ordinary at-grade intersections a short shared landing.

    The DEM agrees at the shared node but not across the width of a sloping
    street. Fit the touching arms together. Keep the engineered corridors,
    tunnel roofs, bridge approaches and isolated XZ crossings untouched.
    """
    blocked = [sh.LineString(r["pts"]) for r in bores]
    blocked += [sh.LineString(np.asarray(s["pts"])[:, [0, 2]]) for s in stages]
    blocked.append(sh.LineString([(p["x"], p["z"]) for p in coast]))
    ordinary = []
    for r in streets:
        if (r["bridge"] or r.get("preserve_y") or r.get("portal_nodes") or "merge" in r
                or "abutment" in r or "shared_left" in r or "mouths" in r
                or r["class"] in ("runway", "apron", "taxiway")):
            blocked.append(sh.LineString(r["pts"]))
        else:
            ordinary.append(r)
    index = sh.STRtree(blocked)
    arms = defaultdict(list)
    for r in ordinary:
        for i, p in enumerate(r["pts"]):
            for j in (i-1, i+1):
                if 0 <= j < len(r["pts"]):
                    arms[(*p, r["ys"][i])].append((r, i, j))
    pads = {}
    count = 0
    for (x, z, _), branches in arms.items():
        p = (x, z)
        if len(branches) < 3 or index.query(sh.Point(p), "dwithin", distance=48).size:
            continue
        vectors = np.asarray([r["pts"][j] for r, i, j in branches])-p
        length = np.linalg.norm(vectors, axis=1)
        unit = vectors/length[:, None]
        sine = np.sqrt(np.maximum(0, 1-(unit @ unit.T)**2))
        width = np.array([r["width"]*.5 for r, i, j in branches])
        reach = np.where(sine > .45, (width+.6)/np.maximum(sine, .6), 0).max(1)
        slopes = np.array([abs(r["ys"][i]-r["ys"][j]) for r, i, j in branches])/length
        if np.max(slopes*np.minimum(length, reach)) < .22:
            continue
        count += 1
        for (r, i, j), d in zip(branches, reach):
            if d:
                pads[r["id"], i, j] = min(d, 12.)

    # Insert the edge of each landing on the original centreline. Short
    # stretches between two nearby junctions share one continuous landing.
    graph = defaultdict(list)
    initial = {}
    for r in ordinary:
        pts, ys = r["pts"], r["ys"]
        out = [(*pts[0], ys[0])]
        initial[out[0]] = ys[0]
        for i, (p, q) in enumerate(zip(pts, pts[1:])):
            length = math.dist(p, q)
            a = pads.get((r["id"], i, i+1), 0.)
            b = pads.get((r["id"], i+1, i), 0.)
            stops = [d for d in (a, length-b) if 1 < d < length-1] if length-a-b > 1 else []
            last = 0.
            for d in stops+[length]:
                v = tuple(q) if d == length else tuple(round(x+(y-x)*d/length, 2) for x, y in zip(p, q))
                v = (*v, ys[i+1] if d == length else ys[i]+(ys[i+1]-ys[i])*d/length)
                u = out[-1]
                flat = last < a or d > length-b
                # Preserve the existing grade budget on the rest of the hill.
                rise = (.006 if flat else .176) * math.dist(u[:2], v[:2])
                graph[u].append((v, rise))
                graph[v].append((u, rise))
                initial[v] = v[2]
                out.append(v)
                last = d
        r["pts"] = out

    # Propagate both the uphill and downhill constraints. Their midpoint
    # reduces cuts on one side and fill on the other. Do not displace a
    # protected junction or a crossing that already has separate levels.
    def envelope(sign):
        h = {v: sign*y for v, y in initial.items()}
        heap = [(h[p], p) for p in h if any(h[p]+rise < h[q] for q, rise in graph[p])]
        heapq.heapify(heap)
        while heap:
            y, p = heapq.heappop(heap)
            if y > h[p]:
                continue
            for q, rise in graph[p]:
                if y+rise < h[q]:
                    h[q] = y+rise
                    heapq.heappush(heap, (h[q], q))
        return h

    lo, hi = envelope(1), envelope(-1)
    for p, y in initial.items():
        target = .5*(lo[p]-hi[p])
        if abs(target-y) > .005:
            gap = index.geometries[index.nearest(sh.Point(p[:2]))].distance(sh.Point(p[:2]))
            initial[p] += np.clip(target-y, -1.5, 1.5)*_smoothstep01((gap-25)/20)
    # Tapering near protected areas can steepen a neighbouring span.
    # Propagate the remaining budget back towards the original profile.
    for sign in (1, -1):
        queue = [(sign*y, p) for p, y in initial.items() if graph[p]]
        heapq.heapify(queue)
        while queue:
            y, p = heapq.heappop(queue)
            if y > sign*initial[p]:
                continue
            for q, _ in graph[p]:
                rise = max(abs(q[2]-p[2]), .176*math.dist(p[:2], q[:2]))
                limit = max(y+rise, sign*q[2])
                if sign*initial[q] > limit:
                    initial[q] = sign*limit
                    heapq.heappush(queue, (limit, q))
    for r in ordinary:
        r["ys"] = [round(float(initial[p]), 2) for p in r["pts"]]
        r["pts"] = [p[:2] for p in r["pts"]]
    print(f"Graded {count} street junctions outside the race and bridge corridors")


def fit_chenggong_forks(roads):
    """Keep both forks level across the gore and clear of the roads below."""
    by_id = {r["way_id"]: r for r in roads}
    # The southbound fork is 34 m farther inland. Follow its lower
    # landing with BOTH main decks before the climb over Siming South.
    east, west = by_id[127162482], by_id[179613788]
    line = sh.LineString(east["pts"])
    fork = line.project(sh.Point(west["pts"][-1]))
    dist = np.r_[0., np.cumsum(np.linalg.norm(np.diff(east["pts"], axis=0), axis=1))]
    east["ys"][:7] = np.interp(dist[:7], [0., fork, 50., 80., dist[6]],
                               [east["ys"][0], west["ys"][-1], 13.82, 16.35, east["ys"][6]]).round(2).tolist()
    west["ys"][:-1] = np.interp(sh.line_locate_point(line, sh.points(west["pts"][:-1])),
                                dist, east["ys"]).round(2).tolist()
    for main, slip, step in ((127162482, 127162514, 1), (179613788, 179613785, -1)):
        trunk, branch = by_id[main], by_id[slip]
        axis = sh.LineString(np.column_stack((trunk["pts"], trunk["ys"])))
        pts = np.asarray(branch["pts"][::step])
        arc = np.r_[0, np.linalg.norm(np.diff(pts, axis=0), axis=1).cumsum()]
        # On the return side the lower ramp used to run into the edge
        # of the upper deck before there was headroom to pass underneath.
        if step < 0:
            tangent = np.gradient(pts, axis=0)
            normal = tangent[:, ::-1] * [1, -1] / np.linalg.norm(tangent, axis=1)[:, None]
            pts += normal * np.interp(arc, [0, 35, 54, 72, 90], [0, 2.4, 2.4, 1.3, 0])[:, None]
            branch["pts"][::step] = list(map(tuple, pts.round(2).tolist()))
        join = 34.0 if step > 0 else 48.0
        for i, (p, d) in enumerate(zip(pts, arc)):
            if d >= join + 36:
                break
            j = i if step > 0 else -1-i
            shared = axis.interpolate(axis.project(sh.Point(p))).z
            blend = _smoothstep01((d - join) / 36)
            branch["ys"][j] = round(shared + (branch["ys"][j] - shared) * blend, 2)

    # The two carriageways of Siming South Road intersect each slip road
    # on the ground. Share a short landing across the entire junction,
    # including the far edges of the two transverse asphalt ribbons.
    siming = {p for road in roads if road["name"] == "思明南路" for p in road["pts"]}
    for wid in (127162548, 179613769):
        link = by_id[wid]
        nodes = [(p, h) for p, h in zip(link["pts"], link["ys"]) if p in siming]
        assert len(nodes) == 2, "Check the slip road crossing on Siming South Road"
        crossing = np.mean([p for p, h in nodes], axis=0)
        y = sum(h for p, h in nodes) / len(nodes)
        for road in roads:
            if road["bridge"] or not any(math.dist(p, crossing) < 34 for p in road["pts"]):
                continue
            for i, p in enumerate(road["pts"]):
                weight = _smoothstep01((math.dist(p, crossing) - 18) / 16)
                road["ys"][i] = round(y + (road["ys"][i] - y) * weight, 2)


def fit_dongdu_forks(roads):
    """Fit the four one-way links on the Dongdu overpass to one longitudinal grade."""
    by_id = {r["way_id"]: r for r in roads}
    east, west = by_id[179613790], by_id[179613789]
    start, end = np.asarray(east["pts"])[[0, -1]]
    axis = (end - start) / np.linalg.norm(end - start)
    normal = axis[::-1] * [-1, 1]
    fork = by_id[912621820]["pts"][0]
    assert fork in west["pts"]
    split = (fork - start) @ axis
    # Clear S6 including its tall collision walls and ease into both abutments.
    east["ys"][-1] = by_id[912621818]["ys"][-1] = by_id[179613759]["ys"][0] = 23.45
    west["ys"][0] = by_id[127162264]["ys"][-1] = 23.7
    for wid in (179613759, 127162264):
        by_id[wid].update(lanes=1, width=5.4)
    # Each ramp occupies a single lane before the two pairs of forks
    # converge. Keep a clear central barrier and both shared OSM nodes.
    # Offsets in metres from the eastbound chord, indexed west to east.
    profiles = {
        179613790: (2.45, 6.05, 6.75, 4.75),
        912621818: (8.2, 10.8, 10.9, 7.0),
        912621820: (-4.45, -0.85, -0.15, -2.15),
        179613789: (-9.2, -5.6, -4.6, -2.9),
    }
    for wid, offsets in profiles.items():
        r = by_id[wid]
        p = np.asarray(r["pts"])
        s = (p - start) @ axis
        # The westbound through lane continues past the other three links.
        lo = np.flatnonzero(s < 0)[0] if wid == 912621820 else np.argmin(s)
        hi = r["pts"].index(fork) if wid == 179613789 else np.argmax(s)
        offset = (p - start) @ normal
        if wid == 912621820:
            offset[lo] = -7.0
        between = (s >= s[lo]) & (s <= s[hi])
        offset[between] = np.interp(s[between], [s[lo], 16, 65, 94, 125, s[hi]],
                                    [offset[lo], *offsets, offset[hi]])
        p[between] = start + s[between, None]*axis + offset[between, None]*normal
        r["pts"] = list(map(tuple, p.round(2).tolist()))
        r.update(width=5.4, preserve_y=True)
        grade_s = [s[lo], 60, 100, split]
        grade_y = [r["ys"][lo], 16.75, 20.65, 22.95]
        end_idx = np.argmax(s)
        if s[end_idx] > split:
            grade_s.append(s[end_idx])
            grade_y.append(r["ys"][end_idx])
        for i in np.flatnonzero(s >= s[lo]):
            r["ys"][i] = round(float(np.interp(s[i], grade_s, grade_y)), 2)
    by_id[912621820]["ys"][0] = west["ys"][west["pts"].index(fork)]
    for wid in (912621796, 912621817, 912621821, 912621822, 912621823):
        by_id[wid].update(lanes=1, width=7.0)
    # Keep the surface roads beside the rising decks until there is
    # clearance below. All their original junction nodes stay in place.
    by_id[127162572].update(lanes=2, width=9.2)
    for wid, ids, limits in ((912621821, slice(1, 6), (14.8, 15.4, 15.5, 14.9, 10.9)),
                             (127162572, slice(-3, -1), (-17.0, -17.0))):
        r = by_id[wid]
        p = np.asarray(r["pts"][ids])
        p += (limits - (p-start) @ normal)[:, None]*normal
        r["pts"][ids] = list(map(tuple, p.round(2).tolist()))
    # The lower slip roads share asphalt at both ends. Seat them on
    # a common landing until their carriageways separate.
    for wid, section in ((127162560, slice(4, 13)), (912621821, slice(None)),
                         (912621822, slice(None)), (912621817, slice(0, 1))):
        r = by_id[wid]
        r["ys"][section] = [10.51] * len(r["ys"][section])
    by_id[127162572]["ys"][1:4] = [13.33, 13.17, 12.06]


def fit_bridge_approaches(roads, lane_counts):
    """Size split carriageways per direction and join the last deck to its approach."""
    bridge_nodes = {p for r in roads if r["bridge"] for p in (r["pts"][0], r["pts"][-1])}
    # The two successive slip roads continue alongside the Chenggong decks
    # before joining the surface network at the far end of the interchange.
    approaches = {127162473, 183328706, 127162478, 127162516}
    # At the Siming South overpass the simplified centre lines approach
    # within 7.9 m. Ease both out by up to 1.3 m to fit two 9.2 m decks
    # and their median parapets. Keep the four junction coordinates fixed.
    pair = [r for r in roads if r["way_id"] in (127162482, 179613788)]
    if len(pair) == 2:
        axes = [sh.LineString(r["pts"]) for r in pair]
        for r, opposite in zip(pair, axes[::-1]):
            p = np.asarray(r["pts"])
            delta = sh.distance(sh.points(p), opposite)
            lateral = np.clip((10.5 - delta) / 2, 0, 1.3)
            tangent = np.gradient(p, axis=0)
            normal = tangent[:, ::-1] * [-1, 1] / np.linalg.norm(tangent, axis=1)[:, None]
            p += normal * lateral[:, None]
            p[1:-1] = (p[:-2] + 2*p[1:-1] + p[2:]) / 4
            r["pts"][1:-1] = list(map(tuple, p[1:-1].round(2).tolist()))
        fit_chenggong_forks(roads)
    ends = defaultdict(list)
    for r in roads:
        pts = r["pts"]
        if not (r["bridge"] or r["way_id"] in approaches or
                any(p in bridge_nodes for p in pts)):
            continue
        if r["oneway"]:
            lanes = lane_counts.get(r["way_id"])
            if not lanes and r["bridge"]:
                lanes = 1 if r["class"].endswith("_link") else 2
            if lanes:
                r["width"] = round(min(r["width"], max(7.0, 2.0 + 3.6 * lanes)), 1)
                r["lanes"] = lanes
        for end in (0, -1):
            if pts[end] in bridge_nodes:
                ends[pts[end]].append((r, end))

    if any(r["way_id"] == 179613790 for r in roads):
        fit_dongdu_forks(roads)
    for group in ends.values():
        # OSM splits a way at the abutment. Remove the 35 cm bridge bias
        # there, but never flatten levels which merely cross in plan.
        low = min(r["ys"][i] for r, i in group)
        for r, i in group:
            if r["bridge"] and r["ys"][i] - low <= 0.40:
                r["ys"][i] = low
        if len(group) != 2:
            continue
        (a, i), (b, j) = group
        if a["class"] == b["class"] and a["width"] == b["width"] and i != j:
            for road, end, other in ((a, i, b), (b, j, a)):
                road["prev" if end == 0 else "next"] = other["pts"][-2 if end == 0 else 1]
            if a["class"] == "trunk" and a["bridge"] != b["bridge"]:
                approach, end = (b, j) if a["bridge"] else (a, i)
                approach["abutment"] = end


ROAD_WIDTHS = {
    "trunk": 22.0,
    "motorway": 24.0,
    "trunk_link": 13.0,
    "motorway_link": 13.0,
    "primary": 18.0,
    "primary_link": 12.0,
    "secondary": 15.0,
    "tertiary": 13.0,
    "secondary_link": 10.5,
    "tertiary_link": 9.0,
    "residential": 8.0,
    "unclassified": 9.0,
    "living_street": 6.5,
    "service": 6.0,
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
    ("厦门站", 24.47033, 118.11110, "cbd"),
    ("胡里山炮台", 24.43154, 118.10158, "fort"),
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
    # Island neighbourhoods, transit stops and sites. OSM nodes from the same
    # Geofabrik Fujian extract as xiamen_streets.json (2026-12-28), polygons
    # from the local xiamen_extra and xiamen_buildings extracts.
    ("万翔物流园", 24.554973, 118.123197, 0, 0),  # n7933339012
    ("海堤公园", 24.552743, 118.103965, 0, 0),  # w534686043
    ("嘉福", 24.552029, 118.111179, 0, 0),  # n8410990839
    ("万翔商务中心", 24.550867, 118.120638, 0, 0),  # n3333949313
    ("高崎社", 24.550565, 118.105676, 0, 0),  # n12586921915
    ("高崎工业区", 24.547385, 118.121294, 0, 0),  # n9882846481
    ("T4航站楼", 24.546461, 118.142086, 0, 0),  # w326732171
    ("高崎新村", 24.545947, 118.118873, 0, 0),  # n7933344096
    ("高崎避风坞", 24.543816, 118.101235, 0, 0),  # n7936707680
    ("高崎", 24.540633, 118.111779, 0, 0),  # n4525575521
    ("五缘学村", 24.539559, 118.154093, 0, 0),  # n13392842772
    ("T3航站楼", 24.537028, 118.126327, 0, 0),  # w164670546
    ("埭辽水库", 24.534177, 118.135360, 0, 0),  # w51807899
    ("五通客运码头", 24.532893, 118.187182, 0, 0),  # n8410717388
    ("围里", 24.532072, 118.141090, 0, 0),  # n12431790045
    ("石湖山", 24.531542, 118.089084, 0, 0),  # n7615532800
    ("高殿", 24.531008, 118.104717, 0, 0),  # n10197134528
    ("五通会展中心", 24.530742, 118.187852, 0, 0),  # n8410724979
    ("殿前", 24.528476, 118.111608, 0, 0),  # n4525575071
    ("县后社", 24.528324, 118.147930, 0, 0),  # n12431790049
    ("林后社", 24.528259, 118.131279, 0, 0),  # n10814860238
    ("神山", 24.528073, 118.106869, 0, 0),  # n7936879716
    ("象屿保税区", 24.527447, 118.085518, 0, 0),  # n8170336771
    ("翔鹭花城", 24.527175, 118.098829, 0, 0),  # n8410990959
    ("钟宅", 24.526721, 118.168212, 0, 0),  # n7089628604
    ("寨上社", 24.526674, 118.095296, 0, 0),  # n10197134529
    ("坂上社", 24.526486, 118.141887, 0, 0),  # n12431790046
    ("五通灯塔公园", 24.526136, 118.186697, 0, 0),  # n8410725040
    ("湖里创新园", 24.525585, 118.151327, 0, 0),  # n8914223656
    ("安兜社", 24.523862, 118.131456, 0, 0),  # n10777184777
    ("台贸中心", 24.523830, 118.101942, 0, 0),  # n1410812009
    ("长乐村", 24.522908, 118.098130, 0, 0),  # n8478468514
    ("凤头社", 24.522775, 118.190301, 0, 0),  # n5903076775
    ("尚忠社", 24.522738, 118.145151, 0, 0),  # n12431790047
    ("坂尚", 24.522030, 118.141953, 0, 0),  # n8914223654
    ("坂美社", 24.521524, 118.177288, 0, 0),  # n13094425697
    ("安兜", 24.520479, 118.133609, 0, 0),  # n8914223652
    ("店里社", 24.518145, 118.184015, 0, 0),  # n13094425699
    ("卢厝村", 24.518119, 118.143593, 0, 0),  # n4078014597
    ("市行政服务中心", 24.517407, 118.154746, 0, 0),  # w474730603
    ("小东山", 24.516898, 118.121019, 0, 0),  # n6449658395
    ("枋湖", 24.516173, 118.137478, 0, 0),  # n1853735957
    ("后浦", 24.516165, 118.109378, 0, 0),  # n13448982747
    ("火炬园", 24.515232, 118.113614, 0, 0),  # n4525575072
    ("竹园", 24.514678, 118.181405, 0, 0),  # n13094425698
    ("五通", 24.514466, 118.184865, 0, 0),  # n7089628608
    ("高林", 24.514296, 118.175157, 0, 0),  # n10197131674
    ("海天码头", 24.514056, 118.085201, 0, 0),  # w566032838
    ("泥金社", 24.513737, 118.188349, 0, 0),  # n13094425700
    ("园山", 24.513071, 118.126473, 0, 0),  # w51807891
    ("前头社", 24.512875, 118.165567, 0, 0),  # n13096715827
    ("国际航运中心", 24.512475, 118.088851, 0, 0),  # n4992547225
    ("枋湖文旅中心", 24.512021, 118.133789, 0, 0),  # w166429865
    ("特区纪念馆", 24.512010, 118.091883, 0, 0),  # n13958079471
    ("穆厝社", 24.511972, 118.152601, 0, 0),  # n12431790069
    ("洪水头", 24.509697, 118.160822, 0, 0),  # n13095320742
    ("高林公园", 24.508948, 118.184697, 0, 0),  # n2891287479
    ("虎头山", 24.508733, 118.150652, 0, 0),  # w474753501
    ("塘边", 24.508716, 118.117999, 0, 0),  # n4525575070
    ("竹坑", 24.508173, 118.087441, 0, 0),  # n10745425512
    ("薛岭山", 24.508170, 118.140471, 0, 0),  # w172600567
    ("两岸金融中心", 24.508112, 118.189237, 0, 0),  # n7089628610
    ("西潘社", 24.507318, 118.156255, 0, 0),  # n13095320741
    ("湖里公园", 24.506928, 118.101211, 0, 0),  # w167146241
    ("宏山新村", 24.506561, 118.146887, 0, 0),  # n4469979852
    ("太薇山庄", 24.505642, 118.143821, 0, 0),  # n4469979853
    ("下湖社", 24.505210, 118.160900, 0, 0),  # n13096715829
    ("SM城市广场", 24.504565, 118.120655, 0, 0),  # n4928585120
    ("金山", 24.503476, 118.154804, 0, 0),  # n1408187328
    ("白果山", 24.502200, 118.126967, 0, 0),  # n4393689409
    ("东宅", 24.502080, 118.188300, 0, 0),  # n7089628612
    ("上湖社", 24.501472, 118.166368, 0, 0),  # n13096715831
    ("马厝社", 24.501386, 118.178418, 0, 0),  # n13094445801
    ("金尚公园", 24.500284, 118.144297, 0, 0),  # w559948524
    ("后社", 24.499413, 118.151045, 0, 0),  # n13095320740
    ("湖边水库", 24.499283, 118.157563, 0, 0),  # w51807897
    ("濠头", 24.499163, 118.084801, 0, 0),  # n7609676790
    ("江头公园", 24.497448, 118.125762, 0, 0),  # w166444231
    ("洪塘", 24.496762, 118.170172, 0, 0),  # n3833672030
    ("虎仔山", 24.496198, 118.179499, 0, 0),  # w285358315
    ("金尚", 24.495721, 118.144706, 0, 0),  # n12341952625
    ("江头", 24.494966, 118.133472, 0, 0),  # n7089628628
    ("厦门古玩城", 24.494861, 118.081000, 0, 0),  # n4511819901
    ("屿后南里", 24.494016, 118.115998, 0, 0),  # n4278380907
    ("吕厝", 24.493747, 118.123295, 0, 0),  # n4525576415
    ("厦门科技博物馆", 24.493390, 118.103254, 0, 0),  # w168406228
    ("松柏湖", 24.493338, 118.119295, 0, 0),  # w1123129403
    ("后埔", 24.492508, 118.141220, 0, 0),  # n7089628626
    ("松柏", 24.491560, 118.111975, 0, 0),  # n4928587122
    ("人才中心", 24.491558, 118.098511, 0, 0),  # n8914223646
    ("蔡塘", 24.489870, 118.148311, 0, 0),  # n7089628624
    ("育秀", 24.489210, 118.107807, 0, 0),  # n12459526169
    ("古地石", 24.488388, 118.158921, 0, 0),  # n7089628622
    ("莲花公园", 24.488335, 118.123435, 0, 0),  # w308994681
    ("何厝", 24.488209, 118.187702, 0, 0),  # n7089628616
    ("蔡塘广场", 24.487917, 118.151557, 0, 0),  # w343387729
    ("莲花路口", 24.486567, 118.118206, 0, 0),  # n4525576429
    ("体育中心", 24.486288, 118.101310, 0, 0),  # n7089628648
    ("忠仑公园", 24.484971, 118.143504, 0, 0),  # w308994680
    ("槟榔", 24.484331, 118.107330, 0, 0),  # n12459616855
    ("香山", 24.484164, 118.194587, 0, 0),  # w151439805
    ("龙山", 24.483437, 118.130242, 0, 0),  # w1250822697
    ("厦门市政府", 24.482358, 118.084345, 0, 0),  # w544546692
    ("明发商业广场", 24.481466, 118.118349, 0, 0),  # n5658937532
    ("南湖公园", 24.481376, 118.101236, 0, 0),  # w431429156
    ("筼筜书院", 24.481257, 118.092449, 0, 0),  # w386933254
    ("奥林匹克博物馆", 24.480544, 118.190041, 0, 0),  # n3155877824
    ("石村", 24.480518, 118.163269, 0, 0),  # n3145105554
    ("滨北东渡", 24.480374, 118.075619, 0, 0),  # n2082251588
    ("人民会堂", 24.480082, 118.085137, 0, 0),  # w160424443
    ("加州商业广场", 24.479991, 118.153401, 0, 0),  # w253139186
    ("岭兜一里", 24.479786, 118.172428, 0, 0),  # n3147061822
    ("东芳山庄", 24.479292, 118.145089, 0, 0),  # n1408187255
    ("莲前", 24.479163, 118.120375, 0, 0),  # n4069472182
    ("莲西", 24.479148, 118.129244, 0, 0),  # n12341734965
    ("莲坂", 24.478584, 118.112799, 0, 0),  # n4525576417
    ("东浦公园", 24.478548, 118.124757, 0, 0),  # w652591237
    ("潘宅", 24.477692, 118.158770, 0, 0),  # n2594853711
    ("浦南", 24.477269, 118.120632, 0, 0),  # n13413515058
    ("湖滨四里", 24.476573, 118.104633, 0, 0),  # n9729099571
    ("闽南大戏院", 24.476271, 118.185298, 0, 0),  # w499101913
    ("湖滨中学", 24.475279, 118.101237, 0, 0),  # n4059970378
    ("东浦一里", 24.474530, 118.120529, 0, 0),  # n4059994495
    ("前埔枢纽", 24.473971, 118.167379, 0, 0),  # n1849543674
    ("妈祖文化广场", 24.472994, 118.186840, 0, 0),  # n8444210457
    ("前埔南区", 24.472033, 118.167890, 0, 0),  # n2857656478
    ("明发新城", 24.471437, 118.174328, 0, 0),  # n3842214009
    ("前埔不夜城", 24.470279, 118.166916, 0, 0),  # w296026940
    ("文灶", 24.470128, 118.098574, 0, 0),  # n4525577942
    ("金榜公园", 24.469996, 118.104235, 0, 0),  # n4059994492
    ("后江埭", 24.467340, 118.093837, 0, 0),  # n4059994491
    ("第一码头", 24.464618, 118.067082, 0, 0),  # n1761717410
    ("阳台山", 24.462190, 118.098422, 0, 0),  # n12341436593
    ("河仔墘", 24.461321, 118.070115, 0, 0),  # n11510418018
    ("中华城", 24.456225, 118.076839, 0, 0),  # n3126479345
    ("鸿山公园", 24.449733, 118.081876, 0, 0),  # w1240771363
    ("巡司顶", 24.447195, 118.084770, 0, 0),  # n12407822413
    ("黄厝浴场", 24.446834, 118.158278, 0, 0),  # n13954289028
    ("东宅坑水库", 24.445355, 118.110911, 0, 0),  # w479151621
    ("黄厝海滨", 24.444452, 118.155203, 0, 0),  # n13954289027
    ("华侨博物院", 24.444192, 118.085134, 0, 0),  # n4719619119
    ("玉沙坡", 24.442948, 118.080560, 0, 0),  # n10855997472
    ("海韵台", 24.436239, 118.143572, 0, 0),  # n12457440221
    ("溪头下", 24.431649, 118.135520, 0, 0),  # n3133021138
    ("珍珠湾", 24.431325, 118.110703, 0, 0),  # n659730289
    ("五缘湾站", 24.535513, 118.161748, 0, 0),  # n7084909118
    ("五缘湾湿地公园", 24.519612, 118.178331, 0, 0),  # n7089628606
    ("乌石浦", 24.501522, 118.121489, 0, 0),  # n8601701154
    ("马垅", 24.515966, 118.111969, 0, 0),  # n13448982746
    ("塔头", 24.434476, 118.138638, 0, 0),  # n13954289026
]


def rounded_project(lat: float, lon: float) -> Tuple[float, float]:
    """Convert (lat, lon) to Godot (x, z) in 1:1 meters (+X East, -Z North)."""
    x, z = project(lat, lon)
    return (round(x, 2), round(z, 2))


def build_radar_places() -> Dict[str, Tuple[float, float]]:
    """Fixed label centers in map space. Never move labels in response to car heading."""
    # Keep the existing road-facing anchors for the station and the fort.
    places = {name: rounded_project(lat, lon) for name, lat, lon, kind in LANDMARKS
              if kind not in ("home", "bg_island", "cbd", "fort")}
    for name, lat, lon, dx, dz in RADAR_PLACES:
        if name in places:
            raise ValueError(f"Duplicate radar place: {name}")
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
        pts = [rounded_project(p["lat"], p["lon"]) for p in geom]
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
        if abs(cx) < 3000 and abs(cz) < 3000 and r["area"] > 40_000_000:
            main_ring = r
            break
    if main_ring is None:
        main_ring = closed_rings[0]

    main_pts = rdp(main_ring["pts"] + [main_ring["pts"][0]], SIMPLIFY_EPS_COAST)[:-1]
    islets = []
    for r in closed_rings:
        if r is main_ring:
            continue
        if r["area"] < 16000:
            continue
        xs = [p[0] for p in r["pts"]]
        zs = [p[1] for p in r["pts"]]
        cx, cz = sum(xs) / len(xs), sum(zs) / len(zs)
        if abs(cx) > 10400 or abs(cz) > 10000:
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
        pts = [rounded_project(p["lat"], p["lon"]) for p in geom]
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
    junctions=frozenset(),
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

    def simplify(run):
        # Pin every shared OSM node, including junctions on straight streets.
        out = [run[0]]
        start = 0
        for i in range(1, len(run)):
            if i == len(run) - 1 or run[i] in junctions:
                out.extend(rdp(run[start:i + 1], SIMPLIFY_EPS_ROAD)[1:])
                start = i
        return out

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
                runs.append(simplify(cur))
            cur = []
    if len(cur) >= 2:
        runs.append(simplify(cur))
    return runs, clipped_any


def dist_to_bbox(pts: List[Tuple[float, float]], minx: float, maxx: float, minz: float, maxz: float) -> bool:
    return any(minx <= x <= maxx and minz <= z <= maxz for x, z in pts)


def classify_district(x: float, z: float) -> str:
    # Approx 1:1 Godot coords (+X East, -Z North)
    # Tightened airport footprint along Gaoqi runway corridor
    if z < -4300 and x > -1440 and x < 1840 and (z < -0.58 * x - 4100):
        return "airport"
    if x > 2800 and z < -1800:
        return "wuyuan_bay"
    if x > 2400 and z >= -1800 and z < 3200:
        return "guanyinshan"
    if z >= 3200 and x > -1200:
        return "huandao_south"
    if x <= -1200 and z >= 1200:
        return "siming_harbor"
    if x <= -2200 and z < 1200:
        return "dongdu_port"
    if x > -2200 and x <= 1000 and z >= -2200 and z < 200:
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

    # Sensible coastal city defaults in 1:1 world height (clamped so skyline feels impressive!)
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
    height = max(5.0, min(300.0, round(height, 1)))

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


def launch_heading(road: dict, index: int) -> Tuple[float, float]:
    """Face the longer straight on two-way streets. Keep one-way traffic aligned."""
    pts = road["pts"]
    x, z = pts[index]
    margin = road["width"] * 0.5 - 1.55  # Leave room for the car and some steering.
    best = -1.0
    heading = None
    for step in ((1,) if road.get("oneway") else (1, -1)):
        tx, tz = pts[index + step]
        length = math.hypot(tx - x, tz - z)
        if length < 0.1:
            continue
        dx, dz = (tx - x) / length, (tz - z) / length
        clear = 0.0
        for px, pz in pts[index + step::step]:
            forward = (px - x) * dx + (pz - z) * dz
            side = abs((px - x) * dz - (pz - z) * dx)
            if forward <= clear or side > margin:
                break
            clear = forward
            if clear >= 80.0:
                return dx, dz
        if clear > best:
            best, heading = clear, (dx, dz)
    if heading is None:
        raise ValueError(f"Missing launch heading on road {road['id']}")
    return heading


def build_map_roads() -> None:
    """Bake the road centerlines without loading any chunks in the map UI."""
    manifest = json.loads((OUT_DIR / "xiamen_manifest.json").read_text(encoding="utf-8"))
    layers = {"neighbourhood": [], "local": [], "arterial": [], "express": [], "tunnel": []}
    for chunk in manifest["chunks"]:
        path = CHUNKS_DIR / Path(chunk["file"]).name
        for road in json.loads(path.read_text(encoding="utf-8"))["roads"]:
            kind = road["class"]
            if kind in ("apron", "taxiway", "runway") or len(road["pts"]) < 2:
                continue
            if road.get("tunnel"):
                layer = "tunnel"
            elif kind in ("service", "residential", "living_street", "unclassified"):
                layer = "neighbourhood"
            elif kind in ("motorway", "trunk"):
                layer = "express"
            elif kind == "primary" or road.get("stage_network"):
                layer = "arterial"
            else:
                layer = "local"
            # Keep the endpoints of each run. At full zoom a world meter is < 1 px.
            points = rdp(road["pts"], 1.5)
            # The active race and Free Roam replace different OSM ways at runtime.
            layers[layer].append([road.get("way_id", road["id"]), [[round(x), round(z)] for x, z in points], int(road.get("connected", False))])

    path = OUT_DIR / "xiamen_map_roads.json"
    path.write_text(json.dumps(layers, separators=(",", ":")) + "\n", encoding="utf-8")
    print(f"Island map: {sum(map(len, layers.values()))} roads, {path.stat().st_size} bytes")


def main(base_only=False) -> int:
    hmap = None if base_only else HeightSampler(HMAP_BIN, HMAP_META)
    core = json.load(open(RAW_DIR / "xiamen_core.json", encoding="utf-8"))
    extra = json.load(open(RAW_DIR / "xiamen_extra.json", encoding="utf-8"))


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
    junctions = set()
    if not base_only:
        local = json.loads((RAW_DIR / "xiamen_streets.json").read_text())
        for wid, tags, geom in local["ways"] + local["tunnels"]:
            road_sources.append({"id": wid, "tags": tags, "geometry": [
                {"lat": lat, "lon": lon} for lat, lon in geom]})
        node_counts = Counter(pt for way in road_sources if "highway" in way.get("tags", {})
                              for pt in {rounded_project(p["lat"], p["lon"]) for p in way.get("geometry", [])})
        junctions = {pt for pt, count in node_counts.items() if count > 1}
    seen_way_ids = set()
    lane_counts = {}
    # Load main track corridors so:
    # 1) Surface roads crossing mountain tunnels (unless >=8.4m above roof) or open-air underpass ramps are cleanly split/skipped
    #    (fixes Moxishan exit 云顶南路 invisible wall + Qianpu ramp cross-roads!).
    # 2) Surface roads overlapping open/bridge decks are clamped cleanly below deck height (never burying car).
    track_open_pts = np.zeros((0, 4), dtype=np.float64)
    blocked_tunnel_pts = np.zeros((0, 4), dtype=np.float64)
    underpass_pts = np.zeros((0, 2), dtype=np.float64)
    tsamples: List[dict] = []
    track_path = OUT_DIR / "huandao_main_track.json"
    if not base_only:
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
    # 2) Exclude buildings using the local road width in both modes.
    stage_net_path = OUT_DIR / "xiamen_track_network.json"
    stage_shared_edges: List[dict] = []
    stage_corridor_pts = np.zeros((0, 3), dtype=np.float64)  # [x, z, clear_r]
    if not base_only:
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

    tunnel_sources = {}
    for e in road_sources:
        wid = e["id"]
        if wid in seen_way_ids or wid in REPLACED_COASTAL_INTERCHANGE_WAYS:
            continue
        t = e.get("tags", {})
        rclass = t.get("highway") or t.get("aeroway")
        if base_only and rclass != "runway":
            continue
        if not rclass or rclass not in ROAD_WIDTHS:
            continue
        seen_way_ids.add(wid)
        geom = e.get("geometry", [])
        if len(geom) < 2:
            continue
        pts = [rounded_project(p["lat"], p["lon"]) for p in geom]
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
        # The Wuyuan connector between the two layer-1 flyovers shares
        # their grade. Dropping it to the DEM would block the parallel
        # frontage street under the widened highway shoulder.
        if wid == 177861935:
            is_bridge, layer = True, 1
        is_tunnel = t.get("tunnel") == "yes"
        if is_tunnel:
            # Build underground profiles after their approach heights are final.
            if wid not in td["excluded_way_ids"]:
                tunnel_sources[wid] = (t, pts)
            continue
        margin = 440.0
        runs, clipped = clip_polyline_to_island(pts, island_poly, sea_margin=margin, junctions=junctions)
        if not runs:
            continue
        elev = 0.0
        if is_bridge and layer > 0:
            elev = min(14.0, layer * 7.5)
        elif is_bridge:
            elev = 6.5
        elif layer > 0:
            elev = min(12.0, layer * 6.5)

        for ri, rpts in enumerate(runs):
            is_link = rclass.endswith("_link")
            rpts_d, ys = resample_with_terrain(rpts, hmap, is_bridge, elev, step=18.0, is_link=is_link)
            lanes = str(t.get("lanes", "")).split(";")[0]
            if lanes.isdigit() and 1 <= int(lanes) <= 8:
                lane_counts[wid] = int(lanes)
            width = ROAD_WIDTHS[rclass]
            road_half_w = width * 0.5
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
                        "way_id": wid,
                        "name": t.get("name", ""),
                        "class": rclass,
                        "width": width,
                        "elevation": round(elev, 1),
                        "bridge": is_bridge,
                        "stub": clipped,
                        "oneway": t.get("oneway") == "yes",
                        "pts": sp,
                        "ys": sy,
                    }
                )

    if not base_only:
        limit_street_grades(roads)
        align_northern_bridges(roads, hmap)
        fit_bridge_approaches(roads, lane_counts)

    # 2b. Inject missing segments of the 15 shared 8-stage mountain/old-town corridors into Free Roam
    #     so every mountain touge road (Shangli/Longhu/Meihailing/Dongpingshan/Yunding/Huwei) is
    #     physically built & drivable in Free Roam and visible on the Free Roam island minimap!
    injected_stage_roads = 0
    mountain_profiles = {}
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
                    if rkind == "touge":
                        mountain_profiles[next_synth_id] = [epts[ii] for ii in idxs]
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
    wenping_viaducts = [] if base_only else build_wenping_interchange(hmap)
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
        pts = [rounded_project(p["lat"], p["lon"]) for p in geom]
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
        if area < 1200:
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
                if area < 2000:
                    continue
                land_polys.append(
                    {
                        "kind": "water",
                        "name": nm,
                        "area": round(area, 1),
                        "pts": ring,
                    }
                )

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
        "home_spawn": {},
        "island_polygon": island_poly,
        "islets": islets,
        "lakes": [
            {"name": lp["name"], "water_y": 0.0, "pts": lp["pts"]}
            for lp in land_polys
            if lp["kind"] == "water" and lp["area"] > 32000.0
        ],
        "parks": [
            {"name": lp["name"], "pts": lp["pts"]}
            for lp in land_polys
            if lp["kind"] in ("forest", "park") and lp["area"] > 60000.0
        ],
        "beaches": [
            {"name": lp["name"], "pts": lp["pts"]}
            for lp in land_polys
            if lp["kind"] == "beach"
        ],
        "landmarks": [],
        "radar_places": build_radar_places(),
        "major_roads": [
            {"name": r["name"], "class": r["class"], "width": r["width"], "pts": r["pts"]}
            for r in roads
            if r["class"] in ("trunk", "motorway", "primary", "runway") or r.get("stage_network")
        ],
    }
    ov_path = OUT_DIR / "xiamen_overview.json"
    if base_only:
        OUT_DIR.mkdir(parents=True, exist_ok=True)
        ov_path.write_text(json.dumps(overview, ensure_ascii=False), encoding="utf-8")
        return 0

    # 4. Buildings inside Xiamen Island (skip buildings clipping Qianpu underpass OR 8-stage corridors)
    bldg = json.load(open(RAW_DIR / "xiamen_buildings.json", encoding="utf-8"))
    buildings = []
    skipped_underpass_bldgs = 0
    skipped_stage_bldgs = 0
    style_counts = Counter()
    # Keep a continuous car-width passage, including between samples and
    # across chunk boundaries. Do not remove buildings underneath viaducts.
    lanes = sh.STRtree([sh.LineString(r["pts"]) for r in roads
                        if not r.get("bridge") and not r.get("stage_network")
                        and r["class"] not in ("apron", "taxiway", "runway")])
    for e in bldg["elements"]:
        geom = e.get("geometry", [])
        if len(geom) < 4:
            continue
        pts = [rounded_project(p["lat"], p["lon"]) for p in geom]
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
        if lanes.query(sh.Polygon(spts), predicate="dwithin", distance=1.8).size:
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

    # Stop the two ramp parapets before the first same-level street on
    # the city side. Crossings above or below the ramp keep their rails.
    streets = [r for r in roads if not r.get("backdrop_for_stage") and not r.get("stage_network")
               and r.get("way_id", r["id"]) not in td["excluded_way_ids"]]
    paths = sh.STRtree([sh.LineString(np.column_stack((r["pts"], r["ys"]))) for r in streets])
    reach = max(r["width"] for r in streets) * 0.5
    for ramp in coastal_ramps:
        if "merge" not in ramp:
            continue
        outer, inner, side = ramp["merge"]
        step = 1 if outer < inner else -1
        half = ramp["width"] / 2 + 0.5
        for i in range(inner, len(ramp["pts"]) if step > 0 else -1, step):
            pt = sh.Point(ramp["pts"][i])
            for j in paths.query(pt, "dwithin", distance=reach + half):
                line = paths.geometries[j]
                if streets[j] is ramp or line.distance(pt) > half + streets[j]["width"] / 2:
                    continue
                if abs(line.interpolate(line.project(pt)).z - ramp["ys"][i]) < 2.2:
                    break
            else:
                continue
            break
        ramp["merge"].append(i - step)

    medians = []
    if tunnel_sources:
        from city_tunnels import build_tunnels
        from paired_roads import build_medians, split_medians
        bores = build_tunnels(tunnel_sources, streets, stage_shared_edges, hmap)
        medians = build_medians(streets, bores)
        fit_hubin_interchange(streets)
        fit_street_links(streets)
        # Both Zhenhai carriageways carry two lanes. At the Siming South
        # end their centres are less than 8 m apart.
        for r in streets:
            if r["id"] in (472081150, 1336352380):
                r.update(width=9.2, lanes=2)
        grade_street_junctions(streets, bores, stage_shared_edges, tsamples)
        from paired_roads import through_decks
        medians.extend(through_decks(streets))
        roads.extend(bores)

    # 5. Split into 500m x 500m chunks
    chunks: Dict[Tuple[int, int], dict] = defaultdict(
        lambda: {"roads": [], "buildings": [], "land": []}
    )
    for r in roads:
        # Shared endpoints + neighbour samples keep road cross sections identical.
        # The midpoint owner is at most one chunk away from every segment.
        pts = r["pts"]
        start = 0
        distance = 0.0
        for end in range(1, len(pts)):
            distance += math.dist(pts[end - 1], pts[end])
            if distance < CHUNK_SIZE * 0.85 and end < len(pts) - 1:
                continue
            part = dict(r, pts=pts[start:end + 1], ys=r["ys"][start:end + 1],
                        segment=f"{r['id']}:{start}")
            if "shared_left" in r:
                part["shared_left"] = r["shared_left"][start:end]
                if "inner_edge" in r:
                    part["inner_edge"] = r["inner_edge"][start:end+1]
            if "portal_nodes" in r:
                indices = sorted({i-start for i in r["portal_nodes"] if start <= i <= end})
                if indices:
                    part["portal_nodes"] = indices
                else:
                    del part["portal_nodes"]
            if r.get("tunnel"):
                del part["ends"]
                if clips := {k-start: runs for k, runs in r["ends"].items() if start <= k < end}:
                    part["wall_ends"] = clips
                part["lining"] = r["lining"][start:end]
                part["station"] = round(r["station"][start], 2)
                mask = (1 if not start else 0) | (2 if end == len(pts)-1 else 0)
                part["portals"] = r["portals"] & mask
                if "portal_inset" in r:
                    a, b = r["portal_inset"]
                    part["portal_inset"] = [a if mask & 1 else 0, b if mask & 2 else 0]
                    assert sum(part["portal_inset"]) < end-start, r["id"]
                if "boundary" in r:
                    part["boundary"] = r["boundary"] & mask
            if (r.get("abutment") == 0 and start or
                    r.get("abutment") == -1 and end != len(pts) - 1):
                del part["abutment"]
            if "merge" in r:
                outer, inner, side, stop = r["merge"]
                part["merge"] = [outer - start, inner - start, side, stop - start]
            # Background roads in other races use a single width per chunk.
            # Don't spread the Haishan climb's extra width across urban S6.
            if r["id"] in mountain_profiles:
                profile = mountain_profiles[r["id"]][start:end + 1]
                part["width"] = round(sum(2 * p[4] for p in profile) / len(profile), 1)
                if all(p[5] == 2 for p in profile):
                    part["lanes"] = 2
            if start:
                part["prev"] = pts[start - 1]
            if end + 1 < len(pts):
                part["next"] = pts[end + 1]
            chunks[chunk_key(*pts[(start + end) // 2])]["roads"].append(part)
            start = end
            distance = 0.0

    for b in buildings:
        chunks[chunk_key(b["cx"], b["cz"])]["buildings"].append(b)

    for lp in land_polys:
        cx = sum(p[0] for p in lp["pts"]) / len(lp["pts"])
        cz = sum(p[1] for p in lp["pts"]) / len(lp["pts"])
        chunks[chunk_key(cx, cz)]["land"].append(lp)

    if medians:
        split_medians(medians, chunks, chunk_key)

    # Tag the connected component of real, same-level OSM roads reached at
    # the ends of the coastal route. Shared segment endpoints survive RDP.
    by_point = defaultdict(list)
    city = []
    for chunk in chunks.values():
        for road in chunk["roads"]:
            if (road.get("way_id", road["id"]) in td["excluded_way_ids"] or
                    road.get("stage_network") or road.get("backdrop_for_stage") or
                    road["class"] in ("apron", "taxiway", "runway")):
                continue
            city.append(road)
            for pt, y in zip(road["pts"], road["ys"]):
                by_point[tuple(pt)].append((road, y))
    pending = [((s["x"], s["z"]), s["y"]) for s in (tsamples[0], tsamples[-1])]
    # Ramp tie-ins lie between mainline samples, not at shared OSM nodes.
    for ramp in coastal_ramps:
        if "merge" in ramp:
            endpoint = 0 if ramp["merge"][0] < ramp["merge"][1] else -1
            pending.append((tuple(ramp["pts"][endpoint]), ramp["ys"][endpoint]))
    while pending:
        point, height = pending.pop()
        for road, y in by_point[point]:
            if road.get("connected") or abs(y - height) > 1.35:
                continue
            road["connected"] = True
            pending.extend((tuple(p), h) for p, h in zip(road["pts"], road["ys"]))

    # Write clean outputs
    if CHUNKS_DIR.exists():
        for stale in CHUNKS_DIR.glob("chunk_*_*.json"):
            stale.unlink()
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
        if "medians" in data:
            payload["medians"] = data["medians"]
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

    # Store a lightweight city fallback for map jumps. Only consider the
    # interior of connected segments in their own streaming cell.
    for lm in lm_out:
        # The airport reference lies inside the airfield. Use a public
        # approach outside the apron, not a runway or a taxiway.
        best = 300.0 if lm["kind"] == "airport" else 150.0
        for road in city:
            if not road.get("connected") or road.get("preserve_y"):
                continue
            pts = road["pts"]
            for i in range(2, len(pts) - 2):
                x, z = pts[i]
                distance = math.hypot(x - lm["x"], z - lm["z"])
                if distance >= best or chunk_key(x, z) != chunk_key(*pts[(len(pts)-1) // 2]):
                    continue
                if any(math.hypot(x - s["x"], z - s["z"]) < 28 for s in tsamples):
                    continue
                if np.min(np.hypot(stage_corridor_pts[:, 0] - x, stage_corridor_pts[:, 1] - z)) < 28:
                    continue
                # A closer dead end can face a wall. Apply the same clearance
                # test here as in rebuild.verify before accepting the street.
                dx, dz = launch_heading(road, i)
                line = sh.LineString(pts)
                if any(line.distance(sh.Point(x + d * dx, z + d * dz)) >= road["width"] / 2 - 1.2
                       for d in range(0, 81, 4)):
                    continue
                best = distance
                lm["street"] = [x, road["ys"][i], z, dx, dz]
    home = tsamples[td["waypoints"][0]["sample_idx"]]
    best_spawn = {k: home[k] for k in ("x", "y", "z", "fx", "fz")}
    best_spawn.update(y=round(home["y"] + 0.32, 2), road=home["label"])
    def infer_lake_water_y(lpts: List[Tuple[float, float]]) -> float:
        cx_l = sum(p[0] for p in lpts) / len(lpts)
        cz_l = sum(p[1] for p in lpts) / len(lpts)
        ys_l = [hmap.sample(cx_l, cz_l)] + [hmap.sample(p[0], p[1]) for p in lpts[:: max(1, len(lpts) // 8)]]
        med_y = float(np.median(ys_l))
        if med_y < 5.0:
            return 0.21
        return round(float(np.percentile(ys_l, 30)) + 0.12, 2)

    overview["home_spawn"] = best_spawn
    overview["landmarks"] = lm_out
    for lake in overview["lakes"]:
        lake["water_y"] = infer_lake_water_y(lake["pts"])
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
            "roads": sum(c["roads"] for c in chunk_index),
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
        path = OUT_DIR / "xiamen_overview.json"
        overview = json.loads(path.read_text(encoding="utf-8"))
        overview["radar_places"] = build_radar_places()
        path.write_text(json.dumps(overview, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    else:
        raise SystemExit(main())
