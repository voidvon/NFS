#!/usr/bin/env python3
"""Build real-world 1:1 Xiamen Island DEM heightmap and ocean cutout mask from Terrarium z13 tiles."""

from __future__ import annotations

import json
import math
from pathlib import Path

from xiamen_geo import MAP, WORLD_SCALE, VERTICAL_SCALE, GRID_MIN_X, GRID_MAX_X, GRID_MIN_Z, GRID_MAX_Z, project, unproject
from typing import List, Tuple

import numpy as np
from PIL import Image, ImageDraw

REPO_ROOT = Path(__file__).resolve().parents[2]
DEM_NPY = REPO_ROOT / "tools" / "xiamen" / "raw" / "dem_z13" / "xiamen_dem_z13.npy"
OVERVIEW_JSON = MAP / "xiamen_overview.json"
OUT_DIR = MAP
HEIGHTMAP_BIN = OUT_DIR / "xiamen_heightmap.bin"
HEIGHTMAP_META = OUT_DIR / "xiamen_heightmap.json"
OCEAN_MASK_PNG = OUT_DIR / "xiamen_ocean_mask.png"

# Terrarium mosaic grid params (from z=13 tiles x=6782..6785, y=3518..3522)
DEM_Z = 13
DEM_X0 = 6782
DEM_Y0 = 3518

SEA_Y = -1.6
MIN_LAND_Y = 0.55  # Reclaimed/low coastal land stays cleanly dry above SEA_Y
LAKE_Y = 0.15      # Flat inner lake surface (Yundang Lake etc.)

GRID_W, GRID_H = 541, 595  # ~30 m cells
MASK_SIZE = 2048  # ~8.7 m per texel


def bake_coast_lut(mask):
    """Same linear, edge-clamped taps as xiamen_ocean.gdshader."""
    src = mask.astype(np.float32)
    def tap(dx, dz):
        x = np.clip(np.arange(MASK_SIZE) + dx * MASK_SIZE / (GRID_MAX_X - GRID_MIN_X), 0, MASK_SIZE - 1)
        z = np.clip(np.arange(MASK_SIZE) + dz * MASK_SIZE / (GRID_MAX_Z - GRID_MIN_Z), 0, MASK_SIZE - 1)
        ix, iz = x.astype(int), z.astype(int)
        fx, fz = (x - ix).astype(np.float32), (z - iz).astype(np.float32)[:, None]
        rows = src[:, ix] * (1 - fx) + src[:, np.minimum(ix + 1, MASK_SIZE - 1)] * fx
        return rows[iz] * (1 - fz) + rows[np.minimum(iz + 1, MASK_SIZE - 1)] * fz

    channels = []
    for d in (22, 95, 260):
        shifts = [(d, 0), (-d, 0), (0, d), (0, -d)]
        if d == 95:
            shifts = [(x, z) for x in (-d, d) for z in (-d, d)]
        taps = [tap(*shift) for shift in shifts]
        value = sum(taps) * 0.25
        if d == 22:
            value = 0.55 * value + 0.45 * np.maximum.reduce(taps)
        channels.append(np.rint(value * 255).astype(np.uint8))
    Image.fromarray(np.stack(channels, axis=2)).save(OUT_DIR / "xiamen_coast_lut.png")


def sample_dem_grid(mosaic: np.ndarray, xs: np.ndarray, zs: np.ndarray) -> np.ndarray:
    """Vectorized bilinear sample of Terrarium mosaic onto Godot (xs, zs) grid."""
    xx, zz = np.meshgrid(xs, zs)
    lat, lon = unproject(xx, zz)
    n = 2.0 ** DEM_Z
    fx = (lon + 180.0) / 360.0 * n
    lat_r = np.radians(lat)
    fy = (1.0 - np.log(np.tan(lat_r) + 1.0 / np.cos(lat_r)) / math.pi) / 2.0 * n
    px = np.clip((fx - DEM_X0) * 256.0, 0.0, mosaic.shape[1] - 1.001)
    py = np.clip((fy - DEM_Y0) * 256.0, 0.0, mosaic.shape[0] - 1.001)
    ix = np.floor(px).astype(np.int32)
    iy = np.floor(py).astype(np.int32)
    tx = px - ix
    ty = py - iy
    v00 = mosaic[iy, ix]
    v10 = mosaic[iy, ix + 1]
    v01 = mosaic[iy + 1, ix]
    v11 = mosaic[iy + 1, ix + 1]
    return ((v00 * (1.0 - tx) + v10 * tx) * (1.0 - ty) + (v01 * (1.0 - tx) + v11 * tx) * ty).astype(np.float32)


