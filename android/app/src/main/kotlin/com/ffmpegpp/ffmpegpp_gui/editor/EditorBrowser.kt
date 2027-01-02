package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.background
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONObject
import kotlin.math.ceil

@Composable
internal fun EditorChoiceRow(options: Map<String, String>, value: String, choose: (String) -> Unit) {
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        options.forEach { (id, label) ->
            AppFilterChip(value == id, { choose(id) }, { Text(label, maxLines = 1, softWrap = false,
                style = MaterialTheme.typography.labelSmall.copy(fontSize = 14.sp, lineHeight = 20.sp)) },
                Modifier.wrapContentWidth().heightIn(min = 36.dp))
        }
    }
}

@Composable
private fun Search(s: EditorSession, query: String, change: (String) -> Unit) {
    AppTextField(query, change, Modifier.fillMaxWidth().testTag("editor-library-search"), singleLine = true,
        label = { Text(s.t("搜索节点", "Search nodes"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
        leadingIcon = { TablerPillIcon(NativePillIcon.Search, null, Modifier.size(20.dp)) },
        trailingIcon = { if (query.isNotEmpty()) LiquidIconButton({ change("") }, Modifier.size(32.dp)) {
            TablerPillIcon(NativePillIcon.Close, s.t("清空", "Clear"), Modifier.size(16.dp)) } },
        compact = true, compactLabel = s.t("搜索节点", "Search nodes"),
    )
}

@Composable
internal fun EditorToolbox(s: EditorSession, compact: Boolean = false) {
    var filters by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    var group by remember { mutableStateOf("all") }
    val settings = s.app.settings
    val recent = settings.optJSONArray("recentNodeTypes").editorStrings()
    val favorites = settings.optJSONArray("favoriteNodeTypes").editorStrings()
    val counts = settings.optJSONObject("nodeUsageCount")
    val usage = settings.optString("editorSort") == "usage"
    val groups = linkedMapOf(
        "all" to s.t("全部", "All"), "favorite" to s.t("收藏", "Favorites"), "recent" to s.t("最近", "Recent"),
        "generic" to s.t("通用", "General"), "control" to s.t("控制与逻辑", "Control & logic"),
        "video" to s.t("视频", "Video"), "audio" to s.t("音频", "Audio"), "image" to s.t("图片", "Image"),
        "container" to s.t("容器", "Container"), "plugin" to s.t("插件", "Plugins"),
    )
    val needle = query.trim()
    val entries = s.catalog.entries.filter {
        val matches = when (group) {
            "all" -> true
            "favorite" -> it.key in favorites
            "recent" -> it.key in recent
            else -> it.category == group
        }
        matches && listOf(it.zh, it.en, it.key).any { text -> text.contains(needle, ignoreCase = true) }
    }.sortedWith(compareBy<EditorEntry> { if (group == "recent") recent.indexOf(it.key) else if (it.key in favorites) 0 else 1 }
        .thenByDescending { if (usage) counts?.optLong(it.key) ?: 0 else 0 }.thenBy { it.en.lowercase() })
    val dataEdges = s.graph.edges.filter { it.editorKind == "data" && !it.has("fromPort") && !it.has("toPort") }
    val wire = s.edge?.takeIf { it in dataEdges } ?: dataEdges.singleOrNull { edge ->
        s.insertAt == null && s.graph.node(edge.editorTo)?.editorType == "output" && when {
            s.selected.size == 1 -> s.selected.single() == edge.editorFrom || s.selected.single() == edge.editorTo
            s.selected.isEmpty() -> dataEdges.size == 1 && s.graph.node(edge.editorFrom)?.editorType == "start"
            else -> false
        }
    }
    var insert by remember { mutableStateOf(wire != null) }
    val layout = settings.optString("nodeEditorElementLayout").takeIf { it in listOf("list", "compact") } ?: "double"
    val listLayout = layout == "list"
    val dense = layout == "compact"
    val fontScale = LocalDensity.current.fontScale.coerceAtLeast(1f)
    val list = rememberLazyListState()
    LaunchedEffect(query, group, usage) { list.scrollToItem(0) }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        // Include the favorite action and text padding when deciding whether two
        // cards fit. Large fonts and narrow side panels fall back to a readable row.
        val minCardWidth = (if (dense) 136.dp else 160.dp) * fontScale
        val columns = if (listLayout || maxWidth < minCardWidth * 2 + 32.dp) 1 else 2
        val shortPanel = maxHeight < 220.dp * fontScale
        LazyColumn(state = list, contentPadding = PaddingValues(8.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            item {
                Panel(Modifier.testTag("editor-library-filters"), contentPadding = PaddingValues(if (compact) 6.dp else 10.dp)) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                            Box(Modifier.weight(1f).testTag("editor-library-search-area")) {
                                Box(Modifier.fillMaxWidth(.8f)) { Search(s, query) { query = it } }
                            }
                            if (compact && (wire != null || shortPanel)) LiquidIconButton({ filters = !filters }, Modifier.size(32.dp), tonal = filters) {
                                TablerPillIcon(NativePillIcon.Adjustments, if (shortPanel) s.t("筛选与排序", "Filter and sort") else s.t("插入选项", "Insertion options"), Modifier.size(16.dp))
                            }
                        }
                        if (s.clipboard != null && s.insertAt != null) {
                            TextButton({ s.paste(s.insertAt); s.panel = null }) { Text(s.t("粘贴到此处", "Paste here"), maxLines = 1, softWrap = false) }
                        }
                        // Keep node choices visible on short landscape canvases and above the keyboard.
                        if (!shortPanel || filters) {
                            EditorChoiceRow(groups, group) { group = it }
                            EditorToolboxLayout(s, layout, usage)
                        }
                        if (!compact || filters) {
                            if (wire != null) ToggleRow(s.t("插入数据连线", "Insert into media wire"), insert,
                                s.endpoint(wire.editorFrom) + " → " + s.endpoint(wire.editorTo)) { insert = it }
                        }
                    }
                }
            }
            if (entries.isEmpty()) item { Text(s.t("没有匹配的节点，可更换类别或清空搜索", "No matches. Change category or clear the search.")) }
            items(entries.chunked(columns)) { row ->
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    row.forEach { entry ->
                        val favorite = entry.key in favorites
                        val add = { s.add(entry, if (insert && entry.category != "control") wire else null) }
                        val star: @Composable () -> Unit = {
                            LiquidIconButton({ s.favorite(entry.key) }, Modifier.size(32.dp)) {
                                FavoriteStar(favorite,
                                    if (favorite) s.t("取消收藏", "Unfavorite") else s.t("收藏", "Favorite"),
                                    modifier = Modifier.size(16.dp))
                            }
                        }
                        CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides 0.dp) {
                            AppSurface(onClick = add, modifier = Modifier.weight(1f).heightIn(min = 40.dp)
                                .testTag("editor-library-card"), shape = RoundedCornerShape(12.dp),
                                color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                                Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                                    Column(Modifier.weight(1f).padding(start = if (dense) 10.dp else 12.dp, end = 4.dp,
                                        top = 8.dp, bottom = 8.dp)) {
                                        EditorLibraryTitle(s.t(entry.zh, entry.en), dense)
                                        if (listLayout) Text(groups[entry.category] + " · " + entry.key,
                                            style = MaterialTheme.typography.bodySmall.copy(fontSize = 11.sp, lineHeight = 14.sp),
                                            color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    star()
                                }
                            }
                        }
                    }
                    if (columns == 2 && row.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun EditorLibraryTitle(title: String, dense: Boolean) {
    val style = MaterialTheme.typography.labelSmall.copy(fontSize = if (dense) 13.sp else 14.sp, lineHeight = 20.sp)
    val density = LocalDensity.current
    val measurer = rememberTextMeasurer()
    val height = remember(title, style, density) {
        val line = measurer.measure(title, style, maxLines = 1, softWrap = false)
        with(density) { ceil(maxOf(line.multiParagraph.height, line.size.height.toFloat())).toInt().toDp() }
    }
    // Some CJK fallback line metrics end on a fractional pixel at larger font scales.
    // Reserve the complete measured paragraph instead of rounding down its last row.
    Text(title, Modifier.heightIn(min = height).testTag("editor-library-title"), style = style,
        maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun EditorToolboxLayout(s: EditorSession, layout: String, usage: Boolean) {
    var sortMenu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        AppSurface(Modifier.testTag("editor-library-layout"), shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
            Row(Modifier.selectableGroup().padding(1.dp)) {
                listOf(
                    Triple("list", NativePillIcon.LayoutList, s.t("单列布局", "Single column layout")),
                    Triple("double", NativePillIcon.LayoutGrid, s.t("双列布局", "Two column layout")),
                    Triple("compact", NativePillIcon.GridDots, s.t("紧凑布局", "Compact layout")),
                ).forEach { (value, icon, label) ->
                    val selected = layout == value
                    Box(Modifier.size(32.dp).clip(CircleShape)
                        .background(if (selected) MaterialTheme.colorScheme.primaryContainer else androidx.compose.ui.graphics.Color.Transparent)
                        .selectable(selected, role = Role.RadioButton) { s.app.put("nodeEditorElementLayout", value) }
                        .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
                        TablerPillIcon(icon, null, Modifier.size(16.dp), tint = if (selected) MaterialTheme.colorScheme.onPrimaryContainer
                            else MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
        Spacer(Modifier.weight(1f))
        Box {
            LiquidIconButton({ sortMenu = true }, Modifier.size(36.dp).semantics {
                stateDescription = if (usage) s.t("按使用次数排序", "Sort by frequency") else s.t("按名称排序", "Sort by name")
            }) { TablerPillIcon(NativePillIcon.SortDescending, s.t("排序", "Sort"), Modifier.size(16.dp)) }
            GlassDropdownMenu(sortMenu, { sortMenu = false }) {
                listOf(false to s.t("按名称排序", "Sort by name"), true to s.t("按使用次数排序", "Sort by frequency"))
                    .forEach { (frequency, label) ->
                        AppMenuItem({ Text(label, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) }, {
                            s.app.put("editorSort", if (frequency) "usage" else "name")
                            sortMenu = false
                        }, selected = usage == frequency)
                    }
            }
        }
    }
}

internal fun EditorSession.endpoint(id: String): String {
    val index = graph.nodes.indexOfFirst { it.editorId == id }
    return if (index < 0) id else "${index + 1}. ${title(graph.nodes[index])}"
}

@Composable
internal fun EditorPreview(s: EditorSession, readOnly: Boolean = false) {
    val graph = s.graph
    var query by remember { mutableStateOf("") }
    var category by remember { mutableStateOf("nodes") }
    val groups = linkedMapOf(
        "nodes" to s.t("节点", "Nodes") + " (${graph.nodes.size})",
        "edges" to s.t("连线", "Wires") + " (${graph.edges.size})",
        "blocks" to s.t("逻辑块", "Blocks") + " (${graph.blocks.size})",
        "json" to "JSON",
    )
    val list = when (category) {
        "nodes" -> graph.nodes
        "blocks" -> graph.blocks
        "edges" -> graph.edges
        else -> emptyList()
    }
    val failure = remember(graph, s.item.kind) { graphValidationError(graph.document(), s.item.kind) }
    val visible = list.mapIndexedNotNull { index, row ->
        val title = when (category) {
            "nodes" -> s.title(row)
            "blocks" -> s.blockName(row)
            else -> s.endpoint(row.editorFrom) + " → " + s.endpoint(row.editorTo)
        }
        if (!title.contains(query.trim(), true) && !row.toString().contains(query.trim(), true)) null
        else Triple(index, row, title)
    }
    val state = rememberLazyListState()
    LaunchedEffect(query, category) { state.scrollToItem(0) }
    LazyColumn(state = state, contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        item {
            Panel {
                Text(failure ?: s.t("图结构检查通过", "Graph structure is valid"),
                    color = if (failure == null) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error)
                EditorChoiceRow(groups, category) { category = it }
                if (category != "json") Search(s, query) { query = it }
            }
        }
        if (category == "json") item { EditorJson(graph.document()) }
        else if (visible.isEmpty()) item { Text(s.t("没有匹配的项目", "No matching items")) }
        itemsIndexed(visible) { _, (index, row, title) ->
            var expanded by remember(category, row.editorId) { mutableStateOf(false) }
            Panel {
                val info = when (category) {
                    "nodes" -> row.editorKey + " · " + s.t("${row.editorParams.length()} 项参数", "${row.editorParams.length()} parameters")
                    "blocks" -> row.childIds.joinToString { s.endpoint(it) }
                    else -> if (row.editorKind == "control") s.t("逻辑控制流", "Control flow") else s.t("媒体数据流", "Media flow")
                }
                SettingRow("${index + 1}. $title", info, { expanded = !expanded }) {
                    TablerPillIcon(if (expanded) NativePillIcon.ChevronUp else NativePillIcon.ChevronDown, s.t("明细", "Details"))
                }
                if (expanded) EditorJson(row)
                if (!readOnly) Row(Modifier.horizontalScroll(rememberScrollState())) {
                    TextButton({
                        when (category) {
                            "nodes" -> s.focus(row)
                            "blocks" -> { s.pickBlock(row.editorId); s.view.lookAt(row.editorFrame(true).center) }
                            else -> {
                                s.pickEdge(row.editorId)
                                s.graph.node(row.editorFrom)?.let { s.view.lookAt(it.editorFrame().center) }
                            }
                        }
                        s.panel = null
                    }) { Text(s.t("定位", "Locate"), maxLines = 1, softWrap = false) }
                    TextButton({
                        when (category) {
                            "nodes" -> { s.cancelMode(); s.select(row.editorId) }
                            "blocks" -> s.pickBlock(row.editorId)
                            else -> s.pickEdge(row.editorId)
                        }
                        s.panel = EditorPanel.Properties
                    }) { Text(s.t("属性", "Properties"), maxLines = 1, softWrap = false) }
                    if (category == "nodes" && row.editorId !in graph.hidden) {
                        TextButton({ s.selecting = true; s.select(row.editorId, true) }) {
                            Text(if (row.editorId in s.selected) s.t("取消选择", "Deselect") else s.t("选中", "Select"),
                                maxLines = 1, softWrap = false)
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun EditorJson(row: JSONObject) {
    SelectionContainer {
        Text(remember(row) { row.toString(2) }, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace)
    }
}

internal fun EditorSession.portTitle(port: EditorPort) = when (port) {
    EditorPort.In -> t("媒体输入", "Media input")
    EditorPort.Out -> t("媒体输出", "Media output")
    EditorPort.Enable -> t("逻辑输入", "Control input")
    EditorPort.Status -> t("逻辑输出", "Control output")
}

@Composable
internal fun ConnectBrowser(s: EditorSession) {
    val first = s.pending ?: return
    val opposite = EditorPort.entries.first { it.input != first.port.input && it.kind == first.port.kind }
    val all = s.graph.nodes.filter { it.editorId != first.id && s.ports.canUse(it, opposite) }
    LazyColumn(contentPadding = PaddingValues(12.dp)) {
        item { Text(s.endpoint(first.id) + " · " + s.portTitle(first.port), style = MaterialTheme.typography.titleMedium) }
        if (all.isEmpty()) item { Text(s.t("请先添加有匹配端口的节点", "Add a node with a matching port first.")) }
        items(all) { candidate ->
            SettingRow(s.endpoint(candidate.editorId), s.portTitle(opposite), { s.portTap(WireEnd(candidate.editorId, opposite)) })
        }
    }
}
