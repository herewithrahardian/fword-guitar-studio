import Foundation

/// Visual note value.
public enum NoteValue: Int, Sendable, Comparable {
    case whole = 192, half = 96, quarter = 48, eighth = 24, sixteenth = 12, thirtySecond = 6
    public static func < (a: NoteValue, b: NoteValue) -> Bool { a.rawValue < b.rawValue }
    /// Number of flags / beams.
    public var flagCount: Int {
        switch self {
        case .whole, .half, .quarter: 0
        case .eighth: 1
        case .sixteenth: 2
        case .thirtySecond: 3
        }
    }
    public var hasStem: Bool { self != .whole }
    public var isFilled: Bool { self <= .quarter }
}

public enum Accidental: Sendable, Hashable {
    case sharp, flat, natural, doubleSharp, doubleFlat
}

/// One drawable glyph group (a note or rest piece) in a measure.
public struct LayoutItem: Sendable, Identifiable, Hashable {
    public var id: Int
    public var noteID: UUID?          // nil for rests
    public var start: Int              // absolute tick
    public var duration: Int           // ticks covered by this piece
    public var value: NoteValue
    public var dots: Int
    public var isTriplet: Bool
    public var tiedToNext: Bool
    public var isTieContinuation: Bool
    public var x: Double = 0           // within the system
    // Standard notation (written pitch, one octave above sounding as is usual for guitar).
    public var staffStep: Int = 0      // diatonic steps above the bottom staff line (E4 written = 0)
    public var accidental: Accidental?
    public var stemUp: Bool = true
    public var beamGroup: Int?
    public var tripletGroup: Int?
    // TAB.
    public var string: Int = 0
    public var fret: Int = 0
    public var technique: Technique = .normal
    public var bendSemitones: Double?
    public var isRest: Bool { noteID == nil }
}

public struct LayoutMeasure: Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var startTick: Int
    public var endTick: Int
    public var x: Double = 0
    public var width: Double = 0
    public var showHeader: Bool = false
    public var showTimeSignature: Bool = false
    public var headerWidth: Double = 0
    public var items: [LayoutItem]
    public var sectionLabel: String?
}

/// A chord symbol placed above the staff.
public struct LayoutChord: Sendable, Identifiable, Hashable {
    public var id: UUID
    public var symbol: String
    public var start: Int
    /// Left edge of the symbol within the system.
    public var x: Double
}

public struct LayoutSystem: Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var measures: [LayoutMeasure]
    public var width: Double
    /// Chord symbols that start in this system.
    public var chords: [LayoutChord] = []
    public var startTick: Int { measures.first?.startTick ?? 0 }
    public var endTick: Int { measures.last?.endTick ?? 0 }

    /// Horizontal playhead position for a tick inside this system.
    public func x(forTick tick: Int) -> Double {
        guard let m = measures.first(where: { tick >= $0.startTick && tick < $0.endTick }) ?? measures.last else { return 0 }
        let content0 = m.x + m.headerWidth + NotationLayout.measurePadding
        let anchors = m.items.map { ($0.start, $0.x) }
        if let after = anchors.firstIndex(where: { $0.0 > tick }) {
            let (t1, x1) = after > 0 ? anchors[after - 1] : (m.startTick, content0)
            let (t2, x2) = anchors[after]
            return x1 + (x2 - x1) * Double(tick - t1) / Double(max(1, t2 - t1))
        }
        let (t1, x1) = anchors.last ?? (m.startTick, content0)
        let endX = m.x + m.width - 4
        return x1 + (endX - x1) * Double(tick - t1) / Double(max(1, m.endTick - t1))
    }

    /// The inverse of `x(forTick:)`: the tick under a horizontal position, for placing the edit
    /// cursor where the user taps. Snapped to `grid` ticks from the start of the bar.
    public func tick(forX x: Double, grid: Int = Ticks.sixteenth) -> Int {
        guard let m = measures.first(where: { x < $0.x + $0.width }) ?? measures.last else { return 0 }
        let content0 = m.x + m.headerWidth + NotationLayout.measurePadding
        var anchors: [(Int, Double)] = [(m.startTick, content0)]
        for it in m.items where it.x > (anchors.last?.1 ?? 0) && it.start >= (anchors.last?.0 ?? 0) { anchors.append((it.start, it.x)) }
        anchors.append((m.endTick, max(m.x + m.width - 4, (anchors.last?.1 ?? 0) + 1)))
        var raw = Double(m.startTick)
        if x > content0 {
            raw = Double(m.endTick)
            for k in 1..<anchors.count where x <= anchors[k].1 {
                let (t1, x1) = anchors[k - 1], (t2, x2) = anchors[k]
                raw = Double(t1) + Double(t2 - t1) * (x - x1) / max(1, x2 - x1)
                break
            }
        }
        let g = max(CompositionValidator.gridTicks, grid)
        let snapped = m.startTick + Int(((raw - Double(m.startTick)) / Double(g)).rounded(.down)) * g
        return min(max(snapped, m.startTick), m.endTick - CompositionValidator.gridTicks)
    }
}

