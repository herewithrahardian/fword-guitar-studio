package app.fword.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue

class GeneratorTest {
    private val generator = LocalMelodyGenerator()

    private fun assertSound(c: Composition) {
        val report = CompositionValidator().validate(c)
        assertTrue(report.isValid, report.errors.joinToString("\n") { it.message })
        assertFalse(c.notes.isEmpty())
        for ((a, b) in c.notes.zipWithNext()) assertTrue(a.end <= b.start, "monophonic")
        assertEquals(c.barCount, c.sections.sumOf { it.barCount }, "sections cover the song")
    }

    @Test fun everyGenreMoodStyleCombination() {
        var seed = 1L
        for (genre in Genre.entries) for (mood in Mood.entries) for (style in MelodyStyle.entries) {
            seed++
            val s = seed.toInt()
            val req = GenerationRequest(
                genre = genre, mood = mood, style = style,
                key = MusicKey((seed % 12).toInt(), if (mood.prefersMinor) KeyMode.MINOR else KeyMode.MAJOR),
                scale = ScaleType.entries[s % ScaleType.entries.size], tempo = 40 + (seed * 37 % 181).toInt(),
                timeSignature = TimeSignature.presets[s % 4], bars = listOf(4, 8, 16, 32)[s % 4],
                difficulty = Difficulty.entries[s % 4], guitarType = GuitarType.entries[s % 5],
                tuning = Tuning.presets[s % 4], capo = (seed % 5).toInt(), seed = seed,
            )
            assertSound(generator.generate(req).composition)
        }
    }

    @Test fun customLengthsAndExtremeTempos() {
        for (bars in listOf(1, 3, 5, 7, 9, 12, 20, 33, 64)) for (tempo in listOf(40, 220)) {
            val r = generator.generate(GenerationRequest(tempo = tempo, bars = bars, seed = (bars * 1000 + tempo).toLong()))
            assertSound(r.composition)
            assertEquals(bars, r.composition.barCount)
        }
    }

    @Test fun capoUpToTwelveAndCustomTuning() {
        for (capo in 0..12) assertSound(generator.generate(GenerationRequest(difficulty = Difficulty.BEGINNER, capo = capo, seed = capo + 99L)).composition)
        assertSound(generator.generate(GenerationRequest(tuning = Tuning.custom(listOf(38, 43, 50, 55, 59, 62)), seed = 5)).composition)
    }

    @Test fun seedIsDeterministicAndSeedsDiffer() {
        val a = generator.generate(GenerationRequest(seed = 42)).composition
        val b = generator.generate(GenerationRequest(seed = 42)).composition
        val c = generator.generate(GenerationRequest(seed = 43)).composition
        assertEquals(a.notes.map { it.pitch }, b.notes.map { it.pitch })
        assertEquals(a.notes.map { it.start }, b.notes.map { it.start })
        assertNotEquals(a.notes.map { it.pitch }, c.notes.map { it.pitch })
    }

    @Test fun labelledAsLocalNotAI() {
        val c = generator.generate(GenerationRequest(seed = 1)).composition
        assertFalse(c.source.isCloudAI)
        assertTrue(c.source.label.contains("Local"))
    }

    @Test fun melodyStaysInKeyMostly() {
        for (seed in 1L..20L) {
            val c = generator.generate(GenerationRequest(key = MusicKey(7, KeyMode.MAJOR), scale = ScaleType.MAJOR, seed = seed)).composition
            val scale = Scale(7, ScaleType.MAJOR)
            val inKey = c.notes.count { scale.contains(it.pitch + (it.bendSemitones ?: 0.0).toInt()) }
            assertTrue(inKey.toDouble() / c.notes.size >= 0.9)
        }
    }

    @Test fun defaultScaleIsSevenNoteMinor() {
        assertEquals(ScaleType.MINOR, GenerationRequest().scale)
    }

