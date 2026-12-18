import XCTest
@testable import FWordCore

final class ChordTrackTests: XCTestCase {
    let cMajor = MusicKey(tonic: 0, mode: .major)
    let aMinor = MusicKey(tonic: 9, mode: .minor)

    // MARK: Model

    func testSongsSavedWithoutChordsStillOpen() throws {
        var c = Composition.blank(title: "Old")
        c.chords = [ChordEvent(start: 0, duration: 192, symbol: "Am")]
        var json = try JSONSerialization.jsonObject(with: c.jsonData()) as! [String: Any]
        XCTAssertNotNil(json["chords"])
        json.removeValue(forKey: "chords")
        let old = try Composition.fromJSON(JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.chords, [])
        XCTAssertEqual(try Composition.fromJSON(c.jsonData()).chords.map(\.symbol), ["Am"])
    }

    func testChordInfoSuffixBassAndTransposition() throws {
        let am7g = try XCTUnwrap(ChordInfo(symbol: "Am7/G"))
        XCTAssertEqual(am7g.suffix, "m7")
        XCTAssertEqual(am7g.bassName, "G")
        XCTAssertEqual(am7g.pitchClasses, [9, 0, 4, 7])
        XCTAssertEqual(am7g.transposed(by: 3, in: cMajor), "Cm7/Bb")
        XCTAssertEqual(try XCTUnwrap(ChordInfo(symbol: "G")).transposed(by: -2, in: MusicKey(tonic: 10, mode: .major)), "F")
        XCTAssertEqual(try XCTUnwrap(ChordInfo(symbol: "E7")).transposed(by: 1, in: MusicKey(tonic: 10, mode: .minor)), "F7")
        XCTAssertNil(ChordInfo(symbol: "H7"))
    }

    func testChordRootsAreSpelledForTheKey() {
        XCTAssertEqual(ChordSpelling.rootName(10, in: cMajor), "Bb")
        XCTAssertEqual(ChordSpelling.rootName(8, in: aMinor), "G#") // raised seventh of A minor
        XCTAssertEqual(ChordSpelling.rootName(1, in: MusicKey(tonic: 2, mode: .minor)), "C#")
        XCTAssertEqual(ChordSpelling.rootName(6, in: MusicKey(tonic: 2, mode: .major)), "F#")
        XCTAssertEqual(ChordSpelling.rootName(3, in: MusicKey(tonic: 3, mode: .major)), "Eb")
    }

    // MARK: Chord pad

    func testDiatonicPadsAndRomanNumerals() {
        let major = ChordPad.diatonic(key: cMajor, scale: .major)
        XCTAssertEqual(major.map(\.symbol), ["C", "Dm", "Em", "F", "G", "Am", "Bdim"])
        XCTAssertEqual(major.map(\.roman), ["I", "ii", "iii", "IV", "V", "vi", "vii°"])
        let minor = ChordPad.diatonic(key: aMinor, scale: .minor)
        XCTAssertEqual(minor.map(\.symbol), ["Am", "Bdim", "C", "Dm", "E", "F", "G"])
        XCTAssertEqual(minor.map(\.roman), ["i", "ii°", "bIII", "iv", "V", "bVI", "bVII"])
        XCTAssertEqual(ChordPad.diatonic(key: cMajor, scale: .major, sevenths: true).map(\.symbol),
                       ["Cmaj7", "Dm7", "Em7", "Fmaj7", "G7", "Am7", "Bm7b5"])
        XCTAssertEqual(ChordPad.diatonic(key: MusicKey(tonic: 2, mode: .minor), scale: .dorian).map(\.symbol),
                       ["Dm", "Em", "F", "G", "Am", "Bdim", "C"])
        XCTAssertEqual(ChordPad.diatonic(key: cMajor, scale: .majorPentatonic).map(\.symbol).first, "C")
        for pad in ChordPad.borrowed(key: cMajor, scale: .major) + ChordPad.borrowed(key: aMinor, scale: .minor) {
            XCTAssertNotNil(ChordInfo(symbol: pad.symbol), pad.symbol)
        }
    }

