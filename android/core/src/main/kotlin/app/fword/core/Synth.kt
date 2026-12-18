// Port of FWordCore Audio/ (Filters, PlaybackSchedule, GuitarSynth) and Export/WAVExporter.swift.
package app.fword.core

import java.io.ByteArrayOutputStream
import java.util.concurrent.locks.ReentrantLock
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** RBJ biquad filter (Direct Form I). */
class Biquad {
    private var b0 = 1.0; private var b1 = 0.0; private var b2 = 0.0; private var a1 = 0.0; private var a2 = 0.0
    private var x1 = 0.0; private var x2 = 0.0; private var y1 = 0.0; private var y2 = 0.0

    sealed class Kind {
        object Lowpass : Kind(); object Highpass : Kind(); object Bandpass : Kind(); data class Peak(val gainDB: Double) : Kind()
        /** First-order (6 dB/octave) sections; q is not used. */
        object Lowpass1 : Kind(); object Highpass1 : Kind()
    }

    constructor()
    constructor(kind: Kind, frequency: Double, q: Double, sampleRate: Double) {
        val w0 = 2 * PI * min(frequency, sampleRate * 0.45) / sampleRate
        val cosw = cos(w0); val sinw = sin(w0)
        val alpha = sinw / (2 * q)
        var nb0: Double; var nb1: Double; var nb2: Double; var a0: Double; var na1: Double; var na2: Double
        when (kind) {
            Kind.Lowpass -> { nb0 = (1 - cosw) / 2; nb1 = 1 - cosw; nb2 = (1 - cosw) / 2; a0 = 1 + alpha; na1 = -2 * cosw; na2 = 1 - alpha }
            Kind.Highpass -> { nb0 = (1 + cosw) / 2; nb1 = -(1 + cosw); nb2 = (1 + cosw) / 2; a0 = 1 + alpha; na1 = -2 * cosw; na2 = 1 - alpha }
            Kind.Bandpass -> { nb0 = alpha; nb1 = 0.0; nb2 = -alpha; a0 = 1 + alpha; na1 = -2 * cosw; na2 = 1 - alpha }
            Kind.Lowpass1, Kind.Highpass1 -> {
                val k = kotlin.math.tan(w0 / 2)
                a0 = 1 + k; na1 = k - 1; na2 = 0.0; nb2 = 0.0
                if (kind == Kind.Lowpass1) { nb0 = k; nb1 = k } else { nb0 = 1.0; nb1 = -1.0 }
            }
            is Kind.Peak -> {
                val a = 10.0.pow(kind.gainDB / 40)
                nb0 = 1 + alpha * a; nb1 = -2 * cosw; nb2 = 1 - alpha * a; a0 = 1 + alpha / a; na1 = -2 * cosw; na2 = 1 - alpha / a
            }
        }
        b0 = nb0 / a0; b1 = nb1 / a0; b2 = nb2 / a0; a1 = na1 / a0; a2 = na2 / a0
    }

    fun process(x: Double): Double {
        val y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }

    fun reset() { x1 = 0.0; x2 = 0.0; y1 = 0.0; y2 = 0.0 }
}

/** A note prepared for the synthesizer, in samples relative to the start of the playback region. */
data class ScheduledNote(
    val noteID: String, val startSample: Int, val endSample: Int, val pitch: Int, val velocity: Int,
    val string: Int, val fret: Int, val technique: Technique, val bendSemitones: Double,
    val legato: Boolean, val holdsIntoNext: Boolean, val previousPitch: Int?,
)

data class Click(val sample: Int, val accent: Boolean)

data class PlaybackOptions(
    val speed: Double = 1.0,
    /** Bar range to play (0-based, end exclusive). null = whole song. */
    val bars: IntRange? = null,
    val loop: Boolean = false,
    val countInBars: Int = 0,
    val metronome: Boolean = false,
    /** Plays the chord track as a soft keyboard pad under the guitar. */
    val chordPad: Boolean = false,
)

private fun roundToInt(x: Double): Int = Math.round(x).toInt()

/**
 * Converts a Composition into sample-accurate events: the guitar notes, optional metronome
 * clicks and, when asked for, the chord track as a keyboard pad. Nothing else (no drums or bass).
 */
