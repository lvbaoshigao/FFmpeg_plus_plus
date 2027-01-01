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
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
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

    private fun catalog(source: PluginSource, version: String): PluginCatalog {
        val descriptor = JSONObject("""{"schema_version":1,"id":"test.catalog","name":"创作工具","description":"示例",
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

    private fun market(app: MobileApp, version: String) {
        compose.setContent {
            view = LocalView.current
            MobileTheme(app) {
                CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground) {
                    Box(Modifier.fillMaxSize()) {
                        WorkspaceBackdrop(app)
                        Box(Modifier.safeDrawingPadding()) { MarketPage(app) { catalog(it, version) } }
                    }
                }
            }
        }
        compose.waitUntil(15_000) { compose.onAllNodesWithText("v$version").fetchSemanticsNodes().isNotEmpty() }
        val title = compose.onNodeWithText("响度标准化").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val badge = compose.onNodeWithText("v$version").assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertTrue(title.right < badge.left && title.height > badge.height)
        assertTrue(badge.right < view.width - 25 * view.resources.displayMetrics.density)
    }

    @Test fun marketAdaptsToMonetAndGlassWithoutReopening() {
        val app = app()
        compose.runOnUiThread { app.putSettings(navigationPresetValues("material")) }
        market(app, "1.4.0")
        capture("monet-light")
        compose.runOnIdle { app.put("colorMode", "dark") }
        capture("monet-dark")
        compose.runOnIdle { app.putSettings(navigationPresetValues("liquidGlass")) }
        capture("glass-dark")
        compose.onNode(hasSetTextAction()).performTextInput("video")
        compose.onNodeWithText("画面裁剪").assertIsDisplayed()
        compose.onNodeWithText("响度标准化").assertDoesNotExist()
        compose.onNodeWithContentDescription("清空搜索").performClick()
        compose.onNodeWithText("响度标准化").assertIsDisplayed()
        compose.onNodeWithContentDescription("管理插件源").performClick()
        val sources = compose.onNodeWithContentDescription("新增软件源").assertIsDisplayed().fetchSemanticsNode()
        capture("sources", (sources.root as ViewRootForTest).view)
    }

    @Test @Config(qualifiers = "w320dp-h700dp-xhdpi")
    fun longVersionStaysInTheHeaderAndCanBeReadInDetails() {
        val app = app()
        val longVersion = "1.4.0-rc.1+build.01234567890123456789"
        compose.runOnUiThread { app.put("fontSize", 21) }
        market(app, longVersion)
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
