package com.ffmpegpp.ffmpegpp_gui

import android.graphics.Typeface
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.Locale
import kotlin.math.roundToInt

private fun subtitleColor(hex: String, fallback: Color): Color = if (hex.matches(Regex("#[a-fA-F0-9]{6}")))
    Color(0xFF000000L or hex.drop(1).toLong(16)) else fallback

@Composable
internal fun ParamForm.SubtitleFields() {
    val tracks = app.active?.info?.optJSONArray("subtitles")?.paramObjects().orEmpty()
    Choice("source", "字幕来源", "Subtitle source", listOf("external", "embedded"),
        display = { if (it == "external") t("外部文件", "External file") else t("内嵌字幕", "Embedded track") })
    if (text("source") == "external") {
        FileField("subtitle_file", "字幕文件", "Subtitle file")
        Note("支持 SRT、ASS、SSA、SUB 和 VTT。", "Supports SRT, ASS, SSA, SUB and VTT.")
    } else if (tracks.isEmpty()) {
        Note("没有检测到可用的字幕轨道，请检查源文件。", "No subtitle tracks detected. Check the source.", true)
        NumberField("subtitle_index", "字幕轨道序号（从 0 开始）", "Track number (from 0)", 0, integer = true)
    } else {
        Choice("subtitle_index", "字幕轨道", "Subtitle track", tracks.indices.map { it.toString() }, display = {
            val track = tracks[it.toInt()]
            "#" + track.paramString("index", it) + "  " + track.paramString("codec") + "  " + track.paramString("language")
        }, choose = { set("subtitle_index", it.toInt()) })
    }
    HorizontalDivider()
    Section("字幕样式", "Subtitle style")
    val font = text("font_name")
    val family = remember(font) { FontFamily(Typeface.create(font, Typeface.NORMAL)) }
    val color = subtitleColor(text("font_color"), Color.White)
    val outline = subtitleColor(text("outline_color"), Color.Black)
    val stroke = with(LocalDensity.current) { number("outline_width").coerceIn(0.0, 8.0).toFloat().dp.toPx() }
    val style = MaterialTheme.typography.titleMedium.copy(fontFamily = family,
        fontSize = (number("font_size").coerceIn(12.0, 72.0) * 0.7).sp, lineHeight = androidx.compose.ui.unit.TextUnit.Unspecified)
    val sample = t("字幕预览", "Subtitle preview")
    Box(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainerHighest, MaterialTheme.shapes.medium)
        .padding(16.dp), contentAlignment = Alignment.Center) {
        if (stroke > 0) Text(sample, color = outline, style = style.copy(drawStyle = Stroke(width = stroke * 2)))
        Text(sample, color = color, style = style)
    }
    StringField("font_name", "字体名称", "Font family")
    val fonts = listOf("Arial", "Roboto", "Noto Sans", "Noto Sans CJK SC", "serif", "monospace")
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        fonts.forEach { label -> FilterChip(font == label, { set("font_name", label) }, { Text(label) },
            Modifier.heightIn(min = 48.dp)) }
    }
    NumberField("font_size", "字号", "Font size", 12, 72, integer = true, step = 1.0)
    NumberField("outline_width", "描边宽度", "Outline width", 0, 8, integer = true, step = 1.0)
    SubtitleColorField("font_color", t("字体颜色", "Text color"), color)
    SubtitleColorField("outline_color", t("描边颜色", "Outline color"), outline)
}

@Composable
private fun ParamForm.SubtitleColorField(name: String, title: String, color: Color) {
    var show by remember { mutableStateOf(false) }
    SettingRow(title, text(name), { show = true }) {
        Box(Modifier.size(32.dp).background(color, MaterialTheme.shapes.small))
    }
    if (!show) return
    val hsv = remember(color) { FloatArray(3).also { android.graphics.Color.colorToHSV(color.toArgb(), it) } }
    var h by remember { mutableFloatStateOf(hsv[0]) }
    var s by remember { mutableFloatStateOf(hsv[1]) }
    var v by remember { mutableFloatStateOf(hsv[2]) }
    fun hex() = String.format(Locale.ROOT, "#%06X", Color.hsv(h, s, v).toArgb() and 0xFFFFFF)
    var value by remember { mutableStateOf(hex()) }
    val valid = value.matches(Regex("#[a-fA-F0-9]{6}"))
    AlertDialog(onDismissRequest = { show = false }, containerColor = glassDialogContainerColor(), title = { Text(title) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.fillMaxWidth().height(54.dp).background(Color.hsv(h, s, v), MaterialTheme.shapes.medium))
            OutlinedTextField(value, { raw ->
                value = raw.uppercase()
                if (value.matches(Regex("#[a-fA-F0-9]{6}"))) {
                    val parsed = FloatArray(3)
                    android.graphics.Color.colorToHSV(subtitleColor(value, color).toArgb(), parsed)
                    h = parsed[0]; s = parsed[1]; v = parsed[2]
                }
            }, singleLine = true, label = { Text("#RRGGBB") }, isError = !valid)
            Text(t("色相 ", "Hue ") + h.roundToInt() + "°")
            // AlertDialog is a separate window; keep native sliders instead of sampling the workspace backdrop.
            Slider(h, { h = it; value = hex() }, valueRange = 0f..360f)
            Text(t("饱和度 ", "Saturation ") + (s * 100).roundToInt() + "%")
            Slider(s, { s = it; value = hex() })
            Text(t("明度 ", "Value ") + (v * 100).roundToInt() + "%")
            Slider(v, { v = it; value = hex() })
        }
    }, confirmButton = {
        TextButton(onClick = { set(name, value); show = false }, enabled = valid) { Text(t("应用", "Apply")) }
    }, dismissButton = { TextButton(onClick = { show = false }) { Text(t("取消", "Cancel")) } })
}
