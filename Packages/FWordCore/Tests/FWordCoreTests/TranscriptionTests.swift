import XCTest
@testable import FWordCore

/// Audio → melody. Test audio is rendered with F WORD's own guitar synthesizer (or built from
/// sine partials for "voice"), so the correct notes are known exactly.
final class TranscriptionTests: XCTestCase {

    /// A generated melody with plain techniques (no bends/slides), so every note has one pitch.
    func melody(tempo: Int, seed: UInt64, bars: Int = 4, key: MusicKey = MusicKey(tonic: 4, mode: .minor),
                scale: ScaleType = .minorPentatonic, style: MelodyStyle = .mainMelody) throws -> Composition {
        let req = GenerationRequest(genre: .pop, mood: .happy, style: style, key: key, scale: scale, tempo: tempo,
                                    bars: bars, difficulty: .intermediate, seed: seed)
        var c = try LocalMelodyGenerator().generate(req).composition
        c.notes = c.notes.map { var n = $0; n.technique = .normal; n.bendSemitones = nil; return n }
        return c
    }

    func render(_ c: Composition, sampleRate: Double = 22_050) -> [Float] {
        let schedule = PlaybackSchedule(composition: c, options: PlaybackOptions(), sampleRate: sampleRate)
        return GuitarSynth(sampleRate: sampleRate, voice: .clean).renderOffline(schedule, tailSeconds: 0.5)
    }

    /// Note-level precision/recall: same pitch and onset within a 16th note.
    func score(expected: [NoteEvent], got: [NoteEvent], pitchOffset: Int = 0) -> (precision: Double, recall: Double) {
        var used = Set<Int>()
        var hits = 0
        for e in expected {
            if let j = got.indices.first(where: { !used.contains($0) && got[$0].pitch == e.pitch + pitchOffset && abs(got[$0].start - e.start) <= Ticks.sixteenth }) {
                used.insert(j); hits += 1
            }
        }
        return (Double(hits) / Double(max(1, got.count)), Double(hits) / Double(max(1, expected.count)))
    }

    func testPitchTrackerFindsGuitarPitchesAcrossTheNeck() {
        let sr = 22_050.0
        for pitch in [40, 45, 52, 59, 64, 71, 76, 84] {
            let c = Composition(title: "t", genre: .pop, mood: .happy, style: .mainMelody, key: MusicKey(tonic: 0, mode: .major),
                                scale: .major, tempo: 60, timeSignature: .fourFour, barCount: 1, difficulty: .professional,
                                guitarType: .cleanElectric, tuning: .standard, capo: 0, sections: [],
                                notes: FretboardMapper(tuning: .standard, capo: 0, maxFret: 22, difficulty: .professional)
                                    .map([NoteEvent(pitch: pitch, start: 0, duration: 96)], secondsPerTick: 60.0 / 60 / 48).notes,
                                source: .manual)
            let frames = PitchTracker().analyze(render(c, sampleRate: sr), sampleRate: sr)
            let voiced = frames.filter { $0.time > 0.15 && $0.time < 1.5 && $0.confidence > 0.6 }.compactMap(\.midi)
            XCTAssertGreaterThan(voiced.count, 20, "pitch \(pitch) was tracked") // high notes of the synth fade within ~0.3 s
            let median = voiced.sorted()[voiced.count / 2]
            XCTAssertEqual(median, Double(pitch), accuracy: 0.3, "pitch \(pitch)")
        }
    }

