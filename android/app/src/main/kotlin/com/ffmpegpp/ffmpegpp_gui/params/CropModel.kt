package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject

internal data class ParamRect(val x: Int, val y: Int, val w: Int, val h: Int) {
    val right get() = x + w
    val bottom get() = y + h

    fun bounded(width: Int, height: Int): ParamRect {
        val left = x.coerceIn(0, width - 1)
        val top = y.coerceIn(0, height - 1)
        return ParamRect(left, top, w.coerceIn(1, width - left), h.coerceIn(1, height - top))
    }

    fun json() = JSONObject().put("x", x).put("y", y).put("w", w).put("h", h)
    fun applyTo(p: JSONObject): JSONObject = p.paramCopy().put("crop_x", x).put("crop_y", y)
        .put("crop_w", w).put("crop_h", h)

    companion object {
        fun read(p: JSONObject, prefix: String = "crop_") = ParamRect(p.optInt(prefix + "x"), p.optInt(prefix + "y"),
            p.optInt(prefix + "w"), p.optInt(prefix + "h"))
    }
}

internal fun cropRegions(p: JSONObject): List<ParamRect> = p.optJSONArray("regions")?.paramObjects().orEmpty()
    .map { ParamRect.read(it, "") }.filter { it.w > 0 && it.h > 0 }

/** The backend accepts one rectangle. Keep takes the union. Remove trims edges only, not holes. */
internal fun cropResult(width: Int, height: Int, regions: List<ParamRect>, remove: Boolean): ParamRect? {
    if (width < 1 || height < 1) return null
    if (regions.isEmpty()) return ParamRect(0, 0, width, height)
    val boxes = regions.map { it.bounded(width, height) }
    if (!remove) {
        val left = boxes.minOf { it.x }
        val top = boxes.minOf { it.y }
        return ParamRect(left, top, boxes.maxOf { it.right } - left, boxes.maxOf { it.bottom } - top)
    }
    var left = 0
    var top = 0
    var right = width
    var bottom = height
    for (r in boxes) {
        // A strip spanning the entire width only trims the vertical axis and vice versa.
        if (r.w < width) {
            if (r.x <= 1) left = maxOf(left, r.right)
            if (r.right >= width - 1) right = minOf(right, r.x)
        }
        if (r.h < height) {
            if (r.y <= 1) top = maxOf(top, r.bottom)
            if (r.bottom >= height - 1) bottom = minOf(bottom, r.y)
        }
        if (r.w == width && r.h == height) return null
    }
    if (left >= right || top >= bottom) return null
    if (left == 0 && top == 0 && right == width && bottom == height) return null
    return ParamRect(left, top, right - left, bottom - top)
}

internal fun saveCrop(p: JSONObject, width: Int, height: Int, regions: List<ParamRect>, video: Boolean): JSONObject? {
    val result = cropResult(width, height, regions, video && p.optString("crop_mode") == "remove") ?: return null
    return result.applyTo(p).also { out ->
        if (video) out.put("regions", JSONArray(regions.map { it.bounded(width, height).json() }))
    }
}
