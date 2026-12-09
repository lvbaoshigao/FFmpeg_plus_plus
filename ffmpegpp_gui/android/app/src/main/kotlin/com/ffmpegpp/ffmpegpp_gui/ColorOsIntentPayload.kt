package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

internal data class ColorOsIntegrationConfig(
    val intentName: String,
    val launcherServiceId: String,
    val fluidCloudServiceId: String,
    val isDebugTemplate: Boolean,
    val legacyIconUrl: String? = null,
) {
    companion object {
        private const val DEBUG_INTENT_NAME = "Example.Progress"
        private const val DEBUG_LAUNCHER_SERVICE_ID = "999800001"
        private const val DEBUG_FLUID_CLOUD_SERVICE_ID = "999900001"

        /** Approved identifiers take precedence even during a debug integration session. */
        fun isProductionConfigured(
            debugBuild: Boolean,
            intentName: String?,
            launcherServiceId: String?,
            fluidCloudServiceId: String?,
        ): Boolean = resolve(debugBuild, intentName, launcherServiceId, fluidCloudServiceId)
            ?.isDebugTemplate == false

        fun resolve(
            debugBuild: Boolean,
            intentName: String?,
            launcherServiceId: String?,
            fluidCloudServiceId: String?,
            legacyIconUrl: String? = null,
        ): ColorOsIntegrationConfig? {
            val values = listOf(intentName, launcherServiceId, fluidCloudServiceId)
                .map { it?.trim().orEmpty() }
            val legacyIcon = legacyIconUrl?.trim()?.takeIf {
                it.startsWith("https://") && it.length <= 2048 && !it.contains(Regex("[\\s\\p{Cntrl}]"))
            }
            val containsSample = values[0] == DEBUG_INTENT_NAME ||
                values[1] == DEBUG_LAUNCHER_SERVICE_ID || values[2] == DEBUG_FLUID_CLOUD_SERVICE_ID
            if (values.none(String::isEmpty) && !containsSample) {
                return ColorOsIntegrationConfig(values[0], values[1], values[2], isDebugTemplate = false, legacyIconUrl = legacyIcon)
            }
            // Example.Progress works only in OPPO's provisioned test environment (doc 13590).
            // Never silently ship the public sample as a production registration.
            return if (debugBuild) ColorOsIntegrationConfig(
                DEBUG_INTENT_NAME, DEBUG_LAUNCHER_SERVICE_ID, DEBUG_FLUID_CLOUD_SERVICE_ID,
                isDebugTemplate = true, legacyIconUrl = legacyIcon,
            ) else null
        }
    }
}

internal data class ColorOsShareResult(
    val success: Boolean,
    val code: String?,
    val message: String?,
)


/** Documented Progress/TASK protocol (OPPO docs 13567 and 13568). */
internal object ColorOsIntentPayload {
    const val PROGRESS_ENTITY_ID = "ffmpegpp_progress"
    const val TEST_ENTITY_ID = "ffmpegpp_progress_test"
    private const val DONE_ENTITY_ID = "ffmpegpp_task_done"
    private const val HIGHLIGHT = "#6EA8FF"
    private const val LIGHT_HIGHLIGHT = "#1D5FBF"

    fun buildProgressIntent(
        config: ColorOsIntegrationConfig,
        filename: String,
        progress: Int,
        actionStatus: Int,
        presentation: XiaomiIslandPresentation? = null,
        entityId: String = PROGRESS_ENTITY_ID,
    ): String {
        if (actionStatus == 2 || presentation?.isTerminal == true) {
            return buildProgressEndIntent(config, entityId)
        }
        val value = presentation ?: XiaomiIslandPresentation.fromProgress(filename, progress)
        val hasProgress = value.progress != null &&
            (value.scene == XiaomiIslandScene.PROCESSING || value.scene == XiaomiIslandScene.FINALIZING)
        // TASK has no "paused" milestone. Its no-progress variant displays the saved
        // percentage/status as text without implying that a paused/queued task is running.
        val start = actionStatus == 0
        val milestoneCode = if (start) { if (hasProgress) 10 else 11 } else { if (hasProgress) 20 else 21 }
        val milestoneText = if (start) "task_start" else "in_progress"
        val title = listOf(value.summaryLabel, value.primaryText).distinct().joinToString(" ")
        val detailTitle = value.title.takeUnless { it == value.filename } ?: value.filename
        val details = listOf(detailTitle, value.secondaryText).filter { it.isNotBlank() }.joinToString(" · ")
        val entity = baseEntity(entityId)
            .put("milestone", JSONObject()
                .put("code", milestoneCode)
                .put("text", milestoneText + if (hasProgress) "" else "_no_progress"))
            .put("capsule", capsuleJson(
                if (value.summaryLabel == value.primaryText) "FFmpeg++ " else value.summaryLabel + " ",
                value.primaryText, config.legacyIconUrl,
            ))
            .put("primary", primaryJson(title, details, value.titleColor, value.highlightColor))
        if (hasProgress) {
            entity.put("secondaryData", JSONObject().put("type", "PROGRESS")
                .put("progress", value.progress!!.coerceIn(0, 100)))
        }
        return baseIntent(config, actionStatus).put("intentEntity", entity).toString()
    }

