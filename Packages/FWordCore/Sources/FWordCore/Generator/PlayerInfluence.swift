import Foundation

/// Phrasing presets for the local generator, each inspired by the general playing traits that
/// a well-known guitarist is known for (note choice, rhythm, techniques). A preset changes how
/// the rule-based generator phrases a NEW melody; it does not contain, quote or imitate any
/// actual song, riff or solo, and the players named here have nothing to do with this app.
public enum PlayerInfluence: String, CaseIterable, Codable, Sendable, Identifiable {
    case bluesPopSoul, neoSoulLegato, cascadingPentatonic, progShred, jazzGospel, psychedelicBlues, modernBluesRock, classicBluesRock

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bluesPopSoul: "Blues-Pop Soul"
        case .neoSoulLegato: "Neo-Soul Legato"
        case .cascadingPentatonic: "Cascading Pentatonic"
        case .progShred: "Prog Shred"
        case .jazzGospel: "Jazz-Gospel Chromatic"
        case .psychedelicBlues: "Psychedelic Blues"
        case .modernBluesRock: "Modern Blues-Rock"
        case .classicBluesRock: "Classic Blues-Rock"
        }
    }

    /// The player whose general style the preset is loosely based on (shown as a reference only).
    public var inspiredBy: String {
        switch self {
        case .bluesPopSoul: "John Mayer"
        case .neoSoulLegato: "Mateus Asato"
        case .cascadingPentatonic: "Eric Johnson"
        case .progShred: "John Petrucci"
        case .jazzGospel: "Jack Jezzro"
        case .psychedelicBlues: "Jimi Hendrix"
        case .modernBluesRock: "Joe Bonamassa"
        case .classicBluesRock: "Eric Clapton"
        }
    }

    /// The traits the generator applies, in plain words. Also sent to the AI server instead of
    /// the player's name.
    public var traits: String {
        switch self {
        case .bluesPopSoul:
            "Laid-back blues-pop phrasing: short vocal-like phrases with plenty of space, minor pentatonic mixed with the major third and sixth, half- and whole-step bends with wide vibrato, slides into notes."
        case .neoSoulLegato:
            "Neo-soul phrasing: syncopated sixteenths, hammer-on and pull-off flourishes, slides, chromatic approach notes and enclosures around chord tones, rests that let the groove breathe."
        case .cascadingPentatonic:
            "Fluid pentatonic cascades: fast sextuplet runs that tumble down across octaves in a smooth legato, singing sustained notes with vibrato between the runs."
        case .progShred:
            "Progressive-metal lead: alternate-picked sixteenth and sextuplet scale sequences in groups of four, harmonic or natural minor, wide range and leaps, long bent notes with vibrato at phrase ends."
        case .jazzGospel:
            "Smooth jazz-gospel lines: eighth-note triplets, chromatic enclosures (a note above, then a half step below the target), blue-note curls, warm sustained notes, few bends."
        case .psychedelicBlues:
            "Wild psychedelic blues: minor pentatonic with the flat fifth, big whole-step and step-and-a-half bends, wide vibrato, syncopated call-and-response phrases."
        case .modernBluesRock:
            "Modern blues-rock: fast repeating pentatonic patterns in sixteenths and sextuplets, the blue flat fifth, pull-offs, aggressive bends with vibrato."
        case .classicBluesRock:
            "Classic blues-rock: singing minor pentatonic phrases with the major third and sixth mixed in, eighth notes and triplets, bends to chord tones, steady vibrato, room between phrases."
        }
    }

    /// Settings the Generate screen proposes when the preset is picked. The user can change them.
    public var suggested: Suggested {
        switch self {
        case .bluesPopSoul:
            Suggested(genre: .blues, mood: .emotional, style: .emotionalLead, mode: .minor, scale: .minorPentatonic, guitarType: .cleanElectric, tempo: 84)
        case .neoSoulLegato:
            Suggested(genre: .pop, mood: .romantic, style: .mainMelody, mode: .major, scale: .majorPentatonic, guitarType: .cleanElectric, tempo: 78)
        case .cascadingPentatonic:
            Suggested(genre: .rock, mood: .energetic, style: .guitarSolo, mode: .minor, scale: .minorPentatonic, guitarType: .overdriveElectric, tempo: 112)
        case .progShred:
            Suggested(genre: .metal, mood: .dark, style: .guitarSolo, mode: .minor, scale: .harmonicMinor, guitarType: .distortionElectric, tempo: 120)
        case .jazzGospel:
            Suggested(genre: .jazz, mood: .peaceful, style: .mainMelody, mode: .major, scale: .major, guitarType: .cleanElectric, tempo: 88)
        case .psychedelicBlues:
            Suggested(genre: .blues, mood: .mysterious, style: .bluesLicks, mode: .minor, scale: .minorPentatonic, guitarType: .overdriveElectric, tempo: 92)
        case .modernBluesRock:
            Suggested(genre: .blues, mood: .energetic, style: .guitarSolo, mode: .minor, scale: .blues, guitarType: .overdriveElectric, tempo: 100)
        case .classicBluesRock:
            Suggested(genre: .rock, mood: .melancholic, style: .bluesLicks, mode: .minor, scale: .minorPentatonic, guitarType: .overdriveElectric, tempo: 90)
        }
    }

    public struct Suggested: Sendable, Hashable {
        public var genre: Genre
        public var mood: Mood
        public var style: MelodyStyle
        public var mode: KeyMode
        public var scale: ScaleType
        public var guitarType: GuitarType
        public var tempo: Int
    }

    /// Applies the suggested settings to a request (key tonic, length, difficulty and tuning stay).
    public func applySuggestions(to request: GenerationRequest) -> GenerationRequest {
        var r = request
        let s = suggested
        r.influence = self
        r.genre = s.genre
        r.mood = s.mood
        r.style = s.style
        r.key = MusicKey(tonic: request.key.tonic, mode: s.mode)
        r.scale = s.scale
        r.guitarType = s.guitarType
        r.tempo = s.tempo
        return r
    }
}

