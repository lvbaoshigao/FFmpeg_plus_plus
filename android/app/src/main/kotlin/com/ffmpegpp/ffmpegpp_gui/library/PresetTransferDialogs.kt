package com.ffmpegpp.ffmpegpp_gui

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp

@Composable
private fun PasswordField(app: MobileApp, label: String, text: String, enabled: Boolean, change: (String) -> Unit) {
    var show by remember { mutableStateOf(false) }
    OutlinedTextField(text, change, Modifier.fillMaxWidth(), enabled, label = { Text(label) }, singleLine = true,
        visualTransformation = if (show) VisualTransformation.None else PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        trailingIcon = { IconButton({ show = !show }) {
            if (show) Icon(Icons.Rounded.VisibilityOff, app.t("隐藏口令", "Hide password"))
            else Icon(Icons.Rounded.Visibility, app.t("显示口令", "Show password"))
        } })
}

@Composable
internal fun PresetExportDialog(app: MobileApp, entry: LibraryPreset, close: () -> Unit) {
    val transfer = app.library.transfer
    var format by remember { mutableStateOf(if (entry.editable) PresetFormat.V3 else PresetFormat.LEGACY) }
    var description by remember { mutableStateOf(entry.description) }
    var encrypted by remember { mutableStateOf(false) }
    var algo by remember { mutableIntStateOf(2) }
    // Passwords never enter saved instance state, preferences or a document model.
    var password by remember { mutableStateOf("") }
    var repeat by remember { mutableStateOf("") }
    val busy = transfer.busy
    val canEncrypt = format != PresetFormat.LEGACY && (format != PresetFormat.JSON || entry.quick)
    val encrypt = canEncrypt && encrypted
    val cancel = { if (!busy) { transfer.message = null; close() } }
    AlertDialog(onDismissRequest = cancel, containerColor = glassDialogContainerColor(), title = { Text(app.t("导出配置", "Export preset")) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
            val formats = if (entry.editable) PresetFormat.entries else listOf(PresetFormat.LEGACY)
            for (value in formats) {
                val title = when (value) {
                    PresetFormat.V3 -> "FPPX V3"
                    PresetFormat.V2 -> "FPPX V2"
                    PresetFormat.LEGACY -> app.t("旧版 FPPX", "Legacy FPPX")
                    PresetFormat.JSON -> "JSON"
                }
                SettingRow(title, null, { if (!busy) format = value }) { RadioButton(value == format, null, enabled = !busy) }
            }
            Text(when {
                format == PresetFormat.LEGACY -> app.t("旧版仅支持部分节点，无法加密。", "Legacy supports a subset of nodes and no encryption.")
                format == PresetFormat.V2 -> app.t("用于早期版本。部分节点和扩展可能不受支持。", "Older versions may not support every node or extension.")
                format == PresetFormat.JSON && entry.quick -> app.t("保留可编辑节点和已停用的旧快捷项。", "Keeps editable steps and disabled legacy items.")
                format == PresetFormat.JSON -> app.t("可读的节点配置，未加密。", "Readable, unencrypted graph data.")
                entry.quick -> app.t("以包含媒体类型的可执行串行图导出。", "Exports an executable graph with the source media type.")
                else -> app.t("保留完整节点图和扩展数据。", "Preserves the graph and extension data.")
            }, style = MaterialTheme.typography.bodySmall)
            OutlinedTextField(description, { description = it }, Modifier.fillMaxWidth(), enabled = !busy,
                readOnly = !entry.editable, label = { Text(app.t("配置介绍", "Description")) }, maxLines = 4)
            if (canEncrypt) ToggleRow(app.t("口令加密", "Password protection"), encrypted) { if (!busy) encrypted = it }
            if (encrypt) {
                if (format == PresetFormat.JSON || format == PresetFormat.V2) {
                    Text(app.t("配置介绍仍然可见。", "The description remains visible."), color = MaterialTheme.colorScheme.error)
                }
                PasswordField(app, app.t("口令", "Password"), password, !busy) { password = it }
                PasswordField(app, app.t("确认口令", "Confirm password"), repeat, !busy) { repeat = it }
                if (repeat.isNotEmpty() && repeat != password) Text(app.t("两次口令不一致", "Passwords differ"), color = MaterialTheme.colorScheme.error)
                for (value in listOf(2, 1)) SettingRow(if (value == 2) "AES-256-CBC" else "AES-128-CBC", null,
                    { if (!busy) algo = value }) { RadioButton(value == algo, null, enabled = !busy) }
            }
            transfer.message?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }, confirmButton = { Button(enabled = !busy && (!encrypt || password.isNotEmpty() && password == repeat), onClick = {
        val changed = description != entry.description && entry.editable
        val outgoing = if (changed) entry.changed(description = description) else entry
        transfer.prepareExport(outgoing, format, if (encrypt) password else "", algo) { success ->
            if (success) {
                password = ""; repeat = ""
                if (changed) app.runJob { app.library.store(outgoing, entry) }
                close()
            }
        }
    }) { Text(app.t("导出", "Export")) } }, dismissButton = { TextButton(cancel, enabled = !busy) { Text(app.t("取消", "Cancel")) } })
}

