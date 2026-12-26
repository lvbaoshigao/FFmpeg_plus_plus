package com.ffmpegpp.ffmpegpp_gui

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import androidx.compose.runtime.snapshotFlow
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.conflate

internal data class QueueNotice(
    val name: String, val scene: String, val percent: Int?, val count: Int, val pending: Int,
    val speed: String, val remaining: String, val canPause: Boolean, val canResume: Boolean, val batch: String,
)

internal fun queueNotice(rows: List<QueueTask>, batchPaused: Boolean = false, batch: String = ""): QueueNotice? {
    val active = rows.filter { it.status.active }
    val running = active.firstOrNull { it.status == QueueStatus.RUNNING }
    val saving = active.firstOrNull { it.status == QueueStatus.SAVING }
    val paused = active.firstOrNull { it.status == QueueStatus.PAUSED }
    val focus = running ?: saving ?: paused ?: active.firstOrNull() ?: return null
    val scene = when (focus.status) {
        QueueStatus.SAVING -> "finalizing"
        QueueStatus.PAUSED -> "paused"
        QueueStatus.CANCELLING -> "cancelling"
        else -> "processing"
    }
    val percent = if (focus.status == QueueStatus.SAVING) 100
        else focus.measuredProgress?.let { (it * 100).toInt().coerceIn(0, 100) }
    return QueueNotice(focus.item.name, scene, percent, active.size, rows.count { it.status == QueueStatus.WAITING },
        running?.stats?.speed.orEmpty(), running?.remaining.orEmpty(), running != null && !batchPaused, paused != null || batchPaused, batch)
}

internal fun notifyQueueResult(app: MobileApp, title: String, name: String, success: Boolean) {
    if (!app.settings.optBoolean("enableSystemNotification", false)) return
    val context = app.context
    ColorOsFluidCloud.execute {
        val sent = if (ColorOsFluidCloud.isColorOs()) ColorOsFluidCloud.postTaskDone(context, title, name, success)
            else HyperOsIsland.postTaskDone(context, title, name, success)
        if (!sent) app.log(app.t("未能发送任务通知，请检查系统通知权限", "Task notification unavailable. Check notification permissions."),
            "warn", "queue")
    }
}

