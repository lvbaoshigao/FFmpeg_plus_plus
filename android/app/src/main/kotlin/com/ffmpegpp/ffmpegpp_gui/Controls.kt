package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.snap
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy

@Composable
fun PageHeader(title: String, subtitle: String? = null, onBack: (() -> Unit)? = null,
               actions: @Composable RowScope.() -> Unit = {}) {
    val large = LocalStyle.current == Appearance.Miuix && onBack == null
    val app = LocalMobile.current
    Row(Modifier.fillMaxWidth().defaultMinSize(minHeight = 64.dp)
        .padding(start = if (onBack == null) 20.dp else 4.dp, end = 8.dp, top = if (large) 16.dp else 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) IconButton(
            onClick = onBack,
            modifier = Modifier.size(48.dp).background(
                MaterialTheme.colorScheme.surfaceContainer.copy(
                    alpha = if (LocalStyle.current == Appearance.Glass) .58f else .78f,
                ),
                CircleShape,
            ),
        ) {
            Icon(Icons.AutoMirrored.Rounded.ArrowBack, app.t("返回", "Back"))
        }
        Column(Modifier.weight(1f).padding(end = 4.dp)) {
            Text(title, Modifier.semantics { heading() }, maxLines = 2, overflow = TextOverflow.Ellipsis,
                style = if (large) MaterialTheme.typography.headlineMedium else MaterialTheme.typography.titleLarge)
            if (!subtitle.isNullOrBlank()) Text(subtitle, color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        actions()
    }
}

@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val prefs = LocalMobile.current.settings
    val style = LocalStyle.current
    if (style == Appearance.Miuix) {
        val colors = MaterialTheme.colorScheme
        val tokens = controlThemeTokens(style)
        Surface(
            modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 6.dp),
            shape = RoundedCornerShape(tokens.panelCornerDp.dp),
            color = colors.surfaceContainer.copy(alpha = tokens.panelTintAlpha),
            contentColor = colors.onSurface,
            border = BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .24f)),
        ) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
        }
        return
    }
    val material = prefs.optString("cardMaterial", if (style == Appearance.Glass) "liquidGlass" else "solid")
    val liquidRequested = material == "liquidGlass" || material == "transparentLiquidGlass"
    val glassRequested = liquidRequested || material == "frosted"
    val backdrop = LocalGlassBackdrop.current
    val liquid = liquidRequested && backdrop != null && Build.VERSION.SDK_INT >= 33
    // API 31/32 supports blur but not the API 33 RuntimeShader lens pipeline.
    val frosted = material == "frosted" && backdrop != null && Build.VERSION.SDK_INT >= 31
    val sampled = liquid || frosted
    val colors = MaterialTheme.colorScheme
    val userOpacity = prefs.optDouble("cardOpacity", 1.0).toFloat().coerceIn(.45f, 1f)
    val unsupportedGlass = liquidRequested && !liquid || material == "frosted" && !frosted
    val opacity = if (unsupportedGlass) 1f else userOpacity * when (material) {
        "transparentLiquidGlass" -> .72f
        "liquidGlass" -> .86f
        "frosted" -> .93f
        else -> 1f
    }
    val shape = MaterialTheme.shapes.medium
    val edge = when {
        prefs.optBoolean("borderEnabled") -> BorderStroke(prefs.optDouble("borderWidth", 1.0).toFloat().coerceIn(.5f, 4f).dp,
            Color(prefs.optLong("borderColor", 0xFF9E9E9E).toInt()))
        glassRequested -> BorderStroke(1.dp, Brush.linearGradient(listOf(Color.White.copy(alpha = .52f),
            colors.outlineVariant.copy(alpha = .26f), colors.primary.copy(alpha = .12f))))
        else -> null
    }
    val glassSurface = if (sampled) Modifier.drawBackdrop(backdrop = checkNotNull(backdrop), shape = { shape }, effects = {
        if (liquid) vibrancy()
        val radius = if (frosted) 10.dp else prefs.optDouble("glassBlur", 14.0).toFloat().coerceIn(0f, 40f).dp
        if (radius > 0.dp) blur(radius.toPx())
    }, onDrawSurface = {
        drawRect(colors.surface.copy(alpha = opacity))
        drawRect(Brush.linearGradient(listOf(
            Color.White.copy(alpha = .10f), Color.Transparent, colors.primary.copy(alpha = .05f),
        )))
    }) else Modifier
    val staticGlass = if (glassRequested && !sampled) Modifier.background(
        Brush.linearGradient(listOf(
            colors.surface.copy(alpha = opacity),
            colors.primaryContainer.copy(alpha = .38f),
            colors.surface.copy(alpha = opacity),
        )),
        shape,
    ) else Modifier
    Surface(modifier.fillMaxWidth().then(staticGlass).then(glassSurface), shape = shape,
        color = if (sampled || glassRequested && !sampled) Color.Transparent else colors.surface.copy(alpha = opacity),
        contentColor = colors.onSurface,
        border = edge, tonalElevation = if (style == Appearance.Material) 2.dp else 0.dp) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
    }
}

