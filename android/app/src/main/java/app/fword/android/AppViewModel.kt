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
import app.fword.core.GenerationResult
import app.fword.core.LocalMelodyGenerator
import app.fword.core.NoteEvent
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

/** The song open in the Studio, with its edit history. */
class StudioSession(composition: Composition, recordID: String?, val warnings: List<String>, val localReason: String?, unsaved: Boolean) {
    val editor = CompositionEditor(composition)
    var selection by mutableStateOf<ScoreSelection?>(null)
    var recordID by mutableStateOf(recordID); private set
    var hasUnsavedChanges by mutableStateOf(unsaved); private set
    var lastError by mutableStateOf<String?>(null)
    var revision by mutableIntStateOf(0); private set

    // Reading `revision` (Compose state) makes every reader recompose after an edit, undo or redo;
    // the editor's own fields are plain values Compose cannot observe.
    val composition: Composition get() = revision.let { editor.composition }
    val canUndo: Boolean get() = revision.let { editor.canUndo }
    val canRedo: Boolean get() = revision.let { editor.canRedo }
    val selectedNote: NoteEvent? get() = (selection as? ScoreSelection.Note)?.let { s -> composition.notes.firstOrNull { it.id == s.id } }

    /** Runs an edit; on failure the song is unchanged and the reason is shown. */
    fun edit(change: (CompositionEditor) -> Unit): Boolean = try {
        change(editor)
        revision++; hasUnsavedChanges = true; lastError = null
        validateSelection()
        true
    } catch (e: Exception) { lastError = describeError(e); false }

    fun undo() { editor.undo(); revision++; hasUnsavedChanges = true; validateSelection(); if (selection is ScoreSelection.Rest) selection = null }
    fun redo() { editor.redo(); revision++; hasUnsavedChanges = true; validateSelection(); if (selection is ScoreSelection.Rest) selection = null }
    private fun validateSelection() { (selection as? ScoreSelection.Note)?.let { s -> if (composition.indexOf(s.id) == null) selection = null } }
    fun markSaved(id: String) { recordID = id; hasUnsavedChanges = false }
    fun detach() { recordID = null; hasUnsavedChanges = true }
}

class AppViewModel(app: Application) : AndroidViewModel(app) {
    val settings = AppSettings(app)
    val store = SongStore(app)
    val playback = PlaybackController()
    val recorder = AudioRecorder()

    var tab by mutableStateOf(AppTab.HOME)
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
        playback.load(c)
        tab = AppTab.STUDIO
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
    fun compositionDidChange() { session?.let { playback.load(it.composition) } }

    override fun onCleared() { playback.release(); recorder.stop() }
}

