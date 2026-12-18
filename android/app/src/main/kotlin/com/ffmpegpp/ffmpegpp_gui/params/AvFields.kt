package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.material3.*
import androidx.compose.runtime.Composable

@Composable
internal fun ParamForm.AvFields() {
    Section("视频", "Video")
    val video = videoEncoderName(text("video_codec"), text("gpu"))
    val devices = buildList {
        add("auto")
        if (video !in listOf("vp8_mediacodec", "vp9_mediacodec", "av1_mediacodec")) add("CPU")
        val android = editParam(editor, p, "gpu", "Android").paramString("video_codec")
        if (android in deviceVideoEncoders || android == "auto" && deviceVideoEncoders.isNotEmpty()) add("Android")
    }
    Choice("gpu", "编码设备", "Encoder device", devices,
        display = { if (it == "Android") "Android MediaCodec" else optionLabel(it) })
    Choice("video_codec", "视频编码器", "Video codec", listOf("auto") + supportedVideoCodecOptions() + "copy", value = video)
    if (text("video_codec") == "auto") Note(
        "自动选择编码器。WebM 需要设备支持 VP9、VP8 或 AV1 编码，其他容器默认使用 H.264。",
        "Auto uses VP9, VP8 or AV1 for WebM when available. Other containers default to H.264.")
    if (video.endsWith("_mediacodec") && video !in deviceVideoEncoders) Note(
        "此设备没有所选的 MediaCodec 编码器。", "This device does not provide the selected MediaCodec encoder.", true)
    if (text("video_codec") != "copy") {
        val mediaCodec = video.endsWith("_mediacodec") || text("gpu") == "Android"
        if (mediaCodec) Note(
            "MediaCodec 仅支持 8 位 NV12/YUV420P，默认输出 NV12；10 位源会转为 8 位并损失位深。默认码率为 8 Mbps。CRF 需要设备支持恒定质量模式。",
            "MediaCodec accepts 8-bit NV12/YUV420P and defaults to NV12. 10-bit sources are converted to 8-bit, reducing bit depth. The default bitrate is 8 Mbps. CRF requires device support for constant quality.",
        )
        Choice("rate_mode", "码率控制", "Rate control", listOf("keep", "crf", "bitrate"),
            display = { if (it == "bitrate") t("指定码率", "Bitrate") else optionLabel(it) })
        when (text("rate_mode")) {
            "bitrate" -> NumberField("video_bitrate", "视频码率 (kbps)", "Video bitrate (kbps)", 1, integer = true, fallback = 2000.0)
            "crf" -> NumberField("crf", "恒定质量 (CRF)", "Constant quality (CRF)", 0,
                crfLimit(text("video_codec")), integer = true, step = 1.0, fallback = 23.0)
        }
        if (!mediaCodec) Choice("preset", "编码速度预设", "Encoding preset",
            listOf("ultrafast", "superfast", "veryfast", "faster", "fast", "medium", "slow", "slower", "veryslow"))
        val formats = when {
            mediaCodec -> listOf("auto", "nv12", "yuv420p")
            video == "libx264rgb" -> listOf("auto", "rgb24", "bgr24")
            else -> listOf("auto", "yuv420p", "yuv422p", "yuv444p", "yuv420p10le", "yuv422p10le", "nv12", "p010le", "rgb24")
        }
        Choice("pix_fmt", "像素格式", "Pixel format", formats)
        Choice("resolution", "分辨率", "Resolution", listOf("original", "2160p", "1080p", "720p", "480p", "360p", "custom"))
        if (text("resolution") == "custom") {
            NumberField("resolution_w", "宽度 (px)", "Width (px)", 1, integer = true)
            NumberField("resolution_h", "高度 (px)", "Height (px)", 1, integer = true)
            if (p.optInt("resolution_w") % 2 != 0 || p.optInt("resolution_h") % 2 != 0)
                Note("部分编码器要求宽度和高度为偶数。", "Some encoders require even dimensions.", true)
        }
        Choice("fps", "输出帧率", "Frame rate", listOf("keep", "24", "25", "30", "48", "50", "60", "120", "custom"))
        if (text("fps") == "custom") NumberField("fps_value", "帧率 (fps)", "Frame rate (fps)", 0.001, 240)
    } else Note("复制流保留原始视频，画面调整需要重新编码。", "Stream copy preserves the video. Visual adjustments require encoding.")
    HorizontalDivider()
    Section("音频", "Audio")
    Choice("audio_codec", "音频编码器", "Audio codec", listOf("auto") + paramAudioCodecs + listOf("ac3", "eac3", "copy"))
    if (text("audio_codec") == "auto") Note("WebM 使用 Opus，其他视频容器使用 AAC。", "WebM uses Opus. Other video containers use AAC.")
    VorbisNote()
    if (text("audio_codec") != "copy") {
        BitrateFields(av = true)
        Choice("audio_channels", "声道布局", "Channels", listOf("keep", "1", "2", "6", "8"), display = {
            when (it) {
                "1" -> t("单声道", "Mono")
                "2" -> t("立体声", "Stereo")
                "6" -> "5.1"
                "8" -> "7.1"
                else -> optionLabel(it)
            }
        })
        SampleRateField()
    }
}

