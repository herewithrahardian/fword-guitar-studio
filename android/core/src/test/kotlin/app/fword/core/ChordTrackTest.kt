package app.fword.core

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Mirrors FWordCoreTests/ChordTrackTests.swift: the two cores must agree. */
class ChordTrackTest {
    private val cMajor = MusicKey(0, KeyMode.MAJOR)
    private val aMinor = MusicKey(9, KeyMode.MINOR)
    private val fourFour = TimeSignature.FOUR_FOUR

    private fun info(s: String) = assertNotNull(ChordInfo.of(s), s)

    // MARK: Model

    @Test fun songsSavedWithoutChordsStillOpen() {
        val c = Composition.blank(title = "Old").copy(chords = listOf(ChordEvent(start = 0, duration = 192, symbol = "Am")))
        val json = FWordJson.parseToJsonElement(c.toJson()).jsonObject
        assertNotNull(json["chords"])
        val old = Composition.fromJson(JsonObject(json - "chords").toString())
        assertEquals(emptyList(), old.chords)
        assertEquals(listOf("Am"), Composition.fromJson(c.toJson()).chords.map { it.symbol })
    }

    @Test fun chordInfoSuffixBassAndTransposition() {
        val am7g = info("Am7/G")
        assertEquals("m7", am7g.suffix)
        assertEquals("G", am7g.bassName)
        assertEquals(setOf(9, 0, 4, 7), am7g.pitchClasses)
        assertEquals("Cm7/Bb", am7g.transposed(3, cMajor))
        assertEquals("F", info("G").transposed(-2, MusicKey(10, KeyMode.MAJOR)))
        assertEquals("F7", info("E7").transposed(1, MusicKey(10, KeyMode.MINOR)))
        assertNull(ChordInfo.of("H7"))
    }

    @Test fun chordRootsAreSpelledForTheKey() {
        assertEquals("Bb", ChordSpelling.rootName(10, cMajor))
        assertEquals("G#", ChordSpelling.rootName(8, aMinor))
        assertEquals("C#", ChordSpelling.rootName(1, MusicKey(2, KeyMode.MINOR)))
        assertEquals("F#", ChordSpelling.rootName(6, MusicKey(2, KeyMode.MAJOR)))
        assertEquals("Eb", ChordSpelling.rootName(3, MusicKey(3, KeyMode.MAJOR)))
    }

    // MARK: Chord pad

    @Test fun diatonicPadsAndRomanNumerals() {
        val major = ChordPad.diatonic(cMajor, ScaleType.MAJOR)
        assertEquals(listOf("C", "Dm", "Em", "F", "G", "Am", "Bdim"), major.map { it.symbol })
        assertEquals(listOf("I", "ii", "iii", "IV", "V", "vi", "vii°"), major.map { it.roman })
        val minor = ChordPad.diatonic(aMinor, ScaleType.MINOR)
        assertEquals(listOf("Am", "Bdim", "C", "Dm", "E", "F", "G"), minor.map { it.symbol })
        assertEquals(listOf("i", "ii°", "bIII", "iv", "V", "bVI", "bVII"), minor.map { it.roman })
        assertEquals(listOf("Cmaj7", "Dm7", "Em7", "Fmaj7", "G7", "Am7", "Bm7b5"), ChordPad.diatonic(cMajor, ScaleType.MAJOR, sevenths = true).map { it.symbol })
        assertEquals(listOf("Dm", "Em", "F", "G", "Am", "Bdim", "C"), ChordPad.diatonic(MusicKey(2, KeyMode.MINOR), ScaleType.DORIAN).map { it.symbol })
        assertEquals("C", ChordPad.diatonic(cMajor, ScaleType.MAJOR_PENTATONIC).first().symbol)
        for (pad in ChordPad.borrowed(cMajor, ScaleType.MAJOR) + ChordPad.borrowed(aMinor, ScaleType.MINOR)) {
            assertNotNull(ChordInfo.of(pad.symbol), pad.symbol)
        }
    }

