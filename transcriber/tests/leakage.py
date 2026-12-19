"""The leakage benchmark's test song (step 2 of the transcription audit).

The parts are written note by note in Packages/FWordCore/Tests/FWordCoreTests/LeakageFixture.swift,
shared with the iPhone and Android tests. This module synthesises them the same way the apps do and
scores a transcription: how many lead-guitar notes it found, and which other part each wrong note
came from. The audio is synthetic, so the numbers test the logic, not accuracy on real recordings.
"""

from __future__ import annotations

import math
import os
from dataclasses import dataclass

import numpy as np

SR = 22050
LENGTH = 12.5  # seconds
FIXTURE = os.path.join(os.path.dirname(__file__), "..", "..", "Packages", "FWordCore", "Tests", "FWordCoreTests",
                       "LeakageFixture.swift")
INTERFERERS = ("vocal", "drums", "bass", "rhythm")


@dataclass(frozen=True)
class Event:
    kind: str
    part: str
    start: float
    midi: int
    duration: float
    amplitude: float
    seed: int
    glide: int | None = None


def _lines() -> list[list[str]]:
    text = open(FIXTURE, encoding="utf-8").read()
    body = text.split('let leakageFixture = """', 1)[1].split('"""', 1)[0]
    return [line.split() for line in body.strip().splitlines()]


def levels() -> dict[str, float]:
    """Part -> RMS over the song relative to the lead guitar, in dB."""
    return {f[1]: float(f[2]) for f in _lines() if f[0] == "level"}


def bounds(path: str) -> list[tuple[str, str, str, float]]:
    """(scenario, metric, "min" | "max", value) that a transcription path must reach."""
    return [(f[2], f[3], f[4], float(f[5])) for f in _lines() if f[0] == "bound" and f[1] == path]


def events() -> list[Event]:
    out = []
    for f in _lines():
        if f[0] in ("level", "bound"):
            continue
        out.append(Event(f[0], f[1], float(f[2]), int(f[3]), float(f[4]), float(f[5]), int(f[6]),
                         int(f[7]) if len(f) > 7 else None))
    return out


def hz(m: float) -> float:
    return 440.0 * 2 ** ((m - 69) / 12)


class LCG:
    def __init__(self, seed: int):
        self.state = seed & 0xFFFFFFFF

    def next(self) -> float:
        self.state = (self.state * 1664525 + 1013904223) & 0xFFFFFFFF
        return (self.state >> 8) / 16777216.0 * 2.0 - 1.0


def pluck(out, start, midi, dur, amp, seed, damp=0.4985):
    """Karplus-Strong string: a noise burst one period long, averaged around a delay line."""
    n = int(round(SR / hz(midi)))
    rng = LCG(seed)
    buf = [rng.next() * amp for _ in range(n)]
    s0, length, rel = int(round(start * SR)), int(round(dur * SR)), int(0.02 * SR)
    idx = 0
    for k in range(min(length, len(out) - s0)):
        y = buf[idx]
        buf[idx] = damp * (y + buf[(idx + 1) % n])
        idx = (idx + 1) % n
        if k >= length - rel:
            y *= (length - k) / rel
        out[s0 + k] += y


def formant(f: float) -> float:
    """Vowel /a/: resonances near 730, 1090 and 2440 Hz over a small floor."""
    return (0.05 + 1 / (1 + ((f - 730) / 80) ** 2) + 0.6 / (1 + ((f - 1090) / 90) ** 2)
            + 0.3 / (1 + ((f - 2440) / 120) ** 2))


