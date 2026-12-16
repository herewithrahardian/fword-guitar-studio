import FWordCore
import SwiftUI

/// Edit mode input, like a TAB editor: tap a TAB string (or a staff line) to place the cursor,
/// pick a length and type frets. Everything writes the same NoteEvents, so notation, TAB and
/// playback stay in step, and every change can be undone.
struct EditInputPanel: View {
    let session: StudioSession
    @Environment(AppModel.self) private var model
    /// Tens typed before the units digit (10 or 20), for frets above 9.
    @State private var tens: Int?

    private let bases: [(String, Int)] = [("1/32", 6), ("1/16", 12), ("1/8", 24), ("1/4", 48), ("1/2", 96), ("1", 192)]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            durationRow
            keypad
            if session.selectMode || !session.selectedIDs.isEmpty {
                selectionRow
            } else {
                actionRow
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }

    // MARK: Header (where the cursor is)

    private var header: some View {
        let c = session.composition
        let cursor = session.cursor ?? EditCursor(tick: 0, string: 3)
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(cursorText(cursor, in: c))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                Text(noteText(in: c))
                    .font(.subheadline.weight(.heavy)).foregroundStyle(.white)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("cursorInfo")
            Spacer(minLength: 4)
            iconButton("chevron.left", "Cursor back") { session.cursorBack(); auditionCursor() }
            iconButton("chevron.right", "Cursor forward") { session.cursorForward(); auditionCursor() }
            iconButton("chevron.up", "String up") { session.moveCursorString(by: -1) }
            iconButton("chevron.down", "String down") { session.moveCursorString(by: 1) }
        }
    }

    private func cursorText(_ cursor: EditCursor, in c: Composition) -> String {
        let mt = c.timeSignature.measureTicks
        let bar = cursor.tick / mt
        let beatTicks = Ticks.whole / max(1, c.timeSignature.beatUnit)
        let beat = Double(cursor.tick - bar * mt) / Double(beatTicks) + 1
        let beatText = beat == beat.rounded() ? String(Int(beat)) : String(format: "%.3g", beat)
        return "Bar \(bar + 1) · Beat \(beatText) · String \(cursor.string)"
    }

    private func noteText(in c: Composition) -> String {
        guard let n = session.noteAtCursor else {
            if let tick = session.cursor?.tick, let n = c.note(at: tick) {
                return "Inside \(PitchSpeller.name(midi: n.pitch, preferFlats: c.key.prefersFlats))"
            }
            return "Rest – type a fret or tap the staff"
        }
        let name = PitchSpeller.name(midi: n.pitch, preferFlats: c.key.prefersFlats)
        let pos = n.position.map { "string \($0.string) fret \($0.fret)" } ?? "no fret"
        return "\(name) · \(pos) · \(DurationText.label(n.duration))"
    }

    // MARK: Length

    private var durationRow: some View {
        let parts = DurationText.decompose(session.inputDuration)
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(bases, id: \.1) { label, ticks in
                    key(label, "\(label) note", selected: parts.base == ticks) { setDuration(base: ticks, dotted: parts.dotted, triplet: parts.triplet) }
                }
                key("•", "Dotted", selected: parts.dotted) { setDuration(base: parts.base, dotted: !parts.dotted, triplet: false) }
                    .disabled(parts.base == 6)
                key("3", "Triplet", selected: parts.triplet) { setDuration(base: parts.base, dotted: false, triplet: !parts.triplet) }
            }
        }
        .scrollIndicators(.hidden)
    }

    /// Sets the length for new notes; a note at the cursor gets the new length too.
    private func setDuration(base: Int, dotted: Bool, triplet: Bool) {
        var d = base
        if dotted && base >= 12 { d = base * 3 / 2 }
        if triplet { d = base * 2 / 3 }
        session.inputDuration = d
        if let n = session.noteAtCursor, n.duration != d {
            session.edit { try $0.setDuration(noteID: n.id, ticks: d, overwrite: true) }
        }
    }

    // MARK: Fret keypad

    private var keypad: some View {
        let maxFret = FretboardMapper(composition: session.composition).maxRelativeFret
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(0..<10, id: \.self) { d in
                let fret = (tens ?? 0) + d
                key(tens == nil ? "\(d)" : "\(fret)", "Fret \(fret)", accent: true) { typeFret(fret) }
                    .disabled(fret > maxFret || session.cursor == nil)
            }
            key("10+", "Frets 10 to 19", selected: tens == 10) { tens = tens == 10 ? nil : 10 }
                .disabled(maxFret < 10)
            key("20+", "Frets 20 to 24", selected: tens == 20) { tens = tens == 20 ? nil : 20 }
                .disabled(maxFret < 20)
            key(session.autoAdvance ? "Auto" : "Stay", session.autoAdvance ? "Auto advance on" : "Auto advance off",
                selected: session.autoAdvance) { session.autoAdvance.toggle() }
        }
    }

    private func typeFret(_ fret: Int) {
        tens = nil
        if let note = session.enterFret(fret) { model.playback.audition(note, in: session.composition) }
    }

    // MARK: Actions on the note at the cursor

    private var actionRow: some View {
        let note = session.noteAtCursor
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if session.clipboard != nil {
                    key("Paste", "Paste at cursor") { paste() }
                }
                key("Select", "Select notes", selected: session.selectMode) {
                    session.selectMode = true
                    if let n = note { session.selectedIDs.insert(n.id) }
                }
                key("Rest", "Rest here") { session.restAtCursor() }
                key("⌫", "Delete note") {
                    if let n = note { session.edit { try $0.delete(noteID: n.id) } }
                }
                .disabled(note == nil)
                key("−½", "Semitone down") { transposeCursorNote(-1) }.disabled(note == nil)
                key("+½", "Semitone up") { transposeCursorNote(1) }.disabled(note == nil)
                techniqueMenu(note)
                barMenu
            }
        }
        .scrollIndicators(.hidden)
    }

    private func transposeCursorNote(_ semitones: Int) {
        guard let n = session.noteAtCursor else { return }
        if session.edit({ try $0.transposeNote(noteID: n.id, semitones: semitones) }) { auditionCursor() }
    }

    private func techniqueMenu(_ note: NoteEvent?) -> some View {
        let c = session.composition
        return Menu {
            if let note {
                ForEach(Technique.allCases) { t in
                    if t == .bend {
                        Menu("Bend") {
                            ForEach([1.0, 2.0, 3.0].filter { $0 <= c.guitarType.maxBend }, id: \.self) { amount in
                                Button(amount == 1 ? "½ step" : (amount == 2 ? "Full" : "1½ steps")) {
                                    session.edit { try $0.setTechnique(noteID: note.id, technique: .bend, bendSemitones: amount) }
                                }
                            }
                        }
                    } else {
                        Button(t.displayName) { session.edit { try $0.setTechnique(noteID: note.id, technique: t) } }
                    }
                }
            }
        } label: { keyLabel(note?.technique.displayName ?? "Technique") }
        .disabled(note == nil)
        .accessibilityLabel("Technique")
    }

    private var barMenu: some View {
        let bar = session.cursorBar
        let c = session.composition
        return Menu {
            Button { session.selectMode = true; session.selectedIDs = Set(c.noteIDs(inBars: bar...bar)) } label: {
                Label("Select bar \(bar + 1)", systemImage: "checkmark.circle")
            }
            Button { session.clipboard = c.copyBarsClip(bar...bar) } label: {
                Label("Copy bar \(bar + 1)", systemImage: "doc.on.doc")
            }
            if session.clipboard != nil {
                Button { paste() } label: { Label("Paste at cursor", systemImage: "doc.on.clipboard") }
            }
            Divider()
            Button { session.edit { try $0.insertBars(at: bar, count: 1) } } label: {
                Label("Insert empty bar before", systemImage: "arrow.left.to.line")
            }
            Button { session.edit { try $0.insertBars(at: bar + 1, count: 1) } } label: {
                Label("Insert empty bar after", systemImage: "arrow.right.to.line")
            }
            Button { session.edit { _ = try $0.duplicateBars(bar...bar) } } label: {
                Label("Duplicate bar \(bar + 1)", systemImage: "plus.square.on.square")
            }
            Button(role: .destructive) { session.edit { try $0.deleteBars(bar...bar) } } label: {
                Label("Delete bar \(bar + 1)", systemImage: "trash")
            }
            .disabled(c.barCount <= 1)
        } label: { keyLabel("Bar \(bar + 1) ▾") }
        .accessibilityLabel("Bar actions")
    }

    // MARK: Selection

    private var selectionRow: some View {
        let ids = session.actionIDs
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                key("Done", "Finish selecting", selected: true) { session.selectMode = false; session.selectedIDs = [] }
                Text("\(session.selectedIDs.count) selected")
                    .font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                    .frame(minWidth: 70)
                    .accessibilityIdentifier("selectionCount")
                key("Copy", "Copy selection") { session.clipboard = session.editor.copy(noteIDs: ids) }
                key("Cut", "Cut selection") {
                    session.clipboard = session.editor.copy(noteIDs: ids)
                    session.edit { try $0.delete(noteIDs: ids) }
                }
                key("Paste", "Paste at cursor") { paste() }.disabled(session.clipboard == nil)
                key("⌫", "Delete selection") { session.edit { try $0.delete(noteIDs: ids) } }
                key("Dup", "Duplicate selection") {
                    var new: [UUID] = []
                    if session.edit({ new = try $0.duplicate(noteIDs: ids) }) { session.selectedIDs = Set(new) }
                }
                Menu {
                    Button("Octave up") { session.edit { try $0.transpose(noteIDs: ids, semitones: 12) } }
                    Button("Semitone up") { session.edit { try $0.transpose(noteIDs: ids, semitones: 1) } }
                    Button("Scale step up") { session.edit { try $0.stepInScale(noteIDs: ids, steps: 1) } }
                    Button("Scale step down") { session.edit { try $0.stepInScale(noteIDs: ids, steps: -1) } }
                    Button("Semitone down") { session.edit { try $0.transpose(noteIDs: ids, semitones: -1) } }
                    Button("Octave down") { session.edit { try $0.transpose(noteIDs: ids, semitones: -12) } }
                } label: { keyLabel("Pitch ▾") }
                .accessibilityLabel("Transpose selection")
                key("◀", "Move selection earlier") { session.edit { try $0.move(noteIDs: ids, deltaTicks: -Ticks.sixteenth) } }
                key("▶", "Move selection later") { session.edit { try $0.move(noteIDs: ids, deltaTicks: Ticks.sixteenth) } }
                key("All", "Select all") { session.selectedIDs = Set(session.composition.notes.map(\.id)) }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func paste() {
        guard let clip = session.clipboard, let at = session.cursor?.tick else { return }
        var new: [UUID] = []
        if session.edit({ new = try $0.paste(clip, at: at) }) {
            session.selectedIDs = Set(new)
            session.selectMode = true
        }
    }

    // MARK: Helpers

    private func auditionCursor() {
        if let n = session.noteAtCursor { model.playback.audition(n, in: session.composition) }
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .bold))
                .frame(width: 38, height: 34)
                .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func key(_ label: String, _ accessibility: String, selected: Bool = false, accent: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) { keyLabel(label, selected: selected, accent: accent) }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibility)
    }

    private func keyLabel(_ label: String, selected: Bool = false, accent: Bool = false) -> some View {
        Text(label)
            .font(.system(size: accent ? 17 : 14, weight: .bold, design: accent ? .rounded : .default))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(minWidth: 40, maxWidth: accent ? .infinity : nil, minHeight: 36)
            .padding(.horizontal, accent ? 0 : 6)
            .background(selected ? Theme.accent : Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .foregroundStyle(.white)
    }
}