/** Android owns the process lifetime, while MobileApp owns the queue across Activity recreation. */
class ProcessingService : Service() {
    private val app get() = (application as MobileApplication).app
    private var updates: Job? = null
    private var cloudRequested = false
    private var lastStart = 0
    private val icon by lazy {
        resources.getIdentifier("ic_notification", "drawable", packageName).takeIf { it != 0 }
            ?: android.R.drawable.ic_dialog_info
    }

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStart = startId
        val queue = app.queue
        if (queue.batch.isNotEmpty() && intent?.data?.schemeSpecificPart == queue.batch) when (intent.action) {
            PAUSE -> queue.pauseAll()
            RESUME -> queue.resumeAll()
            STOP -> queue.cancelAll()
        }
        // A control action is already in the foreground. Re-posting a bare notification
        // here would temporarily remove the island (permanently for a no-op action).
        if (updates?.isActive == true) return START_NOT_STICKY
        HyperOsIsland.ensureChannels(this)
        val initial = queueNotice(queue.tasks, queue.batchPaused, queue.batch)
        // Even a task which finished between startForegroundService and this callback owes
        // Android an immediate foreground promotion before stopSelf.
        try {
            val notification = notification(initial, false)
            when {
                Build.VERSION.SDK_INT >= 35 -> startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING)
                Build.VERSION.SDK_INT >= 29 -> startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
                else -> startForeground(ID, notification)
            }
        } catch (e: Exception) {
            queue.foregroundServiceFailed()
            app.log(e.message.orEmpty(), "error", "queue")
            app.toast(app.t("后台服务启动失败，请保持应用打开", "Background service unavailable. Keep the app open."))
            stopSelf(startId)
            return START_NOT_STICKY
        }
        if (initial == null) finishService() else {
            updates = app.scope.launch {
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                val context = applicationContext
                val colorOs = withContext(Dispatchers.IO) { ColorOsFluidCloud.isColorOs() }
                var islandAllowed: Boolean? = null
                // A new batch can look identical to the one just completed. Its controls
                // still need fresh PendingIntents, even if the idle snapshot was conflated.
                snapshotFlow {
                    queueNotice(queue.tasks, queue.batchPaused, queue.batch) to app.settings
                }.conflate().collect { (notice, settings) ->
                    if (notice == null) {
                        if (queue.activeCount == 0) finishService()
                        return@collect
                    }
                    val island = settings.optBoolean("islandProgress")
                    if (!island) islandAllowed = null
                    if (island && islandAllowed == null) {
                        islandAllowed = withContext(Dispatchers.IO) { HyperOsIsland.isIslandAvailable(context) }
                    }
                    if (notice.batch != queue.batch) return@collect
                    runCatching { manager.notify(ID, notification(notice, island && islandAllowed == true)) }
                        .onFailure { app.log(it.message.orEmpty(), "warn", "queue") }
                    if (colorOs && settings.optBoolean("fluidCloudProgress") && notice.scene != "cancelling") {
                        cloudRequested = true
                        val detail = detail(notice)
                        val title = label(notice)
                        ColorOsFluidCloud.execute {
                            ColorOsFluidCloud.postProgress(context, notice.name, notice.percent ?: 0, notice.scene,
                                notice.name, notice.percent?.let { "$it%" } ?: title, detail,
                                notice.percent == null, notice.pending)
                        }
                    } else endCloud()
                    delay(1000)
                }
            }
        }
        return START_NOT_STICKY
    }

    private fun endCloud() {
        if (!cloudRequested) return
        cloudRequested = false
        val context = applicationContext
        ColorOsFluidCloud.execute { ColorOsFluidCloud.endProgress(context) }
    }

    private fun finishService() {
        updates?.cancel()
        updates = null
        endCloud()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf(lastStart)
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        app.log(app.t("系统后台处理时限已到", "Android background processing time limit reached"), "warn", "queue")
        app.queue.cancelAll()
        finishService()
    }

    override fun onDestroy() {
        updates?.cancel()
        endCloud()
        super.onDestroy()
    }

    private fun label(value: QueueNotice) = when (value.scene) {
        "paused" -> app.t("已暂停", "Paused")
        "cancelling" -> app.t("正在取消", "Cancelling")
        "finalizing" -> app.t("正在保存", "Saving")
        else -> app.t("处理中", "Processing")
    }

    private fun detail(value: QueueNotice): String = buildList {
        if (value.speed.isNotBlank()) add(value.speed)
        if (value.remaining.isNotBlank()) add(app.t("剩余 ", "ETA ") + value.remaining)
        if (value.count > 1) add(value.count.toString() + app.t(" 项进行中", " active"))
        if (value.pending > 0) add(value.pending.toString() + app.t(" 项等待", " queued"))
    }.joinToString(" · ")

    private fun action(batch: String, action: String, title: String): Notification.Action {
        // Extras do not distinguish PendingIntents. Use the full batch ID instead of a hash.
        val intent = Intent(this, ProcessingService::class.java).setAction(action)
            .setData(Uri.fromParts("ffmpegpp", batch, null))
        val pending = PendingIntent.getService(this, 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return Notification.Action.Builder(null as Icon?, title, pending).build()
    }

    private fun notification(value: QueueNotice?, island: Boolean): Notification {
        val open = Intent(this, MainActivity::class.java).setAction("com.ffmpegpp.ffmpegpp_gui.OPEN_QUEUE")
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val builder = Notification.Builder(this, LiveUpdateNotifications.PROGRESS_CHANNEL_ID)
            .setSmallIcon(icon).setOnlyAlertOnce(true).setOngoing(true).setShowWhen(false)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setContentIntent(PendingIntent.getActivity(this, ID, open,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        if (value == null) return builder.setContentTitle(app.t("处理队列", "Processing queue")).build()
        val label = label(value)
        val number = value.percent?.let { "$it%" }
        val detail = detail(value)
        builder.setContentTitle(value.name).setContentText(listOfNotNull(label, number, detail.takeIf { it.isNotBlank() }).joinToString(" · "))
        if (value.percent != null || value.canPause) builder.setProgress(100, value.percent ?: 0, value.percent == null)
        if (value.canPause) builder.addAction(action(value.batch, PAUSE, app.t("全部暂停", "Pause all")))
        if (value.canResume) builder.addAction(action(value.batch, RESUME, app.t("全部继续", "Resume all")))
        if (value.scene != "cancelling") builder.addAction(action(value.batch, STOP, app.t("全部停止", "Stop all")))
        if (value.scene == "processing" || value.scene == "finalizing") {
            LiveUpdateNotifications.requestPromotion(builder, number ?: label)
        }
        // Use the same notification for foreground and HyperOS so there is only one live row.
        if (island && value.scene != "cancelling") {
            val presentation = XiaomiIslandPresentation.fromProgress(
                value.name, value.percent ?: 0, scene = value.scene,
                secondaryText = detail, indeterminate = value.percent == null,
            )
            HyperOsIsland.attachIsland(this, builder, presentation)
        }
        return builder.build()
    }

    private companion object {
        const val ID = 2201
        const val PAUSE = "queue.pause"
        const val RESUME = "queue.resume"
        const val STOP = "queue.stop"
    }
}
