import Foundation

public enum EditError: Error, Equatable, Sendable, CustomStringConvertible {
    case noteNotFound
    case unplayable(String)
    case noRoom
    case outOfSong
    public var description: String {
        switch self {
        case .noteNotFound: "The selected note no longer exists."
        case .unplayable(let why): why
        case .noRoom: "There is no room for that note: the melody is monophonic and notes cannot overlap."
        case .outOfSong: "The note would move outside the song."
        }
    }
}

/// Every edit goes through this type. Edits from the TAB (string/fret) and from the score
/// (pitch) modify the same NoteEvent, so both views always show the same music.
/// Undo/redo keeps full snapshots, which is simple and always correct.
public struct CompositionEditor: Sendable {
    public private(set) var composition: Composition
    private var undoStack: [Composition] = []
    private var redoStack: [Composition] = []
    /// While a gesture group is open (a drag), every change after the first replaces the
    /// previous one instead of adding another undo step.
    private var groupDepth = 0
    private var groupHasUndoStep = false
    public static let historyLimit = 200

    public init(composition: Composition) {
        self.composition = composition
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    /// Starts a group of edits that undo as one step (for example every move of a drag).
    public mutating func beginGroup() {
        if groupDepth == 0 { groupHasUndoStep = false }
        groupDepth += 1
    }

    public mutating func endGroup() {
        groupDepth = max(0, groupDepth - 1)
    }

    public mutating func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(composition)
        composition = previous
    }

