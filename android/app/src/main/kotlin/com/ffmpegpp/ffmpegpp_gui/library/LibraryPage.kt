package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.json.JSONObject

private enum class LibraryAction { PREVIEW, CREATE, EDIT, EXPORT, DELETE, CONVERT, QUICK_COPY, APPLY }
private data class LibraryDialog(val action: LibraryAction, val entry: LibraryPreset? = null)

internal fun LibraryPreset.summary(app: MobileApp): String {
    val version = if (protectedGraph) app.t("只读扩展", "Read-only extensions") else when (format) {
        "quick" -> app.t("快捷", "Quick")
        "v2", "v3" -> format.uppercase()
        else -> app.t("旧版 · 只读", "Legacy · read-only")
    }
    return version + " · " + app.presetKind(kind) + " · " + count + app.t(" 个节点", " nodes")
}

@Composable
private fun PresetActions(
    app: MobileApp,
    entry: LibraryPreset,
    compact: Boolean,
    actionsOnLeft: Boolean,
    onEditOrPreview: () -> Unit,
    onApplyOrConvert: (() -> Unit)?,
) {
    val secondaryText = if (entry.editable) app.t("编辑", "Edit") else app.t("预览", "Preview")
    val primaryText = if (entry.editable) app.t("应用", "Apply") else app.t("转换", "Convert")
    if (compact) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            LiquidSecondaryButton(onEditOrPreview, Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text(secondaryText, maxLines = 1)
            }
            if (onApplyOrConvert != null) LiquidActionButton(
                onApplyOrConvert, Modifier.fillMaxWidth().heightIn(min = 48.dp),
            ) { Text(primaryText, maxLines = 1) }
        }
    } else {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp,
            if (actionsOnLeft) Alignment.Start else Alignment.End)) {
            LiquidSecondaryButton(onEditOrPreview, Modifier.heightIn(min = 48.dp)) {
                Text(secondaryText, maxLines = 1)
            }
            if (onApplyOrConvert != null) LiquidActionButton(
                onApplyOrConvert, Modifier.heightIn(min = 48.dp),
            ) { Text(primaryText, maxLines = 1) }
        }
    }
}

