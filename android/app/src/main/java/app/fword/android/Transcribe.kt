package app.fword.android

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import app.fword.core.AudioSourceKind
import app.fword.core.GenerationRequest
import app.fword.core.Genre
import app.fword.core.KeyMode
import app.fword.core.MelodyStyle
import app.fword.core.MelodyTranscriber
import app.fword.core.Mood
import app.fword.core.MusicKey
import app.fword.core.OpenUnmixModel
import app.fword.core.PitchSpeller
import app.fword.core.RawNote
import app.fword.core.ScaleType
import app.fword.core.TimeSignature
import app.fword.core.TranscriptionOptions
import app.fword.core.TranscriptionResult
import java.io.File

/** Runs a transcription: on the device (guitar, voice, lead line of a full band) or on the server (full band with stem separation). Both fit the notes with the same core code. */
object TranscriptionService {
    class Outcome(val result: TranscriptionResult, val detail: String, val rawNotes: List<RawNote>)

    fun onDevice(samples: FloatArray, sampleRate: Double, options: TranscriptionOptions): Outcome {
        val raw = MelodyTranscriber.detectNotes(samples, sampleRate, options.source)
        val detail = when {
            options.source != AudioSourceKind.FULL_SONG -> "Transcribed on this device with basic-pitch"
            OpenUnmixModel.isAvailable -> "Transcribed on this device · singer taken out with Open-Unmix, lead line found with basic-pitch (drums, bass and keys not separated)"
            else -> "Transcribed on this device with basic-pitch · lead line followed in the full mix (no separation)"
        }
        return Outcome(MelodyTranscriber.compose(raw, options, onDevice = true), detail, raw)
    }

    fun onServer(client: BackendClient, file: File, mime: String, stem: String, options: TranscriptionOptions): Outcome {
        val r = client.transcribe(file, mime, stem)
        var separation = when (r.separation) {
            "demucs" -> "Demucs stem separation (${r.stem})"
            "openunmix" -> "singer taken out with Open-Unmix (Demucs not installed on the server: drums, bass and keys not separated)"
            "hpss" -> "harmonic/percussive separation (Demucs not installed on the server: vocals not removed)"
            else -> "no separation"
        }
        if (r.bleedNotesRemoved > 0) separation += " · ${r.bleedNotesRemoved} note${if (r.bleedNotesRemoved == 1) "" else "s"} from other instruments left out"
        val result = MelodyTranscriber.compose(r.notes, options, onDevice = false)
        return Outcome(result.copy(warnings = r.warnings + result.warnings), "Transcribed by the F WORD server · $separation", r.notes)
    }

    /** Copies a picked file into the cache (so it can be uploaded with a known length). */
    fun copyToCache(context: Context, uri: Uri): Pair<File, String> {
        val name = context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        } ?: "audio"
        val mime = context.contentResolver.getType(uri) ?: "application/octet-stream"
        val dir = File(context.cacheDir, "uploads").apply { mkdirs() }
        val f = File(dir, name.replace(Regex("[^A-Za-z0-9._-]"), "_"))
        context.contentResolver.openInputStream(uri)?.use { input -> f.outputStream().use { input.copyTo(it) } }
            ?: throw java.io.IOException("The file could not be opened.")
        return f to mime
    }
}

/** Applies a link suggestion to generation settings. Unknown values (from a newer server) keep the current setting. */
fun BackendClient.LinkInfo.Suggestion.applyTo(r: GenerationRequest): GenerationRequest {
    var out = r
    Genre.fromRaw(genre)?.let { out = out.copy(genre = it) }
    Mood.fromRaw(mood)?.let { out = out.copy(mood = it) }
    MelodyStyle.fromRaw(style)?.let { out = out.copy(style = it) }
    val pc = PitchSpeller.pitchClass(key.root)
    val mode = KeyMode.fromRaw(key.mode)
    if (pc != null && mode != null) out = out.copy(key = MusicKey(pc, mode))
    val s = ScaleType.fromRaw(scale)
    val fallback = if (out.key.mode == KeyMode.MAJOR) ScaleType.MAJOR else ScaleType.MINOR
    out = if (s != null) out.copy(scale = if (s.impliedMode == out.key.mode) s else fallback)
    else if (out.scale.impliedMode != out.key.mode) out.copy(scale = fallback) else out
    out = out.copy(tempo = bpm.coerceIn(40, 220))
    val ts = TimeSignature(timeSignature.beats, timeSignature.beatUnit)
    if (ts in TimeSignature.presets) out = out.copy(timeSignature = ts)
    return out
}
