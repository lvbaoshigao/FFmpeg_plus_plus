package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp

/** Tabler Icons v3.36.0 (MIT); SVG source links are retained in each drawable. */
internal enum class NativePillIcon(internal val drawableRes: Int) {
    ArrowLeft(R.drawable.ic_pill_arrow_left),
    Save(R.drawable.ic_pill_device_floppy),
    Plus(R.drawable.ic_pill_plus),
    Minus(R.drawable.ic_pill_minus),
    ZoomIn(R.drawable.ic_pill_zoom_in),
    FitScreen(R.drawable.ic_pill_maximize),
    MoreVertical(R.drawable.ic_pill_dots_vertical),
    Undo(R.drawable.ic_pill_arrow_back_up),
    Redo(R.drawable.ic_pill_arrow_forward_up),
    Rotate(R.drawable.ic_pill_device_mobile_rotated),
    Checklist(R.drawable.ic_pill_checklist),
    Sitemap(R.drawable.ic_pill_sitemap),
    Wand(R.drawable.ic_pill_wand),
    Adjustments(R.drawable.ic_pill_adjustments_horizontal),
    Search(R.drawable.ic_pill_search),
    Close(R.drawable.ic_pill_x),
    LayoutList(R.drawable.ic_pill_layout_list),
    LayoutGrid(R.drawable.ic_pill_layout_grid),
    GridDots(R.drawable.ic_pill_grid_dots),
    SortDescending(R.drawable.ic_pill_sort_descending),
    SelectAll(R.drawable.ic_pill_select_all),
    Copy(R.drawable.ic_pill_copy),
    Paste(R.drawable.ic_pill_clipboard),
    Trash(R.drawable.ic_pill_trash),
    Check(R.drawable.ic_pill_checks),
    Robot(R.drawable.ic_pill_robot),
    AlignLeft(R.drawable.ic_pill_align_left),
    ChevronUp(R.drawable.ic_pill_chevron_up),
    ChevronDown(R.drawable.ic_pill_chevron_down),
}

/** Shared vector marks for pill controls; preserve the caller's label and theme color. */
@Composable
internal fun TablerPillIcon(
    icon: NativePillIcon,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    tint: Color = LocalContentColor.current,
) {
    Icon(
        painter = painterResource(icon.drawableRes),
        contentDescription = contentDescription,
        modifier = modifier.size(20.dp),
        tint = tint,
    )
}