extension Composition {
    /// Bars copied as a clip (helper so the view does not need an editor copy).
    func copyBarsClip(_ bars: ClosedRange<Int>) -> NoteClip {
        CompositionEditor(composition: self).copyBars(bars)
    }
}

/// Note lengths as shown to the user.
enum DurationText {
    private static let names: [Int: String] = [6: "1/32", 12: "1/16", 24: "1/8", 48: "1/4", 96: "1/2", 192: "1"]

    static func label(_ ticks: Int) -> String {
        let p = decompose(ticks)
        guard let name = names[p.base] else { return String(format: "%.2f beats", Ticks.toBeats(ticks)) }
        if p.dotted { return "dotted \(name)" }
        if p.triplet { return "\(name) triplet" }
        return name
    }

    /// Base length and whether it is dotted or a triplet (unknown lengths keep the nearest base).
    static func decompose(_ ticks: Int) -> (base: Int, dotted: Bool, triplet: Bool) {
        if names[ticks] != nil { return (ticks, false, false) }
        if ticks % 3 == 0, names[ticks * 2 / 3] != nil { return (ticks * 2 / 3, true, false) }
        if ticks % 2 == 0, names[ticks * 3 / 2] != nil { return (ticks * 3 / 2, false, true) }
        let nearest = names.keys.min { abs($0 - ticks) < abs($1 - ticks) } ?? 24
        return (nearest, false, false)
    }
}
