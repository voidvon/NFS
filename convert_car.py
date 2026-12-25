"""Convert an NFS Most Wanted (2005) car using TailsLab (community tool) to OBJ/MTL/PNG + GLB.

Pipeline:
1. Invoke community tool TailsLab (`NfsuBinGeometrySerializer`) to parse GEOMETRY.BIN,
   TEXTURES.BIN, GLOBALB.BUN, and attributes.bin -> geometry.obj, material.mtl, assets/*.png, car.json.
   (Uses a small in-memory import hook for TailsLab's Python 3.14 PEP 758 syntax on Python 3.9,
   plus a runtime matcher patch for the trailing 8-byte 0x3460D chunk in this edition's GLOBALB.BUN,
   without modifying any file inside ./tailslab/.)
2. Pack the exported OBJ/MTL/PNG + car.json wheel rig into a self-contained glTF 2.0 binary (.glb).
"""

import argparse
import ast
import importlib.abc
import importlib.machinery
import io
import json
import math
import os
import pathlib
import re
import struct
import sys
from collections import defaultdict
from typing import Dict, List, Optional, Tuple

ROOT = pathlib.Path(__file__).resolve().parent
TAILSLAB_DIR = ROOT / "tailslab"

_EXCEPT_RE = re.compile(r"^(\s*except\s+)([^():\n]+,[^:\n]+)(:\s*(?:#.*)?)$", re.MULTILINE)


def _patch_py314_syntax(src: str) -> str:
    def repl(m: re.Match) -> str:
        prefix, excs, suffix = m.group(1), m.group(2).strip(), m.group(3)
        if " as " in excs:
            types, as_part = excs.rsplit(" as ", 1)
            return f"{prefix}({types.strip()}) as {as_part}{suffix}"
        return f"{prefix}({excs}){suffix}"

    return _EXCEPT_RE.sub(repl, src)


def _inject_future_annotations(src: str) -> str:
    if "from __future__ import annotations" in src:
        return src
    try:
        tree = ast.parse(src)
    except SyntaxError:
        return src
    insert_line = 0
    for idx, node in enumerate(tree.body):
        if (
            idx == 0
            and isinstance(node, ast.Expr)
            and isinstance(getattr(node, "value", None), ast.Constant)
            and isinstance(node.value.value, str)
        ):
            insert_line = node.end_lineno or node.lineno
        elif isinstance(node, ast.ImportFrom) and node.module == "__future__":
            insert_line = node.end_lineno or node.lineno
        else:
            break
    lines = src.splitlines(keepends=True)
    lines.insert(insert_line, "from __future__ import annotations\n")
    return "".join(lines)


class _TailsLabPy39Loader(importlib.machinery.SourceFileLoader):
    def get_code(self, fullname):
        source = self.get_data(self.path).decode("utf-8")
        try:
            compile(source, self.path, "exec", dont_inherit=True)
        except SyntaxError:
            source = _patch_py314_syntax(source)
        source = _inject_future_annotations(source)
        return compile(source, self.path, "exec", dont_inherit=True)


class _TailsLabPy39Finder(importlib.abc.MetaPathFinder):
    def __init__(self, base_dir: pathlib.Path):
        self.base_dir = str(base_dir.resolve())

    def find_spec(self, fullname, path, target=None):
        spec = importlib.machinery.PathFinder.find_spec(fullname, path)
        if spec is None or not isinstance(spec.loader, importlib.machinery.SourceFileLoader):
            return None
        origin = os.path.abspath(spec.origin or "")
        if not origin.startswith(self.base_dir + os.sep):
            return None
        spec.loader = _TailsLabPy39Loader(fullname, origin)
        return spec


_HOOK_INSTALLED = False


