package com.ffmpegpp.ffmpegpp_gui

import android.content.ClipData
import android.content.ClipboardManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.ViewModelProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

@Composable
private fun HistoryBrowser(c: AiConversation, close: () -> Unit) {
    val scope = rememberCoroutineScope()
    var entries by remember { mutableStateOf<List<AiHistoryEntry>?>(null) }
    var query by remember { mutableStateOf("") }
    var rename by remember { mutableStateOf<AiHistoryEntry?>(null) }
    var delete by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    fun work(task: suspend () -> Unit) {
        if (busy) return
        busy = true
        scope.launch {
            try { task() } catch (e: CancellationException) { throw e }
            catch (_: Exception) { c.app.toast(c.t("无法操作该历史记录", "Could not access chat history")) }
            finally { busy = false }
        }
    }
    LaunchedEffect(Unit) { work { entries = c.history.list() } }
    Dialog(close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        AiBrowserSheet {
            PageHeader(c.t("历史会话", "Chat history"), onBack = close) {
                LiquidIconButton({ delete = "" }, enabled = !busy && !entries.isNullOrEmpty()) { Icon(Icons.Rounded.DeleteSweep, c.t("清空历史", "Clear history")) }
            }
            AppTextField(query, { query = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), singleLine = true, compact = true,
                compactLabel = c.t("搜索标题或模型", "Search by title or model"),
                label = { Text(c.t("搜索标题或模型", "Search by title or model")) }, leadingIcon = { Icon(Icons.Rounded.Search, null) })
            if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
            val filtered = entries.orEmpty().filter { it.title.contains(query, true) || it.model.contains(query, true) }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!busy && filtered.isEmpty()) item { Text(c.t("没有匹配的会话", "No matching chats")) }
                items(filtered, key = { it.key }) { row -> Panel(contentPadding = PaddingValues(horizontal = 12.dp, vertical = 4.dp)) {
                    SettingRow(row.title, row.model + " · " + DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(Date(row.time)),
                        { work { c.reset(c.history.load(row.key)); close() } }) {
                        Row {
                            LiquidIconButton({ rename = row }, enabled = !busy) { Icon(Icons.Rounded.Edit, c.t("重命名", "Rename")) }
                            LiquidIconButton({ delete = row.key }, enabled = !busy) { Icon(Icons.Rounded.DeleteOutline, c.t("删除", "Delete")) }
                        }
                    }
                } }
            }
        }
        rename?.let { row -> TextEntryDialog(c.t("重命名会话", "Rename chat"), row.title, { rename = null }) { title ->
            rename = null
            work { c.history.rename(row.key, title); if (c.session.key == row.key) c.rename(title); entries = c.history.list() }
        } }
        delete?.let { key -> ConfirmDialog(if (key.isEmpty()) c.t("清空历史？", "Clear history?") else c.t("删除会话？", "Delete chat?"),
            c.t("会话和关联附件将被删除，无法恢复。", "Chats and their attachments will be permanently deleted."), { delete = null }) {
            delete = null
            work {
                c.history.remove(key.ifEmpty { null })
                if (key.isEmpty() || key == c.session.key) c.reset()
                entries = c.history.list()
            }
        } }
    }
}

