// Port of FWordCore Transcription/LeadMelodyExtractor.swift.
package app.fword.core

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Follows the lead line of a full-band recording on the device: no source separation, but a
 * predominant-melody tracker tuned to the lead-guitar register.
 *
 * 1. Short-time spectrum (Hann window, FFT) at 11,025 Hz.
 * 2. Drums are suppressed: each bin is capped at its median over ~100 ms, so transients drop out
 *    while sustained tones stay.
 * 3. Harmonic salience: every spectral peak votes for the fundamentals it could be a harmonic of.
 * 4. Register focus: bass-register candidates fade out, higher notes get a slight preference.
 * 5. A Viterbi path picks one continuous line (small moves are cheap, jumps cost a fixed amount).
 * 6. Frames whose salience is low compared with the whole song are unvoiced (the lead rests).
 *
 * Not source separation: when a singer or another instrument is louder than the lead guitar in the
 * same register, the line follows it, and during lead rests a loud accompaniment line may be picked up.
 */
class LeadMelodyExtractor {
    var fftSize = 1024
    var hop = 128
    var lowestMidi = 45.0
    var highestMidi = 91.0
    var binsPerSemitone = 5
    var harmonics = 8
    var harmonicDecay = 0.8
    var registerFloor = 51.0
    var registerTilt = 0.015
    var voicingThreshold = 0.28
    var minContrast = 4.0
    var octaveBelowRatio = 0.8
    var stepPenalty = 0.04
    var jumpPenalty = 0.8
    var medianFrames = 9

    companion object { const val ANALYSIS_RATE = 11_025.0 }

    val frameDuration: Double get() = hop / ANALYSIS_RATE

