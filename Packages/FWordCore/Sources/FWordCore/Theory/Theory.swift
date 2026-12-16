import Foundation

public enum KeyMode: String, Codable, Sendable, CaseIterable {
    case major, minor
    public var displayName: String { self == .major ? "Major" : "Minor" }
}

/// A key: tonic pitch class (0 = C ... 11 = B) and mode.
public struct MusicKey: Codable, Hashable, Sendable {
    public var tonic: Int
    public var mode: KeyMode

    public init(tonic: Int, mode: KeyMode) {
        self.tonic = ((tonic % 12) + 12) % 12
        self.mode = mode
    }

    public static let majorPresets: [MusicKey] = [0, 2, 4, 5, 7, 9, 11].map { MusicKey(tonic: $0, mode: .major) }
    public static let minorPresets: [MusicKey] = [9, 4, 11, 2, 7, 0, 5].map { MusicKey(tonic: $0, mode: .minor) }

    /// Number of sharps (positive) or flats (negative) in the key signature.
    public var fifths: Int {
        // Major-key fifths for each tonic pitch class, choosing the conventional spelling.
        let majorFifths = [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5]
        let relativeMajor = mode == .major ? tonic : (tonic + 3) % 12
        var f = majorFifths[relativeMajor]
        // F# major (6) vs Gb major (-6): prefer F# for major, Eb minor (-6) vs D# minor (6): prefer Eb minor.
        if mode == .minor && f == 6 { f = -6 }
        return f
    }

    public var prefersFlats: Bool { fifths < 0 }
    public var tonicName: String { PitchSpeller.name(pitchClass: tonic, preferFlats: prefersFlats || (mode == .major && [1, 3, 8, 10].contains(tonic))) }
    public var displayName: String { "\(tonicName) \(mode.displayName)" }

    public static func parse(root: String, mode: KeyMode) -> MusicKey? {
        guard let pc = PitchSpeller.pitchClass(of: root) else { return nil }
        return MusicKey(tonic: pc, mode: mode)
    }
}

public enum ScaleType: String, CaseIterable, Codable, Sendable, Identifiable {
    case major, minor, majorPentatonic, minorPentatonic, blues, dorian, mixolydian, harmonicMinor
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .major: "Major"
        case .minor: "Minor"
        case .majorPentatonic: "Pentatonic"
        case .minorPentatonic: "Minor Pentatonic"
        case .blues: "Blues"
        case .dorian: "Dorian"
        case .mixolydian: "Mixolydian"
        case .harmonicMinor: "Harmonic Minor"
        }
    }
    /// Semitone offsets from the tonic.
    public var intervals: [Int] {
        switch self {
        case .major: [0, 2, 4, 5, 7, 9, 11]
        case .minor: [0, 2, 3, 5, 7, 8, 10]
        case .majorPentatonic: [0, 2, 4, 7, 9]
        case .minorPentatonic: [0, 3, 5, 7, 10]
        case .blues: [0, 3, 5, 6, 7, 10]
        case .dorian: [0, 2, 3, 5, 7, 9, 10]
        case .mixolydian: [0, 2, 4, 5, 7, 9, 10]
        case .harmonicMinor: [0, 2, 3, 5, 7, 8, 11]
        }
    }
    /// The key mode that a scale of this type implies.
    public var impliedMode: KeyMode {
        switch self {
        case .major, .majorPentatonic, .mixolydian: .major
        case .minor, .minorPentatonic, .blues, .dorian, .harmonicMinor: .minor
        }
    }
}

public struct Scale: Sendable {
    public let tonic: Int
    public let type: ScaleType
    public init(tonic: Int, type: ScaleType) {
        self.tonic = ((tonic % 12) + 12) % 12
        self.type = type
    }
    public var pitchClasses: Set<Int> { Set(type.intervals.map { (tonic + $0) % 12 }) }
    public func contains(_ midi: Int) -> Bool { pitchClasses.contains(((midi % 12) + 12) % 12) }
    /// All MIDI notes of the scale in a closed range, ascending.
    public func notes(in range: ClosedRange<Int>) -> [Int] { range.filter(contains) }
    /// Nearest scale note to a pitch (ties resolve downwards).
    public func nearest(to midi: Int) -> Int {
        for d in 0...6 {
            if contains(midi - d) { return midi - d }
            if contains(midi + d) { return midi + d }
        }
        return midi
    }
}

