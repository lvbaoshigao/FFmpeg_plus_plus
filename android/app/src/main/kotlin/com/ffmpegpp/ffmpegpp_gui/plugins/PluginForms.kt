package com.ffmpegpp.ffmpegpp_gui

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Extension
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.Locale
import org.json.JSONObject

@Composable
internal fun PluginImage(build: PluginBuild?, path: String?, modifier: Modifier,
                         fallback: ImageVector = Icons.Rounded.Extension, description: String? = null,
                         wallpaper: Boolean = false) {
    key(build, path) {
        val image by produceState<ImageBitmap?>(null, build, path) {
            if (build == null || path.isNullOrEmpty()) return@produceState
            value = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = build.asset(path).inputStream().use { it.pluginBytes(if (wallpaper) pluginFileLimit else 512 * 1024) }
                    checkPluginImage(path, bytes, wallpaper)
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                    val options = BitmapFactory.Options().apply {
                        inSampleSize = 1
                        val limit = if (wallpaper) 640 else 96
                        while (maxOf(bounds.outWidth, bounds.outHeight) / inSampleSize > limit * 2) inSampleSize *= 2
                    }
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.asImageBitmap()
                }.getOrNull()
            }
        }
        val bitmap = image
        if (bitmap == null) Icon(fallback, description, modifier)
        else Image(bitmap, description, modifier, contentScale = if (wallpaper) ContentScale.Crop else ContentScale.Fit)
    }
}

@Composable
fun PluginIcon(app: MobileApp, name: String, fallback: ImageVector, description: String? = null, modifier: Modifier = Modifier) {
    val asset = app.plugins.icon(name)
    PluginImage(asset?.first, asset?.second, modifier.size(24.dp), fallback, description)
}

@Composable
internal fun PluginDialog(app: MobileApp, title: String, onClose: () -> Unit, action: String? = null,
                          enabled: Boolean = true, onAccept: () -> Unit = {}, body: @Composable ColumnScope.() -> Unit) {
    AppAlertDialog(onDismissRequest = onClose, title = { Text(title, maxLines = 3) }, text = {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp), content = body)
    }, confirmButton = {
        if (action != null) TextButton(onClick = onAccept, enabled = enabled) { Text(action) }
    }, dismissButton = {
        TextButton(onClick = onClose) { Text(if (action == null) app.t("关闭", "Close") else app.t("取消", "Cancel")) }
    })
}

@Composable
private fun PluginFields(app: MobileApp, fields: List<JSONObject>, values: JSONObject,
                         onInvalid: (String, Boolean) -> Unit = { _, _ -> }, onChange: (JSONObject) -> Unit) {
    for (field in fields) key(field.getString("key")) {
        val name = field.getString("key")
        val type = field.getString("type")
        val label = field.pluginLabel("label", app.plugins.locale)
        val value = values.opt(name) ?: field.get("default")
        fun update(raw: Any) {
            onInvalid(name, false)
            onChange(values.copyJson().put(name, pluginValue(field, raw)))
        }
        when (type) {
            "boolean" -> ToggleRow(label, value == true) { update(it) }
            "select" -> ChoiceDropdown(label, field.pluginStrings("options"), value.toString(),
                label = { option ->
                    when (option) {
                        "horizontal" -> app.t("水平", "Horizontal")
                        "vertical" -> app.t("垂直", "Vertical")
                        else -> option
                    }
                }, onSelected = ::update)
            else -> {
                val numeric = type == "integer" || type == "number"
                val range = if (field.has("min") || field.has("max"))
                    field.optString("min", "−∞") + " … " + field.optString("max", "+∞") else ""
                var text by remember { mutableStateOf(value.toString()) }
                var invalid by remember { mutableStateOf(false) }
                AppTextField(text, { incoming ->
                    text = incoming.take(16384)
                    val raw: Any? = if (numeric) text.trim().replace(',', '.').toDoubleOrNull() else text
                    val valid = raw?.let { runCatching { pluginValue(field, it) }.getOrNull() }
                    invalid = valid == null
                    if (valid == null) onInvalid(name, true) else update(valid)
                }, modifier = Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = numeric,
                    keyboardOptions = KeyboardOptions(keyboardType = if (numeric) KeyboardType.Decimal else KeyboardType.Text),
                    isError = invalid, supportingText = if (invalid || range.isNotEmpty()) ({
                        Text((if (invalid) app.t("数值无效，保留上次有效值。", "Invalid input. The last valid value is kept. ") else "") + range)
                    }) else null)
            }
        }
    }
}

