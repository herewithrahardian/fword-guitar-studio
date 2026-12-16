package app.fword.android

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fword.core.Composition
import app.fword.core.FretboardMapper
import app.fword.core.GenerationRequest
import app.fword.core.GuitarType
import app.fword.core.KeyMode
import app.fword.core.MusicKey
import app.fword.core.PitchSpeller
import app.fword.core.ScaleType
import app.fword.core.Technique
import app.fword.core.Ticks
import app.fword.core.TimeSignature
import app.fword.core.Tuning
import app.fword.core.copy
import app.fword.core.copyBars
import app.fword.core.delete
import app.fword.core.deleteBars
import app.fword.core.duplicate
import app.fword.core.duplicateBars
import app.fword.core.insertBars
import app.fword.core.move
import app.fword.core.paste
import app.fword.core.setGuitarType
import app.fword.core.setKey
import app.fword.core.setTimeSignature
import app.fword.core.stepInScale
import app.fword.core.transpose

/** Note lengths as shown to the user, and the base/dotted/triplet parts of a length. */
object DurationText {
    private val names = mapOf(6 to "1/32", 12 to "1/16", 24 to "1/8", 48 to "1/4", 96 to "1/2", 192 to "1")
    val bases = listOf(6, 12, 24, 48, 96, 192)
    fun name(base: Int) = names[base] ?: "?"

    data class Parts(val base: Int, val dotted: Boolean, val triplet: Boolean)

    fun decompose(ticks: Int): Parts = when {
        ticks in names -> Parts(ticks, false, false)
        ticks % 3 == 0 && ticks * 2 / 3 in names -> Parts(ticks * 2 / 3, true, false)
        ticks % 2 == 0 && ticks * 3 / 2 in names -> Parts(ticks * 3 / 2, false, true)
        else -> Parts(names.keys.minBy { kotlin.math.abs(it - ticks) }, false, false)
    }

    fun label(ticks: Int): String {
        val p = decompose(ticks)
        if (decompose(ticks).let { compose(it) } != ticks) return "%.2f beats".format(ticks / 48.0)
        return when { p.dotted -> "dotted ${name(p.base)}"; p.triplet -> "${name(p.base)} triplet"; else -> name(p.base) }
    }

    fun compose(p: Parts): Int = when { p.dotted && p.base >= 12 -> p.base * 3 / 2; p.triplet -> p.base * 2 / 3; else -> p.base }
}

/**
 * Edit mode input, like a TAB editor: tap a TAB string (or a staff line) to place the cursor,
 * pick a length and type frets. Everything writes the same notes, so notation, TAB and playback
 * stay in step, and every change can be undone.
 */
