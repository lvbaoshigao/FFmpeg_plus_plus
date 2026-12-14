package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import kotlinx.coroutines.CancellationException

private data class Destination(val route: String, val icon: ImageVector, val title: String)

@Composable
internal fun Workspace(app: MobileApp, hardwareAccelerated: Boolean = LocalView.current.isHardwareAccelerated) {
    val colors = MaterialTheme.colorScheme
    if (!app.loaded) {
        Box(Modifier.fillMaxSize().background(colors.background), contentAlignment = Alignment.Center) {
            CircularProgressIndicator()
        }
        return
    }
    val settings = app.settings
    fun nav(key: String, zh: String, en: String): String {
        val fallback = app.t(zh, en)
        return if (settings.optString("language").startsWith("plugin:")) app.plugins.text(key, fallback) else fallback
    }
    val destinations = buildList {
        add(Destination("project", Icons.Rounded.VideoLibrary, nav("navProjects", "项目", "Projects")))
        add(Destination("queue", Icons.Rounded.PendingActions, nav("navQueue", "队列", "Queue")))
        add(Destination("library", Icons.Rounded.Tune, app.t("配置库", "Presets")))
        add(Destination("settings", Icons.Rounded.Settings, nav("navSettings", "设置", "Settings")))
        if (settings.optBoolean("pluginsEnabled")) add(Destination("plugins", Icons.Rounded.Extension, nav("navPlugins", "插件", "Plugins")))
    }
    val main = app.route in mainPages
    val holder = rememberSaveableStateHolder()
    val backdrop = rememberLayerBackdrop()
    val glass = LocalStyle.current == Appearance.Glass && Build.VERSION.SDK_INT >= 31 && hardwareAccelerated
    var backProgress by remember { mutableFloatStateOf(0f) }
    val predictive = settings.optBoolean("predictiveBack", true) && !settings.optBoolean("disableAnimations")
    BackHandler(enabled = app.route != "project" && !predictive) { app.back() }
    PredictiveBackHandler(enabled = app.route != "project" && predictive) { events ->
        try {
            events.collect { backProgress = it.progress }
            app.back()
        } catch (_: CancellationException) {
            // The gesture was reversed. Preserve the editor and its selection.
        } finally { backProgress = 0f }
    }
    LaunchedEffect(app) {
        if (!app.checkedUpdates && settings.optBoolean("autoCheckUpdate", true)) {
            app.checkedUpdates = true
            checkUpdates(app, silent = true)
        }
    }
    val direction = if (settings.optString("language").startsWith("plugin:") && app.plugins.rtl)
        LayoutDirection.Rtl else LocalLayoutDirection.current
    CompositionLocalProvider(LocalContentColor provides colors.onBackground, LocalLayoutDirection provides direction) {
        UpdatePrompt(app)
        BoxWithConstraints(Modifier.fillMaxSize().background(colors.background).safeDrawingPadding()) {
            val placement = settings.optString("mobileNavPlacement", "auto")
            val rail = main && (placement == "left" || placement == "right" ||
                (placement == "auto" && (maxWidth >= 700.dp || maxWidth >= maxHeight * 1.25f)))
            val right = placement == "right"
            val labels = !settings.optBoolean("mobileNavHideLabels")
            val size = if (labels) 84.dp else 72.dp
            // Only user drags affect the bottom dock. A fling, list restoration or a
            // programmatic scroll to a search result must not hide navigation.
            val autoHide = main && !rail && settings.optBoolean("navAutoHide")
            var hidden by remember(autoHide, app.route) { mutableStateOf(false) }
            val scroll = remember(autoHide, app.route) {
                object : NestedScrollConnection {
                    override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                        if (source == NestedScrollSource.UserInput) {
                            if (consumed.y < 0f) hidden = true
                            if (consumed.y > 0f || available.y > 0f) hidden = false
                        }
                        return Offset.Zero
                    }
                }
            }
            val dockHeight by animateDpAsState(if (hidden) 0.dp else size,
                if (settings.optBoolean("disableAnimations")) snap() else tween(180), label = "dock height")
            val inset = when {
                !main -> PaddingValues(0.dp)
                !rail -> PaddingValues(bottom = dockHeight)
                right -> PaddingValues(end = size)
                else -> PaddingValues(start = size)
            }
            Box(Modifier.fillMaxSize().then(if (glass && main) Modifier.layerBackdrop(backdrop) else Modifier)) {
                WorkspaceBackdrop(app)
                Box(Modifier.fillMaxSize().padding(inset)
                    .then(if (autoHide) Modifier.nestedScroll(scroll) else Modifier).graphicsLayer {
                    scaleX = 1f - .05f * backProgress
                    scaleY = scaleX
                    translationX = this.size.width * .12f * backProgress
                }) {
                    val key = if (main) app.route else app.route + "/" + app.activeId
                    holder.SaveableStateProvider(key) { Page(app) }
                    if (!main) DisposableEffect(key) { onDispose { holder.removeState(key) } }
                }
            }
            if (main && (rail || dockHeight > 0.dp)) {
                val align = if (!rail) Alignment.BottomCenter else if (right) Alignment.CenterEnd else Alignment.CenterStart
                val bounds = if (rail) Modifier.width(size).fillMaxHeight() else Modifier.widthIn(max = 600.dp).fillMaxWidth().height(size)
                Dock(app, destinations, backdrop, glass, rail, labels, Modifier.align(align).then(bounds)
                    .offset(y = if (rail) 0.dp else size - dockHeight))
            }
        }
    }
}

