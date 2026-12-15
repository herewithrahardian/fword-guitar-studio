import FWordCore
import SwiftUI

/// Edits the selected note. Pitch edits (score) and string/fret edits (TAB) change the same
/// NoteEvent, so both staves update together, and the change is played back immediately.
struct NoteEditorPanel: View {
    let session: StudioSession
    @Environment(AppModel.self) private var model

    // Plain text: the system font has no glyphs for the Unicode 32nd/16th/half/whole note symbols.
    private let durations: [(String, Int)] = [("1/32", 6), ("1/16", 12), ("1/8", 24), ("1/4", 48), ("1/2", 96), ("1", 192)]
    private let durationNames: [Int: String] = [6: "1/32", 12: "1/16", 24: "1/8", 48: "1/4", 96: "1/2", 192: "1"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch session.selection {
            case .note:
                if let note = session.selectedNote { noteEditor(note) }
            case .rest(let start, let duration, _):
                restEditor(start: start, duration: duration)
            case nil:
                EmptyView()
            }
        }
        .padding(14)
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }

    // MARK: Note

    @ViewBuilder
    private func noteEditor(_ note: NoteEvent) -> some View {
        let c = session.composition
        let mapper = FretboardMapper(composition: c)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(PitchSpeller.name(midi: note.pitch, preferFlats: c.key.prefersFlats))
                    .font(.title3.weight(.heavy)).foregroundStyle(.white)
                Text("String \(note.position?.string ?? 0) · Fret \(note.position?.fret ?? 0) · \(durationLabel(note.duration)) · \(note.technique.displayName)")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button(role: .destructive) { apply { try $0.delete(noteID: note.id) } } label: {
                Image(systemName: "trash").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Delete note")
            Button { session.selection = nil } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityLabel("Close editor")
        }

        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                group("Pitch") {
                    pill("−½", "Semitone down") { apply(audition: note.id) { try $0.transposeNote(noteID: note.id, semitones: -1) } }
                    pill("▼", "Scale step down") { apply(audition: note.id) { try $0.stepInScale(noteID: note.id, up: false) } }
                    pill("▲", "Scale step up") { apply(audition: note.id) { try $0.stepInScale(noteID: note.id, up: true) } }
                    pill("+½", "Semitone up") { apply(audition: note.id) { try $0.transposeNote(noteID: note.id, semitones: 1) } }
                }
                group("Fret") {
                    pill("−", "Fret down") {
                        if let p = note.position { apply(audition: note.id) { try $0.setPosition(noteID: note.id, string: p.string, fret: p.fret - 1) } }
                    }
                    pill("+", "Fret up") {
                        if let p = note.position { apply(audition: note.id) { try $0.setPosition(noteID: note.id, string: p.string, fret: p.fret + 1) } }
                    }
                    Menu {
                        ForEach(1...6, id: \.self) { s in
                            let fret = note.pitch - c.tuning.openPitch(string: s) - c.capo
                            Button("String \(s) · fret \(fret)") {
                                apply(audition: note.id) { try $0.setPosition(noteID: note.id, string: s, fret: fret) }
                            }
                            .disabled(fret < 0 || fret > mapper.maxRelativeFret)
                        }
                    } label: { pillLabel("String \(note.position?.string ?? 0)") }
                    .accessibilityLabel("Play this pitch on another string")
                }
            }
        }
        .scrollIndicators(.hidden)

        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                group("Length") {
                    ForEach(durations, id: \.1) { glyph, ticks in
                        pill(glyph, "\(durationNames[ticks] ?? "") note", selected: note.duration == ticks) {
                            apply { try $0.setDuration(noteID: note.id, ticks: ticks) }
                        }
                    }
                    pill("•", "Dotted", selected: isDotted(note.duration)) {
                        let base = isDotted(note.duration) ? note.duration * 2 / 3 : note.duration * 3 / 2
                        apply { try $0.setDuration(noteID: note.id, ticks: base) }
                    }
                }
                group("Move") {
                    pill("◀", "Move earlier") { apply { try $0.move(noteID: note.id, deltaTicks: -Ticks.sixteenth) } }
                    pill("▶", "Move later") { apply { try $0.move(noteID: note.id, deltaTicks: Ticks.sixteenth) } }
                    pill("+ Note", "Add a note after this one") {
                        var newID: UUID?
                        apply { newID = try $0.insertAfter(noteID: note.id, duration: min(note.duration, Ticks.eighth)) }
                        if let newID { select(newID) }
                    }
                }
                group("Technique") {
                    Menu {
                        ForEach(Technique.allCases) { t in
                            if t == .bend {
                                Menu("Bend") {
                                    ForEach([1.0, 2.0, 3.0].filter { $0 <= c.guitarType.maxBend }, id: \.self) { amount in
                                        Button(amount == 1 ? "½ step" : (amount == 2 ? "Full" : "1½ steps")) {
                                            apply(audition: note.id) { try $0.setTechnique(noteID: note.id, technique: .bend, bendSemitones: amount) }
                                        }
                                    }
                                }
                            } else {
                                Button(t.displayName) { apply(audition: note.id) { try $0.setTechnique(noteID: note.id, technique: t) } }
                            }
                        }
                    } label: { pillLabel(note.technique.displayName) }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Rest

    @ViewBuilder
    private func restEditor(start: Int, duration: Int) -> some View {
        let c = session.composition
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Rest").font(.title3.weight(.heavy))
                Text("Bar \(c.bar(ofTick: start) + 1) · \(durationLabel(duration))").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button { session.selection = nil } label: {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.textSecondary)
            }
            .accessibilityLabel("Close editor")
        }
        Button {
            let pitch = suggestedPitch(at: start, in: c)
            var newID: UUID?
            apply { newID = try $0.insert(pitch: pitch, start: start, duration: duration) }
            if let newID { select(newID) }
        } label: {
            Label("Add note here", systemImage: "plus.circle.fill")
        }
        .buttonStyle(PrimaryButtonStyle())
    }

    private func suggestedPitch(at tick: Int, in c: Composition) -> Int {
        if let prev = c.notes.last(where: { $0.start < tick }) { return prev.pitch }
        if let next = c.notes.first(where: { $0.start > tick }) { return next.pitch }
        let mapper = FretboardMapper(composition: c)
        return mapper.foldIntoRange(60 + c.key.tonic)
    }

    // MARK: Helpers

    private func apply(audition: UUID? = nil, _ change: (inout CompositionEditor) throws -> Void) {
        let ok = session.edit(change)
        if ok, let id = audition, let n = session.composition.notes.first(where: { $0.id == id }) {
            model.playback.audition(n, in: session.composition)
        }
    }

    private func select(_ id: UUID) {
        session.selection = .note(id)
        if let n = session.composition.notes.first(where: { $0.id == id }) {
            model.playback.audition(n, in: session.composition)
        }
    }

    private func isDotted(_ ticks: Int) -> Bool { [9, 18, 36, 72, 144].contains(ticks) }

    private func durationLabel(_ ticks: Int) -> String {
        if let n = durationNames[ticks] { return "\(n) note" }
        if isDotted(ticks), let n = durationNames[ticks * 2 / 3] { return "dotted \(n)" }
        return String(format: "%.2f beats", Ticks.toBeats(ticks))
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased()).font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 6) { content() }
        }
    }

    private func pill(_ label: String, _ accessibility: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { pillLabel(label, selected: selected) }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibility)
    }

    private func pillLabel(_ label: String, selected: Bool = false) -> some View {
        Text(label)
            .font(.system(size: 15, weight: .bold))
            .frame(minWidth: 44, minHeight: 40)
            .padding(.horizontal, 6)
            .background(selected ? Theme.accent : Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(.white)
    }
}
