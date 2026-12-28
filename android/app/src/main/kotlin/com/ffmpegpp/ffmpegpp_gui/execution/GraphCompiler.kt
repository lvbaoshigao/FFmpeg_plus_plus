package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** The queue owns workDir and publishes every terminal, including individual loop iterations. */
data class MediaCall(
    val action: String,
    val params: JSONObject,
    val terminal: Boolean = false,
    val retries: Int = 0,
    val errorPolicy: String = "stop",
    val outputDir: String = "",
)

internal fun isImageSequencePath(path: String): Boolean = projectMediaKind(path, null) == "image"

/** Resolves a frame directory only after its producer has finished. */
fun resolveMediaParams(call: MediaCall): JSONObject {
    if (call.action != "image_sequence" && call.action != "concat") return call.params
    val paths = call.params.graphArray("files").graphStrings()
    val expanded = paths.flatMap { path ->
        val file = File(path)
        if (!file.isDirectory) listOf(path) else {
            val children = file.listFiles()?.filter { it.isFile }?.sortedBy { it.name }
            require(!children.isNullOrEmpty()) { "合并目录中没有文件 / No files in $path" }
            children.map { it.path }
        }
    }
    if (call.action == "image_sequence") {
        val invalid = expanded.firstOrNull { !isImageSequencePath(it) }
        require(invalid == null) { "图片序列包含非图片文件 / Expected an image in sequence: $invalid" }
    }
    return if (expanded == paths) call.params else JSONObject(call.params.toString()).put("files", JSONArray(expanded))
}

fun compileGraph(item: MediaItem, output: File, workDir: File): List<MediaCall> {
    require(item.path.isNotBlank() && output.name.isNotBlank()) { "输入或输出路径为空 / Empty input or output" }
    val paths = executionPaths(item.graph, item.kind)
    val compiler = GraphCompiler(item, output, workDir)
    if (paths.isEmpty()) compiler.defaultCall() else paths.forEach(compiler::compile)
    return compiler.calls
}

internal fun mediaJson(vararg fields: Pair<String, Any?>): JSONObject = JSONObject().apply {
    fields.forEach { (key, value) -> if (value != null) put(key, value) }
}

private val mergeable = setOf("avProcess", "speed", "subtitle")
private val extension = Regex("[a-zA-Z0-9]{1,12}")
private val invalidName = Regex("""[\\/:*?"<>|%\p{Cntrl}]""")

private fun checkedExtension(value: String): String {
    val ext = value.trim().removePrefix(".").lowercase()
    require(extension.matches(ext)) { "输出格式无效 / Invalid output extension: $value" }
    return ext
}

private fun String.cleanName(): String = replace(invalidName, "_").trim().trim('.').take(72).ifBlank { "output" }

private fun defaultExtension(kind: String) = when (kind) {
    "audio" -> "wav"
    "image" -> "png"
    else -> "mkv"
}

private data class Product(
    val file: File, val kind: String, val ext: String, val audioCodec: String, val videoCodec: String, val directory: Boolean = false,
)

/** Resolve stream-copy containers before the downstream file names are allocated. */
internal fun audioContainer(codec: String, requested: String): String {
    val compatible = when (codec.lowercase()) {
        "aac", "libfdk_aac" -> listOf("m4a", "mp4", "mkv", "mov", "mka")
        "mp3", "libmp3lame" -> listOf("mp3", "mkv", "mka")
        "flac" -> listOf("flac", "mkv", "mka", "ogg")
        "vorbis", "libvorbis", "opus", "libopus" -> listOf("ogg", "mkv", "mka", "webm")
        "pcm_s16le" -> listOf("wav", "mkv", "mka")
        "ac3", "eac3" -> listOf("mka", "mkv", "mp4", "mov")
        "dts", "truehd" -> listOf("mka", "mkv")
        else -> listOf("mka")
    }
    return if (requested in compatible) requested else compatible.first()
}

internal fun compressedImageExtension(input: String, format: String?): String = when (format) {
    null, "keep", "" -> input.takeIf { it in setOf("jpeg", "jpg", "webp", "png") } ?: "jpg"
    "jpeg" -> "jpg"
    else -> format
}

