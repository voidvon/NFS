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
            if road.get("backdrop_for_stage", False):
                continue
            rid = road["id"]
            pts = road["pts"]
            if len(pts) >= 2:
                arr = np.asarray(pts, dtype=np.float64)
                segs = np.hypot(np.diff(arr[:, 0]), np.diff(arr[:, 1]))
                arc = np.concatenate([[0.0], np.cumsum(segs)])
                ys = np.asarray(road.get("ys", [0.0] * len(pts)), dtype=np.float64)
                yield (sh.LineString(pts), road["width"],
                       {rid, rid // 10, rid // 100}, road.get("stage_network", False),
                       road.get("preserve_y", False), arc, ys)


def exits(area, roads, excluded, racing=False, deck_y_fn=None):
    """Find actual at-grade branch mouths, ignoring parallel roads, replaced OSM ways,
    and grade-separated underpasses/flyovers (> 2.2 m vertical separation from deck)."""
    boundary = area.boundary
    sh.prepare(area)
    mouths = []
    for path, width, ids, synthetic, preserve_y, arc, ys in roads:
        if (synthetic and not racing) or ids & excluded:
            continue
        if not area.intersects(path) or area.covers(path):
            continue
        for p in sh.get_parts(path.intersection(boundary)):
            if p.geom_type != "Point":
                continue
            s = path.project(p)
            if deck_y_fn is not None and len(ys) == len(arc):
                road_y = float(np.interp(s, arc, ys))
                deck_y = float(deck_y_fn(p.x, p.y))
                if abs(road_y - deck_y) > 2.2:
                    continue
            a, b = [path.interpolate(d) for d in (max(0, s - 10), min(path.length, s + 10))]
            d10 = max(a.distance(area), b.distance(area))
            if d10 > 1.0:
                if preserve_y:
                    # Oblique highway ramp gore spans wider along the guardrail than a 90 deg T-junction.
                    sin_ang = min(1.0, max(d10 / 10.0, 0.36))
                    rad = min(15.0, (width * 0.56 + 1.6) / sin_ang)
                else:
                    rad = width * 0.54 + 1.5
                mouths.append(p.buffer(rad))
    return mouths


def _course_half_widths(pts_arr, fallback_width):
    if pts_arr.shape[1] >= 6:
        return pts_arr[:, 5].astype(np.float64)
    return np.full(len(pts_arr), float(fallback_width) * 0.5, dtype=np.float64)


def _tapered_corridor(axis, radii):
    """Build a smooth variable-width polygon from per-sample radii along `axis`."""
    segs = [
        sh.LineString((axis[i], axis[i + 1])).buffer(
            0.5 * (float(radii[i]) + float(radii[i + 1])), quad_segs=6
        )
        for i in range(len(axis) - 1)
    ]
    return sh.union_all(segs)


def race_blocks(course, city):
    """Index pairs per span, left then right, in the same direction as the race grid."""
    pts3 = np.asarray(course["pts"], dtype=np.float64)
    axis = pts3[:, [0, 2]]
    axis_y = pts3[:, 1]
    tangent = np.roll(axis, -1, axis=0) - np.roll(axis, 1, axis=0)
    tangent[0], tangent[-1] = axis[1] - axis[0], axis[-1] - axis[-2]
    radius = _course_half_widths(pts3, course["width_m"]) + CURB
    offset = tangent[:, ::-1] * [-1, 1] * radius[:, None] / np.linalg.norm(tangent, axis=1)[:, None]
    left, right = axis - offset, axis + offset
    area = _tapered_corridor(axis, radius)

    def deck_y(px, pz):
        d2 = (axis[:, 0] - px) ** 2 + (axis[:, 1] - pz) ** 2
        return float(axis_y[int(np.argmin(d2))])

    mouths = exits(area, city, set(course["excluded_way_ids"]), racing=True, deck_y_fn=deck_y)
    if not mouths:
        return []
    edges = np.stack([left, right], axis=1)
    mid = (edges[:-1] + edges[1:]) * 0.5
    return np.flatnonzero(sh.contains(sh.union_all(mouths), sh.points(mid))).tolist()


def end_blocks(area, ring, coast, stages):
    mouths = []
    # Cover physical ends of the main road (only when no open branch continues past them)
    # and cul-de-sacs of the race network.
    for pt, prev in ((coast[0], coast[3]), (coast[-1], coast[-4])):
        direction = pt[:2] - prev[:2]
        if not area.covers(sh.Point(pt[:2] + direction * 14.0 / np.linalg.norm(direction))):
            mouths.append(sh.Point(pt[:2]).buffer(14))
    for pts in stages:
        for pt, prev in ((pts[0], pts[3]), (pts[-1], pts[-4])):
            if sh.Point(pt[:2]).distance(area.boundary) < 9 and not ring.contains(sh.Point(pt[:2])):
                # An actual end has no continuation beyond the timing line.
                direction = pt[:2] - prev[:2]
                if not area.covers(sh.Point(pt[:2] + direction * 12 / np.linalg.norm(direction))):
                    mouths.append(sh.Point(pt[:2]).buffer(12))
    return mouths


def _smoothstep(edge0, edge1, x):
    u = np.clip((x - edge0) / np.maximum(edge1 - edge0, 1e-6), 0.0, 1.0)
    return u * u * (3.0 - 2.0 * u)


def _recompute_branch(xy, hw, lsig):
    keep = [0]
    for k in range(1, len(xy)):
        if np.hypot(xy[k, 0] - xy[keep[-1], 0], xy[k, 1] - xy[keep[-1], 1]) >= 0.2:
            keep.append(k)
    xy = xy[keep]
    hw = hw[keep]
    lsig = lsig[keep]
    tang = np.roll(xy, -1, axis=0) - np.roll(xy, 1, axis=0)
    tang[0], tang[-1] = xy[1] - xy[0], xy[-1] - xy[-2]
    tang /= np.maximum(np.linalg.norm(tang, axis=1, keepdims=True), 1e-6)
    segs = np.hypot(np.diff(xy[:, 0]), np.diff(xy[:, 1]))
    s = np.r_[0.0, np.cumsum(segs)]
    return {"xy": xy, "hw": hw, "lsig": lsig, "s": s, "tang": tang}


def _extract_canonical_branches(stage_full, deck):
    """Extract deduplicated non-overlapping branch centerlines covering the Free Roam deck."""
    order = sorted(range(len(stage_full)), key=lambda i: len(stage_full[i]), reverse=True)
    branches = []

    def covered_by_existing(pt, tang, hw_val):
        for br in branches:
            d2 = ((br["xy"] - pt) ** 2).sum(axis=1)
            idx = int(np.argmin(d2))
            if d2[idx] < (max(hw_val, float(br["hw"][idx])) + 2.5) ** 2:
                if abs(float(np.dot(tang, br["tang"][idx]))) > 0.65:
                    return True
        return False

    for si in order:
        arr = stage_full[si]
        xy = arr[:, [0, 2]]
        hw = arr[:, 5] if arr.shape[1] >= 6 else np.full(len(arr), 6.5)
        lsig = arr[:, 6] if arr.shape[1] >= 7 else np.zeros(len(arr))
        tang = np.roll(xy, -1, axis=0) - np.roll(xy, 1, axis=0)
        tang[0], tang[-1] = xy[1] - xy[0], xy[-1] - xy[-2]
        tang /= np.maximum(np.linalg.norm(tang, axis=1, keepdims=True), 1e-6)
        in_d = sh.contains(deck, sh.points(xy))

        uncov = np.zeros(len(arr), dtype=bool)
        for k in range(len(arr)):
            if in_d[k] and not covered_by_existing(xy[k], tang[k], float(hw[k])):
                uncov[k] = True

        i = 0
        while i < len(arr):
            if not uncov[i]:
                i += 1
                continue
            j = i
            while j < len(arr) and uncov[j]:
                j += 1
            if j - i >= 3:
                lo = max(0, i - 1)
                hi = min(len(arr), j + 1)
                branches.append(_recompute_branch(xy[lo:hi].copy(), hw[lo:hi].copy(), lsig[lo:hi].copy()))
            i = j

    # Merge colinear continuations where two branch ends meet without a 3rd branch nearby.
    merged = True
    while merged:
        merged = False
        for i in range(len(branches)):
            for j in range(i + 1, len(branches)):
                bi, bj = branches[i], branches[j]
                for rev_i, rev_j in ((False, False), (False, True), (True, False), (True, True)):
                    xy_a = bi["xy"][::-1] if rev_i else bi["xy"]
                    hw_a = bi["hw"][::-1] if rev_i else bi["hw"]
                    ls_a = bi["lsig"][::-1] if rev_i else bi["lsig"]
                    ta = -bi["tang"][0] if rev_i else bi["tang"][-1]

                    xy_b = bj["xy"][::-1] if rev_j else bj["xy"]
                    hw_b = bj["hw"][::-1] if rev_j else bj["hw"]
                    ls_b = bj["lsig"][::-1] if rev_j else bj["lsig"]
                    tb = -bj["tang"][-1] if rev_j else bj["tang"][0]

                    end_a, start_b = xy_a[-1], xy_b[0]
                    if float(np.hypot(end_a[0] - start_b[0], end_a[1] - start_b[1])) > 14.0:
                        continue
                    if float(np.dot(ta, tb)) < 0.72:
                        continue
                    mid = 0.5 * (end_a + start_b)
                    if any(
                        ((bk["xy"] - mid) ** 2).sum(axis=1).min() < 22.0 ** 2
                        for k, bk in enumerate(branches) if k != i and k != j
                    ):
                        continue
                    skip = 0
                    while skip < len(xy_b) - 1 and float(np.dot(xy_b[skip] - end_a, ta)) <= 1.0:
                        skip += 1
                    branches[i] = _recompute_branch(
                        np.vstack([xy_a, xy_b[skip:]]),
                        np.concatenate([hw_a, hw_b[skip:]]),
                        np.concatenate([ls_a, ls_b[skip:]]),
                    )
                    branches.pop(j)
                    merged = True
                    break
                if merged:
                    break
            if merged:
                break
    # Adopt the widest co-directional stage width/lane_sig along every shared corridor so
    # outer edge lines always hug the actual unioned deck width (e.g. Lujiang & Bailuzhou).
    all_xy, all_t, all_hw, all_ls = [], [], [], []
    for arr in stage_full:
        xy = arr[:, [0, 2]]
        tang = np.roll(xy, -1, axis=0) - np.roll(xy, 1, axis=0)
        tang[0], tang[-1] = xy[1] - xy[0], xy[-1] - xy[-2]
        tang /= np.maximum(np.linalg.norm(tang, axis=1, keepdims=True), 1e-6)
        all_xy.append(xy)
        all_t.append(tang)
        all_hw.append(arr[:, 5] if arr.shape[1] >= 6 else np.full(len(arr), 6.5))
        all_ls.append(arr[:, 6] if arr.shape[1] >= 7 else np.zeros(len(arr)))
    all_xy = np.vstack(all_xy)
    all_t = np.vstack(all_t)
    all_hw = np.concatenate(all_hw)
    all_ls = np.concatenate(all_ls)
    st_tree = sh.STRtree(sh.points(all_xy))
    for br in branches:
        qi, qj = st_tree.query(sh.points(br["xy"]), predicate="dwithin", distance=5.5)
        new_hw = br["hw"].copy()
        new_ls = br["lsig"].copy()
        for k in range(len(br["xy"])):
            js = qj[qi == k]
            if len(js) == 0:
                continue
            dots = np.abs(all_t[js, 0] * br["tang"][k, 0] + all_t[js, 1] * br["tang"][k, 1])
            co = js[dots > 0.72]
            if len(co) == 0:
                continue
            best = co[int(np.argmax(all_hw[co]))]
            if float(all_hw[best]) > float(new_hw[k]) + 0.05:
                new_hw[k] = float(all_hw[best])
                new_ls[k] = float(all_ls[best])
        if len(new_hw) >= 5:
            ker = np.array([0.1, 0.2, 0.4, 0.2, 0.1], dtype=np.float64)
            new_hw = np.convolve(np.pad(new_hw, 2, mode="edge"), ker, mode="valid")
            new_ls = np.convolve(np.pad(new_ls, 2, mode="edge"), ker, mode="valid")
        br["hw"] = new_hw
        br["lsig"] = new_ls
    return branches


def _bake_deck_markings(xz, indices, branches, ring):
    """Project deck vertices onto canonical branches and smoothly fade markings at junctions."""
    n_all = len(xz)
    used = np.unique(np.asarray(indices, dtype=np.int32))
    uxz = xz[used]

    seg_ax, seg_az, seg_bx, seg_bz = [], [], [], []
    seg_s0, seg_len, seg_hw0, seg_hw1, seg_ls0, seg_ls1, seg_bid = [], [], [], [], [], [], []
    for bi, b in enumerate(branches):
        xy = b["xy"]
        for k in range(len(xy) - 1):
            dx = xy[k + 1, 0] - xy[k, 0]
            dz = xy[k + 1, 1] - xy[k, 1]
            L = float(np.hypot(dx, dz))
            if L < 1e-4:
                continue
            seg_ax.append(xy[k, 0]); seg_az.append(xy[k, 1])
            seg_bx.append(xy[k + 1, 0]); seg_bz.append(xy[k + 1, 1])
            seg_s0.append(b["s"][k]); seg_len.append(L)
            seg_hw0.append(b["hw"][k]); seg_hw1.append(b["hw"][k + 1])
            seg_ls0.append(b["lsig"][k]); seg_ls1.append(b["lsig"][k + 1])
            seg_bid.append(bi)

    seg_lines = sh.linestrings(
        np.stack([np.column_stack([seg_ax, seg_az]), np.column_stack([seg_bx, seg_bz])], axis=1)
    )
    seg_ax = np.asarray(seg_ax); seg_az = np.asarray(seg_az)
    seg_bx = np.asarray(seg_bx); seg_bz = np.asarray(seg_bz)
    seg_dx = seg_bx - seg_ax; seg_dz = seg_bz - seg_az
    seg_s0 = np.asarray(seg_s0); seg_len = np.asarray(seg_len)
    seg_hw0 = np.asarray(seg_hw0); seg_hw1 = np.asarray(seg_hw1)
    seg_ls0 = np.asarray(seg_ls0); seg_ls1 = np.asarray(seg_ls1)
    seg_bid = np.asarray(seg_bid, dtype=np.int32)

    tree = sh.STRtree(seg_lines)

    # Build junction pads wherever two distinct branches come within combined road width + margin.
    junc_disks = []
    for bi, b in enumerate(branches):
        qi, qj = tree.query(sh.points(b["xy"]), predicate="dwithin", distance=24.0)
        for idx_q in range(len(qi)):
            sj = int(qj[idx_q])
            if seg_bid[sj] == bi:
                continue
            pi = int(qi[idx_q])
            pt = b["xy"][pi]
            vx, vz = pt[0] - seg_ax[sj], pt[1] - seg_az[sj]
            L = seg_len[sj]
            proj = float(np.clip((vx * seg_dx[sj] + vz * seg_dz[sj]) / L, 0.0, L))
            t = proj / L
            cx = seg_ax[sj] + seg_dx[sj] * t
            cz = seg_az[sj] + seg_dz[sj] * t
            hw_other = float(seg_hw0[sj] * (1.0 - t) + seg_hw1[sj] * t)
            if float(np.hypot(pt[0] - cx, pt[1] - cz)) < float(b["hw"][pi]) + hw_other + 3.0:
                junc_disks.append(sh.Point(pt[0], pt[1]).buffer(float(b["hw"][pi]) + 4.5))
    junc_zone = sh.union_all(junc_disks) if junc_disks else sh.Polygon()

    v_pts = sh.points(uxz)
    qi, qj = tree.query(v_pts, predicate="dwithin", distance=38.0)
    px = uxz[qi, 0]; pz = uxz[qi, 1]
    vx = px - seg_ax[qj]; vz = pz - seg_az[qj]
    L = seg_len[qj]
    tx = seg_dx[qj] / L; tz = seg_dz[qj] / L
    proj = np.clip(vx * tx + vz * tz, 0.0, L)
    cx = seg_ax[qj] + tx * proj
    cz = seg_az[qj] + tz * proj
    rx = -tz; rz = tx
    lat = (px - cx) * rx + (pz - cz) * rz
    dist = np.hypot(px - cx, pz - cz)
    t = proj / L

    order_q = np.lexsort((dist, qi))
    qi = qi[order_q]; qj = qj[order_q]
    lat = lat[order_q]; t = t[order_q]; proj = proj[order_q]

    best_bid = np.full(n_all, -1, dtype=np.int32)
    v_s = np.zeros(n_all, dtype=np.float64)
    v_lat = np.zeros(n_all, dtype=np.float64)
    v_hw = np.full(n_all, 6.5, dtype=np.float64)
    v_lsig = np.zeros(n_all, dtype=np.float64)

    for idx_q in range(len(qi)):
        vi = int(used[int(qi[idx_q])])
        if best_bid[vi] >= 0:
            continue
        sj = int(qj[idx_q])
        best_bid[vi] = int(seg_bid[sj])
        v_s[vi] = float(seg_s0[sj] + proj[idx_q])
        v_lat[vi] = float(lat[idx_q])
        v_hw[vi] = float(seg_hw0[sj] * (1.0 - t[idx_q]) + seg_hw1[sj] * t[idx_q])
        v_lsig[vi] = float(seg_ls0[sj] * (1.0 - t[idx_q]) + seg_ls1[sj] * t[idx_q])

    v_mask = np.zeros(n_all, dtype=np.float64)
    dist_ring = sh.distance(v_pts, ring)
    dist_junc = sh.distance(v_pts, junc_zone) if not junc_zone.is_empty else np.full(len(used), 999.0)
    u_mask = (
        _smoothstep(0.6, 4.8, dist_ring)
        * _smoothstep(0.0, 6.2, dist_junc)
        * (1.0 - _smoothstep(v_hw[used] + 1.4, v_hw[used] + 3.2, np.abs(v_lat[used])))
    )
    u_mask[best_bid[used] < 0] = 0.0
    v_mask[used] = u_mask

    # Guarantee zero skewed markings on any triangle spanning distinct branches or large s jumps.
    tri_idx = np.asarray(indices, dtype=np.int32).reshape(-1, 3)
    for a, b, c in tri_idx:
        ba, bb, bc = int(best_bid[a]), int(best_bid[b]), int(best_bid[c])
        s_span = max(v_s[a], v_s[b], v_s[c]) - min(v_s[a], v_s[b], v_s[c])
        if ba != bb or bb != bc or ba < 0 or s_span > 22.0:
            v_mask[a] = 0.0
            v_mask[b] = 0.0
            v_mask[c] = 0.0

    v_norm = 0.5 + 0.5 * (v_lat / np.maximum(v_hw, 1.0))
    return v_s, v_norm, v_hw, v_lsig, v_mask


def main():
    track = load("huandao_main_track.json")
    coast = np.array([[s["x"], s["z"], s["y"]] for s in track["samples"]])
    right = np.array([[s["rx"], s["rz"]] for s in track["samples"]])
    ring_hw = np.array(
        [float(s.get("hw", track["width_m"] * 0.5)) for s in track["samples"]], dtype=np.float64
    )
    offset = right * (ring_hw + CURB)[:, None]
    ring = sh.Polygon(np.vstack((coast[:, :2] - offset, (coast[:, :2] + offset)[::-1])))
    courses = load("xiamen_track_network.json")["stages"]
    stage_full = [np.asarray(s["pts"], dtype=np.float64)[s["start_idx"]:s["finish_idx"] + 1] for s in courses]
    stages = [arr[:, [0, 2, 1]] for arr in stage_full]
    # Use the exact timed splines with per-sample 2/4/6-lane half-widths.
    paths = [sh.LineString(p[:, :2]) for p in stages]
    roads = sh.union_all([
        _tapered_corridor(arr[:, [0, 2]], _course_half_widths(arr, s["width_m"]) + 0.8)
        for arr, s in zip(stage_full, courses)
    ])
    roads = roads.buffer(1.5).buffer(-1.5).simplify(0.16)
    area = roads.union(ring)
    if area.geom_type != "Polygon" or not area.is_valid or not all(area.covers(p.buffer(3)) for p in paths):
        raise ValueError("Disconnected roads or a barrier too close to a race line")
    # Keep the original ring surface, incl. tunnels. Triangulate only the added asphalt,
    # inserting branch centerline Steiner points for smooth crowns & exact curve markings.
    deck = area.difference(ring).segmentize(STEP)
    branches = _extract_canonical_branches(stage_full, deck)
    inner_deck = deck.buffer(-2.2)
    sh.prepare(inner_deck)
    steiner_pts = []
    for br in branches:
        ok = sh.contains(inner_deck, sh.points(br["xy"]))
        if ok.any():
            steiner_pts.extend(br["xy"][ok])
    tri_source = (
        sh.GeometryCollection([deck, sh.multipoints(np.asarray(steiner_pts, dtype=np.float64))])
        if steiner_pts else deck
    )
    triangles = sh.get_parts(sh.delaunay_triangles(tri_source))
    sh.prepare(deck)
    triangles = triangles[sh.covers(deck, triangles)]
    if abs(sh.area(triangles).sum() - deck.area) > 0.001:
        raise ValueError("Road deck has holes. Reduce STEP or split the long boundary edges.")
    city = list(city_roads())
    all_deck_samples = np.vstack([coast] + stages)

    def roam_deck_y(px, pz):
        d2 = (all_deck_samples[:, 0] - px) ** 2 + (all_deck_samples[:, 1] - pz) ** 2
        return float(all_deck_samples[int(np.argmin(d2)), 2])

    mouths = sh.union_all(exits(area, city, set(track["excluded_way_ids"]), deck_y_fn=roam_deck_y)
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
    v_s, v_norm, v_hw, v_lsig, v_mask = _bake_deck_markings(xz, indices, branches, ring)
    assert len(vertices) < 65536
    mark_s = v_s.astype("<f4").tobytes()
    mark_vn = np.clip(np.round(v_norm * 4096.0), -32767, 32767).astype("<i2").tobytes()
    mark_hw = np.clip(np.round((v_hw - 4.0) * 20.0), 0, 255).astype(np.uint8).tobytes()
    mark_ls = np.clip(np.round(v_lsig * 127.0), -127, 127).astype(np.int8).tobytes()
    mark_mk = np.clip(np.round(v_mask * 255.0), 0, 255).astype(np.uint8).tobytes()

    data = struct.pack("<III", len(vertices), len(flags), len(indices))
    data += xyz.tobytes() + bytes(flags) + np.asarray(indices, dtype="<u2").tobytes()
    data += mark_s + mark_vn + mark_hw + mark_ls + mark_mk
    path = ROOT / "xiamen_drive_area.bin"
    # Races read only the short JSON header. Free Roam uses the compressed geometry.
    masks = {s["id"]: race_blocks(s, city) for s in courses}
    header = json.dumps(masks, separators=(",", ":")).encode()
    path.write_bytes(b"XDA3" + struct.pack("<I", len(header)) + header
                     + struct.pack("<I", len(data)) + zlib.compress(data, 9))
    print(f"{len(courses)} courses, {len(branches)} branches, {len(triangles)} deck triangles, "
          f"{len(vertices)} verts, {len(flags)} wall spans, {flags.count(2)} striped spans, "
          f"{path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