@Composable
fun PluginParams(app: MobileApp, params: JSONObject, onChange: (JSONObject) -> Unit) {
    val match = app.plugins.resolve(params)
    if (match == null) {
        val identity = params.optJSONObject("_plugin")
        Text(app.t("插件未启用或版本不匹配。请启用对应版本，或重新添加节点。",
            "Enable the matching plugin version or reinsert this node."), color = MaterialTheme.colorScheme.error)
        Text(listOfNotNull(identity?.optString("id"), identity?.optString("node"), identity?.optString("version")).joinToString(" / "))
        if (app.plugins.feature) TextButton({ app.go("plugins") }) { Text(app.t("管理插件", "Manage plugins")) }
        return
    }
    val (plugin, definition) = match
    val values = params.optJSONObject("values") ?: JSONObject()
    val locale = app.plugins.locale
    val fields by produceState(definition.pluginItems("fields"), plugin, definition, locale, app.activeId) {
        value = definition.pluginItems("fields")
        try { value = app.plugins.fields(plugin, definition) }
        catch (e: CancellationException) { throw e }
        catch (_: Exception) { /* The editor export is optional. Use the verified manifest instead. */ }
    }
    val description = definition.pluginLabel("fun", locale)
    if (description.isNotBlank()) Text(description, style = MaterialTheme.typography.bodyMedium)
    val valid = remember(values, definition) { runCatching { pluginForm(definition.pluginItems("fields"), values) }.isSuccess }
    if (!valid) Text(app.t("参数与当前定义不匹配。请恢复默认值。", "Parameters do not match this version. Restore defaults."), color = MaterialTheme.colorScheme.error)
    if (fields.isEmpty()) Text(app.t("此节点无需参数", "This node takes no parameters."))
    var reset by remember { mutableIntStateOf(0) }
    key(plugin, definition, reset) {
        if (valid && definition.optString("editor") == "visual_crop") {
            val item = app.active
            val width = item?.info?.optInt("width") ?: 0
            val height = item?.info?.optInt("height") ?: 0
            if (item?.kind == "video" && width > 0 && height > 0) {
                var open by remember(item.id) { mutableStateOf(false) }
                LiquidOutlinedButton({ open = true }, Modifier.fillMaxWidth()) {
                    Text(app.t("框选区域", "Select area") + " · $width × $height")
                }
                if (open) {
                    val form = ParamForm(app, "videoCrop", values) { selected ->
                        val next = values.copyJson()
                        for (key in cropKeys) next.put(key, selected.getInt(key))
                        if (app.plugins.resolve(params)?.first === plugin && app.activeId == item.id) {
                            runCatching { pluginForm(fields, next) }.onSuccess {
                                reset++
                                onChange(params.copyJson().put("values", it))
                            }.onFailure { app.toast(app.t("选区超出插件允许的范围", "Outside plugin limits")) }
                        }
                    }
                    with(form) {
                        PreviewFrame(item, 0.0) { bitmap -> CropDialog(bitmap, width, height, false, false) { open = false } }
                    }
                    TextButton({ open = false }) { Text(app.t("取消", "Cancel")) }
                }
            } else Text(app.t("绑定视频后可框选区域。", "Bind a video to select an area."))
        }
        PluginFields(app, fields, values) { onChange(params.copyJson().put("values", it)) }
    }
    if (fields.isNotEmpty() || !valid) TextButton({
        reset++
        onChange(params.copyJson().put("values", pluginForm(fields)))
    }) { Text(app.t("恢复默认值", "Restore defaults")) }
}

