package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Typeface
import android.text.TextPaint
import android.text.TextUtils
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.floor

// Draw in screen space so strokes stay sharp at any zoom. Grid coordinates
// remain tied to the graph origin, including after panning across zero.
private fun DrawScope.editorGrid(style: String, ink: Color, origin: Offset, zoom: Float) {
    if (style == "none") return
    val stride = when { zoom < .15f -> 8; zoom < .3f -> 4; zoom < .6f -> 2; else -> 1 }
    val step = GridStep * zoom * density * stride
    val lines = style == "lines"
    val regular = ink.copy(alpha = if (lines) .12f else .26f)
    val major = ink.copy(alpha = if (lines) .20f else .41f)
    val thickness = max(1f, .6f * density)
    val startX = floor(-origin.x / step).toInt()
    val startY = floor(-origin.y / step).toInt()
    val left = origin.x % step
    val top = origin.y % step
    val x0 = if (left > 0f) left - step else left
    val y0 = if (top > 0f) top - step else top
    val rows = 0..((size.height - y0) / step).toInt()
    if (lines) for (j in rows) {
        val y = y0 + step * j
        drawLine(if ((startY + j) % 5 == 0) major else regular, Offset(0f, y), Offset(size.width, y), thickness)
    }
    for (i in 0..((size.width - x0) / step).toInt()) {
        val x = x0 + step * i
        val strong = (startX + i) % 5 == 0
        if (lines) drawLine(if (strong) major else regular, Offset(x, 0f), Offset(x, size.height), thickness)
        else for (j in rows) {
            val highlight = strong && (startY + j) % 5 == 0
            drawCircle(if (highlight) major else regular, (if (highlight) 1.35f else 1f) * density,
                Offset(x, y0 + step * j))
        }
    }
}

private fun JSONObject.portPoint(port: EditorPort): Offset {
    val x = if (port.input) editorX else editorX + CardWidth
    val y = when {
        editorGate.isNotEmpty() -> CardHeight / 2
        port.control -> 80f
        else -> 28f
    }
    return Offset(x, editorY + y)
}

private class Wire(val id: String, val start: Offset, val end: Offset, val control: Boolean) {
    private val arm = Offset(max(40f, abs(end.x - start.x) * .48f), 0f)
    private val a = start + arm
    private val b = end - arm
    fun path() = Path().apply {
        moveTo(start.x, start.y)
        cubicTo(a.x, a.y, b.x, b.y, end.x, end.y)
    }
    fun hit(p: Offset, tolerance: Float): Boolean {
        var prev = start
        for (i in 1..28) {
            val t = i / 28f
            val u = 1 - t
            val sample = start * (u*u*u) + a * (3*u*u*t) + b * (3*u*t*t) + end * (t*t*t)
            val d = sample - prev
            val dot = (p - prev).let { it.x * d.x + it.y * d.y }
            val projected = prev + d * (dot / d.getDistanceSquared().coerceAtLeast(.001f)).coerceIn(0f, 1f)
            if ((p - projected).getDistance() <= tolerance) return true
            prev = sample
        }
        return false
    }
}

/** Gate symbols use the same world transform as node outlines and port hit targets. */
private fun DrawScope.gateSymbol(gate: String, iec: Boolean, center: Offset, ink: Color, paint: TextPaint) {
    val inverse = gate == "not" || gate == "nand" || gate == "nor" || gate == "xnor"
    val stroke = Stroke(2.4f)
    val x = center.x - 22f
    val y = center.y
    val right = center.x + 17f
    val mark = when (gate) {
        "and", "nand" -> "&"
        "or", "nor" -> "≥1"
        "xor", "xnor" -> "=1"
        "not" -> "1"
        else -> return
    }
    if (iec) {
        drawRect(ink, Offset(x, y - 16f), Size(right - x, 32f), style = stroke)
        paint.textSize = 16f
        paint.color = ink.toArgb()
        drawContext.canvas.nativeCanvas.drawText(mark, (x + right - paint.measureText(mark)) / 2f, y + 6f, paint)
    } else {
        val outline = Path().apply {
            moveTo(x, y - 16f)
            when (gate) {
                "not" -> { lineTo(right, y); lineTo(x, y + 16f) }
                "and", "nand" -> {
                    lineTo(right - 16f, y - 16f)
                    cubicTo(right + 5f, y - 16f, right + 5f, y + 16f, right - 16f, y + 16f)
                    lineTo(x, y + 16f)
                }
                else -> {
                    cubicTo(x + 20f, y - 16f, right - 6f, y - 10f, right, y)
                    cubicTo(right - 6f, y + 10f, x + 20f, y + 16f, x, y + 16f)
                    cubicTo(x + 10f, y + 5f, x + 10f, y - 5f, x, y - 16f)
                }
            }
            close()
            if (gate == "xor" || gate == "xnor") {
                moveTo(x - 6f, y + 16f)
                cubicTo(x + 4f, y + 5f, x + 4f, y - 5f, x - 6f, y - 16f)
            }
        }
        drawPath(outline, ink, style = stroke)
    }
    if (inverse) drawCircle(ink, 4f, Offset(right + 4f, y), style = stroke)
}

