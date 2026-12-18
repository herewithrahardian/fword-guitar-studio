package app.fword.core

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Test audio comes from F WORD's own synthesizer (or sine partials for voice), so the right notes are known. */
class TranscriptionTest {
    private fun melody(tempo: Int, seed: Long, bars: Int = 4, key: MusicKey = MusicKey(4, KeyMode.MINOR),
                       scale: ScaleType = ScaleType.MINOR_PENTATONIC, style: MelodyStyle = MelodyStyle.MAIN_MELODY): Composition {
        val c = LocalMelodyGenerator().generate(GenerationRequest(genre = Genre.POP, mood = Mood.HAPPY, style = style, key = key, scale = scale,
            tempo = tempo, bars = bars, difficulty = Difficulty.INTERMEDIATE, seed = seed)).composition
        return c.copy(notes = c.notes.map { it.copy(technique = Technique.NORMAL, bendSemitones = null) })
    }

    /**
     * Test recordings are the synth played dry (no room), so these tests measure the transcriber,
     * not the synth's reverb. [distortedLeadWithRoomInABandMix] covers that.
     */
    private fun render(c: Composition, sr: Double = 22_050.0) =
        GuitarSynth(sr, GuitarVoice.CLEAN).apply { roomEnabled = false }.renderOffline(PlaybackSchedule(c, PlaybackOptions(), sr), tailSeconds = 0.5)

    private fun score(expected: List<NoteEvent>, got: List<NoteEvent>, pitchOffset: Int = 0): Pair<Double, Double> {
        val used = mutableSetOf<Int>()
        var hits = 0
        for (e in expected) {
            val j = got.indices.firstOrNull { it !in used && got[it].pitch == e.pitch + pitchOffset && abs(got[it].start - e.start) <= Ticks.SIXTEENTH }
            if (j != null) { used += j; hits++ }
        }
        return Pair(hits.toDouble() / maxOf(1, got.size), hits.toDouble() / maxOf(1, expected.size))
    }

    private fun single(pitch: Int, tempo: Int = 60) = manualSong(
        FretboardMapper(Tuning.STANDARD, 0, 22, Difficulty.PROFESSIONAL).map(listOf(NoteEvent(pitch = pitch, start = 0, duration = 96)), 60.0 / tempo / 48).notes, tempo)

    private fun manualSong(notes: List<NoteEvent>, tempo: Int) = Composition(
        title = "t", genre = Genre.POP, mood = Mood.HAPPY, style = MelodyStyle.MAIN_MELODY, key = MusicKey(4, KeyMode.MINOR), scale = ScaleType.MINOR,
        tempo = tempo, timeSignature = TimeSignature.FOUR_FOUR, barCount = 1, difficulty = Difficulty.PROFESSIONAL, guitarType = GuitarType.CLEAN_ELECTRIC,
        tuning = Tuning.STANDARD, capo = 0, sections = emptyList(), notes = notes, source = GenerationSource.Manual)

    @Test fun pitchTrackerFindsGuitarPitchesAcrossTheNeck() {
        for (pitch in listOf(40, 45, 52, 59, 64, 71, 76, 84)) {
            val frames = PitchTracker().analyze(render(single(pitch)), 22_050.0)
            val voiced = frames.filter { it.time > 0.15 && it.time < 1.5 && it.confidence > 0.6 }.mapNotNull { it.midi }
            // High notes of the synth fade within ~0.3 s. The pluck is random noise and Kotlin's random
            // sequence differs from Swift's, so the 20th-fret C6 here lasts ~17 frames (~100 ms), not 25.
            assertTrue(voiced.size >= 12, "pitch $pitch was tracked (${voiced.size} frames)")
            assertEquals(pitch.toDouble(), voiced.sorted()[voiced.size / 2], 0.3, "pitch $pitch")
        }
    }

