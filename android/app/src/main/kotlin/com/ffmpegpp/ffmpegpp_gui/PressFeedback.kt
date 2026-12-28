package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.geometry.lerp
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.filterIsInstance
import kotlinx.coroutines.launch

// Animate only the painted face so the layout and pointer coordinates stay fixed.
// Press, cancellation, focus and long-click all belong to the native control.
@Composable
internal fun Modifier.monetPress(
    source: MutableInteractionSource, enabled: Boolean = true, rowShape: Shape? = null,
): Modifier {
    val clipped = if (rowShape == null) this else clip(rowShape)
    if (!enabled || LocalStyle.current != Appearance.Material || LocalMotionDisabled.current) return clipped
    val pressure = remember(source) { Animatable(0f) }
    // A native Material button already draws a ripple. Rows draw their own in
    // the same clipped layer as the surface, including on software canvases.
    val wave = if (rowShape != null) remember(source) { Animatable(0f) } else null
    var origin by remember(source) { mutableStateOf(Offset.Unspecified) }
    LaunchedEffect(source, wave) {
        source.interactions.filterIsInstance<PressInteraction>().collectLatest { event ->
            coroutineScope {
                if (event is PressInteraction.Press) {
                    origin = event.pressPosition
                    if (wave != null) launch {
                        wave.snapTo(0f)
                        wave.animateTo(1f, tween(225))
                    }
                    pressure.animateTo(1f, tween(90))
                } else {
                    // Scrollable parents can emit Press and Release in the same frame.
                    // Continue the ripple as a quick tap fades, never on cancelled scrolls.
                    if (event is PressInteraction.Release) {
                        if (wave != null && wave.value < 1f) launch { wave.animateTo(1f, tween(155)) }
                        if (pressure.value < .65f) pressure.animateTo(.65f, tween(50))
                    }
                    pressure.animateTo(0f, spring(dampingRatio = .76f, stiffness = 650f))
                }
            }
        }
    }
    val scaled = drawWithContent {
        // Cap the movement of wide cards, keeping the text and controls readable.
        val amount = (4.dp.toPx() / size.maxDimension.coerceAtLeast(1f)).coerceAtMost(.065f)
        if (pressure.value == 0f) drawContent()
        else scale(1f - amount * pressure.value) { this@drawWithContent.drawContent() }
    }
    if (rowShape == null || wave == null) return scaled
    val ink = MaterialTheme.colorScheme.primary
    return scaled.clip(rowShape).drawWithContent {
        drawContent()
        if (pressure.value > 0f) {
            val t = wave.value
            val start = if (origin.isSpecified) origin else center
            drawCircle(ink, radius = size.minDimension * .17f * (1f - t) + center.getDistance() * t,
                center = lerp(start, center, t), alpha = .115f * pressure.value.coerceAtMost(1f))
        }
    }
}

@Composable
private fun rowIndication() = when {
    LocalMotionDisabled.current -> null
    LocalStyle.current == Appearance.Material -> null
    else -> LocalIndication.current
}

@Composable
private fun Modifier.rowFace(source: MutableInteractionSource, shape: Shape, enabled: Boolean = true): Modifier {
    val face = monetPress(source, enabled, shape)
    val reduced = LocalMotionDisabled.current
    if (!enabled || (!reduced && LocalStyle.current != Appearance.Material)) return face
    val pressed = if (reduced) source.collectIsPressedAsState() else null
    val focused by source.collectIsFocusedAsState()
    val hovered by source.collectIsHoveredAsState()
    val ink = MaterialTheme.colorScheme.onSurface
    return face.drawWithContent {
        drawContent()
        if (pressed?.value == true || focused) drawRect(ink, alpha = .10f)
        else if (hovered) drawRect(ink, alpha = .08f)
    }
}

@Composable
internal fun Modifier.rowAction(
    onClick: () -> Unit, shape: Shape = MaterialTheme.shapes.medium,
    onClickLabel: String? = null, role: Role? = Role.Button,
    onLongClickLabel: String? = null, onLongClick: (() -> Unit)? = null,
): Modifier {
    val source = remember { MutableInteractionSource() }
    val target = rowFace(source, shape)
    return if (onLongClick == null) target.clickable(source, rowIndication(),
        role = role, onClickLabel = onClickLabel, onClick = onClick)
    else target.combinedClickable(source, rowIndication(), role = role,
        onClickLabel = onClickLabel, onClick = onClick,
        onLongClickLabel = onLongClickLabel, onLongClick = onLongClick)
}

@Composable
internal fun Modifier.rowSelectable(
    selected: Boolean, role: Role, shape: Shape = MaterialTheme.shapes.medium, onClick: () -> Unit,
): Modifier {
    val source = remember { MutableInteractionSource() }
    return rowFace(source, shape).selectable(selected, source, rowIndication(), role = role, onClick = onClick)
}

@Composable
internal fun Modifier.rowToggleable(
    checked: Boolean, enabled: Boolean, role: Role,
    source: MutableInteractionSource = remember { MutableInteractionSource() },
    shape: Shape = MaterialTheme.shapes.medium,
    onChange: (Boolean) -> Unit,
) = rowFace(source, shape, enabled)
    .toggleable(checked, source, rowIndication(), enabled, role, onChange)
