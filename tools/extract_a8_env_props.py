#!/usr/bin/env python3
"""Extract curated, Web-friendly (gl_compatibility) environment 3D props (.glb) and tiled textures from Asphalt 8."""

import argparse
import json
import struct
import sys
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

import numpy as np
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT))

from convert_a8_car import (  # noqa: E402
    A8_TO_SHOWCASE_MAT,
    DEFAULT_TOOLS_DIR,
    Zstd06,
    _quat_to_mat,
    _resolve_tool_paths,
    compact_mesh,
    decode_pvr_astc_to_png,
    make_glow_alpha_png,
)

DEFAULT_MODELS_DIR = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/models"
)
DEFAULT_TEX_DIR = Path(
    "/Users/voidvon/Downloads/games/狂野飙车8/extracted/assetpacks/textures"
)
DEFAULT_OUT_MODELS = REPO_ROOT / "assets" / "models" / "env"
DEFAULT_OUT_TEX_HQ = REPO_ROOT / "assets" / "textures" / "env_hq"

SKIP_MAT_NAMES = {"shadow", "car_shadow"}
SKIP_TEX_PREFIXES = ("aux_", "fx_ndis_")
SKIP_TEX_SUBSTRS = ("_lm.", "_lm_", "_lightmap", "_nm.", "_nm_", "_norm", "_mk.", "_sp.", "_rfx")

# Curated standalone props:
# (out_id, pig_file, category, max_tex_px, usage_zh, notes, opts)
PROP_SPECS = [
    # --- Trees & subtropical vegetation ---
    (
        "tree_palm",
        "rio_break_palm.pig",
        "vegetation",
        512,
        "滨海棕榈/椰子树（环岛路、白城沙滩、演武大桥）",
        "rio_break_palm 原文件材质贴图槽为空，已匹配 rio_bark_df 树干与 dub_atlas_vegetation_dfa 裁剪羽状椰叶（alphaMode=MASK）",
        {"palm_patch": True, "embed_m": 0.15},
    ),
    (
        "tree_evergreen",
        "rio_break_everygreen_tree.pig",
        "vegetation",
        512,
        "常绿阔叶大树/榕树感（岛内林地、公园、山脚）",
        "alphaMode=MASK cutout 树冠",
        {"embed_m": 0.15, "force_mask_all": False, "mask_mats": {"jetdx_vertexcolor"}},
    ),
    (
        "tree_pine_chn",
        "chn_prop_break_tree_a.pig",
        "vegetation",
        512,
        "中式松柏高树（山地远景、寺庙周边）",
        "alphaMode=MASK cutout 针叶（原贴图 rgba8888 已解包，共享单图去重）",
        {"embed_m": 0.2, "mask_mats": {"trunk_tree01_alpha"}},
    ),
    (
        "tree_green",
        "tok_prop_break_tree_green.pig",
        "vegetation",
        512,
        "现代行道/公园绿树（城市街道、广场绿化）",
        "alphaMode=MASK cutout",
        {"embed_m": 0.12, "mask_mats": {"sleeves"}},
    ),
    (
        "tree_pink",
        "tok_prop_break_tree_pink.pig",
        "vegetation",
        512,
        "粉色花树/三角梅樱花点缀（公园、景区路段）",
        "alphaMode=MASK cutout（共享 tok_prop_tree_df 下半区粉色花枝）",
        {"embed_m": 0.12, "mask_mats": {"sleeves"}},
    ),
    (
        "bush_b",
        "ten_prop_break_bush_b.pig",
        "vegetation",
        256,
        "热带低矮灌木丛 B（路缘、山坡林下）",
        "超轻量交叉片灌木，alphaMode=MASK",
        {"embed_m": 0.1, "force_mask_all": True},
    ),
    (
        "bush_c",
        "ten_prop_break_bush_c.pig",
        "vegetation",
        256,
        "热带灌木丛 C（园艺花带、坡地）",
        "超轻量交叉片灌木，alphaMode=MASK",
        {"embed_m": 0.1, "force_mask_all": True},
    ),
    (
        "bush_d",
        "ten_prop_break_bush_d.pig",
        "vegetation",
        256,
        "热带灌木丛 D（山岩缝隙、林边过渡）",
        "超轻量交叉片灌木，alphaMode=MASK",
        {"embed_m": 0.1, "force_mask_all": True},
    ),
    (
        "plant_potted_a",
        "ten_prop_break_planta.pig",
        "vegetation",
        256,
        "石盆热带观赏植物 A（商业街、酒店门口、广场）",
        "含八角石花盆，叶片 alphaMode=MASK",
        {"embed_m": 0.0, "mask_mats": {"ten_prop_break_plant_alpha"}},
    ),
    (
        "plant_potted_b",
        "ten_prop_break_plantb.pig",
        "vegetation",
        256,
        "石盆热带观赏植物 B（人行道、社区节点）",
        "含八角石花盆，叶片 alphaMode=MASK",
        {"embed_m": 0.0, "mask_mats": {"ten_prop_break_plant_alpha"}},
    ),
    (
        "bamboo_clump",
        "chn_prop_break_bamboo_01.pig",
        "vegetation",
        256,
        "竹子丛/竹林点缀（中式庭院、山谷公园）",
        "实心杆状结构，适合少量庭院/山径装饰",
        {"embed_m": 0.05},
    ),
    # --- Mountain granite & coastal rocks ---
    (
        "rock_coastal_a",
        "ten_prop_break_rocks_a.pig",
        "rock",
        512,
        "海岸/山脚礁石群 A（沙滩边缘、环岛路坡脚）",
        "不透明岩石，建议埋地 0.25m",
        {"embed_m": 0.25},
    ),
    (
        "rock_coastal_b",
        "ten_prop_break_rocks_b.pig",
        "rock",
        512,
        "海岸/山脚礁石群 B（岩岸、山道边缘）",
        "不透明岩石，建议埋地 0.25m",
        {"embed_m": 0.25},
    ),
    (
        "rock_mountain_big",
        "alp_prop_rockbig.pig",
        "rock",
        512,
        "大型山地花岗岩巨石（万石山崖壁、孤峰点缀）",
        "体量 ~23x15x27m，适合山体立面与礁石岬角，建议埋地 2.0m",
        {"embed_m": 2.0},
    ),
    (
        "rock_mountain_med",
        "alp_prop_rockmed.pig",
        "rock",
        512,
        "中型山岩（坡面裸岩、滨海岬石）",
        "建议埋地 0.8m",
        {"embed_m": 0.8},
    ),
    (
        "rock_mountain_small",
        "alp_prop_rocksmall.pig",
        "rock",
        256,
        "小型碎岩块（海岸礁石边缘、山脚散石）",
        "建议埋地 0.3m",
        {"embed_m": 0.3},
    ),
    # --- Urban street furniture & beach props ---
    (
        "streetlamp_modern",
        "chn_prop_break_streetlamp_01.pig",
        "prop",
        256,
        "现代悬臂道路路灯（演武大桥、主干道）",
        "9.7m 高单臂公路路灯",
        {"embed_m": 0.0},
    ),
    (
        "streetlamp_avenue",
        "tok_prop_break_post_light_ginza.pig",
        "prop",
        256,
        "现代双臂大道灯柱（商圈、宽幅大道）",
        "9.1m 高，已滤除多余发光十字片以避免白天黑框",
        {"embed_m": 0.0, "skip_mats": {"glows", "fx_glows"}},
    ),
    (
        "park_lamp",
        "tok_prop_break_park_lamp_02.pig",
        "prop",
        256,
        "滨海步道/公园景观灯（绿道、广场）",
        "4.4m 高，已滤除白天发光十字片",
        {"embed_m": 0.0, "skip_mats": {"glows", "fx_glows"}},
    ),
    (
        "streetlight_pole",
        "lnd_prop_break_streetlight.pig",
        "prop",
        256,
        "简约直杆街灯（次干道、老街巷）",
        "7.1m 高轻量街灯",
        {"embed_m": 0.0},
    ),
    (
        "bus_stop",
        "tok_propbreak_busstop.pig",
        "prop",
        512,
        "现代公交候车亭（环岛路、市区主干道）",
        "10.8m 宽，含半透明玻璃雨棚",
        {"embed_m": 0.0},
    ),
    (
        "flowerbed",
        "dub_prop_break_flowerbed_b.pig",
        "prop",
        256,
        "街头砂岩小花坛（广场、商业街人行道）",
        "顶部白雏菊花簇 alphaMode=MASK",
        {"embed_m": 0.0, "mask_mats": {"dub_prop_flowerbed_alpha"}},
    ),
    (
        "beach_umbrella",
        "bar_prop_break_umbrella.pig",
        "prop",
        256,
        "沙滩遮阳伞（白城沙滩、椰风寨）",
        "来自 bar_atlas_area09_df 图集",
        {"embed_m": 0.05},
    ),
    (
        "beach_umbrella_red",
        "rio_umbrella_breakable_r.pig",
        "prop",
        256,
        "红白彩条海滩遮阳伞（沙滩休闲区）",
        "来自 rio_copa_beach_df 图集",
        {"embed_m": 0.05},
    ),
    (
        "beach_deckchair",
        "bar_prop_break_deckchair.pig",
        "prop",
        256,
        "沙滩躺椅（白城沙滩休闲区）",
        "来自 bar_atlas_area09_df 图集",
        {"embed_m": 0.0},
    ),
    (
        "lifeguard_chair",
        "bar_prop_lifeguardchair.pig",
        "prop",
        512,
        "海滩救生员高脚椅（白城沙滩、浴场）",
        "含阶梯与木平台",
        {"embed_m": 0.05},
    ),
    (
        "park_bench",
        "ice_prop_break_bench.pig",
        "prop",
        256,
        "公园/滨海木质长椅（步道、广场）",
        "已剔除底部 SHADOW 假阴影面",
        {"embed_m": 0.0},
    ),
    # --- Marine & Landmark ---
    (
        "boat_fishing",
        "prop_san_fishing_boat.pig",
        "marine",
        512,
        "近海渔船（厦门港、鹭江道海面点缀）",
        "船体 27.3m 长，建议置于海面 y=-1.5m",
        {"embed_m": 1.5},
    ),
    (
        "boat_speedboat",
        "dub_prop_speedboat.pig",
        "marine",
        512,
        "现代游艇/快艇（演武大桥外海、帆船港）",
        "船体 16.4m 长，建议置于海面 y=-0.8m",
        {"embed_m": 0.8},
    ),
    (
        "lighthouse",
        "ice_zone04_lighthouse.pig",
        "landmark",
        512,
        "海岸灯塔（海岬、鼓浪屿/港口远景地标）",
        "塔高 62.5m（使用时可按需缩放到 0.4–0.65x）",
        {"embed_m": 0.5},
    ),
]

