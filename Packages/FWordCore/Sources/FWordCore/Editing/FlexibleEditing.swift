import Foundation

/// Notes copied from a song. Starts are relative to the beginning of the copied span, so a
/// clip can be pasted anywhere; `length` is the span (whole bars when bars were copied).
public struct NoteClip: Hashable, Sendable {
    public var notes: [NoteEvent]
    public var length: Int
    public var isEmpty: Bool { notes.isEmpty }
}

extension Composition {
    /// An empty sheet to write in by hand, with the whole fretboard available.
    public static func blank(title: String = "Untitled", key: MusicKey = MusicKey(tonic: 4, mode: .minor),
                             scale: ScaleType? = nil, tempo: Int = 100, timeSignature: TimeSignature = .fourFour,
                             bars: Int = 8, guitarType: GuitarType = .cleanElectric, tuning: Tuning = .standard,
                             capo: Int = 0) -> Composition {
        Composition(title: title, genre: .rock, mood: .emotional, style: .mainMelody, key: key,
                    scale: scale ?? (key.mode == .minor ? .minor : .major),
                    tempo: min(max(tempo, GenerationRequest.tempoRange.lowerBound), GenerationRequest.tempoRange.upperBound),
                    timeSignature: timeSignature, barCount: min(max(bars, 1), barLimit.upperBound), difficulty: .professional,
                    guitarType: guitarType, tuning: tuning, capo: capo, sections: [], notes: [], source: .manual)
    }

    /// The note sounding at a tick, if any.
    public func note(at tick: Int) -> NoteEvent? { notes.first { $0.start <= tick && tick < $0.end } }

    /// Notes that start inside the given bars (0-based, inclusive).
    public func noteIDs(inBars bars: ClosedRange<Int>) -> [UUID] {
        let a = bars.lowerBound * timeSignature.measureTicks, b = (bars.upperBound + 1) * timeSignature.measureTicks
        return sortedNotes().filter { $0.start >= a && $0.start < b }.map(\.id)
    }
}

extension CompositionEditor {
    private static var grid: Int { CompositionValidator.gridTicks }

    private func unplayable(_ pitch: Int) -> EditError {
        .unplayable("\(PitchSpeller.name(midi: pitch)) is outside the range of \(composition.tuning.name) with capo \(composition.capo).")
    }

    /// Re-fingers notes that lost their position (or whose position no longer works),
    /// keeping every position that still produces its pitch. Impossible techniques are cleared.
    static func refinger(_ c: inout Composition) -> [String] {
        let result = FretboardMapper(composition: c).map(c.notes, secondsPerTick: c.secondsPerTick, keepingValidPositions: true)
        c.notes = result.notes
        return result.warnings.filter { $0.kind != .fastPositionShift }.map(\.message)
    }

    // MARK: Writing at a cursor

    /// Writes a fret on a string at a time, as when typing into TAB. A note that starts there is
    /// changed (its length and technique stay); otherwise a new note is written, shortening a
    /// note still sounding at that time and fitting before the next note.
    @discardableResult
    public mutating func enterFret(tick: Int, string: Int, fret: Int, duration: Int) throws -> UUID {
        let m = mapper
        guard (1...composition.tuning.stringCount).contains(string), (0...m.maxRelativeFret).contains(fret) else {
            throw EditError.unplayable("Fret \(fret) on string \(string) is not available (max fret \(m.maxRelativeFret) above the capo).")
        }
        let pos = FretPosition(string: string, fret: fret)
        return try place(tick: tick, duration: duration, pitch: m.pitch(of: pos), position: pos)
    }

    /// Writes a pitch at a time, as when tapping a line or space of the staff. Same rules as `enterFret`.
    @discardableResult
    public mutating func enterPitch(tick: Int, pitch: Int, duration: Int) throws -> UUID {
        guard mapper.isPlayable(pitch) else { throw unplayable(pitch) }
        return try place(tick: tick, duration: duration, pitch: pitch, position: nil)
    }

