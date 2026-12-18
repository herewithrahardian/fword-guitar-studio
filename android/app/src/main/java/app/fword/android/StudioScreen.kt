package app.fword.android

import androidx.compose.foundation.background
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Piano
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.SelfImprovement
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.fword.core.Composition
import app.fword.core.CompositionEditor
import app.fword.core.FretboardMapper
import app.fword.core.GuitarVoice
import app.fword.core.PitchSpeller
import app.fword.core.enterPitch
import app.fword.core.Technique
import app.fword.core.Ticks
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val DURATIONS = listOf("Whole" to 192, "Half" to 96, "Quarter" to 48, "8th" to 24, "16th" to 12)

fun durationLabel(ticks: Int): String {
    val names = mapOf(192 to "whole", 96 to "half", 48 to "quarter", 24 to "8th", 12 to "16th", 6 to "32nd",
        144 to "dotted half", 72 to "dotted quarter", 36 to "dotted 8th", 18 to "dotted 16th", 16 to "8th triplet")
    return names[ticks] ?: "$ticks ticks"
}

@Composable
fun StudioScreen(vm: AppViewModel) {
    val session = vm.session
    val pickSheet = rememberSheetPicker(vm)
    if (session == null) {
        Column(Modifier.fillMaxSize().padding(24.dp), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
            Text("No song open", fontSize = 22.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(8.dp))
            Text("Generate a melody, transcribe audio, open sheet music, or write one yourself.", color = FColors.textSecondary)
            Spacer(Modifier.height(20.dp))
            PrimaryButton("Generate a melody") { vm.tab = AppTab.GENERATE }
            Spacer(Modifier.height(12.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Pill("Import sheet", Modifier.testTag("importSheet")) { pickSheet() }
                Pill("New blank sheet", Modifier.testTag("newBlankSheet")) { vm.openBlankSheet() }
            }
        }
        return
    }
    val c = session.composition
    @Suppress("UNUSED_VARIABLE") val rev = session.revision // read so edits recompose
    var renaming by remember { mutableStateOf(false) }
    var showInfo by remember { mutableStateOf(false) }
    var practicing by remember { mutableStateOf(false) }
    var songSettings by remember { mutableStateOf(false) }
    // Chords dialog: null = closed; "" = the chord list; an id = Change Chord for that chord.
    var chordsOpen by remember { mutableStateOf<String?>(null) }
    val p = vm.playback
    // Playback follows every change, including cursor edits that add bars.
    LaunchedEffect(session, session.revision) { vm.compositionDidChange() }

    fun edited(ok: Boolean) { if (ok) vm.compositionDidChange() }

    Column(Modifier.fillMaxSize()) {
        StudioTopBar(vm, session, onRename = { renaming = true }, onInfo = { showInfo = true }, onPractice = { practicing = true },
            onSongSettings = { songSettings = true }, onChords = { chordsOpen = "" }, onImport = pickSheet, edited = ::edited)
        session.lastError?.let { Box(Modifier.padding(horizontal = 12.dp)) { Notice(it, FColors.danger) } }
        val rest = session.selection as? ScoreSelection.Rest
        val editing = session.editMode
        val highlight = ScoreHighlight(p.playingNoteID, rest?.itemID, (session.selection as? ScoreSelection.Note)?.id, p.tick,
            cursorTick = if (editing) session.cursor?.tick else null, cursorString = if (editing) session.cursor?.string else null,
            selectedNoteIDs = if (editing) session.selectedIDs else emptySet(), selectedChordID = chordsOpen?.ifEmpty { null })
        val grid = listOf(Ticks.SIXTEENTH, 16, 8, Ticks.THIRTY_SECOND).firstOrNull { session.inputDuration % it == 0 } ?: 2
        ScoreView(c, session.revision, vm.settings.scoreZoom.toFloat(), highlight, vm.settings.autoScroll && !editing, Modifier.weight(1f),
            editGrid = grid, onEditTap = if (editing) { tap -> editTap(vm, session, tap) } else null,
            onChordTap = { id -> chordsOpen = id; c.chords.firstOrNull { it.id == id }?.let { ch -> p.previewChord(ch.symbol) } }) { item ->
            session.selection = when {
                item == null -> null
                item.isRest -> ScoreSelection.Rest(item.start, item.duration, item.id)
                else -> ScoreSelection.Note(item.noteID!!)
            }
            session.selectedNote?.let { n -> p.audition(n, session.composition) }
        }
        if (editing) {
            EditInputPanel(vm, session)
            TransportBar(vm, session, ::edited)
        } else if (session.selection != null) NoteEditorPanel(vm, session, ::edited) else TransportBar(vm, session, ::edited)
    }
    if (songSettings) SongSettingsDialog(session) { songSettings = false }
    chordsOpen?.let { start -> ChordsDialog(vm, session, start.ifEmpty { null }) { chordsOpen = null } }

    if (renaming) {
        var title by remember { mutableStateOf(c.title) }
        AlertDialog(onDismissRequest = { renaming = false }, title = { Text("Rename") },
            text = { OutlinedTextField(title, { title = it }, singleLine = true) },
            confirmButton = { TextButton({ edited(session.edit { it.setTitle(title) }); renaming = false }) { Text("Save") } },
            dismissButton = { TextButton({ renaming = false }) { Text("Cancel") } })
    }
    if (showInfo) {
        AlertDialog(onDismissRequest = { showInfo = false }, confirmButton = { TextButton({ showInfo = false }) { Text("OK") } },
            title = { Text(if (c.source.isTranscription) "Transcription notes" else "Generation notes") },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Source: ${c.source.label}", fontWeight = FontWeight.SemiBold)
                    c.sourceDetail?.let { Text(it) }
                    session.localReason?.let { Text("Why the local generator was used: $it", color = FColors.warning) }
                    session.warnings.forEach { Text("• $it") }
                }
            })
    }
    if (practicing) PracticeScreen(vm, session) { practicing = false }
}

