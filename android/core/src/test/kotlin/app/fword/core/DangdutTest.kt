package app.fword.core

import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** Same cases as DangdutTests.swift: the Dangdut genre's chords, melodic traits and link rules. */
class DangdutTest {
    private val generator = LocalMelodyGenerator()
    private val aMinor = MusicKey(9, KeyMode.MINOR)

    private fun request(difficulty: Difficulty = Difficulty.INTERMEDIATE, scale: ScaleType = ScaleType.HARMONIC_MINOR,
                        mode: KeyMode = KeyMode.MINOR, seed: Long = 1, bars: Int = 8) =
        GenerationRequest(genre = Genre.DANGDUT, mood = Mood.EMOTIONAL, style = MelodyStyle.MAIN_MELODY, key = MusicKey(9, mode),
            scale = scale, tempo = 124, bars = bars, difficulty = difficulty, seed = seed)

    private fun isMordent(a: NoteEvent, b: NoteEvent, c: NoteEvent) =
        a.pitch == c.pitch && a.duration == Ticks.SIXTEENTH && b.duration == Ticks.SIXTEENTH &&
            a.end == b.start && b.end == c.start && abs(b.pitch - a.pitch) <= 3 && b.pitch != a.pitch

    /** A held note on the beat split into note, neighbour, note: sixteenth, sixteenth, the rest. */
    private fun mordents(notes: List<NoteEvent>) = (2 until notes.size).count { isMordent(notes[it - 2], notes[it - 1], notes[it]) }

    private fun planned(r: GenerationRequest) = LocalMelodyGenerator.plannedChords(r).map { it.symbol }

    @Test fun chordsAreTheDangdutCadence() {
        val symbols = generator.generate(request(bars = 16)).composition.chords.map { it.symbol }
        assertEquals("Am", symbols.first())
        assertEquals("Am", symbols.last())
        assertTrue("E7" in symbols, "$symbols")
        assertTrue("Dm" in symbols, "$symbols")
        assertTrue(symbols.toSet().all { it in setOf("Am", "Dm", "E7", "F") }, "$symbols")
        assertEquals(listOf("Am", "Dm", "E7", "Am"), planned(request(bars = 4)))
        // In natural minor and minor pentatonic the dominant is still major with its seventh.
        for (scale in listOf(ScaleType.MINOR, ScaleType.MINOR_PENTATONIC)) assertTrue("E7" in planned(request(scale = scale, bars = 4)))
        assertEquals(listOf("A", "D", "E7", "A"), planned(request(scale = ScaleType.MAJOR, mode = KeyMode.MAJOR, bars = 4)))
        // Other genres keep their own chords (no seventh on V).
        assertFalse("E7" in planned(request(bars = 4).copy(genre = Genre.ROCK)))
    }

    @Test fun melodyUsesTheAugmentedSecondAndCengkok() {
        var augmentedSeconds = 0
        var mordents = 0
        var leadingTones = 0
        for (seed in 1..30) {
            val c = generator.generate(request(seed = seed.toLong())).composition
            leadingTones += c.notes.count { mod12(it.pitch - 9) == 11 }
            for ((a, b) in c.notes.zipWithNext()) {
                // F and G# in A minor: the step from the sixth to the leading tone.
                if (abs(a.pitch - b.pitch) == 3 && mod12(minOf(a.pitch, b.pitch) - 9) == 8) augmentedSeconds++
            }
            mordents += mordents(c.notes)
        }
        assertTrue(augmentedSeconds > 10, "$augmentedSeconds")
        assertTrue(leadingTones > 30, "$leadingTones")
        assertTrue(mordents > 10, "$mordents")
    }

    @Test fun cengkokIsPlayedAsHammerOnAndPullOff() {
        var checked = 0
        for (seed in 1..20) {
            val notes = generator.generate(request(Difficulty.ADVANCED, seed = seed.toLong())).composition.notes
            for (i in 2 until notes.size) {
                val a = notes[i - 2]
                val b = notes[i - 1]
                val c = notes[i]
                if (!isMordent(a, b, c) || (b.technique != Technique.HAMMER_ON && b.technique != Technique.PULL_OFF)) continue
                assertEquals(if (b.pitch > a.pitch) Technique.HAMMER_ON else Technique.PULL_OFF, b.technique)
                // The mapper may drop the return if it cannot be played on the same string.
                val back = if (c.pitch > b.pitch) Technique.HAMMER_ON else Technique.PULL_OFF
                assertTrue(c.technique == back || c.technique == Technique.NORMAL, "${c.technique}")
                val pa = a.position
                val pb = b.position
                if (pa != null && pb != null) assertEquals(pa.string, pb.string)
                checked++
            }
        }
        assertTrue(checked > 10, "$checked")
    }

