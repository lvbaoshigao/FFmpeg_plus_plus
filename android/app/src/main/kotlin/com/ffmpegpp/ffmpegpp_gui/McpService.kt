package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.runtime.*
import fi.iki.elonen.NanoHTTPD
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.DataInputStream
import java.io.File
import java.net.InetAddress
import java.security.SecureRandom
import java.util.Base64

private val writeActions = setOf("clear_all", "undo", "redo", "save", "modify_node_params", "add_node",
    "delete_node", "connect_nodes", "disconnect_nodes", "cancel_tasks", "add_gate", "set_gate_params", "rename_node")
private val fileActions = setOf("list_directory", "read_file_info", "probe_video", "read_logs")
private val resources = mapOf("pipeline://current" to "Current Pipeline", "videos://loaded" to "Loaded Videos", "tasks://all" to "Task Queue")
private fun obj(vararg fields: Pair<String, Any?>) = JSONObject().apply {
    fields.forEach { (key, value) -> put(key, value ?: JSONObject.NULL) }
}

internal class McpService(private val app: MobileApp) {
    var editor: EditorSession? = null
    var endpoint by mutableStateOf("")
        private set
    var token by mutableStateOf("")
        private set
    var error by mutableStateOf("")
        private set
    private val lock = Mutex()
    @Volatile private var server: Http? = null
    private val tools by lazy {
        JSONArray(app.context.assets.open("mcp_tools.json").bufferedReader().use { it.readText() })
    }

    fun restart() = app.runJob {
        lock.withLock {
            val old = server
            server = null
            endpoint = ""
            token = ""
            error = ""
            withContext(Dispatchers.IO) { old?.stop() }
            val prefs = app.settings
            if (!prefs.optBoolean("mcpEnabled")) return@withLock
            val port = prefs.optInt("mcpPort", 3000)
            val host = prefs.optString("mcpHost", "127.0.0.1").trim().ifBlank { "127.0.0.1" }
            try {
                require(port in 1024..65535) { "Invalid port" }
                val secret = withContext(Dispatchers.IO) {
                    val address = InetAddress.getByName(host)
                    if (address.isLoopbackAddress) "" else Base64.getUrlEncoder().withoutPadding()
                        .encodeToString(ByteArray(32).also { SecureRandom().nextBytes(it) })
                }
                val next = Http(host, port, secret)
                withContext(Dispatchers.IO) { next.start(15000, true) }
                server = next
                endpoint = "http://$host:$port/mcp"
                token = secret
            } catch (e: Exception) {
                error = e.message ?: e.javaClass.simpleName
                app.log(error, "error", "mcp")
            }
        }
    }

    private inner class Http(host: String, port: Int, private val secret: String) : NanoHTTPD(host, port) {
        override fun serve(session: IHTTPSession): Response {
            fun respond(status: Response.Status, body: String = "") =
                newFixedLengthResponse(status, "application/json; charset=utf-8", body).apply { closeConnection(true) }
            if (this !== server || !app.settings.optBoolean("mcpEnabled")) return respond(Response.Status.SERVICE_UNAVAILABLE)
            if (session.method != Method.POST || session.uri !in listOf("/mcp", "/")) return respond(Response.Status.NOT_FOUND)
            if (session.headers["origin"] != null) return respond(Response.Status.FORBIDDEN)
            if (secret.isNotBlank()) {
                val provided = session.headers["authorization"]?.removePrefix("Bearer ") ?: session.headers["x-mcp-token"]
                if (provided != secret) return respond(Response.Status.UNAUTHORIZED)
            } else if (!InetAddress.getByName(session.remoteIpAddress).isLoopbackAddress) return respond(Response.Status.FORBIDDEN)
            val length = session.headers["content-length"]?.toIntOrNull() ?: 0
            if (length !in 1..1048576) return respond(Response.Status.BAD_REQUEST)
            return try {
                val body = ByteArray(length)
                DataInputStream(session.inputStream).readFully(body)
                val request = JSONTokener(body.decodeToString()).nextValue()
                val result = runBlocking {
                    withTimeout(250000) {
                        if (request is JSONArray && request.length() in 1..64) {
                            val replies = JSONArray()
                            for (i in 0 until request.length()) {
                                check(this@Http === server)
                                rpc(request.optJSONObject(i))?.let { replies.put(it) }
                            }
                            replies.takeIf { it.length() > 0 }
                        } else {
                            check(this@Http === server)
                            rpc(request as? JSONObject)
                        }
                    }
                }
                if (result == null) respond(Response.Status.ACCEPTED) else respond(Response.Status.OK, result.toString())
            } catch (_: Exception) { respond(Response.Status.BAD_REQUEST, rpcError(null, -32700, "Parse error").toString()) }
        }
    }

