package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONObject
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.random.Random

/** Match Flutter's integer rounding, particularly for cover where a one-pixel loss breaks crop. */
internal fun absoluteImageScale(p: JSONObject, width: Int, height: Int): String {
    require(width > 0 && height > 0) { "无法确定图片尺寸 / Missing source dimensions" }
    val w = p.optLong("target_w")
    val h = p.optLong("target_h")
    val fit = p.graphText("fit", "contain")
    require(w in 0L..Int.MAX_VALUE && h in 0L..Int.MAX_VALUE && (w > 0 || h > 0)) {
        "无效目标尺寸 / Invalid scale dimensions"
    }
    if (fit == "fill" && w > 0 && h > 0) return "scale=$w:$h"
    val cover = fit == "cover" || fit == "outside"
    val byWidth = h == 0L || w > 0 && if (cover) w * height >= h * width else w * height <= h * width
    val numerator = if (byWidth) w else h
    val denominator = if (byWidth) width else height
    fun scaled(source: Int): Long {
        if (fit == "inside" && numerator > denominator || fit == "outside" && numerator < denominator) return source.toLong()
        val rounded = (source * numerator + if (cover) denominator - 1 else 0) / denominator
        return max(1L, rounded)
    }
    val scale = "scale=${scaled(width)}:${scaled(height)}"
    return if (fit == "cover" && w > 0 && h > 0) "$scale,crop=$w:$h:(iw-ow)/2:(ih-oh)/2" else scale
}

private fun imageFilter(op: String, p: JSONObject, ext: String, width: Int, height: Int): String? {
    fun value(mode: String, key: String, fallback: Double, lower: Double, upper: Double, min: Double, max: Double): Double {
        val prefix = if (mode == "brightness_mode") "range" else "random"
        if (p.graphText(mode) != prefix) return p.graphNumber(key, fallback, min, max)
        val lo = p.graphNumber("${prefix}_min", lower, min, max)
        val hi = p.graphNumber("${prefix}_max", upper, min, max)
        return lo + Random.nextDouble() * (hi - lo)
    }
    return when (op) {
        "imageConvert", "imageCompress" -> if (ext == "ico") "scale=256:256:force_original_aspect_ratio=decrease" else null
        "imageCrop" -> {
            val x = p.optInt("crop_x")
            val y = p.optInt("crop_y")
            require(x in 0 until width && y in 0 until height) { "裁剪起点超出图片 / Crop outside image" }
            val w = p.optInt("crop_w").coerceIn(1, width - x)
            val h = p.optInt("crop_h").coerceIn(1, height - y)
            "crop=$w:$h:$x:$y"
        }
        "imageRotate" -> {
            val angle = value("rotate_mode", "angle", 0.0, 0.0, 360.0, -360.0, 360.0)
            when ((angle + 360) % 360) {
                90.0 -> "transpose=1"
                180.0 -> "transpose=1,transpose=1"
                270.0 -> "transpose=2"
                0.0 -> "null"
                else -> {
                    val r = (angle * PI / 180.0).fixed(9)
                    "rotate=$r:ow=rotw($r):oh=roth($r):c=black@0"
                }
            }
        }
        "imageScale" -> if (p.graphText("scale_mode") == "absolute") {
            absoluteImageScale(p, width, height)
        } else {
            val factor = value("scale_mode", "scale_factor", 1.0, 0.5, 2.0, 0.01, 100.0).fixed(6)
            "scale='max(2,trunc(iw*$factor/2)*2)':'max(2,trunc(ih*$factor/2)*2)'"
        }
        "imageBrightness" -> "eq=brightness=${value("brightness_mode", "brightness", 0.0, -0.5, 0.5, -1.0, 1.0).fixed(4)}"
        "imageNoise" -> {
            val strength = value("noise_mode", "noise_strength", 50.0, 10.0, 100.0, 0.0, 100.0).roundToInt()
            val type = p.graphText("noise_type").takeIf { it.matches(Regex("[aptu]([+][aptu])*")) } ?: "t"
            "noise=alls=$strength:allf=$type"
        }
        "imageSharpen" -> {
            val strength = value("sharpen_mode", "sharpen_strength", 1.0, 0.5, 3.0, -2.0, 5.0)
            "unsharp=5:5:${strength.fixed(3)}:5:5:0"
        }
        "imageDenoise" -> {
            val strength = value("denoise_mode", "denoise_strength", 4.0, 1.0, 10.0, 0.0, 30.0)
            if (p.graphText("denoise_method") == "nlmeans") "nlmeans=s=${strength.coerceIn(1.0, 30.0)}"
            else "hqdn3d=$strength:$strength"
        }
        "imageChannelExtract" -> {
            val channel = p.graphText("channel", "r")
            require(channel in setOf("r", "g", "b", "a", "y", "u", "v")) { "未知通道 / Unknown channel" }
            if (p.graphText("extract_method", "isolate") == "isolate") {
                val colorspace = if (channel in setOf("y", "u", "v")) "yuv444p" else "rgba"
                "format=$colorspace,extractplanes=$channel"
            } else {
                val selected = channel.takeIf { it == "g" || it == "b" } ?: "r"
                "colorchannelmixer=" + listOf("r", "g", "b").joinToString(":") { "$it$it=${if (it == selected) 1 else 0}" }
            }
        }
        "imageAdjust" -> {
            val saturation = p.graphNumber("saturation", 1.0, 0.0, 3.0).fixed(3)
            val gamma = p.graphNumber("gamma", 1.0, 0.1, 10.0).fixed(3)
            val contrast = p.graphNumber("contrast", 1.0, 0.0, 4.0).fixed(3)
            "eq=saturation=$saturation:gamma=$gamma:contrast=$contrast"
        }
        else -> throw IllegalArgumentException("未知图片操作 / Unsupported image operation: $op")
    }
}

internal fun imageArguments(
    op: String, p: JSONObject, ext: String, input: String, output: String,
    width: Int = 0, height: Int = 0, sequence: Boolean = false,
): List<String> = buildList {
    if (!sequence && '%' in input) addAll(listOf("-f", "image2", "-pattern_type", "none"))
    addAll(listOf("-i", input))
    imageFilter(op, p, ext, width, height)?.let { addAll(listOf("-vf", it)) }
    if (op == "imageCompress" || op == "imageConvert") {
        val quality = p.optInt("quality", if (op == "imageCompress") 75 else 95).coerceIn(0, 100)
        when (ext) {
            "jpg", "jpeg" -> addAll(listOf("-q:v", (31 - quality * 0.29).roundToInt().toString()))
            "webp" -> addAll(listOf("-quality", quality.toString()))
        }
    }
    if (!sequence && ext in setOf("png", "jpg", "jpeg", "webp", "bmp", "tiff")) {
        addAll(listOf("-frames:v", "1", "-f", "image2", "-update", "1"))
    }
    addAll(listOf("-threads:v", "1", output))
}

internal fun frameArguments(p: JSONObject, input: String, output: String): List<String> = buildList {
    val range = p.graphText("extract_mode") == "range"
    val start = if (range) p.graphSeconds("range_start") ?: 0.0 else 0.0
    if (start > 0) addAll(listOf("-ss", start.toString()))
    addAll(listOf("-i", input))
    if (range) p.graphSeconds("range_end")?.let { addAll(listOf("-t", (it - start).toString())) }
    val fps = p.graphNumber("fps_rate", 1.0, 0.001, 240.0)
    addAll(listOf("-vf", "fps=$fps", "-threads:v", "1", output))
}
