#!/usr/bin/env python3
"""Cold build from tracked local inputs. Publish only checked outputs to the worktree."""
import json
import math
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
import zlib

import numpy as np
import shapely as sh
from shapely.geometry import LineString, Point

from xiamen_geo import ROOT
from build_woodland import verify as verify_woodland
from build_road_supports import ABUTMENT, DECK, DEFAULT_FILL, LEFT, PIER, RIGHT, cross_sections

HERE = Path(__file__).resolve().parent


def verify_crossings(parts):
    """Check actual undercrossings, including the skirt that hid Wucun."""
    def profile(wid):
        return LineString([(x, z, y) for r in sorted(parts[wid], key=lambda r: int(r["segment"].split(":")[1]))
                           for (x, z), y in zip(r["pts"], r["ys"])])

    # Each turning ramp passes under both decks close to an abutment.
    luling = (129281105, 127162248, 129281099, 472075004, 128159897, 128827191)
    houdaixi = (166552339, 127162258)
    hubin_west = (395908110, 307466292)
    for upper, lowers in ((127162217, luling), (127162216, luling),
                          (702327021, houdaixi), (702327023, houdaixi),
                          (177861892, hubin_west), (177861898, hubin_west)):
        deck = profile(upper)
        for lower in lowers:
            lane = profile(lower)
            crossing = deck.intersection(lane)
            assert crossing.geom_type == "Point" and not crossing.is_empty
            levels = [p.interpolate(p.project(crossing)).z for p in (deck, lane)]
            assert levels[0] - levels[1] >= 7., (upper, lower, levels)
    slip = profile(761095196)
    assert slip.coords[-1] in list(profile(702327023).coords)
    for wid in (128159859, 200728474):
        axis = profile(wid)
        crossed = 0
        for road in parts[652183069]:
            sections = cross_sections(road)
            for side in (0, 2):
                for i, (a, b) in enumerate(zip(sections[:-1, side], sections[1:, side])):
                    edge = LineString([a, b])
                    p = edge.intersection(axis)
                    if p.is_empty:
                        continue
                    depth = road.get("fill", DEFAULT_FILL)
                    if "depth_limits" in road:
                        depth = min(depth, road["depth_limits"][i]/100.)
                    bottom = min(road["ys"][i:i+2]) - depth
                    assert bottom >= axis.interpolate(axis.project(p)).z + 6., (wid, bottom)
                    crossed += 1
        assert crossed == 2, wid


def verify_street_connections(header, positions, indices, walls, segments):
    """Check the actual free-roam road mesh and barriers after float32 packing."""
    for key, (removed, heights) in header["roam_aprons"].items():
        size, protected = segments[key]
        assert not protected and removed == sorted(set(removed)), key
        assert all(0 <= i < size-1 for i in removed), key
        assert all(0 <= i < size and math.isfinite(y) for i, y in heights), key

    zhenhai = set()
    for x, z, _, _, wid in header["roam_openings"]:
        assert not walls.query(Point(x, z), "dwithin", distance=2.5).size, (wid, x, z)
        if math.dist((x, z), (-5172, 4513)) < 25:
            zhenhai.add(wid)
    assert zhenhai == {472081150, 1336352380}, zhenhai

    # Both directions of Zhenhai Road used to meet the sloping Lujiang
    # deck with one flat height each. Sample through both former ledges.
    triangles = positions[indices.reshape(-1, 3)].astype(float)
    faces = sh.STRtree(sh.polygons(triangles[:, :, ::2]))
    for start, end in [((-5182, 4525), (-5161, 4513)), ((-5183, 4514), (-5152, 4494))]:
        assert not walls.query(LineString([start, end]), "dwithin", distance=2.5).size
        heights = []
        for x, z in np.linspace(start, end, 81):
            hit = faces.query(Point(x, z), "intersects")
            assert hit.size, ("Missing road surface", x, z)
            t = triangles[hit[0]]
            plane = np.linalg.solve(np.c_[t[:, ::2], np.ones(3)], t[:, 1])
            heights.append(plane @ [x, z, 1.])
        assert np.max(abs(np.diff(heights))) < .15, (start, end)


