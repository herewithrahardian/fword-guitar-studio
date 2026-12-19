"""Audio -> melody line.

1. Decode the upload (WAV, FLAC, OGG, MP3 through libsndfile; anything else through ffmpeg if
   it is installed) to mono float audio.
2. Separate: Demucs (if installed; six-source model htdemucs_6s by default) gives guitar,
   vocals, piano, bass, drums and "other" stems. Without Demucs the whole mix is transcribed
   and the response warns that vocals, keys and drums are still in it (harmonic/percussive
   separation was used here before, and measured worse than no separation at all on real
   recordings: eval/separation). Guitar ("auto" means the same) only ever uses the guitar stem:
   it never switches to the vocals or piano stem. If the guitar stem is nearly silent the
   request fails with "no_guitar" and says to choose Vocals for the sung melody. Vocals are
   transcribed only when asked for.
3. basic-pitch (Spotify, Apache-2.0) gives note and onset activations per frame; they are
   decoded into polyphonic notes with the same settings as the apps.
4. Overtone ghosts are dropped, and guitar lines leave out the bass register (below E3).
5. Bleed rejection (Demucs only): a note found in the chosen stem whose pitch is clearly louder in
   another pitched stem at that time (vocals, piano, other, bass) is that instrument leaking
   through the separation, and is dropped.
6. The melody line is picked as in the apps' full-band mode (MelodyLineSelector): a dynamic
   programme over the frame activations takes one note at a time, the sequence that covers the
   most activation, with strummed chords counting for less and higher notes winning close calls.
   Measured on real recordings (eval/guitarset, eval/separation) this beats the event-based
   selection the server used before. The result is a list of RawNote dicts the app quantizes
   itself.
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

from . import openunmix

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

NO_DEMUCS_WARNING = ("Demucs is not available on this server, so nothing was separated: vocals, keys and "
                     "drums are still in the audio and the line can follow the singer. Install the server "
                     "with --with-demucs for guitar-only transcription.")
VOCALS_ONLY_WARNING = ("Demucs is not available on this server, so only the singer was taken out (with "
                       "Open-Unmix): drums, bass, keys and other guitars are still in the audio, and the "
                       "line can follow them where they are louder than the lead. Install the server with "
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
    method: str  # demucs | openunmix | none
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
            log.warning("Demucs failed, transcribing the whole mix: %s", e)
        else:
            return from_stems(stems, stem)
    if stem != "vocals" and openunmix.available():
        try:
            instrumental = remove_singer(y)
        except Exception as e:
            log.warning("Open-Unmix failed, transcribing the whole mix: %s", e)
        else:
            # No bleed rejection here: there are no other stems, and on the benchmark mixes the
            # instrumental scored better as it is (eval/separation).
            return Separation(instrumental, "openunmix", "instrumental", [VOCALS_ONLY_WARNING], {})
    return Separation(y, "none", "mix", [NO_DEMUCS_WARNING], {})


def remove_singer(y: np.ndarray) -> np.ndarray:
    """The song without the singer (Open-Unmix umxhq vocals + Wiener residual, the same model and
    weights as the apps), at SAMPLE_RATE and the same length."""
    import librosa

    x = librosa.resample(np.asarray(y, np.float32), orig_sr=SAMPLE_RATE, target_sr=openunmix.SAMPLE_RATE)
    out = librosa.resample(openunmix.remove_vocals(x), orig_sr=openunmix.SAMPLE_RATE, target_sr=SAMPLE_RATE)
    if len(out) < len(y):
        out = np.pad(out, (0, len(y) - len(out)))
    return out[: len(y)].astype(np.float32)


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


@dataclass
class LinePreset:
    """How the melody line is picked, as MelodyLineSelector in the apps (BasicPitchNotes.swift)."""
    lowest: int
    highest: int
    # Preference per semitone above E4 (positive: higher notes win close calls).
    register_tilt: float
    # Note activation per frame that counts as nothing (a rest).
    rest_level: float
    # Weight of a note inside a strummed chord, and of the chord's top note.
    chord_weight: float = 1.0
    chord_top_weight: float = 1.0
    # A note an overtone above a louder one (by this amplitude ratio) is its ghost.
    ghost_ratio: float = 0.9
    # Pieces of one pitch are joined even when the second has an attack of its own (a voice).
    join_attacks: bool = False
    switch_cost: float = 0.4
    cost_per_semitone: float = 0.03


# The lead in a band: guitar, other and whole-mix stems. Bass register left out (E3 and up).
FULL_BAND = LinePreset(LEAD_FLOOR_MIDI, 96, 0.02, 0.35, chord_weight=0.7, chord_top_weight=0.85, ghost_ratio=0.75)
# The vocals stem: the singer.
VOICE = LinePreset(40, 88, 0.0, 0.05, join_attacks=True)


@dataclass
class Note:
    """A basic-pitch note, in frames of the model output."""
    start: int
    end: int
    pitch: int
    amplitude: float
    # Began at an onset peak (False: traced from sustained activation only, as legato notes are).
    from_onset: bool


def basic_pitch(y: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """basic-pitch's note and onset activations (frames x 88, MIDI 21-108) and each frame's time."""
    global _bp_model
    import soundfile as sf
    from basic_pitch import ICASSP_2022_MODEL_PATH
    from basic_pitch.inference import Model, run_inference
    from basic_pitch.note_creation import model_frames_to_time

    with _bp_lock:
        if _bp_model is None:
            _bp_model = Model(ICASSP_2022_MODEL_PATH)
        model = _bp_model
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as f:
        path = f.name
    try:
        sf.write(path, y, SAMPLE_RATE)
        out = run_inference(path, model)
    finally:
        os.unlink(path)
    note, onset = out["note"].astype(np.float32), out["onset"].astype(np.float32)
    return note, onset, model_frames_to_time(note.shape[0] + 1)


def decode_notes(note: np.ndarray, onset: np.ndarray, min_frames: int = 5) -> list[Note]:
    """basic-pitch's polyphonic decoding with the apps' settings (BasicPitchDecoder: onset 0.5,
    frame 0.3, notes longer than 5 frames, melodia trick), marking the notes that start at an
    onset. Melodies have notes shorter than basic-pitch's default 128 ms; the line selection
    removes the short blips this lets through."""
    from basic_pitch.note_creation import output_to_notes_polyphonic

    def decode(melodia):
        return output_to_notes_polyphonic(note, onset, onset_thresh=0.5, frame_thresh=0.3, min_note_len=min_frames,
                                          infer_onsets=True, max_freq=None, min_freq=None, melodia_trick=melodia)
    # The melodia pass only adds notes after the onset notes, so the first ones are the onset notes.
    with_onset = len(decode(False))
    return [Note(int(s), int(e), int(p), float(a), k < with_onset) for k, (s, e, p, a) in enumerate(decode(True))]


def remove_ghosts(notes: list[Note], ratio: float) -> list[Note]:
    """Drops overtones: a weaker note an octave, octave + fifth, two octaves (and so on) above a
    note that starts with it or mostly overlaps it."""
    overtones = {12, 19, 24, 28, 31}
    keep = []
    for b in notes:
        ghost = False
        for a in notes:
            if a is b or b.pitch - a.pitch not in overtones or not b.amplitude < a.amplitude * ratio:
                continue
            overlap = min(a.end, b.end) - max(a.start, b.start)
            if abs(a.start - b.start) <= 4 or overlap >= 0.7 * (b.end - b.start):
                ghost = True
                break
        if not ghost:
            keep.append(b)
    return keep


def strum_weight(n: Note, notes: list[Note], preset: LinePreset) -> float:
    """Notes (above the bass register) starting within 3 frames of two others are a strummed
    chord: they count for less, the chord's top note a little less."""
    if preset.chord_weight >= 1:
        return 1.0
    together = [m for m in notes if m.pitch >= 48 and abs(m.start - n.start) <= 3]
    if len(together) < 3:
        return 1.0
    return preset.chord_top_weight if all(m.pitch <= n.pitch for m in together) else preset.chord_weight