@Composable
private fun ParamForm.VorbisNote() {
    if (text("audio_codec") in listOf("vorbis", "libvorbis")) Note(
        "此版本不提供 Vorbis 编码，请选择 Opus 或复制兼容音轨。",
        "Vorbis encoding is unavailable. Choose Opus or copy a compatible track.", true)
}

@Composable
private fun ParamForm.BitrateFields(av: Boolean) {
    val key = if (av) "audio_bitrate_mode" else "bitrate_mode"
    val presets = if (av) listOf("default", "keep", "64", "96", "128", "160", "192", "256", "320", "512", "custom")
        else listOf("keep", "64", "96", "128", "192", "256", "320", "custom")
    val value = when (val mode = text(key)) {
        "", "preset" -> text("audio_bitrate").ifBlank { if (av) "default" else "keep" }
        else -> mode
    }
    Choice(key, "音频码率", "Audio bitrate", presets, value,
        display = { if (it.toIntOrNull() != null) "$it kbps" else optionLabel(it) })
    if (value == "custom") NumberField("audio_bitrate", "自定义码率 (kbps)", "Custom bitrate (kbps)", 1, integer = true)
}

@Composable
private fun ParamForm.SampleRateField() {
    Choice("sample_rate", "采样率", "Sample rate", listOf("keep", "22050", "44100", "48000", "96000"),
        value = text("sample_rate").ifBlank { "keep" },
        display = { if (it == "keep") optionLabel(it) else paramDecimal(it.toDouble() / 1000) + " kHz" })
}

