package com.ffmpegpp.ffmpegpp_gui

import android.content.Intent
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.distinctUntilChanged
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal class ForegroundServiceRequestGate {
    var batch by mutableStateOf("")
        private set

    fun begin(): Boolean {
        if (batch.isNotEmpty()) return false
        batch = uid()
        return true
    }

    // A notification can linger after the last worker exits. Expire its controls
    // immediately so that a delayed Stop cannot cancel newly enqueued work.
    fun reset() { batch = "" }
}

/** Owns all state on the Application's main scope, independent of the Activity and its pages. */
class TaskQueue(val app: MobileApp) {
    private val rows = mutableStateListOf<QueueTask>()
    internal val tasks: List<QueueTask> get() = rows
    private val running = mutableMapOf<String, QueueRun>()
    private val requested = linkedSetOf<String>()
    private var drainAll = false
    internal var batchPaused by mutableStateOf(false)
        private set
    private var cancelOnLoad = false
    private val serviceRequestGate = ForegroundServiceRequestGate()
    internal val batch get() = serviceRequestGate.batch
    internal fun foregroundServiceFailed() = serviceRequestGate.reset()
    private val history = DocumentStore(File(app.context.filesDir, "mobile_queue.json"), 32 shl 20)
    private val snapshots = Channel<List<QueueTask>>(Channel.CONFLATED)
    private var historyReadable = false
    internal var loading by mutableStateOf(true)
        private set
    internal var storageError by mutableStateOf("")
        private set
    val activeCount by derivedStateOf { rows.count { it.status.active } }
    val progressKnown by derivedStateOf {
        activeCount > 0 && rows.all { !it.status.active || it.measuredProgress != null }
    }
    val progress by derivedStateOf {
        var sum = 0f
        var count = 0
        for (task in rows) if (task.status.active) { sum += task.progress; count++ }
        if (count > 0) (sum / count).coerceIn(0f, 1f) else 0f
    }

    init {
        app.scope.launch {
            val zh = app.zh
            var nativeReadError: Exception? = null
            try {
                val prior = withContext(Dispatchers.IO) {
                    val legacy = File(app.context.filesDir, "ffmpegpp_gui/task_history.json")
                    fun readLegacy(): List<QueueTask> {
                        if (!legacy.isFile) return emptyList()
                        require(legacy.length() <= 16 shl 20) { "File too large: " + legacy.name }
                        return restoredQueue(JSONArray(legacy.readText()), zh)
                    }
                    val native = try {
                        history.load { restoredQueue(JSONArray(it), zh) }
                    } catch (failure: Exception) {
                        if (failure is CancellationException || !legacy.isFile) throw failure
                        nativeReadError = failure
                        null
                    }
                    native ?: readLegacy()
                }
                val currentIds = rows.mapTo(hashSetOf()) { it.id }
                rows.addAll(0, prior.filterNot { it.id in currentIds })
                historyReadable = nativeReadError == null
                // Keep the failed snapshot read-only and protect references from cleanup.
                nativeReadError?.let { storageProblem(it) }
            } catch (e: Exception) {
                storageProblem(e)
            }
            loading = false
            if (cancelOnLoad) cancelAll() else {
                persist()
                dispatch()
            }
            for (snapshot in snapshots) {
                try {
                    withContext(Dispatchers.IO) { history.write(JSONArray(snapshot.map { it.toJson() }).toString()) }
                    storageError = ""
                } catch (e: Exception) {
                    storageProblem(e)
                }
            }
        }
        app.scope.launch {
            snapshotFlow { queueLimit(app.settings.optInt("maxConcurrentTasks", 1)) }
                .distinctUntilChanged().collect { dispatch() }
        }
    }

    private fun storageProblem(e: Exception) {
        val message = app.t("队列记录读写失败", "Queue history unavailable") + " · " + (e.message ?: e.javaClass.simpleName)
        if (storageError != message) app.log(message, "error", "queue")
        storageError = message
    }

    private fun persist() {
        if (loading) return
        if (batchPaused && rows.none { !it.status.terminal }) {
            batchPaused = false
            drainAll = false
        }
        val snapshot = rows.toList()
        val bounded = boundedQueue(snapshot)
        if (bounded.size != snapshot.size) {
            val ids = bounded.mapTo(hashSetOf()) { it.id }
            rows.removeAll { it.id !in ids }
        }
        // A failed Flutter migration must not create an empty native file that masks the original.
        if (historyReadable) snapshots.trySend(bounded)
    }

