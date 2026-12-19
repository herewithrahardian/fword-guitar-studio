import Foundation

public struct MappingWarning: Hashable, Sendable {
    public enum Kind: String, Sendable {
        case outOfRange, transposedOctave, fastPositionShift, techniqueRemoved
    }
    public var kind: Kind
    public var noteID: UUID
    public var message: String
}

/// Converts sounding MIDI pitches into realistic string/fret positions.
///
/// It runs a Viterbi search over every candidate position of every note and picks the path
/// with the lowest total cost. The cost models how a guitarist plays a single-line melody:
/// staying in one hand position, avoiding long shifts in fast passages, keeping legato
/// techniques (hammer-on, pull-off, slide) on one string, avoiding bends and vibrato on open
/// strings, staying low on the neck for beginners and in the middle of it for advanced players.
public struct FretboardMapper: Sendable {
    public var tuning: Tuning
    public var capo: Int
    /// Highest absolute fret (counted from the nut) that may be used.
    public var maxFret: Int
    public var difficulty: Difficulty

    public init(tuning: Tuning, capo: Int, maxFret: Int, difficulty: Difficulty) {
        self.tuning = tuning
        self.capo = max(0, min(capo, 12))
        self.maxFret = maxFret
        self.difficulty = difficulty
    }

    public init(composition: Composition) {
        self.init(tuning: composition.tuning, capo: composition.capo, maxFret: composition.maxFret, difficulty: composition.difficulty)
    }

    /// Highest fret relative to the capo.
    public var maxRelativeFret: Int { max(0, maxFret - capo) }

    public var lowestPitch: Int { (tuning.openStrings.min() ?? 40) + capo }
    public var highestPitch: Int { (tuning.openStrings.max() ?? 64) + maxFret }
    public var playableRange: ClosedRange<Int> { lowestPitch...highestPitch }

    public func pitch(of position: FretPosition) -> Int {
        tuning.openPitch(string: position.string) + capo + position.fret
    }

    public func candidates(for pitch: Int) -> [FretPosition] {
        (1...tuning.stringCount).compactMap { s in
            let fret = pitch - tuning.openPitch(string: s) - capo
            return (0...maxRelativeFret).contains(fret) ? FretPosition(string: s, fret: fret) : nil
        }
    }

    public func isPlayable(_ pitch: Int) -> Bool { !candidates(for: pitch).isEmpty }

    /// True when the position exists on this guitar and produces the pitch.
    public func isValid(_ position: FretPosition, for pitch: Int) -> Bool {
        (1...tuning.stringCount).contains(position.string) && (0...maxRelativeFret).contains(position.fret)
            && self.pitch(of: position) == pitch
    }

    /// Moves a pitch by whole octaves into the playable range, preserving its pitch class
    /// (and therefore the key and scale of the melody).
    public func foldIntoRange(_ pitch: Int) -> Int {
        var p = pitch
        while p < lowestPitch { p += 12 }
        while p > highestPitch { p -= 12 }
        return isPlayable(p) ? p : pitch
    }

    public struct Result: Sendable {
        public var notes: [NoteEvent]
        public var warnings: [MappingWarning]
    }

