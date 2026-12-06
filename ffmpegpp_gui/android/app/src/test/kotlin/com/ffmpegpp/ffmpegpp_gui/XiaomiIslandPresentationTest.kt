package com.ffmpegpp.ffmpegpp_gui

import org.junit.Assert.*
import org.junit.Test

class XiaomiIslandPresentationTest {
    private data class ExpectedScene(
        val wireName: String,
        val scene: XiaomiIslandScene,
        val label: String,
        val color: String,
        val progress: Int?,
        val primary: String,
        val terminal: Boolean = false,
    )

    @Test fun everyWireSceneHasStableCopyPaletteAndTerminalState() {
        val cases = listOf(
            ExpectedScene("processing", XiaomiIslandScene.PROCESSING, "处理中", "#6EA8FF", 42, "42%"),
            ExpectedScene("queued", XiaomiIslandScene.QUEUED, "等待处理", "#FFD078", null, "3 项"),
            ExpectedScene("paused", XiaomiIslandScene.PAUSED, "已暂停", "#FFD078", 42, "42%"),
            ExpectedScene("finalizing", XiaomiIslandScene.FINALIZING, "正在收尾", "#6EA8FF", 100, "100%"),
            ExpectedScene("completed", XiaomiIslandScene.COMPLETED, "已完成", "#69D7A0", null, "已完成", true),
            ExpectedScene("failed", XiaomiIslandScene.FAILED, "处理失败", "#FF8A8F", null, "处理失败", true),
            ExpectedScene("cancelled", XiaomiIslandScene.CANCELLED, "已取消", "#B8C0CC", null, "已取消", true),
        )
        for (expected in cases) {
            val presentation = XiaomiIslandPresentation.fromProgress(
                "sample.mp4", 42, scene = expected.wireName, queueCount = 3,
            )
            assertEquals(expected.wireName, expected.scene, presentation.scene)
            assertEquals(expected.wireName, expected.label, presentation.summaryLabel)
            assertEquals(expected.wireName, expected.color, presentation.highlightColor)
            assertEquals(expected.wireName, expected.progress, presentation.progress)
            assertEquals(expected.wireName, expected.primary, presentation.primaryText)
            assertEquals(expected.wireName, expected.terminal, presentation.isTerminal)
            assertEquals(expected.wireName, expected.wireName, presentation.scene.wireName)
            assertEquals("sample.mp4", presentation.filename)
            assertEquals("sample.mp4", presentation.title)
        }
    }

    @Test fun lightAndDarkTitlePalettesMatchEverySceneAndReadableBackgrounds() {
        val colors = listOf(
            Triple(XiaomiIslandScene.PROCESSING, "#1D5FBF", "#6EA8FF"),
            Triple(XiaomiIslandScene.QUEUED, "#855600", "#FFD078"),
            Triple(XiaomiIslandScene.PAUSED, "#855600", "#FFD078"),
            Triple(XiaomiIslandScene.FINALIZING, "#1D5FBF", "#6EA8FF"),
            Triple(XiaomiIslandScene.COMPLETED, "#16704A", "#69D7A0"),
            Triple(XiaomiIslandScene.FAILED, "#B52636", "#FF8A8F"),
            Triple(XiaomiIslandScene.CANCELLED, "#526173", "#B8C0CC"),
        )
        for ((scene, light, dark) in colors) {
            val presentation = XiaomiIslandPresentation.fromProgress("sample.mp4", 42, scene = scene.wireName)
            assertEquals(scene.wireName, light, scene.lightColor)
            assertEquals(scene.wireName, light, presentation.titleColor)
            assertEquals(scene.wireName, dark, presentation.highlightColor)
            // Representative white/black surfaces, not a claim about a ROM's exact background.
            assertTrue("$scene light contrast", 1.05 / (luminance(light) + 0.05) >= 4.5)
            assertTrue("$scene dark contrast", (luminance(dark) + 0.05) / 0.05 >= 4.5)
        }
    }

