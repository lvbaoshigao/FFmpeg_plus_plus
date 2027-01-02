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
        if (tag == "editor-document-title")
            assertTrue("Long document titles must retain the readable marquee size",
                with(layout.layoutInput.density) { layout.layoutInput.style.fontSize.toPx() } >=
                    with(compose.density) { 10.dp.toPx() } - .5f)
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
        assertTrue("Document information must remain a long pill", pill.width > pill.height)
        assertTrue("Document information must leave space for surrounding actions",
            pill.width <= with(compose.density) { 180.dp.toPx() } + .5f)
        val actionGap = with(compose.density) { 3.dp.toPx() }
        val screenInset = with(compose.density) { 4.dp.toPx() }
        for (label in listOf("返回", "保存")) {
            compose.onNodeWithContentDescription(label).assertIsDisplayed().assertHasClickAction()
            // Measure the painted pill. The inner Material IconButton semantics
            // are clipped inside the circular Surface rim by a raster pixel.
            val action = compose.onNodeWithTag("editor-header-action-$label").fetchSemanticsNode().boundsInRoot
            assertEquals("$label must remain circular", action.width, action.height, 1f)
            assertEquals("$label must retain the fixed circular action size",
                with(compose.density) { 40.dp.toPx() }, action.width, 1f)
            assertEquals("Document pill must have the same height as $label", action.height, pill.height, 1f)
            assertEquals("Header actions must share the document's vertical centre", action.center.y, pill.center.y, 1f)
            assertTrue("Header actions must remain readable", action.height >= with(compose.density) { 40.dp.toPx() } - 1f)
            if (label == "返回") {
                assertEquals("Back must stay at the upper-left inset", screenInset, action.left, .5f)
                assertEquals("The document pill must follow Back", actionGap, pill.left - action.right, .5f)
            } else {
                assertEquals("Save must stay at the upper-right inset", view.width - screenInset, action.right, .5f)
                assertTrue("The document pill must leave a gap before Save", action.left - pill.right >= actionGap - .5f)
            }
        }
        val title = assertTextFullyVisible("editor-document-title", allowHorizontalOverflow = true)
        val details = assertTextFullyVisible("editor-document-details", allowHorizontalOverflow = true)
        assertEquals(title.left, details.left, .5f)
        val horizontalInset = with(compose.density) { 12.dp.toPx() }
        assertEquals(horizontalInset, title.left - pill.left, .5f)
        assertTrue(title.right <= pill.right - horizontalInset + .5f)
        assertEquals(title.top - pill.top, pill.bottom - details.bottom, 2f)
        val verticalInset = with(compose.density) { EditorHeaderVerticalInset.toPx() }
        assertTrue(title.top - pill.top >= verticalInset - .5f)
        assertTrue(pill.bottom - details.bottom >= verticalInset - .5f)
        assertEquals("Header frame must stay fixed while its text scales",
            with(compose.density) { 40.dp.toPx() }, pill.height, 1f)
    }

    private fun assertSearchWidth() {
        val area = compose.onNodeWithTag("editor-library-search-area").fetchSemanticsNode().boundsInRoot
        val field = compose.onNodeWithTag("editor-library-search").fetchSemanticsNode().boundsInRoot
        assertTrue("The search area must keep a usable width", area.width > 0f)
        assertEquals("Node search must use 80% of its original available area", area.width * .8f, field.width, 1f)
        assertEquals("The shorter search field must remain start aligned", area.left, field.left, 1f)
        if (app.settings.optInt("fontSize") == 17) {
            assertTrue("Node search must remain readable without wasting vertical room",
                field.height in with(compose.density) { 36.dp.toPx() - 1f..44.dp.toPx() + 1f })
        }
    }

    private fun assertZoomAtLeftCenter() {
        val canvas = compose.onNodeWithContentDescription("节点画布", substring = true).fetchSemanticsNode().boundsInRoot
        val zoom = compose.onNodeWithTag("editor-zoom-toolbar").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertEquals("Zoom controls must align to the canvas's left inset",
            canvas.left + with(compose.density) { 8.dp.toPx() }, zoom.left, 1f)
        assertEquals("Zoom controls must follow the middle of the visible canvas", canvas.center.y, zoom.center.y, 1f)
        assertTrue("The whole zoom pill must remain inside the canvas",
            zoom.top >= canvas.top && zoom.bottom <= canvas.bottom && zoom.right <= canvas.right)
    }

    @Test fun portraitHeaderAndTextInsetsAlignAndEdgesRevealIndependently() {
        launch()
        capture("kotlin-editor-portrait")
        assertHeader()
        assertZoomAtLeftCenter()
        compose.onNodeWithContentDescription("节点画布", substring = true).performTouchInput {
            // The left-center area now contains the zoom toolbar. Pan from
            // an exposed canvas region so this remains a real canvas gesture.
            val start = androidx.compose.ui.geometry.Offset(width * .65f, height * .65f)
            swipe(start, start + androidx.compose.ui.geometry.Offset(-90f, 80f))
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
        compose.onNodeWithTag("editor-bottom-toolbar").assertIsDisplayed()
        compose.onNodeWithContentDescription("缩小").assertIsDisplayed()
        assertZoomAtLeftCenter()
        compose.onAllNodesWithContentDescription("添加节点").onLast().assertIsDisplayed()
        capture("kotlin-editor-edges")
        compose.onAllNodesWithContentDescription("添加节点").onLast().performClick()
        assertSearchWidth()
        assertZoomAtLeftCenter()
        val canvas = compose.onNodeWithContentDescription("节点画布", substring = true).fetchSemanticsNode().boundsInRoot
        val toolbar = compose.onNodeWithTag("editor-node-toolbar").fetchSemanticsNode().boundsInRoot
        val panel = compose.onNodeWithTag("editor-panel").fetchSemanticsNode().boundsInRoot
        assertTrue("The node toolbar must stay beside the canvas", toolbar.right <= canvas.right)
        assertTrue("The node toolbar must stay above the bottom panel", toolbar.bottom <= canvas.bottom)
        val bottomTools = compose.onNodeWithTag("editor-bottom-toolbar").fetchSemanticsNode().boundsInRoot
        assertTrue("Node and bottom toolbars must not overlap", toolbar.bottom <= bottomTools.top)
        assertEquals("The portrait canvas must keep the full width", view.width.toFloat(), canvas.width, 1f)
        assertTrue("The portrait panel must leave usable canvas height", canvas.height >= view.height * .44f)
        assertTrue("The portrait panel must open below the canvas", panel.top >= canvas.bottom)
        assertTrue("The portrait panel must use the screen width", panel.width >= view.width * .9f)
        val zoom = compose.onNodeWithContentDescription("缩小").fetchSemanticsNode().boundsInRoot
        assertTrue("Zoom controls must stay above the bottom panel", zoom.bottom <= canvas.bottom)
        val searchLabel = compose.onNodeWithText("搜索节点", useUnmergedTree = true)
        val searchLayouts = mutableListOf<TextLayoutResult>()
        searchLabel.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(searchLayouts)) }
        assertEquals("The search hint must not wrap", 1, searchLayouts.single().lineCount)
        val layout = compose.onNodeWithTag("editor-library-layout").fetchSemanticsNode().boundsInRoot
        val sort = compose.onNodeWithContentDescription("排序").fetchSemanticsNode().boundsInRoot
        assertEquals("Layout and sort controls must stay on one row", layout.center.y, sort.center.y, 1f)
        capture("kotlin-editor-library-portrait")
    }

    @Test @Config(qualifiers = "w844dp-h390dp-land-xhdpi")
    fun landscapeHeaderKeepsMarginsAndPanelLeavesCanvasVisible() {
        launch("这是一段很长的文件名称用于检查信息药丸的边距与省略处理.mp4")
        capture("kotlin-editor-landscape")
        assertHeader()
        assertZoomAtLeftCenter()
        val canvas = compose.onNodeWithContentDescription("节点画布", substring = true)
        val full = canvas.fetchSemanticsNode().boundsInRoot
        compose.onAllNodesWithContentDescription("添加节点").onLast().performClick()
        assertSearchWidth()
        assertZoomAtLeftCenter()
        val reduced = canvas.fetchSemanticsNode().boundsInRoot
        assertTrue(reduced.width >= full.width * .55f)
        assertTrue(reduced.width < full.width)
        val toolbar = compose.onNodeWithTag("editor-node-toolbar").fetchSemanticsNode().boundsInRoot
        assertTrue("The node toolbar must not cover the library", toolbar.right <= reduced.right)
        compose.onNodeWithContentDescription("关闭面板").assertIsDisplayed()
        capture("kotlin-editor-library")
    }

    @Test @Config(qualifiers = "w640dp-h360dp-land-xhdpi")
    fun narrowLandscapeLargeTextUsesBottomPanel() {
        launch(theme = "liquidGlass", fontSize = 28)
        compose.onAllNodesWithContentDescription("添加节点").onLast().performClick()
        val panel = compose.onNodeWithTag("editor-panel").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val canvas = compose.onNodeWithContentDescription("节点画布", substring = true).fetchSemanticsNode().boundsInRoot
        assertTrue("A narrow landscape form must use the full width", panel.width >= view.width * .9f)
        assertTrue("The panel must leave an unobstructed canvas above it", canvas.bottom <= panel.top + 1f)
        compose.onNodeWithContentDescription("关闭面板").assertIsDisplayed()
        assertSearchWidth()
        compose.onAllNodesWithTag("editor-library-card").onFirst().assertIsDisplayed()
        compose.onNodeWithContentDescription("筛选与排序").assertIsDisplayed().performClick()
        compose.onNodeWithTag("editor-library-layout").assertExists()
        compose.onNodeWithContentDescription("筛选与排序").performClick()
        capture("kotlin-editor-narrow-landscape-large-text")
    }

    @Test fun glassLargeTextKeepsSymmetricPillInsets() {
        launch(theme = "liquidGlass", fontSize = 28)
        capture("kotlin-editor-glass-large-text")
        assertHeader()
        assertZoomAtLeftCenter()
    }

    @Test fun portraitLibraryUsesReadableRowsForLargeText() {
        launch(theme = "liquidGlass", fontSize = 28)
        compose.onAllNodesWithContentDescription("添加节点").onLast().performClick()
        assertSearchWidth()
        compose.onNode(hasSetTextAction() and hasAnyAncestor(hasTestTag("editor-library-search")))
            .performTextInput("音频均衡器")
        val title = compose.onNode(hasText("音频均衡器") and hasAnyAncestor(hasTestTag("editor-library-card")),
            useUnmergedTree = true).performScrollTo()
        capture("kotlin-editor-library-portrait-large-text")
        val layouts = mutableListOf<TextLayoutResult>()
        title.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
        val layout = layouts.single()
        val bounds = title.fetchSemanticsNode().boundsInRoot
        val geometry = "size=${layout.size}, bounds=$bounds, paragraphHeight=${layout.multiParagraph.height}, " +
            "lineRight=${layout.getLineRight(0)}, lineBottom=${layout.getLineBottom(0)}, " +
            "overflowWidth=${layout.didOverflowWidth}, overflowHeight=${layout.didOverflowHeight}"
        assertEquals("Large node labels must have enough width", 1, layout.lineCount)
        assertFalse("Large node labels must not need ellipsis: $geometry", layout.isLineEllipsized(0))
        assertEquals("Large node labels must retain every character: $geometry",
            layout.layoutInput.text.length, layout.getLineEnd(0, visibleEnd = true))
        assertTrue("Large node labels must fit their measured width: $geometry",
            layout.getLineLeft(0) >= -.5f && layout.getLineRight(0) <= layout.size.width + .5f)
        assertTrue("Large node labels must fit their measured height: $geometry",
            layout.multiParagraph.height <= layout.size.height + .5f &&
                layout.getLineTop(0) >= -.5f && layout.getLineBottom(0) <= layout.size.height + .5f)
        assertEquals("Large node labels must not be clipped by their card: $geometry",
            layout.size.height.toFloat(), bounds.height, .5f)
        for (index in layout.layoutInput.text.indices) {
            val glyph = layout.getBoundingBox(index)
            assertTrue("Every large-text character must remain inside the label: $geometry, glyph=$glyph",
                glyph.left >= -.5f && glyph.right <= bounds.width + .5f &&
                    glyph.top >= -.5f && glyph.bottom <= bounds.height + .5f)
        }
        val panel = compose.onNodeWithTag("editor-panel").fetchSemanticsNode().boundsInRoot
        val card = compose.onNodeWithTag("editor-library-card").fetchSemanticsNode().boundsInRoot
        assertTrue("Large text must fall back to one readable column", card.width >= panel.width * .8f)
        val textInset = with(compose.density) { 6.dp.toPx() }
        assertTrue("Node text must not touch the top card edge", bounds.top - card.top >= textInset - 1f)
        assertTrue("Node text must not touch the bottom card edge", card.bottom - bounds.bottom >= textInset - 1f)
        assertTrue("Node text must retain horizontal breathing room", bounds.left - card.left >= textInset - 1f)
    }

    @Test fun increasedFontKeepsLibraryLabelsOnOneLine() {
        launch(fontSize = 22)
        compose.onAllNodesWithContentDescription("添加节点").onLast().performClick()
        assertSearchWidth()
        fun assertOneLine(node: SemanticsNodeInteraction) {
            val layouts = mutableListOf<TextLayoutResult>()
            node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
            val layout = layouts.single()
            assertEquals("Library labels should stay on one line at 1.3x font size", 1, layout.lineCount)
            assertTrue("Library labels must keep their full line height: text=${layout.layoutInput.text}, " +
                "paragraph=${layout.multiParagraph.height}, size=${layout.size}", layout.multiParagraph.height <= layout.size.height + .5f)
        }
        val titles = compose.onAllNodesWithTag("editor-library-title", useUnmergedTree = true)
        val count = titles.fetchSemanticsNodes().size
        assertTrue("The library must show node choices", count > 0)
        repeat(count) { assertOneLine(titles[it]) }
        assertOneLine(compose.onNodeWithText("搜索节点", useUnmergedTree = true))
        assertOneLine(compose.onNodeWithText("全部", useUnmergedTree = true))
        val panel = compose.onNodeWithTag("editor-panel").fetchSemanticsNode().boundsInRoot
        val card = compose.onAllNodesWithTag("editor-library-card").onFirst().fetchSemanticsNode().boundsInRoot
        assertTrue("Larger fonts should have a full-width node row", card.width >= panel.width * .8f)
        capture("kotlin-editor-library-portrait-increased-font")
    }
}
