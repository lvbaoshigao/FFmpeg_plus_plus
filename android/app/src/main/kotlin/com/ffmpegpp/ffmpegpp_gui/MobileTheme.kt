package com.ffmpegpp.ffmpegpp_gui

import android.graphics.BitmapFactory
import android.graphics.Typeface
import android.os.Build
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import org.json.JSONObject

internal enum class Appearance { Glass, Material }
internal val LocalStyle = staticCompositionLocalOf { Appearance.Glass }
internal val LocalMobile = staticCompositionLocalOf<MobileApp> { error("MobileTheme is missing") }
internal data class ControlThemeTokens(
    val glass: Boolean,
    val controlCornerDp: Float,
    val panelCornerDp: Float,
    val panelTintAlpha: Float,
    val highlightAlpha: Float,
)

internal fun controlThemeTokens(style: Appearance) = when (style) {
    Appearance.Glass -> ControlThemeTokens(
        glass = true, controlCornerDp = 24f, panelCornerDp = 26f,
        panelTintAlpha = .86f, highlightAlpha = .24f,
    )
    Appearance.Material -> ControlThemeTokens(
        glass = false, controlCornerDp = 12f, panelCornerDp = 16f,
        panelTintAlpha = 1f, highlightAlpha = 0f,
    )
}

private fun themeColors(style: Appearance, dark: Boolean): ColorScheme {
    if (style == Appearance.Material) return if (dark) darkColorScheme() else lightColorScheme()
    return if (dark) darkColorScheme(
        primary = Color(0xFF91BFFF),
        onPrimary = Color(0xFF09295B), primaryContainer = Color(0xFF243F70),
        onPrimaryContainer = Color(0xFFE3EDFF), secondary = Color(0xFF89D7DA),
        onSecondary = Color(0xFF00373B), background = Color(0xFF0B101C),
        surface = Color(0xFF192235),
        surfaceContainer = Color(0xFF232C3F), surfaceVariant = Color(0xFF2D3547),
        onSurfaceVariant = Color(0xFFC4CDDF), outlineVariant = Color(0xFF424D61),
        onSurface = Color(0xFFF0F3FC), onBackground = Color(0xFFF0F3FC),
    ) else lightColorScheme(
        primary = Color(0xFF0958CC),
        onPrimary = Color.White, primaryContainer = Color(0xFFDCE8FF),
        onPrimaryContainer = Color(0xFF0C3474), secondary = Color(0xFF05666C),
        onSecondary = Color.White, background = Color(0xFFF4F6FC),
        surface = Color.White, surfaceContainer = Color(0xFFF3F6FC),
        surfaceVariant = Color(0xFFE5ECF6), onSurfaceVariant = Color(0xFF3D4E67),
        outlineVariant = Color(0xFFC7D1E2), onSurface = Color(0xFF13213A), onBackground = Color(0xFF13213A),
    )
}

internal fun contrastInk(color: Color): Color = if (color.luminance() > 0.179f) Color.Black else Color.White

// A fresh Monet selection follows the system palette unless the user already chose an accent.
internal fun JSONObject.usesDynamicColor(api: Int): Boolean {
    if (api < 31) return false
    val custom = optLong("themeColor") != 0L && optBoolean("useThemeColor", true)
    return optBoolean("useDynamicColor", optString("themeStyle") == "material" && !custom)
}

private fun JSONObject.fontZoom() = optDouble("fontSize", 17.0).toFloat().coerceIn(10f, 28f) / 17f

