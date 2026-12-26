#!/usr/bin/env python3
"""Export curated bright daytime coastal environment textures from Asphalt 8 to Godot PNGs."""

import json
import sys
from pathlib import Path
from typing import List, Tuple

from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT))

from convert_a8_car import DEFAULT_TOOLS_DIR, Zstd06, decode_pvr_astc_to_png

DEFAULT_A8_TEX_DIR = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures"
)
DEFAULT_OUT_DIR = REPO_ROOT / "assets" / "textures" / "env"

# (output_name_without_ext, source_filename, srgb, category, note)
CURATED_TEXTURES: List[Tuple[str, str, bool, str, str]] = [
    # --- Roads / Asphalt / Sidewalks / Harbor ---
    ("road_asphalt_coastal", "bar_tile_asphalt01_df.tga", True, "road", "Tileable clean coastal asphalt"),
    ("road_asphalt_express", "bar_tile_asphalt03_df.tga", True, "road", "Tileable darker expressway asphalt"),
    ("road_asphalt_basic", "nev_tile_asphaltbasic_df.tga", True, "road", "Tileable neutral highway asphalt"),
    ("road_asphalt_harbor", "ice_tile_asphalt_harbor_df.tga", True, "road", "Tileable harbor asphalt"),
    ("road_concrete", "guy_tile_concreteroad_df.tga", True, "road", "Tileable concrete road / runway apron"),
    ("road_stripes_dfa", "chn_tile_asphalt_stripes_dfa.tga", True, "road", "Road stripe overlay (alpha)"),
    ("road_stripes_yellow", "tok_tile_stripes_yellow_df.tga", True, "road", "Yellow road markings"),
    ("sidewalk_a", "dub_tile_sidewalk_a_df.tga", True, "road", "Coastal promenade sidewalk"),
    ("sidewalk_park", "tok_tile_park_sidewalk01_df.tga", True, "road", "Park / scenic sidewalk"),
    ("pavement_plaza", "ftt_tile_pavement_a_df.tga", True, "road", "Modern plaza pavement"),
    # --- Ground / Beach / Grass / Mountain ---
    ("ground_sand", "dub_tile_sand_df.tga", True, "ground", "Warm beach sand"),
    ("ground_grass_coastal", "bar_tile_grass_00_df.tga", True, "ground", "Coastal lawn grass"),
    ("ground_grass_hill", "alp_tile_grass_df.tga", True, "ground", "Mountain / hill grass"),
    ("ground_grass_park", "tok_tile_park_grass01_df.tga", True, "ground", "Park grass"),
    ("ground_soil_park", "tok_tile_park_soil01_df.tga", True, "ground", "Soil / trail ground"),
    ("ground_asphalt_sand", "ten_tile_asphalt_sand_df.tga", True, "ground", "Sandy coastal shoulder"),
    # --- Bridges / Concrete / Barriers ---
    ("bridge_concrete", "alp_tile_bridgeconcrete_df.tga", True, "structure", "Bridge deck/pier concrete"),
    ("bridge_panel", "alp_tile_bridgepanel_df.tga", True, "structure", "Bridge side panel concrete"),
    ("concrete_panel", "alp_tile_concrete_panel_df.tga", True, "structure", "Architectural concrete panel"),
    ("concrete_port", "arx_tile_concrete_df.tga", True, "structure", "Port / industrial concrete"),
    ("fence_concrete", "arx_tile_fence_concrete_df.tga", True, "structure", "Concrete retaining fence"),
    ("barrier_road", "chn_tile_barriers_df.tga", True, "structure", "Road guardrail barrier"),
    ("barrier_alpha_dfa", "chn_tile_alphabarriers_dfa.tga", True, "structure", "Mesh fence barrier (alpha)"),
    ("wood_planks", "nev_tile_woodplanksdirty_df.tga", True, "structure", "Boardwalk / dock planks"),
    # --- Buildings / Facades / Windows / Airport / Old City ---
    ("facade_modern_01", "bar_tile_building03_df.tga", True, "building", "Daytime modern facade 01"),
    ("facade_modern_01_mk", "bar_tile_building03_mk.tga", False, "building", "Window/gloss mask 01"),
    ("facade_modern_02", "bar_tile_building06_df.tga", True, "building", "Daytime modern facade 02"),
    ("facade_modern_02_mk", "bar_tile_building06_mk.tga", False, "building", "Window/gloss mask 02"),
    ("facade_modern_03", "bar_tile_building09_df.tga", True, "building", "Daytime modern facade 03"),
    ("facade_modern_04", "bar_tile_building12_df.tga", True, "building", "Daytime modern facade 04"),
    ("facade_modern_04_mk", "bar_tile_building12_mk.tga", False, "building", "Window/gloss mask 04"),
    ("facade_modern_05", "bar_tile_building15_df.tga", True, "building", "Daytime modern facade 05"),
    ("facade_modern_05_mk", "bar_tile_building15_mk.tga", False, "building", "Window/gloss mask 05"),
    ("facade_modern_06", "bar_tile_building20_df.tga", True, "building", "Daytime modern facade 06"),
    ("facade_modern_06_mk", "bar_tile_building20_mk.tga", False, "building", "Window/gloss mask 06"),
    ("facade_brick_warm", "bar_tile_brick1_df.tga", True, "building", "Warm coastal brick (Siming old town)"),
    ("facade_brick_stone", "alp_tile_rockbricksa_df.tga", True, "building", "Fort/stone wall (Hulishan Fort)"),
    ("facade_wall_light", "bar_tile_wall01_df.tga", True, "building", "Bright plastered wall"),
    ("facade_wall_coastal", "bar_tile_wall05_df.tga", True, "building", "Coastal light stucco wall"),
    ("airport_hangar_wall", "arx_tile_hangar_wall_green_df.tga", True, "building", "Airport hangar wall"),
    ("airport_apron", "arx_tile_airportbuildingsground_df.tga", True, "building", "Airport ground concrete"),
    # --- Vegetation / Trees ---
    ("veg_bark", "bar_tile_treebark01_df.tga", True, "vegetation", "Tree trunk bark"),
    ("veg_coastal_dfa", "des_prop_vegetation_dfa.tga", True, "vegetation", "Coastal palm/shrub foliage (alpha)"),
    ("veg_dub_atlas_dfa", "dub_atlas_vegetation_dfa.tga", True, "vegetation", "Palm & bush foliage atlas (alpha)"),
    # --- Skybox / Clouds ---
    ("sky_coastal_bar", "bar_skybox.tga", True, "sky", "Bright coastal skybox (Barcelona)"),
    ("sky_coastal_chn", "chn_sky_01.tga", True, "sky", "Bright skybox (China)"),
    ("sky_clouds_tile", "fx_tile_clouds_df.tga", True, "sky", "Tileable clouds texture"),
]