private class EditorScene(val session: EditorSession) {
    val graph = session.graph
    val hidden = graph.hiddenIds(session.hideLogic)
    val nodes = graph.nodes.filterNot { it.editorId in hidden }
    val byId = nodes.associateBy { it.editorId }
    val ports = nodes.associate { node -> node.editorId to EditorPort.entries.filter {
        !(it.control && session.hideLogic) && session.ports.canUse(node, it)
    } }
    val edgesById = graph.edges.associateBy { it.editorId }
    val wires = graph.edges.mapNotNull { edge ->
        val control = edge.editorKind == "control"
        if (control && session.hideLogic) return@mapNotNull null
        val from = byId[edge.editorFrom] ?: return@mapNotNull null
        val to = byId[edge.editorTo] ?: return@mapNotNull null
        Wire(edge.editorId, from.portPoint(if (control) EditorPort.Status else EditorPort.Out),
            to.portPoint(if (control) EditorPort.Enable else EditorPort.In), control)
    }
    fun portAt(point: Offset): WireEnd? {
        val area = (24f / session.view.zoom).coerceIn(16f, 38f)
        nodes.asReversed().forEach { node ->
            val port = ports[node.editorId]?.minByOrNull { (node.portPoint(it) - point).getDistanceSquared() }
            if (port != null && (node.portPoint(port) - point).getDistance() <= area) return WireEnd(node.editorId, port)
        }
        return null
    }
    fun blockAt(point: Offset) = graph.blocks.lastOrNull {
        val frame = it.editorFrame(true)
        frame.contains(point) && point.y - frame.top <= BlockBar
    }
    fun nodeAt(point: Offset) = nodes.lastOrNull { it.editorFrame().contains(point) }
}

private data class CanvasDrag(
    val ids: Set<String> = emptySet(), val delta: Offset = Offset.Zero, val box: Rect? = null,
    val end: WireEnd? = null, val pointer: Offset = Offset.Zero,
)

private fun EditorSession.tap(scene: EditorScene, point: Offset, long: Boolean) {
    val port = if (selecting) null else scene.portAt(point)
    val target = scene.nodeAt(point)
    val group = scene.blockAt(point)
    val wire = scene.wires.lastOrNull { it.hit(point, 13f / view.zoom) }
    val start = pending
    when {
        port != null && probe -> app.toast(portTitle(port.port) + " · " + graph.probeValue(port, ports))
        port != null && !selecting -> portTap(port)
        target != null && start != null -> portTap(WireEnd(target.editorId, EditorPort.entries.first {
            it.input != start.port.input && it.control == start.port.control
        }))
        target != null -> {
            val again = node?.editorId == target.editorId
            select(target.editorId)
            if (long && !selecting) selecting = true
            else if (!selecting && (again || probe)) panel = EditorPanel.Properties
        }
        group != null -> {
            val again = group.editorId == blockId
            pickBlock(group.editorId)
            if (point.x >= group.editorFrame(true).right - 48f) {
                edit { block(group.editorId)?.let { it.put("params", it.editorParams.put("collapsed", !it.editorCollapsed)) } }
            } else if (again || long) panel = EditorPanel.Properties
        }
        wire != null -> {
            val again = wire.id == edgeId
            pickEdge(wire.id)
            if (again || long) panel = EditorPanel.Properties
        }
        long -> { cancelMode(); tools(point) }
        else -> clear()
    }
}

