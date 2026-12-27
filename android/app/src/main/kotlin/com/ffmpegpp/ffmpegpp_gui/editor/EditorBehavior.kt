package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.ui.Modifier
import androidx.compose.ui.input.key.onKeyEvent
import org.json.JSONObject

internal fun JSONObject.editorScale(key: String) = optDouble(key, 1.0).toFloat()
    .takeIf { it.isFinite() }?.coerceIn(.5f, 1.6f) ?: 1f

internal fun JSONObject.editorDraftInterval() = optInt("autosaveIntervalSec", 30).coerceIn(10, 300) * 1000L

internal fun EditorGraph.hiddenIds(hideLogic: Boolean): Set<String> = if (!hideLogic) hidden else
    hidden + nodes.filter { it.editorGate.isNotEmpty() }.map { it.editorId }

internal fun EditorGraph.probeValue(end: WireEnd, ports: EditorPorts): String {
    val target = node(end.id) ?: return "?"
    fun signal(id: String) = when (editorSignal(this, id)) { true -> "1"; false -> "0"; null -> "?" }
    val incoming = edges.filter { it.editorKind == end.port.kind && it.editorTo == end.id }
    return when (end.port) {
        EditorPort.Out -> ports.output(target) ?: "?"
        EditorPort.In -> incoming.firstOrNull()?.let { node(it.editorFrom) }?.let { ports.output(it) }
            ?: ports.inputs(target).joinToString("/").ifEmpty { "?" }
        EditorPort.Status -> signal(end.id)
        EditorPort.Enable -> {
            val count = editorGateInputs[target.editorGate] ?: 0
            if (count == 0 && incoming.isEmpty()) "1" else
                List(maxOf(count, incoming.size)) { index -> incoming.getOrNull(index)?.let { signal(it.editorFrom) } ?: "?" }
                    .joinToString(", ")
        }
    }
}

internal fun editorAction(config: JSONObject?, held: Set<String>): String? {
    val action = shortcutAction("editor", config, held)
    if (action != null) return action.id.takeIf { action.context == ShortcutContext.Canvas }
    return when {
        held == setOf("CONTROL", "Y") && config?.optJSONArray("canvas_redo") == null -> "canvas_redo"
        held == setOf("ESCAPE") -> "cancel"
        held == setOf("ENTER") -> "properties"
        else -> null
    }
}

internal fun Modifier.editorKeys(s: EditorSession) = onKeyEvent { event ->
    if (s.panel != null) return@onKeyEvent false
    val held = shortcutKeys(event.nativeKeyEvent)?.map(::normalizedKey)?.toSet() ?: return@onKeyEvent false
    when (editorAction(s.app.settings.optJSONObject("keyBindings"), held)) {
        "canvas_select_all" -> s.selectAll()
        "canvas_deselect" -> s.clear()
        "canvas_fit" -> s.view.fit(s.graph, s.hideLogic)
        "canvas_arrange" -> s.arrangeGraph()
        "canvas_copy" -> s.copySelected()
        "canvas_paste" -> s.paste()
        "canvas_undo" -> s.undo()
        "canvas_redo" -> s.redo()
        "canvas_probe_mode" -> s.toggleProbe(!s.probe)
        "canvas_hide_logic" -> s.toggleLogic(!s.hideLogic)
        "canvas_delete_selected" -> if (s.hasSelection) s.panel = EditorPanel.Delete else return@onKeyEvent false
        "cancel" -> s.cancelMode()
        "properties" -> if (s.node != null || s.block != null || s.edge != null) s.panel = EditorPanel.Properties else return@onKeyEvent false
        else -> return@onKeyEvent false
    }
    true
}
