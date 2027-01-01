package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.view.View
import android.view.WindowManager
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.ViewRootForTest
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.dp
import androidx.core.graphics.ColorUtils
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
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
@Config(sdk = [35], application = Application::class, qualifiers = "w320dp-h640dp-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class MonetMenuTest {
    @get:Rule val compose = createComposeRule()

    private fun launch(fontSize: Int): MobileApp {
        val app = compose.runOnUiThread {
            val context = RuntimeEnvironment.getApplication()
            context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
            MobileApp(context) { throw UnsatisfiedLinkError("No Android ABI in host renderer") }
        }
        compose.waitUntil(15_000) {
            shadowOf(Looper.getMainLooper()).idle()
            app.loaded
        }
        compose.runOnUiThread {
            app.putSettings(navigationPresetValues("material") + mapOf("language" to "zh",
                "autoCheckUpdate" to false, "disableAnimations" to true, "fontSize" to fontSize, "colorMode" to "system"))
        }
        return app
    }

    @Test fun narrowScreenMenusExposeSelectionAndSaveUnderlyingValues() {
        val app = launch(22)
        var params = JSONObject().put("mode", "auto")
        compose.setContent {
            MobileTheme(app) {
                Column {
                    ChoiceSetting(app, "colorMode", "明暗外观", "system",
                        listOf("system" to "跟随系统", "light" to "浅色", "dark" to "深色"))
                    ParamForm(app, null, params) { params = it }.Choice("mode", "模式", "Mode",
                        listOf("auto", "manual"), display = { if (it == "auto") "自动" else "手动" })
                }
            }
        }
        compose.onNodeWithText("明暗外观").performClick()
        compose.onNode(hasText("跟随系统") and isSelected()).assertIsDisplayed()
        compose.onNodeWithText("深色").assertIsNotSelected().performClick()
        compose.onNodeWithText("浅色").assertDoesNotExist()
        compose.runOnIdle { assertEquals("dark", app.settings.optString("colorMode")) }
        compose.onNodeWithText("模式").performClick()
        compose.onNode(hasText("自动") and isSelected()).assertIsDisplayed()
        compose.onNodeWithText("手动").assertIsNotSelected().performClick()
        compose.runOnIdle { assertEquals("manual", params.optString("mode")) }
    }

    @Test fun glassAndMonetAnchorChoiceAtRightEvenNearBottomOfScreen() {
        val app = launch(22)
        lateinit var root: View
        compose.setContent {
            root = LocalView.current
            MobileTheme(app) {
                Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).padding(12.dp),
                    verticalArrangement = Arrangement.Bottom) {
                    ChoiceSetting(app, "probeThreads", "解析线程数", 1, (1..12).map { it to "线程 $it" },
                        hint = "批量导入时同时解析的文件数。")
                }
            }
        }
        for (theme in listOf("material", "liquidGlass")) {
            compose.runOnIdle { app.putSettings(navigationPresetValues(theme) + ("probeThreads" to 12)) }
            val label = compose.onNodeWithText("解析线程数", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val field = compose.onNodeWithText("线程 12", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            assertTrue("Field must stay beside the label: $field $label", field.left > label.right)
            val hint = compose.onNodeWithText("批量导入时同时解析的文件数。", useUnmergedTree = true)
                .fetchSemanticsNode().boundsInRoot
            assertTrue("Expected one horizontal row", field.center.y in label.top..hint.bottom)
            compose.onNodeWithText("解析线程数").assertHeightIsAtLeast(36.dp).performClick()
            val selected = compose.onNode(hasText("线程 12") and isSelected()).assertIsDisplayed()
            val popup = (selected.fetchSemanticsNode().root as ViewRootForTest).view
            compose.runOnIdle {
                val placement = popup.rootView.layoutParams as WindowManager.LayoutParams
                assertTrue("Menu should appear above the bottom field", placement.y + popup.height <= field.top)
                assertTrue("Menu must be anchored to the value", placement.x <= field.left &&
                    placement.x + popup.width >= field.right)
            }
            captureMenu(root, selected, "$theme-thread-menu")
            compose.onNodeWithText("线程 2").performScrollTo().performClick()
            compose.runOnIdle { assertEquals(2, app.settings.get("probeThreads")) }
        }
    }

    @Test @Config(qualifiers = "w600dp-h640dp-mdpi")
    fun shortChoicesStayCompactAndAllowMoreRoomForLongValues() {
        val app = launch(17)
        compose.setContent {
            MobileTheme(app) {
                Column(Modifier.fillMaxWidth().padding(16.dp)) {
                    ChoiceDropdown("明暗外观", listOf("浅色", "深色"), "浅色", { it }) { }
                    ChoiceDropdown("编码器", listOf("AV1 (MediaCodec)"), "AV1 (MediaCodec)", { it }) { }
                }
            }
        }
        val short = compose.onNodeWithText("浅色", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val long = compose.onNodeWithText("AV1 (MediaCodec)", useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
        val row = compose.onNodeWithText("明暗外观")
        val right = row.fetchSemanticsNode().boundsInRoot.right
        assertTrue("Short values should keep their compact natural width", right - short.left <= 84f)
        assertTrue("Longer values need a wider box", long.left < short.left)
        row.performClick()
        val item = compose.onNode(hasText("浅色") and isSelected()).assertIsDisplayed()
        val popup = (item.fetchSemanticsNode().root as ViewRootForTest).view
        compose.runOnIdle {
            val placement = popup.rootView.layoutParams as WindowManager.LayoutParams
            assertTrue("Expected a compact menu for two short choices", popup.width in 96..136)
            // The row reserves a 2 dp inset at the trailing edge. This test uses mdpi.
            assertEquals("Align short menus to the right edge of the field", right - 2f,
                (placement.x + popup.width).toFloat(), 1f)
            assertTrue("Menu should cover the field width", placement.x <= short.left &&
                placement.x + popup.width >= short.right)
        }
    }

    @Test fun longChoicesWrapCompletelyInsideCardsAndMenus() {
        val app = launch(22)
        val title = "视频编码方式与硬件加速策略"
        val choices = listOf("AV1 硬件加速编码（MediaCodec，保留完整显示名称）",
            "软件编码（最高画面质量与兼容性）")
        val selected = androidx.compose.runtime.mutableStateOf(choices.first())
        lateinit var root: View
        compose.setContent {
            root = LocalView.current
            MobileTheme(app) {
                Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background).padding(12.dp)) {
                    Panel {
                        ChoiceDropdown(title, choices, selected.value, { it },
                            detail = { "完整编码器名称与说明都可换行显示，选择后保存原始值。" }) { selected.value = it }
                    }
                }
            }
        }
        fun assertComplete(node: SemanticsNodeInteraction) {
            val layouts = mutableListOf<TextLayoutResult>()
            node.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { assertTrue(it(layouts)) }
            val text = layouts.single()
            val bounds = node.fetchSemanticsNode().boundsInRoot
            assertEquals("The complete choice must remain visible", text.layoutInput.text.length,
                text.getLineEnd(text.lineCount - 1, visibleEnd = true))
            for (line in 0 until text.lineCount) {
                assertTrue("Choices must wrap instead of ellipsizing", !text.isLineEllipsized(line))
                assertTrue("Every line must remain within the text width",
                    text.getLineLeft(line) >= -.5f && text.getLineRight(line) <= text.size.width + .5f)
            }
            assertTrue("The choice must retain every line vertically",
                text.multiParagraph.height <= bounds.height + .5f)
        }
        for (theme in listOf("material", "liquidGlass")) {
            compose.runOnIdle {
                app.putSettings(navigationPresetValues(theme))
                selected.value = choices.first()
            }
            assertComplete(compose.onNodeWithText(title, useUnmergedTree = true))
            assertComplete(compose.onNodeWithTag("selection-field-text", useUnmergedTree = true))
            val closed = compose.runOnIdle {
                Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }
            }
            save(closed, "kotlin-$theme-flat-long-choice")
            compose.onNodeWithText(title).performClick()
            val option = compose.onNode(hasText(choices.first()) and isSelected()).assertIsDisplayed()
            assertComplete(compose.onNode(hasText(choices.first()) and hasAnyAncestor(isSelected()), useUnmergedTree = true))
            captureMenu(root, option, "kotlin-$theme-complete-choice-menu")
            compose.onNodeWithText(choices.last()).assertIsNotSelected().performClick()
            compose.runOnIdle { assertEquals(choices.last(), selected.value) }
            assertComplete(compose.onNodeWithTag("selection-field-text", useUnmergedTree = true))
        }
    }

    @Test fun absoluteScaleCanLeaveOneDimensionBlankAndRecoverFromMissingBoth() {
        val app = launch(17)
        val params = androidx.compose.runtime.mutableStateOf(JSONObject().put("media_type", "image")
            .put("scale_mode", "absolute").put("target_w", 640).put("target_h", 360))
        compose.setContent {
            MobileTheme(app) { Column {
                ParamForm(app, "imageScale", params.value) { params.value = it }.ImageFields()
            } }
        }
        val inputs = compose.onAllNodes(hasSetTextAction())
        inputs[0].performTextClearance()
        compose.onNodeWithText("按原图比例计算").assertIsDisplayed()
        compose.runOnIdle {
            assertTrue(!params.value.has("target_w"))
            assertEquals(360, params.value.getInt("target_h"))
        }
        inputs[1].performTextClearance()
        compose.onAllNodesWithText("至少填写宽度或高度").assertCountEquals(2)
        inputs[0].performTextInput("1280")
        compose.onNodeWithText("按原图比例计算").assertIsDisplayed()
        compose.runOnIdle {
            assertEquals(1280, params.value.getInt("target_w"))
            assertTrue(!params.value.has("target_h"))
        }
    }

    @Test fun modelSearchStaysInTheAnchoredMenuAndFiltersLongLists() {
        val app = launch(17)
        val profile = AiProfile("local", "本机", models = (1..100).map { AiModel("m$it", "对话 $it") })
        compose.runOnUiThread { app.putSettings(mapOf("activeAiProfileId" to profile.id,
            "aiProfiles" to org.json.JSONArray().put(profile.publicJson()))) }
        compose.setContent { MobileTheme(app) { ChatPage(app) } }
        compose.onNodeWithText("模型").performClick()
        compose.onNode(hasContentDescription("搜索模型") and hasSetTextAction()).performTextInput("m100")
        compose.onNodeWithText("对话 100").assertIsDisplayed().performClick()
        compose.onNode(hasContentDescription("搜索模型") and hasSetTextAction()).assertDoesNotExist()
        compose.onNodeWithText("本机 / 对话 100").assertIsDisplayed()
        compose.onNodeWithText("模型").performClick()
        compose.onNode(hasText("对话 100") and isSelected()).assertIsDisplayed()
        compose.onNodeWithText("跟随默认").performClick()
        compose.onNodeWithText("本机 / 对话 1").assertIsDisplayed()
    }

    @Test fun pluginLanguageDropdownSavesTheLanguageCodeAndKeepsManagementAvailable() {
        val app = launch(17)
        compose.runOnUiThread { app.put("pluginsEnabled", true) }
        compose.setContent { MobileTheme(app) { Column { PluginAppearanceRows(app) } } }
        compose.onNodeWithText("语言包").performClick()
        compose.onNode(hasText("简体中文") and isSelected()).assertIsDisplayed()
        compose.onNodeWithText("English").performClick()
        compose.runOnIdle { assertEquals("en", app.settings.getString("language")) }
        compose.onNodeWithText("Manage plugins").assertIsDisplayed().assertIsEnabled()
    }

    @Test fun changingChoicesToEmptyDismissesPopupAndDisablesField() {
        val app = launch(17)
        val choices = androidx.compose.runtime.mutableStateOf(listOf("第一项", "第二项"))
        compose.setContent {
            MobileTheme(app) {
                ChoiceDropdown("来源", choices.value, "第一项", { it }) { error("Unexpected selection") }
            }
        }
        val row = compose.onNodeWithText("来源")
        row.performClick()
        compose.onNodeWithText("第二项").assertIsDisplayed()
        compose.runOnIdle { choices.value = emptyList() }
        row.assertIsNotEnabled()
        compose.onNodeWithText("第二项").assertDoesNotExist()
    }

    @Test @Config(qualifiers = "w390dp-h844dp-xhdpi")
    fun workspaceMenusUseAnchoredPopupsInLightAndDarkModes() {
        val app = launch(17)
        compose.runOnUiThread {
            app.putSettings(mapOf("useDynamicColor" to false, "useThemeColor" to true, "themeColor" to 0xff006b61L))
            app.media.add(MediaItem("lake", "lake.mp4", "湖畔日出.mp4", "video",
                JSONObject().put("resolution", "3840×2160").put("duration", 83).put("size_mb", 418)))
            app.media.add(MediaItem("shore", "shore.wav", "海岸环境音.wav", "audio",
                JSONObject().put("duration", 57).put("size_mb", 11)))
        }
        lateinit var root: View
        compose.setContent {
            root = LocalView.current
            // root.draw(Canvas(bitmap)) does not run the GPU backdrop shaders.
            MobileTheme(app) { Workspace(app, hardwareAccelerated = false) }
        }
        compose.onNodeWithContentDescription("项目操作").performClick()
        val select = compose.onNodeWithText("全选").assertIsDisplayed().assertIsEnabled()
        captureMenu(root, select, "monet-project-menu")
        select.performClick()
        compose.onNodeWithContentDescription("设置").performClick()
        compose.runOnIdle { app.put("colorMode", "dark") }
        compose.onNodeWithText("主题与卡片").performClick()
        compose.onNodeWithText("明暗外观").performClick()
        val current = compose.onNode(hasText("深色") and isSelected()).assertIsDisplayed()
        captureMenu(root, current, "monet-settings-menu")
        compose.onNodeWithText("浅色").performClick()
        compose.onNodeWithText("明暗外观").performClick()
        val lightMonet = compose.onNode(hasText("浅色") and isSelected()).assertIsDisplayed()
        captureMenu(root, lightMonet, "monet-light-settings-menu")
        lightMonet.performClick()
        compose.onNodeWithText("主题样式").performClick()
        compose.onNodeWithText("液态玻璃").performClick()
        compose.onNodeWithText("明暗外观").performClick()
        val light = compose.onNode(hasText("浅色") and isSelected()).assertIsDisplayed()
        captureMenu(root, light, "glass-settings-menu")
    }

    @Test @Config(qualifiers = "w390dp-h844dp-night-xhdpi")
    fun neutralBackgroundAndBlackPreferenceFollowResolvedAppearance() {
        val app = launch(17)
        compose.runOnUiThread {
            app.putSettings(mapOf("useDynamicColor" to false, "useThemeColor" to true,
                "themeColor" to 0xff006b61L, "pureBlackBackground" to false))
        }
        lateinit var root: View
        compose.setContent {
            root = LocalView.current
            MobileTheme(app) { Workspace(app, hardwareAccelerated = false) }
        }
        compose.onNodeWithContentDescription("设置").performClick()
        compose.onNodeWithText("主题与卡片").performClick()
        val toggle = compose.onNodeWithText("纯黑背景")
        fun checkBackdrop(name: String, color: Int) {
            val page = compose.runOnIdle {
                Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }
            }
            for (y in listOf(4, page.height / 2, page.height - 4)) assertEquals(name, color, page.getPixel(1, y))
            save(page, name)
        }
        // System night mode must expose the same switch as an explicit dark setting.
        compose.onNodeWithText("跟随系统").assertIsDisplayed()
        toggle.assertIsOff().performClick()
        toggle.assertIsOn()
        compose.onNodeWithText("明暗外观").performClick()
        compose.onNodeWithText("浅色").performClick()
        toggle.assertDoesNotExist()
        checkBackdrop("background-light", android.graphics.Color.WHITE)
        compose.onNodeWithText("明暗外观").performClick()
        compose.onNodeWithText("深色").performClick()
        toggle.assertIsOn()
        checkBackdrop("background-black", android.graphics.Color.BLACK)
        toggle.performClick().assertIsOff()
        checkBackdrop("background-gray", 0xff1c1c1e.toInt())
        compose.runOnIdle { app.putSettings(navigationPresetValues("liquidGlass")) }
        checkBackdrop("glass-background-gray", 0xff1c1c1e.toInt())
        toggle.performClick()
        compose.runOnIdle { app.put("themeColor2", 0xff5377f0L) }
        checkBackdrop("glass-background-black", android.graphics.Color.BLACK)
        compose.runOnIdle {
            assertTrue(app.settings.getBoolean("pureBlackBackground"))
            assertEquals(0xff5377f0L, app.settings.getLong("themeColor2"))
            app.putSettings(mapOf("colorMode" to "light", "useDynamicColor" to true))
        }
        toggle.assertDoesNotExist()
        checkBackdrop("glass-background-light", android.graphics.Color.WHITE)
    }

    private fun captureMenu(root: View, item: SemanticsNodeInteraction, name: String) {
        // A Compose popup lives in its own window. Reuse its actual anchor offsets on the host canvas.
        val popup = (item.fetchSemanticsNode().root as ViewRootForTest).view
        val image = compose.runOnIdle {
            val params = popup.rootView.layoutParams as WindowManager.LayoutParams
            check(root !== popup && popup.width > 0 && popup.height > 0)
            check(params.x >= 0 && params.y >= 0 && params.x + popup.width <= root.width &&
                params.y + popup.height <= root.height)
            Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also {
                val canvas = Canvas(it)
                root.draw(canvas)
                canvas.translate(params.x.toFloat(), params.y.toFloat())
                popup.draw(canvas)
            }
        }
        save(image, name)
    }

    @Test @Config(qualifiers = "w390dp-h844dp-xhdpi")
    fun customPairCanBeEditedCancelledAndRestoredAfterDynamicColor() {
        val app = launch(17)
        compose.runOnUiThread {
            app.putSettings(mapOf("themeColor" to 0xff005544L, "themeColor2" to 0xff770077L,
                "useThemeColor" to true, "useDynamicColor" to true, "colorMode" to "light"))
        }
        lateinit var root: View
        lateinit var scheme: ColorScheme
        compose.setContent {
            root = LocalView.current
            MobileTheme(app) {
                scheme = MaterialTheme.colorScheme
                Workspace(app, hardwareAccelerated = false)
            }
        }
        fun source(label: String) {
            compose.onNodeWithText("莫奈取色").performClick()
            compose.onNodeWithText(label).performClick()
        }
        fun capture(name: String, dialog: View? = null) {
            val image = compose.runOnIdle {
                Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also {
                    val canvas = Canvas(it)
                    root.draw(canvas)
                    assertEquals(scheme.background.toArgb(), it.getPixel(1, it.height / 2))
                    if (dialog != null) {
                        val params = dialog.rootView.layoutParams as WindowManager.LayoutParams
                        canvas.drawARGB((params.dimAmount * 255).toInt(), 0, 0, 0)
                        canvas.translate((root.width - dialog.width) / 2f, (root.height - dialog.height) / 2f)
                        dialog.draw(canvas)
                    }
                }
            }
            save(image, name)
        }
        compose.onNodeWithContentDescription("设置").performClick()
        compose.onNodeWithText("主题与卡片").performClick()
        source("自定义双色")
        compose.onNodeWithText("渐变主题色").assertDoesNotExist()
        val original = compose.runOnIdle { scheme }
        val input = compose.onNode(hasSetTextAction())
        val apply = compose.onNodeWithText("应用")
        compose.onNodeWithText("主色").performClick()
        input.performTextReplacement("#abcX01")
        apply.assertIsNotEnabled()
        compose.onNodeWithContentDescription("#5E6AD2").performClick()
        apply.assertIsEnabled().performClick()
        compose.onNodeWithText("#5E6AD2").assertIsDisplayed()
        val first = compose.runOnIdle { scheme }
        assertTrue(original.primary != first.primary)
        assertEquals(original.secondaryContainer, first.secondaryContainer)
        compose.onNodeWithText("辅色").performClick()
        compose.onNodeWithContentDescription("色相").performSemanticsAction(SemanticsActions.SetProgress) { it(.79f) }
        input.assert(!hasText(rgbLabel(DEFAULT_MONET_SECONDARY)))
        compose.onNodeWithText("取消").performClick()
        compose.onNodeWithText(rgbLabel(DEFAULT_MONET_SECONDARY)).assertIsDisplayed()
        compose.runOnIdle { assertTrue(!app.settings.has("monetSecondaryColor")) }
        compose.onNodeWithText("辅色").performClick()
        input.performTextReplacement("d85d32")
        capture("monet-pair-picker", (apply.fetchSemanticsNode().root as ViewRootForTest).view)
        apply.performClick()
        compose.onNodeWithText("#D85D32").assertIsDisplayed()
        val pair = compose.runOnIdle { scheme }
        assertEquals(first.primary, pair.primary)
        assertEquals(first.surfaceContainer, pair.surfaceContainer)
        assertTrue(first.secondaryContainer != pair.secondaryContainer)
        assertEquals(Color.White, pair.background)
        capture("monet-pair-light")
        source("系统动态取色")
        compose.onNodeWithText("辅色").assertDoesNotExist()
        compose.runOnIdle { assertTrue(app.settings.usesDynamicColor(35)) }
        source("自定义双色")
        compose.onNodeWithText("#5E6AD2").assertIsDisplayed()
        compose.onNodeWithText("#D85D32").assertIsDisplayed()
        compose.runOnIdle {
            assertEquals(0xff005544L, app.settings.getLong("themeColor"))
            assertEquals(0xff770077L, app.settings.getLong("themeColor2"))
            app.put("colorMode", "dark")
        }
        capture("monet-pair-dark")
        compose.onNodeWithText("莫奈取色").performClick()
        val selected = compose.onNode(hasText("自定义双色") and isSelected()).assertIsDisplayed()
        captureMenu(root, selected, "monet-pair-menu")
        selected.performClick()
        val file = File(app.context.filesDir, "mobile_settings.json")
        compose.waitUntil(10_000) {
            val prefs = runCatching { JSONObject(file.readText()).normalizeAppearance() }.getOrNull()
            prefs?.accentSource(35) == AccentSource.Dual && prefs.optLong("monetPrimaryColor") == 0xff5e6ad2L &&
                prefs.optLong("monetSecondaryColor") == 0xffd85d32L
        }
    }

    @Test fun pairPreservesContrastAndNeutralPagesAcrossModes() {
        val app = launch(17)
        lateinit var palette: ColorScheme
        compose.setContent { MobileTheme(app) { palette = MaterialTheme.colorScheme } }
        for ((mode, page) in listOf("light" to Color.White, "dark" to Color(0xff1c1c1e), "dark" to Color.Black)) {
            for (rgb in listOf(0xff000000L, 0xffffffffL, 0xffffff00L, 0xff00125dL, 0xffff00ffL)) {
                compose.runOnIdle {
                    app.putSettings(mapOf("useMonetPair" to true, "monetPrimaryColor" to rgb,
                        "monetSecondaryColor" to rgb, "colorMode" to mode, "pureBlackBackground" to (page == Color.Black)))
                }
                compose.runOnIdle {
                    assertEquals(page, palette.background)
                    fun contrast(fg: Color, bg: Color) = ColorUtils.calculateContrast(fg.toArgb(), bg.toArgb())
                    assertTrue(contrast(palette.primary, page) >= 4.5)
                    assertTrue(contrast(palette.onPrimary, palette.primary) >= 4.5)
                    assertTrue(contrast(palette.onSecondary, palette.secondary) >= 4.5)
                    assertTrue(contrast(palette.onSecondaryContainer, palette.secondaryContainer) >= 4.5)
                }
            }
        }
    }

    @Test @Config(qualifiers = "w568dp-h320dp-land-mdpi")
    fun pickerActionsStayReachableOnShortScreensAndKeepLeadingZeroes() {
        val app = launch(22)
        var applied: Long? = null
        compose.setContent {
            MobileTheme(app) {
                RgbColorDialog(app, "主色", 0xff000000L, onDismiss = {}) { applied = it }
            }
        }
        compose.onNodeWithText("取消").assertIsDisplayed()
        compose.onNode(hasSetTextAction()).performScrollTo().performTextReplacement("#0000a1")
        compose.onNodeWithText("应用").assertIsDisplayed().performClick()
        compose.runOnIdle {
            assertEquals(0xff0000a1L, applied)
            assertEquals("#0000A1", rgbLabel(checkNotNull(applied)))
        }
    }

    private fun save(image: Bitmap, name: String) {
        val file = File(System.getenv("FFMPEGPP_UI_CAPTURE_DIR") ?: "build/reports/ui", "$name.png")
        checkNotNull(file.parentFile).mkdirs()
        file.outputStream().use { check(image.compress(Bitmap.CompressFormat.PNG, 100, it)) }
        image.recycle()
    }

    @Test fun pressedRowsRespectCancellationLongClickAndDisabledState() {
        val events = mutableListOf<String>()
        compose.setContent {
            CompositionLocalProvider(LocalStyle provides Appearance.Material) {
                MaterialTheme {
                    Column {
                        Text("日志", Modifier.size(80.dp).rowAction(onClick = { events.add("tap") },
                            onLongClick = { events.add("long") }))
                        Text("项目", Modifier.size(80.dp).rowToggleable(true, false, Role.Checkbox) {
                            events.add("toggle")
                        })
                    }
                }
            }
        }
        val row = compose.onNodeWithText("日志")
        row.performTouchInput { down(center); cancel() }
        row.performTouchInput { longClick() }
        row.performTouchInput { click() }
        compose.onNodeWithText("项目").assertIsOn().assertIsNotEnabled().performTouchInput { click() }
        compose.runOnIdle { assertEquals(listOf("long", "tap"), events) }
    }
}
