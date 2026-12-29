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
import androidx.core.graphics.ColorUtils
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import org.json.JSONObject

internal enum class Appearance { Glass, Material }
internal val LocalDarkAppearance = staticCompositionLocalOf { false }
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
        glass = false, controlCornerDp = 12f, panelCornerDp = 24f,
        panelTintAlpha = 1f, highlightAlpha = 0f,
    )
}

// Scope the larger radius to cards. Fields, chips and thumbnails keep their
// own Material shapes, while a card and its clickable outer clip always match.
@Composable
internal fun panelShape() = if (LocalStyle.current == Appearance.Material)
    MaterialTheme.shapes.large else MaterialTheme.shapes.medium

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

internal const val DEFAULT_MONET_PRIMARY = 0xff1a73e8L
internal const val DEFAULT_MONET_SECONDARY = 0xff008675L

private class MonetTones(seed: Int, private val dark: Boolean) {
    private val lab = DoubleArray(3).also { ColorUtils.colorToLAB(seed, it) }
    private val chroma = kotlin.math.hypot(lab[1], lab[2])

    fun tone(light: Int, night: Int, limit: Double = 5.0): Color {
        val scale = limit / chroma.coerceAtLeast(limit)
        return Color(ColorUtils.LABToColor((if (dark) night else light).toDouble(), lab[1] * scale, lab[2] * scale))
    }
}

// Keep the surface palette tied to the primary seed. A second seed affects
// selection and secondary actions without changing surfaces or page colour.
private fun ColorScheme.monetSurfaces(seed: Int, dark: Boolean, secondarySeed: Int?): ColorScheme {
    val surfaces = MonetTones(seed, dark)
    val accent = secondarySeed?.let { MonetTones(it, dark) } ?: surfaces
    val secondaryColor = if (secondarySeed == null) secondary else accent.tone(38, 80, 44.0)
    return copy(
        surfaceTint = primary, surface = surfaces.tone(98, 6),
        surfaceContainerLowest = surfaces.tone(100, 4), surfaceContainerLow = surfaces.tone(96, 10),
        surfaceContainer = surfaces.tone(94, 12), surfaceContainerHigh = surfaces.tone(92, 17),
        surfaceContainerHighest = surfaces.tone(90, 22), surfaceVariant = surfaces.tone(90, 30, 8.0),
        onSurface = surfaces.tone(10, 90), onBackground = surfaces.tone(10, 90), onSurfaceVariant = surfaces.tone(30, 80, 8.0),
        secondary = secondaryColor, onSecondary = if (secondarySeed == null) onSecondary else contrastInk(secondaryColor),
        secondaryContainer = if (secondarySeed == null) accent.tone(90, 30, 19.0) else accent.tone(88, 32, 32.0),
        onSecondaryContainer = accent.tone(10, 90, 17.0),
    )
}

internal enum class AccentSource { System, BuiltIn, Single, Dual }

// A fresh Monet selection follows the system palette unless the user already chose an accent.
internal fun JSONObject.accentSource(api: Int): AccentSource {
    val monet = optString("themeStyle") == "material"
    if (monet && optBoolean("useMonetPair")) return AccentSource.Dual
    val custom = optLong("themeColor") != 0L && optBoolean("useThemeColor", true)
    if (api >= 31 && optBoolean("useDynamicColor", monet && !custom)) return AccentSource.System
    return if (custom) AccentSource.Single else AccentSource.BuiltIn
}

internal fun JSONObject.usesDynamicColor(api: Int) = accentSource(api) == AccentSource.System

