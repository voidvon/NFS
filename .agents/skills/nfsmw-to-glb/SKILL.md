---
name: nfsmw-to-glb
description: >-
  Convert Need for Speed: Most Wanted (2005) vehicle binary assets (GEOMETRY.BIN,
  TEXTURES.BIN, GLOBALB.BUN) into glTF 2.0 (.glb) models, verify geometry and
  embedded PNG textures, and integrate them into the Godot 4.8 showcase project
  at /Volumes/DATA/Space/NFS. Use when the user asks to convert, re-export, or
  add NFS:MW cars to the viewer.
---

# NFS:MW (2005) Vehicle → GLB Workflow

Workspace root: `/Volumes/DATA/Space/NFS`
Source game root (read-only): `/Users/voidvon/Downloads/Need for Speed Most Wanted C`

## Preconditions & Constraints

- **Keep source files read-only**: never modify anything under `/Users/voidvon/Downloads/Need for Speed Most Wanted C` or `/Volumes/DATA/Space/NFS/tailslab/`.
- **Stock parts only by default**: [convert_car.py](../../../convert_car.py) keeps only `_A` LOD, stock `KIT00` parts, and excludes aftermarket `KIT01+`, `STYLE*` hoods, `UNIVERSAL_SPOILER_BASE`, `ROOFSCOOP`, damage overlays, `DECAL_`, `DUMMY_`, `TIRE_BACK`, and uncolored `GLOW` quads.
- **Disk budget**: `/Volumes/DATA` has limited free space (`~4.6 GiB`). Avoid bulk-converting all 40 cars at once without checking `df -h /Volumes/DATA`.
- **Keep `.gdignore`**: leave `.gdignore` files intact in `.venv/`, `tailslab/`, `out/`, and `tools/`.

## Step-by-Step Procedure

### 1. Confirm the car folder name
Check playable cars under `CARS/<CAR>/` (must contain `GEOMETRY.BIN`, `TEXTURES.BIN`, and `VINYLS.BIN`; note `350Z` is incomplete):
```bash
ls "/Users/voidvon/Downloads/Need for Speed Most Wanted C/CARS"
```

### 2. Convert `GEOMETRY.BIN` → OBJ/MTL/PNG + `.glb`
```bash
/Volumes/DATA/Space/NFS/.venv/bin/python /Volumes/DATA/Space/NFS/convert_car.py \
  "/Users/voidvon/Downloads/Need for Speed Most Wanted C/CARS/<CAR>/GEOMETRY.BIN" \
  --out "/Volumes/DATA/Space/NFS/out/<CAR>"
```
- Useful flags:
  - `--skip-extract`: skip TailsLab extraction and repack `.glb` from existing `out/<CAR>/` (fast after filter or material tweaks).
  - `--all-parts`: include all LODs/kits/damage meshes (only if explicitly requested).
- Note: `convert_car.py` handles TailsLab's Python 3.14 syntax and `GLOBALB.BUN` chunk `0x3460D` in memory; do not patch `tailslab/`.

### 3. Validate the exported `.glb`
```bash
/Volumes/DATA/Space/NFS/.venv/bin/python /Volumes/DATA/Space/NFS/tools/verify_glb.py \
  "/Volumes/DATA/Space/NFS/out/<CAR>/<CAR>.glb"
```
Verify:
- `PASS` status, zero NaN/Inf, zero out-of-range indices, zero bad PNG headers.
- Realistic dimensions (`~4.0–4.8 m` long, `y` min close to `0.0`).
- Almost all materials textured (1 untextured material is expected for `HEADLIGHTGLASS`).
- If tri count looks unusually high (e.g. >25k) or overlapping hoods/spoilers appear, check `_should_include_object()` in `convert_car.py`.

### 4. Import into Godot showcase
1. Copy the validated `.glb` into `res://assets/models/`:
   ```bash
   cp "/Volumes/DATA/Space/NFS/out/<CAR>/<CAR>.glb" "/Volumes/DATA/Space/NFS/assets/models/<CAR>.glb"
   ```
2. Optional: register display name, badge, and accent color in `CAR_ORDER` / `CAR_META` inside [showcase.gd](../../../scripts/showcase.gd) (showcase auto-discovers any `.glb` in `res://assets/models/`).
3. If editing GDScript, run format & lint checks:
   ```bash
   /Volumes/DATA/Space/NFS/.venv/bin/gdformat --check /Volumes/DATA/Space/NFS/scripts/*.gd && \
   /Volumes/DATA/Space/NFS/.venv/bin/gdlint /Volumes/DATA/Space/NFS/scripts/*.gd
   ```
4. Headless Godot import & smoke check:
   ```bash
   /opt/homebrew/bin/godot --headless --editor --quit --path /Volumes/DATA/Space/NFS && \
   /opt/homebrew/bin/godot --headless --quit-after 5 --path /Volumes/DATA/Space/NFS
   ```

### 5. Visual Verification (Recommended)
Render front 3/4 and rear 3/4 views in Godot Metal 4.0 Forward+ using a temporary SceneTree script (instantiate `res://scenes/showcase.tscn`, call `_select_car(idx)`, set `_yaw_deg`/`_pitch_deg`/`_distance`, call `_apply_camera_transform()`, wait a few frames, save `root.get_texture().get_image()`), and inspect with `read_file` for wheel grounding, paint color (`SKIN1`), glass, and kit cleanliness. Note that NFS:MW exports diffuse textures only (no normal/roughness/AO PBR maps) and does not yet composite `VINYLS.BIN` liveries.
