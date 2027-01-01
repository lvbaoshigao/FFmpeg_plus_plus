package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONArray

@Composable
internal fun ParamForm.ImageFields() {
    when (editor) {
        "imageConvert", "imageCompress" -> {
            val formats = if (editor == "imageCompress") listOf("keep", "jpg", "webp", "png")
                else listOf("png", "jpg", "bmp", "webp", "tiff", "ico")
            Choice("output_format", "输出格式", "Output format", formats)
            NumberField("quality", "图片质量", "Image quality", 1, 100, integer = true, step = 1.0)
        }
        "imageRotate" -> {
            Choice("rotate_mode", "旋转方式", "Rotation mode", listOf("preset", "custom", "random"),
                display = { if (it == "preset") t("预设角度", "Preset angle") else optionLabel(it) })
            when (text("rotate_mode")) {
                "random" -> RandomRange(0, 360)
                "custom" -> NumberField("angle", "旋转角度 (°)", "Rotation (°)", 0, 360, step = 0.5)
                else -> Choice("angle", "旋转角度", "Rotation", listOf("90", "180", "270"),
                    paramDecimal(number("angle")), display = { "$it°" }, choose = { set("angle", it.toDouble()) })
            }
        }
        "imageScale" -> {
            val modes = listOf("factor", "random", "absolute")
            Choice("scale_mode", "缩放方式", "Scale mode", modes, display = { when (it) {
                "factor" -> t("指定倍数", "Factor")
                "absolute" -> t("目标尺寸", "Target dimensions")
                else -> optionLabel(it)
            } })
            when (text("scale_mode")) {
                "random" -> RandomRange(0.1, 10)
                "absolute" -> {
                    NumberField("target_w", "目标宽度 (px)", "Target width (px)", 1, integer = true)
                    NumberField("target_h", "目标高度 (px)", "Target height (px)", 1, integer = true)
                    val fit = mapOf("contain" to t("保持比例适应", "Contain"), "cover" to t("裁剪填满", "Cover"),
                        "fill" to t("拉伸填满", "Fill"), "inside" to t("仅缩小", "Downscale only"), "outside" to t("仅放大", "Upscale only"))
                    Choice("fit", "适应方式", "Fit", fit.keys.toList(), text("fit").ifBlank { "contain" }, display = { fit[it] ?: it })
                }
                else -> NumberField("scale_factor", "倍数 (×)", "Scale (×)", 0.1, 10, step = 0.1, presets = listOf(0.5, 1, 2, 4))
            }
        }
        "imageBrightness" -> {
            Choice("brightness_mode", "亮度模式", "Brightness mode", listOf("value", "range"))
            if (text("brightness_mode") == "range") RandomRange(-1, 1, prefix = "range")
            else NumberField("brightness", "亮度", "Brightness", -1, 1, step = 0.01)
        }
        "imageNoise" -> {
            Choice("noise_type", "噪点类型", "Noise type", listOf("u", "t", "p"), display = {
                when (it) {
                    "u" -> t("均匀分布", "Uniform")
                    "t" -> t("随时间变化", "Temporal")
                    else -> t("图案噪点", "Pattern")
                }
            })
            Choice("noise_mode", "噪点强度模式", "Noise mode", listOf("value", "random"))
            if (text("noise_mode") == "random") RandomRange(0, 100, integer = true)
            else NumberField("noise_strength", "噪点强度", "Noise strength", 0, 100, integer = true, step = 1.0)
        }
        "imageSharpen" -> {
            Choice("sharpen_mode", "锐化模式", "Sharpen mode", listOf("value", "random"))
            if (text("sharpen_mode") == "random") RandomRange(0, 5)
            else NumberField("sharpen_strength", "锐化强度", "Sharpen strength", 0, 5, step = 0.1)
        }
        "imageDenoise" -> {
            Choice("denoise_method", "降噪算法", "Denoise method", listOf("nlmeans", "hqdn3d"))
            Choice("denoise_mode", "降噪模式", "Denoise mode", listOf("value", "random"))
            if (text("denoise_mode") == "random") RandomRange(1, 20)
            else NumberField("denoise_strength", "降噪强度", "Denoise strength", 1, 20, step = 0.5)
        }
        "imageChannelExtract" -> {
            Choice("channel", "颜色通道", "Channel", listOf("r", "g", "b"), display = {
                when (it) { "r" -> t("红色 R", "Red R"); "g" -> t("绿色 G", "Green G"); else -> t("蓝色 B", "Blue B") }
            })
            Choice("extract_method", "提取方式", "Extraction method", listOf("colorize", "isolate"),
                display = { if (it == "colorize") t("保留颜色", "Colorize") else t("单通道灰度图", "Grayscale") })
        }
        "imageAdjust" -> {
            NumberField("saturation", "饱和度", "Saturation", 0, 3, step = 0.05)
            NumberField("gamma", "伽马", "Gamma", 0.1, 10, step = 0.1)
            NumberField("contrast", "对比度", "Contrast", 0, 4, step = 0.05)
        }
    }
}

