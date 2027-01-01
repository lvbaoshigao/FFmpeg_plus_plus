package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.background
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Pause
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.unit.TextUnit

// Enqueueing is deliberately separate from starting work. Keep the action in the menu,
// away from the read-only progress summary, when the queue shortcut is hidden.
@Composable
internal fun projectProcessAction(app: MobileApp): ProjectAction? {
    val queue = app.queue
    val launch = rememberQueueLauncher(app)
    val paused by remember(queue) { derivedStateOf { queue.batchPaused || queue.tasks.any { it.status == QueueStatus.PAUSED } } }
    val waiting by remember(queue) { derivedStateOf { queue.tasks.any { it.status == QueueStatus.WAITING } } }
    return when {
        paused -> ProjectAction(app.t("继续处理", "Resume processing"), Icons.Outlined.PlayArrow, run = queue::resumeAll)
        waiting -> ProjectAction(app.t("开始处理", "Start processing"), Icons.Outlined.PlayArrow) { launch(queue::start) }
        else -> null
    }
}

// Only aggregate information crosses into the dialog. A mixed set has no single status.
private data class ProjectProgress(val status: QueueStatus?, val active: Int, val waiting: Int, val percent: Int?)

private fun TaskQueue.projectProgress(): ProjectProgress? {
    if (activeCount == 0) return null
    val first = tasks.first { it.status.active }.status
    return ProjectProgress(
        status = first.takeIf { tasks.all { !it.status.active || it.status == first } },
        active = activeCount,
        waiting = tasks.count { it.status == QueueStatus.WAITING },
        percent = if (progressKnown) (progress * 100).toInt() else null,
    )
}

@Composable
internal fun ProjectQueueProgress(app: MobileApp) {
    val summary by remember(app) { derivedStateOf { app.queue.projectProgress() } }
    val progress = summary ?: return
    var open by remember { mutableStateOf(false) }
    val status = when (progress.status) {
        QueueStatus.PAUSED -> app.t("已暂停", "Paused")
        QueueStatus.SAVING -> app.t("正在保存", "Saving")
        QueueStatus.CANCELLING -> app.t("正在取消", "Cancelling")
        else -> app.t("处理中", "Processing")
    }
    val label = app.t("任务进度", "Task progress")
    val description = progress.percent?.let { "$status · $it%" } ?: status
    val colors = MaterialTheme.colorScheme
    val minimumLabel = with(LocalDensity.current) { 5.dp.toSp().value.coerceAtMost(5f).sp }
    // The header measures actions first. Reserve room for its title even with a back button.
    BoxWithConstraints {
        val compact = maxWidth < 190.dp
        val wide = maxWidth >= 320.dp
        Box(Modifier.widthIn(min = 24.dp, max = if (wide) 78.dp else 45.dp).heightIn(min = 24.dp)
            .rowAction(onClick = { open = true }, shape = CircleShape)
            .clearAndSetSemantics { contentDescription = label; stateDescription = description },
            contentAlignment = Alignment.Center) {
            // The toolbar already provides a lens and a rim. Only the activity
            // ring and its label belong inside the shared control.
            val pill = if (LocalHeaderAction.current) Modifier else Modifier.background(colors.primaryContainer, CircleShape)
                    .border(.5.dp, colors.primary.copy(alpha = .42f), CircleShape)
            Row(pill.heightIn(min = 24.dp)
                .padding(horizontal = if (compact) 4.dp else 6.dp, vertical = 3.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically) {
                val icon = Modifier.size(12.dp)
                when {
                    progress.status == QueueStatus.PAUSED -> Icon(Icons.Outlined.Pause, null, icon, tint = colors.onPrimaryContainer)
                    progress.percent != null -> CircularProgressIndicator(progress = { progress.percent / 100f },
                        modifier = icon, color = colors.onPrimaryContainer, strokeWidth = 1.dp,
                        trackColor = colors.onPrimaryContainer.copy(alpha = .22f))
                    LocalMotionDisabled.current -> Icon(Icons.Outlined.Schedule, null, icon, tint = colors.onPrimaryContainer)
                    else -> CircularProgressIndicator(modifier = icon, color = colors.onPrimaryContainer, strokeWidth = 1.dp)
                }
                if (!compact) Text(if (wide) description else progress.percent?.let { "$it%" } ?: status,
                    color = colors.onPrimaryContainer,
                    style = MaterialTheme.typography.labelSmall.copy(fontSize = 10.sp, lineHeight = TextUnit.Unspecified),
                    maxLines = 1, softWrap = false,
                    autoSize = TextAutoSize.StepBased(minFontSize = minimumLabel, maxFontSize = 10.sp, stepSize = .5.sp))
            }
        }
    }
    if (open) Dialog(onDismissRequest = { open = false },
        properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.dialogGutters()) {
            AppSurface(Modifier.widthIn(max = 380.dp).fillMaxWidth().testTag("project-progress-dialog"),
                shape = RoundedCornerShape(28.dp), color = colors.surfaceContainer, dialog = true,
                contentColor = colors.onSurface, border = BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .65f))) {
                Column(Modifier.verticalScroll(rememberScrollState()).padding(22.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    Text(app.t("任务概况", "Task summary"), style = MaterialTheme.typography.titleLarge)
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Text(description, style = MaterialTheme.typography.titleMedium, color = colors.primary)
                        progress.percent?.let { percent ->
                            AppLinearProgressIndicator(Modifier.fillMaxWidth().height(6.dp), progress = { percent / 100f })
                        }
                        val active = progress.active
                        val waiting = progress.waiting
                        Text(app.t("进行中 $active · 等待 $waiting", "$active active · $waiting waiting"),
                            style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                    }
                    LiquidActionButton(onClick = { open = false }, modifier = Modifier.fillMaxWidth().heightIn(min = 24.dp)) {
                        Text(app.t("关闭", "Close"), maxLines = 1, softWrap = false)
                    }
                }
            }
        }
    }
}
