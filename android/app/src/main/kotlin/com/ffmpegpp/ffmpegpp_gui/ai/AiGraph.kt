package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject

internal val aiGraphActions = setOf("add_node", "add_gate", "modify_node", "set_gate_params", "rename_node",
    "delete_node", "connect_nodes", "disconnect_nodes")
internal val aiInspectActions = setOf("list_nodes", "list_connections", "get_node_types", "get_gate_types", "get_graph_stats")
internal val aiFileActions = setOf("list_directory", "read_file_info", "probe_video", "list_videos", "list_containers",
    "list_tasks", "get_task_info", "read_logs")
internal val aiOtherActions = setOf("edit_graph", "error_check", "undo", "redo", "clear_all", "save", "ask_user", "pick_file", "cancel_tasks")
internal val aiActions = aiInspectActions + aiFileActions + aiOtherActions + aiGraphActions
internal val aiSkipDefault = setOf("save", "undo_redo", "error_check")
internal fun JSONObject.aiSkip(): Set<String> {
    val skipped = optJSONArray("aiAskSkipTools") ?: return aiSkipDefault
    val result = skipped.aiStrings().toMutableSet()
    if (result.containsAll(listOf("undo", "redo"))) result.add("undo_redo")
    return result - setOf("undo", "redo")
}
internal enum class AiDecision { Deny, Confirm, Allow }
internal fun aiDecision(settings: JSONObject, action: String, mode: String, disabled: Set<String>): AiDecision {
    if (!settings.optBoolean("aiEnabled", true) || action !in aiActions || action in disabled) return AiDecision.Deny
    if (action in aiInspectActions) return AiDecision.Allow
    if (action in aiFileActions) return if (settings.optBoolean("aiReadAccess")) AiDecision.Allow else AiDecision.Deny
    if ((action in aiGraphActions || action in listOf("edit_graph", "undo", "redo", "clear_all", "save")) &&
        !settings.optBoolean("aiWriteAccess")) return AiDecision.Deny
    if (action == "ask_user" && !settings.optBoolean("aiAllowAsk")) return AiDecision.Deny
    if (action == "pick_file" && !settings.optBoolean("aiReadAccess")) return AiDecision.Deny
    if (mode == "auto") return if (settings.optBoolean("aiAutoExecute") || action == "pick_file") AiDecision.Allow else AiDecision.Deny
    val key = when (action) {
        "undo", "redo" -> "undo_redo"
        "save", "clear_all", "error_check" -> action
        else -> "tools"
    }
    return if (action in listOf("ask_user", "pick_file") || key in settings.aiSkip()) AiDecision.Allow else AiDecision.Confirm
}

private fun checkAiParams(type: String, params: JSONObject) {
    fun number(key: String, low: Double, high: Double, integral: Boolean = false) {
        if (params.isNull(key)) return
        val n = (params.opt(key) as? Number)?.toDouble()
        require(n != null && n.isFinite() && n in low..high && (!integral || n % 1.0 == 0.0)) { "Invalid $key" }
    }
    when (type) {
        "avProcess" -> number("crf", 0.0, 51.0, true)
        "clip" -> {
            number("start_time", 0.0, Double.MAX_VALUE); number("end_time", 0.0, Double.MAX_VALUE)
            require(params.isNull("end_time") || params.optDouble("end_time") > params.optDouble("start_time", 0.0)) { "end_time must exceed start_time" }
        }
        "speed" -> {
            number("speed", Double.MIN_VALUE, Double.MAX_VALUE); number("custom_speed_value", Double.MIN_VALUE, Double.MAX_VALUE)
            require(!params.has("custom_speed") || params.opt("custom_speed") is Boolean) { "Invalid custom_speed" }
        }
        "videoFrameRate" -> number("fps", 1.0, 240.0)
        "videoDeinterlace" -> { number("mode", 0.0, 1.0, true); number("parity", -1.0, 1.0, true) }
        "audioVolume" -> number("volume_db", -30.0, 30.0)
        "audioNormalize" -> { number("target_i", -70.0, -5.0); number("target_tp", -9.0, 0.0); number("target_lra", 1.0, 50.0) }
        "audioNoiseGate" -> { number("threshold_db", -80.0, 0.0); number("ratio", 1.0, 20.0) }
        "audioDenoise" -> { number("noise_reduction", .01, 97.0); number("noise_floor", -80.0, -20.0) }
        "audioEqualizer" -> listOf("bass_db", "mid_db", "treble_db").forEach { number(it, -12.0, 12.0) }
        "mediaCompress" -> require(params.aiString("level", "balanced") in listOf("light", "balanced", "strong")) { "Invalid compression level" }
    }
    if (params.has("media_type")) require(params.aiString("media_type") in setOf("video", "audio", "image")) { "Invalid media type" }
    for (key in listOf("subtitle_file", "overlay_input", "overlay_path", "output_dir", "cover_path", "lyrics_path")) {
        if (params.has(key)) require(params.opt(key) is String && params.aiString(key).none { it.code < 32 }) { "Invalid $key" }
    }
    require(!params.has("_plugin")) { "Plugin snapshots cannot be changed" }
}

