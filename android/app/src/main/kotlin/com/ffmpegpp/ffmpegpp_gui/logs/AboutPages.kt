package com.ffmpegpp.ffmpegpp_gui

import android.graphics.BitmapFactory
import android.view.KeyEvent
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlin.math.cos
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private data class CreditProject(val name: String, val license: String, val zh: String, val en: String, val url: String)

private val nativeCredits = listOf(
    CreditProject("Tabler Icons", "MIT", "原生编辑器药丸控件与收藏星标的 SVG 图标。",
        "SVG icons for native editor pill controls and favorite stars.", "https://github.com/tabler/tabler-icons"),
    CreditProject("Backdrop / Shapes", "Apache 2.0", "玻璃材质、折射与导航交互动效参考。",
        "Glass surfaces, refraction and navigation interaction reference.", "https://github.com/Kyant0/AndroidLiquidGlass"),
    CreditProject("Material Icons", "Apache 2.0", "Android 操作图标，底栏默认图标由应用自行绘制。",
        "Android action icons. The default navigation symbols are drawn by the app.", "https://github.com/google/material-design-icons"),
    CreditProject("FFmpeg", "LGPL / GPL", "媒体编解码、滤镜、封装与探测。具体许可取决于编译选项。",
        "Media codecs, filters, containers and probing. The license depends on build options.", "https://ffmpeg.org/legal.html"),
    CreditProject("Kotlin", "Apache 2.0", "原生 Android 应用与协程。", "The Android application and coroutines.", "https://kotlinlang.org/"),
    CreditProject("Jetpack Compose", "Apache 2.0", "Android 界面、Material 3 组件与主题。",
        "Native Android UI, Material 3 components and theming.", "https://developer.android.com/compose"),
    CreditProject("NanoHTTPD", "BSD-3-Clause", "本地 HTTP 服务。", "Local HTTP server.", "https://github.com/NanoHttpd/nanohttpd"),
)

private val flutterCredits = listOf(
    CreditProject("tabler-icons", "MIT", "桌面与移动端导航、管线节点及 IEEE 逻辑门使用的线框 SVG 图标。",
        "Outline SVGs for navigation, pipeline nodes and IEEE logic gates.", "https://github.com/tabler/tabler-icons"),
    CreditProject("oc_liquid_glass", "MIT", "为卡片、面板和移动端胶囊控件提供 GPU 液态玻璃效果。",
        "GPU liquid-glass effects for cards, panels and mobile pill controls.", "https://github.com/heyarny/oc_liquid_glass"),
    CreditProject("liquid_glass_widgets", "MIT", "为桌面端卡片和面板提供轻量液态玻璃材质。",
        "Lightweight liquid-glass material for desktop cards and panels.", "https://github.com/sdegenaar/liquid_glass_widgets"),
    CreditProject("liquid_glass_tab_bar", "MIT", "移动端液态玻璃底栏和子页面标签切换。",
        "Liquid-glass bottom navigation and tab switching on mobile.", "https://github.com/KananTaghili/liquid_glass_tab_bar"),
    CreditProject("liquid_glass_renderer", "MIT", "液态玻璃底栏的折射渲染，包含 Windows 和 Linux 着色器兼容补丁。",
        "Refraction for the liquid-glass tab bar with shader compatibility patches for Windows and Linux.",
        "https://pub.dev/packages/liquid_glass_renderer"),
    CreditProject("flutter_svg", "MIT", "加载并渲染 Tabler 图标、逻辑门及 AI 服务商标识等 SVG 资源。",
        "SVG rendering for Tabler icons, logic gates and AI provider logos.", "https://pub.dev/packages/flutter_svg"),
)

@Composable
private fun LicenseDialog(app: MobileApp, onClose: () -> Unit) {
    val files = listOf(
        "FFmpeg++ · MITNC-1.1" to "plugin_sdk/LICENSE",
        app.t("第三方声明", "Third-party notices") to "licenses/THIRD_PARTY_NOTICES.md",
        "Apache 2.0" to "licenses/Apache-2.0.txt",
        "NanoHTTPD" to "licenses/nanohttpd.txt",
        "Tabler Icons · MIT" to "licenses/tabler-icons.txt",
        "JSON for Modern C++" to "licenses/nlohmann-json.txt",
        "miniz" to "licenses/miniz.txt",
        "WAMR" to "licenses/LICENSE-WAMR",
    )
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    val document = files.firstOrNull { it.second == selected }
    AppAlertDialog(
        onDismissRequest = { if (document == null) onClose() else selected = null },
        title = { Text(document?.first ?: app.t("许可证与声明", "Licenses and notices")) },
        text = {
            key(selected) {
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
                    if (document == null) {
                        for ((name, path) in files) SettingRow(name, onClick = { selected = path })
                    } else {
                        val content by produceState<String?>(null, document.second) {
                            value = withContext(Dispatchers.IO) {
                                app.context.assets.open(document.second).bufferedReader().use { it.readText() }
                            }
                        }
                        SelectionContainer { Text(content.orEmpty(), style = MaterialTheme.typography.bodySmall) }
                    }
                }
            }
        },
        confirmButton = {
            LiquidActionButton(onClick = onClose) { Text(app.t("关闭", "Close")) }
        },
        dismissButton = {
            if (document != null) TextButton(onClick = { selected = null }) { Text(app.t("返回", "Back")) }
        },
    )
}

