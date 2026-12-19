"""Prepares GuitarSet solo takes for the F WORD transcription and TAB benchmark.

GuitarSet (Xi et al., ISMIR 2018; CC BY 4.0, https://zenodo.org/records/3371780) has 360 takes
of six guitarists, each annotated per string with a hexaphonic pickup. That per-string
annotation is what makes it useful here: every note comes with the string it was played on,
so the strings F WORD picks can be compared with the player's.

This script reads the JAMS annotations and the mono microphone recordings of the 180 solo
takes (melodic lines, which is what F WORD transcribes) and writes, into --out:

  manifest.json   one entry per take: id, player, style, tempo, key, split, audio file and the
                  reference notes (every note, and the "top line": one note per onset)
  <id>.f32        the recording as raw little-endian float32 at its own sample rate

Players 00-02 form the "dev" split (allowed for tuning), 03-05 the "test" split (only for
reporting), so improvements can be checked on takes they were not tuned on.

Usage:
  python -I prepare.py --annotations DIR_WITH_JAMS --audio DIR_WITH_MIC_WAVS --out OUTDIR
"""
import argparse
import glob
import json
import os
import wave

import numpy as np

# GuitarSet's string index 0 is the low E string; F WORD numbers strings 1 (high E) to 6 (low E).
OPEN_STRINGS = [40, 45, 50, 55, 59, 64]
ONSET_GROUP = 0.05  # notes starting within 50 ms are played together (a double stop or chord)


def reference_notes(jams_path):
    """Every annotated note: onset/offset (s), rounded MIDI pitch, string (1-6) and fret."""
    with open(jams_path) as f:
        jam = json.load(f)
    notes = []
    for ann in jam["annotations"]:
        if ann["namespace"] != "note_midi":
            continue
        index = int(ann["annotation_metadata"]["data_source"])
        for d in ann["data"]:
            pitch = int(round(d["value"]))
            notes.append({
                "onset": round(float(d["time"]), 4),
                "offset": round(float(d["time"]) + float(d["duration"]), 4),
                "pitch": pitch,
                "string": 6 - index,
                "fret": pitch - OPEN_STRINGS[index],
            })
    notes.sort(key=lambda n: (n["onset"], -n["pitch"]))
    meta = {"tempo": None, "key": None}
    for ann in jam["annotations"]:
        if ann["namespace"] == "tempo" and ann["data"]:
            meta["tempo"] = float(ann["data"][0]["value"])
        if ann["namespace"] == "key_mode" and ann["data"]:
            meta["key"] = ann["data"][0]["value"]
    return notes, meta, float(jam["file_metadata"]["duration"])


def top_line(notes):
    """One note per onset: of the notes starting within ONSET_GROUP of each other, the highest.
    This is the melody a single-line transcription can find."""
    out = []
    i = 0
    while i < len(notes):
        j = i
        while j + 1 < len(notes) and notes[j + 1]["onset"] - notes[i]["onset"] < ONSET_GROUP:
            j += 1
        out.append(max(notes[i:j + 1], key=lambda n: n["pitch"]))
        i = j + 1
    return out


def read_wav(path):
    with wave.open(path, "rb") as w:
        if w.getsampwidth() != 2:
            raise ValueError(f"{path}: expected 16-bit PCM")
        rate, channels = w.getframerate(), w.getnchannels()
        x = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(np.float32) / 32768.0
    if channels > 1:
        x = x.reshape(-1, channels).mean(axis=1)
    return x, rate


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--annotations", required=True)
    ap.add_argument("--audio", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--limit", type=int, default=0, help="only the first N takes (0 = all)")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    entries = []
    for jams_path in sorted(glob.glob(os.path.join(args.annotations, "*_solo.jams"))):
        take = os.path.basename(jams_path)[: -len(".jams")]
        wav = os.path.join(args.audio, f"{take}_mic.wav")
        if not os.path.exists(wav):
            raise SystemExit(f"missing recording {wav}")
        notes, meta, duration = reference_notes(jams_path)
        x, rate = read_wav(wav)
        x.astype("<f4").tofile(os.path.join(args.out, f"{take}.f32"))
        player, rest = take.split("_", 1)
        entries.append({
            "id": take,
            "player": player,
            "style": "".join(c for c in rest.split("-")[0] if c.isalpha()),
            "split": "dev" if player in ("00", "01", "02") else "test",
            "tempo": meta["tempo"],
            "key": meta["key"],
            "duration": round(duration, 3),
            "audio": f"{take}.f32",
            "wav": os.path.abspath(wav),
            "sampleRate": rate,
            "reference": notes,
            "topLine": top_line(notes),
        })
        if args.limit and len(entries) >= args.limit:
            break
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(entries, f)
    total = sum(len(e["reference"]) for e in entries)
    top = sum(len(e["topLine"]) for e in entries)
    minutes = sum(e["duration"] for e in entries) / 60
    print(f"{len(entries)} takes, {minutes:.1f} min, {total} notes ({top} in the top line) -> {args.out}")


if __name__ == "__main__":
    main()
