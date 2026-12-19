"""Convert Open-Unmix umxhq's vocals weights to F WORD's FWUM file, and write the test fixture.

usage: export.py <vocals-b62c91ce.pth> <weights out> <OpenUnmixFixture.swift out>
See README.md in this folder.
"""
import hashlib
import struct
import sys

import numpy as np

HERE = __file__.rsplit("/", 1)[0]
sys.path.insert(0, HERE)
sys.path.insert(0, HERE + "/../../transcriber")
import read_pth  # noqa: E402
from fword_transcriber import openunmix as ref  # noqa: E402  (the numpy reference)

pth, weights_out, fixture_out = sys.argv[1:4]
SHA256 = "b62c91cedbc7a066f1778ead5b5cecb377aa3a46a31af1cce7c5c8769339d083"
with open(pth, "rb") as f:
    assert hashlib.sha256(f.read()).hexdigest() == SHA256, "not the published umxhq vocals weights"
sd = {k: np.asarray(v, dtype=np.float64) for k, v in read_pth.load(pth).items()}


def bn(name):
    """BatchNorm1d (eval) as y = x * a + b."""
    a = sd[name + ".weight"] / np.sqrt(sd[name + ".running_var"] + 1e-5)
    return a, sd[name + ".bias"] - sd[name + ".running_mean"] * a


M = ref.MAX_BIN
a1, b1 = bn("bn1")
fc1 = (sd["fc1.weight"][:, :M] + sd["fc1.weight"][:, M:]) * a1[:, None]  # both channels get the same input
a2, b2 = bn("bn2")
a3, b3 = bn("bn3")
F16, F32 = 1, 0
arrays = [
    ("input_mean", sd["input_mean"], F32), ("input_scale", sd["input_scale"], F32),
    ("fc1", fc1, F16), ("fc1_b", b1, F32),
]
for layer in range(3):
    for d, sfx in (("f", ""), ("r", "_reverse")):
        arrays += [
            (f"lstm_ih_{layer}{d}", sd[f"lstm.weight_ih_l{layer}{sfx}"], F16),
            (f"lstm_hh_{layer}{d}", sd[f"lstm.weight_hh_l{layer}{sfx}"], F16),
            (f"lstm_b_{layer}{d}", sd[f"lstm.bias_ih_l{layer}{sfx}"] + sd[f"lstm.bias_hh_l{layer}{sfx}"], F32),
        ]
arrays += [
    ("fc2", sd["fc2.weight"] * a2[:, None], F16), ("fc2_b", b2, F32),
    ("fc3", sd["fc3.weight"] * a3[:, None], F16), ("fc3_b", b3, F32),
    ("output_scale", sd["output_scale"], F32), ("output_mean", sd["output_mean"], F32),
]
for name, a, kind in arrays:
    if kind == F16:
        assert np.abs(a).max() < 60000, name
with open(weights_out, "wb") as f:
    f.write(b"FWUM" + struct.pack("<II", 1, len(arrays)))
    for name, a, kind in arrays:
        a = np.ascontiguousarray(a, dtype="<f2" if kind == F16 else "<f4")
        nb = name.encode()
        f.write(struct.pack("<I", len(nb)) + nb + struct.pack("<II", kind, a.ndim) + struct.pack("<%dI" % a.ndim, *a.shape))
        f.write(a.tobytes())
print("weights:", sum(a.size for _, a, _ in arrays), "values")

# --- the fixture -----------------------------------------------------------------------------
W = ref.load(weights_out, np.float64)
SR = 44100
CHUNK = 40  # Wiener filtering in chunks of 40 frames here (300 in the apps), so the test crosses chunks


class LCG:
    def __init__(self, seed):
        self.s = seed & 0xFFFFFFFF

    def next(self):
        self.s = (self.s * 1664525 + 1013904223) & 0xFFFFFFFF
        return np.float32((self.s >> 8) / 16777216.0 * 2.0 - 1.0)


