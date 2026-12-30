"""Precompute static planting exclusions. Active tracks and portals are overlaid at runtime."""
import json
import math
from pathlib import Path
import struct
import zlib

import numpy as np
from PIL import Image, ImageDraw

from xiamen_geo import GRID_MIN_X, GRID_MIN_Z, GRID_MAX_X, GRID_MAX_Z, MAP

W, H = 1280, 1408  # Keep ~12.6 m cells. Matches XiamenScatterManager.
SX = (W - 1) / (GRID_MAX_X - GRID_MIN_X)
SZ = (H - 1) / (GRID_MAX_Z - GRID_MIN_Z)


def pixels(points):
    return [(round((x - GRID_MIN_X) * SX), round((z - GRID_MIN_Z) * SZ)) for x, z in points]


def main():
    overview = json.loads((MAP / "xiamen_overview.json").read_text())
    ocean = Image.open(MAP / "xiamen_ocean_mask.png").resize((W, H), Image.Resampling.NEAREST)
    mask = (np.asarray(ocean) <= 127).astype(np.uint8)
    layers = {bit: Image.new("L", (W, H)) for bit in (1, 8, 16, 32)}
    draws = {bit: ImageDraw.Draw(layer) for bit, layer in layers.items()}
    for key, bit in (("lakes", 1), ("beaches", 32)):
        for poly in overview[key]:
            pts = pixels(poly["pts"])
            draws[bit].polygon(pts, fill=bit)
            if key == "lakes":
                draws[bit].line(pts + pts[:1], fill=bit, width=3)
    shade = Image.new("L", (W, H))
    shadow = ImageDraw.Draw(shade)
    circles = []
    for entry in json.loads((MAP / "xiamen_manifest.json").read_text())["chunks"]:
        chunk = json.loads((MAP / "chunks" / Path(entry["file"]).name).read_text())
        for road in chunk["roads"]:
            extra = 18 if road["class"] in ("apron", "runway", "taxiway") else 4.5
            radius = math.ceil((road["width"] / 2 + extra) * SX)
            if not road.get("tunnel"):
                draws[8].line(pixels(road["pts"]), fill=8, width=2 * radius + 1, joint="curve")
            else:
                for bit, run in [(1, road["pts"][:5]), (2, road["pts"][-5:])]:
                    if road["portals"] & bit:
                        draws[8].line(pixels(run), fill=8, width=2 * radius + 1, joint="curve")
        for building in chunk["buildings"]:
            pts = pixels(building["pts"])
            draws[16].polygon(pts, fill=16)
            draws[16].line(pts + pts[:1], fill=16, width=3)
            shadow.line(pts + pts[:1], fill=255)
            center = (building["cx"], building["cz"])
            radius = max(4, max(math.dist(center, p) for p in building["pts"]))
            circles.append((*center, radius + 4))
    draws[8].rectangle(pixels([(-1440, -6800), (1900, -4300)]), fill=8)
    for layer in layers.values():
        mask |= np.asarray(layer)
    data = mask.tobytes() + shade.tobytes() + np.asarray(circles, dtype="<f4").tobytes()
    (MAP / "xiamen_scatter.bin").write_bytes(struct.pack("<4sIII", b"XSC1", W, H, len(data)) +
                                              zlib.compress(data, 9))


if __name__ == "__main__":
    main()
