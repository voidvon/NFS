"""Xiamen local tangent approximation. East +X, north -Z, metres throughout."""
import math
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUTPUT = Path(os.environ.get("XIAMEN_OUTPUT", ROOT))
MAP = OUTPUT / "resources/xiamen"
PREVIEWS = OUTPUT / "tools/xiamen"
REF_LAT = 24.492
REF_LON = 118.126
METERS_PER_DEG_LAT = 110760.0
METERS_PER_DEG_LON = 111320.0 * math.cos(math.radians(REF_LAT))
WORLD_SCALE = VERTICAL_SCALE = 1.0
GRID_MIN_X, GRID_MAX_X = -7600.0, 8600.0
GRID_MIN_Z, GRID_MAX_Z = -9000.0, 8800.0


def project(lat, lon):
    return ((lon - REF_LON) * METERS_PER_DEG_LON * WORLD_SCALE,
            (REF_LAT - lat) * METERS_PER_DEG_LAT * WORLD_SCALE)


def unproject(x, z):
    return (REF_LAT - z / WORLD_SCALE / METERS_PER_DEG_LAT,
            REF_LON + x / WORLD_SCALE / METERS_PER_DEG_LON)
