import XCTest
@testable import FWordCore

/// The Dangdut genre: its chords, its melodic traits, and how a link finds it.
/// The same cases are in the Android core's DangdutTest.kt.
final class DangdutTests: XCTestCase {
    let generator = LocalMelodyGenerator()

    func request(_ difficulty: Difficulty = .intermediate, scale: ScaleType = .harmonicMinor, mode: KeyMode = .minor,
                 seed: UInt64 = 1, bars: Int = 8) -> GenerationRequest {
        GenerationRequest(genre: .dangdut, mood: .emotional, style: .mainMelody, key: MusicKey(tonic: 9, mode: mode),
                          scale: scale, tempo: 124, bars: bars, difficulty: difficulty, seed: seed)
    }

    /// A held note on the beat split into note, neighbour, note: sixteenth, sixteenth, the rest.
    static func mordents(_ notes: [NoteEvent]) -> Int {
        guard notes.count > 2 else { return 0 }
        return (2..<notes.count).filter { i in
            let a = notes[i - 2], b = notes[i - 1], c = notes[i]
            return a.pitch == c.pitch && a.duration == Ticks.sixteenth && b.duration == Ticks.sixteenth
                && a.end == b.start && b.end == c.start && abs(b.pitch - a.pitch) <= 3 && b.pitch != a.pitch
        }.count
    }

    func testChordsAreTheDangdutCadence() throws {
        let c = try generator.generate(request(bars: 16)).composition
        let symbols = c.chords.map(\.symbol)
        XCTAssertEqual(symbols.first, "Am")
        XCTAssertEqual(symbols.last, "Am")
        XCTAssertTrue(symbols.contains("E7"), "\(symbols)")
        XCTAssertTrue(symbols.contains("Dm"), "\(symbols)")
        XCTAssertTrue(Set(symbols).isSubset(of: ["Am", "Dm", "E7", "F"]), "\(symbols)")
        XCTAssertEqual(LocalMelodyGenerator.plannedChords(for: request(bars: 4)).map(\.symbol), ["Am", "Dm", "E7", "Am"])
        // In natural minor and minor pentatonic the dominant is still major with its seventh.
        for scale in [ScaleType.minor, .minorPentatonic] {
            XCTAssertTrue(LocalMelodyGenerator.plannedChords(for: request(scale: scale, bars: 4)).map(\.symbol).contains("E7"))
        }
        XCTAssertEqual(LocalMelodyGenerator.plannedChords(for: request(scale: .major, mode: .major, bars: 4)).map(\.symbol),
                       ["A", "D", "E7", "A"])
        // Other genres keep their own chords (no seventh on V).
        var rock = request(bars: 4)
        rock.genre = .rock
        XCTAssertFalse(LocalMelodyGenerator.plannedChords(for: rock).map(\.symbol).contains("E7"))
    }

    func testMelodyUsesTheAugmentedSecondAndCengkok() throws {
        var augmentedSeconds = 0, mordents = 0, leadingTones = 0
        for seed in 1...30 {
            let c = try generator.generate(request(seed: UInt64(seed))).composition
            let pcs = c.notes.map { Chords.mod12($0.pitch - 9) }
            leadingTones += pcs.filter { $0 == 11 }.count
            for (a, b) in zip(c.notes, c.notes.dropFirst()) where abs(a.pitch - b.pitch) == 3 {
                // F and G# in A minor: the step from the sixth to the leading tone.
                if Chords.mod12(min(a.pitch, b.pitch) - 9) == 8 { augmentedSeconds += 1 }
            }
            mordents += Self.mordents(c.notes)
        }
        XCTAssertGreaterThan(augmentedSeconds, 10)
        XCTAssertGreaterThan(leadingTones, 30)
        XCTAssertGreaterThan(mordents, 10)
    }

