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

        // ── 大岛（摘要态）A 区：图文组件 1 ─────────────────────────────────
        //
        // 结构是 imageTextInfoLeft{ type, picInfo, textInfo }，**不是**
        // `miui.focus.paramtextInfo`（那个 key 只出现在《开发指南》的展开态示例里，
        // 摘要态用它会认不出来 → 大岛只剩一个图标）。字段名同理：
        // 摘要态 textInfo 用 `showHighlightColor`，不是 `useHighLight`。
        val aZone = JSONObject()
            .put("type", 1)
            .put("picInfo", picInfo())
            .put(
                "textInfo",
                JSONObject()
                    .put("title", presentation?.summaryLabel ?: title)
                    .put("content", presentation?.filename ?: content)
                    .put("narrowFont", false)
                    .put("showHighlightColor", true),
            )

        val bigArea = JSONObject().put("imageTextInfoLeft", aZone)

        // 大岛 B 区 progressTextInfo = 文字 + 圆环（新版模板库 p117–119）。
        // 展开态底部线性进度在 param_v2.progressInfo，两者不可混用。
        if (pct != null) {
            bigArea.put(
                "progressTextInfo",
                JSONObject()
                    .put(
                        "progressInfo",
                        JSONObject()
                            .put("progress", pct)
                            .put("colorReach", highlight)
                            .put("colorUnReach", "#33FFFFFF")
                            .put("isCCW", false),
                    )
                    .put(
                        "textInfo",
                        JSONObject()
                            .put("title", "$pct%")
                            .put("content", "")
                            .put("showHighlightColor", false),
                    ),
            )
        }

        // ── 小岛（摘要态）：进度用「图标 + 外圈环形进度」───────────────────
        //
        // combinePicInfo 是小岛唯一能表达进度的组件（模板库 4.3）：
        // 图标周围一圈环形进度，会随每次 updatable 更新实时变化。
        // 官方模板库 p111-112：组合图标携带环形进度，不能再并列普通 picInfo。
        // 结构正确不等于 ROM 必然展示环形进度，仍需真机验证权限与模板策略。
        val smallArea = if (pct != null) {
            JSONObject().put(
                "combinePicInfo",
                JSONObject()
                    .put("picInfo", picInfo())
                    .put(
                        "progressInfo",
                        JSONObject()
                            .put("progress", pct)
                            .put("colorReach", highlight)
                            .put("colorUnReach", "#33FFFFFF")
                            .put("isCCW", false),
                    ),
            )
        } else {
            JSONObject().put("picInfo", picInfo())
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
            if (presentation != null) baseInfo.put("subTitle", presentation.summaryLabel)
            presentation?.secondaryText?.takeIf { it.isNotBlank() }?.let {
                baseInfo.put("extraTitle", it)
            }
        } else if (presentation != null && presentation.secondaryText.isNotBlank()) {
            baseInfo.put("content", listOf(presentation.title, presentation.secondaryText).joinToString(" · "))
        }

        val v2 = JSONObject()
            .put("protocol", 1)
            .put("business", business) // 必填：运营场景统计
            .put("updatable", updatable)
            .put("islandFirstFloat", firstFloat) // 首次是否直接展开
            .put("enableFloat", false) // 更新时不再抢焦点
            .put("filterWhenNoPermission", false) // 未获焦点权限时保留普通通知
            .put("timeout", timeoutMin) // 单位 min
            .put("ticker", presentation?.notificationText ?: listOf(frontTitle, content).filter { it.isNotBlank() }.joinToString(" · "))
            .put("aodTitle", presentation?.let { "${it.summaryLabel} ${it.primaryText}" } ?: title)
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
