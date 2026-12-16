"""Audio -> melody line.

1. Decode the upload (WAV, FLAC, OGG, MP3 through libsndfile; anything else through ffmpeg if
   it is installed) to mono float audio.
2. Separate: Demucs (if installed; six-source model htdemucs_6s by default) gives guitar,
   vocals, piano, bass, drums and "other" stems; without Demucs, harmonic/percussive separation
   removes most of the drums. "auto" takes the guitar stem when it carries enough of the song.
3. basic-pitch (Spotify, Apache-2.0) turns the chosen stem into note events, polyphonic.
4. A melody line is picked from those notes: at any moment one note, preferring loud, higher and
   continuous notes. Strummed chords (three or more notes starting within 60 ms) never cut a
   lead note that is already sounding: rhythm and lead guitar share the guitar stem, and this
   keeps the rhythm part from breaking up the lead line. The result is a list of RawNote dicts
   the app quantizes itself.
"""

from __future__ import annotations

import io
import logging
import os
import subprocess
import tempfile
import threading
from dataclasses import dataclass, asdict
from typing import Optional

import numpy as np

log = logging.getLogger("fword.transcriber")

SAMPLE_RATE = 22050
MAX_SECONDS = 360.0
STEMS = ("auto", "guitar", "vocals", "other", "mix")
DEFAULT_DEMUCS_MODEL = "htdemucs_6s"


class TranscriptionError(Exception):
    def __init__(self, code: str, message: str):
        super().__init__(message)
        self.code = code
        self.message = message


@dataclass
class RawNote:
    pitch: int
    onset: float
    offset: float
    confidence: float
    velocity: float
    technique: str = "normal"


# ---------------------------------------------------------------- decoding

def decode_audio(data: bytes, max_seconds: float = MAX_SECONDS) -> np.ndarray:
    """Returns mono float32 audio at SAMPLE_RATE."""
    if not data:
        raise TranscriptionError("empty_audio", "The upload is empty.")
    import soundfile as sf
    import librosa

    y: Optional[np.ndarray] = None
    sr = 0
    try:
        y, sr = sf.read(io.BytesIO(data), dtype="float32", always_2d=True)
        y = y.mean(axis=1)
    except Exception:  # not a format libsndfile knows (e.g. M4A/AAC): try ffmpeg
        y, sr = _decode_with_ffmpeg(data)
    if y is None or len(y) == 0:
        raise TranscriptionError("unreadable_audio", "The audio file could not be read.")
    if len(y) / sr > max_seconds:
        y = y[: int(max_seconds * sr)]
    if sr != SAMPLE_RATE:
        y = librosa.resample(y, orig_sr=sr, target_sr=SAMPLE_RATE)
    peak = float(np.max(np.abs(y))) if len(y) else 0.0
    if peak < 1e-4:
        raise TranscriptionError("silent_audio", "The audio is silent.")
    return (y / peak * 0.9).astype(np.float32)


def _decode_with_ffmpeg(data: bytes):
    with tempfile.NamedTemporaryFile(suffix=".audio", delete=False) as f:
        f.write(data)
        path = f.name
    try:
        out = subprocess.run(
            ["ffmpeg", "-nostdin", "-loglevel", "error", "-i", path, "-ac", "1", "-ar", str(SAMPLE_RATE), "-f", "f32le", "-"],
            capture_output=True, timeout=120, check=False,
        )
    except FileNotFoundError:
        raise TranscriptionError(
            "unsupported_format",
            "This audio format needs ffmpeg on the server. Use MP3, WAV or FLAC, or install ffmpeg.",
        )
    finally:
        os.unlink(path)
    if out.returncode != 0 or not out.stdout:
        raise TranscriptionError("unreadable_audio", "The audio file could not be read.")
    return np.frombuffer(out.stdout, dtype=np.float32).copy(), SAMPLE_RATE


# ---------------------------------------------------------------- separation

_demucs_lock = threading.Lock()
_demucs_model = None


def demucs_available() -> bool:
    if os.environ.get("FWORD_DISABLE_DEMUCS") == "1":
        return False
    try:
        import demucs  # noqa: F401
        import torch  # noqa: F401
        return True
    except Exception:
        return False


def _rms(x: np.ndarray) -> float:
    return float(np.sqrt(np.mean(x.astype(np.float64) ** 2))) if len(x) else 0.0