    @Test fun romanNumeralsResolve() {
        assertEquals("Bb", ChordPad.resolve("bVII", cMajor))
        assertEquals("Dm7", ChordPad.resolve("ii7", cMajor))
        assertEquals("Gmaj7", ChordPad.resolve("Imaj7", MusicKey(7, KeyMode.MAJOR)))
        assertEquals("Bm7b5", ChordPad.resolve("iiø7", aMinor))
        assertEquals("E7", ChordPad.resolve("V7", aMinor))
        assertEquals("Bb", ChordPad.resolve("bII", aMinor))
        assertEquals("Fm", ChordPad.resolve("iv", cMajor))
        assertNull(ChordPad.resolve("X", cMajor))
        for (mode in listOf(KeyMode.MAJOR, KeyMode.MINOR)) {
            for (preset in ChordPad.presets(mode)) for (r in preset.romans) {
                assertNotNull(ChordPad.resolve(r, MusicKey(4, mode)), "${preset.name}: $r")
            }
        }
    }

    @Test fun romanNumeralOfAnyChord() {
        assertEquals("vi", ChordPad.romanOf("Am", cMajor))
        assertEquals("bVII", ChordPad.romanOf("Bb", cMajor))
        assertEquals("III7", ChordPad.romanOf("E7", cMajor))
        assertEquals("ii7", ChordPad.romanOf("Dm7", cMajor))
        assertEquals("viiø7", ChordPad.romanOf("Bm7b5", cMajor))
        assertEquals("V", ChordPad.romanOf("G/B", cMajor))
        assertEquals("IVsus2", ChordPad.romanOf("Fsus2", cMajor))
        assertEquals("iv6", ChordPad.romanOf("Fm6", cMajor))
        assertEquals("VII", ChordPad.romanOf("G#", aMinor), "numerals count from the major scale")
        assertEquals("V7", ChordPad.romanOf("E7", aMinor))
        assertEquals("bVI", ChordPad.romanOf("F", aMinor))
        assertNull(ChordPad.romanOf("nope", cMajor))
        for (key in listOf(cMajor, aMinor, MusicKey(3, KeyMode.MAJOR), MusicKey(6, KeyMode.MINOR))) {
            for (scale in listOf(ScaleType.MAJOR, ScaleType.MINOR, ScaleType.DORIAN, ScaleType.HARMONIC_MINOR)) {
                if (scale.impliedMode != key.mode) continue
                for (pad in ChordPad.diatonic(key, scale) + ChordPad.diatonic(key, scale, sevenths = true)) {
                    assertEquals(pad.roman, ChordPad.romanOf(pad.symbol, key), "${pad.symbol} in ${key.displayName} $scale")
                }
            }
        }
    }

    @Test fun modesKeepTheirNoteNames() {
        assertEquals(listOf("Am", "Bm", "C", "D", "Em", "F#dim", "G"), ChordPad.diatonic(aMinor, ScaleType.DORIAN).map { it.symbol })
        assertEquals("E#dim", ChordPad.diatonic(MusicKey(6, KeyMode.MINOR), ScaleType.HARMONIC_MINOR).last().symbol)
        assertEquals("F#", ChordPad.resolve("#IV", cMajor))
        assertEquals("Eb", ChordPad.diatonic(MusicKey(5, KeyMode.MAJOR), ScaleType.MIXOLYDIAN)[6].symbol)
    }

    @Test fun progressionMovesWithTheKey() {
        val p = ChordProgression(listOf("C", "G/B", "Am7", "Bb", "what"), barsPerChord = 2)
        val d = p.transposed(cMajor, MusicKey(2, KeyMode.MAJOR))
        assertEquals(listOf("D", "A/C#", "Bm7", "C", "what"), d.symbols)
        assertEquals(2, d.barsPerChord)
        assertEquals(listOf("B", "F#/A#", "G#m7", "A"), p.transposed(cMajor, MusicKey(11, KeyMode.MAJOR)).symbols.take(4))
        assertEquals(listOf("Em", "B7"), ChordProgression(listOf("Am", "E7")).transposed(aMinor, MusicKey(4, KeyMode.MINOR)).symbols)
        assertEquals(listOf("G#dim", "A#", "D/F#"), ChordProgression(listOf("F#dim", "G#", "C/E")).transposed(aMinor, MusicKey(11, KeyMode.MINOR)).symbols)
    }

