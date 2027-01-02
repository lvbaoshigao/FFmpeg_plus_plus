package com.ffmpegpp.ffmpegpp_gui

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import org.json.JSONArray
import org.json.JSONObject
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.util.Locale

@Composable
internal fun EditorProperties(s: EditorSession) {
    val node = s.node
    val block = s.block
    val edge = s.edge
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        when {
            node != null -> key(node.editorId) {
                Panel {
                    Text(s.title(node), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
                    TextFieldRow(s.t("自定义名称（可选）", "Custom name (optional)"), node.editorParams.optString("node_name")) { name ->
                        s.edit { node(node.editorId)?.let { it.put("params", it.editorParams.put("node_name", name)) } }
                    }
                }
                Panel {
                    Text(s.t("节点参数", "Node parameters"), style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold))
                    when {
                        node.editorGate.isNotEmpty() -> GateProperties(s, node)
                        node.editorKey !in s.catalog.byKey -> {
                            Text(s.t("当前版本没有此节点定义，原始数据已保留。", "Definition unavailable. Original data is preserved."))
                            EditorJson(node)
                        }
                        else -> NodeParams(s.app, node.editorType, node.editorParams, includeNodeAppearance = false) { next ->
                            s.edit { node(node.editorId)?.put("params", JSONObject(next.toString())) }
                        }
                    }
                }
                Panel {
                    Text(s.t("节点属性", "Node attributes"), style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold))
                    val entry = s.catalog.byKey[node.editorKey]
                    SettingRow(s.t("节点名称", "Node name"), entry?.let { s.t(it.zh, it.en) } ?: node.editorKey)
                    SettingRow(s.t("节点类型", "Node type"), node.editorKey)
                    SettingRow(s.t("节点 ID", "Node ID"), node.editorId)
                    NodeColorProperties(s, node)
                    HorizontalDivider()
                    Text(s.t("端口与连线", "Ports and connections"), style = MaterialTheme.typography.titleSmall)
                    EditorPort.entries.filter { s.ports.canUse(node, it) }.forEach { port ->
                        SettingRow(s.portTitle(port), null, {
                            s.pending = WireEnd(node.editorId, port)
                            s.panel = EditorPanel.Connect
                        }) { Icon(Icons.Default.AddLink, null) }
                    }
                    s.graph.edges.filter { it.editorFrom == node.editorId || it.editorTo == node.editorId }.forEach { connection ->
                        SettingRow(s.endpoint(connection.editorFrom) + " → " + s.endpoint(connection.editorTo),
                            if (connection.editorKind == "control") s.t("控制", "Control") else s.t("媒体", "Media"),
                            { s.pickEdge(connection.editorId) }) {
                            LiquidIconButton({ s.edit { edges.removeAll { it.editorId == connection.editorId } } }) {
                                Icon(Icons.Default.LinkOff, s.t("断开连线", "Disconnect"))
                            }
                        }
                    }
                    HorizontalDivider()
                    MoveButtons(s, setOf(node.editorId))
                    DeleteSelectionButton(s)
                }
            }
            block != null -> key(block.editorId) {
                Panel { BlockProperties(s, block) }
                Panel { MoveButtons(s, block.childIds.toSet()) }
            }
            edge != null -> Panel {
                Text(s.endpoint(edge.editorFrom) + " → " + s.endpoint(edge.editorTo), style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold))
                if (edge.editorKind == "data" && !edge.has("fromPort") && !edge.has("toPort")) {
                    LiquidActionButton({ s.tools() }) { Text(s.t("在此处插入节点", "Insert node here")) }
                }
                EditorJson(edge)
            }
        }
        if (node == null) DeleteSelectionButton(s)
    }
}

