package app.fword.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * The Android core's fretboard mapper on GuitarSet's solo takes (see eval/guitarset/README.md):
 * maps the reference top line ("oracle") and, if server-notes.json is there, the server's notes,
 * exactly as the Swift GuitarSetEvalTests does, and writes kotlin-out.json so score.py --swift
 * kotlin-out.json scores Android's string choice, and the two outputs can be compared note by note.
 * Skipped unless FWORD_GUITARSET names a folder made by eval/guitarset/prepare.py.
 */
class GuitarSetEvalTest {
    @Test fun runGuitarSet() {
        val dir = System.getenv("FWORD_GUITARSET")
        assumeTrue("Set FWORD_GUITARSET to run the GuitarSet benchmark", dir != null)
        val folder = File(dir!!)
        val manifest = Json.parseToJsonElement(File(folder, "manifest.json").readText()).jsonArray
        val serverFile = File(folder, "server-notes.json")
        val server = if (serverFile.exists()) Json.parseToJsonElement(serverFile.readText()).jsonObject else JsonObject(emptyMap())
        val out = buildJsonObject {
            for (entry in manifest) {
                val e = entry.jsonObject
                val id = e["id"]!!.jsonPrimitive.content
                val tempo = e["tempo"]?.jsonPrimitive?.content?.toDoubleOrNull() ?: 120.0
                put(id, buildJsonObject {
                    put("oracle", mapped(e["topLine"]!!.jsonArray, tempo))
                    server[id]?.jsonObject?.get("line")?.jsonArray?.let { put("server", mapped(it, tempo)) }
                })
            }
        }
        File(folder, "kotlin-out.json").writeText(out.toString())
    }

    /** Same conversion as the Swift runner: the notes' own timing, no rhythmic grid. */
    private fun mapped(notes: JsonArray, tempo: Double): JsonArray {
        val secondsPerTick = 60.0 / tempo / Ticks.PER_QUARTER
        val raw = notes.map { it.jsonObject }.sortedBy { it["onset"]!!.jsonPrimitive.double }
        val byID = HashMap<String, JsonObject>()
        val events = raw.map { n ->
            val onset = n["onset"]!!.jsonPrimitive.double
            val start = (onset / secondsPerTick).roundToInt()
            val end = max(start + 1, (n["offset"]!!.jsonPrimitive.double / secondsPerTick).roundToInt())
            NoteEvent(pitch = n["pitch"]!!.jsonPrimitive.int, start = start, duration = end - start).also { byID[it.id] = n }
        }
        val mapper = FretboardMapper(Tuning.STANDARD, 0, minOf(GuitarType.CLEAN_ELECTRIC.fretCount, Difficulty.PROFESSIONAL.maxFret + 3), Difficulty.PROFESSIONAL)
        return buildJsonArray {
            for (e in mapper.map(events, secondsPerTick).notes) {
                val n = byID[e.id] ?: continue
                add(buildJsonObject {
                    put("onset", n["onset"]!!.jsonPrimitive.double)
                    put("offset", n["offset"]!!.jsonPrimitive.double)
                    put("pitch", e.pitch)
                    e.position?.let { put("string", it.string); put("fret", it.fret) }
                    put("technique", e.technique.raw)
                })
            }
        }
    }
}
