import Foundation

public struct GenerationResult: Sendable {
    public var composition: Composition
    /// Human-readable notes about adjustments (octave folding, removed techniques, ...).
    public var warnings: [String]
}

/// On-device, rule-based melody generator. It is NOT an AI model: it uses music theory
/// rules (chord progressions per mood, motif repetition and variation, contour shaping,
/// rhythm vocabularies per style and difficulty) plus a seeded random generator.
/// The app labels its output as "Local Generator".
public struct LocalMelodyGenerator: Sendable {
    public init() {}

    public func generate(_ request: GenerationRequest) throws -> GenerationResult {
        try request.validate()
        let seed = request.seed ?? UInt64.random(in: 1...UInt64.max)
        var rng = SeededRandom(seed: seed)
        let ctx = Context(request: request)

        let sections = SectionPlanner.plan(bars: request.bars, style: request.style)
        let chords = Harmony.chordsPerBar(request: request, sections: sections, poolScale: ctx.poolScale.type)

        var notes: [NoteEvent] = []
        var motifs: [SectionKind: Phrase] = [:]
        var lastIndex = ctx.centerIndex
        for (sIdx, section) in sections.enumerated() {
            let phraseLen = ctx.phraseBars(for: section)
            var bar = section.startBar
            var phraseNo = 0
            var sectionA: Phrase?
            while bar < section.endBar {
                let len = min(phraseLen, section.endBar - bar)
                let isSectionEnd = bar + len >= section.endBar
                let isSongEnd = isSectionEnd && sIdx == sections.count - 1
                let barChords = Array(chords[bar..<(bar + len)])
                let phrase: Phrase
                // Phrase plan inside a section: A A' B A'' ... ; repeated section kinds reuse their motif.
                let role = phraseNo % 4
                if let a = sectionA ?? motifs[section.kind], len == a.bars, role != 2 {
                    // A' is often a sequence: the motif restated one or two scale steps higher or lower.
                    let shift = role == 1 && rng.chance(0.45) ? rng.pick([1, -1, 2]) : 0
                    phrase = ctx.vary(a, chords: barChords, endsSection: isSectionEnd, endsSong: isSongEnd,
                                      amount: role == 0 ? 0.15 : 0.5, shift: shift, rng: &rng)
                } else {
                    phrase = ctx.makePhrase(bars: len, chords: barChords, section: section.kind, startIndex: lastIndex,
                                            endsSection: isSectionEnd, endsSong: isSongEnd, rng: &rng)
                }
                if sectionA == nil { sectionA = phrase }
                if motifs[section.kind] == nil { motifs[section.kind] = phrase }
                let offset = bar * request.timeSignature.measureTicks
                for e in phrase.events where !e.isRest {
                    notes.append(NoteEvent(pitch: e.pitch, start: offset + e.start, duration: e.duration, velocity: 90))
                }
                if let last = phrase.events.last(where: { !$0.isRest }) { lastIndex = ctx.index(ofPitch: last.pitch) }
                bar += len
                phraseNo += 1
            }
        }

        notes.sort { $0.start < $1.start }
        ctx.applyApproachTones(&notes, chords: chords, rng: &rng)
        ctx.applyTechniques(&notes, rng: &rng)
        ctx.applyOrnaments(&notes, chords: chords, rng: &rng)
        ctx.applyVelocities(&notes, rng: &rng)

        var composition = Composition(
            title: TitleMaker.title(mood: request.mood, genre: request.genre, rng: &rng),
            genre: request.genre, mood: request.mood, style: request.style, key: request.key, scale: request.scale,
            tempo: request.tempo, timeSignature: request.timeSignature, barCount: request.bars,
            difficulty: request.difficulty, guitarType: request.guitarType, tuning: request.tuning, capo: request.capo,
            sections: sections, notes: notes,
            chords: ChordPad.mergeBars(chords.map(\.symbol), timeSignature: request.timeSignature),
            source: .localAlgorithmic(seed: seed))

        let mapper = FretboardMapper(composition: composition)
        let mapped = mapper.map(composition.notes, secondsPerTick: composition.secondsPerTick)
        composition.notes = mapped.notes
        var warnings = mapped.warnings.filter { $0.kind != .techniqueRemoved }.map(\.message)
        let report = CompositionValidator().validate(composition)
        warnings += report.warnings.map(\.message)
        if !report.errors.isEmpty {
            throw ValidationFailure(issues: report.errors)
        }
        return GenerationResult(composition: composition, warnings: warnings)
    }

    /// The chords a request will be generated over: the user's progression laid over the bars,
    /// or the progression the generator picks for the mood and style ("Auto"). The chord pad
    /// shows this before generating.
    public static func plannedChords(for request: GenerationRequest) -> [ChordEvent] {
        let bars = min(max(request.bars, GenerationRequest.barRange.lowerBound), GenerationRequest.barRange.upperBound)
        var r = request
        r.bars = bars
        let sections = SectionPlanner.plan(bars: bars, style: r.style)
        let chords = Harmony.chordsPerBar(request: r, sections: sections, poolScale: r.scale)
        return ChordPad.mergeBars(chords.map(\.symbol), timeSignature: r.timeSignature)
    }
}

// MARK: - Internals

struct PhraseEvent: Sendable {
    var start: Int      // ticks from phrase start
    var duration: Int
    var isRest: Bool
    var pitch: Int
    var strong: Bool
}

