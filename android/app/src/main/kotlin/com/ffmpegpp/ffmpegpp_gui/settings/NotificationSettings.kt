package com.ffmpegpp.ffmpegpp_gui

import android.Manifest
import android.os.Build
import android.view.ViewTreeObserver
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlin.coroutines.resumeWithException
import kotlin.coroutines.resume

// Serialize ColorOS provider calls with the progress publisher to avoid interleaving IPC.
private suspend fun <T> notificationIo(block: () -> T): T = suspendCancellableCoroutine { cont ->
    ColorOsFluidCloud.execute {
        if (cont.isActive) try { cont.resume(block()) }
        catch (e: Exception) { cont.resumeWithException(e) }
    }
}

@Composable
internal fun NotificationSettings(app: MobileApp) {
    val context = app.context
    val view = LocalView.current
    var revision by remember { mutableIntStateOf(0) }
    var status by remember { mutableStateOf<Map<String, Any?>?>(null) }
    var report by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val request = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        revision++
        if (!granted) report = app.t("通知权限未授予。若无法再次申请，请打开系统通知设置。",
            "Notifications are not allowed. If no prompt appears, open system settings.")
    }
    fun requestIfNeeded() {
        if (Build.VERSION.SDK_INT >= 33 && !HyperOsIsland.notificationsPermissionGranted(context)) {
            request.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
    }
    DisposableEffect(view) {
        val observer = view.viewTreeObserver
        val listener = ViewTreeObserver.OnWindowFocusChangeListener { if (it) revision++ }
        observer.addOnWindowFocusChangeListener(listener)
        onDispose { if (observer.isAlive) observer.removeOnWindowFocusChangeListener(listener) }
    }
    LaunchedEffect(revision) {
        try {
            status = notificationIo {
                HyperOsIsland.ensureChannels(context)
                HyperOsIsland.status(context) + ColorOsFluidCloud.status(context)
            }
        } catch (e: CancellationException) { throw e }
        catch (e: Exception) { report = app.t("获取通知状态失败", "Cannot read notification status") + " · " + e.message.orEmpty() }
    }
    fun test(block: () -> String) {
        if (busy) return
        busy = true
        app.runJob {
            try { report = notificationIo(block) }
            finally { busy = false; revision++ }
        }
    }
    fun result(sent: Boolean) = if (sent) app.t("测试请求已发送", "Test request sent") else
        app.t("系统未接受请求，请检查通知权限和通道。", "Request declined. Check notification access and channels.")
    fun openSettings(promotion: Boolean = false) {
        val opened = if (promotion) LiveUpdateNotifications.openPromotionSettings(context)
            else HyperOsIsland.openNotificationSettings(context)
        if (!opened) app.toast(app.t("无法打开系统通知设置", "Cannot open system notification settings"))
    }
    Panel {
        ToggleRow(app.t("任务完成系统通知", "Task completion notifications"),
            app.settings.optBoolean("enableSystemNotification"), app.t("任务结束时通知处理结果。", "Notify me when a task finishes.")) {
            app.put("enableSystemNotification", it)
            if (it) requestIfNeeded()
        }
        val info = status
        if (info == null && report.isEmpty()) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        if (info != null) {
            fun state(key: String) = info[key] == true
            fun label(good: Boolean) = if (good) app.t("已允许", "Allowed") else app.t("未开启", "Off")
            if (Build.VERSION.SDK_INT >= 33) SettingRow(app.t("通知权限", "Permission"),
                label(state("postNotificationsGranted")), if (state("postNotificationsGranted")) null else ::requestIfNeeded) {
                if (!state("postNotificationsGranted")) TextButton(onClick = ::requestIfNeeded) { Text(app.t("申请权限", "Allow")) }
            }
            SettingRow(app.t("系统通知设置", "System notification settings"), listOf(
                app.t("总开关", "App") + " · " + label(state("notificationsEnabled")),
                app.t("完成通知", "Completion") + " · " + label(state("channelDoneExists") && (info["doneChannelImportance"] as? Int ?: 0) > 0),
                app.t("进度通知", "Progress") + " · " + label(state("channelProgressExists") && state("progressChannelEnabled")),
            ).joinToString("\n"), { openSettings() })
            if (state("islandAvailable")) ToggleRow(app.t("小米超级岛进度", "HyperOS Island progress"),
                app.settings.optBoolean("islandProgress"), app.t(
                    "摘要显示状态和进度，展开可查看文件、速度和剩余时间。",
                    "Show status and progress. Expand for file, speed and time remaining.")) {
                app.put("islandProgress", it)
                if (it) requestIfNeeded()
            } else if (state("islandSupported")) SettingRow(app.t("小米超级岛", "HyperOS Island"),
                if (!state("hasFocusPermission")) app.t("需小米开放应用权限，并在系统设置允许焦点通知", "Requires Xiaomi approval and focus notifications in system settings")
                else app.t("需超级岛协议 3 或更高版本", "Requires Island protocol 3 or later"), { openSettings() })
            if (state("colorOs")) {
                ToggleRow(app.t("流体云进度", "Fluid Cloud progress"), app.settings.optBoolean("fluidCloudProgress"),
                    if (state("intentShareAvailable") && state("integrationAvailable"))
                        app.t("转码进度显示在 ColorOS 流体云中。", "Show transcoding progress on ColorOS Fluid Cloud.")
                    else app.t("当前系统或应用未获流体云支持，将回退至可用通知方式。",
                        "Fluid Cloud is unavailable. Progress falls back to a supported notification.")) {
                    app.put("fluidCloudProgress", it)
                    if (it) requestIfNeeded()
                }
                if (state("usingDemoTemplate")) Text(app.t("当前使用调试模板", "Using a debug template"))
                val detail = info["lastErrorMessage"] as? String
                if (!detail.isNullOrBlank()) Text(detail, color = MaterialTheme.colorScheme.error)
            }
            if (state("liveUpdatesSupported")) SettingRow(app.t("实时更新权限", "Live Updates access"),
                label(state("promotedNotificationsAllowed") && state("progressChannelPromotable")), { openSettings(true) })
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                LiquidOutlinedButton(enabled = !busy, onClick = {
                    test {
                        val route = if (state("colorOs")) ColorOsFluidCloud.postTestNotification(context)
                            else HyperOsIsland.postTestNotification(context)
                        when (route) {
                            "no_permission" -> app.t("未获通知权限，请检查系统设置", "Notification access denied. Check system settings.")
                            "unsupported" -> result(false)
                            "island" -> app.t("已发送超级岛通知", "Island notification sent")
                            "notification" -> app.t("已发送普通通知", "Standard notification sent")
                            else -> app.t("已发送测试通知", "Test notification sent") + " · " + route
                        }
                    }
                }) { Text(app.t("发送测试通知", "Send test notification")) }
                if (state("islandAvailable")) {
                    TextButton(enabled = !busy && app.queue.activeCount == 0, onClick = {
                        test {
                            if (HyperOsIsland.previewProgress(context)) app.t(
                                "已发送 20 秒超级岛进度示例，实际显示由系统决定。",
                                "20-second progress sample sent. Display depends on HyperOS.")
                            else result(false)
                        }
                    }) { Text(app.t("测试超级岛进度", "Test Island progress")) }
                }
                if (state("colorOs")) {
                    TextButton(enabled = !busy, onClick = { test {
                        val data = ColorOsFluidCloud.testFluidCloud(context)
                        if (data["accepted"] == true) result(true) + " · " + data["delivery"]
                        else data["message"]?.toString()?.ifBlank { null } ?: result(false)
                    } }) { Text(app.t("测试流体云", "Test Fluid Cloud")) }
                }
                if (state("liveUpdatesSupported")) TextButton(enabled = !busy,
                    onClick = { test { result(LiveUpdateNotifications.postTest(context)) } }) {
                    Text(app.t("测试实时更新", "Test Live Update"))
                }
                if (state("colorOs") || state("liveUpdatesSupported")) TextButton(enabled = !busy, onClick = { test {
                    val cloud = !state("colorOs") || ColorOsFluidCloud.stopFluidCloudTest(context)
                    val live = !state("liveUpdatesSupported") || LiveUpdateNotifications.stopTest(context)
                    if (cloud && live) app.t("测试已停止", "Test stopped") else result(false)
                } }) { Text(app.t("停止测试", "Stop test")) }
            }
        }
        if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
        if (report.isNotBlank()) Text(report, style = MaterialTheme.typography.bodyMedium)
        TextButton(onClick = { report = ""; revision++ }) { Text(app.t("刷新状态", "Refresh status")) }
    }
}
