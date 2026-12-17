package app.fword.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sqrt

/**
 * Mirrors Packages/FWordCore/Tests/FWordCoreTests/ChordTests.swift and reads the same hand-written
 * cases from ChordFixtures.swift, so both apps must give the same answers.
 */
class ChordTest {
    private class Line(val kind: String, val fields: List<String>)

    private val lines: List<Line> by lazy {
        var dir: File? = File("").absoluteFile
        var file: File? = null
        while (dir != null && file == null) {
            val f = File(dir, "Packages/FWordCore/Tests/FWordCoreTests/ChordFixtures.swift")
            if (f.exists()) file = f
            dir = dir.parentFile
        }
        val text = (file ?: error("ChordFixtures.swift not found")).readText()
        val body = text.substringAfter("// BEGIN-FIXTURE").substringBefore("// END-FIXTURE")
        body.lines().map { it.trim() }.filter { it.isNotEmpty() && !it.startsWith("//") }.map { line ->
            val kind = line.takeWhile { it != ' ' }
            Line(kind, line.drop(kind.length + 1).split("|").map { it.trim() })
        }
    }

    private fun tuning(id: String) = Tuning.presets.firstOrNull { it.id == id } ?: Tuning.STANDARD

    @Test fun fixtureShapesAreNamed() {
        var checked = 0
        for (line in lines.filter { it.kind == "shape" }) {
            val head = line.fields[0].split(" ")
            val frets = Chords.frets(head[2]) ?: error(head[2])
            val names = Chords.name(frets, tuning(head[0]), head[1].toInt())
            assertEquals("$head → ${names.take(4).map { it.symbol }}", line.fields[1], names.firstOrNull()?.symbol)
            val also = line.fields.getOrNull(2)?.split(",")?.map { it.trim() }?.filter { it.isNotEmpty() } ?: emptyList()
            for (a in also) assertTrue("${head[2]} top 3 lacks $a", names.take(3).any { it.symbol == a })
            checked++
        }
        assertTrue(checked > 50)
    }

    @Test fun fixtureSymbolsAreRead() {
        var checked = 0
        for (line in lines.filter { it.kind == "parse" }) {
            val readings = Chords.parse(line.fields[0])
            val expected = line.fields[1].split(" ; ")
            assertEquals("${line.fields[0]} → ${readings.map { it.symbol }}", expected.size, readings.size)
            for ((r, e) in readings.zip(expected)) {
                val parts = e.split(" = ")
                assertEquals(line.fields[0], parts[0], r.symbol)
                assertEquals("${line.fields[0]} as ${r.symbol}", parts[1], r.toneNames.joinToString(" "))
            }
            checked++
        }
        assertTrue(checked > 60)
    }

    @Test fun fixtureOnNamesNotesAndErrors() {
        for (line in lines) when (line.kind) {
            "on" -> assertEquals(line.fields[1], Chords.parse(line.fields[0]).first().onName)
            "note" -> {
                val notes = Chords.parse(line.fields[0]).flatMap { it.notes }
                assertTrue("${line.fields[0]} notes $notes", notes.any { it.contains(line.fields[1]) })
            }
            "error" -> try {
                Chords.parse(line.fields[0])
                fail("${line.fields[0]} should not read")
            } catch (e: ChordParseException) {
                val message = e.message ?: ""
                assertFalse(message.isEmpty())
                if (line.fields.size > 1 && line.fields[1].isNotEmpty()) assertTrue("${line.fields[0]}: $message", line.fields[1] in message)
            }
        }
    }

    @Test fun fixtureVoicingsAreOffered() {
        for (line in lines.filter { it.kind == "voicing" }) {
            val head = line.fields[1].split(" ")
            val reading = Chords.parse(line.fields[0]).first()
            val shapes = Chords.voicings(reading, tuning(head[0]), head[1].toInt()).map { it.shape }
            assertTrue("${line.fields[0]} $head: $shapes", line.fields[2] in shapes)
        }
    }

