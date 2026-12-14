package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal enum class QueueStatus {
    WAITING, RUNNING, PAUSED, SAVING, CANCELLING, DONE, FAILED, CANCELLED;

    val terminal get() = this == DONE || this == FAILED || this == CANCELLED
    val active get() = !terminal && this != WAITING
}

/** location is either an absolute path or the actual document URI returned by the provider. */
internal data class QueueOutput(
    val location: String,
    val name: String,
    val bytes: Long,
    val directory: Boolean = false,
    val fileCount: Int = 1,
) {
    fun toJson(): JSONObject = JSONObject().put("location", location).put("name", name)
        .put("bytes", bytes).put("directory", directory).put("count", fileCount)
}

internal data class QueueStats(
    val current: String = "", val duration: String = "", val remaining: String = "",
    val speed: String = "", val fps: String = "", val bitrate: String = "", val frame: Long = 0L,
) {
    fun merge(event: JSONObject): QueueStats {
        fun read(key: String, old: String): String = if (event.isNull(key)) old else
            event.optString(key).trim().take(80).takeUnless {
                it.equals("N/A", true) || it.equals("NA", true) || it.equals("unknown", true) || it == "-" || it == "--"
            }.orEmpty()
        return QueueStats(read("current_time", current), read("total_time", duration),
            read("remaining", remaining), read("speed", speed), read("fps", fps),
            read("bitrate", bitrate), event.optLong("frame", frame).coerceAtLeast(0))
    }

    fun toJson(): JSONObject = JSONObject().put("current_time", current).put("total_time", duration)
        .put("remaining", remaining).put("speed", speed).put("fps", fps).put("bitrate", bitrate).put("frame", frame)
}

/** Immutable snapshots keep worker callbacks, history writes and Compose readers independent. */
internal data class QueueTask(
    val id: String, val item: MediaItem,
    val status: QueueStatus = QueueStatus.WAITING,
    val created: Long = System.currentTimeMillis(),
    val progress: Float = 0f, val known: Boolean = false,
    val step: Int = 0, val steps: List<String> = emptyList(),
    val stats: QueueStats = QueueStats(),
    val outputs: List<QueueOutput> = emptyList(),
    val message: String = "", val command: String = "", val logs: List<String> = emptyList(),
    val legacy: Boolean = false,
    val skippedSteps: Set<Int> = emptySet(),
) {
    fun stepCompleted(index: Int) = index in steps.indices && index !in skippedSteps &&
        (index < step || status == QueueStatus.DONE || status == QueueStatus.SAVING)

    fun log(line: String): QueueTask = copy(logs = (logs.takeLast(119) + line.take(1500)))

    // A previous step (or a failed attempt) says nothing about the new worker's timeline.
    fun beginStep(index: Int): QueueTask {
        require(index in steps.indices)
        return copy(step = index, progress = index.toFloat() / steps.size, known = false, stats = QueueStats())
    }

    val measuredProgress: Float? get() = when {
        status == QueueStatus.DONE -> 1f
        !known || status == QueueStatus.WAITING || status == QueueStatus.CANCELLING -> null
        else -> progress
    }

    val remaining: String get() = if (known && status == QueueStatus.RUNNING) stats.remaining else ""

    fun updateProgress(event: JSONObject): QueueTask {
        if (status != QueueStatus.RUNNING || step !in steps.indices) return this
        // The native unit is percent, including fractional values < 1. It is not a 0..1 ratio.
        val percent = event.optDouble("progress", Double.NaN)
        val fraction = if (percent.isFinite()) percent.coerceIn(0.0, 100.0) / 100 else 0.0
        val total = ((step + fraction) / steps.size).toFloat()
        return copy(progress = maxOf(progress, total), known = known || fraction > 0,
            stats = stats.merge(event))
    }

    fun references(path: String): Boolean {
        if (path == item.path || outputs.any { it.location == path }) return true
        fun contains(value: Any?): Boolean = when (value) {
            is String -> value == path
            is JSONArray -> (0 until value.length()).any { contains(value.opt(it)) }
            is JSONObject -> value.keys().asSequence().any { contains(value.opt(it)) }
            else -> false
        }
        return contains(item.graph)
    }

    fun toJson(): JSONObject = JSONObject().put("id", id).put("item", item.toJson())
        .put("state", status.name).put("created", created).put("progress", progress.toDouble())
        .put("skipped", JSONArray(skippedSteps.toList()))
        .put("known", known).put("step", step).put("steps", JSONArray(steps)).put("stats", stats.toJson())
        .put("outputs", JSONArray(outputs.map { it.toJson() })).put("message", message.take(4096))
        .put("command", command.take(8192)).put("logs", JSONArray(logs.takeLast(50))).put("legacy", legacy)
}

internal fun queueLimit(value: Int): Int = if (value <= 0) 2 else value.coerceAtMost(8)

/** Running, paused and pending entries are never evicted to meet the history budget. */
internal fun boundedQueue(tasks: List<QueueTask>, limit: Int = 200): List<QueueTask> {
    if (tasks.size <= limit) return tasks
    var excess = tasks.size - limit
    return tasks.filter { if (excess > 0 && it.status.terminal) { excess--; false } else true }
}

private fun JSONArray?.strings(): List<String> {
    if (this == null) return emptyList()
    return (0 until length()).mapNotNull { opt(it) as? String }
}

