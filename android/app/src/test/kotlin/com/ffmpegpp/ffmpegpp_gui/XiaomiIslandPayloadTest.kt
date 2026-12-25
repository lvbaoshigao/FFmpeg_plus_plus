package com.ffmpegpp.ffmpegpp_gui

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Protocol/scene regression checks; native device rendering still needs a real HyperOS device. */
class XiaomiIslandPayloadTest {
    private val iconKey = "miui.focus.pic_ffmpegpp_brand"

    @Test fun determinateWorkUsesTemplateFiveAndBothSummaryProgressRings() {
        val value = XiaomiIslandPresentation.fromProgress(
            "clip.mp4", 63, primaryText = "63%",
            secondaryText = "2.4x · 剩余 00:30 · 等待 2 项",
        )
        val raw = payload(value)
        val v2 = JSONObject(raw).getJSONObject("param_v2")
        val base = v2.getJSONObject("baseInfo")
        assertEquals(1, base.getInt("type"))
        assertEquals("63%", base.getString("title"))
        assertEquals("clip.mp4", base.getString("content"))
        assertEquals(value.summaryLabel, base.getString("subTitle"))
        assertEquals(value.secondaryText, base.getString("extraTitle"))

        // The expanded linear bar is a sibling of baseInfo, with its own color vocabulary.
        val linear = v2.getJSONObject("progressInfo")
        assertEquals(63, linear.getInt("progress"))
        assertTrue(linear.getString("colorProgress").startsWith("#"))
        assertTrue(linear.getString("colorProgressEnd").startsWith("#"))
        assertFalse(linear.has("colorReach"))
        assertFalse(linear.has("picForward"))

        val island = v2.getJSONObject("param_island")
        val big = island.getJSONObject("bigIslandArea")
        val left = big.getJSONObject("imageTextInfoLeft")
        assertEquals(1, left.getInt("type"))
        assertEquals(iconKey, left.getJSONObject("picInfo").getString("pic"))
        assertEquals(value.summaryLabel, left.getJSONObject("textInfo").getString("title"))
        assertFalse(big.has("progressInfo"))
        val progressText = big.getJSONObject("progressTextInfo")
        assertEquals("63%", progressText.getJSONObject("textInfo").getString("title"))
        assertFalse(progressText.has("picInfo"))

        val small = island.getJSONObject("smallIslandArea")
        assertFalse(small.has("picInfo"))
        val combined = small.getJSONObject("combinePicInfo")
        assertEquals(iconKey, combined.getJSONObject("picInfo").getString("pic"))
        for (ring in listOf(progressText.getJSONObject("progressInfo"), combined.getJSONObject("progressInfo"))) {
            assertEquals(63, ring.getInt("progress"))
            assertEquals(value.highlightColor, ring.getString("colorReach"))
            assertTrue(ring.getString("colorUnReach").startsWith("#"))
            assertTrue(ring.getBoolean("isCCW"))
            assertFalse(ring.has("colorProgress"))
        }
        assertTrue(XiaomiIslandPayload.isWithinBudget(raw))
    }

    @Test fun ordinaryRecognitionIconNeverSelectsTheSpecialCountdownTypeFive() {
        val v2 = v2(XiaomiIslandPresentation.fromProgress("clip.mp4", 42))
        val icon = v2.getJSONObject("picInfo")
        assertEquals(1, icon.getInt("type"))
        assertEquals(iconKey, icon.getString("pic"))
        assertEquals(iconKey, icon.getString("picDark"))
        assertFalse(icon.has("title"))
        assertFalse(icon.has("colorTitle"))
    }

    @Test fun progressUpdatesDoNotRepeatedlyExpandOrFilterTheFallbackNotification() {
        val v2 = v2(XiaomiIslandPresentation.fromProgress("clip.mp4", 42))
        assertTrue(v2.getBoolean("updatable"))
        assertFalse(v2.getBoolean("enableFloat"))
        assertFalse(v2.getBoolean("islandFirstFloat"))
        assertFalse(v2.getBoolean("filterWhenNoPermission"))
        assertEquals("ffmpegpp_transcode", v2.getString("business"))
        assertTrue(v2.getString("ticker").contains("42%"))
        assertTrue(v2.getString("aodTitle").contains("42%"))
        assertEquals(720, v2.getInt("timeout"))
        assertEquals(3600, v2.getJSONObject("param_island").getInt("islandTimeout"))
    }

