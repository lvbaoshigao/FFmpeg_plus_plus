package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.kyant.backdrop.backdrops.layerBackdrop

@Composable
fun PageHeader(title: String, subtitle: String? = null, onBack: (() -> Unit)? = null,
               actions: @Composable RowScope.() -> Unit = {}) {
    val large = LocalStyle.current == Appearance.Miuix && onBack == null
    val app = LocalMobile.current
    Row(Modifier.fillMaxWidth().defaultMinSize(minHeight = 64.dp)
        .padding(start = if (onBack == null) 20.dp else 4.dp, end = 8.dp, top = if (large) 16.dp else 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) LiquidIconButton(
            onClick = onBack, tonal = LocalStyle.current == Appearance.Glass,
            modifier = if (LocalStyle.current == Appearance.Glass) Modifier.size(48.dp) else
                Modifier.size(48.dp).background(MaterialTheme.colorScheme.surfaceContainer.copy(alpha = .78f), CircleShape),
        ) {
            Icon(Icons.AutoMirrored.Rounded.ArrowBack, app.t("返回", "Back"))
        }
        Column(Modifier.weight(1f).padding(start = if (onBack != null) 8.dp else 0.dp, end = 4.dp)) {
            Text(title, Modifier.semantics { heading() }, maxLines = 2, overflow = TextOverflow.Ellipsis,
                style = if (large) MaterialTheme.typography.headlineMedium else MaterialTheme.typography.titleLarge)
            if (!subtitle.isNullOrBlank()) Text(subtitle, color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        CompositionLocalProvider(LocalHeaderAction provides true) { actions() }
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
    val material = cardMaterial()
    val source = currentGlassSource()
    val effect = source?.let { glassEffect(material, it.capabilities) } ?: GlassEffect.Opaque
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.medium
    val edge = when {
        prefs.optBoolean("borderEnabled") -> BorderStroke(prefs.glassValue("borderWidth", 1f, 4f).coerceAtLeast(.5f).dp,
            Color(prefs.optLong("borderColor", 0xFF9E9E9E).toInt()))
        style == Appearance.Glass && material != "solid" -> BorderStroke(1.dp, glassRim(colors.surface, colors.primary))
        else -> null
    }
    val opacity = prefs.glassValue("cardOpacity", 1f, 1f).coerceAtLeast(.45f)
    val clarity = prefs.glassValue("glassClarity", .45f, 1f)
    val alpha = when (material) {
        "frosted" -> .86f
        "transparentLiquidGlass" -> .57f - clarity * .21f
        "liquidGlass" -> .72f - clarity * .22f
        else -> 1f
    } * opacity
    val tint = colors.surface.copy(alpha = alpha)
    // Refract only floating controls. Cards sample the background once, with no
    // nested lens, even when the user has not selected a photo wallpaper.
    val layer = when {
        effect != GlassEffect.Opaque -> Modifier.sampleGlass(checkNotNull(source), effect, shape, tint,
            radius = if (effect == GlassEffect.Frosted) 16.dp else 9.dp)
        style == Appearance.Glass && material != "solid" -> {
            val light = LocalGlassLighting.current
            val shine = controlThemeTokens(style).highlightAlpha * light.highlight
            Modifier.background(tint, shape).background(Brush.linearGradient(listOf(
                lerp(colors.surface, Color.White, .42f).copy(alpha = shine * (1f - light.position)),
                Color.Transparent, colors.primary.copy(alpha = .04f + .15f * shine * light.position),
            )), shape)
        }
        else -> Modifier
    }
    val fill = if (material == "solid") tint else Color.Transparent
    Surface(modifier.fillMaxWidth().then(layer), shape = shape, color = fill, contentColor = colors.onSurface,
        border = edge, tonalElevation = if (style == Appearance.Material) 2.dp else 0.dp) {
        // A child control must not paint the wallpaper back over its parent panel.
        CompositionLocalProvider(LocalGlassBackdrop provides null) {
            Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
        }
    }
}

/** Secondary action with a 48dp minimum target. */
@Composable
internal fun LiquidActionButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    SecondaryAction(onClick, modifier, enabled, outlined = false, content)
}

@Composable
internal fun LiquidOutlinedButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) {
    SecondaryAction(onClick, modifier, enabled, outlined = true, content)
}

@Composable
private fun SecondaryAction(
    onClick: () -> Unit,
    modifier: Modifier,
    enabled: Boolean,
    outlined: Boolean,
    content: @Composable RowScope.() -> Unit,
) {
    val style = LocalStyle.current
    val colors = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(controlThemeTokens(style).controlCornerDp.dp)
    val target = modifier.heightIn(min = 48.dp)
    if (style == Appearance.Miuix) {
        if (outlined) OutlinedButton(onClick, target, enabled, shape = shape,
            colors = ButtonDefaults.outlinedButtonColors(contentColor = colors.primary,
                disabledContentColor = colors.onSurface.copy(alpha = .48f)),
            border = BorderStroke(1.dp, colors.outlineVariant.copy(alpha = .68f)), content = content)
        else FilledTonalButton(onClick, target, enabled, shape = shape,
            colors = ButtonDefaults.filledTonalButtonColors(containerColor = colors.surfaceContainer,
                contentColor = colors.primary, disabledContainerColor = colors.surfaceContainer.copy(alpha = .60f),
                disabledContentColor = colors.onSurface.copy(alpha = .48f)), content = content)
        return
    }
    if (style == Appearance.Material) {
        if (outlined) OutlinedButton(onClick, target, enabled, content = content)
        else FilledTonalButton(onClick, target, enabled, content = content)
        return
    }
    val source = remember { MutableInteractionSource() }
    val fill = if (outlined) colors.surface.copy(alpha = .56f) else colors.primaryContainer.copy(alpha = .87f)
    val ink = when {
        !enabled -> colors.onSurface.copy(alpha = .48f)
        outlined -> colors.primary
        else -> colors.onPrimaryContainer
    }
    Surface(onClick = onClick, modifier = target.glassPress(source, enabled).glassButtonFace(fill, enabled),
        enabled = enabled, interactionSource = source, shape = CircleShape, color = Color.Transparent, contentColor = ink,
        border = if (outlined) BorderStroke(1.dp, colors.primary.copy(alpha = if (enabled) .24f else .10f)) else null) {
        Row(Modifier.defaultMinSize(minHeight = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically, content = content)
    }
}

@Composable
internal fun LiquidSecondaryButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit,
) = LiquidOutlinedButton(onClick = onClick, modifier = modifier, enabled = enabled, content = content)

@Composable
fun GlassDropdownMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = MaterialTheme.shapes.medium
    val glass = LocalStyle.current == Appearance.Glass
    CompositionLocalProvider(LocalGlassBackdrop provides null) {
        DropdownMenu(
            expanded = expanded,
            onDismissRequest = onDismissRequest,
            modifier = if (glass) modifier.glassWindow(shape, animateIn = false) else modifier,
            shape = shape,
            containerColor = if (glass) Color.Transparent else MaterialTheme.colorScheme.surfaceContainer,
            shadowElevation = if (glass) 8.dp else 4.dp,
            content = content,
        )
    }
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

/** Preserve slider keyboard, accessibility, RTL and step behavior while styling the track and thumb. */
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
    val source = remember { MutableInteractionSource() }
    val colors = MaterialTheme.colorScheme
    val sliderColors = SliderDefaults.colors()
    val semanticModifier = if (contentDescription == null) modifier else modifier.semantics {
        this.contentDescription = contentDescription
    }
    val glass = style == Appearance.Glass
    val pressed by source.collectIsPressedAsState()
    val dragging by source.collectIsDraggedAsState()
    val held = glass && enabled && (pressed || dragging)
    val track = rememberTrackSource(held)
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
        thumb = { state ->
            when (style) {
                Appearance.Glass -> {
                    // Keep the native thumb directly under the finger. Only its
                    // shape lags behind, relaxing when the user stops moving.
                    val stretch = if (held && !LocalMotionDisabled.current) {
                        val position = state.coercedValueAsFraction
                        val trail by animateFloatAsState(position, spring(.88f, 340f, .001f), label = "slider travel")
                        (kotlin.math.abs(position - trail) * 5f).coerceAtMost(1f)
                    } else 0f
                    LiquidThumb(track, held, enabled, Modifier.size(38.dp, 24.dp), stretch)
                }
                Appearance.Miuix -> Box(Modifier.size(26.dp).background(colors.surface, CircleShape)
                    .border(1.dp, colors.outline.copy(alpha = .46f), CircleShape), contentAlignment = Alignment.Center) {
                    Box(Modifier.size(8.dp).background(colors.primary, CircleShape))
                }
                Appearance.Material -> SliderDefaults.Thumb(interactionSource = source, colors = sliderColors)
            }
        },
        track = { state ->
            when (style) {
                Appearance.Glass -> {
                    val active = if (enabled) colors.primary else colors.onSurface.copy(alpha = .32f)
                    Box(Modifier.fillMaxWidth().height(6.dp)
                        .then(if (track != null) Modifier.layerBackdrop(track.layer) else Modifier)
                        .background(colors.onSurface.copy(alpha = .16f), CircleShape)) {
                        Spacer(Modifier.fillMaxWidth(state.coercedValueAsFraction).fillMaxHeight()
                            .background(active, CircleShape))
                    }
                }
                Appearance.Miuix -> Box(Modifier.fillMaxWidth().height(24.dp)
                    .background(colors.surface.copy(alpha = .88f), CircleShape)
                    .border(1.dp, colors.outlineVariant.copy(alpha = .42f), CircleShape),
                    contentAlignment = Alignment.Center) {
                    SliderDefaults.Track(sliderState = state, modifier = Modifier.fillMaxWidth(), colors = sliderColors)
                }
                Appearance.Material -> SliderDefaults.Track(sliderState = state, colors = sliderColors)
            }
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
        .then(if (onClick == null) Modifier else Modifier.settingAction(onClick)),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        trailing()
    }
}

