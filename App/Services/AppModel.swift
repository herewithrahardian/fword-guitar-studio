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

/// Edit mode: where the next fret or note is written.
struct EditCursor: Equatable {
    var tick: Int
    /// TAB string, 1 = high E.
    var string: Int
}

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

    // Edit mode (writing with a cursor, like a TAB editor).
    private(set) var editMode = false
    var cursor: EditCursor?
    /// Length of notes written with the keypad or by tapping the staff (ticks).
    var inputDuration = Ticks.eighth
    /// After a fret is typed the cursor moves on to the next note.
    var autoAdvance = true
    /// Taps pick notes (for copy, transpose, delete…) instead of moving the cursor.
    var selectMode = false
    var selectedIDs: Set<UUID> = []
    var clipboard: NoteClip?

    /// A sound picked for this song in the playback sheet (nil = the usual one).
    var voiceOverride: GuitarVoice?
    /// The guitar type the sound was last chosen for; a change resets the override.
    var voiceGuitarType: GuitarType?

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
        let before = editor.composition
        do {
            try change(&editor)
            revision += 1
            hasUnsavedChanges = true
            lastError = nil
            if case .note(let id) = selection, composition.index(of: id) == nil { selection = nil }
            validateEditState()
            return true
        } catch {
            // A grouped edit can fail after some of its steps were applied: redraw then too.
            if editor.composition != before {
                revision += 1
                hasUnsavedChanges = true
                validateEditState()
            }
            lastError = describeError(error)
            return false
        }
    }

    func undo() { editor.undo(); revision += 1; hasUnsavedChanges = true; validateSelection() }
    func redo() { editor.redo(); revision += 1; hasUnsavedChanges = true; validateSelection() }

    private func validateSelection() {
        if case .note(let id) = selection, composition.index(of: id) == nil { selection = nil }
        if case .rest = selection { selection = nil }
        validateEditState()
    }

    private func validateEditState() {
        let ids = Set(composition.notes.map(\.id))
        selectedIDs.formIntersection(ids)
        if var c = cursor {
            c.tick = min(max(0, c.tick), composition.totalTicks - CompositionValidator.gridTicks)
            c.string = min(max(1, c.string), composition.tuning.stringCount)
            cursor = c
        }
    }

    // MARK: Edit mode

    func setEditMode(_ on: Bool) {
        editMode = on
        selection = nil
        selectMode = false
        selectedIDs = []
        if on, cursor == nil {
            let first = composition.sortedNotes().first
            cursor = EditCursor(tick: first?.start ?? 0, string: first?.position?.string ?? 3)
        }
    }

    /// The note that starts at the cursor, if any.
    var noteAtCursor: NoteEvent? {
        guard let c = cursor else { return nil }
        return composition.notes.first { $0.start == c.tick }
    }

    /// Moves the cursor to the next slot: the end of the note under it, else one input length on
    /// (stopping at the next note). At the end of the song a bar is added so writing can go on.
    func cursorForward() {
        guard var c = cursor else { return }
        let song = composition
        let next: Int
        if let n = song.notes.first(where: { $0.start <= c.tick && c.tick < $0.end }) {
            next = n.end
        } else {
            let following = song.notes.filter { $0.start > c.tick }.map(\.start).min() ?? Int.max
            next = min(c.tick + inputDuration, following)
        }
        if next >= song.totalTicks {
            guard song.barCount < Composition.barLimit.upperBound else { return }
            guard edit({ try $0.insertBars(at: song.barCount, count: 1) }) else { return }
        }
        c.tick = next
        cursor = c
    }

    /// Moves the cursor back to the previous note's start, or one input length back over a rest.
    func cursorBack() {
        guard var c = cursor, c.tick > 0 else { return }
        let g = CompositionValidator.gridTicks
        if let n = composition.sortedNotes().last(where: { $0.start < c.tick }) {
            c.tick = n.end >= c.tick ? n.start : max(n.end, (c.tick - inputDuration) / g * g)
        } else {
            c.tick = max(0, (c.tick - inputDuration) / g * g)
        }
        cursor = c
    }

    func moveCursorString(by delta: Int) {
        guard var c = cursor else { return }
        c.string = min(max(1, c.string + delta), composition.tuning.stringCount)
        cursor = c
    }

    /// Writes a fret at the cursor. Returns the note written.
    @discardableResult
    func enterFret(_ fret: Int) -> NoteEvent? {
        guard let c = cursor else { return nil }
        var id: UUID?
        guard edit({ id = try $0.enterFret(tick: c.tick, string: c.string, fret: fret, duration: inputDuration) }), let id else { return nil }
        let note = composition.notes.first { $0.id == id }
        if autoAdvance { cursorForward() }
        return note
    }

    /// Turns the note at the cursor into a rest and moves on.
    func restAtCursor() {
        if let n = noteAtCursor { edit { try $0.delete(noteID: n.id) } }
        cursorForward()
    }

    func toggleSelected(_ id: UUID) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    /// The notes the selection actions work on: the picked notes, else the note at the cursor.
    var actionIDs: [UUID] {
        if !selectedIDs.isEmpty { return composition.sortedNotes().map(\.id).filter { selectedIDs.contains($0) } }
        return noteAtCursor.map { [$0.id] } ?? []
    }

    /// The bar the cursor is in (0-based).
    var cursorBar: Int { composition.bar(ofTick: cursor?.tick ?? 0) }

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
        syncVoice()
        playback.load(composition)
        selectedTab = .studio
    }

    /// Opens an empty sheet in the Studio, in edit mode, to write a melody by hand.
    func openBlankSheet() {
        open(Composition.blank(title: "Untitled sheet"), recordID: nil, unsaved: true)
        session?.setEditMode(true)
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
        syncVoice()
        playback.load(session.composition)
    }

    /// The sound playback uses: the song's guitar (an Overdrive Electric Guitar song plays with
    /// the overdrive sound, and so on), unless a sound was picked for this song in the playback
    /// sheet or "Match the song's guitar" is off in Settings (then the Settings voice).
    func syncVoice() {
        var voice = settings.defaultVoice
        if let session {
            let type = session.composition.guitarType
            if session.voiceGuitarType != type {
                // A new song, or its guitar was changed in Song Settings: its own sound again.
                session.voiceOverride = nil
                session.voiceGuitarType = type
            }
            voice = session.voiceOverride ?? (settings.voiceFollowsGuitar ? type.defaultVoice : settings.defaultVoice)
        }
        if playback.voice != voice { playback.setVoice(voice) }
    }

    /// A sound picked in the playback sheet: kept for this song until its guitar type changes.
    func pickVoiceForSong(_ voice: GuitarVoice) {
        session?.voiceOverride = voice
        if session == nil { playback.setVoice(voice) } else { syncVoice() }
    }
}
