package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Base64

private const val JSON_FORMAT = "ffmpegpp.quick-config"
private const val PAYLOAD_KEY = "quick_config_json_v1"

internal enum class PresetFormat { V3, V2, LEGACY, JSON }
internal sealed interface PresetImport {
    data object Password : PresetImport
    class Unknown(val ids: List<String>) : PresetImport
    class Preview(val entry: LibraryPreset, val warnings: List<String> = emptyList()) : PresetImport
}

private val supportedQuickFields = setOf("key", "title", "title_zh", "title_en", "params", "enabled")
private val supportedQuickParameters = mapOf(
    "compress" to setOf("codec", "preset", "format", "quality"), "bitrate" to setOf("crf", "bitrate"),
    "crop" to setOf("w", "h", "x", "y"), "rotate" to setOf("angle"), "subtitle" to setOf("subtitle_path", "index"),
    "resize" to setOf("w", "h", "fit"), "convert_format" to setOf("format"),
    "filters" to setOf("brightness", "contrast", "saturation"), "sample_rate" to setOf("rate"),
    "watermark" to emptySet(), "channels" to emptySet(), "normalize" to emptySet(),
)

private fun validateTypedItems(items: List<JSONObject>) {
    val seen = hashSetOf<String>()
    for (item in items) {
        val key = item.getString("key")
        val allowed = supportedQuickParameters[key]
        require(allowed != null && seen.add(key)) { "未知或重复的快捷项 / Unsupported or repeated item: $key" }
        val unknown = (item.keys().asSequence().toSet() - supportedQuickFields) +
            (item.optJSONObject("params")?.keys()?.asSequence()?.toSet().orEmpty() - allowed)
        require(unknown.isEmpty()) { "不支持的快捷参数 / Unsupported fields: $key " + unknown.joinToString() }
    }
}

private fun JSONObject.texts(key: String): List<String> {
    val array = optJSONArray(key) ?: return emptyList()
    return List(array.length()) { array.optString(it) }
}

private fun JSONObject.successData(): JSONObject {
    val data = optJSONObject("data") ?: JSONObject()
    require(optBoolean("success")) {
        data.texts("errors").joinToString("\n").ifBlank { presetText("error").ifBlank { "FPPX 处理失败 / FPPX request failed" } }
    }
    return data
}

