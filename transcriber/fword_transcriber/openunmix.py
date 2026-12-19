"""Vocal removal with Open-Unmix `umxhq` (Inria, MIT) in numpy, without torch.

The vocals model with a residual target and one EM iteration of multichannel Wiener filtering, as
openunmix 1.3.0's `umxhq(targets=["vocals"], residual=True)` runs it on a mono recording copied to
both channels. It reads the converted weights (`FWUM` file, see tools/open-unmix/README.md) that
the iPhone and Android apps use, and is the reference their Swift and Kotlin ports follow step
by step (`OpenUnmixTests` compares them with values from this file).

Because both input channels hold the same recording:
- fc1's two halves (one per channel) are summed once when converting;
- every estimate is the mixture's phase times a real amplitude, so the EM step's spatial
  covariances and the Wiener gains are real 2x2 matrices, and the instrumental is the mixture STFT
  times one real gain per time-frequency bin (the mean of the two channels' gains). On a benchmark
  mix this matches a full port of openunmix's own steps to 3e-13.

Frames are recomputed per chunk rather than stored, so a six-minute song needs tens of MB.
"""
from __future__ import annotations

import os
import struct
import threading

import numpy as np

SAMPLE_RATE = 44100
N_FFT, HOP, BINS, MAX_BIN, HIDDEN, LSTM_H = 4096, 1024, 2049, 1487, 512, 256
WIENER_FRAMES = 300  # openunmix's wiener_win_len
EPS = 1e-10
WINDOW = 0.5 - 0.5 * np.cos(2 * np.pi * np.arange(N_FFT) / N_FFT)  # torch.hann_window (periodic)
DEFAULT_WEIGHTS = os.path.normpath(os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "..", "Packages", "FWordCore", "Sources", "FWordCore",
    "Resources", "openunmix-vocals.bin"))

_lock = threading.Lock()
_weights: dict | None = None


def weights_path() -> str:
    return os.environ.get("FWORD_OPENUNMIX_WEIGHTS", DEFAULT_WEIGHTS)


def available() -> bool:
    return os.path.isfile(weights_path())


def load(path: str, dtype=np.float32) -> dict:
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"FWUM":
        raise ValueError("not an FWUM weights file")
    version, count = struct.unpack_from("<II", data, 4)
    if version != 1:
        raise ValueError(f"FWUM version {version}")
    p = 12
    arrays = {}
    for _ in range(count):
        (n,) = struct.unpack_from("<I", data, p); p += 4
        name = data[p:p + n].decode(); p += n
        kind, ndim = struct.unpack_from("<II", data, p); p += 8
        shape = struct.unpack_from("<%dI" % ndim, data, p); p += 4 * ndim
        src = {0: "<f4", 1: "<f2"}[kind]
        size = int(np.prod(shape))
        arrays[name] = np.frombuffer(data, dtype=src, count=size, offset=p).astype(dtype).reshape(shape)
        p += size * np.dtype(src).itemsize
    if p != len(data):
        raise ValueError("trailing bytes in FWUM file")
    return arrays


def shared() -> dict:
    global _weights
    with _lock:
        if _weights is None:
            _weights = load(weights_path())
        return _weights


