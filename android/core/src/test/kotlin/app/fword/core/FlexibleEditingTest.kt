package app.fword.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Mirrors Packages/FWordCore/Tests/FWordCoreTests/FlexibleEditingTests.swift. */
class FlexibleEditingTest {
    private fun song(seed: Long = 7, bars: Int = 8) = LocalMelodyGenerator().generate(GenerationRequest(bars = bars, seed = seed)).composition
    private fun valid(c: Composition) = CompositionValidator().validate(c).let { assertTrue(it.isValid, it.errors.toString()) }

    @Test fun blankSheetAndTypingFretsIntoTab() {
        val blank = Composition.blank(title = "Sketch", bars = 4)
        assertEquals(GenerationSource.Manual, blank.source)
        valid(blank)
        val e = CompositionEditor(blank)
        val a = e.enterFret(0, 1, 3, Ticks.QUARTER)
        val b = e.enterFret(48, 2, 5, Ticks.EIGHTH)
        assertEquals(listOf(67, 64), e.composition.notes.map { it.pitch })
        assertEquals(listOf(FretPosition(1, 3), FretPosition(2, 5)), e.composition.notes.map { it.position })
        assertEquals(a, e.enterFret(0, 3, 0, Ticks.SIXTEENTH))
        assertEquals(55, e.composition.notes[0].pitch)
        assertEquals(Ticks.QUARTER, e.composition.notes[0].duration)
        val c = e.enterPitch(72, 62, Ticks.EIGHTH)
        val pos = e.composition.notes.first { it.id == c }.position!!
        assertEquals(62, e.composition.tuning.openPitch(pos.string) + pos.fret)
        valid(e.composition)
        assertEquals(setOf(a, b, c), e.composition.notes.map { it.id }.toSet())
        assertFailsWith<EditError> { e.enterFret(e.composition.totalTicks, 1, 0, 48) }
        assertFailsWith<EditError> { e.enterFret(0, 1, 40, 48) }
        assertFailsWith<EditError> { e.enterFret(0, 7, 1, 48) }
        repeat(4) { e.undo() }
        assertTrue(e.composition.notes.isEmpty())
    }

    @Test fun writingInsideASoundingNoteShortensItAndFitsBeforeTheNext() {
        val e = CompositionEditor(Composition.blank(bars = 2))
        e.enterPitch(0, 64, Ticks.HALF)
        e.enterPitch(96, 67, Ticks.QUARTER)
        e.enterPitch(48, 69, Ticks.WHOLE)
        assertEquals(listOf(0, 48, 96), e.composition.notes.map { it.start })
        assertEquals(listOf(48, 48, 48), e.composition.notes.map { it.duration })
        valid(e.composition)
    }

    @Test fun transposeAndScaleStepsOnASelection() {
        val e = CompositionEditor(song())
        val before = e.composition.sortedNotes().take(6)
        val ids = before.map { it.id }
        e.transpose(ids, 2)
        val after = e.composition.notes.filter { it.id in ids }.sortedBy { it.start }
        assertEquals(before.map { it.pitch + 2 }, after.map { it.pitch })
        assertTrue(before.zip(after).count { it.first.position?.string == it.second.position?.string } >= 4)
        valid(e.composition)

        val k = CompositionEditor(Composition.blank(key = MusicKey(4, KeyMode.MINOR)))
        val n = k.enterPitch(0, 64, 48)
        k.stepInScale(listOf(n), 1)
        assertEquals(66, k.composition.notes[0].pitch)
        k.stepInScale(listOf(n), -2)
        assertEquals(62, k.composition.notes[0].pitch)
        assertFailsWith<EditError> { k.transpose(listOf(n), -40) }
    }

    @Test fun moveSelectionTogether() {
        val e = CompositionEditor(Composition.blank(bars = 2))
        val a = e.enterPitch(0, 64, 24)
        val b = e.enterPitch(24, 67, 24)
        val c = e.enterPitch(96, 69, 48)
        e.move(listOf(a, b), 48)
        assertEquals(listOf(48, 72, 96), e.composition.notes.map { it.start })
        assertFailsWith<EditError> { e.move(listOf(a, b), 24) }
        assertFailsWith<EditError> { e.move(listOf(c), 400) }
        valid(e.composition)
    }

