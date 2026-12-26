package com.ffmpegpp.ffmpegpp_gui

import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicLong

internal class QueueRequestIds(private val create: () -> String = { uid() }) {
    private var active: String? = null

    fun next(): String = create().also { active = it }
    fun current(): String? = active
    fun clear() { active = null }
}

/** Each queue run owns one gate, including the gaps between plugin host operations. */
internal class QueuePauseGate {
    private var resumed: CompletableDeferred<Unit>? = null
    private var copying = false
    var waiting = false
        private set

    fun pause() {
        if (resumed == null) resumed = CompletableDeferred()
    }

    fun resume() {
        val signal = resumed
        resumed = null
        signal?.complete(Unit)
    }

    // Only an explicitly announced Kotlin copy can acknowledge controls locally.
    // A failed native process signal must still reach the caller as a failure.
    suspend fun signalIfNeeded(native: suspend () -> Boolean): Boolean = copying || native()

    fun reset() {
        copying = false
        resume()
    }

    suspend fun checkpoint(control: Job?, copying: Boolean = false, checkActive: () -> Unit) {
        waiting = true
        try {
            control?.join()
            while (true) {
                checkActive()
                val signal = resumed ?: break
                signal.await()
            }
            // Keep the previous phase while blocked, including at the end of a copy.
            this.copying = copying
        } finally {
            waiting = false
        }
    }
}

