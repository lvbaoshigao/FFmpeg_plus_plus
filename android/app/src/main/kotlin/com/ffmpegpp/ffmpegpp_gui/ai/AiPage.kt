package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.json.JSONArray

@Composable
internal fun AiLabel(title: String) {
    Text(title, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary)
}

@Composable
internal fun AiNote(text: String, error: Boolean = false) {
    Text(text, style = MaterialTheme.typography.bodySmall,
        color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
internal fun AiOptions(options: List<Pair<String, String>>, current: String, onChange: (String) -> Unit) {
    val index = options.indexOfFirst { it.first == current }
    if (LocalStyle.current == Appearance.Glass && options.size == 2 && index >= 0) {
        AppSegments(options.map { it.second }, index) { onChange(options[it].first) }
        return
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((value, label) in options) AppFilterChip(current == value, { onChange(value) }, { Text(label) })
    }
}

@Composable
internal fun AiApprovalChoice(app: MobileApp, mode: String, choose: (String) -> Unit) {
    AiOptions(listOf("ask" to app.t("询问", "Ask"), "auto" to app.t("自动", "Auto")), mode, choose)
    if (mode == "auto" && !app.settings.optBoolean("aiAutoExecute"))
        AiNote(app.t("自动执行未开启，修改操作将被阻止。", "Automatic execution is off. Changes will be blocked."), true)
}

// The keyboard is part of safeDrawing. Inset the glass before drawing its rim so that
// the model list and chat history keep visible corners above an open keyboard.
@Composable
internal fun AiBrowserSheet(content: @Composable ColumnScope.() -> Unit) {
    val glass = LocalStyle.current == Appearance.Glass
    val layout = if (glass) Modifier.safeDrawingPadding().padding(8.dp).widthIn(max = 680.dp)
        .fillMaxWidth().fillMaxHeight(.96f) else Modifier.fillMaxSize()
    AppSurface(layout, shape = if (glass) MaterialTheme.shapes.large else RectangleShape,
        color = MaterialTheme.colorScheme.background, dialog = true) {
        Column(if (glass) Modifier.padding(vertical = 4.dp) else Modifier.safeDrawingPadding(), content = content)
    }
}

@Composable
fun AiPage(app: MobileApp) {
    val settings = app.settings
    val profiles = remember(settings) { settings.aiProfiles() }
    val activeId = settings.aiString("activeAiProfileId")
    val enabled = settings.optBoolean("aiEnabled", true)
    var draft by remember { mutableStateOf<AiProfile?>(null) }
    var presets by remember { mutableStateOf(false) }
    var query by remember { mutableStateOf("") }
    var enabledOnly by remember { mutableStateOf(false) }
    var prompt by remember { mutableStateOf<String?>(null) }
    var delete by remember { mutableStateOf<AiProfile?>(null) }
    var reset by remember { mutableStateOf<AiProfile?>(null) }
    var auto by remember { mutableStateOf(false) }
    val scroll = androidx.compose.foundation.lazy.rememberLazyListState()
    LaunchedEffect(app) {
        try { app.importLegacyAi() } catch (_: Exception) { app.toast(app.t("无法导入旧版模型", "Could not import legacy models")) }
    }
    draft?.let { profile ->
        AiProviderEditor(app, profile, { draft = null }, { reset = profile })
        reset?.let { item ->
            ConfirmDialog(app.t("重置加密凭据？", "Reset encrypted credentials?"),
                app.t("会清除该配置的密钥、请求头和查询参数，可保留模型。", "Keys, headers and query parameters will be removed. Models are preserved."),
                { reset = null }) {
                app.storeProfiles(profiles.map { if (it.id == item.id) it.copy(vault = "", enabled = false) else it })
                reset = null; draft = null
            }
        }
        return
    }
    val visible = remember(profiles, query, enabledOnly) { profiles.filter { profile ->
        (!enabledOnly || profile.enabled) && (query.isBlank() || (listOf(profile.name, profile.group, profile.base, profile.protocol.label) +
            profile.models.flatMap { listOf(it.id, it.name) }).any { it.contains(query.trim(), ignoreCase = true) })
    }.sortedBy { it.group.lowercase() } }
    val glass = LocalStyle.current == Appearance.Glass
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageHeader(app.t("AI 助手", "AI assistant"), profiles.find { it.enabled && it.id == activeId }?.active?.label, app::back) {
            LiquidIconButton({ app.go("chat") }, enabled = enabled) { Icon(Icons.Rounded.ChatBubbleOutline, app.t("打开对话", "Open chat")) }
            LiquidIconButton({ presets = true }) { Icon(Icons.Rounded.Add, app.t("添加提供商", "Add provider")) }
        }
        LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxSize(), state = scroll,
            contentPadding = PaddingValues(if (glass) 12.dp else 16.dp), verticalArrangement = Arrangement.spacedBy(if (glass) 8.dp else 12.dp)) {
            item {
                Panel {
                    ToggleRow(app.t("启用 AI 助手", "Enable assistant"), enabled,
                        app.t("对话和当前画布将发送给所选模型。", "Chat and the current canvas are sent to your chosen model.")) { app.put("aiEnabled", it) }
                    SettingRow(app.t("MCP 服务器", "MCP server"), onClick = { app.go("mcp") }) { Icon(Icons.Rounded.Dns, null) }
                }
            }
            item {
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                    Text(app.t("提供商", "Providers"), Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                    if (profiles.isNotEmpty()) AppFilterChip(enabledOnly, { enabledOnly = !enabledOnly }, { Text(app.t("仅显示已启用", "Enabled only")) })
                }
                if (profiles.isNotEmpty()) {
                    AppTextField(query, { query = it }, label = { Text(app.t("搜索提供商、模型或分组", "Find provider, model or group")) },
                        leadingIcon = { Icon(Icons.Rounded.Search, null) }, singleLine = true, compact = true,
                        compactLabel = app.t("搜索提供商、模型或分组", "Find provider, model or group"), modifier = Modifier.fillMaxWidth())
                }
            }
            if (visible.isEmpty()) item {
                Panel {
                    if (profiles.isEmpty()) {
                        Text(app.t("先连接一个模型", "Connect a model"), style = MaterialTheme.typography.titleMedium)
                        Text(app.t("选择服务商或填入自己的地址，再获取模型列表。也可以连接本机 Ollama。",
                            "Choose a provider or enter a custom endpoint, then fetch its models. Local Ollama is supported."))
                        LiquidPrimaryButton({ presets = true }) { Text(app.t("添加提供商", "Add provider")) }
                    } else TextButton({ query = ""; enabledOnly = false }) { Text(app.t("没有匹配项，清除筛选", "No matches. Clear filters")) }
                }
            }
            items(visible, key = { it.id }) { profile ->
                Panel {
                    if (profile.group.isNotBlank()) AiNote(profile.group)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        AppRadioButton(activeId == profile.id && profile.enabled, { app.put("activeAiProfileId", profile.id) }, enabled = profile.enabled && profile.active != null)
                        Column(Modifier.weight(1f)) {
                            Text(profile.name, maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleMedium)
                            AiNote(profile.protocol.label + " · " + profile.models.size + app.t(" 个模型", " models"))
                        }
                        LiquidIconButton({ draft = profile }) { Icon(Icons.Rounded.Edit, app.t("编辑提供商", "Edit provider")) }
                        LiquidIconButton({ delete = profile }) { Icon(Icons.Rounded.DeleteOutline, app.t("删除提供商", "Delete provider")) }
                    }
                    ToggleRow(profile.active?.label ?: app.t("未配置对话模型", "No chat model"), profile.enabled,
                        if (profile.enabled && activeId == profile.id) app.t("默认提供商", "Default provider") else profile.source.ifBlank { null }) { value ->
                        app.storeProfiles(profiles.map { if (it.id == profile.id) it.copy(enabled = value) else it })
                    }
                }
            }
            item {
                Panel {
                    AiLabel(app.t("权限", "Permissions"))
                    ToggleRow(app.t("读取文件和诊断信息", "Read files and diagnostics"), settings.optBoolean("aiReadAccess"),
                        app.t("允许查询项目文件、附件、任务和最近 30 条日志。", "Allow access to project files, attachments, tasks and the last 30 log entries.")) { app.put("aiReadAccess", it) }
                    ToggleRow(app.t("写入画布", "Write to canvas"), settings.optBoolean("aiWriteAccess"),
                        app.t("允许编辑、应用提案、撤销和保存。", "Allow edits, applying proposals, undo and save.")) { app.put("aiWriteAccess", it) }
                    ToggleRow(app.t("自动执行工具", "Auto-execute tools"), settings.optBoolean("aiAutoExecute"),
                        app.t("仅在自动模式下跳过操作确认。", "Skip action prompts in Auto mode.")) { if (it) auto = true else app.put("aiAutoExecute", false) }
                    ToggleRow(app.t("允许助手提问", "Allow questions"), settings.optBoolean("aiAllowAsk")) { app.put("aiAllowAsk", it) }
                    HorizontalDivider()
                    AiLabel(app.t("会话模式", "Session mode"))
                    val mode = settings.aiString("aiApproveMode", "ask")
                    AiApprovalChoice(app, mode) { app.put("aiApproveMode", it) }
                    if (mode == "ask") {
                        AiNote(app.t("以下操作无需确认。画布提案仍需单独审批。", "Skip confirmation for selected actions. Graph proposals still need approval."))
                        val skip = settings.aiSkip()
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            for ((key, title) in listOf("save" to app.t("保存", "Save"), "undo_redo" to app.t("撤销和重做", "Undo and redo"),
                                "error_check" to app.t("错误检查", "Error check"), "clear_all" to app.t("清空画布", "Clear canvas"), "tools" to app.t("其他工具", "Other tools"))) {
                                AppFilterChip(key in skip, { app.put("aiAskSkipTools", JSONArray(if (key in skip) skip - key else skip + key)) }, { Text(title) })
                            }
                        }
                    }
                }
            }
            item {
                Panel {
                    AiLabel(app.t("默认图编辑方式", "Default graph action"))
                    AiOptions(listOf("redo" to app.t("替换画布", "Replace"), "modify" to app.t("合并修改", "Merge")), settings.aiString("aiGraphMode", "redo")) { app.put("aiGraphMode", it) }
                    ToggleRow(app.t("显示模型思考内容", "Show model reasoning"), settings.optBoolean("aiShowThinking", true),
                        app.t("仅在生成期间显示，不写入历史。", "Shown while streaming. Excluded from history.")) { app.put("aiShowThinking", it) }
                    ToggleRow(app.t("自动生成标题", "Generate chat titles"), settings.optBoolean("aiAutoTitle", true),
                        app.t("首轮完成后会额外请求一次模型。", "Makes an extra model request after the first turn.")) { app.put("aiAutoTitle", it) }
                    for (key in listOf("aiSystemPrompt", "aiTitlePrompt")) {
                        val label = if (key == "aiSystemPrompt") app.t("系统提示词", "System prompt") else app.t("标题提示词", "Title prompt")
                        SettingRow(label, settings.aiString(key).take(72).ifBlank { app.t("使用默认值", "Use default") }, { prompt = key }) { Icon(Icons.Rounded.Edit, null) }
                    }
                }
            }
            val skills = settings.aiRows("agentSkills")
            if (skills.isNotEmpty()) item { Panel {
                AiLabel(app.t("助手技能", "Assistant skills"))
                var selected by remember { mutableIntStateOf(-1) }
                skills.forEachIndexed { index, row ->
                    SettingRow(row.aiString("name"), row.aiString("source"), { selected = index }) {
                        AppSwitch(row.optBoolean("enabled"), { checked ->
                            if (checked) selected = index else app.put("agentSkills", JSONArray(skills.mapIndexed { i, obj -> if (i == index) obj.copyJson().put("enabled", false) else obj }))
                        })
                    }
                }
                skills.getOrNull(selected)?.let { row ->
                    AppAlertDialog({ selected = -1 }, title = { Text(row.aiString("name")) }, text = {
                        Text(row.aiString("instructions"), Modifier.verticalScroll(rememberScrollState()))
                    }, confirmButton = { TextButton({
                        app.put("agentSkills", JSONArray(skills.mapIndexed { i, obj -> if (i == selected) obj.copyJson().put("enabled", !obj.optBoolean("enabled")) else obj }))
                        selected = -1
                    }) { Text(if (row.optBoolean("enabled")) app.t("停用", "Disable") else app.t("启用", "Enable")) } },
                        dismissButton = { TextButton({ app.put("agentSkills", JSONArray(skills.filterIndexed { i, _ -> i != selected })); selected = -1 }) { Text(app.t("移除", "Remove")) } })
                }
            } }
        }
    }
    if (presets) AppAlertDialog({ presets = false }, title = { Text(app.t("添加提供商", "Add provider")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            listOf(AiProfile(name = "OpenAI"), AiProfile(name = "Anthropic", protocol = AiProtocol.Messages, base = "https://api.anthropic.com/v1", context = 200000),
                AiProfile(name = "DeepSeek", base = "https://api.deepseek.com/v1", context = 64000),
                AiProfile(name = "Ollama", base = "http://localhost:11434/v1", context = 8192), AiProfile(base = "")).forEach { profile ->
                SettingRow(profile.name.ifBlank { app.t("自定义", "Custom") }, profile.base, { presets = false; draft = profile })
            }
        }
    }, confirmButton = { TextButton({ presets = false }) { Text(app.t("取消", "Cancel")) } })
    if (auto) ConfirmDialog(app.t("开启自动执行？", "Allow automatic execution?"),
        app.t("自动模式可直接执行已授权的操作，包括修改画布或取消任务。", "Auto mode can run authorized actions including canvas edits or cancelling tasks."),
        { auto = false }) { app.put("aiAutoExecute", true); auto = false }
    delete?.let { profile -> ConfirmDialog(app.t("删除提供商及其密钥？", "Delete provider and its keys?"), profile.name, { delete = null }) {
        app.storeProfiles(profiles.filterNot { it.id == profile.id }); delete = null
    } }
    prompt?.let { key ->
        var text by remember(key) { mutableStateOf(settings.aiString(key)) }
        AppAlertDialog({ prompt = null }, title = { Text(if (key == "aiSystemPrompt") app.t("系统提示词", "System prompt") else app.t("标题提示词", "Title prompt")) }, text = {
            AppTextField(text, { text = it.take(32768) }, modifier = Modifier.fillMaxWidth(), minLines = 4, maxLines = 10,
                placeholder = { Text(if (key == "aiTitlePrompt") aiTitleInstruction else app.t("留空使用内置提示词", "Leave empty to use the default")) })
        }, confirmButton = { TextButton({ app.put(key, text.trim()); prompt = null }) { Text(app.t("保存", "Save")) } },
            dismissButton = { TextButton({ prompt = null }) { Text(app.t("取消", "Cancel")) } })
    }
}
