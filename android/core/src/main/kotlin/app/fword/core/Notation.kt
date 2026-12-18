// Port of FWordCore Notation/NotationLayout.swift.
package app.fword.core

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

enum class NoteValue(val ticks: Int) {
    WHOLE(192), HALF(96), QUARTER(48), EIGHTH(24), SIXTEENTH(12), THIRTY_SECOND(6);
    val flagCount: Int get() = when (this) { WHOLE, HALF, QUARTER -> 0; EIGHTH -> 1; SIXTEENTH -> 2; THIRTY_SECOND -> 3 }
    val hasStem: Boolean get() = this != WHOLE
    val isFilled: Boolean get() = ticks <= QUARTER.ticks
}

enum class Accidental { SHARP, FLAT, NATURAL, DOUBLE_SHARP, DOUBLE_FLAT }

/** One drawable glyph group (a note or rest piece) in a measure. */
data class LayoutItem(
    val id: Int,
    val noteID: String?,
    val start: Int,
    val duration: Int,
    val value: NoteValue,
    val dots: Int,
    val isTriplet: Boolean,
    val tiedToNext: Boolean,
    val isTieContinuation: Boolean,
    var x: Double = 0.0,
    var staffStep: Int = 0,
    var accidental: Accidental? = null,
    var stemUp: Boolean = true,
    var beamGroup: Int? = null,
    var tripletGroup: Int? = null,
    var string: Int = 0,
    var fret: Int = 0,
    var technique: Technique = Technique.NORMAL,
    var bendSemitones: Double? = null,
) {
    val isRest: Boolean get() = noteID == null
}

class LayoutMeasure(
    val index: Int,
    val startTick: Int,
    val endTick: Int,
    val items: MutableList<LayoutItem>,
    val sectionLabel: String?,
) {
    var x = 0.0
    var width = 0.0
    var showHeader = false
    var showTimeSignature = false
    var headerWidth = 0.0
}

/** A chord symbol placed above the staff; [x] is its left edge within the system. */
data class LayoutChord(val id: String, val symbol: String, val start: Int, val x: Double)

class LayoutSystem(val index: Int, val measures: List<LayoutMeasure>, var width: Double) {
    /** Chord symbols that start in this system. */
    val chords = mutableListOf<LayoutChord>()
    val startTick: Int get() = measures.firstOrNull()?.startTick ?: 0
    val endTick: Int get() = measures.lastOrNull()?.endTick ?: 0

    /** Horizontal playhead position for a tick inside this system. */
    fun xForTick(tick: Int): Double {
        val m = measures.firstOrNull { tick >= it.startTick && tick < it.endTick } ?: measures.lastOrNull() ?: return 0.0
        val content0 = m.x + m.headerWidth + NotationLayout.MEASURE_PADDING
        val anchors = m.items.map { it.start to it.x }
        val after = anchors.indexOfFirst { it.first > tick }
        if (after >= 0) {
            val (t1, x1) = if (after > 0) anchors[after - 1] else (m.startTick to content0)
            val (t2, x2) = anchors[after]
            return x1 + (x2 - x1) * (tick - t1) / max(1, t2 - t1)
        }
        val (t1, x1) = anchors.lastOrNull() ?: (m.startTick to content0)
        val endX = m.x + m.width - 4
        return x1 + (endX - x1) * (tick - t1) / max(1, m.endTick - t1)
    }

    /** The inverse of [xForTick]: the tick under a horizontal position, snapped to [grid] ticks from the bar start. */
    fun tickForX(x: Double, grid: Int = Ticks.SIXTEENTH): Int {
        val m = measures.firstOrNull { x < it.x + it.width } ?: measures.lastOrNull() ?: return 0
        val content0 = m.x + m.headerWidth + NotationLayout.MEASURE_PADDING
        val anchors = mutableListOf(m.startTick to content0)
        for (it in m.items) if (it.x > anchors.last().second && it.start >= anchors.last().first) anchors += it.start to it.x
        anchors += m.endTick to maxOf(m.x + m.width - 4, anchors.last().second + 1)
        var raw = m.startTick.toDouble()
        if (x > content0) {
            raw = m.endTick.toDouble()
            for (k in 1 until anchors.size) if (x <= anchors[k].second) {
                val (t1, x1) = anchors[k - 1]
                val (t2, x2) = anchors[k]
                raw = t1 + (t2 - t1) * (x - x1) / maxOf(1.0, x2 - x1)
                break
            }
        }
        val g = maxOf(CompositionValidator.GRID_TICKS, grid)
        val snapped = m.startTick + Math.floor((raw - m.startTick) / g).toInt() * g
        return snapped.coerceIn(m.startTick, m.endTick - CompositionValidator.GRID_TICKS)
    }
}

