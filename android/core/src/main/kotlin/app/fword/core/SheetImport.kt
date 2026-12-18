// Port of FWordCore Import/*.swift: opens MusicXML (.musicxml/.xml), compressed MusicXML (.mxl)
// and MIDI files as an editable single-line guitar melody. Guitar Pro, PDF and photos are not read.
package app.fword.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.helpers.DefaultHandler
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.StringReader
import java.util.zip.ZipInputStream
import javax.xml.parsers.SAXParserFactory
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt

@Serializable
enum class SheetFormat(val displayName: String) {
    @SerialName("musicXML") MUSIC_XML("MusicXML"),
    @SerialName("compressedMusicXML") COMPRESSED_MUSIC_XML("MusicXML (.mxl)"),
    @SerialName("midi") MIDI("MIDI");

    companion object { val fileExtensions = listOf("musicxml", "xml", "mxl", "mid", "midi") }
}

/** One instrument part (MusicXML) or track/channel (MIDI) of a sheet file. */
data class SheetPart(val id: String, val name: String, val noteCount: Int, val hasTab: Boolean, val isGuitar: Boolean)

data class SheetDocument(val format: SheetFormat, val title: String?, val parts: List<SheetPart>, val recommendedPartID: String?)

data class SheetImportResult(val composition: Composition, val format: SheetFormat, val partName: String, val warnings: List<String>)

class SheetImportError(message: String, val kind: Kind) : Exception(message) {
    enum class Kind { UNRECOGNIZED, UNSUPPORTED, MALFORMED, PART_NOT_FOUND, NO_NOTES }
    companion object {
        val unrecognized get() = SheetImportError("This file is not MusicXML (.musicxml, .xml, .mxl) or MIDI (.mid).", Kind.UNRECOGNIZED)
        fun unsupported(why: String) = SheetImportError(why, Kind.UNSUPPORTED)
        fun malformed(why: String) = SheetImportError(why, Kind.MALFORMED)
        val partNotFound get() = SheetImportError("That part is not in the file.", Kind.PART_NOT_FOUND)
        val noNotes get() = SheetImportError("The selected part has no notes that can be played on guitar.", Kind.NO_NOTES)
    }
}

// MARK: - Intermediate representation

internal class SheetEvent(
    var pitch: Int, var start: Int, var duration: Int, var velocity: Int = 90,
    var staff: Int = 1, var voice: String = "1", var fromTabStaff: Boolean = false,
    var position: FretPosition? = null, var technique: Technique? = null, var bend: Double? = null,
    var legatoToNext: Technique? = null, var tieStart: Boolean = false, var tieStop: Boolean = false,
) {
    val end get() = start + duration
    fun copy() = SheetEvent(pitch, start, duration, velocity, staff, voice, fromTabStaff, position, technique, bend, legatoToNext, tieStart, tieStop)
}

internal class SheetPartData(val id: String, val name: String, val program: Int?) {
    val events = mutableListOf<SheetEvent>()
    val tabStaves = mutableSetOf<Int>()
    var tuning: List<Int>? = null
    var capo: Int? = null
    var keyFifths: Int? = null
    var keyMode: KeyMode? = null
    var time: TimeSignature? = null
    val marks = mutableListOf<Pair<Int, String>>()
    /** Chord symbols (MusicXML `<harmony>`, or the chord track of an F WORD MIDI file). */
    val chords = mutableListOf<Pair<Int, String>>()
    var unreadableChords = 0
    val warnings = mutableListOf<String>()
    var skippedGrace = 0
    var skippedUnpitched = 0
    var offGrid = 0
    val hasTab get() = tabStaves.isNotEmpty()
    val isGuitar: Boolean
        get() {
            if (hasTab) return true
            if (program != null && program in 24..31) return true
            val n = name.lowercase()
            return listOf("guitar", "gtr", "gitar", "guitare", "chitarra").any { n.contains(it) }
        }
}

internal class ParsedSheet(val format: SheetFormat) {
    var title: String? = null
    val parts = mutableListOf<SheetPartData>()
    val tempos = mutableListOf<Pair<Int, Double>>()
    var keyFifths: Int? = null
    var keyMode: KeyMode? = null
    var time: TimeSignature? = null
    val rehearsalMarks = mutableListOf<Pair<Int, String>>()
    /** Chords that belong to no part (an F WORD MIDI chord track). */
    val chords = mutableListOf<Pair<Int, String>>()
    var hasRepeats = false
    var timeChanges = 0
    var keyChanges = 0
    var quantizedGrid: Int? = null
}

// MARK: - XML tree (SAX, no DTDs or external entities are ever loaded)

internal class XNode(val name: String, val attributes: Map<String, String>) {
    val children = mutableListOf<XNode>()
    val text = StringBuilder()
    fun child(n: String) = children.firstOrNull { it.name == n }
    fun all(n: String) = children.filter { it.name == n }
    fun has(n: String) = children.any { it.name == n }
    val trimmedText: String get() = text.toString().trim()
    fun value(n: String): String? = child(n)?.trimmedText
    fun int(n: String): Int? = value(n)?.let { it.toIntOrNull() ?: it.toDoubleOrNull()?.roundToInt() }
    fun double(n: String): Double? = value(n)?.toDoubleOrNull()
    fun descendants(n: String): List<XNode> = children.flatMap { (if (it.name == n) listOf(it) else emptyList()) + it.descendants(n) }
}

internal object XmlTree {
    fun parse(data: ByteArray): XNode {
        val factory = SAXParserFactory.newInstance()
        factory.isNamespaceAware = false
        factory.isValidating = false
        for ((feature, on) in listOf(
            "http://apache.org/xml/features/nonvalidating/load-external-dtd" to false,
            "http://xml.org/sax/features/external-general-entities" to false,
            "http://xml.org/sax/features/external-parameter-entities" to false,
        )) runCatching { factory.setFeature(feature, on) }
        var root: XNode? = null
        val stack = ArrayDeque<XNode>()
        val handler = object : DefaultHandler() {
            override fun resolveEntity(publicId: String?, systemId: String?) = InputSource(StringReader(""))
            override fun startElement(uri: String?, localName: String?, qName: String, attrs: Attributes) {
                val map = HashMap<String, String>()
                for (i in 0 until attrs.length) map[attrs.getQName(i)] = attrs.getValue(i)
                val e = XNode(qName, map)
                val parent = stack.lastOrNull()
                if (parent != null) parent.children += e else if (root == null) root = e
                stack.addLast(e)
            }
            override fun endElement(uri: String?, localName: String?, qName: String?) { stack.removeLastOrNull() }
            override fun characters(ch: CharArray, start: Int, length: Int) { stack.lastOrNull()?.text?.append(ch, start, length) }
        }
        try {
            factory.newSAXParser().parse(ByteArrayInputStream(data), handler)
        } catch (e: Exception) {
            throw SheetImportError.malformed("The file is not well-formed XML (${e.message ?: "parse error"}).")
        }
        return root ?: throw SheetImportError.malformed("The file is not well-formed XML.")
    }
}

