import FWordCore
import SwiftUI

/// Keyboard-style chord pads for a key: the seven chords of the key with their Roman numerals,
/// and common chords borrowed from outside it. Used by the Generate screen and the Studio's
/// chord change sheet.
struct ChordPadGrid: View {
    let key: MusicKey
    let scale: ScaleType
    let sevenths: Bool
    /// The symbol to highlight (the chord being replaced), if any.
    var highlighted: String?
    let onTap: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 66), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("In \(key.displayName)").font(.caption).foregroundStyle(Theme.textSecondary)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(ChordPad.diatonic(key: key, scale: scale, sevenths: sevenths)) { pad($0) }
            }
            Text("Borrowed").font(.caption).foregroundStyle(Theme.textSecondary)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(ChordPad.borrowed(key: key, scale: scale)) { pad($0) }
            }
        }
        .padding(.vertical, 4)
    }

    private func pad(_ chord: ChordPad.PadChord) -> some View {
        let on = chord.symbol == highlighted
        return Button {
            onTap(chord.symbol)
        } label: {
            VStack(spacing: 2) {
                Text(chord.roman).font(.caption2.weight(.semibold)).foregroundStyle(on ? .white : Theme.textSecondary)
                Text(chord.symbol).font(.headline).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 10).fill(on ? Theme.accent : Theme.surfaceHigh))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.stroke))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(chord.symbol), \(chord.roman)")
        .accessibilityIdentifier("chordPad.\(chord.symbol)")
    }
}

/// A text field for any chord the parser reads (the same parser as the Chord Finder).
struct ChordTextEntry: View {
    var placeholder = "Type any chord, e.g. Asus2, G/B, E7#9"
    let onAdd: (String) -> Void
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField(placeholder, text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(add)
                    .accessibilityIdentifier("chordTextField")
                Button("Add", action: add)
                    .buttonStyle(.borderless)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("chordTextAdd")
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(Theme.warning)
            }
        }
    }

    private func add() {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        guard let info = ChordInfo(symbol: t) else {
            error = "“\(t)” is not a chord symbol F WORD can read."
            return
        }
        error = nil
        text = ""
        onAdd(info.symbol)
    }
}

/// The Generate screen's chord section: Auto (the generator picks the chords, previewed here)
/// or a progression built from the pads, a preset or typed chords. Tapping a pad plays it.
struct ChordProgressionSection: View {
    @Environment(AppModel.self) private var model
    @Binding var useCustom: Bool
    @Binding var progression: ChordProgression
    /// The request as it would be generated now (key, scale, genre, bars, time signature).
    let request: GenerationRequest

    private var cloud: Bool { model.settings.useCloudAI && model.settings.backendBaseURL != nil }

    var body: some View {
        Section {
            Picker("Chords", selection: $useCustom) {
                Text("Auto").tag(false)
                Text("Choose chords").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("chordSource")
            if useCustom {
                ProgressionBuilder(progression: $progression, key: request.key, scale: request.scale, bars: request.bars,
                                   tempo: request.tempo, timeSignature: request.timeSignature)
            } else {
                let bars = ChordPad.symbolsPerBar(LocalMelodyGenerator.plannedChords(for: request), bars: request.bars,
                                                  timeSignature: request.timeSignature)
                ProgressionStrip(symbols: bars, key: request.key, selected: nil, label: { "Bar \($0 + 1)" },
                                 onTap: { i in model.playback.previewChord(bars[i]) })
                    .accessibilityIdentifier("autoChords")
                ProgressionPlayButton(symbols: bars, barsPerChord: 1, tempo: request.tempo, timeSignature: request.timeSignature)
            }
        } header: {
            Text("Chords")
        } footer: {
            Text(footer)
        }
        .onChange(of: useCustom) { _, on in
            if on && progression.symbols.isEmpty {
                progression = ProgressionBuilder.starter(key: request.key, blues: request.genre == .blues || request.scale == .blues || request.style == .bluesLicks)
            }
        }
    }

    private var footer: String {
        if useCustom {
            return "The melody is written over these chords: chord tones on strong beats, and the notes a borrowed chord brings (Eb over Cm in C major) while it sounds."
                + (cloud ? " Cloud AI gets the same chords." : "")
        }
        return cloud
            ? "With Cloud AI the AI chooses its own chords; they appear above the score. The preview shows what the Local Generator would use."
            : "The Local Generator uses these chords for this genre, mood and key. They appear above the score and play on the keyboard pad."
    }
}

/// Form rows to build a progression: the chords so far (tap one to replace or remove it), how
/// many bars each lasts, keyboard pads, presets and a field for any chord. Put it in a Section.
struct ProgressionBuilder: View {
    @Environment(AppModel.self) private var model
    @Binding var progression: ChordProgression
    let key: MusicKey
    let scale: ScaleType
    let bars: Int
    let tempo: Int
    let timeSignature: TimeSignature

    @State private var sevenths = false
    @State private var selected: Int?
    @State private var limitNote = false

