// Port of FWordCore Transcription/ (PitchTracker, NoteSegmenter, MelodyTranscriber).
package app.fword.core

import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

private fun log2(x: Double) = ln(x) / ln(2.0)

/** A detected note in seconds, before it is fitted to a tempo grid. */
@Serializable
data class RawNote(
    val pitch: Int,
    val onset: Double,
    val offset: Double,
    val confidence: Double = 1.0,
    val velocity: Double = 0.7,
    val technique: Technique = Technique.NORMAL,
) {
    val duration: Double get() = offset - onset
}

/** One analysis frame of a recording. */
data class PitchFrame(val time: Double, val frequency: Double?, val confidence: Double, val rms: Double) {
    val midi: Double? get() = frequency?.let { 69 + 12 * log2(it / 440) }
    val levelDB: Double get() = 20 * log10(max(rms, 1e-9))
}

/** Monophonic pitch tracker based on YIN (de Cheveigné & Kawahara, 2002). */
class PitchTracker {
    var minFrequency = 60.0
    var maxFrequency = 1_500.0
    var threshold = 0.15
    var unvoicedAbove = 0.45
    var windowSize = 512
    var hop = 64
    var silenceRMS = 0.0005

    val frameDuration: Double get() = hop / ANALYSIS_RATE

    companion object {
        const val ANALYSIS_RATE = 11_025.0

        fun resample(samples: FloatArray, from: Double, to: Double): FloatArray {
            if (from <= 0 || to <= 0 || abs(from - to) <= 0.5 || samples.isEmpty()) return samples
            var x = samples
            if (to < from) {
                x = samples.copyOf()
                val f1 = Biquad(Biquad.Kind.Lowpass, to * 0.42, 0.707, from)
                val f2 = Biquad(Biquad.Kind.Lowpass, to * 0.42, 0.707, from)
                for (i in x.indices) x[i] = f2.process(f1.process(x[i].toDouble())).toFloat()
            }
            val ratio = from / to
            val n = (x.size / ratio).toInt()
            if (n <= 0) return FloatArray(0)
            val out = FloatArray(n)
            for (i in 0 until n) {
                val pos = i * ratio
                val j = pos.toInt()
                val frac = (pos - j).toFloat()
                val a = x[j]
                val b = if (j + 1 < x.size) x[j + 1] else a
                out[i] = a + (b - a) * frac
            }
            return out
        }
    }

    private val lags: Pair<Int, Int>
        get() = Pair(max(2, (ANALYSIS_RATE / maxFrequency).toInt()), ceil(ANALYSIS_RATE / minFrequency).toInt())

    fun analyze(samples: FloatArray, sampleRate: Double): List<PitchFrame> =
        analyzeAtAnalysisRate(resample(samples, sampleRate, ANALYSIS_RATE), 0.0)

    /** Pitch of the last window of a short buffer (live display while recording). */
    fun estimateLatest(samples: FloatArray, sampleRate: Double): PitchFrame? {
        val x = resample(samples, sampleRate, ANALYSIS_RATE)
        val (minLag, maxLag) = lags
        if (x.size < windowSize + maxLag + 1) return null
        val d = DoubleArray(maxLag + 2)
        val cmnd = DoubleArray(maxLag + 2)
        return estimate(x, x.size - windowSize - maxLag - 1, minLag, maxLag, d, cmnd)
    }

    fun analyzeAtAnalysisRate(x: FloatArray, timeOffset: Double): List<PitchFrame> {
        val (minLag, maxLag) = lags
        if (x.size < windowSize + maxLag + 1) return emptyList()
        val frames = ArrayList<PitchFrame>((x.size - windowSize - maxLag) / hop + 1)
        val d = DoubleArray(maxLag + 2)
        val cmnd = DoubleArray(maxLag + 2)
        var start = 0
        while (start + windowSize + maxLag + 1 <= x.size) {
            val f = estimate(x, start, minLag, maxLag, d, cmnd)
            frames += f.copy(time = f.time + timeOffset)
            start += hop
        }
        return frames
    }