    private mutating func place(tick rawTick: Int, duration rawDuration: Int, pitch: Int, position: FretPosition?) throws -> UUID {
        let g = Self.grid
        let tick = rawTick / g * g
        let duration = max(g, rawDuration / g * g)
        guard tick >= 0, tick < composition.totalTicks else { throw EditError.outOfSong }
        let m = mapper
        let spt = composition.secondsPerTick
        let notPlayable = unplayable(pitch)
        var id = UUID()
        try commit { c in
            if let i = c.notes.firstIndex(where: { $0.start == tick }) {
                c.notes[i].pitch = pitch
                if let position {
                    c.notes[i].position = position
                } else if let s = c.notes[i].position?.string, case let fret = pitch - c.tuning.openPitch(string: s) - c.capo,
                          (0...m.maxRelativeFret).contains(fret) {
                    c.notes[i].position = FretPosition(string: s, fret: fret)
                } else {
                    c.notes[i].position = m.bestPosition(for: c.notes[i], previous: i > 0 ? c.notes[i - 1] : nil,
                                                         next: i + 1 < c.notes.count ? c.notes[i + 1] : nil, secondsPerTick: spt)
                }
                id = c.notes[i].id
                Self.sanitizeTechnique(&c.notes, at: i)
                Self.sanitizeTechnique(&c.notes, at: i + 1)
                return
            }
            if let j = c.notes.lastIndex(where: { $0.start < tick && $0.end > tick }) {
                c.notes[j].duration = tick - c.notes[j].start
            }
            let nextStart = c.notes.first(where: { $0.start > tick })?.start ?? c.totalTicks
            var n = NoteEvent(pitch: pitch, start: tick, duration: min(duration, nextStart - tick))
            let i = c.notes.firstIndex { $0.start > tick } ?? c.notes.count
            n.position = position ?? m.bestPosition(for: n, previous: i > 0 ? c.notes[i - 1] : nil,
                                                    next: i < c.notes.count ? c.notes[i] : nil, secondsPerTick: spt)
            guard n.position != nil else { throw notPlayable }
            c.notes.insert(n, at: i)
            id = n.id
            Self.sanitizeTechnique(&c.notes, at: i + 1)
        }
        return id
    }

    // MARK: Several notes at once

    public mutating func delete(noteIDs: [UUID]) throws {
        let ids = Set(noteIDs)
        guard !ids.isEmpty else { return }
        try commit { c in
            c.notes.removeAll { ids.contains($0.id) }
            for i in c.notes.indices { Self.sanitizeTechnique(&c.notes, at: i) }
        }
    }

    /// Moves the selected notes by semitones. Each note stays on its string when it can.
    public mutating func transpose(noteIDs: [UUID], semitones: Int) throws {
        try repitch(noteIDs) { $0 + semitones }
    }

    /// Moves the selected notes by steps of the song's scale (diatonic transposition).
    public mutating func stepInScale(noteIDs: [UUID], steps: Int) throws {
        let scale = Scale(tonic: composition.key.tonic, type: composition.scale)
        try repitch(noteIDs) { pitch in
            var p = pitch
            for _ in 0..<abs(steps) {
                let from = p
                repeat { p += steps > 0 ? 1 : -1 } while !scale.contains(p) && abs(p - from) < 12
            }
            return p
        }
    }

    private mutating func repitch(_ noteIDs: [UUID], _ f: (Int) -> Int) throws {
        let ids = Set(noteIDs)
        guard !ids.isEmpty else { return }
        let m = mapper
        for n in composition.notes where ids.contains(n.id) {
            let p = f(n.pitch)
            guard m.isPlayable(p) else { throw unplayable(p) }
        }
        try commit { c in
            for i in c.notes.indices where ids.contains(c.notes[i].id) {
                let p = f(c.notes[i].pitch)
                c.notes[i].pitch = p
                if let s = c.notes[i].position?.string {
                    let pos = FretPosition(string: s, fret: p - c.tuning.openPitch(string: s) - c.capo)
                    c.notes[i].position = m.isValid(pos, for: p) ? pos : nil
                }
            }
            _ = Self.refinger(&c)
        }
    }

