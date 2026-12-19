# Separation benchmark

- Commit: 40ead51ecb0067f3453e10cd86a1b1b7d2b1da3e
- Run: https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50506732672
- Date: 2026-12-19T16:12:38Z
- Runner: ubuntu-24.04, 4 CPU, no GPU

### Lead gitar + vokal asli

| Pemisah | Presisi | Recall | F1 | F1 chroma | Bocor (1 − presisi) | Kecepatan pemisahan | Bobot model | Catatan |
|---|---|---|---|---|---|---|---|---|
| Lead saja (batas atas) | 88.9% | 85.7% | **87.3%** | 87.3% | 11.1% | – | – |  |
| BS-RoFormer (buang vokal) → htdemucs_6s gitar | 90.4% | 83.9% | **87.0%** | 87.0% | 9.6% | 0.0× real time | 694 MB |  |
| BS-RoFormer viperx 1297 (mix − vokal) | 90.4% | 83.9% | **87.0%** | 87.0% | 9.6% | 0.0× real time | 639 MB |  |
| Mel-RoFormer Kim (mix − vokal) | 88.7% | 83.9% | **86.2%** | 86.2% | 11.3% | 0.3× real time | 913 MB |  |
| Demucs htdemucs_6s, stem gitar (server sekarang) | 88.5% | 82.1% | **85.2%** | 87.0% | 11.5% | 1.2× real time | 55 MB |  |
| BS-RoFormer SW | 88.5% | 82.1% | **85.2%** | 85.2% | 11.5% | 0.3× real time | 699 MB |  |
| Demucs htdemucs 4 stem, stem other | 81.8% | 80.4% | **81.1%** | 82.9% | 18.2% | 1.1× real time | 84 MB |  |
| Open-Unmix umxhq, hanya model vokal (mix − vokal) | 79.6% | 76.8% | **78.2%** | 80.0% | 20.4% | 35.0× real time | 36 MB |  |
| Open-Unmix umxhq 4 target, stem other | 77.1% | 66.1% | **71.2%** | 76.9% | 22.9% | 4.3× real time | 143 MB |  |
| Tanpa pemisahan (stem mix) | 46.4% | 57.1% | **51.2%** | 51.2% | 53.6% | – | – |  |
| HPSS (cadangan server tanpa Demucs) | 40.6% | 46.4% | **43.3%** | 43.3% | 59.4% | 10.0× real time | – |  |

### Lead gitar + band lengkap (vokal, drum, bass, other)

| Pemisah | Presisi | Recall | F1 | F1 chroma | Bocor (1 − presisi) | Kecepatan pemisahan | Bobot model | Catatan |
|---|---|---|---|---|---|---|---|---|
| Lead saja (batas atas) | 88.9% | 85.7% | **87.3%** | 87.3% | 11.1% | – | – |  |
| BS-RoFormer (buang vokal) → htdemucs_6s gitar | 89.8% | 78.6% | **83.8%** | 83.8% | 10.2% | 0.0× real time | 694 MB |  |
| Demucs htdemucs_6s, stem gitar (server sekarang) | 91.5% | 76.8% | **83.5%** | 85.4% | 8.5% | 1.2× real time | 55 MB |  |
| BS-RoFormer SW | 79.6% | 76.8% | **78.2%** | 78.2% | 20.4% | 0.3× real time | 699 MB |  |
| Demucs htdemucs 4 stem, stem other | 73.7% | 75.0% | **74.3%** | 76.1% | 26.3% | 1.1× real time | 84 MB |  |
| Mel-RoFormer Kim (mix − vokal) | 75.5% | 71.4% | **73.4%** | 77.1% | 24.5% | 0.3× real time | 913 MB |  |
| BS-RoFormer viperx 1297 (mix − vokal) | 68.4% | 69.6% | **69.0%** | 72.6% | 31.6% | 0.0× real time | 639 MB |  |
| Open-Unmix umxhq, hanya model vokal (mix − vokal) | 67.9% | 64.3% | **66.1%** | 67.9% | 32.1% | 35.0× real time | 36 MB |  |
| Tanpa pemisahan (stem mix) | 53.2% | 58.9% | **55.9%** | 55.9% | 46.8% | – | – |  |
| Open-Unmix umxhq 4 target, stem other | 49.2% | 51.8% | **50.4%** | 53.9% | 50.8% | 4.3× real time | 143 MB |  |
| HPSS (cadangan server tanpa Demucs) | 33.3% | 35.7% | **34.5%** | 34.5% | 66.7% | 10.0× real time | – |  |

Stem yang dikeluarkan tiap model: bsroformer+demucs6s: instrumental, vocals; demucs6s: bass, drums, guitar, other, piano, vocals; demucs4: bass, drums, other, vocals; umx-vocals: residual, vocals; umx4-other: bass, drums, other, vocals; bsroformer-vocals: instrumental, vocals; melroformer-vocals: other, vocals; bsroformer-sw: bass, drums, guitar, other, piano, vocals


## Jobs without a result
