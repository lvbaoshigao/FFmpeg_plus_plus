package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Search
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.text.TextLayoutResult
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class LiquidControlsTest {
    @get:Rule val compose = createComposeRule()

    @Test fun compactFacesKeepReadableTextInsetsWhileSearchAndSelectionRemainFunctional() {
        var clicks = 0
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalStyle provides Appearance.Material, LocalMotionDisabled provides true) {
                    var query by remember { mutableStateOf("") }
                    var filter by remember { mutableStateOf(false) }
                    var segment by remember { mutableIntStateOf(0) }
                    Column {
                        LiquidIconButton({ clicks++ }, Modifier.testTag("compact-action")) { Icon(Icons.Rounded.Search, "Search") }
                        AppTextField(query, { query = it }, Modifier.width(220.dp).testTag("compact-search"),
                            label = { Text("Search nodes") }, singleLine = true, compact = true, compactLabel = "Search nodes")
                        AppFilterChip(filter, { filter = !filter }, { Text("Favorites") }, Modifier.testTag("compact-filter"))
                        AppSegments(listOf("Single", "Double"), segment) { segment = it }
                        AppSegments(listOf("单列", "多列布局"), 0) {}
                        LiquidActionButton({ clicks++ }, Modifier.testTag("compact-secondary")) { Text("Apply") }
                        AppMenuItem({ Text("Sort by name") }, { clicks++ }, Modifier.testTag("compact-menu"))
                    }
                }
            }
        }
        compose.onNodeWithTag("compact-action").assertWidthIsEqualTo(40.dp).assertHeightIsEqualTo(40.dp).performClick()
        compose.onNodeWithTag("compact-search").assertHeightIsEqualTo(36.dp)
        compose.onNode(hasSetTextAction()).performTextInput("scale")
        compose.onNode(hasSetTextAction()).assertTextEquals("scale")
        compose.onNode(hasContentDescription("Search nodes") and hasSetTextAction()).assertTextEquals("scale")
        val inputLayout = mutableListOf<TextLayoutResult>()
        compose.onNode(hasSetTextAction()).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(inputLayout) }
        assertTrue("Compact input must retain the complete text line", !inputLayout.single().hasVisualOverflow)
        assertTrue("The text line must fit between compact search insets",
            inputLayout.single().size.height <= with(compose.density) { 24.dp.toPx() })
        compose.onNodeWithTag("compact-filter").assertHeightIsEqualTo(32.dp).assertIsNotSelected().performClick().assertIsSelected()
        compose.onNodeWithText("Double").assertHeightIsEqualTo(32.dp).performClick().assertIsSelected()
        compose.onNodeWithTag("compact-secondary").assertHeightIsEqualTo(36.dp).performClick()
        compose.onNodeWithTag("compact-menu").assertHeightIsEqualTo(40.dp).performClick()
        for ((tag, label) in listOf("compact-filter" to "Favorites", "compact-secondary" to "Apply",
                "compact-menu" to "Sort by name")) {
            val face = compose.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot
            val labelBounds = compose.onNodeWithText(label, useUnmergedTree = true).fetchSemanticsNode().boundsInRoot
            val verticalInset = with(compose.density) { 6.dp.toPx() } - .5f
            val horizontalInset = with(compose.density) { 10.dp.toPx() } - .5f
            assertTrue("$label must have space above its text", labelBounds.top - face.top >= verticalInset)
            assertTrue("$label must have space below its text", face.bottom - labelBounds.bottom >= verticalInset)
            assertTrue("$label must have space before its text", labelBounds.left - face.left >= horizontalInset)
            assertTrue("$label must have space after its text", face.right - labelBounds.right >= horizontalInset)
        }
        val text = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("Apply", useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(text) }
        assertEquals(1, text.single().lineCount)
        val chinese = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("多列布局", useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(chinese) }
        assertTrue("Chinese segment labels must fit without ellipsis at default size",
            !chinese.single().hasVisualOverflow && !chinese.single().isLineEllipsized(0))
        compose.runOnIdle { assertEquals(3, clicks) }
    }

    @Test fun largeChineseTextKeepsClearanceInsideFieldsAndPills() {
        compose.setContent {
            val density = LocalDensity.current
            MaterialTheme {
                CompositionLocalProvider(LocalStyle provides Appearance.Material, LocalMotionDisabled provides true,
                    LocalDensity provides Density(density.density, fontScale = 1.8f)) {
                    var query by remember { mutableStateOf("") }
                    Column(Modifier.width(240.dp)) {
                        AppTextField(query, { query = it }, Modifier.testTag("large-search"), compact = true,
                            singleLine = true, compactLabel = "搜索节点", label = { Text("搜索节点") })
                        AppFilterChip(false, {}, { Text("收藏节点") }, Modifier.testTag("large-filter"))
                        LiquidActionButton({}, Modifier.testTag("large-button")) { Text("保存配置") }
                    }
                }
            }
        }
        for ((tag, label) in listOf("large-search" to "搜索节点", "large-filter" to "收藏节点",
                "large-button" to "保存配置")) {
            val face = compose.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot
            val text = compose.onNodeWithText(label, useUnmergedTree = true)
            val bounds = text.fetchSemanticsNode().boundsInRoot
            val inset = with(compose.density) { 6.dp.toPx() } - .5f
            assertTrue("$label must clear both horizontal borders", bounds.left - face.left >= inset && face.right - bounds.right >= inset)
            assertTrue("$label must clear both vertical borders", bounds.top - face.top >= inset && face.bottom - bounds.bottom >= inset)
            val layout = mutableListOf<TextLayoutResult>()
            text.performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layout) }
            val result = layout.single()
            val geometry = "$label size=${result.size}, bounds=$bounds, " +
                "paragraph=${result.multiParagraph.width}x${result.multiParagraph.height}"
            // The paragraph can retain the parent's spare width after Text wraps to
            // its intrinsic width. Inspect the rendered line and glyphs directly.
            assertEquals("$geometry must remain on one line", 1, result.lineCount)
            assertTrue("$geometry must not use ellipsis", !result.isLineEllipsized(0))
            assertEquals("$geometry must retain every character",
                result.layoutInput.text.length, result.getLineEnd(0, visibleEnd = true))
            assertTrue("$geometry must fit its measured width",
                result.getLineLeft(0) >= -.5f && result.getLineRight(0) <= result.size.width + .5f)
            assertTrue("$geometry must fit its measured height",
                result.multiParagraph.height <= result.size.height + .5f &&
                    result.getLineTop(0) >= -.5f && result.getLineBottom(0) <= result.size.height + .5f)
            for (index in result.layoutInput.text.indices) {
                val glyph = result.getBoundingBox(index)
                assertTrue("$geometry must contain character $index: $glyph",
                    glyph.left >= -.5f && glyph.right <= bounds.width + .5f &&
                        glyph.top >= -.5f && glyph.bottom <= bounds.height + .5f)
            }
        }
        compose.onNode(hasSetTextAction()).performTextInput("彩色视频")
        val layout = mutableListOf<TextLayoutResult>()
        compose.onNode(hasSetTextAction()).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layout) }
        val face = compose.onNodeWithTag("large-search").fetchSemanticsNode().boundsInRoot
        assertTrue("Input fallback glyphs must fit without using the border padding",
            layout.single().multiParagraph.height <= face.height - with(compose.density) { 12.dp.toPx() } + .5f)
    }

    @Test fun thumbLiftAndDeformationKeepAnimationFramesOutsideComposition() {
        val held = mutableStateOf(false)
        val stretch = mutableFloatStateOf(0f)
        var faceCompositions = 0
        var composedHeld = false
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalMotionDisabled provides false) {
                    val isHeld = held.value
                    SideEffect { composedHeld = isHeld }
                    LiquidThumb(null, isHeld, true, Modifier.size(38.dp, 24.dp).composed {
                        SideEffect { faceCompositions++ }
                        this
                    }, stretch = { stretch.floatValue })
                }
            }
        }
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        try {
            compose.runOnIdle { held.value = true }
            // Flush target-state recomposition before counting animation ticks.
            // Each manual frame needs its own UI-thread/layout synchronization.
            repeat(3) {
                compose.mainClock.advanceTimeByFrame()
                compose.waitForIdle()
            }
            assertTrue("The held target must be applied before measuring frames", composedHeld)
            val initial = faceCompositions
            assertTrue(initial > 0)
            repeat(12) { frame ->
                compose.runOnIdle { stretch.floatValue = (frame + 1) / 12f }
                compose.mainClock.advanceTimeByFrame()
                compose.waitForIdle()
            }
            assertEquals("Spring and deformation ticks must update the layer without rebuilding its face",
                initial, faceCompositions)
        } finally {
            compose.mainClock.autoAdvance = true
        }
    }

    @Test fun draggingSwitchCommitsOnceAndRespectsCancellationRtlAndReducedMotion() {
        val values = mutableListOf<Boolean>()
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalStyle provides Appearance.Glass, LocalMotionDisabled provides true) {
                    var checked by remember { mutableStateOf(false) }
                    val change: (Boolean) -> Unit = { value ->
                        checked = value
                        values.add(value)
                    }
                    Column {
                        AppSwitch(checked, change, Modifier.testTag("ltr"))
                        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                            AppSwitch(checked, change, Modifier.testTag("rtl"))
                        }
                        AppSwitch(checked, change, Modifier.testTag("disabled"), enabled = false)
                        ToggleRow("Switch", checked, onChange = change)
                    }
                }
            }
        }
        val ltr = compose.onNodeWithTag("ltr")
        val rtl = compose.onNodeWithTag("rtl")
        ltr.assertIsOff().performTouchInput { swipeRight() }.assertIsOn()
        rtl.assertIsOn().performTouchInput { swipeRight() }.assertIsOff()
        ltr.performTouchInput { down(centerLeft); moveTo(centerRight); cancel() }.assertIsOff()
        compose.onNodeWithTag("disabled").assertIsNotEnabled().performTouchInput { swipeRight() }.assertIsOff()
        compose.onNode(hasText("Switch") and isToggleable()).assertIsOff().performClick().assertIsOn()
        compose.runOnIdle { assertEquals(listOf(true, false, true), values) }
    }
}
