package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDateTime

/** Structural preflight shared by the library and compiler. Does not touch the filesystem. */
fun graphValidationError(graph: JSONObject, kind: String): String? = try {
    executionPaths(graph, kind)
    null
} catch (error: IllegalArgumentException) {
    error.message ?: "无效节点图 / Invalid graph"
}

internal fun JSONObject.graphText(key: String, fallback: String = ""): String =
    if (isNull(key)) fallback else optString(key, fallback)

internal fun JSONObject.graphNumber(key: String, fallback: Double, min: Double, max: Double): Double =
    optDouble(key, fallback).takeIf { it.isFinite() }?.coerceIn(min, max) ?: fallback

internal fun JSONObject.graphArray(key: String): JSONArray {
    if (!has(key)) return JSONArray()
    return requireNotNull(optJSONArray(key)) { "$key 必须为数组 / Expected an array" }
}

internal fun JSONArray.graphStrings(): List<String> = List(length()) { i ->
    requireNotNull(opt(i) as? String) { "数组第 $i 项必须是字符串 / Expected a string" }
}

private fun JSONObject.rows(key: String): List<JSONObject> {
    val array = graphArray(key)
    val ids = hashSetOf<String>()
    return List(array.length()) { index ->
        val row = requireNotNull(array.optJSONObject(index)) { "$key[$index] 必须为对象 / Expected an object" }
        val id = row.opt("id") as? String
        require(!id.isNullOrBlank() && ids.add(id)) { "$key[$index] 缺少或重复 ID / Missing or duplicate ID: $id" }
        require(!row.has("params") || row.optJSONObject("params") != null) { "$id 的 params 必须为对象 / Expected an object" }
        row
    }
}

private val kinds = setOf("video", "audio", "image")
private val videoOps = setOf(
    "avProcess", "subtitle", "clip", "frame", "speed", "extractAudio", "videoCrop", "videoFilter",
    "videoGeometry", "videoOverlay", "videoFrameRate", "videoDeinterlace", "videoReverse", "videoFade",
)
private val audioOps = setOf(
    "audioConvert", "audioQuality", "audioSpeed", "audioVolume", "audioCompressor", "audioMetadata",
    "audioFade", "audioNormalize", "audioNoiseGate", "audioDenoise", "audioSilenceTrim", "audioSpectrum",
    "audioWaveform", "audioReverse", "audioEqualizer",
)
private val imageOps = setOf(
    "imageConvert", "imageToVideo", "imageCrop", "imageRotate", "imageScale", "imageBrightness",
    "imageNoise", "imageSharpen", "imageDenoise", "imageChannelExtract", "imageAdjust", "imageCompress",
)
private val genericOps = setOf(
    "mediaConvert", "mediaScale", "mediaCrop", "mediaRotate", "mediaColor", "mediaSharpen", "mediaOverlay",
    "metadataStrip", "mediaCompress",
)

internal class ExecutionNode(val json: JSONObject) {
    val id = json.graphText("id")
    val type = json.graphText("type")
    val gate = json.graphText("gate", json.graphText("gateType"))
    val params = json.optJSONObject("params") ?: JSONObject()
    val plugin = params.optJSONObject("_plugin")
    val snapshot = plugin?.optJSONObject("snapshot")
    val gateInputs = when (gate) {
        "and", "nand", "or", "nor", "xor", "xnor" -> 2
        "not" -> 1
        "", "const0", "const1", "timeTrigger", "random", "filenameMatch", "extensionMatch" -> 0
        else -> throw IllegalArgumentException("$id 未知逻辑门 / Unknown gate: $gate")
    }
    val isGate get() = gate.isNotEmpty()
    val hasControl get() = isGate || type != "start" && (type != "plugin" || snapshot?.optBoolean("IsLogic") == true)
    val mediaType = params.graphText("media_type")
    val operation = when (type) {
        "mediaConvert" -> when (mediaType) {
            "video" -> "avProcess"
            "audio" -> "audioConvert"
            else -> "imageConvert"
        }
        "mediaScale" -> if (mediaType == "video") "videoGeometry" else "imageScale"
        "mediaCrop" -> if (mediaType == "video") "videoCrop" else "imageCrop"
        "mediaRotate" -> if (mediaType == "video") "videoGeometry" else "imageRotate"
        "mediaColor" -> if (mediaType == "video") "videoFilter" else "imageAdjust"
        "mediaSharpen" -> if (mediaType == "video") "videoFilter" else "imageSharpen"
        "mediaOverlay" -> "videoOverlay"
        else -> type
    }

