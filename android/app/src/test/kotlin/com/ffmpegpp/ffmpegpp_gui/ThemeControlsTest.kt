package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ThemeControlsTest {
    @Test
    fun glassControlsKeepLayeredTreatmentWithoutRequiringBackdropSupport() {
        val tokens = controlThemeTokens(Appearance.Glass)

        assertTrue(tokens.glass)
        assertTrue(tokens.controlCornerDp >= 24f)
        assertTrue(tokens.panelCornerDp > tokens.controlCornerDp)
        assertTrue(tokens.panelTintAlpha in 0f..1f)
        assertTrue(tokens.highlightAlpha > 0f)
    }

    @Test
    fun miuixControlsUseRoundedTonalSurfacesWithoutGlassRefraction() {
        val tokens = controlThemeTokens(Appearance.Miuix)

        assertFalse(tokens.glass)
        assertTrue(tokens.controlCornerDp >= 16f)
        assertTrue(tokens.panelCornerDp >= tokens.controlCornerDp)
        assertTrue(tokens.panelTintAlpha < 1f)
        assertTrue(tokens.highlightAlpha in 0f..0.1f)
        assertTrue(tokens.highlightAlpha < controlThemeTokens(Appearance.Glass).highlightAlpha)
    }

    @Test
    fun materialControlsRetainNeutralTreatmentAndContrastInk() {
        val tokens = controlThemeTokens(Appearance.Material)

        assertFalse(tokens.glass)
        assertEquals(0f, tokens.highlightAlpha, 0f)
        assertEquals(Color.Black, contrastInk(Color.White))
        assertEquals(Color.White, contrastInk(Color.Black))
    }
}
