package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Save
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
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
class TitlePillLayoutTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var app: MobileApp
    private lateinit var view: View

    @Before fun prepareApp() {
        app = compose.runOnUiThread {
            val context = RuntimeEnvironment.getApplication()
            context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
            MobileApp(context) { throw UnsatisfiedLinkError("No Android ABI in host renderer") }
        }
        compose.waitUntil(15_000) {
            shadowOf(Looper.getMainLooper()).idle()
            app.loaded
        }
        compose.runOnUiThread {
            app.putSettings(mapOf("language" to "zh", "themePreset" to "liquidGlass",
                "disableAnimations" to true, "autoCheckUpdate" to false))
        }
    }

    @After fun releaseApp() {
        if (::app.isInitialized) app.scope.cancel()
    }

    private fun assertLine(label: String, pill: Rect, complete: Boolean = true): TextLayoutResult {
        val node = compose.onNode(hasText(label) and hasAnyAncestor(hasTestTag("page-title-pill")),
            useUnmergedTree = true)
        val bounds = node.fetchSemanticsNode().boundsInRoot
        val layouts = mutableListOf<TextLayoutResult>()
        node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
        val layout = layouts.single()
        val geometry = "$label: size=${layout.size}, bounds=$bounds, paragraphHeight=${layout.multiParagraph.height}"
        assertEquals("$geometry must remain on one line", 1, layout.lineCount)
        if (complete) {
            assertFalse("$geometry must fit without ellipsis", layout.isLineEllipsized(0))
            assertEquals("$geometry must retain every character", label.length, layout.getLineEnd(0, visibleEnd = true))
        }
        assertTrue("$geometry must fit its measured width",
            layout.getLineLeft(0) >= -.5f && layout.getLineRight(0) <= layout.size.width + .5f)
        assertTrue("$geometry must fit its measured height",
            layout.multiParagraph.height <= layout.size.height + .5f &&
                layout.getLineTop(0) >= -.5f && layout.getLineBottom(0) <= layout.size.height + .5f)
        val horizontalInset = with(compose.density) { 12.dp.toPx() } - .5f
        val verticalInset = with(compose.density) { 4.dp.toPx() } - .5f
        assertTrue("$geometry must clear both horizontal rims",
            bounds.left - pill.left >= horizontalInset && pill.right - bounds.right >= horizontalInset)
        assertTrue("$geometry must clear both vertical rims",
            bounds.top - pill.top >= verticalInset && pill.bottom - bounds.bottom >= verticalInset)
        if (complete) for (index in label.indices) {
            val glyph = layout.getBoundingBox(index)
            assertTrue("$geometry must contain character $index: $glyph",
                glyph.left >= -.5f && glyph.right <= bounds.width + .5f &&
                    glyph.top >= -.5f && glyph.bottom <= bounds.height + .5f)
        }
        return layout
    }

    @Test fun titleWidthFollowsTextWhileActionsAndInsetsStayAligned() {
        val title = mutableStateOf("设置")
        val subtitle = mutableStateOf<String?>(null)
        val fontScale = mutableFloatStateOf(1f)
        val caption = mutableStateOf("短标题 · 100%")
        compose.setContent {
            val density = LocalDensity.current
            view = LocalView.current
            MaterialTheme {
                CompositionLocalProvider(LocalMobile provides app, LocalStyle provides Appearance.Glass,
                    LocalMotionDisabled provides true,
                    LocalDensity provides Density(density.density, fontScale.floatValue)) {
                    Column(Modifier.width(320.dp).background(MaterialTheme.colorScheme.background)) {
                        CompositionLocalProvider(LocalDensity provides Density(density.density, 1f)) {
                            Text(caption.value, Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                                style = MaterialTheme.typography.bodySmall)
                        }
                        PageHeader(title.value, subtitle.value, onBack = {}) {
                            LiquidIconButton({}, Modifier.testTag("fixed-title-save")) {
                                Icon(Icons.Rounded.Save, "保存")
                            }
                        }
                    }
                }
            }
        }
        data class Example(val title: String, val subtitle: String?, val scale: Float, val caption: String,
            val complete: Boolean = true)
        val examples = listOf(
            Example("设置", null, 1f, "短标题 · 100%"),
            Example("插件市场", null, 1f, "四字标题 · 100%"),
            Example("设置", "常用设置", 1f, "短标题与副标题 · 100%"),
            Example("设置", "常用设置", 1.8f, "短标题与副标题 · 180%"),
            Example("音频处理与输出设置", "高级选项", 1f, "长标题与副标题 · 100%"),
            Example("音频处理与输出设置", "高级选项", 1.8f, "长标题与副标题 · 180%"),
            Example("Plugin market", null, 1f, "英文标题 · 100%"),
            Example("插件市场", "管理插件", 1f, "正常副标题 · 100%"),
            Example("插件市场", "查看安装以及管理所有来源提供的音频视频处理插件", 1f, "超长副标题 · 100%"),
            Example("Audio and video processing configuration", null, 1f, "超长英文标题 · 100%", false),
        )
        var basePill: Rect? = null
        var baseBack: Rect? = null
        var baseSave: Rect? = null
        val widths = mutableMapOf<String, Float>()
        val fontSizes = mutableMapOf<String, Float>()
        val captures = mutableListOf<Bitmap>()
        for (example in examples) {
            compose.runOnIdle {
                title.value = example.title
                subtitle.value = example.subtitle
                fontScale.floatValue = example.scale
                caption.value = example.caption
            }
            val pill = compose.onNodeWithTag("page-title-pill").assertHeightIsEqualTo(40.dp)
                .fetchSemanticsNode().boundsInRoot
            assertTrue("Text headings must remain elongated capsules", pill.width > pill.height)
            assertTrue("Text headings must leave room for the adjacent actions",
                pill.width <= with(compose.density) { 180.dp.toPx() } + .5f)
            val back = compose.onNode(hasContentDescription("返回") and hasClickAction())
                .fetchSemanticsNode().boundsInRoot
            val save = compose.onNodeWithTag("fixed-title-save").fetchSemanticsNode().boundsInRoot
            if (basePill == null) {
                basePill = pill; baseBack = back; baseSave = save
            } else {
                assertEquals("Title content must not move its left edge", basePill.left, pill.left, .5f)
                assertEquals("Title content must not move its top edge", basePill.top, pill.top, .5f)
                assertEquals("Title content must not move Back", baseBack, back)
                assertEquals("Title content must not move Save", baseSave, save)
            }
            assertEquals("Save must keep its circular footprint", save.width, save.height, 1f)
            assertEquals("Back must keep its circular footprint", back.width, back.height, 1f)
            assertEquals("The title face must stay as tall as Save", save.height, pill.height, 1f)
            assertEquals("Back and title must share a vertical centre", back.center.y, pill.center.y, 1f)
            assertEquals("Save and title must share a vertical centre", save.center.y, pill.center.y, 1f)
            val fittedTitle = assertLine(example.title, pill, example.complete)
            val renderedFontSize = with(fittedTitle.layoutInput.density) { fittedTitle.layoutInput.style.fontSize.toPx() }
            assertTrue("Headings must keep a readable size when width is capped",
                renderedFontSize >= with(compose.density) { 12.dp.toPx() } - .5f)
            widths[example.caption] = pill.width
            fontSizes[example.caption] = renderedFontSize
            if (example.subtitle != null) {
                assertLine(example.subtitle, pill, complete = false)
            }
            captures += compose.runOnIdle {
                Bitmap.createBitmap(with(compose.density) { 320.dp.roundToPx() },
                    with(compose.density) { 96.dp.roundToPx() }, Bitmap.Config.ARGB_8888)
                    .also { view.draw(Canvas(it)) }
            }
        }
        assertTrue("Four characters must get more width than two",
            widths.getValue("四字标题 · 100%") > widths.getValue("短标题 · 100%"))
        assertTrue("A longer heading must grow until the width limit",
            widths.getValue("长标题与副标题 · 100%") > widths.getValue("四字标题 · 100%"))
        assertEquals("A long subtitle must not widen the title pill",
            widths.getValue("正常副标题 · 100%"), widths.getValue("超长副标题 · 100%"), .5f)
        assertEquals("A long subtitle must not shrink the main heading",
            fontSizes.getValue("正常副标题 · 100%"), fontSizes.getValue("超长副标题 · 100%"), .5f)
        val atlas = Bitmap.createBitmap(captures.first().width, captures.sumOf { it.height }, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(atlas)
        var top = 0f
        captures.forEach { frame -> canvas.drawBitmap(frame, 0f, top, null); top += frame.height; frame.recycle() }
        val out = File(System.getenv("FFMPEGPP_UI_CAPTURE_DIR") ?: "build/reports/ui",
            "kotlin-dynamic-title-pill-size-and-text.png")
        out.parentFile!!.mkdirs()
        out.outputStream().use { assertTrue(atlas.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        atlas.recycle()
    }
}
