// Port of FWordCore Audio/PadSynth.swift.
package app.fword.core

import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.pow
import kotlin.math.sin

/** A chord of the chord track prepared for the pad, in samples relative to the region start. */
data class ScheduledChord(val chordID: String, val startSample: Int, val endSample: Int, /** Keyboard voicing, bass first. */ val pitches: List<Int>)

/**
 * Soft keyboard pad for the chord track. Each note is two slightly detuned oscillators reading
 * a mellow harmonic wavetable, with a slow attack and release, through a gentle lowpass. It is
 * mixed under the guitar and does not go through the guitar amp. Notes shared by two chords
 * keep sounding across the change, as a keyboard player would hold them.
 * No memory is allocated after construction, so it can run inside the audio thread.
 */
internal class PadEngine(val sampleRate: Double) {
    private class Voice {
        var active = false
        var held = false
        var pitch = 0
        var phase1 = 0.0
        var phase2 = 0.0
        var inc1 = 0.0
        var inc2 = 0.0
        var level = 0.0
        var gain = 0.0
    }

    companion object {
        const val TABLE_SIZE = 2048
        const val MAX_VOICES = 12
    }

    private val voices = Array(MAX_VOICES) { Voice() }
    private val table: DoubleArray
    private val attack = 1 - exp(-1 / (0.16 * sampleRate))
    private val release = 1 - exp(-1 / (0.38 * sampleRate))
    private var lowpass = 0.0
    private val lowpassCoef = 1 - exp(-2 * PI * 1900 / sampleRate)

    init {
        // Mellow, organ-like partials: strong fundamental, a little of the 2nd to 5th harmonics.
        val partials = listOf(1.0 to 1.0, 2.0 to 0.42, 3.0 to 0.2, 4.0 to 0.09, 5.0 to 0.04)
        val norm = partials.sumOf { it.second }
        table = DoubleArray(TABLE_SIZE + 1) { i ->
            val x = 2 * PI * i / TABLE_SIZE
            partials.sumOf { sin(x * it.first) * it.second } / norm
        }
    }

    /** Starts a chord: notes it shares with the sounding chord carry on, the others fade out. */
    fun play(pitches: List<Int>) {
        for (v in voices) v.held = false
        for ((k, p) in pitches.withIndex()) {
            val gain = (if (k == 0) 0.17 else 0.11) / maxOf(3, pitches.size) * 3
            val same = voices.firstOrNull { it.active && it.pitch == p }
            if (same != null) { same.held = true; same.gain = gain; continue }
            val v = voices.firstOrNull { !it.active } ?: quietestReleasing() ?: continue
            val f = 440 * 2.0.pow((p - 69) / 12.0)
            val inc = f / sampleRate * TABLE_SIZE
            v.active = true; v.held = true; v.pitch = p
            v.phase1 = (k * 311.0) % TABLE_SIZE
            v.phase2 = (k * 733.0) % TABLE_SIZE
            v.inc1 = inc * 1.0012; v.inc2 = inc * 0.9988
            v.level = 0.0; v.gain = gain
        }
    }

    /** Lets every note fade out. */
    fun releaseAll() { for (v in voices) v.held = false }

    /** Stops at once (seek, stop). */
    fun silence() {
        for (v in voices) { v.active = false; v.held = false; v.level = 0.0 }
        lowpass = 0.0
    }

    private fun quietestReleasing(): Voice? {
        var best: Voice? = null
        for (v in voices) if (!v.held && (best == null || v.level < best.level)) best = v
        return best
    }

    fun next(): Double {
        var sum = 0.0
        val size = TABLE_SIZE.toDouble()
        for (v in voices) {
            if (!v.active) continue
            val target = if (v.held) 1.0 else 0.0
            v.level += (target - v.level) * (if (v.held) attack else release)
            if (!v.held && v.level < 0.0005) { v.active = false; continue }
            sum += (read(v.phase1) + read(v.phase2)) * 0.5 * v.level * v.gain
            v.phase1 += v.inc1
            if (v.phase1 >= size) v.phase1 -= size
            v.phase2 += v.inc2
            if (v.phase2 >= size) v.phase2 -= size
        }
        lowpass += (sum - lowpass) * lowpassCoef
        return lowpass
    }

    private fun read(phase: Double): Double {
        val i = phase.toInt()
        val frac = phase - i
        return table[i] + (table[i + 1] - table[i]) * frac
    }

    val isSounding: Boolean get() = voices.any { it.active }
}
