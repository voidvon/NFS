#!/usr/bin/env python3
"""Bake the Free Roam road deck and its guarded perimeter after changing tracks or chunks.

Run with NumPy and Shapely >= 2.1 (GEOS >= 3.10). Only the small compressed .bin ships with the game.
All distances below are in Godot world metres. XZ crossings of the current courses are
at grade. Do not weld a future overpass to a road below it.
"""
from collections import defaultdict, deque
import json
import math
from pathlib import Path

import struct
import zlib

import numpy as np
import shapely as sh
from shapely.geometry.polygon import orient

from xiamen_geo import MAP

ROOT = MAP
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


def city_roads(buildings, merges, bridges, streets):
    """Read streets and collect footprints in the same pass over the chunks."""
    for chunk in load("xiamen_manifest.json")["chunks"]:
        data = load("chunks/" + Path(chunk["file"]).name)
        buildings.extend(sh.Polygon(b["pts"]) for b in data["buildings"])
        for road in data["roads"]:
            if road.get("backdrop_for_stage", False) or road.get("tunnel"):
                continue
            rid = road.get("way_id", road["id"])
            pts = road["pts"]
            if len(pts) >= 2:
                if not road.get("stage_network"):
                    streets.append(road)
                # The westbound half of Zhannan straddles the free-roam
                # F4 boundary. Remove only the rail directly on its pavement.
                if rid in (702327020, 1034787699, 702327023, 702327025):
                    merges.setdefault(rid, []).append(sh.LineString(pts).buffer(road["width"] / 2))
                if "merge" in road:
                    # Only the short, graded overlap, never the full flyover.
                    # Either end of the overlap may be in the next chunk.
                    outer, inner, _, _ = road["merge"]
                    lo, hi = sorted((outer, inner))
                    start, end = max(0, lo - 1), min(len(pts) - 1, hi + 1)
                    if start < end:
                        arm = sh.LineString(pts[start:end + 1])
                        merges.setdefault(rid, []).append(arm.buffer(road["width"] / 2, cap_style="flat"))
                arr = np.asarray(pts, dtype=np.float64)
                segs = np.hypot(np.diff(arr[:, 0]), np.diff(arr[:, 1]))
                arc = np.concatenate([[0.0], np.cumsum(segs)])
                ys = np.asarray(road.get("ys", [0.0] * len(pts)), dtype=np.float64)
                if road["bridge"] and not road.get("stage_network"):
                    bridges.append((rid, arr, ys, arc, road["width"] / 2))
                yield (sh.LineString(pts), road["width"],
                       {rid}, road.get("stage_network", False),
                       road.get("preserve_y", False), arc, ys)


def overpasses(bridges, excluded, samples):
    """Only keep upper decks close enough to intersect roadside trees or lights."""
    index = sh.STRtree(sh.points(samples[:, :2]))
    keep = []
    for rid, pts, ys, arc, half in bridges:
        if rid in excluded:
            continue
        s = np.linspace(0, arc[-1], math.ceil(arc[-1] / STEP) + 1)
        xy = np.column_stack([np.interp(s, arc, axis) for axis in pts.T])
        y = np.interp(s, arc, ys)
        near = samples[index.nearest(sh.points(xy))]
        crossing = (np.linalg.norm(xy - near[:, :2], axis=1) < half + 24) & (y > near[:, 2] + 2.2)
        for (x, z), h in zip(xy[crossing], y[crossing]):
            keep.append([round(v, 2) for v in (x, z, h, half)])
    return keep