    fun isInputInUse(path: String): Boolean = loading || storageError.isNotBlank() || rows.any { it.references(path) }

    fun enqueue(items: List<MediaItem>) {
        if (items.isEmpty()) {
            app.toast(app.t("请先添加媒体文件", "Add a media file first"))
            return
        }
        val added = items.map { item -> QueueTask(uid(), item.copy(info = item.info.copyJson(), graph = item.graph.copyJson())) }
        rows.addAll(added)
        persist()
        val count = added.size
        val message = app.t("已加入队列 $count 项", "Added to queue: $count")
        app.log(message, source = "queue")
        app.toast(message)
        dispatch()
    }

    fun start() {
        cancelOnLoad = false
        batchPaused = false
        drainAll = true
        dispatch()
    }

    internal fun startOne(id: String) {
        if (task(id)?.status != QueueStatus.WAITING) return
        requested.add(id)
        if (batchPaused) app.toast(app.t("队列已暂停，继续全部后启动", "Queued. Resume all to start."))
        dispatch()
    }

    internal fun retry(id: String) {
        val original = task(id) ?: return
        if (!original.status.terminal || original.legacy) return
        // A retry gets its own identity. Late control acknowledgements cannot affect it.
        val next = QueueTask(uid(), original.item)
        if (original.outputs.isNotEmpty() || original.status == QueueStatus.DONE) rows.add(next)
        else rows[rows.indexOf(original)] = next
        persist()
        startOne(next.id)
    }

    private fun task(id: String) = rows.firstOrNull { it.id == id }

    private fun dispatch() {
        if (loading) return
        val limit = queueLimit(app.settings.optInt("maxConcurrentTasks", 1))
        while (true) {
            val next = nextQueueTask(rows, running.size, limit, drainAll, requested, batchPaused) ?: break
            requested.remove(next.id)
            val initial = next.copy(status = QueueStatus.RUNNING)
            val run = QueueRun(app, initial) { update ->
                if (running.containsKey(next.id)) {
                    val index = rows.indexOfFirst { it.id == next.id }
                    if (index >= 0) {
                        val old = rows[index]
                        rows[index] = update
                        if (old.status != update.status || old.outputs !== update.outputs) persist()
                    }
                }
            }
            running[next.id] = run
            rows[rows.indexOf(next)] = initial
            persist()
            if (serviceRequestGate.begin()) {
                try {
                    app.context.startForegroundService(Intent(app.context, ProcessingService::class.java))
                } catch (e: Exception) {
                    foregroundServiceFailed()
                    app.log(e.message.orEmpty(), "warn", "queue")
                    app.toast(app.t("后台服务不可用，请保持应用在前台", "Keep the app open. Background processing is unavailable."))
                }
            }
            app.scope.launch {
                try {
                    run.execute()
                } finally {
                    running.remove(next.id)
                    dispatch()
                }
            }
        }
        if (running.isEmpty()) {
            if (!batchPaused) drainAll = false
            serviceRequestGate.reset()
        }
    }

    internal fun pause(id: String) { running[id]?.setPaused(true) }
    internal fun resume(id: String) { running[id]?.setPaused(false) }
    internal fun pauseAll() {
        if (running.isEmpty()) return
        // Hold scheduling before asking workers. A saving worker may finish while signals are in flight.
        batchPaused = drainAll || requested.isNotEmpty()
        running.values.toList().forEach { it.setPaused(true) }
    }

    internal fun resumeAll() {
        batchPaused = false
        running.values.toList().forEach { it.setPaused(false) }
        dispatch()
    }

    fun cancelAll() {
        drainAll = false
        batchPaused = false
        cancelOnLoad = loading
        requested.clear()
        rows.indices.forEach { i ->
            if (rows[i].status == QueueStatus.WAITING) rows[i] = rows[i].copy(status = QueueStatus.CANCELLED)
        }
        running.values.toList().forEach { it.cancel() }
        persist()
    }

    internal fun cancel(id: String) {
        requested.remove(id)
        val target = task(id) ?: return
        if (target.status == QueueStatus.WAITING) {
            rows[rows.indexOf(target)] = target.copy(status = QueueStatus.CANCELLED)
            persist()
        } else running[id]?.cancel()
    }

    internal fun remove(id: String) {
        requested.remove(id)
        rows.removeAll { it.id == id && !it.status.active }
        persist()
    }

    internal fun clear(all: Boolean) {
        if (all && (loading || running.isNotEmpty())) return
        rows.removeAll { all || it.status.terminal }
        if (all) requested.clear()
        persist()
    }
}
