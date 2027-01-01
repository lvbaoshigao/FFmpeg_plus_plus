package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.sp
import com.kyant.backdrop.backdrops.layerBackdrop

@Composable
fun PageHeader(title: String, subtitle: String? = null, onBack: (() -> Unit)? = null,
               showFullSubtitle: Boolean = false,
               actions: (@Composable RowScope.() -> Unit)? = null) {
    val glass = LocalStyle.current == Appearance.Glass
    val app = LocalMobile.current
    Row(Modifier.fillMaxWidth().defaultMinSize(minHeight = 48.dp)
        .padding(start = if (glass) 5.dp else if (onBack == null) 10.dp else 2.dp, end = if (glass) 5.dp else 4.dp,
            top = 2.dp, bottom = 2.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) LiquidIconButton(
            onClick = onBack, tonal = LocalStyle.current == Appearance.Glass,
            modifier = if (LocalStyle.current == Appearance.Glass) Modifier.size(HeaderActionSize) else
                Modifier.size(HeaderActionSize).background(MaterialTheme.colorScheme.surfaceContainer.copy(alpha = .78f), CircleShape),
        ) {
            Icon(Icons.AutoMirrored.Rounded.ArrowBack, app.t("返回", "Back"), Modifier.size(20.dp))
        }
        BoxWithConstraints(Modifier.weight(1f).padding(start = if (onBack != null) 3.dp else 0.dp, end = 2.dp)) {
            val titleStyle = MaterialTheme.typography.titleLarge.copy(fontSize = 16.sp, lineHeight = 20.sp)
            val subtitleStyle = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp, lineHeight = 16.sp)
            val fitted = if (glass) titlePillTypography(title, subtitle, titleStyle, subtitleStyle, maxWidth,
                showFullSubtitle = showFullSubtitle) else null
            @Composable fun Labels(modifier: Modifier) {
                Column(modifier, verticalArrangement = Arrangement.Center) {
                    val textModifier = if (glass) Modifier.fillMaxWidth() else Modifier
                    Text(title, textModifier.heightIn(min = fitted?.titleHeight ?: 0.dp).semantics { heading() },
                        maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                        textAlign = if (glass) TextAlign.Center else TextAlign.Start, style = fitted?.title ?: titleStyle)
                    if (!subtitle.isNullOrBlank()) Text(subtitle,
                        textModifier.heightIn(min = fitted?.subtitleHeight ?: 0.dp),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = if (glass) TextAlign.Center else TextAlign.Start,
                        style = fitted?.subtitle ?: subtitleStyle,
                        maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis)
                }
            }
            if (glass) HeaderCapsule(Modifier.testTag("page-title-pill")) {
                Labels(Modifier.width(checkNotNull(fitted).width).height(HeaderActionSize)
                    .padding(horizontal = HeaderPillHorizontalInset, vertical = HeaderPillVerticalInset))
            } else Labels(Modifier)
        }
        if (actions != null) HeaderCapsule(actions = actions)
    }
}

@Composable
fun Panel(
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(16.dp),
    filled: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    val prefs = LocalMobile.current.settings
    val style = LocalStyle.current
    val material = cardMaterial()
    val source = currentGlassSource()
    val effect = source?.let { glassEffect(material, it.capabilities) } ?: GlassEffect.Opaque
    val colors = MaterialTheme.colorScheme
    val shape = panelShape()
    val edge = when {
        prefs.optBoolean("borderEnabled") -> BorderStroke(prefs.glassValue("borderWidth", 1f, 4f).coerceAtLeast(.5f).dp,
            Color(prefs.optLong("borderColor", 0xFF9E9E9E).toInt()))
        !filled && style == Appearance.Glass && material != "solid" -> BorderStroke(1.dp, glassRim(colors.surface, colors.primary))
        else -> null
    }
    val opacity = prefs.glassValue("cardOpacity", 1f, 1f).coerceAtLeast(.45f)
    val clarity = prefs.glassValue("glassClarity", .45f, 1f)
    val alpha = when (material) {
        "frosted" -> .86f
        "transparentLiquidGlass" -> .40f - clarity * .18f
        "liquidGlass" -> .56f - clarity * .25f
        else -> 1f
    } * opacity
    // The background can now be pure white or neutral gray. Keep a slight
    // contrast on the card itself without tinting the whole page.
    val base = when {
        style == Appearance.Glass && material != "solid" ->
            lerp(colors.surface, colors.onSurface, if (LocalDarkAppearance.current) .19f else .105f)
        filled && style == Appearance.Material -> colors.surfaceContainerHigh
        else -> colors.surface
    }
    val tint = base.copy(alpha = alpha)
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
        CompositionLocalProvider(LocalGlassBackdrop provides null, LocalInsidePanel provides true) {
            Column(Modifier.padding(contentPadding), verticalArrangement = Arrangement.spacedBy(8.dp), content = content)
        }
    }
}

