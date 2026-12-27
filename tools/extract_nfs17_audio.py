#!/usr/bin/env python3
"""Extract curated audio assets from 《极品飞车17》 (NFS: Most Wanted 2012 Mobile).

Source root: /Users/voidvon/Downloads/games/极品飞车17/extracted/obb_assets/published/sounds/
All FSB5 banks in this source are unencrypted PCM16 (mode=2, flags=0x0).
Engine/transmission samples are attenuated -6 dB with 6ms micro-fades to avoid clipping.
Local development & personal testing only; do NOT redistribute.
"""

from __future__ import annotations

import shutil
import struct
import wave
from pathlib import Path
from typing import Dict, List, Set, Tuple

import numpy as np

NFS17_ROOT = Path("/Users/voidvon/Downloads/games/极品飞车17/extracted/obb_assets/published/sounds")
REPO_ROOT = Path(__file__).resolve().parents[1]
OUT_ROOT = REPO_ROOT / "assets" / "audio"

FREQ_MAP = {1: 8000, 2: 11000, 3: 11025, 4: 16000, 5: 22050, 6: 24000, 7: 32000, 8: 44100, 9: 48000}

# Curated BGM MP3s (~27 MB total, native Godot AudioStreamMP3)
MUSIC_PICKS = {
    "frontend_01.mp3": "frontend_01.mp3",
    "loading_01.mp3": "loading_01.mp3",
    "c_d - the chase.mp3": "race_chase.mp3",
    "03_Stop When The Red Lights Flash.mp3": "race_red_lights.mp3",
    "Heavans Basement I Am ElectricCLEAN.mp3": "race_electric.mp3",
    "Chemical Bros--GalvanizeCLEAN.mp3": "race_galvanize.mp3",
}

# FSB5 extraction plan:
# (relative_fsb, out_subdir, allowed_names_or_None, gain_db, fade_ms, mode, target_rms_db)
# mode: "loop" = phase-aligned seamless overlap loop (no fade-to-zero cutout),
#       "oneshot" = short head/tail micro-fade to avoid clicks.
# target_rms_db: if not None, RMS-normalize each wave (peak-capped at -1.5 dBFS) so crossfades stay flat.
FSB_EXTRACTIONS: List[Tuple[str, str, Set[str] | None, float, float, str, float | None]] = [
    ("cars/mer_sls_amg_10.fsb", "engines/amg", {
        "slsamg_idle", "slsamg_onverylow", "slsamg_onlow", "slsamg_onmid", "slsamg_onhigh",
        "slsamg_offverylow", "slsamg_offlow", "slsamg_offmid", "slsamg_offhigh", "slsamg_limiter",
    }, -6.0, 28.0, "loop", -12.5),
    ("cars/bmw_m3_gts_10.fsb", "engines/m3", {
        "m3_idle", "m3_onidle", "m3_onverylow_1", "m3_onverylow_2",
        "m3_onlow", "m3_onmid", "m3_onhigh",
        "m3_offidle", "m3_offverylow", "m3_offlow", "m3_offmid", "m3_offhigh", "m3_limiter",
    }, -6.0, 28.0, "loop", -12.5),
    ("cars/por_gt3_rs_10.fsb", "engines/porsche", {
        "gt3rs_idle", "gt3rs_onverylow", "gt3rs_onlow", "gt3rs_onmid", "gt3rs_onhigh",
        "gt3rs_offverylow", "gt3rs_offlow", "gt3rs_offmid", "gt3rs_offhigh",
        "gt3rs_onlimiter", "gt3rs_offlimiter",
    }, -6.0, 28.0, "loop", -12.5),
    ("transmission/race.fsb", "engines/trans", {
        "tw_onlow_4", "tw_onlowmid_4", "tw_onmid_4", "tw_onhigh_4",
    }, -9.0, 24.0, "loop", -16.5),
    ("transmission/sports.fsb", "engines/trans", {
        "tw_onlow_3", "tw_onhigh_3",
    }, -9.0, 24.0, "loop", -16.5),
    ("effects/tyres.fsb", "sfx", None, -2.0, 35.0, "loop", None),
    ("effects/nitro.fsb", "sfx", {"nitro_loop"}, -2.0, 35.0, "loop", None),
    ("effects/nitro.fsb", "sfx", {"nitro_on", "nitro_off", "nitro_full"}, -2.0, 4.0, "oneshot", None),
    ("effects/collisions.fsb", "sfx", {
        "impact_car_light_1", "impact_car_light_2",
        "impact_car_medium_1", "impact_car_medium_2",
        "impact_car_heavy_1", "scrape_1", "scrape_2", "bottom_out_1",
    }, -1.5, 2.0, "oneshot", None),
    ("effects/hud.fsb", "sfx", {"cutscene_out"}, -1.5, 2.0, "oneshot", None),
    ("effects/environments.fsb", "ambience", {"ambience_chicago_1"}, -4.0, 80.0, "loop", None),
    ("ui/ui.fsb", "ui", {
        "ui_btn_generic_01",
    }, 0.0, 1.0, "oneshot", -11.0),
    ("ui/ui.fsb", "ui", {
        "ui_generic_button", "ui_generic_press", "ui_generic_back",
        "ui_generic_cancel", "ui_generic_continue", "ui_btn_car",
        "ui_swipe_change", "ui_popup", "ui_checkpoint",
        "ui_event_positive", "ui_event_award", "ui_event_failed", "ui_event_select",
        "ui_event_menu_in", "ui_event_menu_out",
    }, -2.0, 1.0, "oneshot", None),
]


