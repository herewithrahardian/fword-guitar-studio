# GuitarSet: transcription and TAB accuracy on real guitar recordings

This benchmark measures how well F WORD transcribes real guitar playing and how often it puts the notes on the same string as the player.

**Dataset.** [GuitarSet](https://zenodo.org/records/3371780) (Q. Xi, R. Bittner, J. Pauwels, X. Ye, J. P. Bello, *GuitarSet: A Dataset for Guitar Transcription*, ISMIR 2018), licence CC BY 4.0.

- Six guitarists recorded 360 takes. Each take was annotated per string from a hexaphonic pickup, so every note comes with the string it was played on.
- F WORD uses the **180 solo takes** (91 minutes). These are single melodic lines, which is what F WORD writes. It uses the mono microphone recording of each take.
- The dataset is not in this repository. Download it yourself.

## Running it

```bash
# From the repository root. 1. Download from Zenodo annotation.zip (39 MB) and
#    audio_mono-mic.zip (657 MB), unzip them into ann/ and mic/, then:
transcriber/.venv/bin/python -I eval/guitarset/prepare.py --annotations ann --audio mic --out gs

# 2. Optional: the F WORD server's transcriber, so its notes are scored too.
transcriber/.venv/bin/python -I eval/guitarset/server_notes.py --data gs

# 3. The on-device engine (the Swift core the iPhone runs) and the fretboard mapper. It also maps
#    the server's notes to strings, as the app does, if step 2 was run.
(cd Packages/FWordCore && FWORD_GUITARSET=$PWD/../../gs swift test -c release -Xswiftc -enable-testing --filter GuitarSetEvalTests)

# Optional: the Android core's fretboard mapper on the same notes (writes kotlin-out.json).
(cd android && FWORD_GUITARSET=$PWD/../gs ./gradlew :core:test --tests app.fword.core.GuitarSetEvalTest)

# 4. Scores (mir_eval comes with the transcriber's requirements; --swift kotlin-out.json scores Android's mapper):
transcriber/.venv/bin/python -I eval/guitarset/score.py --data gs --split test
```

## Metrics

The metrics follow the usual MIREX note-transcription rules, via `mir_eval`.

- **Finding a note.** The pitch must be right (within 50 cents) and the onset within 50 ms. Offsets are ignored.
- **Reference.** Scores use the *top line*: one note per onset, the highest of a double stop. That is what a single-line transcription can find. Recall against every note is reported as well.
- **String accuracy.** Of the notes that were found, the share placed on the player's own string (and therefore the same fret).
- **TAB F1.** A note counts only if its pitch, onset and string are all right.
- **Oracle.** The reference notes themselves, sent through `FretboardMapper`. This measures the string choice alone, with perfect notes.

## Splits

- **dev (players 00–02)** may be used to tune anything.
- **test (players 03–05)** is only for reporting.

The mapper's mid-neck preference (`FretboardMapper.homePosition`) was set on dev only. Results and history are in [docs/TEST_REPORT.md](../../docs/TEST_REPORT.md#akurasi-tab-pada-rekaman-gitar-sungguhan-guitarset).
