import FWordCore
import SwiftUI

struct GenerateView: View {
    @Environment(AppModel.self) private var model
    @State private var request = GenerationRequest()
    @State private var keyKind: KeyKind = .minor
    @State private var lengthChoice: LengthChoice = .eight
    @State private var customBars = 12
    @State private var useCustomTuning = false
    @State private var customTuning: [Int] = Tuning.standard.openStrings
    @State private var loaded = false
    @State private var mode: Mode = .parameters
    /// "“Title” by Author on YouTube" when the settings came from a link.
    @State private var inspiration: String?
    /// "Choose chords" on the chord pad; off = Auto (the generator picks the chords).
    @State private var customChords = false
    @State private var progression = ChordProgression(symbols: [])

    enum Mode: String, CaseIterable, Identifiable { case parameters = "Parameters", audio = "Audio", link = "Link"; var id: String { rawValue } }

    enum KeyKind: String, CaseIterable, Identifiable { case major = "Major", minor = "Minor Keys", custom = "Custom"; var id: String { rawValue } }
    enum LengthChoice: Int, CaseIterable, Identifiable { case four = 4, eight = 8, sixteen = 16, thirtyTwo = 32, custom = 0; var id: Int { rawValue } }

    var body: some View {
        NavigationStack {
            Group {
                switch mode {
                case .parameters: parametersForm
                case .audio: AudioTranscribeView()
                case .link: LinkInspirationView(onApply: applyLink)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Generate")
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Theme.background)
                .accessibilityIdentifier("generateMode")
            }
            .alert("Generation failed", isPresented: Binding(get: { model.generationError != nil }, set: { if !$0 { model.generationError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.generationError ?? "")
            }
            .onAppear(perform: loadLastRequest)
        }
    }

    private func applyLink(_ info: BackendClient.LinkInfo) {
        let oldKey = request.key
        info.suggestion.apply(to: &request)
        moveChords(from: oldKey)
        keyKind = MusicKey.majorPresets.contains(request.key) ? .major : (MusicKey.minorPresets.contains(request.key) ? .minor : .custom)
        let title = info.metadata.title.map { "“\($0)”" } ?? "a \(info.metadata.platform) link"
        inspiration = [title, info.metadata.author.map { "by \($0)" }, "on \(info.metadata.platform)"].compactMap { $0 }.joined(separator: " ")
        mode = .parameters
    }

    private var parametersForm: some View {
            Form {
                if let inspiration {
                    Section {
                        Label("Settings suggested from \(inspiration). Adjust anything, then generate a new melody.", systemImage: "link")
                            .font(.footnote)
                        Button("Clear link", role: .destructive) { self.inspiration = nil }
                            .font(.footnote)
                    }
                }
                Section {
                    Picker("Player Influence", selection: influenceBinding) {
                        Text("None").tag(PlayerInfluence?.none)
                        ForEach(PlayerInfluence.allCases) { inf in
                            Text("\(inf.displayName) · \(inf.inspiredBy)").tag(Optional(inf))
                        }
                    }
                    .accessibilityIdentifier("influencePicker")
                    if let influence = request.influence {
                        Text(influence.traits)
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                            .accessibilityIdentifier("influenceTraits")
                    }
                } header: {
                    Text("Phrasing")
                } footer: {
                    if request.influence != nil {
                        Text("Picking an influence also sets a matching genre, mood, style, scale, guitar and tempo; change any of them below. It shapes note choice, rhythm and techniques of a new melody. It does not copy or imitate actual songs or solos, and the players are not affiliated with F WORD.")
                    }
                }

                Section("Style") {
                    Picker("Genre", selection: $request.genre) {
                        ForEach(Genre.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Mood", selection: $request.mood) {
                        ForEach(Mood.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Melody Style", selection: $request.style) {
                        ForEach(MelodyStyle.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Difficulty", selection: $request.difficulty) {
                        ForEach(Difficulty.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Key & Scale") {
                    Picker("Key type", selection: $keyKind) {
                        ForEach(KeyKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    switch keyKind {
                    case .major:
                        Picker("Key", selection: keyBinding) {
                            ForEach(MusicKey.majorPresets, id: \.self) { Text($0.displayName).tag($0) }
                        }
                    case .minor:
                        Picker("Key", selection: keyBinding) {
                            ForEach(MusicKey.minorPresets, id: \.self) { Text($0.displayName).tag($0) }
                        }
                    case .custom:
                        Picker("Root", selection: rootBinding) {
                            ForEach(0..<12, id: \.self) { pc in
                                Text(PitchSpeller.name(pitchClass: pc, preferFlats: [1, 3, 8, 10].contains(pc) && request.key.mode == .major)).tag(pc)
                            }
                        }
                        Picker("Mode", selection: modeBinding) {
                            ForEach(KeyMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("Scale", selection: $request.scale) {
                        ForEach(ScaleType.allCases) { Text($0.displayName).tag($0) }
                    }
                }

                ChordProgressionSection(useCustom: $customChords, progression: $progression, request: effectiveRequest)

                Section("Rhythm") {
                    VStack(alignment: .leading) {
                        HStack {
                            Text("Tempo")
                            Spacer()
                            Text("\(request.tempo) BPM").monospacedDigit().foregroundStyle(Theme.accent)
                        }
                        Slider(value: tempoBinding, in: 40...220, step: 1)
                    }
                    Stepper("Fine tune: \(request.tempo) BPM", value: $request.tempo, in: 40...220)
                    Picker("Time Signature", selection: $request.timeSignature) {
                        ForEach(TimeSignature.presets, id: \.self) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Picker("Length", selection: $lengthChoice) {
                        Text("4").tag(LengthChoice.four)
                        Text("8").tag(LengthChoice.eight)
                        Text("16").tag(LengthChoice.sixteen)
                        Text("32").tag(LengthChoice.thirtyTwo)
                        Text("Custom").tag(LengthChoice.custom)
                    }
                    .pickerStyle(.segmented)
                    if lengthChoice == .custom {
                        Stepper("\(customBars) bars", value: $customBars, in: 1...64)
                    }
                }

                Section("Guitar") {
                    Picker("Guitar Type", selection: $request.guitarType) {
                        ForEach(GuitarType.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("Tuning", selection: tuningChoice) {
                        ForEach(Tuning.presets) { Text($0.name).tag($0.id) }
                        Text("Custom Tuning").tag("custom")
                    }
                    if useCustomTuning {
                        CustomTuningEditor(strings: $customTuning)
                    }
                    Picker("Capo", selection: $request.capo) {
                        Text("None").tag(0)
                        ForEach(1...12, id: \.self) { Text("Fret \($0)").tag($0) }
                    }
                }

                Section {
                    Label(model.generationModeDescription, systemImage: model.settings.useCloudAI && model.settings.backendBaseURL != nil ? "sparkles" : "cpu")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                } footer: {
                    Text("Melodies are new compositions made for these settings: a single guitar line, no drums, bass, keys or vocals. The result is editable notation, not an audio file.")
                }
            }
            .scrollContentBackground(.hidden)
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task { await generate() }
                } label: {
                    if model.isGenerating {
                        HStack(spacing: 10) { ProgressView().tint(.white); Text("COMPOSING…") }
                    } else {
                        Text("GENERATE MELODY")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !model.isGenerating && canGenerate))
                .disabled(model.isGenerating || !canGenerate)
                .overlay(alignment: .top) {
                    if model.isGenerating && model.settings.useCloudAI && model.settings.backendBaseURL != nil {
                        Text("Cloud AI is composing — this can take a minute or two.")
                            .font(.caption2).foregroundStyle(Theme.textSecondary)
                            .offset(y: -18)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
    }

    private var tuningIsValid: Bool { !useCustomTuning || Tuning.custom(customTuning).isValid }
    /// A custom tuning must be playable, and "Choose chords" needs at least one chord.
    private var canGenerate: Bool { tuningIsValid && (!customChords || !progression.symbols.isEmpty) }

    /// The request as it would be generated now (used for the chord pad and its Auto preview).
    private var effectiveRequest: GenerationRequest {
        var r = request
        r.bars = lengthChoice == .custom ? customBars : lengthChoice.rawValue
        r.tuning = useCustomTuning ? Tuning.custom(customTuning) : r.tuning
        r.chordProgression = customChords && !progression.symbols.isEmpty ? progression : nil
        return r
    }

    /// Keeps a chosen progression in step when the key changes (each chord keeps its numeral).
    private func moveChords(from oldKey: MusicKey) {
        guard oldKey != request.key, !progression.symbols.isEmpty else { return }
        progression = progression.transposed(from: oldKey, to: request.key)
    }

    private func loadLastRequest() {
        guard !loaded else { return }
        loaded = true
        request = model.lastRequest
        keyKind = MusicKey.majorPresets.contains(request.key) ? .major : (MusicKey.minorPresets.contains(request.key) ? .minor : .custom)
        lengthChoice = LengthChoice(rawValue: request.bars) ?? .custom
        customBars = request.bars
        useCustomTuning = request.tuning.id == "custom"
        customTuning = request.tuning.openStrings
        if let p = request.chordProgression, !p.symbols.isEmpty {
            progression = p
            customChords = true
        }
        request.chordProgression = nil
    }

    private func generate() async {
        model.playback.stopPreview()
        var r = effectiveRequest
        r.seed = nil
        await model.generate(r, inspiration: inspiration)
    }

    // MARK: Bindings

    private var tempoBinding: Binding<Double> {
        Binding(get: { Double(request.tempo) }, set: { request.tempo = Int($0.rounded()) })
    }

    private var influenceBinding: Binding<PlayerInfluence?> {
        Binding(get: { request.influence }, set: { influence in
            guard let influence else { request.influence = nil; return }
            let oldKey = request.key
            request = influence.applySuggestions(to: request)
            moveChords(from: oldKey)
            keyKind = MusicKey.majorPresets.contains(request.key) ? .major : (MusicKey.minorPresets.contains(request.key) ? .minor : .custom)
        })
    }

    private var keyBinding: Binding<MusicKey> {
        Binding(get: { request.key }, set: { setKey($0) })
    }

    private var rootBinding: Binding<Int> {
        Binding(get: { request.key.tonic }, set: { setKey(MusicKey(tonic: $0, mode: request.key.mode)) })
    }

    private var modeBinding: Binding<KeyMode> {
        Binding(get: { request.key.mode }, set: { setKey(MusicKey(tonic: request.key.tonic, mode: $0)) })
    }

    private func setKey(_ k: MusicKey) {
        let oldKey = request.key
        request.key = k
        moveChords(from: oldKey)
        // Keep the scale compatible with the key's mode.
        if request.scale.impliedMode != k.mode { request.scale = k.mode == .major ? .major : .minor }
    }

    private var tuningChoice: Binding<String> {
        Binding(get: { useCustomTuning ? "custom" : request.tuning.id }, set: { id in
            if id == "custom" {
                useCustomTuning = true
            } else if let t = Tuning.presets.first(where: { $0.id == id }) {
                useCustomTuning = false
                request.tuning = t
            }
        })
    }
}

/// Six pickers, lowest string first.
struct CustomTuningEditor: View {
    @Binding var strings: [Int]
    var body: some View {
        ForEach(0..<6, id: \.self) { i in
            Picker("String \(6 - i)", selection: Binding(get: { strings[i] }, set: { strings[i] = $0 })) {
                ForEach(28...76, id: \.self) { midi in Text(PitchSpeller.name(midi: midi)).tag(midi) }
            }
        }
        if !Tuning.custom(strings).isValid {
            Label("Each string must be higher than the one below it.", systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(Theme.warning)
        }
    }
}
