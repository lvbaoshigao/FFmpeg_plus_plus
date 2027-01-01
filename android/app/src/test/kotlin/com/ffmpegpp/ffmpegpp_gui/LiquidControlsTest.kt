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
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.LayoutDirection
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

    @Test fun compactFacesMeasureSmallWhileSearchAndSelectionRemainFunctional() {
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
                        LiquidActionButton({ clicks++ }, Modifier.testTag("compact-secondary")) { Text("Apply") }
                        AppMenuItem({ Text("Sort by name") }, { clicks++ }, Modifier.testTag("compact-menu"))
                    }
                }
            }
        }
        compose.onNodeWithTag("compact-action").assertWidthIsEqualTo(28.dp).assertHeightIsEqualTo(28.dp).performClick()
        compose.onNodeWithTag("compact-search").assertHeightIsEqualTo(28.dp)
        compose.onNode(hasSetTextAction()).performTextInput("scale")
        compose.onNode(hasSetTextAction()).assertTextEquals("scale")
        compose.onNode(hasContentDescription("Search nodes") and hasSetTextAction()).assertTextEquals("scale")
        val inputLayout = mutableListOf<TextLayoutResult>()
        compose.onNode(hasSetTextAction()).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(inputLayout) }
        assertTrue("Compact input must retain the complete text line", !inputLayout.single().hasVisualOverflow)
        assertTrue("The text line must fit between compact search insets",
            inputLayout.single().size.height <= with(compose.density) { 22.dp.toPx() })
        compose.onNodeWithTag("compact-filter").assertHeightIsEqualTo(24.dp).assertIsNotSelected().performClick().assertIsSelected()
        compose.onNodeWithText("Double").assertHeightIsEqualTo(24.dp).performClick().assertIsSelected()
        compose.onNodeWithTag("compact-secondary").assertHeightIsEqualTo(24.dp).performClick()
        compose.onNodeWithTag("compact-menu").assertHeightIsEqualTo(28.dp).performClick()
        val text = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("Apply", useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(text) }
        assertEquals(1, text.single().lineCount)
        compose.runOnIdle { assertEquals(3, clicks) }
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
