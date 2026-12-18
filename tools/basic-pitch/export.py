"""Export basic-pitch weights to the FWBP binary, and write the shared test fixture.

usage: export.py <nmp.onnx> <basic_pitch package dir> <weights out> <BasicPitchFixture.swift out>
See README.md in this folder.
"""
import struct
import sys
import types

import numpy as np

sys.path.insert(0, __file__.rsplit("/", 1)[0])
import ref  # noqa: E402

onnx_path, bp_src, weights_out, fixture_out = sys.argv[1:5]
W = ref.Weights(onnx_path)

# --- weights ------------------------------------------------------------------------------
arrays = [
    ("cqt_a", W.cq[0][0].reshape(36, 256)),
    ("cqt_b", W.cq[1][0].reshape(36, 256)),
    ("lowpass", W.lp[0][0].reshape(256)),
    ("lnorm", W.lnorm.reshape(309)),
    ("contour1_w", W.contour1[0]), ("contour1_b", W.contour1[1]),
    ("contour2_w", W.contour2[0]), ("contour2_b", W.contour2[1]),
    ("note1_w", W.note1[0]), ("note1_b", W.note1[1]),
    ("note2_w", W.note2[0]), ("note2_b", W.note2[1]),
    ("onset1_w", W.onset1[0]), ("onset1_b", W.onset1[1]),
    ("onset2_w", W.onset2[0]), ("onset2_b", W.onset2[1]),
]
# The kernels are shared by every octave; the biases of the CQT convs are zero (checked).
for i in range(18):
    assert np.array_equal(W.cq[i][0], W.cq[i % 2 if i not in (6, 7) else 1 - i % 2][0]), i
    assert not W.cq[i][1].any()
for c in W.lp:
    assert np.array_equal(c[0], W.lp[0][0]) and not c[1].any()
assert (W.contour1[2], W.contour1[3]) == ([1, 1], [1, 19, 1, 19])
assert (W.contour2[2], W.contour2[3]) == ([1, 1], [2, 2, 2, 2])
assert (W.note1[2], W.note1[3]) == ([1, 3], [3, 2, 3, 2])
assert (W.note2[2], W.note2[3]) == ([1, 1], [3, 1, 3, 1])
assert (W.onset1[2], W.onset1[3]) == ([1, 3], [2, 1, 2, 1])
assert (W.onset2[2], W.onset2[3]) == ([1, 1], [1, 1, 1, 1])

with open(weights_out, "wb") as f:
    f.write(b"FWBP")
    f.write(struct.pack("<II", 1, len(arrays)))
    for name, a in arrays:
        a = np.ascontiguousarray(a, dtype="<f4")
        nb = name.encode()
        f.write(struct.pack("<I", len(nb)) + nb)
        f.write(struct.pack("<I", a.ndim) + struct.pack("<%dI" % a.ndim, *a.shape))
        f.write(a.tobytes())
print("weights", sum(a.size for _, a in arrays), "floats")

# --- the fixture signal: plucked strings (Karplus-Strong), float32 and integer exact ---------
SR = 22050


class LCG:
    def __init__(self, seed):
        self.s = seed & 0xFFFFFFFF

    def next(self):
        self.s = (self.s * 1664525 + 1013904223) & 0xFFFFFFFF
        return np.float32((self.s >> 8) / 16777216.0 * 2.0 - 1.0)


def pluck(out, start, midi, dur, amp, seed):
    f = 440.0 * 2.0 ** ((midi - 69) / 12.0)
    n = int(round(SR / f))
    rng = LCG(seed)
    buf = np.array([rng.next() * np.float32(amp) for _ in range(n)], np.float32)
    s0 = int(round(start * SR))
    length = int(round(dur * SR))
    rel = int(0.02 * SR)
    damp = np.float32(0.4985)
    idx = 0
    for k in range(length):
        y = buf[idx]
        nxt = buf[(idx + 1) % n]
        buf[idx] = damp * (y + nxt)
        idx = (idx + 1) % n
        if k >= length - rel:
            y = y * np.float32((length - k) / rel)
        out[s0 + k] = np.float32(out[s0 + k] + y)


NOTES = [  # start s, midi, duration s, amplitude
    (0.10, 64, 0.32, 0.5), (0.45, 67, 0.32, 0.5), (0.80, 69, 0.32, 0.5), (1.15, 71, 0.60, 0.5),
    (1.80, 74, 0.30, 0.5), (2.15, 72, 0.30, 0.5), (2.50, 64, 0.55, 0.45), (2.50, 57, 0.55, 0.4),
    (3.15, 71, 0.70, 0.5),
]


