package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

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
    // Measure the small face directly; selection movement never changes its layout.
    Box(Modifier.width(IntrinsicSize.Max).selectableGroup()) {
        val track = Modifier.matchParentSize().padding(vertical = 2.dp)
        Box(if (glass) track.glassButtonFace(colors.surfaceVariant.copy(alpha = .42f), enabled = true)
            else track.background(colors.surfaceVariant, CircleShape)) {
            Box(Modifier.fillMaxWidth(1f / labels.size).fillMaxHeight().graphicsLayer {
                translationX = size.width * position * direction
            }.padding(1.5.dp).then(if (glass) Modifier else Modifier.shadow(1.dp, CircleShape))
                .background(selection, CircleShape))
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            labels.forEachIndexed { index, label ->
                val selected = selectedIndex == index
                Box(Modifier.weight(1f).heightIn(min = 32.dp)
                    .rowSelectable(selected, Role.Tab, CircleShape) { onSelect(index) }
                    .padding(horizontal = 10.dp, vertical = 6.dp), contentAlignment = Alignment.Center) {
                    Text(label, textAlign = TextAlign.Center,
                        color = if (selected) colors.primary else colors.onSurfaceVariant,
                        maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                        style = MaterialTheme.typography.labelLarge.copy(fontSize = 14.sp, lineHeight = 20.sp))
                }
            }
        }
    }
}