@Composable
private fun NodeColorProperties(s: EditorSession, node: JSONObject) {
    Text(s.t("节点颜色", "Node color"), style = MaterialTheme.typography.titleSmall)
    val params = node.editorParams
    val palette = listOf(null to s.t("默认", "Default"), 0xFFEF4444L to s.t("红", "Red"),
        0xFF3B82F6L to s.t("蓝", "Blue"), 0xFF10B981L to s.t("绿", "Green"),
        0xFFF59E0BL to s.t("橙", "Orange"), 0xFF8B5CF6L to s.t("紫", "Purple"))
    FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        palette.forEach { (argb, label) ->
            AppFilterChip(if (argb == null) params.isNull("node_color") else params.optLong("node_color") == argb, {
                s.edit { node(node.editorId)?.let { it.put("params", it.editorParams.put("node_color", argb)) } }
            }, { Text(label, maxLines = 1, softWrap = false, style = MaterialTheme.typography.labelSmall.copy(fontSize = 12.sp)) },
                Modifier.heightIn(min = 24.dp),
                leadingIcon = if (argb != null) ({ Box(Modifier.size(8.dp).background(Color(argb), CircleShape)) }) else null)
        }
    }
}

@Composable
private fun DeleteSelectionButton(s: EditorSession) {
    LiquidOutlinedButton({ s.panel = EditorPanel.Delete }, Modifier.fillMaxWidth()) {
        Text(when {
            s.edge != null -> s.t("断开连线", "Disconnect")
            s.block != null -> s.t("解散逻辑块", "Ungroup block")
            else -> s.t("删除节点", "Delete node")
        }, color = MaterialTheme.colorScheme.error)
    }
}

@Composable
private fun MoveButtons(s: EditorSession, ids: Set<String>) {
    Text(s.t("移动一个网格", "Move one grid step"))
    Row(Modifier.horizontalScroll(rememberScrollState())) {
        listOf(
            Triple(Icons.Default.ArrowBackIosNew, s.t("向左", "Left"), -1 to 0),
            Triple(Icons.Default.ArrowUpward, s.t("向上", "Up"), 0 to -1),
            Triple(Icons.Default.ArrowDownward, s.t("向下", "Down"), 0 to 1),
            Triple(Icons.AutoMirrored.Filled.ArrowForwardIos, s.t("向右", "Right"), 1 to 0),
        ).forEach { (icon, label, direction) ->
            LiquidIconButton({ s.edit { move(ids, direction.first * GridStep, direction.second * GridStep) } }, Modifier.size(32.dp)) {
                Icon(icon, label, Modifier.size(14.dp))
            }
        }
    }
}

/** Probe only the control subgraph. An unfinished media form must not invalidate the gate display. */
internal fun editorSignal(graph: EditorGraph, id: String, now: LocalDateTime = LocalDateTime.now()): Boolean? {
    val nodes = graph.nodes.associateBy { it.editorId }
    val incoming = graph.edges.filter { it.editorKind == "control" }.groupBy { it.editorTo }
    val stack = mutableSetOf<String>()
    val known = mutableMapOf<String, Boolean?>()
    fun evaluate(key: String): Boolean? {
        if (key in known) return known[key]
        val raw = nodes[key] ?: return null
        if (raw.editorGate.isBlank()) return true
        if (stack.size >= 256 || !stack.add(key)) return null
        val value = try {
            val gate = ExecutionNode(raw)
            incoming[key].orEmpty().forEach { wire ->
                // Use a constant carrier for the signal, independent of the upstream media parameters.
                val input = ExecutionNode(JSONObject().put("id", wire.editorFrom).put("type", "start").put("gate", "const1"))
                input.signal = evaluate(wire.editorFrom)
                gate.controls.add(input)
            }
            gateSignal(gate, now)
        } catch (_: IllegalArgumentException) { null } finally { stack.remove(key) }
        known[key] = value
        return value
    }
    return evaluate(id)
}

