package com.ffmpegpp.ffmpegpp_gui

/** Scene data stays separate from display copy; neither filenames nor translated text select a style. */
internal enum class XiaomiIslandScene(
    val wireName: String, val label: String, val color: String, val lightColor: String,
) {
    PROCESSING("processing", "处理中", "#6EA8FF", "#1D5FBF"),
    QUEUED("queued", "等待处理", "#FFD078", "#855600"),
    PAUSED("paused", "已暂停", "#FFD078", "#855600"),
    FINALIZING("finalizing", "正在收尾", "#6EA8FF", "#1D5FBF"),
    COMPLETED("completed", "已完成", "#69D7A0", "#16704A"),
    FAILED("failed", "处理失败", "#FF8A8F", "#B52636"),
    CANCELLED("cancelled", "已取消", "#B8C0CC", "#526173");

    val isTerminal: Boolean
        get() = this == COMPLETED || this == FAILED || this == CANCELLED

    companion object {
        fun fromWire(value: String?): XiaomiIslandScene =
            entries.firstOrNull { it.wireName == value } ?: PROCESSING
    }
}

/** Values consumed by both the system notification fallback and Xiaomi's native templates. */
internal data class XiaomiIslandPresentation(
    val scene: XiaomiIslandScene,
    val filename: String,
    val title: String,
    val primaryText: String,
    val secondaryText: String,
    val progress: Int?,
) {
    val highlightColor: String get() = scene.color
    val titleColor: String get() = scene.lightColor
    val summaryLabel: String get() = scene.label
    val isTerminal: Boolean get() = scene.isTerminal
    val notificationText: String
        get() = listOf(summaryLabel, primaryText, secondaryText)
            .filter { it.isNotBlank() }.distinct().joinToString(" · ")

    companion object {
        fun fromProgress(
            filename: String,
            progress: Int,
            scene: String? = null,
            title: String? = null,
            primaryText: String? = null,
            secondaryText: String? = null,
            indeterminate: Boolean = false,
            queueCount: Int = 0,
        ): XiaomiIslandPresentation {
            val state = XiaomiIslandScene.fromWire(scene)
            val name = clean(filename.substringAfterLast('/').substringAfterLast('\\'), 64)
                .ifBlank { "FFmpeg++" }
            // A failed/cancelled/completed task is not an ongoing progress operation.
            // Waiting and unknown-duration operations must never advertise a made-up 0% bar.
            val pct = when {
                state.isTerminal || state == XiaomiIslandScene.QUEUED -> null
                state == XiaomiIslandScene.FINALIZING -> 100
                indeterminate -> null
                else -> progress.coerceIn(0, 100)
            }
            val primary = clean(primaryText.orEmpty(), 24).ifBlank {
                when (state) {
                    XiaomiIslandScene.QUEUED -> "${queueCount.coerceAtLeast(1)} 项"
                    XiaomiIslandScene.COMPLETED -> "已完成"
                    XiaomiIslandScene.FAILED -> "处理失败"
                    XiaomiIslandScene.CANCELLED -> "已取消"
                    XiaomiIslandScene.PAUSED -> pct?.let { "$it%" } ?: "已暂停"
                    XiaomiIslandScene.FINALIZING -> "100%"
                    XiaomiIslandScene.PROCESSING -> pct?.let { "$it%" } ?: "处理中"
                }
            }
            return XiaomiIslandPresentation(
                scene = state,
                filename = name,
                title = clean(title.orEmpty(), 80).ifBlank { name },
                primaryText = primary,
                // A paused operation has no live speed or ETA. Do not retain stale estimates.
                secondaryText = if (state == XiaomiIslandScene.PAUSED) "进度已保留"
                    else clean(secondaryText.orEmpty(), 60),
                progress = pct,
            )
        }

        fun fromCompletion(title: String, body: String, success: Boolean): XiaomiIslandPresentation =
            fromProgress(
                filename = title,
                progress = if (success) 100 else 0,
                scene = if (success) "completed" else "failed",
                title = body.ifBlank { title },
                primaryText = if (success) "已完成" else "处理失败",
                secondaryText = "点击返回 FFmpeg++",
            )

        /** Keep control characters out of the one-line template without splitting surrogate pairs. */
        private fun clean(value: String, maxCodePoints: Int): String {
            val text = value.replace(Regex("[\\p{Cntrl}\\s]+"), " ").trim()
            if (text.codePointCount(0, text.length) <= maxCodePoints) return text
            return text.substring(0, text.offsetByCodePoints(0, maxCodePoints - 1)) + "…"
        }
    }
}