    @Test fun guitarMelodyWithKnownTempo() {
        var p = 0.0; var r = 0.0
        for ((tempo, seed) in listOf(80 to 3L, 100 to 11L, 120 to 21L, 90 to 34L)) {
            val c = melody(tempo, seed)
            val result = MelodyTranscriber.transcribe(render(c), 22_050.0, TranscriptionOptions(source = AudioSourceKind.GUITAR, tempo = tempo, gridOrigin = 0.0))
            assertTrue(CompositionValidator().validate(result.composition).isValid)
            assertEquals(0, result.octaveShift)
            val s = score(c.notes, result.composition.notes)
            p += s.first; r += s.second
            println("guitar $tempo BPM: ${c.notes.size} notes, got ${result.composition.notes.size}, P=${s.first} R=${s.second}")
        }
        assertTrue(p / 4 > 0.85, "precision ${p / 4}"); assertTrue(r / 4 > 0.85, "recall ${r / 4}")
    }

    @Test fun tempoIsEstimatedFromTheRecording() {
        var exact = 0; var octave = 0; val other = mutableListOf<String>()
        var p = 0.0; var r = 0.0
        val tempos = listOf(60, 70, 80, 90, 100, 110, 120, 130, 140, 150, 160, 180)
        for ((i, tempo) in tempos.withIndex()) {
            val style = MelodyStyle.entries[i % MelodyStyle.entries.size]
            val c = melody(tempo, 112L + i, bars = 8, style = style)
            val raw = MelodyTranscriber.detectNotes(render(c), 22_050.0, AudioSourceKind.GUITAR)
            val bpm = TempoEstimator.estimate(raw)
            val ratio = bpm.toDouble() / tempo
            if (abs(ratio - 1) <= 0.03) exact++ else if (abs(ratio - 2) <= 0.06 || abs(ratio - 0.5) <= 0.03) octave++ else other += "$tempo→$bpm"
            val known = MelodyTranscriber.compose(raw, TranscriptionOptions(source = AudioSourceKind.GUITAR, tempo = tempo, gridOrigin = 0.0))
            val s = score(c.notes, known.composition.notes)
            p += s.first; r += s.second
            assertEquals(0, known.octaveShift)
        }
        println("tempo: $exact exact, $octave x2/÷2, other $other; notes P=${p / 12} R=${r / 12}")
        assertTrue(exact >= 9, "exact $exact"); assertTrue(other.size <= 1, "$other")
        assertTrue(p / 12 > 0.93, "precision ${p / 12}"); assertTrue(r / 12 > 0.93, "recall ${r / 12}")
    }

    @Test fun repeatedNotesAreSeparated() {
        val notes = FretboardMapper(Tuning.STANDARD, 0, 22, Difficulty.PROFESSIONAL).map((0 until 8).map { NoteEvent(pitch = 64, start = it * 24, duration = 24) }, 60.0 / 100 / 48).notes
        val result = MelodyTranscriber.transcribe(render(manualSong(notes, 100)), 22_050.0, TranscriptionOptions(source = AudioSourceKind.GUITAR, tempo = 100, gridOrigin = 0.0))
        assertEquals(8, result.composition.notes.size, "each re-plucked E4 is its own note")
        assertTrue(result.composition.notes.all { it.pitch == 64 })
    }

