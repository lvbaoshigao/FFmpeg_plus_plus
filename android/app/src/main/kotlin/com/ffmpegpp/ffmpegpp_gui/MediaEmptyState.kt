package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.SearchOff
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

internal enum class MediaArtwork { Project, Queue, Search }

@Composable
internal fun LazyItemScope.MediaEmptyState(
    artwork: MediaArtwork,
    title: String,
    description: String?,
    action: String,
    centerInViewport: Boolean = true,
    onClick: () -> Unit,
) {
    // Size a sibling, leaving the prompt free to grow and scroll at large text sizes.
    val viewport = Modifier.fillParentMaxHeight(.88f)
    BoxWithConstraints(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        if (centerInViewport) Spacer(viewport)
        val wide = maxWidth >= 560.dp && artwork != MediaArtwork.Search && LocalDensity.current.fontScale <= 1.5f
        val prompt: @Composable (Modifier) -> Unit = { modifier ->
            val align = if (wide) TextAlign.Start else TextAlign.Center
            Column(modifier, horizontalAlignment = if (wide) Alignment.Start else Alignment.CenterHorizontally) {
                Text(title, style = MaterialTheme.typography.titleLarge.copy(lineBreak = LineBreak.Heading), textAlign = align)
                if (description != null) {
                    Spacer(Modifier.height(8.dp))
                    Text(description, style = MaterialTheme.typography.bodyMedium, textAlign = align,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Spacer(Modifier.height(10.dp))
                LiquidPrimaryButton(onClick, Modifier.sizeIn(minWidth = 72.dp, minHeight = 26.dp)) {
                    if (artwork == MediaArtwork.Project) {
                        Icon(Icons.Outlined.Add, null, Modifier.size(14.dp))
                        Spacer(Modifier.width(4.dp))
                    }
                    Text(action, textAlign = TextAlign.Center, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        if (wide) {
            Row(Modifier.widthIn(max = 620.dp).padding(16.dp), verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(32.dp)) {
                MediaIllustration(artwork)
                prompt(Modifier.weight(1f))
            }
        } else {
            Column(Modifier.widthIn(max = 388.dp).padding(horizontal = 12.dp, vertical = 16.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                MediaIllustration(artwork)
                prompt(Modifier.fillMaxWidth())
            }
        }
    }
}

private val queuePeaks = intArrayOf(3, 7, 4, 11, 16, 7, 4, 10, 6, 4, 9, 13, 6, 3)
private val clipPeaks = intArrayOf(4, 10, 6, 17, 12, 6, 3)

private fun DrawScope.waveform(peaks: IntArray, center: Offset, color: Color, spacing: Float) {
    peaks.forEachIndexed { index, amplitude ->
        val x = center.x + (index - peaks.lastIndex / 2f) * spacing
        val height = amplitude * spacing / 6f
        drawLine(color, Offset(x, center.y - height), Offset(x, center.y + height), spacing * .55f, StrokeCap.Round)
    }
}

@Composable
private fun MediaIllustration(artwork: MediaArtwork) {
    val colors = MaterialTheme.colorScheme
    if (artwork == MediaArtwork.Search) {
        Icon(Icons.Outlined.SearchOff, null, Modifier.size(56.dp), tint = colors.primary)
        return
    }
    val accent = colors.primary
    val paper = colors.surface
    val queue = artwork == MediaArtwork.Queue
    Canvas(Modifier.width(204.dp).aspectRatio(192f / 104f)) {
        scale(size.width / 192f, pivot = Offset.Zero) {
            if (queue) {
                // Successive clips waiting behind the current track.
                drawRoundRect(lerp(paper, accent, .24f), Offset(40f, 8f), Size(112f, 46f), CornerRadius(12f))
                drawRoundRect(lerp(paper, accent, .48f), Offset(28f, 19f), Size(136f, 52f), CornerRadius(14f))
                drawRoundRect(paper, Offset(16f, 31f), Size(160f, 62f), CornerRadius(18f))
                waveform(queuePeaks, Offset(123f, 62f), colors.secondary, 5.4f)
            } else {
                // Photo and audio clips fan out behind the video frame.
                rotate(-12f, Offset(50f, 58f)) {
                    drawRoundRect(lerp(paper, accent, .19f), Offset(10f, 30f), Size(78f, 56f), CornerRadius(12f))
                    drawCircle(accent, 5f, Offset(25f, 45f))
                    drawPath(Path().apply {
                        moveTo(16f, 74f); lineTo(30f, 56f); lineTo(37f, 63f)
                        lineTo(47f, 49f); lineTo(64f, 74f); close()
                    }, lerp(paper, accent, .68f))
                }
                rotate(12f, Offset(142f, 58f)) {
                    drawRoundRect(lerp(paper, colors.secondary, .16f), Offset(104f, 30f), Size(78f, 56f), CornerRadius(12f))
                    waveform(clipPeaks, Offset(162f, 58f), colors.secondary, 4f)
                }
            }
            val center = if (queue) Offset(53f, 62f) else Offset(96f, 49f)
            scale(if (queue) .59f else 1f, pivot = center) {
                drawRoundRect(paper, center - Offset(50f, 36f), Size(100f, 72f), CornerRadius(17f))
                drawRoundRect(Brush.linearGradient(listOf(lerp(accent, paper, .23f), accent),
                    center - Offset(46f, 32f), center + Offset(20f, 16f)),
                    center - Offset(46f, 32f), Size(92f, 64f), CornerRadius(13f))
                drawPath(Path().apply {
                    moveTo(center.x - 7f, center.y - 12f)
                    lineTo(center.x + 12f, center.y)
                    lineTo(center.x - 7f, center.y + 12f)
                    close()
                }, colors.onPrimary)
            }
        }
    }
}
