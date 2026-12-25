package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp

internal val LocalHeaderAction = staticCompositionLocalOf { false }

// Only observe the pointer. Click, cancellation, keyboard and accessibility remain
// owned by the Material control. Reading position in draw avoids recomposing rows.
@Composable
internal fun Modifier.glassPress(
    source: MutableInteractionSource,
    enabled: Boolean = true,
    shape: Shape = CircleShape,
): Modifier {
    if (!enabled || LocalStyle.current != Appearance.Glass || LocalMotionDisabled.current) return this
    val pressed by source.collectIsPressedAsState()
    var touching by remember { mutableStateOf(false) }
    val lift by animateFloatAsState(if (pressed || touching) 1f else 0f,
        spring(dampingRatio = .67f, stiffness = 550f), label = "glass press")
    val strength = LocalGlassLighting.current.highlight
    var origin by remember { mutableStateOf(Offset.Zero) }
    var point by remember { mutableStateOf(Offset.Zero) }
    return pointerInput(source) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Final)
            origin = down.position
            point = origin
            // Scrollable parents may delay the native press event until touch slop.
            touching = true
            try {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Final).changes.firstOrNull { it.id == down.id } ?: break
                    if (!change.pressed || change.isConsumed) break
                    point = change.position
                }
            } finally {
                touching = false
            }
        }
    }.graphicsLayer {
        val progress = lift
        val drag = point - origin
        val limit = 3.dp.toPx()
        translationX = (drag.x * .055f).coerceIn(-limit, limit) * progress
        translationY = (drag.y * .055f).coerceIn(-limit, limit) * progress
        scaleX = 1f + progress * (limit / size.width.coerceAtLeast(1f)).coerceAtMost(.06f)
        scaleY = 1f + progress * (limit / size.height.coerceAtLeast(1f)).coerceAtMost(.07f)
    }.drawWithCache {
        val outline = shape.createOutline(size, layoutDirection, this)
        onDrawWithContent {
            drawContent()
            if (lift > 0f && strength > 0f && size.minDimension > 0f) {
                val reflection = Brush.radialGradient(
                    listOf(Color.White.copy(alpha = .21f * strength * lift.coerceAtMost(1f)), Color.Transparent),
                    center = point, radius = size.minDimension * 1.4f,
                )
                drawOutline(outline, reflection)
            }
        }
    }
}

@Composable
internal fun Modifier.settingAction(onClick: () -> Unit): Modifier {
    if (LocalStyle.current != Appearance.Glass) return clickable(role = Role.Button, onClick = onClick)
    val source = remember { MutableInteractionSource() }
    return glassPress(source, shape = MaterialTheme.shapes.small)
        .clickable(source, androidx.compose.foundation.LocalIndication.current, role = Role.Button, onClick = onClick)
}

@Composable
internal fun Modifier.glassButtonFace(tint: Color, enabled: Boolean, primary: Boolean = false): Modifier {
    val colors = MaterialTheme.colorScheme
    if (!enabled) return background(colors.onSurface.copy(alpha = .08f), CircleShape)
    val light = LocalGlassLighting.current
    val source = currentGlassSource()
    val frosted = LocalMobile.current.settings.optString("themePreset") == "frosted"
    val base = if (source == null) background(tint, CircleShape) else {
        val effect = glassEffect(if (frosted) "frosted" else "liquidGlass", source.capabilities)
        sampleGlass(source, effect, CircleShape, tint, if (frosted) 12.dp else 5.dp, 9.dp)
    }
    val shine = .13f * light.highlight
    val glaze = Brush.verticalGradient(
        0f to Color.White.copy(alpha = shine * (1f - light.position)),
        .52f to Color.Transparent,
        1f to lerp(colors.primary.copy(alpha = if (primary) .15f else .06f), Color.White.copy(alpha = shine), light.position),
    )
    return base.background(glaze, CircleShape).border(1.dp, glassRim(colors.surface, colors.primary), CircleShape)
}

@Composable
internal fun LiquidPrimaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    if (LocalStyle.current != Appearance.Glass) {
        Button(onClick, modifier, enabled, content = content)
        return
    }
    val source = remember { MutableInteractionSource() }
    val colors = MaterialTheme.colorScheme
    Button(onClick, modifier.heightIn(min = 48.dp).glassPress(source, enabled)
        .glassButtonFace(colors.primary.copy(alpha = .95f), enabled, primary = true), enabled,
        shape = CircleShape, interactionSource = source,
        colors = ButtonDefaults.buttonColors(containerColor = Color.Transparent, contentColor = colors.onPrimary,
            disabledContainerColor = Color.Transparent), content = content)
}

@Composable
internal fun LiquidIconButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    filled: Boolean = false,
    tonal: Boolean = false,
    content: @Composable () -> Unit,
) {
    if (LocalStyle.current != Appearance.Glass) {
        when {
            filled -> FilledIconButton(onClick, modifier, enabled, content = content)
            tonal -> FilledTonalIconButton(onClick, modifier, enabled, content = content)
            else -> IconButton(onClick, modifier, enabled, content = content)
        }
        return
    }
    val source = remember { MutableInteractionSource() }
    val colors = MaterialTheme.colorScheme
    val tint = when {
        filled -> colors.primary.copy(alpha = .96f)
        tonal -> colors.surface.copy(alpha = .89f)
        else -> colors.surface.copy(alpha = .57f)
    }
    // Give header actions a 40dp face inside the standard 48dp hit area. Avoid a
    // second background on inline icons inside text fields or dense toolbars.
    IconButton(onClick, modifier.glassPress(source, enabled), enabled, interactionSource = source) {
        if (filled || tonal || LocalHeaderAction.current) {
            val ink = if (!enabled) LocalContentColor.current else if (filled) colors.onPrimary else colors.onSurface
            Box(Modifier.size(40.dp).glassButtonFace(tint, enabled, filled), contentAlignment = Alignment.Center) {
                CompositionLocalProvider(LocalContentColor provides ink, content = content)
            }
        } else content()
    }
}
