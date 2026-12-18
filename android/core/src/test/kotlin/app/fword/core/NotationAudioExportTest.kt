package app.fword.core

import org.xml.sax.Attributes
import org.xml.sax.helpers.DefaultHandler
import javax.xml.parsers.SAXParserFactory
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun manual(notes: List<NoteEvent>, bars: Int = 1, key: MusicKey = MusicKey(0, KeyMode.MAJOR), tempo: Int = 100) = Composition(
    title = "t", genre = Genre.ROCK, mood = Mood.HAPPY, style = MelodyStyle.MAIN_MELODY, key = key, scale = ScaleType.MAJOR,
    tempo = tempo, timeSignature = TimeSignature.FOUR_FOUR, barCount = bars, difficulty = Difficulty.ADVANCED,
    guitarType = GuitarType.CLEAN_ELECTRIC, tuning = Tuning.STANDARD, capo = 0, sections = emptyList(), notes = notes,
    source = GenerationSource.Manual,
)

class NotationLayoutTest {
    @Test fun measuresAreFullAndEveryNoteIsShown() {
        for ((i, ts) in TimeSignature.presets.withIndex()) for (d in Difficulty.entries) for (style in listOf(MelodyStyle.GUITAR_SOLO, MelodyStyle.AMBIENT_LEAD, MelodyStyle.MELODIC_RIFF)) {
            val c = LocalMelodyGenerator().generate(GenerationRequest(genre = Genre.JAZZ, style = style, timeSignature = ts, bars = 16, difficulty = d,
                seed = (i * 100 + d.rank * 10 + 1).toLong())).composition
            val layout = NotationLayout(c, 360.0)
            val measures = layout.systems.flatMap { it.measures }
            assertEquals(c.barCount, measures.size)
            for (m in measures) {
                assertEquals(c.timeSignature.measureTicks, m.items.sumOf { it.duration }, "measure ${m.index} of ${ts.displayName}")
                for (it in m.items) if (!it.isTriplet && !(m.items.size == 1 && it.isRest)) {
                    assertEquals(it.duration, it.value.ticks * (if (it.dots == 1) 3 else 2) / 2)
                }
                for ((a, b) in m.items.zipWithNext()) assertEquals(b.start, a.start + a.duration)
            }
            assertEquals(c.notes.map { it.id }.toSet(), measures.flatMap { it.items }.mapNotNull { it.noteID }.toSet())
            for (s in layout.systems) assertTrue(s.measures.sumOf { it.width } <= 360.5 + (if (s.measures.size == 1) s.measures[0].width else 0.0))
        }
    }

    @Test fun tieAcrossBarline() {
        val c = manual(listOf(NoteEvent(pitch = 61, start = 144, duration = 96, position = FretPosition(2, 2))), bars = 2)
        val items = NotationLayout(c, 1000.0).systems.flatMap { it.measures }.flatMap { it.items }.filter { !it.isRest }
        assertEquals(2, items.size)
        assertTrue(items[0].tiedToNext); assertTrue(items[1].isTieContinuation)
        assertEquals(Accidental.SHARP, items[0].accidental); assertNull(items[1].accidental)
    }

    @Test fun accidentalsAndTriplets() {
        val notes = listOf(NoteEvent(pitch = 65, start = 0, duration = 16, position = FretPosition(1, 1)),
            NoteEvent(pitch = 66, start = 16, duration = 16, position = FretPosition(1, 2)),
            NoteEvent(pitch = 65, start = 32, duration = 16, position = FretPosition(1, 1)))
        val items = NotationLayout(manual(notes), 500.0).systems[0].measures[0].items.filter { !it.isRest }
        assertTrue(items.all { it.isTriplet })
        assertNull(items[0].accidental)
        assertEquals(Accidental.SHARP, items[1].accidental)
        assertEquals(Accidental.NATURAL, items[2].accidental)
        assertNotNull(items[0].beamGroup); assertNotNull(items[0].tripletGroup)
    }

    @Test fun playheadIsMonotonic() {
        val c = LocalMelodyGenerator().generate(GenerationRequest(bars = 8, seed = 3)).composition
        for (s in NotationLayout(c, 360.0).systems) {
            var last = -1.0
            for (t in s.startTick until s.endTick step 6) { val x = s.xForTick(t); assertTrue(x >= last - 0.001); last = x }
        }
    }
}

class AudioTest {
    @Test fun offlineRenderIsAudibleAndClean() {
        val c = LocalMelodyGenerator().generate(GenerationRequest(bars = 4, seed = 11)).composition
        for (voice in GuitarVoice.entries) {
            val s = PlaybackSchedule(c, PlaybackOptions(), 22_050.0)
            val samples = GuitarSynth(22_050.0, voice).renderOffline(s)
            assertFalse(samples.any { it.isNaN() || it.isInfinite() }, "$voice")
            val peak = samples.maxOf { abs(it) }
            assertTrue(peak > 0.01, "$voice is silent"); assertTrue(peak < 4, "$voice explodes")
            val first = s.notes[0].startSample
            var e = 0f
            for (i in first + 200 until first + 2200) e += abs(samples[i])
            assertTrue(e / 2000 > 0.001)
        }
    }

