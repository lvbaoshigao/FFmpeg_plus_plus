package com.ffmpegpp.ffmpegpp_gui

import android.content.Context
import android.system.Os
import android.system.OsConstants
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

private val localSessions = ConcurrentHashMap<String, LocalSession>()

/** Returns false when the request belongs to the native service or the plugin runtime. */
fun controlLocalMedia(taskId: String, action: String): Boolean = localSessions[taskId]?.control(action) ?: false

suspend fun runLocalMedia(
    context: Context, call: MediaCall, taskId: String, onEvent: (JSONObject) -> Unit,
): JSONObject {
    val dir = File(context.applicationInfo.nativeLibraryDir)
    return executeMediaTools(File(dir, "libffmpeg.so"), File(dir, "libffprobe.so"), call, taskId, onEvent)
}

internal suspend fun executeMediaTools(
    ffmpeg: File, ffprobe: File, call: MediaCall, taskId: String, onEvent: (JSONObject) -> Unit,
): JSONObject = withContext(Dispatchers.IO) {
    require(call.action == "local_ffmpeg") { "Expected a local media call" }
    val session = LocalSession(taskId, onEvent)
    check(localSessions.putIfAbsent(taskId, session) == null) { "任务正在执行 / Task already running: $taskId" }
    try {
        val bounded = call.params.graphText("operation") in setOf("videoReverse", "audioWaveform", "audioSpectrum")
        withTimeoutOrNull(if (bounded) 600_000L else 86_400_000L) {
            suspendCancellableCoroutine { continuation ->
                continuation.invokeOnCancellation { session.control("cancel") }
                try {
                    continuation.resume(session.execute(ffmpeg, ffprobe, call.params, bounded))
                } catch (e: Exception) {
                    continuation.resumeWithException(e)
                }
            }
        } ?: error("本地处理超时 / Local media processing timed out")
    } finally {
        localSessions.remove(taskId, session)
    }
}

private class LocalSession(val id: String, val onEvent: (JSONObject) -> Unit) {
    private var process: Process? = null
    private var pid = 0
    @Volatile private var pauseLatch: CountDownLatch? = null
    @Volatile private var cancelled = false

    @Synchronized
    fun control(action: String): Boolean {
        when (action) {
            "cancel" -> {
                cancelled = true
                pauseLatch?.countDown()
                process?.destroyForcibly()
            }
            "pause", "resume" -> {
                val pause = action == "pause"
                if (pid > 0 && process?.isAlive == true) {
                    val sent = runCatching { Os.kill(pid, if (pause) OsConstants.SIGSTOP else OsConstants.SIGCONT) }
                    if (sent.isFailure) return false
                }
                if (pause) {
                    if (pauseLatch == null) pauseLatch = CountDownLatch(1)
                } else {
                    pauseLatch?.countDown()
                    pauseLatch = null
                }
            }
            else -> return false
        }
        return true
    }

    private fun checkActive() {
        if (cancelled) throw CancellationException("任务已取消 / Task cancelled")
    }

    private fun progress(percent: Double, speed: String = "") {
        onEvent(mediaJson("type" to "progress", "task_id" to id, "progress" to percent, "speed" to speed))
    }

    // Android's public Process API does not supply pid() on older releases. A fixed launcher
    // reports its PID then execs the bundled tool in place. All data stays in positional argv.
    private fun process(binary: File, args: List<String>, line: (String) -> Unit) {
        checkActive()
        require(binary.isFile && binary.canExecute()) { "无法运行内置工具 / Cannot run ${binary.name}" }
        val launcher = if (File("/system/bin/sh").isFile) "/system/bin/sh" else "/bin/sh"
        val command = listOf(launcher, "-c", "echo \$\$; exec \"\$@\"", "ffpp", binary.absolutePath) + args
        val child = ProcessBuilder(command).redirectErrorStream(true).start()
        try {
            synchronized(this) {
                process = child
                checkActive()
            }
            val tail = ArrayDeque<String>()
            child.inputStream.bufferedReader().use { reader ->
                val childId = reader.readLine()?.toIntOrNull() ?: error("无法启动处理进程 / Cannot start process")
                synchronized(this) {
                    checkActive()
                    pid = childId
                    if (pauseLatch != null) check(control("pause")) { "无法暂停子进程 / Cannot pause process" }
                }
                while (true) {
                    val text = reader.readLine() ?: break
                    checkActive()
                    line(text)
                    if (tail.size == 8) tail.removeFirst()
                    tail.addLast(text.takeLast(500))
                }
            }
            val code = child.waitFor()
            checkActive()
            check(code == 0) { "${binary.name} ($code) ${tail.joinToString("\n")}" }
        } finally {
            synchronized(this) {
                process = null
                pid = 0
            }
            if (child.isAlive) child.destroyForcibly()
        }
    }

    private fun probe(binary: File, input: File): MediaTimeline {
        val text = StringBuilder()
        val entries = "stream=index,codec_type,start_time,duration,duration_ts,time_base,avg_frame_rate,r_frame_rate," +
            "nb_frames,width,height,pix_fmt,sample_rate,channels:stream_tags=DURATION:format=duration,start_time"
        process(binary, listOf("-v", "error", "-show_entries", entries, "-of", "json", input.absolutePath)) { line ->
            require(text.length + line.length <= 1024 * 1024) { "探测数据过大 / Probe response too large" }
            text.append(line).append('\n')
        }
        return MediaTimeline(JSONObject(text.toString()))
    }

