package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp

@Composable
internal fun McpPage(app: MobileApp) {
    val prefs = app.settings
    val service = app.mcp
    val enabled = prefs.optBoolean("mcpEnabled")
    var port by rememberSaveable { mutableStateOf(prefs.optInt("mcpPort", 3000).toString()) }
    var host by rememberSaveable { mutableStateOf(prefs.optString("mcpHost", "127.0.0.1")) }
    val valid = port.toIntOrNull() in 1024..65535 && host.isNotBlank()
    fun apply(start: Boolean) {
        if (start) {
            app.put("mcpPort", port.toInt())
            app.put("mcpHost", host.trim())
        }
        app.put("mcpEnabled", start)
        service.restart()
    }
    Column(Modifier.fillMaxSize()) {
        PageHeader(app.t("MCP 服务", "MCP server"), onBack = app::back)
        Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Panel {
                ToggleRow(app.t("启用 MCP", "Enable MCP"), enabled,
                    app.t("允许客户端访问项目、节点和队列。服务随应用进程退出。", "Expose projects, nodes and tasks while the app is running.")) {
                    if (!it || valid) apply(it) else app.toast(app.t("请检查地址和端口", "Check host and port"))
                }
                SelectionContainer {
                    Text(service.error.ifEmpty { service.endpoint.ifEmpty { app.t("未运行", "Stopped") } },
                        color = if (service.error.isNotBlank()) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary)
                }
                AppTextField(host, { host = it }, Modifier.fillMaxWidth(), singleLine = true,
                    label = { Text(app.t("绑定地址", "Bind address")) })
                AppTextField(port, { port = it.filter(Char::isDigit).take(5) }, Modifier.fillMaxWidth(),
                    singleLine = true, isError = port.toIntOrNull() !in 1024..65535,
                    label = { Text(app.t("端口（1024 到 65535）", "Port (1024–65535)")) },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                Text(app.t("默认仅本机可访问。其他地址仅限可信网络，客户端须使用本次启动的访问令牌。",
                    "Local by default. Use other addresses only on trusted networks. A new access token is required after each restart."),
                    style = MaterialTheme.typography.bodySmall)
                LiquidPrimaryButton(onClick = { apply(enabled) }, enabled = valid) { Text(app.t("应用设置", "Apply")) }
                if (service.token.isNotBlank()) {
                    Text(app.t("访问令牌（长按复制）", "Access token (hold to copy)"))
                    SelectionContainer { Text(service.token) }
                }
            }
            Panel {
                ToggleRow(app.t("允许写操作", "Allow changes"), prefs.optBoolean("mcpAllowWrite"),
                    app.t("可修改当前画布和取消任务", "Edit the current workflow and cancel tasks")) { app.put("mcpAllowWrite", it) }
                ToggleRow(app.t("允许文件访问", "Allow file access"), prefs.optBoolean("mcpAllowFsAccess", true),
                    app.t("可查看当前项目文件信息、探测媒体、读取日志和资源", "Inspect project files, probe media and read logs and resources")) {
                    app.put("mcpAllowFsAccess", it)
                }
            }
        }
    }
}
