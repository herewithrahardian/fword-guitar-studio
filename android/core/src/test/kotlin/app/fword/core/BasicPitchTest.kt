package app.fword.core

import java.io.File
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sin
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/**
 * Mirrors Packages/FWordCore/Tests/FWordCoreTests/BasicPitchTests.swift and reads the same reference
 * outputs from BasicPitchFixture.swift, so both apps must agree with the original model.
 */
class BasicPitchTest {
    private class Pluck(val start: Double, val midi: Int, val duration: Double, val amplitude: Double, val seed: Long)
    private class Value(val matrix: String, val frame: Int, val bin: Int, val value: Float)
    private class Decoded(val start: Int, val end: Int, val midi: Int, val amplitude: Double)

    private class Fixture {
        val plucks = ArrayList<Pluck>()
        var sampleCount = 0
        var sampleSum = 0.0
        val matrices = HashMap<String, Triple<Int, Int, Double>>()
        val values = ArrayList<Value>()
        val decoded = ArrayList<Decoded>()
    }

    companion object {
        private val fixture: Fixture by lazy {
            var dir: File? = File("").absoluteFile
            var file: File? = null
            while (dir != null && file == null) {
                val f = File(dir, "Packages/FWordCore/Tests/FWordCoreTests/BasicPitchFixture.swift")
                if (f.exists()) file = f
                dir = dir.parentFile
            }
            val text = (file ?: error("BasicPitchFixture.swift not found")).readText()
            val body = text.substringAfter("// BEGIN-FIXTURE").substringBefore("// END-FIXTURE")
            val fx = Fixture()
            for (line in body.lines().map { it.trim() }) {
                val p = line.split(" ")
                when (p[0]) {
                    "pluck" -> fx.plucks.add(Pluck(p[1].toDouble(), p[2].toInt(), p[3].toDouble(), p[4].toDouble(), p[5].toLong()))
                    "samples" -> { fx.sampleCount = p[1].toInt(); fx.sampleSum = p[2].toDouble() }
                    "matrix" -> fx.matrices[p[1]] = Triple(p[2].toInt(), p[3].toInt(), p[4].toDouble())
                    "value" -> fx.values.add(Value(p[1], p[2].toInt(), p[3].toInt(), p[4].toFloat()))
                    "decoded" -> fx.decoded.add(Decoded(p[1].toInt(), p[2].toInt(), p[3].toInt(), p[4].toDouble()))
                }
            }
            fx
        }

        /** The fixture signal: Karplus-Strong plucks in Float arithmetic, exactly as export.py builds it. */
        private fun signal(f: Fixture): FloatArray {
            val sr = 22_050.0
            val out = FloatArray((4.0 * sr).toInt())
            for (p in f.plucks) {
                val freq = 440.0 * 2.0.pow((p.midi - 69) / 12.0)
                val n = Math.rint(sr / freq).toInt()
                var state = p.seed
                val buf = FloatArray(n) {
                    state = (state * 1_664_525L + 1_013_904_223L) and 0xFFFFFFFFL
                    ((state ushr 8).toDouble() / 16_777_216.0 * 2.0 - 1.0).toFloat() * p.amplitude.toFloat()
                }
                val s0 = Math.rint(p.start * sr).toInt()
                val length = Math.rint(p.duration * sr).toInt()
                val release = (0.02 * sr).toInt()
                val damp = 0.4985f
                var idx = 0
                for (k in 0 until length) {
                    var y = buf[idx]
                    val next = buf[(idx + 1) % n]
                    buf[idx] = damp * (y + next)
                    idx = (idx + 1) % n
                    if (k >= length - release) y = y * ((length - k).toDouble() / release).toFloat()
                    out[s0 + k] = out[s0 + k] + y
                }
            }
            return out
        }

        private val output: BasicPitchOutput by lazy { BasicPitchModel.shared!!.predict(signal(fixture)) }
    }

    @Test fun fixtureSignalIsBuiltTheSameWay() {
        val x = signal(fixture)
        assertEquals(fixture.sampleCount, x.size)
        assertEquals(fixture.sampleSum, x.sumOf { abs(it.toDouble()) }, 1e-3)
    }

