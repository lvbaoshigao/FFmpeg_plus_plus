package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp

internal val LocalHeaderAction = staticCompositionLocalOf { false }

// Only observe the pointer. Click, cancellation, keyboard and accessibility remain
// owned by the clickable control. Reading position in draw avoids recomposing rows.
@Composable
internal fun Modifier.glassPress(
    source: MutableInteractionSource,
    enabled: Boolean = true,
    shape: Shape = CircleShape,
    squeeze: Boolean = false,
): Modifier {
    if (!enabled || LocalStyle.current != Appearance.Glass || LocalMotionDisabled.current) return this
    val pressed by source.collectIsPressedAsState()
    var touching by remember { mutableStateOf(false) }
    val lift by animateFloatAsState(if (pressed || touching) 1f else 0f,
        spring(dampingRatio = .67f, stiffness = 550f), label = "glass press")
    val strength = LocalGlassLighting.current.highlight
    // Backdrop-aware surfaces own their transform so the wallpaper can be
    // counter-transformed. Keep generic sampled buttons stationary here.
    val sampled = currentGlassSource() != null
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
        if (sampled) return@graphicsLayer
        val progress = lift
        val drag = point - origin
        val limit = 3.dp.toPx()
        translationX = (drag.x * .055f).coerceIn(-limit, limit) * progress
        translationY = (drag.y * .055f).coerceIn(-limit, limit) * progress
        val spread = if (squeeze) 8.dp.toPx() else limit
        val rise = if (squeeze) -limit else limit
        scaleX = 1f + progress * (spread / size.width.coerceAtLeast(1f)).coerceAtMost(.06f)
        scaleY = 1f + progress * (rise / size.height.coerceAtLeast(1f)).coerceIn(-.07f, .07f)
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
    if (LocalStyle.current != Appearance.Glass) return rowAction(onClick).padding(horizontal = 6.dp)
    val source = remember { MutableInteractionSource() }
    return glassPress(source, shape = MaterialTheme.shapes.small)
        .clip(MaterialTheme.shapes.small)
        .clickable(source, androidx.compose.foundation.LocalIndication.current, role = Role.Button, onClick = onClick)
}

@Composable
internal fun Modifier.glassButtonFace(
    tint: Color, enabled: Boolean, primary: Boolean = false, outlined: Boolean = false,
): Modifier {
    val colors = MaterialTheme.colorScheme
    if (!enabled) return background(colors.onSurface.copy(alpha = .08f), CircleShape)
    val light = LocalGlassLighting.current
    val source = currentGlassSource()
    val frosted = LocalMobile.current.settings.optString("themePreset") == "frosted"
    val base = if (source == null) background(tint, CircleShape) else {
        val effect = glassEffect(if (frosted) "frosted" else "liquidGlass", source.capabilities)
        sampleGlass(source, effect, CircleShape, tint, if (frosted) 12.dp else 5.dp, 9.dp)
    }
    val shine = .14f * light.highlight
    val glaze = Brush.verticalGradient(
        0f to Color.White.copy(alpha = shine * (1f - light.position)),
        .28f to Color.Transparent,
        .72f to Color.Transparent,
        1f to lerp(colors.primary.copy(alpha = if (primary) .12f else .045f), Color.White.copy(alpha = shine), light.position),
    )
    val rim = if (outlined) Brush.linearGradient(listOf(
        colors.primary.copy(alpha = (.13f + .11f * light.position) * light.edge),
        colors.primary.copy(alpha = (.24f - .11f * light.position) * light.edge),
    )) else glassRim(colors.surface, colors.primary)
    return base.background(glaze, CircleShape).border(.75.dp, rim, CircleShape)
}

internal enum class ActionTone { Primary, Tonal, Outlined }

