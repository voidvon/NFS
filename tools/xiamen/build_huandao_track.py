#!/usr/bin/env python3
"""Extract the flagship Siming (Yanwu Bridge) -> Huandao Arterial -> Software Park II sprint track
aligned to real-world Xiamen DEM elevations, mountain bore tunnels, and Qianpu cut-and-cover underpass."""

from __future__ import annotations

import heapq
import json
import math
from collections import defaultdict
from pathlib import Path
from typing import Dict, List, Tuple

import numpy as np
from PIL import Image, ImageDraw

REPO_ROOT = Path(__file__).resolve().parents[2]
RAW_CORE = REPO_ROOT / "tools" / "xiamen" / "raw" / "xiamen_core.json"
HMAP_BIN = REPO_ROOT / "resources" / "xiamen" / "xiamen_heightmap.bin"
HMAP_META = REPO_ROOT / "resources" / "xiamen" / "xiamen_heightmap.json"
OUT_JSON = REPO_ROOT / "resources" / "xiamen" / "huandao_main_track.json"
PREVIEW_PNG = REPO_ROOT / "tools" / "xiamen" / "huandao_track_preview.png"
PROFILE_PNG = REPO_ROOT / "tools" / "xiamen" / "huandao_elevation_profile.png"

REF_LAT = 24.492
REF_LON = 118.126
METERS_PER_DEG_LAT = 110760.0
METERS_PER_DEG_LON = 111320.0 * math.cos(math.radians(REF_LAT))
WORLD_SCALE = 0.5
SAMPLE_STEP = 6.0  # meters between uniform spline samples
OPEN_ROAD_CLEARANCE = 0.35  # road deck offset above terrain surface
UNDERPASS_DEPTH = 8.4       # depth below surface ground (clear height 7.2m + 1.2m cover slab)
UNDERPASS_RAMP_LEN = 150.0  # open-air concrete U-trench ramp length on each end
UNDERPASS_PAD_EXT = 16.0    # slight extension beyond OSM tunnel endpoints for gentle <=6.4% grade
WIDTH_4L = 17.5             # 4-lane bidirectional (mountain tunnel belt: Baicheng/Zengshan/Jinshanzhai/Moxishan)
WIDTH_6L = 22.0             # 6-lane bidirectional (Yanwu Bridge + Huandao East expressway & Qianpu underpass)
TAPER_SIGMA_M = 20.0        # ~55m highway merge/diverge taper
S_TAPER_WEST = 1390.0       # 6L -> 4L on Yanwu approach bridge (~132m before Baicheng tunnel portal)
S_TAPER_EAST = 4820.0       # 4L -> 6L after Moxishan tunnel exit (~131m past portal)


def project(lat: float, lon: float) -> Tuple[float, float]:
    return (
        (lon - REF_LON) * METERS_PER_DEG_LON * WORLD_SCALE,
        -(lat - REF_LAT) * METERS_PER_DEG_LAT * WORLD_SCALE,
    )


def dist_point_to_samples(p: Tuple[float, float], pts: np.ndarray) -> float:
    d2 = np.sum((pts - np.array(p, dtype=np.float64)) ** 2, axis=1)
    return float(math.sqrt(float(np.min(d2))))


def smooth_points(pts: np.ndarray, iterations: int = 8, alpha: float = 0.35) -> np.ndarray:
    """Gentle Laplacian smoothing keeping endpoints fixed."""
    out = pts.copy()
    for _ in range(iterations):
        nxt = out.copy()
        nxt[1:-1] = (1.0 - alpha) * out[1:-1] + alpha * 0.5 * (out[:-2] + out[2:])
        out = nxt
    return out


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


def smoothstep01(t: float) -> float:
    t = max(0.0, min(1.0, t))
    return t * t * (3.0 - 2.0 * t)


def yanwu_bridge_deck_y(s: float) -> float:
    """Real-world Yanwu Bridge vertical profile: low coastal viaduct (3.8m, ~5.4m above sea)
    rising smoothly into an elevated overpass (7.6m) across Yanwu Interchange so the lower
    Yanwu Road sea-loop ramps pass cleanly above the water and beneath the mainline girder."""
    base = 3.8
    peak = 7.6
    if s <= 702.0 or s >= 1020.0:
        return base
    if s < 826.0:
        return base + (peak - base) * smoothstep01((s - 702.0) / (826.0 - 702.0))
    if s <= 874.0:
        return peak
    return base + (peak - base) * (1.0 - smoothstep01((s - 874.0) / (1020.0 - 874.0)))