    @Test fun pitchOfSynthesizedNote() {
        val c = manual(listOf(NoteEvent(pitch = 57, start = 0, duration = 192, position = FretPosition(3, 2))), tempo = 60)
        val sr = 44_100.0
        val samples = GuitarSynth(sr, GuitarVoice.CLEAN).renderOffline(PlaybackSchedule(c, PlaybackOptions(), sr))
        val seg = samples.copyOfRange((sr * 0.5).toInt(), (sr * 1.5).toInt())
        var best = 0; var bestV = Float.NEGATIVE_INFINITY
        for (lag in (sr / 300).toInt()..(sr / 150).toInt()) {
            var v = 0f
            for (i in 0 until seg.size - lag) v += seg[i] * seg[i + lag]
            if (v > bestV) { bestV = v; best = lag }
        }
        assertEquals(220.0, sr / best, 4.0)
    }

    @Test fun scheduleLoopCountInAndGuitarOnly() {
        val c = LocalMelodyGenerator().generate(GenerationRequest(bars = 8, seed = 2)).composition
        val s = PlaybackSchedule(c, PlaybackOptions(speed = 0.5, bars = 2 until 4, loop = true, countInBars = 1, metronome = false), 44_100.0)
        val mt = c.timeSignature.measureTicks
        assertEquals(2 * mt, s.regionStartTick)
        assertEquals(c.timeSignature.pulsesPerMeasure, s.countInClicks.size)
        assertTrue(s.metronomeClicks.isEmpty())
        assertTrue(s.notes.all { it.startSample >= 0 && it.endSample <= s.regionLengthSamples })
        assertEquals(c.notes.count { it.start >= 2 * mt && it.start < 4 * mt }, s.notes.size)
        val full = PlaybackSchedule(c, PlaybackOptions(bars = 2 until 4), 44_100.0)
        assertEquals(full.regionLengthSamples * 2.0, s.regionLengthSamples.toDouble(), 2.0)
        val synth = GuitarSynth(44_100.0, GuitarVoice.CLEAN)
        synth.load(s); synth.play()
        assertTrue(synth.position < 0, "count-in first")
        val buf = FloatArray(4096)
        var rendered = 0
        while (rendered < s.countInSamples + s.regionLengthSamples + 10_000) { synth.render(buf, 0, 4096); rendered += 4096 }
        assertTrue(synth.isPlaying, "looping keeps playing")
        assertTrue(synth.position < s.regionLengthSamples)
    }
}

class ExportTest {
    private fun song(seed: Long = 21, bars: Int = 8) = LocalMelodyGenerator().generate(GenerationRequest(genre = Genre.BLUES, style = MelodyStyle.BLUES_LICKS,
        tempo = 88, bars = bars, difficulty = Difficulty.ADVANCED, seed = seed)).composition

    @Test fun midiRoundTrip() {
        val generated = song()
        assertTrue(generated.chords.isNotEmpty(), "generated songs have a chord track")
        val withChords = MIDIFileSummary(MIDIExporter.export(generated))
        assertEquals(3, withChords.trackCount)
        assertEquals(listOf(generated.guitarType.generalMIDIProgram, 89), withChords.programs)
        // The guitar track alone (chord track tested in ChordTrackTest).
        val c = generated.copy(chords = emptyList())
        val m = MIDIFileSummary(MIDIExporter.export(c))
        assertEquals(1, m.format); assertEquals(2, m.trackCount); assertEquals(480, m.division)
        assertEquals(60_000_000 / 88, m.tempoMicroseconds)
        assertEquals(listOf(c.guitarType.generalMIDIProgram), m.programs)
        assertEquals(c.sortedNotes().map { it.pitch }, m.noteOns.map { it.second })
        assertEquals(c.sortedNotes().map { it.start * 10 }, m.noteOns.map { it.first })
    }

    @Test fun musicXMLIsWellFormedAndComplete() {
        val c = song()
        val xml = MusicXMLExporter.export(c)
        var measures = 0; var frets = 0; var staff = 0; var duration = 0
        val text = StringBuilder()
        val perMeasure = mutableMapOf<Int, MutableMap<Int, Int>>()
        val factory = SAXParserFactory.newInstance()
        factory.setFeature("http://apache.org/xml/features/nonvalidating/load-external-dtd", false)
        factory.newSAXParser().parse(xml.byteInputStream(), object : DefaultHandler() {
            override fun startElement(uri: String?, localName: String?, qName: String, attributes: Attributes?) {
                text.clear()
                if (qName == "measure") measures++
                if (qName == "fret") frets++
            }
            override fun characters(ch: CharArray, start: Int, length: Int) { text.append(ch, start, length) }
            override fun endElement(uri: String?, localName: String?, qName: String) {
                when (qName) {
                    "duration" -> duration = text.toString().trim().toIntOrNull() ?: 0
                    "staff" -> staff = text.toString().trim().toIntOrNull() ?: 0
                    "note" -> perMeasure.getOrPut(measures) { mutableMapOf() }.merge(staff, duration, Int::plus)
                }
            }
        })
        assertEquals(c.barCount, measures)
        assertEquals(NotationLayout(c, 1e6).systems.flatMap { it.measures }.flatMap { it.items }.count { !it.isRest }, frets)
        for ((_, staves) in perMeasure) {
            assertEquals(c.timeSignature.measureTicks, staves[1]); assertEquals(c.timeSignature.measureTicks, staves[2])
        }
        assertTrue(xml.contains("<sign>TAB</sign>"))
        assertTrue(xml.contains("<clef-octave-change>-1</clef-octave-change>"))
    }

