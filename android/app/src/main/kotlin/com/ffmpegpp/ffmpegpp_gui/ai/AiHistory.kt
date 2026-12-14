package com.ffmpegpp.ffmpegpp_gui

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.util.JsonReader
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.util.Base64

internal const val aiImageLimit = 8 * 1024 * 1024
private const val aiHistoryLimit = 16 * 1024 * 1024
private val historyLock = Mutex()

internal fun aiMime(bytes: ByteArray): String {
    fun starts(vararg values: Int) = bytes.size >= values.size && values.indices.all { bytes[it].toInt() and 255 == values[it] }
    return when {
        starts(137, 80, 78, 71, 13, 10, 26, 10) -> "image/png"
        starts(255, 216, 255) -> "image/jpeg"
        starts(71, 73, 70, 56) -> "image/gif"
        bytes.size >= 12 && starts(82, 73, 70, 70) && String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" -> "image/webp"
        else -> "application/octet-stream"
    }
}
internal data class AiAttachment(val name: String, val path: String, val size: Long, val mime: String) {
    val image get() = mime.startsWith("image/") && size in 1..aiImageLimit.toLong()
    fun json() = JSONObject().put("type", "attachment").put("name", name).put("path", path)
        .put("size", size).put("mimeType", mime).put("managed", true)
    fun owned(root: File): File? {
        val owned = File(root, "ai_attachments").absoluteFile
        val candidate = File(path).absoluteFile
        return candidate.takeIf { it.parentFile == owned && it.name.matches(Regex("[a-fA-F0-9-]{36}")) && it.canonicalFile == it && owned.canonicalFile == owned }
    }
    companion object {
        suspend fun pick(context: Context, uri: Uri): AiAttachment = withContext(Dispatchers.IO) {
            require(uri.scheme == "content")
            val resolver = context.contentResolver
            val title = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            }
            val folder = File(context.filesDir, "ai_attachments").apply { mkdirs() }
            val file = File(folder, uid())
            check(file.createNewFile())
            try {
                requireNotNull(resolver.openInputStream(uri)).use { source ->
                    file.outputStream().use { output ->
                        val buffer = ByteArray(65536)
                        var bytes = 0
                        while (true) {
                            ensureActive()
                            val n = source.read(buffer)
                            if (n < 0) break
                            bytes += n
                            require(bytes <= 64 * 1024 * 1024)
                            output.write(buffer, 0, n)
                        }
                    }
                }
                val head = ByteArray(12)
                val length = file.inputStream().use { it.read(head) }.coerceAtLeast(0)
                AiAttachment(safeFileName(title), file.absolutePath, file.length(), aiMime(head.copyOf(length)))
            } catch (error: Throwable) { file.delete(); throw error }
        }
    }
}

