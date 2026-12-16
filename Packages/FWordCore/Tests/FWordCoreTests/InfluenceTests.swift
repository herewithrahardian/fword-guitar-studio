import XCTest
@testable import FWordCore

/// Player-influence presets: valid output everywhere, and each preset measurably changes the
/// phrasing in the direction its description promises.
final class InfluenceTests: XCTestCase {
    let generator = LocalMelodyGenerator()

    struct Stats {
        var notes = 0, fast = 0, sextuplets = 0, triplets = 0, gaps = 0, bigBends = 0, bends = 0, enclosures = 0, repeats = 0
        var outOfScaleFast = 0, fastTotal = 0
        func share(_ x: Int) -> Double { notes == 0 ? 0 : Double(x) / Double(notes) }
    }

    func stats(_ base: GenerationRequest, influence: PlayerInfluence?, seeds: ClosedRange<UInt64> = 1...30) throws -> Stats {
        var s = Stats()
        for seed in seeds {
            var r = base
            r.influence = influence
            r.seed = seed
            let c = try generator.generate(r).composition
            let scale = Scale(tonic: r.key.tonic, type: r.scale)
            let sounding = c.notes.map { $0.pitch + Int($0.bendSemitones ?? 0) }
            s.notes += c.notes.count
            for (i, n) in c.notes.enumerated() {
                if n.duration <= Ticks.sixteenth {
                    s.fast += 1
                    s.fastTotal += 1
                    if !scale.contains(sounding[i]) { s.outOfScaleFast += 1 }
                }
                if n.duration == 8 { s.sextuplets += 1 }
                if n.duration == Ticks.eighthTriplet { s.triplets += 1 }
                if n.technique == .bend { s.bends += 1; if (n.bendSemitones ?? 0) >= 3 { s.bigBends += 1 } }
                if i > 0 && n.start > c.notes[i - 1].end { s.gaps += 1 }
                if i >= 2 && n.start % c.timeSignature.pulseTicks == 0 {
                    let a = sounding[i - 2], b = sounding[i - 1], t = sounding[i]
                    if (1...2).contains(a - t) && b == t - 1 && c.notes[i - 1].end == n.start { s.enclosures += 1 }
                }
                // A three-note cell played twice in a row (a repeating pattern).
                if i >= 5 && sounding[(i - 5)...(i - 3)].elementsEqual(sounding[(i - 2)...i])
                    && Set(sounding[(i - 2)...i]).count == 3 && c.notes[(i - 5)...i].allSatisfy({ $0.duration <= Ticks.sixteenth }) {
                    s.repeats += 1
                }
            }
        }
        return s
    }

    func suggested(_ influence: PlayerInfluence, difficulty: Difficulty) -> GenerationRequest {
        var r = influence.applySuggestions(to: GenerationRequest(key: MusicKey(tonic: 9, mode: .minor), bars: 8, difficulty: difficulty))
        r.influence = nil
        return r
    }

    func testEveryInfluenceIsValidAtEveryDifficultyAndSetting() throws {
        var seed: UInt64 = 100
        for influence in PlayerInfluence.allCases {
            for difficulty in Difficulty.allCases {
                for scale in [nil] + ScaleType.allCases.map(Optional.some) {
                    seed += 1
                    var r = influence.applySuggestions(to: GenerationRequest(
                        key: MusicKey(tonic: Int(seed % 12), mode: .minor), timeSignature: TimeSignature.presets[Int(seed) % 4],
                        bars: [4, 8, 16, 12][Int(seed) % 4], difficulty: difficulty, tuning: Tuning.presets[Int(seed) % 4], capo: Int(seed % 4)))
                    if let scale { r.scale = scale; r.guitarType = GuitarType.allCases[Int(seed) % 5] }
                    r.seed = seed
                    XCTAssertEqual(r.influence, influence)
                    let c = try generator.generate(r).composition
                    let report = CompositionValidator().validate(c)
                    XCTAssertTrue(report.isValid, "\(influence) \(difficulty) \(r.scale): \(report.errors)")
                    XCTAssertFalse(c.notes.isEmpty)
                    if difficulty == .beginner { XCTAssertFalse(c.notes.contains { $0.technique == .bend }) }
                }
            }
        }
    }