    @Test fun copyPasteBarsAndGrowingTheSong() {
        val e = CompositionEditor(song(bars = 4))
        val mt = e.composition.timeSignature.measureTicks
        e.paste(e.copyBars(0..0), 2 * mt)
        val bar0 = e.composition.sortedNotes().filter { it.start < mt }
        val bar2 = e.composition.sortedNotes().filter { it.start >= 2 * mt && it.start < 3 * mt }
        assertEquals(bar0.map { it.pitch }, bar2.map { it.pitch })
        assertEquals(bar0.map { it.start }, bar2.map { it.start - 2 * mt })
        valid(e.composition)
        e.paste(e.copyBars(0..1), 3 * mt)
        assertEquals(5, e.composition.barCount)
        valid(e.composition)

        val d = CompositionEditor(Composition.blank(bars = 2))
        val x = d.enterPitch(0, 64, 24)
        val y = d.enterPitch(24, 67, 24)
        assertEquals(2, d.duplicate(listOf(x, y)).size)
        assertEquals(listOf(0, 24, 48, 72), d.composition.notes.map { it.start })
        assertEquals(listOf(64, 67, 64, 67), d.composition.notes.map { it.pitch })
    }

    @Test fun duplicateInsertAndDeleteBarsKeepSectionsConsistent() {
        val c = song(bars = 8).copy(sections = listOf(
            SongSection(kind = SectionKind.INTRO, startBar = 0, barCount = 2), SongSection(kind = SectionKind.VERSE, startBar = 2, barCount = 4),
            SongSection(kind = SectionKind.CHORUS, startBar = 6, barCount = 2)))
        val mt = c.timeSignature.measureTicks
        val e = CompositionEditor(c)
        e.duplicateBars(1..2)
        assertEquals(10, e.composition.barCount)
        assertEquals(c.sortedNotes().filter { it.start >= mt && it.start < 3 * mt }.map { it.pitch },
            e.composition.sortedNotes().filter { it.start >= 3 * mt && it.start < 5 * mt }.map { it.pitch })
        val later = c.sortedNotes().filter { it.start >= 3 * mt }
        val moved = e.composition.sortedNotes().filter { it.start >= 5 * mt }
        assertEquals(later.map { it.pitch }, moved.map { it.pitch })
        assertEquals(later.map { it.start }, moved.map { it.start - 2 * mt })
        assertEquals(listOf(0 to 2, 2 to 6, 8 to 2), e.composition.sections.map { it.startBar to it.barCount })
        valid(e.composition)
        e.undo()
        assertEquals(c, e.composition)

        e.insertBars(8, 1)
        assertEquals(listOf(0 to 2, 2 to 4, 6 to 2), e.composition.sections.map { it.startBar to it.barCount })
        e.deleteBars(1..2)
        assertEquals(7, e.composition.barCount)
        assertEquals(listOf(0 to 1, 1 to 3, 4 to 2), e.composition.sections.map { it.startBar to it.barCount })
        assertFalse(e.composition.notes.any { it.start >= e.composition.totalTicks })
        valid(e.composition)
        assertFailsWith<EditError> { e.deleteBars(0..6) }
    }

