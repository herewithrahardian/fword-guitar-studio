import XCTest
@testable import FWordCore

final class GeneratorTests: XCTestCase {
    let generator = LocalMelodyGenerator()

    func assertSound(_ c: Composition, file: StaticString = #filePath, line: UInt = #line) {
        let report = CompositionValidator().validate(c)
        XCTAssertTrue(report.isValid, report.errors.map(\.description).joined(separator: "\n"), file: file, line: line)
        XCTAssertFalse(c.notes.isEmpty, file: file, line: line)
        for (a, b) in zip(c.notes, c.notes.dropFirst()) {
            XCTAssertLessThanOrEqual(a.end, b.start, "monophonic", file: file, line: line)
        }
        let covered = c.sections.reduce(0) { $0 + $1.barCount }
        XCTAssertEqual(covered, c.barCount, "sections cover the song", file: file, line: line)
    }

    func testEveryGenreMoodStyleCombination() throws {
        var seed: UInt64 = 1
        for genre in Genre.allCases {
            for mood in Mood.allCases {
                for style in MelodyStyle.allCases {
                    seed += 1
                    let req = GenerationRequest(genre: genre, mood: mood, style: style,
                                                key: MusicKey(tonic: Int(seed % 12), mode: mood.prefersMinor ? .minor : .major),
                                                scale: ScaleType.allCases[Int(seed) % ScaleType.allCases.count],
                                                tempo: 40 + Int(seed * 37 % 181), timeSignature: TimeSignature.presets[Int(seed) % 4],
                                                bars: [4, 8, 16, 32][Int(seed) % 4], difficulty: Difficulty.allCases[Int(seed) % 4],
                                                guitarType: GuitarType.allCases[Int(seed) % 5], tuning: Tuning.presets[Int(seed) % 4],
                                                capo: Int(seed % 5), seed: seed)
                    let result = try generator.generate(req)
                    assertSound(result.composition)
                }
            }
        }
    }

    func testCustomLengthsAndExtremeTempos() throws {
        for bars in [1, 3, 5, 7, 9, 12, 20, 33, 64] {
            for tempo in [40, 220] {
                let r = try generator.generate(GenerationRequest(tempo: tempo, bars: bars, seed: UInt64(bars * 1000 + tempo)))
                assertSound(r.composition)
                XCTAssertEqual(r.composition.barCount, bars)
            }
        }
    }

    func testCapoUpToTwelveAndCustomTuning() throws {
        for capo in 0...12 {
            let r = try generator.generate(GenerationRequest(difficulty: .beginner, capo: capo, seed: UInt64(capo + 99)))
            assertSound(r.composition)
        }
        let openG = Tuning.custom([38, 43, 50, 55, 59, 62])
        let r = try generator.generate(GenerationRequest(tuning: openG, seed: 5))
        assertSound(r.composition)
    }

    func testSeedIsDeterministicAndSeedsDiffer() throws {
        let a = try generator.generate(GenerationRequest(seed: 42)).composition
        let b = try generator.generate(GenerationRequest(seed: 42)).composition
        let c = try generator.generate(GenerationRequest(seed: 43)).composition
        XCTAssertEqual(a.notes.map(\.pitch), b.notes.map(\.pitch))
        XCTAssertEqual(a.notes.map(\.start), b.notes.map(\.start))
        XCTAssertNotEqual(a.notes.map(\.pitch), c.notes.map(\.pitch))
    }

    func testLabelledAsLocalNotAI() throws {
        let c = try generator.generate(GenerationRequest(seed: 1)).composition
        XCTAssertFalse(c.source.isCloudAI)
        XCTAssertTrue(c.source.label.contains("Local"))
    }

    func testMelodyStaysInKeyMostly() throws {
        for seed in UInt64(1)...20 {
            let req = GenerationRequest(key: MusicKey(tonic: 7, mode: .major), scale: .major, seed: seed)
            let c = try generator.generate(req).composition
            let scale = Scale(tonic: 7, type: .major)
            let inKey = c.notes.filter { scale.contains($0.pitch + Int($0.bendSemitones ?? 0)) }.count
            XCTAssertGreaterThanOrEqual(Double(inKey) / Double(c.notes.count), 0.9)
        }
    }

