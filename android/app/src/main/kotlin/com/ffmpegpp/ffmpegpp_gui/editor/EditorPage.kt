package com.ffmpegpp.ffmpegpp_gui

import android.content.pm.ActivityInfo
import android.content.res.Configuration
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties

/** Retain history through Activity recreation only. Never keep Activity or Dialog references here. */
internal class EditorOwner : ViewModel() {
    var retained: EditorSession? = null
    var originalOrientation: Int? = null
}

@Composable
private fun rememberEditor(app: MobileApp, item: MediaItem, template: Boolean): EditorSession {
    val activity = LocalActivity.current as? ComponentActivity
    val owner = remember(activity) { activity?.let { ViewModelProvider(it)[EditorOwner::class.java] } }
    val session = remember(item.id, template, owner) {
        owner?.retained?.takeIf { it.item.id == item.id && it.template == template && it.app === app }
            ?: EditorSession(app, item, template, !template && app.media.none { it.id == item.id },
                EditorCatalog(nodeCatalog() + app.plugins.nodes()))
    }
    val landscape = app.settings.optBoolean("useNodeEditorLandscape", false)
    DisposableEffect(activity, session) {
        if (owner != null && activity != null && owner.originalOrientation == null)
            owner.originalOrientation = activity.requestedOrientation
        onDispose {
            if (owner != null && activity != null) {
                if (activity.isChangingConfigurations) owner.retained = session
                else {
                    owner.retained = null
                    owner.originalOrientation?.let { activity.requestedOrientation = it }
                    owner.originalOrientation = null
                }
            }
        }
    }
    LaunchedEffect(activity, landscape) {
        if (activity != null) {
            val requested = if (landscape) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                else owner?.originalOrientation ?: ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            if (activity.requestedOrientation != requested) activity.requestedOrientation = requested
        }
    }
    return session
}