// The surrounding row owns the touch target and accessibility state.
@Composable
internal fun SelectionMark(checked: Boolean, enabled: Boolean = true) {
    val colors = MaterialTheme.colorScheme
    val amount by animateFloatAsState(if (checked) 1f else 0f,
        when {
            LocalMotionDisabled.current -> snap()
            LocalStyle.current == Appearance.Glass -> spring(.62f, 550f, .001f)
            else -> tween(150)
        }, label = "selection mark")
    val fraction = amount.coerceIn(0f, 1f)
    val outline = colors.onSurfaceVariant.copy(alpha = if (enabled) .63f else .26f)
    val base = colors.surfaceVariant.copy(alpha = if (enabled) .24f else .48f)
    val fill = Brush.verticalGradient(listOf(
        lerp(base, lerp(colors.primary, colors.onPrimary, .12f), fraction),
        lerp(base, colors.primary, fraction),
    ))
    Box(Modifier.size(24.dp).background(fill, CircleShape)
        .border(1.5.dp, lerp(outline, colors.primary, fraction), CircleShape), contentAlignment = Alignment.Center) {
        if (amount > 0f) Icon(Icons.Rounded.Check, null, Modifier.size(18.dp).scale(amount), tint = colors.onPrimary)
    }
}

@Composable
private fun MiuixSwitch(checked: Boolean) {
    val colors = MaterialTheme.colorScheme
    val offset by animateDpAsState(if (checked) 21.dp else 3.dp,
        if (LocalMotionDisabled.current) snap() else tween(150), label = "styled switch thumb")
    Box(Modifier.size(46.dp, 28.dp)
        .background(if (checked) colors.primary else colors.surfaceVariant, CircleShape)
        .border(1.dp, colors.outlineVariant.copy(alpha = .30f), CircleShape)) {
        Box(Modifier.padding(start = offset, top = 3.dp).size(22.dp).background(Color.White, CircleShape)
            .border(1.dp, colors.onSurface.copy(alpha = .08f), CircleShape))
    }
}

