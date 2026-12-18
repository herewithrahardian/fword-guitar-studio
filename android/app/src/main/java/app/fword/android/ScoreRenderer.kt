package app.fword.android

import android.graphics.Canvas
import android.graphics.DashPathEffect
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import app.fword.core.Accidental
import app.fword.core.Composition
import app.fword.core.LayoutItem
import app.fword.core.LayoutMeasure
import app.fword.core.LayoutSystem
import app.fword.core.NotationLayout
import app.fword.core.NoteValue
import app.fword.core.Technique
import app.fword.core.TimeSignature
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** SMuFL code points in the bundled Bravura font (SIL Open Font License 1.1). */
object SMuFL {
    const val G_CLEF_8VB = 0xE052
    const val SHARP = 0xE262; const val FLAT = 0xE260; const val NATURAL = 0xE261; const val DOUBLE_SHARP = 0xE263; const val DOUBLE_FLAT = 0xE264
    const val REST_WHOLE = 0xE4E3; const val REST_HALF = 0xE4E4; const val REST_QUARTER = 0xE4E5; const val REST_8TH = 0xE4E6; const val REST_16TH = 0xE4E7; const val REST_32ND = 0xE4E8
    const val FLAG_8TH_UP = 0xE240; const val FLAG_8TH_DOWN = 0xE241; const val FLAG_16TH_UP = 0xE242; const val FLAG_16TH_DOWN = 0xE243; const val FLAG_32ND_UP = 0xE244; const val FLAG_32ND_DOWN = 0xE245
    const val NOTEHEAD_WHOLE = 0xE0A2; const val NOTEHEAD_HALF = 0xE0A3; const val NOTEHEAD_BLACK = 0xE0A4
    const val TUPLET_3 = 0xE883
    const val MET_NOTE_QUARTER_UP = 0xECA5
    fun timeSigDigit(d: Int) = 0xE080 + d.coerceIn(0, 9)
}

/** Draws SMuFL glyphs: one em is four staff spaces, the glyph origin is the SMuFL baseline. */
class MusicGlyphs(private val font: Typeface) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = font }
    private fun str(cp: Int) = String(Character.toChars(cp))

    fun draw(c: Canvas, cp: Int, x: Float, y: Float, space: Float, color: Int) {
        paint.textSize = space * 4; paint.color = color
        c.drawText(str(cp), x, y, paint)
    }

    /** Advance width in staff spaces. */
    fun width(cp: Int): Float { paint.textSize = 400f; return paint.measureText(str(cp)) / 100f }
}

/** Vertical geometry of one system: standard staff on top, TAB below, rhythm under the TAB. */
class ScoreMetrics(val zoom: Float, extraTop: Float = 0f) {
    val space = 8 * zoom
    val tabSpace = 12 * zoom
    val staffTop = (38 + extraTop) * zoom
    val labelY = 12 * zoom
    /** Centre line of the chord symbols (systems with chords get extra room for them). */
    val chordY = 30 * zoom
    val staffBottom = staffTop + 4 * space
    val tabTop = staffBottom + 70 * zoom
    val tabBottom = tabTop + 5 * tabSpace
    val rhythmTop = tabBottom + 7 * zoom
    val rhythmBottom = rhythmTop + 18 * zoom
    val height = rhythmBottom + 14 * zoom
    fun y(step: Int) = staffBottom - step * space / 2
    fun tabY(string: Int) = tabTop + (string - 1) * tabSpace

    companion object {
        /** The staff moves down when a system has notes high above it, so they clear the labels. */
        fun forSystem(system: LayoutSystem, zoom: Float): ScoreMetrics {
            val highest = system.measures.flatMap { it.items }.filter { !it.isRest }.maxOfOrNull { it.staffStep } ?: 0
            // A row of chord symbols needs 16 more points between the section label and the staff.
            return ScoreMetrics(zoom, max(0, highest - 11) * 4f + if (system.chords.isEmpty()) 0f else 16f)
        }
    }
}

class ScoreHeaderInfo(c: Composition) {
    val fifths = c.key.fifths
    val timeSignature: TimeSignature = c.timeSignature
    val tempo = c.tempo
    val stringLabels = c.tuning.stringLabelsHighToLow
}

/**
 * What the score marks: the note playing, the selection, the playhead and, in edit mode, the
 * cursor (tick and TAB string) and the notes picked for copy, transpose and so on.
 */