def smooth_trapezoid(u: float, curve_frac: float = 0.22) -> float:
    """Linear ramp in middle with smooth quadratic easing at top and bottom (0 -> 1)."""
    u = max(0.0, min(1.0, u))
    c = max(0.01, min(0.45, curve_frac))
    # Normalized integral of trapezoidal velocity profile -> peak slope = 1 / (1 - c)
    norm = 1.0 - c
    if u < c:
        return (0.5 * u * u / c) / norm
    if u > 1.0 - c:
        d = 1.0 - u
        return 1.0 - (0.5 * d * d / c) / norm
    return (u - 0.5 * c) / norm


def resample_polyline(
    xy_pts: List[Tuple[float, float]],
    seg_meta: List[Tuple[str, str]],
    step: float,
    hmap: HeightSampler,
) -> Tuple[List[dict], List[dict]]:
    """Resample polyline with real DEM elevation, mountain tunnels, and urban underpass profiles."""
    xs = np.array([p[0] for p in xy_pts], dtype=np.float64)
    zs = np.array([p[1] for p in xy_pts], dtype=np.float64)
    segs = np.hypot(np.diff(xs), np.diff(zs))
    cum = np.concatenate([[0.0], np.cumsum(segs)])
    total = float(cum[-1])

    raw_xy = []
    meta = []
    dist = 0.0
    j = 0
    while dist < total:
        while j < len(cum) - 2 and cum[j + 1] < dist:
            j += 1
        span = max(cum[j + 1] - cum[j], 1e-9)
        t = max(0.0, min(1.0, (dist - cum[j]) / span))
        x = xs[j] + (xs[j + 1] - xs[j]) * t
        z = zs[j] + (zs[j + 1] - zs[j]) * t
        raw_xy.append((x, z))
        meta.append(seg_meta[min(j, len(seg_meta) - 1)])
        dist += step
    raw_xy.append((float(xs[-1]), float(zs[-1])))
    meta.append(seg_meta[-1])

    arr = smooth_points(np.asarray(raw_xy, dtype=np.float64), iterations=6, alpha=0.35)
    n = len(arr)
    arc = np.zeros(n, dtype=np.float64)
    for i in range(1, n):
        arc[i] = arc[i - 1] + math.hypot(arr[i, 0] - arr[i - 1, 0], arr[i, 1] - arr[i - 1, 1])

    # Raw terrain height along track
    surf_y = np.array([hmap.sample(float(arr[i, 0]), float(arr[i, 1])) for i in range(n)], dtype=np.float64)

    # Identify raw tunnel spans (>= 30m)
    raw_tunnels: List[Tuple[int, int, str]] = []
    i = 0
    while i < n:
        if meta[i][0] == "tunnel":
            j = i
            while j < n and meta[j][0] == "tunnel":
                j += 1
            if j - i >= 5:
                tname = meta[i][1]
                raw_tunnels.append((i, j - 1, tname))
            i = j
        else:
            i += 1

    # Classify each tunnel as 'mountain' (ridge rises high above portals) or 'underpass' (flat city street)
    tunnel_specs: List[dict] = []
    for i0, i1, tname in raw_tunnels:
        seg_surf = surf_y[i0 : i1 + 1]
        end_max = max(float(surf_y[i0]), float(surf_y[i1]))
        ridge_over = float(np.max(seg_surf)) - end_max
        t_kind = "mountain" if ridge_over > 8.0 or "前埔" not in tname else "underpass"
        if "前埔" in tname:
            t_kind = "underpass"
        tunnel_specs.append(
            {
                "name": tname,
                "tunnel_kind": t_kind,
                "start_idx": i0,
                "end_idx": i1,
                "start_s": round(float(arc[i0]), 2),
                "end_s": round(float(arc[i1]), 2),
                "length_m": round(float(arc[i1] - arc[i0]), 1),
                "ridge_over_m": round(ridge_over, 1),
            }
        )

    # Step 1: Baseline elevation from DEM + bridges + mountain tunnel interpolation
    elev = surf_y + OPEN_ROAD_CLEARANCE
    fixed_mask = np.zeros(n, dtype=bool)

    for i in range(n):
        if meta[i][0] == "bridge" and arr[i, 0] < -1450.0:
            # Yanwu Bridge coastal viaduct (~5.4m above sea, elevated to 7.6m over Yanwu Interchange)
            elev[i] = yanwu_bridge_deck_y(float(arc[i]))
            fixed_mask[i] = True

    for ts in tunnel_specs:
        i0, i1 = ts["start_idx"], ts["end_idx"]
        if ts["tunnel_kind"] == "mountain":
            # Ensure portals stay low enough that the mountain ridge clearly covers the tunnel roof
            # (with >=11m clearance above road deck, avoiding exposed vault roofs like Moxishan entry).
            peak_surf = float(np.max(surf_y[i0 : i1 + 1]))
            max_portal_y = max(3.5, peak_surf - 12.0)
            y0 = min(float(surf_y[i0]) + OPEN_ROAD_CLEARANCE, max_portal_y)
            y1 = min(float(surf_y[i1]) + OPEN_ROAD_CLEARANCE, max_portal_y)
            s0, s1 = float(arc[i0]), float(arc[i1])
            for k in range(i0, i1 + 1):
                u = (float(arc[k]) - s0) / max(s1 - s0, 1e-6)
                elev[k] = y0 + (y1 - y0) * u
            fixed_mask[i0 : i1 + 1] = True
        else:
            # Flat surface reference pad for underpass before carving dive
            pad_y = max(float(np.median(surf_y[i0 : i1 + 1])), 5.2) + OPEN_ROAD_CLEARANCE
            for k in range(i0, i1 + 1):
                elev[k] = pad_y

    # Bridge spans between tunnels or across valleys stay cleanly elevated between adjacent decks
    i = 0
    while i < n:
        if meta[i][0] == "bridge" and arr[i, 0] >= -1450.0:
            j = i
            while j < n and meta[j][0] == "bridge":
                j += 1
            if i > 0 and j < n:
                y0, y1 = float(elev[i - 1]), float(elev[j])
                s0, s1 = float(arc[i - 1]), float(arc[j])
                for k in range(i, j):
                    u = (float(arc[k]) - s0) / max(s1 - s0, 1e-6)
                    elev[k] = max(float(surf_y[k]) + 0.85, y0 + (y1 - y0) * u)
                fixed_mask[i:j] = True
            i = j
        else:
            i += 1

    # Smooth longitudinal profile so vertical curves feel natural & driveable (grade <= ~6.5%)
    for _ in range(130):
        nxt = elev.copy()
        nxt[1:-1] = 0.25 * elev[:-2] + 0.50 * elev[1:-1] + 0.25 * elev[2:]
        # Keep Yanwu Bridge crisp over the sea (including the Yanwu Interchange overpass);
        # clamp mountain tunnel decks below their ridge peaks.
        for k in range(n):
            if meta[k][0] == "bridge" and arr[k, 0] < -1650.0:
                nxt[k] = yanwu_bridge_deck_y(float(arc[k]))
        for ts in tunnel_specs:
            if ts["tunnel_kind"] == "mountain":
                i0, i1 = ts["start_idx"], ts["end_idx"]
                cap = max(3.5, float(np.max(surf_y[i0 : i1 + 1])) - 12.0)
                nxt[i0 : i1 + 1] = np.minimum(nxt[i0 : i1 + 1], cap)
        elev = nxt

    # Re-pin mountain tunnel interiors as smooth linear grades between clamped portal elevations
    # and make tightly spaced tunnel pairs meet smoothly at a shared viaduct height!
    mountain_tunnels = [ts for ts in tunnel_specs if ts["tunnel_kind"] == "mountain"]
    for ts in mountain_tunnels:
        i0, i1 = ts["start_idx"], ts["end_idx"]
        cap = max(3.5, float(np.max(surf_y[i0 : i1 + 1])) - 12.0)
        ts["_cap"] = cap
        ts["_y0"] = min(float(elev[i0]), cap)
        ts["_y1"] = min(float(elev[i1]), cap)

    for a_idx in range(len(mountain_tunnels) - 1):
        ta = mountain_tunnels[a_idx]
        tb = mountain_tunnels[a_idx + 1]
        gap = tb["start_s"] - ta["end_s"]
        if 0.0 < gap < 320.0:
            shared_y = min(ta["_cap"], tb["_cap"], 0.5 * (ta["_y1"] + tb["_y0"]))
            ta["_y1"] = shared_y
            tb["_y0"] = shared_y
            i0, i1 = ta["end_idx"], tb["start_idx"]
            for k in range(i0, i1 + 1):
                # Short gaps between mountain tunnels sit in deep rock-cut valleys/viaducts at shared_y
                # so the road stays smooth instead of spiking over the saddle ridge.
                elev[k] = shared_y
                if meta[k][0] == "open":
                    meta[k] = ("bridge", "环岛干道 · 山谷高架桥")

    for ts in mountain_tunnels:
        i0, i1 = ts["start_idx"], ts["end_idx"]
        y0, y1 = ts.pop("_y0"), ts.pop("_y1")
        peak_surf = float(np.max(surf_y[i0 : i1 + 1]))
        ts.pop("_cap", None)
        s0, s1 = float(arc[i0]), float(arc[i1])
        for k in range(i0, i1 + 1):
            u = (float(arc[k]) - s0) / max(s1 - s0, 1e-6)
            elev[k] = y0 + (y1 - y0) * u
        ts["surface_y"] = round(peak_surf, 2)
        ts["entry_y"] = round(y0, 2)
        ts["exit_y"] = round(y1, 2)
        ts["ramp_start_s"] = ts["start_s"]
        ts["covered_start_s"] = ts["start_s"]
        ts["covered_end_s"] = ts["end_s"]
        ts["ramp_end_s"] = ts["end_s"]
        ts["floor_y"] = round(min(y0, y1), 2)

    # Extra gentle smoothing right around mountain portal joints (keep inside cap!)
    for _ in range(25):
        nxt = elev.copy()
        for ts in mountain_tunnels:
            for center in (ts["start_idx"], ts["end_idx"]):
                for k in range(max(1, center - 12), min(n - 1, center + 13)):
                    nxt[k] = 0.25 * elev[k - 1] + 0.50 * elev[k] + 0.25 * elev[k + 1]
        elev = nxt

    # Step 2: Carve genuine urban cut-and-cover underpass (前埔/会展中心下穿隧道)
    for ts in tunnel_specs:
        if ts["tunnel_kind"] != "underpass":
            continue
        i0, i1 = ts["start_idx"], ts["end_idx"]
        ramp_s0 = max(float(arc[0]), float(arc[i0]) - UNDERPASS_PAD_EXT)
        ramp_s1 = min(float(arc[-1]), float(arc[i1]) + UNDERPASS_PAD_EXT)
        cov_s0 = ramp_s0 + UNDERPASS_RAMP_LEN
        cov_s1 = ramp_s1 - UNDERPASS_RAMP_LEN
        if cov_s1 - cov_s0 < 90.0:
            mid_s = 0.5 * (ramp_s0 + ramp_s1)
            cov_s0 = mid_s - 50.0
            cov_s1 = mid_s + 50.0

        # Sample surface ground right over the underpass
        pad_surf = max(float(np.median(surf_y[i0 : i1 + 1])), 5.2)
        floor_y = pad_surf - UNDERPASS_DEPTH  # ~ -3.2m (dry inside masked island!)

        def idx_for_s(target_s: float) -> int:
            return int(np.argmin(np.abs(arc - target_s)))

        ri0, ci0, ci1, ri1 = idx_for_s(ramp_s0), idx_for_s(cov_s0), idx_for_s(cov_s1), idx_for_s(ramp_s1)
        y_start = max(pad_surf + OPEN_ROAD_CLEARANCE, float(elev[ri0]))
        y_end = max(pad_surf + OPEN_ROAD_CLEARANCE, float(elev[ri1]))
        # Ensure surface just before/after ramps meets smoothly with open track
        for k in range(ri0, ri1 + 1):
            sk = float(arc[k])
            if sk <= cov_s0:
                u = (sk - ramp_s0) / max(cov_s0 - ramp_s0, 1e-6)
                elev[k] = y_start + (floor_y - y_start) * smooth_trapezoid(u, 0.24)
            elif sk >= cov_s1:
                u = (sk - cov_s1) / max(ramp_s1 - cov_s1, 1e-6)
                elev[k] = floor_y + (y_end - floor_y) * smooth_trapezoid(u, 0.24)
            else:
                elev[k] = floor_y

        # Smooth outer 35m apron leading into the trench lip
        for side_idx in (ri0, ri1):
            for _ in range(12):
                nxt = elev.copy()
                lo = max(1, side_idx - 10)
                hi = min(n - 1, side_idx + 11)
                for k in range(lo, hi):
                    if ri0 < k < ri1:
                        continue
                    nxt[k] = 0.25 * elev[k - 1] + 0.50 * elev[k] + 0.25 * elev[k + 1]
                elev = nxt

        ts["ramp_start_idx"] = ri0
        ts["covered_start_idx"] = ci0
        ts["covered_end_idx"] = ci1
        ts["ramp_end_idx"] = ri1
        ts["ramp_start_s"] = round(float(arc[ri0]), 2)
        ts["covered_start_s"] = round(float(arc[ci0]), 2)
        ts["covered_end_s"] = round(float(arc[ci1]), 2)
        ts["ramp_end_s"] = round(float(arc[ri1]), 2)
        ts["surface_y"] = round(pad_surf, 2)
        ts["floor_y"] = round(floor_y, 2)
        ts["entry_y"] = round(float(elev[ri0]), 2)
        ts["exit_y"] = round(float(elev[ri1]), 2)

    # Mark ramp vs covered kind cleanly in sample metadata
    sample_kinds = [m[0] for m in meta]
    sample_labels = [m[1] for m in meta]
    for ts in tunnel_specs:
        if ts["tunnel_kind"] == "underpass":
            for k in range(ts["ramp_start_idx"], ts["covered_start_idx"]):
                sample_kinds[k] = "ramp"
                sample_labels[k] = ts["name"]
            for k in range(ts["covered_start_idx"], ts["covered_end_idx"] + 1):
                sample_kinds[k] = "tunnel"
                sample_labels[k] = ts["name"]
            for k in range(ts["covered_end_idx"] + 1, ts["ramp_end_idx"] + 1):
                sample_kinds[k] = "ramp"
                sample_labels[k] = ts["name"]

    # Compute real-world 6L / 4L / 6L half-width and signed lane signal (4L = +1.0, 6L = -1.0)
    # with smooth ~55m highway merge/diverge tapers placed safely outside tunnel portals.
    raw_hw = np.full(n, WIDTH_6L * 0.5, dtype=np.float64)
    raw_lsig = np.full(n, -1.0, dtype=np.float64)
    for i in range(n):
        if S_TAPER_WEST <= float(arc[i]) <= S_TAPER_EAST:
            raw_hw[i] = WIDTH_4L * 0.5
            raw_lsig[i] = 1.0
    if n >= 3 and TAPER_SIGMA_M > 0.0:
        step_est = max(float(arc[-1]) / max(n - 1, 1), 1.0)
        sigma_pts = TAPER_SIGMA_M / step_est
        rad = max(1, int(math.ceil(sigma_pts * 3.5)))
        kx = np.arange(-rad, rad + 1, dtype=np.float64)
        kern = np.exp(-0.5 * (kx / sigma_pts) ** 2)
        kern /= np.sum(kern)
        hw_arr = np.convolve(np.pad(raw_hw, rad, mode="edge"), kern, mode="valid")
        lsig_arr = np.convolve(np.pad(raw_lsig, rad, mode="edge"), kern, mode="valid")
    else:
        hw_arr = raw_hw
        lsig_arr = raw_lsig
    # Pin tunnel portals & interiors to exact constant widths so tunnel vaults/headwalls sit flush.
    for ts in tunnel_specs:
        t_hw = (WIDTH_4L * 0.5) if ts["tunnel_kind"] == "mountain" else (WIDTH_6L * 0.5)
        t_lsig = 1.0 if ts["tunnel_kind"] == "mountain" else -1.0
        lo = max(0, int(ts.get("ramp_start_idx", ts["start_idx"])) - 3)
        hi = min(n - 1, int(ts.get("ramp_end_idx", ts["end_idx"])) + 3)
        hw_arr[lo : hi + 1] = t_hw
        lsig_arr[lo : hi + 1] = t_lsig

    samples = []
    for i in range(n):
        p_prev = arr[max(0, i - 1)]
        p_next = arr[min(n - 1, i + 1)]
        dx = float(p_next[0] - p_prev[0])
        dz = float(p_next[1] - p_prev[1])
        l = math.hypot(dx, dz) or 1.0
        fx, fz = dx / l, dz / l
        rx, rz = -fz, fx
        samples.append(
            {
                "s": round(float(arc[i]), 2),
                "x": round(float(arr[i, 0]), 2),
                "y": round(float(elev[i]), 2),
                "surface_y": round(float(surf_y[i]), 2),
                "z": round(float(arr[i, 1]), 2),
                "fx": round(fx, 5),
                "fz": round(fz, 5),
                "rx": round(rx, 5),
                "rz": round(rz, 5),
                "hw": round(float(hw_arr[i]), 3),
                "lane_sig": round(float(lsig_arr[i]), 4),
                "kind": sample_kinds[i],
                "label": sample_labels[i],
            }
        )
    return samples, tunnel_specs


