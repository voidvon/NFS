"""Bake forest and street positions onto the final terrain, in 250 m streaming cells."""
import json
import math
from pathlib import Path
import struct
import zlib

import numpy as np
from PIL import Image, ImageDraw
import shapely as sh

from xiamen_geo import MAP, GRID_MIN_X, GRID_MIN_Z, GRID_MAX_X, GRID_MAX_Z

CELL = 250
# Lower 12 bits store ground height in eighths of a metre. The upper bits
# distinguish skyline crowns, shorter fill, street trees and understory.
SKY, FOREST, LOW, AVENUE, VERGE = range(5)
HEADER = struct.Struct("<4sIII")
REGION = struct.Struct("<hh5H")


def read(name):
    return json.loads((MAP / name).read_text())


class Surface:
    """Look up rendered triangle heights, including fine mountain cuts and bridge banks."""
    def __init__(self):
        buf = (MAP / "xiamen_terrain_mesh.bin").read_bytes()
        magic, _, count, indices = struct.unpack_from("<4sIII", buf)
        assert magic == b"XMTR"
        p = np.frombuffer(buf, "<f4", 3 * count, 16).reshape(-1, 3)
        faces = p[np.frombuffer(buf, "<u4", indices, 16 + 28 * count).reshape(-1, 3)].astype(float)
        normal = np.cross(faces[:, 1] - faces[:, 0], faces[:, 2] - faces[:, 0])
        valid = np.abs(normal[:, 1]) > 0.001
        n = normal[valid]
        self.slope = np.abs(n[:, 1]) / np.linalg.norm(n, axis=1)
        self.grad = -n[:, (0, 2)] / n[:, 1:2]
        self.base = faces[valid, 0]
        self.index = sh.STRtree(sh.polygons(faces[valid][:, :, (0, 2)]))

    def sample(self, xz):
        y = np.full(len(xz), -10.0)
        slope = np.zeros(len(xz))
        for start in range(0, len(xz), 100000):
            ids, f = self.index.query(sh.points(xz[start:start + 100000]), predicate="intersects")
            ids += start
            offset = xz[ids] - self.base[f][:, (0, 2)]
            y[ids] = self.base[f, 1] + (offset * self.grad[f]).sum(axis=1)
            slope[ids] = self.slope[f]
        return y, slope


