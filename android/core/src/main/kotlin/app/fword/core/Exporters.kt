// Port of FWordCore Export/MIDIExporter.swift and Export/MusicXMLExporter.swift.
package app.fword.core

import java.io.ByteArrayOutputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min

/**
 * Standard MIDI File (format 1): a conductor track (tempo, meter, key) and one guitar track.
 * Bends and slides become pitch-bend events (range 4 semitones via RPN 0), vibrato CC1.
 */
object MIDIExporter {
    const val TICKS_PER_QUARTER = 480
    /** Name of the chord track; the MIDI reader turns a track with this name back into chords. */
    const val CHORD_TRACK_NAME = "Chords"
    private const val BEND_RANGE = 4.0

    private class TrackWriter {
        val bytes = ByteArrayOutputStream()
        var lastTick = 0
        fun delta(tick: Int) {
            val d = max(0, tick - lastTick)
            lastTick = max(lastTick, tick)
            bytes.write(vlq(d))
        }
        fun event(tick: Int, b: ByteArray) { delta(tick); bytes.write(b) }
        fun meta(tick: Int, type: Int, payload: ByteArray) {
            delta(tick)
            bytes.write(0xFF); bytes.write(type); bytes.write(vlq(payload.size)); bytes.write(payload)
        }
    }

    private fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    fun vlq(value: Int): ByteArray {
        var v = max(0, value)
        val out = ArrayList<Int>()
        out.add(v and 0x7F)
        v = v shr 7
        while (v > 0) { out.add(0, (v and 0x7F) or 0x80); v = v shr 7 }
        return ByteArray(out.size) { out[it].toByte() }
    }

    fun pitchBend(ch: Int, semitones: Double): ByteArray {
        val v = Math.round(8192 + semitones / BEND_RANGE * 8191).toInt().coerceIn(0, 16383)
        return bytes(0xE0 or ch, v and 0x7F, (v shr 7) and 0x7F)
    }

