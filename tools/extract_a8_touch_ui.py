#!/usr/bin/env python3
"""Extract lossless Asphalt 8 v8.0.1d mobile HUD touch button PNGs for Godot TouchControls.

Decodes PVRv3 textures with either `zstdjetc` (libzstd v0.6) or `jlz4jetc` (LZ4 block)
payloads, supporting both RGBA8888 and ASTC pixel formats. Cleans transparent RGB channels
to avoid bilinear fringe halos and writes a manifest JSON recording source rects & transforms.
"""

from __future__ import annotations

import argparse
import ctypes
import json
import struct
import subprocess
import tempfile
from pathlib import Path
from typing import Dict, Tuple

import numpy as np
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_TEX_DIR = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures"
)
DEFAULT_TOOLS_DIR = REPO_ROOT / "tools" / "a8"
DEFAULT_OUT_DIR = REPO_ROOT / "assets" / "ui" / "touch"

ASTC_BLOCK_MAP: Dict[int, Tuple[int, int]] = {
    27: (4, 4),
    28: (5, 4),
    29: (5, 5),
    30: (6, 5),
    31: (6, 6),
    32: (8, 5),
    33: (8, 6),
    34: (8, 8),
    35: (10, 5),
    36: (10, 6),
    37: (10, 8),
    38: (10, 10),
    39: (12, 10),
    40: (12, 12),
}


class Zstd06:
    def __init__(self, dylib_path: Path) -> None:
        self.lib = ctypes.CDLL(str(dylib_path))
        self.lib.ZSTD_decompress.argtypes = [
            ctypes.c_void_p,
            ctypes.c_size_t,
            ctypes.c_void_p,
            ctypes.c_size_t,
        ]
        self.lib.ZSTD_decompress.restype = ctypes.c_size_t
        self.lib.ZSTD_isError.argtypes = [ctypes.c_size_t]
        self.lib.ZSTD_isError.restype = ctypes.c_uint
        self.lib.ZSTD_getErrorName.argtypes = [ctypes.c_size_t]
        self.lib.ZSTD_getErrorName.restype = ctypes.c_char_p

    def decompress(self, src: bytes, dst_len: int) -> bytes:
        dst = ctypes.create_string_buffer(dst_len)
        res = self.lib.ZSTD_decompress(dst, dst_len, src, len(src))
        if self.lib.ZSTD_isError(res):
            err = self.lib.ZSTD_getErrorName(res).decode("utf-8", "replace")
            raise RuntimeError(f"zstd v0.6 decompression failed: {err}")
        return dst.raw[:res]


def lz4_block_decompress(src: bytes, dst_len: int) -> bytes:
    """Pure-Python LZ4 raw block decompressor for Gameloft `jlz4jetc` textures."""
    out = bytearray()
    i = 0
    n = len(src)
    while i < n:
        token = src[i]
        i += 1
        lit_len = token >> 4
        if lit_len == 15:
            while i < n:
                b = src[i]
                i += 1
                lit_len += b
                if b != 255:
                    break
        out.extend(src[i : i + lit_len])
        i += lit_len
        if i >= n or len(out) >= dst_len:
            break
        if i + 2 > n:
            raise RuntimeError("Truncated LZ4 match offset")
        offset = src[i] | (src[i + 1] << 8)
        i += 2
        if offset == 0 or offset > len(out):
            raise RuntimeError(f"Invalid LZ4 match offset: {offset} (out={len(out)})")
        match_len = (token & 0x0F) + 4
        if (token & 0x0F) == 15:
            while i < n:
                b = src[i]
                i += 1
                match_len += b
                if b != 255:
                    break
        if offset >= match_len:
            start = len(out) - offset
            out.extend(out[start : start + match_len])
        else:
            start = len(out) - offset
            for k in range(match_len):
                out.append(out[start + k])
    if len(out) != dst_len:
        raise RuntimeError(f"LZ4 size mismatch: got {len(out)}, expected {dst_len}")
    return bytes(out)


