package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.time.Instant
import java.util.UUID

internal const val PRESET_MAX_BYTES = 16 * 1024 * 1024
internal val presetKinds = listOf("video", "image", "audio")
internal fun presetId() = UUID.randomUUID().toString()
internal fun JSONObject.presetText(key: String) = opt(key) as? String ?: ""
internal fun JSONObject.presetCopy() = JSONObject(toString())
internal fun JSONObject.isReadOnlyPreset() = has("_fppx3_read_only") && opt("_fppx3_read_only") != false

// Unlike optJSONObject/mapNotNull, a malformed element cannot disappear on re-save.
internal fun JSONObject.presetObjects(key: String): List<JSONObject> {
    if (!has(key)) return emptyList()
    val list = getJSONArray(key)
    return List(list.length()) { list.getJSONObject(it) }
}

internal fun parsePresetJson(text: String): Any {
    val input = JSONTokener(text.removePrefix("\uFEFF"))
    val result = input.nextValue()
    require(input.nextClean() == '\u0000') { "JSON 末尾存在多余内容 / Unexpected trailing JSON" }
    return result
}

internal fun uniquePresetName(raw: String, taken: Collection<String>): String {
    val name = raw.trim().ifBlank { "Preset" }
    val used = taken.mapTo(hashSetOf()) { it.trim().lowercase() }
    if (name.lowercase() !in used) return name
    var index = 2
    while ("$name ($index)".lowercase() in used) index++
    return "$name ($index)"
}

internal fun inferPresetKind(items: List<JSONObject>): String {
    val keys = items.map { it.presetText("key").trim().lowercase() }
    val signatures = items.flatMap { item ->
        val params = item.optJSONObject("params") ?: return@flatMap emptyList()
        params.keys().asSequence().map { "$it:" + params.opt(it) }.toList()
    }.joinToString("|").lowercase()
    if (keys.any { it in setOf("sample_rate", "channels", "normalize") }) return "audio"
    if ("resize" in keys || "filters" in keys) return "image"
    if ("compress" in keys) {
        if ("codec:" in signatures || "preset:" in signatures) return "video"
        if ("quality:" in signatures || Regex("format:(jpg|jpeg|png|webp)").containsMatchIn(signatures)) return "image"
    }
    if ("convert_format" in keys && Regex("format:(jpg|jpeg|png|webp|bmp|tiff|gif)").containsMatchIn(signatures)) return "image"
    return "video"
}

private fun quickKind(data: JSONObject): String {
    if (!data.has("file_type")) return inferPresetKind(data.presetObjects("items"))
    val value = data.opt("file_type")
    if (value is Number) presetKinds.getOrNull(value.toInt())?.let { return it }
    return when ((value as? String).orEmpty().trim().lowercase()) {
        "video", "movie", "videos" -> "video"
        "image", "photo", "picture", "images" -> "image"
        "audio", "sound", "music", "audios" -> "audio"
        else -> throw IllegalArgumentException("未知媒体类型 / Unknown media type: $value")
    }
}

private fun JSONObject.checkStrings(vararg keys: String) {
    for (key in keys) require(isNull(key) || opt(key) is String) { "无效的文本字段 / Invalid text field: $key" }
}

private fun validatePresetNodes(data: JSONObject) {
    for (node in data.presetObjects("nodes")) {
        require(node.presetText("id").isNotBlank() && node.presetText("type").isNotBlank()) {
            "节点缺少标识或类型 / Missing node ID or type"
        }
        if (!node.isNull("params")) node.getJSONObject("params")
        node.checkStrings("gate", "gateType")
        for (key in arrayOf("x", "y")) require(node.isNull(key) || node.opt(key) is Number) { "Invalid node $key" }
    }
}

// Remap only known references. Opaque extension fields may contain arbitrary strings.
internal fun JSONObject.freshPresetGraph(): JSONObject {
    val copy = presetCopy()
    val ids = mutableMapOf<String, String>()
    for (node in copy.presetObjects("nodes")) {
        val oldId = node.editorId
        require(oldId.isNotBlank() && oldId !in ids) { "节点标识无效或重复 / Invalid or duplicate ID: $oldId" }
        val fresh = presetId()
        ids[oldId] = fresh
        node.put("id", fresh)
    }
    for (edge in copy.presetObjects("connections")) {
        edge.put("id", presetId())
        ids[edge.editorFrom]?.let { edge.put("from", it) }
        ids[edge.editorTo]?.let { edge.put("to", it) }
    }
    for (block in copy.presetObjects("logicBlocks")) {
        block.put("id", presetId())
        val children = block.optJSONArray("childNodeIds")
        if (children != null) for (index in 0 until children.length()) {
            ids[children.optString(index)]?.let { children.put(index, it) }
        }
        if (block.editorType in editorBlockTypes) {
            val selections = block.editorParams.optJSONArray("selections") ?: continue
            for (index in 0 until selections.length()) {
                val selection = selections.optJSONObject(index) ?: continue
                ids[selection.presetText("nodeId")]?.let { selection.put("nodeId", it) }
            }
        }
    }
    if (copy.has("documentId")) copy.put("documentId", presetId())
    return copy
}