class PlaybackSchedule private constructor(c: Composition?, options: PlaybackOptions, val sampleRate: Double, chord: List<ScheduledNote>?, chordLength: Int) {
    constructor(c: Composition, options: PlaybackOptions, sampleRate: Double) : this(c, options, sampleRate, null, 0)

    val samplesPerTick: Double
    val regionStartTick: Int
    val regionEndTick: Int
    val regionLengthSamples: Int
    val countInSamples: Int
    var loop: Boolean
    val notes: List<ScheduledNote>
    val countInClicks: List<Click>
    val metronomeClicks: List<Click>
    /** True for a strummed chord: every string keeps ringing instead of being damped by the next note. */
    var ringsTogether: Boolean = chord != null
    /** Chord-track pad chords (empty unless [PlaybackOptions.chordPad]). */
    var chords: List<ScheduledChord> = emptyList()

    init {
        if (c == null || chord != null) {
            samplesPerTick = sampleRate * 0.5 / Ticks.QUARTER
            regionStartTick = 0
            regionEndTick = (chordLength / samplesPerTick).toInt()
            regionLengthSamples = chordLength
            countInSamples = 0
            loop = false
            notes = chord ?: emptyList()
            countInClicks = emptyList()
            metronomeClicks = emptyList()
        } else {
        val speed = min(2.0, max(0.25, options.speed))
        samplesPerTick = c.secondsPerTick / speed * sampleRate
        val mt = c.timeSignature.measureTicks
        val lower = options.bars?.let { max(0, it.first) } ?: 0
        val upper = options.bars?.let { min(c.barCount, max(it.first + 1, it.last + 1)) } ?: c.barCount
        regionStartTick = lower * mt
        regionEndTick = upper * mt
        regionLengthSamples = roundToInt((regionEndTick - regionStartTick) * samplesPerTick)
        loop = options.loop
        val spt = samplesPerTick
        val rs = regionStartTick
        val re = regionEndTick
        fun sample(tick: Int) = roundToInt((tick - rs) * spt)

        val sorted = c.notes.sortedBy { it.start }
        val out = mutableListOf<ScheduledNote>()
        for ((i, n) in sorted.withIndex()) {
            if (n.start < rs || n.start >= re) continue
            val prev = if (i > 0) sorted[i - 1] else null
            val next = if (i + 1 < sorted.size) sorted[i + 1] else null
            val legato = n.technique.isLegatoFromPrevious && prev != null && prev.position?.string == n.position?.string &&
                n.start - prev.end <= Ticks.SIXTEENTH / 2 && prev.start >= rs
            val holds = next?.let { nx ->
                nx.technique.isLegatoFromPrevious && nx.position?.string == n.position?.string && nx.start - n.end <= Ticks.SIXTEENTH / 2 && nx.start < re
            } ?: false
            val end = min(n.end, re)
            out += ScheduledNote(n.id, sample(n.start), sample(end), n.pitch, n.velocity, n.position?.string ?: 1, n.position?.fret ?: 0,
                n.technique, n.bendSemitones ?: 0.0, legato, holds, if (legato) prev?.pitch else null)
        }
        notes = out
        val pulse = c.timeSignature.pulseTicks
        val pulses = c.timeSignature.pulsesPerMeasure
        countInSamples = roundToInt(options.countInBars * mt * spt)
        countInClicks = (0 until options.countInBars * pulses).map { Click(roundToInt(it * pulse * spt), it % pulses == 0) }
        metronomeClicks = if (options.metronome) (rs until re step pulse).map { Click(sample(it), it % mt == 0) } else emptyList()
        if (options.chordPad) {
            val cache = ChordInfo.Cache()
            var previous: List<Int>? = null
            val out2 = mutableListOf<ScheduledChord>()
            for (ch in c.chords.sortedBy { it.start }) {
                if (ch.end <= rs || ch.start >= re) continue
                val info = cache.info(ch.symbol) ?: continue
                val voicing = PadVoicer.voice(info, previous)
                previous = voicing
                out2 += ScheduledChord(ch.id, sample(max(ch.start, rs)), sample(min(ch.end, re)), voicing)
            }
            chords = out2
        }
        }
    }