data class ScoreHighlight(
    val playingNoteID: String? = null, val selectedItemID: Int? = null, val selectedNoteID: String? = null, val playheadTick: Double? = null,
    val cursorTick: Int? = null, val cursorString: Int? = null, val selectedNoteIDs: Set<String> = emptySet(),
    /** The chord picked for a chord change. */
    val selectedChordID: String? = null,
)

private fun withAlpha(color: Int, a: Float): Int = (((color ushr 24) * a).toInt().coerceIn(0, 255) shl 24) or (color and 0xFFFFFF)

/** Draws one system of standard notation + TAB. Used on screen and for the PDF export. */
class ScoreRenderer(private val glyphs: MusicGlyphs) {
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val stroke = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val text = Paint(Paint.ANTI_ALIAS_FLAG)

    private fun line(c: Canvas, x1: Float, y1: Float, x2: Float, y2: Float, color: Int, w: Float) {
        stroke.color = color; stroke.strokeWidth = w; stroke.pathEffect = null; c.drawLine(x1, y1, x2, y2, stroke)
    }
    private fun rect(c: Canvas, l: Float, t: Float, r: Float, b: Float, color: Int) { fill.color = color; c.drawRect(l, t, r, b, fill) }

    /** Text vertically centred on y; align = LEFT (leading) or CENTER. */
    private fun label(c: Canvas, s: String, x: Float, y: Float, size: Float, color: Int, bold: Boolean = false, align: Paint.Align = Paint.Align.CENTER) {
        text.textSize = size; text.color = color; text.textAlign = align
        text.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        val fm = text.fontMetrics
        c.drawText(s, x, y - (fm.ascent + fm.descent) / 2, text)
    }

