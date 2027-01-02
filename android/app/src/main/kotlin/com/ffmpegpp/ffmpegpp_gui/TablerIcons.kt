package com.ffmpegpp.ffmpegpp_gui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.unit.dp

// Tabler Icons v3.36.0 (MIT). All UI glyphs use the same outline icon repository
// as the desktop app; the path data below is generated from its SVG sources.
// Logic gates retain the mainline SVGs and their 2026 MIT notice.
private data class TablerPath(val data: String, val stroke: Boolean)

private val tablerPaths: Map<String, List<TablerPath>> = mapOf(
    "adjustments-horizontal" to listOf(
        TablerPath("M12 6a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
        TablerPath("M4 6l8 0", true),
        TablerPath("M16 6l4 0", true),
        TablerPath("M6 12a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
        TablerPath("M4 12l2 0", true),
        TablerPath("M10 12l10 0", true),
        TablerPath("M15 18a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
        TablerPath("M4 18l11 0", true),
        TablerPath("M19 18l1 0", true),
    ),
    "alert-circle" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 0 0 -18 0", true),
        TablerPath("M12 8v4", true),
        TablerPath("M12 16h.01", true),
    ),
    "alert-triangle" to listOf(
        TablerPath("M12 9v4", true),
        TablerPath("M10.363 3.591l-8.106 13.534a1.914 1.914 0 0 0 1.636 2.871h16.214a1.914 1.914 0 0 0 1.636 -2.87l-8.106 -13.536a1.914 1.914 0 0 0 -3.274 0", true),
        TablerPath("M12 16h.01", true),
    ),
    "aperture" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0", true),
        TablerPath("M3.6 15h10.55", true),
        TablerPath("M6.551 4.938l3.26 10.034", true),
        TablerPath("M17.032 4.636l-8.535 6.201", true),
        TablerPath("M20.559 14.51l-8.535 -6.201", true),
        TablerPath("M12.257 20.916l3.261 -10.034", true),
    ),
    "arrow-back-up" to listOf(
        TablerPath("M9 14l-4 -4l4 -4", true),
        TablerPath("M5 10h11a4 4 0 1 1 0 8h-1", true),
    ),
    "arrow-down" to listOf(
        TablerPath("M12 5l0 14", true),
        TablerPath("M18 13l-6 6", true),
        TablerPath("M6 13l6 6", true),
    ),
    "arrow-left" to listOf(
        TablerPath("M5 12l14 0", true),
        TablerPath("M5 12l6 6", true),
        TablerPath("M5 12l6 -6", true),
    ),
    "arrow-up" to listOf(
        TablerPath("M12 5l0 14", true),
        TablerPath("M18 11l-6 -6", true),
        TablerPath("M6 11l6 -6", true),
    ),
    "bell" to listOf(
        TablerPath("M10 5a2 2 0 1 1 4 0a7 7 0 0 1 4 6v3a4 4 0 0 0 2 3h-16a4 4 0 0 0 2 -3v-3a7 7 0 0 1 4 -6", true),
        TablerPath("M9 17v1a3 3 0 0 0 6 0v-1", true),
    ),
    "bolt" to listOf(
        TablerPath("M13 3l0 7l6 0l-8 11l0 -7l-6 0l8 -11", true),
    ),
    "bookmark-plus" to listOf(
        TablerPath("M12 17l-6 4v-14a4 4 0 0 1 4 -4h4a4 4 0 0 1 4 4v5", true),
        TablerPath("M16 19h6", true),
        TablerPath("M19 16v6", true),
    ),
    "bug" to listOf(
        TablerPath("M9 9v-1a3 3 0 0 1 6 0v1", true),
        TablerPath("M8 9h8a6 6 0 0 1 1 3v3a5 5 0 0 1 -10 0v-3a6 6 0 0 1 1 -3", true),
        TablerPath("M3 13l4 0", true),
        TablerPath("M17 13l4 0", true),
        TablerPath("M12 20l0 -6", true),
        TablerPath("M4 19l3.35 -2", true),
        TablerPath("M20 19l-3.35 -2", true),
        TablerPath("M4 7l3.75 2.4", true),
        TablerPath("M20 7l-3.75 2.4", true),
    ),
    "building-store" to listOf(
        TablerPath("M3 21l18 0", true),
        TablerPath("M3 7v1a3 3 0 0 0 6 0v-1m0 1a3 3 0 0 0 6 0v-1m0 1a3 3 0 0 0 6 0v-1h-18l2 -4h14l2 4", true),
        TablerPath("M5 21l0 -10.15", true),
        TablerPath("M19 21l0 -10.15", true),
        TablerPath("M9 21v-4a2 2 0 0 1 2 -2h2a2 2 0 0 1 2 2v4", true),
    ),
    "chart-bar" to listOf(
        TablerPath("M3 13a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v6a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1l0 -6", true),
        TablerPath("M15 9a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v10a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1l0 -10", true),
        TablerPath("M9 5a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v14a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1l0 -14", true),
        TablerPath("M4 20h14", true),
    ),
    "chart-line" to listOf(
        TablerPath("M4 19l16 0", true),
        TablerPath("M4 15l4 -6l4 2l4 -5l4 4", true),
    ),
    "check" to listOf(
        TablerPath("M5 12l5 5l10 -10", true),
    ),
    "chevron-down" to listOf(
        TablerPath("M6 9l6 6l6 -6", true),
    ),
    "chevron-left" to listOf(
        TablerPath("M15 6l-6 6l6 6", true),
    ),
    "chevron-right" to listOf(
        TablerPath("M9 6l6 6l-6 6", true),
    ),
    "chevron-up" to listOf(
        TablerPath("M6 15l6 -6l6 6", true),
    ),
    "circle" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0", true),
    ),
    "circle-check" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0", true),
        TablerPath("M9 12l2 2l4 -4", true),
    ),
    "circle-minus" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0", true),
        TablerPath("M9 12l6 0", true),
    ),
    "circle-x" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 1 0 -18 0", true),
        TablerPath("M10 10l4 4m0 -4l-4 4", true),
    ),
    "clock" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 0 0 -18 0", true),
        TablerPath("M12 7v5l3 3", true),
    ),
    "copy" to listOf(
        TablerPath("M7 9.667a2.667 2.667 0 0 1 2.667 -2.667h8.666a2.667 2.667 0 0 1 2.667 2.667v8.666a2.667 2.667 0 0 1 -2.667 2.667h-8.666a2.667 2.667 0 0 1 -2.667 -2.667l0 -8.666", true),
        TablerPath("M4.012 16.737a2.005 2.005 0 0 1 -1.012 -1.737v-10c0 -1.1 .9 -2 2 -2h10c.75 0 1.158 .385 1.5 1", true),
    ),
    "cpu" to listOf(
        TablerPath("M5 6a1 1 0 0 1 1 -1h12a1 1 0 0 1 1 1v12a1 1 0 0 1 -1 1h-12a1 1 0 0 1 -1 -1l0 -12", true),
        TablerPath("M9 9h6v6h-6l0 -6", true),
        TablerPath("M3 10h2", true),
        TablerPath("M3 14h2", true),
        TablerPath("M10 3v2", true),
        TablerPath("M14 3v2", true),
        TablerPath("M21 10h-2", true),
        TablerPath("M21 14h-2", true),
        TablerPath("M14 21v-2", true),
        TablerPath("M10 21v-2", true),
    ),
    "current-location" to listOf(
        TablerPath("M9 12a3 3 0 1 0 6 0a3 3 0 1 0 -6 0", true),
        TablerPath("M4 12a8 8 0 1 0 16 0a8 8 0 1 0 -16 0", true),
        TablerPath("M12 2l0 2", true),
        TablerPath("M12 20l0 2", true),
        TablerPath("M20 12l2 0", true),
        TablerPath("M2 12l2 0", true),
    ),
    "database" to listOf(
        TablerPath("M4 6a8 3 0 1 0 16 0a8 3 0 1 0 -16 0", true),
        TablerPath("M4 6v6a8 3 0 0 0 16 0v-6", true),
        TablerPath("M4 12v6a8 3 0 0 0 16 0v-6", true),
    ),
    "deselect" to listOf(
        TablerPath("M12 8h3a1 1 0 0 1 1 1v3", true),
        TablerPath("M16 16h-7a1 1 0 0 1 -1 -1v-7", true),
        TablerPath("M12 20v.01", true),
        TablerPath("M16 20v.01", true),
        TablerPath("M8 20v.01", true),
        TablerPath("M4 20v.01", true),
        TablerPath("M4 16v.01", true),
        TablerPath("M4 12v.01", true),
        TablerPath("M4 8v.01", true),
        TablerPath("M8 4v.01", true),
        TablerPath("M12 4v.01", true),
        TablerPath("M16 4v.01", true),
        TablerPath("M20 4v.01", true),
        TablerPath("M20 8v.01", true),
        TablerPath("M20 12v.01", true),
        TablerPath("M20 16v.01", true),
        TablerPath("M3 3l18 18", true),
    ),
    "device-floppy" to listOf(
        TablerPath("M6 4h10l4 4v10a2 2 0 0 1 -2 2h-12a2 2 0 0 1 -2 -2v-12a2 2 0 0 1 2 -2", true),
        TablerPath("M10 14a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
        TablerPath("M14 4l0 4l-6 0l0 -4", true),
    ),
    "dots" to listOf(
        TablerPath("M4 12a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
        TablerPath("M11 12a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
        TablerPath("M18 12a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
    ),
    "dots-vertical" to listOf(
        TablerPath("M11 12a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
        TablerPath("M11 19a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
        TablerPath("M11 5a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
    ),
    "download" to listOf(
        TablerPath("M4 17v2a2 2 0 0 0 2 2h12a2 2 0 0 0 2 -2v-2", true),
        TablerPath("M7 11l5 5l5 -5", true),
        TablerPath("M12 4l0 12", true),
    ),
    "eraser" to listOf(
        TablerPath("M19 20h-10.5l-4.21 -4.3a1 1 0 0 1 0 -1.41l10 -10a1 1 0 0 1 1.41 0l5 5a1 1 0 0 1 0 1.41l-9.2 9.3", true),
        TablerPath("M18 13.3l-6.3 -6.3", true),
    ),
    "external-link" to listOf(
        TablerPath("M12 6h-6a2 2 0 0 0 -2 2v10a2 2 0 0 0 2 2h10a2 2 0 0 0 2 -2v-6", true),
        TablerPath("M11 13l9 -9", true),
        TablerPath("M15 4h5v5", true),
    ),
    "eye" to listOf(
        TablerPath("M10 12a2 2 0 1 0 4 0a2 2 0 0 0 -4 0", true),
        TablerPath("M21 12c-2.4 4 -5.4 6 -9 6c-3.6 0 -6.6 -2 -9 -6c2.4 -4 5.4 -6 9 -6c3.6 0 6.6 2 9 6", true),
    ),
    "eye-off" to listOf(
        TablerPath("M10.585 10.587a2 2 0 0 0 2.829 2.828", true),
        TablerPath("M16.681 16.673a8.717 8.717 0 0 1 -4.681 1.327c-3.6 0 -6.6 -2 -9 -6c1.272 -2.12 2.712 -3.678 4.32 -4.674m2.86 -1.146a9.055 9.055 0 0 1 1.82 -.18c3.6 0 6.6 2 9 6c-.666 1.11 -1.379 2.067 -2.138 2.87", true),
        TablerPath("M3 3l18 18", true),
    ),
    "file-text" to listOf(
        TablerPath("M14 3v4a1 1 0 0 0 1 1h4", true),
        TablerPath("M17 21h-10a2 2 0 0 1 -2 -2v-14a2 2 0 0 1 2 -2h7l5 5v11a2 2 0 0 1 -2 2", true),
        TablerPath("M9 9l1 0", true),
        TablerPath("M9 13l6 0", true),
        TablerPath("M9 17l6 0", true),
    ),
    "filter" to listOf(
        TablerPath("M4 4h16v2.172a2 2 0 0 1 -.586 1.414l-4.414 4.414v7l-6 2v-8.5l-4.48 -4.928a2 2 0 0 1 -.52 -1.345v-2.227", true),
    ),
    "flask" to listOf(
        TablerPath("M9 3l6 0", true),
        TablerPath("M10 9l4 0", true),
        TablerPath("M10 3v6l-4 11a.7 .7 0 0 0 .5 1h11a.7 .7 0 0 0 .5 -1l-4 -11v-6", true),
    ),
    "folder" to listOf(
        TablerPath("M5 4h4l3 3h7a2 2 0 0 1 2 2v8a2 2 0 0 1 -2 2h-14a2 2 0 0 1 -2 -2v-11a2 2 0 0 1 2 -2", true),
    ),
    "folder-open" to listOf(
        TablerPath("M5 19l2.757 -7.351a1 1 0 0 1 .936 -.649h12.307a1 1 0 0 1 .986 1.164l-.996 5.211a2 2 0 0 1 -1.964 1.625h-14.026a2 2 0 0 1 -2 -2v-11a2 2 0 0 1 2 -2h4l3 3h7a2 2 0 0 1 2 2v2", true),
    ),
    "folder-plus" to listOf(
        TablerPath("M12 19h-7a2 2 0 0 1 -2 -2v-11a2 2 0 0 1 2 -2h4l3 3h7a2 2 0 0 1 2 2v3.5", true),
        TablerPath("M16 19h6", true),
        TablerPath("M19 16v6", true),
    ),
    "folders" to listOf(
        TablerPath("M9 3h3l2 2h5a2 2 0 0 1 2 2v7a2 2 0 0 1 -2 2h-10a2 2 0 0 1 -2 -2v-9a2 2 0 0 1 2 -2", true),
        TablerPath("M17 16v2a2 2 0 0 1 -2 2h-10a2 2 0 0 1 -2 -2v-9a2 2 0 0 1 2 -2h2", true),
    ),
    "heart" to listOf(
        TablerPath("M19.5 12.572l-7.5 7.428l-7.5 -7.428a5 5 0 1 1 7.5 -6.566a5 5 0 1 1 7.5 6.572", true),
    ),
    "history" to listOf(
        TablerPath("M12 8l0 4l2 2", true),
        TablerPath("M3.05 11a9 9 0 1 1 .5 4m-.5 5v-5h5", true),
    ),
    "hourglass" to listOf(
        TablerPath("M6.5 7h11", true),
        TablerPath("M6.5 17h11", true),
        TablerPath("M6 20v-2a6 6 0 1 1 12 0v2a1 1 0 0 1 -1 1h-10a1 1 0 0 1 -1 -1", true),
        TablerPath("M6 4v2a6 6 0 1 0 12 0v-2a1 1 0 0 0 -1 -1h-10a1 1 0 0 0 -1 1", true),
    ),
    "inbox" to listOf(
        TablerPath("M4 6a2 2 0 0 1 2 -2h12a2 2 0 0 1 2 2v12a2 2 0 0 1 -2 2h-12a2 2 0 0 1 -2 -2l0 -12", true),
        TablerPath("M4 13h3l3 3h4l3 -3h3", true),
    ),
    "info-circle" to listOf(
        TablerPath("M3 12a9 9 0 1 0 18 0a9 9 0 0 0 -18 0", true),
        TablerPath("M12 9h.01", true),
        TablerPath("M11 12h1v4h1", true),
    ),
    "keyboard" to listOf(
        TablerPath("M2 8a2 2 0 0 1 2 -2h16a2 2 0 0 1 2 2v8a2 2 0 0 1 -2 2h-16a2 2 0 0 1 -2 -2l0 -8", true),
        TablerPath("M6 10l0 .01", true),
        TablerPath("M10 10l0 .01", true),
        TablerPath("M14 10l0 .01", true),
        TablerPath("M18 10l0 .01", true),
        TablerPath("M6 14l0 .01", true),
        TablerPath("M18 14l0 .01", true),
        TablerPath("M10 14l4 .01", true),
    ),
    "language" to listOf(
        TablerPath("M9 6.371c0 4.418 -2.239 6.629 -5 6.629", true),
        TablerPath("M4 6.371h7", true),
        TablerPath("M5 9c0 2.144 2.252 3.908 6 4", true),
        TablerPath("M12 20l4 -9l4 9", true),
        TablerPath("M19.1 18h-6.2", true),
        TablerPath("M6.694 3l.793 .582", true),
    ),
    "layout-grid" to listOf(
        TablerPath("M4 5a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v4a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1l0 -4", true),
        TablerPath("M14 5a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v4a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1l0 -4", true),
        TablerPath("M4 15a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v4a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1l0 -4", true),
        TablerPath("M14 15a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v4a1 1 0 0 1 -1 1h-4a1 1 0 0 1 -1 -1l0 -4", true),
    ),
    "layout-sidebar" to listOf(
        TablerPath("M4 6a2 2 0 0 1 2 -2h12a2 2 0 0 1 2 2v12a2 2 0 0 1 -2 2h-12a2 2 0 0 1 -2 -2l0 -12", true),
        TablerPath("M9 4l0 16", true),
    ),
    "link" to listOf(
        TablerPath("M9 15l6 -6", true),
        TablerPath("M11 6l.463 -.536a5 5 0 0 1 7.071 7.072l-.534 .464", true),
        TablerPath("M13 18l-.397 .534a5.068 5.068 0 0 1 -7.127 0a4.972 4.972 0 0 1 0 -7.071l.524 -.463", true),
    ),
    "list-numbers" to listOf(
        TablerPath("M11 6h9", true),
        TablerPath("M11 12h9", true),
        TablerPath("M12 18h8", true),
        TablerPath("M4 16a2 2 0 1 1 4 0c0 .591 -.5 1 -1 1.5l-3 2.5h4", true),
        TablerPath("M6 10v-6l-2 2", true),
    ),
    "lock" to listOf(
        TablerPath("M5 13a2 2 0 0 1 2 -2h10a2 2 0 0 1 2 2v6a2 2 0 0 1 -2 2h-10a2 2 0 0 1 -2 -2v-6z", true),
        TablerPath("M11 16a1 1 0 1 0 2 0a1 1 0 0 0 -2 0", true),
        TablerPath("M8 11v-4a4 4 0 1 1 8 0v4", true),
    ),
    "maximize" to listOf(
        TablerPath("M4 8v-2a2 2 0 0 1 2 -2h2", true),
        TablerPath("M4 16v2a2 2 0 0 0 2 2h2", true),
        TablerPath("M16 4h2a2 2 0 0 1 2 2v2", true),
        TablerPath("M16 20h2a2 2 0 0 0 2 -2v-2", true),
    ),
    "message-circle" to listOf(
        TablerPath("M3 20l1.3 -3.9c-2.324 -3.437 -1.426 -7.872 2.1 -10.374c3.526 -2.501 8.59 -2.296 11.845 .48c3.255 2.777 3.695 7.266 1.029 10.501c-2.666 3.235 -7.615 4.215 -11.574 2.293l-4.7 1", true),
    ),
    "minus" to listOf(
        TablerPath("M5 12l14 0", true),
    ),
    "movie" to listOf(
        TablerPath("M4 6a2 2 0 0 1 2 -2h12a2 2 0 0 1 2 2v12a2 2 0 0 1 -2 2h-12a2 2 0 0 1 -2 -2l0 -12", true),
        TablerPath("M8 4l0 16", true),
        TablerPath("M16 4l0 16", true),
        TablerPath("M4 8l4 0", true),
        TablerPath("M4 16l4 0", true),
        TablerPath("M4 12l16 0", true),
        TablerPath("M16 8l4 0", true),
        TablerPath("M16 16l4 0", true),
    ),
    "music" to listOf(
        TablerPath("M3 17a3 3 0 1 0 6 0a3 3 0 0 0 -6 0", true),
        TablerPath("M13 17a3 3 0 1 0 6 0a3 3 0 0 0 -6 0", true),
        TablerPath("M9 17v-13h10v13", true),
        TablerPath("M9 8h10", true),
    ),
    "palette" to listOf(
        TablerPath("M12 21a9 9 0 0 1 0 -18c4.97 0 9 3.582 9 8c0 1.06 -.474 2.078 -1.318 2.828c-.844 .75 -1.989 1.172 -3.182 1.172h-2.5a2 2 0 0 0 -1 3.75a1.3 1.3 0 0 1 -1 2.25", true),
        TablerPath("M7.5 10.5a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
        TablerPath("M11.5 7.5a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
        TablerPath("M15.5 10.5a1 1 0 1 0 2 0a1 1 0 1 0 -2 0", true),
    ),
    "paperclip" to listOf(
        TablerPath("M15 7l-6.5 6.5a1.5 1.5 0 0 0 3 3l6.5 -6.5a3 3 0 0 0 -6 -6l-6.5 6.5a4.5 4.5 0 0 0 9 9l6.5 -6.5", true),
    ),
    "pencil" to listOf(
        TablerPath("M4 20h4l10.5 -10.5a2.828 2.828 0 1 0 -4 -4l-10.5 10.5v4", true),
        TablerPath("M13.5 6.5l4 4", true),
    ),
    "photo" to listOf(
        TablerPath("M15 8h.01", true),
        TablerPath("M3 6a3 3 0 0 1 3 -3h12a3 3 0 0 1 3 3v12a3 3 0 0 1 -3 3h-12a3 3 0 0 1 -3 -3v-12", true),
        TablerPath("M3 16l5 -5c.928 -.893 2.072 -.893 3 0l5 5", true),
        TablerPath("M14 14l1 -1c.928 -.893 2.072 -.893 3 0l3 3", true),
    ),
    "player-pause" to listOf(
        TablerPath("M6 6a1 1 0 0 1 1 -1h2a1 1 0 0 1 1 1v12a1 1 0 0 1 -1 1h-2a1 1 0 0 1 -1 -1l0 -12", true),
        TablerPath("M14 6a1 1 0 0 1 1 -1h2a1 1 0 0 1 1 1v12a1 1 0 0 1 -1 1h-2a1 1 0 0 1 -1 -1l0 -12", true),
    ),
    "player-play" to listOf(
        TablerPath("M7 4v16l13 -8l-13 -8", true),
    ),
    "player-skip-back" to listOf(
        TablerPath("M20 5v14l-12 -7z", true),
        TablerPath("M4 5l0 14", true),
    ),
    "player-skip-forward" to listOf(
        TablerPath("M4 5v14l12 -7z", true),
        TablerPath("M20 5l0 14", true),
    ),
    "player-stop" to listOf(
        TablerPath("M5 7a2 2 0 0 1 2 -2h10a2 2 0 0 1 2 2v10a2 2 0 0 1 -2 2h-10a2 2 0 0 1 -2 -2l0 -10", true),
    ),
    "playlist-add" to listOf(
        TablerPath("M19 8h-14", true),
        TablerPath("M5 12h9", true),
        TablerPath("M11 16h-6", true),
        TablerPath("M15 16h6", true),
        TablerPath("M18 13v6", true),
    ),
    "plus" to listOf(
        TablerPath("M12 5l0 14", true),
        TablerPath("M5 12l14 0", true),
    ),
    "puzzle" to listOf(
        TablerPath("M4 7h3a1 1 0 0 0 1 -1v-1a2 2 0 0 1 4 0v1a1 1 0 0 0 1 1h3a1 1 0 0 1 1 1v3a1 1 0 0 0 1 1h1a2 2 0 0 1 0 4h-1a1 1 0 0 0 -1 1v3a1 1 0 0 1 -1 1h-3a1 1 0 0 1 -1 -1v-1a2 2 0 0 0 -4 0v1a1 1 0 0 1 -1 1h-3a1 1 0 0 1 -1 -1v-3a1 1 0 0 1 1 -1h1a2 2 0 0 0 0 -4h-1a1 1 0 0 1 -1 -1v-3a1 1 0 0 1 1 -1", true),
    ),
    "receipt" to listOf(
        TablerPath("M5 21v-16a2 2 0 0 1 2 -2h10a2 2 0 0 1 2 2v16l-3 -2l-2 2l-2 -2l-2 2l-2 -2l-3 2m4 -14h6m-6 4h6m-2 4h2", true),
    ),
    "refresh" to listOf(
        TablerPath("M20 11a8.1 8.1 0 0 0 -15.5 -2m-.5 -4v4h4", true),
        TablerPath("M4 13a8.1 8.1 0 0 0 15.5 2m.5 4v-4h-4", true),
    ),
    "ripple" to listOf(
        TablerPath("M3 7c3 -2 6 -2 9 0s6 2 9 0", true),
        TablerPath("M3 17c3 -2 6 -2 9 0s6 2 9 0", true),
        TablerPath("M3 12c3 -2 6 -2 9 0s6 2 9 0", true),
    ),
    "robot" to listOf(
        TablerPath("M6 6a2 2 0 0 1 2 -2h8a2 2 0 0 1 2 2v4a2 2 0 0 1 -2 2h-8a2 2 0 0 1 -2 -2l0 -4", true),
        TablerPath("M12 2v2", true),
        TablerPath("M9 12v9", true),
        TablerPath("M15 12v9", true),
        TablerPath("M5 16l4 -2", true),
        TablerPath("M15 14l4 2", true),
        TablerPath("M9 18h6", true),
        TablerPath("M10 8v.01", true),
        TablerPath("M14 8v.01", true),
    ),
    "search" to listOf(
        TablerPath("M3 10a7 7 0 1 0 14 0a7 7 0 1 0 -14 0", true),
        TablerPath("M21 21l-6 -6", true),
    ),
    "search-off" to listOf(
        TablerPath("M5.039 5.062a7 7 0 0 0 9.91 9.89m1.584 -2.434a7 7 0 0 0 -9.038 -9.057", true),
        TablerPath("M3 3l18 18", true),
    ),
    "select-all" to listOf(
        TablerPath("M8 9a1 1 0 0 1 1 -1h6a1 1 0 0 1 1 1v6a1 1 0 0 1 -1 1h-6a1 1 0 0 1 -1 -1l0 -6", true),
        TablerPath("M12 20v.01", true),
        TablerPath("M16 20v.01", true),
        TablerPath("M8 20v.01", true),
        TablerPath("M4 20v.01", true),
        TablerPath("M4 16v.01", true),
        TablerPath("M4 12v.01", true),
        TablerPath("M4 8v.01", true),
        TablerPath("M4 4v.01", true),
        TablerPath("M8 4v.01", true),
        TablerPath("M12 4v.01", true),
        TablerPath("M16 4v.01", true),
        TablerPath("M20 4v.01", true),
        TablerPath("M20 8v.01", true),
        TablerPath("M20 12v.01", true),
        TablerPath("M20 16v.01", true),
        TablerPath("M20 20v.01", true),
    ),
    "send" to listOf(
        TablerPath("M10 14l11 -11", true),
        TablerPath("M21 3l-6.5 18a.55 .55 0 0 1 -1 0l-3.5 -7l-7 -3.5a.55 .55 0 0 1 0 -1l18 -6.5", true),
    ),
    "settings" to listOf(
        TablerPath("M10.325 4.317c.426 -1.756 2.924 -1.756 3.35 0a1.724 1.724 0 0 0 2.573 1.066c1.543 -.94 3.31 .826 2.37 2.37a1.724 1.724 0 0 0 1.065 2.572c1.756 .426 1.756 2.924 0 3.35a1.724 1.724 0 0 0 -1.066 2.573c.94 1.543 -.826 3.31 -2.37 2.37a1.724 1.724 0 0 0 -2.572 1.065c-.426 1.756 -2.924 1.756 -3.35 0a1.724 1.724 0 0 0 -2.573 -1.066c-1.543 .94 -3.31 -.826 -2.37 -2.37a1.724 1.724 0 0 0 -1.065 -2.572c-1.756 -.426 -1.756 -2.924 0 -3.35a1.724 1.724 0 0 0 1.066 -2.573c-.94 -1.543 .826 -3.31 2.37 -2.37c1 .608 2.296 .07 2.572 -1.065", true),
        TablerPath("M9 12a3 3 0 1 0 6 0a3 3 0 0 0 -6 0", true),
    ),
    "share" to listOf(
        TablerPath("M6 12m-3 0a3 3 0 1 0 6 0a3 3 0 1 0 -6 0", true),
        TablerPath("M18 6m-3 0a3 3 0 1 0 6 0a3 3 0 1 0 -6 0", true),
        TablerPath("M18 18m-3 0a3 3 0 1 0 6 0a3 3 0 1 0 -6 0", true),
        TablerPath("M8.7 10.7l6.6 -3.4", true),
        TablerPath("M8.7 13.3l6.6 3.4", true),
    ),
    "sitemap" to listOf(
        TablerPath("M3 17a2 2 0 0 1 2 -2h2a2 2 0 0 1 2 2v2a2 2 0 0 1 -2 2h-2a2 2 0 0 1 -2 -2l0 -2", true),
        TablerPath("M15 17a2 2 0 0 1 2 -2h2a2 2 0 0 1 2 2v2a2 2 0 0 1 -2 2h-2a2 2 0 0 1 -2 -2l0 -2", true),
        TablerPath("M9 5a2 2 0 0 1 2 -2h2a2 2 0 0 1 2 2v2a2 2 0 0 1 -2 2h-2a2 2 0 0 1 -2 -2l0 -2", true),
        TablerPath("M6 15v-1a2 2 0 0 1 2 -2h8a2 2 0 0 1 2 2v1", true),
        TablerPath("M12 9l0 3", true),
    ),
    "sort-ascending" to listOf(
        TablerPath("M4 6l7 0", true),
        TablerPath("M4 12l7 0", true),
        TablerPath("M4 18l9 0", true),
        TablerPath("M15 9l3 -3l3 3", true),
        TablerPath("M18 6l0 12", true),
    ),
    "sparkles" to listOf(
        TablerPath("M16 18a2 2 0 0 1 2 2a2 2 0 0 1 2 -2a2 2 0 0 1 -2 -2a2 2 0 0 1 -2 2m0 -12a2 2 0 0 1 2 2a2 2 0 0 1 2 -2a2 2 0 0 1 -2 -2a2 2 0 0 1 -2 2m-7 12a6 6 0 0 1 6 -6a6 6 0 0 1 -6 -6a6 6 0 0 1 -6 6a6 6 0 0 1 6 6", true),
    ),
    "swipe-left" to listOf(
        TablerPath("M20 12a4 4 0 1 0 -8 0a4 4 0 0 0 8 0", true),
        TablerPath("M12 12h-8", true),
        TablerPath("M7 15l-3 -3l3 -3", true),
    ),
    "trash" to listOf(
        TablerPath("M4 7l16 0", true),
        TablerPath("M10 11l0 6", true),
        TablerPath("M14 11l0 6", true),
        TablerPath("M5 7l1 12a2 2 0 0 0 2 2h8a2 2 0 0 0 2 -2l1 -12", true),
        TablerPath("M9 7v-3a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v3", true),
    ),
    "trash-x" to listOf(
        TablerPath("M4 7h16", true),
        TablerPath("M5 7l1 12a2 2 0 0 0 2 2h8a2 2 0 0 0 2 -2l1 -12", true),
        TablerPath("M9 7v-3a1 1 0 0 1 1 -1h4a1 1 0 0 1 1 1v3", true),
        TablerPath("M10 12l4 4m0 -4l-4 4", true),
    ),
    "typography" to listOf(
        TablerPath("M4 20l3 0", true),
        TablerPath("M14 20l7 0", true),
        TablerPath("M6.9 15l6.9 0", true),
        TablerPath("M10.2 6.3l5.8 13.7", true),
        TablerPath("M5 20l6 -16l2 0l7 16", true),
    ),
    "unlink" to listOf(
        TablerPath("M17 22v-2", true),
        TablerPath("M9 15l6 -6", true),
        TablerPath("M11 6l.463 -.536a5 5 0 0 1 7.071 7.072l-.534 .464", true),
        TablerPath("M13 18l-.397 .534a5.068 5.068 0 0 1 -7.127 0a4.972 4.972 0 0 1 0 -7.071l.524 -.463", true),
        TablerPath("M20 17h2", true),
        TablerPath("M2 7h2", true),
        TablerPath("M7 2v2", true),
    ),
    "video" to listOf(
        TablerPath("M15 10l4.553 -2.276a1 1 0 0 1 1.447 .894v6.764a1 1 0 0 1 -1.447 .894l-4.553 -2.276v-4", true),
        TablerPath("M3 8a2 2 0 0 1 2 -2h8a2 2 0 0 1 2 2v8a2 2 0 0 1 -2 2h-8a2 2 0 0 1 -2 -2l0 -8", true),
    ),
    "wallpaper" to listOf(
        TablerPath("M8 6h10a2 2 0 0 1 2 2v10a2 2 0 0 1 -2 2h-12", true),
        TablerPath("M6 18m-2 0a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
        TablerPath("M8 18v-12a2 2 0 1 0 -4 0v12", true),
    ),
    "wand" to listOf(
        TablerPath("M6 21l15 -15l-3 -3l-15 15l3 3", true),
        TablerPath("M15 6l3 3", true),
        TablerPath("M9 3a2 2 0 0 0 2 2a2 2 0 0 0 -2 2a2 2 0 0 0 -2 -2a2 2 0 0 0 2 -2", true),
        TablerPath("M19 13a2 2 0 0 0 2 2a2 2 0 0 0 -2 2a2 2 0 0 0 -2 -2a2 2 0 0 0 2 -2", true),
    ),
    "waveform" to listOf(
        TablerPath("M4 10.5v3", true),
        TablerPath("M8 7v10", true),
        TablerPath("M12 8v8", true),
        TablerPath("M16 4v16", true),
        TablerPath("M20 10v4", true),
    ),
    "x" to listOf(
        TablerPath("M18 6l-12 12", true),
        TablerPath("M6 6l12 12", true),
    ),
    "logic-and" to listOf(
        TablerPath("M22 12h-5", true),
        TablerPath("M2 9h5", true),
        TablerPath("M2 15h5", true),
        TablerPath("M9 5c6 0 8 3.5 8 7s-2 7 -8 7h-2v-14h2", true),
    ),
    "logic-or" to listOf(
        TablerPath("M22 12h-6", true),
        TablerPath("M2 9h7", true),
        TablerPath("M2 15h7", true),
        TablerPath("M8 5c10.667 2.1 10.667 12.6 0 14c1.806 -4.667 1.806 -9.333 0 -14", true),
    ),
    "logic-not" to listOf(
        TablerPath("M22 12h-3", true),
        TablerPath("M2 9h3", true),
        TablerPath("M2 15h3", true),
        TablerPath("M5 5l10 7l-10 7l0 -14", true),
        TablerPath("M15 12a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
    ),
    "logic-nand" to listOf(
        TablerPath("M22 12h-3", true),
        TablerPath("M2 9h3", true),
        TablerPath("M2 15h3", true),
        TablerPath("M7 5c6 0 8 3.5 8 7s-2 7 -8 7h-2v-14h2", true),
        TablerPath("M15 12a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
    ),
    "logic-nor" to listOf(
        TablerPath("M22 12h-4", true),
        TablerPath("M2 9h5", true),
        TablerPath("M2 15h5", true),
        TablerPath("M6 5c10.667 2.1 10.667 12.6 0 14c1.806 -4.667 1.806 -9.333 0 -14", true),
        TablerPath("M14 12a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
    ),
    "logic-xor" to listOf(
        TablerPath("M22 12h-4", true),
        TablerPath("M2 9h6", true),
        TablerPath("M2 15h6", true),
        TablerPath("M7 19c1.778 -4.667 1.778 -9.333 0 -14", true),
        TablerPath("M10 5c10.667 2.1 10.667 12.6 0 14c1.806 -4.667 1.806 -9.333 0 -14", true),
    ),
    "logic-xnor" to listOf(
        TablerPath("M22 12h-2", true),
        TablerPath("M2 9h4", true),
        TablerPath("M2 15h4", true),
        TablerPath("M5 19c1.778 -4.667 1.778 -9.333 0 -14", true),
        TablerPath("M8 5c10.667 2.1 10.667 12.6 0 14c1.806 -4.667 1.806 -9.333 0 -14", true),
        TablerPath("M16 12a2 2 0 1 0 4 0a2 2 0 1 0 -4 0", true),
    ),
    "zoom-in" to listOf(
        TablerPath("M10 10m-7 0a7 7 0 1 0 14 0a7 7 0 1 0 -14 0", true),
        TablerPath("M7 10l6 0", true),
        TablerPath("M10 7l0 6", true),
        TablerPath("M21 21l-6 -6", true),
    ),
)

private val tablerMirrored = setOf("arrow-back-up", "arrow-forward-up", "arrow-left", "arrow-right", "chevron-left", "chevron-right", "layout-sidebar", "send")

private val tablerCache = HashMap<String, ImageVector>()

internal fun tablerVector(name: String): ImageVector = tablerCache.getOrPut(name) {
    val paths = checkNotNull(tablerPaths[name]) { "Unknown Tabler icon: $name" }
    ImageVector.Builder(
        name = "tabler-$name",
        defaultWidth = 24.dp,
        defaultHeight = 24.dp,
        viewportWidth = 24f,
        viewportHeight = 24f,
        autoMirror = name in tablerMirrored,
    ).apply {
        paths.forEach { path ->
            addPath(
                pathData = PathParser().parsePathString(path.data).toNodes(),
                fill = if (path.stroke) null else SolidColor(Color.Black),
                stroke = if (path.stroke) SolidColor(Color.Black) else null,
                strokeLineWidth = if (path.stroke) 2f else 0f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
    }.build()
}

internal object Icons {
    object AutoMirrored {
        object Filled {
            val ArrowForwardIos: ImageVector get() = tablerVector("chevron-right")
            val OpenInNew: ImageVector get() = tablerVector("external-link")
            val PlaylistAdd: ImageVector get() = tablerVector("playlist-add")
        }
        object Outlined {
            val Article: ImageVector get() = tablerVector("file-text")
            val KeyboardArrowRight: ImageVector get() = tablerVector("chevron-right")
            val OpenInNew: ImageVector get() = tablerVector("external-link")
            val PlaylistAdd: ImageVector get() = tablerVector("playlist-add")
        }
        object Rounded {
            val ArrowBack: ImageVector get() = tablerVector("arrow-left")
            val KeyboardArrowRight: ImageVector get() = tablerVector("chevron-right")
            val ReceiptLong: ImageVector get() = tablerVector("receipt")
            val Send: ImageVector get() = tablerVector("send")
            val Undo: ImageVector get() = tablerVector("arrow-back-up")
            val ViewSidebar: ImageVector get() = tablerVector("layout-sidebar")
        }
    }
    object Default {
        val AccountTree: ImageVector get() = tablerVector("sitemap")
        val Add: ImageVector get() = tablerVector("plus")
        val AddLink: ImageVector get() = tablerVector("link")
        val ArrowBackIosNew: ImageVector get() = tablerVector("chevron-left")
        val ArrowDownward: ImageVector get() = tablerVector("arrow-down")
        val ArrowUpward: ImageVector get() = tablerVector("arrow-up")
        val AutoFixHigh: ImageVector get() = tablerVector("wand")
        val BookmarkAdd: ImageVector get() = tablerVector("bookmark-plus")
        val Clear: ImageVector get() = tablerVector("x")
        val Close: ImageVector get() = tablerVector("x")
        val ContentCopy: ImageVector get() = tablerVector("copy")
        val Description: ImageVector get() = tablerVector("file-text")
        val Download: ImageVector get() = tablerVector("download")
        val ErrorOutline: ImageVector get() = tablerVector("alert-circle")
        val ExpandLess: ImageVector get() = tablerVector("chevron-up")
        val ExpandMore: ImageVector get() = tablerVector("chevron-down")
        val FolderOpen: ImageVector get() = tablerVector("folder-open")
        val Inbox: ImageVector get() = tablerVector("inbox")
        val Info: ImageVector get() = tablerVector("info-circle")
        val LinkOff: ImageVector get() = tablerVector("unlink")
        val MyLocation: ImageVector get() = tablerVector("current-location")
        val Pause: ImageVector get() = tablerVector("player-pause")
        val Refresh: ImageVector get() = tablerVector("refresh")
        val Remove: ImageVector get() = tablerVector("minus")
        val RestartAlt: ImageVector get() = tablerVector("refresh")
        val Save: ImageVector get() = tablerVector("device-floppy")
        val Share: ImageVector get() = tablerVector("share")
        val SmartToy: ImageVector get() = tablerVector("robot")
        val VerticalAlignBottom: ImageVector get() = tablerVector("arrow-down")
        val VolunteerActivism: ImageVector get() = tablerVector("heart")
    }
    object Outlined {
        val AccountTree: ImageVector get() = tablerVector("sitemap")
        val Add: ImageVector get() = tablerVector("plus")
        val ArrowDownward: ImageVector get() = tablerVector("arrow-down")
        val ArrowUpward: ImageVector get() = tablerVector("arrow-up")
        val Bolt: ImageVector get() = tablerVector("bolt")
        val CheckCircle: ImageVector get() = tablerVector("circle-check")
        val CleaningServices: ImageVector get() = tablerVector("eraser")
        val Clear: ImageVector get() = tablerVector("x")
        val Close: ImageVector get() = tablerVector("x")
        val ContentCopy: ImageVector get() = tablerVector("copy")
        val CreateNewFolder: ImageVector get() = tablerVector("folder-plus")
        val DataUsage: ImageVector get() = tablerVector("chart-line")
        val Delete: ImageVector get() = tablerVector("trash")
        val DeleteOutline: ImageVector get() = tablerVector("trash")
        val DeleteSweep: ImageVector get() = tablerVector("trash-x")
        val Deselect: ImageVector get() = tablerVector("deselect")
        val Edit: ImageVector get() = tablerVector("pencil")
        val ErrorOutline: ImageVector get() = tablerVector("alert-circle")
        val FileOpen: ImageVector get() = tablerVector("file-text")
        val Folder: ImageVector get() = tablerVector("folder")
        val FolderCopy: ImageVector get() = tablerVector("folders")
        val FolderOpen: ImageVector get() = tablerVector("folder-open")
        val Forward10: ImageVector get() = tablerVector("player-skip-forward")
        val Image: ImageVector get() = tablerVector("photo")
        val Info: ImageVector get() = tablerVector("info-circle")
        val LayersClear: ImageVector get() = tablerVector("eraser")
        val Lock: ImageVector get() = tablerVector("lock")
        val Memory: ImageVector get() = tablerVector("cpu")
        val Movie: ImageVector get() = tablerVector("movie")
        val MusicNote: ImageVector get() = tablerVector("music")
        val Numbers: ImageVector get() = tablerVector("list-numbers")
        val Pause: ImageVector get() = tablerVector("player-pause")
        val PlayArrow: ImageVector get() = tablerVector("player-play")
        val RadioButtonUnchecked: ImageVector get() = tablerVector("circle")
        val Refresh: ImageVector get() = tablerVector("refresh")
        val RemoveCircleOutline: ImageVector get() = tablerVector("circle-minus")
        val Replay10: ImageVector get() = tablerVector("player-skip-back")
        val Save: ImageVector get() = tablerVector("device-floppy")
        val Schedule: ImageVector get() = tablerVector("clock")
        val SearchOff: ImageVector get() = tablerVector("search-off")
        val SelectAll: ImageVector get() = tablerVector("select-all")
        val Share: ImageVector get() = tablerVector("share")
        val SortByAlpha: ImageVector get() = tablerVector("sort-ascending")
        val Stop: ImageVector get() = tablerVector("player-stop")
        val Visibility: ImageVector get() = tablerVector("eye")
        val ZoomIn: ImageVector get() = tablerVector("zoom-in")
        val ZoomOutMap: ImageVector get() = tablerVector("maximize")
    }
    object Rounded {
        val AccountTree: ImageVector get() = tablerVector("sitemap")
        val Add: ImageVector get() = tablerVector("plus")
        val Animation: ImageVector get() = tablerVector("ripple")
        val AttachFile: ImageVector get() = tablerVector("paperclip")
        val AutoAwesome: ImageVector get() = tablerVector("sparkles")
        val BarChart: ImageVector get() = tablerVector("chart-bar")
        val BookmarkAdd: ImageVector get() = tablerVector("bookmark-plus")
        val BugReport: ImageVector get() = tablerVector("bug")
        val Cancel: ImageVector get() = tablerVector("circle-x")
        val ChatBubbleOutline: ImageVector get() = tablerVector("message-circle")
        val Check: ImageVector get() = tablerVector("check")
        val ChevronRight: ImageVector get() = tablerVector("chevron-right")
        val CleaningServices: ImageVector get() = tablerVector("eraser")
        val Close: ImageVector get() = tablerVector("x")
        val ContentCopy: ImageVector get() = tablerVector("copy")
        val DeleteOutline: ImageVector get() = tablerVector("trash")
        val DeleteSweep: ImageVector get() = tablerVector("trash-x")
        val DisplaySettings: ImageVector get() = tablerVector("settings")
        val Dns: ImageVector get() = tablerVector("database")
        val Download: ImageVector get() = tablerVector("download")
        val Edit: ImageVector get() = tablerVector("pencil")
        val ExpandLess: ImageVector get() = tablerVector("chevron-up")
        val ExpandMore: ImageVector get() = tablerVector("chevron-down")
        val Extension: ImageVector get() = tablerVector("puzzle")
        val FilterList: ImageVector get() = tablerVector("filter")
        val FolderOpen: ImageVector get() = tablerVector("folder-open")
        val GraphicEq: ImageVector get() = tablerVector("waveform")
        val History: ImageVector get() = tablerVector("history")
        val Info: ImageVector get() = tablerVector("info-circle")
        val Keyboard: ImageVector get() = tablerVector("keyboard")
        val KeyboardArrowDown: ImageVector get() = tablerVector("chevron-down")
        val KeyboardArrowUp: ImageVector get() = tablerVector("chevron-up")
        val MoreHoriz: ImageVector get() = tablerVector("dots")
        val MoreVert: ImageVector get() = tablerVector("dots-vertical")
        val Movie: ImageVector get() = tablerVector("movie")
        val Notifications: ImageVector get() = tablerVector("bell")
        val Palette: ImageVector get() = tablerVector("palette")
        val PendingActions: ImageVector get() = tablerVector("hourglass")
        val Photo: ImageVector get() = tablerVector("photo")
        val Refresh: ImageVector get() = tablerVector("refresh")
        val Restore: ImageVector get() = tablerVector("history")
        val Save: ImageVector get() = tablerVector("device-floppy")
        val Science: ImageVector get() = tablerVector("flask")
        val Search: ImageVector get() = tablerVector("search")
        val Settings: ImageVector get() = tablerVector("settings")
        val ShutterSpeed: ImageVector get() = tablerVector("aperture")
        val Stop: ImageVector get() = tablerVector("player-stop")
        val Storefront: ImageVector get() = tablerVector("building-store")
        val Swipe: ImageVector get() = tablerVector("swipe-left")
        val SystemUpdate: ImageVector get() = tablerVector("refresh")
        val TextFields: ImageVector get() = tablerVector("typography")
        val Translate: ImageVector get() = tablerVector("language")
        val Tune: ImageVector get() = tablerVector("adjustments-horizontal")
        val VideoLibrary: ImageVector get() = tablerVector("video")
        val Visibility: ImageVector get() = tablerVector("eye")
        val VisibilityOff: ImageVector get() = tablerVector("eye-off")
        val Wallpaper: ImageVector get() = tablerVector("wallpaper")
        val Warning: ImageVector get() = tablerVector("alert-triangle")
        val Widgets: ImageVector get() = tablerVector("layout-grid")
    }
}
