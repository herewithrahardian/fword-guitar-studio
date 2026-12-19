"""Scores F WORD transcriptions of GuitarSet solo takes against the players' annotation.

Reads, from a folder made by prepare.py:
  manifest.json      reference notes (with the string each was played on)
  swift-out.json     from the Swift test GuitarSetEvalTests (on-device notes, mapped to strings)
  server-notes.json  optional, from server_notes.py (the server's raw basic-pitch events)

Metrics (mir_eval, the usual MIREX note-transcription rules):
  note P/R/F1   a note is found when its pitch is right (within 50 cents) and its onset is
                within 50 ms of a reference note's; offsets are ignored
  chroma F1     the same, but an octave error counts as found
  onset F1      onsets only, pitch ignored
  string acc.   of the notes found, the share given the same string (so the same fret) as the
                player used
  TAB F1        a note counts only if pitch, onset and string are all right

The reference is the "top line" (one note per onset, the highest of a double stop or chord),
since F WORD writes one note at a time; recall against every note is shown as well.
"oracle" is the reference top line itself put through the fretboard mapper: it measures the
string choice alone, with perfect notes.

Usage: python -I score.py --data OUTDIR [--split dev|test|all] [--json results.json]
"""
import argparse
import json
import os
from collections import defaultdict

import numpy as np
import mir_eval

ONSET_TOLERANCE = 0.05
STYLES = ["BN", "Funk", "Jazz", "Rock", "SS"]
STYLE_NAMES = {"BN": "Bossa Nova", "Funk": "Funk", "Jazz": "Jazz", "Rock": "Rock", "SS": "Singer-Songwriter"}
LABELS = {
    "device": "HP: basic-pitch + MelodyLineSelector",
    "classic": "HP: detektor lama (YIN)",
    "server": "Server (mode full band): basic-pitch + pemilih garis aplikasi, stem mix",
    "oracle": "Oracle: nada referensi -> FretboardMapper",
    "deviceAll": "HP: semua nada basic-pitch (sebelum pilih garis)",
    "serverEvents": "Server: semua nada basic-pitch (sebelum pilih garis)",
}


def arrays(notes):
    if not notes:
        return np.zeros((0, 2)), np.zeros(0)
    iv = np.array([[n["onset"], max(n["offset"], n["onset"] + 0.01)] for n in notes], dtype=float)
    hz = np.array([mir_eval.util.midi_to_hz(n["pitch"]) for n in notes], dtype=float)
    return iv, hz


def chroma(notes):
    return [dict(n, pitch=60 + n["pitch"] % 12) for n in notes]


def match(ref, est):
    ri, rp = arrays(ref)
    ei, ep = arrays(est)
    if len(ref) == 0 or len(est) == 0:
        return []
    return mir_eval.transcription.match_notes(ri, rp, ei, ep, onset_tolerance=ONSET_TOLERANCE,
                                              pitch_tolerance=50.0, offset_ratio=None)


class Tally:
    def __init__(self):
        self.c = defaultdict(float)
        self.strings = True

    def add(self, ref, est, ref_all=None, with_strings=True):
        c = self.c
        self.strings = with_strings
        pairs = match(ref, est)
        c["ref"] += len(ref)
        c["est"] += len(est)
        c["hit"] += len(pairs)
        c["chroma_hit"] += len(match(chroma(ref), chroma(est)))
        if ref and est:
            ro = np.array([n["onset"] for n in ref])
            eo = np.array([n["onset"] for n in est])
            c["onset_hit"] += len(mir_eval.util.match_events(ro, eo, ONSET_TOLERANCE))
        if ref_all is not None:
            c["ref_all"] += len(ref_all)
            c["hit_all"] += len(match(ref_all, est))
        low = [i for i, n in enumerate(ref) if n["pitch"] < 52]
        c["ref_low"] += len(low)
        c["hit_low"] += sum(1 for i, _ in pairs if ref[i]["pitch"] < 52)
        if with_strings:
            same = sum(1 for i, j in pairs if est[j].get("string") == ref[i]["string"])
            c["tab_hit"] += same
        return pairs

    @staticmethod
    def prf(hit, ref, est):
        p = hit / est if est else 0.0
        r = hit / ref if ref else 0.0
        f = 2 * p * r / (p + r) if p + r else 0.0
        return p, r, f

    def summary(self):
        c = self.c
        p, r, f = self.prf(c["hit"], c["ref"], c["est"])
        _, _, cf = self.prf(c["chroma_hit"], c["ref"], c["est"])
        _, _, of = self.prf(c["onset_hit"], c["ref"], c["est"])
        tp, tr, tf = self.prf(c["tab_hit"], c["ref"], c["est"])
        return {
            "notesRef": int(c["ref"]), "notesEst": int(c["est"]),
            "precision": p, "recall": r, "f1": f, "chromaF1": cf, "onsetF1": of,
            "recallAllNotes": c["hit_all"] / c["ref_all"] if c["ref_all"] else None,
            "recallBelowE3": c["hit_low"] / c["ref_low"] if c["ref_low"] else None,
            "stringAccuracy": c["tab_hit"] / c["hit"] if c["hit"] and self.strings else None,
            "tabPrecision": tp if self.strings else None, "tabRecall": tr if self.strings else None,
            "tabF1": tf if self.strings else None,
        }