# Curated seamless tiled environment textures for assets/textures/env_hq/
ENV_HQ_TEX_SPECS = [
    ("rock_granite_wall_a.png", "chn_land_rockwall03_df.tga", "厦门风化花岗岩崖壁 A（裂隙暖灰）"),
    ("rock_granite_wall_b.png", "chn_land_rockwall07_df.tga", "块状花岗岩悬崖 B（低接缝）"),
    ("rock_humid_boulders.png", "chn_land_rocks01_humid_df.tga", "亚热带湿润山坡乱石/岩土"),
    ("rock_cliff_coastal.png", "ten_land_rockwall_01_df.tga", "暖褐海岸岩壁（岬角/礁石）"),
    ("rock_cliff_layered.png", "chn_land_rockwall02_df.tga", "层理崖壁岩面"),
    ("rock_reef_dark.png", "ice_tile_cliff_black02_df.tga", "深色海蚀礁石/湿润玄武岩"),
    ("rock_mountain_vertical.png", "alp_tile_rock_df.tga", "竖向肌理山体峭壁"),
    ("forest_canopy_aerial.png", "bar_tile_forest01_df.tga", "远山亚热带常绿林海航拍纹理"),
    ("forest_moss_deep.png", "ten_land_moss_df.tga", "深林苔藓与林下地表"),
    ("ground_grass_soil.png", "chn_land_grass_soil01_df.tga", "山地草土过渡自然地表"),
    ("ground_grass_deep.png", "chn_land_grass01_df.tga", "浓绿深草坡地"),
    ("roof_terracotta_tiles.png", "ten_tile_roof_ceramic_001_df.tga", "闽南红陶筒瓦屋面"),
    ("roof_temple_grey.png", "chn_tile_rooftemple_df.tga", "中式青灰瓦屋顶（纯RGB去alpha通道）"),
    ("roof_concrete_clean.png", "bar_tile_concrete01_df.tga", "平屋顶/露台浅灰混凝土"),
    ("wall_brick_heritage.png", "bar_tile_roof01_df.tga", "鼓浪屿风红砖清水墙"),
    ("facade_stone_light.png", "bar_tile_tiles03_df.tga", "浅色花岗岩干挂立面/广场板"),
    ("facade_slate_dark.png", "bar_tile_tiles04_df.tga", "深色板岩/现代建筑幕墙基座"),
    ("facade_glass_bluegrey.png", "bar_tile_building06_df.tga", "现代蓝灰玻璃幕墙（高层办公/酒店）"),
    ("facade_glass_teal.png", "dub_tile_window_02_df.tga", "深青绿金框玻璃幕墙（地标写字楼）"),
    ("tree_bark_rough.png", "bar_tile_treebark01_df.tga", "粗糙乔木树皮纹理"),
]


def _env_stream_spec(fvf: int, bf: int) -> List[Tuple[str, int, bool]]:
    pos_packed = bool((bf & 0x020) and (bf & 0x001))
    specs: List[Tuple[str, int, bool]] = []
    if fvf & 1:
        specs.append(("pos", 8 if pos_packed else 12, pos_packed))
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


def parse_pig_env(pig_path: Path, zstd: Zstd06) -> Tuple[List[dict], List[dict]]:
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
                        pos += 1
                        ecsz, _eusz = struct.unpack_from("<ii", pd, pos)
                        pos += 8 + ecsz
                    else:
                        pos += esz

                specs = _env_stream_spec(fvf, bf)
                exp_vb = sum(st * vc for _, st, _ in specs)
                act_vb = len(gb) - ic * 2
                if act_vb != exp_vb and not (vc > 0 and act_vb == exp_vb + 8 * vc):
                    raise RuntimeError(
                        f"VB mismatch in {nodes[nid]['name']}/{mat_name}: "
                        f"act={act_vb} exp={exp_vb} bf={bf:#x} fvf={fvf:#x} ed={edata}"
                    )
                if vc > 0 and act_vb == exp_vb + 8 * vc:
                    w = np.frombuffer(gb, np.uint8, vc * 4, exp_vb + 4 * vc).reshape(vc, 4)
                    ws = w.astype(np.int32).sum(axis=1)
                    if not (ws.min() >= 250 and ws.max() <= 260):
                        raise RuntimeError(f"Unexpected trailing 8B skin stream: wsum={ws.min()}..{ws.max()}")

                off = 0
                verts = norms = uv0 = None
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


def decode_pvr_any_to_png(
    tga_path: Path, out_png: Path, zstd: Zstd06, astcenc_bin: Path
) -> Path:
    if out_png.exists():
        return out_png
    data = tga_path.read_bytes()
    ver, _flags, pfmt, _cs, _ct, h, w, _d, _ns, _nf, _nm, msz = struct.unpack(
        "<IIQIIIIIIIII", data[:52]
    )
    if ver != 0x03525650:
        raise RuntimeError(f"Unsupported texture header in {tga_path}: {ver:#x}")
    if pfmt <= 40:
        return decode_pvr_astc_to_png(tga_path, out_png, zstd, astcenc_bin, srgb=True)
    meta = data[52 : 52 + msz]
    if meta[:8] != b"zstdjetc":
        raise RuntimeError(f"Unsupported PVR metadata tag in {tga_path}: {meta[:8]!r}")
    off, csz, usz = struct.unpack_from("<III", meta, 12)
    raw = zstd.decompress(data[52 + msz + off : 52 + msz + off + csz], usz)
    pbytes = struct.pack("<Q", pfmt)
    if pbytes == b"rgba\x08\x08\x08\x08":
        arr = np.frombuffer(raw, np.uint8, w * h * 4).reshape(h, w, 4)
        Image.fromarray(arr).save(out_png)
        return out_png
    if pbytes == b"rgb\x00\x08\x08\x08\x00":
        arr = np.frombuffer(raw, np.uint8, w * h * 3).reshape(h, w, 3)
        Image.fromarray(arr).save(out_png)
        return out_png
    raise RuntimeError(f"Unsupported PVR pixel format {pfmt} ({pbytes!r}) in {tga_path}")


def pick_diffuse_texture(texs: List[str]) -> str:
    cands = []
    for tn in texs:
        if not tn:
            continue
        low = tn.lower()
        if low.startswith(SKIP_TEX_PREFIXES):
            continue
        if any(sub in low for sub in SKIP_TEX_SUBSTRS):
            continue
        cands.append(tn)
    for tn in cands:
        low = tn.lower()
        if "_dfa." in low or "_df." in low or "_al." in low:
            return tn
    return cands[0] if cands else ""


def dilate_rgb_into_alpha(arr_rgba: np.ndarray, iters: int = 8) -> np.ndarray:
    """Bleed opaque RGB into transparent pixels to prevent black/magenta mipmap fringes."""
    out = arr_rgba.copy()
    rgb = out[:, :, :3].astype(np.float32)
    alpha = out[:, :, 3]
    valid = alpha >= 32
    for _ in range(iters):
        if valid.all():
            break
        acc_rgb = np.zeros_like(rgb)
        acc_cnt = np.zeros(alpha.shape, dtype=np.float32)
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)):
            sv = np.roll(np.roll(valid, dy, axis=0), dx, axis=1)
            sr = np.roll(np.roll(rgb, dy, axis=0), dx, axis=1)
            m = sv & (~valid)
            acc_rgb[m] += sr[m]
            acc_cnt[m] += 1.0
        fill = (~valid) & (acc_cnt > 0)
        if not fill.any():
            break
        rgb[fill] = acc_rgb[fill] / acc_cnt[fill, None]
        valid[fill] = True
    out[:, :, :3] = np.clip(rgb, 0, 255).astype(np.uint8)
    return out