@Composable
private fun GateProperties(s: EditorSession, node: JSONObject) {
    val p = node.editorParams
    fun update(field: String, value: Any) {
        s.edit { node(node.editorId)?.let { it.put("params", it.editorParams.put(field, value)) } }
    }
    val gate = node.editorGate
    var now by remember { mutableStateOf(LocalDateTime.now()) }
    val signal = remember(s.graph, now) { editorSignal(s.graph, node.editorId, now) }
    val level = when (signal) { true -> "1"; false -> "0"; null -> s.t("未知", "Unknown") }
    val inputs = s.graph.edges.count { it.editorKind == "control" && it.editorTo == node.editorId }
    SettingRow(s.t("当前信号 $level", "Current signal $level"),
        s.t("已连接 $inputs / ${editorGateInputs[gate] ?: 0} 个输入", "$inputs / ${editorGateInputs[gate] ?: 0} inputs connected"),
        { now = LocalDateTime.now() }) { Icon(Icons.Default.Refresh, s.t("重新探测", "Probe again")) }
    when (gate) {
        "random" -> {
            IntField(s.t("概率 (%)", "Probability (%)"), p.optInt("probability", 50), 0..100) { update("probability", it) }
            Text(s.t("同一节点 ID 的结果固定。", "The same node ID yields a repeatable result."))
        }
        "filenameMatch", "extensionMatch" -> {
            TextFieldRow(s.t("待匹配文本", "Text to match"), p.optString("text")) { update("text", it) }
            TextFieldRow(if (gate == "filenameMatch") s.t("包含文本", "Contains") else s.t("后缀", "Ends with"),
                p.optString("pattern")) { update("pattern", it) }
        }
        "timeTrigger" -> TimeFields(s, p, ::update)
        "const1", "const0" -> Text(s.t("恒定输出 $level", "Always outputs $level"))
        "not" -> Text("0 → 1     1 → 0")
        "and", "or", "nand", "nor", "xor", "xnor" -> {
            val table = when (gate) {
                "and" -> "0001"; "or" -> "0111"; "nand" -> "1110"; "nor" -> "1000"; "xor" -> "0110"; else -> "1001"
            }
            Text(s.t("真值表", "Truth table"))
            Text((0..3).joinToString("     ") { "${it / 2}${it % 2} → ${table[it]}" })
        }
        else -> EditorJson(node)
    }
}

@Composable
private fun TimeFields(s: EditorSession, params: JSONObject, edit: (String, Any) -> Unit) {
    val context = LocalContext.current
    val date = params.optString("tt_date")
    val initial = runCatching { LocalDate.parse(date) }.getOrDefault(LocalDate.now())
    SettingRow(s.t("日期", "Date"), date.ifBlank { s.t("每天", "Every day") }, {
        DatePickerDialog(context, { _, year, month, day -> edit("tt_date", LocalDate.of(year, month + 1, day).toString()) },
            initial.year, initial.monthValue - 1, initial.dayOfMonth).show()
    }) {
        if (date.isNotEmpty()) LiquidIconButton({ edit("tt_date", "") }) { Icon(Icons.Default.Clear, s.t("每天", "Every day")) }
    }
    for (name in listOf("tt_start", "tt_end")) {
        val start = name == "tt_start"
        val text = params.optString(name)
        val time = runCatching { LocalTime.parse(text) }.getOrDefault(LocalTime.of(9, 0))
        SettingRow(if (start) s.t("开始时间", "Start time") else s.t("结束时间", "End time"),
            text.ifBlank { if (start) s.t("未设置，输出 0", "Unset, outputs 0") else s.t("仅开始时刻", "Exact start time") }, {
                TimePickerDialog(context, { _, h, m ->
                    edit(name, LocalTime.of(h, m).format(DateTimeFormatter.ofPattern("HH:mm", Locale.ROOT)))
                }, time.hour, time.minute, true).show()
            }) {
            if (text.isNotEmpty()) LiquidIconButton({ edit(name, "") }) { Icon(Icons.Default.Clear, s.t("清空时间", "Clear time")) }
        }
    }
    Text(s.t("结束早于开始时，时间段跨越午夜。", "An earlier end time crosses midnight."))
}

@Composable
private fun TextFieldRow(label: String, value: String, change: (String) -> Unit) =
    AppTextField(value, change, Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true)

@Composable
private fun IntField(label: String, value: Int, range: IntRange, change: (Int) -> Unit) {
    var draft by remember(label) { mutableStateOf(value.toString()) }
    val valid = draft.toIntOrNull()?.let { it in range } == true
    AppTextField(draft, {
        draft = it
        it.toIntOrNull()?.takeIf { n -> n in range }?.let(change)
    }, Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true, isError = !valid,
        supportingText = if (!valid) ({ Text("${range.first} … ${range.last}") }) else null,
        keyboardOptions = KeyboardOptions(keyboardType = if (range.first < 0) KeyboardType.Text else KeyboardType.Number))
}

