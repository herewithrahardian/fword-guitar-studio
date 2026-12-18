package app.fword.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Piano
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.fword.core.ChordChangeMelody
import app.fword.core.ChordChangeReport
import app.fword.core.ChordEvent
import app.fword.core.ChordPad
import app.fword.core.ChordProgression
import app.fword.core.Composition
import app.fword.core.Genre
import app.fword.core.ScaleType
import app.fword.core.addChord
import app.fword.core.changeChord
import app.fword.core.chordAt
import app.fword.core.removeChord
import app.fword.core.setProgression

/** What a chord edit did, as shown under the Apply button. */
private fun describe(r: ChordChangeReport, from: String, to: String, melody: ChordChangeMelody): String {
    val chords = if (r.chordsChanged == 1) "" else " (${r.chordsChanged} chords)"
    if (melody != ChordChangeMelody.FOLLOW) return "$from → $to$chords. Notes kept as they were."
    val notes = when (r.notesMoved) {
        0 -> "No note had to move: they all fit $to."
        1 -> "1 note moved to the nearest note that fits $to."
        else -> "${r.notesMoved} notes moved to the nearest notes that fit $to."
    }
    return "$from → $to$chords. $notes Undo restores it."
}

private sealed class ChordPage {
    data object List : ChordPage()
    data class Change(val chordID: String) : ChordPage()
    data object Replace : ChordPage()
}

/**
 * The Studio's chords: the list of the song's chords, Change Chord (opened from the list or by
 * tapping a chord above the score), adding a chord and replacing the whole progression.
 * [startChordID] opens Change Chord for that chord directly.
 */
@Composable
fun ChordsDialog(vm: AppViewModel, session: StudioSession, startChordID: String?, onClose: () -> Unit) {
    val direct = startChordID != null
    var page by remember { mutableStateOf<ChordPage>(if (startChordID != null) ChordPage.Change(startChordID) else ChordPage.List) }
    fun back() { if (direct || page == ChordPage.List) onClose() else page = ChordPage.List }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        BackHandler { back() }
        Column(Modifier.fillMaxSize().background(FColors.background).testTag("chordsDialog")) {
            val title = when (val p = page) {
                ChordPage.List -> "Chords"
                is ChordPage.Change -> "Change Chord"
                ChordPage.Replace -> if (session.composition.chords.isEmpty()) "Set Progression" else "Replace Progression"
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                if (page != ChordPage.List && !direct) IconButton(::back, Modifier.testTag("chordsBack")) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
                else Spacer(Modifier.width(12.dp))
                Text(title, fontSize = 20.sp, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
                TextButton(onClose, Modifier.testTag("chordsDone")) { Text("Done") }
            }
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp)) {
                when (val p = page) {
                    ChordPage.List -> ChordListPage(vm, session, onChange = { page = ChordPage.Change(it) }, onReplace = { page = ChordPage.Replace })
                    is ChordPage.Change -> ChordChangePage(vm, session, p.chordID, onFollow = { page = ChordPage.Change(it) }, onRemoved = ::back)
                    ChordPage.Replace -> ReplaceProgressionPage(vm, session)
                }
                Spacer(Modifier.height(32.dp))
            }
        }
    }
}

private fun position(c: Composition, tick: Int): String {
    val ts = c.timeSignature
    val beatTicks = ts.measureTicks / maxOf(1, ts.beats)
    val beat = (tick % ts.measureTicks) / maxOf(1, beatTicks) + 1
    return "Bar ${tick / ts.measureTicks + 1}" + if (beat == 1) "" else ", beat $beat"
}

