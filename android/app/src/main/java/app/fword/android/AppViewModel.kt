package app.fword.android

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import app.fword.core.AIContract
import app.fword.core.Composition
import app.fword.core.CompositionEditor
import app.fword.core.GenerationRequest
import app.fword.core.GuitarType
import app.fword.core.GuitarVoice
import app.fword.core.GenerationResult
import app.fword.core.LocalMelodyGenerator
import app.fword.core.CompositionValidator
import app.fword.core.NoteClip
import app.fword.core.NoteEvent
import app.fword.core.SheetDocument
import app.fword.core.SheetImporter
import app.fword.core.Ticks
import app.fword.core.delete
import app.fword.core.enterFret
import app.fword.core.insertBars
import app.fword.core.TranscriptionResult
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

enum class AppTab { HOME, GENERATE, STUDIO, LIBRARY, SETTINGS }

/** What was tapped in the score: a note, or a rest where a note can be added. */
sealed class ScoreSelection {
    data class Note(val id: String) : ScoreSelection()
    data class Rest(val start: Int, val duration: Int, val itemID: Int) : ScoreSelection()
}

fun describeError(e: Throwable): String = e.message?.takeIf { it.isNotBlank() } ?: e.javaClass.simpleName

/** A sheet file with several parts, waiting for the user to choose which one to open. */
class PendingSheet(val data: ByteArray, val fileName: String?, val document: SheetDocument)

/** Edit mode: where the next fret or note is written (tick, and TAB string 1 = high E). */
data class EditCursor(val tick: Int, val string: Int)

/** The song open in the Studio, with its edit history. */
class StudioSession(composition: Composition, recordID: String?, warnings: List<String>, val localReason: String?, unsaved: Boolean) {
    val editor = CompositionEditor(composition)
    var warnings by mutableStateOf(warnings)
    var selection by mutableStateOf<ScoreSelection?>(null)
    var recordID by mutableStateOf(recordID); private set
    var hasUnsavedChanges by mutableStateOf(unsaved); private set
    var lastError by mutableStateOf<String?>(null)
    var revision by mutableIntStateOf(0); private set

    // Edit mode (writing with a cursor, like a TAB editor).
    var editMode by mutableStateOf(false); private set
    var cursor by mutableStateOf<EditCursor?>(null)
    /** Length of notes written with the keypad or by tapping the staff (ticks). */
    var inputDuration by mutableIntStateOf(Ticks.EIGHTH)
    /** After a fret is typed the cursor moves on to the next note. */
    var autoAdvance by mutableStateOf(true)
    /** Taps pick notes (for copy, transpose, delete…) instead of moving the cursor. */
    var selectMode by mutableStateOf(false)
    var selectedIDs by mutableStateOf<Set<String>>(emptySet())
    var clipboard by mutableStateOf<NoteClip?>(null)

    /** A sound picked for this song in the playback sheet (null = the usual one). */
    var voiceOverride: GuitarVoice? = null
    /** The guitar type the sound was last chosen for; a change resets the override. */
    var voiceGuitarType: GuitarType? = null

    // Reading `revision` (Compose state) makes every reader recompose after an edit, undo or redo;
    // the editor's own fields are plain values Compose cannot observe.
    val composition: Composition get() = revision.let { editor.composition }
    val canUndo: Boolean get() = revision.let { editor.canUndo }
    val canRedo: Boolean get() = revision.let { editor.canRedo }
    val selectedNote: NoteEvent? get() = (selection as? ScoreSelection.Note)?.let { s -> composition.notes.firstOrNull { it.id == s.id } }

    /** Runs an edit; on failure the song is unchanged and the reason is shown. */
    fun edit(change: (CompositionEditor) -> Unit): Boolean {
        val before = editor.composition
        return try {
            change(editor)
            revision++; hasUnsavedChanges = true; lastError = null
            validateSelection()
            true
        } catch (e: Exception) {
            // A grouped edit can fail after some of its steps were applied: redraw then too.
            if (editor.composition !== before) { revision++; hasUnsavedChanges = true; validateSelection() }
            lastError = describeError(e); false
        }
    }