/**
 * Edit mode: a TAB tap moves the cursor (string and time); a staff tap writes the tapped line or
 * space at that time, or changes the pitch of the note there. In select mode taps pick notes.
 */
private fun editTap(vm: AppViewModel, session: StudioSession, tap: ScoreTap) {
    val c = session.composition
    val p = vm.playback
    val noteThere = c.notes.firstOrNull { it.start == tap.tick }
    val string = session.cursor?.string ?: 3
    if (session.selectMode) {
        noteThere?.let { session.toggleSelected(it.id) }
        session.cursor = EditCursor(tap.tick, string)
        return
    }
    when (val r = tap.region) {
        is ScoreTap.Region.Tab -> { session.cursor = EditCursor(tap.tick, r.string); noteThere?.let { p.audition(it, c) } }
        ScoreTap.Region.Rhythm -> session.cursor = EditCursor(tap.tick, string)
        is ScoreTap.Region.Staff -> {
            val pitch = PitchSpeller.soundingPitch(r.step, c.key.fifths)
            if (noteThere != null && noteThere.pitch == pitch) {
                session.cursor = EditCursor(tap.tick, noteThere.position?.string ?: string)
                p.audition(noteThere, c)
                return
            }
            var id: String? = null
            if (!session.edit { id = it.enterPitch(tap.tick, pitch, session.inputDuration) }) return
            val note = session.composition.notes.firstOrNull { it.id == id } ?: return
            session.cursor = EditCursor(note.start, note.position?.string ?: string)
            p.audition(note, session.composition)
        }
    }
}

