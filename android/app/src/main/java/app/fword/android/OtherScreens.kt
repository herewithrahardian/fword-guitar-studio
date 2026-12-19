package app.fword.android

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.PanTool
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fword.core.GenerationSource
import app.fword.core.GuitarVoice
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.DateFormat
import java.util.Date

@Composable
fun HomeScreen(vm: AppViewModel) {
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp).verticalScroll(rememberScrollState())) {
        Spacer(Modifier.height(24.dp))
        Text("F WORD", fontSize = 44.sp, fontWeight = FontWeight.Black, letterSpacing = 2.sp)
        Text("by Ojanlody", fontSize = 18.sp, color = FColors.accent, fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(8.dp))
        Text("Original guitar melodies as editable notation and TAB. Generate one, or turn a recording into notes.", color = FColors.textSecondary)
        Spacer(Modifier.height(20.dp))
        PrimaryButton("NEW MELODY", Modifier.testTag("newMelody"), icon = Icons.Filled.AutoAwesome) { vm.tab = AppTab.GENERATE }
        Spacer(Modifier.height(10.dp))
        Row(Modifier.fillMaxWidth().background(FColors.surface, RoundedCornerShape(16.dp)).clickable { vm.openBlankSheet() }
            .testTag("homeNewBlankSheet").padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.EditNote, null, tint = FColors.accent)
            Column(Modifier.weight(1f).padding(start = 12.dp)) {
                Text("New blank sheet", fontWeight = FontWeight.SemiBold)
                SmallLabel("An empty score + TAB in the Studio, ready to write notes and chords by hand.")
            }
        }
        Spacer(Modifier.height(10.dp))
        Row(Modifier.fillMaxWidth().background(FColors.surface, RoundedCornerShape(16.dp)).clickable { vm.tab = AppTab.GENERATE }.padding(14.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.GraphicEq, null, tint = FColors.mutedBlue)
            Column(Modifier.weight(1f).padding(start = 12.dp)) {
                Text("Record or import audio", fontWeight = FontWeight.SemiBold)
                SmallLabel("Play guitar or sing; F WORD writes the notes and TAB.")
            }
        }
        Spacer(Modifier.height(10.dp))
        Row(Modifier.fillMaxWidth().background(FColors.surface, RoundedCornerShape(16.dp)).clickable { vm.chordFinderOpen = true }
            .testTag("openChordFinder").padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Filled.PanTool, null, tint = FColors.accent)
            Column(Modifier.weight(1f).padding(start = 12.dp)) {
                Text("Chord Finder", fontWeight = FontWeight.SemiBold)
                SmallLabel("Tap frets to name a chord, or type one (Asus9, B11add9, G on B) to see its notes and shapes.")
            }
        }
        Spacer(Modifier.height(10.dp))
        Footnote(vm.generationModeDescription)
        vm.session?.let { s ->
            SectionHeader("Open in Studio")
            SongRow(s.composition.title, s.composition.source, "${s.composition.key.displayName} · ${s.composition.tempo} BPM") { vm.tab = AppTab.STUDIO }
        }
        SectionHeader("Recent")
        if (vm.library.isEmpty()) Footnote("No saved melodies yet. Songs you save in the Studio appear here and in My Library.")
        vm.library.take(5).forEach { r ->
            SongRow(r.title, r.composition.source, subtitle(r)) { vm.open(r.composition, r.id) }
            Spacer(Modifier.height(8.dp))
        }
        Spacer(Modifier.height(24.dp))
    }
}

private fun subtitle(r: SongRecord): String {
    val c = r.composition
    val genre = if (c.source.isTranscription) "" else "${c.genre.displayName} · "
    return "$genre${c.key.displayName} · ${c.tempo} BPM · ${c.barCount} bars · ${DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(r.updatedAt))}"
}

@Composable
fun SongRow(title: String, source: GenerationSource, subtitle: String, trailing: (@Composable () -> Unit)? = null, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().background(FColors.surface, RoundedCornerShape(16.dp)).clickable(onClick = onClick).padding(14.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(42.dp).background(sourceColor(source).copy(alpha = 0.16f), RoundedCornerShape(12.dp)), contentAlignment = Alignment.Center) {
            Icon(if (source.isTranscription) Icons.Filled.GraphicEq else Icons.Filled.MusicNote, source.label, tint = sourceColor(source))
        }
        Column(Modifier.weight(1f).padding(start = 12.dp)) {
            Text(title, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, fontSize = 12.sp, color = FColors.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(4.dp))
            SourceBadge(source)
        }
        trailing?.invoke()
    }
}

