"""Underground road graph. Coordinates and widths in metres, Y is the pavement datum."""
from collections import defaultdict
import heapq
import math

import numpy as np
import shapely as sh

from build_road_supports import cross_sections, spans, tunnel_envelopes
from paired_roads import fit_approaches, fit_galleries

WANSHI = {127162347, 183331466}
ZHONGGU = {127162355, 127162368, 478032890, 478032891}
INTERCHANGE = {183331463, 183331464, 183331467, 1572432101, 1572432102, 1572432103}


def _bore(wid, tags, points):
    kind = tags["highway"]
    one_way = tags.get("oneway") == "yes"
    default = 1 if kind.endswith("_link") or kind in ("service", "residential") else 2
    lanes = int(tags.get("lanes", default))
    width = {1: 5.6, 2: 8.6, 3: 11.6}[lanes] if one_way else 7.4
    # Lane envelopes must fit tight twin tubes without a wall inside the other carriageway.
    if wid in (662748568, 662748571):
        width, lanes = 4.9, 1
    if wid in (129252316, 129252319):
        width = 4.6
    if wid in (478032891, 478032890, 127162355, 127162368):
        width = 7.8
    if wid in (511774382, 511774384, 127474864, 127474866):
        width = 7.2 if lanes == 2 else 10.4
    if wid in (128826903, 128826945, 177694944, 177694948):
        width = 10.8
    if wid in (128159859, 200728474):
        width = 9.6
    if wid in WANSHI:
        width = 9.2
    name = tags.get("name", "").split(" ")[0]
    if wid in WANSHI:
        name = "万石山隧道"
    elif wid in ZHONGGU:
        name = "钟鼓山隧道"
    elif wid in INTERCHANGE:
        name = "万石山隧道匝道"
    # Keep every surveyed junction, including slip roads starting halfway along a bore.
    pts = [points[0]]
    for a, b in zip(points, points[1:]):
        n = math.ceil(math.dist(a, b) / 5)
        for k in range(1, n+1):
            pts.append(tuple(round(x + (y-x)*k/n, 2) for x, y in zip(a, b)))
    station = np.r_[0., np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))]
    return dict(id=wid, way_id=wid, name=name or "地下通道", tunnel=True, preserve_y=True,
                bridge=False, stub=False, oneway=one_way, width=width, lanes=lanes,
                pts=pts, station=station.tolist(), portals=0, elevation=0,
                layer=int(tags.get("layer", -1)), **{"class": kind})


def _fit_station_bridge(roads, stages):
    """Seat both directions and the joining ramp on the same Zhannan flyover as F4."""
    edge = next(e for e in stages if e["id"] == "F4")
    deck = sh.LineString(np.asarray(edge["pts"])[:, [0, 2, 1]])
    for wid, end, bank, east in ((702327021, 0, 702327020, 1034787700),
                                  (702327023, -1, 1034787699, 702327025)):
        bridge = roads[wid]
        for road in (bridge, roads[east]):
            stations = sh.line_locate_point(deck, sh.points(road["pts"]))
            level = sh.get_z(sh.line_interpolate_point(deck, stations))
            # Keep the westbound shoulder just below the shared deck.
            # A deeper overlap leaves a collision edge along the slow lane.
            recess = .02 if wid == 702327023 else .10
            road.update(width=7.6, lanes=2, ys=(level - recess).round(2).tolist())
            # The eastbound lane runs inside F4 and is culled there at runtime.
            if wid == 702327023:
                road["preserve_y"] = True
        if wid == 702327021:
            # The bank crosses the outside of F4's bend, slightly above
            # the centreline sample after the deck is triangulated.
            bridge["ys"][end] = round(bridge["ys"][end] + .15, 2)
        approach = roads[bank]
        assert bridge["pts"][end] == approach["pts"][-1-end]
        approach["ys"][-1-end] = bridge["ys"][end]
        approach.update(width=7.6, lanes=2, preserve_y=True)
    # The west bank is just 13 m long. Bring the adjoining Wenping
    # junction up with it so the bridge does not start with a step.
    landing = sh.LineString([roads[702327020]["pts"][0], roads[1034787699]["pts"][-1]])
    for wid in (166303181, 702327029, 702327020, 1034787699):
        road = roads[wid]
        dist = sh.distance(sh.points(road["pts"]), landing)
        road["ys"] = np.maximum(road["ys"], 19.10 - dist*.076).round(2).tolist()
    # Continue the eastbound grade into the approach to Jinbang Tunnel.
    east = roads[702327022]
    east["ys"][0] = roads[1034787700]["ys"][-1]
    east["ys"][1] = round(.5 * (east["ys"][0] + east["ys"][2]), 2)

    # The lower slip turns away from Houdaixi on a shared pavement.
    # Keep the overlapping shoulder below the through lane until it splits.
    lower, through = roads[127162395], roads[166552339]
    fork = through["pts"].index(lower["pts"][0])
    lower["ys"][1] = through["ys"][fork + 1]
    roads[702327027].update(width=6., lanes=1)
    slip = roads[761095196]
    main = roads[702327023]
    assert slip["pts"][-1] in main["pts"]
    # The bridge and its single-lane slip run parallel, then meet above
    # the lower lane. A DEM sample at this node used to end the slip on it.
    d = np.r_[0., np.cumsum(np.linalg.norm(np.diff(slip["pts"], axis=0), axis=1))]
    start = slip["ys"][0]
    end = main["ys"][main["pts"].index(slip["pts"][-1])]
    slip.update(width=6., lanes=1, preserve_y=True,
                ys=np.interp(d, [0., d[-1]-18, d[-1]], [start, end, end]).round(2).tolist())


