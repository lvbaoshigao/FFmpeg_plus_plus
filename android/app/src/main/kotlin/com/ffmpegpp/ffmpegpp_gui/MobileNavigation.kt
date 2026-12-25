package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Extension
import androidx.compose.material.icons.rounded.PendingActions
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material.icons.rounded.VideoLibrary
import androidx.compose.ui.graphics.vector.ImageVector
import org.json.JSONObject

internal data class MobileDestination(val route: String, val icon: ImageVector, val title: String)

internal fun mobileNavPreference(route: String): String? = when (route) {
    "queue" -> "mobileNavShowQueue"
    "library" -> "mobileNavShowConfigLibrary"
    "plugins" -> "mobileNavShowPlugins"
    else -> null
}

// Visibility applies to navigation shortcuts only. Workflow routes remain available.
internal fun mobileNavVisible(settings: JSONObject, route: String): Boolean {
    if (route == "plugins" && !settings.optBoolean("pluginsEnabled")) return false
    val key = mobileNavPreference(route) ?: return route == "project" || route == "settings"
    // The Flutter settings file uses snake_case. A native edit takes precedence.
    val fallback = when (route) {
        "library" -> settings.optBoolean("mobile_nav_show_config_library", true)
        "plugins" -> settings.optBoolean("mobile_nav_show_plugins", true)
        else -> true
    }
    return settings.optBoolean(key, fallback)
}

internal fun mobileDestinations(app: MobileApp): List<MobileDestination> {
    fun nav(key: String, zh: String, en: String): String {
        val fallback = app.t(zh, en)
        return if (app.settings.optString("language").startsWith("plugin:")) app.plugins.text(key, fallback) else fallback
    }
    return listOf(
        MobileDestination("project", Icons.Rounded.VideoLibrary, nav("navProjects", "项目", "Projects")),
        MobileDestination("queue", Icons.Rounded.PendingActions, nav("navQueue", "队列", "Queue")),
        MobileDestination("library", Icons.Rounded.Tune, app.t("配置库", "Presets")),
        MobileDestination("settings", Icons.Rounded.Settings, nav("navSettings", "设置", "Settings")),
        MobileDestination("plugins", Icons.Rounded.Extension, nav("navPlugins", "插件", "Plugins")),
    )
}