    private fun estimate(x: FloatArray, start: Int, minLag: Int, maxLag: Int, d: DoubleArray, cmnd: DoubleArray): PitchFrame {
        val w = windowSize
        val time = (start + w / 2.0) / ANALYSIS_RATE
        var energy = 0.0
        for (j in 0 until w) { val v = x[start + j].toDouble(); energy += v * v }
        val rms = sqrt(energy / w)
        if (rms < silenceRMS) return PitchFrame(time, null, 0.0, rms)

        d[0] = 0.0
        for (tau in 1..maxLag) {
            var sum = 0.0
            for (j in 0 until w) {
                val diff = x[start + j].toDouble() - x[start + j + tau].toDouble()
                sum += diff * diff
            }
            d[tau] = sum
        }
        var running = 0.0
        cmnd[0] = 1.0
        for (tau in 1..maxLag) {
            running += d[tau]
            cmnd[tau] = if (running > 0) d[tau] * tau / running else 1.0
        }
        var best = -1
        var tau = minLag
        while (tau <= maxLag) {
            if (cmnd[tau] < threshold) {
                while (tau + 1 <= maxLag && cmnd[tau + 1] < cmnd[tau]) tau++
                best = tau
                break
            }
            tau++
        }
        if (best < 0) {
            best = minLag
            for (t in minLag..maxLag) if (cmnd[t] < cmnd[best]) best = t
        }
        val aperiodicity = cmnd[best]
        val confidence = (1 - aperiodicity).coerceIn(0.0, 1.0)
        if (aperiodicity > unvoicedAbove) return PitchFrame(time, null, confidence, rms)
        var period = best.toDouble()
        if (best > 1 && best < maxLag) {
            val a = cmnd[best - 1]; val b = cmnd[best]; val c = cmnd[best + 1]
            val denom = a - 2 * b + c
            if (abs(denom) > 1e-12) period += 0.5 * (a - c) / denom
        }
        val f0 = ANALYSIS_RATE / period
        if (f0 < minFrequency * 0.97 || f0 > maxFrequency * 1.03) return PitchFrame(time, null, confidence, rms)
        return PitchFrame(time, f0, confidence, rms)
    }
}

/** Turns pitch frames into discrete notes (gate, octave repair, attacks, legato, vibrato). */
class NoteSegmenter(val source: AudioSourceKind) {
    var minConfidence = if (source == AudioSourceKind.GUITAR) 0.6 else 0.5
    var minNoteDuration = 0.07
    var gateRangeDB = 34.0
    var attackRiseDB = 4.5
    var pitchChangeHold = 0.035
    var maxGap = 0.03

    private class Current(val start: Int, val values: MutableList<Double>, var peakDB: Double, val conf: MutableList<Double>, val legato: Boolean, val glide: Boolean)

