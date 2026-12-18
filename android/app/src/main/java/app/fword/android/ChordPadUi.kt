package app.fword.android

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fword.core.ChordInfo
import app.fword.core.ChordPad
import app.fword.core.ChordProgression
import app.fword.core.GenerationRequest
import app.fword.core.Genre
import app.fword.core.LocalMelodyGenerator
import app.fword.core.MelodyStyle
import app.fword.core.MusicKey
import app.fword.core.ScaleType
import app.fword.core.TimeSignature

/**
 * Keyboard-style chord pads for a key: the seven chords of the key with their Roman numerals and
 * common chords borrowed from outside it. Used by Generate and by the Studio's chord change.
 */
@Composable
fun ChordPadGrid(key: MusicKey, scale: ScaleType, sevenths: Boolean, highlighted: String?, onTap: (String) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        SmallLabel("In ${key.displayName}")
        PadRow(ChordPad.diatonic(key, scale, sevenths), highlighted, onTap)
        SmallLabel("Borrowed")
        PadRow(ChordPad.borrowed(key, scale), highlighted, onTap)
    }
}

@Composable
private fun PadRow(pads: List<ChordPad.PadChord>, highlighted: String?, onTap: (String) -> Unit) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (pad in pads) {
            val on = pad.symbol == highlighted
            Column(
                Modifier.width(72.dp).heightIn(min = 50.dp)
                    .background(if (on) FColors.accent else FColors.surfaceHigh, RoundedCornerShape(10.dp))
                    .border(1.dp, FColors.stroke, RoundedCornerShape(10.dp))
                    .clickable { onTap(pad.symbol) }
                    .semantics { contentDescription = "${pad.symbol}, ${pad.roman}" }
                    .testTag("chordPad.${pad.symbol}")
                    .padding(vertical = 6.dp, horizontal = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(pad.roman, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = if (on) FColors.text else FColors.textSecondary, maxLines = 1)
                Text(pad.symbol, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = FColors.text, maxLines = 1)
            }
        }
    }
}

/** A text field for any chord the parser reads (the same parser as the Chord Finder). */
@Composable
fun ChordTextEntry(placeholder: String = "Type any chord, e.g. Asus2, G/B, E7#9", onAdd: (String) -> Unit) {
    var text by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    fun add() {
        val t = text.trim()
        if (t.isEmpty()) return
        val info = ChordInfo.of(t)
        if (info == null) { error = "“$t” is not a chord symbol F WORD can read."; return }
        error = null
        text = ""
        onAdd(info.symbol)
    }
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(text, { text = it.take(40) }, Modifier.weight(1f).testTag("chordTextField"), placeholder = { Text(placeholder, fontSize = 13.sp) }, singleLine = true)
            TextButton(::add, Modifier.testTag("chordTextAdd"), enabled = text.isNotBlank()) { Text("Add") }
        }
        error?.let { Footnote(it, FColors.warning) }
    }
}

/** A row of chord chips with their Roman numerals; scrolls sideways for long progressions. */
@Composable
fun ProgressionStrip(symbols: List<String>, key: MusicKey, selected: Int?, label: (Int) -> String, modifier: Modifier = Modifier, onTap: (Int) -> Unit) {
    Row(modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        symbols.forEachIndexed { i, symbol ->
            Column(
                Modifier.background(if (i == selected) FColors.accent else FColors.surfaceHigh, RoundedCornerShape(8.dp))
                    .border(1.dp, FColors.stroke, RoundedCornerShape(8.dp))
                    .clickable { onTap(i) }
                    .testTag("progressionChord.$i")
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(label(i), fontSize = 11.sp, color = FColors.textSecondary)
                Text(symbol, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = FColors.text)
                Text(ChordPad.romanOf(symbol, key) ?: " ", fontSize = 11.sp, color = FColors.mutedBlue)
            }
        }
    }
}

/** Plays a progression on the keyboard pad at the song's tempo (each chord 0.8–4 s, first 16). */
@Composable
fun ProgressionPlayButton(vm: AppViewModel, symbols: List<String>, barsPerChord: Int, tempo: Int, timeSignature: TimeSignature) {
    val p = vm.playback
    if (p.isPreviewingProgression) {
        TextButton({ p.stopPreview() }, Modifier.testTag("progressionPlay")) { Icon(Icons.Filled.Stop, null); Text(" Stop") }
    } else {
        TextButton({
            val barSeconds = 60.0 / maxOf(1, tempo) * timeSignature.beats * 4.0 / timeSignature.beatUnit
            p.previewProgression(symbols.take(16), (barSeconds * barsPerChord).coerceIn(0.8, 4.0))
        }, Modifier.testTag("progressionPlay"), enabled = symbols.isNotEmpty()) { Icon(Icons.Filled.PlayArrow, null); Text(" Play chords") }
    }
}

/**
 * Rows to build a progression: the chords so far (tap one to replace or remove it), how many bars
 * each lasts, keyboard pads, presets and a field for any chord. Put it in a Card.
 */