    fun export(c: Composition): ByteArray {
        val scale = TICKS_PER_QUARTER / Ticks.PER_QUARTER
        val conductor = TrackWriter()
        conductor.meta(0, 0x03, "F WORD – ${c.title}".toByteArray(Charsets.UTF_8))
        val us = 60_000_000 / max(1, c.tempo)
        conductor.meta(0, 0x51, bytes((us shr 16) and 0xFF, (us shr 8) and 0xFF, us and 0xFF))
        val denomPower = log2(c.timeSignature.beatUnit.toDouble()).toInt()
        conductor.meta(0, 0x58, bytes(c.timeSignature.beats, denomPower, 24, 8))
        conductor.meta(0, 0x59, bytes(c.key.fifths.coerceIn(-7, 7) and 0xFF, if (c.key.mode == KeyMode.MINOR) 1 else 0))
        for (s in c.sections) conductor.meta(s.startBar * c.timeSignature.measureTicks * scale, 0x06, s.kind.displayName.toByteArray())
        conductor.meta(c.totalTicks * scale, 0x2F, ByteArray(0))

        val track = TrackWriter()
        val ch = 0
        track.meta(0, 0x03, c.guitarType.displayName.toByteArray())
        track.event(0, bytes(0xC0 or ch, c.guitarType.generalMIDIProgram))
        track.event(0, bytes(0xB0 or ch, 101, 0)); track.event(0, bytes(0xB0 or ch, 100, 0))
        track.event(0, bytes(0xB0 or ch, 6, BEND_RANGE.toInt())); track.event(0, bytes(0xB0 or ch, 38, 0))
        track.event(0, bytes(0xB0 or ch, 101, 127)); track.event(0, bytes(0xB0 or ch, 100, 127))

        data class Ev(val tick: Int, val order: Int, val b: ByteArray)
        val events = mutableListOf<Ev>()
        val notes = c.sortedNotes()
        for ((i, n) in notes.withIndex()) {
            val on = n.start * scale
            val off = n.end * scale
            val bend = n.bendSemitones
            if (n.technique == Technique.SLIDE && i > 0) {
                val diff = (notes[i - 1].pitch - n.pitch).toDouble()
                val steps = 6
                val glide = max(1, min(n.duration * scale / 2, 120))
                for (k in 0..steps) events += Ev(on + glide * k / steps, 0, pitchBend(ch, diff * (1 - k.toDouble() / steps)))
            } else if (n.technique == Technique.BEND && bend != null) {
                val steps = 8
                val rise = max(1, min(n.duration * scale / 3, 240))
                for (k in 0..steps) events += Ev(on + rise * k / steps, 1, pitchBend(ch, bend * k / steps))
            } else {
                events += Ev(on, 0, pitchBend(ch, 0.0))
            }
            if (n.technique == Technique.VIBRATO) {
                events += Ev(on + min(n.duration * scale / 4, 240), 1, bytes(0xB0 or ch, 1, 70))
                events += Ev(off, 0, bytes(0xB0 or ch, 1, 0))
            }
            val velocity = (if (n.technique == Technique.PALM_MUTE) n.velocity - 10 else n.velocity).coerceIn(1, 127)
            val length = if (n.technique == Technique.PALM_MUTE) max(scale, (off - on) * 2 / 3) else off - on
            events += Ev(on, 2, bytes(0x90 or ch, n.pitch, velocity))
            events += Ev(on + length, -1, bytes(0x80 or ch, n.pitch, 0))
        }
        events.sortWith(compareBy<Ev>({ it.tick }, { it.order }))
        for (e in events) track.event(e.tick, e.b)
        track.event((notes.lastOrNull()?.end ?: 0) * scale, pitchBend(ch, 0.0))
        track.meta(max(c.totalTicks * scale, track.lastTick), 0x2F, ByteArray(0))

        val tracks = mutableListOf(conductor, track)
        if (c.chords.isNotEmpty()) {
            // A soft pad (General MIDI program 90, warm pad) with each chord symbol as a text event.
            val pad = TrackWriter()
            val pch = 1
            pad.meta(0, 0x03, CHORD_TRACK_NAME.toByteArray())
            pad.event(0, bytes(0xC0 or pch, 89))
            val cache = ChordInfo.Cache()
            var previous: List<Int>? = null
            class PadEv(val tick: Int, val order: Int, val text: String?, val b: ByteArray)
            val all = mutableListOf<PadEv>()
            for (chord in c.chords.sortedBy { it.start }) {
                val info = cache.info(chord.symbol) ?: continue
                val voicing = PadVoicer.voice(info, previous)
                previous = voicing
                all += PadEv(chord.start * scale, 2, info.symbol, ByteArray(0))
                for (p in voicing) {
                    all += PadEv(chord.start * scale, 1, null, bytes(0x90 or pch, p, 62))
                    all += PadEv(chord.end * scale, 0, null, bytes(0x80 or pch, p, 0))
                }
            }
            all.sortWith(compareBy<PadEv>({ it.tick }, { it.order }))
            for (e in all) if (e.text != null) pad.meta(e.tick, 0x01, e.text.toByteArray(Charsets.UTF_8)) else pad.event(e.tick, e.b)
            pad.meta(max(c.totalTicks * scale, pad.lastTick), 0x2F, ByteArray(0))
            tracks += pad
        }

        val out = ByteArrayOutputStream()
        fun be32(v: Int) { out.write((v shr 24) and 0xFF); out.write((v shr 16) and 0xFF); out.write((v shr 8) and 0xFF); out.write(v and 0xFF) }
        fun be16(v: Int) { out.write((v shr 8) and 0xFF); out.write(v and 0xFF) }
        out.write("MThd".toByteArray()); be32(6); be16(1); be16(tracks.size); be16(TICKS_PER_QUARTER)
        for (t in tracks) {
            val b = t.bytes.toByteArray()
            out.write("MTrk".toByteArray()); be32(b.size); out.write(b)
        }
        return out.toByteArray()
    }
}

/** Minimal Standard MIDI File reader, used by tests to verify exports. */
class MIDIFileSummary(data: ByteArray) {
    val format: Int
    val trackCount: Int
    val division: Int
    val noteOns = mutableListOf<Triple<Int, Int, Int>>() // tick, pitch, velocity
    var tempoMicroseconds: Int? = null
    val programs = mutableListOf<Int>()