/** Computes the layout of standard notation + TAB. Pure data, also used for hit testing. */
class NotationLayout(c: Composition, availableWidth: Double, scale: Double = 1.0) {
    companion object {
        const val MEASURE_PADDING = 10.0

        /** Approximate width of a chord symbol at 13 pt (for spacing labels). */
        fun chordWidth(symbol: String): Double = symbol.length * 7.6 + 2

        internal data class Seg(val start: Int, val end: Int, val note: NoteEvent?, val fromPrev: Boolean, val toNext: Boolean)
        data class Piece(val start: Int, val length: Int, val value: NoteValue, val dots: Int, val triplet: Boolean)

        fun buildMeasures(c: Composition): List<LayoutMeasure> {
            val mt = c.timeSignature.measureTicks
            val notes = c.notes.sortedBy { it.start }
            var nextID = 0
            val beamID = intArrayOf(0)
            val tripletID = intArrayOf(0)
            val measures = mutableListOf<LayoutMeasure>()
            for (bar in 0 until c.barCount) {
                val ms = bar * mt
                val me = ms + mt
                val segments = mutableListOf<Seg>()
                var cursor = ms
                for (n in notes) {
                    if (n.end <= ms || n.start >= me) continue
                    val s = max(n.start, ms)
                    val e = min(n.end, me)
                    if (s > cursor) segments += Seg(cursor, s, null, false, false)
                    segments += Seg(s, e, n, (n.start < ms), (n.end > me))
                    cursor = e
                }
                if (cursor < me) segments += Seg(cursor, me, null, false, false)

                val items = mutableListOf<LayoutItem>()
                for (seg in segments) {
                    if (seg.note == null && seg.start == ms && seg.end == me) {
                        items += LayoutItem(nextID++, null, seg.start, seg.end - seg.start, NoteValue.WHOLE, 0, false, false, false, staffStep = 6)
                        continue
                    }
                    val pieces = decompose(seg.start - ms, seg.end - seg.start, c.timeSignature)
                    for ((k, p) in pieces.withIndex()) {
                        val n = seg.note
                        val it = LayoutItem(nextID++, n?.id, ms + p.start, p.length, p.value, p.dots, p.triplet,
                            tiedToNext = n != null && (k < pieces.size - 1 || seg.toNext),
                            isTieContinuation = n != null && (k > 0 || seg.fromPrev))
                        if (n != null) {
                            it.string = n.position?.string ?: 0
                            it.fret = n.position?.fret ?: 0
                            it.technique = n.technique
                            it.bendSemitones = n.bendSemitones
                        } else {
                            it.staffStep = 4
                        }
                        items += it
                    }
                }
                applyPitchSpelling(items, notes, c.key.fifths)
                applyBeams(items, c.timeSignature, ms, beamID, tripletID)
                val label = c.sections.firstOrNull { it.startBar == bar }?.kind?.displayName
                measures += LayoutMeasure(bar, ms, me, items, label)
            }
            return measures
        }

        private val binary = listOf(
            Triple(192, NoteValue.WHOLE, 0), Triple(144, NoteValue.HALF, 1), Triple(96, NoteValue.HALF, 0), Triple(72, NoteValue.QUARTER, 1),
            Triple(48, NoteValue.QUARTER, 0), Triple(36, NoteValue.EIGHTH, 1), Triple(24, NoteValue.EIGHTH, 0), Triple(18, NoteValue.SIXTEENTH, 1),
            Triple(12, NoteValue.SIXTEENTH, 0), Triple(6, NoteValue.THIRTY_SECOND, 0),
        )
        private val alignFor = mapOf(48 to 24, 36 to 12, 24 to 12, 18 to 6, 12 to 6, 6 to 2)

        /** Splits a duration at a position in the measure into notatable values. */
        fun decompose(start: Int, length: Int, ts: TimeSignature): List<Piece> {
            val out = mutableListOf<Piece>()
            var t = start
            var r = length
            val pulse = ts.pulseTicks
            val measure = ts.measureTicks
            var guardCount = 0
            while (r > 0 && guardCount < 64) {
                guardCount++
                val tripletBeat = 48
                if (t % 6 != 0 || r < 6 || (r % 6 != 0 && (r % 8 == 0 || r % 16 == 0))) {
                    val beatEnd = (t / tripletBeat + 1) * tripletBeat
                    var size = 0
                    for (s in listOf(16, 8)) if (t % s == 0 && s <= r && t + s <= beatEnd) { size = s; break }
                    if (size == 0) size = min(r, max(2, beatEnd - t))
                    val v = if (size >= 16) NoteValue.EIGHTH else if (size >= 8) NoteValue.SIXTEENTH else NoteValue.THIRTY_SECOND
                    out += Piece(t, size, v, 0, size == 16 || size == 8)
                    t += size; r -= size
                    continue
                }
                var chosen: Triple<Int, NoteValue, Int>? = null
                for (cand in binary) {
                    val (v, _, dots) = cand
                    if (v > r || t + v > measure) continue
                    val base = if (dots == 1) v * 2 / 3 else v
                    if (v >= pulse) {
                        if (t % pulse != 0) continue
                        if (v == 192 && t != 0) continue
                        if (measure == 192 && !ts.isCompound && t != 0 && t < 96 && t + v > 96) continue
                        if (ts.isCompound && v != pulse && v % pulse != 0) continue
                        chosen = cand; break
                    } else {
                        val inPulse = t % pulse
                        if (inPulse + v > pulse) continue
                        val align = alignFor[v] ?: base
                        if (t % align != 0) continue
                        chosen = cand; break
                    }
                }
                val c = chosen ?: Triple(min(r, 6), NoteValue.THIRTY_SECOND, 0)
                out += Piece(t, c.first, c.second, c.third, false)
                t += c.first; r -= c.first
            }
            return out
        }

        fun applyPitchSpelling(items: MutableList<LayoutItem>, notes: List<NoteEvent>, fifths: Int) {
            val byID = notes.associateBy { it.id }
            val keyAlters = PitchSpeller.keySignatureAlterations(fifths)
            val state = mutableMapOf<Int, Int>()
            for (it in items) {
                val n = it.noteID?.let { id -> byID[id] } ?: continue
                val sp = PitchSpeller.spell(n.pitch + 12, fifths)
                it.staffStep = sp.diatonicIndex - 30
                val current = state[sp.diatonicIndex] ?: keyAlters[sp.step]
                if (!it.isTieContinuation && current != sp.alter) {
                    it.accidental = when (sp.alter) {
                        1 -> Accidental.SHARP
                        -1 -> Accidental.FLAT
                        2 -> Accidental.DOUBLE_SHARP
                        -2 -> Accidental.DOUBLE_FLAT
                        else -> Accidental.NATURAL
                    }
                }
                state[sp.diatonicIndex] = sp.alter
                it.stemUp = it.staffStep < 4
            }
        }

        fun applyBeams(items: MutableList<LayoutItem>, ts: TimeSignature, measureStart: Int, beamID: IntArray, tripletID: IntArray) {
            val pulse = ts.pulseTicks
            var i = 0
            while (i < items.size) {
                val beat = (items[i].start - measureStart) / pulse
                var j = i
                while (j < items.size && (items[j].start - measureStart) / pulse == beat) j++
                if ((i until j).any { items[it].isTriplet }) {
                    for (k in i until j) if (items[k].isTriplet) items[k].tripletGroup = tripletID[0]
                    tripletID[0]++
                }
                var k = i
                while (k < j) {
                    if (items[k].isRest || items[k].value.flagCount == 0) { k++; continue }
                    var e = k
                    while (e + 1 < j && !items[e + 1].isRest && items[e + 1].value.flagCount > 0) e++
                    if (e > k) {
                        val avg = (k..e).sumOf { items[it].staffStep } / (e - k + 1)
                        for (m in k..e) { items[m].beamGroup = beamID[0]; items[m].stemUp = avg < 4 }
                        beamID[0]++
                    }
                    k = e + 1
                }
                i = j
            }
        }

        fun itemWidth(it: LayoutItem): Double {
            var w = when (it.value) {
                NoteValue.WHOLE -> 34.0
                NoteValue.HALF -> 28.0
                NoteValue.QUARTER -> 24.0
                NoteValue.EIGHTH -> 21.0
                NoteValue.SIXTEENTH -> 18.0
                NoteValue.THIRTY_SECOND -> 16.0
            }
            if (it.dots > 0) w += 5
            if (it.accidental != null) w += 8
            if (it.fret >= 10) w += 3
            if (it.technique == Technique.BEND) w += 6
            return w
        }

        fun contentWidth(m: LayoutMeasure): Double {
            if (m.items.size == 1 && m.items[0].isRest) return 56.0
            return m.items.fold(MEASURE_PADDING * 2) { acc, it -> acc + itemWidth(it) }
        }

        fun placeItems(m: LayoutMeasure, contentWidth: Double) {
            val natural = m.items.sumOf { itemWidth(it) }
            val available = contentWidth - MEASURE_PADDING * 2
            val factor = if (natural > 0) available / natural else 1.0
            var x = m.x + m.headerWidth + MEASURE_PADDING
            for (it in m.items) {
                if (m.items.size == 1 && it.isRest) { it.x = m.x + m.headerWidth + contentWidth / 2; continue }
                it.x = x + 6
                x += itemWidth(it) * factor
            }
        }
    }

