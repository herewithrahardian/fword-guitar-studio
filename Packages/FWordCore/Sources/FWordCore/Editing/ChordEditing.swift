import Foundation

/// How a chord change treats the melody under the chord.
public enum ChordChangeMelody: String, Sendable, CaseIterable {
    /// Notes move the shortest distance to fit the new chord (chord tones to the nearest tone of
    /// the new chord, other notes to the nearest note of the scale over it).
    case follow
    /// Only the chord symbol changes.
    case keep
}

/// What a chord edit did, for the message the app shows.
public struct ChordChangeReport: Sendable, Equatable {
    public var chordsChanged: Int
    public var notesMoved: Int
}

/// Moves melody notes onto a new chord with as little movement as possible.
public enum ChordFitter {
    /// The new pitch for a note that sounded over `old` and now sounds over `new`.
    /// - chord tones of the old chord go to the nearest tone of the new chord;
    /// - other notes stay if they belong to the scale over the new chord (the key's scale with
    ///   the new chord's borrowed notes), else go to its nearest note; a long note that would
    ///   clash a semitone above a tone of the new chord goes to that chord's nearest tone.
    /// Ties go in the direction the chord root moves, then down.
    public static func fit(pitch: Int, duration: Int, from old: ChordInfo, to new: ChordInfo, key: MusicKey, scale: ScaleType,
                           isPlayable: (Int) -> Bool = { _ in true }) -> Int {
        let pc = Chords.mod12(pitch)
        let newTones = new.pitchClasses
        let newScale = ChordScale(chord: new, key: key, scale: scale).pitchClasses
        let rootMove = ChordScale.delta(old.root, new.root)
        let wasChordTone = old.pitchClasses.contains(pc)
        let targets: Set<Int>
        if wasChordTone {
            targets = newTones
        } else if newScale.contains(pc) {
            let clashes = newTones.contains(Chords.mod12(pc - 1)) && !newTones.contains(pc)
            if !(clashes && duration >= Ticks.quarter) { return pitch }
            targets = newTones
        } else {
            targets = newScale
        }
        if targets.contains(pc) { return pitch }
        // A scale note the new chord changes (E over Eb in C major) becomes the chord's version of it.
        if let to = ChordScale(chord: new, key: key, scale: scale).alterations[pc] {
            let q = pitch + ChordScale.delta(pc, to)
            if targets.contains(Chords.mod12(q)) && isPlayable(q) { return q }
        }
        let preferUp = rootMove > 0
        for d in 1...11 {
            let order = preferUp ? [pitch + d, pitch - d] : [pitch - d, pitch + d]
            for q in order where targets.contains(Chords.mod12(q)) && isPlayable(q) { return q }
        }
        return pitch
    }
}

extension CompositionEditor {
    /// Changes a chord symbol. With `.follow`, the notes that start while the chord sounds move
    /// to the nearest notes that fit the new chord and are fingered again. With `allMatching`,
    /// every chord with the same symbol changes. One undo step.
    @discardableResult
    public mutating func changeChord(id: UUID, to symbol: String, melody: ChordChangeMelody = .follow,
                                     allMatching: Bool = false) throws -> ChordChangeReport {
        guard let target = composition.chords.first(where: { $0.id == id }) else { throw EditError.noteNotFound }
        guard let newInfo = ChordInfo(symbol: symbol) else {
            throw EditError.unplayable("“\(symbol)” is not a chord symbol the app can read.")
        }
        var report = ChordChangeReport(chordsChanged: 0, notesMoved: 0)
        try commit { c in
            var cache = ChordInfo.Cache()
            let m = FretboardMapper(composition: c)
            let changing = c.chords.indices.filter { c.chords[$0].id == id || (allMatching && c.chords[$0].symbol == target.symbol) }
            for i in changing {
                let old = cache.info(c.chords[i].symbol)
                c.chords[i].symbol = newInfo.symbol
                report.chordsChanged += 1
                guard melody == .follow, let old else { continue }
                let span = c.chords[i].start..<c.chords[i].end
                for k in c.notes.indices where span.contains(c.notes[k].start) {
                    let n = c.notes[k]
                    let fitted = ChordFitter.fit(pitch: n.pitch, duration: n.duration, from: old, to: newInfo, key: c.key, scale: c.scale,
                                                 isPlayable: m.isPlayable)
                    guard fitted != n.pitch else { continue }
                    Self.repitch(&c, note: k, to: fitted, mapper: m)
                    report.notesMoved += 1
                }
            }
            if melody == .follow { _ = Self.refinger(&c) }
            c.chords = Composition.tidy(c.chords, totalTicks: c.totalTicks)
        }
        return report
    }

