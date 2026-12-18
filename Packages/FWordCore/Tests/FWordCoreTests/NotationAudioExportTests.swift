import XCTest
@testable import FWordCore
#if canImport(FoundationXML)
import FoundationXML
#endif

final class NotationLayoutTests: XCTestCase {
    func compositions() throws -> [Composition] {
        var out: [Composition] = []
        for (i, ts) in TimeSignature.presets.enumerated() {
            for d in Difficulty.allCases {
                for style in [MelodyStyle.guitarSolo, .ambientLead, .melodicRiff] {
                    out.append(try LocalMelodyGenerator().generate(GenerationRequest(
                        genre: .jazz, style: style, timeSignature: ts, bars: 16, difficulty: d, seed: UInt64(i * 100 + d.rank * 10 + 1))).composition)
                }
            }
        }
        return out
    }

    func testMeasuresAreFullAndEveryNoteIsShown() throws {
        for c in try compositions() {
            let layout = NotationLayout(composition: c, availableWidth: 360)
            let measures = layout.systems.flatMap(\.measures)
            XCTAssertEqual(measures.count, c.barCount)
            for m in measures {
                let total = m.items.reduce(0) { $0 + $1.duration }
                XCTAssertEqual(total, c.timeSignature.measureTicks, "measure \(m.index) of \(c.timeSignature.displayName)")
                // Visual values add up to the real durations.
                for it in m.items where !it.isTriplet && !(m.items.count == 1 && it.isRest) {
                    let v = it.value.rawValue * (it.dots == 1 ? 3 : 2) / 2
                    XCTAssertEqual(v, it.duration, "value \(it.value) dots \(it.dots) for \(it.duration) ticks")
                }
                // Items sorted and inside the measure.
                for (a, b) in zip(m.items, m.items.dropFirst()) { XCTAssertEqual(a.start + a.duration, b.start) }
            }
            let shown = Set(measures.flatMap(\.items).compactMap(\.noteID))
            XCTAssertEqual(shown, Set(c.notes.map(\.id)))
            // Systems fit the width.
            for s in layout.systems {
                XCTAssertLessThanOrEqual(s.measures.reduce(0) { $0 + $1.width }, 360.5 + (s.measures.count == 1 ? s.measures[0].width : 0))
            }
        }
    }

    func testTieAcrossBarline() {
        let c = Composition(title: "t", genre: .rock, mood: .happy, style: .mainMelody, key: MusicKey(tonic: 0, mode: .major),
                            scale: .major, tempo: 100, timeSignature: .fourFour, barCount: 2, difficulty: .intermediate,
                            guitarType: .cleanElectric, tuning: .standard, capo: 0, sections: [],
                            notes: [NoteEvent(pitch: 61, start: 144, duration: 96, position: FretPosition(string: 2, fret: 2))],
                            source: .manual)
        let layout = NotationLayout(composition: c, availableWidth: 1000)
        let items = layout.systems.flatMap(\.measures).flatMap(\.items).filter { !$0.isRest }
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].tiedToNext)
        XCTAssertTrue(items[1].isTieContinuation)
        XCTAssertEqual(items[0].accidental, .sharp)
        XCTAssertNil(items[1].accidental)
    }

    func testAccidentalsAndTriplets() {
        let pos = FretPosition(string: 1, fret: 1)
        let notes = [NoteEvent(pitch: 65, start: 0, duration: 16, position: pos),
                     NoteEvent(pitch: 66, start: 16, duration: 16, position: FretPosition(string: 1, fret: 2)),
                     NoteEvent(pitch: 65, start: 32, duration: 16, position: pos)]
        let c = Composition(title: "t", genre: .jazz, mood: .happy, style: .mainMelody, key: MusicKey(tonic: 0, mode: .major),
                            scale: .major, tempo: 100, timeSignature: .fourFour, barCount: 1, difficulty: .advanced,
                            guitarType: .cleanElectric, tuning: .standard, capo: 0, sections: [], notes: notes, source: .manual)
        let items = NotationLayout(composition: c, availableWidth: 500).systems[0].measures[0].items.filter { !$0.isRest }
        XCTAssertTrue(items.allSatisfy(\.isTriplet))
        XCTAssertNil(items[0].accidental)
        XCTAssertEqual(items[1].accidental, .sharp)
        XCTAssertEqual(items[2].accidental, .natural)
        XCTAssertNotNil(items[0].beamGroup)
        XCTAssertNotNil(items[0].tripletGroup)
    }

    func testPlayheadIsMonotonic() throws {
        let c = try LocalMelodyGenerator().generate(GenerationRequest(bars: 8, seed: 3)).composition
        let layout = NotationLayout(composition: c, availableWidth: 360)
        for s in layout.systems {
            var last = -1.0
            for t in stride(from: s.startTick, to: s.endTick, by: 6) {
                let x = s.x(forTick: t)
                XCTAssertGreaterThanOrEqual(x, last - 0.001)
                last = x
            }
        }
    }
}

