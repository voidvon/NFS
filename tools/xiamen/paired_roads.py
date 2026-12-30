"""Join the facing shoulders of paired one-way roads in Free Roam.

Keep the original outer edges, route IDs and slip-road nodes. Each interval is
measured along the first way before chunking. The second runs in reverse.
"""
import numpy as np
import shapely as sh

from build_road_supports import cross_sections


# The two wings of an interchange can have the same name, direction and height
# as a neighbouring deck. Pair actual through routes, never an XZ proximity hit.
# End treatments in the first way's direction: 0 continues, 1 tunnel headwall.
SURFACE = [
    (179613781, 127162489, 0, None, 0, 1),
    (177694985, 177694982, 0, None, 1, 1),  # Wenping, between two tunnel mouths
    (152285843, 127162214, 0, None, 1, 0),
    (127162217, 127162216, 0, None, 0, 0),
    (127162502, 127162523, 0, None, 0, 0),  # Wuyuan
    (127429800, 177694920, 0, None, 1, 0),
    (127429725, 405167171, 0, None, 1, 0),
    (177694981, 177694974, 0, None, 0, 0),
    (773643999, 773644006, 0, None, 0, 1),
    (773644000, 773644008, 0, None, 0, 0),
    (128680370, 128680371, 0, None, 0, 0),
    (152417903, 152417907, 0, None, 0, 0),
    (1132589712, 1132589715, 0, None, 0, 0),
]


# Playable crossovers in long bores. Leave the original twin tubes around
# entrances, forks, stacked crossings and the undersea boundary.
GALLERIES = [
    (183331466, 127162347, [(115, 365), (1095, 1380), (1500, 1740), (2330, 2550)]),
    (128159859, 200728474, [(125, 425), (555, 830), (1410, 1625), (2140, 2430), (2550, 2830)]),
    (127429883, 127429887, [(135, 395), (545, 845)]),
    (106281080, 127598684, [(230, 445), (545, 805)]),
    (1132589723, 1132589725, [(240, 495), (640, 940), (1080, 1400), (1550, 1860), (2010, 2325)]),
    (203587838, 203587851, [(135, 415), (525, 805), (1000, 1290), (1420, 1690)]),
    (128671326, 128671327, [(185, 470), (855, 1120), (1210, 1425)]),
    (773642096, 773642097, [(240, 495), (605, 855)]),
    (663134960, 1021368238, [(115, 390), (550, 805)]),
]


def _arc(points):
    return np.r_[0., np.cumsum(np.linalg.norm(np.diff(points, axis=0), axis=1))]


def _project(r, other):
    path = sh.LineString(np.column_stack((other["pts"], other["ys"])))
    t = sh.line_locate_point(path, sh.points(r["pts"]))
    return sh.get_z(sh.line_interpolate_point(path, t))


# South to north across Lüling Road. The lower turning ramps cross both
# bridge axes near the abutments, well away from the centre of the bridge.
LULING = [(152285843, 127162214), (127162217, 127162216), (127162222, 127162223)]


def _smooth(x):
    t = np.clip(x, 0., 1.)
    return t*t*(3.-2.*t)


