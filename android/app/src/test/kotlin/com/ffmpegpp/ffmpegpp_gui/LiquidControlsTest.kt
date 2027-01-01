package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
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
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class LiquidControlsTest {
    @get:Rule val compose = createComposeRule()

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
