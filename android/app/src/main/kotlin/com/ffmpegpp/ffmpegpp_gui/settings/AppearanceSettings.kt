package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.clip
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.UnfoldMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import org.json.JSONObject
import kotlin.math.roundToInt

@Composable
internal fun <T : Any> ChoiceSetting(app: MobileApp, name: String, title: String, fallback: T,
                                    values: List<Pair<T, String>>, hint: String? = null,
                                    current: String = app.settings.optString(name, fallback.toString()),
                                    onSelected: (T) -> Unit = { app.put(name, it) }) {
    var open by rememberSaveable(name) { mutableStateOf(false) }
    val selected = values.firstOrNull { it.first.toString() == current }
    val summary = listOfNotNull(selected?.second ?: current, hint).joinToString("\n")
    val miuix = LocalStyle.current == Appearance.Miuix
    SettingRow(title, summary, { open = !open }) {
        if (miuix) Icon(if (open) Icons.Rounded.ExpandLess else Icons.Rounded.UnfoldMore, null)
        else Icon(Icons.Rounded.ExpandMore, null)
    }
    // Miuix expands the choices inline under the row instead of opening a dialog.
    if (miuix) {
        if (open) Column(Modifier.fillMaxWidth().padding(start = 16.dp), verticalArrangement = Arrangement.spacedBy(0.dp)) {
            values.forEach { pair ->
                val checked = selected == pair
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(checked, role = Role.RadioButton, onClick = {
                    onSelected(pair.first); open = false
                }), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    AppRadioButton(checked, onClick = null)
                    Text(pair.second, Modifier.weight(1f).padding(vertical = 6.dp))
                }
            }
        }
        return
    }
    if (open) AppAlertDialog(onDismissRequest = { open = false }, title = { Text(title) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()).selectableGroup()) {
            values.forEach { pair ->
                val checked = selected == pair
                Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).selectable(checked, role = Role.RadioButton, onClick = {
                    onSelected(pair.first)
                    open = false
                }), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    AppRadioButton(checked, onClick = null)
                    Text(pair.second, Modifier.weight(1f).padding(vertical = 8.dp))
                }
            }
        }
    }, confirmButton = { TextButton(onClick = { open = false }) { Text(app.t("取消", "Cancel")) } })
}

@Composable
internal fun SwitchSetting(app: MobileApp, name: String, label: String, fallback: Boolean = false, hint: String? = null) {
    ToggleRow(label, app.settings.optBoolean(name, fallback), hint) { app.put(name, it) }
}

@Composable
private fun SliderSetting(app: MobileApp, name: String, title: String, default: Double,
                          range: ClosedFloatingPointRange<Float>, divisions: Int,
                          label: (Float) -> String = { (it * 100).roundToInt().toString() + "%" }) {
    val stored = app.settings.optDouble(name, default).takeIf { it.isFinite() } ?: default
    var local by remember(name, stored) { mutableFloatStateOf(stored.toFloat().coerceIn(range)) }
    Column {
        Text(title + " · " + label(local), style = MaterialTheme.typography.bodyLarge)
        AppSlider(value = local, onValueChange = { local = it },
            modifier = Modifier.fillMaxWidth(), valueRange = range, steps = divisions - 1,
            contentDescription = title, onValueChangeFinished = {
                val snapped = range.start + (range.endInclusive - range.start) *
                    (((local - range.start) * divisions / (range.endInclusive - range.start)).roundToInt() / divisions.toFloat())
                app.put(name, (snapped * 100).roundToInt() / 100.0)
            })
    }
}

private fun rgbLabel(raw: Long) = "#%06X".format(raw and 0xffffffL)

