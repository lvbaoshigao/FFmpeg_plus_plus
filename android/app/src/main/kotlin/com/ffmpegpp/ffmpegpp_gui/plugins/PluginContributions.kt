package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONObject

private val legacySurfaceKeys = setOf(
    "mobile_theme", "glass_effect", "menu_style", "card_style", "nav_style", "pill_style", "dropdown_appearance",
    "selection_indicator_style", "settings_glass_mode", "glass_follow_theme", "theme_tone",
)

/** Project a validated v1 preset once for both preview and application. Card material is independent. */
internal fun pluginThemeSettings(declaration: JSONObject): Map<String, Any> = buildMap {
    if (declaration.has("theme_preset") || legacySurfaceKeys.any(declaration::has)) {
        val style = listOf("glass_effect", "menu_style", "card_style", "nav_style", "pill_style",
            "dropdown_appearance", "selection_indicator_style").firstOrNull(declaration::has)?.let { declaration.getString(it) }
        val preset = when {
            declaration.has("theme_preset") -> declaration.getString("theme_preset")
            style == "blur" || style == "frosted" -> "frosted"
            style == null || style == "liquid" || style == "highlight" -> "liquidGlass"
            else -> "material"
        }
        val monet = preset == "material"
        put("themePreset", if (monet) "material" else "liquidGlass")
        put("themeStyle", if (monet) "material" else "glass")
        put("borderEnabled", false)
        // A Monet preset must not reset the user's stored glass adjustments.
        if (!monet) {
            val liquid = preset != "frosted"
            val effect = if (liquid) "liquid" else "blur"
            put("mobileNavLiquidGlassEnabled", liquid)
            put("glassEffect", effect)
            for (key in listOf("cardStyle", "navStyle", "menuStyle", "pillStyle", "selectionIndicatorStyle")) put(key, effect)
            put("dropdownAppearance", if (liquid) "liquid" else "frosted")
            put("settingsGlassMode", "follow")
            put("glassFollowTheme", false)
            put("glassBlur", if (liquid) 16.0 else 20.0)
            put("glassClarity", if (liquid) .45 else .2)
            put("glassHighlight", if (liquid) 1.0 else .35)
            put("glassLightPos", 0.0)
            put("glassEdge", if (liquid) 1.0 else .5)
            put("themeTone", .45)
            put("cardOpacity", 1.0)
            if (!declaration.has("card_material")) {
                val material = when (declaration.optString("settings_glass_mode")) {
                    "solid" -> "solid"
                    "frosted" -> "frosted"
                    else -> when (declaration.optString("card_style")) {
                        "blur" -> "frosted"
                        "theme", "gray" -> "solid"
                        "liquid" -> "liquidGlass"
                        else -> if (!liquid) "frosted" else null
                    }
                }
                if (material != null) put("cardMaterial", material)
            }
        }
    }
    val roles = setOf("page_color", "surface_color", "raised_color", "text_color", "muted_color", "outline_color",
        "selection_color", "accent_color", "focus_color", "card_radius", "control_radius")
    if (roles.any(declaration::has) || declaration.has("theme_preset")) {
        val overrides = JSONObject()
        for (name in roles) if (declaration.has(name)) overrides.put(name, declaration.get(name))
        if (declaration.has("dark_mode")) overrides.put("dark_mode", declaration.getBoolean("dark_mode"))
        put("pluginAppearance", overrides)
    }
    for (name in declaration.keys()) {
        if (name in roles) continue
        if (name in legacySurfaceKeys || name == "theme_preset") continue
        val key = name.replace(Regex("_([a-z])")) { it.groupValues[1].uppercase() }
        when (name) {
            "border_color", "theme_color", "theme_color2" -> put(key, if (declaration.isNull(name)) -1L else declaration.getString(name).drop(1).toLong(16))
            "card_opacity" -> put(key, declaration.getDouble(name).coerceAtLeast(.45))
            "glass_blur", "glass_clarity", "glass_highlight", "glass_light_pos", "glass_edge" ->
                if (declaration.optString("theme_preset") != "material") put(key, declaration.getDouble(name))
            "dark_mode" -> put("colorMode", if (declaration.getBoolean(name)) "dark" else "light")
            "font_weight" -> put("fontWeightIndex", declaration.getInt(name))
            "font_family" -> if (declaration.getString(name) in setOf("sans-serif", "serif", "monospace")) put(key, declaration.getString(name))
            else -> put(key, declaration.get(name))
        }
    }
    // Supplying an accent should work even after the user previously disabled custom colors.
    // A plugin can replace the active palette, but never overwrites either user seed.
    if (declaration.has("theme_color") || declaration.has("use_theme_color") || declaration.has("use_dynamic_color"))
        put("useMonetPair", false)
    val custom = declaration.optBoolean("use_theme_color", declaration.has("theme_color"))
    if (custom && declaration.has("theme_color")) put("useThemeColor", true)
    if (custom && !declaration.has("use_dynamic_color")) put("useDynamicColor", false)
}

private val localePattern = Regex("[A-Za-z]{2,8}(-[A-Za-z0-9]{1,8})*")
internal fun pluginLocale(raw: String): String {
    val tag = raw.replace('_', '-')
    if (tag.length > 63 || !localePattern.matches(tag)) return "en"
    return tag.lowercase().split('-').mapIndexed { index, part ->
        when {
            index == 0 || !part.all(Char::isLetter) -> part
            part.length == 2 -> part.uppercase()
            part.length == 4 -> part.replaceFirstChar { it.uppercaseChar() }
            else -> part
        }
    }.joinToString("-")
}

private val placeholder = Regex("[{]([A-Za-z][A-Za-z0-9_]*)[}]")
internal class PluginLanguages(val key: String?, private val packs: List<JSONObject>) {
    val primary get() = packs.firstOrNull()
    fun translation(key: String, fallback: String, arguments: Map<String, Any> = emptyMap()): String {
        val value = packs.firstNotNullOfOrNull { pack ->
            val strings = pack.getJSONObject("strings")
            if (strings.has(key)) strings.getString(key) else null
        } ?: fallback
        if (arguments.isEmpty()) return value
        return placeholder.replace(value) { arguments[it.groupValues[1]]?.toString() ?: it.value }
    }
}

/** Keep explicit choices bound to their plugin. Legacy bare locales use stable plugin ID order. */
internal fun pluginLanguages(installed: Map<String, List<JSONObject>>, selection: String): PluginLanguages {
    val none = PluginLanguages(null, emptyList())
    if (selection in setOf("", "en", "zh", "system", "auto")) return none
    val owner = if (selection.startsWith("plugin:")) selection.substringAfter(':').substringBefore('/') else null
    if (owner != null && owner !in installed) return none
    val raw = selection.substringAfter('/')
    if (raw.length > 63 || !localePattern.matches(raw.replace('_', '-'))) return none
    val ids = installed.keys.sorted()
    val chain = mutableListOf<JSONObject>()
    var key: String? = null
    for (locale in generateSequence(pluginLocale(raw)) { it.substringBeforeLast('-', "").ifEmpty { null } }) {
        val candidates = if (owner == null) ids else listOf(owner) + (ids - owner)
        for (id in candidates) {
            if (owner != null && key == null && owner != id) continue
            val pack = installed.getValue(id).firstOrNull { pluginLocale(it.getString("locale")) == locale } ?: continue
            if (key == null) key = "plugin:" + id + "/" + pack.getString("locale")
            chain += pack
            break
        }
    }
    return PluginLanguages(key, chain)
}
