package app.fword.core

import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.pow
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** The Kotlin Open-Unmix port against the same reference values as the Swift OpenUnmixTests. */
class OpenUnmixTest {
    private class Pluck(val start: Double, val midi: Int, val duration: Double, val amplitude: Double, val seed: Long)
    private class Vocal(val frame: Int, val channel: Int, val bin: Int, val value: Double, val mixture: Double)
    private class Gain(val frame: Int, val bin: Int, val value: Double)

    private class Fixture {
        val plucks = ArrayList<Pluck>()
        var sampleCount = 0; var sampleSum = 0.0; var chunk = 0
        var frames = 0; var mixtureSum = 0.0; var vocalSum = 0.0; var gainSum = 0.0
        val vocals = ArrayList<Vocal>()
        val gains = ArrayList<Gain>()
        var outputCount = 0; var outputSum = 0.0; var removedSum = 0.0
        val samples = ArrayList<Pair<Int, Double>>()
    }

    companion object {
        private val fixture: Fixture by lazy {
            var dir: File? = File("").absoluteFile
            var file: File? = null
            while (dir != null && file == null) {
                val f = File(dir, "Packages/FWordCore/Tests/FWordCoreTests/OpenUnmixFixture.swift")
                if (f.exists()) file = f
                dir = dir.parentFile
            }
            val body = (file ?: error("OpenUnmixFixture.swift not found")).readText()
                .substringAfter("// BEGIN-FIXTURE").substringBefore("// END-FIXTURE")
            val fx = Fixture()
            for (line in body.lines().map { it.trim() }) {
                val p = line.split(" ")
                when (p[0]) {
                    "pluck" -> fx.plucks.add(Pluck(p[1].toDouble(), p[2].toInt(), p[3].toDouble(), p[4].toDouble(), p[5].toLong()))
                    "samples" -> { fx.sampleCount = p[1].toInt(); fx.sampleSum = p[2].toDouble() }
                    "chunk" -> fx.chunk = p[1].toInt()
                    "frames" -> { fx.frames = p[1].toInt(); fx.mixtureSum = p[2].toDouble(); fx.vocalSum = p[3].toDouble(); fx.gainSum = p[4].toDouble() }
                    "vocals" -> fx.vocals.add(Vocal(p[1].toInt(), p[2].toInt(), p[3].toInt(), p[4].toDouble(), p[5].toDouble()))
                    "gain" -> fx.gains.add(Gain(p[1].toInt(), p[2].toInt(), p[3].toDouble()))
                    "output" -> { fx.outputCount = p[1].toInt(); fx.outputSum = p[2].toDouble(); fx.removedSum = p[3].toDouble() }
                    "sample" -> fx.samples.add(p[1].toInt() to p[2].toDouble())
                }
            }
            fx
        }

        /** Karplus-Strong plucks at 44.1 kHz in Float arithmetic, as export.py builds them. */
        private fun signal(f: Fixture): FloatArray {
            val sr = 44_100.0
            val out = FloatArray(2 * sr.toInt())
            for (p in f.plucks) {
                val n = Math.rint(sr / (440.0 * 2.0.pow((p.midi - 69) / 12.0))).toInt()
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
                    buf[idx] = damp * (y + buf[(idx + 1) % n])
                    idx = (idx + 1) % n
                    if (k >= length - release) y = y * ((length - k).toDouble() / release).toFloat()
                    out[s0 + k] = out[s0 + k] + y
                }
            }
            return out
        }

        private val trace: OpenUnmixModel.Trace by lazy { OpenUnmixModel.Trace(fixture.frames) }
        private val output: FloatArray by lazy { OpenUnmixModel.shared!!.run(signal(fixture), fixture.chunk, trace) }
    }

    @Test fun halfFloats() {
        assertEquals(1f, OpenUnmixModel.half(0x3C00))
        assertEquals(-2f, OpenUnmixModel.half(0xC000))
        assertEquals(65_504f, OpenUnmixModel.half(0x7BFF))
        assertEquals(2.0.pow(-24).toFloat(), OpenUnmixModel.half(0x0001))
        assertEquals(0f, OpenUnmixModel.half(0x8000), 0f)
        assertEquals(0.333_251_95f, OpenUnmixModel.half(0x3555), 1e-7f)
    }

    @Test fun weightsLoad() {
        val model = assertNotNull(OpenUnmixModel.shared)
        assertEquals(1487 * 512, model.fc1T.size)
        assertEquals(3, model.lstm.size)
        assertEquals(1024 * 256, model.lstm[2][1].hh.size)
        assertEquals(512 * 4098, model.fc3T.size)
        assertTrue(runCatching { OpenUnmixModel("FWUM".toByteArray()) }.isFailure)
    }

    @Test fun fixtureSignalIsBuiltTheSameWay() {
        val x = signal(fixture)
        assertEquals(fixture.sampleCount, x.size)
        assertEquals(fixture.sampleSum, x.sumOf { abs(it.toDouble()) }, 1e-3)
    }

    @Test fun singerMagnitudeMatchesReference() {
        output
        val bins = OpenUnmixModel.BINS
        assertEquals(fixture.mixtureSum, trace.mixture.sum(), fixture.mixtureSum * 1e-5)
        assertEquals(fixture.vocalSum, trace.vocal.sum(), fixture.vocalSum * 1e-5)
        var worst = 0.0
        for (v in fixture.vocals) {
            assertEquals(v.mixture, trace.mixture[v.frame * bins + v.bin], v.mixture * 1e-4 + 1e-5)
            val got = trace.vocal[(v.frame * 2 + v.channel) * bins + v.bin]
            worst = maxOf(worst, abs(got - v.value) / v.mixture)
            assertEquals(v.value, got, v.mixture * 1e-4 + 1e-6, "frame ${v.frame} channel ${v.channel} bin ${v.bin}")
        }
        println("Open-Unmix: largest singer-magnitude difference ${worst} × mixture")
    }

    @Test fun wienerGainMatchesReference() {
        output
        val bins = OpenUnmixModel.BINS
        assertEquals(fixture.gainSum, trace.gain.sum(), fixture.gainSum * 1e-5)
        for (g in fixture.gains) assertEquals(g.value, trace.gain[g.frame * bins + g.bin], 1e-4, "frame ${g.frame} bin ${g.bin}")
    }

    @Test fun instrumentalMatchesReference() {
        val y = output
        val x = signal(fixture)
        assertEquals(fixture.outputCount, y.size)
        assertEquals(fixture.outputSum, y.sumOf { abs(it.toDouble()) }, fixture.outputSum * 1e-5)
        assertEquals(fixture.removedSum, x.indices.sumOf { abs((x[it] - y[it]).toDouble()) }, fixture.removedSum * 1e-3)
        for ((i, v) in fixture.samples) assertEquals(v, y[i].toDouble(), 5e-5, "sample $i")
    }

    @Test fun shortAndResampledInput() {
        val model = assertNotNull(OpenUnmixModel.shared)
        assertEquals(1_000, model.removeVocals(FloatArray(1_000) { 0.1f }, 44_100.0).size)
        val y = model.removeVocals(FloatArray(22_050) { (kotlin.math.sin(it * 0.05) * 0.3).toFloat() }, 22_050.0)
        assertEquals(44_100, y.size)
        assertTrue(y.all { it.isFinite() })
        assertTrue(model.removeVocals(FloatArray(50_000), 44_100.0).all { it == 0f })
    }
}
