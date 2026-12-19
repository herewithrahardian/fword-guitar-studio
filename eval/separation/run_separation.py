"""Separates the mixes from make_mixes.py with one method, then transcribes the lead stem with the
F WORD server's own note detection (basic-pitch, bleed rejection, melody line), so the only thing
that changes between methods is the separation.

Methods:
  none                 the mix itself (what the server does with stem=mix)
  hpss                 harmonic/percussive split: the server's fallback without Demucs
  oracle               the lead recording alone: the best any separator could do
  demucs6s             Demucs htdemucs_6s, guitar stem, bleed rejection (the server today)
  demucs4              Demucs htdemucs (4 stems): no guitar stem, so "other"
  umx-vocals           Open-Unmix umxhq, vocals model only (~35 MB): mix minus the singer
  umx4-other           Open-Unmix umxhq, all four targets: "other" stem
  bsroformer-vocals    BS-RoFormer (viperx, 12.97 dB): mix minus the singer
  melroformer-vocals   Mel-band RoFormer (Kimberley Jensen): mix minus the singer
  bsroformer-sw        BS-RoFormer SW (jarredou): its guitar stem if it has one
  bsroformer+demucs6s  BS-RoFormer removes the singer, then htdemucs_6s takes the guitar

Each method needs its own packages: demucs (transcriber/install.sh --with-demucs), openunmix,
audio-separator. Model weights are downloaded on first use.

With --save-stems DIR the separated audio is kept as well (16-bit FLAC at the server's 22,050 Hz:
DIR/<scenario>_<nn>/lead.flac, plus one other-<stem>.flac per stem used for bleed rejection), so
note detection and line selection can be compared later on exactly the same separated audio.

Slow separators can be split over several jobs with --shard I/N (score.py merges the parts).

Usage: python -I run_separation.py --mixes DIR --method NAME [--out notes-NAME.json] [--save-stems DIR] [--shard I/N]
"""
import argparse
import glob
import json
import os
import sys
import tempfile
import time

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "transcriber"))

from fword_transcriber import pipeline  # noqa: E402

AUDIO_SEPARATOR_MODELS = {
    "bsroformer-vocals": "model_bs_roformer_ep_317_sdr_12.9755.ckpt",
    "melroformer-vocals": "vocals_mel_band_roformer.ckpt",
    "bsroformer-sw": "BS-Roformer-SW.ckpt",
    "bsroformer+demucs6s": "model_bs_roformer_ep_317_sdr_12.9755.ckpt",
}
METHODS = ["none", "hpss", "oracle", "demucs6s", "demucs4", "umx-vocals", "umx4-other", *AUDIO_SEPARATOR_MODELS]


# Set when a separator's output held NaN or infinity (Open-Unmix does where the input is digital
# silence): those samples become silence, and the take is marked in the result.
NONFINITE = []


def to_server_rate(y, rate):
    import librosa
    y = np.asarray(y, dtype=np.float32)
    if not np.isfinite(y).all():
        NONFINITE.append(True)
        y = np.nan_to_num(y, nan=0.0, posinf=0.0, neginf=0.0)
    if y.ndim > 1:
        y = y.mean(axis=0)
    return librosa.resample(y, orig_sr=rate, target_sr=pipeline.SAMPLE_RATE) if rate != pipeline.SAMPLE_RATE else y


def demucs_stems(y, model):
    os.environ["FWORD_DEMUCS_MODEL"] = model
    return pipeline._separate_demucs(y)


class AudioSeparator:
    """python-audio-separator: writes one WAV per stem; stem names come from the file names."""

    def __init__(self, model_file):
        from audio_separator.separator import Separator
        self.out = tempfile.mkdtemp(prefix="sep-")
        self.sep = Separator(output_dir=self.out, output_format="WAV", model_file_dir=os.path.expanduser("~/.cache/audio-separator"))
        self.sep.load_model(model_filename=model_file)

    def __call__(self, path):
        import soundfile as sf
        files = self.sep.separate(path)
        stems = {}
        for f in files:
            full = f if os.path.isabs(f) else os.path.join(self.out, f)
            name = os.path.basename(full).split("_(", 1)[1].split(")", 1)[0].lower()
            x, rate = sf.read(full, dtype="float32", always_2d=True)
            stems[name] = to_server_rate(x.T, rate)
            os.unlink(full)
        return stems


def without_singer(stems, method):
    """Lead audio when a model only removes the singer: the accompaniment, with the singer's
    stem kept to reject notes that leaked from it."""
    rest = stems.get("instrumental", stems.get("other", stems.get("no_vocals")))
    if rest is None:
        raise RuntimeError(f"{method}: no instrumental stem in {sorted(stems)}")
    others = {"vocals": stems["vocals"]} if "vocals" in stems else {}
    return pipeline.Separation(rest, method, "instrumental", [], others)


