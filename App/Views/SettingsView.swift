import FWordCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    @State private var urlText = ""
    @State private var tokenText = ""
    @State private var hasToken = false
    @State private var testState: TestState = .idle

    enum TestState: Equatable {
        case idle, testing
        case ok(String)
        case failed(String)
    }

    var body: some View {
        let settings = model.settings
        NavigationStack {
            Form {
                Section {
                    Toggle("Use Cloud AI", isOn: Binding(get: { settings.useCloudAI }, set: { settings.setUseCloudAI($0) }))
                    // verbatim: a LocalizedStringKey would turn the example URL into a blue link.
                    TextField("Server address", text: $urlText, prompt: Text(verbatim: "https://your-fword-server.example.com"))
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { settings.setBackendURL(urlText) }
                    if !urlText.isEmpty && urlText != settings.backendURL {
                        Button("Save server address") { settings.setBackendURL(urlText); testState = .idle }
                    }
                    if !urlText.isEmpty && settings.backendBaseURL == nil && urlText == settings.backendURL {
                        Text("Enter a full address starting with https://").font(.caption).foregroundStyle(Theme.warning)
                    }
                    SecureField(hasToken ? "Access token saved (enter to replace)" : "Server access token (optional)", text: $tokenText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !tokenText.isEmpty {
                        Button("Save token to Keychain") {
                            settings.accessToken = tokenText
                            tokenText = ""
                            hasToken = true
                        }
                    }
                    if hasToken {
                        Button("Remove saved token", role: .destructive) {
                            settings.accessToken = nil
                            hasToken = false
                        }
                    }
                    testRow
                } header: {
                    Text("AI Generator")
                } footer: {
                    Text("Cloud AI runs on your own F WORD server (see docs/BACKEND.md). The Anthropic API key lives only on that server — never in this app. The optional access token is your server's own password, stored in the iOS Keychain.\n\nWhen Cloud AI is off, not configured or unreachable, F WORD uses its Local Generator: an offline, rule-based algorithm. Songs always show which one made them.")
                }

                Section {
                    Toggle("Match the song's guitar", isOn: Binding(get: { settings.voiceFollowsGuitar }, set: {
                        settings.setVoiceFollowsGuitar($0); model.syncVoice()
                    }))
                    if !settings.voiceFollowsGuitar {
                        Picker("Guitar voice", selection: Binding(get: { settings.defaultVoice }, set: {
                            settings.setDefaultVoice($0); model.syncVoice()
                        })) {
                            ForEach(GuitarVoice.allCases) { Text($0.displayName).tag($0) }
                        }
                    }
                    Picker("Count-in", selection: Binding(get: { settings.countInBars }, set: {
                        settings.setCountInBars($0); model.playback.setCountInBars($0)
                    })) {
                        Text("Off").tag(0)
                        Text("1 bar").tag(1)
                        Text("2 bars").tag(2)
                    }
                    LabeledSlider(title: "Metronome volume", value: Binding(get: { settings.metronomeVolume }, set: {
                        settings.setMetronomeVolume($0); model.playback.setMetronomeVolume($0)
                    }), range: 0...1, format: { "\(Int($0 * 100))%" })
                    Toggle("Auto-scroll with playhead", isOn: Binding(get: { settings.autoScroll }, set: { settings.setAutoScroll($0) }))
                } header: {
                    Text("Playback defaults")
                } footer: {
                    Text(settings.voiceFollowsGuitar
                         ? "Each song plays with the sound of its guitar type: Overdrive Electric Guitar sounds overdriven, Classical Nylon sounds like nylon, and so on. Change a song's guitar in Song Settings, or try another sound for one song in the playback sheet (the slider button in the Studio)."
                         : "Every song plays with the voice chosen here. A sound picked in the playback sheet applies to that song only.")
                }

                Section("Score") {
                    LabeledSlider(title: "Score size", value: Binding(get: { settings.scoreZoom }, set: { settings.setScoreZoom($0) }),
                                  range: 0.75...1.5, step: 0.05, format: { "\(Int(($0 * 100).rounded()))%" })
                }

                Section("About") {
                    LabeledContent("App", value: "F WORD by Ojanlody")
                    LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–")
                    NavigationLink("Licenses & credits") { LicensesView() }
                    NavigationLink("How F WORD works") { AboutView() }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Settings")
            .onAppear {
                urlText = settings.backendURL
                hasToken = settings.accessToken != nil
            }
        }
    }

    @ViewBuilder
    private var testRow: some View {
        HStack {
            Button("Test connection") { Task { await test() } }
                .disabled(model.settings.backendBaseURL == nil || testState == .testing)
            Spacer()
            switch testState {
            case .idle: EmptyView()
            case .testing: ProgressView()
            case .ok(let text): Label(text, systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
            case .failed(let text): Label(text, systemImage: "xmark.octagon.fill").font(.caption).foregroundStyle(Theme.warning)
            }
        }
    }

    private func test() async {
        guard let url = model.settings.backendBaseURL else { return }
        testState = .testing
        do {
            let health = try await BackendClient(baseURL: url, accessToken: model.settings.accessToken).health()
            if let v = health.contractVersion, v != AIContract.version {
                testState = .failed("Server speaks contract v\(v), app needs v\(AIContract.version)")
            } else {
                testState = .ok("Connected\(health.model.map { " · \($0)" } ?? "")")
            }
        } catch {
            testState = .failed(error.localizedDescription)
        }
    }
}

struct LicensesView: View {
    private let ofl = Self.bundledText("Bravura-OFL")
    private let basicPitch = Self.bundledText("basic-pitch-LICENSE")

    static let openUnmixLicense = """
MIT License

Copyright (c) 2019 Inria (Fabian-Robert Stöter, Antoine Liutkus)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""

    private static func bundledText(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "License file missing from the app bundle." }
        return text
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                block("Bravura music font", """
                Notation symbols are drawn with Bravura by Steinberg Media Technologies GmbH, \
                licensed under the SIL Open Font License 1.1 (full text below). The font is bundled unmodified.
                """)
                block("Note detection (basic-pitch)", """
                Recording and audio import read notes on the iPhone with the model weights of basic-pitch \
                by Spotify (Copyright 2022 Spotify AB), licensed under the Apache License 2.0 (notice and \
                full text below). The weights are bundled unmodified; the code that runs them was written for F WORD.
                """)
                block("Vocal removal (Open-Unmix)", """
                In Full band mode the singer is taken out on the iPhone with the umxhq vocals model of \
                Open-Unmix by Inria (Fabian-Robert Stöter, Antoine Liutkus), licensed under the MIT License \
                (full text below). The weights are converted to half precision for the app; the code that \
                runs them was written for F WORD.
                """)
                block("Guitar sound", """
                F WORD contains no recorded samples and no SoundFont. Every guitar voice is produced \
                in real time by F WORD's own physical-modelling synthesizer (an extended Karplus–Strong \
                string model), written for this app.
                """)
                block("Other code", """
                F WORD uses only Apple system frameworks (SwiftUI, SwiftData, AVFoundation, CoreText, \
                Security). There are no third-party Swift packages.
                """)
                block("Music", """
                Melodies are newly generated, either by the on-device rule-based Local Generator or by \
                Claude on your own server, which is instructed to write original material and not to \
                reproduce existing songs.
                """)
                Text("SIL Open Font License 1.1").font(.headline)
                Text(ofl).font(.system(.caption, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                Text("Open-Unmix: MIT License").font(.headline)
                Text(Self.openUnmixLicense).font(.system(.caption, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
                Text("basic-pitch: NOTICE and Apache License 2.0").font(.headline)
                Text(basicPitch).font(.system(.caption, design: .monospaced)).foregroundStyle(Theme.textSecondary)
                    .textSelection(.enabled)
            }
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("Licenses")
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(Theme.textSecondary)
        }
    }
}

struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("One melody, one guitar").font(.title3.weight(.bold))
                Text("F WORD writes single-line guitar melodies — no drums, bass, chords or vocals. Every song is note data (pitch, timing, string, fret and technique), not audio, so it can be edited, played, practised and exported.")
                Text("Score and TAB are one").font(.title3.weight(.bold))
                Text("The standard notation and the tablature are drawn from the same notes. Change a pitch on the staff and the fret moves; change a fret in the TAB and the pitch follows.")
                Text("Playable fingering").font(.title3.weight(.bold))
                Text("Pitches are placed on the neck by a fingering search that keeps your hand in position, limits long jumps in fast passages, keeps hammer-ons, pull-offs and slides on one string, respects tuning, capo and difficulty, and moves out-of-range notes by an octave (with a warning) so the key stays the same.")
                Text("Two generators").font(.title3.weight(.bold))
                Text("Cloud AI (Claude, through your own server) or the Local Generator (offline, rule-based). The source is shown on every song.")
            }
            .foregroundStyle(.white)
            .padding()
        }
        .background(Theme.background)
        .navigationTitle("How it works")
    }
}
