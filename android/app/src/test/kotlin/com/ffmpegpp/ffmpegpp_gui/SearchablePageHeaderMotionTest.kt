package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.os.Looper
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class, qualifiers = "w390dp-h844dp-xhdpi")
class SearchablePageHeaderMotionTest {
    @get:Rule val compose = createComposeRule()
    private lateinit var app: MobileApp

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
    }

    @After fun releaseApp() {
        if (::app.isInitialized) app.scope.cancel()
    }

    @Test fun extensionAndMergeMeasureMirroredFieldsWithoutRecomposingInput() {
        val expansion = mutableFloatStateOf(.35f)
        val compositions = mutableMapOf<String, Int>()
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalMobile provides app, LocalStyle provides Appearance.Glass) {
                    Column {
                        for ((tag, direction) in listOf("ltr" to LayoutDirection.Ltr, "rtl" to LayoutDirection.Rtl)) {
                            CompositionLocalProvider(LocalLayoutDirection provides direction) {
                                ExpandingSearch(Modifier.width(320.dp).height(28.dp).testTag("shell-$tag"),
                                    expansion, 240.dp, {}, "close-$tag") {
                                    SideEffect { compositions[tag] = compositions.getOrDefault(tag, 0) + 1 }
                                    Box(Modifier.fillMaxWidth().height(28.dp).testTag("input-$tag"))
                                }
                            }
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
        val baseline = compositions.toMap()
        fun bounds(tag: String) = compose.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot
        val initial = bounds("input-ltr")
        for (step in 1..12) {
            compose.runOnIdle { expansion.floatValue = .35f + step * .01f }
            compose.waitForIdle()
        }
        val ltr = bounds("input-ltr")
        val rtl = bounds("input-rtl")
        val shell = bounds("shell-ltr")
        assertTrue("Measuring the animation must expand the available editable width", ltr.width > initial.width)
        assertEquals(ltr.width, rtl.width, .5f)
        assertEquals(shell.width - ltr.right, rtl.left, .5f)
        assertEquals("Extension frames must preserve the input composition", baseline, compositions)
        for (step in 11 downTo 0) {
            compose.runOnIdle { expansion.floatValue = .35f + step * .01f }
            compose.waitForIdle()
        }
        assertEquals("Merging frames must preserve the input composition", baseline, compositions)
        assertEquals(initial, bounds("input-ltr"))
        compose.onNodeWithContentDescription("close-ltr").assertIsNotEnabled()
        compose.runOnIdle { expansion.floatValue = 1f }
        compose.waitForIdle()
        compose.onNodeWithContentDescription("close-ltr").assertIsEnabled()
        assertEquals(with(compose.density) { 259.dp.toPx() }, bounds("input-ltr").width, .5f)
        compose.runOnIdle { expansion.floatValue = .9f }
        compose.waitForIdle()
        val gapBaseline = compositions.toMap()
        val beforeGap = bounds("input-ltr").width
        for (step in 1..10) {
            compose.runOnIdle { expansion.floatValue = .9f + step * .01f }
            compose.waitForIdle()
        }
        assertTrue("The separating gap must be included in editable width measurement",
            bounds("input-ltr").width < beforeGap)
        assertEquals("Separating frames must preserve the input composition", gapBaseline, compositions)
    }

    @Test fun openingAndClosingKeepCompactActionsOutOfFrameRecompositions() {
        val searching = mutableStateOf(false)
        var compactCompositions = 0
        compose.setContent {
            MaterialTheme {
                CompositionLocalProvider(LocalMobile provides app, LocalStyle provides Appearance.Glass,
                    LocalMotionDisabled provides false) {
                    val focus = remember { FocusRequester() }
                    SearchablePageHeader("Library", null, label = "Search library", query = "clip", update = {},
                        searching = searching.value, open = { searching.value = true }, close = { searching.value = false },
                        focus = focus, autofocus = false, compactActions = true) { compact ->
                        if (compact) SideEffect { compactCompositions++ }
                        Box(Modifier.size(28.dp).testTag(if (compact) "compact-action" else "full-action"))
                    }
                }
            }
        }
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        try {
            fun advanceFrame() {
                compose.mainClock.advanceTimeByFrame()
                compose.waitForIdle()
            }
            fun advanceUntil(message: String, condition: () -> Boolean) {
                repeat(32) {
                    advanceFrame()
                    if (condition()) return
                }
                assertTrue(message, condition())
            }
            compose.runOnIdle { searching.value = true }
            // Apply the state change and reach the visible compact toolbar before
            // sampling its composition count. A paused clock may still have the
            // initial snapshot waiting to start the transition.
            advanceUntil("Opening must mount the compact toolbar") {
                compose.onAllNodesWithTag("compact-action").fetchSemanticsNodes().isNotEmpty()
            }
            compose.onNodeWithTag("compact-action").assertExists()
            repeat(5) { advanceFrame() }
            val openingBaseline = compactCompositions
            repeat(6) { advanceFrame() }
            assertTrue(openingBaseline > 0)
            assertEquals("Opening frames must preserve compact actions", openingBaseline, compactCompositions)
            compose.mainClock.advanceTimeBy(160)
            compose.waitForIdle()
            compose.onNodeWithContentDescription("Search library").assertExists()
            compose.runOnIdle { searching.value = false }
            advanceUntil("Closing must unmount the editable field") {
                compose.onAllNodesWithContentDescription("Search library").fetchSemanticsNodes().isEmpty()
            }
            compose.onNodeWithContentDescription("Search library").assertDoesNotExist()
            repeat(4) { advanceFrame() }
            val closingBaseline = compactCompositions
            repeat(5) { advanceFrame() }
            assertEquals("Closing frames must preserve compact actions", closingBaseline, compactCompositions)
            compose.mainClock.advanceTimeBy(240)
            compose.waitForIdle()
            compose.onNodeWithTag("compact-action").assertDoesNotExist()
            compose.onNodeWithTag("full-action").assertExists()
        } finally {
            compose.mainClock.autoAdvance = true
        }
    }
}