    fun analyze(samples: FloatArray, sampleRate: Double): List<PitchFrame> {
        val x = PitchTracker.resample(samples, sampleRate, ANALYSIS_RATE)
        val n = fftSize
        if (x.size < n + hop * 8) return emptyList()
        val frameCount = (x.size - n) / hop + 1
        val half = n / 2
        val sr = ANALYSIS_RATE
        val maxBin = min(half - 2, (5_000.0 / sr * n).toInt())
        val nb = ((highestMidi - lowestMidi) * binsPerSemitone).toInt() + 1

        val fft = FFT(n)
        val window = FloatArray(n) { (0.5 - 0.5 * cos(2 * PI * it / n)).toFloat() }
        val registerWeight = FloatArray(nb) { b ->
            val m = lowestMidi + b.toDouble() / binsPerSemitone
            val fade = 1 / (1 + exp(-(m - registerFloor) / 1.5))
            (fade * max(0.5, 1 + registerTilt * (m - 60))).toFloat()
        }
        val harmonicWeight = FloatArray(harmonics + 1) { if (it == 0) 1f else harmonicDecay.pow(it - 1).toFloat() }

        val ringSize = max(1, medianFrames or 1)
        val mid = ringSize / 2
        val ring = ArrayDeque<FloatArray>()
        val salience = FloatArray(frameCount * nb)
        val frameMax = FloatArray(frameCount)
        val frameMean = FloatArray(frameCount)
        val re = FloatArray(n); val im = FloatArray(n)
        val column = FloatArray(ringSize)
        val enhanced = FloatArray(half)
        val peakFreq = DoubleArray(half); val peakAmp = FloatArray(half)

        fun spectrum(frame: Int, out: FloatArray): FloatArray {
            val start = frame * hop
            for (i in 0 until n) { re[i] = x[start + i] * window[i]; im[i] = 0f }
            fft.forward(re, im)
            for (k in 0 until half) out[k] = sqrt(re[k] * re[k] + im[k] * im[k])
            return out
        }

        for (k in 0 until ringSize) ring.addLast(spectrum(min(frameCount - 1, max(0, k - mid)), FloatArray(half)))
        for (t in 0 until frameCount) {
            if (t > 0) {
                val oldest = ring.removeFirst()
                ring.addLast(spectrum(min(frameCount - 1, t + mid), oldest))
            }
            val centre = ring[mid]
            var top = 0f
            for (k in 1..maxBin + 1) {
                for (j in 0 until ringSize) column[j] = ring[j][k]
                column.sort()
                enhanced[k] = min(centre[k], column[mid])
                top = max(top, enhanced[k])
            }
            if (top <= 1e-6f) continue

            var count = 0
            val floorLevel = top * 0.01f
            for (k in 2..maxBin) {
                if (enhanced[k] > floorLevel && enhanced[k] > enhanced[k - 1] && enhanced[k] >= enhanced[k + 1]) {
                    val a = ln(enhanced[k - 1] + 1e-9); val b = ln(enhanced[k] + 1e-9); val c = ln(enhanced[k + 1] + 1e-9)
                    val denom = a - 2 * b + c
                    val p = if (abs(denom) > 1e-12) 0.5 * (a - c) / denom else 0.0
                    peakFreq[count] = (k + p) * sr / n
                    peakAmp[count] = exp(b - 0.25 * (a - c) * p).toFloat()
                    count++
                }
            }
            var order = (0 until count).toList()
            if (count > 40) order = order.sortedByDescending { peakAmp[it] }.take(40)

            val base = t * nb
            val bps = binsPerSemitone.toDouble()
            for (i in order) {
                val freq = peakFreq[i]; val amp = peakAmp[i]
                for (h in 1..harmonics) {
                    val m = 69 + 12 * log2(freq / h / 440)
                    if (m < lowestMidi - 1 || m > highestMidi + 1) continue
                    val c = (m - lowestMidi) * bps
                    val lo = max(0, ceil(c - bps).toInt()); val hi = min(nb - 1, floor(c + bps).toInt())
                    if (lo > hi) continue
                    val v = amp * harmonicWeight[h]
                    for (b in lo..hi) {
                        val w = cos(PI * (abs(b - c) / bps) / 2)
                        salience[base + b] += v * (w * w).toFloat()
                    }
                }
            }
            var fm = 0f; var sum = 0f
            for (b in 0 until nb) {
                salience[base + b] *= registerWeight[b]
                fm = max(fm, salience[base + b]); sum += salience[base + b]
            }
            frameMax[t] = fm
            frameMean[t] = sum / nb
        }

        val voicedMax = frameMax.filter { it > 0 }.sorted()
        if (voicedMax.isEmpty()) return emptyList()
        val ref = max(voicedMax[min(voicedMax.size - 1, (voicedMax.size * 0.9).toInt())], 1e-9f)

        // Viterbi over salience bins.
        val prev = FloatArray(nb) { salience[it] / ref }
        val cur = FloatArray(nb)
        val back = ShortArray(frameCount * nb)
        val step = stepPenalty.toFloat(); val jump = jumpPenalty.toFloat()
        val reach = 3
        for (t in 1 until frameCount) {
            var bestPrev = Float.NEGATIVE_INFINITY; var bestPrevBin = 0
            for (b in 0 until nb) if (prev[b] > bestPrev) { bestPrev = prev[b]; bestPrevBin = b }
            val base = t * nb
            for (b in 0 until nb) {
                var best = bestPrev - jump
                var arg = bestPrevBin
                for (d in -reach..reach) {
                    val j = b + d
                    if (j < 0 || j >= nb) continue
                    val s = prev[j] - step * abs(d)
                    if (s > best) { best = s; arg = j }
                }
                cur[b] = best + salience[base + b] / ref
                back[base + b] = arg.toShort()
            }
            val shift = cur.max()
            for (b in 0 until nb) prev[b] = cur[b] - shift
        }
        val path = IntArray(frameCount)
        var b = 0
        for (j in 0 until nb) if (prev[j] > prev[b]) b = j
        for (t in frameCount - 1 downTo 0) { path[t] = b; b = back[t * nb + b].toInt() }

        val frames = ArrayList<PitchFrame>(frameCount)
        val octave = 12 * binsPerSemitone
        for (t in 0 until frameCount) {
            val base = t * nb
            var pb = path[t]
            if (octaveBelowRatio > 0 && pb - octave >= 0) {
                var lower = pb - octave
                for (d in -1..1) if (pb - octave + d >= 0 && salience[base + pb - octave + d] > salience[base + lower]) lower = pb - octave + d
                if (salience[base + lower] >= octaveBelowRatio * salience[base + pb]) pb = lower
            }
            val s = (salience[base + pb] / ref).toDouble()
            val contrast = salience[base + pb].toDouble() / max(frameMean[t].toDouble(), 1e-12)
            val time = (t * hop + n / 2.0) / sr
            if (s < voicingThreshold || contrast < minContrast) {
                frames += PitchFrame(time, null, 0.0, 0.00001)
                continue
            }
            var fb = pb.toDouble()
            if (pb > 0 && pb < nb - 1) {
                val a = salience[base + pb - 1].toDouble(); val c0 = salience[base + pb].toDouble(); val c = salience[base + pb + 1].toDouble()
                val denom = a - 2 * c0 + c
                if (abs(denom) > 1e-12) fb += max(-0.5, min(0.5, 0.5 * (a - c) / denom))
            }
            val midi = lowestMidi + fb / binsPerSemitone
            frames += PitchFrame(time, 440 * 2.0.pow((midi - 69) / 12), max(0.6, min(1.0, s)), 0.25 * min(2.0, s))
        }
        return frames
    }
}

/** Iterative radix-2 complex FFT (in place). Size must be a power of two. */
internal class FFT(val size: Int) {
    private val cosTable: FloatArray
    private val sinTable: FloatArray
    private val reversed: IntArray

    init {
        require(size > 1 && size and (size - 1) == 0) { "FFT size must be a power of two" }
        cosTable = FloatArray(size / 2) { cos(-2 * PI * it / size).toFloat() }
        sinTable = FloatArray(size / 2) { sin(-2 * PI * it / size).toFloat() }
        val bits = Integer.numberOfTrailingZeros(size)
        reversed = IntArray(size) { i ->
            var r = 0; var v = i
            repeat(bits) { r = (r shl 1) or (v and 1); v = v shr 1 }
            r
        }
    }

    fun forward(re: FloatArray, im: FloatArray) {
        val n = size
        for (i in 0 until n) {
            val j = reversed[i]
            if (j > i) {
                val tr = re[i]; re[i] = re[j]; re[j] = tr
                val ti = im[i]; im[i] = im[j]; im[j] = ti
            }
        }
        var len = 2
        while (len <= n) {
            val halfLen = len / 2
            val stride = n / len
            var i = 0
            while (i < n) {
                for (k in 0 until halfLen) {
                    val wr = cosTable[k * stride]; val wi = sinTable[k * stride]
                    val a = i + k; val b = a + halfLen
                    val tr = re[b] * wr - im[b] * wi
                    val ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                }
                i += len
            }
            len = len shl 1
        }
    }
}
