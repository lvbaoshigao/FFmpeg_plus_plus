package com.ffmpegpp.ffmpegpp_gui

import android.Manifest
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Article
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.util.Locale

internal fun QueueTask.label(app: MobileApp): String = when (status) {
    QueueStatus.WAITING -> app.t("等待处理", "Waiting")
    QueueStatus.RUNNING -> app.t("处理中", "Processing")
    QueueStatus.PAUSED -> app.t("已暂停", "Paused")
    QueueStatus.SAVING -> app.t("正在保存", "Saving")
    QueueStatus.CANCELLING -> app.t("正在取消", "Cancelling")
    QueueStatus.CANCELLED -> app.t("已取消", "Cancelled")
    QueueStatus.FAILED -> app.t("处理失败", "Failed")
    QueueStatus.DONE -> if (outputs.isEmpty()) app.t("完成，无产物", "Completed without output")
        else app.t("已完成", "Completed")
}

internal fun queueSize(bytes: Long): String = when {
    bytes >= 1L shl 30 -> String.format(Locale.ROOT, "%.2f GiB", bytes / 1073741824.0)
    bytes >= 1L shl 20 -> String.format(Locale.ROOT, "%.1f MiB", bytes / 1048576.0)
    bytes >= 1024 -> String.format(Locale.ROOT, "%.1f KiB", bytes / 1024.0)
    bytes > 0 -> "$bytes B"
    else -> "—"
}

@Composable
internal fun rememberQueueLauncher(app: MobileApp): (() -> Unit) -> Unit {
    var asked by rememberSaveable { mutableStateOf(false) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) app.toast(if (mobileNavVisible(app.settings, "queue"))
            app.t("通知权限已关闭，仍可在队列中查看进度", "Notifications are off. Check progress in the queue.")
        else app.t("通知权限已关闭，仍可在项目页查看进度", "Notifications are off. Check progress in Projects."))
    }
    return { block ->
        block()
        if (Build.VERSION.SDK_INT >= 33 && !asked && !HyperOsIsland.notificationsPermissionGranted(app.context)) {
            asked = true
            app.runJob { permission.launch(Manifest.permission.POST_NOTIFICATIONS) }
        }
    }
}