private fun Modifier.canvasGestures(scene: EditorScene, update: (CanvasDrag) -> Unit): Modifier = pointerInput(scene) {
    val session = scene.session
    val view = session.view
    awaitEachGesture {
        val down = awaitFirstDown()
        val origin = down.position / density
        val point = view.world(origin)
        val port = if (session.selecting || session.probe) null else scene.portAt(point)
        val target = scene.nodeAt(point)
        val group = if (target == null) scene.blockAt(point) else null
        var dragged = false
        var transformed = false
        var preview = CanvasDrag()
        var position = origin
        var pressedTime = 0L
        val draggedIds = when {
            target != null && target.editorId in session.selected -> session.selected
            target != null -> setOf(target.editorId)
            group != null -> group.childIds.toSet()
            else -> emptySet()
        }
        val anchor = (target ?: draggedIds.firstOrNull()?.let(session.graph::node))?.editorFrame()?.topLeft
        val snap = session.app.settings.optBoolean("nodeSnap", true)
        try {
            while (true) {
                val event = awaitPointerEvent()
                val pressed = event.changes.count { it.pressed }
                val change = event.changes.firstOrNull { it.id == down.id } ?: event.changes.first()
                pressedTime = change.uptimeMillis - down.uptimeMillis
                if (pressed == 0) {
                    // A touch-up may include movement since the last sampled move.
                    if (preview.ids.isNotEmpty()) {
                        if (change.isConsumed) return@awaitEachGesture
                        val raw = (change.position / density - origin) / view.zoom
                        preview = preview.copy(delta = editorDragDelta(anchor, raw, snap))
                    }
                    break
                }
                if (pressed >= 2) {
                    transformed = true
                    update(CanvasDrag())
                    val centroid = event.calculateCentroid(useCurrent = false)
                    if (centroid.x.isFinite() && centroid.y.isFinite())
                        view.transform(centroid / density, event.calculateZoom(), event.calculatePan() / density)
                } else if (!transformed) {
                    val current = change.position / density
                    if (!dragged && (current - origin).getDistance() * density < viewConfiguration.touchSlop) continue
                    val raw = (current - origin) / view.zoom
                    if (!dragged && port == null && !session.selecting && !session.probe) {
                        if (target != null && target.editorId !in session.selected) session.select(target.editorId)
                        if (group != null) session.pickBlock(group.editorId)
                    }
                    dragged = true
                    preview = when {
                        port != null -> CanvasDrag(end = port, pointer = view.world(current))
                        session.probe -> { view.moveBy(current - position); CanvasDrag() }
                        session.selecting && (target == null || target.editorId !in session.selected) -> {
                            val end = view.world(current)
                            CanvasDrag(box = Rect(min(point.x, end.x), min(point.y, end.y), max(point.x, end.x), max(point.y, end.y)))
                        }
                        draggedIds.isNotEmpty() -> CanvasDrag(draggedIds, editorDragDelta(anchor, raw, snap))
                        else -> { view.moveBy(current - position); CanvasDrag() }
                    }
                    position = current
                    update(preview)
                }
                event.changes.forEach { it.consume() }
            }
            val box = preview.box
            when {
                transformed -> Unit
                !dragged -> session.tap(scene, point, pressedTime >= viewConfiguration.longPressTimeoutMillis)
                port != null -> {
                    val end = scene.portAt(preview.pointer)
                    val over = scene.nodeAt(preview.pointer)
                    session.clear()
                    session.pending = port
                    if (end != null) session.portTap(end)
                    else if (over != null) session.tap(scene, preview.pointer, false)
                }
                box != null -> {
                    session.clear()
                    session.selected = scene.nodes.filter { box.overlaps(it.editorFrame()) }.map { it.editorId }.toSet()
                }
                else -> session.finishDrag(preview.ids, preview.delta)
            }
        } finally { update(CanvasDrag()) }
    }
}

