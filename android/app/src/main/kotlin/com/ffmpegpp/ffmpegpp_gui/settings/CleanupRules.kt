package com.ffmpegpp.ffmpegpp_gui

import java.io.File
import java.nio.file.Files

internal enum class CleanupScope { Temporary, Appearance }

/** Only app-owned previews, exports, expired scratch data and imported appearance files qualify. */
internal fun cleanupCandidates(cache: File, data: File, scope: CleanupScope, now: Long): List<File> {
    val result = mutableListOf<File>()
    fun scan(dir: File, staleOnly: Boolean, nested: Boolean = false) {
        if (Files.isSymbolicLink(dir.toPath())) return
        for (child in dir.listFiles().orEmpty()) {
            if (Files.isSymbolicLink(child.toPath())) continue
            if (child.isDirectory && nested) scan(child, staleOnly, true)
            if (child.isFile && (!staleOnly || now - child.lastModified() > 86_400_000L)) result.add(child)
        }
    }
    when (scope) {
        CleanupScope.Appearance -> listOf("fonts", "wallpapers").forEach { scan(File(data, it), false) }
        CleanupScope.Temporary -> {
            listOf("updates", "log-exports").forEach { scan(File(cache, it), true) }
            for (child in cache.listFiles().orEmpty()) {
                if (Files.isSymbolicLink(child.toPath()) || now - child.lastModified() <= 86_400_000L) continue
                if (child.isDirectory && child.name.matches(Regex("ffpp_run_[0-9]+"))) scan(child, true, true)
                if (child.isFile && listOf("preview-", "node-frame-", "ffmpegpp-logs-", "preset-out-").any { child.name.startsWith(it) }) {
                    result.add(child)
                }
            }
        }
    }
    return result
}
