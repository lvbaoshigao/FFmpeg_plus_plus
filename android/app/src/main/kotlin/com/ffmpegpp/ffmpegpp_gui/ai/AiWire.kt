package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.IOException

internal data class AiImage(val mime: String, val data: String)
internal data class AiCall(val id: String, val name: String, val args: JSONObject)
internal data class AiToolResult(val call: AiCall, val text: String, val failed: Boolean = false)
internal data class AiTurn(val role: String, val text: String, val images: List<AiImage> = emptyList(),
    val calls: List<AiCall> = emptyList(), val results: List<AiToolResult> = emptyList(), val reasoning: String = "")
internal data class AiReply(val text: String, val reasoning: String, val calls: List<AiCall>, val usage: Int, val limited: Boolean)

private fun toolSchema(actions: List<String>, api: AiProtocol): JSONObject {
    val action = JSONObject().put("type", "string").put("enum", JSONArray(actions))
    val args = JSONObject().put("type", "array").put("items", JSONObject().put("type", "string"))
        .put("description", "Positional strings. Encode objects and arrays as JSON strings. edit_graph takes one JSON array string.")
    val schema = JSONObject().put("type", "object").put("properties", JSONObject().put("action", action).put("arguments", args))
        .put("required", JSONArray(listOf("action", "arguments"))).put("additionalProperties", false)
    val tool = JSONObject().put("name", "pipeline_tool")
        .put("description", "Inspect the active FFmpeg++ project or request an approved operation. Returns JSON or error. Use [] for no arguments.")
        .put(if (api == AiProtocol.Messages) "input_schema" else "parameters", schema)
    return when (api) {
        AiProtocol.Messages -> tool
        AiProtocol.Chat -> JSONObject().put("type", "function").put("function", tool)
        AiProtocol.Responses -> tool.put("type", "function")
    }
}

internal fun aiPayload(p: AiProfile, model: AiModel, system: String, turns: List<AiTurn>, actions: List<String>, limit: Int): JSONObject {
    val api = p.protocol
    val rows = JSONArray()
    val body = JSONObject().put("model", model.id).put("stream", true)
        .put(if (api == AiProtocol.Responses) "max_output_tokens" else "max_tokens", limit)
        .put("temperature", model.temperature ?: p.temperature).put("top_p", model.topP)
    if (actions.isNotEmpty()) body.put("tools", JSONArray().put(toolSchema(actions, api)))
    when (api) {
        AiProtocol.Chat -> rows.put(JSONObject().put("role", "system").put("content", system))
        AiProtocol.Messages -> body.put("system", system)
        AiProtocol.Responses -> body.put("instructions", system).put("store", false)
    }
    for (turn in turns) {
        if (turn.results.isNotEmpty()) {
            val blocks = JSONArray()
            for (r in turn.results) when (api) {
                AiProtocol.Chat -> rows.put(JSONObject().put("role", "tool").put("tool_call_id", r.call.id).put("content", r.text))
                AiProtocol.Messages -> blocks.put(JSONObject().put("type", "tool_result").put("tool_use_id", r.call.id)
                    .put("content", r.text).put("is_error", r.failed))
                AiProtocol.Responses -> rows.put(JSONObject().put("type", "function_call_output").put("call_id", r.call.id).put("output", r.text))
            }
            if (blocks.length() > 0) rows.put(JSONObject().put("role", "user").put("content", blocks))
            continue
        }
        val blocks = JSONArray()
        if (turn.text.isNotBlank()) blocks.put(JSONObject().put("type", if (api == AiProtocol.Responses) "input_text" else "text").put("text", turn.text))
        for (image in turn.images) {
            val uri = "data:${image.mime};base64,${image.data}"
            blocks.put(when (api) {
                AiProtocol.Messages -> JSONObject().put("type", "image").put("source", JSONObject().put("type", "base64")
                    .put("media_type", image.mime).put("data", image.data))
                AiProtocol.Chat -> JSONObject().put("type", "image_url").put("image_url", JSONObject().put("url", uri))
                AiProtocol.Responses -> JSONObject().put("type", "input_image").put("image_url", uri)
            })
        }
        val message = JSONObject().put("role", turn.role)
        when (api) {
            AiProtocol.Chat -> {
                if (turn.calls.isNotEmpty()) {
                    message.put("tool_calls", JSONArray(turn.calls.map { c -> JSONObject().put("id", c.id).put("type", "function")
                        .put("function", JSONObject().put("name", c.name).put("arguments", c.args.toString())) }))
                    if (turn.reasoning.isNotBlank()) message.put("reasoning_content", turn.reasoning)
                }
                if (blocks.length() > 0 || turn.calls.isNotEmpty()) rows.put(message.put("content", when {
                    turn.images.isNotEmpty() -> blocks
                    turn.text.isBlank() -> JSONObject.NULL
                    else -> turn.text
                }))
            }
            AiProtocol.Messages -> {
                for (c in turn.calls) blocks.put(JSONObject().put("type", "tool_use").put("id", c.id).put("name", c.name).put("input", c.args))
                if (blocks.length() > 0) rows.put(message.put("content", blocks))
            }
            AiProtocol.Responses -> {
                if (blocks.length() > 0) rows.put(message.put("content", if (turn.images.isEmpty()) turn.text else blocks))
                for (c in turn.calls) rows.put(JSONObject().put("type", "function_call").put("call_id", c.id)
                    .put("name", c.name).put("arguments", c.args.toString()))
            }
        }
    }
    return body.put(if (api == AiProtocol.Responses) "input" else "messages", rows)
}

