package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

internal const val EditorHeaderScale = .8660254f
internal val EditorHeaderHorizontalInset = 12.dp * EditorHeaderScale
internal val EditorHeaderVerticalInset = 8.dp * EditorHeaderScale

internal class EditorChromeState {
    var top by mutableStateOf(true)
    var bottom by mutableStateOf(true)
    var left by mutableStateOf(true)
    var right by mutableStateOf(true)
    var zoomFeedback by mutableStateOf(false)
    var zoomPulse by mutableIntStateOf(0)
    fun hide() { top = false; bottom = false; left = false; right = false; zoomFeedback = false }
}

@Composable
internal fun EditorControlPill(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val source = currentGlassSource()
    if (LocalStyle.current == Appearance.Glass) {
        val tint = colors.surface.copy(alpha = if (colors.surface.luminance() < .5f) .46f else .36f)
        val face = if (source == null) modifier.glassFallback(colors, CircleShape, true) else
            modifier.sampleGlass(source, glassEffect(LocalMobile.current.settings.optString("themePreset"), source.capabilities),
                CircleShape, tint, 4.dp, 9.dp).floatingGlassEdge(true)
        Surface(face, shape = CircleShape, color = Color.Transparent, contentColor = colors.onSurface, content = content)
    } else AppSurface(modifier, shape = CircleShape, color = colors.surfaceContainer,
        border = BorderStroke(1.dp, colors.outlineVariant), content = content)
}

@Composable
internal fun EditorRoundAction(icon: NativePillIcon, label: String, size: Dp, click: () -> Unit) {
    EditorControlPill(Modifier.size(size).testTag("editor-header-action-$label")) {
        LiquidIconButton(click, Modifier.fillMaxSize()) { TablerPillIcon(icon, label, Modifier.size(22.dp * EditorHeaderScale)) }
    }
}

@Composable
internal fun EditorEdgeHandle(modifier: Modifier, edge: String, label: String, click: () -> Unit) {
    Box(modifier.size(44.dp).testTag("editor-reveal-" + edge).clickable(onClickLabel = label, onClick = click)
        .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Surface(Modifier.size(if (edge == "top" || edge == "bottom") 26.dp else 4.dp,
            if (edge == "top" || edge == "bottom") 4.dp else 26.dp),
            shape = CircleShape, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = .35f)) {}
    }
}

@Composable
private fun editorDocumentTitleStyle() = MaterialTheme.typography.labelLarge.copy(
    fontSize = 14.sp * EditorHeaderScale, lineHeight = 16.sp * EditorHeaderScale)

@Composable
private fun editorDocumentDetailsStyle() = MaterialTheme.typography.bodySmall.copy(
    fontSize = 11.sp * EditorHeaderScale, lineHeight = 14.sp * EditorHeaderScale)

@Composable
internal fun editorDocumentPillHeight(title: String, details: String): Dp {
    val measurer = rememberTextMeasurer()
    // Fallback fonts can require more height than the requested lineHeight, especially for CJK.
    val titleHeight = measurer.measure(title, editorDocumentTitleStyle(), maxLines = 1, softWrap = false).size.height
    val detailsHeight = measurer.measure(details, editorDocumentDetailsStyle(), maxLines = 1, softWrap = false).size.height
    return with(LocalDensity.current) { (titleHeight + detailsHeight).toDp() } + EditorHeaderVerticalInset * 2
}

@Composable
internal fun editorDocumentPillWidth(title: String, details: String, available: Dp): Dp {
    val measurer = rememberTextMeasurer()
    val titleWidth = measurer.measure(title, editorDocumentTitleStyle(), maxLines = 1, softWrap = false).size.width
    val detailsWidth = measurer.measure(details, editorDocumentDetailsStyle(), maxLines = 1, softWrap = false).size.width
    val contentWidth = with(LocalDensity.current) { maxOf(titleWidth, detailsWidth).toDp() } + EditorHeaderHorizontalInset * 2
    return minOf(available.coerceAtLeast(0.dp),
        contentWidth.coerceIn(112.dp * EditorHeaderScale, 260.dp * EditorHeaderScale))
}

@Composable
internal fun EditorDocumentPill(title: String, details: String, modifier: Modifier, rename: () -> Unit) {
    val titleStyle = editorDocumentTitleStyle()
    val detailsStyle = editorDocumentDetailsStyle()
    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    val measured = remember(title, titleStyle, density) { measurer.measure(title, titleStyle, maxLines = 1, softWrap = false) }
    val reduced = LocalMotionDisabled.current
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) 1 else -1
    EditorControlPill(modifier.testTag("editor-document-pill")) {
        Column(Modifier.fillMaxSize().clickable(onClickLabel = LocalMobile.current.t("编辑配置名称", "Edit configuration name"), onClick = rename)
            .padding(horizontal = EditorHeaderHorizontalInset, vertical = EditorHeaderVerticalInset),
            verticalArrangement = Arrangement.Center) {
            BoxWithConstraints(Modifier.fillMaxWidth().clipToBounds()) {
                val distance = (measured.size.width - constraints.maxWidth).coerceAtLeast(0).toFloat()
                val offset = remember { Animatable(0f) }
                var moving by remember(title, distance, reduced) { mutableStateOf(false) }
                LaunchedEffect(title, distance, reduced, direction) {
                    offset.snapTo(0f)
                    if (distance <= 0 || reduced) return@LaunchedEffect
                    delay(900)
                    moving = true
                    offset.animateTo(distance, tween(maxOf(1400, (distance / density.density / 32f * 1000).roundToInt()), easing = LinearEasing))
                    delay(800)
                    offset.animateTo(0f, tween(450))
                    moving = false
                }
                if (moving) Text(title, Modifier.absoluteOffset { IntOffset((offset.value * direction).roundToInt(), 0) }
                    .wrapContentWidth(Alignment.Start, unbounded = true), maxLines = 1, softWrap = false, style = titleStyle)
                else Text(title, Modifier.fillMaxWidth().testTag("editor-document-title"), maxLines = 1,
                    softWrap = false, overflow = TextOverflow.Ellipsis, style = titleStyle)
            }
            Text(details, Modifier.fillMaxWidth().testTag("editor-document-details"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                style = detailsStyle, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