def choose_stem(stems: dict[str, np.ndarray], requested: str) -> str:
    """Which separated stem to transcribe. "auto" prefers the guitar stem (lead guitar first)
    when it holds at least a fifth of the level of the loudest melodic stem; otherwise vocals,
    then the louder of piano and "other"."""
    if requested in stems and requested != "auto":
        return requested
    if requested == "guitar":  # a four-source model has no guitar stem: guitars are in "other"
        return "other"
    level = {k: _rms(v) for k, v in stems.items() if k in ("guitar", "vocals", "other", "piano")}
    loudest = max(level.values()) if level else 0.0
    if "guitar" in level and loudest > 0 and level["guitar"] >= 0.2 * loudest:
        return "guitar"
    instruments = max((k for k in ("other", "piano") if k in level), key=lambda k: level[k], default="other")
    if "vocals" in level and level["vocals"] >= 0.6 * level.get(instruments, 0.0):
        return "vocals"
    return instruments


def separate(y: np.ndarray, stem: str = "auto") -> tuple[np.ndarray, str, str]:
    """Returns (audio, separation method, stem used)."""
    if stem == "mix":
        return y, "none", "mix"
    if demucs_available():
        try:
            stems = _separate_demucs(y)
            stem = choose_stem(stems, stem)
            return stems[stem], "demucs", stem
        except Exception as e:  # fall back rather than fail the request
            log.warning("Demucs failed, using HPSS: %s", e)
    import librosa
    harmonic = librosa.effects.harmonic(y, margin=3.0)
    return harmonic.astype(np.float32), "hpss", "harmonic"


def _separate_demucs(y: np.ndarray) -> dict[str, np.ndarray]:
    global _demucs_model
    import torch
    import librosa
    from demucs.apply import apply_model
    from demucs.pretrained import get_model

    with _demucs_lock:
        if _demucs_model is None:
            _demucs_model = get_model(os.environ.get("FWORD_DEMUCS_MODEL", DEFAULT_DEMUCS_MODEL))
            _demucs_model.eval()
        model = _demucs_model
    wav = librosa.resample(y, orig_sr=SAMPLE_RATE, target_sr=model.samplerate)
    mix = torch.tensor(np.stack([wav, wav]), dtype=torch.float32)
    ref = mix.mean(0)
    mix = (mix - ref.mean()) / (ref.std() + 1e-8)
    with torch.no_grad():
        out = apply_model(model, mix[None], device="cpu", split=True, overlap=0.25, shifts=0)[0]
    out = out * (ref.std() + 1e-8) + ref.mean()
    result = {}
    for name, source in zip(model.sources, out):
        mono = source.mean(0).numpy()
        result[name] = librosa.resample(mono, orig_sr=model.samplerate, target_sr=SAMPLE_RATE).astype(np.float32)
    return result


# ---------------------------------------------------------------- note detection

_bp_lock = threading.Lock()
_bp_model = None


def detect_notes(y: np.ndarray, low_hz: float = 70.0, high_hz: float = 1400.0):
    """basic-pitch note events: (start_s, end_s, midi, amplitude)."""
    global _bp_model
    import soundfile as sf
    from basic_pitch import ICASSP_2022_MODEL_PATH
    from basic_pitch.inference import Model, predict

    with _bp_lock:
        if _bp_model is None:
            _bp_model = Model(ICASSP_2022_MODEL_PATH)
        model = _bp_model
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
        path = f.name
    try:
        sf.write(path, y, SAMPLE_RATE)
        _, _, events = predict(
            path, model, onset_threshold=0.5, frame_threshold=0.3, minimum_note_length=80,
            minimum_frequency=low_hz, maximum_frequency=high_hz, melodia_trick=True,
        )
    finally:
        os.unlink(path)
    return [(float(e[0]), float(e[1]), int(e[2]), float(e[3])) for e in events]


def drop_harmonics(events):
    """Removes notes that are really an overtone of a lower note sounding at the same time
    (an octave, a 12th or two octaves above, starting together and mostly overlapping)."""
    keep = []
    for i, (s, e, p, a) in enumerate(events):
        harmonic = False
        for j, (s2, e2, p2, a2) in enumerate(events):
            if j == i or p - p2 not in (12, 19, 24):
                continue
            overlap = min(e, e2) - max(s, s2)
            if abs(s - s2) <= 0.06 and overlap >= 0.6 * (e - s) and a2 >= 0.5 * a:
                harmonic = True
                break
        if not harmonic:
            keep.append((s, e, p, a))
    return keep