def exits(area, roads, excluded, racing=False, deck_y_fn=None, openings=None, joins=None):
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
            # This ground-level service road cuts across both legs of
            # the Yunding hairpin. Its second mouth was blocked when
            # the DEM followed the hillside below the race spline.
            return_arm = (not racing and ids == {552820668}
                          and p.distance(sh.Point(1729, 2632)) < 3)
            if deck_y_fn is not None and len(ys) == len(arc):
                road_y = float(np.interp(s, arc, ys))
                deck_y = float(deck_y_fn(p.x, p.y))
                if abs(road_y - deck_y) > 2.2 and not return_arm:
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
                mouth = p.buffer(rad)
                # A parallel carriageway briefly straying beyond the deck
                # edge needs a normal guardrail, not a no-entry barricade.
                if openings is not None and max(path.interpolate(t).distance(area)
                        for t in (max(0, s-22), min(path.length, s+22))) < 6:
                    continue
                mouths.append(mouth)
                if openings is None or (abs(road_y - deck_y) > 1.35 and not return_arm):
                    continue
                if joins is not None:
                    root = np.array(p.coords[0])
                    arm = np.array(max((a, b), key=area.distance).coords[0]) - root
                    # Restrict clearance to the local mouth. A way can pass
                    # under another part of the deck farther down the same road.
                    throat = p.buffer(rad + 5.5).intersection(path.buffer(width * .5 + .18))
                    joins.append((root, arm / np.linalg.norm(arm), width * .5, throat))
                openings.append([round(p.x, 2), round(p.y, 2), round(deck_y + 0.18, 2),
                                 round(rad, 2), next(iter(ids))])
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


def _arc(a, pivot, b):
    """Rational quadratic. Equal tangents give a circular fillet, unequal ones
    fit the available approach lengths without moving either straight."""
    u, v = pivot - a, b - pivot
    cos = np.dot(u, v) / (np.linalg.norm(u) * np.linalg.norm(v))
    weight = math.sqrt(max(0, (1 + cos) / 2))
    steps = max(4, math.ceil(math.acos(np.clip(cos, -1, 1)) / math.radians(9)))
    t = np.linspace(0, 1, steps + 1)[:, None]
    w = np.hstack(((1 - t)**2, 2 * weight * (1 - t) * t, t**2))
    return w @ np.array([a, pivot, b]) / w.sum(axis=1, keepdims=True)


def _grade_corner(path, base, triangles, height_at):
    """Continue the original edge heights across a small triangle strip.
    Minimise the area-weighted squared slope with the old edge fixed. A
    nearest-road height lookup here can jump to the other arm of a fork.
    """
    points = np.vstack((path, base[-2:0:-1]))
    index = {tuple(p): i for i, p in enumerate(points)}
    faces = sh.get_coordinates(triangles).reshape(-1, 4, 2)[:, :3]
    ids = np.array([[index[tuple(p)] for p in face] for face in faces])
    # Test at the same precision as the packed collision mesh.
    coords = points.astype("<f4").astype(float)[ids]
    edges = coords[:, 1:] - coords[:, :1]
    area2 = np.abs(np.linalg.det(edges))
    if not len(area2) or np.min(area2) < 0.04:
        return None
    # Each 2x3 matrix maps its three vertex heights to (dy/dx, dy/dz).
    slopes = np.linalg.inv(edges) @ np.array([[-1, 1, 0], [-1, 0, 1]])
    energy = np.zeros((len(points), len(points)))
    for tri, slope, weight in zip(ids, slopes, area2):
        energy[np.ix_(tri, tri)] += weight * (slope.T @ slope)
    y = np.zeros(len(points))
    y[[index[tuple(p)] for p in base]] = [height_at[tuple(p)] for p in base]
    free = slice(1, len(path) - 1)
    try:
        y[free] = np.linalg.solve(energy[free, free], -(energy @ y)[free])
    except np.linalg.LinAlgError:
        return None
    grade = slopes @ y.astype("<f4")[ids, None]
    if not np.isfinite(grade).all() or np.linalg.norm(grade, axis=1).max() > 0.20:
        return None
    return y[:len(path)]


