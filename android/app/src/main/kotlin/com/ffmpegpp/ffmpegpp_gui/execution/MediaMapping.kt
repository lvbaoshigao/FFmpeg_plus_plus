package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import kotlin.math.roundToInt

/** Operations with no native request handler use the same bundled FFmpeg binary as the service. */
internal fun localCall(io: JSONObject, op: String, p: JSONObject, ext: String): MediaCall = MediaCall(
    "local_ffmpeg", io.put("operation", op).put("options", JSONObject(p.toString())).put("extension", ext),
)

internal fun mapMediaCall(
    step: List<ExecutionNode>, io: JSONObject, source: String, ext: String, inputKind: String, kind: String,
    hardware: Set<String> = deviceVideoEncoders,
): MediaCall {
    val node = step.first()
    val op = node.operation
    val p = node.params
    fun transcode(options: JSONObject) = MediaCall("transcode", io.put("options", options))
    return when (op) {
        "plugin" -> {
            val payload = JSONObject(node.json.toString()).put("__input_media_type", inputKind).put("__source_path", source)
            MediaCall("plugin_node", io.put("node", payload))
        }
        "mediaCompress" -> MediaCall("media_compress", io.put("media_type", kind).put("level", p.graphText("level", "balanced")))
        "metadataStrip" -> MediaCall("remove_metadata", io.put("keep_chapters", p.optBoolean("keep_chapters"))
            .put("remove_cover", p.optBoolean("remove_cover")))
        "clip" -> transcode(mediaJson("video_codec" to "copy", "audio_codec" to "copy", "overwrite" to true,
            "start_time" to p.graphSeconds("start_time"), "end_time" to p.graphSeconds("end_time")))
        "frame" -> when (p.graphText("extract_mode", "single")) {
            "single" -> MediaCall("extract_frame", io.put("time", p.graphSeconds("time") ?: 0.0))
            "all", "range" -> {
                if (p.graphText("extract_mode") == "range") {
                    val start = p.graphSeconds("range_start") ?: 0.0
                    val end = p.graphSeconds("range_end")
                    require(end == null || end > start) { "无效抽帧区间 / Invalid frame interval" }
                }
                require(p.optDouble("fps_rate", 1.0) > 0.0) { "抽帧频率必须为正数 / Invalid FPS" }
                localCall(io, op, p, ext)
            }
            else -> throw IllegalArgumentException("未知抽帧模式 / Unknown extraction mode")
        }
        "concatMedia", "imageToVideo" -> {
            val files = p.graphArray("files").graphStrings().ifEmpty { listOf(source) }
            require(files.none { it.isBlank() }) { "合并源路径为空 / Empty file path" }
            val input = io.getString("input")
            io.put("files", JSONArray(files.map { if (it == source) input else it }))
            if (op == "imageToVideo") {
                io.put("framerate", p.graphNumber("framerate", 30.0, 0.01, 240.0))
                val options = videoDefaults(ext, p, hardware)
                require(options.graphText("video_codec") != "copy") {
                    "图片序列必须选择视频编码器 / An image sequence requires a video encoder"
                }
                MediaCall("image_sequence", io.put("options", options))
            } else {
                val mode = p.graphText("mode", "copy")
                if (mode != "copy") io.put("options", if (kind == "audio") audioDefaults(ext) else videoDefaults(ext, hardware = hardware))
                MediaCall("concat", io.put("mode", mode))
            }
        }
        "avProcess", "subtitle", "speed" -> {
            val av = step.firstOrNull { it.operation == "avProcess" }
            val opts = av?.let { avOptions(it.params, ext, hardware) } ?: videoDefaults(ext, hardware = hardware)
            step.firstOrNull { it.operation == "speed" }?.params?.let { speed ->
                val factor = if (speed.optBoolean("custom_speed")) speed.optDouble("custom_speed_value", 10.0)
                    else speed.optDouble("speed", 1.0)
                require(factor.isFinite() && factor > 0) { "无效变速倍率 / Invalid playback speed" }
                opts.addFilter("vf_filters", "setpts=${(1.0 / factor).fixed(6)}*PTS")
                opts.addFilter("af_filters", tempoChain(factor))
            }
            val subtitle = step.firstOrNull { it.operation == "subtitle" }
            // The native filter paths otherwise replace copy with H.264/AAC.
            require(opts.graphText("video_codec") != "copy" || subtitle == null && opts.graphArray("vf_filters").length() == 0) {
                "字幕或视频滤镜需要重新编码，请取消视频流复制 / Select a video encoder for subtitles or video filters."
            }
            require(opts.graphText("audio_codec") != "copy" || opts.graphArray("af_filters").length() == 0) {
                "音频滤镜需要重新编码，请取消音频流复制 / Select an audio encoder for audio filters."
            }
            if (subtitle == null) transcode(opts)
            else MediaCall("subtitle", io.put("video_options", opts).put("subtitle_options", subtitleOptions(subtitle.params)))
        }
        "videoGeometry", "videoFilter", "videoOverlay", "videoFrameRate", "videoDeinterlace", "videoCrop" ->
            transcode(videoOptions(op, p, ext, hardware))
        "videoReverse", "videoFade" -> {
            val options = JSONObject(p.toString())
            if (ext == "webm") {
                val encoders = videoDefaults(ext, p, hardware)
                require(encoders.graphText("video_codec") != "copy" && encoders.graphText("audio_codec") != "copy") {
                    "倒放和淡出需要重新编码 / Reverse and fade require re-encoding"
                }
                options.put("video_codec", encoders.getString("video_codec"))
            }
            localCall(io, op, options, ext)
        }
        "audioSpectrum", "audioWaveform" -> localCall(io, op, p, ext)
        "audioMetadata" -> if (p.graphText("lyrics_path").isNotBlank() && !p.optBoolean("remove_lyrics")) {
            // Native metadata rejects embedded newlines. Multi-line LRC is passed as one argv value.
            localCall(io, op, p, ext)
        } else transcode(mediaJson(
            "video_codec" to "none", "audio_codec" to "copy", "overwrite" to true,
            "cover_input" to p.graphText("cover_path").takeIf { it.isNotBlank() && !p.optBoolean("remove_cover") },
            "remove_cover" to p.optBoolean("remove_cover"), "remove_lyrics" to p.optBoolean("remove_lyrics"),
        ))
        else -> when {
            op.startsWith("image") -> localCall(io, op, p, ext)
            op.startsWith("audio") || op == "extractAudio" -> transcode(audioOptions(op, p, ext))
            else -> throw IllegalArgumentException("不支持的操作 / Unsupported operation: $op")
        }
    }
}

