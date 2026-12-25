package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

private data class LocalReport(val modified: Long, val text: String?, val error: Boolean = false)

/** Only the app-owned path may be opened, shared or exported. Never resolve a path from an error. */
private fun loadCrashReport(file: File): LocalReport {
    if (!file.isFile || file.length() == 0L) return LocalReport(0, null)
    val modified = file.lastModified()
    // The writer limits the trace to 256 Ki UTF-16 units. Allow UTF-8 expansion plus the header.
    if (file.length() > 1024 * 1024) return LocalReport(modified, null, error = true)
    return LocalReport(modified, file.readText().takeIf { it.isNotBlank() })
}

@Composable
fun CrashPage(app: MobileApp) {
    val file = remember(app.context) { File(app.context.filesDir, "last_crash.txt") }
    var refresh by remember { mutableIntStateOf(0) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    val result by produceState<LocalReport?>(null, file, refresh) {
        value = null
        value = try { withContext(Dispatchers.IO) { loadCrashReport(file) } }
        catch (cancel: CancellationException) { throw cancel }
        catch (_: Exception) { LocalReport(0, null, error = true) }
    }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("text/plain")) { uri ->
        if (uri == null) app.toast(app.t("已取消导出", "Export cancelled"))
        else app.runJob {
            app.exportFile(file, uri)
            app.toast(app.t("报告已保存", "Report saved"))
        }
    }
    BackHandler(expanded) { expanded = false }
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageHeader(app.t("崩溃报告", "Crash report"), onBack = app::back) {
            LiquidIconButton({ refresh++ }, enabled = result != null) {
                Icon(Icons.Default.Refresh, app.t("重新读取", "Reload report"))
            }
        }
        val report = result
        if (report == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { AppCircularProgressIndicator() }
            return@Column
        }
        val text = report.text
        val chunks = remember(text, expanded) {
            if (text == null || !expanded) emptyList() else diagnosticChunks(text)
        }
        LazyColumn(Modifier.widthIn(max = 720.dp).fillMaxSize(), contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Panel {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(if (text != null || report.error) Icons.Default.ErrorOutline else Icons.Default.Info, null,
                            tint = if (text != null || report.error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
                        Text(when {
                            report.error -> app.t("无法预览报告", "Report preview unavailable")
                            text != null -> app.t("上次运行意外结束", "The previous run ended unexpectedly")
                            else -> app.t("暂无崩溃报告", "No crash report found")
                        }, style = MaterialTheme.typography.titleMedium)
                    }
                    if (report.modified > 0) {
                        val time = Instant.ofEpochMilli(report.modified).atZone(ZoneId.systemDefault())
                        Text(time.format(DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss")) + " · Android " + Build.VERSION.RELEASE,
                            style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Text(when {
                        report.error -> app.t("文件过大或无法读取。可以重试，也可以导出原文件查看。", "The file is too large or unreadable. Retry or export the original file.")
                        text != null -> app.t("可关闭报告继续使用。如果问题再次出现，请附上报告反馈。分享前请检查文件路径和其他个人信息。",
                            "Close this report to continue. If the problem returns, attach it to your feedback. Check paths and personal information before sharing.")
                        else -> app.t("应用发生故障时，保存在本机的错误记录会显示在这里。", "A locally saved error report will appear here after a crash.")
                    }, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    LiquidPrimaryButton(onClick = app::back, modifier = Modifier.fillMaxWidth()) { Text(app.t("关闭报告", "Close report")) }
                    if (text != null || report.error) {
                        if (text != null) SettingRow(app.t("复制报告", "Copy report"), onClick = {
                            copyDiagnosticText(app, text, app.t("报告已复制", "Report copied"))
                        }) { Icon(Icons.Default.ContentCopy, null) }
                        SettingRow(app.t("导出报告", "Export report"), onClick = {
                            app.runJob { save.launch("ffmpegpp-crash-report.txt") }
                        }) { Icon(Icons.Default.Download, null) }
                        SettingRow(app.t("分享报告", "Share report"), onClick = { app.share(file) }) { Icon(Icons.Default.Share, null) }
                        if (text != null) SettingRow(
                            if (expanded) app.t("收起技术详情", "Hide technical details") else app.t("查看技术详情", "View technical details"),
                            onClick = { expanded = !expanded }) {
                            Icon(if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null)
                        }
                    }
                }
            }
            if (expanded || report.error) {
                item {
                    Panel {
                        Text(app.t("本地日志", "Local file"), style = MaterialTheme.typography.titleSmall)
                        SelectionContainer { Text(file.absolutePath, style = MaterialTheme.typography.bodySmall) }
                        SettingRow(app.t("打开本地日志", "Open local file"), onClick = { app.open(file) }) {
                            Icon(Icons.AutoMirrored.Filled.OpenInNew, null)
                        }
                    }
                }
                items(chunks) { part ->
                    Panel {
                        SelectionContainer {
                            Text(part, style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace))
                        }
                    }
                }
            }
            item { SystemMonitorPanel(app) }
        }
    }
}