def _fit_luling(roads):
    """Fit the two through decks together. Keep all four slip junctions fixed."""
    # OSM puts the twin axes as close as 7.5 m. Open them symmetrically to
    # fit three lanes each and a continuous, driveable centre strip.
    for aid, bid in LULING:
        a, b = roads[aid], roads[bid]
        paths = [sh.LineString(r["pts"]) for r in (a, b)]
        for r, other in zip((a, b), paths[::-1]):
            p = np.asarray(r["pts"])
            delta = sh.distance(sh.points(p), other)
            shift = np.maximum(0., (14.6-delta)*.5)
            p[:, 0] += shift * (1 if r is a else -1)
            r["pts"] = list(map(tuple, p.round(2).tolist()))
            # Use a continuous bridge level above both turning lanes as
            # well as Lüling Road. These are game heights, not survey marks.
            z = -p[:, 1]
            if aid == 152285843:
                level = 22.25 - 2.1*_smooth((z+245)/245) + 2.25*_smooth(z/255)
                w = _smooth((z+330)/85)
                level = (1-w)*r["ys"] + w*level
            elif aid == 127162217:
                level = np.full(len(p), 22.4)
            else:
                level = 22.4 - 3.25*_smooth((z-415)/184) + 1.63*_smooth((z-599)/141.47)
                if r is b:
                    level += (r["ys"][0]-20.78)*_smooth((z-740.47)/47.43)
            r["ys"] = level.round(2).tolist()
    for first, second in zip(LULING, LULING[1:]):
        for prev, nxt in [(first[0], second[0]), (second[1], first[1])]:
            a, b = roads[prev], roads[nxt]
            b["pts"][0] = a["pts"][-1]
            a["next"], b["prev"] = b["pts"][1], a["pts"][-2]

    # The separate 1-lane ramps used to be rendered as 13 m wide two-way
    # roads. Their turns run under the mainline before joining its approach.
    for wid in (127162238, 129281105, 127162445, 127162248, 127162542,
                128827209, 127162451, 472075019, 152285842, 152285844):
        roads[wid].update(width=7., lanes=1)
    for wid in (129281099, 472075004):
        roads[wid].update(width=8.6, lanes=2)
    for wid in (128159897, 128827191):
        roads[wid].update(width=6., lanes=1)

    for main_id, ramp_id, end, shared, run in (
        (152285843, 127162238, 0, 91, 400),
        (127162214, 129281105, -1, 80, 283),
        (127162223, 127162248, 0, 158, 290),
        (127162222, 472075019, -1, 124, 145),
    ):
        main, ramp = roads[main_id], roads[ramp_id]
        assert ramp["pts"][end] in main["pts"]
        d = _arc(ramp["pts"])
        d = abs(d - d[end])
        landing = _project(ramp, main)
        # Ease away from the gore, reaching the lower road before the
        # undercrossing. The opposite end stays on its OSM junction.
        y = np.asarray(ramp["ys"])
        target = np.interp(run, d if end == 0 else d[::-1], y if end == 0 else y[::-1])
        blend = _smooth((d-shared)/(run-shared))
        y = np.where(d < run, (1-blend)*landing + blend*target, y)
        ramp["ys"] = np.round(y, 2).tolist()
    # The short collector continues into the northbound merge lane.
    arm = roads[128827209]
    arm["ys"][-1] = roads[472075019]["ys"][0]

    # Equal heights at a single shared node still leave steps where wide
    # ribbons overlap on a slope. Give each ground junction a level apron,
    # feathered into the approaches. Do not flatten the flyover above it.
    def apron(ids, center, half, height, taper=30.):
        for wid in ids:
            road = roads[wid]
            outside = np.maximum(abs(np.asarray(road["pts"])-center)-half, 0.)
            w = _smooth(np.linalg.norm(outside, axis=1)/taper)
            road["ys"] = np.round(height + w*(np.asarray(road["ys"])-height), 2).tolist()

    apron((129281099, 472075004, 128159897, 128827191, 127162238, 127162248,
           128826955, 128827209, 129281105, 129281107, 550763571, 127162542),
          (676, -345), (27, 31), 15.55)
    apron((127162238, 127162445, 128827095, 128827182, 129281105),
          (661, -266), (18, 21), 14.75)
    apron((127162588, 128827209, 550763571), (690, -411), (11, 19), 17., 14.)
    apron((127162451, 127162542, 128827209, 127162304, 127162588, 550763571), (658, -507), (14, 34), 18.6, 21.)
    apron((152285842, 152285846, 152285850, 152285840), (-92, 966), (15, 10), 21.97, 12.)
    # Include the last span of each acute approach. Its outer corner
    # reaches the crossing before the centre line reaches the apron.
    for wid in (550763571, 152285842):
        roads[wid]["ys"][-2] = roads[wid]["ys"][-1]

    # The next northbound exit climbs quickly to a higher flyover. Match
    # the mainline while the branch still occupies its right-hand lane.
    ramp = roads[472075006]
    weight = _smooth((_arc(ramp["pts"])-33.)/73.)
    weight[-1] = 1.
    ramp["ys"] = np.round((1-weight)*_project(ramp, roads[51807890]) + weight*ramp["ys"], 2).tolist()


