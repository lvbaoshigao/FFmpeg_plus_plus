package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONObject

/** JSON-only builder shared by production notifications and JVM regression tests. */
internal object XiaomiIslandPayload {
    private const val HIGHLIGHT = "#6EA8FF"
    private const val MAX_PAYLOAD_BYTES = 3072 // Official FAQ pId=2146, UTF-8 bytes, not chars.

    fun isWithinBudget(payload: String): Boolean = payload.toByteArray(Charsets.UTF_8).size <= MAX_PAYLOAD_BYTES

    fun build(
        business: String,
        frontTitle: String,
        title: String,
        content: String,
        iconKey: String,
        updatable: Boolean,
        dismissIsland: Boolean,
        islandTimeoutSec: Int,
        timeoutMin: Int,
        firstFloat: Boolean,
        progress: Int? = null,
        presentation: XiaomiIslandPresentation? = null,
    ): String {
        fun picInfo(): JSONObject = JSONObject().put("type", 1).put("pic", iconKey)

        val pct = when {
            presentation == null -> progress?.coerceIn(0, 100)
            presentation.isTerminal || presentation.scene == XiaomiIslandScene.QUEUED -> null
            presentation.scene == XiaomiIslandScene.FINALIZING -> 100
            else -> presentation.progress?.coerceIn(0, 100)
        }
        val highlight = presentation?.highlightColor ?: HIGHLIGHT

        // HyperOS summary template 5 (pId=2143). Each side fits about four Chinese
        // characters. Keep the filename and telemetry on the expanded card only.
        val status = presentation?.summaryLabel ?: frontTitle.ifBlank { title }
        fun text(value: String, emphasized: Boolean) = JSONObject()
            .put("title", value)
            .put("narrowFont", !emphasized)
            .put("showHighlightColor", emphasized)
        fun ring(percent: Int) = JSONObject()
            .put("progress", percent)
            .put("colorReach", highlight)
            .put("colorUnReach", "#33FFFFFF")
            .put("isCCW", true) // 12 o'clock

        val left = JSONObject().put("type", 1).put("picInfo", picInfo())
            .put("textInfo", text(status, true))
        val bigArea = JSONObject().put("imageTextInfoLeft", left)
        val smallArea = JSONObject()
        if (pct != null) {
            bigArea.put("progressTextInfo", JSONObject()
                .put("progressInfo", ring(pct))
                .put("textInfo", text("$pct%", false)))
            smallArea.put("combinePicInfo", JSONObject()
                .put("picInfo", picInfo()).put("progressInfo", ring(pct)))
        } else {
            // Template 1 leaves B empty. Do not synthesize a ring for unknown duration.
            smallArea.put("picInfo", picInfo())
        }

        val island = JSONObject()
            .put("islandProperty", 1) // 1 = 信息展示为主
            .put("islandTimeout", islandTimeoutSec)
            .put("dismissIsland", dismissIsland)
            .put("highlightColor", highlight)
            .put("bigIslandArea", bigArea)
            .put("smallIslandArea", smallArea)

        // 展开态模板 5：文本组件 1 + 识别图形组件 1 + 进度组件 2。
        // pId=2142 / 模板库 20260129：title 是下方主值，content 是上方副文本。
        // 不使用自定义 RemoteViews；形状、字体、间距均由 HyperOS 原生模板绘制。
        // Without determinate progress use official template 2, not an unlisted
        // template-5/component combination. Waiting/preparing/results do not invent a bar.
        val baseInfo = JSONObject()
            .put("type", if (pct != null) 1 else 2)
            .put("title", presentation?.primaryText ?: title)
            .put("content", presentation?.title ?: content)
            .put("colorTitle", presentation?.titleColor ?: "#1D5FBF")
            .put("colorTitleDark", highlight)
        if (pct != null) {
            if (presentation != null) baseInfo.put("subTitle", status).put("showDivider", true)
            presentation?.secondaryText?.takeIf { it.isNotBlank() }?.let {
                baseInfo.put("extraTitle", it).put("showContentDivider", true)
            }
        } else if (presentation != null && presentation.secondaryText.isNotBlank()) {
            baseInfo.put("content", listOf(presentation.title, presentation.secondaryText).joinToString(" · "))
        }

        // AOD and the status bar stay concise even for unknown progress and results.
        val summary = listOfNotNull(status, pct?.let { "$it%" }).distinct().joinToString(" ")
        val v2 = JSONObject()
            .put("protocol", 1)
            .put("business", business) // 必填：运营场景统计
            .put("updatable", updatable)
            .put("islandFirstFloat", firstFloat) // 首次是否直接展开
            .put("enableFloat", false) // 更新时不再抢焦点
            .put("filterWhenNoPermission", false) // 未获焦点权限时保留普通通知
            .put("timeout", timeoutMin) // 单位 min
            .put("ticker", summary)
            .put("tickerPic", iconKey)
            .put("tickerPicDark", iconKey)
            .put("aodTitle", summary)
            .put("aodPic", iconKey)
            .put("param_island", island)
            .put("baseInfo", baseInfo)
            // Explicit light/dark registered keys avoid ROM-dependent default-icon behavior.
            .put("picInfo", picInfo().put("picDark", iconKey))

        // Xiaomi template library (2026-01-29), p48: expanded progress component 2.
        // Do not add it to non-progress completion notifications.
        if (pct != null) {
            v2.put("progressInfo", JSONObject()
                .put("progress", pct)
                .put("colorProgress", presentation?.titleColor ?: "#1D5FBF")
                .put("colorProgressEnd", highlight))
        }
        return JSONObject().put("param_v2", v2).toString()
    }
}
