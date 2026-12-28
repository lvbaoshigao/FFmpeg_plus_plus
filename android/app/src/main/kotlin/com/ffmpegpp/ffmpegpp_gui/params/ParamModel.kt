package com.ffmpegpp.ffmpegpp_gui

import java.util.Locale
import kotlin.math.roundToLong
import org.json.JSONArray
import org.json.JSONObject

/** Generic media nodes use the exact same wire keys and controls as their specialized forms. */
internal val paramBranches = mapOf(
    "mediaCompress" to mapOf("video" to "mediaCompress", "audio" to "mediaCompress", "image" to "mediaCompress"),
    "mediaConvert" to mapOf("video" to "avProcess", "image" to "imageConvert", "audio" to "audioConvert"),
    "mediaScale" to mapOf("video" to "videoGeometry", "image" to "imageScale"),
    "mediaCrop" to mapOf("video" to "videoCrop", "image" to "imageCrop"),
    "mediaRotate" to mapOf("video" to "videoGeometry", "image" to "imageRotate"),
    "mediaColor" to mapOf("video" to "videoFilter", "image" to "imageAdjust"),
    "mediaSharpen" to mapOf("video" to "videoFilter", "image" to "imageSharpen"),
    "mediaOverlay" to mapOf("video" to "videoOverlay"),
    "metadataStrip" to mapOf("video" to "metadataStrip", "image" to "metadataStrip", "audio" to "metadataStrip"),
)

private val catalogByType by lazy { nodeCatalog().associateBy { it.type } }
private val paramCommonKeys = setOf("node_color", "node_name", "container_file_select", "container_selected_indices")

internal fun paramEditor(type: String, p: JSONObject): String? {
    val kinds = paramBranches[type] ?: return catalogByType[type]?.type
    return kinds[p.optString("media_type")] ?: type.takeIf { it == "mediaCompress" }
}

internal fun JSONObject.paramCopy() = JSONObject(toString())
internal fun JSONObject.paramString(key: String, fallback: String = ""): String =
    if (isNull(key)) fallback else optString(key, fallback)

internal fun JSONObject.paramNumber(key: String, fallback: Double = 0.0) =
    optDouble(key, fallback).takeIf { it.isFinite() } ?: fallback

/** Qt originally wrote range for audio clips. Frame extraction still uses range. */
internal fun JSONObject.audioExtractionMode(): String? = when (paramString("extract_mode", "full")) {
    "full" -> "full"
    "clip", "range" -> "clip"
    else -> null
}

/** Merge missing defaults on editing only. Reading or dismissing a form must not mutate a graph. */
internal fun formParams(type: String, input: JSONObject, info: JSONObject?, reset: Boolean = false): JSONObject {
    val media = input.paramString("media_type")
    val editor = paramEditor(type, input)
    val p = catalogByType[editor]?.defaults?.paramCopy() ?: JSONObject()
    if (editor == "metadataStrip") when (media) {
        "video" -> p.put("keep_chapters", false)
        "audio" -> p.put("remove_cover", false)
    }
    val source = input.paramCopy()
    for (key in source.keys()) {
        if (!reset || key in paramCommonKeys || key == "media_type") p.put(key, source.get(key))
    }
    if (editor == "extractAudio") p.audioExtractionMode()?.let { p.put("extract_mode", it) }
    // Early Qt templates used "gray" for the single-channel mode.
    if (editor == "imageChannelExtract" && p.paramString("extract_method") == "gray") p.put("extract_method", "isolate")
    val duration = info?.paramNumber("duration") ?: 0.0
    val end = when (editor) {
        "frame" -> "range_end"
        "clip", "extractAudio" -> "end_time"
        else -> null
    }
    if (end != null) {
        // Legacy extraction presets store clock strings. Keep the document intact until an edit.
        val keys = if (editor == "frame") listOf("time", "range_start", end) else listOf("start_time", end)
        for (key in keys) {
            val raw = p.opt(key) as? String ?: continue
            parseParamTime(raw)?.let { p.put(key, it) }
        }
        if (duration.isFinite() && duration > 0 && p.paramString(end).isBlank()) p.put(end, duration)
    }
    if (editor == "imageCrop" || editor == "videoCrop") {
        val w = info?.optInt("width") ?: 0
        val h = info?.optInt("height") ?: 0
        if (p.optInt("crop_w") <= 0 && w > 0) p.put("crop_w", w)
        if (p.optInt("crop_h") <= 0 && h > 0) p.put("crop_h", h)
    }
    if (editor == "videoFrameRate" && !reset && input.has("fps") && !input.has("fps_preset")) {
        val value = paramDecimal(input.paramNumber("fps"))
        p.put("fps_preset", if (value in paramFpsPresets) value else "custom")
    }
    return p
}

