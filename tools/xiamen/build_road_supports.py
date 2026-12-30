"""Bake roadbed depth, exposed parapets and safe pier sites after cutting the terrain."""
import json
from pathlib import Path

import numpy as np
import shapely as sh

from xiamen_geo import MAP

# Per span, in the same order as _road_offsets in XiamenWorldManager.
LEFT, RIGHT, PIER, DECK, ABUTMENT = 1, 2, 4, 8, 16
DEFAULT_FILL = 2.5


def cross_sections(r):
    """Use the same mitres, including the neighbours outside a streaming cell."""
    p = np.asarray(r["pts"])
    v = np.diff(np.vstack((r.get("prev", 2*p[0]-p[1]), p, r.get("next", 2*p[-1]-p[-2]))), axis=0)
    v /= np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-6)
    t = v[:-1] + v[1:]
    t = np.where(np.linalg.norm(t, axis=1, keepdims=True) < 0.05, v[1:], t)
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    offset = t[:, ::-1] * [-1, 1] * (0.5*r["width"] / np.maximum((t*v[1:]).sum(1), 0.55))[:, None]
    return np.stack((p-offset, p, p+offset), axis=1)


def spans(p):
    return np.stack((p[:-1], p[1:]), axis=1)


def tunnel_envelopes(bores, galleries):
    """Full pavement footprint and vertical range, including open crossovers."""
    sections = np.concatenate([spans(cross_sections(r)) for r in bores])
    ys = np.concatenate([spans(np.array(r["ys"])) for r in bores])
    strips = sh.polygons(sections[:, [0, 0, 1, 1], [0, 2, 2, 0]])
    if galleries:
        panels = np.concatenate([spans(g) for g in galleries])
        quads = panels[:, [0, 0, 1, 1], [0, 1, 1, 0]]
        strips = np.concatenate((strips, sh.polygons(quads[:, :, :2])))
        ys = np.vstack((ys, np.column_stack((quads[:, :, 2].min(1), quads[:, :, 2].max(1)))))
    return strips, ys