final class AudioTests: XCTestCase {
    func testOfflineRenderIsAudibleAndClean() throws {
        let c = try LocalMelodyGenerator().generate(GenerationRequest(bars: 4, seed: 11)).composition
        for voice in GuitarVoice.allCases {
            let synth = GuitarSynth(sampleRate: 22_050, voice: voice)
            let s = PlaybackSchedule(composition: c, options: PlaybackOptions(), sampleRate: 22_050)
            let samples = synth.renderOffline(s)
            XCTAssertFalse(samples.contains { $0.isNaN || $0.isInfinite }, "\(voice)")
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
            XCTAssertGreaterThan(peak, 0.01, "\(voice) is silent")
            XCTAssertLessThan(peak, 4, "\(voice) explodes")
            // Energy is present where the first note plays.
            let first = s.notes[0].startSample
            let window = samples[(first + 200)..<(first + 2200)]
            XCTAssertGreaterThan(window.reduce(Float(0)) { $0 + abs($1) } / 2000, 0.001)
        }
    }

    func testPitchOfSynthesizedNote() {
        // A single A3 (220 Hz): count zero crossings of the steady part.
        let note = NoteEvent(pitch: 57, start: 0, duration: 192, position: FretPosition(string: 3, fret: 2))
        let c = Composition(title: "a", genre: .rock, mood: .happy, style: .mainMelody, key: MusicKey(tonic: 9, mode: .minor),
                            scale: .minor, tempo: 60, timeSignature: .fourFour, barCount: 1, difficulty: .advanced,
                            guitarType: .cleanElectric, tuning: .standard, capo: 0, sections: [], notes: [note], source: .manual)
        let sr = 44_100.0
        let samples = GuitarSynth(sampleRate: sr, voice: .clean).renderOffline(PlaybackSchedule(composition: c, options: .init(), sampleRate: sr))
        let seg = Array(samples[Int(sr * 0.5)..<Int(sr * 1.5)])
        // Autocorrelation peak search between 150 Hz and 300 Hz.
        var best = 0, bestV = -Float.infinity
        for lag in Int(sr / 300)...Int(sr / 150) {
            var v: Float = 0
            for i in 0..<(seg.count - lag) { v += seg[i] * seg[i + lag] }
            if v > bestV { bestV = v; best = lag }
        }
        let f = sr / Double(best)
        XCTAssertEqual(f, 220, accuracy: 4)
    }

    func testScheduleLoopCountInAndGuitarOnly() throws {
        let c = try LocalMelodyGenerator().generate(GenerationRequest(bars: 8, seed: 2)).composition
        let opts = PlaybackOptions(speed: 0.5, bars: 2..<4, loop: true, countInBars: 1, metronome: false)
        let s = PlaybackSchedule(composition: c, options: opts, sampleRate: 44_100)
        let mt = c.timeSignature.measureTicks
        XCTAssertEqual(s.regionStartTick, 2 * mt)
        XCTAssertEqual(s.countInClicks.count, c.timeSignature.pulsesPerMeasure)
        XCTAssertTrue(s.metronomeClicks.isEmpty)
        XCTAssertTrue(s.notes.allSatisfy { $0.startSample >= 0 && $0.endSample <= s.regionLengthSamples })
        XCTAssertEqual(s.notes.count, c.notes.filter { $0.start >= 2 * mt && $0.start < 4 * mt }.count)
        // Half speed doubles the duration.
        let full = PlaybackSchedule(composition: c, options: PlaybackOptions(bars: 2..<4), sampleRate: 44_100)
        XCTAssertEqual(Double(s.regionLengthSamples), Double(full.regionLengthSamples) * 2, accuracy: 2)

        let synth = GuitarSynth(sampleRate: 44_100, voice: .clean)
        synth.load(s)
        synth.play()
        XCTAssertTrue(synth.isInCountIn)
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
        defer { buf.deallocate() }
        var rendered = 0
        while rendered < s.countInSamples + s.regionLengthSamples + 10_000 { synth.render(into: buf, frames: 4096); rendered += 4096 }
        XCTAssertTrue(synth.isPlaying, "looping keeps playing")
        XCTAssertLessThan(synth.position, s.regionLengthSamples)
    }
}

