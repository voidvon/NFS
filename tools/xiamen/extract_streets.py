"""Refresh the local streets from Geofabrik's Fujian .osm.pbf (requires osmium).

The normal offline rebuild uses the small, checked-in ODbL extract only.
"""
import argparse
import json
from pathlib import Path

import osmium
from shapely.geometry import Polygon
from shapely import contains_xy, prepare

from build_xiamen_data import RAW_DIR, stitch_coastlines
from xiamen_geo import project

CLASSES = {"tertiary", "secondary_link", "tertiary_link", "residential",
           "living_street", "unclassified", "service"}
SOURCE = "https://download.geofabrik.de/asia/china/fujian.html"


def allowed(tags):
    if tags.get("highway") not in CLASSES or tags.get("area") == "yes":
        return False
    if any(tags.get(k) in ("private", "no", "permit", "customers", "agricultural", "forestry")
           for k in ("access", "vehicle", "motor_vehicle", "motorcar")):
        return False
    if tags.get("service") not in (None, "alley"):
        return False
    return tags.get("tunnel") == "yes" or (tags.get("tunnel", "no") == "no" and not tags.get("layer", "").startswith("-"))


def main(path):
    core = json.loads((RAW_DIR / "xiamen_core.json").read_text())["elements"]
    extra = json.loads((RAW_DIR / "xiamen_extra.json").read_text())["elements"]
    existing = {e["id"] for e in core + extra if "highway" in e.get("tags", {})}
    island = Polygon(stitch_coastlines(core)[0]).buffer(5)
    prepare(island)
    roads, tunnels = [], []
    reader = (osmium.FileProcessor(path).with_locations()
              .with_filter(osmium.filter.EntityFilter(osmium.osm.WAY))
              .with_filter(osmium.filter.KeyFilter("highway")))
    for way in reader:
        if way.id in existing or len(way.nodes) < 2 or not allowed(way.tags):
            continue
        if not all(n.location.valid() for n in way.nodes):
            continue
        pts = [(n.lat, n.lon) for n in way.nodes]
        if not any(24.41 < lat < 24.57 and 118.05 < lon < 118.21
                   and contains_xy(island, *project(lat, lon)) for lat, lon in pts):
            continue
        tags = {k: way.tags[k] for k in ("highway", "name", "bridge", "layer", "oneway")
                if k in way.tags}
        if way.tags.get("tunnel") == "yes":
            tags["tunnel"] = "yes"
            if "lanes" in way.tags:
                tags["lanes"] = way.tags["lanes"]
            tunnels.append([way.id, tags, pts])
        else:
            roads.append([way.id, tags, pts])
    data = {"attribution": "© OpenStreetMap contributors, https://www.openstreetmap.org/copyright",
            "license": "ODbL 1.0", "source": SOURCE,
            "timestamp": reader.header.get("osmosis_replication_timestamp"), "ways": sorted(roads), "tunnels": sorted(tunnels)}
    if not roads:
        raise ValueError("The extract has no streets on Xiamen Island")
    (RAW_DIR / "xiamen_streets.json").write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n")
    print(data["timestamp"], len(roads), "local ways")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pbf", type=Path)
    main(parser.parse_args().pbf)
