package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.activity.BackEventCompat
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
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.backdrops.layerBackdrop
import com.kyant.backdrop.backdrops.rememberLayerBackdrop
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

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

// Read gesture progress while updating the render layer. Reading it in the page
// composition would rebuild the page body for every predictive-back event.
internal fun Modifier.workspaceBackTransform(
    page: WorkspacePageState,
    outgoingPage: () -> WorkspacePageState?,
    progress: () -> Float,
    fromRight: () -> Boolean,
): Modifier = graphicsLayer {
    // The incoming page does not subscribe to progress from the outgoing page.
    val amount = if (outgoingPage()?.saveableKey == page.saveableKey) progress().coerceIn(0f, 1f) else 0f
    scaleX = 1f - .05f * amount
    scaleY = scaleX
    translationX = size.width * .12f * amount * if (fromRight()) -1f else 1f
}

// Gesture cancellation cancels PredictiveBackHandler's coroutine too. Run the
// return animation in the composition scope so it can finish, and let a new
// gesture take over immediately without an old animation resetting its state.
internal class WorkspaceBackMotion(private val scope: CoroutineScope) {
    var outgoingPage by mutableStateOf<WorkspacePageState?>(null)
        private set
    var progress by mutableFloatStateOf(0f)
        private set
    var committed by mutableStateOf(false)
        private set
    var swipeEdge by mutableStateOf<Int?>(null)
        private set
    private var returnAnimation: Job? = null
    private var generation = 0

    fun begin(page: WorkspacePageState, edge: Int?) {
        generation++
        returnAnimation?.cancel()
        returnAnimation = null
        outgoingPage = page
        progress = 0f
        swipeEdge = edge
        committed = false
    }

    fun updateProgress(amount: Float, motionDisabled: Boolean) {
        progress = if (motionDisabled) 0f else amount.coerceIn(0f, 1f)
    }

    fun commit() {
        committed = true
    }

    fun cancel(motionDisabled: Boolean) {
        committed = false
        val currentGeneration = ++generation
        returnAnimation?.cancel()
        if (outgoingPage == null || motionDisabled || progress == 0f) {
            reset()
            return
        }
        returnAnimation = scope.launch {
            animate(progress, 0f, animationSpec = tween(180)) { value, _ ->
                if (generation == currentGeneration) progress = value
            }
            if (generation == currentGeneration) reset()
        }
    }

    fun clearAfterExit(page: WorkspacePageState) {
        if (committed && outgoingPage?.saveableKey == page.saveableKey) reset()
    }

    private fun reset() {
        outgoingPage = null
        progress = 0f
        committed = false
        swipeEdge = null
    }
}

@Composable
internal fun rememberDockMounted(visibility: State<Float>): State<Boolean> =
    remember(visibility) { derivedStateOf { visibility.value > 0f } }

@Composable
internal fun rememberWorkspaceSource(capabilities: BackdropCapabilities): GlassSource {
    val layer = rememberLayerBackdrop()
    val view = LocalView.current
    return remember(layer, view, capabilities) { GlassSource(layer, view, capabilities) }
}

private val LocalDockClearance = compositionLocalOf { 0.dp }