@Composable
internal fun MobileTheme(app: MobileApp, preview: JSONObject? = null, content: @Composable () -> Unit) {
    val prefs = preview ?: app.settings
    val dark = when (prefs.optString("colorMode")) {
        "light" -> false
        "dark" -> true
        else -> isSystemInDarkTheme()
    }
    val style = when (prefs.optString("themeStyle")) {
        "material" -> Appearance.Material
        else -> Appearance.Glass
    }
    val context = LocalContext.current
    val configuration = LocalConfiguration.current
    val dynamic = prefs.usesDynamicColor(Build.VERSION.SDK_INT)
    val seed = prefs.optLong("themeColor", 0).toInt()
    val custom = prefs.optBoolean("useThemeColor", seed != 0)
    val colors = remember(context, configuration, style, dark, seed, dynamic, custom) {
        val base = themeColors(style, dark)
        if (dynamic && Build.VERSION.SDK_INT >= 31) {
            if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        } else if (custom && seed != 0) {
            var color = Color(seed).copy(alpha = 1f)
            // Accent text also appears directly on the page. Preserve legibility
            // when a user chooses yellow in light mode or navy in dark mode.
            val ink = if (dark) Color.White else Color.Black
            repeat(12) {
                if (if (dark) color.luminance() < .30f else color.luminance() > .15f) color = lerp(color, ink, .14f)
            }
            val container = lerp(base.surface, color, if (dark) .26f else .15f)
            val accent = base.copy(primary = color, onPrimary = contrastInk(color), primaryContainer = container,
                onPrimaryContainer = contrastInk(container))
            if (style == Appearance.Glass) accent else {
                // Tint Material surfaces and tonal controls with the chosen accent, including plugin colors.
                val secondary = lerp(base.surface, color, if (dark) .21f else .10f)
                accent.copy(surfaceTint = color, secondaryContainer = secondary,
                    onSecondaryContainer = contrastInk(secondary),
                    surfaceContainer = lerp(base.surfaceContainer, color, .025f),
                    surfaceContainerHigh = lerp(base.surfaceContainerHigh, color, .045f),
                    surfaceContainerHighest = lerp(base.surfaceContainerHighest, color, .065f))
            }
        } else base
    }
    // Keep thumbnail placeholders and tertiary actions in the same palette, including
    // when the user supplies their own accent instead of using dynamic colours.
    val palette = remember(style, colors, dark) {
        if (style != Appearance.Glass) colors else colors.copy(
            secondaryContainer = lerp(colors.surface, colors.primary, if (dark) .19f else .12f),
            onSecondaryContainer = colors.onPrimaryContainer,
            surfaceContainerHigh = lerp(colors.surface, colors.primary, if (dark) .12f else .06f),
            surfaceContainerHighest = colors.surfaceVariant,
            outline = lerp(colors.surface, colors.onSurface, .58f),
        )
    }
    val fontName = prefs.optString("fontFamily")
    val family by produceState<FontFamily?>(null, fontName) {
        value = withContext(Dispatchers.IO) {
            if (fontName.isBlank()) null else runCatching {
                if (File(fontName).isFile) FontFamily(Typeface.createFromFile(fontName))
                else FontFamily(Typeface.create(fontName, Typeface.NORMAL))
            }.getOrNull()
        }
    }
    val weight = prefs.optInt("fontWeightIndex", 1).coerceIn(0, 4)
    val type = remember(family, weight) {
        val defaults = Typography()
        fun TextStyle.styled(title: Boolean = false) = copy(
            fontFamily = family ?: FontFamily.SansSerif,
            fontWeight = FontWeight((300 + 100 * weight + if (title) 200 else 0).coerceAtMost(900)),
        )
        with(defaults) {
            copy(displayLarge = displayLarge.styled(true), displayMedium = displayMedium.styled(true),
                displaySmall = displaySmall.styled(true), headlineLarge = headlineLarge.styled(true),
                headlineMedium = headlineMedium.styled(true), headlineSmall = headlineSmall.styled(true),
                titleLarge = titleLarge.styled(true), titleMedium = titleMedium.styled(true),
                titleSmall = titleSmall.styled(true), bodyLarge = bodyLarge.styled(),
                bodyMedium = bodyMedium.styled(), bodySmall = bodySmall.styled(),
                labelLarge = labelLarge.styled(), labelMedium = labelMedium.styled(), labelSmall = labelSmall.styled())
        }
    }
    val density = LocalDensity.current
    // A nested preview inherits the host's zoom. Replace that factor, keeping the system font scale.
    val zoom = prefs.fontZoom() / if (preview == null) 1f else app.settings.fontZoom()
    val tokens = controlThemeTokens(style)
    val shapes = when (style) {
        Appearance.Glass -> Shapes(
            small = RoundedCornerShape((tokens.controlCornerDp * .67f).dp),
            medium = RoundedCornerShape((tokens.panelCornerDp * .92f).dp),
            large = RoundedCornerShape((tokens.panelCornerDp * 1.23f).dp),
        )
        Appearance.Material -> Shapes()
    }
    val motionDisabled = prefs.optBoolean("disableAnimations") || rememberSystemAnimationsOff()
    CompositionLocalProvider(LocalStyle provides style, LocalMobile provides app,
        LocalMotionDisabled provides motionDisabled,
        LocalGlassLighting provides glassLighting(prefs),
        LocalDensity provides Density(density.density, density.fontScale * zoom)) {
        MaterialTheme(colorScheme = palette, typography = type, shapes = shapes, content = content)
    }
}

// A single contrast veil protects page text and the recorded background together.
// The visible wallpaper strength still increases across the whole slider range.
internal fun wallpaperAlpha(opacity: Float, glass: Boolean): Float {
    val amount = opacity.coerceIn(0f, 1f)
    return if (glass) amount / (1f + 4f * amount) else amount
}

