import FWordCore
import SwiftUI

/// What a chord edit did, as shown under the Apply button.
private func describe(_ r: ChordChangeReport, from: String, to: String, melody: ChordChangeMelody) -> String {
    let chords = r.chordsChanged == 1 ? "" : " (\(r.chordsChanged) chords)"
    guard melody == .follow else { return "\(from) → \(to)\(chords). Notes kept as they were." }
    let notes: String = switch r.notesMoved {
    case 0: "No note had to move: they all fit \(to)."
    case 1: "1 note moved to the nearest note that fits \(to)."
    default: "\(r.notesMoved) notes moved to the nearest notes that fit \(to)."
    }
    return "\(from) → \(to)\(chords). \(notes) Undo restores it."
}

/// The Studio's chord change: pick a new chord for one chord of the song (or all chords with
/// the same symbol). With "Melody follows", the notes under it move the shortest distance to
/// fit the new chord and are fingered again. One undo step per Apply.
struct ChordChangeForm: View {
    @Environment(AppModel.self) private var model
    let session: StudioSession
    @State var chordID: UUID
    var onRemoved: () -> Void = {}

    @State private var pending: String?
    @State private var melody: ChordChangeMelody = .follow
    @State private var allMatching = false
    @State private var sevenths = false
    @State private var report: String?
    @State private var failure: String?

    private var c: Composition { session.composition }
    private var chord: ChordEvent? { c.chords.first { $0.id == chordID } }