// MARK: - MusicXML

internal object MusicXMLReader {
    /** MusicXML kind values -> the app's chord suffixes. */
    private val harmonySuffixes: Map<String, String> = mapOf(
        "major-ninth" to "maj9", "augmented-ninth" to "9#5", "dominant-seventh" to "7", "major-minor" to "m(maj7)",
        "Neapolitan" to "", "Italian" to "7", "French" to "7b5", "German" to "7", "Tristan" to "7b5", "pedal" to "", "none" to "",
    ) + MusicXMLExporter.harmonyKinds.entries.associate { it.value to it.key }

    /** A `<harmony>` element as a chord symbol the chord reader understands, or null. */
    internal fun harmonySymbol(h: XNode, chromatic: Int): String? {
        val root = h.child("root") ?: return null
        val step = root.value("root-step") ?: return null
        val kindNode = h.child("kind")
        val kind = kindNode?.trimmedText ?: "major"
        if (kind == "none") return null
        fun name(step: String, alter: Double?): String? {
            val pc = stepPC(step) ?: return null
            val a = Math.round(alter ?: 0.0).toInt()
            if (chromatic == 0) return step.uppercase() + if (a > 0) "#".repeat(a) else "b".repeat(-a)
            return PitchSpeller.name(pc + a + chromatic, a < 0)
        }
        val rootName = name(step, root.double("root-alter")) ?: return null
        var bass = ""
        h.child("bass")?.let { b -> b.value("bass-step")?.let { bs -> name(bs, b.double("bass-alter"))?.let { bass = "/$it" } } }
        val candidates = mutableListOf<String>()
        val text = kindNode?.attributes?.get("text")?.trim()
        if (!text.isNullOrEmpty() && kindNode.attributes["use-symbols"] != "yes") candidates += rootName + text + bass
        var suffix = harmonySuffixes[kind] ?: ""
        for (d in h.all("degree")) {
            val v = d.int("degree-value") ?: continue
            val type = d.value("degree-type") ?: continue
            val alter = Math.round(d.double("degree-alter") ?: 0.0).toInt()
            val acc = if (alter > 0) "#" else if (alter < 0) "b" else ""
            when (type) {
                "add" -> suffix += if (alter == 0) "add$v" else "$acc$v"
                "alter" -> suffix += "$acc$v"
            }
        }
        candidates += rootName + suffix + bass
        for (c in candidates) ChordInfo.of(c)?.let { return it.symbol }
        return null
    }

    private fun stepPC(step: String): Int? = mapOf("C" to 0, "D" to 2, "E" to 4, "F" to 5, "G" to 7, "A" to 9, "B" to 11)[step.uppercase()]

    fun read(data: ByteArray, format: SheetFormat): ParsedSheet {
        val root = XmlTree.parse(data)
        if (root.name == "score-timewise") {
            throw SheetImportError.unsupported("Timewise MusicXML is not supported. Export partwise MusicXML (the usual choice) and try again.")
        }
        if (root.name != "score-partwise") throw SheetImportError.unrecognized
        val sheet = ParsedSheet(format)
        sheet.title = root.child("work")?.value("work-title")?.ifBlank { null }
            ?: root.value("movement-title")?.ifBlank { null }
            ?: root.all("credit").firstNotNullOfOrNull { it.value("credit-words")?.ifBlank { null } }

        val info = HashMap<String, Pair<String, Int?>>()
        for (sp in root.child("part-list")?.all("score-part") ?: emptyList()) {
            val id = sp.attributes["id"] ?: ""
            val name = sp.value("part-name")?.ifBlank { null } ?: sp.child("score-instrument")?.value("instrument-name")?.ifBlank { null } ?: id
            info[id] = name to sp.child("midi-instrument")?.int("midi-program")?.let { it - 1 }
        }
        for ((pi, part) in root.all("part").withIndex()) {
            val id = part.attributes["id"] ?: "P${pi + 1}"
            val (name, program) = info[id] ?: ("Part ${pi + 1}" to null)
            val p = SheetPartData(id, name, program)
            readPart(part, p, sheet, pi == 0)
            if (sheet.keyFifths == null && p.keyFifths != null) { sheet.keyFifths = p.keyFifths; sheet.keyMode = p.keyMode }
            if (sheet.time == null) sheet.time = p.time
            sheet.parts += p
        }
        return sheet
    }

    private class Local(val ev: SheetEvent, val divisions: Int)

