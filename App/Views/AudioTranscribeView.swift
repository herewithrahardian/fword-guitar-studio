import FWordCore
import SwiftUI
import UniformTypeIdentifiers

/// Record or import audio and turn the melody into editable notation + TAB.
/// Solo guitar, voice and the lead line of a full band are transcribed on the iPhone; a full band
/// can also go to the F WORD server, which separates the guitar stem first (more accurate).
struct AudioTranscribeView: View {
    @Environment(AppModel.self) private var model
    @State private var recorder = AudioRecorder()
    @State private var source: AudioSourceKind = .guitar
    @State private var detectTempo = true
    @State private var fixedTempo = 100
    @State private var timeSignature: TimeSignature = .fourFour
    @State private var guitarType: GuitarType = .cleanElectric
    @State private var tuning: Tuning = .standard
    @State private var fitToRange = true
    @State private var stem = "guitar"
    /// Full band: transcribe on the F WORD server (stem separation) instead of on this iPhone.
    @State private var fullSongOnServer = false
    @State private var importing = false
    @State private var working: String?
    @State private var errorText: String?
    @State private var result: TranscriptionResult?
    @State private var resultDetail = ""
    @State private var resultTitle = ""
    @State private var job: Task<Void, Never>?

    private let service = TranscriptionService()

