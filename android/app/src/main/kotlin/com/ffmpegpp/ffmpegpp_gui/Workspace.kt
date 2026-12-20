package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import kotlinx.coroutines.CancellationException

private data class Destination(val route: String, val icon: ImageVector, val title: String)
internal data class WorkspacePageState(val route: String, val itemId: String) {
    val saveableKey: String get() = if (route in mainPages) route else "$route/$itemId"
    val transitionKey: String get() = route
}

internal fun shouldAnimateRouteTransition(from: WorkspacePageState, to: WorkspacePageState, motionDisabled: Boolean): Boolean {
    if (motionDisabled) return false
    val changesItemBetweenDetailRoutes = from.route !in mainPages && to.route !in mainPages && from.itemId != to.itemId
    return !changesItemBetweenDetailRoutes
}

internal fun predictiveBackProgressForPage(
    outgoingPage: WorkspacePageState?,
    page: WorkspacePageState,
    progress: Float,
): Float = if (outgoingPage?.saveableKey == page.saveableKey) progress.coerceIn(0f, 1f) else 0f

@Composable
internal fun Workspace(app: MobileApp, hardwareAccelerated: Boolean = LocalView.current.isHardwareAccelerated) {
    val colors = MaterialTheme.colorScheme
    if (!app.loaded) {
        Box(Modifier.fillMaxSize().background(colors.background), contentAlignment = Alignment.Center) {
            AppCircularProgressIndicator()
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
    val style = LocalStyle.current
    val cardMaterial = settings.optString("cardMaterial", if (style == Appearance.Glass) "liquidGlass" else "solid")
    val capabilities = backdropCapabilities(Build.VERSION.SDK_INT, hardwareAccelerated)
    val dockBackdrop = main && style == Appearance.Glass && capabilities.blur
    val cardBackdrop = cardBackdropAvailable(style, cardMaterial, capabilities)
    val backdropAvailable = dockBackdrop || cardBackdrop
    val motionDisabled = LocalMotionDisabled.current
    var backProgress by remember { mutableFloatStateOf(0f) }
    var predictiveBackCommitted by remember { mutableStateOf(false) }
    // Hold the gesture transform on this saveable identity until its AnimatedContent exit disposes.
    var predictiveBackOutgoingPage by remember { mutableStateOf<WorkspacePageState?>(null) }
    val predictive = settings.optBoolean("predictiveBack", true)
    BackHandler(enabled = app.route != "project" && !predictive) { app.back() }
    PredictiveBackHandler(enabled = predictiveBackEnabled(app.route, predictive)) { events ->
        var completed = false
        var gesturePage: WorkspacePageState? = null
        try {
            events.collect { event ->
                if (gesturePage == null) {
                    gesturePage = WorkspacePageState(app.route, if (app.route in mainPages) "" else app.activeId)
                    predictiveBackOutgoingPage = gesturePage
                }
                backProgress = if (motionDisabled) 0f else event.progress.coerceIn(0f, 1f)
            }
            if (app.route != "project") {
                predictiveBackOutgoingPage = gesturePage ?: WorkspacePageState(app.route, if (app.route in mainPages) "" else app.activeId)
                predictiveBackCommitted = true
                app.back()
                completed = true
            }
        } catch (_: CancellationException) {
            // Cancellation leaves both route and its saveable state untouched.
        } finally {
            if (!completed) {
                predictiveBackCommitted = false
                predictiveBackOutgoingPage = null
                backProgress = 0f
            }
        }
    }
    LaunchedEffect(app) {
        if (!app.checkedUpdates && settings.optBoolean("autoCheckUpdate", true)) {
            app.checkedUpdates = true
            checkUpdates(app, silent = true)
        }
    }
    val direction = if (settings.optString("language").startsWith("plugin:") && app.plugins.rtl)
        LayoutDirection.Rtl else LocalLayoutDirection.current
    CompositionLocalProvider(
        LocalContentColor provides colors.onBackground,
        LocalLayoutDirection provides direction,
        LocalMotionDisabled provides motionDisabled,
        LocalGlassBackdrop provides if (backdropAvailable) backdrop else null,
    ) {
        UpdatePrompt(app)
        BoxWithConstraints(Modifier.fillMaxSize().background(colors.background).safeDrawingPadding()) {
            val placement = settings.optString("mobileNavPlacement", "auto")
            val rail = main && (placement == "left" || placement == "right" ||
                (placement == "auto" && (maxWidth >= 700.dp || maxWidth >= maxHeight * 1.25f)))
            val right = placement == "right"
            val labels = !settings.optBoolean("mobileNavHideLabels")
            val size = if (labels) 84.dp else 72.dp
            // Only user drags affect the bottom dock. Programmatic scrolling does not hide navigation.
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
                if (motionDisabled) snap() else tween(180), label = "dock height")
            // Keep the page viewport fixed while the dock animates; changing content
            // insets on every frame makes settings/list rows reflow under the gesture.
            val inset = when {
                !main -> PaddingValues(0.dp)
                !rail -> PaddingValues(bottom = size)
                right -> PaddingValues(end = size)
                else -> PaddingValues(start = size)
            }
            WorkspaceScene(if (backdropAvailable) backdrop else null, background = { WorkspaceBackdrop(app) }) {
                val targetPage = WorkspacePageState(app.route, if (app.route in mainPages) "" else app.activeId)
                AnimatedContent(
                    targetState = targetPage,
                    modifier = Modifier.fillMaxSize().padding(inset)
                        .then(if (autoHide) Modifier.nestedScroll(scroll) else Modifier),
                    transitionSpec = {
                        if (!shouldAnimateRouteTransition(initialState, targetState, motionDisabled)) EnterTransition.None togetherWith ExitTransition.None
                        else {
                            val fromBack = app.lastNavigationWasBack
                            val rtl = direction == LayoutDirection.Rtl
                            val enterSign = if (fromBack) { if (rtl) 1 else -1 } else { if (rtl) -1 else 1 }
                            (slideInHorizontally(tween(200)) { it / 8 * enterSign } + fadeIn(tween(180))) togetherWith
                                (slideOutHorizontally(tween(200)) { -it / 8 * enterSign } + fadeOut(tween(140)))
                        }
                    },
                    contentKey = { it.transitionKey },
                    label = "workspace page",
                ) { page ->
                    DisposableEffect(page.saveableKey) {
                        onDispose {
                            if (page.route !in mainPages) holder.removeState(page.saveableKey)
                            if (predictiveBackCommitted && predictiveBackOutgoingPage?.saveableKey == page.saveableKey) {
                                predictiveBackCommitted = false
                                predictiveBackOutgoingPage = null
                                backProgress = 0f
                            }
                        }
                    }
                    val pageProgress = predictiveBackProgressForPage(predictiveBackOutgoingPage, page, backProgress)
                    Box(Modifier.fillMaxSize().graphicsLayer {
                        val progress = pageProgress
                        scaleX = 1f - .05f * progress
                        scaleY = scaleX
                        translationX = this.size.width * .12f * progress * if (direction == LayoutDirection.Rtl) -1f else 1f
                    }) {
                        holder.SaveableStateProvider(page.saveableKey) { Page(app, page.route) }
                    }
                }
            }
            if (main && (rail || dockHeight > 0.dp)) {
                val align = if (!rail) Alignment.BottomCenter else if (right) Alignment.CenterEnd else Alignment.CenterStart
                val bounds = if (rail) Modifier.width(size).fillMaxHeight() else Modifier.widthIn(max = 600.dp).fillMaxWidth().height(size)
                Dock(app, destinations, backdrop, dockBackdrop, rail, labels, Modifier.align(align).then(bounds)
                    .offset(y = if (rail) 0.dp else size - dockHeight))
            }
        }
    }
}

@Composable
internal fun WorkspaceScene(
    backdrop: LayerBackdrop?,
    background: @Composable () -> Unit,
    content: @Composable BoxScope.() -> Unit,
) {
    Box(Modifier.fillMaxSize()) {
        // Consumers must be siblings of the recorded background, never its children.
        // Recording the whole scene includes the consumers in their own sample.
        Box(Modifier.matchParentSize().then(if (backdrop != null) Modifier.layerBackdrop(backdrop) else Modifier)) {
            background()
        }
        content()
    }
}

@Composable
private fun Page(app: MobileApp, route: String) {
    when (route) {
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
    val capabilities = backdropCapabilities(Build.VERSION.SDK_INT, useEffects)
    val liquid = capabilities.liquidGlass && settings.optBoolean("mobileNavLiquidGlassEnabled", settings.optString("themePreset") != "frosted")
    val inset = if (glass) 8.dp else 0.dp
    val shape = RoundedCornerShape(if (glass) 34.dp else 0.dp)
    val surface = if (useEffects) {
        val blurDp = settings.optDouble("glassBlur", 16.0).toFloat().coerceIn(0f, 48f)
        val clarity = settings.optDouble("glassClarity", .45).toFloat().coerceIn(0f, 1f)
        Modifier.drawBackdrop(backdrop = backdrop, shape = { shape }, effects = {
            if (liquid) vibrancy()
            if (blurDp > 0f) blur(blurDp.dp.toPx())
            if (liquid) lens(14.dp.toPx(), 22.dp.toPx(), depthEffect = true, chromaticAberration = true)
        }, onDrawSurface = { drawRect(colors.surface.copy(alpha = .74f - clarity * .30f)) })
    } else Modifier.background(if (style == Appearance.Material) colors.surfaceContainer else colors.surface, shape)
    val bar = modifier.padding(inset).then(surface).clip(shape).selectableGroup().padding(4.dp)
    // Liquid glass cards get a rim-light edge; the dock had none, leaving it looking unfinished next to them.
    val rim = if (liquid) Modifier.border(1.dp, Brush.linearGradient(listOf(Color.White.copy(alpha = .46f),
        colors.outlineVariant.copy(alpha = .22f), colors.primary.copy(alpha = .10f))), shape) else Modifier
    if (rail) {
        Column(bar.then(rim).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically)) {
            tabs.forEach { TabButton(app, it, labels, backdrop, liquid, Modifier.fillMaxWidth().heightIn(min = 56.dp)) }
        }
    } else {
        BoxWithConstraints(bar.then(rim)) {
            val selectedIndex = tabs.indexOfFirst { it.route == app.route }.coerceAtLeast(0)
            val tabWidth = if (tabs.isEmpty()) 0.dp else maxWidth / tabs.size
            val pillOffset by animateDpAsState(tabWidth * selectedIndex,
                if (LocalMotionDisabled.current) snap() else tween(190), label = "selected glass tab")
            if (liquid && tabs.isNotEmpty()) {
                // Keep the dock as the only backdrop shader surface. The selected tab uses
                // the same translucent tint without creating a second sampling layer.
                Box(Modifier.align(Alignment.TopStart).offset(x = pillOffset + 2.dp, y = if (labels) 4.dp else 7.dp)
                    .size(width = (tabWidth - 4.dp).coerceAtLeast(48.dp), height = if (labels) 36.dp else 34.dp)
                    .background(colors.primaryContainer.copy(alpha = .52f), CircleShape))
            }
            Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
                tabs.forEach { TabButton(app, it, labels, backdrop, liquid,
                    Modifier.weight(1f).fillMaxHeight(), sharedIndicator = liquid) }
            }
        }
    }
}

