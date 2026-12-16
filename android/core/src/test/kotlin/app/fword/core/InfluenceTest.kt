package app.fword.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Mirrors InfluenceTests.swift: valid output everywhere, and each preset changes the phrasing as described. */
class InfluenceTest {
    private val generator = LocalMelodyGenerator()

    class Stats {
        var notes = 0; var fast = 0; var sextuplets = 0; var triplets = 0; var gaps = 0; var bigBends = 0; var bends = 0
        var enclosures = 0; var repeats = 0; var outOfScaleFast = 0
        fun share(x: Int) = if (notes == 0) 0.0 else x.toDouble() / notes
    }

    private fun stats(base: GenerationRequest, influence: PlayerInfluence?, seeds: LongRange = 1L..30L): Stats {
        val s = Stats()
        for (seed in seeds) {
            val r = base.copy(influence = influence, seed = seed)
            val c = generator.generate(r).composition
            val scale = Scale(r.key.tonic, r.scale)
            val sounding = c.notes.map { it.pitch + (it.bendSemitones ?: 0.0).toInt() }
            s.notes += c.notes.size
            for ((i, n) in c.notes.withIndex()) {
                if (n.duration <= Ticks.SIXTEENTH) { s.fast++; if (!scale.contains(sounding[i])) s.outOfScaleFast++ }
                if (n.duration == 8) s.sextuplets++
                if (n.duration == Ticks.EIGHTH_TRIPLET) s.triplets++
                if (n.technique == Technique.BEND) { s.bends++; if ((n.bendSemitones ?: 0.0) >= 3) s.bigBends++ }
                if (i > 0 && n.start > c.notes[i - 1].end) s.gaps++
                if (i >= 2 && n.start % c.timeSignature.pulseTicks == 0) {
                    val a = sounding[i - 2]; val b = sounding[i - 1]; val t = sounding[i]
                    if (a - t in 1..2 && b == t - 1 && c.notes[i - 1].end == n.start) s.enclosures++
                }
                if (i >= 5 && sounding.subList(i - 5, i - 2) == sounding.subList(i - 2, i + 1) && sounding.subList(i - 2, i + 1).toSet().size == 3 &&
                    c.notes.subList(i - 5, i + 1).all { it.duration <= Ticks.SIXTEENTH }) s.repeats++
            }
        }
        return s
    }

    private fun suggested(influence: PlayerInfluence, difficulty: Difficulty) =
        influence.applySuggestions(GenerationRequest(key = MusicKey(9, KeyMode.MINOR), bars = 8, difficulty = difficulty)).copy(influence = null)

    @Test fun everyInfluenceIsValidAtEveryDifficultyAndSetting() {
        var seed = 100L
        for (influence in PlayerInfluence.entries) for (difficulty in Difficulty.entries) for (scale in listOf<ScaleType?>(null) + ScaleType.entries) {
            seed++
            var r = influence.applySuggestions(GenerationRequest(
                key = MusicKey((seed % 12).toInt(), KeyMode.MINOR), timeSignature = TimeSignature.presets[(seed % 4).toInt()],
                bars = listOf(4, 8, 16, 12)[(seed % 4).toInt()], difficulty = difficulty, tuning = Tuning.presets[(seed % 4).toInt()], capo = (seed % 4).toInt()))
            if (scale != null) r = r.copy(scale = scale, guitarType = GuitarType.entries[(seed % 5).toInt()])
            r = r.copy(seed = seed)
            assertEquals(influence, r.influence)
            val c = generator.generate(r).composition
            val report = CompositionValidator().validate(c)
            assertTrue(report.isValid, "$influence $difficulty ${r.scale}: ${report.errors.map { it.message }}")
            assertFalse(c.notes.isEmpty())
            if (difficulty == Difficulty.BEGINNER) assertFalse(c.notes.any { it.technique == Technique.BEND })
        }
    }

    @Test fun suggestionsKeepTheUsersTonicLengthAndDifficulty() {
        val base = GenerationRequest(key = MusicKey(2, KeyMode.MAJOR), bars = 16, difficulty = Difficulty.ADVANCED, tuning = Tuning.DROP_D, capo = 3)
        for (influence in PlayerInfluence.entries) {
            val r = influence.applySuggestions(base)
            assertEquals(2, r.key.tonic)
            assertEquals(influence.suggested.mode, r.key.mode)
            assertEquals(16, r.bars)
            assertEquals(Difficulty.ADVANCED, r.difficulty)
            assertEquals(Tuning.DROP_D, r.tuning)
            assertEquals(3, r.capo)
            assertEquals(r.key.mode, r.scale.impliedMode, "$influence: scale fits the key")
        }
    }

