package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.LocalDateTime

/** An unconnected input is unknown. Only a definite false disables an operation. */
internal fun gateSignal(node: ExecutionNode, now: LocalDateTime): Boolean? {
    val values = node.controls.map { it.signal }
    val p = node.params
    return when (node.gate) {
        "const0" -> false
        "const1" -> true
        "timeTrigger" -> {
            val date = p.graphText("tt_date")
            if (date.isNotBlank() && date != now.toLocalDate().toString()) return false
            fun minutes(value: String): Int? {
                val h = value.substringBefore(':').toIntOrNull() ?: return null
                val m = value.substringAfter(':', "").toIntOrNull() ?: return null
                return if (h in 0..23 && m in 0..59) h * 60 + m else null
            }
            val current = now.hour * 60 + now.minute
            val start = minutes(p.graphText("tt_start")) ?: return false
            if (p.graphText("tt_end").isEmpty()) return current == start
            val end = minutes(p.graphText("tt_end")) ?: return false
            if (start <= end) current in start..end else current >= start || current <= end
        }
        "random" -> {
            // Flutter hashes UTF-16 code units with unsigned FNV-1a, once per gate id.
            val hash = node.id.fold(0x811c9dc5L) { v, c -> ((v xor c.code.toLong()) * 0x01000193) and 0xffffffffL }
            hash % 100 < p.graphNumber("probability", 50.0, 0.0, 100.0)
        }
        "filenameMatch", "extensionMatch" -> {
            val text = p.graphText("text")
            val pattern = p.graphText("pattern")
            text.isNotEmpty() && pattern.isNotEmpty() && if (node.gate == "filenameMatch") {
                text.contains(pattern, ignoreCase = true)
            } else text.endsWith(pattern, ignoreCase = true)
        }
        else -> {
            if (values.isEmpty()) return null
            val result = when (node.gate) {
                "not" -> values.first()?.not()
                "and", "nand" -> if (false in values) false else if (null in values) null else true
                "or", "nor" -> if (true in values) true else if (null in values) null else false
                else -> if (null in values) null else values.count { it == true } % 2 != 0
            }
            if (node.gate == "nand" || node.gate == "nor" || node.gate == "xnor") result?.not() else result
        }
    }
}

internal class ExecutionBlock(raw: JSONObject) {
    private val id = raw.graphText("id")
    private val type = raw.graphText("type")
    private val p = raw.optJSONObject("params") ?: JSONObject()
    private val repeating = type == "loop" || type == "selectiveLoop"
    private val range = repeating && p.graphText("countMode") == "range"
    private val base = if (range) p.optLong("from", 1) else 1L
    private val step = if (range) p.optLong("step", 1) else 1L
    val accumulate = p.optBoolean("accumulate")
    val retries = p.optInt("retries")
    val errorPolicy = p.graphText("onError", "stop")
    val selection = hashSetOf<String>()
    val count: Int

    private fun checkEnum(key: String, vararg choices: String) {
        require(!p.has(key) || p.graphText(key) in choices) { "$id 无效逻辑参数 / Invalid $key: ${p.opt(key)}" }
    }

    private fun checkInteger(key: String, min: Int = Int.MIN_VALUE, max: Int = Int.MAX_VALUE) {
        if (!p.has(key)) return
        val value = (p.opt(key) as? Number)?.toDouble()
        require(value != null && value in min.toDouble()..max.toDouble() && value % 1.0 == 0.0) {
            "$id 逻辑参数必须为范围内整数 / Invalid integer: $key"
        }
    }