    private fun readPart(part: XNode, p: SheetPartData, sheet: ParsedSheet, isFirstPart: Boolean) {
        var divisions = 1
        var measureStartTicks = 0
        var chromatic = 0
        var octaveChange = 0
        val staffTuning = HashMap<Int, Map<Int, Int>>()
        val staffCapo = HashMap<Int, Int>()
        var time = TimeSignature.FOUR_FOUR
        var sawTime = false
        var sawKey = false
        var tempoSeen = false

        for ((mi, measure) in part.all("measure").withIndex()) {
            var cursor = 0
            var maxCursor = 0
            var lastOnset = 0
            val local = mutableListOf<Local>()
            val localMarks = mutableListOf<Triple<Int, Int, String>>()
            val localTempos = mutableListOf<Triple<Int, Int, Double>>()
            val localChords = mutableListOf<Triple<Int, Int, String>>()

            for (el in measure.children) {
                when (el.name) {
                    "attributes" -> {
                        el.int("divisions")?.takeIf { it > 0 }?.let { divisions = it }
                        val key = el.child("key")
                        val fifths = key?.int("fifths")
                        if (key != null && fifths != null) {
                            if (!sawKey) {
                                p.keyFifths = fifths.coerceIn(-7, 7)
                                p.keyMode = when (key.value("mode")?.lowercase()) { "major" -> KeyMode.MAJOR; "minor" -> KeyMode.MINOR; else -> null }
                                sawKey = true
                            } else if (fifths != p.keyFifths && isFirstPart) sheet.keyChanges++
                        }
                        el.child("time")?.let { t ->
                            val ts = parseTime(t)
                            if (ts != null) {
                                if (!sawTime) { time = ts; p.time = ts; sawTime = true }
                                else if (ts != p.time) { if (isFirstPart) sheet.timeChanges++; time = ts }
                            } else if (!sawTime) {
                                p.warnings += "The time signature could not be read; 4/4 is used."
                                sawTime = true
                            }
                        }
                        for (clef in el.all("clef")) if (clef.value("sign")?.uppercase() == "TAB") {
                            p.tabStaves += clef.attributes["number"]?.toIntOrNull() ?: 1
                        }
                        for (sd in el.all("staff-details")) {
                            val staff = sd.attributes["number"]?.toIntOrNull() ?: 1
                            val lines = HashMap<Int, Int>()
                            for (st in sd.all("staff-tuning")) {
                                val line = st.attributes["line"]?.toIntOrNull() ?: continue
                                val pc = st.value("tuning-step")?.let { stepPC(it) } ?: continue
                                val oct = st.int("tuning-octave") ?: continue
                                lines[line] = (oct + 1) * 12 + pc + (st.double("tuning-alter") ?: 0.0).roundToInt()
                            }
                            if (lines.isNotEmpty()) staffTuning[staff] = lines
                            sd.int("capo")?.let { staffCapo[staff] = it }
                        }
                        el.child("transpose")?.let { tr ->
                            chromatic = tr.int("chromatic") ?: 0
                            octaveChange = tr.int("octave-change") ?: 0
                        }
                    }
                    "note" -> {
                        if (el.has("grace")) { p.skippedGrace++; continue }
                        val dur = maxOf(0, el.int("duration") ?: 0)
                        val isChord = el.has("chord")
                        val onset = if (isChord) lastOnset else cursor
                        if (!isChord) {
                            lastOnset = cursor
                            cursor += dur
                            maxCursor = maxOf(maxCursor, cursor)
                        }
                        if (el.has("rest") || el.has("cue") || dur == 0) continue
                        if (el.has("unpitched")) { p.skippedUnpitched++; continue }
                        val pe = el.child("pitch") ?: continue
                        val pc = pe.value("step")?.let { stepPC(it) } ?: continue
                        val oct = pe.int("octave") ?: continue
                        val written = (oct + 1) * 12 + pc + (pe.double("alter") ?: 0.0).roundToInt()
                        val ev = SheetEvent(written + chromatic + 12 * octaveChange, onset * Ticks.PER_QUARTER, dur * Ticks.PER_QUARTER)
                        ev.staff = el.int("staff") ?: 1
                        ev.voice = el.value("voice") ?: "1"
                        el.attributes["dynamics"]?.toDoubleOrNull()?.let { ev.velocity = (90 * it / 100).roundToInt().coerceIn(1, 127) }
                        for (t in el.all("tie")) {
                            if (t.attributes["type"] == "start") ev.tieStart = true
                            if (t.attributes["type"] == "stop") ev.tieStop = true
                        }
                        readNotations(el, ev)
                        local += Local(ev, divisions)
                    }
                    "backup" -> cursor = maxOf(0, cursor - maxOf(0, el.int("duration") ?: 0))
                    "forward" -> { cursor += maxOf(0, el.int("duration") ?: 0); maxCursor = maxOf(maxCursor, cursor) }
                    "direction" -> {
                        for (dt in el.all("direction-type")) {
                            for (r in dt.all("rehearsal")) if (r.trimmedText.isNotEmpty()) localMarks += Triple(cursor, divisions, r.trimmedText)
                            dt.child("metronome")?.let { m -> metronomeBPM(m)?.let { localTempos += Triple(cursor, divisions, it) } }
                        }
                        el.child("sound")?.attributes?.get("tempo")?.toDoubleOrNull()?.takeIf { it > 0 }?.let { localTempos += Triple(cursor, divisions, it) }
                    }
                    "sound" -> el.attributes["tempo"]?.toDoubleOrNull()?.takeIf { it > 0 }?.let { localTempos += Triple(cursor, divisions, it) }
                    "harmony" -> {
                        val symbol = harmonySymbol(el, chromatic)
                        if (symbol != null) localChords += Triple(maxOf(0, cursor + (el.int("offset") ?: 0)), divisions, symbol) else p.unreadableChords++
                    }
                    "barline" -> if (el.child("repeat")?.attributes?.get("direction") == "backward" || el.has("ending")) sheet.hasRepeats = true
                }
            }

            // A short first measure is a pickup: it sits at the end of bar 1.
            val nominal = time.measureTicks
            val actualTicks = (maxCursor.toDouble() * Ticks.PER_QUARTER / divisions).roundToInt()
            var shift = 0
            var length = maxOf(actualTicks, nominal)
            if (mi == 0 && actualTicks in 1 until nominal) {
                shift = nominal - actualTicks
                length = nominal
            } else if (measure.attributes["implicit"] == "yes" && actualTicks > 0 && mi > 0) {
                length = actualTicks
            }
            val g = CompositionValidator.GRID_TICKS
            fun ticks(times48: Int, div: Int): Pair<Int, Boolean> {
                val exact = times48 % div == 0 && (times48 / div) % g == 0
                return ((times48.toDouble() / div / g).roundToInt() * g) to exact
            }
            for (l in local) {
                val ev = l.ev
                val (s, e1) = ticks(ev.start, l.divisions)
                val (d, e2) = ticks(ev.duration, l.divisions)
                if (!e1 || !e2) p.offGrid++
                ev.start = measureStartTicks + shift + s
                ev.duration = maxOf(g, d)
                p.events += ev
            }
            for ((c, div, label) in localMarks) p.marks += (measureStartTicks + shift + c * Ticks.PER_QUARTER / div) to label
            for ((c, div, symbol) in localChords) {
                val t = measureStartTicks + shift + c * Ticks.PER_QUARTER / div
                p.chords += (t / g * g) to symbol
            }
            if (isFirstPart || !tempoSeen) {
                for ((c, div, bpm) in localTempos) sheet.tempos += (measureStartTicks + shift + c * Ticks.PER_QUARTER / div) to bpm
            }
            tempoSeen = sheet.tempos.isNotEmpty()
            measureStartTicks += length
        }

        val tuningStaff = p.tabStaves.sorted().firstOrNull { staffTuning[it] != null } ?: staffTuning.keys.sorted().firstOrNull()
        if (tuningStaff != null) staffTuning[tuningStaff]?.let { lines -> p.tuning = lines.keys.sorted().map { lines.getValue(it) } }
        val capoStaff = tuningStaff ?: p.tabStaves.sorted().firstOrNull()
        p.capo = if (capoStaff != null) staffCapo[capoStaff] else staffCapo.values.firstOrNull()
        for (ev in p.events) if (ev.staff in p.tabStaves) ev.fromTabStaff = true
    }

