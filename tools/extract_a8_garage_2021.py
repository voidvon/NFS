#!/usr/bin/env python3
"""Extract the Asphalt 8 (2021) main-menu/garage 3D showroom environment into a WebGL2-friendly GLB + lightmaps.

Outputs:
  - assets/models/env/a8_garage_2021.glb        (combined showroom geometry aligned to Godot -Z car forward, with UV0 + UV1 + vertex colors)
  - assets/textures/env/a8_garage_2021_lm.png   (baked GI lightmap for main architecture, floor, podium, back wall)
  - assets/textures/env/a8_garage_2021_details_lm.png (baked GI lightmap for ceiling fixtures & structural props)
"""

import json
import struct
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import numpy as np
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT))
sys.path.insert(0, str(REPO_ROOT / "tools"))

from convert_a8_car import (  # noqa: E402
    A8_TO_SHOWCASE_MAT,
    DEFAULT_TOOLS_DIR,
    Zstd06,
    _quat_to_mat,
    _resolve_tool_paths,
)
from extract_a8_env_props import _env_stream_spec, decode_pvr_any_to_png  # noqa: E402

DEFAULT_MODELS_DIR = Path("/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/models")
DEFAULT_TEX_DIR = Path("/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures")
OUT_GLB = REPO_ROOT / "assets" / "models" / "env" / "a8_garage_2021.glb"
OUT_LM_MAIN = REPO_ROOT / "assets" / "textures" / "env" / "a8_garage_2021_lm.png"
OUT_LM_DETAILS = REPO_ROOT / "assets" / "textures" / "env" / "a8_garage_2021_details_lm.png"
OUT_FOG_BAND = REPO_ROOT / "assets" / "textures" / "env" / "a8_garage_fog_band.png"

# Rotate +90 deg around Y so +X (showcase car forward) maps to -Z (Godot car forward), matching GameState.instantiate_car_visual()
ROT_Y_90 = np.array(
    [
        [0.0, 0.0, 1.0],
        [0.0, 1.0, 0.0],
        [-1.0, 0.0, 0.0],
    ],
    dtype=np.float64,
)
A8_TO_GODOT_MAT = ROT_Y_90 @ A8_TO_SHOWCASE_MAT  # det = +1, preserves CCW winding

# Floor Y offset so gar_2021_floor (originally Y = -0.109) sits flush at Y = 0.000
FLOOR_Y_OFFSET = 0.109

# Selected gar_2021 parts (skipping gar_2021_podium, gar_2021_a8_logo*, fx_world_reflection)
PARTS: List[Tuple[str, str]] = [
    ("gar_2021_main.pig", "main"),
    ("gar_2021_floor.pig", "floor"),
    ("gar_2021_back_wall.pig", "back_wall"),
    ("gar_2021_details.pig", "details"),
    ("gar_2021_roadmarks.pig", "roadmarks"),
    ("gar_2021_water.pig", "water"),
    ("gar_2021_glow.pig", "glow"),
    ("gar_2021_glow_back_wall.pig", "glow_back"),
    ("gar_2021_background.pig", "background"),
    ("gar_2021_clouds.pig", "clouds"),
]


def patch_podium_lightmap(im: Image.Image) -> Image.Image:
    """Seamlessly remove the dark circular podium cutout & 4 spotlight dots from gar_2021_lm."""
    arr = np.array(im.convert("RGB"), dtype=np.float32)
    h, w = arr.shape[:2]
    # Center of world (0,0) on gar_2021_floor UV1 in a 1024x1024 lightmap is (346, 675)
    cx = 0.33818 * w
    cy = 0.65956 * h
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    dist = np.hypot(xx - cx, yy - cy)

    # Sample the clean surrounding floor annulus (r in 48..62 px scaled to texture width)
    scale = w / 1024.0
    r_inner = 48.0 * scale
    r_outer = 62.0 * scale
    annulus = (dist >= r_inner) & (dist <= r_outer)
    ring_col = np.median(arr[annulus], axis=0) if np.any(annulus) else np.array([118.0, 118.0, 118.0])

    # Soft natural overhead garage bay illumination pool replacing the black podium hole
    bay_center_col = np.clip(ring_col * 1.24, 0.0, 225.0)
    t_pool = np.clip(1.0 - (dist / (46.0 * scale)) ** 2, 0.0, 1.0)
    target = ring_col[None, None, :] + (bay_center_col - ring_col)[None, None, :] * (t_pool[:, :, None] ** 1.4)

    # Smooth feather mask covering podium circle (r <= 34px) + 4 spotlight dots (r ~ 39..43px)
    mask = np.clip((49.0 * scale - dist) / (11.0 * scale), 0.0, 1.0)
    mask = mask * mask * (3.0 - 2.0 * mask)
    patched = arr * (1.0 - mask[:, :, None]) + target * mask[:, :, None]
    return Image.fromarray(np.clip(patched, 0.0, 255.0).astype(np.uint8), "RGB")


