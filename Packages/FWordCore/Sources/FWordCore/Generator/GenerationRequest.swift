import Foundation

/// Chords chosen on the chord pad: each symbol lasts `barsPerChord` bars and the progression
/// repeats to the end of the song.
public struct ChordProgression: Codable, Hashable, Sendable {
    public var symbols: [String]
    public var barsPerChord: Int
    public init(symbols: [String], barsPerChord: Int = 1) {
        self.symbols = symbols
        self.barsPerChord = barsPerChord
    }
    public static let lengthRange = 1...16
    public static let barsPerChordRange = 1...4
}

/// Everything the user chooses on the Generate screen.
public struct GenerationRequest: Codable, Hashable, Sendable {
    public var genre: Genre
    public var mood: Mood
    public var style: MelodyStyle
    public var key: MusicKey
    public var scale: ScaleType
    public var tempo: Int
    public var timeSignature: TimeSignature
    public var bars: Int
    public var difficulty: Difficulty
    public var guitarType: GuitarType
    public var tuning: Tuning
    public var capo: Int
    /// Optional phrasing preset (nil = the generator's own phrasing).
    public var influence: PlayerInfluence?
    /// Chords from the chord pad; nil = the generator picks them from the mood and style.
    public var chordProgression: ChordProgression?
    /// Optional seed for reproducible local generation.
    public var seed: UInt64?

    public init(genre: Genre = .rock, mood: Mood = .emotional, style: MelodyStyle = .emotionalLead,
                key: MusicKey = MusicKey(tonic: 4, mode: .minor), scale: ScaleType = .minor,
                tempo: Int = 96, timeSignature: TimeSignature = .fourFour, bars: Int = 8,
                difficulty: Difficulty = .intermediate, guitarType: GuitarType = .cleanElectric,
                tuning: Tuning = .standard, capo: Int = 0, influence: PlayerInfluence? = nil,
                chordProgression: ChordProgression? = nil, seed: UInt64? = nil) {
        self.genre = genre
        self.mood = mood
        self.style = style
        self.key = key
        self.scale = scale
        self.tempo = tempo
        self.timeSignature = timeSignature
        self.bars = bars
        self.difficulty = difficulty
        self.guitarType = guitarType
        self.tuning = tuning
        self.capo = capo
        self.influence = influence
        self.chordProgression = chordProgression
        self.seed = seed
    }

    public static let tempoRange = 40...220
    public static let barRange = 1...64

    public enum Problem: Error, Equatable, Sendable, CustomStringConvertible {
        case tempoOutOfRange(Int), barsOutOfRange(Int), invalidTimeSignature, invalidTuning, capoOutOfRange(Int)
        case invalidChord(String), progressionLength(Int), barsPerChord(Int)
        public var description: String {
            switch self {
            case .tempoOutOfRange(let t): "Tempo \(t) BPM is outside 40–220 BPM."
            case .barsOutOfRange(let b): "Length \(b) bars is outside 1–64 bars."
            case .invalidTimeSignature: "Unsupported time signature."
            case .invalidTuning: "The custom tuning must have 6 ascending strings."
            case .capoOutOfRange(let c): "Capo \(c) is outside 0–12."
            case .invalidChord(let s): "“\(s)” is not a chord symbol the app can read."
            case .progressionLength(let n): "A chord progression has 1–16 chords (this one has \(n))."
            case .barsPerChord(let n): "Each chord lasts 1–4 bars (not \(n))."
            }
        }
    }

    public func validate() throws {
        guard Self.tempoRange.contains(tempo) else { throw Problem.tempoOutOfRange(tempo) }
        guard Self.barRange.contains(bars) else { throw Problem.barsOutOfRange(bars) }
        guard timeSignature.isValid else { throw Problem.invalidTimeSignature }
        guard tuning.isValid else { throw Problem.invalidTuning }
        guard (0...12).contains(capo) else { throw Problem.capoOutOfRange(capo) }
        if let p = chordProgression {
            guard ChordProgression.lengthRange.contains(p.symbols.count) else { throw Problem.progressionLength(p.symbols.count) }
            guard ChordProgression.barsPerChordRange.contains(p.barsPerChord) else { throw Problem.barsPerChord(p.barsPerChord) }
            for s in p.symbols where ChordInfo(symbol: s) == nil { throw Problem.invalidChord(s) }
        }
    }
}

/// Deterministic random generator (SplitMix64) so a seed always gives the same melody.
public struct SeededRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    public mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }
    public mutating func pick<T>(_ items: [T]) -> T { items[Int.random(in: 0..<items.count, using: &self)] }
    public mutating func weighted<T>(_ items: [(T, Double)]) -> T {
        let total = items.reduce(0) { $0 + max(0, $1.1) }
        guard total > 0 else { return items[0].0 }
        var r = Double.random(in: 0..<total, using: &self)
        for (item, w) in items {
            r -= max(0, w)
            if r < 0 { return item }
        }
        return items[items.count - 1].0
    }
}
