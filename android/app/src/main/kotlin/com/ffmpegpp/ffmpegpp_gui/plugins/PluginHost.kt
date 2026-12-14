package com.ffmpegpp.ffmpegpp_gui

import java.io.File
import java.net.URI
import java.util.Base64
import javax.net.ssl.HttpsURLConnection
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject

private val analysisMax = mapOf("max_wall_time_ms" to 120000, "max_total_wall_time_ms" to 240000,
    "max_requests" to 3, "max_request_bytes" to 4096, "max_response_bytes" to 16384,
    "max_total_response_bytes" to 49152, "max_media_duration_seconds" to 14400, "max_crop_samples" to 12)

internal fun validAnalysisCaps(caps: JSONObject): Boolean {
    val limits = caps.optJSONObject("limits") ?: return false
    val analyzers = caps.pluginStrings("analyzers")
    return caps.opt("api_version") == 1 && analyzers.isNotEmpty() && analyzers.distinct() == analyzers &&
        analyzers.all { it in setOf("loudness", "silence", "crop") } && limits.pluginNames() == analysisMax.keys &&
        analysisMax.all { (key, max) -> limits.opt(key) is Int && limits.getInt(key) in 1..max } &&
        limits.getInt("max_crop_samples") >= 3 && limits.getInt("max_total_wall_time_ms") >= limits.getInt("max_wall_time_ms") &&
        limits.getInt("max_total_response_bytes") >= limits.getInt("max_response_bytes")
}

internal fun validAnalysisRequest(request: JSONObject, maxSamples: Int = 12): Boolean = runCatching {
    request.pluginOnly("id", "method", "analyzer", "stream", "options")
    require(request.get("method") == "media.analyze" && request.pluginText("id").matches(Regex("[a-zA-Z0-9][a-zA-Z0-9_.:-]*")))
    val kind = request.getString("analyzer")
    val stream = request.getJSONObject("stream")
    stream.pluginOnly("type", "index")
    require(stream.get("index") is Int && stream.getInt("index") in 0..15 &&
        stream.get("type") == if (kind == "crop") "video" else "audio")
    val options = request.getJSONObject("options")
    fun range(name: String, min: Double, max: Double) = (options.get(name) as Number).toDouble() in min..max
    when (kind) {
        "loudness" -> options.length() == 4 && range("target_i", -70.0, -5.0) && range("target_tp", -9.0, 0.0) &&
            range("target_lra", 1.0, 50.0) && options.get("dual_mono") is Boolean
        "silence" -> options.length() == 2 && range("threshold_db", -80.0, -20.0) && range("min_silence_seconds", .05, 2.0)
        "crop" -> options.length() == 2 && range("black_threshold", 0.0, .25) && options.get("sample_count") is Int &&
            options.getInt("sample_count") in 3..maxSamples
        else -> false
    }
}.getOrDefault(false)

/** One authority and time budget per Node_execute. Input, grants, timers and
 * backend capabilities are supplied by the caller, never from graph JSON. */