    companion object {
        /**
         * A chord shape strummed once from the lowest sounding string to the highest, every string left
         * ringing. `frets[0]` is the 6th (lowest) string; null = muted; frets count from the capo.
         */
        fun strum(frets: List<Int?>, tuning: Tuning, capo: Int = 0, sampleRate: Double,
                  strumSeconds: Double = 0.028, ringSeconds: Double = 2.6, velocity: Int = 96): PlaybackSchedule {
            val notes = mutableListOf<ScheduledNote>()
            val end = ((strumSeconds * 6 + ringSeconds) * sampleRate).toInt()
            for ((i, pair) in tuning.openStrings.zip(frets).withIndex()) {
                val fret = pair.second ?: continue
                val start = (notes.size * strumSeconds * sampleRate).toInt()
                // Later strings are hit a little softer, as in a real down-strum.
                val v = max(40, velocity - 3 * notes.size)
                notes += ScheduledNote(newID(), start, end, pair.first + capo + fret, v, tuning.openStrings.size - i, fret + capo,
                    Technique.NORMAL, 0.0, false, false, null)
            }
            return PlaybackSchedule(null, PlaybackOptions(), sampleRate, notes, end)
        }

        /** One chord on the pad, for trying a chord on the chord pad. */
        fun padPreview(symbol: String, sampleRate: Double, seconds: Double = 1.8): PlaybackSchedule? {
            val info = ChordInfo.of(symbol) ?: return null
            val length = (seconds * sampleRate).toInt()
            val s = PlaybackSchedule(null, PlaybackOptions(), sampleRate, emptyList(), length)
            s.ringsTogether = false
            s.chords = listOf(ScheduledChord(newID(), 0, (length * 0.7).toInt(), PadVoicer.voice(info, null)))
            return s
        }

        /**
         * A progression on the pad, each chord `secondsPerChord` long and voice-led from the last
         * (the chord pad's Play button). Unreadable symbols are skipped; null if none can be read.
         */
        fun padProgression(symbols: List<String>, secondsPerChord: Double, sampleRate: Double): PlaybackSchedule? {
            val cache = ChordInfo.Cache()
            val per = max(1, (secondsPerChord * sampleRate).toInt())
            val chords = mutableListOf<ScheduledChord>()
            var previous: List<Int>? = null
            for (symbol in symbols) {
                val info = cache.info(symbol) ?: continue
                val pitches = PadVoicer.voice(info, previous)
                previous = pitches
                val start = chords.size * per
                chords += ScheduledChord(newID(), start, start + per, pitches)
            }
            if (chords.isEmpty()) return null
            val s = PlaybackSchedule(null, PlaybackOptions(), sampleRate, emptyList(), chords.size * per + (0.6 * sampleRate).toInt())
            s.ringsTogether = false
            s.chords = chords
            return s
        }
    }

    /** Song tick for a synth position (position < 0 means count-in). */
    fun tickAt(position: Int): Double = if (position < 0) regionStartTick.toDouble() else regionStartTick + position / samplesPerTick

    fun positionFor(tick: Int): Int = roundToInt((tick.coerceIn(regionStartTick, regionEndTick) - regionStartTick) * samplesPerTick)

    val durationSeconds: Double get() = regionLengthSamples / sampleRate
}

/** String parameters for each guitar sound (the amp and room are in [AmpSettings]). */
private class VoiceModel(val decaySeconds: Double, val stretch: Double, val pickBrightness: Double, val pickPosition: Double) {
    companion object {
        fun of(v: GuitarVoice) = when (v) {
            GuitarVoice.CLEAN -> VoiceModel(3.6, 0.22, 0.72, 0.13)
            GuitarVoice.ACOUSTIC -> VoiceModel(2.6, 0.16, 0.88, 0.11)
            GuitarVoice.NYLON -> VoiceModel(2.6, 0.4, 0.38, 0.19)
            GuitarVoice.OVERDRIVE -> VoiceModel(4.5, 0.22, 0.7, 0.12)
            GuitarVoice.DISTORTION -> VoiceModel(5.0, 0.24, 0.62, 0.12)
        }
    }
}

