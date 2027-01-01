package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject

internal fun MobileApp.presetKind(kind: String) = when (kind) {
    "video" -> t("视频", "Video")
    "audio" -> t("音频", "Audio")
    "image" -> t("图片", "Image")
    else -> t("自动匹配", "Automatic")
}

internal class QuickEdit(val seed: LibraryPreset, val previous: LibraryPreset? = null,
                         val targets: List<String> = emptyList(), val originalGraph: JSONObject? = null) {
    private val draft = legacyQuickDraft(seed)
    val notes = draft.notes
    var acknowledged by mutableStateOf(notes.isEmpty())
    var nodes by mutableStateOf(draft.config.data.presetObjects("nodes").map { it.presetCopy() })
    var output by mutableStateOf(draft.config.data.optJSONObject("output_params")?.presetCopy() ?: JSONObject())
    var name by mutableStateOf(seed.name)
    var description by mutableStateOf(seed.description)
    var dirty by mutableStateOf(false)
    var saving by mutableStateOf(false)
    var error by mutableStateOf<String?>(null)
    val live get() = targets.isNotEmpty()
    fun changed() { dirty = true; error = null }
    fun snapshot() = LibraryPreset.quick(seed.data.presetCopy().put("nodes", JSONArray(nodes.map { it.presetCopy() }))
        .put("output_params", output.presetCopy()).put("name", name.trim()).put("description", description))

    fun save(app: MobileApp, queue: Boolean, copyName: String? = null) {
        if (saving || !acknowledged) return
        saving = true
        app.runJob {
            try {
                val current = snapshot()
                val graph = app.library.pipeline().graph(current, originalGraph)
                if (copyName != null || !live) {
                    val saved = if (copyName != null) app.library.store(current.changed(copyName, asCopy = true))
                        else app.library.store(current, previous)
                    app.library.quickTab = true
                    app.library.search = ""
                    app.toast(app.t("已保存到配置库：", "Saved to library: ") + saved.name)
                    if (copyName != null) return@runJob
                } else {
                    val byId = app.media.associateBy { it.id }
                    val resolved = targets.map { id -> requireNotNull(byId[id] ?: app.active?.takeIf { it.id == id }) {
                        app.t("文件已移除，请重新选择", "A file was removed. Select it again.")
                    } }
                    require(resolved.all { it.kind == current.kind }) {
                        app.t("批量快捷配置要求同一媒体类型，请重新选择", "Select files of one media type for batch editing")
                    }
                    if (targets.size > 1) {
                        graph.presetObjects("nodes").first { it.editorType == "start" }.editorParams.let { params ->
                            listOf("filepath", "file_path", "input_path", "path").forEach { params.remove(it) }
                        }
                    }
                    app.applyGraph(graph, targets)
                    dirty = false
                    if (queue) app.queue.enqueue(resolved.map { it.copy(graph = graph.presetCopy()) })
                    app.toast(if (queue) app.t("流程已保存并加入队列", "Workflow saved and queued")
                        else app.t("快捷流程已应用", "Quick workflow applied"))
                }
                dirty = false
                if (app.route == "quick") app.back()
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                error = e.message ?: e.javaClass.simpleName
            } finally { saving = false }
        }
    }
}

