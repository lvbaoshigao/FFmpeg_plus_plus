package com.ffmpegpp.ffmpegpp_gui

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.time.ZoneId

internal fun copyDiagnosticText(app: MobileApp, text: String, confirmation: String) {
    // The platform clipboard is a Binder transaction. Leave headroom for metadata.
    if (text.length > 400_000) {
        app.toast(app.t("内容过长，请导出完整文件", "Too long for the clipboard. Export the file instead."))
        return
    }
    try {
        val clipboard = checkNotNull(app.context.getSystemService(ClipboardManager::class.java))
        clipboard.setPrimaryClip(ClipData.newPlainText("FFmpeg++", text))
        app.toast(confirmation)
    } catch (_: Exception) {
        app.toast(app.t("无法复制，请尝试导出文件", "Copy failed. Try exporting the file."))
    }
}

private fun copyLogs(app: MobileApp, entries: List<DiagnosticEntry>) {
    app.runJob {
        val text = withContext(Dispatchers.Default) {
            if (entries.sumOf { it.log.message.length } > 400_000) null else diagnosticText(entries)
        }
        if (text == null) app.toast(app.t("日志过长，请导出完整文件", "Logs are too long to copy. Export them instead."))
        else copyDiagnosticText(app, text, app.t("已复制 ${entries.size} 条原始日志", "Copied ${entries.size} original entries"))
    }
}

private suspend fun logFile(app: MobileApp, entries: List<DiagnosticEntry>): File = withContext(Dispatchers.IO) {
    val dir = File(app.context.cacheDir, "log-exports").apply { mkdirs() }
    val expiry = System.currentTimeMillis() - 86_400_000L
    dir.listFiles()?.filter { it.name.startsWith("ffmpegpp-") && it.lastModified() < expiry }?.forEach { it.delete() }
    val file = File.createTempFile("ffmpegpp-", ".txt", dir)
    val zone = ZoneId.systemDefault()
    file.bufferedWriter().use { writer ->
        entries.forEach { writer.appendLine(formatAppLog(it.log, zone)) }
    }
    file
}

/** Freeze the export before opening DocumentsUI. Live appends must not change a pending export. */
@Composable
private fun rememberLogExport(app: MobileApp): (List<DiagnosticEntry>) -> Unit {
    val scope = rememberCoroutineScope()
    var preparing by remember { mutableStateOf(false) }
    var pending by rememberSaveable { mutableStateOf<String?>(null) }
    val create = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        val name = pending
        pending = null
        if (name != null) app.runJob {
            val file = File(File(app.context.cacheDir, "log-exports"), name)
            try {
                if (uri != null) {
                    app.exportFile(file, uri)
                    app.toast(app.t("日志已导出", "Logs exported"))
                } else app.toast(app.t("已取消导出", "Export cancelled"))
            } finally {
                withContext(Dispatchers.IO) { file.delete() }
            }
        }
    }
    return { entries ->
        if (preparing || pending != null) {
            app.toast(app.t("正在准备导出", "Preparing the export"))
        } else {
            preparing = true
            scope.launch {
                try {
                    val file = logFile(app, entries)
                    pending = file.name
                    try { create.launch("ffmpegpp-logs.txt") } catch (e: Exception) {
                        pending = null
                        withContext(Dispatchers.IO) { file.delete() }
                        throw e
                    }
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (e: Exception) {
                    app.toast(app.t("无法导出日志，请检查存储空间或尝试分享。", "Could not export logs. Check storage or try sharing."))
                    app.log(e.message.orEmpty(), "error", "logs")
                } finally {
                    preparing = false
                }
            }
        }
    }
}

