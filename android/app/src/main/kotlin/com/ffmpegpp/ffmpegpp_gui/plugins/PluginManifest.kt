package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.net.URI

internal val pluginFeatures = setOf("host_nodes.v1", "settings.v1", "default_color.v1", "file_context.v1", "optional_output.v1",
    "connection_rules.v1", "theme_wallpaper.v1", "plugin_languages.v1", "language_packs.v1", "icon_packs.v1",
    "agent_skills.v1")
internal val cropKeys = setOf("crop_x", "crop_y", "crop_w", "crop_h")
internal const val pluginAnalysis = "media_analysis.v1"
internal val pluginIdPattern = Regex("[a-z][a-z0-9]*(?:[.-][a-z0-9]+)*[.][a-z0-9]+(?:[.-][a-z0-9]+)*")
internal val pluginGroups = listOf("themes", "language_packs", "icon_packs", "ai_configs", "skill_packs")

internal fun pluginHttps(value: String): URI {
    val uri = URI(value)
    require(value.length <= 4096 && uri.scheme == "https" && !uri.host.isNullOrBlank() &&
        uri.rawUserInfo == null && uri.rawFragment == null && (uri.port == -1 || uri.port in 1..65535) &&
        !uri.rawAuthority.endsWith(":")) { "Invalid HTTPS URL" }
    return uri
}
internal fun URI.pluginOrigin() = "https://" + host.lowercase() + if (port == -1 || port == 443) "" else ":$port"
private fun localeTag(tag: String) = tag.lowercase().replace('_', '-')
internal fun JSONObject.pluginLabel(field: String, language: String): String {
    val names = optJSONObject(field)
    val localizations = names ?: optJSONObject("localizations") ?: return optString(field)
    val tags = localizations.keys().asSequence().associateBy(::localeTag)
    val full = localeTag(language)
    for (locale in generateSequence(full) { it.substringBeforeLast('-', "").ifEmpty { null } } + "en") {
        val name = tags[locale] ?: continue
        if (names != null) return names.getString(name)
        val fields = localizations.getJSONObject(name)
        if (fields.has(field)) return fields.getString(field)
    }
    return if (names == null) optString(field) else names.getString(tags.values.first())
}

internal fun pluginValue(field: JSONObject, raw: Any): Any {
    fun check(ok: Boolean) = require(ok) { "无效参数 / Invalid value: " + field.optString("key") }
    return when (field.getString("type")) {
        "boolean" -> raw.also { check(it is Boolean) }
        "select" -> raw.also { check(it is String && it in field.pluginStrings("options")) }
        "string" -> raw.also { check(it is String && it.length <= 16384 && '\u0000' !in it) }
        "number", "integer" -> {
            val n = (raw as? Number)?.toDouble() ?: error("Expected a number")
            check(n.isFinite() && n in field.optDouble("min", -Double.MAX_VALUE)..field.optDouble("max", Double.MAX_VALUE))
            if (field.getString("type") == "integer") {
                check(n % 1.0 == 0.0 && kotlin.math.abs(n) <= 9007199254740991.0)
                n.toLong()
            } else n
        }
        else -> error("Unknown field type")
    }
}

internal fun pluginForm(fields: List<JSONObject>, values: JSONObject = JSONObject(), reconcile: Boolean = false): JSONObject {
    val output = JSONObject()
    for (field in fields) {
        val key = field.getString("key")
        require(!output.has(key)) { "Duplicate field: $key" }
        val default = pluginValue(field, field.get("default"))
        val value = when {
            !values.has(key) -> default
            reconcile -> runCatching { pluginValue(field, values.get(key)) }.getOrDefault(default)
            else -> pluginValue(field, values.get(key))
        }
        output.put(key, value)
    }
    if (!reconcile) require(values.keys().asSequence().all { output.has(it) }) { "Unknown plugin field" }
    return output
}

internal fun normalizedPluginNode(node: JSONObject): JSONObject = JSONObject(node.toString()).apply {
    if (!has("input_types")) put("input_types", JSONArray(listOf("video", "audio", "image")))
    if (!has("schema_version")) put("schema_version", 1)
    if (!has("fields")) put("fields", JSONArray())
    if (optString("category") == "transform") remove("category")
    if (optString("output_policy") == "required") remove("output_policy")
}

private fun validateProvider(profile: JSONObject) {
    val uri = URI(profile.pluginText("api_url", 2048))
    require(!uri.host.isNullOrBlank() && (uri.scheme == "https" || uri.scheme == "http" &&
        uri.host.lowercase() in setOf("localhost", "127.0.0.1", "[::1]")) && uri.rawUserInfo == null &&
        uri.rawQuery == null && uri.rawFragment == null && (uri.port == -1 || uri.port in 1..65535)) { "Unsafe AI provider URL" }
    val path = profile.optString("api_path")
    require(path.length <= 512 && (path.isEmpty() || path.startsWith('/') && !path.startsWith("//") && '?' !in path && '#' !in path))
    for (part in (uri.rawPath + "/" + path).split('/')) {
        val decoded = URI("https://example.org/$part").path.drop(1)
        require(decoded !in setOf(".", "..") && decoded.none { it <= ' ' || it in "/\\\u007f" })
    }
    val ids = profile.pluginItems("models").map { it.pluginText("id", 256) }
    require(ids.distinct().size == ids.size)
}