def filter_triangles(
    pos: np.ndarray,
    nrm: np.ndarray,
    uv0: np.ndarray,
    uv1: Optional[np.ndarray],
    col: Optional[np.ndarray],
    indices: np.ndarray,
    keep_tri_fn,
) -> Optional[Tuple[np.ndarray, np.ndarray, np.ndarray, Optional[np.ndarray], Optional[np.ndarray], np.ndarray]]:
    tris = indices.reshape(-1, 3)
    kept = [t for t in tris if keep_tri_fn(pos[t])]
    if not kept:
        return None
    kept_arr = np.array(kept, dtype=np.uint32)
    used, inv = np.unique(kept_arr, return_inverse=True)
    new_pos = pos[used]
    new_nrm = nrm[used]
    new_uv0 = uv0[used]
    new_uv1 = uv1[used] if uv1 is not None else None
    new_col = col[used] if col is not None else None
    new_idx = inv.reshape(-1).astype(np.uint32)
    return new_pos, new_nrm, new_uv0, new_uv1, new_col, new_idx


def parse_pig_full(pig_path: Path, zstd: Zstd06) -> Tuple[List[dict], List[dict]]:
    pd = pig_path.read_bytes()

    def u16(o: int) -> int:
        return struct.unpack_from("<H", pd, o)[0]

    def i16(o: int) -> int:
        return struct.unpack_from("<h", pd, o)[0]

    def u32(o: int) -> int:
        return struct.unpack_from("<I", pd, o)[0]

    def i32(o: int) -> int:
        return struct.unpack_from("<i", pd, o)[0]

    def rstr(o: int) -> Tuple[int, str]:
        n = u16(o)
        return o + 2 + n, pd[o + 2 : o + 2 + n].decode("utf-8", "replace")

    pos = 0
    if u32(pos) != 0x64:
        raise RuntimeError(f"Bad PIG marker in {pig_path}")
    pos += 4
    node_count = u16(pos)
    pos += 2
    nodes: List[dict] = []
    for _ in range(node_count):
        pos += 4
        pos, name = rstr(pos)
        pos += 1
        parent = i16(pos)
        pos += 2
        t = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float64)
        pos += 12
        q = np.array(struct.unpack_from("<4f", pd, pos), dtype=np.float64)
        pos += 16
        s = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float64)
        pos += 12
        pos += 6
        nodes.append({"name": name, "parent": parent, "t": t, "q": q, "s": s})

    for i in range(len(nodes)):
        m = np.eye(4, dtype=np.float64)
        cur = i
        while cur >= 0:
            nd = nodes[cur]
            lm = np.eye(4, dtype=np.float64)
            lm[:3, :3] = _quat_to_mat(nd["q"]) @ np.diag(nd["s"])
            lm[:3, 3] = nd["t"]
            m = lm @ m
            cur = nd["parent"]
        nodes[i]["world"] = m

    pos += 1
    obj_count = u16(pos)
    pos += 2
    objects: List[dict] = []
    for _ in range(obj_count):
        pos += 4
        nid = i32(pos)
        pos += 4
        lod_count = u16(pos)
        pos += 2
        lods: List[Tuple[int, List[dict]]] = []
        for _ in range(lod_count):
            lod_num = pd[pos]
            pos += 5
            edata = i16(pos)
            pos += 2
            bbox = struct.unpack_from("<6f", pd, pos)
            pos += 24
            mesh_count = u16(pos)
            pos += 2
            meshes: List[dict] = []
            for _ in range(mesh_count):
                pos += 4
                bf = u32(pos)
                pos += 4
                fvf = u32(pos)
                pos += 16
                if bf & 1:
                    mp = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float32)
                    pos += 12
                    ms = np.array(struct.unpack_from("<3f", pd, pos), dtype=np.float32)
                    pos += 12
                else:
                    mp = np.zeros(3, dtype=np.float32)
                    ms = np.ones(3, dtype=np.float32)
                vc = u16(pos)
                pos += 2
                ic = i32(pos)
                pos += 4
                pos, mat_name = rstr(pos)
                tc = i16(pos)
                pos += 2
                texs: List[str] = []
                for _ in range(tc):
                    pos, tn = rstr(pos)
                    texs.append(tn)
                found = pd.find(b"\x26\xb5\x2f\xfd", pos, pos + 128)
                if found == -1:
                    raise RuntimeError(f"Expected zstd v0.6 stream in {pig_path}")
                pos = found - 8
                csz, usz = struct.unpack_from("<ii", pd, pos)
                pos += 8
                gb = zstd.decompress(pd[pos : pos + csz], usz)
                pos += csz
                for _ in range(edata):
                    _s1, _s2, esz = struct.unpack_from("<hhi", pd, pos)
                    pos += 8
                    if esz == 0:
                        pos += 1
                        ecsz, _eusz = struct.unpack_from("<ii", pd, pos)
                        pos += 8 + ecsz
                    else:
                        pos += esz

                specs = _env_stream_spec(fvf, bf)
                off = 0
                verts = norms = uv0 = uv1 = col = None
                for snm, st, packed in specs:
                    if snm == "pos":
                        if packed:
                            pr = (
                                np.frombuffer(gb, "<i2", vc * 4, off)
                                .reshape(vc, 4)[:, :3]
                                .astype(np.float32)
                            )
                            verts = mp + (pr / 32767.0) * ms
                        else:
                            verts = np.frombuffer(gb, "<f4", vc * 3, off).reshape(vc, 3).copy()
                    elif snm == "nrm":
                        nr = (
                            np.frombuffer(gb, np.int8, vc * 4, off)
                            .reshape(vc, 4)[:, :3]
                            .astype(np.float32)
                        )
                        norms = nr / 127.0
                        lens = np.linalg.norm(norms, axis=1, keepdims=True)
                        norms = np.where(lens > 1e-6, norms / lens, np.array([0, 0, 1], np.float32))
                    elif snm == "uv0":
                        if packed:
                            uv0 = (
                                np.frombuffer(gb, "<i2", vc * 2, off)
                                .reshape(vc, 2)
                                .astype(np.float32)
                                / 32767.0
                            )
                        else:
                            uv0 = np.frombuffer(gb, "<f4", vc * 2, off).reshape(vc, 2).copy()
                    elif snm == "uv1":
                        if packed:
                            uv1 = (
                                np.frombuffer(gb, "<i2", vc * 2, off)
                                .reshape(vc, 2)
                                .astype(np.float32)
                                / 32767.0
                            )
                        else:
                            uv1 = np.frombuffer(gb, "<f4", vc * 2, off).reshape(vc, 2).copy()
                    elif snm == "col":
                        col = (
                            np.frombuffer(gb, np.uint8, vc * 4, off)
                            .reshape(vc, 4)
                            .astype(np.float32)
                            / 255.0
                        )
                    off += st * vc

                ib_delta = np.frombuffer(gb, "<i2", ic, len(gb) - ic * 2)
                indices = (np.cumsum(ib_delta, dtype=np.int64) & 0xFFFF).astype(np.uint32)
                meshes.append(
                    {
                        "material": mat_name,
                        "textures": texs,
                        "verts": verts,
                        "norms": norms,
                        "uv0": uv0,
                        "uv1": uv1,
                        "col": col,
                        "indices": indices,
                    }
                )
            lods.append((lod_num, meshes))
        objects.append({"node_id": nid, "name": nodes[nid]["name"], "lods": lods})
    return nodes, objects