    fun undo() { editor.undo(); revision++; hasUnsavedChanges = true; validateSelection(); if (selection is ScoreSelection.Rest) selection = null }
    fun redo() { editor.redo(); revision++; hasUnsavedChanges = true; validateSelection(); if (selection is ScoreSelection.Rest) selection = null }
    private fun validateSelection() {
        (selection as? ScoreSelection.Note)?.let { s -> if (composition.indexOf(s.id) == null) selection = null }
        val c = editor.composition
        if (selectedIDs.isNotEmpty()) { val ids = c.notes.map { it.id }.toSet(); selectedIDs = selectedIDs.filter { it in ids }.toSet() }
        cursor?.let { cur ->
            cursor = EditCursor(cur.tick.coerceIn(0, c.totalTicks - CompositionValidator.GRID_TICKS), cur.string.coerceIn(1, c.tuning.stringCount))
        }
    }

    // Edit mode

    fun switchEditMode(on: Boolean) {
        editMode = on
        selection = null
        selectMode = false
        selectedIDs = emptySet()
        if (on && cursor == null) {
            val first = composition.sortedNotes().firstOrNull()
            cursor = EditCursor(first?.start ?: 0, first?.position?.string ?: 3)
        }
    }

    /** The note that starts at the cursor, if any. */
    val noteAtCursor: NoteEvent? get() = cursor?.let { cur -> composition.notes.firstOrNull { it.start == cur.tick } }

    /** The bar the cursor is in (0-based). */
    val cursorBar: Int get() = composition.bar(cursor?.tick ?: 0)

    /**
     * Moves the cursor to the next slot: the end of the note under it, else one input length on
     * (stopping at the next note). At the end of the song a bar is added so writing can go on.
     */
    fun cursorForward() {
        val cur = cursor ?: return
        val song = composition
        val under = song.notes.firstOrNull { it.start <= cur.tick && cur.tick < it.end }
        val next = under?.end ?: minOf(cur.tick + inputDuration, song.notes.filter { it.start > cur.tick }.minOfOrNull { it.start } ?: Int.MAX_VALUE)
        if (next >= song.totalTicks) {
            if (song.barCount >= Composition.BAR_LIMIT.last) return
            if (!edit { it.insertBars(song.barCount, 1) }) return
        }
        cursor = cur.copy(tick = next)
    }

    /** Moves the cursor back to the previous note's start, or one input length back over a rest. */
    fun cursorBack() {
        val cur = cursor ?: return
        if (cur.tick <= 0) return
        val g = CompositionValidator.GRID_TICKS
        val prev = composition.sortedNotes().lastOrNull { it.start < cur.tick }
        val tick = when {
            prev == null -> maxOf(0, (cur.tick - inputDuration) / g * g)
            prev.end >= cur.tick -> prev.start
            else -> maxOf(prev.end, (cur.tick - inputDuration) / g * g)
        }
        cursor = cur.copy(tick = tick)
    }

    fun moveCursorString(delta: Int) {
        val cur = cursor ?: return
        cursor = cur.copy(string = (cur.string + delta).coerceIn(1, composition.tuning.stringCount))
    }

    /** Writes a fret at the cursor. Returns the note written. */
    fun enterFret(fret: Int): NoteEvent? {
        val cur = cursor ?: return null
        var id: String? = null
        if (!edit { id = it.enterFret(cur.tick, cur.string, fret, inputDuration) }) return null
        val note = composition.notes.firstOrNull { it.id == id }
        if (autoAdvance) cursorForward()
        return note
    }

    /** Turns the note at the cursor into a rest and moves on. */
    fun restAtCursor() {
        noteAtCursor?.let { n -> edit { it.delete(n.id) } }
        cursorForward()
    }

    fun toggleSelected(id: String) { selectedIDs = if (id in selectedIDs) selectedIDs - id else selectedIDs + id }

    /** The notes the selection actions work on: the picked notes, else the note at the cursor. */
    val actionIDs: List<String>
        get() = if (selectedIDs.isNotEmpty()) composition.sortedNotes().map { it.id }.filter { it in selectedIDs }
        else listOfNotNull(noteAtCursor?.id)
    fun markSaved(id: String) { recordID = id; hasUnsavedChanges = false }
    fun detach() { recordID = null; hasUnsavedChanges = true }
}

class AppViewModel(app: Application) : AndroidViewModel(app) {
    val settings = AppSettings(app)
    val store = SongStore(app)
    val playback = PlaybackController()
    val recorder = AudioRecorder()