internal fun Double.fixed(digits: Int): String = String.format(Locale.ROOT, "%.${digits}f", this)

private fun JSONObject.addFilter(key: String, filter: String) {
    val filters = graphArray(key)
    put(key, filters.put(filter))
}

internal fun tempoChain(factor: Double): String = buildList {
    require(factor.isFinite() && factor > 0) { "变速倍率必须大于零 / Invalid tempo" }
    var remaining = factor
    while (remaining > 2.0) {
        add("atempo=2.0")
        remaining /= 2
    }
    while (remaining < 0.5) {
        add("atempo=0.5")
        remaining *= 2
    }
    add("atempo=${remaining.fixed(6)}")
}.joinToString(",")

/** Resolve both streams before dispatch. Only omitted or automatic choices follow the container. */
internal fun videoDefaults(
    ext: String, p: JSONObject = JSONObject(), hardware: Set<String> = deviceVideoEncoders,
): JSONObject {
    val video = resolveVideoCodec(p.graphText("video_codec"), ext, p.graphText("gpu"), hardware)
    val audio = p.graphText("audio_codec").trim().lowercase().takeUnless { it.isEmpty() || it == "auto" }
        ?: if (ext == "webm") "libopus" else "aac"
    val mediaCodec = video.endsWith("_mediacodec")
    return mediaJson("video_codec" to video, "audio_codec" to requireSupportedAudioCodec(audio, ext),
        "gpu" to if (mediaCodec) "Android" else "CPU", "overwrite" to true).apply {
        if (mediaCodec) put("pix_fmt", "nv12")
        else if (video != "copy") put("preset", p.graphText("preset").ifBlank { "medium" })
    }
}

