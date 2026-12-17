import XCTest
@testable import FWordCore

final class ChordTests: XCTestCase {
    private func tuning(_ id: String) -> Tuning {
        Tuning.presets.first { $0.id == id } ?? .standard
    }

    func testFixtureShapesAreNamed() throws {
        var checked = 0
        for line in ChordFixtures.lines where line.kind == "shape" {
            let head = line.fields[0].split(separator: " ").map(String.init)
            let (t, capo, shape) = (tuning(head[0]), Int(head[1])!, head[2])
            let frets = try XCTUnwrap(Chords.frets(fromShape: shape), shape)
            let names = Chords.name(frets: frets, tuning: t, capo: capo)
            XCTAssertEqual(names.first?.symbol, line.fields[1], "\(head) → \(names.prefix(4).map(\.symbol))")
            let also = line.fields.count > 2 ? line.fields[2].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } : []
            for a in also where !a.isEmpty {
                XCTAssertTrue(names.prefix(3).contains { $0.symbol == a }, "\(shape) top 3 \(names.prefix(3).map(\.symbol)) lacks \(a)")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 50)
    }

    func testFixtureSymbolsAreRead() throws {
        var checked = 0
        for line in ChordFixtures.lines where line.kind == "parse" {
            let readings = try Chords.parse(line.fields[0])
            let expected = line.fields[1].components(separatedBy: " ; ")
            XCTAssertEqual(readings.count, expected.count, "\(line.fields[0]) → \(readings.map(\.symbol))")
            for (r, e) in zip(readings, expected) {
                let parts = e.components(separatedBy: " = ")
                XCTAssertEqual(r.symbol, parts[0], line.fields[0])
                XCTAssertEqual(r.toneNames.joined(separator: " "), parts[1], "\(line.fields[0]) as \(r.symbol)")
            }
            checked += 1
        }
        XCTAssertGreaterThan(checked, 60)
    }

    func testFixtureOnNamesNotesAndErrors() throws {
        for line in ChordFixtures.lines {
            switch line.kind {
            case "on":
                XCTAssertEqual(try Chords.parse(line.fields[0]).first?.onName, line.fields[1])
            case "note":
                let notes = try Chords.parse(line.fields[0]).flatMap(\.notes)
                XCTAssertTrue(notes.contains { $0.contains(line.fields[1]) }, "\(line.fields[0]) notes \(notes)")
            case "error":
                XCTAssertThrowsError(try Chords.parse(line.fields[0]), line.fields[0]) { error in
                    let message = (error as? ChordParseError)?.message ?? ""
                    XCTAssertFalse(message.isEmpty)
                    if line.fields.count > 1, !line.fields[1].isEmpty {
                        XCTAssertTrue(message.contains(line.fields[1]), "\(line.fields[0]): \(message)")
                    }
                }
            default:
                break
            }
        }
    }

    func testFixtureVoicingsAreOffered() throws {
        for line in ChordFixtures.lines where line.kind == "voicing" {
            let head = line.fields[1].split(separator: " ").map(String.init)
            let reading = try XCTUnwrap(try Chords.parse(line.fields[0]).first)
            let shapes = Chords.voicings(for: reading, tuning: tuning(head[0]), capo: Int(head[1])!).map(\.shape)
            XCTAssertTrue(shapes.contains(line.fields[2]), "\(line.fields[0]) \(head): \(shapes)")
        }
    }

    func testFixtureFirstShapes() throws {
        var checked = 0
        for line in ChordFixtures.lines where line.kind == "first" {
            XCTAssertEqual(Chords.voicings(for: try Chords.parse(line.fields[0])[0]).first?.shape, line.fields[1], line.fields[0])
            checked += 1
        }
        XCTAssertGreaterThan(checked, 25)
    }