@Composable
fun EditorPage(app: MobileApp) {
    val template = app.library.editingTemplate
    val item = template ?: app.active
    if (item == null) {
        Column {
            PageHeader(app.t("节点编辑器", "Node editor"), null, app::back)
            Panel(Modifier.padding(16.dp)) {
                Text(app.t("导入媒体或在配置库中创建工作流。", "Import media or create a workflow in your library."))
                LiquidPrimaryButton({ app.go("project") }) { Text(app.t("打开项目", "Open project"), maxLines = 1, softWrap = false) }
                TextButton({ app.go("library") }) { Text(app.t("配置库", "Library"), maxLines = 1, softWrap = false) }
            }
        }
        return
    }
    val s = rememberEditor(app, item, template != null)
    if (item.graph.has("_fppx3_read_only") && item.graph.opt("_fppx3_read_only") != false) {
        Column(Modifier.fillMaxSize()) {
            PageHeader(s.t("只读图预览", "Read-only preview"), item.name,
                { if (s.template) app.library.closeTemplate() else app.back() })
            EditorPreview(s, readOnly = true)
        }
        return
    }
    DisposableEffect(s) {
        app.mcp.editor = s
        onDispose { if (app.mcp.editor === s) app.mcp.editor = null }
    }
    val draft = rememberEditorDraft(s)
    fun closePanel() {
        if (s.panel == EditorPanel.Connect) s.pending = null
        s.panel = null
    }
    fun back() {
        when {
            s.panel != null -> closePanel()
            s.selecting || s.pending != null || s.probe -> s.cancelMode()
            s.template -> app.library.closeTemplate()
            else -> app.back()
        }
    }
    BackHandler { back() }
    val landscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    val chrome = remember(s) { EditorChromeState() }
    var renaming by remember(s) { mutableStateOf(false) }
    val documentName = s.graph.document().optString("name").ifBlank { item.name }
    val documentDetails = s.t("${s.graph.nodes.size} 个节点", "${s.graph.nodes.size} nodes") + " · " +
        item.info.optLong("size").takeIf { it > 0 }?.let { android.text.format.Formatter.formatShortFileSize(app.context, it) }.orEmpty().ifBlank { "—" }
    val toolbarHeight = EditorHeaderMinHeight
    LaunchedEffect(chrome.zoomPulse) {
        if (chrome.zoomPulse > 0) {
            kotlinx.coroutines.delay(1400)
            chrome.zoomFeedback = false
        }
    }
    BoxWithConstraints(Modifier.fillMaxSize().imePadding().editorKeys(s)) {
        val panel = s.panel?.takeIf { it in editorSheets }
        // A portrait canvas cannot share its width with a useful editor form.
        // Keep the canvas full width and place the form below it instead.
        val minimumPanelWidth = 240.dp * LocalDensity.current.fontScale.coerceIn(1f, 1.4f)
        val panelWidth = minOf(maxWidth * .42f, 400.dp)
        val bottomPanel = panel != null && (!landscape || panelWidth < minimumPanelWidth)
        val panelHeight = if (bottomPanel) maxHeight * .52f else 0.dp
        val canvasHeight = maxHeight - panelHeight
        val compactCanvas = canvasHeight < 280.dp
        // Keep optional actions in More before they squeeze the document name.
        val showAi = app.settings.optBoolean("aiEnabled", false) &&
            maxWidth - 8.dp - EditorHeaderMinHeight * 3 - 12.dp >= 112.dp
        val headerActions = if (showAi) 3 else 2
        val titleWidth = (maxWidth - 8.dp - EditorHeaderMinHeight * headerActions -
            3.dp * (headerActions + 1)).coerceAtLeast(0.dp)
        val controlsWidth = if (panel == null || bottomPanel) maxWidth - 16.dp else maxWidth - panelWidth - 16.dp
        Box(Modifier.fillMaxWidth().height(canvasHeight)) {
            Row(Modifier.fillMaxSize()) {
                EditorCanvas(s, Modifier.weight(1f).fillMaxHeight(),
                    if (panel == null) null else ::closePanel,
                    onManipulate = chrome::hide,
                    onZoom = { chrome.zoomFeedback = true; chrome.zoomPulse++ },
                    minimapBottom = if (chrome.bottom) 56.dp else 12.dp,
                    showMinimap = !chrome.right || canvasHeight >= 384.dp)
                if (panel != null && !bottomPanel) {
                    AppSurface(Modifier.width(panelWidth).fillMaxHeight().padding(top = toolbarHeight + 8.dp, end = 8.dp, bottom = 8.dp)
                        .testTag("editor-panel"),
                        shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                        EditorSheet(s, panel, draft, ::closePanel, compact = true)
                    }
                }
            }
            if (chrome.top) Row(Modifier.align(Alignment.TopCenter).fillMaxWidth().padding(4.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                EditorRoundAction(NativePillIcon.ArrowLeft, s.t("返回", "Back"), EditorHeaderMinHeight, ::back)
                EditorDocumentPill(documentName, documentDetails, titleWidth,
                    Modifier, { renaming = true })
                Spacer(Modifier.weight(1f))
                if (showAi)
                    EditorRoundAction(NativePillIcon.Robot, s.t("AI 助手", "AI assistant"), EditorHeaderMinHeight) { app.go("chat") }
                EditorRoundAction(NativePillIcon.Save, s.t("保存", "Save"), EditorHeaderMinHeight) {
                    s.applyCurrent(); draft.discard(); s.saved(); app.toast(s.t("已应用节点图", "Graph applied"))
                }
            } else EditorEdgeHandle(Modifier.align(Alignment.TopCenter), "top", s.t("显示顶部工具栏", "Show top toolbar")) { chrome.top = true }
            if (chrome.bottom) EditorControlPill(Modifier.align(Alignment.BottomStart).padding(start = 8.dp, bottom = 8.dp)
                .widthIn(max = controlsWidth.coerceAtLeast(EditorControlSize)).testTag("editor-bottom-toolbar")) {
                EditorBottomActions(s, compactCanvas || controlsWidth < 184.dp)
            } else EditorEdgeHandle(Modifier.align(Alignment.BottomCenter),
                "bottom", s.t("显示底部工具栏", "Show bottom toolbar")) { chrome.bottom = true }
            if (chrome.left || chrome.zoomFeedback) EditorControlPill(Modifier.align(Alignment.CenterStart)
                .padding(start = 8.dp).testTag("editor-zoom-toolbar")) {
                @Composable fun ZoomControls() {
                    val smallestPercent = with(LocalDensity.current) { 10.dp.toSp().value.coerceAtMost(10f).sp }
                    ActionIcon(NativePillIcon.Minus, s.t("缩小", "Zoom out")) { s.view.transform(s.view.center, 1 / 1.25f) }
                    TextButton({ s.view.fit(s.graph, s.hideLogic) },
                        Modifier.size(EditorControlSize).semantics { contentDescription = s.t("适应屏幕", "Fit screen") },
                        contentPadding = PaddingValues(horizontal = 3.dp, vertical = 4.dp)) {
                        Text("${(s.view.zoom * 100).toInt()}%", Modifier.testTag("editor-zoom-percent"),
                            maxLines = 1, softWrap = false,
                            autoSize = TextAutoSize.StepBased(minFontSize = smallestPercent, maxFontSize = 12.sp, stepSize = .5.sp),
                            overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.labelSmall.copy(fontSize = 12.sp, lineHeight = TextUnit.Unspecified))
                    }
                    ActionIcon(NativePillIcon.ZoomIn, s.t("放大", "Zoom in")) { s.view.transform(s.view.center, 1.25f) }
                }
                if (compactCanvas) Row(verticalAlignment = Alignment.CenterVertically) { ZoomControls() }
                else Column(horizontalAlignment = Alignment.CenterHorizontally) { ZoomControls() }
            } else EditorEdgeHandle(Modifier.align(Alignment.CenterStart), "left", s.t("显示缩放工具栏", "Show zoom toolbar")) { chrome.left = true }
            if (chrome.right) EditorControlPill(Modifier.align(if (bottomPanel || compactCanvas) Alignment.TopEnd else Alignment.CenterEnd)
                .padding(start = 8.dp, end = if (panel == null || bottomPanel) 8.dp else panelWidth + 8.dp,
                    top = if (bottomPanel || compactCanvas) toolbarHeight + 12.dp else 8.dp, bottom = 8.dp)
                .testTag("editor-node-toolbar")) {
                @Composable fun Tools() {
                    ActionIcon(NativePillIcon.Plus, s.t("添加节点", "Add node")) { s.tools() }
                    ActionIcon(NativePillIcon.Adjustments, s.t("属性", "Properties"), s.hasSelection) { s.panel = EditorPanel.Properties }
                }
                if (bottomPanel || compactCanvas) Row { Tools() } else Column { Tools() }
            } else EditorEdgeHandle(Modifier.align(Alignment.CenterEnd).padding(end = if (panel == null || bottomPanel) 0.dp else panelWidth),
                "right", s.t("显示节点工具栏", "Show node toolbar")) { chrome.right = true }
        }
        if (bottomPanel) {
            AppSurface(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(panelHeight).padding(start = 8.dp, end = 8.dp, bottom = 8.dp, top = 4.dp)
                .testTag("editor-panel"), shape = MaterialTheme.shapes.large,
                color = MaterialTheme.colorScheme.surfaceContainer) {
                EditorSheet(s, panel, draft, ::closePanel, compact = true)
            }
        }
    }
    if (renaming) TextEntryDialog(s.t("配置名称", "Configuration name"), documentName, { renaming = false }) { value ->
        if (value.isNotBlank()) s.edit { renameDocument(value.trim()) }
        renaming = false
    }
    when (s.panel) {
        EditorPanel.Save -> TextEntryDialog(s.t("另存到配置库", "Save copy to library"),
            s.item.name.substringBeforeLast('.'), { s.panel = null }) { name ->
            s.app.library.save(name, s.graph.document(), item.kind)
            s.panel = null
        }
        EditorPanel.Reset -> ConfirmDialog(s.t("重置节点图？", "Reset graph?"),
            s.t("恢复源文件和输出节点，可撤销。", "Restore source and output nodes. You can undo this."), { s.panel = null }) {
            val document = s.graph.document().apply { remove("nodes"); remove("connections"); remove("logicBlocks") }
            s.restore(EditorGraph.open(document, if (s.template) "" else s.item.kind).document())
            s.panel = null
        }
        EditorPanel.Delete -> ConfirmDialog(s.t("确认移除", "Confirm removal"), when {
            s.edge != null -> s.t("断开这条连线？", "Disconnect this wire?")
            s.block != null -> s.t("解散逻辑块？块内节点将保留。", "Dissolve this block and keep its nodes?")
            else -> s.t("删除 ${s.selected.size} 个节点及关联连线？", "Delete ${s.selected.size} nodes and their connections?")
        }, { s.panel = null }, s::deleteSelection)
        EditorPanel.Recovery -> AppAlertDialog(onDismissRequest = { s.panel = null },
            title = { Text(s.t("检测到另一份草稿", "Another draft is available")) },
            text = { Text(s.t("草稿与当前配置不同。恢复会替换编辑器中的图，可撤销。", "The draft differs from the current graph. You can undo a restore.")) },
            confirmButton = { TextButton({
                s.recovery?.let { s.restore(it) }
                s.recovery = null
                s.panel = null
            }) { Text(s.t("恢复草稿", "Restore draft"), maxLines = 1, softWrap = false) } },
            dismissButton = { TextButton({ draft.discard(); s.panel = null }) { Text(s.t("保留当前图", "Keep current"), maxLines = 1, softWrap = false) } })
        else -> Unit
    }
}

@Composable
private fun ActionIcon(icon: NativePillIcon, label: String, enabled: Boolean = true, click: () -> Unit, scale: Float) {
    val size = 18f
    LiquidIconButton(click, Modifier.size(EditorControlSize), enabled = enabled) {
        TablerPillIcon(icon, label, Modifier.size((size * scale).coerceAtMost(22f).dp))
    }
}

@Composable
private fun ActionIcon(icon: NativePillIcon, label: String, enabled: Boolean = true, click: () -> Unit) {
    ActionIcon(icon, label, enabled, click, 1f)
}

@Composable
private fun RotateEditor(s: EditorSession) {
    val locked = s.app.settings.optBoolean("useNodeEditorLandscape")
    ActionIcon(NativePillIcon.Rotate,
        if (locked) s.t("跟随系统方向", "Follow system rotation") else s.t("横屏编辑", "Landscape editor"),
        click = { s.app.put("useNodeEditorLandscape", !locked) }, scale = s.app.settings.editorScale("editorToolbarScale"))
}

private fun EditorSession.selectionSummary(): String? {
    val selection = selected
    val block = this.block
    val edge = this.edge
    return when {
        pending != null -> t("点按另一端，或从列表选择", "Tap the other port or choose from the list")
        blockType.isNotEmpty() -> t("框选或点选处理节点后确认", "Select processing nodes, then confirm")
        selecting -> t("已选 ${selection.size} 个节点", "${selection.size} selected")
        block != null -> blockName(block)
        edge != null -> endpoint(edge.editorFrom) + " → " + endpoint(edge.editorTo)
        node != null -> title(requireNotNull(node))
        selection.isNotEmpty() -> t("已选 ${selection.size} 个节点", "${selection.size} selected")
        probe -> t("点击节点探测信号和参数", "Tap a node to inspect its signal and parameters")
        else -> null
    }
}

@Composable
private fun EditorBottomActions(s: EditorSession, compact: Boolean) {
    Row(Modifier.padding(2.dp), verticalAlignment = Alignment.CenterVertically) {
        ActionIcon(NativePillIcon.MoreVertical, s.t("更多操作", "More actions")) { s.panel = EditorPanel.Options }
        ActionIcon(NativePillIcon.Undo, s.t("撤销", "Undo"), s.canUndo, s::undo)
        ActionIcon(NativePillIcon.Redo, s.t("重做", "Redo"), s.canRedo, s::redo)
        if (!compact) {
            when {
                s.pending != null -> ActionIcon(NativePillIcon.Adjustments, s.t("选端口", "Ports")) { s.panel = EditorPanel.Connect }
                s.blockType.isNotEmpty() -> ActionIcon(NativePillIcon.Check, s.t("确认", "Confirm"), s.selected.isNotEmpty(), s::finishBlock)
                else -> RotateEditor(s)
            }
            if (s.selectionSummary() != null) ActionIcon(NativePillIcon.Close, s.t("取消选择", "Deselect")) { s.cancelMode() }
            else ActionIcon(NativePillIcon.Checklist, s.t("框选或多选", "Box or multi-select")) { s.selecting = true }
        }
    }
}

internal fun EditorSession.arrangeGraph() {
    edit { arrange() }
    view.fit(graph, hideLogic)
    panel = null
}

private val editorSheets = setOf(EditorPanel.Tools, EditorPanel.Options, EditorPanel.Properties,
    EditorPanel.Preview, EditorPanel.Align, EditorPanel.Connect)

@Composable
private fun EditorSheet(s: EditorSession, panel: EditorPanel, draft: EditorDraft, close: () -> Unit, compact: Boolean) {
    val heading = when (panel) {
        EditorPanel.Tools -> s.t("添加节点", "Add node")
        EditorPanel.Preview -> s.t("节点图预览", "Graph preview")
        EditorPanel.Properties -> s.t("属性", "Properties")
        EditorPanel.Connect -> s.t("选择连线端口", "Choose a port")
        EditorPanel.Align -> s.t("对齐和分布", "Align and distribute")
        else -> s.t("编辑器操作", "Editor actions")
    }
    Column(Modifier.semantics { paneTitle = heading }) {
        if (compact) {
            Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 6.dp, top = 4.dp, bottom = 2.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(heading, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.sp, lineHeight = 20.sp,
                        fontWeight = FontWeight.SemiBold))
                ActionIcon(NativePillIcon.Close, s.t("关闭面板", "Close panel"), click = close)
            }
            HorizontalDivider(Modifier.padding(horizontal = 12.dp),
                color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = .55f))
        } else PageHeader(heading, null, close)
        Box(Modifier.fillMaxWidth().weight(1f)) {
            when (panel) {
                EditorPanel.Tools -> EditorToolbox(s, compact)
                EditorPanel.Preview -> EditorPreview(s)
                EditorPanel.Connect -> ConnectBrowser(s)
                EditorPanel.Align -> AlignPanel(s)
                EditorPanel.Properties -> EditorProperties(s)
                else -> EditorOptions(s, draft)
            }
        }
    }
}