    func testRomanNumeralsResolve() {
        XCTAssertEqual(ChordPad.resolve(roman: "bVII", key: cMajor), "Bb")
        XCTAssertEqual(ChordPad.resolve(roman: "ii7", key: cMajor), "Dm7")
        XCTAssertEqual(ChordPad.resolve(roman: "Imaj7", key: MusicKey(tonic: 7, mode: .major)), "Gmaj7")
        XCTAssertEqual(ChordPad.resolve(roman: "iiø7", key: aMinor), "Bm7b5")
        XCTAssertEqual(ChordPad.resolve(roman: "V7", key: aMinor), "E7")
        XCTAssertEqual(ChordPad.resolve(roman: "bII", key: aMinor), "Bb")
        XCTAssertEqual(ChordPad.resolve(roman: "iv", key: cMajor), "Fm")
        XCTAssertNil(ChordPad.resolve(roman: "X", key: cMajor))
        for mode in [KeyMode.major, .minor] {
            for preset in ChordPad.presets(for: mode) {
                for r in preset.romans {
                    XCTAssertNotNil(ChordPad.resolve(roman: r, key: MusicKey(tonic: 4, mode: mode)), "\(preset.name): \(r)")
                }
            }
        }
    }

    func testRomanNumeralOfAnyChord() {
        XCTAssertEqual(ChordPad.roman(of: "Am", key: cMajor), "vi")
        XCTAssertEqual(ChordPad.roman(of: "Bb", key: cMajor), "bVII")
        XCTAssertEqual(ChordPad.roman(of: "E7", key: cMajor), "III7")
        XCTAssertEqual(ChordPad.roman(of: "Dm7", key: cMajor), "ii7")
        XCTAssertEqual(ChordPad.roman(of: "Bm7b5", key: cMajor), "viiø7")
        XCTAssertEqual(ChordPad.roman(of: "G/B", key: cMajor), "V")
        XCTAssertEqual(ChordPad.roman(of: "Fsus2", key: cMajor), "IVsus2")
        XCTAssertEqual(ChordPad.roman(of: "Fm6", key: cMajor), "iv6")
        XCTAssertEqual(ChordPad.roman(of: "G#", key: aMinor), "VII", "numerals count from the major scale, as in the presets (bVI, bVII in minor)")
        XCTAssertEqual(ChordPad.roman(of: "E7", key: aMinor), "V7")
        XCTAssertEqual(ChordPad.roman(of: "F", key: aMinor), "bVI")
        XCTAssertNil(ChordPad.roman(of: "nope", key: cMajor))
        // Every pad's own numeral reads back the same.
        for key in [cMajor, aMinor, MusicKey(tonic: 3, mode: .major), MusicKey(tonic: 6, mode: .minor)] {
            for scale in [ScaleType.major, .minor, .dorian, .harmonicMinor] where scale.impliedMode == key.mode {
                for pad in ChordPad.diatonic(key: key, scale: scale) + ChordPad.diatonic(key: key, scale: scale, sevenths: true) {
                    XCTAssertEqual(ChordPad.roman(of: pad.symbol, key: key), pad.roman, "\(pad.symbol) in \(key.displayName) \(scale)")
                }
            }
        }
    }

    func testModesKeepTheirNoteNames() {
        let aDorian = ChordPad.diatonic(key: aMinor, scale: .dorian).map(\.symbol)
        XCTAssertEqual(aDorian, ["Am", "Bm", "C", "D", "Em", "F#dim", "G"])
        let fsHarmonic = ChordPad.diatonic(key: MusicKey(tonic: 6, mode: .minor), scale: .harmonicMinor).map(\.symbol)
        XCTAssertEqual(fsHarmonic.last, "E#dim")
        XCTAssertEqual(ChordPad.resolve(roman: "#IV", key: cMajor), "F#")
        XCTAssertEqual(ChordPad.diatonic(key: MusicKey(tonic: 5, mode: .major), scale: .mixolydian).map(\.symbol)[6], "Eb")
    }

    func testProgressionMovesWithTheKey() {
        let p = ChordProgression(symbols: ["C", "G/B", "Am7", "Bb", "what"], barsPerChord: 2)
        let d = p.transposed(from: cMajor, to: MusicKey(tonic: 2, mode: .major))
        XCTAssertEqual(d.symbols, ["D", "A/C#", "Bm7", "C", "what"])
        XCTAssertEqual(d.barsPerChord, 2)
        // Down a semitone is spelled with flats in a flat key.
        XCTAssertEqual(p.transposed(from: cMajor, to: MusicKey(tonic: 11, mode: .major)).symbols.prefix(4), ["B", "F#/A#", "G#m7", "A"])
        XCTAssertEqual(ChordProgression(symbols: ["Am", "E7"]).transposed(from: aMinor, to: MusicKey(tonic: 4, mode: .minor)).symbols, ["Em", "B7"])
        XCTAssertEqual(ChordProgression(symbols: ["F#dim", "G#", "C/E"]).transposed(from: aMinor, to: MusicKey(tonic: 11, mode: .minor)).symbols,
                       ["G#dim", "A#", "D/F#"])
    }