def habitat(roads, buildings):
    # Offline two-metre grid. Paint broad road margins first, then stricter
    # no-plant areas. Streets can plant inside the outer forest margin only.
    extent = (int(GRID_MAX_X - GRID_MIN_X) // 2, int(GRID_MAX_Z - GRID_MIN_Z) // 2)
    mask = Image.new("L", extent)
    draw = ImageDraw.Draw(mask)

    def px(points):
        return [(round((x - GRID_MIN_X) / 2), round((z - GRID_MIN_Z) / 2)) for x, z in points]

    def stroke(line, radius, value):
        points = px(line)
        r = math.ceil(radius / 2)
        draw.line(points, value, 2 * r + 1, joint="curve")
        for x, z in (points[0], points[-1]):
            draw.ellipse((x-r, z-r, x+r, z+r), value)

    overview = read("xiamen_overview.json")
    for park in overview["parks"]:
        draw.polygon(px(park["pts"]), 1)
    for road in roads:
        stroke(road["pts"], road["width"] / 2 + 9, 2)
    for road in roads:
        pad = 25 if road["class"] in ("runway", "taxiway", "apron") else 3
        stroke(road["pts"], road["width"] / 2 + pad, 3)
    for ring in buildings:
        draw.polygon(px(ring), 3)
        stroke(ring + ring[:1], 5, 3)
    for shape in overview["lakes"] + overview["beaches"]:
        draw.polygon(px(shape["pts"]), 3)
        stroke(shape["pts"] + shape["pts"][:1], 5, 3)
    # The racing line has its own carefully placed trees, signs and portals.
    for edge in read("xiamen_track_network.json")["shared_edges"]:
        stroke([(p[0], p[2]) for p in edge["pts"]], edge["max_width_m"] / 2 + 14, 3)
    track = read("huandao_main_track.json")
    stroke([(s["x"], s["z"]) for s in track["samples"]], 29, 3)
    for tunnel in track["tunnels"]:
        for k in ("start_idx", "end_idx", "ramp_start_idx", "ramp_end_idx",
                  "covered_start_idx", "covered_end_idx"):
            if k not in tunnel:
                continue
            p = track["samples"][tunnel[k]]
            x, z = px([(p["x"], p["z"])])[0]
            draw.ellipse((x-30, z-30, x+30, z+30), 3)
    draw.rectangle(px([(-1440, -6800), (1900, -4300)]), 3)
    ocean = Image.open(MAP / "xiamen_ocean_mask.png").resize(extent, Image.Resampling.NEAREST)
    mask.paste(3, mask=ocean.point(lambda v: 255 if v <= 127 else 0))
    return np.asarray(mask)


def habitat_at(mask, xz):
    x, z = np.rint((xz - [GRID_MIN_X, GRID_MIN_Z]) / 2).astype(int).T
    return mask[z, x]


def forest(mask, surface):
    # One jittered site per staggered cell prevents clumps separated by wide
    # bare bands. Keep natural gaps on ridges and vary density across valleys.
    rng = np.random.default_rng(240492)
    x, z = np.meshgrid(np.arange(-6100, 7300, 9), np.arange(-7560, 7560, 8))
    x += ((z // 8) % 2) * 4
    xz = np.column_stack((x.ravel(), z.ravel())).astype(np.int32)
    xz += rng.integers(-3, 4, xz.shape, dtype=np.int32)
    cover = habitat_at(mask, xz)
    xz, park = xz[cover < 2], cover[cover < 2] == 1
    y, up = surface.sample(xz)
    x, z = xz.T
    patch = (np.sin(x * .037 + z * .029) + np.cos(z * .018 - x * .025)
             + np.sin(x * .094 - z * .069)) / 3
    elevation = np.clip((y - 14) / 38, 0, 1)
    density = .045 + .96 * elevation + patch * (.13 + .15 * (1 - elevation))
    density = np.maximum(density, np.where(park, .53 + .42 * patch, 0))
    density *= np.clip((up - .33) / .31, 0, 1)
    keep = (y > .48) & (rng.random(len(y)) < density)
    # The coarser skyline tier remains visible past the near streaming ring.
    sky = rng.random(len(y)) < .235
    kind = np.where(sky, SKY, np.where((up < .72) | (y < 18), LOW, FOREST))
    print("Candidate crowns", int(keep.sum()), "in parks", int((park & keep).sum()))
    return xz[keep], y[keep], kind[keep]


def streets(roads, mask, surface):
    """Set trees back from corners. Smaller streets have alternating gaps."""
    rng = np.random.default_rng(118126)
    owners, junctions = {}, set()
    for road in roads:
        if not road.get("connected"):
            continue
        way = road.get("way_id", road["id"])
        for pt in road["pts"]:
            key = tuple(pt)
            if owners.setdefault(key, way) != way:
                junctions.add(key)
    sites = []
    for road in roads:
        if (not road.get("connected") or road.get("bridge") or road.get("tunnel")
                or road.get("preserve_y") or road["class"].endswith("_link")):
            continue
        pts = np.asarray(road["pts"])
        delta = np.diff(pts, axis=0)
        lengths = np.linalg.norm(delta, axis=1)
        distance = np.r_[0, lengths.cumsum()]
        wide = road["width"] >= 12
        spacing = 14 if wide else 17
        marks = np.arange(7, distance[-1] - 6, spacing, dtype=float)
        if not len(marks):
            continue
        for side in (-1, 1):
            s = marks + rng.uniform(-1.4, 1.4, len(marks)) + (side * 1.5)
            k = np.searchsorted(distance, s) - 1
            direction = delta[k] / lengths[k, None]
            right = direction[:, ::-1] * [-side, side]
            edge = pts[k] + direction * (s - distance[k])[:, None]
            offset = road["width"] * .5 + rng.uniform(6.0, 7.5, len(k))
            ground_y = np.interp(s, distance, road["ys"])
            for kind in (AVENUE, VERGE):
                chance = (.92 if wide else .68) if kind == AVENUE else (.54 if wide else .38)
                keep = rng.random(len(k)) < chance
                locations = edge + right * offset[:, None]
                if kind == VERGE:
                    locations += 4.6 * direction - right
                sites.append(np.column_stack((locations[keep], ground_y[keep], np.full(keep.sum(), kind))))
    candidates = np.vstack(sites)
    xz = np.rint(candidates[:, :2]).astype(np.int32)
    kind = candidates[:, 3].astype(np.int32)
    clear = habitat_at(mask, xz) != 3
    # Include side roads intersecting in the middle of a long OSM way.
    corners = sh.STRtree(sh.points(sorted(junctions)))
    near, _ = corners.query(sh.points(xz), predicate="dwithin", distance=14)
    clear[near] = False
    ref = candidates[clear, 2]
    xz, kind = xz[clear], kind[clear]
    y, up = surface.sample(xz)
    keep = (y > .42) & (up > .86) & (np.abs(y - ref) < 3.2)
    xz, y, kind = xz[keep], y[keep], kind[keep]
    # Shared carriageways can propose the same verge. Resolve close pairs
    # deterministically, favouring the first proposal on each road.
    points = sh.points(xz)
    a, b = sh.STRtree(points).query(points, predicate="dwithin", distance=8)
    same = kind[a] == kind[b]
    gap = np.where(same, np.where(kind[a] == AVENUE, 8.0, 3.0), 2.5)
    remove = (b > a) & (sh.distance(points[a], points[b]) < gap)
    keep = np.ones(len(y), bool)
    keep[b[remove]] = False
    print("Candidate street trees", int((keep & (kind == AVENUE)).sum()), "verges", int((keep & (kind == VERGE)).sum()))
    return xz[keep], y[keep], kind[keep]


def pack(xz, y, kind):
    # Integer X/Z are chosen before sampling the DEM. Each position takes
    # exactly four bytes and can be decoded without reading other regions.
    gx, gz = (xz // CELL).T
    key = (gx + 64) * 128 + gz + 64
    ids = np.lexsort((xz[:, 0], xz[:, 1], kind, key))
    keys, starts, counts = np.unique(key[ids], return_index=True, return_counts=True)
    height = np.rint(y * 8).astype(np.int32)
    assert np.all((height > 0) & (height < 4096))
    values = ((xz[:, 0] % CELL) | ((xz[:, 1] % CELL) << 8) | (height << 16) | (kind << 28))
    table = bytearray()
    for k, start, count in zip(keys, starts, counts):
        sizes = np.bincount(kind[ids[start:start+count]], minlength=5)
        table.extend(REGION.pack(k // 128 - 64, k % 128 - 64, *sizes))
    # Compress like bytes together so adjacent heights share more high bits.
    data = values[ids].astype("<u4").view("u1").reshape(-1, 4).T.tobytes()
    head = HEADER.pack(b"XFW1", CELL, len(keys), len(y))
    return head + table + zlib.compress(data, 9)


def verify(path):
    """Cross-check the layout consumed by xiamen_woodland.gd on every rebuild."""
    content = path.read_bytes()
    magic, cell, n, count = HEADER.unpack_from(content)
    assert magic == b"XFW1" and cell == CELL and n > 0
    end = HEADER.size + REGION.size * n
    cells = list(REGION.iter_unpack(content[HEADER.size:end]))
    assert len({row[:2] for row in cells}) == n
    totals = np.array([row[2:] for row in cells])
    assert totals.sum() == count and np.all(totals.sum(axis=0) > 0)
    data = np.frombuffer(zlib.decompress(content[end:]), "u1").reshape(4, count)
    assert data[:2].max() < CELL
    assert np.all((data[2] != 0) | ((data[3] & 15) != 0))
    assert np.array_equal(data[3] >> 4, np.repeat(np.tile(np.arange(5), n), totals.ravel()))


def main():
    roads, buildings, bores, galleries = [], [], [], []
    for entry in read("xiamen_manifest.json")["chunks"]:
        chunk = read("chunks/" + Path(entry["file"]).name)
        for road in chunk["roads"]:
            if not road.get("tunnel"):
                roads.append(road)
                continue
            bores.append(road)
            # Keep both mouths clear, including the upright portal faces.
            if road["portals"] & 1:
                roads.append(dict(road, pts=road["pts"][:5]))
            if road["portals"] & 2:
                roads.append(dict(road, pts=road["pts"][-5:]))
        for strip in chunk.get("medians", []):
            p = np.asarray(strip["sections"])
            if strip["tunnel"]:
                galleries.append(p[:, 1:].reshape(-1, 2, 3))
            else:
                width = np.linalg.norm(p[:, 1:3]-p[:, 4:6], axis=1).max()
                roads.append(dict(pts=(p[:, 1:3]+p[:, 4:6])*.5, width=width, **{"class": "trunk"}))
        buildings.extend(b["pts"] for b in chunk["buildings"])
    mask = habitat(roads, buildings)
    surface = Surface()
    woods = forest(mask, surface)
    city = streets(roads, mask, surface)
    xz, y, kind = (np.concatenate(pair) for pair in zip(woods, city))
    # The raster is a broad filter. Check true distances to narrow alleys,
    # acute corners and the closing edges of buildings before committing.
    points = sh.points(xz)
    index = sh.STRtree(points)
    keep = np.ones(len(y), bool)
    clearance = np.array([15., 13., 11., 5., 3.])[kind]
    lines = np.array([sh.LineString(r["pts"]) for r in roads])
    widths = np.array([r["width"] / 2 for r in roads])
    a, b = index.query(lines, predicate="dwithin", distance=widths + clearance.max())
    gap = sh.distance(lines[a], points[b]) - widths[a]
    keep[b[gap < clearance[b]]] = False
    walls = np.array([sh.Polygon(ring) for ring in buildings])
    a, b = index.query(walls, predicate="dwithin", distance=clearance.max())
    keep[b[sh.distance(walls[a], points[b]) < clearance[b]]] = False
    # A tree can be rooted outside the terrain cut but reach through a
    # shallow lining. Keep the trees on top of hills above deep tunnels.
    from build_road_supports import tunnel_envelopes
    strips, floors = tunnel_envelopes(bores, galleries)
    a, b = index.query(strips, predicate="dwithin", distance=clearance.max())
    # The grove cards start 1.6 m below the root and scale up to 1.91x.
    sink = np.array([3.1, 2.8, 1.9, .6, .6])[kind[b]]
    near = (y[b] - sink < floors.max(1)[a] + 6.2) & (sh.distance(strips[a], points[b]) < clearance[b])
    print("Cleared planting sites beside shallow tunnels:", np.count_nonzero(keep[np.unique(b[near])]))
    keep[b[near]] = False
    print("Planted skyline, forest, low, street and verge:", np.bincount(kind[keep]))
    data = pack(xz[keep], y[keep], kind[keep])
    (MAP / "xiamen_woodland.bin").write_bytes(data)
    print("Woodland file", len(data), "bytes")


if __name__ == "__main__":
    main()
