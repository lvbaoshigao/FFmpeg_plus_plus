package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.json.JSONObject

class ThemeControlsTest {
    @Test fun cardsFollowThePresetUntilExplicitlyCustomized() {
        val prefs = JSONObject()
        assertEquals("liquidGlass", prefs.resolvedCardMaterial())
        prefs.put("themePreset", "frosted").put("mobileNavLiquidGlassEnabled", true)
        assertEquals("frosted", prefs.resolvedCardMaterial())
        prefs.put("cardMaterial", "solid").put("themePreset", "liquidGlass")
        assertEquals("solid", prefs.resolvedCardMaterial())
        prefs.put("cardMaterial", "follow").put("mobileNavLiquidGlassEnabled", false)
        assertEquals("liquidGlass", prefs.resolvedCardMaterial())
    }

    @Test fun lensPositionTracksFractionalMovementAndClampsBothEnds() {
        assertEquals(.75f, dockPosition(100f, 320, 4, false), .001f)
        assertEquals(2.25f, dockPosition(100f, 320, 4, true), .001f)
        assertEquals(0f, dockPosition(-30f, 320, 5, false), .001f)
        assertEquals(4f, dockPosition(-30f, 320, 5, true), .001f)
        assertEquals(1f, dockPosition(510f, 320, 2, false), .001f)
        assertEquals(-1f, dockPosition(Float.NaN, 320, 2, false), .001f)
    }

    @Test fun glassLightingRespectsPresetsAndBoundsMalformedSettings() {
        assertEquals(GlassLighting(), glassLighting(JSONObject()))
        for (preset in listOf("liquidGlass", "frosted")) {
            val values = navigationPresetValues(preset)
            val expected = if (preset == "frosted") GlassLighting(.35f, 0f, .5f) else GlassLighting()
            assertEquals(expected, glassLighting(JSONObject(values)))
            assertEquals(expected, glassLighting(JSONObject().put("themePreset", preset)))
        }
        val values = JSONObject().put("glassHighlight", 3).put("glassLightPos", -2).put("glassEdge", 5)
        assertEquals(GlassLighting(1.6f, 0f, 2f), glassLighting(values))
        values.put("glassHighlight", "NaN").put("glassLightPos", 1).put("glassEdge", "Infinity")
        assertEquals(GlassLighting(1f, 1f, 1f), glassLighting(values))
    }

    @Test fun dragPreviewUsesVisibleTabsAndRespectsLayoutDirection() {
        for (count in 2..5) {
            for (i in 0 until count) {
                val center = (i + .5f) * 320 / count
                assertEquals(i, glassTabAt(center, 320, count, false))
                assertEquals(count - i - 1, glassTabAt(center, 320, count, true))
            }
            assertEquals(0, glassTabAt(-1f, 320, count, false))
            assertEquals(count - 1, glassTabAt(350f, 320, count, false))
        }
        assertEquals(-1, glassTabAt(0f, 0, 2, false))
    }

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
