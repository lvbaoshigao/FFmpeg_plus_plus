package com.ffmpegpp.ffmpegpp_gui

import android.app.Activity
import android.app.Application
import android.graphics.drawable.ColorDrawable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.core.view.WindowCompat
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [31, 35], application = Application::class)
class WindowThemeTest {
    @Test fun onlyLegacyNavigationBarsNeedAnExplicitPaletteColor() {
        for (color in listOf(Color.White, Color.Black, Color(0xFF203860))) {
            for (api in listOf(26, 28)) assertEquals(color, legacyNavigationBarColor(color, api))
            for (api in listOf(29, 31, 35)) assertEquals(null, legacyNavigationBarColor(color, api))
        }
    }

    @Test fun windowBackingAndSystemIconsFollowTheResolvedPageColor() {
        Robolectric.buildActivity(Activity::class.java).setup().use { controller ->
            val window = controller.get().window
            val insets = WindowCompat.getInsetsController(window, window.decorView)
            for ((background, darkIcons) in listOf(
                Color.White to true,
                Color(0xFF1C1C1E) to false,
                Color.Black to false,
                Color(0xFF808080) to true,
                Color(0xFF203860) to false,
                Color.White to true,
            )) {
                window.applyMobileWindowTheme(background)
                assertEquals(background.toArgb(), (window.decorView.background as ColorDrawable).color)
                assertEquals(darkIcons, insets.isAppearanceLightStatusBars)
                assertEquals(darkIcons, insets.isAppearanceLightNavigationBars)
            }
        }
    }
}