@Composable
internal fun WorkspaceBackdrop(app: MobileApp, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    val path = app.settings.optString("backgroundImage")
    val wallpaper by produceState<ImageBitmap?>(null, path) {
        value = null
        if (path.isNotBlank()) value = withContext(Dispatchers.IO) {
            runCatching {
                val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true; inSampleSize = 1 }
                BitmapFactory.decodeFile(path, opts)
                opts.inJustDecodeBounds = false
                while (opts.outWidth.toLong() * opts.outHeight / opts.inSampleSize / opts.inSampleSize > 2_000_000)
                    opts.inSampleSize *= 2
                BitmapFactory.decodeFile(path, opts)?.asImageBitmap()
            }.getOrNull()
        }
    }
    val prefs = app.settings
    val end = prefs.optLong("themeColor2", -1L)
    val gradient = end != -1L && prefs.optBoolean("useThemeColor", prefs.optLong("themeColor") != 0L) &&
        !prefs.usesDynamicColor(Build.VERSION.SDK_INT)
    val glass = LocalStyle.current == Appearance.Glass
    val background = if (gradient || glass) {
        val accent = if (gradient) Color(end.toInt()).copy(alpha = 1f) else colors.secondary
        Modifier.background(Brush.linearGradient(listOf(lerp(colors.background, colors.primary, if (gradient) .09f else .055f),
            colors.background, lerp(colors.background, accent, if (gradient) .20f else .12f))))
    } else Modifier.background(colors.background)
    val reflections = if (glass && !gradient && path.isBlank()) Modifier.glassWallpaper(colors) else Modifier
    Box(modifier.fillMaxSize().then(background).then(reflections)) {
        wallpaper?.let {
            val opacity = prefs.optDouble("backgroundOpacity", .28).toFloat()
            Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
                alpha = wallpaperAlpha(opacity, glass))
        }
    }
}

// Broad, softly coloured waves give the dock and controls something to refract
// even on a fresh install. Cache the paths, not a full-resolution bitmap.
private fun Modifier.glassWallpaper(colors: ColorScheme) = drawWithCache {
    val w = size.width.coerceAtLeast(1f)
    val h = size.height.coerceAtLeast(1f)
    val dark = colors.background.luminance() < .5f
    val azure = if (dark) Color(0xFF3885FF) else Color(0xFF5194FF)
    val violet = lerp(colors.primary, Color(0xFF9071F5), .64f)
    val cyan = lerp(colors.secondary, Color(0xFF4BEAF4), .82f)
    fun glow(tint: Color, x: Float, y: Float, alpha: Float) = Brush.radialGradient(
        listOf(tint.copy(alpha = alpha), tint.copy(alpha = 0f)),
        center = Offset(w * x, h * y), radius = size.minDimension.coerceAtLeast(1f) * .87f,
    )
    val dawn = glow(cyan, .92f, .01f, if (dark) .19f else .28f)
    val dusk = glow(violet, .04f, .25f, if (dark) .11f else .10f)
    val reflection = glow(azure, .68f, .98f, if (dark) .34f else .27f)
    // Short, translucent folds cross the controls at the edges. The centre
    // stays quiet so filenames, status labels and graphs remain legible.
    val top = Path().apply {
        moveTo(.43f*w, -.02f*h)
        cubicTo(.71f*w, .01f*h, .73f*w, .16f*h, 1.1f*w, .075f*h)
        lineTo(1.1f*w, -.02f*h); close()
    }
    val topFill = Brush.linearGradient(listOf(
        violet.copy(alpha = .40f), azure.copy(alpha = .45f), cyan.copy(alpha = .08f),
    ), Offset(.59f*w, -.03f*h), Offset(.84f*w, .095f*h))
    val glint = Path().apply {
        moveTo(.63f*w, -.02f*h)
        cubicTo(.77f*w, .018f*h, .81f*w, .118f*h, 1.1f*w, .072f*h)
        lineTo(1.1f*w, -.02f*h); close()
    }
    val glintFill = Brush.linearGradient(listOf(Color.White.copy(alpha = if (dark) .05f else .46f),
        cyan.copy(alpha = .11f), azure.copy(alpha = .34f)), Offset(.73f*w, .08f*h), Offset(.92f*w, -.04f*h))
    val back = Path().apply {
        moveTo(0f, h * .71f)
        cubicTo(.38f*w, .73f*h, .52f*w, 1.07f*h, w, .91f*h)
        lineTo(w, h); lineTo(0f, h); close()
    }
    val front = Path().apply {
        moveTo(0f, .97f*h)
        cubicTo(.42f*w, 1.03f*h, .59f*w, .73f*h, w, .72f*h)
        lineTo(w, h); lineTo(0f, h); close()
    }
    val backFill = Brush.linearGradient(listOf(violet.copy(alpha = .40f), azure.copy(alpha = .15f),
        cyan.copy(alpha = .49f)), Offset(0f, .72f*h), Offset(w, h))
    val frontFill = Brush.linearGradient(listOf(azure.copy(alpha = .64f), violet.copy(alpha = .30f),
        cyan.copy(alpha = .57f)), Offset(0f, h), Offset(w, .8f*h))
    val edge = Color.White.copy(alpha = if (dark) .18f else .52f)
    val stroke = androidx.compose.ui.graphics.drawscope.Stroke(.8.dp.toPx())
    onDrawBehind {
        drawRect(dawn); drawRect(dusk); drawRect(reflection)
        drawPath(top, topFill); drawPath(top, edge, style = stroke)
        drawPath(glint, glintFill); drawPath(glint, edge, style = stroke)
        drawPath(back, backFill); drawPath(back, edge, style = stroke)
        drawPath(front, frontFill); drawPath(front, edge, style = stroke)
    }
}
