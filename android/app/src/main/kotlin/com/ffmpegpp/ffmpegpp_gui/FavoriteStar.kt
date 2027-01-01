package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp

/** Shared favorite mark from Tabler Icons v3.36.0 (MIT); see the drawable source comments. */
@Composable
internal fun FavoriteStar(
    selected: Boolean,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    tint: Color = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
) {
    Icon(
        painter = painterResource(if (selected) R.drawable.ic_favorite_star_filled else R.drawable.ic_favorite_star_outline),
        contentDescription = contentDescription,
        modifier = modifier.size(22.dp),
        tint = tint,
    )
}
