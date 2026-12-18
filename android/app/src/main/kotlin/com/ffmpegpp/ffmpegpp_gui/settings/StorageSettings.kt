package com.ffmpegpp.ffmpegpp_gui

import android.content.Intent
import android.graphics.BitmapFactory
import android.graphics.Typeface
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.text.format.Formatter
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.*
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

@Composable
internal fun SettingDirectory(app: MobileApp, name: String, title: String, fallback: String) {
    val output = name == "defaultOutputDir"
    val path = app.settings.optString(name)
    var editing by rememberSaveable { mutableStateOf(false) }
    val tree = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) app.runJob {
            withContext(Dispatchers.IO) {
                val resolver = app.context.contentResolver
                val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                val document = DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
                val writable = resolver.query(document, arrayOf(DocumentsContract.Document.COLUMN_FLAGS), null, null, null)?.use {
                    it.moveToFirst() && (it.getInt(0) and DocumentsContract.Document.FLAG_DIR_SUPPORTS_CREATE) != 0
                }
                require(writable == true) { app.t("该目录无法创建文件，请选择其他目录。", "Select a folder that allows creating files.") }
                resolver.takePersistableUriPermission(uri, flags)
            }
            app.put(name, uri.toString())
        }
    }
    fun store(value: String) {
        app.runJob {
            val location = withContext(Dispatchers.IO) {
                val folder = File(value)
                require(folder.isAbsolute && (folder.isDirectory || folder.mkdirs())) {
                    app.t("请输入可创建的绝对路径", "Enter a writable absolute path")
                }
                val probe = File.createTempFile(".ffpp-", ".tmp", folder)
                check(probe.delete()) { app.t("无法删除测试文件", "Cannot remove the temporary file") }
                folder.canonicalPath
            }
            app.put(name, location)
            editing = false
        }
    }
    Panel {
        val summary = if (path.startsWith("content://")) Uri.decode(path) else path.ifBlank { fallback }
        SettingRow(title, summary, { if (output) tree.launch(null) else editing = true })
        if (!output) Text(app.t("处理服务需要可直接写入的本机路径。", "The service needs a writable local folder."),
            style = MaterialTheme.typography.bodySmall)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (output) LiquidOutlinedButton(onClick = { tree.launch(null) }) { Text(app.t("选择目录", "Pick folder")) }
            else app.context.getExternalFilesDir(null)?.let { external ->
                TextButton(onClick = { store(File(external, if (name == "logSavePath") "logs" else "scratch").path) }) {
                    Text(app.t("使用应用外部存储", "Use app external storage"))
                }
            }
            TextButton(onClick = { editing = true }) { Text(app.t("输入路径", "Enter path")) }
            if (path.isNotBlank()) TextButton(onClick = { app.put(name, "") }) { Text(app.t("恢复默认", "Reset")) }
        }
    }
    if (editing) TextEntryDialog(title, path.takeIf { it.startsWith('/') } ?: fallback, { editing = false }, ::store)
}

private fun wallpaperSample(file: File): android.graphics.Bitmap? {
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true; inSampleSize = 1 }
    BitmapFactory.decodeFile(file.path, options)
    if (options.outWidth <= 0 || options.outHeight <= 0) return null
    options.inJustDecodeBounds = false
    while (maxOf(options.outWidth, options.outHeight) / options.inSampleSize > 800) options.inSampleSize *= 2
    return BitmapFactory.decodeFile(file.path, options)
}

