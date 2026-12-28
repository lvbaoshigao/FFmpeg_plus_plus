package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsFocusedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.Backdrop
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberCombinedBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.highlight.Highlight
import com.kyant.backdrop.shadow.InnerShadow
import com.kyant.backdrop.shadow.Shadow
import kotlin.math.abs
import kotlin.math.roundToInt

// Coordinates are in visible tab units, starting at the centre of the first tab.
internal fun dockPosition(x: Float, width: Int, count: Int, rtl: Boolean): Float {
    if (width <= 0 || count <= 0 || !x.isFinite()) return -1f
    val physical = (x / width * count - .5f).coerceIn(0f, count - 1f)
    return if (rtl) count - 1f - physical else physical
}

@Stable
internal class DockMotion(
    private val centre: State<Float>,
    private val trailing: State<Float>,
    private val press: State<Float>,
    private val animated: Boolean,
) {
    val position get() = centre.value
    // The second, slower spring measures travel over a short interval. It loses
    // tension when the finger pauses, even if there is no new pointer event.
    val stretch get() = if (animated) (position - trailing.value).coerceIn(-1f, 1f) else 0f
    val pressure get() = if (animated) maxOf(press.value, abs(stretch) * .65f).coerceIn(0f, 1f) else 0f
    // Fast travel lengthens the capsule and flattens its top and bottom. As the
    // trailing spring settles, the raised lens returns to its rounder shape.
    val widthScale get() = 1f + pressure * .31f + abs(stretch) * .34f
    val heightScale get() = 1f + pressure * .40f - abs(stretch) * .21f
    fun pivot(lastIndex: Int, rtl: Boolean): Float {
        // Keep the wider lens inside the screen near the physical ends of the dock.
        val edge = (position - .5f).coerceIn(-.5f, 0f) +
            (position - lastIndex + .5f).coerceIn(0f, .5f)
        return .5f + (if (rtl) -edge else edge) * .48f
    }
    fun emphasis(index: Int) = (1f - abs(index - position)).coerceIn(0f, 1f)
    fun lift(index: Int) = pressure * emphasis(index)
}

@Composable
internal fun Modifier.dockSelectable(active: Boolean, click: () -> Unit): Modifier {
    val source = remember { MutableInteractionSource() }
    val focused by source.collectIsFocusedAsState()
    val outline = if (focused) Modifier.border(2.dp, MaterialTheme.colorScheme.primary, CircleShape) else Modifier
    return then(outline).selectable(active, source, indication = null, role = Role.Tab, onClick = click)
}