@Composable
fun QueuePage(app: MobileApp) {
    val queue = app.queue
    val rows = queue.tasks.sortedBy { if (it.status.active) 0 else if (it.status.terminal) 2 else 1 }
    val active = queue.activeCount
    val waiting = rows.count { it.status == QueueStatus.WAITING }
    val paused = rows.count { it.status == QueueStatus.PAUSED }
    val running = rows.any { it.status == QueueStatus.RUNNING }
    val finished = rows.count { it.status.terminal }
    val list = rememberLazyListState()
    var detailId by rememberSaveable { mutableStateOf<String?>(null) }
    var monitor by rememberSaveable { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf<String?>(null) }
    val launch = rememberQueueLauncher(app)
    fun start(task: QueueTask) = launch {
        if (task.status == QueueStatus.WAITING) queue.startOne(task.id) else queue.retry(task.id)
        if (task.status.terminal) detailId = null
    }
    val selected = rows.firstOrNull { it.id == detailId }
    if (selected != null) {
        BackHandler { detailId = null }
        key(selected.id) { QueueDetails(app, selected, { detailId = null }, { start(selected) }) }
        return
    }
    fun toggleMonitor() {
        monitor = !monitor
        if (monitor) list.requestScrollToItem(0)
    }
    PageShortcuts(app, ShortcutContext.Queue) { action ->
        if (menu || confirm != null || queue.loading) return@PageShortcuts
        when (action) {
            "queue_start_all" -> if (waiting > 0 && !queue.batchPaused) launch(queue::start)
            "queue_stop_all" -> if (active > 0 || waiting > 0) confirm = "stop"
            "queue_toggle_pause" -> if (queue.batchPaused || paused > 0) queue.resumeAll() else if (running) queue.pauseAll()
            "queue_monitor" -> toggleMonitor()
        }
    }
    Column(Modifier.fillMaxSize()) {
        val subtitle = when {
            queue.loading -> app.t("正在读取记录", "Loading history")
            queue.batchPaused && waiting > 0 -> app.t("已暂停调度 · 等待 $waiting", "Scheduling paused · $waiting waiting")
            active > 0 -> app.t("进行中 $active · 等待 $waiting", "$active active · $waiting waiting")
            waiting > 0 -> app.t("等待 $waiting · 已结束 $finished", "$waiting waiting · $finished finished")
            finished > 0 -> app.t("已结束 $finished 项", "$finished finished")
            else -> null
        }
        PageHeader(app.t("处理队列", "Queue"), subtitle) {
            when {
                queue.batchPaused || paused > 0 -> LiquidIconButton(onClick = queue::resumeAll) {
                    Icon(Icons.Outlined.PlayArrow, app.t("继续全部", "Resume all"), tint = MaterialTheme.colorScheme.primary)
                }
                running -> LiquidIconButton(onClick = queue::pauseAll) {
                    Icon(Icons.Outlined.Pause, app.t("暂停全部", "Pause all"))
                }
                waiting > 0 -> LiquidIconButton(onClick = { launch(queue::start) }, filled = true) {
                    Icon(Icons.Outlined.PlayArrow, app.t("开始全部", "Start all"))
                }
            }
            if (active > 0 || waiting > 0) LiquidIconButton(onClick = { confirm = "stop" }) {
                Icon(Icons.Outlined.Stop, app.t("停止全部", "Stop all"), tint = MaterialTheme.colorScheme.error)
            }
            Box {
                LiquidIconButton(onClick = { menu = true }) { Icon(Icons.Outlined.MoreVert, app.t("队列操作", "Queue actions")) }
                GlassDropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    if (!queue.batchPaused && active > 0 && waiting > 0) DropdownMenuItem(text = { Text(app.t("开始全部等待项", "Start all waiting")) },
                        onClick = { menu = false; launch(queue::start) })
                    if (running && paused > 0) DropdownMenuItem(text = { Text(app.t("暂停全部", "Pause all")) },
                        onClick = { menu = false; queue.pauseAll() })
                    DropdownMenuItem(text = { Text(if (monitor) app.t("隐藏系统监控", "Hide system monitor")
                        else app.t("显示系统监控", "Show system monitor")) },
                        leadingIcon = { Icon(Icons.Outlined.Memory, null) }, onClick = {
                            menu = false
                            toggleMonitor()
                        })
                    DropdownMenuItem(text = { Text(app.t("清除已结束任务", "Clear finished tasks")) },
                        leadingIcon = { Icon(Icons.Outlined.CleaningServices, null) }, enabled = finished > 0 && !queue.loading,
                        onClick = { menu = false; confirm = "finished" })
                    DropdownMenuItem(text = { Text(app.t("清空队列", "Clear queue")) },
                        leadingIcon = { Icon(Icons.Outlined.DeleteSweep, null) }, enabled = active == 0 && rows.isNotEmpty() && !queue.loading,
                        onClick = { menu = false; confirm = "all" })
                    DropdownMenuItem(text = { Text(app.t("查看日志", "View logs")) },
                        leadingIcon = { Icon(Icons.AutoMirrored.Outlined.Article, null) }, onClick = { menu = false; app.go("logs") })
                }
            }
        }
        if (!monitor) QueueMonitorSummary(app, ::toggleMonitor)
        if (queue.loading) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        LazyColumn(state = list, modifier = Modifier.weight(1f).fillMaxWidth(),
            contentPadding = workspaceListPadding(horizontal = 12.dp, top = 8.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            if (queue.storageError.isNotBlank()) item("storage") { Panel {
                Text(queue.storageError, color = MaterialTheme.colorScheme.error)
            } }
            if (monitor) item("monitor") { SystemMonitorPanel(app) }
            if (rows.isEmpty() && !queue.loading) item("empty") {
                MediaEmptyState(
                    artwork = MediaArtwork.Queue,
                    title = app.t("队列为空", "Your queue is empty"),
                    description = app.t("从项目选择文件，设置处理流程后加入队列。",
                        "Choose files in Projects, set up a workflow, then add them to the queue."),
                    action = app.t("前往项目", "Go to Projects"),
                    centerInViewport = !monitor && queue.storageError.isBlank(),
                ) { app.go("project") }
            }
            items(rows, key = { "task_" + it.id }) { task ->
                Panel(contentPadding = PaddingValues(horizontal = 14.dp, vertical = 8.dp)) {
                    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).clip(MaterialTheme.shapes.small)
                        .clickable(role = Role.Button, onClickLabel = app.t("查看任务详情", "View task details")) { detailId = task.id },
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        ProjectThumbnail(app, task.item, Modifier.size(52.dp))
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(task.item.name, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            Text(task.label(app), style = MaterialTheme.typography.labelLarge,
                                color = if (task.status == QueueStatus.FAILED) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
                        }
                        Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    QueueProgress(app, task)
                    if (task.message.isNotBlank()) Text(task.message, style = MaterialTheme.typography.bodyMedium,
                        color = if (task.status == QueueStatus.FAILED) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 3, overflow = TextOverflow.Ellipsis)
                    QueueControls(app, task, { start(task) }, { detailId = task.id })
                }
            }
        }
    }
    confirm?.let { operation ->
        val stop = operation == "stop"
        val title = when (operation) {
            "stop" -> app.t("停止全部任务？", "Stop all tasks?")
            "all" -> app.t("清空队列？", "Clear the queue?")
            else -> app.t("清除已结束任务？", "Clear finished tasks?")
        }
        val message = if (stop) app.t("正在处理、已暂停和等待中的任务都将取消。", "Running, paused and waiting tasks will be cancelled.")
            else app.t("仅移除任务记录，已保存的文件会保留。", "Only task records will be removed. Saved files are kept.")
        ConfirmDialog(title, message, { confirm = null }) {
            confirm = null
            if (stop) queue.cancelAll() else queue.clear(operation == "all")
        }
    }
}