struct Phrase: Sendable {
    var bars: Int
    var events: [PhraseEvent]
}

enum SectionPlanner {
    static func plan(bars: Int, style: MelodyStyle) -> [SongSection] {
        let soloLike = style == .guitarSolo || style == .bluesLicks
        let middle: SectionKind = soloLike ? .guitarSolo : .bridge
        var spec: [(SectionKind, Int)]
        switch bars {
        case ..<8: spec = [(soloLike ? .guitarSolo : .verse, bars)]
        case 8: spec = [(.verse, 4), (soloLike ? .guitarSolo : .chorus, 4)]
        case 16: spec = [(.intro, 2), (.verse, 4), (.preChorus, 2), (.chorus, 4), (middle, 2), (.outro, 2)]
        case 32: spec = [(.intro, 4), (.verse, 8), (.preChorus, 4), (.chorus, 8), (middle, 4), (.outro, 4)]
        default:
            let edge = bars >= 12 ? 2 : 0
            var remaining = bars - edge * 2
            spec = edge > 0 ? [(.intro, edge)] : []
            let cycle: [SectionKind] = [.verse, .chorus, .verse, .chorus, middle, .chorus]
            var i = 0
            while remaining > 0 {
                let len = remaining < 8 ? remaining : 4
                spec.append((cycle[i % cycle.count], len))
                remaining -= len
                i += 1
            }
            if edge > 0 { spec.append((.outro, edge)) }
        }
        var start = 0
        return spec.map { kind, len in
            defer { start += len }
            return SongSection(kind: kind, startBar: start, barCount: len)
        }
    }
}

/// The chord of one bar as the generator uses it.
struct HarmonyBar: Sendable {
    var symbol: String
    var root: Int
    /// Pitch classes (absolute, 0-11) the melody aims for on strong beats.
    var tones: Set<Int>
    /// Only for chords the user chose: the scale fitted to the chord (Eb over C major turns E
    /// into Eb). Nil for the generator's own chords, which stay inside the key.
    var chordScale: ChordScale?
    func contains(_ pc: Int) -> Bool { tones.contains(pc) }
}

enum Harmony {
    /// The chord for each bar.
    static func chordsPerBar(request: GenerationRequest, sections: [SongSection], poolScale: ScaleType) -> [HarmonyBar] {
        let tonic = request.key.tonic
        if let prog = request.chordProgression, !prog.symbols.isEmpty {
            var cache = ChordInfo.Cache()
            let span = max(1, prog.barsPerChord)
            return (0..<request.bars).map { bar in
                let symbol = prog.symbols[(bar / span) % prog.symbols.count]
                guard let info = cache.info(symbol) else {
                    return HarmonyBar(symbol: symbol, root: tonic, tones: [tonic], chordScale: nil)
                }
                return HarmonyBar(symbol: info.symbol, root: info.root, tones: info.pitchClasses,
                                  chordScale: ChordScale(chord: info, key: request.key, scale: poolScale))
            }
        }
        let blues = request.genre == .blues || request.style == .bluesLicks
        var result: [HarmonyBar] = []
        func dominant(_ root: Int) -> HarmonyBar {
            // The melody aims for root, 5th and b7: the blues lead plays both the minor and major 3rd.
            HarmonyBar(symbol: ChordSpelling.rootName(root, in: request.key) + "7", root: root,
                       tones: [root, (root + 7) % 12, (root + 10) % 12], chordScale: nil)
        }
        if blues {
            let twelveBar = [0, 5, 0, 0, 5, 5, 0, 0, 7, 5, 0, 7]
            for bar in 0..<request.bars {
                result.append(dominant((tonic + twelveBar[bar % 12]) % 12))
            }
            if request.bars > 0 { result[request.bars - 1] = dominant(tonic) }
            return result
        }
        let diatonic: [Int] = request.scale.intervals.count == 7 ? request.scale.intervals
            : (request.key.mode == .major ? ScaleType.major.intervals : ScaleType.minor.intervals)
        // In natural minor the dominant (V) borrows the raised seventh from harmonic minor, the
        // usual Western cadence (e.g. B major -> E minor), instead of a modal minor v. Dangdut
        // always cadences on a major V7, whatever minor scale is chosen.
        let dangdut = request.genre == .dangdut
        let raisedSeventh = request.key.mode == .minor && (request.scale == .minor || dangdut)
        func triad(_ degree: Int) -> HarmonyBar {
            var chord = [diatonic[degree % 7], diatonic[(degree + 2) % 7], diatonic[(degree + 4) % 7]].reduce(into: Set<Int>()) {
                $0.insert((tonic + $1) % 12)
            }
            if raisedSeventh && degree % 7 == 4 {
                chord.remove((tonic + 10) % 12)
                chord.insert((tonic + 11) % 12)
            }
            let root = (tonic + diatonic[degree % 7]) % 12
            // Dangdut's dominant is a seventh chord (E7 in A minor): the melody may land on its b7.
            let seventh: Int? = dangdut && degree % 7 == 4 && chord.contains((root + 4) % 12) ? 10 : nil
            if seventh != nil { chord.insert((root + 10) % 12) }
            let quality = ChordPad.qualitySuffix(third: chord.contains((root + 4) % 12) ? 4 : 3,
                                                 fifth: chord.contains((root + 7) % 12) ? 7 : (chord.contains((root + 6) % 12) ? 6 : 8),
                                                 seventh: seventh)
            return HarmonyBar(symbol: ChordSpelling.degreeName(root, degree: degree % 7, in: request.key) + quality, root: root, tones: chord, chordScale: nil)
        }
        var verse: [Int]
        let mode = request.key.mode
        switch (mode, request.mood) {
        case (.major, .happy): verse = [0, 4, 5, 3]
        case (.major, .romantic): verse = [0, 5, 3, 4]
        case (.major, .peaceful): verse = [0, 3, 0, 4]
        case (.major, .energetic): verse = [0, 3, 4, 3]
        case (.major, _): verse = [0, 5, 3, 4]
        case (.minor, .sad): verse = [0, 5, 2, 6]
        case (.minor, .dark): verse = [0, 5, 6, 0]
        case (.minor, .melancholic): verse = [0, 6, 5, 6]
        case (.minor, .mysterious): verse = [0, 6, 5, 4]
        case (.minor, _): verse = [0, 5, 3, 4]
        }
        var chorus = Array(verse[1...] + verse[..<1])
        var bridge = mode == .major ? [3, 4, 5, 4] : [3, 4, 5, 6]
        if dangdut {
            // The dangdut / orkes Melayu cadence: i - iv - V7 - i (Am Dm E7 Am), the chorus opening
            // on iv, and a bridge from the sixth (F Am Dm E7 in A minor). III and vii are left
            // out: in harmonic minor they are augmented and diminished.
            verse = [0, 3, 4, 0]
            chorus = [3, 0, 4, 0]
            bridge = mode == .major ? [5, 3, 4, 4] : [5, 0, 3, 4]
        }
        // Slow, atmospheric styles change chord every two bars.
        let barsPerChord = (request.style == .ambientLead || request.genre == .ambient || request.genre == .cinematic) ? 2 : 1
        for section in sections {
            let prog: [Int]
            switch section.kind {
            case .chorus, .guitarSolo: prog = chorus
            case .bridge, .preChorus: prog = bridge
            default: prog = verse
            }
            for i in 0..<section.barCount {
                result.append(triad(prog[(i / barsPerChord) % prog.count]))
            }
        }
        if let last = sections.last, last.barCount > 0 { result[result.count - 1] = triad(0) }
        return result
    }
}