final class ExportTests: XCTestCase {
    func song(seed: UInt64 = 21, bars: Int = 8) throws -> Composition {
        try LocalMelodyGenerator().generate(GenerationRequest(genre: .blues, style: .bluesLicks, tempo: 88, bars: bars,
                                                              difficulty: .advanced, seed: seed)).composition
    }

    func testMIDIRoundTrip() throws {
        var c = try song()
        XCTAssertFalse(c.chords.isEmpty, "generated songs have a chord track")
        let withChords = try MIDIFileSummary(data: MIDIExporter.export(c))
        XCTAssertEqual(withChords.trackCount, 3)
        XCTAssertEqual(withChords.programs, [Int(c.guitarType.generalMIDIProgram), 89])
        // The guitar track alone (chord track tested in ChordTrackTests).
        c.chords = []
        let data = MIDIExporter.export(c)
        let summary = try MIDIFileSummary(data: data)
        XCTAssertEqual(summary.format, 1)
        XCTAssertEqual(summary.trackCount, 2)
        XCTAssertEqual(summary.division, 480)
        XCTAssertEqual(summary.tempoMicroseconds, 60_000_000 / 88)
        XCTAssertEqual(summary.programs, [Int(c.guitarType.generalMIDIProgram)])
        XCTAssertEqual(summary.noteOns.map(\.pitch), c.sortedNotes().map(\.pitch))
        XCTAssertEqual(summary.noteOns.map(\.tick), c.sortedNotes().map { $0.start * 10 })
    }

    func testMusicXMLIsWellFormedAndComplete() throws {
        let c = try song()
        let xml = MusicXMLExporter.export(c)
        final class Counter: NSObject, XMLParserDelegate {
            var notes = 0, rests = 0, measures = 0, frets = 0, durations: [Int] = [], inDuration = false, text = ""
            var staff = 0, perMeasure: [Int: [Int: Int]] = [:], currentDuration = 0, isBackup = false
            func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
                text = ""
                if e == "measure" { measures += 1 }
                if e == "rest" { rests += 1 }
                if e == "fret" { frets += 1 }
                if e == "backup" { isBackup = true }
            }
            func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
            func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
                switch e {
                case "duration": currentDuration = Int(text) ?? 0
                case "staff": staff = Int(text) ?? 0
                case "note":
                    notes += 1
                    perMeasure[measures, default: [:]][staff, default: 0] += currentDuration
                case "backup": isBackup = false
                default: break
                }
            }
        }
        let parser = XMLParser(data: Data(xml.utf8))
        let counter = Counter()
        parser.delegate = counter
        XCTAssertTrue(parser.parse(), "XML parse error: \(String(describing: parser.parserError))")
        XCTAssertEqual(counter.measures, c.barCount)
        XCTAssertEqual(counter.frets, NotationLayout(composition: c, availableWidth: 1e6).systems.flatMap(\.measures).flatMap(\.items).filter { !$0.isRest }.count)
        for (_, staves) in counter.perMeasure {
            XCTAssertEqual(staves[1], c.timeSignature.measureTicks)
            XCTAssertEqual(staves[2], c.timeSignature.measureTicks)
        }
        XCTAssertTrue(xml.contains("<sign>TAB</sign>"))
        XCTAssertTrue(xml.contains("<clef-octave-change>-1</clef-octave-change>"))
    }

    func testWAVHeaderAndLength() throws {
        let c = try song(bars: 2)
        let data = WAVExporter.export(c, voice: .acoustic, sampleRate: 22_050)
        let b = [UInt8](data)
        XCTAssertEqual(String(bytes: b[0..<4], encoding: .ascii), "RIFF")
        XCTAssertEqual(String(bytes: b[8..<12], encoding: .ascii), "WAVE")
        let dataLen = Int(b[40]) | Int(b[41]) << 8 | Int(b[42]) << 16 | Int(b[43]) << 24
        XCTAssertEqual(dataLen, b.count - 44)
        let seconds = Double(dataLen / 2) / 22_050
        let expected = Double(c.totalTicks) * c.secondsPerTick + 1.5
        XCTAssertEqual(seconds, expected, accuracy: 0.05)
    }
}