@Composable
private fun StudioTopBar(vm: AppViewModel, session: StudioSession, onRename: () -> Unit, onInfo: () -> Unit, onPractice: () -> Unit,
                         onSongSettings: () -> Unit, onChords: () -> Unit, onImport: () -> Unit, edited: (Boolean) -> Unit) {
    val c = session.composition
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var menu by remember { mutableStateOf(false) }
    var exporting by remember { mutableStateOf<String?>(null) }
    // Two rows so the title, badge and controls fit on narrow phones (320 dp and up).
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(c.title + if (session.hasUnsavedChanges) " •" else "", fontSize = 20.sp, fontWeight = FontWeight.Black, maxLines = 1, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).clickable(onClick = onRename).testTag("songTitle"))
        IconButton({ session.undo(); vm.compositionDidChange() }, Modifier.size(40.dp), enabled = session.canUndo) { Icon(Icons.AutoMirrored.Filled.Undo, "Undo") }
        IconButton({ session.redo(); vm.compositionDidChange() }, Modifier.size(40.dp), enabled = session.canRedo) { Icon(Icons.AutoMirrored.Filled.Redo, "Redo") }
        IconButton({ session.switchEditMode(!session.editMode) }, Modifier.size(40.dp).testTag("editMode")) {
            Icon(if (session.editMode) Icons.Filled.EditNote else Icons.Filled.Edit, "Edit mode", tint = if (session.editMode) FColors.accent else FColors.text)
        }
        IconButton(onPractice, Modifier.size(40.dp)) { Icon(Icons.Filled.SelfImprovement, "Practice mode") }
        Box {
            IconButton({ menu = true }, Modifier.size(40.dp).testTag("songMenu")) { Icon(Icons.Filled.MoreVert, "Song menu") }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem({ Text(if (session.recordID == null) "Save to Library" else "Save") }, { menu = false; vm.save() }, Modifier.testTag("saveSong"))
                DropdownMenuItem({ Text("Rename") }, { menu = false; onRename() })
                DropdownMenuItem({ Text("Song settings") }, { menu = false; onSongSettings() }, Modifier.testTag("songSettingsItem"))
                DropdownMenuItem({ Text("Chords…") }, { menu = false; onChords() }, Modifier.testTag("chordsItem"))
                DropdownMenuItem({ Text("Import sheet…") }, { menu = false; onImport() })
                DropdownMenuItem({ Text("New blank sheet") }, { menu = false; vm.openBlankSheet() })
                HorizontalDivider()
                ExportFormat.entries.forEach { f ->
                    DropdownMenuItem({ Text("Export ${f.title}") }, {
                        menu = false
                        exporting = f.title
                        scope.launch {
                            try {
                                val file = withContext(Dispatchers.IO) { Exporter.write(context, session.composition, f, vm.playback.voice) }
                                Exporter.share(context, file, f)
                            } catch (e: Exception) { session.lastError = "Export failed: ${describeError(e)}" }
                            exporting = null
                        }
                    })
                }
                HorizontalDivider()
                DropdownMenuItem({ Text("Zoom in") }, { vm.settings.updateScoreZoom(vm.settings.scoreZoom + 0.1) })
                DropdownMenuItem({ Text("Zoom out") }, { vm.settings.updateScoreZoom(vm.settings.scoreZoom - 0.1) })
            }
        }
    }
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp).heightIn(min = 32.dp), verticalAlignment = Alignment.CenterVertically) {
        SourceBadge(c.source)
        Spacer(Modifier.width(8.dp))
        Text("${c.key.displayName} · ${c.tempo} BPM · ${c.timeSignature.displayName}", fontSize = 12.sp, color = FColors.textSecondary,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        if (session.warnings.isNotEmpty() || session.localReason != null || c.sourceDetail != null) {
            IconButton(onInfo, Modifier.size(32.dp)) { Icon(Icons.Filled.Info, "Generation notes", tint = FColors.warning) }
        }
    }
    exporting?.let { Footnote("Preparing $it…") }
}