    var tab by mutableStateOf(AppTab.HOME)
    /** The Chord Finder page, opened from Home; its state stays while the app runs. */
    var chordFinderOpen by mutableStateOf(false)
    val chords = ChordFinderState()
    var session by mutableStateOf<StudioSession?>(null); private set
    var library by mutableStateOf(store.all()); private set
    var isGenerating by mutableStateOf(false); private set
    var generationError by mutableStateOf<String?>(null)
    var lastRequest by mutableStateOf(GenerationRequest())
    var message by mutableStateOf<String?>(null)

    init {
        playback.setVoice(settings.defaultVoice)
        playback.setCountInBars(settings.countInBars)
        playback.setMetronomeVolume(settings.metronomeVolume)
        playback.setChordPad(settings.chordPad)
    }

    val generationModeDescription: String
        get() = when {
            !settings.useCloudAI -> "Local Generator (rule-based, offline) — Cloud AI is off in Settings"
            settings.backendBaseURL == null -> "Local Generator (rule-based, offline) — no AI server configured"
            else -> "Cloud AI via ${java.net.URI(settings.backendBaseURL!!).host}, local fallback if offline"
        }

    /** The configured server, or null (see serverUnavailableReason). */
    val backendClient: BackendClient?
        get() = if (settings.useCloudAI) settings.backendBaseURL?.let { BackendClient(it, settings.accessToken) } else null
    val serverUnavailableReason: String
        get() = if (!settings.useCloudAI) "Cloud AI is turned off in Settings." else "No F WORD server is set up in Settings."

    /** Cloud AI when configured; the local rule-based generator otherwise or as a labelled fallback. */
    fun generate(request: GenerationRequest, inspiration: String? = null) {
        if (isGenerating) return
        isGenerating = true
        generationError = null
        lastRequest = request
        viewModelScope.launch {
            try {
                val (result, localReason) = withContext(Dispatchers.IO) {
                    request.validate()
                    val client = backendClient
                    if (client == null) {
                        LocalMelodyGenerator().generate(request) to (if (!settings.useCloudAI) "Cloud AI is turned off in Settings." else "No AI server is configured in Settings.")
                    } else {
                        try {
                            AIContract.composition(client.generate(request), request) to null
                        } catch (e: Exception) {
                            LocalMelodyGenerator().generate(request) to "Cloud AI unavailable — ${describeError(e)}"
                        }
                    }
                }
                var c = result.composition
                if (inspiration != null) c = c.copy(sourceDetail = "Settings suggested from $inspiration. The melody is new.")
                open(c, null, result.warnings, localReason, unsaved = true)
            } catch (e: Exception) {
                generationError = describeError(e)
            } finally { isGenerating = false }
        }
    }

    fun open(c: Composition, recordID: String?, warnings: List<String> = emptyList(), localReason: String? = null, unsaved: Boolean = false) {
        playback.stop()
        playback.setLoopBars(null)
        playback.setLoopEnabled(false)
        session = StudioSession(c, recordID, warnings, localReason, unsaved)
        syncVoice()
        playback.load(c)
        tab = AppTab.STUDIO
    }

    /** Opens an empty sheet in the Studio, in edit mode, to write a melody by hand. */
    fun openBlankSheet() {
        open(Composition.blank(title = "Untitled sheet"), null, unsaved = true)
        session?.switchEditMode(true)
    }

    /** A sheet file with several parts, waiting for the user to choose one. */
    var pendingSheet by mutableStateOf<PendingSheet?>(null)
    var sheetError by mutableStateOf<String?>(null)
    var readingSheet by mutableStateOf(false); private set

    /** Reads a picked sheet file (MusicXML, .mxl or MIDI); several parts → [pendingSheet]. */
    fun readSheet(context: android.content.Context, uri: android.net.Uri) {
        if (readingSheet) return
        readingSheet = true
        viewModelScope.launch {
            try {
                val (name, data) = withContext(Dispatchers.IO) { readSmallFile(context, uri) }
                val doc = withContext(Dispatchers.Default) { SheetImporter.inspect(data, name) }
                if (doc.parts.count { it.noteCount > 0 } > 1) pendingSheet = PendingSheet(data, name, doc)
                else openSheet(data, name, null)
            } catch (e: Exception) { sheetError = describeError(e) } finally { readingSheet = false }
        }
    }

