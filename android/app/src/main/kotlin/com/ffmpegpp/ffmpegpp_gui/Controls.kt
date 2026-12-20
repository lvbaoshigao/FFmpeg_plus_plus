package com.ffmpegpp.ffmpegpp_gui

import android.os.Build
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
import androidx.compose.ui.graphics.Shape
import com.kyant.backdrop.backdrops.LayerBackdrop
import com.kyant.backdrop.drawBackdrop
import com.kyant.backdrop.effects.blur
import com.kyant.backdrop.effects.lens
import com.kyant.backdrop.effects.vibrancy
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

@Composable
fun PageHeader(title: String, subtitle: String? = null, onBack: (() -> Unit)? = null,
               actions: @Composable RowScope.() -> Unit = {}) {
    val large = LocalStyle.current == Appearance.Miuix && onBack == null
    val app = LocalMobile.current
    Row(Modifier.fillMaxWidth().defaultMinSize(minHeight = 64.dp)
        .padding(start = if (onBack == null) 20.dp else 4.dp, end = 8.dp, top = if (large) 16.dp else 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) IconButton(onClick = onBack) {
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

private fun Modifier.glassSurface(
    backdrop: LayerBackdrop,
    material: String,
    shape: Shape,
    tint: Color,
    opacity: Float,
    blurDp: Float,
): Modifier {
    val liquid = material in setOf("liquidGlass", "transparentLiquidGlass") && Build.VERSION.SDK_INT >= 33
    return drawBackdrop(backdrop = backdrop, shape = { shape }, effects = {
        if (liquid) vibrancy()
        if (blurDp > 0f) blur(blurDp.dp.toPx())
        if (liquid) lens(12.dp.toPx(), 18.dp.toPx(), depthEffect = true)
    }, onDrawSurface = { drawRect(tint.copy(alpha = opacity)) })
}

@Composable
fun Panel(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val prefs = LocalMobile.current.settings
    val style = LocalStyle.current
    val material = prefs.optString("cardMaterial", if (style == Appearance.Glass) "liquidGlass" else "solid")
    val backdrop = LocalGlassBackdrop.current
    val glass = style == Appearance.Glass && material != "solid"
    val sampled = glass && backdrop != null && Build.VERSION.SDK_INT >= 31
    val colors = MaterialTheme.colorScheme
    val userOpacity = prefs.optDouble("cardOpacity", 1.0).toFloat().coerceIn(.45f, 1f)
    // Unsupported glass is deliberately opaque: translucency without a sampled blur
    // lets wallpaper and foreground text compete instead of looking like glass.
    val opacity = if (glass && !sampled) 1f else userOpacity * when (material) {
        "transparentLiquidGlass" -> .72f
        "frosted" -> .93f
        else -> .86f
    }
    val shape = MaterialTheme.shapes.medium
    val edge = when {
        prefs.optBoolean("borderEnabled") -> BorderStroke(
            prefs.optDouble("borderWidth", 1.0).toFloat().coerceIn(.5f, 4f).dp,
            Color(prefs.optLong("borderColor", 0xFF9E9E9E).toInt()),
        )
        glass -> BorderStroke(1.dp, Brush.linearGradient(listOf(
            Color.White.copy(alpha = .52f),
            colors.outlineVariant.copy(alpha = .26f),
            colors.primary.copy(alpha = .12f),
        )))
        else -> null
    }
    val backdropModifier = if (sampled) Modifier.glassSurface(
        backdrop = checkNotNull(backdrop), material = material, shape = shape,
        tint = colors.surface, opacity = opacity, blurDp = if (material == "frosted") 10f else 14f,
    ) else Modifier
    Surface(
        modifier = modifier.fillMaxWidth().then(backdropModifier),
        shape = shape,
        color = if (sampled) Color.Transparent else colors.surface.copy(alpha = opacity),
        contentColor = colors.onSurface,
        border = edge,
        tonalElevation = if (style == Appearance.Material) 2.dp else 0.dp,
    ) {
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
    val app = LocalMobile.current
    val material = app.settings.optString("cardMaterial", if (LocalStyle.current == Appearance.Glass) "liquidGlass" else "solid")
    val glass = LocalStyle.current == Appearance.Glass && material != "solid"
    if (!glass) {
        FilledTonalButton(onClick = onClick, modifier = modifier.heightIn(min = 48.dp), enabled = enabled, content = content)
        return
    }
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(24.dp)
    val backdrop = LocalGlassBackdrop.current
    val sampled = backdrop != null && Build.VERSION.SDK_INT >= 31
    val backdropModifier = if (sampled) Modifier.glassSurface(
        checkNotNull(backdrop), material, shape, colors.secondaryContainer,
        opacity = if (enabled) .82f else .55f, blurDp = if (material == "frosted") 10f else 8f,
    ) else Modifier
    Surface(
        onClick = onClick,
        modifier = modifier.heightIn(min = 48.dp).then(backdropModifier),
        enabled = enabled,
        shape = shape,
        color = if (sampled) Color.Transparent else colors.secondaryContainer,
        contentColor = colors.onSecondaryContainer,
        border = BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .48f)),
        tonalElevation = 0.dp,
    ) {
        Row(Modifier.defaultMinSize(minHeight = 48.dp).padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
            content = content)
    }
}

/** Glass secondary action with a safe static fallback for popup and card contexts. */
@Composable
internal fun LiquidSecondaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    val material = LocalMobile.current.settings.optString("cardMaterial", "liquidGlass")
    val glass = LocalStyle.current == Appearance.Glass && material != "solid"
    if (!glass) {
        OutlinedButton(onClick = onClick, modifier = modifier.heightIn(min = 48.dp), enabled = enabled, content = content)
        return
    }
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(24.dp)
    val backdrop = LocalGlassBackdrop.current
    val sampled = backdrop != null && Build.VERSION.SDK_INT >= 31
    val backdropModifier = if (sampled) Modifier.glassSurface(
        checkNotNull(backdrop), material, shape, colors.surface,
        opacity = if (enabled) .76f else .52f, blurDp = if (material == "frosted") 10f else 8f,
    ) else Modifier
    Surface(
        onClick = onClick,
        modifier = modifier.heightIn(min = 48.dp).then(backdropModifier),
        enabled = enabled,
        shape = shape,
        color = if (sampled) Color.Transparent else colors.surface,
        contentColor = colors.onSurface,
        border = BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .62f)),
        tonalElevation = 0.dp,
    ) {
        Row(Modifier.defaultMinSize(minHeight = 48.dp).padding(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically,
            content = content)
    }
}

