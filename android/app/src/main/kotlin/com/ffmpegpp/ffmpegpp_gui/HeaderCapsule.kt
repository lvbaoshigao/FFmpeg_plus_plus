package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.dp

// Measure the native actions first. A single, slightly inset lens sits behind
// the entire row. Its movement never changes hit boxes or popup anchors.
@Composable
internal fun HeaderCapsule(
    modifier: Modifier = Modifier,
    overMedia: Boolean = false,
    actions: @Composable RowScope.() -> Unit,
) {
    if (LocalStyle.current != Appearance.Glass) {
        Row(modifier, verticalAlignment = Alignment.CenterVertically, content = actions)
        return
    }
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < .5f
    val prefs = LocalMobile.current.settings
    val liquid = prefs.optString("themePreset") != "frosted"
    val source = currentGlassSource()
    val clarity = prefs.glassValue("glassClarity", .45f, 1f)
    val opacity = when {
        !liquid -> .80f
        overMedia -> if (dark) .74f else .70f
        else -> (if (dark) .56f else .47f) - .28f * clarity
    }
    val tint = colors.surface.copy(alpha = opacity)
    val light = LocalGlassLighting.current
    val motion = liquid && !LocalMotionDisabled.current
    var contact by remember(motion) { mutableStateOf(false) }
    var point by remember { mutableStateOf(Offset.Zero) }
    val pressure by animateFloatAsState(if (contact) 1f else 0f, spring(.68f, 545f), label = "toolbar press")
    val transform: GraphicsLayerScope.() -> Unit = {
        val p = pressure
        val lateral = (point.x / size.width.coerceAtLeast(1f) - .5f).coerceIn(-.5f, .5f)
        translationX = lateral * 2.5.dp.toPx() * p
        scaleX = if (kotlin.math.abs(size.width - size.height) < 1f) 1f + .075f * p
            else 1f + p * (3.dp.toPx() / size.width.coerceAtLeast(1f)).coerceAtMost(.09f)
        scaleY = 1f + .075f * p
    }
    val shell = if (source == null) Modifier.graphicsLayer(transform).glassFallback(colors, CircleShape, liquid) else {
        val effect = glassEffect(if (liquid) "liquidGlass" else "frosted", source.capabilities)
        Modifier.sampleGlass(source, effect, CircleShape, tint, if (liquid) 4.dp else 14.dp, 4.dp, transform)
    }
    // Observe, never consume. In particular sliding from Pause to Stop must
    // never trigger the second action on release.
    val observe = if (!motion) Modifier else Modifier.pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            point = down.position
            contact = true
            try {
                while (true) {
                    val change = awaitPointerEvent(PointerEventPass.Initial).changes.singleOrNull() ?: break
                    if (change.id != down.id || !change.pressed) break
                    point = change.position
                }
            } finally {
                contact = false
            }
        }
    }
    Box(modifier.then(observe)) {
        Spacer(Modifier.matchParentSize().padding(2.dp).then(shell).floatingGlassEdge(source != null).drawWithCache {
            val radius = size.height.coerceAtLeast(1f)
            val corner = CornerRadius(size.minDimension / 2f)
            onDrawBehind {
                val p = pressure.coerceIn(0f, 1f)
                if (p > 0f && light.highlight > 0f) {
                    val spot = point - Offset(2.dp.toPx(), 2.dp.toPx())
                    val reflection = Brush.radialGradient(listOf(Color.White, Color.Transparent), spot, radius)
                    drawRoundRect(reflection, cornerRadius = corner,
                        alpha = (if (dark) .08f else .14f) * p * light.highlight)
                }
            }
        })
        CompositionLocalProvider(LocalHeaderAction provides true, LocalContentColor provides colors.onSurface) {
            Row(verticalAlignment = Alignment.CenterVertically, content = actions)
        }
    }
}