@Composable
private fun AlignPanel(s: EditorSession) {
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(10.dp)) {
        Panel {
            listOf(
                Triple("x", "min", s.t("靠左对齐", "Align left")), Triple("x", "center", s.t("水平居中", "Align horizontal centers")),
                Triple("x", "max", s.t("靠右对齐", "Align right")), Triple("y", "min", s.t("顶部对齐", "Align top")),
                Triple("y", "center", s.t("垂直居中", "Align vertical centers")), Triple("y", "max", s.t("底部对齐", "Align bottom")),
                Triple("x", "space", s.t("水平等距", "Distribute horizontally")), Triple("y", "space", s.t("垂直等距", "Distribute vertically")),
            ).forEach { (axis, mode, label) ->
                if (mode != "space" || s.selected.size >= 3) SettingRow(label, null, {
                    s.edit { align(s.selected, axis, mode) }
                    s.panel = null
                })
            }
        }
    }
}

@Composable
private fun EditorOptions(s: EditorSession, draft: EditorDraft) {
    val app = s.app
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (s.selectionSummary() != null || s.clipboard != null) Panel {
            s.selectionSummary()?.let { Text(it, maxLines = 1, overflow = TextOverflow.Ellipsis,
                style = MaterialTheme.typography.titleSmall) }
            if (s.pending != null) SettingRow(s.t("选端口", "Ports"), null, { s.panel = EditorPanel.Connect })
            if (s.blockType.isNotEmpty()) SettingRow(s.t("确认", "Confirm"), null, {
                if (s.selected.isNotEmpty()) s.finishBlock()
            })
            if (s.hasSelection) SettingRow(s.t("属性", "Properties"), null, { s.panel = EditorPanel.Properties })
            SettingRow(s.t("全选", "Select all"), null, { s.selectAll(); s.panel = null })
            if (!s.selecting) SettingRow(s.t("多选", "Multi-select"), null, { s.selecting = true; s.panel = null })
            if (s.selected.isNotEmpty()) SettingRow(s.t("复制", "Copy"), null, { s.copySelected(); s.panel = null })
            if (s.clipboard != null) SettingRow(s.t("粘贴", "Paste"), null, { s.paste(); s.panel = null })
            if (s.selected.size >= 2) SettingRow(s.t("对齐", "Align"), null, { s.panel = EditorPanel.Align })
            if (s.hasSelection) SettingRow(s.t("移除", "Remove"), null, { s.panel = EditorPanel.Delete })
            if (s.selectionSummary() != null) SettingRow(s.t("取消选择", "Deselect"), null, { s.cancelMode(); s.panel = null })
        }
        Panel {
            SettingRow(s.t("框选或多选", "Box or multi-select"), null, { s.selecting = true; s.panel = null })
            if (s.batches.size > 1) ToggleRow(s.t("批量编辑", "Edit selected files"), s.batch,
                s.t("后续修改同步到 ${s.batches.size} 个文件", "Apply subsequent edits to ${s.batches.size} files")) { s.batch = it }
            SettingRow(s.t("保存当前图", "Save graph"), s.t("编辑已实时同步，保存会清除恢复草稿。", "Edits are live. Save clears the recovery draft."), {
                s.applyCurrent()
                draft.discard()
                s.panel = null
                app.toast(s.t("已应用节点图", "Graph applied"))
            }) { Icon(Icons.Default.Save, null) }
            SettingRow(s.t("另存到配置库", "Save copy to library"), null, { s.panel = EditorPanel.Save }) { Icon(Icons.Default.BookmarkAdd, null) }
            if (!s.template && !s.container) {
                SettingRow(s.t("加入处理队列", "Add to queue"), s.t("${s.targets.size} 个文件", "${s.targets.size} files"), {
                    val document = s.graph.document()
                    val items = app.media.filter { it.id in s.targets }
                    val error = items.firstNotNullOfOrNull { graphValidationError(document, it.kind) }
                    if (error != null) { app.toast(error); s.panel = EditorPanel.Preview }
                    else if (items.isNotEmpty()) {
                        s.applyCurrent()
                        app.queue.enqueue(items.map { it.copy(graph = document.copyJson()) })
                        app.go("queue")
                    }
                }) { Icon(Icons.AutoMirrored.Filled.PlaylistAdd, null) }
                SettingRow(s.t("配置库与导入导出", "Library, import and export"), null, { app.go("library") }) { Icon(Icons.Default.FolderOpen, null) }
            }
            if (app.settings.optBoolean("aiEnabled", false)) SettingRow(s.t("AI 助手", "AI assistant"), null, {
                if (!s.template && !s.container && s.revision == 0 && s.item.graph.length() == 0) s.applyCurrent()
                draft.discard()
                app.go("chat")
            }) { Icon(Icons.Default.SmartToy, null) }
            if (s.recovery != null) SettingRow(s.t("恢复草稿", "Restore draft"), null, { s.panel = EditorPanel.Recovery })
        }
        Panel {
            SettingRow(s.t("节点图预览", "Graph preview"), s.t("${s.graph.nodes.size} 个节点，${s.graph.edges.size} 条连线", "${s.graph.nodes.size} nodes, ${s.graph.edges.size} wires"),
                { s.panel = EditorPanel.Preview }) { Icon(Icons.Default.AccountTree, null) }
            SettingRow(s.t("自动布局", "Arrange"), null, { s.arrangeGraph() }) { Icon(Icons.Default.AutoFixHigh, null) }
            SettingRow(s.t("定位源文件", "Locate source"), null, {
                val source = s.graph.nodes.firstOrNull { it.editorType == "start" && it.editorGate.isBlank() }
                if (source != null) s.focus(source) else app.toast(s.t("没有源节点", "No source node"))
            }) { Icon(Icons.Default.MyLocation, null) }
            ToggleRow(s.t("探测模式", "Probe mode"), s.probe) { s.toggleProbe(it) }
            ToggleRow(s.t("隐藏逻辑门和连线", "Hide gates and control wires"), s.hideLogic) { s.toggleLogic(it) }
            ToggleRow(s.t("横屏编辑", "Landscape editor"), app.settings.optBoolean("useNodeEditorLandscape")) {
                app.put("useNodeEditorLandscape", it)
            }
            ToggleRow(s.t("显示小地图", "Show minimap"), app.settings.optBoolean("nodeMiniMap", true)) { app.put("nodeMiniMap", it) }
            EditorCanvasSettings(app)
            ToggleRow(s.t("自动保存恢复草稿", "Save recovery drafts"), app.settings.optBoolean("autosaveEnabled", true)) { app.put("autosaveEnabled", it) }
            SettingRow(s.t("重置节点图", "Reset graph"), null, { s.panel = EditorPanel.Reset }) { Icon(Icons.Default.RestartAlt, null) }
        }
        Panel {
            Text(s.t("画布操作", "Canvas gestures"), style = MaterialTheme.typography.titleSmall.copy(
                fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold))
            val hint = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 18.sp)
            Text(s.t("拖动空白处平移，双指缩放。轻点节点选中，再点一次编辑。长按节点多选，长按空白处添加节点。",
                "Drag empty space to pan, pinch to zoom. Tap a node twice for properties. Hold a node to multi-select or empty space to add."),
                style = hint, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(s.t("圆形端口传输媒体，方形端口传输控制信号。拖动端口连线，或依次点按实心输出和空心输入。点按连线可插入节点或断开。",
                "Round ports carry media, square ports carry control signals. Drag or tap a filled output and a hollow input. Tap a wire to insert or disconnect."),
                style = hint, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
