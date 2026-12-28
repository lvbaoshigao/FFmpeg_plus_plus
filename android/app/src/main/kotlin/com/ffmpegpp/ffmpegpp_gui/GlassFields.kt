package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp

// Keep the native field in charge of focus, IME, error and floating-label
// transitions. Drawing a layer on its outer Modifier would cover the hint too.
@Composable
internal fun AppTextField(
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    readOnly: Boolean = false,
    label: (@Composable () -> Unit)? = null,
    placeholder: (@Composable () -> Unit)? = null,
    leadingIcon: (@Composable () -> Unit)? = null,
    trailingIcon: (@Composable () -> Unit)? = null,
    supportingText: (@Composable () -> Unit)? = null,
    isError: Boolean = false,
    visualTransformation: VisualTransformation = VisualTransformation.None,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    singleLine: Boolean = false,
    maxLines: Int = if (singleLine) 1 else Int.MAX_VALUE,
    minLines: Int = 1,
    shape: Shape = MaterialTheme.shapes.medium,
) {
    val colors = MaterialTheme.colorScheme
    if (LocalStyle.current == Appearance.Material) {
        // Keep labels inside the filled field, with an indicator for focus and errors.
        TextField(
            value, onValueChange, modifier, enabled, readOnly, label = label, placeholder = placeholder,
            leadingIcon = leadingIcon, trailingIcon = trailingIcon, supportingText = supportingText,
            isError = isError, visualTransformation = visualTransformation, keyboardOptions = keyboardOptions,
            keyboardActions = keyboardActions, singleLine = singleLine, maxLines = maxLines, minLines = minLines,
            shape = shape, colors = TextFieldDefaults.colors(
                focusedContainerColor = colors.surfaceContainerHighest,
                unfocusedContainerColor = colors.surfaceContainerHighest,
                unfocusedIndicatorColor = Color.Transparent, disabledIndicatorColor = Color.Transparent,
            ),
        )
        return
    }
    OutlinedTextField(
        value, onValueChange, modifier, enabled, readOnly, label = label, placeholder = placeholder,
        leadingIcon = leadingIcon, trailingIcon = trailingIcon, supportingText = supportingText,
        isError = isError, visualTransformation = visualTransformation, keyboardOptions = keyboardOptions,
        keyboardActions = keyboardActions, singleLine = singleLine, maxLines = maxLines, minLines = minLines,
        shape = MaterialTheme.shapes.medium,
        colors = OutlinedTextFieldDefaults.colors(
            focusedContainerColor = colors.surface.copy(alpha = .90f),
            unfocusedContainerColor = lerp(colors.surface, colors.primary, .045f).copy(alpha = .66f),
            unfocusedBorderColor = colors.onSurfaceVariant.copy(alpha = .34f),
            focusedBorderColor = colors.primary.copy(alpha = .80f),
            focusedLeadingIconColor = colors.primary,
            errorContainerColor = colors.errorContainer.copy(alpha = .38f),
            disabledContainerColor = colors.surfaceVariant.copy(alpha = .42f),
        ),
    )
}

@Composable
internal fun AppFilterChip(
    selected: Boolean,
    onClick: () -> Unit,
    label: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    leadingIcon: (@Composable () -> Unit)? = null,
) {
    val face = modifier.wrapContentHeight().heightIn(min = 34.dp)
    val colors = MaterialTheme.colorScheme
    val source = remember { MutableInteractionSource() }
    if (LocalStyle.current == Appearance.Material) {
        val tint by animateColorAsState(if (selected) colors.secondaryContainer else colors.surfaceContainerHighest,
            if (LocalMotionDisabled.current) snap() else spring(stiffness = 600f), label = "Material filter selection")
        FilterChip(selected, onClick, label, face.monetPress(source), leadingIcon = leadingIcon, border = null,
            shape = MaterialTheme.shapes.medium, interactionSource = source,
            colors = FilterChipDefaults.filterChipColors(containerColor = tint, selectedContainerColor = tint))
        return
    }
    val tint by animateColorAsState(if (selected) colors.primaryContainer.copy(alpha = .79f)
        else colors.surface.copy(alpha = .46f), if (LocalMotionDisabled.current) snap() else spring(stiffness = 540f),
        label = "filter selection")
    val rim = if (selected) Brush.linearGradient(listOf(colors.primary.copy(alpha = .46f),
        colors.primary.copy(alpha = .20f))) else glassRim(colors.surface, colors.primary)
    FilterChip(selected, onClick, label, face.glassPress(source, squeeze = true), leadingIcon = leadingIcon,
        shape = CircleShape, border = BorderStroke(.75.dp, rim), interactionSource = source,
        colors = FilterChipDefaults.filterChipColors(
            containerColor = tint, labelColor = colors.onSurfaceVariant,
            selectedContainerColor = tint,
            selectedLabelColor = colors.onPrimaryContainer,
        ))
}

@Composable
internal fun AppRadioButton(isSelected: Boolean, onClick: (() -> Unit)?, enabled: Boolean = true) {
    if (LocalStyle.current != Appearance.Glass) {
        RadioButton(isSelected, onClick, enabled = enabled)
        return
    }
    val colors = MaterialTheme.colorScheme
    val amount by animateFloatAsState(if (isSelected) 1f else 0f,
        if (LocalMotionDisabled.current) snap() else spring(dampingRatio = .68f, stiffness = 620f),
        label = "radio selection")
    val rim = lerp(colors.onSurfaceVariant.copy(alpha = .54f), colors.primary, amount.coerceIn(0f, 1f))
    // A selectable parent owns the hit area when onClick is null.
    val target = if (onClick == null) Modifier.semantics { selected = isSelected }
        else Modifier.size(48.dp).clip(CircleShape)
            .selectable(isSelected, enabled = enabled, role = Role.RadioButton, onClick = onClick)
    Box(target.graphicsLayer { alpha = if (enabled) 1f else .45f }, contentAlignment = Alignment.Center) {
        Box(Modifier.size(24.dp).background(colors.surface.copy(alpha = .64f), CircleShape)
            .border(1.5.dp, rim, CircleShape), contentAlignment = Alignment.Center) {
            Box(Modifier.size(14.dp).graphicsLayer { scaleX = amount.coerceAtLeast(0f); scaleY = scaleX }
                .background(Brush.verticalGradient(listOf(lerp(colors.primary, colors.onPrimary, .24f),
                    colors.primary)), CircleShape))
        }
    }
}
