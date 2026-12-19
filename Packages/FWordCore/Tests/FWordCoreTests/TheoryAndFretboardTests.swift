import XCTest
@testable import FWordCore

final class TheoryTests: XCTestCase {
    func testKeySignatures() {
        XCTAssertEqual(MusicKey(tonic: 0, mode: .major).fifths, 0)
        XCTAssertEqual(MusicKey(tonic: 7, mode: .major).fifths, 1)
        XCTAssertEqual(MusicKey(tonic: 4, mode: .major).fifths, 4)
        XCTAssertEqual(MusicKey(tonic: 5, mode: .major).fifths, -1)
        XCTAssertEqual(MusicKey(tonic: 9, mode: .minor).fifths, 0)
        XCTAssertEqual(MusicKey(tonic: 4, mode: .minor).fifths, 1)
        XCTAssertEqual(MusicKey(tonic: 2, mode: .minor).fifths, -1)
        XCTAssertEqual(MusicKey(tonic: 11, mode: .major).fifths, 5)
        XCTAssertEqual(MusicKey(tonic: 10, mode: .major).tonicName, "Bb")
        XCTAssertEqual(MusicKey(tonic: 1, mode: .minor).tonicName, "C#")
    }

    func testSpellingInKeys() {
        // F# in G major is diatonic (no accidental needed beyond key signature).
        let fs = PitchSpeller.spell(midi: 66, fifths: 1)
        XCTAssertEqual(fs.stepLetter, "F"); XCTAssertEqual(fs.alter, 1); XCTAssertEqual(fs.octave, 4)
        // Bb in F major.
        let bb = PitchSpeller.spell(midi: 70, fifths: -1)
        XCTAssertEqual(bb.stepLetter, "B"); XCTAssertEqual(bb.alter, -1)
        // Chromatic note in a flat key uses a flat.
        let db = PitchSpeller.spell(midi: 61, fifths: -2)
        XCTAssertEqual(db.stepLetter, "D"); XCTAssertEqual(db.alter, -1)
        XCTAssertEqual(PitchSpeller.name(midi: 40), "E2")
        XCTAssertEqual(PitchSpeller.pitchClass(of: "Eb"), 3)
        XCTAssertEqual(PitchSpeller.pitchClass(of: "F#"), 6)
    }

    func testScales() {
        let s = Scale(tonic: 4, type: .minorPentatonic)
        XCTAssertEqual(s.pitchClasses, [4, 7, 9, 11, 2])
        XCTAssertTrue(s.contains(64))
        XCTAssertFalse(s.contains(65))
        XCTAssertEqual(Scale(tonic: 0, type: .major).nearest(to: 61), 60)
    }

    func testTimeSignatures() {
        XCTAssertEqual(TimeSignature.fourFour.measureTicks, 192)
        XCTAssertEqual(TimeSignature.threeFour.measureTicks, 144)
        XCTAssertEqual(TimeSignature.sixEight.measureTicks, 144)
        XCTAssertEqual(TimeSignature.sixEight.pulseTicks, 72)
        XCTAssertEqual(TimeSignature.twoFour.pulsesPerMeasure, 2)
    }
}

final class FretboardMapperTests: XCTestCase {
    let mapper = FretboardMapper(tuning: .standard, capo: 0, maxFret: 22, difficulty: .advanced)

    func testStandardTuningStrings() {
        XCTAssertEqual(Tuning.standard.openPitch(string: 6), 40)
        XCTAssertEqual(Tuning.standard.openPitch(string: 1), 64)
        XCTAssertEqual(mapper.lowestPitch, 40)
        XCTAssertEqual(mapper.highestPitch, 86)
    }

    func testEveryCandidateProducesThePitch() {
        for p in 40...86 {
            let cands = mapper.candidates(for: p)
            XCTAssertFalse(cands.isEmpty, "pitch \(p)")
            for c in cands { XCTAssertEqual(mapper.pitch(of: c), p) }
        }
        XCTAssertTrue(mapper.candidates(for: 39).isEmpty)
        XCTAssertTrue(mapper.candidates(for: 87).isEmpty)
    }

    func testCapoAndAlternateTunings() {
        let capo = FretboardMapper(tuning: .standard, capo: 3, maxFret: 22, difficulty: .advanced)
        XCTAssertEqual(capo.lowestPitch, 43)
        XCTAssertFalse(capo.isPlayable(40))
        XCTAssertEqual(capo.pitch(of: FretPosition(string: 6, fret: 0)), 43)
        let dropD = FretboardMapper(tuning: .dropD, capo: 0, maxFret: 22, difficulty: .advanced)
        XCTAssertTrue(dropD.isPlayable(38))
        XCTAssertEqual(dropD.candidates(for: 38), [FretPosition(string: 6, fret: 0)])
        let eb = FretboardMapper(tuning: .eFlatStandard, capo: 0, maxFret: 22, difficulty: .advanced)
        XCTAssertFalse(eb.isPlayable(38))
        XCTAssertTrue(eb.isPlayable(39))
    }

    func testOutOfRangeIsFoldedByOctave() {
        let n = NoteEvent(pitch: 28, start: 0, duration: 48)
        let r = mapper.map([n], secondsPerTick: 0.01)
        XCTAssertEqual(r.notes.first?.pitch, 40)
        XCTAssertEqual(r.warnings.first?.kind, .transposedOctave)
    }

