import Foundation

/// A chord symbol on the song's chord track: what the band plays under the guitar line from
/// `start` for `duration` ticks. The melody stays a single guitar line; chords are shown above
/// the staff, can sound as a soft keyboard pad in playback and are exported to MusicXML and MIDI.
public struct ChordEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var start: Int
    public var duration: Int
    /// A chord symbol the chord reader understands, e.g. "Am7", "G/B", "Asus2".
    public var symbol: String

    public init(id: UUID = UUID(), start: Int, duration: Int, symbol: String) {
        self.id = id
        self.start = start
        self.duration = duration
        self.symbol = symbol
    }

    public var end: Int { start + duration }
}

/// What the app needs to know about a chord symbol: its root, bass and tones (spelled).
public struct ChordInfo: Hashable, Sendable {
    /// The symbol as the chord reader writes it (e.g. "Am7", "Cadd9/E").
    public var symbol: String
    public var root: Int
    public var rootName: String
    public var bass: Int?
    public var bassName: String?
    /// The symbol without its root and bass, e.g. "m7" for "Am7/G".
    public var suffix: String
    /// Pitch classes of the chord tones, root first, in the order of `toneNames`.
    public var tones: [Int]
    public var toneNames: [String]
    /// Tones a keyboard player may leave out (usually the 5th of an extended chord).
    public var optional: Set<Int>

    public var pitchClasses: Set<Int> {
        var s = Set(tones)
        if let bass { s.insert(bass) }
        return s
    }

    /// Reads a chord symbol; nil when it is not one.
    public init?(symbol: String) {
        guard let r = (try? Chords.parse(symbol))?.first else { return nil }
        self.init(reading: r)
    }

    public init(reading r: ChordReading) {
        symbol = r.symbol
        root = r.root
        rootName = r.rootName
        bass = r.bass
        bassName = r.bassName
        var s = r.symbol
        if s.hasPrefix(r.rootName) { s.removeFirst(r.rootName.count) }
        if let b = r.bassName, s.hasSuffix("/" + b) { s.removeLast(b.count + 1) }
        suffix = s
        tones = r.tones.map { Chords.mod12(r.root + $0.pitchClass) }
        toneNames = r.toneNames
        optional = Set(r.optional.map { Chords.mod12(r.root + $0.pitchClass) })
    }

    /// The same chord moved by `semitones`, with root and bass spelled for `key`.
    public func transposed(by semitones: Int, in key: MusicKey) -> String {
        let newRoot = ChordSpelling.rootName(Chords.mod12(root + semitones), in: key)
        let newBass = bass.map { ChordSpelling.rootName(Chords.mod12($0 + semitones), in: key) }
        return newRoot + suffix + (newBass.map { "/" + $0 } ?? "")
    }

    /// The same chord in another key: moved by the distance between the tonics (the nearer
    /// direction) and spelled with the letter of the same scale degree, so F#dim in A dorian
    /// becomes G#dim in B (not Abdim) and Bb in C becomes C in D.
    public func transposed(from old: MusicKey, to new: MusicKey) -> String {
        var shift = Chords.mod12(new.tonic - old.tonic)
        if shift > 6 { shift -= 12 }
        guard let oldTonic = ChordSpelling.letter(ChordSpelling.rootName(old.tonic, in: old)) else { return transposed(by: shift, in: new) }
        func spell(_ pc: Int, _ name: String) -> String {
            guard let l = ChordSpelling.letter(name) else { return ChordSpelling.rootName(Chords.mod12(pc + shift), in: new) }
            return ChordSpelling.degreeName(pc + shift, degree: l - oldTonic, in: new)
        }
        var result = spell(root, rootName) + suffix
        if let bass, let bassName { result += "/" + spell(bass, bassName) }
        return result
    }

    /// Reads symbols once and remembers them (chord tracks repeat the same few chords).
    public struct Cache {
        private var known: [String: ChordInfo?] = [:]
        public init() {}
        public mutating func info(_ symbol: String) -> ChordInfo? {
            if let hit = known[symbol] { return hit }
            let info = ChordInfo(symbol: symbol)
            known[symbol] = info
            return info
        }
    }
}