@Composable
fun QuickPage(app: MobileApp) {
    val library = app.library
    val result = remember(library) {
        runCatching {
            library.quickEdit ?: run {
                val item = requireNotNull(app.active) { app.t("请先选择源文件", "Select a source file first") }
                val ids = app.selected.toList().takeIf { item.id in it } ?: listOf(item.id)
                require(app.media.none { it.id in ids && it.kind != item.kind }) {
                    app.t("请选择同类媒体进行批量编辑", "Select a single media type for batch editing")
                }
                QuickEdit(library.pipeline().restore(item.graph, item.kind, item.name), targets = ids, originalGraph = item.graph)
            }
        }
    }
    val edit = result.getOrNull()
    if (edit == null) {
        Column {
            PageHeader(app.t("快捷配置", "Quick setup"), null, app::back)
            Panel(Modifier.padding(16.dp)) {
                Text(result.exceptionOrNull()?.message.orEmpty())
                if (app.active != null) LiquidPrimaryButton(onClick = { app.back(); app.go("editor") }) {
                    Text(app.t("打开节点编辑器", "Open node editor"))
                }
            }
        }
        return
    }
    SideEffect { if (app.route == "quick") library.quickEdit = edit }
    var selected by rememberSaveable { mutableStateOf<Int?>(null) }
    var catalog by rememberSaveable { mutableStateOf(false) }
    var discard by rememberSaveable { mutableStateOf(false) }
    var saveCopy by rememberSaveable { mutableStateOf(false) }
    var queue by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val nodes = edit.nodes
    val specs = app.plugins.nodes()
    val pipe = remember(specs) { QuickPipeline(nodeCatalog() + specs) }
    val list = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val enabled = !edit.saving && nodes.isNotEmpty() && edit.acknowledged && (edit.live || edit.name.isNotBlank())
    fun back() {
        if (edit.saving) return
        if (selected != null) selected = null else if (edit.dirty) discard = true else app.back()
    }
    fun save(execute: Boolean) {
        if (edit.targets.size > 1) queue = execute else edit.save(app, execute)
    }
    BackHandler { back() }
    val index = selected
    if (index != null) {
        val node = nodes.getOrNull(index)
        val title = if (node == null) app.t("输出", "Output") else pipe.spec(node)?.let { app.t(it.zh, it.en) } ?: node.editorType
        Column(Modifier.fillMaxSize().imePadding()) {
            PageHeader(title, if (index < 0) null else app.t("第 ", "Step ") + (index + 1), ::back) {
                TextButton(onClick = { selected = null }) { Text(app.t("完成", "Done")) }
            }
            LazyColumn(contentPadding = PaddingValues(16.dp)) {
                item(key = node?.editorId ?: "output") { Panel {
                    NodeParams(app, node?.editorType ?: "output", node?.editorParams ?: edit.output) { value ->
                        if (node == null) edit.output = value
                        else edit.nodes = edit.nodes.toMutableList().apply {
                            this[index] = node.presetCopy().put("params", value)
                        }
                        edit.changed()
                    }
                } }
            }
        }
        return
    }
    val glass = LocalStyle.current == Appearance.Glass
    Column(Modifier.fillMaxSize().imePadding(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageHeader(app.t("快捷配置", "Quick setup"), app.presetKind(edit.seed.kind) + " · " + edit.name, ::back) {
            if (edit.live) LiquidIconButton(enabled = enabled, onClick = { saveCopy = true }) {
                Icon(Icons.Rounded.BookmarkAdd, app.t("另存到配置库", "Save a preset"))
            }
            TextButton(enabled = enabled, onClick = { save(false) }) {
                Text(if (edit.live) app.t("应用", "Apply") else app.t("保存", "Save"))
            }
        }
        if (edit.saving) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxWidth().weight(1f), state = list,
            contentPadding = PaddingValues(if (glass) 12.dp else 16.dp),
            verticalArrangement = Arrangement.spacedBy(if (glass) 8.dp else 12.dp)) {
            item("source") {
                Panel {
                    if (!edit.live) {
                        AppTextField(edit.name, { edit.name = it; edit.changed() }, Modifier.fillMaxWidth(),
                            label = { Text(app.t("配置名称", "Preset name")) }, singleLine = true, isError = edit.name.isBlank())
                        AppTextField(edit.description, { edit.description = it; edit.changed() }, Modifier.fillMaxWidth(),
                            label = { Text(app.t("介绍", "Description")) }, maxLines = 4)
                    } else {
                        Text(if (edit.targets.size == 1) edit.name else app.t("批量处理 ", "Batch of ") + edit.targets.size,
                            style = MaterialTheme.typography.titleMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
                        Text(app.t("按顺序处理，点按节点设置参数。", "Steps run in order. Tap a step to adjust it."),
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    if (edit.notes.isNotEmpty()) {
                        Text(edit.notes.joinToString("\n"), color = MaterialTheme.colorScheme.error)
                        ToggleRow(app.t("确认按当前节点保存", "Use the steps shown below"), edit.acknowledged,
                            app.t("原快捷项会保留在 JSON 内，执行时仅使用下列步骤。", "Original items stay in JSON. Only the steps below will run.")) {
                            edit.acknowledged = it
                        }
                    }
                }
            }
            itemsIndexed(nodes, key = { i, node -> "step:" + node.editorId + ":" + i }) { i, node ->
                val label = pipe.spec(node)?.let { app.t(it.zh, it.en) } ?: node.editorType
                val custom = node.editorParams.presetText("node_name")
                @Composable fun Step() {
                    SettingRow((i + 1).toString() + ". " + custom.ifBlank { label },
                        if (custom.isBlank()) null else label, { selected = i }) {
                        Icon(Icons.Rounded.Tune, app.t("参数", "Parameters"), Modifier.size(14.dp), tint = MaterialTheme.colorScheme.primary)
                    }
                }
                @Composable fun Actions() {
                    Row {
                        fun move(delta: Int) {
                            edit.nodes = nodes.toMutableList().apply { add(i + delta, removeAt(i)) }
                            edit.changed()
                        }
                        LiquidIconButton(enabled = i > 0 && !edit.saving, onClick = { move(-1) }) {
                            Icon(Icons.Rounded.KeyboardArrowUp, app.t("上移", "Move up") + " " + label)
                        }
                        LiquidIconButton(enabled = i < nodes.lastIndex && !edit.saving, onClick = { move(1) }) {
                            Icon(Icons.Rounded.KeyboardArrowDown, app.t("下移", "Move down") + " " + label)
                        }
                        LiquidIconButton(enabled = !edit.saving, onClick = {
                            edit.nodes = nodes.toMutableList().apply { removeAt(i) }; edit.changed()
                        }) { Icon(Icons.Rounded.DeleteOutline, app.t("移除", "Remove") + " " + label) }
                    }
                }
                Panel(contentPadding = if (glass) PaddingValues(start = 12.dp, end = 4.dp, top = 4.dp, bottom = 4.dp) else PaddingValues(16.dp)) {
                    BoxWithConstraints(Modifier.fillMaxWidth()) {
                        val labelWidth = with(LocalDensity.current) { MaterialTheme.typography.bodyLarge.fontSize.toDp() * 7 }
                        if (glass && maxWidth >= 176.dp + labelWidth) {
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Box(Modifier.weight(1f)) { Step() }
                                Actions()
                            }
                        } else {
                            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End) {
                                Step()
                                Actions()
                            }
                        }
                    }
                }
            }
            item("add") {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                    LiquidPrimaryButton({ catalog = true }, if (glass) Modifier else Modifier.fillMaxWidth(), enabled = !edit.saving) {
                        Icon(Icons.Rounded.Add, null, Modifier.size(14.dp))
                        Spacer(Modifier.width(3.dp))
                        Text(app.t("添加处理节点", "Add processing step"))
                    }
                }
            }
            item("output") { Panel {
                SettingRow(app.t("输出设置", "Output settings"), edit.output.presetText("output_dir").ifBlank {
                    app.t("文件格式、名称与保存位置", "Format, file name and location") }, { selected = -1 }) {
                    Icon(Icons.Rounded.FolderOpen, null)
                }
            } }
            if (edit.live) item("queue") {
                LiquidOutlinedButton({ save(true) }, Modifier.fillMaxWidth().heightIn(min = 26.dp), enabled = enabled) {
                    Text(app.t("应用并加入队列", "Apply and queue"))
                }
            }
        }
    }
    if (catalog) {
        val candidates = remember(pipe, nodes) { pipe.candidates(edit.seed.kind, nodes) }
        var query by rememberSaveable { mutableStateOf("") }
        val visible = candidates.filter { (spec, _) -> listOf(spec.zh, spec.en, spec.type).any { it.contains(query.trim(), true) } }
        AppAlertDialog(onDismissRequest = { catalog = false }, title = { Text(app.t("添加处理节点", "Add step")) }, text = {
            Column {
                AppTextField(query, { query = it }, label = { Text(app.t("搜索可用节点", "Search available steps")) },
                    singleLine = true, compact = true, compactLabel = app.t("搜索可用节点", "Search available steps"), modifier = Modifier.fillMaxWidth())
                if (visible.isEmpty()) Text(app.t("没有匹配的节点，请检查顺序或搜索词。", "Check the step order or search term."),
                    Modifier.padding(vertical = 12.dp))
                LazyColumn(Modifier.heightIn(max = 410.dp)) {
                    itemsIndexed(visible) { _, (spec, node) ->
                        SettingRow(app.t(spec.zh, spec.en), if (node.editorType == "plugin") node.editorKey else null, {
                            edit.nodes = nodes + node
                            edit.changed()
                            catalog = false
                            scope.launch { list.scrollToItem(nodes.size + 1) }
                        }) { Icon(Icons.Rounded.Add, null) }
                    }
                }
            }
        }, confirmButton = { TextButton({ catalog = false }) { Text(app.t("关闭", "Close")) } })
    }
    if (discard) ConfirmDialog(app.t("放弃更改？", "Discard changes?"),
        app.t("尚未保存的节点和参数将被丢弃。", "Unsaved steps and settings will be lost."), { discard = false }, app::back)
    if (saveCopy) TextEntryDialog(app.t("另存到配置库", "Save a preset"), library.suggestName(edit.name), { saveCopy = false }) {
        saveCopy = false; edit.save(app, false, it)
    }
    queue?.let { execute ->
        ConfirmDialog(app.t("批量应用", "Apply to batch"),
            app.t("将覆盖选中的 ", "Replace the workflows of ") + edit.targets.size + app.t(" 个文件的处理流程。", " selected files?"),
            { queue = null }) { queue = null; edit.save(app, execute) }
    }
    edit.error?.let { message ->
        AppAlertDialog(onDismissRequest = { edit.error = null }, title = { Text(app.t("请检查快捷配置", "Check the workflow")) },
            text = { Text(message, Modifier.verticalScroll(rememberScrollState())) },
            confirmButton = { TextButton({ edit.error = null }) { Text(app.t("继续编辑", "Keep editing")) } })
    }
}