@Composable
fun CreditsPage(app: MobileApp) {
    var sponsorOpen by rememberSaveable { mutableStateOf(false) }
    var licensesOpen by rememberSaveable { mutableStateOf(false) }
    if (licensesOpen) LicenseDialog(app) { licensesOpen = false }
    if (sponsorOpen) SponsorDialog(app) { sponsorOpen = false }
    Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
        PageHeader(app.t("引用与鸣谢", "Credits"), onBack = app::back)
        Row(Modifier.widthIn(max = 840.dp).fillMaxWidth().padding(horizontal = 32.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            val icon = remember(app.context) {
                runCatching { app.context.assets.open("about/app-icon.png").use { BitmapFactory.decodeStream(it)?.asImageBitmap() } }.getOrNull()
            }
            if (icon != null) Image(icon, null, Modifier.size(48.dp))
            Text("FFmpeg++", style = MaterialTheme.typography.titleLarge)
        }
        LazyColumn(Modifier.widthIn(max = 840.dp).weight(1f).fillMaxWidth(), contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Panel {
                    Text(app.t("感谢开源项目与每一位社区贡献者。", "Thank you to the open-source projects and everyone who contributed."))
                    SettingRow(app.t("许可证与声明", "Licenses and notices"), "MITNC-1.1",
                        { licensesOpen = true }) { Icon(Icons.Default.Description, null) }
                    SettingRow(app.t("源码地址", "Project source"), "github.com/lvbaoshigao/FFmpeg_plus_plus",
                        { app.openUrl("https://github.com/lvbaoshigao/FFmpeg_plus_plus") }) { Icon(Icons.AutoMirrored.Filled.OpenInNew, null) }
                    SettingRow(app.t("编译日期", "Build date"), BuildConfig.BUILD_DATE)
                    SettingRow(app.t("作者博客", "Developer blog"), "blog-clstone.netlify.app",
                        { app.openUrl("https://blog-clstone.netlify.app/") }) { Icon(Icons.AutoMirrored.Filled.OpenInNew, null) }
                    SettingRow(app.t("查看收款码", "View QR codes"), app.t("微信 / 支付宝收款码", "WeChat Pay / Alipay"),
                        { sponsorOpen = true }) { Icon(Icons.Default.VolunteerActivism, null) }
                }
            }
            for ((title, credits) in listOf(app.t("Android 版", "Android app") to nativeCredits,
                app.t("原版 Flutter 界面（本版未打包）", "Original Flutter interface (not bundled)") to flutterCredits)) {
                item { Text(title, style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.primary) }
                items(credits, key = { it.name }) { project ->
                    Panel {
                        Text(project.name, style = MaterialTheme.typography.titleMedium)
                        AppSurface(shape = MaterialTheme.shapes.small, color = MaterialTheme.colorScheme.tertiaryContainer) {
                            Text(project.license, Modifier.padding(horizontal = 12.dp, vertical = 6.dp), style = MaterialTheme.typography.labelMedium)
                        }
                        Text(app.t(project.zh, project.en), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        SelectionContainer { Text(project.url, style = MaterialTheme.typography.bodySmall) }
                        TextButton(onClick = { app.openUrl(project.url) }, modifier = Modifier.align(Alignment.End).heightIn(min = 48.dp)) {
                            Icon(Icons.AutoMirrored.Filled.OpenInNew, null, Modifier.size(18.dp))
                            Spacer(Modifier.width(8.dp))
                            Text(app.t("打开项目", "Open project"))
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun AdsPage(app: MobileApp) {
    Column(Modifier.fillMaxSize()) {
        PageHeader(app.t("广告", "Ads"), onBack = app::back)
        // The bundled edition currently contains no advertising campaigns.
        Box(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), contentAlignment = Alignment.Center) {
            Panel(Modifier.widthIn(max = 560.dp)) {
                Icon(Icons.Default.Inbox, null, Modifier.size(44.dp).align(Alignment.CenterHorizontally),
                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(app.t("哦先生目前并没有放广告", "Nothing here yet"), Modifier.fillMaxWidth(),
                    style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
                Text(app.t("暂时没有广告内容", "No ads available for now"), Modifier.fillMaxWidth(),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SponsorDialog(app: MobileApp, onDismiss: () -> Unit) {
    val window = LocalWindowInfo.current.containerSize
    val density = LocalDensity.current
    val compact = with(density) { minOf(window.width, window.height).toDp() < 600.dp || fontScale > 1.4f }
    var modelMode by rememberSaveable { mutableStateOf(!compact) }
    var modelFailed by remember { mutableStateOf(false) }
    var wechat by rememberSaveable { mutableStateOf(true) }
    var zoom by rememberSaveable { mutableFloatStateOf(1f) }
    var yaw by rememberSaveable { mutableFloatStateOf(.28f) }
    var pitch by rememberSaveable { mutableFloatStateOf(-.08f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    var viewport by remember { mutableStateOf(IntSize.Zero) }
    val scope = rememberCoroutineScope()
    val motionDisabled = LocalMotionDisabled.current
    var turn by remember { mutableStateOf<Job?>(null) }
    val pi = Math.PI.toFloat()
    val minZoom = if (modelMode) .65f else 1f
    val maxZoom = if (modelMode) 2f else 4f
    val label = if (wechat) app.t("微信收款码", "WeChat Pay") else app.t("支付宝收款码", "Alipay")

    fun transform(factor: Float, pan: Offset) {
        turn?.cancel()
        zoom = (zoom * factor).coerceIn(minZoom, maxZoom)
        if (modelMode) {
            yaw = (yaw + pan.x * .012f) % (2 * pi)
            pitch = (pitch - pan.y * .008f).coerceIn(-.9f, .9f)
            wechat = cos(yaw) >= 0f
        } else {
            val x = viewport.width * (zoom - 1f) / 2
            val y = viewport.height * (zoom - 1f) / 2
            offset = Offset((offset.x + pan.x).coerceIn(-x, x), (offset.y + pan.y).coerceIn(-y, y))
        }
    }
    fun face(front: Boolean, reset: Boolean = false) {
        turn?.cancel()
        wechat = front
        zoom = 1f
        offset = Offset.Zero
        val end = if (reset && modelMode) .28f else if (front) 0f else pi
        pitch = if (reset && modelMode) -.08f else 0f
        val start = yaw
        val delta = ((end - start + 3 * pi) % (2 * pi)) - pi
        if (!modelMode || motionDisabled) yaw = end
        else turn = scope.launch {
            animate(start, start + delta, animationSpec = tween(280)) { angle, _ -> yaw = angle }
            yaw = end
        }
    }
    val gestures = rememberTransformableState { factor, pan, _ -> transform(factor, pan) }
    val focus = remember { FocusRequester() }
    val model by produceState<PaymentPlaque?>(null, modelMode) {
        if (modelMode && value == null) {
            val decoded = withContext(Dispatchers.IO) {
                runCatching {
                    app.context.assets.open("about/payment-qr.glb").use { PaymentPlaque.load(it.readBytes()) }
                }.getOrNull()
            }
            if (decoded == null) {
                modelFailed = true
                modelMode = false
                zoom = 1f
            } else value = decoded
        }
    }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        AppSurface(Modifier.safeDrawingPadding().dialogGutters().widthIn(max = 680.dp).fillMaxWidth(),
            shape = MaterialTheme.shapes.large, dialog = true) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(app.t("赞助支持", "Sponsor"), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                    LiquidIconButton(onDismiss) { Icon(Icons.Default.Close, app.t("关闭", "Close")) }
                }
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(app.t("感谢您的支持！", "Thank you for your support!"), textAlign = TextAlign.Center)
                    val platforms = listOf(app.t("微信收款码", "WeChat Pay"), app.t("支付宝收款码", "Alipay"))
                    if (LocalStyle.current == Appearance.Glass) {
                        AppSegments(platforms, if (wechat) 0 else 1) { face(it == 0) }
                    } else FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                        platforms.forEachIndexed { index, title ->
                            AppFilterChip(wechat == (index == 0), { face(index == 0) }, label = { Text(title) })
                        }
                    }
                    val height = with(density) { (window.height.toDp() * .48f).coerceIn(180.dp, 420.dp) }
                    Box(Modifier.fillMaxWidth().height(height).clip(MaterialTheme.shapes.medium)
                        .background(MaterialTheme.colorScheme.surfaceContainerHigh).onSizeChanged { viewport = it }
                        .focusRequester(focus).onKeyEvent { event ->
                            if (event.type != KeyEventType.KeyDown) return@onKeyEvent false
                            when (event.nativeKeyEvent.keyCode) {
                                KeyEvent.KEYCODE_SPACE -> face(!wechat)
                                KeyEvent.KEYCODE_MOVE_HOME -> face(if (modelMode) true else wechat, reset = true)
                                KeyEvent.KEYCODE_PLUS, KeyEvent.KEYCODE_NUMPAD_ADD, KeyEvent.KEYCODE_EQUALS -> transform(1.15f, Offset.Zero)
                                KeyEvent.KEYCODE_MINUS, KeyEvent.KEYCODE_NUMPAD_SUBTRACT -> transform(1 / 1.15f, Offset.Zero)
                                KeyEvent.KEYCODE_DPAD_LEFT -> transform(1f, Offset(-10f, 0f))
                                KeyEvent.KEYCODE_DPAD_RIGHT -> transform(1f, Offset(10f, 0f))
                                KeyEvent.KEYCODE_DPAD_UP -> transform(1f, Offset(0f, 12f))
                                KeyEvent.KEYCODE_DPAD_DOWN -> transform(1f, Offset(0f, -12f))
                                else -> return@onKeyEvent false
                            }
                            true
                        }.focusable().transformable(state = gestures, canPan = { modelMode || zoom > 1f }),
                        contentAlignment = Alignment.Center) {
                        if (modelMode) {
                            val plaque = model
                            if (plaque == null) AppCircularProgressIndicator()
                            else Canvas(Modifier.fillMaxSize().semantics { contentDescription = label }) {
                                drawIntoCanvas { plaque.draw(it.nativeCanvas, size.width, size.height, yaw, pitch, zoom) }
                            }
                        } else key(wechat) {
                            val asset = if (wechat) "about/wechat-pay.png" else "about/alipay.jpg"
                            val image by produceState<Result<ImageBitmap>?>(null, asset) {
                                value = withContext(Dispatchers.IO) {
                                    runCatching {
                                        app.context.assets.open(asset).use { checkNotNull(BitmapFactory.decodeStream(it)).asImageBitmap() }
                                    }
                                }
                            }
                            val bitmap = image?.getOrNull()
                            when {
                                bitmap != null -> Image(bitmap, label, Modifier.fillMaxSize().padding(8.dp).graphicsLayer {
                                    scaleX = zoom; scaleY = zoom; translationX = offset.x; translationY = offset.y
                                })
                                image == null -> AppCircularProgressIndicator()
                                else -> Text(app.t("无法加载收款码原图", "Unable to load the QR image"))
                            }
                        }
                        LaunchedEffect(focus) { focus.requestFocus() }
                    }
                    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                        LiquidIconButton({ transform(1 / 1.15f, Offset.Zero) }, enabled = zoom > minZoom) {
                            Icon(Icons.Default.Remove, app.t("缩小", "Zoom out"))
                        }
                        LiquidIconButton({ face(if (modelMode) true else wechat, reset = true) }) {
                            Icon(Icons.Default.RestartAlt, app.t("重置视图", "Reset view"))
                        }
                        LiquidIconButton({ transform(1.15f, Offset.Zero) }, enabled = zoom < maxZoom) {
                            Icon(Icons.Default.Add, app.t("放大", "Zoom in"))
                        }
                    }
                    if (!modelFailed) TextButton(onClick = {
                        turn?.cancel(); modelMode = !modelMode; zoom = 1f; offset = Offset.Zero
                        yaw = if (wechat) .28f else pi + .28f; pitch = -.08f
                    }) {
                        Text(if (modelMode) app.t("查看原图", "View original QR code") else app.t("查看 3D 收款牌", "View 3D plaque"))
                    }
                    Text(when {
                        modelFailed -> app.t("收款牌暂时无法显示，已打开原图。", "The model is unavailable. Showing the original QR image.")
                        modelMode -> app.t("拖动旋转收款牌，双指缩放。", "Drag to rotate the plaque. Pinch to zoom.")
                        else -> app.t("双指或使用按钮缩放，放大后可拖动查看。", "Pinch or use the buttons to zoom, then drag to pan.")
                    }, textAlign = TextAlign.Center, style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}