    init {
        val b = IntArray(data.size) { data[it].toInt() and 0xFF }
        fun u32(i: Int) = (b[i] shl 24) or (b[i + 1] shl 16) or (b[i + 2] shl 8) or b[i + 3]
        fun u16(i: Int) = (b[i] shl 8) or b[i + 1]
        require(b.size >= 14 && String(data, 0, 4) == "MThd") { "not a MIDI file" }
        format = u16(8); trackCount = u16(10); division = u16(12)
        var p = 14
        repeat(trackCount) {
            require(p + 8 <= b.size && String(data, p, 4) == "MTrk") { "bad track" }
            val len = u32(p + 4)
            var i = p + 8
            val end = i + len
            require(end <= b.size)
            var tick = 0
            var running = 0
            fun readVLQ(): Int {
                var v = 0
                while (i < end) { val c = b[i]; i++; v = (v shl 7) or (c and 0x7F); if (c and 0x80 == 0) break }
                return v
            }
            while (i < end) {
                tick += readVLQ()
                var status = b[i]
                if (status and 0x80 != 0) { i++; running = status } else status = running
                when (status) {
                    0xFF -> {
                        val type = b[i]; i++
                        val l = readVLQ()
                        if (type == 0x51 && l == 3) tempoMicroseconds = (b[i] shl 16) or (b[i + 1] shl 8) or b[i + 2]
                        i += l
                    }
                    0xF0, 0xF7 -> i += readVLQ()
                    else -> {
                        val kind = status and 0xF0
                        if (kind == 0xC0 || kind == 0xD0) {
                            if (kind == 0xC0) programs += b[i]
                            i++
                        } else {
                            val d1 = b[i]; val d2 = b[i + 1]; i += 2
                            if (kind == 0x90 && d2 > 0) noteOns += Triple(tick, d1, d2)
                        }
                    }
                }
            }
            p = end
        }
    }
}

/**
 * MusicXML 4.0 (partwise) with two staves: standard notation (treble 8vb clef) and TAB with
 * string/fret, tuning and capo. Uses the on-screen layout, so durations, ties, triplets and
 * accidentals match what the user sees.
 */
object MusicXMLExporter {
    fun export(c: Composition): String {
        val layout = NotationLayout(c, 1_000_000.0)
        val measures = layout.systems.flatMap { it.measures }
        val byID = c.notes.associateBy { it.id }
        val sorted = c.sortedNotes()
        val nextTechnique = mutableMapOf<String, Technique>()
        for (i in 0 until sorted.size - 1) if (sorted[i + 1].technique.isLegatoFromPrevious) nextTechnique[sorted[i].id] = sorted[i + 1].technique

        val x = StringBuilder()
        x.append("""<?xml version="1.0" encoding="UTF-8" standalone="no"?>
<!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 4.0 Partwise//EN" "http://www.musicxml.org/dtds/partwise.dtd">
<score-partwise version="4.0">
  <work><work-title>${esc(c.title)}</work-title></work>
  <identification>
    <encoding><software>F WORD</software><encoding-date>${isoDate(c.createdAt)}</encoding-date></encoding>
  </identification>
  <part-list>
    <score-part id="P1">
      <part-name>${esc(c.guitarType.displayName)}</part-name>
      <score-instrument id="P1-I1"><instrument-name>${esc(c.guitarType.displayName)}</instrument-name></score-instrument>
      <midi-instrument id="P1-I1"><midi-channel>1</midi-channel><midi-program>${c.guitarType.generalMIDIProgram + 1}</midi-program></midi-instrument>
    </score-part>
  </part-list>
  <part id="P1">
""")
        val mt = c.timeSignature.measureTicks
        for (m in measures) {
            x.append("    <measure number=\"${m.index + 1}\">\n")
            if (m.index == 0) {
                x.append(attributes(c))
                x.append("""      <direction placement="above">
        <direction-type><metronome><beat-unit>quarter</beat-unit><per-minute>${c.tempo}</per-minute></metronome></direction-type>
        <staff>1</staff><sound tempo="${c.tempo}"/>
      </direction>
""")
            }
            m.sectionLabel?.let { x.append("      <direction placement=\"above\"><direction-type><rehearsal>${esc(it)}</rehearsal></direction-type><staff>1</staff></direction>\n") }
            val measureChords = c.chords.filter { it.start >= m.startTick && it.start < m.endTick }
            for (staff in 1..2) {
                if (staff == 2) x.append("      <backup><duration>$mt</duration></backup>\n")
                val openTriplet = booleanArrayOf(false)
                for ((k, it) in m.items.withIndex()) {
                    if (staff == 1) {
                        // Chord symbols go just before the note or rest they start under.
                        val last = k == m.items.size - 1
                        for (ch in measureChords) {
                            if (ch.start >= it.start && (ch.start < it.start + it.duration || last)) x.append(harmony(ch.symbol, ch.start - it.start))
                        }
                    }
                    x.append(note(it, staff, it.noteID?.let { id -> byID[id] }, c, m.items, it.noteID?.let { id -> nextTechnique[id] }, openTriplet))
                }
            }
            if (m.index == measures.size - 1) x.append("      <barline location=\"right\"><bar-style>light-heavy</bar-style></barline>\n")
            x.append("    </measure>\n")
        }
        x.append("  </part>\n</score-partwise>\n")
        return x.toString()
    }

