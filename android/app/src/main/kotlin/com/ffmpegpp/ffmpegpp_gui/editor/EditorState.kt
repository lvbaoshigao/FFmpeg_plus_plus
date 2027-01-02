package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.min
import kotlin.math.round

internal fun JSONObject.nodeGridStyle(): String = when (optString("nodeGridStyle")) {
    "lines" -> "lines"
    "none" -> "none"
    else -> "dots"
}

/** Use one anchor for the entire selection. Free dragging preserves fractional coordinates. */
internal fun editorDragDelta(anchor: Offset?, raw: Offset, snap: Boolean): Offset {
    if (!snap || anchor == null) return raw
    val end = anchor + raw
    return Offset(round(end.x / GridStep) * GridStep, round(end.y / GridStep) * GridStep) - anchor
}

internal enum class EditorPanel { Tools, Options, Properties, Preview, Align, Connect, Save, Reset, Recovery, Delete }
internal data class WireEnd(val id: String, val port: EditorPort)
internal data class EditorEntry(val key: String, val zh: String, val en: String, val defaults: JSONObject = JSONObject()) {
    val category get() = when {
        key.startsWith("gate:") || key.startsWith("block:") || key == "start" || key == "output" -> "control"
        key.startsWith("plugin:") -> "plugin"
        key == "concatMedia" || key == "imageToVideo" -> "container"
        key.startsWith("image") -> "image"
        key.startsWith("audio") -> "audio"
        key.startsWith("media") || key == "metadataStrip" -> "generic"
        else -> "video"
    }
}

internal class EditorCatalog(specs: List<NodeSpec>) {
    val entries = specs.map { spec ->
        val plugin = spec.defaults.optJSONObject("_plugin")
        val name = if (plugin == null) spec.type else "plugin:${plugin.optString("id")}/${plugin.optString("node")}"
        EditorEntry(name, spec.zh, spec.en, spec.defaults)
    } + listOf(
        EditorEntry("gate:and", "与门", "AND"), EditorEntry("gate:or", "或门", "OR"),
        EditorEntry("gate:not", "非门", "NOT"), EditorEntry("gate:nand", "与非门", "NAND"),
        EditorEntry("gate:nor", "或非门", "NOR"), EditorEntry("gate:xor", "异或门", "XOR"),
        EditorEntry("gate:xnor", "同或门", "XNOR"), EditorEntry("gate:const1", "恒 1", "Constant 1"),
        EditorEntry("gate:const0", "恒 0", "Constant 0"), EditorEntry("gate:random", "随机门", "Random"),
        EditorEntry("gate:timeTrigger", "时间触发器", "Time trigger"),
        EditorEntry("gate:filenameMatch", "文件名匹配", "File name match"),
        EditorEntry("gate:extensionMatch", "扩展名匹配", "Extension match"),
        EditorEntry("block:loop", "循环", "Loop"), EditorEntry("block:selectiveLoop", "选择性循环", "Selective loop"),
        EditorEntry("block:group", "分组", "Group"), EditorEntry("block:condition", "条件", "Condition"),
    )
    val byKey = entries.associateBy { it.key }
    val ports = EditorPorts(entries.mapNotNull { entry ->
        entry.defaults.optJSONObject("_plugin")?.optJSONObject("snapshot")?.let { entry.key to it }
    }.toMap(), byKey.keys)
}

internal fun JSONObject.editorFrame(block: Boolean = false): Rect {
    val width = if (block) optDouble("width", 240.0).toFloat().coerceAtLeast(CardWidth) else CardWidth
    val height = when {
        !block -> CardHeight
        editorCollapsed -> BlockBar
        else -> optDouble("height", 180.0).toFloat().coerceAtLeast(BlockBar)
    }
    return Rect(Offset(editorX, editorY), Size(width, height))
}