@Composable
private fun ChordListPage(vm: AppViewModel, session: StudioSession, onChange: (String) -> Unit, onReplace: () -> Unit) {
    val c = session.composition
    val ts = c.timeSignature
    // "Add a chord" starts at the edit cursor (or the selected note) when there is one.
    val startTick = session.cursor?.tick ?: session.selectedNote?.start
    var addBar by remember { mutableIntStateOf(startTick?.let { (it / ts.measureTicks + 1).coerceIn(1, maxOf(1, c.barCount)) } ?: 1) }
    var addBeat by remember { mutableIntStateOf(startTick?.let { ((it % ts.measureTicks) / maxOf(1, ts.measureTicks / maxOf(1, ts.beats)) + 1).coerceIn(1, maxOf(1, ts.beats)) } ?: 1) }
    var addSymbol by remember { mutableStateOf<String?>(null) }
    var sevenths by remember { mutableStateOf(false) }

    SectionHeader("Chords in this song")
    Card {
        if (c.chords.isEmpty()) SmallLabel("This song has no chords yet. Add one below, or set a progression.")
        for (chord in c.chords) {
            Row(Modifier.fillMaxWidth().clickable { onChange(chord.id) }.testTag("chordRow.${chord.symbol}").padding(vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(position(c, chord.start), fontSize = 13.sp, fontFamily = FontFamily.Monospace, color = FColors.textSecondary, modifier = Modifier.width(110.dp))
                Text(chord.symbol, fontWeight = FontWeight.Bold, fontSize = 17.sp, modifier = Modifier.weight(1f))
                Text(ChordPad.romanOf(chord.symbol, c.key) ?: "", color = FColors.mutedBlue, fontSize = 14.sp)
                Text("  ›", color = FColors.textSecondary)
            }
        }
        Pill(if (c.chords.isEmpty()) "Set a progression…" else "Replace the whole progression…", Modifier.fillMaxWidth().testTag("replaceProgression"), onClick = onReplace)
    }
    Footnote("Chords play on the keyboard pad (switch it in the transport bar) and are saved with the song and in MusicXML and MIDI exports.")

    SectionHeader("Add a chord")
    Card {
        Stepper("Bar", addBar, 1..maxOf(1, c.barCount)) { addBar = it }
        Stepper("Beat", addBeat, 1..maxOf(1, ts.beats)) { addBeat = it }
        Row(verticalAlignment = Alignment.CenterVertically) { Text("7th chords", Modifier.weight(1f)); Switch(sevenths, { sevenths = it }) }
        ChordPadGrid(c.key, c.scale, sevenths, addSymbol) { addSymbol = it; vm.playback.previewChord(it) }
        ChordTextEntry { addSymbol = it; vm.playback.previewChord(it) }
        PrimaryButton(addSymbol?.let { "Add $it at bar $addBar, beat $addBeat" } ?: "Pick a chord to add", Modifier.testTag("addChordApply"), enabled = addSymbol != null) {
            val symbol = addSymbol ?: return@PrimaryButton
            val tick = (addBar - 1) * ts.measureTicks + (addBeat - 1) * (ts.measureTicks / maxOf(1, ts.beats))
            if (session.edit { it.addChord(tick, symbol) }) { addSymbol = null; vm.compositionDidChange() }
        }
    }
    Footnote("The new chord lasts until the next chord. A chord already sounding there is split. Notes are not changed; use Change Chord to move them.")
}

/**
 * Pick a new chord for one chord of the song (or all chords with the same symbol). With "Melody
 * follows", the notes under it move the shortest distance to fit the new chord and are fingered
 * again. One undo step per Apply.
 */
@Composable
private fun ChordChangePage(vm: AppViewModel, session: StudioSession, chordID: String, onFollow: (String) -> Unit, onRemoved: () -> Unit) {
    val c = session.composition
    val chord = c.chords.firstOrNull { it.id == chordID }
    var pending by remember(chordID) { mutableStateOf<String?>(null) }
    var melody by remember { mutableStateOf(ChordChangeMelody.FOLLOW) }
    var allMatching by remember(chordID) { mutableStateOf(false) }
    var sevenths by remember { mutableStateOf(false) }
    var report by remember { mutableStateOf<String?>(null) }
    if (chord == null) {
        Spacer(Modifier.height(16.dp))
        SmallLabel("This chord is no longer in the song.")
        return
    }
    CurrentChord(vm, c, chord, pending)
    SectionHeader("New chord")
    Card {
        Row(verticalAlignment = Alignment.CenterVertically) { Text("7th chords", Modifier.weight(1f)); Switch(sevenths, { sevenths = it }) }
        ChordPadGrid(c.key, c.scale, sevenths, pending ?: chord.symbol) { pending = it; report = null; vm.playback.previewChord(it) }
        ChordTextEntry { pending = it; report = null; vm.playback.previewChord(it) }
    }
    Footnote("Tap a pad to hear it. Nothing changes until you tap Apply.")
    SectionHeader("Melody")
    Card {
        Segmented(ChordChangeMelody.entries, melody, { if (it == ChordChangeMelody.FOLLOW) "Melody follows" else "Keep notes" }, tag = "chordChangeMelody") { melody = it }
        val same = c.chords.count { it.symbol == chord.symbol }
        if (same > 1) {
            Row(Modifier.testTag("chordChangeAll"), verticalAlignment = Alignment.CenterVertically) {
                Text("Change all $same ${chord.symbol} chords", Modifier.weight(1f)); Switch(allMatching, { allMatching = it })
            }
        }
        PrimaryButton(pending?.let { "Apply ${chord.symbol} → $it" } ?: "Pick a new chord", Modifier.testTag("chordChangeApply"),
            enabled = pending != null && pending != chord.symbol) {
            val to = pending ?: return@PrimaryButton
            val from = chord.symbol
            val start = chord.start
            var result: ChordChangeReport? = null
            if (session.edit { result = it.changeChord(chordID, to, melody, allMatching) }) {
                vm.compositionDidChange()
                result?.let { report = describe(it, from, to, melody) }
                pending = null
                allMatching = false
                // A chord that now matches its neighbour is merged into it: keep following that chord.
                session.composition.chordAt(start)?.let { if (it.id != chordID) onFollow(it.id) }
            }
        }
        report?.let { Text(it, fontSize = 13.sp, color = FColors.textSecondary, modifier = Modifier.testTag("chordChangeReport")) }
    }
    Footnote(if (melody == ChordChangeMelody.FOLLOW)
        "Notes that start under this chord move to the nearest notes that fit the new one: chord tones to the nearest new chord tone, other notes stay in the scale unless the new chord changes them. The TAB is fingered again."
    else "Only the chord symbol changes; the notes stay where they are.")
    Spacer(Modifier.height(8.dp))
    Pill("Remove this chord", Modifier.fillMaxWidth().testTag("removeChord")) {
        if (session.edit { it.removeChord(chordID) }) { vm.compositionDidChange(); onRemoved() }
    }
    Footnote("The chord before it keeps sounding in its place. Notes are not changed.")
}

@Composable
private fun CurrentChord(vm: AppViewModel, c: Composition, chord: ChordEvent, pending: String?) {
    val mt = c.timeSignature.measureTicks
    val first = chord.start / mt + 1
    val last = (chord.end - 1) / mt + 1
    val bars = if (first == last) "Bar $first" else "Bars $first–$last"
    val notes = c.notes.count { chord.start <= it.start && it.start < chord.end }
    Spacer(Modifier.height(8.dp))
    Card {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(chord.symbol, fontSize = 28.sp, fontWeight = FontWeight.Bold, modifier = Modifier.testTag("currentChord"))
            ChordPad.romanOf(chord.symbol, c.key)?.let { Text("  $it", fontSize = 16.sp, color = FColors.mutedBlue) }
            if (pending != null && pending != chord.symbol) {
                Text("  →  ", color = FColors.textSecondary)
                Text(pending, fontSize = 28.sp, fontWeight = FontWeight.Bold, color = FColors.accent)
            }
            Grow()
            IconButton({ vm.playback.previewChord(chord.symbol) }) { Icon(Icons.AutoMirrored.Filled.VolumeUp, "Play ${chord.symbol}") }
        }
        SmallLabel("$bars · $notes note${if (notes == 1) "" else "s"} start under it · ${c.key.displayName}")
    }
}

