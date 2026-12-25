package com.ffmpegpp.ffmpegpp_gui

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.webkit.MimeTypeMap
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files

internal fun queueMime(name: String): String = MimeTypeMap.getSingleton()
    .getMimeTypeFromExtension(File(name).extension.lowercase()) ?: "application/octet-stream"

internal fun transferQueueFile(
    input: InputStream, output: OutputStream, expectedBytes: Long, checkActive: () -> Unit,
): Long {
    val buffer = ByteArray(128 * 1024)
    var size = 0L
    while (true) {
        checkActive()
        val count = input.read(buffer)
        if (count < 0) break
        output.write(buffer, 0, count)
        size += count
    }
    check(size > 0) { "空文件 / Empty file" }
    check(expectedBytes <= 0L || size == expectedBytes) { "文件复制不完整 / Incomplete copy" }
    return size
}

/** Only the compiler-created files inside this run can be published, retried or deleted. */
internal fun checkedProduct(root: File, path: String): File {
    val file = File(path)
    require(file.canonicalFile.parentFile == root.canonicalFile && !Files.isSymbolicLink(file.toPath())) {
        "无效的输出文件 / Invalid queue output: $path"
    }
    return file
}

internal fun queueProductFiles(source: File): List<File> {
    val files = if (source.isDirectory) source.listFiles()?.sortedBy { it.name }.orEmpty() else listOf(source)
    check(files.isNotEmpty() && files.all { it.isFile && !Files.isSymbolicLink(it.toPath()) && it.length() > 0 }) {
        "未生成有效产物 / Missing or empty output: $source"
    }
    return files
}

/** Atomic reservation handles simultaneous tasks and preserves existing, even empty, files. */
internal fun reserveQueueOutput(folder: File, filename: String, directory: Boolean): File {
    check(folder.isDirectory || folder.mkdirs() || folder.isDirectory) { "无法创建目录 / Cannot create directory: $folder" }
    val name = safeFileName(filename)
    val suffix = if (directory || '.' !in name) "" else "." + name.substringAfterLast('.')
    val base = name.removeSuffix(suffix)
    for (i in 1..100000) {
        val candidate = File(folder, if (i == 1) name else "${base}_$i$suffix")
        if (if (directory) candidate.mkdir() else candidate.createNewFile()) return candidate
        if (!candidate.exists()) throw IOException("无法写入 / Cannot write: $candidate")
    }
    throw IOException("同名文件过多 / Too many files named $name")
}

internal fun publishQueueFile(source: File, folder: File, checkActive: () -> Unit): QueueOutput {
    val files = queueProductFiles(source)
    val directory = source.isDirectory
    checkActive()
    val target = reserveQueueOutput(folder, source.name, directory)
    try {
        // Move a frame set as a single unit or keep the staged set intact for recovery.
        if (directory) {
            val total = files.sumOf { it.length() }
            checkActive()
            if (source.renameTo(target)) return QueueOutput(target.path, target.name, total, true, files.size)
        }
        var bytes = 0L
        for (file in files) {
            checkActive()
            val to = if (directory) reserveQueueOutput(target, file.name, false) else target
            // Both paths are ours. Rename when possible to avoid duplicating a multi-GB encode.
            val size = file.length()
            if (directory || !file.renameTo(to)) {
                file.inputStream().use { input ->
                    to.outputStream().use { output -> transferQueueFile(input, output, size, checkActive) }
                }
            }
            bytes += size
        }
        return QueueOutput(target.path, target.name, bytes, directory, files.size)
    } catch (e: Throwable) {
        target.deleteRecursively()
        throw e
    }
}

