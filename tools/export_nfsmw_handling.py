#!/usr/bin/env python3
"""Export NFS:MW (2005) vehicle handling & camera data from GLOBAL/attributes.bin to JSON."""

import json
import math
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tailslab" / "serializers" / "misc"))
from nfsmw_attributes import NfsmwVault, vlt_hash  # noqa: E402

ATTR_PATH = Path("/Users/voidvon/Downloads/games/Need for Speed Most Wanted C/GLOBAL/attributes.bin")
OUT_JSON = Path(__file__).resolve().parent.parent / "resources" / "nfsmw_handling.json"

CAR_MAP = {
    "BMWM3GTRE46": "bmwm3gtre46",
    "BMWM3GTR": "bmwm3gtr",
    "911GT2": "911gt2",
    "911TURBO": "911turbo",
    "997S": "997s",
}

# Real-world reference specs for non-NFS:MW cars (NOT extracted from attributes.bin).
EXTRA_CARS = {
    "AMG_GT_BLACK_SERIES": {
        "source": "estimated_real_spec",
        "torque_unit": "Nm",
        "mass_kg": 1520.0,
        "torque_curve": [260.0, 420.0, 680.0, 800.0, 800.0, 790.0, 760.0, 700.0, 610.0],
        "idle_rpm": 850.0,
        "redline_rpm": 7200.0,
        "max_rpm": 7500.0,
        "gears": [3.40, 2.19, 1.63, 1.29, 1.03, 0.84, 0.71],
        "final_drive": 3.45,
        "reverse_ratio": 3.10,
        "shift_time": 0.14,
        "wheel_base": 2.630,
        "front_axle": 1.320,
        "aero_coeff": 0.34,
        "front_weight_bias": 0.50,
        "drag_coeff": 0.36,
        "aero_cg": 48.0,
        "wheel_radius_front": 0.333,
        "wheel_radius_rear": 0.355,
        "grip_scale_front": 1.18,
        "grip_scale_rear": 1.22,
        "dynamic_grip_front": 2.05,
        "dynamic_grip_rear": 2.12,
        "static_grip_front": 2.35,
        "static_grip_rear": 2.45,
        "steering_ratio": 0.92,
        "yaw_control": [0.22, 0.55, 0.88, 1.10],
        "yaw_speed": 0.34,
        "torque_split": 0.0,
        "differential": [0.80, 0.80, 0.00],
        "brake_lock": 3.2,
        "brake_front": 560.0,
        "brake_rear": 460.0,
        "ebrake": 900.0,
        "turbo_boost": 0.28,
        "top_speed_kmh": 325.0,
    }
}


def read_f(data: bytes, base: int, off: int) -> float:
    return float(struct.unpack_from("<f", data, base + off)[0])


def hfov_4_3_to_vfov_deg(hfov_deg: float) -> float:
    half_h = math.radians(hfov_deg) * 0.5
    return round(math.degrees(2.0 * math.atan(math.tan(half_h) / (4.0 / 3.0))), 2)


def export_car(vault: NfsmwVault, data: bytes, name: str) -> dict:
    pv = vault.layout(vlt_hash("pvehicle"), name)
    ch = vault.layout(vlt_hash("chassis"), name)
    en = vault.layout(vlt_hash("engine"), name)
    tr = vault.layout(vlt_hash("transmission"), name)
    ti = vault.layout(vlt_hash("tires"), name)
    br = vault.layout(vlt_hash("brakes"), name)
    ind = vault.layout(vlt_hash("induction"), name)

    # Gears: array at +0x08 (R), +0x0c (N), +0x10.. (1..6)
    gears = []
    for i in range(6):
        g = read_f(data, tr, 0x10 + i * 4)
        if g > 0.1:
            gears.append(round(g, 4))

    # Verified wheel radius formula from tailslab/serializers/misc/nfsmw_attributes.py
    radii = []
    for axle in range(2):
        aspect = read_f(data, ti, 0x28 + 4 * axle)
        rim = read_f(data, ti, 0x30 + 4 * axle)
        width = read_f(data, ti, 0x40 + 4 * axle)
        radii.append(round((rim * 0.0254 + width * 0.01 * aspect * 0.002) / 2.0, 4))

    # Optional induction high boost multiplier (field +0x18 if valid)
    turbo_boost = 0.0
    if ind is not None:
        b = read_f(data, ind, 0x18)
        if 0.0 < b < 1.0:
            turbo_boost = round(b, 4)

    # NFS:MW stores torque in lb-ft; convert to SI Nm (x 1.3558).
    torque_nm = [round(read_f(data, en, 0x08 + i * 4) * 1.3558, 2) for i in range(9)]

    return {
        "source": f"nfsmw_attributes.bin:{name}",
        "torque_unit": "Nm",
        "torque_conversion": "lb_ft_x_1.3558",
        "mass_kg": round(read_f(data, pv, 0x38), 2),
        "torque_curve": torque_nm,
        "idle_rpm": round(read_f(data, en, 0x5C), 1),
        "redline_rpm": round(read_f(data, en, 0x58), 1),
        "max_rpm": round(read_f(data, en, 0x54), 1),
        "gears": gears,
        "final_drive": round(read_f(data, tr, 0x80), 4),
        "reverse_ratio": round(read_f(data, tr, 0x08), 4),
        "shift_time": round(read_f(data, tr, 0x7C), 3),
        "wheel_base": round(read_f(data, ch, 0x54), 3),
        "front_axle": round(read_f(data, ch, 0x64), 3),
        "aero_coeff": round(read_f(data, ch, 0x68), 4),
        "front_weight_bias": round(read_f(data, ch, 0x6C) * 0.01, 4),
        "drag_coeff": round(read_f(data, ch, 0x70), 4),
        "aero_cg": round(read_f(data, ch, 0x5C), 2),
        "track_width_front": round(read_f(data, ch, 0x20), 3),
        "track_width_rear": round(read_f(data, ch, 0x24), 3),
        "spring_stiffness_front": round(read_f(data, ch, 0x38), 1),
        "spring_stiffness_rear": round(read_f(data, ch, 0x3C), 1),
        "swaybar_stiffness_front": round(read_f(data, ch, 0x48), 1),
        "swaybar_stiffness_rear": round(read_f(data, ch, 0x4C), 1),
        "roll_center_in": round(read_f(data, ch, 0x50), 2),
        "wheel_radius_front": radii[0],
        "wheel_radius_rear": radii[1],
        "yaw_control": [round(read_f(data, ti, 0x08 + i * 4), 3) for i in range(4)],
        "yaw_speed": round(read_f(data, ti, 0x4C), 3),
        "grip_scale_front": round(read_f(data, ti, 0x18), 3),
        "grip_scale_rear": round(read_f(data, ti, 0x1C), 3),
        "dynamic_grip_front": round(read_f(data, ti, 0x20), 3),
        "dynamic_grip_rear": round(read_f(data, ti, 0x24), 3),
        "static_grip_front": round(read_f(data, ti, 0x38), 3),
        "static_grip_rear": round(read_f(data, ti, 0x3C), 3),
        "steering_ratio": round(read_f(data, ti, 0x48), 3),
        "torque_split": round(read_f(data, tr, 0x70), 3),
        "differential": [round(read_f(data, tr, 0x34 + i * 4), 3) for i in range(3)],
        "brake_lock": round(read_f(data, br, 0x04), 3),
        "brake_front": round(read_f(data, br, 0x08), 2),
        "brake_rear": round(read_f(data, br, 0x0C), 2),
        "ebrake": round(read_f(data, br, 0x10), 2),
        "turbo_boost": turbo_boost,
    }


