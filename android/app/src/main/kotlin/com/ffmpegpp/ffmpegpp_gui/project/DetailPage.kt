package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Bitmap
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.automirrored.outlined.PlaylistAdd
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.layerBackdrop
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import org.json.JSONObject
import java.io.File

@Composable
fun DetailPage(app: MobileApp) {
    val item = app.active
    if (item == null) {
        PageHeader(app.t("媒体已移除", "Media removed"), onBack = app::back)
        return
    }
    val dialogs = remember(item.id) { ProjectDialogs() }
    val source = File(item.path)
    val probing = item.id in ProjectImports.probing
    val config = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            app.projectTarget(listOf(item))
            app.library.importConfig(uri)
        }
    }
    fun go(route: String) = app.projectTarget(listOf(item), route)
    fun enqueue() { app.runJob { app.queue.enqueue(listOf(item)) } }
    val options = listOf(
        ProjectAction(app.t("用其他应用打开", "Open in another app"), Icons.AutoMirrored.Outlined.OpenInNew) { app.open(source) },
        ProjectAction(app.t("更改显示名称", "Rename in project"), Icons.Outlined.Edit) { dialogs.rename(app, item) },
        ProjectAction(app.t("重新探测", "Probe again"), Icons.Outlined.Refresh, !probing) { retryProjectProbe(app, item) },
        ProjectAction(app.t("导入配置", "Import configuration"), Icons.Outlined.FileOpen) {
            app.runJob { config.launch(arrayOf("*/*")) }
        },
        ProjectAction(app.t("保存到配置库", "Save to library"), Icons.Outlined.Save, item.projectNodeCount > 0) {
            dialogs.saveGraph(app, item)
        },
        ProjectAction(app.t("清除节点图", "Clear workflow"), Icons.Outlined.LayersClear, item.projectNodeCount > 0) {
            dialogs.confirm = ProjectDialogs.Confirmation(app.t("清除节点图？", "Clear workflow?"),
                app.t("只清除此文件的节点和连接。", "Only this file’s workflow will be cleared.")) {
                app.applyGraph(JSONObject(), listOf(item.id))
            }
        },
        ProjectAction(app.t("从项目移除", "Remove from project"), Icons.Outlined.Delete) {
            dialogs.remove(app, setOf(item.id)) { app.back() }
        }
    )
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageHeader(item.name, app.projectSummary(item), app::back) {
            LiquidIconButton(onClick = { app.share(source) }) { Icon(Icons.Outlined.Share, app.t("分享", "Share")) }
            ProjectMenu(app.t("更多操作", "More actions"), options)
        }
        LazyColumn(Modifier.widthIn(max = 760.dp).fillMaxWidth().weight(1f),
            verticalArrangement = Arrangement.spacedBy(12.dp), contentPadding = PaddingValues(12.dp)) {
            item("preview-" + item.kind) {
                Panel {
                    if (item.kind == "image") ProjectPicture(app, item) else ProjectPlayback(app, item)
                }
            }
            if (probing || item.info.has("probe_error") || !item.info.has("media_type")) item("probe") {
                Panel {
                    if (probing) {
                        Text(app.t("正在读取媒体信息…", "Reading media information…"))
                        AppLinearProgressIndicator(Modifier.fillMaxWidth())
                    } else {
                        Text(app.t("媒体信息不完整", "Incomplete media information"), color = MaterialTheme.colorScheme.error)
                        item.info.projectValue("probe_error")?.let { Text(it, style = MaterialTheme.typography.bodySmall) }
                        LiquidOutlinedButton(onClick = { retryProjectProbe(app, item) }) { Text(app.t("重新探测", "Probe again")) }
                    }
                }
            }
            item("workflow") {
                Panel {
                    val count = item.projectNodeCount
                    Text(if (count == 0) app.t("处理配置", "Processing") else app.t("处理配置 · $count 个节点", "Processing · $count nodes"),
                        style = MaterialTheme.typography.titleMedium)
                    LiquidPrimaryButton(onClick = ::enqueue, modifier = Modifier.fillMaxWidth()) {
                        Icon(Icons.AutoMirrored.Outlined.PlaylistAdd, null)
                        Spacer(Modifier.width(8.dp))
                        Text(app.t("加入处理队列", "Add to queue"))
                    }
                    SettingRow(app.t("编辑节点图", "Edit workflow"), onClick = { go("editor") }) { Icon(Icons.Outlined.AccountTree, null) }
                    SettingRow(app.t("快捷配置", "Quick setup"), onClick = { go("quick") }) { Icon(Icons.Outlined.Bolt, null) }
                    SettingRow(app.t("从配置库应用", "Apply from library"), onClick = { go("library") }) { Icon(Icons.Outlined.FolderOpen, null) }
                    ToggleRow(app.t("合并处理", "Merge operations"), item.mode == "merged",
                        app.t("将兼容的节点合并执行。关闭后按步骤处理。", "Combine compatible nodes. Turn off for sequential processing.")) { enabled ->
                        val index = app.media.indexOfFirst { it.id == item.id }
                        if (index >= 0) app.media[index] = app.media[index].copy(mode = if (enabled) "merged" else "sequential")
                    }
                }
            }
            item("metadata") {
                Panel { MediaMetadata(app, item) }
            }
            val subtitles = item.info.optJSONArray("subtitles")?.objects().orEmpty()
            if (subtitles.isNotEmpty()) item("subtitles") {
                Text(app.t("字幕轨道", "Subtitle tracks"), Modifier.padding(horizontal = 8.dp), style = MaterialTheme.typography.titleMedium)
            }
            items(subtitles) { subtitle ->
                Panel {
                    val number = subtitle.optInt("index") + 1
                    Text(listOfNotNull("#$number", subtitle.projectValue("language"), subtitle.projectValue("codec"),
                        if (subtitle.optBoolean("forced")) app.t("强制", "Forced") else null,
                        if (subtitle.optBoolean("default")) app.t("默认", "Default") else null).joinToString(" · "),
                        style = MaterialTheme.typography.titleSmall)
                    subtitle.projectValue("title")?.let { Text(it) }
                    subtitle.projectValue("stream_index")?.let {
                        Text(app.t("流索引 $it", "Stream index $it"), style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
        }
    }
    dialogs.Show(app)
}

@Composable
private fun MediaMetadata(app: MobileApp, item: MediaItem) {
    val data = item.info
    val labels = buildList<Pair<String, String>> {
        fun field(zh: String, en: String, value: String?) {
            if (!value.isNullOrBlank()) add(app.t(zh, en) to value)
        }
        fun number(key: String, unit: String) = data.projectValue(key)?.takeIf {
            (it.toDoubleOrNull() ?: 0.0) > 0
        }?.let { "$it $unit" }
        field("文件名", "Name", item.name)
        field("类型", "Type", app.projectKind(item.kind))
        field("格式", "Format", data.projectValue("format_long_name") ?: data.projectValue("format"))
        field("大小", "Size", item.projectBytes.takeIf { it > 0 }?.let(::projectSize))
        if (item.kind != "image") {
            field("时长", "Duration", item.projectSeconds.takeIf { it > 0 }?.let(::projectTime))
            field("码率", "Bitrate", number("bit_rate_kbps", "kb/s"))
        }
        field("分辨率", "Resolution", data.projectValue("resolution"))
        field("编码", "Codec", data.projectValue("codec_long_name") ?: data.projectValue("codec"))
        field("编码规格", "Profile", data.projectValue("profile"))
        field("像素格式", "Pixel format", data.projectValue("pix_fmt"))
        if (item.kind == "video") {
            field("帧率", "Frame rate", number("fps", "fps"))
            if (data.has("is_hdr")) field("动态范围", "Dynamic range", if (data.optBoolean("is_hdr")) "HDR" else "SDR")
        }
        field("音频编码", "Audio codec", data.projectValue("audio_codec"))
        field("声道数", "Channels", data.optInt("audio_channels").takeIf { it > 0 }?.toString())
        field("采样率", "Sample rate", number("audio_sample_rate", "Hz"))
        if (data.optBoolean("has_cover")) field("内嵌封面", "Embedded cover", app.t("有", "Yes"))
        field("字幕轨道", "Subtitle tracks", data.optInt("subtitle_count").takeIf { it > 0 }?.toString())
        field("本地副本", "Local copy", item.path)
    }
    Text(app.t("媒体信息", "Media information"), style = MaterialTheme.typography.titleMedium)
    SelectionContainer {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            for ((label, value) in labels) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(label, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(value, Modifier.weight(2f), style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
    }
}

@Composable
private fun ProjectPicture(app: MobileApp, item: MediaItem) {
    var image by remember(item.path) { mutableStateOf<Bitmap?>(null) }
    var loading by remember(item.path) { mutableStateOf(true) }
    var expanded by remember(item.path) { mutableStateOf(false) }
    LaunchedEffect(item.path) {
        image = projectArtwork(app, item, 2560)
        loading = false
    }
    val bitmap = image
    if (loading) {
        Box(Modifier.fillMaxWidth().height(160.dp), contentAlignment = Alignment.Center) { AppCircularProgressIndicator() }
    } else if (bitmap == null) {
        Text(app.t("无法解码此图片。", "This image could not be decoded."))
        LiquidOutlinedButton(onClick = { app.open(File(item.path)) }) { Text(app.t("用其他应用打开", "Open in another app")) }
    } else {
        Image(bitmap.asImageBitmap(), item.name, Modifier.fillMaxWidth().heightIn(min = 120.dp, max = 380.dp)
            .clip(MaterialTheme.shapes.medium).clickable(onClickLabel = app.t("放大图片", "Enlarge image")) { expanded = true },
            contentScale = ContentScale.Fit)
        TextButton(onClick = { expanded = true }) { Text(app.t("查看大图", "View full screen")) }
        if (expanded) Dialog(onDismissRequest = { expanded = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            var zoom by remember { mutableFloatStateOf(1f) }
            var offset by remember { mutableStateOf(Offset.Zero) }
            fun reset() { zoom = 1f; offset = Offset.Zero }
            // The photo lives in a separate window. Sample its zoomed image
            // directly, never the activity or the controls floating above it.
            val capabilities = backdropCapabilities(Build.VERSION.SDK_INT, LocalView.current.isHardwareAccelerated)
            val photo = if (LocalStyle.current == Appearance.Glass && capabilities.blur) rememberWorkspaceSource(capabilities) else null
            Surface(Modifier.fillMaxSize()) {
                Box(Modifier.fillMaxSize()) {
                    Image(bitmap.asImageBitmap(), item.name, Modifier.fillMaxSize()
                        .then(if (photo == null) Modifier else Modifier.layerBackdrop(photo.layer))
                        .pointerInput(Unit) { detectTapGestures(onDoubleTap = { if (zoom > 1f) reset() else zoom = 2f }) }
                        .pointerInput(Unit) {
                            detectTransformGestures { _, pan, scale, _ ->
                                zoom = (zoom * scale).coerceIn(1f, 8f)
                                val dx = size.width * (zoom - 1f) / 2f
                                val dy = size.height * (zoom - 1f) / 2f
                                offset = Offset((offset.x + pan.x).coerceIn(-dx, dx), (offset.y + pan.y).coerceIn(-dy, dy))
                            }
                        }.graphicsLayer { scaleX = zoom; scaleY = zoom; translationX = offset.x; translationY = offset.y },
                        contentScale = ContentScale.Fit)
                    CompositionLocalProvider(LocalGlassBackdrop provides photo) {
                        HeaderCapsule(Modifier.align(Alignment.TopEnd).safeDrawingPadding().padding(8.dp), overMedia = true) {
                            LiquidIconButton(onClick = ::reset, tonal = true) { Icon(Icons.Outlined.ZoomOutMap, app.t("重置缩放", "Reset zoom")) }
                            LiquidIconButton(onClick = { zoom = (zoom * 2).coerceAtMost(8f) }, enabled = zoom < 8f, tonal = true) {
                                Icon(Icons.Outlined.ZoomIn, app.t("放大", "Zoom in"))
                            }
                            LiquidIconButton(onClick = { expanded = false }, tonal = true) { Icon(Icons.Outlined.Close, app.t("关闭", "Close")) }
                        }
                    }
                }
            }
        }
    }
}
