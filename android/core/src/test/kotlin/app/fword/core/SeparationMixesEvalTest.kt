package app.fword.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The Android core's full-band transcription on the separation benchmark's mixes, as the Swift
 * SeparationMixesEvalTests: with the singer taken out by Open-Unmix (as the app does) and on the
 * whole mix. Skipped unless FWORD_MIXES names a folder made by eval/separation/make_mixes.py; writes
 * notes-device-kotlin-umx.json and notes-device-kotlin-mix.json into FWORD_MIXES_OUT (or the mixes
 * folder) for eval/separation/score.py.
 */
class SeparationMixesEvalTest {
    @Test fun runMixes() {
        val dir = System.getenv("FWORD_MIXES")
        assumeTrue("Set FWORD_MIXES to run the separation benchmark", dir != null)
        val folder = File(dir!!)
        var entries = Json.parseToJsonElement(File(folder, "manifest.json").readText()).jsonArray.map { it.jsonObject }
        System.getenv("FWORD_MIXES_LIMIT")?.toIntOrNull()?.let { if (it > 0) entries = entries.take(it) }
        val unmix = OpenUnmixModel.shared!!
        val umxTakes = LinkedHashMap<String, JsonObject>()
        val mixTakes = LinkedHashMap<String, JsonObject>()
        var separationSeconds = 0.0
        var audioSeconds = 0.0
        for ((k, e) in entries.withIndex()) {
            val id = e["id"]!!.jsonPrimitive.content
            val (samples, rate) = readWav(File(folder, e["wav"]!!.jsonPrimitive.content))
            audioSeconds += samples.size / rate
            val t0 = System.nanoTime()
            val instrumental = unmix.removeVocals(samples, rate)
            separationSeconds += (System.nanoTime() - t0) / 1e9
            val a = BasicPitchTranscription.analyze(instrumental, OpenUnmixModel.SAMPLE_RATE, AudioSourceKind.FULL_SONG, removeVocals = false)!!
            val b = BasicPitchTranscription.analyze(samples, rate, AudioSourceKind.FULL_SONG, removeVocals = false)!!
            umxTakes[id] = take("instrumental", a.line)
            mixTakes[id] = take("mix", b.line)
            println("mixes ${k + 1}/${entries.size} $id: ${a.line.size} notes without the singer, ${b.line.size} in the mix")
        }
        val out = System.getenv("FWORD_MIXES_OUT")?.let { File(it) } ?: folder
        fun run(method: String, stem: String, takes: Map<String, JsonObject>, seconds: Double, weightsMB: Double) = buildJsonObject {
            put("method", method); put("shard", "0/1")
            put("takes", JsonObject(takes))
            put("stems", buildJsonArray { add(kotlinx.serialization.json.JsonPrimitive(stem)) })
            put("weightsMB", weightsMB); put("separationSeconds", seconds); put("audioSeconds", audioSeconds)
        }
        File(out, "notes-device-kotlin-umx.json").writeText(run("device-kotlin-umx", "instrumental", umxTakes, separationSeconds, 16.3).toString())
        File(out, "notes-device-kotlin-mix.json").writeText(run("device-kotlin-mix", "mix", mixTakes, 0.0, 0.0).toString())
        println("Open-Unmix: %.1f s for %.0f s of audio".format(separationSeconds, audioSeconds))
    }

    private fun take(stem: String, line: List<DetectedNote>) = buildJsonObject {
        put("stem", stem)
        put("warnings", buildJsonArray { })
        put("line", buildJsonArray {
            for (n in BasicPitchTranscription.rawNotes(line)) add(buildJsonObject {
                put("onset", n.onset); put("offset", n.offset); put("pitch", n.pitch)
            })
        })
    }

    /** 16-bit PCM WAV (as make_mixes.py writes them), channels averaged. */
    private fun readWav(file: File): Pair<FloatArray, Double> {
        val d = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
        require(String(d.array(), 0, 4, Charsets.US_ASCII) == "RIFF")
        var p = 12
        var channels = 1
        var rate = 44_100.0
        while (p + 8 <= d.limit()) {
            val id = String(d.array(), p, 4, Charsets.US_ASCII)
            val size = d.getInt(p + 4)
            if (id == "fmt ") {
                channels = d.getShort(p + 10).toInt(); rate = d.getInt(p + 12).toDouble()
                require(d.getShort(p + 22).toInt() == 16)
            } else if (id == "data") {
                val frames = minOf(size, d.limit() - p - 8) / (2 * channels)
                return FloatArray(frames) { i ->
                    var s = 0f
                    for (c in 0 until channels) s += d.getShort(p + 8 + 2 * (i * channels + c)) / 32_768f
                    s / channels
                } to rate
            }
            p += 8 + size + (size and 1)
        }
        error("no data chunk in $file")
    }
}