    private fun readNotations(note: XNode, ev: SheetEvent) {
        for (n in note.all("notations")) {
            for (t in n.all("tied")) {
                if (t.attributes["type"] == "start") ev.tieStart = true
                if (t.attributes["type"] == "stop") ev.tieStop = true
            }
            for (s in n.all("slide") + n.all("glissando")) {
                if (s.attributes["type"] == "stop") ev.technique = ev.technique ?: Technique.SLIDE
                if (s.attributes["type"] == "start") ev.legatoToNext = Technique.SLIDE
            }
            for (o in n.all("ornaments")) if (o.has("wavy-line") || o.has("vibrato")) ev.technique = ev.technique ?: Technique.VIBRATO
            for (tech in n.all("technical")) {
                val s = tech.int("string")
                val f = tech.int("fret")
                if (s != null && f != null) ev.position = FretPosition(s, f)
                for (h in tech.all("hammer-on")) {
                    if (h.attributes["type"] == "stop") ev.technique = Technique.HAMMER_ON
                    if (h.attributes["type"] == "start") ev.legatoToNext = Technique.HAMMER_ON
                }
                for (h in tech.all("pull-off")) {
                    if (h.attributes["type"] == "stop") ev.technique = Technique.PULL_OFF
                    if (h.attributes["type"] == "start") ev.legatoToNext = Technique.PULL_OFF
                }
                tech.child("bend")?.let { b ->
                    val alter = b.double("bend-alter") ?: 0.0
                    if (alter > 0 && !b.has("release") && !b.has("pre-bend")) { ev.technique = Technique.BEND; ev.bend = alter }
                }
                for (o in tech.all("other-technical")) {
                    val t = o.trimmedText.lowercase()
                    if (t.contains("p.m") || t.contains("palm")) ev.technique = ev.technique ?: Technique.PALM_MUTE
                }
            }
        }
    }

    private fun parseTime(t: XNode): TimeSignature? {
        if (t.has("senza-misura")) return null
        val beats = t.value("beats")?.toIntOrNull() ?: return null
        val unit = t.int("beat-type") ?: return null
        return TimeSignature(beats, unit).takeIf { it.isValid }
    }

    private fun metronomeBPM(m: XNode): Double? {
        val unit = m.value("beat-unit") ?: return null
        val perMinute = m.double("per-minute")?.takeIf { it > 0 } ?: return null
        var q = mapOf("whole" to 4.0, "half" to 2.0, "quarter" to 1.0, "eighth" to 0.5, "16th" to 0.25)[unit] ?: return null
        if (m.has("beat-unit-dot")) q *= 1.5
        return perMinute * q
    }
}

// MARK: - MIDI

internal object MIDIReader {
    private class Reader(val b: ByteArray) {
        var pos = 0
        fun u8(): Int { if (pos >= b.size) throw SheetImportError.malformed("The MIDI file is truncated."); return b[pos++].toInt() and 0xFF }
        fun u16() = (u8() shl 8) or u8()
        fun u32() = (u16().toLong() shl 16) or u16().toLong()
        fun tag() = String(byteArrayOf(u8().toByte(), u8().toByte(), u8().toByte(), u8().toByte()), Charsets.ISO_8859_1)
        fun varLen(): Int {
            var v = 0
            repeat(4) {
                val c = u8()
                v = (v shl 7) or (c and 0x7F)
                if (c and 0x80 == 0) return v
            }
            throw SheetImportError.malformed("The MIDI file has a damaged length value.")
        }
    }

    private data class Key(val track: Int, val channel: Int)
    private class Raw(val pitch: Int, val on: Int, val off: Int, val velocity: Int)

    val gmGuitarNames = listOf("Nylon Guitar", "Steel Guitar", "Jazz Guitar", "Clean Guitar", "Muted Guitar",
        "Overdrive Guitar", "Distortion Guitar", "Guitar Harmonics")

