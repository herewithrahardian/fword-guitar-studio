"""Compares two versions of the server's note detection and line selection on the separated
stems that run_separation.py --save-stems kept, so both see exactly the same audio.

  new          this checkout's transcribe_separation (with bleed rejection)
  new-nobleed  the same without bleed rejection (what a separator without the other stems gives)
  old          transcribe_separation from another commit's pipeline.py (--old FILE)

Usage: python -I compare_lines.py --stems DIR --mixes DIR --old OLD_PIPELINE.py [--markdown OUT.md] [--json OUT.json]
DIR holds one folder per stems artifact, each with method.txt and <scenario>_<nn>/ folders.
"""
import argparse
import glob
import importlib.util
import json
import os
import sys
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "transcriber"))
sys.path.insert(0, os.path.join(HERE, "..", "guitarset"))

import soundfile as sf  # noqa: E402
from fword_transcriber import pipeline as new  # noqa: E402
from score import Tally, pct  # noqa: E402  (eval/guitarset/score.py)

old = None
VARIANTS = ("old", "new", "new-nobleed")


def load_old(path):
    spec = importlib.util.spec_from_file_location("old_pipeline", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules["old_pipeline"] = module  # dataclasses look their module up while it loads
    spec.loader.exec_module(module)
    return module


def line(module, audio, info, others):
    sep = module.Separation(audio, info["method"], info["stem"], [], others)
    try:
        return module.transcribe_separation(sep)["notes"]
    except module.TranscriptionError:
        return []


def take(folder):
    audio, _ = sf.read(os.path.join(folder, "lead.flac"), dtype="float32")
    others = {os.path.basename(f)[len("other-"):-len(".flac")]: sf.read(f, dtype="float32")[0]
              for f in glob.glob(os.path.join(folder, "other-*.flac"))}
    with open(os.path.join(folder, "stem.json")) as f:
        info = json.load(f)
    return os.path.basename(folder), {
        "old": line(old, audio, info, others),
        "new": line(new, audio, info, others),
        "new-nobleed": line(new, audio, info, {}),
    }


def init(old_path):
    global old
    old = load_old(old_path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--stems", required=True)
    ap.add_argument("--mixes", required=True)
    ap.add_argument("--old", required=True)
    ap.add_argument("--markdown", default="")
    ap.add_argument("--json", default="")
    ap.add_argument("--procs", type=int, default=os.cpu_count() or 2)
    args = ap.parse_args()
    with open(os.path.join(args.mixes, "manifest.json")) as f:
        manifest = {e["id"].replace("/", "_"): e for e in json.load(f)}
    folders = {}
    for d in sorted(glob.glob(os.path.join(args.stems, "*"))):
        if os.path.isfile(os.path.join(d, "method.txt")):
            method = open(os.path.join(d, "method.txt")).read().split()[0]
            folders.setdefault(method, []).extend(sorted(p for p in glob.glob(os.path.join(d, "*_*")) if os.path.isdir(p)))
    results = {}
    with Pool(args.procs, initializer=init, initargs=(args.old,)) as p:
        for method, dirs in folders.items():
            results[method] = dict(p.map(take, dirs))
            print(f"{method}: {len(dirs)} takes", flush=True)
    rows = []
    for method, takes in results.items():
        for scenario in ("vocal", "full"):
            row = {"method": method, "scenario": scenario}
            for v in VARIANTS:
                t = Tally()
                for take_id, lines in takes.items():
                    e = manifest[take_id]
                    if e["scenario"] == scenario:
                        t.add(e["reference"], lines[v], None, with_strings=False)
                row[v] = t.summary()
            rows.append(row)
    out = ["| Pemisah | Skenario | F1 pemilih lama | F1 pemilih baru | F1 baru tanpa penolakan bocoran | Presisi lama → baru |",
           "|---|---|---|---|---|---|"]
    for r in sorted(rows, key=lambda r: (r["scenario"], -r["new"]["f1"])):
        out.append(f"| {r['method']} | {r['scenario']} | {pct(r['old']['f1'])} | **{pct(r['new']['f1'])}** | "
                   f"{pct(r['new-nobleed']['f1'])} | {pct(r['old']['precision'])} → {pct(r['new']['precision'])} |")
    text = "\n".join(out)
    print(text)
    if args.markdown:
        with open(args.markdown, "w") as f:
            f.write(text + "\n")
    if args.json:
        with open(args.json, "w") as f:
            json.dump({"rows": rows, "lines": results}, f)


if __name__ == "__main__":
    main()