/** Keep track of the intermediate streams as well as the source. Copy does not require an encoder. */
private fun MediaCall.product(input: Product, file: File, kind: String, ext: String, directory: Boolean): Product {
    val options = params.optJSONObject(if (action == "subtitle") "video_options" else "options")
    val localVideo = action == "local_ffmpeg" && params.graphText("operation") in listOf("videoReverse", "videoFade")
    val unknown = action == "plugin_node" || action == "media_compress"
    val video = when {
        kind != "video" || unknown -> ""
        localVideo && ext != "webm" -> "h264"
        else -> options?.graphText("video_codec")?.takeUnless { it == "copy" || it.isBlank() } ?: input.videoCodec
    }
    val audio = when {
        kind == "image" || unknown -> ""
        action == "image_sequence" || input.audioCodec == "N/A" -> "N/A"
        localVideo -> if (ext == "webm") "libopus" else "aac"
        else -> options?.graphText("audio_codec")?.takeUnless { it == "copy" || it.isBlank() } ?: input.audioCodec
    }
    if (ext == "webm") {
        require(video.substringBefore('_').lowercase() in listOf("", "vp8", "vp9", "av1")) {
            "WebM 不能复制 $video 视频流，请重新编码 / Cannot copy $video to WebM. Select a video encoder."
        }
        require(audio.lowercase() in listOf("", "n/a", "vorbis", "libvorbis", "opus", "libopus")) {
            "WebM 不能复制 $audio 音轨，请选择 Opus / Cannot copy $audio audio to WebM. Choose Opus."
        }
    }
    return Product(file, kind, ext, audio, video, directory)
}

private class GraphCompiler(val item: MediaItem, val output: File, val workDir: File) {
    val calls = mutableListOf<MediaCall>()
    private val source = File(item.path)
    private val initial = Product(source, item.kind, source.extension.ifEmpty { File(item.name).extension }.lowercase(),
        item.info.graphText("audio_codec"), item.info.graphText("codec", item.info.graphText("video_codec")))
    private val reserved = hashSetOf(source.absoluteFile.normalize().path)
    private val nextSuffix = hashMapOf<String, Int>()
    private val salt = UUID.randomUUID().toString()
    private var textBudget = 8 * 1024 * 1024
    private var valueBudget = 1_000_000
    private val containerIndex = item.info.optInt("container_index", 0)

    private fun selected(node: ExecutionNode): Boolean {
        if (containerIndex < 1 || node.params.graphText("container_file_select") != "select") return true
        return node.params.graphText("container_selected_indices").split(',', '，').any { raw ->
            val part = raw.trim()
            val start = part.substringBefore('-').trim().toIntOrNull() ?: return@any false
            val end = part.substringAfter('-').trim().toIntOrNull() ?: return@any false
            containerIndex in start..end
        }
    }

    private fun charge(value: Any?) {
        if (value is String) textBudget -= value.length
        require(--valueBudget >= 0 && textBudget >= 0) { "执行计划过大，请拆分任务 / Execution plan too large" }
        when (value) {
            is JSONArray -> for (i in 0 until value.length()) charge(value.opt(i))
            is JSONObject -> value.keys().forEach { key -> charge(key); charge(value.opt(key)) }
        }
    }

    private fun append(call: MediaCall) {
        charge(call.params)
        require(calls.size < 50_000) { "执行计划过大，请拆分任务 / Execution plan too large" }
        calls.add(call)
    }

    /** Keep all staged outputs under the caller's directory. The queue handles SAF and output_dir. */
    private fun terminalFile(name: String, suffix: String): File {
        val stem = name.cleanName()
        val key = stem + suffix
        var serial = nextSuffix[key] ?: 1
        while (true) {
            val numbered = if (serial == 1) stem else "${stem}_$serial"
            val candidate = File(output.parentFile, numbered + suffix)
            val absolute = candidate.absoluteFile.normalize().path
            serial++
            if (reserved.add(absolute) && !candidate.exists()) {
                nextSuffix[key] = serial
                return candidate
            }
        }
    }

