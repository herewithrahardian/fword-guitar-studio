import Foundation

public struct ValidationIssue: Hashable, Sendable, CustomStringConvertible {
    public enum Severity: String, Sendable { case error, warning }
    public var severity: Severity
    public var code: String
    public var message: String
    public var noteID: UUID?
    public var description: String { "[\(severity.rawValue)] \(code): \(message)" }
}

public struct ValidationReport: Sendable {
    public var issues: [ValidationIssue]
    public var errors: [ValidationIssue] { issues.filter { $0.severity == .error } }
    public var warnings: [ValidationIssue] { issues.filter { $0.severity == .warning } }
    public var isValid: Bool { errors.isEmpty }
}

public struct ValidationFailure: Error, Sendable, CustomStringConvertible {
    public var issues: [ValidationIssue]
    public var description: String { issues.map(\.message).joined(separator: "\n") }
}

/// Checks that a composition can be displayed, played and exported, and that every note is
/// playable on the chosen guitar. Used for local results, cloud AI results and after edits.
public struct CompositionValidator: Sendable {
    /// Every start and duration must lie on this grid (32nd notes and eighth/16th triplets).
    public static let gridTicks = 2
    public init() {}

    public func validate(_ c: Composition) -> ValidationReport {
        var issues: [ValidationIssue] = []
        func err(_ code: String, _ msg: String, _ id: UUID? = nil) { issues.append(.init(severity: .error, code: code, message: msg, noteID: id)) }
        func warn(_ code: String, _ msg: String, _ id: UUID? = nil) { issues.append(.init(severity: .warning, code: code, message: msg, noteID: id)) }

        if !GenerationRequest.tempoRange.contains(c.tempo) { err("tempo", "Tempo \(c.tempo) BPM is outside 40–220 BPM.") }
        if !c.timeSignature.isValid { err("timeSignature", "Unsupported time signature \(c.timeSignature.displayName).") }
        // Generators keep to GenerationRequest.barRange themselves; edited and imported songs may be longer.
        let bars = Composition.barLimit
        if !bars.contains(c.barCount) { err("bars", "Bar count \(c.barCount) is outside \(bars.lowerBound)–\(bars.upperBound).") }
        if !c.tuning.isValid { err("tuning", "Invalid tuning.") }
        if !(0...12).contains(c.capo) { err("capo", "Capo \(c.capo) is outside 0–12.") }
        guard issues.isEmpty else { return ValidationReport(issues: issues) }

        // Sections must lie inside the song and not overlap.
        var lastEnd = 0
        for s in c.sections.sorted(by: { $0.startBar < $1.startBar }) {
            if s.barCount <= 0 || s.startBar < 0 || s.endBar > c.barCount { err("section", "Section \(s.kind.displayName) lies outside the song.") }
            if s.startBar < lastEnd { err("section", "Section \(s.kind.displayName) overlaps the previous section.") }
            lastEnd = max(lastEnd, s.endBar)
        }

        let mapper = FretboardMapper(composition: c)
        let scale = Scale(tonic: c.key.tonic, type: c.scale)
        var outOfScale = 0
        var chordCache = ChordInfo.Cache()
        var previous: NoteEvent?
        for n in c.notes {
            if n.duration <= 0 { err("duration", "A note has zero or negative length.", n.id) }
            if n.start < 0 || n.end > c.totalTicks { err("position", "A note lies outside the \(c.barCount) bars.", n.id) }
            if n.start % Self.gridTicks != 0 || n.duration % Self.gridTicks != 0 { err("grid", "A note is not aligned to the rhythmic grid.", n.id) }
            if !(1...127).contains(n.velocity) { err("velocity", "Velocity \(n.velocity) is outside 1–127.", n.id) }
            if !(0...127).contains(n.pitch) { err("pitch", "Pitch \(n.pitch) is not a MIDI note.", n.id) }
            if let p = previous {
                if n.start < p.start { err("order", "Notes are not sorted by time.", n.id) }
                if n.start < p.end { err("overlap", "Two notes overlap; the melody must be monophonic.", n.id) }
            }
            if !mapper.isPlayable(n.pitch) {
                err("range", "\(PitchSpeller.name(midi: n.pitch)) cannot be played with \(c.tuning.name), capo \(c.capo).", n.id)
            }
            if let pos = n.position {
                if !(1...c.tuning.stringCount).contains(pos.string) || !(0...mapper.maxRelativeFret).contains(pos.fret) {
                    err("position", "String \(pos.string) fret \(pos.fret) does not exist on this guitar.", n.id)
                } else if mapper.pitch(of: pos) != n.pitch {
                    err("positionPitch", "String \(pos.string) fret \(pos.fret) does not produce \(PitchSpeller.name(midi: n.pitch)).", n.id)
                }
            } else {
                err("unmapped", "A note has no string/fret position.", n.id)
            }
            if n.technique == .bend {
                let amount = n.bendSemitones ?? 0
                if amount < 0.5 || amount > c.guitarType.maxBend { err("bend", "Bend of \(amount) semitones is not realistic on a \(c.guitarType.displayName).", n.id) }
            }
            let sounding = n.pitch + Int(n.technique == .bend ? (n.bendSemitones ?? 0) : 0)
            if !scale.contains(sounding) {
                // A note that belongs to the chord under it (a borrowed chord's tone) is in place.
                let chordPCs = c.chord(at: n.start).flatMap { chordCache.info($0.symbol) }.map { ChordScale(chord: $0, key: c.key, scale: c.scale).pitchClasses }
                if !(chordPCs?.contains(Chords.mod12(sounding)) ?? false) { outOfScale += 1 }
            }
            previous = n
        }
        if !c.notes.isEmpty && Double(outOfScale) / Double(c.notes.count) > 0.25 {
            warn("key", "\(outOfScale) of \(c.notes.count) notes are outside \(c.key.tonicName) \(c.scale.displayName).")
        }
        return ValidationReport(issues: issues)
    }
}