@Composable
private fun AccentSetting(app: MobileApp, key: String, title: String, fallback: Long) {
    val current = app.settings.optLong(key, fallback)
    var open by rememberSaveable { mutableStateOf(false) }
    SettingRow(title, rgbLabel(current), { open = true }) {
        Box(Modifier.size(32.dp).background(Color(current.toInt()), CircleShape))
    }
    if (open) {
        var text by rememberSaveable(current) { mutableStateOf(rgbLabel(current)) }
        val color = text.trim().removePrefix("#").takeIf { it.length == 6 && it.all { c -> c.isDigit() || c.lowercaseChar() in 'a'..'f' } }
            ?.toLongOrNull(16)?.or(0xff000000L)
        AppAlertDialog(onDismissRequest = { open = false }, title = { Text(title) }, text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                FlowRow(Modifier.selectableGroup(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (value in listOf(0xff5e6ad2L, 0xff2353b6L, 0xff087e8bL, 0xff008259L, 0xff669d22L,
                        0xffd69200L, 0xffc54322L, 0xffb62f50L, 0xff984598L, 0xff625b71L, 0xff303640L, 0xffeeeeeeL)) {
                        val swatch = Color(value.toInt())
                        Box(Modifier.size(48.dp).selectable(value == color, role = Role.RadioButton, onClick = { text = rgbLabel(value) })
                            .semantics { contentDescription = rgbLabel(value) }.padding(4.dp).background(swatch, CircleShape),
                            contentAlignment = Alignment.Center) {
                            if (value == color) Icon(Icons.Rounded.Check, null, tint = if (swatch.luminance() > .179f) Color.Black else Color.White)
                        }
                    }
                }
                AppTextField(value = text, onValueChange = { text = it.take(8) }, label = { Text("#RRGGBB") },
                    singleLine = true, isError = color == null, trailingIcon = {
                        color?.let { Box(Modifier.size(24.dp).background(Color(it.toInt()), CircleShape)) }
                    }, supportingText = { if (color == null) Text(app.t("输入 6 位十六进制颜色值", "Enter six hex digits")) })
            }
        }, confirmButton = { TextButton(enabled = color != null, onClick = {
            color?.let { app.put(key, it) }
            if (key == "themeColor") {
                app.put("useDynamicColor", false)
                app.put("useThemeColor", true)
            }
            open = false
        }) { Text(app.t("应用", "Apply")) } }, dismissButton = {
            TextButton(onClick = { open = false }) { Text(app.t("取消", "Cancel")) }
        })
    }
}

// Use the same projection as imported themes, keeping independent card and accent choices.
internal fun navigationPresetValues(preset: String): Map<String, Any> {
    if (preset == "material") return mapOf("themeStyle" to "material")
    val navigationKeys = setOf("themeStyle", "themePreset", "mobileNavLiquidGlassEnabled",
        "glassBlur", "glassClarity", "glassHighlight", "glassLightPos", "glassEdge")
    return pluginThemeSettings(JSONObject().put("theme_preset", preset)).filterKeys { it in navigationKeys }
}

