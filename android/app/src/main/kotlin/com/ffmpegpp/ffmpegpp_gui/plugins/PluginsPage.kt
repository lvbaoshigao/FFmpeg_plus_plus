package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

@Composable
internal fun PluginNote(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
internal fun PluginSearch(app: MobileApp, value: String, hint: String, onChange: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val fill = if (LocalStyle.current == Appearance.Glass) colors.surface.copy(alpha = .72f)
        else colors.surfaceContainerHighest
    OutlinedTextField(value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = hint },
        singleLine = true, shape = CircleShape,
        placeholder = { Text(hint, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingIcon = { Icon(Icons.Rounded.Search, null) },
        trailingIcon = if (value.isEmpty()) null else ({
            LiquidIconButton({ onChange("") }) { Icon(Icons.Rounded.Close, app.t("清空搜索", "Clear search")) }
        }),
        colors = OutlinedTextFieldDefaults.colors(
            focusedContainerColor = fill, unfocusedContainerColor = fill,
            unfocusedBorderColor = Color.Transparent, focusedBorderColor = colors.primary,
        ),
    )
}

@Composable
internal fun PluginCard(name: String, version: String, supporting: String, icon: @Composable () -> Unit,
                        content: @Composable ColumnScope.() -> Unit) {
    val colors = MaterialTheme.colorScheme
    Panel(contentPadding = PaddingValues(start = 14.dp, top = 12.dp, end = 14.dp, bottom = 6.dp), filled = true) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Surface(Modifier.size(32.dp), shape = CircleShape, color = colors.primaryContainer,
                contentColor = colors.onPrimaryContainer) {
                Box(contentAlignment = Alignment.Center) { icon() }
            }
            Column(Modifier.weight(1f)) {
                Text(name, style = MaterialTheme.typography.titleMedium, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                if (supporting.isNotBlank()) Text(supporting, style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Text("v$version", Modifier.widthIn(max = 76.dp).background(colors.onSurface.copy(alpha = .055f), CircleShape)
                .padding(horizontal = 8.dp, vertical = 2.dp), style = MaterialTheme.typography.labelSmall,
                color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        content()
    }
}

@Composable
private fun PluginSummary(app: MobileApp, m: PluginManifest) {
    val locale = app.plugins.locale
    Text(m.info.pluginLabel("Name", locale), style = MaterialTheme.typography.titleMedium)
    SelectionContainer { PluginNote(m.id + "  v" + m.version) }
    val author = m.info.optString("Author")
    if (author.isNotBlank()) PluginNote(app.t("作者  ", "By  ") + author)
    val description = m.info.pluginLabel("Summary", locale)
    if (description.isNotBlank()) Text(description)
    if (m.info.getBoolean("IsPreview")) Text(app.t("预览版，可能不稳定", "Preview build. May be unstable."), color = MaterialTheme.colorScheme.error)
    if (m.module == null) PluginNote(app.t("仅包含数据，无可执行模块", "Data only, no executable module"))
    else PluginNote("WebAssembly · " + m.limits.getInt("memory_mb") + " MiB · " + m.limits.getInt("time_ms") + " ms · " + m.limits.getInt("fuel") + " fuel")
    if (m.platforms.isNotEmpty()) PluginNote(app.t("支持系统  ", "Supported systems  ") + m.platforms.joinToString())
    if (!m.compatible(BuildConfig.VERSION_NAME)) Text(app.t("与此应用版本不兼容", "Incompatible with this release"), color = MaterialTheme.colorScheme.error)
    PluginNote(app.t("应用版本  ", "App version  ") + m.json.getString("app_version"))
    if (m.required.isNotEmpty()) PluginNote(app.t("所需能力  ", "Requires  ") + m.required.joinToString())
    if (m.dependencies.isNotEmpty()) PluginNote(app.t("依赖  ", "Dependencies  ") + m.dependencies.entries.joinToString { it.key + " " + it.value })
    if (m.json.has("languages")) PluginNote(app.t("支持语言  ", "Languages  ") + m.json.pluginStrings("languages").joinToString())
}

private fun permissionTitle(app: MobileApp, key: String) = when (key) {
    "files.read" -> app.t("读取此插件的私有数据", "Read this plugin’s private data")
    "files.write" -> app.t("写入此插件的私有数据", "Write this plugin’s private data")
    else -> app.t("访问网络  ", "Connect to  ") + key.removePrefix("network:")
}

@Composable
internal fun PluginInstallDialog(app: MobileApp, pkg: PluginPackage, close: () -> Unit, install: (Boolean) -> Unit) {
    val m = pkg.manifest
    val old = app.plugins.installed.firstOrNull { it.id == m.id }
    val newer = old == null || m.semVer > old.manifest.semVer
    val title = if (old == null) app.t("安装插件", "Install plugin") else app.t("更新插件", "Update plugin")
    var acknowledged by remember(pkg) { mutableStateOf(false) }
    PluginDialog(app, title, { app.plugins.installLog(app.t("取消安装", "Install cancelled") + " · " + m.id); close() },
        if (m.supported) app.t("确认安装", "Install") else app.t("强行安装", "Force install"),
        newer && m.compatible(BuildConfig.VERSION_NAME) && (m.supported || acknowledged), { install(!m.supported && acknowledged) }) {
        if (!m.supported) {
            Text(app.t("此插件仅支持 ", "This plugin only supports ") + m.platforms.joinToString() +
                app.t("。当前设备为 Android。强行安装后仍然不能启用或使用插件。更新会替换现有版本并停用依赖它的插件。建议取消。",
                    ". This device runs Android. The plugin cannot be enabled or used. Updating replaces the current version and disables dependents. Cancel to keep your setup."), color = MaterialTheme.colorScheme.error)
            ToggleRow(app.t("我了解风险，仅保存插件", "I understand. Store the package only"), acknowledged) { acknowledged = it }
        }
        PluginSummary(app, m)
        HorizontalDivider()
        if (old != null) Text(app.t("当前版本  ", "Current version  ") + old.manifest.version)
        if (!newer) Text(app.t("仅允许安装更高版本。如需恢复旧版，请使用回滚。", "Only newer versions can replace a plugin. Use rollback to restore an older release."), color = MaterialTheme.colorScheme.error)
        val count = pluginGroups.sumOf { m.json.pluginItems(it).size }
        Text(app.t("包含 ", "Includes ") + m.nodes.size + app.t(" 个节点，", " nodes and ") + count + app.t(" 个数据包", " data packs"))
        for (node in m.nodes) PluginNote(node.pluginLabel("name", app.plugins.locale))
        for (group in pluginGroups) for (pack in m.json.pluginItems(group)) PluginNote(pack.pluginLabel("name", app.plugins.locale))
        for (permission in m.grants) PluginNote(permissionTitle(app, permission))
        Text(app.t("安装后默认停用，启用时再选择权限。更新会停用依赖此插件的其他插件。",
            "Installed plugins start disabled. Choose permissions when enabling. Updating also disables dependent plugins."))
        var showFiles by remember { mutableStateOf(false) }
        SettingRow(app.t("安装包文件", "Package contents"), pkg.files.size.toString() + app.t(" 个文件 · ", " files · ") +
            ((pkg.size + 1023) / 1024) + " KiB", { showFiles = !showFiles }) {
            Icon(if (showFiles) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null)
        }
        if (showFiles) SelectionContainer { PluginNote(pkg.files.keys.sorted().joinToString("\n")) }
        SelectionContainer { PluginNote("SHA-256\n" + pkg.digest) }
    }
}

@Composable
private fun GrantDialog(app: MobileApp, p: InstalledPlugin, close: () -> Unit, accept: (Set<String>, Boolean) -> Unit) {
    var trusted by remember { mutableStateOf(false) }
    var preview by remember { mutableStateOf(!p.manifest.info.getBoolean("IsPreview")) }
    var grants by remember { mutableStateOf(p.grants) }
    PluginDialog(app, app.t("启用前请核对来源", "Review before enabling"), close, app.t("启用", "Enable"), trusted && preview,
        { accept(grants, preview) }) {
        Text(p.manifest.info.pluginLabel("Name", app.plugins.locale) + "  v" + p.manifest.version)
        PluginNote(p.id)
        Text(app.t("应用会校验安装包格式和接口兼容性，未经安全审计的代码仍可能有风险。启用后工作流可调用插件节点。",
            "The app checks format and compatibility. Plugin code has not been audited. Workflows can run its nodes once enabled."), color = MaterialTheme.colorScheme.error)
        ToggleRow(app.t("我已核对来源并愿意启用", "I trust this source and want to enable the plugin"), trusted) { trusted = it }
        if (p.manifest.info.getBoolean("IsPreview")) ToggleRow(app.t("我了解预览版可能不稳定", "I understand previews may be unstable"), preview) { preview = it }
        HorizontalDivider()
        if (p.manifest.grants.isEmpty()) PluginNote(app.t("未申请文件或网络权限", "No file or network permissions requested."))
        else {
            Text(app.t("可选权限，未开启即拒绝", "Optional permissions. Off means denied."))
            for (permission in p.manifest.grants) ToggleRow(permissionTitle(app, permission), permission in grants) {
                grants = if (it) grants + permission else grants - permission
            }
        }
    }
}

@Composable
internal fun PluginThemePreview(app: MobileApp, values: JSONObject) {
    val settings = remember(values) { pluginThemeSettings(values) }
    val current = app.settings
    val preview = remember(current, settings) { current.withChanges(settings) }
    val changes = remember(current, settings) {
        settings.filter { (key, value) -> !pluginEqual(current.opt(key), value) }.toSortedMap()
    }
    var expanded by remember(values) { mutableStateOf(false) }
    MobileTheme(app, preview) {
        val colors = MaterialTheme.colorScheme
        val style = when (LocalStyle.current) {
            Appearance.Material -> app.t("莫奈", "Monet")
            Appearance.Glass -> app.t("液态玻璃", "Liquid glass")
        }
        Surface(Modifier.fillMaxWidth(), shape = panelShape(),
            color = colors.surfaceContainerHigh, contentColor = colors.onSurface) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(style, style = MaterialTheme.typography.titleMedium)
                Text(app.t("视频、音频和图片", "Video, audio and images"), style = MaterialTheme.typography.bodyMedium)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Palette, null, Modifier.size(20.dp), tint = colors.primary)
                    Text(app.t("主题色", "Accent color"), Modifier.background(colors.primary, CircleShape)
                        .padding(horizontal = 12.dp, vertical = 4.dp), style = MaterialTheme.typography.labelMedium, color = colors.onPrimary)
                }
            }
        }
    }
    if (values.has("font_family") && "fontFamily" !in settings) {
        PluginNote(app.t("字体不可用，保留当前字体。", "Font unavailable. The current font will be kept."))
    }
    if (changes.isNotEmpty()) {
        SettingRow(app.t("查看设置变更", "Review changes") + " (" + changes.size + ")", onClick = { expanded = !expanded }) {
            Icon(if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null)
        }
        if (expanded) {
            fun display(key: String, value: Any?) = when {
                value == null -> "–"
                key == "themeColor2" && value is Number && value.toLong() == -1L -> app.t("关闭", "Off")
                key in setOf("themeColor", "themeColor2", "borderColor") && value is Number && value.toLong() >= 0L ->
                    "#" + value.toLong().toString(16).padStart(8, '0').uppercase()
                else -> value.toString()
            }
            PluginNote(changes.entries.joinToString("\n") { (key, value) ->
                key + "   " + display(key, current.opt(key)) + " → " + display(key, value)
            })
        }
    }
}

@Composable
private fun PackDialog(app: MobileApp, p: InstalledPlugin, group: String, pack: JSONObject,
                       close: () -> Unit, accept: (Boolean) -> Unit) {
    var wallpaper by remember { mutableStateOf(pack.has("wallpaper")) }
    val apply = group in setOf("themes", "icon_packs", "language_packs")
    PluginDialog(app, pack.pluginLabel("name", app.plugins.locale), close,
        if (apply) app.t("应用", "Apply") else app.t("导入", "Import"), onAccept = { accept(wallpaper) }) {
        PluginNote(p.id)
        when (group) {
            "themes" -> {
                val values = pack.getJSONObject("values")
                PluginThemePreview(app, values)
                pack.optJSONObject("wallpaper")?.let {
                    PluginImage(p.build, it.getString("path"), Modifier.fillMaxWidth().height(148.dp), wallpaper = true)
                    ToggleRow(app.t("同时应用壁纸副本", "Also apply a copy of the wallpaper"), wallpaper) { value -> wallpaper = value }
                }
            }
            "icon_packs" -> {
                val icons = pack.getJSONObject("icons")
                PluginNote(app.t("未提供的图标保留内置图案", "Unlisted icons keep their built-in artwork."))
                for (name in icons.pluginNames().sorted()) SettingRow(name) { PluginImage(p.build, icons.getString(name), Modifier.size(32.dp)) }
            }
            "language_packs" -> {
                val strings = pack.getJSONObject("strings")
                PluginNote(pack.getString("locale") + " · " + strings.length() + app.t(" 个词条，缺失时回退到 ", " translations. Fallback ") + pack.optString("fallback", "en"))
                for (name in strings.pluginNames().take(6)) SettingRow(name, strings.getString(name))
            }
            "ai_configs" -> {
                Text(app.t("每个配置均作为未启用的副本导入，不携带密钥。请在 AI 设置里核对服务地址后再启用。",
                    "Profiles are imported as disabled copies without keys. Check the endpoints in AI settings before enabling."))
                for (row in pack.pluginItems("profiles")) {
                    val profile = row.getJSONObject("profile")
                    SettingRow(profile.getString("name"), profile.getString("provider") + "\n" + profile.getString("api_url") + profile.optString("api_path") +
                        "\n" + profile.pluginItems("models").joinToString { it.getString("id") })
                }
            }
            "skill_packs" -> {
                Text(app.t("导入的技能默认关闭，启用前请审阅全部指令。", "Imported skills start disabled. Review the instructions before enabling them."))
                for (skill in pack.pluginItems("skills")) {
                    SettingRow(skill.getString("name"), skill.optString("description"))
                    SelectionContainer { PluginNote(skill.getString("instructions")) }
                }
            }
        }
    }
}

@Composable
private fun PluginDetails(app: MobileApp, p: InstalledPlugin, run: (suspend () -> Unit) -> Unit) {
    val m = p.manifest
    val locale = app.plugins.locale
    var dialog by remember(p) { mutableStateOf("") }
    var contribution by remember(p) { mutableStateOf<Pair<String, JSONObject>?>(null) }
    val close = { dialog = "" }
    fun execute(block: suspend () -> Unit) { close(); run(block) }
    PluginSummary(app, m)
    if (m.grants.isNotEmpty()) {
        HorizontalDivider()
        for (grant in m.grants) SettingRow(permissionTitle(app, grant),
            if (grant in p.grants) app.t("已授权", "Granted") else app.t("未授权", "Denied"))
        if (p.enabled) LiquidOutlinedButton({ dialog = "enable" }) { Text(app.t("调整权限", "Edit permissions")) }
    }
    if (m.nodes.isNotEmpty()) {
        HorizontalDivider()
        Text(app.t("可用节点", "Nodes"), style = MaterialTheme.typography.titleMedium)
        for (node in m.nodes) {
            val id = node.getString("id")
            SettingRow(node.pluginLabel("name", locale), node.pluginStrings("input_types").joinToString(" / ") + " → " + node.getString("output_type"),
                { dialog = "node:$id" }) {
                AppSwitch(id !in p.disabledNodes, { value -> execute { app.plugins.setNode(p, id, value) } })
            }
            if (dialog == "node:$id") PluginDialog(app, node.pluginLabel("name", locale), close) {
                PluginNote(id)
                Text(node.pluginLabel("fun", locale))
                PluginNote(node.pluginStrings("input_types").joinToString(" / ") + " → " + node.getString("output_type"))
                if (node.optBoolean("IsLogic")) PluginNote(app.t("可连接控制流", "Accepts control connections"))
                if (node.optString("output_policy") == "optional") PluginNote(app.t("允许无输出完成", "May finish without output"))
                for (field in node.pluginItems("fields")) SettingRow(field.pluginLabel("label", locale), field.getString("type") + " · " + field.get("default"))
                node.optJSONObject("connection_rules")?.let { PluginNote(it.toString(2)) }
            }
        }
    }
    for (group in pluginGroups) {
        val packs = m.json.pluginItems(group)
        if (packs.isEmpty()) continue
        HorizontalDivider()
        Text(when (group) {
            "themes" -> app.t("主题和壁纸", "Themes and wallpapers")
            "language_packs" -> app.t("语言包", "Language packs")
            "icon_packs" -> app.t("图标包", "Icon packs")
            "ai_configs" -> app.t("AI 模型配置", "AI profiles")
            else -> app.t("助手技能", "Assistant skills")
        }, style = MaterialTheme.typography.titleMedium)
        for (pack in packs) {
            val enabled = p.enabled && p.verified
            SettingRow(pack.pluginLabel("name", locale), if (enabled) app.t("预览和使用", "Preview and use") else app.t("启用插件后可用", "Enable the plugin to use"),
                if (enabled) ({ contribution = group to pack }) else null)
        }
    }
    HorizontalDivider()
    if (m.settings.isNotEmpty()) SettingRow(app.t("插件设置", "Plugin settings"), onClick = { dialog = "settings" })
    SettingRow(app.t("自检", "Run self-check"), app.t("检查文件、模块与声明是否一致", "Verify files and exported metadata"), {
        execute { app.plugins.selfCheck(p); app.toast(app.t("自检通过", "Self-check passed")) }
    })
    p.previous?.let { previous -> SettingRow(app.t("回滚版本", "Roll back"), previous.manifest.version, { dialog = "rollback" }) }
    TextButton({ dialog = "remove" }) { Text(app.t("卸载插件", "Uninstall plugin"), color = MaterialTheme.colorScheme.error) }
    when (dialog) {
        "enable" -> GrantDialog(app, p, close) { grants, accepted -> execute { app.plugins.enable(p, grants, accepted) } }
        "settings" -> PluginSettingsDialog(app, p, close) { settings -> execute { app.plugins.save(p, settings) } }
        "remove" -> ConfirmDialog(app.t("卸载插件？", "Uninstall plugin?"), app.t("将删除当前和回滚版本、私有数据并停用依赖此插件的其他插件。已导入的副本会保留。",
            "Removes both versions and private data, and disables dependent plugins. Imported copies are kept."), close) { execute { app.plugins.uninstall(p) } }
        "rollback" -> ConfirmDialog(app.t("回滚版本？", "Roll back?"), app.t("此插件与依赖它的插件将停用，需要重新授权。",
            "This plugin and its dependents will be disabled. Review permissions again before enabling."), close) { execute { app.plugins.rollback(p) } }
    }
    contribution?.let { (group, pack) -> PackDialog(app, p, group, pack, { contribution = null }) { includeWallpaper ->
        contribution = null
        execute {
            app.plugins.contribute(p, group, pack, includeWallpaper)
            app.toast(app.t("已应用或导入", "Applied or imported"))
        }
    } }
}

@Composable
fun PluginsPage(app: MobileApp) {
    val store = app.plugins
    var query by rememberSaveable { mutableStateOf("") }
    var expanded by rememberSaveable { mutableStateOf("") }
    var grant by remember { mutableStateOf<InstalledPlugin?>(null) }
    var busy by remember { mutableStateOf(false) }
    var candidate by remember { mutableStateOf<PluginPackage?>(null) }
    var menu by remember { mutableStateOf(false) }
    var showLog by remember { mutableStateOf(false) }
    if (showLog) PluginDialog(app, app.t("安装日志", "Installation log"), { showLog = false }) {
        val records = app.logs.filter { it.source == "plugin-install" }.takeLast(150)
        if (records.isEmpty()) PluginNote(app.t("暂无安装记录", "No installations yet"))
        androidx.compose.foundation.text.selection.SelectionContainer {
            val time = java.text.DateFormat.getTimeInstance(java.text.DateFormat.MEDIUM)
            Text(records.joinToString("\n") { time.format(java.util.Date(it.time)) + "  " + it.message }, style = MaterialTheme.typography.bodySmall)
        }
    }
    val list = store.installed
    val locale = store.locale
    val filtered = list.filter { plugin ->
        val m = plugin.manifest
        query.isBlank() || listOf(m.id, m.info.pluginLabel("Name", locale), m.info.pluginLabel("Summary", locale), m.info.optString("Author")).any { it.contains(query.trim(), true) }
    }
    fun run(action: suspend () -> Unit) {
        if (busy) return
        busy = true
        app.runJob { try { action() } finally { busy = false } }
    }
    val install = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) run { candidate = store.inspect(uri) }
    }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri ->
        if (uri != null) run {
            withContext(Dispatchers.IO) { exportPluginSdk(app.context, uri) }
            app.toast(app.t("已导出 SDK", "SDK exported"))
        }
    }
    BackHandler(expanded.isNotEmpty()) { expanded = "" }
    Column(Modifier.fillMaxSize()) {
        PageHeader(app.t("插件", "Plugins"), app.t("已启用 ", "Enabled ") + list.count { it.enabled && it.verified } + " / " + list.size) {
            LiquidIconButton({ install.launch(arrayOf("*/*")) }, enabled = !busy && !store.loading) { Icon(Icons.Rounded.Add, app.t("从文件安装", "Install from file")) }
            LiquidIconButton({ app.go("market") }, enabled = !busy) { Icon(Icons.Rounded.Storefront, app.t("插件市场", "Plugin marketplace")) }
            OverflowMenu(app.t("更多操作", "More actions"), menu, { menu = true }, { menu = false }, enabled = !busy) {
                OverflowItem({ Text(app.t("安装日志", "Installation log")) }, { menu = false; showLog = true })
                OverflowItem({ Text(app.t("导出插件 SDK", "Export plugin SDK")) }, { menu = false; export.launch("ffmpegpp-plugin-sdk-v1.zip") })
                OverflowItem({ Text(app.t("重新加载", "Reload")) }, { menu = false; run { store.refresh() } })
            }
        }
        if (busy || store.loading) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = workspaceListPadding(horizontal = 12.dp, top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (store.errorMessage != null) item { Panel {
                Text(store.errorMessage.orEmpty(), color = MaterialTheme.colorScheme.error)
                LiquidOutlinedButton({ run { store.refresh() } }) { Text(app.t("重试", "Retry")) }
            } }
            if (!store.loading && !store.runtimeReady) item { PluginNote(app.t("原生运行时不可用，仍可使用数据包。", "Wasm is unavailable. Data packs still work.")) }
            if (list.isEmpty() && !store.loading) item { Panel {
                Text(app.t("添加第一个插件", "Add your first plugin"), style = MaterialTheme.typography.titleLarge)
                PluginNote(app.t("为工作流添加节点，或安装语言包、图标和主题。只安装可信来源的 .fppplugin 文件。",
                    "Add workflow nodes, translations, icons and themes. Install .fppplugin files from sources you trust."))
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    LiquidPrimaryButton({ app.go("market") }, enabled = !busy) { Text(app.t("浏览插件市场", "Browse marketplace")) }
                    LiquidOutlinedButton({ install.launch(arrayOf("*/*")) }, enabled = !busy) { Text(app.t("从文件安装", "Install from file")) }
                }
                TextButton({ export.launch("ffmpegpp-plugin-sdk-v1.zip") }) { Text(app.t("导出插件 SDK", "Export plugin SDK")) }
            } }
            if (list.isNotEmpty()) item {
                PluginSearch(app, query, app.t("搜索插件、作者或标识符", "Search plugins, authors or IDs")) { query = it }
            }
            if (filtered.isEmpty() && list.isNotEmpty()) item { SettingRow(app.t("没有匹配的插件", "No matching plugins"), app.t("清空搜索", "Clear search"), { query = "" }) }
            items(filtered, key = { it.id }) { p ->
                val m = p.manifest
                val open = expanded == p.id
                val name = m.info.pluginLabel("Name", locale)
                val state = if (!m.supported) app.t("系统不兼容", "Unsupported OS") else if (p.enabled && p.verified) app.t("已启用", "Enabled") else app.t("未启用", "Inactive")
                PluginCard(name, m.version, state, icon = {
                    PluginImage(p.build, m.info.optString("Icon"), Modifier.size(24.dp))
                }) {
                    if (p.issue != null) Text(p.issue, color = MaterialTheme.colorScheme.error)
                    if (!open) Text(m.info.pluginLabel("Summary", locale), maxLines = 3, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        TextButton({ expanded = if (open) "" else p.id }, Modifier.weight(1f, fill = false)) {
                            Text(if (open) app.t("收起详情", "Hide details") else app.t("管理插件", "Manage plugin"), Modifier.weight(1f, fill = false))
                            Icon(if (open) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null)
                        }
                        AppSwitch(p.enabled, { if (it) grant = p else run { store.disable(p) } },
                            Modifier.semantics { contentDescription = name }, enabled = !busy && !store.loading && (p.enabled || m.supported))
                    }
                    if (open) PluginDetails(app, p, ::run)
                }
            }
        }
    }
    candidate?.let { pkg -> PluginInstallDialog(app, pkg, { candidate = null }) { force ->
        candidate = null
        run { store.install(pkg, force); expanded = pkg.manifest.id; query = ""; app.toast(if (force) app.t("已强行安装，系统不兼容，无法启用", "Installed. Unsupported OS, activation blocked.") else app.t("安装完成，请核对权限后启用", "Installed. Review permissions before enabling.")) }
    } }
    grant?.let { p -> GrantDialog(app, p, { grant = null }) { grants, accepted ->
        grant = null
        run { store.enable(p, grants, accepted) }
    } }
}