    @Test fun beginnerGetsNoOrnamentsAndEverySettingIsValid() {
        for (seed in 1..20) {
            val c = generator.generate(request(Difficulty.BEGINNER, seed = seed.toLong())).composition
            assertEquals(0, mordents(c.notes))
            assertFalse(c.notes.any { it.duration < Ticks.EIGHTH })
        }
        for (difficulty in Difficulty.entries) for (scale in ScaleType.entries) for ((i, mood) in Mood.entries.withIndex()) {
            val r = request(difficulty, scale, scale.impliedMode, seed = i + 1L).copy(mood = mood)
            val c = generator.generate(r).composition
            assertTrue(CompositionValidator().validate(c).isValid)
            assertEquals(Genre.DANGDUT, c.genre)
        }
    }

    @Test fun cengkokIsADangdutHabit() {
        // A neutral melody can contain the figure by chance (an eighth split into two sixteenths
        // around a neighbour), so compare how often it comes, over the same seeds.
        fun perSong(genre: Genre) = (1..10).sumOf { seed ->
            mordents(generator.generate(request(Difficulty.PROFESSIONAL, seed = seed.toLong()).copy(genre = genre)).composition.notes)
        } / 10.0
        val dangdut = perSong(Genre.DANGDUT)
        val others = Genre.entries.filter { it != Genre.DANGDUT }.map { perSong(it) }
        println("cengkok per song: dangdut $dangdut, others ${others.average()} (max ${others.max()})")
        assertTrue(dangdut > 3 * others.average(), "dangdut $dangdut, others $others")
    }

    @Test fun theUsersShortsLinkFindsDangdut() {
        // The reply YouTube's oEmbed gave for the link the user tested (title and channel only).
        val src = assertIs<LinkSource.Result.Ok>(LinkSource.identify("https://youtube.com/shorts/0Q1UBy6c1DE?is=rxnZhuXYgBvBlyTN")).source
        assertEquals("https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fyoutube.com%2Fshorts%2F0Q1UBy6c1DE%3Fis%3DrxnZhuXYgBvBlyTN", src.oembedURL)
        val json = """{"title":"99% Mirip ORI, Melodi Tengah Lagu \u0022SELAMAT MALAM\u0022 Evi Tamala ini mudah untuk di tiru","author_name":"MELODI CINTA Channel","type":"video"}"""
        val meta = assertNotNull(LinkMetadata.parseOEmbed(json, src))
        val s = LinkStyleMatcher.suggest(meta, null)
        assertEquals(Genre.DANGDUT, s.genre)
        assertEquals(MelodyStyle.MAIN_MELODY, s.style)
        assertEquals(aMinor, s.key)
        assertEquals(ScaleType.HARMONIC_MINOR, s.scale)
        assertEquals(124, s.tempo)
        assertTrue(s.reasons[0].startsWith("Title: “evi tamala” → Genre: Dangdut"), s.reasons[0])
        val r = s.appliedTo(GenerationRequest())
        assertEquals(Genre.DANGDUT, r.genre)
        assertEquals("Am", LocalMelodyGenerator.plannedChords(r).first().symbol)
    }

    @Test fun dangdutWordsAndArtists() {
        val koplo = LinkStyleMatcher.suggest(null, "dangdut koplo santai")
        assertEquals(Genre.DANGDUT, koplo.genre)
        assertEquals(Mood.PEACEFUL, koplo.mood)
        assertTrue(koplo.reasons[0].startsWith("Your description: “dangdut koplo” → Genre: Dangdut"), koplo.reasons[0])
        val sad = LinkStyleMatcher.suggest(LinkMetadata("YouTube", "Rhoma Irama - Begadang (cover melodi)", null, "https://youtu.be/x"), "sedih")
        assertEquals(Genre.DANGDUT, sad.genre)
        assertEquals(Mood.SAD, sad.mood)
        assertEquals(aMinor, sad.key)
        // "Melayu" alone (pop Melayu is pop) does not make a song dangdut.
        assertNotEquals(Genre.DANGDUT, LinkStyleMatcher.suggest(null, "pop melayu").genre)
    }
}
