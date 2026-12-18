import FWordCore
import SwiftUI

/// Paste a YouTube / TikTok / Spotify / SoundCloud / Vimeo / Instagram link and get settings
/// (genre, mood, key, tempo…) for a NEW melody with a similar feel.
///
/// Works without a server: the phone reads the link's public title and author (oEmbed) and
/// F WORD's built-in keyword and artist rules turn them, and the user's description, into
/// settings, each with the rule that set it. That matching is not AI. With an F WORD server the
/// user can ask Claude instead. The audio is never downloaded.
struct LinkInspirationView: View {
    @Environment(AppModel.self) private var model
    /// The Generate settings now; only what the link tells us changes.
    let request: GenerationRequest
    let onApply: (GenerationRequest, String) -> Void

    @State private var link = ""
    @State private var describe = ""
    @State private var loading: Loading?
    @State private var local: Local?
    @State private var cloud: BackendClient.LinkInfo?
    @State private var errorText: String?

    enum Loading { case phone, ai }

    struct Local {
        var lookup: LinkLookup.Outcome?
        var suggestion: LinkStyleSuggestion
    }

    private var footer: String {
        let ai = model.backendClient != nil ? "Ask the AI uses the F WORD server instead. " : ""
        return "Supported: YouTube, TikTok, Spotify, SoundCloud, Vimeo and Instagram. The phone reads only the link's public title and author — the audio is not downloaded or analysed. F WORD's built-in keyword and artist list (not AI) turns them and your description into settings, and shows why. \(ai)The melody you then generate is new, not a copy."
    }

    private var trimmedLink: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedDescription: String { describe.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                TextField("https://youtu.be/…", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("linkField")
                TextField("Optional: describe it (e.g. slow sad acoustic, lagu galau)", text: $describe, axis: .vertical)
                    .lineLimit(1...3)
                    .accessibilityIdentifier("linkDescription")
                Button {
                    Task { await lookUpOnPhone() }
                } label: {
                    if loading == .phone {
                        HStack { ProgressView(); Text("Reading the link…") }
                    } else {
                        Label("Suggest settings", systemImage: "wand.and.stars")
                    }
                }
                .disabled(loading != nil || (trimmedLink.isEmpty && trimmedDescription.isEmpty))
                .accessibilityIdentifier("suggestFromLink")
                if model.backendClient != nil {
                    Button {
                        Task { await askAI() }
                    } label: {
                        if loading == .ai {
                            HStack { ProgressView(); Text("Asking the AI…") }
                        } else {
                            Label("Ask the AI instead (F WORD server)", systemImage: "sparkles")
                        }
                    }
                    .disabled(loading != nil || trimmedLink.isEmpty)
                    .accessibilityIdentifier("askAIFromLink")
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.warning)
                        .accessibilityIdentifier("linkError")
                }
            } header: {
                Text("Link")
            } footer: {
                Text(footer)
            }

            if let local { localSection(local) }
            if let cloud { cloudSection(cloud) }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
    }

    // MARK: On the phone

    @ViewBuilder
    private func localSection(_ result: Local) -> some View {
        let s = result.suggestion
        let after = s.applied(to: request)
        Section {
            if let lookup = result.lookup {
                VStack(alignment: .leading, spacing: 4) {
                    Text(lookup.metadata?.title ?? "No title").font(.headline)
                    Text([lookup.metadata?.author, lookup.source.platform].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("linkTitle")
                if let why = lookup.noDetails {
                    Label(why + (trimmedDescription.isEmpty ? " Describe the music in a few words above." : " Using your description."),
                          systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("linkNoDetails")
                }
            }
            if s.isEmpty {
                Text("Nothing in the title, author or your description says what style this is. Add a few words above (for example “slow sad blues” or “lagu galau akustik”) and try again, or set the parameters yourself.")
                    .font(.footnote)
                    .accessibilityIdentifier("linkNothingMatched")
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Why").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    ForEach(Array(s.reasons.enumerated()), id: \.offset) { _, reason in
                        Text("• " + reason).font(.footnote)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("linkReasons")
                if let inf = after.influence {
                    LabeledContent("Phrasing", value: "\(inf.displayName) · \(inf.inspiredBy)")
                }
                row("Genre", after.genre.displayName, changed: after.genre != request.genre)
                row("Mood", after.mood.displayName, changed: after.mood != request.mood)
                row("Melody style", after.style.displayName, changed: after.style != request.style)
                row("Key", after.key.displayName, changed: after.key != request.key)
                row("Scale", after.scale.displayName, changed: after.scale != request.scale)
                row("Tempo", "\(after.tempo) BPM · \(after.timeSignature.displayName)",
                    changed: after.tempo != request.tempo || after.timeSignature != request.timeSignature)
                row("Guitar", after.guitarType.displayName, changed: after.guitarType != request.guitarType)
                LabeledContent("Confidence", value: s.confidence.rawValue.capitalized)
            }
            Text(LinkStyleMatcher.note).font(.footnote).foregroundStyle(Theme.textSecondary)
            Button {
                onApply(after, inspirationLabel(result.lookup?.metadata, platform: result.lookup?.source.platform))
            } label: {
                Label("Use these settings", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(s.isEmpty)
            .accessibilityIdentifier("useLinkSettings")
        } header: {
            Text("Suggestion (on this phone)")
        }
    }

    private func row(_ title: String, _ value: String, changed: Bool) -> some View {
        LabeledContent(title) {
            Text(changed ? value : "\(value) (unchanged)")
                .foregroundStyle(changed ? Theme.textPrimary : Theme.textSecondary)
        }
    }

    private func lookUpOnPhone() async {
        errorText = nil
        cloud = nil
        local = nil
        var lookup: LinkLookup.Outcome?
        if !trimmedLink.isEmpty {
            switch LinkSource.identify(trimmedLink) {
            case .failure(let failure):
                errorText = failure.message
                return
            case .success(let source):
                loading = .phone
                lookup = await LinkLookup.lookUp(source)
                loading = nil
            }
        }
        let suggestion = LinkStyleMatcher.suggest(metadata: lookup?.metadata, description: trimmedDescription)
        local = Local(lookup: lookup, suggestion: suggestion)
    }

    // MARK: AI (server)

    @ViewBuilder
    private func cloudSection(_ info: BackendClient.LinkInfo) -> some View {
        Section("Suggestion (AI)") {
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
                var r = request
                s.apply(to: &r)
                onApply(r, inspirationLabel(LinkMetadata(platform: info.metadata.platform, title: info.metadata.title,
                                                         author: info.metadata.author, url: info.metadata.url),
                                            platform: info.metadata.platform))
            } label: {
                Label("Use these settings", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .accessibilityIdentifier("useAILinkSettings")
        }
    }

    private func askAI() async {
        guard let client = model.backendClient else { return }
        errorText = nil
        local = nil
        cloud = nil
        loading = .ai
        defer { loading = nil }
        do {
            cloud = try await client.linkInfo(url: trimmedLink, description: trimmedDescription)
        } catch {
            errorText = describeError(error)
        }
    }

    /// "“Title” by Author on YouTube", or "your description" when there was no link.
    private func inspirationLabel(_ meta: LinkMetadata?, platform: String?) -> String {
        guard let platform else { return "your description" }
        guard let title = meta?.title else { return "a \(platform) link" }
        return ["“\(title)”", meta?.author.map { "by \($0)" }, "on \(platform)"].compactMap { $0 }.joined(separator: " ")
    }
}
