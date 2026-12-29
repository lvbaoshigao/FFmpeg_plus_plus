package com.ffmpegpp.ffmpegpp_gui

import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.IdentityHashMap
import java.util.Locale

private val logTime = DateTimeFormatter.ofPattern("HH:mm:ss.SSS", Locale.ROOT)
private val logDateTime = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss.SSS", Locale.ROOT)
private val logExportTime = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss.SSSXXX", Locale.ROOT)

internal val diagnosticLevels = listOf("all", "error", "warn", "info", "debug", "ffmpeg", "progress", "trace", "audit", "general")

private val sensitiveLogText = Regex("""password|passwd|passphrase|\btoken\b|api[ _-]?(key|token)|access[ _-]?token|refresh[ _-]?token|authorization|bearer|cookie|secret|credential|密码|口令|密钥|令牌|凭据|payload|ciphertext|base64""", RegexOption.IGNORE_CASE)
private val encodedLogText = Regex("[A-Za-z0-9+/_=-]{160,}")
private val diagnosticUrl = Regex("""(?:https?|wss?)://[^\s]+""", RegexOption.IGNORE_CASE)

internal fun sanitizeDiagnosticMessage(message: String): String {
    if (message.length > 64 * 1024 || sensitiveLogText.containsMatchIn(message) || encodedLogText.containsMatchIn(message))
        return "[Sensitive diagnostic content hidden]"
    return diagnosticUrl.replace(message, "[URL hidden]").replace('\u0000', ' ').take(8192)
}

internal fun diagnosticLevel(level: String): String = when (val normalized = level.lowercase(Locale.ROOT)) {
    "warning" -> "warn"
    "fatal" -> "error"
    "" -> "general"
    else -> normalized
}

internal fun appLogMatches(log: AppLog, query: String, level: String = "all"): Boolean {
    if (level != "all" && diagnosticLevel(log.level) != diagnosticLevel(level)) return false
    val term = query.trim()
    return term.isEmpty() || log.message.contains(term, ignoreCase = true) ||
        log.level.contains(term, ignoreCase = true) || log.source.contains(term, ignoreCase = true)
}

internal fun formatAppLog(log: AppLog, zone: ZoneId = ZoneId.systemDefault()): String {
    val stamp = logExportTime.format(Instant.ofEpochMilli(log.time).atZone(zone))
    val source = if (log.source.isBlank()) "" else " [${log.source}]"
    return "[$stamp] [${log.level.uppercase(Locale.ROOT)}]$source ${log.message}"
}

internal fun displayLogTime(time: Long, zone: ZoneId = ZoneId.systemDefault()): String =
    logTime.format(Instant.ofEpochMilli(time).atZone(zone))

/** Identical events can arrive in the same millisecond. Keep identity across bounded list eviction. */
internal class DiagnosticIndex {
    private var next = 0L
    private var ids = IdentityHashMap<AppLog, Long>()

    fun snapshot(logs: List<AppLog>): List<DiagnosticEntry> {
        val retained = IdentityHashMap<AppLog, Long>(logs.size)
        val result = logs.map { log ->
            val id = ids.remove(log) ?: ++next
            retained[log] = id
            DiagnosticEntry(id, log)
        }
        ids = retained
        return result
    }
}

internal data class DiagnosticEntry(val id: Long, val log: AppLog)

internal class DiagnosticGroup(val entries: List<DiagnosticEntry>) {
    val key get() = entries.first().id
    val latest get() = entries.last()

    fun timeRange(zh: Boolean, zone: ZoneId = ZoneId.systemDefault()): String {
        val start = Instant.ofEpochMilli(entries.first().log.time).atZone(zone)
        val end = Instant.ofEpochMilli(latest.log.time).atZone(zone)
        val formatter = if (start.toLocalDate() == end.toLocalDate()) logTime else logDateTime
        val seconds = Duration.between(start, end).abs().seconds
        val minutes = seconds / 60
        val elapsed = if (zh) {
            if (minutes > 0) "${minutes}分${seconds % 60}秒" else "${seconds}秒"
        } else {
            if (minutes > 0) "${minutes}m ${seconds % 60}s" else "${seconds}s"
        }
        return "${formatter.format(start)} – ${formatter.format(end)} · $elapsed"
    }
}

