package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.security.MessageDigest

internal fun File.readPresetBytes(): ByteArray {
    require(length() <= PRESET_MAX_BYTES) { "配置文件超过 16 MiB / Configuration exceeds 16 MiB" }
    return readBytes().also { require(it.size <= PRESET_MAX_BYTES) }
}

internal fun File.readPresetJson(): Any = parsePresetJson(readPresetBytes().decodeToString(throwOnInvalidSequence = true))

internal data class PresetSnapshot(
    val entries: List<LibraryPreset> = emptyList(),
    val damaged: Int = 0,
    val failure: String? = null,
)

/** Serialized by ConfigLibrary. All reads and atomic replacements run on IO. */
internal class PresetFiles(baseDir: File) {
    private val library = File(baseDir, "ffmpegpp_gui/config_library.json")
    private val quickDir = File(baseDir, "quick_configs")
    private val revisions = mutableMapOf<File, List<Byte>>()
    private var records = emptyList<Any>()
    private var loaded = false
    private val safeId = Regex("[a-zA-Z0-9_-]+")

    private fun fingerprint(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).toList()

    private fun read(file: File): Any {
        val bytes = file.readPresetBytes()
        val result = parsePresetJson(bytes.decodeToString(throwOnInvalidSequence = true))
        revisions[file] = fingerprint(bytes)
        return result
    }

    fun load(): PresetSnapshot {
        revisions.clear()
        loaded = false
        records = emptyList()
        var damaged = 0
        val result = mutableListOf<LibraryPreset>()
        val ids = hashSetOf<String>()
        val load = runCatching {
            val rows = if (Files.notExists(library.toPath())) JSONArray() else read(library) as JSONArray
            records = List(rows.length()) { index ->
                val row = rows.get(index)
                val entry = runCatching { LibraryPreset.node(JSONObject(row.toString())) }.getOrNull()
                if (row !is JSONObject || entry == null || !ids.add(entry.id)) {
                    damaged++
                    row // Opaque record retained at its original position on later saves.
                } else {
                    result += entry
                    entry
                }
            }
            loaded = true
        }
        if (quickDir.exists()) {
            for (file in quickDir.listFiles().orEmpty()) {
                if (!file.name.endsWith(".fppq.json")) continue
                val id = file.name.removeSuffix(".fppq.json")
                val entry = runCatching {
                    require(safeId.matches(id))
                    LibraryPreset.quick((read(file) as JSONObject).put("id", id))
                }.getOrNull()
                if (entry != null) result += entry else damaged++
            }
        }
        return PresetSnapshot(result.sortedByDescending { it.data.presetText("updated_at") }, damaged,
            load.exceptionOrNull()?.let { it.message ?: it.javaClass.simpleName })
    }

    private fun checkRevision(target: File) {
        val actual = if (Files.notExists(target.toPath())) null else fingerprint(target.readPresetBytes())
        check(revisions[target] == actual) { "文件已更改，请重新加载 / File changed, reload before saving" }
    }

    private fun replace(target: File, json: String) {
        val bytes = json.toByteArray()
        require(bytes.size <= PRESET_MAX_BYTES) { "配置超过 16 MiB / Configuration exceeds 16 MiB" }
        val dir = requireNotNull(target.parentFile)
        check(dir.isDirectory || dir.mkdirs()) { "无法创建配置目录 / Cannot create config folder" }
        val temp = File.createTempFile(".preset-", ".tmp", dir)
        try {
            FileOutputStream(temp).use { it.write(bytes); it.fd.sync() }
            checkRevision(target)
            Files.move(temp.toPath(), target.toPath(), REPLACE_EXISTING, ATOMIC_MOVE)
            revisions[target] = fingerprint(bytes)
        } finally {
            temp.delete()
        }
    }

    // A conversion may atomically replace the legacy row with a new ID, or append a copy.
    fun commit(previous: LibraryPreset?, updated: LibraryPreset?) {
        val entry = requireNotNull(previous ?: updated)
        if (entry.quick) {
            require(safeId.matches(entry.id) && (updated == null || (updated.quick && updated.id == entry.id)))
            val file = File(quickDir, entry.id + ".fppq.json")
            check((previous != null) == (file in revisions)) { "快捷配置冲突 / Quick configuration conflict" }
            if (updated == null) {
                checkRevision(file)
                Files.delete(file.toPath())
                revisions.remove(file)
            } else replace(file, updated.data.toString())
            return
        }
        check(loaded) { "请先重新加载配置库 / Reload the configuration library first" }
        val next = records.toMutableList()
        if (previous == null) next.add(requireNotNull(updated))
        else {
            val index = next.indexOf(previous)
            check(index >= 0) { "配置已更改 / Configuration has changed" }
            if (updated == null) next.removeAt(index) else next[index] = updated
        }
        val rows = JSONArray()
        next.forEach { rows.put(if (it is LibraryPreset) it.data else it) }
        replace(library, rows.toString())
        records = next
    }
}