    fun execute(ffmpeg: File, ffprobe: File, params: JSONObject, bounded: Boolean): JSONObject {
        val input = File(params.getString("input")).absoluteFile
        val output = File(params.getString("output")).absoluteFile
        val op = params.getString("operation")
        val options = params.getJSONObject("options")
        val ext = params.getString("extension")
        require(input.exists() && input.canonicalFile != output.canonicalFile) { "输入不存在或路径冲突 / Invalid input: $input" }
        require(ext.matches(Regex("[a-z0-9]{1,12}"))) { "无效媒体格式 / Invalid media extension" }
        val sequence = input.isDirectory && op.startsWith("image")
        val directory = sequence || op == "frame"
        val parent = if (directory) output else output.parentFile!!
        check(parent.isDirectory || parent.mkdirs()) { "无法创建输出目录 / Cannot create $parent" }
        val destination = if (directory) File(output, "frame_%06d.$ext").path else output.path
        val sample = if (sequence) requireNotNull(input.listFiles()?.firstOrNull { it.isFile }) {
            "帧目录为空 / Empty frame directory"
        } else input
        val timeline by lazy { probe(ffprobe, sample) }
        val source = if (sequence) File(input, "frame_%06d.${sample.extension}").path else input.path
        progress(0.0)
        if (op == "copy") {
            copyFile(input, output)
        } else {
            val args = when (op) {
                "frame" -> frameArguments(options, source, destination)
                "audioSpectrum", "audioWaveform" -> timeline.visualization(options, op == "audioWaveform", ext, source, destination)
                "videoReverse", "videoFade" -> timeline.videoArguments(options, op == "videoReverse", ext, source, destination)
                "audioMetadata" -> metadataArguments(options, source, destination)
                else -> {
                    val dimensions = op == "imageCrop" || op == "imageScale" && options.graphText("scale_mode") == "absolute"
                    imageArguments(op, options, ext, source, destination,
                        if (dimensions) timeline.width else 0, if (dimensions) timeline.height else 0, sequence)
                }
            }
            val duration = if (op.startsWith("video") || op in setOf("audioSpectrum", "audioWaveform", "frame")) {
                if (op == "frame" && options.graphText("extract_mode") == "range") {
                    (options.graphSeconds("range_end") ?: timeline.duration) - (options.graphSeconds("range_start") ?: 0.0)
                } else timeline.duration
            } else 0.0
            val flags = listOf("-hide_banner", "-nostdin", "-loglevel", "error", "-y", "-progress", "pipe:1", "-nostats")
            var elapsed = 0.0
            var speed = ""
            process(ffmpeg, flags + args) { text ->
                when (text.substringBefore('=')) {
                    "out_time_us" -> elapsed = (text.substringAfter('=').toDoubleOrNull() ?: 0.0) / 1_000_000.0
                    "speed" -> speed = text.substringAfter('=').trim()
                    "progress" -> {
                        if (bounded) check(output.length() <= 512L * 1024 * 1024) { "输出超过 512 MiB / Output too large" }
                        if (duration > 0) progress((elapsed * 100 / duration).coerceIn(0.0, 99.0), speed)
                    }
                }
            }
        }
        checkActive()
        check(if (directory) output.listFiles()?.any { it.isFile && it.length() > 0 } == true else output.length() > 0) {
            "未生成有效输出 / Missing or empty output: $output"
        }
        progress(100.0)
        return mediaJson("type" to "result", "id" to id, "success" to true,
            "data" to mediaJson("output_path" to output.path))
    }

    private fun copyFile(input: File, output: File) {
        input.inputStream().use { src ->
            output.outputStream().use { dest ->
                val buffer = ByteArray(128 * 1024)
                val length = input.length().coerceAtLeast(1)
                var written = 0L
                var lastPercent = 0
                while (true) {
                    pauseLatch?.await()
                    checkActive()
                    val size = src.read(buffer)
                    if (size < 0) break
                    dest.write(buffer, 0, size)
                    written += size
                    val percent = (written * 100.0 / length).toInt()
                    if (percent > lastPercent) progress(percent.toDouble())
                    lastPercent = percent
                }
            }
        }
    }
}

private fun metadataArguments(p: JSONObject, input: String, output: String): List<String> = buildList {
    val lyrics = File(p.getString("lyrics_path"))
    val limit = 16 * 1024
    require(lyrics.isFile && lyrics.length() <= limit) { "歌词文件不存在或超过 16 KiB / Missing or oversized lyrics" }
    val data = ByteArray(limit + 1)
    var count = 0
    lyrics.inputStream().use { stream ->
        while (count <= limit) {
            val read = stream.read(data, count, data.size - count)
            if (read < 0) break
            count += read
        }
    }
    require(count <= limit) { "歌词文件超过 16 KiB / Lyrics too large" }
    val text = String(data, 0, count, Charsets.UTF_8)
    addAll(listOf("-i", input))
    val cover = p.graphText("cover_path")
    if (cover.isNotBlank() && !p.optBoolean("remove_cover")) {
        addAll(listOf("-i", File(cover).absolutePath, "-map", "0:a", "-map", "1:v", "-disposition:v:0", "attached_pic"))
    } else addAll(listOf("-map", if (p.optBoolean("remove_cover")) "0:a" else "0"))
    addAll(listOf("-map_metadata", "0", "-c", "copy", "-metadata", "lyrics=$text", output))
}