@Composable
private fun BlockProperties(s: EditorSession, block: JSONObject) {
    val p = block.editorParams
    fun update(name: String, value: Any) {
        s.edit { block(block.editorId)?.let { it.put("params", it.editorParams.put(name, value)) } }
    }
    Text(s.blockName(block), style = MaterialTheme.typography.titleMedium)
    TextFieldRow(s.t("逻辑块名称", "Block name"), block.optString("name")) { name ->
        s.edit { block(block.editorId)?.put("name", name) }
    }
    ToggleRow(s.t("折叠", "Collapsed"), block.editorCollapsed) { update("collapsed", it) }
    when (block.editorType) {
        "condition" -> {
            Text(s.t("判断字段", "Field"))
            EditorChoiceRow(linkedMapOf(
                "extension" to s.t("扩展名", "Extension"), "filename" to s.t("文件名", "File name"),
                "fileSize" to s.t("文件大小（字节）", "File size (bytes)"), "inputPath" to s.t("完整路径", "Full path"),
                "parentDir" to s.t("所在目录", "Parent directory"),
            ), p.optString("condField", "extension")) { update("condField", it) }
            EditorChoiceRow(linkedMapOf(
                "eq" to "=", "ne" to "≠", "contains" to s.t("包含", "Contains"), "startsWith" to s.t("开头", "Starts with"),
                "endsWith" to s.t("结尾", "Ends with"), "gt" to ">", "lt" to "<", "ge" to "≥", "le" to "≤",
            ), p.optString("condOp", "eq")) { update("condOp", it) }
            TextFieldRow(s.t("比较值", "Compare with"), p.optString("condValue")) { update("condValue", it) }
            ToggleRow(s.t("不满足时终止任务", "Stop task if false"), p.optString("condElse") == "stop",
                s.t("关闭时跳过块内操作", "Otherwise skip this block")) { update("condElse", if (it) "stop" else "skip") }
        }
        "loop", "selectiveLoop" -> {
            val range = p.optString("countMode") == "range"
            ToggleRow(s.t("使用区间", "Use a range"), range) { update("countMode", if (it) "range" else "count") }
            if (range) {
                IntField(s.t("起始序号", "From"), p.optInt("from", 1), Int.MIN_VALUE..Int.MAX_VALUE) { update("from", it) }
                IntField(s.t("结束序号", "To"), p.optInt("to", 10), Int.MIN_VALUE..Int.MAX_VALUE) { update("to", it) }
                IntField(s.t("步长", "Step"), p.optInt("step", 1), 1..Int.MAX_VALUE) { update("step", it) }
            } else IntField(s.t("循环次数", "Count"), p.optInt("count", 10), 1..10000) { update("count", it) }
            Text(s.t("共 ${p.editorCount()} 轮。用 {i}、{i0}、{n} 插入序号、下标和总数。",
                "${p.editorCount()} rounds. Use {i}, {i0} and {n} for sequence, index and count."))
            ToggleRow(s.t("累积上轮结果", "Use previous output"), p.optBoolean("accumulate")) { update("accumulate", it) }
            ToggleRow(s.t("单轮失败后继续", "Continue after a failed round"), p.optString("onError") == "continue") {
                update("onError", if (it) "continue" else "stop")
            }
            IntField(s.t("重试次数", "Retries"), p.optInt("retries"), 0..10) { update("retries", it) }
            if (block.editorType == "selectiveLoop") {
                EditorChoiceRow(linkedMapOf("all" to s.t("全部", "All"), "manual" to s.t("手动", "Manual"),
                    "random" to s.t("随机（按全部执行）", "Random (runs all)")), p.optString("mode", "all")) { update("mode", it) }
                if (p.optString("mode") == "manual") {
                    val selection = p.optJSONArray("selections")?.objects().orEmpty()
                    Text(s.t("未勾选时执行全部节点。", "An empty selection runs all nodes."))
                    block.childIds.forEach { id ->
                        ToggleRow(s.endpoint(id), selection.any { it.optString("nodeId") == id }) { checked ->
                            val next = selection.filterNot { it.optString("nodeId") == id }.toMutableList()
                            if (checked) next.add(JSONObject().put("nodeId", id))
                            update("selections", JSONArray(next))
                        }
                    }
                }
            }
        }
        "group" -> Text(s.t("分组仅用于整理，整组可拖动和折叠。", "Drag or collapse the group without changing execution."))
        else -> EditorJson(block)
    }
    Text(block.childIds.joinToString { s.endpoint(it) })
}