    fun read(data: ByteArray): ParsedSheet {
        val r = Reader(data)
        if (r.tag() != "MThd") throw SheetImportError.unrecognized
        val headerLen = r.u32().toInt()
        if (headerLen < 6) throw SheetImportError.malformed("The MIDI header is damaged.")
        r.u16()
        val trackCount = r.u16()
        val division = r.u16()
        r.pos += headerLen - 6
        if (division and 0x8000 != 0) throw SheetImportError.unsupported("MIDI files timed in SMPTE frames are not supported; export with beats (PPQ) timing.")
        val ppq = division
        if (ppq <= 0) throw SheetImportError.malformed("The MIDI header is damaged.")

        val sheet = ParsedSheet(SheetFormat.MIDI)
        val notes = LinkedHashMap<Key, MutableList<Raw>>()
        val programs = HashMap<Key, Int>()
        val trackNames = HashMap<Int, String>()
        val tempos = mutableListOf<Pair<Int, Double>>()
        val times = mutableListOf<Pair<Int, TimeSignature>>()
        val keys = mutableListOf<Triple<Int, Int, KeyMode>>()
        val marks = mutableListOf<Pair<Int, String>>()
        val texts = HashMap<Int, MutableList<Pair<Int, String>>>()
        var drums = 0

        for (t in 0 until trackCount) {
            if (r.pos + 8 > data.size) break
            val tag = r.tag()
            val len = r.u32().toInt()
            val end = minOf(data.size, r.pos + len)
            if (tag != "MTrk") { r.pos = end; continue }
            var tick = 0
            var status = 0
            val open = HashMap<Int, ArrayDeque<Pair<Int, Int>>>()
            while (r.pos < end) {
                tick += r.varLen()
                if (r.pos >= end) break
                val byte = data[r.pos].toInt() and 0xFF
                if (byte and 0x80 != 0) { status = byte; r.pos++ } else if (status == 0) throw SheetImportError.malformed("The MIDI track data is damaged.")
                when (status) {
                    0xFF -> {
                        val type = r.u8()
                        val l = r.varLen()
                        if (r.pos + l > end) throw SheetImportError.malformed("The MIDI track data is damaged.")
                        val payload = data.copyOfRange(r.pos, r.pos + l)
                        r.pos += l
                        when {
                            type == 0x03 -> trackNames[t] = String(payload, Charsets.UTF_8).trim()
                            type == 0x06 -> marks += tick to String(payload, Charsets.UTF_8)
                            type == 0x01 -> texts.getOrPut(t) { mutableListOf() } += tick to String(payload, Charsets.UTF_8)
                            type == 0x51 && l == 3 -> {
                                val us = ((payload[0].toInt() and 0xFF) shl 16) or ((payload[1].toInt() and 0xFF) shl 8) or (payload[2].toInt() and 0xFF)
                                if (us > 0) tempos += tick to 60_000_000.0 / us
                            }
                            type == 0x58 && l >= 2 -> times += tick to TimeSignature(payload[0].toInt() and 0xFF, 1 shl (payload[1].toInt() and 0xFF))
                            type == 0x59 && l == 2 -> keys += Triple(tick, payload[0].toInt(), if (payload[1].toInt() == 1) KeyMode.MINOR else KeyMode.MAJOR)
                            type == 0x2F -> r.pos = end
                        }
                        status = 0
                    }
                    0xF0, 0xF7 -> { r.pos += r.varLen(); status = 0 }
                    else -> {
                        val kind = status and 0xF0
                        val ch = status and 0x0F
                        val d1 = r.u8()
                        val d2 = if (kind != 0xC0 && kind != 0xD0) r.u8() else 0
                        val key = Key(t, ch)
                        if (kind == 0x90 && d2 > 0) {
                            if (ch == 9) { drums++; continue }
                            open.getOrPut(ch * 128 + d1) { ArrayDeque() }.addLast(tick to d2)
                            notes.getOrPut(key) { mutableListOf() }
                        } else if (kind == 0x80 || kind == 0x90) {
                            if (ch == 9) continue
                            val stack = open[ch * 128 + d1]
                            val first = stack?.removeFirstOrNull()
                            if (first != null && tick > first.first) notes.getOrPut(key) { mutableListOf() } += Raw(d1, first.first, tick, first.second)
                        } else if (kind == 0xC0) {
                            if (programs[key] == null) programs[key] = d1
                        }
                    }
                }
            }
            for ((k, stack) in open) for (s in stack) if (tick > s.first) {
                notes.getOrPut(Key(t, k / 128)) { mutableListOf() } += Raw(k % 128, s.first, tick, s.second)
            }
            r.pos = end
        }

        // An F WORD chord track (named "Chords", one text event per chord symbol) becomes the
        // chord track again instead of a part.
        val chordTicks = mutableListOf<Pair<Int, String>>()
        for ((t, name) in trackNames) {
            if (name != MIDIExporter.CHORD_TRACK_NAME) continue
            val symbols = (texts[t] ?: emptyList()).mapNotNull { e -> ChordInfo.of(e.second)?.let { e.first to it.symbol } }
            if (symbols.isEmpty()) continue
            chordTicks += symbols
            notes.keys.removeAll { it.track == t }
        }

        val all = notes.values.flatten()
        fun scaled(t: Int) = t.toDouble() * Ticks.PER_QUARTER / ppq
        var grid = CompositionValidator.GRID_TICKS
        val exact = all.all { n ->
            val a = scaled(n.on); val b = scaled(n.off)
            a == Math.rint(a) && b == Math.rint(b) && a.toInt() % 2 == 0 && b.toInt() % 2 == 0
        }
        if (!exact && all.isNotEmpty()) {
            fun error(g: Int) = all.sumOf { n -> val a = scaled(n.on); abs(a - Math.rint(a / g) * g) } / all.size
            grid = listOf(Ticks.SIXTEENTH, Ticks.EIGHTH_TRIPLET / 2, Ticks.THIRTY_SECOND).firstOrNull { error(it) <= 1.5 } ?: Ticks.THIRTY_SECOND
            sheet.quantizedGrid = grid
        }
        fun q(t: Int) = Math.rint(scaled(t) / grid).toInt() * grid

        for ((key, raw) in notes) {
            if (raw.isEmpty()) continue
            val p = SheetPartData("T${key.track + 1}C${key.channel + 1}", partName(trackNames[key.track], key.channel, programs[key]), programs[key])
            for (n in raw.sortedWith(compareBy<Raw>({ it.on }, { -it.pitch }))) {
                val s = q(n.on)
                val e = maxOf(s + grid, q(n.off))
                p.events += SheetEvent(n.pitch, s, e - s, n.velocity)
            }
            sheet.parts += p
        }
        if (drums > 0 && sheet.parts.isEmpty()) throw SheetImportError.unsupported("This MIDI file only has drums (channel 10).")

        fun toTicks(t: Int) = Math.rint(scaled(t)).toInt()
        sheet.tempos += tempos.sortedBy { it.first }.map { toTicks(it.first) to it.second }
        val sortedTimes = times.sortedBy { it.first }
        sortedTimes.firstOrNull()?.second?.takeIf { it.isValid }?.let { sheet.time = it }
        sheet.timeChanges = maxOf(0, sortedTimes.map { it.second.displayName }.toSet().size - 1)
        val sortedKeys = keys.sortedBy { it.first }
        sortedKeys.firstOrNull()?.let { sheet.keyFifths = it.second.coerceIn(-7, 7); sheet.keyMode = it.third }
        sheet.keyChanges = maxOf(0, sortedKeys.map { it.second }.toSet().size - 1)
        sheet.rehearsalMarks += marks.map { toTicks(it.first) to it.second }
        val g = CompositionValidator.GRID_TICKS
        sheet.chords += chordTicks.sortedBy { it.first }.map { toTicks(it.first) / g * g to it.second }
        val first = trackNames[0]
        sheet.title = if (first != null && notes.keys.none { it.track == 0 }) first.replace("F WORD – ", "").ifBlank { null } else null
        return sheet
    }

    private fun partName(track: String?, channel: Int, program: Int?): String {
        val parts = mutableListOf<String>()
        if (!track.isNullOrEmpty()) parts += track
        if (program != null && program in 24..31 && !(track ?: "").lowercase().contains("guitar")) parts += gmGuitarNames[program - 24]
        parts += "channel ${channel + 1}"
        return parts.joinToString(" · ")
    }
}

// MARK: - Importer

/**
 * Opens sheet-music files as an editable melody. A part is reduced to one line: chords keep their
 * top note, lower voices under the melody are left out, ties are joined and grace notes skipped.
 * TAB string/fret numbers are kept when they match the notes; everything else is fingered by
 * FretboardMapper. Every change is listed in the result's warnings.
 */
object SheetImporter {
    /** Hard cap on one file inside an .mxl archive, so a hostile archive cannot exhaust memory. */
    const val MAX_ENTRY_SIZE = 64 * 1024 * 1024

    fun detectFormat(data: ByteArray): SheetFormat? {
        if (data.size >= 4 && data[0] == 'M'.code.toByte() && data[1] == 'T'.code.toByte() && data[2] == 'h'.code.toByte() && data[3] == 'd'.code.toByte()) return SheetFormat.MIDI
        if (data.size >= 4 && data[0] == 0x50.toByte() && data[1] == 0x4B.toByte() && data[2] == 0x03.toByte() && data[3] == 0x04.toByte()) return SheetFormat.COMPRESSED_MUSIC_XML
        val head = String(data, 0, minOf(data.size, 64 * 1024), Charsets.UTF_8)
        if (head.contains("<score-partwise") || head.contains("<score-timewise")) return SheetFormat.MUSIC_XML
        return null
    }

    fun inspect(data: ByteArray, fileName: String? = null): SheetDocument {
        val sheet = parse(data, fileName)
        val parts = sheet.parts.map { SheetPart(it.id, it.name, it.events.size, it.hasTab, it.isGuitar) }
        if (parts.none { it.noteCount > 0 }) throw SheetImportError.noNotes
        return SheetDocument(sheet.format, sheet.title, parts, recommendedPart(sheet))
    }

    fun importSheet(data: ByteArray, fileName: String? = null, partID: String? = null): SheetImportResult {
        val sheet = parse(data, fileName)
        val id = partID ?: recommendedPart(sheet)
        val part = sheet.parts.firstOrNull { it.id == id } ?: throw (if (partID == null) SheetImportError.noNotes else SheetImportError.partNotFound)
        return build(sheet, part, fileName)
    }