def parse_fsb5(path: Path) -> List[Tuple[str, int, int, bytes]]:
    buf = path.read_bytes()
    magic, ver, num, shdr_sz, names_sz, data_sz, mode = struct.unpack_from("<4sIIIIII", buf, 0)
    if magic != b"FSB5":
        raise ValueError(f"Not an FSB5 file: {path} ({magic!r})")
    if mode != 2:
        raise ValueError(f"Expected PCM16 (mode=2), got mode={mode} in {path}")
    hdr_sz = 60 if ver == 1 else 64
    shdr_off = hdr_sz
    names_off = shdr_off + shdr_sz
    data_base = names_off + names_sz

    pos = shdr_off
    meta: List[Tuple[int, int, int, int]] = []
    for _ in range(num):
        val = struct.unpack_from("<Q", buf, pos)[0]
        pos += 8
        has_extra = val & 1
        freq_idx = (val >> 1) & 0xF
        ch = ((val >> 5) & 1) + 1
        data_off = ((val >> 6) & 0x7FFFFFF) * 16
        samples_cnt = (val >> 34) & 0x3FFFFFFF
        freq = FREQ_MAP.get(freq_idx, 24000)
        while has_extra:
            ext = struct.unpack_from("<I", buf, pos)[0]
            pos += 4
            has_extra = ext & 1
            ext_sz = (ext >> 1) & 0xFFFFFF
            ext_type = (ext >> 25) & 0x7F
            if ext_type == 1:
                ch = buf[pos]
            elif ext_type == 2:
                freq = struct.unpack_from("<I", buf, pos)[0]
            pos += ext_sz
        meta.append((freq, ch, data_off, samples_cnt))

    names: List[str] = []
    if names_sz > 0:
        for i in range(num):
            noff = struct.unpack_from("<I", buf, names_off + i * 4)[0]
            end = buf.find(b"\x00", names_off + noff)
            names.append(buf[names_off + noff : end].decode("utf-8", errors="replace"))
    else:
        names = [f"sample_{i}" for i in range(num)]

    out: List[Tuple[str, int, int, bytes]] = []
    for idx, (freq, ch, off, cnt) in enumerate(meta):
        byte_len = cnt * ch * 2
        start = data_base + off
        end = start + byte_len
        if end > len(buf):
            end = len(buf)
        out.append((names[idx], freq, ch, buf[start:end]))
    return out


def _level_slow_envelope(arr: np.ndarray, freq: int, win_ms: float = 180.0, strength: float = 0.85) -> np.ndarray:
    """Gently flatten slow (>0.5s) RMS pumping on noisy transmission loops without touching transients."""
    mono = arr.mean(axis=1) if arr.ndim == 2 else arr
    win = max(int(freq * win_ms / 1000.0), 32)
    sq = mono * mono
    # Circular boxcar so loop boundaries stay consistent
    pad = win // 2
    padded = np.concatenate([sq[-pad:], sq, sq[:pad]])
    csum = np.cumsum(np.insert(padded, 0, 0.0))
    env = np.sqrt((csum[win:] - csum[:-win]) / float(win))[: len(mono)]
    med = float(np.median(env)) + 1e-6
    gain = np.clip((med / np.maximum(env, med * 0.25)) ** strength, 0.5, 2.2)
    # Smooth gain slightly with a second pass
    pg = np.concatenate([gain[-pad:], gain, gain[:pad]])
    cg = np.cumsum(np.insert(pg, 0, 0.0))
    gain = ((cg[win:] - cg[:-win]) / float(win))[: len(mono)].astype(np.float32)
    return arr * gain[:, None] if arr.ndim == 2 else arr * gain


