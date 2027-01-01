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
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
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
            .assertTouchWidthIsEqualTo(48.dp).assertTouchHeightIsEqualTo(48.dp)
        val bounds = action.fetchSemanticsNode().boundsInRoot
        assertEquals("$label must have a round, square footprint", bounds.width, bounds.height, 1f)
        return action
    }

    @Test fun settingsStaySingleColumnAndSearchExpandsFromRoundAction() {
        settings()
        compose.onNode(hasSetTextAction()).assertDoesNotExist()
        val rows = listOf("语言", "主题与卡片", "图标包与语言包", "背景", "字体").map { label ->
            compose.onNodeWithText(label).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        }
        val minimumWidth = view.width * .75f
        val maximumHeight = with(compose.density) { 80.dp.toPx() }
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
        custom.forEach { compose.onNodeWithText(it.url).assertIsDisplayed() }
        roundAction("搜索插件源")
        val add = compose.onNodeWithContentDescription("新增软件源").assertIsDisplayed()
            .assertTouchWidthIsEqualTo(56.dp).assertTouchHeightIsEqualTo(56.dp)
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
    fun aboutBrandStaysFixedWhileActionCardsScroll() {
        settings(theme = "material", fontSize = 21)
        compose.onNode(hasScrollToIndexAction()).performScrollToIndex(SettingsGroup.About.ordinal)
        compose.onNodeWithText("关于 FFmpeg++").performClick()
        val brand = compose.onNodeWithTag("about-brand", useUnmergedTree = true)
        val minimumBrandHeight = with(compose.density) { 120.dp.toPx() }
        compose.waitUntil(5_000) { brand.fetchSemanticsNode().boundsInRoot.height >= minimumBrandHeight }
        compose.onNodeWithText("FFmpeg++").assertIsDisplayed()
        val fixed = brand.assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val firstAction = compose.onNodeWithText("检查更新").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        capture("kotlin-about")
        compose.onNode(hasScrollToIndexAction()).performTouchInput {
            swipe(Offset(center.x, height * .7f), Offset(center.x, height * .2f))
        }
        compose.onNodeWithText("广告").assertIsDisplayed()
        assertEquals("The brand must remain fixed while its action cards scroll", fixed, brand.fetchSemanticsNode().boundsInRoot)
        val moved = compose.onNodeWithText("检查更新").fetchSemanticsNode().boundsInRoot
        assertTrue("The action cards must actually scroll", moved.top < firstAction.top - with(compose.density) { 12.dp.toPx() })
        capture("kotlin-about-scrolled")
    }
}