    /// Moves the selected notes in time together. They may not overlap other notes or leave the song.
    public mutating func move(noteIDs: [UUID], deltaTicks: Int) throws {
        let ids = Set(noteIDs)
        guard !ids.isEmpty, deltaTicks != 0 else { return }
        try commit { c in
            let moved = c.notes.filter { ids.contains($0.id) }.map { n -> NoteEvent in var x = n; x.start += deltaTicks; return x }
            guard moved.allSatisfy({ $0.start >= 0 && $0.end <= c.totalTicks }) else { throw EditError.outOfSong }
            let others = c.notes.filter { !ids.contains($0.id) }
            for n in moved where others.contains(where: { $0.start < n.end && n.start < $0.end }) { throw EditError.noRoom }
            c.notes = (others + moved).sorted { $0.start < $1.start }
            for i in c.notes.indices { Self.sanitizeTechnique(&c.notes, at: i) }
        }
    }

    // MARK: Copy and paste

    public func copy(noteIDs: [UUID]) -> NoteClip {
        let ids = Set(noteIDs)
        let sel = composition.sortedNotes().filter { ids.contains($0.id) }
        guard let first = sel.first else { return NoteClip(notes: [], length: 0) }
        let length = (sel.map(\.end).max() ?? first.end) - first.start
        return NoteClip(notes: sel.map { var n = $0; n.start -= first.start; return n }, length: length)
    }

    /// Copies whole bars (0-based, inclusive), rests included.
    public func copyBars(_ bars: ClosedRange<Int>) -> NoteClip {
        let mt = composition.timeSignature.measureTicks
        let a = bars.lowerBound * mt, b = (bars.upperBound + 1) * mt
        let notes = composition.sortedNotes().filter { $0.start >= a && $0.start < b }.map { n -> NoteEvent in
            var x = n
            x.start -= a
            x.duration = min(x.duration, b - n.start)
            return x
        }
        return NoteClip(notes: notes, length: b - a)
    }

    /// Writes a clip at a time, replacing what is there for the clip's length. The song grows by
    /// whole bars when the clip runs past the end. Returns the new notes' IDs.
    @discardableResult
    public mutating func paste(_ clip: NoteClip, at rawTick: Int) throws -> [UUID] {
        guard !clip.isEmpty else { return [] }
        let tick = rawTick / Self.grid * Self.grid
        guard tick >= 0, tick < composition.totalTicks else { throw EditError.outOfSong }
        var ids: [UUID] = []
        try commit { c in
            let mt = c.timeSignature.measureTicks
            let needed = Int((Double(tick + clip.length) / Double(mt)).rounded(.up))
            if needed > c.barCount { c.barCount = min(needed, Composition.barLimit.upperBound) }
            let end = min(tick + clip.length, c.totalTicks)
            c.notes.removeAll { $0.start >= tick && $0.start < end }
            if let j = c.notes.lastIndex(where: { $0.start < tick && $0.end > tick }) { c.notes[j].duration = tick - c.notes[j].start }
            let m = FretboardMapper(composition: c)
            for n in clip.notes {
                var x = n
                x.id = UUID()
                x.start += tick
                guard x.start < c.totalTicks else { continue }
                x.duration = min(x.duration, c.totalTicks - x.start)
                if let p = x.position, !m.isValid(p, for: x.pitch) { x.position = nil }
                c.notes.append(x)
                ids.append(x.id)
            }
            c.notes.sort { $0.start < $1.start }
            _ = Self.refinger(&c)
            let kept = Set(c.notes.map(\.id))
            ids = ids.filter { kept.contains($0) }
        }
        return ids
    }

