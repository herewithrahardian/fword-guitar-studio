package app.fword.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TheoryTest {
    @Test fun keySignatures() {
        assertEquals(0, MusicKey(0, KeyMode.MAJOR).fifths)
        assertEquals(1, MusicKey(7, KeyMode.MAJOR).fifths)
        assertEquals(4, MusicKey(4, KeyMode.MAJOR).fifths)
        assertEquals(-1, MusicKey(5, KeyMode.MAJOR).fifths)
        assertEquals(0, MusicKey(9, KeyMode.MINOR).fifths)
        assertEquals(1, MusicKey(4, KeyMode.MINOR).fifths)
        assertEquals(-1, MusicKey(2, KeyMode.MINOR).fifths)
        assertEquals(5, MusicKey(11, KeyMode.MAJOR).fifths)
        assertEquals("Bb", MusicKey(10, KeyMode.MAJOR).tonicName)
        assertEquals("C#", MusicKey(1, KeyMode.MINOR).tonicName)
    }

    @Test fun spellingInKeys() {
        val fs = PitchSpeller.spell(66, 1)
        assertEquals("F", fs.stepLetter); assertEquals(1, fs.alter); assertEquals(4, fs.octave)
        val bb = PitchSpeller.spell(70, -1)
        assertEquals("B", bb.stepLetter); assertEquals(-1, bb.alter)
        val db = PitchSpeller.spell(61, -2)
        assertEquals("D", db.stepLetter); assertEquals(-1, db.alter)
        assertEquals("E2", PitchSpeller.nameMidi(40))
        assertEquals(3, PitchSpeller.pitchClass("Eb"))
        assertEquals(6, PitchSpeller.pitchClass("F#"))
    }

    @Test fun scalesAndTime() {
        val s = Scale(4, ScaleType.MINOR_PENTATONIC)
        assertEquals(setOf(4, 7, 9, 11, 2), s.pitchClasses)
        assertTrue(s.contains(64)); assertFalse(s.contains(65))
        assertEquals(60, Scale(0, ScaleType.MAJOR).nearest(61))
        assertEquals(192, TimeSignature.FOUR_FOUR.measureTicks)
        assertEquals(144, TimeSignature.THREE_FOUR.measureTicks)
        assertEquals(144, TimeSignature.SIX_EIGHT.measureTicks)
        assertEquals(72, TimeSignature.SIX_EIGHT.pulseTicks)
        assertEquals(2, TimeSignature.TWO_FOUR.pulsesPerMeasure)
    }
}

class FretboardMapperTest {
    private val mapper = FretboardMapper(Tuning.STANDARD, 0, 22, Difficulty.ADVANCED)

    @Test fun rangeAndCandidates() {
        assertEquals(40, Tuning.STANDARD.openPitch(6)); assertEquals(64, Tuning.STANDARD.openPitch(1))
        assertEquals(40, mapper.lowestPitch); assertEquals(86, mapper.highestPitch)
        for (p in 40..86) {
            val c = mapper.candidates(p)
            assertFalse(c.isEmpty(), "pitch $p")
            for (pos in c) assertEquals(p, mapper.pitchOf(pos))
        }
        assertTrue(mapper.candidates(39).isEmpty()); assertTrue(mapper.candidates(87).isEmpty())
    }

    @Test fun capoAndAlternateTunings() {
        val capo = FretboardMapper(Tuning.STANDARD, 3, 22, Difficulty.ADVANCED)
        assertEquals(43, capo.lowestPitch); assertFalse(capo.isPlayable(40))
        assertEquals(43, capo.pitchOf(FretPosition(6, 0)))
        val dropD = FretboardMapper(Tuning.DROP_D, 0, 22, Difficulty.ADVANCED)
        assertEquals(listOf(FretPosition(6, 0)), dropD.candidates(38))
        val eb = FretboardMapper(Tuning.E_FLAT_STANDARD, 0, 22, Difficulty.ADVANCED)
        assertFalse(eb.isPlayable(38)); assertTrue(eb.isPlayable(39))
    }

    @Test fun outOfRangeIsFolded() {
        val r = mapper.map(listOf(NoteEvent(pitch = 28, start = 0, duration = 48)), 0.01)
        assertEquals(40, r.notes.first().pitch)
        assertEquals(MappingWarning.Kind.TRANSPOSED_OCTAVE, r.warnings.first().kind)
    }