def separate(m, y, path, e, mixes, umx, separator, stems_seen):
    """The lead's audio (a pipeline.Separation) for one mix with method `m`."""
    if m == "none":
        return pipeline.Separation(y, "none", "mix", [], {})
    elif m == "hpss":
        import librosa
        return pipeline.Separation(librosa.effects.harmonic(y, margin=3.0).astype(np.float32), "hpss", "harmonic", [], {})
    elif m == "oracle":
        with open(os.path.join(mixes, e["lead"]), "rb") as f:
            return pipeline.Separation(pipeline.decode_audio(f.read()), "oracle", "lead", [], {})
    elif m in ("demucs6s", "demucs4"):
        stems = demucs_stems(y, "htdemucs_6s" if m == "demucs6s" else "htdemucs")
        stems_seen |= set(stems)
        return pipeline.from_stems(stems, "guitar", method=m)
    elif umx is not None:
        import torch
        import soundfile as sf
        x, rate = sf.read(path, dtype="float32", always_2d=True)
        audio = torch.tensor(np.repeat(x.T, 2, axis=0) if x.shape[1] == 1 else x.T)[None]
        with torch.no_grad():
            est = umx.to_dict(umx(audio))
        stems = {name: to_server_rate(v[0].numpy(), rate) for name, v in est.items()}
        stems_seen |= set(stems)
        if m == "umx-vocals":
            stems["instrumental"] = stems.pop("residual")
            return without_singer(stems, m)
        else:
            return pipeline.Separation(stems["other"], m, "other", [], {s: stems[s] for s in ("vocals", "bass")})
    else:
        stems = separator(path)
        stems_seen |= set(stems)
        if m == "bsroformer+demucs6s":
            inner = demucs_stems(stems.get("instrumental", stems.get("other")), "htdemucs_6s")
            inner["roformer_vocals"] = stems["vocals"]
            used, warnings = pipeline.choose_stem(inner, "guitar")
            others = {s: v for s, v in inner.items() if s != used and (s in pipeline.PITCHED_STEMS or s == "roformer_vocals")}
            return pipeline.Separation(inner[used], m, used, warnings, others)
        elif "guitar" in stems:
            return pipeline.from_stems(stems, "guitar", method=m)
        else:
            return without_singer(stems, m)


def save_stems(root, take_id, sep):
    import soundfile as sf
    d = os.path.join(root, take_id.replace("/", "_"))
    os.makedirs(d, exist_ok=True)
    sf.write(os.path.join(d, "lead.flac"), np.clip(sep.audio, -1, 1), pipeline.SAMPLE_RATE, subtype="PCM_16")
    for name, audio in sep.others.items():
        sf.write(os.path.join(d, f"other-{name}.flac"), np.clip(audio, -1, 1), pipeline.SAMPLE_RATE, subtype="PCM_16")
    with open(os.path.join(d, "stem.json"), "w") as f:
        json.dump({"stem": sep.stem, "method": sep.method, "warnings": list(sep.warnings)}, f)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--mixes", required=True)
    ap.add_argument("--method", required=True, choices=METHODS)
    ap.add_argument("--out", default="")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--save-stems", default="")
    ap.add_argument("--shard", default="0/1", help="I/N: only every N-th band excerpt, starting at the I-th")
    args = ap.parse_args()
    with open(os.path.join(args.mixes, "manifest.json")) as f:
        entries = json.load(f)
    keep = sorted({e["id"].split("/")[1] for e in entries})
    if args.limit:
        keep = keep[: args.limit]
    shard, shards = (int(x) for x in args.shard.split("/"))
    keep = set(keep[shard::shards])
    entries = [e for e in entries if e["id"].split("/")[1] in keep]
    m = args.method
    umx = None
    separator = None
    if m == "umx-vocals":
        import openunmix
        umx = openunmix.umxhq(targets=["vocals"], residual=True, device="cpu")
    elif m == "umx4-other":
        import openunmix
        umx = openunmix.umxhq(device="cpu")
    elif m in AUDIO_SEPARATOR_MODELS:
        separator = AudioSeparator(AUDIO_SEPARATOR_MODELS[m])

    result = {"method": m, "shard": args.shard, "takes": {}}
    sep_seconds = audio_seconds = 0.0
    stems_seen = set()
    for k, e in enumerate(entries):
        path = os.path.join(args.mixes, e["wav"])
        with open(path, "rb") as f:
            y = pipeline.decode_audio(f.read())
        audio_seconds += len(y) / pipeline.SAMPLE_RATE
        t = time.time()
        try:
            NONFINITE.clear()
            sep = separate(m, y, path, e, args.mixes, umx, separator, stems_seen)
        except pipeline.TranscriptionError as err:  # e.g. no_guitar: the guitar stem is (nearly) silent
            sep_seconds += time.time() - t
            result["takes"][e["id"]] = {"line": [], "error": err.code, "stem": None, "warnings": []}
            print(f"{m}: {k + 1}/{len(entries)} {e['id']} {err.code}", flush=True)
            continue
        sep_seconds += time.time() - t
        take = {"stem": sep.stem, "warnings": list(sep.warnings), "nonFiniteOutput": bool(NONFINITE)}
        if args.save_stems:
            save_stems(args.save_stems, e["id"], sep)
        try:
            out = pipeline.transcribe_separation(sep)
            take.update(line=out["notes"], bleedNotesRemoved=out["bleedNotesRemoved"])
        except pipeline.TranscriptionError as err:
            take.update(line=[], error=err.code)
        result["takes"][e["id"]] = take
        print(f"{m}: {k + 1}/{len(entries)} {e['id']} {len(take['line'])} notes {take.get('error', '')}", flush=True)
    result["stems"] = sorted(stems_seen)
    caches = [os.path.expanduser("~/.cache/torch/hub/checkpoints"), os.path.expanduser("~/.cache/audio-separator")]
    weights = [os.path.join(d, f) for d in caches if os.path.isdir(d) for f in os.listdir(d)]
    result["weightsMB"] = round(sum(os.path.getsize(f) for f in weights if os.path.isfile(f)) / 1e6, 1)
    result["weightFiles"] = sorted(os.path.basename(f) for f in weights)
    result["separationSeconds"] = round(sep_seconds, 1)
    result["audioSeconds"] = round(audio_seconds, 1)
    out_path = args.out or f"notes-{m.replace('+', '_')}.json"
    with open(out_path, "w") as f:
        json.dump(result, f)
    print(f"{m}: {len(entries)} mixes, separation {sep_seconds:.0f} s for {audio_seconds:.0f} s of audio -> {out_path}")


if __name__ == "__main__":
    main()