    val systems: List<LayoutSystem>
    val fifths: Int = c.key.fifths

    init {
        val measures = buildMeasures(c)
        for (m in measures) {
            m.width = contentWidth(m) * scale
            // Room for the chord symbols that start in the measure.
            val labels = c.chords.filter { it.start >= m.startTick && it.start < m.endTick }
                .fold(MEASURE_PADDING * 2) { acc, ch -> acc + chordWidth(ch.symbol) + 6 }
            if (labels > MEASURE_PADDING * 2) m.width = max(m.width, labels * scale)
        }
        val headerBase = (28.0 + abs(fifths) * 8.0) * scale
        val timeSigWidth = 20.0 * scale
        val out = mutableListOf<LayoutSystem>()
        var current = mutableListOf<LayoutMeasure>()
        var used = 0.0
        fun headerWidth(first: Boolean) = headerBase + if (first) timeSigWidth else 0.0
        for (m in measures) {
            if (current.isNotEmpty() && used + m.width > availableWidth) {
                out += LayoutSystem(out.size, current, availableWidth)
                current = mutableListOf()
                used = 0.0
            }
            if (current.isEmpty()) {
                m.showHeader = true
                m.showTimeSignature = out.isEmpty()
                m.headerWidth = headerWidth(out.isEmpty())
                m.width += m.headerWidth
            }
            current += m
            used += m.width
        }
        if (current.isNotEmpty()) out += LayoutSystem(out.size, current, availableWidth)

        for ((s, sys) in out.withIndex()) {
            val total = sys.measures.sumOf { it.width }
            val isLast = s == out.size - 1
            val stretch = if (isLast && total < availableWidth * 0.6) 1.0 else max(1.0, availableWidth / max(1.0, total))
            var x = 0.0
            for (m in sys.measures) {
                val content = (m.width - m.headerWidth) * stretch
                m.x = x
                m.width = m.headerWidth + content
                placeItems(m, content)
                x += m.width
            }
            sys.width = if (isLast && stretch == 1.0) x else availableWidth
            // Chord symbols over the beat they start on; a symbol that would run into the one
            // before it moves right just enough to stay readable.
            var minX = Double.NEGATIVE_INFINITY
            for (ch in c.chords) {
                if (ch.start < sys.startTick || ch.start >= sys.endTick) continue
                val cx = max(sys.xForTick(ch.start) - 5 * scale, minX)
                sys.chords += LayoutChord(ch.id, ch.symbol, ch.start, cx)
                minX = cx + chordWidth(ch.symbol) * scale + 4 * scale
            }
        }
        systems = out
    }

    /** Finds the system and item for a note (highlighting and auto-scroll). */
    fun locate(noteID: String): Pair<Int, LayoutItem>? {
        for (s in systems) for (m in s.measures) {
            m.items.firstOrNull { it.noteID == noteID && !it.isTieContinuation }?.let { return s.index to it }
        }
        return null
    }

    fun systemIndex(tick: Int): Int = systems.indexOfFirst { tick >= it.startTick && tick < it.endTick }.let { if (it < 0) max(0, systems.size - 1) else it }
}