    @Test fun voiceIsTranscribedAndMovedIntoGuitarRange() {
        val sr = 16_000.0
        val beat = 60 / 90.0
        val pattern = listOf(45 to 1.0, 47 to 1.0, 48 to 2.0, 47 to 1.0, 45 to 1.0, 43 to 1.0, 45 to 2.0, 48 to 1.0, 50 to 1.0, 52 to 2.0)
        val samples = ArrayList<Float>()
        var phase = 0.0; var t0 = 0.0
        val expected = mutableListOf<NoteEvent>()
        for ((pitch, beats) in pattern) {
            val dur = beats * beat
            val f = 440 * 2.0.pow((pitch - 69) / 12.0)
            for (i in 0 until (dur * sr).toInt()) {
                val t = i / sr
                val vib = 1 + 0.008 * sin(2 * PI * 5.5 * t) * min(1.0, t / 0.3)
                phase += 2 * PI * f * vib / sr
                val env = min(1.0, t / 0.04) * min(1.0, (dur - t) / 0.05) * (if (t < dur - 0.06) 1.0 else 0.2)
                samples += (env * (0.5 * sin(phase) + 0.25 * sin(2 * phase) + 0.12 * sin(3 * phase)) * 0.6).toFloat()
            }
            expected += NoteEvent(pitch = pitch, start = Math.round(t0 / beat * 48).toInt(), duration = (beats * 48).toInt())
            t0 += dur
        }
        val rng = SeededRandom(9)
        val audio = FloatArray(samples.size) { samples[it] + ((rng.nextDouble() - 0.5) * 0.004).toFloat() }
        val result = MelodyTranscriber.transcribe(audio, sr, TranscriptionOptions(source = AudioSourceKind.VOICE, tempo = 90, gridOrigin = 0.0))
        assertEquals(1, result.octaveShift, "humming an octave low is moved up for guitar")
        val s = score(expected, result.composition.notes, 12)
        println("voice: got ${result.composition.notes.map { it.pitch }}, P=${s.first} R=${s.second}")
        assertTrue(s.second >= 0.9); assertTrue(s.first >= 0.9)
        assertTrue(result.composition.notes.all { it.technique == Technique.NORMAL })
        assertEquals(9, result.estimatedKey.tonic)
    }

    @Test fun silenceAndNoiseGiveNoNotes() {
        val sr = 22_050.0
        assertFailsWith<TranscriptionError.NoNotes> { MelodyTranscriber.transcribe(FloatArray((sr * 2).toInt()), sr, TranscriptionOptions()) }
        val rng = SeededRandom(4)
        val noise = FloatArray((sr * 2).toInt()) { ((rng.nextDouble() - 0.5) * 0.2).toFloat() }
        assertTrue(MelodyTranscriber.detectNotes(noise, sr, AudioSourceKind.GUITAR).size <= 1, "white noise is not a melody")
        assertTrue(MelodyTranscriber.detectNotes(noise, sr, AudioSourceKind.FULL_SONG).size <= 1, "white noise is not a lead line either")
    }

    // Full band, lead line on the device.

    private fun mapped(notes: List<NoteEvent>, tempo: Int) = manualSong(
        FretboardMapper(Tuning.STANDARD, 0, 22, Difficulty.PROFESSIONAL).map(notes, 60.0 / tempo / 48).notes, tempo).copy(barCount = 8)

    private fun renderPart(c: Composition, voice: GuitarVoice, room: Boolean = false, sr: Double = 22_050.0) =
        GuitarSynth(sr, voice).apply { roomEnabled = room }.renderOffline(PlaybackSchedule(c, PlaybackOptions(), sr), tailSeconds = 0.5)

    /** Sets a part to a fixed loudness (RMS while sounding), so the mix keeps its balance when voices change. */
    private fun atLevel(part: FloatArray, target: Double): FloatArray {
        var sum = 0.0; var n = 0
        for (v in part) if (abs(v) > 1e-4f) { sum += v.toDouble() * v; n++ }
        val gain = (target / maxOf(kotlin.math.sqrt(sum / maxOf(1, n)), 1e-9)).toFloat()
        return FloatArray(part.size) { part[it] * gain }
    }

