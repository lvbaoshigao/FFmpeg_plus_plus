package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.layout.layout
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.*
import kotlin.math.roundToInt

// The panel is a sibling of the recorded workspace. A platform Popup would
// create a second window, where the page's render layer cannot be sampled.
internal class FloatingMenuHost(val view: android.view.View) {
    var menu by mutableStateOf<FloatingMenu?>(null)
}
internal val LocalFloatingMenuHost = staticCompositionLocalOf<FloatingMenuHost?> { null }
private val LocalMenu = staticCompositionLocalOf<FloatingMenu?> { null }

internal class FloatingMenu(
    val title: State<String>,
    val dismiss: State<() -> Unit>,
    val content: State<@Composable ColumnScope.() -> Unit>,
) {
    var anchor by mutableStateOf(Rect.Zero)
    var open by mutableStateOf(false)
    var pointer by mutableStateOf<Offset?>(null)
    val targets = mutableMapOf<Any, () -> Boolean>()

    fun finishDrag(cancelled: Boolean) {
        if (pointer == null) return
        if (cancelled || targets.values.none { it() }) dismiss.value()
        pointer = null
    }
}

/** Use one continuous surface for header overflows. Row menus and forms keep
 * platform popup positioning, including when hosted inside a dialog. */
@Composable
internal fun OverflowMenu(
    title: String, expanded: Boolean, expand: () -> Unit, dismiss: () -> Unit,
    enabled: Boolean = true, content: @Composable ColumnScope.() -> Unit,
) {
    val host = LocalFloatingMenuHost.current
    if (host == null || host.view !== LocalView.current || !LocalHeaderAction.current || LocalStyle.current != Appearance.Glass) {
        Box {
            LiquidIconButton(expand, enabled = enabled) { Icon(Icons.Rounded.MoreVert, title) }
            GlassDropdownMenu(expanded, dismiss, content = content)
        }
        return
    }
    val heading = rememberUpdatedState(title)
    val close = rememberUpdatedState(dismiss)
    val body = rememberUpdatedState(content)
    val show by rememberUpdatedState(expand)
    val menu = remember(host) { FloatingMenu(heading, close, body) }
    DisposableEffect(menu) {
        onDispose { if (host.menu === menu) host.menu = null }
    }
    SideEffect {
        menu.open = expanded
        if (expanded) host.menu = menu
    }
    val drag = if (!enabled) Modifier else Modifier.pointerInput(menu) {
        detectDragGestures(
            onDragStart = { show() },
            onDragEnd = { menu.finishDrag(false) },
            onDragCancel = { menu.finishDrag(true) },
        ) { change, _ ->
            menu.pointer = menu.anchor.topLeft + change.position
        }
    }
    Box(Modifier.onGloballyPositioned { menu.anchor = it.boundsInRoot() }.then(drag)) {
        LiquidIconButton(expand, enabled = enabled) { Icon(Icons.Rounded.MoreVert, title) }
    }
}

@Composable
internal fun OverflowItem(
    text: @Composable () -> Unit, onClick: () -> Unit,
    leadingIcon: (@Composable () -> Unit)? = null, trailingIcon: (@Composable () -> Unit)? = null,
    enabled: Boolean = true, sectionOpen: Boolean? = null,
) {
    val menu = LocalMenu.current
    if (menu == null) {
        AppMenuItem(text, onClick, leadingIcon = leadingIcon, trailingIcon = trailingIcon, enabled = enabled)
        return
    }
    val click by rememberUpdatedState(onClick)
    var bounds by remember { mutableStateOf(Rect.Zero) }
    val active = menu.open && enabled
    val hovered = active && menu.pointer?.let { bounds.contains(it) } == true
    DisposableEffect(menu, active) {
        val id = Any()
        if (active) menu.targets[id] = {
            val hit = menu.open && menu.pointer?.let { bounds.contains(it) } == true
            if (hit) click()
            hit
        }
        onDispose { menu.targets.remove(id) }
    }
    val highlight = MaterialTheme.colorScheme.onSurface.copy(alpha = .105f)
    val state = if (sectionOpen == null) Modifier else Modifier.semantics {
        if (sectionOpen) collapse { if (menu.open) click(); menu.open }
        else expand { if (menu.open) click(); menu.open }
    }
    DropdownMenuItem(text, { if (menu.open) click() },
        state.onGloballyPositioned { bounds = it.boundsInRoot() }.clip(RoundedCornerShape(15.dp))
            .background(if (hovered) highlight else Color.Transparent),
        leadingIcon = leadingIcon, trailingIcon = trailingIcon, enabled = enabled,
        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp))
}

