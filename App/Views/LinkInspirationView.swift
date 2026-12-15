import FWordCore
import SwiftUI

/// Paste a YouTube / TikTok / Spotify / SoundCloud / Vimeo / Instagram link and get suggested
/// settings (genre, mood, key, tempo…) for a NEW melody with a similar feel. The server reads only
/// the link's public title and author; the audio is never downloaded.
struct LinkInspirationView: View {
    @Environment(AppModel.self) private var model
    let onApply: (BackendClient.LinkInfo) -> Void
    @State private var link = ""
    @State private var describe = ""
    @State private var loading = false
    @State private var info: BackendClient.LinkInfo?
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                TextField("https://youtu.be/…", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("linkField")
                TextField("Optional: describe it (e.g. slow sad acoustic intro)", text: $describe, axis: .vertical)
                    .lineLimit(1...3)
                Button {
                    Task { await lookUp() }
                } label: {
                    if loading {
                        HStack { ProgressView(); Text("Asking the AI…") }
                    } else {
                        Label("Suggest settings", systemImage: "sparkles")
                    }
                }
                .disabled(loading || link.trimmingCharacters(in: .whitespaces).isEmpty || model.backendClient == nil)
                .accessibilityIdentifier("suggestFromLink")
                if model.backendClient == nil {
                    Label(model.serverUnavailableReason + " Link inspiration uses the F WORD server.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.warning)
                }
            } header: {
                Text("Link")
            } footer: {
                Text("Supported: YouTube, TikTok, Spotify, SoundCloud, Vimeo and Instagram. Only the link's public title and author are read — the audio is not downloaded or analysed, so the suggestion is an informed guess. The melody you then generate is new, not a copy.")
            }

            if let info {
                Section("Suggestion") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.metadata.title ?? "Untitled link").font(.headline)
                        Text([info.metadata.author, info.metadata.platform].compactMap { $0 }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                    let s = info.suggestion
                    LabeledContent("Genre", value: Genre(rawValue: s.genre)?.displayName ?? s.genre)
                    LabeledContent("Mood", value: Mood(rawValue: s.mood)?.displayName ?? s.mood)
                    LabeledContent("Melody style", value: MelodyStyle(rawValue: s.style)?.displayName ?? s.style)
                    LabeledContent("Key", value: "\(s.key.root) \(s.key.mode)")
                    LabeledContent("Scale", value: ScaleType(rawValue: s.scale)?.displayName ?? s.scale)
                    LabeledContent("Tempo", value: "\(s.bpm) BPM · \(s.timeSignature.beats)/\(s.timeSignature.beatUnit)")
                    LabeledContent("Confidence", value: s.confidence.capitalized)
                    Text(s.reasoning).font(.footnote)
                    Text(info.note).font(.footnote).foregroundStyle(Theme.textSecondary)
                    Button {
                        onApply(info)
                    } label: {
                        Label("Use these settings", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .accessibilityIdentifier("useLinkSettings")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .alert("Link lookup failed", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    private func lookUp() async {
        guard let client = model.backendClient else { return }
        loading = true
        defer { loading = false }
        info = nil
        do {
            info = try await client.linkInfo(url: link.trimmingCharacters(in: .whitespacesAndNewlines),
                                             description: describe.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            errorText = describeError(error)
        }
    }
}