    /** Lead guitar over bass, strummed rhythm-guitar chords (strings a few ms apart) and drums. */
    private fun bandMix(lead: Composition, leadVoice: GuitarVoice = GuitarVoice.CLEAN, room: Boolean = false,
                        chordLevel: Float = 0.3f, seed: Long = 1): FloatArray {
        val sr = 22_050.0
        val tempo = lead.tempo
        val roots = listOf(40, 45, 43, 38)
        val bass = mutableListOf<NoteEvent>()
        val chordVoices = List(3) { mutableListOf<NoteEvent>() }
        for (bar in 0 until lead.barCount) {
            val root = roots[bar % 4]
            for (beat in 0 until 4) bass += NoteEvent(pitch = root, start = bar * 192 + beat * 48, duration = 46)
            val minor = root == 40 || root == 45
            val triad = listOf(root + 12, root + 12 + (if (minor) 3 else 4), root + 19)
            for (strum in 0 until 2) for ((v, p) in triad.withIndex()) {
                chordVoices[v] += NoteEvent(pitch = p, start = bar * 192 + strum * 96 + v, duration = 90 - v)
            }
        }
        var mix = atLevel(renderPart(lead, leadVoice, room), 0.108)
        fun add(part: FloatArray, gain: Float) {
            if (part.size > mix.size) mix = mix.copyOf(part.size)
            for (i in part.indices) mix[i] += part[i] * gain
        }
        add(atLevel(renderPart(mapped(bass, tempo), GuitarVoice.CLEAN, room), 0.053), 0.8f)
        for (voice in chordVoices) add(atLevel(renderPart(mapped(voice, tempo), GuitarVoice.ACOUSTIC, room), 0.05), chordLevel)
        val rng = SeededRandom(seed)
        val beatSeconds = 60.0 / tempo
        for (eighth in 0 until lead.barCount * 8) {
            val start = (eighth * beatSeconds / 2 * sr).toInt()
            val isBeat = eighth % 2 == 0
            val beat = eighth / 2 % 4
            for (i in 0 until (0.12 * sr).toInt()) {
                if (start + i >= mix.size) break
                val t = i / sr
                var v = 0.0
                if (isBeat && beat % 2 == 0) v += 0.6 * sin(2 * PI * (55 + 60 * kotlin.math.exp(-t * 30)) * t) * kotlin.math.exp(-t * 18)
                if (isBeat && beat % 2 == 1) v += 0.35 * (rng.nextDouble() * 2 - 1) * kotlin.math.exp(-t * 25)
                v += 0.08 * (rng.nextDouble() * 2 - 1) * kotlin.math.exp(-t * 90)
                mix[start + i] += v.toFloat()
            }
        }
        val peak = mix.maxOf { abs(it) }
        return FloatArray(mix.size) { mix[it] / peak * 0.9f }
    }

    private fun bandScores(leadVoice: GuitarVoice, room: Boolean): Pair<Double, Double> {
        var p = 0.0; var r = 0.0
        for ((tempo, seed) in listOf(90 to 5L, 110 to 17L, 100 to 23L, 126 to 41L)) {
            val gen = LocalMelodyGenerator().generate(GenerationRequest(genre = Genre.ROCK, mood = Mood.ENERGETIC, style = MelodyStyle.GUITAR_HOOK,
                key = MusicKey(4, KeyMode.MINOR), scale = ScaleType.MINOR, tempo = tempo, bars = 8, difficulty = Difficulty.INTERMEDIATE, seed = seed)).composition
            // A lead line sits above the rhythm part (chords here are E3–D4): a lead whose median is under
            // D4 is played an octave higher. Overlapping registers are a known limitation (see TEST_REPORT).
            val plain = gen.notes.map { it.copy(technique = Technique.NORMAL, bendSemitones = null) }
            val up = if (plain.map { it.pitch }.sorted()[plain.size / 2] < 62) 12 else 0
            val lead = mapped(plain.map { it.copy(pitch = it.pitch + up) }, tempo)
            val result = MelodyTranscriber.transcribe(bandMix(lead, leadVoice, room, seed = seed), 22_050.0,
                TranscriptionOptions(source = AudioSourceKind.FULL_SONG, tempo = tempo, gridOrigin = 0.0))
            val s = score(lead.notes, result.composition.notes)
            println("band ($leadVoice, room $room) $tempo BPM: ${lead.notes.size} lead notes, got ${result.composition.notes.size}, P=${s.first} R=${s.second}")
            p += s.first; r += s.second
        }
        println("band mix ($leadVoice, room $room) average P=${p / 4} R=${r / 4}")
        return Pair(p / 4, r / 4)
    }