def _link(bores, streets):
    """A shared node joins floors. Never connect streets just because their XZ crosses."""
    surface = defaultdict(list)
    for r in streets:
        # The Lianyue cutting runs between the two two-lane carriageways
        # of Nanshan Road. Each must fit on its own side of the trench.
        if r["id"] in (1411010842, 1411010843, 106281077, 166328826, 1411010844):
            r.update(width=7.4, lanes=2)
        if r["id"] in (177694990, 474164530):
            r.update(width=8.6, lanes=2)
        # Twin one-way approaches previously both carried a full two-way
        # width. Their overlapping shoulders formed a step across the mouth.
        if r["id"] in (127162470, 127162480, 127162486, 127162487, 127162543, 472075016):
            r.update(width=7.8, lanes=2)
        if r["id"] in (127162258, 166552339, 127162269, 177694982, 177694985):
            r.update(lanes=1 if r["id"] == 127162269 else 2)
            if not r["bridge"]:
                r["width"] = 8.6
        if r["id"] in (179613781, 127162489):
            # The DEM climbs over the roof. Ease out of the Siming South flyover
            # to a nearly horizontal crest before descending inside Wanshishan.
            step = 1 if r["id"] == 179613781 else -1
            d = np.r_[0., np.cumsum(np.linalg.norm(np.diff(r["pts"][::step], axis=0), axis=1))]
            u = d / d[-1]
            start = r["ys"][::step][0]
            r["ys"] = np.round(start + (31.8 - start)*(1.-(1.-u)**2), 2)[::step].tolist()
        if r["id"] in (662748562, 662748573):
            r.update(width=6., lanes=1)
        for k, p in enumerate(r["pts"]):
            surface[tuple(p)].append((r, k))
    fit_approaches(streets)
    # The two slip roads on the south approach overlap the carriageways for
    # several car lengths. Match the profile over the full shared pavement.
    roads = {r["id"]: r for r in streets}
    for trunk, branch in ((179613781, 127162473), (127162489, 183328706), (166328826, 1411010844)):
        main, slip = roads[trunk], roads[branch]
        line = sh.LineString(np.column_stack((main["pts"], main["ys"])))
        pts = sh.points(slip["pts"])
        fit = sh.get_z(sh.line_interpolate_point(line, sh.line_locate_point(line, pts)))
        fade = np.clip((sh.distance(line, pts) - 8.5) / 6., 0., 1.)
        fade = fade*fade*(3.-2.*fade)
        slip["ys"] = np.round(fit*(1.-fade) + np.asarray(slip["ys"])*fade, 2).tolist()
    members = defaultdict(list)
    for r in bores:
        for k, p in enumerate(r["pts"]):
            members[p].append((r, k))
    portals = {}
    for r in bores:
        for k, bit, key, opposite in [(0, 1, "prev", "next"), (-1, 2, "next", "prev")]:
            p = r["pts"][k]
            # Count before snapping. The rounded Wenping bridge endpoint
            # has a different key, but shares the tunnel's end cross section.
            members_here = len(members[p])
            neighbours = [(b, j) for b, j in members[p] if b is not r]
            if not neighbours or p in surface:
                # The engineered Wenping bridge controls are rounded to decimetres.
                if p not in surface:
                    q = min(surface, key=lambda x: math.dist(x, p))
                    assert math.dist(q, p) < 0.2, (r["id"], p, q)
                    r["pts"][k] = p = q
                neighbours = surface[p]
                r["portals"] |= bit
                portals[p] = neighbours
                for road, n in neighbours:
                    road.setdefault("portal_nodes", []).append(n)
                    # Open the surface parapet only at an actual same-level join.
                    if n not in (0, len(road["pts"])-1) or len(neighbours)>1:
                        road.setdefault("mouths", []).append([*p, *r["pts"][1 if not k else -2]])
            if len(neighbours) == 1 and members_here + len(surface.get(p, ())) == 2:
                other, j = neighbours[0]
                if j == (len(other["pts"])-1 if k == 0 else 0):
                    r[key] = other["pts"][j-1 if not k else 1]
                    other[opposite] = r["pts"][1 if not k else -2]
    return portals


