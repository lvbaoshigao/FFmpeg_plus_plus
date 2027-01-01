package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import org.json.JSONObject

/** Hosted in the editor's scrollable Panel. The owner supplies a node-id key for local input state. */
@Composable
fun NodeParams(app: MobileApp, type: String, params: JSONObject, includeNodeAppearance: Boolean = true, onChange: (JSONObject) -> Unit) {
    val item = app.active
    val info = item?.info
    val branch = paramEditor(type, params)
    val generic = paramBranches[type]
    val container = app.projectOverride?.takeIf { it.id == item?.id }
    val count = remember(container?.id, app.settings) {
        if (container == null) 0 else projectContainers(app.settings).firstOrNull { it.id == container.id }?.ids?.size ?: 0
    }
    val p = remember(type, params, info) { formParams(type, params, info) }
    val form = ParamForm(app, branch, p, onChange)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        with(form) {
            when (type) {
                "start" -> SourceFields(item, count)
                "output" -> OutputFields(item, params)
                else -> {
                    if (p.has("container_file_select") || count > 1) ContainerFields(count)
                    if (generic != null) {
                        Choice("media_type", "媒体类型（必选）", "Media type (required)", generic.keys.toList(),
                            choose = { onChange(changeParamKind(type, p, it, info)) })
                        if (text("media_type") !in generic) Note("选择媒体类型，或从上游节点连线以自动采用其类型。",
                            "Select a media type or connect an upstream node to adopt its type.", true)
                    }
                    key(type, branch, text("media_type")) {
                        when {
                            type == "plugin" -> PluginParams(app, params, onChange)
                            branch != null -> BodyFields(count)
                            generic == null -> {
                                Note("未知节点，原始参数将予以保留，无法执行。", "Unknown node. Parameters are preserved, but this node cannot run.", true)
                                SelectionContainer { Text(params.toString(2), style = MaterialTheme.typography.bodySmall) }
                            }
                        }
                    }
                    if (includeNodeAppearance) {
                        HorizontalDivider()
                        CustomFields()
                    }
                }
            }
            if (branch !in listOf(null, "start", "videoReverse", "audioReverse")) {
                var confirm by remember(type) { mutableStateOf(false) }
                TextButton(onClick = { confirm = true }) { Text(t("还原默认参数", "Reset parameters")) }
                if (confirm) ConfirmDialog(t("还原默认参数", "Reset parameters"),
                    t("此节点的处理参数会重置。保留名称、颜色和文件选择。", "Reset this node's settings and keep its name, color and file selection?"),
                    { confirm = false }) {
                    confirm = false
                    onChange(formParams(type, params, info, reset = true))
                }
            }
        }
    }
}

@Composable
private fun ParamForm.BodyFields(count: Int) {
    when (editor) {
        "mediaCompress" -> {
            Choice("level", "压缩程度", "Compression level", listOf("light", "balanced", "strong"), display = {
                when (it) { "light" -> t("轻度", "Light"); "strong" -> t("强力", "Strong"); else -> t("均衡", "Balanced") }
            })
            when (text("level")) {
                "light" -> Note("优先保留质量。", "Prioritize quality.")
                "strong" -> Note("优先减小体积，可能降低画质或音质。", "Prioritize size. Video or audio quality may drop.")
                else -> Note("兼顾体积和质量。", "Balance quality and size.")
            }
            Note("保留当前格式。如果无法安全减小文件体积，会保留原内容。", "Keeps the format and preserves the original if it cannot be reduced safely.")
        }
        "metadataStrip" -> {
            Note("移除媒体元数据，包括可能暴露位置或设备的信息。", "Remove metadata such as location and device information.")
            when (text("media_type")) {
                "video" -> Toggle("keep_chapters", "保留章节", "Keep chapters")
                "audio" -> Toggle("remove_cover", "同时移除封面", "Also remove cover art")
            }
        }
        "avProcess" -> AvFields()
        "subtitle" -> SubtitleFields()
        "clip", "frame" -> TimeFields()
        "audioFade", "videoFade" -> FadeFields()
        "audioConvert", "audioQuality", "audioSpeed", "audioVolume", "audioCompressor", "audioMetadata",
        "extractAudio", "audioNormalize", "audioNoiseGate", "audioDenoise", "audioSilenceTrim", "audioSpectrum",
        "audioWaveform", "audioReverse", "audioEqualizer" -> AudioFields()
        "imageCrop", "videoCrop" -> CropFields()
        "speed", "videoGeometry", "videoFilter", "videoOverlay", "videoFrameRate", "videoDeinterlace", "videoReverse" -> VideoFields()
        "imageConvert", "imageCompress", "imageRotate", "imageScale", "imageNoise", "imageBrightness", "imageSharpen",
        "imageDenoise", "imageChannelExtract", "imageAdjust" -> ImageFields()
        "concatMedia", "imageToVideo" -> OrderFields(count)
    }
}

