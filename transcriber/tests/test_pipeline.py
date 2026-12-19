import io
import os

import numpy as np
import pytest
import soundfile as sf

from fword_transcriber import pipeline
from fword_transcriber.pipeline import SAMPLE_RATE, RawNote, TranscriptionError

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


def activations(notes):
    """basic-pitch-like note and onset activations (frames x 88) for (start frame, end frame,
    MIDI, level) notes: the note activation holds the level, the onset activation peaks at the start."""
    frames = max(e for _, e, _, _ in notes) + 20
    note = np.zeros((frames, 88), np.float32)
    onset = np.zeros_like(note)
    for s, e, p, a in notes:
        note[s:e, p - 21] = np.maximum(note[s:e, p - 21], a)
        onset[s, p - 21] = 0.9
    return note, onset


def line_of(notes, preset=pipeline.FULL_BAND):
    note, onset = activations(notes)
    found = pipeline.remove_ghosts(pipeline.decode_notes(note, onset), preset.ghost_ratio)
    return [(n.pitch, n.start, n.end) for n in pipeline.select_line(found, found, note, preset)]


def test_line_picks_one_note_at_a_time():
    line = line_of([
        (0, 86, 64, 0.8), (0, 86, 48, 0.6), (0, 86, 55, 0.5),  # chord: the melody on top wins
        (86, 130, 67, 0.7), (103, 120, 40, 0.3),               # quiet bass under the melody
        (130, 172, 69, 0.02),                                   # too quiet
        (172, 175, 70, 0.9),                                    # too short
        (172, 258, 72, 0.9),
    ])
    assert [p for p, _, _ in line] == [64, 67, 72]
    for a, b in zip(line, line[1:]):
        assert a[2] <= b[1]


def test_strum_does_not_cut_a_held_lead_note():
    lead = [(0, 86, 72, 0.6), (86, 130, 74, 0.6)]
    strum = [(34, 77, 62, 0.78), (35, 77, 65, 0.78), (36, 77, 69, 0.78)]
    assert [p for p, _, _ in line_of(lead + strum)] == [72, 74]
    # The same note on its own (not part of a strum) is worth taking over the line.
    assert [p for p, _, _ in line_of(lead + [(36, 77, 69, 0.78)])] == [72, 69, 74]


def test_line_leaves_out_the_bass_register_but_not_for_the_voice():
    notes = [(0, 60, 50, 0.8), (60, 120, 47, 0.8)]
    assert line_of(notes) == []
    assert [p for p, _, _ in line_of(notes, pipeline.VOICE)] == [50, 47]


def test_guitar_never_becomes_the_vocals_stem():
    rng = np.random.default_rng(0)

    def stems(**gains):  # independent noise per stem, at these levels
        return {k: (rng.normal(0, 0.3, 8000) * g).astype(np.float32) for k, g in gains.items()}

    band = dict(vocals=1.0, other=0.05, piano=0.05, bass=1.0, drums=1.0)
    six = stems(guitar=0.5, **band)
    for asked in ("auto", "guitar"):
        assert pipeline.choose_stem(six, asked) == ("guitar", [])
        # A quiet guitar (about -25 dB under the song) is still the guitar: never the singer instead.
        assert pipeline.choose_stem(stems(guitar=0.1, **band), asked) == ("guitar", [])
        # Only bleed left (about -50 dB): say so, and point to Vocals.
        with pytest.raises(TranscriptionError) as e:
            pipeline.choose_stem(stems(guitar=0.005, **band), asked)
        assert e.value.code == "no_guitar" and "Vocals" in e.value.message
    assert pipeline.choose_stem(six, "vocals") == ("vocals", [])
    four = stems(vocals=1.0, other=0.5, bass=1.0, drums=1.0)
    assert pipeline.choose_stem(four, "guitar") == ("other", [pipeline.NO_GUITAR_STEM_WARNING])
    assert pipeline.choose_stem(four, "auto")[0] == "other"
    sep = pipeline.from_stems(six, "guitar")
    assert sep.stem == "guitar" and set(sep.others) == {"vocals", "other", "piano", "bass"}


def test_without_demucs_only_the_singer_is_taken_out_and_the_answer_says_so():
    y = song(with_band=True)
    for stem in ("auto", "guitar", "other"):
        sep = pipeline.separate(y, stem)
        assert (sep.method, sep.stem) == ("openunmix", "instrumental"), stem
        assert sep.warnings == [pipeline.VOCALS_ONLY_WARNING] and sep.others == {}
        assert sep.audio.dtype == np.float32 and len(sep.audio) == len(y)
    # The band has no singer, so nearly all of it stays.
    assert 0.5 < float(np.sqrt(np.mean(sep.audio ** 2)) / np.sqrt(np.mean(y ** 2))) < 1.2
    # Asked for the singer: without Demucs there is no vocal stem, so the mix goes in as it is.
    sep = pipeline.separate(y, "vocals")
    assert (sep.method, sep.stem) == ("none", "mix") and sep.warnings == [pipeline.NO_DEMUCS_WARNING]


def test_without_demucs_or_open_unmix_the_whole_mix_is_used_and_the_answer_says_so(monkeypatch, tmp_path):
    # Harmonic/percussive separation was used here before; on real recordings it did worse than
    # no separation (eval/separation), so the mix goes in as it is.
    monkeypatch.setenv("FWORD_OPENUNMIX_WEIGHTS", str(tmp_path / "missing.bin"))
    y = song(with_band=True)
    sep = pipeline.separate(y, "guitar")
    assert (sep.method, sep.stem) == ("none", "mix") and sep.warnings == [pipeline.NO_DEMUCS_WARNING]
    assert sep.audio is y


def test_open_unmix_failure_falls_back_to_the_mix(monkeypatch):
    def broken(x):
        raise RuntimeError("no memory")
    monkeypatch.setattr(pipeline.openunmix, "remove_vocals", broken)
    y = song(with_band=True)
    sep = pipeline.separate(y, "guitar")
    assert (sep.method, sep.stem) == ("none", "mix") and sep.audio is y


def test_line_empty():
    assert pipeline.select_line([], [], np.zeros((10, 88), np.float32), pipeline.FULL_BAND) == []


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
    assert result["separation"] == "openunmix" and result["stem"] == "instrumental"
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
    # The synthetic melody is a plucked-string model, not a recorded guitar, and Demucs (trained on
    # real recordings) has filed it under "piano" before. Print where it went. Whatever it does,
    # guitar mode must answer from the guitar stem or say there is no guitar: before this check,
    # "auto" moved to the piano stem without telling anyone.
    for strums in (False, True):
        y = song(with_band=True, strums=strums)
        stems = pipeline._separate_demucs(y)
        mix = pipeline._rms(sum(stems.values()))
        for name, audio in sorted(stems.items()):
            try:
                notes = pipeline.transcribe_separation(pipeline.Separation(audio, "demucs", name, [], {}))["notes"]
            except pipeline.TranscriptionError:
                notes = []
            level = pipeline._db(pipeline._rms(audio) / mix)
            print(f"demucs strums={strums} stem={name} level={level:.1f} dB recall={recall(notes):.2f}")
    data = encode(song(with_band=True), "WAV")
    for stem in ("auto", "guitar"):
        try:
            result = pipeline.transcribe(data, stem=stem)
        except pipeline.TranscriptionError as e:
            print(f"demucs {stem}: {e.code}: {e.message}")
            assert e.code == "no_guitar" and "Vocals" in e.message
            continue
        assert result["separation"] == "demucs" and result["stem"] == "guitar"
        print(f"demucs {stem} stem guitar recall {recall(result['notes']):.2f}")