def bake():
    from build_woodland import Surface

    def read(name):
        return json.loads((MAP / name).read_bytes())

    manifest = read("xiamen_manifest.json")
    track = read("huandao_main_track.json")
    excluded = set(track["excluded_way_ids"])
    chunks, roads, bores, galleries = [], [], [], []
    for entry in manifest["chunks"]:
        path = MAP / "chunks" / Path(entry["file"]).name
        chunk = read(path)
        chunks.append((path, entry, chunk))
        for strip in chunk.get("medians", []):
            if strip["tunnel"]:
                galleries.append(np.asarray(strip["sections"])[:, 1:].reshape(-1, 2, 3))
        for r in chunk["roads"]:
            if r.get("tunnel"):
                bores.append(r)
                continue
            if (r.get("way_id", r["id"]) in excluded or r.get("stage_network") or
                    r.get("backdrop_for_stage") or r["class"] in ("apron", "taxiway", "runway")):
                continue
            roads.append(r)

    sections = np.concatenate([spans(cross_sections(r)) for r in roads])
    n = len(sections)
    lengths = [len(r["pts"])-1 for r in roads]
    starts = np.cumsum([0] + lengths[:-1])
    bridge = np.repeat([r["bridge"] for r in roads], lengths)
    protected = bridge.copy()
    # Carry the rail past a trunk bridge's abutment onto the approach.
    # Side-specific clearance below cuts it back at the actual slip road.
    for r, start, length in zip(roads, starts, lengths):
        if "abutment" in r:
            distances = np.linalg.norm(np.diff(r["pts"], axis=0), axis=1)
            order = 1 if r["abutment"] == 0 else -1
            protected[start:start+length] = (distances[::order].cumsum() < 130)[::order]
    y = np.concatenate([spans(np.asarray(r["ys"])) for r in roads])
    # A terrain cut can look like a drop all the way to sea level. A single
    # such sample used to extrude the whole road's skirts through other bores.
    # Reserve the vault plus a margin for the per-class road height offsets.
    strips, floors = tunnel_envelopes(bores, galleries)
    tunnels = sh.STRtree(strips)
    roof = floors.max(axis=1) + 6.1
    depth_limit = np.full(n, np.inf)
    footprint = sh.polygons(sections[:, [0, 0, 1, 1], [0, 2, 2, 0]])
    # Include the outer girder lip (36 cm, amplified by the road mitre).
    i, j = tunnels.query(footprint, "dwithin", distance=.7)
    above = y[i].max(1) > floors[j].min(1) + .25
    i, j = i[above], j[above]
    np.minimum.at(depth_limit, i, np.maximum(0., y[i].min(1) - roof[j]))
    # Probe both shoulders and the centre on the *rendered* triangles. A DEM
    # query alone misses cuts made for a lower street or a nearby tunnel.
    surface = Surface()
    drop = np.zeros((n, 3))
    for t in (0, 0.25, 0.5, 0.75, 1):
        p = sections[:, 0]*(1-t) + sections[:, 1]*t
        ground, slope = surface.sample(p.reshape(-1, 2))
        missing = np.flatnonzero(slope == 0)
        ground[missing] = -1.6  # sea, except where a shallow tunnel cut the terrain
        k, m = tunnels.query(sh.points(p.reshape(-1, 2)[missing]), predicate="intersects")
        np.maximum.at(ground, missing[k], roof[m])
        h = y[:, 0]*(1-t) + y[:, 1]*t + 0.26
        drop = np.maximum(drop, h[:, None] - ground.reshape(-1, 3))
    del surface

    # Test each exposed edge against all neighbouring roads, not just those
    # in this cell. Include the independently built racing corridors.
    main = np.array([[s["x"], s["y"], s["z"], s["hw"]] for s in track["samples"]])
    corridors = [main] + [np.asarray(edge["pts"])[:, [0, 1, 2, 4]]
                          for edge in read("xiamen_track_network.json")["shared_edges"]]
    lines = np.concatenate([sections[:, :, 1]] + [spans(c[:, ::2]) for c in corridors])
    elevations = np.concatenate([y] + [spans(c[:, 1]) for c in corridors])
    half = np.concatenate([np.repeat([r["width"]/2 for r in roads], lengths)] +
                          [np.maximum(c[:-1, 3], c[1:, 3])+1 for c in corridors])
    way = np.r_[np.repeat([r["id"] for r in roads], lengths), np.full(len(lines)-n, -1)]
    station = np.concatenate([np.arange(len(r["pts"])-1) + int(r["segment"].split(":")[1])
                              for r in roads] + [np.zeros(len(lines)-n, dtype=int)])
    index = sh.STRtree(sh.linestrings(lines))
    axis = lines[:, 1] - lines[:, 0]
    length = np.linalg.norm(axis, axis=1)
    direction = axis / np.maximum(length[:, None], 1e-6)

    def height(i, p):
        along = ((p-lines[i, 0])*direction[i]).sum(1)
        t = np.clip(along / np.maximum(length[i], 1e-6), 0, 1)
        return elevations[i, 0]*(1-t) + elevations[i, 1]*t

    def neighbours(geometry, ids, pad):
        k, j = index.query(geometry, "dwithin", distance=half.max()+pad)
        i = ids[k]
        # A loop may return to a junction on the very same OSM way.
        local = (way[i] == way[j]) & (np.abs(station[i]-station[j]) <= 1)
        near = ~local & (sh.distance(geometry[k], index.geometries[j]) < half[j]+pad)
        pairs = sh.get_coordinates(sh.shortest_line(geometry[k[near]], index.geometries[j[near]]))
        i, j = i[near], j[near]
        return i, j, height(i, pairs[::2])-height(j, pairs[1::2])

    # Continue the guards up to Wanshishan, leaving the slip-road side open
    # wherever the neighbouring carriageway shares the pavement.
    protected[np.isin(way[:n], [179613781, 127162489])] = True
    # Approaches raised over a lower road need open spans, not solid fill.
    deck = bridge.copy()
    flags = np.zeros(n, dtype=np.uint8)
    for side, bit in ((0, LEFT), (2, RIGHT)):
        ids = np.flatnonzero(protected | (drop[:, side] > 2.5))
        edge = sh.linestrings(sections[ids, :, side])
        i, j, dy = neighbours(edge, ids, 0.65)
        deck[i[dy > 2.8]] = True
        # Collinear continuations must not cause a gap at each OSM way
        # boundary. A fork, shared pavement or at-grade crossing stays open.
        parallel = np.abs((direction[i]*direction[j]).sum(1)) > 0.96
        joint = ((lines[i, 0] == lines[j, 1]).all(1) | (lines[i, 1] == lines[j, 0]).all(1))
        clear = (np.abs(dy) < 2.8) & ~(joint & parallel & (half[i] == half[j]))
        flags[ids] |= bit
        flags[i[clear]] &= 255-bit

    # Dongdu: the two lanes of each elevated carriageway converge at
    # a single OSM node. Keep the outside of the combined deck closed
    # all the way to the abutment, leaving only the shared lane edge open.
    for road, start, count in zip(roads, starts, lengths):
        if road["id"] in (179613790, 912621818) and "next" not in road:
            flags[start + count - 1] |= LEFT if road["id"] == 179613790 else RIGHT
        if road["id"] == 912621820 and station[start] == 0:
            fork = (way[:n] == 179613789) & (lines[:n, 0] == lines[start, 0]).all(1)
            flags[fork] |= RIGHT
            flags[start] |= LEFT

    flags[deck] |= DECK
    # Seat low sections in the bank, including short links for which a
    # free standing pier would be shorter than the girder itself.
    low = deck & (drop.max(axis=1) < 2.35)
    flags[low] |= ABUTMENT
    # A viaduct can follow a lower carriageway for hundreds of metres.
    # Try the median, then either shoulder before omitting a support.
    safe = np.zeros(n, dtype=bool)
    shift = np.zeros(n)
    for fraction in (0, -0.55, 0.55, -0.94, 0.94):
        ids = np.flatnonzero(deck & ~low & ~safe & (drop[:, 1] > 1.6))
        mid = lines[ids].mean(1)
        normal = direction[ids, ::-1] * [-1, 1]
        shift[ids] = np.round(half[ids] * fraction, 2)
        i, j, dy = neighbours(sh.points(mid + normal * shift[ids, None]), ids, 1.7)
        safe[ids] = True
        # Parallel decks may share pavement. A support ending inside
        # the slab cannot obstruct traffic on a flush neighbouring way.
        parallel = np.abs((direction[i]*direction[j]).sum(1)) > 0.96
        flush = parallel & (np.abs(dy) < 0.22) & (j < n)
        safe[i[(dy > -2.8) & ~flush]] = False
    # Stacked expressways sometimes occupy the entire width below a ramp.
    # Span both carriageways with a portal. Where only one verge is
    # clear, allow a shorter cantilever. Check the entire beam as well.
    portals = {}
    ids = np.flatnonzero(deck & ~safe & (drop[:, 1] > 5))
    if ids.size:
        mid = lines[ids].mean(1)
        normal = direction[ids, ::-1] * [-1, 1]
        sites = []
        for side in (-1, 1):
            reach = np.arange(1, 32)
            xz = mid[:, None] + normal[:, None] * (half[ids, None] + reach)[:, :, None] * side
            ok = np.ones((len(ids), len(reach)), dtype=bool)
            for col, positions in enumerate(xz.transpose(1, 0, 2)):
                i, _, dy = neighbours(sh.points(positions), ids, 1.7)
                ok[np.searchsorted(ids, i[dy > -2.8]), col] = False
            sites.append(np.where(ok.any(1), side * (half[ids] + reach[ok.argmax(1)]), np.nan))
        a, b = sites
        paired = (b - a) <= 54
        a = np.where(paired | ((-a <= 18) & (~np.isfinite(b) | (-a < b))), a, 0)
        b = np.where(paired | ((b <= 18) & (a == 0)), b, 0)
        valid = b > a
        rows = ids[valid]
        cross = np.stack([mid[valid] + normal[valid] * offset[valid, None] for offset in (a, b)], axis=1)
        i, _, dy = neighbours(sh.linestrings(cross), rows, 1.3)
        safe[rows] = True
        safe[i[(dy > 0.25) & (dy < 4.4)]] = False
        portals = {k: [round(float(v), 2) for v in (lo, hi) if v]
                   for k, lo, hi in zip(ids, a, b) if safe[k]}
    # Columns extend to below sea level at runtime. Check their actual sites
    # (including offset portal legs) and the transverse cap separately.
    rows = np.flatnonzero(safe)
    mid = lines[rows].mean(1)
    normal = direction[rows, ::-1] * [-1, 1]
    sites = [portals.get(k, [shift[k]]) for k in rows]
    limits = np.array([(min(pair), max(pair)) for pair in sites])
    legs = mid[:, None] + normal[:, None] * limits[:, :, None]
    k, _ = tunnels.query(sh.points(legs.reshape(-1, 2)), "dwithin", distance=1.7)
    safe[rows[k//2]] = False
    reach = np.maximum(np.minimum(half[rows]*.68, 4.6), np.max(abs(limits), axis=1) + 1.45)
    arm = normal * reach[:, None]
    k, m = tunnels.query(sh.linestrings(np.stack((mid-arm, mid+arm), axis=1)), "dwithin", distance=1.2)
    cap_bottom = y[rows[k]].mean(1) - 2.3
    safe[rows[k[cap_bottom < roof[m]]]] = False
    # Space piers by distance along the whole way, independent of chunk splits.
    last = {}
    for road, start in sorted(zip(roads, starts), key=lambda item: (item[0]["id"], station[item[1]])):
        end = start + len(road["pts"]) - 1
        road.pop("structure", None)
        road.pop("fill", None)
        road.pop("depth_limits", None)
        road.pop("pier_offsets", None)
        distance = last.get(road["id"], 18.0)
        for k in range(start, end):
            distance += length[k]*0.5
            if safe[k] and distance >= (58 if k in portals else 32):
                flags[k] |= PIER
                if k in portals or shift[k]:
                    road.setdefault("pier_offsets", {})[str(k-start)] = portals.get(k, [float(shift[k])])
                distance = 0
            distance += length[k]*0.5
        last[road["id"]] = distance
        bits = flags[start:end]
        for x, z, bx, bz in road.get("mouths", []):
            # Extend the portal axis through the crossing to the street edge.
            a = np.array([x, z])
            axis = np.array([bx, bz])-a
            entry = sh.LineString([a, a + axis / np.linalg.norm(axis) * (road["width"] + 5)])
            for side, bit in ((0, LEFT), (2, RIGHT)):
                walls = sh.linestrings(sections[start:end, :, side])
                bits[sh.dwithin(walls, entry, 3.8)] &= 255-bit
        # The new pavement shares the whole left edge, including collision.
        if "shared_left" in road:
            bits[np.asarray(road["shared_left"], bool)] &= 255-LEFT
        if bits.any():
            road["structure"] = bits.tolist()
        fill = drop[start:end][~deck[start:end]].max(initial=0) + 0.4
        if fill > DEFAULT_FILL:
            road["fill"] = int(np.ceil(fill))
        depth = np.where(deck[start:end], 2.65, road.get("fill", DEFAULT_FILL))
        limits = depth_limit[start:end]
        if np.any(limits < depth):
            road["depth_limits"] = np.floor(np.minimum(limits, depth) * 100).astype(int).tolist()

    for path, entry, chunk in chunks:
        data = json.dumps(chunk, ensure_ascii=False, separators=(",", ":")).encode()
        if path.read_bytes() != data:
            path.write_bytes(data)
        entry["bytes"] = len(data)
    manifest["total_chunk_bytes"] = sum(c["bytes"] for c in manifest["chunks"])
    (MAP / "xiamen_manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    print(f"Road supports: {n} spans, {deck.sum()} decks, {np.count_nonzero(flags & PIER)} support sites, "
          f"{np.count_nonzero(flags & LEFT)} left and {np.count_nonzero(flags & RIGHT)} right parapets")


if __name__ == "__main__":
    bake()