public enum ChordSpelling {
    static let flatNames = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

    /// Spells a chord root for a key: notes of the key as the key signature writes them, the
    /// raised seventh of a minor key with a sharp (E major's G# in A minor) and other chromatic
    /// roots with flats (Bb, Eb, Ab in C major: the chords borrowed from the parallel minor).
    public static func rootName(_ pc: Int, in key: MusicKey) -> String {
        let pc = Chords.mod12(pc)
        let natural = Scale(tonic: key.tonic, type: key.mode == .major ? .major : .minor)
        if natural.pitchClasses.contains(pc) {
            return name(PitchSpeller.spell(midi: 60 + pc, fifths: key.fifths))
        }
        if key.mode == .minor && pc == Chords.mod12(key.tonic + 11) {
            var seventh = PitchSpeller.spell(midi: 60 + key.tonic + 10, fifths: key.fifths)
            seventh.alter += 1
            return name(seventh)
        }
        return flatNames[pc]
    }

    /// Spells the root of a chord on a scale degree (0 = tonic) with that degree's letter, so a
    /// mode's own notes keep their names (F#, not Gb, as the 6th of A dorian). Falls back to
    /// `rootName` if that would need more than two accidentals.
    public static func degreeName(_ pc: Int, degree: Int, in key: MusicKey) -> String {
        guard let tonicLetter = letter(rootName(key.tonic, in: key)) else { return rootName(pc, in: key) }
        let l = ((tonicLetter + degree) % 7 + 7) % 7
        let natural = [0, 2, 4, 5, 7, 9, 11][l]
        let alter = ChordScale.delta(natural, Chords.mod12(pc))
        guard abs(alter) <= 2 else { return rootName(pc, in: key) }
        let letters = ["C", "D", "E", "F", "G", "A", "B"]
        return letters[l] + (alter > 0 ? String(repeating: "#", count: alter) : String(repeating: "b", count: -alter))
    }

    static func name(_ s: PitchSpeller.Spelled) -> String {
        s.stepLetter + (s.alter > 0 ? String(repeating: "#", count: s.alter) : String(repeating: "b", count: -s.alter))
    }

    /// The letter (0 = C ... 6 = B) of a spelled note name such as "Eb".
    static func letter(_ name: String) -> Int? {
        guard let c = name.first else { return nil }
        return ["C": 0, "D": 1, "E": 2, "F": 3, "G": 4, "A": 5, "B": 6][String(c).uppercased()]
    }
}

/// The scale a melody uses over a chord: the key's scale with each chord tone that is not in
/// it taking the place of the scale note with the same letter (over Eb in C major, E becomes Eb).
public struct ChordScale: Hashable, Sendable {
    /// Scale note pitch class -> the chord's version of it.
    public var alterations: [Int: Int]
    public var chordTones: Set<Int>
    public var pitchClasses: Set<Int>

    public init(chord: ChordInfo, key: MusicKey, scale: ScaleType) {
        let base = Scale(tonic: key.tonic, type: scale).pitchClasses
        chordTones = chord.pitchClasses
        var alter: [Int: Int] = [:]
        for (pc, name) in zip(chord.tones, chord.toneNames) where !base.contains(pc) {
            guard let l = ChordSpelling.letter(name) else { continue }
            let same = base.filter { s in
                !chord.pitchClasses.contains(s) && PitchSpeller.spell(midi: 60 + s, fifths: key.fifths).step == l
            }
            if let s = same.min(by: { abs(Self.delta($0, pc)) < abs(Self.delta($1, pc)) }), abs(Self.delta(s, pc)) <= 2 {
                alter[s] = pc
            }
        }
        alterations = alter
        var pcs = base.subtracting(alter.keys)
        pcs.formUnion(alter.values)
        pcs.formUnion(chord.pitchClasses)
        pitchClasses = pcs
    }