    @Test fun keyMeterAndGuitarChanges() {
        val original = song()
        val e = CompositionEditor(original)
        e.setKey(MusicKey(7, KeyMode.MINOR), ScaleType.MINOR, transposeNotes = true)
        assertEquals(original.sortedNotes().map { it.pitch + 3 }, e.composition.sortedNotes().map { it.pitch })
        valid(e.composition)
        e.undo()
        e.setKey(MusicKey(9, KeyMode.MINOR), ScaleType.DORIAN, transposeNotes = false)
        assertEquals(original.sortedNotes().map { it.pitch }, e.composition.sortedNotes().map { it.pitch })
        e.setTimeSignature(TimeSignature.THREE_FOUR)
        assertEquals(11, e.composition.barCount)
        assertEquals(original.sortedNotes().map { it.start }, e.composition.sortedNotes().map { it.start })
        valid(e.composition)

        val g = CompositionEditor(song(31))
        g.composition.sortedNotes().firstOrNull { (it.position?.fret ?: 0) > 0 }?.let { g.setTechnique(it.id, Technique.BEND, 2.0) }
        g.setGuitarType(GuitarType.CLASSICAL_NYLON)
        assertTrue(g.composition.notes.all { (it.bendSemitones ?: 0.0) <= 1.0 })
        assertTrue(g.composition.notes.all { (it.position?.fret ?: 0) + g.composition.capo <= 19 })
        valid(g.composition)
    }

    @Test fun overwritingDuration() {
        val e = CompositionEditor(Composition.blank(bars = 1))
        val a = e.enterPitch(0, 64, 24)
        e.enterPitch(24, 65, 24)
        e.enterPitch(48, 67, 48)
        assertFailsWith<EditError> { e.setDuration(a, 72) }
        e.setDuration(a, 72, overwrite = true)
        assertEquals(listOf(0, 72), e.composition.notes.map { it.start })
        assertEquals(listOf(72, 24), e.composition.notes.map { it.duration })
        valid(e.composition)
    }

    @Test fun dragGroupIsOneUndoStep() {
        val original = song()
        val e = CompositionEditor(original)
        val last = e.composition.sortedNotes().last()
        val room = e.composition.totalTicks - last.end
        e.beginGroup()
        repeat(minOf(3, room / 2)) { e.move(last.id, 2) }
        e.transposeNote(last.id, 1)
        e.endGroup()
        e.undo()
        assertEquals(original, e.composition)
        assertFalse(e.canUndo)
    }

    @Test fun editedSongSurvivesMusicXmlRoundTrip() {
        val e = CompositionEditor(song(bars = 4))
        e.duplicateBars(0..1)
        e.transpose(e.composition.noteIDs(2..3), -2)
        e.setTimeSignature(TimeSignature.SIX_EIGHT)
        val back = SheetImporter.importSheet(MusicXMLExporter.export(e.composition).toByteArray()).composition
        assertEquals(e.composition.sortedNotes().map { it.pitch }, back.sortedNotes().map { it.pitch })
        assertEquals(e.composition.sortedNotes().map { it.start }, back.sortedNotes().map { it.start })
        assertEquals(e.composition.sortedNotes().map { it.position }, back.sortedNotes().map { it.position })
        assertEquals(TimeSignature.SIX_EIGHT, back.timeSignature)
    }
}

class EditorGeometryTest {
    @Test fun staffStepsGiveSoundingPitchesInTheKey() {
        assertEquals(52, PitchSpeller.soundingPitch(0, 0))
        assertEquals(53, PitchSpeller.soundingPitch(1, 0))
        assertEquals(54, PitchSpeller.soundingPitch(1, 1))
        assertEquals(58, PitchSpeller.soundingPitch(4, -1))
        assertEquals(48, PitchSpeller.soundingPitch(-2, 0))
        assertEquals(40, PitchSpeller.soundingPitch(-7, 0))
        for (p in 40..88) {
            val w = PitchSpeller.spell(p + 12, 0)
            if (w.alter == 0) assertEquals(p, PitchSpeller.soundingPitch(w.diatonicIndex - 30, 0))
        }
    }

    @Test fun tickForXInvertsTheLayout() {
        val c = LocalMelodyGenerator().generate(GenerationRequest(bars = 8, seed = 3)).composition
        val layout = NotationLayout(c, 360.0)
        for (system in layout.systems) {
            for (item in system.measures.flatMap { it.items }) if (item.start % Ticks.SIXTEENTH == 0) {
                assertEquals(item.start, system.tickForX(item.x, Ticks.SIXTEENTH))
            }
            assertEquals(system.startTick, system.tickForX(-50.0))
            assertTrue(system.tickForX(10_000.0) < system.endTick)
        }
    }
}