enum TitleMaker {
    static func title(mood: Mood, genre: Genre, rng: inout SeededRandom) -> String {
        let first: [Mood: [String]] = [
            .sad: ["Fading", "Empty", "Grey", "Lonely"], .dark: ["Shadow", "Iron", "Black", "Hollow"],
            .romantic: ["Velvet", "Golden", "Tender", "Rose"], .happy: ["Bright", "Sunny", "Lucky", "Open"],
            .melancholic: ["Autumn", "Distant", "Faded", "Quiet"], .emotional: ["Burning", "Silent", "Broken", "Endless"],
            .mysterious: ["Hidden", "Secret", "Midnight", "Veiled"], .energetic: ["Electric", "Wild", "Rapid", "Neon"],
            .peaceful: ["Still", "Gentle", "Morning", "Calm"]
        ]
        let second = ["Echo", "River", "Sky", "Road", "Light", "Waves", "Line", "Heart", "Signal", "Horizon", "Ashes", "Bloom", "Tide", "Fire"]
        return "\(rng.pick(first[mood] ?? ["New"])) \(rng.pick(second))"
    }
}

struct Context {
    let request: GenerationRequest
    /// The scale the user chose. Strong beats, long notes and phrase endings stay in it.
    let scale: Scale
    /// The scale the melody walks through. For a pentatonic choice this is its parent
    /// seven-note scale, so the in-between degrees can appear as short passing tones on weak
    /// beats; walking only the five pentatonic notes step by step sounds East Asian.
    let poolScale: Scale
    let pool: [Int]
    let centerIndex: Int
    let ts: TimeSignature
    let pulse: Int
    let density: Double
    /// Phrasing knobs from the chosen player influence (neutral when none is chosen).
    let profile: InfluenceProfile

