package app.fword.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** Mirrors Packages/FWordCore/Tests/FWordCoreTests/SheetImportTests.swift with the same fixtures. */
class SheetImportTest {
    private fun resource(name: String): ByteArray =
        assertNotNull(javaClass.getResourceAsStream("/sheets/$name"), name).use { it.readBytes() }

    private fun generated(seed: Long, change: (GenerationRequest) -> GenerationRequest = { it }): Composition =
        LocalMelodyGenerator().generate(change(GenerationRequest(genre = Genre.BLUES, style = MelodyStyle.BLUES_LICKS, bars = 8,
            difficulty = Difficulty.ADVANCED, seed = seed))).composition

    private fun assertSameMelody(a: Composition, b: Composition, durations: Boolean = true) {
        val x = a.sortedNotes(); val y = b.sortedNotes()
        assertEquals(x.size, y.size, "note count")
        for ((n, m) in x.zip(y)) {
            assertEquals(n.pitch, m.pitch, "pitch at ${n.start}")
            assertEquals(n.start, m.start, "start")
            if (durations) assertEquals(n.duration, m.duration, "duration at ${n.start}")
            assertEquals(n.position, m.position, "position at ${n.start}")
            assertEquals(n.technique, m.technique, "technique at ${n.start}")
            assertEquals(n.bendSemitones, m.bendSemitones, "bend at ${n.start}")
        }
    }

    private fun valid(c: Composition) = CompositionValidator().validate(c).let { assertTrue(it.isValid, it.errors.toString()) }

    @Test fun musicXmlRoundTripKeepsNotesFingeringsAndTechniques() {
        for (seed in listOf(3L, 11L, 42L, 77L)) {
            val original = generated(seed)
            val result = SheetImporter.importSheet(MusicXMLExporter.export(original).toByteArray(), "song.musicxml")
            val c = result.composition
            assertSameMelody(original, c)
            assertEquals(original.tempo, c.tempo)
            assertEquals(original.key, c.key)
            assertEquals(original.timeSignature, c.timeSignature)
            assertEquals(original.barCount, c.barCount)
            assertEquals(original.tuning.openStrings, c.tuning.openStrings)
            assertEquals(original.sections.map { it.kind to it.startBar }, c.sections.map { it.kind to it.startBar })
            assertEquals(original.title, c.title)
            assertEquals(GenerationSource.Imported(SheetFormat.MUSIC_XML), c.source)
            valid(c)
            assertFalse(result.warnings.any { it.contains("left out") }, result.warnings.toString())
        }
    }

    @Test fun roundTripWithCapoDropDCompoundMeterAndTechniques() {
        val original = generated(5) {
            it.copy(tuning = Tuning.DROP_D, capo = 3, timeSignature = TimeSignature.SIX_EIGHT, key = MusicKey(2, KeyMode.MINOR),
                influence = PlayerInfluence.PSYCHEDELIC_BLUES)
        }
        assertTrue(original.notes.any { it.technique != Technique.NORMAL })
        val c = SheetImporter.importSheet(MusicXMLExporter.export(original).toByteArray()).composition
        assertSameMelody(original, c)
        assertEquals(Tuning.DROP_D.id, c.tuning.id)
        assertEquals(3, c.capo)
        assertEquals(TimeSignature.SIX_EIGHT, c.timeSignature)
    }

    @Test fun notationAnOctaveAboveTheTabIsCorrectedFromTheTab() {
        val original = generated(21)
        val xml = Regex("<octave>(\\d)</octave>").replace(MusicXMLExporter.export(original)) { "<octave>${it.groupValues[1].toInt() + 1}</octave>" }
        val result = SheetImporter.importSheet(xml.toByteArray())
        assertSameMelody(original, result.composition)
        assertTrue(result.warnings.any { it.contains("octave") }, result.warnings.toString())
    }