    private fun attributes(c: Composition): String {
        val tuning = StringBuilder()
        for ((line, midi) in c.tuning.openStrings.withIndex()) {
            val sp = PitchSpeller.spell(midi, 0)
            tuning.append("          <staff-tuning line=\"${line + 1}\"><tuning-step>${sp.stepLetter}</tuning-step>")
            if (sp.alter != 0) tuning.append("<tuning-alter>${sp.alter}</tuning-alter>")
            tuning.append("<tuning-octave>${sp.octave}</tuning-octave></staff-tuning>\n")
        }
        val capo = if (c.capo > 0) "          <capo>${c.capo}</capo>\n" else ""
        return """      <attributes>
        <divisions>${Ticks.PER_QUARTER}</divisions>
        <key><fifths>${c.key.fifths}</fifths><mode>${c.key.mode.raw}</mode></key>
        <time><beats>${c.timeSignature.beats}</beats><beat-type>${c.timeSignature.beatUnit}</beat-type></time>
        <staves>2</staves>
        <clef number="1"><sign>G</sign><line>2</line><clef-octave-change>-1</clef-octave-change></clef>
        <clef number="2"><sign>TAB</sign><line>5</line></clef>
        <staff-details number="2">
          <staff-lines>6</staff-lines>
$tuning$capo        </staff-details>
      </attributes>
"""
    }

    private fun typeName(v: NoteValue) = when (v) {
        NoteValue.WHOLE -> "whole"; NoteValue.HALF -> "half"; NoteValue.QUARTER -> "quarter"
        NoteValue.EIGHTH -> "eighth"; NoteValue.SIXTEENTH -> "16th"; NoteValue.THIRTY_SECOND -> "32nd"
    }

    private fun note(it: LayoutItem, staff: Int, n: NoteEvent?, c: Composition, items: List<LayoutItem>, nextTechnique: Technique?, openTriplet: BooleanArray): String {
        val voice = if (staff == 1) 1 else 5
        val s = StringBuilder("      <note>\n")
        val wholeRest = n == null && items.size == 1 && it.value == NoteValue.WHOLE
        if (n != null) {
            val sp = PitchSpeller.spell(n.pitch, c.key.fifths)
            s.append("        <pitch><step>${sp.stepLetter}</step>")
            if (sp.alter != 0) s.append("<alter>${sp.alter}</alter>")
            s.append("<octave>${sp.octave}</octave></pitch>\n")
        } else {
            s.append(if (wholeRest) "        <rest measure=\"yes\"/>\n" else "        <rest/>\n")
        }
        s.append("        <duration>${it.duration}</duration>\n")
        if (n != null) {
            if (it.isTieContinuation) s.append("        <tie type=\"stop\"/>\n")
            if (it.tiedToNext) s.append("        <tie type=\"start\"/>\n")
        }
        s.append("        <voice>$voice</voice>\n")
        if (!wholeRest) {
            s.append("        <type>${typeName(it.value)}</type>\n")
            repeat(it.dots) { s.append("        <dot/>\n") }
        }
        val acc = it.accidental
        if (staff == 1 && n != null && acc != null) {
            val name = when (acc) {
                Accidental.SHARP -> "sharp"; Accidental.FLAT -> "flat"; Accidental.NATURAL -> "natural"
                Accidental.DOUBLE_SHARP -> "double-sharp"; Accidental.DOUBLE_FLAT -> "flat-flat"
            }
            s.append("        <accidental>$name</accidental>\n")
        }
        if (it.isTriplet) s.append("        <time-modification><actual-notes>3</actual-notes><normal-notes>2</normal-notes></time-modification>\n")
        if (staff == 1 && n != null && it.value.hasStem) s.append("        <stem>${if (it.stemUp) "up" else "down"}</stem>\n")
        s.append("        <staff>$staff</staff>\n")
        val g = it.beamGroup
        if (g != null && it.value.flagCount > 0) {
            val groupItems = items.filter { o -> o.beamGroup == g }
            val pos = groupItems.indexOfFirst { o -> o.id == it.id }.coerceAtLeast(0)
            val kind = if (pos == 0) "begin" else if (pos == groupItems.size - 1) "end" else "continue"
            for (level in 1..it.value.flagCount) s.append("        <beam number=\"$level\">$kind</beam>\n")
        }
        val notations = StringBuilder()
        if (n != null) {
            if (it.isTieContinuation) notations.append("<tied type=\"stop\"/>")
            if (it.tiedToNext) notations.append("<tied type=\"start\"/>")
        }
        val tg = it.tripletGroup
        if (it.isTriplet && tg != null) {
            val group = items.filter { o -> o.tripletGroup == tg }
            if (group.firstOrNull()?.id == it.id) { notations.append("<tuplet type=\"start\" bracket=\"yes\"/>"); openTriplet[0] = true }
            if (group.lastOrNull()?.id == it.id && openTriplet[0]) { notations.append("<tuplet type=\"stop\"/>"); openTriplet[0] = false }
        }
        if (n != null) {
            val technical = StringBuilder()
            val pos = n.position
            if (staff == 2 && pos != null) technical.append("<string>${pos.string}</string><fret>${pos.fret}</fret>")
            val first = !it.isTieContinuation
            val last = !it.tiedToNext
            if (first) {
                when (n.technique) {
                    Technique.HAMMER_ON -> technical.append("<hammer-on type=\"stop\"/>")
                    Technique.PULL_OFF -> technical.append("<pull-off type=\"stop\"/>")
                    Technique.BEND -> technical.append("<bend><bend-alter>${formatNumber(n.bendSemitones ?: 2.0)}</bend-alter></bend>")
                    Technique.PALM_MUTE -> technical.append("<other-technical>P.M.</other-technical>")
                    else -> {}
                }
                if (n.technique == Technique.SLIDE) notations.append("<slide type=\"stop\" line-type=\"solid\"/>")
            }
            if (last && nextTechnique != null) {
                when (nextTechnique) {
                    Technique.HAMMER_ON -> technical.append("<hammer-on type=\"start\">H</hammer-on>")
                    Technique.PULL_OFF -> technical.append("<pull-off type=\"start\">P</pull-off>")
                    Technique.SLIDE -> notations.append("<slide type=\"start\" line-type=\"solid\"/>")
                    else -> {}
                }
            }
            if (technical.isNotEmpty()) notations.append("<technical>$technical</technical>")
            if (n.technique == Technique.VIBRATO && first) notations.append("<ornaments><wavy-line type=\"start\"/><wavy-line type=\"stop\"/></ornaments>")
        }
        if (notations.isNotEmpty()) s.append("        <notations>$notations</notations>\n")
        s.append("      </note>\n")
        return s.toString()
    }

