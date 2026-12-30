#!/usr/bin/env python3
"""Build the 8-stage all-twisty Xiamen shared-spine road network aligned 1:1 to the Free Roam map.

Reads:
  - tools/xiamen/raw/xiamen_twisty_osm.json  (real OSM streets + mountain touge roads)
  - resources/xiamen/xiamen_heightmap.bin/.json (Free Roam 1:1 DEM heightmap)
  - resources/xiamen/xiamen_overview.json    (Xiamen Island coastline & lakes)
  - resources/xiamen/huandao_main_track.json (Yanwu Bridge deck reference)

Geometry:
  - Route on connected OSM ways, including grid approaches and runoff. Closed-course races can
    reverse streets. Widening and rounding tight turns can move the centerline off the OSM way.
  - Report horizontal offsets against the original OSM segments in real meters.
  - Fit elevations to DEM and bridge references, limit grade and check ribbon folding.
  - Exports both the 15 deduplicated `shared_edges` (for Free Roam chunk & terrain alignment)
    and all 8 complete stages with `excluded_way_ids` to `resources/xiamen/xiamen_track_network.json`.
"""

from __future__ import annotations

import heapq
import json
import math
from pathlib import Path

from xiamen_geo import MAP, WORLD_SCALE, project
from typing import Dict, List, Optional, Set, Tuple

import numpy as np

REPO_ROOT = Path(__file__).resolve().parents[2]
RAW_OSM = REPO_ROOT / "tools" / "xiamen" / "raw" / "xiamen_twisty_osm.json"
HMAP_BIN = MAP / "xiamen_heightmap.bin"
HMAP_META = MAP / "xiamen_heightmap.json"
OVERVIEW_JSON = MAP / "xiamen_overview.json"
HUANDAO_JSON = MAP / "huandao_main_track.json"
OUT_JSON = MAP / "xiamen_track_network.json"


SAMPLE_STEP = 5.0          # meters between uniform road spline samples
OPEN_ROAD_CLEARANCE = 0.35 # matches HuandaoMainTrack (cleanly above Free Roam city roads <=0.26m)
YANWU_BRIDGE_Y = 3.80      # matches HuandaoMainTrack TWIN_TOWERS_GANTRY_IDX=228 at Twin Towers
LAKE_BRIDGE_Y = 2.60       # clean clearance over Yundang Lake (LAKE_Y=0.15m)
MAX_GRADE = 0.175          # 17.5% max vertical grade (hugs steep Yunding summit DEM organically)
LEAD_IN_M = 60.0           # real-road start grid lead-in
RUNOFF_M = 50.0            # real-road finish runoff

# Real-world 2 / 4 / 6 lane arcade-calibrated full carriageway widths (in metres):
# - 2 lanes: 16 m on mountain roads, 12.4 m in town and on foothill approaches.
# - 4 lanes (urban arterial / divided primary & secondary):   17.5 m      (~4.1 m/lane, classic 4-lane boulevard)
# - 6 lanes (expressway / Yanwu Bridge / Lujiang / Xiahe):    22.0 m      (~3.5 m/lane, matches Huandao 22.0 m)
WIDTH_2L_TOUGE = 16.0
WIDTH_2L_BASE = 12.0  # Original alignment and narrow Huwei approaches
WIDTH_2L_CITY = 12.4
WIDTH_4L = 17.5
WIDTH_6L = 22.0
BOULEVARD_6L_NAMES = ("演武大桥", "鹭江道", "厦禾路", "环岛干道", "成功大道")


def _parse_osm_lanes(val: str) -> Optional[int]:
    if not val:
        return None
    tok = str(val).split(";")[0].split(".")[0].strip()
    try:
        n = int(tok)
        return n if n > 0 else None
    except ValueError:
        return None


def classify_osm_segment(tags: dict, edge_id: str, seg_y: float) -> Tuple[int, float]:
    """Classify an OSM way segment into real bidirectional lane count (2 / 4 / 6) & calibrated width."""
    if edge_id in ("M1", "M2", "M3", "M4"):
        return 2, WIDTH_2L_TOUGE
    hw = str(tags.get("highway", ""))
    nm = str(tags.get("name", ""))
    ow = str(tags.get("oneway", "no")) == "yes"
    osm_lanes = _parse_osm_lanes(tags.get("lanes", ""))

    # Shangli Reservoir hillside climb (upper Longhushan Rd & Wenping Guaipo) is genuinely 2-lane.
    if edge_id == "F2":
        if seg_y >= 16.0 or hw in ("residential", "unclassified", "tertiary"):
            return 2, WIDTH_2L_CITY
        return 4, WIDTH_4L
    if edge_id == "F3":
        return 2, WIDTH_2L_CITY
    if edge_id == "S6":
        if "海山路" in nm:
            return 2, WIDTH_2L_TOUGE
        # The elevated urban approaches (including Dongdu Road) share this
        # edge, but widening them would close the adjacent ramp in Free Roam.
        if seg_y >= 12.0 or hw == "residential":
            return 2, WIDTH_2L_BASE

    # Real Xiamen arterial overrides where OSM lane tags have local inconsistencies:
    # - 文园路 & 白鹭洲路 are continuous 4-lane urban arterials (OSM splits had 2/4 mixed tags)
    if "文园路" in nm or "白鹭洲路" in nm:
        return 4, WIDTH_4L

    # 6-lane major coastal/urban boulevards & expressways
    if hw == "trunk" or any(b in nm for b in BOULEVARD_6L_NAMES):
        return 6, WIDTH_6L
    if ow and osm_lanes is not None and osm_lanes >= 3:
        return 6, WIDTH_6L
    if (not ow) and osm_lanes is not None and osm_lanes >= 6:
        return 6, WIDTH_6L

    # Explicit narrow / 2-lane roads
    if ow and osm_lanes == 1:
        return 2, WIDTH_2L_CITY
    if (not ow) and osm_lanes is not None and osm_lanes <= 2:
        return 2, WIDTH_2L_CITY

    # 4-lane divided/undivided urban arterials
    if (not ow) and osm_lanes is not None and osm_lanes >= 3:
        return 4, WIDTH_4L
    if hw in ("primary", "secondary"):
        return 4, WIDTH_4L

    return 2, WIDTH_2L_CITY


def point_in_poly(x: float, z: float, poly: List[List[float]]) -> bool:
    inside = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, yi = poly[i][0], poly[i][1]
        xj, yj = poly[j][0], poly[j][1]
        if ((yi > z) != (yj > z)) and (x < (xj - xi) * (z - yi) / ((yj - yi) or 1e-12) + xi):
            inside = not inside
        j = i
    return inside


class HeightSampler:
    def __init__(self, bin_path: Path, meta_path: Path) -> None:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        self.w = int(meta["width"])
        self.h = int(meta["height"])
        self.min_x = float(meta["min_x"])
        self.max_x = float(meta["max_x"])
        self.min_z = float(meta["min_z"])
        self.max_z = float(meta["max_z"])
        self.grid = np.fromfile(bin_path, dtype=np.float32).reshape((self.h, self.w))

    def sample(self, x: float, zc: float) -> float:
        fx = (x - self.min_x) / (self.max_x - self.min_x) * (self.w - 1)
        fz = (zc - self.min_z) / (self.max_z - self.min_z) * (self.h - 1)
        fx = max(0.0, min(self.w - 1.001, fx))
        fz = max(0.0, min(self.h - 1.001, fz))
        ix, iz = int(fx), int(fz)
        tx, tz = fx - ix, fz - iz
        v00 = self.grid[iz, ix]
        v10 = self.grid[iz, ix + 1]
        v01 = self.grid[iz + 1, ix]
        v11 = self.grid[iz + 1, ix + 1]
        return float((v00 * (1.0 - tx) + v10 * tx) * (1.0 - tz) + (v01 * (1.0 - tx) + v11 * tx) * tz)


def resample_xy(pts: np.ndarray, step: float) -> np.ndarray:
    segs = np.hypot(np.diff(pts[:, 0]), np.diff(pts[:, 1]))
    keep = np.concatenate([[True], segs > 1e-4])
    pts = pts[keep]
    if len(pts) < 2:
        return pts.copy()
    segs = np.hypot(np.diff(pts[:, 0]), np.diff(pts[:, 1]))
    cum = np.concatenate([[0.0], np.cumsum(segs)])
    total = float(cum[-1])
    if total < step:
        return pts.copy()
    n_steps = max(2, int(round(total / step)))
    grid = np.linspace(0.0, total, n_steps + 1)
    rx = np.interp(grid, cum, pts[:, 0])
    rz = np.interp(grid, cum, pts[:, 1])
    return np.column_stack([rx, rz])


