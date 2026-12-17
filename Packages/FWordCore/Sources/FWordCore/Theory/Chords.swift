import Foundation

// Chord finder: names a chord from the notes of a guitar shape, reads typed chord symbols
// (Asus9, B11add9, G on B, Cmaj7, F#m7b5 …) and finds playable shapes for them.
// Everything is rule-based music theory; nothing here is a lookup of famous songs.

/// One chord tone: a degree (1 … 13) and an alteration in semitones (−2 … +1).
public struct ChordInterval: Hashable, Sendable, Comparable {
    public var degree: Int
    public var alter: Int

    public init(_ degree: Int, _ alter: Int = 0) {
        self.degree = degree
        self.alter = alter
    }

    static let naturalSemitones: [Int: Int] = [1: 0, 2: 2, 3: 4, 4: 5, 5: 7, 6: 9, 7: 11, 9: 14, 11: 17, 13: 21]

    public var semitones: Int { (Self.naturalSemitones[degree] ?? 0) + alter }
    public var pitchClass: Int { ((semitones % 12) + 12) % 12 }
    /// "1", "b3", "#5", "bb7", "9", "#11" …
    public var label: String {
        let prefix = alter == -2 ? "bb" : alter == -1 ? "b" : alter == 1 ? "#" : alter == 2 ? "##" : ""
        return prefix + String(degree)
    }

    public static func < (a: ChordInterval, b: ChordInterval) -> Bool {
        a.semitones != b.semitones ? a.semitones < b.semitones : a.degree < b.degree
    }

    /// Parses "b3", "#11", "5" …
    static func parse(_ s: Substring) -> ChordInterval {
        var alter = 0
        var rest = s
        while let c = rest.first, c == "b" || c == "#" {
            alter += c == "b" ? -1 : 1
            rest = rest.dropFirst()
        }
        return ChordInterval(Int(rest) ?? 1, alter)
    }
}

/// A chord type: tones from the root, the tones a player may leave out, and a simplicity rank.
struct ChordFormula: Sendable {
    let suffix: String
    let quality: String
    let tones: [ChordInterval]
    let optional: Set<ChordInterval>
    let rank: Int
    let aliases: [String]

    var pitchClasses: Set<Int> { Set(tones.map(\.pitchClass)) }
    var hasSeventh: Bool { tones.contains { $0.degree == 7 } }
    var hasSixth: Bool { tones.contains { $0.degree == 6 || $0.degree == 13 } }
    func has(degree: Int) -> Bool { tones.contains { $0.degree == degree } }

    init(_ suffix: String, _ quality: String, _ tones: String, optional: String = "", rank: Int, aliases: [String] = []) {
        self.suffix = suffix
        self.quality = quality
        self.tones = tones.split(separator: " ").map(ChordInterval.parse)
        self.optional = Set(optional.split(separator: " ").map(ChordInterval.parse))
        self.rank = rank
        self.aliases = aliases
    }
}

/// A name for a set of sounding notes.
public struct ChordName: Hashable, Sendable, Identifiable {
    public var id: String { symbol }
    public var root: Int
    public var rootName: String
    /// The chord type as written after the root, e.g. "m7b5" ("" = major triad).
    public var suffix: String
    /// The bass note when it is not the root (a slash chord); nil otherwise.
    public var bass: Int?
    public var bassName: String?
    /// "G/B", "Am7", "A9sus4" …
    public var symbol: String
    /// The same slash chord said the other way: "G on B" (nil when the root is in the bass).
    public var onName: String?
    /// Other common ways to write the same chord, e.g. ["A9sus", "Asus9"].
    public var aliases: [String]
    /// Words for the chord type: "major", "minor seventh" …
    public var quality: String
    /// Chord tones that sound in the shape, low to high in the chord (1, 3, 5 …).
    public var tones: [ChordInterval]
    /// Spelled names of `tones`, e.g. ["G", "B", "D"].
    public var toneNames: [String]
    /// Tones of the full chord that the shape leaves out (usually the 5th).
    public var omitted: [ChordInterval]
    /// Higher is a more natural name for this shape.
    public var score: Int

    /// "G major with B in the bass", "A suspended ninth (9sus4)" …
    public var description: String {
        let q = quality.isEmpty ? suffix : quality
        var text = "\(rootName) \(q)"
        if let bassName { text += ", \(bassName) in the bass" }
        if !omitted.isEmpty { text += " (no \(omitted.map(\.label).joined(separator: ", ")))" }
        return text
    }
}

/// A chord read from a typed symbol.
public struct ChordReading: Hashable, Sendable, Identifiable {
    public var id: String { symbol + "|" + tones.map(\.label).joined(separator: " ") }
    /// What was typed, tidied (e.g. "Asus9").
    public var typed: String
    /// The usual way to write it (e.g. "A9sus4", "G/B").
    public var symbol: String
    public var onName: String?
    public var root: Int
    public var rootName: String
    public var bass: Int?
    public var bassName: String?
    public var tones: [ChordInterval]
    public var toneNames: [String]
    /// Tones that a guitar shape may leave out.
    public var optional: Set<ChordInterval>
    /// Explanations: how an unusual or ambiguous symbol was read.
    public var notes: [String]
    public var quality: String

    public var pitchClasses: Set<Int> { Set(tones.map { ($0.pitchClass + root) % 12 }) }
}