/** Compact visible face; clickable semantics can expand its touch target. */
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
    val target = modifier.sizeIn(minWidth = 40.dp, minHeight = 36.dp)
    val inset = PaddingValues(horizontal = 12.dp, vertical = 6.dp)
    if (style == Appearance.Material) {
        val source = remember { MutableInteractionSource() }
        val face = target.monetPress(source, enabled)
        CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
            val compact: @Composable RowScope.() -> Unit = {
                ProvideTextStyle(MaterialTheme.typography.labelLarge.copy(fontSize = 14.sp, lineHeight = 20.sp)) { content() }
            }
            if (outlined) OutlinedButton(onClick, face, enabled, interactionSource = source, contentPadding = inset, content = compact)
            else FilledTonalButton(onClick, face, enabled, interactionSource = source, contentPadding = inset, content = compact)
        }
        return
    }
    GlassTextButton(onClick, modifier, enabled, if (outlined) ActionTone.Outlined else ActionTone.Tonal, content)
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
    val glass = LocalStyle.current == Appearance.Glass
    CompositionLocalProvider(LocalGlassBackdrop provides null, LocalHeaderAction provides false) {
        if (glass) {
            val shape = MaterialTheme.shapes.medium
            DropdownMenu(expanded, onDismissRequest, modifier.glassWindow(shape, animateIn = false),
                shape = shape, containerColor = Color.Transparent, shadowElevation = 0.dp, content = content)
        } else DropdownMenu(expanded, onDismissRequest, modifier, shape = RoundedCornerShape(16.dp),
            containerColor = MaterialTheme.colorScheme.surfaceContainerHigh, content = content)
    }
}

@Composable
internal fun MenuArrow(expanded: Boolean) {
    val angle by animateFloatAsState(if (expanded) 180f else 0f,
        if (LocalMotionDisabled.current) snap() else tween(180), label = "Menu arrow")
    Icon(Icons.Rounded.ExpandMore, null, Modifier.size(18.dp).graphicsLayer { rotationZ = angle })
}

/** Only choices expose selection; command menus share the compact clickable row. */
@Composable
internal fun AppMenuItem(
    text: @Composable () -> Unit, onClick: () -> Unit, modifier: Modifier = Modifier,
    leadingIcon: (@Composable () -> Unit)? = null, trailingIcon: (@Composable () -> Unit)? = null,
    enabled: Boolean = true, selected: Boolean? = null,
) {
    val state = if (selected == null) modifier else modifier.semantics { this.selected = selected }
    val glass = LocalStyle.current == Appearance.Glass
    val colors = MaterialTheme.colorScheme
    // Inset the state layer so the check and the selection follow the menu corners.
    val shape = if (glass) MaterialTheme.shapes.small else RoundedCornerShape(12.dp)
    val row = state.padding(horizontal = if (glass) 6.dp else 4.dp).clip(shape)
    val selection = if (glass) colors.primary.copy(alpha = .13f) else colors.secondaryContainer
    val ink = when {
        !enabled -> colors.onSurface.copy(alpha = .38f)
        selected == true && !glass -> colors.onSecondaryContainer
        else -> colors.onSurface
    }
    Row(row.widthIn(min = 112.dp, max = 280.dp).heightIn(min = 40.dp)
        .then(if (selected == true) Modifier.background(selection) else Modifier)
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
        .padding(horizontal = 10.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        CompositionLocalProvider(LocalContentColor provides ink,
            LocalTextStyle provides MaterialTheme.typography.bodyMedium.copy(fontSize = 14.sp, lineHeight = 20.sp)) {
            if (leadingIcon != null) Box(Modifier.size(18.dp), contentAlignment = Alignment.Center) { leadingIcon() }
            Box(Modifier.weight(1f)) { text() }
            if (trailingIcon != null) Box(Modifier.size(18.dp), contentAlignment = Alignment.Center) { trailingIcon() }
        }
    }
}

/** Animated busy indicator normally; reduced motion uses a truthful, non-pulsing static marker. */
@Composable
internal fun AppLinearProgressIndicator(
    modifier: Modifier = Modifier,
    label: String? = null,
    progress: (() -> Float)? = null,
) {
    val colors = MaterialTheme.colorScheme
    if (progress != null) {
        LinearProgressIndicator(progress = progress, modifier = modifier,
            color = colors.primary, trackColor = colors.primary.copy(alpha = .13f), strokeCap = StrokeCap.Round,
            drawStopIndicator = {})
        return
    }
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
                    val stretch: () -> Float = if (held && !LocalMotionDisabled.current) {
                        val position = state.coercedValueAsFraction
                        val trail = animateFloatAsState(position, spring(.88f, 340f, .001f), label = "slider travel")
                        val deformation: () -> Float = { (kotlin.math.abs(position - trail.value) * 5f).coerceAtMost(1f) }
                        deformation
                    } else { { 0f } }
                    LiquidThumb(track, held, enabled, Modifier.size(38.dp, 24.dp), stretch)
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
                Appearance.Material -> SliderDefaults.Track(sliderState = state, colors = sliderColors)
            }
        },
    )
}