    @Test fun queuedAndUnknownDurationWorkUseTemplateTwoWithoutAnInventedBar() {
        val queued = XiaomiIslandPresentation.fromProgress(
            "waiting.mp4", 77, scene = "queued", queueCount = 3,
        )
        val unknown = XiaomiIslandPresentation.fromProgress(
            "stream.mp4", 77, indeterminate = true,
        )
        for (value in listOf(queued, unknown)) {
            // A stale numeric argument must not override the explicit scene/indeterminate state.
            val v2 = v2(value, progress = 77)
            assertEquals(2, v2.getJSONObject("baseInfo").getInt("type"))
            assertNoBars(v2)
            assertFalse(v2.toString().contains("77%"))
        }
        assertEquals("3 项", queued.primaryText)
        assertEquals("处理中", unknown.primaryText)
    }

    @Test fun terminalScenesCannotReuseAnEarlierProgressBar() {
        for (scene in listOf("completed", "failed", "cancelled")) {
            val value = XiaomiIslandPresentation.fromProgress("clip.mp4", 87, scene = scene)
            val v2 = v2(value, progress = 87)
            assertEquals(2, v2.getJSONObject("baseInfo").getInt("type"))
            assertNoBars(v2)
            assertFalse(v2.toString().contains("87%"))
        }
    }

    @Test fun pausedWorkKeepsMeasuredProgressButDropsStaleSpeedAndEta() {
        val value = XiaomiIslandPresentation.fromProgress(
            "clip.mp4", 44, scene = "paused", primaryText = "44%",
            secondaryText = "2.4x · 剩余 00:30",
        )
        val v2 = v2(value)
        assertEquals(44, v2.getJSONObject("progressInfo").getInt("progress"))
        assertEquals("已暂停", v2.getJSONObject("baseInfo").getString("subTitle"))
        assertEquals("进度已保留", v2.getJSONObject("baseInfo").getString("extraTitle"))
        assertFalse(v2.toString().contains("2.4x"))
        assertFalse(v2.toString().contains("00:30"))
    }

    @Test fun completionAndFailureDoNotCarryLiveTelemetryIntoTheResultTemplate() {
        val processing = XiaomiIslandPresentation.fromProgress(
            "clip.mp4", 63, secondaryText = "3.2x · 剩余 00:42",
        )
        assertTrue(payload(processing).contains("3.2x"))
        val success = XiaomiIslandPresentation.fromCompletion("clip.mp4", "输出文件已保存", true)
        val failure = XiaomiIslandPresentation.fromCompletion("clip.mp4", "无法打开输出文件", false)
        for (value in listOf(success, failure)) {
            val v2 = v2(value, progress = 63)
            assertNoBars(v2)
            assertEquals(2, v2.getJSONObject("baseInfo").getInt("type"))
            assertEquals("点击返回 FFmpeg++", value.secondaryText)
            assertFalse(v2.toString().contains("3.2x"))
            assertFalse(v2.toString().contains("00:42"))
            assertFalse(v2.toString().contains("63%"))
        }
        assertEquals("已完成", success.primaryText)
        assertEquals("处理失败", failure.primaryText)
        assertNotEquals(success.highlightColor, failure.highlightColor)
    }

    @Test fun finalizingHasAFullBarWithoutBecomingACompletedResult() {
        val value = XiaomiIslandPresentation.fromProgress("clip.mp4", 98, scene = "finalizing")
        val v2 = v2(value, progress = 98)
        assertFalse(value.isTerminal)
        assertEquals(1, v2.getJSONObject("baseInfo").getInt("type"))
        assertEquals(100, v2.getJSONObject("progressInfo").getInt("progress"))
        assertEquals("正在收尾", v2.getJSONObject("baseInfo").getString("subTitle"))
    }

    @Test fun legacyProgressArgumentsAreClampedConsistentlyAcrossAllThreeSurfaces() {
        for ((input, expected) in listOf(-20 to 0, 140 to 100)) {
            val v2 = v2(progress = input)
            val island = v2.getJSONObject("param_island")
            assertEquals(expected, v2.getJSONObject("progressInfo").getInt("progress"))
            assertEquals(expected, island.getJSONObject("bigIslandArea")
                .getJSONObject("progressTextInfo").getJSONObject("progressInfo").getInt("progress"))
            assertEquals(expected, island.getJSONObject("smallIslandArea")
                .getJSONObject("combinePicInfo").getJSONObject("progressInfo").getInt("progress"))
        }
    }

    @Test fun byteBudgetCountsUtf8BytesAtTheBoundaryInsteadOfUtf16Characters() {
        assertTrue(XiaomiIslandPayload.isWithinBudget("a".repeat(3072)))
        assertFalse(XiaomiIslandPayload.isWithinBudget("a".repeat(3073)))
        val emojiBoundary = "🎬".repeat(768)
        assertEquals(3072, emojiBoundary.toByteArray(Charsets.UTF_8).size)
        assertTrue(XiaomiIslandPayload.isWithinBudget(emojiBoundary))
        val overBudget = emojiBoundary + "🎬"
        assertTrue(overBudget.length < 3072)
        assertFalse(XiaomiIslandPayload.isWithinBudget(overBudget))
    }