def install_tailslab_hook():
    global _HOOK_INSTALLED
    if _HOOK_INSTALLED:
        return
    sys.path.insert(0, str(TAILSLAB_DIR))
    sys.meta_path.insert(0, _TailsLabPy39Finder(TAILSLAB_DIR))

    # Runtime compatibility patch: this edition's GLOBALB.BUN has an extra trailing 8-byte 0x3460D
    # chunk inside 0x80034602 (NfsmwCarPartDatabase). Accept it without modifying ./tailslab/.
    from resources.blackbox import nfsu_cars as _nfsu_cars
    from resources.blackbox.chunks import peek_chunk_payload, peek_sub_chunks

    _orig_matches = _nfsu_cars.NfsmwCarPartDatabase.matches_chunk

    def _patched_matches(self, ctx) -> bool:
        if _orig_matches(self, ctx):
            return True
        sub_chunks = peek_sub_chunks(ctx)
        ids = [x.id for x in sub_chunks]
        if ids == [0x34603, 0x34606, 0x3460C, 0x34605, 0x3460A, 0x3460B, 0x34604, 0x3460D]:
            header = peek_chunk_payload(ctx, 8 + 60)[8:]
            count = int.from_bytes(header[0x30:0x34], "little")
            return len(header) == 60 and count * self.MODEL_SIZE == sub_chunks[4].length
        return False

    _nfsu_cars.NfsmwCarPartDatabase.matches_chunk = _patched_matches
    _HOOK_INSTALLED = True


def run_tailslab_export(geometry_bin: pathlib.Path, out_dir: pathlib.Path) -> List[str]:
    install_tailslab_hook()
    import config
    from library import require_file
    from serializers import get_serializer

    out_dir.mkdir(parents=True, exist_ok=True)
    name, block, data = require_file(str(geometry_bin))
    serializer = get_serializer(block, data)

    settings = dict(config.conversion_preset_settings(None))
    settings["geometry__save_obj"] = True
    settings["geometry__save_blend"] = False
    settings["geometry__export_to_gg_web_engine"] = False
    serializer.patch_settings(settings)

    written = serializer.serialize(data, str(out_dir), id=name, block=block)
    print(f"[TailsLab] {geometry_bin.parent.name}: wrote {len(written)} files -> {out_dir}")
    return written


# ---------------------------------------------------------------------------
# OBJ / MTL / car.json -> glTF 2.0 binary (.glb) packer
# ---------------------------------------------------------------------------

def _srgb_to_linear(c: float) -> float:
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def _zup_to_yup(v: Tuple[float, float, float]) -> Tuple[float, float, float]:
    # Right-handed -90 deg rotation around X: (x, y, z) -> (x, z, -y), det = +1.
    return (v[0], v[2], -v[1])


def _normalize(v: Tuple[float, float, float]) -> Tuple[float, float, float]:
    length = math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2])
    if length < 1e-8:
        return (0.0, 1.0, 0.0)
    return (v[0] / length, v[1] / length, v[2] / length)


def _parse_mtl(mtl_path: pathlib.Path) -> Dict[str, dict]:
    mats: Dict[str, dict] = {}
    if not mtl_path.exists():
        return mats
    cur = None
    for raw in mtl_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split(None, 1)
        key = parts[0]
        val = parts[1].strip() if len(parts) > 1 else ""
        if key == "newmtl":
            cur = {"name": val, "map_Kd": None, "alpha_mode": "opaque", "Kd": [1.0, 1.0, 1.0]}
            mats[val] = cur
        elif cur is not None:
            if key == "map_Kd":
                cur["map_Kd"] = val
            elif key == "alpha_mode":
                cur["alpha_mode"] = val
            elif key == "Kd":
                cur["Kd"] = [float(x) for x in val.split()[:3]]
    return mats


def _parse_obj_objects(obj_path: pathlib.Path) -> Dict[str, List[dict]]:
    """Return {object_name: [{'material': str|None, 'faces': [[(vi, vti, vni), ...], ...]}]}."""
    positions: List[Tuple[float, float, float]] = []
    uvs: List[Tuple[float, float]] = []
    normals: List[Tuple[float, float, float]] = []

    objects: Dict[str, dict] = {}
    cur_obj = "default"
    cur_mat: Optional[str] = None

    def get_group(obj_name: str, mat_name: Optional[str]):
        entry = objects.setdefault(obj_name, {})
        return entry.setdefault(mat_name, [])

    with obj_path.open("r", encoding="utf-8", errors="ignore") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("v "):
                p = line.split()
                positions.append((float(p[1]), float(p[2]), float(p[3])))
            elif line.startswith("vt "):
                p = line.split()
                uvs.append((float(p[1]), 1.0 - float(p[2])))
            elif line.startswith("vn "):
                p = line.split()
                normals.append((float(p[1]), float(p[2]), float(p[3])))
            elif line.startswith("o "):
                cur_obj = line[2:].strip()
                cur_mat = None
            elif line.startswith("usemtl "):
                cur_mat = line[7:].strip()
            elif line.startswith("f "):
                toks = line.split()[1:]
                if len(toks) < 3:
                    continue
                corners = []
                for t in toks:
                    idx = t.split("/")
                    vi = int(idx[0]) - 1
                    vti = int(idx[1]) - 1 if len(idx) > 1 and idx[1] else -1
                    vni = int(idx[2]) - 1 if len(idx) > 2 and idx[2] else -1
                    corners.append((vi, vti, vni))
                tris = get_group(cur_obj, cur_mat)
                for i in range(1, len(corners) - 1):
                    tris.append((corners[0], corners[i], corners[i + 1]))

    return positions, uvs, normals, objects


