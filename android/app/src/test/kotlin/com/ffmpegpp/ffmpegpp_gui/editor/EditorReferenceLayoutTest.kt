package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.cancel
import org.junit.After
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
@Config(sdk = [35], application = Application::class, qualifiers = "w390dp-h844dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class EditorReferenceLayoutTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var app: MobileApp
    private lateinit var view: View

    private fun launch(name: String = "海岸线 · 预告片.mp4", theme: String = "material", fontSize: Int = 17) {
        val context = RuntimeEnvironment.getApplication()
        context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
        app = compose.runOnUiThread { MobileApp(context) { throw UnsatisfiedLinkError("Host renderer") } }
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); app.loaded }
        compose.runOnUiThread {
            app.putSettings(navigationPresetValues(theme) + mapOf("autoCheckUpdate" to false,
                "language" to "zh", "disableAnimations" to true, "fontSize" to fontSize,
                "colorMode" to if (theme == "material") "light" else "dark"))
            val item = MediaItem("reference", "reference.mp4", name, "video")
            app.media.add(item); app.activeId = item.id
        }
        compose.setContent {
            view = LocalView.current
            MobileTheme(app) {
                androidx.compose.material3.Surface(color = androidx.compose.material3.MaterialTheme.colorScheme.background) {
                    EditorPage(app)
                }
            }
        }
        compose.waitForIdle()
    }

    @After fun cleanup() { if (::app.isInitialized) app.scope.cancel() }

    private fun capture(name: String) {
        val image = compose.runOnIdle {
            Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
        }
        val out = File(System.getenv("FFMPEGPP_UI_CAPTURE_DIR") ?: "build/reports/ui", name + ".png")
        out.parentFile!!.mkdirs()
        out.outputStream().use { assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        image.recycle()
    }

    private fun assertTextFullyVisible(tag: String, allowHorizontalOverflow: Boolean = false): Rect {
        val node = compose.onNodeWithTag(tag, useUnmergedTree = true)
        val layouts = mutableListOf<TextLayoutResult>()
        node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
        val layout = layouts.single()
        val bounds = node.fetchSemanticsNode().boundsInRoot
        assertEquals("$tag must remain on one line", 1, layout.lineCount)
        // A long single-line title may exceed maxLines before horizontal ellipsis is applied.
        assertTrue("$tag has clipped text height", layout.multiParagraph.height <= layout.size.height + .5f)
        if (!allowHorizontalOverflow) assertFalse("$tag has visual overflow", layout.hasVisualOverflow)
        assertTrue("$tag line starts above its layout", layout.getLineTop(0) >= 0f)
        assertTrue("$tag line extends below its layout", layout.getLineBottom(0) <= layout.size.height + .5f)
        assertEquals("$tag is clipped by an ancestor", layout.size.height.toFloat(), bounds.height, .5f)
        return bounds
    }

    private fun assertHeader() {
        val pill = compose.onNodeWithTag("editor-document-pill").fetchSemanticsNode().boundsInRoot
        val actionGap = with(compose.density) { 6.dp.toPx() }
        for (label in listOf("返回", "保存")) {
            val action = compose.onNodeWithContentDescription(label).fetchSemanticsNode().boundsInRoot
            assertEquals(action.top, pill.top, 1f)
            assertEquals(action.bottom, pill.bottom, 1f)
            assertEquals(actionGap, if (label == "返回") pill.left - action.right else action.left - pill.right, .5f)
        }
        val title = assertTextFullyVisible("editor-document-title", allowHorizontalOverflow = true)
        val details = assertTextFullyVisible("editor-document-details")
        assertEquals(title.left, details.left, .5f)
        assertEquals(with(compose.density) { 12.dp.toPx() }, title.left - pill.left, .5f)
        assertTrue(title.right <= pill.right - with(compose.density) { 12.dp.toPx() } + .5f)
        assertEquals(title.top - pill.top, pill.bottom - details.bottom, 2f)
        val verticalInset = with(compose.density) { 8.dp.toPx() }
        assertTrue(title.top - pill.top >= verticalInset - .5f)
        assertTrue(pill.bottom - details.bottom >= verticalInset - .5f)
    }

    @Test fun portraitHeaderAndTextInsetsAlignAndEdgesRevealIndependently() {
        launch()
        capture("kotlin-editor-portrait")
        assertHeader()
        compose.onNodeWithContentDescription("节点画布", substring = true).performTouchInput {
            swipe(center, center + androidx.compose.ui.geometry.Offset(-90f, 80f))
        }
        compose.onNodeWithTag("editor-reveal-top").assertIsDisplayed()
        compose.onNodeWithTag("editor-reveal-bottom").assertIsDisplayed()
        compose.onNodeWithTag("editor-reveal-left").assertIsDisplayed()
        compose.onNodeWithTag("editor-reveal-right").assertIsDisplayed()
        compose.onNodeWithTag("editor-reveal-top").performClick()
        assertHeader()
        compose.onNodeWithTag("editor-reveal-bottom").assertIsDisplayed()
        compose.onNodeWithTag("editor-reveal-left").assertIsDisplayed().performClick()
        compose.onNodeWithTag("editor-reveal-right").assertIsDisplayed().performClick()
        compose.onNodeWithTag("editor-reveal-bottom").assertIsDisplayed().performClick()
        compose.onNodeWithContentDescription("缩小").assertIsDisplayed()
        compose.onAllNodesWithContentDescription("添加节点").onLast().assertIsDisplayed()
        capture("kotlin-editor-edges")
        compose.onAllNodesWithContentDescription("添加节点").onLast().performClick()
        val canvas = compose.onNodeWithContentDescription("节点画布", substring = true).fetchSemanticsNode().boundsInRoot
        val toolbar = compose.onNodeWithTag("editor-node-toolbar").fetchSemanticsNode().boundsInRoot
        assertTrue("The node toolbar must stay beside the canvas", toolbar.right <= canvas.right)
        assertTrue("The portrait panel must leave usable canvas space", canvas.width >= view.width * .25f)
        capture("kotlin-editor-library-portrait")
    }

    @Test @Config(qualifiers = "w844dp-h390dp-land-xhdpi")
    fun landscapeHeaderKeepsMarginsAndPanelLeavesCanvasVisible() {
        launch("这是一段很长的文件名称用于检查信息药丸的边距与省略处理.mp4")
        capture("kotlin-editor-landscape")
        assertHeader()
        val canvas = compose.onNodeWithContentDescription("节点画布", substring = true)
        val full = canvas.fetchSemanticsNode().boundsInRoot
        compose.onAllNodesWithContentDescription("添加节点").onLast().performClick()
        val reduced = canvas.fetchSemanticsNode().boundsInRoot
        assertTrue(reduced.width >= full.width * .55f)
        assertTrue(reduced.width < full.width)
        val toolbar = compose.onNodeWithTag("editor-node-toolbar").fetchSemanticsNode().boundsInRoot
        assertTrue("The node toolbar must not cover the library", toolbar.right <= reduced.right)
        compose.onNodeWithContentDescription("关闭面板").assertIsDisplayed()
        capture("kotlin-editor-library")
    }

    @Test fun glassLargeTextKeepsSymmetricPillInsets() {
        launch(theme = "liquidGlass", fontSize = 28)
        capture("kotlin-editor-glass-large-text")
        assertHeader()
    }
}
