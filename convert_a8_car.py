#!/usr/bin/env python3
"""Convert Gameloft Asphalt 8 (.pig + zstdjetc ASTC .tga) vehicle models to glTF 2.0 (.glb)."""

import argparse
import ctypes
import json
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import numpy as np
from PIL import Image

DEFAULT_TOOLS_DIR = Path(__file__).resolve().parent / "tools" / "a8"

# Pure right-handed rotation (det = +1) mapping Asphalt 8 coords
# (+X left, -Y front, +Z up) -> NFS:MW / Godot showcase coords (+X front, +Y up, -Z left).
A8_TO_SHOWCASE_MAT = np.array(
    [
        [0.0, -1.0, 0.0],
        [0.0, 0.0, 1.0],
        [-1.0, 0.0, 0.0],
    ],
    dtype=np.float32,
)

SKIP_NODE_NAMES = {"car_shadow"}


class Zstd06:
    def __init__(self, dylib_path: Path):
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


def decode_pvr_astc_to_png(
    tga_path: Path,
    out_png: Path,
    zstd: Zstd06,
    astcenc_bin: Path,
    srgb: bool = True,
) -> Path:
    data = tga_path.read_bytes()
    ver, _flags, pfmt, _cs, _ct, h, w, _d, _nsurf, _nface, _nmaps, meta_sz = (
        struct.unpack("<IIQIIIIIIIII", data[:52])
    )
    if ver != 0x03525650:
        raise RuntimeError(f"Unsupported texture header in {tga_path}: {ver:#x}")
    meta = data[52 : 52 + meta_sz]
    tag = meta[:8]
    if tag != b"zstdjetc":
        raise RuntimeError(f"Unsupported PVR metadata tag in {tga_path}: {tag!r}")
    off, csz, usz = struct.unpack_from("<III", meta, 12)
    pay = data[52 + meta_sz + off : 52 + meta_sz + off + csz]
    raw = zstd.decompress(pay, usz)

    block_map = {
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
    if pfmt not in block_map:
        raise RuntimeError(f"Unsupported ASTC pixel format {pfmt} in {tga_path}")
    bw, bh = block_map[pfmt]
    expected = ((w + bw - 1) // bw) * ((h + bh - 1) // bh) * 16
    if len(raw) != expected:
        raise RuntimeError(f"ASTC size mismatch in {tga_path}: {len(raw)} != {expected}")

    astc_hdr = (
        struct.pack("<IBBB", 0x5CA1AB13, bw, bh, 1)
        + w.to_bytes(3, "little")
        + h.to_bytes(3, "little")
        + (1).to_bytes(3, "little")
    )
    with tempfile.NamedTemporaryFile(suffix=".astc", delete=False) as tf:
        tf.write(astc_hdr + raw)
        astc_path = Path(tf.name)
    try:
        mode = "-ds" if srgb else "-dl"
        res = subprocess.run(
            [str(astcenc_bin), mode, str(astc_path), str(out_png)],
            capture_output=True,
            text=True,
        )
        if res.returncode != 0:
            raise RuntimeError(f"astcenc failed on {tga_path}: {res.stderr}")
    finally:
        astc_path.unlink(missing_ok=True)
    return out_png


def make_glow_alpha_png(src_png: Path, dst_png: Path) -> Path:
    """Convert black-backed emissive glow atlas into straight-alpha PNG."""
    img = Image.open(src_png).convert("RGB")
    arr = np.asarray(img, dtype=np.uint8)
    alpha = arr.max(axis=2)
    # Boost edge alpha slightly so faint LED strips remain legible without black box.
    alpha_f = np.clip((alpha.astype(np.float32) - 4.0) / 251.0 * 1.15, 0.0, 1.0)
    alpha_u8 = (alpha_f * 255.0).astype(np.uint8)
    rgba = np.dstack([arr, alpha_u8])
    Image.fromarray(rgba).save(dst_png)
    return dst_png


def _quat_to_mat(q: np.ndarray) -> np.ndarray:
    x, y, z, w = q
    return np.array(
        [
            [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
        ],
        dtype=np.float64,
    )


def _stream_spec(fvf: int, bf: int) -> List[Tuple[str, int, bool]]:
    specs: List[Tuple[str, int, bool]] = []
    if fvf & 1:
        specs.append(("pos", 8 if (bf & 0x020) else 12, bool(bf & 0x020)))
    if fvf & 2:
        specs.append(("nrm", 4, True))
    if fvf & 4:
        specs.append(("tan", 4, True))
    if fvf & 8:
        specs.append(("b8", 4, True))
    if fvf & 16:
        specs.append(("b16", 4, True))
    if fvf & 32:
        specs.append(("b32", 4, True))
    if fvf & 64:
        specs.append(("col", 4, True))
    if fvf & 128:
        specs.append(("uv0", 4 if (bf & 0x040) else 8, bool(bf & 0x040)))
    if fvf & 256:
        specs.append(("uv1", 4 if (bf & 0x080) else 8, bool(bf & 0x080)))
    if fvf & 512:
        specs.append(("b512", 4 if (bf & 0x100) else 8, bool(bf & 0x100)))
    if fvf & 1024:
        specs.append(("b1024", 4 if (bf & 0x200) else 8, bool(bf & 0x200)))
    return specs


def parse_pig(pig_path: Path, zstd: Zstd06) -> Tuple[List[dict], List[dict]]:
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
        raise RuntimeError(f"Bad PIG marker in {pig_path}: {u32(pos):#x}")
    pos += 4
    node_count = u16(pos)
    pos += 2
    nodes: List[dict] = []
    for _ in range(node_count):
        pos += 4
        pos, name = rstr(pos)
        _nb = pd[pos]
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

    def world_mat(nid: int) -> np.ndarray:
        m = np.eye(4, dtype=np.float64)
        cur = nid
        while cur >= 0:
            nd = nodes[cur]
            lm = np.eye(4, dtype=np.float64)
            lm[:3, :3] = _quat_to_mat(nd["q"]) @ np.diag(nd["s"])
            lm[:3, 3] = nd["t"]
            m = lm @ m
            cur = nd["parent"]
        return m

    for i, nd in enumerate(nodes):
        nd["world"] = world_mat(i)

    pos += 1  # abyte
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
            pos += 1
            pos += 4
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
                pos += 4
                pos += 12  # mpivot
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

                found = pd.find(b"\x26\xb5\x2f\xfd", pos, pos + 40)
                if found == -1:
                    raise RuntimeError(f"Expected zstd v0.6 stream near {pos:#x}")
                pos = found - 8
                csz, usz = struct.unpack_from("<ii", pd, pos)
                pos += 8
                gb = zstd.decompress(pd[pos : pos + csz], usz)
                pos += csz

                for _ in range(edata):
                    _s1, _s2, esz = struct.unpack_from("<hhi", pd, pos)
                    pos += 8
                    if esz == 0:
                        _ect = pd[pos]
                        pos += 1
                        ecsz, _eusz = struct.unpack_from("<ii", pd, pos)
                        pos += 8 + ecsz
                    else:
                        pos += esz

                specs = _stream_spec(fvf, bf)
                exp_vb = sum(st * vc for _, st, _ in specs)
                act_vb = len(gb) - ic * 2
                if exp_vb != act_vb:
                    raise RuntimeError(
                        f"VB size mismatch in {nodes[nid]['name']}/{mat_name}: "
                        f"actual={act_vb} expected={exp_vb} (bf={bf:#x} fvf={fvf:#x})"
                    )
                off = 0
                verts = None
                norms = None
                uv0 = None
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
                            verts = (
                                np.frombuffer(gb, "<f4", vc * 3, off)
                                .reshape(vc, 3)
                                .copy()
                            )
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
                            uv0 = (
                                np.frombuffer(gb, "<f4", vc * 2, off)
                                .reshape(vc, 2)
                                .copy()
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
                        "indices": indices,
                        "bbox": bbox,
                    }
                )
            lods.append((lod_num, meshes))
        objects.append({"node_id": nid, "name": nodes[nid]["name"], "lods": lods})

    return nodes, objects


def filter_light_flares(
    verts: np.ndarray, indices: np.ndarray, max_front_y: float = -2.45
) -> np.ndarray:
    """Remove detached headlight beam-flare billboard quads floating ahead of the bumper."""
    tris = indices.reshape(-1, 3)
    tri_y = verts[tris, 1]
    keep = np.all(tri_y >= max_front_y, axis=1)
    return tris[keep].reshape(-1).astype(np.uint32)


def compact_mesh(
    verts: np.ndarray,
    norms: Optional[np.ndarray],
    uv0: Optional[np.ndarray],
    indices: np.ndarray,
) -> Tuple[np.ndarray, Optional[np.ndarray], Optional[np.ndarray], np.ndarray]:
    used, inv = np.unique(indices, return_inverse=True)
    return (
        verts[used].astype(np.float32),
        norms[used].astype(np.float32) if norms is not None else None,
        uv0[used].astype(np.float32) if uv0 is not None else None,
        inv.astype(np.uint32),
    )


def find_texture_ci(tex_dir: Path, tex_name: str, index: Dict[str, Path]) -> Optional[Path]:
    return index.get(tex_name.lower())


def parse_hex_color(s: str) -> List[float]:
    h = s.lstrip("#")
    if len(h) != 6:
        raise ValueError(f"Invalid hex color: {s}")
    return [int(h[i : i + 2], 16) / 255.0 for i in (0, 2, 4)]


def build_glb(
    nodes: List[dict],
    objects: List[dict],
    tex_dir: Path,
    work_dir: Path,
    out_glb: Path,
    zstd: Zstd06,
    astcenc_bin: Path,
    paint_rgb: List[float],
    flip_v: bool = False,
) -> dict:
    tex_index = {p.name.lower(): p for p in tex_dir.iterdir() if p.is_file()}
    work_dir.mkdir(parents=True, exist_ok=True)

    # First pass: transform all included geometry into showcase space & find ground Y.
    prepared_parts: List[dict] = []
    chassis_min_y = 0.0
    chassis_max_y = 0.0
    for obj in objects:
        name = obj["name"]
        if name in SKIP_NODE_NAMES:
            continue
        lods = sorted(obj["lods"], key=lambda x: x[0])
        if not lods:
            continue
        lod_num, meshes = lods[0]
        wm = nodes[obj["node_id"]]["world"]
        rot = wm[:3, :3].astype(np.float32)
        trans = wm[:3, 3].astype(np.float32)
        if name == "chassis":
            for m in meshes:
                v_a8 = m["verts"] @ rot.T + trans
                chassis_min_y = min(chassis_min_y, float(v_a8[:, 1].min()))
                chassis_max_y = max(chassis_max_y, float(v_a8[:, 1].max()))

        for mi, m in enumerate(meshes):
            v_a8 = m["verts"] @ rot.T + trans
            n_a8 = m["norms"] @ rot.T if m["norms"] is not None else None
            idx = m["indices"]
            if name == "lights_position_front_and_back":
                # Drop floating flare quads well outside front bumper.
                before = len(idx) // 3
                idx = filter_light_flares(v_a8, idx, max_front_y=-2.40)
                if len(idx) == 0:
                    continue
                after = len(idx) // 3
                if after != before:
                    print(f"  filtered {before - after} light-flare tris from {name}")
            uv = m["uv0"].copy() if m["uv0"] is not None else None
            if uv is not None and flip_v:
                uv[:, 1] = 1.0 - uv[:, 1]
            v_a8, n_a8, uv, idx = compact_mesh(v_a8, n_a8, uv, idx)
            if len(idx) == 0:
                continue
            v_g = v_a8 @ A8_TO_SHOWCASE_MAT.T
            n_g = n_a8 @ A8_TO_SHOWCASE_MAT.T if n_a8 is not None else None
            if n_g is not None:
                nl = np.linalg.norm(n_g, axis=1, keepdims=True)
                n_g = np.where(nl > 1e-6, n_g / nl, np.array([0, 1, 0], np.float32))
            prepared_parts.append(
                {
                    "name": f"{name}_{m['material']}_{mi}",
                    "node_name": name,
                    "lod": lod_num,
                    "material": m["material"],
                    "diffuse_tex": m["textures"][0] if m["textures"] else "",
                    "verts": v_g,
                    "norms": n_g,
                    "uv0": uv,
                    "indices": idx,
                }
            )

    all_v = np.vstack([p["verts"] for p in prepared_parts])
    min_y = float(all_v[:, 1].min())
    center_x = 0.5 * (float(all_v[:, 0].min()) + float(all_v[:, 0].max()))
    center_z = 0.5 * (float(all_v[:, 2].min()) + float(all_v[:, 2].max()))
    offset = np.array([center_x, min_y, center_z], dtype=np.float32)
    for p in prepared_parts:
        p["verts"] = p["verts"] - offset

    # Build glTF binary blob.
    blob = bytearray()
    buffer_views: List[dict] = []
    accessors: List[dict] = []
    images: List[dict] = []
    textures: List[dict] = []
    samplers: List[dict] = [
        {"magFilter": 9729, "minFilter": 9987, "wrapS": 10497, "wrapT": 10497},
        {"magFilter": 9729, "minFilter": 9987, "wrapS": 33071, "wrapT": 33071},
    ]

    def pad4() -> None:
        r = len(blob) % 4
        if r:
            blob.extend(b"\x00" * (4 - r))

    def add_bv(data: bytes, target: Optional[int] = None) -> int:
        pad4()
        off = len(blob)
        blob.extend(data)
        bv = {"buffer": 0, "byteOffset": off, "byteLength": len(data)}
        if target is not None:
            bv["target"] = target
        idx = len(buffer_views)
        buffer_views.append(bv)
        return idx

    def add_acc(bv: int, ctype: int, count: int, atype: str, amin=None, amax=None) -> int:
        acc = {"bufferView": bv, "componentType": ctype, "count": count, "type": atype}
        if amin is not None:
            acc["min"] = amin
        if amax is not None:
            acc["max"] = amax
        idx = len(accessors)
        accessors.append(acc)
        return idx

    tex_cache: Dict[Tuple[str, bool, bool], int] = {}

    def get_texture_idx(tex_name: str, glow_alpha: bool = False, repeat: bool = False) -> Optional[int]:
        if not tex_name:
            return None
        key = (tex_name.lower(), glow_alpha, repeat)
        if key in tex_cache:
            return tex_cache[key]
        src = find_texture_ci(tex_dir, tex_name, tex_index)
        if src is None:
            print(f"  WARN: missing texture {tex_name}")
            return None
        base_png = work_dir / (src.stem + ".png")
        if not base_png.exists():
            decode_pvr_astc_to_png(src, base_png, zstd, astcenc_bin, srgb=True)
        use_png = base_png
        if glow_alpha:
            use_png = work_dir / (src.stem + "_alpha.png")
            make_glow_alpha_png(base_png, use_png)
        bv = add_bv(use_png.read_bytes())
        img_idx = len(images)
        images.append({"bufferView": bv, "mimeType": "image/png", "name": src.stem})
        tex_idx = len(textures)
        textures.append({"source": img_idx, "sampler": 0 if repeat else 1})
        tex_cache[key] = tex_idx
        return tex_idx

    mat_cache: Dict[Tuple[str, str], int] = {}
    materials: List[dict] = []

    def get_material_idx(mat_name: str, tex_name: str) -> int:
        key = (mat_name, tex_name.lower())
        if key in mat_cache:
            return mat_cache[key]
        mn = mat_name.lower()
        mat: dict = {"name": mat_name, "pbrMetallicRoughness": {}}
        pbr = mat["pbrMetallicRoughness"]

        if mn == "carpaint":
            tidx = get_texture_idx(tex_name)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [paint_rgb[0], paint_rgb[1], paint_rgb[2], 1.0]
            pbr["metallicFactor"] = 0.72
            pbr["roughnessFactor"] = 0.24
            mat["extensions"] = {
                "KHR_materials_clearcoat": {
                    "clearcoatFactor": 0.9,
                    "clearcoatRoughnessFactor": 0.08,
                }
            }
        elif mn == "carpaint_custom":
            tidx = get_texture_idx(tex_name)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            # Dark satin graphite accent trim
            pbr["baseColorFactor"] = [0.16, 0.17, 0.20, 1.0]
            pbr["metallicFactor"] = 0.45
            pbr["roughnessFactor"] = 0.34
        elif mn == "tiled_carbon":
            tidx = get_texture_idx(tex_name, repeat=True)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [0.55, 0.55, 0.58, 1.0]
            pbr["metallicFactor"] = 0.25
            pbr["roughnessFactor"] = 0.32
        elif mn == "tires":
            tidx = get_texture_idx(tex_name)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [0.85, 0.85, 0.85, 1.0]
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.86
        elif mn == "rims":
            tidx = get_texture_idx(tex_name)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.72
            pbr["roughnessFactor"] = 0.28
        elif mn == "glass":
            pbr["baseColorFactor"] = [0.04, 0.06, 0.09, 0.62]
            pbr["metallicFactor"] = 0.15
            pbr["roughnessFactor"] = 0.06
            mat["alphaMode"] = "BLEND"
            mat["doubleSided"] = True
        elif mn == "glow":
            tidx = get_texture_idx(tex_name, glow_alpha=True)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
                mat["emissiveTexture"] = {"index": tidx}
                mat["emissiveFactor"] = [1.0, 1.0, 1.0]
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.2
            mat["alphaMode"] = "BLEND"
            mat["doubleSided"] = True
        else:  # details, details_plus, fallback
            tidx = get_texture_idx(tex_name)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.30
            pbr["roughnessFactor"] = 0.42

        idx = len(materials)
        materials.append(mat)
        mat_cache[key] = idx
        return idx

    gltf_meshes: List[dict] = []
    gltf_nodes: List[dict] = []
    total_verts = 0
    total_tris = 0

    for p in prepared_parts:
        v = p["verts"].astype(np.float32)
        bv_v = add_bv(v.tobytes(), target=34962)
        acc_v = add_acc(
            bv_v,
            5126,
            len(v),
            "VEC3",
            amin=[float(x) for x in v.min(axis=0)],
            amax=[float(x) for x in v.max(axis=0)],
        )
        attrs = {"POSITION": acc_v}
        if p["norms"] is not None:
            n = p["norms"].astype(np.float32)
            bv_n = add_bv(n.tobytes(), target=34962)
            attrs["NORMAL"] = add_acc(bv_n, 5126, len(n), "VEC3")
        if p["uv0"] is not None:
            uv = p["uv0"].astype(np.float32)
            bv_uv = add_bv(uv.tobytes(), target=34962)
            attrs["TEXCOORD_0"] = add_acc(bv_uv, 5126, len(uv), "VEC2")
        ind = p["indices"].astype(np.uint32)
        bv_i = add_bv(ind.tobytes(), target=34963)
        acc_i = add_acc(bv_i, 5125, len(ind), "SCALAR")

        mat_idx = get_material_idx(p["material"], p["diffuse_tex"])
        mesh_idx = len(gltf_meshes)
        gltf_meshes.append(
            {
                "name": p["name"],
                "primitives": [{"attributes": attrs, "indices": acc_i, "material": mat_idx}],
            }
        )
        gltf_nodes.append({"name": p["name"], "mesh": mesh_idx})
        total_verts += len(v)
        total_tris += len(ind) // 3

    uses_clearcoat = any(
        "KHR_materials_clearcoat" in m.get("extensions", {}) for m in materials
    )
    gltf = {
        "asset": {"version": "2.0", "generator": "convert_a8_car.py"},
        "scene": 0,
        "scenes": [{"nodes": list(range(len(gltf_nodes)))}],
        "nodes": gltf_nodes,
        "meshes": gltf_meshes,
        "materials": materials,
        "samplers": samplers,
        "textures": textures,
        "images": images,
        "accessors": accessors,
        "bufferViews": buffer_views,
        "buffers": [{"byteLength": len(blob)}],
    }
    if uses_clearcoat:
        gltf["extensionsUsed"] = ["KHR_materials_clearcoat"]

    json_bytes = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(json_bytes) % 4:
        json_bytes += b" "
    pad4()
    bin_bytes = bytes(blob)
    total_len = 12 + 8 + len(json_bytes) + 8 + len(bin_bytes)

    out_glb.parent.mkdir(parents=True, exist_ok=True)
    with open(out_glb, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, total_len))
        f.write(struct.pack("<II", len(json_bytes), 0x4E4F534A))
        f.write(json_bytes)
        f.write(struct.pack("<II", len(bin_bytes), 0x004E4942))
        f.write(bin_bytes)

    final_v = all_v - offset
    dims = final_v.max(axis=0) - final_v.min(axis=0)
    return {
        "out": str(out_glb),
        "bytes": total_len,
        "parts": len(prepared_parts),
        "verts": total_verts,
        "tris": total_tris,
        "images": len(images),
        "materials": len(materials),
        "dims_m": [round(float(x), 3) for x in dims],
        "y_range": [round(float(final_v[:, 1].min()), 4), round(float(final_v[:, 1].max()), 4)],
        "chassis_y_a8": [round(chassis_min_y, 3), round(chassis_max_y, 3)],
    }


def _resolve_tool_paths(tools_dir: Path) -> Tuple[Path, Path]:
    zstd_flat = tools_dir / "libzstd.0.6.1.dylib"
    zstd_nested = tools_dir / "zstd06/lib/libzstd.0.6.1.dylib"
    astc_flat = tools_dir / "astcenc"
    astc_nested = tools_dir / "astcenc/bin/astcenc"
    zstd_path = zstd_flat if zstd_flat.exists() else zstd_nested
    astc_path = astc_flat if astc_flat.exists() else astc_nested
    if not zstd_path.exists():
        raise FileNotFoundError(f"Missing libzstd.0.6.1.dylib under {tools_dir}")
    if not astc_path.exists():
        raise FileNotFoundError(f"Missing astcenc under {tools_dir}")
    return zstd_path, astc_path


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("pig", type=Path)
    ap.add_argument("--tex-dir", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument(
        "--work-dir",
        type=Path,
        default=None,
        help="Optional cache dir for decoded PNGs (defaults to auto-cleaned temp dir)",
    )
    ap.add_argument("--tools-dir", type=Path, default=DEFAULT_TOOLS_DIR)
    ap.add_argument("--paint", default="#b8bec6", help="Hex color for carpaint (default silver)")
    ap.add_argument("--flip-v", action="store_true", help="Flip UV V coordinate (1 - v)")
    args = ap.parse_args()

    zstd_path, astcenc = _resolve_tool_paths(args.tools_dir)
    zstd = Zstd06(zstd_path)
    paint_rgb = parse_hex_color(args.paint)

    print(f"Parsing {args.pig.name}...")
    nodes, objects = parse_pig(args.pig, zstd)
    print(f"  nodes={len(nodes)} objects={len(objects)}")
    if args.work_dir is not None:
        stats = build_glb(
            nodes=nodes,
            objects=objects,
            tex_dir=args.tex_dir,
            work_dir=args.work_dir,
            out_glb=args.out,
            zstd=zstd,
            astcenc_bin=astcenc,
            paint_rgb=paint_rgb,
            flip_v=args.flip_v,
        )
    else:
        with tempfile.TemporaryDirectory(prefix="a8_glb_") as tmp:
            stats = build_glb(
                nodes=nodes,
                objects=objects,
                tex_dir=args.tex_dir,
                work_dir=Path(tmp),
                out_glb=args.out,
                zstd=zstd,
                astcenc_bin=astcenc,
                paint_rgb=paint_rgb,
                flip_v=args.flip_v,
            )
    print("Exported:", json.dumps(stats, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
