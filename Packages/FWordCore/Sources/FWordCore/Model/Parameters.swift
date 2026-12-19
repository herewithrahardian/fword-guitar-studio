import Foundation

/// Musical time is stored in integer ticks. 48 ticks = one quarter note.
/// This represents 32nd notes (6), 16ths (12), eighth triplets (16) and 16th triplets (8) exactly.
public enum Ticks {
    public static let perQuarter = 48
    public static let thirtySecond = 6
    public static let sixteenth = 12
    public static let eighthTriplet = 16
    public static let eighth = 24
    public static let quarter = 48
    public static let half = 96
    public static let whole = 192

    public static func fromBeats(_ beats: Double) -> Int { Int((beats * Double(perQuarter)).rounded()) }
    public static func toBeats(_ ticks: Int) -> Double { Double(ticks) / Double(perQuarter) }
}

public enum Genre: String, CaseIterable, Codable, Sendable, Identifiable {
    case pop, rock, alternativeRock, indie, blues, jazz, metal, acoustic, ambient, folk, cinematic, dangdut
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .pop: "Pop"
        case .rock: "Rock"
        case .alternativeRock: "Alternative Rock"
        case .indie: "Indie"
        case .blues: "Blues"
        case .jazz: "Jazz"
        case .metal: "Metal"
        case .acoustic: "Acoustic"
        case .ambient: "Ambient"
        case .folk: "Folk"
        case .cinematic: "Cinematic"
        case .dangdut: "Dangdut"
        }
    }
}

public enum Mood: String, CaseIterable, Codable, Sendable, Identifiable {
    case sad, dark, romantic, happy, melancholic, emotional, mysterious, energetic, peaceful
    public var id: String { rawValue }
    public var displayName: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// 0 = very calm, 1 = very energetic.
    public var energy: Double {
        switch self {
        case .peaceful: 0.15
        case .sad: 0.25
        case .melancholic: 0.3
        case .romantic: 0.35
        case .mysterious: 0.4
        case .emotional: 0.5
        case .dark: 0.6
        case .happy: 0.7
        case .energetic: 0.95
        }
    }
    /// True if the mood leans towards minor tonality.
    public var prefersMinor: Bool {
        switch self {
        case .sad, .dark, .melancholic, .mysterious, .emotional: true
        case .romantic, .happy, .energetic, .peaceful: false
        }
    }
}

public enum MelodyStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case emotionalLead, guitarHook, mainMelody, guitarSolo, bluesLicks, melodicRiff, ambientLead
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .emotionalLead: "Emotional Lead"
        case .guitarHook: "Guitar Hook"
        case .mainMelody: "Main Melody"
        case .guitarSolo: "Guitar Solo"
        case .bluesLicks: "Blues Licks"
        case .melodicRiff: "Melodic Riff"
        case .ambientLead: "Ambient Lead"
        }
    }
}

public enum Difficulty: String, CaseIterable, Codable, Sendable, Identifiable, Comparable {
    case beginner, intermediate, advanced, professional
    public var id: String { rawValue }
    public var displayName: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var rank: Int {
        switch self {
        case .beginner: 0
        case .intermediate: 1
        case .advanced: 2
        case .professional: 3
        }
    }
    public static func < (lhs: Difficulty, rhs: Difficulty) -> Bool { lhs.rank < rhs.rank }
    /// Highest fret the generator and mapper are allowed to use.
    public var maxFret: Int {
        switch self {
        case .beginner: 12
        case .intermediate: 15
        case .advanced: 19
        case .professional: 22
        }
    }
}