@Composable
fun EditInputPanel(vm: AppViewModel, session: StudioSession) {
    val c = session.composition
    var tens by remember { mutableStateOf<Int?>(null) }
    fun audition() { session.noteAtCursor?.let { vm.playback.audition(it, session.composition) } }

    Column(Modifier.fillMaxWidth().background(FColors.surface, RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp))
        .padding(horizontal = 12.dp, vertical = 10.dp).testTag("editPanel"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // Where the cursor is.
        val cur = session.cursor ?: EditCursor(0, 3)
        Row(verticalAlignment = Alignment.CenterVertically) {
            val info = cursorText(cur, c) + "\n" + noteText(session, c)
            Column(Modifier.weight(1f).testTag("cursorInfo").semantics { contentDescription = info }) {
                Text(cursorText(cur, c), fontSize = 12.sp, color = FColors.textSecondary)
                Text(noteText(session, c), fontSize = 15.sp, fontWeight = FontWeight.Black, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            IconButton({ session.cursorBack(); audition() }, Modifier.size(40.dp)) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "Cursor back") }
            IconButton({ session.cursorForward(); audition() }, Modifier.size(40.dp)) { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Cursor forward") }
            IconButton({ session.moveCursorString(-1) }, Modifier.size(40.dp)) { Icon(Icons.Filled.KeyboardArrowUp, "String up") }
            IconButton({ session.moveCursorString(1) }, Modifier.size(40.dp)) { Icon(Icons.Filled.KeyboardArrowDown, "String down") }
        }

        // Length for new notes (also changes the note at the cursor).
        val parts = DurationText.decompose(session.inputDuration)
        fun setDuration(p: DurationText.Parts) {
            val d = DurationText.compose(p)
            session.inputDuration = d
            session.noteAtCursor?.let { n -> if (n.duration != d) session.edit { it.setDuration(n.id, d, overwrite = true) } }
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            DurationText.bases.forEach { b ->
                Key(DurationText.name(b), "len$b", selected = parts.base == b) { setDuration(parts.copy(base = b)) }
            }
            Key("•", "lenDot", selected = parts.dotted, enabled = parts.base != 6, description = "Dotted") { setDuration(parts.copy(dotted = !parts.dotted, triplet = false)) }
            Key("3", "lenTriplet", selected = parts.triplet, description = "Triplet") { setDuration(parts.copy(triplet = !parts.triplet, dotted = false)) }
        }

        // Fret keypad: 0–9, with 10+ / 20+ for higher frets.
        val maxFret = FretboardMapper(c).maxRelativeFret
        fun type(fret: Int) { tens = null; session.enterFret(fret)?.let { vm.playback.audition(it, session.composition) } }
        listOf(0..6, 7..9).forEachIndexed { row, digits ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                digits.forEach { d ->
                    val fret = (tens ?: 0) + d
                    Key(if (tens == null) "$d" else "$fret", "fretKey$fret", enabled = fret <= maxFret) { type(fret) }
                }
                if (row == 1) {
                    Key("10+", "tens10", selected = tens == 10, enabled = maxFret >= 10) { tens = if (tens == 10) null else 10 }
                    Key("20+", "tens20", selected = tens == 20, enabled = maxFret >= 20) { tens = if (tens == 20) null else 20 }
                    Key(if (session.autoAdvance) "Auto" else "Stay", "autoAdvance", selected = session.autoAdvance,
                        description = if (session.autoAdvance) "Auto advance on" else "Auto advance off") { session.autoAdvance = !session.autoAdvance }
                    Key("Rest", "restKey", description = "Rest here") { session.restAtCursor() }
                }
            }
        }

        if (session.selectMode || session.selectedIDs.isNotEmpty()) SelectionRow(session) else ActionRow(vm, session)
    }
}

/** A keypad key: equal width with its neighbours, so a whole row always fits on screen. */
@Composable
private fun androidx.compose.foundation.layout.RowScope.Key(text: String, tag: String, selected: Boolean = false, enabled: Boolean = true,
                                                            description: String? = null, fontSize: Int = 14, onClick: () -> Unit) =
    Box(Modifier.weight(1f).heightIn(min = 42.dp).testTag(tag)
        .background(if (selected) FColors.accent else FColors.surfaceHigh, RoundedCornerShape(10.dp))
        .clickable(enabled = enabled, onClick = onClick)
        .let { m -> if (description != null) m.semantics { contentDescription = description } else m }
        .padding(horizontal = 2.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
        Text(text, color = if (enabled) FColors.text else FColors.textSecondary, fontWeight = FontWeight.SemiBold, fontSize = fontSize.sp,
            maxLines = 1, softWrap = false)
    }

private fun cursorText(cur: EditCursor, c: Composition): String {
    val mt = c.timeSignature.measureTicks
    val bar = cur.tick / mt
    val beatTicks = Ticks.WHOLE / maxOf(1, c.timeSignature.beatUnit)
    val beat = (cur.tick - bar * mt).toDouble() / beatTicks + 1
    val beatText = if (beat == Math.floor(beat)) beat.toInt().toString() else "%.3g".format(beat)
    return "Bar ${bar + 1} · Beat $beatText · String ${cur.string}"
}

private fun noteText(session: StudioSession, c: Composition): String {
    val n = session.noteAtCursor
    if (n == null) {
        val inside = session.cursor?.let { c.noteAt(it.tick) }
        return if (inside != null) "Inside ${PitchSpeller.nameMidi(inside.pitch, c.key.prefersFlats)}" else "Rest – type a fret or tap the staff"
    }
    val pos = n.position?.let { "string ${it.string} fret ${it.fret}" } ?: "no fret"
    return "${PitchSpeller.nameMidi(n.pitch, c.key.prefersFlats)} · $pos · ${DurationText.label(n.duration)}"
}

@Composable
private fun ActionRow(vm: AppViewModel, session: StudioSession) {
    val c = session.composition
    val note = session.noteAtCursor
    val bar = session.cursorBar
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (session.clipboard != null) Pill("Paste", Modifier.testTag("paste")) { paste(session) }
        Pill("Select", Modifier.testTag("selectNotes"), selected = session.selectMode) {
            session.selectMode = true
            note?.let { session.selectedIDs = session.selectedIDs + it.id }
        }
        Pill("⌫", Modifier.testTag("deleteNote"), enabled = note != null) { note?.let { n -> session.edit { it.delete(n.id) } } }
        Pill("−½", enabled = note != null) { note?.let { n -> if (session.edit { it.transposeNote(n.id, -1) }) session.noteAtCursor?.let { vm.playback.audition(it, session.composition) } } }
        Pill("+½", enabled = note != null) { note?.let { n -> if (session.edit { it.transposeNote(n.id, 1) }) session.noteAtCursor?.let { vm.playback.audition(it, session.composition) } } }
        DropPill(note?.technique?.displayName ?: "Technique", enabled = note != null, Technique.entries.flatMap { t ->
            if (t == Technique.BEND) listOf(1.0, 2.0, 3.0).filter { it <= c.guitarType.maxBend }.map { a ->
                ("Bend " + when (a) { 1.0 -> "½ step"; 2.0 -> "full"; else -> "1½ steps" }) to { note?.let { n -> session.edit { it.setTechnique(n.id, Technique.BEND, a) } }; Unit }
            } else listOf(t.displayName to { note?.let { n -> session.edit { it.setTechnique(n.id, t) } }; Unit })
        })
        DropPill("Bar ${bar + 1}", true, listOfNotNull(
            "Select bar ${bar + 1}" to { session.selectMode = true; session.selectedIDs = c.noteIDs(bar..bar).toSet() },
            "Copy bar ${bar + 1}" to { session.clipboard = session.editor.copyBars(bar..bar) },
            session.clipboard?.let { "Paste at cursor" to { paste(session) } },
            "Insert empty bar before" to { session.edit { it.insertBars(bar, 1) }; Unit },
            "Insert empty bar after" to { session.edit { it.insertBars(bar + 1, 1) }; Unit },
            "Duplicate bar ${bar + 1}" to { session.edit { it.duplicateBars(bar..bar) }; Unit },
            ("Delete bar ${bar + 1}" to { session.edit { it.deleteBars(bar..bar) }; Unit }).takeIf { c.barCount > 1 },
        ), tag = "barMenu")
    }
}

