package com.ffmpegpp.ffmpegpp_gui

import android.content.ContentResolver
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

private const val MEDIA_FOLDER = "project-media"

/** All updates happen on the application main scope, including shares received off the project tab. */
internal object ProjectImports {
    var pending by mutableIntStateOf(0)
    val probing = mutableStateMapOf<String, Boolean>()
}

fun importMedia(app: MobileApp, uris: List<Uri>) = importProjectFiles(app, uris, null)

// A provider may permit streaming a document but omit or reject DISPLAY_NAME.
// Keep a failed metadata lookup local to that file in multi-share imports.
internal fun ContentResolver.importDisplayName(uri: Uri): String? = importDisplayName(uri.lastPathSegment) {
    query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
        val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
        if (column >= 0 && cursor.moveToFirst()) cursor.getString(column) else null
    }
}

internal fun importProjectFolder(app: MobileApp, tree: Uri) {
    app.runJob {
        val (name, files) = withContext(Dispatchers.IO) {
            val resolver = app.context.contentResolver
            val parent = DocumentsContract.getTreeDocumentId(tree)
            val folderUri = DocumentsContract.buildDocumentUriUsingTree(tree, parent)
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parent)
            val columns = arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE
            )
            val found = mutableListOf<Pair<String, Uri>>()
            resolver.query(children, columns, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val file = cursor.getString(1).orEmpty()
                    val mime = cursor.getString(2)
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR || projectMediaKind(file, mime) == null) continue
                    found.add(file to DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0)))
                }
            }
            resolver.importDisplayName(folderUri) to found.sortedBy { it.first.lowercase() }.map { it.second }
        }
        if (files.isEmpty()) {
            app.toast(app.t("文件夹内未找到可用媒体", "No media found in this folder"))
        } else {
            importProjectFiles(app, files, null, name ?: app.t("文件夹", "Folder"))
        }
    }
}

