package com.ffmpegpp.ffmpegpp_gui

import android.util.AtomicFile
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

fun uid() = UUID.randomUUID().toString()
fun JSONArray.objects() = (0 until length()).mapNotNull { optJSONObject(it) }
fun JSONObject.copyJson() = JSONObject(toString())

data class MediaItem(
    val id: String, val path: String, val name: String, val kind: String,
    val info: JSONObject = JSONObject(), val graph: JSONObject = JSONObject(),
    val mode: String = "merged",
) {
    fun toJson(): JSONObject = JSONObject().put("id", id).put("path", path)
        .put("name", name).put("kind", kind).put("info", info).put("graph", graph).put("mode", mode)

    companion object {
        fun fromJson(value: JSONObject) = MediaItem(
            value.getString("id"), value.getString("path"), value.getString("name"),
            value.getString("kind"), value.getJSONObject("info"), value.getJSONObject("graph"),
            value.optString("mode", "merged"),
        )
    }
}

data class AppLog(val time: Long, val message: String, val level: String, val source: String)

internal fun safeFileName(displayName: String?): String {
    val name = displayName.orEmpty().substringAfterLast('/').substringAfterLast('\\')
        .filterNot { it.isISOControl() }.trim().trimStart('.').trim()
    if (name.isEmpty()) return "media"
    if (name.toByteArray().size <= 220) return name
    val suffix = name.substringAfterLast('.', "").takeIf { it.length in 1..16 }?.let { ".$it" }.orEmpty()
    return name.take(48).trimEnd { it.isHighSurrogate() } + suffix
}

// Keep the original settings file intact on upgrade. Only public preferences are
// copied. Secrets are owned exclusively by the Android Keystore credential store.
internal fun importPreferences(old: JSONObject): JSONObject {
    val current = JSONObject()
    for (key in old.keys()) {
        if (key in setOf("ai_api_key", "ai_api_keys", "ai_profiles", "ffmpeg_path", "ffprobe_path")) continue
        val target = when (key) {
            "mcp_allow_fs" -> "mcpAllowFsAccess"
            "font_weight" -> "fontWeightIndex"
            else -> key.replace(Regex("_([a-z])")) { it.groupValues[1].uppercase() }
        }
        current.put(target, old.get(key))
    }
    if (old.has("dark_mode")) current.put("colorMode", if (old.optBoolean("dark_mode")) "dark" else "light")
    return current.normalizeAppearance()
}

// Both native settings and imported Flutter preferences may predate the two
// available styles. Keep the user's explicit surface and animation choices.
internal fun JSONObject.normalizeAppearance(): JSONObject = apply {
    val preset = optString("themePreset")
    val style = optString("themeStyle")
    if (preset.isBlank() && style.isBlank() && optString("mobileTheme") != "miuix") return@apply
    val monet = when (style) {
        "material", "miuix" -> true
        "glass" -> false
        else -> preset == "miuix" || preset == "material" || (preset.isBlank() && optString("mobileTheme") == "miuix")
    }
    if (!monet && (preset == "frosted" || style == "frosted")) {
        if (optString("cardMaterial", "follow") == "follow") put("cardMaterial", "frosted")
        if (!has("mobileNavLiquidGlassEnabled")) put("mobileNavLiquidGlassEnabled", false)
        if (!has("glassHighlight")) put("glassHighlight", .35)
        if (!has("glassEdge")) put("glassEdge", .5)
    }
    put("themeStyle", if (monet) "material" else "glass")
    put("themePreset", if (monet) "material" else "liquidGlass")
    if (optString("mobileTheme") == "miuix") put("mobileTheme", "follow")
}

/** A failed read never permits an empty automatic write over the last good data. */
internal class DocumentStore(private val file: File, private val limit: Int) {
    private val atomic = AtomicFile(file)
    private var readable = true

    fun <T> load(parse: (String) -> T): T? {
        if (!file.exists() && !File(file.path + ".bak").exists()) return null
        readable = false
        val text = atomic.openRead().use { input ->
            require(input.channel.size() <= limit) { "File too large: " + file.name }
            input.bufferedReader().readText()
        }
        return parse(text).also { readable = true }
    }

    fun write(text: String) {
        check(readable) { "Read failure, preserved " + file.name }
        val bytes = text.encodeToByteArray()
        require(bytes.size <= limit) { "File too large: " + file.name }
        val stream = atomic.startWrite()
        try {
            stream.write(bytes)
            atomic.finishWrite(stream)
        } catch (e: Throwable) {
            atomic.failWrite(stream)
            throw e
        }
    }
}