def resample_profile(
    pts: np.ndarray, lanes: np.ndarray, widths: np.ndarray, step: float
) -> Tuple[np.ndarray, np.ndarray, np.ndarray]:
    segs = np.hypot(np.diff(pts[:, 0]), np.diff(pts[:, 1]))
    keep = np.concatenate([[True], segs > 1e-4])
    pts = pts[keep]
    lanes = lanes[keep]
    widths = widths[keep]
    if len(pts) < 2:
        return pts.copy(), lanes.copy(), widths.copy()
    segs = np.hypot(np.diff(pts[:, 0]), np.diff(pts[:, 1]))
    cum = np.concatenate([[0.0], np.cumsum(segs)])
    total = float(cum[-1])
    if total < step:
        return pts.copy(), lanes.copy(), widths.copy()
    n_steps = max(2, int(round(total / step)))
    grid = np.linspace(0.0, total, n_steps + 1)
    rx = np.interp(grid, cum, pts[:, 0])
    rz = np.interp(grid, cum, pts[:, 1])
    idx = np.clip(np.searchsorted(cum, grid, side="right") - 1, 0, len(pts) - 1)
    return np.column_stack([rx, rz]), lanes[idx].copy(), widths[idx].copy()


def slice_profile_by_distance(
    xy: np.ndarray, lanes: np.ndarray, widths: np.ndarray, dist_m: float, from_start: bool = True
) -> Tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Return a clean sub-polyline and attributes of length `dist_m` along an existing real road edge."""
    if len(xy) < 2:
        return xy.copy(), lanes.copy(), widths.copy()
    segs = np.hypot(np.diff(xy[:, 0]), np.diff(xy[:, 1]))
    if from_start:
        cum = np.concatenate([[0.0], np.cumsum(segs)])
        k = int(np.searchsorted(cum, dist_m))
        k = max(2, min(len(xy), k + 1))
        return xy[:k].copy(), lanes[:k].copy(), widths[:k].copy()
    else:
        rev = xy[::-1]
        cum = np.concatenate([[0.0], np.cumsum(segs[::-1])])
        k = int(np.searchsorted(cum, dist_m))
        k = max(2, min(len(xy), k + 1))
        return rev[:k][::-1].copy(), lanes[::-1][:k][::-1].copy(), widths[::-1][:k][::-1].copy()


def trim_joint_backtrack_with_attrs(
    prev_xy: np.ndarray,
    prev_l: np.ndarray,
    prev_w: np.ndarray,
    next_xy: np.ndarray,
    next_l: np.ndarray,
    next_w: np.ndarray,
    max_trim_pts: int = 260,
) -> Tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Trim 180-deg OSM junction spur backtracks identically across XY, lanes, and widths."""
    a, al, aw = prev_xy.copy(), prev_l.copy(), prev_w.copy()
    b, bl, bw = next_xy.copy(), next_l.copy(), next_w.copy()
    if len(a) < 6 or len(b) < 6:
        return a, al, aw, b, bl, bw

    n_check = min(max_trim_pts, len(a) - 3, len(b) - 3)
    best_i = 0
    best_j = 0
    best_gain = 0
    for i in range(1, n_check):
        pa = a[-1 - i]
        dists = np.hypot(b[:n_check, 0] - pa[0], b[:n_check, 1] - pa[1])
        j = int(np.argmin(dists))
        if dists[j] < 24.0 and (i + j) > best_gain:
            best_gain = i + j
            best_i = i
            best_j = j

    if best_gain >= 2:
        a = a[: len(a) - best_i]
        al = al[: len(al) - best_i]
        aw = aw[: len(aw) - best_i]
        b = b[best_j:]
        bl = bl[best_j:]
        bw = bw[best_j:]
        if len(a) > 0 and len(b) > 0 and math.hypot(a[-1, 0] - b[0, 0], a[-1, 1] - b[0, 1]) < 2.0:
            b, bl, bw = b[1:], bl[1:], bw[1:]
    return a, al, aw, b, bl, bw


def clean_lane_runs(
    lanes: np.ndarray,
    widths: np.ndarray,
    step: float = SAMPLE_STEP,
    min_interior_m: float = 135.0,
    min_end_m: float = 95.0,
) -> Tuple[np.ndarray, np.ndarray]:
    """Absorb short (<135m) junction slivers into neighbors to avoid jerky road-edge pinching."""
    ln = lanes.astype(np.int32).copy()
    wd = widths.astype(np.float64).copy()
    min_int = max(4, int(round(min_interior_m / step)))
    min_end = max(4, int(round(min_end_m / step)))
    for _ in range(32):
        runs = []
        i = 0
        n = len(ln)
        while i < n:
            j = i + 1
            while j < n and ln[j] == ln[i]:
                j += 1
            runs.append((i, j, int(ln[i])))
            i = j
        if len(runs) <= 1:
            break
        worst_idx = -1
        worst_len = 10**9
        for ri, (s0, s1, _lv) in enumerate(runs):
            rlen = s1 - s0
            thresh = min_end if (ri == 0 or ri == len(runs) - 1) else min_int
            if rlen < thresh and rlen < worst_len:
                worst_len = rlen
                worst_idx = ri
        if worst_idx < 0:
            break
        s0, s1, _ = runs[worst_idx]
        if worst_idx == 0:
            nbr = runs[1]
        elif worst_idx == len(runs) - 1:
            nbr = runs[-2]
        else:
            left_r, right_r = runs[worst_idx - 1], runs[worst_idx + 1]
            nbr = left_r if (left_r[1] - left_r[0]) >= (right_r[1] - right_r[0]) else right_r
        ln[s0:s1] = nbr[2]
        wd[s0:s1] = float(np.median(wd[nbr[0]:nbr[1]]))
    return ln, wd


