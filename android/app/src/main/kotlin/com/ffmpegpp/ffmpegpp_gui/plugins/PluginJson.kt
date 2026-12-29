package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer

internal fun JSONArray?.pluginValues(): List<Any> = if (this == null) emptyList() else List(length()) { get(it) }
internal fun JSONObject.pluginNames() = keys().asSequence().toSet()
internal fun JSONObject.pluginItems(key: String) = optJSONArray(key).pluginValues().map { it as JSONObject }
internal fun JSONObject.pluginStrings(key: String) = optJSONArray(key).pluginValues().map { it as String }
internal fun JSONObject.pluginOnly(vararg names: String) = require(pluginNames().all { it in names }) { "Unknown property" }
internal fun JSONObject.pluginText(key: String, limit: Int = 128): String {
    val value = get(key)
    require(value is String && value.isNotBlank() && value.length <= limit && '\u0000' !in value) { "Invalid $key" }
    return value
}

internal fun pluginEqual(a: Any?, b: Any?): Boolean = when {
    a is JSONObject && b is JSONObject -> a.length() == b.length() && a.keys().asSequence().all {
        b.has(it) && pluginEqual(a.get(it), b.get(it))
    }
    a is JSONArray && b is JSONArray -> a.length() == b.length() && (0 until a.length()).all { pluginEqual(a.get(it), b.get(it)) }
    a is Number && b is Number -> a.toDouble() == b.toDouble()
    else -> a == b
}

/** Android's JSONTokener permits duplicate names, comments and trailing input. Scan
 * strict JSON first so the host, market and native module agree on what was signed. */
internal fun pluginJson(bytes: ByteArray): Any {
    val text = Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
    var pos = 0
    fun peek() = text.getOrNull(pos) ?: '\u0000'
    fun space() { while (peek() in " \t\r\n") pos++ }
    fun expect(ch: Char) { require(peek() == ch) { "Invalid JSON @$pos" }; pos++ }
    fun string() {
        expect('"')
        while (peek() != '"') {
            val c = peek()
            require(c >= ' ')
            pos++
            if (c == '\\') {
                val escaped = peek()
                require(escaped in "\"\\/bfnrtu")
                pos++
                if (escaped == 'u') repeat(4) { require(peek() in "0123456789abcdefABCDEF"); pos++ }
            }
        }
        pos++
    }
    fun digits() {
        require(peek() in '0'..'9')
        do { pos++ } while (peek() in '0'..'9')
    }
    fun value(depth: Int) {
        require(depth <= 32) { "JSON nesting limit" }
        space()
        when (val c = peek()) {
            '{', '[' -> {
                val end = if (c == '{') '}' else ']'
                val seen = if (c == '{') hashSetOf<String>() else null
                pos++
                space()
                var count = 0
                if (peek() != end) while (true) {
                    require(++count <= 10000)
                    if (seen != null) {
                        val start = pos
                        string()
                        val raw = text.substring(start + 1, pos - 1)
                        val name = if ('\\' in raw) JSONArray("[\"$raw\"]").getString(0) else raw
                        require(seen.add(name)) { "Duplicate JSON key: $name" }
                        space()
                        expect(':')
                    }
                    value(depth + 1)
                    space()
                    if (peek() != ',') break
                    pos++
                    space()
                }
                expect(end)
            }
            '"' -> string()
            'n', 't', 'f' -> (if (c == 'n') "null" else if (c == 't') "true" else "false").forEach { expect(it) }
            else -> {
                val start = pos
                if (peek() == '-') pos++
                if (peek() == '0') pos++ else digits()
                if (peek() == '.') { pos++; digits() }
                if (peek() in "Ee") {
                    pos++
                    if (peek() in "+-") pos++
                    digits()
                }
                require(pos - start <= 128 && text.substring(start, pos).toDouble().isFinite())
            }
        }
    }
    space()
    val first = peek()
    value(0)
    space()
    require(pos == text.length && first in "[{") { "Expected a JSON object or array" }
    return if (first == '{') JSONObject(text) else JSONArray(text)
}

/** Evaluate the subset used by the bundled v1 schemas. Only packaged schema
 * references are resolved. There is no lookup in a plugin or on the network. */