def render_elevation_profile(samples: List[dict], tunnels: List[dict], out_path: Path) -> None:
    W, H = 1400, 460
    img = Image.new("RGB", (W, H), (22, 30, 42))
    draw = ImageDraw.Draw(img)
    pad_l, pad_r, pad_t, pad_b = 58, 30, 32, 48
    max_s = max(s["s"] for s in samples)
    min_y = min(min(s["y"] for s in samples), -8.0) - 4.0
    max_y = max(max(s["surface_y"] for s in samples), max(s["y"] for s in samples)) + 8.0

    def tx(s_val: float) -> float:
        return pad_l + (s_val / max_s) * (W - pad_l - pad_r)

    def ty(y_val: float) -> float:
        return H - pad_b - ((y_val - min_y) / (max_y - min_y)) * (H - pad_t - pad_b)

    # Grid lines
    for gv in range(-10, int(max_y) + 10, 10):
        yy = ty(gv)
        col = (64, 120, 168) if gv == 0 else (38, 50, 66)
        draw.line([(pad_l, yy), (W - pad_r, yy)], fill=col, width=2 if gv == 0 else 1)
        draw.text((10, yy - 6), f"{gv:+d}m", fill=(170, 190, 210))

    # Sea level y = -1.6m
    draw.line([(pad_l, ty(-1.6)), (W - pad_r, ty(-1.6))], fill=(40, 168, 220), width=1)

    # Terrain surface fill
    surf_poly = [(tx(s["s"]), ty(s["surface_y"])) for s in samples]
    surf_poly.extend([(tx(max_s), H - pad_b), (tx(0.0), H - pad_b)])
    draw.polygon(surf_poly, fill=(48, 86, 62), outline=(92, 166, 112))

    # Road elevation line colored by kind
    col_map = {
        "bridge": (64, 210, 255),
        "tunnel": (255, 116, 60),
        "ramp": (255, 204, 72),
        "open": (130, 244, 160),
    }
    for i in range(len(samples) - 1):
        a, b = samples[i], samples[i + 1]
        draw.line([(tx(a["s"]), ty(a["y"])), (tx(b["s"]), ty(b["y"]))], fill=col_map[a["kind"]], width=4)

    for ts in tunnels:
        mid_s = 0.5 * (ts["ramp_start_s"] + ts["ramp_end_s"])
        draw.text((tx(mid_s) - 24, pad_t - 18), f"{ts['name']} ({ts['tunnel_kind']})", fill=(255, 220, 180))

    for km in range(0, int(max_s // 1000) + 1):
        xx = tx(km * 1000.0)
        draw.text((xx - 10, H - pad_b + 8), f"{km}km", fill=(180, 196, 214))

    img.save(out_path)


def main() -> int:
    hmap = HeightSampler(HMAP_BIN, HMAP_META)
    core = json.load(open(RAW_CORE, encoding="utf-8"))
    ways: Dict[int, dict] = {}
    adj = defaultdict(list)

    for e in core["elements"]:
        t = e.get("tags", {})
        hw = t.get("highway", "")
        if hw not in ("trunk", "trunk_link", "primary", "motorway"):
            continue
        geom = e.get("geometry", [])
        ns = e.get("nodes", [])
        if len(geom) < 2 or len(ns) != len(geom):
            continue
        pts = [project(p["lat"], p["lon"]) for p in geom]
        if max(p[1] for p in pts) < -50 or max(p[0] for p in pts) < -2650:
            continue
        nm = t.get("name", "")
        br = t.get("bridge") in ("yes", "viaduct")
        tn = t.get("tunnel") == "yes"
        l = sum(math.hypot(pts[i + 1][0] - pts[i][0], pts[i + 1][1] - pts[i][1]) for i in range(len(pts) - 1))
        cost = l * (1.0 if (hw == "trunk" and not nm.startswith("成功")) else 3.5)
        if any(k in nm for k in ("演武大桥", "环岛干道", "白城隧道", "曾山隧道", "金山寨隧道")):
            cost = l * 0.7
        ways[e["id"]] = {
            "id": e["id"],
            "name": nm,
            "hw": hw,
            "bridge": br,
            "tunnel": tn,
            "pts": pts,
            "nodes": ns,
            "len": l,
        }
        adj[ns[0]].append((ns[-1], cost, e["id"]))

    yanwu_starts = [
        (w["pts"][0][0], w["nodes"][0])
        for w in ways.values()
        if "演武大桥" in w["name"]
    ]
    huandao_ends = [
        (w["pts"][-1][1], w["nodes"][-1])
        for w in ways.values()
        if "环岛干道" in w["name"] and w["pts"][-1][0] > 2600 and 100 < w["pts"][-1][1] < 450
    ]
    s_node = min(yanwu_starts)[1]
    e_nodes = set(x[1] for x in huandao_ends)

    pq = [(0.0, s_node, [])]
    seen = {}
    found: List[int] = []
    while pq:
        d, u, path = heapq.heappop(pq)
        if u in seen:
            continue
        seen[u] = d
        if u in e_nodes:
            found = path
            break
        for v, c, wid in adj.get(u, []):
            if v not in seen:
                heapq.heappush(pq, (d + c, v, path + [wid]))
    if not found:
        raise RuntimeError("Failed to trace Yanwu Bridge -> Software Park II path!")

    xy_pts: List[Tuple[float, float]] = []
    seg_meta: List[Tuple[str, str]] = []
    for wid in found:
        w = ways[wid]
        nm = w["name"]
        if w["tunnel"]:
            kind = "tunnel"
            if not nm or nm == "环岛干道":
                mx = w["pts"][0][0]
                label = "磨心山隧道" if mx < 1600 else "前埔下穿隧道"
            else:
                label = nm
        elif w["bridge"]:
            kind = "bridge"
            label = "演武大桥 · 贴海高架" if "演武" in nm else "环岛干道 · 高架桥"
        else:
            kind = "open"
            mx = w["pts"][0][0]
            if mx > 2400:
                label = "环岛干道 · 软件园二期"
            elif mx > 1200:
                label = "环岛干道 · 观音山 / 会展段"
            else:
                label = "环岛干道 · 曾厝垵段"

        if not xy_pts:
            xy_pts.extend(w["pts"])
        else:
            xy_pts.extend(w["pts"][1:])
        for _ in range(len(w["pts"]) - 1):
            seg_meta.append((kind, label))

    samples, tunnels = resample_polyline(xy_pts, seg_meta, SAMPLE_STEP, hmap)
    total_len = samples[-1]["s"]

    # Hide both carriageways of the main corridor from raw chunks
    center_arr = np.array([[s["x"], s["z"]] for s in samples], dtype=np.float64)
    excluded_way_ids = set(found)
    for wid, w in ways.items():
        if wid in excluded_way_ids:
            continue
        if w["hw"] not in ("trunk", "primary"):
            continue
        nm = w["name"]
        if nm.startswith("成功"):
            continue
        dists = [dist_point_to_samples(p, center_arr) for p in w["pts"]]
        if max(dists) <= 32.0:
            excluded_way_ids.add(wid)

    max_grade = 0.0
    max_grade_s = 0.0
    for i in range(1, len(samples)):
        ds = samples[i]["s"] - samples[i - 1]["s"]
        if ds > 0.5:
            g = abs(samples[i]["y"] - samples[i - 1]["y"]) / ds
            if g > max_grade:
                max_grade = g
                max_grade_s = samples[i]["s"]

    # Useful waypoints including Qianpu Underpass ramp entry!
    t_baicheng = tunnels[0] if len(tunnels) >= 1 else None
    t_qianpu = next((t for t in tunnels if t["tunnel_kind"] == "underpass"), None)
    waypoints = [
        {"name": "思明起点 · 双子塔", "sample_idx": min(len(samples) - 1, 114)},
        {"name": "演武大桥 · 观海弯道", "sample_idx": min(len(samples) - 1, 195)},
        {"name": "白城隧道入口", "sample_idx": max(0, t_baicheng["start_idx"] - 16) if t_baicheng else 240},
        {"name": "白城隧道内部", "sample_idx": (t_baicheng["start_idx"] + t_baicheng["end_idx"]) // 2 if t_baicheng else 315},
        {"name": "曾山/金山寨段", "sample_idx": min(len(samples) - 1, 535)},
        {"name": "前埔下穿隧道", "sample_idx": max(0, t_qianpu["ramp_start_idx"] - 14) if t_qianpu else 1035},
        {"name": "软件园二期 · 终点", "sample_idx": max(0, len(samples) - 24)},
    ]

    payload = {
        "name": "思明区（演武大桥）→ 软件园二期（环岛干道主赛道）",
        "width_m": 22.0,
        "median_width_m": 1.2,
        "shoulder_width_m": 1.5,
        "total_length_m": round(total_len, 1),
        "sample_count": len(samples),
        "max_grade_pct": round(max_grade * 100.0, 2),
        "excluded_way_ids": sorted(excluded_way_ids),
        "tunnels": tunnels,
        "waypoints": waypoints,
        "samples": samples,
    }
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")

    # Top-down preview PNG
    xs = [s["x"] for s in samples]
    zs = [s["z"] for s in samples]
    minx, maxx = min(xs) - 220, max(xs) + 220
    minz, maxz = min(zs) - 220, max(zs) + 220
    W, H = 1200, 900
    sc = min((W - 80) / (maxx - minx), (H - 80) / (maxz - minz))
    ox = (W - (maxx - minx) * sc) * 0.5
    oz = (H - (maxz - minz) * sc) * 0.5

    def to_px(x: float, z: float) -> Tuple[float, float]:
        return (ox + (x - minx) * sc, oz + (z - minz) * sc)

    img = Image.new("RGB", (W, H), (22, 34, 48))
    draw = ImageDraw.Draw(img)
    col_map = {"bridge": (56, 198, 255), "tunnel": (255, 118, 64), "ramp": (255, 204, 72), "open": (96, 224, 146)}
    for i in range(len(samples) - 1):
        draw.line([to_px(samples[i]["x"], samples[i]["z"]), to_px(samples[i + 1]["x"], samples[i + 1]["z"])], fill=col_map[samples[i]["kind"]], width=7)
    p_s = to_px(samples[0]["x"], samples[0]["z"])
    p_e = to_px(samples[-1]["x"], samples[-1]["z"])
    draw.ellipse([p_s[0] - 10, p_s[1] - 10, p_s[0] + 10, p_s[1] + 10], fill=(72, 255, 130), outline=(255, 255, 255), width=2)
    draw.ellipse([p_e[0] - 10, p_e[1] - 10, p_e[0] + 10, p_e[1] + 10], fill=(255, 76, 60), outline=(255, 255, 255), width=2)
    img.save(PREVIEW_PNG)

    render_elevation_profile(samples, tunnels, PROFILE_PNG)

    ys = [s["y"] for s in samples]
    ws = [s["hw"] * 2.0 for s in samples]
    n4 = sum(1 for s in samples if s["lane_sig"] > 0.35)
    n6 = sum(1 for s in samples if s["lane_sig"] < -0.35)
    print(f"Exported {OUT_JSON} ({OUT_JSON.stat().st_size / 1024:.1f} KB)")
    print(
        f"Total length: {total_len:.1f} m, samples: {len(samples)}, y=[{min(ys):.2f}, {max(ys):.2f}]m, "
        f"width=[{min(ws):.1f}, {max(ws):.1f}]m (4L:{100.0*n4/len(samples):.0f}% 6L:{100.0*n6/len(samples):.0f}%), "
        f"max grade: {max_grade*100:.2f}% @ s={max_grade_s:.0f}m"
    )
    for t in tunnels:
        print(
            f"  {t['name']:14s} [{t['tunnel_kind']:9s}] s=[{t['ramp_start_s']:.0f}..{t['covered_start_s']:.0f}..{t['covered_end_s']:.0f}..{t['ramp_end_s']:.0f}] "
            f"entry={t['entry_y']:5.2f}m floor={t['floor_y']:5.2f}m exit={t['exit_y']:5.2f}m surf={t['surface_y']:5.2f}m"
        )
    print(f"Profile chart: {PROFILE_PNG}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
