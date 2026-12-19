# Separation benchmark: Demucs and its alternatives, on real recordings

This benchmark answers audit step 3: which source separator gives F WORD the cleanest lead guitar to transcribe. The answer comes from measurement, not popularity.

## Data

Both datasets are CC BY 4.0 and neither is in this repository. The workflow downloads them from Zenodo.

- **Lead guitar:** [GuitarSet](https://zenodo.org/records/3371780) solo takes by players 03–05 (the test split of [eval/guitarset](../guitarset/README.md)). These are real playing, annotated note by note.
- **Band:** the 50 test tracks of the [MUSDB18 7-second excerpts](https://zenodo.org/records/3270814), with real vocals, drums, bass and "other" (guitars, keys, synths) stems.

For each band excerpt, the busiest 7 seconds of a lead take are mixed in at the singer's loudness. There are two scenarios:

- **vocal:** the lead plus the singer only.
- **full:** the lead plus the whole band.

The band and the guitar were not recorded together, so key and tempo do not match. A separator still has to tell a guitar from a voice or a keyboard, so the comparison holds, but the mixes do not sound like songs.

## What is compared

Every method's lead stem goes through the same F WORD server note detection (`transcribe_separation`: basic-pitch, bleed rejection against the method's other stems, melody line). The only thing that changes is the separation.

The separated audio of every method is kept as a workflow artifact (`stems-*`, 16-bit FLAC at 22,050 Hz, 7 days), so a change to note detection or line selection can be measured later on exactly the same stems without separating again.

| Method | What it is |
|---|---|
| `none` | the mix itself |
| `hpss` | harmonic/percussive split (the server's fallback without Demucs until it measured worse than `none` here) |
| `oracle` | the lead recording alone: the upper bound |
| `demucs6s` | Demucs `htdemucs_6s`, guitar stem (**the server today**) |
| `demucs4` | Demucs `htdemucs`, "other" stem |
| `umx-vocals` | Open-Unmix `umxhq`, vocals model only: mix minus the singer (a candidate for the phone) |
| `umx4-other` | Open-Unmix `umxhq`, four targets, "other" stem |
| `bsroformer-vocals` | BS-RoFormer by viperx (its author reports 12.97 dB vocals SDR): mix minus the singer |
| `melroformer-vocals` | Mel-band RoFormer (Kimberley Jensen): mix minus the singer |
| `bsroformer-sw` | BS-RoFormer SW (jarredou): its guitar stem, if it has one |
| `bsroformer+demucs6s` | BS-RoFormer removes the singer, then `htdemucs_6s` takes the guitar |

The report gives each method's speed on the CI runner (4 CPU cores, no GPU) and the size of the weights it downloaded. The two BS-RoFormer viperx methods take about 24 seconds per second of audio there, so each is split over 8 jobs (`--shard I/N`); `score.py` merges the parts.

Licences of the weights: Open-Unmix `umxhq` weights are published under MIT ([Zenodo 3370489](https://zenodo.org/records/3370489); `umxl` is CC BY-NC-SA, so it is not a candidate). Demucs is released under MIT and its README gives the pretrained weights no other licence. The RoFormer checkpoints come from community repositories with their own terms; they are measured here, not shipped.

Caveat: Demucs (with extra songs of its own) and Open-Unmix `umxhq` were trained on the MUSDB18 *training* set; these mixes use its *test* set. Community RoFormer models do not say what they were trained on. If they saw these tracks, they have an advantage.

## Running it

Run it from GitHub: Actions, then **Separation benchmark**, then Run workflow. Set `limit` (excerpts per scenario) and optionally `methods` (a JSON list).

The report goes to the `eval-results` branch (`REPORT.md`, plus the notes of every method).

To run it locally, with the packages each method needs:

```bash
transcriber/.venv/bin/python -I eval/separation/make_mixes.py --guitarset gs --musdb MUSDB18-7-WAV --out mixes
transcriber/.venv/bin/python -I eval/separation/run_separation.py --mixes mixes --method none --out notes-none.json
transcriber/.venv/bin/python -I eval/separation/score.py --mixes mixes notes-*.json
```
