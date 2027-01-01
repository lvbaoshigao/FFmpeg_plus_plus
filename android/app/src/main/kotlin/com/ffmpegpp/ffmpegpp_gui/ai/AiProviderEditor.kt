package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.*
import java.net.URI

@Composable
private fun AiField(value: String, label: String, secret: Boolean = false, lines: Int = 1,
    numeric: Boolean = false, change: (String) -> Unit) {
    var visible by remember { mutableStateOf(false) }
    val app = LocalMobile.current
    AppTextField(value, { change(it.take(16384)) }, Modifier.fillMaxWidth(), label = { Text(label) },
        keyboardOptions = KeyboardOptions(keyboardType = when {
            secret -> KeyboardType.Password
            numeric -> KeyboardType.Decimal
            else -> KeyboardType.Text
        }, autoCorrectEnabled = false), singleLine = lines == 1, minLines = minOf(lines, 2), maxLines = lines,
        visualTransformation = if (secret && !visible) PasswordVisualTransformation() else VisualTransformation.None,
        trailingIcon = if (!secret) null else { {
            LiquidIconButton({ visible = !visible }) {
                Icon(if (visible) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility,
                    if (visible) app.t("隐藏内容", "Hide value") else app.t("显示内容", "Show value"))
            }
        } })
}

private class Limits(context: Int?, tokens: Int?, temperature: Double?, topP: Double? = null) {
    var window by mutableStateOf(context?.toString().orEmpty())
    var maximum by mutableStateOf(tokens?.toString().orEmpty())
    var temp by mutableStateOf(temperature?.toString().orEmpty())
    var top by mutableStateOf(topP?.toString().orEmpty())
    private fun String.number() = if (isBlank()) null else trim().toIntOrNull() ?: -1
    private fun String.decimal() = if (isBlank()) null else trim().replace(',', '.').toDoubleOrNull() ?: Double.NaN
    fun provider(p: AiProfile) = p.copy(context = window.number() ?: 0, maxTokens = maximum.number() ?: 0, temperature = temp.decimal() ?: Double.NaN)
    fun model(m: AiModel) = m.copy(context = window.number(), maxTokens = maximum.number(), temperature = temp.decimal(), topP = top.decimal())
}

@Composable
private fun Limits.Form(app: MobileApp, inherit: Boolean) {
    if (inherit) AiNote(app.t("留空继承提供商默认值", "Leave blank to inherit provider defaults"))
    AiField(window, app.t("上下文窗口（Token）", "Context window in tokens"), numeric = true) { window = it }
    AiField(maximum, app.t("最大输出（Token）", "Max output tokens"), numeric = true) { maximum = it }
    AiField(temp, app.t("温度 0–2", "Temperature 0–2"), numeric = true) { temp = it }
    if (inherit) AiField(top, "Top P 0–1", numeric = true) { top = it }
}

@Composable
private fun MultiChoice(app: MobileApp, label: String, choices: List<String>, selected: List<String>, set: (List<String>) -> Unit) {
    AiLabel(label)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (key in choices) {
            val zh = when (key) {
                "chat" -> "对话"; "vision" -> "视觉"; "tools" -> "工具"; "embedding" -> "嵌入"; "reasoning" -> "推理"
                "text" -> "文本"; "image" -> "图像"; else -> "语音"
            }
            AppFilterChip(key in selected, {
                val next = if (key in selected) selected - key else selected + key
                if (next.isNotEmpty()) set(next)
            }, { Text(app.t(zh, key.replaceFirstChar(Char::uppercase))) })
        }
    }
}