// Keep the hit area fixed while the glass stretches. Let wrapped labels and
// larger font scales expand the face without shrinking or clipping the text.
@Composable
internal fun GlassTextButton(
    onClick: () -> Unit,
    modifier: Modifier,
    enabled: Boolean,
    tone: ActionTone,
    content: @Composable RowScope.() -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val colors = MaterialTheme.colorScheme
    val primary = tone == ActionTone.Primary
    val tint = when (tone) {
        ActionTone.Primary -> colors.primary.copy(alpha = .94f)
        ActionTone.Tonal -> colors.primaryContainer.copy(alpha = .67f)
        ActionTone.Outlined -> colors.surface.copy(alpha = .44f)
    }
    val ink = when {
        !enabled -> colors.onSurface.copy(alpha = .48f)
        primary -> colors.onPrimary
        tone == ActionTone.Outlined -> colors.primary
        else -> colors.onPrimaryContainer
    }
    CompositionLocalProvider(LocalContentColor provides ink,
        LocalTextStyle provides MaterialTheme.typography.labelLarge.copy(fontSize = 12.sp, lineHeight = 14.sp)) {
        Row(
            modifier.sizeIn(minWidth = 24.dp, minHeight = 24.dp)
                .clickable(source, indication = null, enabled = enabled, role = Role.Button, onClick = onClick)
                .wrapContentHeight().heightIn(min = if (primary) 26.dp else 24.dp)
                .glassPress(source, enabled, squeeze = true)
                .glassButtonFace(tint, enabled, primary, outlined = tone == ActionTone.Outlined)
                .clip(CircleShape).indication(source, ripple())
                .padding(horizontal = if (primary) 8.dp else 6.dp, vertical = 3.dp),
            horizontalArrangement = Arrangement.spacedBy(if (primary) 0.dp else 3.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically,
            content = content,
        )
    }
}

@Composable
internal fun LiquidPrimaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    if (LocalStyle.current == Appearance.Glass) GlassTextButton(onClick, modifier, enabled, ActionTone.Primary, content)
    else {
        val source = remember { MutableInteractionSource() }
        CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
            Button(onClick, modifier.defaultMinSize(minWidth = 28.dp, minHeight = 26.dp).monetPress(source, enabled), enabled,
                interactionSource = source, contentPadding = PaddingValues(horizontal = 8.dp, vertical = 3.dp)) {
                ProvideTextStyle(MaterialTheme.typography.labelLarge.copy(fontSize = 12.sp, lineHeight = 14.sp)) { content() }
            }
        }
    }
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
    val source = remember { MutableInteractionSource() }
    val target = modifier.size(28.dp)
    val compactIcon: @Composable () -> Unit = { Box(Modifier.size(14.dp), contentAlignment = Alignment.Center) { content() } }
    if (LocalStyle.current != Appearance.Glass) {
        val face = target.monetPress(source, enabled)
        CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
            when {
                filled -> FilledIconButton(onClick, face, enabled, interactionSource = source, content = compactIcon)
                tonal -> FilledTonalIconButton(onClick, face, enabled, interactionSource = source, content = compactIcon)
                else -> IconButton(onClick, face, enabled, interactionSource = source, content = compactIcon)
            }
        }
        return
    }
    val colors = MaterialTheme.colorScheme
    val tint = when {
        filled -> colors.primary.copy(alpha = .96f)
        tonal -> colors.surface.copy(alpha = .89f)
        else -> colors.surface.copy(alpha = .57f)
    }
    val grouped = LocalHeaderAction.current
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        IconButton(onClick, target.glassPress(source, enabled && !grouped), enabled, interactionSource = source) {
            when {
                grouped -> {
                    val ink = if (enabled && filled) colors.primary else LocalContentColor.current
                    CompositionLocalProvider(LocalContentColor provides ink) {
                        compactIcon()
                    }
                }
                filled || tonal -> {
                    val ink = if (!enabled) LocalContentColor.current else if (filled) colors.onPrimary else colors.onSurface
                    Box(Modifier.fillMaxSize().glassButtonFace(tint, enabled, filled), contentAlignment = Alignment.Center) {
                        CompositionLocalProvider(LocalContentColor provides ink, content = compactIcon)
                    }
                }
                else -> compactIcon()
            }
        }
    }
}