    internal fun formatNumber(v: Double): String = if (v == Math.rint(v)) v.toInt().toString() else String.format(Locale.US, "%.1f", v)

    /** MusicXML kind values for the chord types the app writes (anything else is "other" with the symbol as its display text). */
    internal val harmonyKinds = mapOf(
        "" to "major", "m" to "minor", "aug" to "augmented", "dim" to "diminished", "7" to "dominant", "maj7" to "major-seventh",
        "m7" to "minor-seventh", "dim7" to "diminished-seventh", "7#5" to "augmented-seventh", "m7b5" to "half-diminished",
        "m(maj7)" to "major-minor", "6" to "major-sixth", "m6" to "minor-sixth", "9" to "dominant-ninth", "maj9" to "major-ninth",
        "m9" to "minor-ninth", "11" to "dominant-11th", "m11" to "minor-11th", "13" to "dominant-13th", "maj13" to "major-13th",
        "m13" to "minor-13th", "sus2" to "suspended-second", "sus4" to "suspended-fourth", "5" to "power",
    )

    internal fun harmony(symbol: String, offset: Int): String {
        val info = ChordInfo.of(symbol) ?: return ""
        fun step(name: String, tag: String): String {
            val letter = name.take(1)
            val rest = name.drop(1)
            val alter = rest.count { it == '#' } - rest.count { it == 'b' }
            return "<$tag-step>$letter</$tag-step>" + if (alter != 0) "<$tag-alter>$alter</$tag-alter>" else ""
        }
        val h = StringBuilder("      <harmony print-frame=\"no\">\n")
        h.append("        <root>${step(info.rootName, "root")}</root>\n")
        h.append("        <kind text=\"${esc(info.suffix)}\">${harmonyKinds[info.suffix] ?: "other"}</kind>\n")
        info.bassName?.let { h.append("        <bass>${step(it, "bass")}</bass>\n") }
        if (offset != 0) h.append("        <offset>$offset</offset>\n")
        h.append("        <staff>1</staff>\n      </harmony>\n")
        return h.toString()
    }

    fun esc(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;")

    private fun isoDate(ms: Long) = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(ms))
}
