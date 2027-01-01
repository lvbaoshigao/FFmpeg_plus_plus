package com.ffmpegpp.ffmpegpp_gui

import android.app.Application
import android.content.res.Configuration
import android.os.Looper
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.test.junit4.createComposeRule
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], application = Application::class)
class MobileThemeTest {
    @get:Rule val compose = createComposeRule()

    @Test fun systemAppearanceExplicitOverridesAndPluginPalettesUpdateTogether() {
        val context = RuntimeEnvironment.getApplication()
        val app = compose.runOnUiThread {
            context.applicationInfo.nativeLibraryDir = context.getDir("lib", 0).absolutePath
            MobileApp(context) { throw UnsatisfiedLinkError("No Android ABI in host renderer") }
        }
        compose.waitUntil(15_000) {
            shadowOf(Looper.getMainLooper()).idle()
            app.loaded
        }
        var configuration by mutableStateOf(Configuration(context.resources.configuration))
        lateinit var palette: ColorScheme
        var darkAppearance = false
        compose.setContent {
            CompositionLocalProvider(LocalConfiguration provides configuration) {
                MobileTheme(app) {
                    palette = MaterialTheme.colorScheme
                    darkAppearance = LocalDarkAppearance.current
                }
            }
        }
        fun systemNight(dark: Boolean) {
            configuration = Configuration(configuration).apply {
                uiMode = (uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or
                    if (dark) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
            }
        }
        fun assertAppearance(expectedDark: Boolean, page: Color) = compose.runOnIdle {
            assertEquals(expectedDark, darkAppearance)
            assertEquals(page, palette.background)
        }
        for (preset in listOf("liquidGlass", "material")) {
            compose.runOnIdle {
                app.putSettings(navigationPresetValues(preset) + mapOf(
                    "colorMode" to "system", "pureBlackBackground" to false,
                    "useDynamicColor" to false, "pluginAppearance" to JSONObject()))
                systemNight(false)
            }
            assertAppearance(false, Color.White)
            compose.runOnIdle { systemNight(true) }
            assertAppearance(true, Color(0xFF1C1C1E))
            compose.runOnIdle { app.put("colorMode", "light") }
            assertAppearance(false, Color.White)
            compose.runOnIdle { app.put("pureBlackBackground", true) }
            assertAppearance(false, Color.White)
            compose.runOnIdle { app.put("colorMode", "dark"); systemNight(false) }
            assertAppearance(true, Color.Black)
            compose.runOnIdle {
                app.putSettings(mapOf("pureBlackBackground" to false, "pluginAppearance" to
                    JSONObject().put("dark_mode", true).put("page_color", "#FF203860")))
            }
            assertAppearance(true, Color(0xFF203860))
            compose.runOnIdle { app.put("colorMode", "light") }
            assertAppearance(false, Color.White)
            compose.runOnIdle {
                app.putSettings(mapOf("colorMode" to "system", "pluginAppearance" to JSONObject()))
            }
            assertAppearance(false, Color.White)
        }
    }
}