    @Test fun wavHeaderAndLength() {
        val c = song(bars = 2)
        val b = WAVExporter.export(c, GuitarVoice.ACOUSTIC, 22_050.0)
        assertEquals("RIFF", String(b, 0, 4)); assertEquals("WAVE", String(b, 8, 4))
        val len = (b[40].toInt() and 0xff) or ((b[41].toInt() and 0xff) shl 8) or ((b[42].toInt() and 0xff) shl 16) or ((b[43].toInt() and 0xff) shl 24)
        assertEquals(b.size - 44, len)
        assertEquals(c.totalTicks * c.secondsPerTick + 1.5, (len / 2) / 22_050.0, 0.05)
    }
}

class AIContractTest {
    @Test fun roundTripThroughContract() {
        val req = GenerationRequest(seed = 9)
        val c = LocalMelodyGenerator().generate(req).composition
        val json = FWordJson.encodeToString(AIContract.Response.serializer(), AIContract.Response(AIContract.song(c), "test-model", 1))
        val back = AIContract.composition(FWordJson.decodeFromString(AIContract.Response.serializer(), json), req).composition
        assertEquals(c.notes.map { it.pitch }, back.notes.map { it.pitch })
        assertEquals(c.notes.map { it.start }, back.notes.map { it.start })
        assertEquals(GenerationSource.CloudAI("test-model"), back.source)
        assertTrue(back.source.label.contains("Cloud AI"))
    }

    @Test fun exampleFromSpecification() {
        val json = """{"contractVersion":1,"model":"m","song":{"title":"T","genre":"rock","key":{"root":"E","mode":"minor"},"scale":"minorPentatonic",
        "bpm":100,"timeSignature":{"beats":4,"beatUnit":4},"bars":1,"sections":[{"name":"verse","startBar":0,"bars":1}],
        "notes":[{"pitchMidi":64,"startBeat":0,"durationBeats":1,"velocity":90,"technique":"normal"}]}}"""
        val c = AIContract.composition(FWordJson.decodeFromString(AIContract.Response.serializer(), json), GenerationRequest(bars = 1)).composition
        assertEquals(1, c.notes.size); assertEquals(64, c.notes[0].pitch); assertEquals(48, c.notes[0].duration)
        assertNotNull(c.notes[0].position)
    }

    @Test fun badOutputIsRepairedOrRejected() {
        fun song(notes: List<AIContract.NoteDTO>, bpm: Int = 100, version: Int = 1) = AIContract.Response(
            AIContract.Song("x", "rock", AIContract.KeyDTO("A", "minor"), "minor", bpm, AIContract.TimeSignatureDTO(4, 4), 2, emptyList(), notes), "m", version)
        val req = GenerationRequest(key = MusicKey(9, KeyMode.MINOR), bars = 2)
        val messy = song(listOf(
            AIContract.NoteDTO(57, 0.0, 2.0, 90, "normal"), AIContract.NoteDTO(60, 0.0, 1.0, 90, "normal"),
            AIContract.NoteDTO(64, 1.0, 1.0, 300, "hammerOn"), AIContract.NoteDTO(21, 2.01, 0.5, 80, "unknown"),
            AIContract.NoteDTO(69, 12.0, 1.0, 80, "normal")))
        val fixed = AIContract.composition(messy, req)
        assertTrue(CompositionValidator().validate(fixed.composition).isValid)
        assertEquals(3, fixed.composition.notes.size)
        assertFalse(fixed.warnings.isEmpty())
        val one = listOf(AIContract.NoteDTO(60, 0.0, 1.0, 9, "normal"))
        assertFailsWith<AIContract.ConversionError> { AIContract.composition(song(emptyList()), req) }
        assertFailsWith<AIContract.ConversionError> { AIContract.composition(song(one, bpm = 500), req) }
        assertFailsWith<AIContract.ConversionError> { AIContract.composition(song(one, version = 2), req) }
    }

    @Test fun requestCarriesPlayableRange() {
        val r = AIContract.Request.from(GenerationRequest(difficulty = Difficulty.BEGINNER, tuning = Tuning.DROP_D, capo = 2))
        assertEquals(40, r.playableRange.lowestMidi); assertEquals(76, r.playableRange.highestMidi)
        assertEquals(listOf(38, 45, 50, 55, 59, 64), r.tuning.openStringsMidi)
    }
}