/** A slot stays owned until its worker has settled and this run's scratch directory is gone. */
internal class QueueRun(
    private val app: MobileApp,
    initial: QueueTask,
    private val changed: (QueueTask) -> Unit,
) {
    private var task = initial
        set(value) { field = value; changed(value) }
    private val requestIds = QueueRequestIds()
    @Volatile private var cancelled = false
    private var current: MediaCall? = null
    private var worker: Deferred<JSONObject>? = null
    private var control: Job? = null
    private val pauseGate = QueuePauseGate()
    private var generation = 0

    private fun checkActive() {
        if (cancelled) throw CancellationException("Cancelled")
    }

    private suspend fun signal(action: String, local: Boolean): Boolean = pauseGate.signalIfNeeded {
        val requestId = requestIds.current() ?: return@signalIfNeeded false
        if (local) withContext(Dispatchers.IO) { controlLocalMedia(requestId, action) }
        else {
            val request = JSONObject().put("task_ids", JSONArray().put(requestId))
            app.backend.request(action, request).optBoolean("success")
        }
    }

    fun setPaused(paused: Boolean) {
        val call = current ?: run {
            if (paused && task.status == QueueStatus.RUNNING) {
                app.toast(app.t("正在切换步骤，请稍后再暂停", "Switching steps. Try pausing again shortly."))
            }
            return
        }
        val expected = if (paused) QueueStatus.RUNNING else QueueStatus.PAUSED
        val pending = control?.takeIf { it.isActive }
        if (cancelled || (pending == null && task.status != expected)) return
        control = app.scope.launch {
            // Resume-all may be pressed before the pause reply. Serialize the two real signals.
            pending?.join()
            if (cancelled || task.status != expected || current !== call) return@launch
            val sent = runCatching { signal(if (paused) "pause" else "resume", call.action == "local_ffmpeg") }
            if (cancelled || task.status != expected || current !== call) return@launch
            // A paused plugin can be waiting between native requests when resume arrives.
            if (sent.getOrDefault(false) || (!paused && (worker?.isCompleted == true || pauseGate.waiting))) {
                if (paused) pauseGate.pause() else pauseGate.resume()
                val line = if (paused) app.t("已暂停", "Paused") else app.t("已继续", "Resumed")
                task = task.copy(status = if (paused) QueueStatus.PAUSED else QueueStatus.RUNNING).log(line)
                app.log(line + " · " + task.item.name, source = "queue")
            } else {
                val reason = if (paused) app.t("当前步骤暂时无法暂停", "This step cannot be paused right now")
                    else app.t("无法恢复处理", "Could not resume processing")
                app.toast(reason)
                app.log(sent.exceptionOrNull()?.message ?: reason, "warn", "queue")
            }
        }
    }

    fun cancel() {
        if (cancelled || task.status.terminal) return
        cancelled = true
        val wasPaused = task.status == QueueStatus.PAUSED || control?.isActive == true
        task = task.copy(status = QueueStatus.CANCELLING)
        pauseGate.resume()
        val call = current ?: return
        val activeWorker = worker
        val pendingControl = control
        control = app.scope.launch {
            pendingControl?.join()
            val local = call.action == "local_ffmpeg"
            if (wasPaused) runCatching { signal("resume", local) }
            if (local || call.action == "plugin_node") activeWorker?.cancel()
            runCatching { signal("cancel", local) }.onFailure { app.log(it.message.orEmpty(), "warn", "queue") }
        }
    }

    suspend fun execute() {
        val settings = app.settings
        val intermediate = settings.optString("intermediateDir").trim()
        val destination = settings.optString("defaultOutputDir").trim()
        var folder: File? = null
        var failure: String? = null
        app.log(app.t("开始处理", "Started") + " · " + task.item.name, source = "queue")
        try {
            val workspace = withContext(Dispatchers.IO) {
                val base = if (intermediate.isBlank()) app.context.cacheDir else File(intermediate)
                check(base.isAbsolute && (base.isDirectory || base.mkdirs() || base.isDirectory)) {
                    app.t("无法创建临时目录", "Cannot create temporary directory") + " · $base"
                }
                Files.createTempDirectory(base.toPath(), "ffpp_run_").toFile()
            }
            folder = workspace
            checkActive()
            process(workspace, destination)
        } catch (e: Exception) {
            if (!cancelled) failure = (e.message ?: e.javaClass.simpleName).take(4096)
        } finally {
            withContext(NonCancellable) {
                control?.join()
                folder?.let { scratch ->
                    val removed = withContext(Dispatchers.IO) { runCatching { scratch.deleteRecursively() }.getOrDefault(false) }
                    if (!removed) app.log(app.t("临时文件清理失败", "Could not clean up temporary files") + " · $scratch", "warn", "queue")
                }
                val status = when {
                    cancelled -> QueueStatus.CANCELLED
                    failure != null -> QueueStatus.FAILED
                    else -> QueueStatus.DONE
                }
                val success = status == QueueStatus.DONE
                val label = when (status) {
                    QueueStatus.DONE -> app.t("处理完成", "Processing complete")
                    QueueStatus.CANCELLED -> app.t("已取消", "Cancelled")
                    else -> app.t("处理失败", "Processing failed")
                }
                val message = if (cancelled) "" else failure ?: task.message
                task = task.copy(status = status, progress = if (success) 1f else task.progress, message = message)
                    .log(if (message.isBlank()) label else "$label · $message")
                app.log("$label · " + task.item.name + if (message.isBlank()) "" else " · $message",
                    if (status == QueueStatus.FAILED) "error" else "info", "queue")
                if (!cancelled) notifyQueueResult(app, label, task.item.name, success)
            }
        }
    }

    private suspend fun process(workspace: File, destination: String) {
        val item = task.item
        val calls = withContext(Dispatchers.IO) {
            require(File(item.path).isFile) { app.t("输入文件不存在", "Input file not found") + " · " + item.path }
            val ext = when (item.kind) { "audio" -> "m4a"; "image" -> "png"; else -> "mp4" }
            val output = File(workspace, File(safeFileName(item.name)).nameWithoutExtension + "_processed.$ext")
            compileGraph(item, output, workspace)
        }
        checkActive()
        if (calls.isEmpty()) {
            task = task.copy(message = app.t("已被流程条件过滤，未产生文件", "Filtered by workflow conditions. No output file."))
            return
        }
        val terminals = mutableListOf<Pair<File, String>>()
        val missing = hashSetOf<String>()
        val skipped = linkedSetOf<String>()
        var continuedFailure = false
        task = task.copy(steps = calls.map { it.params.optString("operation").ifBlank { it.action } })
        for ((index, call) in calls.withIndex()) {
            checkActive()
            val output = call.params.getString("output")
            task = task.beginStep(index)
            if (queueDependsOnMissing(call.params, missing)) {
                missing.add(output)
                task = task.copy(skippedSteps = task.skippedSteps + index)
                    .log(app.t("跳过缺少输入的步骤", "Skipped a step with no input") + " · " + (index + 1))
                continue
            }
            val product = withContext(Dispatchers.IO) { checkedProduct(workspace, output) }
            val retries = call.retries.coerceIn(0, 10)
            for (attempt in 0..retries) {
                checkActive()
                if (attempt > 0) task = task.beginStep(index)
                val stepLabel = "${index + 1}/${calls.size} · ${task.steps[index]}"
                task = task.log(if (attempt == 0) stepLabel else app.t("重试", "Retry") + " $attempt · $stepLabel")
                try {
                    if (attempt > 0) withContext(Dispatchers.IO) {
                        val old = checkedProduct(workspace, output)
                        check(!old.exists() || old.deleteRecursively()) { "Cannot clear previous attempt: $output" }
                    }
                    val response = request(call)
                    checkActive()
                    recordDetails(response)
                    check(response.optBoolean("success", true)) { response.optString("error", "Processing failed") }
                    if (call.action == "plugin_node" && response.optBoolean("_output_none")) {
                        missing.add(output)
                        skipped.add(response.optString("_output_reason").ifBlank { app.t("插件未产生文件", "Plugin produced no file") })
                    } else {
                        withContext(Dispatchers.IO) {
                            checkedProduct(workspace, output)
                            queueProductFiles(product)
                        }
                        if (call.terminal) terminals.add(product to call.outputDir.trim().ifBlank { destination })
                    }
                    break
                } catch (e: Exception) {
                    checkActive()
                    if (e is CancellationException) throw e
                    if (e is BackendException) recordDetails(e.response)
                    val reason = e.message ?: e.javaClass.simpleName
                    task = task.log(reason)
                    if (attempt < retries) continue
                    if (call.errorPolicy != "continue") throw e
                    continuedFailure = true
                    task = task.copy(skippedSteps = task.skippedSteps + index)
                    missing.add(output)
                    skipped.add(reason.take(500))
                }
            }
        }
        checkActive()
        if (terminals.isEmpty() && (continuedFailure || skipped.isEmpty())) {
            error(skipped.firstOrNull() ?: app.t("没有生成有效输出", "Workflow produced no output"))
        }
        task = task.copy(status = QueueStatus.SAVING, progress = 1f, known = true,
            message = skipped.take(8).joinToString("\n").take(4096))
        // A loop can use the previous terminal as its input. Publish only after all readers finish.
        var publishFailure: String? = null
        for ((file, directory) in terminals) {
            checkActive()
            val published = try {
                withContext(Dispatchers.IO) { publishQueueOutput(app.context, file, directory, ::checkActive) }
            } catch (e: Exception) {
                checkActive()
                if (directory.isBlank() || e is CancellationException) throw e
                // A revoked tree grant must not discard a long encode. Keep a recoverable
                // private copy and report the original publication failure to the user.
                val recovered = withContext(Dispatchers.IO) { publishQueueOutput(app.context, file, "", ::checkActive) }
                val reason = app.t("目标目录保存失败，已保留到应用目录。请在详情中另存为。",
                    "Could not save to the chosen folder. A local copy is available under Details → Save as.") +
                    " · " + (e.message ?: directory)
                publishFailure = reason
                task = task.log(reason)
                recovered
            }
            task = task.copy(outputs = task.outputs + published)
            app.log(app.t("已保存", "Saved") + " · " + published.location, source = "queue")
        }
        publishFailure?.let { error(it) }
    }

    private suspend fun request(call: MediaCall): JSONObject = supervisorScope {
        val params = withContext(Dispatchers.IO) { resolveMediaParams(call) }
        checkActive()
        val token = ++generation
        val lastEvent = AtomicLong(0)
        val onEvent: (JSONObject) -> Unit = { event ->
            val progress = event.optString("type") == "progress"
            val time = System.nanoTime()
            if (!progress || time - lastEvent.get() >= 250_000_000L || event.optDouble("progress", 0.0) >= 100) {
                if (progress) lastEvent.set(time)
                app.scope.launch {
                    if (cancelled || token != generation) return@launch
                    if (progress) task = task.updateProgress(event) else {
                        val line = event.optString("message").ifBlank { event.optString("warnings") }
                        if (line.isNotBlank()) task = task.log(line)
                    }
                }
            }
        }
        val requestId = requestIds.next()
        current = call
        val reply = async {
            checkActive()
            when (call.action) {
                "local_ffmpeg" -> runLocalMedia(app.context, call, requestId, onEvent)
                "plugin_node" -> app.plugins.execute(params.getJSONObject("node"), params.getString("input"),
                    params.getString("output"), requestId, onEvent) { copying ->
                    // The native ID changes every step and retry. Bind the worker to its
                    // owning queue run instead of looking it up by this transient ID.
                    withContext(Dispatchers.Main.immediate) { pauseGate.checkpoint(control, copying, ::checkActive) }
                }
                else -> app.backend.request(call.action, params, requestId, onEvent)
            }
        }
        worker = reply
        try {
            val result = reply.await()
            pauseGate.checkpoint(control, checkActive = ::checkActive)
            result
        } finally {
            generation++
            current = null
            worker = null
            control?.join()
            requestIds.clear()
            pauseGate.reset()
            if (!cancelled && task.status == QueueStatus.PAUSED) task = task.copy(status = QueueStatus.RUNNING)
        }
    }

    private fun recordDetails(reply: JSONObject) {
        val data = reply.optJSONObject("data") ?: reply
        val argv = data.optJSONArray("command")
        if (argv != null) task = task.copy(command = (0 until argv.length()).joinToString(" ") {
            val value = argv.optString(it)
            if (' ' in value) "\"$value\"" else value
        }.take(16384))
        val logs = data.optJSONArray("log_lines") ?: return
        val tail = (maxOf(0, logs.length() - 100) until logs.length()).map { logs.optString(it).take(1500) }
        task = task.copy(logs = (task.logs + tail).takeLast(120))
    }
}
