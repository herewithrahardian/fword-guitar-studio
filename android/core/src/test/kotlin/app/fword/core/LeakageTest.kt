package app.fword.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * The leakage benchmark (step 2 of the transcription audit). Mirrors LeakageTests.swift and
 * transcriber/tests/leakage.py: the same test song from LeakageFixture.swift, synthesised the same
 * way, scored the same way. Synthetic audio: it tests the logic against known interference, not
 * accuracy on real recordings.
 */
object LeakageBench {
    const val SAMPLE_RATE = 22_050.0
    const val LENGTH = 12.5
    val interferers = listOf("vocal", "drums", "bass", "rhythm")
    val scenarios = listOf(
        "solo" to listOf("lead"), "vocal" to listOf("lead", "vocal"), "drums" to listOf("lead", "drums"),
        "bass" to listOf("lead", "bass"), "rhythm" to listOf("lead", "rhythm"),
        "full" to listOf("lead", "vocal", "drums", "bass", "rhythm"),
    )

    data class Event(val kind: String, val part: String, val start: Double, val midi: Int, val duration: Double,
                     val amplitude: Double, val seed: Long, val glide: Int?)

    data class PartNote(val midi: Int, val start: Double, val end: Double)

    /** `bound <path> <scenario> <metric> <min|max> <value>`: what a transcription path must reach. */
    data class Bound(val path: String, val scenario: String, val metric: String, val kind: String, val value: Double)

    private val lines: List<List<String>> by lazy {
        var dir: File? = File("").absoluteFile
        var file: File? = null
        while (dir != null && file == null) {
            val f = File(dir, "Packages/FWordCore/Tests/FWordCoreTests/LeakageFixture.swift")
            if (f.exists()) file = f
            dir = dir.parentFile
        }
        val text = (file ?: error("LeakageFixture.swift not found")).readText()
        text.substringAfter("let leakageFixture = \"\"\"").substringBefore("\"\"\"")
            .lines().map { it.trim() }.filter { it.isNotEmpty() }.map { it.split(" ") }
    }
    val levels: Map<String, Double> by lazy { lines.filter { it[0] == "level" }.associate { it[1] to it[2].toDouble() } }
    val bounds: List<Bound> by lazy { lines.filter { it[0] == "bound" }.map { Bound(it[1], it[2], it[3], it[4], it[5].toDouble()) } }
    val events: List<Event> by lazy {
        lines.filter { it[0] != "level" && it[0] != "bound" }.map { f ->
            Event(f[0], f[1], f[2].toDouble(), f[3].toInt(), f[4].toDouble(), f[5].toDouble(), f[6].toLong(), f.getOrNull(7)?.toInt())
        }
    }

    fun hz(m: Double) = 440.0 * 2.0.pow((m - 69) / 12)

    private class Lcg(seed: Long) {
        var state = seed and 0xFFFFFFFFL
        fun next(): Double {
            state = (state * 1_664_525L + 1_013_904_223L) and 0xFFFFFFFFL
            return (state ushr 8).toDouble() / 16_777_216.0 * 2.0 - 1.0
        }
    }

    private fun round(x: Double) = Math.rint(x).toInt() // ties to even, as Swift and Python

    private fun pluck(out: DoubleArray, start: Double, midi: Int, dur: Double, amp: Double, seed: Long, damp: Double = 0.4985) {
        val n = round(SAMPLE_RATE / hz(midi.toDouble()))
        val rng = Lcg(seed)
        val buf = DoubleArray(n) { rng.next() * amp }
        val s0 = round(start * SAMPLE_RATE)
        val length = round(dur * SAMPLE_RATE)
        val rel = (0.02 * SAMPLE_RATE).toInt()
        var idx = 0
        for (k in 0 until min(length, out.size - s0)) {
            var y = buf[idx]
            buf[idx] = damp * (y + buf[(idx + 1) % n])
            idx = (idx + 1) % n
            if (k >= length - rel) y *= (length - k).toDouble() / rel
            out[s0 + k] += y
        }
    }

