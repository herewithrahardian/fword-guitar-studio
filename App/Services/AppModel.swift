import Foundation
import FWordCore
import Observation
import SwiftData

enum AppTab: Hashable { case home, generate, studio, library, settings }

/// What the user tapped in the score: a note, or a rest (where a note can be added).
enum ScoreSelection: Equatable {
    case note(UUID)
    case rest(start: Int, duration: Int, itemID: Int)
}

/// The song open in the Studio, with its edit history.
/// User-facing text for an error: the core's own descriptions where it has them.
func describeError(_ error: Error) -> String {
    if let e = error as? LocalizedError, let text = e.errorDescription { return text }
    let text = String(describing: error)
    return text.isEmpty ? error.localizedDescription : text
}

@MainActor
@Observable
final class StudioSession {
    private(set) var editor: CompositionEditor
    var selection: ScoreSelection?
    /// Library record this session is saved to (nil = not saved yet).
    var recordID: UUID?
    private(set) var hasUnsavedChanges: Bool
    var warnings: [String]
    var localReason: String?
    var lastError: String?
    /// Increments on every change; used to cache layouts.
    private(set) var revision = 0

    var composition: Composition { editor.composition }

    init(composition: Composition, recordID: UUID?, warnings: [String] = [], localReason: String? = nil, unsaved: Bool) {
        editor = CompositionEditor(composition: composition)
        self.recordID = recordID
        self.warnings = warnings
        self.localReason = localReason
        hasUnsavedChanges = unsaved
    }

    var selectedNote: NoteEvent? {
        guard case .note(let id) = selection else { return nil }
        return composition.notes.first { $0.id == id }
    }

    /// Runs an edit; on failure the composition is unchanged and the reason is shown.
    @discardableResult
    func edit(_ change: (inout CompositionEditor) throws -> Void) -> Bool {
        do {
            try change(&editor)
            revision += 1
            hasUnsavedChanges = true
            lastError = nil
            if case .note(let id) = selection, composition.index(of: id) == nil { selection = nil }
            return true
        } catch {
            lastError = describeError(error)
            return false
        }
    }

    func undo() { editor.undo(); revision += 1; hasUnsavedChanges = true; validateSelection() }
    func redo() { editor.redo(); revision += 1; hasUnsavedChanges = true; validateSelection() }

    private func validateSelection() {
        if case .note(let id) = selection, composition.index(of: id) == nil { selection = nil }
        if case .rest = selection { selection = nil }
    }

    /// The library copy was deleted: the open song becomes a new, unsaved song.
    func detachFromLibrary() {
        recordID = nil
        hasUnsavedChanges = true
    }

    func markSaved(recordID: UUID) {
        self.recordID = recordID
        hasUnsavedChanges = false
    }
}

@MainActor
@Observable
final class AppModel {
    var selectedTab: AppTab = .home
    var session: StudioSession?
    let settings: AppSettings
    let playback = PlaybackController()
    private let generator = GeneratorService()
    private(set) var isGenerating = false
    var generationError: String?
    /// The last request the user generated with (pre-fills the Generate screen).
    var lastRequest = GenerationRequest()

    init(settings: AppSettings? = nil) {
        let settings = settings ?? AppSettings()
        self.settings = settings
        playback.setVoice(settings.defaultVoice)
        playback.setCountInBars(settings.countInBars)
        playback.setMetronomeVolume(settings.metronomeVolume)
    }

    var generationModeDescription: String {
        if !settings.useCloudAI { return "Local Generator (rule-based, offline) — Cloud AI is off in Settings" }
        if settings.backendBaseURL == nil { return "Local Generator (rule-based, offline) — no AI server configured" }
        return "Cloud AI via \(settings.backendBaseURL?.host() ?? "server"), local fallback if offline"
    }

    /// The configured server, or nil with the reason it cannot be used.
    var backendClient: BackendClient? {
        guard settings.useCloudAI, let url = settings.backendBaseURL else { return nil }
        return BackendClient(baseURL: url, accessToken: settings.accessToken)
    }

    var serverUnavailableReason: String {
        if !settings.useCloudAI { return "Cloud AI is turned off in Settings." }
        return "No F WORD server is set up in Settings."
    }

    /// - Parameter inspiration: shown with the song ("Inspired by …") when settings came from a link.
    func generate(_ request: GenerationRequest, inspiration: String? = nil) async {
        guard !isGenerating else { return }
        isGenerating = true
        generationError = nil
        defer { isGenerating = false }
        lastRequest = request
        let mode: GeneratorService.Mode
        if !settings.useCloudAI {
            mode = .local(reason: "Cloud AI is turned off in Settings.")
        } else if let url = settings.backendBaseURL {
            mode = .cloud(BackendClient(baseURL: url, accessToken: settings.accessToken))
        } else {
            mode = .local(reason: "No AI server is configured in Settings.")
        }
        do {
            let outcome = try await generator.generate(request, mode: mode)
            var composition = outcome.result.composition
            if let inspiration { composition.sourceDetail = "Settings suggested from \(inspiration). The melody is new." }
            open(composition, recordID: nil, warnings: outcome.result.warnings, localReason: outcome.localReason, unsaved: true)
        } catch {
            generationError = describeError(error)
        }
    }

    func open(_ composition: Composition, recordID: UUID?, warnings: [String] = [], localReason: String? = nil, unsaved: Bool = false) {
        playback.stop()
        playback.setLoopBars(nil)
        playback.setLoopEnabled(false)
        session = StudioSession(composition: composition, recordID: recordID, warnings: warnings, localReason: localReason, unsaved: unsaved)
        playback.load(composition)
        selectedTab = .studio
    }

    /// Opens a transcription in the Studio as a new, unsaved song.
    func openTranscription(_ result: TranscriptionResult, detail: String) {
        var composition = result.composition
        composition.sourceDetail = detail
        open(composition, recordID: nil, warnings: result.warnings, unsaved: true)
    }

    func open(record: SongRecord) {
        do {
            open(try record.composition(), recordID: record.id)
        } catch {
            generationError = "This song could not be opened: \(error.localizedDescription)"
        }
    }

    /// Saves the open song to My Library (insert or update).
    func save(in context: ModelContext) {
        guard let session else { return }
        do {
            if let id = session.recordID,
               let existing = try context.fetch(FetchDescriptor<SongRecord>(predicate: #Predicate { $0.id == id })).first {
                try existing.update(from: session.composition)
            } else {
                let record = try SongRecord(composition: session.composition)
                context.insert(record)
                session.recordID = record.id
            }
            try context.save()
            if let id = session.recordID { session.markSaved(recordID: id) }
        } catch {
            session.lastError = "Saving failed: \(error.localizedDescription)"
        }
    }

    /// Called after every edit so playback uses the new notes.
    func compositionDidChange() {
        guard let session else { return }
        playback.load(session.composition)
    }
}
