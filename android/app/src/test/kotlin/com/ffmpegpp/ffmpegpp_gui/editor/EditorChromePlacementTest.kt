package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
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

/** Exercise chrome in the same page host used by the app, including route and panel changes. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w320dp-h640dp-xhdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class EditorChromePlacementTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var app: MobileApp
    private lateinit var view: View

    private fun launch(fontSize: Int = 17, ai: Boolean = false, hostInset: Int = 0) {
        val context = RuntimeEnvironment.getApplication()
        context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
        app = compose.runOnUiThread { MobileApp(context) { throw UnsatisfiedLinkError("Host renderer") } }
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); app.loaded }
        compose.runOnUiThread {
            app.putSettings(navigationPresetValues("liquidGlass") + mapOf(
                "autoCheckUpdate" to false, "disableAnimations" to true, "language" to "zh",
                "fontSize" to fontSize, "colorMode" to "dark", "aiEnabled" to ai,
                "useNodeEditorLandscape" to false, "nodeMiniMap" to true, "editorToolbarScale" to 1.6,
            ))
            val item = MediaItem("chrome-placement", "placement.mp4",
                "这是一段较长的海岸线预告片文件名称.mp4", "video")
            app.media.add(item)
            app.activeId = item.id
            app.go("editor")
        }
        compose.setContent {
            view = LocalView.current
            MobileTheme(app) {
                // A short landscape window can lose 48dp to Android system chrome.
                // Robolectric reports zero system insets; constrain the real Workspace
                // to that available content area instead of testing EditorPage alone.
                Box(Modifier.fillMaxSize().padding(vertical = hostInset.dp)
                    .testTag("editor-workspace-host")) {
                    Workspace(app, hardwareAccelerated = false)
                }
            }
        }
        compose.waitForIdle()
    }

    @After fun cleanup() { if (::app.isInitialized) app.scope.cancel() }

    private fun capture(suffix: String) {
        val bitmap = compose.runOnIdle {
            Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
        }
        val output = File(System.getenv("FFMPEGPP_UI_CAPTURE_DIR") ?: "build/reports/ui",
            "kotlin-editor-placement-$suffix.png")
        output.parentFile!!.mkdirs()
        output.outputStream().use { assertTrue(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        bitmap.recycle()
    }

    private fun bounds(tag: String): Rect = compose.onNodeWithTag(tag).assertIsDisplayed()
        .fetchSemanticsNode().boundsInRoot

    private fun canvas(): Rect = compose.onNodeWithContentDescription("节点画布", substring = true)
        .assertIsDisplayed().fetchSemanticsNode().boundsInRoot

    private fun assertInside(label: String, inner: Rect, outer: Rect) {
        assertTrue("$label extends outside its available area: $inner versus $outer",
            inner.width > 0 && inner.height > 0 && inner.left >= outer.left - 1f &&
                inner.top >= outer.top - 1f && inner.right <= outer.right + 1f && inner.bottom <= outer.bottom + 1f)
    }

    private fun assertSeparate(firstLabel: String, first: Rect, secondLabel: String, second: Rect) {
        val overlapWidth = minOf(first.right, second.right) - maxOf(first.left, second.left)
        val overlapHeight = minOf(first.bottom, second.bottom) - maxOf(first.top, second.top)
        assertFalse("$firstLabel overlaps $secondLabel: $first versus $second",
            overlapWidth > 1f && overlapHeight > 1f)
    }

    private fun assertActionsFit(tag: String, available: Rect) {
        val matcher = hasClickAction() and hasAnyAncestor(hasTestTag(tag))
        val actions = compose.onAllNodes(matcher, useUnmergedTree = true)
        val count = actions.fetchSemanticsNodes().size
        assertTrue("$tag must expose its controls", count > 0)
        repeat(count) { index ->
            val action = actions[index].assertIsDisplayed()
            val clipped = action.fetchSemanticsNode().boundsInRoot
            val original = action.getUnclippedBoundsInRoot()
            assertInside("$tag action $index", clipped, available)
            // Circular Surface edges can trim a single raster pixel from inner semantics.
            assertEquals("$tag action $index is horizontally clipped",
                with(compose.density) { (original.right - original.left).toPx() }, clipped.width, 1.1f)
            assertEquals("$tag action $index is vertically clipped",
                with(compose.density) { (original.bottom - original.top).toPx() }, clipped.height, 1.1f)
        }
    }

    private fun assertZoomPercentIsComplete() {
        val text = compose.onNodeWithTag("editor-zoom-percent", useUnmergedTree = true)
        val layouts = mutableListOf<TextLayoutResult>()
        text.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
        val layout = layouts.single()
        assertEquals("Zoom percentage must remain on one line", 1, layout.lineCount)
        assertFalse("Zoom percentage must show every digit instead of ellipsis", layout.isLineEllipsized(0))
        assertFalse("Zoom percentage must fit its compact face", layout.hasVisualOverflow)
        assertEquals("Zoom percentage must retain its complete text",
            layout.layoutInput.text.length, layout.getLineEnd(0, visibleEnd = true))
        assertEquals("Zoom percentage must not be clipped by its button", layout.size.height.toFloat(),
            text.fetchSemanticsNode().boundsInRoot.height, 1f)
    }

    private fun assertChromeFits() {
        val host = bounds("editor-workspace-host")
        val canvas = canvas()
        val pills = linkedMapOf(
            "back" to bounds("editor-header-action-返回"),
            "document" to bounds("editor-document-pill"),
            "save" to bounds("editor-header-action-保存"),
            "zoom" to bounds("editor-zoom-toolbar"),
            "bottom" to bounds("editor-bottom-toolbar"),
            "node" to bounds("editor-node-toolbar"),
        )
        val ai = compose.onAllNodesWithTag("editor-header-action-AI 助手").fetchSemanticsNodes()
        if (ai.isNotEmpty()) pills["ai"] = ai.single().boundsInRoot
        pills.forEach { (label, rect) -> assertInside(label, rect, if (label in setOf("zoom", "bottom", "node")) canvas else host) }
        val entries = pills.entries.toList()
        entries.forEachIndexed { index, first ->
            entries.drop(index + 1).forEach { second -> assertSeparate(first.key, first.value, second.key, second.value) }
        }
        val document = checkNotNull(pills["document"])
        assertTrue("The document frame must remain a long pill", document.width > document.height)
        assertTrue("The document frame must leave room for the fixed actions",
            document.width <= with(compose.density) { 180.dp.toPx() } + 1f)
        assertEquals("The document frame must retain the shared header height",
            with(compose.density) { 40.dp.toPx() }, document.height, 1f)
        for (label in listOf("back", "save") + if (ai.isNotEmpty()) listOf("ai") else emptyList()) {
            val action = checkNotNull(pills[label])
            assertEquals("$label must keep a 40dp circular footprint",
                with(compose.density) { 40.dp.toPx() }, action.width, 1f)
            assertEquals("$label must remain circular", action.width, action.height, 1f)
        }
        val title = compose.onNodeWithTag("editor-document-title", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val details = compose.onNodeWithTag("editor-document-details", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val horizontalInset = with(compose.density) { 12.dp.toPx() }
        val verticalInset = with(compose.density) { 4.dp.toPx() }
        assertTrue("Document title must retain left breathing room", title.left - document.left >= horizontalInset - 1f)
        assertTrue("Document title must retain right breathing room", document.right - title.right >= horizontalInset - 1f)
        assertTrue("Document title must not touch the top rim", title.top - document.top >= verticalInset - 1f)
        assertTrue("Document details must not touch the bottom rim", document.bottom - details.bottom >= verticalInset - 1f)
        val bottom = checkNotNull(pills["bottom"])
        assertTrue("Bottom actions must fit a readable five-button group",
            bottom.width <= with(compose.density) { 184.dp.toPx() } + 1f)
        assertEquals("The bottom pill must leave room for readable icons and a surrounding rim",
            with(compose.density) { 40.dp.toPx() }, bottom.height, 1f)
        assertEquals("Bottom group must follow the canvas edge",
            with(compose.density) { 8.dp.toPx() }, canvas.bottom - bottom.bottom, 1f)
        val zoom = checkNotNull(pills["zoom"])
        assertEquals("Zoom must follow the left canvas edge",
            canvas.left + with(compose.density) { 8.dp.toPx() }, zoom.left, 1f)
        assertEquals("Zoom must follow the visible canvas centre", canvas.center.y, zoom.center.y, 1f)
        if (canvas.height >= with(compose.density) { 280.dp.toPx() }) {
            assertTrue("The left zoom group must remain narrow",
                zoom.width <= with(compose.density) { 36.dp.toPx() } + 1f)
            assertEquals("Zoom must retain readable individual controls",
                with(compose.density) { 108.dp.toPx() }, zoom.height, 1f)
        } else {
            assertTrue("A short canvas needs a horizontal zoom group", zoom.width > zoom.height)
            assertEquals("Horizontal zoom must retain the regular control height",
                with(compose.density) { 36.dp.toPx() }, zoom.height, 1f)
        }
        listOf("editor-zoom-toolbar", "editor-bottom-toolbar", "editor-node-toolbar")
            .forEach { assertActionsFit(it, canvas) }
        listOf("editor-header-action-返回", "editor-header-action-保存")
            .forEach { assertActionsFit(it, host) }
        assertZoomPercentIsComplete()
        compose.onAllNodesWithContentDescription("添加节点").assertCountEquals(1)
        val maps = compose.onAllNodesWithTag("editor-minimap").fetchSemanticsNodes()
        maps.forEach { map ->
            assertInside("minimap", map.boundsInRoot, canvas)
            pills.forEach { (label, rect) -> assertSeparate("minimap", map.boundsInRoot, label, rect) }
        }
    }

    @Test fun portraitDefaultPanelAndSelectionKeepControlsSeparate() {
        launch()
        assertChromeFits()
        val defaultHeader = bounds("editor-document-pill")
        assertTrue("Document title must have a long pill whose width follows its text",
            defaultHeader.width > defaultHeader.height && defaultHeader.width <= with(compose.density) { 180.dp.toPx() } + 1f)
        assertEquals("Document pill must match the adjacent circular action height",
            bounds("editor-header-action-返回").height, defaultHeader.height, 1f)
        compose.onNodeWithTag("editor-minimap").assertExists()
        capture("portrait")
        compose.onNodeWithContentDescription("添加节点").performClick()
        compose.onNodeWithTag("editor-panel").assertIsDisplayed()
        assertChromeFits()
        capture("portrait-panel")
        compose.onNodeWithContentDescription("关闭面板").performClick()
        compose.runOnIdle { checkNotNull(app.mcp.editor).selectAll() }
        compose.onNodeWithContentDescription("取消选择").assertIsDisplayed()
        assertChromeFits()
        capture("portrait-selected")
    }

    @Test fun largeTextKeepsDocumentBetweenBackAndSaveAndAiAvailableInMore() {
        launch(fontSize = 28, ai = true)
        assertChromeFits()
        val title = compose.onNodeWithTag("editor-document-title", useUnmergedTree = true)
        val layouts = mutableListOf<TextLayoutResult>()
        title.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
        val layout = layouts.single()
        assertEquals("Document title must remain single line", 1, layout.lineCount)
        assertTrue("Document title needs usable width", layout.size.width > 0)
        assertTrue("Document title must retain its full line height",
            layout.multiParagraph.height <= layout.size.height + .5f)
        compose.runOnIdle {
            val viewport = checkNotNull(app.mcp.editor).view
            viewport.lookAt(viewport.world(viewport.center), 3f)
        }
        compose.onNodeWithTag("editor-zoom-percent", useUnmergedTree = true).assertTextEquals("300%")
        assertZoomPercentIsComplete()
        capture("portrait-large-text-ai")
        compose.onNodeWithContentDescription("更多操作").performClick()
        compose.onNodeWithText("AI 助手").performScrollTo().assertIsDisplayed()
        compose.runOnIdle { assertTrue(app.settings.optBoolean("aiEnabled")) }
    }

    @Test @Config(qualifiers = "w640dp-h320dp-land-xhdpi")
    fun shortLandscapeCanvasKeepsPanelAndActionsUsable() {
        launch(hostInset = 24)
        assertChromeFits()
        capture("landscape-short")
        compose.onNodeWithContentDescription("添加节点").performClick()
        val panel = bounds("editor-panel")
        val canvas = canvas()
        assertTrue("The library must open beside the canvas", panel.left >= canvas.right - 1f)
        assertTrue("The canvas must keep useful width", canvas.width >= view.width * .5f)
        assertChromeFits()
        compose.onNodeWithTag("editor-minimap").assertDoesNotExist()
        compose.onNodeWithContentDescription("关闭面板").assertIsDisplayed().assertHasClickAction()
        capture("landscape-short-panel")
    }

    @Test fun moreKeepsCopyPasteAndAlignmentActionsConnected() {
        launch()
        val session = compose.runOnIdle { checkNotNull(app.mcp.editor) }
        compose.runOnIdle { session.add(session.catalog.byKey.getValue("videoFade"), null) }
        val countBeforePaste = compose.runOnIdle {
            assertEquals(1, session.selected.size)
            session.graph.nodes.size
        }
        compose.onNodeWithContentDescription("更多操作").performClick()
        compose.onNodeWithText("复制").performScrollTo().performClick()
        compose.runOnIdle { assertEquals(1, checkNotNull(session.clipboard).nodes.size) }
        compose.onNodeWithContentDescription("更多操作").performClick()
        compose.onNodeWithText("粘贴").performScrollTo().performClick()
        compose.runOnIdle {
            assertEquals(countBeforePaste + 1, session.graph.nodes.size)
            assertEquals(1, session.selected.size)
        }
        compose.onNodeWithContentDescription("更多操作").performClick()
        compose.onNodeWithText("全选").performScrollTo().performClick()
        compose.onNodeWithContentDescription("更多操作").performClick()
        compose.onNodeWithText("对齐").performScrollTo().performClick()
        compose.onNodeWithText("靠左对齐").performScrollTo().performClick()
        compose.runOnIdle {
            val firstX = session.graph.nodes.first().editorX
            session.graph.nodes.forEach { assertEquals(firstX, it.editorX, .01f) }
        }
        assertChromeFits()
        capture("portrait-context-actions")
    }
}