final class AIContractTests: XCTestCase {
    func testRoundTripThroughContract() throws {
        let req = GenerationRequest(seed: 9)
        let c = try LocalMelodyGenerator().generate(req).composition
        let response = AIContract.Response(song: AIContract.song(from: c), model: "test-model", contractVersion: 1)
        let json = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(AIContract.Response.self, from: json)
        let back = try AIContract.composition(from: decoded, request: req).composition
        XCTAssertEqual(back.notes.map(\.pitch), c.notes.map(\.pitch))
        XCTAssertEqual(back.notes.map(\.start), c.notes.map(\.start))
        XCTAssertEqual(back.source, .cloudAI(model: "test-model"))
        XCTAssertTrue(back.source.label.contains("Cloud AI"))
    }

    func testExampleEventFromSpecification() throws {
        let json = """
        {"contractVersion":1,"model":"m","song":{"title":"T","genre":"rock","key":{"root":"E","mode":"minor"},"scale":"minorPentatonic",
        "bpm":100,"timeSignature":{"beats":4,"beatUnit":4},"bars":1,"sections":[{"name":"verse","startBar":0,"bars":1}],
        "notes":[{"pitchMidi":64,"startBeat":0,"durationBeats":1,"velocity":90,"technique":"normal"}]}}
        """
        let r = try JSONDecoder().decode(AIContract.Response.self, from: Data(json.utf8))
        let c = try AIContract.composition(from: r, request: GenerationRequest(bars: 1)).composition
        XCTAssertEqual(c.notes.count, 1)
        XCTAssertEqual(c.notes[0].pitch, 64)
        XCTAssertEqual(c.notes[0].duration, 48)
        XCTAssertNotNil(c.notes[0].position)
    }

    func testBadAIOutputIsRepairedOrRejected() throws {
        func song(_ notes: [AIContract.NoteDTO], bpm: Int = 100, version: Int = 1) -> AIContract.Response {
            AIContract.Response(song: .init(title: "x", genre: "rock", key: .init(root: "A", mode: "minor"), scale: "minor", bpm: bpm,
                                            timeSignature: .init(beats: 4, beatUnit: 4), bars: 2, sections: [], notes: notes),
                                model: "m", contractVersion: version)
        }
        let req = GenerationRequest(key: MusicKey(tonic: 9, mode: .minor), bars: 2)
        // Overlapping notes and chords are reduced to one line; too-low notes are folded.
        let messy = song([
            .init(pitchMidi: 57, startBeat: 0, durationBeats: 2, velocity: 90, technique: "normal", bendSemitones: nil),
            .init(pitchMidi: 60, startBeat: 0, durationBeats: 1, velocity: 90, technique: "normal", bendSemitones: nil),
            .init(pitchMidi: 64, startBeat: 1, durationBeats: 1, velocity: 300, technique: "hammerOn", bendSemitones: nil),
            .init(pitchMidi: 21, startBeat: 2.01, durationBeats: 0.5, velocity: 80, technique: "unknown", bendSemitones: nil),
            .init(pitchMidi: 69, startBeat: 12, durationBeats: 1, velocity: 80, technique: "normal", bendSemitones: nil)
        ])
        let fixed = try AIContract.composition(from: messy, request: req)
        XCTAssertTrue(CompositionValidator().validate(fixed.composition).isValid)
        XCTAssertEqual(fixed.composition.notes.count, 3)
        XCTAssertFalse(fixed.warnings.isEmpty)
        XCTAssertThrowsError(try AIContract.composition(from: song([], bpm: 100), request: req))
        XCTAssertThrowsError(try AIContract.composition(from: song([.init(pitchMidi: 60, startBeat: 0, durationBeats: 1, velocity: 9, technique: "normal", bendSemitones: nil)], bpm: 500), request: req))
        XCTAssertThrowsError(try AIContract.composition(from: song([.init(pitchMidi: 60, startBeat: 0, durationBeats: 1, velocity: 9, technique: "normal", bendSemitones: nil)], version: 2), request: req))
    }

    func testRequestCarriesPlayableRange() {
        let r = AIContract.Request(GenerationRequest(difficulty: .beginner, tuning: .dropD, capo: 2))
        XCTAssertEqual(r.playableRange.lowestMidi, 40)
        XCTAssertEqual(r.playableRange.highestMidi, 64 + 12)
        XCTAssertEqual(r.tuning.openStringsMidi, [38, 45, 50, 55, 59, 64])
    }
}
