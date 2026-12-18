import FWordCore
import SwiftUI

/// Play / pause / stop / restart / loop / metronome / tempo controls under the score.
struct TransportBar: View {
    @Binding var showSettings: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let playback = model.playback
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(positionText)
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .foregroundStyle(playback.isCountingIn ? Theme.warning : Theme.textSecondary)
                Spacer()
                if let session = model.session {
                    tempoControl(session)
                }
            }
            HStack(spacing: 0) {
                iconButton("backward.end.fill", "Restart from the beginning") { playback.restart() }
                iconButton("stop.fill", "Stop") { playback.stop() }
                Button { playback.togglePlay() } label: {
                    Image(systemName: playback.state == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .frame(width: 60, height: 60)
                        .background(Theme.accent, in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel(playback.state == .playing ? "Pause" : "Play")
                .frame(maxWidth: .infinity)
                toggleButton("repeat", "Loop", isOn: playback.loopEnabled) { playback.setLoopEnabled(!playback.loopEnabled) }
                toggleButton("metronome.fill", "Metronome", isOn: playback.metronome) { playback.setMetronome(!playback.metronome) }
                if !(model.session?.composition.chords.isEmpty ?? true) {
                    toggleButton("pianokeys", "Chord pad", isOn: playback.chordPad) { playback.setChordPad(!playback.chordPad) }
                }
                iconButton("slider.horizontal.3", "Playback settings") { showSettings = true }
            }
            if let error = playback.lastError {
                Text(error).font(.caption).foregroundStyle(Theme.warning)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface)
    }

    private var positionText: String {
        let playback = model.playback
        if playback.isCountingIn { return "COUNT-IN…" }
        guard let c = model.session?.composition else { return "" }
        let speed = playback.speed == 1 ? "" : String(format: " · %d%%", Int((playback.speed * 100).rounded()))
        let loop = playback.loopEnabled ? " · loop \(loopText(c))" : ""
        guard let tick = playback.currentTick else { return "Bar 1 / \(c.barCount)\(speed)\(loop)" }
        let bar = min(c.barCount, Int(tick) / c.timeSignature.measureTicks + 1)
        return "Bar \(bar) / \(c.barCount)\(speed)\(loop)"
    }

    private func loopText(_ c: Composition) -> String {
        guard let bars = model.playback.loopBars else { return "all" }
        return bars.count == 1 ? "bar \(bars.lowerBound + 1)" : "bars \(bars.lowerBound + 1)–\(bars.upperBound)"
    }

    private func tempoControl(_ session: StudioSession) -> some View {
        HStack(spacing: 4) {
            Button { session.edit { try $0.setTempo(session.composition.tempo - 1) } } label: {
                Image(systemName: "minus").frame(width: 30, height: 28)
            }
            .accessibilityLabel("Tempo down")
            Text("\(session.composition.tempo) BPM")
                .font(.system(.footnote, design: .rounded).weight(.bold))
                .monospacedDigit()
                .frame(minWidth: 72)
            Button { session.edit { try $0.setTempo(session.composition.tempo + 1) } } label: {
                Image(systemName: "plus").frame(width: 30, height: 28)
            }
            .accessibilityLabel("Tempo up")
        }
        .buttonRepeatBehavior(.enabled)
        .background(Theme.surfaceHigh, in: Capsule())
    }

    private func iconButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
        }
        .foregroundStyle(.white)
        .accessibilityLabel(label)
        .frame(maxWidth: .infinity)
    }

    private func toggleButton(_ symbol: String, _ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(isOn ? Theme.accentSoft : .clear, in: Circle())
                .foregroundStyle(isOn ? Theme.accent : .white)
        }
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .frame(maxWidth: .infinity)
    }
}

