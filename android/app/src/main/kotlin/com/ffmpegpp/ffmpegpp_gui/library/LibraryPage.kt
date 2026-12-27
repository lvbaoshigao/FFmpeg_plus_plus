package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.FileOpen
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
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
private fun PresetTabs(app: MobileApp, entries: List<LibraryPreset>, quickTab: Boolean, select: (Boolean) -> Unit) {
    val quickCount = remember(entries) { entries.count { it.quick } }
    val graphs = app.t("节点配置", "Graphs") + " (" + (entries.size - quickCount) + ")"
    val quick = app.t("快捷配置", "Quick") + " ($quickCount)"
    AppSegments(listOf(graphs, quick), if (quickTab) 1 else 0) { select(it == 1) }
}

@Composable
private fun PresetRow(
    app: MobileApp,
    entry: LibraryPreset,
    edit: () -> Unit,
    show: (LibraryAction) -> Unit,
) {
    val left = app.settings.optString("mobileBottomActionSide", "right") == "left"
    val actionsFirst = left != (LocalLayoutDirection.current == LayoutDirection.Rtl)
    val preview = app.t("预览", "Preview")
    val colors = MaterialTheme.colorScheme
    var menu by remember { mutableStateOf(false) }
    fun open(action: LibraryAction) { menu = false; show(action) }

    @Composable fun Summary(modifier: Modifier) {
        Column(modifier.heightIn(min = 48.dp).clickable(onClickLabel = preview) { open(LibraryAction.PREVIEW) }
            .padding(horizontal = 8.dp), verticalArrangement = Arrangement.Center) {
            Text(entry.name.ifBlank { app.t("未命名配置", "Untitled preset") }, style = MaterialTheme.typography.titleMedium,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(entry.summary(app), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            if (entry.description.isNotBlank()) Text(entry.description, style = MaterialTheme.typography.bodySmall,
                maxLines = 1, overflow = TextOverflow.Ellipsis, color = colors.onSurfaceVariant)
        }
    }
    @Composable fun Actions() {
        Row(verticalAlignment = Alignment.CenterVertically) {
            LiquidIconButton(onClick = { if (entry.editable) edit() else open(LibraryAction.PREVIEW) }) {
                if (entry.editable) Icon(Icons.Outlined.Edit, app.t("编辑", "Edit"), Modifier.size(20.dp))
                else Icon(Icons.Outlined.Visibility, preview, Modifier.size(20.dp))
            }
            if (!entry.protectedGraph) TextButton(
                onClick = { open(if (entry.editable) LibraryAction.APPLY else LibraryAction.CONVERT) },
                contentPadding = PaddingValues(horizontal = 4.dp), modifier = Modifier.widthIn(max = 116.dp).heightIn(min = 48.dp),
            ) {
                Text(if (entry.editable) app.t("应用", "Apply") else app.t("转换", "Convert"), style = MaterialTheme.typography.titleSmall)
            }
            Box {
                LiquidIconButton({ menu = true }) {
                    Icon(Icons.Rounded.MoreHoriz, app.t("更多操作", "More actions"), Modifier.size(20.dp))
                }
                GlassDropdownMenu(menu, { menu = false }) {
                    DropdownMenuItem({ Text(preview) }, { open(LibraryAction.PREVIEW) })
                    if (entry.editable) DropdownMenuItem({ Text(app.t("名称与介绍", "Name and description")) }, { open(LibraryAction.EDIT) })
                    DropdownMenuItem({ Text(app.t("创建副本", "Duplicate")) }, {
                        menu = false
                        app.runJob {
                            val copy = app.library.store(entry.changed(entry.name + app.t(" (副本)", " (copy)"), asCopy = true))
                            app.toast(app.t("已复制：", "Duplicated: ") + copy.name)
                        }
                    })
                    if (!entry.quick && entry.editable) DropdownMenuItem({ Text(app.t("另存为快捷配置", "Save as quick preset")) },
                        { open(LibraryAction.QUICK_COPY) })
                    if (!entry.protectedGraph) DropdownMenuItem({ Text(app.t("导出", "Export")) }, { open(LibraryAction.EXPORT) })
                    DropdownMenuItem({ Text(app.t("删除", "Delete"), color = MaterialTheme.colorScheme.error) }, { open(LibraryAction.DELETE) })
                }
            }
        }
    }
    Panel(contentPadding = PaddingValues(horizontal = 6.dp, vertical = 9.dp)) {
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            // Allow room for two icons, an action label and readable metadata. With large
            // type move the action strip below the name, keeping the controls side by side.
            val summaryWidth = with(LocalDensity.current) { MaterialTheme.typography.bodySmall.fontSize.toDp() * 10 }
            if (maxWidth < 156.dp + summaryWidth) {
                Column(Modifier.fillMaxWidth(), horizontalAlignment = if (actionsFirst) Alignment.Start else Alignment.End) {
                    Summary(Modifier.fillMaxWidth())
                    Actions()
                }
            } else {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    if (actionsFirst) Actions()
                    Summary(Modifier.weight(1f))
                    if (!actionsFirst) Actions()
                }
            }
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
    val list = rememberLazyListState()
    // Keep the query across destinations, but only focus a newly opened field.
    var emptySearchOpen by remember { mutableStateOf(false) }
    val searching = emptySearchOpen || library.search.isNotEmpty()
    val focus = remember { FocusRequester() }
    fun updateSearch(value: String) {
        emptySearchOpen = value.isEmpty()
        library.search = value
        list.requestScrollToItem(0)
    }
    fun closeSearch() {
        emptySearchOpen = false
        library.search = ""
        list.requestScrollToItem(0)
    }
    BackHandler(enabled = searching && app.route == "library", onBack = ::closeSearch)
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
    PageShortcuts(app, ShortcutContext.Library) { action ->
        if (dialog == null && transfer.importing == null && !transfer.busy && !transfer.picking) {
            when (action) {
                "library_search" -> if (searching) focus.requestFocus() else emptySearchOpen = true
                "library_import" -> openPicker()
                "library_new" -> if (!library.loading) create()
            }
        }
    }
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
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageHeader(app.t("配置库", "Presets"), app.active?.let {
            if (app.selected.size > 1) app.t("已选择 ", "Selected: ") + app.selected.size else it.name
        }) {
            if (entries.isNotEmpty() || searching) LiquidIconButton(onClick = {
                if (searching) closeSearch() else emptySearchOpen = true
            }) {
                if (searching) Icon(Icons.Rounded.Close, app.t("关闭搜索", "Close search"))
                else Icon(Icons.Rounded.Search, app.t("搜索名称或介绍", "Search presets"))
            }
            LiquidIconButton(onClick = ::openPicker, enabled = !transfer.busy) {
                Icon(Icons.Outlined.FileOpen, app.t("导入配置", "Import presets"))
            }
            LiquidIconButton(onClick = ::create, enabled = !library.loading) {
                Icon(Icons.Rounded.Add, app.t("新建配置", "New preset"))
            }
        }
        if (library.loading || transfer.busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        if (searching) {
            val manager = LocalFocusManager.current
            AppTextField(library.search, ::updateSearch, Modifier.widthIn(max = 760.dp).fillMaxWidth()
                .padding(horizontal = 12.dp).focusRequester(focus), singleLine = true,
                label = { Text(app.t("搜索名称或介绍", "Search presets")) }, trailingIcon = {
                    if (library.search.isNotEmpty()) LiquidIconButton({ updateSearch("") }) {
                        Icon(Icons.Rounded.Clear, app.t("清除搜索", "Clear search"))
                    }
                }, keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { manager.clearFocus() }))
            LaunchedEffect(Unit) { if (emptySearchOpen) focus.requestFocus() }
        }
        LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxWidth().weight(1f), state = list,
            contentPadding = workspaceListPadding(horizontal = 12.dp, top = 4.dp, bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item("controls") {
                PresetTabs(app, entries, tab) { quick ->
                    library.quickTab = quick
                    list.requestScrollToItem(0)
                }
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
                        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            LiquidActionButton(::create, enabled = !library.loading) {
                                Text(if (tab) app.t("新建快捷配置", "New quick preset") else app.t("新建节点配置", "New graph"))
                            }
                            TextButton(::openPicker, enabled = !transfer.busy) { Text(app.t("导入配置", "Import presets")) }
                        }
                    } else TextButton({ updateSearch("") }) { Text(app.t("清除搜索", "Clear search")) }
                }
            }
            items(visible, key = { "entry:" + it.quick + it.id }) { entry ->
                PresetRow(app, entry, edit = { edit(entry) }) { dialog = LibraryDialog(it, entry) }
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
        AppAlertDialog(onDismissRequest = { library.error = null }, title = { Text(app.t("操作失败", "Operation failed")) },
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
    AppAlertDialog(onDismissRequest = { if (!waiting) close() }, title = { Text(title) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            AppTextField(name, { name = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text(app.t("配置名称", "Name")) })
            if (name.isNotBlank() && unique != name.trim()) Text(app.t("重名，将保存为 ", "Will save as ") + unique)
            AppTextField(description, { description = it }, Modifier.fillMaxWidth(), maxLines = 5,
                label = { Text(app.t("介绍", "Description")) })
            if (entry == null || asQuick) for (value in presetKinds) {
                SettingRow(app.presetKind(value), null, { kind = value }) { AppRadioButton(kind == value, null) }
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
