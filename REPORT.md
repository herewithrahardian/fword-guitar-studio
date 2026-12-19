# Line selection on separated stems

- Old: 40ead51, new: e523a95b58487787d44eef4628be43568588da79
- Stems from: https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50521939825
- Run: https://github.com/herewithrahardian/fword-guitar-studio/actions/runs/50530062931

| Pemisah | Skenario | F1 pemilih lama | F1 pemilih baru | F1 baru tanpa penolakan bocoran | Presisi lama → baru |
|---|---|---|---|---|---|
| oracle | full | 86.9% | **87.7%** | 87.7% | 89.1% → 87.9% |
| bsroformer-sw | full | 65.2% | **70.2%** | 70.3% | 62.9% → 70.1% |
| bsroformer+demucs6s | full | 61.7% | **68.7%** | 68.7% | 59.5% → 68.5% |
| demucs6s | full | 60.1% | **67.2%** | 67.1% | 58.7% → 67.9% |
| bsroformer-vocals | full | 56.6% | **62.2%** | 62.2% | 54.8% → 66.7% |
| melroformer-vocals | full | 56.7% | **62.0%** | 62.0% | 55.4% → 67.3% |
| demucs4 | full | 55.9% | **61.6%** | 61.7% | 53.2% → 61.7% |
| umx-vocals | full | 49.0% | **55.8%** | 56.2% | 48.7% → 63.5% |
| none | full | 47.0% | **50.7%** | 50.7% | 45.2% → 55.3% |
| umx4-other | full | 43.6% | **48.3%** | 48.4% | 40.9% → 48.1% |
| hpss | full | 33.8% | **34.9%** | 34.9% | 35.1% → 37.9% |
| bsroformer+demucs6s | vocal | 86.7% | **87.8%** | 88.0% | 89.3% → 88.8% |
| bsroformer-sw | vocal | 86.2% | **87.8%** | 87.9% | 88.5% → 88.4% |
| oracle | vocal | 86.9% | **87.7%** | 87.7% | 89.1% → 87.9% |
| bsroformer-vocals | vocal | 86.2% | **87.7%** | 87.8% | 88.6% → 88.0% |
| melroformer-vocals | vocal | 86.1% | **87.1%** | 87.2% | 88.6% → 88.2% |
| demucs6s | vocal | 84.0% | **85.4%** | 85.2% | 86.8% → 87.2% |
| demucs4 | vocal | 82.7% | **85.2%** | 85.6% | 86.2% → 87.7% |
| umx-vocals | vocal | 73.1% | **75.7%** | 76.9% | 76.4% → 79.9% |
| umx4-other | vocal | 69.1% | **70.9%** | 72.3% | 76.2% → 78.0% |
| none | vocal | 58.2% | **60.2%** | 60.2% | 54.6% → 56.6% |
| hpss | vocal | 49.5% | **50.9%** | 50.9% | 49.4% → 49.9% |