    fun defaultCall() {
        val ext = checkedExtension(output.extension.ifBlank { initial.ext.ifBlank { defaultExtension(item.kind) } })
        val file = terminalFile(output.nameWithoutExtension, ".$ext")
        val params = mediaJson("input" to source.path, "output" to file.path)
        val call = when (item.kind) {
            "image" -> localCall(params, "imageConvert", JSONObject(), ext)
            "audio" -> MediaCall("transcode", params.put("options", audioDefaults(ext)))
            else -> MediaCall("transcode", params.put("options", videoDefaults(ext)))
        }
        append(call.copy(terminal = true))
    }

    fun compile(path: ExecutionPath) {
        if (!path.output.enabled || !selected(path.output) || path.nodes.lastOrNull()?.enabled == false) return
        val active = path.nodes.filterIndexed { index, node ->
            node.enabled && selected(node) && node.block?.includes(node, item.path, index == path.nodes.lastIndex) != false
        }
        if (active.isEmpty() && path.nodes.isNotEmpty()) return
        // An overlay without artwork is a bypass. Resolve this before allocating
        // intermediate files so the previous operation can write the final output.
        val nodes = active.filterNot { it.operation == "videoOverlay" && it.params.graphText("overlay_path").isBlank() }
        val sink = path.output.params
        val format = sink.graphText("format", "keep").ifBlank { "keep" }
        val requested = if (format == "keep") null else checkedExtension(format)
        val compress = nodes.any { it.type == "mediaCompress" }
        val visual = nodes.lastOrNull { it.type == "audioWaveform" || it.type == "audioSpectrum" }?.type
        if (nodes.isEmpty()) {
            val ext = requested ?: initial.ext.ifBlank { defaultExtension(item.kind) }
            val file = namedFile(sink, checkedExtension(ext), null, false, null)
            val params = mediaJson("input" to initial.file.path, "output" to file.path)
            val call = when {
                ext == initial.ext -> localCall(params, "copy", JSONObject(), ext)
                item.kind == "image" -> localCall(params, "imageConvert", JSONObject(), ext)
                item.kind == "audio" -> MediaCall("transcode", params.put("options", audioDefaults(ext)))
                else -> MediaCall("transcode", params.put("options", videoDefaults(ext)))
            }
            append(call.copy(terminal = true, outputDir = sink.graphText("output_dir")))
            return
        }

        // A contiguous run in one block is repeated as a unit. Adjacent blocks with the same
        // repeat count must never share their iteration numbers, retries, or carry input.
        var current = initial
        var first = 0
        while (first < nodes.size) {
            val block = nodes[first].block
            var end = first + 1
            while (end < nodes.size && nodes[end].block === block) end++
            val startProduct = current
            val steps = steps(nodes.subList(first, end))
            val total = block?.count ?: 1
            require(calls.size + steps.size.toLong() * total <= 50_000L) {
                "循环展开后执行计划过大 / Too many loop iterations"
            }
            repeat(total) { index ->
                if (block?.accumulate != true) current = startProduct
                val iteration = block?.iteration(index)
                for ((stepIndex, step) in steps.withIndex()) {
                    val terminal = end == nodes.size && stepIndex == steps.lastIndex
                    val compiled = if (iteration == null) step else step.map { node ->
                        val raw = JSONObject(node.json.toString())
                        raw.put("params", iteration.replaceValues(node.params))
                        ExecutionNode(raw)
                    }
                    val firstNode = compiled.first()
                    val op = firstNode.operation
                    val nextKind = compiled.fold(current.kind) { kind, node -> node.outputKind(kind) }
                    val directory = op == "frame" && firstNode.params.graphText("extract_mode", "single") != "single" ||
                        current.directory && op != "imageToVideo"
                    require(!current.directory || op == "imageToVideo" || op.startsWith("image")) {
                        "$op 不支持帧目录输入 / Cannot consume a frame directory"
                    }
                    val ext = nextExtension(compiled, current, nextKind, requested, terminal, compress)
                    val file = if (terminal) namedFile(sink, ext, visual, directory, iteration)
                    else File(workDir, "ffpp_${salt}_${calls.size}" + if (directory) "_frames" else ".$ext")
                    val io = mediaJson("input" to current.file.path, "output" to file.path)
                    // A neutral color node must not re-encode an existing still. Frame folders
                    // and format changes still need the regular image writer.
                    val call = if (op == "imageAdjust" && !current.directory && current.ext == ext &&
                        listOf("saturation", "gamma", "contrast").all { firstNode.params.optDouble(it, 1.0) == 1.0 }) {
                        localCall(io, "copy", JSONObject(), ext)
                    } else mapMediaCall(compiled, io, item.path, ext, current.kind, nextKind)
                    append(call.copy(
                        terminal = terminal, retries = block?.retries ?: 0, errorPolicy = block?.errorPolicy ?: "stop",
                        outputDir = if (terminal) sink.graphText("output_dir") else "",
                    ))
                    current = call.product(current, file, nextKind, ext, directory)
                }
            }
            first = end
        }
    }