    /// The pitch moved onto the chord's version of its scale note (unchanged otherwise).
    public func fit(_ pitch: Int) -> Int {
        guard let to = alterations[Chords.mod12(pitch)] else { return pitch }
        return pitch + Self.delta(Chords.mod12(pitch), to)
    }

    /// Signed distance from one pitch class to another, -6...5.
    static func delta(_ from: Int, _ to: Int) -> Int {
        var d = Chords.mod12(to - from)
        if d > 5 { d -= 12 }
        return d
    }
}

/// Chords for the chord pad: the chords of the key (with Roman numerals) plus common
/// borrowed ones, progression presets, and laying a progression over the bars of a song.
public enum ChordPad {
    public struct PadChord: Hashable, Sendable, Identifiable {
        public var id: String { roman + "|" + symbol }
        public var roman: String
        public var symbol: String
    }

    public struct Preset: Hashable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var romans: [String]
    }

    static let majorSemis = [0, 2, 4, 5, 7, 9, 11]
    static let numerals = ["I", "II", "III", "IV", "V", "VI", "VII"]

    /// Semitones above the tonic of each degree of the key's harmony (a seven-note scale; for
    /// pentatonic and blues the major or natural minor scale of the key).
    static func degreeSemis(key: MusicKey, scale: ScaleType) -> [Int] {
        scale.intervals.count == 7 ? scale.intervals : (key.mode == .major ? ScaleType.major.intervals : ScaleType.minor.intervals)
    }

    /// The seven chords of the key, built in thirds on each degree. In natural minor the fifth
    /// degree is major (V, with the raised seventh) as in the generator.
    public static func diatonic(key: MusicKey, scale: ScaleType, sevenths: Bool = false) -> [PadChord] {
        let d = degreeSemis(key: key, scale: scale)
        let raised = key.mode == .minor && scale == .minor
        return (0..<7).map { deg in
            var tones = [d[deg], d[(deg + 2) % 7], d[(deg + 4) % 7], d[(deg + 6) % 7]].map { Chords.mod12($0 - d[deg]) }
            if raised && deg == 4 { tones[1] = 4; tones[3] = 10 }
            let quality = qualitySuffix(third: tones[1], fifth: tones[2], seventh: sevenths ? tones[3] : nil)
            return PadChord(roman: roman(semis: d[deg], degree: deg, quality: quality),
                            symbol: ChordSpelling.degreeName(key.tonic + d[deg], degree: deg, in: key) + quality)
        }
    }

    /// Common chords from outside the key that sound natural in it.
    public static func borrowed(key: MusicKey, scale: ScaleType) -> [PadChord] {
        let romans: [String]
        if scale == .blues {
            romans = ["I7", "IV7", "V7", "i7", "iv7"]
        } else if key.mode == .major {
            romans = ["V7", "II7", "III7", "bVII", "iv", "bVI"]
        } else {
            romans = ["V7", "v", "IV", "bII", "i7", "iv7"]
        }
        return romans.compactMap { r in resolve(roman: r, key: key).map { PadChord(roman: r, symbol: $0) } }
    }

    public static func presets(for mode: KeyMode) -> [Preset] {
        switch mode {
        case .major: [
            Preset(name: "Pop I–V–vi–IV", romans: ["I", "V", "vi", "IV"]),
            Preset(name: "Ballad I–vi–IV–V", romans: ["I", "vi", "IV", "V"]),
            Preset(name: "Sad pop vi–IV–I–V", romans: ["vi", "IV", "I", "V"]),
            Preset(name: "Jazz ii–V–I", romans: ["ii7", "V7", "Imaj7", "Imaj7"]),
            Preset(name: "Neo-soul IVmaj7–iii7–vi7", romans: ["IVmaj7", "iii7", "vi7", "Imaj7"]),
            Preset(name: "Rock I–bVII–IV", romans: ["I", "bVII", "IV", "I"]),
            Preset(name: "12-bar blues", romans: ["I7", "IV7", "I7", "I7", "IV7", "IV7", "I7", "I7", "V7", "IV7", "I7", "V7"]),
        ]
        case .minor: [
            Preset(name: "Epic i–bVI–bIII–bVII", romans: ["i", "bVI", "bIII", "bVII"]),
            Preset(name: "Minor i–iv–V–i", romans: ["i", "iv", "V", "i"]),
            Preset(name: "Andalusian i–bVII–bVI–V", romans: ["i", "bVII", "bVI", "V"]),
            Preset(name: "Dark i–bVI–iv–V", romans: ["i", "bVI", "iv", "V"]),
            Preset(name: "Minor ii–V i", romans: ["iiø7", "V7", "i7", "i7"]),
            Preset(name: "Minor blues", romans: ["i7", "iv7", "i7", "i7", "iv7", "iv7", "i7", "i7", "bVI7", "V7", "i7", "V7"]),
        ]
        }
    }

    /// The symbol for a Roman numeral in a key, e.g. "bVII" in C major -> "Bb", "ii7" -> "Dm7".
    /// Upper case is major, lower case minor; ° diminished, ø7 half-diminished, + augmented;
    /// "7" after upper case is a dominant 7th, after lower case a minor 7th; "maj7" a major 7th.
    public static func resolve(roman: String, key: MusicKey) -> String? {
        var s = Substring(roman)
        var accidental = 0
        while let c = s.first, c == "b" || c == "#" { accidental += c == "b" ? -1 : 1; s = s.dropFirst() }
        let letters = s.prefix { "IViv".contains($0) }
        guard !letters.isEmpty else { return nil }
        let upper = letters.uppercased()
        guard let degree = numerals.firstIndex(of: upper) else { return nil }
        let isMinor = letters.first!.isLowercase
        let rest = String(s.dropFirst(letters.count))
        let suffix: String
        switch rest {
        case "": suffix = isMinor ? "m" : ""
        case "°", "o": suffix = "dim"
        case "°7", "o7": suffix = "dim7"
        case "ø7", "ø": suffix = "m7b5"
        case "+": suffix = "aug"
        case "7": suffix = isMinor ? "m7" : "7"
        case "maj7": suffix = isMinor ? "m(maj7)" : "maj7"
        default: suffix = (isMinor ? "m" : "") + rest
        }
        let pc = Chords.mod12(key.tonic + majorSemis[degree] + accidental)
        let symbol = ChordSpelling.degreeName(pc, degree: degree, in: key) + suffix
        return ChordInfo(symbol: symbol) == nil ? nil : symbol
    }

    /// The Roman numeral of any chord symbol in a key, e.g. "Am" in C major -> "vi", "Bb" -> "bVII",
    /// "E7" -> "III7", "Dm7" -> "ii7". The degree comes from the letter the symbol is spelled with.
    /// The slash bass is left out. Nil if the symbol cannot be read.
    public static func roman(of symbol: String, key: MusicKey) -> String? {
        guard let info = ChordInfo(symbol: symbol),
              let rootLetter = ChordSpelling.letter(info.rootName),
              let tonicLetter = ChordSpelling.letter(ChordSpelling.rootName(key.tonic, in: key)) else { return nil }
        let degree = ((rootLetter - tonicLetter) % 7 + 7) % 7
        let semis = Chords.mod12(info.root - key.tonic)
        let known = ["", "m", "dim", "aug", "maj7", "7", "m7", "m(maj7)", "m7b5", "dim7"]
        if known.contains(info.suffix) { return roman(semis: semis, degree: degree, quality: info.suffix) }
        let minor = info.suffix.hasPrefix("m") && !info.suffix.hasPrefix("maj")
        let base = roman(semis: semis, degree: degree, quality: minor ? "m" : "")
        return base + (minor ? String(info.suffix.dropFirst()) : info.suffix)
    }

    /// The symbol of each bar of a chord track (the chord sounding at the start of the bar).
    public static func symbolsPerBar(_ chords: [ChordEvent], bars: Int, timeSignature ts: TimeSignature) -> [String] {
        let mt = ts.measureTicks
        return (0..<max(0, bars)).compactMap { bar in
            chords.last { $0.start <= bar * mt && bar * mt < $0.end }?.symbol
        }
    }

    static func qualitySuffix(third: Int, fifth: Int, seventh: Int?) -> String {
        switch (third, fifth, seventh) {
        case (4, 7, nil): ""
        case (3, 7, nil): "m"
        case (3, 6, nil): "dim"
        case (4, 8, nil): "aug"
        case (4, 7, 11): "maj7"
        case (4, 7, 10): "7"
        case (3, 7, 10): "m7"
        case (3, 7, 11): "m(maj7)"
        case (3, 6, 10): "m7b5"
        case (3, 6, 9): "dim7"
        case (4, 8, 11): "maj7#5"
        case (4, 8, 10): "7#5"
        default: third == 3 ? "m" : ""
        }
    }

    static func roman(semis: Int, degree: Int, quality: String) -> String {
        let diff = ChordScale.delta(majorSemis[degree], semis)
        let acc = diff < 0 ? String(repeating: "b", count: -diff) : String(repeating: "#", count: diff)
        let minor = quality.hasPrefix("m") && !quality.hasPrefix("maj") || quality.hasPrefix("dim")
        let numeral = minor ? numerals[degree].lowercased() : numerals[degree]
        let tail: String = switch quality {
        case "dim": "°"
        case "aug": "+"
        case "m", "": ""
        case "m7": "7"
        case "m7b5": "ø7"
        case "dim7": "°7"
        case "m(maj7)": "maj7"
        default: quality
        }
        return acc + numeral + tail
    }

    /// Lays a progression over a song: each symbol lasts `barsPerChord` bars and the progression
    /// repeats until the end. Repeated neighbours are merged into one longer chord.
    public static func layout(_ symbols: [String], barsPerChord: Int, bars: Int, timeSignature ts: TimeSignature) -> [ChordEvent] {
        guard !symbols.isEmpty, bars > 0 else { return [] }
        let span = max(1, barsPerChord)
        var perBar: [String] = []
        for bar in 0..<bars { perBar.append(symbols[(bar / span) % symbols.count]) }
        return mergeBars(perBar, timeSignature: ts)
    }

    static func mergeBars(_ perBar: [String], timeSignature ts: TimeSignature) -> [ChordEvent] {
        let mt = ts.measureTicks
        var events: [ChordEvent] = []
        for (bar, s) in perBar.enumerated() {
            if let last = events.last, last.symbol == s, last.end == bar * mt {
                events[events.count - 1].duration += mt
            } else {
                events.append(ChordEvent(start: bar * mt, duration: mt, symbol: s))
            }
        }
        return events
    }
}

