package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlin.math.abs
import kotlin.math.roundToInt
import org.json.JSONArray

@Composable
internal fun ParamForm.CropFields() {
    val video = editor == "videoCrop"
    val item = app.active
    val width = item?.info?.optInt("width") ?: 0
    val height = item?.info?.optInt("height") ?: 0
    val fps = item?.info?.paramNumber("fps")?.takeIf { it > 0 } ?: 30.0
    val time = number("frame_number") / fps
    val active = ParamRect.read(p)
    val remove = video && text("crop_mode") == "remove"
    if (video) {
        Choice("crop_mode", "裁剪模式", "Crop mode", listOf("keep", "remove"), display = {
            if (it == "keep") t("保留选区", "Keep selection") else t("移除边缘", "Trim edges")
        }, choose = { mode ->
            val next = p.paramCopy().put("crop_mode", mode)
            val boxes = cropRegions(p)
            emit(if (boxes.isEmpty()) next else saveCrop(next, width, height, boxes, true) ?: next.put("regions", JSONArray()))
        })
        NumberField("frame_number", "预览帧编号（从 0 开始）", "Preview frame (from 0)", 0, integer = true)
    }
    if (item != null && (item.kind == "video" || item.kind == "image") && width > 0 && height > 0) {
        PreviewFrame(item, if (video) time else 0.0) { bitmap ->
            var open by remember { mutableStateOf(false) }
            val rect = active.bounded(width, height)
            Box(Modifier.fillMaxWidth().heightIn(max = 240.dp), contentAlignment = Alignment.Center) {
                CropCanvas(bitmap, width, height, listOf(rect), false)
            }
            LiquidOutlinedButton(onClick = { open = true }, modifier = Modifier.fillMaxWidth()) {
                Text(t("框选区域", "Select area") + " · $width × $height")
            }
            if (open) CropDialog(bitmap, width, height, video, remove) { open = false }
        }
    } else Note("无法获取源画面尺寸，请直接填写像素坐标。", "Source size unavailable. Enter pixel coordinates directly.")
    if (remove) Note("移除触及边缘的区域，最终输出为矩形。", "Selections trim touching edges. The result is rectangular.")
    if (video && cropRegions(p).isNotEmpty()) Note("手动修改坐标将替换当前选区。", "Manual coordinates replace the selected regions.")
    fun update(key: String, n: Number) {
        val next = p.paramCopy().put(key, n.toInt())
        if (video) next.put("regions", JSONArray()).put("crop_mode", "keep")
        emit(next)
    }
    val maxW = width.takeIf { it > 0 } ?: Int.MAX_VALUE
    val maxH = height.takeIf { it > 0 } ?: Int.MAX_VALUE
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        NumberField("crop_x", "左侧 X", "Left X", 0, maxW - 1, true, modifier = Modifier.weight(1f)) { update("crop_x", it) }
        NumberField("crop_y", "顶部 Y", "Top Y", 0, maxH - 1, true, modifier = Modifier.weight(1f)) { update("crop_y", it) }
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        NumberField("crop_w", "宽度 (px)", "Width (px)", 1, maxW, true, modifier = Modifier.weight(1f)) { update("crop_w", it) }
        NumberField("crop_h", "高度 (px)", "Height (px)", 1, maxH, true, modifier = Modifier.weight(1f)) { update("crop_h", it) }
    }
    if (active.w.toLong() + active.x > maxW || active.h.toLong() + active.y > maxH) {
        Note("区域超出画面，请缩小宽度或高度。", "Area exceeds the frame. Reduce the width or height.", true)
    }
    if (width > 0 && height > 0) {
        TextButton(onClick = { saveCrop(p, width, height, emptyList(), video)?.let(emit) }) {
            Text(t("使用完整画面", "Use full frame"))
        }
    }
}