def _profiles(bores, streets, stages, hmap, portals):
    # Each edge limits the change of height between adjacent stations. Propagate
    # clearance limits along the graph in both directions, then soften grade changes.
    nodes = {}
    for r in bores:
        r["idx"] = np.array([nodes.setdefault(p, len(nodes)) for p in r["pts"]])
    xy = np.asarray(list(nodes))
    a, b = np.concatenate([spans(r["idx"]) for r in bores]).T
    lengths = np.linalg.norm(xy[b] - xy[a], axis=1)
    graph = defaultdict(list)
    for i, j, d in zip(a, b, lengths):
        graph[i].append((j, d))
        graph[j].append((i, d))

    def envelope(values, grade):
        queue = [(v, i) for i, v in enumerate(values) if np.isfinite(v)]
        heapq.heapify(queue)
        while queue:
            y, i = heapq.heappop(queue)
            if y > values[i]:
                continue
            for j, d in graph[i]:
                if y + grade*d < values[j]:
                    values[j] = y + grade*d
                    heapq.heappush(queue, (values[j], j))
        return values

    ends = [nodes[p] for p in portals]
    heights = np.array([arms[0][0]["ys"][arms[0][1]] for arms in portals.values()])
    def from_ends(values, slope):
        y = np.full(len(nodes), np.inf)
        y[ends] = values
        return envelope(y, slope)
    dist = from_ends(0, 1.)
    upper = from_ends(heights, 0.032)
    lower = -from_ends(-heights, 0.105)
    target = 0.5 * (upper - from_ends(-heights, 0.032)) - np.minimum(dist*.05, 9.)
    terrain = np.array([hmap.sample(*p) for p in xy])
    target = np.minimum(target, terrain - 7.5)
    for r in bores:
        # The two stacked tunnels and their ramps share one vertical datum.
        if r["id"] in WANSHI | ZHONGGU | INTERCHANGE:
            level = 24. if r["id"] in WANSHI else 36.
            if r["id"] in INTERCHANGE:
                level = 30.
            target[r["idx"]] = level
    # Roads on the surface, including timed race decks, must clear the ceiling.
    axes = [np.column_stack((r["pts"], r["ys"])) for r in streets]
    widths = [r["width"] / 2 for r in streets]
    for stage in stages:
        axes.append(np.asarray([p[:3] for p in stage["pts"]])[:, (0, 2, 1)])
        widths.append(stage["width_m"] / 2)
    alignments = sh.STRtree(np.concatenate([sh.linestrings(spans(p)) for p in axes]))
    radii = np.repeat(widths, [len(p)-1 for p in axes])
    probes = sh.points(xy)
    i, j = alignments.query(probes, "dwithin", distance=max(widths)+5)
    lines = alignments.geometries[j]
    gap = sh.distance(lines, probes[i]) - radii[j]
    near = gap < 2.25
    owner = np.repeat(np.arange(len(axes)), [len(p)-1 for p in axes])
    # At these shallow crossings the upper road's shoulder reaches the
    # vault before its centre line. Allow for the whole bore and for the
    # vertical curve that rounds off the sag near each portal.
    shoulder = np.zeros(len(xy))
    for road in bores:
        if road["id"] in (177694938, 1411010841, 128826903):
            shoulder[road["idx"]] = road["width"]*.5 + .4
    shoulders = [k for k, road in enumerate(streets) if road["id"] in (1444714505, 1411010843, 550682477)]
    shallow = (shoulder[i] > 0) & np.isin(owner[j], shoulders) & (gap < shoulder[i])
    # Do not treat the continuing pavement at a portal as a crossing road.
    approaches = [k for k, road in enumerate(streets)
                  if any(tuple(road["pts"][n]) in portals for n in (0, -1))]
    near &= ~(np.isin(owner[j], approaches) & (dist[i] < 18.))
    near |= shallow
    clearance = np.where(shallow[near], 7.95, 6.85)
    i, lines = i[near], lines[near]
    floors = sh.get_z(sh.line_interpolate_point(lines, sh.line_locate_point(lines, probes[i])))
    cross = (floors > lower[i]-3.0) & (dist[i] > 3)
    cover = np.full(len(xy), np.inf)
    np.minimum.at(cover, i[cross], floors[cross] - clearance[cross])
    # Short cut-and-cover crossings need a trench beginning before the mouth.
    # Propagate its grade back along the surface approach, through shared nodes.
    caps = envelope(cover, .09)
    changes = {p: round(caps[nodes[p]], 2) for p, y0 in zip(portals, heights)
               if caps[nodes[p]] < y0 and y0 - caps[nodes[p]] < 11.}
    approach = defaultdict(list)
    for road in streets:
        for k, p in enumerate(road["pts"]):
            approach[tuple(p)].append((road, k))
    queue = [(y0, p) for p, y0 in changes.items()]
    heapq.heapify(queue)
    while queue:
        y0, p = heapq.heappop(queue)
        for road, k in approach[p]:
            if road["ys"][k] <= y0:
                continue
            road["ys"][k] = y0
            for n in (k-1, k+1):
                if 0 <= n < len(road["pts"]):
                    q = tuple(road["pts"][n])
                    limit = round(y0 + math.dist(p, q) * .115, 2)
                    if road["ys"][n] > limit:
                        heapq.heappush(queue, (limit, q))
    heights = np.array([arms[0][0]["ys"][arms[0][1]] for arms in portals.values()])
    lower = -from_ends(-heights, 0.105)
    np.minimum.at(target, i[cross], floors[cross] - clearance[cross])
    target = np.maximum(target, -11.0)
    target[ends] = heights
    y = envelope(np.maximum(target, lower), .093)
    # A different layer may run directly above us for several hundred metres.
    # In particular Wucun passes under both directions of the local underpass.
    rows = {r["id"]: r for r in bores}
    for top, bottom in [(152285857, 128159859), (152285847, 200728474),
                        (127162368, 183331466), (127162368, 127162347),
                        (1411010841, 1411010853), (1411010841, 1411010840)]:
        hi, lo = rows[top], rows[bottom]
        line = sh.LineString(np.column_stack((hi["pts"], y[hi["idx"]])))
        ids = lo["idx"]
        ids = ids[sh.dwithin(probes[ids], line, (hi["width"]+lo["width"])/2+6)]
        above = sh.get_z(sh.line_interpolate_point(line, sh.line_locate_point(line, probes[ids])))
        y[ids] = np.minimum(y[ids], above - 7.6)
    y = envelope(np.maximum(y, lower), .105)
    y[ends] = heights
    fixed = np.zeros(len(y), bool)
    fixed[ends] = True
    # Keep shared nodes single-valued while filtering the longitudinal profile.
    src, dst = np.r_[a,b], np.r_[b,a]
    weights = 1. / np.r_[lengths,lengths]
    norm = np.bincount(src, weights)
    def smooth(iterations):
        for _ in range(iterations):
            avg = np.bincount(src, weights*y[dst]) / norm
            y[~fixed] = .5 * (y[~fixed] + avg[~fixed])

    smooth(24)
    # Give short junctions a common level landing, so neither crossfall
    # nor a class-specific road offset leaves a lip across the merging lane.
    # Distances are measured from shared nodes into the overlapping ribbons.
    pads = []
    def pad(wid, k, length, height):
        ids = rows[wid]["idx"]
        arc = np.asarray(rows[wid]["station"])
        pad_ids = ids[np.abs(arc - arc[k]) <= length]
        pads.append((pad_ids, height))

    for r in bores:
        wid = r["id"]
        for k in (0, -1):
            p = r["pts"][k]
            if p in portals:
                if wid in WANSHI and (k == 0) == (wid == 183331466):
                    pad(wid, k, 10., y[nodes[p]])
                if len(portals[p]) > 1 or any(j not in (0, len(rd["pts"])-1) for rd,j in portals[p]):
                    pad(wid, k, 5. if wid == 1574343224 else 10., y[nodes[p]])
                    for road, j in portals[p]:
                        for u in range(max(0,j-1), min(len(road["pts"]),j+2)):
                            road["ys"][u] = road["ys"][j]
                continue
            for trunk in bores:
                if trunk is r or p not in trunk["pts"][1:-1]:
                    continue
                if wid in (200728475, 152285859, 702327038, 702391559, 1021368240):
                    continue
                distance = {183331463: 51., 1572432101: 35., 1572432103: 39.}.get(wid, 30.)
                h = round(y[nodes[p]], 2)
                if trunk["id"] in WANSHI | ZHONGGU:
                    h = 24. if trunk["id"] in WANSHI else 36.
                pad(wid, k, distance, h)
                pad(trunk["id"], trunk["pts"].index(p), distance, h)
    for wid, k, length, height in [(663134960, -1, 65., 4.0), (1008405530, -1, 65., 4.0),
                                   (1021368238, 0, 28., 4.05), (958808933, 0, 28., 4.05),
                                   (895910682, 0, 16., .55), (905682764, -1, 16., .55)]:
        pad(wid, k, length, height)
    for ids, value in pads:
        fixed[ids] = True
        y[ids] = value
    # Limit grades out of each landing and retain smooth approaches.
    y = envelope(y, .105)
    for ids, value in pads:
        y[ids] = value
    y = -envelope(-y, .105)
    y[ends] = heights
    smooth(45)

    # Project the final filtered trunk profile once more at long merges.
    for branch, trunk, k in [(200728475, 200728474, 0), (152285859, 128159859, -1),
                             (702327038, 702327034, 0), (702391559, 702327034, 0),
                             (1021368240, 1021368238, 0)]:
        r, main = rows[branch], rows[trunk]
        line = sh.LineString(np.column_stack((main["pts"], y[main["idx"]])))
        ids = r["idx"][::1 if not k else -1]
        gap = sh.distance(probes[ids], line)
        end = (r["width"] + main["width"])/2
        stop = next((j for j, d in enumerate(gap) if d > end), len(gap)-1)
        arc = np.abs(np.asarray(r["station"])[::1 if k == 0 else -1]-r["station"][k])
        blend = np.clip((arc-arc[stop])/min(75., arc[-1]-arc[stop]), 0, 1)
        blend = blend*blend*(3.-2.*blend)
        fit = sh.get_z(sh.line_interpolate_point(line, sh.line_locate_point(line, probes[ids])))
        y[ids] = blend*y[ids] + (1.-blend)*fit
    y[ends] = heights
    for r in bores:
        r["ys"] = y[r.pop("idx")].round(2).tolist()