    /// Assigns positions to all notes. Unplayable pitches are folded by octaves and reported.
    /// `secondsPerTick` lets the cost of a hand shift depend on how fast it must happen.
    /// With `keepingValidPositions`, a note whose position already produces its pitch keeps it
    /// (a fingering read from a TAB file or chosen by the user), and only the others are searched.
    public func map(_ input: [NoteEvent], secondsPerTick: Double, keepingValidPositions: Bool = false) -> Result {
        var notes = input.sorted { $0.start < $1.start }
        var warnings: [MappingWarning] = []

        for i in notes.indices where !isPlayable(notes[i].pitch) {
            let folded = foldIntoRange(notes[i].pitch)
            if folded != notes[i].pitch && isPlayable(folded) {
                warnings.append(MappingWarning(kind: .transposedOctave, noteID: notes[i].id,
                    message: "\(PitchSpeller.name(midi: notes[i].pitch)) is outside the guitar range for this tuning; moved to \(PitchSpeller.name(midi: folded))."))
                notes[i].pitch = folded
            }
        }
        let unplayable = notes.filter { !isPlayable($0.pitch) }
        for n in unplayable {
            warnings.append(MappingWarning(kind: .outOfRange, noteID: n.id, message: "\(PitchSpeller.name(midi: n.pitch)) cannot be played with this tuning and capo; note removed."))
        }
        notes.removeAll { !isPlayable($0.pitch) }
        guard !notes.isEmpty else { return Result(notes: [], warnings: warnings) }

        // Viterbi search over (position, hand anchor) states. The anchor is the fret under the
        // index finger; a fretted note at fret f can be played with the anchor at f-3...f.
        // Moving the anchor is a hand shift, so drifting up one string costs what it costs a player.
        struct State { var pos: FretPosition; var anchor: Int }
        func fixedOrCandidates(_ i: Int) -> [FretPosition] {
            if keepingValidPositions, let p = notes[i].position, isValid(p, for: notes[i].pitch) { return [p] }
            return candidates(for: notes[i].pitch)
        }
        func states(_ i: Int, previous: [State]?) -> [State] {
            var out: [State] = []
            for c in fixedOrCandidates(i) {
                if c.fret == 0 {
                    let anchors = Set((previous ?? []).map(\.anchor))
                    for a in (anchors.isEmpty ? [1] : anchors.sorted()) { out.append(State(pos: c, anchor: a)) }
                } else {
                    for a in max(1, c.fret - 3)...c.fret { out.append(State(pos: c, anchor: a)) }
                }
            }
            return out
        }
        var columns: [[State]] = [states(0, previous: nil)]
        var cost: [[Double]] = [columns[0].map { positionCost($0.pos, note: notes[0]) + fingerCost($0.pos, anchor: $0.anchor) }]
        var back: [[Int]] = [Array(repeating: -1, count: columns[0].count)]
        for i in 1..<notes.count {
            let gapSeconds = Double(max(1, notes[i].start - notes[i - 1].start)) * secondsPerTick
            let col = states(i, previous: columns[i - 1])
            var row: [Double] = []
            var brow: [Int] = []
            row.reserveCapacity(col.count)
            for st in col {
                var best = Double.infinity
                var bestJ = 0
                for (j, p) in columns[i - 1].enumerated() {
                    let v = cost[i - 1][j] + anchorTransitionCost(from: p.pos, p.anchor, to: st.pos, st.anchor,
                                                                    prev: notes[i - 1], cur: notes[i], gapSeconds: gapSeconds)
                    if v < best { best = v; bestJ = j }
                }
                row.append(best + positionCost(st.pos, note: notes[i]) + fingerCost(st.pos, anchor: st.anchor))
                brow.append(bestJ)
            }
            columns.append(col)
            cost.append(row)
            back.append(brow)
        }
        var idx = cost[notes.count - 1].indices.min { cost[notes.count - 1][$0] < cost[notes.count - 1][$1] }!
        for i in stride(from: notes.count - 1, through: 0, by: -1) {
            notes[i].position = columns[i][idx].pos
            if i > 0 { idx = back[i][idx] }
        }

        warnings += enforceTechniques(&notes)
        warnings += fastShiftWarnings(notes, secondsPerTick: secondsPerTick)
        return Result(notes: notes, warnings: warnings)
    }

    /// Picks the best position for a single note given its neighbours (used after an edit).
    public func bestPosition(for note: NoteEvent, previous: NoteEvent?, next: NoteEvent?, secondsPerTick: Double) -> FretPosition? {
        let cands = candidates(for: note.pitch)
        return cands.min { a, b in
            localCost(a, note: note, previous: previous, next: next, secondsPerTick: secondsPerTick)
                < localCost(b, note: note, previous: previous, next: next, secondsPerTick: secondsPerTick)
        }
    }

    private func localCost(_ c: FretPosition, note: NoteEvent, previous: NoteEvent?, next: NoteEvent?, secondsPerTick: Double) -> Double {
        var v = positionCost(c, note: note)
        if let p = previous, let pp = p.position {
            v += transitionCost(from: pp, to: c, prev: p, cur: note, gapSeconds: Double(max(1, note.start - p.start)) * secondsPerTick)
        }
        if let n = next, let np = n.position {
            v += transitionCost(from: c, to: np, prev: note, cur: n, gapSeconds: Double(max(1, n.start - note.start)) * secondsPerTick)
        }
        return v
    }

    // MARK: Costs

    /// Frets (above the capo) where experienced players keep their hand. On GuitarSet's 180 solo
    /// takes, played by six guitarists, players 00-02 put 59 % of their notes in frets 3-9 (open
    /// strings aside); a mild cost outside this range, set on those three players, raised the share
    /// of notes given the player's own string from 59 % to 68 %, and from 62 % to 68 % for players
    /// 03-05, who were not used to set it (eval/guitarset). Without it the search drifted towards
    /// the nut, where most melodies also fit.
    static let homePosition = 3...9

    /// Small preference for index/middle fingers over the pinky.
    func fingerCost(_ c: FretPosition, anchor: Int) -> Double {
        c.fret == 0 ? 0 : Double(c.fret - anchor) * 0.06
    }

