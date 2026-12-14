package com.ffmpegpp.ffmpegpp_gui

internal enum class ShortcutContext { Global, Project, Canvas }

internal data class ShortcutSpec(
    val id: String,
    val zh: String,
    val en: String,
    val context: ShortcutContext,
    val default: List<String>,
)

internal val shortcutSpecs = buildList {
    fun key(context: ShortcutContext, id: String, zh: String, en: String, vararg keys: String) {
        add(ShortcutSpec(id, zh, en, context, keys.toList()))
    }
    with(ShortcutContext.Global) {
        key(this, "nav_projects", "转到项目", "Go to projects", "Control", "1")
        key(this, "nav_queue", "转到队列", "Go to queue", "Control", "2")
        key(this, "nav_settings", "转到设置", "Go to settings", "Control", "4")
        key(this, "queue_add_all", "全部添加到队列", "Add all to queue", "Control", "Shift", "A")
        key(this, "queue_start_all", "开始全部任务", "Start all tasks", "Control", "Shift", "S")
        key(this, "queue_stop_all", "停止全部任务", "Stop all tasks", "Control", "Shift", "X")
    }
    with(ShortcutContext.Project) {
        key(this, "project_add", "导入文件", "Import files", "Control", "O")
        key(this, "project_select_all", "全选项目", "Select all projects", "Control", "A")
        key(this, "project_search", "搜索项目", "Search projects", "Control", "F")
        key(this, "project_clear_all", "清空项目", "Clear projects", "Control", "Shift", "DEL")
    }
    with(ShortcutContext.Canvas) {
        key(this, "canvas_select_all", "选中所有元素", "Select all elements", "Control", "A")
        key(this, "canvas_copy", "复制所选元素", "Copy selection", "Control", "C")
        key(this, "canvas_paste", "粘贴元素", "Paste elements", "Control", "V")
        key(this, "canvas_delete_selected", "删除所选元素", "Delete selection", "FORWARD_DEL")
        key(this, "canvas_undo", "撤销", "Undo", "Control", "Z")
        key(this, "canvas_redo", "重做", "Redo", "Control", "Shift", "Z")
        key(this, "canvas_probe_mode", "切换探测模式", "Toggle probe mode")
        key(this, "canvas_hide_logic", "显示或隐藏逻辑部分", "Show or hide logic")
    }
}

internal val keyModifiers = listOf("Control", "Shift", "Alt", "Meta")
internal fun normalizedKey(key: String): String = when (val name = key.trim().uppercase()) {
    "CTRL" -> "CONTROL"
    "DELETE" -> "FORWARD_DEL"
    "BACKSPACE" -> "DEL"
    else -> name
}

internal fun shortcutConflict(spec: ShortcutSpec, keys: List<String>, bindings: Map<String, List<String>>): ShortcutSpec? {
    if (keys.isEmpty()) return null
    val normalized = keys.map(::normalizedKey).toSet()
    return shortcutSpecs.firstOrNull { other ->
        other != spec && (other.context == spec.context || other.context == ShortcutContext.Global ||
            spec.context == ShortcutContext.Global) &&
            (bindings[other.id] ?: other.default).map(::normalizedKey).toSet() == normalized
    }
}