    fun buildDoneIntent(
        config: ColorOsIntegrationConfig,
        title: String,
        body: String,
        success: Boolean,
    ): String {
        // TASK does not define an arbitrary "failed" milestone. Failures use the
        // ordinary notification; ending a private card must not claim success.
        if (!success) return buildProgressEndIntent(config)
        val entity = baseEntity(DONE_ENTITY_ID)
            .put("milestone", JSONObject().put("code", 30).put("text", "finished"))
            .put("capsule", capsuleJson("FFmpeg++ ", "已完成", config.legacyIconUrl))
            .put("primary", primaryJson(title, body))
        return baseIntent(config, actionStatus = 0).put("intentEntity", entity).toString()
    }

    /** The test entity has its own id, so ending it cannot dismiss real work. */
    fun buildProgressEndIntent(
        config: ColorOsIntegrationConfig,
        entityId: String = PROGRESS_ENTITY_ID,
    ): String = baseIntent(config, actionStatus = 2)
        .put("intentEntity", baseEntity(entityId)).toString()

    /** Retain real provider diagnostics; fractional/malformed codes cannot become success. */
    fun parseShareResult(resultJson: String?): ColorOsShareResult {
        if (resultJson.isNullOrBlank()) {
            return ColorOsShareResult(false, "missing_result", "Provider returned no result")
        }
        return try {
            val result = JSONObject(resultJson)
            val number = (result.opt("code") as? Number)?.toDouble()
            val code = number?.takeIf {
                it.isFinite() && it >= Int.MIN_VALUE && it <= Int.MAX_VALUE && it % 1.0 == 0.0
            }?.toInt()
            if (code == null) {
                ColorOsShareResult(false, "missing_code", "Provider result has no integer code")
            } else {
                val message = result.optString("message", "").takeIf { it.isNotBlank() }
                ColorOsShareResult(code == 0, code.toString(), message)
            }
        } catch (e: Exception) {
            ColorOsShareResult(false, "invalid_response", e.message ?: "Invalid provider response")
        }
    }

    fun baseIntent(config: ColorOsIntegrationConfig, actionStatus: Int): JSONObject = JSONObject()
        .put("intentName", config.intentName)
        .put("identifier", UUID.randomUUID().toString())
        .put("timestamp", System.currentTimeMillis())
        .put("serviceId", JSONObject()
            .put("launcher", config.launcherServiceId)
            .put("fluidCloud", config.fluidCloudServiceId))
        .put("intentAction", JSONObject().put("actionStatus", actionStatus))

    private fun baseEntity(entityId: String): JSONObject = JSONObject()
        .put("entityName", "TASK").put("entityId", entityId)

    private fun capsuleJson(leftText: String, rightText: String, legacyIconUrl: String?): JSONObject = JSONObject()
        .put("leftText", JSONArray().put(JSONObject().put("text", leftText)
            .put("color", LIGHT_HIGHLIGHT).put("darkColor", HIGHLIGHT)))
        .put("rightText", rightText)
        // OS14 requires legacyImg + legacyText. Image URIs must be an actual reachable
        // asset configured by the app owner; no sample placeholder or invented local URI.
        .put("legacyText", leftText + rightText)
        .apply { legacyIconUrl?.let { put("legacyImg", it) } }

    private fun primaryJson(
        title: String,
        content: String,
        color: String = LIGHT_HIGHLIGHT,
        darkColor: String = HIGHLIGHT,
    ): JSONObject = JSONObject()
        .put("title", JSONArray().put(JSONObject().put("text", title)
            .put("color", color).put("darkColor", darkColor)))
        .put("content", content)
}