@Composable
fun LogsPage(app: MobileApp) {
    var query by rememberSaveable { mutableStateOf("") }
    var level by rememberSaveable { mutableStateOf("all") }
    var merge by rememberSaveable { mutableStateOf(true) }
    var searching by rememberSaveable { mutableStateOf(false) }
    var follow by rememberSaveable { mutableStateOf(true) }
    var selecting by remember { mutableStateOf(false) }
    var selection by remember { mutableStateOf(emptySet<Long>()) }
    var details by remember { mutableStateOf<DiagnosticGroup?>(null) }
    var menu by remember { mutableStateOf(false) }
    var clear by remember { mutableStateOf(false) }
    var monitoring by rememberSaveable { mutableStateOf(false) }
    val index = remember { DiagnosticIndex() }
    val source = app.logs.toList()
    val rows = remember(source) { index.snapshot(source) }
    val counts = remember(rows) { rows.groupingBy { diagnosticLevel(it.log.level) }.eachCount() }
    val filtered = remember(rows, query, level) { rows.filter { appLogMatches(it.log, query, level) } }
    val groups = remember(filtered, merge) { diagnosticGroups(filtered, merge).asReversed() }
    val selected = remember(filtered, selection) { filtered.filter { it.id in selection } }
    val target = if (selecting) selected else filtered
    val list = rememberLazyListState()
    val dragging by list.interactionSource.collectIsDraggedAsState()
    val focus = LocalFocusManager.current
    val export = rememberLogExport(app)
    val count = filtered.size
    val summary = when {
        selecting -> app.t("已选 ${selected.size} 条", "${selected.size} selected")
        groups.size != count -> app.t("${groups.size} 组 · $count 条", "${groups.size} groups · $count entries")
        else -> app.t("$count / ${source.size} 条", "$count / ${source.size} entries")
    }

    fun closeSelection() { selecting = false; selection = emptySet() }
    fun leave() {
        when {
            selecting -> closeSelection()
            searching -> { searching = false; query = "" }
            else -> app.back()
        }
    }
    BackHandler(selecting || searching, ::leave)
    LaunchedEffect(filtered, selection) {
        if (selected.size != selection.size) selection = selected.mapTo(mutableSetOf()) { it.id }
    }
    LaunchedEffect(dragging) {
        if (dragging) {
            follow = false
            focus.clearFocus()
        }
    }
    LaunchedEffect(follow, groups.firstOrNull()?.latest?.id, level, query) {
        if (follow && groups.isNotEmpty()) list.scrollToItem(0)
    }

    Column(Modifier.fillMaxSize().imePadding(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageHeader(app.t("日志", "Logs"), summary, ::leave) {
            LiquidIconButton(onClick = { searching = !searching; if (!searching) query = "" }) {
                Icon(if (searching) Icons.Default.Close else Icons.Default.Search,
                    if (searching) app.t("关闭搜索", "Close search") else app.t("搜索日志", "Search logs"))
            }
            LiquidIconButton(onClick = { follow = !follow }, enabled = filtered.isNotEmpty()) {
                Icon(if (follow) Icons.Default.Pause else Icons.Default.VerticalAlignBottom,
                    if (follow) app.t("暂停自动滚动", "Pause auto-scroll") else app.t("跳到最新并跟随", "Jump to latest and follow"))
            }
            Box {
                LiquidIconButton(onClick = { focus.clearFocus(); menu = true }) {
                    Icon(Icons.Default.MoreVert, app.t("日志操作", "Log actions"))
                }
                GlassDropdownMenu(menu, { menu = false }) {
                    @Composable fun action(label: String, enabled: Boolean = true, run: () -> Unit) {
                        DropdownMenuItem({ Text(label) }, { menu = false; run() }, enabled = enabled)
                    }
                    action(if (merge) app.t("显示逐条日志", "Show individual logs") else app.t("合并重复日志", "Merge repeated logs")) { merge = !merge }
                    action(if (selecting) app.t("退出选择模式", "Exit selection mode") else app.t("选择日志", "Select logs")) {
                        if (selecting) closeSelection() else { selecting = true; follow = false }
                    }
                    if (selecting) {
                        action(app.t("全选筛选结果", "Select all matches"), filtered.isNotEmpty()) {
                            selection = filtered.mapTo(mutableSetOf()) { it.id }
                        }
                        action(app.t("取消选择", "Clear selection"), selected.isNotEmpty()) { selection = emptySet() }
                    }
                    HorizontalDivider()
                    action(if (selecting) app.t("复制选中", "Copy selected") else app.t("复制当前结果", "Copy results"), target.isNotEmpty()) { copyLogs(app, target) }
                    action(if (selecting) app.t("导出选中", "Export selected") else app.t("导出当前结果", "Export results"), target.isNotEmpty()) { export(target) }
                    action(if (selecting) app.t("分享选中", "Share selected") else app.t("分享当前结果", "Share results"), target.isNotEmpty()) {
                        app.runJob { app.share(logFile(app, target)) }
                    }
                    HorizontalDivider()
                    action(app.t("系统监控", "System monitor")) { monitoring = true }
                    action(app.t("崩溃报告", "Crash report")) { app.go("crash") }
                    action(app.t("清空全部日志", "Clear all logs"), source.isNotEmpty()) { clear = true }
                }
            }
        }
        if (searching) {
            val requester = remember { FocusRequester() }
            AppTextField(query, { query = it },
                modifier = Modifier.widthIn(max = 1080.dp).fillMaxWidth().padding(horizontal = 16.dp).focusRequester(requester),
                singleLine = true, label = { Text(app.t("搜索消息、级别或来源", "Search messages, levels or sources")) },
                trailingIcon = { if (query.isNotEmpty()) LiquidIconButton(onClick = { query = "" }) { Icon(Icons.Default.Clear, app.t("清除搜索", "Clear search")) } },
            )
            LaunchedEffect(requester) { requester.requestFocus() }
        }
        Row(Modifier.widthIn(max = 1080.dp).fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            (diagnosticLevels + counts.keys + level).distinct().forEach { key ->
                val amount = if (key == "all") source.size else counts[key] ?: 0
                AppFilterChip(level == key, { level = key; selection = emptySet(); follow = true },
                    label = { Text("${logLevelLabel(app, key)}  $amount") })
            }
        }
        AppSurface(Modifier.widthIn(max = 1080.dp).weight(1f).fillMaxWidth().padding(start = 12.dp, end = 12.dp, bottom = 12.dp),
            shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.surfaceContainerLow) {
            LazyColumn(Modifier.fillMaxSize(), state = list, reverseLayout = true) {
                if (groups.isEmpty()) item {
                    Box(Modifier.fillParentMaxSize().padding(20.dp), contentAlignment = Alignment.Center) {
                        Text(when {
                            query.isNotBlank() -> app.t("没有匹配的日志，请调整搜索词。", "No matches. Try another search.")
                            level == "trace" && !app.settings.optBoolean("veryVerboseLogs") -> app.t("在设置中开启“非常详细的日志”以查看诊断信息。", "Enable Very verbose logs in Settings to see diagnostics.")
                            source.isNotEmpty() -> app.t("该分类下暂无日志。", "No logs in this category.")
                            else -> app.t("暂无日志，任务和应用活动会显示在这里。", "Task and app activity will appear here.")
                        }, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
                items(groups, key = { it.key }) { group ->
                    val marked = group.entries.count { it.id in selection }
                    LogRecord(app, group, selecting, marked,
                        onSelect = {
                            val ids = group.entries.map { it.id }
                            selection = if (marked == ids.size) selection - ids.toSet() else selection + ids
                        },
                        onDetails = { details = group }, onExpand = { follow = false },
                    )
                }
            }
        }
    }
    if (clear) ConfirmDialog(app.t("清空全部日志？", "Clear all logs?"),
        app.t("这将清空所有内存记录和今天的日志文件，包含筛选中隐藏的条目。", "This clears all in-memory records and today's log file, including hidden entries."),
        { clear = false }) {
        app.clearLogs(); closeSelection(); clear = false; follow = true
    }
    if (monitoring) Dialog(onDismissRequest = { monitoring = false }) {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            SystemMonitorPanel(app)
            LiquidActionButton(onClick = { monitoring = false }, modifier = Modifier.fillMaxWidth()) { Text(app.t("关闭", "Close")) }
        }
    }
    details?.let { group ->
        Dialog(onDismissRequest = { details = null }) {
            Panel {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(app.t("日志详情 · ${group.entries.size} 条", "Log details · ${group.entries.size}"),
                        Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                    LiquidIconButton({ copyLogs(app, group.entries) }) { Icon(Icons.Default.ContentCopy, app.t("复制原始日志", "Copy originals")) }
                    LiquidIconButton({ details = null }) { Icon(Icons.Default.Close, app.t("关闭详情", "Close details")) }
                }
                LazyColumn(Modifier.weight(1f, fill = false)) {
                    items(group.entries, key = { it.id }) { row ->
                        HorizontalDivider()
                        SelectionContainer {
                            Text(formatAppLog(row.log), Modifier.padding(vertical = 12.dp),
                                style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace))
                        }
                    }
                }
            }
        }
    }
}

private fun logLevelLabel(app: MobileApp, level: String) = when (diagnosticLevel(level)) {
    "all" -> app.t("全部", "All")
    "error" -> app.t("错误", "Error")
    "warn" -> app.t("警告", "Warning")
    "info" -> app.t("信息", "Info")
    "progress" -> app.t("进度", "Progress")
    "ffmpeg" -> "FFmpeg"
    "audit" -> app.t("审计", "Audit")
    "trace" -> app.t("探针", "Trace")
    "general" -> app.t("一般", "General")
    else -> level
}

@Composable
private fun LogRecord(app: MobileApp, group: DiagnosticGroup, selecting: Boolean, marked: Int,
                      onSelect: () -> Unit, onDetails: () -> Unit, onExpand: () -> Unit) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val log = group.latest.log
    val colors = MaterialTheme.colorScheme
    val label = logLevelLabel(app, log.level)
    val count = group.entries.size
    val levelColor = when (diagnosticLevel(log.level)) {
        "error" -> colors.error
        "warn", "ffmpeg", "audit" -> colors.tertiary
        "progress", "info" -> colors.primary
        else -> colors.onSurfaceVariant
    }
    val expandLabel = if (expanded) app.t("收起日志", "Collapse log") else app.t("展开日志", "Expand log")
    val selectLabel = if (marked == count) app.t("取消选择日志", "Deselect log") else app.t("选择日志", "Select log")
    val copyLabel = app.t("复制原始日志", "Copy original logs")
    fun toggle() { expanded = !expanded; if (expanded) onExpand() }
    Column(if (marked > 0) Modifier.background(colors.secondaryContainer) else Modifier) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f).heightIn(min = 48.dp).combinedClickable(
                onClick = { if (selecting) onSelect() else toggle() },
                onClickLabel = if (selecting) selectLabel else expandLabel,
                onLongClick = { copyLogs(app, group.entries) }, onLongClickLabel = copyLabel,
            ).padding(12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(buildString {
                    append(label)
                    if (count > 1) append("  ×$count")
                    append("  ").append(displayLogTime(log.time))
                    if (log.source.isNotBlank()) append("  ").append(log.source)
                }, color = levelColor, fontWeight = FontWeight.SemiBold,
                    style = MaterialTheme.typography.labelMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (!expanded) Text(log.message, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace))
                if (count > 1) Text(group.timeRange(app.zh), style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant)
            }
            if (selecting) TriStateCheckbox(when (marked) {
                0 -> ToggleableState.Off
                count -> ToggleableState.On
                else -> ToggleableState.Indeterminate
            }, onSelect, Modifier.semantics { contentDescription = selectLabel })
            LiquidIconButton(::toggle) { Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore, expandLabel) }
        }
        if (expanded) {
            SelectionContainer {
                Text(formatAppLog(log), Modifier.padding(horizontal = 12.dp).heightIn(max = 240.dp).verticalScroll(rememberScrollState()),
                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace))
            }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                LiquidIconButton({ copyLogs(app, group.entries) }) { Icon(Icons.Default.ContentCopy, copyLabel) }
                LiquidIconButton(onDetails) { Icon(Icons.AutoMirrored.Filled.OpenInNew, app.t("查看完整日志", "View full logs")) }
            }
        }
        HorizontalDivider()
    }
}
