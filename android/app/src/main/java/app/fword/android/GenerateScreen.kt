package app.fword.android

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.FileOpen
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import app.fword.core.AudioSourceKind
import app.fword.core.ChordProgression
import app.fword.core.Difficulty
import app.fword.core.GenerationRequest
import app.fword.core.Genre
import app.fword.core.GuitarType
import app.fword.core.KeyMode
import app.fword.core.MelodyStyle
import app.fword.core.MelodyTranscriber
import app.fword.core.Mood
import app.fword.core.MusicKey
import app.fword.core.PitchSpeller
import app.fword.core.PlayerInfluence
import app.fword.core.ScaleType
import app.fword.core.TimeSignature
import app.fword.core.TranscriptionOptions
import app.fword.core.Tuning
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

enum class GenerateMode(val label: String) { PARAMETERS("Parameters"), AUDIO("Audio"), LINK("Link") }

@Composable
fun GenerateScreen(vm: AppViewModel) {
    var mode by rememberSaveable { mutableStateOf(GenerateMode.PARAMETERS) }
    var inspiration by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxSize().padding(horizontal = 16.dp)) {
        ScreenTitle("Generate")
        Segmented(GenerateMode.entries, mode, { it.label }, tag = "generateMode") { mode = it }
        Spacer(Modifier.height(4.dp))
        Box(Modifier.weight(1f)) {
            when (mode) {
                GenerateMode.PARAMETERS -> ParametersForm(vm, inspiration) { inspiration = null }
                GenerateMode.AUDIO -> AudioTranscribePanel(vm)
                GenerateMode.LINK -> LinkPanel(vm) { request, from ->
                    // Chosen chords move to the suggested key.
                    vm.lastRequest = request.copy(chordProgression = request.chordProgression?.transposed(vm.lastRequest.key, request.key))
                    inspiration = from; mode = GenerateMode.PARAMETERS
                }
            }
        }
    }
}