    func testProgressionIsReadBackFromTheChordTrack() {
        let ts = TimeSignature.fourFour
        let a = ChordPad.layout(["Am", "F", "C", "G"], barsPerChord: 2, bars: 32, timeSignature: ts)
        XCTAssertEqual(ChordProgression.reading(a, bars: 32, timeSignature: ts), ChordProgression(symbols: ["Am", "F", "C", "G"], barsPerChord: 2))
        let b = ChordPad.layout(["C", "C", "G"], barsPerChord: 1, bars: 6, timeSignature: ts)
        XCTAssertEqual(ChordProgression.reading(b, bars: 6, timeSignature: ts)?.symbols, ["C", "C", "G"])
        // The loop ends on the tonic: the 7 chords before it, repeated, give it back.
        var c = ChordPad.layout(["C", "Am", "F", "G"], barsPerChord: 1, bars: 8, timeSignature: ts)
        c[c.count - 1].symbol = "C"
        XCTAssertEqual(ChordProgression.reading(c, bars: 8, timeSignature: ts)?.symbols, ["C", "Am", "F", "G", "C", "Am", "F"])
        // No shorter loop: one chord per bar.
        let d = ChordPad.layout(["C", "Am", "F", "G", "Em", "Dm"], barsPerChord: 1, bars: 6, timeSignature: ts)
        XCTAssertEqual(ChordProgression.reading(d, bars: 6, timeSignature: ts)?.symbols, ["C", "Am", "F", "G", "Em", "Dm"])
        let twenty = ["C", "Dm", "Em", "F", "G", "Am", "Bdim", "C7", "D7", "E7", "F7", "G7", "A7", "B7", "Cm", "Dm7", "Em7", "Fmaj7", "G6", "Am7"]
        XCTAssertNil(ChordProgression.reading(ChordPad.layout(twenty, barsPerChord: 1, bars: 20, timeSignature: ts), bars: 20, timeSignature: ts),
                     "20 different bars do not fit a 16-chord progression")
        // A chord in the middle of a bar cannot be a bar progression.
        let half = [ChordEvent(start: 0, duration: 96, symbol: "C"), ChordEvent(start: 96, duration: 96, symbol: "G")]
        XCTAssertNil(ChordProgression.reading(half, bars: 1, timeSignature: ts))
        XCTAssertNil(ChordProgression.reading([], bars: 4, timeSignature: ts))
        // A generated song's chords can always be edited this way when it is short enough.
        let song = try! LocalMelodyGenerator().generate(GenerationRequest(bars: 8, seed: 3)).composition
        let read = try! XCTUnwrap(ChordProgression.reading(song.chords, bars: 8, timeSignature: song.timeSignature))
        XCTAssertEqual(ChordPad.layout(read.symbols, barsPerChord: read.barsPerChord, bars: 8, timeSignature: song.timeSignature).map(\.symbol),
                       song.chords.map(\.symbol))
    }

    func testChordPerBar() {
        let ev = ChordPad.layout(["C", "G"], barsPerChord: 2, bars: 5, timeSignature: .fourFour)
        XCTAssertEqual(ChordPad.symbolsPerBar(ev, bars: 5, timeSignature: .fourFour), ["C", "C", "G", "G", "C"])
        XCTAssertEqual(ChordPad.symbolsPerBar([], bars: 3, timeSignature: .fourFour), [])
    }

    func testProgressionLayoutRepeatsAndMerges() {
        let ev = ChordPad.layout(["C", "G"], barsPerChord: 2, bars: 6, timeSignature: .fourFour)
        XCTAssertEqual(ev.map(\.symbol), ["C", "G", "C"])
        XCTAssertEqual(ev.map(\.start), [0, 384, 768])
        XCTAssertEqual(ev.map(\.duration), [384, 384, 384])
        XCTAssertEqual(ChordPad.layout(["Am", "Am", "F"], barsPerChord: 1, bars: 3, timeSignature: .fourFour).map(\.duration), [384, 192])
    }