    @Test fun progressionIsReadBackFromTheChordTrack() {
        val a = ChordPad.layout(listOf("Am", "F", "C", "G"), 2, 32, fourFour)
        assertEquals(ChordProgression(listOf("Am", "F", "C", "G"), 2), ChordProgression.reading(a, 32, fourFour))
        val b = ChordPad.layout(listOf("C", "C", "G"), 1, 6, fourFour)
        assertEquals(listOf("C", "C", "G"), ChordProgression.reading(b, 6, fourFour)?.symbols)
        val c = ChordPad.layout(listOf("C", "Am", "F", "G"), 1, 8, fourFour).toMutableList()
        c[c.size - 1] = c.last().copy(symbol = "C")
        assertEquals(listOf("C", "Am", "F", "G", "C", "Am", "F"), ChordProgression.reading(c, 8, fourFour)?.symbols)
        val d = ChordPad.layout(listOf("C", "Am", "F", "G", "Em", "Dm"), 1, 6, fourFour)
        assertEquals(listOf("C", "Am", "F", "G", "Em", "Dm"), ChordProgression.reading(d, 6, fourFour)?.symbols)
        val twenty = listOf("C", "Dm", "Em", "F", "G", "Am", "Bdim", "C7", "D7", "E7", "F7", "G7", "A7", "B7", "Cm", "Dm7", "Em7", "Fmaj7", "G6", "Am7")
        assertNull(ChordProgression.reading(ChordPad.layout(twenty, 1, 20, fourFour), 20, fourFour), "20 different bars do not fit a 16-chord progression")
        val half = listOf(ChordEvent(start = 0, duration = 96, symbol = "C"), ChordEvent(start = 96, duration = 96, symbol = "G"))
        assertNull(ChordProgression.reading(half, 1, fourFour))
        assertNull(ChordProgression.reading(emptyList(), 4, fourFour))
        val song = LocalMelodyGenerator().generate(GenerationRequest(bars = 8, seed = 3)).composition
        val read = assertNotNull(ChordProgression.reading(song.chords, 8, song.timeSignature))
        assertEquals(song.chords.map { it.symbol }, ChordPad.layout(read.symbols, read.barsPerChord, 8, song.timeSignature).map { it.symbol })
    }

    @Test fun chordPerBar() {
        val ev = ChordPad.layout(listOf("C", "G"), 2, 5, fourFour)
        assertEquals(listOf("C", "C", "G", "G", "C"), ChordPad.symbolsPerBar(ev, 5, fourFour))
        assertEquals(emptyList(), ChordPad.symbolsPerBar(emptyList(), 3, fourFour))
    }

    @Test fun progressionLayoutRepeatsAndMerges() {
        val ev = ChordPad.layout(listOf("C", "G"), 2, 6, fourFour)
        assertEquals(listOf("C", "G", "C"), ev.map { it.symbol })
        assertEquals(listOf(0, 384, 768), ev.map { it.start })
        assertEquals(listOf(384, 384, 384), ev.map { it.duration })
        assertEquals(listOf(384, 192), ChordPad.layout(listOf("Am", "Am", "F"), 1, 3, fourFour).map { it.duration })
    }

    @Test fun chordScaleBorrowsNotesWithTheSameLetter() {
        val eb = ChordScale(info("Eb"), cMajor, ScaleType.MAJOR)
        assertEquals(mapOf(4 to 3, 11 to 10), eb.alterations)
        assertEquals(63, eb.fit(64))
        assertEquals(67, eb.fit(67))
        assertEquals(8, ChordScale(info("E7"), aMinor, ScaleType.MINOR).alterations[7])
        assertTrue(ChordScale(info("F"), cMajor, ScaleType.MAJOR).alterations.isEmpty())
    }