    fun draw(c: Canvas, system: LayoutSystem, m: ScoreMetrics, info: ScoreHeaderInfo, p: ScorePalette, h: ScoreHighlight, isFirstSystem: Boolean, songEndTick: Int) {
        val width = system.width.toFloat()
        val lineW = max(0.8f, 0.9f * m.zoom)
        for (i in 0 until 5) { val y = m.staffTop + i * m.space; line(c, 0f, y, width, y, p.faint, lineW) }
        for (s in 1..6) { val y = m.tabY(s); line(c, 0f, y, width, y, p.faint, lineW) }
        line(c, 0f, m.staffTop, 0f, m.tabBottom, p.ink, lineW * 1.6f)
        if (isFirstSystem) drawTempo(c, m, info, p)

        // Chord symbols.
        for (ch in system.chords) {
            val picked = h.selectedChordID == ch.id
            if (picked) {
                val w = NotationLayout.chordWidth(ch.symbol).toFloat() * m.zoom + 8 * m.zoom
                val r = RectF(ch.x.toFloat() - 4 * m.zoom, m.chordY - 10 * m.zoom, ch.x.toFloat() - 4 * m.zoom + w, m.chordY + 10 * m.zoom)
                fill.color = withAlpha(p.selection, 0.45f); c.drawRoundRect(r, 5 * m.zoom, 5 * m.zoom, fill)
            }
            label(c, ch.symbol, ch.x.toFloat(), m.chordY, 13 * m.zoom, if (picked) p.highlight else p.ink, bold = true, align = Paint.Align.LEFT)
        }

        val items = system.measures.flatMap { it.items }
        for ((mi, measure) in system.measures.withIndex()) {
            if (measure.showHeader) drawHeader(c, measure, m, info, p)
            if (mi == 0 || measure.sectionLabel != null) {
                label(c, "${measure.index + 1}", measure.x.toFloat() + (if (measure.showHeader) 2 else 4), m.staffTop - 8 * m.zoom, 9 * m.zoom, p.faint, align = Paint.Align.LEFT)
            }
            measure.sectionLabel?.let {
                label(c, it.uppercase(), (measure.x + measure.headerWidth).toFloat() + 6, m.labelY, 10 * m.zoom, p.label, bold = true, align = Paint.Align.LEFT)
            }
            val bx = (measure.x + measure.width).toFloat()
            line(c, bx, m.staffTop, bx, m.staffBottom, withAlpha(p.ink, 0.7f), lineW)
            line(c, bx, m.tabTop, bx, m.tabBottom, withAlpha(p.ink, 0.7f), lineW)
        }
        system.measures.lastOrNull()?.takeIf { it.endTick == songEndTick }?.let { last ->
            val bx = (last.x + last.width).toFloat()
            rect(c, bx - 3 * m.zoom, m.staffTop, bx, m.staffBottom, p.ink)
            rect(c, bx - 3 * m.zoom, m.tabTop, bx, m.tabBottom, p.ink)
        }

        val selected = h.selectedItemID?.let { id -> items.firstOrNull { it.id == id } }
            ?: h.selectedNoteID?.let { id -> items.firstOrNull { it.noteID == id && !it.isTieContinuation } }
        selected?.let {
            val r = RectF(it.x.toFloat() - 10 * m.zoom, m.staffTop - 18 * m.zoom, it.x.toFloat() + 10 * m.zoom, m.rhythmBottom + 4 * m.zoom)
            fill.color = withAlpha(p.selection, 0.16f); c.drawRoundRect(r, 6 * m.zoom, 6 * m.zoom, fill)
            stroke.color = withAlpha(p.selection, 0.7f); stroke.strokeWidth = 1.2f; stroke.pathEffect = null
            c.drawRoundRect(r, 6 * m.zoom, 6 * m.zoom, stroke)
        }
        if (h.selectedNoteIDs.isNotEmpty()) {
            fill.color = withAlpha(p.highlight, 0.18f)
            for (it in items) {
                if (it.isRest || it.isTieContinuation || it.noteID !in h.selectedNoteIDs) continue
                val r = RectF(it.x.toFloat() - 9 * m.zoom, m.staffTop - 14 * m.zoom, it.x.toFloat() + 9 * m.zoom, m.tabBottom + 6 * m.zoom)
                c.drawRoundRect(r, 5 * m.zoom, 5 * m.zoom, fill)
            }
        }
        h.playheadTick?.let { t ->
            if (t.toInt() >= system.startTick && t.toInt() < system.endTick) {
                val x = system.xForTick(t.toInt()).toFloat()
                line(c, x, m.staffTop - 12 * m.zoom, x, m.rhythmBottom, withAlpha(p.highlight, 0.55f), 2f)
            }
        }
        drawStandard(c, items, system, m, p, h)
        drawTab(c, items, m, p, h)

        // Edit cursor: a dashed line through both staves and a box on the TAB string being written.
        h.cursorTick?.let { t ->
            if (t < system.startTick || t >= system.endTick) return@let
            val x = system.xForTick(t).toFloat()
            stroke.color = withAlpha(p.selection, 0.6f); stroke.strokeWidth = 1.5f
            stroke.pathEffect = DashPathEffect(floatArrayOf(4f, 3f), 0f)
            c.drawLine(x, m.staffTop - 10 * m.zoom, x, m.tabBottom + 4 * m.zoom, stroke)
            stroke.pathEffect = null
            h.cursorString?.let { s ->
                val r = RectF(x - 9 * m.zoom, m.tabY(s) - 7 * m.zoom, x + 9 * m.zoom, m.tabY(s) + 7 * m.zoom)
                fill.color = withAlpha(p.selection, 0.25f); c.drawRoundRect(r, 3 * m.zoom, 3 * m.zoom, fill)
                stroke.color = p.selection; stroke.strokeWidth = 1.5f
                c.drawRoundRect(r, 3 * m.zoom, 3 * m.zoom, stroke)
            }
        }
    }

    private fun drawTempo(c: Canvas, m: ScoreMetrics, info: ScoreHeaderInfo, p: ScorePalette) {
        glyphs.draw(c, SMuFL.MET_NOTE_QUARTER_UP, 4f, m.labelY + 3 * m.zoom, m.space * 0.8f, p.ink)
        label(c, "= ${info.tempo}", 4f + 10 * m.zoom, m.labelY, 11 * m.zoom, p.ink, bold = true, align = Paint.Align.LEFT)
    }

