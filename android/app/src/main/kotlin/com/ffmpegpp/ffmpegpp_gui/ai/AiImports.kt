package com.ffmpegpp.ffmpegpp_gui

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal fun defaultAiProfileId(profiles: List<AiProfile>, current: String): String {
    val usable = profiles.filter { it.enabled && it.active != null }
    return usable.firstOrNull { it.id == current }?.id ?: usable.firstOrNull()?.id.orEmpty()
}

internal fun MobileApp.storeProfiles(list: List<AiProfile>, selectDefault: Boolean = true) {
    val encoded = JSONArray(list.map { it.publicJson() })
    require(encoded.toString().encodeToByteArray().size <= 4 shl 20) { t("模型配置超过 4 MiB", "Model settings exceed 4 MiB") }
    put("aiProfiles", encoded)
    if (selectDefault) {
        val current = settings.aiString("activeAiProfileId")
        val next = defaultAiProfileId(list, current)
        if (next != current) put("activeAiProfileId", next)
    }
}

/** Flutter's platform credential store is independent. Never pretend a missing key is a migrated key. */
internal suspend fun MobileApp.importLegacyAi() {
    if (settings.optBoolean("aiImportedV1")) return
    val legacy = withContext(Dispatchers.IO) {
        val file = File(context.filesDir, "ffmpegpp_gui/settings.json")
        if (file.isFile && file.length() <= 4 shl 20) JSONObject(file.readText()) else null
    }
    if (legacy != null && !settings.optBoolean("aiImportedV1")) {
        val previous = settings.aiProfiles()
        val rows = legacy.aiRows("ai_profiles").toMutableList()
        if (legacy.aiString("ai_model").isNotBlank() && legacy.aiString("ai_api_url").isNotBlank()) {
            rows.add(JSONObject().put("name", t("旧版默认配置", "Legacy default"))
                .put("provider", legacy.aiString("ai_provider")).put("api_url", legacy.aiString("ai_api_url"))
                .put("model", legacy.aiString("ai_model")).put("max_tokens", legacy.optInt("ai_max_tokens", 4096))
                .put("context_window", legacy.optInt("ai_context_window", 128000))
                .put("temperature", legacy.optDouble("ai_temperature", .3)))
        }
        val added = rows.take(64).map { raw ->
            val item = AiProfile.read(raw)
            item.copy(id = uid(), enabled = false, base = item.base.substringBefore('?'), path = item.path.substringBefore('?'),
                vault = "", proxy = "", source = "Flutter", multi = false)
        }
        if (added.isNotEmpty()) {
            storeProfiles(previous + added, selectDefault = false)
            if (previous.none { it.id == settings.aiString("activeAiProfileId") }) put("activeAiProfileId", "")
            toast(t("已导入旧版模型。请核对地址并重新输入密钥和请求头。", "Legacy models imported. Verify endpoints and re-enter keys and headers."))
        }
    }
    put("aiImportedV1", true)
}

/** Called on Main after the plugin manager's explicit import confirmation. No executable payloads. */
fun importPluginAi(app: MobileApp, pluginId: String, contribution: JSONObject) {
    val invalid = app.t("插件配置无效、重复或过大", "Invalid, duplicate or oversized plugin contribution")
    require(pluginId.isNotBlank() && contribution.optInt("schema_version") == 1) { invalid }
    when (contribution.aiString("kind")) {
        "ffmpegpp.ai-config" -> {
            val old = app.settings.aiProfiles()
            val seen = old.map { it.source }.toMutableSet()
            val bundle = contribution.aiString("bundle_id")
            val rows = contribution.aiRows("profiles")
            require(bundle.isNotBlank() && rows.size in 1..64 && rows.size == contribution.optJSONArray("profiles")?.length()) { invalid }
            val added = rows.map { row ->
                val source = "$pluginId/$bundle/" + row.aiString("source_id")
                val raw = requireNotNull(row.optJSONObject("profile")) { invalid }
                require(row.aiString("source_id").isNotBlank() && seen.add(source) && raw.aiString("provider") in listOf("openai", "anthropic")) { invalid }
                val p = AiProfile.read(raw).copy(id = uid(), enabled = false, vault = "", multi = false, proxy = "", source = source)
                require('?' !in p.base && '?' !in p.path) { invalid }
                p.check(app.zh)
                p
            }
            app.storeProfiles(old + added, selectDefault = false)
        }
        "ffmpegpp.agent-skills" -> {
            val old = app.settings.aiRows("agentSkills")
            val idPattern = Regex("[a-zA-Z0-9][a-zA-Z0-9._:-]{0,127}")
            val ids = old.map { it.aiString("id") }.toMutableSet()
            val rows = contribution.aiRows("skills")
            require(rows.size in 1..32 && rows.size == contribution.optJSONArray("skills")?.length() && rows.size + old.size <= 128) { invalid }
            val added = rows.map { row ->
                val id = row.aiString("id")
                val name = row.aiString("name")
                val text = row.aiString("instructions")
                val description = row.aiString("description")
                require(id.matches(idPattern) && ids.add(id) && name.isNotBlank() && name.encodeToByteArray().size <= 256 &&
                    text.isNotBlank() && text.encodeToByteArray().size <= 32768 && description.encodeToByteArray().size <= 4096 &&
                    '\u0000' !in name + text + description) { invalid }
                JSONObject().put("id", id).put("name", name).put("description", description).put("instructions", text)
                    .put("enabled", false).put("source", pluginId)
            }
            require((old + added).sumOf { it.aiString("instructions").encodeToByteArray().size } <= 128 * 1024) { invalid }
            app.put("agentSkills", JSONArray(old + added))
        }
        else -> throw IllegalArgumentException(invalid)
    }
}
