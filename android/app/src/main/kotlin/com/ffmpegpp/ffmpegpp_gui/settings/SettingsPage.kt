package com.ffmpegpp.ffmpegpp_gui

import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ReceiptLong
import androidx.compose.material.icons.automirrored.rounded.ViewSidebar
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.drawPlainBackdrop
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

@Composable
fun SettingsPage(app: MobileApp) {
    var selected by rememberSaveable { mutableStateOf("") }
    var search by rememberSaveable { mutableStateOf("") }
    var searching by rememberSaveable { mutableStateOf(false) }
    val page = settingDestinations.find { it.id == selected }
    val focus = LocalFocusManager.current
    val searchFocus = remember { FocusRequester() }
    val list = rememberLazyListState()
    val results = rememberLazyListState()
    val query = remember(search) { SettingsQuery(search) }
    val catalog = remember(app.zh) { settingDestinations.map { it.searchItem(app.zh) } }
    // The first hit of each section is its strongest. Keep the rest of that section beside it.
    val matches = remember(query, catalog) {
        filterSettingItems(query, catalog).groupBy { it.section }.values.flatten()
    }
    fun closeSearch() {
        focus.clearFocus()
        searching = false
        search = ""
    }
    fun back() {
        focus.clearFocus()
        if (selected.isNotBlank()) selected = "" else closeSearch()
    }
    fun open(id: String) {
        focus.clearFocus()
        when (id) {
            "ai", "logs", "crash" -> app.go(id)
            "shortcuts" -> app.go("keys")
            else -> selected = id
        }
    }
    BackHandler(enabled = page != null || searching || search.isNotEmpty(), onBack = ::back)
    val glass = LocalStyle.current == Appearance.Glass
    val margin = 10.dp
    SettingsViewport(header = {
        if (page != null) PageHeader(app.t(page.zh, page.en), onBack = ::back)
        else SearchablePageHeader(app.t("设置", "Settings"), subtitle = null,
            label = app.t("搜索设置", "Search settings"), query = search, update = { value ->
                search = value.take(128)
                results.requestScrollToItem(0)
            }, searching = searching, open = { searching = true }, close = ::closeSearch, focus = searchFocus,
            fieldWidth = 760.dp, fieldInset = margin,
        ) {}
    }) { headerInset ->
        if (page != null) {
            key(page.id) {
                if (page.id == "about") {
                    AboutContent(app, Modifier.fillMaxSize(), headerInset)
                } else {
                    LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxSize().testTag("settings-detail-content"),
                        contentPadding = workspaceListPadding(horizontal = margin, top = headerInset + 3.dp, bottom = margin)) {
                        item(page.id) {
                            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) { SettingsDetail(app, page.id) }
                        }
                    }
                }
            }
        } else {
            val colors = MaterialTheme.colorScheme
            val groupPadding = PaddingValues(horizontal = 10.dp, vertical = 4.dp)
            LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxSize().testTag("settings-list"),
                state = if (query.empty) list else results,
                contentPadding = workspaceListPadding(horizontal = margin, top = headerInset + 3.dp, bottom = margin),
                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (query.empty) {
                    items(SettingsGroup.entries, key = { it.name }) { group ->
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(app.t(group.zh, group.en), Modifier.padding(horizontal = 4.dp).semantics { heading() },
                                color = MaterialTheme.colorScheme.primary,
                                style = MaterialTheme.typography.titleSmall.copy(fontSize = 12.sp, lineHeight = 16.sp))
                            Panel(Modifier.testTag("settings-group-card"), contentPadding = groupPadding) {
                                Column {
                                    settingDestinations.filter { it.group == group }.forEachIndexed { index, entry ->
                                        if (index != 0) HorizontalDivider(
                                            modifier = Modifier.padding(start = if (glass) 34.dp else 28.dp),
                                            color = colors.outlineVariant.copy(alpha = if (glass) .65f else .48f),
                                        )
                                        DestinationRow(app, entry, query, null) { open(entry.id) }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    item("count") {
                        Text(if (matches.isEmpty()) app.t("没有匹配的设置，试试“通知”或“壁纸”。", "No settings found. Try notifications or wallpaper.")
                            else matches.size.toString() + app.t(" 个结果", " results"),
                            Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.bodyMedium)
                    }
                    items(matches, key = { it.id }) { match ->
                        val entry = settingDestinations.first { it.id == match.id }
                        Panel(contentPadding = groupPadding) { DestinationRow(app, entry, query, match) { open(match.id) } }
                    }
                    if (matches.isEmpty()) item {
                        TextButton(onClick = { search = "" }) { Text(app.t("清除搜索", "Clear search")) }
                    }
                }
            }
        }
    }
}

/** Keep the scroll viewport behind the floating glass controls. Padding belongs
 * to the list's first item, so it scrolls away instead of clipping every card. */
@Composable
private fun SettingsViewport(
    header: @Composable () -> Unit,
    content: @Composable (headerInset: Dp) -> Unit,
) {
    if (LocalStyle.current != Appearance.Glass) {
        Column(Modifier.fillMaxSize().imePadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            header()
            Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.TopCenter) { content(0.dp) }
        }
        return
    }
    val density = LocalDensity.current
    var headerHeight by remember { mutableStateOf(48.dp) }
    val wallpaper = currentGlassSource()
    // Cards continue to sample wallpaper. Only this toolbar samples the composed
    // scrolling content, and its own lens is outside the recorded content layer.
    val contentBackdrop = if (wallpaper != null) rememberWorkspaceSource(wallpaper.capabilities) else null
    Box(Modifier.fillMaxSize().imePadding()) {
        Box(Modifier.matchParentSize().then(
            if (contentBackdrop != null && wallpaper != null) Modifier.layerBackdrop(contentBackdrop.layer)
                // Record the same wallpaper pixels behind transparent card gaps.
                // Sampling its existing layer preserves safe-area and image-crop coordinates.
                .drawPlainBackdrop(backdrop = wallpaper.layer, shape = { RectangleShape }, effects = {})
            else Modifier,
        ), contentAlignment = Alignment.TopCenter) { content(headerHeight) }
        CompositionLocalProvider(LocalGlassBackdrop provides contentBackdrop) {
            Column(Modifier.align(Alignment.TopCenter).fillMaxWidth().testTag("settings-floating-header")
                .onSizeChanged { headerHeight = with(density) { it.height.toDp() } }) { header() }
        }
    }
}

