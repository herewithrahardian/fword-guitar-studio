"""Audio -> melody line.

1. Decode the upload (WAV, FLAC, OGG, MP3 through libsndfile; anything else through ffmpeg if
   it is installed) to mono float audio.
2. Separate: Demucs (if installed; six-source model htdemucs_6s by default) gives guitar,
   vocals, piano, bass, drums and "other" stems; without Demucs, harmonic/percussive separation
   removes most of the drums (and nothing else: the response then warns that vocals stay in).
   Guitar ("auto" means the same) only ever uses the guitar stem: it never switches to the vocals
   or piano stem. If the guitar stem is nearly silent the request fails with "no_guitar" and says
   to choose Vocals for the sung melody. Vocals are transcribed only when asked for.
3. basic-pitch (Spotify, Apache-2.0) turns the chosen stem into note events, polyphonic.
4. Bleed rejection (Demucs only): a note found in the chosen stem whose pitch is clearly louder in
   another pitched stem at that time (vocals, piano, other, bass) is that instrument leaking
   through the separation, and is dropped.
5. Guitar lines leave out the bass register (below E3), as the phone does.
6. A melody line is picked from those notes: at any moment one note, preferring loud, higher and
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
# A guitar stem quieter than this (RMS, relative to the whole song) holds no guitar, only bleed.
MIN_GUITAR_LEVEL_DB = -30.0
# A note is bleed when another stem holds at least this much more of its energy (10 dB).
BLEED_RATIO = 10.0
PITCHED_STEMS = ("guitar", "vocals", "piano", "other", "bass")
# Lowest note of a guitar line (E3): below it is the bass register, as on the phone. Without this
# the line follows a loud bass whenever the lead rests (measured with tests/leakage.py).
LEAD_FLOOR_MIDI = 52

NO_DEMUCS_WARNING = ("Demucs is not installed on this server, so only drums were reduced: vocals and keys "
                     "are still in the audio and the line can follow the singer. Install the server with "
                     "--with-demucs for guitar-only transcription.")
NO_GUITAR_STEM_WARNING = ("This separation model has no guitar stem: the guitars were taken from the "
                          "\"other\" stem, which also holds keys and synths.")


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


def _db(ratio: float) -> float:
    return 20 * float(np.log10(max(ratio, 1e-12)))


def choose_stem(stems: dict[str, np.ndarray], requested: str) -> tuple[str, list[str]]:
    """Which separated stem to transcribe, and what the user should know about it.

    Guitar ("auto" is the same) takes the guitar stem, or "other" from a four-source model that
    has none (with a warning). It never moves to the vocals or piano stem: a song without guitar
    fails with "no_guitar" instead of silently giving the singer's melody. Vocals and "other" are
    used only when asked for."""
    want = "guitar" if requested in ("auto", "guitar") else requested
    if want != "guitar":
        if want not in stems:
            raise TranscriptionError("bad_stem", f"This separation model has no {want} stem.")
        return want, []
    if "guitar" not in stems:
        return "other", [NO_GUITAR_STEM_WARNING]
    mix = sum(stems.values())
    level = _db(_rms(stems["guitar"]) / max(_rms(mix), 1e-9))
    if level < MIN_GUITAR_LEVEL_DB:
        raise TranscriptionError(
            "no_guitar",
            f"No guitar was found in this recording (the separated guitar part is {abs(level):.0f} dB "
            "below the song). To transcribe the sung melody instead, choose Vocals.")
    return "guitar", []


@dataclass
class Separation:
    audio: np.ndarray
    method: str  # demucs | hpss | none
    stem: str
    warnings: list
    # The other pitched stems (Demucs only), to recognise notes that leaked into `audio`.
    others: dict


def separate(y: np.ndarray, stem: str = "auto") -> Separation:
    if stem == "mix":
        return Separation(y, "none", "mix", [], {})
    if demucs_available():
        try:
            stems = _separate_demucs(y)
        except Exception as e:  # fall back rather than fail the request
            log.warning("Demucs failed, using HPSS: %s", e)
        else:
            return from_stems(stems, stem)
    import librosa
    harmonic = librosa.effects.harmonic(y, margin=3.0)
    return Separation(harmonic.astype(np.float32), "hpss", "harmonic", [NO_DEMUCS_WARNING], {})


def from_stems(stems: dict[str, np.ndarray], requested: str, method: str = "demucs") -> Separation:
    used, warnings = choose_stem(stems, requested)
    others = {k: v for k, v in stems.items() if k != used and k in PITCHED_STEMS}
    return Separation(stems[used], method, used, warnings, others)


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


def note_energy(spec: np.ndarray, start: float, end: float, midi: int, harmonics: int = 4,
                n_fft: int = 4096, hop: int = 512) -> float:
    """Energy of a note's fundamental and first harmonics (each within a quarter tone) over its
    first second, from a magnitude spectrogram (bins x frames) at SAMPLE_RATE."""
    f0 = 440.0 * 2 ** ((midi - 69) / 12)
    a = max(0, int(start * SAMPLE_RATE / hop))
    b = min(spec.shape[1], max(a + 1, int(min(end, start + 1.0) * SAMPLE_RATE / hop) + 1))
    total = 0.0
    for h in range(1, harmonics + 1):
        lo = int(np.floor(f0 * h * 2 ** (-0.5 / 12) * n_fft / SAMPLE_RATE))
        hi = int(np.ceil(f0 * h * 2 ** (0.5 / 12) * n_fft / SAMPLE_RATE))
        if lo >= spec.shape[0]:
            break
        band = spec[lo:min(hi + 1, spec.shape[0]), a:b]
        total += float(np.sum(band.astype(np.float64) ** 2)) / h  # upper partials count for less
    return total


def reject_bleed(events, audio: np.ndarray, others: dict, ratio: float = BLEED_RATIO):
    """Drops notes that leaked into `audio` from another stem: the note's partials carry at least
    `ratio` times more energy in another pitched stem (vocals, piano, other, bass) over the same
    time. Separation leaves such ghosts typically 10-20 dB under the real instrument; a note the
    guitar really plays (even in unison with the singer) is not that much weaker in its own stem.
    Returns (kept events, dropped events)."""
    if not events or not others:
        return list(events), []
    import librosa

    def spectrum(x):
        return np.abs(librosa.stft(np.asarray(x, dtype=np.float32), n_fft=4096, hop_length=512))

    own = spectrum(audio)
    rival = {k: spectrum(v) for k, v in others.items()}
    kept, dropped = [], []
    for e in events:
        s, end, p = e[0], e[1], e[2]
        mine = note_energy(own, s, end, p)
        loudest = max(note_energy(spec, s, end, p) for spec in rival.values())
        (dropped if loudest > ratio * mine else kept).append(e)
    return kept, dropped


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
    result = transcribe_separation(separate(y, stem))
    result["durationSeconds"] = round(len(y) / SAMPLE_RATE, 3)
    return result


def transcribe_separation(sep: Separation) -> dict:
    """Notes of one separated stem (see `separate` / `from_stems`)."""
    low, high = (80.0, 1100.0) if sep.stem == "vocals" else (70.0, 1400.0)
    events = detect_notes(sep.audio, low, high)
    if sep.stem != "vocals":
        events = [e for e in events if e[2] >= LEAD_FLOOR_MIDI]
    kept, dropped = reject_bleed(events, sep.audio, sep.others)
    notes = melody_line(kept)
    if not notes:
        raise TranscriptionError("no_melody", "No clear melody was found in this audio.")
    return {
        "notes": [asdict(n) for n in notes],
        "separation": sep.method,
        "stem": sep.stem,
        "warnings": list(sep.warnings),
        "durationSeconds": round(len(sep.audio) / SAMPLE_RATE, 3),
        "noteEventsDetected": len(events),
        "bleedNotesRemoved": len(dropped),
    }
