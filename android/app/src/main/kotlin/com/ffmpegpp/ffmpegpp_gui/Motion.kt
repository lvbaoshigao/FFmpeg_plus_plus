package com.ffmpegpp.ffmpegpp_gui

import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.platform.LocalContext

/** Shared reduced-motion policy for transitions and decorative UI animations. */
internal val LocalMotionDisabled = staticCompositionLocalOf { false }

internal fun systemAnimationsOff(durationScale: Float): Boolean = durationScale == 0f

internal fun staticBusyProgress(motionDisabled: Boolean): Float? = if (motionDisabled) .28f else null

internal fun busyIndicatorProgress(determinateProgress: Float?, motionDisabled: Boolean): Float? =
    determinateProgress?.coerceIn(0f, 1f) ?: staticBusyProgress(motionDisabled)

/** Re-reads the Android animator scale while the app is open, including Settings changes. */
@Composable
internal fun rememberSystemAnimationsOff(): Boolean {
    val resolver = LocalContext.current.contentResolver
    val read = remember(resolver) {
        {
            runCatching {
                Settings.Global.getFloat(resolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f)
            }.getOrDefault(1f)
        }
    }
    var off by remember(resolver) { mutableStateOf(systemAnimationsOff(read())) }
    DisposableEffect(resolver) {
        val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) {
                off = systemAnimationsOff(read())
            }
        }
        resolver.registerContentObserver(
            Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE),
            false,
            observer,
        )
        off = systemAnimationsOff(read())
        onDispose { resolver.unregisterContentObserver(observer) }
    }
    return off
}

internal data class BackdropCapabilities(val blur: Boolean, val liquidGlass: Boolean)

/** Blur is a RenderEffect (API 31); refractive lens shaders require API 33. */
internal fun backdropCapabilities(apiLevel: Int, hardwareAccelerated: Boolean) =
    BackdropCapabilities(
        blur = hardwareAccelerated && apiLevel >= 31,
        liquidGlass = hardwareAccelerated && apiLevel >= 33,
    )

internal fun cardBackdropAvailable(style: Appearance, material: String, capabilities: BackdropCapabilities): Boolean =
    style == Appearance.Glass && glassEffect(material, capabilities) != GlassEffect.Opaque

internal fun predictiveBackEnabled(route: String, settingEnabled: Boolean): Boolean =
    route != "project" && settingEnabled
