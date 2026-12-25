package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.ui.platform.LocalView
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

    private fun capture(name: String) {
        val output = File("build/reports/ui", name + ".png")
        checkNotNull(output.parentFile).mkdirs()
        // PixelCopy waits for a system compositor frame that the host JVM never emits.
        val bitmap = compose.runOnIdle {
            Bitmap.createBitmap(rootView.width, rootView.height, Bitmap.Config.ARGB_8888).also {
                rootView.draw(Canvas(it))
            }
        }
        assertTrue("Expected a populated screen: $name", (0 until bitmap.height step 6).any { y ->
            (0 until bitmap.width step 6).any { x -> bitmap.getPixel(x, y) != bitmap.getPixel(0, 0) }
        })
        output.outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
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
        compose.onNodeWithText("搜索设置").assertExists()
        compose.runOnUiThread { assertEquals("settings", app.route) }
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
        compose.onNodeWithText("Miuix").performClick()
        compose.runOnIdle { assertEquals("miuix", app.settings.getString("themeStyle")) }
        compose.onNodeWithContentDescription("返回").performClick()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        capture("settings-miuix")
        compose.runOnIdle { app.put("colorMode", "dark"); app.put("themeStyle", "material") }
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        capture("settings-material-dark")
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

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun libraryActionsStackAtCompactWidthAndLargeText() {
        val app = launch()
        compose.runOnUiThread { app.put("language", "en"); app.put("fontSize", 28); app.go("library") }
        val preset = LibraryPreset.fromGraph("A long configuration preset", JSONObject()
            .put("nodes", JSONArray()).put("connections", JSONArray()), kind = "video")
        val file = File(app.context.filesDir, "ffmpegpp_gui/config_library.json")
        checkNotNull(file.parentFile).mkdirs()
        file.writeText(JSONArray().put(preset.data).toString())
        compose.runOnUiThread { app.library.reload() }
        compose.waitUntil(15_000) {
            org.robolectric.Shadows.shadowOf(android.os.Looper.getMainLooper()).idle()
            app.library.snapshot.entries.any { it.name == preset.name }
        }
        compose.waitForIdle()
        val edit = compose.onNodeWithText("Edit").fetchSemanticsNode().boundsInRoot
        val apply = compose.onNodeWithText("Apply").fetchSemanticsNode().boundsInRoot
        assertTrue("Preset actions should stack instead of squeezing at 320dp", apply.top >= edit.bottom)
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun bottomNavigationRespondsToUserScrollAndCanBePinned() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("navAutoHide", true)
            app.go("settings")
        }
        val dock = compose.onNodeWithContentDescription("设置")
        dock.assertIsSelected()
        fun scroll(up: Boolean) {
            compose.onNode(hasScrollToIndexAction()).performTouchInput {
                if (up) swipeUp() else swipeDown()
            }
        }
        scroll(true)
        dock.assertDoesNotExist()
        // Hiding the overlay must not remove or reflow the page content beneath it.
        compose.onNodeWithText("搜索设置").assertExists()
        scroll(false)
        dock.assertIsSelected()
        compose.runOnIdle { app.put("navAutoHide", false) }
        scroll(true)
        dock.assertIsSelected()
        capture("settings-compact")
    }

    @Test @Config(qualifiers = "w320dp-h640dp-mdpi")
    fun fiveGlassTabsKeepFullTouchTargetsAtLargeFontSize() {
        val app = launch()
        compose.runOnIdle {
            app.put("disableAnimations", true)
            app.put("pluginsEnabled", true)
            app.put("fontSize", 28)
            app.put("colorMode", "dark")
        }
        val tabs = listOf("项目", "队列", "配置库", "设置", "插件").map { compose.onNodeWithContentDescription(it) }
        val bounds = tabs.map { it.assertIsDisplayed().assertWidthIsAtLeast(48.dp).assertHeightIsAtLeast(48.dp)
            .fetchSemanticsNode().boundsInRoot }
        assertTrue(bounds.zipWithNext().all { (left, right) -> left.right <= right.left })
        capture("project-compact-dark")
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
}
