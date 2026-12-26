package com.ffmpegpp.ffmpegpp_gui

import android.view.View
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.drawPlainBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
import org.json.JSONObject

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

internal fun JSONObject.resolvedCardMaterial(): String = when (val material = optString("cardMaterial")) {
    "solid", "frosted", "liquidGlass", "transparentLiquidGlass" -> material
    else -> if (optString("themePreset") == "frosted") "frosted" else "liquidGlass"
}

@Composable
internal fun cardMaterial(): String = if (LocalStyle.current == Appearance.Glass)
    LocalMobile.current.settings.resolvedCardMaterial() else "solid"

// Preserve the Flutter preset ranges when restoring existing themes. A malformed
// numeric string (including NaN or Infinity) must never reach a shader.
internal data class GlassLighting(val highlight: Float = 1f, val position: Float = 0f, val edge: Float = 1f)

internal fun JSONObject.glassValue(key: String, fallback: Float, max: Float): Float =
    optDouble(key).toFloat().takeIf { it.isFinite() }?.coerceIn(0f, max) ?: fallback

internal fun glassLighting(settings: JSONObject): GlassLighting {
    val frosted = settings.optString("themePreset") == "frosted"
    return GlassLighting(
        settings.glassValue("glassHighlight", if (frosted) .35f else 1f, 1.6f),
        settings.glassValue("glassLightPos", 0f, 1f),
        settings.glassValue("glassEdge", if (frosted) .5f else 1f, 2f),
    )
}

internal val LocalGlassLighting = staticCompositionLocalOf { GlassLighting() }

@Composable
internal fun glassRim(surface: Color, accent: Color): Brush {
    val dark = surface.luminance() < .5f
    val light = LocalGlassLighting.current
    fun edge(strength: Float): Color {
        val alpha = (if (dark) .09f else .34f) + strength * light.highlight * (if (dark) .22f else .58f)
        return Color.White.copy(alpha = (alpha * light.edge).coerceAtMost(1f))
    }
    return Brush.linearGradient(listOf(
        edge(1f - light.position),
        accent.copy(alpha = (if (dark) .09f else .12f) * light.edge),
        edge(light.position),
    ))
}

// A grazing light forms two bright arcs on opposite sides of the lens. Keep
// the central area clear. Software Canvas lacks elevation shadows, so use a
// small stack of feathered contact strokes outside the silhouette there.
@Composable
internal fun Modifier.floatingGlassEdge(accelerated: Boolean): Modifier {
    val colors = MaterialTheme.colorScheme
    val light = LocalGlassLighting.current
    val dark = colors.surface.luminance() < .5f
    val shade = if (dark) Color.Black else colors.onSurface
    val outer = if (!accelerated) this else shadow(7.dp, CircleShape, clip = false,
        spotColor = shade.copy(alpha = .42f))
    return outer.drawWithCache {
        val width = .85.dp.toPx()
        val line = Stroke(width)
        val inset = Offset(width / 2f, width / 2f)
        val bounds = Size(size.width - width, size.height - width)
        val corner = CornerRadius(bounds.minDimension.coerceAtLeast(0f) / 2f)
        val offset = Offset(0f, 2.dp.toPx())
        val shadow = if (accelerated) emptyList() else List(6) { Stroke(2f * (it + 1).dp.toPx()) }
        val glint = light.highlight * light.edge * (if (dark) .43f else .96f)
        val start = Color.White.copy(alpha = (glint * (1f - light.position * .62f)).coerceAtMost(1f))
        val end = Color.White.copy(alpha = (glint * (.38f + light.position * .62f)).coerceAtMost(1f))
        val dim = colors.onSurface.copy(alpha = .12f * light.edge)
        val rim = Brush.linearGradient(0f to start, .30f to end, .58f to dim, .93f to start, 1f to end)
        val bevel = Brush.verticalGradient(0f to start, .16f to Color.Transparent,
            .81f to Color.Transparent, .94f to shade.copy(alpha = .12f * light.edge), 1f to end)
        onDrawWithContent {
            if (bounds.minDimension > 0f) shadow.forEachIndexed { i, stroke ->
                drawRoundRect(shade, offset, size, corner,
                    alpha = (6 - i) * (if (dark) .009f else .0035f), style = stroke)
            }
            drawContent()
            if (bounds.minDimension > 0f) {
                drawRoundRect(bevel, inset, bounds, corner, alpha = .44f)
                drawRoundRect(rim, inset, bounds, corner, style = line)
            }
        }
    }
}