/** Stream to an app-owned file with a finite size even when the provider doesn't report a size. */
private suspend fun importAppearance(app: MobileApp, uri: Uri, font: Boolean): File = withContext(Dispatchers.IO) {
    require(uri.scheme == "content" && uri.authority?.substringAfterLast('@') != app.context.packageName + ".fileprovider")
    val resolver = app.context.contentResolver
    val original = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
        if (it.moveToFirst()) it.getString(0) else null
    }.orEmpty()
    val invalid = if (font) app.t("请选择有效的 TTF、OTF 或 TTC 字体。", "Choose a valid TTF, OTF or TTC font.")
        else app.t("请选择有效的静态壁纸图片。", "Choose a valid wallpaper image.")
    if (font) require(original.substringAfterLast('.').lowercase() in listOf("ttf", "otf", "ttc")) { invalid }
    val maxMiB = if (font) 64 else 32
    val folder = File(app.context.filesDir, if (font) "fonts" else "wallpapers").apply { mkdirs() }
    val dest = File(folder, uid() + "_" + safeFileName(original).takeLast(96))
    try {
        checkNotNull(resolver.openInputStream(uri)).use { input ->
            dest.outputStream().buffered().use { output ->
                val bytes = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    ensureActive()
                    val count = input.read(bytes)
                    if (count < 0) break
                    total += count
                    require(total <= maxMiB * 1024L * 1024) { app.t("文件不能超过 $maxMiB MiB", "Maximum file size is $maxMiB MiB") }
                    output.write(bytes, 0, count)
                }
                require(total > 0) { invalid }
            }
        }
        if (font) requireNotNull(Typeface.Builder(dest).build()) { invalid }
        else requireNotNull(wallpaperSample(dest)) { invalid }.recycle()
        dest
    } catch (e: Throwable) { dest.delete(); throw e }
}

@Composable
internal fun AppearanceImport(app: MobileApp, font: Boolean) {
    val key = if (font) "fontFamily" else "backgroundImage"
    val path = app.settings.optString(key)
    var busy by remember { mutableStateOf(false) }
    var revision by remember { mutableIntStateOf(0) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) app.runJob {
            busy = true
            try {
                val dest = importAppearance(app, uri, font)
                app.put(key, dest.path)
                revision++
            } finally { busy = false }
        }
    }
    val dir = File(app.context.filesDir, if (font) "fonts" else "wallpapers")
    val saved by produceState(emptyList<File>(), revision, path) {
        value = withContext(Dispatchers.IO) {
            dir.listFiles()?.filter { it.isFile }?.sortedByDescending { it.lastModified() }.orEmpty()
        }
    }
    val label = if (font) app.t("导入字体", "Import font") else app.t("选择壁纸", "Choose wallpaper")
    val current = if (font) app.t("系统字体", "System font") else app.t("无壁纸", "No wallpaper")
    fun display(file: File) = file.name.substringAfter('_')
    SettingRow(if (font) app.t("界面字体", "Interface font") else app.t("背景图片", "Background image"),
        if (path.isBlank()) current else display(File(path)))
    if (!font && path.isNotBlank()) {
        val preview by produceState<ImageBitmap?>(null, path) {
            value = null
            value = withContext(Dispatchers.IO) {
                runCatching { wallpaperSample(File(path))?.asImageBitmap() }.getOrNull()
            }
        }
        preview?.let {
            Image(it, app.t("壁纸预览", "Wallpaper preview"),
                Modifier.fillMaxWidth().height(140.dp).clip(MaterialTheme.shapes.medium), contentScale = ContentScale.Crop)
        }
    }
    if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        LiquidOutlinedButton(enabled = !busy, onClick = { picker.launch(arrayOf(if (font) "*/*" else "image/*")) }) { Text(label) }
        if (path.isNotEmpty()) TextButton(enabled = !busy, onClick = { app.put(key, "") }) { Text(app.t("恢复默认", "Reset")) }
    }
    if (saved.size > 1 || saved.any { it.path != path }) {
        ChoiceSetting(app, key, app.t("已导入", "Imported"), "", listOf("" to current) + saved.map { it.path to display(it) })
    }
}

private data class CleanupEntry(val file: File, val size: Long, val modified: Long)

