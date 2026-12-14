package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.UUID

internal const val aiTitleInstruction = "Reply with only a short title (max 20 characters) summarizing the conversation. No quotes or punctuation."
internal val aiCapabilities = listOf("chat", "vision", "tools", "embedding", "reasoning")
internal val aiModalities = listOf("text", "image", "voice")
internal fun JSONArray?.aiStrings(): List<String> = if (this == null) emptyList() else
    (0 until length()).mapNotNull { opt(it) as? String }
internal fun JSONObject.aiRows(key: String) = optJSONArray(key)?.let { rows ->
    (0 until rows.length()).mapNotNull { rows.optJSONObject(it) }
}.orEmpty()
internal fun JSONObject.aiString(key: String, fallback: String = "") = opt(key) as? String ?: fallback
internal fun aiText(zh: Boolean, cn: String, en: String) = if (zh) cn else en

internal enum class AiProtocol(val path: String, val label: String) {
    Chat("/chat/completions", "OpenAI Chat"), Responses("/responses", "OpenAI Responses"),
    Messages("/messages", "Anthropic Messages")
}

internal data class AiModel(
    val id: String, val name: String = "", val enabled: Boolean = true,
    val capabilities: List<String> = listOf("chat"), val input: List<String> = listOf("text"),
    val output: List<String> = listOf("text"), val context: Int? = null, val maxTokens: Int? = null,
    val temperature: Double? = null, val topP: Double? = null,
) {
    val label get() = name.ifBlank { id }
    val chat get() = enabled && ("embedding" !in capabilities || "chat" in capabilities)
    val vision get() = "vision" in capabilities || "image" in input
    fun json() = JSONObject().put("id", id).put("display_name", name).put("enabled", enabled)
        .put("capabilities", JSONArray(capabilities)).put("input_modalities", JSONArray(input))
        .put("output_modalities", JSONArray(output)).put("context_window", context)
        .put("max_tokens", maxTokens).put("temperature", temperature).put("top_p", topP)
    companion object {
        fun read(row: JSONObject) = AiModel(
            row.aiString("id").trim(), row.aiString("display_name"), row.optBoolean("enabled", true),
            row.optJSONArray("capabilities").aiStrings().filter { it in aiCapabilities }.distinct().ifEmpty { listOf("chat") },
            row.optJSONArray("input_modalities").aiStrings().filter { it in aiModalities }.distinct().ifEmpty { listOf("text") },
            row.optJSONArray("output_modalities").aiStrings().filter { it in aiModalities }.distinct().ifEmpty { listOf("text") },
            if (row.isNull("context_window")) null else row.optInt("context_window"),
            if (row.isNull("max_tokens")) null else row.optInt("max_tokens"),
            if (row.isNull("temperature")) null else row.optDouble("temperature"),
            if (row.isNull("top_p")) null else row.optDouble("top_p"),
        )
    }
}

