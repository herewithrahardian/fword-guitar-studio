package app.fword.android

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import app.fword.core.Composition
import app.fword.core.GuitarSynth
import app.fword.core.GuitarVoice
import app.fword.core.NoteEvent
import app.fword.core.PlaybackOptions
import app.fword.core.PlaybackSchedule
import app.fword.core.Tuning
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Plays the guitar line (and optional metronome / count-in) through AudioTrack. The F WORD
 * synthesizer renders the samples; when switched on, the chord track plays as a soft keyboard pad.
 */
class PlaybackController {
    enum class State { STOPPED, PLAYING, PAUSED }

    private val sampleRate = 44_100
    private val synth = GuitarSynth(sampleRate.toDouble(), GuitarVoice.CLEAN)
    private var composition: Composition? = null
    private var schedule: PlaybackSchedule? = null
    private var track: AudioTrack? = null
    private var renderThread: Thread? = null
    @Volatile private var running = false
    @Volatile private var framesWritten = 0L
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var ticker: Job? = null

    var state by mutableStateOf(State.STOPPED); private set
    /** Song tick that is audible now (null when stopped). */
    var tick by mutableStateOf<Double?>(null); private set
    var playingNoteID by mutableStateOf<String?>(null); private set
    var inCountIn by mutableStateOf(false); private set
    private var _voice by mutableStateOf(GuitarVoice.CLEAN)
    val voice get() = _voice
    private var _volume by mutableDoubleStateOf(0.9)
    val volume get() = _volume
    private var _speed by mutableDoubleStateOf(1.0)
    val speed get() = _speed
    private var _metronome by mutableStateOf(false)
    val metronome get() = _metronome
    private var _metronomeVolume by mutableDoubleStateOf(0.6)
    val metronomeVolume get() = _metronomeVolume
    private var _countInBars by mutableIntStateOf(1)
    val countInBars get() = _countInBars
    /** Plays the chord track as a keyboard pad under the guitar (songs without chords are unaffected). */
    private var _chordPad by mutableStateOf(true)
    val chordPad get() = _chordPad
    private var _padVolume by mutableDoubleStateOf(0.55)
    val padVolume get() = _padVolume
    /** True while [previewProgression] is playing. */
    var isPreviewingProgression by mutableStateOf(false); private set
    private var previewJob: Job? = null
    private var _loopEnabled by mutableStateOf(false)
    val loopEnabled get() = _loopEnabled
    /** Bars to play (0-based, end exclusive); null = whole song. */
    private var _loopBars by mutableStateOf<IntRange?>(null)
    val loopBars get() = _loopBars
    var lastError by mutableStateOf<String?>(null); private set

    fun load(c: Composition) {
        composition = c
        if (state != State.STOPPED) rebuild(keepPosition = true) else schedule = null
    }

    fun setVoice(v: GuitarVoice) { _voice = v; synth.setVoice(v) }
    fun setVolume(v: Double) { _volume = v; synth.guitarVolume = v }
    fun setSpeed(v: Double) { _speed = v.coerceIn(0.5, 1.5); rebuild(keepPosition = true) }
    fun setMetronome(v: Boolean) { _metronome = v; rebuild(keepPosition = true) }
    fun setMetronomeVolume(v: Double) { _metronomeVolume = v; synth.metronomeVolume = v }
    fun setCountInBars(v: Int) { _countInBars = v.coerceIn(0, 2); rebuild(keepPosition = true) }
    fun setChordPad(v: Boolean) { if (v == _chordPad) return; _chordPad = v; rebuild(keepPosition = true) }
    fun setPadVolume(v: Double) { _padVolume = v.coerceIn(0.0, 1.0); synth.padVolume = _padVolume }
    fun setLoopEnabled(v: Boolean) { _loopEnabled = v; rebuild(keepPosition = true) }
    fun setLoopBars(r: IntRange?) { _loopBars = r; if (state != State.STOPPED) stop() }

    private fun options() = PlaybackOptions(speed = speed, bars = loopBars, loop = loopEnabled, countInBars = countInBars, metronome = metronome, chordPad = chordPad)

    private fun rebuild(keepPosition: Boolean) {
        val c = composition ?: return
        val s = PlaybackSchedule(c, options(), sampleRate.toDouble())
        val wasTick = if (keepPosition && state != State.STOPPED && !synth.isInCountIn) synth.currentTick else null
        schedule = s
        if (state != State.STOPPED) synth.load(s, wasTick?.let { s.positionFor(it.toInt()) })
    }

    fun togglePlay() = if (state == State.PLAYING) pause() else play()

    fun play() {
        val c = composition ?: return
        restoreSongSound()
        endPreviewState()
        if (state == State.STOPPED || schedule == null) {
            val s = PlaybackSchedule(c, options(), sampleRate.toDouble())
            schedule = s
            synth.load(s)
        }
        synth.guitarVolume = volume; synth.metronomeVolume = metronomeVolume; synth.padVolume = padVolume
        synth.play()
        state = State.PLAYING
        startAudio()
    }

    fun pause() {
        synth.pause()
        if (state == State.PLAYING) state = State.PAUSED
        stopAudio()
    }

    fun stop() {
        synth.stop()
        stopAudio()
        state = State.STOPPED
        tick = null; playingNoteID = null; inCountIn = false
    }

    fun restart() { stop(); play() }

    /** Starts playback from a bar (used by tapping the score while stopped). */
    fun seekToTick(t: Int) {
        val s = schedule ?: return
        synth.seek(s.positionFor(t))
    }