@Composable
internal fun QueueProgress(app: MobileApp, task: QueueTask) {
    val measured = task.measuredProgress
    if (measured != null) {
        AppLinearProgressIndicator(Modifier.fillMaxWidth(), progress = { measured })
    } else if (task.status == QueueStatus.RUNNING) {
        AppLinearProgressIndicator(Modifier.fillMaxWidth())
    }
    val line = buildList {
        if (measured != null) add((measured * 100).toInt().toString() + "%")
        if (task.status.active && task.steps.isNotEmpty()) add(app.t("步骤 ", "Step ") + (task.step + 1) + "/" + task.steps.size)
        if (task.status == QueueStatus.RUNNING) {
            if (task.stats.speed.isNotBlank()) add(task.stats.speed)
            if (task.remaining.isNotBlank()) add(app.t("剩余 ", "ETA ") + task.remaining)
        }
        if (task.outputs.isNotEmpty()) {
            val count = task.outputs.sumOf { it.fileCount }
            add(app.t("$count 个文件", "$count file(s)"))
            add(queueSize(task.outputs.sumOf { it.bytes }))
        }
    }.joinToString(" · ")
    if (line.isNotEmpty()) Text(line, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
internal fun QueueControls(app: MobileApp, task: QueueTask, start: () -> Unit, details: (() -> Unit)? = null) {
    val queue = app.queue
    var remove by remember { mutableStateOf(false) }
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        when (task.status) {
            QueueStatus.WAITING -> QueueAction(Icons.Outlined.PlayArrow, app.t("开始", "Start"), start)
            QueueStatus.PAUSED -> QueueAction(Icons.Outlined.PlayArrow, app.t("继续", "Resume"), { queue.resume(task.id) })
            QueueStatus.RUNNING -> QueueAction(Icons.Outlined.Pause, app.t("暂停", "Pause"), { queue.pause(task.id) })
            QueueStatus.CANCELLED, QueueStatus.FAILED -> if (!task.legacy) QueueAction(Icons.Outlined.Refresh, app.t("重试", "Retry"), start)
            QueueStatus.DONE -> {
                val first = task.outputs.singleOrNull()
                if (first != null && !first.directory) {
                    QueueAction(Icons.AutoMirrored.Outlined.OpenInNew, app.t("打开", "Open"), { app.openQueueOutput(first) })
                    LiquidIconButton(onClick = { app.openQueueOutput(first, true) }) {
                        Icon(Icons.Outlined.Share, app.t("分享", "Share") + " · " + first.name)
                    }
                } else if (details != null && task.outputs.isNotEmpty()) {
                    QueueAction(Icons.Outlined.FolderOpen, app.t("查看输出", "View outputs"), details)
                }
                if (details == null && !task.legacy) QueueAction(Icons.Outlined.Refresh, app.t("再次处理", "Run again"), start)
            }
            else -> Unit
        }
        if ((task.status.active || task.status == QueueStatus.WAITING) && task.status != QueueStatus.CANCELLING) {
            TextButton(onClick = { queue.cancel(task.id) }, modifier = Modifier.heightIn(min = 48.dp)) {
                Text(app.t("停止", "Stop"), color = MaterialTheme.colorScheme.error)
            }
        }
        if (!task.status.active) LiquidIconButton(onClick = { remove = true }) {
            Icon(Icons.Outlined.DeleteOutline, app.t("移除任务", "Remove task") + " · " + task.item.name)
        }
    }
    if (remove) ConfirmDialog(app.t("移除任务记录？", "Remove task record?"),
        task.item.name + "\n" + app.t("已保存的文件会保留。", "Saved files are kept."), { remove = false }) {
        remove = false
        queue.remove(task.id)
    }
}

@Composable
private fun QueueAction(icon: ImageVector, title: String, action: () -> Unit) {
    LiquidActionButton(onClick = action, modifier = Modifier.heightIn(min = 48.dp)) {
        Icon(icon, null, Modifier.size(18.dp))
        Text(title)
    }
}
