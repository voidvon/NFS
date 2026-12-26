#!/usr/bin/env python3
"""Extract & pack Asphalt 8 night/sunset skyboxes and additive light-flare textures for Xiamen TOD.

Sources (read-only):
  /Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures/
    - tok_skybox.tga             -> assets/textures/env/sky_night_tokyo.png (1024x1024 RGB)
    - bar_skybox2.tga            -> assets/textures/env/sky_sunset_coastal.png (1024x1024 RGB)
    - fx_glows01.tga +
      fx_glow_horisontaltline.tga -> assets/textures/env/fx_night_flare.png (256x256 RGB)
                                  -> assets/textures/env/fx_night_pool.png  (256x256 RGB)
                                  -> assets/textures/env/fx_headlight_beam.png (256x256 RGB)
"""
from __future__ import annotations

import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT))
sys.path.insert(0, str(REPO_ROOT / "tools"))

import convert_a8_car as a8  # noqa: E402
import extract_a8_env_props as envp  # noqa: E402

A8_TEX_DIR = Path("/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures")
OUT_DIR = REPO_ROOT / "assets/textures/env"


def build_night_sky(tmp: Path, zstd: a8.Zstd06, astcenc: Path) -> None:
    src = A8_TEX_DIR / "tok_skybox.tga"
    raw_png = tmp / "tok_skybox.png"
    envp.decode_pvr_any_to_png(src, raw_png, zstd, astcenc)
    im = Image.open(raw_png).convert("RGB")
    # Preserve exact 2-band 180+180 panorama layout used by xiamen_sky.gdshader
    # Downscale to Web-friendly 1024x1024 with subtle night contrast polish
    im = im.resize((1024, 1024), Image.Resampling.LANCZOS)
    arr = np.asarray(im, dtype=np.float32) / 255.0
    # Slight midnight-blue depth lift so clouds & stars read crisply under ACES tonemapping
    arr = np.clip(arr * np.array([0.92, 0.98, 1.12], dtype=np.float32) * 1.08, 0.0, 1.0)
    out_im = Image.fromarray((arr * 255.0 + 0.5).astype(np.uint8))
    out_path = OUT_DIR / "sky_night_tokyo.png"
    out_im.save(out_path, optimize=True)
    print(f"Wrote {out_path} ({out_path.stat().st_size / 1024:.1f} KB)")