def prepare_image_bytes(
    src_png: Path,
    work_dir: Path,
    tag: str,
    max_px: int,
    keep_alpha: bool,
    dilate: bool = False,
    jpeg_quality: int = 84,
) -> Tuple[bytes, Tuple[int, int], str]:
    use_jpeg = not keep_alpha
    ext = "jpg" if use_jpeg else "png"
    cache_path = work_dir / f"{src_png.stem}_{tag}_{max_px}_{int(keep_alpha)}.{ext}"
    if cache_path.exists():
        im = Image.open(cache_path)
        return cache_path.read_bytes(), im.size, ("image/jpeg" if use_jpeg else "image/png")
    im = Image.open(src_png)
    w, h = im.size
    if max(w, h) > max_px:
        scale = max_px / float(max(w, h))
        nw = max(4, int(round(w * scale)))
        nh = max(4, int(round(h * scale)))
    else:
        nw, nh = w, h

    if keep_alpha:
        im = im.convert("RGBA")
        if dilate:
            arr = dilate_rgb_into_alpha(np.asarray(im), iters=8)
            im = Image.fromarray(arr)
        if (nw, nh) != (w, h):
            arr = np.asarray(im, dtype=np.float32)
            a = arr[:, :, 3:4] / 255.0
            pm = np.concatenate([arr[:, :, :3] * a, arr[:, :, 3:4]], axis=2)
            pm_im = Image.fromarray(np.clip(pm, 0, 255).astype(np.uint8)).resize(
                (nw, nh), Image.Resampling.LANCZOS
            )
            pm_arr = np.asarray(pm_im, dtype=np.float32)
            na = pm_arr[:, :, 3:4]
            rgb = np.where(na > 1.0, pm_arr[:, :, :3] * (255.0 / np.maximum(na, 1.0)), 0.0)
            out_arr = np.concatenate([np.clip(rgb, 0, 255), np.clip(na, 0, 255)], axis=2).astype(
                np.uint8
            )
            if dilate:
                out_arr = dilate_rgb_into_alpha(out_arr, iters=6)
            im = Image.fromarray(out_arr)
        # Quantize 512px RGBA cutout atlases to crisp 256-color palette for WebGL2 size budget
        if max(im.size) >= 256 and dilate:
            im = im.quantize(colors=256, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
        im.save(cache_path, optimize=True)
        return cache_path.read_bytes(), im.size, "image/png"

    im = im.convert("RGB")
    if (nw, nh) != (w, h):
        im = im.resize((nw, nh), Image.Resampling.LANCZOS)
    im.save(cache_path, format="JPEG", quality=jpeg_quality, optimize=True)
    return cache_path.read_bytes(), im.size, "image/jpeg"


def build_palm_frond_png(
    tex_dir: Path, tex_index: Dict[str, Path], work_dir: Path, zstd: Zstd06, astcenc: Path
) -> Path:
    out = work_dir / "palm_frond_green_256_v2.png"
    if out.exists():
        return out
    atlas_src = tex_index["dub_atlas_vegetation_dfa.tga"]
    atlas_png = work_dir / "dub_atlas_vegetation_dfa_raw.png"
    decode_pvr_any_to_png(atlas_src, atlas_png, zstd, astcenc)
    im = Image.open(atlas_png).convert("RGBA")
    # Clean horizontal palm frond (base right, tip left) at x=816..1020, y=548..618
    crop = im.crop((816, 548, 1020, 618))
    rot = crop.transpose(Image.Transpose.ROTATE_270)
    rw, rh = rot.size
    target_h = 252
    target_w = min(244, int(round(rw * (target_h / float(rh)) * 1.9)))
    resized = rot.resize((target_w, target_h), Image.Resampling.LANCZOS)
    canvas = Image.new("RGBA", (256, 256), (0, 0, 0, 0))
    canvas.paste(resized, ((256 - target_w) // 2, 256 - target_h), resized)
    arr = np.asarray(canvas, dtype=np.float32)
    arr[:, :, 0] = np.clip(arr[:, :, 0] * 1.24, 0, 255)
    arr[:, :, 1] = np.clip(arr[:, :, 1] * 1.32, 0, 255)
    arr[:, :, 2] = np.clip(arr[:, :, 2] * 1.08, 0, 255)
    dilated = dilate_rgb_into_alpha(arr.astype(np.uint8), iters=8)
    Image.fromarray(dilated).save(out, optimize=True)
    return out


def compute_smooth_normals(verts: np.ndarray, indices: np.ndarray) -> np.ndarray:
    tris = indices.reshape(-1, 3)
    v0 = verts[tris[:, 0]]
    v1 = verts[tris[:, 1]]
    v2 = verts[tris[:, 2]]
    fn = np.cross(v1 - v0, v2 - v0)
    norms = np.zeros_like(verts, dtype=np.float32)
    np.add.at(norms, tris[:, 0], fn)
    np.add.at(norms, tris[:, 1], fn)
    np.add.at(norms, tris[:, 2], fn)
    nl = np.linalg.norm(norms, axis=1, keepdims=True)
    return np.where(nl > 1e-6, norms / nl, np.array([0.0, 1.0, 0.0], np.float32)).astype(np.float32)


def export_parts_to_glb(
    parts: List[dict],
    tex_dir: Path,
    tex_index: Dict[str, Path],
    work_dir: Path,
    out_glb: Path,
    zstd: Zstd06,
    astcenc: Path,
    max_tex_px: int = 512,
    embed_m: float = 0.0,
    opts: Optional[dict] = None,
) -> dict:
    opts = opts or {}
    if not parts:
        raise RuntimeError(f"No geometry parts for {out_glb.name}")

    if not opts.get("keep_origin", False):
        all_v = np.vstack([p["verts"] for p in parts])
        min_y = float(all_v[:, 1].min())
        center_x = 0.5 * (float(all_v[:, 0].min()) + float(all_v[:, 0].max()))
        center_z = 0.5 * (float(all_v[:, 2].min()) + float(all_v[:, 2].max()))
        offset = np.array([center_x, min_y, center_z], dtype=np.float32)
        for p in parts:
            p["verts"] = p["verts"] - offset
    else:
        all_v = np.vstack([
            p["verts"] + np.array(p.get("translation", [0.0, 0.0, 0.0]), dtype=np.float32)
            for p in parts
        ])
        offset = np.zeros(3, dtype=np.float32)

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

    img_cache: Dict[str, int] = {}
    img_has_alpha: Dict[str, bool] = {}
    tex_cache: Dict[Tuple[int, bool], int] = {}
    embedded_tex_info: List[dict] = []

    # Pre-scan which textures are used as MASK/BLEND inside this GLB so opaque
    # materials sharing the same atlas reuse the single RGBA PNG instead of duplicating it.
    mask_mats_pre = {s.lower() for s in opts.get("mask_mats", set())}
    blend_mats_pre = {s.lower() for s in opts.get("blend_mats", set())}
    force_mask_pre = bool(opts.get("force_mask_all", False))
    force_opaque_pre = bool(opts.get("force_opaque", False))
    for p in parts:
        mn = p["material"].lower()
        tlow = p["diffuse_tex"].lower()
        if not tlow or force_opaque_pre:
            continue
        is_m = (
            force_mask_pre
            or mn in mask_mats_pre
            or mn in blend_mats_pre
            or "_alpha" in mn
            or "leaf" in mn
            or "bush" in mn
            or "glow" in mn
            or "_dfa" in tlow
            or "palm_frond" in tlow
            or ("tok_prop_tree_df" in tlow and mn == "sleeves")
        )
        if is_m:
            stem = Path(tlow[1:] if tlow.startswith("/") else tlow).stem
            img_has_alpha[stem] = True

    def get_texture_idx(tex_spec: str, keep_alpha: bool, repeat: bool, dilate: bool, glow: bool = False) -> Optional[int]:
        if not tex_spec:
            return None
        is_path = tex_spec.startswith("/")
        if is_path:
            raw_png = Path(tex_spec)
            stem = raw_png.stem
        else:
            src = tex_index.get(tex_spec.lower())
            if src is None:
                print(f"  WARN: missing texture {tex_spec}")
                return None
            raw_png = work_dir / f"{src.stem}_raw.png"
            decode_pvr_any_to_png(src, raw_png, zstd, astcenc)
            stem = src.stem
        if glow:
            glow_png = work_dir / f"{stem}_glow_alpha.png"
            make_glow_alpha_png(raw_png, glow_png)
            raw_png = glow_png
        want_alpha = keep_alpha or img_has_alpha.get(stem.lower(), False)
        want_dilate = dilate or (want_alpha and not glow)
        ikey = f"{stem.lower()}_{max_tex_px}_{int(want_alpha)}_{int(glow)}"
        if ikey not in img_cache:
            tag = "mask" if (want_alpha and want_dilate) else ("rgba" if want_alpha else "rgb")
            img_bytes, sz, mime = prepare_image_bytes(
                raw_png, work_dir, tag, max_tex_px, want_alpha, dilate=want_dilate, jpeg_quality=84
            )
            bv = add_bv(img_bytes)
            img_idx = len(images)
            images.append({"bufferView": bv, "mimeType": mime, "name": stem})
            img_cache[ikey] = img_idx
            embedded_tex_info.append(
                {"name": stem, "size": list(sz), "bytes": len(img_bytes), "mime": mime, "alpha": want_alpha}
            )
        img_idx = img_cache[ikey]
        tkey = (img_idx, repeat)
        if tkey not in tex_cache:
            tidx = len(textures)
            textures.append({"source": img_idx, "sampler": 0 if repeat else 1})
            tex_cache[tkey] = tidx
        return tex_cache[tkey]

    mat_cache: Dict[Tuple[str, str, str], int] = {}
    materials: List[dict] = []
    alpha_modes_used: Set[str] = set()

    mask_mats = {s.lower() for s in opts.get("mask_mats", set())}
    blend_mats = {s.lower() for s in opts.get("blend_mats", set())}
    force_mask_all = bool(opts.get("force_mask_all", False))
    force_opaque = bool(opts.get("force_opaque", False))
    double_sided_all = bool(opts.get("double_sided_all", False))

    def get_material_idx(mat_name: str, tex_spec: str, uv_max_abs: float) -> int:
        mn = mat_name.lower()
        tlow = tex_spec.lower()
        is_glass = mn == "glass" or ("glass" in mn and not tex_spec)
        is_glow = "glow" in mn
        is_blend_tex = (not force_opaque) and (mn in blend_mats)
        is_mask = (not force_opaque) and (not is_blend_tex) and (
            force_mask_all
            or mn in mask_mats
            or "_alpha" in mn
            or "leaf" in mn
            or "bush" in mn
            or "_dfa" in tlow
            or "palm_frond" in tlow
            or "tok_prop_tree_df" in tlow and mn == "sleeves"
        )
        # Do not force mask on opaque building/barrier mats with _dfa unless foliage
        if (not force_opaque) and any(k in mn for k in ("barrier", "sambadrome", "window", "fence")) and not force_mask_all:
            is_mask = True

        mode_key = (
            "GLASS" if is_glass else (
                "GLOW" if is_glow else (
                    "BLEND_TEX" if is_blend_tex else ("MASK" if is_mask else "OPAQUE")
                )
            )
        )
        mkey = (mat_name, tlow, mode_key)
        if mkey in mat_cache:
            return mat_cache[mkey]

        mat: dict = {"name": mat_name, "pbrMetallicRoughness": {}}
        pbr = mat["pbrMetallicRoughness"]
        repeat = uv_max_abs > 1.05

        if is_glass:
            pbr["baseColorFactor"] = [0.22, 0.34, 0.42, 0.48]
            pbr["metallicFactor"] = 0.15
            pbr["roughnessFactor"] = 0.10
            mat["alphaMode"] = "BLEND"
            mat["doubleSided"] = True
            alpha_modes_used.add("BLEND")
        elif is_glow:
            tidx = get_texture_idx(tex_spec, keep_alpha=True, repeat=False, dilate=False, glow=True)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
                mat["emissiveTexture"] = {"index": tidx}
                mat["emissiveFactor"] = [0.9, 0.85, 0.65]
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.25
            mat["alphaMode"] = "BLEND"
            mat["doubleSided"] = True
            alpha_modes_used.add("BLEND")
        elif is_blend_tex:
            tidx = get_texture_idx(tex_spec, keep_alpha=True, repeat=repeat, dilate=True)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.92
            mat["alphaMode"] = "BLEND"
            mat["doubleSided"] = True
            alpha_modes_used.add("BLEND")
        elif is_mask:
            tidx = get_texture_idx(tex_spec, keep_alpha=True, repeat=repeat, dilate=True)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            pbr["metallicFactor"] = 0.0
            pbr["roughnessFactor"] = 0.86
            mat["alphaMode"] = "MASK"
            mat["alphaCutoff"] = 0.45
            mat["doubleSided"] = True
            alpha_modes_used.add("MASK")
        else:
            tidx = get_texture_idx(tex_spec, keep_alpha=False, repeat=repeat, dilate=False)
            if tidx is not None:
                pbr["baseColorTexture"] = {"index": tidx}
            pbr["baseColorFactor"] = [1.0, 1.0, 1.0, 1.0]
            is_metal = any(k in mn for k in ("lamp", "light", "bus_stop", "metal", "helicopter"))
            pbr["metallicFactor"] = 0.35 if is_metal else 0.04
            pbr["roughnessFactor"] = 0.45 if is_metal else 0.82
            if double_sided_all:
                mat["doubleSided"] = True
            alpha_modes_used.add("OPAQUE")

        idx = len(materials)
        materials.append(mat)
        mat_cache[mkey] = idx
        return idx

    gltf_meshes: List[dict] = []
    gltf_nodes: List[dict] = []
    total_verts = 0
    total_tris = 0

    for p in parts:
        v = p["verts"].astype(np.float32)
        ind = p["indices"].astype(np.uint32)
        n = p["norms"]
        if n is None:
            n = compute_smooth_normals(v, ind)
        else:
            n = n.astype(np.float32)
            nl = np.linalg.norm(n, axis=1, keepdims=True)
            n = np.where(nl > 1e-6, n / nl, np.array([0.0, 1.0, 0.0], np.float32))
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
        bv_n = add_bv(n.tobytes(), target=34962)
        attrs["NORMAL"] = add_acc(bv_n, 5126, len(n), "VEC3")
        uv_max_abs = 0.0
        if p["uv0"] is not None:
            uv = p["uv0"].astype(np.float32)
            uv_max_abs = float(np.abs(uv).max()) if len(uv) else 0.0
            bv_uv = add_bv(uv.tobytes(), target=34962)
            attrs["TEXCOORD_0"] = add_acc(bv_uv, 5126, len(uv), "VEC2")
        bv_i = add_bv(ind.tobytes(), target=34963)
        acc_i = add_acc(bv_i, 5125, len(ind), "SCALAR")

        mat_idx = get_material_idx(p["material"], p["diffuse_tex"], uv_max_abs)
        mesh_idx = len(gltf_meshes)
        gltf_meshes.append(
            {
                "name": p["name"],
                "primitives": [{"attributes": attrs, "indices": acc_i, "material": mat_idx}],
            }
        )
        node_dict: dict = {"name": p["name"], "mesh": mesh_idx}
        if "translation" in p:
            node_dict["translation"] = [float(x) for x in p["translation"]]
        gltf_nodes.append(node_dict)
        total_verts += len(v)
        total_tris += len(ind) // 3

    gltf = {
        "asset": {"version": "2.0", "generator": "extract_a8_env_props.py"},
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
        "file": out_glb.name,
        "bytes": total_len,
        "size_kb": round(total_len / 1024.0, 1),
        "verts": total_verts,
        "tris": total_tris,
        "parts": len(parts),
        "images": len(images),
        "textures_info": embedded_tex_info,
        "alpha_modes": sorted(alpha_modes_used),
        "dims_m": [round(float(x), 3) for x in dims],
        "y_range": [round(float(final_v[:, 1].min()), 4), round(float(final_v[:, 1].max()), 4)],
        "recommended_embed_m": embed_m,
    }


def collect_pig_parts(
    pig_path: Path,
    zstd: Zstd06,
    opts: Optional[dict] = None,
    palm_frond_png: Optional[Path] = None,
) -> List[dict]:
    opts = opts or {}
    skip_mats = {s.lower() for s in opts.get("skip_mats", set())} | SKIP_MAT_NAMES
    nodes, objects = parse_pig_env(pig_path, zstd)
    parts: List[dict] = []
    for obj in objects:
        name = obj["name"]
        if name.lower() in SKIP_MAT_NAMES:
            continue
        lods = sorted(obj["lods"], key=lambda x: x[0])
        if not lods:
            continue
        _, meshes = lods[0]
        wm = nodes[obj["node_id"]]["world"]
        rot = wm[:3, :3].astype(np.float32)
        trans = wm[:3, 3].astype(np.float32)
        for mi, m in enumerate(meshes):
            mn = m["material"].lower()
            if mn in skip_mats:
                continue
            diff = pick_diffuse_texture(m["textures"])
            if opts.get("palm_patch"):
                if "bark" in mn:
                    diff = "rio_bark_df.tga"
                elif "leaf" in mn and palm_frond_png is not None:
                    diff = str(palm_frond_png)
            v_a8 = m["verts"] @ rot.T + trans
            n_a8 = m["norms"] @ rot.T if m["norms"] is not None else None
            uv = m["uv0"].copy() if m["uv0"] is not None else None
            v_a8, n_a8, uv, idx = compact_mesh(v_a8, n_a8, uv, m["indices"])
            if len(idx) == 0:
                continue
            v_g = v_a8 @ A8_TO_SHOWCASE_MAT.T
            n_g = n_a8 @ A8_TO_SHOWCASE_MAT.T if n_a8 is not None else None
            parts.append(
                {
                    "name": f"{name}_{m['material']}_{mi}",
                    "material": m["material"],
                    "diffuse_tex": diff,
                    "verts": v_g,
                    "norms": n_g,
                    "uv0": uv,
                    "indices": idx,
                }
            )
    return parts


def extract_connected_components(parts: List[dict], snap_m: float = 0.12) -> List[List[dict]]:
    """Split a merged scene mesh into connected components across materials using vertex snapping."""
    all_v = np.vstack([p["verts"] for p in parts])
    offsets = []
    cur = 0
    for p in parts:
        offsets.append(cur)
        cur += len(p["verts"])
    keys = np.round(all_v / snap_m).astype(np.int64)
    uf = list(range(len(all_v)))

    def find(x: int) -> int:
        while uf[x] != x:
            uf[x] = uf[uf[x]]
            x = uf[x]
        return x

    def union(a: int, b: int) -> None:
        ra, rb = find(a), find(b)
        if ra != rb:
            uf[rb] = ra

    kmap: Dict[Tuple[int, int, int], int] = {}
    for i in range(len(all_v)):
        k = (int(keys[i, 0]), int(keys[i, 1]), int(keys[i, 2]))
        prev = kmap.get(k)
        if prev is not None:
            union(i, prev)
        else:
            kmap[k] = i
    for p, voff in zip(parts, offsets):
        tris = p["indices"].reshape(-1, 3) + voff
        for t in tris:
            union(int(t[0]), int(t[1]))
            union(int(t[1]), int(t[2]))

    comp_tris: Dict[int, Dict[int, List[int]]] = {}
    for pi, (p, voff) in enumerate(zip(parts, offsets)):
        tris = p["indices"].reshape(-1, 3)
        for ti, t in enumerate(tris):
            r = find(int(t[0]) + voff)
            pm = comp_tris.setdefault(r, {})
            pm.setdefault(pi, []).append(ti)

    results: List[Tuple[int, List[dict]]] = []
    for _root, pm in comp_tris.items():
        sub_parts: List[dict] = []
        tri_sum = 0
        for pi, t_idxs in pm.items():
            p = parts[pi]
            tris = p["indices"].reshape(-1, 3)[t_idxs].reshape(-1)
            cv, cn, cuv, cind = compact_mesh(p["verts"], p["norms"], p["uv0"], tris)
            tri_sum += len(cind) // 3
            sub_parts.append(
                {
                    "name": p["name"],
                    "material": p["material"],
                    "diffuse_tex": p["diffuse_tex"],
                    "verts": cv,
                    "norms": cn,
                    "uv0": cuv,
                    "indices": cind,
                }
            )
        results.append((tri_sum, sub_parts))
    results.sort(key=lambda x: -x[0])
    return [sp for _, sp in results]


def export_env_hq_textures(
    tex_index: Dict[str, Path],
    work_dir: Path,
    out_dir: Path,
    zstd: Zstd06,
    astcenc: Path,
    max_px: int = 512,
) -> List[dict]:
    out_dir.mkdir(parents=True, exist_ok=True)
    records = []
    for dst_name, src_name, desc_zh in ENV_HQ_TEX_SPECS:
        src = tex_index.get(src_name.lower())
        if src is None:
            print(f"  WARN: missing env_hq source {src_name}")
            continue
        raw_png = work_dir / f"{src.stem}_raw.png"
        decode_pvr_any_to_png(src, raw_png, zstd, astcenc)
        im = Image.open(raw_png).convert("RGB")
        orig_sz = im.size
        if max(im.size) > max_px:
            scale = max_px / float(max(im.size))
            im = im.resize(
                (max(4, int(round(im.size[0] * scale))), max(4, int(round(im.size[1] * scale)))),
                Image.Resampling.LANCZOS,
            )
        dst = out_dir / dst_name
        im.save(dst, optimize=True)
        arr = np.asarray(im, dtype=np.float32)
        lr = float(np.abs(arr[:, 0] - arr[:, -1]).mean())
        tb = float(np.abs(arr[0, :] - arr[-1, :]).mean())
        records.append(
            {
                "file": dst_name,
                "source_tga": src_name,
                "orig_size": list(orig_sz),
                "size": list(im.size),
                "size_kb": round(dst.stat().st_size / 1024.0, 1),
                "seam_l1_lr_tb": [round(lr, 1), round(tb, 1)],
                "usage_zh": desc_zh,
            }
        )
        print(f"  TEX {dst_name:30s} {im.size[0]}x{im.size[1]} {records[-1]['size_kb']:6.1f}KB seam=({lr:4.1f},{tb:4.1f}) <- {src_name}")
    manifest_path = out_dir / "env_hq_manifest.json"
    manifest_path.write_text(json.dumps(records, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return records


def slice_parts_by_box(
    parts: List[dict],
    x_range: Tuple[float, float],
    y_range: Tuple[float, float],
    z_range: Tuple[float, float],
    include_mats: Optional[Set[str]] = None,
    exclude_mats: Optional[Set[str]] = None,
) -> List[dict]:
    """Keep triangles whose centroids lie inside a 3D bounding box (with optional material filter)."""
    out: List[dict] = []
    inc = {m.lower() for m in include_mats} if include_mats else None
    exc = {m.lower() for m in exclude_mats} if exclude_mats else set()
    for p in parts:
        mn = p["material"].lower()
        if inc is not None and mn not in inc:
            continue
        if mn in exc:
            continue
        tris = p["indices"].reshape(-1, 3)
        cent = p["verts"][tris].mean(axis=1)
        m = (
            (cent[:, 0] >= x_range[0])
            & (cent[:, 0] <= x_range[1])
            & (cent[:, 1] >= y_range[0])
            & (cent[:, 1] <= y_range[1])
            & (cent[:, 2] >= z_range[0])
            & (cent[:, 2] <= z_range[1])
        )
        if not m.any():
            continue
        sub_ind = tris[m].reshape(-1)
        cv, cn, cuv, cind = compact_mesh(p["verts"], p["norms"], p["uv0"], sub_ind)
        out.append(
            {
                "name": p["name"],
                "material": p["material"],
                "diffuse_tex": p["diffuse_tex"],
                "verts": cv,
                "norms": cn,
                "uv0": cuv,
                "indices": cind,
            }
        )
    return out


def export_curated_buildings(
    models_dir: Path,
    tex_dir: Path,
    tex_index: Dict[str, Path],
    work_dir: Path,
    out_dir: Path,
    zstd: Zstd06,
    astcenc: Path,
) -> List[dict]:
    """Extract curated complete standalone buildings (360-degree closed, flat base y=0)."""
    out_dir.mkdir(parents=True, exist_ok=True)
    results = []

    # 1. Modern coastal resort hotel (Rio area 006 hotel tower, stripped of rocks/skybridge/ground lanterns)
    rio_hotel_parts = collect_pig_parts(models_dir / "rio_area_006_hotel.pig", zstd)
    hotel_clean = slice_parts_by_box(
        rio_hotel_parts,
        x_range=(558.0, 642.0),
        y_range=(0.0, 90.0),
        z_range=(-45.0, 26.0),
        include_mats={"rio_city_buildings_002", "rio_city_buildings_003", "san_atlas_horiz_tiles"},
    )
    st = export_parts_to_glb(
        hotel_clean, tex_dir, tex_index, work_dir, out_dir / "bldg_coastal_hotel.glb", zstd, astcenc, max_tex_px=512
    )
    st.update({
        "id": "bldg_coastal_hotel",
        "source_pig": "rio_area_006_hotel.pig",
        "category": "building",
        "usage_zh": "现代滨海度假酒店高层（环岛路/会展/鹭江道天际线）",
        "notes": "已剔除周边碎石与空中连廊，仅保留主塔楼完整体量",
    })
    results.append(st)
    print(f"  BLDG bldg_coastal_hotel.glb | {st['size_kb']:6.1f}KB | t={st['tris']:4d} | dims={st['dims_m']}")

    # 2. Modern white residential high-rise (Rio area 001 comp 6)
    r1_parts = collect_pig_parts(models_dir / "rio_area_001_levelshapes.pig", zstd)
    r1_comps = extract_connected_components(r1_parts, snap_m=0.15)
    for comp in r1_comps:
        vv = np.vstack([p["verts"] for p in comp])
        d = vv.max(0) - vv.min(0)
        tt = sum(len(p["indices"]) // 3 for p in comp)
        if 220 <= tt <= 280 and d[1] > 40.0:
            st = export_parts_to_glb(
                comp, tex_dir, tex_index, work_dir, out_dir / "bldg_highrise_white.glb", zstd, astcenc, max_tex_px=512
            )
            st.update({
                "id": "bldg_highrise_white",
                "source_pig": "rio_area_001_levelshapes.pig",
                "category": "building",
                "usage_zh": "现代白色高层公寓/办公楼（市区建筑群）",
                "notes": "从 rio_area_001_levelshapes 拆出的单体高层塔楼",
            })
            results.append(st)
            print(f"  BLDG bldg_highrise_white.glb | {st['size_kb']:6.1f}KB | t={st['tris']:4d} | dims={st['dims_m']}")
            break

    # 3. Traditional Chinese village house & red-pillar pavilion (spatial box around roof comps)
    vb_parts = collect_pig_parts(models_dir / "chn_area_11_villageb_levelshapes.pig", zstd)
    vb_comps = extract_connected_components(vb_parts, snap_m=0.12)
    bldg_boxes = [
        (
            "bldg_chn_house",
            vb_comps[0],
            (-12.0, 2.0),
            "中式传统庭院宅屋（南普陀/山村/景区建筑）",
            "按屋顶包围盒聚合墙体与屋檐形成的完整合院建筑",
        ),
        (
            "bldg_chn_pavilion",
            vb_comps[4],
            (-12.0, 2.0),
            "中式红柱重檐亭阁/塔楼（公园/寺庙地标）",
            "按屋顶包围盒聚合红木立柱与青瓦三层重檐屋顶",
        ),
    ]
    for bid, roof_comp, (dy_lo, dy_hi), usage_zh, notes in bldg_boxes:
        rv = np.vstack([p["verts"] for p in roof_comp])
        bparts = slice_parts_by_box(
            vb_parts,
            x_range=(float(rv[:, 0].min()) - 0.8, float(rv[:, 0].max()) + 0.8),
            y_range=(float(rv[:, 1].min()) + dy_lo, float(rv[:, 1].max()) + dy_hi),
            z_range=(float(rv[:, 2].min()) - 0.8, float(rv[:, 2].max()) + 0.8),
        )
        if not bparts:
            continue
        st = export_parts_to_glb(
            bparts, tex_dir, tex_index, work_dir, out_dir / f"{bid}.glb", zstd, astcenc, max_tex_px=256
        )
        st.update({
            "id": bid,
            "source_pig": "chn_area_11_villageb_levelshapes.pig",
            "category": "building",
            "usage_zh": usage_zh,
            "notes": notes,
        })
        results.append(st)
        print(f"  BLDG {bid}.glb       | {st['size_kb']:6.1f}KB | t={st['tris']:4d} | dims={st['dims_m']}")

    return results


def export_building_candidates(
    models_dir: Path,
    tex_dir: Path,
    tex_index: Dict[str, Path],
    work_dir: Path,
    out_dir: Path,
    zstd: Zstd06,
    astcenc: Path,
) -> List[dict]:
    """Export promising building candidates from complex/levelshape pigs for visual review."""
    out_dir.mkdir(parents=True, exist_ok=True)
    exported = []

    # 1. Whole skyscraper cluster from Dubai far buildings (compact, sleek glass towers)
    dub_parts = collect_pig_parts(models_dir / "dub_area_11_far_buildings.pig", zstd)
    st = export_parts_to_glb(
        dub_parts, tex_dir, tex_index, work_dir, out_dir / "bldg_dub_cluster.glb", zstd, astcenc, max_tex_px=512
    )
    print(f"  BLDG bldg_dub_cluster.glb | {st['size_kb']}KB | t={st['tris']} | dims={st['dims_m']}")
    exported.append(st)

    # 2. Separate clean standalone twin tower from Dubai
    dub_comps = extract_connected_components(dub_parts, snap_m=0.15)
    if dub_comps:
        st = export_parts_to_glb(
            dub_comps[0], tex_dir, tex_index, work_dir, out_dir / "bldg_dub_tower.glb", zstd, astcenc, max_tex_px=512
        )
        print(f"  BLDG bldg_dub_tower.glb   | {st['size_kb']}KB | t={st['tris']} | dims={st['dims_m']}")
        exported.append(st)

    # 3. Rio hotel complex (check whole vs tallest component)
    rio_hotel_parts = collect_pig_parts(models_dir / "rio_area_006_hotel.pig", zstd)
    st = export_parts_to_glb(
        rio_hotel_parts, tex_dir, tex_index, work_dir, out_dir / "bldg_rio_hotel_full.glb", zstd, astcenc, max_tex_px=512
    )
    print(f"  BLDG bldg_rio_hotel_full.glb | {st['size_kb']}KB | t={st['tris']} | dims={st['dims_m']}")
    exported.append(st)

    rio_hotel_comps = extract_connected_components(rio_hotel_parts, snap_m=0.15)
    for idx, comp in enumerate(rio_hotel_comps[:5]):
        vv = np.vstack([p["verts"] for p in comp])
        d = vv.max(0) - vv.min(0)
        tt = sum(len(p["indices"]) // 3 for p in comp)
        if tt >= 100 and max(d) < 90:
            nm = f"bldg_rio_hotel_c{idx}.glb"
            st = export_parts_to_glb(comp, tex_dir, tex_index, work_dir, out_dir / nm, zstd, astcenc, max_tex_px=512)
            print(f"  BLDG {nm:24s} | {st['size_kb']}KB | t={st['tris']} | dims={st['dims_m']}")
            exported.append(st)

    # 4. Chinese traditional village houses (villageB & villageA)
    for tag, pig_name in [("va", "chn_area_11_villagea_levelshapes.pig"), ("vb", "chn_area_11_villageb_levelshapes.pig")]:
        parts = collect_pig_parts(models_dir / pig_name, zstd)
        comps = extract_connected_components(parts, snap_m=0.12)
        saved = 0
        for idx, comp in enumerate(comps):
            vv = np.vstack([p["verts"] for p in comp])
            d = vv.max(0) - vv.min(0)
            tt = sum(len(p["indices"]) // 3 for p in comp)
            mats = sorted({p["material"].lower() for p in comp})
            # Filter standalone house/pavilion sizes (skip giant ground/roads)
            if tt < 150 or max(d[0], d[2]) > 35.0 or min(d[0], d[2]) < 4.0 or d[1] < 4.5 or d[1] > 22.0:
                continue
            if not any("roof" in m for m in mats):
                continue
            nm = f"bldg_chn_{tag}_c{idx}.glb"
            st = export_parts_to_glb(comp, tex_dir, tex_index, work_dir, out_dir / nm, zstd, astcenc, max_tex_px=512)
            print(f"  BLDG {nm:24s} | {st['size_kb']}KB | t={st['tris']} | dims={st['dims_m']} mats={mats}")
            exported.append(st)
            saved += 1
            if saved >= 4:
                break

    # 5. Rio city buildings from rio_area_001_levelshapes
    r1_parts = collect_pig_parts(models_dir / "rio_area_001_levelshapes.pig", zstd)
    r1_comps = extract_connected_components(r1_parts, snap_m=0.15)
    saved = 0
    for idx, comp in enumerate(r1_comps):
        vv = np.vstack([p["verts"] for p in comp])
        d = vv.max(0) - vv.min(0)
        tt = sum(len(p["indices"]) // 3 for p in comp)
        mats = sorted({p["material"].lower() for p in comp})
        if tt < 180 or max(d[0], d[2]) > 65.0 or min(d[0], d[2]) < 15.0 or d[1] < 15.0:
            continue
        if not any("buildings" in m for m in mats) or any("sambadrome" in m for m in mats):
            continue
        nm = f"bldg_rio_city_c{idx}.glb"
        st = export_parts_to_glb(comp, tex_dir, tex_index, work_dir, out_dir / nm, zstd, astcenc, max_tex_px=512)
        print(f"  BLDG {nm:24s} | {st['size_kb']}KB | t={st['tris']} | dims={st['dims_m']} mats={mats}")
        exported.append(st)
        saved += 1
        if saved >= 3:
            break

    return exported


def _split_part_spatial_clusters(part: dict, pad_m: float = 15.0) -> List[dict]:
    """Split a merged prop part (e.g. multiple balloons/paragliders) into centered standalone parts."""
    v = part["verts"]
    tris = part["indices"].reshape(-1, 3)
    tc = v[tris].mean(axis=1)
    used = np.zeros(len(tris), dtype=bool)
    out: List[dict] = []
    for i in range(len(tris)):
        if used[i]:
            continue
        mask = np.zeros(len(tris), dtype=bool)
        mask[i] = True
        while True:
            pts = tc[mask]
            mn, mx = pts.min(0) - pad_m, pts.max(0) + pad_m
            cand = (~mask) & np.all((tc >= mn) & (tc <= mx), axis=1)
            if not cand.any():
                break
            mask |= cand
        used |= mask
        sub_ind = tris[mask].reshape(-1)
        cv, cn, cuv, cind = compact_mesh(part["verts"], part["norms"], part["uv0"], sub_ind)
        cx = 0.5 * (float(cv[:, 0].min()) + float(cv[:, 0].max()))
        cy = float(cv[:, 1].min())
        cz = 0.5 * (float(cv[:, 2].min()) + float(cv[:, 2].max()))
        cv = cv - np.array([cx, cy, cz], dtype=np.float32)
        out.append(
            {
                "name": f"{part['name']}_c{len(out)}",
                "material": part["material"],
                "diffuse_tex": part["diffuse_tex"],
                "verts": cv,
                "norms": cn,
                "uv0": cuv,
                "indices": cind,
            }
        )
    return out


def _rot_y_neg90(v: np.ndarray) -> np.ndarray:
    """Rotate -90 deg around Y (+X -> -Z, +Z -> +X) with det=+1 (preserves CCW winding)."""
    out = np.empty_like(v)
    out[:, 0] = v[:, 2]
    out[:, 1] = v[:, 1]
    out[:, 2] = -v[:, 0]
    return out


def export_scenic_pack(
    models_dir: Path,
    tex_dir: Path,
    tex_index: Dict[str, Path],
    work_dir: Path,
    out_dir: Path,
    zstd: Zstd06,
    astcenc: Path,
) -> List[dict]:
    """Export Asphalt 8 sky atmosphere, distant mountain/island panoramas, and trackside race props."""
    out_dir.mkdir(parents=True, exist_ok=True)
    results: List[dict] = []

    def rec(st: dict, oid: str, src_pig: str, cat: str, usage_zh: str, notes: str) -> None:
        st.update({"id": oid, "source_pig": src_pig, "category": cat, "usage_zh": usage_zh, "notes": notes})
        results.append(st)
        print(
            f"  SCENIC {oid:24s} | {st['size_kb']:6.1f}KB | v={st['verts']:4d} t={st['tris']:4d} "
            f"| parts={st['parts']} | dims={st['dims_m']} | alpha={st['alpha_modes']}"
        )

    # 1. Hot Air Balloons (8 distinct balloons split into 2 texture-sharing packs)
    fb_parts = collect_pig_parts(models_dir / "ice_prop_flyballoons.pig", zstd)
    for idx, (oid, usage) in enumerate(
        [
            ("sky_balloons_a", "彩色热气球组合 A（4款：火焰/方格旗/彩虹/星条，共享单图集）"),
            ("sky_balloons_b", "彩色热气球组合 B（4款：绿标/蓝旗/霓虹条/红箭，共享单图集）"),
        ]
    ):
        if idx >= len(fb_parts):
            continue
        clusters = _split_part_spatial_clusters(fb_parts[idx], pad_m=18.0)
        for ci, c in enumerate(clusters):
            c["name"] = f"Balloon_{ci}"
        st = export_parts_to_glb(
            clusters,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / f"{oid}.glb",
            zstd,
            astcenc,
            max_tex_px=512,
            opts={"keep_origin": True, "force_opaque": True, "double_sided_all": True},
        )
        rec(st, oid, "ice_prop_flyballoons.pig", "sky", usage, "4只独立居中节点 Balloon_0..3 共享1张512px图集")

    # 2. Paragliders (4 distinct colorful paragliders sharing 1x 256px atlas)
    pg_parts = collect_pig_parts(models_dir / "alp_prop_parachutes.pig", zstd)
    if pg_parts:
        clusters = _split_part_spatial_clusters(pg_parts[0], pad_m=10.0)
        for ci, c in enumerate(clusters):
            c["name"] = f"Paraglider_{ci}"
        st = export_parts_to_glb(
            clusters,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "sky_paragliders.glb",
            zstd,
            astcenc,
            max_tex_px=256,
            opts={"keep_origin": True, "force_mask_all": True, "double_sided_all": True},
        )
        rec(st, "sky_paragliders", "alp_prop_parachutes.pig", "sky", "海滨山地滑翔伞（4款共享256px贴图）", "Paraglider_0..3 居中节点")

    # 3. Patrolling Helicopter with exact rotor hub pivots (nose faces -Z for Godot looking_at)
    heli_raw = collect_pig_parts(models_dir / "prop_helicopter_biggood.pig", zstd)
    if len(heli_raw) >= 3:
        fuse_raw = next(p for p in heli_raw if "ChopChop" not in p["name"])
        tail_raw = next(p for p in heli_raw if "BACK" in p["name"])
        top_raw = next(p for p in heli_raw if "TOP" in p["name"])

        fuse_v = _rot_y_neg90(fuse_raw["verts"])
        fuse_n = _rot_y_neg90(fuse_raw["norms"]) if fuse_raw["norms"] is not None else None
        ref_cx = 0.5 * (float(fuse_v[:, 0].min()) + float(fuse_v[:, 0].max()))
        ref_cy = float(fuse_v[:, 1].min())
        ref_cz = 0.5 * (float(fuse_v[:, 2].min()) + float(fuse_v[:, 2].max()))
        ref_off = np.array([ref_cx, ref_cy, ref_cz], dtype=np.float32)

        def prep_heli_part(raw: dict, node_name: str, local_pivot: bool) -> dict:
            vv = _rot_y_neg90(raw["verts"]) - ref_off
            nn = _rot_y_neg90(raw["norms"]) if raw["norms"] is not None else None
            d = {
                "name": node_name,
                "material": raw["material"],
                "diffuse_tex": raw["diffuse_tex"],
                "norms": nn,
                "uv0": raw["uv0"],
                "indices": raw["indices"],
            }
            if local_pivot:
                piv = 0.5 * (vv.min(axis=0) + vv.max(axis=0))
                d["verts"] = (vv - piv).astype(np.float32)
                d["translation"] = [float(x) for x in piv]
            else:
                d["verts"] = vv.astype(np.float32)
            return d

        heli_nodes = [
            prep_heli_part(fuse_raw, "Fuselage", False),
            prep_heli_part(top_raw, "RotorTop", True),
            prep_heli_part(tail_raw, "RotorTail", True),
        ]
        st = export_parts_to_glb(
            heli_nodes,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "sky_helicopter.glb",
            zstd,
            astcenc,
            max_tex_px=512,
            opts={"keep_origin": True, "force_opaque": True},
        )
        rec(st, "sky_helicopter", "prop_helicopter_biggood.pig", "sky", "红白巡航直升机（主旋翼/尾桨独立可旋转）", "机头朝 -Z，RotorTop 绕 Y 旋转，RotorTail 绕 X 旋转")

    # 4. Soaring Coastal Seagull (vulture mesh + bright white dove_bird_animals_df texture, nose -Z)
    bird_raw = [p for p in collect_pig_parts(models_dir / "vulture.pig", zstd) if p["material"].lower() == "buitraco"]
    if bird_raw:
        bp = bird_raw[0]
        bv = _rot_y_neg90(bp["verts"])
        bn = _rot_y_neg90(bp["norms"]) if bp["norms"] is not None else None
        bp["name"] = "Seagull"
        bp["verts"] = bv
        bp["norms"] = bn
        bp["diffuse_tex"] = "dove_bird_animals_df.tga"
        st = export_parts_to_glb(
            [bp],
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "sky_seagull.glb",
            zstd,
            astcenc,
            max_tex_px=256,
            opts={"force_opaque": True, "double_sided_all": True},
        )
        rec(st, "sky_seagull", "vulture.pig", "sky", "海面盘旋海鸥（使用 dove 浅色羽翼贴图）", "机头朝 -Z，翼展 2.2m")

    # 5. 3D Layered Clouds (split connected cloud cards sharing 1x 256px RGBA PNG)
    cl_parts = collect_pig_parts(models_dir / "rio_clouds_1_a.pig", zstd)
    cl_comps = extract_connected_components(cl_parts, snap_m=1.0)
    cloud_nodes: List[dict] = []
    for idx, comp in enumerate(cl_comps):
        p = comp[0]
        vv = p["verts"]
        cx = 0.5 * (float(vv[:, 0].min()) + float(vv[:, 0].max()))
        cy = float(vv[:, 1].min())
        cz = 0.5 * (float(vv[:, 2].min()) + float(vv[:, 2].max()))
        p["verts"] = (vv - np.array([cx, cy, cz], dtype=np.float32)).astype(np.float32)
        p["name"] = f"Cloud_{idx}"
        cloud_nodes.append(p)
    if cloud_nodes:
        st = export_parts_to_glb(
            cloud_nodes,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "sky_clouds.glb",
            zstd,
            astcenc,
            max_tex_px=256,
            opts={
                "keep_origin": True,
                "blend_mats": {"rio_area_010_clouds", "rio_area_010_clouds_far"},
                "double_sided_all": True,
            },
        )
        rec(st, "sky_clouds", "rio_clouds_1_a.pig", "sky", "3D 低空立体云片（6片共享1张256px透明图）", "alphaMode=BLEND")

    # 6. Offshore Background 3D Islands (2 low-poly islands from gar_2015_islands_background.pig)
    isl_raw = collect_pig_parts(models_dir / "gar_2015_islands_background.pig", zstd)
    isl_comps = extract_connected_components(isl_raw, snap_m=1.0)
    isl_nodes: List[dict] = []
    for idx, comp in enumerate(isl_comps):
        p = comp[0]
        vv = p["verts"]
        cx = 0.5 * (float(vv[:, 0].min()) + float(vv[:, 0].max()))
        cy = float(vv[:, 1].min())
        cz = 0.5 * (float(vv[:, 2].min()) + float(vv[:, 2].max()))
        p["verts"] = (vv - np.array([cx, cy, cz], dtype=np.float32)).astype(np.float32)
        p["name"] = f"Island_{idx}"
        isl_nodes.append(p)
    if isl_nodes:
        st = export_parts_to_glb(
            isl_nodes,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "sky_islands_bg.glb",
            zstd,
            astcenc,
            max_tex_px=512,
            opts={"keep_origin": True, "force_opaque": True},
        )
        rec(st, "sky_islands_bg", "gar_2015_islands_background.pig", "horizon", "远海3D海岛群（2座独立低面海岛共享512px图）", "Island_0 / Island_1 居中底面 y=0")

    # 7. Subtropical Chinese Green Mountain Panoramas (4 ridges from chn_panorama.pig)
    pano_raw = collect_pig_parts(models_dir / "chn_panorama.pig", zstd)
    pano_comps = extract_connected_components(pano_raw, snap_m=5.0)
    pano_nodes: List[dict] = []
    for idx, comp in enumerate(pano_comps[:4]):
        all_cv = np.vstack([p["verts"] for p in comp])
        cx = 0.5 * (float(all_cv[:, 0].min()) + float(all_cv[:, 0].max()))
        cy = float(all_cv[:, 1].min())
        cz = 0.5 * (float(all_cv[:, 2].min()) + float(all_cv[:, 2].max()))
        off = np.array([cx, cy, cz], dtype=np.float32)
        for pi, p in enumerate(comp):
            p["verts"] = (p["verts"] - off).astype(np.float32)
            suffix = "alpha" if "alpha" in p["material"].lower() else "solid"
            p["name"] = f"MtnRidge_{idx}_{suffix}"
            pano_nodes.append(p)
    if pano_nodes:
        st = export_parts_to_glb(
            pano_nodes,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "sky_mtn_panoramas.glb",
            zstd,
            astcenc,
            max_tex_px=512,
            opts={
                "keep_origin": True,
                "mask_mats": {"panoramas_merged_alpha"},
                "double_sided_all": True,
            },
        )
        rec(st, "sky_mtn_panoramas", "chn_panorama.pig", "horizon", "亚热带远景青绿山脉剪影（4组山脊共享1张512px图）", "MtnRidge_0..3 居中底面 y=0")

    # 8. Trackside Race Hardware: Concrete Red/White Barrier, Steel Mesh Fence, Festive Vertical Banner
    cb_parts = collect_pig_parts(models_dir / "tok_propunbreak_concretebarrier01.pig", zstd)
    if cb_parts:
        st = export_parts_to_glb(
            cb_parts,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "race_barrier_concrete.glb",
            zstd,
            astcenc,
            max_tex_px=256,
            opts={"force_opaque": True},
        )
        rec(st, "race_barrier_concrete", "tok_propunbreak_concretebarrier01.pig", "track", "红白条纹赛道混凝土防撞墩（6.1m长）", "沿 Z 轴延伸，适合起终点与弯道外侧")

    gf_parts = [
        p
        for p in collect_pig_parts(models_dir / "gen_prop_break_grid_normal.pig", zstd)
        if "hideonbreak" in p["name"].lower()
    ]
    if gf_parts:
        st = export_parts_to_glb(
            gf_parts,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "race_barrier_fence.glb",
            zstd,
            astcenc,
            max_tex_px=256,
            opts={"force_opaque": True, "double_sided_all": True},
        )
        rec(st, "race_barrier_fence", "gen_prop_break_grid_normal.pig", "track", "赛事金属网格围栏（4.4m宽×3.1m高）", "仅保留完好态 HideOnBreak")

    bn_parts = collect_pig_parts(models_dir / "chn_prop_banner.pig", zstd)
    if bn_parts:
        st = export_parts_to_glb(
            bn_parts,
            tex_dir,
            tex_index,
            work_dir,
            out_dir / "race_banner_chn.glb",
            zstd,
            astcenc,
            max_tex_px=256,
            opts={"force_mask_all": True, "double_sided_all": True},
        )
        rec(st, "race_banner_chn", "chn_prop_banner.pig", "track", "中式竖幅赛事彩旗（起终点/观景节点装饰）", "alphaMode=MASK，双面渲染")

    scenic_manifest = out_dir / "scenic_props_manifest.json"
    scenic_manifest.write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    tot_kb = sum(r["bytes"] for r in results) / 1024.0
    print(f"Total scenic pack: {len(results)} files, {tot_kb:.1f} KB ({tot_kb/1024.0:.2f} MB)")
    return results


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--models-dir", type=Path, default=DEFAULT_MODELS_DIR)
    ap.add_argument("--tex-dir", type=Path, default=DEFAULT_TEX_DIR)
    ap.add_argument("--tools-dir", type=Path, default=DEFAULT_TOOLS_DIR)
    ap.add_argument("--work-dir", type=Path, required=True)
    ap.add_argument("--out-models", type=Path, default=DEFAULT_OUT_MODELS)
    ap.add_argument("--out-tex-hq", type=Path, default=DEFAULT_OUT_TEX_HQ)
    ap.add_argument("--bldg-cand-dir", type=Path, default=None)
    ap.add_argument("--export-buildings", action="store_true")
    ap.add_argument("--export-scenic", action="store_true")
    ap.add_argument("--skip-props", action="store_true")
    ap.add_argument("--skip-tex-hq", action="store_true")
    args = ap.parse_args()

    zstd_path, astcenc = _resolve_tool_paths(args.tools_dir)
    zstd = Zstd06(zstd_path)
    tex_index = {p.name.lower(): p for p in args.tex_dir.iterdir() if p.is_file()}
    args.work_dir.mkdir(parents=True, exist_ok=True)
    manifest: List[dict] = []

    if not args.skip_props:
        print("=== EXPORTING STANDALONE PROPS ===")
        palm_frond_png = build_palm_frond_png(args.tex_dir, tex_index, args.work_dir, zstd, astcenc)
        total_bytes = 0
        for out_id, pig_name, cat, max_px, usage_zh, notes, opts in PROP_SPECS:
            pig_path = args.models_dir / pig_name
            if not pig_path.exists():
                print(f"  MISSING {pig_name}")
                continue
            parts = collect_pig_parts(pig_path, zstd, opts=opts, palm_frond_png=palm_frond_png)
            out_glb = args.out_models / f"{out_id}.glb"
            st = export_parts_to_glb(
                parts=parts,
                tex_dir=args.tex_dir,
                tex_index=tex_index,
                work_dir=args.work_dir,
                out_glb=out_glb,
                zstd=zstd,
                astcenc=astcenc,
                max_tex_px=max_px,
                embed_m=float(opts.get("embed_m", 0.0)),
                opts=opts,
            )
            st.update(
                {
                    "id": out_id,
                    "source_pig": pig_name,
                    "category": cat,
                    "usage_zh": usage_zh,
                    "notes": notes,
                }
            )
            manifest.append(st)
            total_bytes += st["bytes"]
            print(
                f"  OK {out_id:22s} | {st['size_kb']:6.1f}KB | v={st['verts']:4d} t={st['tris']:4d} | "
                f"dims={st['dims_m']} | alpha={st['alpha_modes']}"
            )
        print(f"Total standalone props: {len(manifest)} files, {total_bytes/(1024*1024):.2f} MB")

    if args.export_buildings:
        print("\n=== EXPORTING CURATED BUILDINGS ===")
        b_recs = export_curated_buildings(
            args.models_dir, args.tex_dir, tex_index, args.work_dir, args.out_models, zstd, astcenc
        )
        manifest.extend(b_recs)
        tot_all = sum(r["bytes"] for r in manifest)
        print(f"Total props+buildings: {len(manifest)} files, {tot_all/(1024*1024):.2f} MB")

    if manifest:
        mpath = args.out_models / "env_props_manifest.json"
        mpath.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    if not args.skip_tex_hq:
        print("\n=== EXPORTING ENV_HQ TILED TEXTURES ===")
        recs = export_env_hq_textures(tex_index, args.work_dir, args.out_tex_hq, zstd, astcenc, max_px=512)
        tot_kb = sum(r["size_kb"] for r in recs)
        print(f"Total env_hq textures: {len(recs)} files, {tot_kb/1024.0:.2f} MB")

    if args.export_scenic:
        print("\n=== EXPORTING SCENIC & TRACKSIDE PACK ===")
        export_scenic_pack(
            args.models_dir, args.tex_dir, tex_index, args.work_dir, args.out_models, zstd, astcenc
        )

    if args.bldg_cand_dir is not None:
        print("\n=== EXPORTING BUILDING CANDIDATES FOR REVIEW ===")
        export_building_candidates(
            args.models_dir, args.tex_dir, tex_index, args.work_dir, args.bldg_cand_dir, zstd, astcenc
        )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