    init(request: GenerationRequest) {
        self.request = request
        profile = InfluenceProfile.of(request.influence, genre: request.genre)
        scale = Scale(tonic: request.key.tonic, type: request.scale)
        let parent: ScaleType = switch request.scale {
        case .majorPentatonic: .major
        case .minorPentatonic: profile.minorParent ?? .minor
        default: request.scale
        }
        poolScale = Scale(tonic: request.key.tonic, type: parent)
        ts = request.timeSignature
        pulse = (ts.pulseTicks == 48 || ts.pulseTicks == 72) ? ts.pulseTicks : Ticks.eighth

        var lo: Int, hi: Int
        switch request.difficulty {
        case .beginner: (lo, hi) = (52, 72)
        case .intermediate: (lo, hi) = (50, 79)
        case .advanced: (lo, hi) = (47, 84)
        case .professional: (lo, hi) = (45, 88)
        }
        switch request.style {
        case .melodicRiff: lo -= 6; hi -= 9
        case .ambientLead, .emotionalLead: lo += 3
        case .guitarSolo: hi += 2
        default: break
        }
        if request.genre == .metal { lo -= 3; hi -= 3 }
        let mapper = FretboardMapper(tuning: request.tuning, capo: request.capo,
                                     maxFret: min(request.guitarType.fretCount, request.difficulty.maxFret), difficulty: request.difficulty)
        lo = max(lo, mapper.lowestPitch)
        hi = min(hi, mapper.highestPitch)
        if hi - lo < 12 { hi = min(mapper.highestPitch, lo + 12); lo = max(mapper.lowestPitch, hi - 12) }
        var notes = poolScale.notes(in: lo...hi)
        if notes.count < 5 { notes = poolScale.notes(in: mapper.lowestPitch...mapper.highestPitch) }
        if !profile.colorTones.isEmpty, let first = notes.first, let last = notes.last {
            // Colour tones (blue notes, the major third over minor, ...) join the walk as passing tones.
            let colours = Set(profile.colorTones.map { (($0 + request.key.tonic) % 12 + 12) % 12 })
            notes = (first...last).filter { notes.contains($0) || colours.contains((($0 % 12) + 12) % 12) }
        }
        pool = notes

        // Start near the tonic in the lower-middle part of the range.
        let target = lo + (hi - lo) * 2 / 5
        let tonic = request.key.tonic
        let tonics = notes.indices.filter { ((notes[$0] - tonic) % 12 + 12) % 12 == 0 }
        centerIndex = tonics.min { abs(notes[$0] - target) < abs(notes[$1] - target) } ?? notes.count / 2

        var d = 0.6 + 1.6 * request.mood.energy
        switch request.style {
        case .guitarSolo: d += 1.0
        case .bluesLicks: d += 0.5
        case .melodicRiff: d += 0.7
        case .guitarHook: d += 0.2
        case .ambientLead: d -= 0.9
        case .emotionalLead: d -= 0.3
        case .mainMelody: break
        }
        switch request.difficulty {
        case .beginner: d -= 0.6
        case .intermediate: break
        case .advanced: d += 0.3
        case .professional: d += 0.6
        }
        d += Double(110 - request.tempo) / 120.0
        d += profile.densityShift
        density = min(4.0, max(0.5, d))
    }

    func phraseBars(for section: SongSection) -> Int {
        switch request.style {
        case .guitarHook, .melodicRiff: 1
        case .ambientLead: min(4, section.barCount)
        default: 2
        }
    }

    func index(ofPitch p: Int) -> Int {
        pool.indices.min { abs(pool[$0] - p) < abs(pool[$1] - p) } ?? centerIndex
    }

    var hasPassingTones: Bool { poolScale.type != scale.type || !profile.colorTones.isEmpty }

    /// Whether a pool note belongs to the chosen scale (always true for seven-note scales).
    func isCore(_ idx: Int) -> Bool { scale.contains(pool[idx]) }

    /// Moves a passing-tone index to the neighbouring scale note, preferring `dir`.
    func settle(_ index: Int, dir: Int) -> Int {
        let idx = min(pool.count - 1, max(0, index))
        if isCore(idx) { return idx }
        for c in [idx + dir, idx - dir] where pool.indices.contains(c) && isCore(c) { return c }
        return nearest(pool.indices.filter(isCore), to: idx)
    }

    /// Adjusts a pool pitch to the bar's chord when the chord borrows a note from outside the
    /// scale: over a dominant with a raised seventh, the flat seventh becomes the leading tone
    /// and the flat sixth (which would make an augmented second with it) drops to the fifth.
    func fit(_ pitch: Int, chord: HarmonyBar) -> Int {
        let tonic = request.key.tonic
        let leading = (tonic + 11) % 12
        if chord.contains(leading), !poolScale.contains(leading) {
            switch (((pitch - tonic) % 12) + 12) % 12 {
            case 10: return pitch + 1
            case 8: return pitch - 1
            default: break
            }
        }
        // A chord the user chose may borrow notes from outside the key: use its version of the scale note.
        return chord.chordScale?.fit(pitch) ?? pitch
    }

    // MARK: Rhythm

    struct Cell {
        var durations: [Int] // negative = rest
        var minDifficulty: Difficulty = .beginner
        var styles: Set<MelodyStyle>? = nil
        var genres: Set<Genre>? = nil
        var span: Int { durations.reduce(0) { $0 + abs($1) } }
        var density: Double { Double(durations.filter { $0 > 0 }.count) }
    }

    func cells() -> [Cell] {
        switch pulse {
        case 72:
            return [Cell(durations: [72]), Cell(durations: [48, 24]), Cell(durations: [24, 48]), Cell(durations: [24, 24, 24]),
                    Cell(durations: [-24, 24, 24]), Cell(durations: [36, 12, 24], minDifficulty: .intermediate),
                    Cell(durations: [12, 12, 24, 24], minDifficulty: .intermediate), Cell(durations: [24, 12, 12, 24], minDifficulty: .intermediate),
                    Cell(durations: [12, 12, 12, 12, 24], minDifficulty: .advanced)]
        case 48:
            return [Cell(durations: [48]), Cell(durations: [24, 24]), Cell(durations: [-24, 24]),
                    Cell(durations: [36, 12], minDifficulty: .intermediate), Cell(durations: [12, 12, 24], minDifficulty: .intermediate),
                    Cell(durations: [24, 12, 12], minDifficulty: .intermediate), Cell(durations: [12, 12, 12, 12], minDifficulty: .intermediate),
                    Cell(durations: [16, 16, 16], minDifficulty: .advanced, genres: [.jazz, .blues]),
                    Cell(durations: [6, 6, 12, 24], minDifficulty: .professional, styles: [.guitarSolo])]
        default:
            return [Cell(durations: [24]), Cell(durations: [12, 12]), Cell(durations: [-12, 12]),
                    Cell(durations: [6, 6, 12], minDifficulty: .advanced)]
        }
    }