@Composable
private fun ParametersForm(vm: AppViewModel, inspiration: String?, clearInspiration: () -> Unit) {
    var r by remember(vm.lastRequest) { mutableStateOf(vm.lastRequest.copy(chordProgression = null)) }
    // Chosen chords: kept while "Auto" is on, so switching back brings them again.
    var useCustomChords by remember(vm.lastRequest) { mutableStateOf(vm.lastRequest.chordProgression != null) }
    var progression by remember(vm.lastRequest) { mutableStateOf(vm.lastRequest.chordProgression ?: ChordProgression(emptyList())) }
    fun set(n: GenerationRequest) {
        // The chosen chords move with the key (C G Am F in C becomes D A Bm G in D).
        if (n.key != r.key && progression.symbols.isNotEmpty()) progression = progression.transposed(r.key, n.key)
        r = n
    }
    val request = if (useCustomChords && progression.symbols.isNotEmpty()) r.copy(chordProgression = progression) else r
    Column {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
            inspiration?.let { Notice("Settings suggested from $it. The melody you generate is new, not a copy.", FColors.mutedBlue, Icons.Filled.AutoAwesome) }
            SectionHeader("Phrasing")
            Card {
                Choice("Player influence", listOf<PlayerInfluence?>(null) + PlayerInfluence.entries, r.influence,
                    { it?.let { i -> "${i.displayName} · ${i.inspiredBy}" } ?: "None" }, tag = "influencePicker") { choice ->
                    set(choice?.applySuggestions(r) ?: r.copy(influence = null))
                }
                r.influence?.let { i ->
                    Text(i.traits, color = FColors.textSecondary, style = MaterialTheme.typography.bodySmall, modifier = Modifier.testTag("influenceTraits"))
                    Text("Picking an influence also sets a matching genre, mood, style, scale, guitar and tempo; change any of them below. " +
                        "It shapes note choice, rhythm and techniques of a new melody. It does not copy or imitate actual songs or solos, " +
                        "and the players are not affiliated with F WORD.", color = FColors.textSecondary, style = MaterialTheme.typography.labelSmall)
                }
            }
            SectionHeader("Style")
            Card {
                Choice("Genre", Genre.entries, r.genre, { it.displayName }) { set(r.copy(genre = it)) }
                Choice("Mood", Mood.entries, r.mood, { it.displayName }) { set(r.copy(mood = it)) }
                Choice("Melody style", MelodyStyle.entries, r.style, { it.displayName }) { set(r.copy(style = it)) }
            }
            SectionHeader("Key and scale")
            Card {
                Segmented(KeyMode.entries, r.key.mode, { it.displayName }) { m ->
                    val scale = if (r.scale.impliedMode == m) r.scale else if (m == KeyMode.MAJOR) ScaleType.MAJOR else ScaleType.MINOR
                    set(r.copy(key = MusicKey(r.key.tonic, m), scale = scale))
                }
                Choice("Key", (0 until 12).toList(), r.key.tonic, { MusicKey(it, r.key.mode).tonicName }) { set(r.copy(key = MusicKey(it, r.key.mode))) }
                Choice("Scale", ScaleType.entries.filter { it.impliedMode == r.key.mode }, r.scale, { it.displayName }) { set(r.copy(scale = it)) }
            }
            ChordProgressionSection(vm, useCustomChords, progression, r, { useCustomChords = it }) { progression = it }
            SectionHeader("Rhythm and length")
            Card {
                LabeledSlider("Tempo", r.tempo.toFloat(), 40f..220f, "${r.tempo} BPM") { set(r.copy(tempo = it.toInt())) }
                Segmented(TimeSignature.presets, r.timeSignature, { it.displayName }) { set(r.copy(timeSignature = it)) }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf(4, 8, 16, 32).forEach { b -> Pill("$b bars", selected = r.bars == b) { set(r.copy(bars = b)) } } }
                Stepper("Bars", r.bars, GenerationRequest.barRange) { set(r.copy(bars = it)) }
            }
            SectionHeader("Guitar")
            Card {
                Choice("Difficulty", Difficulty.entries, r.difficulty, { it.displayName }) { set(r.copy(difficulty = it)) }
                Choice("Guitar", GuitarType.entries, r.guitarType, { it.displayName }) { set(r.copy(guitarType = it)) }
                Choice("Tuning", Tuning.presets, r.tuning, { it.name }) { set(r.copy(tuning = it)) }
                Stepper("Capo", r.capo, 0..12) { set(r.copy(capo = it)) }
            }
            Footnote(vm.generationModeDescription)
            Footnote("New, original melodies only. F WORD does not reproduce existing songs.")
            vm.generationError?.let { Notice(it, FColors.danger) }
            Spacer(Modifier.height(12.dp))
        }
        Box(Modifier.padding(vertical = 10.dp)) {
            if (vm.isGenerating) Row(Modifier.fillMaxWidth().height(52.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                CircularProgressIndicator(Modifier.padding(end = 12.dp)); Text("Composing…")
            } else PrimaryButton("Generate melody", Modifier.testTag("generateButton"), enabled = !useCustomChords || progression.symbols.isNotEmpty(), icon = Icons.Filled.AutoAwesome) {
                val from = inspiration
                clearInspiration()
                vm.playback.stopPreview()
                vm.generate(request.copy(seed = null), from)
            }
        }
    }
}

private class AudioResult(val outcome: TranscriptionService.Outcome, val options: TranscriptionOptions)

