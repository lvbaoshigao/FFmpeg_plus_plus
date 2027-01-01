package com.ffmpegpp.ffmpegpp_gui

import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Clear
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.round
import kotlin.math.roundToInt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import org.json.JSONObject

internal class ParamForm(
    val app: MobileApp,
    val editor: String?,
    val p: JSONObject,
    val emit: (JSONObject) -> Unit,
) {
    fun t(zh: String, en: String) = app.t(zh, en)
    fun text(key: String) = p.paramString(key)
    fun number(key: String) = p.paramNumber(key)
    fun set(key: String, value: Any?) = emit(editParam(editor, p, key, value))
}

@Composable
internal fun ParamForm.Section(zh: String, en: String) {
    Text(t(zh, en), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)
}

@Composable
internal fun ParamForm.Note(zh: String, en: String, error: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    Text(t(zh, en), color = if (error) colors.error else colors.onSurfaceVariant,
        style = MaterialTheme.typography.bodySmall)
}

/** Values stay in the original JSON vocabulary, independent of display language. */
@Composable
internal fun ParamForm.Choice(
    name: String, zh: String, en: String, options: List<String>,
    value: String = text(name),
    display: (String) -> String = { optionLabel(it) },
    choose: (String) -> Unit = { set(name, it) },
) {
    val selected = value in options
    key(name) {
        ChoiceDropdown(t(zh, en), options, value.takeIf { selected }, display,
            fallback = value.ifBlank { t("请选择", "Select") }, onSelected = choose)
    }
    if (value.isNotBlank() && !selected) Note("当前值不在选项中，请重新选择。", "Choose a supported value.", true)
}

internal fun ParamForm.optionLabel(value: String) = when (value) {
    "keep", "original" -> t("保持原样", "Keep original")
    "auto" -> t("自动", "Auto")
    "default" -> t("不指定", "Default")
    "custom" -> t("自定义", "Custom")
    "copy" -> t("复制流（不重编码）", "Stream copy")
    "none" -> t("无", "None")
    "video" -> t("视频", "Video")
    "image" -> t("图片", "Image")
    "audio" -> t("音频", "Audio")
    "value" -> t("固定值", "Fixed")
    "random", "range" -> t("随机范围", "Random range")
    "libmp3lame" -> "MP3 (LAME)"
    "libopus" -> "Opus"
    "pcm_s16le" -> "PCM 16-bit"
    "libx264" -> "H.264 (x264)"
    "libx265" -> "H.265 / HEVC (x265)"
    "libx264rgb" -> "H.264 RGB"
    "h264_mediacodec" -> "H.264 (MediaCodec)"
    "hevc_mediacodec" -> "H.265 (MediaCodec)"
    "vp8_mediacodec" -> "VP8 (MediaCodec)"
    "vp9_mediacodec" -> "VP9 (MediaCodec)"
    "av1_mediacodec" -> "AV1 (MediaCodec)"
    "jpg" -> "JPEG"
    "webp" -> "WebP"
    "mp4", "mkv", "mov", "avi", "webm", "mp3", "wav", "ogg", "m4a", "aac", "ac3", "eac3", "flac",
    "png", "bmp", "tiff", "ico", "h264", "h265", "vp9", "crf", "nlmeans", "hqdn3d" -> value.uppercase()
    else -> value
}

@Composable
internal fun ParamForm.Toggle(name: String, zh: String, en: String, summary: String? = null) {
    ToggleRow(t(zh, en), p.optBoolean(name), summary) { set(name, it) }
}

@Composable
internal fun ParamForm.StringField(
    name: String, zh: String, en: String, hint: String? = null, invalid: String? = null,
    change: (String) -> Unit = { set(name, it) },
) {
    AppTextField(value = text(name), onValueChange = change,
        modifier = Modifier.fillMaxWidth(), singleLine = true,
        label = { Text(t(zh, en)) }, isError = invalid != null,
        supportingText = if (invalid != null || hint != null) {{ Text(invalid ?: hint.orEmpty()) }} else null)
}

