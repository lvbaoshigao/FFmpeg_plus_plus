package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID
import kotlin.math.max

// All geometry is in logical canvas units, independent of display density and zoom.
internal const val CardWidth = 200f
internal const val CardHeight = 108f
internal const val BlockBar = 48f
internal const val GridStep = 40f
internal val JSONObject.editorId: String get() = optString("id")
internal val JSONObject.editorType: String get() = optString("type")
internal val JSONObject.editorGate: String get() = if (editorType == "plugin") "" else
    (opt("gate") as? String ?: opt("gateType") as? String).orEmpty()
internal val JSONObject.editorParams: JSONObject get() = optJSONObject("params") ?: JSONObject()
internal val JSONObject.editorFrom: String get() = optString("from")
internal val JSONObject.editorTo: String get() = optString("to")
internal val JSONObject.editorKind: String get() = optString("kind", "data")
internal val JSONObject.editorX: Float get() = optDouble("x", 0.0).toFloat().takeIf { it.isFinite() } ?: 0f
internal val JSONObject.editorY: Float get() = optDouble("y", 0.0).toFloat().takeIf { it.isFinite() } ?: 0f
internal fun JSONArray?.editorStrings(): List<String> = if (this == null) emptyList() else
    (0 until length()).mapNotNull { opt(it) as? String }
internal val JSONObject.childIds: List<String> get() = optJSONArray("childNodeIds").editorStrings()
internal val JSONObject.editorCollapsed: Boolean get() = editorParams.optBoolean("collapsed")
internal val JSONObject.editorPlugin: JSONObject? get() = editorParams.optJSONObject("_plugin")
internal val JSONObject.editorKey: String get() = when {
    editorGate.isNotEmpty() -> "gate:$editorGate"
    editorType == "plugin" -> editorPlugin?.let { "plugin:${it.optString("id")}/${it.optString("node")}" } ?: "plugin"
    else -> editorType
}
internal val JSONObject.editorMovableIntoBlock: Boolean get() =
    editorType != "start" && editorType != "output" && editorGate.isEmpty()

private fun newId() = UUID.randomUUID().toString()
private fun JSONObject.cloneRecord() = JSONObject(toString())
private fun JSONObject.records(key: String): MutableList<JSONObject> {
    val array = optJSONArray(key) ?: return mutableListOf()
    return (0 until array.length()).mapNotNullTo(mutableListOf()) { array.optJSONObject(it) }
}
private fun JSONObject.at(x: Float, y: Float): JSONObject = put("x", x.toDouble()).put("y", y.toDouble())

internal val editorGateInputs = mapOf(
    "and" to 2, "or" to 2, "not" to 1, "nand" to 2, "nor" to 2, "xor" to 2, "xnor" to 2,
    "const1" to 0, "const0" to 0, "timeTrigger" to 0, "random" to 0,
    "filenameMatch" to 0, "extensionMatch" to 0,
)
internal val editorBlockTypes = listOf("loop", "selectiveLoop", "group", "condition")
private val media = setOf("video", "audio", "image")
private val generic = mapOf(
    "metadataStrip" to media, "mediaCompress" to media, "mediaConvert" to media,
    "mediaScale" to media - "audio", "mediaCrop" to media - "audio", "mediaRotate" to media - "audio",
    "mediaColor" to media - "audio", "mediaSharpen" to media - "audio", "mediaOverlay" to setOf("video"),
)

internal enum class EditorPort(val input: Boolean, val control: Boolean) {
    In(true, false), Out(false, false), Enable(true, true), Status(false, true);
    val kind: String get() = if (control) "control" else "data"
}