    /// Rhythm for a phrase of `bars` bars: returns (start, duration, isRest, strong).
    func makeRhythm(bars: Int, rng: inout SeededRandom) -> [(Int, Int, Bool, Bool)] {
        let pulsesPerBar = max(1, ts.measureTicks / pulse)
        let extras = pulse == Ticks.quarter ? profile.extraCells : []
        let candidates = cells().map { ($0, 1.0) } + extras.map { ($0.cell, $0.weight) }
        let available = candidates.filter { c, _ in
            c.minDifficulty <= request.difficulty
                && (c.styles == nil || c.styles!.contains(request.style))
                && (c.genres == nil || c.genres!.contains(request.genre))
                && !(request.difficulty == .beginner && request.tempo > 120 && c.durations.contains { abs($0) < 24 })
        }
        var out: [(Int, Int, Bool, Bool)] = []
        var t = 0
        let total = bars * ts.measureTicks
        for b in 0..<bars {
            let isLast = b == bars - 1
            let endPulses = isLast ? (pulsesPerBar >= 4 ? 2 : 1) : 0
            var p = 0
            while p < pulsesPerBar - endPulses {
                let strong = p == 0 || (pulsesPerBar >= 4 && p == pulsesPerBar / 2)
                // Long notes spanning two pulses.
                if p + 1 < pulsesPerBar - endPulses && p % 2 == 0 && rng.chance(max(0.04, 0.35 - density * 0.1)) {
                    if rng.chance(0.5) { out.append((t, pulse * 2, false, strong)) } else {
                        out.append((t, pulse + pulse / 2, false, strong)); out.append((t + pulse + pulse / 2, pulse / 2, false, false))
                    }
                    t += pulse * 2; p += 2; continue
                }
                let cell = rng.weighted(available.map { c, extra -> (Cell, Double) in
                    var w = exp(-abs(c.density - density) * 1.6) * extra
                    if c.durations.first ?? 0 < 0 { w *= (request.style == .guitarHook ? 1.6 : 0.6) * (strong ? 0.4 : 1) * profile.space }
                    if request.style == .melodicRiff && c.durations == [12, 12, 24] { w *= 2 }
                    if c.durations.count >= 4 && c.durations.allSatisfy({ $0 > 0 && $0 <= Ticks.sixteenth }) { w *= profile.fastBoost }
                    return (c, w)
                })
                var ct = t
                for (i, d) in cell.durations.enumerated() {
                    out.append((ct, abs(d), d < 0, strong && i == 0))
                    ct += abs(d)
                }
                t += pulse; p += 1
            }
            if endPulses > 0 {
                let len = endPulses * pulse
                let breathe = rng.chance(min(0.8, (request.style == .ambientLead ? 0.2 : 0.35) * profile.space)) && endPulses >= 2
                if breathe {
                    out.append((t, len - pulse, false, true)); out.append((t + len - pulse, pulse, true, false))
                } else {
                    out.append((t, len, false, true))
                }
                t += len
            }
        }
        precondition(t == total, "rhythm must fill the phrase")
        return out
    }

    // MARK: Pitch

    func chordIndices(_ chord: Set<Int>) -> [Int] {
        let tones = pool.indices.filter { chord.contains(((pool[$0] % 12) + 12) % 12) }
        let core = tones.filter(isCore)
        if !core.isEmpty { return core }
        if !tones.isEmpty { return tones }
        let all = pool.indices.filter(isCore)
        return all.isEmpty ? Array(pool.indices) : all
    }

    /// Pool notes that are tones of the bar's chord (after fitting the scale to the chord).
    func chordIndices(_ bar: HarmonyBar) -> [Int] {
        guard let cs = bar.chordScale else { return chordIndices(bar.tones) }
        let tones = pool.indices.filter { bar.tones.contains(Chords.mod12(cs.fit(pool[$0]))) }
        let core = tones.filter(isCore)
        if !core.isEmpty { return core }
        if !tones.isEmpty { return tones }
        return chordIndices(bar.tones)
    }

    /// Where a phrase that ends a section lands: the tonic, or (over a chord the user chose that
    /// does not contain the tonic) the chord's root.
    func endTargets(_ bar: HarmonyBar) -> [Int] {
        guard bar.chordScale != nil, !bar.tones.contains(request.key.tonic) else { return chordIndices([request.key.tonic]) }
        let roots = chordIndices(bar).filter { Chords.mod12(fit(pool[$0], chord: bar)) == bar.root }
        return roots.isEmpty ? chordIndices(bar) : roots
    }

    func nearest(_ candidates: [Int], to idx: Int) -> Int {
        candidates.min { abs($0 - idx) < abs($1 - idx) } ?? idx
    }