@Composable
private fun SelectionRow(session: StudioSession) {
    val ids = session.actionIDs
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        Pill("Done", Modifier.testTag("finishSelecting"), selected = true) { session.selectMode = false; session.selectedIDs = emptySet() }
        Text("${session.selectedIDs.size} selected", color = FColors.accent, fontWeight = FontWeight.Bold, fontSize = 13.sp,
            modifier = Modifier.testTag("selectionCount"))
        Pill("Copy", Modifier.testTag("copySelection")) { session.clipboard = session.editor.copy(ids) }
        Pill("Cut") { session.clipboard = session.editor.copy(ids); session.edit { it.delete(ids) } }
        Pill("Paste", enabled = session.clipboard != null) { paste(session) }
        Pill("⌫") { session.edit { it.delete(ids) } }
        Pill("Dup") { var new: List<String> = emptyList(); if (session.edit { new = it.duplicate(ids) }) session.selectedIDs = new.toSet() }
        DropPill("Pitch", true, listOf(
            "Octave up" to { session.edit { it.transpose(ids, 12) }; Unit },
            "Semitone up" to { session.edit { it.transpose(ids, 1) }; Unit },
            "Scale step up" to { session.edit { it.stepInScale(ids, 1) }; Unit },
            "Scale step down" to { session.edit { it.stepInScale(ids, -1) }; Unit },
            "Semitone down" to { session.edit { it.transpose(ids, -1) }; Unit },
            "Octave down" to { session.edit { it.transpose(ids, -12) }; Unit },
        ))
        Pill("◀") { session.edit { it.move(ids, -Ticks.SIXTEENTH) } }
        Pill("▶") { session.edit { it.move(ids, Ticks.SIXTEENTH) } }
        Pill("All") { session.selectedIDs = session.composition.notes.map { it.id }.toSet() }
    }
}

private fun paste(session: StudioSession) {
    val clip = session.clipboard ?: return
    val at = session.cursor?.tick ?: return
    var new: List<String> = emptyList()
    if (session.edit { new = it.paste(clip, at) }) { session.selectedIDs = new.toSet(); session.selectMode = true }
}