// Let rows pass behind the floating dock. Only the end of the scroll range
// needs space for the dock, the system gesture area and the page's own margin.
@Composable
internal fun workspaceListPadding(horizontal: Dp = 16.dp, top: Dp = horizontal, bottom: Dp = top) =
    PaddingValues(start = horizontal, top = top, end = horizontal, bottom = bottom + LocalDockClearance.current)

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
    val destinations = mobileDestinations(app).filter { mobileNavVisible(settings, it.route) }
    val main = app.route in mainPages
    val holder = rememberSaveableStateHolder()
    val style = LocalStyle.current
    val capabilities = backdropCapabilities(Build.VERSION.SDK_INT, hardwareAccelerated)
    val useGlass = style == Appearance.Glass && capabilities.blur
    val recordPage = useGlass && (main || app.route == "detail" || app.route == "logs")
    val source = if (useGlass) rememberWorkspaceSource(capabilities) else null
    // The dock is a sibling of this second layer. It refracts scrolling cards
    // without recording its own lens or feeding it back into the cards.
    val dockSource = if (recordPage) rememberWorkspaceSource(capabilities) else null
    val motionDisabled = LocalMotionDisabled.current
    val view = LocalView.current
    val menuHost = remember(view) { FloatingMenuHost(view) }
    val motionScope = rememberCoroutineScope()
    val backMotion = remember(motionScope) { WorkspaceBackMotion(motionScope) }
    val predictive = settings.optBoolean("predictiveBack", true)
    BackHandler(enabled = app.route != "project" && !predictive) { app.back() }
    PredictiveBackHandler(enabled = predictiveBackEnabled(app.route, predictive)) { events ->
        var completed = false
        var gesturePage: WorkspacePageState? = null
        try {
            events.collect { event ->
                if (gesturePage == null) {
                    gesturePage = WorkspacePageState(app.route, if (app.route in mainPages) "" else app.activeId)
                    backMotion.begin(checkNotNull(gesturePage), event.swipeEdge)
                }
                backMotion.updateProgress(event.progress, motionDisabled)
            }
            if (app.route != "project") {
                if (gesturePage == null) {
                    backMotion.begin(WorkspacePageState(app.route, if (app.route in mainPages) "" else app.activeId), null)
                }
                backMotion.commit()
                app.back()
                completed = true
            }
        } catch (_: CancellationException) {
            // Cancellation leaves both route and its saveable state untouched.
        } finally {
            if (!completed) {
                backMotion.cancel(motionDisabled)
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
        LocalGlassBackdrop provides source,
        LocalFloatingMenuHost provides menuHost,
    ) {
        UpdatePrompt(app)
        BoxWithConstraints(Modifier.fillMaxSize().background(colors.background)) {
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
                else -> with(density) { 72.dp + 16.sp.toDp().coerceAtLeast(16.dp) }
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
            val dockVisible = animateFloatAsState(if (hidden) 0f else 1f,
                if (motionDisabled) snap() else tween(180), label = "dock visibility")
            // Only reaching or leaving the hidden endpoint changes composition.
            // Individual animation frames are consumed by the offset lambdas.
            val dockMounted by rememberDockMounted(dockVisible)
            val safe = WindowInsets.safeDrawing
            val floating = main && !rail
            val pageInsets = if (floating) safe.only(WindowInsetsSides.Horizontal + WindowInsetsSides.Top)
                .union(WindowInsets.ime) else safe
            val gestureArea = safe.exclude(WindowInsets.ime).asPaddingValues().calculateBottomPadding()
            // IME space is already removed from the viewport. The remaining bottom
            // inset follows the last item, staying fixed while the dock animates.
            val clearance = if (floating) size + gestureArea else 0.dp
            val modal = if (menuHost.menu?.open == true) Modifier.semantics { hideFromAccessibility() } else Modifier
            val inset = when {
                !rail -> PaddingValues(0.dp)
                endRail -> PaddingValues(end = size)
                else -> PaddingValues(start = size)
            }
            WorkspaceScene(source?.layer, background = { WorkspaceBackdrop(app) }, dockBackdrop = dockSource?.layer) {
                val targetPage = WorkspacePageState(app.route, if (app.route in mainPages) "" else app.activeId)
                AnimatedContent(
                    targetState = targetPage,
                    modifier = Modifier.fillMaxSize().then(modal).windowInsetsPadding(pageInsets).padding(inset)
                        .then(if (autoHide) Modifier.nestedScroll(scroll) else Modifier),
                    transitionSpec = {
                        if (!shouldAnimateRouteTransition(initialState, targetState, motionDisabled)) EnterTransition.None togetherWith ExitTransition.None
                        else {
                            val fromBack = app.lastNavigationWasBack
                            val rtl = direction == LayoutDirection.Rtl
                            val gestureEdge = backMotion.swipeEdge.takeIf {
                                backMotion.committed && backMotion.outgoingPage?.saveableKey == initialState.saveableKey
                            }
                            val backFromRight = gestureEdge?.let { it == BackEventCompat.EDGE_RIGHT } ?: rtl
                            val enterSign = if (fromBack) { if (backFromRight) 1 else -1 } else { if (rtl) -1 else 1 }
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
                            backMotion.clearAfterExit(page)
                        }
                    }
                    Box(Modifier.fillMaxSize().workspaceBackTransform(page,
                        outgoingPage = { backMotion.outgoingPage }, progress = { backMotion.progress },
                        fromRight = { backMotion.swipeEdge == BackEventCompat.EDGE_RIGHT })) {
                        CompositionLocalProvider(LocalDockClearance provides clearance) {
                            holder.SaveableStateProvider(page.saveableKey) { Page(app, page.route) }
                        }
                    }
                }
            }
            if (main && (rail || dockMounted)) {
                val align = if (!rail) Alignment.BottomCenter else if (endRail) Alignment.CenterEnd else Alignment.CenterStart
                val bounds = when {
                    rail && style == Appearance.Glass -> Modifier.width(size).wrapContentHeight()
                    rail -> Modifier.width(size).fillMaxHeight()
                    else -> Modifier.widthIn(max = (destinations.size * 74 + 40).dp).fillMaxWidth().height(size)
                }
                // Without hardware blur, moving text can be read through the dock. Fade the
                // last few rows towards the window edge without intercepting gestures.
                if (floating && style == Appearance.Glass && dockSource == null) {
                    val tint = colors.background
                    Spacer(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(size + gestureArea + 16.dp)
                        .offset { IntOffset(0, ((size + gestureArea + 16.dp) * (1f - dockVisible.value)).roundToPx()) }
                        .background(Brush.verticalGradient(
                            0f to tint.copy(alpha = 0f), .42f to tint.copy(alpha = .47f),
                            .84f to tint.copy(alpha = .82f), 1f to tint.copy(alpha = .92f),
                        )))
                }
                Dock(app, destinations, dockSource, rail, labels, Modifier.align(align).then(modal).safeDrawingPadding().then(bounds)
                    .offset { IntOffset(0, if (rail) 0 else ((size + gestureArea) * (1f - dockVisible.value)).roundToPx()) })
            }
            FloatingMenuLayer(dockSource)
        }
    }
}

@Composable
internal fun WorkspaceScene(
    backdrop: LayerBackdrop?,
    background: @Composable () -> Unit,
    dockBackdrop: LayerBackdrop? = null,
    content: @Composable BoxScope.() -> Unit,
) {
    Box(Modifier.fillMaxSize().then(if (dockBackdrop != null) Modifier.layerBackdrop(dockBackdrop) else Modifier)) {
        // Cards only sample the wallpaper. The dock samples the composed page.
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
internal fun Dock(app: MobileApp, tabs: List<MobileDestination>, source: GlassSource?,
                 rail: Boolean, labels: Boolean, modifier: Modifier,
                 route: String = app.route, onSelect: (String) -> Unit = { app.go(it) }) {
    val style = LocalStyle.current
    val colors = MaterialTheme.colorScheme
    val glass = style == Appearance.Glass
    val settings = app.settings
    val liquid = glass && settings.optBoolean("mobileNavLiquidGlassEnabled", settings.optString("themePreset") != "frosted")
    if (!rail) {
        key(tabs.map { it.route }, style, liquid, LocalLayoutDirection.current) {
            FloatingBottomDock(app, tabs, source, labels, modifier, route, onSelect, liquid)
        }
        return
    }
    val shape = RoundedCornerShape(if (glass) 34.dp else 0.dp)
    val surface = if (source != null) {
        val effect = glassEffect(if (liquid) "liquidGlass" else "frosted", source.capabilities)
        val blur = settings.glassValue("glassBlur", 16f, 48f).dp
        val clarity = settings.glassValue("glassClarity", .45f, 1f)
        val alpha = if (effect == GlassEffect.Liquid) .76f - clarity * .23f else .90f - clarity * .14f
        Modifier.sampleGlass(source, effect, shape, colors.surface.copy(alpha = alpha), blur, 12.dp)
    } else if (glass) Modifier.glassFallback(colors, shape, liquid)
    else Modifier.background(colors.surfaceContainer, shape)
    val shell = if (glass) Modifier.padding(8.dp).shadow(6.dp, shape, clip = false)
        .border(1.dp, glassRim(colors.surface, colors.primary), shape) else Modifier
    val bar = modifier.then(shell).then(surface).clip(shape).selectableGroup().padding(4.dp)
    Column(bar.verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterVertically)) {
        tabs.forEach { TabButton(app, it, labels, Modifier.fillMaxWidth().heightIn(min = 56.dp), route == it.route, onSelect) }
    }
}

internal fun glassTabAt(x: Float, width: Int, count: Int, rtl: Boolean): Int {
    if (width <= 0 || count <= 0 || !x.isFinite()) return -1
    val physical = (x / width * count).toInt().coerceIn(0, count - 1)
    return if (rtl) count - 1 - physical else physical
}

@Composable
internal fun TabButton(app: MobileApp, tab: MobileDestination, labels: Boolean,
                      modifier: Modifier, active: Boolean, onSelect: (String) -> Unit,
                      motion: DockMotion? = null, index: Int = 0) {
    val colors = MaterialTheme.colorScheme
    val style = LocalStyle.current
    val dual = style == Appearance.Material && app.settings.optBoolean("useMonetPair")
    val fill = if (!active) Color.Transparent else if (dual) colors.secondaryContainer else colors.primaryContainer
    val glass = style == Appearance.Glass
    val highlighted = if (motion == null) active else remember(motion, index) {
        derivedStateOf { motion.emphasis(index) >= .5f }
    }.value
    val ink = when {
        glass && !highlighted -> colors.onSurface
        !highlighted -> colors.onSurfaceVariant
        glass -> colors.primary
        dual -> colors.onSecondaryContainer
        else -> colors.onPrimaryContainer
    }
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
    // The rail highlights only the icon. Floating tabs share a sliding background.
    val iconSurface = if (material && motion == null) Modifier.background(fill, CircleShape) else Modifier
    // Shape the highlight only. The whole cell remains an accessible tap target.
    val target = if (glass && active && motion == null) modifier.glassPill(colors) else modifier
    val item = if (glass && motion != null) target.dockSelectable(active) { onSelect(tab.route) }
        else target.rowSelectable(active, role = Role.Tab, shape = CircleShape) { onSelect(tab.route) }
    Column(item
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
            val icon = Modifier.size(if (busy) 17.dp else if (glass) 25.dp else 23.dp).graphicsLayer {
                val lift = motion?.lift(index) ?: 0f
                scaleX = 1f + .17f * lift
                scaleY = scaleX
                translationY = -1.6.dp.toPx() * lift
            }
            if (glass && app.plugins.icon(glyph) == null) {
                GlassDockIcon(tab.route, ink, { motion?.emphasis(index) ?: if (active) 1f else 0f },
                    { motion?.lift(index) ?: 0f }, icon)
            } else CompositionLocalProvider(LocalContentColor provides ink) {
                PluginIcon(app, glyph, tab.icon, null, icon)
            }
            if (busy) {
                val progress = busyProgress
                if (progress == null) CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.dp)
                else CircularProgressIndicator(progress = { progress }, modifier = Modifier.size(28.dp), strokeWidth = 2.dp)
            }
        }
        if (labels) {
            // Keep the user's scale where it fits. On narrow five-tab docks even
            // 10sp at the largest scale would abbreviate every English label.
            val minimum = with(LocalDensity.current) { 11.dp.toSp().value.coerceAtMost(10f).sp }
            Text(tab.title, Modifier.clearAndSetSemantics {}, lineHeight = 16.sp,
                autoSize = TextAutoSize.StepBased(minFontSize = minimum, maxFontSize = 12.sp, stepSize = .5.sp),
                fontWeight = if (highlighted) FontWeight.SemiBold else if (glass) FontWeight.Medium else FontWeight.Normal,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
                color = if (material && active && motion == null) colors.onSurface else ink)
        }
    }
}