/** One vibrating string: extended Karplus–Strong waveguide with glides, bends, vibrato and muting. */
private class StringVoice {
    companion object { const val BUFFER_SIZE = 4096 }
    val buffer = DoubleArray(BUFFER_SIZE)
    var write = 0
    var lastRead = 0.0
    var active = false
    var muting = false
    var loopGain = 0.999
    var muteGain = 0.9
    var stretch = 0.2
    var basePitch = 60.0
    var glideFrom = 60.0
    var glideSamples = 0
    var glideCounter = 0
    var bendTarget = 0.0
    var bendSamples = 1
    var noteAge = 0
    var vibratoDepth = 0.0
    var vibratoPhase = 0.0
    var noteID: String? = null

    fun silence() { buffer.fill(0.0); active = false; muting = false }
}

/** Real-time capable guitar synthesizer (monophonic melody, one waveguide per string). */
class GuitarSynth(val sampleRate: Double, voice: GuitarVoice) {
    var voice: GuitarVoice = voice
        private set
    private var model = VoiceModel.of(voice)
    private val strings = Array(6) { StringVoice() }
    private var schedule: PlaybackSchedule? = null
    private var noteIndex = 0
    private var countInIndex = 0
    private var metronomeIndex = 0
    private var offIndex = 0
    private var padIndex = 0
    private var padOffSample = Int.MAX_VALUE
    private val pad = PadEngine(sampleRate)
    private var noteOffOrder: IntArray = IntArray(0)
    private val rng = SeededRandom(7)
    // Body or amp, cabinet and room.
    private val amp = AmpChain(sampleRate, voice)
    private var clickPhase = 0.0; private var clickFreq = 1500.0; private var clickRemaining = 0; private var clickLength = 1
    private val lock = ReentrantLock()

    @Volatile var position = 0
        private set
    @Volatile var isPlaying = false
        private set
    @Volatile var finished = false
        private set
    /** The small room reverb after the amp. Tests that analyse the notes switch it off. */
    internal var roomEnabled: Boolean
        get() = amp.roomEnabled
        set(value) = locked { amp.roomEnabled = value }
    @Volatile var guitarVolume = 0.9
    @Volatile var metronomeVolume = 0.6
    @Volatile var padVolume = 0.55

    private inline fun <T> locked(block: () -> T): T { lock.lock(); try { return block() } finally { lock.unlock() } }

    fun setVoice(v: GuitarVoice) = locked { voice = v; model = VoiceModel.of(v); amp.setVoice(v) }

    fun load(s: PlaybackSchedule, startPosition: Int? = null) = locked {
        schedule = s
        strings.forEach { it.silence() }
        pad.silence()
        amp.reset()
        noteOffOrder = s.notes.indices.sortedBy { s.notes[it].endSample }.toIntArray()
        seekLocked(startPosition ?: -s.countInSamples)
        finished = false
    }

    fun play() = locked { isPlaying = schedule != null }
    fun pause() = locked { isPlaying = false }
    fun stop() = locked {
        isPlaying = false
        strings.forEach { it.silence() }
        pad.silence()
        schedule?.let { seekLocked(-it.countInSamples) }
    }
    fun seek(pos: Int) = locked { strings.forEach { it.silence() }; pad.silence(); seekLocked(pos) }

    private fun seekLocked(pos: Int) {
        val s = schedule ?: return
        position = pos
        finished = false
        val rel = max(0, pos)
        noteIndex = s.notes.indexOfFirst { it.startSample >= rel }.let { if (it < 0) s.notes.size else it }
        offIndex = noteOffOrder.indexOfFirst { s.notes[it].endSample >= rel }.let { if (it < 0) noteOffOrder.size else it }
        countInIndex = if (pos < 0) s.countInClicks.indexOfFirst { it.sample - s.countInSamples >= pos }.let { if (it < 0) s.countInClicks.size else it } else s.countInClicks.size
        metronomeIndex = s.metronomeClicks.indexOfFirst { it.sample >= rel }.let { if (it < 0) s.metronomeClicks.size else it }
        // A chord already sounding at the new position starts straight away.
        padIndex = s.chords.indexOfFirst { it.endSample > rel }.let { if (it < 0) s.chords.size else it }
        padOffSample = Int.MAX_VALUE
    }