def strummed(events, window: float = 0.06, min_notes: int = 3) -> set:
    """Events that belong to a strum: a group of at least `min_notes` different pitches whose
    onsets fall within `window` seconds of the group's first onset."""
    events = sorted(events, key=lambda e: e[0])
    out = set()
    i = 0
    while i < len(events):
        j = i
        while j + 1 < len(events) and events[j + 1][0] - events[i][0] <= window:
            j += 1
        group = events[i:j + 1]
        if len({e[2] for e in group}) >= min_notes:
            out.update(group)
        i = j + 1
    return out


def melody_register(events, peak: float, step: float = 0.05) -> float:
    """Median of the "skyline": the highest reasonably loud note at each moment. Bass lines and
    accompaniment sit below it, so it tells where the melody lives."""
    loud = [e for e in events if e[3] >= 0.3 * peak]
    if not loud:
        return float(np.median([e[2] for e in events]))
    end = max(e[1] for e in loud)
    tops = []
    t = 0.0
    while t < end:
        active = [e[2] for e in loud if e[0] <= t < e[1]]
        if active:
            tops.append(max(active))
        t += step
    return float(np.median(tops)) if tops else float(np.median([e[2] for e in loud]))


def melody_line(events, min_duration: float = 0.07) -> list[RawNote]:
    """Picks one note at a time from polyphonic note events.

    Notes are weighed by loudness and by closeness to the melody register (see melody_register),
    with a slight preference for higher notes, so bass notes and accompaniment lose against the
    tune. Moving through notes by onset, a note that starts while another sounds takes over when it
    is stronger; otherwise it is dropped, or starts when the current note ends if enough remains.
    """
    if not events:
        return []
    events = drop_harmonics(sorted(events, key=lambda e: (e[0], -e[3])))
    strums = strummed(events)
    peak = max(e[3] for e in events) or 1.0
    floor = 0.12 * peak
    register = melody_register(events, peak)
    line: list[list] = []  # [start, end, pitch, amp]

    def strength(p, a):
        recent = [n[2] for n in line[-6:]]
        centre = 0.5 * register + 0.5 * float(np.median(recent)) if recent else register
        distance = p - centre
        return a * float(np.exp(-0.5 * (distance / 9.0) ** 2)) * (1 + 0.01 * distance)

    for start, end, pitch, amp in events:
        if amp < floor or end - start < min_duration:
            continue
        if strength(pitch, amp) < 0.08 * peak:
            continue  # far from the melody register and not loud: accompaniment
        if not line or start >= line[-1][1] - 0.02:
            line.append([start, end, pitch, amp])
            continue
        cur = line[-1]
        if start - cur[0] < 0.03:
            # Same onset (a chord or bass + melody): keep the stronger candidate.
            if strength(pitch, amp) > strength(cur[2], cur[3]):
                line[-1] = [cur[0], end, pitch, amp]
            continue
        if (start, end, pitch, amp) not in strums and strength(pitch, amp) > 0.85 * strength(cur[2], cur[3]):
            cur[1] = start
            if cur[1] - cur[0] < min_duration:
                line.pop()
            line.append([start, end, pitch, amp])
        elif end - cur[1] > 0.15:
            line.append([cur[1], end, pitch, amp])
    for a, b in zip(line, line[1:]):
        a[1] = min(a[1], b[0])  # strictly one note at a time
    out = []
    for start, end, pitch, amp in line:
        if end - start < min_duration:
            continue
        out.append(RawNote(pitch=int(pitch), onset=round(start, 4), offset=round(end, 4),
                           confidence=round(min(1.0, amp / peak), 3),
                           velocity=round(min(1.0, 0.3 + 0.7 * amp / peak), 3)))
    return out


def transcribe(data: bytes, stem: str = "auto") -> dict:
    y = decode_audio(data)
    duration = len(y) / SAMPLE_RATE
    audio, method, used = separate(y, stem)
    low, high = (80.0, 1100.0) if used == "vocals" else (70.0, 1400.0)
    events = detect_notes(audio, low, high)
    notes = melody_line(events)
    if not notes:
        raise TranscriptionError("no_melody", "No clear melody was found in this audio.")
    return {
        "notes": [asdict(n) for n in notes],
        "separation": method,
        "stem": used,
        "durationSeconds": round(duration, 3),
        "noteEventsDetected": len(events),
    }