def pluck(out, start, midi, dur, amp, seed):
    """Karplus-Strong in float32, as tools/basic-pitch/export.py (at 44.1 kHz)."""
    n = int(round(SR / (440.0 * 2.0 ** ((midi - 69) / 12.0))))
    rng = LCG(seed)
    buf = np.array([rng.next() * np.float32(amp) for _ in range(n)], np.float32)
    s0, length, rel = int(round(start * SR)), int(round(dur * SR)), int(0.02 * SR)
    damp = np.float32(0.4985)
    idx = 0
    for k in range(length):
        y = buf[idx]
        buf[idx] = damp * (y + buf[(idx + 1) % n])
        idx = (idx + 1) % n
        if k >= length - rel:
            y = y * np.float32((length - k) / rel)
        out[s0 + k] = np.float32(out[s0 + k] + y)


PLUCKS = [  # start s, midi, duration s, amplitude
    (0.05, 52, 1.90, 0.35), (0.10, 64, 0.30, 0.5), (0.42, 67, 0.30, 0.5), (0.74, 71, 0.55, 0.5),
    (1.10, 59, 0.80, 0.4), (1.32, 76, 0.30, 0.45), (1.62, 74, 0.33, 0.45),
]
x = np.zeros(2 * SR, np.float32)
for i, p in enumerate(PLUCKS):
    pluck(x, *p, 2000 + i)

trace = {}
y = ref.remove_vocals(x.astype(np.float64), W, chunk=CHUNK, trace=trace, dtype=np.float64)
mag, V, g = trace["mixture"], trace["vocals"], trace["gain"]
rng = np.random.default_rng(7)
T = mag.shape[0]
lines = [f"pluck {s} {m} {d} {a} {2000 + i}" for i, (s, m, d, a) in enumerate(PLUCKS)]
lines.append(f"samples {len(x)} {np.abs(x.astype(np.float64)).sum():.6f}")
lines.append(f"chunk {CHUNK}")
lines.append(f"frames {T} {mag.sum():.4f} {V.sum():.4f} {g.sum():.4f}")
# Bins where the signal is (bins with almost no energy say little about the arithmetic).
loud = np.argwhere(mag > 0.01 * mag.max())
for t, f in loud[rng.choice(len(loud), 48, replace=False)]:
    c = int(rng.integers(2))
    lines.append(f"vocals {t} {c} {f} {V[t, c, f]:.6g} {mag[t, f]:.6g}")
for t, f in loud[rng.choice(len(loud), 48, replace=False)]:
    lines.append(f"gain {t} {f} {g[t, f]:.6g}")
lines.append(f"output {len(y)} {np.abs(y).sum():.6f} {np.abs(x - y).sum():.6f}")
for i in range(0, len(y), 211):
    lines.append(f"sample {i} {y[i]:.6g}")
with open(fixture_out, "w") as f:
    f.write("""import Foundation

// Open-Unmix (umxhq vocals + residual) reference values, made by tools/open-unmix/export.py with
// the numpy reference transcriber/fword_transcriber/openunmix.py (float64, from the converted weights). The Android
// tests read the same lines from this file (between the BEGIN and END lines).
//
//   pluck <start s> <midi> <duration s> <amplitude> <seed>   the test signal (Karplus-Strong, 44,100 Hz)
//   samples <count> <sum of |x|>                              checks that both apps build the same signal
//   chunk <frames>                                            Wiener filtering chunk used for this fixture
//   frames <T> <sum |X|> <sum vocals> <sum gain>
//   vocals <frame> <channel> <bin> <vocals magnitude> <mixture magnitude>
//   gain <frame> <bin> <instrumental gain>
//   output <count> <sum |instrumental|> <sum |x - instrumental|>
//   sample <index> <instrumental>

// BEGIN-FIXTURE
let openUnmixFixture = \"\"\"
""" + "\n".join(lines) + '\n"""\n// END-FIXTURE\n')
print("fixture:", len(lines), "lines; frames", T, "output |y|", np.abs(y).sum(), "removed", np.abs(x - y).sum())
