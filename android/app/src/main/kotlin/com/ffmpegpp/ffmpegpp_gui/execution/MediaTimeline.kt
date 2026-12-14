package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONObject
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

private const val BUFFER_LIMIT = 256 * 1024 * 1024

private fun JSONObject.decimal(key: String) = optDouble(key, Double.NaN).takeIf { it.isFinite() }

private fun JSONObject.ratio(key: String): Double? {
    val text = graphText(key)
    val a = text.substringBefore('/').toDoubleOrNull() ?: return null
    val b = text.substringAfter('/', "").toDoubleOrNull() ?: return null
    return (a / b).takeIf { it.isFinite() && it > 0 }
}

private class Track(val info: JSONObject) {
    val id = info.optInt("index")
    val type = info.graphText("codec_type")
    val start = info.decimal("start_time") ?: 0.0
    val duration = (info.decimal("duration") ?: info.decimal("duration_ts")?.let { ticks ->
        info.ratio("time_base")?.times(ticks)
    } ?: info.optJSONObject("tags")?.let { tags ->
        val stamp = if (tags.has("DURATION")) "DURATION" else "duration"
        runCatching { tags.graphSeconds(stamp)?.minus(start) }.getOrNull()
    })?.takeIf { it > 0 && it.isFinite() }

    fun memory(formatDuration: Double): Double {
        val length = max(formatDuration, duration ?: 0.0)
        require(length > 0) { "无法确定时长，无法估算内存 / Missing duration" }
        if (type == "audio") {
            val rate = info.optInt("sample_rate")
            val channels = info.optInt("channels")
            require(rate > 0 && channels > 0) { "无法确定音频格式 / Unknown audio format" }
            return length * rate * channels * 8
        }
        val width = info.optInt("width")
        val height = info.optInt("height")
        val format = info.graphText("pix_fmt")
        val bytes = when {
            "rgb" in format || "gbr" in format || "bgra" in format -> 4.0
            "444" in format -> 3.0
            "422" in format -> 2.0
            "420" in format || format in setOf("nv12", "nv21", "p010le") -> 1.5
            "gray" in format -> 1.0
            else -> throw IllegalArgumentException("无法估算视频像素大小 / Unknown pixel format: $format")
        }
        val depth = when {
            "f32" in format -> 4
            Regex("10|12|14|16").containsMatchIn(format) -> 2
            else -> 1
        }
        val fps = info.ratio("avg_frame_rate") ?: info.ratio("r_frame_rate") ?: 0.0
        val frames = max(info.decimal("nb_frames") ?: 0.0, ceil(fps * length))
        require(width > 0 && height > 0 && frames > 0) { "无法确定视频尺寸或帧数 / Missing video dimensions or frame count" }
        return bytes * depth * width * height * frames * 2
    }
}

/** Probe the actual intermediate, since transformations before this step can change duration and offsets. */
internal class MediaTimeline(probe: JSONObject) {
    private val streams = probe.graphArray("streams")
    private val tracks = List(streams.length()) { Track(streams.getJSONObject(it)) }
    private val audio = tracks.filter { it.type == "audio" }
    private val video = tracks.firstOrNull { it.type == "video" }
    private val format = probe.optJSONObject("format")
    private val formatStart = format?.decimal("start_time") ?: 0.0
    val duration = format?.decimal("duration") ?: video?.duration ?: audio.firstOrNull()?.duration ?: 0.0
    val width = video?.info?.optInt("width") ?: 0
    val height = video?.info?.optInt("height") ?: 0

    private fun checkMemory(selected: List<Track>) {
        val bytes = selected.sumOf { it.memory(duration) }
        require(bytes.isFinite() && bytes > 0 && bytes <= BUFFER_LIMIT) {
            "预计缓存超过 256 MiB，请缩短素材或降低分辨率 / Buffer over 256 MiB. Trim or downscale first."
        }
    }

    fun visualization(p: JSONObject, waveform: Boolean, ext: String, input: String, output: String): List<String> {
        require(audio.isNotEmpty()) { "没有音轨 / No audio stream" }
        checkMemory(audio.take(1))
        val w = p.graphNumber("width", 1280.0, 64.0, 4096.0).toInt()
        val h = p.graphNumber("height", 720.0, 64.0, 4096.0).toInt()
        val filter = if (waveform) "showwavespic=s=${w}x$h:colors=0x4cc9f0:draw=full"
            else "showspectrumpic=s=${w}x$h:legend=disabled:scale=log"
        return buildList {
            addAll(listOf("-i", input, "-filter_complex", "[0:a:0]$filter,format=rgb24[image]", "-map", "[image]",
                "-frames:v", "1", "-an", "-sn"))
            when (ext) {
                "jpg" -> addAll(listOf("-c:v", "mjpeg", "-q:v", "2", "-pix_fmt", "yuvj444p"))
                "webp" -> addAll(listOf("-c:v", "libwebp", "-quality", "90"))
                else -> addAll(listOf("-c:v", "png"))
            }
            addAll(listOf("-f", "image2", "-update", "1", "-threads:v", "1", output))
        }
    }