@Composable
internal fun ColumnScope.OverflowSection(
    title: String, icon: @Composable () -> Unit, items: @Composable ColumnScope.() -> Unit,
) {
    val menu = LocalMenu.current
    if (menu == null) {
        items()
        return
    }
    var expanded by remember(title) { mutableStateOf(false) }
    val duration = if (LocalMotionDisabled.current) 0 else 200
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val angle by animateFloatAsState(if (expanded) 90f else 0f, tween(duration), label = "section arrow")
    BackHandler(enabled = menu.open && expanded) { expanded = false }
    OverflowItem({ Text(title) }, { expanded = !expanded }, sectionOpen = expanded, leadingIcon = icon, trailingIcon = {
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(20.dp).graphicsLayer {
            rotationZ = if (rtl) -angle else angle
        })
    })
    AnimatedVisibility(expanded, enter = expandVertically(tween(duration), Alignment.Top) + fadeIn(tween(duration)),
        exit = shrinkVertically(tween(duration), Alignment.Top) + fadeOut(tween(duration))) {
        Column(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.onSurface.copy(.055f),
            RoundedCornerShape(18.dp)).padding(horizontal = 4.dp), content = items)
    }
}

// Stretch the top of the drop towards the originating button. The narrow
// shoulder merges into a normal rounded rect as the panel settles.
private fun dropShape(t: Float, origin: Float, radius: Float): Shape = GenericShape { s, _ ->
    val w = s.width
    val h = s.height
    val peak = (origin * w).coerceIn(.21f * w, .79f * w)
    val stretch = (1f - t / .72f).coerceIn(0f, 1f)
    val neck = minOf(w * .38f, h * .29f) * stretch
    val r = minOf(radius + (w * .5f - radius) * stretch, w * .5f, (h - neck) * .5f)
    val tip = w * .115f * stretch
    moveTo(0f, neck + r)
    cubicTo(0f, neck + .45f * r, .35f * r, neck, minOf(r, peak - tip), neck)
    cubicTo(peak - .68f * tip, neck, peak - tip, 0f, peak, 0f)
    cubicTo(peak + tip, 0f, peak + .68f * tip, neck, maxOf(w - r, peak + tip), neck)
    cubicTo(w - .35f * r, neck, w, neck + .45f * r, w, neck + r)
    lineTo(w, h - r)
    cubicTo(w, h - .45f * r, w - .45f * r, h, w - r, h)
    lineTo(r, h)
    cubicTo(.45f * r, h, 0f, h - .45f * r, 0f, h - r)
    close()
}