    /** Opens one part of a sheet file in the Studio as a new, unsaved song. */
    fun importSheet(data: ByteArray, fileName: String?, partID: String?) {
        pendingSheet = null
        readingSheet = true
        viewModelScope.launch {
            try { openSheet(data, fileName, partID) } catch (e: Exception) { sheetError = describeError(e) } finally { readingSheet = false }
        }
    }

    private suspend fun openSheet(data: ByteArray, fileName: String?, partID: String?) {
        val r = withContext(Dispatchers.Default) { SheetImporter.importSheet(data, fileName, partID) }
        val detail = "Imported from ${fileName ?: "a file"} (${r.format.displayName}, part “${r.partName}”)."
        open(r.composition.copy(sourceDetail = detail), null, r.warnings, unsaved = true)
    }

    private fun readSmallFile(context: android.content.Context, uri: android.net.Uri): Pair<String?, ByteArray> {
        val resolver = context.contentResolver
        var name: String? = null
        var size = -1L
        resolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME, android.provider.OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst()) { name = c.getString(0); if (!c.isNull(1)) size = c.getLong(1) }
        }
        val limit = 20L * 1024 * 1024
        if (size > limit) throw java.io.IOException("“${name ?: "This file"}” is ${size / 1_048_576} MB. Sheet files are much smaller; is it an audio or video file?")
        val bytes = resolver.openInputStream(uri)?.use { input ->
            val out = java.io.ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            var total = 0L
            while (true) {
                val n = input.read(buf); if (n < 0) break
                total += n
                if (total > limit) throw java.io.IOException("This file is over 20 MB; sheet files are much smaller.")
                out.write(buf, 0, n)
            }
            out.toByteArray()
        } ?: throw java.io.IOException("The file could not be opened.")
        return name to bytes
    }

    fun openTranscription(r: TranscriptionResult, detail: String) =
        open(r.composition.copy(sourceDetail = detail), null, r.warnings, unsaved = true)

    fun save() {
        val s = session ?: return
        try {
            val rec = store.save(s.composition)
            s.markSaved(rec.id)
            refreshLibrary()
            message = "Saved to My Library"
        } catch (e: Exception) { s.lastError = "Saving failed: ${describeError(e)}" }
    }

    fun refreshLibrary() { library = store.all() }

    fun rename(record: SongRecord, title: String) {
        val t = title.trim().ifEmpty { "Untitled" }
        store.save(record.composition.copy(title = t))
        session?.takeIf { it.recordID == record.id }?.edit { it.setTitle(t) }
        refreshLibrary()
    }

    fun duplicate(record: SongRecord) { store.save(record.composition.duplicated()); refreshLibrary() }

    fun delete(record: SongRecord) {
        store.delete(record.id)
        session?.takeIf { it.recordID == record.id }?.detach()
        refreshLibrary()
    }

    /** Called after every edit so playback uses the new notes. */
    fun compositionDidChange() { session?.let { syncVoice(); playback.load(it.composition) } }

    /**
     * The sound playback uses: the song's guitar (an Overdrive Electric Guitar song plays with the
     * overdrive sound, and so on), unless a sound was picked for this song in the playback sheet or
     * "Match the song's guitar" is off in Settings (then the Settings voice).
     */
    fun syncVoice() {
        var voice = settings.defaultVoice
        session?.let { s ->
            val type = s.composition.guitarType
            if (s.voiceGuitarType != type) {
                // A new song, or its guitar was changed in Song Settings: its own sound again.
                s.voiceOverride = null
                s.voiceGuitarType = type
            }
            voice = s.voiceOverride ?: if (settings.voiceFollowsGuitar) type.defaultVoice else settings.defaultVoice
        }
        if (playback.voice != voice) playback.setVoice(voice)
    }

    /** A sound picked in the playback sheet: kept for this song until its guitar type changes. */
    fun pickVoiceForSong(voice: GuitarVoice) {
        val s = session
        if (s == null) playback.setVoice(voice) else { s.voiceOverride = voice; syncVoice() }
    }

    override fun onCleared() { playback.release(); recorder.stop() }
}