    fun videoArguments(
        p: JSONObject, reverse: Boolean, ext: String, input: String, output: String,
        hardware: Set<String> = deviceVideoEncoders,
    ): List<String> {
        val v = requireNotNull(video) { "没有视频流 / No video stream" }
        return buildList {
            addAll(listOf("-i", input))
            var constantRate: String? = null
            if (reverse) {
                val selected = listOf(v) + audio
                checkMemory(selected)
                require(selected.all { it.duration != null }) { "无法确定每条流的时长 / Missing stream durations" }
                val end = selected.maxOf { it.start + it.duration!! }
                // Some FFmpeg versions drop the final frame duration through reverse + setpts.
                // Never synthesize leading frames on a delayed track, or impose CFR on VFR input.
                val rate = v.info.ratio("avg_frame_rate")
                if (rate != null && rate == v.info.ratio("r_frame_rate") && v.start + v.duration!! == end &&
                    kotlin.math.abs(v.duration * rate - v.info.optLong("nb_frames", -1)) < 0.001) {
                    constantRate = v.info.graphText("avg_frame_rate")
                }
                val chains = selected.mapIndexed { i, stream ->
                    val label = if (i == 0) "v" else "a${i - 1}"
                    val filters = if (i == 0) "reverse,setpts" else "areverse,asetpts"
                    val delay = max(0.0, end - stream.start - stream.duration!!).fixed(6)
                    "[0:${stream.id}]$filters=PTS-STARTPTS+$delay/TB[$label]"
                }
                addAll(listOf("-filter_complex", chains.joinToString(";"), "-map", "[v]"))
                for (i in audio.indices) addAll(listOf("-map", "[a$i]"))
                addAll(listOf("-map_metadata", "0", "-map_chapters", "-1"))
                for (i in audio.indices) addAll(listOf("-map_metadata:s:a:$i", "0:s:a:$i"))
            } else {
                addAll(listOf("-map", "0:v:0", "-map", "0:a?", "-map_metadata", "0"))
                val length = v.duration ?: Double.POSITIVE_INFINITY
                val start = max(0.0, v.start - formatStart)
                val fadeIn = min(length, p.graphNumber("fade_in", 2.0, 0.0, 60.0))
                val fadeOut = min(length, p.graphNumber("fade_out", 2.0, 0.0, 60.0))
                val explicit = p.graphNumber("fade_out_start", 0.0, 0.0, 86400.0)
                val outStart = if (explicit > 0.0) explicit else length - fadeOut
                require(fadeOut <= 0 || outStart.isFinite()) { "请指定淡出开始时间 / Specify fade-out start" }
                val filters = buildList {
                    if (fadeIn > 0) add("fade=t=in:st=${start.fixed(3)}:d=${fadeIn.fixed(3)}")
                    if (fadeOut > 0) add("fade=t=out:st=${(outStart + start).fixed(3)}:d=${fadeOut.fixed(3)}")
                }
                if (filters.isNotEmpty()) addAll(listOf("-vf", filters.joinToString(",")))
            }
            if (ext == "webm") {
                val options = videoDefaults(ext, p, hardware)
                require(options.graphText("video_codec") != "copy" && options.graphText("audio_codec") != "copy") {
                    "倒放和淡出需要重新编码 / Reverse and fade require re-encoding"
                }
                addAll(listOf("-c:v", options.getString("video_codec"), "-b:v", "8M", "-pix_fmt", "nv12",
                    "-threads:v", "1", "-c:a", options.getString("audio_codec")))
            } else {
                val pix = v.info.graphText("pix_fmt")
                val format = if (Regex("10|12|14|16").containsMatchIn(pix)) {
                    if (pix.startsWith("yuv")) pix else "yuv444p10le"
                } else "yuv420p"
                addAll(listOf("-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", format,
                    "-threads:v", "1", "-c:a", "aac"))
            }
            if (constantRate != null) addAll(listOf("-r", constantRate, "-fps_mode", "cfr", output))
            else addAll(listOf("-fps_mode", "passthrough", output))
        }
    }
}