    const val GUITAR_PRO_MESSAGE = "Guitar Pro files can't be read yet. In Guitar Pro, TuxGuitar or MuseScore, export the song as MusicXML and import that file."

    internal fun unsupportedReason(fileName: String?): String? = when (fileName?.substringAfterLast('.', "")?.lowercase()) {
        "gp", "gp3", "gp4", "gp5", "gpx", "gp7", "gp8" -> GUITAR_PRO_MESSAGE
        "mscz", "mscx" -> "MuseScore files can't be read directly. In MuseScore use File ▸ Export ▸ MusicXML and import that file."
        "pdf", "png", "jpg", "jpeg", "heic", "tif", "tiff" -> "Reading PDFs or photos of sheet music (optical music recognition) isn't supported. Import MusicXML or MIDI instead."
        else -> null
    }

    internal fun parse(data: ByteArray, fileName: String?): ParsedSheet {
        val format = detectFormat(data) ?: throw (unsupportedReason(fileName)?.let { SheetImportError.unsupported(it) } ?: SheetImportError.unrecognized)
        return when (format) {
            SheetFormat.MIDI -> MIDIReader.read(data)
            SheetFormat.MUSIC_XML -> MusicXMLReader.read(data, format)
            SheetFormat.COMPRESSED_MUSIC_XML -> {
                val entries = unzip(data)
                var path = entries["META-INF/container.xml"]?.let { c ->
                    runCatching { XmlTree.parse(c).descendants("rootfile").firstOrNull()?.attributes?.get("full-path") }.getOrNull()
                }
                if (path == null || entries[path] == null) {
                    path = entries.keys.firstOrNull { !it.startsWith("META-INF/") && (it.endsWith(".musicxml") || it.endsWith(".xml")) }
                }
                val score = path?.let { entries[it] }
                    ?: if (entries.keys.any { it.endsWith(".gpif") }) throw SheetImportError.unsupported(GUITAR_PRO_MESSAGE)
                    else throw SheetImportError.malformed("The archive has no MusicXML score inside.")
                MusicXMLReader.read(score, format)
            }
        }
    }

    private fun unzip(data: ByteArray): Map<String, ByteArray> {
        val out = LinkedHashMap<String, ByteArray>()
        try {
            ZipInputStream(ByteArrayInputStream(data)).use { zip ->
                while (true) {
                    val entry = zip.nextEntry ?: break
                    if (entry.isDirectory) continue
                    val buf = ByteArrayOutputStream()
                    val chunk = ByteArray(16 * 1024)
                    while (true) {
                        val n = zip.read(chunk)
                        if (n < 0) break
                        buf.write(chunk, 0, n)
                        if (buf.size() > MAX_ENTRY_SIZE) throw SheetImportError.unsupported("The file inside the archive is too large.")
                    }
                    out[entry.name] = buf.toByteArray()
                }
            }
        } catch (e: SheetImportError) {
            throw e
        } catch (e: Exception) {
            throw SheetImportError.malformed("The ZIP archive is damaged (${e.message ?: "read error"}).")
        }
        if (out.isEmpty()) throw SheetImportError.malformed("The ZIP archive is damaged.")
        return out
    }

    internal fun recommendedPart(sheet: ParsedSheet): String? {
        val withNotes = sheet.parts.filter { it.events.isNotEmpty() }
        val guitars = withNotes.filter { it.isGuitar }
        val pool = guitars.ifEmpty { withNotes }
        val tabs = pool.filter { it.hasTab }
        return tabs.ifEmpty { pool }.maxByOrNull { it.events.size }?.id
    }

    private val eventOrder = compareBy<SheetEvent>({ it.start }, { -it.pitch })

