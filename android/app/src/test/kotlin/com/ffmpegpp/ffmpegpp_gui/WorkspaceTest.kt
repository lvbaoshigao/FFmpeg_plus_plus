package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import kotlinx.coroutines.async
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w390dp-h844dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class WorkspaceTest {
    @get:Rule val compose = createComposeRule()

    private lateinit var rootView: View

    private fun launch(
        hardwareAccelerated: Boolean = false,
        content: (@Composable (MobileApp) -> Unit)? = null,
    ): MobileApp {
        val app = compose.runOnUiThread {
            val context = RuntimeEnvironment.getApplication()
            // Unlike PackageManager on a device, Robolectric leaves this field unset.
            context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
            // The actual JNI transport runs in NativeBackendTest, outside the Robolectric classloader.
            MobileApp(context) { throw UnsatisfiedLinkError("No Android ABI in host renderer") }
        }
        compose.waitUntil(15_000) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            app.loaded
        }
        compose.runOnUiThread { app.put("autoCheckUpdate", false); app.put("language", "zh") }
        compose.setContent {
            rootView = LocalView.current
            if (content == null) MobileTheme(app) { Workspace(app, hardwareAccelerated = hardwareAccelerated) }
            else content(app)
        }
        return app
    }

    private fun capture(name: String, dialog: View? = null, bottomPixels: Int? = null, topPixels: Int? = null) {
        val output = File("build/reports/ui", name + ".png")
        checkNotNull(output.parentFile).mkdirs()
        // PixelCopy waits for a system compositor frame that the host JVM never emits.
        val bitmap = compose.runOnIdle {
            Bitmap.createBitmap(rootView.width, topPixels ?: bottomPixels ?: rootView.height, Bitmap.Config.ARGB_8888).also {
                val canvas = Canvas(it)
                if (bottomPixels != null) canvas.translate(0f, (it.height - rootView.height).toFloat())
                rootView.draw(canvas)
                // Robolectric renders dialog windows independently of their parent activity.
                if (dialog != null) {
                    check(dialog !== rootView && dialog.width > 0 && dialog.height > 0)
                    val window = dialog.rootView.layoutParams as? android.view.WindowManager.LayoutParams
                    canvas.drawARGB(((window?.dimAmount ?: .32f) * 255).toInt(), 0, 0, 0)
                    canvas.translate((it.width - dialog.width) / 2f, (it.height - dialog.height) / 2f)
                    dialog.draw(canvas)
                }
            }
        }
        assertTrue("Expected a populated screen: $name", (0 until bitmap.height step 6).any { y ->
            (0 until bitmap.width step 6).any { x -> bitmap.getPixel(x, y) != bitmap.getPixel(0, 0) }
        })
        output.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        bitmap.recycle()
    }

    @Test fun mcpListsToolsAndHonorsProjectPermissions() {
        val app = launch()
        fun rpc(method: String, params: JSONObject = JSONObject()): JSONObject {
            val request = JSONObject().put("jsonrpc", "2.0").put("id", 42)
                .put("method", method).put("params", params)
            val result = app.scope.async { checkNotNull(app.mcp.rpc(request)) }
            compose.waitUntil(10_000) {
                org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
                result.isCompleted
            }
            return kotlinx.coroutines.runBlocking { result.await() }
        }
        val names = rpc("tools/list").getJSONObject("result").getJSONArray("tools").objects().map { it.getString("name") }
        assertTrue(names.containsAll(listOf("add_node", "cancel_tasks", "list_tasks", "probe_video")))
        assertEquals(names.size, names.toSet().size)
        compose.runOnIdle {
            app.media.add(MediaItem("clip", "demo.mp4", "Demo", "video"))
            app.put("mcpAllowWrite", false)
            app.put("mcpAllowFsAccess", false)
        }
        val read = JSONObject().put("uri", "videos://loaded")
        assertEquals(-32002, rpc("resources/read", read).getJSONObject("error").getInt("code"))
        val cancel = JSONObject().put("name", "cancel_tasks")
        assertTrue(rpc("tools/call", cancel).getJSONObject("result").getBoolean("isError"))
        compose.runOnIdle { app.put("mcpAllowFsAccess", true) }
        val content = rpc("resources/read", read).getJSONObject("result").getJSONArray("contents")
        val media = JSONArray(content.getJSONObject(0).getString("text"))
        assertEquals("clip", media.getJSONObject(0).getString("id"))
    }

    @Test fun acceleratedGlassNavigationOpensLibraryAndSettings() {
        // Exercise the accelerated composition path. RuntimeShader pixels still need a
        // real GPU/device; capturing this path with a software Canvas is unsupported.
        val app = launch(hardwareAccelerated = true)
        compose.onNodeWithContentDescription("配置库").performClick()
        compose.waitForIdle()
        compose.onNodeWithContentDescription("配置库").assertIsSelected()
        compose.runOnUiThread { assertEquals("library", app.route) }
        compose.onNodeWithContentDescription("设置").performClick()
        compose.waitForIdle()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        compose.onNodeWithContentDescription("搜索设置").assertExists()
        compose.runOnUiThread { assertEquals("settings", app.route) }
    }

    @Test fun creditsShowSeparateProjectAndThirdPartyLicensesOffline() {
        val app = launch()
        compose.runOnIdle { app.put("disableAnimations", true); app.go("credits") }
        compose.onNodeWithText("许可证与声明").performClick()
        fun openDocument(label: String, text: String) {
            compose.onNodeWithText(label).performScrollTo().performClick()
            compose.waitUntil(5000) {
                compose.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithText(text, substring = true).assertIsDisplayed()
        }
        openDocument("FFmpeg++ · MITNC-1.1", "LicenseRef-MITNC-1.1")
        compose.onNodeWithText("返回").performClick()
        openDocument("miniz", "Rich Geldreich")
        compose.onNodeWithText("关闭").performClick()
        compose.onNodeWithText("引用与鸣谢").assertIsDisplayed()
    }

    @Test fun cleanupProtectsProjectFilesWhenContainerSettingsCannotBeRead() {
        val settings = File(RuntimeEnvironment.getApplication().filesDir, "mobile_settings.json")
        settings.writeText("{broken")
        val app = launch { state -> MobileTheme(state) { StorageCleanup(state) } }
        assertFalse(app.projectReferencesReadable)
        compose.onNodeWithText("无法读取项目或容器引用，已暂停清理。").assertIsDisplayed()
        compose.onNodeWithText("清理").assertDoesNotExist()
        assertEquals("{broken", settings.readText())
    }

    @Test fun navigationPreferencesKeepRequiredTabsAndRespectPluginAvailability() {
        val app = launch()
        compose.runOnIdle { app.put("disableAnimations", true) }
        compose.onNodeWithContentDescription("设置").performClick()
        // A partially visible row under the floating dock is still in the list viewport.
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(SettingsGroup.Layout.ordinal)
        compose.onNodeWithText("导航布局").performClick()
        fun option(title: String) = compose.onNode(hasText(title) and isToggleable())
        option("项目").assertIsOn().assertIsNotEnabled()
        option("设置").assertIsOn().assertIsNotEnabled()
        option("插件").assertIsOff().assertIsNotEnabled()
        option("队列").assertIsOn().performClick().assertIsOff()
        compose.onNodeWithContentDescription("队列").assertDoesNotExist()
        option("配置库").assertIsOn()
        compose.onNodeWithContentDescription("配置库").assertIsDisplayed()
        capture("navigation-items")
        option("配置库").performClick().assertIsOff()
        compose.onNodeWithContentDescription("配置库").assertDoesNotExist()
        val project = compose.onNodeWithContentDescription("项目")
        val settings = compose.onNodeWithContentDescription("设置")
        project.assertIsDisplayed().assertWidthIsAtLeast(48.dp)
        settings.assertIsSelected()
        assertTrue(project.fetchSemanticsNode().boundsInRoot.width <= with(compose.density) { 80.dp.toPx() })
        compose.runOnIdle { app.put("pluginsEnabled", true) }
        option("插件").assertIsOn().performClick().assertIsOff()
        compose.onNodeWithContentDescription("插件").assertDoesNotExist()
        compose.runOnIdle { app.put("pluginsEnabled", false) }
        option("插件").assertIsNotEnabled()
        compose.runOnIdle { app.put("pluginsEnabled", true) }
        option("插件").assertIsOff().performClick().assertIsOn()
        compose.onNodeWithContentDescription("插件").assertExists()
        // A workflow can still open a hidden page. Its route must not select another tab.
        compose.runOnIdle { app.go("queue") }
        project.assertIsNotSelected()
        settings.assertIsNotSelected()
        project.performClick().assertIsSelected()
        compose.runOnIdle { assertEquals("project", app.route) }
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun queueSummaryAndPageShortcutsCoexistOnSmallScreens() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("fontSize", 22)
            val item = MediaItem("clip", "lake.mp4", "湖畔日出.mp4", "video")
            (app.queue.tasks as MutableList<QueueTask>).add(QueueTask("job", item, QueueStatus.WAITING))
            app.go("queue")
        }
        fun send(key: String, shift: Boolean = false) {
            compose.runOnIdle {
                val keys = if (shift) setOf("CONTROL", "SHIFT", key) else setOf("CONTROL", key)
                val spec = checkNotNull(shortcutAction(app.route, null, keys))
                assertTrue(app.pageShortcuts.tryEmit(spec))
            }
            compose.waitForIdle()
        }
        val metrics = listOf("CPU", "内存", "GPU").map { label ->
            compose.onNodeWithText(label, substring = true, useUnmergedTree = true).assertIsDisplayed()
                .fetchSemanticsNode().boundsInRoot
        }
        assertTrue(metrics.zipWithNext().all { (a, b) -> a.right <= b.left })
        capture("queue-summary")
        send("X", shift = true)
        compose.onNodeWithText("停止全部任务？").assertIsDisplayed()
        compose.onNodeWithText("取消").performClick()
        send("M")
        compose.onNodeWithText("系统监控").assertIsDisplayed()
        send("M")
        compose.onNodeWithText("系统监控").assertDoesNotExist()
        compose.runOnIdle { app.go("library") }
        send("F")
        compose.onNodeWithText("搜索名称或介绍").assertIsDisplayed()
        compose.runOnIdle { app.go("project") }
        send("F")
        compose.onNodeWithText("搜索文件和容器").assertIsDisplayed()
    }

    @Test fun shortcutsPageShowsBindingsByContext() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.go("keys")
        }
        compose.onNodeWithText("转到配置库").assertIsDisplayed()
        val list = compose.onNode(hasScrollToIndexAction())
        list.performScrollToIndex(ShortcutContext.Queue.ordinal)
        compose.onNodeWithText("暂停或继续全部任务").assertIsDisplayed()
        compose.onNodeWithText("显示或隐藏系统监控").assertIsDisplayed()
        capture("shortcuts-queue")
        list.performScrollToIndex(ShortcutContext.Canvas.ordinal)
        compose.onNodeWithText("自动布局").assertIsDisplayed()
    }

    @Test fun monetDockFloatsAboveProjectsAndTracksOnlyVisibleTabs() {
        val app = launch()
        compose.runOnIdle {
            app.putSettings(navigationPresetValues("material"))
            app.put("disableAnimations", true)
            app.put("useDynamicColor", false)
            app.put("themeColor", 0xff006a61L)
            app.put("useThemeColor", true)
            app.put("mobileNavLiquidGlassEnabled", false)
            app.put("mobileNavShowQueue", false)
            val clip = MediaItem("clip", File(app.context.cacheDir, "lake.mp4").path, "湖畔日出.mp4", "video",
                JSONObject().put("resolution", "3840×2160").put("duration", 83).put("size_mb", 418))
            app.media.add(clip)
            app.media.add(MediaItem("waves", File(app.context.cacheDir, "waves.wav").path, "潮汐环境音.wav", "audio",
                JSONObject().put("duration", 57).put("size_mb", 11)))
            app.media.add(MediaItem("cover", File(app.context.cacheDir, "cover.jpg").path, "封面.jpg", "image",
                JSONObject().put("resolution", "1920×1080").put("size_mb", 2)))
            (app.queue.tasks as MutableList<QueueTask>).add(QueueTask("job", clip, QueueStatus.RUNNING,
                progress = .42f, known = true))
        }
        val project = compose.onNodeWithContentDescription("项目")
        val settings = compose.onNodeWithContentDescription("设置")
        val screen = compose.onRoot()
        val bounds = screen.fetchSemanticsNode().boundsInRoot
        val first = project.assertIsSelected().fetchSemanticsNode().boundsInRoot
        val last = settings.assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue(first.left - bounds.left >= with(compose.density) { 20.dp.toPx() })
        assertEquals(first.left - bounds.left, bounds.right - last.right, 1f)
        val bottomGap = bounds.bottom - last.bottom
        assertTrue("The dock must retain a small floating inset",
            bottomGap >= with(compose.density) { 4.dp.toPx() } &&
                bottomGap <= with(compose.density) { 8.dp.toPx() })
        compose.onNodeWithContentDescription("队列 · 42%").assertDoesNotExist()
        compose.onNodeWithContentDescription("队列").assertDoesNotExist()
        compose.onNodeWithContentDescription("任务进度").assertIsDisplayed().assert(hasStateDescription("处理中 · 42%"))
        for (mode in listOf("light", "dark")) {
            compose.runOnIdle { app.put("colorMode", mode) }
            capture(if (mode == "light") "monet-project" else "monet-project-dark")
        }
        screen.performTouchInput { down(first.center); moveTo(last.center) }
        project.assertIsSelected()
        screen.performTouchInput { cancel() }
        project.assertIsSelected()
        screen.performTouchInput { swipe(first.center, last.center, 250) }
        settings.assertIsSelected()
        compose.runOnIdle { app.put("mobileNavShowConfigLibrary", false) }
        assertTrue(project.fetchSemanticsNode().boundsInRoot.left > first.left)
        project.performClick().assertIsSelected()
    }

    @Test fun monetCardPressKeepsItsHitAreaAndCancelsWithoutOpeningTheItem() {
        val app = launch()
        compose.runOnIdle {
            app.putSettings(navigationPresetValues("material") + mapOf("disableAnimations" to false,
                "colorMode" to "light", "useDynamicColor" to false, "themeColor" to 0xff006a61L,
                "useThemeColor" to true))
            app.media.add(MediaItem("lake", "lake.mp4", "湖畔日出.mp4", "video",
                JSONObject().put("resolution", "3840×2160").put("duration", 83).put("size_mb", 418)))
            app.media.add(MediaItem("shore", "shore.wav", "海岸环境音.wav", "audio"))
        }
        val card = compose.onNodeWithText("湖畔日出.mp4").assertIsDisplayed()
        val bounds = card.fetchSemanticsNode().boundsInRoot
        fun sample(x: Float, y: Float) = compose.runOnIdle {
            val pixel = Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(pixel)
            canvas.translate(-(bounds.left + x).toInt().toFloat(), -(bounds.top + y).toInt().toFloat())
            rootView.draw(canvas)
            pixel.getPixel(0, 0).also { pixel.recycle() }
        }
        val corner = sample(2f, 2f)
        val interior = sample(bounds.width * .8f, bounds.height * .62f)
        val clock = compose.mainClock
        val record = System.getenv("FFPP_CAPTURE_MENU_MOTION") == "1"
        val strip = with(compose.density) { 380.dp.roundToPx() }
        var frame = 0
        fun advance(count: Int) {
            if (!record) return clock.advanceTimeBy(32L * count)
            repeat(count) {
                clock.advanceTimeBy(32L)
                capture("monet-motion/" + (frame++).toString().padStart(3, '0'), topPixels = strip)
            }
        }
        clock.autoAdvance = false
        try {
            advance(3)
            card.performTouchInput { down(androidx.compose.ui.geometry.Offset(width * .38f, height * .28f)) }
            advance(10)
            assertEquals(bounds, card.fetchSemanticsNode().boundsInRoot)
            assertEquals("Ripple must stay inside rounded corners", corner, sample(2f, 2f))
            assertNotEquals("Press must tint the card", interior, sample(bounds.width * .8f, bounds.height * .62f))
            card.performTouchInput { cancel() }
            advance(13)
            assertEquals("Cancelled press must fade", interior, sample(bounds.width * .8f, bounds.height * .62f))
        } finally {
            clock.autoAdvance = true
        }
        compose.runOnIdle { assertEquals("project", app.route) }
        compose.onNodeWithContentDescription("编辑 · 湖畔日出.mp4").assertIsDisplayed()
    }

    @Test fun glassDockDragPreviewsThenCommitsOnlyVisibleItems() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("mobileNavShowQueue", false)
            app.put("mobileNavShowConfigLibrary", false)
            app.put("mobileNavLiquidGlassEnabled", true)
        }
        val project = compose.onNodeWithContentDescription("项目")
        val settings = compose.onNodeWithContentDescription("设置")
        val start = project.assertIsSelected().fetchSemanticsNode().boundsInRoot.center
        val end = settings.fetchSemanticsNode().boundsInRoot.center
        compose.onRoot().performTouchInput { down(start); moveTo(end) }
        project.assertIsSelected()
        compose.onRoot().performTouchInput { cancel() }
        project.assertIsSelected()
        compose.onRoot().performTouchInput { swipe(start, end, 300) }
        settings.assertIsSelected()
        compose.runOnIdle { assertEquals("settings", app.route) }
    }

    @Test fun animatedGlassDockTracksTouchAndCommitsOnlyOnRelease() =
        checkDockMotion("light", showPlugins = true)

    @Test fun darkGlassDockSettlesAtTheLastVisibleTab() =
        checkDockMotion("dark", showPlugins = false)

    private fun checkDockMotion(mode: String, showPlugins: Boolean) {
        val app = launch()
        compose.runOnIdle {
            app.put("colorMode", mode)
            app.put("mobileNavLiquidGlassEnabled", true)
            app.put("disableAnimations", false)
            app.put("pluginsEnabled", showPlugins)
        }
        val project = compose.onNodeWithContentDescription("项目")
        val settings = compose.onNodeWithContentDescription("设置")
        val start = project.assertIsSelected().fetchSemanticsNode().boundsInRoot.center
        val target = settings.fetchSemanticsNode().boundsInRoot
        // Release slightly off centre so the indicator must settle into its final position.
        val end = target.center.copy(x = target.center.x + target.width * .23f)
        val screen = compose.onRoot()
        screen.performTouchInput { down(start); moveTo(end) }
        screen.performTouchInput { cancel() }
        project.assertIsSelected()

        // Set FFPP_CAPTURE_DOCK_MOTION=1 to export a frame every 32 ms. Only allocate
        // the bottom strip of the real workspace, with room for the overshooting lens.
        val record = System.getenv("FFPP_CAPTURE_DOCK_MOTION") == "1"
        val folder = if (mode == "dark") "motion-dark/" else "motion/"
        val strip = with(compose.density) { 132.dp.roundToPx() }
        val clock = compose.mainClock
        var frame = 0
        fun advance(frames: Int) {
            if (!record) return clock.advanceTimeBy(frames * 32L)
            repeat(frames) {
                clock.advanceTimeBy(32L)
                capture(folder + (frame++).toString().padStart(3, '0'), bottomPixels = strip)
            }
        }
        clock.autoAdvance = false
        try {
            advance(1)
            screen.performTouchInput { down(start) }
            advance(6)
            val steps = if (record) 18 else 4
            for (i in 1..steps) {
                val t = i.toFloat() / steps
                val position = start + (end - start) * (t * t * (3f - 2f * t))
                screen.performTouchInput { moveTo(position, delayMillis = 0L) }
                advance(1)
            }
            project.assertIsSelected()
            settings.assertIsNotSelected()
            compose.runOnIdle { assertEquals("project", app.route) }
            screen.performTouchInput { up() }
            advance(16)
            settings.assertIsSelected()
            compose.runOnIdle { assertEquals("settings", app.route) }
            // Return by tapping instead of dragging. The two gestures must agree.
            screen.performTouchInput { down(start) }
            advance(3)
            screen.performTouchInput { up() }
            advance(18)
        } finally {
            clock.autoAdvance = true
        }
        project.assertIsSelected()
        compose.runOnIdle { assertEquals("project", app.route) }
    }

    private fun captureProgressDialog(name: String) {
        val surface = compose.onNodeWithTag("project-progress-dialog", useUnmergedTree = true)
            .assertIsDisplayed().fetchSemanticsNode()
        val maximumWidth = rootView.width - with(compose.density) { 40.dp.toPx() }
        assertTrue("The summary needs at least 20dp of margin on each side", surface.boundsInRoot.width <= maximumWidth)
        assertTrue("Transparent margins should be outside the dialog window",
            (surface.root as ViewRootForTest).view.width <= maximumWidth)
        capture(name, (surface.root as ViewRootForTest).view)
    }

    @Test fun animatedGlassMenuExpandsSectionsAndRetractsOnOutsideTap() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", false)
            app.put("colorMode", "dark")
            app.media.add(MediaItem("lake", "lake.mp4", "湖畔日出.mp4", "video",
                JSONObject().put("resolution", "3840×2160").put("duration", 83).put("size_mb", 418)))
            app.media.add(MediaItem("shore", "shore.wav", "海岸环境音.wav", "audio"))
        }
        val button = compose.onNodeWithContentDescription("项目操作")
        val anchor = button.fetchSemanticsNode().boundsInRoot
        val section = compose.onNodeWithText("新建容器")
        val child = compose.onNodeWithText("新建空容器")
        val clock = compose.mainClock
        val record = System.getenv("FFPP_CAPTURE_MENU_MOTION") == "1"
        val strip = with(compose.density) { 480.dp.roundToPx() }
        var frame = 0
        fun advance(count: Int) {
            // AnimatedVisibility needs layout between ticks to measure the newly
            // inserted section. Capturing a frame also waits for that layout.
            repeat(count) {
                clock.advanceTimeBy(32L)
                if (record) capture("menu-motion/" + (frame++).toString().padStart(3, '0'), topPixels = strip)
                else compose.waitForIdle()
            }
        }
        clock.autoAdvance = false
        try {
            advance(3)
            button.performTouchInput { click() }
            advance(16)
            val row = section.assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            assertTrue(row.right <= anchor.right && row.top >= anchor.bottom)
            child.assertDoesNotExist()
            section.performTouchInput { click() }
            advance(12)
            child.assertIsDisplayed()
            capture("glass-menu")
            section.performTouchInput { click() }
            advance(10)
            child.assertDoesNotExist()
            compose.onRoot().performTouchInput { click(bottomLeft + androidx.compose.ui.geometry.Offset(18f, -18f)) }
            advance(12)
        } finally {
            clock.autoAdvance = true
        }
        section.assertDoesNotExist()
        compose.runOnIdle { assertEquals("project", app.route) }
    }

    @OptIn(ExperimentalTestApi::class)
    @Test fun reducedMotionMenuSupportsDragSelectionCancelAndEscape() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.media.add(MediaItem("lake", "lake.mp4", "湖畔日出.mp4", "video"))
        }
        val button = compose.onNodeWithContentDescription("项目操作")
        val from = button.fetchSemanticsNode().boundsInRoot.center
        button.performClick()
        val all = compose.onNodeWithText("全选")
        val to = all.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.center
        compose.onRoot().performKeyInput { pressKey(androidx.compose.ui.input.key.Key.Escape) }
        all.assertDoesNotExist()
        val screen = compose.onRoot()
        screen.performTouchInput { down(from); moveTo(to) }
        all.assertIsDisplayed()
        screen.performTouchInput { cancel() }
        all.assertDoesNotExist()
        screen.performTouchInput { down(from); moveTo(to) }
        all.assertIsDisplayed()
        screen.performTouchInput { up() }
        compose.onNodeWithText("已选 1 项").assertIsDisplayed()
        all.assertDoesNotExist()
    }

    @Test @Config(qualifiers = "w320dp-h340dp-mdpi")
    fun shortGlassMenuScrollsWithoutTriggeringBackgroundActions() {
        val app = launch()
        compose.runOnIdle { app.put("disableAnimations", true); app.put("fontSize", 22) }
        compose.onNodeWithContentDescription("项目操作").performClick()
        compose.onNodeWithText("全选").assertIsNotEnabled()
        compose.onNodeWithText("新建容器").performClick()
        compose.onNodeWithText("清空项目").performScrollTo().assertIsDisplayed().assertIsNotEnabled()
        compose.onNodeWithText("新建空容器").performScrollTo().performClick()
        compose.onNodeWithText("新建空容器").assertDoesNotExist()
        compose.onNode(hasSetTextAction() and hasText("容器 1")).assertIsDisplayed()
        compose.onNodeWithText("保存").assertIsEnabled()
    }

    @Test fun glassSearchYieldsToSelectionAndRestoresTheQuery() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.media.add(MediaItem("lake", "lake.mp4", "湖畔.mp4", "video"))
            app.media.add(MediaItem("wind", "wind.wav", "海风.wav", "audio"))
        }
        compose.onNodeWithContentDescription("搜索文件和容器").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("湖")
        compose.onNodeWithText("湖畔.mp4").performTouchInput { longClick() }
        compose.onNodeWithText("已选 1 项").assertIsDisplayed()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        compose.onNodeWithContentDescription("返回").performClick()
        compose.onNode(hasSetTextAction()).assertTextContains("湖")
        compose.onNodeWithText("海风.wav").assertDoesNotExist()
        compose.onNodeWithContentDescription("关闭搜索").performClick()
        compose.onNodeWithText("海风.wav").assertIsDisplayed()
    }

    @Test fun hiddenQueueShowsReadOnlyProgressOnlyWhileTasksAreActive() {
        val app = launch()
        val item = MediaItem("private-id", "/private/input.mp4", "private-file.mp4", "video")
        val running = QueueTask("private-job", item, QueueStatus.RUNNING, progress = .42f, known = true,
            command = "private-command", logs = listOf("private-log"), message = "private-message")
        // Drive immutable worker snapshots without starting FFmpeg or an Android foreground service.
        val rows = compose.runOnIdle { app.queue.tasks as MutableList<QueueTask> }
        val pill = compose.onNodeWithContentDescription("任务进度")
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.media.add(MediaItem("clip", "lake.mp4", "湖畔日出.mp4", "video"))
            app.media.add(MediaItem("sound", "sound.wav", "环境音.wav", "audio"))
            rows.add(running)
            rows.add(QueueTask("private-next", item))
        }
        pill.assertDoesNotExist()
        compose.runOnIdle { app.put("mobileNavShowQueue", false) }
        val pillBounds = pill.assertIsDisplayed().assertHeightIsAtLeast(24.dp).assertWidthIsAtLeast(24.dp)
            .assert(hasStateDescription("处理中 · 42%")).fetchSemanticsNode().boundsInRoot
        val menu = compose.onNodeWithContentDescription("项目操作").fetchSemanticsNode().boundsInRoot
        assertTrue(pillBounds.left >= menu.right && pillBounds.top < menu.bottom)
        capture("project-progress")
        pill.performClick()
        val dialog = compose.onNodeWithText("任务概况").assertIsDisplayed()
        compose.onNodeWithText("进行中 1 · 等待 1").assertIsDisplayed()
        compose.onNodeWithText("处理中 · 42%").assertIsDisplayed()
        compose.onNodeWithText("private", substring = true, useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithContentDescription("private", substring = true, useUnmergedTree = true).assertDoesNotExist()
        compose.onNodeWithText("处理队列").assertDoesNotExist()
        compose.runOnIdle { assertEquals("project", app.route) }
        captureProgressDialog("project-progress-summary")
        compose.runOnIdle { rows[0] = running.copy(status = QueueStatus.PAUSED, known = false) }
        compose.onNodeWithText("已暂停").assertIsDisplayed()
        compose.onNodeWithText("处理中 · 42%").assertDoesNotExist()
        compose.onNodeWithText("关闭").performClick()
        dialog.assertDoesNotExist()
        pill.assert(hasStateDescription("已暂停")).performClick()
        compose.runOnIdle { rows[0] = running.copy(status = QueueStatus.DONE) }
        dialog.assertDoesNotExist()
        pill.assertDoesNotExist()
        compose.onNodeWithContentDescription("项目操作").performClick()
        compose.onNodeWithText("开始处理").assertIsDisplayed()
        compose.runOnIdle { rows[0] = running.copy(status = QueueStatus.PAUSED) }
        compose.onNodeWithText("继续处理").assertIsDisplayed()
        compose.onNodeWithText("开始处理").assertDoesNotExist()
    }

    @Test fun glassPreviewSelectsLocallyWithoutLeavingThemeSettings() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("colorMode", "light")
            app.put("mobileNavLiquidGlassEnabled", true)
            app.go("settings")
        }
        compose.onNodeWithText("主题与卡片").performClick()
        compose.onNodeWithText("液态玻璃预览").assertIsDisplayed()
        val project = compose.onNodeWithContentDescription("预览项目")
        val queue = compose.onNodeWithContentDescription("预览队列")
        project.assertIsDisplayed().performClick().assertIsSelected()
        queue.assertIsNotSelected()
        capture("glass-preview")
        queue.performClick().assertIsSelected()
        project.assertIsNotSelected()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        compose.runOnIdle {
            assertEquals("settings", app.route)
            app.put("colorMode", "dark")
        }
        compose.onNodeWithText("液态玻璃预览").assertIsDisplayed()
        queue.assertIsSelected()
        capture("glass-preview-dark")
    }

    @Test fun mainTabsAndAppearanceUseTheSameProject() {
        val app = launch()
        compose.onNodeWithContentDescription("项目").assertIsSelected()
        capture("project-glass")
        compose.onNodeWithContentDescription("队列").performClick().assertIsSelected()
        compose.onNodeWithContentDescription("配置库").performClick().assertIsSelected()
        compose.onNodeWithContentDescription("设置").performClick().assertIsSelected()
        compose.onNodeWithText("主题与卡片").performClick()
        compose.onNodeWithText("主题样式").performClick()
        compose.onNodeWithText("磨砂玻璃").assertDoesNotExist()
        val monet = compose.onNodeWithText("莫奈").assertIsDisplayed()
        capture("theme-choices", (monet.fetchSemanticsNode().root as ViewRootForTest).view)
        monet.performClick()
        compose.runOnIdle { assertEquals("material", app.settings.getString("themeStyle")) }
        compose.onNodeWithText("系统动态取色").assertIsDisplayed()
        compose.onNodeWithText("主题色").assertDoesNotExist()
        compose.onNodeWithText("莫奈取色").performClick()
        compose.onNodeWithText("自定义单色").performClick()
        compose.onNodeWithText("主题色").assertIsDisplayed()
        compose.onNodeWithText("莫奈取色").performClick()
        compose.onNodeWithText("系统动态取色").performClick()
        compose.onNodeWithText("主题色").assertDoesNotExist()
        compose.runOnIdle { assertTrue(app.settings.usesDynamicColor(35)) }
        compose.onNodeWithContentDescription("返回").performClick()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        capture("settings-monet")
        compose.runOnIdle { app.put("colorMode", "dark") }
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        capture("settings-monet-dark")
        compose.runOnIdle { app.put("pluginsEnabled", true) }
        compose.onNodeWithContentDescription("插件").performClick().assertIsSelected()
        compose.runOnIdle { app.put("pluginsEnabled", false) }
        compose.onNodeWithContentDescription("插件").assertDoesNotExist()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        compose.runOnIdle { app.go("logs") }
        compose.onNodeWithContentDescription("返回").performClick()
        compose.runOnIdle { assertEquals("settings", app.route) }
    }

    @Test
    fun reducedMotionKeepsDynamicRouteStackAndPredictiveBackPreference() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("predictiveBack", true)
            app.go("settings")
            app.go("logs")
        }
        compose.waitForIdle()
        compose.runOnIdle { assertEquals("logs", app.route); assertTrue(app.settings.getBoolean("predictiveBack")) }
        compose.runOnIdle { app.back() }
        compose.waitForIdle()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        compose.runOnIdle { assertEquals("settings", app.route); app.back() }
        compose.waitForIdle()
        compose.onNodeWithContentDescription("项目").assertIsSelected()
        compose.runOnIdle { assertEquals("project", app.route) }
    }

    @Test
    fun reducedMotionBusyIndicatorStaysStaticAndAccessible() {
        val app = launch { target ->
            MobileTheme(target) { AppLinearProgressIndicator(label = "Test loading") }
        }
        compose.runOnUiThread { app.put("disableAnimations", true) }
        compose.waitForIdle()
        val node = compose.onNodeWithContentDescription("Test loading").fetchSemanticsNode()
        val progress = node.config[androidx.compose.ui.semantics.SemanticsProperties.ProgressBarRangeInfo]
        assertEquals(androidx.compose.ui.semantics.ProgressBarRangeInfo(.28f, 0f..1f), progress)
    }

    @Test
    fun appearanceSliderRemainsAccessibleAndCommitsItsValue() {
        val app = launch()
        compose.onNodeWithContentDescription("设置").performClick()
        compose.onNodeWithText("主题与卡片").performClick()
        val opacity = compose.onNodeWithContentDescription("卡片不透明度")
        opacity.assertExists()
        opacity.performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.SetProgress) { setProgress -> setProgress(0.5f) }
        compose.waitForIdle()
        compose.runOnIdle { assertTrue(app.settings.optDouble("cardOpacity", 1.0) < 1.0) }
    }

    private fun loadPresets(app: MobileApp, vararg entries: LibraryPreset) {
        val file = File(app.context.filesDir, "ffmpegpp_gui/config_library.json")
        checkNotNull(file.parentFile).mkdirs()
        file.writeText(JSONArray(entries.map { it.data }).toString())
        compose.runOnUiThread { app.library.reload() }
        compose.waitUntil(15_000) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            entries.all { preset -> app.library.snapshot.entries.any { it.id == preset.id } }
        }
    }

    @Test fun populatedGlassPagesRetainFiveDestinationsInBothColorModes() {
        val app = launch()
        val video = EditorGraph.open(JSONObject(), "video").document()
        val audio = EditorGraph.open(JSONObject(), "audio").document()
        loadPresets(app,
            LibraryPreset.fromGraph("环境音归档", audio, "audio", description = "保留原始采样率和声道布局"),
            LibraryPreset.fromGraph("短片导出", video, "video", description = "导出适合移动端播放的 MP4 文件"),
        )
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("pluginsEnabled", true)
            app.put("mobileNavLiquidGlassEnabled", true)
            val lake = MediaItem("lake", File(app.context.cacheDir, "lake.mp4").path, "湖畔日出.mp4", "video", JSONObject()
                .put("resolution", "3840×2160").put("duration", 83).put("size_mb", 418), video)
            val waves = MediaItem("waves", File(app.context.cacheDir, "waves.wav").path, "潮汐环境音.wav", "audio", JSONObject()
                .put("duration", 57).put("size_mb", 11), audio)
            val cover = MediaItem("cover", File(app.context.cacheDir, "cover.jpg").path, "封面.jpg", "image", JSONObject()
                .put("resolution", "1920×1080").put("size_mb", 2))
            app.media.addAll(listOf(lake, waves, cover))
            val rows = app.queue.tasks as MutableList<QueueTask>
            rows.add(QueueTask("export", lake, QueueStatus.RUNNING, known = true, progress = .42f,
                stats = QueueStats(speed = "1.8×", remaining = "00:27")))
            rows.add(QueueTask("sound", waves))
            rows.add(QueueTask("poster", cover, QueueStatus.DONE,
                outputs = listOf(QueueOutput(File(app.context.cacheDir, "cover.png").path, "封面.png", 2_000_000))))
        }
        for (mode in listOf("light", "dark")) {
            compose.runOnIdle { app.put("colorMode", mode) }
            val suffix = if (mode == "dark") "-dark" else ""
            for (tab in mobileDestinations(app)) {
                val label = if (tab.route == "queue") tab.title + " · 42%" else tab.title
                val button = compose.onNodeWithContentDescription(label)
                button.performClick().assertIsSelected()
                compose.runOnIdle { assertEquals(tab.route, app.route) }
                capture("glass-" + tab.route + suffix)
                if (tab.route == "library") {
                    compose.onNodeWithText("搜索名称或介绍").assertDoesNotExist()
                    compose.onNodeWithContentDescription("搜索名称或介绍").performClick()
                    compose.onNodeWithText("搜索名称或介绍").assertIsDisplayed()
                    compose.onNodeWithContentDescription("关闭搜索").performClick()
                    compose.onNodeWithContentDescription("新建配置").performClick()
                    val field = compose.onNodeWithText("配置名称").assertIsDisplayed().fetchSemanticsNode()
                    capture("glass-dialog" + suffix, (field.root as ViewRootForTest).view)
                    compose.onNodeWithText("取消").performClick()
                }
            }
        }
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun libraryActionsStayInlineAtCompactWidthAndLargeText() {
        val app = launch()
        compose.runOnUiThread { app.put("language", "en"); app.put("fontSize", 28); app.go("library") }
        loadPresets(app, LibraryPreset.fromGraph("A long configuration preset", JSONObject()
            .put("nodes", JSONArray()).put("connections", JSONArray()), kind = "video"))
        compose.waitForIdle()
        val edit = compose.onNodeWithContentDescription("Edit").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val apply = compose.onNodeWithText("Apply").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val more = compose.onNodeWithContentDescription("More actions").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue(edit.right <= apply.left && apply.right <= more.left)
        assertEquals(edit.center.y, apply.center.y, 1f)
        assertEquals(more.center.y, apply.center.y, 1f)
        capture("library-compact")
        compose.runOnIdle { app.put("mobileBottomActionSide", "left") }
        val shifted = compose.onNodeWithContentDescription("Edit").fetchSemanticsNode().boundsInRoot
        assertTrue("The entire strip should move to the left", shifted.left < edit.left)
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun sharedToolbarKeepsActionsIndependentAndTaskSectionsReachable() {
        val app = launch()
        compose.runOnIdle {
            val item = MediaItem("clip", "lake.mp4", "湖畔日出.mp4", "video")
            (app.queue.tasks as MutableList<QueueTask>).add(QueueTask("job", item, QueueStatus.RUNNING))
            app.go("queue")
        }
        val controls = listOf("暂停全部", "停止全部", "队列操作").map {
            compose.onNodeWithContentDescription(it).assertWidthIsEqualTo(40.dp)
                .assertHeightIsEqualTo(40.dp).fetchSemanticsNode().boundsInRoot
        }
        assertTrue(controls.zipWithNext().all { (a, b) -> a.right <= b.left })
        compose.onRoot().performTouchInput { swipe(controls.first().center, controls[1].center, 180) }
        compose.onNodeWithText("停止全部任务？").assertDoesNotExist()
        compose.onNodeWithContentDescription("停止全部").performClick()
        compose.onNodeWithText("停止全部任务？").assertIsDisplayed()
        compose.onNodeWithText("取消").performClick()
        compose.onNodeWithText("湖畔日出.mp4").performClick()
        compose.onNodeWithText("文件").assertIsSelected()
        compose.onNodeWithText("步骤").performClick().assertIsSelected()
        compose.onNodeWithText("任务启动后显示处理步骤").assertIsDisplayed()
        compose.onNodeWithText("日志").performClick().assertIsSelected()
        compose.onNodeWithText("尚无处理日志").assertIsDisplayed()
    }

    @Test fun presetTabsSearchAndReadOnlyActionsRemainAccessible() {
        val app = launch()
        compose.runOnIdle { app.put("disableAnimations", true); app.go("library") }
        loadPresets(app,
            LibraryPreset.fromGraph("演示", JSONObject(), "video", description = "高清输出"),
            LibraryPreset.fromGraph("只读", JSONObject().put("_fppx3_read_only", true), "audio"),
        )
        compose.onNodeWithText("节点配置 (2)").assertIsSelected()
        compose.onNodeWithText("快捷配置 (0)").performClick().assertIsSelected()
        compose.onNodeWithText("新建快捷配置").assertIsDisplayed()
        compose.onNodeWithText("节点配置 (2)").performClick().assertIsSelected()
        compose.onNodeWithContentDescription("搜索名称或介绍").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("只")
        compose.onNodeWithText("只读").assertIsDisplayed()
        compose.onNodeWithContentDescription("预览").assertIsDisplayed()
        compose.onNodeWithContentDescription("编辑").assertDoesNotExist()
        compose.onNodeWithText("转换").assertDoesNotExist()
        compose.onNodeWithText("应用").assertDoesNotExist()
        compose.onNodeWithContentDescription("清除搜索").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("高清")
        compose.onNodeWithText("演示").assertIsDisplayed()
        compose.onNodeWithText("只读").assertDoesNotExist()
        compose.onNodeWithContentDescription("关闭搜索").performClick()
        compose.onNodeWithText("只读").assertIsDisplayed()
        compose.onNodeWithText("应用").performClick()
        compose.onNodeWithText("应用到文件").assertIsDisplayed()
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun bottomNavigationRespondsToUserScrollAndCanBePinned() = checkNavigationScroll(monet = false)

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun monetNavigationRespondsToUserScrollAndCanBePinned() = checkNavigationScroll(monet = true)

    private fun checkNavigationScroll(monet: Boolean) {
        val app = launch()
        val prefix = if (monet) "settings-monet-compact" else "settings-compact"
        compose.runOnIdle {
            app.put("disableAnimations", true)
            if (monet) app.putSettings(navigationPresetValues("material"))
            app.put("navAutoHide", true)
            app.go("settings")
        }
        val dock = compose.onNodeWithContentDescription("设置")
        dock.assertIsSelected()
        val list = compose.onNode(hasScrollToIndexAction())
        val viewport = list.fetchSemanticsNode().boundsInRoot
        assertTrue("The list must extend behind the floating dock", viewport.bottom >= dock.fetchSemanticsNode().boundsInRoot.bottom)
        fun scroll(up: Boolean) {
            // The list now extends to the screen edge. Start swipes above the dock.
            list.performTouchInput {
                val upper = center.copy(y = height * .2f)
                val lower = center.copy(y = height * .65f)
                if (up) swipe(lower, upper) else swipe(upper, lower)
            }
        }
        scroll(true)
        dock.assertDoesNotExist()
        // Hiding the overlay must not remove or reflow the page content beneath it.
        compose.onNodeWithContentDescription("搜索设置").assertExists()
        assertEquals(viewport, list.fetchSemanticsNode().boundsInRoot)
        scroll(false)
        dock.assertIsSelected()
        compose.runOnIdle { app.put("navAutoHide", false) }
        scroll(true)
        dock.assertIsSelected()
        capture(prefix)
        list.performScrollToIndex(SettingsGroup.entries.lastIndex)
        val last = compose.onNodeWithText("关于 FFmpeg++").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue("The final setting must scroll fully clear of the dock",
            last.top >= viewport.top && last.bottom <= dock.fetchSemanticsNode().boundsInRoot.top)
        capture("$prefix-end")
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun compactProgressKeepsProjectTitleAndActionsReachable() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("mobileNavShowQueue", false)
            val item = MediaItem("clip", "lake.mp4", "湖畔日出.mp4", "video")
            (app.queue.tasks as MutableList<QueueTask>).add(QueueTask("job", item, QueueStatus.RUNNING))
        }
        val title = compose.onNodeWithText("0 个文件").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val buttons = listOf("搜索文件和容器", "添加文件", "项目操作", "任务进度").map {
            // Each action keeps its own readable target inside the shared capsule.
            val action = compose.onNodeWithContentDescription(it).assertIsDisplayed()
            if (it == "任务进度") {
                val bounds = action.assertHeightIsEqualTo(40.dp).assertWidthIsAtLeast(40.dp)
                    .fetchSemanticsNode().boundsInRoot
                assertTrue("The status pill must leave room for the title and other actions",
                    bounds.width <= with(compose.density) { 64.dp.toPx() } + 1f)
                bounds
            } else action.assertWidthIsEqualTo(40.dp).assertHeightIsEqualTo(40.dp)
                .fetchSemanticsNode().boundsInRoot
        }
        assertTrue(title.right <= buttons.first().left)
        assertTrue(buttons.zipWithNext().all { (a, b) -> a.right <= b.left })
        capture("project-progress-compact")
        compose.onNodeWithContentDescription("任务进度").assert(hasStateDescription("处理中")).performClick()
        compose.onNodeWithText("任务概况").assertIsDisplayed()
        compose.onNodeWithText("%", substring = true).assertDoesNotExist()
        captureProgressDialog("project-progress-summary-compact")
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun fiveGlassTabsKeepCompactTargetsAtLargeFontSize() = checkFiveTabs(monet = false)

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun fiveMonetTabsKeepCompactTargetsAtLargeFontSize() = checkFiveTabs(monet = true)

    @Test fun fiveGlassTabsKeepReadableLabelsAtDefaultFontSize() = checkFiveTabs(monet = false, fontSize = 17)

    @Test fun fiveMonetTabsKeepReadableLabelsAtDefaultFontSize() = checkFiveTabs(monet = true, fontSize = 17)

    private fun checkFiveTabs(monet: Boolean, fontSize: Int = 28) {
        val app = launch()
        compose.runOnIdle {
            if (monet) app.putSettings(navigationPresetValues("material"))
            app.put("disableAnimations", true)
            app.put("pluginsEnabled", true)
            app.put("fontSize", fontSize)
            app.put("colorMode", "dark")
        }
        val routes = listOf("project", "queue", "library", "settings", "plugins")
        val tabs = listOf("项目", "队列", "配置库", "设置", "插件").map { compose.onNodeWithContentDescription(it) }
        val bounds = tabs.map { it.assertIsDisplayed().assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
            .fetchSemanticsNode().boundsInRoot }
        assertTrue(bounds.zipWithNext().all { (left, right) -> left.right <= right.left })
        val padding = with(compose.density) { 4.dp.toPx() } - 1f
        routes.zip(bounds).forEach { (route, cell) ->
            val label = compose.onNodeWithTag("dock-label-$route", useUnmergedTree = true)
                .assertIsDisplayed().assertHeightIsAtLeast(14.dp).fetchSemanticsNode().boundsInRoot
            assertTrue("$route label must keep horizontal breathing room",
                label.left >= cell.left + padding && label.right <= cell.right - padding)
            assertTrue("$route label must not touch the pill edge",
                label.top >= cell.top + padding && label.bottom <= cell.bottom - padding)
        }
        capture(if (fontSize == 17) {
            if (monet) "monet-project-readable-default" else "project-readable-default"
        } else if (monet) "monet-project-compact" else "project-compact-dark")
        tabs.last().performClick().assertIsSelected()
        compose.runOnIdle { app.put("mobileNavHideLabels", true) }
        tabs.last().assertIsSelected().assertHeightIsAtLeast(48.dp)
        tabs.first().performClick().assertIsSelected()
    }

    @Test @Config(qualifiers = "w900dp-h600dp-land-mdpi")
    fun switchingGlassRailEdgesRespectsPageBounds() {
        val app = launch()
        compose.runOnIdle { app.put("disableAnimations", true); app.put("mobileNavPlacement", "left") }
        val project = compose.onNodeWithContentDescription("项目")
        val title = compose.onNodeWithText("项目")
        assertTrue(project.fetchSemanticsNode().boundsInRoot.right <= title.fetchSemanticsNode().boundsInRoot.left)
        compose.runOnIdle { app.put("mobileNavPlacement", "right") }
        assertTrue(project.fetchSemanticsNode().boundsInRoot.left >=
            compose.onNodeWithContentDescription("项目操作").fetchSemanticsNode().boundsInRoot.right)
        capture("project-rail")
        compose.runOnIdle { app.put("mobileNavShowQueue", false); app.put("mobileNavShowConfigLibrary", false) }
        compose.onNodeWithContentDescription("队列").assertDoesNotExist()
        compose.onNodeWithContentDescription("配置库").assertDoesNotExist()
        val settings = compose.onNodeWithContentDescription("设置").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue(project.fetchSemanticsNode().boundsInRoot.bottom <= settings.top)
        assertTrue(settings.left >= compose.onNodeWithContentDescription("项目操作").fetchSemanticsNode().boundsInRoot.right)
    }

    @Test @Config(qualifiers = "w900dp-h600dp-land-mdpi")
    fun wideLayoutAdaptsAndKeepsIndependentGraphs() {
        val app = launch()
        compose.runOnIdle {
            app.put("language", "en")
            app.put("mobileNavPlacement", "right")
            app.put("mobileNavHideLabels", true)
            app.put("fontSize", 22)
            app.put("colorMode", "dark")
            app.media.addAll(listOf(MediaItem("a", "a.mp4", "A.mp4", "video"), MediaItem("b", "b.mp4", "B.mp4", "video")))
            app.activeId = "a"
            val graph = JSONObject().put("nodes", JSONArray()).put("connections", JSONArray())
            app.applyGraph(graph, listOf("a", "b"))
            assertNotSame(app.media[0].graph, app.media[1].graph)
            assertEquals("a", app.activeId)
        }
        compose.onNodeWithContentDescription("Projects").assertIsSelected()
        compose.onNodeWithContentDescription("Queue").performClick().assertIsSelected()
        capture("queue-wide")
        compose.runOnIdle { app.back() }
        compose.onNodeWithContentDescription("Projects").assertIsSelected()
    }

    @Test fun animatedGlassSearchExpandsWithinTitleBar() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", false)
            app.put("colorMode", "light")
            app.media.add(MediaItem("lake", "lake.mp4", "湖畔日出.mp4", "video",
                JSONObject().put("resolution", "3840×2160").put("duration", 83).put("size_mb", 418)))
        }
        val item = compose.onNodeWithText("湖畔日出.mp4")
        val top = item.assertIsDisplayed().fetchSemanticsNode().boundsInRoot.top
        val button = compose.onNodeWithContentDescription("搜索文件和容器")
        val position = button.fetchSemanticsNode().boundsInRoot.center
        val clock = compose.mainClock
        val record = System.getenv("FFPP_CAPTURE_MENU_MOTION") == "1"
        val strip = with(compose.density) { 144.dp.roundToPx() }
        var frame = 0
        fun advance(count: Int) {
            if (!record) return clock.advanceTimeBy(32L * count)
            repeat(count) {
                clock.advanceTimeBy(32L)
                capture("search-motion/" + (frame++).toString().padStart(3, '0'), topPixels = strip)
            }
        }
        clock.autoAdvance = false
        try {
            advance(3)
            button.performClick()
            advance(18)
            val field = compose.onNode(hasSetTextAction()).assertIsDisplayed().assertIsFocused()
                .fetchSemanticsNode().boundsInRoot
            val close = compose.onNodeWithContentDescription("关闭搜索").assertIsDisplayed()
                .assertWidthIsEqualTo(40.dp).assertHeightIsEqualTo(40.dp)
            val end = close.fetchSemanticsNode().boundsInRoot
            assertTrue(field.left < position.x && field.right < end.left)
            assertEquals(position.y, end.center.y, 1f)
            assertEquals(top, item.fetchSemanticsNode().boundsInRoot.top, 1f)
            close.performClick()
            advance(17)
        } finally {
            clock.autoAdvance = true
        }
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        button.assertIsDisplayed()
        assertEquals(top, item.fetchSemanticsNode().boundsInRoot.top, 1f)
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun logSearchKeepsExportAccessibleAndMonetKeepsItsTitle() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("fontSize", 22)
            app.go("logs")
        }
        for (monet in listOf(false, true)) {
            if (monet) compose.runOnIdle { app.putSettings(navigationPresetValues("material")) }
            compose.onNodeWithContentDescription("搜索日志").performClick()
            compose.onNode(hasSetTextAction()).assertIsFocused().performTextInput("info")
            compose.onNodeWithContentDescription("日志操作").assertIsDisplayed()
            if (monet) compose.onNodeWithText("日志").assertIsDisplayed()
            compose.onNodeWithContentDescription("清除搜索").performClick()
            compose.onNodeWithText("搜索消息、级别或来源").assertIsDisplayed()
            compose.onNodeWithContentDescription("关闭搜索").performClick()
            compose.onNode(hasSetTextAction()).assertDoesNotExist()
        }
    }
}