internal class EditorViewport {
    var zoom by mutableFloatStateOf(1f)
        private set
    var pan by mutableStateOf(Offset.Zero)
        private set
    var size by mutableStateOf(Size.Zero)
        private set
    private var fitted = true
    val center get() = Offset(size.width / 2, size.height / 2)
    fun screen(point: Offset) = point * zoom + pan
    fun world(point: Offset) = (point - pan) / zoom
    // Refit on rotation or pane changes only if the user was viewing the full graph.
    // Panning, pinching or locating a node establishes a manual camera instead.
    fun resize(next: Size, graph: EditorGraph, hideLogic: Boolean = false) {
        if (next.isEmpty() || next == size) return
        val anchor = world(center)
        size = next
        if (fitted) fit(graph, hideLogic) else lookAt(anchor)
    }
    fun moveBy(delta: Offset) {
        fitted = false
        pan += delta
    }
    fun transform(focus: Offset, factor: Float, shift: Offset = Offset.Zero) {
        fitted = false
        val anchor = world(focus)
        zoom = (zoom * factor).coerceIn(.08f, 3f)
        pan = focus + shift - anchor * zoom
    }
    fun lookAt(point: Offset, scale: Float = zoom) {
        fitted = false
        zoom = scale.coerceIn(.08f, 3f)
        pan = center - point * zoom
    }
    fun fit(graph: EditorGraph, hideLogic: Boolean = false) {
        val hidden = graph.hiddenIds(hideLogic)
        val frames = graph.nodes.filterNot { it.editorId in hidden }.map { it.editorFrame() } + graph.blocks.map { it.editorFrame(true) }
        if (frames.isEmpty()) {
            lookAt(Offset.Zero, 1f)
            fitted = true
            return
        }
        val bounds = Rect(frames.minOf { it.left }, frames.minOf { it.top }, frames.maxOf { it.right }, frames.maxOf { it.bottom })
        // Keep the graph clear of the floating header, zoom pill, node tools and dock.
        val availableWidth = maxOf(1f, size.width - 96f)
        val availableHeight = maxOf(1f, size.height - 112f)
        val scale = min(availableWidth / bounds.width, availableHeight / bounds.height)
        lookAt(bounds.center, scale.coerceAtMost(1.15f))
        fitted = true
    }
}