@Composable
internal fun ParamForm.CropDialog(bitmap: Bitmap, width: Int, height: Int, video: Boolean, remove: Boolean, close: () -> Unit) {
    var regions by remember {
        val saved = cropRegions(p)
        val current = ParamRect.read(p).bounded(width, height)
        mutableStateOf(when {
            video && saved.isNotEmpty() -> saved.map { it.bounded(width, height) }
            remove || current == ParamRect(0, 0, width, height) -> emptyList()
            else -> listOf(current)
        })
    }
    var move by remember { mutableStateOf(false) }
    val result = cropResult(width, height, regions, remove)
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        AppSurface(Modifier.safeDrawingPadding().dialogGutters().widthIn(max = 720.dp).fillMaxWidth(),
            shape = MaterialTheme.shapes.large, dialog = true) {
            // Keep Apply and Cancel visible while the preview and selection options scroll.
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Section("在画面上拖动框选", "Drag to select an area")
                    Box(Modifier.fillMaxWidth().heightIn(max = 390.dp), contentAlignment = Alignment.Center) {
                        CropCanvas(bitmap, width, height, regions, remove, move, video) { regions = it }
                    }
                    if (result == null) Note("请选择边缘，并保留有效画面。", "Select an edge and leave a visible area.", true)
                    else Text("(" + result.x + ", " + result.y + ")   " + result.w + " × " + result.h + " px")
                    if (video && !remove) Note("多个选区将合并为包围它们的矩形。", "The output spans all selected areas.")
                    if (regions.isNotEmpty()) {
                        ToggleRow(t("移动选区", "Move an area"), move) { move = it }
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            LiquidOutlinedButton({ regions = regions.dropLast(1); move = false }) { Text(t("撤销选区", "Undo area")) }
                            LiquidOutlinedButton({ regions = emptyList(); move = false }) { Text(t("清空", "Clear all")) }
                        }
                    }
                }
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                    TextButton(close) { Text(t("取消", "Cancel")) }
                    LiquidPrimaryButton({ saveCrop(p, width, height, regions, video)?.let(emit); close() }, enabled = result != null) {
                        Text(t("应用", "Apply"))
                    }
                }
            }
        }
    }
}

@Composable
private fun ParamForm.CropCanvas(
    bitmap: Bitmap, width: Int, height: Int, regions: List<ParamRect>, remove: Boolean,
    move: Boolean = false, multiple: Boolean = false, onEdit: ((List<ParamRect>) -> Unit)? = null,
) {
    val accent = if (remove) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary
    var drawing by remember { mutableStateOf<ParamRect?>(null) }
    var moving by remember { mutableIntStateOf(-1) }
    val drag = if (onEdit == null) Modifier else Modifier.pointerInput(width, height, regions, move) {
        var start = Offset.Zero
        fun source(x: Float, y: Float) = Offset((x / size.width * width).coerceIn(0f, width.toFloat()),
            (y / size.height * height).coerceIn(0f, height.toFloat()))
        detectDragGestures(onDragStart = { origin ->
            start = source(origin.x, origin.y)
            moving = if (move) regions.indexOfLast { start.x >= it.x && start.x <= it.right &&
                start.y >= it.y && start.y <= it.bottom } else -1
        }, onDragCancel = { drawing = null; moving = -1 }, onDragEnd = {
            drawing?.let { r ->
                onEdit(when {
                    moving >= 0 -> regions.toMutableList().also { it[moving] = r }
                    multiple -> regions + r
                    else -> listOf(r)
                })
            }
            drawing = null
            moving = -1
        }) { change, _ ->
            change.consume()
            val point = source(change.position.x, change.position.y)
            val dx = (point.x - start.x).roundToInt()
            val dy = (point.y - start.y).roundToInt()
            if (moving >= 0) {
                val r = regions[moving]
                drawing = r.copy(x = (r.x + dx).coerceIn(0, width - r.w), y = (r.y + dy).coerceIn(0, height - r.h))
            } else if (!move && dx != 0 && dy != 0) {
                drawing = ParamRect(minOf(start.x, point.x).roundToInt(), minOf(start.y, point.y).roundToInt(),
                    abs(dx), abs(dy)).bounded(width, height)
            }
        }
    }
    Box(Modifier.aspectRatio(width.toFloat() / height).then(drag)) {
        Image(bitmap.asImageBitmap(), t("裁剪预览", "Crop preview"), Modifier.fillMaxSize(), contentScale = ContentScale.FillBounds)
        Canvas(Modifier.matchParentSize()) {
            val sx = size.width / width
            val sy = size.height / height
            fun render(r: ParamRect) {
                val origin = Offset(r.x * sx, r.y * sy)
                val extent = Size(r.w * sx, r.h * sy)
                drawRect(accent.copy(alpha = 0.23f), origin, extent)
                drawRect(Color.Black, origin, extent, style = Stroke(3.dp.toPx()))
                drawRect(Color.White, origin, extent, style = Stroke(1.5.dp.toPx()))
            }
            if (multiple || drawing == null) regions.forEachIndexed { i, rect ->
                if (i != moving || drawing == null) render(rect)
            }
            drawing?.let { render(it) }
        }
    }
}