def _lining(bores):
    # Each bit controls one side of both the visible wall and the physical barrier.
    # Only bores sharing a real junction may remove each other's side walls.
    axes = [sh.LineString(np.column_stack((r["pts"], r["ys"]))) for r in bores]
    sections = [cross_sections(r) for r in bores]
    pavement = [sh.Polygon(np.vstack((cs[:, 0], cs[::-1, 2]))).buffer(.01) for cs in sections]
    points = [set(r["pts"]) for r in bores]
    for i, r in enumerate(bores):
        flags = np.full(len(r["pts"])-1, 3, dtype=int)
        masks = defaultdict(list)
        for j, other in enumerate(bores):
            if i == j or not (points[i] & points[j]):
                continue
            if r.get("prev") == other["pts"][-2] or r.get("next") == other["pts"][1]:
                continue
            for side, bit in [(0, 1), (2, 2)]:
                walls = sh.linestrings(spans(sections[i][:, side]))
                for k in np.flatnonzero(sh.intersects(walls, pavement[j])):
                    pt = walls[k].centroid
                    y = axes[j].interpolate(axes[j].project(pt)).z
                    if abs(y - .5*(r["ys"][k]+r["ys"][k+1])) < 3.:
                        masks[int(k), bit].append(pavement[j])
        r["ends"] = {}
        for (k, bit), polygons in masks.items():
            edge = sh.LineString(sections[i][k:k+2, 0 if bit == 1 else 2])
            outside = edge.difference(sh.union_all(polygons))
            flags[k] &= ~bit
            # Clip to the exact gore, not a whole 5 m span. Otherwise a gap
            # between two wall ends can reveal sky or let a car leave the bore.
            for part in sh.get_parts(outside):
                if part.length > .03:
                    lo, hi = [round(edge.project(sh.Point(p), normalized=True), 5)
                              for p in (part.coords[0], part.coords[-1])]
                    r["ends"].setdefault(k, []).append([bit, lo, hi])
        r["lining"] = flags.tolist()