// Software canvas and pre-Android 12 devices cannot blur the page underneath.
// Keep the label band dense enough to suppress text from a scrolling list and
// let the page colour show through towards the edges. No extra recording layer.
@Composable
internal fun Modifier.glassFallback(colors: ColorScheme, shape: Shape, liquid: Boolean): Modifier {
    val light = LocalGlassLighting.current
    val dark = colors.surface.luminance() < .5f
    val clarity = LocalMobile.current.settings.glassValue("glassClarity", .45f, 1f)
    val opacity = if (liquid) .98f - clarity * .06f else .99f - clarity * .02f
    val body = lerp(colors.surface, colors.primary, if (dark) .075f else .035f)
    val shade = lerp(body, colors.primary, if (dark) .06f else .08f)
    val fill = Brush.verticalGradient(
        0f to body.copy(alpha = opacity - .36f),
        .15f to body.copy(alpha = opacity),
        .84f to colors.surface.copy(alpha = opacity),
        1f to shade.copy(alpha = opacity - .34f),
    )
    val strength = light.highlight * (if (dark) .11f else .47f) * (if (liquid) 1f else .5f)
    val shine = Brush.linearGradient(
        0f to Color.White.copy(alpha = strength * (1f - light.position)),
        .52f to Color.White.copy(alpha = 0f),
        1f to Color.White.copy(alpha = strength * light.position),
    )
    return background(fill, shape).background(shine, shape)
}

// A coloured outer contour separates the pill from both white cards and the
// pale workspace. The inner highlight follows the selected direction of light.
@Composable
internal fun Modifier.glassPill(colors: ColorScheme): Modifier {
    val light = LocalGlassLighting.current
    val dark = colors.surface.luminance() < .5f
    val base = colors.primaryContainer
    val shade = lerp(base, colors.primary, if (dark) .06f else .10f)
    val strength = light.highlight * if (dark) .09f else .43f
    val fill = Brush.linearGradient(
        0f to lerp(base, Color.White, strength * (1f - light.position)).copy(alpha = .95f),
        .55f to shade.copy(alpha = .80f),
        1f to lerp(base, Color.White, strength * light.position).copy(alpha = .88f),
    )
    val rim = Brush.verticalGradient(listOf(
        colors.primary.copy(alpha = if (dark) .52f else .28f),
        colors.primary.copy(alpha = if (dark) .36f else .42f),
    ))
    val reflection = glassRim(colors.surface, colors.primary)
    return background(fill, CircleShape).border(1.dp, rim, CircleShape).drawWithCache {
        val thickness = 1.dp.toPx()
        val inset = thickness * 1.5f
        val bounds = Size(size.width - 2 * inset, size.height - 2 * inset)
        val corner = CornerRadius(bounds.minDimension / 2f)
        val stroke = Stroke(thickness)
        onDrawBehind {
            if (bounds.width > 0f && bounds.height > 0f) {
                drawRoundRect(reflection, Offset(inset, inset), bounds, corner, style = stroke)
            }
        }
    }
}

// Only floating controls use a lens. Repeated refractive layers in scrollable panels
// have caused RenderThread crashes on some GPUs. The caller draws a single rim.
@Composable
internal fun Modifier.sampleGlass(
    source: GlassSource,
    effect: GlassEffect,
    shape: Shape,
    tint: Color,
    radius: Dp,
    lensHeight: Dp = 0.dp,
): Modifier {
    val liquid = effect == GlassEffect.Liquid
    val light = LocalGlassLighting.current
    val strength = light.highlight * if (tint.luminance() < .5f) .055f else .18f
    val sheen = Brush.linearGradient(listOf(
        Color.White.copy(alpha = strength * (1f - light.position)),
        Color.White.copy(alpha = strength * light.position),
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
        if (strength > 0f) drawRect(sheen)
    })
}