internal fun changeParamKind(type: String, p: JSONObject, kind: String, info: JSONObject?): JSONObject {
    val editor = paramBranches[type]?.get(kind) ?: return p.paramCopy()
    if (kind == p.optString("media_type")) return p.paramCopy()
    val out = JSONObject().put("media_type", kind)
    // Only carry across keys valid for both branches. A scale mode of 'width' is invalid for images.
    for (key in paramCommonKeys) if (p.has(key)) out.put(key, p.get(key))
    if (editor == "mediaCompress") out.put("level", p.paramString("level", "balanced"))
    if (editor == "imageCrop" || editor == "videoCrop") {
        for (key in listOf("crop_x", "crop_y", "crop_w", "crop_h")) if (p.has(key)) out.put(key, p.get(key))
    }
    if (editor == "audioConvert" || editor == "avProcess") {
        val codec = p.paramString("audio_codec")
        if (codec in paramAudioCodecs) out.put("audio_codec", codec)
    }
    return formParams(type, out, info)
}

internal val paramAudioCodecs = listOf("aac", "libmp3lame", "libopus", "flac", "pcm_s16le")
internal val paramFpsPresets = listOf("23.976", "24", "25", "29.97", "30", "50", "59.94", "60")
internal fun crfLimit(codec: String) = if ("av1" in codec || "vp9" in codec) 63 else 51

/** Each interaction emits one complete graph change, including dependent values. */
internal fun editParam(editor: String?, p: JSONObject, key: String, value: Any?): JSONObject {
    val out = p.paramCopy().put(key, value)
    when (key) {
        "rate_mode" -> {
            if (value != "bitrate") out.remove("video_bitrate")
            else if (out.isNull("video_bitrate")) out.put("video_bitrate", 2000)
            if (value != "crf") out.remove("crf")
            else if (out.isNull("crf")) out.put("crf", 23)
        }
        "gpu" -> {
            // Switching devices is not permission to change e.g. AV1 to H.264.
            val codec = videoEncoderName(p.paramString("video_codec"), p.paramString("gpu"))
            val selected = when (value) {
                "CPU" -> when (codec) {
                    "h264_mediacodec" -> "libx264"
                    "hevc_mediacodec" -> "libx265"
                    else -> codec
                }
                "Android" -> when (codec) {
                    "libx264" -> "h264_mediacodec"
                    "libx265" -> "hevc_mediacodec"
                    else -> codec
                }
                else -> codec
            }
            out.put("video_codec", selected)
        }
        "video_codec" -> if (editor == "imageToVideo") {
            // The sequence node stores the concrete encoder, with no separate device selector.
            out.remove("gpu")
        } else if (editor == "avProcess" && value is String) {
            val device = when {
                value == "auto" || value == "copy" -> "auto"
                value.endsWith("_mediacodec") -> "Android"
                else -> "CPU"
            }
            out.put("gpu", device)
        }
        "scale_mode" -> if (value == "absolute") {
            // An existing single dimension deliberately scales the other axis proportionally.
            if (out.isNull("target_w") && out.isNull("target_h")) {
                out.put("target_w", 1920).put("target_h", 1080)
            }
            if (out.isNull("fit")) out.put("fit", "contain")
        }
        "resolution" -> if (value == "custom") {
            if (out.isNull("resolution_w")) out.put("resolution_w", 1920)
            if (out.isNull("resolution_h")) out.put("resolution_h", 1080)
        }
        "fps" -> if (value == "custom" && out.isNull("fps_value")) out.put("fps_value", 30.0)
        "fps_preset" -> value.toString().toDoubleOrNull()?.let { out.put("fps", it) }
        "bitrate_mode", "audio_bitrate_mode" -> {
            val rate = value.toString().toIntOrNull()
            if (key == "audio_bitrate_mode" && rate != null) out.put(key, "preset")
            when {
                rate != null -> out.put("audio_bitrate", rate)
                value == "custom" -> out.put("audio_bitrate", p.optInt("audio_bitrate", 128).coerceAtLeast(1))
                else -> out.remove("audio_bitrate")
            }
        }
        "source" -> if (value == "embedded") out.put("subtitle_index", 0)
        "cover_path" -> if (value != "") out.put("remove_cover", false)
        "lyrics_path" -> if (value != "") out.put("remove_lyrics", false)
        "remove_cover" -> if (editor == "audioMetadata" && value == true) out.put("cover_path", "")
        "remove_lyrics" -> if (value == true) out.put("lyrics_path", "")
        "rotate_mode" -> if (value == "preset" && p.paramNumber("angle") !in listOf(90.0, 180.0, 270.0)) {
            out.put("angle", 90.0)
        }
        "output_format" -> if (editor == "audioConvert" || editor == "extractAudio") {
            val codec = when (value) {
                "mp3" -> "libmp3lame"
                "ogg", "opus", "webm" -> "libopus"
                "flac" -> "flac"
                "wav" -> "pcm_s16le"
                else -> "aac"
            }
            out.put("audio_codec", codec)
        }
    }
    if (key == "gpu" || key == "video_codec") {
        val max = crfLimit(out.paramString("video_codec"))
        if (out.optInt("crf") > max) out.put("crf", max)
    }
    return out
}