@Composable
private fun ChatSelection(c: AiConversation, current: Pair<AiProfile, AiModel>?, enabled: Boolean, modifier: Modifier) {
    val app = c.app
    val label = current?.let { it.first.name + " / " + it.second.label } ?: c.t("选择模型", "Select model")
    SelectionField(c.t("模型", "Model"), label, modifier, available = enabled, fieldFraction = .66f) { open, close ->
        val profiles = remember(app.settings) { app.settings.aiProfiles().filter { it.enabled } }
        var search by remember { mutableStateOf("") }
        // A bounded column gives the lazy list a viewport in the scrollable popup
        // and keeps large provider catalogs out of the menu's intrinsic measurement.
        Column(Modifier.width(300.dp).padding(horizontal = 8.dp)) {
            AppTextField(search, { search = it }, label = { Text(c.t("搜索模型", "Search models")) },
                singleLine = true, compact = true, compactLabel = c.t("搜索模型", "Search models"), modifier = Modifier.fillMaxWidth())
            val matches = remember(profiles, search) {
                profiles.mapNotNull { p ->
                    val models = p.models.filter { it.chat && (it.id.contains(search, true) ||
                        it.label.contains(search, true) || p.name.contains(search, true)) }
                    if (models.isEmpty()) null else p to models
                }
            }
            if (matches.isEmpty()) Text(c.t("未找到对话模型", "No chat models found"),
                Modifier.padding(vertical = 12.dp), style = MaterialTheme.typography.bodyMedium)
            else key(search) {
                // Keep the current model in view on reopen, and start searches at the first match.
                val start = remember(matches, current) {
                    if (current == null || search.isNotBlank()) return@remember 0
                    var offset = 0
                    for ((profile, models) in matches) {
                        if (profile.id == current.first.id) {
                            val index = models.indexOfFirst { it.id == current.second.id }
                            // Each group starts with its provider heading.
                            return@remember offset + if (index > 0) index + 1 else 0
                        }
                        offset += models.size + 1
                    }
                    0
                }
                val state = rememberLazyListState(initialFirstVisibleItemIndex = start)
                // The menu queries both intrinsic dimensions. A height cap alone
                // would still ask LazyColumn for its unsupported intrinsic height.
                LazyColumn(Modifier.fillMaxWidth().height(214.dp), state = state) {
                    for ((p, models) in matches) {
                        item { Box(Modifier.padding(vertical = 8.dp)) { AiLabel(p.name) } }
                        items(models) { model ->
                            val checked = current?.first?.id == p.id && current.second.id == model.id
                            AppMenuItem(text = {
                                Column {
                                    Text(model.label)
                                    if (model.capabilities.isNotEmpty()) AiNote(model.capabilities.joinToString())
                                }
                            }, selected = checked, trailingIcon = if (checked) {{ Icon(Icons.Rounded.Check, null) }} else null,
                                onClick = { if (open) { close(); c.route = p.id to model.id } })
                        }
                    }
                }
            }
            FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                TextButton({ close(); app.go("ai") }, enabled = open) { Text(c.t("管理模型", "Manage models")) }
                TextButton({ close(); c.route = null }, enabled = open) { Text(c.t("跟随默认", "Use default")) }
            }
        }
    }
}

@Composable
private fun ChatTools(c: AiConversation, close: () -> Unit) {
    val app = c.app
    val toolModel = "tools" in c.selected()?.second?.capabilities.orEmpty()
    AppAlertDialog(close, title = { Text(c.t("会话与工具", "Session and tools")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            AiApprovalChoice(app, c.approval) { c.mode = it }
            if (c.mode != null) TextButton({ c.mode = null }) { Text(c.t("跟随全局模式", "Use global mode")) }
            if (!toolModel) AiNote(c.t("该模型未启用工具能力，仍可生成图提案。", "Tool calling is off for this model. Graph proposals are still available."))
            AiNote(c.t("仅影响本次对话。权限不足的工具不会执行。", "Applies to this chat. Permission checks still apply."))
            for (action in aiActions) {
                val permitted = aiDecision(app.settings, action, c.approval, emptySet()) != AiDecision.Deny
                ToggleRow(action, action !in c.disabled, if (!permitted) c.t("权限受限", "Restricted") else null) { enabled ->
                    c.disabled = if (enabled) c.disabled - action else c.disabled + action
                }
            }
        }
    }, confirmButton = { TextButton(close) { Text(c.t("完成", "Done")) } },
        dismissButton = { TextButton({ close(); app.go("ai") }) { Text(c.t("权限设置", "Permissions")) } })
}