def fit_approaches(streets):
    """Set portal levels before solving the underground graph."""
    roads = {r["id"]: r for r in streets}
    _fit_luling(roads)
    landings = {177498688, 177694981, 128680370}
    for aid, bid, _, _, front, back in SURFACE + [(177498688, 177861860, 0, None, 0, 0)]:
        a, b = roads[aid], roads[bid]
        if (aid, bid) in LULING:
            if aid == 152285843:
                # Match the staggered portal and the existing underpass in the south.
                mask = np.asarray(b["pts"])[:, 1] > 245.
                b["ys"] = np.where(mask, _project(b, a), b["ys"]).round(2).tolist()
            continue
        # Keep shared OSM junctions fixed at the ends of each approach.
        dist = _arc(b["pts"])
        blend = np.minimum(dist, dist[-1]-dist) / 65.
        if aid == 177694985:
            # The southbound deck also joins the Wenping slip road on the
            # hillside. Raise the other deck to it, retaining that landing.
            a["ys"] = _project(a, b).round(2).tolist()
            continue
        elif aid == 179613781 or aid in landings:
            # Steeper approaches with narrow medians need a common landing.
            # Blend the adjoining road into the landing over its last 55 m.
            blend = np.ones_like(dist)
        elif front == 1:
            blend = dist / 65.
        elif back == 1:
            blend = (dist[-1]-dist) / 65.
        blend = np.clip(blend, 0., 1.)
        blend = blend*blend*(3.-2.*blend)
        b["ys"] = np.round(blend*_project(b, a) + (1.-blend)*b["ys"], 2).tolist()
        if aid in landings:
            for k in (0, -1):
                for arm in streets:
                    if arm is b or b["pts"][k] not in arm["pts"]:
                        continue
                    idx = arm["pts"].index(b["pts"][k])
                    arc = _arc(arm["pts"])
                    weight = np.maximum(0, 1.-abs(arc-arc[idx])/55.)
                    arm["ys"] = np.round(arm["ys"] + weight*(b["ys"][k]-arm["ys"][idx]), 2).tolist()
    # The northbound and southbound slip roads share several car lengths
    # of the Chenggong pavement. Keep their existing free ends in place.
    for arm_id in (127478033, 127162507, 761103012):
        arm = roads[arm_id]
        main = roads[177861860]
        d = sh.distance(sh.points(arm["pts"]), sh.LineString(main["pts"]))
        blend = np.clip((d-7.)/5., 0., 1.)
        blend = blend*blend*(3.-2.*blend)
        arm["ys"] = np.round(blend*arm["ys"]+(1.-blend)*_project(arm, main), 2).tolist()
    # Link adjoining bridge records exactly at both ends of the new infill.
    for aid, bid in [(179613788, 127162489), (177694920, 177694974), (773643999, 773644000),
                     (773644008, 773644006)]:
        a, b = roads[aid], roads[bid]
        assert a["pts"][0] == b["pts"][-1]
        a["ys"][0] = b["ys"][-1]


def _range(a, b, start, end):
    t = _arc(a["pts"])
    i = int(np.argmin(abs(t-start)))
    j = int(np.argmin(abs(t-end))) if end is not None else len(t)-1
    line = sh.LineString(b["pts"])
    u = _arc(b["pts"])
    def nearest(k):
        return int(np.argmin(abs(u-line.project(sh.Point(a["pts"][k])))))
    lo = nearest(j) if end is not None else 0
    # Wucun's north portals are staggered by 33 m. The facing shoulder
    # starts two samples past the southbound mouth.
    hi = nearest(i) if start or a["id"] == 152285843 else len(u)-1
    assert j > i and hi > lo, (a["id"], b["id"])
    return (i, j), (lo, hi)


