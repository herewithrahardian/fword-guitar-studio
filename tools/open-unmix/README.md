# Open-Unmix weights and test fixture

For a full-band recording, F WORD first takes the singer out on the phone with **Open-Unmix**
(Inria, MIT; Stöter, Uhlich, Liutkus and Mitsufuji, "Open-Unmix – A Reference Implementation for
Music Source Separation", JOSS 2019): the `umxhq` vocals model, with everything that is not the
singer as a second source, as `openunmix.umxhq(targets=["vocals"], residual=True)` does. It runs in
plain Swift (`Packages/FWordCore/.../Transcription/OpenUnmix.swift`) and plain Kotlin
(`android/core/.../OpenUnmix.kt`), with no ML runtime. Both apps read
`Packages/FWordCore/Sources/FWordCore/Resources/openunmix-vocals.bin` (16.3 MB). The server
without Demucs uses the same file with the numpy reference below.

Why this model: on the separation benchmark (`eval/separation`, real lead guitar from GuitarSet
mixed with real MUSDB18 singers and bands), it raised the F1 of the on-device lead line from 60%
to 77% with a singer, and from 50% to 56% with a whole band. Its weights are MIT (Zenodo record
[3370489](https://zenodo.org/records/3370489)) and 36 MB in float32 (16 MB here). The newer `umxl`
was not considered: its weights are CC BY-NC-SA. The larger separators of the benchmark (Demucs,
RoFormers) stay on the server; see the comparison in `docs/TEST_REPORT.md`.

- `read_pth.py`: reads the published `vocals-b62c91ce.pth` (a legacy torch pickle) without torch.
  Its unpickler only accepts tensors and an `OrderedDict`.
- `transcriber/fword_transcriber/openunmix.py` (in the server package, which also uses it when
  Demucs is not installed): the numpy reference that the Swift and Kotlin code follow step by step: STFT,
  network, one EM step of multichannel Wiener filtering, inverse STFT. Both channels hold the same
  mono recording, so every estimate is the mixture's phase times a real amplitude. The Wiener step
  therefore reduces to one real gain per time-frequency bin. On a benchmark mix it matches a full
  port of openunmix 1.3.0's own steps to 3·10⁻¹³ (float64). Its note counts on the 100 benchmark
  mixes match torch's in CI: 80 equal, the others within 1–2 notes.
- `export.py`: checks the file's sha256, then writes the `FWUM` weights file. The format is a
  magic, a version, then named arrays: type (0 float32, 1 float16), shape and values. The large
  matrices are float16, which gave the same F1 as float32 on the benchmark. The batch norms are
  folded into the layers before them, and fc1's two channel halves are summed. It also writes the
  shared test fixture (`Packages/FWordCore/Tests/FWordCoreTests/OpenUnmixFixture.swift`): a
  Karplus-Strong signal at 44.1 kHz built in exact float32 arithmetic, samples of the singer's
  magnitude and of the Wiener gain, and samples of the output.

To regenerate (needs `numpy`; the weights file is
`https://zenodo.org/records/3370489/files/vocals-b62c91ce.pth`):

```
python -I tools/open-unmix/export.py vocals-b62c91ce.pth \
    Packages/FWordCore/Sources/FWordCore/Resources/openunmix-vocals.bin \
    Packages/FWordCore/Tests/FWordCoreTests/OpenUnmixFixture.swift
```

Checksums: `vocals-b62c91ce.pth` sha256 `b62c91ce…9d083`, `openunmix-vocals.bin` sha256
`85c5cc81…cdf79` (the export is deterministic).

What it does not do: only the singer is removed. Drums, bass, keyboards and rhythm guitar stay in
the audio (the line selection then deals with them as before). The 4-target model's "other" stem
(drums, bass and vocals all removed) was measured too (`umx4-other`): 70.9% with a singer, but
48.3% with a whole band, below the 51.0% of no separation at all, from four networks (143 MB).