/** Filled secondary action with a readable opaque fallback and a 48dp minimum target. */
@Composable
internal fun LiquidActionButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    val prefs = LocalMobile.current.settings
    val style = LocalStyle.current
    val material = prefs.optString("cardMaterial", if (LocalStyle.current == Appearance.Glass) "liquidGlass" else "solid")
    val requested = material == "liquidGlass" || material == "transparentLiquidGlass"
    val backdrop = LocalGlassBackdrop.current
    val liquid = requested && backdrop != null && Build.VERSION.SDK_INT >= 33
    val frosted = material == "frosted" && backdrop != null && Build.VERSION.SDK_INT >= 31
    val colors = MaterialTheme.colorScheme
    if (style == Appearance.Miuix) {
        FilledTonalButton(
            onClick = onClick,
            modifier = modifier.heightIn(min = 48.dp),
            enabled = enabled,
            shape = RoundedCornerShape(controlThemeTokens(style).controlCornerDp.dp),
            colors = ButtonDefaults.filledTonalButtonColors(
                containerColor = colors.surfaceContainer,
                contentColor = colors.primary,
                disabledContainerColor = colors.surfaceContainer.copy(alpha = .60f),
                disabledContentColor = colors.onSurface.copy(alpha = .48f),
            ),
            content = content,
        )
        return
    }
    if (!requested && material != "frosted") {
        FilledTonalButton(onClick = onClick, modifier = modifier.heightIn(min = 48.dp), enabled = enabled, content = content)
        return
    }
    val shape = RoundedCornerShape(controlThemeTokens(style).controlCornerDp.dp)
    val surfaceModifier = if (liquid || frosted) Modifier.drawBackdrop(
        backdrop = checkNotNull(backdrop), shape = { shape }, effects = {
            if (liquid) vibrancy()
            blur(if (liquid) 8.dp.toPx() else 10.dp.toPx())
            if (liquid) lens(10.dp.toPx(), 16.dp.toPx(), depthEffect = true)
        }, onDrawSurface = {
            drawRect(colors.secondaryContainer.copy(alpha = if (liquid) (if (enabled) .82f else .52f) else .96f))
            drawRect(Brush.linearGradient(listOf(Color.White.copy(alpha = .16f), Color.Transparent, colors.primary.copy(alpha = .06f))))
        },
    ) else Modifier.background(
        Brush.linearGradient(listOf(
            colors.secondaryContainer.copy(alpha = if (enabled) .94f else .62f),
            colors.surface.copy(alpha = if (enabled) .92f else .72f),
            colors.primaryContainer.copy(alpha = if (enabled) .52f else .28f),
        )),
        shape,
    )
    Surface(onClick = onClick, modifier = modifier.heightIn(min = 48.dp).then(surfaceModifier),
        enabled = enabled, shape = shape, color = Color.Transparent, contentColor = colors.onSecondaryContainer,
        border = BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .48f)), tonalElevation = 0.dp) {
        Row(Modifier.defaultMinSize(minHeight = 48.dp).padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
            content = content)
    }
}