/** Retry only explicit option rejections, before any response event was delivered. */
internal fun adjustAiRequest(body: JSONObject, error: String): Boolean {
    val detail = error.lowercase()
    if (!listOf("not support", "unsupported", "unknown", "unrecognized", "invalid", "not allowed", "not permitted", "cannot", "may not", "not compatible").any { it in detail }) return false
    return when {
        "max_tokens" in detail && body.has("max_tokens") && "max_completion_tokens" in detail -> {
            body.put("max_completion_tokens", body.remove("max_tokens")); true
        }
        "temperature" in detail && body.has("temperature") -> { body.remove("temperature"); true }
        "top_p" in detail && body.has("top_p") -> { body.remove("top_p"); true }
        "tools" in detail && body.has("tools") -> { body.remove("tools"); true }
        "stream" in detail && body.optBoolean("stream") -> { body.put("stream", false); true }
        else -> false
    }
}

private class CallParts {
    var id = ""
    var name = ""
    val json = StringBuilder()
    var input: JSONObject? = null
    fun identify(key: String, tool: String) {
        if (key.isNotBlank()) { require(id.isEmpty() || id == key); id = key }
        if (tool.isNotBlank()) { require(name.isEmpty() || name == tool); name = tool }
    }
    fun append(delta: String) { require(json.length + delta.length <= 256 * 1024); json.append(delta) }
    fun build(): AiCall {
        require(id.isNotBlank() && name.isNotBlank())
        return AiCall(id, name, if (json.isNotEmpty()) JSONObject(json.toString()) else requireNotNull(input))
    }
}

