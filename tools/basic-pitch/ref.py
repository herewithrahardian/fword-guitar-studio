"""numpy reference of the basic-pitch ICASSP-2022 network, read straight from nmp.onnx.

Mirrors the ONNX graph op by op, so the Swift/Kotlin ports can be checked against it, and it
against onnxruntime.
"""
import sys
import numpy as np
import onnx
from onnx import numpy_helper

MODEL = sys.argv[1] if len(sys.argv) > 1 else None


def load(path):
    m = onnx.load(path)
    inits = {i.name: numpy_helper.to_array(i) for i in m.graph.initializer}
    nodes = list(m.graph.node)
    return m, inits, nodes


def conv_weights(nodes, inits):
    """Weights of each Conv, in graph order: (W, B, strides, pads)."""
    out = []
    for n in nodes:
        if n.op_type != "Conv":
            continue
        a = {x.name: onnx.helper.get_attribute_value(x) for x in n.attribute}
        w = inits[n.input[1]]
        b = inits[n.input[2]] if len(n.input) > 2 else np.zeros(w.shape[0], np.float32)
        out.append((w, b, list(a.get("strides", [1, 1])), list(a.get("pads", [0, 0, 0, 0]))))
    return out


def find_const(nodes, inits, op, shape):
    for n in nodes:
        if n.op_type == op:
            for i in n.input:
                if i in inits and inits[i].shape == shape:
                    return inits[i]
    raise KeyError(shape)


def conv1d(x, k, stride):
    """x: (L,), k: (O, K) -> (O, T) with T = (L - K)//stride + 1."""
    K = k.shape[1]
    T = (len(x) - K) // stride + 1
    idx = np.arange(K)[None, :] + stride * np.arange(T)[:, None]
    return (x[idx] @ k.T).T.astype(np.float32)


def reflect(x, p):
    return np.pad(x, (p, p), mode="reflect")


def conv2d(x, w, b, stride_w, pads):
    """x: (C, H, W); w: (O, C, KH, KW); pads [top, left, bottom, right]; stride 1 in H."""
    C, H, W = x.shape
    O, _, KH, KW = w.shape
    t, l, bo, r = pads
    xp = np.zeros((C, H + t + bo, W + l + r), np.float32)
    xp[:, t:t + H, l:l + W] = x
    Ho = H + t + bo - KH + 1
    Wo = (W + l + r - KW) // stride_w + 1
    out = np.zeros((O, Ho, Wo), np.float64)
    for dh in range(KH):
        for dw in range(KW):
            patch = xp[:, dh:dh + Ho, dw:dw + stride_w * (Wo - 1) + 1:stride_w]  # (C, Ho, Wo)
            out += np.einsum("oc,chw->ohw", w[:, :, dh, dw].astype(np.float64), patch.astype(np.float64))
    return (out + b[:, None, None]).astype(np.float32)


def sigmoid(x):
    return (1 / (1 + np.exp(-x))).astype(np.float32)


class Weights:
    def __init__(self, path):
        m, inits, nodes = load(path)
        convs = conv_weights(nodes, inits)
        # CQT convs: (36,1,1,256) pairs and (1,1,1,256) lowpass, in graph order.
        cq = [c for c in convs if c[0].shape == (36, 1, 1, 256)]
        lp = [c for c in convs if c[0].shape == (1, 1, 1, 256)]
        self.cq = cq
        self.lp = lp
        self.lnorm = find_const(nodes, inits, "Mul", (309, 1, 1)).reshape(309)
        rest = [c for c in convs if c[0].shape not in [(36, 1, 1, 256), (1, 1, 1, 256)]]
        shapes = [c[0].shape for c in rest]
        assert shapes == [(32, 8, 5, 5), (8, 8, 3, 39), (1, 8, 5, 5), (32, 1, 7, 7), (1, 32, 7, 3), (1, 33, 3, 3)], shapes
        self.onset1, self.contour1, self.contour2, self.note1, self.note2, self.onset2 = rest