/** Popup menus stay in their own window, so use a readable glass tint instead of backdrop sampling. */
@Composable
internal fun GlassDropdownMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val glass = LocalStyle.current == Appearance.Glass &&
        LocalMobile.current.settings.optString("cardMaterial", "liquidGlass") != "solid"
    val colors = MaterialTheme.colorScheme
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        modifier = modifier,
        shape = RoundedCornerShape(20.dp),
        containerColor = if (glass) colors.surface.copy(alpha = .98f) else colors.surfaceContainer,
        tonalElevation = 0.dp,
        shadowElevation = 12.dp,
        border = if (glass) BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .58f)) else null,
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
    if (staticProgress != null) LinearProgressIndicator(progress = { staticProgress }, modifier = modifier.then(semantics))
    else LinearProgressIndicator(modifier = modifier.then(semantics))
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
    if (staticProgress != null) CircularProgressIndicator(progress = { staticProgress }, modifier = modifier.then(semantics))
    else CircularProgressIndicator(modifier = modifier.then(semantics))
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
            if (liquid) {
                Box(Modifier.size(30.dp).background(colors.primaryContainer.copy(alpha = .90f), CircleShape)
                    .border(1.dp, colors.outline.copy(alpha = .72f), CircleShape),
                    contentAlignment = Alignment.Center) {
                    Box(Modifier.size(6.dp).background(colors.primary, CircleShape))
                }
            } else SliderDefaults.Thumb(interactionSource = source, colors = sliderColors)
        },
        track = { state ->
            if (liquid || frosted) {
                val trackShape = RoundedCornerShape(50)
                val tint = colors.surface.copy(alpha = if (liquid) .86f else .96f)
                Box(Modifier.fillMaxWidth().height(28.dp)
                    .background(tint, trackShape)
                    .border(1.dp, colors.outlineVariant.copy(alpha = .68f), trackShape),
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
fun ToggleRow(title: String, checked: Boolean, summary: String? = null, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).toggleable(checked, role = Role.Switch, onValueChange = onChange),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        Switch(checked, onCheckedChange = null)
    }
}

@Composable
fun ConfirmDialog(title: String, message: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val app = LocalMobile.current
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) },
        text = { Text(message, Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = { TextButton(onClick = onConfirm) { Text(app.t("确认", "Confirm")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}

@Composable
fun TextEntryDialog(title: String, initial: String, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    val app = LocalMobile.current
    var text by rememberSaveable(initial) { mutableStateOf(initial) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = {
        OutlinedTextField(text, { text = it }, label = { Text(title) }, singleLine = true, modifier = Modifier.fillMaxWidth())
    }, confirmButton = { TextButton(onClick = { onSave(text.trim()) }, enabled = text.isNotBlank()) {
        Text(app.t("保存", "Save"))
    } }, dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}