@Composable
internal fun StorageCleanup(app: MobileApp) {
    var selected by remember { mutableStateOf<CleanupScope?>(null) }
    var revision by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    var report by remember { mutableStateOf("") }
    val context = app.context
    suspend fun protectedPaths(): Set<String> {
        val media = app.media.toList()
        val queue = app.queue.tasks.toList()
        return withContext(Dispatchers.Default) {
            val paths = mutableSetOf<String>()
            fun collect(value: Any?) {
                when (value) {
                    is String -> if (value.startsWith('/')) paths.add(value)
                    is JSONObject -> value.keys().forEach { collect(value.opt(it)) }
                    is JSONArray -> for (index in 0 until value.length()) collect(value.opt(index))
                }
            }
            for (item in media + queue.map { it.item }) {
                paths += item.path
                collect(item.graph)
            }
            queue.forEach { task -> task.outputs.forEach { paths += it.location } }
            paths
        }
    }
    val blocked = app.queue.loading || app.queue.storageError.isNotBlank()
    val groups by produceState<Map<CleanupScope, List<CleanupEntry>>?>(null, revision, blocked) {
        value = null
        if (blocked) return@produceState
        val protected = protectedPaths()
        value = withContext(Dispatchers.IO) {
            CleanupScope.entries.associateWith { scope ->
                cleanupCandidates(context.cacheDir, context.filesDir, scope, System.currentTimeMillis())
                    .filterNot { it.path in protected }.map { CleanupEntry(it, it.length(), it.lastModified()) }
            }
        }
    }
    fun title(scope: CleanupScope) = when (scope) {
        CleanupScope.Temporary -> app.t("临时缓存", "Temporary cache")
        CleanupScope.Appearance -> app.t("导入的字体与壁纸", "Imported fonts and wallpapers")
    }
    Panel {
        Text(app.t("仅清理一天前生成的临时文件。外观素材可单独清理，项目、配置库和输出文件会保留。",
            "Remove temporary files older than one day. Imported fonts and wallpapers are a separate choice. Projects, presets and outputs are kept."))
        if (app.queue.storageError.isNotBlank()) Text(app.t("无法读取队列引用，已暂停清理。", "Cleanup paused because queue history is unavailable."),
            color = MaterialTheme.colorScheme.error)
        else if (busy || groups == null) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        groups?.forEach { (scope, entries) ->
            SettingRow(title(scope), Formatter.formatFileSize(context, entries.sumOf { it.size })) {
                TextButton(onClick = { selected = scope }, enabled = !busy && entries.isNotEmpty() && app.queue.activeCount == 0) {
                    Text(app.t("清理", "Clean"))
                }
            }
        }
        if (app.queue.activeCount > 0) Text(app.t("请在队列停止后清理。", "Wait for running tasks to finish."))
        if (report.isNotBlank()) Text(report)
        TextButton(onClick = { revision++ }, enabled = !busy) { Text(app.t("重新扫描", "Scan again")) }
    }
    selected?.let { scope ->
        val entries = groups?.get(scope).orEmpty()
        val size = Formatter.formatFileSize(context, entries.sumOf { it.size })
        ConfirmDialog(title(scope), if (scope == CleanupScope.Appearance)
            app.t("删除导入的素材（$size）？使用中的素材将恢复为默认值。", "Delete imported assets ($size)? Active assets will reset to defaults.")
        else app.t("永久删除 $size 临时文件？", "Permanently delete $size of temporary files?"), { selected = null }) {
            selected = null
            if (app.queue.activeCount == 0) app.runJob {
                busy = true
                try {
                    val protected = protectedPaths()
                    if (app.queue.activeCount > 0 || app.queue.loading || app.queue.storageError.isNotBlank()) return@runJob
                    val safe = entries.filterNot { it.file.path in protected }
                    val removed = withContext(Dispatchers.IO) {
                        safe.filter { (file, bytes, modified) -> file.lastModified() == modified && file.length() == bytes &&
                            file.canonicalFile == file.absoluteFile && file.delete() }
                    }
                    for (key in listOf("backgroundImage", "fontFamily")) {
                        if (removed.any { it.file.path == app.settings.optString(key) }) app.put(key, "")
                    }
                    val freed = Formatter.formatFileSize(context, removed.sumOf { it.size })
                    val skipped = entries.size - removed.size
                    report = app.t("已释放 $freed，跳过 $skipped 项。", "Freed $freed. Skipped $skipped files.")
                    revision++
                } finally { busy = false }
            }
        }
    }
}