def voice(out, start, midi, dur, amp, seed, glide):
    """A sung vowel: harmonics shaped by formants, vibrato after 0.25 s, a glide from the previous
    note, soft attack and a little breath noise."""
    rng = LCG(seed)
    s0, n = int(round(start * SR)), int(round(dur * SR))
    base = hz(midi)
    count = max(1, int(4000 // base))
    norm = sum(formant(base * k) / math.sqrt(k) for k in range(1, count + 1))
    phase = 0.0
    for i in range(min(n, len(out) - s0)):
        t = i / SR
        m = midi + 0.35 * math.sin(2 * math.pi * 5.5 * t) * min(1.0, max(0.0, (t - 0.25) / 0.2))
        if glide is not None and t < 0.08:
            m += (glide - midi) * (1 - t / 0.08)
        f = hz(m)
        phase += 2 * math.pi * f / SR
        s = 0.0
        for k in range(1, count + 1):
            s += formant(f * k) / math.sqrt(k) * math.sin(k * phase)
        env = min(1.0, t / 0.06) * min(1.0, (dur - t) / 0.08)
        out[s0 + i] += amp * env * (s / norm + 0.02 * rng.next())


def drum(out, kind, start, dur, amp, seed):
    rng = LCG(seed)
    s0, n = int(round(start * SR)), int(round(dur * SR))
    phase, last = 0.0, 0.0
    for i in range(min(n, len(out) - s0)):
        t = i / SR
        if kind == "kick":
            phase += 2 * math.pi * (45 + 70 * math.exp(-t / 0.04)) / SR
            y = math.sin(phase) * math.exp(-t / 0.12)
        elif kind == "snare":
            y = 0.8 * rng.next() * math.exp(-t / 0.06) + 0.5 * math.sin(2 * math.pi * 190 * t) * math.exp(-t / 0.05)
        else:  # hat: high-passed noise
            w = rng.next()
            y = (w - last) * math.exp(-t / 0.02)
            last = w
        out[s0 + i] += amp * y


def render(parts) -> np.ndarray:
    """The song with only these parts, each at its level (see `levels`), peak-normalised to 0.9."""
    lead = render_part("lead")
    ref = float(np.sqrt(np.mean(lead ** 2)))
    gain = levels()
    y = np.zeros(int(LENGTH * SR))
    for part in parts:
        x = lead if part == "lead" else render_part(part)
        rms = float(np.sqrt(np.mean(x ** 2))) or 1.0
        y += x * (ref * 10 ** (gain.get(part, 0.0) / 20) / rms)
    peak = float(np.max(np.abs(y))) or 1.0
    return (y / peak * 0.9).astype(np.float32)


def render_part(part: str) -> np.ndarray:
    """One part alone, at the amplitudes written in the fixture."""
    out = [0.0] * int(LENGTH * SR)
    for e in events():
        if e.part != part:
            continue
        if e.kind == "pluck":
            pluck(out, e.start, e.midi, e.duration, e.amplitude, e.seed, damp=0.4995 if e.part == "bass" else 0.4985)
        elif e.kind == "strum":
            for i, step in enumerate((0, 7, 12, 16, 19)):
                pluck(out, e.start + 0.012 * i, e.midi + step, e.duration, e.amplitude, e.seed + i)
        elif e.kind == "voice":
            voice(out, e.start, e.midi, e.duration, e.amplitude, e.seed, e.glide)
        else:
            drum(out, e.kind, e.start, e.duration, e.amplitude, e.seed)
    return np.asarray(out, dtype=np.float64)


def part_notes(part: str) -> list[tuple[int, float, float]]:
    """(midi, start, end) of a part's pitched notes."""
    notes = []
    for e in events():
        if e.part != part:
            continue
        if e.kind == "strum":
            notes += [(e.midi + s, e.start, e.start + e.duration) for s in (0, 7, 12, 16, 19)]
        elif e.kind in ("pluck", "voice"):
            notes.append((e.midi, e.start, e.start + e.duration))
    return notes


@dataclass
class Score:
    recall: float          # lead notes found (pitch exact, onset within 80 ms)
    precision: float       # transcribed notes that are lead notes
    leaked: dict           # part -> share of transcribed notes that are that part's notes
    other: float           # share of transcribed notes that match nothing (octave errors, artefacts)
    count: int

    def metric(self, name: str) -> float:
        if name.startswith("leak:"):
            return self.leaked.get(name[5:], 0.0)
        return getattr(self, name)

    def line(self) -> str:
        leaks = " ".join(f"{k}={v:.2f}" for k, v in self.leaked.items() if v > 0) or "none"
        return f"recall={self.recall:.2f} precision={self.precision:.2f} notes={self.count} leaked: {leaks} other={self.other:.2f}"


def score(notes, interferers=INTERFERERS, tol=0.08) -> Score:
    """`notes`: (midi, onset, offset) of a transcription; `interferers`: the parts in the mix
    besides the lead (a wrong note that matches none of them counts as "other")."""
    lead = part_notes("lead")
    found = sum(1 for m, s, _ in lead if any(p == m and abs(o - s) <= tol for p, o, _ in notes))

    def overlaps(p, o, f, ref):
        return any(m == p and min(f, e) - max(o, s) >= 0.5 * (f - o) for m, s, e in ref)

    others = {k: part_notes(k) for k in interferers}
    is_lead = leaked = 0
    by_part = {k: 0 for k in interferers}
    for p, o, f in notes:
        if any(m == p and (abs(o - s) <= tol or min(f, e) - max(o, s) >= 0.5 * (f - o)) for m, s, e in lead):
            is_lead += 1
            continue
        for k, ref in others.items():
            if overlaps(p, o, f, ref):
                by_part[k] += 1
                leaked += 1
                break
    total = max(1, len(notes))
    return Score(found / len(lead), is_lead / total, {k: v / total for k, v in by_part.items()},
                 (len(notes) - is_lead - leaked) / total, len(notes))