def compute_smooth_normals(pos: np.ndarray, indices: np.ndarray) -> np.ndarray:
    tris = indices.reshape(-1, 3)
    v0 = pos[tris[:, 0]]
    v1 = pos[tris[:, 1]]
    v2 = pos[tris[:, 2]]
    fn = np.cross(v1 - v0, v2 - v0)
    nrm = np.zeros_like(pos, dtype=np.float64)
    np.add.at(nrm, tris[:, 0], fn)
    np.add.at(nrm, tris[:, 1], fn)
    np.add.at(nrm, tris[:, 2], fn)
    lens = np.linalg.norm(nrm, axis=1, keepdims=True)
    nrm = np.where(lens > 1e-8, nrm / np.maximum(lens, 1e-8), np.array([0.0, 1.0, 0.0]))
    return nrm.astype(np.float32)


def encode_image_bytes(
    src_png: Path,
    max_px: int,
    has_alpha: bool = False,
    black_to_alpha: bool = False,
    erase_a8_logo: bool = False,
    jpeg_quality: int = 86,
) -> Tuple[bytes, str]:
    im = Image.open(src_png).convert("RGBA")
    if erase_a8_logo:
        # Remove the "ASPHALT 8" text in the top-left corner of gar_2021_glows_df (u<0.42, v<0.15)
        arr = np.array(im)
        h, w = arr.shape[:2]
        arr[: int(h * 0.15), : int(w * 0.45), :3] = 0
        im = Image.fromarray(arr, "RGBA")
    if max(im.size) > max_px:
        scale = max_px / float(max(im.size))
        nw = max(4, int(round(im.width * scale)))
        nh = max(4, int(round(im.height * scale)))
        im = im.resize((nw, nh), Image.LANCZOS)

    if black_to_alpha:
        arr = np.array(im, dtype=np.float32)
        lum = np.max(arr[:, :, :3], axis=2)
        alpha = np.clip(lum, 0.0, 255.0)
        out = np.zeros_like(arr, dtype=np.uint8)
        out[:, :, :3] = np.clip(arr[:, :, :3], 0, 255).astype(np.uint8)
        out[:, :, 3] = alpha.astype(np.uint8)
        im = Image.fromarray(out, "RGBA")
        has_alpha = True

    import io
    buf = io.BytesIO()
    if has_alpha:
        im.save(buf, format="PNG", optimize=True)
        return buf.getvalue(), "image/png"
    else:
        im.convert("RGB").save(buf, format="JPEG", quality=jpeg_quality, optimize=True)
        return buf.getvalue(), "image/jpeg"


