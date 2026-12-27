package com.ffmpegpp.ffmpegpp_gui

import android.view.KeyEvent
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Restore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.unit.dp
import org.json.JSONArray
import org.json.JSONObject

@Composable
internal fun PageShortcuts(app: MobileApp, context: ShortcutContext, onAction: (String) -> Unit) {
    val handle by rememberUpdatedState(onAction)
    LaunchedEffect(app, context) {
        app.pageShortcuts.collect { action ->
            // AnimatedContent keeps the outgoing page mounted during transitions.
            if (action.context == context && context.route == app.route) handle(action.id)
        }
    }
}

private fun ShortcutSpec.label(app: MobileApp) = app.t(zh, en)
private fun prettyKey(key: String): String = when (key) {
    "DEL" -> "Backspace"
    "FORWARD_DEL" -> "Delete"
    else -> key
}

internal fun shortcutKeys(event: KeyEvent): List<String>? {
    if (event.action != KeyEvent.ACTION_DOWN || event.repeatCount > 0 || KeyEvent.isModifierKey(event.keyCode) ||
        event.isSystem || event.keyCode == KeyEvent.KEYCODE_UNKNOWN) return null
    return buildList {
        if (event.isCtrlPressed) add("Control")
        if (event.isShiftPressed) add("Shift")
        if (event.isAltPressed) add("Alt")
        if (event.isMetaPressed) add("Meta")
        add(KeyEvent.keyCodeToString(event.keyCode).removePrefix("KEYCODE_"))
    }
}

@Composable
fun KeysPage(app: MobileApp) {
    val config = app.settings.optJSONObject("keyBindings") ?: JSONObject()
    val bindings = remember(config) {
        shortcutSpecs.associate { action ->
            action.id to (config.optJSONArray(action.id)?.let { keys ->
                List(keys.length()) { keys.optString(it) }.filter(String::isNotBlank)
            } ?: action.default)
        }
    }
    var editing by rememberSaveable { mutableStateOf("") }
    var reset by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        PageHeader(app.t("快捷键", "Keyboard shortcuts"), onBack = app::back) {
            LiquidIconButton(onClick = { reset = true }) {
                Icon(Icons.Rounded.Restore, app.t("全部恢复默认", "Restore defaults"))
            }
        }
        LazyColumn(contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            items(ShortcutContext.entries, key = { it.name }) { section ->
                Panel {
                    val heading = when (section) {
                        ShortcutContext.Global -> app.t("全局", "Global")
                        ShortcutContext.Project -> app.t("项目", "Projects")
                        ShortcutContext.Queue -> app.t("处理队列", "Queue")
                        ShortcutContext.Library -> app.t("配置库", "Presets")
                        ShortcutContext.Canvas -> app.t("节点编辑器", "Node editor")
                    }
                    Text(heading, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
                    shortcutSpecs.filter { it.context == section }.forEach { spec ->
                        val keys = bindings.getValue(spec.id)
                        SettingRow(spec.label(app), keys.joinToString(" + ", transform = ::prettyKey)
                            .ifEmpty { app.t("未设置", "Unassigned") }, { editing = spec.id })
                        shortcutConflict(spec, keys, bindings)?.let { other ->
                            Text(app.t("与「${other.zh}」冲突", "Conflicts with ${other.en}"), color = MaterialTheme.colorScheme.error)
                        }
                    }
                }
            }
        }
    }
    shortcutSpecs.find { it.id == editing }?.let { action ->
        ShortcutDialog(app, action, bindings, { editing = "" }) { keys ->
            app.put("keyBindings", config.copyJson().put(action.id, JSONArray(keys)))
            editing = ""
        }
    }
    if (reset) ConfirmDialog(app.t("恢复默认快捷键", "Restore default shortcuts"),
        app.t("将覆盖当前自定义按键。", "This replaces your custom key bindings."), { reset = false }) {
        val next = config.copyJson()
        shortcutSpecs.forEach { next.remove(it.id) }
        app.put("keyBindings", next)
        reset = false
    }
}

@Composable
private fun ShortcutDialog(app: MobileApp, action: ShortcutSpec, bindings: Map<String, List<String>>,
                           close: () -> Unit, save: (List<String>) -> Unit) {
    val focus = remember { FocusRequester() }
    val current = bindings.getValue(action.id)
    var modifiers by remember(action) { mutableStateOf(keyModifiers.filter { mod -> current.any { normalizedKey(it) == mod.uppercase() } }) }
    var key by remember(action) { mutableStateOf(current.lastOrNull()?.let(::normalizedKey).orEmpty()) }
    val keys = if (key.isBlank()) emptyList() else modifiers + key
    val conflict = shortcutConflict(action, keys, bindings)
    val name = normalizedKey(key)
    val code = KeyEvent.keyCodeFromString("KEYCODE_" + name)
    val valid = key.isEmpty() || code != KeyEvent.KEYCODE_UNKNOWN && !KeyEvent.isModifierKey(code) &&
        !KeyEvent(KeyEvent.ACTION_DOWN, code).isSystem
    fun setKeys(next: List<String>) {
        modifiers = next.dropLast(1)
        key = next.lastOrNull().orEmpty()
    }
    AppAlertDialog(onDismissRequest = close, title = { Text(action.label(app)) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            AppSurface(Modifier.fillMaxWidth().focusRequester(focus).onPreviewKeyEvent { ev ->
                val capture = shortcutKeys(ev.nativeKeyEvent)
                if (capture != null) setKeys(capture)
                capture != null
            }.focusable(), shape = MaterialTheme.shapes.medium, color = MaterialTheme.colorScheme.primaryContainer) {
                Column(Modifier.padding(16.dp)) {
                    Text(keys.joinToString(" + ", transform = ::prettyKey).ifEmpty { app.t("未设置", "Unassigned") },
                        style = MaterialTheme.typography.titleMedium)
                    Text(app.t("按下外接键盘组合键，或在下方编辑。", "Press a shortcut on a hardware keyboard or edit below."),
                        style = MaterialTheme.typography.bodySmall)
                }
            }
            LaunchedEffect(action) { focus.requestFocus() }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                keyModifiers.forEach { mod ->
                    AppFilterChip(selected = mod in modifiers, onClick = {
                        modifiers = if (mod in modifiers) modifiers - mod else modifiers + mod
                    }, label = { Text(mod) })
                }
            }
            AppTextField(key, { key = it.trim().uppercase().take(40) }, singleLine = true,
                label = { Text(app.t("主键，例如 A、F2、DEL", "Key, e.g. A, F2 or DEL")) },
                isError = !valid || conflict != null, modifier = Modifier.fillMaxWidth())
            if (!valid) Text(app.t("请输入有效的 Android 按键名。", "Enter a valid Android key name."), color = MaterialTheme.colorScheme.error)
            if (conflict != null) Text(app.t("已用于「${conflict.zh}」", "Already used by ${conflict.en}"), color = MaterialTheme.colorScheme.error)
            FlowRow {
                TextButton(onClick = { setKeys(emptyList()) }) { Text(app.t("清除", "Clear")) }
                TextButton(onClick = { setKeys(action.default) }) { Text(app.t("恢复默认", "Use default")) }
            }
        }
    }, confirmButton = {
        TextButton(enabled = valid && conflict == null && (key.isNotEmpty() || modifiers.isEmpty()),
            onClick = { save(if (key.isEmpty()) emptyList() else modifiers + name) }) { Text(app.t("保存", "Save")) }
    }, dismissButton = { TextButton(onClick = close) { Text(app.t("取消", "Cancel")) } })
}