    func testGuitarMelodyWithKnownTempo() throws {
        var precisions: [Double] = [], recalls: [Double] = []
        for (tempo, seed) in [(80, UInt64(3)), (100, 11), (120, 21), (90, 34)] {
            let c = try melody(tempo: tempo, seed: seed)
            let audio = render(c)
            let firstOnset = Double(c.notes[0].start) * c.secondsPerTick
            let options = TranscriptionOptions(source: .guitar, tempo: tempo, gridOrigin: firstOnset - Double(c.notes[0].start) * c.secondsPerTick)
            let result = try MelodyTranscriber.transcribe(samples: audio, sampleRate: 22_050, options: options)
            XCTAssertTrue(CompositionValidator().validate(result.composition).isValid)
            XCTAssertEqual(result.octaveShift, 0)
            let s = score(expected: c.notes, got: result.composition.notes)
            precisions.append(s.precision); recalls.append(s.recall)
            print("guitar \(tempo) BPM: \(c.notes.count) notes, got \(result.composition.notes.count), P=\(s.precision) R=\(s.recall)")
        }
        XCTAssertGreaterThan(precisions.reduce(0, +) / 4, 0.85)
        XCTAssertGreaterThan(recalls.reduce(0, +) / 4, 0.85)
    }

    /// 12 melodies, 60–180 BPM, every melody style. Tempo octave errors (×2, ÷2) are allowed
    /// but counted; the app offers ×2 / ÷2 buttons for them.
    func testTempoIsEstimatedFromTheRecording() throws {
        var exact = 0, octave = 0, other: [String] = []
        var precision = 0.0, recall = 0.0
        let tempos = [60, 70, 80, 90, 100, 110, 120, 130, 140, 150, 160, 180]
        for (i, tempo) in tempos.enumerated() {
            let style = MelodyStyle.allCases[i % MelodyStyle.allCases.count]
            let c = try melody(tempo: tempo, seed: UInt64(112 + i), bars: 8, style: style)
            let audio = render(c)
            let raw = MelodyTranscriber.detectNotes(samples: audio, sampleRate: 22_050, source: .guitar)
            let bpm = TempoEstimator.estimate(raw)
            let ratio = Double(bpm) / Double(tempo)
            print("tempo \(tempo) → \(bpm) (\(style))")
            if abs(ratio - 1) <= 0.03 { exact += 1 } else if abs(ratio - 2) <= 0.06 || abs(ratio - 0.5) <= 0.03 { octave += 1 } else { other.append("\(tempo)→\(bpm)") }
            let known = try MelodyTranscriber.compose(raw, options: .init(source: .guitar, tempo: tempo, gridOrigin: 0))
            let s = score(expected: c.notes, got: known.composition.notes)
            precision += s.precision; recall += s.recall
            XCTAssertEqual(known.octaveShift, 0, "a guitar recording is not moved by octaves")
        }
        print("tempo: \(exact) exact, \(octave) ×2/÷2, other \(other); notes P=\(precision / 12) R=\(recall / 12)")
        XCTAssertGreaterThanOrEqual(exact, 9, "at least 3 of 4 tempos exact")
        XCTAssertLessThanOrEqual(other.count, 1)
        XCTAssertGreaterThan(precision / 12, 0.93)
        XCTAssertGreaterThan(recall / 12, 0.93)
    }

    func testRepeatedNotesAreSeparated() throws {
        let mapper = FretboardMapper(tuning: .standard, capo: 0, maxFret: 22, difficulty: .professional)
        let notes = (0..<8).map { NoteEvent(pitch: 64, start: $0 * 24, duration: 24) }
        let c = Composition(title: "r", genre: .pop, mood: .happy, style: .mainMelody, key: MusicKey(tonic: 4, mode: .minor),
                            scale: .minor, tempo: 100, timeSignature: .fourFour, barCount: 1, difficulty: .professional,
                            guitarType: .cleanElectric, tuning: .standard, capo: 0, sections: [],
                            notes: mapper.map(notes, secondsPerTick: 60.0 / 100 / 48).notes, source: .manual)
        let result = try MelodyTranscriber.transcribe(samples: render(c), sampleRate: 22_050,
                                                      options: TranscriptionOptions(source: .guitar, tempo: 100, gridOrigin: 0))
        XCTAssertEqual(result.composition.notes.count, 8, "each re-plucked E4 is its own note")
        XCTAssertTrue(result.composition.notes.allSatisfy { $0.pitch == 64 })
    }

