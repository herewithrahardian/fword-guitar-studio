"""Runs the F WORD server transcriber over the takes in a folder made by prepare.py.

Writes server-notes.json: for each take, the melody line the server returns ("line", exactly
what /transcribe sends to the app) and every note basic-pitch found before the line is chosen
("events": start, end, MIDI, amplitude), so the line selection can be judged on its own.

GuitarSet takes are a guitar alone, so the stem is "mix" (no separation), which is what the app
sends for a guitar recording. --stem guitar runs Demucs first, if it is installed.

Usage (from the transcriber folder, with its virtualenv):
  .venv/bin/python -I ../eval/guitarset/server_notes.py --data OUTDIR [--stem mix|guitar|auto]
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "transcriber"))

from fword_transcriber import pipeline  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", required=True)
    ap.add_argument("--stem", default="mix", choices=pipeline.STEMS)
    ap.add_argument("--out", default="server-notes.json")
    ap.add_argument("--limit", type=int, default=0)
    args = ap.parse_args()
    with open(os.path.join(args.data, "manifest.json")) as f:
        entries = json.load(f)
    if args.limit:
        entries = entries[: args.limit]
    result = {}
    started = time.time()
    audio_seconds = 0.0
    for k, entry in enumerate(entries):
        with open(entry["wav"], "rb") as f:
            y = pipeline.decode_audio(f.read())
        audio_seconds += len(y) / pipeline.SAMPLE_RATE
        sep = pipeline.separate(y, args.stem)
        take = {"separation": sep.method, "stem": sep.stem}
        try:
            take.update(pipeline.transcribe_separation(sep))
            take["line"] = take.pop("notes")
        except pipeline.TranscriptionError as e:
            take.update({"line": [], "error": e.code})
        note, onset, times = pipeline.basic_pitch(sep.audio)
        take["events"] = [[*pipeline._seconds(n, times), n.pitch, n.amplitude] for n in pipeline.decode_notes(note, onset)]
        result[entry["id"]] = take
        if (k + 1) % 20 == 0:
            print(f"server: {k + 1}/{len(entries)} takes", flush=True)
    with open(os.path.join(args.data, args.out), "w") as f:
        json.dump(result, f)
    spent = time.time() - started
    print(f"server ({args.stem}): {len(entries)} takes, {audio_seconds / 60:.1f} min of audio in {spent:.0f} s "
          f"({audio_seconds / spent:.1f}x real time, basic-pitch run twice per take)")


if __name__ == "__main__":
    main()