def smooth_width_and_lanes(
    lanes: np.ndarray, widths: np.ndarray, *, min_interior_m: float, min_end_m: float,
    step: float = SAMPLE_STEP, sigma_m: float = 20.0,
) -> Tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Apply the same taper to pavement, lane count, lane signal and centreline design width.
    `lane_sig` encodes: 0.0 = 2-lane, +1.0 = 4-lane, -1.0 = 6-lane (so 6L<->2L never ghosts 4L dashes)."""
    # Use the original profile for alignment and junction cleanup. Otherwise
    # a wider mountain run straightens bends and changes the median width of
    # distant urban junctions. Audit the actual widened shoulders below.
    mountain = widths == WIDTH_2L_TOUGE
    lanes, base = clean_lane_runs(
        lanes, np.where(mountain, WIDTH_2L_BASE, widths), step, min_interior_m, min_end_m
    )
    alignment_hw = base * 0.5
    hw = np.where(mountain & (lanes == 2), WIDTH_2L_TOUGE, base) * 0.5
    lf = lanes.astype(np.float64)
    lsig = np.where(lanes >= 6, -1.0, np.where(lanes >= 4, 1.0, 0.0))
    n = len(hw)
    if n < 3:
        return hw, lf, lsig, alignment_hw
    sigma_idx = max(1.5, sigma_m / max(step, 1.0))
    rad = int(math.ceil(sigma_idx * 2.6))
    kx = np.arange(-rad, rad + 1, dtype=np.float64)
    ker = np.exp(-0.5 * (kx / sigma_idx) ** 2)
    ker /= np.sum(ker)

    def taper(values):
        return np.convolve(np.pad(values, rad, mode="edge"), ker, mode="valid")

    return taper(hw), taper(lf), taper(lsig), taper(alignment_hw)


def smooth_xy_curvature_safe(
    pts: np.ndarray,
    step: float,
    min_radius,
    keep_ends: bool = True,
    max_iters: int = 120,
) -> np.ndarray:
    """Smooth XY centerline so ribbon inner edges never fold over on sharp bends or joints.
    Supports either scalar or per-vertex `min_radius` array so 6-lane boulevards smooth
    wider while 2-lane mountain hairpins keep tight switchbacks."""
    arr = resample_xy(pts, step)
    if len(arr) < 4:
        return arr

    is_vec_rad = isinstance(min_radius, np.ndarray)
    rad_src = min_radius.astype(np.float64) if is_vec_rad else None
    u_src = np.linspace(0.0, 1.0, len(rad_src)) if is_vec_rad else None

    for _ in range(4):
        nxt = arr.copy()
        nxt[1:-1] = 0.60 * arr[1:-1] + 0.20 * (arr[:-2] + arr[2:])
        arr = nxt
    arr = resample_xy(arr, step)

    for _ in range(max_iters):
        v1 = arr[1:-1] - arr[:-2]
        v2 = arr[2:] - arr[1:-1]
        l1 = np.hypot(v1[:, 0], v1[:, 1])
        l2 = np.hypot(v2[:, 0], v2[:, 1])
        valid = (l1 > 1e-3) & (l2 > 1e-3)
        dots = np.clip((v1[:, 0] * v2[:, 0] + v1[:, 1] * v2[:, 1]) / np.maximum(l1 * l2, 1e-6), -1.0, 1.0)
        angles = np.arccos(dots)
        if is_vec_rad:
            rad_cur = np.interp(np.linspace(0.0, 1.0, len(arr)), u_src, rad_src)[1:-1]
            max_turn_rad = step / np.maximum(rad_cur, 8.0)
        else:
            max_turn_rad = step / max(float(min_radius), 8.0)
        bad = valid & (angles > max_turn_rad)
        if not np.any(bad):
            break
        mask = bad.copy()
        for shift in (1, 2, 3):
            if len(mask) > shift * 2:
                mask[:-shift] |= bad[shift:]
                mask[shift:] |= bad[:-shift]
        nxt = arr.copy()
        idxs = np.where(mask)[0] + 1
        for idx in idxs:
            if keep_ends and (idx <= 0 or idx >= len(arr) - 1):
                continue
            nxt[idx] = 0.48 * arr[idx] + 0.26 * (arr[idx - 1] + arr[idx + 1])
        arr = resample_xy(nxt, step)

    return arr


def compute_aligned_elevation_and_bridges(
    xy: np.ndarray,
    hmap: HeightSampler,
    island_poly: List[List[float]],
    coastal_lakes: List[List[List[float]]],
    huandao_bridge_xy: np.ndarray,
    huandao_bridge_y: np.ndarray,
    max_grade: float = MAX_GRADE,
) -> Tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Compute road elevations tightly aligned to Free Roam's DEM + authentic Yanwu/Yundang bridges."""
    n = len(xy)
    segs = np.hypot(np.diff(xy[:, 0]), np.diff(xy[:, 1]))
    arc = np.concatenate([[0.0], np.cumsum(segs)])

    surf_y = np.zeros(n, dtype=np.float64)
    target_y = np.zeros(n, dtype=np.float64)
    is_bridge = np.zeros(n, dtype=bool)
    is_sea_bridge = np.zeros(n, dtype=bool)
    is_lake_bridge = np.zeros(n, dtype=bool)
    yanwu_lock = np.zeros(n, dtype=bool)
    yanwu_lock_y = np.zeros(n, dtype=np.float64)

    for i in range(n):
        x, z = float(xy[i, 0]), float(xy[i, 1])
        sy = hmap.sample(x, z)
        surf_y[i] = sy

        over_sea = not point_in_poly(x, z, island_poly)
        over_lake = (not over_sea) and any(point_in_poly(x, z, lp) for lp in coastal_lakes)

        # Match HuandaoMainTrack's Yanwu Bridge exact deck elevation (including Yanwu Interchange overpass!)
        near_yanwu = False
        yanwu_y = YANWU_BRIDGE_Y
        if len(huandao_bridge_xy) > 0 and x < 0 and z > 4800.0:
            d2 = (huandao_bridge_xy[:, 0] - x) ** 2 + (huandao_bridge_xy[:, 1] - z) ** 2
            mi = int(np.argmin(d2))
            if d2[mi] < 28.0 * 28.0:
                near_yanwu = x < -2600.0
                yanwu_y = float(huandao_bridge_y[mi])
                # F2 crosses the open stretch between Baicheng and Zengshan.
                if d2[mi] < 18.0 * 18.0:
                    yanwu_lock[i] = True
                    yanwu_lock_y[i] = yanwu_y

        if over_sea or near_yanwu:
            is_bridge[i] = True
            is_sea_bridge[i] = True
            target_y[i] = max(yanwu_y, sy + OPEN_ROAD_CLEARANCE)
        elif over_lake:
            is_bridge[i] = True
            is_lake_bridge[i] = True
            target_y[i] = max(LAKE_BRIDGE_Y, sy + 1.8)
        else:
            target_y[i] = max(sy + OPEN_ROAD_CLEARANCE, 1.15)

    # F4 runs on the Zhannan flyover. The DEM follows Houdaixi Road
    # underneath. Set the deck before smoothing, for both race directions
    # and the shared corridor used by city streets and their guardrails.
    along = (xy[:, 0] + 2191) * .83 - (xy[:, 1] - 3054) * .56
    lateral = (xy[:, 0] + 2191) * .56 + (xy[:, 1] - 3054) * .83
    station = (along > -12) & (along < 207) & (np.abs(lateral) < 42)
    is_bridge[station] = True
    target_y[station] = np.maximum(target_y[station],
                                   np.interp(along[station], [-12, 32, 207], [17.4, 22.7, 22.7]))

    # Dilate bridge flag slightly (2 samples) so shore abutments carry clean concrete bridge skirts/piers
    bridge_pad = is_bridge.copy()
    for shift in (1, 2):
        if n > shift * 2:
            bridge_pad[:-shift] |= is_bridge[shift:]
            bridge_pad[shift:] |= is_bridge[:-shift]

    # Gentle Gaussian smooth (sigma=14m) stays glued closely to real DEM slopes while removing 30m DEM stair-steps
    step = float(arc[-1]) / max(n - 1, 1)
    sigma_idx = max(1.6, 14.0 / max(step, 1.0))
    rad = int(math.ceil(sigma_idx * 2.5))
    kx = np.arange(-rad, rad + 1, dtype=np.float64)
    ker = np.exp(-0.5 * (kx / sigma_idx) ** 2)
    ker /= np.sum(ker)
    sm = np.convolve(np.pad(target_y, rad, mode="edge"), ker, mode="valid")

    # Lock stages directly riding Yanwu Bridge to HuandaoMainTrack's exact arch elevation
    # so the Yanwu Interchange overpass keeps full headroom in every stage race as well.
    sm = np.where(yanwu_lock, yanwu_lock_y, sm)

    # Enforce minimum bridge deck clearance above sea & Yundang Lake
    sm = np.where(is_sea_bridge, np.maximum(sm, YANWU_BRIDGE_Y - 0.15), sm)
    sm = np.where(is_lake_bridge, np.maximum(sm, LAKE_BRIDGE_Y - 0.15), sm)

    # Leave room for centimetre rounding of both XZ and height.
    max_grade -= 0.003
    # Constrain both envelopes in both directions. A forward-only limiter
    # biases switchbacks uphill/downhill depending on race direction. Their
    # midpoint is also grade-limited and invariant under reversing the route.
    lower = sm.copy()
    upper = sm.copy()
    for order in (range(n - 1), range(n - 2, -1, -1)):
        for i in order:
            a, b = (i, i + 1) if order.step > 0 else (i + 1, i)
            limit = segs[i] * max_grade
            lower[b] = min(lower[b], lower[a] + limit)
            upper[b] = max(upper[b], upper[a] - limit)
    sm = (lower + upper) * 0.5

    for _ in range(2):
        nxt = sm.copy()
        nxt[1:-1] = 0.52 * sm[1:-1] + 0.24 * (sm[:-2] + sm[2:])
        sm = nxt

    return sm, surf_y, bridge_pad