def _make_seamless_loop(arr: np.ndarray, freq: int, fade_ms: float, search_ms: float = 65.0) -> np.ndarray:
    """Phase-aligned constant-RMS overlap crossfade so looping never dips to 0 or clicks."""
    n = arr.shape[0]
    xf = min(int(freq * fade_ms / 1000.0), n // 8)
    if xf < 16:
        return arr
    mono = arr.mean(axis=1) if arr.ndim == 2 else arr
    ref = mono[:xf]
    ref_norm = float(np.linalg.norm(ref)) + 1e-8
    max_shift = min(int(freq * search_ms / 1000.0), n // 4)
    best_corr = -2.0
    best_end = n
    if max_shift >= 1 and ref_norm > 1e-5:
        for end_idx in range(n - max_shift, n + 1):
            cand = mono[end_idx - xf : end_idx]
            cn = float(np.linalg.norm(cand)) + 1e-8
            corr = float(np.dot(ref, cand)) / (ref_norm * cn)
            if corr > best_corr:
                best_corr = corr
                best_end = end_idx
    c = float(np.clip(best_corr, -0.5, 1.0))
    u = np.linspace(0.0, 1.0, xf, endpoint=False, dtype=np.float32)
    denom = np.sqrt(np.maximum((1.0 - u) ** 2 + u ** 2 + 2.0 * c * u * (1.0 - u), 1e-4))
    w_head = u / denom
    w_tail = (1.0 - u) / denom
    body = arr[: best_end - xf].copy()
    tail = arr[best_end - xf : best_end]
    if arr.ndim == 2:
        body[:xf] = body[:xf] * w_head[:, None] + tail * w_tail[:, None]
    else:
        body[:xf] = body[:xf] * w_head + tail * w_tail
    return body


def process_pcm(
    raw_pcm: bytes,
    freq: int,
    ch: int,
    gain_db: float,
    fade_ms: float,
    mode: str,
    target_rms_db: float | None,
    level_slow: bool = False,
    trim_lead: bool = False,
) -> bytes:
    arr = np.frombuffer(raw_pcm, dtype=np.int16).astype(np.float32) / 32768.0
    if ch > 1:
        usable = (len(arr) // ch) * ch
        arr = arr[:usable].reshape((-1, ch))
    if trim_lead:
        amp = np.max(np.abs(arr), axis=1) if arr.ndim == 2 else np.abs(arr)
        pk = float(np.max(amp)) + 1e-8
        nz = np.where(amp > pk * 0.015)[0]
        if len(nz) > 0 and int(nz[0]) > 48:
            arr = arr[max(0, int(nz[0]) - 24) :]
    if level_slow:
        arr = _level_slow_envelope(arr, freq)
    if target_rms_db is not None:
        cur_rms = float(np.sqrt(np.mean(arr * arr))) + 1e-8
        target_rms = 10.0 ** (target_rms_db / 20.0)
        gain = target_rms / cur_rms
        peak = float(np.max(np.abs(arr))) + 1e-8
        gain = min(gain, 0.84 / peak)  # Cap peak at -1.5 dBFS headroom
        arr = arr * gain
    else:
        arr = arr * (10.0 ** (gain_db / 20.0))

    if mode == "loop":
        arr = _make_seamless_loop(arr, freq, fade_ms)
    else:
        fade_n = min(int(freq * fade_ms / 1000.0), arr.shape[0] // 8)
        if fade_n > 1:
            ramp = np.linspace(0.0, 1.0, fade_n, dtype=np.float32)
            if ch > 1:
                arr[:fade_n] *= ramp[:, None]
                arr[-fade_n:] *= ramp[::-1, None]
            else:
                arr[:fade_n] *= ramp
                arr[-fade_n:] *= ramp[::-1]

    arr = np.clip(arr, -0.99, 0.99)
    return (arr * 32767.0).astype(np.int16).tobytes()


def write_wav(path: Path, freq: int, ch: int, pcm: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(path), "wb") as wf:
        wf.setnchannels(ch)
        wf.setsampwidth(2)
        wf.setframerate(freq)
        wf.writeframes(pcm)


def main() -> int:
    if not NFS17_ROOT.is_dir():
        raise FileNotFoundError(f"NFS17 sounds dir not found: {NFS17_ROOT}")

    music_out = OUT_ROOT / "music"
    music_out.mkdir(parents=True, exist_ok=True)
    copied_bytes = 0
    print("=== Copying curated NFS17 BGM MP3s ===")
    for src_name, dst_name in MUSIC_PICKS.items():
        src = NFS17_ROOT / "music" / src_name
        dst = music_out / dst_name
        shutil.copy2(src, dst)
        copied_bytes += dst.stat().st_size
        print(f"  {dst.relative_to(REPO_ROOT)} ({dst.stat().st_size / 1024 / 1024:.2f} MB)")

    print("=== Extracting FSB5 PCM16 banks ===")
    wav_count = 0
    for rel_fsb, out_sub, allowed, gain_db, fade_ms, mode, target_rms_db in FSB_EXTRACTIONS:
        fsb_path = NFS17_ROOT / rel_fsb
        entries = parse_fsb5(fsb_path)
        for nm, freq, ch, pcm in entries:
            if allowed is not None and nm not in allowed:
                continue
            slow_lvl = nm in {"tw_onlow_3", "tw_onlow_4"}
            trim_lead = nm in {"ui_btn_generic_01", "ui_event_award", "cutscene_out"}
            proc = process_pcm(
                pcm, freq, ch, gain_db, fade_ms, mode, target_rms_db,
                level_slow=slow_lvl, trim_lead=trim_lead
            )
            dst = OUT_ROOT / out_sub / f"{nm}.wav"
            write_wav(dst, freq, ch, proc)
            copied_bytes += dst.stat().st_size
            wav_count += 1

    print(f"Done: {len(MUSIC_PICKS)} MP3s + {wav_count} WAVs -> {OUT_ROOT} ({copied_bytes / 1024 / 1024:.2f} MB total)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
