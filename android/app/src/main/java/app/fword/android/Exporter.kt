package app.fword.android

import android.content.Context
import android.content.Intent
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import androidx.core.content.FileProvider
import androidx.core.content.res.ResourcesCompat
import app.fword.core.Composition
import app.fword.core.GuitarVoice
import app.fword.core.MIDIExporter
import app.fword.core.MusicXMLExporter
import app.fword.core.NotationLayout
import app.fword.core.WAVExporter
import java.io.File

enum class ExportFormat(val title: String, val ext: String, val mime: String) {
    MIDI("MIDI (.mid)", "mid", "audio/midi"),
    MUSICXML("MusicXML (score + TAB)", "musicxml", "application/vnd.recordare.musicxml+xml"),
    PDF("PDF (score + TAB)", "pdf", "application/pdf"),
    WAV("WAV (guitar only)", "wav", "audio/wav"),
}

/** Writes export files to the app cache and opens the Android share sheet. Guitar Pro is not offered: it is not implemented. */
object Exporter {
    fun write(context: Context, c: Composition, format: ExportFormat, voice: GuitarVoice): File {
        val dir = File(context.cacheDir, "exports").apply { mkdirs() }
        val name = c.title.replace(Regex("[^A-Za-z0-9 _-]"), "").trim().ifEmpty { "F WORD melody" }.take(60)
        val file = File(dir, "$name.${format.ext}")
        when (format) {
            ExportFormat.MIDI -> file.writeBytes(MIDIExporter.export(c))
            ExportFormat.MUSICXML -> file.writeText(MusicXMLExporter.export(c))
            ExportFormat.WAV -> file.writeBytes(WAVExporter.export(c, voice))
            ExportFormat.PDF -> renderPDF(context, c, file)
        }
        return file
    }

    fun share(context: Context, file: File, format: ExportFormat) {
        val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
        val send = Intent(Intent.ACTION_SEND).setType(format.mime).putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(send, "Export ${file.name}").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** Vector PDF (US Letter) of the score and TAB, paginated by systems. */
    fun renderPDF(context: Context, c: Composition, file: File) {
        val pageW = 612; val pageH = 792; val margin = 40f
        val font = ResourcesCompat.getFont(context, R.font.bravura) ?: Typeface.DEFAULT
        val renderer = ScoreRenderer(MusicGlyphs(font))
        val layout = NotationLayout(c, (pageW - margin * 2).toDouble())
        val info = ScoreHeaderInfo(c)
        val doc = PdfDocument()
        val title = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 20f; typeface = Typeface.DEFAULT_BOLD; color = 0xFF000000.toInt() }
        val sub = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = 9f; color = 0xFF555555.toInt() }
        var pageNo = 0
        var page: PdfDocument.Page? = null
        var y = 0f
        fun newPage() {
            page?.let { doc.finishPage(it) }
            pageNo++
            page = doc.startPage(PdfDocument.PageInfo.Builder(pageW, pageH, pageNo).create())
            y = margin
            val canvas = page!!.canvas
            canvas.drawColor(0xFFFFFFFF.toInt())
            if (pageNo == 1) {
                canvas.drawText(c.title, margin, y + 18, title)
                val line = "${c.key.displayName} · ${c.tempo} BPM · ${c.timeSignature.displayName} · ${c.tuning.name}" +
                    (if (c.capo > 0) " · Capo ${c.capo}" else "") + " · ${c.source.label}"
                canvas.drawText(line, margin, y + 34, sub)
                y += 48
            }
            canvas.drawText("F WORD · page $pageNo", margin, pageH - 20f, sub)
        }
        newPage()
        for ((i, s) in layout.systems.withIndex()) {
            val m = ScoreMetrics.forSystem(s, 1f)
            if (y + m.height > pageH - margin) newPage()
            val canvas = page!!.canvas
            canvas.save(); canvas.translate(margin, y)
            renderer.draw(canvas, s, m, info, ScorePalette.print, ScoreHighlight(), i == 0, c.totalTicks)
            canvas.restore()
            y += m.height + 10
        }
        page?.let { doc.finishPage(it) }
        file.outputStream().use { doc.writeTo(it) }
        doc.close()
    }
}
