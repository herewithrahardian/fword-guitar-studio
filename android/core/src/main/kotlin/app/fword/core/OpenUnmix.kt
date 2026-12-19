package app.fword.core

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Open-Unmix (Inria, MIT) `umxhq` vocals model on the device in plain Kotlin: takes the singer out
 * of a full-band recording before the lead line is followed. A port of
 * Packages/FWordCore/Sources/FWordCore/Transcription/OpenUnmix.swift, step by step, with the same
 * weights file (openunmix-vocals.bin, read from the Swift package's Resources folder at build time).
 * OpenUnmixTest checks it against the shared fixture made by tools/open-unmix/ref.py.
 */
class OpenUnmixModel(weights: ByteArray) {
    companion object {
        const val SAMPLE_RATE = 44_100.0
        const val WIENER_FRAMES = 300
        internal const val N_FFT = 4096
        internal const val HOP = 1024
        internal const val BINS = 2049
        internal const val MAX_BIN = 1487
        internal const val HIDDEN = 512
        internal const val LSTM_HIDDEN = 256
        internal const val EPS = 1e-10

        /** The model shipped with the app, loaded once (null if the weights are missing). */
        val shared: OpenUnmixModel? by lazy {
            OpenUnmixModel::class.java.getResourceAsStream("/openunmix-vocals.bin")?.use { OpenUnmixModel(it.readBytes()) }
        }

        /** Whether the app can take the singer out on the device. */
        val isAvailable: Boolean get() = shared != null

        internal val window = FloatArray(N_FFT) { (0.5 - 0.5 * cos(2 * PI * it / N_FFT)).toFloat() }

        internal fun frames(n: Int) = 1 + n / HOP

        /** IEEE half → Float. */
        internal fun half(h: Int): Float {
            val sign = (h and 0x8000) shl 16
            val exponent = (h shr 10) and 0x1F
            val mantissa = h and 0x3FF
            if (exponent == 0) {
                val v = mantissa * Float.fromBits(0x3380_0000) // mantissa × 2⁻²⁴
                return if (sign == 0) v else -v
            }
            if (exponent == 31) return Float.fromBits(sign or 0x7F80_0000 or (mantissa shl 13))
            return Float.fromBits(sign or ((exponent + 112) shl 23) or (mantissa shl 13))
        }

        internal fun transpose(a: FloatArray, rows: Int, columns: Int): FloatArray {
            val t = FloatArray(a.size)
            for (r in 0 until rows) for (c in 0 until columns) t[c * rows + r] = a[r * columns + c]
            return t
        }

        private fun sigmoid(x: Float) = 1f / (1f + exp(-x))

        /**
         * openunmix's `wiener(…, iterations=1, residual=True)` reduced to the gain of the residual,
         * averaged over both channels. `vocal` is rows × 2 × bins and already divided by `scale`
         * (openunmix's max_abs); `mixture` is rows × bins and divided here.
         */
        internal fun residualGain(vocal: DoubleArray, mixture: DoubleArray, scale: Double, rows: Int): DoubleArray {
            val bins = BINS
            val rv = DoubleArray(3 * bins); val rr = DoubleArray(3 * bins)
            val sv = DoubleArray(bins); val sr = DoubleArray(bins)
            for (r in 0 until rows) for (k in 0 until bins) {
                val v0 = vocal[(r * 2) * bins + k]; val v1 = vocal[(r * 2 + 1) * bins + k]
                val m = mixture[r * bins + k] / scale
                val r0 = m - v0; val r1 = m - v1
                rv[3 * k] += v0 * v0; rv[3 * k + 1] += v0 * v1; rv[3 * k + 2] += v1 * v1
                rr[3 * k] += r0 * r0; rr[3 * k + 1] += r0 * r1; rr[3 * k + 2] += r1 * r1
                sv[k] += (v0 * v0 + v1 * v1) / 2
                sr[k] += (r0 * r0 + r1 * r1) / 2
            }
            for (k in 0 until bins) {
                val wv = EPS + sv[k]; val wr = EPS + sr[k]
                for (i in 0 until 3) { rv[3 * k + i] /= wv; rr[3 * k + i] /= wr }
            }
            val reg = sqrt(EPS)
            val gain = DoubleArray(rows * bins)
            for (r in 0 until rows) for (k in 0 until bins) {
                val v0 = vocal[(r * 2) * bins + k]; val v1 = vocal[(r * 2 + 1) * bins + k]
                val m = mixture[r * bins + k] / scale
                val r0 = m - v0; val r1 = m - v1
                val pv = (v0 * v0 + v1 * v1) / 2; val pr = (r0 * r0 + r1 * r1) / 2
                val a00 = rr[3 * k]; val a01 = rr[3 * k + 1]; val a11 = rr[3 * k + 2]
                val c00 = reg + pv * rv[3 * k] + pr * a00
                val c01 = pv * rv[3 * k + 1] + pr * a01
                val c11 = reg + pv * rv[3 * k + 2] + pr * a11
                val det = c00 * c11 - c01 * c01
                val i00 = c11 / det; val i01 = -c01 / det; val i11 = c00 / det
                val g00 = a00 * i00 + a01 * i01; val g01 = a00 * i01 + a01 * i11
                val g10 = a01 * i00 + a11 * i01; val g11 = a01 * i01 + a11 * i11
                gain[r * bins + k] = pr * (g00 + g01 + g10 + g11) / 2
            }
            return gain
        }
    }

    internal class LSTMDirection(val ihT: FloatArray, val hh: FloatArray, val bias: FloatArray)

    internal val inputMean: FloatArray
    internal val inputScale: FloatArray
    internal val fc1T: FloatArray
    private val fc1b: FloatArray
    internal val lstm: List<List<LSTMDirection>>
    private val fc2T: FloatArray
    private val fc2b: FloatArray
    internal val fc3T: FloatArray
    private val fc3b: FloatArray
    private val outputScale: FloatArray
    private val outputMean: FloatArray

    init {
        require(weights.size > 12 && String(weights, 0, 4, Charsets.US_ASCII) == "FWUM") { "not an FWUM weights file" }
        val buf = ByteBuffer.wrap(weights).order(ByteOrder.LITTLE_ENDIAN)
        buf.position(4)
        require(buf.int == 1) { "weights version" }
        val count = buf.int
        val arrays = HashMap<String, Pair<List<Int>, FloatArray>>()
        repeat(count) {
            val nameBytes = ByteArray(buf.int).also { buf.get(it) }
            val kind = buf.int
            require(kind == 0 || kind == 1) { "value type $kind" }
            val shape = List(buf.int) { buf.int }
            val n = shape.fold(1) { a, b -> a * b }
            val values = if (kind == 1) FloatArray(n) { half(buf.short.toInt() and 0xFFFF) } else FloatArray(n) { buf.float }
            arrays[String(nameBytes, Charsets.UTF_8)] = shape to values
        }
        require(!buf.hasRemaining()) { "trailing bytes" }
        fun array(name: String, shape: List<Int>): FloatArray {
            val a = arrays[name] ?: error("no $name")
            require(a.first == shape) { "$name has shape ${a.first}" }
            return a.second
        }
        val h = HIDDEN; val g = 4 * LSTM_HIDDEN
        inputMean = array("input_mean", listOf(MAX_BIN))
        inputScale = array("input_scale", listOf(MAX_BIN))
        fc1T = transpose(array("fc1", listOf(h, MAX_BIN)), h, MAX_BIN)
        fc1b = array("fc1_b", listOf(h))
        lstm = (0 until 3).map { layer ->
            listOf("f", "r").map { d ->
                LSTMDirection(transpose(array("lstm_ih_$layer$d", listOf(g, h)), g, h),
                    array("lstm_hh_$layer$d", listOf(g, LSTM_HIDDEN)), array("lstm_b_$layer$d", listOf(g)))
            }
        }
        fc2T = transpose(array("fc2", listOf(h, 2 * h)), h, 2 * h)
        fc2b = array("fc2_b", listOf(h))
        fc3T = transpose(array("fc3", listOf(2 * BINS, h)), 2 * BINS, h)
        fc3b = array("fc3_b", listOf(2 * BINS))
        outputScale = array("output_scale", listOf(BINS))
        outputMean = array("output_mean", listOf(BINS))
    }

    /** For the tests: the singer's magnitude per channel and the residual gain of every frame. */
    class Trace(frames: Int) {
        val vocal = DoubleArray(frames * 2 * BINS)
        val mixture = DoubleArray(frames * BINS)
        val gain = DoubleArray(frames * BINS)
    }

    /**
     * The recording without the singer: mono, at 44.1 kHz, as long as the input once resampled.
     * `wienerFrames` is openunmix's `wiener_win_len` (300); the tests use a shorter one.
     */
    fun removeVocals(samples: FloatArray, sampleRate: Double, wienerFrames: Int = WIENER_FRAMES): FloatArray {
        val x = HighQualityResampler.resample(samples, sampleRate, SAMPLE_RATE)
        if (x.size <= N_FFT / 2) return x // reflect padding needs more than half a window
        return run(x, wienerFrames, null)
    }

    internal fun run(x: FloatArray, wienerFrames: Int, trace: Trace?): FloatArray {
        val workers = max(1, min(Runtime.getRuntime().availableProcessors(), 4))
        val pool = Executors.newFixedThreadPool(workers)
        try {
            val spec = Spectrogram(x)
            val features = vocalFeatures(spec, pool, workers)
            return resynthesize(spec, features, frames(x.size), x.size, wienerFrames, trace, pool, workers)
        } finally {
            pool.shutdown()
        }
    }

    private fun parallel(pool: ExecutorService, workers: Int, count: Int, body: (Int) -> Unit) {
        if (count <= 1 || workers == 1) { for (i in 0 until count) body(i); return }
        val n = min(workers, count)
        (0 until n).map { w -> pool.submit { var i = w; while (i < count) { body(i); i += n } } }.forEach { it.get() }
    }

    /** c (m × n) = a (m × k) · b (k × n), the rows of c shared between the threads. */
    private fun gemm(pool: ExecutorService, workers: Int, m: Int, n: Int, k: Int, a: FloatArray, b: FloatArray, c: FloatArray) {
        val block = max(1, (m + workers - 1) / workers)
        parallel(pool, workers, (m + block - 1) / block) { blk ->
            val r0 = blk * block; val r1 = min(m, r0 + block)
            for (i in r0 until r1) {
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

    /** The STFT, one frame at a time (frames are recomputed rather than stored). */
    internal class Spectrogram(x: FloatArray) {
        val padded: FloatArray
        val fft = FFT(N_FFT)
        val frameCount = frames(x.size)

        init {
            val p = N_FFT / 2
            padded = FloatArray(x.size + 2 * p)
            System.arraycopy(x, 0, padded, p, x.size)
            for (i in 0 until p) {
                padded[p - 1 - i] = x[i + 1]
                padded[p + x.size + i] = x[x.size - 2 - i]
            }
        }

        fun frame(t: Int, re: FloatArray, im: FloatArray) {
            val start = t * HOP
            for (i in 0 until N_FFT) { re[i] = padded[start + i] * window[i]; im[i] = 0f }
            fft.forward(re, im)
        }
    }

    /** tanh(fc1) and the LSTM output: frames × 1024. */
    private fun vocalFeatures(spec: Spectrogram, pool: ExecutorService, workers: Int): FloatArray {
        val t = spec.frameCount; val h = HIDDEN
        val features = FloatArray(t * 2 * h)
        val block = 64
        parallel(pool, workers, (t + block - 1) / block) { b ->
            val t0 = b * block; val t1 = min(t, t0 + block); val rows = t1 - t0
            val re = FloatArray(N_FFT); val im = FloatArray(N_FFT)
            val input = FloatArray(rows * MAX_BIN)
            for (f in t0 until t1) {
                spec.frame(f, re, im)
                val row = (f - t0) * MAX_BIN
                for (k in 0 until MAX_BIN) input[row + k] = (sqrt(re[k] * re[k] + im[k] * im[k]) + inputMean[k]) * inputScale[k]
            }
            val out = FloatArray(rows * h)
            BasicPitchModel.gemm(rows, h, MAX_BIN, input, fc1T, out)
            for (r in 0 until rows) {
                val dst = (t0 + r) * 2 * h
                for (j in 0 until h) features[dst + j] = tanh(out[r * h + j] + fc1b[j])
            }
        }
        var input = FloatArray(t * h)
        for (f in 0 until t) System.arraycopy(features, f * 2 * h, input, f * h, h)
        for (layer in 0 until 3) {
            val output = FloatArray(t * h)
            val layerInput = input
            parallel(pool, workers, 2) { d -> runLSTM(lstm[layer][d], layerInput, t, d == 1, output, d * LSTM_HIDDEN) }
            input = output
        }
        for (f in 0 until t) System.arraycopy(input, f * h, features, f * 2 * h + h, h)
        return features
    }

    private fun runLSTM(w: LSTMDirection, input: FloatArray, t: Int, reverse: Boolean, out: FloatArray, column: Int) {
        val hs = LSTM_HIDDEN; val g = 4 * hs
        val pre = FloatArray(t * g)
        BasicPitchModel.gemm(t, g, HIDDEN, input, w.ihT, pre)
        val h = FloatArray(hs); val c = FloatArray(hs)
        val gates = FloatArray(g)
        for (step in 0 until t) {
            val f = if (reverse) t - 1 - step else step
            for (r in 0 until g) {
                var s = 0f
                val row = r * hs
                for (j in 0 until hs) s += w.hh[row + j] * h[j]
                gates[r] = s + pre[f * g + r] + w.bias[r]
            }
            for (j in 0 until hs) {
                val i = sigmoid(gates[j]); val fg = sigmoid(gates[hs + j])
                val cell = tanh(gates[2 * hs + j]); val o = sigmoid(gates[3 * hs + j])
                c[j] = fg * c[j] + i * cell
                h[j] = o * tanh(c[j])
                out[f * HIDDEN + column + j] = h[j]
            }
        }
    }

    /** Output layers, Wiener gains and inverse STFT, chunk by chunk. */
    private fun resynthesize(spec: Spectrogram, features: FloatArray, t: Int, length: Int, wienerFrames: Int, trace: Trace?,
                             pool: ExecutorService, workers: Int): FloatArray {
        val n = N_FFT; val bins = BINS; val h = HIDDEN
        val total = n + HOP * (t - 1)
        val ola = FloatArray(total)
        val envelope = FloatArray(total)
        var pos = 0
        while (pos < t) {
            val rows = min(wienerFrames, t - pos)
            val first = pos
            val hidden2 = FloatArray(rows * h)
            gemm(pool, workers, rows, h, 2 * h, features.copyOfRange(first * 2 * h, (first + rows) * 2 * h), fc2T, hidden2)
            for (r in 0 until rows) for (j in 0 until h) hidden2[r * h + j] = max(0f, hidden2[r * h + j] + fc2b[j])
            val mask = FloatArray(rows * 2 * bins)
            gemm(pool, workers, rows, 2 * bins, h, hidden2, fc3T, mask)
            val re = FloatArray(rows * bins); val im = FloatArray(rows * bins)
            parallel(pool, workers, rows) { r ->
                val fr = FloatArray(n); val fi = FloatArray(n)
                spec.frame(first + r, fr, fi)
                System.arraycopy(fr, 0, re, r * bins, bins)
                System.arraycopy(fi, 0, im, r * bins, bins)
            }
            val mag = DoubleArray(rows * bins)
            var peak = 0.0
            for (i in 0 until rows * bins) {
                val m = sqrt(re[i] * re[i] + im[i] * im[i]).toDouble()
                mag[i] = m
                peak = max(peak, m)
            }
            val scale = max(1.0, peak / 10)
            val vocal = DoubleArray(rows * 2 * bins)
            for (r in 0 until rows) for (c in 0 until 2) for (k in 0 until bins) {
                val z = mask[r * 2 * bins + c * bins + k] + fc3b[c * bins + k]
                val m = max(0f, z * outputScale[k] + outputMean[k])
                vocal[(r * 2 + c) * bins + k] = m.toDouble() * mag[r * bins + k] / scale
            }
            val gain = residualGain(vocal, mag, scale, rows)
            if (trace != null) {
                for (i in vocal.indices) trace.vocal[first * 2 * bins + i] = vocal[i] * scale
                System.arraycopy(mag, 0, trace.mixture, first * bins, mag.size)
                System.arraycopy(gain, 0, trace.gain, first * bins, gain.size)
            }
            val frames = FloatArray(rows * n)
            parallel(pool, workers, rows) { r ->
                val fr = FloatArray(n); val fi = FloatArray(n)
                for (k in 0 until bins) {
                    val g = gain[r * bins + k].toFloat()
                    fr[k] = re[r * bins + k] * g
                    fi[k] = -im[r * bins + k] * g // conjugate: a forward FFT then gives the inverse
                }
                fi[0] = 0f; fi[bins - 1] = 0f
                for (k in 1 until bins - 1) { fr[n - k] = fr[k]; fi[n - k] = -fi[k] }
                spec.fft.forward(fr, fi)
                for (i in 0 until n) frames[r * n + i] = fr[i] / n * window[i]
            }
            for (r in 0 until rows) {
                val start = (first + r) * HOP
                for (i in 0 until n) {
                    ola[start + i] += frames[r * n + i]
                    envelope[start + i] += window[i] * window[i]
                }
            }
            pos += rows
        }
        val offset = n / 2
        return FloatArray(length) { i ->
            val e = envelope[offset + i]
            ola[offset + i] / (if (e > 1e-11f) e else 1f)
        }
    }
}
