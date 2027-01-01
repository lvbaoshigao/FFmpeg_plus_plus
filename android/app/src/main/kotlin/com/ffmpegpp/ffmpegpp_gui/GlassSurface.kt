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
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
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
    val dim = lerp(surface, accent, .48f).copy(alpha = .12f * light.edge)
    val shade = if (dark) dim else lerp(accent, Color.Black, .56f).copy(alpha = .19f * light.edge)
    return Brush.linearGradient(0f to edge(1f - light.position), .26f to shade,
        .46f to dim, .7f to edge(light.position), 1f to shade)
}

// A field sits directly on its card, with no intervening text to obscure. Give
// it one translucent surface. Reusing the popup scrim here hides the card.
@Composable
internal fun Modifier.glassChoiceFace(shape: Shape, active: Boolean, enabled: Boolean): Modifier {
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < .5f
    val light = LocalGlassLighting.current
    val clarity = LocalMobile.current.settings.glassValue("glassClarity", .45f, 1f)
    val alpha = (if (enabled) .38f - .23f * clarity else .09f)
    val tint = if (active) colors.primaryContainer else if (dark) Color.White else colors.surface
    val fill = tint.copy(alpha = alpha * if (dark && !active) .34f else 1f)
    val edge = if (active) colors.primary.copy(alpha = .78f) else colors.onSurface.copy(alpha = .09f)
    val rim = glassRim(colors.surface, colors.primary)
    return background(fill, shape).drawWithCache {
        val outline = shape.createOutline(size, layoutDirection, this)
        val amount = light.highlight * (if (dark) .14f else .68f)
        val reflection = Brush.linearGradient(0f to Color.White.copy(alpha = (amount * (1f - light.position)).coerceAtMost(1f)),
            .36f to Color.Transparent, .72f to colors.primary.copy(alpha = .04f),
            1f to Color.White.copy(alpha = (amount * light.position).coerceAtMost(1f)))
        val stroke = Stroke(1.dp.toPx())
        onDrawBehind {
            drawOutline(outline, reflection)
            drawOutline(outline, rim, style = stroke)
        }
    }.border(if (active) 1.5.dp else .5.dp, edge, shape)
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
    val outer = if (!accelerated) this else shadow(3.dp, CircleShape, clip = false,
        spotColor = shade.copy(alpha = .18f))
    return outer.drawWithCache {
        val width = .85.dp.toPx()
        val line = Stroke(width)
        val inset = Offset(width / 2f, width / 2f)
        val bounds = Size(size.width - width, size.height - width)
        val corner = CornerRadius(bounds.minDimension.coerceAtLeast(0f) / 2f)
        val offset = Offset(0f, 2.dp.toPx())
        val shadow = if (accelerated) emptyList() else List(3) { Stroke(2f * (it + 1).dp.toPx()) }
        val glint = light.highlight * light.edge * (if (dark) .28f else .62f)
        val start = Color.White.copy(alpha = (glint * (1f - light.position * .62f)).coerceAtMost(1f))
        val end = Color.White.copy(alpha = (glint * (.38f + light.position * .62f)).coerceAtMost(1f))
        val dim = colors.onSurface.copy(alpha = .12f * light.edge)
        val rim = Brush.linearGradient(0f to start, .30f to end, .58f to dim, .93f to start, 1f to end)
        onDrawWithContent {
            if (bounds.minDimension > 0f) shadow.forEachIndexed { i, stroke ->
                drawRoundRect(shade, offset, size, corner,
                    alpha = (3 - i) * (if (dark) .007f else .003f), style = stroke)
            }
            drawContent()
            if (bounds.minDimension > 0f) {
                drawRoundRect(rim, inset, bounds, corner, style = line)
            }
        }
    }
}

// Software canvas and pre-Android 12 devices cannot blur the page underneath.
// Use one even tint when true backdrop blur is unavailable. A translucent
// rim or broad artificial highlight would reveal a second, sharp copy of the
// scrolling page along the edge and make the material look out of focus.
@Composable
internal fun Modifier.glassFallback(colors: ColorScheme, shape: Shape, liquid: Boolean): Modifier {
    val dark = colors.surface.luminance() < .5f
    val clarity = LocalMobile.current.settings.glassValue("glassClarity", .45f, 1f)
    val opacity = if (liquid) .98f - clarity * .025f else .99f
    val body = lerp(colors.surface, colors.onSurface, if (dark) .055f else .025f)
    return background(body.copy(alpha = opacity), shape)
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
    layerBlock: (GraphicsLayerScope.() -> Unit)? = null,
): Modifier {
    val liquid = effect == GlassEffect.Liquid
    val light = LocalGlassLighting.current
    val strength = light.highlight * if (tint.luminance() < .5f) .04f else .09f
    val sheen = Brush.linearGradient(listOf(
        Color.White.copy(alpha = strength * (1f - light.position)),
        Color.White.copy(alpha = strength * light.position),
    ))
    // Let the backdrop invert the same transform that moves its surface. An
    // external graphicsLayer scales the captured wallpaper as well, causing
    // a displaced second image under a pressed or expanding control.
    return drawPlainBackdrop(backdrop = source.layer, shape = { shape }, layerBlock = layerBlock, effects = {
        if (radius > 0.dp) blur(radius.toPx())
        if (liquid && lensHeight > 0.dp && size.isSpecified && size.minDimension > 0f) {
            val height = minOf(lensHeight.toPx(), 4.dp.toPx(), size.minDimension * .10f)
            lens(height, height * .35f, depthEffect = false, chromaticAberration = false)
        }
    }, onDrawSurface = {
        drawRect(tint)
        if (strength > 0f) drawRect(sheen)
    })
}