    @Test fun padVoicingIsCloseAndLeadsSmoothly() {
        val c = PadVoicer.voice(info("C"), null)
        assertEquals(36, c.first())
        assertEquals(setOf(0, 4, 7), c.drop(1).map { it % 12 }.toSet())
        val f = PadVoicer.voice(info("F/C"), c)
        assertEquals(36, f.first(), "slash bass")
        assertTrue(PadVoicer.distance(f.drop(1), c.drop(1)) <= 4)
        val big = PadVoicer.voice(info("C13"), null)
        assertTrue(big.size <= 5)
        assertTrue(big.drop(1).all { it in PadVoicer.upperRange.first..(PadVoicer.upperRange.last + 2) })
    }

    // MARK: Generator

    @Test fun generatorWritesItsChordsAndPlannedChordsMatch() {
        val req = GenerationRequest(genre = Genre.POP, mood = Mood.HAPPY, style = MelodyStyle.MAIN_MELODY, key = cMajor, scale = ScaleType.MAJOR, bars = 8, seed = 11)
        val c = LocalMelodyGenerator().generate(req).composition
        assertTrue(c.chords.isNotEmpty())
        assertEquals(c.chords.sortedBy { it.start }, c.chords)
        assertEquals(c.totalTicks, c.chords.last().end)
        assertEquals("C", c.chords.last().symbol, "the last bar is the tonic")
        assertEquals(c.chords.map { it.symbol }, LocalMelodyGenerator.plannedChords(req).map { it.symbol })
        val blues = LocalMelodyGenerator().generate(GenerationRequest(genre = Genre.BLUES, key = aMinor, scale = ScaleType.BLUES, bars = 12, seed = 3)).composition
        assertEquals(listOf("A7", "D7", "A7", "D7", "A7", "E7", "D7", "A7"), blues.chords.map { it.symbol })
    }

    @Test fun generatorFollowsTheChosenChords() {
        var onChord = 0
        var strong = 0
        for (seed in 1L..20L) {
            val req = GenerationRequest(genre = Genre.POP, mood = Mood.ROMANTIC, style = MelodyStyle.MAIN_MELODY, key = cMajor, scale = ScaleType.MAJOR, bars = 8,
                chordProgression = ChordProgression(listOf("C", "Am", "Fmaj7", "G7"), 1), seed = seed)
            val c = LocalMelodyGenerator().generate(req).composition
            assertEquals(listOf("C", "Am", "Fmaj7", "G7", "C", "Am", "Fmaj7", "G7"), c.chords.map { it.symbol })
            for (n in c.notes) {
                if (n.start % c.timeSignature.measureTicks != 0) continue
                val chord = info(assertNotNull(c.chordAt(n.start)).symbol)
                strong++
                if (n.pitch % 12 in chord.pitchClasses) onChord++
            }
        }
        assertTrue(onChord.toDouble() / strong > 0.7, "downbeats land on chord tones ($onChord/$strong)")
    }

    @Test fun borrowedChordsBringTheirNotes() {
        for (seed in 1L..20L) {
            val req = GenerationRequest(genre = Genre.ROCK, mood = Mood.ENERGETIC, style = MelodyStyle.MAIN_MELODY, key = cMajor, scale = ScaleType.MAJOR, bars = 8,
                chordProgression = ChordProgression(listOf("C", "Eb", "Bb", "F"), 1), seed = seed)
            val result = LocalMelodyGenerator().generate(req)
            val c = result.composition
            for (n in c.notes) {
                val ch = c.chordAt(n.start) ?: continue
                if (ch.symbol != "Eb" && ch.symbol != "Bb") continue
                val sounding = n.pitch + Math.round(if (n.technique == Technique.BEND) n.bendSemitones ?: 0.0 else 0.0).toInt()
                assertNotEquals(11, sounding % 12, "B natural over ${ch.symbol} (seed $seed)")
                if (ch.symbol == "Eb") assertNotEquals(4, sounding % 12, "E natural over Eb (seed $seed)")
            }
            assertFalse(result.warnings.any { it.contains("outside") }, "borrowed notes are not out of key: ${result.warnings}")
        }
    }