    fun segment(frames: List<PitchFrame>): List<RawNote> {
        if (frames.size <= 4) return emptyList()
        val dt = if (frames.size > 1) frames[1].time - frames[0].time else 0.0058
        val db = frames.map { it.levelDB }
        val peak = db.maxOrNull() ?: -120.0
        val gate = max(peak - gateRangeDB, -60.0)

        var midi: List<Double?> = frames.mapIndexed { i, f ->
            val m = f.midi
            if (m != null && f.confidence >= minConfidence && db[i] >= gate) m else null
        }
        midi = repairOctaves(midi, 6)
        val smoothed = medianFilter(midi, 2)

        val lookback = max(2, Math.round(0.025 / dt).toInt())
        val attack = BooleanArray(frames.size)
        for (i in lookback until frames.size) {
            if (db[i] <= gate + 6) continue
            var prevMin = db[i]
            for (k in i - lookback until i) prevMin = min(prevMin, db[k])
            if (db[i] - prevMin >= attackRiseDB) attack[i] = true
        }
        var lastAttack = -1000
        val refractory = Math.round(0.06 / dt).toInt()
        for (i in attack.indices) if (attack[i]) {
            if (i - lastAttack < refractory) attack[i] = false else lastAttack = i
        }

        val notes = mutableListOf<RawNote>()
        var current: Current? = null
        var gap = 0
        var pendingStart = -1
        var pendingCount = 0
        val gapFrames = max(1, Math.round(maxGap / dt).toInt())
        val holdFrames = max(2, Math.round(pitchChangeHold / dt).toInt())

        fun close(end: Int) {
            val c = current ?: return
            makeNote(c.values, c.conf, frames[c.start].time - dt / 2, frames[min(end, frames.size - 1)].time + dt / 2,
                c.peakDB, gate, peak, c.legato, c.glide)?.let { notes += it }
            current = null
        }

        for (i in frames.indices) {
            val m = smoothed[i]
            if (m == null) {
                if (current != null) {
                    gap++
                    if (gap > gapFrames) { close(i - gap); gap = 0; pendingCount = 0 }
                }
                continue
            }
            val isAttack = attack[i] || (i > 0 && attack[i - 1])
            val cur = current
            if (cur == null) {
                current = Current(i, mutableListOf(m), db[i], mutableListOf(frames[i].confidence), false, false)
                gap = 0; pendingCount = 0
                continue
            }
            if (isAttack && i - cur.start > holdFrames) {
                close(i - 1)
                current = Current(i, mutableListOf(m), db[i], mutableListOf(frames[i].confidence), false, false)
                gap = 0; pendingCount = 0
                continue
            }
            gap = 0
            val centre = median(cur.values.takeLast(24))
            if (abs(m - centre) >= 0.65) {
                if (pendingCount == 0) pendingStart = i
                pendingCount++
                if (pendingCount >= holdFrames) {
                    val target = smoothed[i] ?: m
                    val glideFrames = (pendingStart until i).count { j ->
                        val v = smoothed[j]
                        v != null && abs(v - centre) > 0.65 && abs(v - target) > 0.65
                    }
                    close(pendingStart - 1)
                    val values = (pendingStart..i).mapNotNull { smoothed[it] }.toMutableList()
                    var pk = db[i]
                    for (k in pendingStart..i) pk = max(pk, db[k])
                    current = Current(pendingStart, values, pk, (pendingStart..i).map { frames[it].confidence }.toMutableList(), true, glideFrames >= 2)
                    pendingCount = 0
                }
            } else {
                pendingCount = 0
                cur.values += m
                cur.conf += frames[i].confidence
                cur.peakDB = max(cur.peakDB, db[i])
            }
            if (pendingCount > 0) current?.let { it.peakDB = max(it.peakDB, db[i]) }
        }
        close(frames.size - 1)
        return clean(notes)
    }

    private fun makeNote(values: List<Double>, conf: List<Double>, startTime: Double, endTime: Double, peakDB: Double,
                         gate: Double, topDB: Double, legato: Boolean, glide: Boolean): RawNote? {
        if (endTime - startTime < minNoteDuration * 0.5 || values.isEmpty()) return null
        val body = if (values.size > 6) values.drop(values.size * 15 / 100) else values
        val centre = median(body)
        val pitch = Math.round(centre).toInt()
        val velocity = (0.35 + 0.65 * (peakDB - gate) / max(1.0, topDB - gate)).coerceIn(0.15, 1.0)
        var technique = Technique.NORMAL
        val dur = endTime - startTime
        val meanDev = body.sumOf { abs(it - centre) } / max(1, body.size)
        if (legato) {
            technique = if (glide) Technique.SLIDE else Technique.HAMMER_ON
        } else if (dur > 0.25 && meanDev > 0.15 && meanDev < 0.9 && crossings(body, centre) >= 4) {
            technique = Technique.VIBRATO
        }
        val confidence = conf.sum() / max(1, conf.size)
        return RawNote(pitch, startTime, endTime, confidence, velocity, technique)
    }

    private fun clean(input: List<RawNote>): List<RawNote> {
        val out = mutableListOf<RawNote>()
        // Onset of a new pluck whose first frames were too unsteady to keep as a note.
        var reattack: Double? = null
        for (n in input) {
            val last = out.lastOrNull()
            if (n.duration < minNoteDuration) {
                // A pluck that cut the note before it, but whose pitch wobbled at first (the new
                // attack over the old vibration often reads an octave off for a few frames):
                // the note that follows within a moment is this pluck, not a legato change.
                if (!n.technique.isLegatoFromPrevious && last != null && n.onset - last.offset < maxGap) reattack = n.onset
                if (last != null && last.pitch == n.pitch && n.onset - last.offset < maxGap) out[out.size - 1] = last.copy(offset = n.offset)
                continue
            }
            val r = reattack
            if (r != null && (n.technique == Technique.HAMMER_ON || n.technique == Technique.SLIDE) && n.onset - r < 0.12) {
                reattack = null
                out.lastOrNull()?.let { if (it.offset > r) out[out.size - 1] = it.copy(offset = r) }
                out += n.copy(onset = r, technique = Technique.NORMAL)
                continue
            }
            reattack = null
            if (last != null && last.pitch == n.pitch && (n.technique == Technique.HAMMER_ON || n.technique == Technique.SLIDE)) {
                out[out.size - 1] = last.copy(offset = n.offset)
                continue
            }
            var t = n.technique
            if (t == Technique.HAMMER_ON && last != null && n.pitch < last.pitch) t = Technique.PULL_OFF
            if ((t == Technique.HAMMER_ON || t == Technique.PULL_OFF) && last != null && abs(n.pitch - last.pitch) > 4) t = Technique.SLIDE
            if (t.isLegatoFromPrevious && out.isEmpty()) t = Technique.NORMAL
            out += n.copy(technique = t)
        }
        return if (source != AudioSourceKind.GUITAR) out.map { it.copy(technique = Technique.NORMAL) } else out
    }