private fun avOptions(p: JSONObject, ext: String, hardware: Set<String>): JSONObject = videoDefaults(ext, p, hardware).apply {
    for (key in listOf("vf_filters", "af_filters")) {
        if (!p.isNull(key)) put(key, JSONArray(p.graphArray(key).graphStrings()))
    }
    // The native service switches copy to encoding if hidden format settings are forwarded.
    if (graphText("audio_codec") != "copy") {
        for (key in listOf("sample_rate", "audio_bitrate", "audio_channels")) {
            if (p.optInt(key) > 0) put(key, p.optInt(key))
        }
    }
    if (graphText("video_codec") == "copy") return@apply
    val resolution = when (p.graphText("resolution")) {
        "2160p" -> listOf(3840, 2160)
        "1080p" -> listOf(1920, 1080)
        "720p" -> listOf(1280, 720)
        "480p" -> listOf(854, 480)
        "360p" -> listOf(640, 360)
        "custom" -> listOf(p.optInt("resolution_w"), p.optInt("resolution_h"))
        else -> p.optJSONArray("resolution")?.let { listOf(it.optInt(0), it.optInt(1)) }
    }
    if (resolution != null) {
        require(resolution.all { it > 0 }) { "无效输出分辨率 / Invalid resolution" }
        put("resolution", JSONArray(resolution))
    }
    when (p.graphText("rate_mode")) {
        "crf" -> put("crf", p.optInt("crf", 23))
        "bitrate" -> put("video_bitrate", p.optInt("video_bitrate", 2000))
    }
    val fps = when (val mode = p.graphText("fps")) {
        "custom" -> p.optDouble("fps_value", 30.0)
        else -> mode.toDoubleOrNull()
    }
    if (fps != null) {
        require(fps.isFinite() && fps > 0) { "无效帧率 / Invalid FPS" }
        put("framerate", fps)
    }
    p.graphText("pix_fmt").takeUnless { it.isBlank() || it == "auto" }?.let {
        require(graphText("gpu") != "Android" || it == "nv12" || it == "yuv420p") {
            "MediaCodec 仅支持 8 位 NV12 或 YUV420P，请更改像素格式 / MediaCodec needs 8-bit NV12 or YUV420P input."
        }
        require(graphText("video_codec") != "libx264rgb" || it == "rgb24" || it == "bgr24") {
            "H.264 RGB 需要 RGB24 或 BGR24 / Select RGB24 or BGR24 for H.264 RGB."
        }
        put("pix_fmt", it)
    }
}

private fun subtitleOptions(p: JSONObject): JSONObject {
    val source = p.graphText("source", "external")
    val file = p.graphText("subtitle_file").takeIf { it.isNotBlank() }
    require(source != "external" || file != null) { "请选择外部字幕 / Select a subtitle file" }
    return mediaJson("source" to source, "subtitle_file" to file, "subtitle_index" to p.optInt("subtitle_index"),
        "style" to mediaJson("font_name" to p.graphText("font_name", "Arial"), "font_size" to p.optInt("font_size", 24),
            "font_color" to p.graphText("font_color", "#FFFFFF"), "outline_width" to p.optInt("outline_width", 2),
            "outline_color" to p.graphText("outline_color", "#000000")))
}