    @Test fun museScoreStyleFixture() {
        val data = resource("musescore-style.musicxml")
        assertEquals(SheetFormat.MUSIC_XML, SheetImporter.detectFormat(data))
        val doc = SheetImporter.inspect(data)
        assertEquals(listOf("Flute", "Electric Guitar"), doc.parts.map { it.name })
        assertEquals("P2", doc.recommendedPartID)
        val result = SheetImporter.importSheet(data, "fixture.musicxml")
        val c = result.composition
        assertEquals("Fixture Song", c.title)
        assertEquals(96, c.tempo)
        assertEquals(MusicKey(7, KeyMode.MAJOR), c.key)
        assertEquals(3, c.barCount)
        val n = c.sortedNotes()
        assertEquals(listOf(62, 64, 67, 69, 71, 72, 71, 69, 67), n.map { it.pitch })
        assertEquals(listOf(144, 168, 192, 240, 336, 432, 464, 496, 528), n.map { it.start })
        assertEquals(listOf(24, 24, 48, 96, 96, 32, 32, 32, 48), n.map { it.duration })
        assertEquals(listOf(SectionKind.VERSE to 1, SectionKind.CHORUS to 2), c.sections.map { it.kind to it.startBar })
        valid(c)
        val w = result.warnings.joinToString("\n")
        assertTrue(w.contains("1 chord note was left out"), w)
        assertTrue(w.contains("lower voice"), w)
        assertTrue(w.contains("1 grace note was left out"), w)
        assertTrue(w.contains("Repeat signs"), w)
        assertEquals(2, SheetImporter.importSheet(data, partID = "P1").composition.notes.size)
        assertEquals(SheetImportError.Kind.PART_NOT_FOUND, assertFailsWith<SheetImportError> { SheetImporter.importSheet(data, partID = "P9") }.kind)
    }

    @Test fun guitarProStyleTabKeepsFileFingeringsAndTechniques() {
        val result = SheetImporter.importSheet(resource("tab.musicxml"), "riff.musicxml")
        val c = result.composition
        assertEquals("Tab Fixture", c.title)
        assertEquals(Tuning.DROP_D.id, c.tuning.id)
        assertEquals(2, c.capo)
        assertEquals(140, c.tempo)
        assertEquals(TimeSignature.THREE_FOUR, c.timeSignature)
        assertEquals(MusicKey(2, KeyMode.MINOR), c.key)
        assertEquals(GuitarType.ACOUSTIC_STEEL, c.guitarType)
        val n = c.sortedNotes()
        assertEquals(listOf(55, 57, 55, 69, 40, 64, 66), n.map { it.pitch })
        assertEquals(listOf(4 to 3, 4 to 5, 4 to 3, 2 to 8, 6 to 0, 3 to 7, 3 to 9), n.map { it.position!!.string to it.position!!.fret })
        assertEquals(listOf(Technique.NORMAL, Technique.HAMMER_ON, Technique.PULL_OFF, Technique.BEND, Technique.PALM_MUTE,
            Technique.NORMAL, Technique.SLIDE), n.map { it.technique })
        assertEquals(1.0, n[3].bendSemitones)
        valid(c)
    }

    @Test fun compressedMusicXml() {
        val data = resource("riff.mxl")
        assertEquals(SheetFormat.COMPRESSED_MUSIC_XML, SheetImporter.detectFormat(data))
        val result = SheetImporter.importSheet(data, "riff.mxl")
        assertEquals(GenerationSource.Imported(SheetFormat.COMPRESSED_MUSIC_XML), result.composition.source)
        assertSameMelody(SheetImporter.importSheet(resource("tab.musicxml")).composition, result.composition)
    }

    @Test fun longSheetsAreAllowedPastTheGeneratorLimit() {
        val xml = StringBuilder("<?xml version=\"1.0\"?><score-partwise><part-list><score-part id=\"P1\"><part-name>Guitar</part-name></score-part></part-list><part id=\"P1\">")
        for (bar in 0 until 80) {
            xml.append("<measure number=\"${bar + 1}\">")
            if (bar == 0) xml.append("<attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>")
            xml.append("<note><pitch><step>${listOf("E", "G", "A", "B")[bar % 4]}</step><octave>4</octave></pitch><duration>4</duration><voice>1</voice><type>whole</type></note></measure>")
        }
        xml.append("</part></score-partwise>")
        val result = SheetImporter.importSheet(xml.toString().toByteArray())
        assertEquals(80, result.composition.barCount)
        valid(result.composition)
        assertTrue(result.warnings.any { it.contains("no tempo") })
        assertFalse(CompositionValidator().validate(result.composition.copy(barCount = Composition.BAR_LIMIT.last + 1)).isValid)
    }

    @Test fun midiRoundTrip() {
        for (seed in listOf(8L, 19L)) {
            val original = generated(seed) { it.copy(key = MusicKey(9, KeyMode.MINOR)) }
            val result = SheetImporter.importSheet(MIDIExporter.export(original), "song.mid")
            val c = result.composition
            assertEquals(GenerationSource.Imported(SheetFormat.MIDI), c.source)
            val a = original.sortedNotes(); val b = c.sortedNotes()
            assertEquals(a.map { it.pitch }, b.map { it.pitch })
            assertEquals(a.map { it.start }, b.map { it.start })
            for ((x, y) in a.zip(b)) if (x.technique != Technique.PALM_MUTE) assertEquals(x.duration, y.duration)
            assertEquals(original.tempo, c.tempo)
            assertEquals(original.timeSignature, c.timeSignature)
            assertEquals(original.key, c.key)
            assertEquals(original.title, c.title)
            assertEquals(original.sections.map { it.kind }, c.sections.map { it.kind })
            assertEquals(original.guitarType, c.guitarType)
            valid(c)
        }
    }