private fun ContentResolver.displayName(uri: Uri, fallback: String): String = runCatching {
    query(uri, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { cursor ->
        if (cursor.moveToFirst()) cursor.getString(0) else null
    }
}.getOrNull() ?: fallback

private fun ContentResolver.create(parent: Uri, name: String, directory: Boolean): Uri =
    checkNotNull(DocumentsContract.createDocument(this, parent,
        if (directory) Document.MIME_TYPE_DIR else queueMime(name), safeFileName(name))) {
        "无法在所选目录创建文件 / Cannot create in the selected folder: $name"
    }

private fun QueueOutput.input(context: Context): InputStream = if (location.startsWith("content://")) {
    checkNotNull(context.contentResolver.openInputStream(Uri.parse(location))) { "无法读取 / Cannot read $name" }
} else File(location).inputStream()

internal fun copyQueueDocument(context: Context, file: QueueOutput, to: Uri, checkActive: () -> Unit = {}): Long {
    require(!file.directory && file.location != to.toString()) { "请选择另一文件 / Choose a different file" }
    if (file.location.startsWith("content://")) {
        // The tree and standalone URIs may address the same provider document. Opening it
        // with "wt" before comparing IDs would truncate the source as well.
        val from = Uri.parse(file.location)
        if (from.authority == to.authority) {
            val sourceId = runCatching { DocumentsContract.getDocumentId(from) }.getOrNull()
            val targetId = runCatching { DocumentsContract.getDocumentId(to) }.getOrNull()
            require(sourceId == null || sourceId != targetId) { "请选择另一文件 / Choose a different file" }
        }
    }
    checkActive()
    return file.input(context).use { input ->
        checkNotNull(context.contentResolver.openOutputStream(to, "wt")) { "无法写入 / Cannot write: $to" }
            .use { output -> transferQueueFile(input, output, file.bytes, checkActive) }
    }
}

/** Each tree export creates its own document. Never overwrite a prior export on a retry. */
internal fun publishQueueTree(
    context: Context, tree: Uri, name: String, directory: Boolean, files: List<QueueOutput>, checkActive: () -> Unit,
): QueueOutput {
    require(tree.scheme == "content" && DocumentsContract.isTreeUri(tree) && files.isNotEmpty())
    require(directory || files.size == 1)
    val resolver = context.contentResolver
    val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
    checkActive()
    val document = resolver.create(root, name, directory)
    try {
        var bytes = 0L
        for (source in files) {
            checkActive()
            val dest = if (directory) resolver.create(document, source.name, false) else document
            bytes += copyQueueDocument(context, source, dest, checkActive)
        }
        return QueueOutput(document.toString(), resolver.displayName(document, name), bytes, directory, files.size)
    } catch (e: Throwable) {
        runCatching { DocumentsContract.deleteDocument(resolver, document) }
        throw e
    }
}

internal fun publishQueueOutput(context: Context, source: File, destination: String, checkActive: () -> Unit): QueueOutput {
    if (destination.startsWith("content://")) {
        val files = queueProductFiles(source).map { QueueOutput(it.path, it.name, it.length()) }
        return publishQueueTree(context, Uri.parse(destination), source.name, source.isDirectory, files, checkActive)
    }
    val folder = if (destination.isBlank()) File(context.filesDir, "outputs") else File(destination)
    require(folder.isAbsolute) { "请使用绝对路径或选择目录 / Use an absolute path or pick a folder: $destination" }
    return publishQueueFile(source, folder, checkActive)
}

internal fun listQueueDirectory(context: Context, directory: QueueOutput): List<QueueOutput> {
    if (!directory.location.startsWith("content://")) {
        return queueProductFiles(File(directory.location)).map { QueueOutput(it.path, it.name, it.length()) }
    }
    val uri = Uri.parse(directory.location)
    val children = DocumentsContract.buildChildDocumentsUriUsingTree(uri, DocumentsContract.getDocumentId(uri))
    val columns = arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE, Document.COLUMN_MIME_TYPE)
    val result = mutableListOf<QueueOutput>()
    checkNotNull(context.contentResolver.query(children, columns, null, null, null)).use { cursor ->
        while (cursor.moveToNext()) {
            if (cursor.getString(3) == Document.MIME_TYPE_DIR) continue
            val child = DocumentsContract.buildDocumentUriUsingTree(uri, cursor.getString(0))
            result.add(QueueOutput(child.toString(), cursor.getString(1) ?: "media", cursor.getLong(2)))
        }
    }
    return result.sortedBy { it.name }
}

internal fun MobileApp.openQueueOutput(output: QueueOutput, share: Boolean = false) {
    if (!output.location.startsWith("content://")) {
        if (share) share(File(output.location)) else open(File(output.location))
        return
    }
    runJob {
        val uri = Uri.parse(output.location)
        val mime = queueMime(output.name)
        val view = if (share) Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
            else Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
        view.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity((if (share) Intent.createChooser(view, null) else view).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

/** A published file is a direct child of the chosen tree, or of a known frame folder.
 * Provider document IDs are opaque. Never infer their parents by splitting an ID. */
internal fun QueueOutput.containingFolder(parent: QueueOutput? = null): Uri? {
    if (directory) return null
    if (location.startsWith("content://")) {
        return runCatching {
            val uri = Uri.parse(location)
            require(DocumentsContract.isTreeUri(uri) && DocumentsContract.getDocumentId(uri).isNotBlank())
            val root = DocumentsContract.getTreeDocumentId(uri)
            if (parent == null) DocumentsContract.buildDocumentUriUsingTree(uri, root)
            else Uri.parse(parent.location).also {
                require(parent.directory && it.scheme == "content" && it.authority == uri.authority &&
                    DocumentsContract.getTreeDocumentId(it) == root && DocumentsContract.getDocumentId(it).isNotBlank())
            }
        }.getOrNull()
    }
    val folder = File(location).parentFile ?: return null
    if (!folder.isAbsolute || folder.normalize() != folder) return null
    val primary = android.os.Environment.getExternalStorageDirectory()
    val volume = if (folder.startsWith(primary)) primary else {
        val id = folder.path.removePrefix("/storage/").substringBefore('/')
        if (!id.matches(Regex("[0-9a-fA-F]{4}-[0-9a-fA-F]{4}"))) return null
        File("/storage", id)
    }
    val relative = folder.relativeTo(volume).path
    if (relative.substringBefore('/') == "Android") return null
    val id = if (volume == primary) "primary" else volume.name
    return DocumentsContract.buildDocumentUri("com.android.externalstorage.documents", "$id:$relative")
}

internal fun MobileApp.revealQueueOutput(output: QueueOutput, folder: Uri) {
    val intent = Intent(Intent.ACTION_VIEW).setDataAndType(folder, Document.MIME_TYPE_DIR)
        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    if (output.location.startsWith("content://")) intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    try {
        context.startActivity(intent)
    } catch (_: android.content.ActivityNotFoundException) {
        openQueueOutput(output)
    } catch (_: SecurityException) {
        openQueueOutput(output)
    }
}