@Composable
private fun AboutContent(app: MobileApp, modifier: Modifier = Modifier, headerInset: Dp = 0.dp) {
    val list = rememberLazyListState()
    val density = LocalDensity.current
    var brandHeight by remember { mutableIntStateOf(with(density) { 124.dp.roundToPx() }) }
    val reducedMotion = LocalMotionDisabled.current
    val collapsed by remember(list, brandHeight) { derivedStateOf {
        list.firstVisibleItemIndex > 0 || list.firstVisibleItemScrollOffset >= brandHeight * .5f
    } }
    BoxWithConstraints(modifier.widthIn(max = 760.dp).fillMaxWidth()) {
        val padding = workspaceListPadding(horizontal = 12.dp, top = headerInset, bottom = 12.dp)
        val minimumCardsHeight = (maxHeight - padding.calculateBottomPadding()).coerceAtLeast(0.dp)
        LazyColumn(Modifier.fillMaxSize().testTag("about-cards"), state = list,
            contentPadding = padding,
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            // This scrollable space lets cards rise continuously as the fixed brand fades.
            item("brand-space") { Spacer(Modifier.height(with(density) { brandHeight.toDp() })) }
            item("about-actions") {
                Column(Modifier.heightIn(min = minimumCardsHeight), verticalArrangement = Arrangement.spacedBy(8.dp)) { AboutSettings(app) }
            }
        }
        Box(Modifier.align(Alignment.TopCenter).padding(top = headerInset)) {
            AboutBrand(app, Modifier.onSizeChanged { brandHeight = it.height }
                .graphicsLayer {
                    val progress = if (list.firstVisibleItemIndex > 0) 1f
                        else (list.firstVisibleItemScrollOffset.toFloat() / brandHeight.coerceAtLeast(1)).coerceIn(0f, 1f)
                    // Finish fading before the rising card reaches the brand text.
                    val fade = (progress * 2f).coerceAtMost(1f)
                    alpha = 1f - fade
                    scaleX = if (reducedMotion) 1f else 1f - .25f * fade
                    scaleY = scaleX
                }.then(if (collapsed) Modifier.clearAndSetSemantics { } else Modifier))
        }
    }
}