    /** Asus9, B11add9 and "G on B", the examples from the request, in full. */
    @Test fun requestExamples() {
        val asus9 = Chords.parse("Asus9")
        assertEquals(listOf("A9sus4", "Asus2"), asus9.map { it.symbol })
        assertEquals(listOf("1", "4", "5", "b7", "9"), asus9[0].tones.map { it.label })
        assertEquals(listOf("1", "2", "5"), asus9[1].tones.map { it.label })

        val b11 = Chords.parse("B11add9")
        assertEquals("B11", b11[0].symbol)
        assertEquals(listOf("1", "3", "5", "b7", "9", "11"), b11[0].tones.map { it.label })
        assertEquals(setOf(ChordInterval(3), ChordInterval(5)), b11[0].optional)
        assertEquals("Badd9add11", b11[1].symbol)

        val gOnB = Chords.parse("G on B")
        assertEquals(1, gOnB.size)
        assertEquals("G/B", gOnB[0].symbol)
        assertEquals("G on B", gOnB[0].onName)
        assertEquals("B", gOnB[0].bassName)
        assertEquals(11, gOnB[0].bass)

        val a = Chords.name(listOf(null, 0, 0, 0, 0, 0))
        assertEquals("A9sus4", a.first().symbol)
        assertEquals(listOf("A9sus", "Asus9"), a.first().aliases)
        val g = Chords.name(listOf(null, 2, 0, 0, 0, 3))
        assertEquals("G/B", g.first().symbol)
        assertEquals("G on B", g.first().onName)
        assertEquals("G major, B in the bass", g.first().description)
    }