private fun legacyQueueTask(row: JSONObject, zh: Boolean): QueueTask {
    val path = row.optString("input_path")
    val name = row.optString("filename").ifBlank { File(path).name }
    val item = MediaItem(row.optString("video_id"), path, name, "video")
    // A serialized Flutter backend plan isn't a graph. Never retry it as a default transcode.
    val status = when (row.optInt("status")) {
        2 -> QueueStatus.DONE
        3 -> QueueStatus.FAILED
        else -> QueueStatus.CANCELLED
    }
    val output = row.optString("output_path")
    val outputs = if (status == QueueStatus.DONE && output.isNotBlank() && row.optString("output_outcome") != "none") {
        val file = File(output)
        // Flutter stored the path of a frame directory in the same field as a single file.
        if (file.isAbsolute && file.isDirectory) {
            val frames = file.listFiles().orEmpty().filter { it.isFile }
            listOf(QueueOutput(output, file.name, frames.sumOf { it.length() }, true, frames.size))
        } else listOf(QueueOutput(output, file.name, row.optLong("output_size")))
    } else emptyList()
    val reason = row.optString("error").ifBlank { row.optString("output_reason") }.ifBlank {
        if (status == QueueStatus.DONE) "" else if (zh) "请从项目重新加入旧版任务" else "Queue this legacy task again from Projects"
    }
    return QueueTask(row.getString("id"), item, status, created = 0L,
        progress = if (status == QueueStatus.DONE) 1f else 0f, outputs = outputs, message = reason,
        command = row.optJSONArray("command").strings().joinToString(" "),
        logs = row.optJSONArray("log_lines").strings().takeLast(50), legacy = true)
}

private fun restoredQueueTask(row: JSONObject, id: String, zh: Boolean): QueueTask? {
    if (!row.has("item") && row.has("input_path")) return legacyQueueTask(row, zh)
    val state = QueueStatus.entries.firstOrNull { it.name == row.optString("state") } ?: return null
    val item = MediaItem.fromJson(row.getJSONObject("item"))
    val created = row.optLong("created")
    if (state == QueueStatus.PAUSED || state == QueueStatus.WAITING) {
        // A legacy command is display-only and must never become a default transcode.
        if (row.optBoolean("legacy")) return QueueTask(id, item, QueueStatus.CANCELLED, created, legacy = true)
        return QueueTask(id, item, created = created)
    }
    val outputs = row.optJSONArray("outputs")?.objects().orEmpty().mapNotNull {
        val location = (it.opt("location") as? String)?.takeIf(String::isNotBlank) ?: return@mapNotNull null
        val name = (it.opt("name") as? String)?.takeIf(String::isNotBlank) ?: File(location).name
        QueueOutput(location, name, it.optLong("bytes").coerceAtLeast(0L),
            it.optBoolean("directory"), it.optInt("count", 1).coerceAtLeast(1))
    }.distinctBy { it.location }
    val steps = row.optJSONArray("steps").strings()
    val progress = row.optDouble("progress", 0.0).takeIf { it.isFinite() }?.coerceIn(0.0, 1.0) ?: 0.0
    val interrupted = state.active
    return QueueTask(id, item, if (interrupted) QueueStatus.CANCELLED else state, created,
        progress = if (interrupted) 0f else progress.toFloat(), known = !interrupted && row.optBoolean("known"),
        step = row.optInt("step").coerceIn(0, steps.lastIndex.coerceAtLeast(0)), steps = steps,
        stats = if (interrupted) QueueStats() else QueueStats().merge(row.optJSONObject("stats") ?: JSONObject()),
        outputs = outputs, message = if (interrupted) {
            if (zh) "应用退出时处理被中断，可重试" else "Interrupted when the app closed. Retry to start over."
        } else row.optString("message"), command = row.optString("command"),
        logs = row.optJSONArray("logs").strings().takeLast(50), legacy = row.optBoolean("legacy"),
        skippedSteps = row.optJSONArray("skipped")?.let { array ->
            (0 until array.length()).map { array.optInt(it, -1) }.filter { it in steps.indices }.toSet()
        }.orEmpty())
}

internal fun restoredQueue(data: JSONArray, zh: Boolean): List<QueueTask> {
    val seen = hashSetOf<String>()
    val tasks = data.objects().mapNotNull { row ->
        val id = row.opt("id") as? String ?: return@mapNotNull null
        if (id.isBlank() || id in seen) return@mapNotNull null
        // One broken row must not hide subsequent tasks, even a valid duplicate of that ID.
        val task = try { restoredQueueTask(row, id, zh) } catch (_: org.json.JSONException) { null }
        if (task != null) seen.add(id)
        task
    }
    require(data.length() == 0 || tasks.isNotEmpty()) { "无法读取队列记录 / No readable queue entries" }
    return boundedQueue(tasks)
}

internal fun nextQueueTask(
    rows: List<QueueTask>, occupied: Int, limit: Int, drainAll: Boolean, requested: Collection<String>,
    batchPaused: Boolean = false,
): QueueTask? {
    if (batchPaused || occupied >= limit) return null
    for (id in requested) rows.firstOrNull { it.id == id && it.status == QueueStatus.WAITING }?.let { return it }
    return if (drainAll) rows.firstOrNull { it.status == QueueStatus.WAITING } else null
}

internal fun queueDependsOnMissing(params: JSONObject, missing: Set<String>): Boolean {
    if (missing.isEmpty()) return false
    return params.optString("input") in missing || params.optJSONArray("files").strings().any { it in missing }
}