    val currentTick: Double? get() = schedule?.tickAt(position)
    val isInCountIn: Boolean get() = position < 0

    /** Renders mono float samples into out[offset until offset+frames]. Outputs silence if the lock is busy. */
    fun render(out: FloatArray, offset: Int, frames: Int) {
        if (!lock.tryLock()) { out.fill(0f, offset, offset + frames); return }
        try {
            val s = schedule
            if (!isPlaying || s == null) { out.fill(0f, offset, offset + frames); return }
            for (f in 0 until frames) {
                out[offset + f] = nextSample(s).toFloat()
                position += 1
                if (position >= s.regionLengthSamples + (if (s.loop) 0 else (sampleRate * 1.5).toInt())) {
                    if (s.loop) {
                        for (v in strings) { v.muting = true; v.muteGain = muteGain(v, 0.03) }
                        pad.releaseAll()
                        seekLocked(0)
                    } else {
                        isPlaying = false
                        finished = true
                        out.fill(0f, offset + f + 1, offset + frames)
                        return
                    }
                }
            }
        } finally { lock.unlock() }
    }

    /** Renders the whole schedule offline (WAV export and tests). */
    fun renderOffline(s: PlaybackSchedule, tailSeconds: Double = 1.5): FloatArray {
        val wasLoop = s.loop
        s.loop = false
        load(s, -s.countInSamples)
        play()
        val total = s.countInSamples + s.regionLengthSamples + (sampleRate * tailSeconds).toInt()
        val result = FloatArray(total)
        var done = 0
        while (done < total) {
            val n = min(1024, total - done)
            render(result, done, n)
            done += n
            if (finished) break
        }
        s.loop = wasLoop
        return result
    }

    private fun nextSample(s: PlaybackSchedule): Double {
        var click = 0.0
        if (position < 0) {
            val rel = position + s.countInSamples
            while (countInIndex < s.countInClicks.size && s.countInClicks[countInIndex].sample <= rel) {
                startClick(s.countInClicks[countInIndex].accent); countInIndex++
            }
        } else {
            while (metronomeIndex < s.metronomeClicks.size && s.metronomeClicks[metronomeIndex].sample <= position) {
                startClick(s.metronomeClicks[metronomeIndex].accent); metronomeIndex++
            }
            while (offIndex < noteOffOrder.size && s.notes[noteOffOrder[offIndex]].endSample <= position) {
                val n = s.notes[noteOffOrder[offIndex]]
                if (!n.holdsIntoNext) noteOff(n)
                offIndex++
            }
            while (noteIndex < s.notes.size && s.notes[noteIndex].startSample <= position) {
                noteOn(s.notes[noteIndex], s.ringsTogether); noteIndex++
            }
            if (position >= padOffSample) {
                pad.releaseAll()
                padOffSample = Int.MAX_VALUE
            }
            while (padIndex < s.chords.size && s.chords[padIndex].startSample <= position) {
                pad.play(s.chords[padIndex].pitches)
                padOffSample = s.chords[padIndex].endSample
                padIndex++
            }
        }
        if (clickRemaining > 0) {
            val env = clickRemaining.toDouble() / clickLength
            click = sin(clickPhase) * env * env * metronomeVolume * 0.5
            clickPhase += 2 * PI * clickFreq / sampleRate
            clickRemaining--
        }
        var sum = 0.0
        for (v in strings) if (v.active) sum += tickString(v)
        return process(sum) * guitarVolume + pad.next() * padVolume + click
    }

    private fun startClick(accent: Boolean) {
        clickFreq = if (accent) 2000.0 else 1400.0
        clickLength = (sampleRate * 0.03).toInt()
        clickRemaining = clickLength
        clickPhase = 0.0
    }

    private fun process(x: Double): Double = amp.process(x)

    private fun frequency(midi: Double) = 440 * 2.0.pow((midi - 69) / 12)