def audit_and_build_chevrons(
    xy: np.ndarray, ys: np.ndarray, hw_arr: np.ndarray, start_idx: int, finish_idx: int
) -> Tuple[dict, List[List[int]]]:
    """Compute honest curvature/radius/grade metrics, verify zero ribbon folding under
    per-sample variable road half-width, and detect outer curve chevron locations."""
    n = len(xy)
    segs = np.hypot(np.diff(xy[:, 0]), np.diff(xy[:, 1]))
    arc = np.concatenate([[0.0], np.cumsum(segs)])
    race_m = float(arc[finish_idx] - arc[start_idx])

    fwd = np.zeros((n, 2), dtype=np.float64)
    for i in range(n):
        i0 = max(0, i - 1)
        i1 = min(n - 1, i + 1)
        d = xy[i1] - xy[i0]
        l = math.hypot(d[0], d[1])
        fwd[i] = d / max(l, 1e-6)
    right = np.column_stack([-fwd[:, 1], fwd[:, 0]])

    shoulder_w = hw_arr + 1.55
    folded_count = 0
    for side in (-1.0, 1.0):
        edge = xy + right * (side * shoulder_w[:, None])
        de = edge[1:] - edge[:-1]
        dot_fwd = de[:, 0] * fwd[:-1, 0] + de[:, 1] * fwd[:-1, 1]
        folded_count += int(np.sum(dot_fwd <= 0.05))

    race_arc = arc[start_idx : finish_idx + 1] - arc[start_idx]
    race_xy = xy[start_idx : finish_idx + 1]
    steps15 = np.arange(0.0, race_m, 15.0)
    rx = np.interp(steps15, race_arc, race_xy[:, 0])
    rz = np.interp(steps15, race_arc, race_xy[:, 1])
    turn_deg = 0.0
    bends = 0
    hairpins = 0
    for i in range(1, len(steps15) - 1):
        v1 = (rx[i] - rx[i - 1], rz[i] - rz[i - 1])
        v2 = (rx[i + 1] - rx[i], rz[i + 1] - rz[i])
        l1 = math.hypot(*v1)
        l2 = math.hypot(*v2)
        if l1 > 1.0 and l2 > 1.0:
            ang = math.degrees(math.acos(max(-1.0, min(1.0, (v1[0] * v2[0] + v1[1] * v2[1]) / (l1 * l2)))))
            turn_deg += ang
            if ang >= 20.0:
                bends += 1
            if ang >= 40.0:
                hairpins += 1

    min_r = 1e9
    min_clearance = 1e9
    max_grade_pct = 0.0
    chevrons: List[List[int]] = []
    last_chev_s = -999.0
    for i in range(1, n - 1):
        v1 = xy[i] - xy[i - 1]
        v2 = xy[i + 1] - xy[i]
        l1 = float(math.hypot(v1[0], v1[1]))
        l2 = float(math.hypot(v2[0], v2[1]))
        if l1 > 0.5 and l2 > 0.5:
            cos_a = max(-1.0, min(1.0, float((v1[0] * v2[0] + v1[1] * v2[1]) / (l1 * l2))))
            ang = math.acos(cos_a)
            if ang > 1e-4:
                r = 0.5 * (l1 + l2) / ang
                if r < min_r:
                    min_r = r
                clr = r - float(shoulder_w[i])
                if clr < min_clearance:
                    min_clearance = clr
                if start_idx + 4 <= i <= finish_idx - 4 and r < 58.0 and (arc[i] - last_chev_s) >= 18.0:
                    turn_right = (v2[0] * right[i, 0] + v2[1] * right[i, 1]) > 0.0
                    outer_side = -1 if turn_right else 1
                    chevrons.append([i, outer_side])
                    last_chev_s = float(arc[i])

    for i in range(1, n):
        ds = max(float(arc[i] - arc[i - 1]), 0.1)
        g = abs(float(ys[i] - ys[i - 1])) / ds * 100.0
        if g > max_grade_pct:
            max_grade_pct = g

    ry = ys[start_idx : finish_idx + 1]
    gain = float(np.sum(np.maximum(0.0, np.diff(ry))))
    loss = float(np.sum(np.maximum(0.0, -np.diff(ry))))
    metrics = {
        "length_m": round(race_m, 1),
        "deg_per_km": round(turn_deg / max(race_m / 1000.0, 0.01), 1),
        "bends": bends,
        "hairpins": hairpins,
        "ymin": round(float(np.min(ry)), 1),
        "ymax": round(float(np.max(ry)), 1),
        "gain_m": round(gain, 1),
        "loss_m": round(loss, 1),
        "min_radius_m": round(min_r, 1),
        "min_clearance_m": round(min_clearance, 1),
        "folded_edges": folded_count,
        "ribbon_safe": bool(folded_count == 0 and min_clearance > 1.5),
        "max_grade_pct": round(max_grade_pct, 2),
        "chevron_count": len(chevrons),
    }
    return metrics, chevrons


def osm_offsets_m(xy: np.ndarray, paths: List[np.ndarray]) -> np.ndarray:
    """Distance to traced OSM segments, never joining disjoint paths with a straight line."""
    starts = np.vstack([p[:-1] for p in paths])
    vectors = np.vstack([np.diff(p, axis=0) for p in paths])
    norm_sq = np.maximum(np.sum(vectors ** 2, axis=1), 1e-12)
    offsets = np.empty(len(xy))
    for i in range(0, len(xy), 128):
        delta = xy[i:i + 128, None, :] - starts
        t = np.clip(np.sum(delta * vectors, axis=2) / norm_sq, 0.0, 1.0)
        residual = delta - t[:, :, None] * vectors
        offsets[i:i + 128] = np.sqrt(np.min(np.sum(residual ** 2, axis=2), axis=1))
    return offsets / WORLD_SCALE