def decode_pvr_to_image(
    tga_path: Path, zstd: Zstd06, astcenc_bin: Path
) -> Tuple[Image.Image, dict]:
    data = tga_path.read_bytes()
    ver, _flags, pfmt, _cs, _ct, h, w, _d, _ns, _nf, _nm, msz = struct.unpack(
        "<IIQIIIIIIIII", data[:52]
    )
    if ver != 0x03525650:
        raise RuntimeError(f"Unsupported texture header in {tga_path}: {ver:#x}")
    meta = data[52 : 52 + msz]
    tag = meta[:8].decode("ascii", "replace")
    off, csz, usz = struct.unpack_from("<III", meta, 12)
    pay = data[52 + msz + off : 52 + msz + off + csz]
    if meta[:8] == b"zstdjetc":
        raw = zstd.decompress(pay, usz)
    elif meta[:8] == b"jlz4jetc":
        raw = lz4_block_decompress(pay, usz)
    else:
        raise RuntimeError(f"Unsupported PVR compression tag {tag!r} in {tga_path}")

    pbytes = struct.pack("<Q", pfmt)
    if pbytes == b"rgba\x08\x08\x08\x08":
        arr = np.frombuffer(raw, np.uint8, w * h * 4).reshape(h, w, 4).copy()
        fmt_name = "RGBA8888"
        img = Image.fromarray(arr)
    elif pfmt in ASTC_BLOCK_MAP:
        bw, bh = ASTC_BLOCK_MAP[pfmt]
        fmt_name = f"ASTC_{bw}x{bh}"
        hdr = (
            struct.pack("<IBBB", 0x5CA1AB13, bw, bh, 1)
            + w.to_bytes(3, "little")
            + h.to_bytes(3, "little")
            + (1).to_bytes(3, "little")
        )
        with tempfile.NamedTemporaryFile(suffix=".astc", delete=False) as tf_in, tempfile.NamedTemporaryFile(
            suffix=".png", delete=False
        ) as tf_out:
            tf_in.write(hdr + raw)
            in_path = Path(tf_in.name)
            out_path = Path(tf_out.name)
        try:
            res = subprocess.run(
                [str(astcenc_bin), "-ds", str(in_path), str(out_path)],
                capture_output=True,
                text=True,
            )
            if res.returncode != 0:
                raise RuntimeError(f"astcenc failed on {tga_path}: {res.stderr}")
            img = Image.open(out_path).convert("RGBA")
            img.load()
        finally:
            in_path.unlink(missing_ok=True)
            out_path.unlink(missing_ok=True)
    else:
        raise RuntimeError(f"Unsupported pixel format {pfmt:#x} ({pbytes!r}) in {tga_path}")

    info = {
        "source_file": tga_path.name,
        "atlas_size": [w, h],
        "pixel_format": fmt_name,
        "compression": tag,
    }
    return img, info


def clean_crop_square(
    atlas: Image.Image,
    roi: Tuple[int, int, int, int],
    canvas_px: int,
    inner_pad_px: int,
    mirror_x: bool = False,
    alpha_thresh: int = 1,
) -> Tuple[Image.Image, Tuple[int, int, int, int]]:
    """Crop tightly inside ROI, clean zero-alpha RGB noise, optionally mirror, fit into square."""
    rx0, ry0, rx1, ry1 = roi
    sub = atlas.crop(roi).convert("RGBA")
    arr = np.array(sub, dtype=np.uint8)

    ys, xs = np.nonzero(arr[:, :, 3] >= alpha_thresh)
    if len(xs) == 0:
        raise RuntimeError(f"Empty ROI {roi}")
    tx0, ty0 = int(xs.min()), int(ys.min())
    tx1, ty1 = int(xs.max()) + 1, int(ys.max()) + 1
    tight_arr = arr[ty0:ty1, tx0:tx1].copy()

    # Zero RGB for fully transparent pixels so linear filtering never creates dark/blue fringes.
    tight_arr[tight_arr[:, :, 3] == 0, :3] = 0
    tight_img = Image.fromarray(tight_arr)
    if mirror_x:
        tight_img = tight_img.transpose(Image.Transpose.FLIP_LEFT_RIGHT)

    avail = max(1, canvas_px - inner_pad_px * 2)
    scale = min(avail / tight_img.width, avail / tight_img.height)
    nw = max(1, int(round(tight_img.width * scale)))
    nh = max(1, int(round(tight_img.height * scale)))

    # Premultiplied-alpha Lanczos resize prevents dark RGB bleed along glowing semi-transparent edges.
    src_f = np.asarray(tight_img, dtype=np.float32)
    alpha_f = src_f[:, :, 3:4] / 255.0
    pm = np.concatenate([src_f[:, :, :3] * alpha_f, src_f[:, :, 3:4]], axis=2)
    pm_img = Image.fromarray(np.clip(np.round(pm), 0, 255).astype(np.uint8))
    pm_rs = pm_img.resize((nw, nh), Image.Resampling.LANCZOS)
    rs_f = np.asarray(pm_rs, dtype=np.float32)
    a_out = rs_f[:, :, 3:4]
    rgb_out = np.where(a_out > 0.5, rs_f[:, :, :3] * 255.0 / np.maximum(a_out, 1.0), 0.0)
    straight = np.concatenate([rgb_out, a_out], axis=2)
    straight_img = Image.fromarray(np.clip(np.round(straight), 0, 255).astype(np.uint8))

    canvas = Image.new("RGBA", (canvas_px, canvas_px), (0, 0, 0, 0))
    ox = (canvas_px - nw) // 2
    oy = (canvas_px - nh) // 2
    canvas.paste(straight_img, (ox, oy))

    abs_crop = (rx0 + tx0, ry0 + ty0, rx0 + tx1, ry0 + ty1)
    return canvas, abs_crop