    @Test fun oversizeUnboundedLegacyInputIsRejectedByTheBudgetGuard() {
        val raw = payload(progress = 42, content = "🎬".repeat(2000))
        assertTrue(raw.toByteArray(Charsets.UTF_8).size > 3072)
        assertFalse(XiaomiIslandPayload.isWithinBudget(raw))
    }

    @Test fun longEmojiAndControlCharactersAreBoundedWithoutBreakingUnicodeOrJson() {
        val emoji = "🎬"
        val value = XiaomiIslandPresentation.fromProgress(
            "/storage/emulated/0/input/" + emoji.repeat(200) + ".mp4\t\n", 42,
            title = emoji.repeat(160) + "\n名称",
            primaryText = emoji.repeat(50),
            secondaryText = emoji.repeat(120) + "\r\n详情",
        )
        for ((text, limit) in listOf(
            value.filename to 64, value.title to 80,
            value.primaryText to 24, value.secondaryText to 60,
        )) {
            assertTrue(text.codePointCount(0, text.length) <= limit)
            assertTrue(text.endsWith("…"))
            assertFalse(text.any { it.code < 32 })
            assertWellFormedUnicode(text)
        }
        assertFalse(value.filename.contains("/storage/"))
        val raw = payload(value)
        assertTrue(XiaomiIslandPayload.isWithinBudget(raw))
        assertEquals(raw, String(raw.toByteArray(Charsets.UTF_8), Charsets.UTF_8))
        val parsed = JSONObject(raw).getJSONObject("param_v2")
        assertEquals(value.primaryText, parsed.getJSONObject("baseInfo").getString("title"))
        assertEquals(value.title, parsed.getJSONObject("baseInfo").getString("content"))
        assertFalse(parsed.getJSONObject("param_island").toString().contains(emoji))
    }

    @Test fun summaryAndAlwaysOnDisplayStayShortWithoutPrivateDetailsOrDuplicateStates() {
        for (scene in XiaomiIslandScene.entries) {
            val value = XiaomiIslandPresentation.fromProgress("/movies/private.mp4", 48, scene.wireName,
                secondaryText = "1.2x · 剩余 00:45")
            val v2 = v2(value)
            val area = v2.getJSONObject("param_island").getJSONObject("bigIslandArea")
            val text = area.getJSONObject("imageTextInfoLeft").getJSONObject("textInfo")
            assertTrue(text.getString("title").length <= 4)
            assertFalse(text.has("content"))
            val summary = listOfNotNull(scene.label, value.progress?.let { "$it%" }).joinToString(" ")
            assertEquals(summary, v2.getString("ticker"))
            assertEquals(summary, v2.getString("aodTitle"))
            assertFalse(area.toString().contains("private"))
            assertTrue(v2.getJSONObject("baseInfo").getString("content").startsWith("private.mp4"))
            for (key in listOf("tickerPic", "tickerPicDark", "aodPic")) assertEquals(iconKey, v2.getString(key))
        }
    }

    private fun payload(
        presentation: XiaomiIslandPresentation? = null,
        progress: Int? = presentation?.progress,
        content: String = "clip.mp4",
    ): String = XiaomiIslandPayload.build(
        business = "ffmpegpp_transcode",
        frontTitle = "转码",
        title = "处理中",
        content = content,
        iconKey = iconKey,
        updatable = presentation?.isTerminal != true,
        dismissIsland = false,
        islandTimeoutSec = 3600,
        timeoutMin = 720,
        firstFloat = false,
        progress = progress,
        presentation = presentation,
    )

    private fun v2(
        presentation: XiaomiIslandPresentation? = null,
        progress: Int? = presentation?.progress,
    ): JSONObject = JSONObject(payload(presentation, progress)).getJSONObject("param_v2")

    private fun assertNoBars(v2: JSONObject) {
        assertFalse(v2.has("progressInfo"))
        val island = v2.getJSONObject("param_island")
        assertFalse(island.getJSONObject("bigIslandArea").has("progressTextInfo"))
        val small = island.getJSONObject("smallIslandArea")
        assertFalse(small.has("combinePicInfo"))
        assertEquals(1, small.getJSONObject("picInfo").getInt("type"))
        assertEquals(iconKey, small.getJSONObject("picInfo").getString("pic"))
    }

    private fun assertWellFormedUnicode(text: String) {
        var index = 0
        while (index < text.length) {
            val char = text[index]
            if (Character.isHighSurrogate(char)) {
                assertTrue("Truncation split an emoji surrogate pair",
                    index + 1 < text.length && Character.isLowSurrogate(text[index + 1]))
                index += 2
            } else {
                assertFalse("Truncation retained an unpaired low surrogate", Character.isLowSurrogate(char))
                index++
            }
        }
    }
}
