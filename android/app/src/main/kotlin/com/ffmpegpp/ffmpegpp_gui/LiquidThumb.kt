package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.layerBackdrop

// Record only the sibling track, and only while the thumb is lifted. Nested
// controls never need to read a parent card, dialog or window backdrop.
@Composable
internal fun rememberTrackSource(active: Boolean): GlassSource? {
    if (!active || LocalMotionDisabled.current || LocalMobile.current.settings.optString("themePreset") == "frosted") return null
    val capabilities = backdropCapabilities(Build.VERSION.SDK_INT, LocalView.current.isHardwareAccelerated)
    return if (capabilities.liquidGlass) rememberWorkspaceSource(capabilities) else null
}

@Composable
internal fun LiquidThumb(
    track: GlassSource?,
    held: Boolean,
    enabled: Boolean,
    modifier: Modifier,
    stretch: () -> Float = { 0f },
) {
    val colors = MaterialTheme.colorScheme
    val reduced = LocalMotionDisabled.current
    val pressure = animateFloatAsState(if (held && !reduced) 1f else 0f,
        if (reduced) snap() else spring(.62f, 450f), label = "thumb lift")
    val light = LocalGlassLighting.current
    val transform: GraphicsLayerScope.() -> Unit = {
        val deform = if (reduced) 0f else stretch()
        val lift = pressure.value
        scaleX = 1f + .24f * lift + .14f * deform
        scaleY = 1f + .30f * lift - .05f * deform
    }
    val glass = if (track != null) Modifier.sampleGlass(track, GlassEffect.Liquid, CircleShape,
        Color.White.copy(alpha = .28f), 1.dp, 4.dp, transform) else Modifier.graphicsLayer(transform)
    val white = if (enabled) Color.White else colors.surfaceVariant
    val base = lerp(white, colors.primary, .08f)
    Box(modifier.then(glass).shadow(2.dp, CircleShape, clip = false)
        .drawWithCache {
            val outline = CircleShape.createOutline(size, layoutDirection, this)
            onDrawBehind {
                val transparency = pressure.value.coerceIn(0f, 1f)
                drawOutline(outline, Brush.verticalGradient(listOf(
                    white.copy(alpha = .98f - .28f * transparency),
                    white.copy(alpha = .96f - .68f * transparency),
                    base.copy(alpha = .93f - .40f * transparency),
                )))
            }
        }
        .border(1.dp, Brush.verticalGradient(listOf(
            Color.White.copy(alpha = (.6f * light.edge).coerceAtMost(1f)),
            colors.onSurface.copy(alpha = .12f * light.edge),
        )), CircleShape))
}

@Composable
internal fun LiquidSwitch(
    checked: Boolean,
    onChange: (Boolean) -> Unit,
    source: MutableInteractionSource,
    enabled: Boolean = true,
) {
    val colors = MaterialTheme.colorScheme
    val reduced = LocalMotionDisabled.current
    val pressed by source.collectIsPressedAsState()
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val change by rememberUpdatedState(onChange)
    var dragged by remember(checked, enabled, rtl) { mutableStateOf<Float?>(null) }
    val held = pressed || dragged != null
    val track = rememberTrackSource(held)
    val amount by animateFloatAsState(dragged ?: if (checked) 1f else 0f,
        if (reduced || dragged != null) snap() else spring(.72f, 550f, .001f), label = "switch travel")
    val drag = if (!enabled) Modifier else Modifier.pointerInput(checked, rtl) {
        detectHorizontalDragGestures(
            onDragEnd = {
                val selected = dragged?.let { it >= .5f }
                dragged = null
                if (selected != null && selected != checked) change(selected)
            },
            onDragCancel = { dragged = null },
        ) { pointer, _ ->
            // The center of the thumb travels from 19dp to 39dp on a 58dp track.
            val x = if (rtl) size.width - pointer.position.x else pointer.position.x
            dragged = ((x - 19.dp.toPx()) / 20.dp.toPx()).coerceIn(0f, 1f)
        }
    }
    Box(Modifier.size(58.dp, 28.dp).then(drag), contentAlignment = Alignment.CenterStart) {
        Spacer(Modifier.matchParentSize().then(if (track != null) Modifier.layerBackdrop(track.layer) else Modifier)
            .drawWithCache {
                val outline = CircleShape.createOutline(size, layoutDirection, this)
                onDrawBehind {
                    drawOutline(outline, lerp(colors.onSurface.copy(alpha = .21f), colors.primary, amount.coerceIn(0f, 1f)))
                }
            }.border(1.dp, glassRim(colors.surface, colors.primary), CircleShape))
        LiquidThumb(track, held, enabled,
            Modifier.offset { IntOffset((2.dp + 20.dp * amount).roundToPx(), 0) }.size(34.dp, 24.dp),
            stretch = {
                val fraction = amount.coerceIn(0f, 1f)
                4f * fraction * (1f - fraction)
            })
    }
}

@Composable
internal fun AppSwitch(
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    if (LocalStyle.current != Appearance.Glass) {
        Switch(checked, onCheckedChange, modifier, enabled = enabled)
        return
    }
    val source = remember { MutableInteractionSource() }
    Box(modifier.heightIn(min = 48.dp).graphicsLayer { alpha = if (enabled) 1f else .45f }
        .rowToggleable(checked, enabled, Role.Switch, source, shape = CircleShape, onChange = onCheckedChange),
        contentAlignment = Alignment.Center) {
        LiquidSwitch(checked, onCheckedChange, source, enabled)
    }
}
