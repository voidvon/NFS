#!/usr/bin/env python3
"""Generate photorealistic WebGL2-friendly PBR textures for Xiamen Shimao Straits Towers (厦门双子塔).

Outputs into assets/textures/env/:
  - twin_tower_facade_albedo.png  (1024x2048 RGB)  Deep sapphire-teal Low-E glass, 62 stories,
                                                  interior depth/blinds/lit rooms, dark mullions,
                                                  3 mechanical louver bands, & steel-lattice crown.
  - twin_tower_facade_pbr.png     (1024x2048 RGBA) R=glass mask, G/B=per-pane micro-normal tilt,
                                                  A=interior warm/cool window light emission mask.
  - twin_tower_signs.png          (1024x256 RGBA)  Crisp 'CONRAD' & 'SHIMAO 世茂' crown signs.
  - twin_podium_emall_albedo.png  (1024x512 RGB)   Warm cream travertine ashlar stone panels.
  - twin_podium_emall_pbr.png     (1024x512 RGB)   R=gloss/roughness variation, G/B=stone joint bevel.
"""

from __future__ import annotations

import math
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT_DIR = Path("/Volumes/DATA/Space/NFS/assets/textures/env")


def generate_tower_facade() -> None:
    W, H = 1024, 2048
    BAYS = 32
    FLOORS = 62
    CROWN_START_FLOOR = 54  # Top ~13% (floors 54..61) is open steel-lattice crown (塔冠)
    MECH_FLOORS = {16, 33, 49}

    rng = np.random.default_rng(201608)

    albedo = np.zeros((H, W, 3), dtype=np.float32)
    # Pure RGB packed PBR map (zero alpha-bleeding under VRAM/WebGL2 compression):
    #   R = glass reflectivity mask (1=glossy glass, 0=brushed dark titanium mullion/louver)
    #   G = per-pane micro-normal tilt (0.5 neutral; breaks up reflections across glass panels)
    #   B = interior window light emission mask (0=dark glass, 1=warm/cool lit interior room)
    pbr = np.zeros((H, W, 3), dtype=np.float32)
    pbr[:, :, 1] = 0.5

    bay_w = W / BAYS
    floor_h = H / FLOORS

    # Subtle continuous coastal atmosphere gradient from base (row H-1) to top (row 0)
    v_norm = np.linspace(1.0, 0.0, H, dtype=np.float32)[:, None]  # 1 at top, 0 at base
    # Deep real-world sapphire-teal Low-E architectural glass (never chalky white!)
    base_glass = np.empty((H, W, 3), dtype=np.float32)
    base_glass[:, :, 0] = 0.055 + 0.032 * v_norm
    base_glass[:, :, 1] = 0.145 + 0.070 * v_norm
    base_glass[:, :, 2] = 0.220 + 0.095 * v_norm

    # Fine subtle vertical & horizontal tonal variation across glass curtain wall
    xs = np.linspace(0.0, 2.0 * math.pi, W, endpoint=False, dtype=np.float32)[None, :]
    ys = np.linspace(0.0, 2.0 * math.pi, H, endpoint=False, dtype=np.float32)[:, None]
    soft_wave = 0.012 * np.sin(xs * 2.0 + ys * 1.0) + 0.008 * np.cos(xs * 5.0 - ys * 3.0)
    albedo[:] = np.clip(base_glass + soft_wave[:, :, None], 0.02, 1.0)
    pbr[:, :, 0] = 0.94

    # Pre-decide realistic clustered lit rooms/offices (Conrad hotel suites & Shimao offices)
    floor_activity = rng.uniform(0.08, 0.34, size=FLOORS)
    # Hotel upper floors (38..52) & mid-low commercial offices have natural lit room clusters
    floor_activity[37:52] *= 1.35
    floor_activity[6:15] *= 1.20
    floor_activity[0:4] *= 1.45

    for f_idx in range(FLOORS):
        # f_idx = 0 is bottom floor (row H-1), f_idx = FLOORS-1 is top apex (row 0)
        y1 = int(round(H - f_idx * floor_h))
        y0 = int(round(H - (f_idx + 1) * floor_h))
        y0 = max(0, y0)
        y1 = min(H, y1)
        fh = max(1, y1 - y0)

        is_crown = f_idx >= CROWN_START_FLOOR
        is_mech = f_idx in MECH_FLOORS

        # Create realistic horizontal contiguous room clusters along the floor
        lit_mode = np.zeros(BAYS, dtype=np.int32)  # 0=dark, 1=warm amber, 2=soft cool office
        lit_strength = np.zeros(BAYS, dtype=np.float32)
        if not is_crown and not is_mech:
            b = 0
            while b < BAYS:
                if rng.random() < floor_activity[f_idx] * 0.55:
                    span = int(rng.integers(1, 5))
                    mode = 1 if rng.random() < 0.72 else 2
                    strength = float(rng.uniform(0.45, 1.0))
                    for k in range(span):
                        bi = (b + k) % BAYS
                        lit_mode[bi] = mode
                        lit_strength[bi] = strength * float(rng.uniform(0.78, 1.0))
                    b += span + int(rng.integers(1, 4))
                else:
                    b += 1

        for b_idx in range(BAYS):
            x0 = int(round(b_idx * bay_w))
            x1 = int(round((b_idx + 1) * bay_w))
            bw = max(1, x1 - x0)

            # Per-pane subtle curtain-wall normal waviness (real skyscrapers distort reflections per pane!)
            nx = float(np.clip(0.5 + rng.normal(0.0, 0.14), 0.12, 0.88))
            pbr[y0:y1, x0:x1, 1] = nx

            # Per-pane glass tint variation (+/- 4%)
            pane_tint = np.array(
                [rng.uniform(-0.014, 0.014), rng.uniform(-0.018, 0.018), rng.uniform(-0.020, 0.020)],
                dtype=np.float32,
            )

            if is_crown:
                # Open steel-lattice crown (塔冠): luminous sky-translucent panes + dark titanium steel grid
                crown_t = (f_idx - CROWN_START_FLOOR) / max(1, FLOORS - CROWN_START_FLOOR - 1)
                sky_pane = np.array(
                    [0.24 + 0.14 * crown_t, 0.42 + 0.16 * crown_t, 0.58 + 0.16 * crown_t],
                    dtype=np.float32,
                ) + pane_tint
                albedo[y0:y1, x0:x1] = np.clip(sky_pane, 0.05, 0.92)
                pbr[y0:y1, x0:x1, 0] = 0.86

                # Crisp dark-titanium structural steel crown beams (horizontal + vertical + subtle brace)
                steel_col = np.array([0.13, 0.21, 0.29], dtype=np.float32)
                steel_hi = np.array([0.24, 0.34, 0.43], dtype=np.float32)
                # Horizontal steel ring beam
                h_th = max(2, fh // 7)
                albedo[y0 : y0 + h_th, x0:x1] = steel_col
                albedo[y0 + h_th : y0 + h_th + 1, x0:x1] = steel_hi
                pbr[y0 : y0 + h_th + 1, x0:x1, 0] = 0.18
                # Vertical steel column
                v_th = max(2, bw // 9)
                albedo[y0:y1, x0 : x0 + v_th] = steel_col
                albedo[y0:y1, x1 - 1 : x1] = steel_hi * 0.85
                pbr[y0:y1, x0 : x0 + v_th, 0] = 0.18
                pbr[y0:y1, x1 - 1 : x1, 0] = 0.22
                # Subtle internal diagonal steel truss member on alternating crown bays
                if (b_idx + f_idx) % 2 == 0:
                    for py in range(h_th, fh):
                        frac = (py - h_th) / max(1, fh - h_th)
                        px = int(x0 + frac * (bw - 2))
                        if x0 <= px < x1 - 1:
                            albedo[y0 + py, px : px + 2] = steel_col * 1.1
                            pbr[y0 + py, px : px + 2, 0] = 0.22
                continue

            if is_mech:
                # Mechanical / refuge floor: subtle architectural dark-teal louvered band (harmonious with glass)
                for py in range(fh):
                    louver = 0.92 if (py % 3 == 0) else (0.64 if (py % 3 == 1) else 0.78)
                    albedo[y0 + py, x0:x1] = np.array([0.065, 0.145, 0.225], dtype=np.float32) * louver * 1.15
                pbr[y0:y1, x0:x1, 0] = 0.52
                albedo[y0:y1, x0 : x0 + 2] = np.array([0.16, 0.25, 0.34], dtype=np.float32)
                continue

            # Regular occupied glass curtain-wall story:
            # Top ~22% = dark shadow-box spandrel + floor slab behind glass
            # Middle ~66% = clear Low-E vision glass with interior room depth, ceiling & blinds
            # Bottom ~12% = subtle sill + recessed brushed-titanium aluminum horizontal louver rib
            spandrel_h = max(3, int(round(fh * 0.22)))
            sill_h = max(2, int(round(fh * 0.11)))
            vis_y0 = y0 + spandrel_h
            vis_y1 = max(vis_y0 + 2, y1 - sill_h)
            vis_h = vis_y1 - vis_y0

            # 1. Shadow-box spandrel (deep rich dark-blue architectural glass)
            spandrel_col = np.array([0.042, 0.105, 0.165], dtype=np.float32) + pane_tint * 0.5
            albedo[y0:vis_y0, x0:x1] = np.clip(spandrel_col, 0.02, 0.9)
            pbr[y0:vis_y0, x0:x1, 0] = 0.80

            # 2. Vision glass with interior depth
            pane_col = albedo[vis_y0:vis_y1, x0:x1].copy() + pane_tint
            # Vertical gradient inside room (brighter acoustic ceiling top -> deeper shaded floor bottom)
            room_grad = np.linspace(1.18, 0.74, vis_h, dtype=np.float32)[:, None, None]
            pane_col *= room_grad

            # Subtle interior roller blind / curtain dropped partway down some windows
            if rng.random() < 0.45:
                blind_drop = int(round(vis_h * rng.uniform(0.18, 0.55)))
                blind_tint = np.array([0.11, 0.20, 0.27], dtype=np.float32)
                pane_col[:blind_drop, :, :] = pane_col[:blind_drop, :, :] * 0.62 + blind_tint * 0.38

            # Interior warm hotel / office room lights (subtle & crisp, matching real photo!)
            mode = int(lit_mode[b_idx])
            if mode > 0:
                s = float(lit_strength[b_idx])
                if mode == 1:
                    # Warm golden Conrad hotel / office interior glow
                    glow_col = np.array([0.98, 0.82, 0.56], dtype=np.float32)
                else:
                    # Crisp cool-white modern office interior glow
                    glow_col = np.array([0.74, 0.88, 0.98], dtype=np.float32)
                # Leave small dark edge margins for interior window mullions / columns
                pad_x = 3 if bw >= 16 else 1
                pad_top = 2
                pad_bot = 2
                if vis_h > pad_top + pad_bot + 2 and bw > pad_x * 2 + 2:
                    # Realistic interior ceiling-light vertical falloff
                    ig = np.linspace(1.0, 0.55, vis_h - pad_top - pad_bot, dtype=np.float32)[:, None, None]
                    # Blend into albedo and write into emission mask (pbr B channel)
                    sub = pane_col[pad_top : vis_h - pad_bot, pad_x : bw - pad_x, :]
                    pane_col[pad_top : vis_h - pad_bot, pad_x : bw - pad_x, :] = (
                        sub * (1.0 - 0.58 * s) + glow_col * (0.58 * s) * ig
                    )
                    pbr[vis_y0 + pad_top : vis_y1 - pad_bot, x0 + pad_x : x1 - pad_x, 2] = (
                        s * ig[:, :, 0]
                    )

            # Structural dark column inside glass every 4 bays
            if b_idx % 4 == 0 and bw > 8:
                pane_col[:, 1:4, :] *= 0.65
                pbr[vis_y0:vis_y1, x0 + 1 : x0 + 4, 2] *= 0.25

            albedo[vis_y0:vis_y1, x0:x1] = np.clip(pane_col, 0.02, 1.0)
            pbr[vis_y0:vis_y1, x0:x1, 0] = 0.96

            # 3. Sleek brushed-titanium/silver-slate horizontal floor louver & sill (subtle, NOT chalk white!)
            albedo[vis_y1:y1, x0:x1] = np.array([0.08, 0.15, 0.22], dtype=np.float32)
            # Crisp thin anodized aluminum horizontal drip edge (1-2 px metallic highlight)
            albedo[vis_y1 : min(y1, vis_y1 + 2), x0:x1] = np.array([0.36, 0.48, 0.57], dtype=np.float32)
            pbr[vis_y1:y1, x0:x1, 0] = 0.30

            # 4. Crisp hairline dark-titanium vertical curtain-wall mullion seam
            mull_dark = np.array([0.11, 0.18, 0.24], dtype=np.float32)
            mull_hi = np.array([0.28, 0.38, 0.46], dtype=np.float32)
            albedo[y0:y1, x0 : x0 + 1] = mull_dark
            if bw >= 12:
                albedo[y0:y1, x0 + 1 : x0 + 2] = mull_hi
            albedo[y0:y1, x1 - 1 : x1] = mull_dark
            pbr[y0:y1, x0 : x0 + 2, 0] = 0.20
            pbr[y0:y1, x1 - 1 : x1, 0] = 0.20
            pbr[y0:y1, x0 : x0 + 2, 2] = 0.0
            pbr[y0:y1, x1 - 1 : x1, 2] = 0.0

    # Save albedo + packed RGB PBR map
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    alb_img = Image.fromarray(np.clip(albedo * 255.0, 0, 255).astype(np.uint8))
    pbr_img = Image.fromarray(np.clip(pbr * 255.0, 0, 255).astype(np.uint8))
    alb_path = OUT_DIR / "twin_tower_facade_albedo.png"
    pbr_path = OUT_DIR / "twin_tower_facade_pbr.png"
    alb_img.save(alb_path, optimize=True)
    pbr_img.save(pbr_path, optimize=True)
    print(f"Saved {alb_path.name} ({alb_path.stat().st_size // 1024} KB)")
    print(f"Saved {pbr_path.name} ({pbr_path.stat().st_size // 1024} KB)")


def generate_tower_signs() -> None:
    # 768x448 -> each half is 768x224 (~3.43:1), matching the ~14.5m x 4.2m curved crown sign strip 1:1
    W, H = 768, 448
    HALF_H = H // 2
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    gdraw = ImageDraw.Draw(glow)

    latin_font_path = "/System/Library/Fonts/Avenir Next.ttc"
    cjk_font_path = "/System/Library/Fonts/Hiragino Sans GB.ttc"

    # Top half (y: 0..224): "CONRAD" (Tower B — crisp bold white luxury hotel sign)
    conrad_font = ImageFont.truetype(latin_font_path, 128, index=2)
    text_conrad = "CONRAD"
    bb = draw.textbbox((0, 0), text_conrad, font=conrad_font)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    cx = (W - tw) // 2 - bb[0]
    cy = (HALF_H - th) // 2 - bb[1]
    gdraw.text((cx, cy), text_conrad, font=conrad_font, fill=(210, 238, 255, 225))
    draw.text((cx + 4, cy + 4), text_conrad, font=conrad_font, fill=(10, 26, 42, 215))
    draw.text((cx, cy), text_conrad, font=conrad_font, fill=(248, 252, 255, 255))

    # Bottom half (y: 224..448): "世 茂" (Tower A — iconic bold electric blue-white Shimao sign)
    shimao_zh = ImageFont.truetype(cjk_font_path, 146, index=2)
    zh_txt = "世 茂"
    bb_zh = draw.textbbox((0, 0), zh_txt, font=shimao_zh)
    w_zh = bb_zh[2] - bb_zh[0]
    x_zh = (W - w_zh) // 2 - bb_zh[0]
    y_zh = HALF_H + (HALF_H - (bb_zh[3] - bb_zh[1])) // 2 - bb_zh[1]

    gdraw.text((x_zh, y_zh), zh_txt, font=shimao_zh, fill=(45, 165, 255, 245))
    draw.text((x_zh + 4, y_zh + 4), zh_txt, font=shimao_zh, fill=(8, 36, 88, 225))
    draw.text((x_zh, y_zh), zh_txt, font=shimao_zh, fill=(225, 246, 255, 255))

    glow = glow.filter(ImageFilter.GaussianBlur(radius=11.0))
    composed = Image.alpha_composite(glow, img)
    out_path = OUT_DIR / "twin_tower_signs.png"
    composed.save(out_path, optimize=True)
    print(f"Saved {out_path.name} ({out_path.stat().st_size // 1024} KB)")


def generate_emall_glass() -> None:
    """Generate photorealistic dark sapphire mall ribbon-glass with warm interior retail glow (ref_00.jpg)."""
    W, H = 1024, 256
    BAYS = 24
    rng = np.random.default_rng(201610)
    arr = np.zeros((H, W, 3), dtype=np.float32)

    # Sky-reflected dark sapphire architectural mall glass gradient
    v = np.linspace(0.0, 1.0, H, dtype=np.float32)[:, None]
    arr[:, :, 0] = 0.08 + 0.09 * (1.0 - v)
    arr[:, :, 1] = 0.18 + 0.15 * (1.0 - v)
    arr[:, :, 2] = 0.28 + 0.18 * (1.0 - v)

    # Diagonal coastal cloud reflection sweep across the glass ribbon
    xs = np.linspace(0.0, 2.0 * math.pi, W, endpoint=False, dtype=np.float32)[None, :]
    ys = np.linspace(0.0, 2.0 * math.pi, H, endpoint=False, dtype=np.float32)[:, None]
    refl = np.clip(0.5 + 0.5 * np.sin(xs * 2.0 + ys * 0.8), 0.0, 1.0)
    arr += refl[:, :, None] * np.array([0.05, 0.09, 0.13], dtype=np.float32)

    bw = W // BAYS
    for b in range(BAYS):
        x0, x1 = b * bw, (b + 1) * bw
        # Subtle warm interior mall retail lights & ceiling fixtures behind the dark glass
        if rng.random() < 0.62:
            s = float(rng.uniform(0.28, 0.72))
            warm = np.array([0.96, 0.80, 0.52], dtype=np.float32)
            # Warm recessed ceiling strip + shop display glow
            arr[28:78, x0 + 4 : x1 - 4, :] = (
                arr[28:78, x0 + 4 : x1 - 4, :] * (1.0 - 0.55 * s) + warm * (0.55 * s)
            )
            arr[120:220, x0 + 6 : x1 - 6, :] = (
                arr[120:220, x0 + 6 : x1 - 6, :] * (1.0 - 0.35 * s) + warm * (0.35 * s)
            )
        # Crisp dark-bronze vertical structural mullion
        arr[:, x0 : x0 + 3, :] = np.array([0.07, 0.10, 0.13], dtype=np.float32)
        arr[:, x0 + 3 : x0 + 4, :] = np.array([0.24, 0.30, 0.36], dtype=np.float32)

    # Horizontal transom bar across mid-glass + dark aluminum top/bottom window frames
    arr[0:8, :, :] = np.array([0.07, 0.10, 0.13], dtype=np.float32)
    arr[H - 8 : H, :, :] = np.array([0.07, 0.10, 0.13], dtype=np.float32)
    arr[112:118, :, :] = np.array([0.09, 0.13, 0.17], dtype=np.float32)

    img = Image.fromarray(np.clip(arr * 255.0, 0, 255).astype(np.uint8))
    out_path = OUT_DIR / "twin_podium_emall_glass.png"
    img.save(out_path, optimize=True)
    print(f"Saved {out_path.name} ({out_path.stat().st_size // 1024} KB)")


def generate_emall_travertine() -> None:
    """Generate warm cream travertine limestone ashlar facade for Shimao Emall podium (ref_00.jpg)."""
    W, H = 1024, 512
    rng = np.random.default_rng(201609)

    # Warm champagne-ivory travertine base
    base = np.zeros((H, W, 3), dtype=np.float32)
    base[:, :, 0] = 0.875
    base[:, :, 1] = 0.835
    base[:, :, 2] = 0.765

    # Horizontal natural travertine sedimentary veins
    ys = np.linspace(0.0, 2.0 * math.pi, H, endpoint=False, dtype=np.float32)[:, None]
    xs = np.linspace(0.0, 2.0 * math.pi, W, endpoint=False, dtype=np.float32)[None, :]
    vein = (
        0.018 * np.sin(ys * 28.0 + 0.4 * np.sin(xs * 3.0))
        + 0.012 * np.cos(ys * 64.0 - 0.5 * np.cos(xs * 5.0))
        + rng.normal(0.0, 0.010, size=(H, W)).astype(np.float32)
    )
    base += vein[:, :, None]

    # Cut ashlar limestone blocks (16 columns x 16 courses) with subtle per-block warm tone variation
    cols, rows = 16, 16
    cw, rh = W // cols, H // rows
    pbr = np.full((H, W, 3), 0.72, dtype=np.float32)

    for r in range(rows):
        y0, y1 = r * rh, (r + 1) * rh
        offset = (cw // 2) if (r % 2 == 1) else 0
        for c in range(cols + 1):
            x0 = (c * cw - offset) % W
            delta = float(rng.uniform(-0.028, 0.026))
            # Handle wrap-around cleanly
            for dx in range(cw):
                px = (x0 + dx) % W
                base[y0:y1, px, :] += delta
            # Crisp subtle recessed mortar joint (vertical)
            base[y0:y1, x0 : (x0 + 2) % W if x0 + 2 <= W else W, :] *= 0.80
            pbr[y0:y1, x0, :] = 0.95
        # Crisp horizontal reveal joint
        base[y0 : y0 + 2, :, :] *= 0.78
        pbr[y0 : y0 + 2, :, :] = 0.95

    alb_img = Image.fromarray(np.clip(base * 255.0, 0, 255).astype(np.uint8))
    pbr_img = Image.fromarray(np.clip(pbr * 255.0, 0, 255).astype(np.uint8))
    p1 = OUT_DIR / "twin_podium_emall_albedo.png"
    p2 = OUT_DIR / "twin_podium_emall_pbr.png"
    alb_img.save(p1, optimize=True)
    pbr_img.save(p2, optimize=True)
    print(f"Saved {p1.name} ({p1.stat().st_size // 1024} KB)")
    print(f"Saved {p2.name} ({p2.stat().st_size // 1024} KB)")


if __name__ == "__main__":
    generate_tower_facade()
    generate_tower_signs()
    generate_emall_travertine()
    generate_emall_glass()
