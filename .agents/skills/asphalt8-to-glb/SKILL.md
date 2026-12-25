---
name: asphalt8-to-glb
description: >-
  Convert Gameloft Asphalt 8 v8.0.1d (.pig models + zstdjetc PVRv3 ASTC .tga
  textures) into glTF 2.0 (.glb) models with clearcoat PBR materials, validate
  geometry and embedded PNG textures, and integrate them into the Godot 4.8
  showcase project at /Volumes/DATA/Space/NFS. Use when the user asks to
  convert, recolor, preview, or add Asphalt 8 vehicles to the viewer.
---

# Asphalt 8 v8.0.1d Vehicle → GLB Workflow

Workspace root: `/Volumes/DATA/Space/NFS`
Extracted static assets (read-only): `/Users/voidvon/Downloads/games/狂野飙车8/extracted`
- Models: `extracted/assetpacks/models/*.pig` (skip `*_low.pig`, `*_rfx.pig`, `*_decal*.pig`)
- Textures: `extracted/assetpacks/textures/*.tga` (PVRv3 + `zstdjetc` ASTC 8×8)
- Persistent decoder binaries: `/Volumes/DATA/Space/NFS/tools/a8/` (`libzstd.0.6.1.dylib` + `astcenc`)

## Format Notes (Already Solved in `convert_a8_car.py`)

- **Compression**: Both `.pig` vertex/index blocks and `.tga` (`zstdjetc`) mipmaps use **Zstandard v0.6** (magic `26 b5 2f fd`), decoded via `tools/a8/libzstd.0.6.1.dylib`.
- **Textures**: `.tga` files wrap `PVR\x03` PVRv3 ASTC (`pfmt=34` = ASTC 8×8), decoded to PNG via `tools/a8/astcenc -ds`. Black-backed `_Glows` textures are automatically converted into straight-alpha PNGs for `BLEND` + emissive lighting.
- **Mesh format**: Modern `.pig` files store compact vertex streams controlled by `bitflags` (`0x20`/`0x40`/`0x80`/`0x100`/`0x200`) + `FVF` and `int16` delta-encoded index buffers.
- **Orientation & cleanup**: Rotates Asphalt 8 coords `(+X left, -Y front, +Z up)` to showcase coords `(+X front, +Y up, -Z left)` with `det = +1` (preserving CCW winding), grounds `y_min = 0.0`, keeps highest-detail LOD per object, drops `car_shadow`, and filters detached front headlight flare quads (`y < -2.40`).

## Preconditions & Constraints

- **Keep source assets read-only**: never modify the APK or files under `/Users/voidvon/Downloads/games/狂野飙车8/`.
- **Disk budget**: `/Volumes/DATA` has limited free space (`~4.6 GiB`), while `/` has plenty (`>100 GiB`). Omit `--work-dir` (uses an auto-cleaned temp dir) or point `--work-dir` to a scratch directory on `/`.
- **Keep `.gdignore`**: leave `/Volumes/DATA/Space/NFS/tools/.gdignore` intact so Godot does not scan decoder binaries.

## Step-by-Step Procedure

### 1. Locate the vehicle `.pig`
```bash
ls "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/models/" | \
  grep -i "<keyword>" | grep -vE "_low\.pig|_rfx\.pig|_decal"
```
Verify its matching textures exist under `extracted/assetpacks/textures/` if debugging missing textures.

### 2. Convert `.pig` → `.glb`
```bash
/Volumes/DATA/Space/NFS/.venv/bin/python /Volumes/DATA/Space/NFS/convert_a8_car.py \
  "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/models/<MODEL>.pig" \
  --tex-dir "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures" \
  --out "/Volumes/DATA/Space/NFS/assets/models/<OUT_ID>.glb" \
  --paint "#b8bec6"
```
- Optional flags:
  - `--paint "#RRGGBB"`: tint `carpaint` (multiplied against baked `_Occ` AO texture with `KHR_materials_clearcoat`, e.g. `#b8bec6` silver, `#d9581e` orange, `#22252b` dark graphite).
  - `--work-dir <DIR>`: reuse decoded PNGs across recolors (keep `<DIR>` on `/` to save `/Volumes/DATA` space).
  - `--flip-v`: only if a specific legacy model shows inverted V coordinates (standard Asphalt 8 cars do **not** need `--flip-v`).
  - `--tools-dir <DIR>`: override default `tools/a8/` decoder path.

### 3. Validate the exported `.glb`
```bash
/Volumes/DATA/Space/NFS/.venv/bin/python /Volumes/DATA/Space/NFS/tools/verify_glb.py \
  "/Volumes/DATA/Space/NFS/assets/models/<OUT_ID>.glb"
```
Verify:
- `PASS` status, zero NaN/Inf, zero out-of-range indices, zero bad PNG headers.
- Realistic dimensions (`~4.3–4.9 m` long, `~1.0–1.4 m` tall, `~1.9–2.2 m` wide) and `y` min `0.000`.
- All materials textured except intentional untextured `glass`.

### 4. Register in Godot showcase & import
1. Add `<OUT_ID>` to `CAR_ORDER` and `CAR_META` (Chinese/English name, badge like `A8 · <Model>`, accent color) in [showcase.gd](../../../scripts/showcase.gd).
2. If editing GDScript, run format & lint checks:
   ```bash
   /Volumes/DATA/Space/NFS/.venv/bin/gdformat --check /Volumes/DATA/Space/NFS/scripts/*.gd && \
   /Volumes/DATA/Space/NFS/.venv/bin/gdlint /Volumes/DATA/Space/NFS/scripts/*.gd
   ```
3. Run Godot headless import & smoke check:
   ```bash
   /opt/homebrew/bin/godot --headless --editor --quit --path /Volumes/DATA/Space/NFS && \
   /opt/homebrew/bin/godot --headless --quit-after 5 --path /Volumes/DATA/Space/NFS
   ```

### 5. Visual Verification (Recommended)
Render front 3/4, rear 3/4, side, and bottom views in Godot Metal 4.0 Forward+ using a temporary SceneTree script calling `_select_car(idx)` and `_apply_camera_transform()` on `ViewerCard`, then inspect with `read_file`:
- Check license plate / emblem UV orientation (right-side-up, not mirrored).
- Check headlight/taillight glow (no black boxes, no floating front flare quads).
- Check wheel alignment, ground contact (`y = 0`), and undercarriage visibility.
- Check `carpaint` tone and `carpaint_custom` trim contrast.

## Troubleshooting

- **Missing `libzstd.0.6.1.dylib` or `astcenc`**: verify both exist in `/Volumes/DATA/Space/NFS/tools/a8/` (and `astcenc` is executable). If rebuilding from scratch, compile `facebook/zstd` tag `v0.6.1` (`make -C lib`) and download ARM `astc-encoder` macOS universal release.
- **`Expected zstd v0.6 stream` or `VB size mismatch`**: an older/special `.pig` (e.g., `releaseminigame/` or props) may use LZ4 or uncompressed buffers instead of `zstd v0.6`; inspect the bytes right after the texture string table before extending `parse_pig()`.
- **Unsupported ASTC `pfmt`**: check `block_map` in `convert_a8_car.py` (currently covers PVRv3 ASTC `4×4` through `12×12`, ids `27..40`).
- **Floating flare quads**: adjust `max_front_y` in `filter_light_flares()` if a longer or shorter car leaves headlight flare billboards sticking past its front bumper.
