// Port of FWordCore Audio/AmpChain.swift.
package app.fword.core

import kotlin.math.abs
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.tanh

/** Tone settings of the amp chain for one guitar voice (see AmpChain.swift for each field). */
internal class AmpSettings(
    val inputGain: Double, val bodyMix: Double,
    val drive: Double, val driveLowCutHz: Double, val driveToneHz: Double,
    val ampGain: Double, val ampLowCutHz: Double, val bias: Double,
    val midHz: Double, val midDB: Double,
    val cabinetHighHz: Double, val cabinetLowHz: Double, val presenceDB: Double,
    val airHz: Double, val reverb: Double, val outputGain: Double,
) {
    companion object {
        fun of(v: GuitarVoice) = when (v) {
            GuitarVoice.CLEAN -> AmpSettings(2.2, 0.0, 0.0, 720.0, 4000.0, 0.0, 60.0, 0.0, 800.0, -1.5, 6800.0, 105.0, 2.5, 0.0, 0.22, 0.62)
            GuitarVoice.ACOUSTIC -> AmpSettings(2.2, 0.35, 0.0, 720.0, 4000.0, 0.0, 60.0, 0.0, 800.0, 0.0, 0.0, 0.0, 0.0, 11_000.0, 0.16, 0.42)
            GuitarVoice.NYLON -> AmpSettings(2.2, 0.3, 0.0, 720.0, 4000.0, 0.0, 60.0, 0.0, 800.0, 0.0, 0.0, 0.0, 0.0, 5_500.0, 0.2, 0.6)
            // A mid-hump pedal into a crunchy amp: singing, compressed, still note-clear.
            GuitarVoice.OVERDRIVE -> AmpSettings(2.2, 0.0, 18.0, 720.0, 3600.0, 3.2, 90.0, 0.18, 900.0, 1.5, 5200.0, 110.0, 3.0, 0.0, 0.18, 0.2)
            // A tight boost into a high-gain amp with scooped mids: thick, long sustain.
            GuitarVoice.DISTORTION -> AmpSettings(2.2, 0.0, 30.0, 600.0, 4200.0, 14.0, 130.0, 0.25, 650.0, -4.5, 4800.0, 100.0, 4.0, 0.0, 0.15, 0.18)
        }
    }
}

/**
 * The signal path after the strings: guitar body or amp (pedal and amp clipping, run at four
 * times the sample rate so high notes do not alias), tone EQ, a speaker-cabinet response and a
 * small room. All memory is allocated up front; [process] is safe for real-time audio.
 */
internal class AmpChain(private val sampleRate: Double, voice: GuitarVoice) {
    private var s = AmpSettings.of(voice)
    private var bodyLow = Biquad(); private var bodyMid = Biquad()
    private var driveLowCut = Biquad(); private var driveTone = Biquad(); private var ampLowCut = Biquad()
    private var upA = Biquad(); private var upB = Biquad(); private var downA = Biquad(); private var downB = Biquad()
    private var previousInput = 0.0
    private var mid = Biquad(); private var cabLowCut = Biquad(); private var cabResonance = Biquad(); private var presence = Biquad()
    private var cabCutA = Biquad(); private var cabCutB = Biquad(); private var air = Biquad(); private var dcBlock = Biquad()
    private val reverb = RoomReverb(sampleRate)
    /** Off renders the guitar dry (tests that need a plain signal use this). */
    var roomEnabled = true

    init { configure() }

    fun setVoice(v: GuitarVoice) { s = AmpSettings.of(v); configure() }

    fun reset() { configure(); reverb.clear(); previousInput = 0.0 }

    private fun configure() {
        val sr = sampleRate
        val osr = sr * OVERSAMPLE
        bodyLow = Biquad(Biquad.Kind.Bandpass, 110.0, 1.6, sr)
        bodyMid = Biquad(Biquad.Kind.Bandpass, 240.0, 1.4, sr)
        driveLowCut = Biquad(Biquad.Kind.Highpass1, s.driveLowCutHz, 0.7, osr)
        driveTone = Biquad(Biquad.Kind.Lowpass, s.driveToneHz, 0.6, osr)
        ampLowCut = Biquad(Biquad.Kind.Highpass, s.ampLowCutHz, 0.6, osr)
        // 4th-order Butterworth around the clippers: removes images before and aliases after.
        val edge = min(sr * 0.45, 20_000.0)
        upA = Biquad(Biquad.Kind.Lowpass, edge, 0.5412, osr)
        upB = Biquad(Biquad.Kind.Lowpass, edge, 1.3066, osr)
        downA = Biquad(Biquad.Kind.Lowpass, edge, 0.5412, osr)
        downB = Biquad(Biquad.Kind.Lowpass, edge, 1.3066, osr)
        mid = Biquad(Biquad.Kind.Peak(s.midDB), s.midHz, 0.8, sr)
        if (s.cabinetHighHz > 0) {
            cabLowCut = Biquad(Biquad.Kind.Highpass, 70.0, 0.7, sr)
            cabResonance = Biquad(Biquad.Kind.Peak(3.5), s.cabinetLowHz, 1.3, sr)
            presence = Biquad(Biquad.Kind.Peak(s.presenceDB), 2_400.0, 1.1, sr)
            cabCutA = Biquad(Biquad.Kind.Lowpass, s.cabinetHighHz, 0.5412, sr)
            cabCutB = Biquad(Biquad.Kind.Lowpass, s.cabinetHighHz, 1.3066, sr)
        }
        if (s.airHz > 0) air = Biquad(Biquad.Kind.Lowpass, s.airHz, 0.7, sr)
        dcBlock = Biquad(Biquad.Kind.Highpass, 40.0, 0.7, sr)
    }