    /** True while the synth uses the Chord Finder's sound instead of the song's. */
    private var chordSoundActive = false
    /** How many chords the Chord Finder has strummed (read by the UI test). */
    var strumCount = 0
        private set

    /** Strums a chord shape once (Chord Finder) with its own sound; the song's sound comes back on the next play. */
    fun strum(frets: List<Int?>, tuning: Tuning, capo: Int, chordVoice: GuitarVoice) {
        if (frets.all { it == null }) return
        if (state != State.STOPPED) stop()
        endPreviewState()
        synth.setVoice(chordVoice)
        chordSoundActive = true
        synth.guitarVolume = volume
        synth.load(PlaybackSchedule.strum(frets, tuning, capo, sampleRate.toDouble()), 0)
        synth.play()
        strumCount += 1
        schedule = null
        state = State.STOPPED
        startAudio(auditionOnly = true)
    }

    /** Plays one chord on the pad (chord pad and chord change); the song plays again on the next play. */
    fun previewChord(symbol: String) {
        val s = PlaybackSchedule.padPreview(symbol, sampleRate.toDouble()) ?: return
        startPad(s)
        endPreviewState()
    }

    /**
     * Plays a progression on the pad, one chord per [secondsPerChord] (the chord pad's Play button).
     * [previewChord], [stopPreview] or playing the song stops it.
     */
    fun previewProgression(symbols: List<String>, secondsPerChord: Double) {
        val s = PlaybackSchedule.padProgression(symbols, secondsPerChord, sampleRate.toDouble()) ?: return
        startPad(s)
        isPreviewingProgression = true
        previewJob?.cancel()
        previewJob = scope.launch {
            delay(((s.durationSeconds + 0.6) * 1000).toLong())
            isPreviewingProgression = false
        }
    }

    fun stopPreview() {
        if (!isPreviewingProgression) return
        endPreviewState()
        if (state == State.STOPPED) { synth.pause(); stopAudio() }
    }

    private fun endPreviewState() {
        previewJob?.cancel(); previewJob = null
        isPreviewingProgression = false
    }

    private fun startPad(s: PlaybackSchedule) {
        if (state != State.STOPPED) stop() else if (running) { synth.pause(); stopAudio() }
        synth.padVolume = padVolume
        synth.load(s, 0)
        synth.play()
        strumCount += 1
        schedule = null
        state = State.STOPPED
        startAudio(auditionOnly = true)
    }

    private fun restoreSongSound() {
        if (!chordSoundActive) return
        chordSoundActive = false
        synth.setVoice(_voice)
    }

    /** Plays one note so an edit can be heard. Only while not playing the song. */
    fun audition(note: NoteEvent, c: Composition) {
        if (state == State.PLAYING) return
        restoreSongSound()
        val single = c.copy(notes = listOf(note.copy(start = 0, duration = minOf(note.duration, 96))), barCount = 1)
        val s = PlaybackSchedule(single, PlaybackOptions(), sampleRate.toDouble())
        synth.load(s, 0)
        synth.play()
        schedule = null
        state = State.STOPPED
        startAudio(auditionOnly = true)
    }

    private fun startAudio(auditionOnly: Boolean = false) {
        if (running) return
        releaseTrack()
        val min = AudioTrack.getMinBufferSize(sampleRate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_FLOAT)
        val t = try {
            AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
                .setAudioFormat(AudioFormat.Builder().setSampleRate(sampleRate).setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setBufferSizeInBytes(maxOf(min, 4096 * 4))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
        } catch (e: Exception) {
            lastError = "Audio output is not available: ${e.message}"
            synth.pause(); state = State.STOPPED
            return
        }
        track = t
        running = true
        framesWritten = 0
        t.play()
        renderThread = Thread({
            val buf = FloatArray(1024)
            while (running) {
                synth.render(buf, 0, buf.size)
                val n = t.write(buf, 0, buf.size, AudioTrack.WRITE_BLOCKING)
                if (n < 0) break
                framesWritten += n
                if (synth.finished || !synth.isPlaying) break
            }
            running = false
        }, "fword-audio").apply { priority = Thread.MAX_PRIORITY; start() }
        if (!auditionOnly) startTicker()
    }

    private fun stopAudio() {
        running = false
        renderThread?.join(500)
        renderThread = null
        releaseTrack()
        ticker?.cancel()
    }

    private fun releaseTrack() {
        track?.let { runCatching { it.pause(); it.flush(); it.stop() }; it.release() }
        track = null
    }

    private fun startTicker() {
        ticker?.cancel()
        ticker = scope.launch {
            while (isActive) {
                val s = schedule
                val t = track
                if (s != null && t != null) {
                    // Audible position = rendered position minus what is still queued in the AudioTrack.
                    val queued = (framesWritten - t.playbackHeadPosition.toLong()).coerceAtLeast(0).toInt()
                    val pos = synth.position - queued
                    inCountIn = pos < 0
                    val audible = if (pos < 0 && !synth.isInCountIn) pos + s.regionLengthSamples else pos
                    tick = s.tickAt(audible)
                    playingNoteID = if (audible < 0) null else s.notes.lastOrNull { it.startSample <= audible && audible < it.endSample }?.noteID
                }
                if (synth.finished && state == State.PLAYING) { stop(); break }
                delay(33)
            }
        }
    }

    fun release() { stop(); scope.cancel() }
}

private fun CoroutineScope.cancel() = (coroutineContext[Job])?.cancel()