    @Test fun progShredPlaysMoreFastScaleSequences() {
        val base = suggested(PlayerInfluence.PROG_SHRED, Difficulty.PROFESSIONAL)
        val plain = stats(base, null); val styled = stats(base, PlayerInfluence.PROG_SHRED)
        assertTrue(styled.share(styled.fast) > plain.share(plain.fast) + 0.1)
        assertTrue(styled.share(styled.fast) > 0.7)
        assertTrue(styled.outOfScaleFast.toDouble() / styled.fast < 0.01, "runs stay in harmonic minor")
    }

    @Test fun cascadingPentatonicUsesSextupletRunsInsideTheScale() {
        val base = suggested(PlayerInfluence.CASCADING_PENTATONIC, Difficulty.ADVANCED)
        val plain = stats(base, null); val styled = stats(base, PlayerInfluence.CASCADING_PENTATONIC)
        assertEquals(0, plain.sextuplets)
        assertTrue(styled.share(styled.sextuplets) > 0.2, "sextuplets ${styled.share(styled.sextuplets)}")
        assertTrue(styled.outOfScaleFast.toDouble() / styled.fast < 0.1, "fast runs are pentatonic")
    }

    @Test fun psychedelicBluesBendsBigAndOften() {
        val base = suggested(PlayerInfluence.PSYCHEDELIC_BLUES, Difficulty.ADVANCED)
        val plain = stats(base, null); val styled = stats(base, PlayerInfluence.PSYCHEDELIC_BLUES)
        assertEquals(0, plain.bigBends)
        assertTrue(styled.bigBends > 30, "step-and-a-half bends: ${styled.bigBends}")
        assertTrue(styled.share(styled.bends) > plain.share(plain.bends))
    }

    @Test fun jazzGospelUsesTripletsAndEnclosures() {
        val base = suggested(PlayerInfluence.JAZZ_GOSPEL, Difficulty.ADVANCED)
        val plain = stats(base, null); val styled = stats(base, PlayerInfluence.JAZZ_GOSPEL)
        assertTrue(styled.share(styled.triplets) > plain.share(plain.triplets) + 0.1)
        assertTrue(styled.enclosures > plain.enclosures + 10, "enclosures ${styled.enclosures} vs ${plain.enclosures}")
    }

    @Test fun bluesPopSoulLeavesMoreSpace() {
        val base = suggested(PlayerInfluence.BLUES_POP_SOUL, Difficulty.INTERMEDIATE)
        val plain = stats(base, null); val styled = stats(base, PlayerInfluence.BLUES_POP_SOUL)
        assertTrue(styled.share(styled.gaps) > plain.share(plain.gaps) + 0.05)
        assertTrue(styled.notes < plain.notes)
    }

    @Test fun modernBluesRockRepeatsFastPatterns() {
        val base = suggested(PlayerInfluence.MODERN_BLUES_ROCK, Difficulty.ADVANCED)
        val plain = stats(base, null); val styled = stats(base, PlayerInfluence.MODERN_BLUES_ROCK)
        assertTrue(styled.repeats > plain.repeats + 20, "repeats ${styled.repeats} vs ${plain.repeats}")
    }

    @Test fun influenceIsOptionalInSavedRequestsAndSentAsAnIdOnly() {
        val withInfluence = FWordJson.encodeToString(GenerationRequest.serializer(), GenerationRequest(influence = PlayerInfluence.JAZZ_GOSPEL))
        val obj = FWordJson.parseToJsonElement(withInfluence).jsonObject
        assertTrue("influence" in obj)
        val old = JsonObject(obj - "influence").toString()
        assertNull(FWordJson.decodeFromString(GenerationRequest.serializer(), old).influence)

        val r = PlayerInfluence.PROG_SHRED.applySuggestions(GenerationRequest())
        assertEquals(PlayerInfluence.PROG_SHRED, FWordJson.decodeFromString(GenerationRequest.serializer(), FWordJson.encodeToString(GenerationRequest.serializer(), r)).influence)
        val json = FWordJson.encodeToString(AIContract.Request.serializer(), AIContract.Request.from(r))
        assertTrue(""""influence":"progShred"""" in json)
        assertFalse("Petrucci" in json, "no player name goes to the AI server")
        assertFalse("influence" in FWordJson.encodeToString(AIContract.Request.serializer(), AIContract.Request.from(GenerationRequest())))
    }
}
