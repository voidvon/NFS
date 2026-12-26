#!/usr/bin/env python3
"""Bake the Free Roam road deck and its closed perimeter after changing tracks or chunks.

Run with NumPy and Shapely >= 2.0.7. Only the small compressed .bin ships with the game.
All distances below are in Godot world metres. XZ crossings of the current courses are
at grade. Do not weld a future overpass to a road below it.
"""
import json
from pathlib import Path
import struct
import zlib

import numpy as np
import shapely as sh
from shapely.geometry.polygon import orient

ROOT = Path(__file__).resolve().parents[2] / "resources" / "xiamen"
CURB = 1.4  # HuandaoTrackBuilder
STEP = 6.0


def load(name):
    return json.loads((ROOT / name).read_text(encoding="utf-8"))


def heights(xz, stages, coast, ring):
    """Blend elevations locally at forks, locking the joins to the existing coastal curb."""
    points = sh.points(xz)
    samples = np.vstack(stages)
    # Average nearby samples on both sides of each bend (5 m sample spacing).
    i, j = sh.STRtree(sh.points(samples[:, :2])).query(points, "dwithin", distance=20)
    d2 = ((xz[i] - samples[j, :2]) ** 2).sum(axis=1)
    weights = np.exp(-d2 / 72.0)
    y = np.bincount(i, weights * samples[j, 2], minlength=len(xz))
    y /= np.maximum(np.bincount(i, weights, minlength=len(xz)), 1e-10)
    near = sh.dwithin(points, ring, 18)
    dist = sh.distance(points[near], ring)
    edge = np.vstack((coast, coast[::-1], coast[:1]))
    path = sh.LineString(ring.exterior)
    t = np.r_[0, np.cumsum(np.linalg.norm(np.diff(sh.get_coordinates(path), axis=0), axis=1))]
    curb_y = np.interp(sh.line_locate_point(path, points[near]), t, edge[:, 2]) + 0.06
    mix = np.minimum(dist / 18, 1)
    y[near] = curb_y + (y[near] - curb_y) * mix
    return y