    init {
        require(type in videoOps || type in audioOps || type in imageOps || type in genericOps ||
            type in setOf("start", "output", "concatMedia", "plugin")) { "$id 未知节点 / Unknown node: $type" }
        require(type != "plugin" || !isGate) { "插件不能充当逻辑门 / Plugin cannot act as a gate" }
        if (type in genericOps) {
            require(mediaType in kinds && (type != "mediaOverlay" || mediaType == "video") &&
                (mediaType != "audio" || type in setOf("mediaConvert", "mediaCompress", "metadataStrip"))) {
                "$id ($type) 请选择支持的媒体类型 / Select a supported media type"
            }
        }
        if (type == "plugin") {
            val io = snapshot?.optJSONObject("IO")
            require(!plugin?.graphText("id").isNullOrBlank() && !plugin.graphText("node").isNullOrBlank() &&
                snapshot != null && snapshot.graphText("output_type") in kinds &&
                (io == null || io.optInt("inputs") == 1 && io.optInt("outputs") == 1)) {
                "$id 插件节点定义不完整或端口无效 / Invalid plugin definition or ports"
            }
        }
        if (type == "mediaCompress") require(params.graphText("level", "balanced") in setOf("light", "balanced", "strong")) {
            "$id 压缩级别无效 / Invalid compression level"
        }
        if (type == "extractAudio") requireNotNull(params.audioExtractionMode()) {
            "$id 未知音频提取模式 / Unknown audio extraction mode"
        }
        if (operation == "videoCrop" || operation == "imageCrop") {
            require(params.optInt("crop_w") > 0 && params.optInt("crop_h") > 0 &&
                params.optInt("crop_x") >= 0 && params.optInt("crop_y") >= 0) {
                "$id 请先选择有效裁剪区域 / Select a valid crop region"
            }
        }
        if (operation == "imageScale" && params.graphText("scale_mode") == "absolute") {
            require(listOf("target_w", "target_h").filterNot { params.isNull(it) }.let { keys ->
                keys.isNotEmpty() && keys.all { params.optInt(it) > 0 }
            } && params.graphText("fit", "contain") in setOf("contain", "cover", "fill", "inside", "outside")) {
                "$id 图片缩放尺寸或模式无效 / Invalid target size or fit"
            }
        }
    }

    fun outputKind(input: String): String {
        val accepted = when (type) {
            in genericOps -> input == mediaType
            in videoOps -> input == "video"
            in imageOps -> input == "image"
            in audioOps -> input == "audio"
            "concatMedia" -> input == "video" || input == "audio"
            "plugin" -> input in snapshot!!.graphArray("input_types").graphStrings()
            "start" -> params.graphText("file_media_type").let { it.isEmpty() || it == input }
            else -> type == "output"
        }
        require(accepted) { "$id ($type) 不支持此输入 / Incompatible media: $input" }
        return when (operation) {
            "audioSpectrum", "audioWaveform", "frame" -> "image"
            "imageToVideo" -> "video"
            "extractAudio" -> "audio"
            "plugin" -> snapshot!!.graphText("output_type")
            else -> input
        }
    }

    fun denies(direction: String, peer: ExecutionNode): Boolean {
        if (type != "plugin") return false
        val rules = snapshot?.optJSONObject("connection_rules")?.optJSONObject(direction)?.optJSONArray("deny")
            ?: return false
        val category = when {
            peer.isGate -> "control"
            peer.type == "start" -> "source"
            peer.type == "output" -> "output"
            else -> peer.snapshot?.graphText("category", "transform") ?: "transform"
        }
        return (0 until rules.length()).any { i ->
            val selector = rules.optJSONObject(i) ?: return@any false
            when {
                selector.has("builtin_type") -> !peer.isGate && peer.type != "plugin" && selector.graphText("builtin_type") == peer.type
                selector.has("plugin_id") -> peer.type == "plugin" && selector.graphText("plugin_id") == peer.plugin?.graphText("id") &&
                    selector.graphText("node_id") == peer.plugin.graphText("node")
                else -> selector.graphText("category") == category
            }
        }
    }

    var block: ExecutionBlock? = null
    var previous: ExecutionNode? = null
    val controls = mutableListOf<ExecutionNode>()
    val outgoing = mutableListOf<ExecutionNode>()
    var hasOutput = false
    var enabled = true
    var signal: Boolean? = true
}

internal class ExecutionPath(val nodes: List<ExecutionNode>, val output: ExecutionNode)