    private fun formant(f: Double) =
        0.05 + 1 / (1 + ((f - 730) / 80).pow(2)) + 0.6 / (1 + ((f - 1090) / 90).pow(2)) + 0.3 / (1 + ((f - 2440) / 120).pow(2))

    private fun voice(out: DoubleArray, e: Event) {
        val rng = Lcg(e.seed)
        val s0 = round(e.start * SAMPLE_RATE)
        val n = round(e.duration * SAMPLE_RATE)
        val base = hz(e.midi.toDouble())
        val count = max(1, (4000 / base).toInt())
        val norm = (1..count).sumOf { formant(base * it) / sqrt(it.toDouble()) }
        var phase = 0.0
        for (i in 0 until min(n, out.size - s0)) {
            val t = i / SAMPLE_RATE
            var m = e.midi + 0.35 * sin(2 * Math.PI * 5.5 * t) * min(1.0, max(0.0, (t - 0.25) / 0.2))
            if (e.glide != null && t < 0.08) m += (e.glide - e.midi) * (1 - t / 0.08)
            val f = hz(m)
            phase += 2 * Math.PI * f / SAMPLE_RATE
            var s = 0.0
            for (k in 1..count) s += formant(f * k) / sqrt(k.toDouble()) * sin(k * phase)
            val env = min(1.0, t / 0.06) * min(1.0, (e.duration - t) / 0.08)
            out[s0 + i] += e.amplitude * env * (s / norm + 0.02 * rng.next())
        }
    }

    private fun drum(out: DoubleArray, e: Event) {
        val rng = Lcg(e.seed)
        val s0 = round(e.start * SAMPLE_RATE)
        val n = round(e.duration * SAMPLE_RATE)
        var phase = 0.0
        var last = 0.0
        for (i in 0 until min(n, out.size - s0)) {
            val t = i / SAMPLE_RATE
            val y = when (e.kind) {
                "kick" -> { phase += 2 * Math.PI * (45 + 70 * exp(-t / 0.04)) / SAMPLE_RATE; sin(phase) * exp(-t / 0.12) }
                "snare" -> 0.8 * rng.next() * exp(-t / 0.06) + 0.5 * sin(2 * Math.PI * 190 * t) * exp(-t / 0.05)
                else -> { val w = rng.next(); val v = (w - last) * exp(-t / 0.02); last = w; v }
            }
            out[s0 + i] += e.amplitude * y
        }
    }

    fun renderPart(part: String): DoubleArray {
        val out = DoubleArray((LENGTH * SAMPLE_RATE).toInt())
        for (e in events) {
            if (e.part != part) continue
            when (e.kind) {
                "pluck" -> pluck(out, e.start, e.midi, e.duration, e.amplitude, e.seed, if (part == "bass") 0.4995 else 0.4985)
                "strum" -> listOf(0, 7, 12, 16, 19).forEachIndexed { i, step ->
                    pluck(out, e.start + 0.012 * i, e.midi + step, e.duration, e.amplitude, e.seed + i)
                }
                "voice" -> voice(out, e)
                else -> drum(out, e)
            }
        }
        return out
    }

    private fun rms(x: DoubleArray) = sqrt(x.sumOf { it * it } / max(1, x.size))

    /** The song with only these parts, each at its level, peak-normalised to 0.9. */
    fun render(parts: List<String>): FloatArray {
        val lead = renderPart("lead")
        val ref = rms(lead)
        val y = DoubleArray(lead.size)
        for (part in parts) {
            val x = if (part == "lead") lead else renderPart(part)
            val gain = ref * 10.0.pow((levels[part] ?: 0.0) / 20) / max(rms(x), 1e-12)
            for (i in y.indices) y[i] += x[i] * gain
        }
        val peak = y.maxOf { abs(it) }
        return FloatArray(y.size) { (y[it] / max(peak, 1e-12) * 0.9).toFloat() }
    }