def _portal_clearance(bores, portals):
    """Leave a crossing street open where the mapped tunnel ends at its axis."""
    for r in bores:
        inset = [0, 0]
        for side, step in enumerate((1, -1)):
            p, q = r["pts"][::step][:2]
            if p not in portals:
                continue
            forward = np.subtract(q, p) / math.dist(p, q)
            crossing = []
            for road, i in portals[p]:
                for j in (i-1, i+1):
                    if 0 <= j < len(road["pts"]):
                        v = road["pts"][j]
                        if np.dot(np.subtract(v, p), forward) > -.2*math.dist(p, v):
                            crossing.append(sh.LineString([p, v]).buffer(road["width"]*.5+.75))
            if not crossing:
                continue
            pavement = sh.union_all(crossing)
            for n, section in enumerate(cross_sections(r)[::step]):
                if sh.LineString(section).disjoint(pavement):
                    inset[side] = n
                    break
        if any(inset):
            assert sum(inset) < len(r["pts"])-1, r["id"]
            r["portal_inset"] = inset


def build_tunnels(sources, streets, stages, hmap):
    # The frontage road west of Chenggong was almost coincident with
    # two higher ramps. Leave room for the portal and its turning lane,
    # moving the shared end before resampling and calculating clearance.
    def frontage(x, z):
        dx = np.interp(z, [-1565, -1554, -1504, -1438, -1298, -1200],
                       [0., 4., 10., 12., 12., 0.])
        return (round(float(x-dx), 2), z)

    for road in streets:
        if road["id"] in (127162280, 550970669):
            road["pts"] = [frontage(x, z) for x, z in road["pts"]]
            road.update(width=7.4, lanes=2)
    bores = []
    for wid, (tags, pts) in sources.items():
        if wid == 178431318:
            pts = [(round(float(x-np.interp(x, [675, 700], [12., 0.])), 2), z) for x, z in pts]
        # Xiang'an runs entirely out of the map; the Haicang bores have city
        # ramps. Keep their island-side connections up to the last junction.
        if wid in (66216735, 66218554, 189738276):  # last is an unconnected 10 m stub
            continue
        if wid == 663134960:
            pts = pts[:pts.index(sources[1008405530][1][-1])+1]
        if wid == 1021368238:
            pts = pts[pts.index(sources[958808933][1][0]):]
        r = _bore(wid, tags, pts)
        # The map ends just beyond the last island exits in Haicang Tunnel.
        if wid in (663134960, 1021368238):
            r["boundary"] = 1 if wid == 1021368238 else 2
        bores.append(r)
    _fit_station_bridge({r["id"]: r for r in streets}, stages)
    portals = _link(bores, streets)
    _profiles(bores, streets, stages, hmap, portals)
    fit_galleries(bores)
    _lining(bores)
    _portal_clearance(bores, portals)
    print(f"City tunnels: {len(bores)} ways, {len(portals)} mouths, {sum(r['station'][-1] for r in bores):.0f} m")
    return bores