    @Test fun badProgressionsAreRejected() {
        assertFailsWith<GenerationRequest.Problem> { GenerationRequest(chordProgression = ChordProgression(listOf("Hm"))).validate() }
        assertFailsWith<GenerationRequest.Problem> { GenerationRequest(chordProgression = ChordProgression(emptyList())).validate() }
        assertFailsWith<GenerationRequest.Problem> { GenerationRequest(chordProgression = ChordProgression(listOf("C"), 5)).validate() }
        GenerationRequest(chordProgression = ChordProgression(listOf("Asus9", "B11add9", "G/B"), 2)).validate()
    }

    // MARK: Chord change

    private fun song(pitches: List<Int>, chords: List<String>): CompositionEditor {
        val c = Composition.blank(title = "T", key = cMajor, bars = chords.size)
            .let { it.copy(chords = ChordPad.layout(chords, 1, chords.size, fourFour)) }
        val e = CompositionEditor(c)
        for ((i, p) in pitches.withIndex()) e.enterPitch(i * Ticks.QUARTER, p, Ticks.QUARTER)
        return e
    }

    private fun CompositionEditor.pitches() = composition.sortedNotes().map { it.pitch }

    @Test fun chordChangeMovesNotesTheShortestWay() {
        val e = song(listOf(60, 64, 67, 62), listOf("C"))
        val before = e.composition
        val report = e.changeChord(e.composition.chords[0].id, "F")
        // C stays, E->F, G->A (a tie with F, broken upwards like the root C->F), D (scale note) stays.
        assertEquals(listOf(60, 65, 69, 62), e.pitches())
        assertEquals(ChordChangeReport(1, 2), report)
        assertEquals("F", e.composition.chords[0].symbol)
        assertTrue(CompositionValidator().validate(e.composition).isValid)
        for (n in e.composition.notes) {
            val pos = assertNotNull(n.position)
            assertEquals(n.pitch, e.composition.tuning.openPitch(pos.string) + e.composition.capo + pos.fret, "fret re-mapped")
        }
        e.undo()
        assertEquals(before, e.composition, "one undo step")
    }

    @Test fun chordChangeToABorrowedChordAndKeepOption() {
        val e = song(listOf(60, 64, 67, 71), listOf("C"))
        e.changeChord(e.composition.chords[0].id, "Cm")
        assertEquals(listOf(60, 63, 67, 71), e.pitches(), "E->Eb; B is not changed by a Cm triad")
        val b = song(listOf(60, 64, 67, 71), listOf("C"))
        b.changeChord(b.composition.chords[0].id, "Cm7")
        assertEquals(listOf(60, 63, 67, 70), b.pitches(), "Cm7 brings Bb")
        val k = song(listOf(60, 64, 67, 71), listOf("C"))
        k.changeChord(k.composition.chords[0].id, "Am", ChordChangeMelody.KEEP)
        assertEquals(listOf(60, 64, 67, 71), k.pitches())
        assertEquals("Am", k.composition.chords[0].symbol)
    }

    @Test fun chordChangeOnlyTouchesNotesUnderThatChord() {
        val e = song(List(8) { 64 }, listOf("C", "C"))
        assertEquals(1, e.composition.chords.size, "two bars of C are one chord")
        e.addChord(fourFour.measureTicks, "C")
        assertEquals(1, e.composition.chords.size, "the same chord in the middle of a C keeps one chord")
        val f = song(List(8) { 64 }, listOf("C", "G"))
        val r = f.changeChord(f.composition.chords[1].id, "Ab")
        assertEquals(4, r.notesMoved)
        assertEquals(listOf(64, 64, 64, 64, 63, 63, 63, 63), f.pitches())
    }

    @Test fun changeAllMatchingChordsAndProgression() {
        val e = song(List(12) { 67 }, listOf("C", "Em", "C"))
        val r = e.changeChord(e.composition.chords[0].id, "Am", allMatching = true)
        assertEquals(2, r.chordsChanged)
        assertEquals(listOf("Am", "Em", "Am"), e.composition.chords.map { it.symbol })
        assertEquals(listOf(69, 69, 69, 69), e.pitches().take(4), "G -> A over Am")
        assertEquals(67, e.pitches()[4], "Em bar untouched")
        val p = e.setProgression(listOf("E", "G"), 1)
        assertEquals(listOf("E", "G", "E"), e.composition.chords.map { it.symbol })
        assertEquals(8, p.notesMoved, "A over Am -> G# over E (bars 1 and 3); G stays over G")
        assertEquals(listOf(68, 68, 68, 68), e.pitches().take(4))
        assertFailsWith<EditError> { e.setProgression(listOf("Q"), 1) }
    }