internal class EditorSession(
    val app: MobileApp,
    val item: MediaItem,
    val template: Boolean,
    val container: Boolean,
    val catalog: EditorCatalog,
) {
    private val history = EditorHistory(EditorGraph.open(item.graph, if (template) "" else item.kind))
    var graph by mutableStateOf(history.current)
        private set
    val view = EditorViewport()
    val ports = catalog.ports
    val batches = if (!template && !container && item.id in app.selected) app.selected.toList().distinct() else emptyList()
    var batch by mutableStateOf(batches.size > 1)
    val targets get() = if (batch) batches else listOf(item.id)
    var selected by mutableStateOf(emptySet<String>())
    var blockId by mutableStateOf("")
    var edgeId by mutableStateOf("")
    var panel by mutableStateOf<EditorPanel?>(null)
    var pending by mutableStateOf<WireEnd?>(null)
    var selecting by mutableStateOf(false)
    var blockType by mutableStateOf("")
    var hideLogic by mutableStateOf(false)
    var probe by mutableStateOf(false)
    var clipboard by mutableStateOf<EditorGraph?>(null)
    private var pasteRound = 0
    var insertAt by mutableStateOf<Offset?>(null)
    var recovery by mutableStateOf<JSONObject?>(null)
    var revision by mutableStateOf(0)
        private set
    var checkpoint by mutableStateOf(0)
        private set
    // Reading revision subscribes the toolbar even when a graph edit does not change the title or selection.
    val canUndo get() = revision > 0 && history.canUndo
    val canRedo get() = revision > 0 && history.canRedo
    val node get() = selected.singleOrNull()?.let(graph::node)
    val block get() = graph.block(blockId)
    val edge get() = graph.edge(edgeId)
    val hasSelection get() = selected.isNotEmpty() || blockId.isNotEmpty() || edgeId.isNotEmpty()
    fun t(zh: String, en: String) = app.t(zh, en)
    fun title(node: JSONObject): String {
        val named = node.editorParams.optString("node_name").trim()
        if (named.isNotEmpty()) return named
        val spec = catalog.byKey[node.editorKey]
        return if (spec != null) t(spec.zh, spec.en) else node.editorPlugin?.optJSONObject("snapshot")
            ?.optString("name")?.takeIf { it.isNotBlank() } ?: node.editorKey
    }
    fun blockName(block: JSONObject): String {
        val entry = catalog.byKey["block:${block.editorType}"]
        val title = entry?.let { t(it.zh, it.en) } ?: block.editorType
        val suffix = when (block.editorType) {
            "loop", "selectiveLoop" -> " ×${block.editorParams.editorCount()}"
            "condition" -> " · ${block.editorParams.optString("condValue")}"
            else -> " (${block.childIds.size})"
        }
        return listOf(block.optString("name"), title + suffix).filter { it.isNotBlank() }.joinToString(" · ")
    }
    fun clear() {
        selected = emptySet()
        blockId = ""
        edgeId = ""
        pending = null
    }
    fun cancelMode() {
        clear()
        selecting = false
        blockType = ""
        probe = false
    }
    fun select(id: String, multiple: Boolean = selecting) {
        val old = selected
        clear()
        selected = when {
            !multiple -> setOf(id)
            id in old -> old - id
            else -> old + id
        }
    }
    fun toggleProbe(enabled: Boolean) {
        cancelMode()
        probe = enabled
    }
    fun toggleLogic(hidden: Boolean) {
        hideLogic = hidden
        if (hidden) {
            selected = selected - graph.hiddenIds(true)
            if (edge?.editorKind == "control") edgeId = ""
            if (pending?.port?.control == true) pending = null
        }
    }
    fun selectAll() {
        clear()
        selecting = true
        selected = graph.nodes.map { it.editorId }.toSet() - graph.hiddenIds(hideLogic)
    }
    fun focus(node: JSONObject) {
        val collapsed = graph.blocks.firstOrNull { it.editorCollapsed && node.editorId in it.childIds }
        cancelMode()
        if (node.editorGate.isNotBlank()) hideLogic = false
        if (collapsed == null) select(node.editorId) else blockId = collapsed.editorId
        view.lookAt(collapsed?.editorFrame(true)?.center ?: node.editorFrame().center, 1f)
        panel = null
    }
    fun pickBlock(id: String) {
        cancelMode()
        blockId = id
    }
    fun pickEdge(id: String) {
        cancelMode()
        edgeId = id
        if (edge?.editorKind == "control") hideLogic = false
    }
    fun applyCurrent() {
        val document = graph.document()
        if (template) app.library.updateTemplate(document) else app.applyGraph(document, targets)
    }
    private fun publish() {
        graph = history.current
        revision++
        val visible = graph.nodes.map { it.editorId }.toSet() - graph.hiddenIds(hideLogic)
        selected = selected.intersect(visible)
        if (block == null) blockId = ""
        if (edge == null) edgeId = ""
        pending = null
        applyCurrent()
    }
    fun edit(change: EditorGraph.() -> Unit): Boolean {
        try { history.edit(change) } catch (e: EditorProblem) {
            app.toast(t(e.zh, e.en))
            return false
        }
        publish()
        return true
    }
    fun undo() {
        if (!canUndo) return
        history.undo()
        cancelMode()
        publish()
    }
    fun redo() {
        if (!canRedo) return
        history.redo()
        cancelMode()
        publish()
    }
    fun restore(document: JSONObject) {
        history.replace(EditorGraph.read(document))
        cancelMode()
        publish()
        view.fit(graph, hideLogic)
    }
    fun saved() { checkpoint = revision }
    fun finishDrag(ids: Set<String>, delta: Offset) {
        if (ids.isEmpty() || delta == Offset.Zero) return
        var joined = emptyMap<String, String>()
        if (!edit { joined = dropNodes(ids, delta.x, delta.y) } || joined.isEmpty()) return
        val names = joined.values.distinct().mapNotNull(graph::block).map(::blockName).distinct()
            .joinToString(t("、", ", "))
        val count = joined.size
        val label = if (count == 1) "1 node" else "$count nodes"
        app.toast(t("已将 $count 个节点加入「$names」，可撤销", "Added $label to $names. You can undo this."))
    }
    fun copySelected() {
        if (selected.isEmpty()) return
        clipboard = graph.selection(selected)
        pasteRound = 0
        app.toast(t("已复制 ${selected.size} 个节点", "Copied ${selected.size} nodes"))
    }
    fun paste(point: Offset? = null) {
        val clip = clipboard ?: return
        if (clip.nodes.isEmpty()) return
        val delta = if (point == null) ++pasteRound * GridStep else 0f
        val dx = point?.let { it.x - clip.nodes.minOf { n -> n.editorX } } ?: delta
        val dy = point?.let { it.y - clip.nodes.minOf { n -> n.editorY } } ?: delta
        var ids = emptySet<String>()
        if (edit { ids = paste(clip, dx, dy) }) {
            cancelMode()
            if (clip.nodes.any { it.editorGate.isNotBlank() }) hideLogic = false
            selected = ids
            track(clip.nodes.map { it.editorKey })
            view.lookAt(graph.node(ids.first())!!.editorFrame().center)
        }
    }
    fun deleteSelection() {
        val chosen = selected
        if (hasSelection) edit {
            when {
                edgeId.isNotEmpty() -> edges.removeAll { it.editorId == edgeId }
                blockId.isNotEmpty() -> blocks.removeAll { it.editorId == blockId }
                else -> remove(chosen)
            }
        }
        cancelMode()
        panel = null
    }
    fun portTap(end: WireEnd) {
        val first = pending
        if (first == null || first.port.input == end.port.input) {
            clear()
            if (first != end) pending = end
            return
        }
        if (first.port.kind != end.port.kind) {
            app.toast(t("媒体与控制端口不能互连", "Media and control ports cannot connect"))
            return
        }
        val from = if (first.port.input) end else first
        val to = if (first.port.input) first else end
        if (edit { connect(from.id, to.id, from.port.kind, ports) }) {
            panel = null
            select(to.id, false)
        }
    }
    fun tools(point: Offset? = null) {
        insertAt = point
        panel = EditorPanel.Tools
    }
    fun add(entry: EditorEntry, wire: JSONObject?) {
        val key = entry.key
        if (key.startsWith("block:")) {
            blockType = key.substringAfter(':')
            panel = null
            if (selected.any { graph.node(it)?.editorMovableIntoBlock == true }) finishBlock() else {
                clear()
                selecting = true
            }
            return
        }
        val isGate = key.startsWith("gate:")
        val type = when {
            isGate -> "start"
            key.startsWith("plugin:") -> "plugin"
            else -> key
        }
        val params = JSONObject(entry.defaults.toString())
        if (isGate && key == "gate:timeTrigger") params.put("tt_start", "09:00")
        if (type == "start" && !isGate && !template) params.put("file_media_type", item.kind)
        if (container && type !in listOf("start", "output")) params.put("container_file_select", "all")
        val origin = wire?.let { graph.node(it.editorFrom) }
        val point = insertAt ?: view.world(view.center)
        var at = origin?.let { Offset(it.editorX + 280f, it.editorY) } ?: point - Offset(CardWidth / 2, CardHeight / 2)
        if (origin == null) {
            val existing = graph.nodes.map { it.editorFrame() }
            // A very large imported coordinate may not advance by 140 in Float precision.
            for (attempt in 0..existing.size) {
                if (existing.none { it.overlaps(Rect(at, Size(CardWidth, CardHeight))) }) break
                at += Offset(0f, 140f)
            }
        }
        var id = ""
        if (edit {
            val added = add(type, params, at.x, at.y, if (isGate) key.substringAfter(':') else "")
            id = added.editorId
            if (wire != null) insert(wire.editorId, added, ports)
        }) {
            if (isGate) hideLogic = false
            track(listOf(key))
            cancelMode()
            select(id)
            panel = null
            if (wire == null) view.lookAt(graph.node(id)!!.editorFrame().center, view.zoom.coerceAtLeast(.8f)) else view.fit(graph, hideLogic)
        }
    }
    fun finishBlock() {
        var id = ""
        if (edit { id = addBlock(blockType, selected) }) {
            track(listOf("block:$blockType"))
            pickBlock(id)
            panel = EditorPanel.Properties
        }
    }
    fun favorite(key: String) {
        val favorites = app.settings.optJSONArray("favoriteNodeTypes").editorStrings().toMutableList()
        if (!favorites.remove(key)) favorites.add(key)
        app.put("favoriteNodeTypes", JSONArray(favorites))
    }
    private fun track(keys: List<String>) {
        val recent = app.settings.optJSONArray("recentNodeTypes").editorStrings()
        val counts = app.settings.optJSONObject("nodeUsageCount")?.let { JSONObject(it.toString()) } ?: JSONObject()
        keys.forEach { key -> counts.put(key, counts.optLong(key).coerceIn(0, 1L shl 53) + 1) }
        app.put("nodeUsageCount", counts)
        app.put("recentNodeTypes", JSONArray((keys.asReversed() + recent).distinct().take(6)))
    }
}

internal fun JSONObject.editorCount(): Int = if (optString("countMode") == "range") {
    val from = optInt("from", 1).toLong()
    val to = optInt("to", 10).toLong()
    ((to - from) / optInt("step", 1).coerceAtLeast(1) + 1).coerceIn(1, 10000).toInt()
} else optInt("count", 10).coerceIn(1, 10000)