    var body: some View {
        if progression.symbols.isEmpty {
            Label("Tap pads below to build a progression.", systemImage: "pianokeys")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
        } else {
            ProgressionStrip(symbols: progression.symbols, key: key, selected: selected, label: { "\($0 + 1)" }, onTap: { i in
                selected = selected == i ? nil : i
                model.playback.previewChord(progression.symbols[i])
            })
            .accessibilityIdentifier("progressionStrip")
            HStack(spacing: 18) {
                ProgressionPlayButton(symbols: progression.symbols, barsPerChord: progression.barsPerChord, tempo: tempo, timeSignature: timeSignature)
                Spacer()
                Button(selected == nil ? "Remove last" : "Remove", systemImage: "delete.left") { remove() }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("progressionRemove")
                Button("Clear", role: .destructive) { progression.symbols = []; selected = nil }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("progressionClear")
            }
            .font(.subheadline)
            if let i = selected {
                Text("Tap a pad to replace chord \(i + 1). Tap the chord again to add at the end instead.")
                    .font(.footnote).foregroundStyle(Theme.accent)
            }
        }
        Stepper("Each chord: \(progression.barsPerChord) bar\(progression.barsPerChord == 1 ? "" : "s")",
                value: $progression.barsPerChord, in: ChordProgression.barsPerChordRange)
            .accessibilityIdentifier("barsPerChord")
        if !progression.symbols.isEmpty { Text(coverage).font(.footnote).foregroundStyle(Theme.textSecondary) }
        Toggle("7th chords", isOn: $sevenths)
        ChordPadGrid(key: key, scale: scale, sevenths: sevenths,
                     highlighted: selected.flatMap { progression.symbols.indices.contains($0) ? progression.symbols[$0] : nil },
                     onTap: { symbol in
                         model.playback.previewChord(symbol)
                         place(symbol)
                     })
        if limitNote {
            Text("A progression holds up to \(ChordProgression.lengthRange.upperBound) chords; it repeats to fill the song.")
                .font(.footnote).foregroundStyle(Theme.warning)
        }
        Menu {
            ForEach(ChordPad.presets(for: key.mode)) { preset in
                Button(preset.name) { apply(preset) }
            }
        } label: {
            Label("Progression presets", systemImage: "list.bullet.rectangle")
        }
        .accessibilityIdentifier("progressionPresets")
        ChordTextEntry { symbol in place(symbol) }
    }

    /// A first progression for a key: a preset (the 12-bar blues for blues).
    static func starter(key: MusicKey, blues: Bool) -> ChordProgression {
        let presets = ChordPad.presets(for: key.mode)
        let preset = (blues ? presets.first { $0.name.localizedCaseInsensitiveContains("blues") } : nil) ?? presets.first
        return ChordProgression(symbols: preset?.romans.compactMap { ChordPad.resolve(roman: $0, key: key) } ?? [], barsPerChord: 1)
    }

    private var coverage: String {
        let span = progression.symbols.count * progression.barsPerChord
        if span == bars { return "\(span) bars: covers the whole song once." }
        if span < bars { return "\(span) bars, repeated to fill \(bars) bars." }
        return "\(span) bars, but the song has \(bars): only the first \(bars) are used."
    }

    private func place(_ symbol: String) {
        if let i = selected, progression.symbols.indices.contains(i) {
            progression.symbols[i] = symbol
            selected = nil
            return
        }
        guard progression.symbols.count < ChordProgression.lengthRange.upperBound else { limitNote = true; return }
        limitNote = false
        progression.symbols.append(symbol)
    }

    private func remove() {
        if let i = selected, progression.symbols.indices.contains(i) {
            progression.symbols.remove(at: i)
        } else if !progression.symbols.isEmpty {
            progression.symbols.removeLast()
        }
        selected = nil
        limitNote = false
    }

    private func apply(_ preset: ChordPad.Preset) {
        progression.symbols = preset.romans.compactMap { ChordPad.resolve(roman: $0, key: key) }
        progression.barsPerChord = 1
        selected = nil
        limitNote = false
    }
}

/// Plays a progression on the keyboard pad at the song's tempo (each chord 0.8–4 s, first 16).
struct ProgressionPlayButton: View {
    @Environment(AppModel.self) private var model
    let symbols: [String]
    let barsPerChord: Int
    let tempo: Int
    let timeSignature: TimeSignature

    var body: some View {
        if model.playback.isPreviewingProgression {
            Button("Stop", systemImage: "stop.fill") { model.playback.stopPreview() }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("progressionPlay")
        } else {
            Button("Play chords", systemImage: "play.fill") {
                let ts = timeSignature
                let barSeconds = 60.0 / Double(max(1, tempo)) * Double(ts.beats) * 4.0 / Double(ts.beatUnit)
                let seconds = min(4.0, max(0.8, barSeconds * Double(barsPerChord)))
                model.playback.previewProgression(Array(symbols.prefix(16)), secondsPerChord: seconds)
            }
            .buttonStyle(.borderless)
            .disabled(symbols.isEmpty)
            .accessibilityIdentifier("progressionPlay")
        }
    }
}

/// A row of chord chips with their Roman numerals; scrolls sideways for long progressions.
struct ProgressionStrip: View {
    let symbols: [String]
    let key: MusicKey
    let selected: Int?
    let label: (Int) -> String
    let onTap: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { i, symbol in
                    Button {
                        onTap(i)
                    } label: {
                        VStack(spacing: 1) {
                            Text(label(i)).font(.caption2).foregroundStyle(Theme.textSecondary)
                            Text(symbol).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(ChordPad.roman(of: symbol, key: key) ?? " ").font(.caption2).foregroundStyle(Theme.mutedBlue)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(i == selected ? Theme.accent : Theme.surface))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.stroke))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("progressionChord.\(i)")
                }
            }
            .padding(.vertical, 2)
        }
    }
}