@Composable
internal fun FloatingMenuLayer(source: GlassSource?) {
    val host = LocalFloatingMenuHost.current ?: return
    val menu = host.menu ?: return
    key(menu) {
        val motionOff = LocalMotionDisabled.current
        val phase = remember { Animatable(if (motionOff) 1f else 0f) }
        val open = menu.open
        val focus = remember { FocusRequester() }
        LaunchedEffect(open, motionOff) {
            if (open) focus.requestFocus()
            val target = if (open) 1f else 0f
            if (motionOff) phase.snapTo(target)
            else phase.animateTo(target, tween(if (open) 320 else 235, easing = LinearEasing))
            if (!menu.open && host.menu === menu) host.menu = null
        }
        BackHandler(enabled = open) { menu.dismiss.value() }
        val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
        val colors = MaterialTheme.colorScheme
        val prefs = LocalMobile.current.settings
        val frosted = prefs.optString("themePreset") == "frosted"
        val light = LocalGlassLighting.current
        val safe = WindowInsets.safeDrawing.asPaddingValues()
        val anchor = menu.anchor
        var panel by remember { mutableStateOf(Rect.Zero) }
        val corner = remember { RoundedCornerShape(24.dp) }
        val cornerPx = with(LocalDensity.current) { 24.dp.toPx() }
        val rim = glassRim(colors.surface, colors.primary)
        fun animatedShape(t: Float): Shape {
            val x = if (panel.width < 1f) .5f else ((anchor.center.x - panel.left) / panel.width).coerceIn(0f, 1f)
            return if (t >= .72f) corner else dropShape(t, x, cornerPx)
        }
        Box(Modifier.fillMaxSize().pointerInput(menu) {
            detectTapGestures { if (menu.open && !panel.contains(it)) menu.dismiss.value() }
        }.onPreviewKeyEvent {
            when {
                it.key == Key.Escape -> {
                    if (it.type == KeyEventType.KeyUp && menu.open) menu.dismiss.value()
                    true
                }
                // Keep activity shortcuts from firing through a modal menu.
                it.isCtrlPressed || it.isAltPressed || it.isMetaPressed -> true
                else -> false
            }
        }.focusRequester(focus).focusable().padding(safe).padding(8.dp)) {
            val transform: GraphicsLayerScope.() -> Unit = {
                // Keep the menu body and its measured rows out of the animation
                // frame loop. Only the layer transform and outline change.
                val t = phase.value
                val width = 1f - (1f - t) * (1f - t) * (1f - 1.65f * t)
                val height = 1f - (1f - t) * (1f - t) * (1f - 1.96f * t)
                val clarity = ((t - .23f) / .45f).coerceIn(0f, 1f)
                val startX = 40.dp.toPx().coerceAtMost(size.width) / size.width.coerceAtLeast(1f)
                val startY = 40.dp.toPx().coerceAtMost(size.height) / size.height.coerceAtLeast(1f)
                scaleX = startX + width * (1f - startX)
                scaleY = startY + height * (1f - startY)
                transformOrigin = TransformOrigin(0f, 0f)
                translationX = (anchor.center.x - panel.left - 20.dp.toPx()) * (1f - width)
                translationY = (anchor.center.y - panel.top - 20.dp.toPx()) * (1f - height) +
                    17.dp.toPx() * (1f - clarity) * width
                alpha = (t * 8f).coerceIn(0f, 1f)
                shape = animatedShape(t)
                clip = true
                shadowElevation = 14.dp.toPx()
            }
            val surface = if (source == null) Modifier.graphicsLayer(transform).glassFallback(colors, corner, !frosted)
            else Modifier.sampleGlass(source, glassEffect(if (frosted) "frosted" else "liquidGlass", source.capabilities),
                corner, colors.surfaceContainer.copy(alpha = if (frosted) .82f else
                    .51f - .25f * prefs.glassValue("glassClarity", .45f, 1f)),
                prefs.glassValue("glassBlur", 16f, 48f).coerceAtLeast(10f).dp, 4.dp, transform)
            Box(Modifier.fillMaxSize().layoutPanel(anchor, rtl, safe) {
                panel = it
            }.then(surface)
                .drawWithCache {
                    val stroke = Stroke(.75.dp.toPx())
                    onDrawWithContent {
                        drawContent()
                        drawOutline(animatedShape(phase.value).createOutline(size, layoutDirection, this), rim, style = stroke)
                    }
                }
                .background(Brush.verticalGradient(listOf(Color.White.copy(alpha = .09f * light.highlight),
                    Color.Transparent, colors.primary.copy(alpha = .055f))), corner)
                .then(if (open) Modifier.semantics {
                    isTraversalGroup = true
                    paneTitle = menu.title.value
                    dismiss { menu.dismiss.value(); true }
                } else Modifier.clearAndSetSemantics { })) {
                CompositionLocalProvider(LocalMenu provides menu, LocalHeaderAction provides false,
                    LocalGlassBackdrop provides null, LocalContentColor provides colors.onSurface) {
                    Column(Modifier.widthIn(min = 200.dp, max = 312.dp).width(IntrinsicSize.Max)
                        .verticalScroll(rememberScrollState()).padding(7.dp)
                        .graphicsLayer { alpha = ((phase.value - .23f) / .45f).coerceIn(0f, 1f) }, content = menu.content.value)
                }
            }
        }
    }
}

// Measure the rows at their final width once. The transform above affects
// drawing only, keeping scrolling and label wrapping stable throughout.
private fun Modifier.layoutPanel(anchor: Rect, rtl: Boolean, safe: PaddingValues, bounds: (Rect) -> Unit) =
    layout { measurable, constraints ->
        val child = measurable.measure(constraints.copy(minWidth = 0, minHeight = 0))
        val left = safe.calculateLeftPadding(layoutDirection).roundToPx() + 8.dp.roundToPx()
        val top = safe.calculateTopPadding().roundToPx() + 8.dp.roundToPx()
        val end = if (rtl) anchor.left else anchor.right - child.width
        val x = (end.roundToInt() - left).coerceIn(0, constraints.maxWidth - child.width)
        val y = (anchor.top.roundToInt() - top).coerceIn(0, constraints.maxHeight - child.height)
        bounds(Rect((x + left).toFloat(), (y + top).toFloat(),
            (x + left + child.width).toFloat(), (y + top + child.height).toFloat()))
        layout(constraints.maxWidth, constraints.maxHeight) { child.place(x, y) }
    }