@Composable
private fun Approval(c: AiConversation, q: AiQuestion) {
    var answer by remember(q) { mutableStateOf("") }
    var selecting by remember(q) { mutableStateOf(false) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> selecting = false; c.choose(uri, q) }
    fun reject() { q.answer.complete(null) }
    AppAlertDialog(::reject, title = { Text(q.title) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            SelectionContainer { Text(q.details) }
            q.preview?.let { graph ->
                val entry = remember(graph) { runCatching { LibraryPreset.fromGraph(q.title, graph, c.active?.kind ?: "video") }.getOrNull() }
                if (entry != null) PresetPreview(c.app, entry) else SelectionContainer { Text(graph.toString(2)) }
            }
            if (q.ask) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (option in q.choices) AppFilterChip(option == answer, { answer = option }, { Text(option) })
                }
                AppTextField(answer, { answer = it }, label = { Text(c.t("你的回答", "Your answer")) }, maxLines = 6)
            }
            if (q.pick) AiNote(c.t("将复制所选文件并把本地路径告诉助手。", "The file will be copied and its local path shared with the assistant."))
        }
    }, confirmButton = { TextButton({
        if (q.pick) { selecting = true; picker.launch(arrayOf("*/*")) } else q.answer.complete(if (q.ask) answer.trim() else "approved")
    }, enabled = !selecting && (!q.ask || answer.isNotBlank())) {
        Text(when { q.pick -> c.t("选择", "Select"); q.ask -> c.t("发送", "Send"); q.preview != null -> c.t("应用到画布", "Apply to canvas"); else -> c.t("允许", "Allow") })
    } }, dismissButton = { TextButton(::reject) { Text(c.t("拒绝", "Decline")) } })
}

