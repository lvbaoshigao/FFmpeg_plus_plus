package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

private val dockStroke = Stroke(1.85f, cap = StrokeCap.Round, join = StrokeJoin.Round)

// Draw a single rounded tooth eight times. The hub stays transparent on any wallpaper.
private fun gearPath() = Path().apply {
    fillType = PathFillType.EvenOdd
    moveTo(12f, 4.4f)
    repeat(8) { tooth ->
        val angle = (tooth + .5) * PI / 4
        val s = sin(angle).toFloat()
        val c = cos(angle).toFloat()
        fun x(a: Float, b: Float) = 12f + a * c + b * s
        fun y(a: Float, b: Float) = 12f + a * s - b * c
        fun curve(a: Float, b: Float, u: Float, v: Float, i: Float, j: Float) =
            cubicTo(x(a, b), y(a, b), x(u, v), y(u, v), x(i, j), y(i, j))
        curve(-1.8f, 7.45f, -2.15f, 9.8f, -1f, 9.8f)
        lineTo(x(1f, 9.8f), y(1f, 9.8f))
        curve(2.15f, 9.8f, 1.8f, 7.45f, 2.91f, 7.02f)
    }
    close()
    addOval(Rect(8.65f, 8.65f, 15.35f, 15.35f))
}

// Read both values at draw time so all five symbols share the dock's motion clock.
@Composable
internal fun GlassDockIcon(
    route: String,
    ink: Color,
    emphasis: () -> Float,
    pressure: () -> Float,
    modifier: Modifier,
) {
    val gear = remember(route) { if (route == "settings") gearPath() else null }
    val play = remember(route) {
        if (route == "project" || route == "queue") Path().apply {
            moveTo(-2.45f, -2.85f)
            cubicTo(-2.45f, -3.58f, -1.95f, -3.82f, -1.33f, -3.47f)
            lineTo(3.68f, -.64f)
            cubicTo(4.26f, -.3f, 4.26f, .3f, 3.68f, .64f)
            lineTo(-1.33f, 3.47f)
            cubicTo(-1.95f, 3.82f, -2.45f, 3.58f, -2.45f, 2.85f)
            close()
        } else null
    }
    val frame = remember(route) {
        if (route == "project") Path().apply {
            fillType = PathFillType.EvenOdd
            addRoundRect(RoundRect(Rect(-9.6f, -6.9f, 9.6f, 6.9f), CornerRadius(3.35f)))
            addPath(checkNotNull(play))
        } else null
    }
    Canvas(modifier) {
        val selected = emphasis().coerceIn(0f, 1f)
        val press = pressure().coerceIn(0f, 1f)
        val side = size.minDimension
        val weight = 1.85f + selected * .48f
        translate((size.width - side) / 2f, (size.height - side) / 2f) {
            scale(side / 24f, pivot = Offset.Zero) {
                when (route) {
                    "project" -> {
                        drawLine(ink, Offset(5.7f, 3.4f - press), Offset(18.3f, 3.4f - press), weight, StrokeCap.Round)
                        translate(12f, 13.85f) {
                            drawRoundRect(ink, Offset(-9.6f, -6.9f), Size(19.2f, 13.8f), CornerRadius(3.35f), style = dockStroke)
                            drawPath(checkNotNull(frame), ink, alpha = selected)
                            drawPath(checkNotNull(play), ink, alpha = 1f - selected)
                        }
                    }
                    "queue" -> {
                        repeat(3) { i ->
                            val y = 5f + 6.25f * i
                            val end = when (i) { 0 -> 21f; 1 -> 16f - 2f * press; else -> 10f - press }
                            drawLine(ink, Offset(3f, y), Offset(end, y), weight + .22f, StrokeCap.Round)
                        }
                        translate(17.4f + press, 17.6f) { drawPath(checkNotNull(play), ink) }
                    }
                    "library" -> repeat(3) { i ->
                        val y = 5f + 7f * i
                        val shift = 2f * selected + 2.25f * press
                        val x = when (i) { 0 -> 7f + shift; 1 -> 17f - shift; else -> 8.5f + shift }
                        drawLine(ink, Offset(2.5f, y), Offset(x - 2.4f, y), 1.85f, StrokeCap.Round)
                        drawLine(ink, Offset(x + 2.4f, y), Offset(21.5f, y), 1.85f, StrokeCap.Round)
                        drawCircle(ink, 2.35f, Offset(x, y), style = dockStroke)
                        drawCircle(ink, 2.35f, Offset(x, y), alpha = selected)
                    }
                    "settings" -> rotate(22.5f * selected + 18f * press, Offset(12f, 12f)) {
                        val shape = checkNotNull(gear)
                        drawPath(shape, ink, style = dockStroke)
                        drawPath(shape, ink, alpha = selected)
                    }
                    "plugins" -> repeat(4) { i ->
                        val x = 6.6f + i % 2 * 10.8f
                        val y = 6.6f + i / 2 * 10.8f
                        val angle = if (i == 1) 45f * (selected + press) else 0f
                        rotate(angle, Offset(x, y)) {
                            val origin = Offset(x - 3.5f, y - 3.5f)
                            drawRoundRect(ink, origin, Size(7f, 7f), CornerRadius(1.95f), style = dockStroke)
                            drawRoundRect(ink, origin, Size(7f, 7f), CornerRadius(1.95f), alpha = selected)
                        }
                    }
                    else -> Unit
                }
            }
        }
    }
}