    private fun rpcError(id: Any?, code: Int, message: String) = obj("jsonrpc" to "2.0", "id" to id,
        "error" to obj("code" to code, "message" to message))

    internal suspend fun rpc(req: JSONObject?): JSONObject? {
        val id = req?.opt("id")
        if (req == null || req.optString("jsonrpc") != "2.0" || req.opt("method") !is String)
            return rpcError(id, -32600, "Invalid request")
        if (id == null) return null
        if (req.has("params") && req.optJSONObject("params") == null) return rpcError(id, -32602, "Invalid params")
        val params = req.optJSONObject("params") ?: JSONObject()
        val result = when (req.getString("method")) {
            "initialize" -> obj("protocolVersion" to (params.optString("protocolVersion").takeIf {
                it in listOf("2024-11-05", "2025-03-26", "2025-06-18") } ?: "2024-11-05"),
                "capabilities" to obj("tools" to obj(), "resources" to obj()),
                "serverInfo" to obj("name" to "ffmpegpp", "version" to BuildConfig.VERSION_NAME))
            "ping" -> obj()
            "tools/list" -> obj("tools" to tools)
            "resources/list" -> obj("resources" to JSONArray(resources.map { (uri, name) ->
                obj("uri" to uri, "name" to name, "mimeType" to "application/json") }))
            "resources/read" -> {
                val uri = params.optString("uri")
                if (!fileAccess || uri !in resources) return rpcError(id, -32002, "Resource unavailable")
                val text = withContext(Dispatchers.Main) {
                    when (uri) {
                        "pipeline://current" -> (editor?.graph?.document() ?: app.active?.graph ?: obj()).toString()
                        "videos://loaded" -> JSONArray(app.media.map { it.toJson() }).toString()
                        else -> jobs().toString()
                    }
                }
                obj("contents" to JSONArray().put(obj("uri" to uri, "text" to text, "mimeType" to "application/json")))
            }
            "tools/call" -> {
                val name = params.optString("name")
                val args = params.optJSONObject("arguments") ?: JSONObject()
                val schema = tools.objects().firstOrNull { it.optString("name") == name }?.getJSONObject("inputSchema")
                if (schema == null || (params.has("arguments") && params.optJSONObject("arguments") == null) ||
                    !validArguments(schema, args)) return rpcError(id, -32602, "Invalid tool arguments")
                val call = runCatching { withContext(Dispatchers.Main) { invoke(name, args) } }
                val text = call.fold({ it.toString() }, { it.message ?: "Request failed" })
                obj("content" to JSONArray().put(obj("type" to "text", "text" to text)), "isError" to call.isFailure)
            }
            else -> return rpcError(id, -32601, "Method not found")
        }
        return obj("jsonrpc" to "2.0", "id" to id, "result" to result)
    }

    private val fileAccess get() = app.settings.optBoolean("mcpAllowFsAccess", true)
    private fun jobs() = JSONArray(app.queue.tasks.map { task ->
        obj("id" to task.id, "status" to task.status.name, "progress" to task.progress,
            "filename" to if (fileAccess) task.item.name else "")
    })