/** Group only exact repeats, keeping each producer, severity and changing progress message separate. */
internal fun diagnosticGroups(entries: List<DiagnosticEntry>, merge: Boolean): List<DiagnosticGroup> {
    if (!merge) return entries.map { DiagnosticGroup(listOf(it)) }
    val groups = linkedMapOf<Triple<String, String, String>, MutableList<DiagnosticEntry>>()
    for (entry in entries) {
        val log = entry.log
        val key = Triple(log.level, log.source, log.message)
        val group = groups.remove(key) ?: mutableListOf()
        group.add(entry)
        groups[key] = group // The latest occurrence determines the group's position.
    }
    return groups.values.map(::DiagnosticGroup)
}

internal fun diagnosticText(entries: List<DiagnosticEntry>, zone: ZoneId = ZoneId.systemDefault()) =
    entries.joinToString("\n") { formatAppLog(it.log, zone) }

/** Keep line boundaries when possible and never split a supplementary code point between panels. */
internal fun diagnosticChunks(text: String, maxChars: Int = 2048): List<String> {
    require(maxChars >= 2)
    return buildList {
        var start = 0
        while (start < text.length) {
            var end = start + minOf(text.length - start, maxChars)
            if (end < text.length) {
                val newline = text.lastIndexOf('\n', end - 1)
                if (newline >= start + maxChars / 2) end = newline + 1
                else if (text[end - 1].isHighSurrogate() && text[end].isLowSurrogate()) end--
            }
            add(text.substring(start, end))
            start = end
        }
    }
}

/** A parsed /proc/stat sample. Null means the operating system did not expose usable counters. */
internal data class CpuTicks(val total: Long, val idle: Long)

/** Parses the aggregate Linux CPU row while tolerating optional counters and malformed input. */
internal fun parseCpuTicks(line: String?): CpuTicks? {
    if (line == null || !line.startsWith("cpu ")) return null
    val values = line.trim().split(Regex("\\s+")).drop(1).map { it.toLongOrNull() ?: return null }
    if (values.size < 4 || values.any { it < 0L }) return null
    // Linux already includes guest and guest_nice in the user and nice counters.
    val total = values.take(8).fold(0L) { sum, value ->
        if (Long.MAX_VALUE - sum < value) return null
        sum + value
    }
    val idle = values[3] + (values.getOrNull(4) ?: 0L)
    if (total <= 0 || idle > total) return null
    return CpuTicks(total, idle)
}

/** Returns null until both samples are valid, or when counters reset / overflow. */
internal fun cpuPercent(previous: CpuTicks?, current: CpuTicks?): Double? {
    if (previous == null || current == null) return null
    val totalDelta = current.total - previous.total
    val idleDelta = current.idle - previous.idle
    if (totalDelta <= 0L || idleDelta < 0L || idleDelta > totalDelta) return null
    return ((totalDelta - idleDelta).toDouble() * 100.0 / totalDelta).coerceIn(0.0, 100.0)
}

/** Sysfs counter parser. Invalid/denied counters stay unavailable rather than being shown as 0%. */
internal fun parseGpuPercent(text: String?): Double? {
    val first = text?.trim()?.split(Regex("\\s+"))?.firstOrNull()?.removeSuffix("%") ?: return null
    val value = first.toDoubleOrNull() ?: return null
    return value.takeIf { it.isFinite() && it in 0.0..100.0 }
}

/** The Linux comm field may contain spaces and parentheses before the final right parenthesis. */
internal fun processCpuTicks(stat: String?): Long? {
    val fields = stat?.substringAfterLast(')', "")?.trim()?.split(Regex("\\s+")) ?: return null
    val user = fields.getOrNull(11)?.toLongOrNull() ?: return null
    val system = fields.getOrNull(12)?.toLongOrNull() ?: return null
    if (user < 0 || system < 0 || user > Long.MAX_VALUE - system) return null
    return user + system
}