/// Computes the layout of standard notation + TAB from a Composition.
/// Pure data: the app draws it with SwiftUI Canvas and uses the same frames for hit testing.
public struct NotationLayout: Sendable {
    public static let measurePadding: Double = 10
    public var systems: [LayoutSystem]
    public var fifths: Int

    public init(composition c: Composition, availableWidth: Double, scale: Double = 1.0) {
        fifths = c.key.fifths
        var measures = Self.buildMeasures(c)
        // Widths.
        for i in measures.indices {
            measures[i].width = Self.contentWidth(measures[i]) * scale
            // Room for the chord symbols that start in the measure.
            let labels = c.chords.filter { $0.start >= measures[i].startTick && $0.start < measures[i].endTick }
                .reduce(Self.measurePadding * 2) { $0 + Self.chordWidth($1.symbol) + 6 }
            if labels > Self.measurePadding * 2 { measures[i].width = max(measures[i].width, labels * scale) }
        }
        let headerBase = (28.0 + Double(abs(fifths)) * 8.0) * scale
        let timeSigWidth = 20.0 * scale
        // Break into systems greedily.
        var systems: [LayoutSystem] = []
        var current: [LayoutMeasure] = []
        var used = 0.0
        func headerWidth(isFirstSystem: Bool) -> Double { headerBase + (isFirstSystem ? timeSigWidth : 0) }
        for var m in measures {
            let hw = current.isEmpty ? headerWidth(isFirstSystem: systems.isEmpty) : 0
            if !current.isEmpty && used + m.width > availableWidth {
                systems.append(LayoutSystem(index: systems.count, measures: current, width: availableWidth))
                current = []
                used = 0
            }
            if current.isEmpty {
                m.showHeader = true
                m.showTimeSignature = systems.isEmpty
                m.headerWidth = current.isEmpty ? headerWidth(isFirstSystem: systems.isEmpty) : hw
                m.width += m.headerWidth
            }
            current.append(m)
            used += m.width
        }
        if !current.isEmpty { systems.append(LayoutSystem(index: systems.count, measures: current, width: availableWidth)) }

        // Justify each system and place items.
        for s in systems.indices {
            let total = systems[s].measures.reduce(0) { $0 + $1.width }
            let isLast = s == systems.count - 1
            let stretch = (isLast && total < availableWidth * 0.6) ? 1.0 : max(1.0, availableWidth / max(1, total))
            var x = 0.0
            for mi in systems[s].measures.indices {
                var m = systems[s].measures[mi]
                let content = (m.width - m.headerWidth) * stretch
                m.x = x
                m.width = m.headerWidth + content
                Self.placeItems(&m, contentWidth: content)
                systems[s].measures[mi] = m
                x += m.width
            }
            systems[s].width = isLast && stretch == 1.0 ? x : availableWidth
            // Chord symbols over the beat they start on; a symbol that would run into the one
            // before it moves right just enough to stay readable.
            var minX = -Double.infinity
            for ch in c.chords where ch.start >= systems[s].startTick && ch.start < systems[s].endTick {
                let x = max(systems[s].x(forTick: ch.start) - 5 * scale, minX)
                systems[s].chords.append(LayoutChord(id: ch.id, symbol: ch.symbol, start: ch.start, x: x))
                minX = x + Self.chordWidth(ch.symbol) * scale + 4 * scale
            }
        }
        self.systems = systems
    }

    /// Approximate width of a chord symbol at 13 pt (for spacing labels).
    public static func chordWidth(_ symbol: String) -> Double { Double(symbol.count) * 7.6 + 2 }

    // MARK: Building measures