    func makePhrase(bars: Int, chords: [HarmonyBar], section: SectionKind, startIndex: Int,
                    endsSection: Bool, endsSong: Bool, rng: inout SeededRandom) -> Phrase {
        let rhythm = makeRhythm(bars: bars, rng: &rng)
        let noteCount = rhythm.filter { !$0.2 }.count
        var idx = startIndex
        // Section-dependent register: choruses and solos climb higher.
        let lift: Int
        switch section {
        case .chorus: lift = 3
        case .guitarSolo: lift = 4
        case .bridge, .preChorus: lift = 2
        case .intro, .outro: lift = 0
        case .verse: lift = 1
        }
        let lifted = lift + profile.liftShift
        let amplitude = Double(request.style == .melodicRiff ? 2 : (request.style == .guitarSolo ? 6 : 4)) + profile.amplitudeShift
        let leapiness: Double = {
            switch request.difficulty {
            case .beginner: 0.05
            case .intermediate: 0.12
            case .advanced: 0.2
            case .professional: 0.28
            }
        }() + (request.style == .guitarSolo ? 0.1 : 0) + profile.leapShift
        let repeatProb = request.style == .melodicRiff || request.style == .guitarHook ? 0.3 : 0.12
        let pedal = nearest(chordIndices([request.key.tonic]), to: max(0, centerIndex - 4))

        var events: [PhraseEvent] = []
        var k = 0
        var resolveDir: Int? = nil // set after a passing tone: continue by step in that direction
        // Run shaping (influences with a run pattern): consecutive sixteenths or faster follow the pattern.
        var runStep = 0, runSign = 1, previousDuration = Int.max
        for (start, dur, isRest, strong) in rhythm {
            if isRest {
                events.append(PhraseEvent(start: start, duration: dur, isRest: true, pitch: 0, strong: strong))
                previousDuration = Int.max
                continue
            }
            defer { previousDuration = dur }
            let bar = min(chords.count - 1, start / ts.measureTicks)
            let chord = chordIndices(chords[bar])
            let progress = noteCount > 1 ? Double(k) / Double(noteCount - 1) : 0
            let desired = Double(centerIndex + lifted) + amplitude * sin(Double.pi * progress)
            let dir = Double(idx) < desired ? 1 : -1
            let isLastNote = k == noteCount - 1
            let prevIdx = idx
            let runPattern = profile.runPattern.flatMap { k > 0 && dur <= Ticks.sixteenth ? $0 : nil }
            if runPattern != nil && previousDuration > Ticks.sixteenth {
                runStep = 0
                runSign = rng.chance(profile.runDownBias) ? -1 : Int(dir)
            }

            if let r = resolveDir, !isLastNote {
                idx = settle(idx + r, dir: r)
            } else if isLastNote {
                // Resolve to the tonic at section/song ends, otherwise to a chord tone; prefer moving.
                let targets = (endsSong || (endsSection && rng.chance(0.6))) ? endTargets(chords[bar]) : chord
                let moving = targets.filter { $0 != idx && abs($0 - idx) <= 4 }
                idx = moving.isEmpty ? nearest(targets, to: idx) : nearest(moving, to: idx + Int(dir))
            } else if let pattern = runPattern {
                var next = idx + pattern[runStep % pattern.count] * runSign
                if !pool.indices.contains(next) {
                    runSign = -runSign
                    next = idx + pattern[runStep % pattern.count] * runSign
                }
                // Runs stay inside the chosen scale (no passing tones mid-run).
                idx = settle(next, dir: next >= idx ? 1 : -1)
                runStep += 1
            } else if request.style == .melodicRiff && !strong && rng.chance(0.4) {
                idx = pedal
            } else if strong && rng.chance(0.75) {
                // Chord tone on strong beats, moving with the contour; repeats only for hooks/riffs.
                let near = chord.filter { abs($0 - idx) <= 3 && ($0 != idx || rng.chance(repeatProb)) }
                if near.isEmpty {
                    idx = nearest(chord, to: idx + Int(dir))
                } else {
                    idx = rng.weighted(near.map { c in
                        let towards = (c - idx) * Int(dir) > 0
                        return (c, (towards ? 2.2 : 1.0) / (1 + Double(abs(c - idx)) * 0.4))
                    })
                }
            } else {
                let move: Int = rng.weighted([
                    (0, repeatProb),
                    (1, 0.55),
                    (2, 0.15 + leapiness * 0.5),
                    (3, leapiness),
                    (4, leapiness * 0.5)
                ])
                let sign = rng.chance(0.68) ? Int(dir) : -Int(dir)
                idx += move * sign
            }
            idx = min(pool.count - 1, max(0, idx))
            resolveDir = nil
            if !isCore(idx) {
                // A note outside the chosen scale only as a short, stepwise passing tone on a weak beat.
                let passing = k > 0 && !strong && !isLastNote && dur <= Ticks.quarter && abs(idx - prevIdx) == 1
                if passing { resolveDir = idx - prevIdx } else { idx = settle(idx, dir: Int(dir)) }
            }
            events.append(PhraseEvent(start: start, duration: dur, isRest: false, pitch: fit(pool[idx], chord: chords[bar]), strong: strong))
            k += 1
        }
        return Phrase(bars: bars, events: events)
    }