# Lossless RGBA8888 sprite specs curated from Asphalt 8 v8.0.1d.
# Format: (out_name, source_tga, safe_roi_xyxy, canvas_px, pad_px, mirror_x, role_note)
SPRITE_SPECS = [
    (
        "btn_left.png",
        "tutorial_1.tga",
        (2, 2, 207, 245),
        192,
        14,
        False,
        "Left steering arrow (idle matte silver bevel)",
    ),
    (
        "btn_right.png",
        "tutorial_1.tga",
        (2, 2, 207, 245),
        192,
        14,
        True,
        "Right steering arrow (idle, horizontal mirror of btn_left)",
    ),
    (
        "btn_right_pressed.png",
        "tutorial_1.tga",
        (209, 0, 434, 252),
        192,
        10,
        False,
        "Right steering arrow (pressed glowing white-cyan)",
    ),
    (
        "btn_left_pressed.png",
        "tutorial_1.tga",
        (209, 0, 434, 252),
        192,
        10,
        True,
        "Left steering arrow (pressed, horizontal mirror of btn_right_pressed)",
    ),
    (
        "btn_brake.png",
        "ui_ingame.tga",
        (134, 892, 260, 1018),
        128,
        6,
        False,
        "Brake / Drift disc caliper button (amber/gold high-contrast idle)",
    ),
    (
        "btn_brake_pressed.png",
        "ui_ingame.tga",
        (8, 890, 134, 1016),
        128,
        6,
        False,
        "Brake / Drift disc caliper button (glowing cyan pressed state)",
    ),
    (
        "btn_nitro.png",
        "ui_ingame.tga",
        (894, 18, 1018, 142),
        128,
        6,
        False,
        "Nitro flame button (iconic A8 electric cyan ready/active)",
    ),
    (
        "btn_nitro_pressed.png",
        "ui_ingame.tga",
        (894, 146, 1018, 265),
        128,
        6,
        False,
        "Nitro flame button (A8 amber/gold supercharge/pressed state)",
    ),
    (
        "ring_glow.png",
        "ui_ingame.tga",
        (299, 710, 606, 1019),
        192,
        6,
        False,
        "Outer cyan glowing ring halo for nitro ready pulse & press feedback",
    ),
]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tex-dir", type=Path, default=DEFAULT_TEX_DIR)
    parser.add_argument("--tools-dir", type=Path, default=DEFAULT_TOOLS_DIR)
    parser.add_argument("--out-dir", type=Path, default=DEFAULT_OUT_DIR)
    args = parser.parse_args()

    zstd = Zstd06(args.tools_dir / "libzstd.0.6.1.dylib")
    astcenc = args.tools_dir / "astcenc"
    args.out_dir.mkdir(parents=True, exist_ok=True)

    atlas_cache: Dict[str, Tuple[Image.Image, dict]] = {}
    entries = []
    total_bytes = 0

    for out_name, src_tga, roi, canvas_px, pad_px, mirror_x, note in SPRITE_SPECS:
        if src_tga not in atlas_cache:
            atlas_cache[src_tga] = decode_pvr_to_image(
                args.tex_dir / src_tga, zstd, astcenc
            )
        atlas_img, atlas_info = atlas_cache[src_tga]
        sprite, abs_crop = clean_crop_square(
            atlas_img, roi, canvas_px, pad_px, mirror_x=mirror_x
        )
        out_path = args.out_dir / out_name
        sprite.save(out_path, format="PNG", optimize=True, compress_level=9)
        sz = out_path.stat().st_size
        total_bytes += sz
        entries.append(
            {
                "file": out_name,
                "source_atlas": atlas_info["source_file"],
                "atlas_size": atlas_info["atlas_size"],
                "pixel_format": atlas_info["pixel_format"],
                "compression": atlas_info["compression"],
                "source_roi": list(roi),
                "tight_crop": list(abs_crop),
                "mirrored_x": mirror_x,
                "output_size": [canvas_px, canvas_px],
                "padding_px": pad_px,
                "bytes": sz,
                "role": note,
            }
        )
        print(
            f"  {out_name:24s} <- {src_tga:16s} crop={abs_crop} "
            f"mirror={str(mirror_x):5s} -> {canvas_px}x{canvas_px}  {sz:6d} B"
        )

    manifest = {
        "source_game": "Asphalt 8: Airborne v8.0.1d (personal local dev only)",
        "source_dir": str(args.tex_dir),
        "total_bytes": total_bytes,
        "total_kb": round(total_bytes / 1024.0, 2),
        "assets": entries,
    }
    manifest_path = args.out_dir / "touch_ui_manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    print(f"Total: {len(entries)} PNGs, {total_bytes} bytes ({total_bytes / 1024.0:.2f} KiB)")
    print(f"Manifest: {manifest_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