    static func buildMeasures(_ c: Composition) -> [LayoutMeasure] {
        let mt = c.timeSignature.measureTicks
        let notes = c.notes.sorted { $0.start < $1.start }
        var nextID = 0
        var beamID = 0
        var tripletID = 0
        var measures: [LayoutMeasure] = []
        for bar in 0..<c.barCount {
            let ms = bar * mt
            let me = ms + mt
            // Segments: (start, end, note?)
            var segments: [(Int, Int, NoteEvent?, Bool, Bool)] = [] // start, end, note, tiedFromPrevMeasure, continuesNextMeasure
            var cursor = ms
            for n in notes where n.end > ms && n.start < me {
                let s = max(n.start, ms)
                let e = min(n.end, me)
                if s > cursor { segments.append((cursor, s, nil, false, false)) }
                segments.append((s, e, n, n.start < ms, n.end > me))
                cursor = e
            }
            if cursor < me { segments.append((cursor, me, nil, false, false)) }

            var items: [LayoutItem] = []
            for (s, e, note, fromPrev, toNext) in segments {
                if note == nil && s == ms && e == me {
                    // Whole-measure rest.
                    var it = LayoutItem(id: nextID, noteID: nil, start: s, duration: e - s, value: .whole, dots: 0,
                                        isTriplet: false, tiedToNext: false, isTieContinuation: false)
                    it.staffStep = 6
                    items.append(it)
                    nextID += 1
                    continue
                }
                let pieces = decompose(start: s - ms, length: e - s, ts: c.timeSignature)
                for (k, p) in pieces.enumerated() {
                    var it = LayoutItem(id: nextID, noteID: note?.id, start: ms + p.start, duration: p.length, value: p.value,
                                        dots: p.dots, isTriplet: p.triplet,
                                        tiedToNext: note != nil && (k < pieces.count - 1 || toNext),
                                        isTieContinuation: note != nil && (k > 0 || fromPrev))
                    nextID += 1
                    if let n = note {
                        it.string = n.position?.string ?? 0
                        it.fret = n.position?.fret ?? 0
                        it.technique = n.technique
                        it.bendSemitones = n.bendSemitones
                    } else {
                        it.staffStep = 4
                    }
                    items.append(it)
                }
            }
            applyPitchSpelling(&items, notes: notes, fifths: c.key.fifths)
            applyBeams(&items, ts: c.timeSignature, measureStart: ms, beamID: &beamID, tripletID: &tripletID)
            let label = c.sections.first(where: { $0.startBar == bar })?.kind.displayName
            measures.append(LayoutMeasure(index: bar, startTick: ms, endTick: me, items: items, sectionLabel: label))
        }
        return measures
    }

    struct Piece { var start: Int; var length: Int; var value: NoteValue; var dots: Int; var triplet: Bool }

    /// Splits a duration at a position in the measure into notatable values.
    static func decompose(start: Int, length: Int, ts: TimeSignature) -> [Piece] {
        var out: [Piece] = []
        var t = start
        var r = length
        let pulse = ts.pulseTicks
        let measure = ts.measureTicks
        let binary: [(Int, NoteValue, Int)] = [
            (192, .whole, 0), (144, .half, 1), (96, .half, 0), (72, .quarter, 1), (48, .quarter, 0),
            (36, .eighth, 1), (24, .eighth, 0), (18, .sixteenth, 1), (12, .sixteenth, 0), (6, .thirtySecond, 0)
        ]
        var guardCount = 0
        while r > 0 && guardCount < 64 {
            guardCount += 1
            // Triplet region: positions that are not on the binary 32nd grid.
            let tripletBeat = 48
            if t % 6 != 0 || (r < 6) || (r % 6 != 0 && (r % 8 == 0 || r % 16 == 0)) {
                let beatEnd = (t / tripletBeat + 1) * tripletBeat
                var size = 0
                for s in [16, 8] where t % s == 0 && s <= r && t + s <= beatEnd { size = s; break }
                if size == 0 { size = min(r, max(2, beatEnd - t)) }
                out.append(Piece(start: t, length: size, value: size >= 16 ? .eighth : (size >= 8 ? .sixteenth : .thirtySecond), dots: 0, triplet: size == 16 || size == 8))
                t += size; r -= size
                continue
            }
            var chosen: (Int, NoteValue, Int)?
            for cand in binary where cand.0 <= r && t + cand.0 <= measure {
                let (v, _, dots) = cand
                let base = dots == 1 ? v * 2 / 3 : v
                if v >= pulse {
                    guard t % pulse == 0 else { continue }
                    if v == 192 && t != 0 { continue }
                    // In 4/4 a long note may not hide the middle of the bar unless it starts the bar.
                    if measure == 192 && !ts.isCompound && t != 0 && t < 96 && t + v > 96 { continue }
                    if ts.isCompound && v != pulse && v % pulse != 0 { continue }
                    chosen = cand; break
                } else {
                    let inPulse = t % pulse
                    guard inPulse + v <= pulse else { continue }
                    // Allowed start alignment inside a beat (e.g. 16th-8th-16th, 16th-dotted 8th).
                    let align = [48: 24, 36: 12, 24: 12, 18: 6, 12: 6, 6: 2][v] ?? base
                    guard t % align == 0 else { continue }
                    chosen = cand; break
                }
            }
            let c = chosen ?? (min(r, 6), .thirtySecond, 0)
            out.append(Piece(start: t, length: c.0, value: c.1, dots: c.2, triplet: false))
            t += c.0; r -= c.0
        }
        return out
    }