@Composable
fun ToggleRow(title: String, checked: Boolean, summary: String? = null, onChange: (Boolean) -> Unit) {
    val source = remember { MutableInteractionSource() }
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp)
        .toggleable(checked, source, LocalIndication.current, role = Role.Switch, onValueChange = onChange),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        when (LocalStyle.current) {
            Appearance.Glass -> LiquidSwitch(checked, onChange, source)
            Appearance.Miuix -> MiuixSwitch(checked)
            Appearance.Material -> Switch(checked, onCheckedChange = null)
        }
    }
}

@Composable
fun ConfirmDialog(title: String, message: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    val app = LocalMobile.current
    AppAlertDialog(onDismissRequest = onDismiss, title = { Text(title) },
        text = { Text(message, Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = { TextButton(onClick = onConfirm) { Text(app.t("确认", "Confirm")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}

@Composable
fun TextEntryDialog(title: String, initial: String, onDismiss: () -> Unit, onSave: (String) -> Unit) {
    val app = LocalMobile.current
    var text by rememberSaveable(initial) { mutableStateOf(initial) }
    AppAlertDialog(onDismissRequest = onDismiss, title = { Text(title) }, text = {
        AppTextField(
            text, { text = it }, label = { Text(title) }, singleLine = true,
            modifier = Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.small,
        )
    }, confirmButton = { TextButton(onClick = { onSave(text.trim()) }, enabled = text.isNotBlank()) {
        Text(app.t("保存", "Save"))
    } }, dismissButton = { TextButton(onClick = onDismiss) { Text(app.t("取消", "Cancel")) } })
}
