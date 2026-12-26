package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp

@Composable
internal fun AppSegments(labels: List<String>, selectedIndex: Int, onSelect: (Int) -> Unit) {
    require(selectedIndex in labels.indices)
    val colors = MaterialTheme.colorScheme
    val glass = LocalStyle.current == Appearance.Glass
    val selection = if (colors.surface.luminance() < .5f) colors.surfaceContainerHighest else colors.surface
    val direction = if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1f else 1f
    val position by animateFloatAsState(selectedIndex.toFloat(),
        if (LocalMotionDisabled.current) snap() else spring(dampingRatio = .78f, stiffness = 510f),
        label = "segment selection")
    // The labels stay put while the selection slides underneath. Keep a full 48dp hit area.
    Box(Modifier.fillMaxWidth().selectableGroup()) {
        val track = Modifier.matchParentSize().padding(vertical = 4.dp)
        Box(if (glass) track.glassButtonFace(colors.surfaceVariant.copy(alpha = .42f), enabled = true)
            else track.background(colors.surfaceVariant, CircleShape)) {
            Box(Modifier.fillMaxWidth(1f / labels.size).fillMaxHeight().graphicsLayer {
                translationX = size.width * position * direction
            }.padding(3.dp).shadow(2.dp, CircleShape).background(selection, CircleShape))
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            labels.forEachIndexed { index, label ->
                val selected = selectedIndex == index
                Box(Modifier.weight(1f).heightIn(min = 48.dp).clip(CircleShape)
                    .selectable(selected, role = Role.Tab, onClick = { onSelect(index) })
                    .padding(horizontal = 6.dp, vertical = 9.dp), contentAlignment = Alignment.Center) {
                    Text(label, textAlign = TextAlign.Center,
                        color = if (selected) colors.primary else colors.onSurfaceVariant,
                        style = if (selected) MaterialTheme.typography.titleSmall else MaterialTheme.typography.labelLarge)
                }
            }
        }
    }
}