    @Test fun addAndRemoveChords() {
        val e = song(emptyList(), listOf("C", "C"))
        val mt = e.composition.timeSignature.measureTicks
        val id = e.addChord(mt + Ticks.HALF, "G7")
        assertEquals(listOf("C", "G7"), e.composition.chords.map { it.symbol })
        assertEquals(listOf(mt + Ticks.HALF, Ticks.HALF), e.composition.chords.map { it.duration })
        e.removeChord(id)
        assertEquals(listOf(2 * mt), e.composition.chords.map { it.duration })
        assertFailsWith<EditError> { e.addChord(0, "Zz") }
    }

    @Test fun barEditsKeepTheChordTrackInStep() {
        val e = song(listOf(60, 62, 64, 65), listOf("C", "F", "G", "C"))
        val mt = e.composition.timeSignature.measureTicks
        e.insertBars(1, 1)
        assertEquals(listOf("C", "F", "G", "C"), e.composition.chords.map { it.symbol })
        assertEquals(listOf(0, 2 * mt, 3 * mt, 4 * mt), e.composition.chords.map { it.start })
        e.deleteBars(2..2)
        assertEquals(listOf("C", "G", "C"), e.composition.chords.map { it.symbol })
        assertEquals(e.composition.totalTicks, e.composition.chords.last().end)
        e.duplicateBars(0..0)
        assertEquals(listOf("C", "G", "C"), e.composition.chords.map { it.symbol })
        assertEquals(2 * mt, e.composition.chords[0].duration, "bar 1 (C) and its copy merge")
        assertEquals(3 * mt, e.composition.chords[1].start, "the empty inserted bar stays without a chord")
        e.setKey(MusicKey(2, KeyMode.MAJOR), ScaleType.MAJOR, transposeNotes = true)
        assertEquals(listOf("D", "A", "D"), e.composition.chords.map { it.symbol })
        e.setKey(MusicKey(4, KeyMode.MAJOR), ScaleType.MAJOR, transposeNotes = false)
        assertEquals(listOf("D", "A", "D"), e.composition.chords.map { it.symbol }, "only the signature changed")
        e.setTimeSignature(TimeSignature.THREE_FOUR)
        assertTrue((e.composition.chords.lastOrNull()?.end ?: 0) <= e.composition.totalTicks)
        assertTrue(CompositionValidator().validate(e.composition).isValid)
    }

    @Test fun duplicatingBarsInsideALongChordKeepsItsTail() {
        val blank = Composition.blank(title = "T", key = cMajor, bars = 4)
        val mt = blank.timeSignature.measureTicks
        val e = CompositionEditor(blank.copy(chords = listOf(ChordEvent(start = 0, duration = 4 * mt, symbol = "C"))))
        e.duplicateBars(0..1)
        assertEquals(6, e.composition.barCount)
        assertEquals(1, e.composition.chords.size)
        assertEquals(6 * mt, e.composition.chords[0].duration)
    }

    // MARK: Playback