@Composable
fun TransportBar(vm: AppViewModel, session: StudioSession, edited: (Boolean) -> Unit) {
    val p = vm.playback
    var showSettings by remember { mutableStateOf(false) }
    val c = session.composition
    Column(Modifier.fillMaxWidth().background(FColors.surface).padding(horizontal = 12.dp, vertical = 8.dp)) {
        p.lastError?.let { Footnote(it, FColors.danger) }
        // Tempo on its own line (as on iPhone): next to the six transport buttons a
        // three-digit tempo pushed "+" off the screen.
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(if (p.inCountIn) "Count-in…" else "Tempo", fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
                color = if (p.inCountIn) FColors.warning else FColors.textSecondary)
            Grow()
            TempoKey("−", "Slower", "tempoDown") { edited(session.edit { it.setTempo(c.tempo - 1) }) }
            Text("${c.tempo} BPM", fontWeight = FontWeight.Bold, fontSize = 14.sp,
                modifier = Modifier.padding(horizontal = 10.dp).testTag("tempoValue"))
            TempoKey("+", "Faster", "tempoUp") { edited(session.edit { it.setTempo(c.tempo + 1) }) }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            IconButton({ p.restart() }) { Icon(Icons.Filled.SkipPrevious, "Restart from the beginning") }
            IconButton({ p.stop() }) { Icon(Icons.Filled.Stop, "Stop") }
            Box(Modifier.size(56.dp).background(FColors.accent, CircleShape).clickable { p.togglePlay() }.testTag("playButton"), contentAlignment = Alignment.Center) {
                Icon(if (p.state == PlaybackController.State.PLAYING) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                    if (p.state == PlaybackController.State.PLAYING) "Pause" else "Play", modifier = Modifier.size(30.dp))
            }
            IconButton({ p.setLoopEnabled(!p.loopEnabled) }) { Icon(Icons.Filled.Repeat, "Loop", tint = if (p.loopEnabled) FColors.accent else FColors.text) }
            IconButton({ p.setMetronome(!p.metronome) }) { Icon(Icons.Filled.Timer, "Metronome", tint = if (p.metronome) FColors.accent else FColors.text) }
            if (c.chords.isNotEmpty()) {
                IconButton({ p.setChordPad(!p.chordPad); vm.settings.updateChordPad(p.chordPad) }, Modifier.testTag("chordPadToggle")) {
                    Icon(Icons.Filled.Piano, "Chord pad", tint = if (p.chordPad) FColors.accent else FColors.text)
                }
            }
            IconButton({ showSettings = true }) { Icon(Icons.Filled.Tune, "Playback settings") }
        }
    }
    if (showSettings) PlaybackSettingsSheet(vm, c) { showSettings = false }
}

