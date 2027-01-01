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
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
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
class PluginCardsTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var view: View

    private fun app(): MobileApp {
        val context = RuntimeEnvironment.getApplication()
        context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
        File(context.filesDir, "mobile_settings.json").writeText(
            """{"language":"zh","pluginsEnabled":true,"disableAnimations":true,"colorMode":"light","autoCheckUpdate":false}"""
        )
        val app = compose.runOnUiThread { MobileApp(context) { throw UnsatisfiedLinkError("Offline renderer") } }
        compose.waitUntil(15_000) {
            shadowOf(Looper.getMainLooper()).idle()
            app.loaded && !app.plugins.loading
        }
        return app
    }

    private fun capture(name: String, root: View = view) {
        val bitmap = compose.runOnIdle {
            Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }
        }
        val output = File(System.getenv("FFMPEGPP_UI_CAPTURE_DIR") ?: "build/reports/ui", "kotlin-market-$name.png")
        output.parentFile!!.mkdirs()
        output.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        bitmap.recycle()
    }

    private fun catalog(source: PluginSource, version: String, sourceName: String): PluginCatalog {
        val descriptor = JSONObject("""{"schema_version":1,"id":"test.catalog","name":"$sourceName","description":"示例",
            "homepage":"https://example.org","modules":"modules.json"}""")
        val modules = JSONArray()
        val commit = "a".repeat(40)
        fun entry(tag: String, name: String, summary: String, number: String) {
            modules.put(JSONObject("""{"id":"demo.$tag","schema_version":1,"api_version":1,"name":"$name","summary":"$summary",
                "author":{"name":"Studio"},"version":"$number","app_version":"*","license":"MIT","tags":["$tag"],
                "source":{"repo":"https://github.com/example/demo.git","path":".","commit":"$commit"}}"""))
        }
        entry("audio", "响度标准化", "自动调整不同片段的音量，保持整段音频的听感一致。", version)
        entry("video", "画面裁剪", "按比例裁剪画面，去除上下黑边。", "2.1.3")
        entry("theme", "湖蓝主题", "深浅配色与自适应文字。", "1.0.0")
        val index = JSONObject().put("schema_version", 1).put("repository", "test.catalog").put("modules", modules)
        return PluginCatalog(source, descriptor, index, 0L)
    }

    private fun market(app: MobileApp, version: String, sourceName: String = "创作工具") {
        compose.setContent {
            view = LocalView.current
            MobileTheme(app) {
                CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground) {
                    Box(Modifier.fillMaxSize()) {
                        WorkspaceBackdrop(app)
                        Box(Modifier.safeDrawingPadding()) { MarketPage(app) { catalog(it, version, sourceName) } }
                    }
                }
            }
        }
        compose.waitUntil(15_000) { compose.onAllNodesWithText("v$version").fetchSemanticsNodes().isNotEmpty() }
        val title = compose.onNodeWithText("响度标准化").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val badge = compose.onNodeWithText("v$version").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue(title.right < badge.left && title.height > badge.height)
        assertTrue(badge.right < view.width - 25 * view.resources.displayMetrics.density)
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("响度标准化").performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertEquals("Plugin names must remain on one readable line", 1, layouts.single().lineCount)
        assertTrue("The version badge must leave room for the plugin name",
            badge.width <= 76 * view.resources.displayMetrics.density + 1)
        assertCompactMarketControls()
    }

    private fun textLayout(node: SemanticsNodeInteraction): TextLayoutResult {
        val layouts = mutableListOf<TextLayoutResult>()
        node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        return layouts.single()
    }

    private fun assertCompactMarketControls() {
        val heading = textLayout(compose.onNodeWithText("插件市场").assertIsDisplayed())
        val statistics = "插件源 1 · 插件 3"
        val statisticsNode = compose.onNodeWithText(statistics, useUnmergedTree = true).assertIsDisplayed()
        val statisticsBounds = statisticsNode.fetchSemanticsNode().boundsInRoot
        val statisticsLayout = textLayout(statisticsNode)
        val statisticsGeometry = "size=" + statisticsLayout.size + ", bounds=" + statisticsBounds +
            ", paragraphHeight=" + statisticsLayout.multiParagraph.height
        assertEquals("The source and plugin counts must stay on one line", 1, statisticsLayout.lineCount)
        assertFalse("The source and plugin counts must show without ellipsis: $statisticsGeometry",
            statisticsLayout.isLineEllipsized(0))
        assertEquals("The source and plugin counts must retain every character", statistics.length,
            statisticsLayout.getLineEnd(0, visibleEnd = true))
        assertTrue("The source and plugin counts must fit their measured width: $statisticsGeometry",
            statisticsLayout.getLineLeft(0) >= -.5f &&
                statisticsLayout.getLineRight(0) <= statisticsLayout.size.width + .5f)
        assertTrue("The source and plugin counts must fit their measured height: $statisticsGeometry",
            statisticsLayout.multiParagraph.height <= statisticsLayout.size.height + .5f &&
                statisticsLayout.getLineTop(0) >= -.5f &&
                statisticsLayout.getLineBottom(0) <= statisticsLayout.size.height + .5f)
        assertEquals("The source and plugin counts must not be clipped by an ancestor: $statisticsGeometry",
            statisticsLayout.size.height.toFloat(), statisticsBounds.height, .5f)
        for (index in statistics.indices) {
            val glyph = statisticsLayout.getBoundingBox(index)
            assertTrue("Every statistics character must remain inside its label: $statisticsGeometry, glyph=$glyph",
                glyph.left >= -.5f && glyph.right <= statisticsBounds.width + .5f &&
                    glyph.top >= -.5f && glyph.bottom <= statisticsBounds.height + .5f)
        }
        if (compose.onAllNodesWithTag("page-title-pill").fetchSemanticsNodes().isNotEmpty()) {
            val pill = compose.onNodeWithTag("page-title-pill").assertHeightIsEqualTo(40.dp)
                .fetchSemanticsNode().boundsInRoot
            assertTrue("The market heading must remain a long pill", pill.width > pill.height)
            assertTrue("The market title must leave space for the fixed actions",
                pill.width <= with(compose.density) { 180.dp.toPx() } + 1f)
            val title = compose.onNodeWithText("插件市场", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val inset = with(compose.density) { 12.dp.toPx() }
            assertEquals("The market heading must keep the shared left inset", inset, title.left - pill.left, 1f)
            assertEquals("The market heading must keep the shared right inset", inset, pill.right - title.right, 1f)
            assertTrue("The statistics must clear both horizontal pill rims",
                statisticsBounds.left - pill.left >= inset - 1f &&
                    pill.right - statisticsBounds.right >= inset - 1f)
            val statisticsVerticalInset = with(compose.density) { 4.dp.toPx() }
            assertTrue("The statistics must clear both vertical pill rims",
                statisticsBounds.top - pill.top >= statisticsVerticalInset - 1f &&
                    pill.bottom - statisticsBounds.bottom >= statisticsVerticalInset - 1f)
        }
        assertEquals("The market heading stays on one line", 1, heading.lineCount)
        assertFalse("Actions must leave room for the complete market heading", heading.isLineEllipsized(0))
        val filter = compose.onNodeWithTag("market-source-filter").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue("The source pill must leave space beside it on a phone", filter.width < view.width * .66f)
        val label = textLayout(compose.onNodeWithTag("market-source-label", useUnmergedTree = true))
        assertEquals("The source label remains on one line", 1, label.lineCount)
        val sourceLabel = compose.onNodeWithTag("market-source-label", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val verticalInset = with(compose.density) { 4.dp.toPx() }
        assertTrue("The source label keeps clear space above and below the border",
            sourceLabel.top - filter.top >= verticalInset - 1f && filter.bottom - sourceLabel.bottom >= verticalInset - 1f)
        val install = compose.onNodeWithTag("market-install-demo.audio").fetchSemanticsNode().boundsInRoot
        val details = compose.onNodeWithTag("market-details-demo.audio").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertEquals("Details and download actions must share a vertical center", install.center.y, details.center.y, 1f)
        assertTrue("Details must use the same compact height as download",
            details.height <= install.height + with(compose.density) { 4.dp.toPx() })
        val installLabel = compose.onNode(hasText("下载") and hasAnyAncestor(hasTestTag("market-install-demo.audio")),
            useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        assertTrue("The install pill has one icon gap instead of duplicated spacing",
            install.width - installLabel.width <= 52 * view.resources.displayMetrics.density + 1)
    }

    @Test fun marketAdaptsToMonetAndGlassWithoutReopening() {
        val app = app()
        compose.runOnUiThread { app.putSettings(navigationPresetValues("material")) }
        market(app, "1.4.0")
        capture("monet-light")
        compose.runOnIdle { app.put("colorMode", "dark") }
        assertCompactMarketControls()
        capture("monet-dark")
        compose.runOnIdle { app.putSettings(navigationPresetValues("liquidGlass")) }
        assertCompactMarketControls()
        capture("glass-dark")
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        val search = compose.onNodeWithContentDescription("搜索插件").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertEquals("The search action must have a circular footprint", search.width, search.height, 1f)
        compose.onNodeWithContentDescription("搜索插件").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("video")
        compose.onNodeWithText("画面裁剪").assertIsDisplayed()
        compose.onNodeWithText("响度标准化").assertDoesNotExist()
        compose.onNodeWithContentDescription("清除搜索").performClick()
        compose.onNodeWithText("响度标准化").assertIsDisplayed()
        compose.onNodeWithContentDescription("关闭搜索").performClick()
        compose.onNodeWithContentDescription("管理插件源").performClick()
        compose.onNodeWithText("管理令牌").assertHeightIsEqualTo(36.dp)
        val sources = compose.onNodeWithContentDescription("新增软件源").assertIsDisplayed().fetchSemanticsNode()
        capture("sources", (sources.root as ViewRootForTest).view)
    }

    @Test @Config(qualifiers = "w320dp-h700dp-xhdpi")
    fun longVersionStaysInTheHeaderAndCanBeReadInDetails() {
        val app = app()
        val longVersion = "1.4.0-rc.1+build.01234567890123456789"
        val longSource = "移动端音频视频与色彩调色创作工具插件源"
        compose.runOnUiThread { app.put("fontSize", 21) }
        market(app, longVersion, longSource)
        compose.onNodeWithTag("market-source-filter").performClick()
        val sourceOption = compose.onNodeWithText(longSource, useUnmergedTree = true).assertIsDisplayed()
        val sourceOptionBounds = sourceOption.fetchSemanticsNode().boundsInRoot
        val optionLayout = textLayout(sourceOption)
        val optionGeometry = "size=" + optionLayout.size + ", bounds=" + sourceOptionBounds +
            ", paragraphHeight=" + optionLayout.multiParagraph.height
        assertEquals("The source menu must retain the complete source name", longSource.length,
            optionLayout.getLineEnd(optionLayout.lineCount - 1, visibleEnd = true))
        repeat(optionLayout.lineCount) { line ->
            assertFalse("The source menu must not ellipsize line $line: $optionGeometry",
                optionLayout.isLineEllipsized(line))
            assertTrue("The source menu must contain line $line: $optionGeometry",
                optionLayout.getLineLeft(line) >= -.5f &&
                    optionLayout.getLineRight(line) <= optionLayout.size.width + .5f &&
                    optionLayout.getLineTop(line) >= -.5f &&
                    optionLayout.getLineBottom(line) <= optionLayout.size.height + .5f)
        }
        assertTrue("The full source name must fit vertically: $optionGeometry",
            optionLayout.multiParagraph.height <= optionLayout.size.height + .5f)
        assertEquals("The source menu must not clip the label width: $optionGeometry",
            optionLayout.size.width.toFloat(), sourceOptionBounds.width, .5f)
        assertEquals("The source menu must not clip the label height: $optionGeometry",
            optionLayout.size.height.toFloat(), sourceOptionBounds.height, .5f)
        for (index in longSource.indices) {
            val glyph = optionLayout.getBoundingBox(index)
            assertTrue("The source menu must contain character $index: $optionGeometry, glyph=$glyph",
                glyph.left >= -.5f && glyph.right <= sourceOptionBounds.width + .5f &&
                    glyph.top >= -.5f && glyph.bottom <= sourceOptionBounds.height + .5f)
        }
        capture("complete-source-menu", (sourceOption.fetchSemanticsNode().root as ViewRootForTest).view)
        compose.onNodeWithText(longSource).performClick()
        compose.onNodeWithTag("market-source-filter").assert(
            SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, longSource))
        val sourceLabel = textLayout(compose.onNodeWithTag("market-source-label", useUnmergedTree = true))
        assertEquals(1, sourceLabel.lineCount)
        assertTrue("Long source names use ellipsis instead of stretching the pill", sourceLabel.isLineEllipsized(0))
        assertCompactMarketControls()
        capture("compact")
        compose.onAllNodesWithText("详情").onFirst().performClick()
        compose.onNodeWithText("demo.audio  v$longVersion").assertIsDisplayed()
    }

    @Test fun previewKeepsHostSettingsUntilExplicitApply() {
        val app = app()
        val assets = app.context.assets
        val schemas = PluginSchemas { assets.open("plugin_sdk/$it").bufferedReader().use { it.readText() } }
        val bytes = assets.open("plugin_sdk/examples__material-theme__manifest.json").use { it.readBytes() }
        val manifest = PluginManifest(pluginJson(bytes) as JSONObject, schemas)
        val values = manifest.json.pluginItems("themes").last().getJSONObject("values")
        val pkg = PluginPackage(manifest, mapOf("manifest.json" to bytes), bytes.pluginDigest(), bytes.size)
        val installed = app.scope.async {
            app.plugins.install(pkg)
            app.plugins.enable(app.plugins.installed.single(), emptySet(), true)
        }
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); installed.isCompleted }
        runBlocking { installed.await() }
        compose.runOnUiThread { app.go("plugins") }
        compose.setContent {
            view = LocalView.current
            MobileTheme(app) { Workspace(app, hardwareAccelerated = false) }
        }
        compose.onNodeWithText("v1.0.0").assertIsDisplayed()
        capture("installed")
        compose.onNodeWithText("管理插件").performClick()
        val before = app.settings
        compose.onNodeWithText("暮色").performScrollTo().performClick()
        val sample = compose.onNodeWithText("莫奈").assertIsDisplayed().fetchSemanticsNode()
        capture("preview", (sample.root as ViewRootForTest).view)
        compose.onNodeWithText("查看设置变更", substring = true).performClick()
        compose.onNodeWithText("#FFC8B7FF", substring = true).assertExists()
        compose.onNodeWithText("取消").performClick()
        compose.runOnIdle { assertSame(before, app.settings) }
        compose.onNodeWithText("暮色").performScrollTo().performClick()
        compose.onNodeWithText("应用").performClick()
        compose.waitUntil(15_000) { shadowOf(Looper.getMainLooper()).idle(); app.settings !== before }
        assertTrue(pluginEqual(before.withChanges(pluginThemeSettings(values)), app.settings))
    }
}