    public mutating func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(composition)
        composition = next
    }

    mutating func commit(_ change: (inout Composition) throws -> Void) throws {
        var draft = composition
        try change(&draft)
        draft.notes.sort { $0.start < $1.start }
        if groupDepth == 0 || !groupHasUndoStep {
            undoStack.append(composition)
            if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
            if groupDepth > 0 { groupHasUndoStep = true }
        }
        redoStack.removeAll()
        composition = draft
    }

    var mapper: FretboardMapper { FretboardMapper(composition: composition) }

    // MARK: Metadata

    public mutating func setTitle(_ title: String) throws {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        try commit { $0.title = t.isEmpty ? "Untitled" : t }
    }

    public mutating func setTempo(_ bpm: Int) throws {
        try commit { $0.tempo = min(220, max(40, bpm)) }
    }

    // MARK: TAB edits

    /// Sets string and fret; the pitch follows from the fretboard.
    public mutating func setPosition(noteID: UUID, string: Int, fret: Int) throws {
        let m = mapper
        guard (1...composition.tuning.stringCount).contains(string), (0...m.maxRelativeFret).contains(fret) else {
            throw EditError.unplayable("Fret \(fret) on string \(string) is not available (max fret \(m.maxRelativeFret) above the capo).")
        }
        try commit { c in
            guard let i = c.index(of: noteID) else { throw EditError.noteNotFound }
            let pos = FretPosition(string: string, fret: fret)
            c.notes[i].position = pos
            c.notes[i].pitch = m.pitch(of: pos)
            Self.sanitizeTechnique(&c.notes, at: i)
        }
    }

    // MARK: Score edits

    /// Sets the sounding pitch; a realistic position is chosen next to the neighbouring notes.
    public mutating func setPitch(noteID: UUID, pitch: Int) throws {
        let m = mapper
        guard m.isPlayable(pitch) else {
            throw EditError.unplayable("\(PitchSpeller.name(midi: pitch)) is outside the range of \(composition.tuning.name) with capo \(composition.capo).")
        }
        let spt = composition.secondsPerTick
        try commit { c in
            guard let i = c.index(of: noteID) else { throw EditError.noteNotFound }
            c.notes[i].pitch = pitch
            // Keep the same string if it still works, to respect the player's choice.
            if let s = c.notes[i].position?.string, case let fret = pitch - c.tuning.openPitch(string: s) - c.capo,
               (0...m.maxRelativeFret).contains(fret) {
                c.notes[i].position = FretPosition(string: s, fret: fret)
            } else {
                c.notes[i].position = m.bestPosition(for: c.notes[i], previous: i > 0 ? c.notes[i - 1] : nil,
                                                     next: i + 1 < c.notes.count ? c.notes[i + 1] : nil, secondsPerTick: spt)
            }
            Self.sanitizeTechnique(&c.notes, at: i)
        }
    }

    /// Moves the pitch by `steps` scale steps (diatonic) or semitones.
    public mutating func transposeNote(noteID: UUID, semitones: Int) throws {
        guard let n = composition.notes.first(where: { $0.id == noteID }) else { throw EditError.noteNotFound }
        try setPitch(noteID: noteID, pitch: n.pitch + semitones)
    }

    public mutating func stepInScale(noteID: UUID, up: Bool) throws {
        guard let n = composition.notes.first(where: { $0.id == noteID }) else { throw EditError.noteNotFound }
        let scale = Scale(tonic: composition.key.tonic, type: composition.scale)
        var p = n.pitch
        repeat { p += up ? 1 : -1 } while !scale.contains(p) && abs(p - n.pitch) < 12
        try setPitch(noteID: noteID, pitch: p)
    }

    // MARK: Rhythm edits

    /// Changes a note's length. With `overwrite`, a longer note writes over the notes after it
    /// (as in notation software): notes it covers are removed and one it reaches into starts later.
    public mutating func setDuration(noteID: UUID, ticks: Int, overwrite: Bool = false) throws {
        guard ticks > 0 else { throw EditError.noRoom }
        try commit { c in
            guard let i = c.index(of: noteID) else { throw EditError.noteNotFound }
            let newEnd = c.notes[i].start + ticks
            guard newEnd <= c.totalTicks else { throw EditError.outOfSong }
            if overwrite {
                var k = i + 1
                while k < c.notes.count, c.notes[k].start < newEnd {
                    if c.notes[k].end <= newEnd || c.notes[k].end - newEnd < CompositionValidator.gridTicks {
                        c.notes.remove(at: k)
                    } else {
                        c.notes[k].duration = c.notes[k].end - newEnd
                        c.notes[k].start = newEnd
                        k += 1
                    }
                }
            }
            let limit = i + 1 < c.notes.count ? c.notes[i + 1].start : c.totalTicks
            guard newEnd <= limit else { throw EditError.noRoom }
            c.notes[i].duration = ticks
            Self.sanitizeTechnique(&c.notes, at: i + 1 < c.notes.count ? i + 1 : i)
        }
    }

    /// Moves a note in time by `deltaTicks` without overlapping its neighbours.
    public mutating func move(noteID: UUID, deltaTicks: Int) throws {
        try commit { c in
            guard let i = c.index(of: noteID) else { throw EditError.noteNotFound }
            let newStart = c.notes[i].start + deltaTicks
            let lower = i > 0 ? c.notes[i - 1].end : 0
            let upper = i + 1 < c.notes.count ? c.notes[i + 1].start : c.totalTicks
            guard newStart >= 0, newStart + c.notes[i].duration <= c.totalTicks else { throw EditError.outOfSong }
            guard newStart >= lower, newStart + c.notes[i].duration <= upper else { throw EditError.noRoom }
            c.notes[i].start = newStart
            Self.sanitizeTechnique(&c.notes, at: i)
            if i + 1 < c.notes.count { Self.sanitizeTechnique(&c.notes, at: i + 1) }
        }
    }

    public mutating func delete(noteID: UUID) throws {
        try commit { c in
            guard let i = c.index(of: noteID) else { throw EditError.noteNotFound }
            c.notes.remove(at: i)
            if i < c.notes.count { Self.sanitizeTechnique(&c.notes, at: i) }
        }
    }

    /// Inserts a note at `start`. Fails if the time is already occupied.
    @discardableResult
    public mutating func insert(pitch: Int, start: Int, duration: Int, technique: Technique = .normal) throws -> UUID {
        let m = mapper
        guard m.isPlayable(pitch) else { throw EditError.unplayable("\(PitchSpeller.name(midi: pitch)) cannot be played on this guitar.") }
        guard start >= 0, duration > 0, start + duration <= composition.totalTicks else { throw EditError.outOfSong }
        let id = UUID()
        let spt = composition.secondsPerTick
        try commit { c in
            if c.notes.contains(where: { $0.start < start + duration && start < $0.end }) { throw EditError.noRoom }
            var n = NoteEvent(id: id, pitch: pitch, start: start, duration: duration, velocity: 90, technique: technique)
            let i = c.notes.firstIndex { $0.start > start } ?? c.notes.count
            n.position = m.bestPosition(for: n, previous: i > 0 ? c.notes[i - 1] : nil, next: i < c.notes.count ? c.notes[i] : nil, secondsPerTick: spt)
            c.notes.insert(n, at: i)
            Self.sanitizeTechnique(&c.notes, at: i)
            if i + 1 < c.notes.count { Self.sanitizeTechnique(&c.notes, at: i + 1) }
        }
        return id
    }

    /// Adds a note right after the given one (same pitch, given duration), if there is room.
    @discardableResult
    public mutating func insertAfter(noteID: UUID, duration: Int) throws -> UUID {
        guard let n = composition.notes.first(where: { $0.id == noteID }) else { throw EditError.noteNotFound }
        return try insert(pitch: n.pitch, start: n.end, duration: duration)
    }

    public mutating func setTechnique(noteID: UUID, technique: Technique, bendSemitones: Double? = nil) throws {
        try commit { c in
            guard let i = c.index(of: noteID) else { throw EditError.noteNotFound }
            let pos = c.notes[i].position
            let prev = i > 0 ? c.notes[i - 1] : nil
            switch technique {
            case .bend:
                guard (pos?.fret ?? 0) > 0 else { throw EditError.unplayable("An open string cannot be bent.") }
                let amount = bendSemitones ?? 2
                guard amount >= 0.5, amount <= c.guitarType.maxBend else {
                    throw EditError.unplayable("A bend of \(amount) semitones is not realistic on a \(c.guitarType.displayName).")
                }
                c.notes[i].bendSemitones = amount
            case .vibrato:
                guard (pos?.fret ?? 0) > 0 else { throw EditError.unplayable("Vibrato needs a fretted note.") }
            case .hammerOn, .pullOff, .slide:
                guard let p = prev, let pp = p.position, let cp = pos, pp.string == cp.string, c.notes[i].start - p.end <= Ticks.sixteenth / 2 else {
                    throw EditError.unplayable("\(technique.displayName) needs a previous note on the same string directly before this one.")
                }
                if technique == .hammerOn && cp.fret <= pp.fret { throw EditError.unplayable("A hammer-on must go to a higher fret.") }
                if technique == .pullOff && (cp.fret >= pp.fret || pp.fret == 0) { throw EditError.unplayable("A pull-off must go to a lower fret.") }
                if technique == .slide && (cp.fret == pp.fret || cp.fret == 0 || pp.fret == 0) { throw EditError.unplayable("A slide needs two different fretted notes.") }
            case .normal, .palmMute:
                break
            }
            c.notes[i].technique = technique
            if technique != .bend { c.notes[i].bendSemitones = nil }
        }
    }

    public mutating func setVelocity(noteID: UUID, velocity: Int) throws {
        try commit { c in
            guard let i = c.index(of: noteID) else { throw EditError.noteNotFound }
            c.notes[i].velocity = min(127, max(1, velocity))
        }
    }

    /// Changes tuning/capo and re-maps every note. Unplayable notes are folded by octaves.
    public mutating func setTuning(_ tuning: Tuning, capo: Int) throws -> [String] {
        guard tuning.isValid, (0...12).contains(capo) else { throw EditError.unplayable("Invalid tuning or capo.") }
        var warnings: [String] = []
        try commit { c in
            c.tuning = tuning
            c.capo = capo
            let result = FretboardMapper(composition: c).map(c.notes, secondsPerTick: c.secondsPerTick)
            c.notes = result.notes
            warnings = result.warnings.map(\.message)
        }
        return warnings
    }

    /// Clears legato/bend/vibrato markings that became impossible after an edit.
    static func sanitizeTechnique(_ notes: inout [NoteEvent], at i: Int) {
        guard notes.indices.contains(i), let pos = notes[i].position else { return }
        let t = notes[i].technique
        var ok = true
        if t.isLegatoFromPrevious {
            if i == 0 { ok = false } else if let pp = notes[i - 1].position {
                let contiguous = notes[i].start - notes[i - 1].end <= Ticks.sixteenth / 2
                switch t {
                case .hammerOn: ok = contiguous && pp.string == pos.string && pos.fret > pp.fret
                case .pullOff: ok = contiguous && pp.string == pos.string && pos.fret < pp.fret
                case .slide: ok = contiguous && pp.string == pos.string && pos.fret != pp.fret && pos.fret > 0 && pp.fret > 0
                default: break
                }
            } else { ok = false }
        }
        if (t == .bend || t == .vibrato) && pos.fret == 0 { ok = false }
        if !ok {
            notes[i].technique = .normal
            notes[i].bendSemitones = nil
        }
    }
}
