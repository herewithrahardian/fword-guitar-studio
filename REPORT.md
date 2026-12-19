# Separation benchmark

- Commit: 0a44b75e3a7a9cf8872132e75fad0b1715ef6d13
- Run: https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50521939825
- Date: 2026-12-19T19:19:50Z
- Runner: ubuntu-24.04, 4 CPU, no GPU

### Lead gitar + vokal asli

| Pemisah | Presisi | Recall | F1 | F1 chroma | Bocor (1 − presisi) | Kecepatan pemisahan | Bobot model | Catatan |
|---|---|---|---|---|---|---|---|---|
| BS-RoFormer (buang vokal) → htdemucs_6s gitar | 88.9% | 86.9% | **87.9%** | 88.5% | 11.1% | 0.061× real time | 694 MB |  |
| Lead saja (batas atas) | 87.9% | 87.6% | **87.8%** | 87.9% | 12.1% | – | – |  |
| BS-RoFormer SW | 88.2% | 87.1% | **87.6%** | 88.3% | 11.8% | 0.18× real time | 699 MB |  |
| BS-RoFormer viperx 1297 (mix − vokal) | 87.9% | 87.3% | **87.6%** | 88.6% | 12.1% | 0.051× real time | 639 MB |  |
| Mel-RoFormer Kim (mix − vokal) | 88.0% | 86.1% | **87.1%** | 87.9% | 12.0% | 0.3× real time | 913 MB |  |
| Demucs htdemucs_6s, stem gitar (server sekarang) | 87.4% | 83.7% | **85.5%** | 86.2% | 12.6% | 2× real time | 55 MB |  |
| Demucs htdemucs 4 stem, stem other | 87.9% | 82.9% | **85.3%** | 86.0% | 12.1% | 1.3× real time | 84 MB |  |
| Open-Unmix umxhq, hanya model vokal (mix − vokal) | 79.9% | 71.7% | **75.6%** | 76.5% | 20.1% | 21× real time | 36 MB |  |
| Open-Unmix umxhq 4 target, stem other | 78.1% | 65.0% | **70.9%** | 72.6% | 21.9% | 4× real time | 143 MB | keluaran NaN: 1 |
| Tanpa pemisahan (stem mix) | 56.4% | 64.1% | **60.0%** | 60.7% | 43.6% | – | – |  |
| HPSS (cadangan server tanpa Demucs) | 49.9% | 51.7% | **50.8%** | 52.0% | 50.1% | 27× real time | – |  |

### Lead gitar + band lengkap (vokal, drum, bass, other)

| Pemisah | Presisi | Recall | F1 | F1 chroma | Bocor (1 − presisi) | Kecepatan pemisahan | Bobot model | Catatan |
|---|---|---|---|---|---|---|---|---|
| Lead saja (batas atas) | 87.9% | 87.6% | **87.8%** | 87.9% | 12.1% | – | – |  |
| BS-RoFormer SW | 69.9% | 70.2% | **70.1%** | 71.3% | 30.1% | 0.18× real time | 699 MB |  |
| BS-RoFormer (buang vokal) → htdemucs_6s gitar | 68.6% | 69.0% | **68.8%** | 70.3% | 31.4% | 0.061× real time | 694 MB |  |
| Demucs htdemucs_6s, stem gitar (server sekarang) | 67.5% | 66.6% | **67.1%** | 68.7% | 32.5% | 2× real time | 55 MB |  |
| Mel-RoFormer Kim (mix − vokal) | 67.4% | 57.4% | **62.0%** | 63.1% | 32.6% | 0.3× real time | 913 MB |  |
| BS-RoFormer viperx 1297 (mix − vokal) | 66.7% | 57.9% | **62.0%** | 62.9% | 33.3% | 0.051× real time | 639 MB |  |
| Demucs htdemucs 4 stem, stem other | 61.2% | 61.1% | **61.2%** | 62.8% | 38.8% | 1.3× real time | 84 MB |  |
| Open-Unmix umxhq, hanya model vokal (mix − vokal) | 63.0% | 49.8% | **55.6%** | 56.5% | 37.0% | 21× real time | 36 MB | keluaran NaN: 2 |
| Tanpa pemisahan (stem mix) | 55.6% | 47.1% | **51.0%** | 51.7% | 44.4% | – | – |  |
| Open-Unmix umxhq 4 target, stem other | 48.1% | 48.6% | **48.3%** | 49.9% | 51.9% | 4× real time | 143 MB |  |
| HPSS (cadangan server tanpa Demucs) | 37.9% | 32.2% | **34.8%** | 36.2% | 62.1% | 27× real time | – |  |

Stem yang dikeluarkan tiap model: bsroformer-vocals: instrumental, vocals; melroformer-vocals: other, vocals; bsroformer-sw: bass, drums, guitar, other, piano, vocals; bsroformer+demucs6s: instrumental, vocals; demucs6s: bass, drums, guitar, other, piano, vocals; demucs4: bass, drums, other, vocals; umx-vocals: residual, vocals; umx4-other: bass, drums, other, vocals


## Jobs without a result
