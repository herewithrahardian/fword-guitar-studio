# basic-pitch weights and test fixture

F WORD runs Spotify's **basic-pitch** note-transcription network (ICASSP 2022 model,
Apache-2.0) on the phone, in plain Swift (`Packages/FWordCore/.../Transcription/BasicPitch.swift`)
and plain Kotlin (`android/core/.../BasicPitch.kt`). No ML runtime is used: both apps read the
weights from `Packages/FWordCore/Sources/FWordCore/Resources/basic-pitch-nmp.bin`.

These scripts made that file and the shared test fixture
(`Packages/FWordCore/Tests/FWordCoreTests/BasicPitchFixture.swift`):

- `ref.py` — a numpy reference of the network that reads `nmp.onnx` and mirrors its graph
  operation by operation. Run on its own, it compares itself with onnxruntime
  (largest difference ~2·10⁻⁵ on noise; up to ~7·10⁻⁴ on a pure tone, where float32
  cancellation in near-silent CQT bins differs between any two implementations).
- `export.py` — writes the weights (`FWBP` format: magic, version, then named float32 arrays
  with their shapes) and the fixture: a Karplus-Strong test signal built in exact float32
  arithmetic, samples of the three output matrices, and the notes that basic-pitch's own
  `output_to_notes_polyphonic` decodes from them.

To regenerate (needs `numpy`, `scipy`, `onnx`, `onnxruntime` and the basic-pitch 0.4.0 sdist
from PyPI, which contains `saved_models/icassp_2022/nmp.onnx`):

```
python -I tools/basic-pitch/export.py <sdist>/basic_pitch/saved_models/icassp_2022/nmp.onnx \
    <sdist>/basic_pitch \
    Packages/FWordCore/Sources/FWordCore/Resources/basic-pitch-nmp.bin \
    Packages/FWordCore/Tests/FWordCoreTests/BasicPitchFixture.swift
```

Checksums: `nmp.onnx` (basic-pitch 0.4.0) sha256 `2c3c1d14…`, `basic-pitch-nmp.bin`
sha256 `8b604b4d…`.

One deliberate difference from basic-pitch 0.4.0: its windows advance by 36,164 samples
while each keeps 142 frames (36,352 samples), so its frame times drift by 188 samples per
window and are corrected afterwards with an approximate offset. F WORD advances by exactly
142 frames, so frame `n` is always at `n` × 256 samples.