/// A keyboard-style voicing for the chord pad: the bass (root or slash bass) low, the other
/// tones close together above it, each chord moving as little as possible from the last one.
public enum PadVoicer {
    public static let bassRange = 36...47
    public static let upperRange = 50...67

    public static func voice(_ chord: ChordInfo, previous: [Int]?) -> [Int] {
        let bassPC = chord.bass ?? chord.root
        let bass = bassRange.first { Chords.mod12($0) == bassPC } ?? 36 + bassPC
        // Upper structure: the chord tones without the bass note's duplicate when there are
        // enough others; at most four, dropping optional tones first.
        var upper = chord.tones.filter { $0 != bassPC || chord.tones.count <= 3 }
        let fifth = Chords.mod12(chord.root + 7)
        while upper.count > 4 {
            if let drop = upper.first(where: { chord.optional.contains($0) && $0 != chord.root }) {
                upper.removeAll { $0 == drop }
            } else if upper.contains(fifth) {
                upper.removeAll { $0 == fifth }
            } else if upper.count > 1, let drop = upper.first(where: { $0 == chord.root }) ?? upper.dropLast().last {
                upper.removeAll { $0 == drop }
            } else { break }
        }
        if upper.isEmpty { upper = [chord.root] }
        let previousUpper = previous.map { Array($0.dropFirst()) }
        var best: [Int] = []
        var bestCost = Int.max
        // Try every inversion in the range; pick the one nearest the previous voicing (or the
        // centre of the range for the first chord).
        for lowest in upperRange.lowerBound...(upperRange.lowerBound + 11) {
            guard upper.contains(Chords.mod12(lowest)) else { continue }
            var notes: [Int] = []
            var p = lowest
            for _ in upper {
                while !upper.contains(Chords.mod12(p)) || notes.contains(where: { Chords.mod12($0) == Chords.mod12(p) }) { p += 1 }
                notes.append(p)
                p += 1
            }
            guard let top = notes.last, top <= upperRange.upperBound + 2 else { continue }
            let cost: Int
            if let prev = previousUpper, !prev.isEmpty {
                cost = Self.distance(notes, prev) + Self.distance(prev, notes)
            } else {
                let centre = (notes.reduce(0, +)) / notes.count
                cost = abs(centre - 59) * 2
            }
            if cost < bestCost { bestCost = cost; best = notes }
        }
        return [bass] + best
    }

