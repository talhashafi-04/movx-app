"""Writes the cross-language parity fixtures (A12, A21, NFR-R6) that CI checks the app against:

- app/android/app/src/test/fixtures/parity/*.bin: keypoints, this file's features() and the TCN's mean
  probabilities and events, read by ParityTest.kt (Kotlin Features + Tcn must match within 1e-4).
- app/test/fixtures/elbow_parity.json: elbow angle series and extension, read by elbow_test.dart.

The clips are synthetic bowling actions (an arm swinging over a still body, with noise and a few missing
frames), so the fixtures need no recorded data. Run from the repo root:  python server/make_parity_fixtures.py
With --check it writes nothing and fails if the committed fixtures no longer match this Python code (CI).
"""
import json
import struct
import sys
from pathlib import Path

import numpy as np

from movx_pipeline import Tcn, features

ROOT = Path(__file__).resolve().parents[1]
TCN = ROOT / "app/android/app/src/main/assets/models/tcn.bin"
OUT_BIN = ROOT / "app/android/app/src/test/fixtures/parity"
OUT_JSON = ROOT / "app/test/fixtures/elbow_parity.json"


def clip(seed, t=160, release=100, bend=12.0):
    """(T, 17, 3): a side-on body, the right arm swinging up and over, the elbow bending then straightening."""
    r = np.random.default_rng(seed)
    k = np.zeros((t, 17, 3))
    base = {0: (300, 120), 5: (290, 170), 6: (310, 170), 11: (292, 280), 12: (308, 280), 13: (290, 370), 14: (312, 370),
            15: (288, 450), 16: (314, 450), 1: (295, 115), 2: (305, 115), 3: (290, 118), 4: (310, 118)}
    for j, (x, y) in base.items():
        k[:, j, 0] = x + np.linspace(0, 40, t)  # walking through the crease
        k[:, j, 1] = y
    k[:, 7] = k[:, 5] + [-10, 50, 0]
    k[:, 9] = k[:, 5] + [-15, 100, 0]
    for f in range(t):
        a = np.pi / 2 + np.pi * 1.6 * np.clip((f - 40) / (release - 40), 0, 1.25)   # upper arm angle from straight down
        e = np.deg2rad(bend * np.sin(np.pi * np.clip((f - 60) / (release - 60), 0, 1)))  # elbow flexion, 0 at release
        s = k[f, 6, :2]
        el = s + 55 * np.array([np.cos(a), np.sin(a)])
        wr = el + 50 * np.array([np.cos(a + e), np.sin(a + e)])
        k[f, 8, :2], k[f, 10, :2] = el, wr
    k[..., :2] += r.normal(0, 0.8, k[..., :2].shape)
    k[..., 2] = np.clip(r.normal(0.85, 0.05, (t, 17)), 0.3, 1)
    gaps = np.r_[5:60, release + 10:t - 5]  # keep the AH..BR window whole so the extension is measured
    for f in r.choice(gaps, 3, replace=False):
        k[f] = np.nan  # nobody found on a few frames
    return k.astype(np.float32)


def angle(k):
    s, e, w = k[:, 6, :2], k[:, 8, :2], k[:, 10, :2]
    u, v = s - e, w - e
    c = (u * v).sum(1) / (np.linalg.norm(u, axis=1) * np.linalg.norm(v, axis=1))
    return np.degrees(np.arccos(np.clip(c, -1, 1)))


def main(check: bool = False) -> int:
    tcn = Tcn(TCN)
    elbow, bins = [], {}
    for i, (seed, release, bend) in enumerate([(1, 100, 12.0), (2, 110, 20.0), (3, 95, 6.0)]):
        k = clip(seed, release=release, bend=bend)
        k = np.round(k, 4).astype(np.float32)  # the JSON stores 4 decimals; measure what is stored
        x = features(k)
        per = [tcn._run(m, x.astype(np.float64)) for m in tcn.models]
        p = np.mean(per, 0).astype(np.float32)
        ev = tcn.predict(x.astype(np.float64))
        t, nf = x.shape
        blob = (struct.pack("<4i", t, nf, ev["ah"] + 1, ev["br"] + 1) + k.reshape(-1).astype("<f4").tobytes()
                + x.reshape(-1).astype("<f4").tobytes() + p.reshape(-1).astype("<f4").tobytes())
        bins[f"synthetic_{i}.bin"] = blob
        th = angle(k.astype(np.float64))
        ah, br = 70, release
        win = th[ah - 1:br]
        ext = None if np.isnan(win).any() else float(win[-1] - win.min())
        elbow.append({"clip": i, "start": 1, "ah": ah, "br": br,
                      "keypoints": [None if np.isnan(v) else round(float(v), 4) for v in k.reshape(-1)],
                      "theta": [None if np.isnan(v) else float(v) for v in th], "extension": ext})
        print(f"clip {i}: AH {ev['ah'] + 1} BR {ev['br'] + 1} extension {ext}")
    if check:
        return compare(bins, elbow)
    OUT_BIN.mkdir(parents=True, exist_ok=True)
    for name, blob in bins.items():
        (OUT_BIN / name).write_bytes(blob)
    OUT_JSON.parent.mkdir(parents=True, exist_ok=True)
    OUT_JSON.write_text(json.dumps(elbow))
    return 0


def compare(bins, elbow) -> int:
    """Integers must match exactly; floats within 1e-5 (BLAS rounding differs between machines)."""
    bad = []
    for name, blob in bins.items():
        old = (OUT_BIN / name).read_bytes() if (OUT_BIN / name).exists() else b""
        if len(old) != len(blob) or old[:16] != blob[:16]:
            bad.append(f"{name}: size or AH/BR differ")
        elif not np.allclose(np.frombuffer(old[16:], "<f4"), np.frombuffer(blob[16:], "<f4"), atol=1e-5, equal_nan=True):
            bad.append(f"{name}: values differ")
    old = json.loads(OUT_JSON.read_text()) if OUT_JSON.exists() else []
    if len(old) != len(elbow) or any(abs((a["extension"] or 0) - (b["extension"] or 0)) > 1e-6 for a, b in zip(old, elbow)):
        bad.append(f"{OUT_JSON.name}: extension differs")
    for b in bad:
        print("stale fixture:", b)
    if bad:
        print("Run python server/make_parity_fixtures.py and commit the fixtures.")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(check="--check" in sys.argv))
