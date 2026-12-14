package com.ffmpegpp.ffmpegpp_gui

import android.media.MediaCodecList

// Only encoder wrappers enabled in the bundled FFmpeg. A decoder for the same MIME is insufficient.
private val androidEncoders = linkedMapOf(
    "video/avc" to "h264_mediacodec",
    "video/hevc" to "hevc_mediacodec",
    "video/x-vnd.on2.vp9" to "vp9_mediacodec",
    "video/x-vnd.on2.vp8" to "vp8_mediacodec",
    "video/av01" to "av1_mediacodec",
)
private val softwareEncoders = listOf("libx264", "libx265", "libx264rgb")
private val webmEncoders = listOf("vp9_mediacodec", "vp8_mediacodec", "av1_mediacodec")
private val audioEncoders = setOf("aac", "libmp3lame", "libopus", "flac", "pcm_s16le", "pcm_s24le", "pcm_s32le",
    "pcm_f32le", "ac3", "eac3", "wmav2", "copy")

internal fun mediaCodecVideoOption(mime: String): String? = androidEncoders[mime.trim().lowercase()]
internal fun mediaCodecVideoOptions(mimes: Iterable<String>): Set<String> = mimes.mapNotNull(::mediaCodecVideoOption).toSet()

/** REGULAR_CODECS excludes encoders requiring special features. Never infer support from SDK level. */
internal val deviceVideoEncoders: Set<String> by lazy {
    runCatching {
        val encoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { it.isEncoder }
        mediaCodecVideoOptions(encoders.flatMap { runCatching { it.supportedTypes.toList() }.getOrDefault(emptyList()) })
    }.getOrDefault(emptySet())
}

private fun compatibleVideoCodec(codec: String, ext: String): Boolean = when {
    ext == "webm" -> codec in webmEncoders
    codec == "vp8_mediacodec" -> ext in listOf("mkv", "avi")
    codec in webmEncoders -> ext in listOf("mp4", "mkv", "avi")
    else -> true
}

internal fun supportedVideoCodecOptions(ext: String = "", hardware: Set<String> = deviceVideoEncoders): List<String> =
    (softwareEncoders + androidEncoders.values.filter { it in hardware }).filter { ext.isEmpty() || compatibleVideoCodec(it, ext) }

// Generic keys in old presets denote a codec family. Do not replace an explicit implementation.
internal fun videoEncoderName(codec: String, gpu: String): String = when (val key = codec.trim().lowercase()) {
    "h264" -> if (gpu == "Android") "h264_mediacodec" else "libx264"
    "hevc", "h265" -> if (gpu == "Android") "hevc_mediacodec" else "libx265"
    "vp8", "vp9", "av1" -> key + "_mediacodec"
    "" -> "auto"
    else -> key
}

internal fun resolveVideoCodec(
    codec: String, ext: String, gpu: String, hardware: Set<String>,
): String {
    val selected = videoEncoderName(codec, gpu)
    if (selected == "copy") return selected
    if (selected == "auto") {
        if (ext == "webm") {
            require(gpu != "CPU") { "WebM 需要 MediaCodec，请将编码设备设为自动 / WebM requires MediaCodec. Select Auto." }
            return requireNotNull(webmEncoders.firstOrNull { it in hardware }) {
                "此设备没有 VP9、VP8 或 AV1 编码器，请改用 MP4 或 MKV / No MediaCodec encoder for WebM. Choose MP4 or MKV."
            }
        }
        if (gpu == "Android") return requireNotNull(androidEncoders.values.firstOrNull {
            it in hardware && compatibleVideoCodec(it, ext)
        }) { "没有适合 $ext 的 MediaCodec 编码器 / No MediaCodec encoder available for $ext" }
        return "h264" // Native CPU alias for libx264.
    }
    if (selected in androidEncoders.values) {
        require(selected in hardware) { "此设备没有 $selected 编码器 / Encoder unavailable on this device: $selected" }
    } else require(selected in softwareEncoders) {
        "内置 FFmpeg 不支持此视频编码器，请重新选择 / Unsupported video encoder. Choose another: $codec"
    }
    require(gpu != "CPU" || !selected.endsWith("_mediacodec")) {
        "$codec 需要 MediaCodec，请更换编码设备 / $codec requires MediaCodec. Change the encoder device."
    }
    require(gpu != "Android" || selected.endsWith("_mediacodec")) {
        "$codec 需要 CPU，请更换编码设备 / $codec requires CPU. Change the encoder device."
    }
    require(compatibleVideoCodec(selected, ext)) {
        "$codec 不能写入 $ext，请更换编码器或容器 / $codec is incompatible with $ext. Change the encoder or container."
    }
    return selected
}

internal fun requireSupportedAudioCodec(codec: String, ext: String = ""): String {
    val name = when (val key = codec.trim().lowercase()) {
        "opus" -> "libopus"
        "mp3" -> "libmp3lame"
        else -> key
    }
    require(name in audioEncoders) {
        "内置 FFmpeg 不支持此音频编码器，请重新选择 / Unsupported audio encoder. Choose another: $codec"
    }
    require(compatibleAudioCodec(name, ext)) {
        "$codec 与 $ext 不兼容，请更换编码器或容器 / $codec is incompatible with $ext. Change the encoder or container."
    }
    return name
}

internal fun compatibleAudioCodec(name: String, ext: String): Boolean = name == "copy" || when (ext) {
    "webm", "weba", "opus" -> name == "libopus"
    "ogg", "oga" -> name == "libopus" || name == "flac"
    "mp3" -> name == "libmp3lame"
    "flac" -> name == "flac"
    "aac", "m4a" -> name == "aac"
    "wav" -> name.startsWith("pcm_")
    else -> true
}