    /// Asus9, B11add9 and "G on B", the examples from the request, in full.
    func testRequestExamples() throws {
        let asus9 = try Chords.parse("Asus9")
        XCTAssertEqual(asus9.map(\.symbol), ["A9sus4", "Asus2"])
        XCTAssertEqual(asus9[0].tones.map(\.label), ["1", "4", "5", "b7", "9"])
        XCTAssertEqual(asus9[1].tones.map(\.label), ["1", "2", "5"])

        let b11 = try Chords.parse("B11add9")
        XCTAssertEqual(b11[0].symbol, "B11")
        XCTAssertEqual(b11[0].tones.map(\.label), ["1", "3", "5", "b7", "9", "11"])
        // The 9th was asked for, so shapes keep it; the 3rd and 5th may be left out.
        XCTAssertEqual(b11[0].optional, [ChordInterval(3), ChordInterval(5)])
        XCTAssertEqual(b11[1].symbol, "Badd9add11")

        let gOnB = try Chords.parse("G on B")
        XCTAssertEqual(gOnB.count, 1)
        XCTAssertEqual(gOnB[0].symbol, "G/B")
        XCTAssertEqual(gOnB[0].onName, "G on B")
        XCTAssertEqual(gOnB[0].bassName, "B")
        XCTAssertEqual(gOnB[0].bass, 11)
        XCTAssertEqual(try Chords.parse("G/B"), try Chords.parse("G/B"))

        // Shapes of the examples name back to them.
        let a = Chords.name(frets: [nil, 0, 0, 0, 0, 0])
        XCTAssertEqual(a.first?.symbol, "A9sus4")
        XCTAssertEqual(a.first?.aliases, ["A9sus", "Asus9"])
        let g = Chords.name(frets: [nil, 2, 0, 0, 0, 3])
        XCTAssertEqual(g.first?.symbol, "G/B")
        XCTAssertEqual(g.first?.onName, "G on B")
        XCTAssertEqual(g.first?.description, "G major, B in the bass")
    }