/// Converts MIDI pitches to spelled note names and staff positions.
public enum PitchSpeller {
    static let sharpNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    public static func name(pitchClass: Int, preferFlats: Bool) -> String {
        let pc = ((pitchClass % 12) + 12) % 12
        return preferFlats ? flatNames[pc] : sharpNames[pc]
    }

    /// Scientific pitch notation, e.g. 64 -> "E4".
    public static func name(midi: Int, preferFlats: Bool = false) -> String {
        "\(name(pitchClass: midi, preferFlats: preferFlats))\(midi / 12 - 1)"
    }

    public static func pitchClass(of name: String) -> Int? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first?.uppercased(), let base = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][first] else { return nil }
        var pc = base
        for ch in trimmed.dropFirst() {
            switch ch {
            case "#", "♯": pc += 1
            case "b", "♭": pc -= 1
            default: return nil
            }
        }
        return ((pc % 12) + 12) % 12
    }

    /// A spelled pitch: diatonic step (0 = C ... 6 = B), alteration in semitones and octave.
    public struct Spelled: Hashable, Sendable {
        public var step: Int
        public var alter: Int
        public var octave: Int
        public var stepLetter: String { ["C", "D", "E", "F", "G", "A", "B"][step] }
        /// Diatonic index: octave * 7 + step. Used for vertical staff placement.
        public var diatonicIndex: Int { octave * 7 + step }
    }

    /// Spells a MIDI pitch in the context of a key signature.
    public static func spell(midi: Int, fifths: Int) -> Spelled {
        let pc = ((midi % 12) + 12) % 12
        let octave = midi / 12 - 1
        // Pitch classes that are diatonic with their step in this key.
        let keyAlters = keySignatureAlterations(fifths: fifths)
        let naturalPCs = [0, 2, 4, 5, 7, 9, 11]
        // 1. Diatonic in key?
        for step in 0..<7 {
            let alter = keyAlters[step]
            if ((naturalPCs[step] + alter) % 12 + 12) % 12 == pc {
                // Cb / B# style spellings shift octave.
                let rawOctave = octave + octaveAdjust(step: step, alter: alter)
                return Spelled(step: step, alter: alter, octave: rawOctave)
            }
        }
        // 2. Chromatic: sharps in sharp keys / C, flats in flat keys.
        let useFlats = fifths < 0
        let names = useFlats ? flatNames : sharpNames
        let n = names[pc]
        let step = "CDEFGAB".distance(of: n.first!)
        let alter = n.count > 1 ? (useFlats ? -1 : 1) : 0
        return Spelled(step: step, alter: alter, octave: octave)
    }

    private static func octaveAdjust(step: Int, alter: Int) -> Int {
        if step == 6 && alter > 0 { return -1 } // B# belongs to the octave below the C it sounds as
        if step == 0 && alter < 0 { return 1 }  // Cb belongs to the octave above the B it sounds as
        return 0
    }

    /// Sounding pitch of a line or space on the guitar staff, which is written an octave above
    /// where it sounds. Step 0 is the bottom line (written E4); the key signature is applied.
    public static func soundingPitch(staffStep: Int, fifths: Int) -> Int {
        let index = 30 + staffStep
        let octave = Int((Double(index) / 7).rounded(.down))
        let step = ((index % 7) + 7) % 7
        let natural = [0, 2, 4, 5, 7, 9, 11][step]
        return (octave + 1) * 12 + natural + keySignatureAlterations(fifths: fifths)[step] - 12
    }

    /// Alteration per diatonic step (C...B) for a key signature.
    public static func keySignatureAlterations(fifths: Int) -> [Int] {
        var alters = [0, 0, 0, 0, 0, 0, 0]
        let sharpOrder = [3, 0, 4, 1, 5, 2, 6] // F C G D A E B
        let flatOrder = [6, 2, 5, 1, 4, 0, 3]  // B E A D G C F
        if fifths > 0 {
            for i in 0..<min(fifths, 7) { alters[sharpOrder[i]] = 1 }
        } else if fifths < 0 {
            for i in 0..<min(-fifths, 7) { alters[flatOrder[i]] = -1 }
        }
        return alters
    }
}

extension String {
    func distance(of ch: Character) -> Int {
        guard let idx = firstIndex(of: ch) else { return 0 }
        return self.distance(from: startIndex, to: idx)
    }
}