    private fun steps(nodes: List<ExecutionNode>): List<List<ExecutionNode>> {
        val steps = mutableListOf<MutableList<ExecutionNode>>()
        for (node in nodes) {
            val previous = steps.lastOrNull()
            if (item.mode == "merged" && node.operation in mergeable && previous != null &&
                previous.all { it.operation in mergeable && it.operation != node.operation }) {
                previous.add(node)
            } else steps.add(mutableListOf(node))
        }
        return steps
    }

    private fun nextExtension(
        step: List<ExecutionNode>, input: Product, kind: String, requested: String?, terminal: Boolean, compress: Boolean,
    ): String {
        val node = step.first()
        val format = node.params.graphText("output_format").lowercase().takeUnless { it.isBlank() || it == "keep" }
        val ext = when (node.operation) {
            "audioConvert" -> format ?: "m4a"
            "extractAudio" -> if (format != "webm" && node.params.graphText("audio_codec", "copy") == "copy") {
                audioContainer(input.audioCodec, format ?: "m4a")
            } else format ?: "m4a"
            "imageToVideo" -> {
                val output = requested.takeIf { terminal && !compress }
                require(output == null || format == null || output == format) {
                    "图片合成格式 $format 和输出格式 $output 冲突，请统一格式或将输出设为保持原样 / " +
                        "Image sequence format $format conflicts with output $output. Match the formats or choose Keep original."
                }
                format ?: output ?: "mp4"
            }
            "imageConvert", "frame" -> format ?: "png"
            "imageCompress" -> compressedImageExtension(input.ext, format)
            "audioSpectrum", "audioWaveform" -> when (format) {
                "jpeg", "jpg" -> "jpg"
                "webp" -> "webp"
                else -> "png"
            }
            "mediaCompress" -> input.ext.also { require(it.isNotEmpty()) { "体积压缩需要扩展名 / Missing input extension" } }
            "plugin" -> if (kind != input.kind) defaultExtension(kind) else input.ext
            else -> when {
                compress && requested != null && step.any { it.operation == "avProcess" } -> requested
                terminal && !compress && requested != null && !(kind == "image" && item.kind != "image") -> requested
                else -> input.ext
            }
        }
        return checkedExtension(ext.ifBlank { defaultExtension(kind) })
    }

    private fun namedFile(
        sink: JSONObject, ext: String, visual: String?, directory: Boolean, iteration: GraphIteration?,
    ): File {
        val base = File(item.name.ifBlank { source.name }).nameWithoutExtension
        val visualSuffix = when (visual) {
            "audioSpectrum" -> "_spectrum"
            "audioWaveform" -> "_waveform"
            else -> ""
        }
        val value = sink.graphText("naming_value", "_processed")
        val template = when (sink.graphText("naming_mode", "keep")) {
            "keep" -> base + visualSuffix
            "suffix" -> base + value
            else -> value.trim().ifBlank { base + visualSuffix }.let {
                if (it.endsWith(".$ext", ignoreCase = true) || visual != null) File(it).nameWithoutExtension else it
            }
        }
        var name = iteration?.replace(template) ?: template
        if (iteration != null && iteration.index < iteration.total - 1 && name == template) {
            name += "_loop_${iteration.index + 1}"
        }
        if (File(output.parentFile, "$name.$ext").absoluteFile.normalize() == source.absoluteFile.normalize()) {
            name += "_processed"
        }
        return terminalFile(name, if (directory) "_frames" else ".$ext")
    }
}
