"""Scores the lead line transcribed after each separator (notes-*.json from run_separation.py)
against the GuitarSet lead's annotation, with the same rules as eval/guitarset/score.py
(pitch within 50 cents, onset within 50 ms).

Precision says how much of the transcription is the lead guitar: 1 - precision is what leaked
in from the singer and the band (or was invented). Recall says how much of the lead was found.

Usage: python -I score.py --mixes DIR NOTES.json... [--markdown REPORT.md] [--json RESULTS.json]
"""
import argparse
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "guitarset"))

from score import Tally, pct  # noqa: E402  (eval/guitarset/score.py)

DESCRIPTIONS = {
    "none": "Tanpa pemisahan (stem mix)",
    "hpss": "HPSS (cadangan server tanpa Demucs)",
    "oracle": "Lead saja (batas atas)",
    "demucs6s": "Demucs htdemucs_6s, stem gitar (server sekarang)",
    "demucs4": "Demucs htdemucs 4 stem, stem other",
    "umx-vocals": "Open-Unmix umxhq, hanya model vokal (mix − vokal)",
    "umx4-other": "Open-Unmix umxhq 4 target, stem other",
    "bsroformer-vocals": "BS-RoFormer viperx 1297 (mix − vokal)",
    "melroformer-vocals": "Mel-RoFormer Kim (mix − vokal)",
    "bsroformer-sw": "BS-RoFormer SW",
    "bsroformer+demucs6s": "BS-RoFormer (buang vokal) → htdemucs_6s gitar",
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mixes", required=True)
    ap.add_argument("notes", nargs="+")
    ap.add_argument("--markdown", default="")
    ap.add_argument("--json", default="")
    args = ap.parse_args()
    with open(os.path.join(args.mixes, "manifest.json")) as f:
        manifest = {e["id"]: e for e in json.load(f)}
    runs = {}  # method -> run, the parts of a method split into shards merged
    for path in args.notes:
        with open(path) as f:
            part = json.load(f)
        run = runs.setdefault(part["method"], {"method": part["method"], "takes": {}, "stems": [], "weightsMB": 0.0,
                                               "separationSeconds": 0.0, "audioSeconds": 0.0})
        run["takes"].update(part["takes"])
        run["stems"] = sorted(set(run["stems"]) | set(part.get("stems", [])))
        run["weightsMB"] = max(run["weightsMB"], part.get("weightsMB") or 0.0)
        run["separationSeconds"] += part["separationSeconds"]
        run["audioSeconds"] += part["audioSeconds"]
    rows = []
    for run in runs.values():
        for scenario in ("vocal", "full"):
            tally = Tally()
            errors = {}
            for take_id, take in run["takes"].items():
                e = manifest[take_id]
                if e["scenario"] != scenario:
                    continue
                tally.add(e["reference"], take["line"], None, with_strings=False)
                if take.get("error"):
                    errors[take["error"]] = errors.get(take["error"], 0) + 1
                if take.get("nonFiniteOutput"):
                    errors["keluaran NaN"] = errors.get("keluaran NaN", 0) + 1
            if not tally.c["ref"]:
                continue
            s = tally.summary()
            rows.append({"method": run["method"], "scenario": scenario, **s, "errors": errors,
                         "speed": run["audioSeconds"] / run["separationSeconds"]
                         if run["separationSeconds"] and run["method"] not in ("none", "oracle") else None,
                         "stems": run.get("stems", []), "weightsMB": run.get("weightsMB")})
    lines = []
    for scenario, title in (("vocal", "Lead gitar + vokal asli"), ("full", "Lead gitar + band lengkap (vokal, drum, bass, other)")):
        part = sorted((r for r in rows if r["scenario"] == scenario), key=lambda r: -r["f1"])
        if not part:
            continue
        lines += [f"### {title}", "",
                  "| Pemisah | Presisi | Recall | F1 | F1 chroma | Bocor (1 − presisi) | Kecepatan pemisahan | Bobot model | Catatan |",
                  "|---|---|---|---|---|---|---|---|---|"]
        for r in part:
            note = ", ".join(f"{k}: {v}" for k, v in sorted(r["errors"].items()))
            speed = f"{r['speed']:.2g}× real time" if r["speed"] else "–"
            weights = f"{r['weightsMB']:.0f} MB" if r.get("weightsMB") else "–"
            lines.append(f"| {DESCRIPTIONS.get(r['method'], r['method'])} | {pct(r['precision'])} | {pct(r['recall'])} | "
                         f"**{pct(r['f1'])}** | {pct(r['chromaF1'])} | {pct(1 - r['precision'])} | {speed} | {weights} | {note} |")
        lines.append("")
    stems = {r["method"]: r["stems"] for r in rows if r["stems"]}
    if stems:
        lines += ["Stem yang dikeluarkan tiap model: " + "; ".join(f"{m}: {', '.join(s)}" for m, s in stems.items()), ""]
    text = "\n".join(lines)
    print(text)
    if args.markdown:
        with open(args.markdown, "w") as f:
            f.write(text + "\n")
    if args.json:
        with open(args.json, "w") as f:
            json.dump(rows, f, indent=1)


if __name__ == "__main__":
    main()