class Spectrogram:
    """torch.stft(n_fft=4096, hop=1024, hann, center=True, pad_mode="reflect"), frames on demand."""

    def __init__(self, x: np.ndarray):
        self.padded = np.pad(x, (N_FFT // 2, N_FFT // 2), mode="reflect")
        self.frames = 1 + len(x) // HOP

    def frames_between(self, a: int, b: int) -> np.ndarray:
        idx = np.arange(a, b)[:, None] * HOP + np.arange(N_FFT)[None, :]
        return np.fft.rfft(self.padded[idx] * WINDOW.astype(self.padded.dtype), axis=-1)


def _sigmoid(x):
    return 1.0 / (1.0 + np.exp(-x))


def _lstm(x, W, layer, reverse):
    sfx = f"{layer}{'r' if reverse else 'f'}"
    pre = x @ W["lstm_ih_" + sfx].T + W["lstm_b_" + sfx]
    whh = W["lstm_hh_" + sfx]
    h = np.zeros(LSTM_H, x.dtype)
    c = np.zeros(LSTM_H, x.dtype)
    out = np.zeros((x.shape[0], LSTM_H), x.dtype)
    for t in (range(x.shape[0] - 1, -1, -1) if reverse else range(x.shape[0])):
        g = pre[t] + whh @ h
        c = _sigmoid(g[256:512]) * c + _sigmoid(g[:256]) * np.tanh(g[512:768])
        h = _sigmoid(g[768:]) * np.tanh(c)
        out[t] = h
    return out


def features(spec: Spectrogram, W: dict, block: int = 300) -> np.ndarray:
    """tanh(fc1) and the 3-layer bidirectional LSTM output: (T, 1024)."""
    T = spec.frames
    h0 = np.zeros((T, HIDDEN), spec.padded.dtype)
    for a in range(0, T, block):
        mag = np.abs(spec.frames_between(a, min(T, a + block)))[:, :MAX_BIN]
        h0[a:a + block] = np.tanh(((mag + W["input_mean"]) * W["input_scale"]) @ W["fc1"].T + W["fc1_b"])
    h = h0
    for layer in range(3):
        h = np.concatenate([_lstm(h, W, layer, False), _lstm(h, W, layer, True)], axis=1)
    return np.concatenate([h0, h], axis=1)


def vocals(feat: np.ndarray, mag: np.ndarray, W: dict) -> np.ndarray:
    """The singer's magnitude per channel from the features of these frames: (t, 2, BINS)."""
    y = np.maximum(feat @ W["fc2"].T + W["fc2_b"], 0)
    z = (y @ W["fc3"].T + W["fc3_b"]).reshape(-1, 2, BINS) * W["output_scale"] + W["output_mean"]
    return np.maximum(z, 0) * mag[:, None, :]


def residual_gain(V: np.ndarray, mag: np.ndarray) -> np.ndarray:
    """openunmix's wiener(..., iterations=1, residual=True) on one chunk of frames, reduced to the
    real gain that turns the mixture STFT into the residual (everything but the singer), averaged
    over the two channels: (t, BINS). Computed in float64."""
    V = V.astype(np.float64)
    m = mag.astype(np.float64)
    scale = max(1.0, m.max() / 10.0)
    amp = [V / scale, (m[:, None, :] - V) / scale]  # vocals, residual: (t, 2, BINS)
    v = [np.mean(a ** 2, axis=1) for a in amp]
    R = [np.einsum("tcf,tkf->fck", a, a) / (EPS + vj.sum(axis=0))[:, None, None] for a, vj in zip(amp, v)]
    C = np.sqrt(EPS) * np.eye(2)[None, None] + sum(vj[..., None, None] * Rj[None] for vj, Rj in zip(v, R))
    a, b, c, d = C[..., 0, 0], C[..., 0, 1], C[..., 1, 0], C[..., 1, 1]
    det = a * d - b * c
    inv = np.stack([np.stack([d, -b], -1), np.stack([-c, a], -1)], -2) / det[..., None, None]
    gain = np.einsum("fck,tfkl->tfcl", R[1], inv) * v[1][..., None, None]
    return gain.sum(axis=3).mean(axis=2)


def remove_vocals(x: np.ndarray, W: dict | None = None, chunk: int = WIENER_FRAMES, trace: dict | None = None,
                  dtype=np.float32) -> np.ndarray:
    """Mono 44.1 kHz recording -> the same without the singer (mono, same length).

    `trace`, if given, receives the singer's magnitude ("vocals", T x 2 x BINS), the mixture
    magnitude ("mixture") and the residual gain ("gain") of every frame (for the test fixture)."""
    W = shared() if W is None else W
    x = np.asarray(x, dtype=dtype)
    if len(x) <= N_FFT // 2:  # reflect padding needs more than half a window
        return x.copy()
    spec = Spectrogram(x)
    feat = features(spec, W)
    T = spec.frames
    total = N_FFT + HOP * (T - 1)
    y = np.zeros(total, np.float64)
    env = np.zeros(total, np.float64)
    parts = {"vocals": [], "mixture": [], "gain": []}
    for a in range(0, T, chunk):
        b = min(T, a + chunk)
        X = spec.frames_between(a, b)
        mag = np.abs(X)
        V = vocals(feat[a:b], mag, W)
        g = residual_gain(V, mag)
        if trace is not None:
            parts["vocals"].append(V.astype(np.float64)); parts["mixture"].append(mag.astype(np.float64)); parts["gain"].append(g)
        frames = np.fft.irfft(X * g, n=N_FFT, axis=-1) * WINDOW
        for t in range(a, b):
            y[t * HOP:t * HOP + N_FFT] += frames[t - a]
            env[t * HOP:t * HOP + N_FFT] += WINDOW ** 2
    if trace is not None:
        trace.update({k: np.concatenate(v) for k, v in parts.items()})
    y = y[N_FFT // 2:N_FFT // 2 + len(x)]
    env = env[N_FFT // 2:N_FFT // 2 + len(x)]
    return (y / np.where(env > 1e-11, env, 1.0)).astype(dtype)