    /// Repeats the selected notes straight after themselves.
    @discardableResult
    public mutating func duplicate(noteIDs: [UUID]) throws -> [UUID] {
        let ids = Set(noteIDs)
        guard let first = composition.sortedNotes().first(where: { ids.contains($0.id) }) else { return [] }
        let clip = copy(noteIDs: noteIDs)
        return try paste(clip, at: first.start + clip.length)
    }

    // MARK: Bars

    /// Inserts empty bars before `bar` (0-based; `barCount` appends at the end).
    public mutating func insertBars(at bar: Int, count: Int = 1) throws {
        guard count >= 1, (0...composition.barCount).contains(bar) else { throw EditError.outOfSong }
        guard composition.barCount + count <= Composition.barLimit.upperBound else {
            throw EditError.unplayable("A song can have at most \(Composition.barLimit.upperBound) bars.")
        }
        try commit { c in
            let mt = c.timeSignature.measureTicks
            let at = bar * mt, shift = count * mt
            for i in c.notes.indices {
                if c.notes[i].start >= at { c.notes[i].start += shift }
                else if c.notes[i].end > at { c.notes[i].duration = at - c.notes[i].start }
            }
            for i in c.sections.indices {
                if c.sections[i].startBar >= bar { c.sections[i].startBar += count }
                else if c.sections[i].endBar > bar { c.sections[i].barCount += count }
            }
            c.chords = Self.chordsAfterInserting(c.chords, at: at, shift: shift)
            c.barCount += count
        }
    }

    /// Removes bars (0-based, inclusive) and the notes that start in them; later music moves up.
    public mutating func deleteBars(_ bars: ClosedRange<Int>) throws {
        let n = bars.count
        guard bars.lowerBound >= 0, bars.upperBound < composition.barCount else { throw EditError.outOfSong }
        guard composition.barCount - n >= 1 else { throw EditError.unplayable("A song needs at least one bar.") }
        try commit { c in
            let mt = c.timeSignature.measureTicks
            let a = bars.lowerBound * mt, b = (bars.upperBound + 1) * mt
            c.notes.removeAll { $0.start >= a && $0.start < b }
            for i in c.notes.indices {
                if c.notes[i].start >= b { c.notes[i].start -= b - a }
                else if c.notes[i].end > a { c.notes[i].duration = a - c.notes[i].start }
            }
            func mapStart(_ x: Int) -> Int { x < bars.lowerBound ? x : x > bars.upperBound ? x - n : bars.lowerBound }
            func mapEnd(_ x: Int) -> Int { x <= bars.lowerBound ? x : x > bars.upperBound + 1 ? x - n : bars.lowerBound }
            c.sections = c.sections.compactMap { s in
                let start = mapStart(s.startBar), end = mapEnd(s.endBar)
                guard end > start else { return nil }
                var x = s
                x.startBar = start
                x.barCount = end - start
                return x
            }
            c.barCount -= n
            c.chords = Self.chordsAfterDeleting(c.chords, from: a, to: b)
            for i in c.notes.indices { Self.sanitizeTechnique(&c.notes, at: i) }
        }
    }

    /// Repeats bars straight after themselves (one undo step).
    @discardableResult
    public mutating func duplicateBars(_ bars: ClosedRange<Int>) throws -> [UUID] {
        let clip = copyBars(bars)
        let mt = composition.timeSignature.measureTicks
        let a = bars.lowerBound * mt, b = (bars.upperBound + 1) * mt
        // The chords of the copied bars (cut to them) come along.
        let chordCopies = composition.chords.compactMap { ch -> ChordEvent? in
            let s = max(ch.start, a), e = min(ch.end, b)
            return e > s ? ChordEvent(start: s - a + b, duration: e - s, symbol: ch.symbol) : nil
        }
        beginGroup()
        defer { endGroup() }
        try insertBars(at: bars.upperBound + 1, count: bars.count)
        let ids = try paste(clip, at: b)
        if !chordCopies.isEmpty {
            try commit { c in
                let length = b - a
                // Inserting stretched a chord that crossed the insertion point over the new bars:
                // split it around them so the copies fit in between.
                var kept: [ChordEvent] = []
                for ch in c.chords {
                    if ch.start < b && ch.end > b + length {
                        kept.append(ChordEvent(start: ch.start, duration: b - ch.start, symbol: ch.symbol))
                        kept.append(ChordEvent(start: b + length, duration: ch.end - b - length, symbol: ch.symbol))
                    } else if !(ch.start >= b && ch.start < b + length) {
                        kept.append(ch)
                    }
                }
                c.chords = Composition.tidy(kept + chordCopies, totalTicks: c.totalTicks)
            }
        }
        return ids
    }