    /// Hummed melody: harmonic tone with vibrato and soft attacks, an octave below the guitar range.
    func testVoiceIsTranscribedAndMovedIntoGuitarRange() throws {
        let sr = 16_000.0
        let tempo = 90.0
        let beat = 60 / tempo
        let pattern: [(pitch: Int, beats: Double)] = [(45, 1), (47, 1), (48, 2), (47, 1), (45, 1), (43, 1), (45, 2), (48, 1), (50, 1), (52, 2)]
        var samples: [Float] = []
        var phase = 0.0
        var t0 = 0.0
        var expected: [NoteEvent] = []
        for (pitch, beats) in pattern {
            let dur = beats * beat
            let n = Int(dur * sr)
            let f = 440 * pow(2, (Double(pitch) - 69) / 12)
            for i in 0..<n {
                let t = Double(i) / sr
                let vib = 1 + 0.008 * sin(2 * .pi * 5.5 * t) * min(1, t / 0.3)
                phase += 2 * .pi * f * vib / sr
                let env = min(1, t / 0.04) * min(1, (dur - t) / 0.05) * (t < dur - 0.06 ? 1 : 0.2)
                let v = 0.5 * sin(phase) + 0.25 * sin(2 * phase) + 0.12 * sin(3 * phase)
                samples.append(Float(env * v * 0.6))
            }
            expected.append(NoteEvent(pitch: pitch, start: Int((t0 / beat * 48).rounded()), duration: Int(beats * 48)))
            t0 += dur
        }
        var rng = SeededRandom(seed: 9)
        for i in samples.indices { samples[i] += Float(Double.random(in: 0..<1, using: &rng) - 0.5) * 0.004 }

        let result = try MelodyTranscriber.transcribe(samples: samples, sampleRate: sr,
                                                      options: TranscriptionOptions(source: .voice, tempo: 90, gridOrigin: 0))
        XCTAssertEqual(result.octaveShift, 1, "humming an octave low is moved up for guitar")
        let s = score(expected: expected, got: result.composition.notes, pitchOffset: 12)
        print("voice: expected \(expected.count), got \(result.composition.notes.map(\.pitch)), P=\(s.precision) R=\(s.recall)")
        XCTAssertGreaterThanOrEqual(s.recall, 0.9)
        XCTAssertGreaterThanOrEqual(s.precision, 0.9)
        XCTAssertTrue(result.composition.notes.allSatisfy { $0.technique == .normal })
        XCTAssertEqual(result.estimatedKey.tonic, 9, "A minor / A-based melody")
    }

    func testSilenceAndNoiseGiveNoNotes() {
        let sr = 22_050.0
        let silence = [Float](repeating: 0, count: Int(sr * 2))
        XCTAssertThrowsError(try MelodyTranscriber.transcribe(samples: silence, sampleRate: sr, options: .init())) {
            XCTAssertEqual($0 as? TranscriptionError, .noNotes)
        }
        var rng = SeededRandom(seed: 4)
        let noise = (0..<Int(sr * 2)).map { _ in Float(Double.random(in: 0..<1, using: &rng) - 0.5) * 0.2 }
        let raw = MelodyTranscriber.detectNotes(samples: noise, sampleRate: sr, source: .guitar)
        XCTAssertLessThanOrEqual(raw.count, 1, "white noise is not a melody")
        XCTAssertThrowsError(try MelodyTranscriber.transcribe(samples: noise, sampleRate: sr, options: .init(source: .fullSong))) {
            XCTAssertEqual($0 as? TranscriptionError, .unsupportedSource)
        }
    }