    private suspend fun invoke(name: String, args: JSONObject): Any {
        if (name in writeActions) check(app.settings.optBoolean("mcpAllowWrite")) { "Write access is disabled" }
        if (name in fileActions) check(fileAccess) { "File access is disabled" }
        val groups = projectContainers(app.settings)
        when (name) {
            "cancel_tasks" -> { app.queue.cancelAll(); return "Cancelled" }
            "list_tasks" -> return jobs()
            "get_task_info" -> return jobs().objects().first { it.optString("id") == args.getString("taskId") }
            "list_containers" -> return JSONArray(groups.map { obj("id" to it.id, "name" to it.name, "count" to it.ids.size) })
            "get_container_pipeline" -> return groups.first { it.id == args.getString("containerId") }.graph
            "list_standalone_videos" -> {
                val grouped = groups.flatMap { it.ids }.toSet()
                return JSONArray(app.media.filter { it.id !in grouped }.map { obj("id" to it.id, "name" to it.name, "type" to it.kind) })
            }
            "get_node_types" -> return JSONArray(EditorCatalog(nodeCatalog() + app.plugins.nodes()).entries
                .filter { !it.key.contains(':') || it.key.startsWith("plugin:") }.map { obj("name" to it.key, "label" to it.en) })
            "get_gate_types" -> return JSONArray(editorGateInputs.keys)
            "read_logs" -> return JSONArray(app.logs.takeLast(100).map { it.message })
            "list_directory", "read_file_info", "probe_video" -> {
                val paths = app.media.map { it.path }
                return withContext(Dispatchers.IO) {
                    val file = File(args.optString("path", args.optString("filepath"))).canonicalFile
                    val allowed = paths.map { File(it).canonicalFile }
                    if (name == "list_directory") {
                        require(allowed.any { it.parentFile == file }) { "Select a project directory" }
                        JSONArray(allowed.filter { it.parentFile == file }.map { it.name })
                    } else {
                        require(file in allowed) { "File is not in this project" }
                        if (name == "probe_video") app.backend.request("probe", obj("filepath" to file.path)).getJSONObject("data")
                        else obj("path" to file.path, "size" to file.length(), "modified" to file.lastModified())
                    }
                }
            }
        }
        val session = checkNotNull(editor) { "Open the workflow editor first" }
        val graph = session.graph
        when (name) {
            "list_nodes" -> return JSONArray(graph.nodes)
            "list_connections" -> return JSONArray(graph.edges)
            "get_graph_stats" -> return obj("nodes" to graph.nodes.size, "connections" to graph.edges.size,
                "gates" to graph.nodes.count { it.editorGate.isNotBlank() }, "blocks" to graph.blocks.size)
            "error_check" -> return graphValidationError(graph.document(), session.item.kind) ?: "OK"
            "save" -> { session.applyCurrent(); session.saved() }
            "undo" -> session.undo()
            "redo" -> session.redo()
            else -> {
                var answer = "OK"
                val edited = session.edit {
                    val nodeId = args.optString("nodeId")
                    when (name) {
                        "clear_all" -> { nodes.clear(); edges.clear(); blocks.clear() }
                        "delete_node" -> { requireNotNull(node(nodeId)); remove(setOf(nodeId)) }
                        "modify_node_params", "set_gate_params", "rename_node" -> {
                            val target = requireNotNull(node(nodeId))
                            val values = target.editorParams.copyJson()
                            if (name == "rename_node") values.put("node_name", args.getString("name")) else {
                                val changes = args.getJSONObject("params")
                                for (key in changes.keys()) values.put(key, changes.get(key))
                            }
                            target.put("params", values)
                        }
                        "add_node", "add_gate" -> {
                            val key = args.getString("type")
                            val gate = name == "add_gate"
                            if (gate) require(key in editorGateInputs)
                            val type = if (gate) "start" else if (key.startsWith("plugin:")) "plugin" else key
                            val defaults = if (gate) JSONObject() else session.catalog.entries.first { it.key == key }.defaults
                            answer = add(type, defaults, args.optDouble("x", 200.0).toFloat(), args.optDouble("y", 200.0).toFloat(),
                                if (gate) key else "").editorId
                        }
                        "connect_nodes" -> {
                            val from = args.getString("fromNodeId")
                            connect(from, args.getString("toNodeId"), if (node(from)?.editorGate.isNullOrEmpty()) "data" else "control", session.ports)
                        }
                        "disconnect_nodes" -> require(edges.removeAll { it.editorId == args.getString("connectionId") })
                        else -> error("Unknown tool")
                    }
                }
                check(edited) { "Invalid graph operation" }
                return answer
            }
        }
        return "OK"
    }
}

internal fun validArguments(schema: JSONObject, args: JSONObject): Boolean {
    val required = schema.optJSONArray("required")
    if (required != null && (0 until required.length()).any { !args.has(required.getString(it)) }) return false
    val fields = schema.getJSONObject("properties")
    return args.keys().asSequence().all { key ->
        val value = args.get(key)
        when (fields.optJSONObject(key)?.optString("type")) {
            "number" -> value is Number && value.toDouble().isFinite()
            "string" -> value is String
            "object" -> value is JSONObject
            else -> false
        }
    }
}