def select_line(notes: list[Note], candidates: list[Note], note: np.ndarray, preset: LinePreset) -> list[Note]:
    """The sequence of notes, one at a time, that covers the most note activation (a dynamic
    programme): choosing a note ends the one before, so a quieter note starting while a stronger
    one sounds is only taken when it is worth more than what it cuts off; frames under the rest
    level count against a note, and each change of note costs a little (more for bigger leaps).
    `notes` are all notes (for strum context), `candidates` those that may be on the line."""
    frames = note.shape[0]
    cand = sorted((n for n in candidates if preset.lowest <= n.pitch <= preset.highest and n.end > n.start),
                  key=lambda n: (n.start, -n.amplitude))
    if not cand:
        return []
    prefix = []
    for n in cand:
        w = strum_weight(n, notes, preset) * (1 + preset.register_tilt * (n.pitch - 64))
        act = note[n.start:min(frames, n.end), n.pitch - 21].astype(np.float64) * w - preset.rest_level
        prefix.append(np.concatenate([[0.0], np.cumsum(act)]))

    def value(i, t):  # what note i collects from its start until frame t
        return prefix[i][max(0, min(len(prefix[i]) - 1, t - cand[i].start))]

    best = [0.0] * len(cand)  # the most a line can collect before note j, if j is on it
    came_from = [-1] * len(cand)
    for j, nj in enumerate(cand):
        for i in range(j - 1, -1, -1):
            gap = nj.start - cand[i].start
            if gap > 2:
                v = best[i] + value(i, nj.start) - preset.switch_cost - preset.cost_per_semitone * abs(nj.pitch - cand[i].pitch)
                if v > best[j]:
                    best[j], came_from[j] = v, i
            if gap > 2000:  # ~23 s back is plenty
                break
    end, total = -1, 0.0
    for j, n in enumerate(cand):
        v = best[j] + value(j, n.end)
        if v > total:
            total, end = v, j
    chain = []
    while end >= 0:
        chain.append(end)
        end = came_from[end]
    chain.reverse()
    line = []
    for k, i in enumerate(chain):
        n = Note(**asdict(cand[i]))
        if k + 1 < len(chain):
            n.end = min(n.end, cand[chain[k + 1]].start)
        if value(i, n.end) > 0:  # notes worth nothing on their own only kept the line going
            line.append(n)
    joined: list[Note] = []
    for n in line:  # pieces of one note: no attack of its own, straight after the same pitch
        last = joined[-1] if joined else None
        if last and last.pitch == n.pitch and n.start - last.end <= 3 and (preset.join_attacks or not n.from_onset):
            last.end = max(last.end, n.end)
            continue
        joined.append(n)
    return [n for n in joined if n.end - n.start >= 3]