@Composable
private fun ParamForm.RandomRange(low: Number, high: Number, prefix: String = "random", integer: Boolean = false) {
    val from = prefix + "_min"
    val to = prefix + "_max"
    NumberField(from, "最小值", "Minimum", low, high, integer)
    NumberField(to, "最大值", "Maximum", low, high, integer)
    if (number(from) > number(to)) Note("最小值不能大于最大值。", "Minimum must not exceed maximum.", true)
}

@Composable
internal fun ParamForm.VideoFields() {
    when (editor) {
        "speed" -> {
            Toggle("custom_speed", "自定义倍速", "Custom speed")
            if (p.optBoolean("custom_speed")) NumberField("custom_speed_value", "倍速 (×)", "Speed (×)", 0.000001,
                presets = listOf(0.5, 1, 2, 5, 10, 20, 50, 100))
            else NumberField("speed", "倍速 (×)", "Speed (×)", 0.25, 4, step = 0.05,
                presets = listOf(0.25, 0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4))
            val factor = number(if (p.optBoolean("custom_speed")) "custom_speed_value" else "speed")
            val duration = app.active?.info?.paramNumber("duration") ?: 0.0
            if (duration > 0 && factor > 0) {
                val preview = paramTimestamp(duration / factor)
                Note("预计时长 $preview", "Estimated duration $preview")
            }
            Note("变速会重新编码视频和音频。", "Speed changes re-encode video and audio.")
        }
        "videoGeometry" -> {
            Choice("scale_mode", "缩放方式", "Scale", listOf("none", "width", "height", "percent"), display = {
                when (it) {
                    "width" -> t("指定宽度", "Fixed width")
                    "height" -> t("指定高度", "Fixed height")
                    "percent" -> t("百分比", "Percent")
                    else -> optionLabel(it)
                }
            })
            when (text("scale_mode")) {
                "width" -> NumberField("scale_width", "宽度 (px)", "Width (px)", 16, 7680, integer = true,
                    presets = listOf(640, 1280, 1920, 2560))
                "height" -> NumberField("scale_height", "高度 (px)", "Height (px)", 16, 4320, integer = true,
                    presets = listOf(360, 480, 720, 1080))
                "percent" -> NumberField("scale_percent", "缩放比例 (%)", "Scale (%)", 1, 400, step = 1.0,
                    presets = listOf(25, 50, 75, 100, 200))
            }
            Choice("flip", "翻转", "Flip", listOf("none", "hflip", "vflip", "both"), display = {
                when (it) {
                    "hflip" -> t("水平翻转", "Horizontal")
                    "vflip" -> t("垂直翻转", "Vertical")
                    "both" -> t("水平和垂直翻转", "Both")
                    else -> optionLabel(it)
                }
            })
            Choice("rotate", "顺时针旋转", "Rotate clockwise", listOf("none", "90", "180", "270"),
                display = { if (it == "none") optionLabel(it) else "$it°" })
            Note("按缩放、翻转、旋转的顺序执行。", "Scaling is applied first, followed by flipping and rotation.")
        }
        "videoOverlay" -> {
            FileField("overlay_path", "叠加图片", "Overlay image", images = true)
            if (text("overlay_path").isNotBlank()) AssetPreview(text("overlay_path"))
            Choice("position", "位置", "Position", listOf("top-left", "top-right", "bottom-left", "bottom-right", "center"),
                display = { when (it) {
                    "top-left" -> t("左上", "Top left")
                    "top-right" -> t("右上", "Top right")
                    "bottom-left" -> t("左下", "Bottom left")
                    "bottom-right" -> t("右下", "Bottom right")
                    else -> t("居中", "Center")
                } })
            NumberField("opacity", "不透明度", "Opacity", 0, 1, step = 0.05)
            NumberField("overlay_scale", "缩放比例 (%)", "Scale (%)", 1, 100, step = 1.0)
            if (text("position") != "center") NumberField("margin", "边距 (px)", "Margin (px)", 0, 500, integer = true)
        }
        "videoFrameRate" -> {
            Choice("fps_preset", "恒定帧率", "Constant frame rate", paramFpsPresets + "custom",
                display = { if (it == "custom") optionLabel(it) else "$it fps" })
            if (text("fps_preset") == "custom") NumberField("fps", "自定义帧率 (fps)", "Custom FPS", 1, 240)
            Note("提高帧率会重复原有帧，音频保持不变。", "Higher frame rates duplicate frames. Audio stays unchanged.")
        }
        "videoDeinterlace" -> {
            Choice("mode", "输出模式", "Output mode", listOf("0", "1"),
                display = { if (it == "0") t("逐帧", "Frame") else t("逐场（帧率翻倍）", "Field (double frame rate)") },
                choose = { set("mode", it.toInt()) })
            Choice("parity", "场序", "Field parity", listOf("-1", "0", "1"), display = {
                when (it) {
                    "0" -> t("上场优先", "Top field first")
                    "1" -> t("下场优先", "Bottom field first")
                    else -> t("自动检测", "Auto detect")
                }
            }, choose = { set("parity", it.toInt()) })
        }
        "videoReverse" -> Note("整段视频倒序播放，长视频需要较多内存。", "Reverses the entire video. Long videos require more memory.")
        "videoFilter" -> VideoFilters()
    }
}

