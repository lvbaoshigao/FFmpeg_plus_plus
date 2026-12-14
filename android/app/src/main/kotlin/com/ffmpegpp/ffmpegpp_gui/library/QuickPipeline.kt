package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject

private val quickGeneric = setOf("mediaCompress", "metadataStrip", "mediaConvert", "mediaScale", "mediaCrop",
    "mediaRotate", "mediaColor", "mediaSharpen", "mediaOverlay")
private val singleFileExcluded = setOf("start", "output", "unknown", "concatMedia")
// The current picker offers the generic variants. Existing documents can still use the historic node types.
private val quickLegacyTypes = setOf("imageConvert", "audioConvert", "imageCrop", "imageRotate", "imageScale",
    "imageSharpen", "videoCrop", "videoFilter", "videoGeometry", "videoOverlay", "imageAdjust")

internal class QuickPipeline(val catalog: List<NodeSpec>) {
    private val plugins = catalog.mapNotNull { spec ->
        val plugin = spec.defaults.optJSONObject("_plugin") ?: return@mapNotNull null
        val snapshot = plugin.optJSONObject("snapshot") ?: return@mapNotNull null
        "plugin:" + plugin.presetText("id") + "/" + plugin.presetText("node") to snapshot
    }.toMap()
    private val ports = EditorPorts(plugins, catalog.map { it.type }.toSet())

    fun spec(node: JSONObject): NodeSpec? = catalog.firstOrNull {
        if (node.editorType != "plugin") it.type == node.editorType
        else {
            val plugin = it.defaults.optJSONObject("_plugin")
            plugin != null && plugin.presetText("id") == node.editorPlugin?.presetText("id") &&
                plugin.presetText("node") == node.editorPlugin?.presetText("node")
        }
    }

    private fun accepts(previous: JSONObject, node: JSONObject, kind: String): Boolean {
        if (node.editorType in singleFileExcluded || node.editorGate.isNotEmpty()) return false
        if (previous.editorType == "frame" && previous.editorParams.optString("extract_mode", "single") != "single" &&
            node.editorType != "imageToVideo") return false
        if (node.editorType in quickGeneric) {
            if (node.editorParams.presetText("media_type") != kind) return false
            if (kind == "audio" && node.editorType !in setOf("mediaConvert", "mediaCompress", "metadataStrip")) return false
            if (node.editorType == "mediaOverlay" && kind != "video") return false
        }
        return ports.canUse(node, EditorPort.In) && ports.canUse(node, EditorPort.Out) && kind in ports.inputs(node) &&
            ports.output(node) != null && !ports.denied(previous, "downstream", node) && !ports.denied(node, "upstream", previous)
    }

    private fun walk(kind: String, nodes: List<JSONObject>): Pair<JSONObject, String> {
        var previous = quickNode("start", JSONObject().put("file_media_type", kind))
        var media = kind
        val ids = hashSetOf<String>()
        for ((index, node) in nodes.withIndex()) {
            val type = node.editorType
            require(node.editorId.isNotBlank() && ids.add(node.editorId)) { "节点标识无效或重复 / Invalid or duplicate ID: " + node.editorId }
            require(accepts(previous, node, media)) {
                "第 " + (index + 1) + " 步无法处理 $media，请检查顺序或插件 / Incompatible step or unavailable plugin: $type ($media)"
            }
            media = requireNotNull(ports.output(node))
            previous = node
        }
        return previous to media
    }

    fun candidates(kind: String, nodes: List<JSONObject>): List<Pair<NodeSpec, JSONObject>> {
        val (previous, media) = runCatching { walk(kind, nodes) }.getOrNull() ?: return emptyList()
        return catalog.mapNotNull { spec ->
            val type = if (spec.defaults.has("_plugin")) "plugin" else spec.type
            if (type in quickLegacyTypes || type in singleFileExcluded) return@mapNotNull null
            val params = spec.defaults.presetCopy()
            if (type in quickGeneric) params.put("media_type", media)
            val node = quickNode(type, params)
            if (accepts(previous, node, media)) spec to node else null
        }
    }

