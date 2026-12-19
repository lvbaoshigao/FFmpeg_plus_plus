package com.ffmpegpp.ffmpegpp_gui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MotionAndGlassCapabilityTest {
    @Test fun lensRequiresApi33AndAcceleratedRendering() {
        assertEquals(BackdropCapabilities(blur = true, liquidGlass = false), backdropCapabilities(31, true))
        assertEquals(BackdropCapabilities(blur = true, liquidGlass = false), backdropCapabilities(32, true))
        assertEquals(BackdropCapabilities(blur = true, liquidGlass = true), backdropCapabilities(33, true))
        assertEquals(BackdropCapabilities(blur = false, liquidGlass = false), backdropCapabilities(35, false))
        assertEquals(BackdropCapabilities(blur = false, liquidGlass = false), backdropCapabilities(30, true))
    }

    @Test fun activeItemChangesDoNotCreatePageTransitionsOrShareSaveableState() {
        val first = WorkspacePageState("detail", "item-a")
        val otherItem = WorkspacePageState("editor", "item-b")
        val sameItem = WorkspacePageState("editor", "item-a")
        val project = WorkspacePageState("project", "")
        assertEquals(first.transitionKey, WorkspacePageState("detail", "item-b").transitionKey)
        org.junit.Assert.assertNotEquals(first.saveableKey, WorkspacePageState("detail", "item-b").saveableKey)
        assertFalse(shouldAnimateRouteTransition(first, otherItem, motionDisabled = false))
        assertTrue(shouldAnimateRouteTransition(first, sameItem, motionDisabled = false))
        assertTrue(shouldAnimateRouteTransition(project, otherItem, motionDisabled = false))
        assertFalse(shouldAnimateRouteTransition(project, otherItem, motionDisabled = true))
    }

    @Test fun predictiveBackProgressStaysOnOutgoingPageUntilItsExit() {
        val outgoing = WorkspacePageState("detail", "item-a")
        val incoming = WorkspacePageState("project", "")
        assertEquals(.72f, predictiveBackProgressForPage(outgoing, outgoing, .72f), 0f)
        assertEquals(0f, predictiveBackProgressForPage(outgoing, incoming, .72f), 0f)
        assertEquals(0f, predictiveBackProgressForPage(null, outgoing, .72f), 0f)
        assertEquals(1f, predictiveBackProgressForPage(outgoing, outgoing, 1.5f), 0f)
    }

    @Test fun reducedMotionUsesAnimatorScaleWithoutDisablingPredictiveBack() {
        assertTrue(systemAnimationsOff(0f))
        assertFalse(systemAnimationsOff(1f))
        assertEquals(.28f, staticBusyProgress(motionDisabled = true)!!, 0f)
        assertEquals(null, staticBusyProgress(motionDisabled = false))
        assertTrue(predictiveBackEnabled("settings", settingEnabled = true))
        assertFalse(predictiveBackEnabled("project", settingEnabled = true))
        assertFalse(predictiveBackEnabled("logs", settingEnabled = false))
    }
}