/** Outlined secondary action with the same glass treatment as [LiquidActionButton], but transparent-filled. */
@Composable
internal fun LiquidOutlinedButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    val prefs = LocalMobile.current.settings
    val style = LocalStyle.current
    val material = prefs.optString("cardMaterial", if (LocalStyle.current == Appearance.Glass) "liquidGlass" else "solid")
    val requested = material == "liquidGlass" || material == "transparentLiquidGlass"
    val backdrop = LocalGlassBackdrop.current
    val liquid = requested && backdrop != null && Build.VERSION.SDK_INT >= 33
    val frosted = material == "frosted" && backdrop != null && Build.VERSION.SDK_INT >= 31
    val colors = MaterialTheme.colorScheme
    if (style == Appearance.Miuix) {
        OutlinedButton(
            onClick = onClick,
            modifier = modifier.heightIn(min = 48.dp),
            enabled = enabled,
            shape = RoundedCornerShape(controlThemeTokens(style).controlCornerDp.dp),
            colors = ButtonDefaults.outlinedButtonColors(
                contentColor = colors.primary,
                disabledContentColor = colors.onSurface.copy(alpha = .48f),
            ),
            border = BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .68f)),
            content = content,
        )
        return
    }
    if (!requested && material != "frosted") {
        OutlinedButton(onClick = onClick, modifier = modifier.heightIn(min = 48.dp), enabled = enabled, content = content)
        return
    }
    val shape = RoundedCornerShape(controlThemeTokens(style).controlCornerDp.dp)
    val surfaceModifier = if (liquid || frosted) Modifier.drawBackdrop(
        backdrop = checkNotNull(backdrop), shape = { shape }, effects = {
            if (liquid) vibrancy()
            blur(if (liquid) 8.dp.toPx() else 10.dp.toPx())
            if (liquid) lens(10.dp.toPx(), 16.dp.toPx(), depthEffect = true)
        }, onDrawSurface = {
            drawRect(colors.surface.copy(alpha = if (liquid) .58f else .82f))
            drawRect(Brush.linearGradient(listOf(Color.White.copy(alpha = .13f), Color.Transparent, colors.primary.copy(alpha = .04f))))
        },
    ) else Modifier.background(
        Brush.linearGradient(listOf(
            colors.surface.copy(alpha = .98f),
            colors.primaryContainer.copy(alpha = .34f),
            colors.surface.copy(alpha = .92f),
        )),
        shape,
    )
    Surface(onClick = onClick, modifier = modifier.heightIn(min = 48.dp).then(surfaceModifier),
        enabled = enabled, shape = shape, color = Color.Transparent, contentColor = colors.primary,
        border = BorderStroke(1.dp, colors.outline.copy(alpha = .60f)), tonalElevation = 0.dp) {
        Row(Modifier.defaultMinSize(minHeight = 48.dp).padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
            content = content)
    }
}

/** Compatibility alias for responsive preset actions kept by the local branch. */
@Composable
internal fun LiquidSecondaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) = LiquidOutlinedButton(onClick = onClick, modifier = modifier, enabled = enabled, content = content)

/** DropdownMenu surface tinted/edged to match the active card material.
 *  Deliberately does NOT call [drawBackdrop]: a DropdownMenu's content is hosted in its own Android
 *  Popup window, and the blur/lens backdrop sampling only works for consumers in the same window as
 *  the [LocalGlassBackdrop] provider, so attempting it here would misrender or crash. */
@Composable
fun GlassDropdownMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val prefs = LocalMobile.current.settings
    val style = LocalStyle.current
    val material = prefs.optString("cardMaterial", if (style == Appearance.Glass) "liquidGlass" else "solid")
    val liquidRequested = material == "liquidGlass" || material == "transparentLiquidGlass"
    val colors = MaterialTheme.colorScheme
    val userOpacity = prefs.optDouble("cardOpacity", 1.0).toFloat().coerceIn(.45f, 1f)
    val opacity = userOpacity * when (material) {
        "transparentLiquidGlass" -> .80f
        "liquidGlass" -> .92f
        "frosted" -> .96f
        else -> 1f
    }
    val shape = MaterialTheme.shapes.medium
    val edge = if (liquidRequested) BorderStroke(1.dp, Brush.linearGradient(listOf(Color.White.copy(alpha = .52f),
        colors.outlineVariant.copy(alpha = .26f), colors.primary.copy(alpha = .12f)))) else null
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        modifier = modifier,
        shape = shape,
        containerColor = colors.surfaceContainer.copy(alpha = opacity),
        border = edge,
        shadowElevation = if (style == Appearance.Material) 3.dp else 0.dp,
        content = content,
    )
}



/** Animated busy indicator normally; reduced motion uses a truthful, non-pulsing static marker. */
@Composable
internal fun AppLinearProgressIndicator(
    modifier: Modifier = Modifier,
    label: String? = null,
) {
    val app = LocalMobile.current
    val motionDisabled = LocalMotionDisabled.current
    val staticProgress = staticBusyProgress(motionDisabled)
    val description = label ?: app.t("正在进行", "In progress")
    val semantics = Modifier.semantics(mergeDescendants = true) {
        contentDescription = description
        if (staticProgress != null) {
            stateDescription = app.t("动画已减少", "Motion reduced")
            progressBarRangeInfo = ProgressBarRangeInfo(staticProgress, 0f..1f)
        } else {
            progressBarRangeInfo = androidx.compose.ui.semantics.ProgressBarRangeInfo.Indeterminate
        }
    }
    val colors = MaterialTheme.colorScheme
    if (staticProgress != null) LinearProgressIndicator(
        progress = { staticProgress }, modifier = modifier.then(semantics),
        color = colors.primary, trackColor = colors.surfaceVariant.copy(alpha = .72f), strokeCap = StrokeCap.Round,
    ) else LinearProgressIndicator(
        modifier = modifier.then(semantics),
        color = colors.primary, trackColor = colors.surfaceVariant.copy(alpha = .72f), strokeCap = StrokeCap.Round,
    )
}