@Composable
private fun ChatMessage(c: AiConversation, message: AiMessage) {
    val user = message.role == "user"
    val tool = message.role == "tool"
    val error = message.role == "error"
    var expanded by remember(message.uid) { mutableStateOf(!tool) }
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth(), horizontalAlignment = if (user) Alignment.End else Alignment.Start) {
        AppSurface(shape = MaterialTheme.shapes.medium, color = when {
            user -> colors.primaryContainer
            error -> colors.errorContainer
            else -> colors.surface
        }, modifier = Modifier.widthIn(max = 660.dp).then(if (user) Modifier.padding(start = 32.dp) else Modifier)) {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                val title = when (message.role) {
                    "user" -> c.t("你", "You")
                    "assistant" -> message.model.ifBlank { c.t("助手", "Assistant") }
                    "tool" -> c.t("工具", "Tool") + " · " + message.model
                    "error" -> c.t("操作未完成", "Action incomplete") + (if (message.model.isNotBlank()) " · " + message.model else "")
                    else -> c.t("会话", "Session")
                }
                if (tool) SettingRow(title, onClick = { expanded = !expanded }) { Icon(if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null) }
                else Text(title, style = MaterialTheme.typography.labelLarge)
                if (expanded) {
                    if (message.text.isNotBlank()) {
                        var page by remember(message.uid) { mutableIntStateOf(0) }
                        val pages = remember(message.text) { message.text.chunked(6000) }
                        if (pages.size > 1) Row(verticalAlignment = Alignment.CenterVertically) {
                            TextButton({ page-- }, enabled = page > 0) { Text(c.t("上一页", "Back")) }
                            Text("${page + 1} / ${pages.size}")
                            TextButton({ page++ }, enabled = page < pages.lastIndex) { Text(c.t("下一页", "Next")) }
                        }
                        SelectionContainer { Text(pages[page]) }
                    }
                    for (file in message.files) Text(file.name + " · " + (file.size / 1024) + " KiB", style = MaterialTheme.typography.bodySmall)
                    if (message.role == "assistant" && message.text.contains("\"nodes\"") && message.text.contains("\"connections\"")) {
                        TextButton({ c.reviewProposal(message) }, enabled = !c.busy && !c.picking) {
                            Icon(Icons.Rounded.AccountTree, null)
                            Text(c.t("预览并应用提案", "Review and apply"))
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (message.tokens > 0) Text("${message.tokens} tokens", style = MaterialTheme.typography.labelSmall)
                        if (message.text.isNotBlank()) LiquidIconButton({
                            runCatching {
                                c.app.context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("FFmpeg++", message.text))
                            }.onFailure { c.app.toast(c.t("无法复制，请选择部分文字", "Could not copy. Select a smaller passage")) }
                        }) { Icon(Icons.Rounded.ContentCopy, c.t("复制", "Copy"), Modifier.size(18.dp)) }
                        if (user && message.text.isNotBlank()) LiquidIconButton({ c.input = message.text }, enabled = !c.busy) {
                            Icon(Icons.Rounded.Edit, c.t("编辑后重新发送", "Edit and resend"), Modifier.size(18.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun Composer(c: AiConversation, configured: Boolean) {
    val attach = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments(), c::attachments)
    val left = c.app.settings.optString("mobileBottomActionSide", "right") == "left"
    val canSend = !c.picking && (c.input.isNotBlank() || c.files.isNotEmpty())
    @Composable fun Submit() {
        LiquidIconButton({ if (c.busy) c.stop() else c.send() }, modifier = Modifier.size(40.dp), enabled = c.busy || canSend, filled = true) {
            Icon(if (c.busy) Icons.Rounded.Stop else Icons.AutoMirrored.Rounded.Send,
                if (c.busy) c.t("停止生成", "Stop") else c.t("发送", "Send"))
        }
    }
    @Composable fun Attach() {
        LiquidIconButton({ attach.launch(arrayOf("*/*")) }, enabled = !c.busy && !c.picking && c.files.size < 8) {
            Icon(Icons.Rounded.AttachFile, c.t("添加附件", "Attach files"))
        }
    }
    val glass = LocalStyle.current == Appearance.Glass
    val layout = if (glass) Modifier.padding(start = 8.dp, end = 8.dp, bottom = 8.dp) else Modifier
    AppSurface(layout, shape = if (glass) MaterialTheme.shapes.large else RectangleShape, tonalElevation = 4.dp) {
        Column(Modifier.fillMaxWidth().padding(if (glass) PaddingValues(4.dp) else PaddingValues(horizontal = 10.dp, vertical = 8.dp))) {
            if (!configured) {
                LiquidPrimaryButton({ c.app.go("ai") }, Modifier.align(if (left) Alignment.Start else Alignment.End)) {
                    Text(c.t("配置 AI 助手", "Configure assistant"))
                }
                return@Column
            }
            if (c.files.isNotEmpty()) {
                Column(Modifier.heightIn(max = 128.dp).verticalScroll(rememberScrollState())) {
                    val vision = c.selected()?.second?.vision == true
                    var remaining = 20L * 1024 * 1024
                    for (file in c.files) {
                        val sendImage = file.image && vision && file.size <= remaining
                        if (sendImage) remaining -= file.size
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(file.name, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            AiNote(if (sendImage) c.t("发送图片", "Send image") else c.t("仅元数据", "Metadata only"))
                            LiquidIconButton({ c.discard(file) }) { Icon(Icons.Rounded.Close, c.t("移除附件", "Remove file")) }
                        }
                    }
                }
            }
            if (c.picking) AppLinearProgressIndicator(Modifier.fillMaxWidth())
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (left) Submit() else Attach()
                AppTextField(c.input, { c.input = it }, Modifier.weight(1f), maxLines = 5,
                    placeholder = { Text(c.t("描述处理目标", "Describe your edit"), maxLines = 1, overflow = TextOverflow.Ellipsis) })
                if (left) Attach() else Submit()
            }
        }
    }
}

@Composable
fun ChatPage(app: MobileApp) {
    val activity = LocalActivity.current as? ComponentActivity
    val owner = remember(activity) { activity?.let { ViewModelProvider(it)[AiChatOwner::class.java] } }
    val c = remember(owner, app.activeId) {
        owner?.conversation?.takeIf { it.target == app.activeId && it.app === app } ?: AiConversation(app, app.activeId).also {
            owner?.conversation?.close(); owner?.conversation = it
        }
    }
    DisposableEffect(c, activity) { onDispose { if (activity?.isChangingConfigurations != true) c.stop() } }
    val selected = remember(c.route, app.settings) { c.selected() }
    val configured = selected != null && app.settings.optBoolean("aiEnabled", true)
    var view by remember { mutableStateOf("") }
    val list = rememberLazyListState()
    val canChange = !c.busy && !c.picking
    val session = c.session
    val scope = rememberCoroutineScope()
    var follow by remember(session.key) { mutableStateOf(true) }
    LaunchedEffect(list.isScrollInProgress) {
        if (!list.isScrollInProgress) follow = !list.canScrollForward
    }
    LaunchedEffect(session.key, session.messages.size, c.partial.length, c.details.length, c.busy) {
        if (follow || session.messages.lastOrNull()?.role == "user" && c.partial.isEmpty()) {
            val index = if (c.busy) session.messages.size else session.messages.lastIndex
            if (index >= 0) list.scrollToItem(index, Int.MAX_VALUE / 4)
        }
    }
    Column(Modifier.fillMaxSize().imePadding()) {
        PageHeader(session.title.ifBlank { app.t("AI 助手", "AI assistant") }, c.active?.name ?: app.t("未打开画布", "No active canvas"), app::back) {
            LiquidIconButton({ view = "history" }, enabled = canChange) { Icon(Icons.Rounded.History, c.t("历史会话", "Chat history")) }
            LiquidIconButton({ c.reset() }, enabled = canChange) { Icon(Icons.Rounded.Add, c.t("新建对话", "New chat")) }
            LiquidIconButton({ app.go("ai") }, enabled = canChange) { Icon(Icons.Rounded.Settings, c.t("AI 设置", "AI settings")) }
        }
        Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            ChatSelection(c, selected, canChange, Modifier.weight(1f))
            TextButton({ view = "tools" }, enabled = canChange) {
                Icon(Icons.Rounded.Tune, null)
                Text(if (c.approval == "auto") c.t("自动", "Auto") else c.t("询问", "Ask"))
            }
            if (c.canUndo) LiquidIconButton(c::undoLast, enabled = canChange) { Icon(Icons.AutoMirrored.Rounded.Undo, c.t("撤销画布编辑", "Undo edit")) }
        }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (session.messages.isEmpty()) item {
                    Panel {
                        AiLabel(c.t("想怎样处理媒体？", "What would you like to change?"))
                        Text(if (!configured) c.t("请启用助手并选择对话模型。", "Enable the assistant and select a chat model.") else
                            c.t("消息和当前画布会发给所选模型。附件仅发送元数据，视觉模型还可接收图片。", "The selected model receives messages, the canvas and attachment metadata. Vision models can also receive images."))
                        if (configured) {
                            val ideas = when (c.active?.kind) {
                                "image" -> listOf(c.t("等比缩小到 1280 像素宽", "Scale to 1280 pixels wide"), c.t("转为 WebP", "Convert to WebP"))
                                "audio" -> listOf(c.t("把响度标准化到 -16 LUFS", "Normalize to -16 LUFS"), c.t("转为 MP3", "Convert to MP3"))
                                else -> listOf(c.t("生成减小体积的转码方案", "Propose a smaller video encode"), c.t("提取音频为 MP3", "Extract audio as MP3"))
                            }
                            for (idea in ideas) SettingRow(idea, onClick = { c.input = idea }) { Icon(Icons.Rounded.Edit, null) }
                            if (!app.settings.optBoolean("aiWriteAccess")) TextButton({ app.go("ai") }) { Text(c.t("当前只读 · 编辑权限", "Read only · Edit permissions")) }
                        }
                    }
                }
                items(session.messages, key = { it.uid }) { ChatMessage(c, it) }
                if (c.busy) item { Panel {
                    AppLinearProgressIndicator(Modifier.fillMaxWidth())
                    AiNote(c.status)
                    if (c.details.isNotEmpty()) AiNote(c.details.takeLast(420))
                    if (c.partial.isNotEmpty()) Text(c.partial.takeLast(6000))
                } }
                if (!c.busy && session.tokens > 0) item { AiNote(c.t("会话用量", "Session usage") + " · ${session.tokens} tokens") }
            }
            if (list.canScrollForward) LiquidIconButton({
                follow = true; scope.launch { list.scrollToItem((list.layoutInfo.totalItemsCount - 1).coerceAtLeast(0), Int.MAX_VALUE / 4) }
            }, Modifier.align(Alignment.BottomCenter), tonal = true) { Icon(Icons.Rounded.KeyboardArrowDown, c.t("跳到最新消息", "Latest message")) }
        }
        Composer(c, configured)
    }
    when (view) {
        "history" -> HistoryBrowser(c) { view = "" }
        "tools" -> ChatTools(c) { view = "" }
    }
    c.question?.let { question -> key(question) { Approval(c, question) } }
}