@Composable
private fun ParamForm.SourceFields(item: MediaItem?, count: Int) {
    if (item == null) {
        Note("将配置应用到项目后可查看源文件信息。", "Apply this graph to a project to inspect the source.")
        return
    }
    if (count > 0) {
        SettingRow(item.name, t("容器内共 $count 个文件", "$count files in this container"))
        return
    }
    PreviewFrame(item)
    SelectionContainer { Text(item.name, style = MaterialTheme.typography.titleSmall) }
    val labels = mapOf("resolution" to t("分辨率", "Resolution"), "duration_str" to t("时长", "Duration"),
        "size_mb" to t("大小 (MB)", "Size (MB)"), "codec" to t("视频编码", "Video codec"), "pix_fmt" to t("像素格式", "Pixel format"),
        "fps" to t("帧率", "Frame rate"), "audio_codec" to t("音频编码", "Audio codec"), "audio_channels" to t("声道", "Channels"))
    labels.forEach { (name, label) ->
        val value = item.info.paramString(name)
        if (value.isNotBlank() && value != "N/A" && value != "0") SettingRow(label, value)
    }
}

@Composable
private fun ParamForm.OutputFields(item: MediaItem?, original: JSONObject) {
    // Audio-only WebM and stream copy do not require a device video encoder.
    Choice("format", "输出格式", "Output format", listOf("keep", "mp4", "mkv", "mov", "avi", "webm"))
    if (text("format") == "webm" || text("format") == "keep" && item?.name?.endsWith(".webm", true) == true)
        WebmNote()
    Choice("naming_mode", "文件命名", "Naming", listOf("keep", "suffix", "custom"), display = {
        when (it) { "suffix" -> t("添加后缀", "Add suffix"); "custom" -> t("自定义名称", "Custom name"); else -> t("保持原名", "Keep name") }
    })
    val suffix = text("naming_mode") == "suffix"
    if (suffix || text("naming_mode") == "custom") {
        val value = text("naming_value")
        val invalid = if (value.any { it == '/' || it == '\\' || it.isISOControl() } || value == "." || value == "..")
            t("请只输入文件名，不要包含路径。", "Enter a filename without path separators.") else null
        StringField("naming_value", if (suffix) "后缀" else "文件名", if (suffix) "Suffix" else "Filename", invalid = invalid)
    }
    FileField("output_dir", "输出目录（留空跟随设置）", "Output folder (blank uses settings)", tree = true)
    val folder = text("output_dir").ifBlank { app.settings.paramString("defaultOutputDir") }
    val name = paramFilePreview(item?.name ?: t("源文件", "Source"), original, item?.graph, item?.info)
    Section("输出预览", "Output preview")
    SelectionContainer {
        Text(folder.ifBlank { t("默认目录", "Default folder") }.trimEnd('/') + "/" + name,
            style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun ParamForm.WebmNote() {
    val encoders = supportedVideoCodecOptions("webm")
    if (encoders.isEmpty()) Note(
        "此设备没有 VP9、VP8 或 AV1 编码器。WebM 仅能复制兼容视频流或输出纯音频，视频转码请选 MP4 或 MKV。",
        "No VP9, VP8 or AV1 encoder. WebM supports compatible stream copy or audio only. Choose MP4 or MKV to re-encode.")
    else {
        val names = encoders.joinToString { it.substringBefore('_').uppercase() }
        Note("WebM 可用编码器为 $names（MediaCodec，8 位 NV12）。10 位源会转为 8 位并损失位深。音频请选择自动、Opus 或复制兼容音轨。",
            "WebM encoders on this device: $names (8-bit MediaCodec with NV12 output). 10-bit sources are converted to 8-bit, reducing bit depth. Use Auto, Opus or a compatible audio stream copy.")
    }
}

@Composable
private fun ParamForm.OrderFields(count: Int) {
    if (editor == "concatMedia") {
        Choice("mode", "合并模式", "Merge mode", listOf("copy", "reencode"),
            display = { if (it == "reencode") t("重新编码", "Re-encode") else optionLabel(it) })
        if (text("mode") == "copy") Note("流复制要求输入的编码参数一致。", "Stream copy requires matching input codecs and settings.")
    } else {
        NumberField("framerate", "每秒图片数", "Images per second", 1, 60, step = 1.0,
            presets = listOf(1, 5, 10, 24, 30, 60))
        val webm = supportedVideoCodecOptions("webm")
        val formats = listOf("mp4", "mkv", "avi")
        Choice("output_format", "输出格式", "Output format", if (webm.isEmpty()) formats else formats + "webm")
        val format = text("output_format")
        if (webm.isEmpty()) Note("本机无 VP9、VP8 或 AV1 编码器，无法合成 WebM。",
            "WebM creation requires a VP9, VP8 or AV1 encoder on this device.", format == "webm")
        else if (format == "webm") Note("WebM 视频使用本机支持的 VP9、VP8 或 AV1 MediaCodec 编码器，输出 8 位 NV12；10 位源会转为 8 位并损失位深。",
            "WebM video uses an available VP9, VP8 or AV1 MediaCodec encoder and outputs 8-bit NV12. 10-bit sources are converted to 8-bit, reducing bit depth.")
        Choice("video_codec", "视频编码", "Video codec", listOf("auto") + supportedVideoCodecOptions(format),
            value = videoEncoderName(text("video_codec"), text("gpu")))
    }
    Choice("order_mode", "输入顺序", "Input order", listOf("index", "manual"),
        display = { if (it == "index") t("按文件编号", "By index") else t("手动排序", "Manual order") })
    if (text("order_mode") == "manual") OrderEntry("manual_order", count, all = true)
    if (count == 0) Note("在项目容器中应用此配置以处理多个文件。", "Apply this graph to a project container to process multiple files.")
}

@Composable
private fun ParamForm.ContainerFields(count: Int) {
    val value = text("container_file_select").ifBlank { "all" }
    Choice("container_file_select", "处理文件", "Process files", listOf("all", "select"), value,
        display = { if (it == "all") t("全部文件", "All files") else t("指定编号", "Selected indices") })
    if (value == "select") OrderEntry("container_selected_indices", count, all = false)
    HorizontalDivider()
}

@Composable
private fun ParamForm.OrderEntry(name: String, count: Int, all: Boolean) {
    val valid = validParamOrder(text(name), count, all)
    val hint = if (count > 0) t("文件编号 1 到 $count，用逗号分隔。", "File indices 1 to $count, separated by commas.")
        else t("用逗号分隔，例如 1,3,2。", "Use commas, e.g. 1,3,2.")
    val invalid = if (valid) null else if (all) t("请按顺序输入全部编号，每个编号只用一次。", "Include every index once, in order.")
        else t("请填写有效编号，不要重复。", "Use valid indices without duplicates.")
    StringField(name, "文件编号", "File indices", hint, invalid) { set(name, it.replace('，', ',')) }
    if (!valid) Note(hint, hint)
}

@Composable
private fun ParamForm.CustomFields() {
    StringField("node_name", "节点名称（可选）", "Node name (optional)")
    Section("节点颜色", "Node color")
    val palette = listOf(null to t("默认", "Default"), 0xFFEF4444L to t("红", "Red"), 0xFF3B82F6L to t("蓝", "Blue"),
        0xFF10B981L to t("绿", "Green"), 0xFFF59E0BL to t("橙", "Orange"), 0xFF8B5CF6L to t("紫", "Purple"))
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        palette.forEach { (argb, label) ->
            val selected = if (argb == null) p.isNull("node_color") else argb == p.optLong("node_color")
            AppFilterChip(selected, { set("node_color", argb) }, { Text(label) }, modifier = Modifier.heightIn(min = 48.dp),
                leadingIcon = if (argb != null) {{ Box(Modifier.size(16.dp).background(Color(argb), CircleShape)) }} else null)
        }
    }
}