def _strip(a, b, limits):
    # Sample *both* sides at the union of their vertices. This preserves the
    # mitres of both asphalt edges, even with dissimilar sampling and curvature.
    edges = []
    for r, (i, j) in zip((a, b), limits):
        p = cross_sections(r)[i:j+1, 0]
        edge = np.column_stack((p, r["ys"][i:j+1]))
        edges.append(edge if r is a else edge[::-1])
    return _mesh_sections(*edges)


def _mesh_sections(right, left):
    edges = [right, left]
    ta, tb = [_arc(edge[:, :2]) for edge in edges]
    # Follow the normal of the first shoulder. Absorb any stagger between
    # the portals locally instead of shearing an entire kilometre of infill.
    projected = sh.line_locate_point(sh.LineString(edges[0][:, :2]), sh.points(edges[1][:, :2]))
    taper = np.clip(np.minimum(tb, tb[-1]-tb) / 65., 0., 1.)
    tb = (1-taper)*tb*(ta[-1]/tb[-1]) + taper*projected
    tb[-1] = ta[-1]
    assert np.all(np.diff(tb) > 0.)
    # Pair nearly aligned opposite vertices instead of generating long,
    # centimetre-thin triangles that can miss wheel rays in float32.
    near = np.searchsorted(ta, tb).clip(1, len(ta)-1)
    near -= abs(tb-ta[near-1]) < abs(tb-ta[near])
    snap = np.where(abs(ta[near]-tb) < .65, ta[near], tb)
    if np.all(np.diff(snap) > 0.):
        tb = snap
    t = np.unique(np.r_[ta, tb])
    sides = [np.column_stack([np.interp(t, s, col) for col in edge.T])
             for s, edge in zip((ta, tb), edges)]
    mid = (sides[0]+sides[1])*.5
    tangent = np.diff(mid[:, :2], axis=0)
    across = (sides[0]-sides[1])[:, :2]
    width = (tangent[:, ::-1]*[-1, 1]*across[:-1]).sum(1)/np.linalg.norm(tangent, axis=1)
    assert width.min() > .08, width.min()
    return np.column_stack((_arc(mid[:, :2]), *sides)).round(4)


def join_pair(a, b, start, end, front, back):
    limits = _range(a, b, start, end)
    for r, (i, j) in zip((a, b), limits):
        flags = r.setdefault("shared_left", [0]*(len(r["pts"])-1))
        assert r["oneway"] and not any(flags[i:j])
        flags[i:j] = [1]*(j-i)
        if r.get("tunnel"):
            assert all(f == 3 for f in r["lining"][i:j]), (r["id"], start)
            r["lining"][i:j] = [2]*(j-i)
        else:
            r["preserve_y"] = True
    p = _strip(a, b, limits)
    return dict(ids=[a["id"], b["id"]], name=a["name"], **{"class": a["class"]},
                tunnel=bool(a.get("tunnel")), bridge=a["bridge"], ends=[front, back],
                length=float(p[-1, 0]), sections=p.tolist())


def fit_galleries(bores):
    # Preserve overhead clearance by easing the higher pavement down to the
    # lower one. Only adjust the interior, with room to recover on either side.
    roads = {r["id"]: r for r in bores}
    for aid, bid, runs in GALLERIES:
        a, b = roads[aid], roads[bid]
        limits = [_range(a, b, start, end) for start, end in runs]
        profiles = [_project(a, b), _project(b, a)]
        for side, r in enumerate((a, b)):
            dist = np.array(r["station"])
            mix = np.zeros(len(dist))
            for pair in limits:
                i, j = pair[side]
                outside = np.maximum(dist[i]-dist, dist-dist[j])
                mix = np.maximum(mix, np.clip(1.-outside/95., 0., 1.))
            mix = mix*mix*(3.-2.*mix)
            lowering = np.maximum(np.array(r["ys"])-profiles[side], 0.)
            assert np.max((mix*lowering)[[0,-1]]) < .005
            r["ys"] = np.round(r["ys"]-mix*lowering, 2).tolist()