def pct(x):
    return "–" if x is None else f"{100 * x:.1f}%"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", required=True)
    ap.add_argument("--split", default="all", choices=["all", "dev", "test"])
    ap.add_argument("--json", default="")
    ap.add_argument("--swift", default="swift-out.json", help="output of GuitarSetEvalTests (in --data)")
    args = ap.parse_args()
    with open(os.path.join(args.data, "manifest.json")) as f:
        manifest = json.load(f)
    with open(os.path.join(args.data, args.swift)) as f:
        swift = json.load(f)
    server_path = os.path.join(args.data, "server-notes.json")
    server = json.load(open(server_path)) if os.path.exists(server_path) else {}

    entries = [e for e in manifest if e["id"] in swift and (args.split == "all" or e["split"] == args.split)]
    variants = ["device", "server", "classic", "oracle", "deviceAll", "serverEvents"]
    total = {v: Tally() for v in variants}
    by_style = {v: defaultdict(Tally) for v in variants}
    minutes = 0.0
    for e in entries:
        minutes += e["duration"] / 60
        out = dict(swift[e["id"]])
        if e["id"] in server:
            out["serverEvents"] = [{"onset": s, "offset": t, "pitch": int(p)} for s, t, p, _ in server[e["id"]]["events"]]
        for v in variants:
            if v not in out:
                continue
            strings = v not in ("deviceAll", "serverEvents")
            total[v].add(e["topLine"], out[v], e["reference"], strings)
            by_style[v][e["style"]].add(e["topLine"], out[v], e["reference"], strings)

    results = {"split": args.split, "takes": len(entries), "minutes": round(minutes, 1),
               "variants": {v: total[v].summary() for v in variants if total[v].c["est"]},
               "byStyle": {v: {s: by_style[v][s].summary() for s in STYLES if by_style[v][s].c["ref"]}
                           for v in variants if total[v].c["est"]}}
    print(f"GuitarSet solo, split {args.split}: {len(entries)} takes, {minutes:.1f} min, "
          f"{int(total['oracle'].c['ref'])} notes in the top line")
    print()
    print("| Jalur | Nada (ref/hasil) | Presisi | Recall | F1 nada | F1 chroma | F1 onset | Recall semua nada | Recall < E3 | Senar benar | F1 TAB |")
    print("|---|---|---|---|---|---|---|---|---|---|---|")
    for v, s in results["variants"].items():
        print(f"| {LABELS[v]} | {s['notesRef']}/{s['notesEst']} | {pct(s['precision'])} | {pct(s['recall'])} | {pct(s['f1'])} | "
              f"{pct(s['chromaF1'])} | {pct(s['onsetF1'])} | {pct(s['recallAllNotes'])} | {pct(s['recallBelowE3'])} | "
              f"{pct(s['stringAccuracy'])} | {pct(s['tabF1'])} |")
    print()
    shown = [v for v in ("device", "server", "oracle") if v in results["byStyle"]]
    print("| Gaya | " + " | ".join(f"{LABELS[v].split(':')[0]} F1 nada | {LABELS[v].split(':')[0]} senar benar" for v in shown) + " |")
    print("|---|" + "---|---|" * len(shown))
    for s in STYLES:
        cells = []
        for v in shown:
            r = results["byStyle"][v].get(s)
            cells += [pct(r["f1"]), pct(r["stringAccuracy"])] if r else ["–", "–"]
        print(f"| {STYLE_NAMES[s]} | " + " | ".join(cells) + " |")
    if args.json:
        with open(args.json, "w") as f:
            json.dump(results, f, indent=1)


if __name__ == "__main__":
    main()