def cqt(audio, W):
    """audio: (43844,) -> magnitude (172, 309), order as the graph."""
    # Graph order per octave: conv A (imag, negated) and conv B (real) — magnitude needs both.
    octaves = []
    x = audio.astype(np.float32)
    pairs = [(W.cq[2 * i], W.cq[2 * i + 1]) for i in range(9)]
    for o in range(9):
        hop = 256 >> o if o < 8 else 1
        if o > 0:
            # lowpass + downsample by 2 of the previous octave's signal
            xz = np.pad(x, (127, 127))
            x = conv1d(xz, W.lp[o - 1][0].reshape(1, 256), 2)[0] + W.lp[o - 1][1][0]
        xr = reflect(x, 128)
        a = conv1d(xr, pairs[o][0][0].reshape(36, 256), hop) + pairs[o][0][1][:, None]
        b = conv1d(xr, pairs[o][1][0].reshape(36, 256), hop) + pairs[o][1][1][:, None]
        assert a.shape == (36, 172), (o, a.shape, len(x))
        octaves.append(np.sqrt(a * a + b * b))  # (36, 172), sign irrelevant to magnitude
    # Lowest octave first, then up; keep the top 309 bins.
    full = np.concatenate(octaves[::-1], axis=0)  # (324, 172)
    mag = full[-309:] * W.lnorm[:, None]
    return np.abs(mag).T.astype(np.float32)  # (172, 309)


def forward(audio, W):
    mag = cqt(audio, W)  # (172, 309)
    p = mag * mag
    log = (10 * (np.log(p + np.float32(1e-10)) * np.float32(0.4342944622039795))).astype(np.float32)
    log = log - log.min()
    mx = log.max()
    log = log / mx if mx != 0 else np.zeros_like(log)
    bn = (log * np.float32(2.480741024017334) + np.float32(-0.8769183158874512)).astype(np.float32)
    # harmonic stacking: shifts in bins (36 per octave): 0.5 -> -36, 1 -> 0, 2..7 -> 36,57,72,84,93,101
    F = 309
    chans = []
    for s in [-36, 0, 36, 57, 72, 84, 93, 101]:
        c = np.zeros((172, F), np.float32)
        if s < 0:
            c[:, -s:] = bn[:, :F + s]
        else:
            c[:, :F - s] = bn[:, s:]
        chans.append(c[:, :264])
    stacked = np.stack(chans, 0)  # (8, 172, 264)

    w, b, st, pd = W.contour1
    h = np.maximum(conv2d(stacked, w, b, st[1], pd), 0)
    w, b, st, pd = W.contour2
    contour = sigmoid(conv2d(h, w, b, st[1], pd))[0]  # (172, 264)
    w, b, st, pd = W.note1
    h = np.maximum(conv2d(contour[None], w, b, st[1], pd), 0)
    w, b, st, pd = W.note2
    note = sigmoid(conv2d(h, w, b, st[1], pd))[0]  # (172, 88)
    w, b, st, pd = W.onset1
    h = np.maximum(conv2d(stacked, w, b, st[1], pd), 0)  # (32, 172, 88)
    cat = np.concatenate([note[None], h], 0)
    w, b, st, pd = W.onset2
    onset = sigmoid(conv2d(cat, w, b, st[1], pd))[0]
    return {"contour": contour, "note": note, "onset": onset}


if __name__ == "__main__":
    import onnxruntime as ort
    W = Weights(MODEL)
    # Are all octave CQT kernels the same?
    for i in range(2, 18):
        print("cq", i, float(np.abs(W.cq[i][0] - W.cq[i % 2][0]).max()), float(np.abs(W.cq[i][1]).max()))
    for i in range(1, 8):
        print("lp", i, float(np.abs(W.lp[i][0] - W.lp[0][0]).max()))
    sess = ort.InferenceSession(MODEL)
    inp = sess.get_inputs()[0]
    print("input", inp.name, inp.shape, [o.name for o in sess.get_outputs()])
    rng = np.random.default_rng(1)
    sr = 22050
    t = np.arange(43844) / sr
    tests = {
        "noise": (rng.standard_normal(43844) * 0.1).astype(np.float32),
        "tone": (0.5 * np.sin(2 * np.pi * 196.0 * t) * np.exp(-t * 1.5)).astype(np.float32),
        "silence": np.zeros(43844, np.float32),
    }
    for name, a in tests.items():
        ref = sess.run(None, {inp.name: a.reshape(1, 43844, 1)})
        mine = forward(a, W)
        names = [o.name for o in sess.get_outputs()]
        for nm, r in zip(names, ref):
            key = {"StatefulPartitionedCall:0": "contour", "StatefulPartitionedCall:1": "note", "StatefulPartitionedCall:2": "onset"}[nm]
            print(name, key, r.shape, "maxdiff", float(np.abs(r[0] - mine[key]).max()), "max", float(r.max()))