@Composable
private fun TempoKey(text: String, description: String, tag: String, onClick: () -> Unit) =
    Box(Modifier.size(width = 44.dp, height = 32.dp).background(FColors.surfaceHigh, RoundedCornerShape(8.dp))
        .clickable(onClick = onClick).semantics { contentDescription = description }.testTag(tag), contentAlignment = Alignment.Center) {
        Text(text, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
    }

@Composable
private fun PlaybackSettingsSheet(vm: AppViewModel, c: Composition, onDismiss: () -> Unit) {
    val p = vm.playback
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = FColors.surface) {
        Column(Modifier.padding(horizontal = 20.dp).padding(bottom = 32.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("Playback", fontSize = 20.sp, fontWeight = FontWeight.Bold)
            Choice("Guitar voice", GuitarVoice.entries, p.voice, { it.displayName }, tag = "voicePicker") { vm.pickVoiceForSong(it) }
            Text("This song is for ${c.guitarType.displayName}, so it normally plays with the ${c.guitarType.defaultVoice.displayName} sound. A sound picked here stays for this song until its guitar type changes.",
                fontSize = 12.sp, color = FColors.textSecondary)
            LabeledSlider("Volume", p.volume.toFloat(), 0f..1f, "${(p.volume * 100).toInt()}%") { p.setVolume(it.toDouble()) }
            LabeledSlider("Playback speed", p.speed.toFloat(), 0.5f..1.5f, "${(p.speed * 100).toInt()}%", steps = 19) { p.setSpeed(it.toDouble()) }
            Choice("Count-in", listOf(0, 1, 2), p.countInBars, { if (it == 0) "Off" else "$it bar${if (it > 1) "s" else ""}" }) { p.setCountInBars(it) }
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Metronome while playing", Modifier.weight(1f)); Switch(p.metronome, { p.setMetronome(it) }) }
            LabeledSlider("Click volume", p.metronomeVolume.toFloat(), 0f..1f, "${(p.metronomeVolume * 100).toInt()}%") { p.setMetronomeVolume(it.toDouble()) }
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(if (c.chords.isEmpty()) "Chord pad (this song has no chords)" else "Chord pad (keyboard under the guitar)", Modifier.weight(1f))
                Switch(p.chordPad, { p.setChordPad(it); vm.settings.updateChordPad(it) })
            }
            LabeledSlider("Pad volume", p.padVolume.toFloat(), 0f..1f, "${(p.padVolume * 100).toInt()}%") { p.setPadVolume(it.toDouble()) }
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Loop", Modifier.weight(1f)); Switch(p.loopEnabled, { p.setLoopEnabled(it) }) }
            BarRangePicker(c, p.loopBars) { p.setLoopBars(it) }
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Auto-scroll with playhead", Modifier.weight(1f)); Switch(vm.settings.autoScroll, { vm.settings.updateAutoScroll(it) }) }
        }
    }
}

/** Whole song, a section, or a custom bar range (0-based, inclusive). */
@Composable
fun BarRangePicker(c: Composition, bars: IntRange?, onChange: (IntRange?) -> Unit) {
    val options = listOf<Pair<String, IntRange?>>("Whole song" to null) + c.sections.map { "${it.kind.displayName} · bars ${it.startBar + 1}–${it.endBar}" to (it.startBar until it.endBar) }
    Choice("Play", options.map { it.first } + "Custom bars", options.firstOrNull { it.second == bars }?.first ?: "Custom bars", { it }) { label ->
        val r = options.firstOrNull { it.first == label }
        if (r != null) onChange(r.second) else onChange(0 until minOf(2, c.barCount))
    }
    if (bars != null && options.none { it.second == bars }) {
        Stepper("From bar", bars.first + 1, 1..(bars.last + 1)) { onChange((it - 1)..bars.last) }
        Stepper("To bar", bars.last + 1, (bars.first + 1)..c.barCount) { onChange(bars.first until it) }
    }
}

