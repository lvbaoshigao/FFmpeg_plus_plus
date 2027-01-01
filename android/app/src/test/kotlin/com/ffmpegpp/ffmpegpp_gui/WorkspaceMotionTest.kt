package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import androidx.activity.BackEventCompat
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class WorkspaceMotionTest {
    @get:Rule val compose = createComposeRule()

    @Test fun predictiveBackUpdatesPageLayersWithoutRecomposingContent() {
        val outgoing = WorkspacePageState("detail", "clip")
        val incoming = WorkspacePageState("project", "")
        val progress = mutableFloatStateOf(0f)
        var compositions = 0
        compose.setContent {
            SideEffect { compositions++ }
            Column(Modifier.fillMaxSize().padding(32.dp)) {
                for ((tag, page, fromRight) in listOf(
                    Triple("leftEdge", outgoing, false),
                    Triple("rightEdge", outgoing, true),
                    Triple("incoming", incoming, false),
                )) {
                    Box(Modifier.size(120.dp).workspaceBackTransform(page,
                        outgoingPage = { outgoing }, progress = { progress.floatValue }, fromRight = { fromRight }).testTag(tag))
                }
            }
        }
        val baseline = compositions
        fun bounds(tag: String) = compose.onNodeWithTag(tag).fetchSemanticsNode().boundsInRoot
        val initialLeft = bounds("leftEdge")
        val initialRight = bounds("rightEdge")
        val initialIncoming = bounds("incoming")
        for (step in 1..16) {
            compose.runOnIdle { progress.floatValue = step / 20f }
            compose.waitForIdle()
        }
        assertEquals("Gesture ticks must stay outside page composition", baseline, compositions)
        val finalLeft = bounds("leftEdge")
        val finalRight = bounds("rightEdge")
        assertEquals(initialLeft.width * .96f, finalLeft.width, .5f)
        assertEquals(initialRight.width * .96f, finalRight.width, .5f)
        assertTrue(finalLeft.left > initialLeft.left)
        assertTrue(finalRight.left < initialRight.left)
        assertEquals(initialIncoming, bounds("incoming"))
        compose.runOnIdle { progress.floatValue = 0f }
        compose.waitForIdle()
        assertEquals("Cancelling the gesture restores its layer", initialLeft, bounds("leftEdge"))
        assertEquals(baseline, compositions)
    }

    @Test fun cancelledBackInterpolatesToRestWithoutRecomposingThePage() {
        val page = WorkspacePageState("logs", "")
        lateinit var motion: WorkspaceBackMotion
        var compositions = 0
        compose.setContent {
            val scope = rememberCoroutineScope()
            val state = remember(scope) { WorkspaceBackMotion(scope) }
            SideEffect { motion = state; compositions++ }
            Box(Modifier.fillMaxSize().padding(32.dp)) {
                Box(Modifier.size(160.dp).workspaceBackTransform(page,
                    outgoingPage = { state.outgoingPage }, progress = { state.progress },
                    fromRight = { state.swipeEdge == BackEventCompat.EDGE_RIGHT }).testTag("page"))
            }
        }
        compose.waitForIdle()
        val baseline = compositions
        fun bounds() = compose.onNodeWithTag("page").fetchSemanticsNode().boundsInRoot
        val initial = bounds()
        compose.mainClock.autoAdvance = false
        try {
            compose.runOnIdle {
                motion.begin(page, BackEventCompat.EDGE_RIGHT)
                motion.updateProgress(.8f, motionDisabled = false)
            }
            compose.waitForIdle()
            val held = bounds()
            assertTrue(held.left < initial.left)
            compose.runOnIdle { motion.cancel(motionDisabled = false) }
            assertEquals("Cancel must begin at the held progress", .8f, motion.progress, 0f)
            compose.mainClock.advanceTimeBy(64)
            compose.waitForIdle()
            assertTrue("Cancel must animate through intermediate progress", motion.progress > 0f && motion.progress < .8f)
            val returning = bounds()
            assertTrue(returning.left > held.left && returning.left < initial.left)
            compose.mainClock.advanceTimeBy(300)
            compose.waitForIdle()
            assertEquals(initial, bounds())
            assertEquals(0f, motion.progress, 0f)
            assertEquals(null, motion.outgoingPage)
            assertEquals("Return frames must stay outside page composition", baseline, compositions)
        } finally {
            compose.mainClock.autoAdvance = true
        }
    }

    @Test fun aNewGestureTakesOverAnUnfinishedReturnAndHoldsUntilItsExit() {
        val outgoing = WorkspacePageState("logs", "")
        val incoming = WorkspacePageState("settings", "")
        lateinit var motion: WorkspaceBackMotion
        compose.setContent {
            val scope = rememberCoroutineScope()
            val state = remember(scope) { WorkspaceBackMotion(scope) }
            SideEffect { motion = state }
        }
        compose.waitForIdle()
        compose.mainClock.autoAdvance = false
        try {
            compose.runOnIdle {
                motion.begin(outgoing, BackEventCompat.EDGE_LEFT)
                motion.updateProgress(.9f, motionDisabled = false)
                motion.cancel(motionDisabled = false)
            }
            compose.mainClock.advanceTimeBy(64)
            compose.runOnIdle {
                motion.begin(outgoing, BackEventCompat.EDGE_RIGHT)
                motion.updateProgress(.4f, motionDisabled = false)
                motion.commit()
            }
            compose.mainClock.advanceTimeBy(300)
            compose.runOnIdle {
                assertEquals("Old return must not reset a new gesture", .4f, motion.progress, 0f)
                assertEquals(BackEventCompat.EDGE_RIGHT, motion.swipeEdge)
                assertTrue(motion.committed)
                motion.clearAfterExit(incoming)
                assertEquals(outgoing, motion.outgoingPage)
                motion.clearAfterExit(outgoing)
                assertEquals(null, motion.outgoingPage)
                assertEquals(0f, motion.progress, 0f)
                assertFalse(motion.committed)
            }
        } finally {
            compose.mainClock.autoAdvance = true
        }
    }

    @Test fun reducedMotionBackAndCancelRemainAtRest() {
        lateinit var motion: WorkspaceBackMotion
        compose.setContent {
            val scope = rememberCoroutineScope()
            val state = remember(scope) { WorkspaceBackMotion(scope) }
            SideEffect { motion = state }
        }
        compose.waitForIdle()
        compose.runOnIdle {
            motion.begin(WorkspacePageState("logs", ""), BackEventCompat.EDGE_LEFT)
            motion.updateProgress(.9f, motionDisabled = true)
            assertEquals(0f, motion.progress, 0f)
            motion.cancel(motionDisabled = true)
            assertEquals(null, motion.outgoingPage)
            assertFalse(motion.committed)
        }
    }

    @Test fun dockAnimationRecomposesOnlyWhenEnteringOrLeavingHiddenState() {
        val visibility = mutableFloatStateOf(1f)
        var compositions = 0
        var mounted = false
        compose.setContent {
            val visible by rememberDockMounted(visibility)
            SideEffect { compositions++; mounted = visible }
            if (visible) Box(Modifier.size(48.dp))
        }
        compose.waitForIdle()
        val baseline = compositions
        for (step in 1..10) {
            compose.runOnIdle { visibility.floatValue = 1f - step / 11f }
            compose.waitForIdle()
        }
        assertTrue(mounted)
        assertEquals("Moving the dock must preserve its composition", baseline, compositions)
        compose.runOnIdle { visibility.floatValue = 0f }
        compose.waitForIdle()
        assertFalse(mounted)
        assertEquals(baseline + 1, compositions)
        compose.runOnIdle { visibility.floatValue = .1f }
        compose.waitForIdle()
        assertTrue(mounted)
        val resumed = compositions
        for (step in 2..10) {
            compose.runOnIdle { visibility.floatValue = step / 10f }
            compose.waitForIdle()
        }
        assertEquals("Showing the dock must preserve its composition", resumed, compositions)
    }
}