    @Test fun everyVoicingSoundsTheChordWithTheRightBass() {
        val symbols = listOf("", "m", "7", "m7", "maj7", "sus2", "sus4", "add9", "6", "m6", "9", "m9", "7sus4", "m7b5", "dim7", "aug",
            "11", "13", "7#9", "6/9", "9sus4", "maj9", "m(maj7)", "5")
        val roots = listOf("C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
        var total = 0
        for (root in roots) for (suffix in symbols) for (bass in listOf("", "/E", "/G")) {
            val text = root + suffix + bass
            val reading = Chords.parse(text).first()
            val voicings = Chords.voicings(reading)
            if (bass.isEmpty()) assertTrue("$text has few shapes", voicings.size >= 3)
            val required = reading.tones.filter { it !in reading.optional }.map { (reading.root + it.pitchClass) % 12 }.toSet()
            for (v in voicings) {
                val pitches = Chords.pitches(v.frets)
                val pcs = pitches.map { it % 12 }.toSet()
                assertEquals("$text ${v.shape} bass", reading.bass ?: reading.root, pitches.minOrNull()?.rem(12))
                assertTrue("$text ${v.shape} misses a tone", pcs.containsAll(required))
                assertTrue("$text ${v.shape} has a wrong note", (reading.pitchClasses + (reading.bass ?: reading.root)).containsAll(pcs))
                val fretted = v.frets.filterNotNull().filter { it > 0 }
                assertTrue("$text ${v.shape} stretch", (fretted.maxOrNull() ?: 0) - (fretted.minOrNull() ?: 0) <= 3)
                total++
            }
        }
        assertTrue(total > 2000)
    }

    @Test fun voicingsNameBackToTheTypedChord() {
        val symbols = listOf("", "m", "7", "m7", "maj7", "sus2", "sus4", "add9", "6", "m6", "9", "m9", "7sus4", "m7b5", "aug",
            "13", "7#9", "6/9", "9sus4", "maj9", "m(maj7)", "5", "/E", "m/G", "7/G")
        val misses = mutableListOf<String>()
        for (root in listOf("C", "D", "E", "F", "G", "A", "B", "Bb", "F#")) for (suffix in symbols) {
            val reading = Chords.parse(root + suffix)[0]
            for (v in Chords.voicings(reading)) {
                val names = Chords.name(v.frets, limit = 3).map { it.symbol }
                val sounding = Chords.pitches(v.frets).map { it % 12 }.toSet()
                val thirds = reading.tones.filter { it.degree == 3 }.map { (reading.root + it.pitchClass) % 12 }
                val thirdLeftOut = thirds.isNotEmpty() && thirds.none { it in sounding }
                if (reading.symbol !in names && !thirdLeftOut) misses += "${reading.symbol} ${v.shape} → $names"
            }
        }
        assertEquals("${misses.size} shapes name to something else", emptyList<String>(), misses)
    }

    /** The first (best) shape offered for a chord; the iPhone tests check the same lines. */
    @Test fun fixtureFirstShapes() {
        var checked = 0
        for (line in lines.filter { it.kind == "first" }) {
            assertEquals(line.fields[0], line.fields[1], Chords.voicings(Chords.parse(line.fields[0])[0]).first().shape)
            checked++
        }
        assertTrue(checked > 25)
    }

    /** The same long walk as ChordParity in ChordFixtures.swift; both apps must hash it to the fixture's digest. */
    private fun parityText(): String {
        val suffixes = listOf("", "m", "5", "7", "m7", "maj7", "sus4", "sus2", "add9", "6", "dim", "aug", "m6", "madd9", "9", "7sus4",
            "m7b5", "dim7", "m9", "maj9", "add11", "sus4add9", "m(maj7)", "6/9", "9sus4", "7sus2", "madd11", "7b9", "7#9",
            "7#5", "7b5", "11", "m11", "13", "maj7#11", "7#11", "maj13", "m13", "sus9", "11add9", "/E", "m/G", "7/Bb")
        val roots = listOf("C", "C#", "Db", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
        val out = mutableListOf<String>()
        for (root in roots) for (suffix in suffixes) for (r in Chords.parse(root + suffix)) {
            val shapes = Chords.voicings(r).take(4)
            val names = shapes.firstOrNull()?.let { v -> Chords.name(v.frets, limit = 3).joinToString(",") { it.symbol } } ?: ""
            out += "${root + suffix}|${r.symbol}|${r.onName ?: ""}|${r.toneNames.joinToString(" ")}|${r.quality}|" +
                "${shapes.joinToString(" ") { "${it.shape}:${it.score}" }}|$names"
        }
        return out.joinToString("\n")
    }

    private fun digest(text: String): String {
        var h = -0x340d631b7bdddcdbL // 0xcbf29ce484222325
        for (b in text.toByteArray(Charsets.UTF_8)) { h = h xor (b.toLong() and 0xff); h *= 0x100000001b3L }
        return java.lang.Long.toUnsignedString(h, 16).padStart(16, '0')
    }

    @Test fun sameAnswersAsTheIPhoneCore() {
        val text = parityText()
        System.getenv("CHORD_PARITY_OUT")?.let { File(it).writeText(text) }
        assertEquals(lines.first { it.kind == "digest" }.fields[0], digest(text))
    }

    @Test fun shapeStrings() {
        assertEquals("x20003", Chords.shapeString(listOf(null, 2, 0, 0, 0, 3)))
        assertEquals("x-x-10-12-12-12", Chords.shapeString(listOf(null, null, 10, 12, 12, 12)))
        assertEquals(listOf(null, 2, 0, 0, 0, 3), Chords.frets("x20003"))
        assertEquals(listOf(null, null, 10, 12, 12, 12), Chords.frets("X-X-10-12-12-12"))
        assertNull(Chords.frets("x2000"))
        assertNull(Chords.frets("x2000q"))
    }

    @Test fun tooFewNotesHaveNoName() {
        assertEquals(emptyList<ChordName>(), Chords.name(listOf(null, null, null, null, null, 0)))
        assertEquals("E5", Chords.name(listOf(0, 2, 2, null, null, null)).first().symbol)
        assertEquals("C(no5)", Chords.name(listOf(null, 3, 2, null, null, null)).first().symbol)
        assertEquals(emptyList<ChordName>(), Chords.name(listOf(null, 3, 4, null, null, null)))
    }

    @Test fun strumLetsEveryStringRing() {
        val sr = 44_100.0
        val s = PlaybackSchedule.strum(listOf(null, 3, 2, 0, 1, 0), Tuning.STANDARD, sampleRate = sr)
        assertTrue(s.ringsTogether)
        assertEquals(listOf(48, 52, 55, 60, 64), s.notes.map { it.pitch })
        assertEquals(listOf(5, 4, 3, 2, 1), s.notes.map { it.string })
        assertEquals(s.notes.map { it.startSample }.sorted(), s.notes.map { it.startSample })
        assertTrue(s.notes.last().startSample < (0.2 * sr).toInt())
        assertEquals(listOf(47, 54, 59, 62, 66),
            PlaybackSchedule.strum(listOf(null, 0, 2, 2, 1, 0), Tuning.STANDARD, capo = 2, sampleRate = sr).notes.map { it.pitch })

        fun level(x: FloatArray, from: Int, to: Int, hz: Double): Double {
            val w = 2 * PI * hz / sr
            var a = 0.0; var b = 0.0
            for (i in from until to) { val c = x[i] + 2 * cos(w) * a - b; b = a; a = c }
            return sqrt(a * a + b * b - 2 * cos(w) * a * b) / (to - from)
        }
        for (voice in GuitarVoice.values()) {
            val chord = GuitarSynth(sr, voice).renderOffline(s)
            val single = PlaybackSchedule.strum(listOf(null, 3, 2, 0, 1, 0), Tuning.STANDARD, sampleRate = sr).also { it.ringsTogether = false }
            val damped = GuitarSynth(sr, voice).renderOffline(single)
            assertTrue("$voice", chord.all { it.isFinite() && abs(it) <= 1f })
            val from = (0.6 * sr).toInt(); val to = (1.2 * sr).toInt()
            // The low C (130.8 Hz, the 5th string) still rings after the whole strum; a single line would have damped it.
            assertTrue("$voice", level(chord, from, to, 130.81) > 3 * level(damped, from, to, 130.81))
        }
    }
}