// Keep gesture handling on the stationary hit area. The lens and shell are free
// to move without changing the finger's coordinate system. Taps, keyboard and
// accessibility actions still go through each tab's selectable modifier.
@Composable
internal fun FloatingBottomDock(
    app: MobileApp, tabs: List<MobileDestination>, source: GlassSource?, labels: Boolean,
    modifier: Modifier, route: String, onSelect: (String) -> Unit, liquid: Boolean,
) {
    val monet = LocalStyle.current == Appearance.Material
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val reduced = LocalMotionDisabled.current
    val select by rememberUpdatedState(onSelect)
    val selected = tabs.indexOfFirst { it.route == route }
    var touch by remember { mutableStateOf<Float?>(null) }
    var dragging by remember { mutableStateOf(false) }
    val target = touch ?: selected.coerceAtLeast(0).toFloat()
    val centre = animateFloatAsState(target, when {
        reduced -> snap()
        dragging -> spring(dampingRatio = .88f, stiffness = 1450f, visibilityThreshold = .001f)
        else -> spring(dampingRatio = .73f, stiffness = 525f, visibilityThreshold = .001f)
    }, label = "dock centre")
    val trailing = animateFloatAsState(target, if (reduced || !liquid) snap() else
        spring(dampingRatio = .84f, stiffness = 245f, visibilityThreshold = .002f), label = "dock trailing edge")
    val press = animateFloatAsState(if (touch != null) 1f else 0f, if (reduced || !liquid) snap() else
        spring(dampingRatio = .73f, stiffness = 490f, visibilityThreshold = .001f), label = "dock pressure")
    val motion = remember(centre, trailing, press, reduced, liquid) {
        DockMotion(centre, trailing, press, liquid && !reduced)
    }
    val gesture = if (!monet && !liquid) Modifier else Modifier.pointerInput(tabs, route, rtl) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            val start = glassTabAt(down.position.x, size.width, tabs.size, rtl)
            if (start < 0) return@awaitEachGesture
            touch = start.toFloat()
            try {
                while (true) {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    val change = event.changes.singleOrNull { it.id == down.id } ?: break
                    if (change.isConsumed || event.changes.size != 1) break
                    if (!change.pressed) {
                        if (dragging) {
                            change.consume()
                            val index = glassTabAt(change.position.x, size.width, tabs.size, rtl)
                            if (index != selected) tabs.getOrNull(index)?.let { select(it.route) }
                        }
                        break
                    }
                    val delta = change.position - down.position
                    if (!dragging) {
                        if (abs(delta.y) > viewConfiguration.touchSlop && abs(delta.y) > abs(delta.x)) break
                        if (abs(delta.x) <= viewConfiguration.touchSlop) continue
                        dragging = true
                    }
                    change.consume()
                    touch = dockPosition(change.position.x, size.width, tabs.size, rtl)
                }
            } finally {
                dragging = false
                touch = null
            }
        }
    }
    val visible = selected >= 0 || touch != null
    val pad = if (labels) 12.dp else 8.dp
    Box(modifier.padding(horizontal = if (labels) 16.dp else 8.dp, vertical = pad)) {
        // The solid Monet indicator slides behind the tabs. Only the glass
        // lens records the shell and glyphs to refract them from above.
        val face = if (liquid && source?.capabilities?.liquidGlass == true && !reduced)
            rememberLayerBackdrop() else null
        val surface = when {
            monet -> Modifier.monetDockSurface()
            face != null -> Modifier.layerBackdrop(face)
            else -> Modifier
        }
        Box(Modifier.matchParentSize().then(surface)) {
            if (monet) {
                val colors = MaterialTheme.colorScheme
                // A custom seed can make the container nearly identical to the dock.
                // Keep its tonal hue, deepening the selection in that case.
                val selectedColor = if (app.settings.optBoolean("useMonetPair")) colors.secondaryContainer
                else if (abs(colors.primaryContainer.luminance() -
                        colors.surfaceContainerHigh.luminance()) < .075f)
                    lerp(colors.primaryContainer, colors.primary, .20f) else colors.primaryContainer
                if (visible) SlidingIndicator(tabs.size, motion, Modifier.background(selectedColor, CircleShape))
            } else {
                Spacer(Modifier.matchParentSize().graphicsLayer {
                    translationX = (if (rtl) -1 else 1) * motion.stretch * 4.dp.toPx()
                    scaleX = 1f + motion.pressure * 14.dp.toPx() / size.width.coerceAtLeast(1f)
                    scaleY = 1f + motion.pressure * .045f
                }.dockShell(source, liquid, motion, tabs.size, rtl))
            }
            Row(Modifier.fillMaxSize().padding(4.dp).then(gesture).selectableGroup(),
                verticalAlignment = Alignment.CenterVertically) {
                tabs.forEachIndexed { i, tab ->
                    TabButton(app, tab, labels, Modifier.weight(1f).fillMaxHeight(), route == tab.route,
                        onSelect, if (visible) motion else null, i)
                }
            }
        }
        if (visible && !monet) {
            val backdrop = if (face != null && source != null) rememberCombinedBackdrop(source.layer, face) else null
            SlidingIndicator(tabs.size, motion, Modifier.dockLens(backdrop, motion, tabs.lastIndex, rtl))
        }
    }
}

@Composable
private fun SlidingIndicator(count: Int, motion: DockMotion, modifier: Modifier) {
    BoxWithConstraints(Modifier.fillMaxSize().padding(4.dp)) {
        val cell = constraints.maxWidth.toFloat() / count
        Spacer(Modifier.fillMaxWidth(1f / count).fillMaxHeight()
            .offset { IntOffset((motion.position * cell).roundToInt(), 0) }.then(modifier))
    }
}

@Composable
private fun Modifier.monetDockSurface(): Modifier {
    val colors = MaterialTheme.colorScheme
    val shadow = if (LocalView.current.isHardwareAccelerated)
        Modifier.shadow(6.dp, CircleShape, clip = false)
    else Modifier.drawWithCache {
        // A software canvas does not paint elevation. Feather the contact
        // shadow outside the opaque pill without adding a visible border.
        val corner = CornerRadius(size.height * .5f)
        val offset = Offset(0f, 2.dp.toPx())
        val strength = if (colors.surface.luminance() < .5f) .016f else .008f
        val strokes = List(7) { Stroke((it + 1).dp.toPx() * 2f) }
        onDrawBehind {
            strokes.forEachIndexed { i, stroke ->
                drawRoundRect(Color.Black, offset, size, corner,
                    alpha = (strokes.size - i) * strength, style = stroke)
            }
        }
    }
    return then(shadow).clip(CircleShape).background(colors.surfaceContainerHigh)
}