    func testScaleRunStaysInPosition() {
        // A-minor pentatonic phrase (A3...C5), played as 16ths at 120 BPM: one hand position.
        let pitches = [57, 60, 62, 64, 67, 69, 72, 69, 67, 64, 62, 60]
        let notes = pitches.enumerated().map { NoteEvent(pitch: $1, start: $0 * 12, duration: 12) }
        let r = mapper.map(notes, secondsPerTick: 60.0 / 120 / 48)
        let frets = r.notes.compactMap { $0.position?.fret }
        XCTAssertEqual(frets.count, pitches.count)
        let fretted = frets.filter { $0 > 0 }
        XCTAssertLessThanOrEqual((fretted.max() ?? 0) - (fretted.min() ?? 0), 4, "frets: \(frets)")
    }

    func testTwoOctaveRunShiftsPositionFewTimes() {
        // A3...A5 cannot fit one position; a guitarist shifts once or twice, not on every note.
        let pitches = [57, 60, 62, 64, 67, 69, 72, 74, 76, 79, 81]
        let notes = pitches.enumerated().map { NoteEvent(pitch: $1, start: $0 * 24, duration: 24) }
        let r = mapper.map(notes, secondsPerTick: 60.0 / 100 / 48)
        let strings = r.notes.compactMap { $0.position?.string }
        let frets = r.notes.compactMap { $0.position?.fret }
        // Not more than 4 notes on the high E string (no climbing up a single string).
        XCTAssertLessThanOrEqual(strings.filter { $0 == 1 }.count, 4, "strings \(strings) frets \(frets)")
        var shifts = 0
        for (a, b) in zip(frets, frets.dropFirst()) where a > 0 && b > 0 && abs(a - b) > 4 { shifts += 1 }
        XCTAssertLessThanOrEqual(shifts, 2, "frets \(frets)")
    }

    func testLegatoTechniquesStayOnOneString() {
        var a = NoteEvent(pitch: 69, start: 0, duration: 24)
        var b = NoteEvent(pitch: 71, start: 24, duration: 24, technique: .hammerOn)
        var c = NoteEvent(pitch: 69, start: 48, duration: 24, technique: .pullOff)
        a.velocity = 90; b.velocity = 80; c.velocity = 80
        let r = mapper.map([a, b, c], secondsPerTick: 0.005)
        XCTAssertEqual(r.notes[1].technique, .hammerOn)
        XCTAssertEqual(r.notes[2].technique, .pullOff)
        XCTAssertEqual(r.notes[0].position?.string, r.notes[1].position?.string)
        XCTAssertEqual(r.notes[1].position?.string, r.notes[2].position?.string)
    }

    func testImpossibleTechniquesAreRemoved() {
        // A bend on the lowest open E is impossible.
        let n = NoteEvent(pitch: 40, start: 0, duration: 48, technique: .bend, bendSemitones: 2)
        let r = mapper.map([n], secondsPerTick: 0.01)
        XCTAssertEqual(r.notes[0].technique, .normal)
        // Hammer-on downwards cannot exist.
        let x = NoteEvent(pitch: 64, start: 0, duration: 24)
        let y = NoteEvent(pitch: 62, start: 24, duration: 24, technique: .hammerOn)
        let r2 = mapper.map([x, y], secondsPerTick: 0.01)
        XCTAssertEqual(r2.notes[1].technique, .normal)
    }

    func testBeginnerPrefersLowPositions() {
        let beginner = FretboardMapper(tuning: .standard, capo: 0, maxFret: 12, difficulty: .beginner)
        let notes = [64, 65, 67, 69, 67, 65, 64].enumerated().map { NoteEvent(pitch: $1, start: $0 * 48, duration: 48) }
        let r = beginner.map(notes, secondsPerTick: 0.01)
        XCTAssertTrue(r.notes.allSatisfy { ($0.position?.fret ?? 99) <= 5 }, "\(r.notes.map { $0.position! })")
    }

    /// Advanced parts are held in the middle of the neck, as players do (eval/guitarset): this
    /// A minor pentatonic phrase used to drift down to frets 2-5 and an open-position fingering.
    func testAdvancedPartsStayInTheMiddleOfTheNeck() {
        let notes = [57, 60, 62, 64, 67, 69, 67, 64, 62, 60, 57].enumerated().map { NoteEvent(pitch: $1, start: $0 * 24, duration: 24) }
        let secondsPerTick = 60.0 / 100 / Double(Ticks.perQuarter)
        for difficulty in [Difficulty.advanced, .professional] {
            let r = FretboardMapper(tuning: .standard, capo: 0, maxFret: 22, difficulty: difficulty).map(notes, secondsPerTick: secondsPerTick)
            let frets = r.notes.compactMap { $0.position?.fret }
            XCTAssertEqual(frets.count, notes.count)
            XCTAssertTrue(frets.allSatisfy { (3...10).contains($0) }, "\(difficulty): \(r.notes.map { $0.position! })")
        }
        let beginner = FretboardMapper(tuning: .standard, capo: 0, maxFret: 12, difficulty: .beginner).map(notes, secondsPerTick: secondsPerTick)
        XCTAssertTrue(beginner.notes.allSatisfy { ($0.position?.fret ?? 99) <= 5 }, "\(beginner.notes.map { $0.position! })")
    }
}
