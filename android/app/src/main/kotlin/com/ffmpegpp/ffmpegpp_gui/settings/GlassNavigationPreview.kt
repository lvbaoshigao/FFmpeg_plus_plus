package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.*
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.layerBackdrop

/** A separate sample lets the user try navigation without leaving the settings page. */
@Composable
internal fun GlassNavigationPreview(app: MobileApp, liquid: Boolean) {
    val capabilities = backdropCapabilities(Build.VERSION.SDK_INT, LocalView.current.isHardwareAccelerated)
    val source = if (capabilities.blur) rememberWorkspaceSource(capabilities) else null
    val tabs = mobileDestinations(app).filter { mobileNavVisible(app.settings, it.route) }
        .map { it.copy(title = app.t("预览", "Preview ") + it.title) }
    var selected by rememberSaveable { mutableStateOf("project") }
    val route = selected.takeIf { id -> tabs.any { it.route == id } } ?: "project"
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(if (liquid) app.t("液态玻璃预览", "Liquid glass preview") else app.t("磨砂玻璃预览", "Frosted glass preview"),
            Modifier.padding(horizontal = 8.dp), style = MaterialTheme.typography.titleMedium)
        Box(Modifier.fillMaxWidth().height(144.dp).clip(MaterialTheme.shapes.medium), contentAlignment = Alignment.Center) {
            // Sample artwork and lens are siblings. Never record a lens into its own source.
            Canvas(Modifier.matchParentSize().then(if (source != null) Modifier.layerBackdrop(source.layer) else Modifier)) {
                val w = size.width
                val h = size.height
                drawRect(Brush.linearGradient(listOf(Color(0xFF2744AE), Color(0xFF5487F2), Color(0xFF81E7EF))))
                drawRect(Brush.radialGradient(listOf(Color(0xFFDBA4FF), Color.Transparent), Offset(.81f*w, .05f*h), .61f*w))
                val wave = Path().apply {
                    moveTo(0f, .16f*h)
                    cubicTo(.29f*w, 1.16f*h, .59f*w, -.46f*h, w, .28f*h)
                    lineTo(w, h); lineTo(0f, h); close()
                }
                drawPath(wave, Brush.linearGradient(listOf(Color(0xFF87F2EB), Color(0xFF4868D9), Color(0xFF352B96))))
                val curl = Path().apply {
                    moveTo(0f, .83f*h)
                    cubicTo(.3f*w, .02f*h, .57f*w, 1.5f*h, w, .27f*h)
                    lineTo(w, h); lineTo(0f, h); close()
                }
                drawPath(curl, Brush.horizontalGradient(listOf(Color(0xFF7163ED), Color(0xFF6695FF), Color(0xFF72F2E8))))
                drawPath(curl, Color.White.copy(alpha = .55f), style = Stroke(1.dp.toPx()))
            }
            Dock(app, tabs, source, rail = false, labels = false,
                modifier = Modifier.widthIn(max = (tabs.size * 76 + 24).dp).fillMaxWidth().height(72.dp),
                route = route, onSelect = { selected = it })
        }
    }
}
