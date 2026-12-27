package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.pow

internal fun audioDefaults(ext: String): JSONObject {
    val codec = when (ext) {
        "mp3" -> "libmp3lame"
        "ogg", "oga", "weba" -> "libopus"
        "flac" -> "flac"
        "wav" -> "pcm_s16le"
        "opus", "webm" -> "libopus"
        "ac3" -> "ac3"
        "wma" -> "wmav2"
        else -> "aac"
    }
    return mediaJson("video_codec" to "none", "audio_codec" to codec, "overwrite" to true)
}

internal fun audioOptions(op: String, p: JSONObject, ext: String): JSONObject {
    val options = audioDefaults(ext)
    fun number(key: String, default: Double, min: Double, max: Double, digits: Int = 2) =
        p.graphNumber(key, default, min, max).fixed(digits)
    val filters = JSONArray()
    when (op) {
        "extractAudio" -> {
            options.put("audio_codec", requireSupportedAudioCodec(p.graphText("audio_codec", "copy"), ext))
            if (requireNotNull(p.audioExtractionMode()) { "未知音频提取模式 / Unknown audio extraction mode" } == "clip") {
                val start = p.graphSeconds("start_time") ?: 0.0
                val end = p.graphSeconds("end_time")
                require(end == null || end > start) { "提取音频时间范围无效 / Invalid audio interval" }
                options.put("start_time", start)
                if (end != null) options.put("end_time", end)
            }
        }
        "audioConvert", "audioQuality" -> {
            if (op == "audioConvert" && p.graphText("audio_codec").isNotBlank())
                options.put("audio_codec", requireSupportedAudioCodec(p.graphText("audio_codec"), ext))
            if (p.optInt("sample_rate") > 0) options.put("sample_rate", p.optInt("sample_rate"))
            if (p.optInt("audio_bitrate") > 0 && options.graphText("audio_codec") !in setOf("flac", "pcm_s16le", "copy")) {
                options.put("audio_bitrate", p.optInt("audio_bitrate"))
            }
            if (op == "audioQuality" && !options.has("sample_rate") && !options.has("audio_bitrate")) {
                options.put("audio_codec", "copy")
            }
        }
        "audioSpeed" -> filters.put(tempoChain(p.optDouble("atempo", 1.0)))
        "audioVolume" -> filters.put("volume=${p.graphNumber("volume_db", 0.0, -100.0, 100.0)}dB")
        "audioReverse" -> filters.put("areverse").put("asetpts=PTS-STARTPTS")
        "audioEqualizer" -> for ((key, frequency) in listOf("bass_db" to 100, "mid_db" to 1000, "treble_db" to 8000)) {
            filters.put("equalizer=f=$frequency:t=o:w=1:g=${number(key, 0.0, -12.0, 12.0)}")
        }
        "audioCompressor" -> {
            val threshold = number("threshold", -20.0, -60.0, 0.0)
            val ratio = number("ratio", 3.0, 1.0, 20.0)
            val attack = number("attack", 10.0, 0.01, 2000.0)
            val release = number("release", 100.0, 0.01, 9000.0)
            val makeup = number("makeup", 4.0, 1.0, 64.0)
            val knee = number("knee", 2.8, 1.0, 8.0)
            filters.put("acompressor=threshold=${threshold}dB:ratio=$ratio:attack=$attack:release=$release:makeup=$makeup:knee=$knee")
        }
        "audioFade" -> {
            val fadeIn = p.graphNumber("fade_in", 0.0, 0.0, 600.0)
            val fadeOut = p.graphNumber("fade_out", 0.0, 0.0, 600.0)
            val start = number("fade_out_start", 0.0, 0.0, 86400.0)
            val curve = p.graphText("curve").takeIf { it in setOf("tri", "qsin", "exp", "log", "par", "qua", "cbr", "squ") } ?: "tri"
            if (fadeIn > 0) filters.put("afade=t=in:st=0:d=${fadeIn.fixed(2)}:curve=$curve")
            if (fadeOut > 0) filters.put("afade=t=out:st=$start:d=${fadeOut.fixed(2)}:curve=$curve")
        }
        "audioNormalize" -> {
            val target = number("target_i", -16.0, -70.0, -5.0, 1)
            val peak = number("target_tp", -1.5, -9.0, 0.0, 1)
            val range = number("target_lra", 11.0, 1.0, 50.0, 1)
            filters.put("loudnorm=I=$target:TP=$peak:LRA=$range")
        }
        "audioNoiseGate" -> {
            val threshold = 10.0.pow(p.graphNumber("threshold_db", -30.0, -80.0, 0.0) / 20.0).fixed(4)
            val ratio = number("ratio", 2.0, 1.0, 20.0, 1)
            val attack = number("attack", 20.0, 0.01, 2000.0)
            val release = number("release", 250.0, 0.01, 9000.0)
            filters.put("agate=threshold=$threshold:ratio=$ratio:attack=$attack:release=$release")
        }
        "audioDenoise" -> {
            val reduction = number("noise_reduction", 12.0, 0.01, 97.0)
            val floor = number("noise_floor", -30.0, -80.0, -20.0, 0)
            filters.put("afftdn=nr=$reduction:nf=$floor")
        }
        "audioSilenceTrim" -> {
            val mode = p.graphText("mode", "both")
            val threshold = number("threshold_db", -40.0, -60.0, -20.0, 1) + "dB"
            val duration = number("min_duration", 0.1, 0.0, 10.0)
            val parts = buildList {
                if (mode != "trailing") add("start_periods=1:start_threshold=$threshold:start_silence=$duration")
                if (mode != "leading") add("stop_periods=-1:stop_threshold=$threshold:stop_silence=$duration")
            }
            filters.put("silenceremove=${parts.joinToString(":")}")
        }
        else -> throw IllegalArgumentException("不支持的音频操作 / Unknown audio operation: $op")
    }
    if (filters.length() != 0) options.put("af_filters", filters)
    return options
}