/** Invalid or incomplete text stays local. Valid values update the graph without losing the cursor. */
@Composable
internal fun ParamForm.NumberField(
    name: String, zh: String, en: String, min: Number, max: Number = Int.MAX_VALUE,
    integer: Boolean = false, step: Double? = null, presets: List<Number> = emptyList(),
    time: Boolean = false, fallback: Double? = null, modifier: Modifier = Modifier.fillMaxWidth(),
    change: (Number) -> Unit = { set(name, it) },
) {
    val low = min.toDouble()
    val high = max.toDouble().coerceAtLeast(low)
    val value = p.paramNumber(name, fallback ?: Double.NaN)
    fun format(n: Double) = if (!n.isFinite()) "" else if (time) paramTimestamp(n) else paramDecimal(n)
    fun parse(s: String) = when {
        time -> parseParamTime(s)
        integer -> s.trim().toIntOrNull()?.toDouble()
        else -> s.trim().replace(',', '.').toDoubleOrNull()
    }?.takeIf { it.isFinite() && it in low..high }
    var entry by remember(name) { mutableStateOf(format(value)) }
    var drag by remember(name) { mutableStateOf<Double?>(null) }
    var focused by remember(name) { mutableStateOf(false) }
    LaunchedEffect(value, focused) {
        if (!focused || parse(entry) != value) entry = format(value)
    }
    fun send(n: Double) { if (integer) change(n.roundToInt()) else change(n) }
    val title = t(zh, en)
    // An omitted axis in absolute image scaling follows the other axis. Zero
    // is not a substitute for absence in the shared project format.
    val otherAxis = if (editor == "imageScale" && text("scale_mode") == "absolute") when (name) {
        "target_w" -> "target_h"
        "target_h" -> "target_w"
        else -> null
    } else null
    val autoSize = otherAxis != null && entry.isBlank() && drag == null
    val invalid = if (autoSize) p.paramNumber(checkNotNull(otherAxis)) !in low..high
        else parse(entry) == null && drag == null
    val bounds = if (high == Int.MAX_VALUE.toDouble()) "≥ " + paramDecimal(low)
        else paramDecimal(low) + " – " + paramDecimal(high)
    Column(modifier) {
        AppTextField(
            value = drag?.let { format(it) } ?: entry,
            onValueChange = { raw ->
                entry = raw
                if (otherAxis != null && raw.isBlank() && !p.isNull(name)) set(name, null)
                else parse(raw)?.let { if (it != value) send(it) }
            },
            modifier = Modifier.fillMaxWidth().onFocusChanged { focused = it.isFocused },
            label = { Text(title) }, singleLine = true, isError = invalid,
            keyboardOptions = KeyboardOptions(keyboardType = when {
                time || low < 0 -> KeyboardType.Text
                integer -> KeyboardType.Number
                else -> KeyboardType.Decimal
            }),
            supportingText = when {
                autoSize && invalid -> {{ Text(t("至少填写宽度或高度", "Enter a width or height")) }}
                autoSize -> {{ Text(t("按原图比例计算", "Calculated from aspect ratio")) }}
                invalid -> {{ Text(if (time) t("输入秒数或 时:分:秒.毫秒", "Use seconds or hh:mm:ss.SSS") else bounds) }}
                else -> null
            },
        )
        if (step != null && high > low && high <= 100000) {
            AppSlider(
                value = (drag ?: value.takeIf { it.isFinite() } ?: low).coerceIn(low, high).toFloat(),
                onValueChange = {
                    val candidate = if (it >= high.toFloat()) high else if (it <= low.toFloat()) low
                        else low + round((it.toDouble() - low) / step) * step
                    drag = (round(candidate * 1000000) / 1000000).coerceIn(low, high)
                },
                onValueChangeFinished = {
                    drag?.let { entry = format(it); if (it != value) send(it) }
                    drag = null
                },
                valueRange = low.toFloat()..high.toFloat(),
                contentDescription = title,
            )
        }
        if (presets.isNotEmpty()) FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            presets.forEach { choice ->
                val n = choice.toDouble()
                AppFilterChip(value == n, { entry = format(n); send(n) }, {
                    Text(format(n), maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.labelLarge.copy(fontSize = 12.sp, lineHeight = 14.sp))
                }, Modifier.heightIn(min = 24.dp))
            }
        }
    }
}

@Composable
internal fun ParamForm.FileField(name: String, zh: String, en: String, images: Boolean = false, tree: Boolean = false) {
    val title = t(zh, en)
    val current = text(name)
    val scope = rememberCoroutineScope()
    val latest by rememberUpdatedState(this)
    var busy by remember(name) { mutableStateOf(false) }
    val file = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) scope.launch {
            busy = true
            try {
                val imported = app.importFile(uri, "node-assets")
                latest.set(name, imported.absolutePath)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                app.toast(t("无法导入文件", "Import failed") + " · " + e.localizedMessage.orEmpty())
            } finally { busy = false }
        }
    }
    val directory = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) try {
            app.context.contentResolver.takePersistableUriPermission(uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            latest.set(name, uri.toString())
        } catch (_: SecurityException) { app.toast(t("目录不可写，请重新选择", "Select a writable folder")) }
    }
    val missing = current.isBlank() && name in listOf("overlay_path", "subtitle_file")
    AppTextField(value = current, onValueChange = { set(name, it) }, modifier = Modifier.fillMaxWidth(),
        label = { Text(title) }, maxLines = 3, enabled = !busy, isError = missing,
        leadingIcon = {
            LiquidIconButton(onClick = {
                try {
                    if (tree) directory.launch(null) else file.launch(arrayOf(if (images) "image/*" else "*/*"))
                } catch (_: Exception) { app.toast(t("无法打开文件选择器", "Could not open document picker")) }
            }, enabled = !busy) { Icon(Icons.Outlined.FolderOpen, t("选择", "Choose ") + title, Modifier.size(14.dp)) }
        },
        trailingIcon = if (current.isNotBlank()) {{
            LiquidIconButton(onClick = { set(name, "") }, enabled = !busy) {
                Icon(Icons.Outlined.Clear, t("清除", "Clear ") + title, Modifier.size(14.dp))
            }
        }} else null,
        supportingText = if (missing) {{ Text(t("请选择文件", "Choose a file")) }} else null)
    if (busy) AppLinearProgressIndicator(Modifier.fillMaxWidth())
}