    companion object {
        fun median(values: List<Double>): Double {
            if (values.isEmpty()) return 0.0
            val s = values.sorted()
            val n = s.size
            return if (n % 2 == 1) s[n / 2] else (s[n / 2 - 1] + s[n / 2]) / 2
        }

        fun medianFilter(x: List<Double?>, radius: Int): List<Double?> = x.indices.map { i ->
            if (x[i] == null) null else median((max(0, i - radius)..min(x.size - 1, i + radius)).mapNotNull { x[it] })
        }

        fun repairOctaves(x: List<Double?>, radius: Int): List<Double?> {
            val out = x.toMutableList()
            for (i in x.indices) {
                val v = x[i] ?: continue
                val neighbours = (max(0, i - radius)..min(x.size - 1, i + radius)).filter { it != i }.mapNotNull { x[it] }
                if (neighbours.size < 3) continue
                val m = median(neighbours)
                for (k in listOf(-24.0, -12.0, 12.0, 24.0)) if (abs(v + k - m) < 1.0 && abs(v - m) > 6) out[i] = v + k
            }
            return out
        }

        fun crossings(values: List<Double>, centre: Double): Int {
            var count = 0
            var lastSign = 0
            for (v in values) {
                val d = v - centre
                if (abs(d) <= 0.1) continue
                val s = if (d > 0) 1 else -1
                if (lastSign != 0 && s != lastSign) count++
                lastSign = s
            }
            return count
        }
    }
}

data class TranscriptionOptions(
    val title: String = "Transcription",
    val source: AudioSourceKind = AudioSourceKind.GUITAR,
    val tempo: Int? = null,
    val timeSignature: TimeSignature = TimeSignature.FOUR_FOUR,
    val gridOrigin: Double? = null,
    val guitarType: GuitarType = GuitarType.CLEAN_ELECTRIC,
    val tuning: Tuning = Tuning.STANDARD,
    val capo: Int = 0,
    val fitToGuitarRange: Boolean = true,
)

data class TranscriptionResult(
    val composition: Composition,
    val rawNotes: List<RawNote>,
    val estimatedTempo: Int,
    val tempoWasEstimated: Boolean,
    val estimatedKey: MusicKey,
    val octaveShift: Int,
    val warnings: List<String>,
)

sealed class TranscriptionError(message: String) : Exception(message) {
    object NoNotes : TranscriptionError("No clear melody was found. Record closer to the microphone, in a quiet room, one note at a time.")
    object UnsupportedSource : TranscriptionError("This kind of recording cannot be transcribed here.")
    class InvalidOptions(why: String) : TranscriptionError(why)
}

/** Audio → editable melody: pitch tracking, segmentation, tempo/key estimation, quantization, fretboard mapping. */
/** How notes are found in a recording. */
enum class NoteDetector {
    /** Spotify's basic-pitch network on the device (BasicPitchModel). The default. */
    BASIC_PITCH,
    /** The earlier signal-processing detector (YIN pitch tracking), kept for comparison and as a fallback. */
    CLASSIC,
}

object MelodyTranscriber {
    fun transcribe(samples: FloatArray, sampleRate: Double, options: TranscriptionOptions, detector: NoteDetector = NoteDetector.BASIC_PITCH): TranscriptionResult {
        return compose(detectNotes(samples, sampleRate, options.source, detector), options, onDevice = true)
    }

