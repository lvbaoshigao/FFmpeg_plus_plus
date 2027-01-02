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

internal val EditorControlSize = 36.dp
internal val EditorHeaderMinHeight = HeaderActionSize
internal val EditorHeaderMaxWidth = HeaderTitleMaxWidth
internal val EditorHeaderHorizontalInset = HeaderPillHorizontalInset
internal val EditorHeaderVerticalInset = HeaderPillVerticalInset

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
    val compactContent: @Composable () -> Unit = {
        CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides 0.dp, content = content)
    }
    if (LocalStyle.current == Appearance.Glass) {
        val tint = colors.surface.copy(alpha = if (colors.surface.luminance() < .5f) .46f else .36f)
        val face = if (source == null) modifier.glassFallback(colors, CircleShape, true) else
            modifier.sampleGlass(source, glassEffect(LocalMobile.current.settings.optString("themePreset"), source.capabilities),
                CircleShape, tint, 4.dp, 9.dp).floatingGlassEdge()
        Surface(face, shape = CircleShape, color = Color.Transparent, contentColor = colors.onSurface, content = compactContent)
    } else AppSurface(modifier, shape = CircleShape, color = colors.surfaceContainerHigh,
        border = BorderStroke(.5.dp, colors.outlineVariant.copy(alpha = .65f)), content = compactContent)
}

@Composable
internal fun EditorRoundAction(icon: NativePillIcon, label: String, size: Dp, click: () -> Unit) {
    EditorControlPill(Modifier.size(size).testTag("editor-header-action-$label")) {
        LiquidIconButton(click, Modifier.fillMaxSize()) { TablerPillIcon(icon, label, Modifier.size(20.dp)) }
    }
}

@Composable
internal fun EditorEdgeHandle(modifier: Modifier, edge: String, label: String, click: () -> Unit) {
    Box(modifier.size(24.dp).testTag("editor-reveal-" + edge).clickable(onClickLabel = label, onClick = click)
        .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Surface(Modifier.size(if (edge == "top" || edge == "bottom") 16.dp else 2.dp,
            if (edge == "top" || edge == "bottom") 2.dp else 16.dp),
            shape = CircleShape, color = MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = .35f)) {}
    }
}

@Composable
private fun editorDocumentTitleStyle() = MaterialTheme.typography.labelLarge.copy(
    fontSize = 14.sp, lineHeight = 18.sp)

@Composable
private fun editorDocumentDetailsStyle() = MaterialTheme.typography.bodySmall.copy(
    fontSize = 11.sp, lineHeight = 14.sp)

@Composable
internal fun EditorDocumentPill(title: String, details: String, maxWidth: Dp, modifier: Modifier, rename: () -> Unit) {
    val typography = titlePillTypography(title, details, editorDocumentTitleStyle(), editorDocumentDetailsStyle(),
        maxWidth = maxWidth)
    val titleStyle = typography.title
    val detailsStyle = typography.subtitle
    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    val measured = remember(title, titleStyle, density) { measurer.measure(title, titleStyle, maxLines = 1, softWrap = false) }
    val reduced = LocalMotionDisabled.current
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) 1 else -1
    EditorControlPill(modifier.width(typography.width).height(EditorHeaderMinHeight).testTag("editor-document-pill")) {
        Column(Modifier.fillMaxSize().clickable(onClickLabel = LocalMobile.current.t("编辑配置名称", "Edit configuration name"), onClick = rename)
            .padding(horizontal = EditorHeaderHorizontalInset, vertical = EditorHeaderVerticalInset),
            verticalArrangement = Arrangement.Center) {
            BoxWithConstraints(Modifier.fillMaxWidth().heightIn(min = typography.titleHeight).clipToBounds(),
                propagateMinConstraints = true) {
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
            Text(details, Modifier.fillMaxWidth().heightIn(min = typography.subtitleHeight).testTag("editor-document-details"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                style = detailsStyle, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
