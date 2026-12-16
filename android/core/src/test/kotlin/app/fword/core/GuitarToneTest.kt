package app.fword.core

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/**
 * The guitar voices must really sound different: overdrive and distortion clip, compress and
 * sustain; clean stays dynamic. Also guards sustain of high notes, aliasing and levels.
 * (Port of GuitarToneTests.swift.)
 */
class GuitarToneTest {
    private val sr = 44_100.0

    private fun song(notes: List<NoteEvent>) = Composition(
        title = "tone", genre = Genre.ROCK, mood = Mood.ENERGETIC, style = MelodyStyle.GUITAR_SOLO, key = MusicKey(9, KeyMode.MINOR),
        scale = ScaleType.MINOR_PENTATONIC, tempo = 60, timeSignature = TimeSignature.FOUR_FOUR, barCount = 1, difficulty = Difficulty.ADVANCED,
        guitarType = GuitarType.CLEAN_ELECTRIC, tuning = Tuning.STANDARD, capo = 0, sections = emptyList(), notes = notes, source = GenerationSource.Manual)

    private fun render(c: Composition, voice: GuitarVoice) = GuitarSynth(sr, voice).renderOffline(PlaybackSchedule(c, PlaybackOptions(), sr))

    private fun rms(x: FloatArray, from: Int = 0, to: Int = x.size): Double {
        var s = 0.0
        for (i in from until to) s += x[i].toDouble() * x[i]
        return sqrt(s / maxOf(1, to - from))
    }

    private fun dB(v: Double) = 20 * log10(maxOf(v, 1e-12))

    /** Level of one frequency in a window (Goertzel with a Hann window). */
    private fun level(x: FloatArray, f: Double, from: Double, seconds: Double = 0.1): Double {
        val a = (from * sr).toInt(); val n = (seconds * sr).toInt()
        val coeff = 2 * cos(2 * PI * f / sr)
        var s1 = 0.0; var s2 = 0.0
        for (i in 0 until n) {
            val hann = 0.5 - 0.5 * cos(2 * PI * i / (n - 1))
            val s0 = x[a + i] * hann + coeff * s1 - s2
            s2 = s1; s1 = s0
        }
        return dB(sqrt(s1 * s1 + s2 * s2 - coeff * s1 * s2))
    }

    private val a3 = NoteEvent(pitch = 57, start = 0, duration = 192, velocity = 100, position = FretPosition(3, 2))
    private val e6 = NoteEvent(pitch = 88, start = 0, duration = 192, velocity = 100, position = FretPosition(1, 12))
    private val e6Hz = 440 * 2.0.pow((88 - 69) / 12.0)

    @Test fun overdriveAndDistortionAreClearlyDrivenNotClean() {
        val c = song(listOf(a3))
        val crest = mutableMapOf<GuitarVoice, Double>(); val sustain = mutableMapOf<GuitarVoice, Double>()
        for (v in listOf(GuitarVoice.CLEAN, GuitarVoice.OVERDRIVE, GuitarVoice.DISTORTION)) {
            val x = render(c, v)
            assertFalse(x.any { !it.isFinite() }, "$v")
            val peak = x.maxOf { abs(it) }.toDouble()
            assertTrue(peak <= 1.0, "$v clips")
            crest[v] = dB(peak / rms(x, (0.02 * sr).toInt(), (2.0 * sr).toInt()))
            sustain[v] = dB(rms(x, sr.toInt(), (1.5 * sr).toInt()) / rms(x, (0.05 * sr).toInt(), (0.3 * sr).toInt()))
        }
        assertTrue(crest[GuitarVoice.OVERDRIVE]!! < crest[GuitarVoice.CLEAN]!! - 5, "overdrive is not compressed: $crest")
        assertTrue(crest[GuitarVoice.DISTORTION]!! < crest[GuitarVoice.CLEAN]!! - 5, "distortion is not compressed: $crest")
        assertTrue(sustain[GuitarVoice.OVERDRIVE]!! > sustain[GuitarVoice.CLEAN]!! + 10, "overdrive does not sustain: $sustain")
        assertTrue(sustain[GuitarVoice.DISTORTION]!! > sustain[GuitarVoice.OVERDRIVE]!!, "distortion should sustain most: $sustain")
    }

    @Test fun driveAddsHarmonicsButKeepsTheFundamental() {
        val c = song(listOf(a3))
        // Fundamental against the strongest harmonic (the pick's noise burst decides the clean balance).
        fun profile(v: GuitarVoice): List<Double> { val x = render(c, v); return (1..12).map { level(x, 220.0 * it, 0.4, 0.3) } }
        val clean = profile(GuitarVoice.CLEAN)
        val cleanBalance = clean[0] - clean.max()
        for (v in listOf(GuitarVoice.OVERDRIVE, GuitarVoice.DISTORTION)) {
            val h = profile(v)
            val top = h.max()
            assertTrue(h[0] - top > cleanBalance - 12, "$v: the fundamental is lost, the tone gets thin")
            // Energy above the 8th harmonic: clipping creates it.
            assertTrue(h.drop(8).max() > top - 25, "$v: no added harmonics")
        }
    }

    @Test fun highNotesSustainOnEveryVoice() {
        for (v in GuitarVoice.entries) {
            val x = render(song(listOf(e6)), v)
            val drop = level(x, e6Hz, 0.1) - level(x, e6Hz, 1.0)
            assertTrue(drop < 45, "$v: high E dies too fast (${drop.toInt()} dB in 0.9 s)")
        }
    }

    @Test fun drivenHighNotesDoNotAlias() {
        val c = song(listOf(e6.copy(velocity = 110)))
        for (v in listOf(GuitarVoice.OVERDRIVE, GuitarVoice.DISTORTION)) {
            val x = render(c, v)
            val note = level(x, e6Hz, 0.4, 0.4)
            for (k in 1..4) {
                val between = level(x, e6Hz * (k + 0.5), 0.4, 0.4)
                assertTrue(between < note - 40, "$v: alias near ${(e6Hz * (k + 0.5)).toInt()} Hz")
            }
        }
    }

    @Test fun voicesHaveSimilarLoudness() {
        val c = LocalMelodyGenerator().generate(GenerationRequest(genre = Genre.ROCK, style = MelodyStyle.GUITAR_SOLO, bars = 4, seed = 5)).composition
        val levels = GuitarVoice.entries.associateWith { v ->
            val active = render(c, v).filter { abs(it) > 1e-4f }.toFloatArray()
            dB(rms(active))
        }
        assertTrue(levels.values.max() - levels.values.min() < 8, "switching voice jumps in volume: $levels")
    }

    @Test fun eachGuitarTypePlaysWithItsOwnVoice() {
        assertEquals(GuitarVoice.CLEAN, GuitarType.CLEAN_ELECTRIC.defaultVoice)
        assertEquals(GuitarVoice.OVERDRIVE, GuitarType.OVERDRIVE_ELECTRIC.defaultVoice)
        assertEquals(GuitarVoice.DISTORTION, GuitarType.DISTORTION_ELECTRIC.defaultVoice)
        assertEquals(GuitarVoice.ACOUSTIC, GuitarType.ACOUSTIC_STEEL.defaultVoice)
        assertEquals(GuitarVoice.NYLON, GuitarType.CLASSICAL_NYLON.defaultVoice)
    }

    @Test fun softLimiterIsTransparentBelowItsKnee() {
        assertEquals(0.5, AmpChain.limit(0.5))
        assertEquals(-0.8, AmpChain.limit(-0.8))
        assertTrue(AmpChain.limit(3.0) < 1)
        assertTrue(AmpChain.limit(0.9) > 0.85)
    }
}