internal data class AiGraphChange(val graph: JSONObject, val result: JSONObject)
private fun coordinate(value: Any?, fallback: Float): Float {
    if (value == null || value == JSONObject.NULL || value == "") return fallback
    return requireNotNull(value.toString().toFloatOrNull()?.takeIf { it.isFinite() && it in -1e6f..1e6f }) { "Invalid coordinate" }
}
private fun params(value: Any?): JSONObject = when (value) {
    is JSONObject -> JSONObject(value.toString())
    is String -> JSONObject(value)
    else -> throw IllegalArgumentException("Expected parameters object")
}
private fun gateName(raw: String) = when (raw) {
    "time_trigger", "timer" -> "timeTrigger"
    "const_1", "constant_1", "high" -> "const1"
    "const_0", "constant_0", "low" -> "const0"
    "exclusive_or" -> "xor"
    "exclusive_nor" -> "xnor"
    else -> raw
}

/** Stages on a deep copy. Only the caller can publish, after rechecking permissions and the active target. */
internal class AiGraphDraft(private val original: JSONObject, private val kind: String, private val disabled: Set<String> = emptySet()) {
    private val catalog = nodeCatalog().associateBy { it.type }
    private val ports = EditorPorts(knownTypes = catalog.keys)
    private val refs = mutableMapOf<String, String>()
    private val results = JSONArray()
    private var draft = EditorGraph.read(original)
    private var count = 0
    init { require(!original.has("_fppx3_read_only") || original.opt("_fppx3_read_only") == false) { "Read-only graph" } }