    @Test fun chordPadPlaysUnderTheGuitar() {
        val c = Composition.blank(title = "Pad", key = cMajor, bars = 2).let { it.copy(chords = ChordPad.layout(listOf("C", "G/B"), 1, 2, fourFour)) }
        val off = PlaybackSchedule(c, PlaybackOptions(), 22_050.0)
        assertTrue(off.chords.isEmpty())
        val on = PlaybackSchedule(c, PlaybackOptions(chordPad = true), 22_050.0)
        assertEquals(2, on.chords.size)
        assertEquals(47, on.chords[1].pitches.first(), "slash bass B")
        val synth = GuitarSynth(22_050.0, GuitarVoice.CLEAN)
        val silent = synth.renderOffline(off, 0.2)
        assertEquals(0.0, silent.maxOfOrNull { abs(it.toDouble()) } ?: 0.0, 1e-6)
        val peak = synth.renderOffline(on, 0.5).maxOf { abs(it.toDouble()) }
        assertTrue(peak > 0.05, "peak $peak")
        assertTrue(peak < 1.0, "peak $peak")
        val preview = assertNotNull(PlaybackSchedule.padPreview("Am7", 22_050.0))
        assertTrue(synth.renderOffline(preview, 0.2).maxOf { abs(it.toDouble()) } > 0.05)
        assertNull(PlaybackSchedule.padPreview("nope", 22_050.0))

        val prog = assertNotNull(PlaybackSchedule.padProgression(listOf("C", "nope", "Am", "F"), 0.5, 22_050.0))
        assertEquals(3, prog.chords.size, "the unreadable symbol is skipped")
        assertEquals(listOf(0, 11_025, 22_050), prog.chords.map { it.startSample })
        assertEquals(45, prog.chords[1].pitches.first(), "A in the bass")
        assertTrue(prog.chords[0].pitches.drop(1).toSet().intersect(prog.chords[1].pitches.drop(1).toSet()).isNotEmpty(), "C and Am share notes")
        val heard = synth.renderOffline(prog, 0.2)
        assertTrue(heard.maxOf { abs(it.toDouble()) } < 1.0)
        assertTrue((22_050 + 5_000 until 22_050 + 8_000).maxOf { abs(heard[it].toDouble()) } > 0.02, "the third chord sounds")
        assertNull(PlaybackSchedule.padProgression(listOf("nope"), 1.0, 22_050.0))
    }

    // MARK: Notation and files

    @Test fun chordSymbolsSitOverTheirBeats() {
        val g = LocalMelodyGenerator().generate(GenerationRequest(bars = 4, seed = 9)).composition
        val c = g.copy(chords = ChordPad.layout(listOf("Em", "C", "G", "D"), 1, 4, g.timeSignature))
        val layout = NotationLayout(c, 360.0)
        assertEquals(listOf("Em", "C", "G", "D"), layout.systems.flatMap { it.chords }.map { it.symbol })
        for (s in layout.systems) for ((a, b) in s.chords.zipWithNext()) assertTrue(a.x < b.x)
    }

    @Test fun musicXMLKeepsChords() {
        val g = LocalMelodyGenerator().generate(GenerationRequest(key = cMajor, scale = ScaleType.MAJOR, bars = 4, seed = 5)).composition
        val c = g.copy(chords = listOf(ChordEvent(start = 0, duration = 192, symbol = "Cmaj7"), ChordEvent(start = 192, duration = 192, symbol = "G/B"),
            ChordEvent(start = 384, duration = 192, symbol = "Bb"), ChordEvent(start = 576, duration = 192, symbol = "Fm6")))
        val xml = MusicXMLExporter.export(c)
        assertTrue(xml.contains("<kind text=\"maj7\">major-seventh</kind>"))
        assertTrue(xml.contains("<bass><bass-step>B</bass-step></bass>"))
        val back = SheetImporter.importSheet(xml.toByteArray(), "x.musicxml").composition
        assertEquals(listOf("Cmaj7", "G/B", "Bb", "Fm6"), back.chords.map { it.symbol })
        assertEquals(listOf(0, 192, 384, 576), back.chords.map { it.start })
        assertEquals(back.totalTicks, back.chords.last().end)
    }

