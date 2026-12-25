package com.ffmpegpp.ffmpegpp_gui

import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.drawPlainBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy

internal enum class GlassEffect { Opaque, Frosted, Liquid }

internal fun glassEffect(material: String, capabilities: BackdropCapabilities): GlassEffect = when {
    !capabilities.blur -> GlassEffect.Opaque
    material == "frosted" -> GlassEffect.Frosted
    material == "liquidGlass" || material == "transparentLiquidGlass" ->
        if (capabilities.liquidGlass) GlassEffect.Liquid else GlassEffect.Frosted
    else -> GlassEffect.Opaque
}

// Composition locals cross Dialog and Popup boundaries, recorded graphics layers cannot.
internal class GlassSource(val layer: LayerBackdrop, val owner: View, val capabilities: BackdropCapabilities)
internal val LocalGlassBackdrop = staticCompositionLocalOf<GlassSource?> { null }

@Composable
internal fun currentGlassSource(): GlassSource? {
    val view = LocalView.current
    return LocalGlassBackdrop.current?.takeIf { it.owner === view }
}

@Composable
internal fun cardMaterial(): String = if (LocalStyle.current == Appearance.Glass)
    LocalMobile.current.settings.optString("cardMaterial", "liquidGlass") else "solid"

internal fun glassRim(surface: Color, accent: Color): Brush {
    val dark = surface.luminance() < .5f
    return Brush.linearGradient(listOf(
        Color.White.copy(alpha = if (dark) .24f else .92f),
        accent.copy(alpha = if (dark) .08f else .12f),
        Color.White.copy(alpha = if (dark) .10f else .68f),
    ))
}

// Only floating controls use a lens. Repeated refractive layers in scrollable panels
// have caused RenderThread crashes on some GPUs. The caller draws a single rim.
internal fun Modifier.sampleGlass(
    source: GlassSource,
    effect: GlassEffect,
    shape: Shape,
    tint: Color,
    radius: Dp,
    lensHeight: Dp = 0.dp,
): Modifier {
    val liquid = effect == GlassEffect.Liquid
    val sheen = Brush.verticalGradient(listOf(
        Color.White.copy(alpha = if (tint.luminance() < .5f) .055f else .18f), Color.Transparent,
    ))
    return drawPlainBackdrop(backdrop = source.layer, shape = { shape }, effects = {
        if (liquid) vibrancy()
        if (radius > 0.dp) blur(radius.toPx())
        if (liquid && lensHeight > 0.dp && size.isSpecified && size.minDimension > 0f) {
            val height = lensHeight.toPx().coerceAtMost(size.minDimension * .24f)
            lens(height, height * 1.35f, depthEffect = true)
        }
    }, onDrawSurface = {
        drawRect(tint)
        drawRect(sheen)
    })
}