@Composable
private fun DropPill(label: String, enabled: Boolean, items: List<Pair<String, () -> Unit>>, tag: String? = null) {
    var open by remember { mutableStateOf(false) }
    Box {
        Pill("$label ▾", if (tag != null) Modifier.testTag(tag) else Modifier, enabled = enabled) { open = true }
        DropdownMenu(open, { open = false }) {
            items.forEach { (t, action) -> DropdownMenuItem({ Text(t) }, { open = false; action() }) }
        }
    }
}

/** Song properties for editing a sheet by hand, applied together as one undo step. */
@Composable
fun SongSettingsDialog(session: StudioSession, onDismiss: () -> Unit) {
    val c = session.composition
    var title by remember { mutableStateOf(c.title) }
    var tempo by remember { mutableIntStateOf(c.tempo) }
    var tonic by remember { mutableIntStateOf(c.key.tonic) }
    var mode by remember { mutableStateOf(c.key.mode) }
    var scale by remember { mutableStateOf(c.scale) }
    var transposeNotes by remember { mutableStateOf(false) }
    var meter by remember { mutableStateOf(c.timeSignature) }
    var tuning by remember { mutableStateOf(c.tuning) }
    var capo by remember { mutableIntStateOf(c.capo) }
    var guitar by remember { mutableStateOf(c.guitarType) }
    var bars by remember { mutableIntStateOf(c.barCount) }
    val lastEnd = c.notes.maxOfOrNull { it.end } ?: 0
    val minBars = maxOf(1, (lastEnd + meter.measureTicks - 1) / meter.measureTicks)
    val meters = if (c.timeSignature in TimeSignature.presets) TimeSignature.presets else TimeSignature.presets + c.timeSignature
    val tunings = if (Tuning.presets.any { it.id == c.tuning.id }) Tuning.presets else Tuning.presets + c.tuning

    AlertDialog(onDismissRequest = onDismiss, title = { Text("Song Settings") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()).testTag("songSettings"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(title, { title = it }, label = { Text("Title") }, singleLine = true)
                Stepper("Tempo (BPM)", tempo, GenerationRequest.tempoRange) { tempo = it }
                Stepper("Bars", bars, minBars..Composition.BAR_LIMIT.last) { bars = it }
                Choice("Key", (0 until 12).toList(), tonic, { MusicKey(it, mode).tonicName }) { tonic = it }
                Choice("Mode", KeyMode.entries, mode, { it.displayName }) { mode = it }
                Choice("Scale", ScaleType.entries, scale, { it.displayName }) { scale = it }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Transpose the notes to the new key", Modifier.weight(1f), fontSize = 14.sp)
                    Switch(transposeNotes, { transposeNotes = it })
                }
                Footnote("Off: only the key signature changes. On: every note moves by the distance between the keys.")
                Choice("Time signature", meters, meter, { it.displayName }) { meter = it }
                Choice("Guitar", GuitarType.entries, guitar, { it.displayName }) { guitar = it }
                Choice("Tuning", tunings, tuning, { it.name }) { tuning = it }
                Choice("Capo", (0..12).toList(), capo, { if (it == 0) "None" else "Fret $it" }) { capo = it }
            }
        },
        confirmButton = {
            TextButton({
                val notes = mutableListOf<String>()
                val key = MusicKey(tonic, mode)
                val ok = session.edit { e ->
                    e.beginGroup()
                    try {
                        val name = title.trim()
                        if (name.isNotEmpty() && name != c.title) e.setTitle(name)
                        if (tempo != c.tempo) e.setTempo(tempo)
                        if (key != c.key || scale != c.scale) notes += e.setKey(key, scale, transposeNotes)
                        if (meter != c.timeSignature) e.setTimeSignature(meter)
                        if (tuning != c.tuning || capo != c.capo) notes += e.setTuning(tuning, capo)
                        if (guitar != c.guitarType) notes += e.setGuitarType(guitar)
                        val current = e.composition.barCount
                        if (bars > current) e.insertBars(current, bars - current)
                        else if (bars < current) e.deleteBars(bars until current)
                    } finally { e.endGroup() }
                }
                if (ok) {
                    if (notes.isNotEmpty()) session.warnings = (session.warnings + notes).distinct()
                    onDismiss()
                }
            }, Modifier.testTag("applySongSettings")) { Text("Apply") }
        },
        dismissButton = { TextButton(onDismiss) { Text("Cancel") } })
}