/** The enabled catalog supplies plugin rules. A file's snapshot is display data only. */
internal class EditorPorts(
    private val plugins: Map<String, JSONObject> = emptyMap(),
    private val knownTypes: Set<String>? = null,
) {
    fun canUse(node: JSONObject, port: EditorPort): Boolean {
        val gate = node.editorGate
        if (gate.isNotEmpty()) return port.control && gate in editorGateInputs &&
            (!port.input || editorGateInputs.getValue(gate) > 0)
        val type = node.editorType
        if (type == "plugin") {
            val def = plugins[node.editorKey] ?: return false
            return if (port.control) def.optBoolean("IsLogic")
            else def.optJSONObject("IO")?.optInt(if (port.input) "inputs" else "outputs", 1) != 0
        }
        if (type == "unknown" || (knownTypes != null && type !in knownTypes)) return false
        return when (port) {
            EditorPort.Out -> type != "output"
            else -> type != "start"
        }
    }

    private fun category(node: JSONObject) = when {
        node.editorGate.isNotEmpty() -> "control"
        node.editorType == "start" -> "source"
        node.editorType == "output" -> "output"
        else -> plugins[node.editorKey]?.optString("category", "transform") ?: "transform"
    }

    fun denied(node: JSONObject, direction: String, peer: JSONObject): Boolean {
        val rules = plugins[node.editorKey]?.optJSONObject("connection_rules")?.optJSONObject(direction)
            ?: return false
        return rules.records("deny").any { selector ->
            when {
                selector.has("builtin_type") -> peer.editorGate.isEmpty() && peer.editorType == selector.optString("builtin_type")
                selector.has("plugin_id") -> peer.editorKey == "plugin:${selector.optString("plugin_id")}/${selector.optString("node_id")}"
                else -> category(peer) == selector.optString("category")
            }
        }
    }

    fun inputs(node: JSONObject): Set<String> {
        val type = node.editorType
        return when {
            type == "plugin" -> plugins[node.editorKey]?.optJSONArray("input_types").editorStrings()
                .toSet().ifEmpty { media }
            type in generic -> node.editorParams.optString("media_type").takeIf { it in media }
                ?.let { setOf(it) } ?: generic.getValue(type)
            type == "concatMedia" -> setOf("audio", "video")
            type == "output" -> media
            type == "start" -> emptySet()
            type.startsWith("image") -> setOf("image")
            type.startsWith("audio") -> setOf("audio")
            else -> setOf("video")
        }
    }

    fun output(node: JSONObject): String? = when (node.editorType) {
        "start" -> node.editorParams.optString("file_media_type").takeIf { it in media }
        "output" -> null
        "plugin" -> plugins[node.editorKey]?.optString("output_type")?.takeIf { it in media }
        "extractAudio" -> "audio"
        "frame", "audioSpectrum", "audioWaveform" -> "image"
        "imageToVideo", "concatMedia" -> "video"
        else -> inputs(node).singleOrNull()
    }
}

internal class EditorProblem(val zh: String, val en: String) : IllegalArgumentException(en)

/** Mutable only while building a new history entry. Never mutate a published JSON object. */
internal class EditorGraph private constructor(private val root: JSONObject) {
    val nodes = root.records("nodes")
    val edges = root.records("connections")
    val blocks = root.records("logicBlocks")
    val hidden get() = blocks.filter { it.editorCollapsed }.flatMap { it.childIds }.toSet()
    fun node(id: String) = nodes.firstOrNull { it.editorId == id }
    fun block(id: String) = blocks.firstOrNull { it.editorId == id }
    fun edge(id: String) = edges.firstOrNull { it.editorId == id }

    fun document(): JSONObject {
        val doc = JSONObject()
        root.keys().forEach { key -> if (key !in listOf("nodes", "connections", "logicBlocks")) doc.put(key, root.opt(key)) }
        doc.put("nodes", JSONArray(nodes)).put("connections", JSONArray(edges))
        if (blocks.isNotEmpty() || root.has("logicBlocks")) doc.put("logicBlocks", JSONArray(blocks))
        return doc
    }

    fun copy() = read(document())

    fun renameDocument(name: String) { root.put("name", name) }

    companion object {
        fun read(document: JSONObject) = EditorGraph(document.cloneRecord())

        fun open(document: JSONObject, kind: String): EditorGraph {
            val graph = read(document)
            if (graph.nodes.isEmpty() && graph.edges.isEmpty() && graph.blocks.isEmpty()) {
                val start = graph.add("start", JSONObject(), 0f, 0f)
                val output = graph.add("output", JSONObject(), 300f, 0f)
                graph.connect(start.editorId, output.editorId, "data", EditorPorts())
            }
            if (kind in media) graph.nodes.filter { it.editorType == "start" && it.editorGate.isEmpty() }.forEach {
                it.put("params", it.editorParams.put("file_media_type", kind))
            }
            return graph
        }
    }