/// Numeric knobs the generator reads. The neutral profile (no influence) leaves every rule as it
/// was, so melodies without an influence are unchanged.
struct InfluenceProfile: Sendable {
    /// Seven-note scale walked under a minor pentatonic choice (nil = natural minor).
    var minorParent: ScaleType? = nil
    /// Extra pitch classes (semitones above the tonic) allowed as weak-beat passing tones.
    var colorTones: [Int] = []
    var densityShift = 0.0
    var leapShift = 0.0
    var amplitudeShift = 0.0
    var liftShift = 0
    /// Multiplies the weight of rhythm cells that start with a rest, and the phrase-end breath.
    var space = 1.0
    /// Extra rhythm cells for a quarter-note pulse, with a weight multiplier each.
    var extraCells: [(cell: Context.Cell, weight: Double)] = []
    /// Weight multiplier for existing cells made only of sixteenths or faster.
    var fastBoost = 1.0
    /// Step pattern (in scale steps) for runs of sixteenths or faster; nil = no run shaping.
    var runPattern: [Int]? = nil
    /// Chance that a run goes down rather than following the contour.
    var runDownBias = 0.0
    var approach: Double? = nil
    var enclosure = 0.0
    var legato = 1.0
    var slide = 1.0
    var bend = 1.0
    var vibrato = 1.0
    var bendAmounts: [Double]? = nil
    /// Chance that a held note on the beat gets a cengkok mordent (note, neighbour, note).
    var mordent = 0.0

    static let neutral = InfluenceProfile()

    /// Dangdut phrasing, used when the genre is Dangdut and no player influence is chosen:
    /// harmonic minor (its augmented second between the sixth and the leading tone), cengkok
    /// mordents and slides into held notes, half-step bends, a wide vibrato, and the pickup
    /// figures (eighth + two sixteenths, triplets, off-beat entries) of an orkes Melayu melody.
    static var dangdut: InfluenceProfile {
        typealias C = Context.Cell
        var p = InfluenceProfile()
        p.minorParent = .harmonicMinor
        p.space = 1.2
        p.extraCells = [(C(durations: [24, 12, 12], minDifficulty: .intermediate), 1.4),
                        (C(durations: [16, 16, 16], minDifficulty: .intermediate), 1.0),
                        (C(durations: [-12, 12, 24], minDifficulty: .intermediate), 1.2),
                        (C(durations: [36, 12], minDifficulty: .intermediate), 1.0)]
        p.legato = 1.3
        p.slide = 1.8
        p.bend = 0.8
        p.vibrato = 1.5
        p.bendAmounts = [1, 1, 2]
        p.mordent = 0.35
        return p
    }

