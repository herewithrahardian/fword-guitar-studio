package app.fword.android

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaRecorder
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fword.core.PitchTracker
import app.fword.core.PitchSpeller
import java.io.IOException
import java.nio.ByteOrder
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.sqrt

/** Growable mono sample buffer shared between the recording thread and the UI. */
class SampleBuffer {
    private var data = FloatArray(44_100 * 10)
    private var size = 0
    @Synchronized fun append(src: FloatArray, n: Int) {
        if (size + n > data.size) data = data.copyOf(maxOf(data.size * 2, size + n))
        System.arraycopy(src, 0, data, size, n); size += n
    }
    @Synchronized fun count() = size
    @Synchronized fun tail(n: Int): FloatArray { val k = minOf(n, size); return data.copyOfRange(size - k, size) }
    @Synchronized fun all(): FloatArray = data.copyOf(size)
    @Synchronized fun clear() { size = 0 }
}

/** Records the microphone (mono, 44.1 kHz) and shows the level and the pitch being heard. */
class AudioRecorder {
    val sampleRate = 44_100
    val maxSeconds = 180
    private val buffer = SampleBuffer()
    private var record: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var running = false
    private val main = Handler(Looper.getMainLooper())
    private val tracker = PitchTracker()

    var isRecording by mutableStateOf(false); private set
    var seconds by mutableDoubleStateOf(0.0); private set
    var level by mutableDoubleStateOf(0.0); private set
    var livePitch by mutableStateOf<String?>(null); private set
    var error by mutableStateOf<String?>(null); private set
    val hasRecording: Boolean get() = !isRecording && buffer.count() > sampleRate / 2

    @SuppressLint("MissingPermission") // The caller asks for RECORD_AUDIO first.
    fun start() {
        if (isRecording) return
        error = null
        buffer.clear()
        val min = AudioRecord.getMinBufferSize(sampleRate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT)
        // Raw input when the device offers it (no gain control or noise suppression, best for pitch);
        // otherwise the voice-recognition source (usually also unprocessed), then the plain microphone.
        val sources = listOf(MediaRecorder.AudioSource.UNPROCESSED, MediaRecorder.AudioSource.VOICE_RECOGNITION, MediaRecorder.AudioSource.MIC)
        var r: AudioRecord? = null
        for (source in sources) {
            val candidate = try {
                AudioRecord(source, sampleRate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_FLOAT, maxOf(min, 8192 * 4))
            } catch (e: Exception) { null }
            if (candidate?.state == AudioRecord.STATE_INITIALIZED) { r = candidate; break }
            candidate?.release()
        }
        if (r == null || r.state != AudioRecord.STATE_INITIALIZED) {
            r?.release()
            error = "The microphone could not be opened."
            return
        }
        record = r
        running = true
        isRecording = true
        seconds = 0.0
        r.startRecording()
        thread = Thread({
            val chunk = FloatArray(2048)
            var sinceUpdate = 0
            while (running) {
                val n = r.read(chunk, 0, chunk.size, AudioRecord.READ_BLOCKING)
                if (n < 0) { main.post { error = "The microphone stopped delivering audio (code $n)."; stop() }; break }
                if (n == 0) continue
                buffer.append(chunk, n)
                sinceUpdate += n
                if (sinceUpdate >= sampleRate / 10) {
                    sinceUpdate = 0
                    var e = 0.0
                    for (i in 0 until n) e += chunk[i] * chunk[i]
                    val db = 20 * log10(max(sqrt(e / n), 1e-6))
                    val frame = tracker.estimateLatest(buffer.tail(sampleRate / 6), sampleRate.toDouble())
                    val pitch = frame?.midi?.takeIf { frame.confidence > 0.6 }?.let { PitchSpeller.nameMidi(Math.round(it).toInt()) }
                    val secs = buffer.count().toDouble() / sampleRate
                    main.post { level = ((db + 60) / 60).coerceIn(0.0, 1.0); livePitch = pitch; seconds = secs }
                    if (secs >= maxSeconds) { main.post { stop() } ; break }
                }
            }
        }, "fword-record").apply { start() }
    }

    fun stop() {
        if (!isRecording) return
        running = false
        thread?.join(1000); thread = null
        record?.let { runCatching { it.stop() }; it.release() }
        record = null
        isRecording = false
        level = 0.0; livePitch = null
        seconds = buffer.count().toDouble() / sampleRate
    }

    fun samples(): FloatArray = buffer.all()
}

/** Decodes an audio file (MP3, M4A/AAC, WAV, OGG, FLAC… whatever the device supports) to mono float samples. */
object AudioFileDecoder {
    class Decoded(val samples: FloatArray, val sampleRate: Double)
    const val MAX_SECONDS = 600

    fun decode(context: Context, uri: Uri): Decoded {
        val ex = MediaExtractor()
        try {
            ex.setDataSource(context, uri, null)
            val track = (0 until ex.trackCount).firstOrNull { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                ?: throw IOException("This file could not be read as audio.")
            ex.selectTrack(track)
            val format = ex.getTrackFormat(track)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            var rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var channels = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            val codec = MediaCodec.createDecoderByType(mime)
            codec.configure(format, null, null, 0)
            codec.start()
            val out = SampleBuffer()
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var pcmFloat = false
            var limit = rate.toLong() * MAX_SECONDS
            try {
                while (true) {
                    if (!inputDone) {
                        val i = codec.dequeueInputBuffer(10_000)
                        if (i >= 0) {
                            val n = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                            if (n < 0) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                            else { codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0); ex.advance() }
                        }
                    }
                    val o = codec.dequeueOutputBuffer(info, 10_000)
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val f = codec.outputFormat
                        rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE); channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        pcmFloat = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                        limit = rate.toLong() * MAX_SECONDS
                    } else if (o >= 0) {
                        val b = codec.getOutputBuffer(o)!!.order(ByteOrder.LITTLE_ENDIAN)
                        b.position(info.offset); b.limit(info.offset + info.size)
                        val frames = info.size / ((if (pcmFloat) 4 else 2) * channels)
                        val mono = FloatArray(frames)
                        for (f in 0 until frames) {
                            var s = 0f
                            for (ch in 0 until channels) s += if (pcmFloat) b.float else b.short / 32768f
                            mono[f] = s / channels
                        }
                        out.append(mono, frames)
                        codec.releaseOutputBuffer(o, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0 || out.count() >= limit) break
                    }
                }
            } finally { codec.stop(); codec.release() }
            val samples = out.all()
            if (samples.size < rate / 4) throw IOException("This file could not be read as audio.")
            return Decoded(if (samples.size > limit) samples.copyOf(limit.toInt()) else samples, rate.toDouble())
        } catch (e: IOException) { throw e
        } catch (e: Exception) { throw IOException("This file could not be read as audio (${e.message}).")
        } finally { ex.release() }
    }
}
