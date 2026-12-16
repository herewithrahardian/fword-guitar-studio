import io
import os

import numpy as np
import pytest
import soundfile as sf

from fword_transcriber import pipeline
from fword_transcriber.pipeline import SAMPLE_RATE, RawNote, TranscriptionError, melody_line

SR = SAMPLE_RATE
MELODY = [  # (midi, start beat, beats) at 100 BPM
    (64, 0, 1), (67, 1, 1), (69, 2, 0.5), (71, 2.5, 0.5), (72, 3, 1),
    (71, 4, 1), (69, 5, 1), (67, 6, 2), (64, 8, 1), (62, 9, 1), (64, 10, 2),
]
BEAT = 60 / 100


def tone(f, dur, sr=SR, harmonics=(1.0, 0.5, 0.3, 0.15), decay=1.5, attack=0.008):
    t = np.arange(int(dur * sr)) / sr
    env = np.minimum(1, t / attack) * np.exp(-t * decay) * np.minimum(1, (dur - t) / 0.03)
    y = sum(a * np.sin(2 * np.pi * f * (k + 1) * t) for k, a in enumerate(harmonics))
    return env * y


def hz(m):
    return 440 * 2 ** ((m - 69) / 12)


def song(with_band=True, strums=False):
    total = int((12 * BEAT + 1) * SR)
    y = np.zeros(total)
    for m, b, n in MELODY:
        s = int(b * BEAT * SR)
        part = 0.5 * tone(hz(m), n * BEAT)
        y[s:s + len(part)] += part
    if with_band:
        rng = np.random.default_rng(3)
        for bar in range(3):  # bass, quiet pad chords, drums
            s = int(bar * 4 * BEAT * SR)
            root = [40, 45, 43][bar]
            bass = 0.35 * tone(hz(root), 4 * BEAT, harmonics=(1.0, 0.3), decay=0.6)
            y[s:s + len(bass)] += bass
            for m in (root + 12 + 7, root + 24, root + 24 + 4):
                pad = 0.06 * tone(hz(m), 4 * BEAT, harmonics=(1.0, 0.2), decay=0.2, attack=0.2)
                y[s:s + len(pad)] += pad
        if strums:  # rhythm guitar: a strummed triad on every beat, strings 12 ms apart
            for beat in range(12):
                root = [52, 57, 55][beat // 4]
                for k, m in enumerate((root, root + 4 if beat // 4 == 2 else root + 3, root + 7)):
                    s = int((beat * BEAT + 0.012 * k) * SR)
                    part = 0.12 * tone(hz(m), 0.9 * BEAT, decay=3.0)
                    y[s:s + len(part)] += part
        for beat in range(12):
            s = int(beat * BEAT * SR)
            n = int(0.08 * SR)
            hit = rng.normal(0, 0.25, n) * np.exp(-np.arange(n) / (0.015 * SR))
            y[s:s + n] += hit
    return (y / np.max(np.abs(y)) * 0.9).astype(np.float32)


def encode(y, fmt):
    buf = io.BytesIO()
    sf.write(buf, y, SR, format=fmt)
    return buf.getvalue()


def recall(notes, tol=0.09):
    hits = 0
    for m, b, n in MELODY:
        t = b * BEAT
        if any(x["pitch"] == m and abs(x["onset"] - t) <= tol for x in notes):
            hits += 1
    return hits / len(MELODY)


@pytest.fixture(autouse=True)
def no_demucs(monkeypatch):
    monkeypatch.setenv("FWORD_DISABLE_DEMUCS", "1")


def test_melody_line_picks_one_note_at_a_time():
    events = [
        (0.0, 1.0, 64, 0.8), (0.0, 1.0, 48, 0.6), (0.0, 1.0, 55, 0.5),  # chord: melody on top wins
        (1.0, 1.5, 67, 0.7), (1.2, 1.4, 40, 0.3),                     # quiet bass under the melody
        (1.5, 2.0, 69, 0.02),                                           # too quiet
        (2.0, 2.03, 70, 0.9),                                           # too short
        (2.0, 3.0, 72, 0.9),
    ]
    line = melody_line(events)
    assert [n.pitch for n in line] == [64, 67, 72]
    for a, b in zip(line, line[1:]):
        assert a.offset <= b.onset + 1e-9
    assert all(0 < n.confidence <= 1 and 0 < n.velocity <= 1 for n in line)


def test_strum_does_not_cut_a_held_lead_note():
    events = [
        (0.00, 1.0, 72, 0.6),                                               # held lead note
        (0.40, 0.9, 64, 0.62), (0.412, 0.9, 67, 0.6), (0.424, 0.9, 71, 0.6),  # strum under it
        (1.00, 1.5, 74, 0.6),
    ]
    assert pipeline.strummed(events) == set(events[1:4])
    assert [n.pitch for n in melody_line(events)] == [72, 74]
    # Without the strum context the same single note would take over the line.
    assert [n.pitch for n in melody_line([events[0], (0.40, 0.9, 71, 0.65), events[4]])] == [72, 71, 74]


def test_choose_stem_prefers_the_guitar():
    loud, quiet = np.ones(100, dtype=np.float32), np.full(100, 0.05, dtype=np.float32)
    six = {"guitar": loud * 0.5, "vocals": loud, "other": quiet, "piano": quiet, "bass": loud, "drums": loud}
    assert pipeline.choose_stem(six, "auto") == "guitar"
    assert pipeline.choose_stem(dict(six, guitar=quiet * 0.1), "auto") == "vocals"
    assert pipeline.choose_stem(six, "vocals") == "vocals"
    four = {"vocals": quiet, "other": loud, "bass": loud, "drums": loud}
    assert pipeline.choose_stem(four, "guitar") == "other"
    assert pipeline.choose_stem(four, "auto") == "other"


def test_melody_line_empty():
    assert melody_line([]) == []


def test_decodes_wav_flac_and_mp3():
    y = song(with_band=False)
    for fmt in ("WAV", "FLAC", "MP3"):
        if fmt not in sf.available_formats():
            pytest.skip(f"libsndfile without {fmt}")
        out = pipeline.decode_audio(encode(y, fmt))
        assert abs(len(out) / SR - len(y) / SR) < 0.2, fmt
        assert 0.8 < np.max(np.abs(out)) <= 0.91


def test_rejects_empty_silent_and_garbage():
    with pytest.raises(TranscriptionError) as e:
        pipeline.decode_audio(b"")
    assert e.value.code == "empty_audio"
    with pytest.raises(TranscriptionError) as e:
        pipeline.decode_audio(encode(np.zeros(SR, dtype=np.float32), "WAV"))
    assert e.value.code == "silent_audio"
    with pytest.raises(TranscriptionError) as e:
        pipeline.decode_audio(b"this is not audio at all" * 100)
    assert e.value.code in ("unreadable_audio", "unsupported_format")


def test_solo_melody_from_mp3():
    result = pipeline.transcribe(encode(song(with_band=False), "MP3"), stem="mix")
    assert result["separation"] == "none"
    assert recall(result["notes"]) >= 0.9


def test_melody_inside_a_band_mix_without_demucs():
    result = pipeline.transcribe(encode(song(with_band=True), "MP3"), stem="auto")
    assert result["separation"] == "hpss"
    r = recall(result["notes"])
    print("band mix recall", r, [(n["pitch"], round(n["onset"], 2)) for n in result["notes"]])
    assert r >= 0.7
    notes = result["notes"]
    for a, b in zip(notes, notes[1:]):
        assert a["offset"] <= b["onset"] + 1e-6, "one note at a time"


def test_lead_over_strummed_rhythm_guitar_without_demucs():
    result = pipeline.transcribe(encode(song(with_band=True, strums=True), "WAV"), stem="auto")
    r = recall(result["notes"])
    print("strummed band recall", r, [(n["pitch"], round(n["onset"], 2)) for n in result["notes"]])
    assert r >= 0.7


@pytest.mark.skipif(not pipeline.demucs_available() and os.environ.get("FWORD_TEST_DEMUCS") != "1",
                    reason="Demucs not installed")
def test_melody_inside_a_band_mix_with_demucs(monkeypatch):
    monkeypatch.delenv("FWORD_DISABLE_DEMUCS", raising=False)
    assert pipeline.demucs_available()
    # The synthetic melody is a harmonic tone, not a recorded guitar, so Demucs may file it under any
    # melodic stem. Print where it went, then check that "auto" finds it.
    for strums in (False, True):
        y = song(with_band=True, strums=strums)
        stems = pipeline._separate_demucs(y)
        for name, audio in sorted(stems.items()):
            notes = [n.__dict__ for n in melody_line(pipeline.detect_notes(audio))]
            print(f"demucs strums={strums} stem={name} level={pipeline._rms(audio):.3f} recall={recall(notes):.2f}")
    result = pipeline.transcribe(encode(song(with_band=True), "WAV"), stem="auto")
    assert result["separation"] == "demucs"
    r = recall(result["notes"])
    print("demucs auto stem", result["stem"], "recall", r)
    assert r >= 0.6