    func anchorTransitionCost(from p: FretPosition, _ a1: Int, to c: FretPosition, _ a2: Int,
                              prev: NoteEvent, cur: NoteEvent, gapSeconds: Double) -> Double {
        var v = 0.0
        let speed = min(4.0, max(0.5, 0.25 / gapSeconds))
        if cur.technique.isLegatoFromPrevious {
            if p.string != c.string { v += 30 }
            if cur.technique == .hammerOn && c.fret <= p.fret { v += 30 }
            if cur.technique == .pullOff && (c.fret >= p.fret || p.fret == 0) { v += 30 }
            if cur.technique == .slide && (c.fret == p.fret || c.fret == 0 || p.fret == 0) { v += 30 }
        }
        let shift = abs(a2 - a1)
        if shift > 0 {
            var shiftCost = (1.0 + Double(shift) * 0.45) * speed
            if cur.technique == .slide && p.string == c.string { shiftCost *= 0.4 }
            v += shiftCost
        }
        let s = Double(abs(p.string - c.string))
        v += s * 0.25 + max(0, s - 2) * 0.8 * speed
        if p.fret == 0 || c.fret == 0 { v += 0.15 }
        return v
    }

    func positionCost(_ c: FretPosition, note: NoteEvent) -> Double {
        var v = 0.0
        let absFret = c.fret + capo
        if c.fret == 0 {
            // Open strings cannot be bent or given finger vibrato.
            if note.technique == .bend || note.technique == .vibrato { v += 50 }
            v += difficulty == .beginner ? -0.4 : 0.35
        } else {
            switch difficulty {
            case .beginner: v += Double(absFret) * 0.25
            case .intermediate: v += Double(max(0, absFret - 9)) * 0.25
            case .advanced, .professional:
                v += Double(max(0, absFret - 15)) * 0.2
                v += Double(max(0, Self.homePosition.lowerBound - c.fret) + max(0, c.fret - Self.homePosition.upperBound)) * 0.05
            }
        }
        // Beginner and intermediate parts lean towards the nut.
        if difficulty < .advanced { v += Double(c.fret) * 0.01 }
        return v
    }

    func transitionCost(from p: FretPosition, to c: FretPosition, prev: NoteEvent, cur: NoteEvent, gapSeconds: Double) -> Double {
        var v = 0.0
        let speed = min(4.0, max(0.5, 0.25 / gapSeconds))
        if cur.technique.isLegatoFromPrevious {
            if p.string != c.string { v += 30 }
            if cur.technique == .hammerOn && c.fret <= p.fret { v += 30 }
            if cur.technique == .pullOff && (c.fret >= p.fret || p.fret == 0) { v += 30 }
            if cur.technique == .slide && (c.fret == p.fret || c.fret == 0 || p.fret == 0) { v += 30 }
        }
        if p.fret > 0 && c.fret > 0 {
            let d = Double(abs(p.fret - c.fret))
            // Inside a 4-fret box shifts are almost free; beyond it the hand must move.
            v += (max(0, d - 3) * 1.2 + d * 0.12) * speed
        } else {
            v += 0.2
        }
        let s = Double(abs(p.string - c.string))
        v += s * 0.3 + max(0, s - 2) * 0.8 * speed
        return v
    }

    // MARK: Post-processing

    /// Removes techniques that are physically impossible at the chosen positions.
    func enforceTechniques(_ notes: inout [NoteEvent]) -> [MappingWarning] {
        var warnings: [MappingWarning] = []
        for i in notes.indices {
            guard let pos = notes[i].position else { continue }
            let t = notes[i].technique
            var ok = true
            if t.isLegatoFromPrevious {
                if i == 0 { ok = false } else if let pp = notes[i - 1].position {
                    let contiguous = notes[i].start - notes[i - 1].end <= Ticks.sixteenth / 2
                    let sameString = pp.string == pos.string
                    switch t {
                    case .hammerOn: ok = contiguous && sameString && pos.fret > pp.fret
                    case .pullOff: ok = contiguous && sameString && pos.fret < pp.fret && pp.fret > 0
                    case .slide: ok = contiguous && sameString && pos.fret != pp.fret && pos.fret > 0 && pp.fret > 0
                    default: break
                    }
                } else { ok = false }
            }
            if (t == .bend || t == .vibrato) && pos.fret == 0 { ok = false }
            if !ok {
                warnings.append(MappingWarning(kind: .techniqueRemoved, noteID: notes[i].id,
                    message: "\(t.displayName) is not playable at string \(pos.string) fret \(pos.fret); changed to normal."))
                notes[i].technique = .normal
                notes[i].bendSemitones = nil
            }
        }
        return warnings
    }

    func fastShiftWarnings(_ notes: [NoteEvent], secondsPerTick: Double) -> [MappingWarning] {
        var w: [MappingWarning] = []
        for i in notes.indices.dropFirst() {
            guard let a = notes[i - 1].position, let b = notes[i].position, a.fret > 0, b.fret > 0 else { continue }
            let gap = Double(notes[i].start - notes[i - 1].start) * secondsPerTick
            if abs(a.fret - b.fret) >= 8 && gap < 0.15 {
                w.append(MappingWarning(kind: .fastPositionShift, noteID: notes[i].id,
                    message: "Fast shift of \(abs(a.fret - b.fret)) frets in \(Int(gap * 1000)) ms."))
            }
        }
        return w
    }
}