    @Test fun scaleRunStaysInPosition() {
        val pitches = listOf(57, 60, 62, 64, 67, 69, 72, 69, 67, 64, 62, 60)
        val r = mapper.map(pitches.mapIndexed { i, p -> NoteEvent(pitch = p, start = i * 12, duration = 12) }, 60.0 / 120 / 48)
        val frets = r.notes.mapNotNull { it.position?.fret }
        assertEquals(pitches.size, frets.size)
        val fretted = frets.filter { it > 0 }
        assertTrue(fretted.max() - fretted.min() <= 4, "frets $frets")
    }

    @Test fun twoOctaveRunShiftsFewTimes() {
        val pitches = listOf(57, 60, 62, 64, 67, 69, 72, 74, 76, 79, 81)
        val r = mapper.map(pitches.mapIndexed { i, p -> NoteEvent(pitch = p, start = i * 24, duration = 24) }, 60.0 / 100 / 48)
        val strings = r.notes.mapNotNull { it.position?.string }
        val frets = r.notes.mapNotNull { it.position?.fret }
        assertTrue(strings.count { it == 1 } <= 4, "strings $strings")
        assertTrue(frets.zipWithNext().count { (a, b) -> a > 0 && b > 0 && kotlin.math.abs(a - b) > 4 } <= 2, "frets $frets")
    }

    @Test fun legatoAndImpossibleTechniques() {
        val r = mapper.map(listOf(
            NoteEvent(pitch = 69, start = 0, duration = 24),
            NoteEvent(pitch = 71, start = 24, duration = 24, technique = Technique.HAMMER_ON),
            NoteEvent(pitch = 69, start = 48, duration = 24, technique = Technique.PULL_OFF)), 0.005)
        assertEquals(Technique.HAMMER_ON, r.notes[1].technique)
        assertEquals(Technique.PULL_OFF, r.notes[2].technique)
        assertEquals(r.notes[0].position?.string, r.notes[1].position?.string)
        assertEquals(r.notes[1].position?.string, r.notes[2].position?.string)
        assertEquals(Technique.NORMAL, mapper.map(listOf(NoteEvent(pitch = 40, start = 0, duration = 48, technique = Technique.BEND, bendSemitones = 2.0)), 0.01).notes[0].technique)
        val r2 = mapper.map(listOf(NoteEvent(pitch = 64, start = 0, duration = 24), NoteEvent(pitch = 62, start = 24, duration = 24, technique = Technique.HAMMER_ON)), 0.01)
        assertEquals(Technique.NORMAL, r2.notes[1].technique)
    }

    @Test fun beginnerPrefersLowPositions() {
        val b = FretboardMapper(Tuning.STANDARD, 0, 12, Difficulty.BEGINNER)
        val r = b.map(listOf(64, 65, 67, 69, 67, 65, 64).mapIndexed { i, p -> NoteEvent(pitch = p, start = i * 48, duration = 48) }, 0.01)
        assertTrue(r.notes.all { (it.position?.fret ?: 99) <= 5 }, "${r.notes.map { it.position }}")
    }

    /** Advanced parts are held in the middle of the neck, as players do (eval/guitarset). */
    @Test fun advancedPartsStayInTheMiddleOfTheNeck() {
        val notes = listOf(57, 60, 62, 64, 67, 69, 67, 64, 62, 60, 57).mapIndexed { i, p -> NoteEvent(pitch = p, start = i * 24, duration = 24) }
        val secondsPerTick = 60.0 / 100 / Ticks.QUARTER
        for (d in listOf(Difficulty.ADVANCED, Difficulty.PROFESSIONAL)) {
            val r = FretboardMapper(Tuning.STANDARD, 0, 22, d).map(notes, secondsPerTick)
            val frets = r.notes.mapNotNull { it.position?.fret }
            assertEquals(notes.size, frets.size)
            assertTrue(frets.all { it in 3..10 }, "$d: ${r.notes.map { it.position }}")
        }
        val beginner = FretboardMapper(Tuning.STANDARD, 0, 12, Difficulty.BEGINNER).map(notes, secondsPerTick)
        assertTrue(beginner.notes.all { (it.position?.fret ?: 99) <= 5 }, "${beginner.notes.map { it.position }}")
    }
}