def build_medians(streets, bores):
    roads = {r["id"]: r for r in streets}
    result = [join_pair(roads[a], roads[b], *spec) for a, b, *spec in SURFACE]
    bores = {r["id"]: r for r in bores}
    for a, b, runs in GALLERIES:
        for start, end in runs:
            result.append(join_pair(bores[a], bores[b], start, end, 3, 3))
    print(f"Single-way pairs: {len(SURFACE)} open decks, {len(result)-len(SURFACE)} underground galleries")
    return result


def split_medians(medians, chunks, chunk_key):
    for strip in medians:
        pts = strip["sections"]
        first = 0
        for last in range(1, len(pts)):
            if last < len(pts)-1 and pts[last][0]-pts[first][0] < 375:
                continue
            p = pts[(first+last)//2]
            key = chunk_key(p[1], p[2])
            part = dict(strip, sections=pts[first:last+1])
            chunks[key].setdefault("medians", []).append(part)
            first = last

# A route can change OSM way at a slip road on only one carriageway.
# Walk both through routes independently up to their real junctions.
# Entries are way ids or (way, first vertex, last vertex) in traffic order.
THROUGH = [
    (((177861882, 101, -1), 127162482), (179613788, 472075009, (177861933, 0, 10))),
    ((127162222, 51807890, 177861856), (177861857, 177861858, 127162223)),
    ((177861860, 177498694, 177498692, 177694908), (177694907, 177694906, 177498691, 177498688)),
    ((472074994, 177861907, 177861893, 177861906), ((127474861, 12, -1), 177861897, 177861909, 177861908)),
    ((177694926, 177861900, 68757126, 431528750), (472104816, 177861930, 177861873)),
    ((178282133, 127162394), (178282129, 127162570)),
    ((128680364,), (128680378,)),
    ((177694983, 68757189), (129252344, 106280914)),
    ((405167169,), (405167172,)),
    ((179408288,), (346692349,)),
    ((177861887,), (346692339,)),
    ((961011745,), (961011746,)),
    ((472081146,), (472081161, (472081144, 0, 3))),
    ((177498698,), (177498724,)),
    ((521561659,), (521561677,)),
    ((203572730,), (203572731,)),
    ((177695023,), (472104828,)),
    ((177694933,), (662750785,)),
    ((177694958,), (662750784,)),
    ((177694925,), (521561653,)),
    ((128826916,), (128826968,)),
    ((177694977,), ((177694980, 0, 10),)),
    ((773642081,), (773642082,)),
    ((128826832,), (128826834,)),
    ((127162404,), (127474863,)),
    ((1226070298, (177861894, 0, 26)), ((346692341, 47, -1), (177861915, 0, 11))),
    ((651888361,), (1260575116,)),
    (((472075005, 7, -1),), ((1132589733, 0, 13),)),
    (((128680373, 0, 46),), ((128826860, 29, -1),)),  # Jinshan, up to the underpass exit
]


def _chain(roads, path):
    parts = []
    for item in path:
        wid, i, j = item if isinstance(item, tuple) else (item, 0, -1)
        road = roads[wid]
        if j == -1:
            j = len(road["pts"])-1
        assert 0 <= i < j < len(road["pts"]) and road["oneway"] and not road.get("tunnel")
        assert "shared_left" not in road, wid
        if parts:
            prev, _, k = parts[-1]
            assert tuple(prev["pts"][k]) == tuple(road["pts"][i]), (prev["id"], wid)
            prev["next"], road["prev"] = road["pts"][i+1], prev["pts"][k-1]
        parts.append((road, i, j))
    return parts


def _edges(chain):
    inside, outside = [], []
    for r, i, j in chain:
        edges = cross_sections(r)[i:j+1]
        for k, side in ((0, inside), (2, outside)):
            xyz = np.column_stack((edges[:, k], r["ys"][i:j+1]))
            if side:
                xyz[0] = (side.pop()+xyz[0])*.5
            side.extend(xyz)
    return np.array(inside), np.array(outside)


def _fit_edge(inside, outside, far):
    # Project across the WHOLE deck. If two standard widths overlap,
    # give the centre markings their own narrow strip by taking space
    # equally from both sides. Leave the outside rails and nodes fixed.
    normal = inside[:, :2]-outside[:, :2]
    width = np.linalg.norm(normal, axis=1)
    normal /= width[:, None]
    line = sh.LineString(far)
    pts = sh.points(inside[:, :2])
    other = sh.line_interpolate_point(line, sh.line_locate_point(line, pts))
    delta = sh.get_coordinates(other, include_z=True) - outside
    span = (delta[:, :2]*normal).sum(1)
    assert np.all(span > width), "Check opposing deck direction or stagger"
    travel = np.minimum(width, (span-1.8)*.5)
    new = outside.copy()
    new[:, :2] += travel[:, None]*normal
    new[:, 2] += delta[:, 2]*travel/span
    return new.round(4)


def _through(roads, a, b):
    chains = [_chain(roads, path) for path in (a, b)]
    ea, eb = map(_edges, chains)
    sides = [_fit_edge(*ea, eb[1]), _fit_edge(*eb, ea[1])]
    # The inside edges have different vertex spacing. Relax the short
    # remaining cross slope while retaining the graded outside edges.
    profiles = [sh.LineString(s) for s in sides]
    for side, far in zip(sides, profiles[::-1]):
        other = sh.line_interpolate_point(far, sh.line_locate_point(far, sh.points(side[:, :2])))
        side[:, 2] += .22*(sh.get_z(other) - side[:, 2])
    # End every crossover on the exact height of the adjoining road.
    # Allow more width between the paint lines if the abutments are
    # staggered. Otherwise there would be a step at the last section.
    for k in (0, -1):
        h = abs(ea[0][k, 2]-eb[0][-1-k, 2])
        for edge, (inside, outside), idx in ((sides[0], ea, k), (sides[1], eb, -1-k)):
            direction = inside[idx, :2]-outside[idx, :2]
            width = np.linalg.norm(direction)
            other = eb if edge is sides[0] else ea
            gap = np.dot(other[0][-1-idx, :2]-inside[idx, :2], direction/width)
            inset = np.clip((max(2.3, h/.122)-gap)*.5, 0., .28*width)
            # Keep the seam with the previously fitted adjacent panel.
            if (chains[0][k][0]['id'], k) in ((127162482, -1), (127162222, 0), (177861856, -1)):
                inset = 0.
            edge[idx] = inside[idx]
            edge[idx, :2] -= inset*direction/width
    # At a slip-road nose the through pavement is already shared with
    # a branch. Keep its landing flat across the lane.
    landings = {177694926: [29], 177861873: [66], 177694980: [0, 1, 2],
                177498692: [70, 71, 72, 73], 431528750: [38, 39, 40, 41]}
    for chain, side in zip(chains, sides):
        start = 0
        for r, i, j in chain:
            for k in landings.get(r["id"], ()):
                side[start+k-i, 2] = r["ys"][k]
            start += j-i
        side[:] = side.round(4)
    sections = _mesh_sections(sides[0], sides[1][::-1])
    for chain, side in zip(chains, sides):
        start = 0
        for road, i, j in chain:
            n = len(road["pts"])
            road["shared_left"] = [0]*i + [1]*(j-i) + [0]*(n-1-j)
            road["inner_edge"] = [None]*i + side[start:start+j-i+1].tolist() + [None]*(n-1-j)
            road["preserve_y"] = True
            start += j-i
    first = next((r for r, _, _ in chains[0] if not r.get("merge")), chains[0][0][0])
    return dict(ids=[first["id"], chains[1][0][0]["id"]], name=first["name"],
                ways=[[r["id"] for r, _, _ in chain] for chain in chains],
                **{"class": first["class"]}, tunnel=False, bridge=all(
                    r["bridge"] for chain in chains for r, _, _ in chain),
                ends=[0, 0], length=float(sections[-1, 0]), sections=sections.tolist())


def _fit_through_grades(roads):
    # On Xianyue the DEM followed the lower street for long stretches of
    # only one of the two viaducts. Raise the low wing, keeping clear of
    # the roads below. Share the corrected grade with attached slip roads.
    west = [roads[k] for k in (68757126, 431528750)]
    east = roads[472104816]
    paths = [sh.LineString(np.vstack([np.column_stack((r["pts"], r["ys"])) for r in side]))
             for side in (west, [east])]
    for group, other in ((west, paths[1]), ([east], paths[0])):
        for r in group:
            points = sh.points(r["pts"])
            y = sh.get_z(sh.line_interpolate_point(other, sh.line_locate_point(other, points)))
            weight = _smooth((476.76-np.array(r["pts"])[:, 0])/33.)
            weight *= _smooth((np.array(r["pts"])[:, 0]+3230.)/160.)
            r["ys"] = np.round(r["ys"] + weight*np.maximum(0., y-r["ys"]-.45), 2).tolist()
    # The northern Chenggong slip road put an eight-metre crest on one side of the
    # mainline. Descend beside the through lanes before entering them.
    for aid, bid, x, half, transition in ((177694906, 177498692, 119., 55., 55.),
                                          (177861908, 472074994, -1975., 37., 42.)):
        r = roads[aid]
        blend = _smooth((half+transition-np.abs(np.asarray(r["pts"])[:, 0]-x))/transition)
        if aid == 177861908:
            blend *= _smooth(_arc(r["pts"])/51.)
        r["ys"] = np.round((1-blend)*r["ys"] + blend*_project(r, roads[bid]), 2).tolist()
    for main, arm, end, run in ((177694906, 773644005, -1, 210.),
                                (68757126, 761222197, -1, 100.),
                                (68757126, 474164514, 0, 100.),
                                (472104816, 551354112, -1, 115.),
                                (472104816, 761222188, 0, 130.),
                                (472104816, 127598695, 0, 90.)):
        trunk, ramp = roads[main], roads[arm]
        d = _arc(ramp["pts"])
        w = _smooth((np.abs(d-d[end])-35.)/run)
        ramp["ys"] = np.round(w*ramp["ys"] + (1-w)*_project(ramp, trunk), 2).tolist()

    # Single direction ramp records inherited a full two-way road
    # width. Limit their footprint and hold the host grade until they
    # leave the outer lane, including the mitre at the junction.
    for main, branch, end in ((177498692, 127162261, -1), (177694906, 127162260, -1),
                               (177694906, 127162494, -1), (177498692, 127162270, 0),
                               (177694980, 127162293, 0)):
        r, slip = roads[main], roads[branch]
        slip.update(width=6., lanes=1)
        dist = sh.distance(sh.LineString(r["pts"]), sh.points(slip["pts"]))
        shared = _project(slip, r)
        w = _smooth((dist-r["width"]*.5-3.5)/8.)
        w[-1-end] = 1.
        slip["ys"] = np.round(w*slip["ys"]+(1.-w)*shared, 2).tolist()
    for wid in (1260575118, 1260575117, 129196432, 943490640):
        roads[wid].update(width=7., lanes=1)
    # Bring the short Hubin East and Haicang bridge landings onto the
    # same grade, including the attached street ends.
    for main, branch, k, y in ((128826916, 435316239, 0, 6.87), (128826968, 128827190, -1, 6.87),
                                (177695023, 472104830, -1, 30.05), (472104828, 177695008, 0, 30.05)):
        r = roads[main]
        s = roads[branch]
        idx = s["pts"].index(r["pts"][k])
        for road, node in ((r,k), (s,idx)):
            d = _arc(road["pts"])
            w = _smooth(abs(d-d[node])/40.)
            road["ys"] = (road["ys"]+(1-w)*(y-road["ys"][node])).round(2).tolist()
    # Haicang's wider suspension span starts at staggered abutments.
    # Start the descent on the opposite approach at the same station.
    approach, reverse = roads[106280914], roads[177694983]
    landing = roads[177694972]
    landing["ys"] = (landing["ys"] + (1-_smooth(_arc(landing["pts"])/68.))*(53.9-landing["ys"][0])).round(2).tolist()
    approach["ys"][-1] = landing["ys"][0]
    x = np.asarray(approach["pts"])[:, 0]
    curve = [x[0], reverse["pts"][0][0], x[-1]]
    levels = [approach["ys"][0], 53.0, approach["ys"][-1]]
    approach["ys"] = np.interp(x, curve, levels).round(2).tolist()
    reverse["ys"][:-1] = np.interp(np.asarray(reverse["pts"])[:-1, 0], curve, levels).round(2).tolist()
    arm = roads[177694991]
    weight = _smooth((_arc(arm["pts"])[-1]-_arc(arm["pts"]))/70.)
    arm["ys"] = (arm["ys"]+(1-weight)*(reverse["ys"][0]-arm["ys"][-1])).round(2).tolist()


def _frontage(streets, roads):
    # Keep service roads beside the flyover, not on its outer lane.
    # Move their attached ground junctions as one, retaining shared XYZ.
    moved = {}
    for host, wid in ((431528750, 433738032), (431528750, 128826874), (773644005, 1107623439)):
        main, r = roads[host], roads[wid]
        r.update(width=8.6, lanes=2)
        line = sh.LineString(main["pts"])
        p = np.array(r["pts"])
        foot = sh.get_coordinates(sh.line_interpolate_point(line, sh.line_locate_point(line, sh.points(p))))
        d = np.linalg.norm(p-foot, axis=1)
        clearance = (r["width"]+main["width"])*.5 + 1.1
        if wid == 128826874:
            # The ramp climbs out of this road. Give its last 150 m
            # space of its own before it touches the main viaduct.
            dist = _arc(p)
            clearance = clearance + np.interp(dist, [0., 24., 105., 203., 263.],
                                               [0., 1.1, 7.8, 4.8, 0.])
        q = p + (p-foot)*np.maximum(0., clearance/d-1.)[:, None]
        for old, new in zip(p, q.round(2)):
            if not np.array_equal(old, new):
                moved[tuple(old)] = tuple(new.tolist())
    upper, lower, ramp = (roads[wid] for wid in (431528750, 128826874, 474164510))
    # Use the whole overlap at the merge. Fit the shared lower end
    # before moving the frontage road away from the bridge.
    d = _arc(ramp["pts"])
    w = _smooth((d-66.)/49.)
    ramp["ys"] = np.round((1-w)*_project(ramp, lower) + w*_project(ramp, upper), 2).tolist()
    for r in streets:
        r["pts"] = [moved.get(tuple(p), p) for p in r["pts"]]
        for key in ("prev", "next"):
            if key in r:
                r[key] = moved.get(tuple(r[key]), r[key])


def through_decks(streets):
    roads = {r["id"]: r for r in streets}
    _fit_through_grades(roads)
    _frontage(streets, roads)
    result = [_through(roads, *pair) for pair in THROUGH]
    print(f"Continuous paired routes: {len(result)}, {sum(r['length'] for r in result):.0f} m")
    return result