@Composable
private fun AudioTranscribePanel(vm: AppViewModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val rec = vm.recorder
    var source by rememberSaveable { mutableStateOf(AudioSourceKind.GUITAR) }
    var autoTempo by rememberSaveable { mutableStateOf(true) }
    var tempo by rememberSaveable { mutableStateOf(100) }
    var ts by remember { mutableStateOf(TimeSignature.FOUR_FOUR) }
    var guitar by remember { mutableStateOf(GuitarType.CLEAN_ELECTRIC) }
    var tuning by remember { mutableStateOf(Tuning.STANDARD) }
    var fit by rememberSaveable { mutableStateOf(true) }
    var stem by rememberSaveable { mutableStateOf("auto") }
    // Full band: transcribe on the F WORD server (stem separation) instead of on this phone.
    var fullSongOnServer by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var result by remember { mutableStateOf<AudioResult?>(null) }

    fun options(src: AudioSourceKind = source) = TranscriptionOptions(
        title = if (src == AudioSourceKind.VOICE) "Hummed melody" else if (src == AudioSourceKind.FULL_SONG) "Song melody" else "Guitar transcription",
        source = src, tempo = if (autoTempo) null else tempo, timeSignature = ts, guitarType = guitar, tuning = tuning, fitToGuitarRange = fit)

    fun run(label: String, work: () -> TranscriptionService.Outcome) {
        busy = label; error = null; result = null
        val opts = options()
        scope.launch {
            try { result = AudioResult(withContext(Dispatchers.Default) { work() }, opts) } catch (e: Exception) { error = describeError(e) }
            busy = null
        }
    }

    val micPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) rec.start() else error = "F WORD needs the microphone to record. Allow it in Android Settings → Apps → F WORD → Permissions."
    }
    val pickLocal = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) run(if (source == AudioSourceKind.FULL_SONG) "Finding the notes and following the lead line… about 10–30 seconds per minute of audio." else "Finding the notes…") {
            val d = AudioFileDecoder.decode(context, uri)
            TranscriptionService.onDevice(d.samples, d.sampleRate, options())
        }
    }
    val pickSong = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val client = vm.backendClient
        if (uri != null && client != null) run("Uploading. The server separates the melody and detects its notes; this can take a few minutes…") {
            val (file, mime) = TranscriptionService.copyToCache(context, uri)
            try { TranscriptionService.onServer(client, file, mime, stem, options()) } finally { file.delete() }
        }
    }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        SectionHeader("What are you transcribing?")
        Card {
            Segmented(AudioSourceKind.entries, source, { when (it) { AudioSourceKind.GUITAR -> "Guitar"; AudioSourceKind.VOICE -> "Voice"; AudioSourceKind.FULL_SONG -> "Full band" } }, tag = "audioSource") {
                source = it; result = null; error = null
                if (it == AudioSourceKind.FULL_SONG) fullSongOnServer = vm.backendClient != null
            }
        }
        Footnote(when (source) {
            AudioSourceKind.GUITAR -> "One guitar line. Notes are found on this phone by basic-pitch (Spotify's open note-detection model), offline. Ringing strings and overtones are cleaned up; chords become their strongest note."
            AudioSourceKind.VOICE -> "Hum, sing or whistle a melody. Notes are found on this phone by basic-pitch and moved into the guitar's range."
            AudioSourceKind.FULL_SONG -> "A song or band recording with several instruments. F WORD follows the lead line (lead guitar) and ignores drums and bass as far as it can. Use it for songs you may use, e.g. for personal practice."
        })
        if (source == AudioSourceKind.FULL_SONG) {
            SectionHeader("Full band")
            Card {
                Segmented(listOf(false, true), fullSongOnServer, { if (it) "F WORD server" else "This phone" }, tag = "fullSongProcessor") { fullSongOnServer = it }
                if (fullSongOnServer) {
                    if (vm.backendClient == null) Notice(vm.serverUnavailableReason, icon = Icons.Filled.Warning)
                    Choice("Melody from", listOf("auto", "guitar", "vocals", "other", "mix"), stem, {
                        when (it) { "auto" -> "Auto (lead guitar first)"; "guitar" -> "Lead guitar"; "vocals" -> "Vocals"; "other" -> "Other instruments"; else -> "Whole mix" }
                    }) { stem = it }
                    PrimaryButton("Choose a song file…", Modifier.testTag("chooseSongButton"), enabled = busy == null && vm.backendClient != null, icon = Icons.Filled.MusicNote) {
                        pickSong.launch(arrayOf("audio/*"))
                    }
                    SmallLabel("Up to 25 MB by default (server setting). The file is sent to your F WORD server only. With Demucs the server separates a guitar stem, removes strummed chords and keeps the lead line; rhythm and lead guitar share that stem, so the lead is picked by register and loudness.")
                } else {
                    SmallLabel("On this phone, without uploading: basic-pitch finds every note in the mix, then F WORD keeps one line: bass notes and overtones are left out, strummed chords count for less and higher notes win close calls. This is not stem separation: where a singer or keyboard is louder than the guitar in the same register, F WORD follows that instead, and during guitar rests accompaniment notes can slip in. For songs like that, the F WORD server (stem separation) is more accurate.")
                }
            }
        }
        if (source != AudioSourceKind.FULL_SONG || !fullSongOnServer) {
            SectionHeader("Audio")
            Card {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(if (rec.isRecording) (rec.livePitch ?: "Listening…") else if (rec.hasRecording) "Recorded" else "Ready",
                        fontSize = 26.sp, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Text("%d:%02d".format(rec.seconds.toInt() / 60, rec.seconds.toInt() % 60), fontFamily = FontFamily.Monospace, color = FColors.textSecondary)
                }
                LinearProgressIndicator({ rec.level.toFloat() }, Modifier.fillMaxWidth(), color = FColors.accent, trackColor = FColors.surfaceHigh)
                PrimaryButton(if (rec.isRecording) "Stop" else "Record", Modifier.testTag("recordButton"), enabled = busy == null,
                    icon = if (rec.isRecording) Icons.Filled.Stop else Icons.Filled.Mic) {
                    if (rec.isRecording) rec.stop()
                    else if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) rec.start()
                    else micPermission.launch(Manifest.permission.RECORD_AUDIO)
                }
                rec.error?.let { Footnote(it, FColors.danger) }
                if (rec.hasRecording) PrimaryButton("Transcribe recording", Modifier.testTag("transcribeRecording"), enabled = busy == null, icon = Icons.Filled.GraphicEq) {
                    val samples = rec.samples()
                    run("Transcribing…") { TranscriptionService.onDevice(samples, rec.sampleRate.toDouble(), options()) }
                }
                Pill("Import audio file…", Modifier.fillMaxWidth().testTag("importAudioButton"), enabled = busy == null) { pickLocal.launch(arrayOf("audio/*")) }
            }
        }
        SectionHeader("Rhythm")
        Card {
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Detect tempo automatically", Modifier.weight(1f)); Switch(autoTempo, { autoTempo = it }) }
            if (!autoTempo) LabeledSlider("Tempo", tempo.toFloat(), 40f..220f, "$tempo BPM") { tempo = it.toInt() }
            Segmented(TimeSignature.presets, ts, { it.displayName }) { ts = it }
        }
        SectionHeader("Guitar")
        Card {
            Choice("Guitar", GuitarType.entries, guitar, { it.displayName }) { guitar = it }
            Choice("Tuning", Tuning.presets, tuning, { it.name }) { tuning = it }
            Row(verticalAlignment = Alignment.CenterVertically) { Text("Fit to guitar range (octaves)", Modifier.weight(1f)); Switch(fit, { fit = it }) }
        }
        busy?.let { Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.padding(end = 12.dp)); Text(it) } }
        error?.let { Box(Modifier.padding(top = 10.dp)) { Notice(it, FColors.danger) } }
        result?.let { res -> TranscriptionResultCard(vm, res) { factor ->
            val o = res.options.copy(tempo = (res.outcome.result.estimatedTempo * factor).toInt().coerceIn(40, 220))
            try {
                val again = MelodyTranscriber.compose(res.outcome.rawNotes, o, onDevice = res.outcome.result.composition.source.let { s -> (s as? app.fword.core.GenerationSource.Transcription)?.onDevice ?: true })
                result = AudioResult(TranscriptionService.Outcome(again, res.outcome.detail, res.outcome.rawNotes), o)
            } catch (e: Exception) { error = describeError(e) }
        } }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable
private fun TranscriptionResultCard(vm: AppViewModel, res: AudioResult, retempo: (Double) -> Unit) {
    val r = res.outcome.result
    val c = r.composition
    SectionHeader("Result")
    Card {
        Text("${c.notes.size} notes · ${c.barCount} bars · ${r.estimatedTempo} BPM · ${r.estimatedKey.displayName}", fontWeight = FontWeight.Bold)
        Text(c.notes.take(16).joinToString(" ") { PitchSpeller.nameMidi(it.pitch) } + if (c.notes.size > 16) " …" else "", color = FColors.textSecondary, fontSize = 13.sp)
        r.warnings.forEach { SmallLabel("• $it") }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Pill("½× tempo") { retempo(0.5) }
            Pill("2× tempo") { retempo(2.0) }
        }
        SmallLabel("Transcription is approximate: check the notes in the Studio and fix them with the editor.")
        PrimaryButton("Open in Studio", Modifier.testTag("openTranscription")) { vm.openTranscription(r, res.outcome.detail) }
    }
}

@Composable
private fun LinkPanel(vm: AppViewModel, onApply: (GenerationRequest, String) -> Unit) {
    val scope = rememberCoroutineScope()
    var url by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<BackendClient.LinkInfo?>(null) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        SectionHeader("Link")
        Card {
            OutlinedTextField(url, { url = it }, Modifier.fillMaxWidth().testTag("linkField"), placeholder = { Text("https://youtu.be/…") }, singleLine = true)
            OutlinedTextField(description, { description = it.take(300) }, Modifier.fillMaxWidth(), placeholder = { Text("Optional: describe it (e.g. slow sad acoustic)") })
            val client = vm.backendClient
            if (client == null) Notice("${vm.serverUnavailableReason} Link inspiration uses the F WORD server.", icon = Icons.Filled.Warning)
            PrimaryButton(if (busy) "Asking the server…" else "Suggest settings", Modifier.testTag("suggestFromLink"), enabled = !busy && client != null && url.isNotBlank(), icon = Icons.Filled.AutoAwesome) {
                busy = true; error = null; info = null
                scope.launch {
                    try { info = withContext(Dispatchers.IO) { client!!.linkInfo(url.trim(), description.trim().ifEmpty { null }) } } catch (e: Exception) { error = describeError(e) }
                    busy = false
                }
            }
        }
        Footnote("Supported: YouTube, TikTok, Spotify, SoundCloud, Vimeo and Instagram. Only the link's public title and author are read — the audio is not downloaded or analysed, so the suggestion is an informed guess. The melody you then generate is new, not a copy.")
        error?.let { Notice(it, FColors.danger) }
        info?.let { i ->
            val s = i.suggestion
            val from = listOfNotNull(i.metadata.title, i.metadata.author?.let { "by $it" }).joinToString(" ").ifEmpty { i.metadata.platform }
            SectionHeader("Suggestion")
            Card {
                Text(from, fontWeight = FontWeight.Bold)
                if (!i.metadataFound) SmallLabel("No public metadata was found; the suggestion uses your description only.")
                Text("${s.genre} · ${s.mood} · ${s.style}", color = FColors.text)
                Text("${s.key.root} ${s.key.mode} · ${s.scale} · ${s.bpm} BPM · ${s.timeSignature.beats}/${s.timeSignature.beatUnit}", color = FColors.textSecondary)
                SmallLabel("Confidence: ${s.confidence}. ${s.reasoning}")
                SmallLabel(i.note)
                PrimaryButton("Use these settings", Modifier.testTag("useLinkSettings")) { onApply(s.applyTo(vm.lastRequest), from) }
            }
        }
        Spacer(Modifier.height(24.dp))
    }
}