    init {
        require(repeating || type == "group" || type == "condition") { "$id 未知逻辑块 / Unknown block: $type" }
        checkInteger("retries", 0, 10)
        checkEnum("onError", "stop", "continue")
        require(!p.has("accumulate") || p.opt("accumulate") is Boolean) { "$id accumulate 必须为布尔值 / Expected a boolean" }
        if (repeating) {
            checkEnum("mode", "all", "manual", "random")
            checkEnum("countMode", "count", "fixed", "range")
            checkInteger("count", 1, 10_000)
            checkInteger("from")
            checkInteger("to")
            checkInteger("step", 1)
        }
        if (type == "selectiveLoop") {
            val entries = p.graphArray("selections")
            for (index in 0 until entries.length()) {
                val node = entries.optJSONObject(index)?.graphText("nodeId")
                require(!node.isNullOrBlank()) { "$id 无效的选择项 / Invalid selection" }
                selection.add(node)
            }
        }
        if (type == "condition") {
            checkEnum("condField", "extension", "filename", "fileSize", "inputPath", "parentDir")
            checkEnum("condOp", "eq", "ne", "startsWith", "endsWith", "contains", "gt", "lt", "ge", "le")
            checkEnum("condElse", "skip", "stop")
            require(!p.has("condValue") || p.opt("condValue") is String) { "$id 条件值需要文本 / Expected a text condition" }
        }
        count = when {
            range -> ((p.optLong("to", 10) - base) / step + 1).coerceIn(1L, 10_000L).toInt()
            repeating -> p.optInt("count", 10)
            else -> 1
        }
    }

    fun iteration(index: Int) = GraphIteration(base + step * index, index, count)

    fun includes(node: ExecutionNode, source: String, last: Boolean): Boolean {
        // A selective/conditional block cannot drop a path's final writer (Flutter contract).
        if (last) return true
        if (type == "selectiveLoop" && p.graphText("mode") == "manual" && selection.isNotEmpty()) {
            return node.id in selection
        }
        // The Flutter editor explicitly treats selectiveLoop/random as all, preserving the chain.
        if (type != "condition") return true
        val normalized = source.replace('\\', '/')
        val name = normalized.substringAfterLast('/')
        val actual = when (p.graphText("condField")) {
            "filename" -> name
            "fileSize" -> File(source).length().toString()
            "inputPath" -> source
            "parentDir" -> normalized.substringBeforeLast('/', "").substringAfterLast('/')
            else -> name.substringAfterLast('.', "")
        }
        val expected = p.graphText("condValue").trim()
        val result = when (val operator = p.graphText("condOp", "eq")) {
            "eq" -> actual.equals(expected, ignoreCase = true)
            "ne" -> !actual.equals(expected, ignoreCase = true)
            "contains" -> actual.contains(expected, ignoreCase = true)
            "startsWith" -> actual.startsWith(expected, ignoreCase = true)
            "endsWith" -> actual.endsWith(expected, ignoreCase = true)
            else -> {
                val a = actual.toDoubleOrNull()
                val b = expected.toDoubleOrNull()
                a != null && b != null && a.isFinite() && b.isFinite() && when (operator) {
                    "lt" -> a < b
                    "le" -> a <= b
                    "gt" -> a > b
                    else -> a >= b
                }
            }
        }
        require(result || p.graphText("condElse") != "stop") { "$id 条件未满足，已中止 / Condition failed: $expected" }
        return result
    }
}

private val iterationToken = Regex("""\{(i0?|n)(?::(\d+))?}""")

internal class GraphIteration(val sequence: Long, val index: Int, val total: Int) {
    fun replace(text: String): String = iterationToken.replace(text) { match ->
        val value = when (match.groupValues[1]) {
            "i" -> sequence.toString()
            "i0" -> index.toString()
            else -> total.toString()
        }
        val width = match.groupValues[2].ifEmpty { "0" }.toIntOrNull()
        require(width != null && width in 0..64) { "循环变量填充宽度无效 / Invalid loop padding" }
        value.padStart(width, '0')
    }

    fun replaceValues(value: Any): Any = when (value) {
        is JSONObject -> JSONObject().apply {
            value.keys().forEach { key -> put(key, replaceValues(value.get(key))) }
        }
        is JSONArray -> JSONArray().apply {
            for (i in 0 until value.length()) put(replaceValues(value.get(i)))
        }
        is String -> if ('{' in value) replace(value) else value
        else -> value
    }
}
