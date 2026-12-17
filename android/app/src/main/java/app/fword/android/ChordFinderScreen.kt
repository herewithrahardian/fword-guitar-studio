package app.fword.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fword.core.ChordParseException
import app.fword.core.ChordReading
import app.fword.core.Chords
import app.fword.core.GuitarVoice
import app.fword.core.PitchSpeller
import app.fword.core.Tuning

/** What the Chord Finder shows; kept in the view model so it survives switching tabs. */
class ChordFinderState {
    var mode by mutableStateOf("Frets")
    /** frets[0] is the 6th (lowest) string; null = muted. Starts on an open C chord. */
    var frets by mutableStateOf(listOf<Int?>(null, 3, 2, 0, 1, 0))
    var tuning by mutableStateOf(Tuning.STANDARD)
    var capo by mutableStateOf(0)
    var sound by mutableStateOf(GuitarVoice.ACOUSTIC)
    var typed by mutableStateOf("Asus9")
    var selectedVoicing by mutableStateOf<String?>(null)

    fun setFret(index: Int, fret: Int?) { frets = frets.toMutableList().also { it[index] = fret } }
}

private val examples = listOf("Asus9", "B11add9", "G on B", "Cmaj7", "F#m7b5", "D/F#", "E7#9")
private const val MAX_FRET = 15

/**
 * Chord finder: tap a shape on the fretboard to get its name, or type a chord name (Asus9, B11add9,
 * G on B …) to get its notes and shapes. All of it runs on the phone.
 */
@Composable
fun ChordFinderScreen(vm: AppViewModel) {
    val st = vm.chords
    BackHandler { vm.chordFinderOpen = false }
    fun strum(frets: List<Int?>) = vm.playback.strum(frets, st.tuning, st.capo, st.sound)
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton({ vm.chordFinderOpen = false }, Modifier.testTag("chordBack")) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            ScreenTitle("Chord Finder")
        }
        Segmented(listOf("Frets", "Name"), st.mode, { it }, tag = "chordMode") { st.mode = it }
        Card {
            Choice("Tuning", Tuning.presets, st.tuning, { it.name }, tag = "chordTuning") { st.tuning = it }
            Stepper("Capo", st.capo, 0..9) { st.capo = it }
            Choice("Sound", GuitarVoice.values().toList(), st.sound, { it.displayName }, tag = "chordSound") { st.sound = it }
        }
        if (st.mode == "Frets") FretsMode(st, ::strum) else NameMode(st, ::strum)
        Footnote("Chord names, notes and shapes are worked out on this phone from music theory. Nothing is sent anywhere.")
        Spacer(Modifier.height(16.dp))
    }
}

@Composable
private fun FretsMode(st: ChordFinderState, strum: (List<Int?>) -> Unit) {
    val names = Chords.name(st.frets, st.tuning, st.capo, limit = 5)
    Card {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("Shape ${Chords.shapeString(st.frets)}", fontFamily = FontFamily.Monospace, fontSize = 13.sp, color = FColors.textSecondary,
                modifier = Modifier.testTag("chordShape"))
            Grow()
            if (st.capo > 0) Text("Capo ${st.capo}", color = FColors.warning, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
        val best = names.firstOrNull()
        if (best != null) {
            Text(best.symbol, fontSize = 40.sp, fontWeight = FontWeight.Black, modifier = Modifier.testTag("chordSymbol"))
            best.onName?.let { Text("Said as “$it”", color = FColors.accent, fontWeight = FontWeight.SemiBold, modifier = Modifier.testTag("chordOnName")) }
            SmallLabel(best.description)
            ToneChips(best.tones.map { it.label }, best.toneNames)
            if (best.aliases.isNotEmpty()) SmallLabel("Also written: ${best.aliases.joinToString(", ")}")
            if (st.capo > 0) Chords.name(st.frets, st.tuning, 0, limit = 1).firstOrNull()?.let {
                SmallLabel("Sounds as ${best.symbol}; the shape is ${it.symbol} without the capo.")
            }
            if (names.size > 1) Text("Other names for these notes: ${names.drop(1).joinToString(", ") { it.symbol }}",
                color = FColors.textSecondary, fontSize = 13.sp, modifier = Modifier.testTag("chordOtherNames"))
        } else {
            Text(if (st.frets.all { it == null }) "No strings" else "—", fontSize = 40.sp, fontWeight = FontWeight.Black, color = FColors.textSecondary,
                modifier = Modifier.testTag("chordSymbol"))
            val notes = Chords.pitches(st.frets, st.tuning, st.capo).map { it % 12 }.toSortedSet().map { PitchSpeller.name(it, false) }
            SmallLabel(if (notes.size < 2) "Play at least two different notes to name a chord." else "${notes.joinToString(" ")} is not a chord with a usual name.")
        }
    }
    Fretboard(st)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        PrimaryButton("Play", Modifier.weight(1f).testTag("playChord"), enabled = st.frets.any { it != null }, icon = Icons.Filled.PlayArrow) { strum(st.frets) }
        Box(Modifier.weight(1f).height(52.dp).background(FColors.surfaceHigh, RoundedCornerShape(14.dp)).clickable { st.frets = List(6) { null } }
            .testTag("clearChord").semantics { contentDescription = "Clear" }, contentAlignment = Alignment.Center) {
            Row(verticalAlignment = Alignment.CenterVertically) { Icon(Icons.Filled.Clear, null); Spacer(Modifier.width(6.dp)); Text("Clear", fontWeight = FontWeight.Bold) }
        }
    }
    SmallLabel("Tap a fret to put a finger there, tap it again to play the string open. Tap the left column to mute or open a string.")
}