@Composable
private fun ParamForm.VideoFilters() {
    val filters = mapOf("brightness" to t("亮度", "Brightness"), "contrast" to t("对比度", "Contrast"),
        "saturation" to t("饱和度", "Saturation"), "gamma" to t("伽马", "Gamma"), "hue" to t("色相", "Hue"),
        "vignette" to t("暗角", "Vignette"), "denoise" to t("降噪", "Denoise"), "sharpen" to t("锐化", "Sharpen"),
        "grayscale" to t("黑白", "Grayscale"))
    val array = p.optJSONArray("presets") ?: JSONArray()
    val selected = (0 until array.length()).map { array.optString(it) }
    Section("选择滤镜（可多选）", "Select one or more filters")
    FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        for ((id, label) in filters) key(id) {
            val checked = id in selected
            AppFilterChip(checked, { set("presets", JSONArray(if (checked) selected - id else selected + id)) },
                { Text(label, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.labelLarge.copy(fontSize = 14.sp, lineHeight = 20.sp)) },
                Modifier.heightIn(min = 32.dp))
        }
    }
    if (selected.isEmpty()) Note("未选择滤镜，画面保持不变。", "No filters selected. The frame will be unchanged.")
    if ("brightness" in selected) NumberField("eq_brightness", "亮度", "Brightness", -1, 1, step = 0.05)
    if ("contrast" in selected) NumberField("eq_contrast", "对比度", "Contrast", 0, 4, step = 0.05)
    if ("saturation" in selected) NumberField("eq_saturation", "饱和度", "Saturation", 0, 3, step = 0.05)
    if ("gamma" in selected) NumberField("eq_gamma", "伽马", "Gamma", 0.1, 10, step = 0.1)
    if ("hue" in selected) NumberField("hue_degrees", "色相 (°)", "Hue (°)", -180, 180, step = 5.0)
    if ("vignette" in selected) NumberField("vignette_angle", "暗角强度", "Vignette angle", 0, Math.PI, step = Math.PI / 60)
    if ("denoise" in selected) NumberField("denoise_strength", "降噪强度", "Denoise", 0, 30, step = 0.5)
    if ("sharpen" in selected) NumberField("unsharp_amount", "锐化强度", "Sharpen", 0, 5, step = 0.1)
}