// Preserve unknown document metadata, plugin snapshots and disabled quick items.
// Published documents are treated as immutable. Editors always receive a deep copy.
internal class LibraryPreset private constructor(val data: JSONObject, val quick: Boolean) {
    val id = data.getString("id")
    val name = data.presetText("name")
    val description = data.presetText("description")
    val format = if (quick) "quick" else data.presetText("format").ifBlank { "legacy" }
    val protectedGraph = !quick && graph.isReadOnlyPreset()
    val editable = quick || (format in setOf("v2", "v3") && !protectedGraph)
    val graph: JSONObject get() = data.getJSONObject("graph")
    val kind: String get() = if (quick) data.getString("file_type") else graph.presetObjects("nodes")
        .firstOrNull { it.presetText("type") == "start" && it.isNull("gate") }
        ?.optJSONObject("params")?.presetText("file_media_type").orEmpty()
        .ifBlank { data.presetText("kind") }
    val count: Int get() = if (quick) (data.optJSONArray("nodes") ?: data.optJSONArray("items"))?.length() ?: 0
        else graph.optJSONArray("nodes")?.length() ?: 0

    fun changed(name: String = this.name, description: String = this.description,
                asCopy: Boolean = false, convert: Boolean = false, newGraph: JSONObject? = null): LibraryPreset {
        require(!protectedGraph || (!convert && newGraph == null)) { "只读扩展不可转换 / Cannot convert read-only extensions" }
        val now = Instant.now().toString()
        val next = data.presetCopy().put("name", name.trim()).put("description", description)
            .put("updated_at", now)
        if (asCopy) next.put("id", presetId()).put("created_at", now)
        if (newGraph != null) next.put("graph", newGraph.presetCopy())
        else if (asCopy && !quick && editable && !convert) next.put("graph", graph.freshPresetGraph())
        if (convert || newGraph != null) next.put("format", "v3")
        return if (quick) quick(next) else node(next)
    }

    companion object {
        fun node(raw: JSONObject): LibraryPreset {
            raw.checkStrings("id", "name", "description", "updated_at", "format")
            if (raw.presetText("id").isBlank()) raw.put("id", presetId())
            if (raw.isNull("graph")) raw.put("graph", JSONObject())
            val graph = raw.getJSONObject("graph")
            validatePresetNodes(graph)
            for (edge in graph.presetObjects("connections")) {
                require(listOf("id", "from", "to").all { edge.presetText(it).isNotBlank() }) {
                    "连接字段无效 / Invalid graph connection"
                }
            }
            graph.presetObjects("logicBlocks")
            return LibraryPreset(raw, false)
        }

        fun fromGraph(name: String, graph: JSONObject, kind: String = "", format: String = "v3",
                      description: String = ""): LibraryPreset = node(JSONObject().put("id", presetId())
            .put("name", name).put("description", description).put("format", format)
            .put("graph", graph.presetCopy()).put("kind", kind).put("updated_at", Instant.now().toString()))

        fun quick(raw: JSONObject): LibraryPreset {
            raw.checkStrings("id", "name", "description", "created_at", "updated_at")
            require(raw.optJSONArray("nodes") != null || raw.optJSONArray("items") != null) {
                "缺少快捷配置数据 / Missing quick configuration data"
            }
            // Flutter's nullable nodes distinguish legacy items from an explicitly empty workflow.
            if (raw.isNull("nodes")) raw.remove("nodes")
            if (raw.isNull("items")) raw.put("items", JSONArray())
            for (key in arrayOf("input_params", "output_params")) if (!raw.isNull(key)) raw.getJSONObject(key)
            for (item in raw.presetObjects("items")) {
                require(item.presetText("key").isNotBlank() && (item.isNull("enabled") || item.opt("enabled") is Boolean)) {
                    "无效的快捷项 / Invalid quick item"
                }
                if (!item.isNull("params")) item.getJSONObject("params")
                item.checkStrings("title", "title_zh", "title_en")
            }
            validatePresetNodes(raw)
            if (raw.presetText("id").isBlank()) raw.put("id", presetId())
            raw.put("file_type", quickKind(raw))
            for (node in raw.presetObjects("nodes")) if (node.isNull("params")) node.put("params", JSONObject())
            return LibraryPreset(raw, true)
        }

        fun emptyQuick(name: String, kind: String) = quick(JSONObject().put("name", name)
            .put("file_type", kind).put("nodes", JSONArray()).put("created_at", Instant.now().toString()))
    }
}