internal class PluginManifest(val json: JSONObject, schemas: PluginSchemas) {
    init {
        // Cap long regex inputs before the SDK schema checks their format.
        json.getJSONObject("Basic_info").pluginText("Version", 256)
        json.pluginItems("Node_info").forEach { it.pluginText("id") }
        schemas.check(json)
    }
    val id = json.getString("id")
    val info = json.getJSONObject("Basic_info")
    val version = info.getString("Version")
    val semVer = PluginVersion(version)
    val module = json.optString("module").takeIf(String::isNotEmpty)?.let(::pluginPath)
    val required = json.pluginStrings("required_capabilities").toSet()
    val platforms = json.pluginStrings("platforms")
    val supported = platforms.isEmpty() || "android" in platforms
    val nodes = json.pluginItems("Node_info").map(::normalizedPluginNode)
    val settings = json.optJSONObject("settings")?.pluginItems("fields").orEmpty()
    val dependencies = json.pluginItems("dependencies").associate { it.pluginText("id") to it.pluginText("version", 1024) }
    val limits: JSONObject = (json.optJSONObject("limits") ?: JSONObject()).let {
        JSONObject().put("memory_mb", it.optInt("memory_mb", 16)).put("time_ms", it.optInt("time_ms", 1000))
            .put("fuel", it.optInt("fuel", 1000000))
    }
    val grants = buildSet {
        val requests = json.optJSONObject("permissions") ?: return@buildSet
        val files = requests.optJSONObject("files")
        if (files?.optBoolean("read") == true) add("files.read")
        if (files?.optBoolean("write") == true) add("files.write")
        val origins = requests.pluginStrings("network")
        require(origins.size <= 32)
        origins.forEach {
            val url = pluginHttps(it)
            require(url.rawPath.isEmpty() && url.rawQuery == null && add("network:" + url.pluginOrigin()))
        }
    }
    val assets = buildSet {
        module?.let { add(it) }
        if (info.has("Icon")) add(pluginPath(info.getString("Icon")))
        for (pack in json.pluginItems("icon_packs")) {
            val icons = pack.getJSONObject("icons")
            for (name in icons.keys()) add(pluginPath(icons.getString(name)))
        }
        for (theme in json.pluginItems("themes")) theme.optJSONObject("wallpaper")?.let { add(pluginPath(it.getString("path"))) }
    }
    init {
        require(pluginIdPattern.matches(id) && assets.size < 256)
        info.pluginText("Name", 120)
        semVer.matches(json.getString("app_version"))
        require(id !in dependencies && dependencies.size == json.pluginItems("dependencies").size)
        dependencies.forEach { (key, version) -> require(pluginIdPattern.matches(key)); semVer.matches(version) }
        require(nodes.distinctBy { it.getString("id") }.size == nodes.size)
        val languages = json.pluginStrings("languages").map(::localeTag)
        require(languages.distinct().size == languages.size)
        for (item in listOf(info) + nodes + settings + nodes.flatMap { it.pluginItems("fields") }) {
            val tags = item.optJSONObject("localizations")?.pluginNames() ?: continue
            require(tags.map(::localeTag).distinct().size == tags.size) { "Duplicate localization locale" }
        }
        for (node in nodes) {
            node.pluginText("name", 120)
            require((module != null) != node.has("host_action")) { "Expected either module or host_action" }
            if (node.has("editor") || node.has("host_action")) {
                require("host_nodes.v1" in required && node.pluginStrings("input_types") == listOf("video") &&
                    node.getString("output_type") == "video") { "Host actions require host_nodes.v1 and video input/output" }
                val fields = node.pluginItems("fields").associateBy { it.getString("key") }
                if (node.optString("host_action") == "video.flip") {
                    val axis = fields.getValue("axis")
                    require(!node.has("editor") && fields.size == 1 && axis.getString("type") == "select" &&
                        axis.pluginStrings("options").toSet() == setOf("horizontal", "vertical")) { "Invalid flip axis" }
                } else {
                    require(!node.has("host_action") || fields.size == 4)
                    require(cropKeys.all { fields[it]?.optString("type") == "integer" }) { "Expected integer crop_x, crop_y, crop_w and crop_h" }
                }
            }
            for (side in listOf("upstream", "downstream")) {
                val deny = node.optJSONObject("connection_rules")?.optJSONObject(side)?.pluginItems("deny").orEmpty()
                require(deny.distinctBy { it.pluginNames().sorted().map(it::getString) }.size == deny.size)
            }
        }
        for (fields in nodes.map { it.pluginItems("fields") } + listOf(settings)) {
            for (field in fields) {
                field.pluginText("label", 256)
                val type = field.getString("type")
                if (field.has("min") || field.has("max")) require(type == "number" || type == "integer")
                if (type == "integer") require(listOf("min", "max").all { !field.has(it) || field.getDouble(it) % 1.0 == 0.0 })
                if (field.has("options")) require(type == "select" && field.pluginStrings("options").let { options ->
                    options.size in 1..128 && options.all { it.isNotBlank() && it.length <= 1024 }
                })
            }
            pluginForm(fields)
        }
        preferences(JSONObject())
        for (group in pluginGroups) {
            val packs = json.pluginItems(group)
            val key = when (group) { "ai_configs" -> "bundle_id"; "language_packs" -> "locale"; else -> "id" }
            require(packs.map { if (key == "locale") localeTag(it.getString(key)) else it.pluginText(key) }.distinct().size == packs.size)
        }
        for (pack in json.pluginItems("language_packs")) {
            require(pack.getJSONObject("strings").toString().toByteArray().size <= 192 * 1024) { "Language strings exceed 192 KiB" }
        }
        for (pack in json.pluginItems("themes")) {
            require(pack.pluginText("id").matches(Regex("[A-Za-z0-9][A-Za-z0-9._:-]*"))) { "Invalid theme ID" }
            pack.optJSONObject("name")?.pluginNames()?.let { tags ->
                require(tags.map(::localeTag).distinct().size == tags.size) { "Duplicate theme name locale" }
            }
            val values = pack.optJSONObject("values") ?: continue
            if (values.has("font_weight") && values.has("font_weight_index"))
                require(values.getInt("font_weight") == values.getInt("font_weight_index")) { "Conflicting font weight aliases" }
        }
        for (pack in json.pluginItems("ai_configs")) {
            val profiles = pack.pluginItems("profiles")
            require(profiles.distinctBy { it.pluginText("source_id") }.size == profiles.size)
            profiles.forEach { validateProvider(it.getJSONObject("profile")) }
        }
        for (pack in json.pluginItems("skill_packs")) {
            val skills = pack.pluginItems("skills")
            require(pack.getString("name").toByteArray().size <= 256 && skills.distinctBy { it.getString("id") }.size == skills.size)
            require(skills.sumOf {
                require(it.getString("name").toByteArray().size <= 256 && it.optString("description").toByteArray().size <= 4096)
                it.getString("instructions").toByteArray().size.also { size -> require(size <= 32768) }
            } <= 128 * 1024)
        }
    }
    fun preferences(previous: JSONObject, reconcile: Boolean = false) = pluginForm(settings, previous, reconcile).also {
        require(it.toString().toByteArray().size <= 64 * 1024) { "Plugin settings exceed 64 KiB" }
    }
    fun checkInstall(host: String, forcePlatform: Boolean) {
        require(compatible(host)) { "版本或接口不兼容 / Unsupported app version or capability" }
        require(supported || forcePlatform) { "不支持 Android / Android is not supported" }
    }
    fun compatible(host: String) = PluginVersion(host).matches(json.getString("app_version")) &&
        required.all { it in pluginFeatures || it == pluginAnalysis }
    fun params(node: JSONObject, defaults: JSONObject = JSONObject()): JSONObject = JSONObject().put("_plugin", JSONObject()
        .put("id", id).put("version", version).put("node", node.getString("id"))
        .put("schema_version", 1).put("snapshot", JSONObject(node.toString())))
        .put("values", pluginForm(node.pluginItems("fields"), if (node.has("host_action")) defaults else JSONObject(), true))

    fun checkFiles(files: Map<String, ByteArray>, image: (String, ByteArray, Boolean) -> Unit) {
        require(assets.all { files.containsKey(it) }) { "缺少声明的资源 / Missing declared asset" }
        module?.let {
            val bytes = files.getValue(it)
            require(bytes.size in 8..pluginFileLimit && bytes.copyOfRange(0, 8).contentEquals(byteArrayOf(0, 97, 115, 109, 1, 0, 0, 0))) {
                "无效的 WebAssembly 模块 / Invalid Wasm module"
            }
        }
        val icons = mutableSetOf<String>()
        if (info.has("Icon")) icons += info.getString("Icon")
        for (pack in json.pluginItems("icon_packs")) {
            val paths = pack.getJSONObject("icons")
            require(paths.keys().asSequence().sumOf { key ->
                val path = paths.getString(key)
                icons += path
                files.getValue(path).size.toLong()
            } <= 4 shl 20)
        }
        for (path in icons) {
            val data = files.getValue(path)
            require(data.size in 1..512 * 1024)
            image(path, data, false)
        }
        for (path in assets - icons - setOfNotNull(module)) image(path, files.getValue(path), true)
    }
}
