package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w844dp-h390dp-land-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class EditorLandscapeTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var view: View
    private lateinit var activity: ComponentActivity

    private fun launch(theme: String): MobileApp {
        val context = RuntimeEnvironment.getApplication()
        context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
        val app = compose.runOnUiThread { MobileApp(context) { throw UnsatisfiedLinkError("Host renderer") } }
        compose.waitUntil(15_000) {
            shadowOf(Looper.getMainLooper()).idle()
            app.loaded
        }
        compose.runOnUiThread {
            app.putSettings(navigationPresetValues(theme) + mapOf("autoCheckUpdate" to false, "language" to "zh",
                "disableAnimations" to true, "colorMode" to if (theme == "material") "light" else "dark"))
            val item = MediaItem("demo", "demo.mp4", "海岸线 · 预告片.mp4", "video")
            app.media.add(item)
            app.activeId = item.id
            app.go("editor")
        }
        compose.setContent {
            view = LocalView.current
            activity = LocalActivity.current as ComponentActivity
            MobileTheme(app) { Workspace(app, hardwareAccelerated = false) }
        }
        compose.waitForIdle()
        return app
    }

    private fun capture(name: String) {
        val image = compose.runOnIdle {
            check(view.width > view.height)
            Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
        }
        val out = File(System.getenv("FFMPEGPP_UI_CAPTURE_DIR") ?: "build/reports/ui", "kotlin-editor-landscape-$name.png")
        out.parentFile!!.mkdirs()
        out.outputStream().use { check(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        image.recycle()
    }

    private fun button(text: String) = compose.onNodeWithContentDescription(text).assertIsDisplayed()
    private fun canvas() = compose.onNodeWithContentDescription("节点画布", substring = true)
        .assertIsDisplayed().fetchSemanticsNode().boundsInRoot
    private fun assertZoomAtLeftCenter() {
        val canvas = canvas()
        val zoom = compose.onNodeWithTag("editor-zoom-toolbar").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertEquals(canvas.left + with(compose.density) { 8.dp.toPx() }, zoom.left, 1f)
        assertEquals(canvas.center.y, zoom.center.y, 1f)
        assertTrue(zoom.top >= canvas.top && zoom.bottom <= canvas.bottom && zoom.right <= canvas.right)
    }

    @Test fun gridStyleAndBackgroundAreIndependentOfFreeAndSnappedDragging() {
        val app = launch("material")
        assertZoomAtLeftCenter()
        val session = compose.runOnIdle { checkNotNull(app.mcp.editor) }
        val surface = compose.onNodeWithContentDescription("节点画布", substring = true)
        fun positions() = compose.runOnIdle { session.graph.nodes.map { it.editorFrame().topLeft } }
        fun drag(delta: Offset) {
            val (start, end) = compose.runOnIdle {
                val center = session.graph.nodes.first().editorFrame().center
                val scale = compose.density.density
                session.view.screen(center) * scale to session.view.screen(center + delta) * scale
            }
            surface.performTouchInput { down(start); moveTo(end); up() }
        }
        val initial = positions()
        val offset = Offset(21.5f, 33.25f)
        compose.runOnIdle { app.putSettings(mapOf("nodeSnap" to false, "nodeGridStyle" to "lines")) }
        drag(offset)
        val moved = positions()
        assertTrue((moved.first() - initial.first() - offset).getDistance() < .1f)
        assertEquals(initial.last(), moved.last())
        capture("lines")
        compose.onNodeWithTag("editor-reveal-bottom").assertIsDisplayed().performClick()
        button("撤销").performClick()
        assertEquals(initial, positions())
        compose.runOnIdle {
            app.putSettings(mapOf("nodeGridStyle" to "none", "canvasBg" to "gray"))
            session.selectAll()
        }
        drag(offset)
        positions().zip(initial).forEach { (now, before) ->
            assertTrue((now - before - offset).getDistance() < .1f)
        }
        capture("plain")
        compose.runOnIdle {
            app.put("nodeSnap", true)
            session.cancelMode()
        }
        drag(offset)
        val snapped = positions().first()
        assertEquals(0f, snapped.x % GridStep, .01f)
        assertEquals(0f, snapped.y % GridStep, .01f)
        compose.runOnIdle { app.putSettings(mapOf("nodeGridStyle" to "dots", "canvasBg" to "black")) }
        capture("dots")
        assertEquals(snapped, positions().first())
    }

    @Test fun toolsAndPropertiesShareTheCanvasAndKeepHistory() {
        val app = launch("material")
        assertZoomAtLeftCenter()
        val full = canvas()
        assertTrue(full.height > view.height * .60f)
        compose.onAllNodesWithContentDescription("添加节点").onLast().assertIsDisplayed().performClick()
        val reduced = canvas()
        assertZoomAtLeftCenter()
        assertTrue(reduced.width < full.width && reduced.width >= full.width * .4f)
        val expectedPanelWidth = minOf(full.width * .42f, with(compose.density) { 400.dp.toPx() })
        assertEquals("The canvas must yield the actual 42% side panel width", full.width - expectedPanelWidth, reduced.width, 1f)
        val search = compose.onNode(hasSetTextAction()).assertIsDisplayed()
        assertTrue(search.fetchSemanticsNode().boundsInRoot.left >= reduced.right)
        val searchArea = compose.onNodeWithTag("editor-library-search-area").fetchSemanticsNode().boundsInRoot
        val searchField = compose.onNodeWithTag("editor-library-search").fetchSemanticsNode().boundsInRoot
        assertEquals("Measure the outer search frame, including its text padding", searchArea.width * .8f, searchField.width, 1f)
        val editable = search.fetchSemanticsNode().boundsInRoot
        assertTrue("Editable text must remain inside its search frame",
            editable.left >= searchField.left && editable.right <= searchField.right)
        capture("tools")
        search.performTextInput("截取")
        compose.onNodeWithText("片段截取").performScrollTo().performClick()
        compose.onAllNodesWithContentDescription("属性").onLast().assertIsDisplayed().performClick()
        compose.onNodeWithText("属性").assertIsDisplayed()
        compose.onNode(hasText("终点") and hasSetTextAction()).performTextReplacement("10")
        compose.onNodeWithText("终点须晚于起点。").assertDoesNotExist()
        capture("properties")
        button("关闭面板").performClick()
        assertEquals(full.width, canvas().width, 1f)
        capture("monet")
        button("撤销").performClick()
        compose.runOnIdle { assertEquals(3, app.mcp.editor!!.graph.nodes.size) }
        button("撤销").performClick()
        compose.runOnIdle { assertEquals(2, app.mcp.editor!!.graph.nodes.size) }
        button("重做").performClick()
        compose.runOnIdle { assertEquals(3, app.mcp.editor!!.graph.nodes.size) }
    }

    @Test @Config(qualifiers = "w640dp-h320dp-land-xhdpi")
    fun compactGlassKeepsTheCanvasTallAndReleasesRotationOnExit() {
        val app = launch("liquidGlass")
        assertZoomAtLeftCenter()
        val initial = compose.runOnIdle { activity.requestedOrientation }
        button("横屏编辑").performClick()
        button("跟随系统方向").assertWidthIsEqualTo(36.dp)
        compose.runOnIdle { assertEquals(ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE, activity.requestedOrientation) }
        val full = canvas()
        capture("glass")
        button("框选或多选").performClick()
        button("取消选择").assertIsDisplayed()
        assertEquals(full.height, canvas().height, 1f)
        button("返回").performClick()
        button("更多操作").performClick()
        button("关闭面板").assertIsDisplayed()
        button("返回").performClick()
        compose.runOnIdle { assertEquals("editor", app.route) }
        button("返回").performClick()
        compose.runOnIdle {
            assertEquals("project", app.route)
            assertEquals(initial, activity.requestedOrientation)
        }
    }
}