def build_glb(
    primitives_by_group: Dict[str, List[dict]],
    mat_specs: Dict[str, dict],
    tex_bytes_map: Dict[str, Tuple[bytes, str]],
    out_path: Path,
) -> None:
    bin_chunks: List[bytes] = []
    bin_len = 0

    def append_bin(data: bytes) -> Tuple[int, int]:
        nonlocal bin_len
        pad = (4 - (bin_len % 4)) % 4
        if pad:
            bin_chunks.append(b"\x00" * pad)
            bin_len += pad
        off = bin_len
        bin_chunks.append(data)
        bin_len += len(data)
        return off, len(data)

    buffer_views: List[dict] = []
    accessors: List[dict] = []
    images: List[dict] = []
    textures: List[dict] = []
    materials: List[dict] = []
    meshes: List[dict] = []
    nodes: List[dict] = []

    def add_bv(data: bytes, target: Optional[int] = None) -> int:
        off, ln = append_bin(data)
        bv = {"buffer": 0, "byteOffset": off, "byteLength": ln}
        if target is not None:
            bv["target"] = target
        buffer_views.append(bv)
        return len(buffer_views) - 1

    def add_acc(arr: np.ndarray, comp_type: int, acc_type: str, target: int, minmax: bool = False) -> int:
        bv_idx = add_bv(arr.tobytes(), target=target)
        acc = {
            "bufferView": bv_idx,
            "componentType": comp_type,
            "count": int(arr.shape[0]),
            "type": acc_type,
        }
        if minmax:
            acc["min"] = [float(x) for x in arr.min(axis=0)]
            acc["max"] = [float(x) for x in arr.max(axis=0)]
        accessors.append(acc)
        return len(accessors) - 1

    # Samplers: 0 = REPEAT, 1 = CLAMP_TO_EDGE
    samplers = [
        {"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497},
        {"magFilter": 9729, "minFilter": 9987, "wrapS": 33071, "wrapT": 33071},
    ]

    tex_idx_map: Dict[Tuple[str, int], int] = {}

    def get_tex_idx(tex_key: str, sampler_idx: int = 0) -> Optional[int]:
        if not tex_key or tex_key not in tex_bytes_map:
            return None
        k = (tex_key, sampler_idx)
        if k in tex_idx_map:
            return tex_idx_map[k]
        raw, mime = tex_bytes_map[tex_key]
        bv_idx = add_bv(raw)
        img_idx = len(images)
        images.append({"bufferView": bv_idx, "mimeType": mime, "name": tex_key})
        t_idx = len(textures)
        textures.append({"sampler": sampler_idx, "source": img_idx})
        tex_idx_map[k] = t_idx
        return t_idx

    mat_idx_map: Dict[str, int] = {}
    for mkey, spec in mat_specs.items():
        pbr: dict = {
            "baseColorFactor": spec.get("base_color", [1.0, 1.0, 1.0, 1.0]),
            "metallicFactor": spec.get("metallic", 0.0),
            "roughnessFactor": spec.get("roughness", 0.72),
        }
        tkey = spec.get("tex", "")
        sampler = 1 if spec.get("clamp", False) else 0
        tidx = get_tex_idx(tkey, sampler)
        if tidx is not None:
            pbr["baseColorTexture"] = {"index": tidx, "texCoord": 0}
        mdef: dict = {
            "name": mkey,
            "pbrMetallicRoughness": pbr,
            "doubleSided": spec.get("double_sided", False),
        }
        if spec.get("alpha_mode"):
            mdef["alphaMode"] = spec["alpha_mode"]
        if spec.get("emissive_tex"):
            etidx = get_tex_idx(spec["emissive_tex"], sampler)
            if etidx is not None:
                mdef["emissiveTexture"] = {"index": etidx, "texCoord": 0}
                mdef["emissiveFactor"] = spec.get("emissive_factor", [1.0, 1.0, 1.0])
        mat_idx_map[mkey] = len(materials)
        materials.append(mdef)

    for grp_name, prims in primitives_by_group.items():
        if not prims:
            continue
        gltf_prims = []
        for p in prims:
            attrs = {
                "POSITION": add_acc(p["pos"].astype(np.float32), 5126, "VEC3", 34962, minmax=True),
                "NORMAL": add_acc(p["nrm"].astype(np.float32), 5126, "VEC3", 34962),
                "TEXCOORD_0": add_acc(p["uv0"].astype(np.float32), 5126, "VEC2", 34962),
            }
            if p.get("uv1") is not None:
                attrs["TEXCOORD_1"] = add_acc(p["uv1"].astype(np.float32), 5126, "VEC2", 34962)
            if p.get("col") is not None:
                attrs["COLOR_0"] = add_acc(p["col"].astype(np.float32), 5126, "VEC4", 34962)
            idx_arr = p["indices"].astype(np.uint32)
            idx_acc = add_acc(idx_arr, 5125, "SCALAR", 34963)
            gltf_prims.append(
                {
                    "attributes": attrs,
                    "indices": idx_acc,
                    "material": mat_idx_map[p["mat_key"]],
                }
            )
        mesh_idx = len(meshes)
        meshes.append({"name": grp_name, "primitives": gltf_prims})
        nodes.append({"name": grp_name, "mesh": mesh_idx})

    # Pad final binary chunk to 4-byte alignment
    pad = (4 - (bin_len % 4)) % 4
    if pad:
        bin_chunks.append(b"\x00" * pad)
        bin_len += pad
    bin_blob = b"".join(bin_chunks)

    gltf = {
        "asset": {"version": "2.0", "generator": "extract_a8_garage_2021.py"},
        "scene": 0,
        "scenes": [{"name": "A8_Garage_2021", "nodes": list(range(len(nodes)))}],
        "nodes": nodes,
        "meshes": meshes,
        "materials": materials,
        "textures": textures,
        "images": images,
        "samplers": samplers,
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": bin_len}],
    }
    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    jpad = (4 - (len(json_bytes) % 4)) % 4
    if jpad:
        json_bytes += b" " * jpad

    total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_blob)
    header = struct.pack("<III", 0x46546C67, 2, total_len)
    chunk0 = struct.pack("<II", len(json_bytes), 0x4E4F534A) + json_bytes
    chunk1 = struct.pack("<II", len(bin_blob), 0x004E4942) + bin_blob
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(header + chunk0 + chunk1)
    print(f"Wrote {out_path} ({total_len / (1024*1024):.2f} MB), nodes={len(nodes)}, mats={len(materials)}")