    @Test fun weightsLoad() {
        val model = assertNotNull(BasicPitchModel.shared)
        assertEquals(36 * 256, model.cqtA.size)
        assertEquals(8 * 8 * 3 * 39, model.contour1.w.size)
        assertTrue(runCatching { BasicPitchModel("FWBP".toByteArray()) }.isFailure)
    }

    @Test fun networkMatchesTheReference() {
        val out = output
        assertEquals(fixture.matrices.getValue("note").first, out.frames)
        val matrices = mapOf("note" to (out.note to 88), "onset" to (out.onset to 88), "contour" to (out.contour to 264))
        for ((name, pair) in matrices) {
            val ref = fixture.matrices.getValue(name)
            assertEquals(ref.first * ref.second, pair.first.size)
            assertEquals(ref.third, pair.first.sumOf { it.toDouble() }, abs(ref.third) * 2e-4, "$name sum")
        }
        var worst = 0f
        for (v in fixture.values) {
            val (m, bins) = matrices.getValue(v.matrix)
            val got = m[v.frame * bins + v.bin]
            worst = maxOf(worst, abs(got - v.value))
            assertEquals(v.value, got, 3e-3f, "${v.matrix}[${v.frame}][${v.bin}]")
        }
        println("basic-pitch: largest difference from the reference $worst")
    }

    @Test fun decoderMatchesBasicPitch() {
        val notes = BasicPitchDecoder().decode(output).sortedWith(compareBy({ it.startFrame }, { it.pitch }))
        assertEquals(fixture.decoded.size, notes.size, notes.toString())
        for ((n, d) in notes.zip(fixture.decoded)) {
            assertEquals(d.midi, n.pitch)
            assertTrue(abs(n.startFrame - d.start) <= 1 && abs(n.endFrame - d.end) <= 1, "$n vs ${d.start}-${d.end}")
            assertEquals(d.amplitude, n.amplitude, 0.01)
        }
    }

    @Test fun melodyLineDropsOvertoneGhosts() {
        val all = BasicPitchDecoder().decode(output)
        assertTrue(all.any { it.pitch == 83 }, "the reference decoding has the ghost")
        val line = MelodyLineSelector(AudioSourceKind.GUITAR).select(all, output)
        val pitches = line.map { it.pitch }
        assertFalse(83 in pitches)
        assertEquals(listOf(64, 67, 69, 71, 74, 72), pitches.take(6))
        assertEquals(71, pitches.last())
        assertEquals(8, pitches.size, "$pitches")
        for ((n, expected) in line.zip(listOf(0.10, 0.45, 0.80, 1.15, 1.80, 2.15, 2.50, 3.15))) assertEquals(expected, n.startSeconds, 0.03)
    }

    @Test fun resamplerKeepsPitchAndLevel() {
        for (rate in listOf(44_100.0, 48_000.0, 16_000.0)) {
            val x = FloatArray(rate.toInt()) { (0.5 * sin(2 * Math.PI * 440 * it / rate)).toFloat() }
            val y = HighQualityResampler.resample(x, rate, 22_050.0)
            assertEquals(22_050, y.size)
            var err = 0f
            for (i in 2_000 until 20_000) err = maxOf(err, abs(y[i] - (0.5 * sin(2 * Math.PI * 440 * i / 22_050.0)).toFloat()))
            assertTrue(err < 2e-3f, "$rate Hz: $err")
        }
        val high = FloatArray(44_100) { (0.5 * sin(2 * Math.PI * 15_000 * it / 44_100.0)).toFloat() }
        val y = HighQualityResampler.resample(high, 44_100.0, 22_050.0)
        var sq = 0.0
        for (i in 2_000 until 20_000) sq += y[i].toDouble() * y[i]
        assertTrue(kotlin.math.sqrt(sq / 18_000) < 0.003)
    }

    @Test fun silenceGivesNoNotes() {
        val a = assertNotNull(BasicPitchTranscription.analyze(FloatArray(44_100), 22_050.0, AudioSourceKind.GUITAR))
        assertTrue(a.line.isEmpty())
    }
}
