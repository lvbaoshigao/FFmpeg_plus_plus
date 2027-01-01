package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt

internal val LocalInsidePanel = staticCompositionLocalOf { false }

/** Keep one keyboard and touch target for the whole row. The popup belongs to the
 * value box, so the label and any multi-line hint never shift its horizontal anchor. */
@Composable
internal fun <T> ChoiceDropdown(
    title: String, options: List<T>, selected: T?, label: (T) -> String,
    modifier: Modifier = Modifier,
    fallback: String = "", hint: String? = null, detail: ((T) -> String?)? = null,
    enabled: Boolean = true, onSelected: (T) -> Unit,
) {
    SelectionField(title, selected?.let(label) ?: fallback, modifier, hint, enabled && options.isNotEmpty()) { open, dismiss ->
        for (item in options) {
            val checked = selected == item
            val reveal = if (checked) remember { BringIntoViewRequester() } else null
            if (open && reveal != null) LaunchedEffect(reveal) {
                withFrameNanos { }
                reveal.bringIntoView()
            }
            AppMenuItem(text = {
                Column {
                    Text(label(item), softWrap = true, maxLines = Int.MAX_VALUE, overflow = TextOverflow.Clip)
                    detail?.invoke(item)?.takeIf { it.isNotBlank() }?.let {
                        Text(it, style = MaterialTheme.typography.bodySmall,
                            softWrap = true, maxLines = Int.MAX_VALUE, overflow = TextOverflow.Clip)
                    }
                }
            }, selected = checked,
                modifier = if (reveal == null) Modifier else Modifier.bringIntoViewRequester(reveal),
                trailingIcon = if (checked) {{ Icon(Icons.Rounded.Check, null) }} else null,
                onClick = { if (open) { dismiss(); onSelected(item) } })
        }
    }
}

/** The search-enabled model picker shares the same anchor, focus and popup as list choices. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SelectionField(
    title: String, display: String, modifier: Modifier = Modifier, hint: String? = null,
    available: Boolean = true, fieldFraction: Float = .53f,
    content: @Composable ColumnScope.(open: Boolean, dismiss: () -> Unit) -> Unit,
) {
    var open by remember(available) { mutableStateOf(false) }
    var focused by remember { mutableStateOf(false) }
    val interaction = remember { MutableInteractionSource() }
    val glass = LocalStyle.current == Appearance.Glass
    val insidePanel = LocalInsidePanel.current
    val colors = MaterialTheme.colorScheme
    val highlight = open || focused
    val foreground = if (available) colors.onSurface else colors.onSurface.copy(alpha = .38f)
    ExposedDropdownMenuBox(open, { if (available) open = it }, modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).semantics(mergeDescendants = true) {
            if (!available) disabled()
            else if (open) collapse { open = false; true }
            else expand { open = true; true }
        }.menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable, enabled = available)
            .onFocusChanged { focused = it.isFocused }.focusable(available, interaction).padding(horizontal = 2.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).padding(vertical = 4.dp)) {
                Text(title, style = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp, lineHeight = 20.sp),
                    color = if (highlight && available) colors.primary else foreground,
                    softWrap = true, maxLines = Int.MAX_VALUE, overflow = TextOverflow.Clip)
                if (!hint.isNullOrBlank()) Text(hint, style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 16.sp),
                    color = colors.onSurfaceVariant)
            }
            val density = LocalDensity.current
            var width by remember { mutableIntStateOf(0) }
            // The fraction caps long values. Short values leave the extra room to the description.
            Box(Modifier.layout { measurable, constraints ->
                val cap = (constraints.maxWidth * fieldFraction).roundToInt().coerceAtLeast(constraints.minWidth)
                val field = measurable.measure(constraints.copy(maxWidth = cap))
                layout(field.width, field.height) { field.placeRelative(0, 0) }
            }.widthIn(min = 80.dp, max = 180.dp).width(IntrinsicSize.Max).onSizeChanged { width = it.width }) {
                val panel = if (glass) MaterialTheme.shapes.medium else RoundedCornerShape(16.dp)
                val field = MaterialTheme.shapes.medium
                val surface = when {
                    // The parent card already supplies the surface and outline.
                    // Keep this value flat; the row, arrow and colour own its feedback.
                    insidePanel -> Modifier
                    glass -> Modifier.glassChoiceFace(field, highlight, available)
                    else -> Modifier
                        .background(if (available) colors.surfaceContainerHighest else colors.onSurface.copy(alpha = .06f), field)
                        .border(if (highlight) 2.dp else 1.dp,
                            if (highlight) colors.primary else colors.outlineVariant.copy(alpha = .60f), field)
                }
                Row(Modifier.fillMaxWidth().heightIn(min = 36.dp).testTag("selection-field-value").then(surface)
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(display, Modifier.weight(1f).testTag("selection-field-text"), style = MaterialTheme.typography.bodyLarge.copy(fontSize = 14.sp, lineHeight = 20.sp),
                        color = if (highlight && available) colors.primary else foreground,
                        softWrap = true, maxLines = Int.MAX_VALUE, overflow = TextOverflow.Clip)
                    CompositionLocalProvider(LocalContentColor provides when {
                        !available -> foreground
                        highlight -> colors.primary
                        else -> colors.onSurfaceVariant
                    }) {
                        MenuArrow(open)
                    }
                }
                val bounds = Modifier.widthIn(min = with(density) { width.toDp() }, max = 300.dp)
                    .heightIn(max = 360.dp).selectableGroup()
                CompositionLocalProvider(LocalGlassBackdrop provides null, LocalHeaderAction provides false) {
                    ExposedDropdownMenu(expanded = open, onDismissRequest = { open = false }, matchAnchorWidth = false,
                        modifier = if (glass) bounds.glassWindow(panel, animateIn = false) else bounds,
                        shape = panel, containerColor = if (glass) Color.Transparent else colors.surfaceContainerHigh,
                        shadowElevation = if (glass) 0.dp else MenuDefaults.ShadowElevation) {
                        content(open) { open = false }
                    }
                }
            }
        }
    }
}