    fun notesOf(part: String): List<PartNote> = events.filter { it.part == part }.flatMap { e ->
        when (e.kind) {
            "strum" -> listOf(0, 7, 12, 16, 19).map { PartNote(e.midi + it, e.start, e.start + e.duration) }
            "pluck", "voice" -> listOf(PartNote(e.midi, e.start, e.start + e.duration))
            else -> emptyList()
        }
    }

    data class Score(val recall: Double, val precision: Double, val leaked: Map<String, Double>, val other: Double, val count: Int) {
        override fun toString(): String {
            val leaks = interferers.mapNotNull { k -> leaked[k]?.takeIf { it > 0 }?.let { "$k=${"%.2f".format(it)}" } }
            return "recall=${"%.2f".format(recall)} precision=${"%.2f".format(precision)} notes=$count leaked: " +
                (if (leaks.isEmpty()) "none" else leaks.joinToString(" ")) + " other=${"%.2f".format(other)}"
        }
    }

    /** `parts`: the other parts in the mix (a wrong note that matches none of them is "other"). */
    fun score(found: List<RawNote>, parts: List<String> = interferers, tolerance: Double = 0.08): Score {
        val lead = notesOf("lead")
        val hits = lead.count { l -> found.any { it.pitch == l.midi && abs(it.onset - l.start) <= tolerance } }
        fun covers(n: RawNote, ref: List<PartNote>, onsetToo: Boolean) = ref.any { r ->
            r.midi == n.pitch && ((onsetToo && abs(n.onset - r.start) <= tolerance) ||
                min(n.offset, r.end) - max(n.onset, r.start) >= 0.5 * (n.offset - n.onset))
        }
        var isLead = 0
        val byPart = HashMap<String, Int>()
        for (n in found) {
            if (covers(n, lead, true)) { isLead++; continue }
            parts.firstOrNull { covers(n, notesOf(it), false) }?.let { byPart[it] = (byPart[it] ?: 0) + 1 }
        }
        val total = max(1, found.size).toDouble()
        val leaked = byPart.values.sum()
        return Score(hits.toDouble() / lead.size, isLead / total, byPart.mapValues { it.value / total },
            (found.size - isLead - leaked) / total, found.size)
    }
}

class LeakageTest {
    @Test fun fixture() {
        assertEquals(15, LeakageBench.notesOf("lead").size)
        assertEquals(10, LeakageBench.notesOf("vocal").size)
        assertEquals(mapOf("vocal" to 0.0, "bass" to -3.0, "rhythm" to -6.0, "drums" to -3.0), LeakageBench.levels)
        val solo = LeakageBench.render(listOf("lead"))
        assertEquals((12.5 * 22_050).roundToInt(), solo.size)
        assertEquals(0.9, solo.maxOf { abs(it) }.toDouble(), 1e-6)
    }

    /** The on-device full-band path; see LeakageTests.swift for what the bounds mean. */
    @Test fun onDeviceFullBandLeakage() {
        val scores = LeakageBench.scenarios.associate { (name, parts) ->
            val notes = MelodyTranscriber.detectNotes(LeakageBench.render(parts), LeakageBench.SAMPLE_RATE, AudioSourceKind.FULL_SONG)
            val s = LeakageBench.score(notes, parts.filter { it != "lead" })
            println("leakage on-device ${name.padEnd(6)} $s")
            name to s
        }
        for (b in LeakageBench.bounds.filter { it.path == "on-device" }) {
            val s = scores.getValue(b.scenario)
            val v = when {
                b.metric == "recall" -> s.recall
                b.metric == "precision" -> s.precision
                else -> s.leaked[b.metric.removePrefix("leak:")] ?: 0.0
            }
            assertTrue("${b.scenario} ${b.metric} = ${"%.2f".format(v)}, bound ${b.kind} ${b.value}", if (b.kind == "min") v >= b.value else v <= b.value)
        }
    }
}
