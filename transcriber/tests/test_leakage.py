"""Leakage benchmark for the server pipeline (step 2 of the transcription audit).

The test song (tests/leakage.py, shared with the apps) mixes a lead guitar with one other part at a
time. Each scenario is scored: lead notes found (recall) and which other part each wrong note came
from. The bounds live in LeakageFixture.swift next to the apps' bounds.

Three server paths:
- server-umx: no Demucs. Open-Unmix (the apps' model and weights) takes only the singer out.
- server-mix: no Demucs and no Open-Unmix weights. Nothing is separated, so the singer leaks in
  (the answer warns).
- server-stems: separated stems as a separator leaves them, built here with known bleed (vocals
  15 dB down in the guitar stem, and so on), to check bleed rejection without depending on how
  Demucs treats synthetic sounds. Demucs itself on real recordings is step 3 of the audit.
"""

import numpy as np
import pytest

import leakage as L
from fword_transcriber import pipeline

SCENARIOS = {
    "solo": ("lead",), "vocal": ("lead", "vocal"), "drums": ("lead", "drums"), "bass": ("lead", "bass"),
    "rhythm": ("lead", "rhythm"), "full": ("lead", "vocal", "drums", "bass", "rhythm"),
}


@pytest.fixture(autouse=True)
def no_demucs(monkeypatch):
    monkeypatch.setenv("FWORD_DISABLE_DEMUCS", "1")


def notes_of(result):
    return [(n["pitch"], n["onset"], n["offset"]) for n in result["notes"]]


def check(path, scores):
    bounds = L.bounds(path)
    assert bounds
    failed = []
    for scenario, metric, kind, value in bounds:
        v = scores[scenario].metric(metric)
        if (v < value) if kind == "min" else (v > value):
            failed.append(f"{scenario} {metric} = {v:.2f}, bound {kind} {value}")
    assert not failed, failed


def test_fixture_matches_the_apps():
    assert len(L.part_notes("lead")) == 15 and len(L.part_notes("vocal")) == 10
    assert L.levels() == {"vocal": 0.0, "bass": -3.0, "rhythm": -6.0, "drums": -3.0}
    y = L.render(("lead",))
    assert len(y) == int(12.5 * L.SR) and abs(float(np.max(np.abs(y))) - 0.9) < 1e-6


def test_server_without_demucs_takes_the_singer_out():
    scores = {}
    for name, parts in SCENARIOS.items():
        sep = pipeline.separate(L.render(parts), "guitar")
        assert (sep.method, sep.stem) == ("openunmix", "instrumental")
        assert sep.warnings == [pipeline.VOCALS_ONLY_WARNING]
        scores[name] = L.score(notes_of(pipeline.transcribe_separation(sep)), interferers=parts[1:])
        print(f"leakage server-umx {name:6} {scores[name].line()}")
    check("server-umx", scores)


def test_server_without_any_separation(monkeypatch, tmp_path):
    monkeypatch.setenv("FWORD_OPENUNMIX_WEIGHTS", str(tmp_path / "missing.bin"))
    scores = {}
    for name, parts in SCENARIOS.items():
        sep = pipeline.separate(L.render(parts), "guitar")
        assert (sep.method, sep.stem) == ("none", "mix") and sep.warnings == [pipeline.NO_DEMUCS_WARNING]
        scores[name] = L.score(notes_of(pipeline.transcribe_separation(sep)), interferers=parts[1:])
        print(f"leakage server-mix {name:6} {scores[name].line()}")
    check("server-mix", scores)


def part(name):
    """One part at its level in the song (see leakage.render)."""
    ref = float(np.sqrt(np.mean(L.render_part("lead") ** 2)))
    x = L.render_part(name)
    return (x * ref * 10 ** (L.levels().get(name, 0.0) / 20) / float(np.sqrt(np.mean(x ** 2)))).astype(np.float32)


def db(x):
    return 10 ** (x / 20)


def test_bleed_from_other_stems_is_rejected():
    p = {k: part(k) for k in ("lead", "vocal", "bass", "rhythm", "drums")}
    stems = {
        "guitar": p["lead"] + p["rhythm"] + db(-15) * p["vocal"] + db(-20) * p["bass"],
        "vocals": p["vocal"] + db(-18) * (p["lead"] + p["rhythm"]),
        "bass": p["bass"] + db(-20) * p["lead"],
        "drums": p["drums"],
        "piano": np.zeros_like(p["lead"]),
        "other": db(-25) * p["vocal"],
    }
    sep = pipeline.from_stems(stems, "guitar", method="test")
    assert sep.stem == "guitar" and set(sep.others) == {"vocals", "bass", "piano", "other"}
    with_rejection = pipeline.transcribe_separation(sep)
    sep.others = {}
    without = pipeline.transcribe_separation(sep)
    a, b = L.score(notes_of(with_rejection)), L.score(notes_of(without))
    print(f"leakage server-stems with rejection    {a.line()} (removed {with_rejection['bleedNotesRemoved']})")
    print(f"leakage server-stems without rejection {b.line()}")
    assert with_rejection["bleedNotesRemoved"] > 0
    assert a.leaked["vocal"] < b.leaked["vocal"], "rejection must take vocal ghosts out"
    assert a.recall >= b.recall - 0.05, "and keep the lead notes"
    check("server-stems", {"stems": a})


def test_rejection_keeps_notes_the_guitar_really_plays():
    """A guitar note in unison with the singer, a few dB quieter, is not bleed."""
    sr = L.SR
    t = np.arange(int(1.0 * sr)) / sr
    note = np.sin(2 * np.pi * 440 * t) * np.exp(-t * 2)
    guitar = np.concatenate([np.zeros(2000), note]).astype(np.float32)
    vocals = (guitar * db(4)).astype(np.float32)   # the singer 4 dB louder on the same note
    ghost = (guitar * db(-16)).astype(np.float32)  # only bleed: 16 dB under the singer
    events = [(2000 / sr, 2000 / sr + 0.9, 69, 0.8)]
    kept, dropped = pipeline.reject_bleed(events, guitar, {"vocals": vocals})
    assert kept == events and not dropped
    kept, dropped = pipeline.reject_bleed(events, ghost, {"vocals": vocals})
    assert dropped == events and not kept


@pytest.mark.skipif(not pipeline.demucs_available() and __import__("os").environ.get("FWORD_TEST_DEMUCS") != "1",
                    reason="Demucs not installed")
def test_demucs_on_the_test_song(monkeypatch):
    """Prints, does not judge: Demucs was trained on real recordings, so where it files a synthetic
    voice or plucked string says little about real songs (that is step 3 of the audit)."""
    monkeypatch.delenv("FWORD_DISABLE_DEMUCS", raising=False)
    assert pipeline.demucs_available()
    for name in ("vocal", "full"):
        parts = SCENARIOS[name]
        try:
            result = pipeline.transcribe_separation(pipeline.separate(L.render(parts), "guitar"))
            line = L.score(notes_of(result), interferers=parts[1:]).line() + f" (bleed removed {result['bleedNotesRemoved']})"
        except pipeline.TranscriptionError as e:
            line = f"{e.code}: {e.message}"
        print(f"leakage server-demucs {name:6} {line}")
