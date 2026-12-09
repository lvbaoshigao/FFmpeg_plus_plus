package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** Regression coverage for the documented TASK contract, not a successful on-device rendering claim. */
class ColorOsIntentPayloadTest {
    private val demo = ColorOsIntegrationConfig.resolve(true, "", "", "")!!

    @Test fun taskCreationUsesTheOfficialStartMilestone() {
        val json = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", 42, 0))
        val entity = json.getJSONObject("intentEntity")
        assertEquals("TASK", entity.getString("entityName"))
        assertEquals(10, entity.getJSONObject("milestone").getInt("code"))
        assertEquals("task_start", entity.getJSONObject("milestone").getString("text"))
        assertEquals(42, entity.getJSONObject("secondaryData").getInt("progress"))
    }

    @Test fun taskUpdateUsesTheOfficialRunningMilestone() {
        val entity = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", 65, 1))
            .getJSONObject("intentEntity")
        assertEquals(20, entity.getJSONObject("milestone").getInt("code"))
        assertEquals("in_progress", entity.getJSONObject("milestone").getString("text"))
    }

    @Test fun completedTaskUsesTheOfficialFinishedMilestone() {
        val entity = JSONObject(ColorOsIntentPayload.buildDoneIntent(demo, "处理完成", "clip.mp4", true))
            .getJSONObject("intentEntity")
        assertEquals(30, entity.getJSONObject("milestone").getInt("code"))
        assertEquals("finished", entity.getJSONObject("milestone").getString("text"))
    }

    @Test fun fullyConfiguredDebugBuildUsesItsApprovedProductionIdentifiers() {
        val config = ColorOsIntegrationConfig.resolve(true, "App.Transcode", "123456", "654321")!!
        assertFalse(config.isDebugTemplate)
        assertEquals("App.Transcode", config.intentName)
        assertTrue(ColorOsIntegrationConfig.isProductionConfigured(true, "App.Transcode", "123456", "654321"))
    }

    @Test fun releaseNeverTreatsThePublicSampleAsAProductionRegistration() {
        assertNull(ColorOsIntegrationConfig.resolve(false, "Example.Progress", "999800001", "999900001"))
        assertNull(ColorOsIntegrationConfig.resolve(false, "App.Transcode", "", "654321"))
        assertNull(ColorOsIntegrationConfig.resolve(false, "", "", ""))
        assertTrue(demo.isDebugTemplate)
    }

    @Test fun invalidResultCodesCannotBeRoundedIntoSuccess() {
        assertFalse(ColorOsIntentPayload.parseShareResult("{\"code\":0.5}").success)
        assertFalse(ColorOsIntentPayload.parseShareResult("{\"message\":\"ok\"}").success)
        assertFalse(ColorOsIntentPayload.parseShareResult("not json").success)
        assertFalse(ColorOsIntentPayload.parseShareResult(null).success)
        val denied = ColorOsIntentPayload.parseShareResult("{\"code\":10101001,\"message\":\"Permission Denied\"}")
        assertFalse(denied.success)
        assertEquals("10101001", denied.code)
        assertEquals("Permission Denied", denied.message)
        assertTrue(ColorOsIntentPayload.parseShareResult("{\"code\":0}").success)
    }

    @Test fun unknownAndPausedWorkUseTheDocumentedNoProgressMilestones() {
        for (scene in listOf("queued", "paused", "processing")) {
            val value = XiaomiIslandPresentation.fromProgress("clip.mp4", 0, scene = scene, indeterminate = true)
            val start = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", 0, 0, value))
                .getJSONObject("intentEntity")
            val update = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", 0, 1, value))
                .getJSONObject("intentEntity")
            assertEquals(11, start.getJSONObject("milestone").getInt("code"))
            assertEquals("task_start_no_progress", start.getJSONObject("milestone").getString("text"))
            assertEquals(21, update.getJSONObject("milestone").getInt("code"))
            assertFalse(start.has("secondaryData"))
        }
    }

    @Test fun stoppingTheSampleCannotStopTheRealTaskEntity() {
        val sample = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "sample.mp4", 42, 0,
            entityId = ColorOsIntentPayload.TEST_ENTITY_ID))
        val sampleEnd = JSONObject(ColorOsIntentPayload.buildProgressEndIntent(demo, ColorOsIntentPayload.TEST_ENTITY_ID))
        val realEnd = JSONObject(ColorOsIntentPayload.buildProgressEndIntent(demo))
        assertEquals(sample.getJSONObject("intentEntity").getString("entityId"), sampleEnd.getJSONObject("intentEntity").getString("entityId"))
        assertNotEquals(sampleEnd.getJSONObject("intentEntity").getString("entityId"), realEnd.getJSONObject("intentEntity").getString("entityId"))
    }

    @Test fun os14UsesRealConfiguredImageAndLegacyText() {
        val config = ColorOsIntegrationConfig.resolve(true, "", "", "", "https://cdn.example.org/icon.png")!!
        val capsule = JSONObject(ColorOsIntentPayload.buildProgressIntent(config, "clip.mp4", 42, 0))
            .getJSONObject("intentEntity").getJSONObject("capsule")
        assertEquals("https://cdn.example.org/icon.png", capsule.getString("legacyImg"))
        assertTrue(capsule.getString("legacyText").contains("42%"))
        val unsafe = ColorOsIntegrationConfig.resolve(true, "", "", "", "content://private/icon")!!
        assertNull(unsafe.legacyIconUrl)
    }

    @Test fun taskStageIsPreservedAndUnknownStatusIsNotDuplicated() {
        val staged = XiaomiIslandPresentation.fromProgress("clip.mp4", 42,
            title = "正在处理 · 步骤 2/3 · clip.mp4", secondaryText = "2.1x · 剩余 00:48")
        val primary = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", 42, 0, staged))
            .getJSONObject("intentEntity").getJSONObject("primary")
        assertTrue(primary.getString("content").contains("步骤 2/3"))
        val unknown = XiaomiIslandPresentation.fromProgress("clip.mp4", 0, indeterminate = true)
        val title = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", 0, 0, unknown))
            .getJSONObject("intentEntity").getJSONObject("primary").getJSONArray("title").getJSONObject(0)
            .getString("text")
        assertEquals("处理中", title)
    }

    @Test fun failedTaskNeverClaimsACompletedMilestone() {
        val failed = JSONObject(ColorOsIntentPayload.buildDoneIntent(demo, "失败", "clip.mp4", false))
        assertEquals(2, failed.getJSONObject("intentAction").getInt("actionStatus"))
        assertFalse(failed.getJSONObject("intentEntity").has("milestone"))
    }

    @Test fun updatesClampPercentAndDestroyUsesTheSameEntityIdentity() {
        val start = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", -5, 0))
        val update = JSONObject(ColorOsIntentPayload.buildProgressIntent(demo, "clip.mp4", 999, 1))
        val end = JSONObject(ColorOsIntentPayload.buildProgressEndIntent(demo))
        assertEquals(0, start.getJSONObject("intentEntity").getJSONObject("secondaryData").getInt("progress"))
        assertEquals(100, update.getJSONObject("intentEntity").getJSONObject("secondaryData").getInt("progress"))
        assertEquals(2, end.getJSONObject("intentAction").getInt("actionStatus"))
        assertEquals(start.getJSONObject("intentEntity").getString("entityId"), end.getJSONObject("intentEntity").getString("entityId"))
    }
}