@Composable
fun LibraryScreen(vm: AppViewModel) {
    var renaming by remember { mutableStateOf<SongRecord?>(null) }
    var deleting by remember { mutableStateOf<SongRecord?>(null) }
    val pickSheet = rememberSheetPicker(vm)
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        ScreenTitle("My Library")
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.padding(bottom = 8.dp)) {
            Pill("Import sheet (MusicXML / MIDI)", Modifier.testTag("importSheet")) { pickSheet() }
            Pill("New blank sheet", Modifier.testTag("newBlankSheet")) { vm.openBlankSheet() }
        }
        if (vm.store.unreadable > 0) Notice("${vm.store.unreadable} saved file(s) could not be read and are not shown.")
        if (vm.library.isEmpty()) {
            Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.Center, horizontalAlignment = Alignment.CenterHorizontally) {
                Text("No saved melodies", fontSize = 20.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(16.dp))
                PrimaryButton("Generate a melody") { vm.tab = AppTab.GENERATE }
            }
        } else LazyColumn(contentPadding = PaddingValues(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            items(vm.library, key = { it.id }) { r ->
                SongRow(r.title, r.composition.source, subtitle(r), trailing = {
                    var menu by remember { mutableStateOf(false) }
                    Box {
                        IconButton({ menu = true }) { Icon(Icons.Filled.MoreVert, "Song actions") }
                        DropdownMenu(menu, { menu = false }) {
                            DropdownMenuItem({ Text("Open in Studio") }, { menu = false; vm.open(r.composition, r.id) })
                            DropdownMenuItem({ Text("Play") }, { menu = false; vm.open(r.composition, r.id); vm.playback.play() })
                            DropdownMenuItem({ Text("Rename") }, { menu = false; renaming = r })
                            DropdownMenuItem({ Text("Duplicate") }, { menu = false; vm.duplicate(r) })
                            DropdownMenuItem({ Text("Delete", color = FColors.danger) }, { menu = false; deleting = r })
                        }
                    }
                }) { vm.open(r.composition, r.id) }
            }
        }
    }
    renaming?.let { r ->
        var t by remember(r.id) { mutableStateOf(r.title) }
        AlertDialog({ renaming = null }, title = { Text("Rename") }, text = { OutlinedTextField(t, { t = it }, singleLine = true) },
            confirmButton = { TextButton({ vm.rename(r, t); renaming = null }) { Text("Rename") } }, dismissButton = { TextButton({ renaming = null }) { Text("Cancel") } })
    }
    deleting?.let { r ->
        AlertDialog({ deleting = null }, title = { Text("Delete “${r.title}”?") }, text = { Text("This cannot be undone.") },
            confirmButton = { TextButton({ vm.delete(r); deleting = null }) { Text("Delete", color = FColors.danger) } }, dismissButton = { TextButton({ deleting = null }) { Text("Cancel") } })
    }
}