    static func of(_ influence: PlayerInfluence?, genre: Genre? = nil) -> InfluenceProfile {
        guard let influence else { return genre == .dangdut ? .dangdut : .neutral }
        typealias C = Context.Cell
        var p = InfluenceProfile()
        switch influence {
        case .bluesPopSoul:
            p.minorParent = .dorian
            p.colorTones = [4]
            p.densityShift = -0.4
            p.space = 2.2
            p.extraCells = [(C(durations: [-12, 12, 24], minDifficulty: .intermediate), 1.2),
                            (C(durations: [16, 16, 16], minDifficulty: .intermediate), 0.6)]
            p.approach = 0.12
            p.slide = 1.6
            p.bend = 1.5
            p.vibrato = 1.4
            p.bendAmounts = [1, 2, 2]
        case .neoSoulLegato:
            p.minorParent = .dorian
            p.colorTones = [3]
            p.densityShift = 0.1
            p.leapShift = 0.08
            p.space = 1.6
            p.extraCells = [(C(durations: [-12, 12, 12, 12], minDifficulty: .intermediate), 1.4),
                            (C(durations: [12, 24, 12], minDifficulty: .intermediate), 1.4),
                            (C(durations: [6, 6, 12, 24], minDifficulty: .advanced), 1.2)]
            p.approach = 0.25
            p.enclosure = 0.2
            p.legato = 2.2
            p.slide = 1.8
            p.bend = 0.4
            p.bendAmounts = [1, 2]
        case .cascadingPentatonic:
            p.densityShift = 0.5
            p.amplitudeShift = 2
            p.liftShift = 1
            p.extraCells = [(C(durations: [8, 8, 8, 8, 8, 8], minDifficulty: .advanced), 2.5),
                            (C(durations: [8, 8, 8, 24], minDifficulty: .intermediate), 1.6)]
            p.runPattern = [-1, -1, -1, -1, -1, 3]
            p.runDownBias = 0.85
            p.legato = 1.8
            p.vibrato = 1.3
            p.bend = 0.7
            p.bendAmounts = [2, 1]
        case .progShred:
            p.densityShift = 0.8
            p.leapShift = 0.1
            p.amplitudeShift = 3
            p.liftShift = 1
            p.extraCells = [(C(durations: [8, 8, 8, 8, 8, 8], minDifficulty: .professional), 4.0),
                            (C(durations: [12, 12, 12, 12], minDifficulty: .advanced), 1.0)]
            p.fastBoost = 1.8
            p.runPattern = [1, 1, 1, -2]
            p.legato = 0.6
            p.bend = 0.8
            p.vibrato = 1.3
            p.bendAmounts = [2, 2, 1]
        case .jazzGospel:
            p.minorParent = .dorian
            p.colorTones = [3]
            p.extraCells = [(C(durations: [16, 16, 16], minDifficulty: .intermediate), 2.0),
                            (C(durations: [32, 16], minDifficulty: .intermediate), 1.6)]
            p.approach = 0.35
            p.enclosure = 0.35
            p.legato = 1.2
            p.bend = 0.25
            p.vibrato = 0.8
            p.bendAmounts = [1]
        case .psychedelicBlues:
            p.minorParent = .dorian
            p.colorTones = [6]
            p.leapShift = 0.06
            p.space = 1.8
            p.extraCells = [(C(durations: [-12, 12, 24], minDifficulty: .intermediate), 1.4),
                            (C(durations: [36, 12], minDifficulty: .intermediate), 1.2)]
            p.approach = 0.15
            p.slide = 1.4
            p.bend = 1.5
            p.vibrato = 1.5
            p.bendAmounts = [2, 3, 2, 1]
        case .modernBluesRock:
            p.minorParent = .minor
            p.colorTones = [6]
            p.densityShift = 0.6
            p.extraCells = [(C(durations: [8, 8, 8, 8, 8, 8], minDifficulty: .advanced), 1.4),
                            (C(durations: [12, 12, 12, 12], minDifficulty: .intermediate), 1.4)]
            p.runPattern = [1, 1, -2]
            p.legato = 1.5
            p.bend = 1.6
            p.vibrato = 1.3
            p.bendAmounts = [2, 2, 1]
        case .classicBluesRock:
            p.minorParent = .dorian
            p.colorTones = [4]
            p.densityShift = -0.2
            p.space = 1.8
            p.extraCells = [(C(durations: [16, 16, 16], minDifficulty: .intermediate), 1.4)]
            p.approach = 0.1
            p.bend = 1.6
            p.vibrato = 1.3
            p.bendAmounts = [2, 2, 1]
        }
        return p
    }
}