    private fun midi(ppq: Int, notes: List<Triple<Int, Int, Int>>, channel: Int = 0, program: Int? = null): ByteArray {
        val events = mutableListOf<Pair<Int, List<Int>>>()
        if (program != null) events += 0 to listOf(0xC0 or channel, program)
        for ((t, p, l) in notes) { events += t to listOf(0x90 or channel, p, 100); events += (t + l) to listOf(0x80 or channel, p, 0) }
        events.sortBy { it.first }
        val track = mutableListOf<Int>()
        var last = 0
        fun vlq(v: Int): List<Int> { val out = mutableListOf(v and 0x7F); var x = v shr 7; while (x > 0) { out.add(0, (x and 0x7F) or 0x80); x = x shr 7 }; return out }
        for ((t, bytes) in events) { track += vlq(t - last) + bytes; last = t }
        track += listOf(0, 0xFF, 0x2F, 0)
        val d = "MThd".map { it.code } + listOf(0, 0, 0, 6, 0, 0, 0, 1, ppq shr 8, ppq and 0xFF) + "MTrk".map { it.code } +
            listOf(track.size shr 24, (track.size shr 16) and 0xFF, (track.size shr 8) and 0xFF, track.size and 0xFF) + track
        return ByteArray(d.size) { d[it].toByte() }
    }

    @Test fun playedInMidiIsQuantizedAndChordsReduced() {
        val jitter = listOf(0, 2, -1, 3, -2, 1, 0, -3)
        val line = listOf(64, 67, 69, 71, 72, 71, 69, 67)
        val notes = line.mapIndexed { i, p -> Triple(maxOf(0, i * 24 + jitter[i]), p, 20) } + listOf(Triple(192, 76, 96), Triple(192, 60, 96))
        val result = SheetImporter.importSheet(midi(96, notes, program = 29))
        val c = result.composition
        assertEquals(listOf(0, 12, 24, 36, 48, 60, 72, 84, 96), c.sortedNotes().map { it.start })
        assertEquals(line + 76, c.sortedNotes().map { it.pitch })
        assertEquals(GuitarType.OVERDRIVE_ELECTRIC, c.guitarType)
        assertTrue(result.warnings.any { it.contains("rounded to 1/16 notes") }, result.warnings.toString())
        assertTrue(result.warnings.any { it.contains("chord note") })
    }

    @Test fun midiBelowStandardTuningUsesDropD() {
        val c = SheetImporter.importSheet(midi(480, listOf(Triple(0, 38, 480), Triple(480, 45, 480), Triple(960, 50, 480)))).composition
        assertEquals(Tuning.DROP_D.id, c.tuning.id)
        assertEquals(listOf(38, 45, 50), c.sortedNotes().map { it.pitch })
    }

    @Test fun unsupportedAndBrokenFilesExplainThemselves() {
        fun message(data: ByteArray, name: String?) = runCatching { SheetImporter.importSheet(data, name); "no error" }.getOrElse { it.message ?: "" }
        assertTrue(message(byteArrayOf(1, 2, 3, 4, 5), "song.gp5").contains("Guitar Pro"))
        assertTrue(message("%PDF-1.4".toByteArray(), "score.pdf").contains("optical music recognition"))
        assertTrue(message(byteArrayOf(1, 2, 3, 4, 5), "notes.txt").contains("not MusicXML"))
        assertTrue(message("<score-timewise version=\"3.0\"></score-timewise>".toByteArray(), "x.xml").contains("Timewise"))
        assertTrue(message("<score-partwise><part-list>".toByteArray(), "x.xml").contains("well-formed"))
        assertTrue(message(midi(96, listOf(Triple(0, 36, 24), Triple(24, 38, 24)), channel = 9), "drums.mid").contains("drums"))
        assertTrue(message("MThd".toByteArray() + byteArrayOf(0, 0, 0, 6, 0, 1, 0, 1, 0xE7.toByte(), 0x28), "smpte.mid").contains("SMPTE"))
        val mxl = resource("riff.mxl")
        assertTrue(message(mxl.copyOf(mxl.size / 2), "x.mxl") != "no error")
    }
}