    /// The server returns RawNotes for full songs; quantization must be exact for clean input.
    func testComposeFromServerNotes() throws {
        let tempo = 120.0
        let q = 60 / tempo
        let raw: [RawNote] = [
            RawNote(pitch: 64, onset: 1.00, offset: 1.00 + q * 0.95, confidence: 0.9),
            RawNote(pitch: 67, onset: 1.00 + q, offset: 1.00 + q * 1.45),
            RawNote(pitch: 69, onset: 1.00 + q * 1.5, offset: 1.00 + q * 2.0),
            RawNote(pitch: 69, onset: 1.00 + q * 1.52, offset: 1.00 + q * 1.6, confidence: 0.2), // duplicate, low confidence
            RawNote(pitch: 71, onset: 1.00 + q * 2.0, offset: 1.00 + q * 4.0),
            RawNote(pitch: 300, onset: 3.0, offset: 3.1), // invalid pitch
        ]
        let result = try MelodyTranscriber.compose(raw, options: TranscriptionOptions(source: .fullSong, tempo: 120), onDevice: false)
        let c = result.composition
        XCTAssertEqual(c.notes.map(\.pitch), [64, 67, 69, 71])
        XCTAssertEqual(c.notes.map(\.start), [0, 48, 72, 96])
        XCTAssertEqual(c.notes.map(\.duration), [48, 24, 24, 96])
        XCTAssertEqual(c.barCount, 1)
        XCTAssertEqual(c.source, .transcription(onDevice: false, input: .fullSong))
        XCTAssertEqual(c.source.shortLabel, "Transcribed")
        XCTAssertFalse(c.source.isCloudAI)
        XCTAssertTrue(c.notes.allSatisfy { $0.position != nil })
        XCTAssertTrue(CompositionValidator().validate(c).isValid)
    }

    func testLongRecordingsAreCutAt64Bars() throws {
        let raw = (0..<300).map { RawNote(pitch: 60 + $0 % 12, onset: Double($0) * 0.5, offset: Double($0) * 0.5 + 0.45) }
        let result = try MelodyTranscriber.compose(raw, options: TranscriptionOptions(tempo: 120))
        XCTAssertEqual(result.composition.barCount, 64)
        XCTAssertTrue(result.warnings.contains { $0.contains("64 bars") })
        XCTAssertTrue(CompositionValidator().validate(result.composition).isValid)
    }

    func testKeyEstimation() throws {
        for (key, scale) in [(MusicKey(tonic: 7, mode: .major), ScaleType.major), (MusicKey(tonic: 2, mode: .minor), .minor), (MusicKey(tonic: 9, mode: .minor), .minorPentatonic)] {
            let c = try melody(tempo: 100, seed: UInt64(key.tonic + 3), bars: 8, key: key, scale: scale)
            let got = KeyEstimator.estimate(c.notes)
            let relative = key.mode == .major ? (key.tonic + 9) % 12 : (key.tonic + 3) % 12
            XCTAssertTrue(got == key || got.tonic == relative, "\(key.displayName) estimated as \(got.displayName)")
        }
    }

    func testOldSongsWithoutSourceDetailStillDecode() throws {
        var c = try melody(tempo: 100, seed: 1)
        c.sourceDetail = nil
        var json = try JSONSerialization.jsonObject(with: c.jsonData()) as! [String: Any]
        json.removeValue(forKey: "sourceDetail")
        let decoded = try Composition.fromJSON(JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(decoded.sourceDetail)
        XCTAssertEqual(decoded.notes, c.notes)
    }

    func testServerNotesDecodeWithoutTechnique() throws {
        let json = #"{"notes":[{"pitch":64,"onset":0.01,"offset":0.58,"confidence":0.9,"velocity":0.8},{"pitch":67,"onset":0.6,"offset":1.2}]}"#
        struct Body: Decodable { var notes: [RawNote] }
        let notes = try JSONDecoder().decode(Body.self, from: Data(json.utf8)).notes
        XCTAssertEqual(notes.map(\.pitch), [64, 67])
        XCTAssertEqual(notes[0].technique, .normal)
        XCTAssertEqual(notes[1].confidence, 1)
        let result = try MelodyTranscriber.compose(notes, options: TranscriptionOptions(source: .fullSong, tempo: 100), onDevice: false)
        XCTAssertEqual(result.composition.notes.count, 2)
        XCTAssertEqual(result.composition.source, .transcription(onDevice: false, input: .fullSong))
    }
}