    private fun drawHeader(c: Canvas, measure: LayoutMeasure, m: ScoreMetrics, info: ScoreHeaderInfo, p: ScorePalette) {
        var x = measure.x.toFloat() + 4 * m.zoom
        glyphs.draw(c, SMuFL.G_CLEF_8VB, x, m.y(2), m.space, p.ink)
        val tabMid = (m.tabTop + m.tabBottom) / 2
        for ((i, ch) in listOf("T", "A", "B").withIndex()) label(c, ch, x + 8 * m.zoom, tabMid + (i - 1) * 13 * m.zoom, 11 * m.zoom, p.ink, bold = true)
        for ((i, l) in info.stringLabels.withIndex()) label(c, l, x + 20 * m.zoom, m.tabY(i + 1), 7 * m.zoom, p.faint)
        x += 24 * m.zoom
        val sharpSteps = intArrayOf(8, 5, 9, 6, 3, 7, 4)
        val flatSteps = intArrayOf(4, 7, 3, 6, 2, 5, 1)
        for (i in 0 until abs(info.fifths)) {
            val step = if (info.fifths > 0) sharpSteps[i] else flatSteps[i]
            glyphs.draw(c, if (info.fifths > 0) SMuFL.SHARP else SMuFL.FLAT, x, m.y(step), m.space, p.ink)
            x += 8 * m.zoom
        }
        if (measure.showTimeSignature) {
            x += 3 * m.zoom
            drawNumber(c, info.timeSignature.beats, x, m.y(6), m, p)
            drawNumber(c, info.timeSignature.beatUnit, x, m.y(2), m, p)
        }
    }

    private fun drawNumber(c: Canvas, n: Int, x0: Float, y: Float, m: ScoreMetrics, p: ScorePalette) {
        var x = x0
        for (ch in n.toString()) {
            val cp = SMuFL.timeSigDigit(ch - '0')
            glyphs.draw(c, cp, x, y, m.space, p.ink)
            x += glyphs.width(cp) * m.space
        }
    }