internal fun ColorScheme.pluginPalette(overrides: JSONObject?, dark: Boolean, black: Boolean): ColorScheme {
    val values = overrides ?: return this
    if (values.optBoolean("dark_mode", dark) != dark) return this
    fun role(key: String, fallback: Color): Color {
        val raw = values.optString(key + "_color")
        if (raw.length != 9) return fallback
        return raw.drop(1).toLongOrNull(16)?.let { Color(it.toInt()) } ?: fallback
    }
    fun ink(request: Color, surface: Color): Color {
        val a = request.luminance() + .05f
        val b = surface.luminance() + .05f
        return if (maxOf(a, b) >= 4.5f * minOf(a, b)) request else contrastInk(surface)
    }
    val paper = if (black) Color.Black else role("page", background)
    val panel = role("surface", surface)
    val elevated = role("raised", surfaceContainerHigh)
    val text = role("text", onSurface)
    val accent = role("accent", primary)
    val selection = role("selection", secondaryContainer)
    return copy(background = paper, onBackground = ink(text, paper), surface = panel,
        surfaceContainer = role("surface", surfaceContainer), surfaceContainerLow = role("surface", surfaceContainerLow),
        surfaceContainerHigh = elevated, surfaceContainerHighest = role("raised", surfaceContainerHighest),
        onSurface = ink(text, panel), onSurfaceVariant = ink(role("muted", onSurfaceVariant), panel),
        outline = role("outline", outline), outlineVariant = role("outline", outlineVariant),
        primary = ink(accent, panel), onPrimary = contrastInk(ink(accent, panel)),
        secondaryContainer = selection, onSecondaryContainer = ink(text, selection),
        secondary = role("focus", secondary), onSecondary = contrastInk(role("focus", secondary)),
        surfaceTint = role("focus", surfaceTint))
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
    val source = prefs.accentSource(Build.VERSION.SDK_INT)
    val seed = when (source) {
        AccentSource.Single -> prefs.optLong("themeColor").toInt()
        AccentSource.Dual -> prefs.optLong("monetPrimaryColor", DEFAULT_MONET_PRIMARY).toInt()
        else -> null
    }
    val secondarySeed = if (source == AccentSource.Dual) prefs.optLong("monetSecondaryColor", DEFAULT_MONET_SECONDARY).toInt() else null
    val colors = remember(context, configuration, style, dark, seed, secondarySeed, source) {
        val base = themeColors(style, dark)
        if (source == AccentSource.System && Build.VERSION.SDK_INT >= 31) {
            if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        } else if (seed != null) {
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
            if (style == Appearance.Glass) accent else accent.monetSurfaces(seed, dark, secondarySeed)
        } else base
    }
    // Only the page becomes black. Menus and cards retain their surface colors.
    val pureBlack = dark && prefs.optBoolean("pureBlackBackground")
    val overrides = prefs.optJSONObject("pluginAppearance")
    val palette = remember(style, colors, dark, pureBlack, overrides) {
        val page = when {
            pureBlack -> Color.Black
            dark -> Color(0xFF1C1C1E)
            else -> Color.White
        }
        val base = if (style != Appearance.Glass) colors.copy(background = page) else colors.copy(
            background = page,
            secondaryContainer = lerp(colors.surface, colors.primary, if (dark) .19f else .12f),
            onSecondaryContainer = colors.onPrimaryContainer,
            surfaceContainerHigh = lerp(colors.surface, colors.primary, if (dark) .12f else .06f),
            surfaceContainerHighest = colors.surfaceVariant,
            outline = lerp(colors.surface, colors.onSurface, .58f),
        )
        base.pluginPalette(overrides, dark, pureBlack)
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
    val defaults = when (style) {
        Appearance.Glass -> Shapes(
            small = RoundedCornerShape((tokens.controlCornerDp * .67f).dp),
            medium = RoundedCornerShape((tokens.panelCornerDp * .92f).dp),
            large = RoundedCornerShape((tokens.panelCornerDp * 1.23f).dp),
        )
        Appearance.Material -> Shapes(large = RoundedCornerShape(tokens.panelCornerDp.dp))
    }
    fun corner(key: String) = overrides?.optInt(key, -1)?.takeIf { it in 0..32 }?.let { RoundedCornerShape(it.dp) }
    val control = corner("control_radius")
    val card = corner("card_radius")
    val shapes = defaults.copy(small = control ?: defaults.small,
        medium = (if (style == Appearance.Glass) card else control) ?: defaults.medium, large = card ?: defaults.large)
    val motionDisabled = prefs.optBoolean("disableAnimations") || rememberSystemAnimationsOff()
    CompositionLocalProvider(LocalStyle provides style, LocalMobile provides app, LocalDarkAppearance provides dark,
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
    // Hide custom backgrounds in black mode without erasing them.
    if (colors.background == Color.Black) {
        Box(modifier.fillMaxSize().background(Color.Black))
        return
    }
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
    val gradient = end != -1L && prefs.accentSource(Build.VERSION.SDK_INT) == AccentSource.Single
    val glass = LocalStyle.current == Appearance.Glass
    val background = if (gradient) {
        val accent = Color(end.toInt()).copy(alpha = 1f)
        Modifier.background(Brush.linearGradient(listOf(lerp(colors.background, colors.primary, .09f),
            colors.background, lerp(colors.background, accent, .20f))))
    } else Modifier.background(colors.background)
    Box(modifier.fillMaxSize().then(background)) {
        wallpaper?.let {
            val opacity = prefs.optDouble("backgroundOpacity", .28).toFloat()
            Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop,
                alpha = wallpaperAlpha(opacity, glass))
        }
    }
}