@Composable
internal fun PluginSettingsDialog(app: MobileApp, p: InstalledPlugin, close: () -> Unit, save: (JSONObject) -> Unit) {
    var values by remember(p) { mutableStateOf(p.settings) }
    var reset by remember { mutableIntStateOf(0) }
    var invalid by remember { mutableStateOf(emptySet<String>()) }
    PluginDialog(app, p.manifest.json.optJSONObject("settings")?.optString("name")?.takeIf { it.isNotBlank() }
        ?: p.manifest.info.pluginLabel("Name", app.plugins.locale), close, app.t("保存", "Save"), invalid.isEmpty(), { save(values) }) {
        key(reset) {
            PluginFields(app, p.manifest.settings, values, { key, error -> invalid = if (error) invalid + key else invalid - key }) { values = it }
        }
        TextButton({ values = p.manifest.preferences(JSONObject()); invalid = emptySet(); reset++ }) {
            Text(app.t("恢复默认值", "Restore defaults"))
        }
    }
}

@Composable
fun PluginAppearanceRows(app: MobileApp) {
    if (!app.plugins.feature) return
    val installed = app.plugins.installed.filter { it.enabled && it.verified }
    val currentLanguage = app.settings.optString("language")
    val currentIcons = app.settings.optString("pluginIconPack")
    val currentLocale = app.settings.optString("pluginLanguage")
    for (group in listOf("language_packs", "icon_packs", "pluginLanguage")) {
        val title = when (group) {
            "language_packs" -> app.t("语言包", "Language packs")
            "pluginLanguage" -> app.t("插件显示语言", "Plugin display language")
            else -> app.t("图标包", "Icon packs")
        }
        val choices = linkedMapOf<String, String>()
        val selected = when (group) {
            "language_packs" -> {
                choices["en"] = "English"; choices["zh"] = "简体中文"; choices["system"] = app.t("跟随系统", "System")
                currentLanguage
            }
            "pluginLanguage" -> { choices[""] = app.t("跟随应用", "Follow app"); currentLocale }
            else -> { choices[""] = app.t("内置图标", "Built-in icons"); currentIcons }
        }
        for (plugin in installed) {
            val manifest = plugin.manifest
            if (group == "pluginLanguage") {
                val locales = manifest.json.pluginStrings("languages") + listOf("en", "zh") +
                    (manifest.nodes + manifest.settings + listOf(manifest.info) + manifest.nodes.flatMap { it.pluginItems("fields") })
                        .flatMap { it.optJSONObject("localizations")?.pluginNames().orEmpty() }
                for (locale in locales) choices[locale] = Locale.forLanguageTag(locale.replace('_', '-')).displayName + " ($locale)"
            } else for (pack in manifest.json.pluginItems(group)) {
                val id = if (group == "language_packs") "plugin:" + plugin.id + "/" + pack.getString("locale")
                    else plugin.id + "/" + pack.getString("id")
                choices[id] = pack.pluginLabel("name", app.plugins.locale) + " · " + manifest.info.pluginLabel("Name", app.plugins.locale)
            }
        }
        key(group) {
            ChoiceDropdown(title, choices.keys.toList(), selected.takeIf { it in choices }, label = { choices.getValue(it) },
                fallback = app.t("当前包未启用，使用内置内容", "Inactive pack. Using built-in resources.")) { id ->
                app.put(when (group) { "icon_packs" -> "pluginIconPack"; "pluginLanguage" -> group; else -> "language" }, id)
            }
        }
    }
    TextButton({ app.go("plugins") }) { Text(app.t("管理插件", "Manage plugins")) }
}