@Composable
fun LibraryPage(app: MobileApp) {
    val library = app.library
    val transfer = library.transfer
    val entries = library.snapshot.entries
    val tab = library.quickTab
    val search = library.search.trim()
    val visible = remember(entries, tab, search) { entries.filter { it.quick == tab &&
        (it.name.contains(search, true) || it.description.contains(search, true) || it.kind.contains(search, true)) } }
    var dialog by remember { mutableStateOf<LibraryDialog?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        uris.distinct().forEach(library::importConfig)
    }
    fun openPicker() {
        runCatching { picker.launch(arrayOf("*/*")) }.onFailure { library.error = app.t("无法打开文件选择器", "File picker unavailable") }
    }
    fun create() { dialog = LibraryDialog(LibraryAction.CREATE) }
    fun edit(entry: LibraryPreset) {
        when {
            !entry.editable -> dialog = LibraryDialog(LibraryAction.CONVERT, entry)
            entry.quick -> {
                library.quickEdit = QuickEdit(entry, entry)
                app.go("quick")
            }
            else -> library.openTemplate(entry)
        }
    }
    Column(Modifier.fillMaxSize()) {
        PageHeader(app.t("配置库", "Presets"), app.active?.let {
            if (app.selected.size > 1) app.t("已选择 ", "Selected: ") + app.selected.size else it.name
        }) {
            IconButton(onClick = ::openPicker, enabled = !transfer.busy) {
                Icon(Icons.Rounded.FileOpen, app.t("导入配置", "Import presets"))
            }
            IconButton(onClick = ::create, enabled = !library.loading) {
                Icon(Icons.Rounded.Add, app.t("新建配置", "New preset"))
            }
        }
        if (library.loading || transfer.busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item("controls") {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (quick in listOf(false, true)) {
                        val name = if (quick) app.t("快捷配置", "Quick") else app.t("节点配置", "Graphs")
                        FilterChip(tab == quick, { library.quickTab = quick }, {
                            Text(name + " (" + entries.count { it.quick == quick } + ")")
                        }, Modifier.weight(1f).heightIn(min = 48.dp))
                    }
                }
                if (entries.isNotEmpty() || search.isNotBlank()) OutlinedTextField(library.search, { library.search = it },
                    Modifier.fillMaxWidth(), singleLine = true, label = { Text(app.t("搜索名称或介绍", "Search presets")) },
                    leadingIcon = { Icon(Icons.Rounded.Search, null) }, trailingIcon = {
                        if (library.search.isNotEmpty()) IconButton({ library.search = "" }) {
                            Icon(Icons.Rounded.Clear, app.t("清除搜索", "Clear search"))
                        }
                    })
            }
            val snapshot = library.snapshot
            if (snapshot.failure != null || snapshot.damaged > 0) item("warning") {
                Panel {
                    Text(snapshot.failure ?: (app.t("已保留无法读取的配置数：", "Unreadable entries preserved: ") + snapshot.damaged),
                        color = MaterialTheme.colorScheme.error)
                    TextButton(onClick = library::reload) { Text(app.t("重新加载", "Reload")) }
                }
            }
            library.recovery?.let { entry -> item("recovery") {
                Panel {
                    Text(app.t("未保存的编辑：", "Unsaved edits: ") + entry.name)
                    TextButton({ app.runJob { library.store(entry); library.recovery = null } }) {
                        Text(app.t("恢复为副本", "Recover as copy"))
                    }
                }
            } }
            if (visible.isEmpty() && !library.loading) item("empty") {
                Panel {
                    Text(when {
                        search.isNotBlank() -> app.t("未找到匹配的配置", "No matching presets")
                        tab -> app.t("把常用操作保存为串行流程。", "Save a sequence of frequently used steps.")
                        else -> app.t("创建节点图，或导入 FPPX、JSON 配置。", "Build a graph or import an FPPX or JSON file.")
                    }, style = MaterialTheme.typography.titleMedium)
                    if (search.isBlank()) {
                        LiquidActionButton(::create, Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                            Text(if (tab) app.t("新建快捷配置", "New quick preset") else app.t("新建节点配置", "New graph"))
                        }
                        LiquidOutlinedButton(::openPicker, Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                            Text(app.t("导入配置", "Import presets"))
                        }
                    } else TextButton({ library.search = "" }) { Text(app.t("清除搜索", "Clear search")) }
                }
            }
            items(visible, key = { "entry:" + it.quick + it.id }) { entry ->
                var menu by remember { mutableStateOf(false) }
                fun show(action: LibraryAction) { menu = false; dialog = LibraryDialog(action, entry) }
                Panel {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f).clickable { show(LibraryAction.PREVIEW) }.heightIn(min = 52.dp)) {
                            Text(entry.name.ifBlank { app.t("未命名配置", "Untitled preset") }, style = MaterialTheme.typography.titleMedium,
                                maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(entry.summary(app), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.primary)
                        }
                        Box {
                            IconButton({ menu = true }) { Icon(Icons.Rounded.MoreVert, app.t("更多操作", "More actions")) }
                            GlassDropdownMenu(menu, { menu = false }) {
                                DropdownMenuItem({ Text(app.t("预览", "Preview")) }, { show(LibraryAction.PREVIEW) })
                                if (entry.editable) DropdownMenuItem({ Text(app.t("名称与介绍", "Name and description")) }, { show(LibraryAction.EDIT) })
                                DropdownMenuItem({ Text(app.t("创建副本", "Duplicate")) }, {
                                    menu = false
                                    app.runJob {
                                        val copy = library.store(entry.changed(entry.name + app.t(" (副本)", " (copy)"), asCopy = true))
                                        app.toast(app.t("已复制：", "Duplicated: ") + copy.name)
                                    }
                                })
                                if (!entry.quick && entry.editable) DropdownMenuItem({ Text(app.t("另存为快捷配置", "Save as quick preset")) },
                                    { show(LibraryAction.QUICK_COPY) })
                                if (!entry.protectedGraph) DropdownMenuItem({ Text(app.t("导出", "Export")) }, { show(LibraryAction.EXPORT) })
                                DropdownMenuItem({ Text(app.t("删除", "Delete"), color = MaterialTheme.colorScheme.error) }, { show(LibraryAction.DELETE) })
                            }
                        }
                    }
                    if (entry.description.isNotBlank()) Text(entry.description, maxLines = 3, overflow = TextOverflow.Ellipsis,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                    val actionsOnLeft = app.settings.optString("mobileBottomActionSide", "right") == "left"
                    BoxWithConstraints(Modifier.fillMaxWidth()) {
                        PresetActions(
                            app = app,
                            entry = entry,
                            compact = maxWidth < 360.dp,
                            actionsOnLeft = actionsOnLeft,
                            onEditOrPreview = { if (entry.editable) edit(entry) else show(LibraryAction.PREVIEW) },
                            onApplyOrConvert = if (entry.protectedGraph) null else {
                                { show(if (entry.editable) LibraryAction.APPLY else LibraryAction.CONVERT) }
                            },
                        )
                    }
                }
            }
            if (entries.isNotEmpty()) item("reload") {
                TextButton(library::reload, Modifier.fillMaxWidth(), enabled = !library.loading) { Text(app.t("重新加载", "Reload library")) }
            }
        }
    }
    val close = { dialog = null }
    dialog?.let { state ->
        val entry = state.entry
        if (entry == null) {
            PresetDetailsDialog(app, state.action, null, close, ::edit)
        } else when (state.action) {
            LibraryAction.APPLY -> ApplyPresetDialog(app, entry, close)
            LibraryAction.EXPORT -> PresetExportDialog(app, entry, close)
            LibraryAction.PREVIEW -> PresetPreviewDialog(app, entry, close) {
                dialog = null
                edit(entry)
            }
            LibraryAction.DELETE -> ConfirmDialog(app.t("删除配置？", "Delete preset?"), entry.name,
                close) { close(); app.runJob { library.delete(entry) } }
            else -> PresetDetailsDialog(app, state.action, entry, close, ::edit)
        }
    }
    LibraryTransferDialogs(app, dialog != null) { entry ->
        dialog = LibraryDialog(LibraryAction.APPLY, entry)
    }
    library.error?.let { message ->
        AlertDialog(onDismissRequest = { library.error = null }, containerColor = glassDialogContainerColor(), title = { Text(app.t("操作失败", "Operation failed")) },
            text = { Text(message, Modifier.verticalScroll(rememberScrollState())) }, confirmButton = {
                TextButton({ library.error = null; library.reload() }) { Text(app.t("重新加载", "Reload")) }
            }, dismissButton = { TextButton({ library.error = null }) { Text(app.t("关闭", "Close")) } })
    }
}