def _round_perimeter(coords, kinds, joins, inside, walls, fills, clearings, height_at):
    """Replace only the inside of turns. Each new boundary encloses a paved
    strip against the old one, leaving the original road triangles untouched."""
    # Cut the cyclic list on a straight, away from any opening or sharp turn.
    delta = np.diff(coords, axis=0)
    heading = np.arctan2(delta[:, 1], delta[:, 0])
    turns = (heading - np.roll(heading, 1) + np.pi) % (2*np.pi) - np.pi
    scores = np.where((kinds == 1) & (abs(turns) < .03), np.linalg.norm(delta, axis=1), 0)
    seam = np.argmax(sum(np.roll(scores, i) for i in range(-4, 5)))
    xy = np.roll(coords[:-1], -seam, axis=0)
    xy = np.vstack((xy, xy[0]))
    kinds = np.roll(kinds, -seam)
    s = np.r_[0, np.cumsum(np.linalg.norm(np.diff(xy, axis=0), axis=1))]
    edits = {}
    used = np.zeros(len(kinds), dtype=bool)

    def add(i, j, path, flags, center, clearance):
        if i >= j or used[i:j].any():
            return False
        patch = sh.Polygon(np.vstack((path, xy[j-1:i:-1])))
        if not patch.is_valid or patch.area < 1 or sh.is_ccw(patch.exterior):
            return False
        if inside.intersects(patch) or walls.query(patch, "dwithin", distance=.5).size:
            return False
        tris = sh.get_parts(sh.constrained_delaunay_triangles(patch))
        y = _grade_corner(path, xy[i:j+1], tris, height_at)
        if y is None:
            return False
        height_at.update(zip(map(tuple, path), y))
        edits[i] = (j, path[:-1], flags)
        used[i:j] = True
        fills.append(tris)
        # Same X, Z, deck Y, radius convention as roam_openings.
        clearings.append([round(float(x), 2) for x in (*center, y[len(y) // 2] + 0.18, clearance)])
        return True

    # Detect the whole bend over 6 m on each side. Its individual spans can
    # already be tiny arcs, or a single sharp vertex where the ring joins.
    def direction(offset):
        sample = np.column_stack([np.interp(s + offset, s, axis) for axis in xy.T])
        vec = (sample - xy) * np.sign(offset)
        return np.arctan2(vec[:, 1], vec[:, 0])

    bend = np.degrees((direction(6) - direction(-6) + np.pi) % (2*np.pi) - np.pi)
    for k in np.argsort(-bend, kind="stable"):
        if bend[k] < 34:
            break
        if bend[k] > 130 or not 0 < k < len(kinds) or kinds[k-1] != 1 or kinds[k] != 1:
            continue
        for reach in (12, 10, 8, 6):
            i, j = np.searchsorted(s, [s[k] - reach, s[k] + reach])
            i = max(0, i - 1)
            j = min(len(kinds), j)
            if (kinds[i:j] != 1).any() or used[i:j].any():
                continue
            # Match the tangents of both approaches, including successive bends.
            a = xy[i+1] - xy[i]
            b = xy[j] - xy[j-1]
            basis = np.column_stack((a, b))
            pivot = xy[k]
            if abs(np.linalg.det(basis)) > 1e-4:
                u, v = np.linalg.solve(basis, xy[j] - xy[i])
                corner = xy[i] + a * u
                if min(u, v) > 0 and np.linalg.norm(corner - xy[k]) < 5:
                    pivot = corner
            arc = _arc(xy[i], pivot, xy[j])
            if add(i, j, arc, [1] * (len(arc)-1), xy[k], 9):
                break

    # Flare the exposed guardrail ends into confirmed ground-level streets.
    # Match the side street's heading even where it meets the deck obliquely.
    # Only 0/1 transitions qualify. Leave all striped closures (2) intact.
    for k in np.flatnonzero((kinds[:-1] + kinds[1:]) == 1) + 1:
        if not joins:
            break
        sign = 1 if kinds[k] == 0 else -1
        edge = xy[k]
        root, axis, width, _ = min(joins, key=lambda entry: math.dist(edge, entry[0]))
        if math.dist(edge, root) > width + 7:
            continue
        tangent = edge - xy[k-sign]
        tangent /= np.linalg.norm(tangent)
        outward = sign * np.array([-tangent[1], tangent[0]])
        sine = np.dot(outward, axis)
        if sine < 0.62:
            continue
        # Distance along the perimeter to a point just outside the lane.
        normal = sign * np.array([axis[1], -axis[0]])
        shift = (np.dot(root - edge, normal) - width - 0.65) / sine
        if not -6 < shift < 6:
            continue
        pivot = edge + tangent * shift
        mouth = k + sign if shift > -.45 else k
        if mouth != k and (not 0 <= mouth < len(xy) or used[min(k, mouth)]):
            mouth = k
        for reach in (9.5, 6.5, 4.5):
            target = s[k] - sign * (reach - shift)
            start = np.searchsorted(s, target)
            if sign == 1:
                start -= 1
            if start < 0 or start >= len(xy) or sign * (k-start) < 1:
                continue
            i, j = sorted((start, mouth))
            if (kinds[min(start,k):max(start,k)] != 1).any() or used[i:j].any():
                continue
            length = np.linalg.norm(pivot - xy[start])
            if length < 4 or length > 16:
                continue
            tip = pivot + axis * min(6.0, reach * .75)
            arc = _arc(xy[start], pivot, tip)
            # Run the asphalt seam along the edge of the incoming street.
            # A direct diagonal to the next coarse sample cuts a visible V
            # into the middle of the lane.
            lip = tip + normal * .92
            toe = pivot + axis * .65 + normal * .92
            if np.dot(xy[mouth] - pivot, normal) > 1.0:
                path = np.vstack([arc, lip, toe, xy[mouth]])
            else:
                path = np.vstack([arc, lip, xy[mouth]])
            flags = [1] * (len(arc)-1) + [0] * (len(path) - len(arc))
            if sign < 0:
                path, flags = path[::-1], flags[::-1]
            if add(i, j, path, flags, pivot, 8):
                break

    result, flags = [], []
    i = 0
    while i < len(kinds):
        if i in edits:
            i, path, spans = edits[i]
            result.extend(path)
            flags.extend(spans)
        else:
            result.append(xy[i])
            flags.append(kinds[i])
            i += 1
    result.append(xy[-1])
    assert len(result) == len(flags) + 1
    return result, flags


def _ease_approaches(streets, cuts, profiles):
    """Carry the grade limit past a new seam, including across streaming cells."""
    neighbours = defaultdict(list)
    overrides = {}
    protected = set()
    segments = {}
    for r in streets:
        nodes = [(*p, h) for p, h in zip(r["pts"], r["ys"])]
        if r["bridge"] or r.get("preserve_y") or r.get("shared_left"):
            protected.update(nodes)
            continue
        key = r["segment"]
        segments[key] = nodes
        if key in profiles:
            for i, y in profiles[key][1]:
                overrides[nodes[i]] = y
        # A short ramp between a fixed portal and the new surface has no
        # room beyond the portal. Share the rise over its entire length.
        for portal in r.get("portal_nodes", []):
            protected.add(nodes[portal])
            if key not in cuts or portal not in (0, len(nodes)-1):
                continue
            end = min(cuts[key]) if portal == 0 else max(cuts[key])+1
            start, stop = sorted((portal, end))
            run = nodes[start:stop+1]
            if len(run) < 3 or nodes[end] not in overrides:
                continue
            arc = np.r_[0., np.cumsum(np.linalg.norm(np.diff(np.array(run)[:, :2], axis=0), axis=1))]
            old = [overrides.get(p, p[2]) for p in run]
            if arc[-1] > 50 or np.all(abs(np.diff(old)) <= .19 * np.diff(arc)):
                continue
            y = np.interp(arc, [0., arc[-1]], [old[0], old[-1]])
            for i in range(1, len(run)-1):
                overrides[run[i]] = float(y[i])
                profiles[key][1].append([start+i, round(float(y[i]), 4)])
        for i, (p, q) in enumerate(zip(nodes, nodes[1:])):
            if i in cuts.get(key, ()):
                continue
            limit = .176 * math.dist(p[:2], q[:2])
            neighbours[p].append((q, limit))
            neighbours[q].append((p, limit))

    fixed = protected.union(overrides)
    queue = deque(overrides)
    while queue:
        p = queue.popleft()
        y = overrides[p]
        for q, limit in neighbours[p]:
            if q in fixed:
                continue
            # Only reduce a slope steepened by changing the seam. Do not
            # propagate pre-existing grades on unrelated streets.
            target = min(max(q[2], y-limit), y+limit)
            if (y-p[2]) * (target-q[2]) <= 0:
                continue
            prev = overrides.get(q, q[2])
            if abs(target-q[2]) > abs(prev-q[2]) + .0001:
                overrides[q] = target
                queue.append(q)
    for key, nodes in segments.items():
        additional = [[i, round(overrides[p], 4)] for i, p in enumerate(nodes)
                      if p in overrides and p not in fixed]
        if additional:
            profiles.setdefault(key, [[], []])[1].extend(additional)


def _street_aprons(openings, streets, perimeter, height_at):
    """Replace the first spans of each surface street with one continuous deck.

    Cut against the final perimeter (including the flared corners), not against
    a constant-height plane through the nearest centreline sample. Opposing
    lanes often overlap, so triangulate their union only once.
    """
    from build_road_supports import cross_sections

    by_way = {}
    for x, z, y, radius, wid in openings:
        by_way.setdefault(wid, []).append(sh.Point(x, z))
    # A side road often meets another street or its opposing lane just
    # outside the deck. Include the adjoining arm only at a common XYZ node.
    # Never promote an intersection in projection alone to a road junction.
    shared = {}
    for r in streets:
        wid = r.get("way_id", r["id"])
        if wid not in by_way or r["bridge"] or r.get("preserve_y"):
            continue
        for p, h in zip(r["pts"], r["ys"]):
            if any(math.dist(p, op.coords[0]) < 32 for op in by_way[wid]):
                shared.setdefault((*p, h), set()).add(wid)
    seeds = {}
    for r in streets:
        wid = r.get("way_id", r["id"])
        if r["bridge"] or r.get("preserve_y") or r.get("stage_network"):
            continue
        for p, h in zip(r["pts"], r["ys"]):
            if shared.get((*p, h), set()) - {wid}:
                seeds.setdefault(wid, set()).add(tuple(p))
    # Staggered forks and divided streets: the two lanes don't share a
    # centreline node at the cut. Include both shoulders of these landings.
    for wid, pt in (
        (472081150, (-4837, 4280)), (1336352379, (-4824, 4272)),  # Siming South
        (127162558, (-5117, 4464)), (1336352380, (-5119, 4470)),  # Zhenhai slip
        (129196375, (-948, 5846)), (479151647, (-947, 5845)),  # Wenping
        (127162345, (-2924, 6278)), (1329802045, (-2924, 6278)),  # Daxue
        (127162345, (-2954, 6273)), (166294755, (-2949, 6266)),
        (1467507545, (-5200, 3206)), (653035857, (-5218, 3229)),  # Xiahe
        (474170676, (-5221, 3230)),
        (912621804, (-5355, 1293)),  # local lanes under Hubin West
        (166303181, (-2217, 3048)),  # Zhannan west approach
        (662747833, (-4981, 4847)), (662747834, (-4981, 4847)),  # Shoushan
    ):
        seeds.setdefault(wid, set()).add(pt)
    for wid, pts in seeds.items():
        by_way.setdefault(wid, []).extend(sh.Point(p) for p in sorted(pts))
    edges = np.concatenate([np.stack((p[:-1], p[1:]), axis=1) for p in perimeter])
    tree = sh.STRtree(sh.linestrings(edges))
    deck = sh.Polygon(perimeter[0], perimeter[1:])
    assert deck.is_valid
    sh.prepare(deck)
    pieces = []
    # Key overrides by segment, since vertices repeat across streaming cells.
    cuts, targets = {}, {}
    for r in streets:
        wid = r.get("way_id", r["id"])
        if wid not in by_way or r["bridge"] or r.get("preserve_y") or r.get("stage_network"):
            continue
        line = sh.LineString(r["pts"])
        near = [p for p in by_way[wid] if p.distance(line) < 40]
        if not near:
            continue
        sections = cross_sections(r)[:, ::2]
        for i, (a, b) in enumerate(zip(sections, sections[1:])):
            axis = sh.LineString(r["pts"][i:i+2])
            if not any(axis.distance(p) < r["width"] * .5 + 10 for p in near):
                continue
            span = sh.Polygon([a[0], a[1], b[1], b[0]])
            if not span.is_valid:
                continue
            cuts.setdefault(r["segment"], []).append(i)
            if deck.covers(span):
                continue
            pieces.append(span)
            for j in (i, i+1):
                pt = tuple(r["pts"][j])
                targets[pt] = r["ys"][j]
    if not pieces:
        return [], {}, []
    # Every new vertex on the seam inherits its Y by interpolation on
    # the actual wall segment. The other end meets a full street section.
    def curb(p):
        q = sh.Point(p)
        k = tree.nearest(q)
        a, b = edges[k]
        t = tree.geometries[k].project(q, normalized=True)
        return (1-t)*height_at[tuple(a)] + t*height_at[tuple(b)], q.distance(tree.geometries[k])

    levels = {}
    for pt, y in targets.items():
        h, d = curb(pt)
        # Leave room to change slope without pulling a short section
        # through the main road. Beyond the approach use the normal street.
        levels[pt] = round(float(np.clip(y, h-.16*d, h+.16*d)), 3) if abs(h-y) < 3 else y

    # Pin every curb point. At the street end use one shared unknown for
    # both shoulders, so the following uncut ribbon meets the whole edge.
    anchors, nodes = [], []
    for r in streets:
        if r.get("way_id", r["id"]) not in by_way or r["bridge"] or r.get("preserve_y"):
            continue
        sections = cross_sections(r)[:, ::2]
        spans = cuts.get(r["segment"], [])
        for i, p in enumerate(r["pts"]):
            if tuple(p) in levels and (i not in spans or i-1 not in spans):
                anchors.append(sh.LineString(sections[i]))
                nodes.append(tuple(p))
    lines = sh.STRtree(anchors)
    # Close the narrow tapered median where the two Zhenhai arms
    # spread apart on the approach to the Lujiang T-junction.
    def inner_edge(wid):
        parts = sorted((r for r in streets if r["id"] == wid),
                       key=lambda r: int(r["segment"].split(":")[1]))
        return [p for j, r in enumerate(parts) for p in cross_sections(r)[int(j > 0):, 0]]

    east, west = inner_edge(472081150), inner_edge(1336352380)
    if east and west:
        median = sh.Polygon(east[1:4] + west[-4:-1])
        assert median.is_valid and median.area < 100, "Check the Zhenhai median after resampling"
        pieces.append(median)
    # Snap adjacent mitres before union. At float32 precision otherwise
    # two pieces can acquire separate heights at the same corner.
    surface = sh.union_all(pieces, grid_size=.0001).difference(deck)
    patches = []
    for patch in sh.get_parts(surface):
        triangles = sh.get_parts(sh.constrained_delaunay_triangles(patch))
        coords = sh.get_coordinates(triangles).reshape(-1, 4, 2)[:, :3]
        # Cull degenerate faces at Godot's vertex precision.
        packed = coords.astype("<f4").astype(float)
        edges2 = packed[:, 1:] - packed[:, :1]
        keep = abs(np.linalg.det(edges2)) > 1.e-5
        if not keep.any():
            continue
        patches.append(triangles[keep])
        points, inv = np.unique(coords[keep].reshape(-1, 2), axis=0, return_inverse=True)
        groups, keys, fixed, y = {}, [], {}, []
        for p in points:
            h, d = curb(p)
            k = lines.nearest(sh.Point(p))
            node = nodes[k] if lines.geometries[k].distance(sh.Point(p)) < .002 else None
            key = node if node is not None and d > .001 else tuple(p)
            if key not in groups:
                groups[key] = len(y)
                if d <= .001:
                    fixed[len(y)] = h
                elif node is not None:
                    h = levels[node]
                else:
                    h = levels[nodes[k]]
                y.append(h)
            keys.append(groups[key])
        # Each 2x3 operator maps the heights of a triangle to its slope.
        # Penalise excess grade on slivers without moving the main road.
        ids = np.array(keys)[inv.reshape(-1, 3)]
        grad = np.linalg.inv(edges2[keep]) @ np.array([[-1, 1, 0], [-1, 0, 1]])
        basis = grad @ np.eye(len(y))[ids]
        weights = np.array([6. if key in levels else .02 for key in groups])
        target = np.array(y)
        initial = target.copy()
        free = [i for i in range(len(y)) if i not in fixed]
        if free:
            kernel = basis.transpose(0, 2, 1) @ basis
            penalty = np.ones(len(ids))
            for _ in range(8):
                matrix = np.diag(weights) + np.einsum('i,ijk->jk', penalty, kernel)
                rhs = weights*initial - matrix[:, list(fixed)] @ target[list(fixed)]
                target[free] = np.linalg.solve(matrix[np.ix_(free, free)], rhs[free])
                grade = np.linalg.norm(basis @ target, axis=1)
                if grade.max() <= .205:
                    break
                penalty *= np.clip((grade/.195)**2, 1., 12.)
        for p, k in zip(points, keys):
            height_at[tuple(p)] = float(target[k])
        for node, k in groups.items():
            if node in levels:
                levels[node] = round(float(target[k]), 4)
    tris = np.concatenate(patches)
    profiles = {}
    for r in streets:
        if r.get("way_id", r["id"]) not in by_way or r.get("preserve_y") or r["bridge"]:
            continue
        spans = cuts.get(r["segment"], [])
        heights = [[i, levels[tuple(p)]] for i, p in enumerate(r["pts"])
                   if tuple(p) in levels and (i not in spans or i-1 not in spans)]
        if heights or spans:
            profiles[r["segment"]] = [spans, heights]
    _ease_approaches(streets, cuts, profiles)
    print(f"Stitched {len(pieces)} approach spans into {len(tris)} triangles")
    return tris, profiles, sh.get_coordinates(tris)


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
    buildings = []
    merges = {}
    bridges = []
    streets = []
    city = list(city_roads(buildings, merges, bridges, streets))
    walls = sh.STRtree(buildings)
    all_deck_samples = np.vstack([coast] + stages)

    def roam_deck_y(px, pz):
        d2 = (all_deck_samples[:, 0] - px) ** 2 + (all_deck_samples[:, 1] - pz) ** 2
        return float(all_deck_samples[int(np.argmin(d2)), 2])

    openings, joins = [], []
    ends = end_blocks(area, ring, coast, stages)
    # Long shallow merges have no single circular mouth. Use their actual
    # footprint, keeping the ordinary street test and race masks independent.
    excluded = set(track["excluded_way_ids"])
    ramp_area = sh.union_all([part for rid in merges.keys() - excluded for part in merges[rid]])
    sh.prepare(ramp_area)
    mouths = sh.union_all(exits(area, city, excluded.union(merges),
                                deck_y_fn=roam_deck_y, openings=openings, joins=joins) + ends)
    # Open only the exterior spans at verified joins. The endpoint of the ring
    # has an exact OSM continuation north of Software Park II.
    for i in (0, -1):
        if not any(math.dist(coast[i, :2], op[:2]) < 2 for op in openings):
            continue
        for op in openings:
            if math.dist(coast[i, :2], op[:2]) < 2:
                op[3] = max(op[3], float(ring_hw[i]) + CURB)
    gaps = sh.union_all([sh.Point(x, z).buffer(rad + 1) for x, z, y, rad, rid in openings])
    sh.prepare(gaps)
    throats = sh.union_all([entry[3] for entry in joins])
    sh.prepare(throats)
    # Clockwise exterior and counterclockwise holes give inward normals in Godot XZ.
    area = orient(area, sign=-1.0)
    # Store the perimeter loops first, repeating the first point at the end. Each byte
    # describes the next span: 0 = break, 1 = guardrail, 2 = striped roadblock.
    vertices, flags, fills, clearings = [], [], [], []
    # Ignore roundoff along the shared perimeter when checking for overlaps.
    inside = area.buffer(-0.005)
    sh.prepare(inside)
    loops = sh.get_rings(area.segmentize(STEP))
    original = sh.get_coordinates(loops)
    height_at = dict(zip(map(tuple, original), heights(original, stages, coast, ring)))
    perimeter = []
    for loop in loops:
        coords = sh.get_coordinates(loop)
        midpoints = sh.points((coords[:-1] + coords[1:]) * 0.5)
        kinds = 1 + sh.contains(mouths, midpoints).astype(np.uint8)
        kinds[sh.contains(gaps, midpoints)] = 0
        # Clear each exposed span for both rendering and collision. A series
        # of small clearances follows the slope without reaching the far curb
        # or flattening the ramp to one constant street height.
        for i in np.flatnonzero(sh.contains(ramp_area, midpoints)):
            kinds[i] = 0
            y = (height_at[tuple(coords[i])] + height_at[tuple(coords[i+1])]) * 0.5
            clearings.append([round(v, 2) for v in (midpoints[i].x, midpoints[i].y, y + 0.18, 4.0)])
        coords, kinds = _round_perimeter(coords, kinds, joins, inside, walls, fills, clearings, height_at)
        # No panel may end inside the verified joining lane. Check the
        # whole segment, not just its midpoint, especially at acute angles.
        spans = sh.linestrings(np.stack([coords[:-1], coords[1:]], axis=1))
        kinds = np.array(kinds)
        kinds[sh.intersects(throats, spans)] = 0
        perimeter.append(np.asarray(coords))
        vertices.extend(coords)
        flags.extend(kinds)
        flags.append(0)
    if fills:
        pads = np.concatenate(fills)
        if abs(sh.area(pads).sum() - sh.union_all(pads).area) > 0.001:
            raise ValueError("Overlapping junction corners")
        triangles = np.concatenate([triangles, pads])
    print(f"Rounded {len(fills)} junction corners")
    aprons, profiles, apron_pts = _street_aprons(openings, [r for r in streets if r.get("way_id", r["id"]) not in excluded],
                                                perimeter, height_at)
    if len(aprons):
        triangles = np.concatenate([triangles, aprons])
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
    y = np.empty(len(vertices))
    y[:len(flags)] = [height_at[tuple(p)] for p in vertices[:len(flags)]]
    y[len(flags):] = heights(xz[len(flags):], stages, coast, ring)
    apron_ids = [ids[tuple(p)] for p in apron_pts]
    y[apron_ids] = [height_at[tuple(p)] for p in apron_pts]
    xyz = np.column_stack((xz[:, 0], y, xz[:, 1])).astype("<f4")
    v_s, v_norm, v_hw, v_lsig, v_mask = _bake_deck_markings(xz, indices, branches, ring)
    v_mask[apron_ids] = 0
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
    masks["roam_openings"] = openings
    masks["roam_aprons"] = profiles
    masks["roam_corners"] = clearings
    masks["roam_overpasses"] = overpasses(bridges, excluded, all_deck_samples)
    print(f"{len(openings)} at-grade street connections and {len(merges)} ramp merges in Free Roam")
    header = json.dumps(masks, separators=(",", ":")).encode()
    path.write_bytes(b"XDA3" + struct.pack("<I", len(header)) + header
                     + struct.pack("<I", len(data)) + zlib.compress(data, 9))
    print(f"{len(courses)} courses, {len(branches)} branches, {len(triangles)} deck triangles, "
          f"{len(vertices)} verts, {len(flags)} wall spans, {flags.count(2)} striped spans, "
          f"{path.stat().st_size} bytes")


if __name__ == "__main__":
    main()