@Composable
internal fun AppCircularProgressIndicator(
    modifier: Modifier = Modifier,
    label: String? = null,
) {
    val app = LocalMobile.current
    val motionDisabled = LocalMotionDisabled.current
    val staticProgress = staticBusyProgress(motionDisabled)
    val description = label ?: app.t("正在进行", "In progress")
    val semantics = Modifier.semantics(mergeDescendants = true) {
        contentDescription = description
        if (staticProgress != null) {
            stateDescription = app.t("动画已减少", "Motion reduced")
            progressBarRangeInfo = ProgressBarRangeInfo(staticProgress, 0f..1f)
        } else {
            progressBarRangeInfo = androidx.compose.ui.semantics.ProgressBarRangeInfo.Indeterminate
        }
    }
    val colors = MaterialTheme.colorScheme
    if (staticProgress != null) CircularProgressIndicator(
        progress = { staticProgress }, modifier = modifier.then(semantics),
        color = colors.primary, trackColor = colors.surfaceVariant.copy(alpha = .72f), strokeCap = StrokeCap.Round,
    ) else CircularProgressIndicator(
        modifier = modifier.then(semantics),
        color = colors.primary, trackColor = colors.surfaceVariant.copy(alpha = .72f), strokeCap = StrokeCap.Round,
    )
}