public enum GuitarType: String, CaseIterable, Codable, Sendable, Identifiable {
    case cleanElectric, overdriveElectric, distortionElectric, acousticSteel, classicalNylon
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .cleanElectric: "Clean Electric Guitar"
        case .overdriveElectric: "Overdrive Electric Guitar"
        case .distortionElectric: "Distortion Electric Guitar"
        case .acousticSteel: "Acoustic Steel String"
        case .classicalNylon: "Classical Nylon Guitar"
        }
    }
    /// Number of frets on a typical instrument of this type.
    public var fretCount: Int {
        switch self {
        case .classicalNylon: 19
        case .acousticSteel: 20
        case .cleanElectric, .overdriveElectric, .distortionElectric: 22
        }
    }
    /// General MIDI program number (0-based) used in MIDI export.
    public var generalMIDIProgram: UInt8 {
        switch self {
        case .classicalNylon: 24
        case .acousticSteel: 25
        case .cleanElectric: 27
        case .overdriveElectric: 29
        case .distortionElectric: 30
        }
    }
    public var defaultVoice: GuitarVoice {
        switch self {
        case .cleanElectric: .clean
        case .overdriveElectric: .overdrive
        case .distortionElectric: .distortion
        case .acousticSteel: .acoustic
        case .classicalNylon: .nylon
        }
    }
    /// Realistic maximum bend (in semitones) for the string type.
    public var maxBend: Double {
        switch self {
        case .classicalNylon: 1
        case .acousticSteel: 1
        case .cleanElectric, .overdriveElectric, .distortionElectric: 3
        }
    }
}

/// The playback sound. Independent from GuitarType so the user can audition other tones.
public enum GuitarVoice: String, CaseIterable, Codable, Sendable, Identifiable {
    case clean, acoustic, nylon, overdrive, distortion
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .clean: "Clean Guitar"
        case .acoustic: "Acoustic Guitar"
        case .nylon: "Nylon Guitar"
        case .overdrive: "Overdrive Guitar"
        case .distortion: "Distortion Guitar"
        }
    }
}

public struct TimeSignature: Codable, Hashable, Sendable {
    public var beats: Int
    public var beatUnit: Int
    public init(beats: Int, beatUnit: Int) {
        self.beats = beats
        self.beatUnit = beatUnit
    }
    public static let fourFour = TimeSignature(beats: 4, beatUnit: 4)
    public static let threeFour = TimeSignature(beats: 3, beatUnit: 4)
    public static let sixEight = TimeSignature(beats: 6, beatUnit: 8)
    public static let twoFour = TimeSignature(beats: 2, beatUnit: 4)
    public static let presets: [TimeSignature] = [.fourFour, .threeFour, .sixEight, .twoFour]

    public var displayName: String { "\(beats)/\(beatUnit)" }
    public var isValid: Bool { [2, 4, 8, 16].contains(beatUnit) && (1...16).contains(beats) }
    /// Length of one measure in ticks.
    public var measureTicks: Int { beats * Ticks.whole / beatUnit }
    /// Compound meters (6/8, 9/8, 12/8) are felt in dotted-quarter beats.
    public var isCompound: Bool { beatUnit == 8 && beats % 3 == 0 && beats > 3 }
    /// Length of the felt beat in ticks (quarter in 4/4, dotted quarter in 6/8).
    public var pulseTicks: Int {
        if isCompound { return Ticks.eighth * 3 }
        return Ticks.whole / beatUnit
    }
    public var pulsesPerMeasure: Int { measureTicks / pulseTicks }
}

public enum SectionKind: String, CaseIterable, Codable, Sendable {
    case intro, verse, preChorus, chorus, bridge, guitarSolo, outro
    public var displayName: String {
        switch self {
        case .intro: "Intro"
        case .verse: "Verse"
        case .preChorus: "Pre-Chorus"
        case .chorus: "Chorus"
        case .bridge: "Bridge"
        case .guitarSolo: "Guitar Solo"
        case .outro: "Outro"
        }
    }
}

public struct SongSection: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: SectionKind
    /// First bar (0-based).
    public var startBar: Int
    public var barCount: Int
    public init(id: UUID = UUID(), kind: SectionKind, startBar: Int, barCount: Int) {
        self.id = id
        self.kind = kind
        self.startBar = startBar
        self.barCount = barCount
    }
    public var endBar: Int { startBar + barCount }
}