public struct ChordParseError: Error, Hashable, Sendable, LocalizedError {
    public var message: String
    public init(message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// A playable shape. `frets[0]` is the 6th (lowest) string … `frets[5]` the 1st; nil = muted.
/// Frets are counted from the capo.
public struct ChordVoicing: Hashable, Sendable, Identifiable {
    public var id: String { shape }
    public var frets: [Int?]
    public var score: Int

    public init(frets: [Int?], score: Int = 0) {
        self.frets = frets
        self.score = score
    }

    /// "x20003", or "x-10-12-12-11-x" when a fret is 10 or higher.
    public var shape: String { Chords.shapeString(frets) }
    /// The lowest fretted fret (for a chord box), 0 when every note is open or muted.
    public var lowestFret: Int { frets.compactMap { $0 }.filter { $0 > 0 }.min() ?? 0 }
    public var highestFret: Int { frets.compactMap { $0 }.max() ?? 0 }
}

public enum Chords {
    // MARK: Chord types

    static let formulas: [ChordFormula] = [
        ChordFormula("", "major", "1 3 5", optional: "5", rank: 0, aliases: ["maj", "major", "M"]),
        ChordFormula("m", "minor", "1 b3 5", optional: "5", rank: 1, aliases: ["min", "mi", "-", "minor"]),
        ChordFormula("5", "power chord", "1 5", rank: 2, aliases: ["no3"]),
        ChordFormula("7", "dominant seventh", "1 3 5 b7", optional: "5", rank: 3, aliases: ["dom7", "dom"]),
        ChordFormula("m7", "minor seventh", "1 b3 5 b7", optional: "5", rank: 3, aliases: ["min7", "mi7", "-7"]),
        ChordFormula("maj7", "major seventh", "1 3 5 7", optional: "5", rank: 4, aliases: ["M7", "Δ", "Δ7", "ma7", "j7", "major7"]),
        ChordFormula("sus4", "suspended fourth", "1 4 5", rank: 4, aliases: ["sus"]),
        ChordFormula("sus2", "suspended second", "1 2 5", rank: 4),
        ChordFormula("add9", "added ninth", "1 3 5 9", optional: "5", rank: 5, aliases: ["add2", "2"]),
        ChordFormula("6", "major sixth", "1 3 5 6", optional: "5", rank: 5, aliases: ["maj6", "add6", "M6"]),
        ChordFormula("dim", "diminished", "1 b3 b5", rank: 6, aliases: ["°", "o", "mb5", "diminished"]),
        ChordFormula("aug", "augmented", "1 3 #5", rank: 6, aliases: ["+", "augmented", "#5"]),
        ChordFormula("m6", "minor sixth", "1 b3 5 6", optional: "5", rank: 6, aliases: ["min6", "-6", "madd6"]),
        ChordFormula("madd9", "minor added ninth", "1 b3 5 9", optional: "5", rank: 6, aliases: ["minadd9", "-add9", "madd2"]),
        ChordFormula("9", "dominant ninth", "1 3 5 b7 9", optional: "5", rank: 6),
        ChordFormula("7sus4", "seventh suspended fourth", "1 4 5 b7", optional: "5", rank: 6, aliases: ["7sus", "sus47"]),
        ChordFormula("m7b5", "half-diminished (minor seventh flat five)", "1 b3 b5 b7", rank: 7, aliases: ["ø", "ø7", "min7b5", "-7b5", "halfdim", "half-dim"]),
        ChordFormula("dim7", "diminished seventh", "1 b3 b5 bb7", rank: 7, aliases: ["°7", "o7"]),
        ChordFormula("m9", "minor ninth", "1 b3 5 b7 9", optional: "5", rank: 7, aliases: ["min9", "mi9", "-9"]),
        ChordFormula("maj9", "major ninth", "1 3 5 7 9", optional: "5", rank: 7, aliases: ["M9", "Δ9", "ma9"]),
        ChordFormula("add11", "added eleventh", "1 3 5 11", optional: "5", rank: 7, aliases: ["add4"]),
        ChordFormula("sus4add9", "suspended fourth with added ninth", "1 4 5 9", optional: "5", rank: 7, aliases: ["sus2sus4", "sus24", "sus42", "sus4add2"]),
        ChordFormula("m(maj7)", "minor-major seventh", "1 b3 5 7", optional: "5", rank: 8, aliases: ["mmaj7", "mM7", "minmaj7", "-maj7", "-Δ7", "mΔ7", "m/maj7"]),
        ChordFormula("6/9", "six-nine", "1 3 5 6 9", optional: "5", rank: 8, aliases: ["69", "6add9", "maj69"]),
        ChordFormula("9sus4", "ninth suspended fourth", "1 4 5 b7 9", optional: "5", rank: 8, aliases: ["9sus"]),
        ChordFormula("7sus2", "seventh suspended second", "1 2 5 b7", optional: "5", rank: 8),
        ChordFormula("madd11", "minor added eleventh", "1 b3 5 11", optional: "5", rank: 8, aliases: ["madd4", "minadd11"]),
        ChordFormula("(b5)", "major flat five", "1 3 b5", rank: 9, aliases: ["b5", "majb5"]),
        ChordFormula("m6/9", "minor six-nine", "1 b3 5 6 9", optional: "5", rank: 9, aliases: ["m69", "-69", "m6add9"]),
        ChordFormula("7b9", "dominant seventh flat nine", "1 3 5 b7 b9", optional: "5", rank: 9),
        ChordFormula("7#9", "dominant seventh sharp nine", "1 3 5 b7 #9", optional: "5", rank: 9),
        ChordFormula("7#5", "augmented seventh", "1 3 #5 b7", rank: 9, aliases: ["aug7", "+7", "7aug", "7+", "aug(b7)"]),
        ChordFormula("7b5", "dominant seventh flat five", "1 3 b5 b7", rank: 9),
        ChordFormula("11", "dominant eleventh", "1 3 5 b7 9 11", optional: "3 5 9", rank: 10),
        ChordFormula("m11", "minor eleventh", "1 b3 5 b7 9 11", optional: "5 9", rank: 10, aliases: ["min11", "-11", "mi11"]),
        ChordFormula("13", "dominant thirteenth", "1 3 5 b7 9 13", optional: "5 9", rank: 10),
        ChordFormula("m(maj9)", "minor-major ninth", "1 b3 5 7 9", optional: "5", rank: 10, aliases: ["mmaj9", "mM9", "-maj9", "-Δ9"]),
        ChordFormula("maj7#5", "augmented major seventh", "1 3 #5 7", rank: 10, aliases: ["augmaj7", "+maj7", "maj7aug"]),
        ChordFormula("maj7#11", "major seventh sharp eleven", "1 3 5 7 #11", optional: "5", rank: 10, aliases: ["Δ#11"]),
        ChordFormula("7#11", "dominant seventh sharp eleven", "1 3 5 b7 #11", optional: "5", rank: 10),
        ChordFormula("maj13", "major thirteenth", "1 3 5 7 9 13", optional: "5 9", rank: 11, aliases: ["M13", "Δ13", "ma13"]),
        ChordFormula("m13", "minor thirteenth", "1 b3 5 b7 9 13", optional: "5 9", rank: 11, aliases: ["min13", "-13", "mi13"]),
        ChordFormula("13sus4", "thirteenth suspended fourth", "1 4 5 b7 9 13", optional: "5 9", rank: 11, aliases: ["13sus"]),
        ChordFormula("9#11", "dominant ninth sharp eleven", "1 3 5 b7 9 #11", optional: "5", rank: 11),
        ChordFormula("7b13", "dominant seventh flat thirteen", "1 3 5 b7 b13", optional: "5", rank: 11),
        ChordFormula("9b5", "dominant ninth flat five", "1 3 b5 b7 9", rank: 11),
        ChordFormula("9#5", "augmented ninth", "1 3 #5 b7 9", rank: 11, aliases: ["aug9", "+9", "9aug", "9+"]),
        ChordFormula("maj11", "major eleventh", "1 3 5 7 9 11", optional: "5 9", rank: 12, aliases: ["M11", "Δ11"]),
        ChordFormula("maj9#11", "major ninth sharp eleven", "1 3 5 7 9 #11", optional: "5", rank: 12, aliases: ["Δ9#11"]),
        ChordFormula("13b9", "dominant thirteenth flat nine", "1 3 5 b7 b9 13", optional: "5", rank: 12),
        ChordFormula("7#5#9", "altered seventh (sharp five, sharp nine)", "1 3 #5 b7 #9", rank: 12, aliases: ["aug7#9"]),
        ChordFormula("7#5b9", "altered seventh (sharp five, flat nine)", "1 3 #5 b7 b9", rank: 12, aliases: ["aug7b9"]),
        ChordFormula("13#11", "dominant thirteenth sharp eleven", "1 3 5 b7 9 #11 13", optional: "5 9", rank: 13),
    ]

    /// Extra ways a chord type is commonly written (shown next to a name).
    static let displayAliases: [String: [String]] = [
        "9sus4": ["9sus", "sus9"],
        "sus2": ["sus9 (some songbooks)"],
        "7sus4": ["7sus"],
        "m7b5": ["ø7"],
        "maj7": ["Δ7"],
        "aug": ["+"],
        "7#5": ["aug7", "+7"],
        "dim7": ["°7"],
        "6/9": ["69"],
        "add9": ["add2"],
        "13sus4": ["13sus"],
    ]

    // MARK: Naming

    /// Names the chord made by these MIDI pitches (any order, duplicates allowed). The lowest
    /// pitch is the bass. Results are ordered from the most to the least natural name.
    public static func name(pitches: [Int], limit: Int = 6) -> [ChordName] {
        guard let lowest = pitches.min() else { return [] }
        let bassPC = mod12(lowest)
        let pcs = Set(pitches.map(mod12))
        guard pcs.count >= 2 else { return [] }
        // Is the bass pitch class only in the bass (so it may be a passing bass note)?
        let bassOnlyInBass = pitches.filter { mod12($0) == bassPC }.count == 1
        var results: [ChordName] = []
        for root in pcs.sorted() {
            results += candidates(root: root, pcs: pcs, bassPC: bassPC, excludeBass: false)
            if bassOnlyInBass && root != bassPC && pcs.count >= 3 {
                results += candidates(root: root, pcs: pcs.subtracting([bassPC]), bassPC: bassPC, excludeBass: true)
            }
        }
        var seen = Set<String>()
        return results.sorted { $0.score != $1.score ? $0.score > $1.score : $0.symbol != $1.symbol ? $0.symbol < $1.symbol : $0.quality < $1.quality }
            .filter { seen.insert($0.symbol).inserted }
            .prefix(limit).map { $0 }
    }

    /// Names a guitar shape. `frets[0]` is the lowest string; nil = muted; frets count from the capo.
    public static func name(frets: [Int?], tuning: Tuning = .standard, capo: Int = 0, limit: Int = 6) -> [ChordName] {
        name(pitches: pitches(frets: frets, tuning: tuning, capo: capo), limit: limit)
    }

    /// Sounding MIDI pitches of a shape, lowest string first.
    public static func pitches(frets: [Int?], tuning: Tuning = .standard, capo: Int = 0) -> [Int] {
        zip(tuning.openStrings, frets).compactMap { open, fret in fret.map { open + capo + $0 } }
    }

    private static func candidates(root: Int, pcs: Set<Int>, bassPC: Int, excludeBass: Bool) -> [ChordName] {
        let intervals = Set(pcs.map { mod12($0 - root) })
        var out: [ChordName] = []
        for f in formulas {
            // Two notes are a power chord or a third (C5, C(no5), Cm(no5)), never a bigger chord.
            if pcs.count == 2 && !["5", "", "m"].contains(f.suffix) { continue }
            let tonePCs = f.pitchClasses
            let required = Set(f.tones.filter { !f.optional.contains($0) }.map(\.pitchClass))
            guard required.isSubset(of: intervals) else { continue }
            // A foreign bass (excludeBass) must not be a tone of the chord: that is an inversion instead.
            if excludeBass && tonePCs.contains(mod12(bassPC - root)) { continue }
            // Notes outside the chord type must be ordinary added tones.
            var adds: [ChordInterval] = []
            var ok = true
            for l in intervals.subtracting(tonePCs).sorted() {
                guard let add = addedTone(l, to: f, intervals: intervals) else { ok = false; break }
                adds.append(add)
            }
            guard ok else { continue }
            if pcs.count <= 2 && adds.count > 0 { continue }
            let omitted = f.tones.filter { !intervals.contains($0.pitchClass) }
            var score = 1000 - 3 * f.rank - 15 * adds.count
            for o in omitted { score -= o.degree == 5 ? 5 : o.degree == 3 ? 10 : 6 }
            if root == bassPC { score += 40 }
            // A triad over a passing bass (G/F#, Am/G) is the usual name; keep it close to the inversion.
            if excludeBass { score -= 5 }

            var suffix = f.suffix + adds.map { "add" + $0.label }.joined()
            if pcs.count == 2 && omitted.contains(ChordInterval(5)) && f.suffix.isEmpty { suffix = "(no5)" }
            if pcs.count == 2 && omitted.contains(ChordInterval(5)) && f.suffix == "m" { suffix = "m(no5)" }
            let present = (f.tones.filter { intervals.contains($0.pitchClass) } + adds).sorted()
            let minor = f.tones.contains(ChordInterval(3, -1)) && !f.tones.contains(ChordInterval(3))
            let rootName = preferredName(root, minor: minor)
            let rootLetter = letterIndex(rootName)
            let bass: Int? = root == bassPC ? nil : bassPC
            let bassInterval = (f.tones + adds).first { $0.pitchClass == mod12(bassPC - root) }
            let bassName = bass.map { b in
                bassInterval.flatMap { spell(rootLetter: rootLetter, root: root, interval: $0) }
                    ?? PitchSpeller.name(pitchClass: b, preferFlats: rootName.contains("b"))
            }
            let toneNames = present.map {
                spell(rootLetter: rootLetter, root: root, interval: $0) ?? PitchSpeller.name(pitchClass: root + $0.semitones, preferFlats: rootName.contains("b"))
            }
            let symbol = rootName + suffix + (bassName.map { "/" + $0 } ?? "")
            let aliases = (adds.isEmpty ? displayAliases[f.suffix] ?? [] : []).map { rootName + $0 + (bassName.map { "/" + $0 } ?? "") }
            out.append(ChordName(root: root, rootName: rootName, suffix: suffix, bass: bass, bassName: bassName, symbol: symbol,
                                 onName: bassName.map { "\(rootName)\(suffix) on \($0)" }, aliases: aliases,
                                 quality: adds.isEmpty ? f.quality : "\(f.quality.isEmpty ? "major" : f.quality) with \(adds.map { "added \($0.label)" }.joined(separator: " and "))",
                                 tones: present, toneNames: toneNames, omitted: omitted, score: score))
        }
        return out
    }

    /// A note outside the chord type that can be named as an added tone.
    private static func addedTone(_ semis: Int, to f: ChordFormula, intervals: Set<Int>) -> ChordInterval? {
        switch semis {
        case 2 where !f.hasSeventh && !f.hasSixth && !f.has(degree: 9) && !f.has(degree: 2):
            return ChordInterval(9)
        case 5 where !f.has(degree: 11) && !f.has(degree: 4) && !f.has(degree: 2):
            return ChordInterval(11)
        case 6 where !f.hasSeventh && !f.hasSixth && intervals.contains(7) && (f.has(degree: 3)) && !f.has(degree: 11):
            return ChordInterval(11, 1)
        default:
            return nil
        }
    }

    // MARK: Reading typed symbols

    /// Reads a typed chord symbol. Most symbols give one reading; an ambiguous one ("Asus9")
    /// or one with a redundant part ("B11add9") gives the possible readings, most usual first.
    public static func parse(_ text: String) throws -> [ChordReading] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
        guard let first = trimmed.first else {
            throw ChordParseError(message: "Type a chord name, for example Asus9, B11add9 or G on B.")
        }
        guard let rootLetterValue = noteLetter(first) else {
            throw ChordParseError(message: "A chord starts with a note name A–G, for example Asus9, B11add9 or G on B.")
        }
        var rest = Substring(trimmed.dropFirst())
        var rootName = rootLetterValue
        if let c = rest.first, c == "#" || c == "b" {
            rootName.append(c)
            rest = rest.dropFirst()
        }
        guard let root = PitchSpeller.pitchClass(of: rootName) else {
            throw ChordParseError(message: "“\(rootName)” is not a note name.")
        }

        // Bass: "/B", "/F#", " on B", "onB".
        var bassName: String?
        let restString = String(rest)
        for pattern in ["/\\s*([A-Ga-g][#b]?)\\s*$", "(?i:on)\\s*([A-Ga-g][#b]?)\\s*$"] {
            let regex = try! NSRegularExpression(pattern: pattern)
            if let m = regex.firstMatch(in: restString, range: NSRange(restString.startIndex..., in: restString)),
               let r = Range(m.range(at: 1), in: restString), let whole = Range(m.range, in: restString) {
                let name = String(restString[r])
                bassName = name.prefix(1).uppercased() + name.dropFirst()
                rest = Substring(restString[..<whole.lowerBound])
                break
            }
        }
        let bass = bassName.flatMap { PitchSpeller.pitchClass(of: $0) }

        let suffix = normalize(String(rest))
        var readings: [ChordReading] = []
        if suffix.contains("sus9") {
            // "sus9" is written two ways: a dominant 9 with a 4th (A9sus) or a sus2 with the 2nd up an octave.
            let a = try read(suffix: suffix.replacingOccurrences(of: "sus9", with: "9sus4"), root: root, rootName: rootName, bass: bass, bassName: bassName, typed: trimmed)
            let b = try read(suffix: suffix.replacingOccurrences(of: "sus9", with: "sus2"), root: root, rootName: rootName, bass: bass, bassName: bassName, typed: trimmed)
            var ra = a.reading
            ra.notes.insert("“sus9” read as \(ra.symbol): a 9 chord (with its flat 7th) whose 3rd is replaced by the 4th — also written \(rootName)9sus.", at: 0)
            var rb = b.reading
            rb.notes.insert("Some songbooks write “sus9” for a sus2 chord with the 2nd played up an octave as a 9th, and no 7th.", at: 0)
            readings = [ra, rb]
        } else {
            let first = try read(suffix: suffix, root: root, rootName: rootName, bass: bass, bassName: bassName, typed: trimmed)
            readings = [first.reading]
            if let alt = first.addReading {
                let second = try read(suffix: alt, root: root, rootName: rootName, bass: bass, bassName: bassName, typed: trimmed)
                var r = second.reading
                r.notes.insert("If you meant \(rootName) with added tones and no 7th, it is \(r.symbol).", at: 0)
                readings.append(r)
            }
        }
        return readings
    }

    private struct ParsedSuffix {
        var reading: ChordReading
        /// For "11add9"-style symbols: the same tones read as added tones without the 7th.
        var addReading: String?
    }

    private static func read(suffix: String, root: Int, rootName: String, bass: Int?, bassName: String?, typed: String) throws -> ParsedSuffix {
        // Longest chord type first, then modifiers; fall back to shorter types if the rest does not read.
        let options = formulaAliases.filter { suffix.hasPrefix($0.alias) }
        var lastError: ChordParseError?
        for option in options {
            do {
                var parsed = try applyModifiers(String(suffix.dropFirst(option.alias.count)), to: option.formula, root: root, rootName: rootName)
                parsed.reading.bass = bass == root ? nil : bass
                parsed.reading.bassName = bass == root ? nil : bassName
                parsed.reading.typed = typed
                finish(&parsed.reading)
                return parsed
            } catch let e as ChordParseError {
                // Keep the message from the longest chord type: it points at the part that is wrong.
                if lastError == nil { lastError = e }
            }
        }
        throw lastError ?? ChordParseError(message: "“\(suffix)” is not a chord type I know.")
    }

    private static func applyModifiers(_ rest: String, to f: ChordFormula, root: Int, rootName: String) throws -> ParsedSuffix {
        var tones = f.tones
        var optional = f.optional
        var notes: [String] = []
        var addReading: String?
        var s = Substring(rest)
        func take(_ prefix: String) -> Bool {
            if s.hasPrefix(prefix) { s = s.dropFirst(prefix.count); return true }
            return false
        }
        func number() -> Int? {
            let digits = s.prefix { $0.isNumber }
            guard let n = Int(digits), !digits.isEmpty else { return nil }
            s = s.dropFirst(digits.count)
            return n
        }
        while !s.isEmpty {
            if take("add") {
                var alter = 0
                if take("#") { alter = 1 } else if take("b") { alter = -1 }
                guard let n = number(), [2, 4, 6, 9, 11, 13].contains(n) else {
                    throw ChordParseError(message: "“add” needs 9, 11 or 13 (or 2, 4, 6) after it.")
                }
                let degree = n == 2 ? 9 : n == 4 ? 11 : n == 6 ? 13 : n
                let tone = ChordInterval(degree, alter)
                if let existing = tones.first(where: { $0.pitchClass == tone.pitchClass }) {
                    // Asked for explicitly, so a shape should not leave it out.
                    optional.remove(existing)
                    let name = spell(rootLetter: letterIndex(rootName), root: root, interval: existing) ?? ""
                    notes.append("“add\(n)” adds nothing here: \(rootName)\(f.suffix) already contains the \(ordinal(existing.label)) (\(name)).")
                    if ["9", "11", "13", "m9", "m11", "m13", "maj9", "maj11", "maj13"].contains(f.suffix) {
                        let minor = f.suffix.hasPrefix("m") && !f.suffix.hasPrefix("maj")
                        let ext = f.tones.filter { $0.degree >= 9 }.map { "add\($0.label)" }.joined()
                        addReading = (minor ? "m" : "") + ext
                    }
                } else {
                    tones.append(tone)
                }
            } else if take("sus") {
                let n = number() ?? 4
                guard n == 2 || n == 4 else { throw ChordParseError(message: "“sus” is followed by 2 or 4.") }
                tones.removeAll { $0.degree == 3 }
                tones.append(ChordInterval(n))
            } else if take("no") {
                guard let n = number(), n == 3 || n == 5 || n == 1 else { throw ChordParseError(message: "“no” is followed by 3 or 5, e.g. no3.") }
                tones.removeAll { $0.degree == n }
            } else if let c = s.first, c == "#" || c == "b" {
                s = s.dropFirst()
                guard let n = number(), [5, 9, 11, 13].contains(n) else {
                    throw ChordParseError(message: "An alteration is #5, b5, b9, #9, #11 or b13.")
                }
                let alter = c == "#" ? 1 : -1
                if let i = tones.firstIndex(where: { $0.degree == n }) {
                    optional.remove(tones[i])
                    tones[i].alter = alter
                } else {
                    tones.append(ChordInterval(n, alter))
                }
            } else if s.hasPrefix("/") {
                throw ChordParseError(message: "After “/” comes one bass note, A–G (for example G/B or D/F#). Chords over chords, like C/D7, are not read.")
            } else if s.hasPrefix("alt") {
                throw ChordParseError(message: "“alt” leaves open which tones are altered. Write them out, for example \(rootName)7b9#5 or \(rootName)7#9b13.")
            } else {
                throw ChordParseError(message: "I can't read “\(s)” in this chord name.")
            }
        }
        // Keep one tone per pitch class and order them from the root up.
        var seen = Set<Int>()
        tones = tones.sorted().filter { seen.insert($0.pitchClass).inserted }
        optional = optional.filter { tones.contains($0) }
        let reading = ChordReading(typed: "", symbol: "", onName: nil, root: root, rootName: rootName, bass: nil, bassName: nil,
                                   tones: tones, toneNames: [], optional: optional, notes: notes, quality: f.quality)
        return ParsedSuffix(reading: reading, addReading: addReading)
    }

    /// Fills in spelled names and the usual symbol of a reading.
    private static func finish(_ r: inout ChordReading) {
        let letter = letterIndex(r.rootName)
        r.toneNames = r.tones.map { spell(rootLetter: letter, root: r.root, interval: $0) ?? PitchSpeller.name(pitchClass: r.root + $0.semitones, preferFlats: r.rootName.contains("b")) }
        // The usual name: what the namer calls these tones with this root and bass. The typed
        // root and bass spellings are kept (Db stays Db).
        let rootMidi = 48 + r.root
        var pitches = r.tones.map { rootMidi + $0.semitones }
        if let b = r.bass { pitches.append(36 + b) }
        let named = name(pitches: pitches, limit: 24).first { $0.root == r.root && $0.bass == r.bass && $0.omitted.isEmpty }
        let suffix = named?.suffix ?? fallbackSuffix(r)
        if let named { r.quality = named.quality }
        r.symbol = r.rootName + suffix + (r.bassName.map { "/" + $0 } ?? "")
        r.onName = r.bassName.map { "\(r.rootName)\(suffix) on \($0)" }
    }

    /// A readable suffix for tones the namer has no single name for, e.g. "m7b9".
    private static func fallbackSuffix(_ r: ChordReading) -> String {
        let labels = r.tones.map(\.label)
        var s = labels.contains("b3") && !labels.contains("3") ? "m" : ""
        if labels.contains("b7") { s += "7" } else if labels.contains("7") { s += "maj7" }
        for t in r.tones where t.degree >= 9 || (t.degree == 5 && t.alter != 0) {
            s += t.alter == 0 ? "add\(t.degree)" : t.label
        }
        if !labels.contains("3") && !labels.contains("b3") {
            if labels.contains("4") { s += "sus4" } else if labels.contains("2") { s += "sus2" } else { s += "(no3)" }
        }
        if !r.tones.contains(where: { $0.degree == 5 }) { s += "(no5)" }
        return s
    }

    private static let formulaAliases: [(alias: String, formula: ChordFormula)] = {
        var list: [(String, ChordFormula)] = []
        for f in formulas {
            for a in [f.suffix] + f.aliases {
                list.append((normalize(a), f))
            }
        }
        // Longest alias first so "m7b5" wins over "m7" + "b5"; the major triad ("") comes last.
        var seen = Set<String>()
        return list.filter { seen.insert($0.0).inserted }.sorted { $0.0.count > $1.0.count }
    }()

    /// Brings the many ways of writing a chord type to one spelling (lowercase, no spaces or brackets).
    static func normalize(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
            .replacingOccurrences(of: "∆", with: "Δ").replacingOccurrences(of: "^", with: "Δ")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "ø7", with: "m7b5").replacingOccurrences(of: "ø", with: "m7b5")
            .replacingOccurrences(of: "°7", with: "dim7").replacingOccurrences(of: "°", with: "dim")
        s = s.filter { !" ()[],.".contains($0) }
        // Δ alone is a major seventh; Δ9, Δ13 … keep their number.
        var delta = ""
        let dc = Array(s)
        for (i, c) in dc.enumerated() {
            if c == "Δ" { delta += (i + 1 < dc.count && dc[i + 1].isNumber) ? "maj" : "maj7" } else { delta.append(c) }
        }
        s = delta.replacingOccurrences(of: "maj77", with: "maj7")
        // A capital M not starting a word (M7, M9, mM7, CM) means major.
        var out = ""
        let chars = Array(s)
        for (i, c) in chars.enumerated() {
            if c == "M" && (i + 1 == chars.count || !chars[i + 1].isLetter || chars[i + 1] == "b") {
                out += "maj"
            } else {
                out.append(c)
            }
        }
        s = out.lowercased()
        s = s.replacingOccurrences(of: "6/9", with: "69").replacingOccurrences(of: "m/maj", with: "mmaj")
        for (a, b) in [("major", "maj"), ("minor", "m"), ("diminished", "dim"), ("augmented", "aug"), ("half-dim", "m7b5"), ("halfdim", "m7b5"),
                       ("omit", "no"), ("dom", ""), ("min", "m"), ("ma7", "maj7"), ("ma9", "maj9"), ("ma13", "maj13")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        // "maj" itself contains "ma": undo "majj7" style doubles from the line above.
        s = s.replacingOccurrences(of: "majj", with: "maj")
        s = s.replacingOccurrences(of: "mi", with: "m")
        if s.hasPrefix("+") { s = "aug" + s.dropFirst() }
        if s.hasPrefix("-") { s = "m" + s.dropFirst() }
        if s == "o" || (s.hasPrefix("o") && s.dropFirst().first?.isNumber == true) { s = "dim" + s.dropFirst() }
        for (a, b) in [("+5", "#5"), ("-5", "b5"), ("+9", "#9"), ("-9", "b9"), ("+11", "#11"), ("-13", "b13"), ("+", "aug")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        // "sus" alone means sus4; "sus2sus4" style combinations.
        s = s.replacingOccurrences(of: "sus2sus4", with: "sus4add9").replacingOccurrences(of: "sus4sus2", with: "sus4add9")
        if let r = s.range(of: "sus"), !s[r.upperBound...].hasPrefix("2"), !s[r.upperBound...].hasPrefix("4"), !s[r.upperBound...].hasPrefix("9") {
            s.replaceSubrange(r, with: "sus4")
        }
        return s
    }

    // MARK: Shapes for a chord

    /// Playable shapes for a reading on this tuning, best first. Every shape keeps the right bass
    /// note (the root, or the slash bass), sounds only chord tones and has every tone that may not be left out.
    public static func voicings(for r: ChordReading, tuning: Tuning = .standard, capo: Int = 0, maxFret: Int = 15, limit: Int = 10) -> [ChordVoicing] {
        let chordPCs = r.pitchClasses
        let required = Set(r.tones.filter { !r.optional.contains($0) }.map { mod12(r.root + $0.pitchClass) })
        let bassPC = r.bass ?? r.root
        let allowed = chordPCs.union([bassPC])
        let opens = tuning.openStrings.map { $0 + capo }
        let minStrings = chordPCs.count <= 2 ? 2 : max(3, min(4, required.count))
        let hasFlatNine = r.tones.contains { $0.pitchClass == 1 }
        var best: [String: ChordVoicing] = [:]

        for window in 0...max(0, maxFret - 3) {
            let lo = max(1, window), hi = window + 3
            let options: [[Int?]] = opens.map { open in
                var o: [Int?] = [nil]
                if allowed.contains(mod12(open)) { o.append(0) }
                for f in lo...hi where f <= maxFret && allowed.contains(mod12(open + f)) { o.append(f) }
                return o
            }
            var frets = [Int?](repeating: nil, count: opens.count)
            // Strings are chosen low to high; the first sounding string must give the bass note,
            // and at most one string inside the shape may be muted.
            func visit(_ s: Int, started: Bool, gap: Int, interior: Int) {
                if s == opens.count {
                    evaluate()
                    return
                }
                for o in options[s] {
                    if let o {
                        if !started && mod12(opens[s] + o) != bassPC { continue }
                        let inside = interior + (started ? gap : 0)
                        if inside > 1 { continue }
                        frets[s] = o
                        visit(s + 1, started: true, gap: 0, interior: inside)
                    } else {
                        frets[s] = nil
                        visit(s + 1, started: started, gap: started ? gap + 1 : 0, interior: interior)
                    }
                }
                frets[s] = nil
            }
            func evaluate() {
                let sounding = frets.indices.filter { frets[$0] != nil }
                guard sounding.count >= minStrings, let firstS = sounding.first, let lastS = sounding.last else { return }
                let pcs = Set(sounding.map { mod12(opens[$0] + frets[$0]!) })
                guard required.isSubset(of: pcs), pcs.isSubset(of: allowed) else { return }
                // At least three different notes above a foreign bass, or the shape names as another chord.
                guard pcs.intersection(chordPCs).count >= min(3, chordPCs.count) else { return }
                // The bass string must really be the lowest note (an open string can sound below a high fret).
                let bassPitch = opens[firstS] + frets[firstS]!
                guard sounding.dropFirst().allSatisfy({ opens[$0] + frets[$0]! >= bassPitch }) else { return }
                // A foreign slash bass sounds only in the bass.
                if !chordPCs.contains(bassPC) && sounding.dropFirst().contains(where: { mod12(opens[$0] + frets[$0]!) == bassPC }) { return }
                let fretted = sounding.compactMap { frets[$0] }.filter { $0 > 0 }
                let minF = fretted.min() ?? 0, maxF = fretted.max() ?? 0
                guard maxF - minF <= 3 else { return }
                // Fingers: a barre at the lowest fret counts once when nothing between its strings is lower.
                let atMin = sounding.filter { frets[$0] == minF && minF > 0 }
                var fingers = fretted.count
                if atMin.count >= 2, let a = atMin.first, let b = atMin.last {
                    let barreOK = (a...b).allSatisfy { (frets[$0] ?? 0) >= minF }
                    if barreOK { fingers = fretted.count - atMin.count + 1 }
                }
                guard fingers <= 4 else { return }
                let interiorMutes = (firstS...lastS).filter { frets[$0] == nil }.count
                guard interiorMutes <= 1 else { return }
                let openCount = sounding.filter { frets[$0] == 0 }.count
                // Leaving out the 5th is normal; leaving out another tone costs more.
                let omitted = r.optional.filter { !pcs.contains(mod12(r.root + $0.pitchClass)) }
                    .reduce(0) { $0 + ($1 == ChordInterval(5) ? 3 : 8) }
                let sorted = sounding.map { opens[$0] + frets[$0]! }.sorted()
                // Two strings on the same pitch waste a string and sound thin.
                let unisons = zip(sorted, sorted.dropFirst()).filter { $0 == $1 }.count
                var score = 100 + 7 * sounding.count - 3 * minF - omitted - 25 * interiorMutes - 10 * unisons
                // Open strings ring well in first position; higher up they make awkward jumps.
                score += minF <= 3 ? 3 * openCount : -5 * openCount
                if fingers == 4 { score -= 4 }
                score -= maxF - minF == 3 ? 10 : maxF - minF == 2 ? 2 : 0
                // A close interval at the bottom of the guitar sounds muddy.
                if sorted.count >= 2, sorted[0] < 52 {
                    let gap = sorted[1] - sorted[0]
                    score -= gap <= 2 ? 14 : gap == 3 ? 8 : 0
                }
                // Semitone rubs (a minor 2nd or 9th between two strings) sound harsh unless the chord is built on one.
                if !hasFlatNine {
                    for (i, a) in sorted.enumerated() { for b in sorted[(i + 1)...] where b - a == 1 || b - a == 13 { score -= b - a == 1 ? 10 : 5 } }
                }
                score -= 2 * (opens.count - 1 - lastS)
                // Prefer the bass on one of the three lowest strings.
                if firstS > 2 { score -= 4 * (firstS - 2) }
                let v = ChordVoicing(frets: frets, score: score)
                if (best[v.shape]?.score ?? Int.min) < score { best[v.shape] = v }
            }
            visit(0, started: false, gap: 0, interior: 0)
        }
        // Best first, with a few shapes per neck region (open position, frets 1–4, 5–8 …) so the list covers the neck.
        var perRegion: [Int: Int] = [:]
        var out: [ChordVoicing] = []
        for v in best.values.sorted(by: { $0.score != $1.score ? $0.score > $1.score : $0.shape < $1.shape }) {
            let region = v.lowestFret == 0 ? 0 : (v.lowestFret + 3) / 4
            if perRegion[region, default: 0] >= (region <= 1 ? 3 : 2) { continue }
            perRegion[region, default: 0] += 1
            out.append(v)
            if out.count == limit { break }
        }
        return out
    }

    // MARK: Helpers

    public static func shapeString(_ frets: [Int?]) -> String {
        if frets.contains(where: { ($0 ?? 0) >= 10 }) {
            return frets.map { $0.map(String.init) ?? "x" }.joined(separator: "-")
        }
        return frets.map { $0.map(String.init) ?? "x" }.joined()
    }

    /// Reads "x20003" or "x-10-12-12-11-x" (lowest string first).
    public static func frets(fromShape shape: String) -> [Int?]? {
        let parts: [Substring] = shape.contains("-") ? shape.split(separator: "-") : shape.map { Substring(String($0)) }
        guard parts.count == 6 else { return nil }
        var out: [Int?] = []
        for p in parts {
            if p.lowercased() == "x" { out.append(nil) } else if let n = Int(p), (0...24).contains(n) { out.append(n) } else { return nil }
        }
        return out
    }

    static func mod12(_ x: Int) -> Int { ((x % 12) + 12) % 12 }

    private static func noteLetter(_ c: Character) -> String? {
        let u = String(c).uppercased()
        return ["A", "B", "C", "D", "E", "F", "G"].contains(u) ? u : nil
    }

    /// Root spelling for a name: sharps for minor chords on C#, D#, F#, G#; flats for Eb, Ab, Bb majors.
    static func preferredName(_ pc: Int, minor: Bool) -> String {
        let major = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
        let minorNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "Bb", "B"]
        return (minor ? minorNames : major)[mod12(pc)]
    }

    static func letterIndex(_ name: String) -> Int {
        ["C": 0, "D": 1, "E": 2, "F": 3, "G": 4, "A": 5, "B": 6][String(name.prefix(1))] ?? 0
    }

    /// Spells a chord tone from its degree (B11's 3rd is D#, not Eb). nil when that spelling would
    /// need a double accidental or an unusual name such as E# or Cb; the caller then uses a plain name.
    static func spell(rootLetter: Int, root: Int, interval: ChordInterval) -> String? {
        let letters = ["C", "D", "E", "F", "G", "A", "B"]
        let naturals = [0, 2, 4, 5, 7, 9, 11]
        let steps = (interval.degree - 1) % 7
        let letter = (rootLetter + steps) % 7
        var alter = mod12(root + interval.semitones - naturals[letter])
        if alter > 6 { alter -= 12 }
        guard abs(alter) <= 1 else { return nil }
        let name = letters[letter] + (alter == 1 ? "#" : alter == -1 ? "b" : "")
        if ["E#", "B#", "Cb", "Fb"].contains(name) { return nil }
        return name
    }

    private static func ordinal(_ label: String) -> String {
        let digits = label.filter(\.isNumber)
        let prefix = String(label.prefix { !$0.isNumber })
        let suffix: String
        switch digits {
        case "1": suffix = "st"
        case "2": suffix = "nd"
        case "3": suffix = "rd"
        default: suffix = "th"
        }
        return prefix + digits + suffix
    }
}
