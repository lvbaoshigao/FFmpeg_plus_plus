package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.IOException

internal interface Transport {
    fun start(): Int
    fun send(request: ByteArray): Int
    fun poll(): ByteArray?
    fun stop()
}

internal object NativeTransport : Transport {
    init { System.loadLibrary("ffmpegpp") }
    external override fun start(): Int
    external override fun send(request: ByteArray): Int
    external override fun poll(): ByteArray?
    external override fun stop()
}

class BackendException(val response: JSONObject) : IOException(
    response.optString("error").ifBlank { "FFmpeg++ request failed" }
)

/** One transport per application process. Activity recreation never interrupts a job.
 * Requests, polling, rejection and shutdown all run on the same serial dispatcher.
 * Awaiting a reply suspends, so pause/resume/cancel can pass long encodes. */
class NativeBackend internal constructor(
    private val scope: CoroutineScope,
    private val directory: File,
    private val temp: File,
    private val emit: (String) -> Unit,
    private val diagnostic: (String, String) -> Unit = { _, _ -> },
    private val load: () -> Transport = { NativeTransport },
) {
    var ready by mutableStateOf(false)
        private set
    var error by mutableStateOf("")
        private set
    internal var trace: ((String, Long, Int) -> Unit)? = null
    private val serial = Dispatchers.IO.limitedParallelism(1)
    private val started = CompletableDeferred<Unit>()
    private var transport: Transport? = null
    private data class Pending(
        val reply: CompletableDeferred<JSONObject> = CompletableDeferred(),
        var onEvent: (JSONObject) -> Unit,
    )
    private val pending = mutableMapOf<String, Pending>()
    private var poller: Job? = null
    private var lastProgressLog = 0L

    init {
        scope.launch(serial) {
            try {
                diagnostic("Initializing native backend", "info")
                val bridge = load()
                check(bridge.start() == 0) { "FFmpeg++ initialization failed" }
                transport = bridge
                val paths = JSONObject()
                    .put("ffmpeg", File(directory, "libffmpeg.so").path)
                    .put("ffprobe", File(directory, "libffprobe.so").path)
                    .put("temp_dir", temp.path)
                exchange("set_paths", paths, uid()) {}
                ready = true
                started.complete(Unit)
                diagnostic("Native backend initialized", "info")
            } catch (e: Throwable) {
                fail(e)
            }
        }
    }

    suspend fun request(
        action: String, params: JSONObject = JSONObject(), id: String = uid(),
        onEvent: (JSONObject) -> Unit = {},
    ): JSONObject = withContext(serial) {
        started.await()
        val start = System.nanoTime()
        val name = action.takeIf { it in diagnosticActions } ?: "other"
        diagnostic("Request started · $name · ${pending.size} pending", "debug")
        try {
            exchange(action, params, id, onEvent).also {
                diagnostic("Request completed · $name · ${(System.nanoTime() - start) / 1_000_000} ms · ${pending.size} pending", "info")
            }
        } catch (e: Throwable) {
            diagnostic("Request ${if (e is CancellationException) "cancelled" else "failed"} · $name · ${e.javaClass.simpleName} · ${(System.nanoTime() - start) / 1_000_000} ms",
                if (e is CancellationException) "warn" else "error")
            throw e
        }
        finally { trace?.invoke(action, (System.nanoTime() - start) / 1_000_000, pending.size) }
    }

    private suspend fun exchange(
        action: String, params: JSONObject, id: String, onEvent: (JSONObject) -> Unit,
    ): JSONObject {
        val bridge = checkNotNull(transport) { error }
        require(id.isNotBlank() && id !in pending) { "Invalid or active request ID: $id" }
        val payload = JSONObject().put("id", id).put("action", action).put("params", params)
            .toString().encodeToByteArray()
        val entry = Pending(onEvent = onEvent)
        pending[id] = entry
        try {
            val status = bridge.send(payload)
            if (status != 0) {
                // A rejection may already have a correlated error in the queue.
                try {
                    drain(bridge, 4096)
                } catch (failure: Throwable) {
                    // The inline drain can consume the only overflow marker before the
                    // poller sees it. Release every waiter, including untimed encodes.
                    // Initialization has its own failure handler for set_paths.
                    if (started.isCompleted) fail(failure)
                    throw failure
                }
                if (pending.remove(id) != null) throw IOException("$action rejected ($status)")
            }
            if (poller?.isActive != true && pending.isNotEmpty()) {
                poller = scope.launch(serial) {
                    try {
                        while (pending.isNotEmpty()) {
                            if (drain(bridge, 64)) yield() else delay(32)
                        }
                    } catch (e: Throwable) { fail(e) }
                }
            }
        } catch (e: Throwable) {
            pending.remove(id)
            throw e
        }
        val timeout = when (action) {
            "transcode", "subtitle", "media_compress", "extract_frame", "concat", "image_sequence",
            "plugin_ffmpeg", "remove_metadata" -> null
            "probe" -> 250_000L
            "set_paths", "ping", "pause", "resume", "cancel" -> 15_000L
            else -> 150_000L
        }
        val response = try {
            if (timeout == null) entry.reply.await()
            else withTimeoutOrNull(timeout) { entry.reply.await() } ?: throw IOException("$action timed out")
        } finally {
            if (pending[id] === entry) {
                // Keep the ID reserved until the old worker replies. A delayed result must
                // never finish a new task. Do not keep callbacks to cancelled screens.
                entry.onEvent = {}
                if (action !in setOf("pause", "resume", "cancel", "set_paths")) {
                    val cancel = JSONObject().put("task_ids", JSONArray().put(id))
                    bridge.send(JSONObject().put("id", uid()).put("action", "cancel")
                        .put("params", cancel).toString().encodeToByteArray())
                }
            }
        }
        if (!response.optBoolean("success") && action !in fileOperations) throw BackendException(response)
        return response
    }

    private fun drain(bridge: Transport, limit: Int): Boolean {
        repeat(limit) {
            val event = JSONObject(bridge.poll()?.decodeToString() ?: return false)
            check(event.optString("type") != "transport_error") { "Native response queue overflow" }
            when (event.optString("type")) {
                "ready" -> diagnostic("Native worker ready", "info")
                "audit" -> diagnostic("Native audit · ${event.optJSONArray("warnings")?.length() ?: 0} warnings", "audit")
                "progress" -> {
                    val now = System.nanoTime()
                    val progress = event.optDouble("progress", -1.0)
                    if (now - lastProgressLog >= 1_000_000_000L || progress == 100.0) {
                        lastProgressLog = now
                        diagnostic(if (progress in 0.0..100.0) "Native task progress · ${progress.toInt()}%" else "Native task progress received", "debug")
                    }
                }
            }
            val task = pending[event.optString("task_id")]
            if (task != null) {
                runCatching { task.onEvent(event) }.onFailure { emit(it.message.orEmpty()) }
            }
            if (event.has("id")) pending.remove(event.getString("id"))?.reply?.complete(event)
        }
        return true
    }

    private fun fail(e: Throwable) {
        ready = false
        error = e.message ?: e.javaClass.simpleName
        // A missing ABI is a backend startup failure, not a fatal UI error.
        val failure = if (e is LinkageError) IOException(error, e) else e
        started.completeExceptionally(failure)
        val waiting = pending.values.toList()
        pending.clear()
        waiting.forEach { it.reply.completeExceptionally(failure) }
        val bridge = transport
        transport = null
        bridge?.stop()
        if (e is CancellationException) diagnostic("Native backend closed", "info") else {
            diagnostic("Native backend failed · ${e.javaClass.simpleName} · ${waiting.size} pending requests cancelled", "error")
            emit(error)
        }
    }

    internal suspend fun close() = withContext(serial) {
        poller?.cancel()
        fail(CancellationException("FFmpeg++ closed"))
    }

    private companion object {
        val diagnosticActions = setOf("cancel", "check_env", "concat", "extract_frame", "fppx2_export", "fppx2_import", "fppx_import",
            "fppx_legacy_export", "fppx_legacy_import", "image_sequence", "media_compress", "pause", "ping", "plugin_analyze",
            "plugin_capabilities", "plugin_ffmpeg", "plugin_invoke", "plugin_set_root", "probe", "query_ffmpeg_features",
            "remove_metadata", "resume", "set_paths", "shutdown", "subtitle", "transcode")
        val fileOperations = setOf("fppx_import", "fppx2_export", "fppx_legacy_export")
    }
}
