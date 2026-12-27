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

    @Test fun glassCardsUseBlurFallbackAndOpaqueFallbackByCapability() {
        val api31 = backdropCapabilities(31, hardwareAccelerated = true)
        val api30 = backdropCapabilities(30, hardwareAccelerated = true)
        val software = backdropCapabilities(35, hardwareAccelerated = false)
        assertTrue(cardBackdropAvailable(Appearance.Glass, "liquidGlass", api31))
        assertTrue(cardBackdropAvailable(Appearance.Glass, "frosted", api31))
        assertFalse(cardBackdropAvailable(Appearance.Glass, "solid", api31))
        assertFalse(cardBackdropAvailable(Appearance.Material, "liquidGlass", api31))
        assertFalse(cardBackdropAvailable(Appearance.Glass, "liquidGlass", api30))
        assertFalse(cardBackdropAvailable(Appearance.Glass, "liquidGlass", software))
    }

    @Test fun glassMaterialTracksHardwareAndPlatformSupport() {
        val modern = backdropCapabilities(35, true)
        for (material in listOf("liquidGlass", "transparentLiquidGlass")) {
            assertEquals(GlassEffect.Liquid, glassEffect(material, modern))
            for (api in 31..32) assertEquals(GlassEffect.Frosted, glassEffect(material, backdropCapabilities(api, true)))
            assertEquals(GlassEffect.Opaque, glassEffect(material, backdropCapabilities(30, true)))
            assertEquals(GlassEffect.Opaque, glassEffect(material, backdropCapabilities(35, false)))
        }
        assertEquals(GlassEffect.Frosted, glassEffect("frosted", modern))
        assertEquals(GlassEffect.Opaque, glassEffect("solid", modern))
        assertFalse(cardBackdropAvailable(Appearance.Glass, "unknown", modern))
        assertFalse(cardBackdropAvailable(Appearance.Material, "liquidGlass", modern))
    }

    @Test fun wallpaperStrengthIncreasesMonotonicallyAndOnlyGlassUsesTheVeil() {
        val samples = (0..50).map { wallpaperAlpha(it / 50f, glass = true) }
        assertEquals(0f, samples.first(), 0f)
        assertTrue(samples.zipWithNext().all { (a, b) -> a < b })
        assertTrue(samples.last() <= .25f)
        assertEquals(1f, wallpaperAlpha(1f, glass = false), 0f)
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
        assertEquals(.28f, busyIndicatorProgress(determinateProgress = null, motionDisabled = true)!!, 0f)
        assertEquals(null, busyIndicatorProgress(determinateProgress = null, motionDisabled = false))
        assertEquals(.65f, busyIndicatorProgress(determinateProgress = .65f, motionDisabled = true)!!, 0f)
        assertEquals(1f, busyIndicatorProgress(determinateProgress = 1.5f, motionDisabled = true)!!, 0f)
        assertTrue(predictiveBackEnabled("settings", settingEnabled = true))
        assertFalse(predictiveBackEnabled("project", settingEnabled = true))
        assertFalse(predictiveBackEnabled("logs", settingEnabled = false))
    }
}
