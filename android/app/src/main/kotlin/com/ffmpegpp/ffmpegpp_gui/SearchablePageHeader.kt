package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.*
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*

/** The glass field replaces the title in place. Actions that still apply to
 * filtered results (e.g. export) remain available in the compact toolbar. */
@Composable
internal fun SearchablePageHeader(
    title: String, subtitle: String?, onBack: (() -> Unit)? = null,
    label: String, query: String, update: (String) -> Unit, searching: Boolean,
    open: () -> Unit, close: () -> Unit, focus: FocusRequester,
    autofocus: Boolean = true, showSearch: Boolean = true, searchAction: String = label,
    fieldWidth: Dp = 760.dp, fieldInset: Dp = 12.dp, compactActions: Boolean = false,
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
                app.t("清除搜索", "Clear search"), Modifier.size(19.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
    var anchor by remember { mutableFloatStateOf(0f) }
    @Composable fun Header(searchAlpha: Float = 1f) {
        PageHeader(title, subtitle, onBack) {
            if (showSearch) {
                if (!glass && searching) LiquidIconButton(close) { Icon(Icons.Rounded.Close, closeLabel) }
                else LiquidIconButton(open, Modifier.onGloballyPositioned { anchor = it.boundsInRoot().center.x }) {
                    Icon(Icons.Rounded.Search, searchAction, Modifier.graphicsLayer { alpha = searchAlpha })
                }
            }
            actions(false)
        }
    }
    if (!glass) {
        Header()
        if (searching) AppTextField(query, update,
            Modifier.widthIn(max = fieldWidth).fillMaxWidth().padding(horizontal = fieldInset).then(field),
            singleLine = true, label = { Text(label) }, trailingIcon = { Clear() },
            keyboardOptions = options, keyboardActions = keyboard)
        if (searching) LaunchedEffect(focus) { if (autofocus) focus.requestFocus() }
        return
    }
    val target = if (searching) 1f else 0f
    val t = if (LocalMotionDisabled.current) target else animateFloatAsState(target,
        tween(if (searching) 350 else 270, easing = LinearEasing), label = "search expansion").value
    val density = LocalDensity.current
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    var start by remember { mutableFloatStateOf(0f) }
    var height by remember { mutableStateOf(56.dp) }
    Box(Modifier.fillMaxWidth().heightIn(min = if (searching || t > 0f) height else 56.dp)
        .onGloballyPositioned { start = if (rtl) it.boundsInRoot().right else it.boundsInRoot().left },
        contentAlignment = Alignment.Center) {
        if (t < .25f) {
            val hide = if (searching || t > 0f) Modifier.clearAndSetSemantics { } else Modifier
            Box(Modifier.onGloballyPositioned { height = with(density) { it.size.height.toDp() } }
                .graphicsLayer { alpha = 1f - t * 4f }.then(hide)) { Header((1f - t * 10f).coerceAtLeast(0f)) }
        }
        if (searching || t > 0f) {
            val x = with(density) { (if (rtl) start - anchor else anchor - start).toDp() }
            Row(Modifier.fillMaxWidth().pointerInput(Unit) { }.padding(horizontal = 10.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                ExpandingSearch(Modifier.weight(1f), t, x - 10.dp, close, closeLabel) {
                    val colors = MaterialTheme.colorScheme
                    // Release the IME immediately on close. Keep only the last
                    // visible text until the two glass surfaces merge again.
                    var outgoing by remember { mutableStateOf(query) }
                    if (searching) {
                        SideEffect { outgoing = query }
                        BasicTextField(query, update, Modifier.weight(1f).heightIn(min = 48.dp).then(field)
                            .semantics { contentDescription = label }, singleLine = true,
                            textStyle = MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface),
                            cursorBrush = SolidColor(colors.primary), keyboardOptions = options, keyboardActions = keyboard,
                            decorationBox = { input ->
                                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterStart) {
                                    if (query.isEmpty()) Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                        style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant)
                                    input()
                                }
                            })
                        Clear()
                        LaunchedEffect(focus) { if (autofocus) focus.requestFocus() }
                    } else Text(outgoing.ifEmpty { label }, Modifier.weight(1f).clearAndSetSemantics { },
                        style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis,
                        color = if (outgoing.isEmpty()) colors.onSurfaceVariant else colors.onSurface)
                }
                if (compactActions) {
                    val hide = if (t < .25f) Modifier.clearAndSetSemantics { } else Modifier
                    HeaderCapsule(hide.graphicsLayer { alpha = ((t - .25f) * 4f).coerceIn(0f, 1f) }) {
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
private fun ExpandingSearch(
    modifier: Modifier, t: Float, anchor: Dp, close: () -> Unit, closeLabel: String,
    input: @Composable RowScope.() -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val source = currentGlassSource()
    val frosted = LocalMobile.current.settings.optString("themePreset") == "frosted"
    val tint = colors.surface.copy(alpha = if (frosted) .8f else .52f)
    val shell = if (source == null) Modifier.background(tint, CircleShape) else Modifier.sampleGlass(source,
        glassEffect(if (frosted) "frosted" else "liquidGlass", source.capabilities), CircleShape, tint,
        if (frosted) 14.dp else 5.dp, 9.dp)
    fun progress(from: Float, to: Float) = FastOutSlowInEasing.transform(((t - from) / (to - from)).coerceIn(0f, 1f))
    val extension = progress(0f, .89f)
    val split = progress(.29f, .86f)
    val reveal = progress(.34f, .82f)
    val gap = 10.dp * progress(.73f, 1f)
    BoxWithConstraints(modifier.graphicsLayer { alpha = (t * 7f).coerceIn(0f, 1f) }) {
        val from = (anchor - 24.dp).coerceIn(0.dp, (maxWidth - 48.dp).coerceAtLeast(0.dp))
        val start = from * (1f - extension)
        val end = (maxWidth - from - 48.dp).coerceAtLeast(0.dp) * (1f - progress(0f, .65f))
        Box(Modifier.padding(start = start, end = end).fillMaxWidth().heightIn(min = 48.dp)) {
            if (split < .98f) {
                val shape = if (split == 0f || this@BoxWithConstraints.maxWidth - start - end < 96.dp) CircleShape else searchShape(split)
                Spacer(Modifier.matchParentSize().padding(2.dp).shadow(7.dp, shape).then(shell)
                    .border(.85.dp, glassRim(colors.surface, colors.primary), shape))
            } else {
                val face = Modifier.padding(2.dp).floatingGlassEdge(source != null).then(shell)
                Row(Modifier.matchParentSize(), horizontalArrangement = Arrangement.spacedBy(gap)) {
                    Spacer(Modifier.weight(1f).fillMaxHeight().then(face))
                    Spacer(Modifier.size(48.dp).then(face))
                }
            }
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
                    Icon(Icons.Rounded.Search, null, Modifier.size(22.dp))
                }
                Row(Modifier.weight(1f).graphicsLayer { alpha = reveal },
                    verticalAlignment = Alignment.CenterVertically, content = input)
                Spacer(Modifier.width(gap))
                LiquidIconButton(close, Modifier.graphicsLayer {
                    alpha = reveal
                    scaleX = reveal
                    scaleY = reveal
                    rotationZ = (reveal - 1f) * 62f
                }, enabled = t > .5f) { Icon(Icons.Rounded.Close, closeLabel, Modifier.size(22.dp)) }
            }
        }
    }
}