@Composable
private fun NoteEditorPanel(vm: AppViewModel, session: StudioSession, edited: (Boolean) -> Unit) {
    val c = session.composition
    fun apply(auditionID: String? = null, change: (CompositionEditor) -> Unit) {
        val ok = session.edit(change)
        edited(ok)
        if (ok && auditionID != null) c.let { session.composition.notes.firstOrNull { it.id == auditionID }?.let { n -> vm.playback.audition(n, session.composition) } }
    }
    fun select(id: String) { session.selection = ScoreSelection.Note(id); session.composition.notes.firstOrNull { it.id == id }?.let { vm.playback.audition(it, session.composition) } }

    Column(Modifier.fillMaxWidth().background(FColors.surface, RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp)).padding(14.dp).testTag("noteEditor"),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        when (val sel = session.selection) {
            is ScoreSelection.Rest -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Rest", fontSize = 20.sp, fontWeight = FontWeight.Black)
                        SmallLabel("Bar ${c.bar(sel.start) + 1} · ${durationLabel(sel.duration)}")
                    }
                    IconButton({ session.selection = null }) { Icon(Icons.Filled.Close, "Close editor") }
                }
                PrimaryButton("Add note here") {
                    val pitch = c.notes.lastOrNull { it.start < sel.start }?.pitch ?: c.notes.firstOrNull { it.start > sel.start }?.pitch
                        ?: FretboardMapper(c).foldIntoRange(60 + c.key.tonic)
                    var id: String? = null
                    apply { id = it.insert(pitch, sel.start, sel.duration) }
                    id?.let { select(it) }
                }
            }
            is ScoreSelection.Note -> {
                val note = session.selectedNote ?: return@Column
                val mapper = FretboardMapper(c)
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(app.fword.core.PitchSpeller.nameMidi(note.pitch, c.key.prefersFlats), fontSize = 22.sp, fontWeight = FontWeight.Black)
                        SmallLabel("String ${note.position?.string ?: 0} · Fret ${note.position?.fret ?: 0} · ${durationLabel(note.duration)} · ${note.technique.displayName}")
                    }
                    IconButton({ apply { it.delete(note.id) } }) { Icon(Icons.Filled.Delete, "Delete note", tint = FColors.danger) }
                    IconButton({ session.selection = null }) { Icon(Icons.Filled.Close, "Close editor") }
                }
                EditorRow {
                    Group("Pitch") {
                        Pill("−½") { apply(note.id) { it.transposeNote(note.id, -1) } }
                        Pill("▼") { apply(note.id) { it.stepInScale(note.id, false) } }
                        Pill("▲") { apply(note.id) { it.stepInScale(note.id, true) } }
                        Pill("+½") { apply(note.id) { it.transposeNote(note.id, 1) } }
                    }
                    Group("Fret") {
                        Pill("−") { note.position?.let { pos -> apply(note.id) { it.setPosition(note.id, pos.string, pos.fret - 1) } } }
                        Pill("+") { note.position?.let { pos -> apply(note.id) { it.setPosition(note.id, pos.string, pos.fret + 1) } } }
                        MenuPill("String ${note.position?.string ?: 0}", (1..6).map { s ->
                            val fret = note.pitch - c.tuning.openPitch(s) - c.capo
                            Triple("String $s · fret $fret", fret in 0..mapper.maxRelativeFret) { apply(note.id) { it.setPosition(note.id, s, fret) } }
                        })
                    }
                }
                EditorRow {
                    Group("Length") {
                        DURATIONS.forEach { (name, ticks) -> Pill(name, selected = note.duration == ticks) { apply { it.setDuration(note.id, ticks) } } }
                        val dotted = note.duration in listOf(9, 18, 36, 72, 144)
                        Pill("•", selected = dotted) { apply { it.setDuration(note.id, if (dotted) note.duration * 2 / 3 else note.duration * 3 / 2) } }
                    }
                }
                EditorRow {
                    Group("Move") {
                        Pill("◀") { apply { it.move(note.id, -Ticks.SIXTEENTH) } }
                        Pill("▶") { apply { it.move(note.id, Ticks.SIXTEENTH) } }
                        Pill("+ Note") { var id: String? = null; apply { id = it.insertAfter(note.id, minOf(note.duration, Ticks.EIGHTH)) }; id?.let { select(it) } }
                    }
                    Group("Technique") {
                        val items = Technique.entries.flatMap { t ->
                            if (t == Technique.BEND) listOf(1.0, 2.0, 3.0).filter { it <= c.guitarType.maxBend }.map { a ->
                                Triple("Bend " + when (a) { 1.0 -> "½ step"; 2.0 -> "full"; else -> "1½ steps" }, true) { apply(note.id) { it.setTechnique(note.id, Technique.BEND, a) } }
                            } else listOf(Triple(t.displayName, true) { apply(note.id) { it.setTechnique(note.id, t) } })
                        }
                        MenuPill(note.technique.displayName, items)
                    }
                }
            }
            null -> {}
        }
    }
}

@Composable
private fun EditorRow(content: @Composable () -> Unit) =
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(14.dp)) { content() }

@Composable
private fun Group(title: String, content: @Composable () -> Unit) = Column {
    Text(title.uppercase(), fontSize = 10.sp, color = FColors.textSecondary, letterSpacing = 1.sp)
    Spacer(Modifier.height(4.dp))
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) { content() }
}