@Composable
private fun AiModelEditor(app: MobileApp, original: AiModel, provider: AiProfile, close: () -> Unit, save: (AiModel) -> Unit) {
    var m by remember { mutableStateOf(original) }
    val numbers = remember { Limits(original.context, original.maxTokens, original.temperature, original.topP) }
    var error by remember { mutableStateOf("") }
    AppAlertDialog(close, title = { Text(app.t("模型设置", "Model settings")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            AiField(m.id, app.t("模型 ID", "Model ID")) { m = m.copy(id = it) }
            AiField(m.name, app.t("显示名称", "Display name")) { m = m.copy(name = it) }
            ToggleRow(app.t("启用模型", "Enable model"), m.enabled) { m = m.copy(enabled = it) }
            MultiChoice(app, app.t("能力", "Capabilities"), aiCapabilities, m.capabilities) { m = m.copy(capabilities = it) }
            MultiChoice(app, app.t("输入模态", "Input"), aiModalities, m.input) { m = m.copy(input = it) }
            MultiChoice(app, app.t("输出模态", "Output"), aiModalities, m.output) { m = m.copy(output = it) }
            numbers.Form(app, true)
            if (error.isNotEmpty()) AiNote(error, true)
        }
    }, confirmButton = { TextButton({
        try {
            val next = numbers.model(m.copy(id = m.id.trim(), name = m.name.trim()))
            val test = provider.copy(name = "Test", base = "https://localhost", path = "", proxy = "", models = provider.models.filterNot { it.id == original.id } + next)
            test.check(app.zh)
            save(next)
        } catch (e: IllegalArgumentException) { error = e.message.orEmpty() }
    }) { Text(app.t("完成", "Done")) } }, dismissButton = { TextButton(close) { Text(app.t("取消", "Cancel")) } })
}

@Composable
private fun AiDiscoveredModels(app: MobileApp, ids: List<String>, close: () -> Unit, apply: (List<AiModel>) -> Unit) {
    var query by remember { mutableStateOf("") }
    var selected by remember { mutableStateOf(emptySet<String>()) }
    val shown = remember(ids, query) { ids.filter { it.contains(query.trim(), true) } }
    Dialog(close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        AiBrowserSheet {
            @Composable fun Header() = PageHeader(app.t("选择模型", "Select models"), "${selected.size} / ${ids.size}", close)
            // With a landscape keyboard even a fixed heading may leave no room for results.
            BoxWithConstraints(Modifier.weight(1f)) {
                val scrollHeader = maxHeight < 160.dp
                Column(Modifier.fillMaxSize()) {
                    if (!scrollHeader) Header()
                    LazyColumn(Modifier.weight(1f)) {
                        if (scrollHeader) item { Header() }
                        item(key = 0) {
                            AppTextField(query, { query = it }, label = { Text(app.t("按 ID 搜索", "Search model IDs")) }, singleLine = true, compact = true,
                                compactLabel = app.t("按 ID 搜索", "Search model IDs"),
                                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp))
                            FlowRow(Modifier.fillMaxWidth().padding(horizontal = 8.dp)) {
                                TextButton({ selected = selected + shown }) { Text(app.t("全选匹配项", "Select matches")) }
                                TextButton({ selected = emptySet() }) { Text(app.t("清空", "Clear")) }
                            }
                        }
                        items(shown, key = { it }) { id ->
                            Box(Modifier.padding(horizontal = 16.dp)) {
                                SettingRow(id, onClick = { selected = if (id in selected) selected - id else selected + id }) { SelectionMark(id in selected) }
                            }
                        }
                    }
                }
            }
            AiBottomAction(app, app.t("添加所选模型", "Add selected"), selected.isNotEmpty()) {
                apply(selected.map { AiModel(it) })
            }
        }
    }
}

@Composable
private fun AiBottomAction(app: MobileApp, label: String, enabled: Boolean, action: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = if (app.settings.optString("mobileBottomActionSide", "right") == "left") Arrangement.Start else Arrangement.End) {
        LiquidPrimaryButton(action, enabled = enabled, modifier = Modifier.heightIn(min = 26.dp)) { Text(label) }
    }
}

