package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.cancel
import org.json.JSONArray
import org.json.JSONObject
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
class SettingsReferenceLayoutTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var app: MobileApp
    private lateinit var view: View

    private fun createApp(theme: String = "liquidGlass", fontSize: Int = 17): MobileApp {
        val context = RuntimeEnvironment.getApplication()
        context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
        File(context.filesDir, "mobile_settings.json").writeText(
            """{"language":"zh","noPreload":true,"autoCheckUpdate":false}"""
        )
        app = compose.runOnUiThread { MobileApp(context) { throw UnsatisfiedLinkError("Host renderer") } }
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); app.loaded && !app.plugins.loading }
        compose.runOnUiThread {
            app.putSettings(navigationPresetValues(theme) + mapOf(
                "language" to "zh", "autoCheckUpdate" to false, "disableAnimations" to true,
                "colorMode" to "light", "fontSize" to fontSize, "pluginsEnabled" to true,
                "navAutoHide" to false,
            ))
        }
        return app
    }

    private fun settings(theme: String = "liquidGlass", fontSize: Int = 17) {
        createApp(theme, fontSize)
        compose.runOnUiThread { app.go("settings") }
        compose.setContent {
            view = LocalView.current
            MobileTheme(app) { Workspace(app, hardwareAccelerated = false) }
        }
        compose.waitForIdle()
    }

    @After fun cleanup() { if (::app.isInitialized) app.scope.cancel() }

    private fun capture(name: String) {
        val image = compose.runOnIdle {
            Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
        }
        val out = File(System.getenv("FFMPEGPP_UI_CAPTURE_DIR") ?: "build/reports/ui", "$name.png")
        out.parentFile!!.mkdirs()
        out.outputStream().use { assertTrue(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        image.recycle()
    }

    private fun roundAction(label: String): SemanticsNodeInteraction {
        val action = compose.onNodeWithContentDescription(label).assertIsDisplayed()
            .assertWidthIsEqualTo(40.dp).assertHeightIsEqualTo(40.dp)
        val bounds = action.fetchSemanticsNode().boundsInRoot
        val touch = action.fetchSemanticsNode().touchBoundsInRoot
        assertTrue("$label keeps a touch region at least as large as its face", touch.width >= bounds.width && touch.height >= bounds.height)
        assertEquals("$label must have a round, square footprint", bounds.width, bounds.height, 1f)
        return action
    }

    private fun singleLine(label: String) {
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(label, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        val text = layouts.single()
        assertEquals("$label must stay on one line", 1, text.lineCount)
        assertTrue("$label must not be clipped vertically", text.multiParagraph.height <= text.size.height + .5f)
    }

    private fun SemanticsNodeInteraction.scrollBy(pixels: Float) {
        performSemanticsAction(SemanticsActions.ScrollBy) { assertTrue(it(0f, pixels)) }
        compose.waitForIdle()
    }

    @Test fun settingsStaySingleColumnAndSearchExpandsFromRoundAction() {
        settings()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        singleLine("设置")
        val titlePill = compose.onNodeWithTag("page-title-pill").assertHeightIsEqualTo(40.dp)
            .fetchSemanticsNode().boundsInRoot
        assertTrue("The settings title must remain a long pill", titlePill.width > titlePill.height)
        assertTrue("The title pill must leave space for the fixed actions",
            titlePill.width <= with(compose.density) { 180.dp.toPx() } + 1f)
        val titleText = compose.onNodeWithText("设置", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val titleInset = with(compose.density) { 12.dp.toPx() }
        assertEquals("The title must keep the shared left inset", titleInset, titleText.left - titlePill.left, 1f)
        assertEquals("The title must keep the shared right inset", titleInset, titlePill.right - titleText.right, 1f)
        val card = compose.onAllNodesWithTag("settings-group-card").onFirst().fetchSemanticsNode().boundsInRoot
        val screenInset = with(compose.density) { 16.dp.toPx() }
        assertEquals("Cards must leave more room at the left screen edge", screenInset, card.left, 1f)
        assertEquals("Cards must leave the same room at the right screen edge", screenInset, view.width - card.right, 1f)
        val heading = compose.onNodeWithTag("settings-group-heading-General").fetchSemanticsNode().boundsInRoot
        val firstRow = compose.onNodeWithTag("settings-row-language").fetchSemanticsNode().boundsInRoot
        assertEquals("Section headings must align with card content", firstRow.left, heading.left, 1f)
        assertTrue("Settings rows must have a comfortable vertical target", firstRow.height >= with(compose.density) { 54.dp.toPx() } - 1f)
        val rows = listOf("语言", "主题与卡片", "图标包与语言包", "背景", "字体").map { label ->
            compose.onNodeWithText(label).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        }
        val minimumWidth = view.width * .75f
        val maximumHeight = with(compose.density) { 56.dp.toPx() }
        rows.forEach { row ->
            assertTrue("Settings rows must use the page width", row.width >= minimumWidth)
            assertTrue("Settings rows must stay compact", row.height <= maximumHeight)
            assertEquals(rows.first().left, row.left, 1f)
            assertEquals(rows.first().right, row.right, 1f)
        }
        assertTrue("Settings must form one vertical column", rows.zipWithNext().all { (a, b) -> a.bottom <= b.top })
        capture("kotlin-settings")
        roundAction("搜索设置").performClick()
        compose.onNode(hasSetTextAction()).assertIsDisplayed().performTextInput("节点")
        compose.onNodeWithText("节点编辑器").assertIsDisplayed()
        capture("kotlin-settings-search")
        compose.onNodeWithContentDescription("关闭搜索").performClick()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        compose.onNodeWithText("语言").assertIsDisplayed()
    }

    @Test @Config(qualifiers = "w320dp-h700dp-xhdpi")
    fun settingsCardsPassUnderFloatingTitleAndSearchAtLargeFont() {
        settings(fontSize = 21)
        val header = compose.onNodeWithTag("settings-floating-header").fetchSemanticsNode().boundsInRoot
        val list = compose.onNodeWithTag("settings-list")
        val viewport = list.fetchSemanticsNode().boundsInRoot
        assertTrue("The settings viewport must extend behind the floating header", viewport.top <= header.top)
        val title = compose.onNodeWithText("设置", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val language = compose.onNodeWithText("语言")
        val row = language.fetchSemanticsNode().boundsInRoot
        val overlap = with(compose.density) { 24.dp.toPx() }
        list.scrollBy(row.top - header.bottom + overlap)
        val moved = language.fetchSemanticsNode().boundsInRoot
        assertTrue("Rows must enter the header region instead of being clipped below it", moved.top < header.bottom)
        assertTrue("The partly covered row continues into the visible content", moved.bottom > header.bottom)
        assertEquals("The title stays anchored while the list scrolls behind it", title,
            compose.onNodeWithText("设置", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot)
        capture("kotlin-settings-top-immersive")
        roundAction("搜索设置").performClick()
        compose.onNode(hasSetTextAction()).assertIsDisplayed().performTextInput("壁纸")
        // A matched detail hint can repeat the destination label in another result.
        compose.onAllNodesWithText("背景").onFirst().assertIsDisplayed()
        capture("kotlin-settings-top-immersive-search")
        compose.onNodeWithContentDescription("关闭搜索").performClick()
        roundAction("搜索设置")
    }

    @Test fun settingsDetailsKeepFloatingBackAndTitleAboveTheirScrollViewport() {
        settings()
        compose.onNodeWithText("主题与卡片").performClick()
        compose.onAllNodesWithTag("selection-field-value", useUnmergedTree = true).onFirst().assertHeightIsEqualTo(36.dp)
        val valueFace = compose.onAllNodesWithTag("selection-field-value", useUnmergedTree = true).onFirst().fetchSemanticsNode().boundsInRoot
        val valueText = compose.onAllNodesWithTag("selection-field-text", useUnmergedTree = true).onFirst().fetchSemanticsNode().boundsInRoot
        val horizontalInset = with(compose.density) { 8.dp.toPx() }
        val verticalInset = with(compose.density) { 4.dp.toPx() }
        assertTrue("Choice text keeps clear space from the pill edge", valueText.left - valueFace.left >= horizontalInset - 1f &&
            valueText.top - valueFace.top >= verticalInset - 1f && valueFace.bottom - valueText.bottom >= verticalInset - 1f)
        val title = compose.onNodeWithText("主题与卡片", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val header = compose.onNodeWithTag("settings-floating-header").fetchSemanticsNode().boundsInRoot
        val content = compose.onNodeWithTag("settings-detail-content")
        assertTrue("Detail cards also scroll beneath the floating title", content.fetchSemanticsNode().boundsInRoot.top <= header.top)
        content.scrollBy(with(compose.density) { 140.dp.toPx() })
        assertEquals(title, compose.onNodeWithText("主题与卡片", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot)
        capture("kotlin-settings-detail-top-immersive")
        roundAction("返回").performClick()
        compose.onNodeWithTag("settings-list").assertIsDisplayed()
    }

    private fun emptyCatalog(source: PluginSource): PluginCatalog {
        val descriptor = JSONObject("""{"schema_version":1,"id":"test.reference","name":"示例工具",
            "description":"离线界面预览","homepage":"https://example.org","modules":"modules.json"}""")
        val index = JSONObject().put("schema_version", 1).put("repository", "test.reference").put("modules", JSONArray())
        return PluginCatalog(source, descriptor, index, 0L)
    }

    @Test fun sourceManagerKeepsRoundSearchAndBottomAddAction() {
        createApp()
        val custom = listOf(
            PluginSource("https://plugins.example.org/studio/repo.json", "stable"),
            PluginSource("https://github.com/example/video-tools"),
        )
        compose.runOnUiThread { app.put("pluginMarketSources", JSONArray(custom.map { it.json() })) }
        compose.setContent {
            view = LocalView.current
            MobileTheme(app) {
                CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground) {
                    Box(Modifier.fillMaxSize()) {
                        WorkspaceBackdrop(app)
                        Box(Modifier.safeDrawingPadding()) { MarketPage(app) { emptyCatalog(it) } }
                    }
                }
            }
        }
        compose.onNodeWithContentDescription("管理插件源").performClick()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        singleLine("管理插件源")
        custom.forEach { compose.onNodeWithText(it.url).assertIsDisplayed() }
        compose.onAllNodesWithText("管理令牌").onFirst().assertHeightIsEqualTo(36.dp)
        compose.onAllNodesWithText("移除").onFirst().assertHeightIsEqualTo(36.dp)
        roundAction("搜索插件源")
        val add = compose.onNodeWithContentDescription("新增软件源").assertIsDisplayed()
            .assertWidthIsEqualTo(44.dp).assertHeightIsEqualTo(44.dp)
        val addBounds = add.fetchSemanticsNode().boundsInRoot
        assertEquals(addBounds.width, addBounds.height, 1f)
        assertTrue("The add action must float at the lower right", addBounds.left > view.width * .7f && addBounds.top > view.height * .7f)
        capture("kotlin-sources")
        roundAction("搜索插件源").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("studio")
        compose.onNodeWithText(custom.first().url).assertIsDisplayed()
        compose.onNodeWithText(custom.last().url).assertDoesNotExist()
        capture("kotlin-sources-search")
        compose.onNodeWithContentDescription("关闭搜索").performClick()
        add.performClick()
        compose.onNodeWithText("添加插件源").assertIsDisplayed()
        compose.onNode(hasText("仓库地址") and hasSetTextAction()).assertIsDisplayed()
    }

    @Test @Config(qualifiers = "w390dp-h700dp-xhdpi")
    fun aboutBrandScalesAwayAsCardsRiseWithoutAClippedViewport() {
        settings(theme = "material", fontSize = 21)
        compose.runOnIdle { app.put("disableAnimations", false) }
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(SettingsGroup.About.ordinal)
        compose.onNodeWithText("关于 FFmpeg++").performClick()
        val brand = compose.onNodeWithTag("about-brand", useUnmergedTree = true)
        val minimumBrandHeight = with(compose.density) { 110.dp.toPx() }
        compose.waitUntil(5_000) { brand.fetchSemanticsNode().boundsInRoot.height >= minimumBrandHeight }
        compose.onNodeWithText("FFmpeg++").assertIsDisplayed()
        singleLine("关于 FFmpeg++")
        singleLine("FFmpeg++")
        val fixed = brand.assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue("The fixed brand must leave space for action cards",
            fixed.height <= with(compose.density) { 160.dp.toPx() })
        val firstAction = compose.onNodeWithText("检查更新").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        capture("kotlin-about")
        val cards = compose.onNodeWithTag("about-cards")
        assertTrue("Cards must scroll under the whole brand area", cards.fetchSemanticsNode().boundsInRoot.top <= fixed.top)
        cards.scrollBy(fixed.height * .25f)
        val shrinking = brand.fetchSemanticsNode().boundsInRoot
        assertTrue("The fixed brand scales down while the first card rises", shrinking.width < fixed.width * .95f)
        val moved = compose.onNodeWithText("检查更新").fetchSemanticsNode().boundsInRoot
        assertEquals("Cards rise by the gesture distance without waiting for a header snap",
            firstAction.top - fixed.height * .25f, moved.top, 2f)
        capture("kotlin-about-collapsing")
        cards.scrollBy(fixed.height)
        compose.onNodeWithText("FFmpeg++").assertDoesNotExist()
        assertTrue("Cards continue into the former brand space",
            compose.onNodeWithText("检查更新").fetchSemanticsNode().boundsInRoot.top < fixed.bottom)
        compose.onNodeWithText("广告").performScrollTo().assertIsDisplayed()
        capture("kotlin-about-scrolled")
        compose.onNodeWithContentDescription("返回").performClick()
        compose.runOnIdle { assertEquals("settings", app.route) }
        compose.onNodeWithText("关于 FFmpeg++").assertIsDisplayed()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
    }

    @Test fun glassAboutRestoresBrandAfterReverseScrollAndReturningFromCredits() {
        settings()
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(SettingsGroup.About.ordinal)
        compose.onNodeWithText("关于 FFmpeg++").performClick()
        compose.onNodeWithContentDescription("设置").assertIsSelected()
        singleLine("关于 FFmpeg++")
        val brandHeight = compose.onNodeWithTag("about-brand", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot.height
        val cards = compose.onNodeWithTag("about-cards")
        cards.scrollBy(brandHeight + with(compose.density) { 48.dp.toPx() })
        compose.onNodeWithText("FFmpeg++").assertDoesNotExist()
        val header = compose.onNodeWithTag("settings-floating-header").fetchSemanticsNode().boundsInRoot
        assertTrue("About cards continue behind the floating page title",
            cards.fetchSemanticsNode().boundsInRoot.top <= header.top)
        assertTrue("The former header strip cannot clip the first action card",
            compose.onNodeWithText("检查更新").fetchSemanticsNode().boundsInRoot.top < header.bottom)
        capture("kotlin-about-glass-scrolled")
        cards.performScrollToIndex(0)
        compose.onNodeWithText("FFmpeg++").assertIsDisplayed()
        compose.onNodeWithText("鸣谢与开源许可").performScrollTo().performClick()
        compose.runOnIdle { assertEquals("credits", app.route) }
        compose.onNodeWithContentDescription("返回").performClick()
        compose.runOnIdle { assertEquals("settings", app.route) }
        compose.onNodeWithTag("about-cards").performScrollToIndex(0)
        compose.onNodeWithTag("about-brand", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("FFmpeg++").assertIsDisplayed()
        capture("kotlin-about-glass-immersive")
    }
}
