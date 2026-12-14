package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToInt

internal fun quickNode(type: String, params: JSONObject) = JSONObject()
    .put("id", "qn_" + presetId()).put("type", type).put("params", params).put("x", 340).put("y", 120)

private fun bitrateKbps(raw: Any?): Int {
    if (raw is Number) return raw.toInt()
    val text = (raw as? String)?.trim()?.lowercase() ?: return 0
    val value = Regex("[0-9.]+").find(text)?.value?.toDoubleOrNull() ?: return 0
    return (if (text.endsWith('m') || "mbps" in text) value * 1000 else value).roundToInt()
}

internal data class QuickDraft(val config: LibraryPreset, val notes: List<String> = emptyList())

/** Translate historical enabled items in Flutter's prescribed order, retaining the original items. */
internal fun legacyQuickDraft(source: LibraryPreset): QuickDraft {
    if (source.data.has("nodes")) return QuickDraft(source)
    val data = source.data.presetCopy()
    val nodes = JSONArray()
    val notes = mutableListOf<String>()
    val enabled = mutableMapOf<String, JSONObject>()
    for (item in source.data.presetObjects("items")) {
        if (!item.optBoolean("enabled", true)) continue
        val key = item.getString("key")
        if (key in enabled) notes += "重复的旧版快捷项 / Repeated legacy item: $key"
        else enabled[key] = item.optJSONObject("params") ?: JSONObject()
    }
    fun add(type: String, params: JSONObject) { nodes.put(quickNode(type, params)) }
    when (source.kind) {
        "video" -> {
            val av = JSONObject().put("video_codec", "auto").put("gpu", "auto")
                .put("preset", "medium").put("audio_codec", "auto")
            var process = false
            enabled.remove("convert_format")?.let { convert ->
                val format = convert.presetText("format").trim().lowercase().removePrefix(".")
                if (format.isNotEmpty() && format != "keep") {
                    val output = data.optJSONObject("output_params") ?: JSONObject()
                    val existing = output.presetText("format")
                    if (existing.isNotBlank() && existing != "keep" && existing != format)
                        notes += "输出格式冲突 / Conflicting output formats: $existing, $format"
                    else data.put("output_params", output.put("format", format))
                    process = true
                }
            }
            enabled.remove("compress")?.let {
                // Preserve explicit encoder names, including unavailable ones, for manual correction.
                val selected = it.presetText("video_codec").ifBlank { it.presetText("codec") }
                val codec = videoEncoderName(selected, it.presetText("gpu").ifBlank { "Android" })
                av.put("video_codec", codec)
                if (codec.endsWith("_mediacodec")) av.put("gpu", "Android")
                it.presetText("audio_codec").takeIf { audio -> audio.isNotBlank() }?.let { audio -> av.put("audio_codec", audio) }
                if (it.presetText("preset").isNotEmpty()) av.put("preset", it.presetText("preset"))
                process = true
            }
            enabled.remove("bitrate")?.let {
                val crf = it.optInt("crf")
                val kbps = bitrateKbps(it.opt("bitrate"))
                when {
                    crf > 0 -> av.put("rate_mode", "crf").put("crf", crf)
                    kbps > 0 -> av.put("rate_mode", "bitrate").put("video_bitrate", kbps)
                    else -> notes += "无效的视频码率 / Invalid video bitrate"
                }
                process = true
            }
            val filters = JSONArray()
            enabled.remove("crop")?.let {
                val w = it.optInt("w")
                val h = it.optInt("h")
                if (w > 0 && h > 0) filters.put("crop=$w:$h:" + it.optInt("x") + ":" + it.optInt("y"))
                else notes += "无效的裁剪尺寸 / Invalid crop size"
            }
            enabled.remove("rotate")?.let {
                when (it.optDouble("angle", 90.0).roundToInt().mod(360)) {
                    0 -> Unit
                    90 -> filters.put("transpose=1")
                    180 -> filters.put("transpose=1,transpose=1")
                    270 -> filters.put("transpose=2")
                    else -> notes += "旋转仅支持 90/180/270° / Rotation requires 90/180/270°"
                }
            }
            enabled.remove("subtitle")?.let {
                val path = it.presetText("subtitle_path")
                if (path.isBlank()) notes += "缺少字幕文件 / Missing subtitle file"
                else add("subtitle", JSONObject().put("source", "external").put("subtitle_file", path)
                    .put("subtitle_index", it.optInt("index")))
            }
            if (filters.length() > 0) av.put("vf_filters", filters)
            if (process || filters.length() > 0) add("avProcess", av)
        }
        "image" -> {
            enabled.remove("resize")?.let {
                val w = it.optInt("w")
                val h = it.optInt("h")
                val params = JSONObject().put("scale_mode", "absolute").put("fit", it.optString("fit", "contain"))
                if (w > 0) params.put("target_w", w)
                if (h > 0) params.put("target_h", h)
                if (w > 0 || h > 0) add("imageScale", params) else notes += "缩放尺寸无效 / Invalid resize dimensions"
            }
            val convert = enabled.remove("convert_format")
            val compression = enabled.remove("compress")
            if (convert != null || compression != null) {
                val format = when (val ext = (convert?.presetText("format")?.ifBlank { null }
                    ?: compression?.presetText("format").orEmpty()).lowercase()) {
                    "jpeg" -> "jpg"
                    "tif" -> "tiff"
                    "" -> "png"
                    else -> ext
                }
                val params = JSONObject().put("output_format", format)
                (compression?.opt("quality") as? Number)?.let { params.put("quality", it.toInt().coerceIn(0, 100)) }
                add("imageConvert", params)
            }
            enabled.remove("filters")?.let {
                val brightness = it.optDouble("brightness", 0.0)
                if (brightness != 0.0) add("imageBrightness", JSONObject().put("brightness_mode", "fixed").put("brightness", brightness))
                if (it.optDouble("contrast", 1.0) != 1.0 || it.optDouble("saturation", 1.0) != 1.0) {
                    notes += "请手动设置对比度和饱和度 / Set contrast and saturation manually"
                }
            }
        }
        "audio" -> {
            val quality = JSONObject()
            enabled.remove("bitrate")?.let {
                val kbps = bitrateKbps(it.opt("bitrate"))
                if (kbps > 0) quality.put("audio_bitrate", kbps) else notes += "无效的音频码率 / Invalid audio bitrate"
            }
            enabled.remove("sample_rate")?.let {
                val rate = it.optInt("rate")
                if (rate > 0) quality.put("sample_rate", rate.toString()) else notes += "采样率无效 / Invalid sample rate"
            }
            if (quality.length() > 0) add("audioQuality", quality)
            val conversion = enabled.remove("convert_format")
            val ext = conversion?.presetText("format").orEmpty().trim().lowercase().removePrefix(".")
            if (ext.isNotEmpty() && ext != "keep") {
                val codec = conversion?.presetText("audio_codec").orEmpty().ifBlank {
                    conversion?.presetText("codec").orEmpty().ifBlank { audioDefaults(ext).getString("audio_codec") }
                }
                add("audioConvert", JSONObject().put("audio_codec", codec).put("output_format", ext))
            }
        }
    }
    enabled.keys.forEach { notes += "请手动添加节点 / Add a corresponding node manually: $it" }
    return QuickDraft(LibraryPreset.quick(data.put("nodes", nodes)), notes)
}