def _align4(buf: bytearray, pad_byte: bytes = b"\x00"):
    rem = len(buf) % 4
    if rem:
        buf.extend(pad_byte * (4 - rem))


def _image_is_blank(img_path: pathlib.Path) -> bool:
    from PIL import Image

    with Image.open(img_path) as im:
        rgba = im.convert("RGBA")
        extrema = rgba.getextrema()
        # Blank if alpha is strictly 0 everywhere
        return extrema[3][1] == 0


def _image_has_transparency(img_path: pathlib.Path) -> bool:
    from PIL import Image

    with Image.open(img_path) as im:
        rgba = im.convert("RGBA")
        return rgba.getextrema()[3][0] < 250


def _classify_shader(obj_name: str) -> str:
    # Object format from TailsLab: <PART>__<TEXTURE>__<SHADER>[__none]
    tokens = obj_name.split("__")
    if len(tokens) >= 3:
        if tokens[-1] == "none" and len(tokens) >= 4:
            return tokens[-2].upper()
        return tokens[-1].upper()
    return ""


def _should_include_object(obj_name: str, all_parts: bool) -> Tuple[bool, str]:
    """Returns (include, group) where group is 'body' | 'front_wheel' | 'front_brake' | 'rear_brake'."""
    part = obj_name.split("__")[0]
    shader = _classify_shader(obj_name)

    if all_parts:
        return True, "body"

    # Keep highest detail LOD only (_A)
    if not part.endswith("_A"):
        return False, "body"
    # Keep stock body kit only (skip aftermarket KIT01+, STYLE* hoods, universal spoiler mounts)
    if re.search(r"(?:_KIT(?!00)\d+|_STYLE\d+)", part):
        return False, "body"
    if "UNIVERSAL_SPOILER_BASE" in part or "ROOFSCOOP" in part:
        return False, "body"
    # Exclude damage overlays and blank decal/number placeholder planes
    if "DAMAGE0" in part or "DECAL_" in part or "DUMMY_" in obj_name:
        return False, "body"
    # Exclude inner wheel backing quad card (extends beyond tire radius in OBJ)
    if "TIRE_BACK" in obj_name:
        return False, "body"
    if "_FRONT_TIRE_A" in part:
        return True, "front_wheel"
    if "_FRONT_BRAKE_A" in part:
        return True, "front_brake"
    if "_REAR_BRAKE_A" in part:
        return True, "rear_brake"
    # Skip uncolored headlight/brakelight glow flare helper billboards if shader is empty/none
    if shader == "GLOW":
        return False, "body"
    return True, "body"