@Composable
private fun PresetDetailsDialog(app: MobileApp, action: LibraryAction, entry: LibraryPreset?, close: () -> Unit,
                                edit: (LibraryPreset) -> Unit) {
    val library = app.library
    val convert = action == LibraryAction.CONVERT
    val asQuick = action == LibraryAction.QUICK_COPY
    val existing = action == LibraryAction.EDIT
    val default = when {
        entry == null -> app.t("新配置", "New preset")
        convert -> entry.name + app.t(" (新版副本)", " (V3 copy)")
        asQuick -> entry.name + app.t(" (快捷)", " (quick)")
        else -> entry.name
    }
    var name by remember { mutableStateOf(if (existing) default else library.suggestName(default)) }
    var description by remember { mutableStateOf(entry?.description.orEmpty()) }
    var kind by remember { mutableStateOf(entry?.kind?.takeIf { it in presetKinds } ?: app.active?.kind ?: "video") }
    var keep by remember { mutableStateOf(true) }
    var waiting by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val unique = library.suggestName(name, entry?.takeIf { existing })
    val title = when {
        convert -> app.t("转换为 V3", "Convert to V3")
        asQuick -> app.t("另存为快捷配置", "Save as quick preset")
        existing -> app.t("名称与介绍", "Name and description")
        else -> app.t("新建配置", "New preset")
    }
    AlertDialog(onDismissRequest = { if (!waiting) close() }, containerColor = glassDialogContainerColor(), title = { Text(title) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text(app.t("配置名称", "Name")) })
            if (name.isNotBlank() && unique != name.trim()) Text(app.t("重名，将保存为 ", "Will save as ") + unique)
            OutlinedTextField(description, { description = it }, Modifier.fillMaxWidth(), maxLines = 5,
                label = { Text(app.t("介绍", "Description")) })
            if (entry == null || asQuick) for (value in presetKinds) {
                SettingRow(app.presetKind(value), null, { kind = value }) { RadioButton(kind == value, null) }
            }
            if (convert) ToggleRow(app.t("保留旧版原件", "Keep legacy preset"), keep,
                app.t("关闭后，仅在新版保存成功时替换原件。", "If off, the new preset replaces the original after a successful save.")) { keep = it }
            error?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }, confirmButton = {
        LiquidActionButton(enabled = name.isNotBlank() && !waiting, onClick = {
            waiting = true
            app.runJob {
                try {
                    val saved = when {
                        entry == null && library.quickTab -> LibraryPreset.emptyQuick(unique, kind).changed(description = description)
                        entry == null -> {
                            val graph = EditorGraph.open(JSONObject(), kind).document()
                            library.store(LibraryPreset.fromGraph(unique, graph, kind, description = description))
                        }
                        asQuick -> library.pipeline().restore(entry.graph, kind, unique).changed(description = description)
                        convert -> library.store(entry.changed(unique, description, asCopy = true, convert = true), if (keep) null else entry)
                        else -> library.store(entry.changed(unique, description), entry)
                    }
                    close()
                    library.search = ""
                    if (!existing && app.route == "library") {
                        if (saved.quick) {
                            library.quickTab = true
                            library.quickEdit = QuickEdit(saved)
                            app.go("quick")
                        } else edit(saved)
                    }
                } catch (e: Exception) { error = e.message ?: e.javaClass.simpleName }
                finally { waiting = false }
            }
        }) { Text(if (existing) app.t("保存", "Save") else app.t("继续编辑", "Edit")) }
    }, dismissButton = { TextButton(close, enabled = !waiting) { Text(app.t("取消", "Cancel")) } })
}