@Composable
internal fun AiProviderEditor(app: MobileApp, original: AiProfile, close: () -> Unit, reset: () -> Unit) {
    var p by remember { mutableStateOf(original) }
    val limits = remember { Limits(original.context, original.maxTokens, original.temperature) }
    var key by remember { mutableStateOf("") }
    var keys by remember { mutableStateOf("") }
    var headers by remember { mutableStateOf("") }
    var ready by remember { mutableStateOf(false) }
    var locked by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var advanced by remember { mutableStateOf(false) }
    var model by remember { mutableStateOf<AiModel?>(null) }
    var discovered by remember { mutableStateOf(emptyList<String>()) }
    var message by remember { mutableStateOf("") }
    var error by remember { mutableStateOf(false) }
    var filter by remember { mutableStateOf("") }
    var dismiss by remember { mutableStateOf(false) }
    var pending by remember { mutableStateOf("") }
    var trustedOrigin by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    fun origin(value: AiProfile) = runCatching { URI(value.base.trim()).let { it.scheme + "://" + it.rawAuthority } }.getOrDefault("")
    LaunchedEffect(original.id) {
        try {
            val (restored, auth) = withContext(Dispatchers.IO) { AiVault.open(original) }
            p = restored; trustedOrigin = origin(restored); key = auth.key; keys = auth.keys.joinToString("\n"); headers = auth.headers
            advanced = headers.isNotBlank() || p.proxy.isNotBlank()
            ready = true
        } catch (e: CancellationException) { throw e } catch (_: Exception) { locked = true }
    }
    fun leave() { if (ready) dismiss = true else close() }
    BackHandler { leave() }
    fun updateModels(next: List<AiModel>, preferred: String = p.model) {
        p = p.copy(models = next, model = next.firstOrNull { it.chat && it.id == preferred }?.id ?: next.firstOrNull { it.chat }?.id.orEmpty())
    }
    fun run(action: String) {
        if (busy) return
        val profile = limits.provider(p.copy(name = p.name.trim(), group = p.group.trim(), path = p.path.trim(),
            base = p.base.trim(), proxy = p.proxy.trim(), model = p.active?.id.orEmpty()))
        val auth = AiCredentials(key.trim(), keys.lines().map(String::trim).filter(String::isNotBlank), headers.trim())
        if (original.vault.isNotBlank() && trustedOrigin != origin(profile) && (key.isNotBlank() || keys.isNotBlank() || headers.isNotBlank() || '?' in profile.endpoint)) {
            pending = action; return
        }
        busy = true; message = ""; error = false
        scope.launch {
            try {
                profile.check(app.zh)
                auth.requestHeaders(profile, 0, app.zh)
                val client = AiClient(profile, auth, 0, app.zh)
                when (action) {
                    "save" -> {
                        val sealed = withContext(Dispatchers.IO) { AiVault.seal(profile, auth) }
                        val profiles = app.settings.aiProfiles()
                        app.storeProfiles(if (profiles.any { it.id == sealed.id }) profiles.map { if (it.id == sealed.id) sealed else it } else profiles + sealed)
                        close()
                    }
                    "balance" -> message = client.balance()
                    "ping" -> {
                        val start = System.nanoTime()
                        val chosen = profile.active
                        if (chosen == null) client.discover() else client.complete(chosen, "Reply OK.", listOf(AiTurn("user", "OK")), limit = minOf(chosen.maxTokens ?: profile.maxTokens, 64))
                        message = (if (chosen == null) app.t("模型列表可用", "Model list available") else app.t("对话测试成功", "Chat test passed")) + " · ${(System.nanoTime() - start) / 1000000} ms"
                    }
                    "models" -> {
                        val available = client.discover()
                        discovered = available - p.models.map { it.id }.toSet()
                        if (discovered.isEmpty()) message = app.t("没有可添加的新模型", "No new models to add")
                    }
                }
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                error = true
                message = if (e is AiFailure || e is IllegalArgumentException) e.message.orEmpty() else
                    app.t("无法保护凭据，原有设置已保留。请检查设备密钥库。", "Could not secure credentials. Previous settings retained. Check the device keystore.")
            } finally { busy = false }
        }
    }
    Column(Modifier.fillMaxSize().imePadding()) {
        PageHeader(p.name.ifBlank { app.t("新提供商", "New provider") }, app.t("提供商设置", "Provider settings"), ::leave)
        if (locked) {
            Panel(Modifier.padding(16.dp)) {
                AiNote(app.t("无法解密此提供商的凭据。请重试或重置凭据，旧记录会保留到确认重置。", "Cannot decrypt provider credentials. Retry or reset them. The original record is preserved until reset."), true)
                TextButton(reset) { Text(app.t("重置凭据", "Reset credentials")) }
            }
            return@Column
        }
        if (!ready) { AppLinearProgressIndicator(Modifier.fillMaxWidth()); return@Column }
        LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item { Panel {
                ToggleRow(app.t("启用提供商", "Enable provider"), p.enabled) { p = p.copy(enabled = it) }
                AiField(p.name, app.t("名称", "Name")) { p = p.copy(name = it) }
                AiField(p.group, app.t("分组", "Group")) { p = p.copy(group = it) }
                AiOptions(AiProtocol.entries.map { it.name to it.label }, p.protocol.name) { p = p.changeProtocol(AiProtocol.valueOf(it)) }
                AiField(p.base, app.t("API 地址", "API base URL")) { p = p.copy(base = it) }
                AiField(p.path, app.t("请求路径（完整地址时留空）", "Path (empty for full URL)")) { p = p.copy(path = it) }
                AiField(key, app.t("API 密钥（本地服务可留空）", "API key (optional for local servers)"), secret = true) { key = it }
                ToggleRow(app.t("轮换多个密钥", "Rotate API keys"), p.multi) { p = p.copy(multi = it) }
                if (p.multi) AiField(keys, app.t("每行一个密钥", "One key per line"), true, 6) { keys = it }
                AiNote(app.t("密钥和自定义请求头使用 Android 密钥库加密。", "Keys and custom headers are encrypted using Android Keystore."))
                SettingRow(app.t("高级设置", "Advanced"), app.t("代理、请求头和默认生成参数", "Proxy, headers and generation defaults"), { advanced = !advanced }) {
                    Icon(if (advanced) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, null)
                }
                if (advanced) {
                    AiField(p.proxy, app.t("代理地址", "Proxy URL")) { p = p.copy(proxy = it) }
                    AiField(headers, app.t("请求头，每行 Name: value", "Headers, one Name: value per line"), true, 6) { headers = it }
                    limits.Form(app, false)
                }
            } }
            item { Panel {
                AiLabel(app.t("模型", "Models") + " (${p.models.size})")
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    LiquidActionButton({ run("models") }, enabled = !busy) { Text(app.t("获取模型", "Fetch models")) }
                    LiquidOutlinedButton({ model = AiModel("") }, enabled = !busy) { Text(app.t("手动添加", "Add manually")) }
                    TextButton({ run("ping") }, enabled = !busy) { Text(if (p.active == null) app.t("测试连接", "Test connection") else app.t("测试对话", "Test chat")) }
                    TextButton({ run("balance") }, enabled = !busy) { Text(app.t("查询余额", "Balance")) }
                }
                AiNote(app.t("单选框指定默认模型。测试对话会向该模型发送一次简短请求。", "Choose a default model. Test chat sends a short request to that model."))
                if (p.models.isNotEmpty()) AiField(filter, app.t("筛选模型", "Filter models")) { filter = it }
            } }
            items(p.models.filter { it.id.contains(filter, true) || it.name.contains(filter, true) }, key = { it.id }) { item ->
                Panel {
                    SettingRow(item.label, if (item.label == item.id) item.capabilities.joinToString() else item.id,
                        { model = item }) { AppRadioButton(p.active == item, { p = p.copy(model = item.id) }, enabled = item.chat) }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        AppSwitch(item.enabled, { value -> updateModels(p.models.map { if (it == item) it.copy(enabled = value) else it }) })
                        Spacer(Modifier.weight(1f))
                        LiquidIconButton({ model = item }) { Icon(Icons.Rounded.Edit, app.t("编辑模型", "Edit model")) }
                        LiquidIconButton({ updateModels(p.models - item) }) { Icon(Icons.Rounded.DeleteOutline, app.t("移除模型", "Remove model")) }
                    }
                }
            }
        }
        if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        if (message.isNotEmpty()) Box(Modifier.padding(horizontal = 16.dp)) { AiNote(message, error) }
        AiBottomAction(app, app.t("保存提供商", "Save provider"), !busy) { run("save") }
    }
    if (dismiss) ConfirmDialog(app.t("放弃编辑？", "Discard edits?"), app.t("未保存的配置会丢失。", "Unsaved changes will be lost."), { dismiss = false }, close)
    if (pending.isNotEmpty()) ConfirmDialog(app.t("确认新的服务地址", "Confirm new endpoint"),
        app.t("继续会将现有密钥和请求头用于 ", "Existing credentials will be used with ") + origin(p), { pending = "" }) {
        trustedOrigin = origin(p); val action = pending; pending = ""; run(action)
    }
    if (discovered.isNotEmpty()) AiDiscoveredModels(app, discovered, { discovered = emptyList() }) {
        if (it.size + p.models.size > 1024) app.toast(app.t("最多添加 1024 个模型", "Model limit is 1024"))
        else { updateModels(p.models + it); discovered = emptyList() }
    }
    model?.let { previous ->
        AiModelEditor(app, previous, limits.provider(p), { model = null }) { updated ->
            val next = if (previous.id.isBlank()) p.models + updated else p.models.map { if (it.id == previous.id) updated else it }
            updateModels(next, if (previous.id == p.model) updated.id else p.model)
            model = null
        }
    }
}