    fun detectNotes(samples: FloatArray, sampleRate: Double, source: AudioSourceKind, detector: NoteDetector = NoteDetector.BASIC_PITCH): List<RawNote> {
        if (detector == NoteDetector.BASIC_PITCH) {
            val analysis = runCatching { BasicPitchTranscription.analyze(samples, sampleRate, source) }.getOrNull()
            if (analysis != null) return BasicPitchTranscription.rawNotes(analysis.line)
        }
        return classicNotes(samples, sampleRate, source)
    }

    /** The earlier detector: YIN pitch tracking (or the full-band salience tracker) + NoteSegmenter. */
    fun classicNotes(samples: FloatArray, sampleRate: Double, source: AudioSourceKind): List<RawNote> {
        // A full band: follow the lead line in the guitar register (LeadMelodyExtractor).
        if (source == AudioSourceKind.FULL_SONG) return NoteSegmenter(source).segment(LeadMelodyExtractor().analyze(normalized(samples), sampleRate))
        val tracker = PitchTracker()
        if (source == AudioSourceKind.VOICE) { tracker.maxFrequency = 1_800.0; tracker.minFrequency = 65.0 }
        return NoteSegmenter(source).segment(tracker.analyze(normalized(samples), sampleRate))
    }

    private class Ev(val start: Int, var end: Int, val raw: RawNote)

    fun compose(input: List<RawNote>, options: TranscriptionOptions, onDevice: Boolean = true): TranscriptionResult {
        if (!options.tuning.isValid) throw TranscriptionError.InvalidOptions("The tuning is not valid.")
        if (options.capo !in 0..12) throw TranscriptionError.InvalidOptions("Capo must be 0–12.")
        if (!options.timeSignature.isValid) throw TranscriptionError.InvalidOptions("Unsupported time signature.")
        options.tempo?.let { if (it !in GenerationRequest.tempoRange) throw TranscriptionError.InvalidOptions("Tempo must be 40–220 BPM.") }
        var raw = input.filter { it.offset > it.onset && it.pitch in 0..127 }.sortedBy { it.onset }
        options.gridOrigin?.let { o -> raw = raw.filter { it.offset > o + 0.03 } }
        if (raw.isEmpty()) throw TranscriptionError.NoNotes
        val warnings = mutableListOf<String>()

        val tempoWasEstimated = options.tempo == null
        val bpm = options.tempo ?: TempoEstimator.estimate(raw)
        val secondsPerTick = 60.0 / bpm / Ticks.PER_QUARTER
        val origin = options.gridOrigin ?: raw[0].onset
        val grid = Ticks.SIXTEENTH

        var events = mutableListOf<Ev>()
        for (n in raw) {
            val s = Math.round((max(n.onset, origin) - origin) / secondsPerTick / grid).toInt() * grid
            var e = Math.round((n.offset - origin) / secondsPerTick / grid).toInt() * grid
            if (e <= s) e = s + grid
            val last = events.lastOrNull()
            if (last != null) {
                if (s <= last.start) {
                    if (n.confidence * n.duration > last.raw.confidence * last.raw.duration) {
                        events[events.size - 1] = Ev(last.start, max(e, last.start + grid), n)
                    }
                    continue
                }
                if (s < last.end) last.end = s
                val maxFill = if (options.source == AudioSourceKind.GUITAR) Ticks.EIGHTH else Ticks.SIXTEENTH
                if (s > last.end && s - last.end <= maxFill) last.end = s
            }
            events += Ev(s, e, n)
        }

        val measure = options.timeSignature.measureTicks
        val maxTicks = GenerationRequest.barRange.last * measure
        val lastEv = events.lastOrNull()
        if (lastEv != null && lastEv.end > maxTicks) {
            val dropped = events.count { it.start >= maxTicks }
            events = events.filter { it.start < maxTicks }.toMutableList()
            events.lastOrNull()?.let { it.end = min(it.end, maxTicks) }
            warnings += "Only the first ${GenerationRequest.barRange.last} bars were kept ($dropped later notes left out)."
        }
        if (events.isEmpty()) throw TranscriptionError.NoNotes
        val barCount = max(1, ceil(events.last().end.toDouble() / measure).toInt())

        val probe = FretboardMapper(options.tuning, options.capo, options.guitarType.fretCount, Difficulty.PROFESSIONAL)
        var shift = 0
        if (options.fitToGuitarRange || options.source != AudioSourceKind.GUITAR) {
            shift = bestOctaveShift(events.map { it.raw.pitch }, probe.playableRange, if (options.source == AudioSourceKind.VOICE) 64 else null)
        }
        if (shift != 0) {
            warnings += if (shift > 0) "Moved up $shift octave${if (shift == 1) "" else "s"} to fit the guitar."
            else "Moved down ${-shift} octave${if (shift == -1) "" else "s"} to fit the guitar."
        }
        var folded = 0
        val notes = events.map { ev ->
            var p = ev.raw.pitch + 12 * shift
            if (!probe.isPlayable(p)) { p = probe.foldIntoRange(p); folded++ }
            val velocity = (Math.round(ev.raw.velocity * 110).toInt() + 10).coerceIn(30, 127)
            val technique = if (ev.raw.technique == Technique.BEND) Technique.NORMAL else ev.raw.technique
            NoteEvent(pitch = p, start = ev.start, duration = ev.end - ev.start, velocity = velocity, technique = technique)
        }.toMutableList()
        if (folded > 0) warnings += "$folded note${if (folded == 1) "" else "s"} outside the guitar's range moved by an octave."
        for (i in notes.indices) if (notes[i].technique.isLegatoFromPrevious) {
            if (i == 0 || notes[i - 1].end != notes[i].start || notes[i - 1].pitch == notes[i].pitch) notes[i] = notes[i].copy(technique = Technique.NORMAL)
        }

        val key = KeyEstimator.estimate(notes)
        val mapper = FretboardMapper(options.tuning, options.capo, min(options.guitarType.fretCount, Difficulty.PROFESSIONAL.maxFret + 3), Difficulty.PROFESSIONAL)
        val mapped = mapper.map(notes, secondsPerTick)
        warnings += mapped.warnings.map { it.message }.toSet().sorted().take(3)

        val detail = if (onDevice) "Transcribed on this device" else "Transcribed by the F WORD server"
        val composition = Composition(
            title = options.title.trim().ifEmpty { "Transcription" },
            genre = Genre.POP, mood = Mood.EMOTIONAL, style = MelodyStyle.MAIN_MELODY, key = key,
            scale = if (key.mode == KeyMode.MAJOR) ScaleType.MAJOR else ScaleType.MINOR, tempo = bpm,
            timeSignature = options.timeSignature, barCount = barCount, difficulty = Difficulty.PROFESSIONAL,
            guitarType = options.guitarType, tuning = options.tuning, capo = options.capo, sections = emptyList(),
            notes = mapped.notes, source = GenerationSource.Transcription(onDevice, options.source), sourceDetail = detail,
        )
        val report = CompositionValidator().validate(composition)
        if (!report.isValid) throw ValidationFailure(report.errors)
        if (tempoWasEstimated) warnings.add(0, "Tempo estimated at $bpm BPM. If the rhythm looks wrong, enter the tempo and transcribe again.")
        return TranscriptionResult(composition, raw, bpm, tempoWasEstimated, key, shift, warnings)
    }

