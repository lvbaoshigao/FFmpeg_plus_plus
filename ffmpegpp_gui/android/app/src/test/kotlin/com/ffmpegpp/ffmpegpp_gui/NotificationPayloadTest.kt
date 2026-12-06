package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class NotificationPayloadTest {
    private val oppoDebug = ColorOsIntegrationConfig.resolve(true, null, null, null)!!

    private fun xiaomi(progress: Int?) = JSONObject(XiaomiIslandPayload.build(
        "transcode", "FFmpeg++", "sample.mp4", "Processing", "miui.land.pic_task",
        true, false, 60, 5, false, progress,
    )).getJSONObject("param_v2")

    @Test fun expandedProgressIsPresentAndClamped() {
        for (input in listOf(-7, 0, 42, 100, 128)) {
            val v2 = xiaomi(input)
            val bar = v2.getJSONObject("progressInfo")
            assertEquals(input.coerceIn(0, 100), bar.getInt("progress"))
            assertEquals("#6EA8FF", bar.getString("colorProgress"))
            assertEquals("#6EA8FF", bar.getString("colorProgressEnd"))
        }
    }

    @Test fun collapsedAndBigIslandUseSameProgressWithoutCompetingIconComponent() {
        for (input in listOf(-1, 0, 37, 100, 101)) {
            val island = xiaomi(input).getJSONObject("param_island")
            val small = island.getJSONObject("smallIslandArea")
            assertFalse(small.has("picInfo"))
            assertEquals(1, small.length())
            val combined = small.getJSONObject("combinePicInfo")
            assertFalse(combined.has("type"))
            assertEquals(1, combined.getJSONObject("picInfo").getInt("type"))
            assertEquals("miui.land.pic_task", combined.getJSONObject("picInfo").getString("pic"))
            val ring = combined.getJSONObject("progressInfo")
            assertEquals(input.coerceIn(0, 100), ring.getInt("progress"))
            assertTrue(ring.getString("colorReach").isNotEmpty())
            assertTrue(ring.getString("colorUnReach").isNotEmpty())
            assertFalse(ring.getBoolean("isCCW"))
            assertEquals(input.coerceIn(0, 100), island.getJSONObject("bigIslandArea")
                .getJSONObject("progressTextInfo").getJSONObject("progressInfo").getInt("progress"))
        }
    }

    @Test fun nonProgressNotificationDoesNotFabricateProgress() {
        val v2 = xiaomi(null)
        assertFalse(v2.has("progressInfo"))
        val text = v2.getJSONObject("baseInfo")
        assertEquals(2, text.getInt("type"))
        assertFalse(text.has("extraTitle"))
        val island = v2.getJSONObject("param_island")
        assertTrue(island.getJSONObject("smallIslandArea").has("picInfo"))
        assertFalse(island.getJSONObject("bigIslandArea").has("progressTextInfo"))
    }

    private fun xiaomi(presentation: XiaomiIslandPresentation, legacyProgress: Int? = 91) =
        JSONObject(xiaomiPayload(presentation, legacyProgress)).getJSONObject("param_v2")

    private fun xiaomiPayload(presentation: XiaomiIslandPresentation, legacyProgress: Int? = 91) =
        XiaomiIslandPayload.build(
            business = "transcode",
            frontTitle = "Legacy front title",
            title = "Legacy title",
            content = "Legacy content",
            iconKey = "miui.land.pic_task",
            updatable = true,
            dismissIsland = false,
            islandTimeoutSec = 60,
            timeoutMin = 5,
            firstFloat = false,
            progress = legacyProgress,
            presentation = presentation,
        )

    @Test fun legacyCallUsesTemplateFiveNativeComponentsWithoutChangingItsCopy() {
        val v2 = xiaomi(42)
        val text = v2.getJSONObject("baseInfo")
        assertEquals(1, text.getInt("type"))
        assertEquals("sample.mp4", text.getString("title"))
        assertEquals("Processing", text.getString("content"))
        assertEquals("#1D5FBF", text.getString("colorTitle"))
        assertEquals("#6EA8FF", text.getString("colorTitleDark"))
        assertFalse(text.has("extraTitle"))
        val icon = v2.getJSONObject("picInfo")
        assertEquals(1, icon.getInt("type"))
        assertEquals("miui.land.pic_task", icon.getString("pic"))
        assertEquals("miui.land.pic_task", icon.getString("picDark"))
        assertEquals(3, icon.length())
    }

    @Test fun templateFivePlacesPrimarySecondaryAndFilenameInTheirOwnFields() {
        val presentation = XiaomiIslandPresentation.fromProgress(
            filename = "/storage/影片 sample.mp4",
            progress = 42,
            title = "正在转换影片",
            primaryText = "42%",
            secondaryText = "2.5x · 剩余 12 秒",
        )
        val v2 = xiaomi(presentation)
        val text = v2.getJSONObject("baseInfo")
        assertEquals(1, text.getInt("type"))
        assertEquals("42%", text.getString("title"))
        assertEquals("正在转换影片", text.getString("content"))
        assertEquals("2.5x · 剩余 12 秒", text.getString("extraTitle"))
        assertEquals(1, v2.getJSONObject("picInfo").getInt("type"))
        assertEquals("miui.land.pic_task", v2.getJSONObject("picInfo").getString("pic"))
        assertEquals("miui.land.pic_task", v2.getJSONObject("picInfo").getString("picDark"))
        assertEquals("处理中", text.getString("subTitle"))
        assertEquals("处理中 · 42% · 2.5x · 剩余 12 秒", v2.getString("ticker"))
        assertEquals("处理中 42%", v2.getString("aodTitle"))

        val summary = v2.getJSONObject("param_island").getJSONObject("bigIslandArea")
            .getJSONObject("imageTextInfoLeft")
        assertEquals(1, summary.getInt("type"))
        assertEquals("miui.land.pic_task", summary.getJSONObject("picInfo").getString("pic"))
        val summaryText = summary.getJSONObject("textInfo")
        assertFalse(summaryText.has("frontTitle"))
        assertEquals("处理中", summaryText.getString("title"))
        assertEquals("影片 sample.mp4", summaryText.getString("content"))
        assertTrue(summaryText.getBoolean("showHighlightColor"))
        assertFalse(summaryText.has("useHighLight"))
    }

    @Test fun everySceneUsesTheSamePaletteAndProgressInExpandedSmallAndBigIslands() {
        val scenes = listOf(
            Triple("processing", "#6EA8FF", 37),
            Triple("queued", "#FFD078", null),
            Triple("paused", "#FFD078", 37),
            Triple("finalizing", "#6EA8FF", 100),
            Triple("completed", "#69D7A0", null),
            Triple("failed", "#FF8A8F", null),
            Triple("cancelled", "#B8C0CC", null),
        )
        for ((scene, color, expectedProgress) in scenes) {
            val presentation = XiaomiIslandPresentation.fromProgress("sample.mp4", 37, scene = scene)
            val v2 = xiaomi(presentation)
            val text = v2.getJSONObject("baseInfo")
            val island = v2.getJSONObject("param_island")
            assertEquals(scene, presentation.titleColor, text.getString("colorTitle"))
            assertEquals(scene, color, text.getString("colorTitleDark"))
            assertEquals(scene, color, island.getString("highlightColor"))
            val small = island.getJSONObject("smallIslandArea")
            val big = island.getJSONObject("bigIslandArea")
            assertFalse(scene, big.has("progressInfo"))
            val summary = big.getJSONObject("imageTextInfoLeft").getJSONObject("textInfo")
            assertEquals(scene, presentation.summaryLabel, summary.getString("title"))
            assertEquals(scene, "sample.mp4", summary.getString("content"))
            if (expectedProgress == null) {
                assertEquals(scene, 2, text.getInt("type"))
                assertFalse(scene, text.has("extraTitle"))
                assertFalse(scene, text.has("subTitle"))
                assertFalse(scene, v2.has("progressInfo"))
                assertFalse(scene, small.has("combinePicInfo"))
                assertEquals(scene, 1, small.length())
                assertEquals(scene, "miui.land.pic_task", small.getJSONObject("picInfo").getString("pic"))
                assertFalse(scene, big.has("progressTextInfo"))
            } else {
                assertEquals(scene, 1, text.getInt("type"))
                assertEquals(scene, presentation.summaryLabel, text.getString("subTitle"))
                val expanded = v2.getJSONObject("progressInfo")
                assertEquals(scene, expectedProgress, expanded.getInt("progress"))
                assertEquals(scene, color, expanded.getString("colorProgress"))
                assertEquals(scene, color, expanded.getString("colorProgressEnd"))
                assertFalse(scene, small.has("picInfo"))
                assertEquals(scene, 1, small.length())
                val combined = small.getJSONObject("combinePicInfo")
                assertFalse(scene, combined.has("type"))
                assertEquals(scene, "miui.land.pic_task", combined.getJSONObject("picInfo").getString("pic"))
                val ring = combined.getJSONObject("progressInfo")
                assertEquals(scene, expectedProgress, ring.getInt("progress"))
                assertEquals(scene, color, ring.getString("colorReach"))
                assertEquals(scene, "#33FFFFFF", ring.getString("colorUnReach"))
                assertFalse(scene, ring.getBoolean("isCCW"))
                val progressText = big.getJSONObject("progressTextInfo")
                assertEquals(scene, expectedProgress, progressText.getJSONObject("progressInfo").getInt("progress"))
                assertEquals(scene, color, progressText.getJSONObject("progressInfo").getString("colorReach"))
                assertEquals(scene, "$expectedProgress%", progressText.getJSONObject("textInfo").getString("title"))
                assertFalse(scene, progressText.getJSONObject("textInfo").has("frontTitle"))
            }
        }
    }

    @Test fun presentationProgressWinsOverTheLegacyArgumentIncludingUnknownProgress() {
        val known = XiaomiIslandPresentation.fromProgress("sample.mp4", 23)
        assertEquals(23, xiaomi(known, legacyProgress = 99).getJSONObject("progressInfo").getInt("progress"))
        assertEquals(23, xiaomi(known, legacyProgress = null).getJSONObject("progressInfo").getInt("progress"))
        for (scene in listOf("processing", "paused")) {
            val unknown = XiaomiIslandPresentation.fromProgress(
                "sample.mp4", 55, scene = scene, indeterminate = true,
            )
            val v2 = xiaomi(unknown, legacyProgress = 99)
            val island = v2.getJSONObject("param_island")
            assertFalse(scene, v2.has("progressInfo"))
            assertFalse(scene, island.getJSONObject("bigIslandArea").has("progressTextInfo"))
            assertFalse(scene, island.getJSONObject("smallIslandArea").has("combinePicInfo"))
        }
    }

    @Test fun blankSupplementaryCopyDoesNotEmitAnEmptyExtraTitle() {
        val presentation = XiaomiIslandPresentation.fromProgress("sample.mp4", 42, secondaryText = " \n\t ")
        assertFalse(xiaomi(presentation).getJSONObject("baseInfo").has("extraTitle"))
    }

    @Test fun completionNotificationsUseTerminalColorsAndDoNotInventProgress() {
        for ((success, scene, color) in listOf(
            Triple(true, "已完成", "#69D7A0"),
            Triple(false, "处理失败", "#FF8A8F"),
        )) {
            val presentation = XiaomiIslandPresentation.fromCompletion("任务结束", "sample.mp4", success)
            val v2 = xiaomi(presentation)
            val text = v2.getJSONObject("baseInfo")
            assertEquals(scene, text.getString("title"))
            val expectedAction = "点击返回 FFmpeg++"
            assertEquals("sample.mp4 · $expectedAction", text.getString("content"))
            assertEquals(2, text.getInt("type"))
            assertFalse(text.has("extraTitle"))
            assertEquals(if (success) "#16704A" else "#B52636", text.getString("colorTitle"))
            assertEquals(color, text.getString("colorTitleDark"))
            assertFalse(v2.has("progressInfo"))
            assertFalse(v2.getJSONObject("param_island").getJSONObject("smallIslandArea").has("combinePicInfo"))
        }
    }

    @Test fun scenePresentationKeepsNotificationEnvelopeFlagsAndTimeouts() {
        val v2 = JSONObject(XiaomiIslandPayload.build(
            "business-id", "front", "title", "content", "icon-key",
            false, true, 17, 3, true, 82,
            XiaomiIslandPresentation.fromProgress("sample.mp4", 12, scene = "paused"),
        )).getJSONObject("param_v2")
        assertEquals(1, v2.getInt("protocol"))
        assertEquals("business-id", v2.getString("business"))
        assertFalse(v2.getBoolean("updatable"))
        assertTrue(v2.getBoolean("islandFirstFloat"))
        assertFalse(v2.getBoolean("enableFloat"))
        assertEquals(3, v2.getInt("timeout"))
        val island = v2.getJSONObject("param_island")
        assertEquals(1, island.getInt("islandProperty"))
        assertEquals(17, island.getInt("islandTimeout"))
        assertTrue(island.getBoolean("dismissIsland"))
    }

    @Test fun builderDefendsAgainstUnclampedDirectPresentationCopies() {
        val baseline = XiaomiIslandPresentation.fromProgress("sample.mp4", 42)
        for (scene in listOf(XiaomiIslandScene.PROCESSING, XiaomiIslandScene.PAUSED)) {
            for (input in listOf(Int.MIN_VALUE, -1, 0, 100, 101, Int.MAX_VALUE)) {
                val v2 = xiaomi(baseline.copy(scene = scene, progress = input))
                val expected = input.coerceIn(0, 100)
                val island = v2.getJSONObject("param_island")
                assertEquals(expected, v2.getJSONObject("progressInfo").getInt("progress"))
                assertEquals(expected, island.getJSONObject("smallIslandArea")
                    .getJSONObject("combinePicInfo").getJSONObject("progressInfo").getInt("progress"))
                assertEquals(expected, island.getJSONObject("bigIslandArea")
                    .getJSONObject("progressTextInfo").getJSONObject("progressInfo").getInt("progress"))
            }
        }
        for (scene in listOf(
            XiaomiIslandScene.QUEUED, XiaomiIslandScene.COMPLETED,
            XiaomiIslandScene.FAILED, XiaomiIslandScene.CANCELLED,
        )) {
            val v2 = xiaomi(baseline.copy(scene = scene, progress = 42))
            val island = v2.getJSONObject("param_island")
            assertEquals(2, v2.getJSONObject("baseInfo").getInt("type"))
            assertFalse(v2.has("progressInfo"))
            assertFalse(island.getJSONObject("smallIslandArea").has("combinePicInfo"))
            assertFalse(island.getJSONObject("bigIslandArea").has("progressTextInfo"))
        }
        val finalizing = xiaomi(baseline.copy(scene = XiaomiIslandScene.FINALIZING, progress = null))
        assertEquals(100, finalizing.getJSONObject("progressInfo").getInt("progress"))
    }

    @Test fun payloadBudgetCountsUtf8BytesAtTheExactBoundary() {
        val exactlyAtBudget = listOf(
            "a".repeat(3072),
            "界".repeat(1024),
            "🎬".repeat(768),
            "界".repeat(341) + "🎬".repeat(512) + "a",
        )
        for (payload in exactlyAtBudget) {
            assertEquals(3072, payload.toByteArray(Charsets.UTF_8).size)
            assertTrue(XiaomiIslandPayload.isWithinBudget(payload))
            val withoutLastCodePoint = payload.substring(0, payload.offsetByCodePoints(payload.length, -1))
            assertTrue(XiaomiIslandPayload.isWithinBudget(withoutLastCodePoint))
            assertFalse(XiaomiIslandPayload.isWithinBudget(payload + "a"))
        }
        assertTrue(XiaomiIslandPayload.isWithinBudget(""))
        assertTrue(XiaomiIslandPayload.isWithinBudget("a".repeat(3071)))
        assertFalse(XiaomiIslandPayload.isWithinBudget("界".repeat(1025)))
        assertFalse(XiaomiIslandPayload.isWithinBudget("🎬".repeat(769)))
    }

    @Test fun boundedFactoryCopyKeepsEverySceneBelowTheFocusPayloadBudget() {
        var largestBytes = 0
        for (scene in XiaomiIslandScene.entries) {
            for (token in listOf("界", "🎬", "\\\"")) {
                val presentation = XiaomiIslandPresentation.fromProgress(
                    filename = token.repeat(200) + ".mp4",
                    progress = 42,
                    scene = scene.wireName,
                    title = token.repeat(200),
                    primaryText = token.repeat(200),
                    secondaryText = token.repeat(200),
                )
                val payload = xiaomiPayload(presentation)
                val bytes = payload.toByteArray(Charsets.UTF_8).size
                largestBytes = maxOf(largestBytes, bytes)
                assertTrue("scene=$scene token=$token bytes=$bytes", XiaomiIslandPayload.isWithinBudget(payload))
                JSONObject(payload).getJSONObject("param_v2")
            }
        }
        println("Largest bounded factory payload: $largestBytes UTF-8 bytes (budget 3072)")
    }

    @Test fun oppoDebugIntentMatchesOfficialDebugServiceIds() {
        val payload = JSONObject(ColorOsIntentPayload.buildProgressIntent(oppoDebug, "sample.mp4", 42, 0))
        assertEquals("Example.Progress", payload.getString("intentName"))
        assertEquals("999900001", payload.getJSONObject("serviceId").getString("fluidCloud"))
        assertEquals("999800001", payload.getJSONObject("serviceId").getString("launcher"))
    }

    @Test fun oppoProgressAndCapsuleAlwaysAgreeAndAreClamped() {
        for (input in listOf(-4, 0, 42, 100, 200)) {
            val entity = JSONObject(ColorOsIntentPayload.buildProgressIntent(oppoDebug, "sample.mp4", input, 1))
                .getJSONObject("intentEntity")
            val secondary = entity.getJSONObject("secondaryData")
            assertEquals("PROGRESS", secondary.getString("type"))
            assertEquals(input.coerceIn(0, 100), secondary.getInt("progress"))
            assertEquals("${input.coerceIn(0, 100)}%", entity.getJSONObject("capsule").getString("rightText"))
        }
    }

    @Test fun oppoCreateRefreshAndEndKeepEntityIdentity() {
        val created = JSONObject(ColorOsIntentPayload.buildProgressIntent(oppoDebug, "first.mp4", 10, 0))
        val refreshed = JSONObject(ColorOsIntentPayload.buildProgressIntent(oppoDebug, "next.mp4", 50, 1))
        val ended = JSONObject(ColorOsIntentPayload.buildProgressEndIntent(oppoDebug))
        for ((payload, action) in listOf(created to 0, refreshed to 1, ended to 2)) {
            assertEquals(action, payload.getJSONObject("intentAction").getInt("actionStatus"))
            assertEquals("ffmpegpp_progress", payload.getJSONObject("intentEntity").getString("entityId"))
        }
        assertFalse(ended.getJSONObject("intentEntity").has("secondaryData"))
        assertNotEquals(created.getString("identifier"), refreshed.getString("identifier"))
    }

    @Test fun releaseConfigurationRequiresEveryOPPOIssuedValue() {
        assertNull(ColorOsIntegrationConfig.resolve(false, null, null, null))
        assertNull(ColorOsIntegrationConfig.resolve(false, "FFmpeg.Progress", null, "cloud-id"))
        assertNull(ColorOsIntegrationConfig.resolve(false, "FFmpeg.Progress", " ", "cloud-id"))
        val configured = ColorOsIntegrationConfig.resolve(
            false, "FFmpeg.Progress", "approved-launcher-id", "approved-fluid-cloud-id",
        )
        assertNotNull(configured)
        assertFalse(configured!!.isDebugTemplate)
        assertTrue(ColorOsIntegrationConfig.isProductionConfigured(
            false, "FFmpeg.Progress", "approved-launcher-id", "approved-fluid-cloud-id",
        ))
        assertFalse(ColorOsIntegrationConfig.isProductionConfigured(
            true, "FFmpeg.Progress", "approved-launcher-id", "approved-fluid-cloud-id",
        ))
    }

    @Test fun productionPayloadUsesConfiguredValuesAndNeverSampleIDs() {
        val configured = ColorOsIntegrationConfig.resolve(
            false, "FFmpeg.Progress", "approved-launcher-id", "approved-fluid-cloud-id",
        )!!
        val payload = JSONObject(
            ColorOsIntentPayload.buildProgressIntent(configured, "sample.mp4", 42, 0),
        )
        assertEquals("FFmpeg.Progress", payload.getString("intentName"))
        val serviceIds = payload.getJSONObject("serviceId")
        assertEquals("approved-launcher-id", serviceIds.getString("launcher"))
        assertEquals("approved-fluid-cloud-id", serviceIds.getString("fluidCloud"))
        assertNotEquals("999800001", serviceIds.getString("launcher"))
        assertNotEquals("999900001", serviceIds.getString("fluidCloud"))
    }

    @Test fun providerResultPreservesSuccessAndRejectionDiagnostics() {
        val accepted = JSONObject()
            .put("code", 0)
            .put("message", "accepted")
        val parsedAccepted = ColorOsIntentPayload.parseShareResult(accepted.toString())
        assertTrue(parsedAccepted.success)
        assertEquals("0", parsedAccepted.code)
        assertEquals("accepted", parsedAccepted.message)

        val rejected = JSONObject()
            .put("code", 10101001)
            .put("message", "permission denied")
        val parsedRejected = ColorOsIntentPayload.parseShareResult(rejected.toString())
        assertFalse(parsedRejected.success)
        assertEquals("10101001", parsedRejected.code)
        assertEquals("permission denied", parsedRejected.message)

        val missing = ColorOsIntentPayload.parseShareResult(null)
        assertFalse(missing.success)
        assertEquals("missing_result", missing.code)
    }
}