/** Each media node has at most one parent. A fan-out therefore yields one serial path per sink. */
internal fun executionPaths(graph: JSONObject, kind: String): List<ExecutionPath> {
    require(kind in kinds) { "未知媒体类型 / Unknown media: $kind" }
    require(!graph.has("_fppx3_read_only") || graph.opt("_fppx3_read_only") == false) {
        "只读文档含不支持的扩展 / Unsupported read-only graph"
    }
    validateJsonBudget(graph)
    val nodes = graph.rows("nodes").map(::ExecutionNode).associateBy { it.id }
    val edges = graph.rows("connections")
    val blocks = graph.rows("logicBlocks")
    if (nodes.isEmpty() && edges.isEmpty() && blocks.isEmpty()) return emptyList()
    val endpoints = hashSetOf<Triple<String, String, String>>()
    for (edge in edges) {
        val from = requireNotNull(nodes[edge.graphText("from")]) { "连线源节点不存在 / Missing source" }
        val to = requireNotNull(nodes[edge.graphText("to")]) { "连线目标节点不存在 / Missing destination" }
        val edgeKind = edge.graphText("kind", "data")
        require(from != to && endpoints.add(Triple(from.id, to.id, edgeKind))) {
            "自环或重复连线 / Self or duplicate edge: ${from.id} → ${to.id}"
        }
        require(edge.isNull("fromPort") && edge.isNull("toPort") && edge.optInt("order", 0) >= 0) {
            "不支持的端口或连线顺序 / Unsupported port or edge order"
        }
        require(!from.denies("downstream", to) && !to.denies("upstream", from)) {
            "插件拒绝连线 / Plugin connection denied: ${from.id} → ${to.id}"
        }
        when (edgeKind) {
            "data" -> {
                require(!from.isGate && !to.isGate && from.type != "output" && to.type != "start") {
                    "数据端口无效 / Invalid data ports: ${from.id} → ${to.id}"
                }
                require(to.previous == null) { "${to.id} 仅允许一个数据输入 / Multiple media inputs" }
                to.previous = from
                from.hasOutput = true
            }
            "control" -> {
                require(from.hasControl && to.hasControl && (!to.isGate || to.controls.size < to.gateInputs)) {
                    "控制端口不可用 / Invalid control ports: ${from.id} → ${to.id}"
                }
                to.controls.add(from)
            }
            else -> throw IllegalArgumentException("未知连线类型 / Unknown connection: $edgeKind")
        }
        from.outgoing.add(to)
    }
    for (raw in blocks) {
        val block = ExecutionBlock(raw)
        for (child in raw.graphArray("childNodeIds").graphStrings()) {
            val node = requireNotNull(nodes[child]) { "逻辑块未知成员 / Missing block member: $child" }
            require(!node.isGate && node.type != "start" && node.type != "output" && node.block == null) {
                "逻辑块成员无效或重复 / Invalid or repeated block member: $child"
            }
            node.block = block
        }
        require(block.selection.all { nodes.containsKey(it) }) { "选择性循环引用未知节点 / Unknown loop selection" }
    }

    val indegree = nodes.values.associateWith { it.controls.size + if (it.previous == null) 0 else 1 }.toMutableMap()
    val ready = ArrayDeque(nodes.values.filter { indegree[it] == 0 })
    val media = hashMapOf<ExecutionNode, String>()
    val now = LocalDateTime.now()
    var count = 0
    while (ready.isNotEmpty()) {
        val node = ready.removeFirst()
        count++
        if (node.isGate) {
            node.signal = gateSignal(node, now)
        } else {
            require(node.type == "start" || node.previous != null) { "${node.id} 缺少输入 / Missing data input" }
            require(node.type == "output" || node.hasOutput) { "${node.id} 缺少输出 / Missing data output" }
            node.enabled = node.controls.isEmpty() || node.controls.any { it.signal != false }
            media[node] = node.outputKind(media[node.previous] ?: kind)
        }
        for (target in node.outgoing) {
            val degree = indegree.getValue(target) - 1
            indegree[target] = degree
            if (degree == 0) ready.addLast(target)
        }
    }
    require(count == nodes.size) { "节点图存在循环连线 / Graph contains a cycle" }
    val paths = mutableListOf<ExecutionPath>()
    var references = 0
    for (output in nodes.values.filter { !it.isGate && it.type == "output" }) {
        val chain = mutableListOf<ExecutionNode>()
        var upstream = output.previous!!
        while (upstream.type != "start") {
            require(++references <= 100_000) { "执行计划过大 / Too many nodes across branches" }
            chain.add(upstream)
            upstream = upstream.previous!!
        }
        chain.reverse()
        var duration: Double? = null
        for (node in chain) {
            if (node.type == "clip") {
                val start = node.params.graphSeconds("start_time") ?: 0.0
                val end = node.params.graphSeconds("end_time")
                require((end == null || end > start) && (duration == null || start < duration && (end == null || end <= duration))) {
                    "${node.id} 截取时间顺序或范围无效 / Invalid clip interval"
                }
                duration = (end ?: duration)?.minus(start)
            }
        }
        paths.add(ExecutionPath(chain, output))
    }
    require(paths.isNotEmpty()) { "需要源文件和输出节点 / Missing source or output" }
    return paths
}

internal fun JSONObject.graphSeconds(key: String): Double? {
    val text = graphText(key).trim()
    if (text.isBlank()) return null
    return requireNotNull(parseParamTime(text)) { "$key 时间无效 / Invalid timestamp: $text" }
}

private fun validateJsonBudget(root: JSONObject) {
    var remaining = 1_000_000
    fun visit(value: Any?, depth: Int) {
        require(--remaining >= 0 && depth <= 128) { "图过大或嵌套过深 / Graph exceeds size or depth limit" }
        when (value) {
            is JSONObject -> value.keys().forEach { visit(value.opt(it), depth + 1) }
            is JSONArray -> for (i in 0 until value.length()) visit(value.opt(i), depth + 1)
            is Number -> require(value.toDouble().isFinite()) { "无效数字 / Non-finite number" }
        }
    }
    visit(root, 0)
}
