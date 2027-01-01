package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.ceil

internal val HeaderActionSize = 40.dp
internal val HeaderTitleMinWidth = 56.dp
internal val HeaderTitleMaxWidth = 180.dp
internal val HeaderPillHorizontalInset = 12.dp
internal val HeaderPillVerticalInset = 4.dp

internal data class TitlePillTypography(
    val width: Dp,
    val title: TextStyle, val subtitle: TextStyle,
    val titleHeight: Dp, val subtitleHeight: Dp,
)

/** Share action height and text insets; let the title determine the capsule width. */
@Composable
internal fun titlePillTypography(
    title: String, subtitle: String?, titleStyle: TextStyle, subtitleStyle: TextStyle,
    maxWidth: Dp, minimumTitleSize: Dp = 12.dp, showFullSubtitle: Boolean = false,
): TitlePillTypography {
    val measurer = rememberTextMeasurer()
    val density = LocalDensity.current
    return remember(title, subtitle, titleStyle, subtitleStyle, maxWidth, minimumTitleSize, showFullSubtitle, measurer, density) {
        with(density) {
            val height = (HeaderActionSize - HeaderPillVerticalInset * 2).toPx()
            fun TextStyle.scaled(scale: Float) = copy(fontSize = fontSize * scale, lineHeight = lineHeight * scale)
            fun measure(text: String, style: TextStyle) =
                measurer.measure(text.ifBlank { "Hg国" }, style, maxLines = 1, softWrap = false)
            fun lineHeight(text: String, style: TextStyle): Int {
                val line = measure(text, style)
                return ceil(maxOf(line.multiParagraph.height, line.size.height.toFloat())).toInt()
            }
            val hasSubtitle = !subtitle.isNullOrBlank()
            // Measure actual fallback-font metrics before choosing a width, so
            // larger text never makes this row taller than its neighbouring actions.
            var heightScale = 1f
            repeat(4) {
                val fittedHeight = lineHeight(title, titleStyle.scaled(heightScale)) +
                    if (hasSubtitle) lineHeight(subtitle.orEmpty(), subtitleStyle.scaled(heightScale)) else 0
                if (fittedHeight > height) heightScale *= height / fittedHeight
            }
            val naturalTitleWidth = measure(title, titleStyle.scaled(heightScale)).size.width
            val naturalSubtitleWidth = if (hasSubtitle) measure(subtitle.orEmpty(), subtitleStyle.scaled(heightScale)).size.width else 0
            val naturalWidth = if (showFullSubtitle) maxOf(naturalTitleWidth, naturalSubtitleWidth) else naturalTitleWidth
            val frameWidth = (naturalWidth.toDp() + HeaderPillHorizontalInset * 2)
                .coerceAtLeast(HeaderTitleMinWidth).coerceAtMost(minOf(maxWidth, HeaderTitleMaxWidth).coerceAtLeast(0.dp))
            val width = (frameWidth - HeaderPillHorizontalInset * 2).toPx().coerceAtLeast(1f)
            val minimumScale = minOf(heightScale, minimumTitleSize.toPx() / titleStyle.fontSize.toPx())
            var titleScale = (heightScale * (width / naturalTitleWidth.coerceAtLeast(1)).coerceAtMost(1f))
                .coerceAtLeast(minimumScale)
            repeat(3) {
                val fittedWidth = measure(title, titleStyle.scaled(titleScale)).size.width
                if (fittedWidth > width && titleScale > minimumScale)
                    titleScale = maxOf(minimumScale, titleScale * width / fittedWidth)
            }
            // Count summaries can request their full width without forcing the
            // primary heading to share a smaller font scale.
            var subtitleScale = heightScale
            if (showFullSubtitle && hasSubtitle) repeat(3) {
                val fittedWidth = measure(subtitle.orEmpty(), subtitleStyle.scaled(subtitleScale)).size.width
                if (fittedWidth > width) subtitleScale *= width / fittedWidth
            }
            val fittedTitle = titleStyle.scaled(titleScale)
            val fittedSubtitle = subtitleStyle.scaled(subtitleScale)
            TitlePillTypography(frameWidth, fittedTitle, fittedSubtitle,
                lineHeight(title, fittedTitle).toDp(),
                if (hasSubtitle) lineHeight(subtitle.orEmpty(), fittedSubtitle).toDp() else 0.dp)
        }
    }
}