    private fun drawStandard(c: Canvas, items: List<LayoutItem>, system: LayoutSystem, m: ScoreMetrics, p: ScorePalette, h: ScoreHighlight) {
        val stemLength = 3.5f * m.space
        val headHalf = 0.59f * m.space
        val stemW = max(1f, 0.12f * m.space)
        val stemEnds = HashMap<Int, Float>()
        val beamY = HashMap<Int, Float>()
        for (g in items.mapNotNull { it.beamGroup }.toSet()) {
            val group = items.filter { it.beamGroup == g }
            val up = group.firstOrNull()?.stemUp ?: continue
            val ys = group.map { m.y(it.staffStep) }
            val extra = max(0, (group.maxOfOrNull { it.value.flagCount } ?: 1) - 1) * 0.6f * m.space
            beamY[g] = if (up) min(ys.min() - stemLength - extra, m.y(4)) else max(ys.max() + stemLength + extra, m.y(4))
        }
        for (it in items) {
            val color = if (it.noteID != null && it.noteID == h.playingNoteID) p.highlight else p.ink
            if (it.isRest) { drawRest(c, it, m, withAlpha(p.ink, 0.85f)); continue }
            val x = it.x.toFloat()
            val y = m.y(it.staffStep)
            val ledgerColor = withAlpha(p.ink, 0.8f)
            if (it.staffStep <= -2) { var s = -2; while (s >= it.staffStep) { line(c, x - headHalf - 3, m.y(s), x + headHalf + 3, m.y(s), ledgerColor, max(0.9f, m.zoom)); s -= 2 } }
            else if (it.staffStep >= 10) { var s = 10; while (s <= it.staffStep) { line(c, x - headHalf - 3, m.y(s), x + headHalf + 3, m.y(s), ledgerColor, max(0.9f, m.zoom)); s += 2 } }
            val head = when (it.value) { NoteValue.WHOLE -> SMuFL.NOTEHEAD_WHOLE; NoteValue.HALF -> SMuFL.NOTEHEAD_HALF; else -> SMuFL.NOTEHEAD_BLACK }
            val headW = (if (it.value == NoteValue.WHOLE) 1.69f else 1.18f) * m.space
            glyphs.draw(c, head, x - headW / 2, y, m.space, color)
            it.accidental?.let { acc ->
                val cp = when (acc) { Accidental.SHARP -> SMuFL.SHARP; Accidental.FLAT -> SMuFL.FLAT; Accidental.NATURAL -> SMuFL.NATURAL; Accidental.DOUBLE_SHARP -> SMuFL.DOUBLE_SHARP; Accidental.DOUBLE_FLAT -> SMuFL.DOUBLE_FLAT }
                glyphs.draw(c, cp, x - headW / 2 - glyphs.width(cp) * m.space - 2, y, m.space, color)
            }
            if (it.dots > 0) {
                val dotY = if (it.staffStep % 2 == 0) y - m.space / 2 else y
                fill.color = color; c.drawCircle(x + headW / 2 + 0.55f * m.space, dotY, 0.2f * m.space, fill)
            }
            if (!it.value.hasStem) continue
            val stemX = if (it.stemUp) x + headW / 2 - stemW / 2 else x - headW / 2 + stemW / 2
            val endY = it.beamGroup?.let { g -> beamY[g] } ?: if (it.stemUp) y - stemLength else y + stemLength
            stemEnds[it.id] = endY
            line(c, stemX, y, stemX, endY, color, stemW)
            if (it.beamGroup == null && it.value.flagCount > 0) {
                val cp = when (it.value.flagCount) {
                    1 -> if (it.stemUp) SMuFL.FLAG_8TH_UP else SMuFL.FLAG_8TH_DOWN
                    2 -> if (it.stemUp) SMuFL.FLAG_16TH_UP else SMuFL.FLAG_16TH_DOWN
                    else -> if (it.stemUp) SMuFL.FLAG_32ND_UP else SMuFL.FLAG_32ND_DOWN
                }
                glyphs.draw(c, cp, stemX - stemW / 2, endY, m.space, color)
            }
        }
        // Beams.
        val thickness = 0.5f * m.space
        for (g in items.mapNotNull { it.beamGroup }.toSet()) {
            val group = items.filter { it.beamGroup == g }.sortedBy { it.x }
            val by = beamY[g] ?: continue
            if (group.size < 2) continue
            val up = group.first().stemUp
            val headW = 1.18f * m.space
            fun sx(it: LayoutItem) = if (up) it.x.toFloat() + headW / 2 - stemW / 2 else it.x.toFloat() - headW / 2 + stemW / 2
            val dir = if (up) 1 else -1
            for (level in 1..3) {
                val y = by + dir * (level - 1) * 0.75f * m.space
                var i = 0
                while (i < group.size) {
                    if (group[i].value.flagCount < level) { i++; continue }
                    var j = i
                    while (j + 1 < group.size && group[j + 1].value.flagCount >= level) j++
                    var x1 = sx(group[i]); var x2 = sx(group[j])
                    if (i == j) { if (i == group.size - 1) x1 -= m.space * 1.1f else x2 += m.space * 1.1f }
                    val playing = (i..j).any { k -> group[k].noteID != null && group[k].noteID == h.playingNoteID }
                    val top = if (up) y else y - thickness
                    rect(c, min(x1, x2), top, max(x1, x2) + stemW / 2, top + thickness, if (playing && i == j) p.highlight else p.ink)
                    i = j + 1
                }
            }
        }
        // Triplet numbers.
        for (g in items.mapNotNull { it.tripletGroup }.toSet()) {
            val group = items.filter { it.tripletGroup == g }.sortedBy { it.x }
            val first = group.firstOrNull() ?: continue
            val ys = group.map { stemEnds[it.id] ?: m.y(it.staffStep) }
            val y = if (first.stemUp) ys.min() - 0.8f * m.space else ys.max() + 1.6f * m.space
            glyphs.draw(c, SMuFL.TUPLET_3, ((first.x + group.last().x) / 2).toFloat() - 0.6f * m.space, y, m.space * 0.8f, p.ink)
        }
        // Ties.
        for ((i, it) in items.withIndex()) {
            if (!it.tiedToNext) continue
            val next = items.drop(i + 1).firstOrNull { n -> n.noteID == it.noteID && n.isTieContinuation }
            val x2 = next?.let { n -> n.x.toFloat() - 0.6f * m.space } ?: (system.width.toFloat() - 2)
            drawTie(c, it.x.toFloat() + 0.6f * m.space, x2, m.y(it.staffStep), it.stemUp, m, p.ink)
        }
        items.firstOrNull { !it.isRest }?.takeIf { it.isTieContinuation }?.let {
            drawTie(c, max(0f, it.x.toFloat() - 3 * m.space), it.x.toFloat() - 0.6f * m.space, m.y(it.staffStep), it.stemUp, m, p.ink)
        }
    }

    private fun drawTie(c: Canvas, x1: Float, x2: Float, y: Float, below: Boolean, m: ScoreMetrics, color: Int) {
        if (x2 <= x1) return
        val dir = if (below) 1 else -1
        val y0 = y + dir * 0.7f * m.space
        val h = min(1.2f * m.space, (x2 - x1) * 0.25f)
        val path = Path().apply {
            moveTo(x1, y0); quadTo((x1 + x2) / 2, y0 + dir * h * 1.6f, x2, y0); quadTo((x1 + x2) / 2, y0 + dir * h * 1.2f, x1, y0); close()
        }
        fill.color = color; c.drawPath(path, fill)
    }