    func testChordScaleBorrowsNotesWithTheSameLetter() throws {
        let eb = ChordScale(chord: try XCTUnwrap(ChordInfo(symbol: "Eb")), key: cMajor, scale: .major)
        XCTAssertEqual(eb.alterations, [4: 3, 11: 10])
        XCTAssertEqual(eb.fit(64), 63)
        XCTAssertEqual(eb.fit(67), 67)
        let e = ChordScale(chord: try XCTUnwrap(ChordInfo(symbol: "E7")), key: aMinor, scale: .minor)
        XCTAssertEqual(e.alterations[7], 8) // G -> G#
        XCTAssertTrue(ChordScale(chord: try XCTUnwrap(ChordInfo(symbol: "F")), key: cMajor, scale: .major).alterations.isEmpty)
    }

    func testPadVoicingIsCloseAndLeadsSmoothly() throws {
        let c = PadVoicer.voice(try XCTUnwrap(ChordInfo(symbol: "C")), previous: nil)
        XCTAssertEqual(c.first, 36)
        XCTAssertEqual(Set(c.dropFirst().map { $0 % 12 }), [0, 4, 7])
        let f = PadVoicer.voice(try XCTUnwrap(ChordInfo(symbol: "F/C")), previous: c)
        XCTAssertEqual(f.first, 36, "slash bass")
        // Common tone C stays and the others move by step.
        XCTAssertLessThanOrEqual(PadVoicer.distance(Array(f.dropFirst()), Array(c.dropFirst())), 4)
        let big = PadVoicer.voice(try XCTUnwrap(ChordInfo(symbol: "C13")), previous: nil)
        XCTAssertLessThanOrEqual(big.count, 5)
        XCTAssertTrue(big.dropFirst().allSatisfy { PadVoicer.upperRange.lowerBound...(PadVoicer.upperRange.upperBound + 2) ~= $0 })
    }

    // MARK: Generator

    func testGeneratorWritesItsChordsAndPlannedChordsMatch() throws {
        let req = GenerationRequest(genre: .pop, mood: .happy, style: .mainMelody, key: cMajor, scale: .major, bars: 8, seed: 11)
        let c = try LocalMelodyGenerator().generate(req).composition
        XCTAssertFalse(c.chords.isEmpty)
        XCTAssertEqual(c.chords, c.chords.sorted { $0.start < $1.start })
        XCTAssertEqual(c.chords.last?.end, c.totalTicks)
        XCTAssertEqual(c.chords.last?.symbol, "C", "the last bar is the tonic")
        XCTAssertEqual(LocalMelodyGenerator.plannedChords(for: req).map(\.symbol), c.chords.map(\.symbol))
        let blues = try LocalMelodyGenerator().generate(GenerationRequest(genre: .blues, key: MusicKey(tonic: 9, mode: .minor), scale: .blues, bars: 12, seed: 3)).composition
        XCTAssertEqual(blues.chords.map(\.symbol), ["A7", "D7", "A7", "D7", "A7", "E7", "D7", "A7"])
    }

    func testGeneratorFollowsTheChosenChords() throws {
        var onChord = 0, strong = 0
        for seed in UInt64(1)...20 {
            let prog = ChordProgression(symbols: ["C", "Am", "Fmaj7", "G7"], barsPerChord: 1)
            let req = GenerationRequest(genre: .pop, mood: .romantic, style: .mainMelody, key: cMajor, scale: .major, bars: 8,
                                        chordProgression: prog, seed: seed)
            let c = try LocalMelodyGenerator().generate(req).composition
            XCTAssertEqual(c.chords.map(\.symbol), ["C", "Am", "Fmaj7", "G7", "C", "Am", "Fmaj7", "G7"])
            for n in c.notes where n.start % c.timeSignature.measureTicks == 0 {
                let chord = try XCTUnwrap(ChordInfo(symbol: try XCTUnwrap(c.chord(at: n.start)).symbol))
                strong += 1
                if chord.pitchClasses.contains(n.pitch % 12) { onChord += 1 }
            }
        }
        XCTAssertGreaterThan(Double(onChord) / Double(strong), 0.7, "downbeats land on chord tones (\(onChord)/\(strong))")
    }

    func testBorrowedChordsBringTheirNotes() throws {
        for seed in UInt64(1)...20 {
            let req = GenerationRequest(genre: .rock, mood: .energetic, style: .mainMelody, key: cMajor, scale: .major, bars: 8,
                                        chordProgression: ChordProgression(symbols: ["C", "Eb", "Bb", "F"], barsPerChord: 1), seed: seed)
            let result = try LocalMelodyGenerator().generate(req)
            let c = result.composition
            for n in c.notes {
                guard let ch = c.chord(at: n.start), ch.symbol == "Eb" || ch.symbol == "Bb" else { continue }
                // A bend is fretted lower and bent up to the note that sounds.
                let sounding = n.pitch + Int((n.technique == .bend ? n.bendSemitones ?? 0 : 0).rounded())
                XCTAssertNotEqual(sounding % 12, 11, "B natural over \(ch.symbol) (seed \(seed))")
                if ch.symbol == "Eb" { XCTAssertNotEqual(sounding % 12, 4, "E natural over Eb (seed \(seed))") }
            }
            XCTAssertFalse(result.warnings.contains { $0.contains("outside") }, "borrowed notes are not out of key: \(result.warnings)")
        }
    }

