package com.ffmpegpp.ffmpegpp_gui

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.text.DateFormat
import java.util.Date

@Composable
internal fun QueueDetails(app: MobileApp, task: QueueTask, back: () -> Unit, start: () -> Unit) {
    var section by rememberSaveable { mutableStateOf("files") }
    var folder by rememberSaveable { mutableStateOf<String?>(null) }
    var exportPath by rememberSaveable { mutableStateOf("") }
    var exportName by rememberSaveable { mutableStateOf("") }
    var exportBytes by rememberSaveable { mutableLongStateOf(0L) }
    var exporting by remember { mutableStateOf(false) }
    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val uri = result.data?.data?.takeIf { result.resultCode == Activity.RESULT_OK }
        if (uri != null && exportPath.isNotBlank()) {
            val source = QueueOutput(exportPath, exportName, exportBytes)
            exporting = true
            app.runJob {
                try {
                    withContext(Dispatchers.IO) { copyQueueDocument(app.context, source, uri) }
                    app.toast(app.t("文件已导出", "File exported"))
                } finally { exporting = false }
            }
        }
    }
    val treePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { tree ->
        if (tree != null && exportPath.isNotBlank()) {
            val source = QueueOutput(exportPath, exportName, 0L, directory = true)
            exporting = true
            app.runJob {
                try {
                    val result = withContext(Dispatchers.IO) {
                        val children = listQueueDirectory(app.context, source)
                        publishQueueTree(app.context, tree, source.name, true, children) {}
                    }
                    app.toast(app.t("已导出文件夹", "Folder exported") + " · " + result.name)
                } finally { exporting = false }
            }
        }
    }
    fun export(output: QueueOutput) {
        exportPath = output.location
        exportName = output.name
        exportBytes = output.bytes
        app.runJob {
            if (output.directory) treePicker.launch(null) else filePicker.launch(
                Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(queueMime(output.name)).putExtra(Intent.EXTRA_TITLE, output.name)
            )
        }
    }
    val selected = task.outputs.firstOrNull { it.location == folder }
    if (selected != null) {
        BackHandler { folder = null }
        var error by remember(selected) { mutableStateOf("") }
        val children by produceState<List<QueueOutput>?>(null, selected) {
            try { value = withContext(Dispatchers.IO) { listQueueDirectory(app.context, selected) } }
            catch (e: Exception) { error = e.message ?: e.javaClass.simpleName }
        }
        Column(Modifier.fillMaxSize()) {
            PageHeader(selected.name, queueSize(selected.bytes), { folder = null })
            if (exporting || children == null && error.isBlank()) AppLinearProgressIndicator(Modifier.fillMaxWidth())
            LazyColumn(contentPadding = workspaceListPadding(horizontal = 12.dp, top = 8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (error.isNotBlank()) item { Text(error, color = MaterialTheme.colorScheme.error) }
                if (children?.isEmpty() == true) item { Text(app.t("目录为空", "Folder is empty")) }
                items(children.orEmpty(), key = { it.location }) { file ->
                    OutputPanel(app, file, !exporting, { app.openQueueOutput(file) }, { export(file) }, parent = selected)
                }
            }
        }
        return
    }
    val stats = task.stats
    val names = remember { nodeCatalog().associateBy { it.type } }
    val sections = listOf("files" to app.t("文件", "Files"), "steps" to app.t("步骤", "Steps"), "logs" to app.t("日志", "Logs"))
    Column(Modifier.fillMaxSize()) {
        PageHeader(app.t("任务详情", "Task details"), task.item.name, back)
        if (exporting) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(modifier = Modifier.fillMaxSize(), contentPadding = workspaceListPadding(horizontal = 12.dp, top = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            item("summary") {
                Panel {
                    SelectionContainer { Text(task.item.name, style = MaterialTheme.typography.titleMedium) }
                    Text(task.label(app), style = MaterialTheme.typography.titleMedium,
                        color = if (task.status == QueueStatus.FAILED) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
                    QueueProgress(app, task)
                    if (task.message.isNotEmpty()) SelectionContainer { Text(task.message) }
                    QueueControls(app, task, start)
                    if (task.created > 0) Text(remember(task.created, app.zh) {
                        DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(task.created))
                    }, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    val metrics = listOf(app.t("进度时间", "Media time") to stats.current, app.t("总时长", "Duration") to stats.duration,
                        app.t("速度", "Speed") to stats.speed, "FPS" to stats.fps, app.t("码率", "Bitrate") to stats.bitrate,
                        app.t("帧", "Frames") to (stats.frame.takeIf { it > 0 }?.toString().orEmpty())).filter { it.second.isNotBlank() }
                    if (metrics.isNotEmpty()) FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        for ((label, value) in metrics) Column {
                            Text(label, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            Text(value, style = MaterialTheme.typography.bodyLarge)
                        }
                    }
                }
            }
            item("sections") {
                AppSegments(sections.map { it.second }, sections.indexOfFirst { it.first == section }.coerceAtLeast(0)) {
                    section = sections[it].first
                }
            }
            when (section) {
                "steps" -> {
                    if (task.steps.isEmpty()) item { Text(app.t("任务启动后显示处理步骤", "Steps appear when the task starts.")) }
                    itemsIndexed(task.steps) { index, action ->
                        val current = index == task.step
                        val done = task.stepCompleted(index)
                        val skipped = index in task.skippedSteps
                        Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Icon(when {
                                skipped -> Icons.Outlined.RemoveCircleOutline
                                done -> Icons.Outlined.CheckCircle
                                current && task.status == QueueStatus.FAILED -> Icons.Outlined.ErrorOutline
                                current && task.status == QueueStatus.PAUSED -> Icons.Outlined.Pause
                                current && task.status.active -> Icons.Outlined.PlayArrow
                                else -> Icons.Outlined.RadioButtonUnchecked
                            }, if (skipped) app.t("已跳过", "Skipped") else if (done) app.t("已处理", "Processed")
                                else if (current) task.label(app) else app.t("未执行", "Not run"),
                                tint = if (current || done) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                            Text((index + 1).toString() + ". " + queueStepName(app, action, names) +
                                if (skipped) app.t("（已跳过）", " (skipped)") else "", style = MaterialTheme.typography.bodyLarge)
                        }
                    }
                }
                "logs" -> {
                    if (task.command.isNotBlank()) item { CopyPanel(app, app.t("执行命令", "Command"), task.command) }
                    if (task.logs.isNotEmpty()) item { CopyPanel(app, app.t("处理日志", "Execution log"), task.logs.joinToString("\n")) }
                    if (task.logs.isEmpty() && task.command.isBlank()) item { Text(app.t("尚无处理日志", "No processing log yet")) }
                }
                else -> {
                    if (task.outputs.isNotEmpty()) item { Text(app.t("输出文件", "Outputs"), style = MaterialTheme.typography.titleMedium) }
                    items(task.outputs, key = { it.location }) { output ->
                        OutputPanel(app, output, !exporting, {
                            if (output.directory) folder = output.location else app.openQueueOutput(output)
                        }, { export(output) })
                    }
                    item { Panel {
                        Text(app.t("输入文件", "Input"), style = MaterialTheme.typography.titleMedium)
                        SelectionContainer { Text(task.item.path, style = MaterialTheme.typography.bodyMedium) }
                        if (task.item.path.isNotBlank()) LiquidActionButton(onClick = { app.open(File(task.item.path)) },
                            modifier = Modifier.heightIn(min = 36.dp)) {
                            Text(app.t("打开原文件", "Open input"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                        }
                    } }
                }
            }
        }
    }
}

@Composable
private fun OutputPanel(
    app: MobileApp, output: QueueOutput, allowExport: Boolean, open: () -> Unit,
    export: () -> Unit, parent: QueueOutput? = null,
) {
    val folder = remember(output, parent) { output.containingFolder(parent) }
    Panel {
        Text(output.name, style = MaterialTheme.typography.titleMedium)
        SelectionContainer {
            Text(output.location, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Text(queueSize(output.bytes), style = MaterialTheme.typography.labelLarge)
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp)) {
            LiquidActionButton(onClick = open, modifier = Modifier.heightIn(min = 36.dp)) {
                Text(if (output.directory) app.t("浏览目录", "Browse folder") else app.t("打开", "Open"),
                    maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
            }
            if (folder != null) LiquidActionButton(onClick = { app.revealQueueOutput(output, folder) },
                modifier = Modifier.heightIn(min = 36.dp)) {
                Text(app.t("打开所在位置", "Show in folder"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
            }
            LiquidActionButton(onClick = export, enabled = allowExport, modifier = Modifier.heightIn(min = 36.dp)) {
                Text(app.t("另存为", "Save as"), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
            }
            if (!output.directory) LiquidIconButton(onClick = { app.openQueueOutput(output, true) }) {
                Icon(Icons.Outlined.Share, app.t("分享", "Share") + " · " + output.name)
            }
        }
    }
}

@Composable
private fun CopyPanel(app: MobileApp, title: String, value: String) {
    Panel {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
            LiquidIconButton(onClick = {
                app.runJob {
                    val clipboard = app.context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    clipboard.setPrimaryClip(ClipData.newPlainText(title, value))
                    app.toast(app.t("已复制", "Copied"))
                }
            }) { Icon(Icons.Outlined.ContentCopy, app.t("复制", "Copy") + " · " + title) }
        }
        SelectionContainer { Text(value, style = MaterialTheme.typography.bodySmall, fontFamily = FontFamily.Monospace) }
    }
}

private fun queueStepName(app: MobileApp, action: String, names: Map<String, NodeSpec>): String = when (action) {
    "transcode" -> app.t("转码", "Transcode")
    "subtitle" -> app.t("字幕处理", "Subtitles")
    "concat" -> app.t("合并媒体", "Concatenate media")
    "image_sequence" -> app.t("图片序列转视频", "Image sequence to video")
    "extract_frame", "frame" -> app.t("提取帧", "Extract frames")
    "remove_metadata" -> app.t("移除元数据", "Remove metadata")
    "media_compress" -> app.t("压缩媒体", "Compress media")
    "plugin_node" -> app.t("插件", "Plugin")
    "copy" -> app.t("复制文件", "Copy file")
    else -> names[action]?.let { app.t(it.zh, it.en) } ?: action
}