    var body: some View {
        Form {
            if let chord {
                current(chord)
                Section {
                    Toggle("7th chords", isOn: $sevenths)
                    ChordPadGrid(key: c.key, scale: c.scale, sevenths: sevenths, highlighted: pending ?? chord.symbol) { symbol in
                        pending = symbol
                        report = nil
                        failure = nil
                        model.playback.previewChord(symbol)
                    }
                    ChordTextEntry { symbol in
                        pending = symbol
                        report = nil
                        failure = nil
                        model.playback.previewChord(symbol)
                    }
                } header: {
                    Text("New chord")
                } footer: {
                    Text("Tap a pad to hear it. Nothing changes until you tap Apply.")
                }
                Section {
                    Picker("Melody", selection: $melody) {
                        Text("Melody follows").tag(ChordChangeMelody.follow)
                        Text("Keep notes").tag(ChordChangeMelody.keep)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("chordChangeMelody")
                    let same = c.chords.filter { $0.symbol == chord.symbol }.count
                    if same > 1 {
                        Toggle("Change all \(same) \(chord.symbol) chords", isOn: $allMatching)
                            .accessibilityIdentifier("chordChangeAll")
                    }
                } footer: {
                    Text(melody == .follow
                         ? "Notes that start under this chord move to the nearest notes that fit the new one: chord tones to the nearest new chord tone, other notes stay in the scale unless the new chord changes them. The TAB is fingered again."
                         : "Only the chord symbol changes; the notes stay where they are.")
                }
                Section {
                    Button("Remove this chord", role: .destructive) {
                        if session.edit({ try $0.removeChord(id: chordID) }) { onRemoved() }
                    }
                } footer: {
                    Text("The chord before it keeps sounding in its place. Notes are not changed.")
                }
            } else {
                Text("This chord is no longer in the song.").foregroundStyle(Theme.textSecondary)
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        // Apply and its report stay at the bottom of the screen, above the form, so neither
        // has to be scrolled to.
        .safeAreaInset(edge: .bottom) {
            if let chord { applyBar(chord) }
        }
        .background(Theme.background)
        .navigationTitle("Change Chord")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func applyBar(_ chord: ChordEvent) -> some View {
        VStack(spacing: 8) {
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(Theme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("chordChangeError")
            } else if let report {
                Text(report).font(.footnote).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("chordChangeReport")
            }
            Button {
                apply(chord)
            } label: {
                Text(pending.map { "Apply \(chord.symbol) → \($0)" } ?? "Pick a new chord")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Theme.accent)
            .disabled(pending == nil || pending == chord.symbol)
            .accessibilityIdentifier("chordChangeApply")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(Theme.background)
    }

    private func current(_ chord: ChordEvent) -> some View {
        let mt = c.timeSignature.measureTicks
        let firstBar = chord.start / mt + 1
        let lastBar = (chord.end - 1) / mt + 1
        let bars = firstBar == lastBar ? "Bar \(firstBar)" : "Bars \(firstBar)–\(lastBar)"
        let notes = c.notes.filter { chord.start <= $0.start && $0.start < chord.end }.count
        return Section {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(chord.symbol).font(.title.weight(.bold))
                if let roman = ChordPad.roman(of: chord.symbol, key: c.key) {
                    Text(roman).font(.headline).foregroundStyle(Theme.mutedBlue)
                }
                if let pending, pending != chord.symbol {
                    Image(systemName: "arrow.right").foregroundStyle(Theme.textSecondary)
                    Text(pending).font(.title.weight(.bold)).foregroundStyle(Theme.accent)
                }
                Spacer()
                Button { model.playback.previewChord(chord.symbol) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Play \(chord.symbol)")
            }
            Text("\(bars) · \(notes) note\(notes == 1 ? "" : "s") start under it · \(c.key.displayName)")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
        }
    }

    private func apply(_ chord: ChordEvent) {
        guard let to = pending else { return }
        let from = chord.symbol
        let start = chord.start
        var result: ChordChangeReport?
        let changed = session.edit { result = try $0.changeChord(id: chordID, to: to, melody: melody, allMatching: allMatching) }
        guard changed, let result else {
            failure = session.lastError ?? "The chord could not be changed."
            return
        }
        failure = nil
        report = describe(result, from: from, to: to, melody: melody)
        pending = nil
        allMatching = false
        // A chord that now matches its neighbour is merged into it: keep following that chord.
        if let now = session.composition.chord(at: start) { chordID = now.id }
    }
}

struct ChordChangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: StudioSession
    let chordID: UUID

    var body: some View {
        NavigationStack {
            ChordChangeForm(session: session, chordID: chordID, onRemoved: { dismiss() })
                .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.large])
    }
}

/// A page of the chord track sheet.
enum ChordTrackRoute: Hashable {
    case change(UUID)
    case replaceProgression
}

/// The song's chord track: every chord (tap to change it), adding a chord at a bar and beat,
/// and replacing the whole progression.
struct ChordTrackSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: StudioSession

    @State private var addBar = 1
    @State private var addBeat = 1
    @State private var addSymbol: String?
    @State private var sevenths = false

    private var c: Composition { session.composition }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if c.chords.isEmpty {
                        Text("This song has no chords yet. Add one below, or set a progression.")
                            .font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(c.chords) { chord in
                        NavigationLink(value: ChordTrackRoute.change(chord.id)) {
                            HStack {
                                Text(position(chord.start)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                                    .frame(width: 92, alignment: .leading)
                                Text(chord.symbol).font(.headline)
                                Spacer()
                                Text(ChordPad.roman(of: chord.symbol, key: c.key) ?? "").font(.subheadline).foregroundStyle(Theme.mutedBlue)
                            }
                        }
                        .accessibilityIdentifier("chordRow.\(chord.symbol)")
                    }
                    NavigationLink(value: ChordTrackRoute.replaceProgression) {
                        Label(c.chords.isEmpty ? "Set a progression" : "Replace the whole progression", systemImage: "pianokeys")
                    }
                    .accessibilityIdentifier("replaceProgression")
                } header: {
                    Text("Chords in this song")
                } footer: {
                    Text("Chords play on the keyboard pad (toggle it in the transport bar) and are saved with the song and in MusicXML and MIDI exports.")
                }
                addSection
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .background(Theme.background)
            .navigationTitle("Chords")
            .navigationBarTitleDisplayMode(.inline)
            // Pages are pushed by value, not from the rows: changing a chord redraws its row,
            // and a page pushed from a row that changed could be popped before its report shows.
            .navigationDestination(for: ChordTrackRoute.self) { route in
                switch route {
                case .change(let id): ChordChangeForm(session: session, chordID: id)
                case .replaceProgression: ReplaceProgressionForm(session: session)
                }
            }
            .toolbar { Button("Done") { dismiss() } }
            .onAppear(perform: startAtCursor)
        }
    }

    private var addSection: some View {
        let ts = c.timeSignature
        return Section {
            Stepper("Bar \(addBar)", value: $addBar, in: 1...max(1, c.barCount))
            Stepper("Beat \(addBeat)", value: $addBeat, in: 1...max(1, ts.beats))
            Toggle("7th chords", isOn: $sevenths)
            ChordPadGrid(key: c.key, scale: c.scale, sevenths: sevenths, highlighted: addSymbol) { symbol in
                addSymbol = symbol
                model.playback.previewChord(symbol)
            }
            ChordTextEntry { symbol in
                addSymbol = symbol
                model.playback.previewChord(symbol)
            }
            Button {
                guard let addSymbol else { return }
                let tick = (addBar - 1) * ts.measureTicks + (addBeat - 1) * (ts.measureTicks / max(1, ts.beats))
                if session.edit({ _ = try $0.addChord(at: tick, symbol: addSymbol) }) { self.addSymbol = nil }
            } label: {
                Text(addSymbol.map { "Add \($0) at bar \(addBar), beat \(addBeat)" } ?? "Pick a chord to add").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(addSymbol == nil)
            .accessibilityIdentifier("addChordApply")
        } header: {
            Text("Add a chord")
        } footer: {
            Text("The new chord lasts until the next chord. A chord already sounding there is split. Notes are not changed; use Change Chord to move them.")
        }
    }

    private func position(_ tick: Int) -> String {
        let ts = c.timeSignature
        let beatTicks = ts.measureTicks / max(1, ts.beats)
        let beat = (tick % ts.measureTicks) / max(1, beatTicks) + 1
        return "Bar \(tick / ts.measureTicks + 1)" + (beat == 1 ? "" : ", beat \(beat)")
    }

    /// Starts "Add a chord" at the edit cursor (or the selected note) when there is one.
    private func startAtCursor() {
        let tick = session.cursor?.tick ?? session.selectedNote?.start
        guard let tick else { return }
        let ts = c.timeSignature
        addBar = min(max(1, tick / ts.measureTicks + 1), max(1, c.barCount))
        addBeat = min(max(1, (tick % ts.measureTicks) / max(1, ts.measureTicks / max(1, ts.beats)) + 1), max(1, ts.beats))
    }
}

/// Replaces the song's chords with a progression, fitting the melody bar by bar.
struct ReplaceProgressionForm: View {
    let session: StudioSession
    @State private var progression = ChordProgression(symbols: [])
    @State private var melody: ChordChangeMelody = .follow
    @State private var report: String?
    @State private var loaded = false

    private var c: Composition { session.composition }

    var body: some View {
        ScrollViewReader { proxy in
        Form {
            Section {
                ProgressionBuilder(progression: $progression, key: c.key, scale: c.scale, bars: c.barCount,
                                   tempo: c.tempo, timeSignature: c.timeSignature)
            } header: {
                Text("New progression")
            }
            Section {
                Picker("Melody", selection: $melody) {
                    Text("Melody follows").tag(ChordChangeMelody.follow)
                    Text("Keep notes").tag(ChordChangeMelody.keep)
                }
                .pickerStyle(.segmented)
                Button {
                    var result: ChordChangeReport?
                    let symbols = progression.symbols, span = progression.barsPerChord
                    if session.edit({ result = try $0.setProgression(symbols, barsPerChord: span, melody: melody) }), let result {
                        report = melody == .follow
                            ? "Progression set (\(result.chordsChanged) chords). \(result.notesMoved) note\(result.notesMoved == 1 ? "" : "s") moved to fit the new chords. Undo restores it."
                            : "Progression set (\(result.chordsChanged) chords). Notes kept as they were."
                    }
                } label: {
                    Text("Apply to the whole song").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(progression.symbols.isEmpty)
                .accessibilityIdentifier("replaceProgressionApply")
                if let report {
                    Text(report).font(.footnote).foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("replaceProgressionReport")
                        .id("replaceProgressionReport")
                }
            } footer: {
                Text(melody == .follow
                     ? "Each note moves the shortest distance from the chord it was written over to the new chord of its bar. Notes in bars that had no chord stay."
                     : "Only the chords change.")
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: report) { _, new in
            if new != nil { withAnimation { proxy.scrollTo("replaceProgressionReport", anchor: .bottom) } }
        }
        }
        .background(Theme.background)
        .navigationTitle(c.chords.isEmpty ? "Set Progression" : "Replace Progression")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            progression = ChordProgression.reading(c.chords, bars: c.barCount, timeSignature: c.timeSignature)
                ?? ProgressionBuilder.starter(key: c.key, blues: c.genre == .blues || c.scale == .blues)
        }
    }
}