    private fun drawRest(c: Canvas, it: LayoutItem, m: ScoreMetrics, color: Int) {
        var step = 4
        val cp = when (it.value) {
            NoteValue.WHOLE -> { step = 6; SMuFL.REST_WHOLE }
            NoteValue.HALF -> SMuFL.REST_HALF; NoteValue.QUARTER -> SMuFL.REST_QUARTER; NoteValue.EIGHTH -> SMuFL.REST_8TH
            NoteValue.SIXTEENTH -> SMuFL.REST_16TH; NoteValue.THIRTY_SECOND -> SMuFL.REST_32ND
        }
        val w = glyphs.width(cp) * m.space
        glyphs.draw(c, cp, it.x.toFloat() - w / 2, m.y(step), m.space, color)
        if (it.dots > 0) { fill.color = color; c.drawCircle(it.x.toFloat() + w / 2 + 0.5f * m.space, m.y(5), 0.2f * m.space, fill) }
    }

    private fun drawTab(c: Canvas, items: List<LayoutItem>, m: ScoreMetrics, p: ScorePalette, h: ScoreHighlight) {
        val fontSize = 10.5f * m.zoom
        var previous: LayoutItem? = null
        var pmStart: Float? = null
        var pmEnd = 0f
        fun flushPM() {
            val s = pmStart ?: return
            val y = m.tabTop - 10 * m.zoom
            label(c, "P.M.", s, y, 8 * m.zoom, p.ink, bold = true, align = Paint.Align.LEFT)
            if (pmEnd > s + 26 * m.zoom) {
                stroke.color = withAlpha(p.ink, 0.8f); stroke.strokeWidth = 0.8f; stroke.pathEffect = DashPathEffect(floatArrayOf(3f, 2f), 0f)
                c.drawPath(Path().apply { moveTo(s + 22 * m.zoom, y); lineTo(pmEnd, y); lineTo(pmEnd, y + 4 * m.zoom) }, stroke)
                stroke.pathEffect = null
            }
            pmStart = null
        }
        for (it in items) {
            if (it.isRest) { flushPM(); continue }
            val playing = it.noteID == h.playingNoteID
            val x = it.x.toFloat()
            val y = m.tabY(it.string)
            if (!it.isTieContinuation) {
                val s = "${it.fret}"
                val w = s.length * 6.4f * m.zoom + 3
                rect(c, x - w / 2, y - 6 * m.zoom, x + w / 2, y + 6 * m.zoom, p.background)
                if (playing) { fill.color = p.highlight; c.drawRoundRect(RectF(x - w / 2 - 2, y - 7 * m.zoom, x + w / 2 + 2, y + 7 * m.zoom), 4f, 4f, fill) }
                label(c, s, x, y, fontSize, if (playing) 0xFFFFFFFF.toInt() else p.ink, bold = true)
                drawTechnique(c, it, previous, m, p)
                if (it.technique == Technique.PALM_MUTE) { if (pmStart == null) pmStart = x - 4 * m.zoom; pmEnd = x + 6 * m.zoom } else flushPM()
            }
            drawRhythm(c, it, items, m, if (playing) p.highlight else withAlpha(p.ink, 0.8f))
            previous = it
        }
        flushPM()
    }