    /**
     * Feedback gain and loop-filter amount for a note. The fundamental dies away in `seconds`
     * (shorter for higher notes, as on a real string). The loop lowpass loses a little on every
     * round trip, which on high notes is many trips a second: there it is eased off so a high note
     * sings as long as it should, and the rest of its loss is made up in the gain.
     */
    private fun stringLoop(pitch: Double, seconds: Double, stretch: Double): Pair<Double, Double> {
        val f = frequency(pitch)
        val t60 = seconds * (220 / f).pow(0.35)
        val target = 0.001.pow(1 / (max(0.02, t60) * f))
        val oneMinusCos = 1 - cos(2 * PI * f / sampleRate)
        // Largest stretch whose loss at f stays under 70 % of the loss this note may have.
        val allowed = 0.7 * (1 - target * target)
        val k = allowed / (2 * max(1e-9, oneMinusCos))
        val maxStretch = if (k >= 0.25) 0.5 else (1 - kotlin.math.sqrt(1 - 4 * k)) / 2
        val st = min(stretch, maxStretch)
        val filter = kotlin.math.sqrt(1 - 2 * st * (1 - st) * oneMinusCos)
        return Pair(min(0.99995, target / filter), st)
    }

    private fun muteGain(v: StringVoice, seconds: Double): Double = 0.001.pow(1 / (max(0.005, seconds) * frequency(v.basePitch)))

    private fun noteOn(n: ScheduledNote, ringsTogether: Boolean) {
        val idx = (n.string - 1).coerceIn(0, 5)
        // Monophonic line: any other ringing string is damped by the fretting hand (not in a strummed chord).
        for (i in strings.indices) if (!ringsTogether && i != idx && strings[i].active && !strings[i].muting) {
            strings[i].muting = true
            strings[i].muteGain = muteGain(strings[i], 0.05)
        }
        val v = strings[idx]
        val pitch = n.pitch.toDouble()
        val palm = n.technique == Technique.PALM_MUTE
        val (gain, stretch) = stringLoop(pitch, if (palm) 0.28 else model.decaySeconds, if (palm) 0.45 else model.stretch)
        v.stretch = stretch
        v.loopGain = gain
        v.muting = false
        v.noteAge = 0
        v.noteID = n.noteID
        v.bendTarget = if (n.technique == Technique.BEND) n.bendSemitones else 0.0
        val noteSamples = max(1, n.endSample - n.startSample)
        v.bendSamples = max(1, min((sampleRate * 0.12).toInt(), noteSamples / 3))
        v.vibratoDepth = if (n.technique == Technique.VIBRATO) 0.28 else 0.0
        val amp = 0.25 + 0.75 * n.velocity / 127.0
        if (n.legato && v.active) {
            val from = n.previousPitch
            if (n.technique == Technique.SLIDE && from != null) {
                v.glideFrom = from.toDouble()
                v.glideSamples = max(1, min((sampleRate * 0.09).toInt(), noteSamples / 2))
                v.glideCounter = 0
            } else {
                v.glideSamples = 0
                excite(v, pitch, amp * 0.35, model.pickBrightness * 0.6, true)
            }
            v.basePitch = pitch
        } else {
            v.basePitch = pitch
            v.glideSamples = 0
            excite(v, pitch, amp, if (palm) 0.3 else model.pickBrightness, false)
        }
        v.active = true
    }

    private fun noteOff(n: ScheduledNote) {
        val v = strings[(n.string - 1).coerceIn(0, 5)]
        if (v.noteID != n.noteID || !v.active) return
        v.muting = true
        v.muteGain = muteGain(v, if (n.technique == Technique.PALM_MUTE) 0.03 else 0.07)
    }

    private fun excite(v: StringVoice, pitch: Double, amplitude: Double, brightness: Double, add: Boolean) {
        val size = StringVoice.BUFFER_SIZE
        val period = sampleRate / frequency(pitch)
        val len = min(size - 4, ceil(period).toInt() + 2)
        val combOffset = max(1, (period * model.pickPosition).toInt())
        var lp = 0.0
        val coeff = 1 - brightness.coerceIn(0.05, 0.98)
        for (k in 0 until len) {
            val noise = rng.nextDouble() * 2 - 1
            lp += (noise - lp) * (1 - coeff)
            val pos = (v.write - len + k + size * 2) % size
            v.buffer[pos] = if (add) v.buffer[pos] + lp * amplitude else lp * amplitude
        }
        for (k in len - 1 downTo combOffset) {
            val pos = (v.write - len + k + size * 2) % size
            val prev = (pos - combOffset + size) % size
            v.buffer[pos] -= v.buffer[prev] * 0.5 * (if (add) 0.5 else 1.0)
        }
        v.lastRead = 0.0
    }

