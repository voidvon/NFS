#!/usr/bin/env python3
"""Subset Chakra Petch Bold Italic (Latin/HUD) + YouSheBiaoTiHei (Chinese) for 鹭岛飞车.

Outputs lean .ttf files into assets/fonts/ covering:
- ChakraPetch-BoldItalic.ttf: Latin, digits, math/arrows/UI symbols (Thai stripped)
- YouSheBiaoTiHei-Subset.ttf: All project non-ASCII chars + GB2312 Level-1 (3,755 common CJK) + CJK punctuation
"""

from __future__ import annotations

import argparse
import glob
from pathlib import Path

from fontTools.subset import Options, Subsetter
from fontTools.ttLib import TTFont

REPO_ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = REPO_ROOT / "assets" / "fonts"


def collect_project_chars() -> set[str]:
    chars: set[str] = set()
    patterns = [
        "scenes/*.tscn",
        "scripts/*.gd",
        "project.godot",
        "export_presets.cfg",
        "resources/xiamen/*.json",
        "resources/xiamen/chunks/*.json",
    ]
    for pat in patterns:
        for path in glob.glob(str(REPO_ROOT / pat)):
            chars.update(Path(path).read_text(encoding="utf-8", errors="ignore"))
    return chars


def gb2312_level1_chars() -> set[str]:
    chars: set[str] = set()
    for b1 in range(0xB0, 0xD8):
        for b2 in range(0xA1, 0xFF):
            if b1 == 0xD7 and b2 >= 0xFA:
                continue
            try:
                chars.add(bytes([b1, b2]).decode("gb2312"))
            except UnicodeDecodeError:
                pass
    return chars


def subset_latin(src: Path, dst: Path) -> None:
    font = TTFont(str(src))
    cmap = font.getBestCmap()
    # Keep everything except Thai block (U+0E00..U+0E7F)
    unicodes = sorted(cp for cp in cmap if cp < 0x0E00 or cp > 0x0E7F)
    opts = Options()
    opts.layout_features = ["*"]
    opts.name_IDs = ["*"]
    subsetter = Subsetter(options=opts)
    subsetter.populate(unicodes=unicodes)
    subsetter.subset(font)
    dst.parent.mkdir(parents=True, exist_ok=True)
    font.save(str(dst))
    print(f"Wrote {dst.relative_to(REPO_ROOT)}: {len(unicodes)} glyphs, {dst.stat().st_size / 1024:.1f} KB")


def subset_chinese(src: Path, dst: Path, extra_chars: set[str]) -> None:
    font = TTFont(str(src))
    cmap = font.getBestCmap()
    target_chars = extra_chars | gb2312_level1_chars()
    unicodes = {ord(c) for c in target_chars if ord(c) >= 0x80 and ord(c) in cmap}
    # Preserve CJK symbols, punctuation, fullwidth forms, and general punctuation
    for cp in cmap:
        if (0x2000 <= cp <= 0x22FF) or (0x3000 <= cp <= 0x303F) or (0xFF00 <= cp <= 0xFFEF):
            unicodes.add(cp)
    opts = Options()
    opts.layout_features = ["*"]
    opts.name_IDs = ["*"]
    subsetter = Subsetter(options=opts)
    subsetter.populate(unicodes=sorted(unicodes))
    subsetter.subset(font)
    # Fix missing OS/2 UnicodeRange & CodePageRange bits in YouSheBiaoTiHei so
    # HarfBuzz / Godot TextServer recognizes Hani (CJK) script support properly.
    os2 = font["OS/2"]
    os2.recalcUnicodeRanges(font)
    os2.ulUnicodeRange2 |= (1 << (48 - 32)) | (1 << (59 - 32))  # CJK Symbols + CJK Unified Ideographs
    if hasattr(os2, "ulCodePageRange1"):
        os2.ulCodePageRange1 |= 1 << 18  # Chinese: Simplified chars--PRC and Singapore
    dst.parent.mkdir(parents=True, exist_ok=True)
    font.save(str(dst))
    print(f"Wrote {dst.relative_to(REPO_ROOT)}: {len(unicodes)} glyphs, {dst.stat().st_size / 1024:.1f} KB")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--en", type=Path, required=True, help="Source ChakraPetch-BoldItalic.ttf")
    parser.add_argument("--cn", type=Path, required=True, help="Source YouSheBiaoTiHei.ttf")
    args = parser.parse_args()

    proj_chars = collect_project_chars()
    subset_latin(args.en, OUT_DIR / "ChakraPetch-BoldItalic.ttf")
    subset_chinese(args.cn, OUT_DIR / "YouSheBiaoTiHei-Subset.ttf", proj_chars)


if __name__ == "__main__":
    main()
