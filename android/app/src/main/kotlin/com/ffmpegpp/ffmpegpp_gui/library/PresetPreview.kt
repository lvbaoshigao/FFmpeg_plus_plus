package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject

@Composable
internal fun PresetPreview(app: MobileApp, entry: LibraryPreset) {
    val pipe = remember(entry) { app.library.pipeline() }
    val nodes = remember(entry) { (if (entry.quick) entry.data else entry.graph).presetObjects("nodes") }
    val legacy = remember(entry) { if (entry.quick) entry.data.presetObjects("items") else emptyList() }
    var expanded by remember(entry) { mutableStateOf(false) }
    Text(entry.summary(app), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
    if (entry.description.isNotBlank()) Text(entry.description)
    if (entry.protectedGraph) Text(app.t("此配置含只读扩展，无法编辑、转换或导出。", "Read-only extensions prevent editing, conversion and export."))
    else if (!entry.editable) Text(app.t("保留原件并转换为 V3 副本后即可编辑或应用。",
        "Convert to a V3 copy to edit or apply. You can keep the original."))
    if (!entry.quick) {
        val edges = entry.graph.optJSONArray("connections")?.length() ?: 0
        val blocks = entry.graph.optJSONArray("logicBlocks")?.length() ?: 0
        Text(edges.toString() + app.t(" 条连接 · ", " connections · ") + blocks + app.t(" 个逻辑块", " logic blocks"))
    }
    for ((index, node) in nodes.take(40).withIndex()) {
        val label = pipe.spec(node)?.let { app.t(it.zh, it.en) } ?: node.editorType
        val name = node.editorParams.presetText("node_name").ifBlank { label }
        var detail by remember(node) { mutableStateOf(false) }
        SettingRow((index + 1).toString() + ". " + name, if (name == label) null else label, { detail = !detail }) {
            Text(if (detail) app.t("收起", "Hide") else app.t("参数", "Params"), color = MaterialTheme.colorScheme.primary)
        }
        if (detail) SelectionContainer { Text(node.editorParams.toString(2), style = MaterialTheme.typography.bodySmall) }
    }
    if (nodes.size > 40) Text(app.t("其余节点见 JSON 明细。", "See JSON details for more steps."))
    if (legacy.isNotEmpty()) {
        Text(app.t("旧版快捷项", "Legacy items"), style = MaterialTheme.typography.titleSmall)
        legacy.take(40).forEach { item ->
            Text(item.presetText("key") + if (!item.optBoolean("enabled", true)) app.t("（已停用）", " (disabled)") else "")
        }
        if (!entry.data.has("nodes")) {
            val notes = remember(entry) { legacyQuickDraft(entry).notes }
            notes.forEach { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }
    val missingPlugins = nodes.filter { it.editorType == "plugin" && pipe.spec(it) == null }.map { it.editorKey }.distinct()
    if (missingPlugins.isNotEmpty()) Text(app.t("未启用的插件：", "Unavailable plugins: ") + missingPlugins.joinToString(),
        color = MaterialTheme.colorScheme.error)
    TextButton({ expanded = !expanded }) { Text(if (expanded) app.t("收起明细", "Hide details") else app.t("查看 JSON 明细", "Show JSON details")) }
    if (expanded) {
        val raw = remember(entry) { entry.data.toString(2) }
        var page by remember { mutableIntStateOf(0) }
        val pageSize = 8192
        val pages = (raw.length + pageSize - 1) / pageSize
        if (pages > 1) Row(verticalAlignment = Alignment.CenterVertically) {
            TextButton({ page-- }, enabled = page > 0) { Text(app.t("上一页", "Back")) }
            Text((page + 1).toString() + " / " + pages)
            TextButton({ page++ }, enabled = page < pages - 1) { Text(app.t("下一页", "Next")) }
        }
        SelectionContainer { Text(raw.substring(page * pageSize, minOf(raw.length, (page + 1) * pageSize)),
            style = MaterialTheme.typography.bodySmall) }
    }
}

@Composable
internal fun PresetPreviewDialog(app: MobileApp, entry: LibraryPreset, close: () -> Unit, edit: () -> Unit) {
    AlertDialog(onDismissRequest = close, containerColor = glassDialogContainerColor(), title = { Text(entry.name, maxLines = 2, overflow = TextOverflow.Ellipsis) },
        text = { Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            PresetPreview(app, entry)
        } }, confirmButton = { if (!entry.protectedGraph) TextButton(edit) { Text(if (entry.editable) app.t("编辑", "Edit") else app.t("转换", "Convert")) } },
        dismissButton = { TextButton(close) { Text(app.t("关闭", "Close")) } })
}

@Composable
internal fun ApplyPresetDialog(app: MobileApp, entry: LibraryPreset, close: () -> Unit) {
    val library = app.library
    val media = app.media.toList()
    val kinds = media.map { it.kind }.distinct()
    var chosen by remember(entry) { mutableStateOf(app.selected.toSet().ifEmpty { setOf(app.activeId) }) }
    var graphs by remember(entry) { mutableStateOf<Map<String, Result<JSONObject>>>(emptyMap()) }
    var openEditor by remember { mutableStateOf(false) }
    var queue by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(entry, kinds) {
        val pipe = library.pipeline()
        graphs = withContext(Dispatchers.Default) { kinds.associateWith { runCatching { pipe.prepare(entry, it) } } }
    }
    val compatible = media.filter { graphs[it.kind]?.isSuccess == true }.mapTo(hashSetOf()) { it.id }
    val selected = media.filter { it.id in chosen && it.id in compatible }
    AlertDialog(onDismissRequest = close, containerColor = glassDialogContainerColor(), title = { Text(app.t("应用到文件", "Apply to files")) }, text = {
        LazyColumn(Modifier.heightIn(max = 520.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            item {
                Text(entry.name, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleMedium)
                if (media.isEmpty()) Text(app.t("请先在项目中添加媒体。", "Add media to your project first."))
                else if (graphs.isEmpty()) AppLinearProgressIndicator(Modifier.fillMaxWidth())
                else {
                    Text(app.t("将替换所选文件的处理流程。", "This replaces the workflows of the selected files."))
                    if (compatible.isNotEmpty()) {
                        TextButton({ chosen = if (selected.size == compatible.size) emptySet() else compatible }) {
                            Text(if (selected.size == compatible.size) app.t("取消全选", "Clear selection") else app.t("全选兼容文件", "Select all compatible"))
                        }
                        ToggleRow(app.t("应用后加入队列", "Add to queue"), queue) { queue = it; if (it) openEditor = false }
                        if (selected.size == 1) ToggleRow(app.t("在节点编辑器打开", "Open in node editor"), openEditor) {
                            openEditor = it; if (it) queue = false
                        }
                    }
                    for ((kind, graph) in graphs) graph.exceptionOrNull()?.let {
                        Text(app.presetKind(kind) + " · " + it.message, color = MaterialTheme.colorScheme.error)
                    }
                }
                error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
            items(media, key = { it.id }) { item ->
                val enabled = item.id in compatible
                val checked = enabled && item.id in chosen
                Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).toggleable(checked, enabled, Role.Checkbox) {
                    chosen = if (it) chosen + item.id else chosen - item.id
                }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Checkbox(checked, null, enabled = enabled)
                    Column(Modifier.weight(1f)) {
                        Text(item.name, maxLines = 3, overflow = TextOverflow.Ellipsis)
                        Text(app.presetKind(item.kind), style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
        }
    }, confirmButton = {
        Button(enabled = selected.isNotEmpty() || media.isEmpty(), onClick = {
            if (media.isEmpty()) { close(); app.go("project") }
            else runCatching {
                val targetIds = selected.mapTo(hashSetOf()) { it.id }
                val targets = app.media.filter { it.id in targetIds }
                require(targets.size == selected.size) { app.t("文件已移除", "Some files were removed") }
                val groups = targets.groupBy { it.kind }
                // Validate every kind first, so an incompatible target cannot cause a partial update.
                val pipe = library.pipeline()
                val prepared = groups.keys.associateWith { pipe.prepare(entry, it) }
                val applied = targets.map { item ->
                    val graph = prepared.getValue(item.kind)
                    item.copy(graph = if (groups.getValue(item.kind).size == 1) graph else graph.freshPresetGraph())
                }
                for (item in applied) app.applyGraph(item.graph, listOf(item.id))
                app.projectTarget(applied)
                if (queue) app.queue.enqueue(applied)
                close()
                app.toast(app.t("已应用：", "Applied: ") + entry.name)
                if (openEditor && targets.size == 1) app.go("editor")
            }.onFailure { error = it.message ?: it.javaClass.simpleName }
        }) { Text(if (media.isEmpty()) app.t("前往项目", "Go to project") else app.t("应用", "Apply") + " (" + selected.size + ")") }
    }, dismissButton = { TextButton(close) { Text(app.t("取消", "Cancel")) } })
}