def gaussian_smooth_2d(arr: np.ndarray, sigma: float = 1.0) -> np.ndarray:
    radius = max(1, int(math.ceil(sigma * 3.0)))
    ax = np.arange(-radius, radius + 1, dtype=np.float32)
    k = np.exp(-(ax * ax) / (2.0 * sigma * sigma))
    k /= np.sum(k)
    # Separable convolution with edge clamping
    tmp = np.apply_along_axis(lambda r: np.convolve(np.pad(r, radius, mode="edge"), k, mode="valid"), 1, arr)
    out = np.apply_along_axis(lambda c: np.convolve(np.pad(c, radius, mode="edge"), k, mode="valid"), 0, tmp)
    return out.astype(np.float32)


def rasterize_polys(polys: List[List[Tuple[float, float]]], w: int, h: int) -> np.ndarray:
    img = Image.new("L", (w, h), 0)
    draw = ImageDraw.Draw(img)
    sx = (w - 1) / (GRID_MAX_X - GRID_MIN_X)
    sz = (h - 1) / (GRID_MAX_Z - GRID_MIN_Z)
    for poly in polys:
        if len(poly) < 3:
            continue
        pts = [((p[0] - GRID_MIN_X) * sx, (p[1] - GRID_MIN_Z) * sz) for p in poly]
        draw.polygon(pts, fill=255)
    return np.asarray(img, dtype=np.uint8) > 127


def erode_mask(mask: np.ndarray, iterations: int) -> np.ndarray:
    out = mask.copy()
    for _ in range(iterations):
        p = np.pad(out, 1, mode="constant", constant_values=False)
        out = (
            p[1:-1, 1:-1]
            & p[:-2, 1:-1]
            & p[2:, 1:-1]
            & p[1:-1, :-2]
            & p[1:-1, 2:]
        )
    return out