    func testSuggestionsKeepTheUsersTonicLengthAndDifficulty() {
        let base = GenerationRequest(key: MusicKey(tonic: 2, mode: .major), bars: 16, difficulty: .advanced, tuning: .dropD, capo: 3)
        for influence in PlayerInfluence.allCases {
            let r = influence.applySuggestions(to: base)
            XCTAssertEqual(r.key.tonic, 2)
            XCTAssertEqual(r.key.mode, influence.suggested.mode)
            XCTAssertEqual(r.bars, 16)
            XCTAssertEqual(r.difficulty, .advanced)
            XCTAssertEqual(r.tuning, .dropD)
            XCTAssertEqual(r.capo, 3)
            XCTAssertEqual(r.scale.impliedMode == .major, r.key.mode == .major, "\(influence): scale fits the key")
        }
    }

    func testProgShredPlaysMoreFastScaleSequences() throws {
        let base = suggested(.progShred, difficulty: .professional)
        let plain = try stats(base, influence: nil), styled = try stats(base, influence: .progShred)
        XCTAssertGreaterThan(styled.share(styled.fast), plain.share(plain.fast) + 0.1)
        XCTAssertGreaterThan(styled.share(styled.fast), 0.7)
        XCTAssertLessThan(Double(styled.outOfScaleFast) / Double(styled.fastTotal), 0.01, "runs stay in harmonic minor (rare chromatic approach notes aside)")
    }

    func testCascadingPentatonicUsesSextupletRunsInsideTheScale() throws {
        let base = suggested(.cascadingPentatonic, difficulty: .advanced)
        let plain = try stats(base, influence: nil), styled = try stats(base, influence: .cascadingPentatonic)
        XCTAssertEqual(plain.sextuplets, 0)
        XCTAssertGreaterThan(styled.share(styled.sextuplets), 0.2)
        XCTAssertLessThan(Double(styled.outOfScaleFast) / Double(styled.fastTotal), 0.1, "fast runs are pentatonic")
    }

    func testPsychedelicBluesBendsBigAndOften() throws {
        let base = suggested(.psychedelicBlues, difficulty: .advanced)
        let plain = try stats(base, influence: nil), styled = try stats(base, influence: .psychedelicBlues)
        XCTAssertEqual(plain.bigBends, 0)
        XCTAssertGreaterThan(styled.bigBends, 30, "step-and-a-half bends")
        XCTAssertGreaterThan(styled.share(styled.bends), plain.share(plain.bends))
    }

    func testJazzGospelUsesTripletsAndEnclosures() throws {
        let base = suggested(.jazzGospel, difficulty: .advanced)
        let plain = try stats(base, influence: nil), styled = try stats(base, influence: .jazzGospel)
        XCTAssertGreaterThan(styled.share(styled.triplets), plain.share(plain.triplets) + 0.1)
        XCTAssertGreaterThan(styled.enclosures, plain.enclosures + 10)
    }

    func testBluesPopSoulLeavesMoreSpace() throws {
        let base = suggested(.bluesPopSoul, difficulty: .intermediate)
        let plain = try stats(base, influence: nil), styled = try stats(base, influence: .bluesPopSoul)
        XCTAssertGreaterThan(styled.share(styled.gaps), plain.share(plain.gaps) + 0.05)
        XCTAssertLessThan(styled.notes, plain.notes)
    }

    func testModernBluesRockRepeatsFastPatterns() throws {
        let base = suggested(.modernBluesRock, difficulty: .advanced)
        let plain = try stats(base, influence: nil), styled = try stats(base, influence: .modernBluesRock)
        XCTAssertGreaterThan(styled.repeats, plain.repeats + 20)
    }

    func testInfluenceIsOptionalInSavedRequestsAndSentAsAnIdOnly() throws {
        // A request saved before influences existed has no "influence" key.
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(GenerationRequest(influence: .jazzGospel))) as? [String: Any])
        XCTAssertNotNil(dict.removeValue(forKey: "influence"))
        let decoded = try JSONDecoder().decode(GenerationRequest.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertNil(decoded.influence)

        let r = PlayerInfluence.progShred.applySuggestions(to: GenerationRequest())
        let again = try JSONDecoder().decode(GenerationRequest.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(again.influence, .progShred)

        let json = String(decoding: try JSONEncoder().encode(AIContract.Request(r)), as: UTF8.self)
        XCTAssertTrue(json.contains(#""influence":"progShred""#))
        XCTAssertFalse(json.contains("Petrucci"), "no player name goes to the AI server")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(AIContract.Request(GenerationRequest())), as: UTF8.self).contains("influence"))
    }
}