@Composable
fun SettingsScreen(vm: AppViewModel) {
    val s = vm.settings
    val scope = rememberCoroutineScope()
    var url by remember { mutableStateOf(s.backendURL) }
    var token by remember { mutableStateOf("") }
    var test by remember { mutableStateOf<Pair<Boolean, String>?>(null) }
    var testing by remember { mutableStateOf(false) }
    var license by remember { mutableStateOf<Pair<String, String>?>(null) }
    val context = androidx.compose.ui.platform.LocalContext.current
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp).verticalScroll(rememberScrollState())) {
        ScreenTitle("Settings")
        SectionHeader("Cloud AI")
        Card {
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Use Cloud AI", Modifier.weight(1f)); Switch(s.useCloudAI, { s.updateUseCloudAI(it) }, Modifier.testTag("useCloudAI")) }
            OutlinedTextField(url, { url = it }, Modifier.fillMaxWidth().testTag("serverURL"), label = { Text("F WORD server address") }, placeholder = { Text("https://your-server.example") },
                singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
            Pill("Save server address") { s.updateBackendURL(url); test = null }
            if (url.isNotBlank() && url.trim() == s.backendURL && s.backendBaseURL == null) SmallLabel("This is not a valid http(s) address.")
            OutlinedTextField(token, { token = it }, Modifier.fillMaxWidth(), label = { Text(if (s.hasToken) "Access token (saved)" else "Access token (optional)") },
                singleLine = true, visualTransformation = PasswordVisualTransformation())
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Pill("Save token", enabled = token.isNotBlank()) { s.saveToken(token); token = "" }
                if (s.hasToken) Pill("Remove saved token") { s.deleteToken() }
            }
            Pill(if (testing) "Testing…" else "Test connection", enabled = !testing && s.backendBaseURL != null) {
                val client = BackendClient(s.backendBaseURL!!, s.accessToken)
                testing = true
                scope.launch {
                    test = try {
                        val h = withContext(Dispatchers.IO) { client.health() }
                        true to "Connected · ${h.model ?: "model not reported"}"
                    } catch (e: Exception) { false to describeError(e) }
                    testing = false
                }
            }
            test?.let { (ok, text) ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (ok) Icons.Filled.CheckCircle else Icons.Filled.Error, null, tint = if (ok) androidx.compose.ui.graphics.Color(0xFF4CD964) else FColors.danger)
                    Text("  $text", fontSize = 13.sp)
                }
            }
            SmallLabel("The token is encrypted with the Android Keystore. The app never stores an AI provider API key; that key lives only on your server.")
        }
        Footnote(vm.generationModeDescription)
        SectionHeader("Playback")
        Card {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Match the song's guitar", Modifier.weight(1f))
                Switch(s.voiceFollowsGuitar, { s.updateVoiceFollowsGuitar(it); vm.syncVoice() }, Modifier.testTag("voiceFollowsGuitar"))
            }
            if (!s.voiceFollowsGuitar) Choice("Guitar voice", GuitarVoice.entries, s.defaultVoice, { it.displayName }) { s.updateDefaultVoice(it); vm.syncVoice() }
            SmallLabel(if (s.voiceFollowsGuitar) "Each song plays with the sound of its guitar type: Overdrive Electric Guitar sounds overdriven, Classical Nylon sounds like nylon, and so on. Change a song's guitar in Song settings, or try another sound for one song in the playback sheet."
                       else "Every song plays with the voice chosen here. A sound picked in the playback sheet applies to that song only.")
            Choice("Count-in", listOf(0, 1, 2), s.countInBars, { if (it == 0) "Off" else "$it bar${if (it > 1) "s" else ""}" }) { s.updateCountInBars(it); vm.playback.setCountInBars(it) }
            LabeledSlider("Metronome volume", s.metronomeVolume.toFloat(), 0f..1f, "${(s.metronomeVolume * 100).toInt()}%") { s.updateMetronomeVolume(it.toDouble()); vm.playback.setMetronomeVolume(it.toDouble()) }
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Auto-scroll with playhead", Modifier.weight(1f)); Switch(s.autoScroll, { s.updateAutoScroll(it) }) }
            LabeledSlider("Score size", s.scoreZoom.toFloat(), 0.75f..1.5f, "${(s.scoreZoom * 100).toInt()}%") { s.updateScoreZoom(it.toDouble()) }
        }
        SectionHeader("About")
        Card {
            Text("F WORD by Ojanlody 1.0 (Android)", fontWeight = FontWeight.Bold)
            SmallLabel("Melodies come from your F WORD server's AI (Claude) or, offline, from a rule-based local generator; every song shows which. Generated melodies are new; F WORD does not reproduce existing songs.")
            SmallLabel("Audio transcription is approximate. Links give style metadata only; audio from YouTube, TikTok, Instagram or Spotify is never downloaded.")
            SmallLabel("Exports: MIDI, MusicXML, PDF, WAV. Guitar Pro export is not available.")
            SmallLabel("Music font: Bravura © Steinberg Media Technologies, SIL Open Font License 1.1.")
            SmallLabel("Built with Kotlin, Jetpack Compose and AndroidX (Apache License 2.0). Guitar sounds are synthesized by F WORD; no samples are included.")
            SmallLabel("Note detection for recordings and imported audio uses the basic-pitch model weights by Spotify (Copyright 2022 Spotify AB, Apache License 2.0), bundled unmodified and run by F WORD's own code.")
            Pill("View Bravura font license") { license = "SIL Open Font License 1.1" to context.assets.open("Bravura-OFL.txt").bufferedReader().use { it.readText() } }
            SmallLabel("In Full band mode the singer is taken out on the phone with the umxhq vocals model of Open-Unmix by Inria (Fabian-Robert Stöter, Antoine Liutkus, MIT License), converted to half precision and run by F WORD's own code.")
            Pill("View Open-Unmix license") { license = "Open-Unmix: MIT License" to OPEN_UNMIX_LICENSE }
            Pill("View basic-pitch license") { license = "basic-pitch: Apache License 2.0" to context.assets.open("basic-pitch-LICENSE.txt").bufferedReader().use { it.readText() } }
        }
        Spacer(Modifier.height(24.dp))
    }
    license?.let { (title, text) ->
        AlertDialog({ license = null }, title = { Text(title) },
            text = { Text(text, fontSize = 12.sp, modifier = Modifier.verticalScroll(rememberScrollState())) },
            confirmButton = { TextButton({ license = null }) { Text("Close") } })
    }
}

private val OPEN_UNMIX_LICENSE = """
MIT License

Copyright (c) 2019 Inria (Fabian-Robert Stöter, Antoine Liutkus)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""
