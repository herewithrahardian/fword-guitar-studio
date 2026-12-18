package app.fword.android

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.res.ResourcesCompat
import app.fword.core.Composition
import app.fword.core.LayoutItem
import app.fword.core.LayoutSystem
import app.fword.core.NotationLayout
import kotlin.math.abs

@Composable
fun rememberScoreRenderer(): ScoreRenderer {
    val context = LocalContext.current
    return remember { ScoreRenderer(MusicGlyphs(ResourcesCompat.getFont(context, R.font.bravura) ?: android.graphics.Typeface.DEFAULT)) }
}

/**
 * Standard notation + TAB drawn from the composition. Both staves come from the same layout items,
 * so they always agree. Tap a note in either staff to select it.
 */
/** Where the user tapped in edit mode: the time under the finger and which part of the system. */
data class ScoreTap(val tick: Int, val region: Region, val item: LayoutItem?) {
    sealed class Region {
        /** A line or space of the standard staff (0 = bottom line, 2 per staff space). */
        data class Staff(val step: Int) : Region()
        /** A TAB string (1 = high E). */
        data class Tab(val string: Int) : Region()
        data object Rhythm : Region()
    }
}

/**
 * Standard notation + TAB drawn from the composition. Both staves come from the same layout items,
 * so they always agree. Tap a note in either staff to select it. With [onEditTap] set (edit mode) a
 * tap reports the time, staff line or TAB string instead.
 */
@Composable
fun ScoreView(c: Composition, revision: Int, zoom: Float, highlight: ScoreHighlight, autoScroll: Boolean,
              modifier: Modifier = Modifier, editGrid: Int = 12, onEditTap: ((ScoreTap) -> Unit)? = null,
              /** A tap on a chord symbol above the staff (chord change). */
              onChordTap: ((String) -> Unit)? = null,
              onSelect: (LayoutItem?) -> Unit) {
    val renderer = rememberScoreRenderer()
    BoxWithConstraints(modifier.fillMaxSize().testTag("score").semantics { contentDescription = "Score and guitar tab" }) {
        val width = maxWidth.value - 24
        val layout = remember(c.id, revision, width, zoom) { NotationLayout(c, maxOf(200.0, width.toDouble()), zoom.toDouble()) }
        val info = remember(c.id, revision) { ScoreHeaderInfo(c) }
        val list = rememberLazyListState()
        val playingSystem = highlight.playheadTick?.let { layout.systemIndex(it.toInt()) }
        LaunchedEffect(playingSystem) { if (autoScroll && playingSystem != null) list.animateScrollToItem(playingSystem) }
        LazyColumn(state = list, contentPadding = PaddingValues(horizontal = 12.dp, vertical = 8.dp), modifier = Modifier.testTag("scoreList")) {
            itemsIndexed(layout.systems, key = { i, _ -> "$revision-$i" }) { _, system ->
                val m = ScoreMetrics.forSystem(system, zoom)
                SystemCanvas(system, m, info, highlight, renderer, system.index == 0, c.totalTicks, width, editGrid, onEditTap, onChordTap, onSelect)
            }
        }
    }
}

@Composable
private fun SystemCanvas(system: LayoutSystem, m: ScoreMetrics, info: ScoreHeaderInfo, highlight: ScoreHighlight, renderer: ScoreRenderer,
                         isFirst: Boolean, songEnd: Int, width: Float, editGrid: Int, onEditTap: ((ScoreTap) -> Unit)?,
                         onChordTap: ((String) -> Unit)?, onSelect: (LayoutItem?) -> Unit) {
    // The latest callbacks, without restarting tap detection on every recomposition.
    val editHandler by rememberUpdatedState(onEditTap)
    val selectHandler by rememberUpdatedState(onSelect)
    val chordHandler by rememberUpdatedState(onChordTap)
    Canvas(Modifier.width(width.dp).height(m.height.dp).padding(bottom = 0.dp).pointerInput(system, m, onEditTap != null, editGrid) {
        detectTapGestures { o ->
            val x = o.x / density; val y = o.y / density
            val chordTap = chordHandler
            if (chordTap != null) chordHit(system, m, x, y)?.let { chordTap(it); return@detectTapGestures }
            val edit = editHandler
            if (edit != null) { editTap(system, m, x, y, editGrid)?.let(edit); return@detectTapGestures }
            val select = selectHandler
            if (y < 0 || y > m.rhythmBottom + 6) { select(null); return@detectTapGestures }
            val threshold = 16 * m.zoom
            // Prefer notes over rests, then the closest; a tied piece selects its note.
            val best = system.measures.flatMap { it.items }.filter { abs(it.x - x) <= threshold }
                .minWithOrNull(compareBy<LayoutItem>({ if (it.isRest) 1 else 0 }, { abs(it.x - x) }))
            select(best)
        }
    }) {
        drawIntoCanvas { canvas ->
            val nc = canvas.nativeCanvas
            nc.save(); nc.scale(density, density)
            renderer.draw(nc, system, m, info, ScorePalette.screen, highlight, isFirst, songEnd)
            nc.restore()
        }
    }
}

/** The chord symbol under a tap in the chord row. */
private fun chordHit(system: LayoutSystem, m: ScoreMetrics, x: Float, y: Float): String? {
    if (system.chords.isEmpty() || abs(y - m.chordY) > 14 * m.zoom) return null
    return system.chords.lastOrNull { ch ->
        x >= ch.x - 8 * m.zoom && x <= ch.x + (NotationLayout.chordWidth(ch.symbol) + 10) * m.zoom
    }?.id
}

/**
 * Edit mode: the time under the finger (snapped to a note that starts nearby, else to the grid)
 * and the staff line/space or TAB string that was tapped.
 */
private fun editTap(system: LayoutSystem, m: ScoreMetrics, x: Float, y: Float, grid: Int): ScoreTap? {
    if (y < 0 || y > m.height) return null
    val near = system.measures.flatMap { it.items }.filter { !it.isTieContinuation && abs(it.x - x) <= 11 * m.zoom }
        .minWithOrNull(compareBy<LayoutItem>({ if (it.isRest) 1 else 0 }, { abs(it.x - x) }))
    val tick = near?.start ?: system.tickForX(x.toDouble(), grid)
    val region = when {
        y < (m.staffBottom + m.tabTop) / 2 ->
            ScoreTap.Region.Staff(Math.round((m.staffBottom - y) / (m.space / 2)).coerceIn(-9, 22))
        y <= m.tabBottom + m.tabSpace / 2 ->
            ScoreTap.Region.Tab((Math.round((y - m.tabTop) / m.tabSpace) + 1).coerceIn(1, 6))
        else -> ScoreTap.Region.Rhythm
    }
    return ScoreTap(tick, region, near)
}