    /// Writes a new chord at a tick (snapped by the caller). A chord sounding there is split:
    /// it ends at `tick` and the new chord lasts until the next chord (or the end of the split
    /// chord, or the end of the song). Notes are not changed.
    @discardableResult
    public mutating func addChord(at tick: Int, symbol: String) throws -> UUID {
        guard (0..<composition.totalTicks).contains(tick) else { throw EditError.outOfSong }
        guard let info = ChordInfo(symbol: symbol) else {
            throw EditError.unplayable("“\(symbol)” is not a chord symbol the app can read.")
        }
        let id = UUID()
        try commit { c in
            if let i = c.chords.firstIndex(where: { $0.start == tick }) {
                c.chords[i].symbol = info.symbol
                c.chords[i].id = id
                c.chords = Composition.tidy(c.chords, totalTicks: c.totalTicks)
                return
            }
            var end = c.chords.first { $0.start > tick }?.start ?? c.totalTicks
            if let i = c.chords.firstIndex(where: { $0.start < tick && $0.end > tick }) {
                end = c.chords[i].end
                c.chords[i].duration = tick - c.chords[i].start
            } else if c.chords.isEmpty {
                end = min(end, tick + c.timeSignature.measureTicks)
            }
            c.chords.append(ChordEvent(id: id, start: tick, duration: end - tick, symbol: info.symbol))
            c.chords = Composition.tidy(c.chords, totalTicks: c.totalTicks)
        }
        return id
    }

    /// Removes a chord; the chord before it (if it ended where this one began) keeps sounding.
    public mutating func removeChord(id: UUID) throws {
        guard let ch = composition.chords.first(where: { $0.id == id }) else { throw EditError.noteNotFound }
        try commit { c in
            c.chords.removeAll { $0.id == id }
            if let i = c.chords.firstIndex(where: { $0.end == ch.start }) {
                c.chords[i].duration += ch.duration
            }
            c.chords = Composition.tidy(c.chords, totalTicks: c.totalTicks)
        }
    }

    /// Replaces the whole chord track with a progression laid over the bars. With `.follow`
    /// the melody is fitted bar by bar to the new chords (from the chords sounding before).
    @discardableResult
    public mutating func setProgression(_ symbols: [String], barsPerChord: Int, melody: ChordChangeMelody = .follow) throws -> ChordChangeReport {
        guard ChordProgression.lengthRange.contains(symbols.count), ChordProgression.barsPerChordRange.contains(barsPerChord) else {
            throw EditError.unplayable("A progression has 1–16 chords of 1–4 bars each.")
        }
        var infos: [ChordInfo] = []
        for s in symbols {
            guard let info = ChordInfo(symbol: s) else { throw EditError.unplayable("“\(s)” is not a chord symbol the app can read.") }
            infos.append(info)
        }
        var report = ChordChangeReport(chordsChanged: 0, notesMoved: 0)
        try commit { c in
            let old = c.chords
            let new = ChordPad.layout(infos.map(\.symbol), barsPerChord: barsPerChord, bars: c.barCount, timeSignature: c.timeSignature)
            c.chords = new
            report.chordsChanged = new.count
            guard melody == .follow else { return }
            var cache = ChordInfo.Cache()
            let m = FretboardMapper(composition: c)
            for k in c.notes.indices {
                let n = c.notes[k]
                guard let was = old.last(where: { $0.start <= n.start && n.start < $0.end }).flatMap({ cache.info($0.symbol) }),
                      let now = new.last(where: { $0.start <= n.start && n.start < $0.end }).flatMap({ cache.info($0.symbol) }) else { continue }
                let fitted = ChordFitter.fit(pitch: n.pitch, duration: n.duration, from: was, to: now, key: c.key, scale: c.scale,
                                             isPlayable: m.isPlayable)
                if fitted != n.pitch {
                    Self.repitch(&c, note: k, to: fitted, mapper: m)
                    report.notesMoved += 1
                }
            }
            _ = Self.refinger(&c)
        }
        return report
    }

    /// Sets a note's pitch, keeping its string when the new fret exists there.
    static func repitch(_ c: inout Composition, note k: Int, to pitch: Int, mapper m: FretboardMapper) {
        c.notes[k].pitch = pitch
        if let s = c.notes[k].position?.string {
            let pos = FretPosition(string: s, fret: pitch - c.tuning.openPitch(string: s) - c.capo)
            c.notes[k].position = m.isValid(pos, for: pitch) ? pos : nil
        }
        sanitizeTechnique(&c.notes, at: k)
        if k + 1 < c.notes.count { sanitizeTechnique(&c.notes, at: k + 1) }
    }

    // MARK: Keeping the chord track in step with bar edits

    /// Chords after a deletion of ticks a..<b (later chords move up; a chord across the cut shrinks).
    static func chordsAfterDeleting(_ chords: [ChordEvent], from a: Int, to b: Int) -> [ChordEvent] {
        func map(_ x: Int) -> Int { x < a ? x : x >= b ? x - (b - a) : a }
        return chords.compactMap { ch in
            var x = ch
            x.start = map(ch.start)
            x.duration = map(ch.end) - x.start
            return x.duration > 0 ? x : nil
        }
    }

    /// Chords after inserting `shift` ticks at `at` (a chord across the insertion point keeps
    /// sounding through the new bars).
    static func chordsAfterInserting(_ chords: [ChordEvent], at: Int, shift: Int) -> [ChordEvent] {
        chords.map { ch in
            var x = ch
            if ch.start >= at { x.start += shift } else if ch.end > at { x.duration += shift }
            return x
        }
    }
}