    func testCengkokIsPlayedAsHammerOnAndPullOff() throws {
        var checked = 0
        for seed in 1...20 {
            let notes = try generator.generate(request(.advanced, seed: UInt64(seed))).composition.notes
            for i in 2..<notes.count where Self.mordents(Array(notes[(i - 2)...i])) == 1 {
                let a = notes[i - 2], b = notes[i - 1], c = notes[i]
                guard b.technique == .hammerOn || b.technique == .pullOff else { continue }
                XCTAssertEqual(b.technique, b.pitch > a.pitch ? .hammerOn : .pullOff)
                // The mapper may drop the return if it cannot be played on the same string.
                XCTAssertTrue(c.technique == (c.pitch > b.pitch ? .hammerOn : .pullOff) || c.technique == .normal, "\(c.technique)")
                if let pa = a.position, let pb = b.position { XCTAssertEqual(pa.string, pb.string) }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 10)
    }

    func testBeginnerGetsNoOrnamentsAndEverySettingIsValid() throws {
        for seed in 1...20 {
            let c = try generator.generate(request(.beginner, seed: UInt64(seed))).composition
            XCTAssertEqual(Self.mordents(c.notes), 0)
            XCTAssertFalse(c.notes.contains { $0.duration < Ticks.eighth })
        }
        for difficulty in Difficulty.allCases {
            for scale in ScaleType.allCases {
                for mood in Mood.allCases {
                    var r = request(difficulty, scale: scale, mode: scale.impliedMode, seed: UInt64(Mood.allCases.firstIndex(of: mood)! + 1), bars: 8)
                    r.mood = mood
                    let c = try generator.generate(r).composition
                    XCTAssertTrue(CompositionValidator().validate(c).isValid)
                    XCTAssertEqual(c.genre, .dangdut)
                }
            }
        }
    }

    func testCengkokIsADangdutHabit() throws {
        // A neutral melody can contain the figure by chance (an eighth split into two sixteenths
        // around a neighbour), so compare how often it comes, over the same seeds.
        func perSong(_ genre: Genre) throws -> Double {
            var total = 0
            for seed in 1...10 {
                var r = request(.professional, seed: UInt64(seed))
                r.genre = genre
                total += Self.mordents(try generator.generate(r).composition.notes)
            }
            return Double(total) / 10
        }
        let dangdut = try perSong(.dangdut)
        let others = try Genre.allCases.filter { $0 != .dangdut }.map(perSong)
        let average = others.reduce(0, +) / Double(others.count)
        print("cengkok per song: dangdut \(dangdut), others \(average) (max \(others.max()!))")
        XCTAssertGreaterThan(dangdut, 3 * average, "dangdut \(dangdut), others \(others)")
    }

    // MARK: Link

    func testTheUsersShortsLinkFindsDangdut() throws {
        // The reply YouTube's oEmbed gave for the link the user tested (title and channel only).
        let src = try LinkSource.identify("https://youtube.com/shorts/0Q1UBy6c1DE?is=rxnZhuXYgBvBlyTN").get()
        XCTAssertEqual(src.oembedURL?.absoluteString,
                       "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fyoutube.com%2Fshorts%2F0Q1UBy6c1DE%3Fis%3DrxnZhuXYgBvBlyTN")
        let json = #"{"title":"99% Mirip ORI, Melodi Tengah Lagu \u0022SELAMAT MALAM\u0022 Evi Tamala ini mudah untuk di tiru","author_name":"MELODI CINTA Channel","type":"video"}"#
        let meta = try XCTUnwrap(LinkMetadata.parseOEmbed(Data(json.utf8), source: src))
        let s = LinkStyleMatcher.suggest(metadata: meta, description: nil)
        XCTAssertEqual(s.genre, .dangdut)
        XCTAssertEqual(s.style, .mainMelody)
        XCTAssertEqual(s.key, MusicKey(tonic: 9, mode: .minor))
        XCTAssertEqual(s.scale, .harmonicMinor)
        XCTAssertEqual(s.tempo, 124)
        XCTAssertTrue(s.reasons[0].hasPrefix("Title: “evi tamala” → Genre: Dangdut"), s.reasons[0])
        let r = s.applied(to: GenerationRequest())
        XCTAssertEqual(r.genre, .dangdut)
        XCTAssertEqual(LocalMelodyGenerator.plannedChords(for: r).first?.symbol, "Am")
    }

    func testDangdutWordsAndArtists() {
        let koplo = LinkStyleMatcher.suggest(metadata: nil, description: "dangdut koplo santai")
        XCTAssertEqual(koplo.genre, .dangdut)
        XCTAssertEqual(koplo.mood, .peaceful)
        XCTAssertTrue(koplo.reasons[0].hasPrefix("Your description: “dangdut koplo” → Genre: Dangdut"), koplo.reasons[0])
        let sad = LinkStyleMatcher.suggest(metadata: LinkMetadata(platform: "YouTube", title: "Rhoma Irama - Begadang (cover melodi)",
                                                                   author: nil, url: "https://youtu.be/x"), description: "sedih")
        XCTAssertEqual(sad.genre, .dangdut)
        XCTAssertEqual(sad.mood, .sad)
        XCTAssertEqual(sad.key, MusicKey(tonic: 9, mode: .minor))
        // "Melayu" alone (pop Melayu is pop) does not make a song dangdut.
        XCTAssertNotEqual(LinkStyleMatcher.suggest(metadata: nil, description: "pop melayu").genre, .dangdut)
    }
}
