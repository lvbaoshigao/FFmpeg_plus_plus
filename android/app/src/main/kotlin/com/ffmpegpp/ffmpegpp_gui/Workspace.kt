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
import androidx.compose.foundation.text.TextAutoSize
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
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
    val style = LocalStyle.current
    val capabilities = backdropCapabilities(Build.VERSION.SDK_INT, hardwareAccelerated)
    val useCards = cardBackdropAvailable(style, cardMaterial(), capabilities)
    val useDock = main && style == Appearance.Glass && capabilities.blur
    val source = if (useDock || useCards) {
        val layer = rememberLayerBackdrop()
        val view = LocalView.current
        remember(layer, view, capabilities) { GlassSource(layer, view, capabilities) }
    } else null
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
        LocalGlassBackdrop provides if (useCards) source else null,
    ) {
        UpdatePrompt(app)
        BoxWithConstraints(Modifier.fillMaxSize().background(colors.background).safeDrawingPadding()) {
            val placement = settings.optString("mobileNavPlacement", "auto")
            // safeDrawing includes the IME. Use the window aspect ratio so opening a
            // keyboard in portrait doesn't move the dock and resize the search field.
            val window = LocalWindowInfo.current.containerSize
            val landscape = window.height > 0 && window.width >= window.height * 1.25f
            val rail = main && (placement == "left" || placement == "right" ||
                (placement == "auto" && (maxWidth >= 700.dp || landscape)))
            // Left/right preferences are physical positions. Automatic placement follows reading order.
            val endRail = if (direction == LayoutDirection.Rtl) placement == "left" else placement == "right"
            val labels = !settings.optBoolean("mobileNavHideLabels")
            val density = LocalDensity.current
            val size = when {
                !labels -> 72.dp
                rail -> with(density) { (64.sp.toDp() + 24.dp).coerceIn(88.dp, 132.dp) }
                else -> with(density) { 68.dp + 16.sp.toDp().coerceAtLeast(16.dp) }
            }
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
                endRail -> PaddingValues(end = size)
                else -> PaddingValues(start = size)
            }
            WorkspaceScene(source?.layer, background = { WorkspaceBackdrop(app) }) {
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
                val align = if (!rail) Alignment.BottomCenter else if (endRail) Alignment.CenterEnd else Alignment.CenterStart
                val bounds = if (rail) Modifier.width(size).fillMaxHeight() else Modifier.widthIn(max = 600.dp).fillMaxWidth().height(size)
                Dock(app, destinations, if (useDock) source else null, rail, labels, Modifier.align(align).then(bounds)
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
private fun Dock(app: MobileApp, tabs: List<Destination>, source: GlassSource?,
                 rail: Boolean, labels: Boolean, modifier: Modifier) {
    val style = LocalStyle.current
    val colors = MaterialTheme.colorScheme
    val glass = style == Appearance.Glass
    val settings = app.settings
    val liquid = settings.optBoolean("mobileNavLiquidGlassEnabled", settings.optString("themePreset") != "frosted")
    val shape = RoundedCornerShape(if (glass) 32.dp else 0.dp)
    val surface = if (source != null) {
        val effect = glassEffect(if (liquid) "liquidGlass" else "frosted", source.capabilities)
        val blur = settings.optDouble("glassBlur", 16.0).toFloat().coerceIn(0f, 48f).dp
        val clarity = settings.optDouble("glassClarity", .45).toFloat().coerceIn(0f, 1f)
        val alpha = if (effect == GlassEffect.Liquid) .88f - clarity * .20f else .94f - clarity * .12f
        Modifier.sampleGlass(source, effect, shape, colors.surface.copy(alpha = alpha), blur, 12.dp)
    } else Modifier.background(if (style == Appearance.Material) colors.surfaceContainer else colors.surface, shape)
    val shell = if (glass) Modifier.padding(8.dp).shadow(6.dp, shape, clip = false)
        .border(1.dp, glassRim(colors.surface, colors.primary), shape) else Modifier
    val bar = modifier.then(shell).then(surface).clip(shape).selectableGroup().padding(4.dp)
    if (rail) {
        Column(bar.verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically)) {
            tabs.forEach { TabButton(app, it, labels, Modifier.fillMaxWidth().heightIn(min = 56.dp)) }
        }
    } else {
        BoxWithConstraints(bar) {
            if (glass && tabs.isNotEmpty()) {
                // Animate one highlight, sized from the actual tab slot including the scaled label.
                val index = tabs.indexOfFirst { it.route == app.route }.coerceAtLeast(0)
                val tabWidth = maxWidth / tabs.size
                key(tabWidth) {
                    val offset by animateDpAsState(tabWidth * index,
                        if (LocalMotionDisabled.current) snap() else tween(190), label = "selected glass tab")
                    Box(Modifier.offset(x = offset).width(tabWidth).fillMaxHeight()
                        .background(colors.primaryContainer, RoundedCornerShape(26.dp)))
                }
            }
            Row(Modifier.fillMaxSize(), verticalAlignment = Alignment.CenterVertically) {
                tabs.forEach { TabButton(app, it, labels, Modifier.weight(1f).fillMaxHeight(), sharedIndicator = glass) }
            }
        }
    }
}

@Composable
private fun TabButton(app: MobileApp, tab: Destination, labels: Boolean,
                      modifier: Modifier, sharedIndicator: Boolean = false) {
    val active = app.route == tab.route
    val colors = MaterialTheme.colorScheme
    val style = LocalStyle.current
    val selected = if (style == Appearance.Miuix) colors.surfaceVariant else colors.primaryContainer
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
    val iconSurface = if (material) Modifier.background(fill, CircleShape) else Modifier
    Column(modifier.background(if (material || sharedIndicator) Color.Transparent else fill, RoundedCornerShape(26.dp))
        .selectable(active, role = Role.Tab, onClick = { app.go(tab.route) })
        .semantics(mergeDescendants = true) { contentDescription = name }
        .padding(horizontal = 2.dp, vertical = 4.dp),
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
        if (labels) Text(tab.title, Modifier.clearAndSetSemantics {}, lineHeight = 16.sp,
            autoSize = TextAutoSize.StepBased(minFontSize = 10.sp, maxFontSize = 12.sp, stepSize = .5.sp),
            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
            maxLines = 1, overflow = TextOverflow.Ellipsis, color = ink)
    }
}