    internal fun build(sheet: ParsedSheet, part: SheetPartData, fileName: String?): SheetImportResult {
        val warnings = part.warnings.toMutableList()
        val grid = CompositionValidator.GRID_TICKS

        // 1. Pitch and rhythm from the notation staff, string/fret from the TAB staff.
        val tabEvents = part.events.filter { it.fromTabStaff }
        val notationEvents = part.events.filter { !it.fromTabStaff }
        val events = (notationEvents.ifEmpty { tabEvents }).map { it.copy() }.toMutableList()
        if (notationEvents.isNotEmpty() && tabEvents.isNotEmpty()) {
            val byStart = tabEvents.groupBy { it.start }
            for (ev in events) {
                val cands = byStart[ev.start] ?: continue
                val m = cands.firstOrNull { it.pitch == ev.pitch } ?: cands.firstOrNull { abs(it.pitch - ev.pitch) == 12 } ?: continue
                if (ev.position == null) ev.position = m.position
                if (ev.technique == null) { ev.technique = m.technique; ev.bend = m.bend }
                if (ev.legatoToNext == null) ev.legatoToNext = m.legatoToNext
            }
        }
        if (events.isEmpty()) throw SheetImportError.noNotes

        // 2. Ties.
        events.sortWith(eventOrder)
        val joined = mutableListOf<SheetEvent>()
        val openTies = HashMap<String, Int>()
        for (ev in events) {
            val k = "${ev.staff}#${ev.pitch}"
            val j = openTies[k]
            if (ev.tieStop && j != null && abs(joined[j].end - ev.start) <= grid) {
                joined[j].duration = ev.end - joined[j].start
                if (!ev.tieStart) openTies.remove(k)
                continue
            }
            joined += ev
            if (ev.tieStart) openTies[k] = joined.size - 1 else openTies.remove(k)
        }

        // 3. One line.
        val mono = mutableListOf<SheetEvent>()
        var chordNotes = 0; var underNotes = 0; var shortened = 0
        for (ev in joined.sortedWith(eventOrder)) {
            val last = mono.lastOrNull()
            if (last != null) {
                if (ev.start == last.start) { chordNotes++; continue }
                if (ev.start < last.end) {
                    val remaining = last.end - ev.start
                    if (ev.pitch < last.pitch && remaining >= Ticks.SIXTEENTH) { underNotes++; continue }
                    last.duration = ev.start - last.start
                    shortened++
                }
            }
            mono += ev
        }
        mono.removeAll { it.duration < grid }

        // 4. Tuning and capo.
        var tuning = Tuning.STANDARD
        var positionsUsable = true
        part.tuning?.let { t ->
            if (t.size == 6 && Tuning.custom(t).isValid) tuning = Tuning.presets.firstOrNull { it.openStrings == t } ?: Tuning.custom(t)
            else {
                warnings += "The file's ${t.size}-string tuning isn't supported; standard tuning is used and fingerings are worked out again."
                positionsUsable = false
            }
        }
        var capo = part.capo ?: 0
        if (capo !in 0..12) { warnings += "Capo $capo isn't supported; no capo is used."; capo = 0; positionsUsable = false }
        val guitarType = guessGuitarType(part)
        val difficulty = Difficulty.PROFESSIONAL
        val maxFret = minOf(guitarType.fretCount, difficulty.maxFret + 3)

        // 5. Octave.
        var tabMismatches = 0
        if (positionsUsable && mono.any { it.position != null }) {
            fun tabPitch(p: FretPosition, absolute: Boolean = false): Int? =
                if (p.string !in 1..6) null else tuning.openPitch(p.string) + (if (absolute) 0 else capo) + p.fret
            val diffs = HashMap<Int, Int>()
            var absoluteMatches = 0
            var withPos = 0
            for (ev in mono) {
                val p = ev.position ?: continue
                val tp = tabPitch(p) ?: continue
                withPos++
                diffs[ev.pitch - tp] = (diffs[ev.pitch - tp] ?: 0) + 1
                if (capo > 0 && tabPitch(p, true) == ev.pitch) absoluteMatches++
            }
            val top = diffs.maxByOrNull { it.value }
            if (capo > 0 && absoluteMatches * 2 > withPos) {
                for (ev in mono) ev.position?.let { ev.position = FretPosition(it.string, it.fret - capo) }
            } else if (top != null && abs(top.key) == 12 && top.value * 2 > withPos) {
                for (ev in mono) ev.pitch -= top.key
                warnings += "The standard notation was written an octave ${if (top.key > 0) "above" else "below"} the TAB; the TAB octave is used."
            }
            for (ev in mono) {
                val p = ev.position ?: continue
                if (tabPitch(p) != ev.pitch || p.fret < 0) { ev.position = null; tabMismatches++ }
            }
        } else {
            for (ev in mono) ev.position = null
            val low = mono.minOfOrNull { it.pitch }
            if (part.tuning == null && low != null && low in 38..39) {
                tuning = Tuning.DROP_D
                warnings += "The part goes down to ${PitchSpeller.nameMidi(low)}, so Drop D tuning is used."
            }
            val mapper = FretboardMapper(tuning, capo, maxFret, difficulty)
            fun fit(o: Int) = mono.count { mapper.isPlayable(it.pitch + o) }
            val best = listOf(0, -12, 12).maxByOrNull { fit(it) } ?: 0
            if (best != 0 && fit(best) > fit(0)) {
                for (ev in mono) ev.pitch += best
                warnings += "The notes were written an octave ${if (best < 0) "above" else "below"} the guitar's range; they are moved an octave ${if (best < 0) "down" else "up"}."
            }
        }

        // 6. Notes with techniques.
        var notes = mono.mapIndexed { i, ev ->
            var t = ev.technique
            if (t == null && i > 0) mono[i - 1].legatoToNext?.let { t = it }
            if ((t == Technique.HAMMER_ON || t == Technique.PULL_OFF || t == Technique.SLIDE) && i == 0) t = null
            if (t == Technique.HAMMER_ON || t == Technique.PULL_OFF) {
                val prev = mono[i - 1].pitch
                t = if (ev.pitch > prev) Technique.HAMMER_ON else if (ev.pitch < prev) Technique.PULL_OFF else null
            }
            val bend = if (t == Technique.BEND) (Math.rint((ev.bend ?: 1.0) * 2) / 2).coerceIn(0.5, guitarType.maxBend) else null
            NoteEvent(pitch = ev.pitch, start = ev.start, duration = ev.duration, velocity = ev.velocity,
                technique = t ?: Technique.NORMAL, bendSemitones = bend, position = if (positionsUsable) ev.position else null)
        }

        // 7. Meter, tempo, bars.
        val time = part.time ?: sheet.time ?: TimeSignature.FOUR_FOUR
        if (sheet.timeChanges > 0) warnings += "The time signature changes during the song; everything is shown in ${time.displayName}."
        var tempo = 120
        val tempos = sheet.tempos.sortedBy { it.first }
        if (tempos.isNotEmpty()) {
            tempo = tempos.first().second.roundToInt()
            if (tempos.map { it.second.roundToInt() }.toSet().size > 1) warnings += "Tempo changes aren't supported; $tempo BPM is used throughout."
        } else warnings += "The file has no tempo; 120 BPM is used."
        if (tempo !in GenerationRequest.tempoRange) {
            val clamped = tempo.coerceIn(GenerationRequest.tempoRange)
            warnings += "Tempo $tempo BPM is outside 40–220; $clamped BPM is used."
            tempo = clamped
        }
        val mt = time.measureTicks
        var barCount = maxOf(1, ceil((notes.maxOfOrNull { it.end } ?: mt).toDouble() / mt).toInt())
        if (barCount > Composition.BAR_LIMIT.last) {
            barCount = Composition.BAR_LIMIT.last
            val limit = barCount * mt
            val before = notes.size
            notes = notes.filter { it.start < limit }.map { if (it.end > limit) it.copy(duration = limit - it.start) else it }
            warnings += "Only the first $barCount bars are imported (${before - notes.size} later notes left out)."
        }

        // 8. Key.
        val key: MusicKey
        val f = part.keyFifths ?: sheet.keyFifths
        if (f != null) {
            val majorTonic = mod12(f * 7)
            val minorTonic = mod12(majorTonic + 9)
            var mode = part.keyMode ?: sheet.keyMode
            if (mode == null) {
                val est = KeyEstimator.estimate(notes)
                mode = if (est.tonic == minorTonic && est.mode == KeyMode.MINOR) KeyMode.MINOR else KeyMode.MAJOR
            }
            key = MusicKey(if (mode == KeyMode.MINOR) minorTonic else majorTonic, mode)
        } else key = KeyEstimator.estimate(notes)
        if (sheet.keyChanges > 0) warnings += "The key changes during the song; the first key (${key.displayName}) is used for the key signature."

        // 9. Sections.
        val written = part.marks.ifEmpty { sheet.parts.firstOrNull { it.marks.isNotEmpty() }?.marks ?: sheet.rehearsalMarks }
        val marks = written.mapNotNull { (tick, label) -> sectionKind(label)?.let { (tick / mt).coerceIn(0, barCount - 1) to it } }.sortedBy { it.first }
        val sections = mutableListOf<SongSection>()
        for ((i, m) in marks.withIndex()) {
            if (sections.lastOrNull()?.startBar == m.first) continue
            val end = if (i + 1 < marks.size) marks[i + 1].first else barCount
            if (end > m.first) sections += SongSection(kind = m.second, startBar = m.first, barCount = end - m.first)
        }

        // 10. Chords: from this part, else from the first part that has them.
        val chordSource = if (part.chords.isNotEmpty()) part else sheet.parts.firstOrNull { it.chords.isNotEmpty() } ?: part
        val total = barCount * mt
        val rawChords = if (chordSource.chords.isEmpty()) sheet.chords else chordSource.chords
        val starts = rawChords.filter { it.first < total }.sortedBy { it.first }
        val chordEvents = mutableListOf<ChordEvent>()
        for ((i, ch) in starts.withIndex()) {
            val end = if (i + 1 < starts.size) starts[i + 1].first else total
            val last = chordEvents.lastOrNull()
            if (last != null && last.symbol == ch.second && last.end == ch.first) {
                chordEvents[chordEvents.size - 1] = last.copy(duration = end - last.start)
            } else if (end > ch.first) {
                chordEvents += ChordEvent(start = ch.first, duration = end - ch.first, symbol = ch.second)
            }
        }
        val chords = tidyChords(chordEvents, total)
        if (chordSource.unreadableChords > 0) {
            val n = chordSource.unreadableChords
            warnings += "${if (n == 1) "1 chord symbol" else "$n chord symbols"} couldn't be read and ${if (n == 1) "was" else "were"} left out."
        }

        // 11. Fingering.
        val mapper = FretboardMapper(tuning, capo, maxFret, difficulty)
        val mapped = mapper.map(notes, 60.0 / tempo / Ticks.PER_QUARTER, keepingValidPositions = true)
        notes = mapped.notes
        if (notes.isEmpty()) throw SheetImportError.noNotes

        fun plural(n: Int, one: String, many: String) = if (n == 1) "1 $one" else "$n $many"
        if (chordNotes > 0) warnings += "${plural(chordNotes, "chord note was", "chord notes were")} left out; only the top note of each chord is kept."
        if (underNotes > 0) warnings += "${plural(underNotes, "note", "notes")} of a lower voice under the melody ${if (underNotes == 1) "was" else "were"} left out."
        if (shortened > 0) warnings += "${plural(shortened, "note was", "notes were")} shortened so notes don't overlap."
        if (part.skippedGrace > 0) warnings += "${plural(part.skippedGrace, "grace note was", "grace notes were")} left out."
        if (part.skippedUnpitched > 0) warnings += "${plural(part.skippedUnpitched, "percussion note was", "percussion notes were")} left out."
        if (part.offGrid > 0) warnings += "${plural(part.offGrid, "note was", "notes were")} moved to the nearest 1/32 note or triplet."
        sheet.quantizedGrid?.let { g ->
            val name = when (g) { Ticks.SIXTEENTH -> "1/16 notes"; Ticks.EIGHTH_TRIPLET / 2 -> "1/16 triplets"; else -> "1/32 notes" }
            warnings += "The MIDI timing was played in, not written; it is rounded to $name."
        }
        if (sheet.format == SheetFormat.MIDI) warnings += "MIDI has no TAB; strings and frets are worked out by the app."
        if (tabMismatches > 0) warnings += "${plural(tabMismatches, "TAB fingering", "TAB fingerings")} didn't match ${if (tabMismatches == 1) "its note" else "their notes"} and ${if (tabMismatches == 1) "was" else "were"} worked out again."
        if (sheet.hasRepeats) warnings += "Repeat signs and endings aren't expanded; the music is imported as written, once through."
        fun count(k: MappingWarning.Kind) = mapped.warnings.count { it.kind == k }
        count(MappingWarning.Kind.TRANSPOSED_OCTAVE).takeIf { it > 0 }?.let { warnings += "${plural(it, "note was", "notes were")} outside the guitar's range and moved by an octave." }
        count(MappingWarning.Kind.OUT_OF_RANGE).takeIf { it > 0 }?.let { warnings += "${plural(it, "note", "notes")} couldn't be played on this guitar and ${if (it == 1) "was" else "were"} left out." }
        count(MappingWarning.Kind.TECHNIQUE_REMOVED).takeIf { it > 0 }?.let { warnings += "${plural(it, "technique", "techniques")} couldn't be played where the note lies and ${if (it == 1) "was" else "were"} removed." }

        val fileBase = fileName?.let { if (it.contains('.')) it.substringBeforeLast('.') else it }
        val title = (sheet.title ?: fileBase ?: "Imported Sheet").take(80)
        val detail = listOfNotNull(fileName, if (sheet.parts.size > 1) "part: ${part.name}" else null).joinToString(" · ").ifEmpty { null }
        val composition = Composition(
            title = title, genre = Genre.POP, mood = Mood.EMOTIONAL, style = MelodyStyle.MAIN_MELODY, key = key,
            scale = if (key.mode == KeyMode.MINOR) ScaleType.MINOR else ScaleType.MAJOR, tempo = tempo, timeSignature = time,
            barCount = barCount, difficulty = difficulty, guitarType = guitarType, tuning = tuning, capo = capo,
            sections = sections, notes = notes, source = GenerationSource.Imported(sheet.format), sourceDetail = detail, chords = chords,
        )
        val report = CompositionValidator().validate(composition)
        if (!report.isValid) throw SheetImportError.malformed("The file could not be turned into a playable melody: ${report.errors.firstOrNull()?.message ?: "unknown problem"}.")
        return SheetImportResult(composition, sheet.format, part.name, warnings)
    }