    /// Sum over `a` of the distance to the nearest note of `b`.
    static func distance(_ a: [Int], _ b: [Int]) -> Int {
        var total = 0
        for n in a {
            var nearest = Int.max
            for m in b { nearest = min(nearest, abs(m - n)) }
            total += nearest == Int.max ? 0 : nearest
        }
        return total
    }
}

extension Composition {
    /// The chord sounding at a tick, if any.
    public func chord(at tick: Int) -> ChordEvent? {
        chords.last { $0.start <= tick && tick < $0.end }
    }

    /// Chords in start order, trimmed to the song and to each other (no overlaps); a chord
    /// that directly follows the same chord is merged into it.
    public static func tidy(_ chords: [ChordEvent], totalTicks: Int) -> [ChordEvent] {
        let sorted = chords.filter { $0.start < totalTicks && $0.duration > 0 }.sorted { $0.start < $1.start }
        var out: [ChordEvent] = []
        for var c in sorted {
            if let last = out.last, last.start == c.start { out[out.count - 1] = c; continue }
            if let last = out.last, last.end > c.start { out[out.count - 1].duration = c.start - last.start }
            c.duration = min(c.duration, totalTicks - c.start)
            if let last = out.last, last.symbol == c.symbol, last.end == c.start {
                out[out.count - 1].duration += c.duration
                continue
            }
            out.append(c)
        }
        return out
    }
}

