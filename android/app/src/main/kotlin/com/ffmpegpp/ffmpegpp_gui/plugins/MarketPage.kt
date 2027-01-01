package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.style.TextOverflow
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import org.json.JSONArray

private fun marketSources(app: MobileApp): List<PluginSource> {
    val saved = app.settings.pluginItems("pluginMarketSources").take(31).mapNotNull {
        runCatching { PluginSource(it.getString("location"), it.optString("ref", "main")) }.getOrNull()
    }
    return (listOf(PluginSource()) + saved).distinctBy { it.key }
}

@Composable
private fun MarketTextButton(
    onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
        TextButton(onClick, modifier.defaultMinSize(minWidth = 36.dp, minHeight = 36.dp), enabled,
            contentPadding = PaddingValues(horizontal = 10.dp, vertical = 6.dp)) {
            ProvideTextStyle(MaterialTheme.typography.labelLarge.copy(fontSize = 14.sp, lineHeight = 20.sp)) { content() }
        }
    }
}

@Composable
private fun SourceManager(app: MobileApp, sources: List<PluginSource>, close: () -> Unit, changed: () -> Unit) {
    val store = app.plugins
    val scope = rememberCoroutineScope()
    val searchFocus = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    var action by remember { mutableStateOf("") }
    var current by remember { mutableStateOf<PluginSource?>(null) }
    var url by remember { mutableStateOf("") }
    var ref by remember { mutableStateOf("main") }
    var token by remember { mutableStateOf("") }
    var message by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var trusted by remember { mutableStateOf(false) }
    var hideWarning by remember { mutableStateOf(false) }
    val hidden = app.settings.optBoolean("pluginHideSourceWarning")
    fun reset() { action = ""; current = null; message = ""; token = ""; trusted = false }
    fun closeSearch() { focus.clearFocus(); searching = false; query = "" }
    fun persist(items: List<PluginSource>) {
        app.put("pluginMarketSources", JSONArray(items.filterNot { it.builtin }.map { it.json() }))
    }
    fun update(block: suspend () -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            try { block(); changed(); reset() }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { message = e.message ?: app.t("保存失败", "Could not save") }
            finally { busy = false }
        }
    }
    BackHandler {
        if (!busy) {
            if (action.isNotEmpty()) reset() else if (searching) closeSearch() else close()
        }
    }
    val filtered = sources.filter { source ->
        query.isBlank() || listOf(source.url, source.ref, if (source.builtin) app.t("默认源", "Default") else "")
            .any { it.contains(query.trim(), ignoreCase = true) }
    }
    Column(Modifier.fillMaxSize().imePadding()) {
        SearchablePageHeader(app.t("管理插件源", "Manage sources"),
            app.t("插件源 ", "Sources ") + sources.size, onBack = close,
            label = app.t("搜索插件源", "Search sources"), query = query, update = { query = it },
            searching = searching, open = { searching = true }, close = ::closeSearch, focus = searchFocus,
        ) {}
        Box(Modifier.fillMaxWidth().weight(1f)) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 8.dp, top = 4.dp, end = 8.dp, bottom = 64.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (filtered.isEmpty()) item {
                    Panel { Text(app.t("没有匹配的插件源", "No matching sources")) }
                }
                items(filtered, key = { it.key }) { source ->
                    Panel(contentPadding = PaddingValues(horizontal = 10.dp, vertical = 8.dp)) {
                        val hasToken by produceState(false, source, action) {
                            value = withContext(Dispatchers.IO) { store.vault.exists(source) }
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(source.url, style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp, lineHeight = 18.sp))
                            Text((if (source.builtin) app.t("默认源 · ", "Default · ") else "") + source.ref +
                                if (hasToken) app.t(" · 已保存令牌", " · Token saved") else "",
                                style = MaterialTheme.typography.bodySmall.copy(fontSize = 11.sp, lineHeight = 14.sp),
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp),
                                itemVerticalAlignment = Alignment.CenterVertically) {
                                if (source.github != null) MarketTextButton({ current = source; action = "token" }) {
                                    Text(app.t("管理令牌", "Manage token"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                                }
                                if (!source.builtin) MarketTextButton({ current = source; action = "remove" }) {
                                    Text(app.t("移除", "Remove"), color = MaterialTheme.colorScheme.error,
                                        maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
                if (hidden) item {
                    MarketTextButton({ app.put("pluginHideSourceWarning", false) }) { Text(app.t("恢复第三方源提示", "Restore source warnings")) }
                }
            }
            LiquidIconButton({ focus.clearFocus(); action = "add" },
                Modifier.align(Alignment.BottomEnd).padding(10.dp).size(44.dp),
                enabled = !busy && sources.size < 32) {
                Icon(Icons.Rounded.Add, app.t("新增软件源", "Add source"), Modifier.size(18.dp))
            }
        }
    }
    if (action.isEmpty()) return
    val title = when (action) {
        "add" -> app.t("添加插件源", "Add a source")
        "token" -> app.t("GitHub 访问令牌", "GitHub access token")
        "remove" -> app.t("移除插件源？", "Remove source?")
        else -> app.t("管理插件源", "Manage sources")
    }
    val accept = when (action) {
        "add" -> app.t("添加", "Add")
        "token" -> if (token.isBlank()) app.t("清除令牌", "Clear token") else app.t("保存", "Save")
        "remove" -> app.t("移除", "Remove")
        else -> null
    }
    PluginDialog(app, title, { if (!busy) { if (action.isEmpty()) close() else reset() } }, accept,
        !busy && (action != "add" || url.isNotBlank() && ref.isNotBlank() && (hidden || trusted)), onAccept = {
            update {
                when (action) {
                    "add" -> {
                        val source = PluginSource(url, ref.trim())
                        require(sources.none { it.key == source.key }) { app.t("插件源已存在", "Source already exists") }
                        require(sources.size < 32) { app.t("最多添加 32 个源", "Up to 32 sources") }
                        persist(sources + source)
                        if (hideWarning) app.put("pluginHideSourceWarning", true)
                        url = ""; ref = "main"
                    }
                    "token", "remove" -> {
                        val source = requireNotNull(current)
                        val remove = action == "remove"
                        val value = if (remove) "" else token.trim()
                        withContext(Dispatchers.IO) {
                            store.vault.save(source, value)
                            store.market.removeCache(source)
                        }
                        if (remove) persist(sources.filterNot { it.key == source.key })
                    }
                }
            }
        }) {
        if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        if (message.isNotEmpty()) Text(message, color = MaterialTheme.colorScheme.error)
        when (action) {
            "add" -> {
                AppTextField(url, { url = it }, Modifier.fillMaxWidth(), singleLine = true, enabled = !busy,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri), label = { Text(app.t("仓库地址", "Repository URL")) })
                PluginNote(app.t("输入 GitHub 仓库主页或 HTTPS repo.json 地址。", "Use a GitHub repository URL or an HTTPS repo.json URL."))
                AppTextField(ref, { ref = it }, Modifier.fillMaxWidth(), singleLine = true, enabled = !busy,
                    label = { Text(app.t("GitHub 分支或提交", "GitHub branch or commit")) })
                if (!hidden) {
                    Text(app.t("第三方源可分发可执行的插件。请核对地址和维护者，避免安装不可信的内容。",
                        "Third-party sources may distribute executable plugins. Verify the URL and maintainer before installing."))
                    ToggleRow(app.t("我已核对并信任该来源", "I have reviewed and trust this source"), trusted) { trusted = it }
                    ToggleRow(app.t("以后不再显示提示", "Do not show this warning again"), hideWarning) { hideWarning = it }
                }
            }
            "remove" -> {
                Text(current?.key.orEmpty())
                PluginNote(app.t("将清除这个源的访问令牌和缓存，已安装插件会保留。", "Its token and cache will be cleared. Installed plugins are kept."))
            }
            "token" -> {
                Text(current?.key.orEmpty())
                PluginNote(app.t("令牌由 Android 密钥库加密，仅用于 GitHub API。输入新令牌以替换，留空以清除。",
                    "Encrypted with Android Keystore and only sent to the GitHub API. Enter a replacement or leave blank to remove it."))
                AppTextField(token, { token = it }, Modifier.fillMaxWidth(), singleLine = true, enabled = !busy,
                    visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
                    label = { Text(app.t("访问令牌", "Access token")) })
            }
        }
    }
}

@Composable
private fun MarketEntry(app: MobileApp, catalog: PluginCatalog, module: MarketModule, downloading: Boolean,
                        available: Boolean, download: () -> Unit) {
    val old = app.plugins.installed.firstOrNull { it.id == module.id }
    val compatible = module.compatible(BuildConfig.VERSION_NAME)
    val newer = old == null || old.manifest.semVer < module.semVer
    var details by remember { mutableStateOf(false) }
    PluginCard(module.name, module.version, module.author + " · " + catalog.name, icon = {
        val glyph = when {
            "audio" in module.tags -> Icons.Rounded.GraphicEq
            "video" in module.tags -> Icons.Rounded.Movie
            "image" in module.tags -> Icons.Rounded.Photo
            "theme" in module.tags -> Icons.Rounded.Palette
            "language" in module.tags -> Icons.Rounded.Translate
            else -> Icons.Rounded.Extension
        }
        Icon(glyph, null, Modifier.size(20.dp))
    }) {
        Text(module.summary, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
        if (!compatible) Text(app.t("需要应用版本 ", "Requires app ") + module.appVersion + " · API " + module.json.getInt("api_version"), color = MaterialTheme.colorScheme.error)
        if (old != null) PluginNote(app.t("已安装 ", "Installed ") + old.manifest.version)
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.End),
            itemVerticalAlignment = Alignment.CenterVertically) {
            MarketTextButton({ details = true }, Modifier.testTag("market-details-" + module.id)) {
                Text(app.t("详情", "Details"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
            }
            if (module.github == null) LiquidActionButton({ app.openUrl(module.repo.toString().removeSuffix(".git")) }) {
                Text(app.t("查看源码", "View source"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
            }
            else LiquidActionButton(download, Modifier.testTag("market-install-" + module.id),
                enabled = available && compatible && newer) {
                // Keep one content row so the glass button's own spacing does
                // not add a second gap around the download icon.
                Row(horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (compatible && newer && !downloading) Icon(Icons.Rounded.Download, null, Modifier.size(18.dp))
                    Text(when {
                        downloading -> app.t("下载中", "Downloading")
                        !compatible -> app.t("不兼容", "Incompatible")
                        !newer -> app.t("已安装", "Installed")
                        old != null -> app.t("下载更新", "Download update")
                        else -> app.t("下载", "Download")
                    }, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
    if (details) PluginDialog(app, module.name, { details = false }) {
        Text(module.id + "  v" + module.version)
        Text(module.summary)
        PluginNote(module.author + " · " + catalog.name)
        if (module.tags.isNotEmpty()) PluginNote(module.tags.joinToString("   ") { "#$it" })
        PluginNote(catalog.source.key)
        Text(module.license + " · API " + module.json.getInt("api_version"))
        PluginNote(app.t("适用版本  ", "App version  ") + module.appVersion)
        SettingRow(app.t("源代码", "Source"), module.repo.toString() + "\n" + module.commit + "\n" + module.path, {
            val repo = module.repo.toString().removeSuffix(".git")
            app.openUrl(if (module.github != null) repo + "/tree/" + module.commit + "/" + module.path else repo)
        })
        val links = listOf(app.t("作者", "Author") to module.json.getJSONObject("author").optString("url"),
            app.t("主页", "Homepage") to module.json.optString("homepage"), app.t("反馈问题", "Issues") to module.json.optString("issues"))
        for ((label, url) in links) if (url.isNotEmpty()) SettingRow(label, url, { app.openUrl(url) })
    }
}

@Composable
fun MarketPage(app: MobileApp) = MarketPage(app) { source ->
    app.plugins.market.catalog(source, app.plugins.vault.read(source))
}

@Composable
internal fun MarketPage(app: MobileApp, loadCatalog: suspend (PluginSource) -> PluginCatalog) {
    val store = app.plugins
    val scope = rememberCoroutineScope()
    val sources = remember(app.settings) { marketSources(app) }
    val catalogs = remember { mutableStateMapOf<String, PluginCatalog>() }
    val errors = remember { mutableStateMapOf<String, String>() }
    var refresh by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(false) }
    var manage by rememberSaveable { mutableStateOf(false) }
    var selected by rememberSaveable { mutableStateOf("") }
    var query by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    var sourceMenu by remember { mutableStateOf(false) }
    val searchFocus = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    fun closeSearch() { focus.clearFocus(); searching = false; query = "" }
    var download by remember { mutableStateOf<Job?>(null) }
    var downloading by remember { mutableStateOf("") }
    var progress by remember { mutableStateOf(0 to -1) }
    var candidate by remember { mutableStateOf<PluginPackage?>(null) }
    var failure by remember { mutableStateOf<String?>(null) }
    var installing by remember { mutableStateOf(false) }
    val blocked = downloading.isNotEmpty() || installing
    LaunchedEffect(refresh, manage, sources.map { it.key }) {
        if (manage) return@LaunchedEffect
        loading = true
        errors.clear()
        val keys = sources.map { it.key }.toSet()
        if (selected !in keys) selected = ""
        catalogs.keys.toList().filterNot { it in keys }.forEach { catalogs.remove(it) }
        val gate = Semaphore(3)
        try {
            coroutineScope {
                sources.forEach { source -> launch {
                    gate.withPermit {
                        try {
                            val result = withContext(Dispatchers.IO) { loadCatalog(source) }
                            catalogs[source.key] = result
                        } catch (e: CancellationException) { throw e }
                        catch (e: Exception) { errors[source.key] = e.message ?: e.javaClass.simpleName }
                    }
                } }
            }
        } finally { loading = false }
    }
    if (manage) {
        SourceManager(app, sources, { manage = false }) { catalogs.clear(); refresh++ }
        return
    }
    BackHandler(enabled = searching, onBack = ::closeSearch)
    val visible = sources.filter { selected.isEmpty() || selected == it.key }
    val entries = visible.mapNotNull { catalogs[it.key] }.flatMap { catalog ->
        catalog.modules.filter { item ->
            query.isBlank() || (listOf(item.name, item.id, item.summary, item.author) + item.tags).any { it.contains(query.trim(), true) }
        }.map { catalog to it }
    }
    Column(Modifier.fillMaxSize()) {
        SearchablePageHeader(app.t("插件市场", "Marketplace"),
            app.t("插件源 ", "Sources ") + sources.size + app.t(" · 插件 ", " · Plugins ") + entries.size, app::back,
            label = app.t("搜索插件、作者或标签", "Search plugins, authors or tags"), query = query, update = { query = it },
            searching = searching, open = { searching = true }, close = ::closeSearch, focus = searchFocus,
            searchAction = app.t("搜索插件", "Search plugins"),
        ) { _ ->
            LiquidIconButton({ manage = true }, Modifier.size(40.dp), enabled = !blocked) {
                Icon(Icons.Rounded.Tune, app.t("管理插件源", "Manage sources"), Modifier.size(18.dp))
            }
        }
        if (loading || installing) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        if (downloading.isNotEmpty()) {
            val (received, total) = progress
            Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
                if (total > 0) AppLinearProgressIndicator(progress = { (received.toFloat() / total).coerceIn(0f, 1f) }, modifier = Modifier.fillMaxWidth())
                else AppLinearProgressIndicator(Modifier.fillMaxWidth())
                SettingRow(app.t("正在下载并校验", "Downloading and verifying"), (received / 1024).toString() + " KiB") {
                    MarketTextButton({ download?.cancel() }) { Text(app.t("取消", "Cancel")) }
                }
            }
        }
        LazyColumn(Modifier.fillMaxSize().imePadding(), contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                val all = app.t("全部来源", "All sources")
                val options = listOf("" to all) + sources.map { it.key to (catalogs[it.key]?.name ?: it.url) }
                val display = options.firstOrNull { it.first == selected }?.second ?: all
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    BoxWithConstraints(Modifier.weight(1f)) {
                        val maxPillWidth = minOf(180.dp, maxWidth)
                        Box {
                            LiquidOutlinedButton({ sourceMenu = true }, Modifier.widthIn(max = maxPillWidth)
                                .testTag("market-source-filter").semantics {
                                    contentDescription = app.t("筛选来源", "Filter by source")
                                    stateDescription = display
                                }) {
                                Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                                    Icon(Icons.Rounded.FilterList, null, Modifier.size(18.dp))
                                    Text(display, Modifier.widthIn(max = (maxPillWidth - 76.dp).coerceAtLeast(0.dp))
                                        .testTag("market-source-label"),
                                        style = MaterialTheme.typography.labelLarge.copy(fontSize = 14.sp, lineHeight = 20.sp),
                                        maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                                    MenuArrow(sourceMenu)
                                }
                            }
                            GlassDropdownMenu(sourceMenu, { sourceMenu = false }) {
                                options.forEach { option ->
                                    AppMenuItem({ Text(option.second, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
                                        { selected = option.first; sourceMenu = false }, selected = selected == option.first)
                                }
                            }
                        }
                    }
                    LiquidIconButton({ refresh++ }, Modifier.size(40.dp), enabled = !loading && !blocked) {
                        Icon(Icons.Rounded.Refresh, app.t("刷新", "Refresh"), Modifier.size(18.dp))
                    }
                }
            }
            for (source in visible) {
                val catalog = catalogs[source.key]
                val error = errors[source.key] ?: catalog?.warning
                if (error != null) item {
                    Panel {
                        Text(source.key, style = MaterialTheme.typography.titleSmall)
                        Text(error, color = MaterialTheme.colorScheme.error)
                        if (catalog != null) PluginNote(app.t("正在显示缓存  ", "Showing cached results  ") + DateFormat.getDateTimeInstance().format(Date(catalog.fetched)))
                        MarketTextButton({ refresh++ }, enabled = !loading && !blocked) { Text(app.t("重试", "Retry")) }
                    }
                }
            }
            if (!loading && entries.isEmpty()) item { Panel {
                Text(if (query.isEmpty()) app.t("暂时没有可用插件", "No plugins available") else app.t("没有匹配的插件", "No matching plugins"))
                MarketTextButton({ if (query.isEmpty()) manage = true else query = "" }, enabled = !blocked) {
                    Text(if (query.isEmpty()) app.t("管理插件源", "Manage sources") else app.t("清空搜索", "Clear search"))
                }
            } }
            items(entries, key = { (cat, module) -> cat.source.key + ":" + module.id }) { (catalog, module) ->
                val key = catalog.source.key + ":" + module.id
                MarketEntry(app, catalog, module, downloading == key, !blocked && !store.loading) {
                    if (!blocked) {
                        progress = 0 to -1
                        downloading = key
                        download = scope.launch {
                            try {
                                candidate = store.download(catalog.source, module) { received, total -> progress = received to total }
                            } catch (e: CancellationException) { throw e }
                            catch (e: Exception) { failure = e.message ?: e.javaClass.simpleName }
                            finally { downloading = "" }
                        }
                    }
                }
            }
        }
    }
    failure?.let { error -> PluginDialog(app, app.t("下载失败", "Download failed"), { failure = null }) { Text(error) } }
    candidate?.let { pkg -> PluginInstallDialog(app, pkg, { candidate = null }) { force ->
        candidate = null
        installing = true
        app.runJob {
            try { store.install(pkg, force); app.toast(if (force) app.t("已强行安装，系统不兼容，无法启用", "Installed. Unsupported OS, activation blocked.") else app.t("安装完成，请在插件页启用", "Installed. Enable it in Plugins.")); if (app.route == "market") app.back() }
            finally { installing = false }
        }
    } }
}