    /** Pentatonic choices walk their parent scale: extra degrees only as short, off-downbeat passing tones. */
    @Test fun pentatonicGetsWeakBeatPassingTones() {
        var passingTotal = 0
        for (type in listOf(ScaleType.MINOR_PENTATONIC, ScaleType.MAJOR_PENTATONIC)) for (seed in 1L..20L) {
            val req = GenerationRequest(genre = Genre.POP, mood = Mood.EMOTIONAL, style = MelodyStyle.MAIN_MELODY,
                key = MusicKey(9, type.impliedMode), scale = type, seed = seed)
            val result = generator.generate(req)
            val c = result.composition
            val penta = Scale(9, type)
            val outside = c.notes.filter { !penta.contains(it.pitch + (it.bendSemitones ?: 0.0).toInt()) }
            for (n in outside) {
                assertTrue(n.start % c.timeSignature.measureTicks != 0, "no passing tone on a downbeat (seed $seed)")
                assertTrue(n.duration <= Ticks.QUARTER, "passing tones are short (seed $seed)")
            }
            assertTrue(outside.size.toDouble() / c.notes.size < 0.25, "seed $seed")
            assertFalse(result.warnings.any { it.contains("outside") }, "seed $seed")
            passingTotal += outside.size
        }
        assertTrue(passingTotal > 40, "passing tones actually occur ($passingTotal)")
    }

    /** Natural minor uses a major dominant: the raised seventh appears over V. */
    @Test fun naturalMinorDominantUsesLeadingTone() {
        var leadingTones = 0
        for (seed in 1L..20L) {
            val req = GenerationRequest(genre = Genre.POP, mood = Mood.EMOTIONAL, style = MelodyStyle.MAIN_MELODY,
                key = MusicKey(4, KeyMode.MINOR), scale = ScaleType.MINOR, bars = 16, seed = seed)
            val c = generator.generate(req).composition
            val sounding = c.notes.map { it.pitch + (it.bendSemitones ?: 0.0).toInt() }
            leadingTones += sounding.count { it % 12 == 3 }
            val natural = Scale(4, ScaleType.MINOR)
            assertTrue(sounding.count { natural.contains(it) }.toDouble() / sounding.size >= 0.8)
        }
        assertTrue(leadingTones > 10, "leading tones: $leadingTones")
    }

    @Test fun beginnerIsSimpler() {
        var beginner = 0.0; var pro = 0.0
        for (seed in 1L..10L) {
            val b = generator.generate(GenerationRequest(difficulty = Difficulty.BEGINNER, seed = seed)).composition
            val p = generator.generate(GenerationRequest(style = MelodyStyle.GUITAR_SOLO, difficulty = Difficulty.PROFESSIONAL, seed = seed)).composition
            beginner += b.notes.size.toDouble() / b.barCount
            pro += p.notes.size.toDouble() / p.barCount
            assertTrue(b.notes.all { (it.position?.fret ?: 0) + b.capo <= 12 })
            assertFalse(b.notes.any { it.technique == Technique.BEND })
        }
        assertTrue(beginner < pro)
    }

    @Test fun sectionStructure() {
        assertEquals(listOf(SectionKind.INTRO, SectionKind.VERSE, SectionKind.PRE_CHORUS, SectionKind.CHORUS, SectionKind.BRIDGE, SectionKind.OUTRO),
            SectionPlanner.plan(16, MelodyStyle.MAIN_MELODY).map { it.kind })
        assertEquals(listOf(SectionKind.INTRO, SectionKind.VERSE, SectionKind.PRE_CHORUS, SectionKind.CHORUS, SectionKind.GUITAR_SOLO, SectionKind.OUTRO),
            SectionPlanner.plan(32, MelodyStyle.GUITAR_SOLO).map { it.kind })
        assertEquals(listOf(SectionKind.VERSE), SectionPlanner.plan(4, MelodyStyle.MAIN_MELODY).map { it.kind })
    }

    @Test fun requestValidation() {
        for (r in listOf(GenerationRequest(tempo = 30), GenerationRequest(tempo = 221), GenerationRequest(bars = 0), GenerationRequest(capo = 13))) {
            assertFailsWith<GenerationRequest.Problem> { generator.generate(r) }
        }
    }

    @Test fun jsonRoundTrip() {
        val c = generator.generate(GenerationRequest(seed = 8)).composition
        val back = Composition.fromJson(c.toJson())
        assertEquals(c, back)
        val withoutDetail = Composition.fromJson(c.copy(sourceDetail = null).toJson().replace(Regex(",?\"sourceDetail\":null"), ""))
        assertEquals(null, withoutDetail.sourceDetail)
    }
}