    @Test fun leadGuitarIsFollowedInAFullBandMix() {
        val (p, r) = bandScores(GuitarVoice.CLEAN, room = false)
        assertTrue(p > 0.85, "precision $p")
        // Lead notes that drop into the chords' register are the ones missed (see TEST_REPORT).
        assertTrue(r > 0.82, "recall $r")
    }

    /**
     * A distorted lead in a mix with reverb: clipping puts most of the energy in the harmonics and the
     * room blurs note starts. basic-pitch handles it (the earlier detector reached ~0.6–0.75).
     */
    @Test fun distortedLeadWithRoomInABandMix() {
        val (p, r) = bandScores(GuitarVoice.OVERDRIVE, room = true)
        assertTrue(p > 0.85, "precision $p")
        assertTrue(r > 0.88, "recall $r")
    }

    @Test fun composeFromServerNotes() {
        val q = 60 / 120.0
        val raw = listOf(
            RawNote(64, 1.0, 1.0 + q * 0.95, confidence = 0.9), RawNote(67, 1.0 + q, 1.0 + q * 1.45),
            RawNote(69, 1.0 + q * 1.5, 1.0 + q * 2.0), RawNote(69, 1.0 + q * 1.52, 1.0 + q * 1.6, confidence = 0.2),
            RawNote(71, 1.0 + q * 2.0, 1.0 + q * 4.0), RawNote(300, 3.0, 3.1))
        val c = MelodyTranscriber.compose(raw, TranscriptionOptions(source = AudioSourceKind.FULL_SONG, tempo = 120), onDevice = false).composition
        assertEquals(listOf(64, 67, 69, 71), c.notes.map { it.pitch })
        assertEquals(listOf(0, 48, 72, 96), c.notes.map { it.start })
        assertEquals(listOf(48, 24, 24, 96), c.notes.map { it.duration })
        assertEquals(1, c.barCount)
        assertEquals(GenerationSource.Transcription(false, AudioSourceKind.FULL_SONG), c.source)
        assertEquals("Transcribed", c.source.shortLabel)
        assertFalse(c.source.isCloudAI)
        assertTrue(c.notes.all { it.position != null })
    }

    @Test fun longRecordingsAreCutAt64Bars() {
        val raw = (0 until 300).map { RawNote(60 + it % 12, it * 0.5, it * 0.5 + 0.45) }
        val result = MelodyTranscriber.compose(raw, TranscriptionOptions(tempo = 120))
        assertEquals(64, result.composition.barCount)
        assertTrue(result.warnings.any { it.contains("64 bars") })
    }

    @Test fun keyEstimation() {
        for ((key, scale) in listOf(MusicKey(7, KeyMode.MAJOR) to ScaleType.MAJOR, MusicKey(2, KeyMode.MINOR) to ScaleType.MINOR, MusicKey(9, KeyMode.MINOR) to ScaleType.MINOR_PENTATONIC)) {
            val c = melody(100, key.tonic + 3L, bars = 8, key = key, scale = scale)
            val got = KeyEstimator.estimate(c.notes)
            val relative = if (key.mode == KeyMode.MAJOR) (key.tonic + 9) % 12 else (key.tonic + 3) % 12
            assertTrue((got.tonic == key.tonic && got.mode == key.mode) || got.tonic == relative, "${key.displayName} estimated as ${got.displayName}")
        }
    }

    @Test fun serverNotesDecodeWithoutTechnique() {
        @kotlinx.serialization.Serializable data class Body(val notes: List<RawNote>)
        val body = FWordJson.decodeFromString(Body.serializer(), """{"notes":[{"pitch":64,"onset":0.01,"offset":0.58,"confidence":0.9,"velocity":0.8},{"pitch":67,"onset":0.6,"offset":1.2}]}""")
        assertEquals(listOf(64, 67), body.notes.map { it.pitch })
        assertEquals(Technique.NORMAL, body.notes[0].technique)
        assertEquals(1.0, body.notes[1].confidence)
        assertEquals(2, MelodyTranscriber.compose(body.notes, TranscriptionOptions(source = AudioSourceKind.FULL_SONG, tempo = 100), onDevice = false).composition.notes.size)
    }