@Composable
internal fun LibraryTransferDialogs(app: MobileApp, otherDialogOpen: Boolean, apply: (LibraryPreset) -> Unit) {
    val library = app.library
    val transfer = library.transfer
    val file = transfer.export
    val binary = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream"), transfer::finishExport)
    val json = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json"), transfer::finishExport)
    LaunchedEffect(file) {
        if (file != null && !transfer.picking) {
            transfer.picking = true
            try {
                val picker = if (file.extension == "json") json else binary
                picker.launch(transfer.suggestedName)
            } catch (e: Exception) {
                transfer.finishExport(null)
                library.error = e.message ?: app.t("无法打开文件选择器", "Could not open the file picker")
            }
        }
    }
    if (otherDialogOpen) return
    val dismiss = transfer::dismiss
    val busy = transfer.busy
    val message = transfer.message
    when (val state = transfer.importing) {
        is PresetImport.Password -> {
            var password by remember { mutableStateOf("") }
            AlertDialog(onDismissRequest = dismiss, containerColor = glassDialogContainerColor(), title = { Text(app.t("配置已加密", "Encrypted preset")) }, text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    PasswordField(app, app.t("输入口令", "Enter password"), password, !busy) { password = it }
                    if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
                    if (message != null) Text(message, color = MaterialTheme.colorScheme.error)
                }
            }, confirmButton = { Button({ transfer.retry(password) }, enabled = !busy && password.isNotEmpty()) {
                Text(app.t("解密", "Unlock"))
            } }, dismissButton = { TextButton(dismiss, enabled = !busy) { Text(app.t("取消", "Cancel")) } })
        }
        is PresetImport.Unknown -> {
            AlertDialog(onDismissRequest = dismiss, containerColor = glassDialogContainerColor(), title = { Text(app.t("发现未知节点", "Unknown nodes")) },
                text = { Text(message ?: (state.ids.joinToString() + "\n" + app.t("强制导入后可能无法执行，是否继续？",
                    "Forced imports may not run. Continue?")), Modifier.verticalScroll(rememberScrollState())) },
                confirmButton = { TextButton({ transfer.retry(force = true) }, enabled = !busy) { Text(app.t("强制导入", "Force import")) } },
                dismissButton = { TextButton(dismiss, enabled = !busy) { Text(app.t("取消", "Cancel")) } })
        }
        is PresetImport.Preview -> key(state) {
            val entry = state.entry
            var name by remember { mutableStateOf(library.suggestName(entry.name)) }
            var use by remember { mutableStateOf(false) }
            var saving by remember { mutableStateOf(false) }
            val suggested = library.suggestName(name)
            AlertDialog(onDismissRequest = { if (!saving) dismiss() }, containerColor = glassDialogContainerColor(), title = { Text(app.t("导入预览", "Import preview")) }, text = {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text(app.t("配置名称", "Preset name")) })
                    if (suggested != name.trim()) Text(app.t("将保存为 ", "Will save as ") + suggested)
                    if (entry.editable && app.media.isNotEmpty()) ToggleRow(app.t("导入后选择应用目标", "Choose files after import"), use) { use = it }
                    state.warnings.forEach { Text(it, color = MaterialTheme.colorScheme.error) }
                    message?.let { Text(it, color = MaterialTheme.colorScheme.error) }
                    PresetPreview(app, entry)
                }
            }, confirmButton = { Button(enabled = !saving && !busy && !library.loading && name.isNotBlank(), onClick = {
                saving = true
                app.runJob {
                    try {
                        val saved = library.store(entry.changed(suggested))
                        library.quickTab = saved.quick
                        library.search = ""
                        transfer.dismiss()
                        app.toast(app.t("已导入：", "Imported: ") + saved.name)
                        if (use) apply(saved)
                    } catch (e: Exception) { transfer.message = e.message ?: e.javaClass.simpleName }
                    finally { saving = false }
                }
            }) { Text(app.t("导入", "Import")) } }, dismissButton = { TextButton(dismiss, enabled = !saving) { Text(app.t("取消", "Cancel")) } })
        }
        null -> if (message != null) AlertDialog(onDismissRequest = dismiss, containerColor = glassDialogContainerColor(), title = { Text(app.t("操作失败", "Operation failed")) },
            text = { Text(message, Modifier.verticalScroll(rememberScrollState())) },
            confirmButton = { TextButton(dismiss) { Text(app.t("关闭", "Close")) } })
    }
}