    static func applyPitchSpelling(_ items: inout [LayoutItem], notes: [NoteEvent], fifths: Int) {
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let keyAlters = PitchSpeller.keySignatureAlterations(fifths: fifths)
        var state: [Int: Int] = [:] // diatonicIndex -> current alteration in this measure
        for i in items.indices {
            guard let id = items[i].noteID, let n = byID[id] else { continue }
            let written = n.pitch + 12
            let sp = PitchSpeller.spell(midi: written, fifths: fifths)
            // Bottom staff line is written E4 (diatonic index 4*7+2 = 30).
            items[i].staffStep = sp.diatonicIndex - 30
            let current = state[sp.diatonicIndex] ?? keyAlters[sp.step]
            if !items[i].isTieContinuation && current != sp.alter {
                switch sp.alter {
                case 1: items[i].accidental = .sharp
                case -1: items[i].accidental = .flat
                case 2: items[i].accidental = .doubleSharp
                case -2: items[i].accidental = .doubleFlat
                default: items[i].accidental = .natural
                }
            }
            state[sp.diatonicIndex] = sp.alter
            items[i].stemUp = items[i].staffStep < 4
        }
    }

    static func applyBeams(_ items: inout [LayoutItem], ts: TimeSignature, measureStart: Int, beamID: inout Int, tripletID: inout Int) {
        let pulse = ts.pulseTicks
        var i = 0
        while i < items.count {
            let beat = (items[i].start - measureStart) / pulse
            var j = i
            while j < items.count && (items[j].start - measureStart) / pulse == beat { j += 1 }
            // Triplet bracket per beat.
            if items[i..<j].contains(where: { $0.isTriplet }) {
                for k in i..<j where items[k].isTriplet { items[k].tripletGroup = tripletID }
                tripletID += 1
            }
            // Runs of beamable notes.
            var k = i
            while k < j {
                guard !items[k].isRest, items[k].value.flagCount > 0 else { k += 1; continue }
                var e = k
                while e + 1 < j && !items[e + 1].isRest && items[e + 1].value.flagCount > 0 { e += 1 }
                if e > k {
                    let avg = items[k...e].reduce(0) { $0 + $1.staffStep } / (e - k + 1)
                    for m in k...e { items[m].beamGroup = beamID; items[m].stemUp = avg < 4 }
                    beamID += 1
                }
                k = e + 1
            }
            i = j
        }
    }

    static func itemWidth(_ it: LayoutItem) -> Double {
        var w: Double
        switch it.value {
        case .whole: w = 34
        case .half: w = 28
        case .quarter: w = 24
        case .eighth: w = 21
        case .sixteenth: w = 18
        case .thirtySecond: w = 16
        }
        if it.dots > 0 { w += 5 }
        if it.accidental != nil { w += 8 }
        if it.fret >= 10 { w += 3 }
        if it.technique == .bend { w += 6 }
        return w
    }

    static func contentWidth(_ m: LayoutMeasure) -> Double {
        if m.items.count == 1, m.items[0].isRest { return 56 }
        return m.items.reduce(measurePadding * 2) { $0 + itemWidth($1) }
    }

    static func placeItems(_ m: inout LayoutMeasure, contentWidth: Double) {
        let natural = m.items.reduce(0) { $0 + itemWidth($1) }
        let available = contentWidth - measurePadding * 2
        let factor = natural > 0 ? available / natural : 1
        var x = m.x + m.headerWidth + measurePadding
        for i in m.items.indices {
            if m.items.count == 1 && m.items[i].isRest {
                m.items[i].x = m.x + m.headerWidth + contentWidth / 2
                continue
            }
            m.items[i].x = x + 6
            x += itemWidth(m.items[i]) * factor
        }
    }

    /// Finds the system and item for a note (for highlighting and auto-scroll).
    public func locate(noteID: UUID) -> (system: Int, item: LayoutItem)? {
        for s in systems {
            for m in s.measures {
                if let it = m.items.first(where: { $0.noteID == noteID && !$0.isTieContinuation }) { return (s.index, it) }
            }
        }
        return nil
    }

    public func systemIndex(forTick tick: Int) -> Int {
        systems.firstIndex { tick >= $0.startTick && tick < $0.endTick } ?? max(0, systems.count - 1)
    }
}