@Composable
internal fun ParamForm.AudioFields() {
    when (editor) {
        "audioConvert", "extractAudio" -> {
            val extract = editor == "extractAudio"
            if (extract) {
                Choice("extract_mode", "提取范围", "Extract", listOf("full", "clip"), display = {
                    if (it == "full") t("完整音轨", "Full track") else t("截取片段", "Clip")
                })
                if (text("extract_mode") == "clip") TimeFields()
                val item = app.active
                if (item != null && (item.kind == "video" || item.kind == "audio")) {
                    val (start, end) = audioPreviewRange(p, item.projectSeconds)
                    ProjectAudioPreview(app, item, start, end)
                }
            }
            val formats = listOf("m4a", "mp3", "ogg", "opus", "webm", "flac", "wav")
            Choice("output_format", "输出格式", "Output format", if (extract) formats else formats + "aac")
            val codecs = paramAudioCodecs.filter { compatibleAudioCodec(it, text("output_format")) }
            Choice("audio_codec", "音频编码器", "Audio codec", if (extract) listOf("copy") + codecs else codecs)
            VorbisNote()
            if (text("audio_codec") == "copy") Note("复制流要求源编码与输出容器兼容。", "Stream copy requires a compatible output container.")
        }
        "audioQuality" -> { BitrateFields(av = false); SampleRateField() }
        "audioSpeed" -> NumberField("atempo", "播放速度 (×)", "Playback speed (×)", 0.5, 4, step = 0.05,
            presets = listOf(0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4))
        "audioVolume" -> NumberField("volume_db", "增益 (dB)", "Gain (dB)", -30, 30, step = 0.5,
            presets = listOf(-10, -5, -3, 0, 3, 5, 10))
        "audioCompressor" -> {
            NumberField("threshold", "阈值 (dB)", "Threshold (dB)", -60, 0, step = 0.5)
            NumberField("ratio", "压缩比 (:1)", "Ratio (:1)", 1, 20, step = 0.5)
            NumberField("attack", "启动 (ms)", "Attack (ms)", 0.1, 200, step = 0.1)
            NumberField("release", "释放 (ms)", "Release (ms)", 10, 1000, step = 10.0)
            NumberField("makeup", "增益补偿 (×)", "Makeup gain (×)", 1, 16, step = 0.5)
            NumberField("knee", "拐点", "Knee", 1, 10, step = 0.5)
        }
        "audioMetadata" -> {
            Toggle("remove_cover", "移除已有封面", "Remove existing cover")
            if (!p.optBoolean("remove_cover")) {
                FileField("cover_path", "嵌入封面图片", "Embed cover art", images = true)
                if (text("cover_path").isNotBlank()) AssetPreview(text("cover_path"))
            }
            Toggle("remove_lyrics", "移除已有歌词", "Remove existing lyrics")
            if (!p.optBoolean("remove_lyrics")) FileField("lyrics_path", "嵌入歌词 (LRC / TXT / SRT)", "Embed lyrics (LRC / TXT / SRT)")
        }
        "audioNoiseGate" -> {
            NumberField("threshold_db", "阈值 (dB)", "Threshold (dB)", -80, 0, step = 1.0)
            NumberField("ratio", "压缩比 (:1)", "Ratio (:1)", 1, 20, step = 0.5)
            NumberField("attack", "启动 (ms)", "Attack (ms)", 0.01, 500, step = 0.01)
            NumberField("release", "释放 (ms)", "Release (ms)", 10, 2000, step = 10.0)
        }
        "audioDenoise" -> {
            NumberField("noise_reduction", "降噪量 (dB)", "Noise reduction (dB)", 0.01, 40, step = 0.01)
            NumberField("noise_floor", "底噪 (dB)", "Noise floor (dB)", -80, -20, step = 1.0)
        }
        "audioNormalize" -> {
            NumberField("target_i", "目标响度 (LUFS)", "Integrated loudness (LUFS)", -70, -5, step = 0.5)
            NumberField("target_tp", "真峰值 (dBTP)", "True peak (dBTP)", -9, 0, step = 0.25)
            NumberField("target_lra", "响度范围 (LU)", "Loudness range (LU)", 1, 50, step = 0.5)
        }
        "audioEqualizer" -> {
            NumberField("bass_db", "低频 (dB)", "Bass (dB)", -12, 12, step = 0.5)
            NumberField("mid_db", "中频 (dB)", "Midrange (dB)", -12, 12, step = 0.5)
            NumberField("treble_db", "高频 (dB)", "Treble (dB)", -12, 12, step = 0.5)
        }
        "audioSilenceTrim" -> {
            Choice("mode", "裁剪位置", "Trim silence", listOf("both", "leading", "trailing"), display = {
                when (it) {
                    "leading" -> t("仅开头", "Leading only")
                    "trailing" -> t("仅结尾", "Trailing only")
                    else -> t("首尾", "Both ends")
                }
            })
            NumberField("threshold_db", "静音阈值 (dB)", "Silence threshold (dB)", -60, -20, step = 1.0)
            NumberField("min_duration", "最短持续时间 (s)", "Minimum duration (s)", 0, 5, step = 0.05)
        }
        "audioSpectrum", "audioWaveform" -> {
            NumberField("width", "宽度 (px)", "Width (px)", 64, 4096, integer = true)
            NumberField("height", "高度 (px)", "Height (px)", 64, 4096, integer = true)
            Choice("output_format", "图片格式", "Image format", listOf("png", "jpg", "webp"))
            Text(text("width") + " × " + text("height") + " px · " + optionLabel(text("output_format")),
                color = MaterialTheme.colorScheme.primary)
        }
        "audioReverse" -> Note("整段音频将倒序播放。长音频会占用较多内存。", "Reverses the entire track. Long tracks require more memory.")
    }
}

@Composable
internal fun ParamForm.FadeFields() {
    NumberField("fade_in", "淡入时长 (s)", "Fade in (s)", 0, 60, step = 0.5)
    NumberField("fade_out", "淡出时长 (s)", "Fade out (s)", 0, 60, step = 0.5)
    if (number("fade_out") > 0) {
        NumberField("fade_out_start", "淡出起点 (s)", "Fade-out start (s)", 0, 86400)
        if (editor == "audioFade") Note("从音轨起点计时，填 0 立即淡出。", "Seconds from track start. Use 0 to fade out immediately.")
        else Note("填 0 自动从结尾倒推。", "Use 0 to time the fade from the end.")
    }
    if (editor == "audioFade") {
        val curves = mapOf("tri" to t("线性", "Linear"), "qsin" to t("正弦", "Sine"), "exp" to t("指数", "Exponential"),
            "log" to t("对数", "Logarithmic"), "par" to t("抛物线", "Parabola"), "qua" to t("二次", "Quadratic"),
            "cbr" to t("三次", "Cubic"), "squ" to t("平方根", "Square root"))
        Choice("curve", "淡变曲线", "Fade curve", curves.keys.toList(), display = { curves.getValue(it) })
    }
}