def cut_terrain(bores, galleries, pos, nrm, col, idx):
    """Cut the collision mesh as well as the visual mesh. Clip only faces
    intersecting the cavity, retaining the hillside and trees over deep bores."""
    indices = idx.reshape(-1, 3)
    triangles = pos[indices].astype(float)
    xz = triangles[:, :, (0, 2)]
    faces = sh.polygons(xz)
    index = sh.STRtree(faces)
    strips, ys = tunnel_envelopes(bores, galleries)
    i, j = index.query(strips, predicate="intersects")
    # Conservative broad phase before evaluating the terrain plane at the
    # clipped vertices. Avoid opening holes in distant cliff faces.
    near = (sh.area(faces[j]) > .0001) & ((triangles[j, :, 1].min(axis=1) < ys[i].max(axis=1)+6.1) &
            (triangles[j, :, 1].max(axis=1) > ys[i].min(axis=1)-.3))
    i, j = i[near], j[near]
    clips = sh.intersection(strips[i], faces[j])
    v, k = sh.get_coordinates(clips, return_index=True)
    matrix = np.concatenate([xz, np.ones((*xz.shape[:2], 1))], axis=2)
    inverse = np.empty_like(matrix)
    owners = np.unique(j)
    inverse[owners] = np.linalg.inv(matrix[owners])
    bary = np.einsum('ij,ijk->ik', np.column_stack((v, np.ones(len(v)))), inverse[j[k]])
    floor = ys[i[k]]
    residual = (triangles[j[k], :, 1]*bary).sum(1)
    cut = (residual < floor.max(axis=1)+6.1) & (residual > floor.min(axis=1)-.3)
    cells = np.zeros(len(i), bool)
    cells[k[cut]] = True
    # A steep face can span both floor and ceiling without an interior vertex.
    mn, mx = np.full(len(i), np.inf), np.full(len(i), -np.inf)
    np.minimum.at(mn, k, residual)
    np.maximum.at(mx, k, residual)
    cells |= (mn < ys[i].min(axis=1)) & (mx > ys[i].max(axis=1))
    cuts = defaultdict(list)
    for a, b in zip(i[cells], j[cells]):
        cuts[b].append(strips[a])
    keep = np.ones(len(faces), bool)
    pieces, owners = [], []
    for face, masks in cuts.items():
        keep[face] = False
        remainder = sh.difference(faces[face], sh.union_all(masks))
        for tri in sh.get_parts(sh.constrained_delaunay_triangles(remainder)):
            if tri.area > .0001:
                pieces.append(sh.get_coordinates(tri)[:3])
                owners.append(face)
    if not pieces:
        return pos, nrm, col, indices[keep].ravel()
    # Preserve Godot clockwise winding and interpolate the original normals
    # and splat channels at every new vertex.
    verts = np.asarray(pieces)
    w = np.concatenate((verts, np.ones((*verts.shape[:2], 1))), axis=2) @ inverse[owners]
    flip = np.linalg.det(w) < 0
    w[flip] = w[flip, ::-1]
    src = indices[owners]
    def extend(array):
        new = (w @ array[src]).reshape(-1, array.shape[1])
        return np.concatenate((array, new.astype(array.dtype)))
    added = np.arange(len(pos), len(pos)+3*len(verts), dtype=np.uint32)
    print(f"Cut {len(cuts)} terrain triangles around city portals and shallow passages")
    return extend(pos), extend(nrm), extend(col), np.r_[indices[keep].ravel(), added]