@Composable
private fun MenuPill(label: String, items: List<Triple<String, Boolean, () -> Unit>>) {
    var open by remember { mutableStateOf(false) }
    Box {
        Pill("$label ▾") { open = true }
        DropdownMenu(open, { open = false }) {
            items.forEach { (t, enabled, action) -> DropdownMenuItem({ Text(t) }, { open = false; action() }, enabled = enabled) }
        }
    }
}

/** Full-screen practice: large score, loop a section or bars, slow down, count-in and metronome. */
@Composable
fun PracticeScreen(vm: AppViewModel, session: StudioSession, onClose: () -> Unit) {
    val p = vm.playback
    val c = session.composition
    var zoom by remember { mutableStateOf(1.25f) }
    fun currentBar(): Int = p.tick?.let { minOf(c.barCount - 1, it.toInt() / c.timeSignature.measureTicks) } ?: (p.loopBars?.first ?: 0)
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(FColors.background).testTag("practice")) {
            Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClose) { Icon(Icons.Filled.Close, "Close practice mode") }
                Text("Practice", fontSize = 20.sp, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
                Pill("A−") { zoom = maxOf(0.75f, zoom - 0.15f) }
                Spacer(Modifier.width(6.dp))
                Pill("A+") { zoom = minOf(1.6f, zoom + 0.15f) }
            }
            ScoreView(c, session.revision, zoom, ScoreHighlight(p.playingNoteID, playheadTick = p.tick), true, Modifier.weight(1f)) {}
            Column(Modifier.fillMaxWidth().background(FColors.surface).padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                BarRangePicker(c, p.loopBars) { p.setLoopBars(it); if (it != null) p.setLoopEnabled(true) }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Pill("◀ bars") {
                        val r = p.loopBars ?: (currentBar()..currentBar()); val len = r.last - r.first + 1
                        val start = maxOf(0, r.first - len); p.setLoopBars(start..minOf(c.barCount - 1, start + len - 1)); p.setLoopEnabled(true)
                    }
                    Pill("This bar") { val b = currentBar(); p.setLoopBars(b..b); p.setLoopEnabled(true) }
                    Pill("bars ▶") {
                        val r = p.loopBars ?: (currentBar()..currentBar()); val len = r.last - r.first + 1
                        val start = maxOf(0, minOf(c.barCount - len, r.last + 1)); p.setLoopBars(start..minOf(c.barCount - 1, start + len - 1)); p.setLoopEnabled(true)
                    }
                    Pill("Loop", selected = p.loopEnabled) { p.setLoopEnabled(!p.loopEnabled) }
                    Pill("Click", selected = p.metronome) { p.setMetronome(!p.metronome) }
                }
                LabeledSlider("Speed", p.speed.toFloat(), 0.5f..1.5f, "${(p.speed * 100).toInt()}% · ${(c.tempo * p.speed).toInt()} BPM", steps = 19) { p.setSpeed(it.toDouble()) }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(0.5, 0.75, 1.0).forEach { s -> Pill("${(s * 100).toInt()}%", selected = p.speed == s) { p.setSpeed(s) } } }
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                    IconButton({ p.restart() }) { Icon(Icons.Filled.SkipPrevious, "Restart") }
                    Box(Modifier.size(64.dp).background(FColors.accent, CircleShape).clickable { p.togglePlay() }, contentAlignment = Alignment.Center) {
                        Icon(if (p.state == PlaybackController.State.PLAYING) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                            if (p.state == PlaybackController.State.PLAYING) "Pause" else "Play", modifier = Modifier.size(34.dp))
                    }
                    IconButton({ p.stop() }) { Icon(Icons.Filled.Stop, "Stop") }
                }
                if (p.inCountIn) Footnote("Count-in…", FColors.accent)
            }
        }
    }
}