def main() -> None:
    if not RAW_OSM.exists():
        raise FileNotFoundError(f"Missing OSM file: {RAW_OSM}")
    hmap = HeightSampler(HMAP_BIN, HMAP_META)
    overview = json.loads(OVERVIEW_JSON.read_text(encoding="utf-8"))
    island_poly = overview["island_polygon"]

    # Coastal sea-level lakes only (Yundang Lake etc.); mountain reservoirs sit beside roads on hillside
    coastal_lakes: List[List[List[float]]] = []
    for lk in overview.get("lakes", []):
        lpts = lk.get("pts", [])
        if len(lpts) < 3:
            continue
        cx = sum(p[0] for p in lpts) / len(lpts)
        cz = sum(p[1] for p in lpts) / len(lpts)
        if hmap.sample(cx, cz) < 5.0:
            coastal_lakes.append(lpts)

    # Reference Yanwu Bridge elevation from HuandaoMainTrack
    hb_xy_list: List[List[float]] = []
    hb_y_list: List[float] = []
    if HUANDAO_JSON.exists():
        ht = json.loads(HUANDAO_JSON.read_text(encoding="utf-8"))
        for s in ht.get("samples", []):
            if s["kind"] in ("bridge", "open") and s["z"] > 4800.0 and s["x"] < 0:
                hb_xy_list.append([float(s["x"]), float(s["z"])])
                hb_y_list.append(float(s["y"]))
    huandao_bridge_xy = np.asarray(hb_xy_list, dtype=np.float64) if hb_xy_list else np.zeros((0, 2))
    huandao_bridge_y = np.asarray(hb_y_list, dtype=np.float64) if hb_y_list else np.zeros((0,))

    osm = json.loads(RAW_OSM.read_text(encoding="utf-8"))

    # adj[u] = [(v, dist, name, highway, tunnel, way_id)]
    adj: Dict[int, List[Tuple[int, float, str, str, bool, int]]] = {}
    npos: Dict[int, Tuple[float, float]] = {}
    way_tags: Dict[int, dict] = {}
    for el in osm.get("elements", []):
        if el.get("type") != "way" or "geometry" not in el:
            continue
        tags = el.get("tags", {})
        hw = tags.get("highway", "")
        if not hw:
            continue
        wid = int(el.get("id", -1))
        way_tags[wid] = tags
        nm = tags.get("name", "")
        tun = tags.get("tunnel", "") in ("yes", "covered", "building_passage")
        nds = el.get("nodes", [])
        geom = el["geometry"]
        if len(nds) != len(geom):
            continue
        for nid, g in zip(nds, geom):
            if nid not in npos:
                npos[nid] = project(g["lat"], g["lon"])
        for i in range(len(nds) - 1):
            u, v = nds[i], nds[i + 1]
            d = math.hypot(npos[v][0] - npos[u][0], npos[v][1] - npos[u][1])
            adj.setdefault(u, []).append((v, d, nm, hw, tun, wid))
            adj.setdefault(v, []).append((u, d, nm, hw, tun, wid))

    def trace_path(
        u0: int,
        u1: int,
        edge_id: str,
        prefer_names: Optional[List[str]] = None,
        avoid_names: Optional[List[str]] = None,
        prefer_hw: Optional[List[str]] = None,
        avoid_hw: Optional[set] = None,
        prefer_hill: bool = False,
    ) -> Tuple[np.ndarray, Set[int], np.ndarray, np.ndarray]:
        pq = [(0.0, u0)]
        dist = {u0: 0.0}
        prev: Dict[int, Tuple[int, int]] = {}
        while pq:
            c, u = heapq.heappop(pq)
            if u == u1:
                break
            if c > dist.get(u, 1e18):
                continue
            for v, d, nm, hw, _tun, wid in adj.get(u, []):
                w = d
                if avoid_hw and hw in avoid_hw:
                    w *= 15.0
                if prefer_hw and hw in prefer_hw:
                    w *= 0.65
                if avoid_names and any(an in nm for an in avoid_names):
                    w *= 12.0
                if prefer_names and any(pn in nm for pn in prefer_names):
                    w *= 0.40
                if prefer_hill:
                    hv = hmap.sample(*npos[v])
                    if hv > 40.0:
                        w *= 0.35
                    elif hv > 22.0:
                        w *= 0.60
                nc = c + w
                if nc < dist.get(v, 1e18):
                    dist[v] = nc
                    prev[v] = (u, wid)
                    heapq.heappush(pq, (nc, v))
        if u1 not in prev:
            raise RuntimeError(f"Disconnected OSM nodes: {u0} -> {u1}")
        pts = []
        seg_wids: List[int] = []
        wids: Set[int] = set()
        cur = u1
        while cur != u0:
            pts.append(npos[cur])
            p_u, wid = prev[cur]
            seg_wids.append(wid)
            if wid > 0:
                wids.add(wid)
            cur = p_u
        pts.append(npos[u0])
        pts.reverse()
        seg_wids.reverse()
        raw_xy = np.asarray(pts, dtype=np.float64)
        # Assign per-vertex real lane count & calibrated width from each traversed OSM way
        raw_lanes = np.zeros(len(pts), dtype=np.int32)
        raw_widths = np.zeros(len(pts), dtype=np.float64)
        for i in range(len(pts)):
            wid_i = seg_wids[min(i, len(seg_wids) - 1)]
            sy_i = hmap.sample(float(raw_xy[i, 0]), float(raw_xy[i, 1]))
            ln_i, wd_i = classify_osm_segment(way_tags.get(wid_i, {}), edge_id, sy_i)
            raw_lanes[i] = ln_i
            raw_widths[i] = wd_i
        return raw_xy, wids, raw_lanes, raw_widths, seg_wids

    nodes = {
        "TWIN":        10268972485,
        # Exact OSM north landing of Yanwu Bridge (w127162581) meeting Lujiangdao (w183328702),
        # flush with HuandaoMainTrack sample[0] (-5038.7, 4858.68) — avoids snapping onto Minzu Rd cul-de-sac.
        "SHAPOWEI":    1408154510,
        "LUJIANG":     1223210121,
        "BAILUZHOU":   1426437491,
        "HUWEI":       1724712875,
        "ZHENHAI":     4723005320,
        "WENPING_IC":  2465595348,
        "WENZAO_DP":   1761713074,
        "GUAIPO":      2815371456,
        "ZENG":        13625478381,
        "DP_HUB":      2815371446,
        "DS_LAKE":     2815371698,
        "YUNDING_TOP": 5336889903,
    }

    edge_specs = {
        "S1": ("TWIN", "SHAPOWEI", "演武大桥 · 沙坡尾", "city", 14.0,
               ["演武大桥"], None, None, None, False),
        "S2": ("SHAPOWEI", "LUJIANG", "鹭江道 · 鼓浪屿岸线", "city", 14.0,
               ["鹭江道", "升平路"], ["民族路"], None, {"trunk"}, False),
        "S3": ("LUJIANG", "ZHENHAI", "思明老城 · 镇海路", "city", 14.0,
               ["开元路", "大同路", "镇海路", "思明南路", "公园东路"], None, None, {"trunk"}, False),
        "S4": ("ZHENHAI", "WENPING_IC", "虎园路 · 钟鼓山隧道", "city", 14.0,
               ["虎园路", "钟鼓山", "文园路"], None, None, {"trunk"}, False),
        "S5": ("LUJIANG", "BAILUZHOU", "西堤 · 白鹭洲湖湾", "city", 14.0,
               ["西堤", "筼筜路", "白鹭洲路"], None, None, {"trunk"}, False),
        "S6": ("BAILUZHOU", "HUWEI", "狐尾山 · 海山路盘山", "touge", 12.5,
               ["筼筜路", "湖滨西路", "海山路"], None, None, {"trunk"}, True),
        "S7": ("BAILUZHOU", "WENPING_IC", "白鹭洲 · 湖滨南/文园", "city", 14.0,
               ["白鹭洲路", "湖滨南路", "文园路", "万寿路"], None, None, {"trunk"}, False),
        "F1": ("TWIN", "ZENG", "演武大桥 · 白城胡里山", "coast", 14.0,
               ["演武大桥", "环岛南路"], ["白城隧道", "环岛干道"], None, None, False),
        "F2": ("ZENG", "GUAIPO", "上李水库 · 龙虎山路", "foothill", 13.5,
               ["龙虎山路", "文屏路"], ["环岛干道"], None, {"trunk"}, False),
        "F3": ("GUAIPO", "WENPING_IC", "文屏路 · 怪坡盘山", "foothill", 13.5,
               ["文屏路"], ["环岛干道", "成功大道"], None, {"trunk"}, False),
        "F4": ("WENPING_IC", "WENZAO_DP", "文屏立交 · 东坪山西门", "foothill", 13.5,
               ["文屏路", "站东二路", "东坪山路"], None, None, {"trunk"}, False),
        "M1": ("GUAIPO", "DP_HUB", "龙虎北路 · 19连发卡", "touge", WIDTH_2L_TOUGE,
               ["龙虎北路"], ["环岛干道", "文屏路"], ["unclassified", "tertiary"], {"trunk"}, True),
        "M2": ("DP_HUB", "WENZAO_DP", "梅海岭 · 西坡盘山", "touge", WIDTH_2L_TOUGE,
               None, ["龙虎北路", "文屏路"], ["tertiary"], {"trunk", "primary"}, True),
        "M3": ("DP_HUB", "DS_LAKE", "东坪山顶 · 东山水库", "touge", WIDTH_2L_TOUGE,
               None, ["龙虎北路"], ["tertiary", "unclassified"], {"trunk", "primary"}, True),
        "M4": ("DS_LAKE", "YUNDING_TOP", "云顶岩 · 307m全岛极峰", "touge", WIDTH_2L_TOUGE,
               None, None, ["unclassified", "tertiary"], {"trunk", "primary"}, True),
    }

    osm_paths: Dict[str, np.ndarray] = {}
    edges_raw_xy: Dict[str, np.ndarray] = {}
    edges_raw_lanes: Dict[str, np.ndarray] = {}
    edges_raw_widths: Dict[str, np.ndarray] = {}
    edge_wids: Dict[str, Set[int]] = {}
    edge_meta: Dict[str, dict] = {}
    edge_verts: Dict[str, Tuple[str, str]] = {}
    shared_edges_out: List[dict] = []

    print("=== EXTRACTING 15 SHARED ATOMIC EDGES (REAL 2/4/6-LANE ALIGNED) ===")
    for eid, (a, b, label, rkind, _legacy_w, pref, av, phw, ahw, phill) in edge_specs.items():
        raw_xy, wids, raw_ln, raw_wd, seg_wids = trace_path(nodes[a], nodes[b], eid, pref, av, phw, ahw, phill)
        osm_paths[eid] = raw_xy
        if eid == "S2":
            # S2 steps 7m across the Zhenhai Rd median (w1336352380) between seaward Lujiangdao (w183328702)
            # and landward Lujiangdao (w183328696). Collapse that 1-segment perpendicular hop into its
            # intersection midpoint, keep Zhenhai Rd (220m cross-street) visible in chunks/barriers,
            # and also exclude the parallel opposite carriageway of Lujiangdao (w72239230).
            wids.discard(1336352380)
            wids.add(72239230)
            hop_idxs = [idx for idx, sw in enumerate(seg_wids) if sw == 1336352380]
            if len(hop_idxs) == 1:
                hi = hop_idxs[0]
                mid_pt = 0.5 * (raw_xy[hi] + raw_xy[hi + 1])
                raw_xy = np.vstack([raw_xy[:hi], mid_pt[None, :], raw_xy[hi + 2:]])
                raw_ln = np.concatenate([raw_ln[:hi], [6], raw_ln[hi + 2:]])
                raw_wd = np.concatenate([raw_wd[:hi], [WIDTH_6L], raw_wd[hi + 2:]])
        res_xy, res_ln, res_wd = resample_profile(raw_xy, raw_ln, raw_wd, SAMPLE_STEP)
        edges_raw_xy[eid] = res_xy
        edges_raw_lanes[eid] = res_ln
        edges_raw_widths[eid] = res_wd
        edge_wids[eid] = wids
        edge_verts[eid] = (a, b)

        # Build smoothed terrain-aligned shared edge with variable 2/4/6-lane half-widths
        hw_e_pre, lf_e_pre, _lsig_e, alignment_hw = smooth_width_and_lanes(
            res_ln, res_wd, min_interior_m=130.0, min_end_m=100.0
        )
        min_rad_e = np.maximum(alignment_hw + 8.5, 16.0)
        sm_xy = smooth_xy_curvature_safe(res_xy, SAMPLE_STEP, min_radius=min_rad_e, keep_ends=True)
        u_pre = np.linspace(0.0, 1.0, len(hw_e_pre))
        u_sm = np.linspace(0.0, 1.0, len(sm_xy))
        hw_e = np.interp(u_sm, u_pre, hw_e_pre)
        lf_e = np.interp(u_sm, u_pre, lf_e_pre)
        sm_y, _sm_sy, sm_br = compute_aligned_elevation_and_bridges(
            sm_xy, hmap, island_poly, coastal_lakes, huandao_bridge_xy, huandao_bridge_y
        )
        edge_len = float(np.sum(np.hypot(np.diff(sm_xy[:, 0]), np.diff(sm_xy[:, 1]))))
        mean_w = round(float(np.mean(hw_e) * 2.0), 1)
        max_w = round(float(np.max(hw_e) * 2.0), 1)
        min_w = round(float(np.min(hw_e) * 2.0), 1)
        edge_meta[eid] = {
            "id": eid,
            "from": a,
            "to": b,
            "label": label,
            "road_kind": rkind,
            "width_m": mean_w,
            "min_width_m": min_w,
            "max_width_m": max_w,
            "raw_len_m": round(edge_len, 1),
            "way_ids": sorted(wids),
        }
        shared_edges_out.append({
            "id": eid,
            "from": a,
            "to": b,
            "label": label,
            "road_kind": rkind,
            "width_m": mean_w,
            "min_width_m": min_w,
            "max_width_m": max_w,
            "length_m": round(edge_len, 1),
            "way_ids": sorted(wids),
            "pts": [
                [
                    round(float(sm_xy[i, 0]), 2),
                    round(float(sm_y[i]), 2),
                    round(float(sm_xy[i, 1]), 2),
                    int(sm_br[i]),
                    round(float(hw_e[i]), 2),
                    round(float(lf_e[i]), 2),
                ]
                for i in range(len(sm_xy))
            ],
        })
        print(
            f"  {eid:3s} | {label:16s} | {edge_len/1000.0:4.2f} km | w={min_w:4.1f}..{max_w:4.1f}m"
            f" | y={sm_y.min():4.1f}..{sm_y.max():5.1f}m | bridges={int(sm_br.sum()):3d} | ways={len(wids)}"
        )

    # Each stage optionally defines a REAL-ROAD lead-in edge (slice ending at start node)
    # and a REAL-ROAD runoff edge (slice starting at finish node), OR None to keep start/finish
    # strictly inside the road ends (e.g., dead-end hilltops HUWEI & YUNDING_TOP).
    stage_defs = [
        {
            "id": "stage_01",
            "index_str": "01",
            "card_title": "鹭江初试",
            "hero_title": "鹭江老城初试",
            "subtitle_en": "LUJIANG HARBOR · STAGE 01",
            "location": "双子塔 → 鹭江道 → 思明老城",
            "start_title": "起点 · 01 鹭江初试（双子塔）",
            "finish_title": "终点 · 文屏立交",
            "difficulty": 2,
            "target_rank": 3,
            "width_m": 14.0,
            "time_mode": "fixed",
            "time_hours": 17.85,
            "is_circuit": False,
            "ai_skill_min": 0.72,
            "ai_skill_max": 0.84,
            "lead_edge": ("F1", True),   # Real Yanwu Bridge SE->TWIN approach!
            "runoff_edge": ("F3", True), # Continue SE along Wenping Rd past Wenping IC!
            "edges": [("S1", False), ("S2", False), ("S3", False), ("S4", False)],
        },
        {
            "id": "stage_02",
            "index_str": "02",
            "card_title": "鹭洲狐尾",
            "hero_title": "白鹭洲狐尾盘山",
            "subtitle_en": "BAILUZHOU & HUWEI · STAGE 02",
            "location": "沙坡尾 → 白鹭洲 → 狐尾山顶",
            "start_title": "起点 · 02 鹭洲狐尾（沙坡尾）",
            "finish_title": "终点 · 狐尾山海山顶",
            "difficulty": 2,
            "target_rank": 3,
            "width_m": 13.0,
            "time_mode": "fixed",
            "time_hours": 14.5,
            "is_circuit": False,
            "ai_skill_min": 0.75,
            "ai_skill_max": 0.86,
            "lead_edge": ("S1", False),   # Real approach into Shapowei!
            "runoff_edge": None,          # HUWEI hilltop dead-end: finish 45m before tip
            "edges": [("S2", False), ("S5", False), ("S6", False)],
        },
        {
            "id": "stage_03",
            "index_str": "03",
            "card_title": "上李怪坡",
            "hero_title": "上李水库怪坡",
            "subtitle_en": "SHANGLI RESERVOIR · STAGE 03",
            "location": "演武大桥 → 上李水库 → 怪坡",
            "start_title": "起点 · 03 上李怪坡（演武大桥）",
            "finish_title": "终点 · 文屏立交",
            "difficulty": 3,
            "target_rank": 3,
            "width_m": 13.5,
            "time_mode": "fixed",
            "time_hours": 15.5,
            "is_circuit": False,
            "ai_skill_min": 0.78,
            "ai_skill_max": 0.89,
            "lead_edge": ("S1", True),    # Real Yanwu Bridge NW->TWIN (matches Free Roam start!)
            "runoff_edge": ("F4", False), # Real continuation east
            "edges": [("F1", False), ("F2", False), ("F3", False)],
        },
        {
            "id": "stage_04",
            "index_str": "04",
            "card_title": "日落山城",
            "hero_title": "日落山城速降",
            "subtitle_en": "SUNSET DOWNHILL · STAGE 04",
            "location": "怪坡逆降 → 演武日落 → 鹭江",
            "start_title": "起点 · 04 日落山城（文屏）",
            "finish_title": "终点 · 鹭江日落港湾",
            "difficulty": 3,
            "target_rank": 2,
            "width_m": 13.5,
            "time_mode": "fixed",
            "time_hours": 17.80,
            "is_circuit": False,
            "ai_skill_min": 0.80,
            "ai_skill_max": 0.91,
            "lead_edge": ("F4", True),    # Real approach into Wenping IC
            "runoff_edge": ("S5", False), # Real continuation along Lujiang/Xidi
            "edges": [("F3", True), ("F2", True), ("F1", True), ("S1", False), ("S2", False)],
        },
        {
            "id": "stage_05",
            "index_str": "05",
            "card_title": "梅海盘山",
            "hero_title": "梅海岭盘山战",
            "subtitle_en": "MEIHAILING TOUGE · STAGE 05",
            "location": "文屏 → 梅海岭登顶 → 东山水库",
            "start_title": "起点 · 05 梅海盘山（文屏）",
            "finish_title": "终点 · 东山水库北门",
            "difficulty": 4,
            "target_rank": 2,
            "width_m": 12.5,
            "time_mode": "fixed",
            "time_hours": 18.25,
            "is_circuit": False,
            "ai_skill_min": 0.82,
            "ai_skill_max": 0.93,
            "lead_edge": ("F3", False),  # Real NW Wenping Rd approach into Wenping IC!
            "runoff_edge": ("M4", False), # Real continuation past Dongshan Reservoir
            "edges": [("F4", False), ("M2", True), ("M3", False)],
        },
        {
            "id": "stage_06",
            "index_str": "06",
            "card_title": "狐尾夜巡",
            "hero_title": "狐尾午夜巡航",
            "subtitle_en": "MIDNIGHT HARBOR · STAGE 06",
            "location": "狐尾山夜降 → 白鹭洲 → 双子塔",
            "start_title": "起点 · 06 狐尾夜巡（狐尾山）",
            "finish_title": "终点 · 演武大桥双子塔",
            "difficulty": 4,
            "target_rank": 2,
            "width_m": 13.0,
            "time_mode": "fixed",
            "time_hours": 22.5,
            "is_circuit": False,
            "ai_skill_min": 0.84,
            "ai_skill_max": 0.95,
            "lead_edge": None,            # HUWEI hilltop: start 55m down real road (zero cliff overhang!)
            "runoff_edge": ("F1", False), # Real Yanwu Bridge runoff past Twin Towers!
            "edges": [("S6", True), ("S7", False), ("S4", True), ("S3", True), ("S2", True), ("S1", True)],
        },
        {
            "id": "stage_07",
            "index_str": "07",
            "card_title": "云顶竞逐",
            "hero_title": "云顶峰发卡冲顶",
            "subtitle_en": "YUNDING SUMMIT · STAGE 07",
            "location": "上李水库 → 龙虎19发卡 → 云顶307m",
            "start_title": "起点 · 07 云顶竞逐（上李南）",
            "finish_title": "终点 · 云顶岩307m峰顶",
            "difficulty": 5,
            "target_rank": 1,
            "width_m": WIDTH_2L_TOUGE,
            "time_mode": "fixed",
            "time_hours": 0.5,
            "is_circuit": False,
            "ai_skill_min": 0.86,
            "ai_skill_max": 0.97,
            "lead_edge": ("F1", False),   # Real Huandao South approach into Zengcuo'an!
            "runoff_edge": None,          # YUNDING_TOP summit dead-end: finish 45m before peak tip
            "edges": [("F2", False), ("M1", False), ("M3", False), ("M4", False)],
        },
        {
            "id": "stage_08",
            "index_str": "08",
            "card_title": "鹭岛决战",
            "hero_title": "鹭岛山海决战",
            "subtitle_en": "LUDAO GRAND LOOP · STAGE 08",
            "location": "老城 → 东坪山 → 19发卡速降 → 双子塔",
            "start_title": "起点 · 08 鹭岛决战（双子塔）",
            "finish_title": "终点 · 演武大桥双子塔",
            "difficulty": 5,
            "target_rank": 1,
            "width_m": 12.5,
            "time_mode": "dynamic",
            "time_hours": 17.55,
            "is_circuit": True,
            "ai_skill_min": 0.88,
            "ai_skill_max": 0.99,
            "lead_edge": None,
            "runoff_edge": None,
            "edges": [
                ("S1", False), ("S2", False), ("S3", False), ("S4", False),
                ("F4", False), ("M2", True), ("M1", True), ("F2", True), ("F1", True),
            ],
        },
    ]

    print("\n=== BUILDING & AUDITING ALL 8 FREE-ROAM-ALIGNED HIGHWAYS ===")
    stages_out: List[dict] = []
    all_safe = True

    for sd in stage_defs:
        cur_node: Optional[str] = None
        acc_xy: Optional[np.ndarray] = None
        acc_ln: Optional[np.ndarray] = None
        acc_wd: Optional[np.ndarray] = None
        label_markers: List[Tuple[float, str]] = []
        edge_refs: List[dict] = []
        stage_wids: Set[int] = set()

        # Optional real-road lead-in before start node
        lead_len_actual = 0.0
        if sd["lead_edge"] is not None:
            leid, lrev = sd["lead_edge"]
            lxy = edges_raw_xy[leid][::-1].copy() if lrev else edges_raw_xy[leid].copy()
            lln = edges_raw_lanes[leid][::-1].copy() if lrev else edges_raw_lanes[leid].copy()
            lwd = edges_raw_widths[leid][::-1].copy() if lrev else edges_raw_widths[leid].copy()
            acc_xy, acc_ln, acc_wd = slice_profile_by_distance(lxy, lln, lwd, LEAD_IN_M, from_start=False)
            lead_len_actual = float(np.sum(np.hypot(np.diff(acc_xy[:, 0]), np.diff(acc_xy[:, 1]))))
            stage_wids |= edge_wids[leid]

        race_start_s = lead_len_actual
        for eid, rev in sd["edges"]:
            u, v = edge_verts[eid]
            if rev:
                u, v = v, u
            if cur_node is not None and cur_node != u:
                raise RuntimeError(f"Broken stage {sd['id']} at {eid}({rev}): expected {cur_node}, got {u}")
            cur_node = v
            exy = edges_raw_xy[eid][::-1].copy() if rev else edges_raw_xy[eid].copy()
            eln = edges_raw_lanes[eid][::-1].copy() if rev else edges_raw_lanes[eid].copy()
            ewd = edges_raw_widths[eid][::-1].copy() if rev else edges_raw_widths[eid].copy()
            stage_wids |= edge_wids[eid]
            if acc_xy is None:
                acc_xy, acc_ln, acc_wd = exy, eln, ewd
                label_markers.append((0.0, edge_meta[eid]["label"]))
            else:
                prev_was_lead = (len(edge_refs) == 0)
                acc_xy, acc_ln, acc_wd, exy, eln, ewd = trim_joint_backtrack_with_attrs(
                    acc_xy, acc_ln, acc_wd, exy, eln, ewd
                )
                prev_len = float(np.sum(np.hypot(np.diff(acc_xy[:, 0]), np.diff(acc_xy[:, 1]))))
                if prev_was_lead:
                    race_start_s = prev_len
                label_markers.append((prev_len, edge_meta[eid]["label"]))
                acc_xy = np.vstack([acc_xy, exy])
                acc_ln = np.concatenate([acc_ln, eln])
                acc_wd = np.concatenate([acc_wd, ewd])
            edge_refs.append({"id": eid, "rev": rev})

        assert acc_xy is not None and acc_ln is not None and acc_wd is not None
        race_end_s = float(np.sum(np.hypot(np.diff(acc_xy[:, 0]), np.diff(acc_xy[:, 1]))))

        # Optional real-road runoff past finish node
        if sd["runoff_edge"] is not None:
            reid, rrev = sd["runoff_edge"]
            rxy = edges_raw_xy[reid][::-1].copy() if rrev else edges_raw_xy[reid].copy()
            rln = edges_raw_lanes[reid][::-1].copy() if rrev else edges_raw_lanes[reid].copy()
            rwd = edges_raw_widths[reid][::-1].copy() if rrev else edges_raw_widths[reid].copy()
            run_xy, run_ln, run_wd = slice_profile_by_distance(rxy, rln, rwd, RUNOFF_M, from_start=True)
            acc_xy, acc_ln, acc_wd, run_xy, run_ln, run_wd = trim_joint_backtrack_with_attrs(
                acc_xy, acc_ln, acc_wd, run_xy, run_ln, run_wd
            )
            race_end_s = float(np.sum(np.hypot(np.diff(acc_xy[:, 0]), np.diff(acc_xy[:, 1]))))
            acc_xy = np.vstack([acc_xy, run_xy])
            acc_ln = np.concatenate([acc_ln, run_ln])
            acc_wd = np.concatenate([acc_wd, run_wd])
            stage_wids |= edge_wids[reid]
        elif sd["is_circuit"]:
            # Closed loop: roll the last ~65m (SE Yanwu Bridge approach into TWIN) to the front
            # so start_idx sits directly beside Shimao Twin Towers, and trim final ~25m so
            # finish gantry sits cleanly behind start without overlapping!
            roll_n = min(13, len(acc_xy) // 10)
            acc_xy = np.vstack([acc_xy[-roll_n:], acc_xy[:-roll_n]])[:-5]
            acc_ln = np.concatenate([acc_ln[-roll_n:], acc_ln[:-roll_n]])[:-5]
            acc_wd = np.concatenate([acc_wd[-roll_n:], acc_wd[:-roll_n]])[:-5]
            race_start_s = LEAD_IN_M
            race_end_s = float(np.sum(np.hypot(np.diff(acc_xy[:, 0]), np.diff(acc_xy[:, 1])))) - RUNOFF_M
        else:
            # Dead-end hilltop start or finish: keep start_idx/finish_idx cleanly inside real road
            if sd["lead_edge"] is None:
                race_start_s = LEAD_IN_M
            race_end_s = max(race_start_s + 100.0, race_end_s - RUNOFF_M)

        # Clean brief lane-count slivers & apply smooth 55m highway merge tapers
        acc_xy_r, acc_ln_r, acc_wd_r = resample_profile(acc_xy, acc_ln, acc_wd, SAMPLE_STEP)
        hw_pre, lf_pre, lsig_pre, alignment_hw = smooth_width_and_lanes(
            acc_ln_r, acc_wd_r, min_interior_m=145.0, min_end_m=165.0
        )

        min_rad_arr = np.maximum(alignment_hw + 8.8, 16.0)
        full_xy = smooth_xy_curvature_safe(acc_xy_r, SAMPLE_STEP, min_radius=min_rad_arr, keep_ends=True)

        # Map smoothed half-width & lane signal onto final arc-length parameterized full_xy
        pre_arc = np.concatenate([[0.0], np.cumsum(np.hypot(np.diff(acc_xy_r[:, 0]), np.diff(acc_xy_r[:, 1])))])
        full_segs = np.hypot(np.diff(full_xy[:, 0]), np.diff(full_xy[:, 1]))
        full_arc = np.concatenate([[0.0], np.cumsum(full_segs)])
        u_pre = pre_arc / max(float(pre_arc[-1]), 1.0)
        u_full = full_arc / max(float(full_arc[-1]), 1.0)
        full_hw = np.interp(u_full, u_pre, hw_pre)
        full_lf = np.interp(u_full, u_pre, lf_pre)
        full_lsig = np.interp(u_full, u_pre, lsig_pre)

        full_y, full_sy, full_bridge = compute_aligned_elevation_and_bridges(
            full_xy, hmap, island_poly, coastal_lakes, huandao_bridge_xy, huandao_bridge_y
        )

        total_s = float(full_arc[-1])
        # Curvature smoothing shortens switchbacks. Remap the timed finish
        # and labels to the final arc, preserving the real runoff distance.
        unsmoothed = float(pre_arc[-1])
        race_end_s = total_s - (unsmoothed - race_end_s)
        if sd["is_circuit"]:
            label_markers = [(s + LEAD_IN_M, label) for s, label in label_markers]

        start_idx = int(np.searchsorted(full_arc, race_start_s))
        finish_idx = int(np.searchsorted(full_arc, race_end_s))
        # Guarantee at least 50m behind start gantry for 6-car grid and 35m runoff past finish
        start_idx = max(11, min(len(full_xy) - 25, start_idx))
        finish_idx = max(start_idx + 20, min(len(full_xy) - 8, finish_idx))

        metrics, chevrons = audit_and_build_chevrons(full_xy, full_y, full_hw, start_idx, finish_idx)
        legs = [sd["lead_edge"], *sd["edges"], sd["runoff_edge"]]
        offsets = osm_offsets_m(full_xy, [osm_paths[leg[0]] for leg in legs if leg])
        if not metrics["ribbon_safe"]:
            all_safe = False

        # Measure tightness vs DEM on dry open sections
        open_mask = ~full_bridge
        if np.any(open_mask):
            dy_open = full_y[open_mask] - full_sy[open_mask]
            metrics["open_dy_min"] = round(float(dy_open.min()), 2)
            metrics["open_dy_max"] = round(float(dy_open.max()), 2)
        else:
            metrics["open_dy_min"] = 0.0
            metrics["open_dy_max"] = 0.0
        metrics["bridge_samples"] = int(full_bridge.sum())

        label_spans: List[List] = []
        for mi, (ms, lbl) in enumerate(label_markers):
            idx0 = 0 if mi == 0 else int(np.searchsorted(full_arc, ms * total_s / unsmoothed))
            idx0 = max(0, min(len(full_xy) - 1, idx0))
            if label_spans:
                label_spans[-1][1] = max(label_spans[-1][0], idx0 - 1)
            label_spans.append([idx0, len(full_xy) - 1, lbl])

        race_lsig = full_lsig[start_idx : finish_idx + 1]
        pct2 = float(np.mean(np.abs(race_lsig) < 0.5)) * 100.0
        pct4 = float(np.mean(race_lsig >= 0.5)) * 100.0
        pct6 = float(np.mean(race_lsig <= -0.5)) * 100.0
        min_w = round(float(np.min(full_hw) * 2.0), 1)
        max_w = round(float(np.max(full_hw) * 2.0), 1)
        start_w = round(float(full_hw[start_idx] * 2.0), 1)
        metrics["min_width_m"] = min_w
        metrics["max_width_m"] = max_w
        metrics["lane_pct"] = {"2L": round(pct2, 1), "4L": round(pct4, 1), "6L": round(pct6, 1)}

        print(
            f"  {sd['id']} ({sd['card_title']}) | {metrics['length_m']/1000.0:5.2f} km"
            f" | w={min_w:4.1f}..{max_w:4.1f}m (2L:{pct2:2.0f}% 4L:{pct4:2.0f}% 6L:{pct6:2.0f}%)"
            f" | r_min={metrics['min_radius_m']:4.1f}m clr={metrics['min_clearance_m']:4.1f}m fold={metrics['folded_edges']}"
            f" | {'SAFE' if metrics['ribbon_safe'] else 'WARN!'}"
            f" | OSM p95={np.percentile(offsets, 95):.1f}m"
        )

        # Quantize [x, y, z, is_bridge, surface_y, half_width, lane_sig] compactly
        # lane_sig in [-1, 1]: 0 = 2-lane, +1 = 4-lane, -1 = 6-lane
        pts_q = [
            [
                round(float(full_xy[i, 0]), 2),
                round(float(full_y[i]), 2),
                round(float(full_xy[i, 1]), 2),
                int(full_bridge[i]),
                round(float(full_sy[i]), 2),
                round(float(full_hw[i]), 2),
                round(float(full_lsig[i]), 3),
            ]
            for i in range(len(full_xy))
        ]
        stages_out.append({
            "id": sd["id"],
            "index_str": sd["index_str"],
            "card_title": sd["card_title"],
            "hero_title": sd["hero_title"],
            "subtitle_en": sd["subtitle_en"],
            "location": sd["location"],
            "start_title": sd["start_title"],
            "finish_title": sd["finish_title"],
            "difficulty": sd["difficulty"],
            "target_rank": sd["target_rank"],
            "width_m": max_w,
            "min_width_m": min_w,
            "max_width_m": max_w,
            "start_width_m": start_w,
            "length_km": round(metrics["length_m"] / 1000.0, 1),
            "time_mode": sd["time_mode"],
            "time_hours": sd["time_hours"],
            "is_circuit": sd["is_circuit"],
            "ai_skill_min": sd["ai_skill_min"],
            "ai_skill_max": sd["ai_skill_max"],
            "start_idx": start_idx,
            "finish_idx": finish_idx,
            "excluded_way_ids": sorted(stage_wids),
            "edges": edge_refs,
            "label_spans": label_spans,
            "chevrons": chevrons,
            "metrics": metrics,
            "pts": pts_q,
        })

    payload = {
        "version": 3,
        "world_scale": WORLD_SCALE,
        "sample_step_m": SAMPLE_STEP,
        "max_grade": MAX_GRADE,
        "all_ribbon_safe": all_safe,
        "edges": list(edge_meta.values()),
        "shared_edges": shared_edges_out,
        "stages": stages_out,
    }
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    size_kb = OUT_JSON.stat().st_size / 1024.0
    print(f"\nSaved {OUT_JSON} ({size_kb:.1f} KB), all_ribbon_safe={all_safe}")
    if not all_safe:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