def build_night_flares(tmp: Path, zstd: a8.Zstd06, astcenc: Path) -> None:
    # Decode A8 fx_glows01.tga and fx_glow_horisontaltline.tga to sample authentic radial & streak falloffs
    g01_png = tmp / "fx_glows01.png"
    hl_png = tmp / "fx_glow_horisontaltline.png"
    envp.decode_pvr_any_to_png(A8_TEX_DIR / "fx_glows01.tga", g01_png, zstd, astcenc)
    envp.decode_pvr_any_to_png(A8_TEX_DIR / "fx_glow_horisontaltline.tga", hl_png, zstd, astcenc)

    g01 = np.asarray(Image.open(g01_png).convert("RGB"), dtype=np.float32) / 255.0
    hl = np.asarray(Image.open(hl_png).convert("RGB"), dtype=np.float32) / 255.0

    # 1. Streetlamp / Headlight additive flare with subtle Asphalt 8 anamorphic horizontal streak (256x256)
    size = 256
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32)
    u = (xx + 0.5) / size * 2.0 - 1.0
    v = (yy + 0.5) / size * 2.0 - 1.0
    r = np.sqrt(u * u + v * v)

    # Sample horizontal streak profile from A8 fx_glow_horisontaltline.tga
    hl_col = hl[:, hl.shape[1] // 2, 0]
    hl_prof = np.interp(np.linspace(0, len(hl_col) - 1, size), np.arange(len(hl_col)), hl_col)
    streak_y = hl_prof[:, None] ** 9.0
    streak_x = np.exp(-(u * u) * 2.2) * np.clip(1.0 - np.abs(u), 0.0, 1.0)
    anamorphic = streak_y * streak_x * 0.88

    # Crisp pinpoint core + soft atmospheric halo + wide A8 anamorphic horizontal lens streak
    core = np.exp(-(r * r) * 95.0)
    mid_halo = np.exp(-(r * r) * 14.0) * 0.46
    outer_halo = np.clip(1.0 - r, 0.0, 1.0) ** 3.2 * 0.18
    edge_fade = np.clip(1.0 - np.maximum(np.abs(u), np.abs(v)), 0.0, 1.0) ** 0.5
    lum = np.clip((core + mid_halo + outer_halo + anamorphic) * edge_fade, 0.0, 1.0)
    flare_rgb = np.stack([lum, lum * 0.985, lum * 0.96], axis=-1)
    flare_path = OUT_DIR / "fx_night_flare.png"
    Image.fromarray((flare_rgb * 255.0 + 0.5).astype(np.uint8)).save(flare_path, optimize=True)
    print(f"Wrote {flare_path} ({flare_path.stat().st_size / 1024:.1f} KB)")

    # 2. Streetlamp ground light pool (256x256 additive radial pool)
    pool = (np.exp(-(r * r) * 4.2) * 0.80 + np.clip(1.0 - r, 0.0, 1.0) ** 2.2 * 0.30) * np.clip(
        1.0 - r, 0.0, 1.0
    )
    pool = np.clip(pool, 0.0, 1.0)
    # Blend subtle organic texture modulation from A8 fx_glows01 pool sprite (middle-right)
    crop = g01[100:300, 260:370].mean(axis=-1)
    crop_im = Image.fromarray((np.clip(crop, 0.0, 1.0) * 255.0).astype(np.uint8)).resize(
        (size, size), Image.Resampling.BILINEAR
    )
    crop_f = np.asarray(crop_im, dtype=np.float32) / 255.0
    pool_val = np.clip(pool * (0.85 + 0.30 * crop_f), 0.0, 1.0)
    pool_rgb = np.stack([pool_val, pool_val * 0.98, pool_val * 0.94], axis=-1)
    pool_path = OUT_DIR / "fx_night_pool.png"
    Image.fromarray((pool_rgb * 255.0 + 0.5).astype(np.uint8)).save(pool_path, optimize=True)
    print(f"Wrote {pool_path} ({pool_path.stat().st_size / 1024:.1f} KB)")

    # 3. Asphalt 8-style tapered headlight ground projection cone (256x256, v=1 near bumper, v=0 far ahead)
    vn = (yy + 0.5) / size  # 0 at top (far), 1 at bottom (near car)
    un = (xx + 0.5) / size * 2.0 - 1.0  # -1..1 across width
    # Cone widens as distance from car increases (small width near v=1, wider near v=0)
    dist_ahead = 1.0 - vn  # 0 at car, 1 at far end
    half_w = 0.14 + 0.78 * (dist_ahead**0.82)
    lateral = np.clip(1.0 - np.abs(un) / np.maximum(half_w, 0.05), 0.0, 1.0)
    lateral_soft = lateral * lateral * (3.0 - 2.0 * lateral)
    # Dual-beam hot spot near car fading smoothly into road ahead
    longitudinal = np.clip(dist_ahead / 0.08, 0.0, 1.0) * ((1.0 - dist_ahead) ** 1.35)
    hot_core = np.exp(-((un / (half_w * 0.52)) ** 2) * 2.4) * ((1.0 - dist_ahead) ** 2.1)
    beam = np.clip((lateral_soft * 0.72 + hot_core * 0.48) * longitudinal * 1.45, 0.0, 1.0)
    # Border zero-clamp so repeat_disable never bleeds edges
    beam *= np.clip((1.0 - np.abs(un)) * 12.0, 0.0, 1.0) * np.clip(vn * 10.0, 0.0, 1.0)
    beam_rgb = np.stack([beam * 0.94, beam * 0.98, beam], axis=-1)
    beam_path = OUT_DIR / "fx_headlight_beam.png"
    Image.fromarray((beam_rgb * 255.0 + 0.5).astype(np.uint8)).save(beam_path, optimize=True)
    print(f"Wrote {beam_path} ({beam_path.stat().st_size / 1024:.1f} KB)")


def build_sunset_sky(tmp: Path, zstd: a8.Zstd06, astcenc: Path) -> None:
    src = A8_TEX_DIR / "bar_skybox2.tga"
    raw_png = tmp / "bar_skybox2.png"
    envp.decode_pvr_any_to_png(src, raw_png, zstd, astcenc)
    im = Image.open(raw_png).convert("RGB")
    w, h = im.size
    half_h = h // 2
    # Crop off the bottom ~4.2% of each 180-deg band where Barcelona distant city spires sit,
    # leaving a pure coastal horizon that matches Xiamen Strait seamlessly.
    crop_h = int(round(half_h * 0.955))
    band0 = im.crop((0, 0, w, crop_h)).resize((1024, 512), Image.Resampling.LANCZOS)
    band1 = im.crop((0, half_h, w, half_h + crop_h)).resize((1024, 512), Image.Resampling.LANCZOS)
    combined = Image.new("RGB", (1024, 1024))
    combined.paste(band0, (0, 0))
    combined.paste(band1, (0, 512))

    arr = np.asarray(combined, dtype=np.float32) / 255.0
    # Warm coastal golden-hour lift (gentle apricot warmth while keeping indigo twilight zenith)
    arr = np.clip(arr * np.array([1.04, 1.01, 1.00], dtype=np.float32), 0.0, 1.0)
    out_im = Image.fromarray((arr * 255.0 + 0.5).astype(np.uint8))
    out_path = OUT_DIR / "sky_sunset_coastal.png"
    out_im.save(out_path, optimize=True)
    print(f"Wrote {out_path} ({out_path.stat().st_size / 1024:.1f} KB)")


def main() -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    zstd_lib, astcenc = a8._resolve_tool_paths(REPO_ROOT / "tools/a8")
    zstd = a8.Zstd06(zstd_lib)
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        build_night_sky(tmp, zstd, astcenc)
        build_sunset_sky(tmp, zstd, astcenc)
        build_night_flares(tmp, zstd, astcenc)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