private fun videoOptions(op: String, p: JSONObject, ext: String, hardware: Set<String>) = videoDefaults(ext, hardware = hardware).apply {
    when (op) {
        "videoFrameRate" -> {
            put("framerate", p.graphNumber("fps", 30.0, 1.0, 240.0))
            if (ext != "webm") put("audio_codec", "copy")
        }
        "videoDeinterlace" -> {
            if (ext != "webm") put("audio_codec", "copy")
            addFilter("vf_filters", "yadif=mode=${p.optInt("mode").coerceIn(0, 1)}:parity=${p.optInt("parity", -1).coerceIn(-1, 1)}:deint=0")
        }
        "videoCrop" -> {
            val w = p.optInt("crop_w")
            val h = p.optInt("crop_h")
            val x = p.optInt("crop_x")
            val y = p.optInt("crop_y")
            addFilter("vf_filters", "crop=$w:$h:$x:$y")
        }
        "videoGeometry" -> addFilter("vf_filters", geometryFilter(p))
        "videoFilter" -> addFilter("vf_filters", videoFilter(p))
        "videoOverlay" -> {
            val path = p.graphText("overlay_path").trim()
            require(path.isNotEmpty()) { "请选择叠加素材 / Select an overlay" }
            put("overlay_input", path)
            val m = p.graphNumber("margin", 16.0, 0.0, 500.0).roundToInt()
            val pos = when (p.graphText("position")) {
                "top-left" -> "$m:$m"
                "top-right" -> "W-w-$m:$m"
                "bottom-left" -> "$m:H-h-$m"
                "center" -> "(W-w)/2:(H-h)/2"
                else -> "W-w-$m:H-h-$m"
            }
            val scale = (p.graphNumber("overlay_scale", 100.0, 1.0, 100.0) / 100).fixed(4)
            val opacity = p.graphNumber("opacity", 1.0, 0.0, 1.0)
            val alpha = if (opacity < 1.0) ",format=rgba,colorchannelmixer=aa=${opacity.fixed(3)}" else ""
            addFilter("vf_filters", "[1:v]scale=iw*$scale:-2$alpha[ovr];[0:v][ovr]overlay=$pos[v]")
        }
    }
}

private fun geometryFilter(p: JSONObject) = buildList {
    when (p.graphText("scale_mode")) {
        "width" -> add("scale=${p.graphNumber("scale_width", 1280.0, 16.0, 7680.0).roundToInt()}:-2")
        "height" -> add("scale=-2:${p.graphNumber("scale_height", 720.0, 16.0, 4320.0).roundToInt()}")
        "percent" -> add("scale=trunc(iw*${(p.graphNumber("scale_percent", 100.0, 1.0, 400.0) / 100).fixed(4)}/2)*2:-2")
    }
    when (p.graphText("flip")) {
        "hflip" -> add("hflip")
        "vflip" -> add("vflip")
        "both" -> add("hflip,vflip")
    }
    when (p.graphText("rotate")) {
        "90" -> add("transpose=1")
        "180" -> add("transpose=1,transpose=1")
        "270" -> add("transpose=2")
    }
}.joinToString(",").ifEmpty { "null" }

private fun videoFilter(p: JSONObject) = buildList {
    val enabled = p.graphArray("presets").graphStrings().toSet()
    fun eq(key: String, neutral: Double, min: Double, max: Double) {
        val value = p.graphNumber("eq_$key", neutral, min, max)
        if (key in enabled && value != neutral) add("eq=$key=${value.fixed(3)}")
    }
    eq("brightness", 0.0, -1.0, 1.0)
    eq("contrast", 1.0, 0.0, 4.0)
    eq("saturation", 1.0, 0.0, 3.0)
    eq("gamma", 1.0, 0.1, 10.0)
    if ("hue" in enabled) {
        val degrees = p.graphNumber("hue_degrees", 0.0, -180.0, 180.0)
        if (degrees != 0.0) add("hue=h=${degrees.fixed(1)}")
    }
    if ("vignette" in enabled) {
        val angle = p.graphNumber("vignette_angle", 0.62831853, 0.0, Math.PI)
        if (angle > 0) add("vignette=angle=${angle.fixed(4)}")
    }
    if ("denoise" in enabled) {
        val strength = p.graphNumber("denoise_strength", 6.0, 0.0, 30.0).fixed(2)
        add("hqdn3d=luma_spatial=$strength:chroma_spatial=$strength")
    }
    if ("sharpen" in enabled) {
        val amount = p.graphNumber("unsharp_amount", 1.0, 0.0, 5.0)
        if (amount > 0) add("unsharp=luma_msize_x=5:luma_msize_y=5:luma_amount=${amount.fixed(3)}")
    }
    if ("grayscale" in enabled) add("hue=s=0")
}.joinToString(",").ifEmpty { "null" }