internal fun importProjectFiles(app: MobileApp, uris: List<Uri>, containerId: String?, newName: String? = null) {
    val unique = uris.distinct().filter { it.scheme == ContentResolver.SCHEME_CONTENT }
    if (unique.isEmpty()) return
    app.runJob {
        val staged = mutableListOf<MediaItem>()
        val copies = mutableListOf<File>()
        var errors = 0
        var incomplete = 0
        var remaining = unique.size
        ProjectImports.pending += remaining
        try {
            for (uri in unique) {
                var fileName: String? = null
                try {
                    val (name, mime) = withContext(Dispatchers.IO) {
                        val resolver = app.context.contentResolver
                        resolver.importDisplayName(uri) to runCatching { resolver.getType(uri) }.getOrNull()
                    }
                    fileName = name
                    val file = app.importFile(uri, MEDIA_FOLDER, name)
                    copies.add(file)
                    val size = withContext(Dispatchers.IO) { file.length() }
                    require(size > 0) { app.t("空文件", "Empty file") }
                    staged.add(MediaItem(uid(), file.absolutePath, name ?: file.name,
                        projectMediaKind(name ?: file.name, mime) ?: "video", JSONObject().put("size", size)))
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (e: Exception) {
                    errors++
                    app.log("${fileName.orEmpty()}: ${e.message}", "error", "project")
                } finally {
                    remaining--
                    ProjectImports.pending--
                }
            }
            // Publish once on Main, after all provider copies. A cancelled picker or a failed batch
            // must not create an empty container. Re-read membership after any concurrent edits.
            val groups = projectContainers(app.settings)
            val next = projectImportGroups(groups, containerId, newName, staged.map { it.id })
            if (next == null) {
                app.toast(app.t("目标容器已移除，导入已取消", "Import cancelled because the container was removed"))
                return@runJob
            }
            if (next !== groups) app.saveProjectContainers(next)
            app.media.addAll(staged)
            if (staged.isNotEmpty() && app.active == null && app.selected.isEmpty()) app.activeId = staged.first().id
            staged.forEach { ProjectImports.probing[it.id] = true }
        } finally {
            ProjectImports.pending -= remaining
            // remove only copies that never became part of the project
            if (copies.isNotEmpty()) withContext(NonCancellable) { discardProjectFiles(app, copies) }
        }
        val imported = staged.size
        val workers = app.settings.optInt("probeThreads", 1).coerceIn(1, 16)
        try {
            coroutineScope {
                // Workers share a Main-confined iterator; only the backend calls suspend.
                val pending = staged.iterator()
                repeat(minOf(workers, imported)) {
                    launch {
                        while (pending.hasNext()) {
                            val item = pending.next()
                            if (app.media.any { it.id == item.id } && !probeProjectFile(app, item)) incomplete++
                            ProjectImports.probing.remove(item.id)
                        }
                    }
                }
            }
        } finally {
            staged.forEach { ProjectImports.probing.remove(it.id) }
        }
        val summary = listOfNotNull(
            app.t("已导入 $imported 项", "$imported imported"),
            if (errors > 0) app.t("$errors 项复制失败，请查看日志", "$errors failed to copy, see logs") else null,
            if (incomplete > 0) app.t("$incomplete 项探测不完整，可在详情重试", "$incomplete incomplete, retry in details") else null
        ).joinToString(" · ")
        app.toast(summary)
        app.log(summary, if (errors > 0) "warning" else "info", "project")
    }
}

internal fun retryProjectProbe(app: MobileApp, item: MediaItem) {
    if (item.id in ProjectImports.probing) return
    app.runJob {
        ProjectImports.probing[item.id] = true
        try {
            if (probeProjectFile(app, item)) app.toast(app.t("已更新媒体信息", "Media information updated"))
            else app.toast(app.t("探测未完成，请检查文件和工具路径", "Probe incomplete. Check the file and tool paths."))
        } finally {
            ProjectImports.probing.remove(item.id)
        }
    }
}

private suspend fun probeProjectFile(app: MobileApp, item: MediaItem): Boolean {
    val info = try {
        val response = app.backend.request("probe", JSONObject().put("filepath", item.path))
        response.getJSONObject("data")
    } catch (cancel: CancellationException) {
        throw cancel
    } catch (e: Exception) {
        val error = e.message?.take(600) ?: e.javaClass.simpleName
        app.log("${item.name}: $error", "warning", "probe")
        withContext(Dispatchers.IO) { fallbackMetadata(item).put("probe_error", error) }
    }
    val index = app.media.indexOfFirst { it.id == item.id && it.path == item.path }
    if (index < 0) return true
    // Preserve any graph, mode and display name changed during the request.
    val current = app.media[index]
    val kind = info.optString("media_type").takeIf { it in setOf("video", "image", "audio") } ?: current.kind
    app.media[index] = current.copy(kind = kind, info = info)
    return !info.has("probe_error")
}

private fun fallbackMetadata(item: MediaItem): JSONObject {
    val info = item.info.copyJson().put("size", File(item.path).length())
    runCatching {
        if (item.kind == "image") {
            val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(item.path, options)
            if (options.outWidth > 0 && options.outHeight > 0) {
                info.put("width", options.outWidth).put("height", options.outHeight)
                info.put("resolution", "${options.outWidth}x${options.outHeight}").put("format", options.outMimeType)
            }
        } else {
            val retriever = MediaMetadataRetriever()
            try {
                retriever.setDataSource(item.path)
                fun value(key: Int) = retriever.extractMetadata(key)
                val width = value(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull()
                val height = value(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull()
                if (width != null && height != null) {
                    info.put("width", width).put("height", height).put("resolution", "${width}x$height")
                } else if (value(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes") {
                    info.put("media_type", "audio")
                }
                value(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?.let { info.put("duration", it / 1000.0) }
                value(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.toLongOrNull()?.let { info.put("bit_rate_kbps", it / 1000.0) }
                info.put("format", value(MediaMetadataRetriever.METADATA_KEY_MIMETYPE))
            } finally {
                retriever.release()
            }
        }
    }
    return info
}

internal fun removeProjectItems(app: MobileApp, ids: Set<String>, groups: Set<String> = emptySet()) {
    val containers = projectContainers(app.settings)
    val removed = ids + containers.filter { it.id in groups }.flatMap { it.ids }
    val files = app.media.filter { it.id in removed }.map { File(it.path) }
    app.media.removeAll { it.id in removed }
    app.selected.removeAll { it in removed }
    if (app.activeId in removed || app.activeId in groups) {
        app.projectOverride = null
        app.activeId = app.media.firstOrNull()?.id.orEmpty()
    }
    app.saveProjectContainers(containers.filterNot { it.id in groups }.map { it.copy(ids = it.ids - removed) })
    app.runJob { discardProjectFiles(app, files) }
}

/** Queue history may still support retries. Sweep protected copies only when the user asks later. */
internal fun cleanProjectCopies(app: MobileApp) {
    if (!app.projectReferencesReadable) {
        app.toast(app.t("无法读取项目或容器记录，已保留所有副本", "Project or containers unavailable. All copies have been kept."))
        return
    }
    app.runJob {
        if (ProjectImports.pending > 0) {
            app.toast(app.t("请在导入结束后清理", "Wait for imports to finish before cleaning up"))
            return@runJob
        }
        val files = withContext(Dispatchers.IO) { File(app.context.filesDir.canonicalFile, MEDIA_FOLDER).listFiles()?.toList().orEmpty() }
        if (ProjectImports.pending > 0) return@runJob
        val count = discardProjectFiles(app, files)
        app.toast(app.t("已清理 $count 个未使用的副本", "Removed $count unused copies"))
    }
}

private suspend fun discardProjectFiles(app: MobileApp, files: List<File>): Int {
    if (!app.projectReferencesReadable) return 0
    val media = app.media.toList()
    val retained = media.mapTo(mutableSetOf()) { it.path }
    val candidates = files.distinct().filter { it.path !in retained && !app.queue.isInputInUse(it.path) }
    if (candidates.isEmpty()) return 0
    val settings = app.settings
    return withContext(Dispatchers.IO) {
        val referenced = projectReferencedPaths(media, settings)
        val root = File(app.context.filesDir.canonicalFile, MEDIA_FOLDER)
        candidates.count { file ->
            file.path !in referenced && runCatching { projectOwnedFile(root, file) && file.delete() }.getOrDefault(false)
        }
    }
}