/** FPPX parsing and authenticated encryption are entirely handled by the native codec. */
internal class PresetExchange(
    private val cache: File,
    private val knownTypes: Set<String>,
    private val request: suspend (String, JSONObject) -> JSONObject,
) {
    private fun quick(data: JSONObject, defaultName: String): LibraryPreset {
        val entry = LibraryPreset.quick(data.put("id", presetId()))
        for (node in data.presetObjects("nodes")) {
            val type = node.presetText("type")
            require(type == "plugin" || type in knownTypes) { "未知的快捷节点 / Unknown quick node: $type" }
        }
        return entry.changed(name = entry.name.ifBlank { defaultName })
    }

    private fun graph(data: JSONObject, name: String, format: String, description: String): LibraryPreset {
        require(!data.isReadOnlyPreset()) { "此配置包含只读扩展 / Document contains read-only extensions" }
        return LibraryPreset.fromGraph(name, data, format = format, description = description)
    }

    suspend fun decode(file: File, name: String, password: String = "", force: Boolean = false): PresetImport {
        val baseName = name.substringBeforeLast('.').removeSuffix(".fppq")
        if (!name.endsWith(".json", ignoreCase = true)) return nativeImport(file, baseName, password, force, false)
        val raw = file.readPresetJson() as? JSONObject ?: error("配置必须是 JSON 对象 / Expected a JSON object")
        if (raw.has("graph") && raw.presetText("format") != JSON_FORMAT) {
            val format = raw.presetText("format").ifBlank { "legacy" }
            require(format in setOf("legacy", "v2", "v3")) { "未知的配置格式 / Unknown config format" }
            require(!raw.getJSONObject("graph").isReadOnlyPreset()) {
                "此配置包含只读扩展 / Document contains read-only extensions"
            }
            val entry = LibraryPreset.node(raw.put("id", presetId()).put("format", format))
            return PresetImport.Preview(entry.changed(entry.name.ifBlank { baseName }))
        }
        if (raw.has("nodes") && (raw.has("connections") || raw.has("logicBlocks")) && raw.presetText("format") != JSON_FORMAT) {
            return PresetImport.Preview(graph(raw, baseName, "v3", ""))
        }
        if (!raw.has("format")) return PresetImport.Preview(quick(raw, baseName))
        require(raw.presetText("format") == JSON_FORMAT && raw.opt("version") == 1 && raw.opt("encrypted") is Boolean) {
            "不支持的快捷配置格式 / Unsupported quick configuration format"
        }
        if (!raw.getBoolean("encrypted")) return PresetImport.Preview(quick(raw.getJSONObject("config"), baseName))
        require(raw.presetText("encoding") == "fppx2-base64" && raw.opt("payload") is String) {
            "快捷配置加密数据无效 / Invalid encrypted payload"
        }
        val bytes = Base64.getDecoder().decode(raw.getString("payload"))
        val binary = File.createTempFile("quick-in-", ".fppx", cache)
        try {
            binary.writeBytes(bytes)
            return nativeImport(binary, baseName, password, force, true)
        } finally {
            binary.delete()
        }
    }

    private suspend fun nativeImport(file: File, name: String, password: String, force: Boolean, wrapped: Boolean): PresetImport {
        val response = request("fppx_import", JSONObject().put("path", file.absolutePath)
            .put("password", password).put("force", force))
        if (!response.optBoolean("success") && response.optJSONObject("data")?.optBoolean("need_password") == true) {
            return PresetImport.Password
        }
        val data = response.successData()
        val warnings = data.texts("warnings")
        val unknown = data.texts("unknown_type_ids")
        val sourceGraph = data.optJSONObject("graph")
        require(!data.optBoolean("read_only") && sourceGraph?.isReadOnlyPreset() != true) {
            "只读扩展，无法安全保存 / Read-only extensions cannot be resaved: " + data.optJSONObject("format_extensions")
        }
        if (wrapped) {
            val item = data.presetObjects("quick_items").singleOrNull()
            require(data.opt("encrypted") == true && data.optInt("mode") == 2 && item != null &&
                item.presetText("key") == PAYLOAD_KEY && item.opt("enabled") == true) {
                "无效的加密快捷配置 / Invalid encrypted quick configuration"
            }
            return PresetImport.Preview(quick(item.getJSONObject("params"), name), warnings)
        }
        if (sourceGraph == null && unknown.isNotEmpty() && !force) return PresetImport.Unknown(unknown)
        val version = data.optInt("format_version", if (data.optBoolean("is_new_format")) 2 else 1)
        val description = data.presetText("description")
        val entry = if (data.optInt("mode") == 2) {
            if (version >= 3) validateTypedItems(data.presetObjects("quick_items"))
            quick(JSONObject().put("name", name).put("description", description)
                .put("items", data.getJSONArray("quick_items")), name)
        } else {
            val format = if (!data.optBoolean("is_new_format")) "legacy" else if (version >= 3) "v3" else "v2"
            graph(requireNotNull(sourceGraph) { "缺少节点图 / Missing graph" }, name, format, description)
        }
        return PresetImport.Preview(entry, warnings)
    }

    // The caller prepares a validated serial graph for quick FPPX exports. JSON retains all editor data.
    suspend fun encode(file: File, entry: LibraryPreset, format: PresetFormat, password: String, algo: Int,
                       quickGraph: JSONObject? = null): List<String> {
        require(entry.quick || !entry.graph.isReadOnlyPreset()) { "只读配置 / Read-only document" }
        require(format != PresetFormat.LEGACY || password.isEmpty()) { "旧格式不支持加密 / Legacy encryption unsupported" }
        val params = JSONObject().put("path", file.absolutePath).put("description", entry.description)
        if (format == PresetFormat.LEGACY) {
            params.put("graph", if (entry.quick) requireNotNull(quickGraph) else entry.graph)
            return request("fppx_legacy_export", params).successData().texts("warnings")
        }
        val version = if (format == PresetFormat.V2) 2 else 3
        params.put("encrypted", password.isNotEmpty()).put("password", password).put("encrypt_algo", algo)
            .put("format_version", version)
        if (format != PresetFormat.JSON) {
            params.put("mode", 1).put("graph", if (entry.quick) requireNotNull(quickGraph) else entry.graph)
            return export(params, version)
        }
        val json = if (entry.quick) JSONObject().put("format", JSON_FORMAT).put("version", 1)
            .put("encrypted", password.isNotEmpty()) else entry.data
        val warnings = when {
            !entry.quick -> {
                require(password.isEmpty()) { "请使用加密 FPPX / Use encrypted FPPX" }
                emptyList()
            }
            password.isEmpty() -> {
                json.put("config", entry.data)
                emptyList()
            }
            else -> {
                val binary = File.createTempFile("quick-out-", ".fppx", cache)
                try {
                    val item = JSONObject().put("key", PAYLOAD_KEY).put("params", entry.data).put("enabled", true)
                    params.put("path", binary.absolutePath).put("mode", 2).put("quick_items", JSONArray().put(item))
                    val notes = export(params, version)
                    json.put("description", entry.description).put("encoding", "fppx2-base64")
                        .put("payload", Base64.getEncoder().encodeToString(binary.readPresetBytes()))
                    notes
                } finally {
                    binary.delete()
                }
            }
        }
        val bytes = json.toString(2).toByteArray()
        require(bytes.size <= PRESET_MAX_BYTES) { "文件超过 16 MiB / File exceeds 16 MiB" }
        file.writeBytes(bytes)
        return warnings
    }

    private suspend fun export(params: JSONObject, version: Int): List<String> {
        val data = request("fppx2_export", params).successData()
        require(version != 3 || data.optInt("format_version") == 3) {
            "后端未确认 FPPX V3 / Backend did not confirm FPPX V3"
        }
        return data.texts("warnings")
    }
}