    func testBadProgressionsAreRejected() {
        XCTAssertThrowsError(try GenerationRequest(chordProgression: ChordProgression(symbols: ["Hm"])).validate())
        XCTAssertThrowsError(try GenerationRequest(chordProgression: ChordProgression(symbols: [])).validate())
        XCTAssertThrowsError(try GenerationRequest(chordProgression: ChordProgression(symbols: ["C"], barsPerChord: 5)).validate())
        XCTAssertNoThrow(try GenerationRequest(chordProgression: ChordProgression(symbols: ["Asus9", "B11add9", "G/B"], barsPerChord: 2)).validate())
    }

    // MARK: Chord change

    private func song(_ pitches: [Int], chords: [String]) throws -> CompositionEditor {
        var c = Composition.blank(title: "T", key: cMajor, bars: chords.count)
        c.chords = ChordPad.layout(chords, barsPerChord: 1, bars: chords.count, timeSignature: .fourFour)
        var e = CompositionEditor(composition: c)
        for (i, p) in pitches.enumerated() { try e.enterPitch(tick: i * Ticks.quarter, pitch: p, duration: Ticks.quarter) }
        return e
    }

    func testChordChangeMovesNotesTheShortestWay() throws {
        var e = try song([60, 64, 67, 62], chords: ["C"])
        let before = e.composition
        let report = try e.changeChord(id: e.composition.chords[0].id, to: "F")
        // C stays, E->F, G->A (a tie with F, broken upwards like the root C->F), D (scale note) stays.
        XCTAssertEqual(e.composition.notes.map(\.pitch), [60, 65, 69, 62])
        XCTAssertEqual(report, ChordChangeReport(chordsChanged: 1, notesMoved: 2))
        XCTAssertEqual(e.composition.chords[0].symbol, "F")
        XCTAssertTrue(CompositionValidator().validate(e.composition).isValid)
        for n in e.composition.notes {
            let pos = try XCTUnwrap(n.position)
            XCTAssertEqual(e.composition.tuning.openPitch(string: pos.string) + e.composition.capo + pos.fret, n.pitch, "fret re-mapped")
        }
        e.undo()
        XCTAssertEqual(e.composition, before, "one undo step")
    }

    func testChordChangeToABorrowedChordAndKeepOption() throws {
        var e = try song([60, 64, 67, 71], chords: ["C"])
        try e.changeChord(id: e.composition.chords[0].id, to: "Cm")
        XCTAssertEqual(e.composition.notes.map(\.pitch), [60, 63, 67, 71], "E->Eb; B is not changed by a Cm triad")
        var b = try song([60, 64, 67, 71], chords: ["C"])
        try b.changeChord(id: b.composition.chords[0].id, to: "Cm7")
        XCTAssertEqual(b.composition.notes.map(\.pitch), [60, 63, 67, 70], "Cm7 brings Bb")
        var k = try song([60, 64, 67, 71], chords: ["C"])
        try k.changeChord(id: k.composition.chords[0].id, to: "Am", melody: .keep)
        XCTAssertEqual(k.composition.notes.map(\.pitch), [60, 64, 67, 71])
        XCTAssertEqual(k.composition.chords[0].symbol, "Am")
    }

    func testChordChangeOnlyTouchesNotesUnderThatChord() throws {
        var e = try song([64, 64, 64, 64, 64, 64, 64, 64], chords: ["C", "C"])
        let ids = e.composition.chords.map(\.id)
        XCTAssertEqual(ids.count, 1, "two bars of C are one chord")
        _ = try e.addChord(at: Composition.blank().timeSignature.measureTicks, symbol: "C")
        XCTAssertEqual(e.composition.chords.count, 1, "same chord at an existing start just renames it")
        var f = try song([64, 64, 64, 64, 64, 64, 64, 64], chords: ["C", "G"])
        let r = try f.changeChord(id: f.composition.chords[1].id, to: "Ab")
        XCTAssertEqual(r.notesMoved, 4)
        XCTAssertEqual(f.composition.notes.map(\.pitch), [64, 64, 64, 64, 63, 63, 63, 63])
    }