    @Test fun musicXMLHarmonyFromOtherAppsIsRead() {
        val xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <score-partwise version="3.1"><part-list><score-part id="P1"><part-name>Guitar</part-name></score-part></part-list>
            <part id="P1"><measure number="1">
              <attributes><divisions>2</divisions><key><fifths>0</fifths></key><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
              <harmony><root><root-step>D</root-step></root><kind>minor-seventh</kind></harmony>
              <note><pitch><step>D</step><octave>4</octave></pitch><duration>4</duration><type>half</type></note>
              <harmony><root><root-step>G</root-step></root><kind>dominant</kind><degree><degree-value>9</degree-value><degree-alter>-1</degree-alter><degree-type>add</degree-type></degree></harmony>
              <note><pitch><step>B</step><octave>3</octave></pitch><duration>4</duration><type>half</type></note>
            </measure><measure number="2">
              <harmony><root><root-step>C</root-step></root><kind text="">major</kind><bass><bass-step>E</bass-step></bass></harmony>
              <harmony><root><root-step>X</root-step></root><kind>major</kind><offset>2</offset></harmony>
              <note><pitch><step>C</step><octave>4</octave></pitch><duration>8</duration><type>whole</type></note>
            </measure></part></score-partwise>
        """.trimIndent()
        val r = SheetImporter.importSheet(xml.toByteArray(), "other.xml")
        assertEquals(listOf("Dm7", "G7b9", "C/E"), r.composition.chords.map { it.symbol })
        assertEquals(listOf(0, 96, 192), r.composition.chords.map { it.start })
        assertTrue(r.warnings.any { it.contains("chord symbol") }, r.warnings.toString())
    }

    @Test fun midiKeepsChords() {
        val g = LocalMelodyGenerator().generate(GenerationRequest(bars = 4, seed = 6)).composition
        val c = g.copy(chords = ChordPad.layout(listOf("Em", "Am7", "B7", "Em"), 1, 4, g.timeSignature))
        val data = MIDIExporter.export(c)
        assertEquals(3, MIDIFileSummary(data).trackCount)
        val r = SheetImporter.importSheet(data, "x.mid")
        assertEquals(listOf("Em", "Am7", "B7", "Em"), r.composition.chords.map { it.symbol })
        assertEquals(c.sortedNotes().map { it.pitch }, r.composition.sortedNotes().map { it.pitch }, "the chord track is not mistaken for the melody")
        assertEquals(1, SheetImporter.inspect(data, "x.mid").parts.size)
    }

    @Test fun validatorAcceptsBorrowedChordTones() {
        val blank = Composition.blank(title = "V", key = cMajor, bars = 1)
        val e = CompositionEditor(blank.copy(chords = listOf(ChordEvent(start = 0, duration = 192, symbol = "Eb"))))
        for ((i, p) in listOf(63, 67, 70, 63).withIndex()) e.enterPitch(i * Ticks.QUARTER, p, Ticks.QUARTER)
        assertFalse(CompositionValidator().validate(e.composition).warnings.any { it.code == "key" })
        val bare = e.composition.copy(chords = emptyList())
        assertTrue(CompositionValidator().validate(bare).warnings.any { it.code == "key" })
    }

    // MARK: Cloud contract

    @Test fun contractCarriesChords() {
        val req = GenerationRequest(key = cMajor, scale = ScaleType.MAJOR, bars = 4, chordProgression = ChordProgression(listOf("C", "G"), 2))
        assertEquals(listOf(AIContract.ChordDTO("C", 0.0, 8.0), AIContract.ChordDTO("G", 8.0, 8.0)), AIContract.Request.from(req).chords)
        assertNull(AIContract.Request.from(GenerationRequest()).chords)
        val local = LocalMelodyGenerator().generate(GenerationRequest(key = cMajor, scale = ScaleType.MAJOR, bars = 4, seed = 1)).composition
        val song = AIContract.song(local)
        assertEquals(local.chords.size, song.chords?.size)
        val withChords = song.copy(chords = listOf(AIContract.ChordDTO("Am", 0.0, 16.0), AIContract.ChordDTO("??", 4.0, 4.0)))
        val auto = AIContract.composition(AIContract.Response(withChords, "m", 1), GenerationRequest(key = cMajor, scale = ScaleType.MAJOR, bars = 4))
        assertEquals(listOf("Am"), auto.composition.chords.map { it.symbol })
        assertTrue(auto.warnings.any { it.contains("chord symbol") })
        val fixed = AIContract.composition(AIContract.Response(withChords, "m", 1), req)
        assertEquals(listOf("C", "G"), fixed.composition.chords.map { it.symbol }, "the user's chords win")
    }
}