def verify(directory, base):
    def load(name):
        return json.loads((directory / name).read_text())

    overview = load("xiamen_overview.json")
    for key in ("island_polygon", "islets", "beaches", "parks"):
        assert overview[key] == base[key]
    assert [x["pts"] for x in overview["lakes"]] == [x["pts"] for x in base["lakes"]]
    assert [x for x in overview["major_roads"] if x["class"] == "runway"] == base["major_roads"]
    places = overview["radar_places"]
    assert places == base["radar_places"]
    bounds = overview["bounds"]
    assert all(bounds["min_x"] <= x <= bounds["max_x"] and bounds["min_z"] <= z <= bounds["max_z"]
               for x, z in places.values())
    for lm in overview["landmarks"]:
        if lm["kind"] == "bg_island":
            continue
        caption = "演武大桥" if lm["kind"] == "home" else lm["name"]
        assert math.dist(places[caption], (lm["x"], lm["z"])) < 480, caption
    assert {"五通客运码头", "殿前", "江头", "文灶", "湖边水库", "龙虎北路"} <= places.keys()
    manifest = load("xiamen_manifest.json")
    assert 140 < manifest["island_area_km2"] < 141 and manifest["scale"] == 1
    hm = load("xiamen_heightmap.json")
    assert hm["vertical_scale"] == hm["horizontal_scale"] == 1
    assert (directory / "xiamen_heightmap.bin").stat().st_size == hm["width"] * hm["height"] * 4
    for island in overview["islets"]:
        assert all(hm["min_x"] <= x <= hm["max_x"] and hm["min_z"] <= z <= hm["max_z"]
                   for x, z in island["pts"])
    span_x, span_z = np.ptp(overview["island_polygon"], axis=0)
    assert 13300 < span_x < 13350 and 15050 < span_z < 15100
    # A street start needs room for an accelerating car, even on a narrow road.
    starts = {lm["name"]: lm["street"] for lm in overview["landmarks"] if "street" in lm}
    assert {"五缘湾", "厦门站", "胡里山炮台", "东渡港区", "观音山", "仙岳山"} <= starts.keys()
    assert any(lm.get("street") for lm in overview["landmarks"] if lm["kind"] == "airport")
    assert len(manifest["chunks"]) == manifest["counts"]["chunks"]
    assert sum(entry["bytes"] for entry in manifest["chunks"]) == manifest["total_chunk_bytes"]
    cleared = set()
    connected = set()
    seen = {}
    ramp_mouths = {}
    track = load("huandao_main_track.json")
    excluded = set(track["excluded_way_ids"])
    tunnel_ways = {}
    joins = {}
    surface_levels = {}
    # A split bridge, ramp or portal profile can silently detach a side
    # street even if the two ways still have a common XZ coordinate.
    links = ((177694926, 129281183), (177861873, 129281192),
             (472104816, 472104829), (431528750, 474164510),
             (773644008, 773644012), (1449314187, 1451413303))
    landings = {wid: set() for pair in links for wid in pair}
    mouths, surface_nodes = set(), set()
    approaches = {}
    crossings = {}
    dongdu = {}
    shared, medians = {}, {}
    for entry in manifest["chunks"]:
        path = directory / "chunks" / Path(entry["file"]).name
        assert path.stat().st_size == entry["bytes"]
        chunk = json.loads(path.read_text())
        for strip in chunk.get("medians", []):
            medians.setdefault(tuple(strip["ids"]), []).append(strip)
            assert all(end in ((3,) if strip["tunnel"] else (0, 1)) for end in strip["ends"])
            p = np.asarray(strip["sections"])
            assert np.all(np.diff(p[:, 0]) > .25) and np.isfinite(p).all()
            assert np.max(p[:, 0]) <= strip["length"]
            # Neither floor triangle may fold over or become a vertical step.
            a, b = p[:, 1:4], p[:, 4:7]
            for edge, gap in [(a, a[:-1]-b[:-1]), (b, a[1:]-b[1:])]:
                n = np.cross(np.diff(edge, axis=0), gap)
                assert np.all(n[:, 2] > .0001), strip["ids"]
                assert np.all(np.linalg.norm(n[:, :2], axis=1) < .18*n[:, 2]), strip["ids"]
        for road in chunk["roads"]:
            if road["id"] in (127162217, 127162216, 129281105, 127162248, 129281099, 472075004,
                              128159897, 128827191, 652183069, 128159859, 200728474,
                              702327021, 702327023, 166552339, 127162258, 761095196,
                              395908110, 307466292, 177861892, 177861898):
                crossings.setdefault(road["id"], []).append(road)
            if "depth_limits" in road:
                assert len(road["depth_limits"]) == len(road["pts"])-1
                assert all(isinstance(n, int) and n >= 0 for n in road["depth_limits"])
            assert len(road["ys"]) == len(road["pts"]) >= 2
            assert all(math.dist(a, b) >= 0.5 for a, b in zip(road["pts"], road["pts"][1:])), road["segment"]
            assert road["segment"] not in seen
            seen[road["segment"]] = (len(road["pts"]), road["bridge"] or road.get("preserve_y"))
            for pt, y in zip(road["pts"], road["ys"]):
                joins.setdefault((*pt, y), set()).add(road["segment"])
                # The island's surface ways share survey nodes at forks.
                # An underground crossing can legitimately reuse the same XZ.
                if not (road.get("tunnel") or road.get("stage_network") or road.get("backdrop_for_stage")):
                    lo, hi = surface_levels.get(tuple(pt), (y, y))
                    lo, hi = min(lo, y), max(hi, y)
                    assert hi-lo <= .13, ("Detached surface node", road["segment"], pt, lo, hi)
                    surface_levels[tuple(pt)] = (lo, hi)
                if road["id"] in landings:
                    landings[road["id"]].add((*pt, y))
            for k in road.get("portal_nodes", []):
                assert 0 <= k < len(road["pts"]) and not road.get("tunnel")
                surface_nodes.add((*road["pts"][k], road["ys"][k]))
            if road.get("tunnel"):
                a, b = road.get("portal_inset", [0, 0])
                assert min(a, b) >= 0 and a+b < len(road["pts"])-1
                if road["id"] == 1449314188:
                    assert a >= 2 and b >= 2, "Lining blocks the Huoju East cross streets"
                for end, bit in ((0, 1), (-1, 2)):
                    if road["portals"] & bit:
                        mouths.add((*road["pts"][end], road["ys"][end]))
                assert road["preserve_y"] and road["id"] not in excluded
                assert not road["bridge"] and not road.get("structure")
                assert len(road["lining"]) == len(road["pts"])-1
                assert all(0 <= flags <= 3 for flags in road["lining"])
                for k, intervals in road.get("wall_ends", {}).items():
                    for bit, lo, hi in intervals:
                        assert 0 <= lo < hi <= 1 and bit in (1, 2)
                        assert not road["lining"][int(k)] & bit
                ds = np.linalg.norm(np.diff(road["pts"], axis=0), axis=1)
                assert np.all(abs(np.diff(road["ys"])) <= ds*.12), road["segment"]
                tunnel_ways.setdefault(road["id"], []).append(road)
            if road["id"] in (127162482, 179613788, 472075009, 127162222, 127162223,
                               51807890, 177861858, 177861856, 177861857):
                assert all(road["shared_left"]), ("Chenggong median cut short", road["segment"])
            if "shared_left" in road:
                mask = np.array(road["shared_left"], bool)
                assert len(mask) == len(road["pts"])-1 and road["preserve_y"]
                flags = road.get("lining", road.get("structure", [0]*len(mask)))
                assert not np.any(np.asarray(flags)[mask] & LEFT), road["segment"]
                if road.get("tunnel"):
                    assert np.all(np.asarray(flags)[mask] == RIGHT)
                if "inner_edge" in road:
                    assert len(road["inner_edge"]) == len(mask)+1
                    inner = np.asarray([point or [0, 0, 0] for point in road["inner_edge"]])
                    edge = inner[:, :2]
                    # Check the actual ribbon triangles on both sides of
                    # the infill including the last approach to a crossing.
                    outer = np.column_stack((cross_sections(road)[:, 2], road["ys"]))
                    gap = outer-inner
                    for side, across in ((inner, gap[1:]), (outer, gap[:-1])):
                        normal = np.cross(np.diff(side, axis=0)[mask], across[mask])
                        assert np.all(normal[:, 2] > .0001), road["segment"]
                        assert np.all(np.linalg.norm(normal[:, :2], axis=1) < .18*normal[:, 2]), road["segment"]
                    for i in np.flatnonzero(np.diff(mask))+1:
                        assert abs(inner[i, 2]-road["ys"][i]) < .001, road["segment"]
                    assert all(road["inner_edge"][i] and road["inner_edge"][i+1]
                               for i in np.flatnonzero(mask))
                else:
                    edge = cross_sections(road)[:, 0]
                shared[road["id"]] = shared.get(road["id"], 0.) + np.linalg.norm(
                    np.diff(edge, axis=0)[mask], axis=1).sum()
            flags = road.get("structure", [])
            if flags:
                assert len(flags) == len(road["pts"]) - 1, road["segment"]
                assert all(0 <= f < 32 and (not f & (PIER | ABUTMENT) or f & DECK)
                           and not (f & PIER and f & ABUTMENT) for f in flags), road["segment"]
            for idx, offsets in road.get("pier_offsets", {}).items():
                assert 0 <= int(idx) < len(flags) and flags[int(idx)] & PIER
                assert len(offsets) in (1, 2) and np.isfinite(offsets).all()
                if len(offsets) == 2:
                    assert offsets[0] < 0 < offsets[1] and offsets[1] - offsets[0] <= 54.001
                else:
                    assert abs(offsets[0]) <= 18
            if (road["bridge"] and not road.get("stage_network") and not road.get("backdrop_for_stage")
                    and road.get("way_id", road["id"]) not in excluded):
                assert flags and all(f & DECK for f in flags), road["segment"]
            if road["id"] in (127162482, 179613781, 127162489, 179613788, 127162473, 183328706):
                approaches[road["id"]] = road
            if road["id"] in (179613789, 179613790, 912621818, 912621820):
                dongdu[road["id"]] = road
                assert road["preserve_y"] and any(f & PIER for f in flags), road["segment"]
                assert any(f & (LEFT | RIGHT) for f in flags), road["segment"]
            if road["id"] in (127162502, 127162523):  # Wuyuan, including both streaming seams
                assert all(f & RIGHT and not f & LEFT for f in flags[1:-1])
                assert any(f & PIER for f in flags)
            if road["id"] in (761222188, 551354112, 127162394, 1395413636):
                # Stacked decks above busy carriageways still need supports.
                if LineString(road["pts"]).length > 120:
                    assert any(f & PIER for f in flags), road["segment"]
            if "merge" in road:
                outer, inner, side, stop = road["merge"]
                assert side in (-1, 1) and (inner - outer) * (stop - inner) > 0
                assert road.get("connected"), road["segment"]
                lo, hi = sorted((outer, inner))
                start, end = max(0, lo - 1), min(len(road["pts"]) - 1, hi + 1)
                if start < end:
                    pts = np.array(road["pts"][start:end + 1])
                    dy = np.diff(road["ys"][start:end + 1])
                    assert np.all(abs(dy) < 0.10 * np.linalg.norm(np.diff(pts, axis=0), axis=1))
                    ramp_mouths.setdefault(road["id"], []).append(LineString(pts))
            if road.get("connected"):
                connected.add(road["class"])
                for name, (x, y, z, dx, dz) in starts.items():
                    if [x, z] not in road["pts"]:
                        continue
                    if abs(road["ys"][road["pts"].index([x, z])] - y) >= 1.35:
                        continue
                    assert math.isclose(math.hypot(dx, dz), 1.0)
                    path_line = LineString(road["pts"])
                    if all(path_line.distance(Point(x + d * dx, z + d * dz)) < road["width"] / 2 - 1.2
                           for d in range(0, 81, 4)):
                        cleared.add(name)
            assert all(abs(x // 500 - chunk["cx"]) <= 1 and abs(z // 500 - chunk["cz"]) <= 1
                       for x, z in road["pts"])
    for main, branch in links:
        assert landings[main] & landings[branch], (main, branch)
    verify_crossings(crossings)
    from paired_roads import GALLERIES, SURFACE
    for a, b, runs in GALLERIES:
        assert len(medians[a, b]) == len(runs) >= 2
    for a, b, *_ in SURFACE:
        assert (a, b) in medians
    # Both ends of the Minzu crossing must remain reachable across
    # the staggered connector, with no surface divider or end panel.
    siming = medians[127162482, 179613788]
    assert all(m["ends"] == [0, 0] and m["length"] > 420 for m in siming)
    assert siming[0]["ways"] == [[177861882, 127162482], [179613788, 472075009, 177861933]]
    covered = set()
    for pair, strips in medians.items():
        for side, wid in enumerate(pair):
            col = 1 + 3*side
            length = sum(np.linalg.norm(np.diff(np.asarray(s["sections"])[:, col:col+2], axis=0),
                                        axis=1).sum() for s in strips)
            ways = strips[0]["ways"][side] if "ways" in strips[0] else [wid]
            covered.update(ways)
            expected = sum(shared[way] for way in ways)
            assert abs(length-expected) < .05, (wid, length, expected)
    assert covered == shared.keys()
    assert len(seen) == manifest["counts"]["roads"]
    assert mouths and mouths == surface_nodes, "Missing surface datum at a tunnel portal"
    from city_tunnels import WANSHI, ZHONGGU, INTERCHANGE
    assert WANSHI | ZHONGGU | INTERCHANGE | {128159859, 200728474} <= tunnel_ways.keys()
    assert set(tunnel_ways) == {row[0] for row in load("xiamen_map_roads.json")["tunnel"]}
    axes = {}
    for wid, parts in tunnel_ways.items():
        parts.sort(key=lambda r: r["station"])
        for road in parts:
            for end in (0, -1):
                key = (*road["pts"][end], road["ys"][end])
                assert len(joins[key]) > 1, f"Unmatched tunnel end {wid} {key}"
        for a, b in zip(parts, parts[1:]):
            assert a["next"] == b["pts"][1] and b["prev"] == a["pts"][-2]
            assert not (a["portals"] & 2 or b["portals"] & 1)
        if wid in WANSHI | ZHONGGU | INTERCHANGE:
            assert all(r.get("connected") for r in parts)
            axes[wid] = LineString([(x, z, y) for r in parts
                                    for (x, z), y in zip(r["pts"], r["ys"])])
            if wid in INTERCHANGE:
                assert any(f != 3 for r in parts for f in r["lining"]), wid
    for lo in WANSHI:
        for hi in (127162355, 127162368):
            crossing = axes[lo].intersection(axes[hi])
            assert crossing.geom_type == "Point" and not crossing.is_empty
            floors = [axis.interpolate(axis.project(crossing)).z for axis in (axes[lo], axes[hi])]
            assert floors[1] - floors[0] > 6.5, (lo, hi, floors)
    for through, slip, end in ((179613789, 912621820, 0), (179613790, 912621818, -1)):
        a, b = dongdu[through], dongdu[slip]
        fork = a["pts"].index(b["pts"][end])
        assert a["ys"][fork] == b["ys"][end] >= 21, "Dongdu branch dips into S6"
        assert a["structure"][fork if end == 0 else -1] & (RIGHT if end == 0 else LEFT)
        assert b["structure"][end] & (LEFT if end == 0 else RIGHT)
    # A higher slip road here used to cut across a car climbing out of the tunnel.
    for through, slip, end in ((179613781, 127162473, -1), (127162489, 183328706, 0)):
        a, b = approaches[through], approaches[slip]
        fork = a["pts"].index(b["pts"][end])
        assert a["ys"][fork] == b["ys"][end]
        assert not (a["structure"][fork if end == 0 else fork-1] & RIGHT)
    # Both Chenggong carriageways must keep their shoulder geometry,
    # height and outside barrier across the bridge-to-street transition.
    for i, j in ((127162482, 179613781), (127162489, 179613788)):
        a, b = approaches[i], approaches[j]
        assert a["lanes"] == b["lanes"] == 2 and a["width"] == b["width"] <= 11
        assert a["ys"][-1] == b["ys"][0]
        assert np.allclose(cross_sections(a)[-1], cross_sections(b)[0], atol=0.001, rtol=0)
        assert a["structure"][-1] & b["structure"][0] & (LEFT | RIGHT) == RIGHT
        deck = a if a["bridge"] else b
        assert any(deck["shared_left"]) and any(f & PIER for f in deck["structure"])
    assert {"residential", "service", "living_street", "unclassified", "tertiary_link", "secondary_link"} <= connected
    assert cleared == starts.keys(), f"Blocked street launches: {starts.keys() - cleared}"
    verify_woodland(directory / "xiamen_woodland.bin")
    scatter = (directory / "xiamen_scatter.bin").read_bytes()
    magic, width, height, raw = struct.unpack_from("<4sIII", scatter)
    assert (magic, width, height) == (b"XSC1", 1280, 1408)
    assert len(zlib.decompress(scatter[16:])) == raw == width * height * 2 + 12 * manifest["counts"]["buildings"]
    assert 14700 < track["total_length_m"] < 14730 and len(track["tunnels"]) == 5
    builder = (ROOT / "scripts/huandao_track_builder.gd").read_text()
    jumps = [wp["sample_idx"] for wp in track["waypoints"]]
    assert len(jumps) == 7 and jumps == sorted(set(jumps)) and jumps[0] == 92 and jumps[-1] < len(track["samples"])
    for name, index, x, z in [("START_SAMPLE_IDX", 92, -4814.52, 5362.20),
                              ("TWIN_TOWERS_GANTRY_IDX", 228, -4348.64, 6022.58)]:
        assert re.search(rf"const {name}: int = {index // 2}\b", builder)
        actual = "ROUTE_START_IDX" if name == "START_SAMPLE_IDX" else "ROUTE_GANTRY_IDX"
        assert f"const {actual} := {name} * 2" in builder
        sample = track["samples"][index]
        assert math.hypot(sample["x"] - x, sample["z"] - z) < 0.1
    network = load("xiamen_track_network.json")
    stages = network["stages"]
    assert len(stages) == 8 and len(network["shared_edges"]) == 15
    assert [edge["id"] for edge in network["shared_edges"]] == [
        f"{prefix}{i+1}" for prefix, count in [("S", 7), ("F", 4), ("M", 4)] for i in range(count)]
    for edge in network["shared_edges"]:
        if edge["id"].startswith("M"):
            assert all(p[4:] == [8.0, 2.0] for p in edge["pts"]), edge["id"]
        if edge["id"] == "S6":  # Haishan Road also passes through town.
            assert {6.0, 6.2, 8.0, 8.75, 11.0} <= {p[4] for p in edge["pts"]}
            assert edge["pts"][-1][4:] == [8.0, 2.0]
    scenery = (ROOT / "scripts/stage_scenery.gd").read_text()
    labels = re.search(r"const LABEL_EDGES := (\[.*?\])", scenery)
    assert labels and json.loads(labels[1]) == [edge["id"] for edge in network["shared_edges"]]
    for i, stage in enumerate(stages):
        metrics = stage["metrics"]
        assert stage["id"] == f"stage_{i+1:02d}" and metrics["ribbon_safe"] and not metrics["folded_edges"]
        assert metrics["max_grade_pct"] <= 17.51 and 12 <= stage["min_width_m"] <= stage["max_width_m"] <= 22
        if any(e["id"].startswith("M") or e["id"] == "S6" for e in stage["edges"]):
            assert any(p[5:] == [8.0, 0.0] for p in stage["pts"]), stage["id"]
        assert stage["start_idx"] >= 11 and stage["finish_idx"] <= len(stage["pts"]) - 8
        assert stage["label_spans"][-1][1] == len(stage["pts"]) - 1
    # The same hairpins must remain on the same deck in both directions.
    def interior(stage):
        idx = next(i for i, edge in enumerate(stage["edges"]) if edge["id"] == "M1")
        start, end, _ = stage["label_spans"][idx]
        return np.asarray(stage["pts"][start + 15:end - 15])[:, :3]

    up, down = interior(stages[6]), interior(stages[7])
    distance = np.linalg.norm(up[:, None, ::2] - down[None, :, ::2], axis=2)
    shared = distance.min(axis=1) < 0.5
    assert shared.sum() > 50 and np.max(abs(up[:, 1] - down[distance.argmin(axis=1), 1])[shared]) < 0.5
    mesh = (directory / "xiamen_terrain_mesh.bin").read_bytes()
    magic, version, vertices, count = struct.unpack_from("<4sIII", mesh)
    assert (magic, version) == (b"XMTR", 1) and len(mesh) == 16 + vertices * 28 + count * 4
    assert np.frombuffer(mesh, "<u4", count, 16 + vertices * 28).max() < vertices
    drive = (directory / "xiamen_drive_area.bin").read_bytes()
    magic, size = struct.unpack_from("<4sI", drive)
    header = json.loads(drive[8:8 + size])
    assert magic == b"XDA3" and all(stage["id"] in header for stage in stages)
    assert any(op[4] == 177498708 for op in header["roam_openings"])
    assert any(op[4] == 127162471 for op in header["roam_openings"]), "Dongdu ramp blocked"
    assert any(math.dist((x, z), (-5303, 999)) < hw + 3 and h > 22
               for x, z, h, hw in header["roam_overpasses"]), "Trees under Dongdu deck"
    corners = np.asarray(header["roam_corners"])
    assert corners.ndim == 2 and corners.shape[1] == 4 and np.isfinite(corners).all()
    assert np.all(corners[:, 3] > 0)
    payload = zlib.decompress(drive[12+size:])
    vertices, flags, count = struct.unpack_from("<III", payload)
    assert len(payload) == struct.unpack_from("<I", drive, 8+size)[0] == 12 + vertices*21 + flags + count*2
    indices = np.frombuffer(payload, "<u2", count, 12 + vertices*12 + flags)
    assert indices.max() < vertices < 65536
    positions = np.frombuffer(payload, "<f4", vertices * 3, 12).reshape(-1, 3)
    kinds = np.frombuffer(payload, "u1", flags, 12 + vertices * 12)
    assert np.isfinite(positions).all() and kinds.max() <= 2 and kinds[-1] == 0
    spans = np.diff(positions[:flags, ::2], axis=0)
    assert np.all(np.linalg.norm(spans[kinds[:-1] != 0], axis=1) > 0.001)
    # Check the actual wall flags, not just whether a junction was tagged.
    assert set(ramp_mouths) == {1178645236, 127162291, 1178645237, 1178645234,
                               177861882, 177861933, 106281064, 127162577}
    edges = sh.linestrings(np.stack([positions[:flags-1, ::2], positions[1:flags, ::2]], axis=1))
    walls = sh.STRtree(edges[kinds[:-1] != 0])
    verify_street_connections(header, positions, indices, walls, seen)
    for rid, parts in ramp_mouths.items():
        assert not walls.query(sh.union_all(parts), "dwithin", distance=2.5).size, f"Blocked ramp {rid}"
    return stages


def main():
    with TemporaryDirectory(prefix="xiamen-") as tmp:
        out = Path(tmp)
        directory = out / "resources/xiamen"
        (out / "tools/xiamen").mkdir(parents=True)
        env = dict(os.environ, XIAMEN_OUTPUT=tmp, PYTHONHASHSEED="0")

        def run(*args):
            subprocess.run([sys.executable, *args], cwd=HERE, env=env, check=True)

        run("-c", "import build_xiamen_data as data; data.main(base_only=True)")
        base = json.loads((directory / "xiamen_overview.json").read_text())
        for name in ("xiamen_dem", "huandao_track", "xiamen_tracks", "xiamen_data",
                     "drive_area", "xiamen_terrain_mesh", "road_supports", "xiamen_scatter", "woodland", "street_labels"):
            run(f"build_{name}.py")
        stages = verify(directory, base)
        # Only the small distance constants are needed by the race menu.
        state = ROOT / "scripts/game_state.gd"
        source = state.read_text()
        for stage in stages:
            pattern = r'("id": "' + stage["id"] + r'"[^{}]*?"length_km": )[0-9.]+'
            source, hits = re.subn(pattern, lambda m: m[1] + str(stage["length_km"]), source)
            assert hits == 1
        for path in sorted(out.rglob("*")):
            if path.is_file():
                target = ROOT / path.relative_to(out)
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, target)
        for path in (ROOT / "resources/xiamen/chunks").glob("chunk_*_*.json"):
            if not (directory / "chunks" / path.name).exists():
                path.unlink()
        if source != state.read_text():
            state.write_text(source)
        print("Verified and installed 1:1 map, street lettering and stage distances.")


if __name__ == "__main__":
    main()
