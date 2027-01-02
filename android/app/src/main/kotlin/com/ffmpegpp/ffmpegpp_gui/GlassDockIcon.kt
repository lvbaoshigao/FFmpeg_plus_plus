package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer

/** Tabler artwork is shared with the other navigation styles; motion changes its transform only. */
@Composable
internal fun GlassDockIcon(
    route: String,
    ink: Color,
    emphasis: () -> Float,
    pressure: () -> Float,
    modifier: Modifier,
) {
    val icon = when (route) {
        "project" -> Icons.Rounded.VideoLibrary
        "queue" -> Icons.Rounded.PendingActions
        "library" -> Icons.Rounded.Tune
        "plugins" -> Icons.Rounded.Extension
        else -> Icons.Rounded.Settings
    }
    Icon(icon, contentDescription = null, tint = ink, modifier = modifier.graphicsLayer {
        val pressed = pressure().coerceIn(0f, 1f)
        scaleX = 1f + .06f * pressed
        scaleY = scaleX
        rotationZ = if (route == "settings") 3f * emphasis().coerceIn(0f, 1f) + 8f * pressed else 0f
    })
}