class EditorTest {
    private fun editor(seed: Long = 7) = CompositionEditor(LocalMelodyGenerator().generate(GenerationRequest(seed = seed)).composition)
    private fun CompositionEditor.note(id: String) = composition.notes.first { it.id == id }

    @Test fun tabEditChangesScorePitch() {
        val e = editor()
        val id = e.composition.notes[0].id
        e.setPosition(id, 2, 8)
        assertEquals(67, e.note(id).pitch)
        assertEquals(FretPosition(2, 8), e.note(id).position)
        val item = NotationLayout(e.composition, 400.0).locate(id)!!.second
        assertEquals(2, item.string); assertEquals(8, item.fret)
        assertEquals(PitchSpeller.spell(79, e.composition.key.fifths).diatonicIndex - 30, item.staffStep)
    }

    @Test fun scoreEditChangesTab() {
        val e = editor()
        val id = e.composition.notes[1].id
        e.setPitch(id, 72)
        assertEquals(72, e.note(id).pitch)
        assertEquals(72, FretboardMapper(e.composition).pitchOf(e.note(id).position!!))
        assertTrue(CompositionValidator().validate(e.composition).isValid)
    }

    @Test fun undoRedo() {
        val e = editor()
        val original = e.composition
        val id = original.notes[0].id
        e.transposeNote(id, 2)
        e.delete(e.composition.notes[2].id)
        assertNotEquals(original, e.composition)
        e.undo(); e.undo()
        assertEquals(original, e.composition)
        assertFalse(e.canUndo)
        e.redo()
        assertEquals(original.notes[0].pitch + 2, e.note(id).pitch)
        e.setTempo(150)
        assertFalse(e.canRedo)
    }

    @Test fun monophonyIsEnforced() {
        val e = editor()
        val first = e.composition.notes[0]
        assertFailsWith<EditError> { e.insert(60, first.start, 12) }
        assertFailsWith<EditError> { e.setDuration(first.id, e.composition.totalTicks) }
        assertFailsWith<EditError> { e.move(first.id, -10_000) }
    }

    @Test fun insertDeleteAndMove() {
        val e = editor()
        val mt = e.composition.timeSignature.measureTicks
        val lastBar = (e.composition.barCount - 1) * mt
        for (n in e.composition.notes.filter { it.end > lastBar }) e.delete(n.id)
        val id = e.insert(64, lastBar, 24)
        assertNotNull(e.note(id).position)
        e.move(id, 24)
        assertEquals(lastBar + 24, e.note(id).start)
        val added = e.insertAfter(id, 48)
        assertEquals(lastBar + 48, e.note(added).start)
        assertTrue(CompositionValidator().validate(e.composition).isValid)
    }

    @Test fun techniqueRules() {
        val e = editor()
        val id = e.composition.notes[0].id
        e.setPosition(id, 1, 0)
        assertFailsWith<EditError> { e.setTechnique(id, Technique.BEND, 2.0) }
        assertFailsWith<EditError> { e.setTechnique(id, Technique.VIBRATO) }
        assertFailsWith<EditError> { e.setTechnique(id, Technique.HAMMER_ON) }
        e.setPosition(id, 1, 7)
        e.setTechnique(id, Technique.BEND, 1.0)
        assertEquals(Technique.BEND, e.note(id).technique)
        assertFailsWith<EditError> { e.setTechnique(id, Technique.BEND, 5.0) }
        e.setTechnique(id, Technique.PALM_MUTE)
        assertNull(e.note(id).bendSemitones)
    }

    @Test fun retuneAndInvalidFrets() {
        val e = editor()
        e.setTuning(Tuning.D_STANDARD, 2)
        assertTrue(CompositionValidator().validate(e.composition).isValid)
        assertEquals(Tuning.D_STANDARD, e.composition.tuning)
        val id = e.composition.notes[0].id
        assertFailsWith<EditError> { e.setPosition(id, 7, 1) }
        assertFailsWith<EditError> { e.setPosition(id, 1, 30) }
        assertFailsWith<EditError> { e.setPitch(id, 20) }
    }
}