def main() -> int:
    if not DEM_NPY.exists():
        raise FileNotFoundError(f"Missing DEM mosaic: {DEM_NPY}")
    mosaic = np.load(DEM_NPY).astype(np.float32)
    overview = json.loads(OVERVIEW_JSON.read_text(encoding="utf-8"))

    xs = np.linspace(GRID_MIN_X, GRID_MAX_X, GRID_W, dtype=np.float32)
    zs = np.linspace(GRID_MIN_Z, GRID_MAX_Z, GRID_H, dtype=np.float32)

    # 1. Sample real-world DEM (meters above sea level) -> 1:1 Godot Y meters
    dem_raw_m = sample_dem_grid(mosaic, xs, zs)
    dem_smooth_m = gaussian_smooth_2d(dem_raw_m, sigma=1.15)
    # Slightly reduce building-canopy floor bias in flat urban areas while preserving real hills
    dem_y = dem_smooth_m * VERTICAL_SCALE

    # 2. Rasterize island & islet masks
    island_poly = overview["island_polygon"]
    islet_polys = [isl["pts"] for isl in overview.get("islets", []) if len(isl.get("pts", [])) >= 3]
    lake_polys = [lk["pts"] for lk in overview.get("lakes", []) if len(lk.get("pts", [])) >= 3]
    park_polys = [pk["pts"] for pk in overview.get("parks", []) if len(pk.get("pts", [])) >= 3]
    beach_polys = [bc["pts"] for bc in overview.get("beaches", []) if len(bc.get("pts", [])) >= 3]

    island_mask = rasterize_polys([island_poly], GRID_W, GRID_H)
    islets_mask = rasterize_polys(islet_polys, GRID_W, GRID_H)
    land_mask = island_mask | islets_mask
    lake_mask = rasterize_polys(lake_polys, GRID_W, GRID_H) & island_mask

    # 3. Clamp dry land cleanly above sea level (handles reclaimed coastal strips like Qianpu/Huizhan)
    hmap = np.full((GRID_H, GRID_W), SEA_Y - 3.5, dtype=np.float32)
    hmap[land_mask] = np.maximum(dem_y[land_mask], MIN_LAND_Y)

    # Ensure Qianpu / Huizhan Underpass surface ground sits cleanly high enough (~5.2m) so
    # the sunken underpass dips convincingly below city streets and stays completely dry.
    xx, zz = np.meshgrid(xs, zs)
    qianpu_cx, qianpu_cz = 5060.0, 2310.0
    qd = np.hypot((xx - qianpu_cx) / 840.0, (zz - qianpu_cz) / 960.0)
    q_blend = np.clip(1.0 - np.maximum(qd - 0.55, 0.0) / 0.45, 0.0, 1.0)
    q_blend = q_blend * q_blend * (3.0 - 2.0 * q_blend)
    q_target = np.maximum(hmap, 5.2)
    hmap = np.where(island_mask, hmap * (1.0 - q_blend) + q_target * q_blend, hmap)

    # 4. Flatten Gaoqi International Airport runway corridor to crisp level tarmac
    runway_polys = [
        r["pts"] for r in overview.get("major_roads", []) if r.get("class") == "runway"
    ]
    if runway_polys:
        rw_img = Image.new("L", (GRID_W, GRID_H), 0)
        rw_draw = ImageDraw.Draw(rw_img)
        sx = (GRID_W - 1) / (GRID_MAX_X - GRID_MIN_X)
        sz = (GRID_H - 1) / (GRID_MAX_Z - GRID_MIN_Z)
        for pts in runway_polys:
            px_pts = [((p[0] - GRID_MIN_X) * sx, (p[1] - GRID_MIN_Z) * sz) for p in pts]
            if len(px_pts) >= 2:
                rw_draw.line(px_pts, fill=255, width=6)
        rw_mask = np.asarray(rw_img, dtype=np.uint8) > 127
        if np.any(rw_mask):
            rw_y = float(np.median(hmap[rw_mask]))
            rw_y = max(rw_y, 3.2)
            # Soft feather around runway strip
            rw_f = gaussian_smooth_2d(rw_mask.astype(np.float32), sigma=1.6)
            rw_f = np.clip(rw_f * 1.45, 0.0, 1.0) * island_mask
            hmap = hmap * (1.0 - rw_f) + rw_y * rw_f

    # 5. Flatten inner lakes & elevated reservoirs to their own authentic water elevation.
    #    Coastal lakes (Yundang Lake, etc., raw DEM < 5m) sit at flat LAKE_Y (0.15m);
    #    high-altitude mountain reservoirs (Shangli ~33m, Dongshan ~53m, Hubian ~8.5m)
    #    flatten smoothly at their real DEM water surface instead of punching 50m sinkholes!
    for lk in overview.get("lakes", []):
        pts = lk.get("pts", [])
        if len(pts) < 3:
            continue
        this_mask = rasterize_polys([pts], GRID_W, GRID_H) & island_mask
        if not np.any(this_mask):
            continue
        raw_vals = dem_y[this_mask]
        med_y = float(np.median(raw_vals))
        if med_y < 5.0:
            hmap[this_mask] = LAKE_Y
        else:
            res_y = max(LAKE_Y, float(np.percentile(raw_vals, 25)) - 0.5)
            hmap[this_mask] = res_y

    # 6. Soft blend right outside coast to avoid sharp vertical steps in the heightfield
    # (exact coastline edge is dropped cleanly in terrain mesh generation).
    hmap_for_bin = hmap.copy()
    # Keep a slightly smoother land-only copy for road/building queries near shore
    raw_land_h = np.maximum(dem_y, MIN_LAND_Y)
    # Apply same Qianpu ground pad & runway flattening to query field inside island
    query_h = np.where(island_mask, hmap, raw_land_h).astype(np.float32)

    # Save binary heightmap (float32, row-major [GRID_H, GRID_W] from min_z..max_z, min_x..max_x)
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    HEIGHTMAP_BIN.write_bytes(query_h.tobytes())

    meta = {
        "width": GRID_W,
        "height": GRID_H,
        "min_x": GRID_MIN_X,
        "max_x": GRID_MAX_X,
        "min_z": GRID_MIN_Z,
        "max_z": GRID_MAX_Z,
        "cell_x": round((GRID_MAX_X - GRID_MIN_X) / (GRID_W - 1), 4),
        "cell_z": round((GRID_MAX_Z - GRID_MIN_Z) / (GRID_H - 1), 4),
        "vertical_scale": VERTICAL_SCALE,
        "horizontal_scale": WORLD_SCALE,
        "sea_y": SEA_Y,
        "lake_y": LAKE_Y,
        "min_land_y": MIN_LAND_Y,
        "land_y_min": round(float(np.min(query_h[land_mask])), 2),
        "land_y_max": round(float(np.max(query_h[land_mask])), 2),
        "land_y_p50": round(float(np.median(query_h[land_mask])), 2),
        "land_y_p95": round(float(np.percentile(query_h[land_mask], 95)), 2),
        "source": "AWS Open Data Mapzen Terrarium DEM z=13 (SRTM/GMTED)",
        "ocean_mask_file": "res://resources/xiamen/xiamen_ocean_mask.png",
        "ocean_mask_size": MASK_SIZE,
        "heightmap_file": "res://resources/xiamen/xiamen_heightmap.bin",
    }
    HEIGHTMAP_META.write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    # 7. Generate crisp inset inland ocean discard mask (white = dry interior -> discard ocean!)
    # Inset ~4 px (~35m) from coast so ocean always extends solidly under shoreline skirts,
    # while keeping Qianpu underpass (~350m+ inland) completely dry!
    ocean_land = rasterize_polys([island_poly], MASK_SIZE, MASK_SIZE)
    ocean_land_inset = erode_mask(ocean_land, iterations=4)
    Image.fromarray((ocean_land_inset.astype(np.uint8) * 255)).save(OCEAN_MASK_PNG)
    bake_coast_lut(ocean_land_inset)

    # Also print sanity stats on key Xiamen landmarks
    def sample_h(x: float, zc: float) -> float:
        fx = (x - GRID_MIN_X) / (GRID_MAX_X - GRID_MIN_X) * (GRID_W - 1)
        fz = (zc - GRID_MIN_Z) / (GRID_MAX_Z - GRID_MIN_Z) * (GRID_H - 1)
        ix = max(0, min(GRID_W - 2, int(fx)))
        iz = max(0, min(GRID_H - 2, int(fz)))
        tx, tz = fx - ix, fz - iz
        return float(
            (query_h[iz, ix] * (1 - tx) + query_h[iz, ix + 1] * tx) * (1 - tz)
            + (query_h[iz + 1, ix] * (1 - tx) + query_h[iz + 1, ix + 1] * tx) * tz
        )

    print(f"Saved {HEIGHTMAP_BIN} ({HEIGHTMAP_BIN.stat().st_size / 1024:.1f} KB, {GRID_W}x{GRID_H})")
    print(f"Saved {OCEAN_MASK_PNG} ({OCEAN_MASK_PNG.stat().st_size / 1024:.1f} KB, {MASK_SIZE}x{MASK_SIZE})")
    print(
        f"Land height (1:1 Godot Y): min={meta['land_y_min']}m, p50={meta['land_y_p50']}m, "
        f"p95={meta['land_y_p95']}m, max={meta['land_y_max']}m"
    )
    for nm, lat, lon in [
        ("Yundang Lake", 24.4780, 118.0950),
        ("Gaoqi Runway", 24.5440, 118.1277),
        ("Xianyue Peak", 24.4970, 118.1060),
        ("Xianyue West Ridge", 24.4945, 118.0950),
        ("Yundingyan Peak", 24.4628, 118.1518),
        ("Dongping Mt", 24.4550, 118.1320),
        ("Hulishan Fort", 24.4295, 118.1085),
        ("Huandao S @ Hulishan climb", 24.4325, 118.1044),
        ("Huandao S @ Zengcuoan", 24.4277, 118.1196),
        ("Qianpu Underpass surface", 24.4710, 118.1761),
    ]:
        x, zc = project(lat, lon)
        print(f"  {nm:28s} ({x:7.1f}, {zc:7.1f}): y = {sample_h(x, zc):6.2f} m")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