internal data class AiMessage(val role: String, val text: String, val files: List<AiAttachment> = emptyList(),
    val model: String = "", val tokens: Int = 0, val uid: String = java.util.UUID.randomUUID().toString()) {
    fun json() = JSONObject().put("role", role).put("content", text).put("model", model).put("out", tokens)
        .put("blocks", JSONArray(files.map { it.json() }))
    companion object {
        fun from(row: JSONObject) = AiMessage(row.aiString("role", "assistant"), row.aiString("content"),
            row.aiRows("blocks").filter { it.aiString("type") == "attachment" }.take(8).map {
                AiAttachment(it.aiString("name"), it.aiString("path"), it.optLong("size"), it.aiString("mimeType"))
            }, row.aiString("model"), row.optInt("out", row.optInt("outputTokens")) + row.optInt("in", row.optInt("inputTokens")))
    }
}
internal data class AiSession(val key: String = "session_${System.currentTimeMillis()}_${uid()}.json", val title: String = "",
    val provider: String = "", val model: String = "", val messages: List<AiMessage> = emptyList(), val tokens: Int = 0) {
    fun json() = JSONObject().put("title", title).put("provider", provider).put("model", model)
        .put("saved_at", Instant.now().toString()).put("total_tokens", tokens).put("messages", JSONArray(messages.map { it.json() }))
    companion object {
        fun read(key: String, row: JSONObject): AiSession {
            require(row.optJSONArray("messages") != null)
            val messages = row.aiRows("messages").map(AiMessage::from)
            val total = if (row.has("total_in") || row.has("total_out")) row.optInt("total_in") + row.optInt("total_out") else messages.sumOf { it.tokens }
            return AiSession(key, row.aiString("title"), row.aiString("provider"), row.aiString("model"), messages, row.optInt("total_tokens", total))
        }
    }
}
internal data class AiHistoryEntry(val key: String, val title: String, val model: String, val time: Long)
internal class AiHistory(private val root: File) {
    private val folder = File(root, "ai_history")
    private val pattern = Regex("session_[a-zA-Z0-9_-]+[.]json")
    private fun file(key: String): File {
        require(key.matches(pattern))
        return File(folder, key).also { require(it.canonicalFile == it.absoluteFile) }
    }
    private suspend fun <T> disk(action: () -> T) = historyLock.withLock { withContext(Dispatchers.IO) { action() } }
    private fun entries() = folder.listFiles().orEmpty().filter { it.name.matches(pattern) && it.isFile && it.canonicalFile == it.absoluteFile }
    suspend fun list() = disk {
        entries().sortedByDescending { it.lastModified() }.map { candidate ->
            var title = candidate.name
            var model = ""
            if (candidate.length() <= aiHistoryLimit) runCatching {
                JsonReader(candidate.bufferedReader()).use { reader ->
                    reader.beginObject()
                    while (reader.hasNext()) when (reader.nextName()) {
                        "title" -> title = reader.nextString()
                        "model" -> model = reader.nextString()
                        "messages" -> break
                        else -> reader.skipValue()
                    }
                }
            }
            AiHistoryEntry(candidate.name, title, model, candidate.lastModified())
        }
    }
    private fun store(key: String) = DocumentStore(file(key), aiHistoryLimit)
    suspend fun save(session: AiSession) = disk {
        if (session.messages.any { it.role == "user" }) { folder.mkdirs(); store(session.key).write(session.json().toString()) }
    }
    suspend fun rename(key: String, name: String) = disk {
        val document = store(key)
        val row = requireNotNull(document.load { JSONObject(it) })
        document.write(row.put("title", name).toString())
    }
    suspend fun load(key: String) = disk { requireNotNull(store(key).load { AiSession.read(key, JSONObject(it)) }) }
    suspend fun remove(key: String?) = disk {
        val targets = if (key == null) entries() else listOf(file(key))
        for (item in targets) {
            val rows = runCatching { store(item.name).load { JSONObject(it) }?.aiRows("messages") }.getOrNull().orEmpty()
            check(item.delete() || !item.exists())
            // Only UUID-managed copies created by this app are eligible for cleanup.
            for (entry in rows) for (attachment in AiMessage.from(entry).files) runCatching { attachment.owned(root)?.delete() }
        }
    }
}

/** Reserve space for output and the latest question first. Never truncate JSON tool results mid-turn. */
internal fun aiTokenCost(text: String): Int = 4 + text.sumOf { if (it.code < 128) 1L else 3L }.div(3).toInt()
internal fun aiContext(root: File, messages: List<AiMessage>, vision: Boolean, budget: Int): List<AiTurn> {
    var available = budget
    var remaining = 20 * 1024 * 1024
    val turns = mutableListOf<AiTurn>()
    for (message in messages.asReversed()) {
        if (message.role !in listOf("user", "assistant")) continue
        val text = buildString {
            append(message.text)
            if (message.files.isNotEmpty()) append("\nLocal attachments (only inline images are uploaded):")
            for (f in message.files) append("\n").append(JSONObject().put("name", f.name).put("bytes", f.size).put("mime", f.mime))
        }
        if (text.isBlank()) continue
        available -= aiTokenCost(text)
        if (available < 0) break
        val images = mutableListOf<AiImage>()
        if (vision && message.role == "user") for (f in message.files) {
            if (!f.image || f.size > remaining || available < 1024) continue
            val image = runCatching {
                val src = f.owned(root)?.takeIf { it.length() == f.size } ?: return@runCatching null
                val bytes = ByteArray(f.size.toInt())
                src.inputStream().use { java.io.DataInputStream(it).readFully(bytes) }
                val mime = aiMime(bytes)
                if (mime.startsWith("image/")) AiImage(mime, Base64.getEncoder().encodeToString(bytes)) else null
            }.getOrNull() ?: continue
            remaining -= f.size.toInt(); available -= 1024; images.add(image)
        }
        turns.add(AiTurn(message.role, text, images))
    }
    return turns.asReversed().dropWhile { it.role != "user" }
}