    private fun tickString(v: StringVoice): Double {
        val size = StringVoice.BUFFER_SIZE
        var pitch = v.basePitch
        if (v.glideSamples > 0 && v.glideCounter < v.glideSamples) {
            val t = v.glideCounter.toDouble() / v.glideSamples
            pitch = v.glideFrom + (v.basePitch - v.glideFrom) * t
            v.glideCounter++
        }
        if (v.bendTarget != 0.0) {
            val t = min(1.0, v.noteAge.toDouble() / v.bendSamples)
            pitch += v.bendTarget * (t * t * (3 - 2 * t))
        }
        if (v.vibratoDepth > 0 && v.noteAge > (sampleRate * 0.12).toInt()) {
            v.vibratoPhase += 2 * PI * 5.5 / sampleRate
            pitch += v.vibratoDepth * sin(v.vibratoPhase)
        }
        v.noteAge++
        val period = sampleRate / frequency(pitch)
        val delay = (period - v.stretch).coerceIn(3.0, (size - 3).toDouble())
        val readPos = v.write - delay
        val base = floor(readPos).toInt()
        val d = readPos - base
        // Cubic Lagrange interpolation: an exact fractional delay that, unlike a straight line
        // between two samples, does not dull the tone on every round trip.
        val mask = size - 1
        val i0 = (base + size * 2) and mask
        val xm1 = v.buffer[(i0 - 1) and mask]; val x0 = v.buffer[i0]; val x1 = v.buffer[(i0 + 1) and mask]; val x2 = v.buffer[(i0 + 2) and mask]
        val dm1 = d - 1; val dm2 = d - 2; val dp1 = d + 1
        val read = -d * dm1 * dm2 / 6 * xm1 + dp1 * dm1 * dm2 / 2 * x0 - dp1 * d * dm2 / 2 * x1 + dp1 * d * dm1 / 6 * x2
        val filtered = (1 - v.stretch) * read + v.stretch * v.lastRead
        v.lastRead = read
        val y = filtered * (if (v.muting) v.muteGain else v.loopGain)
        v.buffer[v.write] = y
        v.write = (v.write + 1) % size
        if (v.muting && abs(y) < 1e-5 && v.noteAge % 256 == 0) {
            var energy = 0.0
            var k = 0
            while (k < size) { energy += abs(v.buffer[k]); k += 64 }
            if (energy < 1e-4) { v.active = false; v.muting = false }
        }
        return y
    }
}

/** Renders the melody with the playback synth and writes a 16-bit PCM mono WAV. Guitar only. */
object WAVExporter {
    fun export(c: Composition, voice: GuitarVoice, sampleRate: Double = 44_100.0): ByteArray {
        val synth = GuitarSynth(sampleRate, voice)
        val schedule = PlaybackSchedule(c, PlaybackOptions(), sampleRate)
        val samples = synth.renderOffline(schedule)
        normalize(samples, 0.89f)
        return encode(samples, sampleRate.toInt())
    }

    internal fun normalize(s: FloatArray, peak: Float) {
        val m = s.maxOfOrNull { abs(it) } ?: return
        if (m <= 0f) return
        val g = min(4f, peak / m)
        for (i in s.indices) s[i] *= g
    }

    fun encode(samples: FloatArray, sampleRate: Int): ByteArray {
        val out = ByteArrayOutputStream(44 + samples.size * 2)
        fun u32(v: Int) { out.write(v and 0xff); out.write((v shr 8) and 0xff); out.write((v shr 16) and 0xff); out.write((v shr 24) and 0xff) }
        fun u16(v: Int) { out.write(v and 0xff); out.write((v shr 8) and 0xff) }
        val dataBytes = samples.size * 2
        out.write("RIFF".toByteArray()); u32(36 + dataBytes); out.write("WAVE".toByteArray())
        out.write("fmt ".toByteArray()); u32(16); u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        out.write("data".toByteArray()); u32(dataBytes)
        for (x in samples) u16((x.coerceIn(-1f, 1f) * 32767f).toInt())
        return out.toByteArray()
    }
}