@Composable
internal fun EditorCanvas(s: EditorSession, modifier: Modifier, closePane: (() -> Unit)? = null) {
    val colors = MaterialTheme.colorScheme
    val density = LocalDensity.current
    val view = s.view
    val scene = remember(s, s.graph, s.hideLogic) { EditorScene(s) }
    var drag by remember(scene) { mutableStateOf(CanvasDrag()) }
    val paint = remember { TextPaint(android.graphics.Paint.ANTI_ALIAS_FLAG) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(s, s.panel) { if (s.panel == null) focus.requestFocus() }
    val iec = s.app.settings.optString("gateStd") == "iec"
    val bg = when (s.app.settings.optString("canvasBg")) {
        "black" -> Color.Black
        "white" -> Color.White
        "gray" -> Color(0xFF2B2B2B)
        else -> Color.Transparent
    }
    val gridStyle = s.app.settings.nodeGridStyle()
    val gridInk = when {
        bg == Color.Transparent -> colors.onSurfaceVariant
        bg.luminance() < .5f -> Color.White
        else -> Color.Black
    }
    val description = if (closePane == null) s.t("节点画布，点击查看图列表", "Node canvas. Open graph list")
        else s.t("节点画布，点击关闭面板", "Node canvas. Tap to close the panel")
    // Keep the camera usable beside a form, but never change its target mid-edit.
    val gestures = if (closePane == null) Modifier.canvasGestures(scene) { drag = it }
    else Modifier.pointerInput(view) {
        detectTransformGestures { focus, pan, zoom, _ -> view.transform(focus / density.density, zoom, pan / density.density) }
    }.pointerInput(s.panel) { detectTapGestures { closePane() } }
    Box(modifier.clipToBounds().background(bg)) {
        Canvas(Modifier.fillMaxSize().onSizeChanged { px ->
            view.resize(Size(px.width / density.density, px.height / density.density), s.graph, s.hideLogic)
        }.semantics {
            contentDescription = description
            if (closePane == null) onClick { s.panel = EditorPanel.Preview; true }
            else onClick(s.t("关闭面板", "Close panel")) { closePane(); true }
        }.focusRequester(focus).focusable().then(gestures)) {
            val zoom = view.zoom
            val scale = zoom * this.density
            val origin = view.pan * this.density
            editorGrid(gridStyle, gridInk, origin, zoom)
            val active = drag
            fun shift(id: String) = if (id in active.ids) active.delta else Offset.Zero
            val visible = Rect(view.world(Offset.Zero), view.world(Offset(view.size.width, view.size.height))).inflate(40f)
            fun DrawScope.label(text: String, at: Offset, width: Float, size: Float, color: Color, bold: Boolean = false) {
                paint.color = color.toArgb()
                paint.textSize = size * density.fontScale.coerceIn(.9f, 1.4f)
                paint.typeface = if (bold) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
                val line = TextUtils.ellipsize(text, paint, width, TextUtils.TruncateAt.END).toString()
                drawContext.canvas.nativeCanvas.drawText(line, at.x, at.y, paint)
            }
            withTransform({ translate(origin.x, origin.y); scale(scale, scale, Offset.Zero) }) {
                scene.graph.blocks.forEach { block ->
                    val frame = block.editorFrame(true).translate(if (active.ids.containsAll(block.childIds)) active.delta else Offset.Zero)
                    if (!frame.overlaps(visible)) return@forEach
                    val highlight = if (s.blockId == block.editorId) colors.primary else colors.tertiary
                    drawRoundRect(highlight.copy(alpha = .08f), frame.topLeft, frame.size, CornerRadius(16f))
                    drawRoundRect(highlight, frame.topLeft, frame.size, CornerRadius(16f), style = Stroke(2f / zoom))
                    drawRoundRect(colors.tertiaryContainer, frame.topLeft, Size(frame.width, BlockBar), CornerRadius(16f))
                    label(s.blockName(block), frame.topLeft + Offset(16f, 30f), frame.width - 68f, 15f, colors.onTertiaryContainer, true)
                    label(if (block.editorCollapsed) "+" else "−", Offset(frame.right - 32, frame.top + 32), 28f, 20f, colors.onTertiaryContainer)
                }
                scene.wires.forEach { wire ->
                    val edge = scene.edgesById[wire.id] ?: return@forEach
                    val moved = if (active.ids.isEmpty()) wire else Wire(wire.id, wire.start + shift(edge.editorFrom), wire.end + shift(edge.editorTo), wire.control)
                    val ink = if (wire.control) colors.tertiary else colors.primary
                    val path = moved.path()
                    if (wire.id == s.edgeId) drawPath(path, colors.primaryContainer, style = Stroke(12f / zoom))
                    drawPath(path, ink, style = Stroke((if (wire.id == s.edgeId) 4f else 2.5f) / zoom,
                        pathEffect = if (wire.control) PathEffect.dashPathEffect(floatArrayOf(10f, 6f)) else null))
                    val tip = moved.end - Offset(11f, 0f)
                    drawLine(ink, tip, tip - Offset(10f, 6f), 3f)
                    drawLine(ink, tip, tip - Offset(10f, -6f), 3f)
                }
                scene.nodes.forEach { n ->
                    val delta = shift(n.editorId)
                    val rect = n.editorFrame().translate(delta)
                    if (!rect.overlaps(visible)) return@forEach
                    val selected = n.editorId in s.selected
                    val custom = (n.editorParams.opt("node_color") as? Number)?.toInt()
                        ?: n.editorPlugin?.optJSONObject("snapshot")?.optString("default_color")?.removePrefix("#")?.toIntOrNull(16)
                    val accent = when {
                        custom != null -> Color(custom).copy(alpha = 1f)
                        n.editorGate.isNotEmpty() -> colors.tertiary
                        n.editorType == "output" -> colors.secondary
                        else -> colors.primary
                    }
                    val fill = if (selected) colors.primaryContainer else colors.surfaceContainerHigh
                    val ink = if (selected) colors.onPrimaryContainer else colors.onSurface
                    drawRoundRect(fill, rect.topLeft, rect.size, CornerRadius(18f))
                    drawRoundRect(if (selected) colors.primary else colors.outline, rect.topLeft, rect.size, CornerRadius(18f),
                        style = Stroke((if (selected) 3f else 1f) / zoom))
                    drawRoundRect(accent, rect.topLeft + Offset(22f, 14f), Size(32f, 5f), CornerRadius(3f))
                    val title = s.title(n)
                    val tail = when {
                        n.editorGate.isNotEmpty() -> n.editorGate
                        n.editorType == "start" -> s.item.name
                        n.editorType == "output" -> n.editorParams.optString("output_format").ifBlank { s.t("输出文件", "Output file") }
                        else -> s.ports.output(n) ?: n.editorType
                    }
                    val hasSymbol = (editorGateInputs[n.editorGate] ?: 0) > 0
                    val textWidth = CardWidth - if (hasSymbol) 106f else 44f
                    label(title, rect.topLeft + Offset(22f, 54f), textWidth, 17f, ink, true)
                    label(tail, rect.topLeft + Offset(22f, 85f), textWidth, 13f, ink)
                    if (hasSymbol) gateSymbol(n.editorGate, iec, rect.topLeft + Offset(150f, 54f), ink, paint)
                    scene.ports[n.editorId]?.forEach { port ->
                        val pos = n.portPoint(port) + delta
                        val color = if (port.control) colors.tertiary else colors.primary
                        val end = WireEnd(n.editorId, port)
                        if (s.pending == end || active.end == end) drawCircle(color.copy(alpha = .32f), 23f, pos)
                        drawCircle(fill, 12f, pos)
                        if (!port.control) drawCircle(color, 9f, pos)
                        else drawRoundRect(color, pos - Offset(8f, 8f), Size(16f, 16f), CornerRadius(3f))
                        if (port.input) drawCircle(fill, 4f, pos)
                    }
                }
                active.end?.let { end ->
                    val originPoint = scene.byId[end.id]?.portPoint(end.port) ?: return@let
                    val wire = if (end.port.input) Wire("", active.pointer, originPoint, end.port.control)
                        else Wire("", originPoint, active.pointer, end.port.control)
                    drawPath(wire.path(), if (end.port.control) colors.tertiary else colors.primary, style = Stroke(3f / zoom))
                }
                active.box?.let { rect ->
                    drawRect(colors.primary.copy(alpha = .16f), rect.topLeft, rect.size)
                    drawRect(colors.primary, rect.topLeft, rect.size, style = Stroke(2f / zoom))
                }
            }
        }
        if (s.app.settings.optBoolean("nodeMiniMap", true) && scene.nodes.isNotEmpty() && view.size.height > 240f)
            MiniMap(scene, Modifier.align(Alignment.BottomEnd).padding(12.dp))
    }
}

@Composable
private fun MiniMap(scene: EditorScene, modifier: Modifier) {
    val s = scene.session
    val colors = MaterialTheme.colorScheme
    val frames = remember(scene) { scene.nodes.associate { it.editorId to it.editorFrame() } }
    val bounds = remember(scene) {
        Rect(frames.values.minOf { it.left }, frames.values.minOf { it.top }, frames.values.maxOf { it.right }, frames.values.maxOf { it.bottom }).inflate(60f)
    }
    val view = s.view
    Canvas(modifier.size(112.dp, 72.dp).clip(MaterialTheme.shapes.medium).background(colors.surfaceContainerHighest)
        .pointerInput(scene) {
            detectTapGestures { pos ->
                val zoom = min(size.width / bounds.width, size.height / bounds.height)
                view.lookAt(bounds.center + (pos - Offset(size.width / 2f, size.height / 2f)) / zoom)
            }
        }) {
        val zoom = min(size.width / bounds.width, size.height / bounds.height)
        fun project(point: Offset) = (point - bounds.center) * zoom + center
        frames.forEach { (id, rect) ->
            drawRect(if (id in s.selected) colors.primary else colors.outline, project(rect.topLeft), rect.size * zoom)
        }
        drawRect(colors.primary, project(view.world(Offset.Zero)), view.size * (zoom / view.zoom), style = Stroke(1.5.dp.toPx()))
    }
}