def _seconds(n: Note, times: np.ndarray) -> tuple[float, float]:
    last = len(times) - 1
    return float(times[min(n.start, last)]), float(times[min(n.end, last)])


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


def transcribe(data: bytes, stem: str = "auto") -> dict:
    y = decode_audio(data)
    result = transcribe_separation(separate(y, stem))
    result["durationSeconds"] = round(len(y) / SAMPLE_RATE, 3)
    return result


def transcribe_separation(sep: Separation) -> dict:
    """Notes of one separated stem (see `separate` / `from_stems`)."""
    preset = VOICE if sep.stem == "vocals" else FULL_BAND
    note, onset, times = basic_pitch(sep.audio)
    notes = remove_ghosts(decode_notes(note, onset), preset.ghost_ratio)
    in_range = [n for n in notes if preset.lowest <= n.pitch <= preset.highest]
    events = [(*_seconds(n, times), n.pitch, n.amplitude, k) for k, n in enumerate(in_range)]
    kept, dropped = reject_bleed(events, sep.audio, sep.others)
    line = select_line(notes, [in_range[e[4]] for e in kept], note, preset)
    if not line:
        raise TranscriptionError("no_melody", "No clear melody was found in this audio.")
    out = []
    for n in line:
        onset_s, offset_s = _seconds(n, times)
        out.append(RawNote(pitch=n.pitch, onset=round(onset_s, 4), offset=round(offset_s, 4),
                           confidence=round(min(1.0, n.amplitude), 3),
                           velocity=round(min(1.0, max(0.15, (n.amplitude - 0.25) / 0.6)), 3)))
    return {
        "notes": [asdict(n) for n in out],
        "separation": sep.method,
        "stem": sep.stem,
        "warnings": list(sep.warnings),
        "durationSeconds": round(len(sep.audio) / SAMPLE_RATE, 3),
        "noteEventsDetected": len(in_range),
        "bleedNotesRemoved": len(dropped),
    }