@Composable
private fun Modifier.dockShell(
    source: GlassSource?, liquid: Boolean, motion: DockMotion, count: Int, rtl: Boolean,
): Modifier {
    val colors = MaterialTheme.colorScheme
    val settings = LocalMobile.current.settings
    val light = LocalGlassLighting.current
    val dark = colors.surface.luminance() < .5f
    val base = if (source == null) Modifier.glassFallback(colors, CircleShape, liquid) else {
        val effect = glassEffect(if (liquid) "liquidGlass" else "frosted", source.capabilities)
        val clarity = settings.glassValue("glassClarity", .45f, 1f)
        val blur = settings.glassValue("glassBlur", 16f, 48f)
        // Suppress legible text from scrolling rows when the user sets blur to zero.
        val opacity = if (blur < 4f) .90f else if (liquid) .52f - .35f * clarity else .84f - .16f * clarity
        Modifier.sampleGlass(source, effect, CircleShape, colors.surface.copy(alpha = opacity), blur.dp, 24.dp)
    }
    return floatingGlassEdge(source != null).then(base).drawWithCache {
        val corner = CornerRadius(size.minDimension / 2f)
        val radius = size.height.coerceAtLeast(1f) * 1.35f
        val strength = light.highlight * if (dark) .16f else .43f
        onDrawBehind {
            if (motion.pressure > 0f && strength > 0f) {
                val p = (motion.position + .5f) / count
                val centre = Offset(size.width * if (rtl) 1f - p else p, size.height * .34f)
                val glow = Brush.radialGradient(listOf(Color.White, Color.Transparent), centre, radius)
                drawRoundRect(glow, cornerRadius = corner, alpha = strength * motion.pressure)
            }
        }
    }
}

@Composable
private fun Modifier.dockLens(backdrop: Backdrop?, motion: DockMotion, lastIndex: Int, rtl: Boolean): Modifier {
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < .5f
    val light = LocalGlassLighting.current
    val scale: GraphicsLayerScope.() -> Unit = {
        transformOrigin = TransformOrigin(motion.pivot(lastIndex, rtl), .5f)
        scaleX = motion.widthScale
        scaleY = motion.heightScale
    }
    val optical = if (backdrop == null) graphicsLayer(scale).drawWithCache {
        val corner = CornerRadius(size.minDimension / 2f)
        val edge = if (dark) Color.Black else colors.onSurface
        val strokes = List(4) { Stroke((it + 1).dp.toPx() * 2f) }
        onDrawBehind {
            if (motion.pressure > 0f) strokes.forEachIndexed { i, stroke ->
                drawRoundRect(edge, Offset(0f, 1.dp.toPx()), size, corner,
                    alpha = motion.pressure * (4 - i) * .008f, style = stroke)
            }
        }
    } else drawBackdrop(
        backdrop = backdrop, shape = { CircleShape }, layerBlock = scale,
        effects = {
            val p = motion.pressure
            if (p > .001f && size.isSpecified && size.minDimension > 0f) {
                lens(10.dp.toPx() * p, 14.dp.toPx() * p, chromaticAberration = true)
            }
        },
        highlight = { Highlight(alpha = (motion.pressure * light.highlight * light.edge).coerceAtMost(1f)) },
        shadow = { Shadow(radius = 12.dp, alpha = motion.pressure) },
        innerShadow = { InnerShadow(radius = 6.dp, alpha = .56f * motion.pressure) },
    )
    val shade = if (dark) Color.White else colors.onSurface
    val glint = (light.highlight * light.edge).coerceAtMost(1f)
    return optical.drawWithCache {
        val corner = CornerRadius(size.minDimension / 2f)
        val line = .9.dp.toPx()
        val bounds = Size(size.width - line, size.height - line)
        val stroke = Stroke(width = line)
        val rim = Brush.linearGradient(0f to Color.White, .32f to Color.White.copy(alpha = .25f),
            .65f to colors.primary.copy(alpha = .24f), 1f to Color.White)
        // Software rendering cannot bend the content beyond the dock. Shade only
        // the curved ends of the lens and keep the centre clear over the labels.
        val reflected = if (backdrop == null) {
            val tint = if (dark) Color.Black else colors.primary
            val band = tint.copy(alpha = if (dark) .42f else .13f)
            Brush.verticalGradient(0f to Color.White.copy(alpha = .42f), .035f to band,
                .12f to band, .18f to Color.Transparent, .82f to Color.Transparent,
                .90f to band, .97f to band, 1f to Color.White.copy(alpha = .38f))
        } else Brush.verticalGradient(0f to Color.White.copy(alpha = .20f),
            .14f to Color.Transparent, .81f to Color.Transparent, 1f to colors.primary.copy(alpha = .16f))
        onDrawBehind {
            val p = motion.pressure
            drawRoundRect(shade, cornerRadius = corner, alpha = (if (dark) .105f else .08f) * (1f - .76f * p))
            if (bounds.minDimension > 0f && p > 0f) {
                drawRoundRect(reflected, cornerRadius = corner, alpha = p * glint)
                drawRoundRect(rim, Offset(line / 2, line / 2), bounds, corner, alpha = p * glint * .78f, style = stroke)
            }
        }
    }
}
