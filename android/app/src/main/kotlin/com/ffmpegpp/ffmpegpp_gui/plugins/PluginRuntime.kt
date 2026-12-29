package com.ffmpegpp.ffmpegpp_gui

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.BasicFileAttributes
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject

internal class PluginRuntime(private val backend: NativeBackend, private val disk: PluginDisk) {
    private var caps = JSONObject()
    private val wasm get() = caps.optBoolean("available") && caps.optInt("api_version") == 1
    private val analysis get() = caps.optJSONObject("media_analysis")?.takeIf { validAnalysisCaps(it) }
    private val ffmpeg get() = caps.optJSONObject("ffmpeg")?.takeIf {
        it.optInt("api_version") == 1 && it.optInt("max_arguments") in 1..128 &&
            it.optInt("max_argument_bytes") in 1..8192 && it.optInt("max_total_argument_bytes") in 1..32768
    }
    suspend fun register(): Boolean {
        caps = JSONObject()
        backend.request("plugin_set_root", JSONObject().put("root", disk.root.canonicalPath))
        caps = backend.request("plugin_capabilities").getJSONObject("data")
        return wasm
    }
    private fun base(plugin: InstalledPlugin, locale: String, execution: Boolean = false): JSONObject {
        val host = JSONObject().put("language", locale.substringBefore('-')).put("locale", locale)
        val features = pluginFeatures.toMutableSet()
        if (execution) {
            val operations = JSONArray(listOf("media.copy", "video.flip", "video.scale", "audio.volume"))
            if (pluginAnalysis in plugin.manifest.required) {
                host.put("media_analysis", requireNotNull(analysis))
                features += pluginAnalysis
            }
            ffmpeg?.let { operations.put("ffmpeg.execute"); host.put("ffmpeg", it) }
            host.put("operations", operations).put("api_version", 1)
                .put("optional_output", JSONObject().put("api_version", 1)).put("file_context", JSONObject().put("api_version", 1))
        }
        host.put("capabilities", JSONArray(features.sorted()))
        return JSONObject().put("api_version", 1).put("plugin_id", plugin.id).put("settings", plugin.settings).put("host", host)
    }
    private suspend fun invoke(plugin: InstalledPlugin, module: File, entry: String, body: JSONObject,
                               budget: PluginHost? = null): JSONObject {
        require(body.toString().toByteArray().size <= pluginJsonLimit) { "Plugin request too large" }
        val limits = plugin.manifest.limits.copyJson()
        if (budget != null) limits.put("time_ms", budget.remainingMs)
        val params = JSONObject().put("module_path", module.path).put("entry", entry).put("request", body).put("limits", limits)
        val start = System.nanoTime()
        val result = withTimeoutOrNull(20000L + limits.getLong("time_ms")) { backend.request("plugin_invoke", params) }
            ?: error("Wasm transport timed out")
        budget?.charge(result.optJSONObject("execution")?.optLong("guest_us", -1)?.takeIf { it >= 0 }
            ?: ((System.nanoTime() - start) / 1000))
        return result.getJSONObject("data").also {
            require(it.toString().toByteArray().size <= pluginJsonLimit) { "Plugin response too large" }
        }
    }
    suspend fun verify(plugin: InstalledPlugin, locale: String, version: String) {
        val manifest = plugin.manifest
        manifest.checkInstall(version, false)
        require(pluginAnalysis !in manifest.required || analysis != null) { "当前后端不支持媒体分析 / Media analysis unavailable" }
        plugin.build.verify(::checkPluginImage)
        if (manifest.module == null) return
        check(wasm) { "WebAssembly 运行时不可用 / Wasm runtime unavailable" }
        val module = plugin.build.checkModule()
        val request = base(plugin, locale)
        val info = invoke(plugin, module, "Basic_info", request)
        require(pluginEqual(info, manifest.info)) { "Basic_info 与清单不符 / Metadata mismatch" }
        if (manifest.nodes.isEmpty()) return
        val declared = invoke(plugin, module, "Node_info", request)
        declared.pluginOnly("nodes")
        val nodes = declared.pluginItems("nodes").map(::normalizedPluginNode)
        val map = nodes.associateBy { it.getString("id") }
        require(nodes.size == manifest.nodes.size && manifest.nodes.all { pluginEqual(it, map[it.getString("id")]) }) {
            "Node_info 与清单不符 / Node definitions differ from manifest"
        }
    }
    suspend fun editor(plugin: InstalledPlugin, definition: JSONObject, locale: String, source: MediaItem?): List<JSONObject> {
        if (definition.has("host_action")) return definition.pluginItems("fields")
        val design = JSONObject().put("phase", "design").put("schema_version", 1).put("input", JSONObject.NULL)
            .put("source", source?.let { metadata(File(it.path), "source", it.info) } ?: JSONObject.NULL)
        val request = base(plugin, locale).put("node_id", definition.getString("id")).put("file_context", design)
        val content = invoke(plugin, plugin.build.checkModule(), "Node_editor_add", request)
        content.pluginOnly("fields")
        val fields = content.pluginItems("fields")
        val originals = definition.pluginItems("fields").associateBy { it.getString("key") }
        require(fields.size == originals.size && fields.distinctBy { it.getString("key") }.size == fields.size &&
            fields.all { pluginEqual(it, originals[it.getString("key")]) })
        return fields
    }
    private fun metadata(file: File, role: String, info: JSONObject?): JSONObject {
        fun known(key: String) = info?.optString(key)?.takeIf { it.isNotBlank() && it.lowercase() !in listOf("-", "n/a", "unknown", "null") }
        fun number(key: String) = (info?.opt(key) as? Number)?.takeIf { it.toDouble() > 0 && it.toDouble().isFinite() }
        return JSONObject().put("name", file.name.substringAfterLast('\\')).put("extension", file.extension.lowercase().ifBlank { null } ?: JSONObject.NULL)
            .put("provenance", role).put("media_type", known("media_type") ?: JSONObject.NULL)
            .put("size_bytes", file.length()).put("duration_seconds", number("duration") ?: JSONObject.NULL)
            .put("width", number("width") ?: JSONObject.NULL).put("height", number("height") ?: JSONObject.NULL)
            .put("video_codec", known("codec") ?: JSONObject.NULL).put("audio_codec", known("audio_codec") ?: JSONObject.NULL)
    }
    suspend fun execute(plugin: InstalledPlugin, definition: JSONObject, locale: String, node: JSONObject, input: File, output: File,
                        id: String, onEvent: (JSONObject) -> Unit, checkLive: () -> Unit, wait: suspend (copying: Boolean) -> Unit): JSONObject {
        val context = currentCoroutineContext()
        fun stat() = Files.readAttributes(input.toPath(), BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
        val initial = stat()
        val canonical = input.canonicalFile
        require(initial.isRegularFile && input.isAbsolute && output.isAbsolute && output.canonicalFile != canonical)
        fun active() {
            context.ensureActive()
            checkLive()
            val current = stat()
            check(current.isRegularFile && current.size() == initial.size() && initial.lastModifiedTime() == current.lastModifiedTime() &&
                initial.fileKey() == current.fileKey() && canonical == input.canonicalFile) { "输入文件已变化 / Input changed" }
        }
        suspend fun checkpoint(copying: Boolean = false) { active(); wait(copying); active() }
        suspend fun inspect(file: File, role: String): JSONObject {
            checkpoint()
            val info = try { backend.request("probe", JSONObject().put("filepath", file.path)).optJSONObject("data") }
            catch (e: CancellationException) { throw e } catch (_: Exception) { null }
            return metadata(file, role, info)
        }
        val current = inspect(input, "current")
        val source = File(node.optString("__source_path", input.path))
        val original = when {
            source == input -> current.copyJson().put("provenance", "source")
            source.isFile -> inspect(source, "source")
            else -> JSONObject.NULL
        }
        val kind = node.optString("__input_media_type", current.optString("media_type"))
        require(kind in definition.pluginStrings("input_types")) { "不兼容的媒体类型 / Unsupported input: $kind" }
        val outputType = definition.getString("output_type")
        val params = pluginForm(definition.pluginItems("fields"), node.getJSONObject("params").getJSONObject("values"))
        val fileContext = JSONObject().put("phase", "execute").put("schema_version", 1).put("source", original).put("input", current)
        val request = base(plugin, locale, true).put("node_id", definition.getString("id")).put("schema_version", 1)
            .put("params", params).put("media_type", kind).put("input_media_type", kind).put("output_media_type", outputType)
            .put("file_context", fileContext)
        val action = definition.optString("host_action")
        val module = if (action.isEmpty()) plugin.build.checkModule() else null
        val host = PluginHost(disk, plugin, analysis?.takeIf { pluginAnalysis in plugin.manifest.required }, input, kind, id, backend, onEvent, ::active)
        var result: JSONObject
        while (true) {
            checkpoint()
            if (module == null) {
                plugin.build.verify(::checkPluginImage)
                result = hostVideoOperation(action, params, current, kind)
                break
            }
            result = invoke(plugin, module, "Node_execute", request, host)
            checkpoint()
            if (!result.has("host_request")) break
            require(result.length() == 2 && result.has("continuation")) { "Invalid host continuation" }
            val continuation = result.get("continuation")
            request.put("host_response", host.respond(result.getJSONObject("host_request"), continuation)).put("continuation", continuation)
        }
        if (result.has("error")) {
            require(result.length() == 1)
            error(plugin.id + ": " + result.pluginText("error", 2048))
        }
        pluginNoOutputReason(result, definition.optString("output_policy"))?.let { reason ->
            return JSONObject().put("success", true).put("_output_none", true).put("_output_reason", reason)
        }
        // Preserve the previous output until the operation finishes and its authority is rechecked.
        val parent = requireNotNull(output.parentFile)
        parent.mkdirs()
        val staged = File(parent, "plugin-" + UUID.randomUUID() + "." + output.extension)
        val io = JSONObject().put("input", canonical.path).put("output", staged.path)
        try {
            checkpoint()
            val reply = when (result.get("operation")) {
                "media.copy" -> {
                    require(result.length() == 1 && kind == outputType)
                    input.inputStream().use { sourceStream -> staged.outputStream().use { destination ->
                        copyPluginMedia(sourceStream, destination, ::checkpoint)
                    } }
                    JSONObject().put("success", true)
                }
                "ffmpeg.execute" -> {
                    val caps = checkNotNull(ffmpeg)
                    val args = result.getJSONArray("arguments").pluginValues().map { it as String }
                    require(result.length() == 2 && args.size <= caps.getInt("max_arguments"))
                    require(args.sumOf {
                        require('\u0000' !in it)
                        it.toByteArray().size.also { length -> require(length <= caps.getInt("max_argument_bytes")) }
                    } <= caps.getInt("max_total_argument_bytes"))
                    backend.request("plugin_ffmpeg", io.put("arguments", JSONArray(args)).put("input_type", kind)
                        .put("output_type", outputType), id, onEvent)
                }
                "video.crop" -> {
                    require(action == "video.crop")
                    backend.request("transcode", io.put("options", result.getJSONObject("options")), id, onEvent)
                }
                else -> {
                    val options = legacyPluginOperation(result, kind, outputType)
                    backend.request("transcode", io.put("options", options), id, onEvent)
                }
            }
            checkpoint()
            check(staged.isFile && !Files.isSymbolicLink(staged.toPath()) && staged.length() > 0) { "插件未生成文件 / Missing plugin output" }
            Files.move(staged.toPath(), output.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
            return reply
        } finally { staged.delete() }
    }
}

/** media.copy has no native process. Check queue controls between bounded writes. */
internal suspend fun copyPluginMedia(
    input: InputStream, output: OutputStream, checkpoint: suspend (copying: Boolean) -> Unit,
) {
    val buffer = ByteArray(256 * 1024)
    while (true) {
        checkpoint(true)
        val count = input.read(buffer)
        if (count < 0) return
        output.write(buffer, 0, count)
    }
}

internal fun pluginNoOutputReason(result: JSONObject, policy: String): String? {
    if (!result.has("output")) return null
    val value = result.getJSONObject("output")
    require(result.length() == 1 && policy == "optional" && value.length() == 2 && value.get("status") == "none")
    return value.pluginText("reason", 2048).trim()
}

internal fun legacyPluginOperation(result: JSONObject, kind: String, outputType: String): JSONObject {
    require(kind == outputType)
    val filter = when (result.get("operation")) {
        "audio.volume" -> {
            val db = (result.get("decibels") as Number).toDouble()
            require(result.length() == 2 && kind == "audio" && db in -60.0..12.0)
            "volume=" + db + "dB"
        }
        "video.flip" -> {
            require(result.length() == 2 && kind == "video")
            when (result.get("axis")) { "horizontal" -> "hflip"; "vertical" -> "vflip"; else -> error("Invalid flip axis") }
        }
        "video.scale" -> {
            val width = result.get("width") as Int
            val height = result.get("height") as Int
            require(result.length() == 3 && kind == "video" && width in 1..16384 && height in 1..16384)
            "scale=$width:$height"
        }
        else -> error("不支持的插件操作 / Unsupported plugin operation")
    }
    return JSONObject().put("overwrite", true).put(if (kind == "audio") "af_filters" else "vf_filters", JSONArray().put(filter))
}

// Only an enabled, validated manifest may choose a host operation. A guest reply
// cannot select the editor or pass arbitrary transcode options through this path.
internal fun hostVideoOperation(action: String, params: JSONObject, input: JSONObject, kind: String): JSONObject {
    require(kind == "video")
    val result = JSONObject().put("operation", action)
    if (action == "video.flip") return result.put("axis", params.getString("axis"))
    require(action == "video.crop")
    fun pixel(key: String, min: Long) = params.getLong(key).also { require(it in min..16384L) { "Invalid crop: $key" } }
    val x = pixel("crop_x", 0)
    val y = pixel("crop_y", 0)
    val w = pixel("crop_w", 1)
    val h = pixel("crop_h", 1)
    require(x + w <= input.getLong("width") && y + h <= input.getLong("height")) { "选区超出画面 / Crop exceeds input" }
    return result.put("options", JSONObject().put("overwrite", true).put("vf_filters", JSONArray().put("crop=$w:$h:$x:$y")))
}