    internal fun guessGuitarType(part: SheetPartData): GuitarType {
        when (part.program) {
            24 -> return GuitarType.CLASSICAL_NYLON
            25 -> return GuitarType.ACOUSTIC_STEEL
            29 -> return GuitarType.OVERDRIVE_ELECTRIC
            30, 31 -> return GuitarType.DISTORTION_ELECTRIC
            26, 27, 28 -> return GuitarType.CLEAN_ELECTRIC
        }
        val n = part.name.lowercase()
        return when {
            n.contains("nylon") || n.contains("classical") || n.contains("klasik") -> GuitarType.CLASSICAL_NYLON
            n.contains("acoustic") || n.contains("akustik") || n.contains("steel") -> GuitarType.ACOUSTIC_STEEL
            n.contains("overdrive") || n.contains("crunch") -> GuitarType.OVERDRIVE_ELECTRIC
            n.contains("distortion") || n.contains("dist.") || n.contains("lead") -> GuitarType.DISTORTION_ELECTRIC
            else -> GuitarType.CLEAN_ELECTRIC
        }
    }

    internal fun sectionKind(label: String): SectionKind? {
        val l = label.lowercase()
        return when {
            l.contains("pre-chorus") || l.contains("prechorus") || l.contains("pre chorus") -> SectionKind.PRE_CHORUS
            l.contains("intro") -> SectionKind.INTRO
            l.contains("verse") || l.contains("bait") -> SectionKind.VERSE
            l.contains("chorus") || l.contains("reff") || l.contains("refrain") -> SectionKind.CHORUS
            l.contains("bridge") -> SectionKind.BRIDGE
            l.contains("solo") -> SectionKind.GUITAR_SOLO
            l.contains("outro") || l.contains("coda") || l.contains("ending") -> SectionKind.OUTRO
            else -> null
        }
    }
}