    /// Repeats a phrase with variation: keeps the rhythm, re-targets strong beats to the new chords
    /// and regenerates a portion of the ending.
    func vary(_ base: Phrase, chords: [HarmonyBar], endsSection: Bool, endsSong: Bool, amount: Double, shift: Int = 0,
              rng: inout SeededRandom) -> Phrase {
        var p = base
        let noteIdx = p.events.indices.filter { !p.events[$0].isRest }
        let tailStart = Int(Double(noteIdx.count) * (1 - amount))
        var prevIdx: Int? = nil
        for (n, i) in noteIdx.enumerated() {
            let bar = min(chords.count - 1, p.events[i].start / ts.measureTicks)
            let chord = chordIndices(chords[bar])
            var idx = index(ofPitch: p.events[i].pitch) + shift
            if n >= tailStart && n < noteIdx.count - 1 && !p.events[i].strong {
                idx += rng.pick([-2, -1, 1, 1, 2])
            }
            if p.events[i].strong && !chord.contains(idx) {
                let c = nearest(chord, to: idx)
                if abs(c - idx) <= 2 { idx = c }
            }
            if n == noteIdx.count - 1 {
                idx = endsSong || endsSection ? nearest(endTargets(chords[bar]), to: idx) : nearest(chord, to: idx)
            }
            idx = min(pool.count - 1, max(0, idx))
            if !isCore(idx) {
                let last = prevIdx ?? idx
                let passing = !p.events[i].strong && n < noteIdx.count - 1 && p.events[i].duration <= Ticks.quarter && abs(idx - last) == 1
                if !passing { idx = settle(idx, dir: idx >= last ? 1 : -1) }
            }
            prevIdx = idx
            p.events[i].pitch = fit(pool[idx], chord: chords[bar])
        }
        return p
    }

    // MARK: Techniques & dynamics

    /// Chromatic approach: a short off-beat note a whole step or minor third below a chord tone on
    /// the next beat becomes the semitone below it (a common pop/rock/jazz/blues lead device).
    func applyApproachTones(_ notes: inout [NoteEvent], chords: [HarmonyBar], rng: inout SeededRandom) {
        guard request.difficulty != .beginner, notes.count > 1, !chords.isEmpty else { return }
        if profile.enclosure > 0 { applyEnclosures(&notes, chords: chords, rng: &rng) }
        let genreP: Double = switch request.genre {
        case .jazz, .blues: 0.3
        case .pop, .rock, .alternativeRock, .indie, .metal: 0.1
        default: 0.05
        }
        let p = profile.approach ?? genreP
        for i in 1..<notes.count {
            let prev = notes[i - 1], cur = notes[i]
            guard cur.start % ts.pulseTicks == 0, prev.start % ts.pulseTicks != 0, prev.end == cur.start,
                  prev.duration <= Ticks.eighth, (2...3).contains(cur.pitch - prev.pitch) else { continue }
            let chord = chords[min(chords.count - 1, cur.start / ts.measureTicks)]
            guard chord.contains(((cur.pitch % 12) + 12) % 12), rng.chance(p) else { continue }
            if i >= 2 && notes[i - 2].pitch == cur.pitch - 1 { continue }
            // Over a chord the user chose, the approach note must not bring back a note that chord changes.
            let under = chords[min(chords.count - 1, prev.start / ts.measureTicks)]
            if under.chordScale?.alterations[Chords.mod12(cur.pitch - 1)] != nil { continue }
            notes[i - 1].pitch = cur.pitch - 1
        }
    }

    /// Enclosure: two short off-beat notes before a chord tone on the beat become the scale note
    /// above the target and then the semitone below it (a jazz / gospel / neo-soul device).
    func applyEnclosures(_ notes: inout [NoteEvent], chords: [HarmonyBar], rng: inout SeededRandom) {
        guard notes.count > 2 else { return }
        for i in 2..<notes.count {
            let a = notes[i - 2], b = notes[i - 1], cur = notes[i]
            guard cur.start % ts.pulseTicks == 0, b.start % ts.pulseTicks != 0, a.end == b.start, b.end == cur.start,
                  a.duration <= Ticks.eighth, b.duration <= Ticks.eighth, a.technique == .normal, b.technique == .normal else { continue }
            let chord = chords[min(chords.count - 1, cur.start / ts.measureTicks)]
            guard chord.contains(((cur.pitch % 12) + 12) % 12), rng.chance(profile.enclosure) else { continue }
            let under = chords[min(chords.count - 1, a.start / ts.measureTicks)]
            guard let above = [cur.pitch + 1, cur.pitch + 2].first(where: {
                scale.contains($0) && chord.chordScale?.alterations[Chords.mod12($0)] == nil
                    && under.chordScale?.alterations[Chords.mod12($0)] == nil
            }) else { continue }
            if under.chordScale?.alterations[Chords.mod12(cur.pitch - 1)] != nil { continue }
            notes[i - 2].pitch = above
            notes[i - 1].pitch = cur.pitch - 1
        }
    }

