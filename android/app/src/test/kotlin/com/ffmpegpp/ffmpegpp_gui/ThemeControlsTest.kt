package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.runtime.mutableFloatStateOf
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

    @Test fun liftedLensStretchesInEitherDirectionAndSettlesWithoutResidualSize() {
        val centre = mutableFloatStateOf(1f)
        val tail = mutableFloatStateOf(1f)
        val press = mutableFloatStateOf(1f)
        val lens = DockMotion(centre, tail, press, true)
        assertEquals(.5f, lens.pivot(3, false), .001f)
        centre.floatValue = 0f
        val first = lens.pivot(3, false)
        assertTrue(first < .5f)
        assertEquals(1f - first, lens.pivot(3, true), .001f)
        centre.floatValue = 3f
        assertEquals(first, lens.pivot(3, true), .001f)
        centre.floatValue = 1f
        val heldWidth = lens.widthScale
        val heldHeight = lens.heightScale
        assertTrue(heldWidth > 1f && heldHeight > 1f)
        tail.floatValue = 0f
        assertTrue(lens.widthScale > heldWidth && lens.heightScale < heldHeight)
        val moving = lens.widthScale
        tail.floatValue = 2f
        assertEquals(moving, lens.widthScale, .001f)
        val still = DockMotion(centre, tail, press, false)
        assertEquals(1f, still.widthScale, .001f)
        assertEquals(1f, still.heightScale, .001f)
        tail.floatValue = 1f
        press.floatValue = 0f
        assertEquals(1f, lens.widthScale, .001f)
        assertEquals(1f, lens.heightScale, .001f)
    }

    @Test fun glassLightingRespectsPresetsAndBoundsMalformedSettings() {
        assertEquals(GlassLighting(), glassLighting(JSONObject()))
        for (preset in listOf("liquidGlass", "frosted")) {
            val values = pluginThemeSettings(JSONObject().put("theme_preset", preset))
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

    @Test fun monetDefaultsToDynamicColorOnlyOnSupportedDevicesWithoutUserAccent() {
        val prefs = JSONObject(navigationPresetValues("material"))
        assertTrue(prefs.usesDynamicColor(31))
        assertFalse(prefs.usesDynamicColor(30))
        prefs.put("themeColor", 0xFF347777L)
        assertFalse(prefs.usesDynamicColor(35))
        prefs.put("useDynamicColor", true)
        assertTrue(prefs.usesDynamicColor(35))
        assertFalse(prefs.usesDynamicColor(30))
        prefs.put("useDynamicColor", false).put("useThemeColor", false)
        assertFalse(prefs.usesDynamicColor(35))
        assertFalse(JSONObject(navigationPresetValues("liquidGlass")).usesDynamicColor(35))
    }

    @Test fun monetPairDoesNotReplaceGlassOrPluginColors() {
        val prefs = JSONObject(navigationPresetValues("material")).put("useMonetPair", true)
            .put("monetPrimaryColor", 0xff112233L).put("monetSecondaryColor", 0xffcc2266L)
            .put("themeColor", 0xff234567L).put("useDynamicColor", true)
        for (api in listOf(26, 30, 31, 35)) assertEquals(AccentSource.Dual, prefs.accentSource(api))
        val glass = prefs.withChanges(navigationPresetValues("liquidGlass"))
        assertTrue(glass.usesDynamicColor(35))
        assertEquals(AccentSource.Single, glass.accentSource(30))
        assertEquals(AccentSource.Dual, glass.withChanges(navigationPresetValues("material")).accentSource(35))
        val changed = prefs.withChanges(pluginThemeSettings(JSONObject().put("theme_color", "#FF007755")))
        assertEquals(AccentSource.Single, changed.accentSource(35))
        assertEquals(0xff007755L, changed.getLong("themeColor"))
        assertEquals(0xff112233L, changed.getLong("monetPrimaryColor"))
        assertEquals(0xffcc2266L, changed.getLong("monetSecondaryColor"))
    }

    @Test
    fun materialControlsRetainNeutralTreatmentAndContrastInk() {
        val tokens = controlThemeTokens(Appearance.Material)

        assertFalse(tokens.glass)
        assertEquals(24f, tokens.panelCornerDp, 0f)
        assertEquals(0f, tokens.highlightAlpha, 0f)
        assertEquals(Color.Black, contrastInk(Color.White))
        assertEquals(Color.White, contrastInk(Color.Black))
    }
}