    // MARK: Song properties

    /// Changes key and scale. With `transposeNotes` every note moves by the distance between the
    /// tonics (the nearer direction); otherwise only the key signature changes.
    @discardableResult
    public mutating func setKey(_ key: MusicKey, scale: ScaleType, transposeNotes: Bool) throws -> [String] {
        var interval = ((key.tonic - composition.key.tonic) % 12 + 12) % 12
        if interval > 6 { interval -= 12 }
        var warnings: [String] = []
        let oldKey = composition.key
        try commit { c in
            c.key = key
            c.scale = scale
            guard transposeNotes, interval != 0 else { return }
            var cache = ChordInfo.Cache()
            for i in c.chords.indices {
                if let info = cache.info(c.chords[i].symbol) { c.chords[i].symbol = info.transposed(from: oldKey, to: key) }
            }
            let m = FretboardMapper(composition: c)
            for i in c.notes.indices {
                let p = c.notes[i].pitch + interval
                c.notes[i].pitch = p
                if let s = c.notes[i].position?.string {
                    let pos = FretPosition(string: s, fret: p - c.tuning.openPitch(string: s) - c.capo)
                    c.notes[i].position = m.isValid(pos, for: p) ? pos : nil
                }
            }
            warnings = Self.refinger(&c)
        }
        return warnings
    }

    /// Changes the meter. Notes keep their time; bars and sections are recounted.
    public mutating func setTimeSignature(_ ts: TimeSignature) throws {
        guard ts.isValid else { throw EditError.unplayable("Unsupported time signature \(ts.displayName).") }
        let oldMT = composition.timeSignature.measureTicks, newMT = ts.measureTicks
        let total = max(composition.totalTicks, composition.notes.map(\.end).max() ?? 0)
        let bars = max(1, Int((Double(total) / Double(newMT)).rounded(.up)))
        guard bars <= Composition.barLimit.upperBound else {
            throw EditError.unplayable("In \(ts.displayName) the song would need \(bars) bars; the limit is \(Composition.barLimit.upperBound).")
        }
        try commit { c in
            c.timeSignature = ts
            c.barCount = bars
            c.chords = Composition.tidy(c.chords, totalTicks: c.totalTicks)
            var lastEnd = 0
            c.sections = c.sections.sorted { $0.startBar < $1.startBar }.compactMap { s in
                let start = max(lastEnd, s.startBar * oldMT / newMT)
                let end = min(bars, Int((Double(s.endBar * oldMT) / Double(newMT)).rounded(.up)))
                guard end > start else { return nil }
                lastEnd = end
                var x = s
                x.startBar = start
                x.barCount = end - start
                return x
            }
        }
    }

    /// Changes the guitar. Bends are limited to what its strings allow and notes above its
    /// highest fret are fingered again.
    @discardableResult
    public mutating func setGuitarType(_ type: GuitarType) throws -> [String] {
        var warnings: [String] = []
        try commit { c in
            c.guitarType = type
            for i in c.notes.indices where c.notes[i].technique == .bend {
                c.notes[i].bendSemitones = min(c.notes[i].bendSemitones ?? 1, type.maxBend)
            }
            warnings = Self.refinger(&c)
        }
        return warnings
    }
}