/// Speed, volume, voice, count-in, metronome and loop range.
struct PlaybackSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let playback = model.playback
        NavigationStack {
            Form {
                Section {
                    Picker("Guitar voice", selection: Binding(get: { playback.voice }, set: { model.pickVoiceForSong($0) })) {
                        ForEach(GuitarVoice.allCases) { Text($0.displayName).tag($0) }
                    }
                    LabeledSlider(title: "Volume", value: Binding(get: { playback.volume }, set: { playback.setVolume($0) }),
                                  range: 0...1, format: { "\(Int($0 * 100))%" })
                } header: {
                    Text("Sound")
                } footer: {
                    if let type = model.session?.composition.guitarType {
                        Text("This song is for \(type.displayName), so it normally plays with the \(type.defaultVoice.displayName) sound. A sound picked here stays for this song until its guitar type changes.")
                    }
                }
                Section("Speed") {
                    LabeledSlider(title: "Playback speed", value: Binding(get: { playback.speed }, set: { playback.setSpeed($0) }),
                                  range: 0.5...1.5, step: 0.05, format: { "\(Int(($0 * 100).rounded()))%" })
                    if let c = model.session?.composition {
                        Text("Plays at \(Int((Double(c.tempo) * playback.speed).rounded())) BPM. The song's tempo stays \(c.tempo) BPM.")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
                Section {
                    Toggle("Chord pad", isOn: Binding(get: { playback.chordPad }, set: { playback.setChordPad($0) }))
                    LabeledSlider(title: "Pad volume", value: Binding(get: { playback.padVolume }, set: { playback.setPadVolume($0) }),
                                  range: 0...1, format: { "\(Int($0 * 100))%" })
                } header: {
                    Text("Chord pad")
                } footer: {
                    Text("Plays the song's chords as a soft keyboard pad under the guitar, so you hear where the harmony goes. Songs without chords play the guitar only.")
                }
                Section("Count-in & metronome") {
                    Picker("Count-in", selection: Binding(get: { playback.countInBars }, set: { playback.setCountInBars($0) })) {
                        Text("Off").tag(0)
                        Text("1 bar").tag(1)
                        Text("2 bars").tag(2)
                    }
                    Toggle("Metronome while playing", isOn: Binding(get: { playback.metronome }, set: { playback.setMetronome($0) }))
                    LabeledSlider(title: "Click volume", value: Binding(get: { playback.metronomeVolume }, set: { playback.setMetronomeVolume($0) }),
                                  range: 0...1, format: { "\(Int($0 * 100))%" })
                }
                if let c = model.session?.composition {
                    Section {
                        Toggle("Loop", isOn: Binding(get: { playback.loopEnabled }, set: { playback.setLoopEnabled($0) }))
                        BarRangePicker(composition: c, bars: Binding(get: { playback.loopBars }, set: { playback.setLoopBars($0) }))
                    } header: {
                        Text("Loop selection")
                    } footer: {
                        Text("Playback covers only the selected bars; with Loop on it repeats them.")
                    }
                }
                Section {
                    Toggle("Auto-scroll with playhead", isOn: Binding(get: { model.settings.autoScroll }, set: { model.settings.setAutoScroll($0) }))
                }
            }
            .navigationTitle("Playback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Chooses a range of bars: the whole song, one song section, or custom start/end bars.
struct BarRangePicker: View {
    let composition: Composition
    @Binding var bars: Range<Int>?
    @State private var customChosen = false

    var body: some View {
        Picker("Play", selection: presetBinding) {
            Text("Whole song").tag("all")
            ForEach(composition.sections) { s in
                Text("\(s.kind.displayName) · bars \(s.startBar + 1)–\(s.endBar)").tag(s.id.uuidString)
            }
            Text("Custom bars").tag("custom")
        }
        if let range = bars {
            Stepper("From bar \(range.lowerBound + 1)", value: Binding(
                get: { range.lowerBound + 1 },
                set: { v in bars = (v - 1)..<max(v, range.upperBound) }
            ), in: 1...composition.barCount)
            Stepper("To bar \(range.upperBound)", value: Binding(
                get: { range.upperBound },
                set: { v in bars = min(range.lowerBound, v - 1)..<v }
            ), in: 1...composition.barCount)
        }
    }

    private var presetBinding: Binding<String> {
        Binding(
            get: {
                guard let range = bars else { return "all" }
                if customChosen { return "custom" }
                if let s = composition.sections.first(where: { $0.startBar == range.lowerBound && $0.endBar == range.upperBound }) {
                    return s.id.uuidString
                }
                return "custom"
            },
            set: { tag in
                customChosen = tag == "custom"
                switch tag {
                case "all": bars = nil
                case "custom": bars = bars ?? 0..<min(composition.barCount, 2)
                default:
                    if let s = composition.sections.first(where: { $0.id.uuidString == tag }) {
                        bars = s.startBar..<min(composition.barCount, s.endBar)
                    }
                }
            }
        )
    }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).monospacedDigit().foregroundStyle(Theme.textSecondary)
            }
            if let step {
                Slider(value: $value, in: range, step: step)
            } else {
                Slider(value: $value, in: range)
            }
        }
    }
}