/** Decode SSE and single-document fallbacks. Incomplete streams can display text but never run actions. */
internal class AiDecoder(private val api: AiProtocol, private val onDelta: (String, String) -> Unit = { _, _ -> }) {
    private val text = StringBuilder()
    private val details = StringBuilder()
    private val parts = sortedMapOf<Int, CallParts>()
    private var ended = false
    private var limited = false
    private var usage = 0
    private var inputTokens = 0
    private fun part(index: Int): CallParts {
        require(index in 0..1024 && (index in parts || parts.size < 128))
        return parts.getOrPut(index) { CallParts() }
    }
    private fun add(content: String = "", reasoning: String = "") {
        if (content.isEmpty() && reasoning.isEmpty()) return
        require(text.length + details.length + content.length + reasoning.length <= 1024 * 1024)
        text.append(content); details.append(reasoning)
        onDelta(content, reasoning)
    }
    private fun tokens(obj: JSONObject) {
        val u = obj.optJSONObject("usage") ?: return
        inputTokens = u.optInt("input_tokens", inputTokens)
        usage = u.optInt("total_tokens", inputTokens + u.optInt("output_tokens"))
    }
    private fun chat(obj: JSONObject) {
        val choice = obj.optJSONArray("choices")?.optJSONObject(0) ?: return
        val payload = choice.optJSONObject("delta") ?: choice.optJSONObject("message") ?: JSONObject()
        add(payload.aiString("content"), payload.aiString("reasoning_content", payload.aiString("reasoning")))
        payload.aiRows("tool_calls").forEachIndexed { i, c ->
            val f = c.getJSONObject("function")
            val call = part(c.optInt("index", i))
            call.identify(c.aiString("id"), f.aiString("name"))
            call.append(f.aiString("arguments"))
        }
        val reason = choice.aiString("finish_reason")
        if (reason.isNotEmpty()) {
            ended = true
            limited = reason !in listOf("stop", "tool_calls", "function_call", "end_turn")
        }
        if (choice.has("message")) ended = true
    }
    private fun messageBlock(block: JSONObject, index: Int) {
        when (block.aiString("type")) {
            "text" -> add(block.aiString("text"))
            "thinking" -> add(reasoning = block.aiString("thinking"))
            "tool_use" -> part(index).apply { identify(block.aiString("id"), block.aiString("name")); input = block.optJSONObject("input") }
        }
    }
    private fun messages(obj: JSONObject) {
        val index = obj.optInt("index")
        val delta = obj.optJSONObject("delta")
        when (obj.aiString("type")) {
            "message" -> { obj.aiRows("content").forEachIndexed { i, b -> messageBlock(b, i) }; ended = true }
            "message_start" -> obj.optJSONObject("message")?.let(::tokens)
            "content_block_start" -> messageBlock(obj.getJSONObject("content_block"), index)
            "content_block_delta" -> if (delta != null) {
                add(delta.aiString("text"), delta.aiString("thinking"))
                partIfJson(delta, index)
            }
            "message_stop" -> ended = true
        }
        if (delta?.aiString("stop_reason") == "max_tokens" || obj.aiString("stop_reason") == "max_tokens") limited = true
    }
    private fun partIfJson(delta: JSONObject, index: Int) {
        if (delta.has("partial_json")) part(index).append(delta.aiString("partial_json"))
    }
    private fun responseItem(item: JSONObject, index: Int, includeText: Boolean) {
        when (item.aiString("type")) {
            "function_call" -> part(index).apply {
                identify(item.aiString("call_id"), item.aiString("name"))
                if (json.isEmpty()) append(item.aiString("arguments"))
            }
            "message" -> if (includeText) item.aiRows("content").forEach { add(it.aiString("text")) }
        }
    }
    private fun responses(obj: JSONObject) {
        val index = obj.optInt("output_index")
        when (obj.aiString("type")) {
            "response.output_text.delta" -> add(obj.aiString("delta"))
            "response.reasoning_summary_text.delta" -> add(reasoning = obj.aiString("delta"))
            "response.output_item.added", "response.output_item.done" -> responseItem(obj.getJSONObject("item"), index, false)
            "response.function_call_arguments.delta" -> part(index).append(obj.aiString("delta"))
            "response.function_call_arguments.done" -> part(index).apply { if (json.isEmpty()) append(obj.aiString("arguments")) }
            "response.failed" -> throw IOException("Provider error")
            "response.incomplete" -> { limited = true; ended = true }
            else -> {
                val output = obj.optJSONObject("response") ?: obj
                if (obj.aiString("type") == "response.completed" || obj.has("output")) {
                    if (output.aiString("status") == "failed") throw IOException("Provider error")
                    val needText = text.isEmpty()
                    output.aiRows("output").forEachIndexed { i, row -> responseItem(row, i, needText) }
                    tokens(output); ended = true; limited = output.aiString("status") == "incomplete"
                }
            }
        }
    }
    private fun event(payload: String) {
        if (payload.trim() == "[DONE]") { ended = true; return }
        val obj = JSONObject(payload)
        if (!obj.isNull("error") || obj.aiString("type") == "error") throw IOException("Provider error")
        tokens(obj)
        when (api) {
            AiProtocol.Chat -> chat(obj)
            AiProtocol.Messages -> messages(obj)
            AiProtocol.Responses -> responses(obj)
        }
    }
    fun decode(reader: BufferedReader): AiReply {
        val raw = StringBuilder()
        val data = StringBuilder()
        fun flush() { if (data.isNotBlank()) event(data.toString()); data.clear() }
        while (true) {
            val line = reader.readLine()?.removePrefix("\uFEFF") ?: break
            when {
                line.isBlank() -> flush()
                line.startsWith("data:") -> {
                    // Some compatible gateways omit the empty line between complete JSON packets.
                    if (data.isNotEmpty() && data.trimEnd().lastOrNull() == '}' && runCatching { JSONObject(data.toString()) }.isSuccess) flush()
                    data.append(line.substringAfter(':').trimStart()).append('\n')
                }
                line.startsWith(':') || line.startsWith("event:") || line.startsWith("id:") || line.startsWith("retry:") -> Unit
                else -> raw.append(line).append('\n')
            }
            if (ended && (api != AiProtocol.Chat || line.contains("[DONE]"))) break
        }
        flush()
        if (raw.isNotBlank()) event(raw.toString())
        if (!ended || text.isBlank() && parts.isEmpty()) throw IOException("Incomplete response")
        val calls = if (limited) emptyList() else parts.values.map { it.build() }
        require(calls.map { it.id }.distinct().size == calls.size)
        return AiReply(text.toString(), details.toString(), calls, usage, limited)
    }
}
