package app.fword.core

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * basic-pitch (Spotify, Apache-2.0, ICASSP 2022) on the device in plain Kotlin. A port of
 * Packages/FWordCore/Sources/FWordCore/Transcription/BasicPitch.swift: the same weights file
 * (basic-pitch-nmp.bin, read from the Swift package's Resources folder at build time) and the same
 * operations as the original model's graph. BasicPitchTest checks it against the shared fixture.
 */
class BasicPitchModel(weights: ByteArray) {
    companion object {
        const val SAMPLE_RATE = 22_050.0
        const val WINDOW_SAMPLES = 43_844
        const val FRAMES_PER_WINDOW = 172
        const val HOP = 256
        const val NOTE_BINS = 88
        const val CONTOUR_BINS = 264
        internal const val CQT_BINS = 309
        internal const val BINS_PER_OCTAVE = 36
        internal const val OCTAVES = 9
        internal const val KERNEL = 256
        internal const val KEPT_FRAMES = 142
        internal const val CONTEXT_FRAMES = 15
        const val FRAME_DURATION = HOP / SAMPLE_RATE

        /** The model shipped with the app, loaded once (null if the weights are missing). */
        val shared: BasicPitchModel? by lazy {
            BasicPitchModel::class.java.getResourceAsStream("/basic-pitch-nmp.bin")?.use { BasicPitchModel(it.readBytes()) }
        }

        internal fun reflectPad(x: FloatArray, p: Int): FloatArray {
            val out = FloatArray(x.size + 2 * p)
            System.arraycopy(x, 0, out, p, x.size)
            for (i in 0 until p) {
                out[p - 1 - i] = x[min(x.size - 1, i + 1)]
                out[p + x.size + i] = x[max(0, x.size - 2 - i)]
            }
            return out
        }

        /** c (m × n) = a (m × k) · b (k × n), row-major. */
        internal fun gemm(m: Int, n: Int, k: Int, a: FloatArray, b: FloatArray, c: FloatArray) {
            for (i in 0 until m) {
                val row = i * n
                java.util.Arrays.fill(c, row, row + n, 0f)
                for (l in 0 until k) {
                    val v = a[i * k + l]
                    if (v == 0f) continue
                    val src = l * n
                    for (j in 0 until n) c[row + j] += v * b[src + j]
                }
            }
        }
    }

    internal class Conv(val w: FloatArray, val b: FloatArray, val o: Int, val c: Int, val kh: Int, val kw: Int, val sw: Int,
                        val padTop: Int, val padLeft: Int, val padBottom: Int, val padRight: Int)

    internal val cqtA: FloatArray
    internal val cqtB: FloatArray
    private val lowpass: FloatArray
    private val lengthNorm: FloatArray
    internal val contour1: Conv
    private val contour2: Conv
    private val note1: Conv
    private val note2: Conv
    private val onset1: Conv
    private val onset2: Conv

    init {
        val buf = ByteBuffer.wrap(weights).order(ByteOrder.LITTLE_ENDIAN)
        require(weights.size > 12 && String(weights, 0, 4, Charsets.US_ASCII) == "FWBP") { "not an FWBP weights file" }
        buf.position(4)
        require(buf.int == 1) { "weights version" }
        val count = buf.int
        val arrays = HashMap<String, Pair<List<Int>, FloatArray>>()
        repeat(count) {
            val nameBytes = ByteArray(buf.int).also { buf.get(it) }
            val shape = List(buf.int) { buf.int }
            val values = FloatArray(shape.fold(1) { a, b -> a * b }) { buf.float }
            arrays[String(nameBytes, Charsets.UTF_8)] = shape to values
        }
        fun array(name: String, shape: List<Int>): FloatArray {
            val a = arrays[name] ?: error("weights: no $name")
            require(a.first == shape) { "weights: $name has shape ${a.first}" }
            return a.second
        }
        fun conv(name: String, shape: List<Int>, sw: Int, pads: List<Int>) = Conv(
            array(name + "_w", shape), array(name + "_b", listOf(shape[0])), shape[0], shape[1], shape[2], shape[3], sw,
            pads[0], pads[1], pads[2], pads[3])
        cqtA = array("cqt_a", listOf(36, 256))
        cqtB = array("cqt_b", listOf(36, 256))
        lowpass = array("lowpass", listOf(256))
        lengthNorm = array("lnorm", listOf(309))
        contour1 = conv("contour1", listOf(8, 8, 3, 39), 1, listOf(1, 19, 1, 19))
        contour2 = conv("contour2", listOf(1, 8, 5, 5), 1, listOf(2, 2, 2, 2))
        note1 = conv("note1", listOf(32, 1, 7, 7), 3, listOf(3, 2, 3, 2))
        note2 = conv("note2", listOf(1, 32, 7, 3), 1, listOf(3, 1, 3, 1))
        onset1 = conv("onset1", listOf(32, 8, 5, 5), 3, listOf(2, 1, 2, 1))
        onset2 = conv("onset2", listOf(1, 33, 3, 3), 1, listOf(1, 1, 1, 1))
    }

    /** Raw network output for one window, frame-major: note and onset 172 × 88, contour 172 × 264. */
    class Window(val note: FloatArray, val onset: FloatArray, val contour: FloatArray)

    fun predictWindow(audio: FloatArray): Window {
        require(audio.size == WINDOW_SAMPLES) { "basic-pitch takes $WINDOW_SAMPLES samples" }
        val frames = FRAMES_PER_WINDOW
        val stacked = harmonicStack(normalizedLog(cqtMagnitude(audio)))
        val h1 = conv2d(stacked, frames, CONTOUR_BINS, contour1).also { relu(it) }
        val contour = conv2d(h1, frames, CONTOUR_BINS, contour2).also { sigmoid(it) }
        val h2 = conv2d(contour, frames, CONTOUR_BINS, note1).also { relu(it) }
        val note = conv2d(h2, frames, NOTE_BINS, note2).also { sigmoid(it) }
        val features = conv2d(stacked, frames, CONTOUR_BINS, onset1).also { relu(it) }
        val onset = conv2d(note + features, frames, NOTE_BINS, onset2).also { sigmoid(it) }
        return Window(note, onset, contour)
    }

    private fun cqtMagnitude(audio: FloatArray): FloatArray {
        val frames = FRAMES_PER_WINDOW
        val bins = BINS_PER_OCTAVE
        val octave = arrayOfNulls<FloatArray>(OCTAVES)
        var x = audio
        val columns = FloatArray(KERNEL * frames)
        val re = FloatArray(bins * frames)
        val im = FloatArray(bins * frames)
        for (o in 0 until OCTAVES) {
            if (o > 0) x = halve(x)
            val hop = max(1, HOP shr o)
            val padded = reflectPad(x, 128)
            check((padded.size - KERNEL) / hop + 1 == frames)
            for (j in 0 until KERNEL) {
                val row = j * frames
                for (t in 0 until frames) columns[row + t] = padded[t * hop + j]
            }
            gemm(bins, frames, KERNEL, cqtA, columns, re)
            gemm(bins, frames, KERNEL, cqtB, columns, im)
            octave[o] = FloatArray(bins * frames) { sqrt(re[it] * re[it] + im[it] * im[it]) }
        }
        val out = FloatArray(frames * CQT_BINS)
        val skip = OCTAVES * bins - CQT_BINS
        for (b in 0 until CQT_BINS) {
            val g = b + skip
            val oct = octave[OCTAVES - 1 - g / bins]!!
            val kb = g % bins
            val scale = lengthNorm[b]
            for (t in 0 until frames) out[t * CQT_BINS + b] = oct[kb * frames + t] * scale
        }
        return out
    }

    private fun halve(x: FloatArray): FloatArray {
        val n = (x.size + 254 - KERNEL) / 2 + 1
        val padded = FloatArray(x.size + 254)
        System.arraycopy(x, 0, padded, 127, x.size)
        return FloatArray(n) { i ->
            var acc = 0f
            val s = 2 * i
            for (j in 0 until KERNEL) acc += padded[s + j] * lowpass[j]
            acc
        }
    }

    private fun normalizedLog(mag: FloatArray): FloatArray {
        val v = FloatArray(mag.size) { (ln(mag[it] * mag[it] + 1e-10f) * 0.4342944622039795f) * 10f }
        val lo = v.minOrNull() ?: 0f
        for (i in v.indices) v[i] -= lo
        val hi = v.maxOrNull() ?: 0f
        for (i in v.indices) {
            val n = if (hi == 0f) 0f else v[i] / hi
            v[i] = n * 2.480741024017334f + -0.8769183158874512f
        }
        return v
    }

    private fun harmonicStack(bn: FloatArray): FloatArray {
        val frames = FRAMES_PER_WINDOW
        val width = CONTOUR_BINS
        val shifts = intArrayOf(-36, 0, 36, 57, 72, 84, 93, 101)
        val out = FloatArray(shifts.size * frames * width)
        for ((c, s) in shifts.withIndex()) {
            for (t in 0 until frames) {
                val dst = (c * frames + t) * width
                for (b in 0 until width) {
                    val src = b + s
                    if (src >= 0 && src < CQT_BINS) out[dst + b] = bn[t * CQT_BINS + src]
                }
            }
        }
        return out
    }

    /** 2-D convolution (stride 1 in time, sw in frequency) as im2col + matrix product, a few rows at a time. */
    private fun conv2d(x: FloatArray, h: Int, w: Int, cv: Conv): FloatArray {
        val hp = h + cv.padTop + cv.padBottom
        val wp = w + cv.padLeft + cv.padRight
        val ho = hp - cv.kh + 1
        val wo = (wp - cv.kw) / cv.sw + 1
        check(x.size == cv.c * h * w)
        val padded = FloatArray(cv.c * hp * wp)
        for (c in 0 until cv.c) for (y in 0 until h) {
            System.arraycopy(x, (c * h + y) * w, padded, (c * hp + y + cv.padTop) * wp + cv.padLeft, w)
        }
        val kSize = cv.c * cv.kh * cv.kw
        val rowsPerChunk = max(1, min(ho, 1_500_000 / max(1, kSize * wo)))
        val out = FloatArray(cv.o * ho * wo)
        val patch = FloatArray(kSize * rowsPerChunk * wo)
        val result = FloatArray(cv.o * rowsPerChunk * wo)
        var y0 = 0
        while (y0 < ho) {
            val rows = min(rowsPerChunk, ho - y0)
            val n = rows * wo
            for (c in 0 until cv.c) for (dh in 0 until cv.kh) for (dw in 0 until cv.kw) {
                val row = ((c * cv.kh + dh) * cv.kw + dw) * n
                for (r in 0 until rows) {
                    val s = (c * hp + y0 + r + dh) * wp + dw
                    val d = row + r * wo
                    if (cv.sw == 1) System.arraycopy(padded, s, patch, d, wo)
                    else for (i in 0 until wo) patch[d + i] = padded[s + i * cv.sw]
                }
            }
            gemm(cv.o, n, kSize, cv.w, patch, result)
            for (o in 0 until cv.o) {
                val bias = cv.b[o]
                val dst = o * ho * wo + y0 * wo
                for (i in 0 until n) out[dst + i] = result[o * n + i] + bias
            }
            y0 += rows
        }
        return out
    }

    private fun relu(x: FloatArray) { for (i in x.indices) if (x[i] < 0f) x[i] = 0f }
    private fun sigmoid(x: FloatArray) { for (i in x.indices) x[i] = 1f / (1f + exp(-x[i])) }

    /**
     * The whole recording (mono, 22,050 Hz) through the network in 2-second windows that overlap by
     * 30 frames and advance by exactly the 142 frames each one keeps (frame n is at n × 256 samples).
     */
    fun predict(x: FloatArray): BasicPitchOutput {
        val frameCount = (x.size.toDouble() * (SAMPLE_RATE.toInt() / HOP) / SAMPLE_RATE).toInt()
        if (frameCount <= 0) return BasicPitchOutput(0, FloatArray(0), FloatArray(0), FloatArray(0))
        val pad = CONTEXT_FRAMES * HOP
        val stride = KEPT_FRAMES * HOP
        val windows = (frameCount + KEPT_FRAMES - 1) / KEPT_FRAMES
        fun window(w: Int): Window {
            val chunk = FloatArray(WINDOW_SAMPLES)
            val start = w * stride - pad
            for (i in 0 until WINDOW_SAMPLES) {
                val j = start + i
                if (j >= 0 && j < x.size) chunk[i] = x[j]
            }
            return predictWindow(chunk)
        }
        val workers = max(1, min(windows, min(Runtime.getRuntime().availableProcessors(), 4)))
        val results: List<Window> = if (workers == 1) List(windows) { window(it) } else {
            val pool = Executors.newFixedThreadPool(workers)
            try { (0 until windows).map { w -> pool.submit<Window> { window(w) } }.map { it.get() } } finally { pool.shutdown() }
        }
        val note = FloatArray(frameCount * NOTE_BINS)
        val onset = FloatArray(frameCount * NOTE_BINS)
        val contour = FloatArray(frameCount * CONTOUR_BINS)
        for ((w, r) in results.withIndex()) {
            val keep = min(KEPT_FRAMES, frameCount - w * KEPT_FRAMES)
            System.arraycopy(r.note, CONTEXT_FRAMES * NOTE_BINS, note, w * KEPT_FRAMES * NOTE_BINS, keep * NOTE_BINS)
            System.arraycopy(r.onset, CONTEXT_FRAMES * NOTE_BINS, onset, w * KEPT_FRAMES * NOTE_BINS, keep * NOTE_BINS)
            System.arraycopy(r.contour, CONTEXT_FRAMES * CONTOUR_BINS, contour, w * KEPT_FRAMES * CONTOUR_BINS, keep * CONTOUR_BINS)
        }
        return BasicPitchOutput(frameCount, note, onset, contour)
    }
}

/** basic-pitch output for a whole recording, frame-major (one frame every 256 samples at 22,050 Hz). */
class BasicPitchOutput(val frames: Int, val note: FloatArray, val onset: FloatArray, val contour: FloatArray)

/** A note found in basic-pitch's output, in frames. */
data class DetectedNote(val startFrame: Int, val endFrame: Int, val pitch: Int, val amplitude: Double, val fromOnset: Boolean) {
    val startSeconds: Double get() = startFrame * BasicPitchModel.FRAME_DURATION
    val endSeconds: Double get() = endFrame * BasicPitchModel.FRAME_DURATION
    val frameCount: Int get() = endFrame - startFrame
}

/** basic-pitch's note decoding (output_to_notes_polyphonic), as BasicPitchDecoder in Swift. */
class BasicPitchDecoder {
    var onsetThreshold = 0.5f
    var frameThreshold = 0.3f
    var minNoteFrames = 11
    var inferOnsets = true
    var melodiaTrick = true
    var energyTolerance = 11
    var lowestPitch: Int? = null
    var highestPitch: Int? = null

    fun decode(out: BasicPitchOutput): List<DetectedNote> {
        val n = out.frames
        val bins = BasicPitchModel.NOTE_BINS
        if (n <= 2) return emptyList()
        val frames = out.note.copyOf()
        var onsets = out.onset.copyOf()
        highestPitch?.let { hi -> for (t in 0 until n) for (f in max(0, hi - 21 + 1) until bins) { frames[t * bins + f] = 0f; onsets[t * bins + f] = 0f } }
        lowestPitch?.let { lo -> for (t in 0 until n) for (f in 0 until min(bins, max(0, lo - 21))) { frames[t * bins + f] = 0f; onsets[t * bins + f] = 0f } }
        if (inferOnsets) onsets = inferredOnsets(onsets, frames, n)

        val peaks = ArrayList<IntArray>()
        for (t in 1 until n - 1) for (f in 0 until bins) {
            val v = onsets[t * bins + f]
            if (v >= onsetThreshold && v > onsets[(t - 1) * bins + f] && v > onsets[(t + 1) * bins + f]) peaks.add(intArrayOf(t, f))
        }
        val remaining = frames.copyOf()
        val notes = ArrayList<DetectedNote>()
        fun clear(t: Int, f: Int) {
            remaining[t * bins + f] = 0f
            if (f < bins - 1) remaining[t * bins + f + 1] = 0f
            if (f > 0) remaining[t * bins + f - 1] = 0f
        }
        fun mean(a: Int, b: Int, f: Int): Double {
            if (b <= a) return 0.0
            var s = 0.0
            for (t in a until b) s += frames[t * bins + f].toDouble()
            return s / (b - a)
        }
        for (p in peaks.asReversed()) {
            val start = p[0]
            val f = p[1]
            if (start >= n - 1) continue
            var i = start + 1
            var k = 0
            while (i < n - 1 && k < energyTolerance) {
                if (remaining[i * bins + f] < frameThreshold) k++ else k = 0
                i++
            }
            i -= k
            if (i - start <= minNoteFrames) continue
            for (t in start until i) clear(t, f)
            notes.add(DetectedNote(start, i, f + 21, mean(start, i, f), true))
        }
        if (melodiaTrick) {
            // The strongest remaining activation first (ties: the first in frame-major order).
            val heap = java.util.PriorityQueue<Long>(compareBy<Long> { -java.lang.Float.intBitsToFloat((it ushr 32).toInt()) }.thenBy { it and 0xFFFFFFFFL })
            for (idx in remaining.indices) if (remaining[idx] > frameThreshold) heap.add((remaining[idx].toRawBits().toLong() shl 32) or idx.toLong())
            while (heap.isNotEmpty()) {
                val e = heap.poll()
                val value = java.lang.Float.intBitsToFloat((e ushr 32).toInt())
                val idx = (e and 0xFFFFFFFFL).toInt()
                if (remaining[idx] != value) continue
                val mid = idx / bins
                val f = idx % bins
                remaining[idx] = 0f
                var i = mid + 1
                var k = 0
                while (i < n - 1 && k < energyTolerance) {
                    if (remaining[i * bins + f] < frameThreshold) k++ else k = 0
                    clear(i, f)
                    i++
                }
                val end = i - 1 - k
                i = mid - 1; k = 0
                while (i > 0 && k < energyTolerance) {
                    if (remaining[i * bins + f] < frameThreshold) k++ else k = 0
                    clear(i, f)
                    i--
                }
                val start = i + 1 + k
                if (end - start <= minNoteFrames) continue
                notes.add(DetectedNote(start, end, f + 21, mean(start, end, f), false))
            }
        }
        return notes
    }

    internal fun inferredOnsets(onsets: FloatArray, frames: FloatArray, n: Int): FloatArray {
        val bins = BasicPitchModel.NOTE_BINS
        val diff = FloatArray(n * bins)
        for (t in 2 until n) for (f in 0 until bins) {
            val x = frames[t * bins + f]
            diff[t * bins + f] = max(0f, min(x - frames[(t - 1) * bins + f], x - frames[(t - 2) * bins + f]))
        }
        val maxOnset = onsets.maxOrNull() ?: 0f
        val maxDiff = diff.maxOrNull() ?: 0f
        if (maxDiff <= 0f) return onsets
        return FloatArray(onsets.size) { max(onsets[it], maxOnset * diff[it] / maxDiff) }
    }
}

/** Picks the melody line out of basic-pitch's notes; see MelodyLineSelector in Swift for the method. */
class MelodyLineSelector(val source: AudioSourceKind) {
    var lowestPitch: Int
    var highestPitch: Int
    var registerTilt: Double
    var restLevel: Double
    var chordWeight = 1.0
    var chordTopWeight = 1.0
    var switchCost = 0.4
    var costPerSemitone = 0.03
    var ghostRatio = 0.9

    init {
        when (source) {
            AudioSourceKind.GUITAR -> { lowestPitch = 38; highestPitch = 90; registerTilt = 0.0; restLevel = 0.05 }
            AudioSourceKind.VOICE -> { lowestPitch = 40; highestPitch = 88; registerTilt = 0.0; restLevel = 0.05 }
            AudioSourceKind.FULL_SONG -> {
                lowestPitch = 52; highestPitch = 96; registerTilt = 0.02; restLevel = 0.35
                chordWeight = 0.7; chordTopWeight = 0.85; ghostRatio = 0.75
            }
        }
    }

    fun select(notes: List<DetectedNote>, out: BasicPitchOutput): List<DetectedNote> {
        if (out.frames <= 0) return emptyList()
        val real = removeGhosts(notes)
        val candidates = real.filter { it.pitch in lowestPitch..highestPitch && it.endFrame > it.startFrame }
            .sortedWith(compareBy<DetectedNote> { it.startFrame }.thenBy { -it.amplitude })
        if (candidates.isEmpty()) return emptyList()
        val bins = BasicPitchModel.NOTE_BINS
        val prefix = candidates.map { n ->
            val w = weight(n, real) * (1 + registerTilt * (n.pitch - 64))
            val end = min(out.frames, n.endFrame)
            val sums = DoubleArray(max(0, end - n.startFrame) + 1)
            var acc = 0.0
            for (t in n.startFrame until end) {
                acc += out.note[t * bins + n.pitch - 21] * w - restLevel
                sums[t - n.startFrame + 1] = acc
            }
            sums
        }
        fun value(i: Int, until: Int): Double {
            val k = max(0, min(prefix[i].size - 1, until - candidates[i].startFrame))
            return prefix[i][k]
        }
        val best = DoubleArray(candidates.size)
        val from = IntArray(candidates.size) { -1 }
        for (j in candidates.indices) {
            val sj = candidates[j].startFrame
            var i = j - 1
            while (i >= 0) {
                val si = candidates[i].startFrame
                if (sj - si > 2) {
                    val v = best[i] + value(i, sj) - switchCost - costPerSemitone * abs(candidates[j].pitch - candidates[i].pitch)
                    if (v > best[j]) { best[j] = v; from[j] = i }
                }
                if (sj - si > 2_000) break
                i--
            }
        }
        var end = -1
        var total = 0.0
        for (j in candidates.indices) {
            val v = best[j] + value(j, candidates[j].endFrame)
            if (v > total) { total = v; end = j }
        }
        val chain = ArrayList<Int>()
        while (end >= 0) { chain.add(end); end = from[end] }
        chain.reverse()
        val line = ArrayList<DetectedNote>()
        for ((k, i) in chain.withIndex()) {
            var n = candidates[i]
            if (k + 1 < chain.size) n = n.copy(endFrame = min(n.endFrame, candidates[chain[k + 1]].startFrame))
            if (value(i, n.endFrame) <= 0) continue
            line.add(n)
        }
        val joined = ArrayList<DetectedNote>()
        for (n in line) {
            val last = joined.lastOrNull()
            if (last != null && last.pitch == n.pitch && n.startFrame - last.endFrame <= 3 && (source == AudioSourceKind.VOICE || !n.fromOnset)) {
                joined[joined.size - 1] = last.copy(endFrame = max(last.endFrame, n.endFrame))
                continue
            }
            joined.add(n)
        }
        return joined.filter { it.frameCount >= 3 }
    }

    private fun weight(n: DetectedNote, all: List<DetectedNote>): Double {
        if (chordWeight >= 1) return 1.0
        val together = all.filter { it.pitch >= 48 && abs(it.startFrame - n.startFrame) <= 3 }
        if (together.size < 3) return 1.0
        return if (together.all { it.pitch <= n.pitch }) chordTopWeight else chordWeight
    }

    internal fun removeGhosts(notes: List<DetectedNote>): List<DetectedNote> {
        val overtones = setOf(12, 19, 24, 28, 31)
        return notes.filter { b ->
            notes.none { a ->
                if (a == b || (b.pitch - a.pitch) !in overtones || b.amplitude >= a.amplitude * ghostRatio) return@none false
                val overlap = min(a.endFrame, b.endFrame) - max(a.startFrame, b.startFrame)
                abs(a.startFrame - b.startFrame) <= 4 || overlap >= 0.7 * b.frameCount
            }
        }
    }
}

/** Kaiser-windowed sinc resampling (32 zero crossings), as HighQualityResampler in Swift. */
object HighQualityResampler {
    fun resample(x: FloatArray, from: Double, to: Double): FloatArray {
        if (from <= 0 || to <= 0 || x.isEmpty()) return FloatArray(0)
        if (abs(from - to) < 0.5) return x
        val ratio = to / from
        val cutoff = 0.95 * min(1.0, ratio)
        val halfWidth = 16.0 / cutoff
        val steps = 512
        val tableCount = (halfWidth * steps).toInt() + 2
        val beta = 8.6
        fun bessel0(v: Double): Double {
            var sum = 1.0
            var term = 1.0
            var k = 1.0
            while (term > 1e-12 * sum) { term *= (v / (2 * k)) * (v / (2 * k)); sum += term; k += 1 }
            return sum
        }
        val i0Beta = bessel0(beta)
        val table = FloatArray(tableCount)
        for (i in 0 until tableCount) {
            val u = i.toDouble() / steps
            if (u >= halfWidth) break
            val s = if (u == 0.0) 1.0 else sin(PI * cutoff * u) / (PI * cutoff * u)
            val r = u / halfWidth
            table[i] = (cutoff * s * bessel0(beta * sqrt(1 - r * r)) / i0Beta).toFloat()
        }
        val n = (x.size * ratio).toInt()
        val reach = kotlin.math.ceil(halfWidth).toInt()
        return FloatArray(n) { i ->
            val centre = i / ratio
            val j0 = kotlin.math.floor(centre).toInt()
            var acc = 0f
            for (j in max(0, j0 - reach)..min(x.size - 1, j0 + reach)) {
                val pos = abs(centre - j) * steps
                val k = pos.toInt()
                if (k + 1 >= table.size) continue
                val frac = (pos - k).toFloat()
                acc += x[j] * (table[k] + (table[k + 1] - table[k]) * frac)
            }
            acc
        }
    }
}

/** Recording → melody notes with basic-pitch. */
object BasicPitchTranscription {
    class Analysis(val output: BasicPitchOutput, val allNotes: List<DetectedNote>, val line: List<DetectedNote>,
                   val vocalsRemoved: Boolean = false)

    /**
     * For a full band (FULL_SONG) the singer is first taken out with Open-Unmix (OpenUnmixModel)
     * unless [removeVocals] is false, as on the iPhone (eval/separation: F1 of the lead line 60% → 77%
     * on real lead guitar with a real singer).
     */
    fun analyze(samples: FloatArray, sampleRate: Double, source: AudioSourceKind, removeVocals: Boolean = true): Analysis? {
        val model = BasicPitchModel.shared ?: return null
        var input = samples
        var rate = sampleRate
        var vocalsRemoved = false
        val unmix = if (source == AudioSourceKind.FULL_SONG && removeVocals) OpenUnmixModel.shared else null
        if (unmix != null) {
            input = unmix.removeVocals(samples, sampleRate)
            rate = OpenUnmixModel.SAMPLE_RATE
            vocalsRemoved = true
        }
        val out = model.predict(HighQualityResampler.resample(input, rate, BasicPitchModel.SAMPLE_RATE))
        // Melodies have notes shorter than basic-pitch's 128 ms; the line selection removes the blips.
        val all = BasicPitchDecoder().apply { minNoteFrames = 5 }.decode(out)
        return Analysis(out, all, MelodyLineSelector(source).select(all, out), vocalsRemoved)
    }

    fun rawNotes(line: List<DetectedNote>): List<RawNote> = line.mapIndexed { i, n ->
        var technique = Technique.NORMAL
        if (!n.fromOnset && i > 0 && n.startFrame - line[i - 1].endFrame <= 1) {
            val step = n.pitch - line[i - 1].pitch
            if (step in 1..4) technique = Technique.HAMMER_ON else if (step in -4..-1) technique = Technique.PULL_OFF
        }
        val velocity = min(1.0, max(0.15, (n.amplitude - 0.25) / 0.6))
        RawNote(n.pitch, n.startSeconds, n.endSeconds, min(1.0, n.amplitude), velocity, technique)
    }
}