internal class PluginHost(
    private val disk: PluginDisk,
    private val plugin: InstalledPlugin,
    private val analysis: JSONObject?,
    private val input: File,
    private val mediaType: String,
    private val taskId: String,
    private val backend: NativeBackend,
    private val onEvent: (JSONObject) -> Unit,
    private val active: () -> Unit,
) {
    private val requests = hashSetOf<String>()
    private var analyses = 0
    private var analysisMs = 0L
    private var responseBytes = 0
    private var remainingUs = plugin.manifest.limits.getInt("time_ms") * 1000L
    val remainingMs get() = ((remainingUs + 999) / 1000).toInt().also { check(it > 0) { "Plugin timed out" } }
    fun charge(micros: Long) {
        require(micros >= 0 && micros < remainingUs) { "插件执行超时 / Plugin execution timed out" }
        remainingUs -= micros
    }
    private fun grant(key: String) {
        require(key in plugin.manifest.grants && key in plugin.grants) { "Permission denied" }
    }
    suspend fun respond(request: JSONObject, continuation: Any): JSONObject {
        val id = request.pluginText("id")
        require(requests.size < 16 && requests.add(id)) { "Plugin host request limit or duplicate ID" }
        active()
        currentCoroutineContext().ensureActive()
        if (request.get("method") == "media.analyze") return analyze(id, request, continuation)
        val start = System.nanoTime()
        val context = currentCoroutineContext()
        fun checkTime() {
            context.ensureActive()
            active()
            check((System.nanoTime() - start) / 1000 < remainingUs) { "Plugin I/O timed out" }
        }
        val reply = JSONObject().put("id", id)
        try {
            val result = when (request.get("method")) {
                "file.read" -> {
                    request.pluginOnly("id", "method", "path")
                    grant("files.read")
                    val bytes = disk.readData(plugin.id, request.pluginText("path", 240))
                    JSONObject().put("bytes", bytes.size).put("content_base64", Base64.getEncoder().encodeToString(bytes))
                }
                "file.write" -> {
                    request.pluginOnly("id", "method", "path", "content_base64")
                    grant("files.write")
                    val encoded = request.get("content_base64") as String
                    require(encoded.length <= ((pluginIoLimit + 2) / 3) * 4)
                    val bytes = Base64.getDecoder().decode(encoded)
                    disk.writeData(plugin.id, request.pluginText("path", 240), bytes, ::checkTime)
                    JSONObject().put("bytes", bytes.size)
                }
                "http.get" -> {
                    request.pluginOnly("id", "method", "url")
                    val uri = pluginHttps(request.pluginText("url", 4096))
                    grant("network:" + uri.pluginOrigin())
                    http(uri, ::checkTime)
                }
                else -> error("Unknown method")
            }
            reply.put("ok", true).put("result", result)
        } catch (e: CancellationException) { throw e }
        catch (_: Exception) {
            // Do not forward private paths, request details or exception text to the guest.
            reply.put("ok", false).put("error", "The host operation was denied or failed.")
        }
        checkTime()
        charge((System.nanoTime() - start) / 1000)
        return reply
    }
    private fun http(uri: URI, checkTime: () -> Unit): JSONObject {
        val conn = uri.toURL().openConnection() as HttpsURLConnection
        try {
            conn.instanceFollowRedirects = false
            conn.connectTimeout = remainingMs
            conn.readTimeout = remainingMs
            conn.useCaches = false
            conn.setRequestProperty("Accept-Encoding", "identity")
            val status = conn.responseCode
            require(status !in 300..399 && conn.contentLengthLong <= pluginIoLimit)
            val stream = if (status >= 400) conn.errorStream else conn.inputStream
            val data = stream?.use { input -> input.pluginBytes(pluginIoLimit) { checkTime() } } ?: byteArrayOf()
            return JSONObject().put("status", status).put("content_base64", Base64.getEncoder().encodeToString(data))
                .put("content_type", conn.contentType.orEmpty().substringBefore(';').take(256))
        } finally { conn.disconnect() }
    }
    private suspend fun analyze(id: String, request: JSONObject, continuation: Any): JSONObject {
        val caps = analysis
        val limits = caps?.getJSONObject("limits") ?: JSONObject(analysisMax)
        require(++analyses <= limits.getInt("max_requests") && request.toString().toByteArray().size <= limits.getInt("max_request_bytes") &&
            continuation.toString().toByteArray().size <= 8192) { "Media analysis budget exceeded" }
        val response = JSONObject().put("id", id)
        fun account(): JSONObject {
            val bytes = response.toString().toByteArray().size
            responseBytes += bytes
            require(bytes <= limits.getInt("max_response_bytes") && responseBytes <= limits.getInt("max_total_response_bytes"))
            return response
        }
        fun failure(reason: String): JSONObject {
            response.put("ok", false).put("error", reason)
            return account()
        }
        if (!validAnalysisRequest(request, limits.getInt("max_crop_samples"))) return failure("invalid_host_request")
        if (caps == null) return failure("analysis_unavailable")
        val kind = request.getString("analyzer")
        if (kind !in caps.pluginStrings("analyzers")) return failure("analysis_unsupported")
        if (mediaType == "image" || kind == "crop" && mediaType != "video") return failure("analysis_unsupported_media_type")
        val timeout = minOf(limits.getLong("max_wall_time_ms"), limits.getLong("max_total_wall_time_ms") - analysisMs)
        require(timeout > 0) { "Media analysis timed out" }
        val start = System.nanoTime()
        try {
            val reply = withTimeout(timeout + 5000) {
                backend.request("plugin_analyze", JSONObject().put("input", input.canonicalPath).put("input_type", mediaType)
                    .put("analysis", request).put("timeout_ms", timeout), taskId, onEvent)
            }
            active()
            val result = reply.getJSONObject("data")
            result.pluginOnly("api_version", "analyzer", "stream", "status", "reason", "data")
            require(reply.get("id") == taskId && result.get("api_version") == 1 && result.get("analyzer") == kind &&
                pluginEqual(result.get("stream"), request.get("stream")) && result.optString("status") in setOf("ok", "no_result", "all_silent"))
            response.put("ok", true).put("result", result)
            return account()
        } catch (e: BackendException) {
            val code = e.response.optString("error_code")
            if (code !in setOf("invalid_host_request", "analysis_unavailable", "analysis_unsupported", "analysis_unsupported_media_type",
                    "analysis_invalid_input", "analysis_stream_missing", "analysis_unsupported_input", "analysis_failed", "analysis_invalid_measurement")) throw e
            return failure(code)
        } finally { analysisMs += (System.nanoTime() - start) / 1_000_000 }
    }
}