extension ChordProgression {
    /// The progression a chord track was laid out from, for editing it again: the fewest chords
    /// (at most 16, each 1–4 whole bars) that `ChordPad.layout` turns back into exactly these
    /// chords. Otherwise one chord per bar when the song has at most 16 bars, each with a chord
    /// on its first beat and no chord inside a bar; else nil.
    public static func reading(_ chords: [ChordEvent], bars: Int, timeSignature ts: TimeSignature) -> ChordProgression? {
        let mt = ts.measureTicks
        guard bars > 0, !chords.isEmpty, chords.allSatisfy({ $0.start % mt == 0 && $0.duration % mt == 0 }) else { return nil }
        let perBar = ChordPad.symbolsPerBar(chords, bars: bars, timeSignature: ts)
        guard perBar.count == bars else { return nil }
        let target = chords.map { [$0.symbol, String($0.start), String($0.duration)] }
        for count in lengthRange {
            for span in barsPerChordRange.reversed() where count * span <= bars {
                let symbols = (0..<count).map { perBar[$0 * span] }
                let laid = ChordPad.layout(symbols, barsPerChord: span, bars: bars, timeSignature: ts)
                if laid.map({ [$0.symbol, String($0.start), String($0.duration)] }) == target {
                    return ChordProgression(symbols: symbols, barsPerChord: span)
                }
            }
        }
        return lengthRange.contains(bars) ? ChordProgression(symbols: perBar, barsPerChord: 1) : nil
    }

    /// The progression moved to another key (each chord keeps its Roman numeral), spelled for
    /// the new key. Unreadable symbols stay unchanged.
    public func transposed(from old: MusicKey, to new: MusicKey) -> ChordProgression {
        var p = self
        p.symbols = symbols.map { ChordInfo(symbol: $0)?.transposed(from: old, to: new) ?? $0 }
        return p
    }
}
