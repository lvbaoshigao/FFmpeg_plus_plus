package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import java.io.File
import kotlin.math.roundToLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** Decode a bounded bitmap, using FFmpeg for codecs the device cannot seek or decode. */
private suspend fun seekFrame(app: MobileApp, item: MediaItem, seconds: Double): Bitmap? = withContext(Dispatchers.IO) {
    val time = (seconds * 1_000_000).roundToLong()
    val bitmap = try {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(item.path)
            if (Build.VERSION.SDK_INT >= 27) {
                retriever.getScaledFrameAtTime(time, MediaMetadataRetriever.OPTION_CLOSEST, 1280, 1280)
            } else retriever.getFrameAtTime(time, MediaMetadataRetriever.OPTION_CLOSEST)
        } finally { retriever.release() }
    } catch (_: Exception) { null }
    if (bitmap != null) return@withContext bitmap
    val file = File(app.context.cacheDir, "node-frame-" + uid() + ".jpg")
    try {
        app.backend.request("extract_frame", JSONObject().put("input", item.path).put("time", seconds).put("output", file.path))
        projectArtwork(app, item.copy(path = file.path, kind = "image"), 1280)
    } finally { file.delete() }
}

@Composable
internal fun ParamForm.PreviewFrame(
    item: MediaItem, time: Double? = null,
    content: @Composable (Bitmap) -> Unit = { bitmap ->
        Image(bitmap.asImageBitmap(), item.name,
            Modifier.fillMaxWidth().heightIn(max = 220.dp).clip(MaterialTheme.shapes.medium), contentScale = ContentScale.Fit)
    },
) {
    var attempt by remember(item.path) { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(true) }
    var bitmap by remember(item.path, item.kind) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(item.path, item.kind, time, attempt) {
        busy = true
        if (time != null) delay(160)
        bitmap = try {
            if (time == null || item.kind != "video") projectArtwork(app, item, 1280)
            else seekFrame(app, item, time.coerceAtLeast(0.0))
        } catch (e: CancellationException) { throw e } catch (_: Exception) { null }
        busy = false
    }
    bitmap?.let { content(it) }
    if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
    else if (bitmap == null) {
        if (item.kind == "audio") Note("音频无内嵌封面。", "No embedded cover art.")
        else TextButton(onClick = { attempt++ }) { Text(t("无法显示预览，点此重试", "Preview unavailable. Retry")) }
    }
}

@Composable
internal fun ParamForm.AssetPreview(path: String) {
    val item = remember(path) { MediaItem(path, path, File(path).name, "image") }
    PreviewFrame(item)
}

@Composable
internal fun ParamForm.TimeFields() {
    val item = app.active
    val duration = item?.info?.paramNumber("duration")?.takeIf { it > 0 && it <= Int.MAX_VALUE } ?: 0.0
    val ceiling = if (duration > 0) duration else Int.MAX_VALUE.toDouble()
    val frame = editor == "frame"
    if (frame) {
        Choice("extract_mode", "抽帧方式", "Extract frames", listOf("single", "range", "all"), display = {
            when (it) { "single" -> t("单帧", "Single frame"); "range" -> t("时间区间", "Time range"); else -> t("全片", "Entire video") }
        })
        Choice("output_format", "图片格式", "Image format", listOf("png", "jpg", "bmp"))
    }
    val single = frame && text("extract_mode") == "single"
    val all = frame && text("extract_mode") == "all"
    val startKey = if (frame) "range_start" else "start_time"
    val endKey = if (frame) "range_end" else "end_time"
    val start = number(startKey).coerceIn(0.0, ceiling)
    val end = p.paramNumber(endKey, duration).coerceIn(0.0, ceiling)
    val time = number("time").coerceIn(0.0, ceiling)
    val fps = item?.info?.paramNumber("fps")?.takeIf { it in 0.01..1000.0 } ?: 30.0
    var seeking by remember { mutableStateOf<ClosedFloatingPointRange<Float>?>(null) }
    var previewEnd by remember { mutableStateOf(false) }
    val at = when {
        all -> 0.0
        single -> time
        previewEnd -> (end - 1 / fps).coerceAtLeast(0.0)
        else -> start
    }
    if (item != null && item.kind == "video") PreviewFrame(item, at)
    if (!all) Note("时间可填秒数或 时:分:秒.毫秒。", "Enter seconds or hh:mm:ss.SSS.")
    if (single) {
        NumberField("time", "取帧时间", "Frame time", 0, ceiling, time = true,
            step = if (duration > 0) 0.001 else null)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            LiquidOutlinedButton({ set("time", (time - 1 / fps).coerceAtLeast(0.0)) }, enabled = time > 0) {
                Text(t("上一帧", "Previous frame"))
            }
            LiquidOutlinedButton({ set("time", (time + 1 / fps).coerceAtMost(ceiling)) }, enabled = time < ceiling) {
                Text(t("下一帧", "Next frame"))
            }
        }
    } else if (!all) {
        if (duration > 0) {
            val title = t("选择时间区间", "Select time range")
            val window = seeking ?: start.toFloat()..end.coerceAtLeast(start).toFloat()
            Text(paramTimestamp(window.start.toDouble()) + " — " + paramTimestamp(window.endInclusive.toDouble()),
                style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
            RangeSlider(value = window, onValueChange = { seeking = it },
                valueRange = 0f..duration.toFloat(), modifier = Modifier.semantics { contentDescription = title },
                onValueChangeFinished = {
                    seeking?.let { range ->
                        val left = range.start.toDouble().coerceIn(0.0, duration)
                        val right = range.endInclusive.toDouble().coerceIn(0.0, duration)
                        if (left < right) emit(p.paramCopy().put(startKey, left).put(endKey, right))
                        previewEnd = left == start
                    }
                    seeking = null
                })
        }
        NumberField(startKey, "起点", "Start", 0, ceiling, time = true) { previewEnd = false; set(startKey, it) }
        NumberField(endKey, "终点", "End", 0, ceiling, time = true) { previewEnd = true; set(endKey, it) }
        if (end <= start) Note("终点须晚于起点。", "End must be after start.", true)
        else {
            val total = paramTimestamp(end - start)
            Note("选中时长 $total", "Selected duration $total")
            if (item?.kind == "video") ToggleRow(t("预览终点", "Preview end"), previewEnd) { previewEnd = it }
        }
    }
    if (frame && !single) {
        NumberField("fps_rate", "每秒抽帧数", "Frames per second", 0.000001)
        val span = if (all) duration else end - start
        if (span > 0 && number("fps_rate") > 0) {
            val count = kotlin.math.ceil(span * number("fps_rate")).toLong()
            Note("预计生成 $count 张图片。", "About $count images will be created.")
        }
    }
}