internal fun paramDecimal(value: Double): String =
    if (value.isFinite()) java.math.BigDecimal.valueOf(value).stripTrailingZeros().toPlainString() else ""

internal fun paramTimestamp(seconds: Double): String {
    val ms = if (seconds.isFinite()) (seconds.coerceAtLeast(0.0) * 1000).roundToLong() else 0L
    return String.format(Locale.ROOT, "%02d:%02d:%02d.%03d", ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
}

internal fun parseParamTime(text: String): Double? {
    val parts = text.trim().replace(',', '.').split(':')
    if (parts.size !in 1..3) return null
    var total = 0.0
    for ((index, part) in parts.withIndex()) {
        val value = if (index == parts.lastIndex) part.toDoubleOrNull() else part.toIntOrNull()?.toDouble()
        if (value == null || !value.isFinite() || value < 0 || (index > 0 && value >= 60)) return null
        total = total * 60 + value
    }
    return total.takeIf { it.isFinite() }
}

internal fun audioPreviewRange(p: JSONObject, duration: Double): Pair<Double, Double> {
    val length = duration.takeIf { it.isFinite() && it > 0 }
    when (p.audioExtractionMode()) {
        "full" -> return 0.0 to (length ?: 30.0)
        null -> return Double.NaN to Double.NaN
    }
    val limit = length ?: Double.MAX_VALUE
    fun point(key: String, default: Double): Double {
        val raw = p.paramString(key)
        return if (raw.isBlank()) default else parseParamTime(raw)?.coerceAtMost(limit) ?: Double.NaN
    }
    val start = point("start_time", 0.0)
    return start to point("end_time", length ?: (start + 30.0))
}

internal fun validParamOrder(text: String, count: Int = 0, all: Boolean = true): Boolean {
    val seen = mutableSetOf<Int>()
    for (part in text.split(',', '，')) {
        val n = part.trim().toIntOrNull() ?: return false
        if (n < 1 || (count > 0 && n > count) || !seen.add(n)) return false
    }
    return !all || count == 0 || seen.size == count
}

internal fun paramFilePreview(name: String, p: JSONObject, graph: JSONObject? = null, info: JSONObject? = null): String {
    val base = name.substringBeforeLast('.').ifEmpty { name }
    val upstream = upstreamPreview(graph, p, name.substringAfterLast('.', "").lowercase(), info?.paramString("audio_codec").orEmpty())
    val requested = p.paramString("format").takeUnless { it.isBlank() || it == "keep" }
    val extension = when {
        upstream?.fixedFormat == true -> upstream.extension
        requested != null -> requested
        else -> upstream?.extension ?: name.substringAfterLast('.', "")
    }
    val tail = when {
        upstream?.sequence == true -> "_frames"
        extension.isBlank() -> ""
        else -> "." + extension.lowercase()
    }
    val value = p.paramString("naming_value", "_processed")
    val visualSuffix = upstream?.visualSuffix.orEmpty()
    return when (p.paramString("naming_mode")) {
        "suffix" -> base + value + tail
        "custom" -> {
            val custom = value.trim().ifBlank { base + visualSuffix }
            val stem = if (visualSuffix.isNotEmpty() || custom.endsWith(".$extension", ignoreCase = true))
                custom.substringBeforeLast('.') else custom
            stem + tail
        }
        else -> base + visualSuffix + tail
    }
}

private data class UpstreamPreview(
    val extension: String,
    val fixedFormat: Boolean,
    val visualSuffix: String = "",
    val sequence: Boolean = false,
)

private fun upstreamPreview(
    graph: JSONObject?, output: JSONObject, sourceExt: String, sourceCodec: String,
): UpstreamPreview? {
    val nodes = graph?.optJSONArray("nodes")?.paramObjects()?.associateBy { it.optString("id") } ?: return null
    val outputs = nodes.values.filter { it.optString("type") == "output" }
    val current = outputs.singleOrNull() ?: outputs.firstOrNull { it.optJSONObject("params") === output }
        ?: outputs.singleOrNull { it.optJSONObject("params")?.toString() == output.toString() } ?: return null
    val inputs = graph.optJSONArray("connections")?.paramObjects()?.filter { it.paramString("kind", "data") == "data" }
        ?.associate { it.optString("to") to it.optString("from") } ?: return null
    val visited = mutableSetOf<String>()
    var id = current.optString("id")
    val path = mutableListOf<JSONObject>()
    while (visited.add(id)) {
        id = inputs[id] ?: break
        val node = nodes[id] ?: break
        path.add(node)
    }
    var ext = sourceExt
    var audio = sourceCodec
    var fixed = false
    var suffix = ""
    var sequence = false
    var derivedImage = false
    for (node in path.asReversed()) {
        val p = node.optJSONObject("params") ?: JSONObject()
        val kind = paramEditor(node.optString("type"), p)
        val format = p.paramString("output_format").lowercase().takeUnless { it.isBlank() || it == "keep" }
        val codec = p.paramString("audio_codec").takeUnless { it == "auto" }.orEmpty()
        fixed = when (kind) {
            "imageToVideo", "imageConvert", "imageCompress", "frame", "extractAudio", "audioConvert",
            "audioWaveform", "audioSpectrum", "mediaCompress" -> true
            else -> false
        }
        when (kind) {
            "avProcess", "speed", "subtitle", "videoFilter", "videoGeometry", "videoOverlay", "videoCrop",
            "videoReverse", "videoFade" -> if (codec != "copy") audio = codec.ifBlank { if (ext == "webm") "libopus" else "aac" }
            "mediaCompress", "plugin" -> audio = ""
            "extractAudio" -> ext = if (format != "webm" && (codec.isBlank() || codec == "copy"))
                audioContainer(audio, format ?: "m4a") else format ?: "m4a"
            "audioConvert" -> ext = format ?: "m4a"
            "imageConvert" -> ext = format ?: "png"
            "imageCompress" -> ext = compressedImageExtension(ext, format)
            "frame" -> {
                derivedImage = true
                sequence = p.paramString("extract_mode", "single") != "single"
                ext = format ?: "png"
            }
            "imageToVideo" -> {
                derivedImage = false
                sequence = false
                ext = format ?: output.paramString("format").takeUnless { it.isBlank() || it == "keep" } ?: "mp4"
            }
            "audioWaveform", "audioSpectrum" -> {
                derivedImage = true
                suffix = if (kind == "audioSpectrum") "_spectrum" else "_waveform"
                ext = when (format) { "jpeg", "jpg" -> "jpg"; "webp" -> "webp"; else -> "png" }
            }
        }
    }
    return UpstreamPreview(ext, fixed || derivedImage, suffix, sequence)
}

internal fun JSONArray.paramObjects(): List<JSONObject> = (0 until length()).mapNotNull { optJSONObject(it) }