    fun normalized(x: FloatArray): FloatArray {
        var peak = 0f
        for (v in x) peak = max(peak, abs(v))
        if (peak <= 1e-6f) return x
        val g = 0.89f / peak
        return FloatArray(x.size) { x[it] * g }
    }

    fun bestOctaveShift(pitches: List<Int>, range: IntRange, preferMedian: Int?): Int {
        if (pitches.isEmpty()) return 0
        val median = pitches.sorted()[pitches.size / 2]
        var best = 0
        var bestScore = Double.NEGATIVE_INFINITY
        for (k in -3..3) {
            val inside = pitches.count { (it + 12 * k) in range }
            var score = inside * 10.0
            if (preferMedian != null) score -= abs((median + 12 * k - preferMedian).toDouble()) / 12 * 4
            else score -= abs(k) * pitches.size * 10.0 / 3
            if (score > bestScore) { bestScore = score; best = k }
        }
        return best
    }
}

/** Tempo from note onsets (autocorrelation + 16th-grid coherence refinement). */
object TempoEstimator {
    fun estimate(notes: List<RawNote>): Int {
        val onsets = notes.map { it.onset }
        if (onsets.size < 3 || onsets.last() - onsets.first() <= 0.5) return 100
        val first = onsets.first()
        val res = 0.005
        val length = ((onsets.last() - first) / res).toInt() + 200
        val train = DoubleArray(length)
        val sigma = 0.012 / res
        for ((n, o) in notes.zip(onsets)) {
            val c = (o - first) / res
            val w = 0.5 + n.velocity
            for (k in max(0, (c - 4 * sigma).toInt())..min(length - 1, (c + 4 * sigma).toInt())) {
                val d = (k - c) / sigma
                train[k] += w * exp(-0.5 * d * d)
            }
        }
        fun ac(lagSeconds: Double): Double {
            val lag = Math.round(lagSeconds / res).toInt()
            if (lag <= 0 || lag >= length) return 0.0
            var s = 0.0
            for (i in 0 until length - lag) s += train[i] * train[i + lag]
            return s
        }
        var bestBPM = 100.0
        var bestScore = Double.NEGATIVE_INFINITY
        var bpm = 60.0
        while (bpm <= 200) {
            val p = 60 / bpm
            val score = ac(p) + 0.6 * ac(2 * p) + 0.35 * ac(4 * p) + 0.25 * ac(p / 2)
            val prior = exp(-0.5 * (log2(bpm / 110) / 0.55).pow(2))
            val total = score * (0.55 + 0.45 * prior)
            if (total > bestScore) { bestScore = total; bestBPM = bpm }
            bpm += 1
        }
        fun coherence(b: Double): Double {
            val step = 60.0 / b / 4
            var re = 0.0; var im = 0.0; var total = 0.0
            for ((n, o) in notes.zip(onsets)) {
                val w = 0.5 + n.velocity
                val phase = 2 * Math.PI * (o - first) / step
                re += w * cos(phase); im += w * sin(phase); total += w
            }
            return sqrt(re * re + im * im) / max(total, 1e-9)
        }
        fun refine(centre: Double): Pair<Double, Double> {
            var refined = centre
            var bestC = coherence(centre)
            var b = centre * 0.96
            while (b <= centre * 1.04) {
                val c = coherence(b) - 0.15 * abs(b - centre) / centre
                if (c > bestC) { bestC = c; refined = b }
                b += 0.1
            }
            return Pair(refined, coherence(refined))
        }
        var choice = refine(bestBPM)
        var choiceScore = Double.NEGATIVE_INFINITY
        for (factor in listOf(0.5, 1.0, 2.0)) {
            val centre = bestBPM * factor
            if (centre < 50 || centre > 200) continue
            val r = refine(centre)
            val score = r.second - 0.18 * abs(log2(r.first / 105))
            if (score > choiceScore) { choiceScore = score; choice = r }
        }
        return Math.round(choice.first).toInt().coerceIn(GenerationRequest.tempoRange.first, GenerationRequest.tempoRange.last)
    }
}