def signal():
    out = np.zeros(int(4.0 * SR), np.float32)
    for i, (s, m, d, a) in enumerate(NOTES):
        pluck(out, s, m, d, a, 1000 + i)
    return out


# --- windowing: aligned hop (142 frames), 15 frames of context at each side ------------------
N_SAMPLES = 43844
HOP = 142 * 256
PAD = 15 * 256


def run(audio):
    x = np.concatenate([np.zeros(PAD, np.float32), audio])
    n_frames = int(np.floor(len(audio) * 86 / SR))  # ANNOTATIONS_FPS = 86, as basic-pitch
    outs = {"note": [], "onset": [], "contour": []}
    start = 0
    while start < len(x) and sum(o.shape[0] for o in outs["note"]) < n_frames:
        w = x[start:start + N_SAMPLES]
        if len(w) < N_SAMPLES:
            w = np.pad(w, (0, N_SAMPLES - len(w)))
        o = ref.forward(w, W)
        for k in outs:
            outs[k].append(o[k][15:157])
        start += HOP
    return {k: np.concatenate(v)[:n_frames] for k, v in outs.items()}


# --- note decoding: basic-pitch's own functions -------------------------------------------
src = open(bp_src + "/note_creation.py").read()
mod = types.ModuleType("nc")
import scipy.signal  # noqa: E402

mod.__dict__.update(np=np, scipy=scipy, Optional=__import__("typing").Optional, List=list, Tuple=tuple)
mod.MIDI_OFFSET = 21
mod.MAX_FREQ_IDX = 87
start = src.index("def get_infered_onsets")
end = src.index("def model_frames_to_time")
exec(src[start:end], mod.__dict__)
start = src.index("def output_to_notes_polyphonic")
exec(src[start:], mod.__dict__)

if __name__ == "__main__":
    audio = signal()
    out = run(audio)
    notes = mod.output_to_notes_polyphonic(out["note"].copy(), out["onset"].copy(), onset_thresh=0.5, frame_thresh=0.3,
                                           min_note_len=11, infer_onsets=True, max_freq=None, min_freq=None,
                                           melodia_trick=True)
    rng = np.random.default_rng(7)
    lines = []
    for i, (s, m, d, a) in enumerate(NOTES):
        lines.append(f"pluck {s} {m} {d} {a} {1000 + i}")
    lines.append(f"samples {len(audio)} {float(np.sum(np.abs(audio.astype(np.float64)))):.6f}")
    for k in ["note", "onset", "contour"]:
        m = out[k]
        lines.append(f"matrix {k} {m.shape[0]} {m.shape[1]} {float(m.astype(np.float64).sum()):.4f}")
        for _ in range(48):
            t = int(rng.integers(0, m.shape[0]))
            f = int(rng.integers(0, m.shape[1]))
            lines.append(f"value {k} {t} {f} {float(m[t, f]):.6f}")
        # and the peak of each matrix
        t, f = np.unravel_index(int(np.argmax(m)), m.shape)
        lines.append(f"value {k} {t} {f} {float(m[t, f]):.6f}")
    for s, e, p, a in sorted(notes, key=lambda n: (n[0], n[2])):
        lines.append(f"decoded {s} {e} {p} {float(a):.4f}")
    header = [
        "import Foundation", "",
        "// basic-pitch reference outputs, made by tools/basic-pitch/export.py with the numpy reference of the",
        "// network (which matches onnxruntime on the original nmp.onnx to ~2e-5). The Android tests read the",
        "// same lines from this file (between the BEGIN and END lines).",
        "//",
        "//   pluck <start s> <midi> <duration s> <amplitude> <seed>   the test signal (Karplus-Strong, 22,050 Hz)",
        "//   samples <count> <sum of |x|>                              checks that both apps build the same signal",
        "//   matrix <note|onset|contour> <frames> <bins> <sum>",
        "//   value <matrix> <frame> <bin> <value>",
        "//   decoded <start frame> <end frame> <midi> <amplitude>       basic-pitch's own note decoding of the reference",
        "", "// BEGIN-FIXTURE", 'let basicPitchFixture = """']
    open(fixture_out, "w").write("\n".join(header + lines + ['"""', "// END-FIXTURE", ""]))
    print("frames", out["note"].shape, "notes:")
    for s, e, p, a in sorted(notes, key=lambda n: (n[0], n[2])):
        print(f"  {s * 256 / SR:6.3f}-{e * 256 / SR:6.3f}s midi {p} amp {a:.3f}")
