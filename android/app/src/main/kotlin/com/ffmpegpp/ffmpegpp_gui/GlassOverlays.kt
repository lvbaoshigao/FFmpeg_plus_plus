package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.offset

// Let the platform centre the measured card. Padding the window itself would
// turn the transparent margins into a dead zone for outside taps.
internal fun Modifier.dialogGutters() = layout { measurable, constraints ->
    val card = measurable.measure(constraints.offset(-48.dp.roundToPx(), -32.dp.roundToPx()))
    layout(card.width, card.height) { card.place(0, 0) }
}

// Popup and Dialog use separate windows. Keep the centre dense, with a little
// transmission towards the rim, without reading the activity's recorded layer.
@Composable
internal fun Modifier.glassWindow(shape: Shape, animateIn: Boolean = true): Modifier {
    val colors = MaterialTheme.colorScheme
    val entrance = if (animateIn && !LocalMotionDisabled.current) {
        val scale = remember { Animatable(.96f) }
        LaunchedEffect(scale) { scale.animateTo(1f, spring(dampingRatio = .78f, stiffness = 560f)) }
        Modifier.graphicsLayer { scaleX = scale.value; scaleY = scale.value }
    } else Modifier
    return then(entrance)
        .glassFallback(colors, shape, liquid = LocalMobile.current.settings.optString("themePreset") != "frosted")
        .border(.8.dp, glassRim(colors.surface, colors.primary), shape)
}

@Composable
internal fun AppAlertDialog(
    onDismissRequest: () -> Unit,
    title: @Composable () -> Unit,
    text: @Composable () -> Unit,
    confirmButton: @Composable () -> Unit,
    dismissButton: (@Composable () -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    if (LocalStyle.current != Appearance.Glass) {
        // Apply one width constraint before measuring scrollable content such
        // as the colour picker. Platform wrap-content sizing can relayout it indefinitely.
        AlertDialog(onDismissRequest = onDismissRequest, containerColor = colors.surfaceContainer,
            modifier = Modifier.dialogGutters().widthIn(max = 440.dp), properties = DialogProperties(usePlatformDefaultWidth = false),
            title = title, text = text, confirmButton = confirmButton, dismissButton = dismissButton)
        return
    }
    // Give a field or scrollable list a stable width before it measures its
    // floating labels. Keep actions reachable above the keyboard on short screens.
    Dialog(onDismissRequest = onDismissRequest, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        CompositionLocalProvider(LocalGlassBackdrop provides null, LocalHeaderAction provides false,
            LocalContentColor provides colors.onSurface) {
            Column(Modifier.dialogGutters().widthIn(max = 440.dp).fillMaxWidth()
                .glassWindow(MaterialTheme.shapes.large).padding(22.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)) {
                ProvideTextStyle(MaterialTheme.typography.titleLarge, title)
                Box(Modifier.fillMaxWidth().weight(1f, fill = false)) {
                    ProvideTextStyle(MaterialTheme.typography.bodyMedium, text)
                }
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, androidx.compose.ui.Alignment.End),
                    verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    dismissButton?.invoke()
                    confirmButton()
                }
            }
        }
    }
}

/** Surfaces with their own layout, e.g. toolbars, chat bubbles and editor sheets. */
@Composable
internal fun AppSurface(
    modifier: Modifier = Modifier,
    shape: Shape = RectangleShape,
    color: Color = MaterialTheme.colorScheme.surface,
    contentColor: Color = contentColorFor(color),
    tonalElevation: Dp = 0.dp,
    border: BorderStroke? = null,
    dialog: Boolean = false,
    onClick: (() -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    val glass = LocalStyle.current == Appearance.Glass
    val source = if (onClick != null) remember { MutableInteractionSource() } else null
    val target = when {
        source == null -> modifier
        glass -> modifier.glassPress(source, shape = shape)
        else -> modifier.monetPress(source)
    }
    val surface = when {
        !glass -> target
        dialog -> target.glassWindow(shape)
        else -> {
            val colors = MaterialTheme.colorScheme
            val tint = lerp(color, colors.primary, .05f)
            target.background(Brush.linearGradient(listOf(
                color.copy(alpha = .82f), color.copy(alpha = .66f), tint.copy(alpha = .78f),
            )), shape).border(1.dp, glassRim(color, colors.primary), shape)
        }
    }
    val fill = if (glass) Color.Transparent else color
    CompositionLocalProvider(LocalGlassBackdrop provides null) {
        if (onClick == null) Surface(surface, shape, fill, contentColor,
            tonalElevation = tonalElevation, border = if (glass) null else border, content = content)
        else Surface(onClick, surface, shape = shape, color = fill, contentColor = contentColor,
            tonalElevation = tonalElevation, border = if (glass) null else border,
            interactionSource = source, content = content)
    }
}