    private fun luminance(color: String): Double {
        fun channel(offset: Int): Double {
            val value = color.substring(offset, offset + 2).toInt(16) / 255.0
            return if (value <= 0.04045) value / 12.92 else Math.pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(1) + 0.7152 * channel(3) + 0.0722 * channel(5)
    }

    @Test fun missingOrUnknownSceneFallsBackToProcessing() {
        for (scene in listOf(null, "", "unsupported", "PROCESSING", " completed ")) {
            val presentation = XiaomiIslandPresentation.fromProgress("sample.mp4", 42, scene = scene)
            assertEquals(XiaomiIslandScene.PROCESSING, presentation.scene)
            assertEquals("处理中", presentation.summaryLabel)
            assertEquals("#6EA8FF", presentation.highlightColor)
            assertEquals(42, presentation.progress)
            assertFalse(presentation.isTerminal)
        }
    }

    @Test fun processingAndKnownPausedProgressClampAtBothIntegerExtremes() {
        for (scene in listOf("processing", "paused")) {
            for (input in listOf(Int.MIN_VALUE, -1, 0, 42, 100, 101, Int.MAX_VALUE)) {
                val presentation = XiaomiIslandPresentation.fromProgress("sample.mp4", input, scene = scene)
                val expected = input.coerceIn(0, 100)
                assertEquals("$scene input=$input", expected, presentation.progress)
                assertEquals("$scene input=$input", "$expected%", presentation.primaryText)
            }
        }
    }

    @Test fun indeterminateProcessingAndPauseNeverAdvertiseMadeUpProgress() {
        for (input in listOf(Int.MIN_VALUE, 0, 42, 100, Int.MAX_VALUE)) {
            val processing = XiaomiIslandPresentation.fromProgress("sample.mp4", input, indeterminate = true)
            assertNull(processing.progress)
            assertEquals("处理中", processing.primaryText)
            val paused = XiaomiIslandPresentation.fromProgress("sample.mp4", input, scene = "paused", indeterminate = true)
            assertNull(paused.progress)
            assertEquals("已暂停", paused.primaryText)
        }
    }

    @Test fun queuedAndTerminalScenesNeverExposeProgress() {
        for (scene in listOf("queued", "completed", "failed", "cancelled")) {
            for (input in listOf(Int.MIN_VALUE, 0, 42, 100, Int.MAX_VALUE)) {
                for (indeterminate in listOf(false, true)) {
                    val presentation = XiaomiIslandPresentation.fromProgress(
                        "sample.mp4", input, scene = scene, indeterminate = indeterminate,
                    )
                    assertNull("$scene input=$input indeterminate=$indeterminate", presentation.progress)
                }
            }
        }
    }

    @Test fun finalizingUsesRealCompletionProgressEvenWhenTheCallerWasIndeterminate() {
        for (input in listOf(Int.MIN_VALUE, 0, 42, 100, Int.MAX_VALUE)) {
            for (indeterminate in listOf(false, true)) {
                val presentation = XiaomiIslandPresentation.fromProgress(
                    "sample.mp4", input, scene = "finalizing", indeterminate = indeterminate,
                )
                assertEquals(100, presentation.progress)
                assertEquals("100%", presentation.primaryText)
                assertFalse(presentation.isTerminal)
            }
        }
    }

    @Test fun pausedStateReplacesLiveSpeedAndEtaWithFrozenCopy() {
        val presentation = XiaomiIslandPresentation.fromProgress(
            "sample.mp4", 42, scene = "paused", title = "暂停任务",
            secondaryText = "3.4x · 剩余 10 秒",
        )
        assertEquals(42, presentation.progress)
        assertEquals("42%", presentation.primaryText)
        assertEquals("进度已保留", presentation.secondaryText)
        assertEquals("暂停任务", presentation.title)
        assertEquals("已暂停 · 42% · 进度已保留", presentation.notificationText)
        assertFalse(presentation.notificationText.contains("3.4x"))
        assertFalse(presentation.notificationText.contains("10 秒"))
    }

    @Test fun queuedCountHasAtLeastOneTaskWithoutIntegerOverflow() {
        for (count in listOf(Int.MIN_VALUE, -1, 0, 1, 7, Int.MAX_VALUE)) {
            val presentation = XiaomiIslandPresentation.fromProgress(
                "sample.mp4", 42, scene = "queued", queueCount = count,
            )
            val expected = count.coerceAtLeast(1)
            assertEquals("$expected 项", presentation.primaryText)
            assertNull(presentation.progress)
        }
    }

    @Test fun filenamesAndTranslatedCopyCannotSelectAStyle() {
        val processing = XiaomiIslandPresentation.fromProgress(
            "处理失败 completed paused.mp4", 42,
            title = "已取消", primaryText = "处理失败", secondaryText = "已完成",
        )
        assertEquals(XiaomiIslandScene.PROCESSING, processing.scene)
        assertEquals("#6EA8FF", processing.highlightColor)
        assertEquals(42, processing.progress)
        assertFalse(processing.isTerminal)
        val failed = XiaomiIslandPresentation.fromProgress(
            "processing.mp4", 42, scene = "failed", primaryText = "处理中",
        )
        assertEquals(XiaomiIslandScene.FAILED, failed.scene)
        assertEquals("#FF8A8F", failed.highlightColor)
        assertTrue(failed.isTerminal)
        assertNull(failed.progress)
    }

    @Test fun filePathsUseOnlyTheirBasenameForBothSlashConventions() {
        for (filename in listOf("/storage/影片 sample.mp4", "C:\\Videos\\影片 sample.mp4", "/mixed\\dir/影片 sample.mp4")) {
            val presentation = XiaomiIslandPresentation.fromProgress(filename, 42)
            assertEquals("影片 sample.mp4", presentation.filename)
            assertEquals("影片 sample.mp4", presentation.title)
        }
        for (filename in listOf("", "  \n\t ", "/storage/", "C:\\Videos\\")) {
            val presentation = XiaomiIslandPresentation.fromProgress(filename, 42)
            assertEquals("FFmpeg++", presentation.filename)
            assertEquals("FFmpeg++", presentation.title)
        }
    }

    @Test fun blankOptionalCopyFallsBackAndControlWhitespaceIsNormalized() {
        val blank = XiaomiIslandPresentation.fromProgress(
            "sample.mp4", 42, title = " \n\t ", primaryText = " \n\t ", secondaryText = " \n\t ",
        )
        assertEquals("sample.mp4", blank.title)
        assertEquals("42%", blank.primaryText)
        assertEquals("", blank.secondaryText)
        val cleaned = XiaomiIslandPresentation.fromProgress(
            "  sample\n\t file.mp4  ", 42,
            title = "  转换\n\t任务\u0000完成  ",
            primaryText = "  42%\r\n运行  ",
            secondaryText = "  2.0x\t\t剩余\n10 秒  ",
        )
        assertEquals("sample file.mp4", cleaned.filename)
        assertEquals("转换 任务 完成", cleaned.title)
        assertEquals("42% 运行", cleaned.primaryText)
        assertEquals("2.0x 剩余 10 秒", cleaned.secondaryText)
        assertFalse(cleaned.notificationText.any { Character.isISOControl(it) })
    }

    @Test fun textLimitsUseCodePointsAndNeverSplitEmojiSurrogatePairs() {
        val emoji = "🎬"
        val presentation = XiaomiIslandPresentation.fromProgress(
            emoji.repeat(100) + ".mp4", 42,
            title = emoji.repeat(100), primaryText = emoji.repeat(100), secondaryText = emoji.repeat(100),
        )
        for ((text, expectedLimit) in listOf(
            presentation.filename to 64,
            presentation.title to 80,
            presentation.primaryText to 24,
            presentation.secondaryText to 60,
        )) {
            assertEquals(expectedLimit, text.codePointCount(0, text.length))
            assertTrue(text.endsWith("…"))
            assertEquals(emoji.repeat(expectedLimit - 1) + "…", text)
            assertFalse(text.contains('\uFFFD'))
            assertFalse(text.codePoints().anyMatch { it in 0xD800..0xDFFF })
        }
    }

    @Test fun stringsAtTheExactCodePointLimitsDoNotGetAnEllipsis() {
        val presentation = XiaomiIslandPresentation.fromProgress(
            "影".repeat(64), 42,
            title = "题".repeat(80), primaryText = "主".repeat(24), secondaryText = "副".repeat(60),
        )
        assertEquals("影".repeat(64), presentation.filename)
        assertEquals("题".repeat(80), presentation.title)
        assertEquals("主".repeat(24), presentation.primaryText)
        assertEquals("副".repeat(60), presentation.secondaryText)
    }

    @Test fun notificationTextOmitsBlanksAndDuplicateStatusLabels() {
        assertEquals("已完成", XiaomiIslandPresentation.fromProgress("sample.mp4", 100, scene = "completed").notificationText)
        assertEquals("处理失败", XiaomiIslandPresentation.fromProgress("sample.mp4", 0, scene = "failed").notificationText)
        val presentation = XiaomiIslandPresentation.fromProgress(
            "sample.mp4", 42, primaryText = "处理中", secondaryText = "处理中",
        )
        assertEquals("处理中", presentation.notificationText)
    }

    @Test fun completionFactoryUsesOutcomeBodyAndActionWithoutProgress() {
        for (success in listOf(false, true)) {
            val presentation = XiaomiIslandPresentation.fromCompletion("任务结束", "sample.mp4", success)
            assertEquals(if (success) XiaomiIslandScene.COMPLETED else XiaomiIslandScene.FAILED, presentation.scene)
            assertEquals(if (success) "已完成" else "处理失败", presentation.primaryText)
            assertEquals("点击返回 FFmpeg++", presentation.secondaryText)
            assertEquals("任务结束", presentation.filename)
            assertEquals("sample.mp4", presentation.title)
            assertNull(presentation.progress)
            assertTrue(presentation.isTerminal)
            val blankBody = XiaomiIslandPresentation.fromCompletion("任务结束", "  \n ", success)
            assertEquals("任务结束", blankBody.title)
        }
    }
}