/** Strings from the 1st (top, like TAB) to the 6th; a mute/open column, then frets 1 … 15. */
@Composable
private fun Fretboard(st: ChordFinderState) {
    val labels = st.tuning.stringLabelsHighToLow
    Column(Modifier.horizontalScroll(rememberScrollState()).background(FColors.surface, RoundedCornerShape(10.dp))) {
        Row {
            Spacer(Modifier.width(58.dp))
            for (f in 1..MAX_FRET) Box(Modifier.width(44.dp), contentAlignment = Alignment.Center) {
                Text("$f", fontSize = 11.sp, color = if (f in listOf(3, 5, 7, 9, 12, 15)) FColors.accent else FColors.textSecondary)
            }
        }
        for (row in 0 until 6) {
            val index = 5 - row
            val string = row + 1
            val fret = st.frets[index]
            Row {
                Box(Modifier.size(58.dp, 40.dp).background(FColors.surfaceHigh).clickable { st.setFret(index, if (fret == null) 0 else null) }
                    .testTag("nut_$string").semantics { contentDescription = "String $string " + when (fret) { null -> "muted"; 0 -> "open"; else -> "fret $fret" } },
                    contentAlignment = Alignment.Center) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(labels[row], fontSize = 12.sp, color = FColors.textSecondary, modifier = Modifier.width(22.dp))
                        Text(when (fret) { null -> "×"; 0 -> "○"; else -> "" }, fontSize = 17.sp, fontWeight = FontWeight.Bold,
                            color = if (fret == null) FColors.warning else FColors.text, modifier = Modifier.width(22.dp))
                    }
                }
                for (f in 1..MAX_FRET) {
                    val on = fret == f
                    Box(Modifier.size(44.dp, 40.dp).clickable { st.setFret(index, if (on) 0 else f) }
                        .testTag("fret_${string}_$f").semantics { contentDescription = "String $string fret $f"; selected = on },
                        contentAlignment = Alignment.Center) {
                        Canvas(Modifier.fillMaxSize()) {
                            val y = size.height / 2
                            drawLine(Color.White.copy(alpha = 0.35f), Offset(0f, y), Offset(size.width, y), strokeWidth = (string * 0.6f + 0.6f))
                            drawLine(Color.White.copy(alpha = 0.18f), Offset(size.width - 1, 0f), Offset(size.width - 1, size.height), strokeWidth = 2f)
                        }
                        if (on) Box(Modifier.size(28.dp).background(FColors.accent, CircleShape), contentAlignment = Alignment.Center) {
                            Text("$f", fontSize = 11.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ToneChips(labels: List<String>, names: List<String>) {
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        labels.zip(names).forEach { (label, name) ->
            Column(Modifier.background(FColors.accentSoft, RoundedCornerShape(8.dp)).padding(horizontal = 10.dp, vertical = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                Text(name, fontWeight = FontWeight.Bold, fontSize = 15.sp)
                Text(label, color = FColors.accent, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun NameMode(st: ChordFinderState, strum: (List<Int?>) -> Unit) {
    OutlinedTextField(st.typed, { st.typed = it }, Modifier.fillMaxWidth().testTag("chordNameField"), singleLine = true,
        label = { Text("Chord name") }, placeholder = { Text("e.g. Asus9, B11add9, G on B") },
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false))
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        examples.forEach { e -> Pill(e, Modifier.testTag("example_$e")) { st.typed = e } }
    }
    val (readings, error) = try {
        Chords.parse(st.typed) to null
    } catch (e: ChordParseException) {
        emptyList<ChordReading>() to (e.message ?: "This is not a chord name I can read.")
    }
    if (error != null) {
        Box(Modifier.testTag("chordError")) { Notice(error) }
    } else {
        if (readings.size > 1) Text("“${st.typed}” can be read ${readings.size} ways:", fontWeight = FontWeight.SemiBold)
        readings.forEachIndexed { i, r -> ReadingCard(st, r, i, strum) }
    }
}

@Composable
private fun ReadingCard(st: ChordFinderState, r: ChordReading, index: Int, strum: (List<Int?>) -> Unit) {
    val shapes = Chords.voicings(r, st.tuning, st.capo)
    Card {
        Text(r.symbol, fontSize = 34.sp, fontWeight = FontWeight.Black, modifier = Modifier.testTag("readingSymbol_$index"))
        r.onName?.let { Text("Said as “$it”", color = FColors.accent, fontWeight = FontWeight.SemiBold) }
        SmallLabel("${r.rootName} ${r.quality}${r.bassName?.let { ", $it in the bass" } ?: ""}")
        val foreignBass = r.bass != null && r.bass !in r.pitchClasses
        Box(Modifier.testTag("readingTones_$index")) {
            ToneChips(r.tones.map { it.label } + (if (foreignBass) listOf("bass") else emptyList()),
                r.toneNames + (if (foreignBass) listOf(r.bassName ?: "") else emptyList()))
        }
        if (r.optional.isNotEmpty()) SmallLabel("Shapes may leave out: ${r.optional.sorted().joinToString(", ") { it.label }}")
        r.notes.forEach { note ->
            Row(verticalAlignment = Alignment.Top) {
                Icon(Icons.Filled.Info, null, tint = FColors.warning, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(note, color = FColors.warning, fontSize = 13.sp)
            }
        }
        if (shapes.isEmpty()) {
            SmallLabel("No playable shape within frets 0–15 on this tuning.")
        } else {
            SmallLabel("Tap a shape to hear it")
            Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                shapes.forEachIndexed { j, v ->
                    val key = "$index|${v.shape}"
                    Column(Modifier.background(if (st.selectedVoicing == key) FColors.accentSoft else FColors.surfaceHigh, RoundedCornerShape(10.dp))
                        .clickable { st.selectedVoicing = key; strum(v.frets) }.testTag("voicing_${index}_$j")
                        .semantics { contentDescription = "Shape ${v.shape}" }.padding(6.dp),
                        horizontalAlignment = Alignment.CenterHorizontally) {
                        ChordDiagram(v.frets)
                        Text(v.shape, fontFamily = FontFamily.Monospace, fontSize = 11.sp, color = FColors.textSecondary)
                    }
                }
            }
            val selected = shapes.firstOrNull { "$index|${it.shape}" == st.selectedVoicing }
            if (selected != null) {
                TextButton({ st.frets = selected.frets; st.mode = "Frets" }, Modifier.testTag("openOnFretboard_$index")) {
                    Text("Open ${selected.shape} on the fretboard", fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

/** A chord box: strings vertical (6th on the left), frets down, × and ○ above the nut. */
@Composable
fun ChordDiagram(frets: List<Int?>) {
    val fretted = frets.filterNotNull().filter { it > 0 }
    val top = if ((fretted.maxOrNull() ?: 0) <= 5) 1 else fretted.minOrNull() ?: 1
    Column(Modifier.width(86.dp)) {
        Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 2.dp), horizontalArrangement = Arrangement.SpaceBetween) {
            frets.forEach { f ->
                Text(when (f) { null -> "×"; 0 -> "○"; else -> " " }, fontSize = 10.sp, fontWeight = FontWeight.Bold,
                    color = if (f == null) FColors.warning else FColors.text)
            }
        }
        Row {
            Box(Modifier.width(12.dp)) { if (top > 1) Text("$top", fontSize = 9.sp, color = FColors.textSecondary) }
            Canvas(Modifier.size(72.dp, 86.dp)) {
                val rows = 5
                val w = (size.width - 8f) / 5f
                val h = size.height / rows
                val x0 = 4f
                val line = Color.White.copy(alpha = 0.55f)
                for (s in 0 until 6) drawLine(line, Offset(x0 + s * w, 0f), Offset(x0 + s * w, rows * h), strokeWidth = 2f)
                for (r in 0..rows) drawLine(line, Offset(x0, r * h), Offset(x0 + 5 * w, r * h), strokeWidth = if (r == 0 && top == 1) 6f else 2f)
                frets.forEachIndexed { s, f ->
                    if (f != null && f > 0) {
                        val row = (f - top) + 0.5f
                        drawCircle(Color(0xFF9E61FF), radius = minOf(w, h) * 0.36f, center = Offset(x0 + s * w, row * h))
                    }
                }
            }
        }
    }
}
