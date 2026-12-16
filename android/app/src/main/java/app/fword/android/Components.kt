package app.fword.android

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.fword.core.GenerationSource

@Composable
fun ScreenTitle(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier = modifier.padding(top = 8.dp, bottom = 8.dp), fontSize = 34.sp, fontWeight = FontWeight.Black, color = FColors.text)

@Composable
fun SectionHeader(text: String) =
    Text(text.uppercase(), modifier = Modifier.padding(start = 4.dp, top = 18.dp, bottom = 6.dp), fontSize = 12.sp, letterSpacing = 1.sp,
        color = FColors.textSecondary, fontWeight = FontWeight.SemiBold)

@Composable
fun Card(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().background(FColors.surface, RoundedCornerShape(18.dp)).border(1.dp, FColors.stroke, RoundedCornerShape(18.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp), content = content)

@Composable
fun Footnote(text: String, color: Color = FColors.textSecondary) = Text(text, fontSize = 13.sp, color = color, modifier = Modifier.padding(horizontal = 4.dp, vertical = 4.dp))

@Composable
fun PrimaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, icon: ImageVector? = null, onClick: () -> Unit) =
    Button(onClick, modifier.fillMaxWidth().height(52.dp), enabled = enabled, shape = RoundedCornerShape(14.dp),
        colors = ButtonDefaults.buttonColors(containerColor = FColors.accent, disabledContainerColor = FColors.surfaceHigh)) {
        if (icon != null) { Icon(icon, null); Spacer(Modifier.width(8.dp)) }
        Text(text, fontWeight = FontWeight.Bold, fontSize = 16.sp)
    }

@Composable
fun Pill(text: String, modifier: Modifier = Modifier, selected: Boolean = false, enabled: Boolean = true, onClick: () -> Unit) =
    Box(modifier.background(if (selected) FColors.accent else FColors.surfaceHigh, RoundedCornerShape(10.dp))
        .clickable(enabled = enabled, onClick = onClick).padding(horizontal = 12.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
        Text(text, color = if (enabled) FColors.text else FColors.textSecondary, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, maxLines = 1)
    }

@Composable
fun <T> Segmented(options: List<T>, selected: T, label: (T) -> String, modifier: Modifier = Modifier, tag: String? = null, onSelect: (T) -> Unit) {
    SingleChoiceSegmentedButtonRow(modifier.fillMaxWidth().let { if (tag != null) it.testTag(tag) else it }) {
        options.forEachIndexed { i, o ->
            SegmentedButton(selected = o == selected, onClick = { onSelect(o) }, shape = SegmentedButtonDefaults.itemShape(i, options.size),
                colors = SegmentedButtonDefaults.colors(activeContainerColor = FColors.surfaceHigh, activeContentColor = FColors.text,
                    inactiveContainerColor = FColors.surface, inactiveContentColor = FColors.text, activeBorderColor = FColors.stroke, inactiveBorderColor = FColors.stroke),
                icon = {}, modifier = Modifier.testTag("seg_${label(o)}")) { Text(label(o), maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
    }
}

/** A labelled row that opens a menu of choices. */
@Composable
fun <T> Choice(title: String, options: List<T>, selected: T, label: (T) -> String, enabled: (T) -> Boolean = { true }, tag: String? = null, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().let { if (tag != null) it.testTag(tag) else it }.clickable { open = true }.padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, color = FColors.text, modifier = Modifier.weight(1f))
            Text(label(selected), color = FColors.accent, fontWeight = FontWeight.SemiBold)
            Icon(Icons.Filled.ArrowDropDown, null, tint = FColors.accent)
        }
        DropdownMenu(open, onDismissRequest = { open = false }) {
            options.forEach { o ->
                DropdownMenuItem(text = { Text(label(o)) }, enabled = enabled(o), onClick = { open = false; onSelect(o) })
            }
        }
    }
}

@Composable
fun LabeledSlider(title: String, value: Float, range: ClosedFloatingPointRange<Float>, valueLabel: String, steps: Int = 0, onChange: (Float) -> Unit) {
    Column {
        Row { Text(title, color = FColors.text, modifier = Modifier.weight(1f)); Text(valueLabel, color = FColors.textSecondary) }
        Slider(value, onChange, valueRange = range, steps = steps)
    }
}

@Composable
fun Stepper(title: String, value: Int, range: IntRange, onChange: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text("$title: $value", color = FColors.text, modifier = Modifier.weight(1f))
        Pill("−", enabled = value > range.first) { onChange(value - 1) }
        Spacer(Modifier.width(8.dp))
        Pill("+", enabled = value < range.last) { onChange(value + 1) }
    }
}

@Composable
fun Notice(text: String, color: Color = FColors.warning, icon: ImageVector? = null) {
    Row(Modifier.fillMaxWidth().background(color.copy(alpha = 0.10f), RoundedCornerShape(12.dp)).padding(12.dp), verticalAlignment = Alignment.Top) {
        if (icon != null) { Icon(icon, null, tint = color, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)) }
        Text(text, color = color, fontSize = 14.sp)
    }
}

@Composable
fun SourceBadge(source: GenerationSource) {
    val c = sourceColor(source)
    Text(source.shortLabel, color = c, fontSize = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1, softWrap = false,
        modifier = Modifier.border(BorderStroke(1.dp, c.copy(alpha = 0.6f)), RoundedCornerShape(8.dp)).padding(horizontal = 8.dp, vertical = 3.dp))
}

@Composable
fun RowScope.Grow() = Spacer(Modifier.weight(1f))

@Composable
fun SmallLabel(text: String) = Text(text, color = FColors.textSecondary, fontSize = 13.sp, style = MaterialTheme.typography.bodySmall)