/** Key from note durations with the Krumhansl–Kessler key profiles. */
object KeyEstimator {
    private val majorProfile = doubleArrayOf(6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88)
    private val minorProfile = doubleArrayOf(6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17)

    fun estimate(notes: List<NoteEvent>): MusicKey {
        val h = DoubleArray(12)
        for (n in notes) h[mod12(n.pitch)] += n.duration.toDouble()
        notes.lastOrNull()?.let { h[mod12(it.pitch)] += it.duration.toDouble() }
        if (h.none { it > 0 }) return MusicKey(0, KeyMode.MAJOR)
        var best = MusicKey(0, KeyMode.MAJOR)
        var bestR = Double.NEGATIVE_INFINITY
        for (tonic in 0 until 12) {
            for ((mode, profile) in listOf(KeyMode.MAJOR to majorProfile, KeyMode.MINOR to minorProfile)) {
                val rotated = DoubleArray(12) { profile[mod12(it - tonic)] }
                val r = correlation(h, rotated)
                if (r > bestR) { bestR = r; best = MusicKey(tonic, mode) }
            }
        }
        return best
    }

    fun correlation(a: DoubleArray, b: DoubleArray): Double {
        val ma = a.sum() / 12; val mb = b.sum() / 12
        var num = 0.0; var da = 0.0; var db = 0.0
        for (i in 0 until 12) { num += (a[i] - ma) * (b[i] - mb); da += (a[i] - ma) * (a[i] - ma); db += (b[i] - mb) * (b[i] - mb) }
        return if (da > 0 && db > 0) num / sqrt(da * db) else 0.0
    }
}