def city_roads():
    for chunk in load("xiamen_manifest.json")["chunks"]:
        for road in load("chunks/" + Path(chunk["file"]).name)["roads"]:
            rid = road["id"]
            if len(road["pts"]) >= 2:
                yield (sh.LineString(road["pts"]), road["width"],
                       {rid, rid // 10, rid // 100}, road.get("stage_network", False))


def exits(area, roads, excluded, racing=False):
    """Find actual branch mouths, ignoring parallel roads and replaced OSM ways."""
    boundary = area.boundary
    sh.prepare(area)
    mouths = []
    for path, width, ids, synthetic in roads:
        if (synthetic and not racing) or ids & excluded:
            continue
        if not area.intersects(path) or area.covers(path):
            continue
        for p in sh.get_parts(path.intersection(boundary)):
            if p.geom_type != "Point":
                continue
            s = path.project(p)
            a, b = [path.interpolate(d) for d in (max(0, s - 10), min(path.length, s + 10))]
            if max(a.distance(area), b.distance(area)) > 1.0:
                mouths.append(p.buffer(width * 0.54 + 1.5))
    return mouths


def race_blocks(course, city):
    """Index pairs per span, left then right, in the same direction as the race grid."""
    axis = np.array(course["pts"])[:, [0, 2]]
    tangent = np.roll(axis, -1, axis=0) - np.roll(axis, 1, axis=0)
    tangent[0], tangent[-1] = axis[1] - axis[0], axis[-1] - axis[-2]
    radius = course["width_m"] / 2 + CURB
    offset = tangent[:, ::-1] * [-1, 1] * radius / np.linalg.norm(tangent, axis=1)[:, None]
    left, right = axis - offset, axis + offset
    area = sh.LineString(axis).buffer(radius, cap_style="flat")
    mouths = exits(area, city, set(course["excluded_way_ids"]), racing=True)
    edges = np.stack([left, right], axis=1)
    mid = (edges[:-1] + edges[1:]) * 0.5
    return np.flatnonzero(sh.contains(sh.union_all(mouths), sh.points(mid))).tolist()


def end_blocks(area, ring, coast, stages):
    mouths = []
    # Cover both physical ends of the main road and cul-de-sacs of the race network.
    for pt in (coast[0], coast[-1]):
        mouths.append(sh.Point(pt[:2]).buffer(14))
    for pts in stages:
        for pt, prev in ((pts[0], pts[3]), (pts[-1], pts[-4])):
            if sh.Point(pt[:2]).distance(area.boundary) < 9 and not ring.contains(sh.Point(pt[:2])):
                # An actual end has no continuation beyond the timing line.
                direction = pt[:2] - prev[:2]
                if not area.covers(sh.Point(pt[:2] + direction * 12 / np.linalg.norm(direction))):
                    mouths.append(sh.Point(pt[:2]).buffer(12))
    return mouths


def main():
    track = load("huandao_main_track.json")
    coast = np.array([[s["x"], s["z"], s["y"]] for s in track["samples"]])
    right = np.array([[s["rx"], s["rz"]] for s in track["samples"]])
    offset = right * (track["width_m"] * 0.5 + CURB)
    ring = sh.Polygon(np.vstack((coast[:, :2] - offset, (coast[:, :2] + offset)[::-1])))
    courses = load("xiamen_track_network.json")["stages"]
    stages = [np.array(s["pts"])[s["start_idx"]:s["finish_idx"] + 1, [0, 2, 1]] for s in courses]
    # Use the exact timed splines: the shared OSM edges can miss smoothed turns by >10 m.
    paths = [sh.LineString(p[:, :2]) for p in stages]
    roads = sh.union_all([p.buffer(s["width_m"] / 2 + 0.8) for p, s in zip(paths, courses)])
    roads = roads.buffer(1.5).buffer(-1.5).simplify(0.16)
    area = roads.union(ring)
    if area.geom_type != "Polygon" or not area.is_valid or not all(area.covers(p.buffer(3)) for p in paths):
        raise ValueError("Disconnected roads or a barrier too close to a race line")
    # Keep the original ring surface, incl. tunnels. Triangulate only the added asphalt.
    deck = area.difference(ring).segmentize(STEP)
    triangles = sh.get_parts(sh.delaunay_triangles(deck))
    sh.prepare(deck)
    triangles = triangles[sh.covers(deck, triangles)]
    if abs(sh.area(triangles).sum() - deck.area) > 0.001:
        raise ValueError("Road deck has holes. Reduce STEP or split the long boundary edges.")
    city = list(city_roads())
    mouths = sh.union_all(exits(area, city, set(track["excluded_way_ids"]))
                          + end_blocks(area, ring, coast, stages))
    # Clockwise exterior and counterclockwise holes give inward normals in Godot XZ.
    area = orient(area, sign=-1.0)
    # Store the perimeter loops first, repeating the first point at the end. Each byte
    # describes the next span: 0 = break, 1 = guardrail, 2 = striped roadblock.
    vertices, flags = [], []
    for loop in sh.get_rings(area.segmentize(STEP)):
        coords = sh.get_coordinates(loop)
        midpoints = sh.points((coords[:-1] + coords[1:]) * 0.5)
        vertices.extend(coords)
        flags.extend(1 + sh.contains(mouths, midpoints).astype(np.uint8))
        flags.append(0)
    ids = {tuple(p): i for i, p in enumerate(vertices)}
    indices = []
    for tri in sh.get_coordinates(triangles).reshape(-1, 4, 2):
        # Godot uses clockwise faces with Y up, i.e. CCW in the XZ coordinate list.
        if not sh.is_ccw(sh.LinearRing(tri)):
            tri = tri[::-1]
        for p in tri[:3]:
            if tuple(p) not in ids:
                ids[tuple(p)] = len(vertices)
                vertices.append(p)
            indices.append(ids[tuple(p)])
    xz = np.asarray(vertices)
    y = heights(xz, stages, coast, ring)
    xyz = np.column_stack((xz[:, 0], y, xz[:, 1])).astype("<f4")
    assert len(vertices) < 65536
    data = struct.pack("<III", len(vertices), len(flags), len(indices))
    data += xyz.tobytes() + bytes(flags) + np.asarray(indices, dtype="<u2").tobytes()
    path = ROOT / "xiamen_drive_area.bin"
    # Races read only the short JSON header. Free Roam uses the compressed geometry.
    masks = {s["id"]: race_blocks(s, city) for s in courses}
    header = json.dumps(masks, separators=(",", ":")).encode()
    path.write_bytes(b"XDA2" + struct.pack("<I", len(header)) + header
                     + struct.pack("<I", len(data)) + zlib.compress(data, 9))
    print(f"{len(courses)} courses, {len(triangles)} deck triangles, {len(flags)} wall vertices, "
          f"{flags.count(2)} striped spans, {path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
