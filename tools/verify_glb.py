#!/usr/bin/env python3
"""Validate glTF 2.0 binary (.glb) structure, geometry bounds, indices, and embedded PNGs."""

import json
import struct
import sys
from pathlib import Path

import numpy as np


def _quat_to_mat(q):
    x, y, z, w = q
    return np.array(
        [
            [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
        ],
        dtype=np.float64,
    )


def _node_local_matrix(node):
    if "matrix" in node:
        return np.array(node["matrix"], dtype=np.float64).reshape(4, 4).T
    m = np.eye(4, dtype=np.float64)
    s = np.array(node.get("scale", [1.0, 1.0, 1.0]), dtype=np.float64)
    r = _quat_to_mat(node.get("rotation", [0.0, 0.0, 0.0, 1.0]))
    t = np.array(node.get("translation", [0.0, 0.0, 0.0]), dtype=np.float64)
    m[:3, :3] = r @ np.diag(s)
    m[:3, 3] = t
    return m


def _read_accessor(gltf, bin_data: bytes, acc_idx: int) -> np.ndarray:
    acc = gltf["accessors"][acc_idx]
    bv = gltf["bufferViews"][acc["bufferView"]]
    off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    count = acc["count"]
    ctype_map = {
        5120: np.int8,
        5121: np.uint8,
        5122: np.int16,
        5123: np.uint16,
        5125: np.uint32,
        5126: np.float32,
    }
    ncomp_map = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
    dt = np.dtype(ctype_map[acc["componentType"]])
    ncomp = ncomp_map[acc["type"]]
    stride = bv.get("byteStride")
    if stride and stride != dt.itemsize * ncomp:
        raw = np.frombuffer(bin_data, dtype=np.uint8, count=stride * count, offset=off).reshape(
            count, stride
        )
        return raw[:, : dt.itemsize * ncomp].copy().view(dt).reshape(count, ncomp)
    return np.frombuffer(bin_data, dtype=dt, count=count * ncomp, offset=off).reshape(count, ncomp)


def verify_glb(path: Path) -> bool:
    data = path.read_bytes()
    if len(data) < 20:
        print(f"FAIL {path.name}: file too small ({len(data)} bytes)")
        return False
    magic, version, length = struct.unpack_from("<III", data, 0)
    if magic != 0x46546C67 or version != 2 or length != len(data):
        print(f"FAIL {path.name}: bad header magic={magic:#x} ver={version} len={length}/{len(data)}")
        return False

    pos = 12
    jlen, jtype = struct.unpack_from("<II", data, pos)
    pos += 8
    if jtype != 0x4E4F534A or jlen % 4 != 0:
        print(f"FAIL {path.name}: bad JSON chunk type={jtype:#x} len={jlen}")
        return False
    gltf = json.loads(data[pos : pos + jlen])
    pos += jlen

    blen, btype = struct.unpack_from("<II", data, pos)
    pos += 8
    if btype != 0x004E4942 or blen % 4 != 0 or pos + blen != len(data):
        print(f"FAIL {path.name}: bad BIN chunk type={btype:#x} len={blen}")
        return False
    bin_data = data[pos : pos + blen]

    errors = []
    # Check embedded images
    images = gltf.get("images", [])
    bad_imgs = 0
    for i, img in enumerate(images):
        bv = gltf["bufferViews"][img["bufferView"]]
        off = bv.get("byteOffset", 0)
        head = bin_data[off : off + 8]
        if img.get("mimeType") == "image/png" and head != b"\x89PNG\r\n\x1a\n":
            bad_imgs += 1
            errors.append(f"image[{i}] bad PNG magic")

    # Compute world matrices for scene nodes
    nodes = gltf.get("nodes", [])
    world = {}

    def walk(nid: int, parent_m: np.ndarray) -> None:
        m = parent_m @ _node_local_matrix(nodes[nid])
        world[nid] = m
        for ch in nodes[nid].get("children", []):
            walk(ch, m)

    scene = gltf["scenes"][gltf.get("scene", 0)]
    for root in scene.get("nodes", []):
        walk(root, np.eye(4, dtype=np.float64))

    total_verts = 0
    total_tris = 0
    gmin = np.array([1e9, 1e9, 1e9], dtype=np.float64)
    gmax = np.array([-1e9, -1e9, -1e9], dtype=np.float64)
    nan_count = 0
    bad_idx = 0

    for nid, wm in world.items():
        mi = nodes[nid].get("mesh")
        if mi is None:
            continue
        mesh = gltf["meshes"][mi]
        for prim in mesh.get("primitives", []):
            pos_arr = _read_accessor(gltf, bin_data, prim["attributes"]["POSITION"])
            if not np.isfinite(pos_arr).all():
                nan_count += 1
            nrm_idx = prim["attributes"].get("NORMAL")
            if nrm_idx is not None:
                nrm_arr = _read_accessor(gltf, bin_data, nrm_idx)
                if not np.isfinite(nrm_arr).all():
                    nan_count += 1
            vcount = len(pos_arr)
            total_verts += vcount
            wp = pos_arr.astype(np.float64) @ wm[:3, :3].T + wm[:3, 3]
            gmin = np.minimum(gmin, wp.min(axis=0))
            gmax = np.maximum(gmax, wp.max(axis=0))

            if "indices" in prim:
                ind = _read_accessor(gltf, bin_data, prim["indices"]).reshape(-1)
                if len(ind) > 0 and (int(ind.min()) < 0 or int(ind.max()) >= vcount):
                    bad_idx += 1
                total_tris += len(ind) // 3
            else:
                total_tris += vcount // 3

    mats = gltf.get("materials", [])
    textured_mats = sum(
        1
        for m in mats
        if "baseColorTexture" in m.get("pbrMetallicRoughness", {})
        or "emissiveTexture" in m
    )

    if nan_count:
        errors.append(f"{nan_count} primitives with NaN/Inf")
    if bad_idx:
        errors.append(f"{bad_idx} primitives with out-of-range indices")

    dims = gmax - gmin
    status = "PASS" if not errors else "FAIL"
    print(
        f"{status} {path.name} | {len(data)/(1024*1024):.2f} MB | "
        f"verts={total_verts} tris={total_tris} | "
        f"imgs={len(images)} (bad={bad_imgs}) mats={textured_mats}/{len(mats)} | "
        f"dims={dims[0]:.2f}x{dims[1]:.2f}x{dims[2]:.2f}m | "
        f"y=[{gmin[1]:.3f},{gmax[1]:.3f}]"
    )
    for err in errors:
        print(f"  - {err}")
    return not errors


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: verify_glb.py <file.glb> [more.glb ...]")
        return 2
    ok = True
    for arg in sys.argv[1:]:
        if not verify_glb(Path(arg)):
            ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