    func testEveryVoicingSoundsTheChordWithTheRightBass() throws {
        let symbols = ["", "m", "7", "m7", "maj7", "sus2", "sus4", "add9", "6", "m6", "9", "m9", "7sus4", "m7b5", "dim7", "aug",
                       "11", "13", "7#9", "6/9", "9sus4", "maj9", "m(maj7)", "5"]
        let roots = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
        var total = 0
        for root in roots {
            for suffix in symbols {
                for bass in ["", "/E", "/G"] {
                    let text = root + suffix + bass
                    let reading = try XCTUnwrap(try Chords.parse(text).first, text)
                    let voicings = Chords.voicings(for: reading)
                    if bass.isEmpty { XCTAssertGreaterThanOrEqual(voicings.count, 3, "\(text) has few shapes") }
                    let required = Set(reading.tones.filter { !reading.optional.contains($0) }.map { (reading.root + $0.pitchClass) % 12 })
                    for v in voicings {
                        let pitches = Chords.pitches(frets: v.frets)
                        let pcs = Set(pitches.map { $0 % 12 })
                        XCTAssertEqual(pitches.min().map { $0 % 12 }, reading.bass ?? reading.root, "\(text) \(v.shape) bass")
                        XCTAssertTrue(required.isSubset(of: pcs), "\(text) \(v.shape) misses a tone")
                        XCTAssertTrue(pcs.isSubset(of: reading.pitchClasses.union([reading.bass ?? reading.root])), "\(text) \(v.shape) has a wrong note")
                        let fretted = v.frets.compactMap { $0 }.filter { $0 > 0 }
                        XCTAssertLessThanOrEqual((fretted.max() ?? 0) - (fretted.min() ?? 0), 3, "\(text) \(v.shape) stretch")
                        total += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(total, 2000)
    }

    /// Shapes for a typed chord are named back as that chord (unless the shape leaves out the 3rd,
    /// which can make another name the usual one, e.g. B11 without its 3rd is B9sus4).
    func testVoicingsNameBackToTheTypedChord() throws {
        let symbols = ["", "m", "7", "m7", "maj7", "sus2", "sus4", "add9", "6", "m6", "9", "m9", "7sus4", "m7b5", "aug",
                       "13", "7#9", "6/9", "9sus4", "maj9", "m(maj7)", "5", "/E", "m/G", "7/G"]
        var misses: [String] = []
        for root in ["C", "D", "E", "F", "G", "A", "B", "Bb", "F#"] {
            for suffix in symbols {
                let reading = try Chords.parse(root + suffix)[0]
                for v in Chords.voicings(for: reading) {
                    let names = Chords.name(frets: v.frets, limit: 3).map(\.symbol)
                    let thirdLeftOut = reading.tones.contains { $0.degree == 3 } &&
                        !Set(Chords.pitches(frets: v.frets).map { $0 % 12 }).contains { pc in reading.tones.contains { $0.degree == 3 && (reading.root + $0.pitchClass) % 12 == pc } }
                    if !names.contains(reading.symbol) && !thirdLeftOut {
                        misses.append("\(reading.symbol) \(v.shape) → \(names)")
                    }
                }
            }
        }
        for m in misses { print("MISS \(m)") }
        XCTAssertEqual(misses, [], "\(misses.count) shapes name to something else")
    }

    /// The Android core hashes the same walk through the engine to the same digest.
    func testSameAnswersAsTheAndroidCore() throws {
        let expected = try XCTUnwrap(ChordFixtures.lines.first { $0.kind == "digest" }).fields[0]
        XCTAssertEqual(ChordParity.digest(try ChordParity.text()), expected)
    }

    func testShapeStrings() {
        XCTAssertEqual(Chords.shapeString([nil, 2, 0, 0, 0, 3]), "x20003")
        XCTAssertEqual(Chords.shapeString([nil, nil, 10, 12, 12, 12]), "x-x-10-12-12-12")
        XCTAssertEqual(Chords.frets(fromShape: "x20003"), [nil, 2, 0, 0, 0, 3])
        XCTAssertEqual(Chords.frets(fromShape: "X-X-10-12-12-12"), [nil, nil, 10, 12, 12, 12])
        XCTAssertNil(Chords.frets(fromShape: "x2000"))
        XCTAssertNil(Chords.frets(fromShape: "x2000q"))
    }

    func testTooFewNotesHaveNoName() {
        XCTAssertEqual(Chords.name(frets: [nil, nil, nil, nil, nil, 0]), [])
        XCTAssertEqual(Chords.name(frets: [0, 2, 2, nil, nil, nil]).first?.symbol, "E5")
        XCTAssertEqual(Chords.name(frets: [nil, 3, 2, nil, nil, nil]).first?.symbol, "C(no5)")
        // A tritone or a second alone is not a chord.
        XCTAssertEqual(Chords.name(frets: [nil, 3, 4, nil, nil, nil]), [])
    }

    func testStrumLetsEveryStringRing() {
        let sr = 44_100.0
        let s = PlaybackSchedule.strum(frets: [nil, 3, 2, 0, 1, 0], tuning: .standard, sampleRate: sr)
        XCTAssertTrue(s.ringsTogether)
        XCTAssertEqual(s.notes.map(\.pitch), [48, 52, 55, 60, 64])
        XCTAssertEqual(s.notes.map(\.string), [5, 4, 3, 2, 1])
        XCTAssertEqual(s.notes.map(\.startSample), s.notes.map(\.startSample).sorted())
        XCTAssertLessThan(s.notes.last!.startSample, Int(0.2 * sr))
        // Capo moves every note up.
        XCTAssertEqual(PlaybackSchedule.strum(frets: [nil, 0, 2, 2, 1, 0], tuning: .standard, capo: 2, sampleRate: sr).notes.map(\.pitch),
                       [47, 54, 59, 62, 66])

        func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(1, x.count))).squareRoot() }
        // Energy at one frequency (Goertzel).
        func level(_ x: ArraySlice<Float>, hz: Double) -> Double {
            let w = 2 * Double.pi * hz / sr
            var a = 0.0, b = 0.0
            for v in x { let c = Double(v) + 2 * cos(w) * a - b; b = a; a = c }
            return (a * a + b * b - 2 * cos(w) * a * b).squareRoot() / Double(x.count)
        }
        for voice in GuitarVoice.allCases {
            let chord = GuitarSynth(sampleRate: sr, voice: voice).renderOffline(s)
            var single = s
            single.ringsTogether = false
            let damped = GuitarSynth(sampleRate: sr, voice: voice).renderOffline(single)
            XCTAssertTrue(chord.allSatisfy { $0.isFinite && abs($0) <= 1 }, "\(voice)")
            let window = Int(0.6 * sr)..<Int(1.2 * sr)
            // The low C (130.8 Hz, the 5th string) still rings after the whole strum; a single line would have damped it.
            XCTAssertGreaterThan(level(chord[window], hz: 130.81), 3 * level(damped[window], hz: 130.81), "\(voice)")
            XCTAssertGreaterThan(rms(chord[window]), 0.01, "\(voice)")
        }
    }
}