    /**
     * Same melodies, both detectors, from easy to hard conditions (as the Swift test of the same name).
     * basic-pitch must never be clearly worse and must be better on average.
     */
    @Test fun basicPitchIsBetterThanTheClassicDetector() {
        fun f1(s: Pair<Double, Double>) = if (s.first + s.second > 0) 2 * s.first * s.second / (s.first + s.second) else 0.0
        class Case(val audio: FloatArray, val expected: List<NoteEvent>, val tempo: Int)
        val rows = ArrayList<Triple<String, Double, Double>>()
        fun run(name: String, source: AudioSourceKind, cases: List<Case>) {
            var c = 0.0; var b = 0.0
            for (k in cases) {
                val options = TranscriptionOptions(source = source, tempo = k.tempo, gridOrigin = 0.0)
                for (d in NoteDetector.values()) {
                    val notes = runCatching { MelodyTranscriber.transcribe(k.audio, 22_050.0, options, d).composition.notes }.getOrDefault(emptyList())
                    val s = f1(score(k.expected, notes))
                    if (d == NoteDetector.CLASSIC) c += s else b += s
                }
            }
            rows.add(Triple(name, c / cases.size, b / cases.size))
        }
        val noise = SeededRandom(77)
        fun withNoise(x: FloatArray, level: Float) = FloatArray(x.size) { x[it] + level * (noise.nextDouble() * 2 - 1).toFloat() }
        val clean = ArrayList<Case>(); val roomNoise = ArrayList<Case>(); val drive = ArrayList<Case>()
        val band = ArrayList<Case>(); val bandDrive = ArrayList<Case>()
        for ((tempo, seed) in listOf(84 to 7L, 104 to 19L, 118 to 29L)) {
            val m = melody(tempo, seed)
            clean.add(Case(render(m), m.notes, tempo))
            roomNoise.add(Case(withNoise(renderPart(m, GuitarVoice.CLEAN, room = true), 0.02f), m.notes, tempo))
            drive.add(Case(renderPart(m, GuitarVoice.OVERDRIVE, room = true), m.notes, tempo))
            val gen = LocalMelodyGenerator().generate(GenerationRequest(genre = Genre.ROCK, mood = Mood.ENERGETIC, style = MelodyStyle.GUITAR_HOOK,
                key = MusicKey(4, KeyMode.MINOR), scale = ScaleType.MINOR, tempo = tempo, bars = 8, difficulty = Difficulty.INTERMEDIATE, seed = seed)).composition
            val plain = gen.notes.map { it.copy(technique = Technique.NORMAL, bendSemitones = null) }
            val up = if (plain.map { it.pitch }.sorted()[plain.size / 2] < 62) 12 else 0
            val lead = mapped(plain.map { it.copy(pitch = it.pitch + up) }, tempo)
            band.add(Case(bandMix(lead, seed = seed), lead.notes, tempo))
            bandDrive.add(Case(bandMix(lead, GuitarVoice.OVERDRIVE, room = true, seed = seed), lead.notes, tempo))
        }
        run("guitar, dry", AudioSourceKind.GUITAR, clean)
        run("guitar, room + noise", AudioSourceKind.GUITAR, roomNoise)
        run("overdrive, room", AudioSourceKind.GUITAR, drive)
        run("full band, clean lead", AudioSourceKind.FULL_SONG, band)
        run("full band, overdrive + room", AudioSourceKind.FULL_SONG, bandDrive)
        println("detector comparison (note F1, onset within a 16th):")
        for (r in rows) println("  ${r.first}: classic ${"%.3f".format(r.second)} → basic-pitch ${"%.3f".format(r.third)}")
        for (r in rows) assertTrue(r.third > r.second - 0.03, r.first)
        assertTrue(rows.sumOf { it.third - it.second } / rows.size > 0.03, "basic-pitch is better on average")
    }
}