@Composable
internal fun ThemeSettings(app: MobileApp) {
    val style = app.settings.optString("themeStyle", "glass")
    val glass = style == "glass"
    val liquid = app.settings.optBoolean("mobileNavLiquidGlassEnabled", app.settings.optString("themePreset") != "frosted")
    val preset = if (!glass) style else if (app.settings.optString("themePreset") == "frosted") "frosted" else "liquidGlass"
    if (glass) GlassNavigationPreview(app, liquid)
    Panel {
        ChoiceSetting(app, "themePreset", app.t("主题样式", "Theme style"), "liquidGlass", listOf(
            "liquidGlass" to app.t("液态玻璃", "Liquid glass"), "frosted" to app.t("磨砂玻璃", "Frosted glass"),
            "miuix" to "Miuix", "material" to "Material 3"), current = preset) { next ->
            navigationPresetValues(next).forEach { (key, value) -> app.put(key, value) }
        }
        ChoiceSetting(app, "colorMode", app.t("明暗外观", "Appearance"), "system", listOf(
            "system" to app.t("跟随系统", "System"), "light" to app.t("浅色", "Light"), "dark" to app.t("深色", "Dark")))
        if (Build.VERSION.SDK_INT >= 31) SwitchSetting(app, "useDynamicColor", app.t("系统动态取色", "Dynamic color"),
            hint = app.t("跟随系统壁纸配色。", "Use your system wallpaper colors."))
        if (Build.VERSION.SDK_INT < 31 || !app.settings.optBoolean("useDynamicColor")) {
            val custom = app.settings.optBoolean("useThemeColor", app.settings.optLong("themeColor") != 0L)
            ToggleRow(app.t("自定义主题色", "Custom accent"), custom) {
                if (it && app.settings.optLong("themeColor") == 0L) app.put("themeColor", 0xff5e6ad2L)
                app.put("useThemeColor", it)
            }
            if (custom) {
                AccentSetting(app, "themeColor", app.t("主题色", "Accent color"), 0xff5e6ad2L)
                val gradient = app.settings.optLong("themeColor2", -1L) != -1L
                val defaultEnd = 0xff087e8bL
                ToggleRow(app.t("渐变主题色", "Gradient accent"), gradient) { enabled ->
                    app.put("themeColor2", if (enabled) defaultEnd else -1L)
                }
                if (gradient) AccentSetting(app, "themeColor2", app.t("渐变终点颜色", "Gradient end color"), defaultEnd)
            }
        }
    }
    if (style != "miuix") Panel {
        if (glass) ChoiceSetting(app, "cardMaterial", app.t("卡片材质", "Card material"), "follow", listOf(
            "follow" to app.t("跟随主题", "Follow theme"),
            "liquidGlass" to app.t("液态玻璃", "Liquid glass"), "transparentLiquidGlass" to app.t("透明的液态玻璃", "Transparent liquid glass"),
            "frosted" to app.t("柔和磨砂", "Frosted"), "solid" to app.t("简洁实心", "Solid")))
        if (glass && Build.VERSION.SDK_INT < 33) Text(app.t(
            "Android 13 及以上启用液态折射与模糊；Android 12 使用磨砂模糊；Android 11 及更低版本使用静态半透明表面。",
            "Android 13+ enables liquid refraction and blur; Android 12 uses frosted blur; Android 11 and below use a translucent tint."),
            color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        SliderSetting(app, "cardOpacity", app.t("卡片不透明度", "Card opacity"), 1.0, .45f..1f, 11)
        SwitchSetting(app, "borderEnabled", app.t("卡片边框", "Card border"))
        if (app.settings.optBoolean("borderEnabled")) {
            AccentSetting(app, "borderColor", app.t("边框颜色", "Border color"), 0xff9e9e9eL)
            SliderSetting(app, "borderWidth", app.t("边框宽度", "Border width"), 1.0, .5f..4f, 7) { "$it dp" }
        }
    }
    if (glass) Panel {
        Text(app.t("玻璃光效", "Glass lighting"), style = MaterialTheme.typography.titleMedium)
        if (Build.VERSION.SDK_INT >= 31) {
            SliderSetting(app, "glassBlur", app.t("导航栏模糊", "Navigation blur"), 16.0, 0f..48f, 24) { it.roundToInt().toString() + " dp" }
            SliderSetting(app, "glassClarity", app.t("玻璃清晰度", "Glass clarity"), .45, 0f..1f, 20)
        }
        val light = LocalGlassLighting.current
        SliderSetting(app, "glassHighlight", app.t("高光强度", "Highlight intensity"), light.highlight.toDouble(), 0f..1.6f, 32)
        SliderSetting(app, "glassLightPos", app.t("高光位置", "Highlight position"), light.position.toDouble(), 0f..1f, 20)
        SliderSetting(app, "glassEdge", app.t("边缘光强度", "Rim intensity"), light.edge.toDouble(), 0f..2f, 40)
    }
}

@Composable
internal fun TypefaceSettings(app: MobileApp) {
    Panel {
        AppearanceImport(app, font = true)
        Text(app.t("视频、音频和图片 · FFmpeg++ 2026", "Video, audio and images · FFmpeg++ 2026"),
            style = MaterialTheme.typography.titleMedium)
        SliderSetting(app, "fontSize", app.t("字号", "Font size"), 17.0, 10f..28f, 18) { it.roundToInt().toString() }
        ChoiceSetting(app, "fontWeightIndex", app.t("字重", "Font weight"), 1,
            listOf(0 to app.t("细体", "Light"), 1 to app.t("常规", "Regular"), 2 to app.t("中等", "Medium"),
                3 to app.t("半粗体", "Semibold"), 4 to app.t("粗体", "Bold")))
    }
}

@Composable
internal fun WallpaperSettings(app: MobileApp) {
    Panel {
        AppearanceImport(app, font = false)
        if (app.settings.optString("backgroundImage").isNotBlank()) {
            val glass = LocalStyle.current == Appearance.Glass
            SliderSetting(app, "backgroundOpacity",
                if (glass) app.t("壁纸强度", "Wallpaper strength") else app.t("壁纸不透明度", "Wallpaper opacity"),
                .28, 0f..1f, 50)
            if (glass) Text(app.t("玻璃主题会淡化壁纸，便于阅读文字。", "The glass theme softens the wallpaper to keep text legible."),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
internal fun NavigationSettings(app: MobileApp) {
    val glass = LocalStyle.current == Appearance.Glass
    Panel {
        val colors = MaterialTheme.colorScheme
        Text(app.t("菜单栏显示项", "Navigation items"), style = MaterialTheme.typography.titleMedium)
        Text(app.t("底部和侧边菜单共用这些选项。", "These choices apply to both bottom and side navigation."),
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        Column {
            for (tab in mobileDestinations(app)) {
                val key = mobileNavPreference(tab.route)
                val checked = mobileNavVisible(app.settings, tab.route)
                val enabled = key != null && (tab.route != "plugins" || app.settings.optBoolean("pluginsEnabled"))
                Row(Modifier.fillMaxWidth().heightIn(min = if (glass) 48.dp else 56.dp).clip(RoundedCornerShape(16.dp))
                    .toggleable(checked, enabled = enabled, role = Role.Checkbox) { value ->
                        if (key != null) app.put(key, value)
                    }.padding(vertical = 6.dp, horizontal = 4.dp), horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    val ink = if (checked) colors.primary else colors.onSurfaceVariant
                    Box(Modifier.size(if (glass) 32.dp else 36.dp).background(ink.copy(alpha = if (checked) .11f else .07f),
                        RoundedCornerShape(12.dp)), contentAlignment = Alignment.Center) {
                        Icon(tab.icon, null, Modifier.size(20.dp), tint = ink)
                    }
                    Column(Modifier.weight(1f)) {
                        Text(tab.title, style = MaterialTheme.typography.bodyLarge)
                        if (key != null && !enabled) Text(app.t("启用插件后可选", "Available when plugins are enabled"),
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                    }
                    if (key == null) {
                        Row(Modifier.background(colors.surfaceVariant.copy(alpha = .55f), CircleShape)
                            .padding(horizontal = 10.dp, vertical = 5.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            Icon(Icons.Outlined.Lock, null, Modifier.size(14.dp), tint = colors.onSurfaceVariant)
                            Text(app.t("固定显示", "Pinned"), style = MaterialTheme.typography.labelMedium,
                                color = colors.onSurfaceVariant)
                        }
                    } else SelectionMark(checked, enabled)
                }
            }
        }
        if (!mobileNavVisible(app.settings, "queue")) Text(app.t(
            "在项目页的更多菜单中开始处理，轻点右上角的进度可查看概况。",
            "Start tasks from the Projects menu. Tap the progress indicator at the top right for a summary."),
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
    }
    Panel {
        ChoiceSetting(app, "mobileNavPlacement", app.t("菜单栏位置", "Navigation location"), "auto", listOf(
            "auto" to app.t("自动", "Auto"), "bottom" to app.t("底部", "Bottom"),
            "left" to app.t("左侧", "Left"), "right" to app.t("右侧", "Right")),
            app.t("自动模式在宽屏使用左侧导航。", "Auto uses the left edge on wide screens."))
        if (app.settings.optString("themeStyle", "glass") == "glass") {
            if (Build.VERSION.SDK_INT >= 33) SwitchSetting(app, "mobileNavLiquidGlassEnabled", app.t("导航栏液态玻璃", "Liquid glass navigation"),
                fallback = app.settings.optString("themePreset") != "frosted",
                hint = app.t("Android 13 及以上提供折射；Android 12 仅使用模糊表面。", "Refraction is available on Android 13+; Android 12 uses blur only."))
            else SettingRow(app.t("玻璃导航降级", "Glass navigation fallback"), if (Build.VERSION.SDK_INT >= 31)
                app.t("此版本仅使用模糊表面，不启用液态折射。", "This version uses blur only, without liquid refraction.")
            else app.t("此设备使用静态半透明导航栏。", "This device uses a translucent navigation bar without blur."))
        }
        SwitchSetting(app, "mobileNavHideLabels", app.t("隐藏菜单栏文字描述", "Hide navigation labels"))
        SwitchSetting(app, "navAutoHide", app.t("滑动时自动收起底部导航", "Auto-hide bottom navigation"),
            hint = app.t("上滑收起，下滑展开。", "Swipe up to hide and down to show."))
        ChoiceSetting(app, "mobileBottomActionSide", app.t("底部操作按钮位置", "Bottom action side"), "right",
            listOf("left" to app.t("左侧", "Left"), "right" to app.t("右侧", "Right")))
    }
}

@Composable
internal fun EditorSettings(app: MobileApp) {
    Panel {
        ChoiceSetting(app, "editMode", app.t("默认编辑方式", "Default editor"), 0,
            listOf(0 to app.t("节点编辑器", "Node editor"), 1 to app.t("快速模式", "Quick mode")))
        SwitchSetting(app, "useNodeEditorLandscape", app.t("横屏编辑", "Landscape editor"))
        SwitchSetting(app, "autosaveEnabled", app.t("自动保存草稿", "Autosave drafts"), true)
        if (app.settings.optBoolean("autosaveEnabled", true)) ChoiceSetting(app, "autosaveIntervalSec",
            app.t("保存间隔", "Save interval"), 30, listOf(10, 30, 60, 120, 300).map { seconds ->
                seconds to if (seconds < 60) app.t("$seconds 秒", "$seconds s") else (seconds / 60).toString() + app.t(" 分钟", " min")
            })
    }
    Panel {
        ChoiceSetting(app, "canvasBg", app.t("画布背景", "Canvas background"), "global", listOf(
            "global" to app.t("透明", "Transparent"), "gray" to app.t("灰色", "Gray"),
            "white" to app.t("白色", "White"), "black" to app.t("黑色", "Black")))
        ChoiceSetting(app, "nodeEditorElementLayout", app.t("元素布局", "Element layout"), "traditional",
            listOf("traditional" to app.t("传统", "Traditional"), "list" to app.t("列表", "List")))
        ChoiceSetting(app, "gateStd", app.t("逻辑门符号标准", "Logic gate symbols"), "ansi",
            listOf("ansi" to "ANSI/IEEE", "iec" to "IEC"))
        SwitchSetting(app, "nodeMiniMap", app.t("画布小地图", "Canvas minimap"), true)
        SwitchSetting(app, "nodeSnap", app.t("拖动对齐网格", "Snap to grid"), true)
        SliderSetting(app, "editorToolbarScale", app.t("顶部菜单栏大小", "Toolbar size"), 1.0, .5f..1.6f, 22)
        SliderSetting(app, "editorZoomScale", app.t("缩放按钮大小", "Zoom controls"), 1.0, .5f..1.6f, 22)
    }
}