@Composable
fun ProgressionBuilder(vm: AppViewModel, progression: ChordProgression, key: MusicKey, scale: ScaleType, bars: Int, tempo: Int,
                       timeSignature: TimeSignature, onChange: (ChordProgression) -> Unit) {
    var sevenths by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Int?>(null) }
    var limitNote by remember { mutableStateOf(false) }
    var presetsOpen by remember { mutableStateOf(false) }
    val symbols = progression.symbols
    if (selected != null && selected!! !in symbols.indices) selected = null

    fun place(symbol: String) {
        val i = selected
        if (i != null && i in symbols.indices) {
            onChange(progression.copy(symbols = symbols.toMutableList().also { it[i] = symbol }))
            selected = null
            return
        }
        if (symbols.size >= ChordProgression.lengthRange.last) { limitNote = true; return }
        limitNote = false
        onChange(progression.copy(symbols = symbols + symbol))
    }

    if (symbols.isEmpty()) {
        SmallLabel("Tap pads below to build a progression.")
    } else {
        ProgressionStrip(symbols, key, selected, { "${it + 1}" }, Modifier.testTag("progressionStrip")) { i ->
            selected = if (selected == i) null else i
            vm.playback.previewChord(symbols[i])
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            ProgressionPlayButton(vm, symbols, progression.barsPerChord, tempo, timeSignature)
            Grow()
            TextButton({
                val i = selected
                onChange(progression.copy(symbols = if (i != null && i in symbols.indices) symbols.filterIndexed { k, _ -> k != i } else symbols.dropLast(1)))
                selected = null; limitNote = false
            }, Modifier.testTag("progressionRemove")) { Text(if (selected == null) "Remove last" else "Remove") }
            TextButton({ onChange(progression.copy(symbols = emptyList())); selected = null }, Modifier.testTag("progressionClear")) { Text("Clear", color = FColors.danger) }
        }
        selected?.let { Footnote("Tap a pad to replace chord ${it + 1}. Tap the chord again to add at the end instead.", FColors.accent) }
    }
    Box(Modifier.testTag("barsPerChord")) {
        Stepper("Each chord (bars)", progression.barsPerChord, ChordProgression.barsPerChordRange) { onChange(progression.copy(barsPerChord = it)) }
    }
    if (symbols.isNotEmpty()) {
        val span = symbols.size * progression.barsPerChord
        SmallLabel(when {
            span == bars -> "$span bars: covers the whole song once."
            span < bars -> "$span bars, repeated to fill $bars bars."
            else -> "$span bars, but the song has $bars: only the first $bars are used."
        })
    }
    Row(verticalAlignment = Alignment.CenterVertically) { Text("7th chords", Modifier.weight(1f), color = FColors.text); Switch(sevenths, { sevenths = it }) }
    ChordPadGrid(key, scale, sevenths, selected?.let { symbols.getOrNull(it) }) { symbol ->
        vm.playback.previewChord(symbol)
        place(symbol)
    }
    if (limitNote) Footnote("A progression holds up to ${ChordProgression.lengthRange.last} chords; it repeats to fill the song.", FColors.warning)
    Box {
        Pill("Progression presets…", Modifier.fillMaxWidth().testTag("progressionPresets")) { presetsOpen = true }
        DropdownMenu(presetsOpen, onDismissRequest = { presetsOpen = false }) {
            for (preset in ChordPad.presets(key.mode)) {
                DropdownMenuItem(text = { Text(preset.name) }, modifier = Modifier.testTag("preset.${preset.name}"), onClick = {
                    presetsOpen = false
                    onChange(ChordProgression(preset.romans.mapNotNull { ChordPad.resolve(it, key) }, 1))
                    selected = null; limitNote = false
                })
            }
        }
    }
    ChordTextEntry { place(it) }
}

/** A first progression for a key: a preset (the 12-bar blues for blues). */
fun starterProgression(key: MusicKey, blues: Boolean): ChordProgression {
    val presets = ChordPad.presets(key.mode)
    val preset = (if (blues) presets.firstOrNull { it.name.contains("blues", ignoreCase = true) } else null) ?: presets.firstOrNull()
    return ChordProgression(preset?.romans?.mapNotNull { ChordPad.resolve(it, key) } ?: emptyList(), 1)
}

fun GenerationRequest.wantsBlues() = genre == Genre.BLUES || scale == ScaleType.BLUES || style == MelodyStyle.BLUES_LICKS

/** The Generate screen's chord section: Auto (the generator picks the chords, previewed here) or chosen chords. */
@Composable
fun ChordProgressionSection(vm: AppViewModel, useCustom: Boolean, progression: ChordProgression, request: GenerationRequest,
                            onUseCustom: (Boolean) -> Unit, onChange: (ChordProgression) -> Unit) {
    val cloud = vm.backendClient != null
    SectionHeader("Chords")
    Card {
        Segmented(listOf(false, true), useCustom, { if (it) "Choose chords" else "Auto" }, tag = "chordMode") { on ->
            onUseCustom(on)
            if (on && progression.symbols.isEmpty()) onChange(starterProgression(request.key, request.wantsBlues()))
        }
        if (useCustom) {
            ProgressionBuilder(vm, progression, request.key, request.scale, request.bars, request.tempo, request.timeSignature, onChange)
        } else {
            val auto = request.copy(chordProgression = null)
            val bars = remember(auto) {
                runCatching { ChordPad.symbolsPerBar(LocalMelodyGenerator.plannedChords(auto), auto.bars, auto.timeSignature) }.getOrDefault(emptyList())
            }
            ProgressionStrip(bars, request.key, null, { "Bar ${it + 1}" }, Modifier.testTag("autoChords")) { i -> vm.playback.previewChord(bars[i]) }
            ProgressionPlayButton(vm, bars, 1, request.tempo, request.timeSignature)
        }
    }
    Footnote(if (useCustom) {
        "The melody is written over these chords: chord tones on strong beats, and the notes a borrowed chord brings (Eb over Cm in C major) while it sounds." +
            if (cloud) " Cloud AI gets the same chords." else ""
    } else if (cloud) {
        "With Cloud AI the AI chooses its own chords; they appear above the score. The preview shows what the Local Generator would use."
    } else {
        "The Local Generator uses these chords for this genre, mood and key. They appear above the score and play on the keyboard pad."
    })
}