    var body: some View {
        Form {
            Section {
                Picker("Source", selection: $source) {
                    Text("Guitar").tag(AudioSourceKind.guitar)
                    Text("Voice").tag(AudioSourceKind.voice)
                    Text("Full band").tag(AudioSourceKind.fullSong)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("audioSource")
                .onChange(of: source) { _, new in
                    if recorder.state == .recording { recorder.stop() }
                    if new == .fullSong { fullSongOnServer = model.backendClient != nil }
                }
            } header: {
                Text("What are you transcribing?")
            } footer: {
                Text(sourceFooter)
            }

            if source == .fullSong {
                fullSongSection
            }
            if source != .fullSong || !fullSongOnServer {
                recordSection
            }

            Section("Rhythm") {
                Toggle("Detect tempo automatically", isOn: $detectTempo)
                if !detectTempo {
                    Stepper("Tempo: \(fixedTempo) BPM", value: $fixedTempo, in: 40...220)
                }
                Picker("Time Signature", selection: $timeSignature) {
                    ForEach(TimeSignature.presets, id: \.self) { Text($0.displayName).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section("Guitar") {
                Picker("Guitar Type", selection: $guitarType) {
                    ForEach(GuitarType.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Tuning", selection: $tuning) {
                    ForEach(Tuning.presets) { Text($0.name).tag($0) }
                }
                if source == .guitar {
                    Toggle("Move into the guitar's range if needed", isOn: $fitToRange)
                }
            }

            if let working {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(working).font(.footnote)
                        Spacer()
                        Button("Cancel", role: .cancel) { job?.cancel(); job = nil; self.working = nil }
                    }
                }
            }

            if let result {
                resultSection(result)
            }

            Section {
                EmptyView()
            } footer: {
                Text("Transcription is automatic and not perfect: it gives you a starting point to check and fix in the Studio editor. Only transcribe recordings you have the right to use (your own playing, or songs for personal practice). The AI generator always writes new melodies.")
            }
        }
        .scrollContentBackground(.hidden)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { picked in
            switch picked {
            case .success(let url): startFile(url)
            case .failure(let error): errorText = error.localizedDescription
            }
        }
        .alert("Transcription failed", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
        .onChange(of: recorder.errorMessage) { _, message in if let message { errorText = message } }
        .onDisappear { if recorder.state == .recording { recorder.stop() } }
    }

    private var sourceFooter: String {
        switch source {
        case .guitar: "One guitar line. Notes are found on this iPhone by basic-pitch (Spotify's open note-detection model), offline. Ringing strings and overtones are cleaned up; chords become their strongest note."
        case .voice: "Sing, hum or whistle a melody. Notes are found on this iPhone by basic-pitch and moved into the guitar's range."
        case .fullSong: "A song or band recording with several instruments. F WORD follows the lead line (lead guitar) and ignores drums and bass as far as it can."
        }
    }

    // MARK: Sections

    private var recordSection: some View {
        Section("Audio") {
            VStack(spacing: 12) {
                HStack {
                    Text(recorder.state == .recording ? "Recording" : recorder.hasRecording ? "Recorded" : "Ready")
                        .font(.headline)
                    Spacer()
                    Text(timeString(recorder.elapsed)).monospacedDigit().foregroundStyle(Theme.textSecondary)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.surfaceHigh)
                        Capsule().fill(Theme.accent).frame(width: geo.size.width * recorder.level)
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
                Text(liveNoteText)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(recorder.livePitch == nil ? Theme.textSecondary : .white)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Current note \(liveNoteText)")
                Button {
                    if recorder.state == .recording {
                        recorder.stop()
                    } else {
                        result = nil
                        Task { await recorder.start() }
                    }
                } label: {
                    Label(recorder.state == .recording ? "Stop" : recorder.hasRecording ? "Record again" : "Record",
                          systemImage: recorder.state == .recording ? "stop.circle.fill" : "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(recorder.state == .recording ? .red : Theme.accent)
                .disabled(working != nil)
                .accessibilityIdentifier("recordButton")
            }
            .padding(.vertical, 6)
            if recorder.hasRecording {
                Button {
                    startRecording()
                } label: {
                    Label("Transcribe recording", systemImage: "waveform.badge.magnifyingglass")
                }
                .disabled(working != nil)
                .accessibilityIdentifier("transcribeRecording")
                Button("Discard recording", role: .destructive) { recorder.discard(); result = nil }
            }
            Button {
                importing = true
            } label: {
                Label("Import audio file…", systemImage: "square.and.arrow.down")
            }
            .disabled(working != nil || recorder.state == .recording)
            .accessibilityIdentifier("importAudioButton")
        }
    }

    private var fullSongSection: some View {
        Section {
            Picker("Process on", selection: $fullSongOnServer) {
                Text("This iPhone").tag(false)
                Text("F WORD server").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("fullSongProcessor")
            if fullSongOnServer {
                if model.backendClient == nil {
                    Label(model.serverUnavailableReason, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.warning)
                }
                Picker("Melody from", selection: $stem) {
                    Text("Lead guitar").tag("guitar")
                    Text("Vocals (sung melody)").tag("vocals")
                    Text("Other instruments").tag("other")
                    Text("Whole mix").tag("mix")
                }
                Button {
                    importing = true
                } label: {
                    Label("Choose a song file…", systemImage: "music.note.list")
                }
                .disabled(working != nil || model.backendClient == nil)
                .accessibilityIdentifier("importAudioButton")
            }
        } header: {
            Text("Full band")
        } footer: {
            if fullSongOnServer {
                Text("The file is uploaded to your F WORD server for this transcription only (up to 25 MB and 6 minutes). With Demucs installed the server separates a guitar stem, drops notes that leaked in from the singer or keys, removes strummed chords and keeps the lead line. Lead guitar never switches to the singer: a song without guitar gives a message instead. Rhythm and lead guitar share one stem, so the lead is picked by register and loudness. Without Demucs the server cannot remove vocals and says so with the result. Links to YouTube, Instagram, TikTok or Spotify cannot be transcribed: those services do not allow downloading their audio.")
            } else {
                Text("On this iPhone, without uploading: Open-Unmix (a vocal-separation network) first takes the singer out, then basic-pitch finds every note and F WORD keeps one line: bass notes and overtones are left out, strummed chords count for less and higher notes win close calls. Only the singer is removed: where a keyboard or another guitar is louder than the lead in the same register, F WORD follows that instead, and during guitar rests accompaniment notes can slip in. On test mixes of real lead guitar, the note accuracy (F1) was 77% with a singer and 56% with a whole band. The F WORD server with Demucs separates the guitar itself and is more accurate.")
            }
        }
    }

    private func resultSection(_ r: TranscriptionResult) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(resultTitle).font(.headline)
                Text("\(r.composition.notes.count) notes · \(r.composition.barCount) bars · \(r.estimatedKey.displayName)")
                    .font(.subheadline)
                Text(r.tempoWasEstimated ? "Tempo \(r.estimatedTempo) BPM (estimated)" : "Tempo \(r.estimatedTempo) BPM")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
                if r.octaveShift != 0 {
                    Text("Moved \(abs(r.octaveShift)) octave\(abs(r.octaveShift) == 1 ? "" : "s") \(r.octaveShift > 0 ? "up" : "down") to fit the guitar.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                Text(resultDetail).font(.footnote).foregroundStyle(Theme.textSecondary)
                ForEach(r.warnings, id: \.self) { w in
                    Label(w, systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.warning)
                }
            }
            if r.tempoWasEstimated {
                HStack {
                    Button("Half tempo (\(r.estimatedTempo / 2))") { retime(r, tempo: r.estimatedTempo / 2) }
                        .disabled(r.estimatedTempo / 2 < 40)
                    Spacer()
                    Button("Double tempo (\(r.estimatedTempo * 2))") { retime(r, tempo: r.estimatedTempo * 2) }
                        .disabled(r.estimatedTempo * 2 > 220)
                }
                .buttonStyle(.borderless)
                .font(.footnote)
            }
            Button {
                model.openTranscription(r, detail: resultDetail)
            } label: {
                Label("Open in Studio", systemImage: "music.quarternote.3").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .accessibilityIdentifier("openTranscription")
        } header: {
            Text("Result")
        } footer: {
            if r.tempoWasEstimated { Text("If the notes look twice as fast or slow as they should, try half or double tempo.") }
        }
    }

    // MARK: Actions

    private var liveNoteText: String {
        guard let p = recorder.livePitch else { return recorder.state == .recording ? "–" : " " }
        return PitchSpeller.name(midi: Int(p.rounded()))
    }

    private func timeString(_ t: TimeInterval) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }

    private func options(title: String, tempo: Int? = nil) -> TranscriptionOptions {
        TranscriptionOptions(title: title, source: source, tempo: tempo ?? (detectTempo ? nil : fixedTempo), timeSignature: timeSignature,
                             guitarType: guitarType, tuning: tuning, capo: 0, fitToGuitarRange: source != .guitar || fitToRange)
    }

    private func startRecording() {
        let samples = recorder.samples()
        let rate = recorder.sampleRate
        let service = service
        run(title: source == .voice ? "Sung Melody" : "Recorded Melody", message: "Finding the notes in your recording…") { opts in
            try await service.transcribeOnDevice(.samples(samples, sampleRate: rate), options: opts)
        }
    }

    private func startFile(_ picked: URL) {
        // Copy the file first: access to files outside the app ends when the picker closes.
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        let copy = FileManager.default.temporaryDirectory.appending(path: "import-\(UUID().uuidString).\(picked.pathExtension.isEmpty ? "audio" : picked.pathExtension)")
        do {
            try FileManager.default.copyItem(at: picked, to: copy)
        } catch {
            errorText = "The file could not be opened: \(error.localizedDescription)"
            return
        }
        let title = picked.deletingPathExtension().lastPathComponent.prefix(60).description
        let service = service
        if source == .fullSong && fullSongOnServer {
            guard let client = model.backendClient else { errorText = model.serverUnavailableReason; return }
            let stem = stem
            run(title: title, message: "Uploading and separating the song on the server… this can take a few minutes.", cleanup: copy) { opts in
                try await service.transcribeOnServer(fileURL: copy, stem: stem, client: client, options: opts).0
            }
        } else {
            run(title: title, message: source == .fullSong ? "Taking the singer out, finding the notes and following the lead line… about 10–40 seconds per minute of audio." : "Finding the notes…", cleanup: copy) { opts in
                try await service.transcribeOnDevice(.file(copy), options: opts)
            }
        }
    }

    private func run(title: String, message: String, cleanup: URL? = nil, _ work: @escaping @Sendable (TranscriptionOptions) async throws -> TranscriptionService.Outcome) {
        job?.cancel()
        result = nil
        working = message
        let opts = options(title: title)
        job = Task {
            defer { if let cleanup { try? FileManager.default.removeItem(at: cleanup) } }
            do {
                let outcome = try await work(opts)
                guard !Task.isCancelled else { return }
                result = outcome.result
                resultDetail = outcome.detail
                resultTitle = title
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { errorText = describeError(error) }
            }
            working = nil
        }
    }

    private func retime(_ r: TranscriptionResult, tempo: Int) {
        do {
            var opts = options(title: resultTitle, tempo: tempo)
            opts.source = r.composition.source.transcriptionInput ?? source
            result = try MelodyTranscriber.compose(r.rawNotes, options: opts, onDevice: r.composition.source.isOnDeviceTranscription)
        } catch {
            errorText = describeError(error)
        }
    }
}

extension GenerationSource {
    var transcriptionInput: AudioSourceKind? {
        switch self {
        case .transcription(_, let input): return input
        default: return nil
        }
    }
    var isOnDeviceTranscription: Bool {
        switch self {
        case .transcription(let onDevice, _): return onDevice
        default: return true
        }
    }
}