    fun add(type: String, defaults: JSONObject, x: Float, y: Float, gate: String = ""): JSONObject {
        val node = JSONObject().put("id", newId()).put("type", type).put("params", defaults.cloneRecord()).at(x, y)
        if (gate.isNotEmpty()) node.put("gate", gate)
        nodes.add(node)
        return node
    }

    private fun reaches(start: String, end: String): Boolean {
        val adjacent = edges.groupBy { it.editorFrom }
        val pending = ArrayDeque(listOf(start))
        val visited = mutableSetOf<String>()
        while (pending.isNotEmpty()) {
            val id = pending.removeLast()
            if (id == end) return true
            if (visited.add(id)) adjacent[id]?.forEach { pending.addLast(it.editorTo) }
        }
        return false
    }

    fun connect(from: String, to: String, kind: String, ports: EditorPorts) {
        val src = node(from)
        val dst = node(to)
        if (src == null || dst == null) throw EditorProblem("端点不存在", "Missing endpoint")
        if (from == to) throw EditorProblem("不能连接自身", "Cannot connect a node to itself")
        val control = kind == "control"
        if (kind !in listOf("data", "control") ||
            !ports.canUse(src, if (control) EditorPort.Status else EditorPort.Out) ||
            !ports.canUse(dst, if (control) EditorPort.Enable else EditorPort.In)
        ) throw EditorProblem("端口类型不匹配", "Incompatible ports")
        if (ports.denied(src, "downstream", dst) || ports.denied(dst, "upstream", src))
            throw EditorProblem("插件不允许此连接", "Connection denied by plugin")
        val incoming = edges.filter { it.editorTo == to && it.editorKind == kind }
        if (incoming.any { it.editorFrom == from }) throw EditorProblem("已连接", "Already connected")
        if (!control && incoming.isNotEmpty()) throw EditorProblem("已有数据输入，请先断开原连线", "Disconnect the existing media input first")
        if (control && dst.editorGate.isNotEmpty() && incoming.size >= editorGateInputs.getValue(dst.editorGate))
            throw EditorProblem("逻辑门输入端已满", "All gate inputs are in use")
        if (reaches(to, from)) throw EditorProblem("此连接会形成环路", "Connection would create a cycle")
        if (!control) {
            val accepts = ports.inputs(dst)
            val sends = ports.output(src)
            if (sends != null && sends !in accepts)
                throw EditorProblem("无法连接 $sends 到 ${accepts.joinToString("/")}", "Cannot connect $sends to ${accepts.joinToString("/")}")
            if (src.editorType == "start" && sends == null) {
                var possible = accepts
                edges.filter { it.editorFrom == from && it.editorKind == "data" }.forEach { edge ->
                    node(edge.editorTo)?.let { possible = possible intersect ports.inputs(it) }
                }
                if (possible.isEmpty()) throw EditorProblem("源文件分支需要相同的媒体类型", "Branches require incompatible input types")
                possible.singleOrNull()?.let { src.put("params", src.editorParams.put("file_media_type", it)) }
            }
            if (dst.editorType in generic && dst.editorParams.optString("media_type") !in media) {
                val inferred = sends ?: accepts.singleOrNull()
                if (inferred != null) dst.put("params", dst.editorParams.put("media_type", inferred))
            }
        }
        val edge = JSONObject().put("id", newId()).put("from", from).put("to", to)
        if (control) edge.put("kind", "control")
        edges.add(edge)
    }

    /** Insert atomically into an existing data wire, keeping its original metadata on the downstream segment. */
    fun insert(edgeId: String, added: JSONObject, ports: EditorPorts) {
        val edge = edge(edgeId) ?: throw EditorProblem("连线不存在", "Missing wire")
        if (edge.editorKind != "data" || edge.has("fromPort") || edge.has("toPort"))
            throw EditorProblem("仅能插入普通数据连线", "Select a standard data wire")
        edges.remove(edge)
        connect(edge.editorFrom, added.editorId, "data", ports)
        connect(added.editorId, edge.editorTo, "data", ports)
        edges.removeAt(edges.lastIndex)
        edges.add(edge.put("from", added.editorId))
        val target = node(edge.editorTo) ?: return
        val shift = added.editorX + CardWidth + 80f - target.editorX
        if (shift > 0f) move(nodes.filter { it !== added && it.editorX >= target.editorX }.map { it.editorId }.toSet(), shift, 0f)
    }

