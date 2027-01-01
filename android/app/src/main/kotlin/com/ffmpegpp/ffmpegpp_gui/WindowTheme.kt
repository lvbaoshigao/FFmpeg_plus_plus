package com.ffmpegpp.ffmpegpp_gui

import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.view.Window
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import androidx.core.view.WindowCompat

internal fun legacyNavigationBarColor(background: Color, api: Int): Color? =
    background.takeIf { api < 29 }

internal fun Window.applyMobileWindowTheme(background: Color) {
    // Predictive back can expose the window behind the recorded page. Keep that
    // backing color aligned with explicit appearance and plugin palette changes.
    val argb = background.toArgb()
    setBackgroundDrawable(ColorDrawable(argb))
    legacyNavigationBarColor(background, Build.VERSION.SDK_INT)?.let { color ->
        // Edge-to-edge chooses this scrim from the system theme at startup. Older
        // Android versions also need its color updated when the app theme changes.
        @Suppress("DEPRECATION")
        navigationBarColor = color.toArgb()
    }
    val darkIcons = contrastInk(background) == Color.Black
    WindowCompat.getInsetsController(this, decorView).apply {
        isAppearanceLightStatusBars = darkIcons
        isAppearanceLightNavigationBars = darkIcons
    }
}