    /** Resolve by edges, never array order. A non-serial graph must remain in the node editor. */
    fun restore(graph: JSONObject, kind: String, name: String): LibraryPreset {
        val nodes = graph.presetObjects("nodes")
        val edges = graph.presetObjects("connections")
        val result = LibraryPreset.emptyQuick(name, kind)
        require(!graph.isReadOnlyPreset() && graph.presetObjects("logicBlocks").isEmpty() &&
            nodes.none { it.editorGate.isNotEmpty() } && edges.all {
                it.editorKind == "data" && it.isNull("fromPort") && it.isNull("toPort")
            }) { "请用节点编辑器保留逻辑和端口 / Use the node editor to preserve logic and ports" }
        if (nodes.isEmpty() && edges.isEmpty()) return result
        val byId = nodes.associateBy { it.editorId }
        val source = nodes.singleOrNull { it.editorType == "start" }
        val output = nodes.singleOrNull { it.editorType == "output" }
        require(source != null && output != null && byId.size == nodes.size && edges.size == nodes.size - 1) {
            "仅支持单输入和单输出 / Expected one input and one output"
        }
        require(source.editorParams.presetText("file_media_type").ifBlank { kind } == kind) {
            "媒体类型与源节点不匹配 / Source media type mismatch"
        }
        val next = edges.associate { it.editorFrom to it.editorTo }
        require(next.size == edges.size && output.editorId !in next) { "不支持分支 / Branching graph" }
        val seen = hashSetOf<String>()
        val processors = mutableListOf<JSONObject>()
        var cursor: JSONObject? = source
        while (cursor != null && seen.add(cursor.editorId)) {
            if (cursor !== output && cursor !== source) processors += cursor.presetCopy()
            cursor = byId[next[cursor.editorId]]
        }
        require(cursor == null && seen.size == nodes.size && output.editorId in seen) {
            "无法还原断开或循环的节点图 / Disconnected or cyclic graph"
        }
        walk(kind, processors)
        return LibraryPreset.quick(result.data.put("nodes", JSONArray(processors))
            .put("input_params", source.editorParams.presetCopy()).put("output_params", output.editorParams.presetCopy()))
    }

    fun graph(config: LibraryPreset, original: JSONObject? = null): JSONObject {
        val draft = legacyQuickDraft(config)
        require(draft.notes.isEmpty()) { draft.notes.joinToString("\n") }
        val data = draft.config.data
        val processors = data.presetObjects("nodes")
        require(processors.isNotEmpty()) { "请添加处理节点 / Add at least one processing step" }
        val (previous, _) = walk(config.kind, processors)
        val graph = original?.presetCopy() ?: JSONObject()
        val oldNodes = graph.presetObjects("nodes")
        val oldEdges = graph.presetObjects("connections").associateBy { it.editorFrom to it.editorTo }
        val input = data.optJSONObject("input_params")?.presetCopy() ?: JSONObject()
        input.put("file_media_type", config.kind)
        val source = oldNodes.singleOrNull { it.editorType == "start" } ?: quickNode("start", input)
        val output = oldNodes.singleOrNull { it.editorType == "output" } ?: quickNode("output", JSONObject())
        source.put("params", input).put("x", 60).put("y", 160)
        output.put("params", data.optJSONObject("output_params")?.presetCopy() ?: JSONObject())
            .put("x", 380 + processors.size * 260).put("y", 160)
        require(!ports.denied(previous, "downstream", output)) { "插件禁止直接输出 / Plugin cannot connect directly to output" }
        val nodes = JSONArray().put(source)
        val edges = JSONArray()
        var from = source.editorId
        for ((i, step) in (processors + output).withIndex()) {
            val node = if (step === output) output else step.presetCopy().put("x", 340 + i * 260).put("y", 120)
            nodes.put(node)
            val target = node.editorId
            edges.put(oldEdges[from to target] ?: JSONObject().put("id", "qc_" + presetId()).put("from", from).put("to", target))
            from = target
        }
        graph.put("nodes", nodes).put("connections", edges)
        validate(graph, config.kind)
        return graph
    }

    fun validate(graph: JSONObject, kind: String) {
        val nodes = graph.presetObjects("nodes").associateBy { it.editorId }
        require(nodes.isNotEmpty()) { "配置没有处理流程 / Configuration has no workflow" }
        for (node in nodes.values) {
            if (node.editorType != "plugin") continue
            val def = plugins[node.editorKey]
            require(def != null && node.editorPlugin?.optInt("schema_version", 1) == def.optInt("schema_version", 1)) {
                "插件未启用或版本不兼容 / Plugin unavailable or incompatible: " + node.editorKey
            }
        }
        for (edge in graph.presetObjects("connections")) {
            val from = nodes[edge.editorFrom] ?: continue
            val to = nodes[edge.editorTo] ?: continue
            require(!ports.denied(from, "downstream", to) && !ports.denied(to, "upstream", from)) {
                "插件禁止此连接 / Plugin connection denied: " + edge.editorId
            }
        }
        graphValidationError(graph, kind)?.let { throw IllegalArgumentException(it) }
    }

    fun prepare(source: LibraryPreset, kind: String): JSONObject {
        require(source.editable) { "请先转换旧版配置 / Convert the legacy configuration first" }
        require(!source.quick || source.kind == kind) { "媒体类型不匹配 / Incompatible media" }
        val graph = if (source.quick) graph(source) else source.graph.presetCopy()
        for (node in graph.presetObjects("nodes")) {
            if (node.editorType != "start" || node.editorGate.isNotEmpty()) continue
            val params = node.editorParams
            require(params.presetText("file_media_type").ifBlank { kind } == kind) { "媒体类型不匹配 / Incompatible media" }
            params.put("file_media_type", kind)
            for (key in listOf("filepath", "file_path", "input_path", "path")) params.remove(key)
            node.put("params", params)
        }
        // Check original identities before creating independent IDs for the target file.
        validate(graph, kind)
        return graph.freshPresetGraph()
    }
}
