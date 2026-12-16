package app.fword.android

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import app.fword.core.GenerationSource

/** F WORD visual identity: charcoal background, white type, electric purple accent. */
object FColors {
    val background = Color(0xFF0E0E11)
    val surface = Color(0xFF1A1A1F)
    val surfaceHigh = Color(0xFF26262E)
    val stroke = Color(0x14FFFFFF)
    val accent = Color(0xFF9E61FF)
    val accentSoft = Color(0x2E9E61FF)
    val mutedBlue = Color(0xFF6B8FDB)
    val text = Color.White
    val textSecondary = Color(0x9EFFFFFF)
    val warning = Color(0xFFFFB84D)
    val danger = Color(0xFFFF6B6B)
}

@Composable
fun FWordTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = FColors.accent, onPrimary = Color.White, secondary = FColors.mutedBlue,
            background = FColors.background, onBackground = FColors.text,
            surface = FColors.background, onSurface = FColors.text,
            surfaceVariant = FColors.surface, onSurfaceVariant = FColors.textSecondary,
            surfaceContainer = FColors.surface, surfaceContainerHigh = FColors.surfaceHigh,
            surfaceContainerHighest = FColors.surfaceHigh, surfaceContainerLow = FColors.surface,
            outline = Color(0x33FFFFFF), outlineVariant = FColors.stroke, error = FColors.danger,
        ),
        content = content,
    )
}

/** Colours for drawing a score: light-on-dark on screen, black-on-white for PDF. */
data class ScorePalette(val ink: Int, val faint: Int, val background: Int, val highlight: Int, val selection: Int, val label: Int) {
    companion object {
        val screen = ScorePalette(0xEBFFFFFF.toInt(), 0x59FFFFFF, 0xFF0E0E11.toInt(), 0xFF9E61FF.toInt(), 0xFF6B8FDB.toInt(), 0xFF9E61FF.toInt())
        val print = ScorePalette(0xFF000000.toInt(), 0x73000000, 0xFFFFFFFF.toInt(), 0xFF000000.toInt(), 0xFF000000.toInt(), 0xFF000000.toInt())
    }
}

/** How a song's origin is shown: the label always says whether it came from Cloud AI, the local generator, audio or editing. */
fun sourceColor(s: GenerationSource): Color = when (s) {
    is GenerationSource.CloudAI -> FColors.accent
    is GenerationSource.LocalAlgorithmic -> FColors.warning
    is GenerationSource.Transcription -> FColors.mutedBlue
    is GenerationSource.Imported -> FColors.mutedBlue
    GenerationSource.Manual -> FColors.textSecondary
}