@Composable
private fun TabButton(app: MobileApp, tab: Destination, labels: Boolean, backdrop: LayerBackdrop,
                      liquid: Boolean, modifier: Modifier, sharedIndicator: Boolean = false) {
    val active = app.route == tab.route
    val colors = MaterialTheme.colorScheme
    val style = LocalStyle.current
// Miuix uses a neutral capsule behind the active tab; Material keeps its accent pill.
    val selected = if (style == Appearance.Miuix) colors.surfaceVariant.copy(alpha = .9f) else colors.primaryContainer
    val fill = if (active) selected else Color.Transparent
    val ink = if (!active) colors.onSurfaceVariant else if (style == Appearance.Miuix) colors.primary else colors.onPrimaryContainer
    val queue = if (tab.route == "queue") app.queue else null
    val busy = (queue?.activeCount ?: 0) > 0
    val determinateProgress = queue?.takeIf { it.progressKnown }?.progress
    val determinate = busy && determinateProgress != null
    val busyProgress = if (busy) busyIndicatorProgress(
        determinateProgress = determinateProgress,
        motionDisabled = LocalMotionDisabled.current,
    ) else null
    val name = when {
        determinate -> tab.title + " · " + ((busyProgress ?: 0f) * 100).toInt() + "%"
        busy -> tab.title + app.t(" · 处理中", " · Processing")
        else -> tab.title
    }
    val material = style == Appearance.Material
    val railPill = liquid && active && !sharedIndicator
    val iconSurface = when {
        railPill -> Modifier.background(colors.primaryContainer.copy(alpha = .52f), CircleShape)
        material -> Modifier.background(fill, CircleShape)
        else -> Modifier.background(Color.Transparent, CircleShape)
    }
    Column(modifier.clip(CircleShape).background(if (material || sharedIndicator || railPill) Color.Transparent else fill)
        .selectable(active, role = Role.Tab, onClick = { app.go(tab.route) })
        .semantics(mergeDescendants = true) { contentDescription = name },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Box(Modifier.widthIn(max = 58.dp).fillMaxWidth().height(if (material) 32.dp else 28.dp)
            .then(iconSurface), contentAlignment = Alignment.Center) {
            val glyph = when (tab.route) {
                "project" -> "movie"
                "queue" -> "list-details"
                "library" -> "folders"
                "plugins" -> "layers-intersect"
                else -> "settings"
            }
            CompositionLocalProvider(LocalContentColor provides ink) {
                PluginIcon(app, glyph, tab.icon, null, Modifier.size(if (busy) 17.dp else 23.dp))
            }
            if (busy) {
                val progress = busyProgress
                if (progress == null) CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.dp)
                else CircularProgressIndicator(progress = { progress }, modifier = Modifier.size(28.dp), strokeWidth = 2.dp)
            }
        }
        if (labels) Text(tab.title, Modifier.clearAndSetSemantics {}, fontSize = 12.sp, lineHeight = 16.sp,
            maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink)
    }
}