@Composable
private fun RowScope.RowLabels(title: String, summary: String?) {
    Column(Modifier.weight(1f).padding(vertical = 4.dp, horizontal = 2.dp)) {
        Text(title, style = MaterialTheme.typography.bodyLarge.copy(fontSize = 14.sp, lineHeight = 18.sp),
            maxLines = 1, overflow = TextOverflow.Ellipsis)
        if (!summary.isNullOrBlank()) Text(summary, style = MaterialTheme.typography.bodySmall.copy(fontSize = 11.sp, lineHeight = 14.sp),
            maxLines = 2, overflow = TextOverflow.Ellipsis,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun SettingRow(title: String, summary: String? = null, onClick: (() -> Unit)? = null,
               trailing: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().heightIn(min = 36.dp)
        .then(if (onClick == null) Modifier else Modifier.settingAction(onClick)),
        horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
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
    val edge = colors.onSurfaceVariant.copy(alpha = if (enabled) .63f else .26f)
    val base = colors.surfaceVariant.copy(alpha = if (enabled) .24f else .48f)
    Box(Modifier.size(24.dp).drawWithCache {
        val outline = CircleShape.createOutline(size, layoutDirection, this)
        val stroke = Stroke(1.5.dp.toPx())
        onDrawBehind {
            val fraction = amount.coerceIn(0f, 1f)
            val fill = Brush.verticalGradient(listOf(
                lerp(base, lerp(colors.primary, colors.onPrimary, .12f), fraction),
                lerp(base, colors.primary, fraction),
            ))
            drawOutline(outline, fill)
            drawCircle(lerp(edge, colors.primary, fraction), radius = (size.minDimension - stroke.width) / 2f, style = stroke)
        }
    }, contentAlignment = Alignment.Center) {
        Icon(Icons.Rounded.Check, null, Modifier.size(18.dp).graphicsLayer {
            scaleX = amount.coerceAtLeast(0f)
            scaleY = scaleX
            alpha = amount.coerceIn(0f, 1f)
        }, tint = colors.onPrimary)
    }
}

@Composable
fun ToggleRow(title: String, checked: Boolean, summary: String? = null, onChange: (Boolean) -> Unit) {
    val source = remember { MutableInteractionSource() }
    Row(Modifier.fillMaxWidth().heightIn(min = 36.dp)
        .rowToggleable(checked, true, Role.Switch, source, onChange = onChange).padding(horizontal = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        RowLabels(title, summary)
        when (LocalStyle.current) {
            Appearance.Glass -> LiquidSwitch(checked, onChange, source)
            Appearance.Material -> CompositionLocalProvider(LocalMinimumInteractiveComponentSize provides Dp.Unspecified) {
                Switch(checked, onCheckedChange = null, interactionSource = source)
            }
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