    fun remove(ids: Set<String>) {
        nodes.removeAll { it.editorId in ids }
        edges.removeAll { it.editorFrom in ids || it.editorTo in ids }
        blocks.removeAll { block ->
            val remaining = block.childIds.filterNot { it in ids }
            block.put("childNodeIds", JSONArray(remaining))
            if (block.editorType == "selectiveLoop" && block.editorParams.has("selections")) {
                val keep = block.editorParams.records("selections").filterNot { it.optString("nodeId") in ids }
                block.editorParams.put("selections", JSONArray(keep))
            }
            remaining.isEmpty()
        }
        reframe()
    }

    fun selection(ids: Set<String>): EditorGraph {
        val selected = JSONObject().put("nodes", JSONArray(nodes.filter { it.editorId in ids }))
            .put("connections", JSONArray(edges.filter { it.editorFrom in ids && it.editorTo in ids }))
            .put("logicBlocks", JSONArray(blocks.filter { it.childIds.isNotEmpty() && ids.containsAll(it.childIds) }))
        return read(selected)
    }

    fun paste(clip: EditorGraph, dx: Float, dy: Float): Set<String> {
        val ids = clip.nodes.associate { it.editorId to newId() }
        clip.nodes.forEach { nodes.add(it.cloneRecord().put("id", ids.getValue(it.editorId)).at(it.editorX + dx, it.editorY + dy)) }
        clip.edges.forEach {
            edges.add(it.cloneRecord().put("id", newId()).put("from", ids.getValue(it.editorFrom)).put("to", ids.getValue(it.editorTo)))
        }
        clip.blocks.forEach { original ->
            val block = original.cloneRecord().put("id", newId())
            block.put("childNodeIds", JSONArray(original.childIds.map { ids.getValue(it) }))
            if (block.editorType in editorBlockTypes) block.editorParams.records("selections").forEach { record ->
                ids[record.optString("nodeId")]?.let { record.put("nodeId", it) }
            }
            blocks.add(block)
        }
        reframe()
        return ids.values.toSet()
    }

    fun addBlock(type: String, ids: Set<String>): String {
        val children = nodes.filter { it.editorId in ids && it.editorMovableIntoBlock }.map { it.editorId }
        if (children.isEmpty()) throw EditorProblem("请先选择处理节点", "Select processing nodes first")
        if (blocks.any { block -> block.childIds.any { it in children } })
            throw EditorProblem("选中的节点已属于其他逻辑块", "A selected node already belongs to a block")
        val params = when (type) {
            "loop", "selectiveLoop" -> JSONObject().put("countMode", "count").put("count", 10).apply {
                if (type == "selectiveLoop") put("mode", "all")
            }
            "condition" -> JSONObject().put("count", 1).put("condField", "extension").put("condOp", "eq")
                .put("condValue", "mp4").put("condElse", "skip")
            "group" -> JSONObject().put("count", 1)
            else -> throw EditorProblem("未知逻辑块", "Unknown block type")
        }
        val id = newId()
        blocks.add(JSONObject().put("id", id).put("type", type).put("name", "")
            .put("params", params).put("childNodeIds", JSONArray(children)))
        reframe()
        return id
    }

    fun move(ids: Set<String>, dx: Float, dy: Float) {
        nodes.filter { it.editorId in ids }.forEach { it.at(it.editorX + dx, it.editorY + dy) }
        reframe()
    }