@Composable
private fun DestinationRow(app: MobileApp, entry: SettingDestination, query: SettingsQuery,
                           match: SettingSearchItem?, open: () -> Unit) {
    val icon = when (entry.id) {
        "language" -> Icons.Rounded.Translate
        "theme" -> Icons.Rounded.Palette
        "icon_packs" -> Icons.Rounded.Widgets
        "background" -> Icons.Rounded.Wallpaper
        "font" -> Icons.Rounded.TextFields
        "surfaceStyle" -> Icons.Rounded.Animation
        "navigationStyle" -> Icons.AutoMirrored.Rounded.ViewSidebar
        "nodeEditorStyle" -> Icons.Rounded.AccountTree
        "output" -> Icons.Rounded.FolderOpen
        "tasks" -> Icons.Rounded.Notifications
        "logs" -> Icons.AutoMirrored.Rounded.ReceiptLong
        "crash" -> Icons.Rounded.Warning
        "shortcuts" -> Icons.Rounded.Keyboard
        "ai" -> Icons.Rounded.AutoAwesome
        "updateSource" -> Icons.Rounded.SystemUpdate
        "predictiveBack" -> Icons.Rounded.Swipe
        "display" -> Icons.Rounded.DisplaySettings
        "preload" -> Icons.Rounded.ShutterSpeed
        "debug" -> Icons.Rounded.BugReport
        "nodeUsage" -> Icons.Rounded.BarChart
        "cache" -> Icons.Rounded.CleaningServices
        "experimental" -> Icons.Rounded.Science
        else -> Icons.Rounded.Info
    }
    val colors = MaterialTheme.colorScheme
    val mark = SpanStyle(background = colors.primaryContainer, color = colors.onPrimaryContainer, fontWeight = FontWeight.Bold)
    fun highlight(text: String): AnnotatedString = buildAnnotatedString {
        append(text)
        if (match != null) for (range in query.highlights(text)) addStyle(mark, range.first, range.last + 1)
    }
    val glass = LocalStyle.current == Appearance.Glass
    val titleStyle = MaterialTheme.typography.bodyLarge.copy(fontSize = 15.sp, lineHeight = 20.sp)
    val summaryStyle = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 16.sp)
    Row(Modifier.fillMaxWidth().heightIn(min = 44.dp).settingAction(open).padding(vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        if (glass) {
            Box(Modifier.size(24.dp).background(colors.primary.copy(alpha = .10f), MaterialTheme.shapes.small),
                contentAlignment = Alignment.Center) {
                Icon(icon, null, Modifier.size(18.dp), tint = colors.primary)
            }
        } else Icon(icon, null, Modifier.size(18.dp), tint = colors.primary)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            if (match != null) Text(highlight(app.t(entry.group.zh, entry.group.en)),
                style = summaryStyle, color = colors.primary,
                maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
            Text(highlight(app.t(entry.zh, entry.en)), style = titleStyle,
                maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
            val hint = match?.summary ?: when (entry.id) {
                "about" -> BuildConfig.VERSION_NAME
                "language" -> when (app.settings.optString("language", "zh")) {
                    "zh" -> "简体中文"
                    "en" -> "English"
                    "system", "auto" -> app.t("跟随系统", "Follow system")
                    else -> app.settings.optString("language").substringAfter(':')
                }
                else -> app.t(entry.summaryZh, entry.summaryEn)
            }
            Text(highlight(hint), color = colors.onSurfaceVariant, style = summaryStyle,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (match != null) {
                val evidence = query.evidence(match)
                if (evidence.isNotEmpty()) Text(highlight(evidence.joinToString(" · ")),
                    style = summaryStyle, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        Icon(Icons.Rounded.ChevronRight, null, Modifier.size(18.dp), tint = colors.onSurfaceVariant)
    }
}

@Composable
private fun SettingsDetail(app: MobileApp, id: String) {
    when (id) {
        "language" -> Panel {
            ChoiceSetting(app, "language", app.t("界面语言", "Interface language"), "zh", listOf(
                "system" to app.t("跟随系统", "Follow system"), "zh" to "简体中文", "en" to "English"))
        }
        "theme" -> ThemeSettings(app)
        "icon_packs" -> Panel {
            PluginAccess(app)
            PluginAppearanceRows(app)
        }
        "background" -> WallpaperSettings(app)
        "font" -> TypefaceSettings(app)
        "surfaceStyle" -> Panel {
            SwitchSetting(app, "disableAnimations", app.t("关闭所有动画效果", "Disable animations"),
                hint = app.t("减少导航和页面转场动效，保留外观设置。", "Reduce navigation and transition effects while keeping appearance settings."))
        }
        "navigationStyle" -> NavigationSettings(app)
        "nodeEditorStyle" -> EditorSettings(app)
        "output" -> {
            SettingDirectory(app, "defaultOutputDir", app.t("默认输出目录", "Default output folder"), File(app.context.filesDir, "outputs").path)
            SettingDirectory(app, "intermediateDir", app.t("中间文件目录", "Intermediate files"), app.context.cacheDir.path)
        }
        "tasks" -> {
            Panel {
                val numbers = (1..8).map { it to it.toString() }
                ChoiceSetting(app, "maxConcurrentTasks", app.t("同时启用任务数", "Concurrent tasks"), 1,
                    numbers + (0 to app.t("自动（最多 2 个）", "Auto (up to 2)")),
                    app.t("并发越高，内存与耗电量可能越大。", "Higher concurrency can use more memory and battery."))
                ChoiceSetting(app, "probeThreads", app.t("解析线程数", "Probe threads"), 1, numbers,
                    app.t("批量导入时同时解析的文件数。", "Number of files examined at once during import."))
            }
            NotificationSettings(app)
        }
        "updateSource" -> UpdateSettings(app)
        "predictiveBack" -> Panel {
            SwitchSetting(app, "predictiveBack", app.t("预测式返回", "Predictive back"), true,
                app.t("在支持的系统上跟随手势预览返回，关闭动画后不显示预览。",
                    "Preview back gestures on supported systems. Disabled when animations are off."))
        }
        "display" -> Panel {
            SwitchSetting(app, "highRefreshRate", app.t("高刷新率", "High refresh rate"), true,
                app.t("请求当前分辨率支持的最高刷新率。关闭后由系统决定。",
                    "Request the highest rate at the current resolution. Turn off to let Android decide."))
            val view = LocalView.current
            val rate = remember(view) {
                runCatching {
                    val display = view.display ?: return@runCatching null
                    val mode = display.mode
                    display.supportedModes.filter {
                        it.physicalWidth == mode.physicalWidth && it.physicalHeight == mode.physicalHeight
                    }.maxOfOrNull { it.refreshRate }
                }.getOrNull()
            }
            SettingRow(app.t("当前分辨率最高刷新率", "Maximum refresh rate at this resolution"),
                refreshRateLabel(rate) ?: app.t("无法读取屏幕刷新率", "Refresh rate unavailable"))
        }
        "preload" -> Panel {
            SwitchSetting(app, "noPreload", app.t("关闭预加载", "Disable preloading"),
                hint = app.t("下次启动时按需加载模块，可减少启动开销。", "Load modules on demand next launch to reduce startup work."))
        }
        "debug" -> {
            Panel {
                SwitchSetting(app, "debugMode", app.t("调试模式", "Debug mode"))
                var confirmVerbose by rememberSaveable { mutableStateOf(false) }
                ToggleRow(app.t("非常详细的日志", "Very verbose logs"), app.settings.optBoolean("veryVerboseLogs"),
                    app.t("记录操作和后端调用，分享日志前请检查隐私信息。", "Trace operations and backend calls. Review logs before sharing.")) {
                    if (it) confirmVerbose = true else app.put("veryVerboseLogs", false)
                }
                if (confirmVerbose) ConfirmDialog(app.t("开启非常详细的日志？", "Enable very verbose logs?"),
                    app.t("记录底层操作会增加资源开销和日志体积。建议仅在调试时开启。",
                        "Tracing low-level operations increases resource usage and log size. Enable only while debugging."),
                    { confirmVerbose = false }) {
                    app.put("veryVerboseLogs", true)
                    confirmVerbose = false
                }
                SwitchSetting(app, "saveLogs", app.t("保存日志到文件", "Save logs to disk"))
                SettingRow(app.t("查看日志", "Open logs"), onClick = { app.go("logs") })
                SettingRow(app.t("崩溃报告", "Crash report"), onClick = { app.go("crash") })
            }
            if (app.settings.optBoolean("saveLogs")) {
                SettingDirectory(app, "logSavePath", app.t("日志保存目录", "Log folder"), File(app.context.filesDir, "logs").path)
            }
        }
        "nodeUsage" -> NodeUsageSettings(app)
        "cache" -> StorageCleanup(app)
        "experimental" -> Panel { PluginAccess(app) }
        "about" -> AboutSettings(app)
    }
}

@Composable
private fun PluginAccess(app: MobileApp) {
    SwitchSetting(app, "pluginsEnabled", app.t("启用插件", "Enable plugins"),
        hint = app.t("启用后从独立插件页面管理扩展。关闭后隐藏插件入口，已安装插件会保留。",
            "Manage extensions from the Plugins page. Disabling hides the entry and keeps installed plugins."))
}

@Composable
private fun NodeUsageSettings(app: MobileApp) {
    val counts = app.settings.optJSONObject("nodeUsageCount")
    val records = remember(counts) {
        counts?.keys()?.asSequence()?.map { it to counts.optLong(it) }?.filter { it.second > 0 }
            ?.sortedByDescending { it.second }?.toList().orEmpty()
    }
    val names = remember(app.zh) { nodeCatalog().associate { it.type to app.t(it.zh, it.en) } }
    var confirm by rememberSaveable { mutableStateOf(false) }
    Panel {
        Text(app.t("用于节点选择器的常用排序。清除后保留收藏和最近使用。",
            "Used to rank frequently added nodes. Reset keeps favorites and recent nodes."))
        if (records.isEmpty()) Text(app.t("暂无使用记录", "No usage recorded"))
        else {
            TextButton(onClick = { confirm = true }) { Text(app.t("清除节点使用频次", "Reset usage counts")) }
            records.forEach { (type, count) -> SettingRow(names[type] ?: type) { Text(count.toString()) } }
        }
    }
    if (confirm) ConfirmDialog(app.t("清除节点使用频次", "Reset usage counts"),
        app.t("此操作无法撤销。", "This cannot be undone."), { confirm = false }) {
        app.put("nodeUsageCount", JSONObject())
        confirm = false
    }
}

@Composable
private fun UpdateSettings(app: MobileApp) {
    Panel {
        ChoiceSetting(app, "updateSource", app.t("更新源", "Update source"), "automatic", listOf(
            "automatic" to app.t("自动", "Automatic"), "github" to "GitHub", "lanzou" to app.t("蓝奏云", "Lanzou")),
            app.t("自动模式优先使用蓝奏云，失败时切换到 GitHub。", "Automatic tries GitHub first, then Lanzou if unavailable."))
        SwitchSetting(app, "receiveBetaUpdates", app.t("接收测试版更新", "Include prereleases"),
            hint = app.t("包含功能尚在测试中的版本。", "Include versions still being tested."))
        SwitchSetting(app, "autoCheckUpdate", app.t("启动时检查更新", "Check for updates on startup"), true)
        LiquidPrimaryButton(onClick = { checkUpdates(app, false) }) { Text(app.t("检查更新", "Check for updates")) }
    }
}

@Composable
private fun AboutBrand(app: MobileApp, modifier: Modifier = Modifier) {
    val icon by produceState<ImageBitmap?>(null, app) {
        value = withContext(Dispatchers.IO) { runCatching {
            app.context.assets.open("about/app-icon.png").use { BitmapFactory.decodeStream(it)?.asImageBitmap() }
        }.getOrNull() }
    }
    Column(modifier.widthIn(max = 760.dp).fillMaxWidth().testTag("about-brand").padding(horizontal = 12.dp, vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.size(56.dp), contentAlignment = Alignment.Center) {
            icon?.let { Image(it, null, Modifier.fillMaxSize().clip(MaterialTheme.shapes.medium)) }
        }
        Text("FFmpeg++", style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.primary,
            maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
        Text(BuildConfig.VERSION_NAME + " (" + BuildConfig.VERSION_CODE + ")",
            style = MaterialTheme.typography.bodySmall, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun AboutSettings(app: MobileApp) {
    var sponsor by rememberSaveable { mutableStateOf(false) }
    Panel {
        SettingRow(app.t("检查更新", "Check for updates"), onClick = { checkUpdates(app, false) }) {
            Icon(Icons.Rounded.SystemUpdate, null)
        }
        SettingRow(app.t("发布页", "Releases"), "GitHub", { app.openUrl("$REPOSITORY_WEB/releases") })
    }
    Panel {
        SettingRow("GitHub", "lvbaoshigao/FFmpeg_plus_plus", { app.openUrl(REPOSITORY_WEB) })
        SettingRow(app.t("作者博客", "Author's blog"), "blog-clstone.netlify.app", { app.openUrl("https://blog-clstone.netlify.app/") })
        SettingRow(app.t("赞助项目", "Sponsor the project"), onClick = { sponsor = true })
        SettingRow(app.t("鸣谢与开源许可", "Credits and licenses"), onClick = { app.go("credits") })
        SettingRow(app.t("广告", "Ads"), onClick = { app.go("ads") })
    }
    if (sponsor) SponsorDialog(app) { sponsor = false }
}