internal class PluginSchemas(load: (String) -> String) {
    private val docs = listOf("manifest", "theme", "ai-config", "language", "icon-pack", "agent-skills")
        .associate { "$it.schema.json" to JSONObject(load("schema__$it.schema.json")) }
    private val patterns = java.util.concurrent.ConcurrentHashMap<String, Regex>()
    fun check(manifest: JSONObject) {
        val root = docs.getValue("manifest.schema.json")
        validate(manifest, root, root, "manifest")
    }
    private fun validate(value: Any, schema: JSONObject, root: JSONObject, path: String) {
        fun valid(ok: Boolean) = require(ok) { "插件清单字段无效 / Invalid field: $path" }
        fun matches(rule: JSONObject, candidate: Any = value): Boolean = try {
            validate(candidate, rule, root, path)
            true
        } catch (_: IllegalArgumentException) { false }
        if (schema.has("\$ref")) {
            val ref = schema.getString("\$ref")
            if (ref.startsWith("#/\$defs/")) validate(value, root.getJSONObject("\$defs").getJSONObject(ref.substringAfterLast('/')), root, path)
            else docs.getValue(ref).let { validate(value, it, it, path) }
        }
        val type = schema.opt("type")
        if (type != null) valid((if (type is JSONArray) type.pluginValues() else listOf(type)).any {
            when (it) {
                "object" -> value is JSONObject
                "array" -> value is JSONArray
                "integer" -> value is Number && value.toDouble() % 1.0 == 0.0
                "number" -> value is Number && value.toDouble().isFinite()
                "boolean" -> value is Boolean
                "string" -> value is String
                "null" -> value === JSONObject.NULL
                else -> false
            }
        })
        if (schema.has("const")) valid(pluginEqual(value, schema.get("const")))
        schema.optJSONArray("enum")?.let { valid(value in it.pluginValues()) }
        when (value) {
            is JSONObject -> {
                valid(value.length() in schema.optInt("minProperties", 0)..schema.optInt("maxProperties", 10000))
                schema.pluginStrings("required").forEach { require(value.has(it)) { "Missing $path.$it" } }
                val properties = schema.optJSONObject("properties")
                val extra = schema.opt("additionalProperties")
                val names = schema.optJSONObject("propertyNames")
                for (name in value.keys()) {
                    if (names != null) validate(name, names, root, path)
                    val rule = properties?.optJSONObject(name) ?: extra
                    require(rule != false) { "Unknown field: $path.$name" }
                    if (rule is JSONObject) validate(value.get(name), rule, root, "$path.$name")
                }
            }
            is JSONArray -> {
                valid(value.length() in schema.optInt("minItems", 0)..schema.optInt("maxItems", 10000))
                schema.optJSONObject("items")?.let { rule ->
                    for (i in 0 until value.length()) validate(value.get(i), rule, root, "$path[$i]")
                }
                if (schema.optBoolean("uniqueItems")) valid(value.pluginValues().toSet().size == value.length())
                schema.optJSONObject("contains")?.let { rule -> valid(value.pluginValues().any { matches(rule, it) }) }
            }
            is Number -> valid(value.toDouble() in schema.optDouble("minimum", -Double.MAX_VALUE)..schema.optDouble("maximum", Double.MAX_VALUE))
            is String -> {
                valid(value.length in schema.optInt("minLength", 0)..schema.optInt("maxLength", pluginJsonLimit) && '\u0000' !in value)
                if (schema.has("pattern")) {
                    val pattern = schema.getString("pattern")
                    valid(patterns.getOrPut(pattern) { Regex(pattern) }.containsMatchIn(value))
                }
            }
        }
        schema.optJSONObject("not")?.let { valid(!matches(it)) }
        if (schema.has("anyOf")) valid(schema.pluginItems("anyOf").any { matches(it) })
        if (schema.has("oneOf")) valid(schema.pluginItems("oneOf").count { matches(it) } == 1)
        schema.pluginItems("allOf").forEach { validate(value, it, root, path) }
        schema.optJSONObject("if")?.let { condition ->
            schema.optJSONObject(if (matches(condition)) "then" else "else")?.let { validate(value, it, root, path) }
        }
    }
}