/** Material slider with lightweight glass-tinted visuals and native interaction semantics. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AppSlider(
    value: Float,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier,
    valueRange: ClosedFloatingPointRange<Float> = 0f..1f,
    steps: Int = 0,
    enabled: Boolean = true,
    onValueChangeFinished: (() -> Unit)? = null,
    contentDescription: String? = null,
) {
    val style = LocalStyle.current
    val prefs = LocalMobile.current.settings
    val material = prefs.optString("cardMaterial", if (LocalStyle.current == Appearance.Glass) "liquidGlass" else "solid")
    val backdrop = LocalGlassBackdrop.current
    val liquid = material in setOf("liquidGlass", "transparentLiquidGlass") && backdrop != null && Build.VERSION.SDK_INT >= 33
    val frosted = material == "frosted" && backdrop != null && Build.VERSION.SDK_INT >= 31
    val source = remember { androidx.compose.foundation.interaction.MutableInteractionSource() }
    val colors = MaterialTheme.colorScheme
    val sliderColors = SliderDefaults.colors()
    val semanticModifier = if (contentDescription == null) modifier else modifier.semantics {
        this.contentDescription = contentDescription
    }
    val glassSlider = style == Appearance.Glass && (
        material == "liquidGlass" || material == "transparentLiquidGlass" || material == "frosted"
    )
    val styledThumb = liquid || glassSlider || style == Appearance.Miuix
    val styledTrack = liquid || frosted || glassSlider || style == Appearance.Miuix
    Slider(
        value = value,
        onValueChange = onValueChange,
        modifier = semanticModifier,
        enabled = enabled,
        valueRange = valueRange,
        steps = steps,
        onValueChangeFinished = onValueChangeFinished,
        interactionSource = source,
        colors = sliderColors,
        thumb = {
            if (styledThumb) {
                val thumbSize = if (style == Appearance.Miuix) 26.dp else 30.dp
                Box(Modifier.size(thumbSize).background(
                    if (style == Appearance.Miuix) colors.surface else colors.primaryContainer.copy(alpha = .90f),
                    CircleShape,
                ).border(1.dp, colors.outline.copy(alpha = if (style == Appearance.Miuix) .46f else .72f), CircleShape),
                    contentAlignment = Alignment.Center) {
                    Box(Modifier.size(if (style == Appearance.Miuix) 8.dp else 6.dp).background(colors.primary, CircleShape))
                }
            } else SliderDefaults.Thumb(interactionSource = source, colors = sliderColors)
        },
        track = { state ->
            if (styledTrack) {
                val trackShape = RoundedCornerShape(50)
                val tint = colors.surface.copy(alpha = when {
                    style == Appearance.Miuix -> .88f
                    liquid -> .78f
                    else -> .96f
                })
                val trackBrush = if (style == Appearance.Miuix) Brush.linearGradient(listOf(tint, tint))
                else Brush.linearGradient(listOf(colors.primaryContainer.copy(alpha = .30f), tint, colors.surface.copy(alpha = .94f)))
                Box(Modifier.fillMaxWidth().height(if (style == Appearance.Miuix) 24.dp else 28.dp)
                    .background(trackBrush, trackShape)
                    .border(1.dp, colors.outlineVariant.copy(alpha = if (style == Appearance.Miuix) .42f else .68f), trackShape),
                    contentAlignment = Alignment.Center) {
                    SliderDefaults.Track(sliderState = state, modifier = Modifier.fillMaxWidth(), colors = sliderColors)
                }
            } else SliderDefaults.Track(sliderState = state, colors = sliderColors)
        },
    )
}

@Composable
private fun RowScope.RowLabels(title: String, summary: String?) {
    Column(Modifier.weight(1f).padding(vertical = 8.dp, horizontal = 2.dp)) {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        if (!summary.isNullOrBlank()) Text(summary, style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun SettingRow(title: String, summary: String? = null, onClick: (() -> Unit)? = null,
               trailing: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp)
        .then(if (onClick == null) Modifier else Modifier.clickable(role = Role.Button, onClick = onClick)),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        trailing()
    }
}

@Composable
private fun StyledSwitch(checked: Boolean, modifier: Modifier = Modifier) {
    val style = LocalStyle.current
    val colors = MaterialTheme.colorScheme
    val motionDisabled = LocalMotionDisabled.current
    val width = if (style == Appearance.Glass) 50.dp else 46.dp
    val height = if (style == Appearance.Glass) 30.dp else 28.dp
    val thumbSize = if (style == Appearance.Glass) 22.dp else 22.dp
    val inset = 4.dp
    val offset by animateDpAsState(if (checked) width - thumbSize - inset else inset,
        if (motionDisabled) snap() else tween(150), label = "styled switch thumb")
    val trackColor = if (checked) colors.primary else colors.surfaceVariant
    Box(modifier.size(width = width, height = height)
        .background(
            if (style == Appearance.Glass && checked) Brush.linearGradient(
                listOf(colors.primary.copy(alpha = .94f), colors.primaryContainer, colors.primary.copy(alpha = .9f)),
            ) else Brush.linearGradient(listOf(trackColor, trackColor)),
            CircleShape,
        )
        .border(1.dp, colors.outlineVariant.copy(alpha = if (style == Appearance.Glass) .44f else .30f), CircleShape)) {
        Box(
            Modifier.padding(start = offset, top = inset).size(thumbSize)
                .background(Color.White, CircleShape)
                .border(1.dp, colors.onSurface.copy(alpha = .08f), CircleShape),
        )
    }
}

@Composable
fun ToggleRow(title: String, checked: Boolean, summary: String? = null, onChange: (Boolean) -> Unit) {
    val style = LocalStyle.current
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).toggleable(checked, role = Role.Switch, onValueChange = onChange),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        if (style == Appearance.Glass || style == Appearance.Miuix) StyledSwitch(checked)
        else Switch(checked, onCheckedChange = null)
    }
}

/** Tinted AlertDialog container matching the active card material. Dialogs host their content in
 *  their own Android window, so — like [GlassDropdownMenu] — this intentionally skips backdrop blur
 *  sampling and only tints/opacifies the surface. */
@Composable
internal fun glassDialogContainerColor(): Color {
    val prefs = LocalMobile.current.settings
    val material = prefs.optString("cardMaterial", if (LocalStyle.current == Appearance.Glass) "liquidGlass" else "solid")
    val userOpacity = prefs.optDouble("cardOpacity", 1.0).toFloat().coerceIn(.45f, 1f)
    val opacity = userOpacity * when (material) {
        "transparentLiquidGlass" -> .84f
        "liquidGlass" -> .94f
        "frosted" -> .97f
        else -> 1f
    }
    return MaterialTheme.colorScheme.surfaceContainer.copy(alpha = opacity)
}

@Composable
fun ConfirmDialog(title: String, message: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val app = LocalMobile.current
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, containerColor = glassDialogContainerColor(),
        text = { Text(message, Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = { TextButton(onClick = onConfirm) { Text(app.t("确认", "Confirm")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}

@Composable
fun TextEntryDialog(title: String, initial: String, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    val app = LocalMobile.current
    var text by rememberSaveable(initial) { mutableStateOf(initial) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, containerColor = glassDialogContainerColor(), text = {
        OutlinedTextField(
            text, { text = it }, label = { Text(title) }, singleLine = true,
            modifier = Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.small,
        )
    }, confirmButton = { TextButton(onClick = { onSave(text.trim()) }, enabled = text.isNotBlank()) {
        Text(app.t("保存", "Save"))
    } }, dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}