def main() -> None:
    zstd_lib, astcenc = _resolve_tool_paths(DEFAULT_TOOLS_DIR)
    zstd = Zstd06(zstd_lib)
    tmap = {p.name.lower(): p for p in DEFAULT_TEX_DIR.glob("*.tga")}

    with tempfile.TemporaryDirectory(prefix="a8_gar2021_") as td:
        tmp = Path(td)

        def decode_tex(name: str) -> Optional[Path]:
            if not name:
                return None
            src = tmap.get(name.lower())
            if src is None:
                print(f"  [WARN] missing texture: {name}")
                return None
            out = tmp / (src.stem.lower() + ".png")
            return decode_pvr_any_to_png(src, out, zstd, astcenc)

        # 1. Export the two baked GI lightmaps to assets/textures/env/
        lm_main_png = decode_tex("gar_2021_lm.tga")
        if lm_main_png:
            OUT_LM_MAIN.parent.mkdir(parents=True, exist_ok=True)
            im = patch_podium_lightmap(Image.open(lm_main_png))
            im.save(OUT_LM_MAIN, format="PNG", optimize=True)
            print(f"Wrote lightmap {OUT_LM_MAIN} ({OUT_LM_MAIN.stat().st_size // 1024} KB)")

        lm_det_png = decode_tex("gar_2021_details_lm.tga")
        if lm_det_png:
            im = Image.open(lm_det_png).convert("RGB")
            im.save(OUT_LM_DETAILS, format="PNG", optimize=True)
            print(f"Wrote lightmap {OUT_LM_DETAILS} ({OUT_LM_DETAILS.stat().st_size // 1024} KB)")

        # 1b. Export authentic Asphalt 8 garage ground-fog ribbon texture
        fog_png = decode_tex("fx_special_fog.tga")
        if fog_png:
            im = Image.open(fog_png).convert("RGB")
            # Crop the wispy rising mist band (top half y=64..240) + dense ground mist band (y=320..512)
            # into a clean 512x256 seamless-X ground mist texture (white RGB + smooth luminance alpha)
            arr_full = np.array(im, dtype=np.float32)
            top_band = arr_full[64:224, :, :]
            bot_band = arr_full[336:512, :, :]
            top_rs = np.array(
                Image.fromarray(top_band.astype(np.uint8)).resize((512, 256), Image.LANCZOS),
                dtype=np.float32,
            )
            bot_rs = np.array(
                Image.fromarray(bot_band.astype(np.uint8)).resize((512, 256), Image.LANCZOS),
                dtype=np.float32,
            )
            lum = np.clip(np.max(top_rs, axis=2) * 0.62 + np.max(bot_rs, axis=2) * 0.58, 0.0, 255.0)
            # Smooth vertical edge feather so top & bottom edges fade to zero cleanly
            h, w = lum.shape
            vy = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
            top_fade = np.clip(vy / 0.22, 0.0, 1.0)
            bot_fade = np.clip((1.0 - vy) / 0.14, 0.0, 1.0)
            alpha = np.clip(lum * top_fade * bot_fade, 0.0, 255.0)
            out = np.zeros((h, w, 4), dtype=np.uint8)
            out[:, :, :3] = 255
            out[:, :, 3] = alpha.astype(np.uint8)
            Image.fromarray(out, "RGBA").save(OUT_FOG_BAND, format="PNG", optimize=True)
            print(f"Wrote fog band {OUT_FOG_BAND} ({OUT_FOG_BAND.stat().st_size // 1024} KB)")

        # 2. Parse all gar_2021 PIG files and collect primitives
        primitives_by_group: Dict[str, List[dict]] = {}
        mat_specs: Dict[str, dict] = {}
        tex_bytes_map: Dict[str, Tuple[bytes, str]] = {}

        def ensure_tex(
            tex_file: str,
            max_px: int = 1024,
            has_alpha: bool = False,
            black_to_alpha: bool = False,
            erase_a8_logo: bool = False,
        ) -> str:
            if not tex_file:
                return ""
            key = f"{tex_file.lower()}_{'ba' if black_to_alpha else ('a' if has_alpha else 'rgb')}"
            if key in tex_bytes_map:
                return key
            png = decode_tex(tex_file)
            if png is None:
                return ""
            raw, mime = encode_image_bytes(
                png,
                max_px=max_px,
                has_alpha=has_alpha,
                black_to_alpha=black_to_alpha,
                erase_a8_logo=erase_a8_logo,
            )
            tex_bytes_map[key] = (raw, mime)
            return key

        for pig_name, grp in PARTS:
            pig_path = DEFAULT_MODELS_DIR / pig_name
            nodes, objs = parse_pig_full(pig_path, zstd)
            grp_prims: List[dict] = []
            for o in objs:
                if not o["lods"]:
                    continue
                wm = nodes[o["node_id"]]["world"]
                rot_m = wm[:3, :3]
                nrm_m = np.linalg.inv(rot_m).T if abs(np.linalg.det(rot_m)) > 1e-8 else np.eye(3)
                for m in o["lods"][0][1]:
                    raw_mat = m["material"]
                    # Skip Asphalt 8 branding billboard & circular podium rim glow
                    if raw_mat.lower() in ("asphalt8", "glow_softlight1"):
                        continue
                    verts = m["verts"]
                    if verts is None or len(verts) == 0:
                        continue
                    vh = np.hstack([verts, np.ones((len(verts), 1), dtype=np.float64)])
                    wv = (wm @ vh.T).T[:, :3]
                    pos_g = (A8_TO_GODOT_MAT @ wv.T).T.astype(np.float32)
                    # Lift garage so flat concrete floor sits at exact Y = 0.000
                    pos_g[:, 1] += FLOOR_Y_OFFSET

                    if m["norms"] is not None:
                        wn = (nrm_m @ m["norms"].T).T
                        gn = (A8_TO_GODOT_MAT @ wn.T).T
                        lens = np.linalg.norm(gn, axis=1, keepdims=True)
                        nrm_g = np.where(lens > 1e-6, gn / np.maximum(lens, 1e-6), np.array([0, 1, 0])).astype(np.float32)
                    else:
                        nrm_g = compute_smooth_normals(pos_g, m["indices"])

                    uv0 = m["uv0"] if m["uv0"] is not None else np.zeros((len(pos_g), 2), dtype=np.float32)
                    uv1 = m["uv1"]
                    col = m["col"]
                    idx_g = m["indices"]

                    # Strip podium-ring brackets & 4 podium spotlights from details
                    if grp == "details":
                        def _keep_detail(tri_pts: np.ndarray) -> bool:
                            c = tri_pts.mean(axis=0)
                            r = float(np.hypot(c[0], c[2]))
                            # Podium rim brackets (r~3.2, y<0.25) and 4 podium spotlights (r~4.0, y<0.45)
                            if c[1] < 0.45 and 2.85 <= r <= 4.35:
                                return False
                            return True

                        filtered = filter_triangles(pos_g, nrm_g, uv0, uv1, col, idx_g, _keep_detail)
                        if filtered is None:
                            continue
                        pos_g, nrm_g, uv0, uv1, col, idx_g = filtered

                    # Strip podium-ring glows & floor spotlight spills near the removed podium
                    if grp == "glow" and raw_mat in ("blue_glow", "ies_glows2", "glows_floor_nfade"):
                        def _keep_glow(tri_pts: np.ndarray) -> bool:
                            c = tri_pts.mean(axis=0)
                            r = float(np.hypot(c[0], c[2]))
                            if c[1] < 1.35 and r < 4.55:
                                return False
                            return True

                        filtered = filter_triangles(pos_g, nrm_g, uv0, uv1, col, idx_g, _keep_glow)
                        if filtered is None:
                            continue
                        pos_g, nrm_g, uv0, uv1, col, idx_g = filtered

                    tex0 = m["textures"][0] if len(m["textures"]) > 0 else ""
                    lm_tex = m["textures"][11] if len(m["textures"]) > 11 else ""

                    # Classify material cleanly so Godot ShowroomStage can bind LM / Glow / Water shaders
                    if grp in ("glow", "glow_back"):
                        mkey = f"glow_{raw_mat}"
                        if mkey not in mat_specs:
                            tkey = ensure_tex(
                                tex0,
                                max_px=512,
                                black_to_alpha=True,
                                erase_a8_logo=("gar_2021_glows" in tex0.lower()),
                            )
                            mat_specs[mkey] = {
                                "tex": tkey,
                                "emissive_tex": tkey,
                                "emissive_factor": [1.0, 1.0, 1.0],
                                "alpha_mode": "BLEND",
                                "double_sided": True,
                                "roughness": 1.0,
                            }
                    elif grp == "background":
                        mkey = f"bg_{raw_mat}"
                        if mkey not in mat_specs:
                            tkey = ensure_tex(tex0, max_px=1024, has_alpha=True)
                            mat_specs[mkey] = {
                                "tex": tkey,
                                "alpha_mode": "BLEND",
                                "double_sided": True,
                                "clamp": True,
                                "roughness": 1.0,
                            }
                    elif grp == "clouds":
                        mkey = f"cloud_{raw_mat}"
                        if mkey not in mat_specs:
                            is_mist = "mist" in raw_mat.lower() or "fog" in tex0.lower()
                            tkey = ensure_tex(tex0, max_px=512, has_alpha=(not is_mist), black_to_alpha=is_mist)
                            mat_specs[mkey] = {
                                "tex": tkey,
                                "alpha_mode": "BLEND",
                                "double_sided": True,
                                "roughness": 1.0,
                            }
                    elif grp == "water":
                        mkey = f"water_{raw_mat}"
                        if mkey not in mat_specs:
                            tkey = ensure_tex(tex0, max_px=512, has_alpha=True)
                            mat_specs[mkey] = {
                                "tex": tkey,
                                "alpha_mode": "BLEND",
                                "double_sided": False,
                                "roughness": 0.08,
                                "metallic": 0.15,
                            }
                    elif raw_mat == "roadmarks_decals":
                        mkey = "decal_roadmarks"
                        if mkey not in mat_specs:
                            tkey = ensure_tex(tex0, max_px=512, has_alpha=True)
                            mat_specs[mkey] = {
                                "tex": tkey,
                                "alpha_mode": "BLEND",
                                "double_sided": False,
                                "roughness": 0.65,
                            }
                    else:
                        # Architectural lightmapped surfaces (main / floor / back_wall / podium / details)
                        is_det = "details" in lm_tex.lower() or grp == "details"
                        prefix = "lmdet_" if is_det else "lm_"
                        mkey = f"{prefix}{raw_mat}"
                        if mkey not in mat_specs:
                            tkey = ensure_tex(tex0, max_px=1024, has_alpha=False)
                            rough = 0.24 if "marble" in raw_mat else (0.36 if "metal" in raw_mat else 0.72)
                            metal = 0.65 if "metal" in raw_mat else (0.06 if "marble" in raw_mat else 0.02)
                            mat_specs[mkey] = {
                                "tex": tkey,
                                "roughness": rough,
                                "metallic": metal,
                                "double_sided": False,
                            }

                    grp_prims.append(
                        {
                            "pos": pos_g,
                            "nrm": nrm_g,
                            "uv0": uv0,
                            "uv1": uv1,
                            "col": col,
                            "indices": idx_g,
                            "mat_key": mkey,
                        }
                    )
            primitives_by_group[grp] = grp_prims

        build_glb(primitives_by_group, mat_specs, tex_bytes_map, OUT_GLB)


if __name__ == "__main__":
    main()