    func testChangeAllMatchingChordsAndProgression() throws {
        var e = try song([67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67], chords: ["C", "Em", "C"])
        let r = try e.changeChord(id: e.composition.chords[0].id, to: "Am", allMatching: true)
        XCTAssertEqual(r.chordsChanged, 2)
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["Am", "Em", "Am"])
        XCTAssertEqual(e.composition.notes.prefix(4).map(\.pitch), [69, 69, 69, 69], "G -> A over Am")
        XCTAssertEqual(e.composition.notes[4].pitch, 67, "Em bar untouched")
        let p = try e.setProgression(["E", "G"], barsPerChord: 1)
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["E", "G", "E"])
        XCTAssertEqual(p.notesMoved, 8, "A over Am -> G# over E (bars 1 and 3); G stays over G")
        XCTAssertEqual(e.composition.notes.prefix(4).map(\.pitch), [68, 68, 68, 68])
        XCTAssertThrowsError(try e.setProgression(["Q"], barsPerChord: 1))
    }

    func testAddAndRemoveChords() throws {
        var e = try song([], chords: ["C", "C"])
        let mt = e.composition.timeSignature.measureTicks
        let id = try e.addChord(at: mt + Ticks.half, symbol: "G7")
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["C", "G7"])
        XCTAssertEqual(e.composition.chords.map(\.duration), [mt + Ticks.half, Ticks.half])
        try e.removeChord(id: id)
        XCTAssertEqual(e.composition.chords.map(\.duration), [2 * mt])
        XCTAssertThrowsError(try e.addChord(at: 0, symbol: "Zz"))
    }

    func testBarEditsKeepTheChordTrackInStep() throws {
        var e = try song([60, 62, 64, 65], chords: ["C", "F", "G", "C"])
        let mt = e.composition.timeSignature.measureTicks
        try e.insertBars(at: 1, count: 1)
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["C", "F", "G", "C"])
        XCTAssertEqual(e.composition.chords.map(\.start), [0, 2 * mt, 3 * mt, 4 * mt])
        try e.deleteBars(2...2)
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["C", "G", "C"])
        XCTAssertEqual(e.composition.chords.last?.end, e.composition.totalTicks)
        try e.duplicateBars(0...0)
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["C", "G", "C"])
        XCTAssertEqual(e.composition.chords[0].duration, 2 * mt, "bar 1 (C) and its copy merge")
        XCTAssertEqual(e.composition.chords[1].start, 3 * mt, "the empty inserted bar stays without a chord")
        try e.setKey(MusicKey(tonic: 2, mode: .major), scale: .major, transposeNotes: true)
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["D", "A", "D"])
        try e.setKey(MusicKey(tonic: 4, mode: .major), scale: .major, transposeNotes: false)
        XCTAssertEqual(e.composition.chords.map(\.symbol), ["D", "A", "D"], "only the signature changed")
        try e.setTimeSignature(TimeSignature(beats: 3, beatUnit: 4))
        XCTAssertLessThanOrEqual(e.composition.chords.last?.end ?? 0, e.composition.totalTicks)
        XCTAssertTrue(CompositionValidator().validate(e.composition).isValid)
    }

    func testDuplicatingBarsInsideALongChordKeepsItsTail() throws {
        var c = Composition.blank(title: "T", key: cMajor, bars: 4)
        let mt = c.timeSignature.measureTicks
        c.chords = [ChordEvent(start: 0, duration: 4 * mt, symbol: "C")]
        var e = CompositionEditor(composition: c)
        try e.duplicateBars(0...1)
        XCTAssertEqual(e.composition.barCount, 6)
        XCTAssertEqual(e.composition.chords.count, 1)
        XCTAssertEqual(e.composition.chords[0].duration, 6 * mt)
    }

    // MARK: Playback

    func testChordPadPlaysUnderTheGuitar() throws {
        var c = Composition.blank(title: "Pad", key: cMajor, bars: 2)
        c.chords = ChordPad.layout(["C", "G/B"], barsPerChord: 1, bars: 2, timeSignature: .fourFour)
        let off = PlaybackSchedule(composition: c, options: PlaybackOptions(), sampleRate: 22_050)
        XCTAssertTrue(off.chords.isEmpty)
        let on = PlaybackSchedule(composition: c, options: PlaybackOptions(chordPad: true), sampleRate: 22_050)
        XCTAssertEqual(on.chords.count, 2)
        XCTAssertEqual(on.chords[1].pitches.first, 47, "slash bass B")
        let synth = GuitarSynth(sampleRate: 22_050, voice: .clean)
        let silent = synth.renderOffline(off, tailSeconds: 0.2)
        XCTAssertEqual(silent.map { abs($0) }.max() ?? 0, 0, accuracy: 1e-6)
        let pad = synth.renderOffline(on, tailSeconds: 0.5)
        let peak = pad.map { abs($0) }.max() ?? 0
        XCTAssertGreaterThan(peak, 0.05)
        XCTAssertLessThan(peak, 1.0)
        let preview = try XCTUnwrap(PlaybackSchedule.padPreview(symbol: "Am7", sampleRate: 22_050))
        XCTAssertGreaterThan(synth.renderOffline(preview, tailSeconds: 0.2).map { abs($0) }.max() ?? 0, 0.05)
        XCTAssertNil(PlaybackSchedule.padPreview(symbol: "nope", sampleRate: 22_050))

        let prog = try XCTUnwrap(PlaybackSchedule.padProgression(["C", "nope", "Am", "F"], secondsPerChord: 0.5, sampleRate: 22_050))
        XCTAssertEqual(prog.chords.count, 3, "the unreadable symbol is skipped")
        XCTAssertEqual(prog.chords.map(\.startSample), [0, 11_025, 22_050])
        XCTAssertEqual(prog.chords[1].pitches.first, 45, "A in the bass")
        XCTAssertGreaterThan(Set(prog.chords[0].pitches.dropFirst()).intersection(prog.chords[1].pitches.dropFirst()).count, 0,
                             "C and Am share notes, so the voicing keeps them")
        let heard = synth.renderOffline(prog, tailSeconds: 0.2)
        XCTAssertLessThan(heard.map { abs($0) }.max() ?? 1, 1.0)
        XCTAssertGreaterThan(heard[22_050 + 5_000..<22_050 + 8_000].map { abs($0) }.max() ?? 0, 0.02, "the third chord sounds")
        XCTAssertNil(PlaybackSchedule.padProgression(["nope"], secondsPerChord: 1, sampleRate: 22_050))
    }

    // MARK: Notation and files

    func testChordSymbolsSitOverTheirBeats() throws {
        var c = try LocalMelodyGenerator().generate(GenerationRequest(bars: 4, seed: 9)).composition
        c.chords = ChordPad.layout(["Em", "C", "G", "D"], barsPerChord: 1, bars: 4, timeSignature: c.timeSignature)
        let layout = NotationLayout(composition: c, availableWidth: 360)
        let placed = layout.systems.flatMap(\.chords)
        XCTAssertEqual(placed.map(\.symbol), ["Em", "C", "G", "D"])
        for s in layout.systems {
            for (a, b) in zip(s.chords, s.chords.dropFirst()) { XCTAssertLessThan(a.x, b.x) }
        }
    }

    func testMusicXMLKeepsChords() throws {
        var c = try LocalMelodyGenerator().generate(GenerationRequest(key: cMajor, scale: .major, bars: 4, seed: 5)).composition
        c.chords = [ChordEvent(start: 0, duration: 192, symbol: "Cmaj7"), ChordEvent(start: 192, duration: 192, symbol: "G/B"),
                    ChordEvent(start: 384, duration: 192, symbol: "Bb"), ChordEvent(start: 576, duration: 192, symbol: "Fm6")]
        let xml = MusicXMLExporter.export(c)
        XCTAssertTrue(xml.contains("<kind text=\"maj7\">major-seventh</kind>"))
        XCTAssertTrue(xml.contains("<bass><bass-step>B</bass-step></bass>"))
        let back = try SheetImporter.importSheet(Data(xml.utf8), fileName: "x.musicxml").composition
        XCTAssertEqual(back.chords.map(\.symbol), ["Cmaj7", "G/B", "Bb", "Fm6"])
        XCTAssertEqual(back.chords.map(\.start), [0, 192, 384, 576])
        XCTAssertEqual(back.chords.last?.end, back.totalTicks)
    }

    func testMusicXMLHarmonyFromOtherAppsIsRead() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise version="3.1"><part-list><score-part id="P1"><part-name>Guitar</part-name></score-part></part-list>
        <part id="P1"><measure number="1">
          <attributes><divisions>2</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
          <harmony><root><root-step>D</root-step></root><kind>minor-seventh</kind></harmony>
          <note><pitch><step>D</step><octave>4</octave></pitch><duration>4</duration><type>half</type></note>
          <harmony><root><root-step>G</root-step></root><kind>dominant</kind><degree><degree-value>9</degree-value><degree-alter>-1</degree-alter><degree-type>add</degree-type></degree></harmony>
          <note><pitch><step>B</step><octave>3</octave></pitch><duration>4</duration><type>half</type></note>
        </measure><measure number="2">
          <harmony><root><root-step>C</root-step></root><kind text="">major</kind><bass><bass-step>E</bass-step></bass></harmony>
          <harmony><root><root-step>X</root-step></root><kind>major</kind><offset>2</offset></harmony>
          <note><pitch><step>C</step><octave>4</octave></pitch><duration>8</duration><type>whole</type></note>
        </measure></part></score-partwise>
        """
        let r = try SheetImporter.importSheet(Data(xml.utf8), fileName: "other.xml")
        XCTAssertEqual(r.composition.chords.map(\.symbol), ["Dm7", "G7b9", "C/E"])
        XCTAssertEqual(r.composition.chords.map(\.start), [0, 96, 192])
        XCTAssertTrue(r.warnings.contains { $0.contains("chord symbol") })
    }

    func testMIDIKeepsChords() throws {
        var c = try LocalMelodyGenerator().generate(GenerationRequest(bars: 4, seed: 6)).composition
        c.chords = ChordPad.layout(["Em", "Am7", "B7", "Em"], barsPerChord: 1, bars: 4, timeSignature: c.timeSignature)
        let data = MIDIExporter.export(c)
        let parsed = try MIDIFileSummary(data: data)
        XCTAssertEqual(parsed.trackCount, 3)
        let r = try SheetImporter.importSheet(data, fileName: "x.mid")
        XCTAssertEqual(r.composition.chords.map(\.symbol), ["Em", "Am7", "B7", "Em"].reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } })
        XCTAssertEqual(r.composition.notes.map(\.pitch), c.notes.map(\.pitch), "the chord track is not mistaken for the melody")
        XCTAssertEqual(try SheetImporter.inspect(data, fileName: "x.mid").parts.count, 1)
    }

    func testValidatorAcceptsBorrowedChordTones() throws {
        var c = Composition.blank(title: "V", key: cMajor, bars: 1)
        c.chords = [ChordEvent(start: 0, duration: 192, symbol: "Eb")]
        var e = CompositionEditor(composition: c)
        for (i, p) in [63, 67, 70, 63].enumerated() { try e.enterPitch(tick: i * Ticks.quarter, pitch: p, duration: Ticks.quarter) }
        XCTAssertFalse(CompositionValidator().validate(e.composition).warnings.contains { $0.code == "key" })
        var bare = e.composition
        bare.chords = []
        XCTAssertTrue(CompositionValidator().validate(bare).warnings.contains { $0.code == "key" })
    }

    // MARK: Cloud contract

    func testContractCarriesChords() throws {
        let req = GenerationRequest(key: cMajor, scale: .major, bars: 4, chordProgression: ChordProgression(symbols: ["C", "G"], barsPerChord: 2))
        let dto = AIContract.Request(req)
        XCTAssertEqual(dto.chords, [AIContract.ChordDTO(symbol: "C", startBeat: 0, durationBeats: 8), AIContract.ChordDTO(symbol: "G", startBeat: 8, durationBeats: 8)])
        XCTAssertNil(AIContract.Request(GenerationRequest()).chords)
        let local = try LocalMelodyGenerator().generate(GenerationRequest(key: cMajor, scale: .major, bars: 4, seed: 1)).composition
        var song = AIContract.song(from: local)
        XCTAssertEqual(song.chords?.count, local.chords.count)
        song.chords = [AIContract.ChordDTO(symbol: "Am", startBeat: 0, durationBeats: 16), AIContract.ChordDTO(symbol: "??", startBeat: 4, durationBeats: 4)]
        let auto = try AIContract.composition(from: AIContract.Response(song: song, model: "m", contractVersion: 1),
                                              request: GenerationRequest(key: cMajor, scale: .major, bars: 4))
        XCTAssertEqual(auto.composition.chords.map(\.symbol), ["Am"])
        XCTAssertTrue(auto.warnings.contains { $0.contains("chord symbol") })
        let fixed = try AIContract.composition(from: AIContract.Response(song: song, model: "m", contractVersion: 1), request: req)
        XCTAssertEqual(fixed.composition.chords.map(\.symbol), ["C", "G"], "the user's chords win")
    }
}
