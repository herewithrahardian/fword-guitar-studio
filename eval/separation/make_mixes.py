"""Builds band mixes with a known lead guitar line, from real recordings, to compare separators.

Lead guitar: GuitarSet solo takes (real playing with per-note annotation), test split only
(players 03-05), from a folder made by eval/guitarset/prepare.py.
Band: the 50 test tracks of MUSDB18's 7-second excerpts (Rafii et al., SiSEC 2018; CC BY 4.0,
https://zenodo.org/records/3270814): real vocals, drums, bass and "other" (guitars, keys, synths).

For each MUSDB track, the 7 s of a GuitarSet take with the most notes is mixed in at the vocals'
loudness (RMS), as a lead guitar usually sits in a mix. Two scenarios:
  vocal   lead + the singer only
  full    lead + the whole band (vocals, drums, bass, other)

The band and the guitar were not recorded together: the key and tempo do not match. That does
not matter for a separator, which has to tell a guitar from a voice or a keyboard either way, but
the mixes do not sound like songs.

Writes into --out: <scenario>/<k>.wav (44.1 kHz mono, 16 bit), lead/<k>.wav (the lead alone, for an
"oracle" separator) and manifest.json (reference notes of the lead, shifted to the mix).

Usage: python -I make_mixes.py --guitarset GS_DIR --musdb MUSDB18-7-WAV_DIR --out OUT [--limit N]
"""
import argparse
import glob
import json
import os
import wave

import numpy as np

RATE = 44100


def read_wav(path):
    with wave.open(path, "rb") as w:
        if w.getsampwidth() != 2:
            raise ValueError(f"{path}: expected 16-bit PCM")
        rate, channels = w.getframerate(), w.getnchannels()
        x = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(np.float64) / 32768.0
    if channels > 1:
        x = x.reshape(-1, channels).mean(axis=1)
    if rate != RATE:
        raise ValueError(f"{path}: expected {RATE} Hz, got {rate}")
    return x


def write_wav(path, x):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    pcm = np.clip(np.round(x * 32767), -32768, 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(pcm.tobytes())


def rms(x):
    return float(np.sqrt(np.mean(np.square(x)))) if len(x) else 0.0


def busiest_window(notes, length, duration):
    """Start time of the `length`-second window with the most note onsets."""
    best, best_count = 0.0, -1
    for n in notes:
        t0 = max(0.0, n["onset"] - 0.25)
        if t0 + length > duration:
            break
        count = sum(1 for m in notes if t0 <= m["onset"] < t0 + length - 0.1)
        if count > best_count:
            best, best_count = t0, count
    return best


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--guitarset", required=True)
    ap.add_argument("--musdb", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--limit", type=int, default=0)
    args = ap.parse_args()
    with open(os.path.join(args.guitarset, "manifest.json")) as f:
        takes = [e for e in json.load(f) if e["split"] == "test"]
    tracks = sorted(glob.glob(os.path.join(args.musdb, "test", "*", "mixture.wav")))
    if not tracks:
        raise SystemExit(f"no MUSDB test tracks under {args.musdb}/test")
    if args.limit:
        tracks = tracks[: args.limit]
    entries = []
    for k, mixture_path in enumerate(tracks):
        folder = os.path.dirname(mixture_path)
        stems = {s: read_wav(os.path.join(folder, f"{s}.wav")) for s in ("vocals", "drums", "bass", "other")}
        length = min(len(v) for v in stems.values())
        stems = {s: v[:length] for s, v in stems.items()}
        band = sum(stems.values())
        take = takes[(k * 7) % len(takes)]  # spread over players and styles
        guitar = read_wav(take["wav"])
        seconds = length / RATE
        t0 = busiest_window(take["topLine"], seconds, len(guitar) / RATE)
        lead = guitar[int(t0 * RATE): int(t0 * RATE) + length]
        lead = np.pad(lead, (0, length - len(lead)))
        target = rms(stems["vocals"]) if rms(stems["vocals"]) > 0.1 * rms(band) else 0.5 * rms(band)
        lead = lead * (target / max(rms(lead), 1e-9))
        reference = [dict(n, onset=round(n["onset"] - t0, 4), offset=round(min(n["offset"] - t0, seconds), 4))
                     for n in take["topLine"] if t0 <= n["onset"] < t0 + seconds - 0.1]
        name = f"{k:02d}"
        for scenario, accompaniment in (("vocal", stems["vocals"]), ("full", band)):
            mix = lead + accompaniment
            peak = float(np.max(np.abs(mix)))
            gain = 0.95 / peak if peak > 0.95 else 1.0
            write_wav(os.path.join(args.out, scenario, f"{name}.wav"), mix * gain)
            entries.append({
                "id": f"{scenario}/{name}", "scenario": scenario, "wav": f"{scenario}/{name}.wav", "lead": f"lead/{name}.wav",
                "track": os.path.basename(folder), "take": take["id"], "start": round(t0, 3), "seconds": round(seconds, 3),
                "reference": reference,
            })
        write_wav(os.path.join(args.out, "lead", f"{name}.wav"), lead / max(1.0, float(np.max(np.abs(lead))) / 0.95))
    with open(os.path.join(args.out, "manifest.json"), "w") as f:
        json.dump(entries, f, indent=1)
    notes = sum(len(e["reference"]) for e in entries) // 2
    print(f"{len(tracks)} band excerpts x 2 scenarios, {notes} lead notes per scenario -> {args.out}")


if __name__ == "__main__":
    main()