    /** Only a user drop changes membership. Test every center against the same pre-drop frames. */
    fun dropNodes(ids: Set<String>, dx: Float, dy: Float): Map<String, String> {
        val joined = mutableMapOf<String, String>()
        if (blocks.isNotEmpty() && dx * dx + dy * dy >= .25f) {
            val members = blocks.flatMapTo(hashSetOf()) { it.childIds }
            val targets = blocks.filter {
                !it.editorCollapsed && it.editorType in editorBlockTypes && it.optJSONArray("childNodeIds") != null
            }.map { it to it.editorFrame(true) }
            for (node in nodes) {
                val id = node.editorId
                if (id !in ids || id in members || !node.editorMovableIntoBlock) continue
                val x = node.editorX + dx + CardWidth / 2
                val y = node.editorY + dy + CardHeight / 2
                val target = targets.firstOrNull { (_, frame) ->
                    x in frame.left..frame.right && y in frame.top..frame.bottom
                }?.first ?: continue
                target.getJSONArray("childNodeIds").put(id)
                members.add(id)
                joined[id] = target.editorId
            }
        }
        move(ids, dx, dy)
        return joined
    }

    fun align(ids: Set<String>, axis: String, mode: String) {
        val sorted = nodes.filter { it.editorId in ids }.sortedBy { if (axis == "x") it.editorX else it.editorY }
        if (sorted.size < 2) return
        val low = if (axis == "x") sorted.first().editorX else sorted.first().editorY
        val high = if (axis == "x") sorted.last().editorX else sorted.last().editorY
        sorted.forEachIndexed { index, node ->
            val position = when (mode) {
                "min" -> low
                "max" -> high
                "center" -> (low + high) / 2
                else -> low + (high - low) * index / sorted.lastIndex
            }
            node.put(axis, position.toDouble())
        }
        reframe()
    }

    // Longest-path columns. A malformed cyclic import remains visible and editable in the last column.
    fun arrange() {
        val degree = nodes.associate { it.editorId to 0 }.toMutableMap()
        val adjacent = edges.filter { it.editorFrom in degree && it.editorTo in degree }.groupBy { it.editorFrom }
        adjacent.values.flatten().forEach { degree[it.editorTo] = degree.getValue(it.editorTo) + 1 }
        val pending = ArrayDeque(degree.filterValues { it == 0 }.keys)
        val column = mutableMapOf<String, Int>()
        val row = mutableMapOf<Int, Int>()
        while (pending.isNotEmpty()) {
            val id = pending.removeFirst()
            val depth = column.getOrPut(id) { 0 }
            adjacent[id]?.forEach {
                val dest = it.editorTo
                column[dest] = max(depth + 1, column[dest] ?: 0)
                degree[dest] = degree.getValue(dest) - 1
                if (degree[dest] == 0) pending.addLast(dest)
            }
        }
        val last = (column.values.maxOrNull() ?: -1) + 1
        nodes.sortedBy { it.editorY }.forEach {
            val x = if (degree[it.editorId] == 0) column[it.editorId] ?: 0 else last
            val y = row[x] ?: 0
            it.at(x * 300f, y * 220f)
            row[x] = y + 1
        }
        reframe()
    }

    fun reframe() {
        val byId = nodes.associateBy { it.editorId }
        blocks.forEach { block ->
            val children = block.childIds.mapNotNull { byId[it] }
            if (children.isEmpty()) return@forEach
            val left = children.minOf { it.editorX } - 20f
            val top = children.minOf { it.editorY } - 20f - BlockBar
            block.at(left, top).put("width", (children.maxOf { it.editorX } + CardWidth + 20f - left).toDouble())
                .put("height", (children.maxOf { it.editorY } + CardHeight + 20f - top).toDouble())
        }
    }
}

internal class EditorHistory(initial: EditorGraph, private val limit: Int = 50) {
    private val previous = ArrayDeque<EditorGraph>()
    private val next = ArrayDeque<EditorGraph>()
    var current = initial
        private set
    val canUndo get() = previous.isNotEmpty()
    val canRedo get() = next.isNotEmpty()

    fun replace(graph: EditorGraph) {
        previous.addLast(current)
        if (previous.size > limit) previous.removeFirst()
        current = graph
        next.clear()
    }

    fun edit(change: EditorGraph.() -> Unit) = replace(current.copy().apply(change))
    fun undo() {
        if (!canUndo) return
        next.addLast(current)
        current = previous.removeLast()
    }
    fun redo() {
        if (!canRedo) return
        previous.addLast(current)
        current = next.removeLast()
    }
}