    fun process(input: Double): Double {
        val s = s
        var x = input * s.inputGain
        if (s.bodyMix > 0) x += (bodyLow.process(x) * 1.8 + bodyMid.process(x)) * s.bodyMix

        if (s.drive > 0 || s.ampGain > 0) {
            // Linear interpolation up to 4×, clip there, filter and keep every fourth sample.
            var out = 0.0
            val step = 1.0 / OVERSAMPLE
            for (k in 1..OVERSAMPLE) {
                var v = previousInput + (x - previousInput) * (k * step)
                v = upB.process(upA.process(v))
                if (s.drive > 0) {
                    // Pedal: the clean signal plus a clipped, bass-cut copy (the classic mid hump).
                    val hump = clip(driveLowCut.process(v) * s.drive, 0.0) * 0.5
                    v = driveTone.process(v + hump)
                }
                if (s.ampGain > 0) v = clip(ampLowCut.process(v) * s.ampGain, s.bias)
                out = downB.process(downA.process(v))
            }
            previousInput = x
            x = out
        }

        if (s.midDB != 0.0) x = mid.process(x)
        if (s.cabinetHighHz > 0) {
            x = cabLowCut.process(x)
            x = cabResonance.process(x)
            x = presence.process(x)
            x = cabCutB.process(cabCutA.process(x))
        } else if (s.airHz > 0) {
            x = air.process(x)
        }
        x = dcBlock.process(x)
        if (s.reverb > 0 && roomEnabled) x += reverb.process(x) * s.reverb
        return limit(x * s.outputGain)
    }

    companion object {
        private const val OVERSAMPLE = 4

        /** Soft, slightly asymmetric clipping; 0 stays 0 so silence stays silent. */
        private fun clip(v: Double, bias: Double) = tanh(v + bias) - tanh(bias)

        /** Transparent below 0.8, then bends smoothly towards 1 so a hard pick never clips. */
        fun limit(y: Double): Double {
            val a = abs(y)
            if (a <= 0.8) return y
            val soft = 0.8 + 0.2 * tanh((a - 0.8) / 0.2)
            return if (y < 0) -soft else soft
        }
    }
}

/** A small, dark room (Schroeder–Moorer reverb: eight damped combs into four allpasses). */
internal class RoomReverb(sampleRate: Double) {
    private val combLength: IntArray
    private val combStart: IntArray
    private val combIndex = IntArray(COMB_TUNINGS.size)
    private val combStore = DoubleArray(COMB_TUNINGS.size)
    private val allpassLength: IntArray
    private val allpassStart: IntArray
    private val allpassIndex = IntArray(ALLPASS_TUNINGS.size)
    private val buffer: DoubleArray

    init {
        val scale = sampleRate / 44_100
        combLength = IntArray(COMB_TUNINGS.size) { maxOf(8, (COMB_TUNINGS[it] * scale).roundToInt()) }
        allpassLength = IntArray(ALLPASS_TUNINGS.size) { maxOf(4, (ALLPASS_TUNINGS[it] * scale).roundToInt()) }
        var offset = 0
        combStart = IntArray(COMB_TUNINGS.size) { val o = offset; offset += combLength[it]; o }
        allpassStart = IntArray(ALLPASS_TUNINGS.size) { val o = offset; offset += allpassLength[it]; o }
        buffer = DoubleArray(offset)
    }

    fun clear() { buffer.fill(0.0); combIndex.fill(0); combStore.fill(0.0); allpassIndex.fill(0) }

    fun process(x: Double): Double {
        val input = x * 0.05
        var sum = 0.0
        for (i in combLength.indices) {
            val p = combStart[i] + combIndex[i]
            val out = buffer[p]
            combStore[i] = out * (1 - DAMPING) + combStore[i] * DAMPING
            buffer[p] = input + combStore[i] * FEEDBACK
            if (++combIndex[i] >= combLength[i]) combIndex[i] = 0
            sum += out
        }
        var y = sum
        for (i in allpassLength.indices) {
            val p = allpassStart[i] + allpassIndex[i]
            val b = buffer[p]
            buffer[p] = y + b * 0.5
            y = b - y
            if (++allpassIndex[i] >= allpassLength[i]) allpassIndex[i] = 0
        }
        return y
    }

    private companion object {
        val COMB_TUNINGS = intArrayOf(1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617)
        val ALLPASS_TUNINGS = intArrayOf(556, 441, 341, 225)
        const val FEEDBACK = 0.8
        const val DAMPING = 0.3
    }
}
