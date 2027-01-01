package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Path
import kotlin.math.abs
import kotlin.math.max

/** Geometry belongs to the graph snapshot and survives camera and selection changes. */
internal class EditorWire(val id: String, val start: Offset, val end: Offset, val control: Boolean) {
    private val arm = Offset(max(40f, abs(end.x - start.x) * .48f), 0f)
    private val a = start + arm
    private val b = end - arm
    // A cubic stays within its control-point bounds, including backwards connections.
    val bounds = Rect(minOf(start.x, a.x, b.x, end.x), minOf(start.y, end.y),
        maxOf(start.x, a.x, b.x, end.x), maxOf(start.y, end.y))
    val path: Path by lazy(LazyThreadSafetyMode.NONE) {
        Path().apply {
            moveTo(start.x, start.y)
            cubicTo(a.x, a.y, b.x, b.y, end.x, end.y)
        }
    }

    fun shifted(from: Offset, to: Offset): EditorWire =
        if (from == Offset.Zero && to == Offset.Zero) this else EditorWire(id, start + from, end + to, control)

    fun hit(p: Offset, tolerance: Float): Boolean {
        if (!bounds.inflate(tolerance).contains(p)) return false
        var prev = start
        for (i in 1..28) {
            val t = i / 28f
            val u = 1 - t
            val sample = start * (u*u*u) + a * (3*u*u*t) + b * (3*u*t*t) + end * (t*t*t)
            val d = sample - prev
            val dot = (p - prev).let { it.x * d.x + it.y * d.y }
            val projected = prev + d * (dot / d.getDistanceSquared().coerceAtLeast(.001f)).coerceIn(0f, 1f)
            if ((p - projected).getDistance() <= tolerance) return true
            prev = sample
        }
        return false
    }
}

/** Panning and dragging reuse fitted text, with a bound for large or long-lived graphs. */
internal class EditorTextCache(private val capacity: Int = 256) {
    val paint = TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG)
    private data class Key(val text: String, val width: Float, val size: Float, val bold: Boolean)
    private val lines = object : LinkedHashMap<Key, String>(capacity, .75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Key, String>) = size > capacity
    }

    fun fit(text: String, width: Float, size: Float, bold: Boolean): String {
        paint.textSize = size
        paint.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
        return lines.getOrPut(Key(text, width, size, bold)) {
            TextUtils.ellipsize(text, paint, width, TextUtils.TruncateAt.END).toString()
        }
    }
}
