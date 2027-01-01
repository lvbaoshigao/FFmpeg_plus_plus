package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.inset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlin.math.roundToInt

/** The glass field replaces the title in place. Actions that still apply to
 * filtered results (e.g. export) remain available in the compact toolbar. */
@Composable
internal fun SearchablePageHeader(
    title: String, subtitle: String?, onBack: (() -> Unit)? = null,
    label: String, query: String, update: (String) -> Unit, searching: Boolean,
    open: () -> Unit, close: () -> Unit, focus: FocusRequester,
    autofocus: Boolean = true, showSearch: Boolean = true, searchAction: String = label,
    fieldWidth: Dp = 760.dp, fieldInset: Dp = 12.dp, compactActions: Boolean = false,
    showFullSubtitle: Boolean = false,
    actions: @Composable RowScope.(compact: Boolean) -> Unit,
) {
    val app = LocalMobile.current
    val glass = LocalStyle.current == Appearance.Glass
    val closeLabel = app.t("关闭搜索", "Close search")
    val manager = LocalFocusManager.current
    val options = KeyboardOptions(imeAction = ImeAction.Search)
    val keyboard = KeyboardActions(onSearch = { manager.clearFocus() })
    val field = Modifier.focusRequester(focus).onPreviewKeyEvent {
        if (it.key != Key.Escape) false else {
            if (it.type == KeyEventType.KeyUp) close()
            true
        }
    }
    @Composable fun Clear() {
        if (query.isNotEmpty()) LiquidIconButton({ update("") }) {
            Icon(if (glass) Icons.Rounded.Cancel else Icons.Rounded.Close,
                app.t("清除搜索", "Clear search"), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    var anchor by remember { mutableFloatStateOf(0f) }
    @Composable fun Header(searchAlpha: () -> Float = { 1f }) {
        PageHeader(title, subtitle, onBack, showFullSubtitle = showFullSubtitle) {
            if (showSearch) {
                if (!glass && searching) LiquidIconButton(close) { Icon(Icons.Rounded.Close, closeLabel) }
                else LiquidIconButton(open, Modifier.onGloballyPositioned { anchor = it.boundsInRoot().center.x }) {
                    Icon(Icons.Rounded.Search, searchAction, Modifier.graphicsLayer { alpha = searchAlpha() })
                }
            }
            actions(false)
        }
    }
    if (!glass) {
        Header()
        if (searching) AppTextField(query, update,
            Modifier.widthIn(max = fieldWidth).fillMaxWidth().padding(horizontal = fieldInset / 2).then(field),
            singleLine = true, compact = true, compactLabel = label, label = { Text(label) }, trailingIcon = { Clear() },
            keyboardOptions = options, keyboardActions = keyboard)
        if (searching) LaunchedEffect(focus) { if (autofocus) focus.requestFocus() }
        return
    }
    val target = if (searching) 1f else 0f
    val expansion = if (LocalMotionDisabled.current) rememberUpdatedState(target) else animateFloatAsState(target,
        tween(if (searching) 350 else 270, easing = LinearEasing), label = "search expansion")
    val mounted by remember(expansion, searching) { derivedStateOf { searching || expansion.value > 0f } }
    val titleVisible by remember(expansion) { derivedStateOf { expansion.value < .25f } }
    val density = LocalDensity.current
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    var start by remember { mutableFloatStateOf(0f) }
    var height by remember { mutableStateOf(48.dp) }
    Box(Modifier.fillMaxWidth().heightIn(min = if (mounted) height else 48.dp)
        .onGloballyPositioned { start = if (rtl) it.boundsInRoot().right else it.boundsInRoot().left },
        contentAlignment = Alignment.Center) {
        if (titleVisible) {
            val hide = if (mounted) Modifier.clearAndSetSemantics { } else Modifier
            Box(Modifier.onGloballyPositioned { height = with(density) { it.size.height.toDp() } }
                .graphicsLayer { alpha = 1f - expansion.value * 4f }.then(hide)) {
                Header { (1f - expansion.value * 10f).coerceAtLeast(0f) }
            }
        }
        if (mounted) {
            val x = with(density) { (if (rtl) start - anchor else anchor - start).toDp() }
            Row(Modifier.fillMaxWidth().pointerInput(Unit) { }.padding(horizontal = 5.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically) {
                ExpandingSearch(Modifier.weight(1f), expansion, x - 5.dp, close, closeLabel) {
                    val colors = MaterialTheme.colorScheme
                    // Release the IME immediately on close. Keep only the last
                    // visible text until the two glass surfaces merge again.
                    var outgoing by remember { mutableStateOf(query) }
                    if (searching) {
                        SideEffect { outgoing = query }
                        BasicTextField(query, update, Modifier.weight(1f).heightIn(min = 40.dp).padding(vertical = 6.dp).then(field)
                            .semantics { contentDescription = label }, singleLine = true,
                            textStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 14.sp, lineHeight = 20.sp, color = colors.onSurface),
                            cursorBrush = SolidColor(colors.primary), keyboardOptions = options, keyboardActions = keyboard,
                            decorationBox = { input ->
                                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterStart) {
                                    if (query.isEmpty()) Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                        style = MaterialTheme.typography.bodyLarge.copy(fontSize = 14.sp, lineHeight = 20.sp),
                                        color = colors.onSurfaceVariant)
                                    input()
                                }
                            })
                        Clear()
                        LaunchedEffect(focus) { if (autofocus) focus.requestFocus() }
                    } else Text(outgoing.ifEmpty { label }, Modifier.weight(1f).clearAndSetSemantics { },
                        style = MaterialTheme.typography.bodyLarge.copy(fontSize = 14.sp, lineHeight = 20.sp),
                        maxLines = 1, overflow = TextOverflow.Ellipsis,
                        color = if (outgoing.isEmpty()) colors.onSurfaceVariant else colors.onSurface)
                }
                if (compactActions) {
                    val visible by remember(expansion) { derivedStateOf { expansion.value >= .25f } }
                    val hide = if (visible) Modifier else Modifier.clearAndSetSemantics { }
                    HeaderCapsule(hide.graphicsLayer { alpha = ((expansion.value - .25f) * 4f).coerceIn(0f, 1f) }) {
                        actions(true)
                    }
                }
            }
        }
    }
}

// The close button buds from the long edge before its circular rim separates.
// Mirror the silhouette without mirroring the text or the magnifier.
private fun searchShape(split: Float) = GenericShape { size, direction ->
    val w = size.width
    val r = size.height / 2f
    val a = w - 3f * r
    val b = w - r
    val y = r * split
    fun x(p: Float) = if (direction == LayoutDirection.Rtl) w - p else p
    moveTo(x(r), 0f)
    lineTo(x(a), 0f)
    cubicTo(x(a + .66f * r), 0f, x(a + .68f * r), y, x(a + r), y)
    cubicTo(x(b - .68f * r), y, x(b - .66f * r), 0f, x(b), 0f)
    cubicTo(x(w + .33f * r), 0f, x(w + .33f * r), 2f * r, x(b), 2f * r)
    cubicTo(x(b - .66f * r), 2f * r, x(b - .68f * r), 2f * r - y, x(b - r), 2f * r - y)
    cubicTo(x(a + .68f * r), 2f * r - y, x(a + .66f * r), 2f * r, x(a), 2f * r)
    lineTo(x(r), 2f * r)
    cubicTo(x(-.33f * r), 2f * r, x(-.33f * r), 0f, x(r), 0f)
    close()
}

@Composable
internal fun ExpandingSearch(
    modifier: Modifier, expansion: State<Float>, anchor: Dp, close: () -> Unit, closeLabel: String,
    input: @Composable RowScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val source = currentGlassSource()
    val frosted = LocalMobile.current.settings.optString("themePreset") == "frosted"
    val tint = colors.surface.copy(alpha = if (frosted) .8f else .52f)
    val shell = if (source == null) Modifier.background(tint, CircleShape) else Modifier.sampleGlass(source,
        glassEffect(if (frosted) "frosted" else "liquidGlass", source.capabilities), CircleShape, tint,
        if (frosted) 7.dp else 2.5.dp, 4.5.dp)
    val separated by remember(expansion) { derivedStateOf { searchProgress(expansion.value, .29f, .86f) >= .98f } }
    val closeEnabled by remember(expansion) { derivedStateOf { expansion.value > .5f } }
    val rim = glassRim(colors.surface, colors.primary)
    Box(modifier.graphicsLayer { alpha = (expansion.value * 7f).coerceIn(0f, 1f) }) {
        // Width changes belong to measurement. In particular, a fixed width from
        // the weighted parent must shrink before measuring the editable field.
        Box(Modifier.layout { measurable, constraints ->
            val t = expansion.value
            val button = 40.dp.roundToPx()
            val from = (anchor.toPx() - button / 2f).coerceIn(0f, (constraints.maxWidth - button).coerceAtLeast(0).toFloat())
            val start = (from * (1f - searchProgress(t, 0f, .89f))).roundToInt()
            val end = ((constraints.maxWidth - from - button).coerceAtLeast(0f) *
                (1f - searchProgress(t, 0f, .65f))).roundToInt()
            val child = measurable.measure(constraints.offset(horizontal = -start - end))
            layout(child.width + start + end, child.height) { child.placeRelative(start, 0) }
        }.fillMaxWidth().heightIn(min = 40.dp)) {
            if (!separated) {
                Spacer(Modifier.matchParentSize().padding(1.dp).graphicsLayer {
                    val split = searchProgress(expansion.value, .29f, .86f)
                    shape = if (split == 0f || size.width < 80.dp.toPx()) CircleShape else searchShape(split)
                    clip = true
                }.then(shell).drawWithCache {
                    val split = searchProgress(expansion.value, .29f, .86f)
                    val shape = if (split == 0f || size.width < 80.dp.toPx()) CircleShape else searchShape(split)
                    val width = .85.dp.toPx()
                    onDrawWithContent {
                        drawContent()
                        inset(width / 2f) {
                            drawOutline(shape.createOutline(size, layoutDirection, this), rim, style = Stroke(width))
                        }
                    }
                })
            } else {
                val face = Modifier.padding(1.dp).floatingGlassEdge().then(shell)
                Row(Modifier.matchParentSize()) {
                    Spacer(Modifier.weight(1f).fillMaxHeight().then(face))
                    Spacer(Modifier.searchGap(expansion))
                    Spacer(Modifier.size(40.dp).then(face))
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(40.dp), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Search, null, Modifier.size(20.dp))
                }
                Row(Modifier.weight(1f).graphicsLayer { alpha = searchProgress(expansion.value, .34f, .82f) },
                    verticalAlignment = Alignment.CenterVertically, content = input)
                Spacer(Modifier.searchGap(expansion))
                LiquidIconButton(close, Modifier.graphicsLayer {
                    val reveal = searchProgress(expansion.value, .34f, .82f)
                    alpha = reveal
                    scaleX = reveal
                    scaleY = reveal
                    rotationZ = (reveal - 1f) * 62f
                }, enabled = closeEnabled) { Icon(Icons.Rounded.Close, closeLabel, Modifier.size(20.dp)) }
            }
        }
    }
}

private fun searchProgress(value: Float, from: Float, to: Float) =
    FastOutSlowInEasing.transform(((value - from) / (to - from)).coerceIn(0f, 1f))

private fun Modifier.searchGap(expansion: State<Float>) = layout { _, constraints ->
    val gap = (5.dp.toPx() * searchProgress(expansion.value, .73f, 1f)).roundToInt()
    layout(constraints.constrainWidth(gap), constraints.constrainHeight(0)) { }
}