def _pack_obj_to_glb(
    export_dir: pathlib.Path,
    glb_path: pathlib.Path,
    all_parts: bool = False,
):
    obj_path = export_dir / "geometry.obj"
    mtl_path = export_dir / "material.mtl"
    car_json_path = export_dir / "car.json"

    mtl_mats = _parse_mtl(mtl_path)
    car_info = json.loads(car_json_path.read_text(encoding="utf-8")) if car_json_path.exists() else {}
    car_name = car_info.get("car", export_dir.name)

    # Resolve default paint color from car.json
    paint_rgb = [0.65, 0.67, 0.70]
    paint_is_metallic = True
    default_paint_id = car_info.get("default_paint")
    for p in car_info.get("paints", []):
        if p.get("part") == default_paint_id:
            rgb = p.get("color", [180, 180, 180])
            # Lighten very dark gray default slightly if needed? No, stay faithful to game data.
            paint_rgb = [_srgb_to_linear(c / 255.0) for c in rgb]
            lm = (p.get("light_material") or "").upper()
            paint_is_metallic = "MET" in lm or p.get("category") in ("METAL", "PEARLESCENT")
            break

    positions, uvs, normals, objects = _parse_obj_objects(obj_path)

    # Determine wheel placement & ground lift (Z-up coordinates first)
    wheels_meta = car_info.get("wheels", [])
    ground_lift = 0.0
    if wheels_meta and not all_parts:
        min_tire_z = min(w["position"][2] - w["radius"] for w in wheels_meta)
        ground_lift = -min_tire_z

    # Group geometry primitives by (assembly_group, material_key)
    grouped_tris: Dict[str, Dict[Tuple[Optional[str], str], list]] = {
        "body": defaultdict(list),
        "front_wheel": defaultdict(list),
        "front_brake": defaultdict(list),
        "rear_brake": defaultdict(list),
    }

    for obj_name, mat_map in objects.items():
        inc, grp = _should_include_object(obj_name, all_parts)
        if not inc:
            continue
        shader = _classify_shader(obj_name)
        for mat_name, tris in mat_map.items():
            if not tris:
                continue
            grouped_tris[grp][(mat_name, shader)].extend(tris)

    gltf = {
        "asset": {
            "version": "2.0",
            "generator": "TailsLab + NFS-MW GLB Packer",
        },
        "scene": 0,
        "scenes": [{"name": car_name, "nodes": []}],
        "nodes": [],
        "meshes": [],
        "materials": [],
        "textures": [],
        "images": [],
        "samplers": [{"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497}],
        "buffers": [],
        "bufferViews": [],
        "accessors": [],
    }
    binary = bytearray()

    def add_buffer_view(raw_bytes: bytes, target: Optional[int] = None) -> int:
        _align4(binary)
        bv = {"buffer": 0, "byteOffset": len(binary), "byteLength": len(raw_bytes)}
        if target is not None:
            bv["target"] = target
        binary.extend(raw_bytes)
        gltf["bufferViews"].append(bv)
        return len(gltf["bufferViews"]) - 1

    texture_cache: Dict[str, int] = {}
    blank_textures: Dict[str, bool] = {}

    def get_texture_index(rel_path: str) -> Optional[int]:
        if rel_path in texture_cache:
            return texture_cache[rel_path]
        img_path = export_dir / rel_path
        if not img_path.exists():
            return None
        if _image_is_blank(img_path):
            blank_textures[rel_path] = True
            return None
        blank_textures[rel_path] = False
        raw = img_path.read_bytes()
        bv_idx = add_buffer_view(raw)
        img_idx = len(gltf["images"])
        gltf["images"].append({"bufferView": bv_idx, "mimeType": "image/png", "name": img_path.stem})
        tex_idx = len(gltf["textures"])
        gltf["textures"].append({"sampler": 0, "source": img_idx, "name": img_path.stem})
        texture_cache[rel_path] = tex_idx
        return tex_idx

    material_cache: Dict[Tuple[Optional[str], str], int] = {}

    def get_material_index(mat_name: Optional[str], shader: str) -> int:
        key = (mat_name, shader)
        if key in material_cache:
            return material_cache[key]
        mtl = mtl_mats.get(mat_name or "", {})
        rel_tex = mtl.get("map_Kd")
        alpha_mode = mtl.get("alpha_mode", "opaque")
        tex_idx = get_texture_index(rel_tex) if rel_tex else None

        pbr: dict = {"metallicFactor": 0.0, "roughnessFactor": 0.65}
        mat: dict = {
            "name": f"{mat_name or 'untextured'}__{shader}" if shader else (mat_name or "untextured"),
            "pbrMetallicRoughness": pbr,
            "doubleSided": True,
        }

        if shader == "CARSKIN":
            # TailsLab composites the default paint color directly into SKIN1.png (with gloss in alpha).
            # Only fall back to paint_rgb when SKIN1.png is blank/missing, otherwise glTF multiplies
            # baseColorTexture * baseColorFactor and double-darkens the paint.
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            else:
                pbr["baseColorFactor"] = [*paint_rgb, 1.0]
            pbr["metallicFactor"] = 0.72 if paint_is_metallic else 0.15
            pbr["roughnessFactor"] = 0.22 if paint_is_metallic else 0.28
        elif shader == "WINDSHIELD":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 0.52]
            else:
                pbr["baseColorFactor"] = [0.08, 0.11, 0.14, 0.52]
            pbr["metallicFactor"] = 0.1
            pbr["roughnessFactor"] = 0.08
            mat["alphaMode"] = "BLEND"
        elif shader == "WINDOWMASK":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 0.85]
            else:
                pbr["baseColorFactor"] = [0.02, 0.02, 0.02, 0.85]
            pbr["roughnessFactor"] = 0.35
            mat["alphaMode"] = "BLEND"
        elif shader in ("CHROME", "MAGSILVER"):
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            else:
                pbr["baseColorFactor"] = [0.85, 0.87, 0.90, 1.0]
            pbr["metallicFactor"] = 0.95
            pbr["roughnessFactor"] = 0.18
        elif shader in ("CARBONFIBER", "CARBONFIBER2"):
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["metallicFactor"] = 0.25
            pbr["roughnessFactor"] = 0.35
        elif shader == "RUBBER":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.88
        elif shader == "DULLPLASTIC":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.72
        elif shader == "BRAKELIGHT":
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
            else:
                pbr["baseColorFactor"] = [0.75, 0.04, 0.04, 1.0]
            pbr["metallicFactor"] = 0.05
            pbr["roughnessFactor"] = 0.15
        elif shader == "HEADLIGHTGLASS":
            # NFSMW's headlight glass texture is an all-black (0,0,0,221) tint mask; binding it as
            # glTF baseColorTexture makes the glass solid black. Render clear glossy glass instead.
            pbr["baseColorFactor"] = [0.92, 0.95, 1.0, 0.28]
            pbr["roughnessFactor"] = 0.06
            mat["alphaMode"] = "BLEND"
        else:
            if tex_idx is not None:
                pbr["baseColorTexture"] = {"index": tex_idx}
                has_trans = rel_tex and _image_has_transparency(export_dir / rel_tex)
                if alpha_mode == "blend" and has_trans:
                    mat["alphaMode"] = "BLEND"
                elif alpha_mode == "cutout" and has_trans:
                    mat["alphaMode"] = "MASK"
                    mat["alphaCutoff"] = 0.45
            else:
                kd = mtl.get("Kd", [0.55, 0.55, 0.58])
                pbr["baseColorFactor"] = [kd[0], kd[1], kd[2], 1.0]

        idx = len(gltf["materials"])
        gltf["materials"].append(mat)
        material_cache[key] = idx
        return idx

    def build_mesh(mesh_name: str, mat_tris: Dict[Tuple[Optional[str], str], list]) -> Optional[int]:
        primitives = []
        for (mat_name, shader), tris in mat_tris.items():
            if not tris:
                continue
            v_map: Dict[Tuple[int, int, int], int] = {}
            out_pos: List[Tuple[float, float, float]] = []
            out_nrm: List[Tuple[float, float, float]] = []
            out_uv: List[Tuple[float, float]] = []
            out_idx: List[int] = []
            has_uv = False
            has_nrm = False

            for tri in tris:
                for corner in tri:
                    gi = v_map.get(corner)
                    if gi is None:
                        vi, vti, vni = corner
                        p = _zup_to_yup(positions[vi])
                        out_pos.append(p)
                        if 0 <= vni < len(normals):
                            out_nrm.append(_normalize(_zup_to_yup(normals[vni])))
                            has_nrm = True
                        else:
                            out_nrm.append((0.0, 1.0, 0.0))
                        if 0 <= vti < len(uvs):
                            out_uv.append(uvs[vti])
                            has_uv = True
                        else:
                            out_uv.append((0.0, 0.0))
                        gi = len(out_pos) - 1
                        v_map[corner] = gi
                    out_idx.append(gi)

            if not out_pos or not out_idx:
                continue

            xs = [p[0] for p in out_pos]
            ys = [p[1] for p in out_pos]
            zs = [p[2] for p in out_pos]

            pos_bytes = b"".join(struct.pack("<3f", *p) for p in out_pos)
            pos_bv = add_buffer_view(pos_bytes, target=34962)
            pos_acc = len(gltf["accessors"])
            gltf["accessors"].append(
                {
                    "bufferView": pos_bv,
                    "componentType": 5126,
                    "count": len(out_pos),
                    "type": "VEC3",
                    "min": [min(xs), min(ys), min(zs)],
                    "max": [max(xs), max(ys), max(zs)],
                }
            )
            attrs = {"POSITION": pos_acc}

            if has_nrm:
                nrm_bytes = b"".join(struct.pack("<3f", *n) for n in out_nrm)
                nrm_bv = add_buffer_view(nrm_bytes, target=34962)
                nrm_acc = len(gltf["accessors"])
                gltf["accessors"].append(
                    {"bufferView": nrm_bv, "componentType": 5126, "count": len(out_nrm), "type": "VEC3"}
                )
                attrs["NORMAL"] = nrm_acc

            if has_uv:
                uv_bytes = b"".join(struct.pack("<2f", *t) for t in out_uv)
                uv_bv = add_buffer_view(uv_bytes, target=34962)
                uv_acc = len(gltf["accessors"])
                gltf["accessors"].append(
                    {"bufferView": uv_bv, "componentType": 5126, "count": len(out_uv), "type": "VEC2"}
                )
                attrs["TEXCOORD_0"] = uv_acc

            if len(out_pos) < 65536:
                idx_bytes = b"".join(struct.pack("<H", i) for i in out_idx)
                comp_type = 5123  # UNSIGNED_SHORT
            else:
                idx_bytes = b"".join(struct.pack("<I", i) for i in out_idx)
                comp_type = 5125  # UNSIGNED_INT
            idx_bv = add_buffer_view(idx_bytes, target=34963)
            idx_acc = len(gltf["accessors"])
            gltf["accessors"].append(
                {"bufferView": idx_bv, "componentType": comp_type, "count": len(out_idx), "type": "SCALAR"}
            )

            primitives.append(
                {
                    "attributes": attrs,
                    "indices": idx_acc,
                    "material": get_material_index(mat_name, shader),
                }
            )

        if not primitives:
            return None
        mesh_idx = len(gltf["meshes"])
        gltf["meshes"].append({"name": mesh_name, "primitives": primitives})
        return mesh_idx

    # Create root node lifted so tires rest cleanly on Y=0
    root_children = []

    body_mesh = build_mesh(f"{car_name}_BODY", grouped_tris["body"])
    if body_mesh is not None:
        node_idx = len(gltf["nodes"])
        gltf["nodes"].append({"name": f"{car_name}_BODY", "mesh": body_mesh})
        root_children.append(node_idx)

    if not all_parts and wheels_meta:
        wheel_mesh = build_mesh(f"{car_name}_WHEEL", grouped_tris["front_wheel"])
        fbrake_mesh = build_mesh(f"{car_name}_FRONT_BRAKE", grouped_tris["front_brake"])
        rbrake_mesh = build_mesh(f"{car_name}_REAR_BRAKE", grouped_tris["rear_brake"])

        # Measure raw wheel width (Y span in Z-up OBJ) for exact width scaling
        raw_wheel_w = 0.228
        raw_ys = []
        for tris in grouped_tris["front_wheel"].values():
            for tri in tris:
                for vi, _, _ in tri:
                    raw_ys.append(positions[vi][1])
        if raw_ys:
            raw_wheel_w = max(raw_ys) - min(raw_ys)

        # Measure raw wheel radius (X/Z span)
        raw_r = 0.330
        raw_rs = []
        for tris in grouped_tris["front_wheel"].values():
            for tri in tris:
                for vi, _, _ in tri:
                    p = positions[vi]
                    raw_rs.append(math.hypot(p[0], p[2]))
        if raw_rs:
            raw_r = max(raw_rs)

        labels = {0: "FL", 1: "FR", 2: "RR", 3: "RL"}
        for w in wheels_meta:
            idx = w["index"]
            pos_zup = w["position"]
            pos_yup = list(_zup_to_yup(tuple(pos_zup)))
            # Rotate 180 deg around Y (glTF up axis = original Z) for left side (+Y in Z-up -> -Z in Y-up)
            is_left = pos_zup[1] > 0
            rot = [0.0, 1.0, 0.0, 0.0] if is_left else [0.0, 0.0, 0.0, 1.0]
            sx = w["radius"] / raw_r if raw_r > 1e-4 else 1.0
            sz = w["width"] / raw_wheel_w if raw_wheel_w > 1e-4 else 1.0
            # Note: in glTF Y-up, wheel width axis is local Z (from original Y -> -Z)
            wname = labels.get(idx, f"W{idx}")
            if wheel_mesh is not None:
                ni = len(gltf["nodes"])
                gltf["nodes"].append(
                    {
                        "name": f"{car_name}_WHEEL_{wname}",
                        "mesh": wheel_mesh,
                        "translation": pos_yup,
                        "rotation": rot,
                        "scale": [sx, sx, sz],
                    }
                )
                root_children.append(ni)
            bmesh = fbrake_mesh if idx in (0, 1) else rbrake_mesh
            if bmesh is not None:
                # Place brake slightly inset inside the rim
                inward = -0.05 if is_left else 0.05
                bpos = list(_zup_to_yup((pos_zup[0], pos_zup[1] + inward, pos_zup[2])))
                bi = len(gltf["nodes"])
                gltf["nodes"].append(
                    {
                        "name": f"{car_name}_BRAKE_{wname}",
                        "mesh": bmesh,
                        "translation": bpos,
                        "rotation": rot,
                    }
                )
                root_children.append(bi)

    root_idx = len(gltf["nodes"])
    gltf["nodes"].append(
        {
            "name": car_name,
            "translation": [0.0, ground_lift, 0.0],
            "children": root_children,
        }
    )
    gltf["scenes"][0]["nodes"].append(root_idx)

    # Clean empty arrays not permitted in glTF 2.0
    if not gltf["images"]:
        del gltf["images"]
        del gltf["textures"]
        del gltf["samplers"]

    _align4(binary)
    gltf["buffers"].append({"byteLength": len(binary)})

    json_bytes = bytearray(json.dumps(gltf, separators=(",", ":")).encode("utf-8"))
    _align4(json_bytes, b" ")

    total_len = 12 + 8 + len(json_bytes) + 8 + len(binary)
    glb_path.parent.mkdir(parents=True, exist_ok=True)
    with glb_path.open("wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total_len))
        f.write(struct.pack("<I4s", len(json_bytes), b"JSON"))
        f.write(json_bytes)
        f.write(struct.pack("<I4s", len(binary), b"BIN\x00"))
        f.write(binary)

    n_prims = sum(len(m["primitives"]) for m in gltf["meshes"])
    n_tris = sum(
        gltf["accessors"][p["indices"]]["count"] // 3
        for m in gltf["meshes"]
        for p in m["primitives"]
    )
    n_verts = sum(
        gltf["accessors"][p["attributes"]["POSITION"]]["count"]
        for m in gltf["meshes"]
        for p in m["primitives"]
    )
    n_imgs = len(gltf.get("images", []))
    print(
        f"[GLB] {glb_path.name}: {total_len / (1024 * 1024):.2f} MB | "
        f"nodes={len(gltf['nodes'])} meshes={len(gltf['meshes'])} prims={n_prims} "
        f"verts={n_verts} tris={n_tris} embedded_pngs={n_imgs}"
    )


def main():
    parser = argparse.ArgumentParser(description="Convert NFSMW (2005) car GEOMETRY.BIN to OBJ/MTL/PNG and GLB")
    parser.add_argument("geometry_bin", type=pathlib.Path, help="Path to CARS/<CAR>/GEOMETRY.BIN")
    parser.add_argument("--out", type=pathlib.Path, required=True, help="Output directory")
    parser.add_argument("--all-parts", action="store_true", help="Include all LODs/damage/decal meshes in GLB")
    parser.add_argument("--skip-extract", action="store_true", help="Skip TailsLab extraction and repack GLB only")
    args = parser.parse_args()

    out_dir = args.out.resolve()
    if not args.skip_extract:
        run_tailslab_export(args.geometry_bin.resolve(), out_dir)
    car_name = args.geometry_bin.resolve().parent.name.upper()
    glb_name = f"{car_name}_all.glb" if args.all_parts else f"{car_name}.glb"
    _pack_obj_to_glb(out_dir, out_dir / glb_name, all_parts=args.all_parts)


if __name__ == "__main__":
    main()