    private fun action(name: String) {
        require(name in aiGraphActions && name !in disabled && ++count <= 64) { "Disabled action or operation limit: $name" }
    }
    private fun id(value: Any?): String {
        require(value is String && value.isNotBlank()) { "Missing ID" }
        return if (value.startsWith('$')) requireNotNull(refs[value.drop(1)]) { "Unknown reference: $value" } else value
    }
    private fun node(value: Any?) = requireNotNull(draft.node(id(value))) { "Node not found" }
    private fun add(type: String, gate: String, x: Any?, y: Any?, data: JSONObject): JSONObject {
        action(if (gate.isBlank()) "add_node" else "add_gate")
        require(type in catalog && (gate.isEmpty() || type == "start" && gate in editorGateInputs)) { "Unknown type or gate: $type $gate" }
        checkAiParams(type, data)
        if (type == "start" && gate.isBlank()) data.put("file_media_type", kind)
        return draft.add(type, data, coordinate(x, (draft.nodes.maxOfOrNull { it.editorX } ?: -280f) + 280f), coordinate(y, 0f), gate)
    }
    private fun patch(target: JSONObject, data: JSONObject, action: String) {
        action(action)
        require(target.editorType in catalog && data.length() > 0) { "Empty patch or unsupported node" }
        if (action != "rename_node") require((action == "set_gate_params") == target.editorGate.isNotEmpty()) { "Gate type mismatch" }
        val merged = target.editorParams
        data.keys().forEach { key -> merged.put(key, data.get(key)) }
        checkAiParams(target.editorType, merged)
        target.put("params", merged)
    }
    private fun connect(a: JSONObject, b: JSONObject, kind: String, skipExisting: Boolean = false) {
        val wire = kind.ifBlank { if (a.editorGate.isNotEmpty() || b.editorGate.isNotEmpty()) "control" else "data" }
        if (skipExisting && draft.edges.any { it.editorFrom == a.editorId && it.editorTo == b.editorId && it.editorKind == wire }) return
        action("connect_nodes")
        draft.connect(a.editorId, b.editorId, wire, ports)
    }
    private fun finish(): AiGraphChange {
        for (edge in draft.edges.filter { it.editorKind == "data" }) {
            val from = draft.node(edge.editorFrom) ?: continue
            val to = draft.node(edge.editorTo) ?: continue
            if (from.editorType == "plugin" || to.editorType == "plugin") continue
            val sends = ports.output(from) ?: continue
            require(sends in ports.inputs(to)) { "Incompatible media: $sends" }
        }
        draft.reframe()
        return AiGraphChange(draft.document(), JSONObject().put("references", JSONObject(refs)).put("results", results))
    }
    /** The single-call wire protocol also accepts [type, params] and legacy key=value pairs.
     * Keep edit_graph strict: both paths still use batch for permissions and validation. */
    fun single(action: String, arguments: JSONArray): AiGraphChange {
        val a = JSONArray(arguments.toString())
        val add = action == "add_node" || action == "add_gate"
        val patch = action == "modify_node" || action == "set_gate_params"
        if ((add || patch) && a.length() >= 2) {
            val compact = a.length() == 2 && (a.opt(1) is JSONObject || (a.opt(1) as? String)?.let {
                it.trimStart().startsWith('{') || '=' in it
            } == true)
            val index = if (patch || compact) 1 else 3
            if (a.length() > index) {
                val target = if (patch) node(a.opt(0)) else null
                val type = target?.editorType ?: if (action == "add_gate") "start" else a.getString(0)
                val defaults = catalog[type]?.defaults
                val raw = (index until a.length()).joinToString(",") { a.get(it).toString() }.trim()
                val legacy = !raw.startsWith('{')
                val data = if (!legacy) JSONObject(raw) else JSONObject().also { result ->
                    for (pair in raw.split(Regex(",\\s*(?=[A-Za-z_][A-Za-z0-9_]*\\s*=)"))) {
                        val key = pair.substringBefore('=', "").trim()
                        require(key.matches(Regex("[A-Za-z_][A-Za-z0-9_]*")) && !result.has(key)) { "Invalid or duplicate parameter" }
                        result.put(key, pair.substringAfter('=').trim())
                    }
                }
                for (key in data.keys().asSequence().toList()) {
                    val value = data.get(key)
                    val expected = target?.editorParams?.opt(key) ?: defaults?.opt(key)
                    val normalized = when {
                        expected is String && value is Number -> value.toString()
                        value !is String || expected is String -> value
                        expected is Boolean -> value.toBooleanStrictOrNull() ?: value
                        expected is Number || legacy && key !in setOf("node_name", "media_type", "file_media_type", "tt_date", "tt_start", "tt_end") ->
                            value.toIntOrNull() ?: value.toDoubleOrNull()?.takeIf { it.isFinite() } ?: value.toBooleanStrictOrNull() ?: value
                        else -> value
                    }
                    data.put(key, normalized)
                }
                val normalized = JSONArray().put(a.get(0))
                if (add) normalized.put(if (compact) JSONObject.NULL else a.get(1)).put(if (compact) JSONObject.NULL else a.get(2))
                normalized.put(data)
                return batch(JSONArray().put(JSONObject().put("action", action).put("arguments", normalized)))
            }
        }
        return batch(JSONArray().put(JSONObject().put("action", action).put("arguments", a)))
    }
    fun batch(ops: JSONArray): AiGraphChange {
        require(ops.length() in 1..64) { "Expected 1..64 operations" }
        repeat(ops.length()) { i ->
            val op = ops.getJSONObject(i)
            val key = op.aiString("action")
            val a = op.getJSONArray("arguments")
            val result = JSONObject().put("operation", i).put("action", key)
            require(key in aiGraphActions && (op.isNull("ref") || key == "add_node" || key == "add_gate")) { "Invalid operation $i" }
            when (key) {
                "add_node", "add_gate" -> {
                    require(a.length() in 1..4)
                    val raw = a.getString(0)
                    val gate = if (key == "add_gate") gateName(raw) else ""
                    if (key == "add_gate") require(gate.isNotBlank())
                    val target = add(if (gate.isBlank()) raw else "start", gate, a.opt(1), a.opt(2), if (a.length() == 4) params(a.opt(3)) else JSONObject())
                    if (!op.isNull("ref")) {
                        val ref = op.aiString("ref")
                        require(ref.matches(Regex("[A-Za-z][A-Za-z0-9_]*")) && ref !in refs) { "Invalid or duplicate ref" }
                        refs[ref] = target.editorId
                    }
                    result.put("node_id", target.editorId)
                }
                "modify_node", "set_gate_params", "rename_node" -> {
                    require(a.length() == 2)
                    val target = node(a.opt(0))
                    val data = if (key == "rename_node") {
                        require(a.opt(1) is String && a.getString(1).isNotBlank()); JSONObject().put("node_name", a.getString(1))
                    } else params(a.get(1))
                    patch(target, data, key); result.put("node_id", target.editorId)
                }
                "delete_node" -> {
                    require(a.length() == 1); action(key)
                    val target = node(a.get(0)); draft.remove(setOf(target.editorId)); result.put("node_id", target.editorId)
                }
                "connect_nodes" -> {
                    require(a.length() in 2..3); connect(node(a.get(0)), node(a.get(1)), a.optString(2, ""))
                    result.put("connection_id", draft.edges.last().editorId).put("kind", draft.edges.last().editorKind)
                }
                "disconnect_nodes" -> {
                    require(a.length() == 1); action(key)
                    val edge = requireNotNull(draft.edge(id(a.get(0)))) { "Connection not found" }
                    draft.edges.remove(edge); result.put("connection_id", edge.editorId)
                }
            }
            results.put(result)
        }
        return finish()
    }
    fun propose(graph: JSONObject, mode: String): AiGraphChange {
        require(mode in listOf("redo", "append", "modify"))
        val nodes = graph.getJSONArray("nodes")
        val edges = graph.getJSONArray("connections")
        require(nodes.length() in 1..64 && edges.length() <= 64 && graph.optJSONArray("logicBlocks")?.length().let { it == null || it == 0 }) { "Invalid graph size or unsupported blocks" }
        if (mode == "redo") draft = EditorGraph.read(JSONObject())
        val live = draft.nodes.associateBy { it.editorId }
        val bound = mutableSetOf<String>()
        val local = mutableMapOf<String, JSONObject>()
        repeat(nodes.length()) { index ->
            val raw = nodes.getJSONObject(index)
            val name = raw.aiString("id")
            require(name.isNotBlank() && name !in local) { "Missing or duplicate node ID" }
            val explicit = !raw.isNull("existing_id")
            val target = if (mode == "modify") live[raw.aiString("existing_id", name)] else null
            require(!explicit || raw.opt("existing_id") is String && target != null) { "Unknown existing_id" }
            val type = raw.aiString("type", target?.editorType.orEmpty())
            val data = if (raw.has("params")) params(raw.opt("params")) else JSONObject()
            val gate = gateName(raw.aiString("gateType", raw.aiString("gate", target?.editorGate.orEmpty())))
            if (target == null) local[name] = add(type, gate, raw.opt("x"), raw.opt("y"), data)
            else {
                require(type == target.editorType && gate == target.editorGate && type in catalog && bound.add(target.editorId)) { "Cannot change or alias existing node type" }
                if (data.length() > 0) patch(target, data, if (gate.isEmpty()) "modify_node" else "set_gate_params")
                if (raw.has("x")) target.put("x", coordinate(raw.opt("x"), target.editorX).toDouble())
                if (raw.has("y")) target.put("y", coordinate(raw.opt("y"), target.editorY).toDouble())
                local[name] = target
            }
        }
        fun endpoint(id: String) = requireNotNull(local[id] ?: live[id]?.takeIf { mode == "modify" }) { "Unknown graph endpoint: $id" }
        repeat(edges.length()) { index ->
            val edge = edges.getJSONObject(index)
            connect(endpoint(edge.aiString("from")), endpoint(edge.aiString("to")), edge.aiString("kind"), mode == "modify")
        }
        return finish()
    }
}

internal data class AiProposal(val graph: JSONObject, val mode: String)
internal fun aiProposal(text: String, fallback: String): AiProposal? {
    val blocks = Regex("```(?:json)?\\s*(\\{[\\s\\S]*?})\\s*```", RegexOption.IGNORE_CASE).findAll(text)
        .map { it.groupValues[1] }.toList().ifEmpty { listOfNotNull(text.trim().takeIf { it.startsWith("{") }) }
    val graphs = blocks.mapNotNull { runCatching { JSONObject(it) }.getOrNull() }.filter { it.has("nodes") && it.has("connections") }
    if (graphs.isEmpty()) return null
    require(graphs.size == 1) { "Expected exactly one proposal" }
    val mode = Regex("\\[MODE:(append|modify|redo)]", RegexOption.IGNORE_CASE).find(text.substringBefore("```"))?.groupValues?.get(1)?.lowercase()
        ?: if (fallback == "modify") "modify" else "redo"
    return AiProposal(graphs.single(), mode)
}