    func applyTechniques(_ notes: inout [NoteEvent], rng: inout SeededRandom) {
        let electric = [.cleanElectric, .overdriveElectric, .distortionElectric].contains(request.guitarType)
        let leadStyle = [.guitarSolo, .bluesLicks, .emotionalLead].contains(request.style)
        let diffScale: Double = {
            switch request.difficulty {
            case .beginner: 0.25
            case .intermediate: 0.7
            case .advanced: 1.0
            case .professional: 1.2
            }
        }()
        let legatoP = min(0.9, (leadStyle ? 0.35 : 0.15) * diffScale * profile.legato)
        let slideP = min(0.9, (leadStyle ? 0.22 : 0.1) * diffScale * profile.slide)
        let bendP: Double = request.guitarType == .classicalNylon || request.difficulty == .beginner ? 0
            : min(0.9, (electric ? (leadStyle || [.rock, .blues, .metal, .alternativeRock].contains(request.genre) ? 0.3 : 0.12) : 0.08) * diffScale * profile.bend)
        let vibratoP = min(0.95, (electric ? 0.6 : 0.35) * (request.difficulty == .beginner ? 0.4 : 1) * profile.vibrato)
        let pmP = (request.style == .melodicRiff || request.genre == .metal) ? 0.75 : (request.genre == .rock ? 0.2 : 0)
        let bendAmounts: [Double] = electric ? (profile.bendAmounts ?? [2, 2, 1]).filter { $0 <= request.guitarType.maxBend } : [1]

        for i in notes.indices {
            let n = notes[i]
            let prev = i > 0 ? notes[i - 1] : nil
            let contiguous = prev.map { n.start - $0.end <= 0 } ?? false
            let interval = prev.map { n.pitch - $0.pitch } ?? 0

            if contiguous, n.duration <= Ticks.eighth, (1...3).contains(interval), rng.chance(legatoP) {
                notes[i].technique = .hammerOn
            } else if contiguous, n.duration <= Ticks.eighth, (-3 ... -1).contains(interval), rng.chance(legatoP) {
                notes[i].technique = .pullOff
            } else if contiguous, (2...5).contains(abs(interval)), rng.chance(slideP) {
                notes[i].technique = .slide
            } else if n.duration >= Ticks.eighth, rng.chance(bendP) {
                // Keep the sounding pitch; fret lower and bend up to it.
                for amount in bendAmounts {
                    let fretted = n.pitch - Int(amount)
                    if scale.contains(fretted) || request.scale == .blues {
                        notes[i].pitch = fretted
                        notes[i].technique = .bend
                        notes[i].bendSemitones = amount
                        break
                    }
                }
            } else if n.duration >= Ticks.quarter, rng.chance(vibratoP) {
                notes[i].technique = .vibrato
            } else if n.pitch < 55, n.duration <= Ticks.eighth, rng.chance(pmP) {
                notes[i].technique = .palmMute
            }
        }
    }

    /// Cengkok-style mordent (dangdut): a held note on the beat becomes the note, a quick scale
    /// neighbour and the note again (sixteenth, sixteenth, the rest of its length), played as a
    /// hammer-on and pull-off on one string. Only genres whose profile asks for it.
    func applyOrnaments(_ notes: inout [NoteEvent], chords: [HarmonyBar], rng: inout SeededRandom) {
        let p = profile.mordent * (request.difficulty == .beginner ? 0 : request.difficulty == .intermediate ? 0.6
            : request.difficulty == .advanced ? 1 : 1.2)
        guard p > 0, !chords.isEmpty else { return }
        var out: [NoteEvent] = []
        out.reserveCapacity(notes.count + 8)
        for (i, n) in notes.enumerated() {
            let next = i + 1 < notes.count ? notes[i + 1] : nil
            guard n.duration >= Ticks.quarter, n.start % ts.pulseTicks == 0, n.bendSemitones == nil,
                  n.technique == .normal || n.technique == .vibrato, next.map({ $0.start >= n.end }) ?? true,
                  rng.chance(p) else { out.append(n); continue }
            let chord = chords[min(chords.count - 1, n.start / ts.measureTicks)]
            let idx = index(ofPitch: n.pitch)
            let up = rng.chance(0.7)
            let candidates = (up ? [idx + 1, idx - 1] : [idx - 1, idx + 1]).filter { pool.indices.contains($0) && isCore($0) }
            guard let neighbour = candidates.map({ fit(pool[$0], chord: chord) }).first(where: {
                $0 != n.pitch && abs($0 - n.pitch) <= 3 && chord.chordScale?.alterations[Chords.mod12($0)] == nil
            }) else { out.append(n); continue }
            let first = NoteEvent(pitch: n.pitch, start: n.start, duration: Ticks.sixteenth, velocity: n.velocity)
            var turn = NoteEvent(pitch: neighbour, start: n.start + Ticks.sixteenth, duration: Ticks.sixteenth, velocity: n.velocity)
            turn.technique = neighbour > n.pitch ? .hammerOn : .pullOff
            var back = NoteEvent(pitch: n.pitch, start: n.start + 2 * Ticks.sixteenth, duration: n.duration - 2 * Ticks.sixteenth,
                                 velocity: n.velocity)
            back.technique = neighbour > n.pitch ? .pullOff : .hammerOn
            out += [first, turn, back]
        }
        notes = out
    }

    func applyVelocities(_ notes: inout [NoteEvent], rng: inout SeededRandom) {
        let base = 62.0 + 36.0 * request.mood.energy
        for i in notes.indices {
            let posInBar = notes[i].start % ts.measureTicks
            var v = base
            if posInBar == 0 { v += 10 } else if posInBar % ts.pulseTicks == 0 { v += 4 } else { v -= 6 }
            if notes[i].technique == .hammerOn || notes[i].technique == .pullOff { v -= 10 }
            if notes[i].technique == .palmMute { v -= 4 }
            v += Double(Int.random(in: -5...5, using: &rng))
            notes[i].velocity = Int(min(127, max(30, v)))
        }
    }
}