@Composable
private fun Page(app: MobileApp) {
    when (app.route) {
        "queue" -> QueuePage(app)
        "library" -> LibraryPage(app)
        "settings" -> SettingsPage(app)
        "plugins" -> PluginsPage(app)
        "market" -> MarketPage(app)
        "editor" -> EditorPage(app)
        "quick" -> QuickPage(app)
        "detail" -> DetailPage(app)
        "logs" -> LogsPage(app)
        "crash" -> CrashPage(app)
        "credits" -> CreditsPage(app)
        "ads" -> AdsPage(app)
        "keys" -> KeysPage(app)
        "mcp" -> McpPage(app)
        "ai" -> AiPage(app)
        "chat" -> ChatPage(app)
        else -> ProjectPage(app)
    }
}

@Composable
private fun Dock(app: MobileApp, tabs: List<Destination>, backdrop: LayerBackdrop,
                 useEffects: Boolean, rail: Boolean, labels: Boolean, modifier: Modifier) {
    val style = LocalStyle.current
    val colors = MaterialTheme.colorScheme
    val glass = style == Appearance.Glass
    val settings = app.settings
    val liquid = settings.optBoolean("mobileNavLiquidGlassEnabled", settings.optString("themePreset") != "frosted")
    val inset = if (glass) 8.dp else 0.dp
    val shape = RoundedCornerShape(if (glass) 34.dp else 0.dp)
    val surface = if (useEffects && Build.VERSION.SDK_INT >= 31) {
        val blurDp = settings.optDouble("glassBlur", 16.0).toFloat().coerceIn(0f, 48f)
        val clarity = settings.optDouble("glassClarity", .45).toFloat().coerceIn(0f, 1f)
        Modifier.drawBackdrop(backdrop = backdrop, shape = { shape }, effects = {
            if (blurDp > 0f) blur(blurDp.dp.toPx())
            if (liquid) lens(14.dp.toPx(), 22.dp.toPx(), depthEffect = true, chromaticAberration = true)
        }, onDrawSurface = { drawRect(colors.surface.copy(alpha = .74f - clarity * .45f)) })
    } else Modifier.background(if (style == Appearance.Material) colors.surfaceContainer else colors.surface, shape)
    val bar = modifier.padding(inset).then(surface).clip(shape).selectableGroup().padding(4.dp)
    if (rail) {
        Column(bar.verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically)) {
            tabs.forEach { TabButton(app, it, labels, Modifier.fillMaxWidth().heightIn(min = 56.dp)) }
        }
    } else {
        Row(bar, verticalAlignment = Alignment.CenterVertically) {
            tabs.forEach { TabButton(app, it, labels, Modifier.weight(1f).fillMaxHeight()) }
        }
    }
}

@Composable
private fun TabButton(app: MobileApp, tab: Destination, labels: Boolean, modifier: Modifier) {
    val active = app.route == tab.route
    val colors = MaterialTheme.colorScheme
    val style = LocalStyle.current
    val selected = if (style == Appearance.Miuix) Color.Transparent else colors.primaryContainer
    val fill by animateColorAsState(if (active) selected else Color.Transparent,
        if (app.settings.optBoolean("disableAnimations")) snap() else tween(180), label = "tab")
    val ink = if (!active) colors.onSurfaceVariant else if (style == Appearance.Miuix) colors.primary else colors.onPrimaryContainer
    val queue = if (tab.route == "queue") app.queue else null
    val busy = queue != null && queue.activeCount > 0
    val determinate = busy && queue.progressKnown
    val indicator = determinate || (busy && !app.settings.optBoolean("disableAnimations"))
    val name = when {
        determinate -> tab.title + " · " + (queue.progress * 100).toInt() + "%"
        busy -> tab.title + app.t(" · 处理中", " · Processing")
        else -> tab.title
    }
    val material = style == Appearance.Material
    Column(modifier.clip(CircleShape).background(if (material) Color.Transparent else fill)
        .selectable(active, role = Role.Tab, onClick = { app.go(tab.route) })
        .semantics(mergeDescendants = true) { contentDescription = name },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Box(Modifier.widthIn(max = 58.dp).fillMaxWidth().height(if (material) 32.dp else 28.dp)
            .background(if (material) fill else Color.Transparent, CircleShape), contentAlignment = Alignment.Center) {
            val glyph = when (tab.route) {
                "project" -> "movie"
                "queue" -> "list-details"
                "library" -> "folders"
                "plugins" -> "layers-intersect"
                else -> "settings"
            }
            CompositionLocalProvider(LocalContentColor provides ink) {
                PluginIcon(app, glyph, tab.icon, null, Modifier.size(if (indicator) 17.dp else 23.dp))
            }
            if (determinate) CircularProgressIndicator({ queue.progress.coerceIn(0f, 1f) }, Modifier.size(28.dp), strokeWidth = 2.dp)
            else if (indicator) CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.dp)
        }
        if (labels) Text(tab.title, Modifier.clearAndSetSemantics {}, fontSize = 12.sp, lineHeight = 16.sp,
            maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink)
    }
}