def make_contact_sheet(entries: List[dict], out_path: Path) -> None:
    cols = 6
    cell = 180
    pad = 8
    rows = (len(entries) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * (cell + pad) + pad, rows * (cell + 22 + pad) + pad), (24, 30, 40))
    from PIL import ImageDraw

    draw = ImageDraw.Draw(sheet)
    for idx, entry in enumerate(entries):
        r, c = divmod(idx, cols)
        x = pad + c * (cell + pad)
        y = pad + r * (cell + 22 + pad)
        im = Image.open(entry["png_path"]).convert("RGBA")
        # Composite alpha onto soft blue checkerboard hint
        bg = Image.new("RGBA", im.size, (110, 145, 185, 255))
        comp = Image.alpha_composite(bg, im).convert("RGB")
        comp.thumbnail((cell, cell), Image.Resampling.LANCZOS)
        ox = x + (cell - comp.width) // 2
        oy = y + (cell - comp.height) // 2
        sheet.paste(comp, (ox, oy))
        draw.text((x + 2, y + cell + 3), f"{entry['name']} ({entry['w']}x{entry['h']})", fill=(225, 232, 240))
    out_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(out_path)


def main() -> int:
    a8_dir = DEFAULT_A8_TEX_DIR
    out_dir = DEFAULT_OUT_DIR
    out_dir.mkdir(parents=True, exist_ok=True)

    zstd = Zstd06(DEFAULT_TOOLS_DIR / "libzstd.0.6.1.dylib")
    astcenc = DEFAULT_TOOLS_DIR / "astcenc"

    manifest = []
    skipped = []
    total_bytes = 0

    for out_name, src_name, srgb, category, note in CURATED_TEXTURES:
        src_path = a8_dir / src_name
        if not src_path.exists():
            skipped.append((src_name, "missing"))
            continue
        dst_path = out_dir / f"{out_name}.png"
        try:
            decode_pvr_astc_to_png(src_path, dst_path, zstd, astcenc, srgb=srgb)
            keep_alpha = out_name.endswith("_dfa")
            max_dim = 1024 if category != "sky" else 2048
            with Image.open(dst_path) as im:
                if max(im.size) > max_dim:
                    im.thumbnail((max_dim, max_dim), Image.Resampling.LANCZOS)
                if keep_alpha:
                    im = im.convert("RGBA")
                else:
                    # Asphalt 8 packs spec/AO masks in alpha of solid _df textures;
                    # strip to opaque RGB so Godot StandardMaterial3D renders true albedo.
                    im = im.convert("RGB")
                im.save(dst_path, optimize=True)
                w, h = im.size
                mode = im.mode
            sz = dst_path.stat().st_size
            total_bytes += sz
            manifest.append(
                {
                    "name": out_name,
                    "source": src_name,
                    "category": category,
                    "srgb": srgb,
                    "width": w,
                    "height": h,
                    "w": w,
                    "h": h,
                    "mode": mode,
                    "bytes": sz,
                    "res_path": f"res://assets/textures/env/{out_name}.png",
                    "png_path": str(dst_path),
                    "note": note,
                }
            )
            print(f"[OK] {out_name:24s} <- {src_name:40s} {w:4d}x{h:<4d} {mode:4s} {sz/1024:6.1f} KB")
        except Exception as exc:
            skipped.append((src_name, str(exc)))
            print(f"[SKIP] {out_name} <- {src_name}: {exc}")

    # Write manifest into tools/xiamen/ (outside Godot import) and clean copy into resources/xiamen/
    res_manifest_dir = REPO_ROOT / "resources" / "xiamen"
    res_manifest_dir.mkdir(parents=True, exist_ok=True)
    clean_manifest = [
        {k: v for k, v in m.items() if k not in ("png_path", "w", "h")} for m in manifest
    ]
    (res_manifest_dir / "env_textures_manifest.json").write_text(
        json.dumps(
            {
                "count": len(clean_manifest),
                "total_bytes": total_bytes,
                "textures": clean_manifest,
            },
            ensure_ascii=False,
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )

    sheet_path = REPO_ROOT / "tools" / "xiamen" / "env_textures_contact_sheet.png"
    if manifest:
        make_contact_sheet(manifest, sheet_path)

    print(f"\nExported {len(manifest)} textures ({total_bytes/1048576:.2f} MB), skipped {len(skipped)}")
    if skipped:
        print("Skipped:", skipped)
    print(f"Manifest: {res_manifest_dir / 'env_textures_manifest.json'}")
    print(f"Preview sheet: {sheet_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