/** Replaces the song's chords with a progression, fitting the melody bar by bar. */
@Composable
private fun ReplaceProgressionPage(vm: AppViewModel, session: StudioSession) {
    val c = session.composition
    var progression by remember {
        mutableStateOf(ChordProgression.reading(c.chords, c.barCount, c.timeSignature)
            ?: starterProgression(c.key, c.genre == Genre.BLUES || c.scale == ScaleType.BLUES))
    }
    var melody by remember { mutableStateOf(ChordChangeMelody.FOLLOW) }
    var report by remember { mutableStateOf<String?>(null) }
    SectionHeader("New progression")
    Card {
        ProgressionBuilder(vm, progression, c.key, c.scale, c.barCount, c.tempo, c.timeSignature) { progression = it; report = null }
    }
    SectionHeader("Melody")
    Card {
        Segmented(ChordChangeMelody.entries, melody, { if (it == ChordChangeMelody.FOLLOW) "Melody follows" else "Keep notes" }) { melody = it }
        PrimaryButton("Apply to the whole song", Modifier.testTag("replaceProgressionApply"), enabled = progression.symbols.isNotEmpty(), icon = Icons.Filled.Piano) {
            var result: ChordChangeReport? = null
            if (session.edit { result = it.setProgression(progression.symbols, progression.barsPerChord, melody) }) {
                vm.compositionDidChange()
                result?.let { r ->
                    report = if (melody == ChordChangeMelody.FOLLOW)
                        "Progression set (${r.chordsChanged} chords). ${r.notesMoved} note${if (r.notesMoved == 1) "" else "s"} moved to fit the new chords. Undo restores it."
                    else "Progression set (${r.chordsChanged} chords). Notes kept as they were."
                }
            }
        }
        report?.let { Text(it, fontSize = 13.sp, color = FColors.textSecondary, modifier = Modifier.testTag("replaceProgressionReport")) }
    }
    Footnote(if (melody == ChordChangeMelody.FOLLOW)
        "Each note moves the shortest distance from the chord it was written over to the new chord of its bar. Notes in bars that had no chord stay."
    else "Only the chords change.")
}
