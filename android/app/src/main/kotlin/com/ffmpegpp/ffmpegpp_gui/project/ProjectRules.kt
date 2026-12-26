package com.ffmpegpp.ffmpegpp_gui

import java.io.File
import java.util.Locale
import kotlinx.coroutines.CancellationException

private val imageExtensions = setOf(
    "png", "jpg", "jpeg", "bmp", "webp", "tiff", "tif", "gif", "heif", "heic", "avif", "jxl"
)
private val audioExtensions = setOf(
    "mp3", "wav", "flac", "aac", "m4a", "ogg", "opus", "wma", "ac3", "alac", "amr", "aiff",
    "aif", "m4b", "ape", "dts", "eac3", "oga", "mka", "caf", "weba"
)
private val videoExtensions = setOf(
    "mp4", "avi", "mkv", "mov", "flv", "wmv", "webm", "m4v", "mpg", "mpeg", "3gp", "ts",
    "m2ts", "mts", "rmvb", "mxf", "vob", "3g2", "ogv", "f4v", "m2v", "h264", "hevc", "h265"
)

internal fun importDisplayName(pathSegment: String?, query: () -> String?): String? {
    fun leaf(raw: String?) = raw?.substringAfterLast('/')?.substringAfterLast('\\')?.trim()?.takeIf { it.isNotEmpty() }
    val name = try { query() }
        catch (e: CancellationException) { throw e }
        catch (_: Exception) { null }
    return leaf(name) ?: leaf(pathSegment)
}

/** The picker may return a generic MIME type or a name without an extension. */
internal fun projectMediaKind(name: String, mime: String?): String? {
    val file = name.substringAfterLast('/').substringAfterLast('\\')
    val dot = file.lastIndexOf('.')
    val extension = if (dot > 0) file.substring(dot + 1).lowercase(Locale.ROOT) else ""
    return when (extension) {
        in imageExtensions -> "image"
        in audioExtensions -> "audio"
        in videoExtensions -> "video"
        else -> mime?.substringBefore('/')?.lowercase(Locale.ROOT)
            ?.takeIf { it == "audio" || it == "image" || it == "video" }
    }
}

internal const val PROJECT_AUDIO_LIMIT = 8L * 1024 * 1024

/** Preview one local stream only. Pass each argument separately, including paths containing spaces. */
internal fun projectAudioArgs(source: File, output: File, start: Double, end: Double): List<String> {
    require(start.isFinite() && end.isFinite() && start >= 0 && end > start)
    require(source.isFile && !output.exists() && source.canonicalFile != output.canonicalFile)
    return listOf(
        "-hide_banner", "-loglevel", "error", "-nostdin", "-n", "-protocol_whitelist", "file,pipe",
        "-threads", "1", "-ss", start.toString(), "-i", source.absolutePath,
        "-t", minOf(end - start, 30.0).toString(), "-map", "0:a:0", "-vn", "-sn", "-dn",
        "-threads", "1", "-filter_threads", "1", "-acodec", "aac", "-b:a", "128k", "-ac", "2", "-ar", "48000",
        "-fs", PROJECT_AUDIO_LIMIT.toString(), output.absolutePath
    )
}

internal fun projectTime(seconds: Double): String {
    if (seconds < 0 || !seconds.isFinite()) return "—"
    val total = seconds.toLong()
    val short = "%02d:%02d".format(Locale.ROOT, total / 60 % 60, total % 60)
    return if (total < 3600) short else "${total / 3600}:$short"
}

internal fun projectSize(bytes: Long): String {
    if (bytes < 0) return "—"
    if (bytes < 1024) return "$bytes B"
    var value = bytes.toDouble()
    for (unit in listOf("KB", "MB", "GB", "TB", "PB", "EB")) {
        value /= 1024.0
        if (value < 1024) return "%.2f %s".format(Locale.ROOT, value, unit)
    }
    return "$bytes B"
}

/** Stable move with one-based UI positions. Never duplicate indexes. */
internal fun projectMove(ids: List<String>, id: String, position: Int): List<String> {
    if (position !in 1..ids.size || id !in ids) return ids
    return ids.toMutableList().apply {
        remove(id)
        add(position - 1, id)
    }
}

/** Order is evaluated at enqueue time against the complete, unfiltered container. */
internal fun <T> projectManualOrder(items: List<T>, positions: String): List<T> =
    positions.split(',').map { value ->
        val position = value.trim().toIntOrNull()
        require(position != null && position in 1..items.size) { value }
        items[position - 1]
    }

internal fun projectSelection(selected: Collection<String>, visible: Collection<String>, invert: Boolean): List<String> {
    val result = selected.toMutableSet()
    for (id in visible.distinct()) {
        if (!invert || !result.remove(id)) result.add(id)
    }
    return result.toList()
}

/** Repeating Select All clears just the visible selection, preserving filtered-out items. */
internal fun toggleVisibleProjects(selected: Collection<String>, visible: Collection<String>): List<String> {
    val result = selected.toMutableSet()
    if (result.containsAll(visible)) result.removeAll(visible.toSet()) else result.addAll(visible)
    return result.toList()
}

/** Reject traversal, nested files and symlinks. Other import consumers have separate directories. */
internal fun projectOwnedFile(root: File, candidate: File): Boolean =
    candidate.absoluteFile.parentFile == root.absoluteFile &&
        root.absoluteFile == root.canonicalFile && candidate.absoluteFile == candidate.canonicalFile &&
        candidate.isFile