private val standardPath = Regex("/(chat/completions|messages|responses)/?$")
internal data class AiProfile(
    val id: String = UUID.randomUUID().toString(), val name: String = "", val group: String = "",
    val enabled: Boolean = true, val protocol: AiProtocol = AiProtocol.Chat,
    val base: String = "https://api.openai.com/v1", val path: String = protocol.path,
    val proxy: String = "", val multi: Boolean = false, val model: String = "",
    val models: List<AiModel> = emptyList(), val context: Int = 128000, val maxTokens: Int = 4096,
    val temperature: Double = .3, val vault: String = "", val source: String = "",
) {
    val endpoint get() = if (path.isBlank()) base else base.trimEnd('/') + "/" + path.trimStart('/')
    val active get() = models.firstOrNull { it.chat && it.id == model } ?: models.firstOrNull { it.chat }
    fun changeProtocol(target: AiProtocol): AiProfile {
        val changed = copy(protocol = target)
        if (path.isNotBlank()) return if (path in AiProtocol.entries.map { it.path }) changed.copy(path = target.path) else changed
        val uri = runCatching { URI(base) }.getOrNull() ?: return changed
        if (standardPath.containsMatchIn(uri.rawPath.orEmpty())) return changed.copy(
            base = base.substringBefore('?').replace(standardPath, target.path) + (uri.rawQuery?.let { "?$it" } ?: ""))
        if (uri.rawQuery == null && (uri.path.orEmpty().trimEnd('/').isEmpty() || Regex("/v[0-9]+/?$").containsMatchIn(uri.path)))
            return changed.copy(path = target.path)
        return changed
    }

    fun discovery(): String {
        var root = base.substringBefore('?').trimEnd('/').replace(standardPath, "")
        if (protocol == AiProtocol.Messages && !Regex("/v[0-9]+$").containsMatchIn(root)) root += "/v1"
        return root + "/models" + if ('?' in base) "?" + base.substringAfter('?') else ""
    }

    // The endpoint query, headers, and every key are kept together in the authenticated vault.
    fun publicJson() = JSONObject().put("id", id).put("name", name).put("enabled", enabled).put("group", group)
        .put("provider", if (protocol == AiProtocol.Messages) "anthropic" else "openai")
        .put("use_responses_api", protocol == AiProtocol.Responses)
        .put("api_url", base.substringBefore('?')).put("api_path", path.substringBefore('?')).put("proxy_url", proxy)
        .put("model", model).put("models", JSONArray(models.map { it.json() }))
        .put("context_window", context).put("max_tokens", maxTokens).put("temperature", temperature)
        .put("multi_key_enabled", multi).put("credential_box", vault).put("source", source)

    fun check(zh: Boolean, requireModel: Boolean = false) {
        fun valid(ok: Boolean, cn: String, en: String) = require(ok) { aiText(zh, cn, en) }
        valid(name.isNotBlank() && name.length <= 128, "请填写提供商名称（最多 128 字符）", "Enter a provider name (up to 128 characters)")
        fun address(url: String, proxyAddress: Boolean = false) = runCatching {
            val uri = URI(url)
            val allowed = uri.scheme == "https" || (uri.scheme == "http" && (proxyAddress || uri.host in listOf("localhost", "127.0.0.1")))
            allowed && !uri.host.isNullOrEmpty() && uri.userInfo == null && uri.rawFragment == null &&
                (uri.port == -1 || uri.port in 1..65535) && !uri.rawAuthority.endsWith(":") &&
                (!proxyAddress || (uri.rawQuery == null && uri.path.trim('/').isEmpty()))
        }.getOrDefault(false)
        valid(address(base), "请使用 HTTPS 地址，HTTP 仅支持 localhost 和 127.0.0.1", "Use an HTTPS URL, or HTTP on localhost or 127.0.0.1")
        valid(path.isBlank() || ('?' !in base && runCatching {
            val uri = URI(path)
            !path.startsWith("//") && uri.scheme == null && uri.rawAuthority == null && uri.rawFragment == null && address(endpoint)
        }.getOrDefault(false)), "请求路径应为相对路径，完整地址含查询参数时请留空", "Enter a relative path, or leave it empty for a URL with a query")
        valid(proxy.isEmpty() || address(proxy, true), "代理应为 HTTP(S) 主机和端口", "Enter an HTTP(S) proxy host and port")
        valid(models.size <= 1024 && models.map { it.id }.distinct().size == models.size && models.all { it.id.isNotBlank() && it.id.length <= 256 },
            "模型 ID 不可为空或重复，最多 1024 个模型", "Use unique, non-empty model IDs, up to 1024 models")
        for (m in models + AiModel("")) {
            val window = m.context ?: context
            val limit = m.maxTokens ?: maxTokens
            val label = m.id.take(60)
            valid(window in 2..100000000 && limit in 1 until window, "$label 最大输出须为正整数且小于上下文窗口", "$label Output tokens must be positive and smaller than context")
            valid((m.temperature ?: temperature) in 0.0..2.0 && (m.topP ?: 1.0) in 0.0..1.0,
                "$label 温度应为 0–2，Top P 应为 0–1", "$label Temperature must be 0–2 and Top P 0–1")
        }
        if (requireModel) valid(active != null, "请先添加并启用对话模型", "Add and enable a chat model first")
    }

    companion object {
        fun read(row: JSONObject): AiProfile {
            val model = row.aiString("model").trim()
            val models = row.aiRows("models").map(AiModel::read).filter { it.id.isNotBlank() }
            return AiProfile(row.aiString("id"), row.aiString("name"), row.aiString("group"), row.optBoolean("enabled", true),
                when {
                    row.aiString("provider") == "anthropic" -> AiProtocol.Messages
                    row.optBoolean("use_responses_api") -> AiProtocol.Responses
                    else -> AiProtocol.Chat
                }, row.aiString("api_url"), row.aiString("api_path"), row.aiString("proxy_url"),
                row.optBoolean("multi_key_enabled"), model,
                if (models.isEmpty() && model.isNotEmpty()) listOf(AiModel(model)) else models,
                row.optInt("context_window", 128000), row.optInt("max_tokens", 4096), row.optDouble("temperature", .3),
                row.aiString("credential_box"), row.aiString("source"))
        }
    }
}

internal class AiCredentials(val key: String = "", val keys: List<String> = emptyList(), val headers: String = "") {
    fun chosen(multi: Boolean, index: Int): String {
        val choices = if (multi) keys.map { it.trim() }.filter { it.isNotEmpty() } else emptyList()
        return if (choices.isEmpty()) key.trim() else choices[Math.floorMod(index, choices.size)]
    }
    fun requestHeaders(profile: AiProfile, rotation: Int, zh: Boolean): Map<String, String> {
        val value = chosen(profile.multi, rotation)
        require((keys + key).none { text -> text.any { it.code < 32 || it.code == 127 } }) { aiText(zh, "密钥含无效字符", "Invalid character in API key") }
        val result = sortedMapOf<String, String>(String.CASE_INSENSITIVE_ORDER)
        if (profile.protocol == AiProtocol.Messages) {
            if (value.isNotEmpty()) result["x-api-key"] = value
            result["anthropic-version"] = "2023-06-01"
        } else if (value.isNotEmpty()) result["Authorization"] = "Bearer $value"
        val names = mutableSetOf<String>()
        headers.lines().forEachIndexed { i, raw ->
            if (raw.isBlank()) return@forEachIndexed
            val name = raw.substringBefore(':', "").trim()
            val text = raw.substringAfter(':').trim()
            require(name.matches(Regex("[!#$%&'*+.^_`|~0-9a-zA-Z-]+")) && names.add(name.lowercase()) &&
                name.lowercase() !in listOf("host", "content-length", "transfer-encoding", "connection") && text.none { it.code < 32 || it.code == 127 }) {
                aiText(zh, "请求头第 ${i+1} 行无效或重复，请使用 Name: value", "Invalid or duplicate header on line ${i+1}. Use Name: value")
            }
            result[name] = text
        }
        return result
    }
}

internal fun JSONObject.aiProfiles() = aiRows("aiProfiles").map(AiProfile::read).filter { it.id.isNotBlank() }.distinctBy { it.id }
internal fun aiModelIds(body: String): List<String> {
    val rows = requireNotNull(JSONObject(body).optJSONArray("data")) { "Missing data[]" }
    return (0 until rows.length()).mapNotNull { rows.optJSONObject(it)?.aiString("id")?.trim() }
        .filter { it.isNotBlank() && it.length <= 256 }.distinct().sorted()
}
