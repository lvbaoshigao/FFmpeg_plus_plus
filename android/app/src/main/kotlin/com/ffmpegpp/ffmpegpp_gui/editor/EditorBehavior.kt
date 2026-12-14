package com.ffmpegpp.ffmpegpp_gui

import android.view.KeyEvent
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

private val editorDefaults = linkedMapOf(
    "canvas_copy" to listOf("Control", "C"), "canvas_paste" to listOf("Control", "V"),
).apply {
    shortcutSpecs.filter { it.context == ShortcutContext.Canvas }.forEach { put(it.id, it.default) }
}

internal fun editorAction(config: JSONObject?, held: Set<String>): String? {
    if (held.isEmpty()) return null
    // Explicit overrides take priority over legacy copy/paste defaults. An empty array unbinds.
    val custom = editorDefaults.keys.firstOrNull { id ->
        config?.optJSONArray(id)?.editorStrings()?.map(::normalizedKey)?.toSet() == held
    }
    if (custom != null) return custom
    return editorDefaults.entries.firstOrNull { (id, keys) ->
        config?.optJSONArray(id) == null && keys.map(::normalizedKey).toSet() == held
    }?.key ?: when {
        held == setOf("CONTROL", "Y") && config?.optJSONArray("canvas_redo") == null -> "canvas_redo"
        held == setOf("ESCAPE") -> "cancel"
        held == setOf("ENTER") -> "properties"
        else -> null
    }
}

internal fun Modifier.editorKeys(s: EditorSession) = onKeyEvent { event ->
    val key = event.nativeKeyEvent
    if (s.panel != null || key.action != KeyEvent.ACTION_DOWN || key.repeatCount != 0 ||
        KeyEvent.isModifierKey(key.keyCode) || key.isSystem) return@onKeyEvent false
    val held = buildSet {
        if (key.isCtrlPressed) add("CONTROL")
        if (key.isShiftPressed) add("SHIFT")
        if (key.isAltPressed) add("ALT")
        if (key.isMetaPressed) add("META")
        add(KeyEvent.keyCodeToString(key.keyCode).removePrefix("KEYCODE_"))
    }
    when (editorAction(s.app.settings.optJSONObject("keyBindings"), held)) {
        "canvas_select_all" -> s.selectAll()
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