    func testDefaultScaleIsSevenNoteMinor() {
        XCTAssertEqual(GenerationRequest().scale, .minor)
    }

    /// Pentatonic choices walk their parent scale: the extra degrees appear only as short,
    /// off-the-downbeat passing tones, so the line is not a pure five-note (East Asian sounding) walk.
    func testPentatonicGetsWeakBeatPassingTones() throws {
        var passingTotal = 0
        for type in [ScaleType.minorPentatonic, .majorPentatonic] {
            for seed in UInt64(1)...20 {
                let key = MusicKey(tonic: 9, mode: type.impliedMode)
                let req = GenerationRequest(genre: .pop, mood: .emotional, style: .mainMelody, key: key, scale: type, seed: seed)
                let result = try generator.generate(req)
                let c = result.composition
                let penta = Scale(tonic: 9, type: type)
                let outside = c.notes.filter { !penta.contains($0.pitch + Int($0.bendSemitones ?? 0)) }
                for n in outside {
                    XCTAssertNotEqual(n.start % c.timeSignature.measureTicks, 0, "no passing tone on a downbeat (seed \(seed))")
                    XCTAssertLessThanOrEqual(n.duration, Ticks.quarter, "passing tones are short (seed \(seed))")
                }
                XCTAssertLessThan(Double(outside.count) / Double(c.notes.count), 0.25, "seed \(seed)")
                XCTAssertFalse(result.warnings.contains { $0.contains("outside") }, "seed \(seed)")
                passingTotal += outside.count
            }
        }
        XCTAssertGreaterThan(passingTotal, 40, "passing tones actually occur")
    }

    /// Natural minor uses a major dominant: the raised seventh appears over V, and the flat sixth never
    /// sounds over it (no augmented second inside the bar).
    func testNaturalMinorDominantUsesLeadingTone() throws {
        var leadingTones = 0
        for seed in UInt64(1)...20 {
            let req = GenerationRequest(genre: .pop, mood: .emotional, style: .mainMelody, key: MusicKey(tonic: 4, mode: .minor),
                                        scale: .minor, bars: 16, seed: seed)
            let c = try generator.generate(req).composition
            let sounding = c.notes.map { $0.pitch + Int($0.bendSemitones ?? 0) }
            leadingTones += sounding.filter { ($0 % 12) == 3 }.count // D# in E minor
            let natural = Scale(tonic: 4, type: .minor)
            XCTAssertGreaterThanOrEqual(Double(sounding.filter(natural.contains).count) / Double(sounding.count), 0.8)
        }
        XCTAssertGreaterThan(leadingTones, 10)
    }

    func testBeginnerIsSimpler() throws {
        var beginnerDensity = 0.0, proDensity = 0.0
        for seed in UInt64(1)...10 {
            let b = try generator.generate(GenerationRequest(difficulty: .beginner, seed: seed)).composition
            let p = try generator.generate(GenerationRequest(style: .guitarSolo, difficulty: .professional, seed: seed)).composition
            beginnerDensity += Double(b.notes.count) / Double(b.barCount)
            proDensity += Double(p.notes.count) / Double(p.barCount)
            XCTAssertTrue(b.notes.allSatisfy { ($0.position?.fret ?? 0) + b.capo <= 12 })
            XCTAssertFalse(b.notes.contains { $0.technique == .bend })
        }
        XCTAssertLessThan(beginnerDensity, proDensity)
    }

    func testSectionStructure() {
        XCTAssertEqual(SectionPlanner.plan(bars: 16, style: .mainMelody).map(\.kind), [.intro, .verse, .preChorus, .chorus, .bridge, .outro])
        XCTAssertEqual(SectionPlanner.plan(bars: 32, style: .guitarSolo).map(\.kind), [.intro, .verse, .preChorus, .chorus, .guitarSolo, .outro])
        XCTAssertEqual(SectionPlanner.plan(bars: 4, style: .mainMelody).map(\.kind), [.verse])
    }

    func testRequestValidation() {
        XCTAssertThrowsError(try generator.generate(GenerationRequest(tempo: 30)))
        XCTAssertThrowsError(try generator.generate(GenerationRequest(tempo: 221)))
        XCTAssertThrowsError(try generator.generate(GenerationRequest(bars: 0)))
        XCTAssertThrowsError(try generator.generate(GenerationRequest(capo: 13)))
    }
}