    private fun drawTechnique(c: Canvas, it: LayoutItem, prev: LayoutItem?, m: ScoreMetrics, p: ScorePalette) {
        val x = it.x.toFloat()
        val y = m.tabY(it.string)
        stroke.pathEffect = null
        when (it.technique) {
            Technique.HAMMER_ON, Technique.PULL_OFF -> {
                val x1 = (prev?.x?.toFloat() ?: (x - 18 * m.zoom)) + 3
                val x2 = x - 3
                val top = m.tabY(min(it.string, prev?.string ?: it.string)) - 8 * m.zoom
                stroke.color = withAlpha(p.ink, 0.85f); stroke.strokeWidth = 1f
                c.drawPath(Path().apply { moveTo(x1, top + 2); quadTo((x1 + x2) / 2, top - 7 * m.zoom, x2, top + 2) }, stroke)
                label(c, if (it.technique == Technique.HAMMER_ON) "H" else "P", (x1 + x2) / 2, top - 9 * m.zoom, 8 * m.zoom, p.ink, bold = true)
            }
            Technique.SLIDE -> {
                val x1 = (prev?.x?.toFloat() ?: (x - 18 * m.zoom)) + 7 * m.zoom
                val x2 = x - 7 * m.zoom
                val up = (prev?.fret ?: 0) < it.fret
                line(c, x1, y + (if (up) 4 else -4) * m.zoom, x2, y + (if (up) -4 else 4) * m.zoom, p.ink, 1.2f)
            }
            Technique.BEND -> {
                val x0 = x + 7 * m.zoom
                val top = m.tabTop - 16 * m.zoom
                stroke.color = p.ink; stroke.strokeWidth = 1.2f
                c.drawPath(Path().apply { moveTo(x0, y); quadTo(x0 + 8 * m.zoom, y, x0 + 8 * m.zoom, top + 4 * m.zoom) }, stroke)
                fill.color = p.ink
                c.drawPath(Path().apply { moveTo(x0 + 8 * m.zoom, top); lineTo(x0 + 5 * m.zoom, top + 5 * m.zoom); lineTo(x0 + 11 * m.zoom, top + 5 * m.zoom); close() }, fill)
                val a = it.bendSemitones ?: 2.0
                val l = when (a) { 2.0 -> "full"; 1.0 -> "½"; 3.0 -> "1½"; else -> String.format(java.util.Locale.US, "%.1f", a / 2) }
                label(c, l, x0 + 8 * m.zoom, top - 6 * m.zoom, 8 * m.zoom, p.ink, bold = true)
            }
            Technique.VIBRATO -> {
                val yTop = m.tabTop - 9 * m.zoom
                val start = x - 4 * m.zoom
                val path = Path().apply {
                    moveTo(start, yTop)
                    for (k in 0 until 6) { val xx = start + k * 4 * m.zoom; quadTo(xx + 2 * m.zoom, yTop + (if (k % 2 == 0) -3 else 3) * m.zoom, xx + 4 * m.zoom, yTop) }
                }
                stroke.color = p.ink; stroke.strokeWidth = 1.2f; c.drawPath(path, stroke)
            }
            else -> {}
        }
    }

    private fun drawRhythm(c: Canvas, it: LayoutItem, items: List<LayoutItem>, m: ScoreMetrics, color: Int) {
        if (!it.value.hasStem) return
        val x = it.x.toFloat()
        val top = if (it.value == NoteValue.HALF) m.rhythmTop + 8 * m.zoom else m.rhythmTop
        line(c, x, top, x, m.rhythmBottom, color, 1f)
        if (it.dots > 0) { fill.color = color; c.drawCircle(x + 4.2f * m.zoom, m.rhythmBottom - 2.8f * m.zoom, 1.2f * m.zoom, fill) }
        if (it.value.flagCount == 0) return
        val g = it.beamGroup
        if (g != null) {
            val group = items.filter { o -> o.beamGroup == g }.sortedBy { o -> o.x }
            val idx = group.indexOfFirst { o -> o.id == it.id }.takeIf { i -> i >= 0 } ?: return
            for (level in 1..it.value.flagCount) {
                val y = m.rhythmBottom - (level - 1) * 4 * m.zoom - 2.5f * m.zoom
                val hasPrev = idx > 0 && group[idx - 1].value.flagCount >= level
                val hasNext = idx + 1 < group.size && group[idx + 1].value.flagCount >= level
                if (hasNext) rect(c, x, y, group[idx + 1].x.toFloat(), y + 2.5f * m.zoom, color)
                else if (!hasPrev) { val w = 5 * m.zoom; val l = if (idx + 1 < group.size) x else x - w; rect(c, l, y, l + w, y + 2.5f * m.zoom, color) }
            }
        } else {
            stroke.color = color; stroke.strokeWidth = 1.2f; stroke.pathEffect = null
            for (level in 1..it.value.flagCount) {
                val y = m.rhythmBottom - (level - 1) * 4 * m.zoom
                c.drawPath(Path().apply { moveTo(x, y); quadTo(x + 6 * m.zoom, y - 1, x + 6 * m.zoom, y - 7 * m.zoom) }, stroke)
            }
        }
    }
}
