package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import java.util.Locale
import kotlin.math.roundToInt

internal fun rgbLabel(raw: Long) = String.format(Locale.ROOT, "#%06X", raw and 0xffffffL)

private val rgbPattern = Regex("#?[a-fA-F0-9]{6}")
private fun parseRgb(text: String): Long? = text.trim().takeIf(rgbPattern::matches)
    ?.removePrefix("#")?.toLong(16)?.or(0xff000000L)

private val swatches = listOf(0xff5e6ad2L, 0xff2353b6L, 0xff087e8bL, 0xff008259L, 0xff669d22L,
    0xffd69200L, 0xffc54322L, 0xffb62f50L, 0xff984598L, 0xff625b71L, 0xff303640L, 0xffeeeeeeL)
private val spectrum = (0..6).map { Color.hsv(it * 60f, 1f, 1f) }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ColorChannel(label: String, value: Float, readout: String, stops: List<Color>,
                         thumbColor: Color, onChange: (Float) -> Unit) {
    val gradient = if (LocalLayoutDirection.current == LayoutDirection.Rtl) stops.asReversed() else stops
    Column {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(label, style = MaterialTheme.typography.labelLarge)
            Text(readout, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Slider(value, onChange, Modifier.fillMaxWidth().semantics { contentDescription = label },
            thumb = {
                Box(Modifier.size(26.dp).shadow(3.dp, CircleShape).background(thumbColor, CircleShape)
                    .border(3.dp, Color.White, CircleShape).border(.5.dp, Color.Black.copy(alpha = .22f), CircleShape))
            }, track = {
                Box(Modifier.fillMaxWidth().height(18.dp).background(Brush.horizontalGradient(gradient), CircleShape)
                    .border(.5.dp, Color.Black.copy(alpha = .14f), CircleShape))
            })
    }
}

/** Keep edits local until Apply. Do not round-trip HSV through RGB during a
 * drag, so picking a hue while the colour is grey or black still works. */
@Composable
internal fun RgbColorDialog(app: MobileApp, title: String, initial: Long, onDismiss: () -> Unit,
                            onApply: (Long) -> Unit) {
    val hsv = remember(initial) { FloatArray(3).also { android.graphics.Color.colorToHSV(initial.toInt(), it) } }
    var hue by rememberSaveable(initial) { mutableFloatStateOf(hsv[0]) }
    var saturation by rememberSaveable(initial) { mutableFloatStateOf(hsv[1]) }
    var brightness by rememberSaveable(initial) { mutableFloatStateOf(hsv[2]) }
    var text by rememberSaveable(initial) { mutableStateOf(rgbLabel(initial)) }
    val color = parseRgb(text)
    fun updateText(raw: String) {
        text = raw
        val rgb = parseRgb(raw) ?: return
        val channels = FloatArray(3)
        android.graphics.Color.colorToHSV(rgb.toInt(), channels)
        if (channels[1] > 0f) hue = channels[0]
        saturation = channels[1]
        brightness = channels[2]
    }
    fun updateColor() {
        text = rgbLabel(Color.hsv(hue, saturation, brightness).toArgb().toLong())
    }
    val swatchOutline = MaterialTheme.colorScheme.onSurface.copy(alpha = .20f)
    AppAlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            AppTextField(value = text, onValueChange = { updateText(it.take(9)) }, label = { Text("#RRGGBB") },
                modifier = Modifier.fillMaxWidth(), singleLine = true, isError = color == null, trailingIcon = {
                    color?.let { Box(Modifier.size(32.dp).background(Color(it.toInt()), CircleShape)
                        .border(1.dp, swatchOutline, CircleShape)) }
                })
            if (color == null) Text(app.t("输入 6 位十六进制颜色值", "Enter six hex digits"),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            FlowRow(Modifier.fillMaxWidth().selectableGroup(), maxItemsInEachRow = 6,
                horizontalArrangement = Arrangement.SpaceEvenly) {
                for (value in swatches) {
                    val swatch = Color(value.toInt())
                    Box(Modifier.size(48.dp).rowSelectable(value == color, Role.RadioButton, CircleShape) { updateText(rgbLabel(value)) }
                        .semantics { contentDescription = rgbLabel(value) }.padding(6.dp)
                        .background(swatch, CircleShape).border(1.dp, swatchOutline, CircleShape),
                        contentAlignment = Alignment.Center) {
                        if (value == color) Icon(Icons.Rounded.Check, null, tint = contrastInk(swatch))
                    }
                }
            }
            val vivid = Color.hsv(hue, 1f, 1f)
            val bright = Color.hsv(hue, saturation, 1f)
            ColorChannel(app.t("色相", "Hue"), hue / 360f, hue.roundToInt().toString() + "°", spectrum, vivid) {
                hue = it * 360f
                updateColor()
            }
            ColorChannel(app.t("饱和度", "Saturation"), saturation, (saturation * 100).roundToInt().toString() + "%",
                listOf(Color.White, vivid), bright) {
                saturation = it
                updateColor()
            }
            ColorChannel(app.t("明度", "Value"), brightness, (brightness * 100).roundToInt().toString() + "%",
                listOf(Color.Black, bright), Color.hsv(hue, saturation, brightness)) {
                brightness = it
                updateColor()
            }
        }
    }, confirmButton = {
        TextButton(enabled = color != null, onClick = { color?.let(onApply) }) { Text(app.t("应用", "Apply")) }
    }, dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}