def export_cameras(vault: NfsmwVault, data: bytes) -> dict:
    cls = vlt_hash("camerainfo")
    out = {}
    for name in ("close", "far", "bumper", "hood", "drift"):
        at = vault.layout(cls, name)
        if at is None:
            continue
        lag_lo = read_f(data, at, 0x28)
        lag_hi = read_f(data, at, 0x2C)
        hfov_lo = read_f(data, at, 0x38)
        hfov_hi = read_f(data, at, 0x3C)
        h_lo = read_f(data, at, 0x48)
        h_hi = read_f(data, at, 0x4C)
        out[name] = {
            "source": f"nfsmw_attributes.bin:camerainfo.{name}",
            "lag_low_m": round(lag_lo, 3),
            "lag_high_m": round(lag_hi, 3),
            "hfov_4_3_low": round(hfov_lo, 2),
            "hfov_4_3_high": round(hfov_hi, 2),
            "vfov_low": hfov_4_3_to_vfov_deg(max(hfov_lo, 60.0)),
            "vfov_high": hfov_4_3_to_vfov_deg(max(hfov_hi, 60.0)),
            "height_low_m": round(h_lo, 3),
            "height_high_m": round(h_hi, 3),
        }
    return out


def export_nos(vault: NfsmwVault, data: bytes) -> dict:
    cls = vlt_hash("nos")
    out = {}
    for name in ("nos_base", "nos_top"):
        at = vault.layout(cls, name)
        if at is None:
            continue
        raw = [round(read_f(data, at, i * 4), 3) for i in range(8)]
        out[name] = {
            "source": f"nfsmw_attributes.bin:nos.{name}",
            "raw_floats": raw,
            "torque_boost_inferred": raw[1],
            "capacity_sec_inferred": raw[4],
        }
    return out


def main() -> None:
    data = ATTR_PATH.read_bytes()
    vault = NfsmwVault(data)
    cars = {gid: export_car(vault, data, vlt_name) for gid, vlt_name in CAR_MAP.items()}
    cars.update(EXTRA_CARS)
    payload = {
        "schema": "nfsmw_handling_v2",
        "cars": cars,
        "cameras": export_cameras(vault, data),
        "nos": export_nos(vault, data),
    }
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"Wrote {OUT_JSON} ({OUT_JSON.stat().st_size} bytes)")
    for cid, spec in cars.items():
        print(
            f"  {cid:20s} mass={spec['mass_kg']:6.1f} peak_tq={max(spec['torque_curve']):5.1f} "
            f"red={spec['redline_rpm']:4.0f} gears={len(spec['gears'])} fd={spec['final_drive']:.2f} "
            f"r={spec['wheel_radius_rear']:.3f} cd={spec['drag_coeff']:.3f} grip={spec['static_grip_rear']:.2f}"
        )
    print("Cameras:")
    for cname, c in payload["cameras"].items():
        print(
            f"  {cname:8s} lag={c['lag_low_m']:6.2f}->{c['lag_high_m']:6.2f} "
            f"h={c['height_low_m']:.2f}->{c['height_high_m']:.2f} vfov={c['vfov_low']:.1f}->{c['vfov_high']:.1f}"
        )


if __name__ == "__main__":
    main()
